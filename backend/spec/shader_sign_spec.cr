require "./spec_helper"

# Plan 411, REVIEW 2247, slice SHADER-TRUST: a shader save records who wrote
# the source, signed when it can be, and a signature whose key counts here
# lets that exact source draw without the offer. lenovo is home; pauls-mbp
# is linked with it; dana-mbp is another person; burl-coordinator is an
# agent alias lenovo certifies. Keys are raw Ed25519, so no agent is needed.
# Helpers are prefixed `ss_`, since every backend spec shares one binary.

private FIRE  = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(1.0, 0.4, 0.0, 1.0); }\n"
private DRIFT = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(0.2); }\n"

private class SsKey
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

# Reads as `machine`: an identity store whose choice for every file is its
# root, as burl-ui's is.
private def ss_as(machine : SsKey, &)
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

private def ss_roots(db : Burl::Database, *machines : SsKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
  end
end

# `source` saved as `name` by `machine` from the app: a person's write,
# signed by its root.
private def ss_person_write(db : Burl::Database, machine : SsKey, name : String, source : String) : Nil
  saved = Burl::Attribution.device_signer
  Burl::Attribution.device_signer = machine
  begin
    writer = Burl::Attribution::Writer.new(machine.root.name, "ui", machine.root.name)
    shaders = Burl::Shaders.new(db.db, writer)
    shaders.create(name, source) unless shaders.set_source(name, source)
  ensure
    Burl::Attribution.device_signer = saved
  end
end

# `bot`, an alias `certifier` certifies, as `Identity::Alias` records one.
private def ss_alias(db : Burl::Database, certifier : SsKey, bot : SsKey) : Nil
  name = bot.root.name
  certificate = certifier.sign(Burl::Identity::Alias.statement(certifier.fingerprint, bot.root.public_key, name))
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
      bot.fingerprint, bot.root.public_key, name
    conn.exec "INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature) VALUES (?, ?, ?, ?)",
      bot.fingerprint, certifier.fingerprint, name, certificate
  end
end

# A signed row for `bot` over `source`, as an agent started with `--as`
# leaves one.
private def ss_alias_write(db : Burl::Database, bot : SsKey, name : String, source : String) : Nil
  Burl::Shaders.new(db.db, nil).create(name, source)
  hash = Burl::ShaderWrites.hash_of(source)
  statement = Burl::ShaderWrites.statement(hash, bot.root.name, "mcp", "lenovo", bot.fingerprint)
  db.db.exec "INSERT INTO shader_writes (source_hash, author, client, host, key_fingerprint, signature) " \
             "VALUES (?, ?, 'mcp', 'lenovo', ?, ?)", hash, bot.root.name, bot.fingerprint, bot.sign(statement)
end

private def ss_how(db : Burl::Database, source : String) : String?
  Burl::ShaderWrites.in_force(db.db, source).try(&.how)
end

private def with_ss_home(&)
  lenovo, mac, dana = SsKey.new("lenovo"), SsKey.new("pauls-mbp"), SsKey.new("dana-mbp")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      ss_roots(db, lenovo, mac, dana)
      Burl::Identity::Link.sign_half!(db.db, lenovo, mac.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, mac, lenovo.fingerprint)
      yield db, lenovo, mac, dana
    ensure
      db.close
    end
  end
end

private def ss_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

describe "Burl::ShaderWrites (plan 411, REVIEW 2247, SHADER-TRUST)" do
  it "records an agent's write with no --as unsigned, and lets nothing draw by it" do
    with_ss_home do |db, lenovo, _mac, _dana|
      Burl::Shaders.new(db.db, Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")).create("fire", FIRE)
      row = db.db.query_one("SELECT author, client, key_fingerprint, length(signature) FROM shader_writes",
        as: {String, String, String, Int64})
      row.should eq({"burl-mcp on lenovo", "mcp", "", 0_i64})
      ss_as(lenovo) do
        ss_how(db, FIRE).should be_nil
        # An unsigned name proves nothing, so the strip names nobody.
        Burl::ShaderWrites.writer_name(db.db, FIRE).should be_nil
      end
    end
  end

  it "lets this machine's and a linked machine's signed source draw" do
    with_ss_home do |db, lenovo, mac, _dana|
      ss_person_write(db, lenovo, "fire", FIRE)
      ss_as(lenovo) { ss_how(db, FIRE).should eq("yours") }
      ss_as(mac) { ss_how(db, FIRE).should eq("linked") }
    end
  end

  it "counts no signature for a reader with no identity" do
    with_ss_home do |db, lenovo, _mac, _dana|
      ss_person_write(db, lenovo, "fire", FIRE)
      ss_how(db, FIRE).should be_nil
    end
  end

  # Item 1's frame: dana-mbp signed fire. Verified names dana-mbp and does
  # not count; trusted counts; lowering to none stops it at once.
  it "counts a person's signature only at trusted, and names them at verified" do
    with_ss_home do |db, lenovo, _mac, dana|
      ss_person_write(db, dana, "fire", FIRE)
      ss_as(lenovo) do
        ss_how(db, FIRE).should be_nil
        Burl::ShaderWrites.writer_name(db.db, FIRE).should eq("dana-mbp")
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "verified")
        ss_how(db, FIRE).should be_nil
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        Burl::ShaderWrites.in_force(db.db, FIRE).should eq(Burl::ShaderWrites::Signed.new("dana-mbp", dana.fingerprint, "trusted"))
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "none")
        ss_how(db, FIRE).should be_nil
      end
    end
  end

  # Item 5: an agent's shader always asks, its tick at guidance or not.
  it "never counts an agent alias's signature, ticked or not, and names it" do
    with_ss_home do |db, lenovo, _mac, _dana|
      bot = SsKey.new("burl-coordinator")
      ss_alias(db, lenovo, bot)
      ss_alias_write(db, bot, "fire", FIRE)
      ss_as(lenovo) do
        ss_how(db, FIRE).should be_nil
        Burl::Identity::Trust.record!(db.db, lenovo, bot.fingerprint, "guidance")
        ss_how(db, FIRE).should be_nil
        Burl::ShaderWrites.writer_name(db.db, FIRE).should eq("burl-coordinator (lenovo)")
        # The dialog refuses to trust an alias at trusted, but a record that
        # says so, validly signed by lenovo, can arrive another way. The
        # alias still does not count (`rule:shaderalias`).
        notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
        statement = Burl::Identity::Trust.statement(notebook, lenovo.fingerprint, bot.fingerprint, "trusted", 2_i64)
        db.db.exec "INSERT INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature) " \
                   "VALUES (?, ?, 'trusted', 2, ?)", lenovo.fingerprint, bot.fingerprint, lenovo.sign(statement)
        Burl::Identity::Trust.level_of(db.db, bot.fingerprint, lenovo.fingerprint).should eq("trusted")
        ss_how(db, FIRE).should be_nil
      end
    end
  end

  it "waits again once anyone uncounted changes the source, and ignores a forged signature" do
    with_ss_home do |db, lenovo, _mac, dana|
      ss_person_write(db, dana, "fire", FIRE)
      edited = FIRE.sub("0.4", "0.9")
      Burl::Shaders.new(db.db, Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")).set_source("fire", edited)
      # dana-mbp's key over the edited bytes, under a statement for another author.
      hash = Burl::ShaderWrites.hash_of(edited)
      forged = dana.sign(Burl::ShaderWrites.statement(hash, "someone", "ui", "dana-mbp", dana.fingerprint))
      db.db.exec "INSERT INTO shader_writes (source_hash, author, client, host, key_fingerprint, signature) " \
                 "VALUES (?, 'dana-mbp', 'ui', 'dana-mbp', ?, ?)", hash, dana.fingerprint, forged
      ss_as(lenovo) do
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        ss_how(db, FIRE).should eq("trusted")
        ss_how(db, edited).should be_nil
        Burl::ShaderWrites.writer_name(db.db, edited).should be_nil
      end
    end
  end

  it "stops counting a signature once its key is ended" do
    with_ss_home do |db, lenovo, mac, _dana|
      ss_person_write(db, mac, "fire", FIRE)
      ss_as(lenovo) do
        ss_how(db, FIRE).should eq("linked")
        Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
        ss_how(db, FIRE).should be_nil
      end
    end
  end

  it "rolls the shader back when the signature is refused" do
    with_ss_home do |db, lenovo, _mac, _dana|
      saved = Burl::Attribution.device_signer
      Burl::Attribution.device_signer = SsRefusing.new(lenovo.root)
      begin
        writer = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
        expect_raises(Burl::Identity::SignRefused) { Burl::Shaders.new(db.db, writer).create("fire", FIRE) }
      ensure
        Burl::Attribution.device_signer = saved
      end
      Burl::Shaders.new(db.db).exists?("fire").should be_false
      db.db.scalar("SELECT COUNT(*) FROM shader_writes").should eq(0)
    end
  end
end

describe "Burl::ShaderWrites travel (plan 411, REVIEW 2247, SHADER-TRUST)" do
  # The offline half of the AC: a whole-file copy carries the rows, so a
  # linked machine reading it draws lenovo's shader with no offer.
  it "travels in a whole file" do
    with_ss_home do |db, lenovo, mac, _dana|
      ss_person_write(db, lenovo, "fire", FIRE)
      with_scratch_path do |copy_path|
        db.db.exec "VACUUM INTO ?", copy_path
        ss_open(copy_path) do |copy|
          ss_as(mac) { ss_how(copy, FIRE).should eq("linked") }
        end
      end
    end
  end

  # A fork carries the rows for the shaders it is given, and none for code
  # it is not; a fork made from home as it is still reads unchanged.
  it "travels in a fork, only for the shaders the fork holds" do
    with_ss_home do |db, lenovo, _mac, dana|
      plan = Burl::Notes.new(db.db, writer: nil).create(nil, "Plan", body: "x")
      ss_person_write(db, dana, "fire", FIRE)
      # A row about code home no longer holds: written, then replaced.
      ss_person_write(db, lenovo, "drift", DRIFT.sub("0.2", "0.9"))
      ss_person_write(db, lenovo, "drift", DRIFT)
      ss_as(lenovo) { Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted") }
      with_scratch_path do |path|
        Burl::Fork.write!(db, plan.id, path)
        ss_open(path) do |fork|
          held = [FIRE, DRIFT].map { |s| Burl::Shader.content_hash_of(s) }.sort!
          fork.db.query_all("SELECT DISTINCT lower(hex(source_hash)) FROM shader_writes", as: String).sort.should eq(held)
          ss_as(lenovo) { ss_how(fork, FIRE).should eq("trusted") }
          Burl::Fork::Fresh.of_copy(fork).should eq(Burl::Fork::Fresh.of_home(db, plan.id))
        end
      end
    end
  end

  # FORKDECOR's drain: dana-mbp edits fire in the fork and signs it; home,
  # trusting dana-mbp, draws the edit once the drain brings both the source
  # and its row. A source changed on the far side by no one who signs is
  # new code, and waits.
  it "travels home in the fork's drain, and a source tampered with there waits" do
    with_ss_home do |db, lenovo, _mac, dana|
      plan = Burl::Notes.new(db.db, writer: nil).create(nil, "Plan", body: "x")
      ss_person_write(db, lenovo, "fire", FIRE)
      ss_person_write(db, lenovo, "drift", DRIFT)
      ss_as(lenovo) { Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted") }
      db.save
      edited = FIRE.sub("0.4", "0.6")
      tampered = DRIFT.sub("0.2", "0.3")
      with_scratch_path do |path|
        Burl::Fork.write!(db, plan.id, path)
        ss_open(path) do |fork|
          ss_person_write(fork, dana, "fire", edited)
          fork.db.exec "UPDATE shaders SET source = ? WHERE name = 'drift'", tampered
          fork.save
        end
        ss_as(lenovo) do
          ss_how(db, edited).should be_nil
          Burl::Import.apply!(db, path, "ss-fork-device")
          Burl::Shaders.new(db.db).find("fire").not_nil!.source.should eq(edited)
          ss_how(db, edited).should eq("trusted")
          Burl::Shaders.new(db.db).find("drift").not_nil!.source.should eq(tampered)
          ss_how(db, tampered).should be_nil
        end
      end
    end
  end
end

# A signer that refuses, as ssh-agent does when a person says no.
private class SsRefusing
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(@root : Burl::Identity::Root)
  end

  def sign(statement : Bytes) : Bytes
    raise Burl::Identity::SignRefused.new("the key's agent said no")
  end
end
