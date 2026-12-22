require "./spec_helper"
require "../src/burl/phone_pair"

# Plan 2622, HK7 S2: an add with a kept pairing (o4), and a change of
# address, meet home's new key by the pairing's record, as a sync does. A
# record with no new key learns one only on a statement by home's root; one
# with a new key takes only that key, or one the root has signed for since.

private def kpk_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

private def kpk_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

private def kpk_host(db : Burl::Database, gate : Burl::Serve::Gate, home : Burl::Identity::DeviceSigner,
                     key : Burl::Serve::HostKey, port : Int32 = 0, signed : Bool = true, &)
  with_scratch_path(".spool") do |spool|
    Dir.mkdir_p(spool)
    host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
      home_root: -> { home.root.as(Burl::Identity::Root?) }, host_key: key)
    spec_sign_key!(host, home) if signed
    host.bind("127.0.0.1", port)
    spawn { host.listen }
    Fiber.yield
    begin
      yield host
    ensure
      host.close
    end
  end
end

private record KpkRig, app : String, dir : String, phone : Burl::Identity::DeviceSigner,
  home : Burl::Identity::DeviceSigner, db : Burl::Database, gate : Burl::Serve::Gate,
  key : Burl::Serve::HostKey, active : Burl::Note, port : Int32 do
  def url : String
    "http://127.0.0.1:#{port}"
  end

  def record : Burl::PhoneEngine::Paired
    Burl::PhoneEngine.paired(dir, app).not_nil!
  end

  def new_key : String?
    record.hosts.first.new_fingerprint
  end

  # The same old key, with another new one.
  def other_new_key : Burl::Serve::HostKey
    Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
  end

  def held(host_key : Burl::Serve::HostKey, by : Burl::Identity::DeviceSigner = home,
           made_at : Int64 = Time.utc.to_unix + 10) : Burl::Serve::HostStatement::Held
    Burl::Serve::HostStatement::Held.new(home.root.fingerprint, Burl::Serve::HostStatement.make(by, host_key.pair, made_at))
  end

  # The record as a phone keeps it that has met no new key there.
  def forget_new_key! : Nil
    first = record.hosts.first
    Burl::PhoneEngine.keep_record!(app, record.with_hosts([Burl::PhoneEngine::PairedHost.new(first.host_fingerprint, first.address)]))
  end

  # The record as 1.83.0 wrote it, before a home had a new key: named by the
  # old one, with no list of computers (pairing_files_from_1_84_spec.cr).
  def record_from_before! : Nil
    now = record
    Burl::PhoneEngine.keep_record!(app, Burl::PhoneEngine::Paired.new(now.home_fingerprint, now.home_name, now.home_public_key,
      key.fingerprint, now.address, now.since, now.notebook))
  end

  def move!(to : String) : Burl::PhoneEngine::AddressMove
    Burl::PhoneEngine.move_address(dir, app, to, phone)
  end

  # The phone's own pins gone, so what an add keeps there is its own.
  def forget_pins! : Nil
    File.delete?(Burl::Serve::KnownHosts.path)
    File.delete?(Burl::Serve::KnownHostKeys.path)
  end

  def kept_line : Burl::Serve::KnownHostKeys::Entry?
    Burl::Serve::KnownHostKeys.entry_for("127.0.0.1")
  end

  def kept_at(at : String = url) : Burl::PhoneEngine::Paired?
    Burl::PhoneEngine.kept_at(at, app, phone)
  end

  # The add with a kept pairing: the offer, then the pull, as
  # Engine.offerKept and Engine.pullKept make them.
  def add!(kept : Burl::PhoneEngine::Paired) : String
    credential = Burl::PhoneEngine.kept_credential(app, kept, phone, url)
    Burl::PhoneEngine.offer(url, credential).titles.map(&.id).should contain(active.stable_id)
    path = File.join(app, "again.burl")
    Burl::PhoneEngine.pull_first(url, Burl::PhoneEngine.kept_credential(app, kept, phone, url), active.stable_id, path)
    path
  end
end

