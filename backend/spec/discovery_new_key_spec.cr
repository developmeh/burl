require "./spec_helper"
require "file_utils"
require "../src/burl/serve"

# Plan 2622, HK6d (rulings 4 and 5). A computer announces its key pair's
# fingerprint in a TXT field of its own, `fp2`, beside `fp`. A list keeps
# one row for one computer: under the new key once it has one, whether it
# came from an announcement or from the key kept for a recent host. The
# four characters in a row's name are the new key's when the row has one.
# The live `Lister` examples run on loopback, each sender from its own
# 127.0.0.x. Nothing leaves the machine.

private DNK_OLD = "SHA256:ab12" + "A" * 39
private DNK_NEW = "v2:T4kW" + "n" * 39

private def dnk_old(i : Int32) : String
  "SHA256:#{i.to_s.rjust(4, '0')}" + "K" * 39
end

private DNK_LISTERS = [] of Burl::Discovery::Lister

Spec.after_each do
  DNK_LISTERS.each(&.close)
  DNK_LISTERS.clear
end

private def dnk_sender(source : String) : UDPSocket
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind(source, 0)
  socket
end

private def dnk_send(sender : UDPSocket, advert : Burl::Discovery::Advert, port : Int32) : Nil
  answers, additionals = advert.records(Burl::Discovery::Responder::TTL)
  sender.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)),
    to: Socket::IPAddress.new("127.0.0.1", port))
end

# An advert for a computer at `address`, with its old key's fingerprint
# and, when given, its key pair's.
private def dnk_advert(old : String, address : String, new : String? = nil, notebook = "notes") : Burl::Discovery::Advert
  Burl::Discovery::Advert.serving(notebook, "nixos", old, 7373_u16, address, new_fingerprint: new)
end

private def dnk_eventually(seconds = 5, &)
  deadline = Time.instant + seconds.seconds
  until yield
    raise "timed out" if Time.instant > deadline
    sleep 10.milliseconds
  end
end

# A listing on 127.0.0.1 whose recent hosts all answer.
private def dnk_lister(recent = [] of Burl::Discovery::Lister::Recent, own : String? = nil,
                       own_new : String? = nil) : {Burl::Discovery::Lister, Int32}
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind("127.0.0.1", 0)
  port = socket.local_address.port
  browser = Burl::Discovery::Browser.new(nil, port, group: "127.0.0.1", socket: socket)
  probe = ->(_r : Burl::Discovery::Lister::Recent, _t : Time::Span) { true }
  lister = Burl::Discovery::Lister.new(recent, own,
    look: 300.milliseconds, reask: 300.milliseconds, probe: probe, browser: browser,
    resolve: ->(_r : Burl::Discovery::Lister::Recent) { [] of String },
    own_new_fingerprint: own_new)
  DNK_LISTERS << lister
  {lister, port}
end

# The rows that are not markers.
private def dnk_rows(lister) : Array(Burl::Discovery::Listing::Row)
  lister.snapshot.rows.reject(&.name.starts_with?("marker"))
end

# Sends a marker row from `sender` and waits for it, so everything that
# socket sent before it has been read.
private def dnk_flush(lister, sender : UDPSocket, port : Int32, i = 1) : Nil
  dnk_send(sender, dnk_advert(dnk_old(i), "127.0.0.9", notebook: "marker#{i}"), port)
  dnk_eventually { lister.snapshot.rows.any? { |row| row.fingerprint == dnk_old(i) } }
end

private def dnk_recent(host : String, new : String? = DNK_NEW) : Burl::Discovery::Lister::Recent
  Burl::Discovery::Lister::Recent.new(host, 7373_u16, "notes on nixos", Time.utc(2026, 12, 1), DNK_OLD, new)
end

