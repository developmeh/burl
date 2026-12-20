require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 1629, SLICE ROUTER-5: what a window needs to draw one notebook's
# pairings page (frame router-4s on REVIEW 1696), beside the `pairs` command
# that already lists the waiting requests: `links` (the keys linked in a
# notebook, with whether each is stopped and when this service last saw it
# sign in) and `code` (the notebook's own code and the seconds it has left).
# And the one function that signs home's half for an Accept, which the window
# and `burl-backend router accept` both call.

describe "router links" do
  it "lists the keys linked in a notebook, whether each is stopped, and when the service last saw it sign in" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)

      listed = JSON.parse(rig.control.call("links", {"name" => "a"}).to_json).as_a
      listed.size.should eq(1)
      listed[0]["fingerprint"].as_s.should eq(rig.phone.fingerprint)
      listed[0]["name"].as_s.should eq("pixel")
      listed[0]["stopped"].as_bool.should be_false
      # Not seen signing in since the service started.
      listed[0]["last_synced"].as_i64?.should be_nil

      rig.signed_roots("a").should eq({200, nil})
      seen = JSON.parse(rig.control.call("links", {"name" => "a"}).to_json).as_a[0]["last_synced"].as_i64
      (Time.utc.to_unix - seen).should be < 60

      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)
      JSON.parse(rig.control.call("links", {"name" => "a"}).to_json).as_a[0]["stopped"].as_bool.should be_true
    end
  end

  it "lists nothing for a notebook that links nobody, and does not list a key that only asked" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      JSON.parse(rig.control.call("links", {"name" => "b"}).to_json).as_a.should be_empty

      # A request still waiting is not a link.
      rig.ask("b")
      JSON.parse(rig.control.call("links", {"name" => "b"}).to_json).as_a.should be_empty
    end
  end

  it "is stopped only in the notebook it was stopped in" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.cli("accept", rig.ask("b").id)[0].should eq(0)
      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)
      JSON.parse(rig.control.call("links", {"name" => "a"}).to_json).as_a[0]["stopped"].as_bool.should be_true
      JSON.parse(rig.control.call("links", {"name" => "b"}).to_json).as_a[0]["stopped"].as_bool.should be_false
    end
  end

  it "does not list a key that was ended, though the notebook still knows its root and keeps its halves" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      JSON.parse(rig.control.call("links", {"name" => "a"}).to_json).as_a.size.should eq(1)
      rig.cli("revoke-key", "a", rig.phone.fingerprint)[0].should eq(0)
      JSON.parse(rig.control.call("links", {"name" => "a"}).to_json).as_a.should be_empty
    end
  end

  it "says so for a notebook that is not attached" do
    with_pair_rig do |rig|
      expect_raises(Burl::Router::Refused, /no notebook is attached as "nope"/) { rig.control.call("links", {"name" => "nope"}) }
      expect_raises(Burl::Router::Refused, /this command needs "name"/) { rig.control.call("links") }
    end
  end
end

describe "router code" do
  it "gives a notebook its own code and the seconds it has left, while one shows" do
    with_pair_rig do |rig|
      shown = rig.code("a")
      answer = JSON.parse(rig.control.call("code", {"name" => "a"}).to_json)
      answer["code"].as_s.should eq(shown)
      answer["code"].as_s.should match(/\A\d{6}\z/)
      answer["seconds_left"].as_i.should be > 0
      answer["seconds_left"].as_i.should be <= 60

      # The code for b is b's, not a's: a request signed with a's code is not allowed in b.
      shown_b = rig.code("b")
      JSON.parse(rig.control.call("code", {"name" => "b"}).to_json)["code"].as_s.should eq(shown_b)
      expect_raises(Burl::Router::Refused, /no notebook is attached as "nope"/) { rig.control.call("code", {"name" => "nope"}) }
    end
  end
end

describe Burl::Router::Accept do
  it "signs home's half with the caller's agent and hands it to the service, for the window as for the CLI" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      waiting = Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json)
      request = waiting.find! { |each| each.id == ticket.id }

      notebook = Burl::Router::Accept.run(request, rig.caller, rig.control).notebook
      notebook.should eq("a")
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "says what is wrong when the caller is not the root the service reads for that file, and writes nothing" do
    with_pair_rig do |rig|
      request = Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json)
      request.should be_empty
      ticket = rig.ask("a")
      request = Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json).find! { |each| each.id == ticket.id }

      other = rig.agent.keygen("ed25519", "other_ed25519")
      rig.agent.add(other)
      other_root = rig.agent.root(other, "other")
      config = File.join(rig.dir, "window-config")
      Burl::Identity::Config.new(other_root).save!(config)
      window = Burl::Identity::Store.new(config, rig.agent.socket)

      ex = expect_raises(Burl::Router::Refused) { Burl::Router::Accept.run(request, window, rig.control) }
      ex.message.to_s.should contain(rig.home.fingerprint)
      ex.message.to_s.should contain(other_root.fingerprint)
      rig.signed_roots("a").should eq({401, "unlinked"})

      # No identity at all for the file: its own sentence.
      empty = Burl::Identity::Store.new(File.join(rig.dir, "no-identity"), rig.agent.socket)
      expect_raises(Burl::Router::Refused, /you have no identity for/) { Burl::Router::Accept.run(request, empty, rig.control) }
    end
  end

  it "leaves the request waiting when neither the agent nor a key file can sign" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      request = Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json).find! { |each| each.id == ticket.id }
      no_agent = Burl::Identity::Store.new(Burl::Paths.config_dir, File.join(rig.dir, "no-agent.sock"))

      # With the agent gone but the unencrypted key file there, the caller signs from the file (REVIEW 1686 Q5):
      # the control for what follows.
      File.exists?(rig.home.key_path).should be_true

      File.delete(rig.home.key_path)
      expect_raises(Burl::Router::Refused) { Burl::Router::Accept.run(request, no_agent, rig.control) }
      Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json).map(&.id).should contain(ticket.id)
      rig.signed_roots("a").should eq({401, "unlinked"})
    end
  end

  it "signs from an unencrypted key file when no agent answers, as the window and the command line may" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      request = Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json).find! { |each| each.id == ticket.id }
      no_agent = Burl::Identity::Store.new(Burl::Paths.config_dir, File.join(rig.dir, "no-agent.sock"))

      Burl::Router::Accept.run(request, no_agent, rig.control).notebook.should eq("a")
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "signs through an agent only for a store built without the file fallback, as the service's is" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      request = Array(Burl::Router::Pending).from_json(rig.control.call("pairs").to_json).find! { |each| each.id == ticket.id }
      agent_only = Burl::Identity::Store.new(Burl::Paths.config_dir, File.join(rig.dir, "no-agent.sock"), file_fallback: false)

      File.exists?(rig.home.key_path).should be_true
      expect_raises(Burl::Router::Refused) { Burl::Router::Accept.run(request, agent_only, rig.control) }
      rig.signed_roots("a").should eq({401, "unlinked"})
    end
  end
end
