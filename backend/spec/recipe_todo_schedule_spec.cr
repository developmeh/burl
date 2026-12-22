require "./spec_helper"

# Plan 430 slice 6 (ADR-0061): a todo.txt line with due: that links an
# accepted recipe. Each example says what was predicted.

private def ts_setup(writer : Burl::Attribution::Writer? = nil, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db, writer: writer)
    recipe = notes.create(nil, "Tidy", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
    inbox = notes.create(nil, "Inbox")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    acceptance.accept!(recipe.id)
    log = Burl::Recipe::Schedule::TableRunLog.new(db.db)
    yield notes, recipe, inbox, acceptance, log, db.db
  end
end

private def ts_body(notes, note)
  notes.find(note.id).not_nil!.body
end

describe Burl::Recipe::TodoSchedule do
  # Predicted: the line comes back ticked with today's date, exactly one
  # next line is appended 1 day on, the recipe ran once for the due date
  # (the inbox is archived), and a second pass changes nothing.
  it "runs the recipe, ticks the line, and writes exactly one next line" do
    ts_setup do |notes, recipe, inbox, acceptance, log|
      todo = notes.create(nil, "Todo", body: "Call Mom\nRun [[Tidy]] due:2099-01-05 rec:1d", format: "todotxt")
      spec_typed!(notes, acceptance, todo.id)
      done = Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), "device-a")
      done.map { |d| {d.title, d.scheduled_for, d.outcome} }.should eq([{"Tidy", "2099-01-05T00:00", "ran"}])
      notes.find(inbox.id).not_nil!.archived?.should be_true
      lines = ts_body(notes, todo).split('\n')
      lines.size.should eq(3)
      lines[0].should eq("Call Mom")
      lines[1].should start_with("x 2099-01-05 ")
      lines[1].should contain("[[Tidy]] due:2099-01-05 rec:1d")
      lines[2].should eq("Run [[Tidy]] due:2099-01-06 rec:1d")
      before = ts_body(notes, todo)
      Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 1), "device-a").should be_empty
      ts_body(notes, todo).should eq(before)
    end
  end

  # Predicted (epic RECIPES 2): the tick and the next line are the recipe's
  # writes, as its steps are, and not the person's whose window it is.
  it "ticks the line and writes the next one in the recipe's name" do
    person = Burl::Attribution::Writer.new("paul", "ui", Burl::Attribution.host)
    ts_setup(person) do |notes, _, _, acceptance, log, db|
      todo = notes.create(nil, "Todo", body: "Run [[Tidy]] due:2099-01-05 rec:1d", format: "todotxt")
      spec_typed!(notes, acceptance, todo.id)
      before = Burl::Attribution.last_write(db)
      Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), "device-a")
      ts_body(notes, todo).split('\n').size.should eq(2)
      db.query_all("SELECT author, client FROM attribution_writes WHERE rowid > ?", before, as: {String, String}).uniq!.should eq([{"recipe Tidy", "mcp"}])
      notes.writer.should eq(person)
    end
  end

  # Predicted: a line with no rec: is ticked and gets no next line; a line
  # not yet due, one already ticked, one linking an unaccepted recipe, and
  # one with no due: are left alone.
  it "leaves every other line alone, and a non-recurring line gets no next line" do
    ts_setup do |notes, recipe, _, acceptance, log|
      notes.create(nil, "Other", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      todo = notes.create(nil, "Todo", body: [
        "Run [[Tidy]] due:2099-01-05",
        "Run [[Tidy]] due:2099-02-01 rec:1d",
        "x 2099-01-01 Run [[Tidy]] due:2099-01-01 rec:1d",
        "Run [[Other]] due:2099-01-05",
        "Run [[Tidy]] sometime",
      ].join('\n'), format: "todotxt")
      spec_typed!(notes, acceptance, todo.id)
      Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), "device-a")
      lines = ts_body(notes, todo).split('\n')
      lines.size.should eq(5)
      lines[0].should start_with("x 2099-01-05 ")
      lines[1..].should eq([
        "Run [[Tidy]] due:2099-02-01 rec:1d",
        "x 2099-01-01 Run [[Tidy]] due:2099-01-01 rec:1d",
        "Run [[Other]] due:2099-01-05",
        "Run [[Tidy]] sometime",
      ])
    end
  end

  # Plan 430 backlog, "a due todo.txt tick is skipped silently on a note
  # with no block rows". A note put in by plain SQL (a render seed, a
  # hand-made import) has a body and no block rows. Predicted before the
  # fix: the recipe runs, but the tick answers Stale and the line is
  # neither ticked nor followed by a next line.
  #
  # Such a line has no id to keep a record under, so it waits (REVIEW 2894)
  # until the note is saved, which gives its lines ids.
  it "leaves a due line on a note with no block rows waiting, and runs it once it has an id and a record" do
    ts_setup do |notes, _, inbox, acceptance, log, db|
      db.exec("INSERT INTO notes (parent_id, sort_key, title, body, stable_id, format) " \
              "VALUES (NULL, 'Z', 'Seeded', ?, 'seeded-no-blocks', 'todotxt')",
        "Call Mom\nRun [[Tidy]] due:2099-01-05 rec:1d")
      seeded = notes.all.find { |n| n.title == "Seeded" }.not_nil!
      notes.blocks.of(seeded.id).should be_empty
      Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), "device-a").should be_empty
      notes.blocks.replace_all(seeded.id, seeded.body)
      spec_typed!(notes, acceptance, seeded.id)
      done = Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), "device-a")
      done.size.should eq(1)
      notes.find(inbox.id).not_nil!.archived?.should be_true
      lines = ts_body(notes, seeded).split('\n')
      lines.size.should eq(3)
      lines[0].should eq("Call Mom")
      lines[1].should start_with("x 2099-01-05 ")
      lines[2].should eq("Run [[Tidy]] due:2099-01-06 rec:1d")
    end
  end

  # Predicted: a recipe also scheduled by a When occurrence that day has a
  # record for the date, so it is not run again, but the line is still
  # ticked; a next line that already exists is not written twice; rec:
  # forms: +1w counts from the due date, 1m from today, 2b skips a weekend.
  it "shares the day's run identity, never writes a next line twice, and reads rec: forms" do
    ts_setup do |notes, recipe, inbox, acceptance, log|
      log.record!(Burl::Recipe::Schedule::RunRecord.new(recipe.stable_id, "2099-01-05T07:00", "device-b", "ran", "x"), acceptance.hash_of(recipe.body))
      todo = notes.create(nil, "Todo", body: "Run [[Tidy]] due:2099-01-05 rec:1d\nRun [[Tidy]] due:2099-01-06 rec:1d", format: "todotxt")
      spec_typed!(notes, acceptance, todo.id)
      done = Burl::Recipe::TodoSchedule.run_due!(notes, acceptance, log, Time.utc(2099, 1, 5, 9, 0), "device-a")
      done.should be_empty
      notes.find(inbox.id).not_nil!.archived?.should be_false
      lines = ts_body(notes, todo).split('\n')
      lines.size.should eq(2)
      lines[0].should start_with("x 2099-01-05 ")
      Burl::Recipe::TodoSchedule.next_due("t due:2099-01-05 rec:+1w", "2099-01-05", "2099-01-09").should eq("2099-01-12")
      Burl::Recipe::TodoSchedule.next_due("t due:2099-01-05 rec:1w", "2099-01-05", "2099-01-09").should eq("2099-01-16")
      Burl::Recipe::TodoSchedule.next_due("t rec:1m", "2099-01-31", "2099-01-05").should eq("2099-02-05")
      Burl::Recipe::TodoSchedule.next_due("t rec:2b", "2099-01-08", "2099-01-08").should eq("2099-01-12")
      Burl::Recipe::TodoSchedule.next_due("t due:2099-01-05", "2099-01-05", "2099-01-05").should be_nil
    end
  end
end
