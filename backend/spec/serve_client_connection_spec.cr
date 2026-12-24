require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/phone_engine"
require "./support/unnamed_callers"

# Plan 2622, CH2: every connection burl makes to a host is opened in
# `serve/client_connection.cr`. Helpers are prefixed `scc_`.

private SCC_OPENS = /\b(HTTP::Client\.(new|get|post|put|head|exec)|TCPSocket\.new)\b/

private def scc_openers(dir : String) : Array(String)
  Dir.glob(File.join(dir, "**", "*.cr")).select do |path|
    File.read_lines(path).any? { |line| !line.lstrip.starts_with?('#') && line.matches?(SCC_OPENS) }
  end.map { |path| path.lchop("#{dir}/") }.sort!
end

# A listener that takes one connection, hands its request's lines to the
# block, and answers what the block returns.
private def scc_answering(answer : Proc(Array(String), String), &)
  server = TCPServer.new("127.0.0.1", 0)
  spawn do
    while tcp = server.accept?
      socket = nil
      begin
        socket = StandIn.accept(tcp, Burl::Serve::HostKeyPair.generate)
        lines = [] of String
        while (line = socket.gets) && !line.empty?
          lines << line
        end
        socket << answer.call(lines)
        socket.flush
      rescue IO::Error
      ensure
        socket ? socket.close : tcp.close
      end
    end
  end
  begin
    yield server.local_address.port
  ensure
    server.close
  end
end

describe "the connections burl makes to a host" do
  # `discovery/lister.cr` asks whether a computer met before is there, with
  # nothing in the question, and is the one other file that opens one.
  it "are opened in one file" do
    burl = File.expand_path("../src/burl", __DIR__)
    openers = scc_openers(burl).select { |path| path.starts_with?("serve/") || path.starts_with?("phone_") || path.starts_with?("discovery/") }
    openers.should eq(["discovery/lister.cr", "serve/client_connection.cr"])
  end

  # A code may go to a computer that was never identified, because a person
  # typed it for a first meeting: adding a person, by `GET /pair`, and
  # `.identify`. Both ask `.first_expected` for the key, and nothing else does.
  it "name the computer that was identified, except where a code meets one for the first time" do
    burl = File.join(__DIR__, "..", "src", "burl")
    unnamed_callers(burl).should be_empty
    first = Dir.glob(File.join(burl, "**", "*.cr")).select do |path|
      File.read_lines(path).any? { |line| line.matches?(/\A(?!\s*#).*(?<!def self\.)\bfirst_expected\(/) }
    end
    first.map(&.lchop("#{burl}/")).sort!.should eq(["serve/client.cr", "serve/client_person_pair.cr"])
  end

  it "name the host and port in the request, as an address with brackets does" do
    asked = [] of String
    scc_answering(->(lines : Array(String)) { asked.concat(lines); "HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n" }) do |port|
      expect_raises(Burl::Serve::Client::Refused) { Burl::Serve::Client.identify("http://127.0.0.1:#{port}", "123456") }
      asked.first.should eq("GET /host HTTP/1.1")
      asked.should contain("Host: 127.0.0.1:#{port}")
    end
  end

  # A connection that is lost is lost: the request is not sent again, and
  # the caller is told of the loss as it is.
  it "send a request once, and say how the connection was lost" do
    {true, false}.each do |reset|
      taken = 0
      server = TCPServer.new("127.0.0.1", 0)
      spawn do
        while tcp = server.accept?
          taken += 1
          socket = StandIn.accept(tcp, Burl::Serve::HostKeyPair.generate)
          while (line = socket.gets) && !line.empty?
          end
          # With no time to linger, a close resets the connection.
          tcp.linger = 0 if reset
          tcp.close
        end
      end
      begin
        expect_raises(IO::Error) { Burl::Serve::Client.identify("http://127.0.0.1:#{server.local_address.port}", "123456") }
        taken.should eq(1)
      ensure
        server.close
      end
    end
  end

  it "say there is no answer when nothing listens, for a request and for a whole file" do
    port = TCPServer.open("127.0.0.1", 0, &.local_address.port)
    base = "http://127.0.0.1:#{port}"
    with_test_db do |db|
      copy = File.tempname("scc-copy", ".burl")
      begin
        db.publish_snapshot_to(copy)
        expect_raises(Burl::Serve::Client::Unreachable) { Burl::Serve::Client.send(base, "123456", copy) }
      ensure
        File.delete?(copy)
      end
    end
    expect_raises(Socket::ConnectError) { Burl::Serve::Client.identify(base, "123456") }
  end
end
