require "./spec_helper"
require "file_utils"
require "../src/burl/serve"
require "../src/burl/cli"
require "../src/burl/phone_pair"

# Plan 2622, HK4: what an asker keeps of a home's new key, and when it
# moves. known_hosts keeps "<host> <old fingerprint>" as before; the new
# key goes in known_host_keys beside it, each line naming the old
# fingerprint it was learned beside, the root that signed for it and when.
# A line with no root moves once, when it has no new key yet and the old
# key still matches (question 5). A line with a root moves on that root's
# statement (question 6). A paired asker at a home with no new key stops
# (question 1), and one whose home's key is ended in its notebook stops.

private def hk4_signer(name : String) : Burl::Identity::DeviceSigner
  key = OpenSSL::PKey::Ed25519.generate
  raw = key.raw_public_key
  root = Burl::Identity::Root.new(Burl::Identity.fingerprint(raw), raw, name, "")
  Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) { key.sign(data) })
end

# Two scratch files: known_hosts and known_host_keys.
private def hk4_files(&)
  dir = File.join(Dir.tempdir, "hk4-pins-#{Random::Secure.hex(4)}")
  Dir.mkdir(dir)
  begin
    yield File.join(dir, "known_hosts"), File.join(dir, "known_host_keys")
  ensure
    FileUtils.rm_rf(dir)
  end
end

# What /host would prove for `key`, with its pair's public half unless
# `old_home`, and `statement` when given.
private def hk4_identity(key : Burl::Serve::HostKey, old_home : Bool = false,
                         statement : Burl::Serve::HostStatement::Sent? = nil) : Burl::Serve::Client::Identity
  Burl::Serve::Client::Identity.new(key.key, key.fingerprint, "nixos", nil,
    old_home ? nil : key.pair.public_key, statement)
end

private HK4_URL       = "http://192.0.2.7:7373"
private HK4_OTHER_URL = "http://192.0.2.8:7373"

private def hk4_meet(identity : Burl::Serve::Client::Identity, known : String, keys : String,
                     root : Burl::Identity::Root? = nil) : Burl::Serve::KnownHostKeys::Meeting
  Burl::Serve::KnownHosts.check!(HK4_URL, identity.fingerprint, known)
  Burl::Serve::KnownHostKeys.meet!(HK4_URL, identity, root, known, keys)
end

describe "the new key a host shows, beside its old pin (plan 2622, HK4)" do
  it "is learned at a first meeting, in its own file, and known_hosts keeps two fields" do
    hk4_files do |known, keys|
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key), known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      File.read(known).strip.split(' ').size.should eq(2)
      entry = Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!
      entry.old_fingerprint.should eq(key.fingerprint)
      entry.fingerprint.should eq(key.pair.fingerprint)
      entry.root.should be_nil
    end
  end

  it "is learned once at a line pinned before it, when the old key still matches, and then only matched" do
    hk4_files do |known, keys|
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HK4_URL, key.fingerprint, known)
      hk4_meet(hk4_identity(key), known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      hk4_meet(hk4_identity(key), known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
    end
  end

  it "stops as a changed key when a line holds a new key and another is offered, and keeps the line" do
    hk4_files do |known, keys|
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key), known, keys)
      before = File.read(keys)
      changed = Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk4_meet(hk4_identity(changed), known, keys) }
      File.read(keys).should eq(before)
    end
  end

  it "learns nothing when the old key does not match" do
    hk4_files do |known, keys|
      Burl::Serve::KnownHosts.check!(HK4_URL, Burl::Serve::HostKey.generate.fingerprint, known)
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk4_meet(hk4_identity(Burl::Serve::HostKey.generate), known, keys) }
      File.exists?(keys).should be_false
    end
  end

  it "learns nothing from a host that offers no new key" do
    hk4_files do |known, keys|
      hk4_meet(hk4_identity(Burl::Serve::HostKey.generate, old_home: true), known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::NoNewKey)
      File.exists?(keys).should be_false
    end
  end

  it "ignores a key line whose host has no line in known_hosts, or a line with another old key" do
    hk4_files do |known, keys|
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key), known, keys)
      File.write(known, "")
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).should be_nil
      repinned = Burl::Serve::HostKey.generate
      File.write(known, "192.0.2.7 #{repinned.fingerprint}\n")
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).should be_nil
      hk4_meet(hk4_identity(repinned), known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.fingerprint.should eq(repinned.pair.fingerprint)
    end
  end
end

# A rooted line at HK4_URL, then a statement for a moved key that `make`
# returns, which must stop as a changed key and leave the line as it was.
private def hk4_rooted_refused(&make : Burl::Identity::DeviceSigner, Burl::Serve::HostKey -> Burl::Serve::HostStatement::Sent?) : Nil
  hk4_files do |known, keys|
    home = hk4_signer("nixos")
    key = Burl::Serve::HostKey.generate
    hk4_meet(hk4_identity(key, statement: Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)), known, keys, home.root)
    moved = Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
    statement = make.call(home, moved)
    expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk4_meet(hk4_identity(moved, statement: statement), known, keys, home.root) }
    Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.fingerprint.should eq(key.pair.fingerprint)
  end
