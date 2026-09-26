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
  end
{% end %}
