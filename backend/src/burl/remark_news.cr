require "./annotations"
require "./device_id"
require "./seen_marks"
require "./write_transaction"

module Burl
  # Which remarks are new to the person at this machine (plan 369, REVIEW
  # 1522; Paul, 2026-11-18). A remark is new until its line's card has
  # been open in front of them (item 2), and their own remarks, the ones
  # whose author is this machine's device id, never are. An agent's
  # remark counts even when the agent runs here: its author is
  # "burl-mcp on <host>", not the device id.
  #
  # The marks are `SeenMarks` rows under `SeenMarks.person(device)`.
  # Like every `note_seen` row they are outside the merkle hash and no
  # drain merges them (ADR-0053), so they are this machine's alone: a
  # remark read on the laptop is still new on the desktop, as a note
  # seen on one is still changed on the other. A remark that arrives by
  # a drain is unmarked here, so it is new.
  class RemarkNews
    # One remarked line with something new on it: the bell's Remarks row
    # (item 1). `newest` is the latest new remark, whose author, time and
    # first words the row shows; `new_count` counts the new ones on the
    # line, so `new_count - 1` of them are replies under it.
    record Line,
      note_stable_id : String,
      line_stable_id : String,
      line_text : String,
      newest : Annotations::Annotation,
      new_count : Int32

    getter device : String

    def initialize(@db : Merkle::Session, @device : String = DeviceId.current)
      @marks = SeenMarks.new(@db, SeenMarks.person(@device))
    end

    # Every line holding a live remark that is new to this person, newest
    # first. A retired remark has lost its line and a removed one is not
    # a remark, so neither counts.
    def lines : Array(Line)
      fresh = unread
      fresh.group_by { |a| {a.note_stable_id, a.line_stable_id} }.map do |(note, line), rows|
        newest = rows.max_by { |a| {a.at, a.stable_id} }
        Line.new(note, line, newest.line_text, newest, rows.size)
      end.sort_by! { |line| {line.newest.at, line.newest.stable_id} }.reverse!
    end

    # How many remarks are new, for the bell's footer number.
    def count : Int32
      unread.size
    end

    # Mark every live remark on `line_stable_id` read: its card has been
    # open (item 2). Best-effort, as every `SeenMarks` write is.
    def read_line!(line_stable_id : String) : SeenMarks::Outcome
      read_lines!([line_stable_id])
    end

    # Every line in `line_stable_ids` read in one write: Expand all opens
    # many cards at once (burl-support2, on S2).
    def read_lines!(line_stable_ids : Enumerable(String)) : SeenMarks::Outcome
      wanted = line_stable_ids.to_set
      ids = live.select { |a| wanted.includes?(a.line_stable_id) }.map(&.stable_id)
      @marks.mark!(ids.map { |id| {id, SeenMarks::REMARK} })
    end

    # Every remark new to this person, by stable id: what Clear all reads
    # (S4).
    def unread_ids : Array(String)
      unread.map(&.stable_id)
    end

    # Marks `ids` read on `conn`, and forgets those marks again for an
    # undo, each inside the caller's one write (S4, burl-support2's F1).
    def read_on(conn : DB::Connection, ids : Array(String)) : Nil
      ids.each do |id|
        conn.exec(<<-SQL, id, SeenMarks.person(@device), SeenMarks::REMARK)
          INSERT INTO note_seen (note_stable_id, device, seen_hash) VALUES (?, ?, ?)
          ON CONFLICT(note_stable_id, device) DO UPDATE SET seen_hash = excluded.seen_hash
          SQL
      end
    end

    def unread_on(conn : DB::Connection, ids : Array(String)) : Nil
      ids.each do |id|
        conn.exec("DELETE FROM note_seen WHERE note_stable_id = ? AND device = ?", id, SeenMarks.person(@device))
      end
    end

    private def unread : Array(Annotations::Annotation)
      rows = live.reject { |a| a.author == @device }
      held = @marks.marks(rows.map(&.stable_id))
      rows.reject { |a| held.has_key?(a.stable_id) }
    end

    # The archived notes, by `notes_archived_idx` (v36), and the deleted ones
    # not already among them, by `notes_deleted_idx` (ADR-0066): the spec
    # reads this constant's query plan, so it cannot drift from what runs.
    # Two reads rather than one OR, because SQLite scans the table for the
    # OR on a small file instead of using both indexes.
    LIVE_SQL = "SELECT stable_id FROM notes WHERE archived = 1 " \
               "UNION ALL SELECT stable_id FROM notes WHERE deleted = 1 AND archived = 0"

    # Live remarks: neither retired nor removed, and not on an archived
    # note. Paul, 2026-11-18 (REVIEW 1522): archived notes are left out of
    # "since you looked", and the bell counts what the list shows.
    private def live : Array(Annotations::Annotation)
      archived = @db.query_all(LIVE_SQL, as: String).to_set
      Annotations.new(@db).all.reject { |a| a.retired? || archived.includes?(a.note_stable_id) }
    end
  end
end
