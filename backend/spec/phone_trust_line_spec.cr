require "./spec_helper"
require "../src/burl/phone_engine"

# REVIEW 3088: a phone's sync says whose trust level is different in the
# copy it left than in the copy it found, read as the key of the computer
# the notebook is paired with. lenovo is home; Dana and Erin are other
# people; Mallory is nobody's. Helpers are prefixed `Ptl`/`ptl_`: every
# backend spec shares one binary.

private class PtlKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  getter seed : Bytes

  def initialize(name : String)
    key = OpenSSL::PKey::Ed25519.generate
    @seed = key.raw_private_key
    public_key = key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def short : String
    Burl::Identity::TrustChanges.short_key(fingerprint)
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

private def ptl_env(&)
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

private def ptl_trust(db : Burl::Database, signer : PtlKey, subject : PtlKey, level : String) : Nil
  Burl::Identity::Trust.record!(db.db, signer, subject.fingerprint, level,
    key: subject.root.public_key, name: subject.root.name)
  db.save
end

# lenovo's home with note "Active", served on 127.0.0.1, and a phone copy
# of the note, open. `sync` false is a home without the diff route, so the
# phone takes the whole copy. Yields home, the host, its gate, the note
# and the phone's engine.
private def ptl_pair(lenovo : PtlKey, sync : Bool = true, &)
  ptl_env do |app|
    with_test_db do |home|
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
      active = Burl::Notes.new(home.db).create(nil, "Active", body: "one")
      home.save
      gate = Burl::Serve::Gate.new
      with_scratch_path(".spool") do |spool|
        Dir.mkdir_p(spool)
        host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
          receive_enabled: true, forks_enabled: true)
        host.sync_enabled = sync
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          path = File.join(app, "phone.burl")
          Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
          engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
          begin
            yield home, host, gate, active, engine
          ensure
            engine.close
          end
        ensure
          host.close
        end
      end
    end
  end
end

private def ptl_rows(synced : Burl::PhoneEngine::Synced) : Array(String)?
  synced.trust.try(&.map(&.row_text))
end

