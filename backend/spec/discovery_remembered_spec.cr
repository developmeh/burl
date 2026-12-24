require "./spec_helper"
require "../src/burl/serve"

# The computers a notebook syncs with, listed by the live `Lister` before
# anything answers (plan 411, SLICE SERVELAST). Senders bind their own
# 127.0.0.x, as in `discovery_moved_row_spec.cr`. Nothing leaves the
# machine.

private REM_OLD = "SHA256:rm00" + "R" * 39
private REM_NEW = "v2:rm00" + "R" * 39
private REM_AT  = Time.utc(2026, 12, 23, 14, 32)

private REM_LISTERS = [] of Burl::Discovery::Lister

Spec.after_each do
  REM_LISTERS.each(&.close)
  REM_LISTERS.clear
end

private def rem_computer(url = "http://127.0.0.2:7374/n/recipes", name = "Studio Mac",
                         keys = [REM_NEW]) : Burl::Discovery::Lister::Remembered
  Burl::Discovery::Lister::Remembered.new(name, url, REM_AT, keys.first?, keys)
end

private def rem_lister(remembered, recent = [] of Burl::Discovery::Lister::Recent,
                       answers = ->(_r : Burl::Discovery::Lister::Recent) { true },
                       reask = 300.milliseconds, look = 300.milliseconds) : {Burl::Discovery::Lister, Int32}
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind("127.0.0.1", 0)
  port = socket.local_address.port
  browser = Burl::Discovery::Browser.new(nil, port, group: "127.0.0.1", socket: socket)
  probe = ->(r : Burl::Discovery::Lister::Recent, _t : Time::Span) { answers.call(r) }
  lister = Burl::Discovery::Lister.new(recent, look: look, reask: reask,
    probe: probe, browser: browser, remembered: remembered,
    resolve: ->(_r : Burl::Discovery::Lister::Recent) { [] of String })
  REM_LISTERS << lister
  {lister, port}
end

private def rem_send(source : String, port : Int32, advert : Burl::Discovery::Advert,
                     ttl : UInt32 = Burl::Discovery::Responder::TTL) : Nil
  sender = UDPSocket.new(Socket::Family::INET)
  sender.bind(source, 0)
  answers, additionals = advert.records(ttl)
  sender.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)),
    to: Socket::IPAddress.new("127.0.0.1", port))
  sender.close
end

private def rem_advert(address : String, port = 7374_u16, path = "/n/recipes/") : Burl::Discovery::Advert
  Burl::Discovery::Advert.serving("recipes", "studio", REM_OLD, port, address, path: path,
    new_fingerprint: REM_NEW)
end

private def rem_eventually(&)
  deadline = Time.instant + 5.seconds
  until yield
    raise "timed out" if Time.instant > deadline
    sleep 10.milliseconds
  end
end

# Announces `advert` from `source` now and once in each look after, as a
# running host answers the question each look asks, until `stop` is set.
private def rem_keep(lister, source : String, port : Int32, advert, stop : Atomic(Bool)) : Nil
  rem_send(source, port, advert)
  spawn do
    answered = true
    until stop.get
      looking = lister.snapshot.looking?
      rem_send(source, port, advert) if looking && !answered
      answered = looking
      sleep 20.milliseconds
    end
  end
end

# Sends a row of another computer from `source` and waits for it, so what
# was sent before it has been read.
private def rem_flush(lister, source : String, port : Int32) : Nil
  rem_send(source, port, Burl::Discovery::Advert.serving("marker", "nixos", "SHA256:mk00" + "K" * 39, 7373_u16, source))
  rem_eventually { lister.snapshot.rows.any? { |row| row.name.starts_with?("marker") } }
end

private def rem_looked(lister) : Nil
  rem_eventually { !lister.snapshot.looked_at.nil? }
end

