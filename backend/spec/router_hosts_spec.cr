require "./spec_helper"
require "../src/burl/router"
require "./support/fork_held_rig"
require "./support/channel_client"

# Plan 1629, SLICE ROUTER-1: several notebooks on one port. A real HTTP
# server on an ephemeral port hands each request to the `Serve::Host`
# its path names, and the control socket attaches and detaches while it
# runs.

private def with_dir(&)
  dir = File.tempname("burl-router-hosts")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# A closed notebook holding one note called `title`.
private def make_notebook(dir : String, file : String, title : String) : String
  path = File.join(dir, file)
  db = Burl::Database.create(path)
  begin
    Burl::Notes.new(db.db).create(nil, title, body: title)
    db.save
  ensure
    db.close
  end
  path
end

private class Router
  getter hosts : Burl::Router::Hosts
  getter service : Burl::Router::Service
  getter settings : Burl::Router::Settings
  getter control : Burl::Router::Control::Client
  getter base : String

  @server : HTTP::Server

  def initialize(dir : String)
    @settings = Burl::Router::Settings.new(File.join(dir, "config"))
    hosts = Burl::Router::Hosts.new(
      host_key: Burl::Serve::HostKey.generate,
      identity: Burl::Identity::Store.new(File.join(dir, "identity")),
      stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
      log: nil)
    @hosts = hosts
    socket = File.join(dir, "r.sock")
    @service = Burl::Router::Service.new(@settings, @hosts, socket, log: nil)
    @control = Burl::Router::Control::Client.new(socket, 2.seconds)
    @server = StandIn.on_channel(hosts.host_key.pair) { |context| hosts.call(context) }
    @base = ""
  end

  def start! : Nil
    @service.start
    address = @server.bind_tcp("127.0.0.1", 0)
    @base = "http://127.0.0.1:#{address.port}"
    spawn { @server.listen }
    Fiber.yield
  end

  def close : Nil
    @server.close
    @service.close
    @hosts.close
  end

  # Shows `name`'s code, as Show a code does (plan 2583, PF1), and reads it.
  def code(name : String) : String
    @hosts.show_code(name).code.not_nil!
  end

  def get(path : String, code : String? = nil) : HTTP::Client::Response
    headers = code ? HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code} : HTTP::Headers.new
    OnChannel.get("#{@base}#{path}", headers: headers)
  end
end

private def with_router(dir : String, &)
  router = Router.new(dir)
  begin
    yield router
  ensure
    router.close
  end
end

