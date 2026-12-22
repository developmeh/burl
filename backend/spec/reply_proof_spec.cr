require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/phone_engine"

# Plan 2622, HK3: a reply home signs names the digest it declares, so a
# streamed body is covered by its X-Burl-Sha256. An asker holding home's
# proved host key sends a nonce on the fork, /sync/tree, /fresh,
# /sync/ack, /sync/up, /sync/up/file and /receive, and acts on a 2xx only
# when it carries home's signature for that nonce, that request and that
# digest. A reply that is not a 2xx is handled as today and writes nothing.
# An asker with no proved key (an older home) sends no nonce and checks
# nothing, as before.

# How the forwarder below changes a reply on its way.
enum RpFault
  None
  DropSignature
  Replay
  Body
  DigestAndBody
  Refuse
end

# Forwards every request to a real host and changes the reply as `fault`
# says: drops the signature, asks home with another nonce, flips a body
# byte, swaps the body and its declared digest together, or answers 409
# itself (`refuse_status`, 409 unless set) with no signature, on every
# path or on `only`.
private class RpForwarder
  property fault : RpFault = RpFault::None
  property refuse_status : Int32 = 409
  # The one path the fault applies to; every path when nil.
  property only : String? = nil

  @server : HTTP::Server

  def initialize(@upstream : String, pair : Burl::Serve::HostKeyPair)
    @server = StandIn.on_channel(pair) { |context| forward(context) }
  end

  def listen(&)
    address = @server.bind_tcp("127.0.0.1", 0)
    spawn { @server.listen }
    Fiber.yield
    begin
      yield "http://127.0.0.1:#{address.port}"
    ensure
      @server.close
    end
  end

  private def forward(context : HTTP::Server::Context) : Nil
    request = context.request
    fault = (@only.nil? || request.path == @only) ? @fault : RpFault::None
    headers = request.headers.dup
    {"Host", "Accept-Encoding", Burl::Serve::Host::KEEPALIVE_HEADER, "Content-Length"}.each { |name| headers.delete(name) }
    if fault.refuse? && request.path != "/host"
      context.response.status_code = @refuse_status
      context.response.content_type = "text/plain"
      context.response.print("not allowed here")
      return
    end
    if fault.replay? && request.path != "/host" && headers.has_key?(Burl::Serve::Host::NONCE_HEADER)
      headers[Burl::Serve::Host::NONCE_HEADER] = Random::Secure.hex(16)
    end
    answer = OnChannel.exec(request.method, "#{@upstream}#{request.resource}", headers: headers,
      body: request.body.try(&.gets_to_end))
    body = answer.body.to_slice.dup
    context.response.status_code = answer.status_code
    answer.headers.each do |name, values|
      next if {"content-length", "content-encoding", "transfer-encoding"}.includes?(name.downcase)
      values.each { |value| context.response.headers.add(name, value) }
    end
    unless request.path == "/host"
      case fault
      when .drop_signature?
        context.response.headers.delete(Burl::Serve::Host::HOST_SIGNATURE_HEADER)
      when .body?
        body[body.size // 2] ^= 0xFF_u8 unless body.empty?
      when .digest_and_body?
        body = "other bytes entirely".to_slice
        context.response.headers[Burl::Serve::Host::DIGEST_HEADER] = Digest::SHA256.hexdigest(body)
      end
    end
    context.response.write(body)
  end
end

private def rp_with_home(mount : String = "", &)
  with_test_db do |db|
    note = Burl::Notes.new(db.db).create(nil, "Home note", body: "one")
    db.save
    gate = Burl::Serve::Gate.new
    spool = File.join(Dir.tempdir, "rp-spool-#{Random::Secure.hex(4)}")
    Dir.mkdir(spool)
    host = Burl::Serve::Host.new(db, gate, spool, log: nil, host_key: Burl::Serve::HostKey.generate,
      receive_enabled: true, forks_enabled: true, mount: mount)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate, db, note
    ensure
      host.close
      FileUtils.rm_rf(spool)
    end
  end
end

# The home's host key, proved at /host through the forwarder.
private def rp_proved(url : String, gate : Burl::Serve::Gate) : Burl::Serve::Client::Identity
  identity, _ = Burl::Serve::Client.authenticate(url, gate.code, pin: false)
  identity.public_key.should_not be_nil
  identity
end

private def rp_sentence(identity : Burl::Serve::Client::Identity) : String
  Burl::Serve::Client.reply_not_proved(identity.name.presence || "127.0.0.1")
end

private def rp_destination(&)
  dir = File.join(Dir.tempdir, "rp-pull-#{Random::Secure.hex(4)}")
  Dir.mkdir(dir)
  begin
    yield File.join(dir, "copy.burl"), dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

# Nothing kept beside `destination`: no copy, and no file in the folder a
# pull writes its part in, which the fork leaves behind empty.
private def rp_nothing_kept(destination : String, dir : String) : Nil
  File.exists?(destination).should be_false
  Dir.glob(File.join(dir, "**", "*"), match: :dot_files).select { |path| File.file?(path) }.should be_empty
end

describe "a signed reply names the digest it declares (plan 2622, HK3)" do
  it "verifies for the digest it was made with and for no other" do
    pair = Burl::Serve::HostKeyPair.generate
    digest = "a" * 64
    signature = pair.sign_reply("POST", "/fork?note=n1", 200, "n1", digest)
    Burl::Serve::HostKeyPair.reply_signed?(pair.public_key, "POST", "/fork?note=n1", 200, "n1", signature, digest).should be_true
    Burl::Serve::HostKeyPair.reply_signed?(pair.public_key, "POST", "/fork?note=n1", 200, "n1", signature, "b" * 64).should be_false
    Burl::Serve::HostKeyPair.reply_signed?(pair.public_key, "POST", "/fork?note=n1", 200, "n1", signature).should be_false
  end
end

describe "the fork from a home with a proved host key (plan 2622, HK3)" do
  it "is kept when home signed it" do
    rp_with_home do |host, gate, _db, note|
      RpForwarder.new(host.base_url, host.host_key.pair).listen do |url|
        identity = rp_proved(url, gate)
        rp_destination do |destination, _dir|
          Burl::Serve::Client.fork(url, gate.code, note.stable_id, destination, proved: identity).copy_id.should_not be_empty
          File.exists?(destination).should be_true
        end
      end
    end
  end

  it "keeps nothing, and says the reply was not proved, when the signature is missing, made for another nonce, or made for another digest" do
    rp_with_home do |host, gate, _db, note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        {RpFault::DropSignature, RpFault::Replay, RpFault::DigestAndBody}.each do |fault|
          forwarder.fault = fault
          rp_destination do |destination, dir|
            expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
              Burl::Serve::Client.fork(url, gate.code, note.stable_id, destination, proved: identity)
            end
            rp_nothing_kept(destination, dir)
          end
        end
      end
    end
  end

  it "keeps nothing, with today's digest sentence, when a signed fork's body does not match its digest" do
    rp_with_home do |host, gate, _db, note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        forwarder.fault = RpFault::Body
        rp_destination do |destination, dir|
          expect_raises(Burl::Serve::Client::Corrupt, "did not match its digest; nothing was kept") do
            Burl::Serve::Client.fork(url, gate.code, note.stable_id, destination, proved: identity)
          end
          rp_nothing_kept(destination, dir)
        end
      end
    end
  end

  it "is refused as today, keeping nothing, when the answer is an unsigned refusal" do
    rp_with_home do |host, gate, _db, note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        forwarder.fault = RpFault::Refuse
        rp_destination do |destination, dir|
          refused = expect_raises(Burl::Serve::Client::Refused) do
            Burl::Serve::Client.fork(url, gate.code, note.stable_id, destination, proved: identity)
          end
          refused.status.should eq(409)
          rp_nothing_kept(destination, dir)
        end
      end
    end
  end

  it "is kept unsigned from an asker with no proved key, as before" do
    rp_with_home do |host, gate, _db, note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.fault = RpFault::DropSignature
      forwarder.listen do |url|
        rp_destination do |destination, _dir|
          Burl::Serve::Client.fork(url, gate.code, note.stable_id, destination).copy_id.should_not be_empty
        end
      end
    end
  end

  it "is signed for the path under a router's mount, by the host key /host proved there" do
    rp_with_home("/n/scratch") do |host, gate, _db, note|
      url = "#{host.base_url}/n/scratch"
      identity = rp_proved(url, gate)
      rp_destination do |destination, _dir|
        Burl::Serve::Client.fork(url, gate.code, note.stable_id, destination, proved: identity).copy_id.should_not be_empty
      end
    end
  end
end

describe "the phone's first pull from a home with a proved host key (plan 2622, HK3)" do
  it "leaves no copy when the fork's signature is missing" do
    with_scratch_path(".app") do |app|
      saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
      begin
        Burl::PhoneEngine.home!(app)
        rp_with_home do |host, gate, _db, note|
          forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
          forwarder.fault = RpFault::DropSignature
          forwarder.listen do |url|
            path = File.join(app, "pulled.burl")
            expect_raises(Burl::Serve::Client::ReplyNotProved) do
              Burl::PhoneEngine.pull_first(url, gate.code, note.stable_id, path)
            end
            File.exists?(path).should be_false
          end
        end
      ensure
        saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      end
    end
  end
end

describe "/fresh and /sync/ack from a home with a proved host key (plan 2622, HK3)" do
  it "takes a signed 204 and a signed ack, and refuses either unsigned" do
    rp_with_home do |host, gate, _db, note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        rp_destination do |destination, _dir|
          Burl::Serve::Client.fork(url, gate.code, note.stable_id, destination, proved: identity)
          copy = Burl::Database.open(destination)
          have = begin
            Burl::Fork::Fresh.of_copy(copy).not_nil!
          ensure
            copy.close
          end
          Burl::Serve::Client.fresh?(url, gate.code, note.stable_id, have, proved: identity).should be_true
          forwarder.fault = RpFault::DropSignature
          expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
            Burl::Serve::Client.fresh?(url, gate.code, note.stable_id, have, proved: identity)
          end
          # A sync waiting for its ack: the phone's /sync, whose payload is not
          # a notebook and is only kept here for its copy id.
          forwarder.fault = RpFault::None
          rp_destination do |first, _first_dir|
            waiting = Burl::Serve::Client.fork(url, gate.code, note.stable_id, first, proved: identity,
              route: Burl::Serve::Host::SYNC_ROUTE)
            forwarder.fault = RpFault::DropSignature
            expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
              Burl::Serve::Client.sync_ack(url, gate.code, note.stable_id, waiting.copy_id, proved: identity)
            end
          end
          forwarder.fault = RpFault::None
          rp_destination do |second, _second_dir|
            again = Burl::Serve::Client.fork(url, gate.code, note.stable_id, second, proved: identity,
              route: Burl::Serve::Host::SYNC_ROUTE)
            Burl::Serve::Client.sync_ack(url, gate.code, note.stable_id, again.copy_id, proved: identity).should be_true
          end
        end
      end
    end
  end

  it "reads an unsigned refusal of /fresh as not fresh, as today" do
    rp_with_home do |host, gate, _db, note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        forwarder.fault = RpFault::Refuse
        forwarder.refuse_status = 412
        Burl::Serve::Client.fresh?(url, gate.code, note.stable_id, "0" * 64, proved: identity).should be_false
      end
    end
  end

  it "reads an unsigned 404 for an ack as not acked, as today, and writes nothing" do
    rp_with_home do |host, gate, _db, note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        forwarder.fault = RpFault::Refuse
        forwarder.refuse_status = 404
        Burl::Serve::Client.sync_ack(url, gate.code, note.stable_id, "c" * 32, proved: identity).should be_false
      end
    end
  end
end

describe "/sync/tree from a home with a proved host key (plan 2622, HK3)" do
  it "takes a signed tree, refuses an unsigned one, and keeps today's digest sentence for a changed body" do
    rp_with_home do |host, gate, _db, _note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        empty = [] of String
        Burl::Serve::Client.sync_tree(url, gate.code, empty, empty, proved: identity).should_not be_nil
        forwarder.fault = RpFault::DropSignature
        expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
          Burl::Serve::Client.sync_tree(url, gate.code, empty, empty, proved: identity)
        end
        forwarder.fault = RpFault::DigestAndBody
        expect_raises(Burl::Serve::Client::ReplyNotProved) do
          Burl::Serve::Client.sync_tree(url, gate.code, empty, empty, proved: identity)
        end
        forwarder.fault = RpFault::Body
        expect_raises(Burl::Serve::Client::Corrupt, "did not match its digest; nothing was kept") do
          Burl::Serve::Client.sync_tree(url, gate.code, empty, empty, proved: identity)
        end
      end
    end
  end
end

# A copy of home with one more line, for an upload.
private def rp_sender(home : Burl::Database, &)
  with_scratch_path do |path|
    home.publish_snapshot_to(path)
    sender = Burl::Database.open(path)
    begin
      id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
      Burl::Notes.new(sender.db).append_body(id, "sent up")
      sender.save
      yield sender, path
    ensure
      sender.close
    end
  end
end

private def rp_home_body(home : Burl::Database) : String
  home.db.query_one("SELECT body FROM notes WHERE title = 'Home note'", as: String)
end

describe "an upload to a home with a proved host key (plan 2622, HK3)" do
  it "is taken as sent when home's reply is signed, its JSON covered by the digest home declares" do
    rp_with_home do |host, gate, db, _note|
      RpForwarder.new(host.base_url, host.host_key.pair).listen do |url|
        identity = rp_proved(url, gate)
        rp_sender(db) do |sender, _path|
          Burl::Serve::Client.send_up(url, gate.code, sender, db.merkle.roots.map(&.hash).uniq, proved: identity).not_nil!
          rp_home_body(db).should contain("sent up")
        end
      end
    end
  end

  it "is not taken as sent when the reply's signature is missing or its JSON was changed" do
    rp_with_home do |host, gate, db, _note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        {RpFault::DropSignature, RpFault::DigestAndBody}.each do |fault|
          forwarder.fault = fault
          rp_sender(db) do |sender, _path|
            expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
              Burl::Serve::Client.send_up(url, gate.code, sender, db.merkle.roots.map(&.hash).uniq, proved: identity)
            end
          end
        end
      end
    end
  end

  it "is not taken as received by /receive when the reply's signature is missing" do
    rp_with_home do |host, gate, db, _note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        rp_sender(db) do |_sender, path|
          Burl::Serve::Client.send(url, gate.code, path, proved: identity).should_not be_nil
          forwarder.fault = RpFault::DropSignature
          expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
            Burl::Serve::Client.send(url, gate.code, path, proved: identity)
          end
        end
      end
    end
  end

  it "sends bytes ahead only on a signed 204, and stops on an unsigned one" do
    rp_with_home do |host, gate, db, _note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        rp_sender(db) do |sender, _path|
          id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
          Burl::Attachments.new(sender.db).add(id, "pic.png", "picture bytes".to_slice, "image/png")
          sender.save
          forwarder.fault = RpFault::DropSignature
          expect_raises(Burl::Serve::Client::ReplyNotProved) do
            Burl::Serve::Client.send_up(url, gate.code, sender, db.merkle.roots.map(&.hash).uniq, proved: identity)
          end
        end
      end
    end
  end
end

describe "one reply of an upload changed on its way (plan 2622, HK3)" do
  it "stops at an unsigned 204 for bytes sent ahead, before the upload is sent again" do
    rp_with_home do |host, gate, db, _note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        rp_sender(db) do |sender, _path|
          id = sender.db.query_one("SELECT id FROM notes WHERE title = 'Home note'", as: Int64)
          Burl::Attachments.new(sender.db).add(id, "pic.png", "picture bytes".to_slice, "image/png")
          sender.save
          forwarder.fault = RpFault::DropSignature
          forwarder.only = Burl::Serve::Host::SYNC_UP_FILE_ROUTE
          expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
            Burl::Serve::Client.send_up(url, gate.code, sender, db.merkle.roots.map(&.hash).uniq, proved: identity)
          end
          rp_home_body(db).should_not contain("sent up")
        end
      end
    end
  end

  it "is not taken as sent when /sync/up's JSON differs from the digest home signed" do
    rp_with_home do |host, gate, db, _note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        forwarder.fault = RpFault::Body
        forwarder.only = Burl::Serve::Host::SYNC_UP_ROUTE
        rp_sender(db) do |sender, _path|
          expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
            Burl::Serve::Client.send_up(url, gate.code, sender, db.merkle.roots.map(&.hash).uniq, proved: identity)
          end
        end
      end
    end
  end

  it "is not taken as received when /receive's JSON differs from the digest home signed" do
    rp_with_home do |host, gate, db, _note|
      forwarder = RpForwarder.new(host.base_url, host.host_key.pair)
      forwarder.listen do |url|
        identity = rp_proved(url, gate)
        forwarder.fault = RpFault::Body
        forwarder.only = Burl::Serve::Host::RECEIVE_ROUTE
        rp_sender(db) do |_sender, path|
          expect_raises(Burl::Serve::Client::ReplyNotProved, rp_sentence(identity)) do
            Burl::Serve::Client.send(url, gate.code, path, proved: identity)
          end
        end
      end
    end
  end
end