describe "Burl::Discovery::Lister's remembered computers" do
  it "lists them before any answer, in the order given, each asking at its whole address" do
    held = Channel(Nil).new
    lister, _ = rem_lister([rem_computer, rem_computer("http://127.0.0.4:7373", "Old laptop", ["v2:old0" + "O" * 39])],
      answers: ->(_r : Burl::Discovery::Lister::Recent) { held.receive?; false })
    rows = lister.snapshot.rows
    rows.map(&.name).should eq(["Studio Mac", "Old laptop"])
    rows.map(&.base_url).should eq(["http://127.0.0.2:7374/n/recipes", "http://127.0.0.4:7373"])
    rows.all?(&.asking?).should be_true
    rows.map(&.synced_at).should eq([REM_AT, REM_AT])
    held.close
  end

  it "probes a remembered computer at its path" do
    paths = [] of String
    lister, _ = rem_lister([rem_computer], answers: ->(r : Burl::Discovery::Lister::Recent) { paths << r.path; true })
    rem_looked(lister)
    paths.first.should eq("/n/recipes")
  end

  it "says after one look that a computer is not answering, and keeps its row" do
    lister, _ = rem_lister([rem_computer], answers: ->(_r : Burl::Discovery::Lister::Recent) { false }, reask: 10.seconds)
    rem_looked(lister)
    row = lister.snapshot.rows.first
    {row.asking?, row.silent?, row.name}.should eq({false, true, "Studio Mac"})
  end

  it "marks one that answers by address as answering, with no tag of where" do
    lister, _ = rem_lister([rem_computer])
    rem_looked(lister)
    row = lister.snapshot.rows.first
    {row.asking?, row.answering?, row.sources}.should eq({false, true, Burl::Discovery::Listing::Sources::None})
  end

  it "joins a found computer to its row by the serving key, keeping the name and the place" do
    lister, port = rem_lister([rem_computer, rem_computer("http://127.0.0.4:7373", "Old laptop", ["v2:old0" + "O" * 39])])
    rem_send("127.0.0.2", port, rem_advert("127.0.0.2"))
    rem_eventually { lister.snapshot.rows.first.sources.lan? }
    rows = lister.snapshot.rows
    rows.map(&.name).should eq(["Studio Mac", "Old laptop"])
    rows.first.base_url.should eq("http://127.0.0.2:7374/n/recipes")
    rows.first.synced_at.should eq(REM_AT)
  end

  it "does not move a silent computer's row after one missed look" do
    lister, port = rem_lister([rem_computer], answers: ->(_r : Burl::Discovery::Lister::Recent) { false }, reask: 10.seconds)
    rem_looked(lister)
    rem_send("127.0.0.3", port, rem_advert("127.0.0.3"))
    rem_flush(lister, "127.0.0.3", port)
    row = lister.snapshot.rows.first
    {row.address, row.moved_from, row.silent?}.should eq({"127.0.0.2", nil, true})
  end

  it "moves a silent computer's row once it has missed as many looks as any row" do
    lister, port = rem_lister([rem_computer], answers: ->(_r : Burl::Discovery::Lister::Recent) { false })
    stop = Atomic(Bool).new(false)
    rem_keep(lister, "127.0.0.3", port, rem_advert("127.0.0.3"), stop)
    rem_eventually { lister.snapshot.rows.first.moved_from }
    stop.set(true)
    row = lister.snapshot.rows.first
    {row.name, row.address, row.moved_from, row.synced_at}.should eq({"Studio Mac", "127.0.0.3", "127.0.0.2:7374", REM_AT})
    row.base_url.should eq("http://127.0.0.3:7374/n/recipes/")
    lister.snapshot.rows.count(&.synced_at).should eq(1)
  end

  # The opening moment: the row has not answered yet.
  it "stays at the recorded address when another names its key before the probe answers" do
    held = Channel(Nil).new
    lister, port = rem_lister([rem_computer], answers: ->(_r : Burl::Discovery::Lister::Recent) { held.receive?; true },
      look: 3.seconds)
    rem_send("127.0.0.3", port, rem_advert("127.0.0.3"))
    rem_flush(lister, "127.0.0.3", port)
    lister.snapshot.rows.first.asking?.should be_true
    held.close
    rem_looked(lister)
    row = lister.snapshot.rows.first
    {row.address, row.moved_from, row.base_url}.should eq({"127.0.0.2", nil, "http://127.0.0.2:7374/n/recipes"})
  end

  it "does not move while the recorded address answers" do
    lister, port = rem_lister([rem_computer])
    rem_looked(lister)
    rem_send("127.0.0.3", port, rem_advert("127.0.0.3"))
    first = lister.snapshot.looked_at
    rem_eventually { lister.snapshot.looked_at != first }
    rows = lister.snapshot.rows
    rows.map(&.address).should eq(["127.0.0.2"])
  end

  it "keeps the row after a goodbye" do
    # A host that has gone answers no probe; one that answers cancels its
    # goodbye.
    lister, port = rem_lister([rem_computer], answers: ->(_r : Burl::Discovery::Lister::Recent) { false })
    rem_send("127.0.0.2", port, rem_advert("127.0.0.2"))
    rem_eventually { lister.snapshot.rows.first.sources.lan? }
    rem_send("127.0.0.2", port, rem_advert("127.0.0.2"), ttl: 0_u32)
    rem_eventually { !lister.snapshot.rows.first.sources.lan? }
    lister.snapshot.rows.map(&.name).should eq(["Studio Mac"])
  end

  it "lists one row for a computer that is a recent host at the same port too" do
    recent = Burl::Discovery::Lister::Recent.new("127.0.0.2", 7374_u16, "studio", REM_AT)
    lister, _ = rem_lister([rem_computer], [recent])
    rem_looked(lister)
    lister.snapshot.rows.map(&.name).should eq(["Studio Mac"])
  end
end

describe "a remembered computer's name" do
  it "is shown as an announced one is" do
    lister, _ = rem_lister([rem_computer(name: "Studio\u202E Mac\u200B")])
    lister.snapshot.rows.map(&.name).should eq(["Studio Mac"])
  end
end
