require "./spec_helper"
require "../src/burl/phone_views"

# Plan 1507, SLICE DROID-SCREENS: what the phone's own screens read from
# its copy. The copy here is a real fork written by `Fork.write!`, which
# is what a phone pull hands over (DROID-PULL), so these read the row a
# phone actually holds.

private def with_fork_engine(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    home.save
    with_scratch_path do |fork_path|
      Burl::Fork.write!(home, active.id, fork_path)
      engine = Burl::PhoneEngine.new(Burl::Database.open(fork_path))
      begin
        yield engine, home
      ensure
        engine.close
      end
    end
  end
end

describe "Burl::PhoneEngine#held (plan 1507, DROID-SCREENS: the chip's age)" do
  it "reads the fork's copy id and the time home made it off the copy's own row" do
    before = Time.utc - 1.second
    with_fork_engine do |engine, home|
      after = Time.utc + 1.second
      held = engine.held.should_not be_nil
      # The same id home recorded for the fork, so it is the copy's row
      # and not some other one.
      home_ids = home.db.query_all("SELECT copy_id FROM published_copies WHERE is_copy = 0", as: String)
      home_ids.should eq([held.copy_id])
      (before..after).includes?(held.pulled_at).should be_true
    end
  end

  it "reads the stamped time, not the clock" do
    with_fork_engine do |engine, _|
      engine.db.db.exec("UPDATE published_copies SET created_at = '2026-11-18T14:22:05.250Z' WHERE is_copy = 1")
      engine.held.should_not be_nil
      engine.held.not_nil!.pulled_at.should eq(Time.utc(2026, 11, 18, 14, 22, 5, nanosecond: 250_000_000))
    end
  end

  it "is nil for a copy that is not a fork" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Put here by hand", body: "")
      Burl::PhoneEngine.new(db).held.should be_nil
    end
  end
end

describe "Burl::PhoneEngine#tree (plan 1507, DROID-SCREENS: the tree drawer)" do
  it "lists parents before children, siblings in sort order, with each note's own open questions" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work", body: "")
      plans = notes.create(work.id, "Plans", body: "")
      review = notes.create(plans.id, "REVIEW", body: "## One? {single}\n\n- [ ] A\n- [ ] B\n\n## Two? {single}\n\n- [ ] A\n- [ ] B\n")
      notes.create(plans.id, "Answered", body: "## Done? {single}\n\n- [x] A\n- [ ] B\n")
      notes.create(plans.id, "Closed", body: "## Gone? {single stale}\n\n- [ ] A\n- [ ] B\n")
      notes.create(nil, "Product", body: "")
      rows = Burl::PhoneEngine.new(db).tree
      rows.map(&.title).should eq(["Work", "Plans", "REVIEW", "Answered", "Closed", "Product"])
      rows.map(&.parent_id).should eq([nil, work.id, plans.id, plans.id, plans.id, nil])
      rows.to_h { |r| {r.title, r.open} }.should eq(
        {"Work" => 0, "Plans" => 0, "REVIEW" => 2, "Answered" => 0, "Closed" => 0, "Product" => 0})
      rows.find! { |r| r.title == "REVIEW" }.stable_id.should eq(review.stable_id)
    end
  end

  it "follows sort_key, not creation order" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      first = notes.create(nil, "Made first", body: "")
      notes.create(nil, "Made second", body: "")
      db.db.exec("UPDATE notes SET sort_key = 'zzzz' WHERE id = ?", first.id)
      Burl::PhoneEngine.new(db).tree.map(&.title).should eq(["Made second", "Made first"])
    end
  end

  # A legacy or merged file can flag a folder without its children. The
  # desktop's bell reads each note's own flag, so the bar's pill and the
  # sheet must both count the child (DROID-BADGE).
  it "gives the pill the sheet's count, a live note under a flagged one included" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      folder = notes.create(nil, "Flagged alone", body: "")
      notes.create(folder.id, "Live under it", body: "## Still open? {single}\n\n- [ ] A\n- [ ] B\n")
      notes.set_archived(folder.id, true)
      engine = Burl::PhoneEngine.new(db)
      engine.bell.sum(&.questions.size).should eq(1)
      engine.open_total.should eq(1)
    end
  end

  it "leaves out an archived note and every live note under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      gone = notes.create(nil, "Archived", body: "")
      notes.create(gone.id, "Under it", body: "## Still open? {single}\n\n- [ ] A\n- [ ] B\n")
      notes.create(nil, "Kept", body: "")
      # Set directly, so the live child under an archived parent is the
      # state under test whatever Archive.archive! cascades.
      db.db.exec("UPDATE notes SET archived = 1 WHERE id = ?", gone.id)
      Burl::PhoneEngine.new(db).tree.map(&.title).should eq(["Kept"])
    end
  end

  it "makes the fork's top note a root, on a real fork" do
    with_fork_engine do |engine, _|
      rows = engine.tree
      rows.map(&.title).should eq(["Active", "Question"])
      rows.first.parent_id.should be_nil
      rows.last.parent_id.should eq(rows.first.id)
      rows.last.open.should eq(1)
    end
  end
end

describe "Burl::PhoneEngine#tree's pages" do
  it "names each note's published page as publish writes it" do
    with_fork_engine do |engine, _|
      with_scratch_path(".pages") do |dir|
        engine.publish(dir)
        rows = engine.tree
        rows.size.should eq(2)
        rows.each { |r| File.exists?(File.join(dir, r.page)).should be_true }
        rows.map(&.page).uniq.size.should eq(2)
      end
    end
  end
end

describe "Burl::PhoneEngine#land (plan 1507, DROID-SCREENS: burl links)" do
  body = "Intro line.\n\n## First? {single}\n\n- [ ] A\n- [ ] B\n\nBetween.\n\n## Second? {single}\n\n- [ ] Yes\n- [ ] No\n\nAfter."

  it "lands on the note, the line, and the question holding it" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "REVIEW", body: body)
      blocks = Burl::Notes.new(db.db).blocks.of(note.id)
      engine = Burl::PhoneEngine.new(db)
      sid_of = ->(text : String) { blocks.find! { |b| b.text == text }.stable_id.not_nil! }

      heading = engine.land(note.stable_id, sid_of.call("## Second? {single}")).should_not be_nil
      heading.note_id.should eq(note.id)
      heading.title.should eq("REVIEW")
      heading.line.should eq(9)
      heading.question.should eq(1)
      heading.text.should eq("## Second? {single}")

      # An option line is inside its question.
      engine.land(note.stable_id, sid_of.call("- [ ] B")).not_nil!.question.should eq(0)
      # A paragraph between questions is in none; the page finds it by text.
      between = engine.land(note.stable_id, sid_of.call("Between.")).not_nil!
      between.question.should be_nil
      between.text.should eq("Between.")
      engine.land(note.stable_id, sid_of.call("After.")).not_nil!.question.should be_nil
    end
  end

  it "lands on the note alone for a link with no line, or a line the note no longer has" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "REVIEW", body: body)
      engine = Burl::PhoneEngine.new(db)
      engine.land(note.stable_id).not_nil!.line.should be_nil
      gone = engine.land(note.stable_id, "01a1ffffffffffffffffffffffffffff").not_nil!
      gone.line.should be_nil
      gone.question.should be_nil
    end
  end

  it "is nil for a note the copy does not hold" do
    with_fork_engine do |engine, home|
      outside = Burl::Notes.new(home.db).create(nil, "Outside", body: "Not forked.")
      engine.land(outside.stable_id).should be_nil
      engine.land(engine.tree.first.stable_id).should_not be_nil
    end
  end
