require "./run"

module Burl
  module Recipe
    # A run worked out a slice at a time: a list off the window (note 2897
    # unit 4), or a run's one write across frames (note 3044). It runs on a
    # fiber of its own, on the caller's thread: `#turn` hands it the thread
    # and takes it back between two items, so nothing here ever runs at the
    # same time as the window, which reads the run's records to draw them.
    class Working
      # How many items are done.
      getter done : Int32 = 0
      # What the list made, once it has ended without raising.
      getter held : Verbs::Held? = nil
      # What it raised instead.
      getter error : Exception? = nil
      getter? finished : Bool = false
      @stopped = false
      @deadline : Time::Instant = Time.instant
      # A turn with no time to it writes one item: planning the list does not
      # hand the thread back on such a turn, or it would take the place of one.
      @one_item = false

      # `reader`, `recipe` and `body` are `Run#hold_step!`'s.
      def self.new(run : Run, reader : Notes, recipe : Int64, body : String)
        new(run) { run.hold_step!(reader, recipe, body) }
      end

      def initialize(@run : Run, &@block : Working -> Verbs::Held?)
        @go = Channel(Time::Instant).new
        @back = Channel(Nil).new
        spawn(name: "burl-recipe-run") { run_work }
      end

      # Lets the list run until `budget` is spent and an item ends. True once
      # the list has ended.
      def turn(budget : Time::Span) : Bool
        return true if @finished
        @one_item = budget.zero?
        @go.send(Time.instant + budget)
        @back.receive
        @finished
      end

      # Ends the list at the end of the item it is on; it writes nothing.
      def stop! : Nil
        @stopped = true
        turn(Time::Span.zero)
      end

      # Hands the thread back between two steps once the turn is spent, and
      # raises once stopped, so the write the steps share is taken back.
      def pause! : Nil
        if !@stopped && Time.instant >= @deadline
          @back.send(nil)
          @deadline = @go.receive
        end
        raise BurlRecipe::Run::ListStopped.new if @stopped
      end

      private def run_work : Nil
        @deadline = @go.receive
        # Stopped before its first turn: nothing was begun.
        return if @stopped
        @run.between = ->(done : Int32) do
          @done = done
          if !@stopped && Time.instant >= @deadline
            @back.send(nil)
            @deadline = @go.receive
          end
          !@stopped
        end
        # The list is planned in here too, an item at a time.
        @run.each_item = -> do
          if !@stopped && !@one_item && Time.instant >= @deadline
            @back.send(nil)
            @deadline = @go.receive
          end
          raise BurlRecipe::Run::ListStopped.new if @stopped
        end
        @held = @block.call(self)
      rescue ex
        @error = ex
      ensure
        @run.between = nil
        @run.each_item = nil
        @finished = true
        @back.send(nil)
      end
    end
  end
end
