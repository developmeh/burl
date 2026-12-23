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

    # Raised to end a list between two of its items: whoever runs it stopped
    # it. The list writes nothing, and its step is still to run.
    class ListStopped < Exception
    end

    # Asked between two items of a list, with how many are done: false stops
    # the list (note 2897 unit 4). Nil asks nothing.
    property between : Proc(Int32, Bool)? = nil

    # How many items of the running list are done.
    @items_done = 0

    private def item_done! : Nil
      @items_done += 1
      ask = @between || return
      raise ListStopped.new unless ask.call(@items_done)
    end

    private def check_room! : Nil
      unless @no_room
        room = @room || return
        return if room.call
        @no_room = true
      end
      raise OutOfRoom.new(NO_ROOM)
    end

    # Fails list call `record`, whose write window has taken back what it
    # wrote.
    private def ran_out!(record : Record, depth : Int32) : Nil
      unwind!(record, depth)
      fail(record, NO_ROOM)
    end

    # Goes back to the `depth` frames open before list call `record`. What it
    # had compiled is let go, since that is what filled the memory.
    private def unwind!(record : Record, depth : Int32) : Nil
      @frames.truncate(0, depth)
      @bindings = @frames.last.bindings
      @kinds = @frames.last.kinds
      @patterns = @frames.last.patterns
      record.children = [] of Record
      record.node = nil
    end
  end
end
