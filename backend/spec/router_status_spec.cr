require "./spec_helper"
require "../src/burl/router"

# Plan 1629, the router's `status` and `set-lan` control commands (asked for
# by burl-router for the window's status line and the "reach the LAN" tick,
# frames router-1, router-2 and router-8 on REVIEW 1633, and for the macOS
# menu item).
#
# `status` answers what the service is doing now: {host, bind, port,
# all_interfaces, up_seconds, notebooks, serving, lan_saved}. `bind` and
# `port` are what it actually bound; `lan_saved` is the saved choice, so the
# two can differ until the next start. `set-lan` saves the choice in
# `router.json` ("lan", default false: loopback, as ADR-0034 §6 requires),
# answers {lan_saved} and rebinds nothing. A service started with no
# --bind reads it; an explicit --bind wins.

private def with_status_rig(&)
  dir = File.tempname("burl-router-status")
  Dir.mkdir_p(dir)
  saved = {ENV["XDG_CONFIG_HOME"]?, ENV["BURL_ROUTER_SOCKET"]?}
  ENV["XDG_CONFIG_HOME"] = File.join(dir, "config")
  ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "r.sock")
  begin
    yield dir
  ensure
    saved[0] ? (ENV["XDG_CONFIG_HOME"] = saved[0].not_nil!) : ENV.delete("XDG_CONFIG_HOME")
    saved[1] ? (ENV["BURL_ROUTER_SOCKET"] = saved[1].not_nil!) : ENV.delete("BURL_ROUTER_SOCKET")
    FileUtils.rm_rf(dir)
  end
end

private def attach_notebook(dir : String, name : String, paused : Bool = false) : Nil
  path = File.join(dir, "#{name}.burl")
  Burl::Database.create(path).close
  settings = Burl::Router::Settings.new
  settings.attach(path, name)
  settings.pause!(name, true) if paused
end

