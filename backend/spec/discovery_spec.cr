require "./spec_helper"
# Not reachable from `spec_helper`'s `require "../src/burl"`, which is a
# property the first describe block below asserts rather than assumes.
require "../src/burl/discovery"
# For the one assertion that ties the advertised port to the one the serve
# host already defaults to. Requiring it here rather than leaning on
# `serve_spec.cr` having done so: which spec files a run compiles is not
# a thing this file should depend on.
require "../src/burl/serve"

# The half of LAN discovery that needs no network (ticket #397).
#
# #397 proposed a split -- "record construction and parsing on one side,
# socket and multicast behaviour on the other" -- and asked for it to be
# confirmed rather than assumed. This file is the confirmation, and the
# thing it confirms is that the pure half is **bigger and more
# dangerous** than the phrase "record construction" suggests: a browser
# and a responder both parse DNS wire format sent by anybody on the
# segment, unsolicited, before a person has typed anything. Every classic
# way a DNS parser is broken is reachable from here with no interface at
# all, which is why almost everything below is a packet somebody built to
# be wrong.
#
# The socket half is `spec/discovery/netns397.sh`, and it is not
# unrunnable -- see `src/burl/discovery.cr` for the measurement that
# corrects ADR-0034 §8. `checks.burl-discovery-netns` runs it, so the
# gate needs unprivileged user namespaces (plan 411, Paul's ruling of
# 2026-10-16).
module DiscoverySpecHelper
  extend self

  # A packet built byte by byte, because every interesting case here is
  # one the encoder in `message.cr` would refuse to produce.
  def packet(&) : Bytes
    io = IO::Memory.new
    yield io
    io.to_slice
  end

  def header(io : IO, qd = 0, an = 0, ns = 0, ar = 0, flags = 0x8400)
    u16(io, 0)
    u16(io, flags)
    u16(io, qd); u16(io, an); u16(io, ns); u16(io, ar)
  end

  def u16(io : IO, value : Int)
    io.write_byte((value >> 8).to_u8)
    io.write_byte((value & 0xFF).to_u8)
  end

  def name(io : IO, *labels : String)
    labels.each do |label|
      io.write_byte(label.bytesize.to_u8)
      io.write(label.to_slice)
    end
    io.write_byte(0_u8)
  end

  # A complete, well-formed announcement, so that the malformed cases
  # below differ from a good packet in exactly one way.
  def good_advert(display : String = "Paul's burl",
                  fingerprint : String? = nil,
                  instance : String = "paul",
                  port : UInt16 = 7373_u16) : Bytes
    advert = Burl::Discovery::Advert.new(
      instance: instance, host: "paul.local", port: port,
      addresses: ["192.168.1.42"], display_name: display, fingerprint: fingerprint)
    answers, additionals = advert.records
    Burl::Discovery::Message.encode(Burl::Discovery::Message.response(answers, additionals))
  end
end

