module Burl
  module Serve
    class Gate
      # How often access by code was ended. A request let in under one number
      # is not good under the next (`CodeUse`, `#mint_session`).
      getter access_number : Int32 = 0

      # The browsers' sign-ins still honored, one that waits for Allow included.
      def sessions_open : Array(String)
        now = @clock.call
        showing = showing_now
        @mutex.synchronize do
          @session_seen.select do |nonce, seen|
            held = @session_showing[nonce]?
            now - seen <= @session_idle && (held.nil? || held == showing)
          end.keys
        end
      end

      # End access: the code stops showing, a new secret makes every code a
      # new one, and every sign-in is forgotten. In one hold of the lock, so
      # no request is judged half before it and half after.
      def end_access! : Nil
        now = @clock.call
        report(@mutex.synchronize do
          ended = lapse(now) || end_showing(now, "hidden")
          @secret = Totp.secret # rule:endsecret
          @access_number += 1   # rule:endnumber
          @used.clear
          @failures.clear
          @handed.clear
          @session_made.clear
          @session_seen.clear # rule:endsessions
          @session_passing.clear
          @session_from.clear
          @session_showing.clear
          ended
        end)
      end
    end
  end
end