# A phone paired with a home that has since stopped serving; the block
# starts it again as each example needs it.
private def kpk_paired(&)
  kpk_env do |app|
    home, phone = kpk_signer("nixos"), kpk_signer("Galaxy S24")
    key = Burl::Serve::HostKey.generate
    with_test_db do |db|
      active = Burl::Notes.new(db.db).create(nil, "Active", body: "The subtree the phone holds.")
      db.save
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, home.root) }
      gate = Burl::Serve::Gate.new
      dir = File.join(app, "notebooks", "nb1")
      Dir.mkdir_p(dir)
      port = 0
      kpk_host(db, gate, home, key) do |host|
        port = host.address.not_nil!.port
        asking = spec_phone_send(Burl::PhoneEngine.connect(host.base_url, gate.code, app, phone), phone).not_nil!
        host.accept_pair!(asking.ticket.id, home)
        Burl::PhoneEngine.pair_poll(app, dir, asking, phone).should eq("accepted")
      end
      yield KpkRig.new(app, dir, phone, home, db, gate, key, active, port)
    end
  end
end

describe "an add with a kept pairing and home's new key (plan 2622, HK7 S2)" do
  it "adds at the home it paired, whose new key the record keeps" do
    kpk_paired do |rig|
      rig.new_key.should eq(rig.key.pair.fingerprint)
      kpk_host(rig.db, rig.gate, rig.home, rig.key, rig.port) do
        File.exists?(rig.add!(rig.kept_at.not_nil!)).should be_true
      end
    end
  end

  it "stops at a home whose key is not signed, and keeps no new key anywhere" do
    kpk_paired do |rig|
      rig.forget_new_key!
      rig.forget_pins!
      kpk_host(rig.db, rig.gate, rig.home, rig.key, rig.port, signed: false) do
        kept = rig.kept_at.not_nil!
        expect_raises(Burl::Serve::Client::HomeNotSigned) { rig.add!(kept) }
      end
      File.exists?(File.join(rig.app, "again.burl")).should be_false
      rig.new_key.should be_nil
      rig.kept_line.should be_nil
    end
  end

  it "stops at a home whose statement does not verify, and keeps no new key anywhere" do
    kpk_paired do |rig|
      rig.forget_new_key!
      rig.forget_pins!
      kpk_host(rig.db, rig.gate, rig.home, rig.key, rig.port) do |host|
        host.host_statement = rig.held(rig.key, by: kpk_signer("other"))
        kept = rig.kept_at.not_nil!
        expect_raises(Burl::Serve::Client::HomeNotSigned) { rig.add!(kept) }
      end
      rig.new_key.should be_nil
      rig.kept_line.should be_nil
    end
  end

  it "keeps the new key in the record, under home's root, once home's root signed for it" do
    kpk_paired do |rig|
      rig.forget_new_key!
      kpk_host(rig.db, rig.gate, rig.home, rig.key, rig.port) do |host|
        host.host_statement = rig.held(rig.key)
        rig.add!(rig.kept_at.not_nil!)
      end
      rig.new_key.should eq(rig.key.pair.fingerprint)
      rig.record.hosts.first.root.should eq(rig.home.root.fingerprint)
    end
  end

  it "finds no kept pairing where the new key is another one than the record keeps, and changes nothing" do
    kpk_paired do |rig|
      before = rig.record.to_json
      kpk_host(rig.db, rig.gate, rig.home, rig.other_new_key, rig.port, signed: false) { rig.kept_at.should be_nil }
      rig.record.to_json.should eq(before)
    end
  end

  it "finds it, and keeps the later key, where home's root signed for that one since" do
    kpk_paired do |rig|
      moved = rig.other_new_key
      kpk_host(rig.db, rig.gate, rig.home, moved, rig.port) do |host|
        host.host_statement = rig.held(moved)
        rig.add!(rig.kept_at.not_nil!)
      end
      rig.new_key.should eq(moved.pair.fingerprint)
    end
  end

  it "stops an add made with a pairing found before the new key changed" do
    kpk_paired do |rig|
      kept = rig.record
      kpk_host(rig.db, rig.gate, rig.home, rig.other_new_key, rig.port, signed: false) do
        expect_raises(Burl::Serve::Client::OtherHost, "is not nixos. Nothing was fetched.") { rig.add!(kept) }
      end
      File.exists?(File.join(rig.app, "again.burl")).should be_false
    end
  end

  # As 1.84.0 named it: by the old key, with the new one beside it. What
  # answers has another key and says nothing about it.
  it "stops as at another computer where a record named by the old key holds another new one" do
    kpk_paired do |rig|
      host = rig.record.hosts.first
      Burl::PhoneEngine.keep_record!(rig.app, rig.record.with_hosts([Burl::PhoneEngine::PairedHost.new(rig.key.fingerprint,
        host.address, host.new_fingerprint, host.root, host.made_at)]))
      kept = rig.record
      kpk_host(rig.db, rig.gate, rig.home, rig.other_new_key, rig.port, signed: false) do
        expect_raises(Burl::Serve::Client::OtherHost, "is not nixos. Nothing was fetched.") { rig.add!(kept) }
      end
      rig.record.to_json.should eq(kept.to_json)
    end
  end

  it "stops an add at a later key another owner signed for, and keeps the one it holds" do
    kpk_paired do |rig|
      kept, moved = rig.record, rig.other_new_key
      kpk_host(rig.db, rig.gate, rig.home, moved, rig.port) do |host|
        host.host_statement = rig.held(moved, by: kpk_signer("nixos"))
        rig.kept_at.should be_nil
        expect_raises(Burl::Serve::Client::OtherHost, "is not nixos. Nothing was fetched.") { rig.add!(kept) }
      end
      rig.record.to_json.should eq(kept.to_json)
    end
  end

  # Home moved, and another notebook's record has the address it is at now.
  it "stops an add by the new key a record keeps under home's old address" do
    kpk_paired do |rig|
      kept, host = rig.record, rig.record.hosts.first
      Burl::PhoneEngine.keep_record!(rig.app, Burl::PhoneEngine::Paired.new(kept.home_fingerprint, kept.home_name, kept.home_public_key,
        host.host_fingerprint, rig.url, kept.since, Random::Secure.hex(16), kept.hosts))
      Burl::PhoneEngine.keep_record!(rig.app, kept.with_hosts([Burl::PhoneEngine::PairedHost.new(host.host_fingerprint,
        "http://192.0.2.9:7373", host.new_fingerprint, host.root, host.made_at)]))
      rig.forget_pins!
      kept = rig.record
      kpk_host(rig.db, rig.gate, rig.home, rig.other_new_key, rig.port, signed: false) do
        rig.kept_at.should be_nil
        expect_raises(Burl::Serve::Client::OtherHost, "is not nixos. Nothing was fetched.") { rig.add!(kept) }
      end
      rig.record.to_json.should eq(kept.to_json)
    end
  end
