require "./spec_helper"
require "file_utils"
require "http/server"
require "../src/burl/serve"
require "../src/burl/phone_pair"

# Plan 2622, CH3: a computer is known by the new key it proves. The old key
# decides only where no new one is kept, and a computer that sends no old
# key is met by its new one. Helpers are prefixed `kbn_`.

private KBN_URL = "http://192.0.2.7:7373"
private KBN_AT  = 1_800_000_000_i64

private alias KbnKeys = Burl::Serve::KnownHostKeys
private alias KbnMeeting = Burl::Serve::KnownHostKeys::Meeting

private def kbn_signer(name : String = "nixos") : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  Burl::Identity::DeviceSigner.new(Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, ""), ->(data : Bytes) { key.sign(data) })
end

# What `/host` proved: `old` nil for a computer that sends no old key.
private def kbn_identity(pair : Burl::Serve::HostKeyPair, old : Burl::Serve::HostKey? = nil,
                         statement : Burl::Serve::HostStatement::Sent? = nil,
                         notebook : String? = nil) : Burl::Serve::Client::Identity
  Burl::Serve::Client::Identity.new(old.try(&.key), old.try(&.fingerprint) || pair.fingerprint, "nixos", notebook, pair.public_key, statement)
end

private def kbn_dir(&)
  dir = File.join(Dir.tempdir, "kbn-#{Random::Secure.hex(4)}")
  Dir.mkdir(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private class KbnFiles
  getter known : String
  getter keys : String

  def initialize(dir : String)
    @known = File.join(dir, "known_hosts")
    @keys = File.join(dir, "known_host_keys")
  end

  # A meeting as `Client.authenticate` makes it.
  def meet(identity : Burl::Serve::Client::Identity, roots = [] of Burl::Identity::Root, url : String = KBN_URL) : KbnMeeting
    seen = KbnKeys.recognized_at(url, identity, roots, known, keys)
    Burl::Serve::KnownHosts.check!(url, seen.fingerprint, known)
    KbnKeys.meet!(url, seen, roots, known, keys)
  end

  # Both files as they are, "" for one that is not there.
  def text : {String, String}
    {File.exists?(known) ? File.read(known) : "", File.exists?(keys) ? File.read(keys) : ""}
  end

  def kept : String?
    KbnKeys.entry_for("192.0.2.7", known, keys).try(&.fingerprint)
  end

  # Stops as a changed key, and neither file is written.
  def stops(identity : Burl::Serve::Client::Identity, roots = [] of Burl::Identity::Root) : Nil
    before = text
    expect_raises(Burl::Serve::KnownHosts::Mismatch) { meet(identity, roots) }
    text.should eq(before)
  end
end

private def kbn_files(&)
  kbn_dir { |dir| yield KbnFiles.new(dir) }
end

private def kbn_said(home : Burl::Identity::DeviceSigner, pair : Burl::Serve::HostKeyPair, at : Int64 = KBN_AT) : Burl::Serve::HostStatement::Sent
  Burl::Serve::HostStatement.make(home, pair, at)
end

describe "a computer at a pinned address, known by its new key (plan 2622, CH3)" do
  it "is pinned by its new key when it is met for the first time and sends no old one, and then matches" do
    kbn_files do |files|
      pair = Burl::Serve::HostKeyPair.generate
      files.meet(kbn_identity(pair)).should eq(KbnMeeting::Learned)
      files.text[0].should eq("192.0.2.7 #{pair.fingerprint}\n")
      files.kept.should eq(pair.fingerprint)
      before = files.text
      files.meet(kbn_identity(pair)).should eq(KbnMeeting::Matched)
      files.meet(kbn_identity(pair, Burl::Serve::HostKey.generate)).should eq(KbnMeeting::Matched)
      files.text.should eq(before)
      files.stops(kbn_identity(Burl::Serve::HostKeyPair.generate))
    end
  end

  it "matches by the pin alone when the pin is its new key and the key line is gone" do
    kbn_files do |files|
      pair = Burl::Serve::HostKeyPair.generate
      File.write(files.known, "192.0.2.7 #{pair.fingerprint}\n")
      files.meet(kbn_identity(pair, Burl::Serve::HostKey.generate)).should eq(KbnMeeting::Learned)
      files.text[0].should eq("192.0.2.7 #{pair.fingerprint}\n")
      files.kept.should eq(pair.fingerprint)
    end
  end

  it "matches with the kept new key and another old key, or none, and writes nothing" do
    kbn_files do |files|
      host = Burl::Serve::HostKey.generate
      files.meet(kbn_identity(host.pair, host))
      before = files.text
      files.meet(kbn_identity(host.pair, Burl::Serve::HostKey.generate)).should eq(KbnMeeting::Matched)
      files.meet(kbn_identity(host.pair)).should eq(KbnMeeting::Matched)
      files.text.should eq(before)
    end
  end

  it "stops with another new key, whatever old key comes with it" do
    kbn_files do |files|
      host = Burl::Serve::HostKey.generate
      files.meet(kbn_identity(host.pair, host))
      other = Burl::Serve::HostKeyPair.generate
      files.stops(kbn_identity(other, host))
      files.stops(kbn_identity(other))
      files.stops(kbn_identity(other, Burl::Serve::HostKey.generate))
    end
  end

  # The pin alone is an old key, which a first meeting may replace. The new
  # key kept beside it says that this is no first meeting.
  it "stops with another new key where a code is typed or a link is opened, and keeps the pin" do
    kbn_files do |files|
      host = Burl::Serve::HostKey.generate
      files.meet(kbn_identity(host.pair, host))
      files.kept.should eq(host.pair.fingerprint)
      before = files.text
      expect_raises(Burl::Serve::KnownHosts::Mismatch) do
        Burl::Serve::Client.pin_met!(KBN_URL, Burl::Serve::HostKeyPair.generate.fingerprint, known: files.known, keys: files.keys)
      end
      files.text.should eq(before)
    end
  end

  it "moves to another new key on its root's statement, with no old key, and keeps the pin" do
    kbn_files do |files|
      home = kbn_signer
      host = Burl::Serve::HostKey.generate
      files.meet(kbn_identity(host.pair, host, kbn_said(home, host.pair)), [home.root])
      later = Burl::Serve::HostKeyPair.generate
      files.meet(kbn_identity(later, statement: kbn_said(home, later, KBN_AT + 1)), [home.root]).should eq(KbnMeeting::Moved)
      files.text[0].should eq("192.0.2.7 #{host.fingerprint}\n")
      files.kept.should eq(later.fingerprint)
      # The key it had before, with the older statement for it, sent again.
      files.stops(kbn_identity(host.pair, statement: kbn_said(home, host.pair)), [home.root])
    end
  end

  it "does not move on another root's statement, or on none its line was kept under" do
    kbn_files do |files|
      home = kbn_signer
      host = Burl::Serve::HostKey.generate
      files.meet(kbn_identity(host.pair, host))
      later = Burl::Serve::HostKeyPair.generate
      # The line was kept by a code, with no root in it.
      files.stops(kbn_identity(later, statement: kbn_said(home, later, KBN_AT + 1)), [home.root])
    end
    kbn_files do |files|
      home, other = kbn_signer, kbn_signer("laptop")
      host = Burl::Serve::HostKey.generate
      files.meet(kbn_identity(host.pair, host, kbn_said(home, host.pair)), [home.root])
      later = Burl::Serve::HostKeyPair.generate
      files.stops(kbn_identity(later, statement: kbn_said(other, later, KBN_AT + 1)), [home.root, other.root])
    end
  end

  # A statement by a linked computer says whose key it is, and not that it is
  # the computer pinned here.
  it "stops where only an old key is pinned and it sends none, also with a trusted root's statement" do
    kbn_files do |files|
      home = kbn_signer
      host = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.pin!("192.0.2.7", host.fingerprint, files.known)
      files.stops(kbn_identity(host.pair))
      files.stops(kbn_identity(host.pair), [home.root])
      files.stops(kbn_identity(host.pair, statement: kbn_said(home, host.pair)), [home.root])
    end
  end

  it "stops with another old key where no new key is kept, also with such a statement" do
    kbn_files do |files|
      home = kbn_signer
      Burl::Serve::KnownHosts.pin!("192.0.2.7", Burl::Serve::HostKey.generate.fingerprint, files.known)
      host = Burl::Serve::HostKey.generate
      files.stops(kbn_identity(host.pair, host, kbn_said(home, host.pair)), [home.root])
    end
  end
end

private def kbn_record(home : Burl::Identity::DeviceSigner, host : Burl::Serve::HostKey, kept : Bool) : Burl::PhoneEngine::Paired
  held = Burl::PhoneEngine::PairedHost.new(host.fingerprint, KBN_URL, kept ? host.pair.fingerprint : nil,
    kept ? home.root.fingerprint : nil, kept ? KBN_AT : nil)
  Burl::PhoneEngine::Paired.new(home.root.fingerprint, "nixos", home.root.public_key, host.fingerprint, KBN_URL,
    Time.utc(2026, 12, 22), "a1" * 16, [held])
end

# Meets `identity` as a paired phone's sync does, over the record in `store`.
private def kbn_phone_meet(store : String, paired : Burl::PhoneEngine::Paired, identity : Burl::Serve::Client::Identity) : KbnMeeting?
  pins = Burl::PhoneEngine::RecordPins.new(store, paired.key)
  seen = pins.recognized(KBN_URL, identity)
  return nil unless seen.fingerprint == paired.host_fingerprint
  pins.meet!(KBN_URL, seen)
end

describe "a phone's pairing record, at a computer known by its new key (plan 2622, CH3)" do
  it "matches with the kept new key and another old key, or none, and stays as it is" do
    kbn_dir do |store|
      home, host = kbn_signer, Burl::Serve::HostKey.generate
      paired = kbn_record(home, host, kept: true)
      Burl::PhoneEngine.keep_record!(store, paired)
      kbn_phone_meet(store, paired, kbn_identity(host.pair)).should eq(KbnMeeting::Matched)
      kbn_phone_meet(store, paired, kbn_identity(host.pair, Burl::Serve::HostKey.generate)).should eq(KbnMeeting::Matched)
      Burl::PhoneEngine.pairing(store, paired.key).not_nil!.to_json.should eq(paired.to_json)
      paired.hosts.first.keeps?(kbn_identity(host.pair)).should be_true
    end
  end

  it "learns the new key of a computer that sends no old one only on a statement by home's root" do
    kbn_dir do |store|
      home, host = kbn_signer, Burl::Serve::HostKey.generate
      paired = kbn_record(home, host, kept: false)
      Burl::PhoneEngine.keep_record!(store, paired)
      kbn_phone_meet(store, paired, kbn_identity(host.pair)).should be_nil
      kbn_phone_meet(store, paired, kbn_identity(host.pair, statement: kbn_said(kbn_signer, host.pair))).should be_nil
      Burl::PhoneEngine.pairing(store, paired.key).not_nil!.to_json.should eq(paired.to_json)
      kbn_phone_meet(store, paired, kbn_identity(host.pair, statement: kbn_said(home, host.pair))).should eq(KbnMeeting::Learned)
      now = Burl::PhoneEngine.pairing(store, paired.key).not_nil!
      now.hosts.first.new_fingerprint.should eq(host.pair.fingerprint)
      now.hosts.first.host_fingerprint.should eq(host.fingerprint)
      {now.home_name, now.address, now.since, now.notebook}.should eq({paired.home_name, paired.address, paired.since, paired.notebook})
    end
  end

  # A computer that still sends its old key is known by it, whatever new key
  # it offers, so the statement alone decides about that one.
  it "takes another new key beside the old one only on a statement later than the one it holds" do
    kbn_dir do |store|
      home, host = kbn_signer, Burl::Serve::HostKey.generate
      paired = kbn_record(home, host, kept: true)
      Burl::PhoneEngine.keep_record!(store, paired)
      other = Burl::Serve::HostKeyPair.generate
      [nil, kbn_said(home, other, KBN_AT - 1), kbn_said(home, other, KBN_AT)].each do |said|
        expect_raises(Burl::Serve::KnownHosts::Mismatch) { kbn_phone_meet(store, paired, kbn_identity(other, host, said)) }
        Burl::PhoneEngine.pairing(store, paired.key).not_nil!.to_json.should eq(paired.to_json)
      end
      kbn_phone_meet(store, paired, kbn_identity(other, host, kbn_said(home, other, KBN_AT + 1))).should eq(KbnMeeting::Moved)
      now = Burl::PhoneEngine.pairing(store, paired.key).not_nil!.hosts.first
      {now.new_fingerprint, now.made_at}.should eq({other.fingerprint, KBN_AT + 1})
    end
  end

  it "does not take a computer that sends another old key, also with a statement by home's root" do
    kbn_dir do |store|
      home, host = kbn_signer, Burl::Serve::HostKey.generate
      paired = kbn_record(home, host, kept: false)
      Burl::PhoneEngine.keep_record!(store, paired)
      other = Burl::Serve::HostKey.generate
      kbn_phone_meet(store, paired, kbn_identity(other.pair, other, kbn_said(home, other.pair))).should be_nil
      Burl::PhoneEngine.pairing(store, paired.key).not_nil!.to_json.should eq(paired.to_json)
    end
  end

  it "is recognized only by a statement later than the one its new key was kept on" do
    home, host = kbn_signer, Burl::Serve::HostKey.generate
    held = kbn_record(home, host, kept: true).hosts.first.held
    earlier = Burl::Serve::HostKeyPair.generate
    {KBN_AT - 1 => earlier.fingerprint, KBN_AT => earlier.fingerprint, KBN_AT + 1 => host.fingerprint}.each do |at, named|
      offered = kbn_identity(earlier, statement: kbn_said(home, earlier, at))
      KbnKeys.recognized(offered, host.fingerprint, held, [home.root]).fingerprint.should eq(named)
    end
  end

  # Each computer under home's root carries a statement by it, so at another
  # address the statement does not say which of them answered.
  it "does not take another computer under home's root for this one" do
    home, host = kbn_signer, Burl::Serve::HostKey.generate
    laptop = Burl::Serve::HostKeyPair.generate
    said = kbn_said(home, laptop, KBN_AT + 1)
    kbn_record(home, host, kept: true).hosts.first.keeps?(kbn_identity(laptop, statement: said)).should be_false
    kbn_record(home, host, kept: false).hosts.first.keeps?(kbn_identity(laptop, statement: said)).should be_false
  end
end

# Answers GET /host with `body`, signed by `signs` when given. No old key's
# proof is ever sent.
private def kbn_serve(body : String, signs : Burl::Serve::HostKeyPair?, &)
  server = StandIn.on_channel(signs || Burl::Serve::HostKeyPair.generate) do |context|
    if signs && (nonce = context.request.headers[Burl::Serve::Host::NONCE_HEADER]?)
      context.response.headers[Burl::Serve::Host::HOST_SIGNATURE_HEADER] = signs.sign_reply("GET", context.request.resource, 200, nonce)
    end
    context.response.print(body)
  end
  address = server.bind_tcp("127.0.0.1", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.1:#{address.port}"
  ensure
    server.close
  end
end

describe "GET /host from a computer that sends no old key (plan 2622, CH3)" do
  it "is taken when the new key signed the reply" do
    pair = Burl::Serve::HostKeyPair.generate
    kbn_serve({host_public_key: Base64.strict_encode(pair.public_key), name: "nixos"}.to_json, pair) do |url|
      identity = Burl::Serve::Client.identify(url, "123456")
      identity.key.should be_nil
      identity.fingerprint.should eq(pair.fingerprint)
      identity.new_fingerprint.should eq(pair.fingerprint)
    end
  end

  # The pin still holds the old key, and the kept new key is why the computer
  # is known. A person who read a fingerprint named what they saw, so it is
  # compared with what the computer sent, not with the pin.
  it "is not the computer a person named by its old key, and is the one they name by its new key" do
    kbn_files do |files|
      host = Burl::Serve::HostKey.generate
      body = {host_public_key: Base64.strict_encode(host.pair.public_key), name: "nixos"}.to_json
      kbn_serve(body, host.pair) do |url|
        files.meet(kbn_identity(host.pair, host), url: url)
        before = files.text
        meet = ->(named : String?) { Burl::Serve::Client.authenticate(url, "123456", named, files.known, keys: files.keys)[1] }
        meet.call(nil).matched?.should be_true
        meet.call(host.pair.fingerprint).matched?.should be_true
        expect_raises(Burl::Serve::Client::OtherHost, /you named #{Regex.escape(host.fingerprint)}/) { meet.call(host.fingerprint) }
        files.text.should eq(before)
      end
    end
  end

  # What says which key answered is the channel, not the body.
  it "is taken by the key of the channel when the body names none" do
    pair = Burl::Serve::HostKeyPair.generate
    kbn_serve({name: "nixos"}.to_json, pair) do |url|
      Burl::Serve::Client.identify(url, "123456").fingerprint.should eq(pair.fingerprint)
    end
  end

  it "stops when nothing signed the reply, or the body names another key than the channel's" do
    pair = Burl::Serve::HostKeyPair.generate
    body = {host_public_key: Base64.strict_encode(pair.public_key), name: "nixos"}.to_json
    [nil, Burl::Serve::HostKeyPair.generate].each do |signs|
      kbn_serve(body, signs) do |url|
        expect_raises(Burl::Serve::Client::ReplyNotProved) { Burl::Serve::Client.identify(url, "123456") }
      end
    end
  end

  it "stops with an old key that is not one, and with an old key nobody proved" do
    pair = Burl::Serve::HostKeyPair.generate
    half = Base64.strict_encode(pair.public_key)
    [{key: "zz", host_public_key: half}.to_json,
     {key: 7, host_public_key: half}.to_json,
     {key: Burl::Serve::HostKey.generate.hex, host_public_key: half}.to_json].each do |body|
      kbn_serve(body, pair) do |url|
        expect_raises(Burl::Serve::Client::Unverified) { Burl::Serve::Client.identify(url, "123456") }
      end
    end
  end
end