end

# Plan 1507, LINKALL: a burl link opens in whichever notebook on the phone
# holds the note, so the app asks each copy without opening it. `holds_at`
# reads the file on a connection of its own, as `pending_at` does, so a
# copy the engine has open is left alone.
describe "Burl::PhoneEngine.holds_at (plan 1507, LINKALL: which copy holds a linked note)" do
  it "is true for a note the copy holds and false for one it does not, while the copy is open" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      active = notes.create(nil, "Active", body: "The subtree the phone holds.")
      outside = notes.create(nil, "Outside", body: "Not forked.")
      home.save
      with_scratch_path do |path|
        Burl::Fork.write!(home, active.id, path)
        engine = Burl::PhoneEngine.new(Burl::Database.open(path))
        begin
          Burl::PhoneEngine.holds_at(path, engine.tree.first.stable_id).should be_true
          Burl::PhoneEngine.holds_at(path, outside.stable_id).should be_false
          Burl::PhoneEngine.holds_at(path, "01a1ffffffffffffffffffffffffffff").should be_false
        ensure
          engine.close
        end
      end
    end
  end

  it "is false for a path with no copy, and creates nothing there" do
    with_scratch_path do |missing|
      Burl::PhoneEngine.holds_at(missing, "01a1ffffffffffffffffffffffffffff").should be_false
      File.exists?(missing).should be_false
    end
  end
