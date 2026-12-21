module Burl
  class WriteQueue
    # **A waiting move the notebook does not take is not made, and the
    # landing says why** (plan 2623, REVIEW 2768, Paul's answers to items 1
    # and 2). When the lock frees, the note may have been archived, deleted
    # or deleted for good meanwhile, or so may the note it was moved under,
    # which may also have been put under the note itself.
    # The move is then not made, the note stays where the notebook has it,
    # and `Landed#not_moved` names it, so the window's footer can say why:
    # "Second root note was not moved: Welcome was archived meanwhile".
    #
    # Before this, a move whose new parent was deleted landed at the top of
    # the tree, and one whose new parent was archived was set aside, empty.
    # A move of an archived note out of the Archive was dropped, and one
    # under a note since put under it raised out of the landing.
    # A kept move of the write log (WLOG-7), replayed at open, still does
    # the first; this is the window's queue only.
    #
    # `title` and `parent_title` are the notes' titles in the notebook, or,
    # for a note deleted for good meanwhile, the title it had when the move
    # was made (`#remember_move_titles!`); nil when neither is known, as
    # after a reopen.
    record NotMoved, note : String, why : Why, parent : String? = nil,
      title : String? = nil, parent_title : String? = nil do
      enum Why
        # The note itself, meanwhile.
        Archived
        Deleted
        Gone
        # The note it was moved under, meanwhile.
        ParentArchived
        ParentDeleted
        ParentGone
        # The note it was moved under is now under it.
        ParentUnder
      end
    end

    # The titles of the notes each waiting move names, as the window had
    # them when the move was made, so a note deleted for good before the
    # move lands can still be named. In memory, as `@titles` is.
    @move_titles = {} of String => String

    # The moves the landing under way did not make, by note (`#land!`).
    @not_moved = {} of String => NotMoved

    # From `#append!`, for a move: the moved note's title and its new
    # parent's, read where the window reads them.
    private def remember_move_titles!(note : String, change : String) : Nil
      parent = WriteLog::Placed.from_json(change).parent
      {note, parent}.each do |stable_id|
        stable_id.try { |sid| title_now(sid).try { |title| @move_titles[sid] = title } }
      end
    rescue JSON::ParseException | TypeCastError
      # A move whose change does not read is set aside when it lands.
    end

    # `not_moved` with each note's title: the notebook's, else the one
    # remembered.
    private def titled(not_moved : Enumerable(NotMoved)) : Array(NotMoved)
      not_moved.map do |nm|
        nm.copy_with(title: title_of(nm.note), parent_title: nm.parent.try { |sid| title_of(sid) })
      end
    end

    private def title_of(stable_id : String) : String?
      @session.query_one?("SELECT title FROM notes WHERE stable_id = ?", stable_id, as: String) || @move_titles[stable_id]?
    end

    # A title as the window shows it: a waiting note's, else the notebook's.
    private def title_now(stable_id : String) : String?
      @waiting_notes[stable_id]?.try(&.title) || @renamed[stable_id]?.try(&.[1]) ||
        @session.query_one?("SELECT title FROM notes WHERE stable_id = ?", stable_id, as: String)
    end
  end
end
