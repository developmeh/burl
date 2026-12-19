module Burl
  # The root `Deleted` section (plan 285 DELETEGUARD; Paul's answers on
  # REVIEW 2060): a deleted note goes here whole, children, attachments,
  # guidance and history with it, and stays until the section is emptied.
  #
  # It is the Archive section's model (`Burl::Archive`): a root note found
  # by a well-known `stable_id`, so two files' sections drain as one. The
  # notes in it, and the section itself, carry `notes.deleted` (ADR-0066),
  # a field of their own inside the hash, so a drain carries it as a
  # state. Search, the bell, Updates, the phone views and `ReadOnly` read
  # it beside `archived`. A note archived before it was deleted keeps
  # `archived`, and comes back archived.
  module Deleted
    # Not a value `Notes.new_stable_id` can produce (a UUIDv7 never starts
    # with 24 zero digits), on `Archive::SECTION_STABLE_ID`'s pattern;
    # `0de1e7ed` is "deleted" spelled in hex.
    SECTION_STABLE_ID = "0000000000000000000000000de1e7ed"
    SECTION_TITLE     = "Deleted"

    class Error < Exception
    end

    # What `.trash!` changed, and all `.untrash!` needs to undo it: where
    # the note was, and the notes the trash marked deleted.
    record Trashed, id : Int64, parent_id : Int64?, sort_key : String, flagged : Array(Int64)

    def self.section?(note : Note) : Bool
      note.stable_id == SECTION_STABLE_ID
    end

    # Whether `id` is in Deleted, at any depth: its `deleted` field
    # (ADR-0066). The section carries the field too, and is not deleted.
    def self.deleted?(notes : Notes, id : Int64) : Bool
      note = notes.find(id)
      return false unless note
      note.deleted? && !section?(note)
    end

    # Moves `id` and its subtree into Deleted and flags them, after naming
    # a history point for the tree as it was, as `Notes#delete` does
    # (ADR-0026). The reason is the same `delete <stable_id>` so a restore
    # finds the note's old place the same way for either. Nothing is
    # squashed: the note keeps its history until it is deleted for good.
    #
    # A note that is already in Deleted is refused: deleting it again is
    # for good, and that is `.purge!`, which the caller asks for by name.
    #
    # No `WriteTransaction.waiting`, unlike `Archive.archive!`: burl-ui's
    # Delete refuses at once on a busy notebook, as it did when it deleted
    # outright (`busy_writes_spec.cr`). The history point is its own
    # window before the move, so a move refused after it leaves a named
    # point and nothing else, as `Notes#delete` does.
    def self.trash!(notes : Notes, id : Int64) : Trashed
      Trace.tracer.span("burl.notes.trash", parent: Trace.parent) do |span|
        note = notes.find(id) || raise Error.new("no note #{id} to delete")
        span.attributes["burl.note.stable_id"] = note.stable_id
        span.attributes["burl.note.old_parent_id"] = note.parent_id.to_s
        raise Error.new("the Deleted section cannot be deleted into itself") if section?(note)
        raise Error.new(%("#{note.title}" is already in Deleted)) if deleted?(notes, id)
        flagged = [] of Int64
        begin
          section = notes.deleted_section!
          notes.merkle.retain!("delete #{note.stable_id}")
          notes.atomically do
            notes.delete_into!(id, section.id, notes.next_sort_key(section.id))
            flagged = notes.mark_deleted!(id)
            # ADR-0067: where it was, and its deleted twin, with the delete.
            notes.log!(id, "delete", note.parent_id, note.sort_key)
          end
        rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
          # A newer file: kept in the write log, with the place it left
          # (WLOG-7). Around the window, which is refused before anything
          # inside it runs.
          raise ex if ex.is_a?(KeptInLog)
          WriteLog.keep!(notes.session, "delete", id, nil, "{}", ex, note.parent_id, note.sort_key)
        end
        Trashed.new(id, note.parent_id, note.sort_key, flagged)
      end
    end

    # Undoes `.trash!`: `deleted` off the notes the trash marked, then the
    # note back where it was. An archived note goes back into the Archive
    # as it left, still archived.
    def self.untrash!(notes : Notes, trashed : Trashed) : Nil
      notes.atomically do
        notes.clear_deleted!(trashed.flagged)
        note = notes.find(trashed.id) || raise Error.new("no note #{trashed.id} to restore")
        place!(notes, trashed.id, note.archived?, trashed.parent_id, trashed.sort_key)
        notes.log!(trashed.id, "restore")
      end
    rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
      # A newer file: kept as a `restore` to the place it left (WLOG-7).
      raise ex if ex.is_a?(KeptInLog)
      keep_restore!(notes, trashed.id, trashed.parent_id, trashed.sort_key, ex)
    end

    # Keeps a refused restore of note `id` to `parent_id` and `sort_key`
    # in the write log, and raises `KeptInLog` (WLOG-7).
    private def self.keep_restore!(notes : Notes, id : Int64, parent_id : Int64?, sort_key : String,
                                   refused : Exception) : NoReturn
      parent = parent_id.try { |pid| notes.session.query_one?("SELECT stable_id FROM notes WHERE id = ?", pid, as: String) }
      WriteLog.keep!(notes.session, "restore", id, nil, WriteLog::Placed.new(parent, sort_key).to_json, refused)
    end

    # Where `.restore!` put a note: its parent, or nil for the top of the
    # tree.
    record Restored, id : Int64, parent_id : Int64?, parent_title : String?

    # Restore, from a later session than the delete: a note at the top of
    # Deleted goes back to the parent it had, read from the note log's
    # `delete` row (ADR-0067), or from the `delete <stable_id>` history
    # point `.trash!` named. When neither has it, or the old parent is
    # gone or itself deleted, the note goes
    # to the top of the tree. `deleted` comes off it and its subtree, and
    # `archived` is as it was before the delete (ADR-0066).
    def self.restore!(notes : Notes, id : Int64) : Restored
      note = notes.find(id) || raise Error.new("no note #{id} to restore")
      section_id = notes.resolve_stable_id(SECTION_STABLE_ID)
      raise Error.new(%("#{note.title}" is not at the top of Deleted)) unless section_id && note.parent_id == section_id
      parent_id, sort_key = restore_place(notes, note.stable_id)
      into_archive = parent_id ? in_archive?(notes, parent_id) : false
      begin
        notes.atomically do
          notes.clear_deleted!([id] + notes.subtree(id, Int32::MAX).map(&.id))
          place!(notes, id, into_archive, parent_id, sort_key)
          notes.log!(id, "restore")
        end
      rescue ex : NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | WriteRefused | QueueAhead
        # A newer file: kept as a `restore` to the place it would have
        # gone (WLOG-7). Around the window, as `.trash!`'s is.
        raise ex if ex.is_a?(KeptInLog)
        keep_restore!(notes, id, parent_id, sort_key, ex)
      end
      Restored.new(id, parent_id, parent_id.try { |p| notes.find(p).try(&.title) })
    end

    # Whether `id` is the Archive section, archived, or under the section:
    # `ReadOnly.inside_archive?`'s question, through `Notes`.
    private def self.in_archive?(notes : Notes, id : Int64) : Bool
      note = notes.find(id)
      return false unless note
      note.archived? || Archive.section?(note) || notes.ancestors(id).any? { |a| Archive.section?(a) }
    end

    # The parent and sort key a restore puts the note at. The old place
    # when the log's newest `delete` row names it (ADR-0067), or, for a
    # delete from before the log, when the history point still does, and
    # its parent is live; otherwise the end of the top level.
    private def self.restore_place(notes : Notes, stable_id : String) : {Int64?, String}
      if old = notes.deleted_from(stable_id) || old_place(notes, stable_id)
        parent_sid, sort_key = old
        return {nil, sort_key} unless parent_sid
        parent_id = notes.resolve_stable_id(parent_sid)
        return {parent_id, sort_key} if parent_id && !deleted?(notes, parent_id)
      end
      {nil, notes.next_sort_key(nil)}
    end

    # The note's parent stable_id and sort key in the newest `delete
    # <stable_id>` history point, found by walking that point's tree, or
    # nil when no such point is kept.
    def self.old_place(notes : Notes, stable_id : String) : {String?, String}?
      root = notes.merkle.roots("history").find { |r| r.reason == "delete #{stable_id}" }
      return nil unless root
      stack = notes.merkle.root_children(root.hash).dup
      while hash = stack.pop?
        object = notes.merkle.note_object?(hash) || next
        return {object.parent_stable_id, object.sort_key} if object.stable_id == stable_id
        stack.concat(object.children)
      end
      nil
    end

    # Moves `id` to `parent_id`. A note going into the Archive enters by
    # `Notes#archive_into!`, the only way in, and is archived on arrival;
    # its flag is cleared first because `ReadOnly` refuses an archived
    # note's move within the Archive.
    private def self.place!(notes : Notes, id : Int64, into_archive : Bool, parent_id : Int64?, sort_key : String) : Nil
      if into_archive && parent_id
        notes.set_archived(id, false)
        notes.archive_into!(id, parent_id, sort_key)
      else
        notes.move(id, parent_id, sort_key, log: false)
      end
    end

    # Deletes a note in Deleted for good, its subtree with it, through
    # `Notes#delete`. Refused for a note outside Deleted, so no caller
    # reaches a permanent delete without the note having been trashed.
    #
    # Its log rows lose their versions and gain a `purge` row, after the
    # delete commits (ADR-0067), so the log keeps none of its bytes.
    def self.purge!(notes : Notes, id : Int64) : Nil
      raise Error.new("note #{id} is not in Deleted") unless deleted?(notes, id)
      gone = stable_ids_of(notes, id)
      notes.delete(id)
      notes.log_purged!(gone)
    end

    # `id`'s `stable_id` and its whole subtree's, read before a delete.
    private def self.stable_ids_of(notes : Notes, id : Int64) : Array(String)
      ([notes.find(id)] + notes.subtree(id, Int32::MAX)).compact_map(&.try(&.stable_id))
    end

    # Deletes everything in Deleted for good and returns how many notes
    # went, subtrees counted. The section stays.
    def self.empty!(notes : Notes) : Int32
      section_id = notes.resolve_stable_id(SECTION_STABLE_ID)
      return 0 unless section_id
      gone = 0
      notes.children(section_id).each do |top|
        removed = stable_ids_of(notes, top.id)
        gone += removed.size
        notes.delete(top.id)
        notes.log_purged!(removed)
      end
      gone
    end

    # How many notes the section holds, at every depth: the number the
    # Deleted row shows (REVIEW 2078 Q2), and what `.empty!` would remove.
    def self.count(notes : Notes) : Int32
      section_id = notes.resolve_stable_id(SECTION_STABLE_ID)
      return 0 unless section_id
      notes.subtree(section_id, Int32::MAX).size
    end
  end
end
