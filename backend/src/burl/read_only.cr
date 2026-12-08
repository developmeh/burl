module Burl
  # What an archived note may still be written with, and the refusal
  # for everything else (plan 285's read-only slice).
  #
  # **One named allow-list, asked by every writer, rather than a check
  # per UI path.** Measured on master `d7c7423f` before this existed: all
  # nine UI writes tried on an archived note wrote to it, silently, while
  # the read-only chip stayed up -- because "read-only" was a question
  # the tree and the editor asked and nothing underneath them did. A
  # writer added next year is covered the day it is written only if the
  # refusal is in the layer every writer reaches, so it is here and
  # `Notes`, `Guidance` and `Attachments` ask it inside their write
  # windows.
  #
  # A file another program holds is the other kind of read-only and is
  # NOT this module's: `WriteTransaction.open` refuses every write to it
  # (`HeldElsewhereRefused`), allow-listed or not.
  module ReadOnly
    # Every kind of write a person can make to one note, named so the
    # allow-list below is a decision about each of them rather than a
    # default. A body edit, a task tick and a table cell are all `Body`
    # here -- they reach the same rows -- and the UI names them apart in
    # its footer.
    enum Write
      Body
      Guidance
      Attach
      Rename
      # An archived note moved somewhere else inside the Archive.
      MoveWithin
      # An archived note moved out of the Archive, which is how one comes
      # back.
      MoveOut
      Delete
      Icon
      Format
      View
      RemoveAttachment
    end

    # Paul, in burl, 2026-10-06 (plan note 285, "the archived-note
    # allow-list"): *"Allowed: delete, change icon, change format or
    # view, remove an attachment. Moving a note out of the Archive is
    # always allowed."* Everything else in `Write` is refused.
    ALLOWED_ON_ARCHIVED = Set{Write::Delete, Write::Icon, Write::Format, Write::View,
                              Write::RemoveAttachment, Write::MoveOut}

    def self.allowed_on_archived?(write : Write) : Bool
      ALLOWED_ON_ARCHIVED.includes?(write)
    end

    # Every write path that reaches an archived note WITHOUT asking this
    # module, named so the exceptions can be enumerated rather than found
    # (coordinator's ruling, 2026-10-06). Each is a replay or a decision
    # about a note, never a person editing one, and each has an example
    # in `read_only_spec.cr` showing it still lands.
    enum Bypass
      # `Notes#restore`: an undo of a delete puts the row back exactly as
      # it was, archived and inside the Archive (#558). Only an archived
      # row: a live one is asked `check_enter!`, as a move is.
      Restore
      # `Notes#set_archived`, `Notes#archive_into!` and `Archive.archive!`:
      # the flag itself, in both directions, and the one move that takes
      # a live note into the Archive, by flagging it in the same window.
      # Un-archiving is how a note comes back.
      Transition
      # `Conflicts.apply_scalars!`'s `Notes` handle and `Guidance#set_line`:
      # a resolution applies a decision about a note that may already be
      # archived, and refusing it would strand the row in the queue.
      ConflictResolver
      # `Import`: a drain writes rows directly and never through a guarded
      # writer, because a peer's change to a note it archived is still
      # that peer's change.
      Drain
      # `Checkout.revert!`: a revert rewrites `notes` and `blocks` raw, out
      # of the object store, to match a named root -- an archived note
      # included, and un-archived if it was live at that root. It is a
      # replay of a tree that existed, under a `'history'` root that makes
      # it revertible in turn, never a person editing a note.
      Checkout
      # `Notes#replay_kept!`: a change an older burl kept in the write log
      # while this note was live, applied to it after it went to Deleted
      # or the Archive (ADR-0070 section 4, plan 2320 WLOG-7). A save or
      # rename to a note in Deleted lands there; a save to an archived
      # note adds the lines it added, and its changed lines wait as
      # "sent" conflicts rather than going in (coordinator, 2026-12-08).
      Replay
    end

    # How a live note would have arrived inside the Archive, for the
    # refusal's words. All three are refused the same way (Paul, plan
    # 280, 2026-10-31, on moving and restoring: "Refuse it").
    enum Entry
      Create
      Move
      Restore
    end

    # A write refused because its note is archived, or because a live
    # note would land inside the Archive.
    #
    # An `SQLite3::Exception` with a synthetic code, on
    # `HeldElsewhereRefused`'s pattern, so `mcp/protocol.cr` reports the
    # message verbatim and a caller already rescuing a refused write
    # rescues this one. -3: distinct from that class's -2,
    # `NewerFileRefused`'s -1 and `UnknownSchemaRefused`'s 0.
    class Refused < SQLite3::Exception
      getter note_id : Int64
      getter title : String
      # Nil for a live note arriving inside the Archive, which is not a
      # write to an archived note but to the section. `note_id` and
      # `title` then name the parent it would have landed under.
      getter write : Write?
      # How it would have arrived, when `write` is nil.
      getter entry : Entry

      def initialize(@note_id : Int64, @title : String, @write : Write?, @entry : Entry = Entry::Create,
                     deleted : Bool = false)
        @message =
          if write = @write
            %(note #{@note_id} ("#{@title}") is #{deleted ? "in Deleted" : "archived"} and read-only: #{write.to_s.underscore.tr("_", " ")} rejected. Nothing was changed.)
          elsif @entry.create?
            %(no new note can be made inside the Archive ("#{@title}", note #{@note_id}); archive a note to put it there. Nothing was changed.)
          else
            %(no live note can be #{@entry.move? ? "moved" : "restored"} inside the Archive ("#{@title}", note #{@note_id}); archive a note to put it there. Nothing was changed.)
          end
        @code = -3
      end
    end

    # Refuses `write` to `note_id` when the note is archived and the
    # allow-list does not name it. Run on `conn`, inside the caller's
    # write window, so the answer is the one the write lands on.
    #
    # A move out is the one allowed write asked of the row too: it is how
    # an archived note comes back, and **not** how a note in Deleted does,
    # since Restore is its way out (DELETEDMOVE, plan 285's backlog). A
    # move out of Deleted left the note flagged deleted where Deleted is
    # not. Restore and an undo of a delete clear the flag before they move
    # the note, so they still pass.
    def self.check!(conn : DB::Connection | DB::Database, note_id : Int64, write : Write) : Nil
      check_from_home!(conn, note_id) if write.guidance?
      return if allowed_on_archived?(write) && !write.move_out?
      # A note in Deleted is read-only as an archived one is (ADR-0066).
      row = conn.query_one?("SELECT archived, deleted, title, stable_id FROM notes WHERE id = :id", note_id,
        as: {Bool, Bool, String, String})
      return unless row && (row[0] || row[1])
      # The Deleted section carries the flag too (ADR-0066), and its own
      # place in the tree is the person's to move, as it always was.
      return if write.move_out? && (!row[1] || row[3] == Deleted::SECTION_STABLE_ID)
      raise Refused.new(note_id, row[2], write, deleted: row[1])
    end

    # A guidance edit refused because the guidance came from home with a
    # fork (plan 412). The fork's top note carries home's whole cascade,
    # flattened, so an agent in the fork follows home's rules. Paul ruled
    # it read-only on 2026-10-11: it does not drain back, and an edit in
    # the fork would govern agents there with rules home never wrote.
    # -7, the next synthetic code after `WriteTransaction`'s -6.
    class FromHomeRefused < SQLite3::Exception
      getter note_id : Int64
      getter title : String

      def initialize(@note_id : Int64, @title : String)
        @message = %(note #{@note_id} ("#{@title}") carries guidance from home, read-only in this fork: guidance rejected. Nothing was changed.)
        @code = -7
      end
    end

    # The note the `guidance_from_home` pin names, refused. A raw row
    # rather than `FileSettings#get`, for `Guidance#guidance_enabled?`'s
    # reason: one query on `conn`, inside the caller's window.
    def self.check_from_home!(conn : DB::Connection | DB::Database, note_id : Int64) : Nil
      title = from_home_title(conn, note_id)
      raise FromHomeRefused.new(note_id, title) if title
    end

    # Whether `note_id`'s guidance is the fork's guidance from home, for
    # the window to mark it and to refuse the editor before anything is
    # typed (plan 412, F1b). The same question `check_from_home!` asks.
    def self.from_home?(conn : DB::Connection | DB::Database, note_id : Int64) : Bool
      !from_home_title(conn, note_id).nil?
    end

    private def self.from_home_title(conn : DB::Connection | DB::Database, note_id : Int64) : String?
      from_home = FileSettings.value_on(conn, "guidance_from_home") || return nil
      conn.query_one?("SELECT title FROM notes WHERE id = ? AND stable_id = ?", note_id, from_home, as: String)
    end

    # Refuses a new note under `parent_id` when the parent is the Archive
    # section, is archived, or sits anywhere inside either (Paul, in
    # burl, 2026-10-06: *"refuse every new note inside the Archive"* --
    # at its top level, beside an archived note, or under one). The
    # Archive command is the way in. A root note (`nil`) is never inside.
    def self.check_create!(conn : DB::Connection | DB::Database, parent_id : Int64?) : Nil
      check_enter!(conn, parent_id, Entry::Create)
    end

    # Refuses a live note arriving under `parent_id` by `entry` when the
    # parent is inside the Archive: a create, or a move or restore of a
    # note that is not archived (Paul, plan 280, 2026-10-31: "Refuse
    # it"). The caller asks only for a live note. An archived note's move
    # is `check!`'s `MoveWithin`, and restoring one is a replay. A live
    # note enters only by being archived, through `Notes#archive_into!`.
    def self.check_enter!(conn : DB::Connection | DB::Database, parent_id : Int64?, entry : Entry) : Nil
      return unless parent_id
      return unless inside_archive?(conn, parent_id)
      title = conn.query_one?("SELECT title FROM notes WHERE id = :id", parent_id, as: String) || ""
      raise Refused.new(parent_id, title, nil, entry)
    end

    # Is `id` the Archive section, archived, or under either? Walks the
    # ancestors rather than trusting one of the two marks, because
    # `archived = 1` does not imply "inside the section" and the section
    # itself is not archived (`Archive.archive!`'s header).
    #
    # The Deleted section counts as inside too (`Burl::Deleted`): its notes
    # are flagged, a live note may not be moved or created under it, and a
    # drain settling the flag by place (`Archive.misplaced`) keeps them
    # flagged rather than making them editable.
    def self.inside_archive?(conn : DB::Connection | DB::Database, id : Int64) : Bool
      conn.query_one(<<-SQL, id, Archive::SECTION_STABLE_ID, Deleted::SECTION_STABLE_ID, as: Int64) > 0
        WITH RECURSIVE up(id, parent_id, archived, deleted, stable_id) AS (
          SELECT id, parent_id, archived, deleted, stable_id FROM notes WHERE id = ?
          UNION ALL
          SELECT n.id, n.parent_id, n.archived, n.deleted, n.stable_id FROM notes n JOIN up ON n.id = up.parent_id
        )
        SELECT count(*) FROM up WHERE archived = 1 OR deleted = 1 OR stable_id = ? OR stable_id = ?
        SQL
    end
  end
end
