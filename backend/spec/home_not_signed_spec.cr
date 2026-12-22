require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/phone_pair"

# Plan 2622, CH6: a device that types no code, and a pairing, need home's
# owner to have signed home's key. Every stop comes before anything is sent
# or kept. A code still works at a home that has not signed.

private HNS_SYNC = "nixos has not signed its key. Sign its key on nixos, then sync again. Nothing was sent or fetched."
private HNS_PAIR = "nixos has not signed its key. Sign its key on nixos, then pair again."

private def hns_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def hns_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    end
  end
end

private def hns_home(home : Burl::Identity::DeviceSigner, &)
  with_test_db do |db|
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(db, gate, log: nil, host_key: Burl::Serve::HostKey.generate,
      home_root: -> { home.root.as(Burl::Identity::Root?) }, pairing: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host, gate
    ensure
      host.close
    end
  end
end

# What /host proved for `key`, with home's statement when `by` signed one.
private def hns_identity(key : Burl::Serve::HostKey, by : Burl::Identity::DeviceSigner? = nil) : Burl::Serve::Client::Identity
  statement = by.try { |signer| Burl::Serve::HostStatement.make(signer, key.pair, 1_800_000_000_i64) }
  Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos", nil, key.pair.public_key, statement)
end

private HNS_URL = "http://192.0.2.7:7373"

# A computer paired with `home`, which pinned `key` at HNS_URL, meeting what
# `identity` proved, under the roots in `trusted`.
private def hns_meet(identity : Burl::Serve::Client::Identity, trusted : Array(Burl::Identity::Root)) : Burl::Serve::Client::Identity
  signed = Burl::Serve::Client::Signed.new(hns_signer("laptop"), identity.fingerprint)
  Burl::Serve::Client.meet_new_key!(HNS_URL, identity, signed, trusted, Burl::Serve::KnownHosts.path, Burl::Serve::KnownHostKeys.path)
end

describe "a paired computer at a home whose key is not signed (plan 2622, CH6)" do
  it "stops and keeps nothing, with or without a root to trust it under" do
    hns_env do |_app|
      home = hns_signer("nixos")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HNS_URL, key.fingerprint)
      [[home.root], [] of Burl::Identity::Root].each do |trusted|
        expect_raises(Burl::Serve::Client::HomeNotSigned, HNS_SYNC) { hns_meet(hns_identity(key), trusted) }
      end
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7").should be_nil
    end
  end

  it "stops when another root signed the key" do
    hns_env do |_app|
      home = hns_signer("nixos")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HNS_URL, key.fingerprint)
      expect_raises(Burl::Serve::Client::HomeNotSigned, HNS_SYNC) { hns_meet(hns_identity(key, by: hns_signer("other")), [home.root]) }
    end
  end

  it "stops at a key only a code kept, and goes on once home signs it, under home's root" do
    hns_env do |_app|
      home = hns_signer("nixos")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HNS_URL, key.fingerprint)
      Burl::Serve::KnownHostKeys.meet!(HNS_URL, hns_identity(key), nil)
      expect_raises(Burl::Serve::Client::HomeNotSigned, HNS_SYNC) { hns_meet(hns_identity(key), [home.root]) }
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7").not_nil!.root.should be_nil
      hns_meet(hns_identity(key, by: home), [home.root])
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7").not_nil!.root.should eq(home.root.fingerprint)
    end
  end

  # 1.84's `burl-backend serve` sends no statement, also when its key is signed.
  it "goes on at a home that sends no statement now, when its key was kept on one" do
    hns_env do |_app|
      home = hns_signer("nixos")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HNS_URL, key.fingerprint)
      hns_meet(hns_identity(key, by: home), [home.root]).meeting.should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      hns_meet(hns_identity(key), [home.root]).meeting.should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
    end
  end

  # One computer may serve notebooks of two owners.
  it "stops at a key kept under an owner it does not trust here, and goes on once one it trusts signed it" do
    hns_env do |_app|
      home, here = hns_signer("nixos"), hns_signer("laptop")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HNS_URL, key.fingerprint)
      hns_meet(hns_identity(key, by: home), [home.root])
      [[here.root], [] of Burl::Identity::Root].each do |trusted|
        expect_raises(Burl::Serve::Client::HomeNotSigned, HNS_SYNC) { hns_meet(hns_identity(key), trusted) }
      end
      hns_meet(hns_identity(key, by: here), [here.root]).meeting.should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7").not_nil!.root.should eq(home.root.fingerprint)
    end
  end

  it "goes on only where the key offered is the one kept, and stops at every other answer" do
    goes_on = Burl::Serve::KnownHostKeys::Meeting.values.select(&.new_key?)
    goes_on.map(&.to_s).should eq(%w(Learned Matched Moved))
  end

  it "stops where no pin is kept for the address" do
    hns_env do |_app|
      home = hns_signer("nixos")
      key = Burl::Serve::HostKey.generate
      expect_raises(Burl::Serve::Client::HomeNotSigned, HNS_SYNC) { hns_meet(hns_identity(key, by: home), [home.root]) }
    end
  end

  it "stops a phone whose pairing record is gone" do
    hns_env do |app|
      home = hns_signer("nixos")
      key = Burl::Serve::HostKey.generate
      signed = Burl::Serve::Client::Signed.new(hns_signer("Galaxy S24"), key.fingerprint, "nixos",
        pairing: Burl::PhoneEngine::RecordPins.new(app, Burl::PhoneEngine::Key.new(home.root.fingerprint, "a1" * 16)))
      expect_raises(Burl::Serve::Client::HomeNotSigned, HNS_SYNC) do
        Burl::Serve::Client.meet_new_key!(HNS_URL, hns_identity(key, by: home), signed, [] of Burl::Identity::Root,
          Burl::Serve::KnownHosts.path, Burl::Serve::KnownHostKeys.path)
      end
    end
  end

  # No release wrote such a record: each one kept the owner with the key.
  it "stops a phone whose record keeps the key with no owner, until home's owner signed it" do
    hns_env do |app|
      home = hns_signer("nixos")
      key = Burl::Serve::HostKey.generate
      held = Burl::PhoneEngine::PairedHost.new(key.fingerprint, HNS_URL, key.pair.fingerprint)
      paired = Burl::PhoneEngine::Paired.new(home.root.fingerprint, "nixos", home.root.public_key, key.fingerprint, HNS_URL,
        Time.utc(2026, 12, 22), "a1" * 16, [held])
      Burl::PhoneEngine.keep_record!(app, paired)
      pins = Burl::PhoneEngine::RecordPins.new(app, paired.key)
      pins.meet!(HNS_URL, hns_identity(key)).should eq(Burl::Serve::KnownHostKeys::Meeting::OldKeyOnly)
      Burl::PhoneEngine.pairing(app, paired.key).not_nil!.hosts.first.root.should be_nil
      pins.meet!(HNS_URL, hns_identity(key, by: home)).should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
      Burl::PhoneEngine.pairing(app, paired.key).not_nil!.hosts.first.root.should eq(home.root.fingerprint)
      pins.meet!(HNS_URL, hns_identity(key)).should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
    end
  end

  it "is not stopped when it types a code" do
    hns_env do |_app|
      hns_home(hns_signer("nixos")) do |host, gate|
        identity, _ = Burl::Serve::Client.authenticate(host.base_url, gate.code)
        identity.meeting.should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      end
    end
  end
