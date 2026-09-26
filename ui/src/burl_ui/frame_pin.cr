module Burl
  module UI
    # #569 S1, ADR-0049: the frame stays on the thread that made the GL
    # context current, and this is what says so out loud.
    #
    # Every frame is FFI into raylib/GLFW/OpenGL, and a GL context
    # belongs to the thread that made it current. Under execution
    # contexts the frame's fiber is the main fiber of
    # `Fiber::ExecutionContext.default`, which hijacks the main thread at
    # parallelism 1. **That stays true only while nobody resizes the
    # default context.** A resize lets any fiber in it -- this one
    # included -- resume on another thread, and nothing in raylib would
    # report the result: the next GL call simply runs against no context,
    # or somebody else's.
    #
    # **And on Crystal 1.21 it is NOT true even without a resize**, measured
    # (#569): a blocking call wrapped in `Fiber.syscall` -- `getaddrinfo`,
    # `File.open` -- that happens to be IN FLIGHT when the execution-context
    # monitor ticks (every 10 ms) has its scheduler handed to a pool thread,
    # and the fiber resumes there (stdlib `fiber/execution_context/monitor.cr`;
    # the hand-off has no age check, so a call of a few microseconds is
    # enough -- 200,000 opens of `/dev/null` moved the main fiber 10 runs in
    # 10, #569). The main fiber is not exempt. Before this check existed that showed up as a blank frame and
    # four "FBO: Framebuffer object can not be created" warnings in 3 of 30
    # runs of the `settings-font-increased` scenario; with it, the same 3 of
    # 30 are an `Unpinned` crash naming the cause.
    #
    # So `.pin!`, called once right after `init_window`, refuses unless
    # the frame is in the default context and records the thread. Then
    # `.check!`, called at the top of every frame, raises the moment the
    # frame resumes anywhere else. `ui/spec/frame_pin_spec.cr` holds the
    # other half: a source check that no file naming `ExecutionContext`
    # calls `resize`.
    #
    # `Thread` is `:nodoc:` in the stdlib. `Fiber::ExecutionContext
    # .current` is itself `Thread.current.execution_context`, so this
    # leans on nothing the public API does not. If a Crystal bump removes
    # it, this fails to compile, which is the loud direction.
    module FramePin
      class Unpinned < Exception
      end

      @@thread : Thread? = nil

      def self.pin! : Nil
        unless Fiber::ExecutionContext.current == Fiber::ExecutionContext.default
          raise Unpinned.new("the frame is not in the default execution context " \
                             "(#{Fiber::ExecutionContext.current.inspect}); ADR-0049 needs it there")
        end
        @@thread = Thread.current
      end

      # Nothing to compare against before `.pin!`, so nothing is asserted.
      def self.check! : Nil
        pinned = @@thread
        return unless pinned
        return if Thread.current.same?(pinned)
        raise Unpinned.new("the frame resumed on a thread other than the one " \
                           "that owns the GL context -- on Crystal 1.21 any open or DNS lookup in " \
                           "flight when the execution-context monitor ticks hands the default " \
                           "context's scheduler to another thread (#569); a resize would do the same")
      end
    end
  end
end
