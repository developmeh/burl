require "./spec_helper"
require "../src/burl/router"

# Plan 1629, REVIEW 1693 finding 1: with Start at login on and a router already running (started from the menu or
# the window), launchd's `org.burl.router` ran `burl-backend router`, which exited 1 with "a router service is
# already running", and KeepAlive SuccessfulExit=false started it again, forever. A second service that finds the
# first answering has nothing to do and nothing wrong: it says so and exits 0, so launchd lets it go.

private def with_rig(&)
  dir = File.tempname("burl-router-already")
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

private def rig_hosts(dir : String)
  Burl::Router::Hosts.new(host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")), log: nil)
end

describe "a router service started while one is running" do
  it "says so and returns 0, leaving the first one answering" do
    with_rig do |dir|
      socket = Burl::Router::SocketPath.default
      first_hosts = rig_hosts(dir)
      first = Burl::Router::Service.new(Burl::Router::Settings.new, first_hosts, socket, log: nil)
      first_done = Channel(Int32).new
      spawn { first_done.send(Burl::Router::Run.serve("127.0.0.1", 0, IO::Memory.new, first_hosts, first, log: nil, signals: false)) }
      deadline = Time.instant + 5.seconds
      until File.exists?(socket)
        raise "the first service was not up in 5 s" if Time.instant > deadline
        sleep 10.milliseconds
      end

      second_hosts = rig_hosts(dir)
      second = Burl::Router::Service.new(Burl::Router::Settings.new, second_hosts, socket, log: nil)
      log = IO::Memory.new
      Burl::Router::Run.serve("127.0.0.1", 0, IO::Memory.new, second_hosts, second, log: log, signals: false).should eq(0)
      log.to_s.should contain("a router service is already running")

      # The first is still the one that answers, and it still stops when asked.
      Burl::Router::Control::Client.new(socket, 2.seconds).call("list").should_not be_nil
      Burl::Router::Control::Client.new(socket, 2.seconds).call("stop")
      select
      when code = first_done.receive then code.should eq(0)
      when timeout(10.seconds) then raise "the first service did not stop"
      end
    end
  end

  it "still refuses a path that exists and is not a socket (control: only a service that answers is let go)" do
    with_rig do |dir|
      socket = Burl::Router::SocketPath.default
      File.write(socket, "not a socket")
      hosts = rig_hosts(dir)
      service = Burl::Router::Service.new(Burl::Router::Settings.new, hosts, socket, log: nil)
      expect_raises(Burl::Router::Refused, /not a socket/) do
        Burl::Router::Run.serve("127.0.0.1", 0, IO::Memory.new, hosts, service, log: nil, signals: false)
      end
    end
  end
end
