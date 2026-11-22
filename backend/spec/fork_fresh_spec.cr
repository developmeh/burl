require "./spec_helper"

# Plan 1507, F5-B, option D (note 1652; Paul: "why can't the home and phone
# just exchange their hash tables"). `Fork::Fresh.of_home` (home's live
# tables) and `Fork::Fresh.of_copy` (the phone's fork) are equal exactly
# when the fork is still what a fresh fork would be. burl-router's review
# asked for both directions: equal when nothing the fork carries changed,
# and different for a change to each thing it carries, table by table.

# Home: Plan, with a child, linking to Roadmap (a linked note, carried in
# the fork's "Linked from home" folder), and Elsewhere, which the fork
# leaves out.
private record Scene, home : Burl::Database, plan : Burl::Note, child : Burl::Note,
  roadmap : Burl::Note, elsewhere : Burl::Note, fork : String

private def with_scene(&)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", body: "plan line\nsee [[Roadmap]]")
    child = notes.create(plan.id, "Plan child", body: "child line")
    roadmap = notes.create(nil, "Roadmap", body: "roadmap line")
    elsewhere = notes.create(nil, "Elsewhere", body: "not carried")
    home.save
    with_scratch_path(".fork") do |path|
      Burl::Fork.write!(home, plan.id, path)
      yield Scene.new(home, plan, child, roadmap, elsewhere, path)
    end
  end
end

private def copy_digest(path : String) : String
  copy = Burl::Database.open(path)
  begin
    Burl::Fork::Fresh.of_copy(copy).not_nil!
  ensure
    copy.close
  end
end

private def home_digest(s : Scene) : String
  Burl::Fork::Fresh.of_home(s.home, s.plan.id).not_nil!
end

private def first_line(db : Burl::Database, note : Burl::Note) : String
  Burl::Blocks.new(db.db).of(note.id).first.stable_id
end

describe Burl::Fork::Fresh do
  it "matches a fork made from home as it is now" do
    with_scene do |s|
      home_digest(s).should eq(copy_digest(s.fork))
      # And a change to a note the fork leaves out changes nothing.
      Burl::Notes.new(s.home.db).set_body(s.elsewhere.id, "still not carried")
      home_digest(s).should eq(copy_digest(s.fork))
    end
  end

  {
    "a line of a note below the top" => ->(s : Scene) { Burl::Notes.new(s.home.db).set_body(s.child.id, "child line, edited"); nil },
    "the top's title"                => ->(s : Scene) { Burl::Notes.new(s.home.db).rename(s.plan.id, "Plan renamed"); nil },
    "the top's icon"                 => ->(s : Scene) { Burl::Notes.new(s.home.db).set_icon(s.plan.id, "★"); nil },
    "a line of the top"              => ->(s : Scene) { Burl::Notes.new(s.home.db).set_body(s.plan.id, "plan line, edited\nsee [[Roadmap]]"); nil },
    "a linked note's line"           => ->(s : Scene) { Burl::Notes.new(s.home.db).set_body(s.roadmap.id, "roadmap line, edited"); nil },
    "a linked note's icon"           => ->(s : Scene) { Burl::Notes.new(s.home.db).set_icon(s.roadmap.id, "◆"); nil },
    "a remark on the top"            => ->(s : Scene) { Burl::Annotations.new(s.home.db).annotate(s.plan.id, first_line(s.home, s.plan), "a remark"); nil },
    "a remark on a linked note"      => ->(s : Scene) { Burl::Annotations.new(s.home.db).annotate(s.roadmap.id, first_line(s.home, s.roadmap), "a remark"); nil },
    "the top's guidance"             => ->(s : Scene) { g = Burl::Guidance.new(s.home.db); g.set(s.plan.id, ["be brief"]); g.accept!(s.plan.id); nil },
    "an attachment on the top"       => ->(s : Scene) { Burl::Attachments.new(s.home.db).add(s.plan.id, "a.txt", "hello".to_slice, "text/plain"); nil },
    "an attachment on a linked note" => ->(s : Scene) { Burl::Attachments.new(s.home.db).add(s.roadmap.id, "b.txt", "hello".to_slice, "text/plain"); nil },
    "a link out from the top"        => ->(s : Scene) { Burl::Notes.new(s.home.db).set_body(s.plan.id, "plan line\nsee [[Roadmap]] and [[Elsewhere]]"); nil },
    "an identity key"                => ->(s : Scene) {
      s.home.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:x', zeroblob(32), 'pixel', 'root')"); nil
    },
    "an attribution row for a carried line" => ->(s : Scene) {
      s.home.db.exec("INSERT INTO attribution_writes (write_id, author, client, host) VALUES ('w-fresh', 'someone', 'cli', 'h')")
      s.home.db.exec("INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id) VALUES (?, zeroblob(32), 99, 'w-fresh')",
        first_line(s.home, s.child)); nil
    },
  }.each do |what, change|
    it "differs once home changes #{what}" do
      with_scene do |s|
        home_digest(s).should eq(copy_digest(s.fork)) # the control, per case
        change.call(s)
        home_digest(s).should_not eq(copy_digest(s.fork))
      end
    end
  end

  # The known case that always reads as changed, which is safe (a pull, as
  # before) and rare (one note in burl.burl, measured on 1652): home's note
  # hash keeps a removed remark as a superseded row; a fork carries only
  # live remarks.
  it "reads a subtree holding a removed remark as changed" do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "plan line")
      child = notes.create(plan.id, "Plan child", body: "child line")
      annotations = Burl::Annotations.new(home.db)
      remark = annotations.annotate(child.id, first_line(home, child), "gone soon")
      annotations.remove(remark.stable_id)
      home.save
      with_scratch_path(".fork") do |path|
        Burl::Fork.write!(home, plan.id, path)
        Burl::Fork::Fresh.of_home(home, plan.id).should_not eq(copy_digest(path))
      end
    end
  end

  # Guidance this machine has not accepted cannot be carried, as
  # `Fork.write!` refuses it: home answers "unknown" (nil), never current.
  it "cannot say for guidance home could not carry" do
    with_scene do |s|
      Burl::Guidance.new(s.home.db).set(s.plan.id, ["unaccepted"])
      Burl::Fork::Fresh.of_home(s.home, s.plan.id).should be_nil
    end
  end

  it "says nothing for a file that is not a fork" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Plain", body: "x")
      Burl::Fork::Fresh.of_copy(db).should be_nil
    end
  end
end
