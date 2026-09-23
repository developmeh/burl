require "db"
require "./sort_key"
require "./device_id"
require "./write_transaction"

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
  # ## What it does NOT re-mint, and why that matters here
  #
  # `#set` replaces every line and mints a fresh `stable_id` for each.
  # For a merge fixture that is the *wrong* verb to reach for by
  # habit — two sides that each re-mint identities have no line in
  # common and the three-way tiers never fire. `#set_line` is the
  # editor-shaped edit that keeps a line's identity, and it is what a
  # drain spec wants. The same distinction `Blocks#set_body` and
  # `Blocks#set_text` draw, for the same reason.
  class Guidance
    class Error < Exception; end

    record Line,
      stable_id : String,
      ordinal : String,
      text : String,
      rich_spans : String?

    def initialize(@db : Merkle::Session, @device_id : String = DeviceId.current,
                   merkle : Merkle? = nil)
      @merkle = merkle || Merkle.new(@db)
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

    # Replace a note's guidance wholesale. Every line gets a new
    # `stable_id`: this is the "paste a new document in" verb, not the
    # "edit a line" one. See the class header on why that matters for a
    # merge fixture.
    def set(note_id : Int64, lines : Array(String)) : Nil
      WriteTransaction.open(@db) do |conn|
        conn.exec "DELETE FROM guidance_blocks WHERE note_id = :id", note_id
        previous = nil.as(String?)
        lines.each do |line|
          previous = SortKey.key_between(previous, nil, @device_id)
          conn.exec(<<-SQL, note_id, previous, line, UUID.random.hexstring)
            INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id)
            VALUES (:note_id, :ordinal, :text, :stable_id)
            SQL
        end
      end
      @merkle.touch!(note_id)
    end

    # Rewrite one line, keeping its identity — the edit a person makes.
    # This is what lets two sides diverge on a line the base also had,
    # which is the only way the three-way tiers are reachable at all.
    def set_line(stable_id : String, text : String) : Nil
      note_id = WriteTransaction.open(@db) do |conn|
        id = conn.query_one?("SELECT note_id FROM guidance_blocks WHERE stable_id = :sid",
          stable_id, as: Int64) || raise Error.new("no guidance line #{stable_id}")
        conn.exec "UPDATE guidance_blocks SET text = :text WHERE stable_id = :sid", text, stable_id
        id
      end
      @merkle.touch!(note_id)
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
      note_id = WriteTransaction.open(@db) do |conn|
        id = conn.query_one?("SELECT note_id FROM guidance_blocks WHERE stable_id = :sid",
          stable_id, as: Int64) || raise Error.new("no guidance line #{stable_id}")
        conn.exec "UPDATE guidance_blocks SET text = :text, rich_spans = :rich_spans WHERE stable_id = :sid",
          text, rich_spans, stable_id
        id
      end
      @merkle.touch!(note_id)
    end

    # ------------------------------------------------------------------
    # The cascade (#525)
    # ------------------------------------------------------------------

    # One ancestor's accepted guidance, in the order it applies.
    record Segment, note_stable_id : String, note_title : String, text : String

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
    enum BlockedKind
      Unaccepted
      Unreadable
    end

    record Blocked,
      note_stable_id : String,
      note_title : String,
      kind : BlockedKind,
      guidance_hash : String? = nil do
      # A sentence for a person, built here so every surface says the
      # same thing rather than each composing its own.
      def reason : String
        case kind
        in BlockedKind::Unaccepted
          "this machine has not accepted #{note_title.inspect}'s guidance"
        in BlockedKind::Unreadable
          "#{note_title.inspect} carries guidance this build cannot read: its lines " \
          "are stored but the object naming them is not, so its content hash is unknown"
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

      # Step 1: the span. A note declaring a stop keeps its own guidance
      # -- "a subtree can be given its own rules" -- so the stop note is
      # the outermost member rather than the first one excluded.
      stopped_at = nil.as(String?)
      stops = stop_set(line.map(&.stable_id))
      line.each_with_index do |note, index|
        next unless stops.includes?(note.stable_id)
        stopped_at = note.stable_id
        line = line[index..]
        break
      end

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
          next if of(note.id).empty?
          return Cascade.new([] of Segment,
            Blocked.new(note.stable_id, note.title, BlockedKind::Unreadable), stopped_at)
        end
        unless accepted?(note.stable_id, object.hash)
          # **Fails closed: one unaccepted ancestor and nothing comes
          # back.** Not the levels below it, not the levels above it.
          return Cascade.new([] of Segment,
            Blocked.new(note.stable_id, note.title, BlockedKind::Unaccepted, object.hash),
            stopped_at)
        end
        body = accepted_text(object)
        segments << Segment.new(note.stable_id, note.title, body) unless body.empty?
      end
      Cascade.new(segments, nil, stopped_at)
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
    # ## The fourth producer is `#set` ITSELF, and it is the sanctioned path
    #
    # This comment used to say the divergent state came from raw SQL, a
    # damaged file, or a future writer that forgets `touch!` -- three
    # producers, all of them somebody else's mistake. There is a
    # fourth, and it is the path everything sanctioned goes through.
    #
    # `#set` commits the rows in a `WriteTransaction` and calls
    # `@merkle.touch!` **after it closes**. If that raises --
    # `CheckpointBusy`, flock contention, a disk error -- the rows are
    # already durable and the object is stale. Nobody made a mistake:
    # the write half succeeded and the hash half did not.
    #
    # **And the consequence points the SAFE way, which is why it reads
    # as harmless and is not.** The cascade returns the object's text,
    # so a model gets the old, approved rules -- that is this method
    # working. But `#accepted?` compares the stored hash against the
    # same stale object, matches, and the accept strip does not come
    # back. So the person sees their new text in the section and is
    # told, by the absence of the strip, that it is in force and agreed
    # to. **The feature's headline property -- editing un-accepts --
    # silently does not hold there, because the editing did not
    # finish.**
    #
    # The guard already catches the state; what was wrong was a list
    # telling the next reader that the sanctioned path could not
    # produce it.
    #
    # Not restructured here. `Blocks` ends every mutator in
    # `#touch_or_defer!` (blocks.cr:65, :204) and that deferral exists
    # precisely because the touch cannot always run inline, while
    # `Guidance` calls `#touch!` directly at all three sites (:127,
    # :140, :168). Whether this wants `touch_or_defer!`, the touch
    # moved inside the transaction, or only this paragraph is a design
    # call, and `blocks.cr`'s own deferral argument is what to read
    # before choosing.
    private def accepted_text(object : Merkle::GuidanceObject) : String
      object.blocks.compact_map { |hash| @merkle.block_object(hash).text }.join("\n")
    end

    def object_for(note_id : Int64) : Merkle::GuidanceObject?
      hash = @merkle.hash_of(note_id)
      return nil unless hash
      @merkle.note_guidance(hash)
    end

    # **Unknown is NOT accepted.** A missing row, a row for another
    # device, and a row naming a different hash are all the same answer
    # here, and it is "no".
    def accepted?(note_stable_id : String, guidance_hash : String) : Bool
      !@db.query_one?(<<-SQL, note_stable_id, @device_id, Merkle.bin(guidance_hash), as: Int64).nil?
        SELECT 1 FROM guidance_acceptance
         WHERE note_stable_id = ? AND device = ? AND guidance_hash = ?
        SQL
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
    # **Reached from the CLI only.** See the module header: an agent
    # that can accept the guidance it is about to follow has defeated
    # the mechanism.
    def accept!(note_id : Int64) : String?
      object = object_for(note_id) || return nil
      note = Notes.new(@db).find(note_id) || return nil
      @db.exec(<<-SQL, note.stable_id, @device_id, Merkle.bin(object.hash))
        INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash)
        VALUES (?, ?, ?)
        ON CONFLICT(note_stable_id, device)
          DO UPDATE SET guidance_hash = excluded.guidance_hash,
                        accepted_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        SQL
      object.hash
    end

    # Withdraw this machine's acceptance. The guidance stays; it stops
    # being usable.
    def unaccept!(note_id : Int64) : Nil
      note = Notes.new(@db).find(note_id) || return
      @db.exec("DELETE FROM guidance_acceptance WHERE note_stable_id = ? AND device = ?",
        note.stable_id, @device_id)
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
      @db.exec("INSERT OR IGNORE INTO guidance_stops (note_stable_id) VALUES (?)",
        note.stable_id)
    end

    def unstop!(note_id : Int64) : Nil
      note = Notes.new(@db).find(note_id) || return
      @db.exec("DELETE FROM guidance_stops WHERE note_stable_id = ?", note.stable_id)
    end
  end
end