describe "Burl::PhoneEngine#sync and the trust levels it brought (REVIEW 3088)" do
  it "names a person home trusted since the copy before, in the computer's words" do
    lenovo, dana = PtlKey.new("lenovo"), PtlKey.new("Dana")
    ptl_pair(lenovo) do |home, host, gate, active, engine|
      ptl_trust(home, lenovo, dana, "trusted")
      synced = engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      synced.forked.should_not be_nil
      ptl_rows(synced).should eq(["#{"Dana".inspect} #{dana.short}: trusted by lenovo"])
    end
  end

  it "says it for the sync that brought it and not for the next one" do
    lenovo, dana = PtlKey.new("lenovo"), PtlKey.new("Dana")
    ptl_pair(lenovo) do |home, host, gate, active, engine|
      ptl_trust(home, lenovo, dana, "trusted")
      engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root).trust.try(&.size).should eq(1)
      ptl_rows(engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)).should eq([] of String)
      # A change of notes alone brings a copy and no trust change.
      Burl::Notes.new(home.db).set_body(active.id, "one\ntwo")
      home.save
      again = engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      again.forked.should_not be_nil
      ptl_rows(again).should eq([] of String)
    end
  end

  it "names a level that was lowered and one that was taken away" do
    lenovo, dana, erin = PtlKey.new("lenovo"), PtlKey.new("Dana"), PtlKey.new("Erin")
    ptl_pair(lenovo) do |home, host, gate, active, engine|
      ptl_trust(home, lenovo, dana, "trusted")
      ptl_trust(home, lenovo, erin, "verified")
      engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root).trust.try(&.size).should eq(2)
      ptl_trust(home, lenovo, dana, "verified")
      ptl_trust(home, lenovo, erin, "none")
      synced = engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      ptl_rows(synced).should eq(["Dana #{dana.short}: lowered to verified by lenovo", "Erin #{erin.short}: removed by lenovo"])
    end
  end

  it "says the same when home has no diff route and the whole copy is replaced" do
    lenovo, dana = PtlKey.new("lenovo"), PtlKey.new("Dana")
    ptl_pair(lenovo, sync: false) do |home, host, gate, active, engine|
      ptl_trust(home, lenovo, dana, "trusted")
      synced = engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      synced.forked.should_not be_nil
      ptl_rows(synced).should eq(["#{"Dana".inspect} #{dana.short}: trusted by lenovo"])
    end
  end

  it "reads nothing for a notebook the phone is not paired for" do
    lenovo, dana = PtlKey.new("lenovo"), PtlKey.new("Dana")
    ptl_pair(lenovo) do |home, host, gate, active, engine|
      ptl_trust(home, lenovo, dana, "trusted")
      synced = engine.sync(host.base_url, gate.code, active.stable_id)
      synced.forked.should_not be_nil
      ptl_rows(synced).should eq([] of String)
      # The record did arrive: it is the reading that was not done.
      engine.db.db.scalar("SELECT count(*) FROM trust_records").as(Int64).should eq(1)
    end
  end

  it "goes by the paired computer's key, whatever keys the copy names" do
    lenovo, dana, mallory = PtlKey.new("lenovo"), PtlKey.new("Dana"), PtlKey.new("Mallory")
    ptl_pair(lenovo) do |home, host, gate, active, engine|
      # A record by a key that is not home's and not linked with it.
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Identity.record_root!(conn, mallory.root) }
      ptl_trust(home, mallory, dana, "trusted")
      synced = engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      synced.forked.should_not be_nil
      ptl_rows(synced).should eq([] of String)
      engine.db.db.scalar("SELECT count(*) FROM trust_records").as(Int64).should eq(1)
      # Control: read as the key that signed it, the same rows are a change.
      ptl_trust(home, mallory, lenovo, "verified")
      as_mallory = engine.sync(host.base_url, gate.code, active.stable_id, home: mallory.root)
      ptl_rows(as_mallory).should eq(["#{"lenovo".inspect} #{lenovo.short}: verified by Mallory"])
    end
  end

  it "says nothing when home answers that the copy is current" do
    lenovo, dana = PtlKey.new("lenovo"), PtlKey.new("Dana")
    ptl_pair(lenovo) do |home, host, gate, active, engine|
      ptl_trust(home, lenovo, dana, "trusted")
      engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      synced = engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      ptl_rows(synced).should eq([] of String)
    end
  end

  it "ends the sync as it would and answers nil when the levels cannot be read" do
    lenovo, dana = PtlKey.new("lenovo"), PtlKey.new("Dana")
    with_test_db do |db|
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
      ptl_trust(db, lenovo, dana, "trusted")
      was = Burl::PhoneEngine.trust_levels(db, lenovo.fingerprint)
      was.try(&.map(&.subject)).should eq([dana.fingerprint])
      Burl::PhoneEngine.trust_changes(db, lenovo.root, [] of Burl::Identity::TrustChanges::Kept)
        .try(&.map(&.row_text)).should eq(["#{"Dana".inspect} #{dana.short}: trusted by lenovo"])
      # Levels not read before the copy changed: nothing to compare with.
      Burl::PhoneEngine.trust_changes(db, lenovo.root, nil).should be_nil
      # A copy whose records cannot be read.
      db.db.exec("ALTER TABLE trust_records RENAME TO trust_records_gone")
      Burl::PhoneEngine.trust_levels(db, lenovo.fingerprint).should be_nil
      Burl::PhoneEngine.trust_changes(db, lenovo.root, was).should be_nil
    end
  end

  it "names the paired computer when its key ended, where the computer itself says this computer's" do
    lenovo, studio, dana = PtlKey.new("lenovo"), PtlKey.new("studio"), PtlKey.new("Dana")
    with_test_db do |db|
      Burl::WriteTransaction.open(db.db) do |conn|
        Burl::Identity.record_root!(conn, lenovo.root)
        Burl::Identity.record_root!(conn, studio.root)
      end
      Burl::Identity::Link.sign_half!(db.db, lenovo, studio.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, studio, lenovo.fingerprint)
      ptl_trust(db, lenovo, dana, "trusted")
      was = Burl::PhoneEngine.trust_levels(db, lenovo.fingerprint)
      Burl::Identity::Link.revoke_key!(db.db, studio, lenovo.fingerprint)
      db.save
      Burl::PhoneEngine.trust_changes(db, lenovo.root, was).try(&.map(&.row_text))
        .should eq(["Dana #{dana.short}: removed, lenovo's key ended"])
      # The control: the computer's own words for the same copy.
      kept = was || fail "the levels before were not read"
      db.db.using_connection { |conn| Burl::Identity::TrustChanges.since(conn, lenovo.fingerprint, kept) }.map(&.row_text)
        .should eq(["Dana #{dana.short}: removed, this computer's key ended"])
    end
  end

  it "says so at the sync that brings the end of the paired computer's key, and the next sync stops" do
    lenovo, studio, dana = PtlKey.new("lenovo"), PtlKey.new("studio"), PtlKey.new("Dana")
    ptl_pair(lenovo) do |home, host, gate, active, engine|
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Identity.record_root!(conn, studio.root) }
      Burl::Identity::Link.sign_half!(home.db, lenovo, studio.fingerprint)
      Burl::Identity::Link.sign_half!(home.db, studio, lenovo.fingerprint)
      ptl_trust(home, lenovo, dana, "trusted")
      engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root).trust.try(&.size).should eq(1)
      Burl::Identity::Link.revoke_key!(home.db, studio, lenovo.fingerprint)
      home.save
      synced = engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      ptl_rows(synced).should eq(["Dana #{dana.short}: removed, lenovo's key ended"])
      expect_raises(Burl::Serve::Client::KeyEnded, "lenovo's key was ended in this notebook") do
        engine.sync(host.base_url, gate.code, active.stable_id, home: lenovo.root)
      end
    end
  end

  it "keeps the name of another computer whose key ended, the paired computer's key standing" do
    lenovo, studio, erin = PtlKey.new("lenovo"), PtlKey.new("studio"), PtlKey.new("Erin")
    with_test_db do |db|
      Burl::WriteTransaction.open(db.db) do |conn|
        Burl::Identity.record_root!(conn, lenovo.root)
        Burl::Identity.record_root!(conn, studio.root)
      end
      Burl::Identity::Link.sign_half!(db.db, lenovo, studio.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, studio, lenovo.fingerprint)
      ptl_trust(db, studio, erin, "trusted")
      was = Burl::PhoneEngine.trust_levels(db, lenovo.fingerprint)
      was.try(&.map(&.subject)).should eq([erin.fingerprint])
      Burl::Identity::Link.revoke_key!(db.db, lenovo, studio.fingerprint)
      db.save
      Burl::PhoneEngine.trust_changes(db, lenovo.root, was).try(&.map(&.row_text))
        .should eq(["Erin #{erin.short}: removed, studio's key ended"])
    end
  end
end
