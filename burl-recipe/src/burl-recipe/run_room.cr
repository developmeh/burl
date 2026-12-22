module BurlRecipe
  class Run
    # A list has no limit of its own, and what a run holds grows with it. A
    # verb that goes on with the rest of its list twice doubles its work at
    # every item, so 30 of them are more than any computer holds. So a run
    # stops by what the computer has left, and not by a count (Paul,
    # 2026-12-22: "No limit but what causes the crash?").
    #
    # The list call is what stops: it fails as any step does, with these
    # words, and writes nothing. Lines before it keep what they wrote.
    NO_ROOM = "this step needs more memory than the computer has free, so burl stopped it. It wrote nothing."

    # On its way out to the list call that started going through a list,
    # which says it (`#compile_call`, `#execute_list`).
    class OutOfRoom < Exception
    end

    # Whether there is memory to go on, asked at each item of a list: while
    # it is compiled, while a preview reads what it would change, and while
    # it is written. Nil asks nothing.
    property room : Proc(Bool)? = nil

    # Once there was none, every later item stops at once: a run compiles a
    # call again when it comes to it, and would fill the memory twice.
    @no_room = false

    # How many list calls are being run, one inside another.
    @listing = 0

    private def check_room! : Nil
      unless @no_room
        room = @room || return
        return if room.call
        @no_room = true
      end
      raise OutOfRoom.new(NO_ROOM)
    end

    # Fails list call `record`, whose write window has taken back what it
    # wrote, and goes back to the `depth` frames open before it. What it had
    # compiled is let go, since that is what filled the memory.
    private def ran_out!(record : Record, depth : Int32) : Nil
      @frames.truncate(0, depth)
      @bindings = @frames.last.bindings
      @kinds = @frames.last.kinds
      @patterns = @frames.last.patterns
      record.children = [] of Record
      record.node = nil
      fail(record, NO_ROOM)
    end
  end
end
