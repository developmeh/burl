module Burl
  module UI
    # When the pass that reads a recipe's names may start, and when one
    # that has started must stop (plan 430, slice NAMES). It holds no
    # window and no thread. `K` is what the values depend on: the open
    # note, its text and the notebook's change count.
    #
    # Background jobs share one thread, so a pass still reading would hold
    # up a preview, an export or a sync. It starts only when none is
    # queued, and gives way when one is.
    class NamePassClock(K)
      # How long the text is left alone before a pass, in seconds.
      PAUSE = 0.6

      @key : K? = nil
      @rested = 0.0
      @started : K? = nil
      @landed : K? = nil

      # Read by the pass on its own thread, written by the window's.
      @give_way = Atomic(Int32).new(0)

      # One frame of `seconds`. `quiet` is whether no other background work
      # is queued or running, and `running` whether a run or a step
      # through is going. Answers whether to start a pass for `key` now.
      def tick(key : K, seconds : Float64, *, quiet : Bool, running : Bool) : Bool
        if key == @key
          @rested += seconds
        else
          @key = key
          @rested = 0.0
        end
        if started = @started
          @give_way.set(1) if started != key || !quiet || running
          return false
        end
        return false if key == @landed || !quiet || running || @rested < PAUSE
        @started = key
        @give_way.set(0)
        true
      end

      # Whether the pass that started must stop before its next step.
      def give_way? : Bool
        @give_way.get == 1
      end

      # The open note holds no recipe, so a pass that started is not wanted.
      def leave : Nil
        @key = nil
        @give_way.set(1) if @started
      end

      # The pass for `key` finished.
      def landed(key : K) : Nil
        @started = nil
        @landed = key
      end

      # The pass stopped before its end, so its text is still to be read.
      def gave_way : Nil
        @started = nil
      end

      # Whether the last values read are those of `key`.
      def fresh?(key : K) : Bool
        key == @landed
      end
    end
  end
end
