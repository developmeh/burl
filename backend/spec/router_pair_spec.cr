require "./spec_helper"
require "../src/burl/router"
require "./identity_spec"

# Plan 1629, SLICE ROUTER-3: a phone pairs with one notebook of a router,
# headless. `router pairs` lists the waiting requests, `router accept`
# signs home's half with the caller's own agent and the service, which
# holds no key, checks it against home's root before writing; Stop is per
# notebook. Every example runs a real ssh-agent in a scratch HOME, and no
# key outside it signs anything.

private class PairRig
  getter dir : String
  getter agent : IdentitySpecAgent
  getter home : Burl::Identity::Root
  getter phone : Burl::Identity::Root
  getter hosts : Burl::Router::Hosts
  getter service : Burl::Router::Service
  getter control : Burl::Router::Control::Client
  getter base : String
  getter caller : Burl::Identity::Store
  getter paths = {} of String => String

  # `held` names the notebooks whose file already holds the phone's root,
  # linked with nobody: a key a notebook knows and does not link.
  def initialize(@dir : String, @agent : IdentitySpecAgent, names : Array(String), held : Array(String) = [] of String)
    home_key = @agent.keygen("ed25519", "home_ed25519")
    phone_key = @agent.keygen("ed25519", "phone_ed25519")
    @agent.add(home_key)
    @agent.add(phone_key)
    @home = @agent.root(home_key, "desk")
    @phone = @agent.root(phone_key, "pixel")
    config = Burl::Paths.config_dir
    Burl::Identity::Config.new(@home).save!(config)
    # What the service reads: home's root, and no agent to sign with.
    service_store = Burl::Identity::Store.new(config, nil)
    # What the person at the terminal has: the same identity.json, and the agent.
    @caller = Burl::Identity::Store.new(config, @agent.socket)
    names.each do |name|
      path = File.join(@dir, "#{name}.burl")
      Burl::Database.create(path).close
      Burl::Router::Settings.new.attach(path, name)
      @paths[name] = path
      next unless held.includes?(name)
      db = Burl::Database.open(path)
      begin
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, @phone) }
        db.save
      ensure
        db.close
      end
    end
    @hosts = Burl::Router::Hosts.new(host_key: Burl::Serve::HostKey.generate, identity: service_store,
      stopped: Burl::Serve::Stopped.new, log: nil)
    socket = Burl::Router::SocketPath.default
    @service = Burl::Router::Service.new(Burl::Router::Settings.new, @hosts, socket, log: nil)
    @control = Burl::Router::Control::Client.new(socket, 2.seconds)
    @server = HTTP::Server.new { |context| @hosts.call(context) }
    @base = ""
  end

  def start! : Nil
    @service.start
    @base = "http://127.0.0.1:#{@server.bind_tcp("127.0.0.1", 0).port}"
    spawn { @server.listen }
    Fiber.yield
  end

  def close : Nil
    @server.close
    @service.close
    @hosts.close
  end

  def url(name : String) : String
    "#{@base}/n/#{name}"
  end

  def code(name : String) : String
    @hosts.codes.find! { |(served, _, _)| served == name }[1]
  end

  # The phone asks to pair with `name` the way the app does.
  def ask(name : String) : Burl::Serve::Client::PairTicket
    home = Burl::Serve::Client.pair_home(url(name), code(name))
    Burl::Serve::Client.pair_request(url(name), code(name), @agent.store.signer(@phone), home)
  end

  # The phone's signed read of `name`: its status code and its refusal kind.
  def signed_roots(name : String) : {Int32, String?}
    credential = Burl::Serve::Client::Signed.new(@agent.store.signer(@phone), @hosts.host_fingerprint)
    Burl::Serve::Client.roots(url(name), credential)
    {200, nil}
  rescue ex : Burl::Serve::Client::Refused
    {ex.status || 0, ex.refusal}
  end

  def cli(*argv : String) : {Int32, String, String}
    printed = IO::Memory.new
    err = IO::Memory.new
    code = Burl::Router::CLI.run(argv.to_a, printed, err, identity: @caller)
    {code, printed.to_s, err.to_s}
  end
end

private def with_pair_rig(names = ["a", "b"], held = [] of String, &)
  dir = File.tempname("burl-router-pair")
  Dir.mkdir_p(dir)
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["BURL_ROUTER_SOCKET"]?}
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "r.sock")
  agent = IdentitySpecAgent.new
  rig = nil
  begin
    rig = PairRig.new(dir, agent, names, held)
    rig.start!
    yield rig
  ensure
    rig.try(&.close)
    agent.close
    saved[0] ? (ENV["XDG_CONFIG_HOME"] = saved[0].not_nil!) : ENV.delete("XDG_CONFIG_HOME")
    saved[1] ? (ENV["BURL_ROUTER_SOCKET"] = saved[1].not_nil!) : ENV.delete("BURL_ROUTER_SOCKET")
    FileUtils.rm_rf(dir)
  end
end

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

      # The service has no way to sign: control for the claim.
      service_signer = Burl::Identity::Store.new(Burl::Paths.config_dir, nil).signer(rig.home)
      expect_raises(Burl::Identity::SignRefused) { service_signer.sign(Bytes[1, 2, 3]) }

      status, printed, err = rig.cli("accept", ticket.id)
      {status, err}.should eq({0, ""})
      printed.should contain("accepted")

      # The phone syncs with a, signed, and no longer waits.
      rig.signed_roots("a").should eq({200, nil})
      rig.cli("pairs")[1].should_not contain(ticket.id)
      Burl::Serve::Client.pair_poll(rig.url("a"), ticket, rig.phone.fingerprint).status.should eq("accepted")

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
      printed.should contain("refused")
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
