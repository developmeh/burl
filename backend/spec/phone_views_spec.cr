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
