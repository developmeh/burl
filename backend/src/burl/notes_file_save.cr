require "./notes"

module Burl
  # A save through a file (ADR-0078). Only burl-mount requires this file.
  class Notes
    # A line of the file that waits on a card of line `line`.
    record FileCard, line : String, base : String?, text : String

    # What goes into the write log when a newer burl has upgraded the file:
    # the entry's `base` and its `change`, already made safe for a replay that
    # knows nothing of files.
    record FileKept, base : String, change : Array({String?, String})

    # The note is not the version the save was worked out against.
    class FileSaveStale < Exception
    end

    # `note_log`'s `by` for the text a file save found in the note.
    FOUND_BY_FILE_SAVE = "found:mount"

    # Merges `lines` into note `id` and files `cards`, in one window, if the
    # note is still version `expected`. The text found is logged first when
    # history does not hold it, so no save replaces text nobody can get back.
    # `force` is a save whose writer's version is not known.
    #
    # On a file a newer burl has upgraded, `kept` goes into the write log and
    # `KeptInLog` is raised. Any other refusal is raised as it is and leaves
    # nothing: `#merge_body_lines` cannot log it from inside this window.
    def file_save(id : Int64, expected : String?, lines : Array({String?, String}),
                  base : Array({String, String}), force : Bool, cards : Array(FileCard),
                  kept : FileKept) : Blocks::BufferMerge
      in_write_window do |conn|
        current = NoteLog.version_of(conn, id)
        raise FileSaveStale.new("the note changed") unless current.try(&.hexstring) == expected
        log_found_text!(conn, id, current)
        merged = if force
                   force_body_lines(id, lines, remap_spans: true)
                 else
                   merge_body_lines(id, lines, base_by_slot(id, base), Blocks::Side::Theirs, remap_spans: true)
                 end
        unless cards.empty?
          note = conn.query_one("SELECT stable_id FROM notes WHERE id = ?", id, as: String)
          cards.each do |card|
            WriteConflicts.queue!(conn, note, card.line, card.base, card.text,
              WriteConflicts::Origin::Submitted)
          end
        end
        merged
      end
    rescue ex : NewerFileRefused | UnknownSchemaRefused
      WriteLog.keep_save!(@db, id, kept.base, kept.change, ex)
    end

    # `base` as `#merge_body_lines` takes it, each line in the slot it had, as
    # `#blocks_at` places a version's: a line a whole-body write has made again
    # since is then still matched.
    private def base_by_slot(id : Int64, base : Array({String, String})) : Array(Blocks::Block)
      current = @blocks.of(id)
      base.map_with_index do |(stable_id, text), i|
        Blocks::Block.new(0_i64, id, current[i]?.try(&.ordinal) || "", text, nil, stable_id)
      end
    end

    # A `save` row for the note as it stands, unless the newest version in
    # history is this one.
    private def log_found_text!(conn : DB::Connection, id : Int64, current : Bytes?) : Nil
      newest = conn.query_one?(<<-SQL, id, as: Bytes)
        SELECT version FROM note_log
         WHERE note = (SELECT stable_id FROM notes WHERE id = ?) AND version IS NOT NULL
         ORDER BY seq DESC LIMIT 1
        SQL
      return if newest && newest == current
      by = NoteLog.by
      begin
        NoteLog.by = FOUND_BY_FILE_SAVE
        NoteLog.append!(conn, id, "save")
      ensure
        NoteLog.by = by
      end
    end
  end
end