end

describe "a change of address and home's new key (plan 2622, HK7 S2)" do
  it "takes the new address, and keeps the new key it holds, where the same key answers" do
    kpk_paired do |rig|
      kpk_host(rig.db, rig.gate, rig.home, rig.key) do |host|
        Burl::PhoneEngine.move_address(rig.dir, rig.app, host.base_url, rig.phone).should eq(Burl::PhoneEngine::AddressMove::Same)
        rig.record.address.should eq(host.base_url)
        rig.new_key.should eq(rig.key.pair.fingerprint)
      end
    end
  end

  it "saves nothing, and says why, where home's key is not signed; and takes the address once it is" do
    kpk_paired do |rig|
      rig.forget_new_key!
      before = rig.record.to_json
      kpk_host(rig.db, rig.gate, rig.home, rig.key, signed: false) do |host|
        expect_raises(Burl::Serve::Client::HomeNotSigned,
          "nixos has not signed its key. Sign its key on nixos, then change the address again.") do
          Burl::PhoneEngine.move_address(rig.dir, rig.app, host.base_url, rig.phone)
        end
        rig.record.to_json.should eq(before)
        host.host_statement = rig.held(rig.key)
        Burl::PhoneEngine.move_address(rig.dir, rig.app, host.base_url, rig.phone).should eq(Burl::PhoneEngine::AddressMove::Same)
        rig.record.address.should eq(host.base_url)
        rig.new_key.should eq(rig.key.pair.fingerprint)
      end
    end
  end

  it "is another home, and saves nothing, where another new key answers" do
    kpk_paired do |rig|
      before = rig.record.to_json
      kpk_host(rig.db, rig.gate, rig.home, rig.other_new_key, signed: false) do |host|
        Burl::PhoneEngine.move_address(rig.dir, rig.app, host.base_url, rig.phone).should eq(Burl::PhoneEngine::AddressMove::Other)
      end
      rig.record.to_json.should eq(before)
    end
  end

  # Every computer under home's root has such a statement, so it does not say
  # that this one is home.
  it "saves nothing, and says to pair again, where home's root signed for the key that answers since" do
    kpk_paired do |rig|
      before, moved = rig.record.to_json, rig.other_new_key
      kpk_host(rig.db, rig.gate, rig.home, moved) do |host|
        host.host_statement = rig.held(moved)
        expect_raises(Burl::Serve::KnownHosts::Mismatch, "nixos's key changed. Nothing was sent or fetched. " \
                                                         "If this is not the computer you meant, stop; if it is, pair again.") { rig.move!(host.base_url) }
      end
      rig.record.to_json.should eq(before)
    end
  end

  # That computer is known, so nobody is told that home's key changed.
  it "is another home, and saves nothing, where the record's second computer answers" do
    kpk_paired do |rig|
      second = rig.other_new_key
      Burl::PhoneEngine.keep_record!(rig.app, rig.record.with_hosts(rig.record.hosts + [Burl::PhoneEngine::PairedHost.new(
        second.pair.fingerprint, "http://192.0.2.9:7373", second.pair.fingerprint, rig.home.root.fingerprint, 1_700_000_000_i64)]))
      before = rig.record.to_json
      kpk_host(rig.db, rig.gate, rig.home, second) do |host|
        host.host_statement = rig.held(second)
        rig.move!(host.base_url).should eq(Burl::PhoneEngine::AddressMove::Other)
      end
      rig.record.to_json.should eq(before)
    end
  end
