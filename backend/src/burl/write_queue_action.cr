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

    @acting : Fiber? = nil

    # Is a started action reading and writing the notebook on this fiber?
    def acting? : Bool
      @acting.same?(Fiber.current)
    end

    # `block` is a started action's own work (plan 2623 slice 5b): the
    # entries still waiting were made after its click, so its writes go
    # ahead of them, and the notes it reads are as the notebook holds them,
    # without the waiting renames and moves. A write the lock refuses is
    # refused, never made an entry. `on: false` lifts it for a part that
    # shows the window's own view again. The records of the due lines a
    # landing added are written so too, before the action they stopped at.
    def acting(on : Bool = true, &)
      outer, @acting = @acting, on ? Fiber.current : nil
      begin
        yield
      ensure
        @acting = outer
      end
    end
  end
end
