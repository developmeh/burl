module Burl
  module UI
    # Work that must not run on the frame, and the one way its result
    # comes back (plan 196 S3, ADR-0051: A with D3).
    #
    # **What crosses is a closure the frame runs, never shared state.** A
    # job's work runs in `CONTEXT`, a `Concurrent` execution context of
    # its own, on another thread. Its last act is to return a proc, and
    # that proc runs only at `#apply_finished`, which the frame loop calls
    # once per frame beside its one `Fiber.yield`. So `App`'s ivars are
    # only ever touched on the frame's thread, and nobody has to audit
    # which of them a worker can reach (ADR-0051's 406).
    #
    # The hazard that leaves, and it is the ADR's own "Fails": a job's
    # *work* closure capturing something mutable that the frame keeps
    # changing (a `Note`, the `Tree`, the frame's `Database`) races with
    # it, silently. Crystal has no `Send` to forbid it, so it is review:
    # a job's work reads only values copied in at submit, or a connection
    # of its own (ADR-0050 B).
    #
    # Every piece of bookkeeping (what is running, what is held, what is
    # parked) is the frame's alone: `#submit`, `#apply_finished`, `#drain`,
    # `#hold` and `#release` are all called on the frame's thread, and the
    # worker's only contact with this object is one send on `@done`. That
    # is why there is no lock in this file.
    class Jobs
      # One for every job. Concurrent, not Parallel: the jobs run one at
      # a time on its one thread, which is the shape every consumer so
      # far wants (one export at a time), and leaves the default context
      # (the frame's) exactly as `Burl::Runtime` asserts it (ADR-0049).
      CONTEXT = Fiber::ExecutionContext::Concurrent.new("burl-jobs")

      # A finished job: its name, and the proc the frame runs.
      record Done, name : String, apply : Proc(Nil)

      # How long a scripted run waits for an unheld job before refusing,
      # by name. Scripted scenarios capture a frame; a job that never
      # finishes must fail the scenario, not hang it.
      DRAIN_DEADLINE = 60.seconds

      # Starts `body` somewhere off the caller. The default launches into
      # `CONTEXT`; a spec can pass its own.
      def self.default_launcher : Proc(Proc(Nil), Nil)
        ->(body : Proc(Nil)) do
          CONTEXT.spawn(name: "burl-job") { body.call }
          nil
        end
      end

      def initialize(@launch : Proc(Proc(Nil), Nil) = Jobs.default_launcher)
        # Unbuffered would make a worker wait for the frame's next turn
        # to hand over its result; a small buffer lets it finish and go.
        @done = Channel(Done).new(16)
        @running = Hash(String, Int32).new(0)
        @held = Set(String).new
        @parked = [] of Done
      end

      # Runs `work` off the frame. `work` returns the proc the frame will
      # run with its result. If `work` raises, the frame re-raises it at
      # the apply point, so a failure is loud on the thread that owns the
      # app rather than lost on a worker.
      def submit(name : String, &work : -> Proc(Nil)) : Nil
        @running[name] += 1
        done = @done
        @launch.call(-> do
          apply = begin
            work.call
          rescue ex
            Proc(Nil).new { raise ex }
          end
          done.send(Done.new(name, apply))
          nil
        end)
      end

      # The one apply point. Runs every finished result whose job is not
      # held, in the order they finished, and parks the held ones. Never
      # waits. Returns how many it ran.
      def apply_finished : Int32
        applied = 0
        loop do
          select
          when finished = @done.receive
            applied += 1 if land(finished)
          else
            break
          end
        end
        applied
      end

      # For scripted runs (ADR-0051 D2): wait until no job is running
      # that is not held, applying each as it lands, so a frame is drawn
      # only after every result it could show has been applied. Refuses
      # by name past `deadline`. Answers how many results it applied.
      def drain(deadline : Time::Span = DRAIN_DEADLINE) : Int32
        applied = apply_finished
        stop = Time.instant + deadline
        while waiting = unheld_running.first?
          left = stop - Time.instant
          raise "jobs: #{waiting} still running after #{deadline.total_seconds} s" if left <= Time::Span.zero
          select
          when finished = @done.receive
            applied += 1 if land(finished)
          when timeout(left)
          end
        end
        applied
      end

      # `hold:<name>` (ADR-0051 D3): results of jobs called `name` are
      # parked, not applied, until `#release`, so a scripted run can draw
      # the state the window shows while that job is still running.
      def hold(name : String) : Nil
        @held << name
      end

      # `release:<name>`: applies whatever was parked under `name`, in
      # order, and stops holding it.
      def release(name : String) : Nil
        @held.delete(name)
        parked, @parked = @parked.partition(&.name.==(name))
        parked.each { |finished| finished.apply.call }
      end

      # Whether a job called `name` has been submitted and its result not
      # yet applied: running, finished but not yet applied, or parked.
      def busy?(name : String) : Bool
        @running[name] > 0 || @parked.any?(&.name.==(name))
      end

      private def land(finished : Done) : Bool
        @running[finished.name] -= 1
        @running.delete(finished.name) if @running[finished.name] <= 0
        if @held.includes?(finished.name)
          @parked << finished
          return false
        end
        finished.apply.call
        true
      end

      private def unheld_running : Array(String)
        @running.keys.reject { |name| @held.includes?(name) }
      end
    end
  end
end