describe Burl::Router::Hosts do
  it "answers each notebook under its own name, and only with its own code" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.settings.attach(make_notebook(dir, "beta.burl", "Beta"))
        router.start!

        router.get("/n/alpha/roots", router.code("alpha")).status_code.should eq(200)
        router.get("/n/beta/roots", router.code("beta")).status_code.should eq(200)

        # One notebook's code opens no other.
        router.get("/n/alpha/roots", router.code("beta")).status_code.should eq(401)
        router.get("/n/beta/roots", router.code("alpha")).status_code.should eq(401)
        router.get("/n/alpha/roots").status_code.should eq(401)
      end
    end
  end

  it "answers 404 for a notebook that is not attached and for the bare port, without naming any notebook" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.start!

        ["/n/gamma/roots", "/roots", "/", "/n/", "/n"].each do |path|
          response = router.get(path, router.code("alpha"))
          response.status_code.should eq(404)
          response.body.should contain("a router answers /n/<name>/")
          response.body.should_not contain("alpha")
          # The kind a client reads instead of guessing from a bare 404 (LINK-3,
          # ADR-0059): the same for a notebook never attached, detached, paused
          # or missing, so it tells nothing about which notebooks exist.
          response.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq(Burl::Serve::Host::REFUSED_NOT_SERVED)
          response.headers[Burl::Serve::Host::REFUSAL_HEADER].should eq("not-served")
        end
      end
    end
  end

  it "hands each notebook's request to that notebook's own database" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.settings.attach(make_notebook(dir, "beta.burl", "Beta"))
        router.start!

        {"alpha" => "Alpha", "beta" => "Beta"}.each do |name, title|
          copy = File.join(dir, "#{name}-copy.burl")
          Burl::Serve::Client.fetch("#{router.base}/n/#{name}/", router.code(name), copy)
          fetched = Burl::Database.open(copy)
          begin
            fetched.db.scalar("SELECT COUNT(*) FROM notes WHERE title = ?", title).as(Int64).should eq(1)
            other = title == "Alpha" ? "Beta" : "Alpha"
            fetched.db.scalar("SELECT COUNT(*) FROM notes WHERE title = ?", other).as(Int64).should eq(0)
          ensure
            fetched.close
          end
        end
      end
    end
  end

  it "serves a notebook attached while it runs, and stops when it is detached or paused" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.start!
        router.get("/n/gamma/roots").status_code.should eq(404)

        router.control.call("attach", {"path" => make_notebook(dir, "gamma.burl", "Gamma")})
        router.get("/n/gamma/roots", router.code("gamma")).status_code.should eq(200)

        router.control.call("pause", {"name" => "gamma"})
        router.get("/n/gamma/roots").status_code.should eq(404)
        router.control.call("resume", {"name" => "gamma"})
        router.get("/n/gamma/roots", router.code("gamma")).status_code.should eq(200)

        router.control.call("detach", {"name" => "gamma"})
        router.get("/n/gamma/roots").status_code.should eq(404)
        router.hosts.state("gamma").should be_nil
      end
    end
  end

  it "reports a notebook whose format changed under it as failed, and keeps serving the others" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        stale = make_notebook(dir, "stale.burl", "Stale")
        router.settings.attach(stale)
        router.start!
        router.control.call("pause", {"name" => "stale"})

        raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(stale))}")
        begin
          raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}"
          raw.exec "PRAGMA wal_checkpoint(TRUNCATE)"
        ensure
          raw.close
        end
        before = File.read(stale)

        router.control.call("resume", {"name" => "stale"})
        row = router.control.call("list").as_a.find! { |entry| entry["name"].as_s == "stale" }
        row["state"].as_s.should eq("failed")
        row["detail"].as_s.should contain("newer than this burl-backend")
        router.get("/n/stale/roots").status_code.should eq(404)
        File.read(stale).should eq(before)

        router.get("/n/alpha/roots", router.code("alpha")).status_code.should eq(200)
      end
    end
  end

  it "carries each notebook's mount on its sign-in page" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.settings.attach(make_notebook(dir, "beta.burl", "Beta"))
        router.start!

        router.get("/n/alpha/").body.should contain(%(action="/n/alpha/session"))
        router.get("/n/beta/").body.should contain(%(action="/n/beta/session"))
      end
    end
  end
end