end

describe "a line with a root behind it (plan 2622, HK4, question 6)" do
  it "moves to a new key on a statement by that root, made no earlier" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      first = Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)
      hk4_meet(hk4_identity(key, statement: first), known, keys, home.root)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.root.should eq(home.root.fingerprint)
      moved = Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
      later = Burl::Serve::HostStatement.make(home, moved.pair, 1_800_000_100_i64)
      hk4_meet(hk4_identity(moved, statement: later), known, keys, home.root).should eq(Burl::Serve::KnownHostKeys::Meeting::Moved)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.fingerprint.should eq(moved.pair.fingerprint)
    end
  end

  it "does not move on another root's statement" do
    hk4_rooted_refused { |home, moved| Burl::Serve::HostStatement.make(hk4_signer("nixos"), moved.pair, 1_800_000_100_i64) }
  end

  it "does not move on its root's statement made earlier than the one it holds" do
    hk4_rooted_refused { |home, moved| Burl::Serve::HostStatement.make(home, moved.pair, 1_700_000_000_i64) }
  end

  it "does not move with no statement" do
    hk4_rooted_refused { |_home, _moved| nil.as(Burl::Serve::HostStatement::Sent?) }
  end

  it "keeps a line for each computer under one root, and a later statement from one replaces only its own" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      desk = Burl::Serve::HostKey.generate
      laptop = Burl::Serve::HostKey.generate
      {HK4_URL => desk, HK4_OTHER_URL => laptop}.each do |url, key|
        Burl::Serve::KnownHosts.check!(url, key.fingerprint, known)
        Burl::Serve::KnownHostKeys.meet!(url, hk4_identity(key, statement: Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)),
          home.root, known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      end
      later = Burl::Serve::HostStatement.make(home, desk.pair, 1_800_000_500_i64)
      Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(desk, statement: later), home.root, known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.made_at.should eq(1_800_000_500_i64)
      other = Burl::Serve::KnownHostKeys.entry_for("192.0.2.8", known, keys).not_nil!
      other.fingerprint.should eq(laptop.pair.fingerprint)
      other.made_at.should eq(1_800_000_000_i64)
      Burl::Serve::KnownHostKeys.meet!(HK4_OTHER_URL, hk4_identity(laptop), home.root, known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
    end
  end

  it "learns nothing for a paired asker with no key line yet, at a host with no statement, and goes on by the old key" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HK4_URL, key.fingerprint, known)
      Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(key), home.root, known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::OldKeyOnly)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).should be_nil
      expect_raises(Burl::Serve::KnownHosts::Mismatch) do
        Burl::Serve::KnownHosts.check!(HK4_URL, Burl::Serve::HostKey.generate.fingerprint, known)
      end
    end
  end

  it "learns the new key, with its root, for a paired asker with no key line yet once the root's statement names it" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HK4_URL, key.fingerprint, known)
      statement = Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)
      Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(key, statement: statement), home.root, known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.root.should eq(home.root.fingerprint)
    end
  end

  it "loses its root when the root is ended, so the next new key stops as a changed key" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key, statement: Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)), known, keys, home.root)
      Burl::Serve::KnownHostKeys.drop_root!(home.root.fingerprint, known, keys)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.root.should be_nil
      moved = Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
      later = Burl::Serve::HostStatement.make(home, moved.pair, 1_800_000_100_i64)
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk4_meet(hk4_identity(moved, statement: later), known, keys, home.root) }
    end
  end

  it "gains the root on a statement by that root for the key it already holds, and then moves on that root's later statement" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key), known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.root.should be_nil
      named = Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)
      hk4_meet(hk4_identity(key, statement: named), known, keys, home.root).should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
      entry = Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!
      entry.root.should eq(home.root.fingerprint)
      entry.fingerprint.should eq(key.pair.fingerprint)
      moved = Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
      later = Burl::Serve::HostStatement.make(home, moved.pair, 1_800_000_100_i64)
      hk4_meet(hk4_identity(moved, statement: later), known, keys, home.root).should eq(Burl::Serve::KnownHostKeys::Meeting::Moved)
    end
  end

  it "gains no root, and stops as a changed key, when that root's statement names another key than the one it holds" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key), known, keys)
      moved = Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
      named = Burl::Serve::HostStatement.make(home, moved.pair, 1_800_000_000_i64)
      expect_raises(Burl::Serve::KnownHosts::Mismatch) { hk4_meet(hk4_identity(moved, statement: named), known, keys, home.root) }
      entry = Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!
      entry.root.should be_nil
      entry.fingerprint.should eq(key.pair.fingerprint)
    end
  end

  it "stays ended when the ended root's statement names the key it holds" do
    hk4_files do |known, keys|
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      named = Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)
      hk4_meet(hk4_identity(key, statement: named), known, keys, home.root)
      Burl::Serve::KnownHostKeys.drop_root!(home.root.fingerprint, known, keys)
      later = Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_100_i64)
      hk4_meet(hk4_identity(key, statement: later), known, keys, home.root).should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
      entry = Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!
      entry.root.should be_nil
      entry.ended.should eq(home.root.fingerprint)
    end
  end
