require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/cli"

# Plan 280 backlog (lane-importspec): `Import::Report#fork` is filled and
# the window's preview names the fork, but `burl-backend report`/`pull`
# and MCP `burl_merge_report` never said so. They now print the window's
# own three sentences (`Import::ForkSummary#line`, `#outside_line`,
# `LINKED_UNIDENTIFIED`), which the window delegates to, so all three
# surfaces read the same words.

private def frs_seed(home : Burl::Database) : Int64
  notes = Burl::Notes.new(home.db)
  rules = notes.create(nil, "Rules", body: "rules line")
  plan = notes.create(rules.id, "Plan", body: "plan line")
  notes.create(plan.id, "Plan child", body: "child line")
  notes.create(plan.id, "Second child", body: "second line")
  notes.create(nil, "Left out", body: "left line")
  home.save
  plan.id
end

private def with_fork_report(&)
  with_test_db do |home|
    plan = frs_seed(home)
    with_scratch_path do |fork_path|
      Burl::Fork.write!(home, plan, fork_path)
      fork = Burl::Database.open(fork_path)
      begin
        n = Burl::Notes.new(fork.db)
        n.set_body(n.all.find! { |x| x.title == "Plan" }.id, "plan line, edited in the fork")
        fork.save
      ensure
        fork.close
      end
      yield home, fork_path, home.import_report(fork_path)
    end
  end
end

describe "a fork's report outside the window (plan 280 backlog)" do
  it "has the window's sentences on the backend's ForkSummary" do
    # Predicted: Plan and its two children carried, Rules and Left out
    # outside; the words fork_preview_spec holds the window to.
    with_fork_report do |_home, fork_path, report|
      fork = report.fork.not_nil!
      {fork.carried, fork.outside}.should eq({3, 2})
      fork.line(File.basename(fork_path)).should eq("#{File.basename(fork_path)} - a fork of \"Plan\", 3 notes")
      fork.outside_line.should eq("the 2 notes outside the fork are not touched")
      Burl::Import::ForkSummary.note_count(1).should eq("1 note")
      Burl::Import::ForkSummary.outside_line(1).should eq("the 1 note outside the fork is not touched")
    end
  end

  it "names the fork in burl-backend report" do
    with_fork_report do |home, fork_path, report|
      printed = IO::Memory.new
      Burl::CLI.render_report(report, home.path, fork_path, printed)
      printed.to_s.should contain("#{File.basename(fork_path)} - a fork of \"Plan\", 3 notes")
      printed.to_s.should contain("the 2 notes outside the fork are not touched")
      printed.to_s.should_not contain(Burl::Import::ForkSummary::LINKED_UNIDENTIFIED)
    end
  end

  it "names the fork in burl_merge_report" do
    with_fork_report do |home, fork_path, _report|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(home.db), home)
      json = JSON.parse(tools.call("burl_merge_report", JSON.parse(%({"path":#{fork_path.to_json}}))))
      json["fork"]["line"].as_s.should eq("#{File.basename(fork_path)} - a fork of \"Plan\", 3 notes")
      json["fork"]["outside"].as_s.should eq("the 2 notes outside the fork are not touched")
      json["fork"]["linked"].should eq(JSON::Any.new(nil))
    end
  end

  it "says nothing about a fork for a whole-notebook copy" do
    with_test_db do |home|
      frs_seed(home)
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        report = home.import_report(copy_path)
        report.fork.should be_nil
        printed = IO::Memory.new
        Burl::CLI.render_report(report, home.path, copy_path, printed)
        printed.to_s.should_not contain("a fork of")
        tools = Burl::MCP::Tools.new(Burl::Notes.new(home.db), home)
        JSON.parse(tools.call("burl_merge_report", JSON.parse(%({"path":#{copy_path.to_json}}))))["fork"].should eq(JSON::Any.new(nil))
      end
    end
  end
end
