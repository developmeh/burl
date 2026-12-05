require "./spec_helper"
require "../src/burl_ui/script_schedule"

# The parse and the release of `BURL_UI_SCRIPT`'s `frame:<n>` segments,
# which need no window. The wiring in `ui.cr`'s loop is the render
# scenario `serve-small-window-stop-carries`, whose rule is red unless
# the segment after `frame:2` ran after a frame had drawn.
describe Burl::UI::ScriptSchedule do
  # Plan 430 backlog (b): a comma written \, is part of its step. Predicted
  # before the change: the step was cut at it, and "frame:1;" after it
  # read as a frame step of its own.
  it "keeps a comma written \\, inside its step" do
    schedule = Burl::UI::ScriptSchedule.parse("a,verb:x:t=one\\,frame:1;,b")
    schedule.head.should eq("a,verb:x:t=one\\,frame:1;,b")
    schedule.take_due(1_000).should be_nil
    Burl::UI::ScriptSteps.split("a,b\\,c,,d").should eq(["a", "b\\,c", "", "d"])
    Burl::UI::ScriptSteps.unescape("b\\,c").should eq("b,c")
  end

  it "leaves a script with no frame step whole, to run before frame 1" do
    schedule = Burl::UI::ScriptSchedule.parse("file-menu,serve,pull-focus-next")
    schedule.head.should eq("file-menu,serve,pull-focus-next")
    schedule.take_due(1_000).should be_nil
  end

  it "holds what follows frame:<n> until n frames have run" do
    schedule = Burl::UI::ScriptSchedule.parse("file-menu,serve,frame:2,serve-stop")
    schedule.head.should eq("file-menu,serve")
    schedule.take_due(0).should be_nil
    schedule.take_due(1).should be_nil
    schedule.take_due(2).should eq("serve-stop")
  end

  it "releases each segment once, one a call, in order" do
    schedule = Burl::UI::ScriptSchedule.parse("a,frame:1,b,c,frame:3,d")
    schedule.head.should eq("a")
    # Both are due by frame 5, and still come out one a frame: each
    # segment is waiting for a frame after the one before it.
    schedule.take_due(5).should eq("b,c")
    schedule.take_due(5).should eq("d")
    schedule.take_due(5).should be_nil
  end

  it "keeps a step's own colons, which is every parameterised step" do
    schedule = Burl::UI::ScriptSchedule.parse("serve,frame:2,type:a:b,click:10:20")
    schedule.take_due(2).should eq("type:a:b,click:10:20")
  end

  it "refuses a frame step it cannot read, rather than running it early or never" do
    expect_raises(ArgumentError, /frame:x/) { Burl::UI::ScriptSchedule.parse("serve,frame:x,serve-stop") }
    expect_raises(ArgumentError, /frame:0/) { Burl::UI::ScriptSchedule.parse("serve,frame:0,serve-stop") }
  end

  it "refuses a segment the screenshot would be taken before (burl-ff's break pass)" do
    # Segment n runs before frame n + 1's update, and a 4-frame capture
    # stops after frame 4: frame:3 is the last that runs.
    Burl::UI::ScriptSchedule.parse("serve,frame:3,serve-stop").check_photographed!(4)
    expect_raises(ArgumentError, /frame:4 would never run/) do
      Burl::UI::ScriptSchedule.parse("serve,frame:2,a,frame:4,serve-stop").check_photographed!(4)
    end
    # No frame step, nothing to refuse.
    Burl::UI::ScriptSchedule.parse("serve,serve-stop").check_photographed!(1)
  end

  it "refuses frames out of order" do
    expect_raises(ArgumentError, /frame:2 came first/) do
      Burl::UI::ScriptSchedule.parse("serve,frame:2,a,frame:2,b")
    end
  end
end
