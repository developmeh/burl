module Burl
  module Import
    # An empty entry and a note that holds it: file id, digest, note id and
    # the note's stable id.
    alias EmptyHeld = {Int64, String, Int64, String}

    def self.empty_held(conn : DB::Connection, empty : Array({Int64, String})) : Array(EmptyHeld)
      empty.flat_map do |(file_id, digest)|
        conn.query_all("SELECT n.note_id, o.stable_id FROM note_files n JOIN notes o ON o.id = n.note_id " \
                       "WHERE n.file_id = ?", file_id, as: {Int64, String})
          .map { |(note_id, sid)| {file_id, digest, note_id, sid} }
      end
    end

    # Fills the empty entries here whose contents `source` holds, and gives
    # each note that holds one, now or in `before`, the other names theirs
    # has for those contents. A side whose entry was empty never saw them: a
    # copy without attachments shows one name per contents. So a filled copy
    # holds every name, and a name it lacks after this is one it removed.
    # `before` is what was held before the merge wrote, which may have
    # removed the one name shown.
    def self.fill_and_name(conn : DB::Connection, theirs : Hash(String, Array(AttachmentRow)),
                           source : AttachmentBytes,
                           before : Array(EmptyHeld) = [] of EmptyHeld) : {Int32, Int64}
      held = before | empty_held(conn, source.fillable(conn))
      filled = source.fill_empty(conn)
      held.each do |(file_id, digest, note_id, sid)|
        next unless conn.query_one?("SELECT 1 FROM notes WHERE id = ?", note_id, as: Int64)
        theirs[sid]?.try &.each do |t|
          next if t.digest != digest || !t.present || t.kind.shortcut?
          next if Attachments.named?(conn, note_id, t.filename)
          if t.kind.sqlar?
            source.copy_sqlar(conn, note_id, t)
          elsif Attachments.chunks?(conn, file_id)
            Attachments.link_file!(conn, note_id, file_id, t.role, t.filename) # rule:nameatfill
          else
            next
          end
          Merkle.new(conn).touch!(note_id)
        end
      end
      filled
    end

    # Whether theirs holds any small file by name alone, as a copy without
    # attachments does until its contents arrive. A whole notebook holds
    # none, so what it lacks it removed.
    def self.names_only?(theirs : Hash(String, Array(AttachmentRow))) : Bool
      theirs.each_value.any? do |rows|
        rows.any? { |r| r.kind.chunked? && !r.present && 0 < r.size <= Attachments::SQLAR_MAX_BYTES }
      end
    end

    # Whether theirs holds any small file the large way, filled or not.
    def self.holds_small_large?(theirs : Hash(String, Array(AttachmentRow))) : Bool
      theirs.each_value.any? do |rows|
        rows.any? { |r| r.kind.chunked? && 0 < r.size <= Attachments::SQLAR_MAX_BYTES }
      end
    end
  end
end
