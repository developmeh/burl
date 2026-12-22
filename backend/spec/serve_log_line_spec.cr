require "./spec_helper"
require "../src/burl/serve"

# Every backend spec shares one binary, so helpers are prefixed `sll_`.

# What a host on loopback logs, and its answers, when it is sent each of
# `requests`, written byte for byte. A request after `CODE ` is sent with the
# host's code.
private def sll_logged(*requests : String) : {Array(String), String}
  log = IO::Memory.new
  answers = [] of String
  with_test_db do |db|
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: log, forks_enabled: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      uri = URI.parse(host.base_url)
      requests.each do |request|
        coded = request.starts_with?("CODE ") # a burl sends it, so on the channel
        socket = coded ? OnChannel.socket(uri.host.not_nil!, uri.port.not_nil!) : TCPSocket.new(uri.host.not_nil!, uri.port.not_nil!).tap { |tcp| tcp.read_timeout = 10.seconds }
        begin
          socket << request.lchop("CODE ") << " HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n"
          socket << Burl::Serve::Host::CODE_HEADER << ": " << gate.code << "\r\n" if coded
          socket << "\r\n"
          socket.flush
          answers << socket.gets_to_end.lines.first
        ensure
          socket.close
        end
      end
    ensure
      host.close
    end
  end
  {answers, log.to_s}
end

describe "a host's log" do
  it "prints a control character in a request's path as its escape, with a code asked for or not" do
    answers, log = sll_logged("GET /a\e[2Jb", "PUT /c\rd", "PUT /e\u009Bf\u007F")
    answers.map(&.split[1]).should eq(["401", "404", "404"])
    log.should contain("burl-serve: 401 /a\\e[2Jb -- ")
    log.should contain("burl-serve: 404 /c\\rd -- no such route\n")
    log.should contain("burl-serve: 404 /e\\u009Bf\\u007F -- no such route\n")
    log.each_char.reject('\n').any?(&.control?).should be_false
  end

  it "prints the start of a long path, and still says why" do
    _, log = sll_logged("PUT /#{"a" * 5000}")
    log.should eq("burl-serve: 404 /#{"a" * 199}... -- no such route\n")
  end

  it "prints a control character in what a request names as its escape" do
    answers, log = sll_logged("CODE GET /fresh?note=a%1B%5B2J%0Ab&have=c")
    answers.map(&.split[1]).should eq(["404"])
    log.should eq("burl-serve: 404 /fresh -- no note a\\e[2J\\nb on this host\n")
  end

  it "prints an ordinary path as it is" do
    _, log = sll_logged("PUT /n/caf%C3%A9")
    log.should eq("burl-serve: 404 /n/caf%C3%A9 -- no such route\n")
  end
end

describe Burl::Serve::LogLine do
  it "is one line of printable text" do
    Burl::Serve::LogLine.of("a\nb\tc\e[0m \"d\" \\ é").should eq("a\\nb\\tc\\e[0m \"d\" \\ é")
    Burl::Serve::LogLine.of("a\xFFb").should eq("a\uFFFDb")
  end

  it "has a bounded length" do
    Burl::Serve::LogLine.of("x" * 1000).should eq("x" * 1000)
    Burl::Serve::LogLine.of("x" * 1001).should eq("#{"x" * 1000}...")
  end
end
