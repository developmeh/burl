require "./phone_engine"
require "./conflict_answers"
require "./phone_kept_answers"

module Burl
  # Write conflicts on the phone (plan 2052 PHONEQUEUE P4; the design is
  # its note "DESIGN 2026-12-02 -- PHONEQUEUE"). The copy holds home's
  # unanswered rows for its lines (P1, P2), and an answer given here goes
  # home with the next sync (P3). This is what libburl hands the app:
  # each note's lines owed an answer, in the desktop card's shape and
  # order, the counts the strip shows, and the answer itself.
  class PhoneEngine
    # One version a line was sent: its number, which `#answer_conflict`
    # takes, its whole text, where it came from ("sent" or "saved", the
    # desktop card's words) and when it arrived.
    record ConflictVersion, number : Int32, text : String, origin : String, at : String, about : String? = nil

    # One line owed an answer, as the desktop card reads top to bottom
    # (`app_conflict_card.cr`): what the line said before both edits
    # (nil when it is new on both sides), mine (the line as it stands),
    # then each version sent, oldest first. `row` is the line's place in
    # the note, 0-based, as `#lines` counts it.
    record ConflictLine, line : String, row : Int32, before : String?, mine : String,
      versions : Array(ConflictVersion)

    # Note `note_id`'s lines owed an answer, in the note's line order.
    # Refused for a note this copy does not hold.
    def conflicts(note_id : Int64) : Array(ConflictLine)
      notes = Notes.new(@db.db)
      notes.find(note_id) || raise Refused.new("note #{note_id} is not in this copy")
      rows = notes.blocks.of(note_id).each_with_index.to_h { |block, i| {block.stable_id, i} }
      owed = WriteConflicts.pending_for_note(@db, note_id).group_by(&.block_stable_id).compact_map do |line, versions|
        row = rows[line]? || next
        first = versions.first
        ConflictLine.new(line, row, first.base_text, first.mine_text,
          versions.sort_by(&.number).map { |v| ConflictVersion.new(v.number, v.theirs_text, v.origin.label, v.created_at) })
      end
      # A line with a write conflict is answered first; its kept answer is
      # offered after.
      sid = notes.find(note_id).not_nil!.stable_id
      (kept_answers[sid]? || [] of Kept).group_by(&.line.not_nil!).each do |line, kept|
        row = rows[line]? || next
        next if owed.any? { |c| c.line == line }
        owed << ConflictLine.new(line, row, nil, notes.blocks.of(note_id)[row].text,
          kept.map_with_index { |k, i| ConflictVersion.new(i + 1, k.now, "kept", k.at, k.question) })
      end
      owed.sort_by!(&.row)
    end

    # How many lines owe an answer in each note that has one, by note id:
    # the strip's "8 write conflicts" (P5).
    def conflict_counts : Hash(Int64, Int32)
      counts = WriteConflicts.lines_by_note(@db.db).transform_values(&.size)
      kept_counts.each { |id, lines| counts[id] = counts.fetch(id, 0) + lines }
      counts
    end

    # The lines of `#conflict_counts` that a kept answer waits on, which are
    # not conflicts to the person, by note id.
    def kept_counts : Hash(Int64, Int32)
      counts = {} of Int64 => Int32
      kept_answers.each do |sid, kept|
        id = @db.db.query_one?("SELECT id FROM notes WHERE stable_id = ?", sid, as: Int64) || next
        taken = WriteConflicts.pending_for_note(@db, id).map(&.block_stable_id).to_set
        lines = kept.compact_map(&.line).uniq!.count { |line| !taken.includes?(line) }
        counts[id] = lines if lines > 0
      end
      counts
    end

    # Answers line `line` of note `note_id`: version 0 keeps mine, N takes
    # version N whole. Written as the desktop writes it
    # (`WriteConflicts.resolve_line!`), signed by the phone's key when one
    # is given, as `#answer` signs; saved at once for `#write_answer`'s
    # reason, and the note's page written again. Returns the page's path.
    # It waits here until a sync sends it (`.pending_at`, P3). A line with
    # nothing owed, or a version it was not sent, is refused, and nothing
    # is written.
    def answer_conflict(note_id : Int64, line : String, version : Int32,
                        signer : Identity::Signs? = nil) : String
      published_dir
      owed = conflicts(note_id).find { |c| c.line == line } ||
             raise Refused.new("that line has no write conflict waiting")
      if owed.versions.first.origin == "kept"
        return answer_kept(note_id, line, version, signer)
      end
      unless version.zero? || owed.versions.any? { |v| v.number == version }
        raise Refused.new("that line was not sent a version #{version}")
      end
      previous = Attribution.device_signer
      Attribution.device_signer = signer
      begin
        if version.zero?
          WriteConflicts.resolve_line!(@db, line, WriteConflicts::Resolution::Mine)
        else
          WriteConflicts.resolve_line!(@db, line, WriteConflicts::Resolution::Theirs, version: version)
        end
      ensure
        Attribution.device_signer = previous
      end
      @db.save
      page(note_id)
    end
  end
end
