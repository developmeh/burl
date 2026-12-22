require "burl-backend/burl/paths"
require "burl-backend/burl/trace"

module Burl
  module UI
    module RouterWindow
      # "Start the service now" (plan 1629, ROUTER-4b-3; frame router-6): the window starts
      # `burl-backend router` as a separate process that outlives it, then waits to hear it answer.
      # Two halves, neither needing raylib: `StartAttempt` is what the window knows while it waits,
      # a plain object a spec drives with times and answers, and `ServiceLauncher` finds the program
      # and starts it. The window only asks the service over its socket, as before; it starts a
      # process and does not become one (ADR-0058), so it requires nothing of the router's server
      # side.
      class StartAttempt
        # How long the service has to answer before the window gives up and says so.
        TIMEOUT = 8.seconds

        enum State
          Starting
          Failed
        end

        getter state : State
        getter message : String?

        def initialize(@state : State, @message : String? = nil, @since : Time::Instant = Time.instant)
        end

        def self.starting(now : Time::Instant = Time.instant) : StartAttempt
          new(State::Starting, nil, now)
        end

        def self.failed(message : String) : StartAttempt
          new(State::Failed, message)
        end

        def starting? : Bool
          @state.starting?
        end

        # One look at how it is going. `running` is whether the service answers now; `exited` is
        # nil while the process lives and otherwise says how it ended, in words. Returns the attempt
        # to keep (nil once the service answers: there is nothing to show) so a caller can write
        # `attempt = attempt.try(&.poll(...))`.
        def poll(running : Bool, exited : String?, now : Time::Instant = Time.instant) : StartAttempt?
          return self unless starting?
          return nil if running
          if reason = exited
            return StartAttempt.failed(reason)
          end
          if now - @since >= TIMEOUT
            return StartAttempt.failed("the service did not answer within #{TIMEOUT.total_seconds.to_i} s")
          end
          self
        end
      end

      # Finds `burl-backend` and starts it as `burl-backend router`, its output going to a log file.
      class ServiceLauncher
        class Missing < Exception; end

        def initialize(@log_path : String = File.join(Burl::Paths.state_dir, "router.log"),
                       @beside : String? = Process.executable_path)
        end

        getter log_path : String

        # How the process ended, or nil while it runs. A fiber waits for it, because the window's loop
        # blocks in raylib and Crystal reaps a child from a fiber: asking the `Process` itself from the
        # loop raised `Channel::ClosedError` (found by the real-display pass), so the window reads this.
        getter exit_status : Process::Status? = nil

        # The program: the `burl-backend` that sits beside this one (an installed bundle keeps them
        # together), else the one on PATH.
        def program : String
          if beside = @beside
            sibling = File.join(File.dirname(beside), "burl-backend")
            return sibling if File::Info.executable?(sibling)
          end
          Process.find_executable("burl-backend") ||
            raise Missing.new("burl-backend was not found beside burl-router or on PATH, so the service cannot be started from here")
        end

        # Starts it and returns the process. Raises `Missing`, or `File::Error` if the log cannot be
        # opened.
        def start : Process
          exe = program
          Dir.mkdir_p(File.dirname(@log_path))
          log = File.open(@log_path, "a")
          process = Process.new(exe, ["router"], input: Process::Redirect::Close, output: log, error: log)
          @exit_status = nil
          spawn do
            @exit_status = process.wait
            log.close
          end
          process
        end

        # The last line the service wrote to its log, for a sentence about why it stopped. Tracing
        # writes there too, and its lines are never the reason (`Trace.line?`).
        def last_line : String?
          return nil unless File.file?(@log_path)
          File.read_lines(@log_path).reverse_each do |line|
            said = line.strip
            return said unless said.empty? || Burl::Trace.line?(said)
          end
          nil
        end
      end
    end
  end
end
