require "mutex"
require "../totp"

module Burl
  module Serve
    # The code on the host's screen, and the reason guessing it does not
    # work (ADR-0034 §7).
    #
    # ## The rate limit is the security, not the six digits
    #
    # `Totp` names what this really is: because the seed never leaves the
    # host, what the client types is a rotating six-digit **passcode**,
    # not a second factor. Six digits is a 10^6 space and the acceptance
    # window is three 30-second steps wide, so an unlimited guesser on a
    # LAN — where a request costs well under a millisecond — walks the
    # whole space in minutes.
    #
    # `MAX_ATTEMPTS` failures per step and then the step is burned puts an
    # exhaustive search past 10^6/3 steps, which is decades. So the limit
    # is load-bearing in exactly the way ADR-0015's `wal_autocheckpoint=0`
    # is: with one honest client, removing it changes nothing anybody can
    # observe, and `serve_spec.cr` asserts it for that reason rather than
    # trusting the comment.
    #
    # ## Failures only, and keyed on the step
    #
    # A success costs nothing, because a client that has the code is the
    # client this exists for and phase 2 will fetch repeatedly. Failures
    # are counted against `Totp.counter_at`'s step — the same number the
    # code itself is derived from — so the counter resets when the code
    # does, which is the only reset rule that cannot be gamed by waiting
    # a different amount of time.
    class Gate
      # Three, which is enough for a mistyped code and a re-read off the
      # screen and not enough to be a search.
      MAX_ATTEMPTS = 3

      enum Verdict
        # The code is right for a step inside the window.
        Admitted
        # The code is absent or wrong, and attempts remain.
        Denied
        # This step is spent. Right or wrong, the answer is no until the
        # code rotates.
        Throttled
      end

      getter secret : Bytes
      getter max_attempts : Int32

      def initialize(@secret : Bytes = Totp.secret, @max_attempts : Int32 = MAX_ATTEMPTS)
        @failures = Hash(Int64, Int32).new(0)
        # `HTTP::Server` runs each connection in its own fiber, and under
        # `-Dpreview_mt` those are not serialised for us. A mutex around a
        # hash of counters costs nothing next to a database read and stops
        # the limit being a suggestion.
        @mutex = Mutex.new
      end

      # What the host prints.
      def code(at : Time = Time.utc) : String
        Totp.now(@secret, at: at)
      end

      # Seconds until the code changes -- what a display counts down.
      def seconds_remaining(at : Time = Time.utc) : Int32
        Totp::STEP_SECONDS - (at.to_unix % Totp::STEP_SECONDS).to_i
      end

      def admit(code : String?, at : Time = Time.utc) : Verdict
        step = Totp.counter_at(at)
        @mutex.synchronize do
          forget_steps_before(step - Totp::SKEW_STEPS - 1)
          return Verdict::Throttled if @failures[step] >= @max_attempts

          if code && Totp.valid?(@secret, code, at: at)
            Verdict::Admitted
          else
            @failures[step] += 1
            Verdict::Denied
          end
        end
      end

      # How many failures this step has spent. For the spec, and for a
      # future host display that wants to say somebody is guessing.
      def failures(at : Time = Time.utc) : Int32
        @mutex.synchronize { @failures[Totp.counter_at(at)] }
      end

      # The map is bounded by hand rather than by a sweep on a timer: a
      # step older than the acceptance window can never be consulted
      # again, so keeping its count is a leak and nothing else. Without
      # this a long-lived host accumulates one entry per 30 seconds
      # forever, which is small and is still unbounded.
      private def forget_steps_before(oldest : Int64) : Nil
        return if @failures.size <= 8
        @failures.reject! { |step, _| step < oldest }
      end
    end
  end
end
