require "./spec_helper"
require "../src/burl_ui/frame_log"

# #569 S0. These pin the line format the driver script
# (`ui/spec/realdisplay/frame-stall.sh`) parses. The instrument's point, that a
# stall on a real display shows as one long interval, is witnessed by
# that script's positive controls rather than here: a spec cannot hold a
# frame loop still.
describe Burl::UI::FrameLog do
  it "writes nothing for the first tick, because an interval needs two" do
    io = IO::Memory.new
    log = Burl::UI::FrameLog.new(io)
    log.tick(Time.unix_ms(1_000), Time.instant, 7_i64)
    io.to_s.should eq ""
  end

  it "writes frame, wall ms, the interval since the previous tick and the thread id, one line each" do
    io = IO::Memory.new
    log = Burl::UI::FrameLog.new(io)
    start = Time.instant
    log.tick(Time.unix_ms(1_000), start, 7_i64)
    log.tick(Time.unix_ms(1_016), start + 16.milliseconds, 7_i64)
    log.tick(Time.unix_ms(4_016), start + 3016.5.milliseconds, 9_i64)
    io.to_s.should eq "1\t1016\t16.0\t7\n2\t4016\t3000.5\t9\n"
  end

  # The one format hazard found writing this: `Float#format` groups
  # thousands, so a 3-second stall would have been written "3,000.5" and
  # split wrongly by anything reading tab-separated numbers.
  it "writes a stall of seconds as a plain number, never grouped" do
    io = IO::Memory.new
    log = Burl::UI::FrameLog.new(io)
    start = Time.instant
    log.tick(Time.unix_ms(0), start, 7_i64)
    log.tick(Time.unix_ms(12_345), start + 12_345.678.milliseconds, 7_i64)
    io.to_s.should eq "1\t12345\t12345.678\t7\n"
  end

  it "answers nil when BURL_UI_FRAME_LOG is unset" do
    saved = ENV[Burl::UI::FrameLog::ENV_NAME]?
    ENV.delete(Burl::UI::FrameLog::ENV_NAME)
    begin
      Burl::UI::FrameLog.from_env.should be_nil
    ensure
      ENV[Burl::UI::FrameLog::ENV_NAME] = saved if saved
    end
  end
end

{% if flag?(:linux) %}
  # The column the driver script judges by. It names one of THIS process's
  # threads (/proc/self/task lists them), and it is not asserted to be the
  # pid: the first version of this example asserted exactly that and failed
  # on Crystal 1.21 with 309 against pid 294, because the spec runner's own
  # main fiber had already been moved off the main thread by an earlier
  # blocking call, which call not identified (#569). The driver script, which owns the process from its
  # first frame, is where "== pid" is judged.
  describe "Burl::UI::FrameLog.os_thread_id" do
    it "names a thread of this process" do
      tid = Burl::UI::FrameLog.os_thread_id
      tid.should be > 0
      Dir.exists?("/proc/self/task/#{tid}").should be_true
    end

    it "is checked against this process only (absence control: task 1 is never ours)" do
      Dir.exists?("/proc/self/task/1").should be_false
    end
  end
{% end %}