end

describe "Burl::PhoneEngine#tree's home ids (search by id)" do
  it "gives each row of a fork its id at home, not the fork's own" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      3.times { |i| notes.create(nil, "Before #{i}", body: "") }
      plan = notes.create(nil, "Plan", body: "")
      child = notes.create(plan.id, "Child", body: "")
      home.save
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, plan.id, fork_path)
        engine = Burl::PhoneEngine.new(Burl::Database.open(fork_path))
        begin
          rows = engine.tree
          rows.map { |r| {r.title, r.home_id} }.should eq([{"Plan", plan.id}, {"Child", child.id}])
          rows.first.id.should_not eq(plan.id)
        ensure
          engine.close
        end
      end
    end
  end

  it "gives a copy with no home_ids its own ids, which are home's" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "At home", body: "")
      Burl::PhoneEngine.new(db).tree.first.home_id.should eq(note.id)
    end
  end
end

describe "Burl::PhoneEngine#bell (plan 1507, DROID-SCREENS: the bell, asked on 1564)" do
  it "lists each note's open questions with the line a tap lands on, the newest note first" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work", body: "")
      older = notes.create(work.id, "Older review",
        body: "Intro.\n\n## Shipped? {single}\n\n- [x] Yes\n- [ ] No\n\n## Which way? {multi}\n\n- [ ] Left\n- [ ] Right\n- [ ] Other: ___\n")
      newer = notes.create(work.id, "Newer review", body: "## Now? {single}\n\n- [ ] Yes\n- [ ] No\n")
      notes.create(work.id, "Closed", body: "## Gone? {single stale}\n\n- [ ] A\n- [ ] B\n")
      db.db.exec("UPDATE notes SET updated_at = '2026-11-18T10:00:00.000Z' WHERE id = ?", older.id)
      db.db.exec("UPDATE notes SET updated_at = '2026-11-19T10:00:00.000Z' WHERE id = ?", newer.id)

      asked = Burl::PhoneEngine.new(db).bell
      asked.map(&.title).should eq(["Newer review", "Older review"])
      asked.last.path.should eq(["Work"])
      asked.last.note_sid.should eq(older.stable_id)

      # The answered question is not listed; the open one is, by its heading.
      which = asked.last.questions.should_not be_empty
      which.map(&.title).should eq(["Which way?"])
      which.first.kind.should eq("multi")
      which.first.options.should eq(3)
      heading_sid = notes.blocks.of(older.id).find! { |b| b.text == "## Which way? {multi}" }.stable_id
      which.first.line_sid.should eq(heading_sid)

      # And that line lands on the question's card, as a burl link would.
      landing = Burl::PhoneEngine.new(db).land(older.stable_id, which.first.line_sid).not_nil!
      landing.question.should eq(1)
    end
  end

  it "is empty when nothing is open" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Answered", body: "## Done? {single}\n\n- [x] A\n- [ ] B\n")
      Burl::PhoneEngine.new(db).bell.should be_empty
    end
  end
end

