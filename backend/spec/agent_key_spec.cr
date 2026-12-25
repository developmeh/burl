require "./spec_helper"

# Which key is an agent's (`Identity::Agent`): a key with a certificate
# that verifies, signed by this computer or by one linked with it now.
# lenovo is home; studio-mac and laptop-2 are linked with it; Dana and Sam
# are other people; stranger is a computer nobody here is linked with.
# Each signs with a raw Ed25519 key, as a key file would. Helpers are
# prefixed `Agk`/`agk_`: every backend spec shares one binary.

private class AgkKey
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

AGK_SOURCE = "a shader's source, as its writer signed it"

# Runs the block reading as `machine` for every file.
private def agk_as(machine : AgkKey, &)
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

private def agk_roots(db : Burl::Database, *machines : AgkKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
  end
end

private def agk_link(db : Burl::Database, a : AgkKey, b : AgkKey) : Nil
  agk_roots(db, a, b)
  Burl::Identity::Link.sign_half!(db.db, a, b.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, b, a.fingerprint)
end

# A row that calls `key` an agent's, as any copy can bring one.
private def agk_row(db : Burl::Database, key : AgkKey, name : String) : Nil
  db.db.exec("INSERT OR IGNORE INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
    key.fingerprint, key.root.public_key, name)
end

# `certifier`'s certificate that `key` is its agent `name`, with the row.
private def agk_certify(db : Burl::Database, certifier : AgkKey, key : AgkKey, name : String) : Nil
  agk_row(db, key, name)
  signature = certifier.sign(Burl::Identity::Alias.statement(certifier.fingerprint, key.root.public_key, name))
  db.db.exec(<<-SQL, key.fingerprint, certifier.fingerprint, name, signature)
    INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
    VALUES (?, ?, ?, ?)
    SQL
end

# A trust record as its signer's burl would sign it, written whatever
# this file says of the subject.
private def agk_record(db : Burl::Database, signer : AgkKey, subject : AgkKey, level : String, counter : Int64) : Nil
  notebook = Burl::Identity::Link.notebook_of(db.db).not_nil!
  signature = signer.sign(Burl::Identity::Trust.statement(notebook, signer.fingerprint, subject.fingerprint, level, counter))
  db.db.exec(<<-SQL, signer.fingerprint, subject.fingerprint, level, counter, signature)
    INSERT INTO trust_records (signer_fingerprint, subject_fingerprint, level, counter, signature)
    VALUES (?, ?, ?, ?, ?)
    SQL
end

# `key`'s signature over the shader source, as a save by it leaves one.
private def agk_shader(db : Burl::Database, key : AgkKey) : Nil
  hash = Burl::ShaderWrites.hash_of(AGK_SOURCE)
  statement = Burl::ShaderWrites.statement(hash, key.root.name, "ui", key.root.name, key.fingerprint)
  db.db.exec "INSERT INTO shader_writes (source_hash, author, client, host, key_fingerprint, signature) " \
             "VALUES (?, ?, 'ui', ?, ?, ?)", hash, key.root.name, key.root.name, key.fingerprint, key.sign(statement)
end

private def agk_draws(db : Burl::Database) : String?
  Burl::ShaderWrites.in_force(db.db, AGK_SOURCE).try(&.how)
end

# A note whose guidance `bot` wrote and signed, as an agent started with
# `--as` leaves it. Answers the note and the guidance's hash.
private def agk_guidance(db : Burl::Database, bot : AgkKey) : {Burl::Note, String}
  note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
  guidance = Burl::Guidance.new(db.db, writer: nil)
  guidance.set(note.id, ["Lanes run --as."])
  hex = guidance.object_for(note.id).not_nil!.hash
  hash = Burl::Merkle.bin(hex)
  statement = Burl::GuidanceWrites.statement(note.stable_id, hash, bot.root.name, "mcp", "lenovo", bot.fingerprint)
  db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature) " \
             "VALUES (?, ?, ?, 'mcp', 'lenovo', ?, ?)", note.stable_id, hash, bot.root.name, bot.fingerprint, bot.sign(statement)
  {note, hex}
end

private def agk_counts(db : Burl::Database, note : Burl::Note, hex : String) : String?
  Burl::GuidanceWrites.in_force(db.db, note.stable_id, hex).try(&.how)
end

private def agk_level(db : Burl::Database, home : AgkKey, subject : AgkKey) : String?
  Burl::Identity::Trust.level_of(db.db, subject.fingerprint, home.fingerprint)
end

private def agk_agent?(db : Burl::Database, home : AgkKey, key : AgkKey) : Bool
  Burl::Identity::Agent.agent?(db.db, key.fingerprint, home.fingerprint)
end

