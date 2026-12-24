require "./spec_helper"
require "../src/burl/discovery"

# A link may carry eight characters of its notebook's id (plan 187, slice
# LINKHOME part 4). A computer that serves that notebook answers a question
# for those eight, a DNS-SD subtype, and says nothing of them otherwise. The
# sockets here are on loopback; what goes to the group is recorded instead.

private HINT     = "6a1b2c3d"
private NOTEBOOK = "6a1b2c3d4e5f60718293a4b5c6d7e8f9"

private class HintResponder < Burl::Discovery::Responder
  getter sent = [] of Bytes

  protected def transmit(socket : UDPSocket, bytes : Bytes) : Nil
    @sent << bytes.dup
  end
end

private def hint_advert(notebook_id : String? = NOTEBOOK) : Burl::Discovery::Advert
  Burl::Discovery::Advert.serving("notes", "nixos", "SHA256:ab12" + "A" * 39, 7373_u16, "127.0.0.1",
    notebook_id: notebook_id)
end

private def with_hint_responder(advert : Burl::Discovery::Advert = hint_advert, &)
  responder = HintResponder.new(advert)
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

# What comes back to one question asked directly, or nil for silence.
private def hint_answer(asker : UDPSocket, to : Socket::IPAddress, name : String) : Burl::Discovery::Message::Packet?
  question = Burl::Discovery::Message.question(name, Burl::Discovery::Message::TYPE_PTR, unicast: true)
  asker.send(Burl::Discovery::Message.encode(Burl::Discovery::Message.query([question])), to: to)
  buffer = Bytes.new(Burl::Discovery::Message::MAX_PACKET)
  size, _ = asker.receive(buffer)
  Burl::Discovery::Message.decode(buffer[0, size])
rescue IO::TimeoutError
  nil
end

private def hint_names(packet : Burl::Discovery::Message::Packet) : Array(String)
  packet.records.flat_map { |record| [record.name, record.target].compact }
end

describe "a served notebook and the eight characters of its id" do
  it "keeps the first eight of the id it serves, and none of anything else" do
    hint_advert.hint.should eq(HINT)
    hint_advert.at("10.0.0.1").hint.should eq(HINT)
    hint_advert.with_pairing(true).hint.should eq(HINT)
    [nil, "", "6a1b2c3", "6A1B2C3D4E5F", "not-a-notebook-id"].each do |id|
      hint_advert(id).hint.should be_nil
    end
  end

  it "says nothing of them when it announces, says goodbye, or answers the plain question" do
    with_hint_responder do |responder, asker, to|
      plain = hint_answer(asker, to, Burl::Discovery.service_name).not_nil!
      responder.announce
      responder.goodbye
      packets = responder.sent.map { |bytes| Burl::Discovery::Message.decode(bytes) } + [plain]
      packets.size.should be >= 4
      packets.each do |packet|
        hint_names(packet).each do |name|
          name.should_not contain("_sub")
          name.should_not contain(HINT)
        end
        packet.records.compact_map(&.address).should eq(["127.0.0.1"]) # the control: a whole answer
      end
      responder.sent.each { |bytes| String.new(bytes).scrub.should_not contain(HINT) }
    end
  end

  it "answers nothing to a question that lists service types" do
    with_hint_responder do |_, asker, to|
      hint_answer(asker, to, "_services._dns-sd._udp.local").should be_nil
    end
  end

  it "answers the question for its own eight, under that name" do
    with_hint_responder do |_, asker, to|
      name = "_#{HINT}._sub._burl._tcp.local"
      Burl::Discovery.hint_name(HINT).should eq(name)
      answer = hint_answer(asker, to, name).not_nil!
      answer.answers.map(&.name).should eq([name])
      advert = Burl::Discovery::Advert.from_packet?(answer, HINT).not_nil!
      advert.port.should eq(7373)
      advert.instance.should eq(hint_advert.instance)
    end
  end

  it "answers no other eight, and nothing that is not exactly eight lower-case hex" do
    with_hint_responder do |_, asker, to|
      ["_6a1b2c3e", "_6A1B2C3D", "_6a1b2c3", "_6a1b2c3d4", "_6a1b2c3g", "6a1b2c3d"].each do |label|
        name = "#{label}._sub._burl._tcp.local"
        {name, hint_answer(asker, to, name)}.should eq({name, nil})
      end
      hint_answer(asker, to, Burl::Discovery.hint_name(HINT)).should_not be_nil # the control
    end
  end

  it "answers no eight when it serves a notebook with no id" do
    with_hint_responder(hint_advert(nil)) do |_, asker, to|
      hint_answer(asker, to, Burl::Discovery.hint_name(HINT)).should be_nil
      hint_answer(asker, to, Burl::Discovery.service_name).should_not be_nil # the control
    end
  end
end

# A browser whose group is a loopback socket that keeps what it was asked,
# and whose own socket a spec can send answers to.
private def with_hint_browser(&)
  group = UDPSocket.new(Socket::Family::INET)
  group.bind("127.0.0.1", 0)
  group.read_timeout = 300.milliseconds
  socket = UDPSocket.new(Socket::Family::INET)
  socket.bind("127.0.0.1", 0)
  browser = Burl::Discovery::Browser.new(port: group.local_address.port, group: "127.0.0.1", socket: socket,
    interfaces: -> { Burl::Discovery::Interfaces::Choice.new([] of Burl::Discovery::Interface, [] of Burl::Discovery::Interfaces::Skipped) })
  begin
    yield browser, group, socket.local_address
  ensure
    browser.close
    group.close
  end
end

private def hint_asked(group : UDPSocket) : Array(String)
  buffer = Bytes.new(Burl::Discovery::Message::MAX_PACKET)
  size, _ = group.receive(buffer)
  Burl::Discovery::Message.decode(buffer[0, size]).questions.map(&.name)
end

private def hint_reply(records : {Array(Burl::Discovery::Message::Record_), Array(Burl::Discovery::Message::Record_)}) : Bytes
  Burl::Discovery::Message.encode(Burl::Discovery::Message.response(records[0], records[1]))
end

describe "looking for a notebook by the eight characters of its id" do
  it "asks for them alone, and takes only an answer under that name" do
    with_hint_browser do |browser, group, at|
      browser.ask(HINT).should be_true
      hint_asked(group).should eq([Burl::Discovery.hint_name(HINT)])

      group.send(hint_reply(hint_advert.records), to: at)
      browser.receive(300.milliseconds).should be_nil
      group.send(hint_reply(hint_advert.hint_records), to: at)
      browser.receive(300.milliseconds).not_nil!.advert.port.should eq(7373)
    end
  end

  it "asks the plain question when given none" do
    with_hint_browser do |browser, group, at|
      browser.ask.should be_true
      hint_asked(group).should eq([Burl::Discovery.service_name])
      group.send(hint_reply(hint_advert.records), to: at)
      browser.receive(300.milliseconds).should_not be_nil
    end
  end

  it "asks for nothing that is not exactly eight lower-case hex" do
    with_hint_browser do |browser, _, _|
      ["", "6a1b2c3", "6A1B2C3D", "6a1b2c3d4", "6a1b._su"].each do |bad|
        expect_raises(ArgumentError) { browser.ask(bad) }
      end
    end
  end
end