describe "Burl::Discovery::Advert, with a key pair's fingerprint (plan 2622, HK6d, ruling 5)" do
  it "carries it in a field of its own beside the old key's, and reads both back" do
    advert = dnk_advert(DNK_OLD, "10.0.0.2", DNK_NEW)
    strings = advert.txt_strings.map { |s| String.new(s) }
    strings.should contain("fp=#{DNK_OLD}")
    strings.should contain("fp2=#{DNK_NEW}")
    strings.should contain("#{Burl::Discovery::Advert::KEY_VERSION}=#{Burl::Discovery::Advert::TXT_VERSION}")
    Burl::Discovery::Advert::TXT_VERSION.should eq("1")

    answers, additionals = advert.records
    packet = Burl::Discovery::Message.decode(
      Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)))
    read = Burl::Discovery::Advert.from_packet?(packet).should_not be_nil
    read.fingerprint.should eq(DNK_OLD)
    read.new_fingerprint.should eq(DNK_NEW)
  end

  it "keeps the instance name's four characters the old key's, so a browser sees one instance through an update" do
    dnk_advert(DNK_OLD, "10.0.0.2", DNK_NEW).instance.should eq("notes on nixos (ab12)")
    dnk_advert(DNK_OLD, "10.0.0.2", DNK_NEW).service_instance.should eq(dnk_advert(DNK_OLD, "10.0.0.2").service_instance)
  end

  it "has no such field, and reads none, from a computer that announces only its old key" do
    advert = dnk_advert(DNK_OLD, "10.0.0.2")
    advert.txt_strings.map { |s| String.new(s) }.any?(&.starts_with?("fp2=")).should be_false
    answers, additionals = advert.records
    packet = Burl::Discovery::Message.decode(
      Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals)))
    read = Burl::Discovery::Advert.from_packet?(packet).should_not be_nil
    read.fingerprint.should eq(DNK_OLD)
    read.new_fingerprint.should be_nil
  end

  it "keeps it when the address or the pairing flag changes" do
    advert = dnk_advert(DNK_OLD, "10.0.0.2", DNK_NEW)
    advert.at("10.0.0.3").new_fingerprint.should eq(DNK_NEW)
    advert.with_pairing(true).new_fingerprint.should eq(DNK_NEW)
  end

  it "refuses one that is not v2: and 43 characters" do
    {"v2:short", "SHA256:" + "A" * 43, "v2:" + "A" * 44, "v2:" + "A" * 42 + " ", ""}.each do |bad|
      expect_raises(Burl::Discovery::Refused, "is not a v2 fingerprint") do
        dnk_advert(DNK_OLD, "10.0.0.2", bad)
      end
    end
  end
end

describe "Burl::Discovery::Listing, with a new key (plan 2622, HK6d, frame F6b)" do
  it "takes the suffix from the four characters after v2:" do
    Burl::Discovery::Listing.suffix(DNK_NEW).should eq("T4kW")
    Burl::Discovery::Listing.suffix(DNK_OLD).should eq("ab12")
  end

  it "shows a row by its new key when it has one, and by its old key when it has none" do
    row = ->(new : String?) do
      Burl::Discovery::Listing::Row.new(
        name: "notes on nixos", host: "nixos", address: "10.0.0.2", port: 7373_u16,
        sources: Burl::Discovery::Listing::Sources::Lan, fingerprint: DNK_OLD, new_fingerprint: new)
    end
    row.call(DNK_NEW).shown_fingerprint.should eq(DNK_NEW)
    row.call(DNK_NEW).suffix.should eq("T4kW")
    row.call(DNK_NEW).fingerprint.should eq(DNK_OLD)
    row.call(nil).shown_fingerprint.should eq(DNK_OLD)
    row.call(nil).suffix.should eq("ab12")
  end
end

