require "./spec_helper"

# Plan 430, slice TRIGGER: what a person reads of a triggered recipe, with the
# recommended answers of REVIEW 2982 (footer apart, which waits for the
# own-recipe slice). Every `tw_` name is this file's own.

private def tw_change(kind : String, client : String? = nil, host : String = "studio-mac",
                      here : Bool = false, from : String? = nil) : Burl::Recipe::Trigger::Seen::Change
  writer = client ? Burl::Recipe::Trigger::Seen::Writer.new(client, "someone", host, here, from) : nil
  Burl::Recipe::Trigger::Seen::Change.new("n", kind, writer)
end

private def tw_line(change : Burl::Recipe::Trigger::Seen::Change, title : String? = "Roof", own : Bool = true) : String
  Burl::Recipe::Trigger::Words.change_line(title, change, own)
end

describe Burl::Recipe::Trigger::Words do
  it "says once for a recipe held after one run" do
    Burl::Recipe::Trigger::Words.held("2099-01-05", 1, "2099-01-05").should eq "held: ran once today"
  end

  it "says what changed and who holds the write" do
    tw_line(tw_change("added", "ui")).should eq %("Roof" added, from studio-mac)
    tw_line(tw_change("text", "ui", here: true)).should eq %("Roof" text changed, written here)
    tw_line(tw_change("added", "mcp")).should eq %("Roof" added, from an assistant on studio-mac)
    tw_line(tw_change("text", "import", from: "a1b2c3d4")).should eq %("Roof" text changed, from synced copy a1b2c3d4)
    tw_line(tw_change("name or place")).should eq %("Roof" renamed or moved, writer not recorded)
    tw_line(tw_change("removed"), title: nil).should eq "a deleted note removed, writer not recorded"
  end

  # What another computer's row calls "here" is that computer, not this one.
  it "does not say here for a row another computer made" do
    tw_line(tw_change("text", "ui", here: true), own: false).should eq %("Roof" text changed, from studio-mac)
  end

  it "cuts a long title, and a long computer name, after 40 characters" do
    tw_line(tw_change("removed"), title: "x" * 50).should eq %("#{"x" * 40}..." removed, writer not recorded)
    tw_line(tw_change("added", "ui", host: "h" * 50)).should eq %("Roof" added, from #{"h" * 40}...)
  end

  it "says why a held recipe is held, with the date once it is not today" do
    words = Burl::Recipe::Trigger::Words
    words.held("2026-12-23", 500, "2026-12-23").should eq "held: ran 500 times today"
    words.held("2026-12-23", 500, "2026-12-24").should eq "held: ran 500 times on Dec 23"
    words.runs("Trial").should eq "runs when notes under Trial change"
  end

  it "says at the accept that the recipe will also run by itself" do
    said = "It will also run by itself when a note under Trial changes."
    Burl::Recipe::Trigger::Words.accept("Trial").should eq said
  end

  # Note 2997: the numbers in force, written or default.
  it "says at the accept how long it waits and how often it may run" do
    {
      {15.seconds, 10.seconds, 500, "It waits 15 seconds after the last change, and runs at most once every 10 seconds, 500 times a day."},
      {200.milliseconds, 60.seconds, 20, "It waits 200 ms after the last change, and runs at most once every 60 seconds, 20 times a day."},
      {2.minutes, 1.hour, 20, "It waits 2 minutes after the last change, and runs at most once every hour, 20 times a day."},
      {1.second, 10.seconds, 1, "It waits 1 second after the last change, and runs at most once every 10 seconds, once a day."},
      {Time::Span.zero, 2.minutes, 500, "It does not wait after a change, and runs at most once every 2 minutes, 500 times a day."},
    }.each do |(wait, spacing, per_day, said)|
      Burl::Recipe::Trigger::Words.pace(wait, spacing, per_day).should eq [said]
    end
  end

  # burl-coordinator, 2026-12-24: a raised limit says the numbers once.
  it "says a raised limit once, in a sentence of its own after the wait" do
    usual = "burl's usual is once every 10 seconds, 500 times a day."
    any = BurlRecipe::Trigger::ANY_NUMBER
    {
      {1.second, any, "it may start every second, any number of times a day."},
      {10.seconds, 1000, "it may start every 10 seconds, 1000 times a day."},
      {2.seconds, 500, "it may start every 2 seconds, 500 times a day."},
      {1.minute, any, "it may start every 60 seconds, any number of times a day."},
      # A count the spacing never reaches is no daily limit.
      {10.seconds, 8640, "it may start every 10 seconds, any number of times a day."},
    }.each do |(spacing, per_day, may)|
      Burl::Recipe::Trigger::Words.pace(200.milliseconds, spacing, per_day).should eq [
        "It waits 200 ms after the last change.",
        "This recipe raises its limits: #{may} #{usual}",
      ]
    end
  end
end

describe "what is said when burl cannot tell, or will not run" do
  it "says it cannot tell whether a write under this computer's name was made here" do
    writer = Burl::Recipe::Trigger::Seen::Writer.new("ui", "me", "studio-mac", false, nil, unsure: true)
    change = Burl::Recipe::Trigger::Seen::Change.new("n", "text", writer)
    said = %("Roof" text changed, on a computer named studio-mac)
    tw_line(change).should eq said
  end

  it "says a watched note that is put away starts nothing" do
    words = Burl::Recipe::Trigger::Words
    words.put_away("Trial", "in Deleted").should eq "does not run: Trial is in Deleted"
    words.put_away("Trial", "archived").should eq "does not run: Trial is archived"
  end
end

# A row may have arrived by sync, so its reason is another computer's text.
describe "a row's reason read from the history" do
  it "keeps no more changes than burl lists, and no long field" do
    with_test_db do |db|
      log = Burl::Recipe::Trigger::RunLog.new(db.db)
      long = "x" * 5000
      writer = Burl::Recipe::Trigger::Seen::Writer.new(long, long, long, false, long)
      change = Burl::Recipe::Trigger::Seen::Change.new(long, long, writer)
      # A row of a triggered run is kept only when it wrote.
      detail = {written: 1, because: Burl::Recipe::Trigger::Seen::Because.new([change] * 50, Int32::MAX)}.to_json
      at = "trigger:2099-01-05T10:00:00"
      log.claim!("r", at, "device-a", "2099-01-05T10:00", "ab" * 32)
      log.record!(Burl::Recipe::Schedule::RunRecord.new("r", at, "device-a", "ran",
        "2099-01-05T10:00", detail), "ab" * 32)
      because = Burl::Recipe::Schedule.history(log, "r", "device-a").first.because.not_nil!
      because.changes.size.should eq Burl::Recipe::Trigger::BECAUSE_LISTED
      because.more.should eq 1_000_045
      first = because.changes.first
      said = first.writer.not_nil!
      [first.note, first.kind, said.client, said.author, said.host, said.from.to_s].max_of(&.size).should eq 100
    end
  end

  it "prints a fixed word for a kind burl does not write, and cuts where a copy came from" do
    tw_line(tw_change("y" * 90)).should eq %("Roof" changed, writer not recorded)
    said = %("Roof" text changed, from synced copy #{"a" * 40}...)
    tw_line(tw_change("text", "import", from: "a" * 90)).should eq said
  end
end