describe Burl::Discovery do
  describe "the requires that keep discovery inside the serve tree" do
    # A responder and the browser are listening sockets, and advertising
    # is part of serving, not part of running (ADR-0034 §6). The serve
    # tree requires this one, so it reaches exactly the binaries that
    # already link serving. A `require` added to any of these three
    # would put it in a binary nobody typed `serve` into, with every
    # spec still green.
    {"burl.cr", "burl/cli.cr", "mcp.cr"}.each do |file|
      it "is not required from src/#{file}" do
        source = File.read(File.join(__DIR__, "..", "src", file))
        source.should_not match(/require ".*discovery/)
      end
    end

    it "is required from src/burl/serve.cr" do
      source = File.read(File.join(__DIR__, "..", "src", "burl", "serve.cr"))
      source.should match(/^require "\.\/discovery"$/m)
    end

    it "has its responder constructed by Serve::Host and nothing else under src/" do
      src = File.join(__DIR__, "..", "src")
      namers = Dir.glob(File.join(src, "**", "*.cr")).sort.compact_map do |path|
        next if path.includes?("/discovery/") || path.ends_with?("/discovery.cr")
        code = File.read(path).lines.reject(&.lstrip.starts_with?("#")).join("\n")
        File.basename(path) if code.includes?("Responder.new")
      end
      namers.should eq(["host.cr"])
    end

    it "requires nothing outside its own tree, so it builds with no shards" do
      # This is what lets `prototype/discovery397.cr` be built and run on
      # the *other* machine -- a laptop that has never built burl -- with
      # nothing but `crystal`. A two-machine test that begins "first
      # install nix" is a two-machine test nobody runs.
      root = File.join(__DIR__, "..", "src", "burl")
      files = [File.join(root, "discovery.cr")] +
              Dir.glob(File.join(root, "discovery", "*.cr"))
      files.size.should be > 1
      files.each do |file|
        code = File.read(file).lines.reject(&.lstrip.starts_with?("#")).join("\n")
        code.scan(/require "([^"]+)"/) do |match|
          required = match[1]
          next unless required.starts_with?(".")
          required.should match(%r{\A\./discovery/|\A\./[a-z_]+\z})
          # `./name` from inside discovery/ is fine; `../database` is not.
          required.should_not start_with("..")
        end
      end
    end
  end

  describe Burl::Discovery::Name do
    it "round-trips a label through the presentation form" do
      ["paul", "Paul's MacBook", "a.b", "back\\slash", "sp ace"].each do |label|
        Burl::Discovery::Name.labels(Burl::Discovery::Name.escape(label)).should eq([label])
      end
    end

    it "escapes a dot inside a label, so a label cannot become two" do
      # The bug this exists to make unavailable: DNS-SD instance names
      # are UTF-8 and legitimately contain dots, so joining labels with
      # `.` and splitting on `.` lets somebody name an instance
      # `evil._burl._tcp.local`.
      Burl::Discovery::Name.escape("evil._burl._tcp").should eq("evil\\._burl\\._tcp")
      Burl::Discovery::Name.labels("evil\\._burl\\._tcp.local").should eq(["evil._burl._tcp", "local"])
    end

    it "escapes a byte no terminal should be asked to print" do
      Burl::Discovery::Name.escape("a\e[2Jb").should eq("a\\027[2Jb")
      Burl::Discovery::Name.labels("a\\027[2Jb").should eq(["a\e[2Jb"])
    end

    it "reads a compressed name" do
      bytes = DiscoverySpecHelper.packet do |io|
        io.write(Bytes.new(12)) # a header's worth of padding
        DiscoverySpecHelper.name(io, "_burl", "_tcp", "local")
        io.write_byte(4_u8); io.write("paul".to_slice)
        io.write_byte(0xC0_u8); io.write_byte(12_u8)
      end
      name, after = Burl::Discovery::Name.decode(bytes, 12 + 18)
      name.should eq("paul._burl._tcp.local")
      after.should eq(bytes.size)
    end

    it "refuses a compression pointer that points at itself" do
      bytes = Bytes[0xC0, 0x00]
      expect_raises(Burl::Discovery::Refused, /points forward/) do
        Burl::Discovery::Name.decode(bytes, 0)
      end
    end

    it "refuses two compression pointers that name each other" do
      # The two-byte packet that hangs a naive responder forever. It is
      # unconstructible rather than merely survivable, because a pointer
      # may only point strictly backwards.
      bytes = Bytes[0xC0, 0x02, 0xC0, 0x00]
      expect_raises(Burl::Discovery::Refused, /points forward/) do
        Burl::Discovery::Name.decode(bytes, 0)
      end
    end

    it "refuses a label that claims more bytes than the packet holds" do
      bytes = Bytes[0x20, 'a'.ord.to_u8, 'b'.ord.to_u8]
      expect_raises(Burl::Discovery::Refused, /past the packet/) do
        Burl::Discovery::Name.decode(bytes, 0)
      end
    end

    it "refuses a name longer than 255 wire bytes" do
      bytes = DiscoverySpecHelper.packet do |io|
        6.times { io.write_byte(63_u8); io.write(("x" * 63).to_slice) }
        io.write_byte(0_u8)
      end
      expect_raises(Burl::Discovery::Refused, /longer than 255/) do
        Burl::Discovery::Name.decode(bytes, 0)
      end
    end

    it "refuses a length byte in a form reserved since 1987" do
      expect_raises(Burl::Discovery::Refused, /reserved form/) do
        Burl::Discovery::Name.decode(Bytes[0x40, 0x00], 0)
      end
    end

    it "refuses a name with no terminator" do
      expect_raises(Burl::Discovery::Refused, /past the end/) do
        Burl::Discovery::Name.decode(Bytes[0x02, 'h'.ord.to_u8, 'i'.ord.to_u8], 0)
      end
    end

    it "compares a service type label by label, never by suffix" do
      # `String#ends_with?` accepts the first of these. That is the whole
      # attack, and it costs one method to make impossible.
      Burl::Discovery::Name.child_of?("evil\\._burl\\._tcp.local", "_burl._tcp.local").should be_false
      Burl::Discovery::Name.child_of?("paul._burl._tcp.local", "_burl._tcp.local").should be_true
      Burl::Discovery::Name.child_of?("a.b._burl._tcp.local", "_burl._tcp.local").should be_false
      Burl::Discovery::Name.child_of?("PAUL._BURL._TCP.LOCAL", "_burl._tcp.local").should be_true
    end
  end

  describe Burl::Discovery::Message do
    it "round-trips the four record types a burl announcement needs" do
      decoded = Burl::Discovery::Message.decode(DiscoverySpecHelper.good_advert)
      decoded.response?.should be_true
      decoded.answers.size.should eq(1)
      decoded.answers[0].target.should eq("paul._burl._tcp.local")
      srv = decoded.additionals.find { |r| r.type == Burl::Discovery::Message::TYPE_SRV }.not_nil!
      srv.port.should eq(7373)
      srv.target.should eq("paul.local")
      a = decoded.additionals.find { |r| r.type == Burl::Discovery::Message::TYPE_A }.not_nil!
      a.address.should eq("192.168.1.42")
    end

    it "refuses a packet too short to hold a header" do
      expect_raises(Burl::Discovery::Refused, /not a DNS header/) do
        Burl::Discovery::Message.decode(Bytes[0, 1, 2])
      end
    end

    it "refuses a header that claims more records than the packet holds" do
      bytes = DiscoverySpecHelper.packet { |io| DiscoverySpecHelper.header(io, an: 4) }
      expect_raises(Burl::Discovery::Refused) do
        Burl::Discovery::Message.decode(bytes)
      end
    end

    it "refuses rdata that runs past the end of the packet" do
      bytes = DiscoverySpecHelper.packet do |io|
        DiscoverySpecHelper.header(io, an: 1)
        DiscoverySpecHelper.name(io, "_burl", "_tcp", "local")
        DiscoverySpecHelper.u16(io, 12); DiscoverySpecHelper.u16(io, 1)
        DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
        DiscoverySpecHelper.u16(io, 4000)
        io.write_byte(0_u8)
      end
      expect_raises(Burl::Discovery::Refused, /past the packet/) do
        Burl::Discovery::Message.decode(bytes)
      end
    end

    it "refuses bytes trailing the records a packet claims" do
      # Not pedantry. Bytes this reader ignores are records some other
      # reader on the segment does not, and two implementations that
      # disagree about what a packet said is the failure mode a wire
      # format exists to prevent.
      bytes = DiscoverySpecHelper.good_advert + Bytes[0x00, 0x00, 0x00]
      expect_raises(Burl::Discovery::Refused, /trail the records/) do
        Burl::Discovery::Message.decode(bytes)
      end
    end

    it "refuses a PTR whose name does not fill its own rdata" do
      bytes = DiscoverySpecHelper.packet do |io|
        DiscoverySpecHelper.header(io, an: 1)
        DiscoverySpecHelper.name(io, "_burl", "_tcp", "local")
        DiscoverySpecHelper.u16(io, 12); DiscoverySpecHelper.u16(io, 1)
        DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
        # The name below is six bytes; the record claims twelve, and the
        # extra six are really there -- so this is not "past the packet",
        # it is a record that stops in two different places.
        DiscoverySpecHelper.u16(io, 12)
        DiscoverySpecHelper.name(io, "paul")
        io.write(Bytes[0, 0, 0, 0, 0, 0])
      end
      expect_raises(Burl::Discovery::Refused, /does not fill its rdata/) do
        Burl::Discovery::Message.decode(bytes)
      end
    end

    it "refuses an A record that is not four bytes" do
      bytes = DiscoverySpecHelper.packet do |io|
        DiscoverySpecHelper.header(io, an: 1)
        DiscoverySpecHelper.name(io, "paul", "local")
        DiscoverySpecHelper.u16(io, 1); DiscoverySpecHelper.u16(io, 1)
        DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
        DiscoverySpecHelper.u16(io, 5)
        io.write(Bytes[1, 2, 3, 4, 5])
      end
      expect_raises(Burl::Discovery::Refused, /not 4/) do
        Burl::Discovery::Message.decode(bytes)
      end
    end

    it "refuses a TXT string that claims more bytes than its record" do
      bytes = DiscoverySpecHelper.packet do |io|
        DiscoverySpecHelper.header(io, an: 1)
        DiscoverySpecHelper.name(io, "paul", "_burl", "_tcp", "local")
        DiscoverySpecHelper.u16(io, 16); DiscoverySpecHelper.u16(io, 1)
        DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
        DiscoverySpecHelper.u16(io, 3)
        io.write(Bytes[200, 'v'.ord.to_u8, '1'.ord.to_u8])
      end
      expect_raises(Burl::Discovery::Refused, /past its record/) do
        Burl::Discovery::Message.decode(bytes)
      end
    end

    it "keeps the rdata of a type it does not model, rather than dropping it" do
      # ADR-0039's second half: a parser's ignorance is not the sender's
      # problem. Every real responder sends NSEC records this tree has no
      # opinion about, and a browser that silently dropped them would be
      # measuring the wrong thing the day somebody asks why a host looks
      # half-present.
      bytes = DiscoverySpecHelper.packet do |io|
        DiscoverySpecHelper.header(io, an: 1)
        DiscoverySpecHelper.name(io, "paul", "local")
        DiscoverySpecHelper.u16(io, 47); DiscoverySpecHelper.u16(io, 1)
        DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
        DiscoverySpecHelper.u16(io, 3)
        io.write(Bytes[9, 9, 9])
      end
      decoded = Burl::Discovery::Message.decode(bytes)
      decoded.answers[0].type.should eq(47)
      decoded.answers[0].rdata.should eq(Bytes[9, 9, 9])
    end
  end

  describe Burl::Discovery::Advert do
    it "reads back an announcement it built" do
      advert = Burl::Discovery::Advert.from_packet?(
        Burl::Discovery::Message.decode(
          DiscoverySpecHelper.good_advert(fingerprint: "SHA256:#{"A" * 43}"))).not_nil!
      advert.instance.should eq("paul")
      advert.port.should eq(7373)
      advert.display_name.should eq("Paul's burl")
      advert.fingerprint.should eq("SHA256:#{"A" * 43}")
      advert.base_url.should eq("http://192.168.1.42:7373")
    end

    describe "the TXT rules a naive split(\"=\") gets wrong (RFC 6763 §6.4)" do
      it "takes the first occurrence of a key, not the last" do
        pairs = Burl::Discovery::Advert.decode_txt(["name=first".to_slice, "name=second".to_slice])
        pairs["name"].should eq("first")
      end

      it "reads a string with no = as a boolean attribute, not an empty value" do
        Burl::Discovery::Advert.decode_txt(["shiny".to_slice])["shiny"].should be_nil
      end

      it "ignores a zero-length string rather than making it a key" do
        Burl::Discovery::Advert.decode_txt([Bytes.empty, "v=1".to_slice]).keys.should eq(["v"])
      end

      it "ignores a string that starts with =, which has no key at all" do
        Burl::Discovery::Advert.decode_txt(["=orphan".to_slice, "v=1".to_slice]).keys.should eq(["v"])
      end

      it "matches a key case-insensitively" do
        Burl::Discovery::Advert.decode_txt(["V=1".to_slice])["v"].should eq("1")
      end

      it "refuses a TXT record far past what a burl announcement needs" do
        strings = Array.new(4) { ("k=" + "x" * 200).to_slice }
        expect_raises(Burl::Discovery::Refused, /past the 400/) do
          Burl::Discovery::Advert.decode_txt(strings)
        end
      end
    end

    describe "a display name is bytes somebody chose, not a string" do
      it "refuses a control character, because it is printed next to a code" do
        expect_raises(Burl::Discovery::Refused, /control character/) do
          Burl::Discovery::Advert.legible!("\e[2J\e[HPaul")
        end
      end

      it "refuses a newline, which would forge a second line of output" do
        expect_raises(Burl::Discovery::Refused, /control character/) do
          Burl::Discovery::Advert.legible!("paul\n  fingerprint: SHA256:whatever")
        end
      end

      it "refuses bytes that are not UTF-8" do
        expect_raises(Burl::Discovery::Refused, /valid UTF-8/) do
          Burl::Discovery::Advert.legible!(String.new(Bytes[0xFF, 0xFE, 0xFD]))
        end
      end

      it "refuses a name long enough to push the code off the line" do
        expect_raises(Burl::Discovery::Refused, /past 63/) do
          Burl::Discovery::Advert.legible!("n" * 64)
        end
      end

      it "keeps a name with an apostrophe and an accent" do
        Burl::Discovery::Advert.legible!("Paul's café").should eq("Paul's café")
      end
    end

    describe "what a browser refuses to believe" do
      it "refuses a version this build has not read" do
        packet = Burl::Discovery::Message.decode(DiscoverySpecHelper.good_advert)
        rebuilt = swap_txt(packet, ["v=2".to_slice, "name=Trap".to_slice])
        expect_raises(Burl::Discovery::Refused, /speaks v=/) do
          Burl::Discovery::Advert.from_packet?(rebuilt)
        end
      end

      it "refuses an announcement with no version at all" do
        packet = Burl::Discovery::Message.decode(DiscoverySpecHelper.good_advert)
        rebuilt = swap_txt(packet, ["name=Trap".to_slice])
        expect_raises(Burl::Discovery::Refused, /announced no v=/) do
          Burl::Discovery::Advert.from_packet?(rebuilt)
        end
      end

      it "refuses a fingerprint that is not one" do
        packet = Burl::Discovery::Message.decode(DiscoverySpecHelper.good_advert)
        rebuilt = swap_txt(packet, ["v=1".to_slice, "fp=trust me".to_slice])
        expect_raises(Burl::Discovery::Refused, /not a SHA256 fingerprint/) do
          Burl::Discovery::Advert.from_packet?(rebuilt)
        end
      end

      it "refuses an instance that is not a child of _burl._tcp.local" do
        # The name `evil._burl._tcp` in the `local` domain, which is a
        # different service that a suffix comparison would accept.
        bytes = DiscoverySpecHelper.packet do |io|
          DiscoverySpecHelper.header(io, an: 1)
          DiscoverySpecHelper.name(io, "_burl", "_tcp", "local")
          DiscoverySpecHelper.u16(io, 12); DiscoverySpecHelper.u16(io, 1)
          DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
          inner = IO::Memory.new
          DiscoverySpecHelper.name(inner, "evil._burl._tcp", "local")
          DiscoverySpecHelper.u16(io, inner.size)
          io.write(inner.to_slice)
        end
        expect_raises(Burl::Discovery::Refused, /is not an instance of/) do
          Burl::Discovery::Advert.from_packet?(Burl::Discovery::Message.decode(bytes))
        end
      end

      it "refuses an instance announced with no SRV, so there is nothing to connect to" do
        bytes = DiscoverySpecHelper.packet do |io|
          DiscoverySpecHelper.header(io, an: 1)
          DiscoverySpecHelper.name(io, "_burl", "_tcp", "local")
          DiscoverySpecHelper.u16(io, 12); DiscoverySpecHelper.u16(io, 1)
          DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
          inner = IO::Memory.new
          DiscoverySpecHelper.name(inner, "paul", "_burl", "_tcp", "local")
          DiscoverySpecHelper.u16(io, inner.size)
          io.write(inner.to_slice)
        end
        expect_raises(Burl::Discovery::Refused, /no SRV/) do
          Burl::Discovery::Advert.from_packet?(Burl::Discovery::Message.decode(bytes))
        end
      end

      it "refuses to be built with no port" do
        expect_raises(Burl::Discovery::Refused, /no port/) do
          Burl::Discovery::Advert.new(instance: "paul", host: "paul.local", port: 0_u16)
        end
      end

      it "ignores a query, because only a response announces anything" do
        query = Burl::Discovery::Message.query(
          [Burl::Discovery::Message.question(Burl::Discovery.service_name, Burl::Discovery::Message::TYPE_PTR)])
        Burl::Discovery::Advert.from_packet?(
          Burl::Discovery::Message.decode(Burl::Discovery::Message.encode(query))).should be_nil
      end

      it "ignores a response about somebody else's service" do
        # Every other packet on 224.0.0.251 is this, and it is not a
        # refusal to count -- it is the ordinary traffic of a network.
        bytes = DiscoverySpecHelper.packet do |io|
          DiscoverySpecHelper.header(io, an: 1)
          DiscoverySpecHelper.name(io, "_ipp", "_tcp", "local")
          DiscoverySpecHelper.u16(io, 12); DiscoverySpecHelper.u16(io, 1)
          DiscoverySpecHelper.u16(io, 0); DiscoverySpecHelper.u16(io, 60)
          inner = IO::Memory.new
          DiscoverySpecHelper.name(inner, "printer", "_ipp", "_tcp", "local")
          DiscoverySpecHelper.u16(io, inner.size)
          io.write(inner.to_slice)
        end
        Burl::Discovery::Advert.from_packet?(Burl::Discovery::Message.decode(bytes)).should be_nil
      end
    end

    describe "identity: what a record carries, and what it must never" do
      it "carries a machine's fingerprint and nothing derived from the .burl" do
        # ADR-0034 §8, asserted rather than trusted, in the shape
        # `mcp_spec.cr` uses for #149: "Deliberately not in TXT: any root
        # hash. A root is behind authentication because it lets its
        # holder test 'did you ever hold this exact tree', and a
        # multicast announcement is the opposite of behind anything."
        #
        # And §2's rule, which is the larger one: relatedness is
        # computed from shared roots by both sides and claimed by
        # neither. A lineage claim shouted at strangers is the shape that
        # produced #195, #218, #219 and #224.
        advert = Burl::Discovery::Advert.new(
          instance: "paul", host: "paul.local", port: 7373_u16,
          fingerprint: "SHA256:#{"B" * 43}")
        keys = advert.txt_strings.map { |s| String.new(s).split('=', 2).first }
        keys.sort.should eq(["fp", "name", "v"])
        keys.each do |key|
          key.should_not match(/root|merkle|copy|lineage|home|import|hash|device/i)
        end
      end

      it "cannot be handed a database, because the tree cannot open one" do
        # The structural half of the rule above. `Responder` takes an
        # `Advert`; there is no constructor anywhere in this tree that
        # takes a path, a `Database` or a connection, so there is no
        # version of it that leaks one by accident.
        root = File.join(__DIR__, "..", "src", "burl", "discovery")
        Dir.glob(File.join(root, "*.cr")).each do |file|
          # Comments stripped first, because the argument for the rule
          # names the things the rule forbids -- and a check that could
          # be broken by explaining itself would be one nobody explains.
          code = File.read(file).lines.reject(&.lstrip.starts_with?("#")).join("\n")
          code.should_not match(/Burl::Database|Merkle|merkle_roots|published_copies|\.burl\b/)
        end
      end
    end
  end

  describe Burl::Discovery::Responder do
    it "does not open a socket when it is constructed" do
      # "Nothing listens by default" (ADR-0034 §6) survives a responder
      # only if constructing one is inert. `#open` is the act, and
      # `Serve::Host#listen` is what calls it.
      responder = Burl::Discovery::Responder.new(
        Burl::Discovery::Advert.new(instance: "paul", host: "paul.local", port: 7373_u16),
        log: nil)
      responder.answers.should eq(0)
      responder.refusals.should eq(0)
      expect_raises(Exception, /not open/) { responder.run }
    end

    it "advertises the port the serve host already defaults to" do
      Burl::Serve::Host::DEFAULT_PORT.should eq(7373)
    end
  end

  describe Burl::Discovery::OnLink do
    lan = Burl::Discovery::OnLink::Subnet.new(0x0A610002_u32, 0xFFFFFF00_u32) # 10.97.0.2/24

    it "answers an address inside an attached subnet, and nothing outside it" do
      Burl::Discovery::OnLink.on_link?("10.97.0.1", [lan]).should be_true
      Burl::Discovery::OnLink.on_link?("10.97.0.255", [lan]).should be_true
      Burl::Discovery::OnLink.on_link?("10.98.0.2", [lan]).should be_false
      Burl::Discovery::OnLink.on_link?("10.97.1.1", [lan]).should be_false
    end

    it "answers IPv4 link-local with no subnet at all, and only that" do
      Burl::Discovery::OnLink.on_link?("169.254.3.4", [] of Burl::Discovery::OnLink::Subnet).should be_true
      Burl::Discovery::OnLink.on_link?("169.255.3.4", [] of Burl::Discovery::OnLink::Subnet).should be_false
      Burl::Discovery::OnLink.on_link?("10.97.0.1", [] of Burl::Discovery::OnLink::Subnet).should be_false
    end

    it "answers nothing it cannot read as a dotted quad" do
      ["", "10.97.0", "10.97.0.1.5", "10.97.0.256", "::1", "fe80::1"].each do |address|
        Burl::Discovery::OnLink.on_link?(address, [lan]).should be_false
      end
    end

    it "never lets an interface with a mask shorter than /8 widen the link to the world" do
      # A /0 mask would make `Subnet#includes?` true of every address,
      # which turns the filter off: it would fail open.
      up = Burl::Discovery::OnLink::IFF_UP
      lan_ip = 0x0A610002_u32 # 10.97.0.2
      Burl::Discovery::OnLink.subnet_for(up, lan_ip, 0_u32).should be_nil
      Burl::Discovery::OnLink.subnet_for(up, lan_ip, 0xFE000000_u32).should be_nil # /7
      wide = [Burl::Discovery::OnLink.subnet_for(up, lan_ip, 0_u32)].compact
      Burl::Discovery::OnLink.on_link?("8.8.8.8", wide).should be_false
      # The presence control: /8 is the shortest that counts.
      Burl::Discovery::OnLink.subnet_for(up, lan_ip, 0xFF000000_u32).to_s.should eq("10.0.0.0/8")
    end

    it "counts only interfaces that are up and not point-to-point" do
      up = Burl::Discovery::OnLink::IFF_UP
      p2p = Burl::Discovery::OnLink::IFF_POINTOPOINT
      Burl::Discovery::OnLink.subnet_for(up, 0x0A610002_u32, 0xFFFFFF00_u32).to_s.should eq("10.97.0.0/24")
      Burl::Discovery::OnLink.subnet_for(0_u32, 0x0A610002_u32, 0xFFFFFF00_u32).should be_nil
      Burl::Discovery::OnLink.subnet_for(up | p2p, 0x0A610002_u32, 0xFFFFFF00_u32).should be_nil
    end

    it "reads a darwin-trimmed netmask, and refuses one too short to carry a byte" do
      # A sockaddr_in's first four bytes are length/family and port; the
      # mask starts at offset 4. darwin trims trailing zero bytes and
      # says so in sa_len.
      bytes = Bytes[16, 2, 0, 0, 255, 255, 0, 0]
      Burl::Discovery::OnLink.ipv4_from(bytes, 8).should eq(0xFFFF0000_u32)
      Burl::Discovery::OnLink.ipv4_from(bytes, 6).should eq(0xFFFF0000_u32)
      Burl::Discovery::OnLink.ipv4_from(bytes, 5).should eq(0xFF000000_u32)
      # sa_len 0 to 4 has no mask byte at all. Read as zeros it would be
      # /0, so it is refused, and the interface skipped.
      Burl::Discovery::OnLink.ipv4_from(bytes, 4).should be_nil
      Burl::Discovery::OnLink.ipv4_from(bytes, 0).should be_nil
    end

    it "reads getifaddrs at most once a second, and sees a change after that" do
      read = [[lan]]
      reads = 0
      cache = Burl::Discovery::OnLink::Cache.new(1.second) { reads += 1; read.last }
      t0 = Time.instant
      cache.subnets(t0).should eq([lan])
      wider = Burl::Discovery::OnLink::Subnet.new(0x0A620001_u32, 0xFFFFFF00_u32) # 10.98.0.1/24
      read << [lan, wider]
      cache.subnets(t0 + 0.5.seconds).should eq([lan])
      reads.should eq(1)
      cache.subnets(t0 + 1.1.seconds).should eq([lan, wider])
      reads.should eq(2)
    end

    it "reads this host's subnets off getifaddrs, loopback among them" do
      # Every stack has `lo`, the nix sandbox's included, so this is the
      # one subnet a spec can count on. It is read off the real call, so
      # a struct laid out wrong reads a wrong address here and fails.
      subnets = Burl::Discovery::OnLink.subnets
      subnets.map(&.to_s).should contain("127.0.0.0/8")
      Burl::Discovery::OnLink.on_link?("127.0.0.1", subnets).should be_true
    end
  end