describe Burl::Router::Run do
  it "says where it listens and each notebook's address and code, and serves them" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
      settings.attach(make_notebook(dir, "paused.burl", "Paused"))
      settings.pause!("paused")
      hosts = Burl::Router::Hosts.new(
        host_key: Burl::Serve::HostKey.generate,
        identity: Burl::Identity::Store.new(File.join(dir, "identity")),
        stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
        log: nil)
      service = Burl::Router::Service.new(settings, hosts, File.join(dir, "r.sock"), log: nil)
      printed = IO::Memory.new

      running = Burl::Router::Run.start("127.0.0.1", 0, printed, hosts, service)
      begin
        lines = printed.to_s.lines
        lines[0].should eq("router on http://127.0.0.1:#{running.address.port}, control socket #{File.join(dir, "r.sock")}")
        lines.should contain("/n/alpha/  alpha  serving")
        lines.should contain("/n/paused/  paused  paused")
        lines.any?(&.includes?("reachable from the network")).should be_false

        # No code until one is shown (plan 2583, PF1), then its line.
        Burl::Router::Run.print_codes(hosts, printed)
        printed.to_s.lines.should contain("alpha    no code showing")
        code = hosts.show_code("alpha").code.not_nil!
        Burl::Router::Run.print_codes(hosts, printed)
        printed.to_s.should match(/^code #{code}  \(\d+s\)  alpha  shows 5 min more$/m)
        printed.to_s.should_not contain("paused    no code showing")

        response = OnChannel.get("http://127.0.0.1:#{running.address.port}/n/alpha/roots",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code})
        response.status_code.should eq(200)

        # The same notebook on the channel, under the key the router serves with.
        ChannelClient.open(running.address.port) do |socket|
          ChannelClient.key_of(socket).should eq(hosts.host_key.pair.public_key)
          HTTP::Client.new(socket, "127.0.0.1", running.address.port).get("/n/alpha/roots",
            headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code}).status_code.should eq(200)
        end
      ensure
        running.close
      end
    end
  end

  # READTIMEOUT: the router's own server bounds each read of every
  # accepted socket, as a single host's does. Predicted: a request whose
  # headers stall is closed once its 1 s limit passes.
  it "closes a connection whose headers stall" do
    with_dir do |dir|
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
      hosts = Burl::Router::Hosts.new(
        host_key: Burl::Serve::HostKey.generate,
        identity: Burl::Identity::Store.new(File.join(dir, "identity")),
        stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
        log: nil)
      service = Burl::Router::Service.new(settings, hosts, File.join(dir, "r.sock"), log: nil)
      running = Burl::Router::Run.start("127.0.0.1", 0, IO::Memory.new, hosts, service, read_timeout: 1.second)
      begin
        socket = OnChannel.socket("127.0.0.1", running.address.port)
        socket.read_timeout = 3.seconds
        begin
          socket << "GET /n/alpha/roots HTTP/1.1\r\nHost: localhost\r\n"
          socket.flush
          ended = begin
            socket.gets_to_end
            true
          rescue IO::TimeoutError
            false
          end
          ended.should be_true
        ensure
          socket.close
        end
      ensure
        running.close
      end
    end
  end

  it "gives the control socket back when the port is taken" do
    with_dir do |dir|
      taken = TCPServer.new("127.0.0.1", 0)
      begin
        settings = Burl::Router::Settings.new(File.join(dir, "config"))
        hosts = Burl::Router::Hosts.new(
          host_key: Burl::Serve::HostKey.generate,
          identity: Burl::Identity::Store.new(File.join(dir, "identity")),
          stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
          log: nil)
        socket = File.join(dir, "r.sock")
        service = Burl::Router::Service.new(settings, hosts, socket, log: nil)
        expect_raises(Socket::BindError) do
          Burl::Router::Run.start("127.0.0.1", taken.local_address.port, IO::Memory.new, hosts, service)
        end
        File.exists?(socket).should be_false
      ensure
        taken.close
      end
    end
  end
end

# A responder that opens no socket and records what it was asked.
private class RouterFakeResponder < Burl::Discovery::Responder
  def initialize(advert : Burl::Discovery::Advert, @events : Array(String))
    super(advert, log: nil)
  end

  def open(bind_address : String = "0.0.0.0", port : Int32 = Burl::Discovery::PORT) : Nil
    @events << "open #{advert.instance}"
  end

  def start : Nil
  end

  def close(goodbye say_goodbye : Bool = true) : Nil
    @events << "close #{advert.instance} goodbye=#{say_goodbye}"
  end
end

private def advertising_hosts(dir : String, events : Array(String)) : Burl::Router::Hosts
  Burl::Router::Hosts.new(
    host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
    log: nil,
    interfaces: -> { Burl::Discovery::Interfaces::Choice.new([Burl::Discovery::Interface.at("10.0.0.7")], [] of Burl::Discovery::Interfaces::Skipped) },
    responder_for: ->(advert : Burl::Discovery::Advert) {
      RouterFakeResponder.new(advert, events).as(Burl::Discovery::Responder)
    })
