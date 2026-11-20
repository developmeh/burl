require "./spec_helper"

# A fork numbers its notes afresh (`Fork.copy_note`), so it records each
# carried note's id at home in a copy-local file setting, `home_ids`
# (burl-coordinator, 2026-11-19, a mechanic under Paul's "a way to search
# for a note by id", plan 1507 DROID-SCREENS, note 1564). Three things are
# asserted, as ruled: a fork carries home's ids; the setting never reaches
# home on a drain, beside a control showing a key that is not copy-local
# does; and Save As carries it.

private def with_home_ids_fork(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    # Notes made before the forked ones, so home's ids and the fork's
    # cannot coincide by luck: the fork starts numbering at 1.
    3.times { |i| notes.create(nil, "Before #{i}", body: "") }
    plan = notes.create(nil, "Plan", body: "See [[Elsewhere]].")
    child = notes.create(plan.id, "Child", body: "")
    elsewhere = notes.create(nil, "Elsewhere", body: "Linked from the plan.")
    home.save
    with_scratch_path do |fork_path|
      Burl::Fork.write!(home, plan.id, fork_path)
      fork = Burl::Database.open(fork_path)
      begin
        yield home, fork, fork_path, {plan, child, elsewhere}
      ensure
        fork.close
      end
    end
  end
end

describe "a fork's home_ids (plan 1507, DROID-SCREENS)" do
  it "carries every carried note's id at home, linked notes included, which the fork's own ids are not" do
    with_home_ids_fork do |_home, fork, _path, (plan, child, elsewhere)|
      ids = Burl::Fork.home_ids(fork)
      ids.should eq({plan.stable_id => plan.id, child.stable_id => child.id, elsewhere.stable_id => elsewhere.id})
      fork_notes = Burl::Notes.new(fork.db)
      own = fork_notes.resolve_stable_id(plan.stable_id).not_nil!
      own.should_not eq(plan.id)
    end
  end

  it "never reaches home on a drain, while a key that is not copy-local does" do
    with_home_ids_fork do |home, fork, fork_path, _|
      # The control: a portable key outside COPY_LOCAL_KEYS, pinned in the
      # fork, is carried home by the same drain.
      Burl::FileSettings.new(fork.db, fork.merkle).set!("font_size", "21")
      fork.save
      result = home.import_from!(fork_path)
      home_settings = Burl::FileSettings.new(home.db, home.merkle)
      home_settings.get("font_size").should eq("21")
      result.settings_carried.should be > 0
      home_settings.get("home_ids").should be_nil
      Burl::Fork.home_ids(home).should be_empty
    end
  end

  # The example above passes without the copy-local rule: the fork's base
  # already holds home_ids, so the merge sees the fork unchanged and keeps
  # home's (none). Only a fork whose home_ids moved since its base reaches
  # the rule, as m4 (home_ids dropped from COPY_LOCAL_KEYS) showed.
  it "never reaches home on a drain even when the fork's home_ids changed since its base" do
    with_home_ids_fork do |home, fork, fork_path, _|
      Burl::FileSettings.new(fork.db, fork.merkle).set!("home_ids", %({"changed": 7}))
      fork.save
      Burl::Fork.home_ids(fork).should eq({"changed" => 7_i64})
      home.import_from!(fork_path)
      Burl::FileSettings.new(home.db, home.merkle).get("home_ids").should be_nil
      Burl::Fork.home_ids(home).should be_empty
    end
  end

  it "is carried by Save As of the fork" do
    with_home_ids_fork do |_home, fork, _path, _|
      with_scratch_path do |copy_path|
        fork.save_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::Fork.home_ids(copy).should eq(Burl::Fork.home_ids(fork))
          Burl::Fork.home_ids(copy).should_not be_empty
        ensure
          copy.close
        end
      end
    end
  end

  it "is empty on home, whose ids are its own" do
    with_home_ids_fork do |home, _fork, _path, _|
      Burl::Fork.home_ids(home).should be_empty
    end
  end

  it "reads as empty when the value does not parse, rather than failing" do
    with_home_ids_fork do |_home, fork, _path, _|
      Burl::FileSettings.new(fork.db, fork.merkle).set!("home_ids", "not json")
      Burl::Fork.home_ids(fork).should be_empty
    end
  end
end
