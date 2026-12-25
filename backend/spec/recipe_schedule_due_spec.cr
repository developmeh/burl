require "./spec_helper"

# Plan 430, slice 6 (ADR-0061): when a `Schedule:` line's latest occurrence was.
# Times are wall-clock and zone-less: `Time.utc` is only a carrier for the
# fields. 2026-11-26 is a Thursday. Each example says what was predicted.

private def at(y, mo, d, h = 0, mi = 0)
  Time.utc(y, mo, d, h, mi)
end

private def latest(text : String, now : Time) : String?
  rule = Burl::Recipe::Schedule::Rule.parse(text)
  rule.try(&.latest(now)).try { |t| Burl::Recipe::Schedule.stamp(t) }
end

describe Burl::Recipe::Schedule::Rule do
  # Predicted: a day starts at 00:00 of the local date, so any time that
  # day answers that day; the stamp has no zone.
  it "reads 'a day starts' as 00:00 of the date" do
    latest("a day starts", at(2026, 11, 26, 9, 12)).should eq("2026-11-26T00:00")
  end

  # Predicted: before today's 07:00 the latest is the previous weekday's;
  # on a Saturday it is Friday's; on or after 07:00 it is today's.
  it "finds the latest weekday occurrence" do
    latest("every weekday at 07:00", at(2026, 11, 26, 6, 0)).should eq("2026-11-25T07:00")
    latest("every weekday at 07:00", at(2026, 11, 26, 7, 0)).should eq("2026-11-26T07:00")
    latest("every weekday at 07:00", at(2026, 11, 28, 10, 0)).should eq("2026-11-27T07:00")
  end

  # Predicted: a named day, a weekend and a bare `every day` (00:00).
  it "finds the latest named-day, weekend and daily occurrence" do
    latest("every monday at 07:00", at(2026, 11, 26, 9, 0)).should eq("2026-11-23T07:00")
    latest("Every Weekend", at(2026, 11, 26, 9, 0)).should eq("2026-11-22T00:00")
    latest("every day", at(2026, 11, 26, 9, 0)).should eq("2026-11-26T00:00")
  end

  # Predicted: cron fields; a step, a day of month, and both day fields
  # restricted (either matches, as cron does: the 13th or a Friday).
  it "finds the latest cron occurrence" do
    latest(%(cron "0 7 * * 1-5"), at(2026, 11, 28, 10, 0)).should eq("2026-11-27T07:00")
    latest(%(cron "*/15 * * * *"), at(2026, 11, 26, 9, 12)).should eq("2026-11-26T09:00")
    latest(%(cron "30 8 1 * *"), at(2026, 11, 26, 9, 0)).should eq("2026-11-01T08:30")
    latest(%(cron "0 7 13 * 5"), at(2026, 11, 26, 9, 0)).should eq("2026-11-20T07:00")
    latest(%(cron "0 7 * * 7"), at(2026, 11, 26, 9, 0)).should eq("2026-11-22T07:00")
  end

  # Predicted: a line the linter would mark reads as no schedule at all.
  it "reads nothing from a line that is not a schedule" do
    latest("every fortnight", at(2026, 11, 26)).should be_nil
    latest("every monday at 7", at(2026, 11, 26)).should be_nil
    latest(%(cron "0 7 * *"), at(2026, 11, 26)).should be_nil
    latest("", at(2026, 11, 26)).should be_nil
  end

  # Predicted: a cron that never matches (31 February) is nil, not a hang.
  it "gives up on a cron that cannot match within a year" do
    latest(%(cron "0 0 31 2 *"), at(2026, 11, 26)).should be_nil
  end
end

