require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"
require "./support/holding_read"

# Plan 1629, SLICE ROUTER-3: a phone pairs with one notebook of a router,
# headless. `router pairs` lists the waiting requests, `router accept`
# signs home's half with the caller's own agent and the service, which
# holds no key, checks it against home's root before writing; Stop is per
# notebook. Every example runs a real ssh-agent in a scratch HOME, and no
# key outside it signs anything.

describe "router pairs and accept (ROUTER-3)" do
  it "lists a waiting request with its words, and accept signs with the caller's agent while the service holds no key" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")

      status, printed, err = rig.cli("pairs")
      {status, err}.should eq({0, ""})
      printed.should contain(ticket.id)
      printed.should contain(rig.phone.fingerprint)
      printed.should contain(Burl::Identity::Words.for(rig.phone.fingerprint).not_nil!)
      printed.lines.count(&.includes?(ticket.id)).should eq(1)
      # It names the notebook the request is waiting in.
      printed.lines.find!(&.includes?(ticket.id)).split.first.should eq("a")

      # Before Accept the phone is not linked.
      rig.signed_roots("a").should eq({401, "unlinked"})

      # The service has no agent to sign through: control for the claim. The agent signer
      # itself, since Store#signer now also reads an unencrypted key file (REVIEW 1686 Q5)
      # and the rig's key is one.
      service_signer = Burl::Identity::Signer.new(rig.home, nil, Burl::SshAgent::TIMEOUT)
      expect_raises(Burl::Identity::SignRefused) { service_signer.sign(Bytes[1, 2, 3]) }

      status, printed, err = rig.cli("accept", ticket.id)
      {status, err}.should eq({0, ""})
      printed.should contain("accepted")

      # The phone syncs with a, signed, and no longer waits.
      rig.signed_roots("a").should eq({200, nil})
      rig.cli("pairs")[1].should_not contain(ticket.id)
      answer = Burl::Serve::Client.pair_poll(rig.url("a"), ticket, rig.phone.fingerprint)
      answer.status.should eq("accepted")
      # Accept also signed home's root's statement for the router's host key (plan 2622, HK5b), and the poll carries it.
      Burl::Serve::HostStatement.verify?(rig.home, rig.hosts.host_key.pair.public_key, answer.statement.not_nil!).should be_true

      # The same machine, with a's key, against b: no link in b, the one 401.
      rig.signed_roots("b").should eq({401, "unlinked"})
    end
  end

  it "refuses a half that home's root did not sign, writes nothing, and leaves the request waiting" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      offer = JSON.parse(rig.control.call("pairs").to_json).as_a.find!(&.["id"].as_s.==(ticket.id))
      statement = Burl::Identity::Link.statement(offer["notebook_id"].as_s, rig.home.fingerprint, rig.phone.fingerprint)

      # Signed by the phone's key, not home's: the half verifies nowhere.
      wrong = rig.agent.store.signer(rig.phone).sign(statement)
      expect_raises(Burl::Router::Refused, /not #{Regex.escape(rig.home.fingerprint)}'s signature/) do
        rig.control.call("accept", {"id" => ticket.id, "half" => Base64.strict_encode(wrong)})
      end
      rig.signed_roots("a").should eq({401, "unlinked"})
      rig.cli("pairs")[1].should contain(ticket.id)

      # Control: home's own half, same request, is taken.
      right = rig.agent.store.signer(rig.home).sign(statement)
      rig.control.call("accept", {"id" => ticket.id, "half" => Base64.strict_encode(right)})
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "refuses an accept by a caller whose key is not the root the service reads for that file" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      other = rig.agent.keygen("ed25519", "other_ed25519")
      rig.agent.add(other)
      other_root = rig.agent.root(other, "other")
      config = File.join(rig.dir, "caller-config")
      Burl::Identity::Config.new(other_root).save!(config)
      caller = Burl::Identity::Store.new(config, rig.agent.socket)

      printed = IO::Memory.new
      err = IO::Memory.new
      Burl::Router::CLI.run(["accept", ticket.id], printed, err, identity: caller).should eq(1)
      err.to_s.should contain(rig.home.fingerprint)
      err.to_s.should contain(other_root.fingerprint)
      rig.signed_roots("a").should eq({401, "unlinked"})
    end
  end

  it "refuses a request and the phone reads refused" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      status, printed, err = rig.cli("refuse", ticket.id)
      {status, err}.should eq({0, ""})
      printed.should contain("Pairing rejected")
      Burl::Serve::Client.pair_poll(rig.url("a"), ticket, rig.phone.fingerprint).status.should eq("refused")
      rig.signed_roots("a").should eq({401, "unlinked"})
    end
  end

  it "drops a request not answered in two minutes" do
    requests = Burl::Serve::PairRequests.new(Random::Secure.random_bytes(32))
    t0 = Time.utc(2026, 11, 22, 12, 0, 0)
    root = Burl::Identity::Root.new("SHA256:asker", Bytes.new(32), "pixel", "")
    requests.add(root, Bytes.new(64), "192.0.2.1", t0).should_not be_nil
    Burl::Serve::PairRequests::LIFETIME.should eq(2.minutes)
    requests.waiting(t0 + 2.minutes - 1.second).size.should eq(1)
    requests.waiting(t0 + 2.minutes).size.should eq(0)
  end

  it "holds nothing when what it asks before that raises, and keeps the same device's earlier request" do
    requests = Burl::Serve::PairRequests.new(Random::Secure.random_bytes(32))
    root = Burl::Identity::Root.new("SHA256:asker", Bytes.new(32), "pixel", "")
    first = requests.add(root, Bytes.new(64), "192.0.2.1", asking: -> { }).not_nil!
    expect_raises(IO::Error, "ended") do
      requests.add(root, Bytes.new(64), "192.0.2.1", asking: -> { raise IO::Error.new("ended") })
    end
    requests.waiting.map(&.id).should eq([first[0]])
  end

  it "takes away the machines' requests that wait, and leaves an answered one and a person's" do
    requests = Burl::Serve::PairRequests.new(Random::Secure.random_bytes(32))
    waits, answered, person = {"waits", "answered", "person"}.map do |name|
      root = Burl::Identity::Root.new("SHA256:#{name}", Bytes.new(32), name, "")
      kind = name == "person" ? Burl::Serve::PairRequests::Kind::Person : Burl::Serve::PairRequests::Kind::Machine
      requests.add(root, Bytes.new(64), "192.0.2.1", kind: kind).not_nil!
    end
    requests.refuse!(answered[0])
    requests.end_waiting!
    requests.poll(*waits).should be_nil
    requests.poll(*answered).not_nil!.status.refused?.should be_true
    requests.people.map(&.id).should eq([person[0]])
  end
end

describe "router stop and start, per notebook (ROUTER-3)" do
  it "answers 403 stopped from the notebook that links the key, and 401 from one that does not, for one key" do
    with_pair_rig(held: ["b"]) do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.signed_roots("a").should eq({200, nil})

      status, printed, err = rig.cli("stop", "a", rig.phone.fingerprint)
      {status, err}.should eq({0, ""})
      printed.should contain("stopped")

      rig.signed_roots("a").should eq({403, "stopped"})
      # The link is checked before the Stop list: b has no link, so b says
      # nothing about a Stop and answers what it answers any stranger.
      rig.signed_roots("b").should eq({401, "unlinked"})

      # Control: stopping it in b as well changes nothing there; still the 401.
      rig.cli("stop", "b", rig.phone.fingerprint)[0].should eq(0)
      rig.signed_roots("b").should eq({401, "unlinked"})
    end
  end

  it "stops a key in one notebook and in no other it is linked in" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.cli("accept", rig.ask("b").id)[0].should eq(0)
      rig.cli("stop", "a", rig.phone.fingerprint)[0].should eq(0)

      rig.signed_roots("a").should eq({403, "stopped"})
      rig.signed_roots("b").should eq({200, nil})

      rig.cli("start", "a", rig.phone.fingerprint)[0].should eq(0)
      rig.signed_roots("a").should eq({200, nil})
    end
  end

  it "reads an entry written before notebooks as stopped in every notebook, and starts it in one at a time" do
    with_pair_rig do |rig|
      rig.cli("accept", rig.ask("a").id)[0].should eq(0)
      rig.cli("accept", rig.ask("b").id)[0].should eq(0)
      File.write(File.join(Burl::Paths.config_dir, "stopped.json"), %({"version":1,"stopped":["#{rig.phone.fingerprint}"]}))

      rig.signed_roots("a").should eq({403, "stopped"})
      rig.signed_roots("b").should eq({403, "stopped"})

      rig.cli("start", "a", rig.phone.fingerprint)[0].should eq(0)
      rig.signed_roots("a").should eq({200, nil})
      rig.signed_roots("b").should eq({403, "stopped"})
    end
  end

  it "refuses a notebook that is not attached, in one sentence" do
    with_pair_rig do |rig|
      status, _, err = rig.cli("stop", "nope", rig.phone.fingerprint)
      status.should eq(1)
      err.should contain("nope")
    end
  end
end

describe "router accept when the save after the link is refused" do
  it "answers as any accept does: the link is written", tags: "busy_wait" do
    with_pair_rig do |rig|
      ticket = rig.ask("a")
      holding_read(rig.paths["a"]) do
        status, printed, err = rig.cli("accept", ticket.id)
        {status, err}.should eq({0, ""})
        printed.should contain("accepted")
      end
      rig.signed_roots("a").should eq({200, nil})
    end
  end
end
