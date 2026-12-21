module Burl
  class Notes
    # A move the write log kept (WLOG-7), replayed when the notebook opens,
    # takes these rules too (Paul, REVIEW 2781 item 1, "As a waiting move
    # does since REVIEW 2768"), with what it could not move kept here
    # while `WriteLog.replay!` runs (`#replaying_kept_moves`).
    @kept_not_moved : Hash(String, WriteQueue::NotMoved)? = nil

    # Runs `block` with the kept moves it replays reporting what they could
    # not move into `not_moved`, by the note's `stable_id`.
    def replaying_kept_moves(not_moved : Hash(String, WriteQueue::NotMoved), &)
      saved = @kept_not_moved
      @kept_not_moved = not_moved
      begin
        yield
      ensure
        @kept_not_moved = saved
      end
    end

    # A waiting move of the window's queue, inside `#land_queued!`'s window
    # (plan 2623, REVIEW 2768). One the notebook cannot take is not made:
    # the note stays where the notebook has it, and `not_moved` says why,
    # under the note's `stable_id`. A later move of the same note that
    # lands takes it out again, since the note did move.
    private def replay_queued_move!(conn : DB::Connection, entry : WriteLog::Entry,
                                    not_moved : Hash(String, WriteQueue::NotMoved)) : Bool
      placed = WriteLog::Placed.from_json(entry.change)
      if why = queued_move_refused(conn, entry, placed.parent)
        not_moved[entry.note] = why
        return true
      end
      not_moved.delete(entry.note)
      id = queued_id(conn, entry.note).not_nil!
      parent_id = placed.parent.try { |sid| queued_id(conn, sid) }
      taken = conn.query_one?("SELECT 1 FROM notes WHERE parent_id IS ? AND sort_key = ?", parent_id, placed.sort_key, as: Int64)
      move(id, parent_id, taken ? next_sort_key(parent_id) : placed.sort_key)
      true
    end

    # Why the notebook cannot take `entry`, a move of its note under
    # `parent` (nil for the top of the tree), or nil when it can: the note,
    # then the parent, gone, in Deleted, or in the Archive, and last a
    # parent now under the note, which a move would make a cycle.
    #
    # A note in the Archive was archived meanwhile only if it was not
    # there when the move was made: a person may move an archived note out
    # of the Archive, and that move lands (coordinator, 2026-12-20). The
    # entry's `from_parent`, where the note was then, says which.
    private def queued_move_refused(conn : DB::Connection, entry : WriteLog::Entry, parent : String?) : WriteQueue::NotMoved?
      note = entry.note
      id = queued_id(conn, note) || return WriteQueue::NotMoved.new(note, :gone)
      return WriteQueue::NotMoved.new(note, :deleted) if Deleted.deleted?(self, id)
      if ReadOnly.inside_archive?(conn, id) && !queued_from_archive?(conn, entry.from_parent)
        return WriteQueue::NotMoved.new(note, :archived)
      end
      return nil unless parent
      parent_id = queued_id(conn, parent) || return WriteQueue::NotMoved.new(note, :parent_gone, parent)
      return WriteQueue::NotMoved.new(note, :parent_deleted, parent) if Deleted.deleted?(self, parent_id)
      return WriteQueue::NotMoved.new(note, :parent_archived, parent) if ReadOnly.inside_archive?(conn, parent_id)
      return WriteQueue::NotMoved.new(note, :parent_under, parent) if would_cycle?(conn, id, parent_id)
      nil
    end

    # Was the place a move took a note from in the Archive, and not in
    # Deleted? Nil, the top of the tree, never is.
    private def queued_from_archive?(conn : DB::Connection, from_parent : String?) : Bool
      from = from_parent.try { |sid| queued_id(conn, sid) } || return false
      ReadOnly.inside_archive?(conn, from) && !Deleted.deleted?(self, from)
    end

    private def queued_id(conn : DB::Connection, stable_id : String) : Int64?
      conn.query_one?("SELECT id FROM notes WHERE stable_id = ?", stable_id, as: Int64)
    end
  end
end
