require "./spec_helper"

# Plan 430 RL3a: when a recipe's schedule is due, read by the library from
# the parsed note. The backend keeps the run records and asks this.
private def rule(text : String) : BurlRecipe::Schedule::Rule
  BurlRecipe::Schedule::Rule.parse(text) || raise "no rule: #{text}"
end

private def at(y, mo, d, h = 0, mi = 0) : Time
  Time.utc(y, mo, d, h, mi)
end

private NEVER = ->(_stamp : String) { false }

describe BurlRecipe::Schedule::Rule do
  it "reads each form of a Schedule: line, and nothing it would mark" do
    rule("a day starts").latest(at(2026, 12, 4, 9, 30)).should eq at(2026, 12, 4)
    # 2026-12-04 is a Friday; the last weekday 07:00 before Saturday noon.
    rule("every weekday at 07:00").latest(at(2026, 12, 5, 12)).should eq at(2026, 12, 4, 7)
    rule("every monday").next_after(at(2026, 12, 4)).should eq at(2026, 12, 7)
    rule("cron \"30 6 * * 1-5\"").next_after(at(2026, 12, 4, 7)).should eq at(2026, 12, 7, 6, 30)
    {"every fortnight", "every day at 7", "cron \"0 7 * *\"", "cron \"61 7 * * *\"", ""}.each do |bad|
      BurlRecipe::Schedule::Rule.parse(bad).should be_nil
    end
  end

  it "joins a cron's day of month and day of week as cron does" do
    # Either field restricted alone narrows; both restricted widen (OR).
    both = rule("cron \"0 9 1 * 1\"")
    both.next_after(at(2026, 12, 4)).should eq at(2026, 12, 7, 9) # a Monday
    both.next_after(at(2026, 12, 29)).should eq at(2027, 1, 1, 9) # the 1st, a Friday
  end
end

describe "BurlRecipe::Schedule due occurrences" do
  it "is due once, at the latest occurrence, and late after five minutes" do
    daily = rule("every day at 07:00")
    due = BurlRecipe::Schedule.due_occurrence(daily, false, at(2026, 12, 4, 7, 2), NEVER, nil).not_nil!
    {due.scheduled_for, due.late, due.action}.should eq({"2026-12-04T07:00", false, BurlRecipe::Schedule::Action::Run})
    late = BurlRecipe::Schedule.due_occurrence(daily, true, at(2026, 12, 4, 9), NEVER, nil).not_nil!
    {late.late, late.action}.should eq({true, BurlRecipe::Schedule::Action::Skip})
  end

  it "is not due when recorded, or from before the recipe was accepted" do
    daily = rule("every day at 07:00")
    recorded = ->(stamp : String) { stamp == "2026-12-04T07:00" }
    BurlRecipe::Schedule.due_occurrence(daily, false, at(2026, 12, 4, 8), recorded, nil).should be_nil
    BurlRecipe::Schedule.due_occurrence(daily, false, at(2026, 12, 4, 8), NEVER, at(2026, 12, 4, 7, 30)).should be_nil
  end

  it "reads --now as a stamp writes it, and nothing else" do
    BurlRecipe::Schedule.parse_now("2026-12-04T07:00").should eq at(2026, 12, 4, 7)
    BurlRecipe::Schedule.stamp(at(2026, 12, 4, 7)).should eq "2026-12-04T07:00"
    {"2026-02-30T07:00", "0000-01-05T07:00", "2026-12-04 07:00", "2026-12-04T24:00"}.each do |bad|
      BurlRecipe::Schedule.parse_now(bad).should be_nil
    end
  end
end

describe "BurlRecipe::Schedule read from a note" do
  it "takes the recipe's Schedule: line and its Skip if missed, as the linter reads them" do
    note = BurlRecipe::Parser.note("Recipe: R\n  Schedule: every day at 07:00\n  Skip if missed\n  Archive [[A]]")
    BurlRecipe::Schedule.rule_of(note).not_nil!.latest(at(2026, 12, 4, 8)).should eq at(2026, 12, 4, 7)
    BurlRecipe::Schedule.skip_if_missed?(note).should be_true
  end

  it "has no rule without a Schedule: line, or with one that does not read" do
    BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note("Recipe: R\n  Archive [[A]]")).should be_nil
    BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note("Recipe: R\n  Schedule: every fortnight")).should be_nil
  end

  it "reads a misplaced Schedule: line, which the linter marks but still takes as the schedule" do
    note = BurlRecipe::Parser.note("Recipe: R\n  Archive [[A]]\n  Schedule: a day starts")
    BurlRecipe::Schedule.rule_of(note).should_not be_nil
  end

  it "takes only the first block's lines: an Example's are not the recipe's schedule" do
    note = BurlRecipe::Parser.note("Recipe: R\n  Archive [[A]]\n\nExample: e\n  Schedule: a day starts")
    BurlRecipe::Schedule.rule_of(note).should be_nil
  end

  it "reads `skip if missed` in lower case as a step, as the linter does, so it skips nothing" do
    note = BurlRecipe::Parser.note("Recipe: R\n  Schedule: a day starts\n  skip if missed")
    BurlRecipe::Schedule.skip_if_missed?(note).should be_false
  end
end
