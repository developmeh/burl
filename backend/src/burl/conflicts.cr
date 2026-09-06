module Burl
  # The resolution surface for the rows `Burl::Import` queues (#149,
  # ADR-0026) — the half of reintegration the engine deliberately left
  # for later, and the half a person actually touches.
  #
  # `Import` never blocks a drain on a conflict. A block it cannot merge
  # keeps **mine** in place and parks theirs in `merge_conflicts`, so the
  # database is always in a state somebody can keep working in, and the
  # queue is a to-do list rather than a modal that has to be cleared. The
  # engine's module comment carries the argument; this module is what
  # reads that list back out and retires a row.
  #
  # ## Why the queue stores hashes and this file resolves them
  #
  # A queued row names `base_hash`, `mine_hash` and `theirs_hash` rather
  # than three copies of the text. That is what keeps a conflict honest
  # across a second drain: the block in `blocks` goes on being edited
  # while the row sits there, and text copied into the row at queue time
  # would slowly stop describing anything. The hashes name immutable
  # objects, and **an unresolved row is itself a garbage-collection
  # root** — `Merkle::REACHABLE_CTE` walks `base_hash`, `mine_hash` and
  # `theirs_hash` off every row whose `resolved_at` is still null, so the
  # store cannot collect them out from under a pending row.
  #
  # That last sentence used to say `Import` pinned all three sides, and
  # it was never true of mine (#361). `Import` pins base and theirs;
  # mine was covered only by the live tree until the block was edited
  # again, and after that only by the `history` root the apply retained,
  # which `Database#compact!` prunes by policy. Two ordinary actions —
  # edit the block, let retention expire — and reading the queue raised
  # `no object <hash>`. The walk reads the table because the table is
  # the only thing that knows, and `resolved_at` is then the retirement:
  # a row stops holding its objects at the instant it stops being
  # answerable. `Merkle`'s own comment carries the argument against the
  # fourth pin that was the alternative.
  #
  # The cost is that reading a conflict means resolving three hashes
  # through `Merkle`, which is what `#pending` does, and it is why
  # `Pending` carries text while the table carries hashes.
  #
  # ## Two shapes of row, one table
  #
  # Most rows are block conflicts: `block_stable_id` names a row in
  # `blocks` and the three hashes are block objects. A **note-scalar**
  # conflict — both sides changed a title, icon, format or parent
  # differently — has nowhere block-shaped to point at, so `Import` parks
  # the *note's* stable id in `block_stable_id` (safe because both
  # namespaces are UUID hex and cannot collide) and the three hashes are
  # note objects. `Pending#scalar?` is that distinction, computed the way
  # `Import` writes it: the two ids being equal.
  #
  # A scalar row's text is *rendered* rather than stored — the differing
  # fields, one per line — because there is no single string a note
  # object corresponds to. Resolving one applies exactly those fields,
  # recomputed at resolve time from the same three objects, so a field
  # both sides later agreed on is not re-applied by a stale row.
  module Conflicts
    class Error < Exception
    end

    # Which side wins, or — since #215 — the text the person actually
    # wrote. `Mine` and `Theirs` are what the original two-member version
    # of this enum argued for: "keep both" is a text merge somebody has
    # to author, and every shape of it this engine could offer
    # (concatenate, interleave, mine-then-theirs) is a guess at an
    # ordering the person is better placed to make by taking one side and
    # editing it. `Edited` is not that guess reintroduced — it carries a
    # string a person actually typed (ADR-0027's Resolution pane), never
    # one the engine authored. It only applies to a block conflict: a
    # note-scalar row (differing title/icon/format/parent) has no single
    # span of text to have edited, and `#resolve!` refuses it.
    enum Resolution
      Mine
      Theirs
      Edited

      # What lands in `merge_conflicts.resolution`. Lowercase and stable:
      # the column is read back by `#pending`'s sibling queries and by
      # anybody doing forensics in `sqlite3`, so it is a wire value, not
      # a display string.
      def to_column : String
        case self
        in Mine   then "mine"
        in Theirs then "theirs"
        in Edited then "edited"
        end
      end
    end

    # One unresolved row, with all three sides resolved to text.
    #
    # `mine_text` and `base_text` are nilable and they are nilable for
    # different reasons. `base_hash` is null when the block is new on
    # both sides — there is no common ancestor to show. `mine_hash` is
    # null when mine deleted the block and theirs edited it, which the
    # engine resolves as *deletion loses to edit*; the row still queues
    # so the person can see that a deletion was overridden.
    # `theirs_text` is never nil, because a row exists precisely to carry
    # an incoming side.
    record Pending,
      id : Int64,
      import_id : String,
      note_stable_id : String,
      note_title : String?,
      block_stable_id : String,
      scalar : Bool,
      base_text : String?,
      mine_text : String?,
      theirs_text : String,
      created_at : String do
      def scalar? : Bool
        scalar
      end
    end

    # Every unresolved row, oldest first.
    #
    # Ordered by `created_at` then `id`: two rows queued by the same
    # import share a timestamp to the millisecond often enough that
    # `created_at` alone is not a total order, and a resolver that
    # renumbers its list between frames would move the row under the
    # pointer.
    def self.pending(db : Database) : Array(Pending)
      rows = [] of Tuple(Int64, String, String, String?, String, String?, String?, String, String)
      db.db.query(<<-SQL) do |rs|
        SELECT c.id, c.import_id, c.note_stable_id, n.title, c.block_stable_id,
               c.base_hash, c.mine_hash, c.theirs_hash, c.created_at
        FROM merge_conflicts c
        LEFT JOIN notes n ON n.stable_id = c.note_stable_id
        WHERE c.resolved_at IS NULL
        ORDER BY c.created_at, c.id
        SQL
        rs.each do
          rows << {rs.read(Int64), rs.read(String), rs.read(String), rs.read(String?),
                   rs.read(String), rs.read(String?), rs.read(String?), rs.read(String),
                   rs.read(String)}
        end
      end

      rows.map do |(id, import_id, note_sid, title, block_sid, base_h, mine_h, theirs_h, created)|
        scalar = block_sid == note_sid
        if scalar
          base_o = base_h.try { |h| db.merkle.note_object(h) }
          mine_o = mine_h.try { |h| db.merkle.note_object(h) }
          theirs_o = db.merkle.note_object(theirs_h)
          fields = differing_fields(mine_o, theirs_o)
          Pending.new(id, import_id, note_sid, title, block_sid, true,
            base_o.try { |o| render_fields(o, fields) },
            mine_o.try { |o| render_fields(o, fields) },
            render_fields(theirs_o, fields), created)
        else
          Pending.new(id, import_id, note_sid, title, block_sid, false,
            base_h.try { |h| db.merkle.block_object(h).text },
            mine_h.try { |h| db.merkle.block_object(h).text },
            db.merkle.block_object(theirs_h).text, created)
        end
      end
    end

    # How many rows are waiting. A count query rather than
    # `pending.size`, because the footer asks this every frame and
    # `#pending` resolves three objects per row through the store.
    def self.pending_count(db : Database) : Int32
      db.db.scalar("SELECT COUNT(*) FROM merge_conflicts WHERE resolved_at IS NULL").as(Int64).to_i
    end

    # Retire one row.
    #
    # `Mine` writes nothing to the note: mine is what is already in
    # `blocks`, which is the whole point of the engine keeping it there.
    # The row is stamped and that is the entire operation — which also
    # means resolving as mine is safe on a block somebody has since
    # edited further, because it asserts nothing about the text.
    #
    # `Theirs` writes theirs' text over the block (or theirs' differing
    # scalars over the note) and then re-syncs that note's links, because
    # an incoming `[[Wiki link]]` has to become a real edge the same way
    # it would if it had been typed. Ordering matches `Checkout` and
    # `Import`: the row write first, `#sync_links!` after, so titles are
    # all in place before any link resolves against them.
    #
    # `Edited` is the same write, aimed at `edited_text` — a caller-
    # supplied string — instead of `theirs_text`. It never touches a
    # scalar row: those differ by field, not by a span of text, so there
    # is nothing for a person to have edited, and a bad call is refused
    # loudly rather than silently doing nothing.
    def self.resolve!(db : Database, id : Int64, resolution : Resolution,
                      edited_text : String? = nil) : Nil
      row = pending(db).find { |p| p.id == id }
      raise Error.new("no unresolved conflict #{id}") unless row

      if resolution.edited?
        raise Error.new("Edited resolution for conflict #{id} needs edited_text") unless edited_text
        if row.scalar?
          raise Error.new("Edited does not apply to note-scalar conflict #{id} — " \
                          "it differs by field (title/icon/format/parent), not by a " \
                          "single span of text; resolve with Mine or Theirs instead")
        end
      end

      if resolution.theirs?
        if row.scalar?
          apply_scalars!(db, row)
        else
          Blocks.new(db.db).set_text(row.block_stable_id, row.theirs_text)
        end
        sync_incoming_links!(db, row)
      elsif resolution.edited?
        Blocks.new(db.db).set_text(row.block_stable_id, edited_text.not_nil!)
        sync_incoming_links!(db, row)
      end

      db.db.exec(<<-SQL, resolution.to_column, id)
        UPDATE merge_conflicts
        SET resolved_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), resolution = :resolution
        WHERE id = :id
        SQL

      retire_pins_if_drained(db, row.import_id)
    end

    # The link re-sync `Theirs` and `Edited` share: either one writes new
    # text into the block, so an incoming `[[Wiki link]]` — brought in by
    # theirs, or typed by the person editing — has to become a real edge
    # the same way it would if it had been typed straight into the note.
    private def self.sync_incoming_links!(db : Database, row : Pending) : Nil
      notes = Notes.new(db.db)
      if note_id = notes.resolve_stable_id(row.note_stable_id)
        if note = notes.find(note_id)
          notes.sync_links!(note.id, note.body)
        end
      end
    end

    # The two pins an import writes only when it queued something
    # (`import:<id>:base`, `import:<id>:theirs`). Once the last row of
    # that import is resolved, nothing needs them and they would
    # otherwise pin two whole trees against `Merkle#gc!` forever — the
    # engine's module comment says a resolution surface retires them,
    # and this is it.
    #
    # **Exactly these two, and no third (#361).** What keeps a pending
    # row's own three hashes reachable is the row, through
    # `Merkle::REACHABLE_CTE`; nothing here has to release that, because
    # the `resolved_at` stamp written just above already did. A pin
    # added for mine would have to be retired here too, and the day
    # somebody forgets is an unbounded leak wearing a crash's clothes —
    # which is most of why the walk reads the table instead.
    #
    # The `history` root the apply retained is deliberately *not*
    # retired here: that one is what makes the import revertible
    # (`Checkout`), and reverting an import whose conflicts were all
    # resolved is exactly as legitimate as reverting one whose were not.
    private def self.retire_pins_if_drained(db : Database, import_id : String) : Nil
      remaining = db.db.scalar(
        "SELECT COUNT(*) FROM merge_conflicts WHERE import_id = :id AND resolved_at IS NULL",
        import_id).as(Int64)
      return unless remaining.zero?
      db.merkle.unpin!("import:#{import_id}:base")
      db.merkle.unpin!("import:#{import_id}:theirs")
    end

    # Which scalar fields mine and theirs actually disagree about.
    #
    # Recomputed here rather than recorded at queue time, and the
    # difference matters: a note whose title both sides later converged
    # on has nothing left to resolve, and a row that remembered "title
    # differed" would re-apply a value nobody is asking for.
    private def self.differing_fields(mine : Merkle::NoteObject?,
                                      theirs : Merkle::NoteObject) : Array(String)
      return Import::SCALAR_FIELDS.dup unless mine
      Import::SCALAR_FIELDS.select { |f| field_of(mine, f) != field_of(theirs, f) }
    end

    # The differing fields as text, one `name: value` per line — what a
    # resolver shows where a block conflict shows the block.
    private def self.render_fields(note : Merkle::NoteObject, fields : Array(String)) : String
      fields.map { |f| "#{f}: #{field_of(note, f) || "(unset)"}" }.join("\n")
    end

    # Mirrors `Import#field_of`. Duplicated rather than shared because
    # that one is private to an apply in progress and this one reads a
    # parsed object from the store; the vocabulary they must both track
    # is `Merkle::Diff.differing_fields`', which is where a new field
    # would have to be added anyway.
    private def self.field_of(note : Merkle::NoteObject, field : String) : String?
      case field
      when "parent"     then note.parent_stable_id
      when "sort_key"   then note.sort_key
      when "title"      then note.title
      when "format"     then note.format
      when "extension"  then note.extension
      when "icon"       then note.icon
      when "rich_spans" then note.rich_spans
      else                   raise Error.new("unknown scalar field #{field.inspect}")
      end
    end

    # Applies theirs' differing scalars to the live note.
    #
    # Through `Notes`' own mutators rather than the direct
    # `UPDATE notes SET` the engine's tree pass uses. The engine is
    # inside one `BEGIN IMMEDIATE` that ends in a full
    # `Merkle#rebuild!`, so it can afford to write columns and hash
    # afterwards; a single resolution is an ordinary edit with no such
    # rebuild behind it, and each of these setters carries the `touch!`
    # — and, for `#rename`, the referrer rebinding — that keeps the tree
    # and the links true for exactly one changed note.
    private def self.apply_scalars!(db : Database, row : Pending) : Nil
      notes = Notes.new(db.db)
      note_id = notes.resolve_stable_id(row.note_stable_id) ||
                raise Error.new("no note #{row.note_stable_id}")
      mine_hash, theirs_hash = db.db.query_one(
        "SELECT mine_hash, theirs_hash FROM merge_conflicts WHERE id = :id",
        row.id, as: {String?, String})
      theirs = db.merkle.note_object(theirs_hash)
      fields = differing_fields(mine_hash.try { |h| db.merkle.note_object(h) }, theirs)

      # The move is settled *before* any field is written, because it is
      # the one thing on this path that can be impossible rather than
      # merely contested (#358).
      #
      # A cycle row is queued when mine moved an ancestor under this
      # note while theirs moved this note under that ancestor. Mine's
      # move stood, so applying theirs' parent would make the note its
      # own ancestor -- and a cycle is not a lost edit: `Notes#subtree`'s
      # recursive CTE and `Merkle#touch!`'s walk up the parents both stop
      # terminating, and nothing in the schema forbids it.
      #
      # Refused rather than widened. The only reading of "theirs" that
      # *could* be applied is theirs' whole arrangement, which means
      # undoing mine's move of the other note -- an uncontested change to
      # a note this row does not name and no one queued a question
      # about. So the honest answers are Mine, or move the other note out
      # first and take theirs then; this is checked here rather than left
      # to `Notes#move`'s own `CycleError` so that the refusal lands
      # before a title or an icon has already been half-applied.
      #
      # **The one row where the three objects do not record the
      # disagreement.** On every other scalar row the contest is visible
      # in the values: base, mine and theirs are three answers to the
      # same field. On a cycle row base and mine *agree* about `parent`
      # -- mine never moved this note -- and what mine did was move a
      # different note, which no hash on this row names. So "base equals
      # mine, therefore theirs is uncontested" is true of the values and
      # false of the world here, and anything that narrows this method by
      # comparing against base has to keep `parent` on a cycle row
      # contested. This check is the backstop if it does not.
      parent_id = if fields.includes?("parent") || fields.includes?("sort_key")
                    theirs.parent_stable_id.try { |sid| notes.resolve_stable_id(sid) }
                  end
      if parent_id && notes.would_cycle?(note_id, parent_id)
        raise Error.new("conflict #{row.id} cannot be resolved as theirs: theirs " \
                        "files this note under one of its own descendants, which no " \
                        "tree can hold. Move that descendant out first, or resolve as " \
                        "mine to keep the arrangement you have.")
      end

      fields.each do |field|
        case field
        when "title"     then notes.rename(note_id, theirs.title)
        when "format"    then notes.set_format(note_id, theirs.format)
        when "extension" then notes.set_extension(note_id, theirs.extension)
        when "icon"      then notes.set_icon(note_id, theirs.icon)
        end
      end

      # `parent` and `sort_key` are one move rather than two writes: a
      # sort key is only meaningful among one parent's children, so
      # applying either without the other drops the note into an order
      # computed for a list it is no longer in. Either field differing
      # moves it, and both values are read off theirs. The destination
      # was resolved (and cleared of cycles) above.
      if fields.includes?("parent") || fields.includes?("sort_key")
        notes.move(note_id, parent_id, theirs.sort_key)
      end

      # **`rich_spans` is deliberately not applied here**, and it is the
      # one field skipped. Spans are offsets into block text: this note's
      # text is whatever the block pass left, and theirs' spans index
      # theirs' text. Writing one over the other is precisely the
      # corruption the engine's rich-spans carve-out exists to prevent —
      # it queues such a block *without* attempting a text merge, on the
      # grounds that no text merge can reposition a span. Resolving as
      # theirs would be that same unsound reposition wearing a person's
      # click as authority. A spans difference is resolved by taking a
      # side in the editor, where the text and its formatting move
      # together.
    end
  end
end