describe "Burl::Recipe::Schedule.due_occurrence" do
  rule = Burl::Recipe::Schedule::Rule.parse("every weekday at 07:00").not_nil!
  none = ->(_s : String) { false }

  # Predicted: at 07:01 the 07:00 occurrence is due and on time; at 09:12
  # it is due and late; a stamp already recorded is not due again.
  it "names the latest occurrence, on time or late, until it is recorded" do
    d = Burl::Recipe::Schedule.due_occurrence(rule, false, at(2026, 11, 26, 7, 1), none, nil).not_nil!
    {d.scheduled_for, d.late, d.action}.should eq({"2026-11-26T07:00", false, Burl::Recipe::Schedule::Action::Run})
    d = Burl::Recipe::Schedule.due_occurrence(rule, false, at(2026, 11, 26, 9, 12), none, nil).not_nil!
    {d.late, d.action}.should eq({true, Burl::Recipe::Schedule::Action::Run})
    Burl::Recipe::Schedule.due_occurrence(rule, false, at(2026, 11, 26, 9, 12),
      ->(s : String) { s == "2026-11-26T07:00" }, nil).should be_nil
  end

  # Predicted: a week closed is ONE occurrence, the latest (Friday's), not
  # five; with the opt-out a late one is skipped, but an on-time one runs.
  it "takes only the latest missed occurrence, and skips it only when late" do
    d = Burl::Recipe::Schedule.due_occurrence(rule, false, at(2026, 12, 3, 9, 0), none, nil).not_nil!
    d.scheduled_for.should eq("2026-12-03T07:00")
    d = Burl::Recipe::Schedule.due_occurrence(rule, true, at(2026, 12, 3, 9, 0), none, nil).not_nil!
    {d.late, d.action}.should eq({true, Burl::Recipe::Schedule::Action::Skip})
    d = Burl::Recipe::Schedule.due_occurrence(rule, true, at(2026, 12, 3, 7, 1), none, nil).not_nil!
    {d.late, d.action}.should eq({false, Burl::Recipe::Schedule::Action::Run})
  end

  # Predicted: an occurrence before `since` (when this machine accepted
  # the recipe) is not due, so accepting at noon does not run this morning's.
  it "does not run an occurrence from before the recipe was accepted" do
    Burl::Recipe::Schedule.due_occurrence(rule, false, at(2026, 11, 26, 12, 0), none, at(2026, 11, 26, 11, 0)).should be_nil
    Burl::Recipe::Schedule.due_occurrence(rule, false, at(2026, 11, 26, 12, 0), none, at(2026, 11, 26, 6, 0)).should_not be_nil
  end
end

describe "Burl::Recipe::Schedule.parse_now" do
  # Predicted: `--now=` takes exactly the stamp's own form and no other,
  # so a script cannot pass a zoned time that two machines would read
  # differently; an impossible date is nil, not a rolled-over one.
  it "reads a zone-less stamp and nothing else" do
    Burl::Recipe::Schedule.parse_now("2026-11-26T07:05").should eq(Time.utc(2026, 11, 26, 7, 5))
    Burl::Recipe::Schedule.parse_now("2026-11-26T07:05Z").should be_nil
    Burl::Recipe::Schedule.parse_now("2026-11-26 07:05").should be_nil
    Burl::Recipe::Schedule.parse_now("2026-02-30T07:05").should be_nil
    Burl::Recipe::Schedule.parse_now("2026-11-26T24:00").should be_nil
    Burl::Recipe::Schedule.parse_now("").should be_nil
  end
end

