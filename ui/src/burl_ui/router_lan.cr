require "burl-backend/burl/router/control"
require "./router_status"

module Burl
  module UI
    module RouterWindow
      # "Who can reach this router" (plan 1629, ROUTER-4b-4b; frame router-8): the tick for the LAN, built from the
      # service's `status`. A choice is saved in the router's settings and a running service only takes it up when
      # it restarts, so the tick shows what is saved and the window says so while the two differ.
      class LanChoice
        def self.for(status : ServiceStatus) : LanChoice
          new(status)
        end

        def initialize(@status : ServiceStatus)
        end

        # What is saved, which is what the tick shows.
        def checked? : Bool
          @status.lan_saved
        end

        # Saved, but not what the running service bound.
        def pending? : Bool
          @status.lan_saved != @status.all_interfaces
        end

        # The `set-lan` request that flips the saved choice.
        def toggle_args : Hash(String, String)
          {"on" => (!checked?).to_s}
        end

        # The words under the tick, as the main app's Serve panel says them.
        def help_lines : Array(String)
          ["Off, only this machine reaches the router, at 127.0.0.1:#{@status.port}, and nothing is announced on the " \
           "network. On, a phone or another computer can find and reach it."]
        end

        # Sends the flipped choice. Nil when it went; otherwise the service's own sentence, or what went wrong
        # reaching it.
        def submit!(& : Hash(String, String) -> _) : String?
          yield toggle_args
          nil
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          ex.message.to_s
        end
      end

      # Applying a saved choice: the service is told to stop, and then either something supervising it (systemd,
      # launchd) brings it back inside `GRACE`, or the window starts it itself. A plain object a spec drives with
      # times and answers, as `StartAttempt` is.
      class RestartAttempt
        # How long a supervisor has to bring the service back before the window does.
        GRACE = 2.seconds
        # How long the whole restart may take before the window says it did not work.
        TIMEOUT = 15.seconds

        enum Phase
          Stopping
          Down
          Launched
          Failed
        end

        # One look at how it is going: the attempt to keep (nil once the service answers again) and whether the window
        # should start the service now.
        record Step, attempt : RestartAttempt?, launch : Bool

        getter message : String?

        def initialize(@since : Time::Instant, @phase : Phase = Phase::Stopping, @down_at : Time::Instant? = nil,
                       @message : String? = nil)
        end

        def self.failed(message : String, since : Time::Instant = Time.instant) : RestartAttempt
          new(since, Phase::Failed, nil, message)
        end

        def failed? : Bool
          @phase.failed?
        end

        def poll(running : Bool, now : Time::Instant = Time.instant) : Step
          case @phase
          in .failed? then Step.new(self, false)
          in .stopping?
            return Step.new(RestartAttempt.new(@since, Phase::Down, now), false) unless running
            return Step.new(self, false) if now - @since < TIMEOUT
            Step.new(RestartAttempt.failed("the service did not stop within #{TIMEOUT.total_seconds.to_i} s", @since), false)
          in .down?
            return Step.new(nil, false) if running
            return Step.new(self, false) if now - @down_at.not_nil! < GRACE
            Step.new(RestartAttempt.new(@since, Phase::Launched, @down_at), true)
          in .launched?
            return Step.new(nil, false) if running
            return Step.new(self, false) if now - @since < TIMEOUT
            Step.new(RestartAttempt.failed("the service did not come back within #{TIMEOUT.total_seconds.to_i} s", @since), false)
          end
        end
      end
    end
  end
end
