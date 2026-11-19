require "./spec_helper"

# Plan 1507, SLICE DROID-PULL: home forgets a phone's fork once it has
# drained, so `published_copies` and the `fork:` pins stay bounded per
# phone (burl-coordinator's ruling, 2026-11-19, after NOTE 1574 measured one
# pin and one row left per sync). The phone retires the fork it last pulled
# when it asks for the next one. Only a fork Serve's route made is ever
# forgotten this way: it carries `Fork::SERVED_REASON` on its pin. A fork a
# person made is refused, drained or not.

private def served_pins(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM merkle_roots WHERE name LIKE 'fork:%' AND reason = :r",
    Burl::Fork::SERVED_REASON).as(Int64)
end

private def drained_rows(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM published_copies WHERE consumed_at IS NOT NULL").as(Int64)
end

private def pin?(db : Burl::Database, copy_id : String) : Bool
  !db.db.query_one?("SELECT 1 FROM merkle_roots WHERE name = :n", "fork:#{copy_id}", as: Int64).nil?
end

private def row?(db : Burl::Database, copy_id : String) : Bool
  !db.db.query_one?("SELECT 1 FROM published_copies WHERE copy_id = :c", copy_id, as: Int64).nil?
end

# Home with an "Active" subtree a phone holds, and a note outside it.
private def with_home(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Question", body: "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n")
    notes.create(nil, "Outside", body: "Not on the phone.")
    home.save
    yield home, active.id
  end
end

# The phone's side of one sync: in the fork it holds, a line changes
# without the note growing (an answer ticks a box), then home drains it.
private def answer_and_drain(home : Burl::Database, copy_path : String, round : Int32) : Nil
  copy = Burl::Database.open(copy_path)
  begin
    notes = Burl::Notes.new(copy.db)
    question = notes.all.find { |n| n.title == "Question" }.not_nil!
    body = round.even? ? question.body.sub("- [ ] Yes", "- [x] Yes") : question.body.sub("- [x] Yes", "- [ ] Yes")
    notes.set_body(question.id, body)
    copy.save
  ensure
    copy.close
  end
  home.import_from!(copy_path).conflict_count.should eq(0)
end

describe "Burl::Fork.retire! (plan 1507, DROID-PULL)" do
  it "after N syncs, home holds only the phone's current fork: no drained served fork is left" do
    with_home do |home, active|
      with_scratch_path(".forks") do |dir|
        Dir.mkdir_p(dir)
        current : String? = nil
        12.times do |round|
          # Pull: the next fork, retiring the one the last sync drained.
          if previous = current
            Burl::Fork.retire!(home, previous).should eq(Burl::Fork::Retired::Forgotten)
          end
          path = File.join(dir, "fork-#{round}.burl")
          current = Burl::Fork.write!(home, active, path, reason: Burl::Fork::SERVED_REASON).copy_id
          # Send: the phone's answer drains home.
          answer_and_drain(home, path, round)
        end
        # The last fork has drained and is the phone's current copy: it is
        # retired by the next pull. So at most one served fork, and it is
        # that one.
        served_pins(home).should eq(1)
        pin?(home, current.not_nil!).should be_true
        Burl::Fork.retire!(home, current.not_nil!).should eq(Burl::Fork::Retired::Forgotten)
        served_pins(home).should eq(0)
        drained_rows(home).should eq(0)
      end
    end
  end

  it "refuses a fork a person made, drained or not, and leaves its pin and row" do
    with_home do |home, active|
      with_scratch_path(".fork") do |path|
        desktop = Burl::Fork.write!(home, active, path).copy_id # no reason: a person's fork
        answer_and_drain(home, path, 0)
        drained_rows(home).should eq(1)
        Burl::Fork.retire!(home, desktop).should eq(Burl::Fork::Retired::NotServed)
        pin?(home, desktop).should be_true
        row?(home, desktop).should be_true
      end
    end
  end

  it "refuses a served fork that has not drained yet, and leaves it" do
    with_home do |home, active|
      with_scratch_path(".fork") do |path|
        served = Burl::Fork.write!(home, active, path, reason: Burl::Fork::SERVED_REASON).copy_id
        Burl::Fork.retire!(home, served).should eq(Burl::Fork::Retired::NotDrained)
        pin?(home, served).should be_true
        row?(home, served).should be_true
      end
    end
  end

  it "says so for a copy id home does not know" do
    with_home do |home, _active|
      Burl::Fork.retire!(home, "0" * 32).should eq(Burl::Fork::Retired::Unknown)
    end
  end

  it "keeps a served fork's reason when the same pin is written again without one" do
    with_home do |home, active|
      with_scratch_path(".fork") do |path|
        served = Burl::Fork.write!(home, active, path, reason: Burl::Fork::SERVED_REASON)
        home.merkle.pin!("fork:#{served.copy_id}", served.root)
        served_pins(home).should eq(1)
      end
    end
  end
end
