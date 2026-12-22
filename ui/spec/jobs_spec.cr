require "./spec_helper"
require "../src/burl_ui/jobs"

# Plan 196 S3 (ADR-0051, A with D3): jobs run off the frame, and their
# results are applied only where the frame applies them.
module JobsSpec
  # Runs a job's body later, when told, on the caller: lets an example
  # decide exactly when a job "finishes".
  class Manual
    getter pending = [] of Proc(Nil)

    def launcher : Proc(Proc(Nil), Nil)
      ->(body : Proc(Nil)) { @pending << body; nil }
    end

    def finish_all : Nil
      bodies, @pending = @pending, [] of Proc(Nil)
      bodies.each(&.call)
    end
  end
end

describe Burl::UI::Jobs do
  it "runs the work on another thread and the result where the frame applies it" do
    jobs = Burl::UI::Jobs.new
    frame = Thread.current
    worked_on = Channel(Thread).new(1)
    applied_on = nil
    jobs.submit("probe") do
      worked_on.send(Thread.current)
      -> { applied_on = Thread.current; nil }
    end
    (worked_on.receive == frame).should be_false
    jobs.drain(5.seconds)
    applied_on.should eq(frame)
  end

  # The absence control for the one above: nothing is applied before the
  # frame asks, even once the work is done.
  it "applies nothing until apply_finished, and then each result once" do
    manual = JobsSpec::Manual.new
    jobs = Burl::UI::Jobs.new(manual.launcher)
    applied = 0
    jobs.submit("a") { -> { applied += 1; nil } }
    jobs.apply_finished.should eq(0)
    jobs.busy?("a").should be_true
    manual.finish_all
    applied.should eq(0)
    jobs.apply_finished.should eq(1)
    applied.should eq(1)
    jobs.apply_finished.should eq(0)
    jobs.busy?("a").should be_false
  end

  it "refuses by name when a job outlives the drain's deadline" do
    manual = JobsSpec::Manual.new
    jobs = Burl::UI::Jobs.new(manual.launcher)
    jobs.submit("export") { -> { } }
    expect_raises(Exception, "jobs: export still running") { jobs.drain(50.milliseconds) }
  end

  # ADR-0051 D3: a held job's result is parked, so the frame can be drawn
  # while it is "still running"; the drain does not wait for it; release
  # applies it.
  it "parks a held job's result, does not drain it, and applies it on release" do
    manual = JobsSpec::Manual.new
    jobs = Burl::UI::Jobs.new(manual.launcher)
    applied = [] of String
    jobs.hold("export")
    jobs.submit("export") { -> { applied << "export"; nil } }
    jobs.submit("other") { -> { applied << "other"; nil } }
    manual.finish_all
    jobs.drain(1.second)
    applied.should eq(["other"])
    jobs.busy?("export").should be_true
    jobs.release("export")
    applied.should eq(["other", "export"])
    jobs.busy?("export").should be_false
  end

  it "re-raises a job's failure where the frame applies it" do
    manual = JobsSpec::Manual.new
    jobs = Burl::UI::Jobs.new(manual.launcher)
    jobs.submit("broken") { raise "disk full"; -> { } }
    manual.finish_all
    expect_raises(Exception, "disk full") { jobs.apply_finished }
  end
end

# Plan 430, slice NAMES: the pass that reads a recipe's names gives way to
# any other job, so it asks whether one is running beside its own.
describe "Burl::UI::Jobs#others?" do
  it "is true while a job of another name has not landed" do
    jobs = Burl::UI::Jobs.new(->(body : Proc(Nil)) { body.call; nil })
    jobs.others?("names").should be_false
    jobs.submit("names") { -> { } }
    jobs.others?("names").should be_false
    jobs.submit("export") { -> { } }
    jobs.others?("names").should be_true
    jobs.drain
    jobs.others?("names").should be_false
  end
end
