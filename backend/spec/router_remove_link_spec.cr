require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 1629, SLICE ROUTER-8 (D8; frames router-4r and router-7 on REVIEW 1633):
# the service half of Remove link. The control command `remove-link`
# (`name`, `key`) deletes the two link rows between home's root and `key`
# from that notebook only. A copy of the notebook made before the removal
# still holds them, and sent back it brings the link with it: a stated
# limit, shown here as the second half. Stop is a separate list and a
# returning copy does not undo it.
#
# The answer is `{notebook, key, removed}`, `removed` being the rows
# deleted (2 for a complete link). A key with no link in that notebook, and
# a notebook that is not attached, are each refused in one sentence.

private def remove_link(rig : PairRig, name : String, key : String) : JSON::Any
  rig.control.call("remove-link", {"name" => name, "key" => key})
end

# A copy of notebook `name` as it is now, made while the router does not
# hold it open: pause, copy the file, resume.
private def copy_of(rig : PairRig, name : String) : String
  rig.control.call("pause", {"name" => name})
  copy = File.join(rig.dir, "#{name}-before-removal.burl")
  File.copy(rig.paths[name], copy)
  rig.control.call("resume", {"name" => name})
  copy
end

# A note in notebook `name`, written while the router does not hold it open.
private def add_note(rig : PairRig, name : String) : Nil
  rig.control.call("pause", {"name" => name})
  db = Burl::Database.open(rig.paths[name])
  begin
    Burl::Notes.new(db.db).create(nil, "kept", body: "kept")
    db.save
  ensure
    db.close
    rig.control.call("resume", {"name" => name})
  end
end

# How many notes notebook `name` holds, read while the router does not hold it open.
private def note_count(rig : PairRig, name : String) : Int64
  rig.control.call("pause", {"name" => name})
  db = Burl::Database.open(rig.paths[name])
  begin
    db.db.scalar("SELECT COUNT(*) FROM notes").as(Int64)
  ensure
    db.close
    rig.control.call("resume", {"name" => name})
  end
end

# The copy sent back: drained into the notebook the way a returning copy
# is, with the router not holding it open.
private def send_back(rig : PairRig, name : String, copy : String) : Nil
  rig.control.call("pause", {"name" => name})
  db = Burl::Database.open(rig.paths[name])
  begin
    Burl::Import.apply!(db, copy, "removelink-copy-device")
  ensure
    db.close
  end
  rig.control.call("resume", {"name" => name})
end

describe "router remove-link (ROUTER-8)" do
  it "deletes the two link rows from that notebook, so its signed request is refused, and no other notebook's link moves" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.cli("accept", rig.ask("b").id)[0].should eq(0)
      rig.signed_roots("a").should eq({200, nil})

      answer = remove_link(rig, "a", rig.phone.fingerprint)
      answer["notebook"].as_s.should eq("a")
      answer["key"].as_s.should eq(rig.phone.fingerprint)
      answer["removed"].as_i.should eq(2)

      # a refuses it with the one 401; b, linked separately, still admits it.
      rig.signed_roots("a").should eq({401, "unlinked"})
      rig.signed_roots("b").should eq({200, nil})
    end
  end

  it "removes only the named key's link, and another key paired with the same notebook stays linked" do
    with_pair_rig do |rig|
      second_key = rig.agent.keygen("ed25519", "second_ed25519")
      rig.agent.add(second_key)
      second = rig.agent.root(second_key, "tablet")
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.cli("accept", rig.ask("a", second).id)[0].should eq(0)
      rig.signed_roots("a", second).should eq({200, nil})

      remove_link(rig, "a", rig.phone.fingerprint)["removed"].as_i.should eq(2)
      rig.signed_roots("a").should eq({401, "unlinked"})
      rig.signed_roots("a", second).should eq({200, nil})
    end
  end

  it "refuses a key that has no link in that notebook, and a notebook that is not attached, in one sentence each" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)

      expect_raises(Burl::Router::Refused, /not linked/) { remove_link(rig, "b", rig.phone.fingerprint) }
      expect_raises(Burl::Router::Refused, /no notebook is attached as "nope"/) { remove_link(rig, "nope", rig.phone.fingerprint) }

      # Control: the same key in the notebook that does link it is removed.
      remove_link(rig, "a", rig.phone.fingerprint)["removed"].as_i.should eq(2)
      # And removing it again says so, rather than reporting 0 rows removed.
      expect_raises(Burl::Router::Refused, /not linked/) { remove_link(rig, "a", rig.phone.fingerprint) }
    end
  end

  it "is brought back by a copy made before the removal when it is sent home: the stated limit" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      copy = copy_of(rig, "a")

      remove_link(rig, "a", rig.phone.fingerprint)
      rig.signed_roots("a").should eq({401, "unlinked"})

      # Control for the instrument: the copy is not a no-op to send back.
      send_back(rig, "a", copy)
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "leaves the Stop list alone: Stop is separate, and a returning copy does not undo it" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      copy = copy_of(rig, "a")
      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)
      stopped_before = File.read(File.join(Burl::Paths.config_dir, "stopped.json"))

      remove_link(rig, "a", rig.phone.fingerprint)
      File.read(File.join(Burl::Paths.config_dir, "stopped.json")).should eq(stopped_before)
      rig.signed_roots("a").should eq({401, "unlinked"})

      # The link returns with the copy, and the Stop is still there.
      send_back(rig, "a", copy)
      rig.signed_roots("a").should eq({403, "stopped"})
    end
  end

  it "does not touch the notebook's notes" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      add_note(rig, "a")
      before = note_count(rig, "a")
      before.should be > 0
      remove_link(rig, "a", rig.phone.fingerprint)
      note_count(rig, "a").should eq(before)
    end
  end
end