end

describe "a paired asker at a home with no new key (plan 2622, HK4, question 1)" do
  it "stops with the update sentence when it has not met a new key there" do
    hk4_files do |known, keys|
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HK4_URL, key.fingerprint, known)
      signed = Burl::Serve::Client::Signed.new(hk4_signer("Galaxy S24"), key.fingerprint, "nixos")
      expect_raises(Burl::Serve::Client::HomeNeedsUpdate, Burl::Serve::Client.sync_needs_update("nixos")) do
        Burl::Serve::Client.require_new_key!(HK4_URL, hk4_identity(key, old_home: true), signed, known, keys)
      end
    end
  end

  it "stops as a changed key when it had met a new key there" do
    hk4_files do |known, keys|
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key), known, keys)
      signed = Burl::Serve::Client::Signed.new(hk4_signer("Galaxy S24"), key.fingerprint, "nixos")
      expect_raises(Burl::Serve::KnownHosts::Mismatch) do
        Burl::Serve::Client.require_new_key!(HK4_URL, hk4_identity(key, old_home: true), signed, known, keys)
      end
    end
  end

  it "does not stop a code-only asker, or a paired one at a home with a new key" do
    hk4_files do |known, keys|
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HK4_URL, key.fingerprint, known)
      Burl::Serve::Client.require_new_key!(HK4_URL, hk4_identity(key, old_home: true), "123456", known, keys)
      signed = Burl::Serve::Client::Signed.new(hk4_signer("Galaxy S24"), key.fingerprint, "nixos")
      Burl::Serve::Client.require_new_key!(HK4_URL, hk4_identity(key), signed, known, keys)
    end
  end
end

# A home served on loopback for `signer`'s root, mounted at `mount` when
# given, as a router mounts a notebook.
private def hk4_home(signer : Burl::Identity::DeviceSigner, mount : String = "", &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    db.save
    Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, signer.root) }
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
        home_root: -> { signer.root.as(Burl::Identity::Root?) }, mount: mount, host_key: Burl::Serve::HostKey.generate)
      spec_sign_key!(host, signer)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield host, gate, db, active, "#{host.base_url}#{mount}"
      ensure
        host.close
      end
    end
  end
