module Burl
  module Serve
    # What a paired phone does to a showing (PHONECODE): starts one, joins
    # one, and is handed digits, which are spent when its key stops.
    class Gate
      # How many showings phones may start in `PHONE_WINDOW`, all keys
      # together. A showing a phone joins does not count.
      PHONE_STARTS = 10
      PHONE_WINDOW = 24.hours

      # Digits handed to a phone: when, which, and the code step they were
      # current in.
      record Handed, at : Time, code : String, step : Int64

      # How long handed digits can still be typed, from when they were handed.
      HANDED_GOOD = (Totp::STEP_SECONDS * (Totp::SKEW_STEPS + 2)).seconds

      # When phones started showings, for whoever serves the notebook again.
      def phone_starts : Array(Time)
        @mutex.synchronize { @phone_starts.dup }
      end

      def phone_starts=(starts : Array(Time))
        @mutex.synchronize { @phone_starts = starts.dup }
      end

      # The key whose phone started the showing that is on; nil when home
      # started it, or none shows.
      def phone_starter : String?
        return nil unless showing?
        @mutex.synchronize { @starter }
      end

      # Why no code shows: "hidden", "expired", or nil when none has shown.
      def ended_why : String?
        showing?
        @mutex.synchronize { @ended_why }
      end

      # A phone with `key` asks for the code: a showing that is on is joined,
      # its end unmoved, and otherwise one starts. False when none shows and
      # phones have started `PHONE_STARTS` of them in `PHONE_WINDOW`.
      def phone_ask(key : String) : Bool
        now = @clock.call
        given, ended = @mutex.synchronize do
          expired = lapse(now)
          next {true, expired} if @showing_since || !@on_demand
          @phone_starts.reject! { |at| now - at >= PHONE_WINDOW }
          next {false, expired} if @phone_starts.size >= PHONE_STARTS
          @phone_starts << now
          start_showing(now)
          @starter = key
          {true, expired}
        end
        report(ended)
        given
      end

      # The digits `key`'s phone is being given now.
      def hand!(key : String, at : Time = @clock.call) : String
        digits = code(at)
        made = Handed.new(@clock.call, digits, Totp.counter_at(at))
        @mutex.synchronize do
          held = (@handed[key] ||= [] of Handed)
          held << made unless held.last?.try(&.code) == digits
        end
        digits
      end

      # The keys that were handed digits or started the showing.
      def phone_keys : Array(String)
        @mutex.synchronize { @handed.keys }
      end

      # `key` was stopped or ended. A showing its phone started ends; the
      # digits it was handed are not taken again; and every sign-in made
      # while they were good ends.
      def end_phone(key : String) : Nil
        now = @clock.call
        ended = @mutex.synchronize do
          held = @handed.delete(key) || [] of Handed
          held.each { |given| @used[given.code] = given.step }
          @session_made.each do |nonce, made|
            next unless held.any? { |given| given.at <= made < given.at + HANDED_GOOD }
            @session_seen.delete(nonce)
          end
          next nil unless @starter == key
          lapse(now) || end_showing(now, "stopped")
        end
        report(ended)
      end
    end
  end
end
