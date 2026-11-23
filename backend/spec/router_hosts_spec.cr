require "./spec_helper"
require "../src/burl/router"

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
    @server = HTTP::Server.new { |context| hosts.call(context) }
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

  def code(name : String) : String
    @hosts.codes.find! { |(served, _, _)| served == name }[1]
  end

  def get(path : String, code : String? = nil) : HTTP::Client::Response
    headers = code ? HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code} : HTTP::Headers.new
    HTTP::Client.get("#{@base}#{path}", headers: headers)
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
        row["detail"].as_s.should contain("reject it as newer")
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

        Burl::Router::Run.print_codes(hosts, printed)
        code = hosts.codes.find! { |(name, _, _)| name == "alpha" }[1]
        printed.to_s.should match(/^code #{code}  alpha \(\d+s\)$/m)
        printed.to_s.should_not contain("paused (")

        response = HTTP::Client.get("http://127.0.0.1:#{running.address.port}/n/alpha/roots",
          headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => code})
        response.status_code.should eq(200)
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
    source_address: -> { "10.0.0.7".as(String?) },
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
end