end

# Plan 1629 ROUTER-6: one `_burl._tcp` advert per attached notebook.
describe "Burl::Router::Hosts discovery" do
  it "advertises each notebook under its own name and path once the router is on the LAN" do
    with_dir do |dir|
      events = [] of String
      hosts = advertising_hosts(dir, events)
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      hosts.serve(settings.attach(make_notebook(dir, "alpha.burl", "Alpha")))
      hosts.serve(settings.attach(make_notebook(dir, "beta.burl", "Beta")))
      events.should be_empty

      hosts.announce(Socket::IPAddress.new("0.0.0.0", 7374))
      adverts = hosts.adverts
      adverts.map(&.base_url).sort.should eq(["http://10.0.0.7:7374/n/alpha/", "http://10.0.0.7:7374/n/beta/"])
      adverts.map(&.display_name).sort.should eq(["alpha on #{Burl::Machine.name(System.hostname)}",
                                                  "beta on #{Burl::Machine.name(System.hostname)}"])
      events.size.should eq(2)

      # A notebook attached afterwards is advertised too, and one detached says goodbye.
      hosts.serve(settings.attach(make_notebook(dir, "gamma.burl", "Gamma"), "third"))
      hosts.adverts.size.should eq(3)
      # Named by the attached name the router keeps unique, not the file.
      hosts.adverts.map(&.display_name).should contain("third on #{Burl::Machine.name(System.hostname)}")
      hosts.unserve("alpha")
      events.last.should contain("close alpha on")
      events.last.should contain("goodbye=true")
      hosts.adverts.size.should eq(2)
      hosts.close
    end
  end

  it "advertises nothing on loopback, the default bind" do
    with_dir do |dir|
      events = [] of String
      hosts = advertising_hosts(dir, events)
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      hosts.serve(settings.attach(make_notebook(dir, "alpha.burl", "Alpha")))
      hosts.announce(Socket::IPAddress.new("127.0.0.1", 7374))
      hosts.adverts.should be_empty
      events.should be_empty
      hosts.close
    end
  end
end