end

# A phone paired with a home that had not signed its key, updated with it:
# the record names home by the old key, which no updated computer sends.
describe "a change of address before the first sync after an update (plan 2622, CH7)" do
  it "takes the new address and home's new key on a statement by home's root, and the next change by that key alone" do
    kpk_paired do |rig|
      rig.record_from_before!
      kpk_host(rig.db, rig.gate, rig.home, rig.key) do |host|
        host.host_statement = rig.held(rig.key)
        rig.move!(host.base_url).should eq(Burl::PhoneEngine::AddressMove::Same)
        kept = rig.record.hosts.first
        {kept.host_fingerprint, kept.address, kept.new_fingerprint, kept.root, kept.made_at}
          .should eq({rig.key.fingerprint, host.base_url, rig.key.pair.fingerprint, rig.home.root.fingerprint, host.host_statement.not_nil!.sent.made_at})
      end
      moved = rig.other_new_key
      kpk_host(rig.db, rig.gate, rig.home, moved) do |host|
        host.host_statement = rig.held(moved, made_at: Time.utc.to_unix + 20)
        expect_raises(Burl::Serve::KnownHosts::Mismatch, "pair again") { rig.move!(host.base_url) }
      end
    end
  end

  it "saves nothing on another owner's statement" do
    kpk_paired do |rig|
      rig.record_from_before!
      before = rig.record.to_json
      kpk_host(rig.db, rig.gate, rig.home, rig.key) do |host|
        host.host_statement = rig.held(rig.key, by: kpk_signer("nixos"))
        rig.move!(host.base_url).should eq(Burl::PhoneEngine::AddressMove::Other)
      end
      rig.record.to_json.should eq(before)
    end
  end

  it "saves nothing where the record has a second computer" do
    kpk_paired do |rig|
      second = Burl::PhoneEngine::PairedHost.new(Burl::Serve::HostKey.generate.fingerprint, "http://192.0.2.9:7373")
      rig.record_from_before!
      Burl::PhoneEngine.keep_record!(rig.app, rig.record.with_hosts(rig.record.hosts + [second]))
      before = rig.record.to_json
      kpk_host(rig.db, rig.gate, rig.home, rig.key) do |host|
        host.host_statement = rig.held(rig.key)
        rig.move!(host.base_url).should eq(Burl::PhoneEngine::AddressMove::Other)
      end
      rig.record.to_json.should eq(before)
    end
  end

  it "saves nothing where another notebook answers" do
    kpk_paired do |rig|
      rig.record_from_before!
      before = rig.record.to_json
      with_test_db do |other|
        Burl::WriteTransaction.open(other.db) { |conn| Burl::Identity.record_root!(conn, rig.home.root) }
        kpk_host(other, rig.gate, rig.home, rig.key) do |host|
          host.host_statement = rig.held(rig.key)
          rig.move!(host.base_url).should eq(Burl::PhoneEngine::AddressMove::Other)
        end
      end
      rig.record.to_json.should eq(before)
    end
  end
end
