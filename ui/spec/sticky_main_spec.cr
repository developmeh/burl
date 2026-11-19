require "./spec_helper"
require "../src/burl_ui/sticky_main"

# #569, guard (d) of ADR-0049's option (v-a). Requiring sticky_main.cr
# installs the Monitor reopen in this spec binary too, and records the
# main thread at program start, exactly as ui.cr does.
#
# The slow call is a 50 ms `nanosleep` inside `Fiber.syscall`: five
# monitor ticks, each of which would hand the main scheduler away without
# the reopen. Measured before this spec existed: the same shape with a
# 50 ms blocked resolve moved the main fiber in 20 of 20 runs on stock
# 1.21.0. With the reopen removed, this example must go red.
{% if flag?(:linux) %}
  describe Burl::UI::StickyMain do
    it "recorded the main thread at startup" do
      Burl::UI::StickyMain.thread?.should_not be_nil
    end

    it "keeps the main fiber on the main thread across slow blocking calls" do
      Thread.current.same?(Burl::UI::StickyMain.thread?).should be_true
      before = Burl::UI::FrameLog.os_thread_id
      before.should eq Process.pid
      nap = LibC::Timespec.new(tv_sec: 0, tv_nsec: 50_000_000)
      5.times do
        Fiber.syscall { LibC.nanosleep(pointerof(nap), nil) }
        Burl::UI::FrameLog.os_thread_id.should eq before
      end
      Thread.current.same?(Burl::UI::StickyMain.thread?).should be_true
    end

    # The reopen's guard runs before `detach_syscall?`, so it sees every
    # scheduler of every context, including one that has never had a
    # thread: a non-default context before its first spawn (burl-network,
    # in burl-ui). Reading `scheduler.thread` there raised
    # NilAssertionError, which aborted the monitor's pass on every tick.
    # This calls the reopened method directly, on a monitor that is never
    # started, so the result does not depend on the real SYSMON's timing.
    # Red with `scheduler.thread` in the guard; green with `thread?`.
    it "passes over a scheduler that has no thread yet" do
      unstarted = Fiber::ExecutionContext::Concurrent.new("sticky-main-unstarted")
      # The fixture fired: the probe context's scheduler really is
      # threadless, or the example below would pass for the wrong reason.
      unstarted.burl_spec_threadless_schedulers.should eq 1
      Fiber::ExecutionContext::Monitor.allocate.burl_spec_transfer!
      # Still threadless: the pass neither started nor moved it.
      unstarted.burl_spec_threadless_schedulers.should eq 1
      Thread.current.same?(Burl::UI::StickyMain.thread?).should be_true
    end

    # STICKYRACE (plan 281): the guard records the main thread only if
    # nothing has opened a file first, and `require "spec"` can open one
    # (`--junit_output`). `crystal spec` requires the spec files in
    # directory order, which differs per filesystem, so whichever file
    # comes first has to bring `sticky_main` in ahead of `spec`. Each does
    # through spec_helper, whose first require is `sticky_main`.
    it "is required before `spec` by whichever spec file comes first" do
      File.read_lines(File.join(__DIR__, "spec_helper.cr")).find(&.starts_with?("require "))
        .should eq %(require "../src/burl_ui/sticky_main")
      specs = Dir.glob(File.join(__DIR__, "**", "*_spec.cr"))
      specs.size.should be > 100 # the fixture fired: the glob found the suite
      late = specs.reject do |path|
        helper = Path[File.join(__DIR__, "spec_helper")].relative_to(Path[path].parent).to_s
        helper = "./#{helper}" unless helper.starts_with?(".")
        File.read_lines(path).find(&.starts_with?("require ")) == %(require "#{helper}")
      end
      late.map { |p| Path[p].relative_to(__DIR__).to_s }.should eq [] of String
    end

    # The control: the guard still refuses a call that really is late.
    it "refuses record! from a thread that is not the main one" do
      recorded = Burl::UI::StickyMain.thread?
      raised = nil.as(Exception?)
      Fiber::ExecutionContext::Isolated.new("sticky-main-late") do
        Burl::UI::StickyMain.record!
      rescue ex
        raised = ex
      end.wait
      raised.should be_a(Burl::UI::StickyMain::NotMainThread)
      Burl::UI::StickyMain.thread?.should be(recorded)
    end
  end

  # Spec-only doors into two protected/private stdlib members. They live
  # in the stdlib's own namespace because that is where Crystal lets a
  # protected method be called from.
  class Fiber::ExecutionContext::Parallel
    def burl_spec_threadless_schedulers : Int32
      count = 0
      each_scheduler { |scheduler| count += 1 if scheduler.thread?.nil? }
      count
    end
  end

  class Fiber::ExecutionContext::Monitor
    def burl_spec_transfer! : Nil
      transfer_schedulers_blocked_on_syscall
    end
  end
{% end %}