describe "Burl::Router::Run on the LAN (plan 1629, ROUTER-6)" do
  it "advertises the attached notebooks once it is bound to an address that is not loopback" do
    with_dir do |dir|
      events = [] of String
      settings = Burl::Router::Settings.new(File.join(dir, "config"))
      settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
      hosts = advertising_hosts(dir, events)
      service = Burl::Router::Service.new(settings, hosts, File.join(dir, "r.sock"), log: nil)
      running = Burl::Router::Run.start("0.0.0.0", 0, IO::Memory.new, hosts, service)
      begin
        hosts.adverts.map(&.base_url).should eq(["http://10.0.0.7:#{running.address.port}/n/alpha/"])
        events.size.should eq(1)
      ensure
        running.close
      end
    end
  end

  # Plan 1702: a phone's changes come back into a router-served notebook
  # only when that notebook's Receiving tick is on, and the refusal is
  # the host's own "receiving is disabled".
  it "refuses a phone's push until the notebook's receive choice is on, per notebook" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.settings.attach(make_notebook(dir, "beta.burl", "Beta"))
        router.start!

        receive = ->(name : String) do
          headers = HTTP::Headers{Burl::Serve::Host::CODE_HEADER => router.code(name)}
          OnChannel.post("#{router.base}/n/#{name}/receive", headers: headers, body: "")
        end
        advertised = ->(name : String) { router.get("/n/#{name}/roots", router.code(name)).headers[Burl::Serve::Host::RECEIVE_HEADER]? }

        advertised.call("alpha").should eq("off")
        refused = receive.call("alpha")
        refused.status_code.should eq(403)
        refused.headers[Burl::Serve::Host::REFUSAL_HEADER]?.should eq(Burl::Serve::Host::REFUSED_RECEIVE_OFF)

        router.control.call("set-receive", {"name" => "alpha", "on" => "true"})
        advertised.call("alpha").should eq("on")
        # Past the receiving gate now: whatever this empty push gets, it is not that refusal.
        receive.call("alpha").headers[Burl::Serve::Host::REFUSAL_HEADER]?.should_not eq(Burl::Serve::Host::REFUSED_RECEIVE_OFF)
        # The other notebook is unmoved.
        advertised.call("beta").should eq("off")
        receive.call("beta").status_code.should eq(403)
      end
    end
  end

  it "always allows a phone to ask for a fork, with no switch of its own" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.start!
        titles = router.get("/n/alpha#{Burl::Serve::Host::TITLES_ROUTE}", router.code("alpha"))
        titles.status_code.should eq(200)
        titles.body.should contain("Alpha")
      end
    end
  end

  # Plan 1702: what the window's Receiving section and its Held forks page read.
  it "says what a notebook receives, what waits in it, and the forks it holds for a phone, and forgets one" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.settings.attach(make_notebook(dir, "beta.burl", "Beta"))
        router.start!

        arg = {"name" => "alpha"}
        router.control.call("receiving", arg).as_h.transform_values(&.raw).should eq(
          {"receive" => false, "waiting" => 0_i64, "forks" => 0_i64})
        router.control.call("forks", arg).as_a.should be_empty

        # A phone pulls a fork of Alpha: home now holds one for it.
        titles = JSON.parse(router.get("/n/alpha#{Burl::Serve::Host::TITLES_ROUTE}", router.code("alpha")).body)
        stable = titles["notes"].as_a.find! { |note| note["title"].as_s == "Alpha" }["id"].as_s
        pulled = OnChannel.post("#{router.base}/n/alpha#{Burl::Serve::Host::FORK_ROUTE}?note=#{stable}",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => router.code("alpha")})
        pulled.status_code.should eq(200)

        router.control.call("receiving", arg)["forks"].as_i.should eq(1)
        router.control.call("receiving", {"name" => "beta"})["forks"].as_i.should eq(0)
        held = router.control.call("forks", arg).as_a
        held.size.should eq(1)
        held[0]["note"].as_s.should eq(%("Alpha"))
        held[0]["consumed_at"]?.try(&.raw).should be_nil
        held[0]["bytes"].as_i64.should be > 0
        rows = router.control.call("forks", {"name" => "alpha", "sizes" => "no"}).as_a
        rows.map { |row| {row["copy_id"], row["note"], row["bytes"].raw} }
          .should eq(held.map { |row| {row["copy_id"], row["note"], nil} })

        router.control.call("set-receive", {"name" => "alpha", "on" => "true"})
        router.control.call("receiving", arg)["receive"].as_bool.should be_true

        copy = held[0]["copy_id"].as_s
        router.control.call("forget-fork", {"name" => "beta", "copy" => copy})["forgot"].as_bool.should be_false
        router.control.call("forks", arg).as_a.size.should eq(1)
        router.control.call("forget-fork", {"name" => "alpha", "copy" => copy})["forgot"].as_bool.should be_true
        router.control.call("forks", arg).as_a.should be_empty
        router.control.call("receiving", arg)["forks"].as_i.should eq(0)
      end
    end
  end

  # FORK-HELD-PARITY (plan 2184): the bytes the router's listing gives a
  # held fork are the bytes forgetting it frees, a version the note log
  # keeps left out.
  it "gives as a held fork's bytes only what forgetting frees: a version the note log keeps is not held" do
    with_dir do |dir|
      path = File.join(dir, "alpha.burl")
      copy, now = ForkHeldRig.edited_after_fork(path, File.join(dir, "alpha-fork.burl"))
      bytes = 0_i64
      with_router(dir) do |router|
        router.settings.attach(path)
        router.start!
        held = router.control.call("forks", {"name" => "alpha"}).as_a
        held.map(&.["copy_id"].as_s).should eq([copy])
        bytes = held[0]["bytes"].as_i64
      end
      old = ForkHeldRig.old_held(path, copy)[1]
      ForkHeldRig.freed_by_forget(path, copy, now)[1].should eq(bytes)
      old.should be > bytes
    end
  end

  it "counts the changes waiting in a notebook for the person to decide" do
    with_dir do |dir|
      with_router(dir) do |router|
        # Two rows waiting, one from each queue (what the app's footer adds up), left in
        # the closed file the way a drain leaves them.
        path = make_notebook(dir, "alpha.burl", "Alpha")
        notebook = Burl::Database.open(path)
        begin
          note = Burl::Notes.new(notebook.db).all.first
          line = Burl::Blocks.new(notebook.db).of(note.id).first.stable_id
          notebook.db.exec "INSERT INTO imports (import_id, source_kind, fork_root, theirs_root, pre_import_root) " \
                           "VALUES ('spec-1702', 'git', x'00', x'00', x'00')"
          notebook.db.exec "INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) " \
                           "VALUES ('spec-1702', ?, 'spec-1702-1', x'00')", note.stable_id
          notebook.db.exec "INSERT INTO write_conflicts (note_stable_id, block_stable_id, theirs_text) " \
                           "VALUES (?, ?, 'theirs')", note.stable_id, line
          notebook.save
        ensure
          notebook.close
        end
        router.settings.attach(path)
        router.start!
        router.control.call("receiving", {"name" => "alpha"})["waiting"].as_i.should eq(2)
      end
    end
  end

  it "refuses receiving, forks and forget-fork for a notebook that is not attached" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.start!
        expect_raises(Burl::Router::Refused, /no notebook is attached as "ghost"/) { router.control.call("receiving", {"name" => "ghost"}) }
        expect_raises(Burl::Router::Refused, /no notebook is attached as "ghost"/) { router.control.call("forks", {"name" => "ghost"}) }
        expect_raises(Burl::Router::Refused, /no notebook is attached as "ghost"/) { router.control.call("forget-fork", {"name" => "ghost", "copy" => "x"}) }
      end
    end
  end
