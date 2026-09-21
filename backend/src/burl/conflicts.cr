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
    # `theirs_text` was never nil until #567: a row exists precisely to
    # carry an incoming side, so the side was always there to show. A
    # tag bump falsified that -- the row still names an incoming
    # object and this build can no longer parse it -- so theirs is now
    # nilable too, for a third reason that is neither of the two
    # above: not "no ancestor" and not "mine deleted it", but
    # "unreadable here". `#unreadable?` is how a surface tells them
    # apart.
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
      # `theirs_text` is nil **only** when this build cannot read the
      # object the row names -- see `unreadable_reason` below and #567.
      # It used to be non-nil, with the sentence *"a row exists
      # precisely to carry an incoming side"*, and that sentence was
      # true of every row this code could produce until a tag bump left
      # a queued row naming an object the parser refuses. It is
      # falsified here deliberately rather than left standing.
      theirs_text : String?,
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
      # Why this build cannot read the row's incoming side (#567), or
      # nil when it can. Set together with a nil `theirs_text` and only
      # with it: the pair is the row's degraded state, and neither half
      # means anything on its own.
      #
      # A *sentence* rather than a flag, because every surface that
      # lists a row wants to say why. `burl conflicts` already has a
      # `:` convention for a note about a side as against `|` for
      # somebody's text, and a panel that greys a row without a reason
      # is a panel somebody files a bug about.
      unreadable_reason : String? = nil do
      # Can this build read the row's incoming side?
      #
      # **Read this, never `theirs_text.nil?` directly.** They are the
      # same fact today and a surface that asks the field is asking
      # about a string; one that asks this is asking about the row.
      def unreadable? : Bool
        !unreadable_reason.nil?
      end

      def scalar? : Bool
        scalar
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
      rows = [] of Tuple(Int64, String, String, String?, String, String?, String?, String, String?, String, String?, String)
      db.db.query(<<-SQL) do |rs|
        SELECT c.id, c.import_id, c.note_stable_id, n.title, c.block_stable_id,
               c.base_hash, c.mine_hash, c.theirs_hash,
               COALESCE(b.text, g.text), c.created_at, n.format, c.block_set
        FROM merge_conflicts c
        LEFT JOIN notes n ON n.stable_id = c.note_stable_id
        LEFT JOIN blocks b ON b.stable_id = c.block_stable_id AND c.block_set = 'body'
        LEFT JOIN guidance_blocks g ON g.stable_id = c.block_stable_id AND c.block_set = 'guidance'
        WHERE c.resolved_at IS NULL
        ORDER BY c.created_at, c.id
        SQL
        rs.each do
          rows << {rs.read(Int64), rs.read(String), rs.read(String), rs.read(String?),
                   rs.read(String), Merkle.hex?(rs.read(Bytes?)), Merkle.hex?(rs.read(Bytes?)),
                   Merkle.hex(rs.read(Bytes)),
                   rs.read(String?), rs.read(String), rs.read(String?), rs.read(String)}
        end
      end

      rows.map do |(id, import_id, note_sid, title, block_sid, base_h, mine_h, theirs_h, live_text, created, format, set)|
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
        begin
          if scalar
            base_o = base_h.try { |h| db.merkle.note_object(h) }
            mine_o = mine_h.try { |h| db.merkle.note_object(h) }
            theirs_o = db.merkle.note_object(theirs_h)
            live_o = live_note_object(db, note_sid)
            fields = differing_fields(base_o, mine_o, theirs_o)
            settled = settled_fields(live_o, theirs_o, fields)
            asked = fields - settled
            Pending.new(id, import_id, note_sid, title, block_sid, true, false,
              base_o.try { |o| render_fields(o, asked) },
              mine_o.try { |o| render_fields(live_o || o, asked) },
              render_fields(theirs_o, asked), asked, settled, created, nil, set)
          else
            theirs_b = db.merkle.block_object(theirs_h)
            Pending.new(id, import_id, note_sid, title, block_sid, false, view,
              base_h.try { |h| db.merkle.block_object(h).text },
              mine_h.try { |h| live_text || db.merkle.block_object(h).text },
              theirs_b.text,
              [] of String, [] of String, created, theirs_b.rich_spans, set)
          end
        rescue e : Merkle::Error
          # #567. A queued row names objects by hash, and a
          # serialisation bump leaves those bytes in the store written
          # in a tag this build's parser refuses. The row is not
          # malformed and nothing is missing -- `object(hash)` finds it
          # and `.parse_note` raises on the tag.
          #
          # **Per row rather than around the loop, and the difference is
          # the whole point.** Raising here used to take the whole
          # listing down, so one stranded row hid every other queued
          # conflict in the file -- including block rows, which a note
          # tag bump cannot touch. The person lost the resolver, not one
          # row. This returns the rest and marks this one.
          #
          # `Merkle::Error` only. A `SQLite3::Exception` is the store
          # being broken rather than the row being unreadable, and
          # swallowing it here would turn a damaged database into a
          # panel full of greyed rows.
          Pending.new(id, import_id, note_sid, title, block_sid, scalar, view,
            nil, nil, nil, [] of String, [] of String, created, nil, set,
            "this build cannot read the incoming side: #{e.message}")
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
                      edited_text : String? = nil) : Nil
      row = pending(db).find { |p| p.id == id }
      raise Error.new("no unresolved conflict #{id}") unless row
      # #567. A row this build cannot read cannot be resolved either:
      # `Mine` writes nothing and would stamp it resolved against a
      # side nobody has seen, and `Theirs`/`Edited` write text that is
      # not in hand. Refused as a `Refused` rather than an `Error`
      # because it is a precondition a person can act on -- upgrade or
      # re-drain -- and `Refused` is what the panel renders as a
      # sentence instead of a write failure.
      if row.unreadable?
        raise Refused.new(id, row.unreadable_reason.not_nil!)
      end

      if resolution.edited?
        raise Error.new("Edited resolution for conflict #{id} needs edited_text") unless edited_text
        if row.scalar?
          raise Error.new("Edited does not apply to note-scalar conflict #{id} — " \
                          "it differs by field (title/icon/format/parent), not by a " \
                          "single span of text; resolve with Mine or Theirs instead")
        end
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
      if resolution.theirs?
        if row.scalar?
          apply_scalars!(db, row)
        else
          # #567. Bound once, with the nil case raising rather than
          # `not_nil!`, because this is the **write** — the one place a
          # nil `theirs_text` would not be a blank panel but a
          # placeholder stored over the person's own line, in a
          # transaction that commits.
          #
          # `resolve!` refuses an unreadable row before reaching here,
          # so this cannot fire today and is **not** a guard that can be
          # deleted as unreachable: it is the backstop for a second
          # caller, and the type is what makes it compulsory rather
          # than optional. The refusal above is the sentence a person
          # reads; this is the one that stops a write.
          # **This cannot be witnessed while the refusal above exists,
          # and that is ledgered rather than tested.** `resolve!` turns
          # an unreadable row away before the dispatch, so no scenario
          # can reach this line with `theirs_text` nil. It is defence in
          # depth for a second caller, not a live guard — an example
          # written to "prove" it could never go red.
          theirs = row.theirs_text ||
                   raise Error.new("conflict #{row.id}: refusing to write an unreadable " \
                                   "incoming side over the note's own text")
          if row.guidance?
            Guidance.new(db.db).set_line(row.block_stable_id, theirs, row.theirs_rich_spans)
          else
            Blocks.new(db.db).set_text(row.block_stable_id, theirs, row.theirs_rich_spans)
          end
        end
        sync_incoming_links!(db, row) unless row.guidance?
      elsif resolution.edited?
        if row.guidance?
          Guidance.new(db.db).set_line(row.block_stable_id, edited_text.not_nil!, nil)
        else
          Blocks.new(db.db).set_text(row.block_stable_id, edited_text.not_nil!, nil)
        end
        sync_incoming_links!(db, row) unless row.guidance?
      end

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
      # resolver is the one that claimed it. Inside a `WriteTransaction`
      # rather than bare, because that is the refusal discipline every
      # other write on this file follows (#316, #319, #341's sixteen).
      #
      # **After the apply, deliberately, and it leaves one hole open.**
      # A guarded claim *before* the apply would stamp `theirs` and then
      # leave theirs half-applied if a `Notes` mutator refused partway,
      # which is worse than what this fixes. The price of claiming after
      # is that a `Theirs` losing the race has already written theirs'
      # scalars by the time it finds the row taken: the note holds
      # theirs, the queue honestly records the other resolver's answer,
      # and the raise is what tells somebody the two disagree. Closing
      # that would mean holding one window across `Notes#rename`,
      # `#set_extension` and `#move`, each of which opens its own --
      # the restructuring #415 deliberately leaves out, and which
      # `WriteTransaction.open` already steps aside for when handed a
      # `DB::Connection` if it is ever done.
      unless claim_resolution!(db, id, resolution)
        raise Error.new(
          "conflict #{id} was resolved by another writer before this answer could be " \
          "recorded; the queue keeps that answer, not this one. Re-read the conflict " \
          "list before deciding again")
      end

      retire_pins_if_drained(db, row.import_id)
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
      changed = WriteTransaction.open(db.db) do |conn|
        conn.exec(<<-SQL, resolution.to_column, id).rows_affected
          UPDATE merge_conflicts
          SET resolved_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), resolution = :resolution
          WHERE id = :id AND resolved_at IS NULL
          SQL
      end
      changed == 1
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
    # **#567: this method is safe by ACCIDENT and a tidy-up would break
    # it.** It re-reads `base_hash`/`mine_hash`/`theirs_hash` from
    # `merge_conflicts` rather than using the `Pending` row it was
    # handed, so on a row whose objects this build cannot parse it
    # raises at `note_object` **before writing anything**.
    #
    # Using `row`'s already-resolved fields would look like an obvious
    # simplification -- the caller has them, why fetch them again -- and
    # would turn this into a second writer of an unreadable side, beside
    # the block path `resolve!` guards. `resolve!` refuses such a row
    # first, so neither fires today; that refusal is the guard, and this
    # is the reason not to remove the redundancy it hides behind.
    private def self.apply_scalars!(db : Database, row : Pending) : Nil
      notes = Notes.new(db.db)
      note_id = notes.resolve_stable_id(row.note_stable_id) ||
                raise Error.new("no note #{row.note_stable_id}")
      base_bin, mine_bin, theirs_bin = db.db.query_one(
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
        home_text = Blocks.new(db.db).of(note_id).map(&.text)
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

      fields.each do |field|
        case field
        when "title"      then notes.rename(note_id, theirs.title)
        when "format"     then notes.set_format(note_id, theirs.format)
        when "extension"  then notes.set_extension(note_id, theirs.extension)
        when "icon"       then notes.set_icon(note_id, theirs.icon)
        when "rich_spans" then notes.set_rich_spans(note_id, theirs.rich_spans)
        when "archived"   then notes.set_archived(note_id, theirs.archived)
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
    end
  end
end
