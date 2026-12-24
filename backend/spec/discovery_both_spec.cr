require "./spec_helper"
require "../src/burl/discovery"

# A phone asks for a notebook with one packet that holds two questions: the
# plain service name, then the subtype for the eight characters of the
# notebook's id (plan 187, slice LINKHOME part 6). A computer that serves it
# answers both in one reply. The subtype is still named only when the packet
# asked for it.

private BOTH_HINT = "6a1b2c3d"

# What Android 15 sends for `_burl._tcp` with the subtype `_6a1b2c3d`, traced
# from its `MdnsPacketWriter`: the header, the plain question, then the
# subtype question, whose name ends in a pointer back to the first.
private def android_packet(unicast : Bool) : Bytes
  klass = unicast ? "8001" : "0001"
  ("000100000002000000000000" +
    "055f6275726c045f746370056c6f63616c00000c" + klass +
    "095f3661316232633364045f737562c00c000c" + klass).hexbytes
end

private class BothResponder < Burl::Discovery::Responder
  getter grouped = [] of Bytes

  protected def transmit(socket : UDPSocket, bytes : Bytes) : Nil
    @grouped << bytes.dup
  end
end

private def both_advert(notebook : String = "notes", hostname : String = "nixos",
                        path : String? = nil, new_fingerprint : String? = nil,
                        address : String = "127.0.0.1") : Burl::Discovery::Advert
  Burl::Discovery::Advert.serving(notebook, hostname, "SHA256:ab12" + "A" * 39, 7373_u16, address,
    path: path, new_fingerprint: new_fingerprint, notebook_id: "6a1b2c3d4e5f60718293a4b5c6d7e8f9")
end

private def with_both_responder(advert : Burl::Discovery::Advert = both_advert, &)
  responder = BothResponder.new(advert)
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind("127.0.0.1", 0)
  responder.attach(socket)
  responder.start
  asker = UDPSocket.new(Socket::Family::INET)
  asker.bind("127.0.0.1", 0)
  asker.read_timeout = 300.milliseconds
  begin
    yield responder, asker, socket.local_address
  ensure
    asker.close
    responder.close(goodbye: false)
  end
end

private def both_reply(asker : UDPSocket) : Bytes?
  buffer = Bytes.new(Burl::Discovery::Message::MAX_PACKET)
  size, _ = asker.receive(buffer)
  buffer[0, size].dup
rescue IO::TimeoutError
  nil
end

private def both_ask(asker : UDPSocket, to : Socket::IPAddress, names : Array(String)) : Bytes?
  questions = names.map do |name|
    Burl::Discovery::Message.question(name, Burl::Discovery::Message::TYPE_PTR, unicast: true)
  end
  asker.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.query(questions)), to: to)
  both_reply(asker)
end

private def both_answered(bytes : Bytes) : Array(String)
  Burl::Discovery::Message.decode(bytes).answers.map(&.name)
end

private def both_names : Array(String)
  [Burl::Discovery.service_name, Burl::Discovery.hint_name(BOTH_HINT)]
end

describe "one packet that asks for the service and for the eight characters" do
  it "answers both, to the asker, for the packet a phone sends" do
    with_both_responder do |_, asker, to|
      asker.send(android_packet(unicast: true), to: to)
      reply = both_reply(asker).not_nil!
      both_answered(reply).should eq(both_names)
      packet = Burl::Discovery::Message.decode(reply)
      packet.answers.map(&.target).uniq!.size.should eq(1)
      packet.additionals.compact_map(&.address).should eq(["127.0.0.1"])
      Burl::Discovery::Advert.from_packet?(packet, BOTH_HINT).not_nil!.port.should eq(7373)
      Burl::Discovery::Advert.from_packet?(packet).not_nil!.port.should eq(7373)
    end
  end

  it "answers both, to the group, when the packet does not ask for a unicast reply" do
    with_both_responder do |responder, asker, to|
      before = responder.grouped.size
      asker.send(android_packet(unicast: false), to: to)
      deadline = Time.instant + 2.seconds
      while responder.grouped.size == before && Time.instant < deadline
        sleep 10.milliseconds
      end
      both_answered(responder.grouped.last).should eq(both_names)
    end
  end

  it "answers both whichever question comes first" do
    with_both_responder do |_, asker, to|
      both_answered(both_ask(asker, to, both_names.reverse).not_nil!).should eq(both_names)
    end
  end

  it "answers a question asked twice once" do
    with_both_responder do |_, asker, to|
      plain, own = both_names
      both_answered(both_ask(asker, to, [plain, plain]).not_nil!).should eq([plain])
      both_answered(both_ask(asker, to, [own, own]).not_nil!).should eq([own])
    end
  end

  it "gives the plain answer alone when the other question is for another eight" do
    with_both_responder do |_, asker, to|
      plain = Burl::Discovery.service_name
      reply = both_ask(asker, to, [plain, Burl::Discovery.hint_name("6a1b2c3e")]).not_nil!
      both_answered(reply).should eq([plain])
      String.new(reply).scrub.should_not contain("_sub")
      String.new(reply).scrub.should_not contain(BOTH_HINT)
    end
  end

  # The longest names a serving computer can advertise, with everything it
  # can state, against one Ethernet frame less the IP and UDP headers. The
  # second answer is one PTR record and nothing else.
  it "fits one datagram with both answers, and adds one record to the plain reply" do
    longest = both_advert("n" * 200, "h" * 63, path: "/n/" + "p" * 59 + "/",
      new_fingerprint: "v2:" + "B" * 43, address: "255.255.255.255").with_pairing(true)
    {longest, both_advert}.each do |advert|
      with_both_responder(advert) do |_, asker, to|
        alone = both_ask(asker, to, [Burl::Discovery.service_name]).not_nil!
        both = both_ask(asker, to, both_names).not_nil!
        instance = Burl::Discovery::Message.decode(alone).answers.first.target.not_nil!
        record = Burl::Discovery::Name.encode(Burl::Discovery.hint_name(BOTH_HINT)).size + 10 +
                 Burl::Discovery::Name.encode(instance).size
        (both.size - alone.size).should eq(record)
        both.size.should be <= 1472
        (both.size.to_f / alone.size).should be < 1.5
      end
    end
  end
end
