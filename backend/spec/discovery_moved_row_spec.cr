require "./spec_helper"
require "../src/burl/serve"

# The live `Lister` against announcements sent on loopback, by where each
# came from. Each sender binds its own 127.0.0.x, so the listing hears
# them from different addresses. Nothing leaves the machine.

private DMOVE_FP = "SHA256:dm00" + "D" * 39

private def dmove_fp(i : Int32) : String
  "SHA256:#{i.to_s.rjust(4, '0')}" + "M" * 39
end

private DMOVE_LISTERS = [] of Burl::Discovery::Lister
private DMOVE_KEEPERS = [] of Atomic(Bool)

Spec.after_each do
  DMOVE_KEEPERS.each(&.set(true))
  DMOVE_KEEPERS.clear
  DMOVE_LISTERS.each(&.close)
  DMOVE_LISTERS.clear
end

# A socket that sends from `source`, so the browser hears it from there.
private def dmove_sender(source : String) : UDPSocket
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind(source, 0)
  socket
end

private def dmove_send(sender : UDPSocket, advert : Burl::Discovery::Advert, port : Int32,
                       ttl : UInt32 = Burl::Discovery::Responder::TTL) : Nil
  answers, additionals = advert.records(ttl)
  sender.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)),
    to: Socket::IPAddress.new("127.0.0.1", port))
end

# Sends `advert` once now and once in each look after, until the example
# ends: a running host answers the question each look asks, and says
# nothing between looks.
private def dmove_keep_announcing(lister, sender : UDPSocket, advert : Burl::Discovery::Advert, port : Int32) : Nil
  stop = Atomic(Bool).new(false)
  DMOVE_KEEPERS << stop
  dmove_send(sender, advert, port)
  spawn do
    answered = true
    until stop.get
      looking = lister.snapshot.looking?
      if looking && !answered
        dmove_send(sender, advert, port) rescue nil
      end
      answered = looking
      sleep 20.milliseconds
    end
  end
end

# An advert for `fingerprint` whose A record names `address`.
private def dmove_advert(fingerprint : String, address : String, notebook = "notes") : Burl::Discovery::Advert
  Burl::Discovery::Advert.serving(notebook, "nixos", fingerprint, 7373_u16, address)
end

private def dmove_eventually(seconds = 5, &)
  deadline = Time.instant + seconds.seconds
  until yield
    raise "timed out" if Time.instant > deadline
    sleep 10.milliseconds
  end
end

# A listing on 127.0.0.1 that looks every 300 ms, so a row that stops
# answering is quiet after about a second. Every recent host answers.
private def dmove_lister(recent = [] of Burl::Discovery::Lister::Recent, reask = 300.milliseconds,
                         resolves_to = [] of String) : {Burl::Discovery::Lister, Int32}
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind("127.0.0.1", 0)
  port = socket.local_address.port
  browser = Burl::Discovery::Browser.new(nil, port, group: "127.0.0.1", socket: socket)
  probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { true }
  lister = Burl::Discovery::Lister.new(recent,
    look: 300.milliseconds, reask: reask, probe: probe, browser: browser,
    resolve: ->(_r : Burl::Discovery::Lister::Recent) { resolves_to })
  DMOVE_LISTERS << lister
  {lister, port}
end

private def dmove_rows(lister, fingerprint : String) : Array(Burl::Discovery::Listing::Row)
  lister.snapshot.rows.select { |row| row.fingerprint == fingerprint }
end

# Sends a marker row from `sender` and waits for it, so everything that
# socket sent before it has been read.
private def dmove_flush(lister, sender : UDPSocket, port : Int32, i = 1) : Nil
  dmove_send(sender, dmove_advert(dmove_fp(i), "127.0.0.9", "marker#{i}"), port)
  dmove_eventually { dmove_rows(lister, dmove_fp(i)).size == 1 }
end

private def dmove_recent(host : String) : Burl::Discovery::Lister::Recent
  Burl::Discovery::Lister::Recent.new(host, 7373_u16, "notes on nixos", Time.utc(2026, 12, 1), DMOVE_FP)
end