describe "Burl::Recipe::Schedule.pending" do
  # Predicted: of three recipes (a schedule, none, an unaccepted one) only
  # the accepted scheduled one is pending; once any machine's record of
  # the occurrence exists it is not; and the next morning's occurrence is
  # pending again. The accepted_at floor is the real acceptance row's: a
  # recipe accepted just now is not due for an occurrence before now.
  it "lists accepted, scheduled, unrecorded recipes only" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      daily = notes.create(nil, "Daily", body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]", format: "recipe")
      plain = notes.create(nil, "Plain", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      notes.create(nil, "Waiting", body: "Recipe: r\n  Schedule: every day\n  Archive [[Inbox]]", format: "recipe")
      notes.create(nil, "Inbox")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(daily.id)
      acceptance.accept!(plain.id)
      log = Burl::Recipe::Schedule::MemoryRunLog.new
      # Accepted "now" in real time, so a clock far ahead has a due occurrence
      # after the floor.
      future = Time.utc(2099, 1, 5, 9, 0)
      list = Burl::Recipe::Schedule.pending(notes, acceptance, log, future)
      list.map(&.note.title).should eq(["Daily"])
      list[0].due.scheduled_for.should eq("2099-01-05T07:00")
      list[0].due.late.should be_true
      # Predicted: one fixed-column line per occurrence; a sentence when none.
      Burl::Recipe::Schedule.render_pending(list).should eq("2099-01-05T07:00  run   late     Daily\n")
      Burl::Recipe::Schedule.render_pending([] of Burl::Recipe::Schedule::Pending).should eq("nothing is due\n")
      log.add(Burl::Recipe::Schedule::RunRecord.new(daily.stable_id, "2099-01-05T07:00", "device-b", "ran", "x"))
      # Predicted: a record of an occurrence is a record of its date, for any time on it.
      log.recorded_on?(daily.stable_id, "2099-01-05").should be_true
      log.recorded_on?(daily.stable_id, "2099-01-06").should be_false
      Burl::Recipe::Schedule.pending(notes, acceptance, log, future).should be_empty
      Burl::Recipe::Schedule.pending(notes, acceptance, log, Time.utc(2099, 1, 6, 7, 1)).map(&.note.title).should eq(["Daily"])
      # A clock before the acceptance: the occurrence is older than the floor.
      Burl::Recipe::Schedule.pending(notes, acceptance, log, Time.utc(2000, 1, 1, 9, 0)).should be_empty
    end
  end
end

describe "Burl::Recipe::Schedule.status" do
  rule = Burl::Recipe::Schedule::Rule.parse("every weekday at 07:00").not_nil!
  record = ->(log : Burl::Recipe::Schedule::MemoryRunLog, day : String, outcome : String, ran_at : String) do
    log.add(Burl::Recipe::Schedule::RunRecord.new("rid", "#{day}T07:00", "me", outcome, ran_at))
  end
  status = ->(log : Burl::Recipe::Schedule::MemoryRunLog, now : Time) do
    Burl::Recipe::Schedule.status(rule, log, "rid", "me", now)
  end

  # Predicted: the four bar statuses of the approved frames, word for word
  # (Thu 2026-11-26), plus the unrecorded-and-due and the failed ones.
  it "says what the approved frames say" do
    log = Burl::Recipe::Schedule::MemoryRunLog.new
    record.call(log, "2026-11-25", "ran", "2026-11-25T07:00")
    status.call(log, at(2026, 11, 26, 6, 10)).should eq("next Thu 07:00 - not run yet")
    record.call(log, "2026-11-26", "ran", "2026-11-26T07:00")
    status.call(log, at(2026, 11, 26, 7, 1)).should eq("ran 07:00 - next Fri 07:00")
    late = Burl::Recipe::Schedule::MemoryRunLog.new
    record.call(late, "2026-11-26", "ran", "2026-11-26T09:12")
    status.call(late, at(2026, 11, 26, 9, 13)).should eq("ran 09:12, due 07:00 - next Fri 07:00")
    skipped = Burl::Recipe::Schedule::MemoryRunLog.new
    record.call(skipped, "2026-11-26", "skipped", "2026-11-26T09:12")
    status.call(skipped, at(2026, 11, 26, 9, 13)).should eq("missed 07:00, skipped - next Fri 07:00")
    failed = Burl::Recipe::Schedule::MemoryRunLog.new
    record.call(failed, "2026-11-26", "failed", "2026-11-26T07:00")
    status.call(failed, at(2026, 11, 26, 7, 1)).should eq("failed 07:00 - see history")
    status.call(Burl::Recipe::Schedule::MemoryRunLog.new, at(2026, 11, 26, 9, 0)).should eq("due 07:00 - not run yet")
    # Accepted this morning at 08:00: today's 07:00 is not due, the next is.
    Burl::Recipe::Schedule.status(rule, Burl::Recipe::Schedule::MemoryRunLog.new, "rid", "me",
      at(2026, 11, 26, 9, 0), at(2026, 11, 26, 8, 0)).should eq("next Fri 07:00 - not run yet")
  end

  # Predicted: next_after steps over the weekend, and a cron answers its own.
  it "finds the next occurrence" do
    rule.next_after(at(2026, 11, 27, 8, 0)).should eq(at(2026, 11, 30, 7, 0))
    Burl::Recipe::Schedule::Rule.parse(%(cron "*/15 * * * *")).not_nil!.next_after(at(2026, 11, 26, 9, 12)).should eq(at(2026, 11, 26, 9, 15))
  end
end

describe "Burl::Recipe::Schedule.history" do
  # Predicted: the rows of frame sched-5-history, word for word: newest
  # occurrence first; the same occurrence run on two machines is two rows;
  # skipped carries its reason, failed what it kept, a re-run "already done".
  it "lists every record as the schedule panel draws it" do
    log = Burl::Recipe::Schedule::MemoryRunLog.new
    add = ->(day : String, device : String, outcome : String, ran_at : String, detail : String) do
      log.add(Burl::Recipe::Schedule::RunRecord.new("rid", "#{day}T07:00", device, outcome, ran_at, detail))
    end
    add.call("2026-11-23", "me", "failed", "2026-11-23T07:00", %({"written": 1, "reason": "line 5: no such note"}))
    add.call("2026-11-24", "me", "skipped", "2026-11-24T09:00", "{}")
    add.call("2026-11-25", "me", "ran", "2026-11-25T07:00", %({"written": 2}))
    add.call("2026-11-25", "a3f9c1", "ran", "2026-11-25T07:03", %({"written": 0}))
    add.call("2026-11-26", "me", "ran", "2026-11-26T09:12", %({"written": 2}))
    rows = Burl::Recipe::Schedule.history(log, "rid", "me").map { |r| {r.occurrence, r.outcome, r.who, r.note} }
    rows.should eq([
      {"Thu 2026-11-26 07:00", "ran late 09:12", "this machine", "wrote 2 changes"},
      {"Wed 2026-11-25 07:00", "ran 07:00", "this machine", "wrote 2 changes"},
      {"Wed 2026-11-25 07:00", "ran 07:03", "another (a3f9)", "already done"},
      {"Tue 2026-11-24 07:00", "skipped", "this machine", "skip if missed"},
      {"Mon 2026-11-23 07:00", "failed", "this machine", "1 change kept"},
    ])
    # Predicted: the two sentences under the rows in frame sched-5, newest first.
    Burl::Recipe::Schedule.history_notes(Burl::Recipe::Schedule.history(log, "rid", "me")).should eq([
      "Wed 25 Nov: two machines ran one occurrence while apart: one occurrence, two records.",
      "Mon 23 Nov failed at line 5; what it wrote was kept; no automatic retry.",
    ])
  end
end

describe "the note of a skipped row in the history" do
  # Predicted: the reason as the row's `reason` has it, on one line and no
  # longer than the panel draws one.
  it "says its reason cleaned and cut" do
    log = Burl::Recipe::Schedule::MemoryRunLog.new
    detail = {"reason" => "one\u0007\ntwo" + "x" * 300}.to_json
    log.add(Burl::Recipe::Schedule::RunRecord.new("rid", "2026-11-24T07:00", "me", "skipped", "2026-11-24T07:00", detail))
    Burl::Recipe::Schedule.history(log, "rid", "me").map(&.note).should eq ["onetwo" + "x" * 194 + "..."]
  end
end
