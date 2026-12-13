require "./spec_helper"
require "../src/burl/cli"
# `IdentitySpecAgent`, for the CLI examples, which sign through a store as
# the real command does. Crystal loads a file once.
require "./identity_spec"

# Plan 411, REVIEW 2187, slice TRUST-RECORDS: trusting another person's key.
# lenovo is home; pauls-mbp is linked with it; dana-mbp is another person;
# dana-air is dana's other machine, linked with dana-mbp; stranger is a
# machine nobody here is linked with. Each signs with a raw Ed25519 key, as
# a key file would, so no agent is needed but for the CLI.

private class TrustSpecKey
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

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

# Runs the block reading as `machine`: an identity store whose choice for
# every file is its root.
private def trust_as(machine : TrustSpecKey, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    store = Burl::Identity::Store.new(dir)
    root = machine.root
    store.update! { |config| config.global = root }
    saved = Burl::Attribution.identity
    Burl::Attribution.identity = store
    begin
      yield
    ensure
      Burl::Attribution.identity = saved
    end
  end
end

# Every key in `db`, so halves, revocations and records have keys to verify.
private def trust_record_roots(db : Burl::Database, *machines : TrustSpecKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
  end
end

private def trust_link(db : Burl::Database, a : TrustSpecKey, b : TrustSpecKey) : Nil
  trust_record_roots(db, a, b)
  Burl::Identity::Link.sign_half!(db.db, a, b.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, b, a.fingerprint)
end

# A line `machine` writes in `db`, signed as a person's write is.
private def trust_write(db : Burl::Database, machine : TrustSpecKey, body : String) : String
  saved = Burl::Attribution.device_signer
  Burl::Attribution.device_signer = machine
  begin
    writer = Burl::Attribution::Writer.new(machine.root.name, "ui", machine.root.name)
    note = Burl::Notes.new(db.db, writer: writer).create(nil, "From #{machine.root.name}", body: body)
    Burl::Blocks.new(db.db).of(note.id).first.stable_id
  ensure
    Burl::Attribution.device_signer = saved
  end
end

private def trust_card(db : Burl::Database, stable_id : String) : Burl::Attribution::LineAuthor
  block = db.db.query_one("SELECT text, rich_spans FROM blocks WHERE stable_id = ?", stable_id, as: {String, String?})
  Burl::Attribution.line_author(db.db, stable_id, block[0], block[1]).not_nil!
end

private def trust_level(db : Burl::Database, reader : TrustSpecKey, subject : TrustSpecKey) : String?
  Burl::Identity::Trust.level_of(db.db, subject.fingerprint, reader.fingerprint)
end

# lenovo's home file, with pauls-mbp linked, dana-mbp's key recorded and
# one line dana-mbp wrote.
private def with_trust_home(&)
  lenovo, mac, dana = TrustSpecKey.new("lenovo"), TrustSpecKey.new("pauls-mbp"), TrustSpecKey.new("dana-mbp")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      trust_link(db, lenovo, mac)
      line = trust_write(db, dana, "dana's line")
      yield db, lenovo, mac, dana, line, path
    ensure
      db.close
    end
  end
end

describe "Burl::Identity::Trust (plan 411, REVIEW 2187)" do
  # The AC's first half: before a record, a signed write by another person
  # reads as nobody's to trust (the card stays amber with a ?); after
  # lenovo's record it reads as dana-mbp's, at the level given.
  it "reads a trusted person's signed write as theirs, and nobody's before" do
    with_trust_home do |db, lenovo, _mac, dana, line, _path|
      trust_as(lenovo) do
        before = trust_card(db, line)
        before.kind.should eq(Burl::Attribution::Kind::OtherHost)
        before.signed.should be_true
        before.trust.should be_nil
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        after = trust_card(db, line)
        after.trust.should eq("trusted")
        after.root_name.should eq("dana-mbp")
        after.root_fingerprint.should eq(dana.fingerprint)
      end
    end
  end

  # Trust follows your linked machines (item 1), and only them: the record
  # lenovo signed counts on pauls-mbp, and counts for nothing on a machine
  # not linked with lenovo.
  it "counts on a machine linked with the signer, and on no other" do
    with_trust_home do |db, lenovo, mac, dana, line, _path|
      stranger = TrustSpecKey.new("stranger")
      trust_record_roots(db, stranger)
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "verified")
      trust_level(db, mac, dana).should eq("verified")
      trust_as(mac) { trust_card(db, line).trust.should eq("verified") }
      trust_level(db, stranger, dana).should be_nil
      trust_as(stranger) { trust_card(db, line).trust.should be_nil }
    end
  end

  # Q4 and Q6 (note 639): trust reaches down to the aliases a trusted key
  # certified, and never sideways to a machine linked with it.
  it "reaches dana's agent alias, and not dana's linked machine" do
    with_trust_home do |db, lenovo, _mac, dana, _line, _path|
      air = TrustSpecKey.new("dana-air")
      trust_link(db, dana, air)
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      air_line = trust_write(db, air, "from dana's other machine")
      agent_line = trust_write(db, dana, "an agent's line")
      # Rewritten as dana's agent `dana-bot`, certified by dana-mbp's key and
      # signed by the alias, as `attribute-alias` rewrites a scenario's writes.
      bot = OpenSSL::PKey::Ed25519.generate
      bot_key = bot.raw_public_key
      bot_fp = Burl::Identity.fingerprint(bot_key)
      write_id = db.db.query_one("SELECT write_id FROM line_attributions WHERE line_stable_id = ?", agent_line, as: String)
      rows = db.db.query_all("SELECT line_stable_id, content_hash, seq FROM line_attributions WHERE write_id = ?",
        write_id, as: {String, Bytes, Int64})
      certificate = dana.sign(Burl::Identity::Alias.statement(dana.fingerprint, bot_key, "dana-bot"))
      signature = bot.sign(Burl::Identity.signed_data(Burl::Attribution.statement(write_id, "dana-bot", "mcp", "dana-mbp", bot_fp, rows)))
      Burl::WriteTransaction.open(db.db) do |conn|
        conn.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, 'dana-bot', 'alias')", bot_fp, bot_key
        conn.exec "INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature) VALUES (?, ?, 'dana-bot', ?)",
          bot_fp, dana.fingerprint, certificate
        conn.exec "UPDATE attribution_writes SET client = 'mcp', author = 'dana-bot', host = 'dana-mbp', key_fingerprint = ?, signature = ? " \
                  "WHERE write_id = ?", bot_fp, signature, write_id
      end
      trust_as(lenovo) do
        agent = trust_card(db, agent_line)
        agent.kind.should eq(Burl::Attribution::Kind::Agent)
        agent.signed.should be_true
        agent.mine.should be_false
        agent.trust.should eq("trusted")
        agent.root_fingerprint.should eq(dana.fingerprint)
        sibling = trust_card(db, air_line)
        sibling.signed.should be_true
        sibling.trust.should be_nil
      end
    end
  end

  # Remove on pauls-mbp while lenovo is away. The removal saw lenovo's
  # record, so its count is higher, and once the files meet both read
  # dana-mbp as not trusted, whichever way the rows travelled.
  it "lets a removal made apart win when the files meet" do
    with_trust_home do |db, lenovo, mac, dana, _line, path|
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      db.save
      with_scratch_path do |copy_path|
        db.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::Identity::Trust.record!(copy.db, mac, dana.fingerprint, "none")
          Burl::Notes.new(copy.db).create(nil, "Written on the Mac", body: "x")
          copy.save
          trust_level(copy, mac, dana).should be_nil
        ensure
          copy.close
        end
        # The fixture fired: lenovo, before the files meet, still trusts dana.
        trust_level(db, lenovo, dana).should eq("trusted")
        db.import_from!(copy_path)
        trust_level(db, lenovo, dana).should be_nil
        trust_level(db, mac, dana).should be_nil
      end
      path.should_not be_empty
    end
  end

  # Two changes made apart, each having seen the same record: the counts
  # tie, and the lower level wins, in every copy.
  it "settles a tie on the lower level" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "verified")
      db.save
      with_scratch_path do |copy_path|
        db.publish_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          Burl::Identity::Trust.record!(copy.db, mac, dana.fingerprint, "trusted")
          Burl::Notes.new(copy.db).create(nil, "Written on the Mac", body: "x")
          copy.save
        ensure
          copy.close
        end
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "none")
        # Both wrote counter 2.
        db.db.query_all("SELECT counter FROM trust_records WHERE level <> 'verified'", as: Int64).should eq([2_i64])
        db.import_from!(copy_path)
        db.db.query_all("SELECT counter FROM trust_records ORDER BY counter", as: Int64).should eq([1_i64, 2_i64, 2_i64])
        trust_level(db, lenovo, dana).should be_nil
      end
    end
  end

  it "counts no record whose signature does not verify, and no record an agent's key signed" do
    with_trust_home do |db, lenovo, _mac, dana, _line, _path|
      Burl::WriteTransaction.open(db.db) do |conn|
        conn.exec "INSERT INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature) VALUES (?, ?, 'trusted', 1, ?)",
          lenovo.fingerprint, dana.fingerprint, Bytes.new(64, 7_u8)
      end
      trust_level(db, lenovo, dana).should be_nil
      agent = Burl::Identity::Alias::Signer.new(lenovo.root, lenovo.seed)
      expect_raises(Burl::Identity::Trust::Refused, "only a machine's own key") do
        Burl::Identity::Trust.record!(db.db, agent, dana.fingerprint, "trusted")
      end
    end
  end

  # F4b and item 3. An ended key cannot be added, a trusted key that is
  # ended later stops counting when the revocation arrives, and the records
  # a machine signed stop counting when that machine's key is ended.
  it "stops counting what an ended key signed, and an ended key itself" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      air = TrustSpecKey.new("dana-air")
      trust_link(db, dana, air)
      Burl::Identity::Trust.record!(db.db, mac, dana.fingerprint, "trusted")
      trust_level(db, lenovo, dana).should eq("trusted")
      Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
      trust_level(db, lenovo, dana).should be_nil

      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      trust_level(db, lenovo, dana).should eq("trusted")
      Burl::Identity::Link.revoke_key!(db.db, air, dana.fingerprint)
      trust_level(db, lenovo, dana).should be_nil
      expect_raises(Burl::Identity::Trust::Refused, "that key was ended by dana-air; it cannot be trusted.") do
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      end
    end
  end

  # The case a revoked link does not already cover: this machine's own key
  # ended, by a machine it is linked with, as after a stolen laptop. What
  # that key signed, its own trust records included, stops counting even
  # read with that same key, so whoever holds it cannot trust anyone.
  it "stops counting this machine's own records once its own key is ended" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      trust_level(db, lenovo, dana).should eq("trusted")
      Burl::Identity::Link.revoke_key!(db.db, mac, lenovo.fingerprint)
      trust_level(db, lenovo, dana).should be_nil
      trust_level(db, mac, dana).should be_nil
    end
  end

  # A counter is an Int64 any signer may choose. At the highest value the
  # next record takes the same value, so the tie rule still settles it.
  it "writes a record at the highest counter when a record already holds it" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
      statement = Burl::Identity::Trust.statement(notebook, mac.fingerprint, dana.fingerprint, "trusted", Int64::MAX)
      db.db.exec "INSERT INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature) " \
                 "VALUES (?, ?, 'trusted', ?, ?)", mac.fingerprint, dana.fingerprint, Int64::MAX, mac.sign(statement)
      trust_level(db, lenovo, dana).should eq("trusted")
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "none")
      trust_level(db, lenovo, dana).should be_nil
    end
  end

  it "counts each record one above the last below the highest counter" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      Burl::Identity::Trust.record!(db.db, mac, dana.fingerprint, "verified")
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "none")
      db.db.query_all("SELECT counter FROM trust_records ORDER BY counter", as: Int64).should eq([1_i64, 2_i64, 3_i64])
    end
  end

  # Paul, REVIEW 2559 item 3: an ended machine's record can lower a level
  # and never raise one. A removal or a lowering it made after the record
  # that would otherwise win still holds once its key is ended.
  it "keeps a removal and a lowering made by a machine whose key is later ended" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      jo = TrustSpecKey.new("jo-laptop")
      trust_record_roots(db, jo)
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      Burl::Identity::Trust.record!(db.db, mac, dana.fingerprint, "none")
      Burl::Identity::Trust.record!(db.db, lenovo, jo.fingerprint, "trusted")
      Burl::Identity::Trust.record!(db.db, mac, jo.fingerprint, "verified")
      Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
      trust_level(db, lenovo, dana).should be_nil
      trust_level(db, lenovo, jo).should eq("verified")
    end
  end

  it "drops a raise an ended machine made, and lets a machine still held add the person again" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      jo = TrustSpecKey.new("jo-laptop")
      trust_record_roots(db, jo)
      Burl::Identity::Trust.record!(db.db, lenovo, jo.fingerprint, "verified")
      Burl::Identity::Trust.record!(db.db, mac, jo.fingerprint, "trusted")
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      Burl::Identity::Trust.record!(db.db, mac, dana.fingerprint, "none")
      Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
      trust_level(db, lenovo, jo).should eq("verified")
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      trust_level(db, lenovo, dana).should eq("trusted")
    end
  end

  it "refuses this machine's own key and a linked machine's" do
    with_trust_home do |db, lenovo, mac, _dana, _line, _path|
      expect_raises(Burl::Identity::Trust::Refused, "that key is this machine's.") do
        Burl::Identity::Trust.record!(db.db, lenovo, lenovo.fingerprint, "trusted")
      end
      expect_raises(Burl::Identity::Trust::Refused, "pauls-mbp is one of your linked machines. Nothing to add.") do
        Burl::Identity::Trust.record!(db.db, lenovo, mac.fingerprint, "trusted")
      end
      db.db.scalar("SELECT count(*) FROM trust_records").as(Int64).should eq(0)
    end
  end

  it "lists the people trusted, with the machine that added each" do
    with_trust_home do |db, lenovo, mac, dana, _line, _path|
      jo = TrustSpecKey.new("jo-laptop")
      trust_record_roots(db, jo)
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      Burl::Identity::Trust.record!(db.db, mac, jo.fingerprint, "verified")
      people = Burl::Identity::Trust.people(db.db, lenovo.fingerprint)
      people.map { |p| {p.name, p.level, p.signer_name} }.should eq([{"dana-mbp", "trusted", "lenovo"}, {"jo-laptop", "verified", "pauls-mbp"}])
    end
  end
