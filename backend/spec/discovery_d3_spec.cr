require "./spec_helper"
require "../src/burl/serve"

# Plan 411 slice D3: discovery joins and announces on every interface
# that can carry the group, not only the one the routing table picks.
# Nothing here opens a multicast socket. The wire half is arms 10 to 10c
# of `spec/discovery/netns-serve.sh`.

private alias D3Interfaces = Burl::Discovery::Interfaces
private alias D3Interface = Burl::Discovery::Interface

private def d3_entry(name : String, flags : UInt32, address : String, mask : UInt32 = 0xFFFFFF00_u32)
  ip = Burl::Discovery::OnLink.parse(address) || raise "not IPv4: #{address}"
  D3Interfaces::Entry.new(name, flags, ip, mask)
end

private def d3_choice(*interfaces : D3Interface) : D3Interfaces::Choice
  D3Interfaces::Choice.new(interfaces.to_a, [D3Interfaces::Skipped.new("wg0", "point-to-point")])
end

# Records which interface each announcement left by and the address it
# named, as "<interface> <address>", or "routed" when none was set.
private class InterfaceRecordingResponder < Burl::Discovery::Responder
  getter sent = [] of String
  @at = "routed"

  protected def point_at(socket : UDPSocket, interface : Burl::Discovery::Interface) : Nil
    @at = interface.name
  end

  protected def transmit(socket : UDPSocket, bytes : Bytes) : Nil
    advert = Burl::Discovery::Advert.from_packet?(Burl::Discovery::Message.decode(bytes))
    @sent << "#{@at} #{advert.try(&.addresses.first?)}"
    @at = "routed"
  end
end

# Opens no socket; records the interfaces each responder was given.
private class D3FakeResponder < Burl::Discovery::Responder
  def initialize(advert : Burl::Discovery::Advert, @events : Array(String))
    super(advert, log: nil)
  end

  def open(bind_address : String = "0.0.0.0", port : Int32 = Burl::Discovery::PORT) : Nil
    @events << "open #{interfaces.map(&.address).join(",")}"
  end

  def start : Nil
  end

  def close(goodbye say_goodbye : Bool = true) : Nil
  end
end

private def d3_advert : Burl::Discovery::Advert
  Burl::Discovery::Advert.serving("notes", "nixos", "SHA256:ab12" + "A" * 39, 7373_u16, "127.0.0.1")
end

private def d3_recording_responder(interfaces : Array(D3Interface)) : InterfaceRecordingResponder
  responder = InterfaceRecordingResponder.new(d3_advert, log: nil)
  responder.interfaces = interfaces
  plain = UDPSocket.new(Socket::Family::INET)
  plain.bind("127.0.0.1", 0)
  responder.attach(plain)
  responder
end

describe "Burl::Discovery::Interfaces.choose" do
  it "uses every up interface that carries multicast, and says why it left out each other one" do
    up = Burl::Discovery::OnLink::IFF_UP
    mc = D3Interfaces::IFF_MULTICAST
    choice = D3Interfaces.choose([
      d3_entry("lo", up | D3Interfaces::IFF_LOOPBACK | mc, "127.0.0.1", 0xFF000000_u32),
      d3_entry("wlan0", up | mc, "192.168.1.42"),
      d3_entry("wlan0", up | mc, "192.168.7.9"),
      d3_entry("eth1", up | mc, "10.96.0.1"),
      d3_entry("wg0", up | Burl::Discovery::OnLink::IFF_POINTOPOINT, "10.8.0.2"),
      d3_entry("eth2", mc, "10.95.0.1"),
      d3_entry("dummy0", up, "10.94.0.1"),
      d3_entry("odd0", up | mc, "10.93.0.1", 0_u32),
    ])
    # wlan0's first address is the one announced on it, once.
    choice.joined.map { |i| "#{i.name} #{i.address}" }.should eq(["wlan0 192.168.1.42", "eth1 10.96.0.1"])
    choice.skipped.map { |s| "#{s.name}: #{s.reason}" }.should eq([
      "lo: loopback", "wg0: point-to-point", "eth2: down", "dummy0: no multicast", "odd0: netmask wider than /8",
    ])
  end