describe "Burl::PhoneEngine#bell's home ids (the sheet's path line, REVIEW 1588 §5 B)" do
  it "gives each note of a fork its id at home, not the fork's own" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      3.times { |i| notes.create(nil, "Before #{i}", body: "") }
      plan = notes.create(nil, "Plan", body: "")
      review = notes.create(plan.id, "Review", body: "## Now? {single}\n\n- [ ] Yes\n- [ ] No\n")
      home.save
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, plan.id, fork_path)
        engine = Burl::PhoneEngine.new(Burl::Database.open(fork_path))
        begin
          asked = engine.bell
          asked.map { |a| {a.title, a.home_id} }.should eq([{"Review", review.id}])
          engine.tree.find! { |r| r.title == "Review" }.id.should_not eq(review.id) # the fixture: ids differ
        ensure
          engine.close
        end
      end
    end
  end
end

describe "Burl::PhoneEngine#tree's updated_at (the sync snackbar's \"See what\", REVIEW 1588 §6 B)" do
  it "carries each note's stored stamp, which a body write moves and leaves the others' alone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "A", body: "one")
      b = notes.create(nil, "B", body: "two")
      db.db.exec("UPDATE notes SET updated_at = '2026-11-18T10:00:00.000Z'")
      engine = Burl::PhoneEngine.new(db)
      before = engine.tree.to_h { |r| {r.title, r.updated_at} }
      before.should eq({"A" => "2026-11-18T10:00:00.000Z", "B" => "2026-11-18T10:00:00.000Z"})
      notes.set_body(a.id, "one, changed")
      after = engine.tree.to_h { |r| {r.title, r.updated_at} }
      after["A"].should_not eq(before["A"])
      after["B"].should eq(before["B"])
      notes.find(b.id).not_nil!.updated_at.should eq(after["B"])
    end
  end
end

describe "Burl::PhoneEngine#questions (the answer sheet, REVIEW 1588 §4 B)" do
  it "lists a note's open questions in body order, by the index Engine.answer takes, with each choice" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      body = "## Done? {single}\n\n- [x] A\n- [ ] B\n\n" \
             "## Gone? {single stale}\n\n- [ ] C\n- [ ] D\n\n" \
             "## Which? {multi}\n\n- [ ] (Recommended) Left. Cost: none.\n- [ ] Right\n- [ ] Other: ___\n\n" \
             "## Name? {single}\n\n- [ ] Other: ___\n- [ ] Plain\n"
      note = notes.create(nil, "Review", body: body)
      open = Burl::PhoneEngine.new(db).questions(note.id)
      # Answered and stale questions are left out; the index is the
      # question's place among all of the note's, as `#answer` counts.
      open.map { |q| {q.index, q.title, q.kind} }.should eq([{2, "Which?", "multi"}, {3, "Name?", "single"}])
      which = open.first
      which.choices.map { |c| {c.text, c.checked, c.field, c.label} }.should eq([
        {"(Recommended) Left. Cost: none.", false, false, nil},
        {"Right", false, false, nil},
        {"Other: ___", false, true, "Other: "},
      ])
      heading = notes.blocks.of(note.id).find! { |b| b.text == "## Which? {multi}" }.stable_id
      which.line_sid.should eq(heading)
    end
  end

  it "is empty for a note with nothing open, and for a note not in the copy" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Answered", body: "## Done? {single}\n\n- [x] A\n- [ ] B\n")
      engine = Burl::PhoneEngine.new(db)
      engine.questions(note.id).should be_empty
      engine.questions(999_999_i64).should be_empty
    end
  end
end

describe "Burl::PhoneEngine#every_question" do
  it "lists answered and stale questions too, with their words and places" do
    with_test_db do |db|
      body = "## Done? {single}\n\n- [x] A\n- [ ] B\n\n## Gone? {single stale}\n\n- [ ] C\n\n## Open? {multi}\n\n- [ ] D\n"
      note = Burl::Notes.new(db.db).create(nil, "Review", body: body)
      engine = Burl::PhoneEngine.new(db)
      engine.questions(note.id).map(&.index).should eq([2])
      all = engine.every_question(note.id)
      all.map { |q| {q.index, q.title, q.choices.map(&.text)} }.should eq([
        {0, "Done?", ["A", "B"]}, {1, "Gone?", ["C"]}, {2, "Open?", ["D"]},
      ])
      engine.every_question(999_999_i64).should be_empty
    end
  end
end