end

private def hk4_env(&)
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

# Adds home's notebook on the phone and pairs it, as the phone's add does.
private def hk4_pair(host : Burl::Serve::Host, gate : Burl::Serve::Gate, home : Burl::Identity::DeviceSigner,
                     url : String, active : Burl::Note, store : String, dir : String,
                     phone : Burl::Identity::DeviceSigner) : Nil
  connected = Burl::PhoneEngine.connect(url, gate.code, store, phone, dir)
  Burl::PhoneEngine.pull_first(url, gate.code, active.stable_id, File.join(dir, "phone.burl"))
  asking = spec_phone_send(connected, phone).not_nil!
  host.accept_pair!(asking.ticket.id, home)
  Burl::PhoneEngine.pair_poll(store, dir, asking, phone).should eq("accepted")
end

private def hk4_sync(url : String, active : Burl::Note, store : String, dir : String,
                     phone : Burl::Identity::DeviceSigner, home : Burl::Identity::Root) : Burl::PhoneEngine::Synced
  engine = Burl::PhoneEngine.open(File.join(dir, "phone.burl"), "Galaxy S24", dir)
  begin
    engine.sync(url, Burl::PhoneEngine.credential(dir, store, phone, url), active.stable_id, home: home)
  ensure
    engine.close
  end
end

describe "a paired phone's sync (plan 2622, HK4)" do
  it "syncs through a router's mount whose host key offers its new key, with no stop" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home, "/n/scratch") do |host, gate, _db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_sync(url, active, app, app, phone, home.root)
      end
    end
  end

  it "says the home did not answer, and not the update sentence, when nothing answers" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      url = ""
      active = nil.as(Burl::Note?)
      hk4_home(home) do |host, gate, _db, note, address|
        hk4_pair(host, gate, home, address, note, app, app, phone)
        url = address
        active = note
      end
      expect_raises(Burl::Serve::Client::Unreachable) { hk4_sync(url, active.not_nil!, app, app, phone, home.root) }
    end
  end

  it "stops, and sends nothing, when its home's key is ended in its notebook" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      laptop = hk4_signer("laptop")
      hk4_home(home) do |host, gate, _db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        copy = Burl::Database.open(File.join(app, "phone.burl"))
        begin
          notebook = Burl::Identity::Link.notebook_of(copy.db).not_nil!
          Burl::WriteTransaction.open(copy.db) do |conn|
            Burl::Identity.record_root!(conn, home.root)
            Burl::Identity.record_root!(conn, laptop.root)
          end
          Burl::Identity::Link.sign_half!(copy.db, laptop, home.root.fingerprint)
          Burl::Identity::Link.sign_half!(copy.db, home, laptop.root.fingerprint)
          ended = laptop.sign(Burl::Identity::Link.revocation_statement(notebook, laptop.root.fingerprint, home.root.fingerprint))
          Burl::WriteTransaction.open(copy.db) do |conn|
            Burl::Identity::Link.store_revocation!(conn, laptop.root.fingerprint, home.root.fingerprint, ended)
          end
          copy.save
        ensure
          copy.close
        end
        check = Burl::Database.open(File.join(app, "phone.burl"))
        begin
          Burl::Identity::Link.revoked?(check.db, home.root.fingerprint).should be_true
        ensure
          check.close
        end
        before = host.signed_seen(phone.root.fingerprint)
        expect_raises(Burl::Serve::Client::KeyEnded, Burl::Serve::Client.key_ended("nixos")) do
          hk4_sync(url, active, app, app, phone, home.root)
        end
        host.signed_seen(phone.root.fingerprint).should eq(before)
      end
    end
  end
end

describe "/host with a statement for its root (plan 2622, HK4)" do
  it "carries the statement the host holds for the root it serves, and identify reads it" do
    home = hk4_signer("nixos")
    hk4_home(home) do |host, gate, _db, _active, url|
      sent = Burl::Serve::HostStatement.make(home, host.host_key.pair, Time.utc.to_unix)
      host.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint, sent)
      identity = Burl::Serve::Client.identify(url, gate.code)
      identity.statement.should eq(sent)
    end
  end

  it "carries none for another root" do
    home = hk4_signer("nixos")
    hk4_home(home) do |host, gate, _db, _active, url|
      other = hk4_signer("other")
      host.host_statement = Burl::Serve::HostStatement::Held.new(other.root.fingerprint,
        Burl::Serve::HostStatement.make(other, host.host_key.pair, Time.utc.to_unix))
      Burl::Serve::Client.identify(url, gate.code).statement.should be_nil
    end
  end
