require "./notes"
require "./seen"
require "./bell"
require "./remark_news"

module Burl
  # The full-page Updates view's rows (plan 369 slice 3, REVIEW 1135; frames
  # U6, U8, U9, U10). The bell's popup is the brief overview of the same
  # things (`Bell`); this is every row of them.
  #
  # Three lists, one per state of the view's control row:
  #
  # - **Since you looked** (U6, the default): every note `Seen#unseen_ids`
  #   names -- the set the bell counts on its left, new notes included
  #   (item 4) -- newest first, each with its lines added, changed and
  #   removed.
  # - **A window** (U9): day, week or all, every live note changed in it,
  #   ones you have read included. A row says "changed", or "new note" for a
  #   note created inside the window, with no line counts: counts follow
  #   the tab, not the row (item 7, Paul: "Time only").
  # - **Open questions** (U8): every note holding one, however old (item 6),
  #   found by slice 1's engine through `Bell#open_questions`.
  #
  # Raylib-free, so `updates_spec.cr` drives it headless.
  class Updates
    # The view's time window. `Looked` is "since you looked", which has no
    # start time: it is read from `note_seen`, not from a clock.
    enum Window
      Looked
      Day
      Week
      All

      # Where the window starts, rolling back from `now` (ruled 2026-11-06,
      # P6: the last 24 hours and the last 7 days); nil for no time bound.
      def since(now : Time) : Time?
        case self
        in .day?           then now - 24.hours
        in .week?          then now - 7.days
        in .looked?, .all? then nil
        end
      end

      # The spelling settings.json keeps it under (`key`), read back; nil
      # for anything this build does not write.
      def self.parse?(text : String) : Window?
        values.find { |w| w.key == text }
      end

      def key : String
        to_s.downcase
      end
    end

    # What a row says changed. `Counted` is since you looked, with line
    # counts; under a window a row says only `Changed` or `NewNote`.
    enum Said
      Counted
      Changed
      NewNote
      # A note whose only news since you looked is new remarks (REVIEW 1522
      # item 3, frame 369-R2), or any row of the remarks chip's list.
      Remarked
    end

    # One note in the change list. The counts are 0 unless `said` is
    # `Counted`. `open` is how many open questions it holds, for its
    # '? N open' marker. `remarks` is how many remarks on it are new to
    # you, for its '✎ N new' marker (REVIEW 1522 item 3); `remark_line` the
    # line of the newest of them, where a remark row's click lands, and
    # `remark_author` who wrote it.
    record Row, note_id : Int64, title : String, updated_at : String, said : Said,
      added : Int32, changed : Int32, removed : Int32, open : Int32,
      remarks : Int32 = 0, remark_line : String? = nil, remark_author : String? = nil

    # A note's new remarks, summed over its lines: how many, and the line
    # and remark that are newest.
    record Remarked, count : Int32, newest : RemarkNews::Line

    # One note holding open questions (U8): its first open question, which
    # is where a click lands, and when that was asked -- the heading line's
    # UUIDv7 milliseconds, nil for an id that is not one.
    record Asking, note_id : Int64, title : String, open : Int32,
      question : String, line : Int32, asked_ms : Int64?

    # `updated_at`'s own form, so a window's start compares as text with
    # the column (`strftime('%Y-%m-%dT%H:%M:%fZ', 'now')`).
    def self.stamp(at : Time) : String
      at.to_utc.to_s("%Y-%m-%dT%H:%M:%S.%3NZ")
    end

    # The change list for `window`, newest first by the note's `updated_at`,
    # the id breaking a tie as the bell's does. `questions` is the bell
    # engine's `#open_questions`, for each row's marker.
    #
    # `news` is `RemarkNews#lines`: each row carries its note's new
    # remarks, and since you looked a note whose only news is remarks is
    # listed too, at its newest remark's time (REVIEW 1522 item 3). The
    # other windows list by time, not by what you have read, so they mark
    # remarks and add no rows.
    def self.changes(db : DB::Database, notes : Notes, seen : Seen, window : Window, now : Time,
                     questions : Array({Int64, Array(Int32)}),
                     news : Array(RemarkNews::Line) = [] of RemarkNews::Line) : Array(Row)
      open = questions.map { |(id, lines)| {id, lines.size} }.to_h
      remarked = by_note(notes, news)
      rows = window.looked? ? looked(db, notes, seen, open) : windowed(db, window, now, open)
      rows = rows.map { |row| with_remarks(row, remarked[row.note_id]?) }
      return rows unless window.looked?
      listed = rows.map(&.note_id).to_set
      only = remarked.compact_map do |(id, r)|
        next if listed.includes?(id)
        note = notes.find(id) || next
        remark_row(note, r, open[id]? || 0)
      end
      (rows + only).sort_by { |row| {row.updated_at, row.note_id} }.reverse!
    end

    # The remarks chip's list: every note with remarks new to you, however
    # old, newest remark first (REVIEW 1522 item 3), as the questions chip
    # lists every note holding one.
    def self.remarked(notes : Notes, news : Array(RemarkNews::Line),
                      questions : Array({Int64, Array(Int32)})) : Array(Row)
      open = questions.map { |(id, lines)| {id, lines.size} }.to_h
      by_note(notes, news).compact_map do |(id, r)|
        note = notes.find(id) || next
        remark_row(note, r, open[id]? || 0)
      end.sort_by! { |row| {row.updated_at, row.note_id} }.reverse!
    end

    # `news` by note id, each note's lines summed. A remark on a note that
    # is gone is left out.
    private def self.by_note(notes : Notes, news : Array(RemarkNews::Line)) : Hash(Int64, Remarked)
      out = {} of Int64 => Remarked
      news.group_by(&.note_stable_id).each do |(stable, lines)|
        id = notes.resolve_stable_id(stable) || next
        newest = lines.max_by { |l| {l.newest.at, l.newest.stable_id} }
        out[id] = Remarked.new(lines.sum(&.new_count), newest)
      end
      out
    end

    private def self.with_remarks(row : Row, r : Remarked?) : Row
      return row unless r
      row.copy_with(remarks: r.count, remark_line: r.newest.line_stable_id, remark_author: r.newest.newest.author)
    end

    private def self.remark_row(note : Note, r : Remarked, open : Int32) : Row
      Row.new(note_id: note.id, title: note.title, updated_at: r.newest.newest.at, said: Said::Remarked,
        added: 0, changed: 0, removed: 0, open: open, remarks: r.count,
        remark_line: r.newest.line_stable_id, remark_author: r.newest.newest.author)
    end

    # Every note changed since you looked. The diffs are `Seen`'s, which
    # `#unseen_ids` has just made, so with the app's memo each is a lookup.
    private def self.looked(db : DB::Database, notes : Notes, seen : Seen,
                            open : Hash(Int64, Int32)) : Array(Row)
      ids = seen.unseen_ids
      return [] of Row if ids.empty?
      stamped = db.query_all(
        # Archived notes are left out (Paul, 2026-11-18, REVIEW 1522), as
        # the other windows leave them out.
        "SELECT id, title, updated_at FROM notes WHERE archived = 0 AND deleted = 0 AND id IN (#{Array.new(ids.size, "?").join(", ")})",
        args: ids.map(&.as(DB::Any)), as: {Int64, String, String})
      stamped.sort_by { |(id, _, at)| {at, id} }.reverse!.compact_map do |(id, title, at)|
        changes = seen.changes(id) || next
        added, changed, removed = counts(changes)
        Row.new(note_id: id, title: title, updated_at: at, said: Said::Counted,
          added: added, changed: changed, removed: removed, open: open[id]? || 0)
      end
    end

    # Every live note changed inside the window. Archived notes are left
    # out, as the tree and search leave them out. Under 'all' every row says
    # "changed": every note was created within it (ruled 2026-11-06, P11).
    private def self.windowed(db : DB::Database, window : Window, now : Time,
                              open : Hash(Int64, Int32)) : Array(Row)
      since = window.since(now).try { |at| stamp(at) }
      rows = db.query_all(<<-SQL, since, since, as: {Int64, String, String, String})
        SELECT id, title, updated_at, created_at FROM notes
        WHERE archived = 0 AND deleted = 0 AND (? IS NULL OR updated_at >= ?)
        ORDER BY updated_at DESC, id DESC
        SQL
      rows.map do |(id, title, updated, created)|
        said = since && created >= since ? Said::NewNote : Said::Changed
        Row.new(note_id: id, title: title, updated_at: updated, said: said,
          added: 0, changed: 0, removed: 0, open: open[id]? || 0)
      end
    end

    # Lines added, changed and removed, as the bell's rows and the changes
    # view count them.
    def self.counts(changes : Array(Seen::Change)) : {Int32, Int32, Int32}
      removed = changes.count(&.kind.removed?)
      added = changes.count(&.kind.added?)
      {added, changes.size - added - removed, removed}
    end

    # The notes holding open questions, newest asked first by the question
    # each row names, its first (ruled 2026-11-06, P2 and P3). A question
    # whose heading carries no time goes last, in the order found.
    #
    # With a `memo` and the hash each note was scanned at (`hash_of`, the
    # bell's `#hash_of`), a note whose hash has not moved is not read again
    # (burl-support's F4: about 4 ms a refresh for 200 question notes, on
    # every refresh). A row is a function of the note's text, which its
    # hash names.
    def self.asking(notes : Notes, questions : Array({Int64, Array(Int32)}),
                    memo : AskingMemo? = nil, hash_of : Proc(Int64, String?)? = nil) : Array(Asking)
      memo.try(&.start)
      rows = questions.compact_map do |(note_id, lines)|
        hash = hash_of.try(&.call(note_id))
        if memo && hash
          next memo.fetch(note_id, hash) { asking_row(notes, note_id, lines) }
        end
        asking_row(notes, note_id, lines)
      end
      rows.each_with_index.to_a
        .sort_by { |(row, i)| {-(row.asked_ms || Int64::MIN // 2), i} }
        .map(&.[0])
    end

    private def self.asking_row(notes : Notes, note_id : Int64, lines : Array(Int32)) : Asking?
      note = notes.find(note_id) || return nil
      first = BurlMd.questions(note.body).select { |q| lines.includes?(q.line) }.min_by?(&.line) || return nil
      ids = notes.blocks.of(note_id).map(&.stable_id)
      Asking.new(note_id: note_id, title: note.title, open: lines.size, question: first.title,
        line: first.line, asked_ms: ids[first.line]?.try { |id| Bell.asked_ms(id) })
    end

    # The open-questions rows kept by note and hash, for `.asking`. Each
    # call keeps only the notes it asked about, so a note that stopped
    # holding a question, or went, is let go.
    class AskingMemo
      @rows = {} of Int64 => {String, Asking?}
      @kept = {} of Int64 => {String, Asking?}

      # How many notes the last `.asking` read, for the spec that holds it
      # to reading only what moved.
      getter reads = 0

      def start : Nil
        @rows = @kept
        @kept = {} of Int64 => {String, Asking?}
        @reads = 0
      end

      def fetch(note_id : Int64, hash : String, & : -> Asking?) : Asking?
        known = @rows[note_id]?
        row = if known && known[0] == hash
                known[1]
              else
                @reads += 1
                yield
              end
        @kept[note_id] = {hash, row}
        row
      end
    end
  end
end
