require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 411, SLICE F4b (frames f4b-r2r and f4b-r3 on REVIEW 1859): the service
# half of Revoke key, which replaced plan 1629's Remove link. The control
# command `revoke-key` (`name`, `key`, `signature`) records home's signed
# revocation of `key` in that notebook only, and deletes nothing: the halves
# stay, because a revocation counts only while the pair that vouches for its
# signer is in the file. The service holds no key, so `Router::Revoke` signs
# with the caller's own agent and the service checks the signature against the
# root it reads as home's. A copy of the notebook made before comes back with
# its halves and cannot bring the key back, because the row stays and travels.
#
# The answer is `{notebook, key, revoked}`, `revoked` being the rows written.

private def revoke(rig : PairRig, name : String, key : String) : {Int32, String, String}
  rig.cli("revoke-key", name, key)
end

# A copy of notebook `name` as it is now, made while the router does not
# hold it open: pause, copy the file, resume.
private def copy_of(rig : PairRig, name : String) : String
  rig.control.call("pause", {"name" => name})
  copy = File.join(rig.dir, "#{name}-before-revoke.burl")
  File.copy(rig.paths[name], copy)
  rig.control.call("resume", {"name" => name})
  copy
end

# A scalar read from notebook `name` while the router does not hold it open.
private def scalar(rig : PairRig, name : String, sql : String) : Int64
  rig.control.call("pause", {"name" => name})
  db = Burl::Database.open(rig.paths[name])
  begin
    db.db.scalar(sql).as(Int64)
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
    Burl::Import.apply!(db, copy, "revokekey-copy-device")
  ensure
    db.close
  end
  rig.control.call("resume", {"name" => name})
end

describe "router revoke-key (F4b)" do
  it "ends the key in that notebook, so its signed request is refused, and no other notebook's link moves" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.cli("accept", rig.ask("b").id)[0].should eq(0)
      rig.signed_roots("a").should eq({200, nil})

      code, printed, _ = revoke(rig, "a", rig.phone.fingerprint)
      code.should eq(0)
      printed.should contain("ended #{rig.phone.fingerprint}'s key in a")

      # a refuses it with the one 401; b, linked separately, still admits it.
      rig.signed_roots("a").should eq({401, "unlinked"})
      rig.signed_roots("b").should eq({200, nil})
    end
  end

  it "writes one signed row and deletes no half: the pair stays, and the same key twice is one row" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      halves = scalar(rig, "a", "SELECT count(*) FROM cross_signatures")
      halves.should eq(2)
      revoke(rig, "a", rig.phone.fingerprint)[0].should eq(0)
      revoke(rig, "a", rig.phone.fingerprint)[0].should eq(0)
      scalar(rig, "a", "SELECT count(*) FROM key_revocations").should eq(1)
      scalar(rig, "a", "SELECT count(*) FROM cross_signatures").should eq(halves)
    end
  end

  it "ends only the named key, and another key paired with the same notebook stays linked" do
    with_pair_rig do |rig|
      second_key = rig.agent.keygen("ed25519", "second_ed25519")
      rig.agent.add(second_key)
      second = rig.agent.root(second_key, "tablet")
      first_code = rig.code("a")
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      # A code holds one machine's request, so the tablet types the next code.
      until rig.code("a") != first_code
        sleep 250.milliseconds
      end
      rig.cli("accept", rig.ask("a", second).id)[0].should eq(0)
      rig.signed_roots("a", second).should eq({200, nil})

      revoke(rig, "a", rig.phone.fingerprint)[0].should eq(0)
      rig.signed_roots("a").should eq({401, "unlinked"})
      rig.signed_roots("a", second).should eq({200, nil})
    end
  end

  it "refuses a key that is not a complete link in that notebook, and a notebook that is not attached, in one sentence each" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)

      code, _, err = revoke(rig, "b", rig.phone.fingerprint)
      code.should eq(1)
      err.should contain("not a complete link")
      code, _, err = revoke(rig, "nope", rig.phone.fingerprint)
      code.should eq(1)
      err.should contain(%(no notebook is attached as "nope"))
      scalar(rig, "b", "SELECT count(*) FROM key_revocations").should eq(0)

      # Control: the same key in the notebook that does link it is ended.
      revoke(rig, "a", rig.phone.fingerprint)[0].should eq(0)
    end
  end

  it "refuses a signature that is not home's, and writes nothing" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      notebook = Burl::Router::PairingCLI.notebook_id(rig.paths["a"]).not_nil!
      # The phone signs for home: a valid signature by the wrong key.
      forged = rig.agent.store.signer(rig.phone).sign(Burl::Identity::Link.revocation_statement(notebook, rig.home.fingerprint, rig.phone.fingerprint))
      expect_raises(Burl::Router::Refused, /not #{Regex.escape(rig.home.fingerprint)}'s signature/) do
        rig.control.call("revoke-key", {"name" => "a", "key" => rig.phone.fingerprint, "signature" => Base64.strict_encode(forged)})
      end
      scalar(rig, "a", "SELECT count(*) FROM key_revocations").should eq(0)
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "is not brought back by a copy made before it when that copy is sent home" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      copy = copy_of(rig, "a")

      revoke(rig, "a", rig.phone.fingerprint)
      rig.signed_roots("a").should eq({401, "unlinked"})

      # Control for the instrument: the copy is not a no-op to send back. It
      # carries the halves, as it always did, and the key stays ended.
      send_back(rig, "a", copy)
      rig.signed_roots("a").should eq({401, "unlinked"})
      scalar(rig, "a", "SELECT count(*) FROM key_revocations").should eq(1)
    end
  end

  it "leaves the Stop list alone: Stop is separate" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)
      stopped_before = File.read(File.join(Burl::Paths.config_dir, "stopped.json"))

      revoke(rig, "a", rig.phone.fingerprint)[0].should eq(0)
      File.read(File.join(Burl::Paths.config_dir, "stopped.json")).should eq(stopped_before)
    end
  end

  it "does not touch the notebook's notes" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      before = scalar(rig, "a", "SELECT COUNT(*) FROM notes")
      before.should be > 0
      revoke(rig, "a", rig.phone.fingerprint)
      scalar(rig, "a", "SELECT COUNT(*) FROM notes").should eq(before)
    end
  end

  it "says the 1097 sentence and writes nothing when this machine's key is not in the agent" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      # The caller's agent loses home's key, and there is no key file to fall back on.
      rig.agent.run("ssh-add", ["-d", "#{rig.home.key_path}.pub"])
      File.delete(rig.home.key_path) if File.exists?(rig.home.key_path)
      code, _, err = revoke(rig, "a", rig.phone.fingerprint)
      code.should eq(1)
      err.should contain("desk's key is locked in ssh-agent. Run ssh-add, then retry.")
      scalar(rig, "a", "SELECT count(*) FROM key_revocations").should eq(0)
      rig.signed_roots("a").should eq({200, nil})
    end
  end
end
