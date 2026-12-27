require "../spec_helper"
require "../../src/burl/router"
require "../identity_spec"

# The router specs' shared rig (plan 1629, ROUTER-3 and ROUTER-8): a router with
# notebooks attached, a home key and a phone key in a real ssh-agent in a
# scratch HOME, and a caller whose identity the CLI signs through.

# How far ahead of the real clock a movable rig's router reads its codes.
class PairClock
  property ahead = Time::Span.zero
end

class PairRig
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

  @server : HTTP::Server
  @clock : PairClock? = nil

  # `held` names the notebooks whose file already holds the phone's root,
  # linked with nobody: a key a notebook knows and does not link. A
  # `movable` rig's router is given a clock that `#next_code!` moves;
  # without it the router keeps its own.
  def initialize(@dir : String, @agent : IdentitySpecAgent, names : Array(String), held : Array(String) = [] of String,
                 movable : Bool = false)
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
      # One note, so a copy of the notebook shares a tree with it and can be sent back (ROUTER-8).
      created = Burl::Database.create(path)
      begin
        Burl::Notes.new(created.db).create(nil, "Start", body: "Start")
        created.save
      ensure
        created.close
      end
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
    host_key = Burl::Serve::HostKey.generate
    @hosts = if movable
               clock = @clock = PairClock.new
               Burl::Router::Hosts.new(host_key: host_key, identity: service_store,
                 stopped: Burl::Serve::Stopped.new, log: nil, clock: -> { Time.utc + clock.ahead })
             else
               Burl::Router::Hosts.new(host_key: host_key, identity: service_store,
                 stopped: Burl::Serve::Stopped.new, log: nil)
             end
    socket = Burl::Router::SocketPath.default
    @service = Burl::Router::Service.new(Burl::Router::Settings.new, @hosts, socket, log: nil)
    @control = Burl::Router::Control::Client.new(socket, 2.seconds)
    hosts = @hosts
    @server = StandIn.on_channel(hosts.host_key.pair) { |context| hosts.call(context) }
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

  # Shows `name`'s code, as Show a code does (plan 2583, PF1), and reads it.
  def code(name : String) : String
    @hosts.show_code(name).code.not_nil!
  end

  # Waits until `name`'s code is another than the one it shows now: at once
  # on a movable rig, and as long as the real code takes otherwise.
  def next_code!(name : String) : Nil
    spent = code(name)
    if clock = @clock
      clock.ahead += Burl::Totp::STEP_SECONDS.seconds
      raise "the code did not change with the clock" if code(name) == spent
    else
      until code(name) != spent
        sleep 250.milliseconds
      end
    end
  end

  # The phone asks to pair with `name` the way the app does, with the host key
  # it met there (as phone_pair.cr and ui app_pair.cr pass the key /host proved).
  def ask(name : String, root : Burl::Identity::Root = @phone) : Burl::Serve::Client::PairTicket
    home = Burl::Serve::Client.pair_home(url(name), code(name), met: OnChannel.met(url(name)))
    Burl::Serve::Client.pair_request(url(name), @agent.store.signer(root), spec_checked(home), @hosts.host_key.pair.public_key)
  end

  # The phone's signed read of `name`: its status code and its refusal kind.
  def signed_roots(name : String, root : Burl::Identity::Root = @phone) : {Int32, String?}
    credential = Burl::Serve::Client::Signed.new(@agent.store.signer(root), @hosts.host_key.pair.fingerprint)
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

def with_pair_rig(names = ["a", "b"], held = [] of String, movable = false, &)
  dir = File.tempname("burl-router-pair")
  Dir.mkdir_p(dir)
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["BURL_ROUTER_SOCKET"]?}
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "r.sock")
  agent = IdentitySpecAgent.new
  rig = nil
  begin
    rig = PairRig.new(dir, agent, names, held, movable)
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