end

describe "Burl::Discovery::Responder on several interfaces" do
  it "announces once on each interface, each naming that interface's own address" do
    responder = d3_recording_responder([D3Interface.at("192.168.1.42", "wlan0"), D3Interface.at("10.96.0.1", "eth1")])
    responder.sent.should eq(["wlan0 192.168.1.42", "eth1 10.96.0.1"])
    responder.goodbye
    responder.sent.last(2).should eq(["wlan0 192.168.1.42", "eth1 10.96.0.1"])
    responder.close(goodbye: false)
  end

  # The control: what every responder did before slice D3.
  it "with no interfaces, announces once as the routing table picks, at the advert's address" do
    responder = d3_recording_responder([] of D3Interface)
    responder.sent.should eq(["routed 127.0.0.1"])
    responder.close(goodbye: false)
  end
end

describe "a serve on all interfaces, on two networks" do
  it "gives its responder the interfaces it read" do
    with_test_db do |db|
      events = [] of String
      log = IO::Memory.new
      host = Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: log,
        interfaces: -> { d3_choice(D3Interface.at("10.0.0.1", "eth0")) },
        address_poll: 1.hour,
        responder_for: ->(advert : Burl::Discovery::Advert) {
          D3FakeResponder.new(advert, events).as(Burl::Discovery::Responder)
        })
      host.announce(Socket::IPAddress.new("0.0.0.0", 7373))
      events.should eq(["open 10.0.0.1"])
      host.close
    end
  end

  it "re-announces on both networks when a second one appears, naming both in its log" do
    with_test_db do |db|
      events = [] of String
      log = IO::Memory.new
      both = false
      host = Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: log,
        interfaces: -> {
          both ? d3_choice(D3Interface.at("10.0.0.1", "eth0"), D3Interface.at("10.0.1.1", "eth1")) : d3_choice(D3Interface.at("10.0.0.1", "eth0"))
        },
        address_poll: 1.hour,
        responder_for: ->(advert : Burl::Discovery::Advert) {
          D3FakeResponder.new(advert, events).as(Burl::Discovery::Responder)
        })
      host.announce(Socket::IPAddress.new("0.0.0.0", 7373))
      both = true
      host.follow_address!
      events.should eq(["open 10.0.0.1", "open 10.0.0.1,10.0.1.1"])
      log.to_s.should contain("address changed from 10.0.0.1 to 10.0.0.1, 10.0.1.1")
      host.close
    end
  end

  it "reports the interfaces it chose as a span, with names and counts and no address" do
    with_test_db do |db|
      collected = [] of Burl::OTel::Span
      sink = ->(span : Burl::OTel::Span) { collected << span; nil }
      Burl::Trace.with_tracer(Burl::OTel::Tracer.new(sink)) do
        host = Burl::Serve::Host.new(db, Burl::Serve::Gate.new, log: nil,
          interfaces: -> { d3_choice(D3Interface.at("10.0.0.1", "eth0"), D3Interface.at("10.0.1.1", "eth1")) },
          address_poll: 1.hour,
          responder_for: ->(advert : Burl::Discovery::Advert) {
            D3FakeResponder.new(advert, [] of String).as(Burl::Discovery::Responder)
          })
        host.announce(Socket::IPAddress.new("0.0.0.0", 7373))
        host.close
      end
      span = collected.find { |s| s.name == "burl.discovery.interfaces" } || raise "no burl.discovery.interfaces span"
      span.attributes["burl.discovery.who"].should eq("serve")
      span.attributes["burl.discovery.joined"].should eq(["eth0", "eth1"])
      span.attributes["burl.discovery.joined_count"].should eq(2)
      span.attributes["burl.discovery.skipped"].should eq(["wg0: point-to-point"])
      # Neither spec address is this machine's routed one, so the old rule
      # would have missed both.
      span.attributes["burl.discovery.routed_would_miss"].should eq(2)
      span.attributes.each do |key, value|
        value.to_s.should_not match(/\b\d+\.\d+\.\d+\.\d+\b/), "#{key} carries an address"
      end
    end
  end
end