describe "Burl::Discovery::Lister, when two addresses announce one key" do
  it "keeps a row at its address while that address answers and another names its key" do
    lister, port = dmove_lister
    first = dmove_sender("127.0.0.2")
    other = dmove_sender("127.0.0.3")
    dmove_keep_announcing(lister, first, dmove_advert(DMOVE_FP, "127.0.0.2"), port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    dmove_send(other, dmove_advert(DMOVE_FP, "127.0.0.3"), port)
    dmove_flush(lister, other, port)
    dmove_rows(lister, DMOVE_FP).map(&.address).should eq(["127.0.0.2"])
  end

  it "updates a row from an announcement sent from its own address" do
    lister, port = dmove_lister
    first = dmove_sender("127.0.0.2")
    dmove_send(first, dmove_advert(DMOVE_FP, "127.0.0.2"), port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    dmove_send(first, dmove_advert(DMOVE_FP, "127.0.0.2", "renamed"), port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).any? { |row| row.name.starts_with?("renamed") } }
    dmove_rows(lister, DMOVE_FP).map(&.address).should eq(["127.0.0.2"])
    dmove_rows(lister, DMOVE_FP).map(&.moved_from).should eq([nil])
  end

  it "keeps a recent host's row at its recorded address while it answers and another names its key" do
    lister, port = dmove_lister([dmove_recent("127.0.0.2")])
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    other = dmove_sender("127.0.0.3")
    dmove_send(other, dmove_advert(DMOVE_FP, "127.0.0.3"), port)
    dmove_flush(lister, other, port)
    # One more look, so the recent probe has answered after the announcement.
    looked = lister.snapshot.looked_at
    dmove_eventually { (at = lister.snapshot.looked_at) && at != looked }
    dmove_rows(lister, DMOVE_FP).map(&.address).should eq(["127.0.0.2"])
  end

  it "merges a recent host's row with an announcement from its recorded address" do
    lister, port = dmove_lister([dmove_recent("127.0.0.2")])
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    first = dmove_sender("127.0.0.2")
    dmove_send(first, dmove_advert(DMOVE_FP, "127.0.0.2"), port)
    both = Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent
    dmove_eventually { dmove_rows(lister, DMOVE_FP).any? { |row| row.sources == both } }
    dmove_rows(lister, DMOVE_FP).map(&.address).should eq(["127.0.0.2"])
  end

  it "keeps a row answering through a goodbye from an address it ignored" do
    # Looks 2 s apart, so the goodbye's grace ends before the next answer.
    lister, port = dmove_lister(reask: 2.seconds)
    first = dmove_sender("127.0.0.2")
    other = dmove_sender("127.0.0.3")
    dmove_keep_announcing(lister, first, dmove_advert(DMOVE_FP, "127.0.0.2"), port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    claim = dmove_advert(DMOVE_FP, "127.0.0.3")
    dmove_send(other, claim, port)
    dmove_send(other, claim, port, Burl::Discovery::Responder::GOODBYE_TTL)
    # The same goodbye naming the row's own address, still from the other.
    dmove_send(other, dmove_advert(DMOVE_FP, "127.0.0.2"), port, Burl::Discovery::Responder::GOODBYE_TTL)
    dmove_flush(lister, other, port)
    sleep Burl::Discovery::Lister::GOODBYE_GRACE + 700.milliseconds
    rows = dmove_rows(lister, DMOVE_FP)
    rows.map(&.address).should eq(["127.0.0.2"])
    rows.all?(&.answering?).should be_true
  end

  it "drops a row after a goodbye from its own address" do
    lister, port = dmove_lister
    first = dmove_sender("127.0.0.2")
    advert = dmove_advert(DMOVE_FP, "127.0.0.2")
    dmove_send(first, advert, port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    dmove_send(first, advert, port, Burl::Discovery::Responder::GOODBYE_TTL)
    dmove_eventually(3) { dmove_rows(lister, DMOVE_FP).empty? }
  end

  it "moves a row once its address has missed two looks, and says where it moved from" do
    lister, port = dmove_lister
    first = dmove_sender("127.0.0.2")
    other = dmove_sender("127.0.0.3")
    # Heard once, then silent: a host that left the network.
    dmove_send(first, dmove_advert(DMOVE_FP, "127.0.0.2"), port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    claim = dmove_advert(DMOVE_FP, "127.0.0.3")
    dmove_send(other, claim, port)
    dmove_flush(lister, other, port)
    dmove_rows(lister, DMOVE_FP).map(&.address).should eq(["127.0.0.2"])
    dmove_eventually { dmove_rows(lister, DMOVE_FP).none?(&.answering?) }
    dmove_send(other, claim, port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).map(&.address) == ["127.0.0.3"] }
    row = dmove_rows(lister, DMOVE_FP).first
    row.moved_from.should eq("127.0.0.2:7373")
    row.answering?.should be_true
  end

  it "moves a row in the look its address stops answering, to the address that answered for it" do
    lister, port = dmove_lister
    first = dmove_sender("127.0.0.2")
    other = dmove_sender("127.0.0.3")
    dmove_send(first, dmove_advert(DMOVE_FP, "127.0.0.2"), port)
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    dmove_keep_announcing(lister, other, dmove_advert(DMOVE_FP, "127.0.0.3"), port)
    quiet = false
    dmove_eventually do
      rows = dmove_rows(lister, DMOVE_FP)
      quiet ||= rows.any? { |row| !row.answering? }
      rows.map(&.address) == ["127.0.0.3"]
    end
    quiet.should be_false
    dmove_rows(lister, DMOVE_FP).first.moved_from.should eq("127.0.0.2:7373")
  end

  it "merges a recent host recorded by name with an announcement from an address the name resolves to" do
    lister, port = dmove_lister([dmove_recent("nixos.local")], resolves_to: ["127.0.0.2"])
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    first = dmove_sender("127.0.0.2")
    dmove_send(first, dmove_advert(DMOVE_FP, "127.0.0.2"), port)
    both = Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent
    dmove_eventually { dmove_rows(lister, DMOVE_FP).any? { |row| row.sources == both } }
    # A look after, so the probe has answered for the merged row too.
    looked = lister.snapshot.looked_at
    dmove_eventually { (at = lister.snapshot.looked_at) && at != looked }
    dmove_rows(lister, DMOVE_FP).map(&.sources).should eq([both])
  end

  it "keeps a recent host recorded by name in place while it answers and an address it does not resolve to names its key" do
    lister, port = dmove_lister([dmove_recent("nixos.local")], resolves_to: ["127.0.0.2"])
    dmove_eventually { dmove_rows(lister, DMOVE_FP).size == 1 }
    other = dmove_sender("127.0.0.3")
    dmove_send(other, dmove_advert(DMOVE_FP, "127.0.0.3"), port)
    dmove_flush(lister, other, port)
    looked = lister.snapshot.looked_at
    dmove_eventually { (at = lister.snapshot.looked_at) && at != looked }
    dmove_rows(lister, DMOVE_FP).map(&.address).should eq(["nixos.local"])
  end
end
