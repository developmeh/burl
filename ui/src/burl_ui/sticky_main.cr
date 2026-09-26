require "./frame_log"

# #569, ADR-0049 option (v-a), ruled by Paul 2026-09-26: the frame's fiber
# stays on the main thread because the execution-context monitor is told
# not to hand the main thread's scheduler away.
#
# ## Why this exists
#
# On Crystal 1.21 every `File.open` and `getaddrinfo` runs inside
# `Fiber.syscall`, and the monitor thread, every 10 ms, hands any
# scheduler whose thread is inside such a call to a pool thread
# (`Fiber::ExecutionContext::Monitor#transfer_schedulers_blocked_on_syscall`).
# There is no age check, so a call of a few microseconds is enough, and
# the main fiber of the default context is not exempt. burl-ui's frame
# is that fiber, and GLFW restricts window, event and GL-context work to
# the main thread on every platform (ADR-0049's third amendment quotes
# it). Measured on 1.21.0: 200,000 opens of `/dev/null` moved the main
# fiber in 10 runs of 10. With this file, 10 of 10 stayed put, and so did
# 20 of 20 at each of 50 and 500 ms of blocked resolve.
#
# ## The four guards Paul ruled with
#
# (a) The `{% raise %}` below: the reopen replaces a PRIVATE stdlib method
#     by name. If a Crystal bump renamed it, this would silently define a
#     method nobody calls and the frame would migrate again. So only the
#     tested version compiles, and a bump has to re-read the upstream body
#     and re-measure before widening the set.
# (b) `Burl::Runtime.assert_default_context_has_one_scheduler!`, at
#     startup: with more than one scheduler an ordinary reschedule could
#     move the frame, with no syscall involved, and this does not touch
#     that path.
# (c) `FramePin`: anything that still moves the frame crashes naming the
#     cause, instead of drawing a blank frame.
# (d) `ui/spec/sticky_main_spec.cr`: a slow `Fiber.syscall` on the main
#     fiber leaves its thread unchanged. It goes red with the reopen
#     removed.
{% unless Crystal::VERSION == "1.21.0" %}
  {% raise "burl's Monitor reopen (ui/src/burl_ui/sticky_main.cr, #569) is tested only on " +
           "Crystal 1.21.0, and this is #{Crystal::VERSION.id}. Re-read upstream's " +
           "Fiber::ExecutionContext::Monitor#transfer_schedulers_blocked_on_syscall, " +
           "re-run the probes, and widen the version check only then." %}
{% end %}

module Burl
  module UI
    module StickyMain
      class NotMainThread < Exception
      end

      # A class variable initialised to NIL, and set by an explicit
      # `.record!`, never a constant or a non-trivial initialiser: those
      # run lazily on first access, and first access is from the monitor
      # thread, which would record ITS thread and silently disable the
      # guard (upstream PR #17214 is the same lesson for constants).
      #
      # The write here and the monitor's read have no happens-before edge.
      # That race fails OPEN: a nil read skips nothing, so the worst case
      # is today's 1.21 behaviour, for the few milliseconds between
      # program start and the monitor's first pass after `.record!`.
      @@thread : Thread? = nil

      def self.record! : Nil
        {% if flag?(:linux) %}
          # On Linux the main thread's id is the pid. Anything else means
          # this ran after the main fiber had already moved, which would
          # record the wrong thread; refuse rather than guard that one.
          tid = FrameLog.os_thread_id
          unless tid == Process.pid
            raise NotMainThread.new("StickyMain.record! ran on thread #{tid}, not the main " \
                                    "thread #{Process.pid}: it must run before anything opens a file")
          end
        {% end %}
        @@thread = Thread.current
      end

      def self.thread? : Thread?
        @@thread
      end
    end
  end
end

# First thing in the program that is not the stdlib: ui.cr requires this
# file before anything else, so no `File.open` of ours has run yet.
Burl::UI::StickyMain.record!

class Fiber::ExecutionContext::Monitor
  # Upstream's body (1.21.0, `fiber/execution_context/monitor.cr:75-86`),
  # identical but for the guard (the `thread =` and `next if` lines) and
  # these comments.
  #
  # **The guard comes BEFORE `detach_syscall?`, and must stay there.**
  # `detach_syscall?` is not a question: it is a compare-and-set that
  # clears the scheduler's syscall flag. Asked first, for the main
  # scheduler, it would clear the flag and then not check the scheduler
  # out. The blocked thread's own `leave_syscall?` would then fail its
  # CAS, re-enqueue the frame fiber and return itself to the pool,
  # leaving a scheduler with no thread: a hang.
  #
  # **And the guard reads `thread?`, never `thread`.** Running before
  # `detach_syscall?` means it sees EVERY scheduler of EVERY context, and
  # `Parallel::Scheduler#thread` is a `property!` that raises
  # `NilAssertionError` while the ivar is nil. It is nil on any scheduler
  # that has never been checked out: `Parallel#initialize` builds all of
  # a non-default context's schedulers threadless, and only
  # `ThreadPool#attach`, on the first spawn, sets one. burl-network
  # (`network.cr`) is such a context from its first access until its
  # first spawn. Upstream never met this because it touches `.thread` only
  # after `detach_syscall?` has succeeded, when a thread is known to be
  # set. The raise aborted the whole tick, every 10 ms: this pass over
  # the later contexts, and `increase_parallelism` and `collect_stacks`
  # after it, which share the same `every` block
  # ("BUG: ...Monitor#every crashed: ...Scheduler#thread cannot be nil").
  # A scheduler with no thread cannot be the main thread's scheduler, so
  # falling through to `detach_syscall?` for it is exactly upstream's
  # behaviour.
  #
  # `thread?` exists only on `Parallel::Scheduler`. The other scheduler,
  # `Isolated`, has a plain `getter thread : Thread`, which cannot be nil
  # by the time it is iterable: `Isolated#initialize` pushes itself onto
  # `execution_contexts` only after `start_thread` has assigned it.
  private def transfer_schedulers_blocked_on_syscall : Nil
    main = Burl::UI::StickyMain.thread?
    ExecutionContext.each do |execution_context|
      execution_context.each_scheduler do |scheduler|
        thread = scheduler.is_a?(Parallel::Scheduler) ? scheduler.thread? : scheduler.thread
        next if main && thread && thread.same?(main)
        next unless scheduler.detach_syscall?

        Crystal.trace :sched, "reassociate",
          scheduler: scheduler,
          syscall: scheduler.thread.current_fiber

        pool = ExecutionContext.thread_pool
        pool.detach(scheduler.thread)
        pool.checkout(scheduler)
      end
    end
  end
end
