module Burl
  class WriteQueue
    # Starts `action`, the one `#land!` answered (plan 2623 slice 5a,
    # ADR-0074 section 4): the mark moves through it first, in a write
    # window of its own, so a crash while it runs never runs it again, and
    # the next landing goes on after it. Raises the lock's refusal as any
    # landing does; the window tries again on its next probe.
    def start_action!(notes : Notes, action : Line) : Nil
      notes.land_queued!([] of WriteLog::Entry, key, action.seq, @titles)
      recount!(WriteQueue.read(@path).lines) if File.exists?(@path)
    end
  end
end
