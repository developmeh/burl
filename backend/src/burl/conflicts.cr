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
  # That convention is the one place in this store where a hash's object
  # kind is settled by a pair of stable ids being equal rather than by
  # where in the graph the hash was found, so it is the one place a
  # writer can get it wrong in silence — #358, where a `burl-tree-v1`
  # went into `theirs_hash` on a scalar row and *this file* raised about
  # it, a call later and a file away. `Import.assert_conflict_kinds!` is
  # the writer's half of the same sentence and fires at
  # `Import::Pass#queue` (#377); what is below is the reader it exists to
  # protect. Changing `Pending#scalar?`'s rule means changing that guard
  # in the same commit.
  #
  # A scalar row's text is *rendered* rather than stored — the differing
  # fields, one per line — because there is no single string a note
  # object corresponds to. Resolving one applies exactly those fields,
  # recomputed at resolve time from the same three objects, so a field
  # both sides later agreed on is not re-applied by a stale row.
  #
  # Which fields those are is a **three**-way question and used to be
  # asked as a two-way one (#360). "Mine and theirs differ" is true of
  # every field mine alone changed, so taking theirs over a row that
  # asked about one field reverted every other edit home had made to
  # that note. `#differing_fields` is where the rule now lives, along
  # with the one asymmetry it deliberately keeps.
  module Conflicts
    class Error < Exception
    end

    # A resolution this row cannot be given, refused before anything was
    # written — `Import::Refused`'s shape one module over, and a subclass
    # rather than a flag on `Error` for that one's reason.
    #
    # **The distinction is who the message is addressed to** (#378).
    # Every other `Error` raised here is a machine reason: `no note
    # <stable id>`, `unknown scalar field "..."`, `Edited resolution for
    # conflict 12 needs edited_text`. Each names a broken caller or a
    # broken row, and a person reading one on a screen learns nothing
    # they can act on. This one is the opposite — it says what is wrong
    # with the *tree* and names two recoveries — so a surface that drops
    # it drops the only sentence worth reading.
    #
    # A caller cannot tell those two apart by looking at a string, and
    # #378 is what happened when one tried not to: `App#resolve_current!`
    # rescued `SQLite3::Exception | Conflicts::Error` in a single arm and
    # showed the fixed `could not resolve` acknowledgement for all of
    # them, so #358's sentence reached the CLI and nothing else. The type
    # is what lets a surface show this one and not the others.
    #
    # `#reason` is the half addressed to the person; `#message` keeps the
    # `conflict <id> cannot be resolved as theirs:` preamble, which is
    # what a terminal needs and what a panel already titled with the row
    # would only repeat. One authored sentence behind both, so the CLI
    # and the app cannot drift into saying different things.
    class Refused < Error
      getter reason : String

      def initialize(conflict_id : Int64, @reason : String)
        super("conflict #{conflict_id} cannot be resolved as theirs: #{@reason}")
      end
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
          fields = differing_fields(base_o, mine_o, theirs_o)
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
    #
    # ## These two are a conflict lifetime, and nothing else is (#375)
    #
    # `import:<id>:theirs` used to *also* be the consumed-root record a
    # discovered source keys its re-drains on (#195), because it named
    # the right tree and `Checkout.unwind_imports` already deleted it.
    # This method is correct about conflicts and was never told about
    # that second job, so it spent the record the instant somebody
    # answered the last question — and the next drain of the same bytes
    # fell back to the fork point and asked it again. The record has its
    # own name now, `import:<id>:consumed`, and this method does not
    # touch it.
    #
    # The full list, since the absence of one is what caused that bug —
    # each name, how long it lives, and who ends it:
    #
    # - `fork:<copy_id>` — a *stamped* lineage's consumed record. Until
    #   the next drain of that lineage advances it, or `forget_copy!`
    #   drops it. Retired by `Import.apply!`'s pin advance.
    # - `import:<id>:consumed` — a *discovered* source's consumed
    #   record, written on every discovered drain. Until that import is
    #   unwound. Retired by `Checkout.unwind_imports`, and by nothing
    #   else — not by this method, which is the whole of #375.
    # - `import:<id>:base`, `import:<id>:theirs` — the base and theirs
    #   trees `Checkout.unwind_imports` needs, written only when the
    #   import queued something. Until the import's last conflict
    #   resolves. Retired here, or earlier by `Checkout.unwind_imports`.
    #
    # **And if nobody retires `import:<id>:consumed`** — #361's question
    # of any new pin, since one needing hand-retirement is an unbounded
    # leak that reports as nothing. Nobody has to. It is not bookkeeping
    # *about* a fact, it **is** the fact, so it lives exactly as long as
    # what it states: one named root per discovered drain, on the same
    # terms `fork:<copy_id>` already carries for a stamped one.
    private def self.retire_pins_if_drained(db : Database, import_id : String) : Nil
      remaining = db.db.scalar(
        "SELECT COUNT(*) FROM merge_conflicts WHERE import_id = :id AND resolved_at IS NULL",
        import_id).as(Int64)
      return unless remaining.zero?
      db.merkle.unpin!("import:#{import_id}:base")
      db.merkle.unpin!("import:#{import_id}:theirs")
    end

    # Which scalar fields this row is actually asking about.
    #
    # Recomputed here rather than recorded at queue time, and the
    # difference matters: a note whose title both sides later converged
    # on has nothing left to resolve, and a row that remembered "title
    # differed" would re-apply a value nobody is asking for.
    #
    # ## Against the base, not just against theirs (#360)
    #
    # A scalar row is queued for the note, not for the field, so one
    # collision drags every other field of that note into the row. Read
    # two-way — mine's value against theirs' — a field **home** changed
    # and the copy never touched looks exactly like a contested one, and
    # `#apply_scalars!` wrote theirs over it. Rename a note at home,
    # take theirs on an unrelated `extension`, and the rename is gone
    # with no question asked and nothing said. The base is what tells
    # the two apart, and the row has carried `base_hash` all along.
    #
    # ## The asymmetry, which is the whole of it
    #
    # `Import::Pass#plan_both_modified` asks the same question at queue
    # time and sorts a differing field into three buckets: base == mine
    # (theirs moved it alone, so the plan *takes theirs*), base ==
    # theirs (mine moved it alone, so mine stands), and neither (a
    # genuine collision, which is what queues the row). The obvious
    # narrowing is to keep exactly that third bucket here. **It is
    # wrong, and the tree-move cycle is why (#358).**
    #
    # "Mine stands" is a decision *not to write*, and a non-write cannot
    # have failed: base == theirs means theirs never moved the field, so
    # excluding it is safe forever. "Take theirs" is a write, and on a
    # cycle row that write is refused — mine moved a different note
    # under this one, so theirs' `parent` cannot be applied and the
    # plan queues instead. Nothing on the row records that: base and
    # mine *agree* about `parent` there, because mine never moved this
    # note. Excluding on base == mine would drop the one field that row
    # exists to ask about, leaving an empty, unanswerable row — and it
    # would break the recovery the refusal message promises, where the
    # descendant is moved out and the same row then takes theirs.
    #
    # So only the base == theirs half narrows. The cost is that a field
    # theirs alone changed is still shown and still re-applied; the
    # plan already applied it during the drain, so re-applying it is a
    # no-op, and showing it is context rather than a question.
    #
    # A row's field set is therefore never empty: whatever queued the
    # row — a collision, or a refused cycle move — is a field where
    # theirs moved away from the base, and this keeps every one of those.
    #
    # `mine` nil keeps its old answer for a reason the base cannot
    # improve on: mine deleted the note, so there is no side of it to
    # have left a field uncontested, and every field theirs carries is
    # in play.
    private def self.differing_fields(base : Merkle::NoteObject?,
                                      mine : Merkle::NoteObject?,
                                      theirs : Merkle::NoteObject) : Array(String)
      return Import::SCALAR_FIELDS.dup unless mine
      Import::SCALAR_FIELDS.select do |f|
        theirs_v = field_of(theirs, f)
        next false if field_of(mine, f) == theirs_v
        # No common ancestor (both sides created this stable id): there
        # is no third value to rule anything out with, so everything
        # that differs is contested — the same answer the plan gives.
        next true unless base
        field_of(base, f) != theirs_v
      end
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
      base_hash, mine_hash, theirs_hash = db.db.query_one(
        "SELECT base_hash, mine_hash, theirs_hash FROM merge_conflicts WHERE id = :id",
        row.id, as: {String?, String?, String})
      theirs = db.merkle.note_object(theirs_hash)
      fields = differing_fields(base_hash.try { |h| db.merkle.note_object(h) },
        mine_hash.try { |h| db.merkle.note_object(h) }, theirs)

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
      #
      # #360 is that narrowing, and it keeps the rule: it excludes a
      # field only when base and *theirs* agree, never on base == mine,
      # so `parent` is still here on a cycle row and this still fires.
      #
      # Asked of `parent` alone, where it used to be asked of `parent`
      # or `sort_key`. That pairing is right for the *move* below and
      # wrong for the destination: a row whose contested field is the
      # sort key must not be handed theirs' parent as well, or taking
      # theirs undoes a move home made and nobody queued.
      parent_id = if fields.includes?("parent")
                    theirs.parent_stable_id.try { |sid| notes.resolve_stable_id(sid) }
                  end
      if parent_id && notes.would_cycle?(note_id, parent_id)
        # `Refused` rather than `Error` since #378, and the preamble is
        # composed by the class rather than written here so that the
        # sentence a person reads exists once. The message is
        # byte-for-byte what it was: the CLI prints `#message` and is
        # unchanged; a screen prints `#reason` and drops the id it is
        # already showing in its own title bar.
        raise Refused.new(row.id,
          "theirs files this note under one of its own descendants, which no " \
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
      # moves it, and the sort key is read off theirs either way.
      #
      # The *destination* is not read off theirs either way (#360).
      # Where `parent` is contested it is theirs', resolved and cleared
      # of cycles above. Where only `sort_key` is contested, home's own
      # parent is where the note already is — and taking theirs' parent
      # there would revert a move this row never asked about, which is
      # this ticket's bug wearing the one pair of fields that travel
      # together.
      if fields.includes?("parent")
        notes.move(note_id, parent_id, theirs.sort_key)
      elsif fields.includes?("sort_key")
        notes.move(note_id, notes.find(note_id).try(&.parent_id), theirs.sort_key)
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