end

describe "the sentences HK4 shows (plan 2622, HK4)" do
  it "name the home" do
    Burl::Serve::Client.key_ended("nixos").should eq("nixos's key was ended in this notebook. Sync is stopped; pair again with a new key.")
    Burl::Serve::Client.sync_needs_update("nixos").should contain("nixos")
    Burl::Serve::Client.new_key_line("nixos").should contain("nixos")
  end

  it "name the computer and the home on the phone" do
    Burl::PhoneEngine.not_signed("laptop", "nixos").should eq("laptop is not signed by nixos. Sign its key on laptop, then connect again.")
    Burl::PhoneEngine.update_to_join("laptop").should eq("Update burl on laptop, then connect again.")
    Burl::PhoneEngine.key_changed("nixos").should eq(
      "nixos's key changed. Nothing was sent or fetched. If this is not the computer you meant, stop; if it is, pair again.")
  end
end

# A second computer under `signer`'s root, serving a consistent copy of
# `from` (`Database#publish_snapshot_to`: the same notebook) on
# 127.0.0.2, so the phone keeps a pin per address.
private def hk4_second(signer : Burl::Identity::DeviceSigner, from : Burl::Database, &)
  with_scratch_path do |path|
    from.publish_snapshot_to(path)
    db = Burl::Database.open(path)
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, receive_enabled: true, forks_enabled: true,
        home_root: -> { signer.root.as(Burl::Identity::Root?) }, host_key: Burl::Serve::HostKey.generate)
      host.bind("127.0.0.2", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield host, gate
      ensure
        host.close
        db.close
      end
    end
  end
end

# Passes every request on to `upstream`, and drops the new key, its version
# and the statement from /host's answer: the second computer as an older
# build serves it.
private def hk4_older_front(upstream : String, &)
  server = HTTP::Server.new do |context|
    answer = HTTP::Client.exec(context.request.method, "#{upstream}#{context.request.resource}",
      headers: context.request.headers, body: context.request.body.try(&.gets_to_end))
    context.response.status_code = answer.status_code
    framing = {"content-length", "transfer-encoding"}
    answer.headers.each do |name, values|
      context.response.headers[name] = values unless framing.includes?(name.downcase)
    end
    body = answer.body
    if context.request.path == "/host" && answer.success?
      body = JSON.parse(body).as_h.reject("host_public_key", "host_key_version", "statement").to_json
    end
    context.response.print(body)
  end
  address = server.bind_tcp("127.0.0.2", 0)
  spawn { server.listen }
  Fiber.yield
  begin
    yield "http://127.0.0.2:#{address.port}"
  ensure
    server.close
  end
end

private def hk4_record(store : String, dir : String) : Burl::PhoneEngine::Paired
  Burl::PhoneEngine.paired(dir, store).not_nil!
end

describe "a phone's second computer under the root it paired (plan 2622, HK4, question 6)" do
  it "joins the record after a code there once its /host carries the root's statement, and both sync" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_second(home, db) do |laptop, laptop_gate|
          laptop.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint,
            Burl::Serve::HostStatement.make(home, laptop.host_key.pair, Time.utc.to_unix))
          connected = Burl::PhoneEngine.connect(laptop.base_url, laptop_gate.code, app, phone, app)
          connected.kept.should_not be_nil
          connected.problem.should be_nil
          hk4_record(app, app).hosts.map(&.host_fingerprint).sort.should eq([host.host_key.fingerprint, laptop.host_key.fingerprint].sort)
          hk4_sync(url, active, app, app, phone, home.root)
          hk4_sync(laptop.base_url, active, app, app, phone, home.root)
        end
      end
    end
  end

  it "does not join a second computer whose /host carries no statement, and has no credential for it" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_second(home, db) do |laptop, laptop_gate|
          name = Burl::Serve::Client.identify(laptop.base_url, laptop_gate.code).name || fail "no computer name"
          connected = Burl::PhoneEngine.connect(laptop.base_url, laptop_gate.code, app, phone, app)
          connected.problem.should eq(Burl::PhoneEngine.not_signed(name, "nixos"))
          hk4_record(app, app).hosts.map(&.host_fingerprint).should eq([host.host_key.fingerprint])
          expect_raises(Burl::PhoneEngine::Refused) { Burl::PhoneEngine.credential(app, app, phone, laptop.base_url) }
        end
      end
    end
  end

  # The add stops there, and pins and pulls nothing (plan 2622, HK6c, Q5):
  # a computer met for the first time that offers no new key is never
  # pinned by code, and this one's sentence is HK4's.
  it "does not join a second computer that offers no new key, and stops the add with update burl there" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_second(home, db) do |laptop, laptop_gate|
          laptop.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint,
            Burl::Serve::HostStatement.make(home, laptop.host_key.pair, Time.utc.to_unix))
          hk4_older_front(laptop.base_url) do |front|
            older = Burl::Serve::Client.identify(front, laptop_gate.code)
            older.public_key.should be_nil
            name = older.name || fail "no computer name"
            kept = {Burl::Serve::KnownHosts.path, Burl::Serve::KnownHostKeys.path}.map { |f| File.exists?(f) ? File.read(f) : nil }
            connected = Burl::PhoneEngine.connect(front, laptop_gate.code, app, phone, app)
            connected.stop.should eq(Burl::PhoneEngine.update_to_join(name))
            connected.problem.should be_nil
            Burl::Serve::KnownHosts.fingerprint_for("127.0.0.2").should be_nil
            {Burl::Serve::KnownHosts.path, Burl::Serve::KnownHostKeys.path}.map { |f| File.exists?(f) ? File.read(f) : nil }.should eq(kept)
            hk4_record(app, app).hosts.map(&.host_fingerprint).should eq([host.host_key.fingerprint])
          end
        end
      end
    end
  end

  it "does not join a second computer whose statement is another root's" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_second(home, db) do |laptop, laptop_gate|
          other = hk4_signer("nixos")
          laptop.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint,
            Burl::Serve::HostStatement.make(other, laptop.host_key.pair, Time.utc.to_unix))
          name = Burl::Serve::Client.identify(laptop.base_url, laptop_gate.code).name || fail "no computer name"
          connected = Burl::PhoneEngine.connect(laptop.base_url, laptop_gate.code, app, phone, app)
          connected.problem.should eq(Burl::PhoneEngine.not_signed(name, "nixos"))
          hk4_record(app, app).hosts.map(&.host_fingerprint).should eq([host.host_key.fingerprint])
        end
      end
    end
  end

  it "signs for the computer at the address it syncs, and sends nothing signed for one to the other's address" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_second(home, db) do |laptop, laptop_gate|
          laptop.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint,
            Burl::Serve::HostStatement.make(home, laptop.host_key.pair, Time.utc.to_unix))
          Burl::PhoneEngine.connect(laptop.base_url, laptop_gate.code, app, phone, app)
          for_home = Burl::PhoneEngine.credential(app, app, phone, url)
          for_laptop = Burl::PhoneEngine.credential(app, app, phone, laptop.base_url)
          for_home.host_fingerprint.should eq(host.host_key.fingerprint)
          for_laptop.host_fingerprint.should eq(laptop.host_key.fingerprint)
          before = laptop.signed_seen(phone.root.fingerprint)
          expect_raises(ArgumentError) { Burl::Serve::Client.identify(laptop.base_url, for_home) }
          laptop.signed_seen(phone.root.fingerprint).should eq(before)
        end
      end
    end
  end
