require "./spec_helper"
require "../src/burl/router"

# Plan 1629, the router's `stop` control command (asked for by burl-router
# for the macOS menu bar item, whose Quit also stops the service, REVIEW
# 1679 M2 = B). `{"cmd":"stop"}` takes no arguments and answers ok; the
# service then shuts down the way a SIGTERM does (the listeners, the
# control socket and each notebook closed, compacting what needs it) and
# the process ends with status 0, so that launchd, which restarts an agent
# only after a crash, does not start it again. Stop detaches nothing.
#
# `Run.serve` is what `Run.call` blocks in: it starts the service, waits
# until something stops it (a signal, or this command) and returns the exit
# status, so a spec can run it in a fiber.

private def with_stop_rig(&)
  dir = File.tempname("burl-router-stop")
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

private def attached_notebook(dir : String, name : String) : Nil
  path = File.join(dir, "#{name}.burl")
  Burl::Database.create(path).close
  Burl::Router::Settings.new.attach(path, name)
end

describe "router stop" do
  it "answers ok, then the service ends with status 0, the control socket gone and the attached notebooks still attached" do
    with_stop_rig do |dir|
      attached_notebook(dir, "a")
      attached_notebook(dir, "b")
      socket = Burl::Router::SocketPath.default
      hosts = Burl::Router::Hosts.new(host_key: Burl::Serve::HostKey.generate,
        identity: Burl::Identity::Store.new(File.join(dir, "identity")),
        stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")), log: nil)
      service = Burl::Router::Service.new(Burl::Router::Settings.new, hosts, socket, log: nil)

      ended = Channel(Int32).new
      spawn { ended.send(Burl::Router::Run.serve("127.0.0.1", 0, IO::Memory.new, hosts, service, log: nil, signals: false)) }
      deadline = Time.instant + 5.seconds
      until File.exists?(socket) && hosts.state("a") == "serving" && hosts.state("b") == "serving"
        raise "the service was not serving in 5 s" if Time.instant > deadline
        sleep 10.milliseconds
      end

      answer = Burl::Router::Control::Client.new(socket, 2.seconds).call("stop")
      answer.should_not be_nil

      status = select
      when code = ended.receive then code
      when timeout(10.seconds) then -1
      end
      status.should eq(0)
      File.exists?(socket).should be_false
      # Closed the way a signal closes it: nothing is served any more.
      hosts.state("a").should be_nil
      hosts.state("b").should be_nil
      # Stop detaches nothing.
      Burl::Router::Settings.new.notebooks.map(&.name).should eq(["a", "b"])
      # And a second stop finds nobody.
      expect_raises(Burl::Router::Control::Down) { Burl::Router::Control::Client.new(socket, 2.seconds).call("stop") }
    end
  end

  it "is the existing Down error when no service is running" do
    with_stop_rig do |dir|
      expect_raises(Burl::Router::Control::Down) do
        Burl::Router::Control::Client.new(Burl::Router::SocketPath.default, 2.seconds).call("stop")
      end
    end
  end
end