# A router served with `bind` (nil: whatever is saved), run in a fiber, and
# stopped afterwards through its own `stop` so the fiber ends.
private def with_served(dir : String, bind : String?, &)
  hosts = Burl::Router::Hosts.new(host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")), log: nil)
  socket = Burl::Router::SocketPath.default
  service = Burl::Router::Service.new(Burl::Router::Settings.new, hosts, socket, log: nil)
  ended = Channel(Int32).new
  spawn { ended.send(Burl::Router::Run.serve(bind, 0, IO::Memory.new, hosts, service, log: nil, signals: false)) }
  deadline = Time.instant + 5.seconds
  until File.exists?(socket)
    raise "the service made no socket in 5 s" if Time.instant > deadline
    sleep 10.milliseconds
  end
  control = Burl::Router::Control::Client.new(socket, 2.seconds)
  begin
    yield control
  ensure
    control.call("stop") rescue nil
    select
    when ended.receive
    when timeout(10.seconds)
    end
  end
end

describe "router status" do
  it "answers what the service is doing: its host, what it bound, how long, and how many notebooks serve" do
    with_status_rig do |dir|
      attach_notebook(dir, "a")
      attach_notebook(dir, "b", paused: true)
      with_served(dir, "127.0.0.1") do |control|
        status = JSON.parse(control.call("status").to_json)
        status["host"].as_s.should eq(System.hostname)
        status["bind"].as_s.should eq("127.0.0.1")
        status["port"].as_i.should be > 0
        status["all_interfaces"].as_bool.should be_false
        status["up_seconds"].as_i.should be >= 0
        status["up_seconds"].as_i.should be < 60
        status["notebooks"].as_i.should eq(2)
        status["serving"].as_i.should eq(1)
        status["lan_saved"].as_bool.should be_false
      end
    end
  end

  it "has an empty settings file mean loopback" do
    with_status_rig do |dir|
      Burl::Router::Settings.new.lan?.should be_false
      with_served(dir, nil) do |control|
        status = JSON.parse(control.call("status").to_json)
        status["bind"].as_s.should eq("127.0.0.1")
        status["all_interfaces"].as_bool.should be_false
      end
    end
  end
end

describe "router set-lan" do
  it "saves the choice, keeps the notebooks, and does not rebind a running service" do
    with_status_rig do |dir|
      attach_notebook(dir, "a")
      with_served(dir, nil) do |control|
        control.call("set-lan", {"on" => "true"}).as_h["lan_saved"].as_bool.should be_true
        Burl::Router::Settings.new.lan?.should be_true
        JSON.parse(File.read(Burl::Router::Settings.new.path))["lan"].as_bool.should be_true
        Burl::Router::Settings.new.notebooks.map(&.name).should eq(["a"])

        # Still bound where it started; the saved choice takes effect at the restart.
        status = JSON.parse(control.call("status").to_json)
        status["lan_saved"].as_bool.should be_true
        status["all_interfaces"].as_bool.should be_false
        status["bind"].as_s.should eq("127.0.0.1")

        # A later attach does not lose it.
        attach_notebook(dir, "c")
        Burl::Router::Settings.new.lan?.should be_true

        control.call("set-lan", {"on" => "false"}).as_h["lan_saved"].as_bool.should be_false
        Burl::Router::Settings.new.lan?.should be_false
      end
    end
  end

  it "makes a service started afterwards bind every interface, unless --bind says otherwise" do
    with_status_rig do |dir|
      Burl::Router::Settings.new.lan!(true)
      with_served(dir, nil) do |control|
        status = JSON.parse(control.call("status").to_json)
        status["bind"].as_s.should eq("0.0.0.0")
        status["all_interfaces"].as_bool.should be_true
        status["lan_saved"].as_bool.should be_true
      end
      # An explicit --bind=127.0.0.1 wins over the saved choice.
      with_served(dir, "127.0.0.1") do |control|
        status = JSON.parse(control.call("status").to_json)
        status["bind"].as_s.should eq("127.0.0.1")
        status["all_interfaces"].as_bool.should be_false
        status["lan_saved"].as_bool.should be_true
      end
    end
  end

  it "refuses anything but true or false, in one sentence, and saves nothing" do
    with_status_rig do |dir|
      with_served(dir, "127.0.0.1") do |control|
        expect_raises(Burl::Router::Refused, /"on" must be true or false/) { control.call("set-lan", {"on" => "yes"}) }
        expect_raises(Burl::Router::Refused, /this command needs "on"/) { control.call("set-lan") }
        Burl::Router::Settings.new.lan?.should be_false
        File.exists?(Burl::Router::Settings.new.path).should be_false
      end
    end
  end
end

describe "router lan (CLI)" do
  it "turns it on and off through the running service, and says when it takes effect" do
    with_status_rig do |dir|
      with_served(dir, "127.0.0.1") do |_control|
        printed = IO::Memory.new
        err = IO::Memory.new
        Burl::Router::CLI.run(["lan", "on"], printed, err).should eq(0)
        err.to_s.should eq("")
        printed.to_s.should contain("on")
        printed.to_s.should contain("takes effect when the router service restarts")
        Burl::Router::Settings.new.lan?.should be_true

        printed = IO::Memory.new
        Burl::Router::CLI.run(["lan", "status"], printed, err).should eq(0)
        printed.to_s.should contain("saved: on")
        printed.to_s.should contain("running service: 127.0.0.1")

        Burl::Router::CLI.run(["lan", "off"], IO::Memory.new, err).should eq(0)
        Burl::Router::Settings.new.lan?.should be_false
      end
    end
  end

  it "changes the saved choice with no service running, and says so" do
    with_status_rig do |_dir|
      printed = IO::Memory.new
      err = IO::Memory.new
      Burl::Router::CLI.run(["lan", "on"], printed, err).should eq(0)
      printed.to_s.should contain("the router service is not running")
      Burl::Router::Settings.new.lan?.should be_true

      Burl::Router::CLI.run(["lan", "maybe"], IO::Memory.new, err).should eq(1)
      Burl::Router::Settings.new.lan?.should be_true
    end
  end
end