end

# A pairing record as an older build writes it: the fields it knows, and
# no new key.
private def hk4_older_record!(store : String, dir : String) : Nil
  paired = hk4_record(store, dir)
  key = Burl::PhoneEngine::Key.new(paired.home_fingerprint, paired.notebook)
  older = {"home_fingerprint" => paired.home_fingerprint, "home_name" => paired.home_name,
           "home_public_key" => Base64.strict_encode(paired.home_public_key), "host_fingerprint" => paired.host_fingerprint,
           "address" => paired.address, "since" => paired.since, "notebook" => paired.notebook}
  File.write(File.join(store, Burl::PhoneEngine::PAIRINGS_DIR, key.file_name), older.to_json)
end

describe "a paired phone at a home whose old key was made again (plan 2622, CH3)" do
  # The phone names home by the old key it kept, in its first signed request,
  # so home does not take that request, whatever new key the record holds.
  # A phone on the channel names home by the new key and gets past this.
  it "is not let in by its signature, and its record stays as it is" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, _db, active, url|
        host.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint,
          Burl::Serve::HostStatement.make(home, host.host_key.pair, Time.utc.to_unix))
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_sync(url, active, app, app, phone, home.root)
        paired = hk4_record(app, app)
        kept = paired.hosts.first
        kept.new_fingerprint.should eq(host.host_key.pair.fingerprint)
        # The key home had when the phone paired, as the phone keeps it.
        before = Burl::PhoneEngine::PairedHost.new(Burl::Serve::HostKey.generate.fingerprint, kept.address,
          kept.new_fingerprint, kept.root, kept.made_at)
        Burl::PhoneEngine.keep_record!(app, paired.with_hosts([before]))
        text = hk4_record(app, app).to_json
        refused = expect_raises(Burl::Serve::Client::Refused) { hk4_sync(url, active, app, app, phone, home.root) }
        refused.status.should eq(401)
        hk4_record(app, app).to_json.should eq(text)
      end
    end
  end
