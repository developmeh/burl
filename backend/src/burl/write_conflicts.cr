require "db"

module Burl
  # The queue a **concurrent write** leaves behind, and the surface that
  # retires a row (ticket #338).
  #
  # ## Two things called a conflict, and they behaved nothing alike
  #
  # `Burl::Conflicts` next door is reintegration's queue: a drain
  # (`Import`) could not merge a block, so it kept mine, parked theirs in
  # `merge_conflicts` against the import that brought it, and burl grew a
  # footer count, a menu row, a mode and a resolver for it. That is what
  # a conflict looks like when nobody is sitting in front of the file.
  #
  # The other one happens while somebody *is*. ADR-0015 puts a second
  # writer on an open `.burl` by design, so the owner holds a key on a
  # line at the same moment an assistant rewrites it through
  # `burl_note_set_body`. `Blocks#merge_buffer` resolved that by writing
  # **both** versions of the line into the body, one after the other, and
  # returning `conflicts: 1` -- to the *other* writer, over the wire. The
  # person whose text it was got an extra line and no signal at all.
  #
  # #338 was filed off a live demonstration of exactly that. The
  # doubling was a reasonable last resort -- it is the only resolution
  # that discards nothing, which is why the reintegration resolver
  # deliberately binds neither answer to Enter -- and it was wrong
  # because it was **silent and permanent** on the one path where the
  # person who could decide is right there.
  #
  # ## What replaces it
  #
  # The body keeps the version belonging to the person at the screen.
  # The incoming version lands here, the line carries a mark in the body
  # editor's gutter until somebody answers it, hovering the mark shows
  # both sides, and clicking it opens a three-way for that one line in
  # place rather than a modal over the whole note.
  #
  # Three properties of that are load-bearing and are not obvious:
  #
  # **The row is anchored to a block, never to a line number.** It
  # outlives the session that queued it and will outlive insertions above
  # it; `{note_id, line}` goes stale the moment a line is inserted, in
  # silence, which burl already learned on the task path.
  #
  # **A line carries a numbered list, not a pair.** Two assistants and
  # the owner is three versions of one line. "Keep mine / keep theirs"
  # has no meaning against three theirs, so `#pending` numbers the rows
  # sharing a block 1..N and `#resolve_line!` takes the number. The
  # body's own text is version 0 and is not a row -- see below.
  #
  # **`theirs_text` is text, and this table is the only copy of it.**
  # `Conflicts` stores hashes because an import's three sides are already
  # *in* the content-addressed store when it queues -- and because an
  # unresolved `merge_conflicts` row is a garbage-collection root in its
  # own right, which is what keeps them there (#361; that sentence used
  # to say "`Import` pinned all three sides", which was never true of
  # mine). Nothing of the sort applies here: the write that lost was
  # never applied, so there is no object to name and nothing for a walk
  # to reach. #338 accepts that deliberately -- the writer that sent it
  # got `conflicts: 1` back and still holds its own copy, so the text is
  # not lost from the world -- but it does mean losing this table loses
  # that text from this database, which is a thing to know rather than to
  # discover.
  #
  # The cheerful half of that: because the text is a column and not a
  # hash, this table has no #361 to have. `compact!` cannot collect a
  # `TEXT` value, so a row here is readable across arbitrarily many
  # compactions with nothing arranged to make it so. Do not "improve"
  # this into hashes without a root for them.
  #
  # ## Why `mine` is read live instead of stored
  #
  # `Conflicts`' own comment argues it for hashes and the argument is the
  # same one: the block goes on being edited while the row sits here, and
  # a copy of mine taken at queue time would slowly stop describing
  # anything. So mine is `blocks.text` under `block_stable_id`, read
  # through the JOIN every query here makes, and it is never nil -- a row
  # whose block has genuinely gone is not pending, because the question
  # it asks is about a line that no longer exists. `#sweep!` stamps those
  # `'stranded'` so the table records what became of them rather than
  # accumulating rows nothing can answer.
  #
  # **`Conflicts` cited that sentence and did the opposite until #384**,
  # reading mine off `mine_hash` while this file read it off `blocks`,
  # and neither file said so -- so the divergence read as an accident
  # for as long as nobody looked. Both are live now, for the reason
  # written down over there: `Mine` writes nothing, so the side a
  # surface labels `mine` has to be whatever the database holds when
  # the button is pressed. The remaining difference is storage only,
  # and it is real -- `merge_conflicts` still keeps `mine_hash`, which
  # `Conflicts#differing_fields` needs *frozen* to tell a collision from
  # a one-sided change. This table needs no such thing and keeps no copy.
  #
  # That JOIN is also why `Blocks` retargets rather than orphans:
  # `#replace_all` gives a changed line a *new* stable id in the same
  # slot, which is a re-mint and not a deletion, and an anchor that did
  # not follow it would strand a row on an ordinary whole-body write.
  module WriteConflicts
    class Error < Exception
    end

    # What was done to a line, per row.
    #
    # `Mine` and `Theirs` are `Conflicts::Resolution`'s two, and `Edited`
    # is ADR-0027's third -- a string a person actually typed rather than
    # one the engine composed. The vocabulary is deliberately the same,
    # because a person answering a conflict is answering the same
    # question whichever queue asked it, and two spellings of one answer
    # is how forensics on this table would start disagreeing with
    # forensics on the other.
    #
    # `Superseded` is the one this enum has and that one does not, and it
    # is the N-way generalisation showing through. A line's rows are
    # answered *together*: pick version 2 of three and rows 1 and 3 were
    # answered by the same click. Stamping them `'mine'` would be a lie
    # (mine did not win either) and leaving them pending would re-ask
    # about a line that has just moved under them. It is never a value a
    # caller passes -- `#resolve_line!` writes it -- so it has no
    # keyboard, no button and no meaning outside a sibling row.
    enum Resolution
      Mine
      Theirs
      Edited
      Superseded

      # What lands in `write_conflicts.resolution`. Lowercase and stable:
      # this is a wire value read back by anybody doing forensics in
      # `sqlite3`, not a display string. `'stranded'` is the fifth value
      # the column can hold and is not here for `Superseded`'s reason
      # doubled -- `#sweep!` writes it about a row nobody answered.
      def to_column : String
        case self
        in Mine       then "mine"
        in Theirs     then "theirs"
        in Edited     then "edited"
        in Superseded then "superseded"
        end
      end
    end

    # How a queued version got here -- the attribution #338 actually
    # requires, and the reason it is recorded rather than inferred.
    #
    # The tempting inference is from block identity: after a collision
    # one of the two texts keeps the block's `stable_id` and the other
    # would have had to be given a fresh one, so "the one that kept the
    # id" looks like it could mean "mine". It cannot, and the owner
    # settled it in one sentence -- *"as long as I know who is mine and
    # what is theirs I don't care who keeps the id"*. ADR-0016 assigns
    # ids for its own reasons (a changed line is a new block to every
    # peer and every hash) and rearranging that to smuggle authorship
    # into it would be encoding one fact in a field that already means
    # another. So the fact gets a column.
    #
    # `Mine` is never a value here, and that is the invariant the whole
    # surface rests on: `blocks.text` is mine, always, because the merge
    # leaves the person at the screen's version in the body. A row exists
    # only to carry a version that is *not* theirs, so the question this
    # answers is the second one -- which of the two ways it arrived.
    enum Origin
      # It came in on the write being merged: a second writer sent this
      # line while the owner had their own version on screen.
      Submitted
      # It was already in `blocks` when the owner's own editor flushed
      # over it: somebody else's work, saved earlier into this file.
      Stored

      def to_column : String
        case self
        in Submitted then "submitted"
        in Stored    then "stored"
        end
      end

      def self.from_column(value : String) : Origin
        case value
        when "submitted" then Submitted
        when "stored"    then Stored
        else                  raise Error.new("unknown write_conflicts.origin #{value.inspect}")
        end
      end

      # What a resolver puts beside the version number. Short because the
      # panel is anchored to a line rather than centred on the window, so
      # its label column is measured in tens of pixels -- and both words
      # are past tense, because both describe something that has already
      # happened to somebody else's text.
      def label : String
        case self
        in Submitted then "sent"
        in Stored    then "saved"
        end
      end
    end

    # One unresolved incoming version, with the line it is about.
    #
    # `number` is its place in its own line's list, 1-based, and it is
    # what `#resolve_line!` takes: the body's text is version 0 and is
    # not a row here, so a caller that says "take version 2" is naming
    # the second *incoming* version and can never accidentally name mine.
    #
    # `of_line` is how many versions that line carries in total, carried
    # on every row so a gutter can draw "3" without grouping first.
    #
    # `base_text` is nilable for `Conflicts::Pending#base_text`'s reason:
    # there is no common ancestor when the line is new on both sides.
    # `mine_text` is not nilable, and that is the difference from the
    # reintegration queue worth noticing -- there is no deletion-loses-
    # to-edit case here, because a row whose block is gone is not
    # returned at all.
    record Pending,
      id : Int64,
      note_stable_id : String,
      note_title : String?,
      block_stable_id : String,
      number : Int32,
      of_line : Int32,
      base_text : String?,
      mine_text : String,
      theirs_text : String,
      origin : Origin,
      created_at : String

    # Queue one incoming version against a block.
    #
    # Takes a session rather than a `Database` because its only caller is
    # inside `Blocks#merge_buffer`, which is mid-merge and may be holding
    # a write transaction's own connection -- reading or writing through
    # a pooled checkout there is the bug ticket #315 was about.
    #
    # It is called **before** the merge's own `#reconcile`, and the order
    # is deliberate rather than incidental. The two are not one
    # transaction (`#merge_buffer`'s comment says so of its own two reads
    # already), so something can die between them, and only one order
    # survives that: queue-then-write leaves a row whose `theirs_text`
    # equals the block's current text, which is a conflict a person can
    # answer with either button and lose nothing. Write-then-queue leaves
    # the incoming version deleted from the only place it existed.
    def self.queue!(session : DB::Database | DB::Connection,
                    note_stable_id : String, block_stable_id : String,
                    base_text : String?, theirs_text : String,
                    origin : Origin) : Nil
      session.exec(INSERT_PENDING, note_stable_id, block_stable_id, base_text,
        theirs_text, origin.to_column, NoteLog.replayed_at)
    end

    # `created_at` is now, except for a line a write-log replay queues:
    # then it is the entry's `at`, when the line was typed, so the card
    # says how long it has waited (plan 2320 WLOG-5).
    INSERT_PENDING = <<-SQL
      INSERT INTO write_conflicts
          (note_stable_id, block_stable_id, base_text, theirs_text, origin, created_at)
      VALUES (:note_stable_id, :block_stable_id, :base_text, :theirs_text, :origin,
              COALESCE(:at, strftime('%Y-%m-%dT%H:%M:%fZ', 'now')))
      SQL

    # Move every unresolved row from one block identity to another.
    #
    # `Blocks#replace_all` edits a line by re-minting its `stable_id` in
    # the same slot -- to every peer and every hash that is a new block,
    # which is the identity rule ADR-0016 chose -- and a mark that did
    # not follow the re-mint would vanish from the gutter on the next
    # whole-body write from anywhere. That is not a rare path: it is
    # `burl_note_set_body` without a `base`, which is every caller that
    # predates #297.
    #
    # Only unresolved rows move. A retired row is a record of what
    # happened to the block that was there, and dragging it onto the
    # block's successor would make the history say something that did not
    # happen.
    def self.retarget!(session : DB::Database | DB::Connection,
                       from_stable_id : String, to_stable_id : String) : Nil
      session.exec(<<-SQL, to_stable_id, from_stable_id)
        UPDATE write_conflicts
        SET block_stable_id = :to_stable_id
        WHERE block_stable_id = :from_stable_id AND resolved_at IS NULL
        SQL
    end

    SELECT_PENDING = <<-SQL
      SELECT c.id, c.note_stable_id, n.title, c.block_stable_id,
             c.base_text, b.text, c.theirs_text, c.origin, c.created_at
      FROM write_conflicts c
      JOIN blocks b ON b.stable_id = c.block_stable_id
      LEFT JOIN notes n ON n.stable_id = c.note_stable_id
      WHERE c.resolved_at IS NULL
      SQL

    # Every unresolved row in the file, in reading order.
    #
    # Ordered by note, then by the block's position in it, then by `id`
    # -- so a caller walking this list walks the file the way a person
    # reads it, and a line's own versions arrive oldest first, which is
    # what makes `number` mean "the second version that arrived" rather
    # than "the second row the planner happened to emit".
    def self.pending(db : Database) : Array(Pending)
      read(db, "#{SELECT_PENDING} ORDER BY b.note_id, b.ordinal, c.id", nil)
    end

    # An unanswered row as it travels to a copy (plan 2052 PHONEQUEUE P1,
    # P2): note, line, base text, theirs text, origin and created_at,
    # exactly as the sending side holds them.
    alias CarriedRow = {String, String, String?, String, String, String}

    # The unanswered rows on `session`, in the order they were queued:
    # every one, or only those on note `note_id`'s lines (plan 2184
    # RECORDS-3, ADR-0069 R1).
    def self.carried_rows(session : DB::Database | DB::Connection, note_id : Int64? = nil) : Array(CarriedRow)
      if note_id
        session.query_all(<<-SQL, note_id, as: {String, String, String?, String, String, String})
          SELECT c.note_stable_id, c.block_stable_id, c.base_text, c.theirs_text, c.origin, c.created_at
          FROM write_conflicts c JOIN blocks b ON b.stable_id = c.block_stable_id
          WHERE b.note_id = ? AND c.resolved_at IS NULL ORDER BY c.id
          SQL
      else
        session.query_all(<<-SQL, as: {String, String, String?, String, String, String})
          SELECT note_stable_id, block_stable_id, base_text, theirs_text, origin, created_at
          FROM write_conflicts WHERE resolved_at IS NULL ORDER BY id
          SQL
      end
    end

    # Queues `rows` on `conn` as they came, unanswered.
    def self.carry_in!(conn : DB::Connection, rows : Enumerable(CarriedRow)) : Nil
      rows.each do |row|
        conn.exec(<<-SQL, *row)
          INSERT INTO write_conflicts (note_stable_id, block_stable_id, base_text, theirs_text, origin, created_at)
          VALUES (?, ?, ?, ?, ?, ?)
          SQL
      end
    end

    # Replaces every unanswered row on `conn` with `rows`: a phone takes
    # home's queue for its lines (P2). Answered rows stay.
    def self.replace_carried!(conn : DB::Connection, rows : Enumerable(CarriedRow)) : Nil
      conn.exec "DELETE FROM write_conflicts WHERE resolved_at IS NULL"
      carry_in!(conn, rows)
    end

    # Every note with an unanswered write conflict, and the 0-based lines
    # those conflicts are on: a block's line is how many of its note's
    # blocks sort before it, which is how `Blocks.join` lays a body out.
    # For the search's conflicts kind (plan 2052 S5), which scans a
    # note's text and has no other way to know which lines owe an
    # answer. One query for the file, run only when that kind is asked.
    def self.lines_by_note(session : DB::Database | DB::Connection) : Hash(Int64, Set(Int32))
      found = {} of Int64 => Set(Int32)
      session.query(<<-SQL) do |rs|
        SELECT DISTINCT b.note_id,
               (SELECT COUNT(*) FROM blocks o WHERE o.note_id = b.note_id AND o.ordinal < b.ordinal)
        FROM write_conflicts c
        JOIN blocks b ON b.stable_id = c.block_stable_id
        WHERE c.resolved_at IS NULL
        SQL
        rs.each do
          note_id = rs.read(Int64)
          (found[note_id] ||= Set(Int32).new) << rs.read(Int64).to_i32
        end
      end
      found
    end

    # When each note's newest unanswered write conflict arrived, for the
    # Conflicts view's "newest first" (plan 2052 S7).
    def self.newest_by_note(session : DB::Database | DB::Connection) : Hash(Int64, String)
      found = {} of Int64 => String
      session.query(<<-SQL) do |rs|
        SELECT b.note_id, max(c.created_at)
        FROM write_conflicts c
        JOIN blocks b ON b.stable_id = c.block_stable_id
        WHERE c.resolved_at IS NULL
        GROUP BY b.note_id
        SQL
        rs.each { found[rs.read(Int64)] = rs.read(String) }
      end
      found
    end

    # The same list narrowed to one note -- what the body editor's gutter
    # asks when a note is opened or reloaded.
    def self.pending_for_note(db : Database, note_id : Int64) : Array(Pending)
      read(db, "#{SELECT_PENDING} AND b.note_id = :note_id ORDER BY b.ordinal, c.id", note_id)
    end

    # Every unresolved row anchored to one block, oldest first: the
    # numbered list a resolver shows for a single line.
    def self.pending_for_block(db : Database, block_stable_id : String) : Array(Pending)
      pending(db).select { |row| row.block_stable_id == block_stable_id }
    end

    # How many **lines** are waiting, file-wide.
    #
    # `COUNT(DISTINCT block_stable_id)` rather than a count of rows, and
    # the difference is the N-way generalisation showing up in the one
    # number a person reads. A line carrying three incoming versions is
    # one decision, not three, and a footer saying "3" over a note with a
    # single mark in its gutter would be describing bookkeeping rather
    # than work. It is also what makes the number match the marks: one
    # mark per line, one unit per mark.
    #
    # A COUNT rather than `pending.size` for `Conflicts.pending_count`'s
    # reason: the footer asks this every frame and must not pay for the
    # text of every side to render one number. The JOIN is what keeps it
    # honest -- a count that included rows whose line has been deleted
    # would offer a number no surface can take the person to.
    def self.pending_count(db : Database) : Int32
      db.db.scalar(<<-SQL).as(Int64).to_i
        SELECT COUNT(DISTINCT c.block_stable_id)
        FROM write_conflicts c
        JOIN blocks b ON b.stable_id = c.block_stable_id
        WHERE c.resolved_at IS NULL
        SQL
    end

    # Answer one line, retiring every version it carries.
    #
    # **Per line rather than per row, and that is the N-way part.** A
    # line with three incoming versions is not three questions; it is one
    # question with four answers (mine, or any of the three). So the
    # chosen row is stamped with what was done to it, its siblings are
    # stamped `'superseded'`, and the line leaves the gutter in one act.
    # Answering row 2 and leaving rows 1 and 3 pending would re-ask about
    # text that has just been replaced.
    #
    # `Mine` writes nothing to the note. Mine is what is already in
    # `blocks` -- the whole point of the merge keeping it there -- so
    # this is a stamp and nothing else, which also makes it safe on a
    # line somebody has since edited further: it asserts nothing about
    # the text.
    #
    # `Theirs` needs `version`, 1-based into the line's own list, and
    # writes that version's text over the block. `Edited` needs
    # `edited_text` and writes that. Both then re-sync the note's links,
    # for `Conflicts.resolve!`'s reason: an incoming `[[Wiki link]]` has
    # to become a real edge exactly as it would had it been typed.
    #
    # A `version` outside the list is refused rather than clamped. The
    # numbers are on screen next to the text they name, so an out-of-
    # range one means the caller is answering a list it is no longer
    # looking at, and silently resolving to the nearest neighbour would
    # discard somebody's text on a stale click.
    def self.resolve_line!(db : Database, block_stable_id : String,
                           resolution : Resolution, version : Int32? = nil,
                           edited_text : String? = nil) : Nil
      # Plan 285 (lane-busywrites; the audit, note 404): several windows
      # that must not be cut off part way, so this waits for the lock even
      # inside a caller's refuse-at-once scope (the UI's frame).
      WriteTransaction.waiting do
        if resolution.superseded?
          raise Error.new("Superseded is written to a line's other versions by #resolve_line!, " \
                          "never passed in -- it is not an answer anybody can give")
        end

        rows = pending_for_block(db, block_stable_id)
        raise Error.new("no unresolved write conflict on block #{block_stable_id}") if rows.empty?

        chosen =
          case resolution
          in Resolution::Theirs
            n = version || raise Error.new("Theirs needs the version number to take")
            rows.find { |row| row.number == n } ||
              raise Error.new("block #{block_stable_id} carries #{rows.size} incoming " \
                              "version(s), so version #{n} is not one of them")
          in Resolution::Mine, Resolution::Edited
            nil
          in Resolution::Superseded
            nil # unreachable: refused above
          end

        # One guarded window for every answer: the text, the stamps and
        # the sweep are written together or not at all. Mine writes no
        # text, but its stamp is a write like any other, and a notebook
        # this binary may not write takes none of them.
        WriteTransaction.open(db.db) do |conn|
          blocks = Blocks.new(conn)
          if resolution.edited?
            text = edited_text || raise Error.new("Edited resolution needs edited_text")
            # Typed by the person answering, so the line is this process's
            # writer's, as `Conflicts.write_line!` records an edited answer
            # (plan 2184, WC-AUTHOR). Theirs records nothing: the version it
            # takes back is the text its writer sent, and that write recorded it.
            blocks.set_text(block_stable_id, text)
            spans : String? = blocks.find(block_stable_id).try(&.rich_spans)
            line = [{block_stable_id, text, spans}] of Attribution::Line
            if writer = Attribution.process
              Attribution.record_lines!(conn, writer, Notes.new_stable_id, line)
            end
          elsif chosen
            blocks.set_text(block_stable_id, chosen.theirs_text)
          end

          rows.each do |row|
            stamp = (chosen && row.id != chosen.id) ? Resolution::Superseded : resolution
            conn.exec(<<-SQL, stamp.to_column, row.id)
            UPDATE write_conflicts
            SET resolved_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), resolution = :resolution
            WHERE id = :id
            SQL
          end

          sweep!(conn)
          nil
        end
        sync_links!(db, rows.first) if resolution.edited? || chosen
      end
    end

    # Retire rows whose line has been deleted.
    #
    # Not a correctness fix -- every read here JOINs `blocks`, so a
    # stranded row was never pending and no count, gutter or resolver has
    # ever offered one. It is bookkeeping: without it a file accumulates
    # rows that are permanently invisible and permanently unanswerable,
    # and `sqlite3` forensics cannot tell those from work still to do.
    #
    # `'stranded'` rather than `'mine'`, which is what deleting the line
    # nearly means. The person did delete a line that was carrying a
    # mark, so mine did win in a sense -- but they may equally have
    # deleted a note, or reverted, or drained a copy over it, and
    # recording a deliberate answer nobody gave is exactly the silence
    # #338 is about.
    #
    # Returns how many it retired, so a caller can say so.
    #
    # Takes a session rather than a `Database` because two of its three
    # callers are `Blocks#reconcile` and `Blocks#replace_all`, running
    # inside a write transaction on that transaction's own connection --
    # #315's rule. Both call it *after* their inserts, which matters:
    # `#reconcile` deletes a demoted block and re-inserts it under the
    # same `stable_id` in one transaction, and a sweep between those two
    # statements would retire a live line's marks.
    def self.sweep!(session : DB::Database | DB::Connection) : Int32
      session.exec(<<-SQL).rows_affected.to_i
        UPDATE write_conflicts
        SET resolved_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), resolution = 'stranded'
        WHERE resolved_at IS NULL
          AND block_stable_id NOT IN (SELECT stable_id FROM blocks)
        SQL
    end

    # Close every unanswered row whose incoming version is what its line
    # now says (plan 2052, CONFLICTSAME). Nothing is left to choose, yet
    # a person shown two identical versions still had to click one.
    #
    # Each is stamped `'mine'`: the line already holds the text, and
    # `Mine` is the answer that writes nothing. Being an answer, it goes
    # home as any answer does (`ConflictAnswers`).
    #
    # No row is filed equal to its line: every path that files one skips
    # an equal line. What this closes is a row whose line came to match
    # it later. On burl.burl that was rows 11-13 on note 1814 (measured
    # 2026-12-05): a forced write filed them, and 5-11 s later the same
    # lane wrote the same text with a base.
    #
    # Called inside each local write that changes a block's text, after
    # the change, and by `Database.open` for rows older builds left.
    # Returns how many it closed.
    def self.settle!(session : DB::Database | DB::Connection) : Int32
      session.exec(<<-SQL).rows_affected.to_i
        UPDATE write_conflicts
        SET resolved_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), resolution = 'mine'
        WHERE resolved_at IS NULL
          AND theirs_text = (SELECT b.text FROM blocks b WHERE b.stable_id = write_conflicts.block_stable_id)
        SQL
    end

    # Whether `#settle!` would close anything, so an open that finds
    # nothing writes nothing.
    def self.settleable?(session : DB::Database | DB::Connection) : Bool
      !session.query_one?(<<-SQL, as: Int64).nil?
        SELECT 1 FROM write_conflicts c JOIN blocks b ON b.stable_id = c.block_stable_id
        WHERE c.resolved_at IS NULL AND c.theirs_text = b.text LIMIT 1
        SQL
    end

    # `#sweep!`'s inverse, for a block that has come back (#473).
    #
    # **Undo is the only caller and the only reason this exists.**
    # `Notes#delete` sweeps, because a note deletion cascades its blocks
    # away and would otherwise leave rows that are permanently invisible
    # and permanently unanswerable -- the state the sweep's own comment
    # calls bookkeeping. But a delete in burl is undoable, and
    # `Blocks#restore_all` puts every block back **under its original
    # `stable_id`** (#40, so the content hash survives the round trip).
    # Without this the marks would not come back with them: the rows
    # would sit stamped `'stranded'` while the lines they belong to were
    # on screen again, which is a worse lie than the one #473 fixed,
    # because now there is something to point at.
    #
    # **Only `'stranded'` rows.** A row a person actually answered is
    # `'mine'`, `'theirs'` or `'edited'`, and reviving one of those would
    # re-ask a question somebody has already closed -- the exact thing
    # `#sweep!` refuses to do in the other direction when it declines to
    # record `'mine'` for a line that was merely deleted.
    #
    # Scoped to the ids handed in rather than "every stranded row whose
    # block exists again", which would be the tempting one-query version
    # and is wrong: two notes can be deleted and only one restored, and a
    # block identity is unique, so a query over the whole table would
    # revive marks belonging to a note still in the bin.
    def self.revive!(session : DB::Database | DB::Connection,
                     block_stable_ids : Enumerable(String)) : Int32
      ids = block_stable_ids.to_a
      return 0 if ids.empty?
      placeholders = Array.new(ids.size, "?").join(", ")
      session.exec(<<-SQL, args: ids).rows_affected.to_i
        UPDATE write_conflicts
        SET resolved_at = NULL, resolution = NULL
        WHERE resolution = 'stranded'
          AND block_stable_id IN (#{placeholders})
        SQL
    end

    # The link re-sync `Theirs` and `Edited` share, mirroring
    # `Conflicts.sync_incoming_links!`: either one writes new text into a
    # block, so a `[[Wiki link]]` that arrives with it has to become a
    # real edge the same way it would if somebody had typed it.
    private def self.sync_links!(db : Database, row : Pending) : Nil
      notes = Notes.new(db.db)
      if note_id = notes.resolve_stable_id(row.note_stable_id)
        if note = notes.find(note_id)
          notes.sync_links!(note.id, note.body)
        end
      end
    end

    # Runs one of the two `SELECT_PENDING` shapes and numbers the result.
    #
    # The numbering is done here rather than in SQL because the window
    # function that would do it (`ROW_NUMBER() OVER (PARTITION BY ...)`)
    # needs SQLite 3.25, and this query shape ends up nowhere near the
    # stored schema -- but ADR-0011's recovery ladder found a bundled
    # sqlite3 at 3.37 in the wild, the same finding that pushed
    # `group_concat`'s ORDER BY into a subquery, and there is no reason
    # to spend the floor on arithmetic two lines of Crystal do.
    private def self.read(db : Database, sql : String, note_id : Int64?) : Array(Pending)
      raw = [] of Tuple(Int64, String, String?, String, String?, String, String, String, String)
      block = ->(rs : DB::ResultSet) do
        rs.each do
          raw << {rs.read(Int64), rs.read(String), rs.read(String?), rs.read(String),
                  rs.read(String?), rs.read(String), rs.read(String), rs.read(String),
                  rs.read(String)}
        end
      end
      note_id ? db.db.query(sql, note_id, &block) : db.db.query(sql, &block)

      counts = Hash(String, Int32).new(0)
      raw.each { |row| counts[row[3]] += 1 }
      seen = Hash(String, Int32).new(0)
      raw.map do |(id, note_sid, title, block_sid, base, mine, theirs, origin, created)|
        seen[block_sid] += 1
        Pending.new(id, note_sid, title, block_sid, seen[block_sid], counts[block_sid],
          base, mine, theirs, Origin.from_column(origin), created)
      end
    end
  end
end
