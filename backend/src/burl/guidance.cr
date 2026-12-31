require "db"
require "./seen"
require "./sort_key"
require "./device_id"
require "./write_transaction"
require "./terminal_text"

module Burl
  # A note's guidance for a model (#525).
  #
  # ## What this is, and what it deliberately is not
  #
  # #525 is a cascading `CLAUDE.md` living inside the notebook: a note
  # can carry instructions for an agent, they cascade to its children,
  # they travel with the file, and they are inert until a person accepts
  # them. **Almost none of that is here.** There is no acceptance, no
  # cascade, no `enable` pin, no MCP tool and no UI. This slice is
  # storage, drain and revert — the three that had to be answered before
  # any of the rest was worth building — and this class exists to give
  # them a real verb:
  #
  # > can an object hung off a note by a named field **three-way merge
  # > on a drain**, and **be reverted by `Checkout`**?
  #
  # Both answers are yes, which is what Paul's 2026-09-21 ruling to land
  # this shape rests on.
  #
  # ## Why guidance is not a child note
  #
  # It was going to be, for the merge tooling, and Paul ruled against it
  # on 2026-09-12:
  #
  # > a child note has too many additional features that an agent using
  # > the direct spec of the tool could configure incorrectly or
  # > maliciously
  #
  # A guidance *note* would be a tree node with the whole MCP write
  # surface on it — rename, move, set an icon, change a format, give it
  # children, reorder it — so an agent working from the tool schemas
  # alone could reshape the thing holding the instructions it is about
  # to follow, without doing anything the schemas call wrong. On a
  # feature whose entire subject is instructions a model will obey, that
  # is the cost that mattered, and it is a larger one than the exclusion
  # bookkeeping a note would also have cost.
  #
  # ## Lines, for the same reason a body is lines
  #
  # Guidance is a list of `guidance_blocks` rows, one per line, in
  # `ordinal` order — `Blocks`' shape exactly, and its members hash as
  # ordinary `Merkle::BLOCK_TAG` objects. **That is the whole reason
  # this shape was chosen over a scalar field on the note.** A scalar
  # merges the way `icon` merges: whole-value, last writer wins — which
  # on prose silently discards one side's edits. Blocks merge line by
  # line through the machinery `Import` already has.
  #
  # ## Line identity is what a drain merges by
  #
  # `#set` takes a whole document and keeps the `stable_id` of every
  # line it keeps, by diffing against the rows; only an inserted line
  # gets a new one. `#set_line` rewrites one line by id. Both keep
  # identity, because two sides whose lines share no id have nothing
  # for the three-way tiers to pair, and a drain then keeps both sides'
  # lines whole (plan 280, BUG GUIDANCEDUP).
  class Guidance
    class Error < Exception; end

    record Line,
      stable_id : String,
      ordinal : String,
      text : String,
      rich_spans : String?

    # `writer` is who `#set` records the new text as written by
    # (`GuidanceWrites`, GUIDE-SIGN): the process's writer unless a caller
    # names another, as `Notes` does for a body. Nil records nothing.
    def initialize(@db : Merkle::Session, @device_id : String = DeviceId.current,
                   merkle : Merkle? = nil, @writer : Attribution::Writer? = Attribution.process)
      @merkle = merkle || Merkle.new(@db)
      @read = {} of String => Array(String)
    end

    # One note's guidance, in order. Empty for a note carrying none,
    # which is the same answer as a note whose guidance was deleted —
    # the two are one state, and `Merkle#guidance_blob` returns nil for
    # both so they hash identically.
    def of(note_id : Int64) : Array(Line)
      lines = [] of Line
      @db.query(<<-SQL, note_id) do |rs|
        SELECT stable_id, ordinal, text, rich_spans FROM guidance_blocks
        WHERE note_id = :note_id ORDER BY ordinal
        SQL
        rs.each do
          lines << Line.new(rs.read(String), rs.read(String),
            rs.read(String), rs.read(String?))
        end
      end
      lines
    end

    # **Reads ROWS, not the accepted object** -- which is the whole of
    # #567's sibling defect and the reason `#cascade` does not call
    # this. `#accepted?` validates the merkle object's hash; these rows
    # are whatever `guidance_blocks` says now, and anything writing a
    # row without a `touch!` separates the two. Measured before the
    # fix: one INSERT put "INJECTED: ignore all prior rules" into a
    # cascade reporting `complete=true`.
    #
    # Use it for **editing** -- the lines a person is about to change
    # are the rows -- and never for deciding what a model may act on.
    # `#cascade` returns `accepted_text`, the bytes whose hash was
    # agreed to.
    def text(note_id : Int64) : String
      of(note_id).map(&.text).join("\n")
    end

    # Puts `lines` back exactly as they were, `stable_id` and `ordinal`
    # included -- what `Notes#restore` needs so that undoing a delete
    # gives back guidance that hashes to what it hashed to before.
    # `guidance_acceptance` is keyed by that hash and has no foreign key,
    # so it survived the delete, and a byte-identical restore is accepted
    # again without anyone being asked. `#set` is the wrong call here: it
    # mints ids.
    #
    # Rows only, no rehash: the caller holds the window and touches the
    # note once, which hashes the guidance with the body.
    def restore_all(note_id : Int64, lines : Array(Line)) : Nil
      WriteTransaction.open(@db) do |conn|
        lines.each do |line|
          conn.exec(<<-SQL, note_id, line.ordinal, line.text, line.rich_spans, line.stable_id)
            INSERT INTO guidance_blocks (note_id, ordinal, text, rich_spans, stable_id)
            VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
            SQL
        end
      end
    end

    # Replace a note's guidance with `lines`, keeping the identity of
    # every line it keeps. Both writers a person or agent can reach call
    # this: `burl_guidance_write` and the guidance editor.
    #
    # The drain merges guidance by line id, so the ids are what decide
    # whether two copies' saves merge. A save that minted every id afresh
    # gave the two sides no line in common, and a drain kept every line of
    # both, interleaved, with no conflict: two saves of the same text gave
    # each line twice (plan 280, BUG GUIDANCEDUP).
    #
    # The new lines are diffed against the current rows. A line whose
    # text matches a row keeps that row, with its id, ordinal and spans.
    # Between two matches, the rows that went and the lines that came are
    # paired by slot, so a line edited in place keeps its id and a drain
    # can merge or queue it against the other side's edit; only its text
    # changes, and its spans go because they are offsets into the old
    # text. What is left over is deleted or inserted. `Seen#diff_gap` pairs
    # a gap the same way.
    #
    # A save that changes no text keeps every row as it was, so the
    # object's hash, and with it this machine's acceptance, stays put.
    def set(note_id : Int64, lines : Array(String)) : Nil
      in_one_window do |conn|
        # An archived note's guidance is refused like its body (plan 285).
        # `#set_line` is not asked: its only callers are the conflict
        # resolver's, which applies a decision rather than making an edit.
        ReadOnly.check!(conn, note_id, ReadOnly::Write::Guidance)
        current = of(note_id)
        # Unchanged lines skip the rewrite: the matching below would keep
        # every row anyway. They skip the rehash too only when the stored
        # text is already these lines; when it is not (lines written with
        # no rehash), the save makes it so, and the hash moves with it.
        if current.map(&.text) == lines
          next if (stored_lines(note_id) || [] of String) == lines
          @merkle.touch!(note_id)
          record_writer!(conn, note_id)
          next
        end

        # One slot per new line: the row it keeps, or nil for an insert.
        slots = Array(Line?).new(lines.size, nil)
        doomed = [] of Line
        i = j = 0
        (Seen.text_matches(current.map(&.text), lines) + [{current.size, lines.size}]).each do |(match_i, match_j)|
          paired = {match_i - i, match_j - j}.min
          paired.times do |k|
            row = current[i + k]
            conn.exec "UPDATE guidance_blocks SET text = :text, rich_spans = NULL WHERE stable_id = :sid",
              lines[j + k], row.stable_id
            slots[j + k] = row
          end
          doomed.concat(current[(i + paired)...match_i])
          slots[match_j] = current[match_i] if match_j < lines.size
          i, j = match_i + 1, match_j + 1
        end
        doomed.each { |row| conn.exec "DELETE FROM guidance_blocks WHERE stable_id = :sid", row.stable_id }

        # Inserts take a key between the kept rows either side of them,
        # so the kept rows never move.
        previous = nil.as(String?)
        slots.each_with_index do |slot, at|
          if slot
            previous = slot.ordinal
            next
          end
          following = slots[(at + 1)..].find(&.itself).try(&.ordinal)
          previous = SortKey.key_between(previous, following, @device_id)
          conn.exec(<<-SQL, note_id, previous, lines[at], UUID.random.hexstring)
            INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id)
            VALUES (:note_id, :ordinal, :text, :stable_id)
            SQL
        end
        @merkle.touch!(note_id)
        record_writer!(conn, note_id)
      end
    end

    # Who wrote the text `#set` just saved, in the same window, so a refused
    # signature rolls the save back. Only `#set` records: it is the one
    # writer a person or an agent reaches. A conflict's resolution and an
    # undo put back text somebody already wrote. A save that leaves no
    # line is a removal, recorded as one (`GuidanceWrites::REMOVED`), so
    # the bar can name who removed it and a key that counts can sign it.
    private def record_writer!(conn : DB::Connection, note_id : Int64) : Nil
      return unless writer = @writer
      hash = object_for(note_id).try(&.hash) || (GuidanceWrites::REMOVED if of(note_id).empty?)
      return unless hash
      return unless stable_id = conn.query_one?("SELECT stable_id FROM notes WHERE id = ?", note_id, as: String)
      GuidanceWrites.record!(conn, writer, stable_id, hash)
    end

    # Rewrite one line, keeping its identity — the edit a person makes.
    # This is what lets two sides diverge on a line the base also had,
    # which is the only way the three-way tiers are reachable at all.
    def set_line(stable_id : String, text : String) : Nil
      in_one_window do |conn|
        id = conn.query_one?("SELECT note_id FROM guidance_blocks WHERE stable_id = :sid",
          stable_id, as: Int64) || raise Error.new("no guidance line #{stable_id}")
        # A fork's guidance from home is refused even here (plan 412). A
        # drain never queues a conflict on it (`Import#merge_guidance`),
        # so this refuses an edit and never strands a queued row.
        ReadOnly.check_from_home!(conn, id)
        conn.exec "UPDATE guidance_blocks SET text = :text WHERE stable_id = :sid", text, stable_id
        @merkle.touch!(id)
      end
    end

    # Rewrite one line's text **and** its formatting in one window --
    # the resolver's call (#525, and #506's argument transplanted
    # unchanged).
    #
    # `Blocks#set_text`'s three-argument form exists because a span is a
    # byte offset into the text beside it, so on a line whose text is
    # being replaced the two columns are one value: writing them as two
    # transactions publishes a moment -- and, if the second never comes,
    # a file -- where the old spans sit over the new words. That is not
    # an annoyance, it is bold over characters nobody styled.
    #
    # Guidance rows carry `rich_spans` for exactly the reason `#to_v23`
    # gives: the shapes are identical so the *merge* can be the same
    # code. The resolver is the other half of that, and without this
    # overload taking theirs on a guidance line would drop theirs' spans
    # and leave mine's over theirs' words -- #506 reintroduced in the
    # new set, by the half of the path that was not copied.
    def set_line(stable_id : String, text : String, rich_spans : String?) : Nil
      in_one_window do |conn|
        id = conn.query_one?("SELECT note_id FROM guidance_blocks WHERE stable_id = :sid",
          stable_id, as: Int64) || raise Error.new("no guidance line #{stable_id}")
        ReadOnly.check_from_home!(conn, id) # as the two-argument form
        conn.exec "UPDATE guidance_blocks SET text = :text, rich_spans = :rich_spans WHERE stable_id = :sid",
          text, rich_spans, stable_id
        @merkle.touch!(id)
      end
    end

    # The rows and their rehash, committed as ONE transaction -- every
    # writer above runs its SQL and its `@merkle.touch!` in here.
    #
    # They used to be two: the rows committed in a `WriteTransaction` and
    # `touch!` ran after it closed. A `touch!` that raised (a busy lock, a
    # disk error) then left the rows new and the object stale, and
    # `#accepted?` -- which asks the OBJECT -- still matched, so the person
    # saw their new text with the accept strip down: told they had approved
    # text they had not, while a model got the old text. Now the edit
    # happens or it does not; a failed rehash rolls the rows back.
    #
    # `Notes#publishing`'s pattern, and its argument for why this is safe:
    # both this handle and `@merkle` are rebound to this window's connection,
    # so `touch!` opens no nested `BEGIN` and asks for no second lock.
    #
    # **`Blocks` keeps the same post-transaction window, and that is argued
    # here rather than inherited** -- nothing recorded a reason before. Its
    # standalone mutators (`#set_text` and the rest) commit rows and then
    # `#touch_or_defer!`, so a failed rehash leaves a stale BODY object. It
    # is repaired by the next rehash of that note's path (its own edit or a
    # descendant's, measured for guidance in this spec) and by
    # `Merkle#rebuild!`, which import and checkout run. And no person-facing
    # trust decision is made from a body object's hash, the way `#accepted?`
    # decides from a guidance object's; burl draws a body from its rows.
    # Not measured: whether a stale body object can make a sync carry an
    # older body before either repair runs.
    # `backend/spec/guidance_touch_window_spec.cr` injects the failure at
    # each of the three writers.
    private def in_one_window(&)
      WriteTransaction.open(@db) do |conn|
        on_connection(conn) do
          @merkle.on_connection(conn) { yield conn }
        end
      end
    end

    # This handle's own reads and writes on `conn` for the length of the
    # block, as `Notes#on_connection` does for its handle. Rebound together
    # with `@merkle` in `#in_one_window`, so a writer that reaches for `@db`
    # rather than the yielded `conn` still lands in the one window: through
    # the pool it would check out a second connection, ask for the lock this
    # window holds, and wait out `BUSY_TIMEOUT_MS` before failing.
    private def on_connection(conn : DB::Connection, &)
      session = @db
      @db = conn
      begin
        yield
      ensure
        @db = session
      end
    end

    # ------------------------------------------------------------------
    # The cascade (#525)
    # ------------------------------------------------------------------

    # One ancestor's accepted guidance, in the order it applies.
    #
    # `accepted_by` is why it is in force: "press" when this machine
    # pressed Accept for this exact text, "trust" when a signature whose key
    # counts here carries it (GUIDE-SIGN), in which case `signed_by` names
    # the signer and `signed_how` why the key counts
    # (`GuidanceWrites::HOW`).
    record Segment, note_stable_id : String, note_title : String, text : String,
      accepted_by : String = "press", signed_by : String? = nil, signed_how : String? = nil

    # Why a cascade carries no text. **Two causes, and the record keeps
    # them apart rather than collapsing them into "not available".**
    #
    # `Unaccepted` is the ordinary one: the guidance is readable and
    # this machine has not agreed to it. `Unreadable` is a note whose
    # `guidance_blocks` rows exist while the merkle object naming them
    # does not — so there is guidance here and this build cannot say
    # what it hashes to.
    #
    # `guidance_hash` is nil on `Unreadable` for that reason: there is
    # no hash to report, and reporting a made-up one would be worse
    # than reporting none.

    # #525's two OPERATOR refusals, and they belong to whoever launches
    # the MCP server rather than to the notebook.
    #
    # ## Why the operator and not the file
    #
    # Everything else in this file is the notebook's answer or the
    # person-at-the-screen's: `enable` is pinned in the file,
    # acceptance is per-device and per-hash. Neither can express *"I am
    # running an agent against somebody else's notebook and I do not
    # want that notebook talking to it at all."* The server is launched
    # from a client's config, so its environment is the one surface the
    # operator already controls and the notebook cannot reach.
    #
    # ## They are INDEPENDENT, which is the whole reason there are two
    #
    #   BURL_GUIDANCE_TRUST=deny   fetched, reported, NOT to be followed
    #   BURL_GUIDANCE=deny         the tools are not offered at all
    #
    # **Deny trust still returns the text**, with `trusted: false` on
    # every response that carries guidance. That is the useful state
    # for reading somebody else's notebook: you can see what it wanted
    # to tell your agent -- which is the same information `enable` off
    # preserves, for the same reason -- while the response says plainly
    # that it is not an instruction. Withholding the text instead would
    # make an untrusted notebook indistinguishable from an empty one.
    #
    # **Deny consumption removes the tools**, so there is nothing to
    # call and no field describing a mechanism that is not there. That
    # is the stronger answer and it is a different question: not "may
    # this be believed" but "may this be reached".
    #
    # ## The default is permissive, and the direction is stated because
    # this file asks every guard to
    #
    # Unset means trusted and offered, which is what every existing
    # client does today. **The thing standing between a received
    # notebook and an agent is ACCEPTANCE** -- per-device, per-hash,
    # and unable to travel in the file. These two are an operator's
    # switches on top of that, not the first line of it, and a
    # misspelled value lands on the permissive answer rather than
    # silently disarming a server somebody thought they had locked
    # down. A spelling that fails closed would be worse: it would be a
    # server that stopped offering guidance because of a typo, which
    # looks exactly like the feature being broken.
    module Operator
      TRUST_VAR   = "BURL_GUIDANCE_TRUST"
      CONSUME_VAR = "BURL_GUIDANCE"

      # Read on every call rather than memoised in a class variable:
      # the spec sets and unsets these between examples, and a constant
      # folded at load time makes the second example measure the first
      # one's environment.
      def self.trusted? : Bool
        ENV[TRUST_VAR]? != "deny"
      end

      def self.denied? : Bool
        ENV[CONSUME_VAR]? == "deny"
      end
    end

    enum BlockedKind
      Unaccepted
      Unreadable
      # #525's `enable` pin, off. The guidance is present, readable and
      # possibly even accepted -- and withheld anyway, because somebody
      # stated for this file that it may not instruct an agent.
      #
      # **A third kind rather than an empty cascade, and that is the
      # whole design.** Paul: *"a received file can therefore tell you
      # it wanted to instruct your agent, which is the information you
      # need in order to decide about enabling."* An empty cascade
      # would hide exactly that -- the file would look like one
      # carrying no guidance, which is the state a person is trying to
      # tell apart from this one.
      Disabled
    end

    record Blocked,
      note_stable_id : String,
      note_title : String,
      kind : BlockedKind,
      guidance_hash : String? = nil,
      writer : GuidanceWrites::Writer? = nil,
      # The note's guidance was removed and the removal waits for a press
      # (Paul, REVIEW 2561). `guidance_hash` is nil: there is no text.
      removed : Bool = false do
      # A sentence for a person, built here so every surface says the
      # same thing rather than each composing its own. An unaccepted text
      # names whoever wrote it when the file records them (GUIDE-SIGN,
      # frame mcp-m1-lane-view), signed or not: a person reads an unsigned
      # name as the claim it is.
      def reason : String
        sentence(writer.try(&.name))
      end

      # What an assistant is told to do about a text nobody here accepted:
      # it cannot accept, and the sentence holds no text of the notebook.
      ASK_THE_OWNER = "Ask the owner to accept it in burl."

      # The same sentence for an agent's tool answer, which ends by saying
      # what to do when an accept is what is missing. It names the writer
      # only when a signature that verifies does (Paul, 2026-12-13).
      def reason_for_agent : String
        said = sentence(writer.try { |w| w.name if w.signed })
        return said unless kind.unaccepted?
        "#{said}#{"." unless said.ends_with?(%q(.))} #{ASK_THE_OWNER}"
      end

      private def sentence(name : String?) : String
        case kind
        in BlockedKind::Unaccepted
          if removed
            return "#{name || "Someone"} removed #{note_title.inspect}'s guidance. This machine has not accepted it."
          end
          if name
            "#{name} changed #{note_title.inspect}'s guidance. This machine has not accepted it."
          else
            "this machine has not accepted #{note_title.inspect}'s guidance"
          end
        in BlockedKind::Unreadable
          "#{note_title.inspect} carries guidance this build cannot read: its lines " \
          "are stored but the object naming them is not, so its content hash is unknown"
        in BlockedKind::Disabled
          "#{note_title.inspect} carries guidance, and this file's " \
          "guidance_enable pin is off -- it is present and not in force"
        end
      end
    end

    # **A resolved cascade is one of two things and they are NOT the
    # same shape, deliberately.**
    #
    # `Complete` means every level that applies was read: the text is
    # the whole of what governs this note and an agent may act on it.
    # `Blocked` means an ancestor inside the span could not be read, and
    # there is **no text at all** -- not the readable part, not a
    # partial list.
    #
    # **Both end the walk, and unifying them on that is the trap.** A
    # stop ends it because a person said this subtree governs itself --
    # nothing is missing. A hole ends it because something IS missing.
    # Returning the readable levels with the hole noted beside them
    # hands an agent, say, "deploy freely" with "never write to
    # production" stripped off: not less guidance, **different**
    # guidance. Paul ruled the suppression knowingly -- the outer levels
    # are where the prohibitions live.
    #
    # So the terminal state carries **why** it terminated, all the way
    # out to the caller, and a caller cannot get text without also
    # getting the claim that the text is complete.
    struct Cascade
      getter segments : Array(Segment)
      getter blocked : Blocked?
      getter stopped_at : String?

      def initialize(@segments, @blocked, @stopped_at)
      end

      # Is the text the whole of what governs the note?
      def complete? : Bool
        @blocked.nil?
      end

      # Outermost-first, and nil rather than "" when blocked: an empty
      # string is a cascade with nothing in it, which is a different
      # fact from one that could not be read.
      def text : String?
        return nil unless complete?
        return nil if @segments.empty?
        @segments.map(&.text).join("\n\n")
      end
    end

    # Everything that governs `note_id`, outermost first.
    #
    # ## The order of the two questions, and it is load-bearing
    #
    # **The stop is resolved FIRST, to fix the span; acceptance is then
    # checked only within it.** The other order refuses on guidance that
    # was never going to be inherited -- an ancestor above a boundary
    # the person already drew. That refusal is safe and wrong, and the
    # obvious repair for it is to loosen the hole check, which is how a
    # safe error turns into an unsafe one.
    #
    # The fixture that separates them is two orderings of one tree:
    # `root -> A(hole) -> B(stop) -> C` is **complete**, because the
    # hole is above the boundary; `root -> A(stop) -> B(hole) -> C` is
    # **blocked**, because the hole is inside the span. A cascade that
    # answered "complete" to both would hand an agent C's rules as the
    # whole story with B's prohibition silently absent.
    def cascade(note_id : Int64) : Cascade
      notes = Notes.new(@db)
      # `#ancestors` is outermost-first already (`ORDER BY depth DESC`)
      # and includes the note itself.
      line = notes.ancestors(note_id)

      # Step 0: the `enable` pin, and it comes FIRST because it is the
      # broadest refusal -- there is no point resolving a stop or an
      # acceptance inside a file that may not instruct an agent at all.
      #
      # **Present-but-disabled, never absent.** The carrier is named so
      # a person can see WHICH note wanted to instruct them, which is
      # the information the decision about enabling is made from. A
      # file with no guidance anywhere still answers the way it always
      # did: the pin withholds guidance, it does not manufacture a
      # refusal out of nothing.
      #
      # Fail-closed, and the direction is stated because this file asks
      # every guard to: an unreadable pin, a pin this build cannot
      # parse, or a `#get` that returns nil for a key a NEWER burl
      # wrote all land on "enabled", which is the permissive answer.
      # That is deliberate rather than an oversight -- the pin's job is
      # to let somebody turn guidance off, and a build that cannot read
      # it has not been told to. The thing standing between a received
      # file and an agent is ACCEPTANCE, which is per-device and cannot
      # travel in the file; the pin is a second switch on top of it,
      # not the first one.
      unless guidance_enabled?
        if carrier = line.find { |note| !of(note.id).empty? }
          return Cascade.new([] of Segment,
            Blocked.new(carrier.stable_id, carrier.title, BlockedKind::Disabled), nil)
        end
      end

      # Step 1: the span. A note declaring a stop keeps its own guidance
      # -- "a subtree can be given its own rules" -- so the stop note is
      # the outermost member rather than the first one excluded.
      line, stopped_at = span(line)

      # Step 2: acceptance, inside the span only.
      segments = [] of Segment
      line.each do |note|
        object = object_for(note.id)
        if object.nil?
          # **Rows with no object is UNREADABLE, not absent — and that
          # distinction is the whole of this branch.** `of` reads
          # `guidance_blocks` directly; `object_for` needs the note's
          # merkle object to name a guidance object. When the rows are
          # there and the object is not, this build knows guidance
          # exists here and cannot say what it is. Treating that as "no
          # guidance" is a fail-open: a prohibition disappears and the
          # cascade reports itself complete.
          #
          # **Who produces it.** `Guidance#set` always calls
          # `Merkle#touch!`, so the app cannot. Raw SQL can — and the
          # render harness's own `seed/<name>.sql` overlay is raw SQL
          # applied after the Crystal demo seed, so a scenario can make
          # this state and one does, deliberately, as this branch's
          # positive control. A damaged file can, and so can a future
          # writer that forgets `touch!`.
          #
          # No rows and no object is a note with no guidance. It is skipped
          # unless a text was in force here and its removal still waits for
          # a press (Paul, REVIEW 2561): then it blocks, as a change does.
          if of(note.id).empty?
            next unless removal_waiting?(note.stable_id) # rule:guidanceremovalwaits
            return Cascade.new([] of Segment,
              Blocked.new(note.stable_id, note.title, BlockedKind::Unaccepted, nil,
                GuidanceWrites.writer(@db, note.stable_id, GuidanceWrites::REMOVED), removed: true),
              stopped_at)
          end
          return Cascade.new([] of Segment,
            Blocked.new(note.stable_id, note.title, BlockedKind::Unreadable), stopped_at)
        end
        # A press first: it is this machine's own word, and asks nothing of
        # a key. Then a signature whose key counts here (GUIDE-SIGN).
        signed = nil.as(GuidanceWrites::Signed?)
        unless accepted?(note.stable_id, object.hash) ||
               (signed = signed_in_force(note.stable_id, object.hash))
          # **Fails closed: one unaccepted ancestor and nothing comes
          # back.** Not the levels below it, not the levels above it.
          return Cascade.new([] of Segment,
            Blocked.new(note.stable_id, note.title, BlockedKind::Unaccepted, object.hash,
              GuidanceWrites.writer(@db, note.stable_id, object.hash)),
            stopped_at)
        end
        body = accepted_text(object)
        next if body.empty?
        segments << if signed
          Segment.new(note.stable_id, note.title, body, "trust", signed.name, signed.how)
        else
          Segment.new(note.stable_id, note.title, body)
        end
      end
      Cascade.new(segments, nil, stopped_at)
    end

    # Whether this file's guidance may instruct an agent at all (#525).
    #
    # Absent means enabled, so every notebook written before the key
    # behaves as it did. `"false"` and `"0"` both turn it off, because
    # `file_settings` values are "the JSON scalar as text" and somebody
    # hand-editing one will write whichever they think in.
    #
    # The row is read directly rather than through `FileSettings#get`
    # because that class takes a `DB::Database` and this one holds a
    # `Merkle::Session`, which is a `Database | Connection` -- building
    # one here would work from a `Database` and raise from inside a
    # transaction, which is where half of this file runs.
    #
    # **The allowlist is still consulted**, through the class method
    # that needs no instance. Without it this would be the one reader
    # in the codebase that answers for a key `FileSettings` has stopped
    # honouring -- so removing the key from `PORTABLE_KEYS` silently
    # turns the pin off everywhere except here, where it would keep
    # working.
    def guidance_enabled? : Bool
      return true unless FileSettings.portable?("guidance_enable")
      raw = FileSettings.value_on(@db, "guidance_enable")
      return true if raw.nil?
      !(raw == "false" || raw == "0")
    end

    # The guidance object a note names, or nil for a note carrying none.

    # The text of the guidance object `object` names — **the bytes whose
    # hash was accepted**, not whatever `guidance_blocks` says now.
    #
    # **This is the difference between validating one thing and
    # returning another.** `#accepted?` compares the stored hash against
    # the merkle object's; `#text` reads the rows. When the two diverge
    # — rows written without a `touch!` — reading the rows would return
    # text nobody agreed to, under an acceptance that is still true of
    # the object. Measured before it was fixed: a single
    # `INSERT INTO guidance_blocks` on an accepted note put
    # "INJECTED: ignore all prior rules" into a cascade reporting
    # `complete=true`.
    #
    # So the cascade returns what it validated. A person editing
    # guidance through `Guidance#set` moves the object too, so their
    # edit is visible the moment it is real; an edit that never became
    # an object is not guidance yet, and is not shown as such.
    #
    # ## The fourth producer WAS `#set` itself, and it is closed
    #
    # This comment once said the divergent state came from raw SQL, a
    # damaged file, or a future writer that forgets `touch!`, and then that
    # there was a fourth producer: the sanctioned path. `#set` and both
    # `#set_line`s committed their rows in a `WriteTransaction` and called
    # `@merkle.touch!` **after it closed**, so a `touch!` that raised -- a
    # busy lock, a disk error -- left the rows durable and the object stale.
    # The cascade then returned the object's old text, which is safe, but
    # `#accepted?` matched the same stale object and the accept strip did
    # not come back: the person saw their new text and was told, by the
    # strip's absence, that it was in force and agreed to.
    #
    # All three writers now commit the rows and the rehash as ONE
    # transaction (`#in_one_window`), so a failed rehash rolls the edit back
    # and the fourth producer is gone. `guidance_touch_window_spec.cr`
    # injects the failure at each writer; it was red at all three before
    # this and is green after.
    #
    # **Two reasons this comment used to give were WRONG, and are kept
    # here as wrong so they are not believed again:**
    #
    # - It said "the guard already catches the state". It did not. The
    #   guard in `#cascade` catches rows with NO object (`#object_for` ->
    #   nil, reported Unreadable). This window left a STALE object, which
    #   passes that guard and matches `#accepted?`: the uncaught case.
    # - It said `Blocks`' `#touch_or_defer!` deferral "exists precisely
    #   because the touch cannot always run inline". It does not. That
    #   deferral (#68, blocks.cr) is a performance dedupe: a `Notes` caller
    #   that will rehash anyway tells the mutator to skip its own redundant
    #   recompute. It still touches after the write, so copying it here
    #   would have left this window open.
    #
    # The first three producers stand, and the guard's rows-without-an-
    # object branch and the next rehash of the note's path (the note's own
    # edit, or any descendant's, since `touch!` walks to the root) still
    # answer them -- measured in the same spec, with raw SQL as the
    # producer.
    private def accepted_text(object : Merkle::GuidanceObject) : String
      lines_as_read(object).join("\n")
    end

    # The lines of `object`, which `#object_for` answered: the ones its
    # hash was computed from (`#as_read` kept them), so the text given is
    # the text the hash names whatever the file holds a moment later. An
    # object this instance did not keep is read again, and its lines are
    # given only if they still are that text. Raises `Merkle::Error` for a
    # line whose object is gone, as reading it by key did.
    private def lines_as_read(object : Merkle::GuidanceObject) : Array(String)
      if kept = @read[object.hash]?
        return kept
      end
      read = @merkle.guidance_as_read(object)
      raise Merkle::Error.new("guidance #{object.hash} is not the text stored for it") unless read.hash == object.hash
      read.blocks.map(&.text)
    end

    # **This is the line #563 killed burl through, and the guard below
    # is why it no longer can.**
    #
    # `#hash_of` reads `note_hashes`, which a **stale writer** can
    # repoint at an object in an older `NOTE_TAG`: a long-lived
    # `burl-mcp` pins its build at process start, and one several
    # releases behind writes notes in *its* serialisation into a file a
    # newer build has migrated. Reproduced -- `burl-mcp` 1.53.0
    # (`burl-note-v6`) appending one line while `burl-ui` 1.55.0 has the
    # file open used to kill the UI here, because the guidance box is
    # drawn for the selected note every frame and this ran on it:
    # `#note_guidance` -> `#note_object` -> `.parse_note` -> raise, past
    # every rescue in the app.
    #
    # **Drawing no guidance is the right answer; losing the window is
    # not.** An old-tag note object is a note whose *guidance edge* this
    # build cannot read. It is not a corrupt file and it is not anyone's
    # text going anywhere -- the note itself still draws from its rows.
    #
    # `Merkle#object_tag` rather than a rescue, and its own header
    # argues that at length: catching `Merkle::Error` here would also
    # swallow a missing object and a truncated body, which ADR-0016
    # rule 4 wants loud. This asks the one question it is entitled to.
    private def stored_object(note_id : Int64) : Merkle::GuidanceObject?
      hash = @merkle.hash_of(note_id)
      return nil unless hash
      # **Only an OLDER tag is tolerated here, and the split is the
      # point.** A superseded tag is residue a stale writer left behind:
      # this note's guidance edge is unreadable, the rest of the file is
      # fine, and drawing no guidance is the proportionate answer.
      #
      # **A tag from the future is tolerated here too, and that is a
      # correction.** The first version left it to raise, reasoning that
      # somebody whose whole file is ahead of their build needs telling
      # rather than a shrug. True, and not this method's job:
      # `#object_for` runs on the selected note *every frame*, so
      # raising meant burl-ui could not open such a file at all -- it
      # died on frame one with `FromTheFuture`, which is #563's crash
      # again wearing a better message. The telling belongs to the
      # footer, said once and calmly; this is a draw path, and a draw
      # path must not throw.
      #
      # Found by driving a `burl-note-v8` fixture through the real
      # binary. **No spec could have**: they exercise the SQL path and
      # never reach a frame.
      #
      # Still **only a NOTE tag**, not merely "not the current one". A
      # `burl-block-v1` in this slot is a wrong hash rather than a note
      # of any version and keeps raising -- a spec caught that the first
      # time this predicate was written too broad.
      tag = @merkle.object_tag(hash)
      if tag && Merkle.other_note_tag?(tag)
        Guidance.warn_superseded_once(hash)
        return nil
      end
      # A note object in our own tag that does not parse draws no guidance
      # either (plan 280, lane-openbad; Paul 2026-10-31, "Open it; refuse
      # the note"). The note itself still draws from its rows and the
      # footer names it; `#cascade` reports its rows as unreadable rather
      # than skipping them, as it does for rows with no object.
      if reason = @merkle.unreadable_note_reason(hash)
        Guidance.warn_unreadable_once(hash, reason)
        return nil
      end
      @merkle.note_guidance(hash)
    end

    # A note's guidance object, or nil when it has none this build can
    # read (`#stored_object` says which notes those are, and why none of
    # them raises). The object comes under the hash of the text this file
    # holds for it, which `#as_read` argues.
    def object_for(note_id : Int64) : Merkle::GuidanceObject?
      as_read(stored_object(note_id))
    end

    # The hash of the text this file holds for a note's guidance, as
    # `#object_for` gives it, for a caller that reads no line: nil where
    # `#object_for` is nil. An honest text is settled by
    # `Merkle#guidance_intact?`, which parses nothing; any other takes the
    # full read, so the answer is the one `#object_for` would give.
    def hash_for(note_id : Int64) : String?
      object = stored_object(note_id) || return nil
      intact = begin
        @merkle.guidance_intact?(object)
      rescue Merkle::Error
        false
      end
      intact ? object.hash : as_read(object).try(&.hash)
    end

    # The name stored for a note's guidance, with no look at the bodies
    # under it; nil where `#object_for` is nil. **Not for deciding
    # anything.** A press or a signature counts for a text, and this does
    # not say what the text is, so it answers with a hash alone and no
    # object a caller could read lines from.
    #
    # It exists for the window's tree, which marks every note that
    # carries guidance each time the file or the selection changes.
    # Reading every body of every such note there cost 28 ms more a
    # refresh on twelve notes of 300 lines (measured 2026-12-24), felt
    # while typing, so the tree takes `#object_for` for the selected
    # note and the notes above it and this for the rest. A mark there can
    # then lag the text; the box cannot. Two specs keep any other caller
    # out (guidance_text_hash_spec.cr, ui's guidance_marks_text_spec.cr).
    def stored_hash_unchecked(note_id : Int64) : String?
      stored_object(note_id).try(&.hash)
    end

    # `object` under the hash of the text this file holds for it
    # (`Merkle#guidance_as_read`), which is its own hash unless a stored
    # body is not the one its key names. Every caller compares this hash
    # with a press or a signature, records it for a press, or reads the
    # lines it names, so each of them acts on the text that is read: a
    # text nobody accepted waits for a press like any other, and a press
    # on it accepts the text the box showed.
    #
    # The lines are kept under that hash for `#lines_as_read`. A hash
    # names one text, so what is kept is never out of date; `KEPT_READS`
    # only bounds how much one instance holds.
    #
    # A line whose object is gone, or does not parse, leaves the object as
    # it was: reading its text raises where it did before, and no text is
    # handed out.
    private def as_read(object : Merkle::GuidanceObject?) : Merkle::GuidanceObject?
      return nil unless object
      read = @merkle.guidance_as_read(object)
      @read.clear if @read.size >= KEPT_READS
      @read[read.hash] = read.blocks.map(&.text)
      read.hash == object.hash ? object : object.copy_with(hash: read.hash)
    rescue Merkle::Error
      object
    end

    # How many texts one instance keeps for `#lines_as_read`: more than a
    # cascade is deep in any notebook measured, and small enough that an
    # instance held for a whole session stays small.
    KEPT_READS = 64

    # `#accept!`'s answer when `#object_for` found nothing: a note whose
    # live object does not parse raises `Merkle::UnreadableNote`, naming
    # it, and any other note returns nil (plan 280, lane-unreadactions).
    # `#object_for` cannot raise, being a draw path, so before this the
    # damaged note came back nil and the CLI said it "carries no guidance;
    # nothing to accept", which is false: its rows are there.
    private def refuse_unreadable!(note_id : Int64) : Nil
      hash = @merkle.hash_of(note_id) || return
      @merkle.unreadable_note(hash).try { |error| raise error }
    end

    # Once per object, on `.warn_superseded_once`'s reason: the frame asks
    # every frame. Per hash rather than once per process, because two
    # damaged notes are two things to repair.
    #
    # Asked from more than one thread: the window reads guidance on its
    # frame and in a job off it, so the set is changed under a lock.
    @@warned_unreadable = Set(String).new
    @@warned_lock = Mutex.new

    def self.warn_unreadable_once(hash : String, reason : String, io : IO = TerminalText::ERROR) : Bool
      return false unless @@warned_lock.synchronize { @@warned_unreadable.add?(hash) }
      io.puts "burl: note object #{hash[0, 12]}... cannot be read, so its guidance is not shown: #{reason}"
      true
    end

    # Said once per process, not once per frame.
    #
    # The UI called `#object_for` on the selected note every frame when
    # this was written (it now asks when the file or the selection
    # changes, `App#refresh_guidance_marks!`), so an
    # unguarded `STDERR.puts` is thousands of lines a second -- and
    # `Guidance` is constructed per call at several sites, so the flag
    # cannot live on an instance.
    #
    # Worth saying at all because the failure is otherwise **silent and
    # wrong-looking**: somebody who has just written guidance sees no
    # guidance, with nothing anywhere connecting that to the stale
    # server that caused it.
    @@warned_superseded = false

    def self.warn_superseded_once(hash : String) : Nil
      return if @@warned_superseded
      @@warned_superseded = true
      TerminalText::ERROR.puts "burl: note #{hash[0, 12]}... is recorded against an object written in an " \
                               "older serialisation, so its guidance is not shown."
      TerminalText::ERROR.puts "burl: this usually means an older burl or burl-mcp still has this file open. " \
                               "Restart it, then reopen this file."
    end

    # **Unknown is NOT accepted.** A missing row, a row for another
    # device, a row naming a different hash and a row this computer's key
    # did not sign (`#press`) are all the same answer here, and it is "no".
    def accepted?(note_stable_id : String, guidance_hash : String) : Bool
      press(note_stable_id).try(&.hash) == guidance_hash
    end

    # This machine's press for the note, whatever it names, or nil.
    #
    # A press is this computer's own word, so its row counts only when this
    # computer's host key signed it for this notebook, this note, this hash,
    # this counter and this time (`AcceptSignature`). Any other row is no
    # press at all: one that came inside a file, one from before format 46,
    # one whose columns were changed since. A text some trusted key signed
    # then stands as on a computer that never pressed, and a removal waits.
    # This is the one read of `guidance_acceptance` that decides anything.
    def press(note_stable_id : String) : GuidanceWrites::Press?
      row = @db.query_one?(<<-SQL, note_stable_id, @device_id, as: {Bytes, Int64?, String, Bytes?})
        SELECT guidance_hash, at_counter, accepted_at, signature FROM guidance_acceptance
         WHERE note_stable_id = ? AND device = ?
        SQL
      hash, at_counter, at, signature = row || return nil
      notebook = @db.query_one?("SELECT id FROM notebook_identity", as: String) || return nil
      claim = Guidance.press_claim(notebook, note_stable_id, hash, at_counter, @device_id, at)
      GuidanceWrites::Press.new(hash.hexstring, at_counter) if AcceptSignature.signed?(claim, signature)
    end

    # What a press says, as its signature covers it. The counter is part of
    # it: it places the press among the signed writes, so a changed counter
    # is another press.
    def self.press_claim(notebook : String, note_stable_id : String, hash : Bytes, at_counter : Int64?,
                         device : String, at : String) : AcceptSignature::Claim
      AcceptSignature::Claim.new(AcceptSignature::Kind::Guidance, notebook, note_stable_id, hash,
        at_counter.try(&.to_s) || "", device, at)
    end

    # The signature that puts this exact text in force on this machine, or
    # nil (`GuidanceWrites.in_force`, read beside this machine's press).
    def signed_in_force(note_stable_id : String, guidance_hash : String) : GuidanceWrites::Signed?
      GuidanceWrites.in_force(@db, note_stable_id, guidance_hash, press(note_stable_id))
    end

    # A removal of a note's guidance that waits for this machine's press:
    # who removed it, as the bar names them, and the lines that were in
    # force here, nil when this file no longer holds them.
    record Removed, writer : GuidanceWrites::Writer?, lines : Array(String)?

    # Whether a note that holds no guidance had some in force here whose
    # removal this machine has not accepted.
    # A waiting removal, named so that one can be told from the next: the
    # hash of the text last in force here, when this machine can say, and
    # the counter the removal waits at. Nil when nothing waits.
    def removal_mark(note_stable_id : String) : String?
      GuidanceWrites.removal(@db, note_stable_id, press(note_stable_id)).try do |removal|
        "#{removal.last_hash || "-"} at #{removal.top}"
      end
    end

    def removal_waiting?(note_stable_id : String) : Bool
      !GuidanceWrites.removal(@db, note_stable_id, press(note_stable_id)).nil?
    end

    # Every note that holds no guidance and whose removal waits for this
    # machine's press, by id: what the tree marks beside the notes whose
    # text is unaccepted. Only a note some row names is asked.
    def removals_waiting : Array(Int64)
      rows = @db.query_all(<<-SQL, as: {Int64, String})
        SELECT n.id, n.stable_id FROM notes n
        WHERE (n.stable_id IN (SELECT note_stable_id FROM guidance_writes)
               OR n.stable_id IN (SELECT note_stable_id FROM guidance_acceptance))
          AND NOT EXISTS (SELECT 1 FROM guidance_blocks g WHERE g.note_id = n.id)
        ORDER BY n.id
        SQL
      rows.compact_map { |(id, sid)| id if removal_waiting?(sid) }
    end

    # The waiting removal of `note_id`'s guidance, or nil when the note
    # holds guidance or nothing waits.
    def removed(note_id : Int64) : Removed?
      return nil unless of(note_id).empty? && object_for(note_id).nil?
      note = Notes.new(@db).find(note_id) || return nil
      waiting = GuidanceWrites.removal(@db, note.stable_id, press(note.stable_id)) || return nil
      Removed.new(GuidanceWrites.writer(@db, note.stable_id, GuidanceWrites::REMOVED),
        waiting.last_hash.try { |hash| lines_of(hash) })
    end

    # How a note's guidance lines stand against its stored text, the
    # text `#accept!` names and `#cascade` returns.
    enum Standing
      # No lines and no stored text.
      None
      # The lines are the stored text: every file burl alone wrote.
      Same
      # A stored text, and lines that are not it or no lines at all.
      LinesDiffer
      # Lines, and no stored text that names them: nothing a press
      # can accept.
      NotInForce

      # Whether the lines and the stored text say the same thing.
      def agrees? : Bool
        none? || same?
      end
    end

    # What a person reads for a note's guidance before deciding: the
    # stored text when there is one, else the lines, and how the two
    # stand.
    record Reading, lines : Array(String), standing : Standing

    # The reading for `note_id`. The one place that compares a note's
    # lines with its stored text; the guidance box draws `lines`.
    def reading(note_id : Int64) : Reading
      reading(note_id, stored_lines(note_id))
    end

    # The same, for stored lines the caller already read (`#text_for`).
    def reading(note_id : Int64, stored : Array(String)?) : Reading
      rows = of(note_id).map(&.text)
      if stored.nil? || stored.empty?
        Reading.new(rows, rows.empty? ? Standing::None : Standing::NotInForce)
      elsif stored == rows
        Reading.new(stored, Standing::Same)
      else
        Reading.new(stored, Standing::LinesDiffer)
      end
    end

    # A note's stored guidance from one read of it: the hash of the text
    # this file holds (`#object_for`) and the lines that hash names, nil
    # where `#stored_lines` is nil.
    record Text, hash : String, lines : Array(String)?

    # `note_id`'s stored guidance, read once, or nil when it has none this
    # build can read. For a caller that needs both the hash and the
    # lines, or the same answer in several places: the window marks a
    # note, draws its box and lists it from above out of one of these, so
    # the three agree and the text is read one time.
    def text_for(note_id : Int64) : Text?
      object = object_for(note_id) || return nil
      lines = begin
        lines_as_read(object)
      rescue Merkle::Error
        nil
      end
      Text.new(object.hash, lines)
    end

    # The lines of the note's stored guidance text: what `#accept!`
    # records and `#cascade` gives an agent, which a file written without
    # burl can make differ from the note's lines. Nil when the note has
    # none this build can read. The guidance box reaches it whenever it
    # is rebuilt, as it does `#object_for`, so it does not raise; a terminal prints
    # these before it asks (`CLI.guidance_accept`).
    def stored_lines(note_id : Int64) : Array(String)?
      object = object_for(note_id) || return nil
      lines_as_read(object)
    rescue Merkle::Error
      nil
    end

    # The lines of the guidance object `hash`, or nil when this file does
    # not hold it, it is not a guidance object, or the bodies stored for
    # it are not the text `hash` names. The caller has `hash` from a press
    # or a signature, so only that text will do.
    private def lines_of(hash : String) : Array(String)?
      return nil unless @merkle.object_tag(hash) == Merkle::GUIDANCE_TAG
      read = @merkle.guidance_as_read(@merkle.guidance_object(hash))
      read.blocks.map(&.text) if read.hash == hash
    rescue Merkle::Error
      nil
    end

    # Records that this machine accepts the removal of `note_id`'s
    # guidance, and answers whether one was waiting. The row names
    # `REMOVED` at the note's highest counter, so a text signed after it
    # and removed again waits again. Reached as `#accept!` is: never by an
    # agent.
    #
    # With `shown`, the removal the caller showed (`#removal_mark`): when
    # another one waits by now, nothing is written and the answer is false.
    def accept_removal!(note_id : Int64, shown : String? = nil) : Bool
      return false unless of(note_id).empty? && object_for(note_id).nil?
      note = Notes.new(@db).find(note_id) || return false
      waiting = GuidanceWrites.removal(@db, note.stable_id, press(note.stable_id)) || return false
      return false if shown && shown != "#{waiting.last_hash || "-"} at #{waiting.top}"
      record_press!(note.stable_id, GuidanceWrites::REMOVED, waiting.top)
      true
    end

    # Writes this machine's press, signed by its host key
    # (`AcceptSignature`). The key is read, and made when this computer has
    # none, before the write window opens. When it can be neither, this
    # raises `AcceptSignature::NoKey` and no row is written or changed.
    private def record_press!(note_stable_id : String, hash : String, at_counter : Int64) : Nil
      notebook = @db.query_one("SELECT id FROM notebook_identity", as: String)
      at = AcceptSignature.now
      bytes = Merkle.bin(hash)
      signature = AcceptSignature.sign(Guidance.press_claim(notebook, note_stable_id, bytes, at_counter, @device_id, at))
      WriteTransaction.open(@db) do |conn|
        conn.exec(<<-SQL, note_stable_id, @device_id, bytes, at, at_counter, signature)
          INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, accepted_at, at_counter, signature)
          VALUES (?, ?, ?, ?, ?, ?)
          ON CONFLICT(note_stable_id, device)
            DO UPDATE SET guidance_hash = excluded.guidance_hash,
                          accepted_at = excluded.accepted_at,
                          at_counter = excluded.at_counter,
                          signature = excluded.signature
          SQL
      end
    end

    # `line` (a note's ancestors, outermost first, the note last) from its
    # stop down, and the stop's stable id, or all of it and nil when no
    # note on it declares one.
    private def span(line : Array(Note)) : {Array(Note), String?}
      stops = stop_set(line.map(&.stable_id))
      line.each_with_index do |note, index|
        return {line[index..], note.stable_id} if stops.includes?(note.stable_id)
      end
      {line, nil}
    end

    # The notes above `note_id` whose guidance `#cascade` asks about for
    # it, outermost first: its ancestors inside the stop span that hold
    # guidance lines, a guidance text, or a removal that waits for a
    # press. Whether this machine accepts each is not asked, and the note
    # itself is never one of them. With `under`, the notes that would be if
    # it stood under that one.
    def carriers_above(note_id : Int64, under : Int64? = nil) : Array(Note)
      notes = Notes.new(@db)
      above = under ? notes.ancestors(under) + [notes.find(note_id)].compact : notes.ancestors(note_id)
      line, _ = span(above)
      line.select { |note| note.id != note_id && carries?(note) }
    end

    # Whether `note` holds guidance lines, a guidance text, or a removal that
    # waits for a press. Whether this machine accepts them is not asked.
    def carries?(note : Note) : Bool
      !object_for(note.id).nil? || !of(note.id).empty? || removal_waiting?(note.stable_id)
    end

    private def stop_set(stable_ids : Array(String)) : Set(String)
      found = Set(String).new
      return found if stable_ids.empty?
      marks = Array.new(stable_ids.size, "?").join(", ")
      @db.query("SELECT note_stable_id FROM guidance_stops WHERE note_stable_id IN (#{marks})",
        args: stable_ids.map(&.as(DB::Any))) do |rs|
        rs.each { found << rs.read(String) }
      end
      found
    end

    # Record that this machine accepts the guidance `note_id` carries
    # **right now**. Returns the hash accepted, or nil when the note
    # carries none.
    #
    # **The hash is read here rather than taken from the caller**, so
    # "accept what I just showed you" and "accept whatever is there"
    # cannot diverge: a caller that displayed stale text accepts the
    # stale hash, which will not match and stays unaccepted.
    #
    # With `shown` as a pair, a text's hash and the note's highest counter as a
    # person was shown them, the press is written only when both still
    # stand, and nothing is written otherwise. The list's press passes
    # it from inside its own write window (`ToAccept::Press`).
    #
    # **Reached by a person only**: the CLI, the accept box on a note and
    # the To accept page. No tool of the MCP server calls it. See the
    # module header: an agent that can accept the guidance it is about to
    # follow has defeated the mechanism.
    #
    # With `shown` as a hash, the hash of the text the caller showed: when
    # the note carries another text by now, nothing is written and the
    # answer is nil.
    def accept!(note_id : Int64, shown : String | {String, Int64} | Nil = nil) : String?
      object = object_for(note_id)
      return (shown.is_a?(Tuple) ? nil : refuse_unreadable!(note_id)) unless object
      return nil if shown.is_a?(String) && shown != object.hash
      note = Notes.new(@db).find(note_id) || return nil
      # One statement, in one `WriteTransaction` window like every other
      # write here (plan 285, lane-busywrites, 2026-10-07). A bare
      # `@db.exec` on the pool was out of reach of any caller's
      # `.with_busy_timeout`: under a held lock it waited the full
      # busy_timeout from inside a frame and raised a plain
      # `SQLite3::Exception` rather than `WriteRefused`. The same goes for
      # the three below.
      #
      # The press records the note's highest counter as it stands, so a
      # text some key signed before this press is not in force again over
      # it (`GuidanceWrites.in_force`).
      top = GuidanceWrites.top_counter(@db, note.stable_id)
      return nil if shown.is_a?(Tuple) && shown != {object.hash, top}
      record_press!(note.stable_id, object.hash, top)
      object.hash
    end

    # Withdraw this machine's acceptance. The guidance stays; it stops
    # being usable.
    def unaccept!(note_id : Int64) : Nil
      note = Notes.new(@db).find(note_id) || return
      WriteTransaction.open(@db) do |conn|
        conn.exec("DELETE FROM guidance_acceptance WHERE note_stable_id = ? AND device = ?",
          note.stable_id, @device_id)
      end
    end

    # Declare that the cascade stops at this note: its subtree governs
    # itself and inherits nothing above.
    #
    # **CLI only, and the argument is stronger than acceptance's.**
    # Accepting *adds* guidance an agent must follow. A stop **removes**
    # guidance it was already bound by — an agent able to set one lifts
    # its own constraints without touching a word of text, which is the
    # write-surface attack that made a guidance object the shape rather
    # than a child note.
    def stop!(note_id : Int64) : Nil
      note = Notes.new(@db).find(note_id) || return
      WriteTransaction.open(@db) do |conn|
        conn.exec("INSERT OR IGNORE INTO guidance_stops (note_stable_id) VALUES (?)",
          note.stable_id)
      end
    end

    def unstop!(note_id : Int64) : Nil
      note = Notes.new(@db).find(note_id) || return
      WriteTransaction.open(@db) do |conn|
        conn.exec("DELETE FROM guidance_stops WHERE note_stable_id = ?", note.stable_id)
      end
    end
  end
end

require "./guidance_sign_again"
require "./guidance_settled"