# lenovo's file with studio-mac linked. Yields the file and the two.
private def agk_home(&)
  lenovo, studio = AgkKey.new("lenovo"), AgkKey.new("studio-mac")
  with_test_db do |db|
    agk_link(db, lenovo, studio)
    yield db, lenovo, studio
  end
end

describe Burl::Identity::Agent do
  it "leaves a person addable as trusted when a row calls their key an agent's" do
    agk_home do |db, lenovo, _studio|
      dana, bot = AgkKey.new("Dana"), AgkKey.new("lane-a")
      agk_roots(db, dana)
      agk_row(db, dana, "lane-d")
      agk_as(lenovo) do
        agk_agent?(db, lenovo, dana).should be_false
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        agk_level(db, lenovo, dana).should eq("trusted")
        agk_shader(db, dana)
        agk_draws(db).should eq("trusted")
        # The control: an agent this computer certified takes no person's level.
        agk_certify(db, lenovo, bot, "lane-a")
        agk_agent?(db, lenovo, bot).should be_true
        expect_raises(ArgumentError, "is not a level for this key") do
          Burl::Identity::Trust.record!(db.db, lenovo, bot.fingerprint, "trusted")
        end
      end
    end
  end

  it "keeps this computer's shaders and a linked computer's drawing, whatever calls their keys an agent's" do
    stranger = AgkKey.new("stranger")
    {true, false}.each do |own|
      agk_home do |db, lenovo, studio|
        writer = own ? lenovo : studio
        agk_roots(db, stranger)
        agk_row(db, writer, "lane-x")
        agk_certify(db, stranger, writer, "lane-x")
        # A certificate by one of your own computers changes nothing either.
        agk_certify(db, own ? studio : lenovo, writer, "lane-y")
        agk_shader(db, writer)
        agk_as(lenovo) do
          agk_agent?(db, lenovo, writer).should be_false
          agk_draws(db).should eq(own ? "yours" : "linked")
        end
      end
    end
  end

  it "changes nothing for a person whose key a stranger, an ended computer or a verified person certifies" do
    {"stranger", "ended", "verified"}.each do |who|
      agk_home do |db, lenovo, studio|
        dana, other = AgkKey.new("Dana"), AgkKey.new(who)
        agk_roots(db, dana, other)
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        case who
        when "ended"
          agk_link(db, lenovo, other)
          agk_link(db, studio, other)
          Burl::Identity::Link.revoke_key!(db.db, studio, other.fingerprint)
        when "verified"
          Burl::Identity::Trust.record!(db.db, lenovo, other.fingerprint, "verified")
        end
        agk_certify(db, other, dana, "lane-d")
        agk_shader(db, dana)
        agk_as(lenovo) do
          agk_agent?(db, lenovo, dana).should be_false
          agk_level(db, lenovo, dana).should eq("trusted")
          agk_draws(db).should eq("trusted")
          Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "verified")
          Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
          agk_level(db, lenovo, dana).should eq("trusted")
        end
      end
    end
  end

  it "stops counting a ticked agent's guidance when the computer that certified it is ended" do
    agk_home do |db, lenovo, studio|
      laptop, bot = AgkKey.new("laptop-2"), AgkKey.new("lane-a")
      agk_link(db, lenovo, laptop)
      agk_link(db, laptop, studio)
      agk_certify(db, studio, bot, "lane-a")
      note, hex = agk_guidance(db, bot)
      agk_as(lenovo) do
        agk_counts(db, note, hex).should be_nil
        Burl::Identity::Trust.record!(db.db, lenovo, bot.fingerprint, "guidance")
        agk_level(db, lenovo, bot).should eq("guidance")
        agk_counts(db, note, hex).should eq("ticked")
        Burl::Identity::Link.revoke_key!(db.db, laptop, studio.fingerprint)
        agk_agent?(db, lenovo, bot).should be_false
        agk_level(db, lenovo, bot).should be_nil
        agk_counts(db, note, hex).should be_nil
      end
    end
  end

  it "says so in the report of the copy that brings the end" do
    agk_home do |home, lenovo, studio|
      laptop, bot = AgkKey.new("laptop-2"), AgkKey.new("lane-a")
      agk_link(home, lenovo, laptop)
      agk_link(home, laptop, studio)
      agk_certify(home, studio, bot, "lane-a")
      plan = Burl::Notes.new(home.db).create(nil, "Plan", body: "plan line")
      agk_as(lenovo) do
        Burl::Identity::Trust.record!(home.db, lenovo, bot.fingerprint, "guidance")
        home.save
        with_scratch_path do |path|
          Burl::Fork.write!(home, plan.id, path)
          fork = Burl::Database.open(path)
          begin
            Burl::Identity::Link.revoke_key!(fork.db, laptop, studio.fingerprint)
            fork.save
          ensure
            fork.close
          end
          home.import_report(path).identity_trust.map(&.row_text).should eq([
            "lane-a (agent): its guidance stops counting, studio-mac's key ended",
          ])
          agk_level(home, lenovo, bot).should eq("guidance")
          home.import_from!(path)
          agk_level(home, lenovo, bot).should be_nil
        end
      end
    end
  end

  it "names an end only when no computer of yours certifies the agent any more" do
    agk_home do |home, lenovo, studio|
      laptop, bot = AgkKey.new("laptop-2"), AgkKey.new("lane-a")
      agk_link(home, lenovo, laptop)
      agk_link(home, laptop, studio)
      agk_certify(home, studio, bot, "lane-a")
      agk_certify(home, laptop, bot, "lane-a")
      plan = Burl::Notes.new(home.db).create(nil, "Plan", body: "plan line")
      agk_as(lenovo) do
        Burl::Identity::Trust.record!(home.db, lenovo, bot.fingerprint, "guidance")
        Burl::Identity::Link.revoke_key!(home.db, laptop, studio.fingerprint)
        agk_level(home, lenovo, bot).should eq("guidance")
        home.save
        # A record takes the tick away while laptop-2 still certifies the
        # key: the row names who set it.
        with_scratch_path do |path|
          Burl::Fork.write!(home, plan.id, path)
          fork = Burl::Database.open(path)
          begin
            Burl::Identity::Trust.record!(fork.db, laptop, bot.fingerprint, "none")
            fork.save
          ensure
            fork.close
          end
          home.import_report(path).identity_trust.map(&.row_text).should eq([
            "lane-a (agent): its guidance stops counting, by laptop-2",
          ])
        end
        # The control: laptop-2's key ends, and no computer of yours
        # certifies the key after that.
        with_scratch_path do |path|
          Burl::Fork.write!(home, plan.id, path)
          fork = Burl::Database.open(path)
          begin
            Burl::Identity::Link.revoke_key!(fork.db, lenovo, laptop.fingerprint)
            fork.save
          ensure
            fork.close
          end
          home.import_report(path).identity_trust.map(&.row_text).should eq([
            "lane-a (agent): its guidance stops counting, laptop-2's key ended",
          ])
        end
        agk_level(home, lenovo, bot).should eq("guidance")
      end
    end
  end

  it "still counts an agent two of your computers certified when one of them is ended" do
    agk_home do |db, lenovo, studio|
      laptop, bot = AgkKey.new("laptop-2"), AgkKey.new("lane-a")
      agk_link(db, lenovo, laptop)
      agk_link(db, laptop, studio)
      agk_certify(db, studio, bot, "lane-a")
      agk_certify(db, laptop, bot, "lane-a")
      note, hex = agk_guidance(db, bot)
      agk_as(lenovo) do
        Burl::Identity::Trust.record!(db.db, lenovo, bot.fingerprint, "guidance")
        Burl::Identity::Link.revoke_key!(db.db, laptop, studio.fingerprint)
        agk_agent?(db, lenovo, bot).should be_true
        agk_counts(db, note, hex).should eq("ticked")
      end
    end
  end

  it "gives an agent's key with no certificate neither its tick nor shaders" do
    agk_home do |db, lenovo, _studio|
      bot = AgkKey.new("lane-a")
      agk_row(db, bot, "lane-a")
      agk_record(db, lenovo, bot, "guidance", 1_i64)
      agk_shader(db, bot)
      note, hex = agk_guidance(db, bot)
      agk_as(lenovo) do
        agk_level(db, lenovo, bot).should be_nil
        agk_counts(db, note, hex).should be_nil
        agk_draws(db).should be_nil
        # The control: with this computer's certificate the tick counts, and
        # its shaders still do not draw.
        agk_certify(db, lenovo, bot, "lane-a")
        agk_level(db, lenovo, bot).should eq("guidance")
        agk_counts(db, note, hex).should eq("ticked")
        agk_draws(db).should be_nil
      end
    end
  end

  it "takes no certificate whose signature does not verify" do
    agk_home do |db, lenovo, _studio|
      bot = AgkKey.new("lane-a")
      agk_row(db, bot, "lane-a")
      db.db.exec(<<-SQL, bot.fingerprint, lenovo.fingerprint, Bytes.new(64, 7_u8))
        INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
        VALUES (?, ?, 'lane-a', ?)
        SQL
      agk_as(lenovo) do
        agk_agent?(db, lenovo, bot).should be_false
        agk_certify(db, lenovo, bot, "lane-a")
        agk_agent?(db, lenovo, bot).should be_true
      end
    end
  end
end
