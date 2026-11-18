# Renaming an attachment and moving it to another note (plan 430, slice
# 1a): the two writes the verb registry's attachment verbs make, kept
# apart from the add/list/open/remove `attachments.cr` holds.
module Burl
  class Attachments
    # A rename or move this file cannot make. The message says why, and
    # nothing was written.
    class Refused < Exception
    end

    # Renames `attachment` on its note to `name` (plan 430, slice 1a).
    #
    # Each tier keeps the filename in its own row: `sqlar` in `filename`
    # and in its `name` key (`Attachment#sqlar_name`), a link in
    # `shortcuts.filename`, and a large file in `files.name_hint`. That
    # last row is shared by every note attaching the same bytes, so a
    # large file another note also attaches is refused until Paul rules
    # what its rename means (plan 430, question S1-2). A name the note
    # already uses for another attachment is refused too: a note's
    # attachments are named apart, and a drain matches them by name.
    def rename(attachment : Attachment, name : String) : Nil
      check_rename!(attachment, name)
      publishing(attachment.note_id, ReadOnly::Write::Attach) do |conn|
        case attachment.kind
        in Attachment::Kind::Sqlar
          conn.exec "UPDATE sqlar SET name = :new_name, filename = :filename WHERE name = :name",
            "notes/#{attachment.note_id}/#{name}", name, attachment.sqlar_name
        in Attachment::Kind::Chunked
          conn.exec "UPDATE files SET name_hint = :name WHERE id = :id", name, attachment.file_id
        in Attachment::Kind::Shortcut
          conn.exec "UPDATE shortcuts SET filename = :name WHERE id = :id", name, attachment.shortcut_id
        end
      end
    end

    # Moves `attachment` from its note to note `to`, keeping its name and
    # its bytes (plan 430, slice 1a). Both notes are rehashed in the one
    # window. The source is checked as a removal, which an archived note
    # allows (`ReadOnly::ALLOWED_ON_ARCHIVED`), and the target as an
    # attach, which it refuses.
    def move(attachment : Attachment, to : Int64) : Nil
      check_move!(attachment, to)
      from = attachment.note_id
      WriteTransaction.open(@db) do |conn|
        ReadOnly.check!(conn, from, ReadOnly::Write::RemoveAttachment)
        ReadOnly.check!(conn, to, ReadOnly::Write::Attach)
        case attachment.kind
        in Attachment::Kind::Sqlar
          conn.exec "UPDATE sqlar SET name = :new_name, note_id = :to WHERE name = :name",
            "notes/#{to}/#{attachment.filename}", to, attachment.sqlar_name
        in Attachment::Kind::Chunked
          conn.exec "UPDATE note_files SET note_id = :to WHERE note_id = :from AND file_id = :file_id",
            to, from, attachment.file_id
        in Attachment::Kind::Shortcut
          conn.exec "UPDATE shortcuts SET note_id = :to WHERE id = :id", to, attachment.shortcut_id
        end
        merkle = Merkle.new(conn)
        merkle.touch!(from)
        merkle.touch!(to)
      end
    end

    # Refuses a name no attachment may have, on every path that names
    # one: each add and a rename (plan 430 backlog (f)).
    #
    # A tier-1 file's sqlar name is `notes/<id>/<filename>`, and
    # `sqlite3 file.burl -A x` writes each row to its name as a path: a
    # `/`, a NUL, `.` or `..` would put the file outside `notes/`, or
    # nowhere, and an empty name would make `notes/<id>/` a directory
    # entry (burl-support, 2026-11-18).
    # Attaches a copy of `attachment` to note `to`, under the same name,
    # without reading its bytes (plan 430 slice 1c; Paul, T-3: *"each
    # note's attachments come along ... a large file is shared, not
    # duplicated"*). A small file's row is copied under `to`'s name; a
    # large file gains one more `note_files` row onto the SAME `files`
    # row, so the copy and the original share it, and its one name; a
    # link's row is copied, path and all. `to` is checked as an attach and
    # rehashed, in one window.
    def attach_copy(attachment : Attachment, to : Int64) : Nil
      # Refused only for the same name in the same tier: a small file and a
      # link may share a name on one note, and a copy of that note keeps
      # both (burl-support's T2).
      if list(to).any? { |a| a.filename == attachment.filename && a.kind == attachment.kind }
        raise Refused.new("note #{to} already has an attachment named #{attachment.filename.inspect}")
      end
      publishing(to, ReadOnly::Write::Attach) do |conn|
        case attachment.kind
        in Attachment::Kind::Sqlar
          conn.exec <<-SQL, "notes/#{to}/#{attachment.filename}", to, attachment.sqlar_name
            INSERT INTO sqlar (name, note_id, filename, mime_type, mode, mtime, sz, data, content_hash)
            SELECT ?, ?, filename, mime_type, mode, mtime, sz, data, content_hash FROM sqlar WHERE name = ?
            SQL
        in Attachment::Kind::Chunked
          conn.exec <<-SQL, to, attachment.file_id, attachment.note_id
            INSERT INTO note_files (note_id, file_id, role)
            SELECT ?, file_id, role FROM note_files WHERE file_id = ? AND note_id = ?
            SQL
        in Attachment::Kind::Shortcut
          conn.exec <<-SQL, to, attachment.shortcut_id
            INSERT INTO shortcuts (note_id, filename, external_path, origin)
            SELECT ?, filename, external_path, origin FROM shortcuts WHERE id = ?
            SQL
        end
      end
    end

    def self.check_filename!(name : String) : Nil
      raise Refused.new("an attachment needs a name") if name.strip.empty?
      if name.includes?('/') || name.includes?('\0') || name == ".." || name == "."
        raise Refused.new("#{name.inspect} is not a filename: it holds a / or a NUL, or is . or ..")
      end
    end

    # What `#rename` refuses, raised as `Refused`, written nowhere; a
    # preview asks it too.
    def check_rename!(attachment : Attachment, name : String) : Nil
      Attachments.check_filename!(name)
      raise Refused.new("#{attachment.filename.inspect} is already called that") if name == attachment.filename
      refuse_taken!(attachment.note_id, name)
      refuse_shared!(attachment) if attachment.kind.chunked?
    end

    # What `#move` refuses, raised as `Refused`, written nowhere.
    def check_move!(attachment : Attachment, to : Int64) : Nil
      raise Refused.new("#{attachment.filename.inspect} is already on note #{to}") if to == attachment.note_id
      refuse_taken!(to, attachment.filename)
    end

    # Refuses a name note `note_id` already gives an attachment.
    private def refuse_taken!(note_id : Int64, name : String) : Nil
      return unless list(note_id).any? { |a| a.filename == name }
      raise Refused.new("note #{note_id} already has an attachment named #{name.inspect}")
    end

    # Refuses renaming a large file another note also attaches, whose one
    # stored filename every such note shares.
    private def refuse_shared!(attachment : Attachment) : Nil
      others = @db.query_all("SELECT DISTINCT note_id FROM note_files WHERE file_id = :id AND note_id != :note",
        attachment.file_id, attachment.note_id, as: Int64)
      return if others.empty?
      raise Refused.new("#{attachment.filename.inspect} is the same file as note(s) #{others.join(", ")} " \
                        "attach, and they share its name; renaming one of them is an open question " \
                        "for Paul (plan 430, S1-2), so nothing was renamed")
    end
  end
end
