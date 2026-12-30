require "./notes"
require "./remark_news"
require "./search"
require "./seen"

module Burl
  # The footer bell's numbers and its popup's rows (plan 369 slice 2,
  # REVIEW 1135 items 2, 3, 4 and 9b, frames U2-U5 and U12c).
  #
  # Two counts, "changed | questions" (Paul, item 2): notes with lines
  # changed since you looked, which is `Seen#unseen_ids` -- the tree's bold
  # set, new notes included (item 4) -- and open QUESTIONS anywhere in the
  # notebook, the set slice 1's `?open` search lists, run through the same
  # engine (`Search::Query.questions`). With changes tracking off there is
  # one count, the questions (item 9b), and the popup lists the notes that
  # hold them instead.
  #
  # Raylib-free, so `bell_spec.cr` drives it headless.
  class Bell
    # At most this many rows in the popup (U4, U12c).
    ROWS = 5

    # A note changed since you looked: one popup row (U4). `updated_at` is
    # the note's, which a drain stamps with the time the change arrived,
    # not the writer's (measured, `seen_drain_time_spec.cr`). `open` is how
    # many open questions it holds, for its '? N open' marker.
    record Update, note_id : Int64, title : String, updated_at : String,
      added : Int32, changed : Int32, removed : Int32, open : Int32

    # A note holding open questions, a row of the Questions tab (U12c): its newest
    # open question, and when that was asked -- the heading line's UUIDv7
    # milliseconds, nil for an id that is not one. `line_id` is that heading
    # line's stable id, which a click on the row resolves against the note
    # as it is then, so a line moved since this was counted is still found
    # (BELLCARET); nil when the note has no block for that line.
    record Asking, note_id : Int64, title : String, open : Int32,
      question : String, asked_ms : Int64?, line_id : String?

    # A remarked line with something new to you on it, a row of the
    # Remarks tab (plan 369, REVIEW 1522 item 1, frame 369-R1): the note
    # and the line, the newest new remark's author, time and words, and how
    # many are new on the line, so `new_count - 1` are replies under it.
    # `line_id` is resolved against the note as it is when the row is
    # clicked, as `Asking`'s is.
    record Remarking, note_id : Int64, title : String, line_id : String, line_text : String,
      author : String, at : String, words : String, new_count : Int32

    # `holding` is how many notes hold an open question: the Questions
    # tab's count line (BELLTABS), where `asking` stops at `ROWS`.
    # `remarks` is how many remarks are new to you, the footer's middle
    # number; `remarked` how many lines hold them, the Remarks tab's count
    # line, where `remarking` stops at `ROWS` (REVIEW 1522).
    record Summary, tracking : Bool, changed : Int32, open : Int32, holding : Int32,
      updates : Array(Update), asking : Array(Asking),
      remarks : Int32 = 0, remarked : Int32 = 0, remarking : Array(Remarking) = [] of Remarking do
      # Idle: nothing to count (U2), or with tracking off, no open
      # question and no new remark. The popup then shows its empty state
      # (U5).
      def idle? : Bool
        changed.zero? && open.zero? && remarks.zero?
      end
    end

    OPEN = Search::Query.questions(Search::QuestionState::Open)

    # Each live note's open-question lines, kept by the note's hash: a
    # note's answer is a function of its text, so only a note whose hash
    # moved is scanned again. Scanning all of burl.burl took about 300 ms
    # (2026-11-05, 13 open in 10 notes), on the UI thread at every refresh.
    @open = {} of Int64 => {String, Array(Int32)}

    # How many notes the last `#open_questions` scanned, for the spec that
    # holds the memo to re-scanning only what moved.
    getter scans = 0

    # The notes whose hash moved that the last `#open_questions` left for
    # someone else to scan, because its budget ran out. Each still answers
    # what it answered before it moved, until `#absorb` brings it up to
    # date. The app scans them off the frame (plan 196's jobs).
    getter unscanned = [] of Int64

    # What the last `#open_questions` answered, so the Updates view's
    # filter (plan 369 slice 3) lists the set the bell just counted
    # without scanning again.
    getter last = [] of {Int64, Array(Int32)}

    def initialize(@db : DB::Database, @notes : Notes)
    end

    def self.summary(db : DB::Database, notes : Notes, seen : Seen) : Summary
      new(db, notes).summary(seen)
    end

    # `unseen` is `seen.unseen_ids` when the caller has just asked for it,
    # as the app's refresh has, so it is not asked twice. `budget` caps the
    # notes scanned here (`#open_questions`); nil scans every one.
    #
    # The notes holding open questions are listed whatever changed: they
    # are the popup's Questions tab (BELLTABS, REVIEW 1165), with tracking
    # on or off (item 9b).
    #
    # `news` is what is new in the margin (`RemarkNews`), counted whether
    # or not changes are tracked: a remark is not a change to a line, and
    # its marks are its own. Nil leaves remarks out, at 0.
    def summary(seen : Seen, unseen : Array(Int64)? = nil, budget : Int32? = nil,
                news : RemarkNews? = nil) : Summary
      questions = open_questions(budget)
      open_by_note = questions.map { |(note_id, lines)| {note_id, lines.size} }.to_h
      open = open_by_note.values.sum
      asking = Bell.asking(@notes, questions)
      lines = news.try(&.lines) || [] of RemarkNews::Line
      remarks = lines.sum(&.new_count)
      remarking = Bell.remarking(@notes, lines)
      unless seen.enabled?
        return Summary.new(tracking: false, changed: 0, open: open, holding: open_by_note.size,
          updates: [] of Update, asking: asking, remarks: remarks, remarked: lines.size, remarking: remarking)
      end
      # The notes the Updates list shows since you looked: archived ones left
      # out (Paul, 2026-11-18, REVIEW 1522), so the count and the list agree.
      ids = Bell.live(@db, unseen || seen.unseen_ids)
      Summary.new(tracking: true, changed: ids.size, open: open, holding: open_by_note.size,
        updates: Bell.updates(@db, @notes, seen, ids, open_by_note), asking: asking,
        remarks: remarks, remarked: lines.size, remarking: remarking)
    end

    # The live notes and their hashes, by `notes_archived_idx` (v36),
    # covering, so no note row is read: the spec reads this constant's
    # query plan, so it cannot drift from what runs. Deleted notes are left
    # out through `notes_deleted_idx` (ADR-0066), not by `n.deleted = 0`,
    # which would read every row to ask.
    OPEN_QUESTIONS_SQL = <<-SQL
      SELECT n.id, h.hash FROM notes n JOIN note_hashes h ON h.note_id = n.id
      WHERE n.archived = 0 AND n.id NOT IN (SELECT id FROM notes WHERE deleted = 1) ORDER BY n.id
      SQL

    # `OPEN_QUESTIONS_SQL`'s rule for one note.
    OPEN_QUESTION_NOTE_SQL = <<-SQL
      SELECT n.id FROM notes n JOIN note_hashes h ON h.note_id = n.id
      WHERE n.id = ? AND n.archived = 0 AND n.deleted IS NOT 1
      SQL

    # Every live note holding an open question, by note id, with the lines
    # of its open questions' headings: `?open`, scanned by the search's
    # own engine (`Search.scan_note`) over the notes `Search.run` would
    # scan -- live ones, since the query does not ask for archived notes.
    #
    # At most `budget` notes are scanned; the rest go to `#unscanned`.
    def open_questions(budget : Int32? = nil) : Array({Int64, Array(Int32)})
      @scans = 0
      @unscanned = [] of Int64
      current = @db.query_all(OPEN_QUESTIONS_SQL, as: {Int64, Bytes})
      kept = {} of Int64 => {String, Array(Int32)}
      found = current.compact_map do |(id, raw)|
        hash = Merkle.hex(raw)
        known = @open[id]?
        entry = if known && known[0] == hash
                  known
                elsif budget.nil? || @scans < budget
                  @scans += 1
                  {hash, scan(id)}
                else
                  # Kept under the hash it was scanned at, so the next
                  # call still sees it as moved.
                  @unscanned << id
                  known || {"", [] of Int32}
                end
        kept[id] = entry
        {id, entry[1]} unless entry[1].empty?
      end
      @open = kept
      @last = found
    end

    # One note's open-question heading lines, as `#open_questions` finds
    # them, with no other note scanned: none for an archived note, a
    # deleted one or an id not in the file.
    def open_questions_of(note_id : Int64) : Array(Int32)
      @db.query_one?(OPEN_QUESTION_NOTE_SQL, note_id, as: Int64) ? scan(note_id) : [] of Int32
    end

    # The hash a note was last scanned at, for a reader that keeps its own
    # answers by the same hash (`Updates.asking`); nil for a note not
    # scanned yet.
    def hash_of(note_id : Int64) : String?
      @open[note_id]?.try(&.[0])
    end

    # Scans of notes made elsewhere -- `.scan_notes`, off the frame -- each
    # under the hash it was scanned at. A note that has moved again since
    # is scanned again by the next `#open_questions`.
    def absorb(scanned : Hash(Int64, {String, Array(Int32)})) : Nil
      scanned.each { |id, entry| @open[id] = entry if @open.has_key?(id) }
      @absorbed += 1
    end

    # How many times `#absorb` has landed: it changes this engine's answer
    # with no commit, so `Memo` keys on it.
    getter absorbed = 0

    # `ids`' open-question lines and each note's hash, read through `db`
    # alone, so a job can run it on a connection of its own (ADR-0050 B).
    # Each note and its hash are read in one transaction
    # (`Notes#find_with_hash`), so each hash names the text scanned. Not
    # inside a caller's transaction, which SQLite refuses to nest.
    def self.scan_notes(db : DB::Database, ids : Array(Int64)) : Hash(Int64, {String, Array(Int32)})
      notes = Notes.new(db)
      scanned = {} of Int64 => {String, Array(Int32)}
      ids.each do |id|
        note, hash = notes.find_with_hash(id) || next
        hash || next
        lines = Search.scan_note(note, OPEN).try(&.hit_lines.map(&.number)) || [] of Int32
        scanned[id] = {hash, lines}
      end
      scanned
    end

    private def scan(id : Int64) : Array(Int32)
      note = @notes.find(id) || return [] of Int32
      Search.scan_note(note, OPEN).try(&.hit_lines.map(&.number)) || [] of Int32
    end

    # Newest first by the note's `updated_at`, at most `ROWS`. The id
    # breaks a tie, so two notes stamped in one millisecond keep an order.
    #
    # Ordered by one query first, then only the rows shown are read and
    # diffed, rather than every unseen note to keep five (burl-support's
    # F3: about 12 ms a refresh in its run of the app). On a copy of
    # burl.burl, 27 unseen, a release build, warm: 1.69 ms before, 1.19 ms
    # after (median of four), the same rows.
    protected def self.updates(db : DB::Database, notes : Notes, seen : Seen, ids : Array(Int64),
                               open_by_note : Hash(Int64, Int32)) : Array(Update)
      return [] of Update if ids.empty?
      stamped = db.query_all(
        "SELECT id, updated_at FROM notes WHERE id IN (#{Array.new(ids.size, "?").join(", ")})",
        args: ids.map(&.as(DB::Any)), as: {Int64, String})
      rows = [] of Update
      stamped.sort_by { |(id, at)| {at, id} }.reverse!.each do |(id, _)|
        break if rows.size >= ROWS
        note = notes.find(id) || next
        changes = seen.changes(id) || next
        removed = changes.count(&.kind.removed?)
        added = changes.count(&.kind.added?)
        rows << Update.new(note_id: id, title: note.title, updated_at: note.updated_at,
          added: added, changed: changes.size - added - removed, removed: removed,
          open: open_by_note[id]? || 0)
      end
      rows
    end

    # `ids` without the archived notes among them, in their order.
    def self.live(db : Merkle::Session, ids : Array(Int64)) : Array(Int64)
      return ids if ids.empty?
      archived = db.query_all(
        "SELECT id FROM notes WHERE (archived = 1 OR deleted = 1) AND id IN (#{Array.new(ids.size, "?").join(", ")})",
        args: ids.map(&.as(DB::Any)), as: Int64).to_set
      ids.reject { |id| archived.includes?(id) }
    end

    # The Remarks tab's rows: `RemarkNews#lines`' order, newest first, at
    # most `ROWS`. A remark on a note that is gone is left out.
    protected def self.remarking(notes : Notes, lines : Array(RemarkNews::Line)) : Array(Remarking)
      rows = [] of Remarking
      lines.each do |line|
        break if rows.size >= ROWS
        note_id = notes.resolve_stable_id(line.note_stable_id) || next
        note = notes.find(note_id) || next
        newest = line.newest
        rows << Remarking.new(note_id: note_id, title: note.title, line_id: line.line_stable_id,
          line_text: line.line_text, author: newest.author, at: newest.at, words: newest.text,
          new_count: line.new_count)
      end
      rows
    end

    # Newest asked first, at most `ROWS`; a note whose newest question
    # carries no time goes last, by note id.
    protected def self.asking(notes : Notes, questions : Array({Int64, Array(Int32)})) : Array(Asking)
      rows = questions.compact_map do |(note_id, lines)|
        note = notes.find(note_id) || next
        ids = notes.blocks.of(note_id).map(&.stable_id)
        asked = BurlMd.questions(note.body).select { |q| lines.includes?(q.line) }
        dated = asked.map { |q| {q, ids[q.line]?.try { |id| asked_ms(id) }} }
        newest = dated.max_by? { |(_, ms)| ms || Int64::MIN } || next
        Asking.new(note_id: note_id, title: note.title, open: lines.size,
          question: newest[0].title, asked_ms: newest[1], line_id: ids[newest[0].line]?)
      end
      rows.each_with_index.to_a
        .sort_by { |(row, i)| {-(row.asked_ms || Int64::MIN // 2), i} }
        .map(&.[0]).first(ROWS)
    end

    # A UUIDv7's first 48 bits are milliseconds since the epoch; nil for
    # an id that is not a v7, rather than a time it does not hold. The
    # same reading as the search row's "asked" (`QuestionTag.asked_label`).
    def self.asked_ms(line_id : String) : Int64?
      return nil unless line_id.size == 32 && line_id[12] == '7'
      line_id[0, 12].to_i64?(16)
    end
  end
end