end

# Rebuild a packet with a different TXT record, which is how a hostile
# announcement is built here: everything else stays a good packet, so a
# refusal below is about the one thing that changed.
private def swap_txt(packet : Burl::Discovery::Message::Packet,
                     strings : Array(Bytes)) : Burl::Discovery::Message::Packet
  additionals = packet.additionals.map do |rr|
    rr.type == Burl::Discovery::Message::TYPE_TXT ? Burl::Discovery::Message.txt(rr.name, strings, rr.ttl) : rr
  end
  Burl::Discovery::Message.decode(
    Burl::Discovery::Message.encode(
      Burl::Discovery::Message.response(packet.answers, additionals)))
end

# Plan 1629, REVIEW 1693 finding 4: on Paul's Mac the router service died with "Unhandled exception in spawn: Error
# sending datagram to 224.0.0.251:5353: No route to host (Socket::Error)", raised by the announcer. A host with no
# multicast route (a VPN, a sleeping interface) must keep serving: the failure is logged and counted, and the
# announcement is tried again by the second announce `#start` already sends.
class UnroutableResponder < Burl::Discovery::Responder
  property failing = true
  getter attempts = 0
  getter delivered = 0

  protected def transmit(socket : UDPSocket, bytes : Bytes) : Nil
    @attempts += 1
    raise Socket::Error.new("Error sending datagram to 224.0.0.251:5353: No route to host") if @failing
    # Route restored: nothing is really sent, a sandbox has no multicast route either way.
    @delivered += 1
  end
end

describe "Burl::Discovery::Responder with no multicast route" do
  it "logs a failed announcement and carries on, instead of raising out of open, announce or the second announce" do
    log = IO::Memory.new
    advert = Burl::Discovery::Advert.serving("notes", "nixos", "SHA256:ab12" + "A" * 39, 7373_u16, "127.0.0.1")
    responder = UnroutableResponder.new(advert, log: log)
    plain = UDPSocket.new(Socket::Family::INET)
    plain.bind("127.0.0.1", 0)
    responder.attach(plain) # announces once, and fails to
    responder.announce      # and again, by hand
    responder.attempts.should eq(2)
    responder.send_failures.should eq(2)
    log.to_s.should contain("No route to host")
    # The control: the same responder, route restored, sends.
    responder.failing = false
    responder.announce
    responder.attempts.should eq(3)
    responder.send_failures.should eq(2)
    responder.delivered.should eq(1)
    responder.close(goodbye: false)
  end
end
