module Burl
  class WriteQueue
    # What `.change_key` gives an action, which is no edit of the notebook's.
    ACTION_KEY = "action "

    # How many of `#changes_waiting` the notebook will take: an action is
    # run or named, never added.
    def edits_waiting : Int32
      @changes.count { |key| !key.starts_with?(ACTION_KEY) }
    end

    # Starts `action`, the one `#land!` answered (plan 2623 slice 5a,
    # ADR-0074 section 4): the mark moves through it first, in a write
    # window of its own, so a crash while it runs never runs it again, and
    # the next landing goes on after it. Raises the lock's refusal as any
    # landing does; the window tries again on its next probe.
    def start_action!(notes : Notes, action : Line) : Nil
      # The mark is the queue's own write, so it does not wait behind it.
      @landing = true
      begin
        notes.land_queued!([] of WriteLog::Entry, key, action.seq, @titles)
      ensure
        @landing = false
      end
      recount!(WriteQueue.read(@path).lines) if File.exists?(@path)
    end
  end
end