describe "Burl::Discovery::Lister, one row for one computer (plan 2622, HK6d, ruling 4)" do
  it "lists an announcement that names both keys as one row, shown by the new key" do
    lister, port = dnk_lister
    sender = dnk_sender("127.0.0.2")
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2", DNK_NEW), port)
    dnk_flush(lister, sender, port)
    rows = dnk_rows(lister)
    rows.map(&.fingerprint).should eq([DNK_OLD])
    rows.map(&.new_fingerprint).should eq([DNK_NEW])
    rows.map(&.suffix).should eq(["T4kW"])
  end

  it "keeps one row when a computer that announced only its old key announces both" do
    lister, port = dnk_lister
    sender = dnk_sender("127.0.0.2")
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2"), port)
    dnk_flush(lister, sender, port, 1)
    dnk_rows(lister).map(&.suffix).should eq(["ab12"])
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2", DNK_NEW), port)
    dnk_flush(lister, sender, port, 2)
    dnk_rows(lister).map(&.suffix).should eq(["T4kW"])
    dnk_rows(lister).map(&.address).should eq(["127.0.0.2"])
  end

  it "merges a recent host whose new key is kept with that computer's announcement" do
    lister, port = dnk_lister([dnk_recent("127.0.0.2")])
    dnk_eventually { dnk_rows(lister).size == 1 }
    dnk_rows(lister).map(&.suffix).should eq(["T4kW"])
    sender = dnk_sender("127.0.0.2")
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2", DNK_NEW), port)
    both = Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent
    dnk_eventually { dnk_rows(lister).any? { |row| row.sources == both } }
    dnk_rows(lister).map(&.new_fingerprint).should eq([DNK_NEW])
  end

  it "merges a recent host pinned before any new key was kept with an announcement that names both" do
    lister, port = dnk_lister([dnk_recent("127.0.0.2", nil)])
    dnk_eventually { dnk_rows(lister).size == 1 }
    dnk_rows(lister).map(&.suffix).should eq(["ab12"])
    sender = dnk_sender("127.0.0.2")
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2", DNK_NEW), port)
    both = Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent
    dnk_eventually { dnk_rows(lister).any? { |row| row.sources == both } }
    dnk_rows(lister).map(&.suffix).should eq(["T4kW"])
  end

  it "keeps the new key on a recent host's row when its announcement names only the old key" do
    lister, port = dnk_lister([dnk_recent("127.0.0.2")])
    dnk_eventually { dnk_rows(lister).size == 1 }
    sender = dnk_sender("127.0.0.2")
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2"), port)
    both = Burl::Discovery::Listing::Sources::Lan | Burl::Discovery::Listing::Sources::Recent
    dnk_eventually { dnk_rows(lister).any? { |row| row.sources == both } }
    dnk_rows(lister).map(&.new_fingerprint).should eq([DNK_NEW])
  end

  it "keeps two computers with two new keys as two rows" do
    lister, port = dnk_lister
    first = dnk_sender("127.0.0.2")
    second = dnk_sender("127.0.0.3")
    other = "v2:y3TY" + "m" * 39
    dnk_send(first, dnk_advert(DNK_OLD, "127.0.0.2", DNK_NEW), port)
    dnk_send(second, dnk_advert(dnk_old(7), "127.0.0.3", other), port)
    dnk_flush(lister, first, port, 1)
    dnk_flush(lister, second, port, 2)
    dnk_rows(lister).compact_map(&.suffix).sort!.should eq(["T4kW", "y3TY"])
  end

  # A computer whose old key file was replaced announces the same key
  # pair beside another old key. Its row is keyed by the key pair.
  it "keeps one row for a computer that announces one new key beside another old key" do
    lister, port = dnk_lister
    sender = dnk_sender("127.0.0.2")
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2", DNK_NEW), port)
    dnk_flush(lister, sender, port, 1)
    dnk_rows(lister).map(&.fingerprint).should eq([DNK_OLD])
    dnk_send(sender, dnk_advert(dnk_old(6), "127.0.0.2", DNK_NEW), port)
    dnk_flush(lister, sender, port, 2)
    dnk_rows(lister).map(&.new_fingerprint).should eq([DNK_NEW])
    dnk_rows(lister).map(&.fingerprint).should eq([dnk_old(6)])
  end

  it "hides this machine's own announcement by its old key or by its key pair" do
    lister, port = dnk_lister(own: DNK_OLD, own_new: DNK_NEW)
    sender = dnk_sender("127.0.0.2")
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2", DNK_NEW), port)
    dnk_send(sender, dnk_advert(dnk_old(8), "127.0.0.2", DNK_NEW), port)
    dnk_send(sender, dnk_advert(DNK_OLD, "127.0.0.2"), port)
    dnk_flush(lister, sender, port)
    dnk_rows(lister).should be_empty
  end

  it "hides this machine's own row among its recent hosts by its key pair" do
    lister, _port = dnk_lister([dnk_recent("127.0.0.2"), dnk_recent("127.0.0.3", "v2:y3TY" + "m" * 39)], own_new: DNK_NEW)
    dnk_eventually { dnk_rows(lister).size == 1 }
    looked = lister.snapshot.looked_at
    dnk_eventually { (at = lister.snapshot.looked_at) && at != looked }
    dnk_rows(lister).map(&.suffix).should eq(["y3TY"])
  end
end

describe "Burl::Serve::RecentHosts.recent, with a new key kept (plan 2622, HK6d)" do
  it "gives a recent host the new key kept for it, and none where none is kept or the pin has moved on" do
    dir = File.join(Dir.tempdir, "dnk-recent-#{Random::Secure.hex(4)}")
    Dir.mkdir(dir)
    begin
      recent, known, keys = File.join(dir, "recent_hosts"), File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
      Burl::Serve::RecentHosts.record!("http://10.0.0.2:7373", "notes on nixos", Time.utc(2026, 12, 1), recent)
      Burl::Serve::RecentHosts.record!("http://10.0.0.3:7373", "notes on mbp", Time.utc(2026, 12, 2), recent)
      Burl::Serve::RecentHosts.record!("http://10.0.0.4:7373", "notes on old", Time.utc(2026, 12, 3), recent)
      File.write(known, "10.0.0.2 #{DNK_OLD}\n10.0.0.3 #{dnk_old(3)}\n10.0.0.4 #{dnk_old(4)}\n")
      # 10.0.0.4's line was kept beside another old key, so it does not count.
      File.write(keys, "10.0.0.2 #{DNK_OLD} #{DNK_NEW} - -\n10.0.0.4 #{dnk_old(5)} #{DNK_NEW} - -\n")
      found = Burl::Serve::RecentHosts.recent(recent, known, keys).to_h { |row| {row.host, row} }
      found["10.0.0.2"].fingerprint.should eq(DNK_OLD)
      found["10.0.0.2"].new_fingerprint.should eq(DNK_NEW)
      found["10.0.0.3"].fingerprint.should eq(dnk_old(3))
      found["10.0.0.3"].new_fingerprint.should be_nil
      found["10.0.0.4"].new_fingerprint.should be_nil
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