end

describe "pairing with a home whose key is not signed (plan 2622, CH6)" do
  it "stops the phone's Pair before the word is asked for, and pins nothing" do
    hns_env do |_app|
      hns_home(hns_signer("nixos")) do |host, gate|
        expect_raises(Burl::Serve::Client::HomeNotSigned, HNS_PAIR) { Burl::PhoneEngine.pair_meet(host.base_url, gate.code) }
        host.pair_requests.should be_empty
        Burl::Serve::KnownHosts.fingerprint_for("127.0.0.1").should be_nil
      end
    end
  end

  it "lets the phone's add go on unpaired, and says why" do
    hns_env do |app|
      hns_home(hns_signer("nixos")) do |host, gate|
        connected = Burl::PhoneEngine.connect(host.base_url, gate.code, app, hns_signer("Galaxy S24"), app)
        connected.checking.should be_nil
        connected.stop.should be_nil
        connected.problem.should eq(HNS_PAIR)
        host.pair_requests.should be_empty
      end
    end
  end

  it "asks for the word once home has signed" do
    hns_env do |app|
      home = hns_signer("nixos")
      hns_home(home) do |host, gate|
        spec_sign_key!(host, home)
        Burl::PhoneEngine.pair_meet(host.base_url, gate.code).home.checks?.should be_true
        connected = Burl::PhoneEngine.connect(host.base_url, gate.code, app, hns_signer("Galaxy S24"), app)
        connected.problem.should be_nil
        connected.checking.should_not be_nil
      end
    end
  end
end

describe "a statement that is not whole (plan 2622, CH6)" do
  it "reads as none" do
    [%(null), %("x"), %([]), %({}), %({"made_at":1}), %({"made_at":1,"signature":"*"})].each do |text|
      Burl::Serve::HostStatement.from_json(JSON.parse(text)).should be_nil
    end
  end
end