end

describe "a pairing record an older build wrote (plan 2622, HK4)" do
  it "learns the home's new key, with its root, at a home whose /host carries the root's statement" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, _db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_older_record!(app, app)
        host.host_statement = Burl::Serve::HostStatement::Held.new(home.root.fingerprint,
          Burl::Serve::HostStatement.make(home, host.host_key.pair, Time.utc.to_unix))
        hk4_sync(url, active, app, app, phone, home.root)
        kept = hk4_record(app, app).hosts.first
        kept.new_fingerprint.should eq(host.host_key.pair.fingerprint)
        kept.root.should eq(home.root.fingerprint)
      end
    end
  end

  it "stops, says to sign the key there, and learns nothing, at a home with no statement; once it is signed the next sync goes on" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, _db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_older_record!(app, app)
        host.host_statement = nil
        expect_raises(Burl::Serve::Client::HomeNotSigned,
          "nixos has not signed its key. Sign its key on nixos, then sync again. Nothing was sent or fetched.") do
          hk4_sync(url, active, app, app, phone, home.root)
        end
        hk4_record(app, app).hosts.first.new_fingerprint.should be_nil
        spec_sign_key!(host, home)
        hk4_sync(url, active, app, app, phone, home.root)
        hk4_record(app, app).hosts.first.new_fingerprint.should eq(host.host_key.pair.fingerprint)
      end
    end
  end

  it "still stops when the old key does not match" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, _db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        hk4_older_record!(app, app)
        paired = hk4_record(app, app)
        changed = paired.to_json.sub(paired.host_fingerprint, Burl::Serve::HostKey.generate.fingerprint)
        File.write(File.join(app, Burl::PhoneEngine::PAIRINGS_DIR, Burl::PhoneEngine::Key.new(paired.home_fingerprint, paired.notebook).file_name), changed)
        expect_raises(Burl::Serve::Client::Error) { hk4_sync(url, active, app, app, phone, home.root) }
      end
    end
  end
end

describe "the CLI at a home it pinned before the new key (plan 2622, HK4)" do
  it "prints the new-key line when it learns the home's new key" do
    hk4_env do |_app|
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, _db, _active, url|
        name = Burl::Serve::Client.identify(url, gate.code).name || fail "no home name"
        Burl::Serve::KnownHosts.check!(url, host.host_key.fingerprint)
        File.delete?(Burl::Serve::KnownHostKeys.path)
        stdout = IO::Memory.new
        Burl::CLI.run(["roots", url, "--code=#{gate.code}"], stdout, IO::Memory.new).should eq(0)
        stdout.to_s.lines.should contain(Burl::Serve::Client.new_key_line(name))
      end
    end
  end
