require "./spec_helper"
require "socket"
require "../src/burl/discovery/notebook_look"

# The look for the computers that serve one notebook (plan 187, slice
# LINKHOME part 4). Heard here over two UDP sockets on 127.0.0.1: one asks, one
# answers as a computer would.

private HINT = "0a1b2c3d"
private FP   = "SHA256:#{"a" * 43}"

private def look_advert(instance : String, port : Int32, fp : String = FP, id : String = "#{HINT}#{"0" * 24}") : Burl::Discovery::Advert
  Burl::Discovery::Advert.new(instance, "studio-mac.local", port.to_u16, ["192.0.2.14"], fingerprint: fp,
    hint: id[0, 8])
end

private def with_look(recent = [] of Burl::Discovery::Lister::Recent, own : String? = nil, &)
  answering = UDPSocket.new
  answering.bind("127.0.0.1", 0)
  asking = UDPSocket.new
  asking.bind("127.0.0.1", 0)
  begin
    browser = Burl::Discovery::Browser.new(nil, answering.local_address.port,
      group: "127.0.0.1", socket: asking,
      interfaces: -> { Burl::Discovery::Interfaces::Choice.new([] of Burl::Discovery::Interface, [] of Burl::Discovery::Interfaces::Skipped) })
    look = Burl::Discovery::NotebookLook.new(HINT, browser, recent: recent, own_fingerprint: own)
    yield look, answering, asking.local_address
  ensure
    answering.close
    asking.close
  end
end

private def look_reply(socket : UDPSocket, to : Socket::IPAddress, advert : Burl::Discovery::Advert) : Nil
  socket.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(*advert.hint_records)), to)
end

describe "the look for one notebook on the network" do
  it "lists a computer that answers, at the address its answer came from" do
    with_look do |look, computer, asker|
      look_reply(computer, asker, look_advert("research on studio-mac", 8080))
      found = look.run(within: 300.milliseconds)
      found.asked.should be_true
      found.computers.map { |c| {c.name, c.base_url, c.met} }.should eq([{"research on studio-mac", "http://127.0.0.1:8080", false}])
    end
  end

  # A home's fingerprint is public, so stating it proves nothing. A met row's
  # address is a pinned host, whose key check_pin! holds the fetch to.
  it "says a computer is met only at the address a recent host of that key is recorded at" do
    {"127.0.0.1" => true, "192.0.2.14" => false, "studio-mac" => false}.each do |recorded, met|
      recent = [Burl::Discovery::Lister::Recent.new(recorded, 8080_u16, "studio-mac", Time.utc, fingerprint: FP)]
      with_look(recent: recent) do |look, computer, asker|
        look_reply(computer, asker, look_advert("research on studio-mac", 8080))
        look.run(within: 300.milliseconds).computers.map(&.met).should eq([met])
      end
    end
  end

  it "shows two answers, each once, and picks none" do
    with_look do |look, computer, asker|
      2.times do
        look_reply(computer, asker, look_advert("research on studio-mac", 8080))
        look_reply(computer, asker, look_advert("research on nixos", 8081, "SHA256:#{"b" * 43}"))
      end
      look.run(within: 300.milliseconds).computers.map(&.name).sort!.should eq(["research on nixos", "research on studio-mac"])
    end
  end

  # A short window cuts the last row off, so a met one is never the one cut
  # for a computer not met.
  it "lists a computer met before ahead of one that answered first" do
    recent = [Burl::Discovery::Lister::Recent.new("127.0.0.1", 8080_u16, "studio-mac", Time.utc, fingerprint: FP)]
    with_look(recent: recent) do |look, computer, asker|
      look_reply(computer, asker, look_advert("research on nixos", 8081, "SHA256:#{"b" * 43}"))
      look_reply(computer, asker, look_advert("research on studio-mac", 8080))
      found = look.run(within: 300.milliseconds)
      found.computers.map { |c| {c.name, c.met} }.should eq([{"research on studio-mac", true}, {"research on nixos", false}])
    end
  end

  it "lists nothing for this computer's own answer" do
    with_look(own: FP) do |look, computer, asker|
      look_reply(computer, asker, look_advert("research on studio-mac", 8080))
      look.run(within: 300.milliseconds).computers.should be_empty
    end
  end

  it "lists nothing from an answer under the plain service type" do
    with_look do |look, computer, asker|
      computer.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(*look_advert("studio-mac", 8080).records)), asker)
      look.run(within: 300.milliseconds).computers.should be_empty
    end
  end
end

describe "what the look leaves behind" do
  it "connects to no computer it was told of, and closes its browser" do
    met = TCPServer.new("127.0.0.1", 0)
    met.read_timeout = 200.milliseconds
    recent = [Burl::Discovery::Lister::Recent.new("127.0.0.1", met.local_address.port.to_u16, "studio-mac", Time.utc,
      fingerprint: FP)]
    begin
      answering = UDPSocket.new
      answering.bind("127.0.0.1", 0)
      asking = UDPSocket.new
      asking.bind("127.0.0.1", 0)
      browser = Burl::Discovery::Browser.new(nil, answering.local_address.port,
        group: "127.0.0.1", socket: asking,
        interfaces: -> { Burl::Discovery::Interfaces::Choice.new([] of Burl::Discovery::Interface, [] of Burl::Discovery::Interfaces::Skipped) })
      look_reply(answering, asking.local_address, look_advert("research on studio-mac", met.local_address.port))
      found = Burl::Discovery::NotebookLook.new(HINT, browser, recent: recent).run(within: 300.milliseconds)
      found.computers.map(&.met).should eq([true])
      browser.open?.should be_false
      expect_raises(IO::TimeoutError) { met.accept }
    ensure
      answering.try(&.close)
      met.close
    end
  end
end
