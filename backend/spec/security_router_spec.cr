require "./spec_helper"
require "../src/burl/router"

# The router's control socket, from the side that connects to it: a
# client, and a service that finds the socket already answered. Each asks
# the kernel which user is on the other end. A stand-in server in this
# process answers as a service would; the user expected is set one off
# this process's own, which is how `router_service_spec.cr` proves the
# service's own refusal.

# A socket in a fresh directory that accepts and answers every request
# line with an empty list. Yields its path and the lines it was sent.
private def secr_answering(&)
  dir = File.tempname("burl-secr")
  Dir.mkdir_p(dir)
  path = File.join(dir, "r.sock")
  server = UNIXServer.new(path)
  asked = [] of String
  done = Channel(Nil).new
  spawn do
    while client = server.accept?
      client.read_timeout = 2.seconds
      line = client.gets rescue nil
      if line
        asked << line
        client << %({"ok":true,"result":[]}) << '\n'
      end
      client.close
    end
    done.send(nil)
  end
  begin
    yield path, asked
  ensure
    server.close
    done.receive
    FileUtils.rm_rf(dir)
  end
end

describe "Burl::Router::Control::Client and who answers at the socket" do
  it "sends no command to a socket another user answers at" do
    secr_answering do |path, asked|
      client = Burl::Router::Control::Client.new(path, 2.seconds)
      client.expected_uid = Burl::PeerUid.own + 1
      expect_raises(Burl::Router::Refused, Burl::CodeWords::ROUTER_OTHER) { client.call("pairs") }
      Fiber.yield
      asked.should be_empty
    end
  end

  it "control: sends the command to a socket its own user answers at" do
    secr_answering do |path, asked|
      Burl::Router::Control::Client.new(path, 2.seconds).call("pairs").as_a.should be_empty
      asked.size.should eq(1)
    end
  end
end

describe "Burl::Router::Service#start and a socket that already answers" do
  it "does not take a socket another user answers at for a running router" do
    secr_answering do |path, _asked|
      settings = Burl::Router::Settings.new(File.join(File.dirname(path), "config"))
      service = Burl::Router::Service.new(settings, socket_path: path, log: nil)
      service.expected_uid = Burl::PeerUid.own + 1
      refused = expect_raises(Burl::Router::Refused, Burl::CodeWords::ROUTER_OTHER) { service.start }
      refused.should_not be_a(Burl::Router::AlreadyRunning)
      File.exists?(path).should be_true
    end
  end

  it "control: says already running for a socket its own user answers at" do
    secr_answering do |path, _asked|
      settings = Burl::Router::Settings.new(File.join(File.dirname(path), "config"))
      service = Burl::Router::Service.new(settings, socket_path: path, log: nil)
      expect_raises(Burl::Router::AlreadyRunning) { service.start }
    end
  end
end
