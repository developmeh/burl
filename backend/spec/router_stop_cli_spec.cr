require "./spec_helper"
require "../src/burl/router"

# Plan 1629 backlog: `burl-backend router stop`, the terminal's way to the
# `stop` control command the router window and the macOS helper already
# send. `stop` with no arguments stops the service. `stop NAME KEY` is
# still one key's Stop in one notebook, and any other count is a usage
# error that stops nothing: a mistyped `stop NAME` must not take the
# whole router down.

private def with_cli_rig(&)
  dir = File.tempname("burl-router-stop-cli")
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

# A router service running in a fiber; yields the channel its exit status
# arrives on, and stops it at the end if the example did not.
private def with_running_service(dir : String, &)
  socket = Burl::Router::SocketPath.default
  hosts = Burl::Router::Hosts.new(host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")), log: nil)
  service = Burl::Router::Service.new(Burl::Router::Settings.new, hosts, socket, log: nil)
  ended = Channel(Int32).new(1)
  spawn { ended.send(Burl::Router::Run.serve("127.0.0.1", 0, IO::Memory.new, hosts, service, log: nil, signals: false)) }
  deadline = Time.instant + 5.seconds
  until File.exists?(socket)
    raise "the service was not up in 5 s" if Time.instant > deadline
    sleep 10.milliseconds
  end
  begin
    yield socket, ended
  ensure
    Burl::Router::Control::Client.new(socket, 2.seconds).call("stop") rescue nil
  end
end

private def ended_within(ended : Channel(Int32), span : Time::Span) : Int32?
  select
  when code = ended.receive then code
  when timeout(span) then nil
  end
end

describe "router stop (CLI)" do
  it "with no arguments stops the running service, which ends with status 0, and says so" do
    with_cli_rig do |dir|
      with_running_service(dir) do |_socket, ended|
        printed = IO::Memory.new
        err = IO::Memory.new
        Burl::Router::CLI.run(["stop"], printed, err).should eq(0)
        printed.to_s.should contain("stopping the router service")
        ended_within(ended, 5.seconds).should eq(0)
      end
    end
  end

  it "with no service running says so and exits 1" do
    with_cli_rig do |_dir|
      printed = IO::Memory.new
      err = IO::Memory.new
      Burl::Router::CLI.run(["stop"], printed, err).should eq(1)
      err.to_s.should contain("not running")
    end
  end

  it "start with no arguments is a usage error too: only stop has the service form" do
    with_cli_rig do |dir|
      with_running_service(dir) do |_socket, ended|
        printed = IO::Memory.new
        err = IO::Memory.new
        Burl::Router::CLI.run(["start"], printed, err).should eq(1)
        err.to_s.should contain("usage:")
        ended_within(ended, 500.milliseconds).should be_nil
      end
    end
  end

  it "with one argument is a usage error and leaves the service running (the absence control)" do
    with_cli_rig do |dir|
      with_running_service(dir) do |_socket, ended|
        printed = IO::Memory.new
        err = IO::Memory.new
        Burl::Router::CLI.run(["stop", "a"], printed, err).should eq(1)
        err.to_s.should contain("usage:")
        ended_within(ended, 500.milliseconds).should be_nil
      end
    end
  end
end
