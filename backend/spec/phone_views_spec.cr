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