end

describe "Burl::Router::Hosts#pairs display name (security pass 1, L1)" do
  # L1 (security pass 1): the asker names itself, up to 16 KiB, control
  # characters and all. The listing both consumers read is the cleaned,
  # cut form the Serve pane already shows.
  it "lists a pair request's name as `display_name` cleans it" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.start!
        bad = "evil\e[2J\u202Egnp.exe\n" + ("x" * 500)
        root = Burl::Identity::Root.new("SHA256:asker", Bytes.new(32, 1_u8), bad, "")
        router.hosts.@entries["alpha"].host.@pair_requests.add(root, Bytes.new(64), "192.168.1.9:1").should_not be_nil
        listed = router.hosts.pairs
        listed.size.should eq(1)
        listed.first.asker_name.should eq(Burl::Identity::Link.display_name(bad))
        listed.first.asker_name.should_not contain("\e")
        listed.first.asker_name.size.should be <= Burl::Identity::Link::NAME_MAX
      end
    end
  end

  it "lists a plain name as it was sent (L1, control)" do
    with_dir do |dir|
      with_router(dir) do |router|
        router.settings.attach(make_notebook(dir, "alpha.burl", "Alpha"))
        router.start!
        root = Burl::Identity::Root.new("SHA256:asker", Bytes.new(32, 1_u8), "Pat's phone", "")
        router.hosts.@entries["alpha"].host.@pair_requests.add(root, Bytes.new(64), "192.168.1.9:1")
        router.hosts.pairs.first.asker_name.should eq("Pat's phone")
      end
    end
  end
end