end

describe "a phone whose pairing record holds a new key the home no longer offers (plan 2622, HK4)" do
  it "stops a sync with the changed-key sentence, and keeps the key it holds" do
    hk4_env do |app|
      phone = hk4_signer("Galaxy S24")
      home = hk4_signer("nixos")
      hk4_home(home) do |host, gate, _db, active, url|
        hk4_pair(host, gate, home, url, active, app, app, phone)
        paired = hk4_record(app, app)
        kept = Burl::Serve::HostKeyPair.generate.fingerprint
        Burl::PhoneEngine.keep_record!(app, paired.with_hosts([Burl::PhoneEngine::PairedHost.new(paired.host_fingerprint,
          paired.address, kept, home.root.fingerprint, 1_800_000_000_i64)]))
        host.host_statement = nil
        expect_raises(Burl::Serve::KnownHosts::Mismatch, Burl::PhoneEngine.key_changed("nixos")) do
          hk4_sync(url, active, app, app, phone, home.root)
        end
        hk4_record(app, app).hosts.first.new_fingerprint.should eq(kept)
      end
    end
  end
end

describe "a paired asker that may be vouched for by several roots (plan 2622, HK4, line 454)" do
  it "learns the new key under the one root whose statement names it" do
    hk4_files do |known, keys|
      laptop = hk4_signer("laptop")
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HK4_URL, key.fingerprint, known)
      statement = Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)
      Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(key, statement: statement), [laptop.root, home.root], known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      entry = Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!
      entry.root.should eq(home.root.fingerprint)
      entry.fingerprint.should eq(key.pair.fingerprint)
    end
  end

  it "learns nothing when no root it may be vouched for by signed the statement, and goes on by the old key" do
    hk4_files do |known, keys|
      laptop = hk4_signer("laptop")
      home = hk4_signer("nixos")
      other = hk4_signer("other")
      key = Burl::Serve::HostKey.generate
      Burl::Serve::KnownHosts.check!(HK4_URL, key.fingerprint, known)
      statement = Burl::Serve::HostStatement.make(other, key.pair, 1_800_000_000_i64)
      Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(key, statement: statement), [laptop.root, home.root], known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::OldKeyOnly)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).should be_nil
      Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(key), [laptop.root, home.root], known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::OldKeyOnly)
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).should be_nil
    end
  end

  it "gives a line with no root the root whose statement names the key it holds, and keeps that key" do
    hk4_files do |known, keys|
      laptop = hk4_signer("laptop")
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key), known, keys).should eq(Burl::Serve::KnownHostKeys::Meeting::Learned)
      named = Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)
      Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(key, statement: named), [laptop.root, home.root], known, keys)
        .should eq(Burl::Serve::KnownHostKeys::Meeting::Matched)
      entry = Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!
      entry.root.should eq(home.root.fingerprint)
      entry.fingerprint.should eq(key.pair.fingerprint)
      entry.made_at.should eq(1_800_000_000_i64)
    end
  end

  it "moves a line with a root only on that root's statement, whatever other roots it may be vouched for by" do
    hk4_files do |known, keys|
      laptop = hk4_signer("laptop")
      home = hk4_signer("nixos")
      key = Burl::Serve::HostKey.generate
      hk4_meet(hk4_identity(key, statement: Burl::Serve::HostStatement.make(home, key.pair, 1_800_000_000_i64)), known, keys, home.root)
      moved = Burl::Serve::HostKey.new(key.key, Burl::Serve::HostKeyPair.generate)
      by_laptop = Burl::Serve::HostStatement.make(laptop, moved.pair, 1_800_000_100_i64)
      expect_raises(Burl::Serve::KnownHosts::Mismatch) do
        Burl::Serve::KnownHostKeys.meet!(HK4_URL, hk4_identity(moved, statement: by_laptop), [laptop.root, home.root], known, keys)
      end
      Burl::Serve::KnownHostKeys.entry_for("192.0.2.7", known, keys).not_nil!.fingerprint.should eq(key.pair.fingerprint)
    end
  end
end