end

# The CLI, through a real agent: `burl-backend trust`, as cli-c1-trust draws it.
private def trust_cli(args : Array(String), answer : String? = "yes") : {Int32, String, String}
  saved = Burl::CLI.trust_tty
  Burl::CLI.trust_tty = ->(_prompt : String) : String? { answer }
  stdout, stderr = IO::Memory.new, IO::Memory.new
  begin
    {Burl::CLI.run(args, stdout, stderr), stdout.to_s, stderr.to_s}
  ensure
    Burl::CLI.trust_tty = saved
  end
end

private def trust_pub_line(key : TrustSpecKey) : String
  blob = Burl::SshAgent::Writer.build { |w| w.string(Burl::SshAgent::ED25519); w.string(key.root.public_key) }
  "ssh-ed25519 #{Base64.strict_encode(blob)} #{key.root.name}\n"
end

describe "burl-backend trust (plan 411, cli-c1-trust)" do
  it "adds after the words are confirmed, lists, and removes, each signed with this machine's key" do
    agent = IdentitySpecAgent.new
    begin
      key = agent.keygen("ed25519", "burl_ed25519")
      agent.add(key)
      root = agent.root(key, "lenovo")
      store = agent.store
      store.update! { |config| config.global = root }
      dana = TrustSpecKey.new("dana-mbp")
      saved = Burl::Attribution.identity
      Burl::Attribution.identity = store
      begin
        with_scratch_path do |path|
          Burl::Database.create(path).close
          pub = "#{path}.dana.pub"
          File.write(pub, trust_pub_line(dana))
          name = File.basename(path)

          code, said, err = trust_cli(["trust", path, "add", pub], answer: "no")
          {code, err.strip}.should eq({1, "burl-backend: nothing was added."})
          said.should contain("its words:   #{Burl::Identity::Words.for(dana.fingerprint)}")
          trust_cli(["trust", path, "add", pub], answer: nil)[2].strip.should eq("burl-backend: add needs a terminal to compare the words.")

          code, said, _ = trust_cli(["trust", path, "add", pub])
          code.should eq(0)
          said.lines.last.should eq("trusted dana-mbp in #{name} (signed with lenovo's key)")
          code, said, _ = trust_cli(["trust", path, "list"])
          code.should eq(0)
          said.should match(/\Adana-mbp +SHA256:\S+\.\.\.\S{3} +trusted +added on lenovo\n\z/)

          trust_cli(["trust", path, "remove", "dana-mbp"])[1].strip.should eq("stopped trusting dana-mbp in #{name} (signed with lenovo's key)")
          trust_cli(["trust", path, "list"])[1].should eq("")
          trust_cli(["trust", path, "remove", "dana-mbp"])[2].strip.should eq("burl-backend: no one named dana-mbp is trusted in #{name}.")
          File.delete(pub)
        end
      ensure
        Burl::Attribution.identity = saved
      end
    ensure
      agent.close
    end
  end

  it "refuses with identity off, and with the key not in the agent" do
    agent = IdentitySpecAgent.new
    begin
      key = agent.keygen("ed25519", "burl_ed25519")
      root = agent.root(key, "lenovo")
      dana = TrustSpecKey.new("dana-mbp")
      saved = Burl::Attribution.identity
      begin
        with_scratch_path do |path|
          Burl::Database.create(path).close
          pub = "#{path}.dana.pub"
          File.write(pub, trust_pub_line(dana))
          name = File.basename(path)
          Burl::Attribution.identity = agent.store
          trust_cli(["trust", path, "list"])[2].strip.should eq(
            "burl-backend: identity is off for #{name}. Turn it on in Settings > Identity first.")
          store = agent.store
          store.update! { |config| config.global = root }
          Burl::Attribution.identity = store
          # The key file has a passphrase-free private half, so the store's
          # file fallback would sign; moved aside, only the agent could, and
          # it does not hold the key.
          File.rename(key, "#{key}.aside")
          trust_cli(["trust", path, "add", pub])[2].strip.should eq(
            "burl-backend: lenovo's key is locked in ssh-agent. Run ssh-add, then retry.")
          db = Burl::Database.open(path)
          begin
            db.db.scalar("SELECT count(*) FROM trust_records").as(Int64).should eq(0)
          ensure
            db.close
          end
          File.delete(pub)
        end
      ensure
        Burl::Attribution.identity = saved
      end
    ensure
      agent.close
    end
  end
end
