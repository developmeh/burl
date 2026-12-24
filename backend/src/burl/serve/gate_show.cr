module Burl
  module Serve
    # A notebook's code shows only when somebody at home asks to see it
    # (plan 2583, PF1; Paul, REVIEW 2558 items 1a and 1b, and REVIEW
    # 2939). The router, burl-ui's Serve and `burl-backend serve` make
    # their gate `on_demand`, and its code is admitted only between
    # `#show!` and the end of `SHOW_FOR`, or `#hide!`. Showing again starts
    # the span over. Reading whether it shows never starts it, because the
    # router window asks every 2 seconds.
    #
    # A gate that is not on demand admits its code for as long as it runs.
    # Add a person makes one, which lasts as long as its dialog.
    class Gate
      # How long a code works once shown (Paul, REVIEW 2558 item 1b: "5
      # minutes"). A hand-set number, so each showing's end is reported
      # (`#on_show_ended`) with how long it ran and what it admitted.
      SHOW_FOR = 5.minutes

      # How a showing ended, how long it ran, and how many requests its
      # code admitted. `ended_by` is "hidden", "expired", "shown_again" or "stopped".
      record ShowEnded, ended_by : String, shown_seconds : Int32, admitted : Int32

      getter? on_demand : Bool
      getter show_for : Time::Span
      # The clock sessions and showings read; a router's sign-ins read it too.
      getter clock : Proc(Time)

      # Told when a showing ends, and when a code arrives while none shows
      # (with the seconds since the last showing ended, nil if none has).
      # Called outside the gate's lock.
      property on_show_ended : Proc(ShowEnded, Nil)? = nil
      property on_not_showing : Proc(Int32?, Nil)? = nil

      # How many showings there have been, so each has its own number
      # (`#showing_now`).
      getter showings : Int32 = 0

      # Starts the code showing for `show_for`, from now. While one shows,
      # it is the same showing with a new end, so a pairing under way goes on,
      # and it is home's. Home showing one also frees the phones' count.
      def show! : Nil
        now = @clock.call
        ended = @mutex.synchronize do
          on = !lapse_due?(now) && !@showing_since.nil?
          previous = lapse(now) || end_showing(now, "shown_again")
          start_showing(now)
          @showings -= 1 if on
          @phone_starts.clear
          previous
        end
        report(ended)
      end

      def hide! : Nil
        now = @clock.call
        report(@mutex.synchronize { lapse(now) || end_showing(now, "hidden") })
      end

      # Whether a code is admitted now. Always true for a gate that is not
      # on demand.
      def showing? : Bool
        return true unless @on_demand
        !showing_seconds_left.nil?
      end

      # Which showing the code is in now: a number each new showing changes
      # and `#show!` keeps while one shows, or nil when none shows. A pair
      # token is good only in the showing it was made in (`PairAsks`). A gate
      # that is not on demand is always in its one showing, 0.
      def showing_now : Int32?
        return 0 unless @on_demand
        now = @clock.call
        number, ended = @mutex.synchronize do
          expired = lapse(now)
          {@showing_since ? @showings : nil, expired}
        end
        report(ended)
        number
      end

      # The whole seconds the code goes on showing, or nil when none shows.
      # nil for a gate that is not on demand, which never stops showing.
      def showing_seconds_left : Int32?
        return nil unless @on_demand
        now = @clock.call
        left, ended = @mutex.synchronize do
          expired = lapse(now)
          {@showing_until.try { |ends| (ends - now).total_seconds.ceil.to_i }, expired}
        end
        report(ended)
        left
      end

      private def not_showing! : Verdict
        since = @mutex.synchronize { @last_ended.try { |ended| (@clock.call - ended).total_seconds.to_i } }
        @on_not_showing.try(&.call(since))
        Verdict::NotShowing
      end

      # Called under the lock. A new showing, started by home until a caller
      # says otherwise.
      private def start_showing(now : Time) : Nil
        @showings += 1
        @showing_since = now
        @showing_until = now + @show_for
        @showing_admitted = 0
        @starter = nil
      end

      private def lapse_due?(now : Time) : Bool
        @showing_until.try { |ends| now >= ends } || false
      end

      # Ends a showing whose span has run out, as of when it ran out.
      # Called under the lock.
      private def lapse(now : Time) : ShowEnded?
        ends = @showing_until || return nil
        return nil if now < ends
        end_showing(ends, "expired")
      end

      # Called under the lock. Nil when nothing was showing.
      private def end_showing(at : Time, by : String) : ShowEnded?
        since = @showing_since || return nil
        ended = ShowEnded.new(by, (at - since).total_seconds.to_i, @showing_admitted)
        @showing_since = nil
        @showing_until = nil
        @starter = nil
        @ended_why = by == "stopped" ? "hidden" : by unless by == "shown_again"
        @last_ended = at
        ended
      end

      private def report(ended : ShowEnded?) : Nil
        ended.try { |event| @on_show_ended.try(&.call(event)) }
      end
    end
  end
end
