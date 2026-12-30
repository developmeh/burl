module Burl
  # A file attached again to the entry that was left without its bytes
  # (ADR-0037), from `#add` and `#add_file`.
  class Attachments
    # Whether attaching the file at `path` as `filename` fills a missing
    # entry. For a caller that refuses a taken name itself.
    def fills_missing?(note_id : Int64, filename : String, path : String) : Bool
      size = missing_size(note_id, filename)
      return false if size.zero? || Database.held_by_this_process?(path) || File.info?(path).try(&.size) != size
      bytes = Attachments.regular_file_bytes(path, size)
      !bytes.nil? && !missing_id(note_id, filename, Attachments.content_digest(bytes)).nil?
    end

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

    # The file of the entry of note `note_id` named `filename` whose
    # contents have `digest`, or nil.
    private def missing_id(note_id : Int64, filename : String, digest : String) : Int64?
      @db.query_one?(<<-SQL, note_id, filename, digest, as: Int64)
        SELECT f.id FROM note_files n JOIN files f ON f.id = n.file_id
         WHERE n.note_id = ?1 AND n.filename = ?2 AND f.content_hash = ?3
        SQL
    end

    # Puts `bytes` into the entry of note `note_id` named `filename` that
    # was left without them, when they are the ones it names: a copy made
    # without attachments, and the file attached again. Nil, with nothing
    # written, when there is no such entry.
    private def fill_missing(note_id : Int64, filename : String, bytes : Bytes) : Attachment?
      return nil if missing_size(note_id, filename) != bytes.size
      file_id = missing_id(note_id, filename, Attachments.content_digest(bytes))
      return nil unless file_id
      filled = publishing(note_id, ReadOnly::Write::Attach) do |conn|
        Attachments.fill_row(conn, file_id, bytes)
      end
      return nil unless filled
      list(note_id).find { |a| a.file_id == file_id && a.filename == filename }
    end
  end
end
