require "./table_cells"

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
  # ## Three hashes, two of them read back as text (#384)
  #
  # The paragraph above is about **storage** and every word of it holds.
  # What it never said is which side `#pending` then *shows*, and the
  # two questions have different answers: base and theirs are read from
  # their hashes, and **mine is read from the live database** — the
  # block row under `block_stable_id`, or the note's current object for
  # a scalar row — with the hash as the fallback for the two rows that
  # have no live side to read (mine deleted it, or home deleted it
  # since).
  #
  # The rule that decides it is what the buttons do. `Theirs` writes
  # theirs' object over what is there; `Mine` writes **nothing at all**,
  # so what it keeps is whatever the database holds at the moment it is
  # pressed. A `mine` line drawn from `mine_hash` therefore stops being
  # true the moment anybody edits that block or note after the drain —
  # which #384 was filed for, and which is not a rare state: the queue
  # is a to-do list precisely so that work continues around it, and
  # ADR-0015 puts a second writer on the same file by design. The row
  # showed a value the database no longer held, next to a button
  # offering to keep it and a button that would silently discard the
  # value it did hold.
  #
  # **`mine_hash` is still read, and this is not a contradiction.** The
  # object is what `#differing_fields` needs, and needs *frozen*: its
  # three-way rule (#360) asks whether mine had moved off the base at
  # import time, which the live note cannot answer — a field home edits
  # after the drain still satisfies base == mine there and is kept and
  # applied exactly as before, so reading mine live in *that* method
  # fixes nothing and breaks the cycle row. The hash is also what keeps
  # mine's object off `Merkle#gc!` (#361). So: the hash for the rule,
  # the database for the display.
  #
  # ## The same sentence `WriteConflicts` cites, and the same answer
  #
  # `WriteConflicts` next door has always read mine live, out of
  # `blocks.text` through a JOIN, and its comment cites this module's
  # "a copy taken at queue time would slowly stop describing anything"
  # as its reason. Until #384 the two files reached opposite
  # implementations off that one sentence and neither said so, which is
  # the kind of divergence that reads as an accident until somebody
  # writes down that it was not.
  #
  # It very nearly was one. The defensible reading — the one this file
  # ran on — is that the two ask different questions: `WriteConflicts`
  # has no base and no theirs *object*, only a line and a competing
  # version of it, so "this line, right now" is the only question
  # available; this file has all three sides and can ask "what did this
  # import bring". That is true of base and theirs and false of mine,
  # because mine is not a side the import brought. Both files are now
  # the same shape for the same reason, and the remaining asymmetry is
  # storage only: `WriteConflicts` keeps no copy of mine because the
  # live block *is* mine, and this file keeps a hash because
  # `#differing_fields` needs the queue-time one.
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
  # A scalar row's text is *rendered* rather than stored — the fields
  # still in question, one per line — because there is no single string a
  # note object corresponds to. Resolving one applies exactly the fields
  # `#differing_fields` names, recomputed at resolve time from the same
  # three objects, so a field both sides later agreed on is not
  # re-applied by a stale row.
  #
  # Which fields are *rendered* is a narrower list than which are
  # applied, and since #385 the two are deliberately different:
  # `Pending#asked_fields` is what a person is still deciding, and
  # `#settled_fields` is what the note already holds from theirs.
  # Resolution semantics are untouched by that split — taking theirs
  # applies both — because the second list is a no-op to apply, and the
  # cycle row is the proof that "already applied" cannot be read off the
  # three hashes.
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
    #
    # MR-HOLD (note 1065) adds two kinds. An `order` row asks whose order
    # a note's lines take when both sides reordered them differently
    # (I3): its three hashes are the note's objects, and its block id is
    # `ORDER_PREFIX` and the note's stable id, so it never shares
    # `merge_conflicts_one_per_cell`'s key with the note's field row. No
    # drain queues one yet: I3 waits for MR-PANE's card (note 1065), so a
    # drain still keeps home's order and reports the copy's as declined.
    # This reads and answers one, so the pane has it ready. An
    # `archived_edit` row is a line the copy edited in a note archived, or
    # in Deleted, at home (#538): an ordinary line row, held.
    ORDER_KIND         = "order"
    ORDER_PREFIX       = "order:"
    ARCHIVED_EDIT_KIND = "archived_edit"

    # `resolution` of a row an arrival still had waiting when a newer
    # arrival from the same copy replaced it (Paul, REVIEW 2332 Q1): closed,
    # not answered, so it is not a `Resolution`. `resolved_at` is when it
    # was replaced, which takes it out of every "waiting" read. It stays a
    # GC root (`Merkle::REACHABLE_CTE`), so the closed view still reads.
    SUPERSEDED = "superseded"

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
    # `base_text` and `theirs_text` are the two frozen sides, read off
    # their hashes. **`mine_text` is the live one** — what the database
    # holds now, which is what `Resolution::Mine` keeps and what
    # `Resolution::Theirs` is about to overwrite. The module comment
    # carries that argument and the reason `mine_hash` is still read
    # elsewhere.
    #
    # `mine_text` and `base_text` are nilable and they are nilable for
    # different reasons. `base_hash` is null when the block is new on
    # both sides — there is no common ancestor to show. `mine_hash` is
    # null when mine deleted the block and theirs edited it, which the
    # engine resolves as *deletion loses to edit*; the row still queues
    # so the person can see that a deletion was overridden.
    # `theirs_text` is never nil, because a row exists precisely to carry
    # an incoming side.
    #
    # **`mine_hash` null still means nil, and is not "read the live
    # one".** Deletion losing to edit means theirs' version is back in
    # the database under mine's own stable id, so a live read there
    # would put theirs' text under the label `mine` — the row's one
    # genuinely absent side, filled in with the other one. Nil is what
    # lets `burl conflicts` and the panel say "deleted here; theirs
    # edited it", which is the fact the row was queued to show.
    #
    # ## The two field lists, and why a scalar row needs them (#385)
    #
    # Both are empty for a block conflict: a block is one span of text
    # and there is nothing in it to split. On a **scalar** row they are
    # what `#differing_fields` found, cut in two:
    #
    #   * `asked_fields` — the note does **not** hold theirs' value for
    #     these, so answering this row is what decides them. The three
    #     texts render exactly these, one `name: value` per line.
    #   * `settled_fields` — the note **already** holds theirs' value.
    #     Taking theirs re-applies what is there; keeping mine does not
    #     take it away. Context, not a question.
    #
    # Before #385 there was one list and the three texts rendered all of
    # it, so a row showed two lines per side where one was being asked
    # about. That was the ticket's complaint and it understated the bug:
    # `Import::Pass#plan_both_modified` writes theirs into the note for
    # every field mine never moved, *during the drain that queued this
    # row*, so `mine_text` went stale for those fields the instant the
    # row existed — it named a value the database no longer held, beside
    # a button labelled "Keep mine" that does not bring it back.
    # Narrowing the three texts to `asked_fields` is what removes those
    # lines. It does not make the remaining ones true on its own, and
    # #384 is the half it does not reach: the same field edited at home
    # *after* the drain comes back into `asked_fields`, correctly, and
    # its `mine` line was still `mine_hash`'s. Reading mine live is the
    # other half, and only both together make every line a surface draws
    # true of the note in front of the person.
    #
    # **The cut is against the live note, not against the base**;
    # `.settled_fields` carries that argument, because the obvious
    # base == mine reading is wrong on precisely the row that made
    # keeping uncontested fields necessary in the first place.
    # `asked_fields` can be empty, which is a real state — the note
    # converged on theirs after the row was queued — and is what
    # `#nothing_to_decide?` names, so a surface can say so rather than
    # draw three empty panes.
    # One side of an attachment row (ADR-0055). `size` is nil on the base
    # side; `present` is false when theirs' bytes did not travel, which is
    # what Take theirs waits on.
    record AttachmentSide, filename : String, digest : String, size : Int64?, present : Bool

    record Pending,
      id : Int64,
      import_id : String,
      note_stable_id : String,
      note_title : String?,
      block_stable_id : String,
      scalar : Bool,
      # The row is a clause of a smart view (#500): a block conflict whose
      # note is `Note::VIEW_FORMAT`. Mine and Theirs apply; Edited does
      # not, because a clause is a structured value and Paul asked for a
      # smart-view editor rather than a text box for it.
      view : Bool,
      base_text : String?,
      mine_text : String?,
      theirs_text : String,
      asked_fields : Array(String),
      settled_fields : Array(String),
      created_at : String,
      # Theirs' formatting on a block row, read off the same block object
      # as `theirs_text` (#506). Nil on a scalar row, and nil on a block
      # theirs never styled -- which is a value, not an absence: taking
      # theirs on that row *clears* whatever mine had, because the spans
      # index the text and the text is about to be theirs'.
      theirs_rich_spans : String? = nil,
      # Which block set `block_stable_id` names -- `"body"` or
      # `"guidance"` (#525), `merge_conflicts.block_set` verbatim.
      #
      # **Verbatim on a scalar row too, where the column is meaningless**
      # -- it carries `"body"` in practice because the column is NOT NULL
      # and a scalar row belongs to no block set, but whatever the row
      # says is what this field reports. Hardcoding `"body"` here instead
      # would be the tidier-looking choice and it makes `#guidance?`'s
      # `!scalar` **unreachable**: the guard could never fire, so the
      # example that exists to prove it fires could never go red. Found
      # exactly that way -- the first version of this constructor dropped
      # `set` on the scalar branch and the spec's own setup control
      # caught it.
      block_set : String = "body",
      # ADR-0055: the file an attachment row is about, and each side of it
      # as the dialog draws it. Nil on every other row. A base side has a
      # digest and no size, because home may never have held its bytes.
      attachment : String? = nil,
      attachment_base : AttachmentSide? = nil,
      attachment_mine : AttachmentSide? = nil,
      attachment_theirs : AttachmentSide? = nil,
      # A table cell's row (plan 1009, TABLE-RESOLVE): the cell's index in
      # the row, and its column's name and the row's first cell as home's
      # table reads now, which the dialog names it by (R2). The three
      # texts above are that cell's values, not the whole line.
      cell : Int32? = nil,
      column : String? = nil,
      row_label : String? = nil,
      # The row's other cells the drain merged, by column name: the ones
      # it took from the copy, and the ones home changed and kept (R2's
      # muted line). A cell queued as a conflict by the same drain is in
      # neither, answered or not (burl-coordinator's ruling U4,
      # 2026-11-16).
      merged_from_theirs : Array(String) = [] of String,
      merged_from_mine : Array(String) = [] of String,
      # A whole-line row on a table body row whose copies hold different
      # numbers of cells, so it could not be asked by cell (R4).
      columns_differ : Bool = false,
      # An added row's cell in a column the other copy removed (review 1823):
      # which side, "mine" or "theirs", holds the text. `column` names the
      # removed column; the sides' texts are the cell and a sentence.
      held_side : String? = nil,
      # A card both copies moved to different lanes (plan 1009,
      # BOARD-MOVE-MERGE): the three lanes, by name and heading. The three
      # texts above are the card's own line, equal on every side.
      lane : LaneSides? = nil,
      # MR-HOLD: `order` or `archived_edit` (note 1065), `attachment`, or nil
      # for a line, cell or field row.
      kind : String? = nil do
      def scalar? : Bool
        scalar
      end

      # An attachment row (ADR-0055). Not scalar and not a block: its
      # hashes are note objects, and taking theirs moves bytes.
      def attachment? : Bool
        !attachment.nil?
      end

      # An `order` row (MR-HOLD): whose order a note's lines take.
      def order? : Bool
        kind == ORDER_KIND
      end

      def view? : Bool
        view
      end

      # The row is a guidance line rather than a body block (#525).
      #
      # `!scalar` is in the condition and is not belt-and-braces: a
      # scalar row's `block_set` is inert rather than merely unused, so a
      # reader consulting the column without it would route a note-scalar
      # conflict down a block path. The order lives here, once.
      def guidance? : Bool
        !scalar && block_set == "guidance"
      end

      # A scalar row with nothing left in question: every field it was
      # queued for holds theirs' value already.
      #
      # `scalar` is in the condition rather than only
      # `asked_fields.empty?`, because a block row's two lists are empty
      # by construction and reading that as "no question" would silence
      # every block conflict there is.
      def nothing_to_decide? : Bool
        scalar && asked_fields.empty?
      end
    end

    # Every unresolved row, oldest first.
    #
    # Ordered by `created_at` then `id`: two rows queued by the same
    # import share a timestamp to the millisecond often enough that
    # `created_at` alone is not a total order, and a resolver that
    # renumbers its list between frames would move the row under the
    # pointer.
    #
    # The `LEFT JOIN blocks` is mine's live text (#384), and it is a
    # `LEFT` join for two reasons that arrive at one answer. A
    # **scalar** row parks the note's stable id in `block_stable_id`,
    # which by the namespace convention above matches no block at all;
    # and a block row whose block home has since deleted has nothing to
    # join to either. Both come back null and both fall back to
    # `mine_hash`'s object, which is what this line always returned and
    # is still the only description of mine those two rows have.
    def self.pending(db : Database) : Array(Pending)
      read_rows(db, "c.resolved_at IS NULL", [] of DB::Any, live: true)
    end

    # `#pending`'s reader, and `#closed`'s. `live` reads mine as home holds
    # it now (#384); without it mine is the side recorded when the row was
    # queued.
    private def self.read_rows(db : Database, where : String, args : Array(DB::Any), live : Bool) : Array(Pending)
      rows = [] of Tuple(Int64, String, String, String?, String, String?, String?, String, String?, String, String?, String, String?, Int32?, String?)
      db.db.query(<<-SQL, args: args) do |rs|
        SELECT c.id, c.import_id, c.note_stable_id, n.title, c.block_stable_id,
               c.base_hash, c.mine_hash, c.theirs_hash,
               #{live ? "COALESCE(b.text, g.text)" : "NULL"}, c.created_at, n.format, c.block_set, c.attachment, c.cell, c.kind
        FROM merge_conflicts c
        LEFT JOIN notes n ON n.stable_id = c.note_stable_id
        LEFT JOIN blocks b ON b.stable_id = c.block_stable_id AND c.block_set = 'body'
        LEFT JOIN guidance_blocks g ON g.stable_id = c.block_stable_id AND c.block_set = 'guidance'
        WHERE #{where}
        ORDER BY c.created_at, c.id
        SQL
        rs.each do
          rows << {rs.read(Int64), rs.read(String), rs.read(String), rs.read(String?),
                   rs.read(String), Merkle.hex?(rs.read(Bytes?)), Merkle.hex?(rs.read(Bytes?)),
                   Merkle.hex(rs.read(Bytes)),
                   rs.read(String?), rs.read(String), rs.read(String?), rs.read(String), rs.read(String?),
                   rs.read(Int64?).try(&.to_i32), rs.read(String?)}
        end
      end

      tables = {} of String => Hash(String, TableCells::Row)
      drains = {} of {String, String} => Hash(String, TableCells::Row)?
      rows.map do |(id, import_id, note_sid, title, block_sid, base_h, mine_h, theirs_h, live_text, created, format, set, attachment, cell, kind)|
        if kind == ORDER_KIND
          next order_pending(db, id, import_id, note_sid, title, block_sid, base_h, mine_h, theirs_h, created, live)
        end
        if attachment
          next attachment_pending(db, id, import_id, note_sid, title, block_sid,
            base_h, mine_h, theirs_h, created, set, attachment)
        end
        scalar = block_sid == note_sid
        guidance = !scalar && set == "guidance"
        # `&& !guidance` is the #525 half, and it is not defensive: a
        # note in `VIEW_FORMAT` can carry guidance like any other, and
        # without this a guidance conflict on a smart view would be
        # classed a clause conflict -- refused for `Edited` with the
        # smart-view sentence and rendered as a structured value. The
        # carve-out is about a note's *body* being clauses; guidance is
        # prose for a model and is the case that carve-out excludes.
        view = !scalar && !guidance && format == Note::VIEW_FORMAT
        if scalar
          base_o = base_h.try { |h| db.merkle.note_object(h) }
          mine_o = mine_h.try { |h| db.merkle.note_object(h) }
          theirs_o = db.merkle.note_object(theirs_h)
          live_o = live ? live_note_object(db, note_sid) : nil
          fields = differing_fields(base_o, mine_o, theirs_o)
          settled = settled_fields(live_o, theirs_o, fields)
          asked = fields - settled
          # Without `parent`, taking theirs leaves the flag where the
          # note's place puts it (`#apply_scalars!`), so it is not a
          # choice this row can offer (plan 280, slice 2).
          asked -= ["archived"] unless fields.includes?("parent")
          # `deleted` likewise follows the note's place: taking theirs' parent
          # takes it into or out of Deleted (ADR-0066).
          asked -= ["deleted"] unless fields.includes?("parent")
          Pending.new(id, import_id, note_sid, title, block_sid, true, false,
            base_o.try { |o| render_fields(o, asked) },
            mine_o.try { |o| render_fields(live_o || o, asked) },
            render_fields(theirs_o, asked), asked, settled, created, nil, set)
        else
          block_pending(db, tables, drains, id, import_id, note_sid, title, block_sid, view, base_h, mine_h, theirs_h,
            live_text, created, set, cell)
        end
      end.map_with_index { |pending, i| pending.kind ? pending : pending.copy_with(kind: rows[i][14]) }
    end

    # A body or guidance line's row: its three texts, or, for a table
    # cell's row (plan 1009, TABLE-RESOLVE), that cell's three values with
    # its column, its row and what the drain merged around it. `tables` is
    # `#pending`'s cache of each note's live table rows.
    private def self.block_pending(db : Database, tables : Hash(String, Hash(String, TableCells::Row)),
                                   drains : Hash({String, String}, Hash(String, TableCells::Row)?),
                                   id : Int64, import_id : String, note_sid : String, title : String?,
                                   block_sid : String, view : Bool, base_h : String?, mine_h : String?,
                                   theirs_h : String, live_text : String?, created : String, set : String,
                                   cell : Int32?) : Pending
      if cell && base_h.nil? && (held = held_pending(db, tables, id, import_id, note_sid, title, block_sid, view, mine_h, theirs_h, created, set, cell))
        return held
      end
      theirs_b = db.merkle.block_object(theirs_h)
      base_line = base_h.try { |h| db.merkle.block_object(h).text }
      mine_at_drain = mine_h.try { |h| db.merkle.block_object(h).text }
      mine_line = mine_h.try { live_text || mine_at_drain }
      # A row whose three sides are one line is not a text conflict. It is
      # a card moved to two lanes when that line is a card on the copy's
      # board (`#lane_sides`); the texts shown stay the line's own.
      if lane_row = lane_pending(db, id, import_id, note_sid, title, block_sid, view, base_h, mine_h, theirs_h,
           base_line, mine_line, theirs_b, created, set, cell)
        return lane_row
      end
      table_row = set == "body" ? (tables[note_sid] ||= live_table_rows(db, note_sid))[block_sid]? : nil
      if cell
        # The column is the one the drain asked about, named from its own
        # tree, and home's value is read from wherever that column is now:
        # after a later move the index names another column. With the
        # drain's tree gone, the live name is all there is, and answering
        # is refused (`#cell_line`).
        drain_row = (drains[{import_id, note_sid}] ||= drain_table_rows(db, import_id, note_sid)).try(&.[block_sid]?)
        at = live_index(drain_row, table_row, cell) || cell
        column = drain_row.try { |r| TableCells.column(r, cell) } || table_row.try { |r| TableCells.column(r, cell) }
        merged = merged_cells(cell, base_line, mine_at_drain, theirs_b.text, table_row)
        Pending.new(id, import_id, note_sid, title, block_sid, false, view,
          base_line.try { |l| BurlMd::TableSource.cell(l, cell) },
          mine_line.try { |l| BurlMd::TableSource.cell(l, mine_h && live_text ? at : cell) },
          BurlMd::TableSource.cell(theirs_b.text, cell) || "",
          [] of String, [] of String, created, nil, set,
          cell: cell, column: column,
          row_label: table_row.try(&.label),
          merged_from_theirs: merged[0], merged_from_mine: merged[1])
      else
        Pending.new(id, import_id, note_sid, title, block_sid, false, view,
          base_line, mine_line, theirs_b.text,
          [] of String, [] of String, created, theirs_b.rich_spans, set,
          columns_differ: !!(table_row && mine_line &&
                             BurlMd::TableSource.cell_count(mine_line) != BurlMd::TableSource.cell_count(theirs_b.text)))
      end
    end

    # The body rows of the note's tables as home holds them now, by line
    # stable id.
    private def self.live_table_rows(db : Database, note_sid : String) : Hash(String, TableCells::Row)
      live_table_rows(db.db, note_sid)
    end

    # An attachment row (ADR-0055), read by its `kind` rather than by the
    # id rule above: its `block_stable_id` is derived from the note and
    # the filename and names no block, and its three hashes are note
    # objects. Mine is read live, for `mine_text`'s reason (#384); theirs
    # is the bytes the drain parked under their digest.
    private def self.attachment_pending(db : Database, id : Int64, import_id : String,
                                        note_sid : String, title : String?, block_sid : String,
                                        base_h : String?, mine_h : String?, theirs_h : String,
                                        created : String, set : String,
                                        filename : String) : Pending
      conn = db.db
      base_d = base_h.try { |h| Import.object_digest(conn, db.merkle.note_object(h), filename) }
      # Plan 280 RENAMEDBOTHNIL: the bytes mine held under `filename` when
      # the row was queued, as mine's note object of then RECORDS them --
      # not through the live name, which a later rename moves. A large
      # file's live name is shared, so renaming mine also hid theirs.
      queued_d = mine_h.try { |h| recorded_digest(db.merkle.note_object(h), filename) }
      theirs_obj = db.merkle.note_object(theirs_h)
      theirs_d = Import.object_digest(conn, theirs_obj, filename) ||
                 queued_d.try { |d| d if recorded_digests(theirs_obj).includes?(d) }
      # With two files of the name on a side, the offered one is one theirs
      # holds and neither mine nor the base does, and mine's is the one
      # "take theirs" replaces (`Import.shown_mine`).
      theirs_all = Import.object_digests(conn, theirs_obj, filename)
      mine_all = mine_h ? Import.object_digests(conn, db.merkle.note_object(mine_h), filename) : [] of String
      paired = theirs_all.size > 1 || mine_all.size > 1
      if paired
        base_all = base_h ? Import.object_digests(conn, db.merkle.note_object(base_h), filename) : [] of String
        fresh = theirs_all - mine_all - base_all
        fresh = theirs_all - mine_all if fresh.empty?
        theirs_d = fresh.select { |d| Attachments.parked(conn, d).try(&.[1]) }.min? || fresh.min?
      end
      base = base_d.try { |d| AttachmentSide.new(filename, d, nil, true) }
      # Mine is read live, by its queued name, or by those bytes under
      # whatever name it has now, which is the name it is shown under.
      mine = db.db.using_connection do |c|
        rows = Import.attachment_rows(c, "main", note_sid)[note_sid]? || [] of Import::AttachmentRow
        named = rows.select { |r| r.filename == filename && !r.kind.shortcut? }
        (paired && !named.empty? ? Import.shown_mine(named, theirs_all) : named.first?) ||
          queued_d.try { |d| rows.find { |r| r.digest == d && !r.kind.shortcut? } }
      end.try { |r| AttachmentSide.new(r.filename, r.digest.not_nil!, r.size, r.present) }
      theirs = theirs_d.try do |d|
        parked = Attachments.parked(conn, d)
        # Theirs' OWN name for those bytes when its note object carries
        # one (ADR-0056): a row NH-1 queued for the same large file under
        # two names would otherwise show theirs under mine's name.
        named = theirs_obj.attached.linked.find { |e| e.content_hash == d }.try(&.name)
        AttachmentSide.new(named || filename, d, parked.try(&.[0]), parked.try(&.[1]) == true)
      end
      describe = ->(side : AttachmentSide?) { side.try { |s| "#{s.filename} #{s.digest[0, 8]}" } }
      Pending.new(id, import_id, note_sid, title, block_sid, false, false,
        describe.call(base), describe.call(mine), describe.call(theirs) || filename,
        [] of String, [] of String, created, nil, set,
        filename, base, mine, theirs)
    end

    # The digest `note` records for `filename`: a small file's entry by its
    # name, or a large file's by the name its object carries (ADR-0056).
    # nil for an object written before large files carried a name.
    private def self.recorded_digest(note : Merkle::NoteObject, filename : String) : String?
      note.attached.files.find(&.filename.==(filename)).try(&.content_hash) ||
        note.attached.linked.find(&.name.==(filename)).try(&.content_hash)
    end

    private def self.recorded_digests(note : Merkle::NoteObject) : Array(String)
      note.attached.files.map(&.content_hash) + note.attached.linked.map(&.content_hash)
    end

    # Theirs' parked bytes for an attachment row, by digest, and the
    # `files` row holding them.
    private def self.parked_file(db : Database, conn : DB::Connection, row : Pending) : Int64?
      digest = row.attachment_theirs.try(&.digest) || return nil
      Attachments.file_id_for(conn, digest)
    end

    private def self.parked_for_another_row?(db : Database, conn : DB::Connection, digest : String) : Bool
      open = conn.query_all(<<-SQL, as: {Bytes, String})
        SELECT theirs_hash, attachment FROM merge_conflicts
         WHERE kind = 'attachment' AND resolved_at IS NULL
        SQL
      open.any? do |hash, filename|
        Import.object_digest(conn, db.merkle.note_object(Merkle.hex(hash)), filename) == digest
      end
    end

    # Take theirs on an attachment row: home's file of that name is
    # replaced with the parked bytes, embedded when they fit. Refused while
    # the bytes are absent, which is a light copy's row until a rehydrate
    # fetches them (Paul's answer 5, 2026-11-04).
    private def self.take_attachment!(db : Database, conn : DB::Connection, row : Pending) : Nil
      filename = row.attachment.not_nil!
      # ADR-0056 NH-2: the same bytes under two names (a large file renamed
      # differently on each side, or attached under another name in another
      # copy, Paul's N1). Taking theirs is the copy's NAME: the file is
      # renamed to it in every note that attaches it, links included, by
      # S1-2's rename verb, inside this window (Paul, REVIEW 1538). Keeping
      # yours changes nothing. Either way the next drain asks nothing.
      if same_file?(row)
        take_name!(conn, row)
        return
      end
      file_id = parked_file(db, conn, row)
      bytes = file_id.try { |fid| Attachments.file_bytes?(conn, fid) }
      unless bytes
        raise Refused.new(row.id,
          "the copy did not carry the bytes of #{filename}. Fetch them with a rehydrate " \
          "from a machine that has them, then take theirs; keeping yours works now.")
      end
      note_id = Notes.new(conn, bypass: ReadOnly::Bypass::ConflictResolver)
        .resolve_stable_id(row.note_stable_id) || raise Error.new("no note #{row.note_stable_id}")
      mime = file_id.try { |fid| Attachments.mime_of_file(conn, fid) }
      swap_file!(db, conn, note_id, row.note_stable_id, filename, bytes, mime, row.attachment_mine.try(&.digest))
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
    # **That sentence is the whole reason `mine_text` is read live**
    # (#384): a `Mine` that asserts nothing about the text keeps
    # whatever text is there, so a row naming a different one is
    # describing a button nobody has. The two are one decision and the
    # module comment argues it.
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
                      edited_text : String? = nil, policy : String? = nil) : Nil
      # Plan 285 (lane-busywrites; the audit, note 404): several windows
      # that must not be cut off part way, so this waits for the lock even
      # inside a caller's refuse-at-once scope (the UI's frame).
      WriteTransaction.waiting do
        row = pending(db).find { |p| p.id == id }
        raise Error.new("no unresolved conflict #{id}") unless row

        if resolution.edited?
          raise Error.new("Edited resolution for conflict #{id} needs edited_text") unless edited_text
          if row.attachment?
            raise Error.new("Edited does not apply to attachment conflict #{id} -- it is a " \
                            "file, not text; resolve with Mine or Theirs instead")
          end
          if row.order?
            raise Error.new("Edited does not apply to order conflict #{id} -- it asks whose order " \
                            "the note's lines take, not for a text; resolve with Mine or Theirs instead")
          end
          if row.scalar?
            raise Error.new("Edited does not apply to note-scalar conflict #{id} — " \
                            "it differs by field (title/icon/format/parent), not by a " \
                            "single span of text; resolve with Mine or Theirs instead")
          end
          refuse_typed_lane!(id, row)
          if row.view?
            raise Error.new("Edited does not apply to smart view clause conflict #{id} — " \
                            "a clause is a structured value, and a text box can produce a " \
                            "filter nobody wrote; resolve with Mine or Theirs, or edit the " \
                            "view in the smart-view editor (#505)")
          end
        end

        # A block row's text and its formatting are written **together**
        # (#506), through the three-argument `Blocks#set_text`. Both of
        # these used to write the text alone, which is two different
        # defects wearing one line. Taking theirs *lost* theirs' spans,
        # which is an annoyance; and it *left mine's* on the block under
        # theirs' words, which is corruption -- a span is a byte offset, so
        # bold that was over "one" now sits over whatever occupies bytes
        # 0..3 of a line nobody styled that way. The engine queues a
        # formatted block without attempting a text merge for exactly this
        # reason (`Import::Pass#merge_blocks`), and the resolver was then
        # committing, on a person's click, the reposition the drain had
        # refused to make.
        #
        # Edited *clears* the spans -- Paul's call, 2026-09-10. Hand-typed
        # text starts unformatted: it loses formatting from both sides,
        # and it can never show bold over the wrong characters, which is
        # the failure that makes a person stop trusting the file. The
        # editor already keeps the same rule from the other direction --
        # it re-maps spans as text is typed and, since #270, refuses to
        # write them at all across a merge that diverged. A text box in
        # the resolver has no offsets to re-map, so the honest value is
        # none.
        # Which table the write lands in is `block_set`'s whole job (#525),
        # and `#guidance?` carries the `scalar?`-first order so this chain
        # cannot be written in the wrong sequence: a note-scalar row's
        # `block_set` is `'body'` inertly, so a bare column test here would
        # route it down the body path.
        #
        # `Guidance#set_line`'s three-argument form for `Blocks#set_text`'s
        # reason exactly (#506): the text and its spans are one value on a
        # line whose text is being replaced.
        #
        # Ticket #415. The read that decided this row was open is
        # `pending(db)` at the top of this method, and the stamp used to be
        # a bare `UPDATE ... WHERE id = :id` in no window at all, with
        # nothing holding the write lock in between and nothing checking
        # that it changed a row. There are two resolver surfaces on one
        # file -- the panel and `burl-backend resolve` -- so both could
        # pass that read on the same row, and the queue then recorded
        # whichever stamp landed second regardless of which apply landed
        # second. `Database#with_exclusive_file`'s flock is save-scoped
        # rather than session-scoped, so it never serialised this.
        #
        # So the open test is re-asked here, as part of the write that
        # depends on it: `AND resolved_at IS NULL` makes the stamp a
        # compare-and-swap, and one row changed is the proof that this
        # resolver is the one that claimed it.
        #
        # **The claim, the answer's text and the pins' retirement are one
        # window** (plan 280's backlog after (d); burl-ff, 2026-10-14). The
        # claim used to come after the apply, in a window of its own, so a
        # resolver that lost the race had already written its text: the
        # note held one answer while the queue recorded the other. #415
        # left that hole open because the apply was several windows
        # (`Notes#rename`, `#set_extension`, `#move` each open their own);
        # handed the window's connection, `WriteTransaction.open` steps
        # aside for each of them, so they now commit or roll back with the
        # claim. The claim goes first: a lost race writes nothing at all,
        # and anything refused or raised after it (a lock, `Refused` from
        # `#apply_scalars!`) rolls the claim back too, so the row stays
        # open for answering again (`resolve_race_spec.cr`,
        # `reintegration_refusal_spec.cr`).
        # A policy that settles the row on arrival names itself (MR-TRUST,
        # note 1067); otherwise who answered is read off the process.
        decided_by = policy || decided_by_for(Attribution.process)
        claimed = WriteTransaction.open(db.db) do |conn|
          next false unless claim_on(conn, id, resolution, decided_by)
          db.merkle.on_connection(conn) do
            pin_for_undo!(db, conn, row, "before")
            apply_answer!(db, conn, row, resolution, edited_text)
            pin_for_undo!(db, conn, row, "after")
            retire_pins_if_drained(db, conn, row.import_id)
          end
          true
        end
        unless claimed
          raise Error.new(
            "conflict #{id} was resolved by another writer before this answer could be " \
            "recorded; the queue keeps that answer, not this one. Re-read the conflict " \
            "list before deciding again")
        end
      end
    end

    # What an answer writes, inside `#resolve!`'s window and after its
    # claim: theirs' bytes, fields or line, or the edited text. `Mine`
    # keeps what is there and writes nothing.
    private def self.apply_answer!(db : Database, conn : DB::Connection, row : Pending,
                                   resolution : Resolution, edited_text : String?) : Nil
      if row.attachment?
        # Mine keeps the copy's parked bytes: undoing it asks again, and
        # `.prune_undo!` drops them with the answer's undo pins (MR-UNDO).
        take_attachment!(db, conn, row) if resolution.theirs?
      elsif row.order?
        apply_order!(db, conn, row) if resolution.theirs?
      elsif row.held_side
        apply_held!(conn, row, resolution, edited_text)
      elsif resolution.theirs?
        if row.scalar?
          apply_scalars!(db, conn, row)
        elsif row.lane
          lane_move!(conn, row)
        elsif cell = row.cell
          write_line!(conn, row, cell_line(db, conn, row, cell, row.theirs_text), nil, typed: false)
        elsif row.guidance?
          Guidance.new(conn).set_line(row.block_stable_id, row.theirs_text, row.theirs_rich_spans)
        else
          write_line!(conn, row, row.theirs_text, row.theirs_rich_spans, typed: false)
        end
        sync_incoming_links!(conn, row) unless row.guidance?
      elsif resolution.edited?
        if cell = row.cell
          typed = BurlMd::TableSource.escape(edited_text.not_nil!.strip)
          write_line!(conn, row, cell_line(db, conn, row, cell, typed), nil, typed: true)
        elsif row.guidance?
          Guidance.new(conn).set_line(row.block_stable_id, edited_text.not_nil!, nil)
        else
          write_line!(conn, row, edited_text.not_nil!, nil, typed: true)
        end
        sync_incoming_links!(conn, row) unless row.guidance?
      end
    end

    # A body line a resolution writes, and who it is recorded as (plan 411,
    # ID1-NAMES; burl-coordinator's ruling, 2026-11-05). Theirs' line
    # arrived in the drain, so it is the drain's; an edited one was typed by
    # the person resolving, so it is this process's writer.
    private def self.write_line!(conn : DB::Connection, row : Pending, text : String,
                                 spans : String?, typed : Bool) : Nil
      Blocks.new(conn).set_text(row.block_stable_id, text, spans)
      line = [{row.block_stable_id, text, spans}]
      if typed
        Attribution.process.try { |writer| Attribution.record_lines!(conn, writer, Notes.new_stable_id, line) }
      else
        Attribution.record_import!(conn, row.import_id, line)
      end
    end

    # Who answered, by the rule `attribution_writes` records its client by:
    # a person's ui or cli is 'person', an agent's mcp is 'agent'. Any other
    # client, and a process with no writer, records nothing, so a client
    # added later does not pass as a person by default.
    private def self.decided_by_for(writer : Attribution::Writer?) : String?
      case writer.try(&.client)
      when "ui", "cli" then "person"
      when "mcp"       then "agent"
      end
    end

    # Stamp `id` as resolved, and say whether **this** caller is the one
    # that did it. False means somebody else got there first and their
    # answer stands.
    #
    # ## Why this is reachable on its own
    #
    # It is not a helper extracted for tidiness; it is the only way the
    # guard can be *asserted*. The race it closes needs another writer to
    # land between `#resolve!`'s `pending` read and this write, and
    # nothing a spec can do from outside `#resolve!` gets in there --
    # call `#resolve!` twice and the second is turned away by the read,
    # exactly as `conflicts_spec`'s "refuses an id that is not an
    # unresolved row" already shows, which is a test of the read and
    # never of the stamp. A spec driving that path against a build with
    # no guard here passes just the same, so it cannot be the evidence
    # that this works.
    #
    # Called twice directly, it can be. `conflicts_spec` does exactly
    # that, and the second call returning **false** is a claim about this
    # `UPDATE` rather than about the read above it.
    def self.claim_resolution!(db : Database, id : Int64,
                               resolution : Resolution) : Bool
      WriteTransaction.open(db.db) { |conn| claim_on(conn, id, resolution) }
    end

    # The claim's `UPDATE`, on a window the caller holds.
    private def self.claim_on(conn : DB::Connection, id : Int64,
                              resolution : Resolution, decided_by : String? = nil) : Bool
      conn.exec(<<-SQL, resolution.to_column, decided_by, id).rows_affected == 1
        UPDATE merge_conflicts
        SET resolved_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), resolution = :resolution,
            decided_by = :decided_by
        WHERE id = :id AND resolved_at IS NULL
        SQL
    end

    # The link re-sync `Theirs` and `Edited` share: either one writes new
    # text into the block, so an incoming `[[Wiki link]]` — brought in by
    # theirs, or typed by the person editing — has to become a real edge
    # the same way it would if it had been typed straight into the note.
    #
    # **Both callers skip it on a guidance row, and that is a statement
    # rather than an omission (#525).** `Notes#sync_links!` takes a
    # *body* -- every one of its call sites hands it one -- and nothing
    # in this store derives an edge from guidance. So a `[[Wiki link]]`
    # in a note's guidance is not a link, and calling this after a
    # guidance write would re-derive the note's edges from a body that
    # did not change: a redundant write whose only lasting effect would
    # be to imply, to the next reader of this file, that guidance text
    # can make edges. If guidance ever should make them, the change is
    # in `Notes`, not a call added here.
    private def self.sync_incoming_links!(conn : DB::Connection, row : Pending) : Nil
      notes = Notes.new(conn)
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
    #   record, written on every discovered drain. Until the next drain
    #   of the same source supersedes it (#392), that import is unwound,
    #   or `CONSUMED_KEEP_DAYS` passes with neither happening. Retired
    #   by `Import.apply!`'s advance, by `Checkout.unwind_imports`'
    #   rewind, and by `Merkle#prune_consumed_records!` — and by nothing
    #   else, in particular not by this method, which is #375.
    # - `import:<id>:base`, `import:<id>:theirs` — the base and theirs
    #   trees `Checkout.unwind_imports` needs, written only when the
    #   import queued something. Until the import's last conflict
    #   resolves. Retired here, or earlier by `Checkout.unwind_imports`.
    #
    # **And if nobody retires `import:<id>:consumed`** — #361's question
    # of any new pin, since one needing hand-retirement is an unbounded
    # leak that reports as nothing. This paragraph used to answer
    # "nobody has to", on the grounds that the record is not bookkeeping
    # *about* a fact but **is** the fact, so it lives exactly as long as
    # what it states. The first half of that is still true and is what
    # stops the obvious fix; the conclusion was wrong, and #392 is the
    # bill. One named root per *drain* is one retained tree per drain,
    # because a pinned root is a GC root — so a file drained daily cost
    # `compact!` a whole tree a day, permanently, with nothing reporting
    # it. What was missing was the observation that the fact itself
    # advances: the next drain of the same source states the same thing
    # about a later tree, which supersedes rather than retires. That
    # leaves only sources that never return, and those age out on
    # `CONSUMED_KEEP_DAYS`.
    #
    # On `conn`, the window `#resolve!` holds for its claim, so the count
    # sees that claim and the unpins commit or roll back with it (plan 280
    # (d)).
    private def self.retire_pins_if_drained(db : Database, conn : DB::Connection,
                                            import_id : String) : Nil
      remaining = conn.scalar(
        "SELECT COUNT(*) FROM merge_conflicts WHERE import_id = :id AND resolved_at IS NULL",
        import_id).as(Int64)
      return unless remaining.zero?
      db.merkle.on_connection(conn) do
        db.merkle.unpin!("import:#{import_id}:base")
        db.merkle.unpin!("import:#{import_id}:theirs")
      end
      # MR-HOLD: the last answer closes the proposal. The consumed record
      # (`consumed_root`, `import:<id>:consumed`) moved when the copy
      # arrived and is not touched here (note 1065, design point A).
      Drains.close!(conn, import_id)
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
    # theirs alone changed is still in this set and still re-applied;
    # the plan already applied it during the drain, so re-applying it is
    # a no-op.
    #
    # Showing it was the other half of that cost, and #385 is where it
    # was paid: this set is still what the row is *about*, but the split
    # between what is still undecided and what is merely context is
    # `.settled_fields`', asked of the live note rather than of the base.
    # Do not narrow this method to make that split easier — the comment
    # in `#apply_scalars!` and the one on `.settled_fields` are two
    # readings of the same cycle row, and both of them break.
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

    # Which of `fields` the note already holds theirs' value for (#385).
    #
    # `#differing_fields` above answers "what is this row about". This
    # answers the different question a *person* in front of the row is
    # asking — **what is still undecided** — and the two are not the same
    # list, which is the whole of this ticket.
    #
    # ## Why not base == mine
    #
    # #385 proposed splitting the set the way the plan does: base == mine
    # means theirs moved the field alone, so the drain already applied it
    # and it is context; anything else is contested and is the question.
    # That reading is wrong, and it is wrong on the one row shape whose
    # existence is the reason uncontested fields are kept here at all.
    #
    # On a **tree-move cycle row** (#358) base and mine agree about
    # `parent` — mine never moved this note, it moved a different one —
    # so `parent` reads as "theirs moved it alone, already applied". It
    # was not applied: `Import::Pass#update` refused that one write and
    # queued instead, which is why the row exists. Measured on the
    # fixture, a cycle row queued with an icon beside it has *two*
    # fields that both satisfy base == mine, of which the icon really
    # was applied and `parent` really was not. So base == mine cannot
    # tell the question from the context; it can only tell which side
    # moved, which is an engine fact and not the person's question.
    #
    # ## What the live note can answer that three hashes cannot
    #
    # "Does the note hold theirs' value for this field, right now" is
    # exactly the question, and it is one read away. It gets the cycle
    # row right (`parent` differs from theirs, so it is asked; the icon
    # matches theirs, so it is settled), it gets an ordinary row right
    # (a contested field kept mine, so it differs from theirs and is
    # asked), and it stays right for a row that has sat in the queue
    # while somebody edited the note underneath it — which no comparison
    # between three frozen objects can do.
    #
    # It was also claimed here as "the only reading under which every
    # line of `mine_text` is true", and **that was half of it** (#384).
    # Narrowing removes the lines the *drain* had already replaced, and
    # says nothing about a line home replaced afterwards: edit a
    # settled field after the drain and it correctly returns to the
    # question, still beside a `mine` line reading `mine_hash`'s
    # queue-time value rather than what was just typed. Which side is
    # read live is the module comment's subject and is a separate
    # decision from this one; both are needed, and this method is only
    # the first.
    #
    # `rich_spans` used to be a deliberate near-miss here: `#apply_scalars!`
    # never wrote it, so it could never settle and was always asked --
    # honest about the state while overstating what the button would
    # do. Since #506 it settles like any other field once the note holds
    # theirs' spans, and the case that argument was really about -- the
    # texts differ, so the offsets cannot be taken -- is a refusal there
    # rather than a silent skip, so a row asking about it is a row the
    # button will either honour or decline out loud.
    #
    # A note that is gone (or has never been hashed) settles nothing:
    # everything stays in question, which is the conservative half and
    # keeps a row readable rather than silently emptying it.
    private def self.settled_fields(live : Merkle::NoteObject?,
                                    theirs : Merkle::NoteObject,
                                    fields : Array(String)) : Array(String)
      return [] of String unless live
      fields.select { |f| field_of(live, f) == field_of(theirs, f) }
    end

    # The live note as an object, so `#field_of` can read it with the
    # same vocabulary it reads base, mine and theirs with.
    #
    # Resolved once in `#pending` and handed to both callers rather than
    # asked twice: `.settled_fields` cuts the field list with it, and
    # `mine_text` is then *rendered* from it (#384). Two reads would be
    # two answers the instant another writer landed between them — and
    # ADR-0015 means another writer is an ordinary event, not a race
    # somebody has to arrange.
    #
    # Through `note_hashes` rather than through the `notes` row, and that
    # is not laziness: `parent` is a **stable id** in a note object and a
    # rowid in the table, so a column read would have to resolve one to
    # the other and would be the only place in this file doing it. Every
    # mutation in `Burl::Notes` ends in `Merkle#touch!` and `Import`
    # ends in `#rebuild!`, so the stored hash is current by the same
    # invariant everything else here trusts.
    private def self.live_note_object(db : Database,
                                      note_stable_id : String) : Merkle::NoteObject?
      id = Notes.new(db.db).resolve_stable_id(note_stable_id) || return nil
      hash = db.merkle.hash_of(id) || return nil
      db.merkle.note_object(hash)
    end

    # The fields as text, one `name: value` per line — what a resolver
    # shows where a block conflict shows the block. Given `asked_fields`
    # since #385, never the whole differing set.
    #
    # Called with three different objects and it does not know which:
    # base's and theirs' come off their hashes, mine's is the *live*
    # note since #384. Keeping that decision at the call site is what
    # makes it one line there rather than a fourth parameter here.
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
      when "archived"   then note.archived ? "1" : "0"
      when "deleted"    then note.deleted ? "1" : "0"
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
    private def self.apply_scalars!(db : Database, conn : DB::Connection, row : Pending) : Nil
      # Unguarded (plan 285): resolving is applying a decision about a note
      # that may already be archived, and a refusal would strand the row.
      notes = Notes.new(conn, bypass: ReadOnly::Bypass::ConflictResolver)
      note_id = notes.resolve_stable_id(row.note_stable_id) ||
                raise Error.new("no note #{row.note_stable_id}")
      base_bin, mine_bin, theirs_bin = conn.query_one(
        "SELECT base_hash, mine_hash, theirs_hash FROM merge_conflicts WHERE id = :id",
        row.id, as: {Bytes?, Bytes?, Bytes})
      base_hash, mine_hash, theirs_hash =
        Merkle.hex?(base_bin), Merkle.hex?(mine_bin), Merkle.hex(theirs_bin)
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

      # **`rich_spans` is taken only over text that is theirs' already**,
      # and refused otherwise -- the last arm below, and the one this
      # method used to skip without saying so (#506). Note-level spans
      # are offsets into the note's body: this note's text is whatever
      # the block pass left, and theirs' spans index theirs' text.
      # Writing one over the other is precisely the corruption the
      # engine's rich-spans carve-out exists to prevent -- it queues a
      # formatted block *without* attempting a text merge, on the
      # grounds that no text merge can reposition a span -- and resolving
      # as theirs across differing text would be that same unsound
      # reposition wearing a person's click as authority. So where the
      # bodies differ this refuses, before anything is applied, the way
      # the cycle above does: the row stays queued, the tree stays as it
      # was, and the reason points at the editor, where text and its
      # formatting move together.
      #
      # Where the bodies are byte-identical there is nothing for that
      # argument to protect: theirs' offsets index exactly the text home
      # holds, and skipping them is a plain loss. That case used to be
      # the whole of it -- the arm was absent, the row was marked
      # resolved having applied nothing, and the only trace was
      # `#settled_fields` noting the field could never settle. A row
      # this method cannot honour is refused, never quietly answered.
      #
      # Texts, not block hashes: a block object hashes its spans too, so
      # two blocks spelling the same words with different formatting
      # hash apart, and that is the very case this arm is for.
      if fields.includes?("rich_spans")
        home_text = Blocks.new(conn).of(note_id).map(&.text)
        theirs_text = theirs.blocks.map { |h| db.merkle.block_object(h).text }
        unless home_text == theirs_text
          raise Refused.new(row.id,
            "theirs' formatting is a set of offsets into theirs' text, and this " \
            "note's text is not theirs' text -- it changed here, or on both sides. Taking it " \
            "would style whatever words now sit at those offsets. Resolve as mine, " \
            "or take the formatting in the editor, where the text and its " \
            "formatting move together.")
        end
      end

      # Taking theirs' title goes through `Notes#rename`, which refuses a
      # title that folds to nothing (plan 285, BUG NULTITLE): a peer that
      # predates the fold can hold one. Refused here, before any field is
      # written, so the panel shows why under the row rather than the
      # rename raising part way through.
      if fields.includes?("title") && !theirs.title.empty? && Notes.fold_title(theirs.title).empty?
        raise Refused.new(row.id,
          "theirs' title is only control characters and spaces, and a note " \
          "title must keep some text. Resolve as mine, or rename the note.")
      end

      fields.each do |field|
        case field
        when "title"      then notes.rename(note_id, theirs.title)
        when "format"     then notes.set_format(note_id, theirs.format)
        when "extension"  then notes.set_extension(note_id, theirs.extension)
        when "icon"       then notes.set_icon(note_id, theirs.icon)
        when "rich_spans" then notes.set_rich_spans(note_id, theirs.rich_spans)
        end
      end
      # `archived` is never written from theirs: the flag follows the
      # note's place, and no writer sets one half alone (plan 280, slice
      # 2; #562). With `parent`, the move below settles it. Without, the
      # note is archived in theirs by ancestry, and its folder's own row
      # carries that archive, so the flag stays what the note's place
      # says here (burl-coordinator's application of Paul's "The place
      # wins").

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
        # Theirs deleted the note, or restored it (ADR-0066): it goes into
        # or out of Deleted the way a delete or a restore takes it, with
        # `deleted` on the note and its subtree. Out of Deleted, the field
        # comes off first, so the move is a live note's.
        live_deleted = notes.find(note_id).try(&.deleted?) || false
        if theirs.deleted && !live_deleted && (into = parent_id)
          notes.delete_into!(note_id, into, theirs.sort_key)
          notes.mark_deleted!(note_id)
        else
          notes.clear_deleted!([note_id] + notes.subtree(note_id, Int32::MAX).map(&.id)) if live_deleted && !theirs.deleted
          notes.move(note_id, parent_id, theirs.sort_key)
        end
        # The note and everything under it take the flag their new place
        # says (plan 280, CASCADEDRAIN R): taken under a folder archived
        # here since, it is flagged rather than refused, and taken out of
        # the Archive it comes back live (Paul: "The place wins").
        Archive.misplaced(conn, note_id).each { |(id, archived)| notes.set_archived(id, archived) }
      elsif fields.includes?("sort_key")
        notes.move(note_id, notes.find(note_id).try(&.parent_id), theirs.sort_key)
      end
    end
  end
end
