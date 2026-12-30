module Burl
  # A file attached again to the entry that was left without its bytes
  # (ADR-0037), from `#add` and `#add_file`.
  class Attachments
    # The size of the file note `note_id` names `filename` and does not
    # hold the bytes of, or 0.
    private def missing_size(note_id : Int64, filename : String) : Int64
      @db.query_one?(<<-SQL, note_id, filename, as: Int64) || 0_i64
        SELECT f.size_raw FROM note_files n JOIN files f ON f.id = n.file_id
         WHERE n.note_id = ?1 AND n.filename = ?2 AND f.size_raw > 0
           AND NOT EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
         LIMIT 1
        SQL
    end

    # Puts `bytes` into the entry of note `note_id` named `filename` that
    # was left without them, when they are the ones it names: a copy made
    # without attachments, and the file attached again. Nil, with nothing
    # written, when there is no such entry.
    private def fill_missing(note_id : Int64, filename : String, bytes : Bytes) : Attachment?
      return nil if missing_size(note_id, filename) != bytes.size
      file_id = @db.query_one?(<<-SQL, note_id, filename, Attachments.content_digest(bytes), as: Int64)
        SELECT f.id FROM note_files n JOIN files f ON f.id = n.file_id
         WHERE n.note_id = ?1 AND n.filename = ?2 AND f.content_hash = ?3
        SQL
      return nil unless file_id
      filled = publishing(note_id, ReadOnly::Write::Attach) do |conn|
        Attachments.fill_row(conn, file_id, bytes)
      end
      return nil unless filled
      list(note_id).find { |a| a.file_id == file_id && a.filename == filename }
    end
  end
end
