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
    # `shortcuts.filename`, and a large file in its `note_files` row (v44,
    # #418-b; `files.name_hint` before). A large file is renamed for every
    # note showing the same bytes under the same name (Paul, 2026-11-18,
    # S1-2: "Rename it everywhere"), with the file's own name when it is
    # that name too; a note that attached them under another name keeps
    # it. Each note renamed is checked as this note is: not archived, and
    # not already holding another attachment of that name. A note's
    # attachments are named apart, and a drain matches them by name.
    #
    # `restoring` is for an undo, which puts back a name the file had, and
    # that may be an old one `.check_new_filename!` would refuse.
    def rename(attachment : Attachment, name : String, restoring : Bool = false) : Nil
      check_rename!(attachment, name, restoring)
      sharing = sharers(attachment)
      publishing(attachment.note_id, ReadOnly::Write::Attach) do |conn|
        sharing.each { |id| ReadOnly.check!(conn, id, ReadOnly::Write::Attach) }
        case attachment.kind
        in Attachment::Kind::Sqlar
          conn.exec "UPDATE sqlar SET name = :new_name, filename = :filename WHERE name = :name",
            "notes/#{attachment.note_id}/#{name}", name, attachment.sqlar_name
        in Attachment::Kind::Chunked
          conn.exec "UPDATE note_files SET filename = :name WHERE file_id = :id AND filename = :old",
            name, attachment.file_id, attachment.filename
          conn.exec "UPDATE files SET name_hint = :name WHERE id = :id AND name_hint = :old",
            name, attachment.file_id, attachment.filename
        in Attachment::Kind::Shortcut
          conn.exec "UPDATE shortcuts SET filename = :name WHERE id = :id", name, attachment.shortcut_id
        end
        merkle = Merkle.new(conn)
        sharing.each { |id| merkle.touch!(id) }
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
            INSERT INTO note_files (note_id, file_id, role, filename)
            SELECT ?, file_id, role, filename FROM note_files WHERE file_id = ? AND note_id = ?
            SQL
        in Attachment::Kind::Shortcut
          conn.exec <<-SQL, to, attachment.shortcut_id
            INSERT INTO shortcuts (note_id, filename, external_path, origin)
            SELECT ?, filename, external_path, origin FROM shortcuts WHERE id = ?
            SQL
        end
      end
    end

    # Refuses a name no attachment may have, on every path that names or
    # carries one: each add, a rename, a drain and an upload (plan 430
    # backlog (f)).
    #
    # A tier-1 file's sqlar name is `notes/<id>/<filename>`, and
    # `sqlite3 file.burl -A x` writes each row to its name as a path: a
    # `/`, a NUL, `.` or `..` would put the file outside `notes/`, or
    # nowhere, and an empty name would make `notes/<id>/` a directory
    # entry (burl-support, 2026-11-18).
    def self.check_filename!(name : String) : Nil
      raise Refused.new("an attachment needs a name") if name.strip.empty?
      if name.includes?('/') || name.includes?('\0') || name == ".." || name == "."
        raise Refused.new("#{name.inspect} is not a filename: it holds a / or a NUL, or is . or ..")
      end
    end

    # `.check_filename!`, and no control character: the rule for a name
    # somebody gives a file now, by an add or a rename. Not for a name that
    # arrives in a copy or is stored already. That name is part of what a
    # sync compares, so it is kept as it is, and refusing it would refuse
    # the whole sync.
    def self.check_new_filename!(name : String) : Nil
      check_filename!(name)
      # A joiner that changes the writing is part of the name; a stray one
      # is refused like any other character that cannot be seen.
      return if Joiners.tidy(name) == name && name.each_char.none? { |c| c.control? && !Joiners.joiner?(c) }
      raise Refused.new("#{name.inspect} holds a control character, such as a tab or a line break, " \
                        "which an attachment's name cannot have")
    end

    # What `#rename` refuses, raised as `Refused`, written nowhere; a
    # preview asks it too.
    def check_rename!(attachment : Attachment, name : String, restoring : Bool = false) : Nil
      restoring ? Attachments.check_filename!(name) : Attachments.check_new_filename!(name)
      raise Refused.new("#{attachment.filename.inspect} is already called that") if name == attachment.filename
      refuse_taken!(attachment.note_id, name)
      archived = [] of String
      sharers(attachment).each do |id|
        refuse_taken!(id, name)
        @db.query_one?("SELECT title FROM notes WHERE id = :id AND (archived = 1 OR deleted = 1)", id, as: String)
          .try { |title| archived << "#{title.inspect} (note #{id})" }
      end
      refuse_archived_sharers!(attachment, archived) unless archived.empty?
    end

    # Plan 430 S1-2b (Paul, (d)): a shared large file has one name, so a
    # rename renames it in every note that attaches it, and an archived
    # one is read-only. The refusal names each note that blocks it, by
    # title, and says why and what unblocks it -- a note made from a
    # template and since archived is the case that meets it first.
    private def refuse_archived_sharers!(attachment : Attachment, archived : Array(String)) : NoReturn
      blockers = archived.size == 1 ? "#{archived[0]} is" : "#{archived[0..-2].join(", ")} and #{archived[-1]} are"
      raise Refused.new("#{attachment.filename.inspect} is one file shared by every note that attaches it, " \
                        "so renaming it renames it in all of them, and #{blockers} archived, so read-only. " \
                        "Move #{archived.size == 1 ? "it" : "them"} out of the Archive to rename this file; " \
                        "nothing was renamed")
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

    # The other notes that hold `attachment` under its name: for a large
    # file, every note showing the same bytes under the same name, which a
    # rename renames together (S1-2; per note since v44, #418-b, so a note
    # that attached them under another name is not one); none for the
    # other two tiers, whose rows are each one note's.
    def sharers(attachment : Attachment) : Array(Int64)
      return [] of Int64 unless attachment.kind.chunked?
      @db.query_all("SELECT DISTINCT note_id FROM note_files WHERE file_id = :id AND filename = :name " \
                    "AND note_id != :note ORDER BY note_id",
        attachment.file_id, attachment.filename, attachment.note_id, as: Int64)
    end
  end
end
