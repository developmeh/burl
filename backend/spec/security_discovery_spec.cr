require "./spec_helper"
require "../src/burl/serve"

# The live `Lister` and `Advert` against announcements sent on loopback.
# Each sender binds its own 127.0.0.x, so a listing can tell where an
# announcement came from. Nothing leaves the machine.

private SDISC_FP = "SHA256:sd00" + "D" * 39

private def sdisc_fp(i : Int32) : String
  "SHA256:#{i.to_s.rjust(4, '0')}" + "E" * 39
end

private SDISC_LISTERS = [] of Burl::Discovery::Lister

private def sdisc_track(lister : Burl::Discovery::Lister) : Burl::Discovery::Lister
  SDISC_LISTERS << lister
  lister
end

Spec.after_each do
  SDISC_LISTERS.each(&.close)
  SDISC_LISTERS.clear
end

# An open browser on 127.0.0.1, with loopback as its "group".
private def sdisc_browser : {Burl::Discovery::Browser, Int32}
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind("127.0.0.1", 0)
  port = socket.local_address.port
  {Burl::Discovery::Browser.new(nil, port, group: "127.0.0.1", socket: socket), port}
end

# A socket that sends from `source`, so the browser hears it from there.
private def sdisc_sender(source : String) : UDPSocket
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind(source, 0)
  socket
end

private def sdisc_send(sender : UDPSocket, advert : Burl::Discovery::Advert, port : Int32,
                       ttl : UInt32 = Burl::Discovery::Responder::TTL) : Nil
  answers, additionals = advert.records(ttl)
  sender.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)),
    to: Socket::IPAddress.new("127.0.0.1", port))
end

# An advert for `fingerprint` whose A record names `address`.
private def sdisc_advert(fingerprint : String, address : String, notebook = "notes") : Burl::Discovery::Advert
  Burl::Discovery::Advert.serving(notebook, "nixos", fingerprint, 7373_u16, address)
end

private def sdisc_eventually(seconds = 5, &)
  deadline = Time.instant + seconds.seconds
  until yield
    raise "timed out" if Time.instant > deadline
    sleep 10.milliseconds
  end
end

private def sdisc_lister(recent = [] of Burl::Discovery::Lister::Recent) : {Burl::Discovery::Lister, Int32}
  browser, port = sdisc_browser
  probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { true }
  lister = sdisc_track Burl::Discovery::Lister.new(recent,
    look: 300.milliseconds, reask: 300.milliseconds, probe: probe, browser: browser)
  {lister, port}
end

private def sdisc_rows(lister, fingerprint : String) : Array(Burl::Discovery::Listing::Row)
  lister.snapshot.rows.select { |row| row.fingerprint == fingerprint }
end

describe "Burl::Discovery::Lister, by where an announcement came from" do
  it "keeps a row through a goodbye sent from another source" do
    lister, port = sdisc_lister
    first = sdisc_sender("127.0.0.2")
    other = sdisc_sender("127.0.0.3")
    advert = sdisc_advert(SDISC_FP, "127.0.0.2")
    sdisc_send(first, advert, port)
    sdisc_eventually { sdisc_rows(lister, SDISC_FP).size == 1 }
    sdisc_send(other, advert, port, Burl::Discovery::Responder::GOODBYE_TTL)
    sleep Burl::Discovery::Lister::GOODBYE_GRACE + 700.milliseconds
    rows = sdisc_rows(lister, SDISC_FP)
    first.close
    other.close
    rows.size.should eq(1)
  end

  it "drops a row after a goodbye sent from the source it was heard from" do
    lister, port = sdisc_lister
    first = sdisc_sender("127.0.0.2")
    advert = sdisc_advert(SDISC_FP, "127.0.0.2")
    sdisc_send(first, advert, port)
    sdisc_eventually { sdisc_rows(lister, SDISC_FP).size == 1 }
    sdisc_send(first, advert, port, Burl::Discovery::Responder::GOODBYE_TTL)
    sdisc_eventually { sdisc_rows(lister, SDISC_FP).empty? }
    first.close
  end

  it "lists a host at the address it announced from" do
    lister, port = sdisc_lister
    sender = sdisc_sender("127.0.0.2")
    sdisc_send(sender, sdisc_advert(SDISC_FP, "127.0.0.9"), port)
    sdisc_send(sender, sdisc_advert(sdisc_fp(1), "127.0.0.2", "marker"), port)
    sdisc_eventually { sdisc_rows(lister, sdisc_fp(1)).size == 1 }
    sender.close
    lister.snapshot.rows.map(&.address).should_not contain("127.0.0.9")
  end

  it "lists a host whose A record is the address it sent from" do
    lister, port = sdisc_lister
    sender = sdisc_sender("127.0.0.2")
    sdisc_send(sender, sdisc_advert(SDISC_FP, "127.0.0.2"), port)
    sdisc_eventually { sdisc_rows(lister, SDISC_FP).size == 1 }
    sender.close
    sdisc_rows(lister, SDISC_FP).first.address.should eq("127.0.0.2")
  end
end

describe "Burl::Discovery::Lister, by how many rows it holds" do
  it "lists at most 64 rows however many are announced" do
    lister, port = sdisc_lister
    sender = sdisc_sender("127.0.0.2")
    65.times { |i| sdisc_send(sender, sdisc_advert(sdisc_fp(i), "127.0.0.2"), port) }
    # The marker is sent last, from the same socket; it is listed when
    # every announcement before it has been read, or never, under a cap.
    sdisc_send(sender, sdisc_advert(sdisc_fp(999), "127.0.0.2", "marker"), port)
    sleep 1.second
    sender.close
    lister.snapshot.rows.size.should be <= 64
  end

  it "lists all of 63 announced hosts" do
    lister, port = sdisc_lister
    sender = sdisc_sender("127.0.0.2")
    63.times { |i| sdisc_send(sender, sdisc_advert(sdisc_fp(i), "127.0.0.2"), port) }
    sdisc_eventually { lister.snapshot.rows.size == 63 }
    sender.close
  end
end

describe "Burl::Discovery::Lister.host_address?" do
  it "takes no loopback, unspecified, multicast or broadcast address for a host's" do
    %w[127.0.0.9 0.0.0.0 224.0.0.251 255.255.255.255 not-an-address].each do |address|
      Burl::Discovery::Lister.host_address?(address).should be_false
    end
  end

  it "control: takes a private and a link-local address" do
    %w[192.168.1.5 10.97.0.2 169.254.3.4].each do |address|
      Burl::Discovery::Lister.host_address?(address).should be_true
    end
  end
end
