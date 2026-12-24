require "./spec_helper"
require "../src/burl/mcp"

# Plan 411, REVIEW 2187, slice GUIDE-SIGN: a guidance save records who wrote
# it, signed when it can be, and a signature whose key counts here puts that
# exact text in force without a press. lenovo is home; pauls-mbp is linked
# with it; dana-mbp is another person; burl-coordinator is an agent alias
# lenovo certifies. Keys are raw Ed25519, so no agent is needed. Helpers are
# prefixed `gs_`, since every backend spec shares one binary.

private class GsKey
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
# root, as burl-ui's and burl-mcp's are.
private def gs_as(machine : GsKey, &)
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

private def gs_roots(db : Burl::Database, *machines : GsKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
  end
end

# A note carrying guidance written by nobody (no writer), so each example
# chooses who writes the text it reads.
private def gs_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
end

# `lines` saved as `machine` would save them from the app: a person's
# write, signed by its root.
private def gs_person_write(db : Burl::Database, machine : GsKey, note : Burl::Note, lines : Array(String)) : Nil
  saved = Burl::Attribution.device_signer
  Burl::Attribution.device_signer = machine
  begin
    writer = Burl::Attribution::Writer.new(machine.root.name, "ui", machine.root.name)
    Burl::Guidance.new(db.db, writer: writer).set(note.id, lines)
  ensure
    Burl::Attribution.device_signer = saved
  end
end

private def gs_agent_write(db : Burl::Database, note : Burl::Note, lines : Array(String)) : Nil
  writer = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
  Burl::Guidance.new(db.db, writer: writer).set(note.id, lines)
end

private def gs_hash(db : Burl::Database, note : Burl::Note) : String
  Burl::Guidance.new(db.db, writer: nil).object_for(note.id).not_nil!.hash
end

# `bot`, an alias `certifier` certifies, as `Identity::Alias` records one.
private def gs_alias(db : Burl::Database, certifier : GsKey, bot : GsKey) : Nil
  name = bot.root.name
  certificate = certifier.sign(Burl::Identity::Alias.statement(certifier.fingerprint, bot.root.public_key, name))
  Burl::WriteTransaction.open(db.db) do |conn|
    conn.exec "INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'alias')",
      bot.fingerprint, bot.root.public_key, name
    conn.exec "INSERT INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature) VALUES (?, ?, ?, ?)",
      bot.fingerprint, certifier.fingerprint, name, certificate
  end
end

# A signed row for `bot` over the note's current text, as an agent started
# with `--as` leaves one.
private def gs_alias_write(db : Burl::Database, bot : GsKey, note : Burl::Note, lines : Array(String)) : Nil
  Burl::Guidance.new(db.db, writer: nil).set(note.id, lines)
  hash = Burl::Merkle.bin(gs_hash(db, note))
  statement = Burl::GuidanceWrites.statement(note.stable_id, hash, bot.root.name, "mcp", "lenovo", bot.fingerprint)
  db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature) " \
             "VALUES (?, ?, ?, 'mcp', 'lenovo', ?, ?)", note.stable_id, hash, bot.root.name, bot.fingerprint, bot.sign(statement)
end

private def gs_cascade(db : Burl::Database, note : Burl::Note) : Burl::Guidance::Cascade
  Burl::Guidance.new(db.db, writer: nil).cascade(note.id)
end

private def with_gs_home(&)
  lenovo, mac, dana = GsKey.new("lenovo"), GsKey.new("pauls-mbp"), GsKey.new("dana-mbp")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      gs_roots(db, lenovo, mac, dana)
      Burl::Identity::Link.sign_half!(db.db, lenovo, mac.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, mac, lenovo.fingerprint)
      yield db, lenovo, mac, dana
    ensure
      db.close
    end
  end
end

describe "Burl::GuidanceWrites (plan 411, REVIEW 2187, GUIDE-SIGN)" do
  # Frame guidance-g2-bar-names-writer's unsigned form: an agent with no
  # `--as` is recorded by name, and its text waits for a press.
  it "names an unsigned agent's change and keeps it waiting for a press" do
    with_gs_home do |db, lenovo, _mac, _dana|
      note = gs_note(db)
      gs_agent_write(db, note, ["Never push."])
      row = db.db.query_one("SELECT author, client, key_fingerprint, length(signature) FROM guidance_writes",
        as: {String, String, String, Int64})
      row.should eq({"burl-mcp on lenovo", "mcp", "", 0_i64})
      gs_as(lenovo) do
        result = gs_cascade(db, note)
        result.complete?.should be_false
        result.blocked.not_nil!.reason.should eq(%(burl-mcp on lenovo changed "Work"'s guidance. This machine has not accepted it.))
      end
    end
  end

  # This machine's own signed save is in force at once, and so is a linked
  # machine's (Paul, REVIEW 2187 item 2: your machines count).
  it "puts this machine's and a linked machine's signed text in force without a press" do
    with_gs_home do |db, lenovo, mac, _dana|
      mine, theirs = gs_note(db), gs_note(db)
      gs_person_write(db, lenovo, mine, ["From lenovo."])
      gs_person_write(db, mac, theirs, ["From the Mac."])
      gs_as(lenovo) do
        own = gs_cascade(db, mine)
        own.complete?.should be_true
        own.segments.map { |s| {s.accepted_by, s.signed_by, s.signed_how} }.should eq([{"trust", "lenovo", "yours"}])
        linked = gs_cascade(db, theirs)
        linked.segments.map { |s| {s.accepted_by, s.signed_by, s.signed_how} }.should eq([{"trust", "pauls-mbp", "linked"}])
      end
    end
  end

  # With no identity store (a spec's default, and a reader with identity
  # off) no key counts, so nothing is in force without a press.
  it "counts no signature for a reader with no identity" do
    with_gs_home do |db, lenovo, _mac, _dana|
      note = gs_note(db)
      gs_person_write(db, lenovo, note, ["From lenovo."])
      gs_cascade(db, note).complete?.should be_false
    end
  end

  # The AC's person half: dana-mbp's change waits, named, until lenovo trusts
  # dana-mbp at `trusted`; `verified` grants nothing.
  it "counts a person's signature only once they are trusted" do
    with_gs_home do |db, lenovo, _mac, dana|
      note = gs_note(db)
      gs_person_write(db, dana, note, ["From dana."])
      gs_as(lenovo) do
        gs_cascade(db, note).blocked.not_nil!.reason.should eq(%(dana-mbp changed "Work"'s guidance. This machine has not accepted it.))
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "verified")
        gs_cascade(db, note).complete?.should be_false
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        gs_cascade(db, note).segments.map(&.signed_how).should eq(["trusted"])
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "none")
        gs_cascade(db, note).complete?.should be_false
      end
    end
  end

  # The AC's agent half: the coordinator's edit is in force once its box is
  # ticked; unticked, it waits and the reason names it.
  it "counts a ticked agent's signature, and names an unticked one" do
    with_gs_home do |db, lenovo, _mac, _dana|
      bot = GsKey.new("burl-coordinator")
      gs_alias(db, lenovo, bot)
      note = gs_note(db)
      gs_alias_write(db, bot, note, ["Lanes run --as."])
      gs_as(lenovo) do
        gs_cascade(db, note).blocked.not_nil!.reason.should eq(%(burl-coordinator changed "Work"'s guidance. This machine has not accepted it.))
        Burl::Identity::Trust.record!(db.db, lenovo, bot.fingerprint, "guidance")
        result = gs_cascade(db, note)
        result.segments.map { |s| {s.accepted_by, s.signed_by, s.signed_how} }.should eq([{"trust", "burl-coordinator (lenovo)", "ticked"}])
      end
    end
  end

  # A signature covers one text: a later edit nobody counted blocks again,
  # and a forged signature counts for nothing and names nobody.
  it "blocks a later uncounted edit, and ignores a forged signature" do
    with_gs_home do |db, lenovo, _mac, dana|
      note = gs_note(db)
      gs_person_write(db, lenovo, note, ["v1"])
      gs_person_write(db, dana, note, ["v2"])
      gs_as(lenovo) do
        gs_cascade(db, note).complete?.should be_false
        db.db.exec "UPDATE guidance_writes SET signature = zeroblob(64) WHERE author = 'dana-mbp'"
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        result = gs_cascade(db, note)
        result.complete?.should be_false
        result.blocked.not_nil!.reason.should eq(%(this machine has not accepted "Work"'s guidance))
      end
    end
  end

  # g3: an ended key stops counting, this machine's own included.
  it "stops counting a signature once its key is ended" do
    with_gs_home do |db, lenovo, mac, _dana|
      note = gs_note(db)
      gs_person_write(db, mac, note, ["From the Mac."])
      gs_as(lenovo) do
        gs_cascade(db, note).complete?.should be_true
        Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
        gs_cascade(db, note).complete?.should be_false
      end
      # This machine's own key, ended from the Mac (a stolen laptop):
      # `Link.linked?` never asks about home's own key, so this is the
      # case the explicit check is for.
      own = gs_note(db)
      gs_person_write(db, lenovo, own, ["From lenovo."])
      gs_as(lenovo) do
        gs_cascade(db, own).complete?.should be_true
        db.db.exec "DELETE FROM key_revocations"
        Burl::Identity::Link.revoke_key!(db.db, mac, lenovo.fingerprint)
        gs_cascade(db, own).complete?.should be_false
      end
    end
  end

  # A press still works as it did, and wins over a signature.
  it "reports a press as press" do
    with_gs_home do |db, lenovo, _mac, _dana|
      note = gs_note(db)
      gs_person_write(db, lenovo, note, ["From lenovo."])
      Burl::Guidance.new(db.db, writer: nil).accept!(note.id)
      gs_as(lenovo) { gs_cascade(db, note).segments.map(&.accepted_by).should eq(["press"]) }
    end
  end

  # The offline half of the AC: pauls-mbp's copy blocks until a file
  # carrying the signature arrives, and is in force after the drain.
  it "travels in a drain, and counts on the other machine once it arrives" do
    with_gs_home do |db, lenovo, mac, _dana|
      note = gs_note(db)
      Burl::Guidance.new(db.db, writer: nil).set(note.id, ["Base."])
      with_scratch_path do |copy_path|
        db.db.exec "VACUUM INTO ?", copy_path
        gs_person_write(db, lenovo, note, ["Signed on lenovo."])
        copy = Burl::Database.open(copy_path)
        begin
          gs_as(mac) do
            gs_cascade(copy, note).complete?.should be_false
            db.save
            Burl::Import.apply!(copy, db.path, "gs-copy-device")
            gs_cascade(copy, note).segments.map { |s| {s.signed_by, s.signed_how} }.should eq([{"lenovo", "linked"}])
          end
        ensure
          copy.close
        end
      end
    end
  end

  # Frame mcp-m1-lane-view: a lane reads why each level is in force, and
  # that its own unsigned write is not.
  it "tells a lane over MCP why guidance is in force, and that its own unsigned write is not" do
    with_gs_home do |db, lenovo, _mac, _dana|
      note = gs_note(db)
      gs_person_write(db, lenovo, note, ["From lenovo."])
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: nil), db)
      gs_as(lenovo) do
        read = JSON.parse(tools.call("burl_guidance_read", JSON.parse(%({"id":#{note.id}}))))
        read["complete"].as_bool.should be_true
        level = read["levels"][0]
        {level["accepted_by"].as_s, level["signed_by"].as_s}.should eq({"trust", "lenovo"})

        saved = Burl::Attribution.process
        Burl::Attribution.process = Burl::Attribution::Writer.new("burl-44", "mcp", "lenovo")
        begin
          wrote = JSON.parse(tools.call("burl_guidance_write", JSON.parse(%({"id":#{note.id},"lines":["From burl-44."]}))))
          wrote["accepted"].as_bool.should be_false
          wrote["reason"].as_s.should eq(%(this machine has not accepted "Work"'s guidance. Ask the owner to accept it in burl.))
        ensure
          Burl::Attribution.process = saved
        end
      end
    end
  end

  # The sentence an agent reads names a writer only when a signature that
  # verifies does (Paul, 2026-12-13). A person still reads an unsigned
  # name, as the claim it is.
  it "names a writer to an agent only when a signature verifies" do
    with_gs_home do |db, lenovo, _mac, dana|
      signed, unsigned = gs_note(db), gs_note(db)
      gs_person_write(db, dana, signed, ["From dana."])
      db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, at) " \
                 "VALUES (?, ?, 'someone else', 'mcp', 'elsewhere', '2099-01-01T00:00:00.000Z')",
        signed.stable_id, Burl::Merkle.bin(gs_hash(db, signed))
      gs_agent_write(db, unsigned, ["Never push."])
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: nil), db)
      gs_as(lenovo) do
        read = JSON.parse(tools.call("burl_guidance_read", JSON.parse(%({"id":#{signed.id}}))))
        read["blocked"]["reason"].as_s.should eq(%(dana-mbp changed "Work"'s guidance. This machine has not accepted it. Ask the owner to accept it in burl.))
        read = JSON.parse(tools.call("burl_guidance_read", JSON.parse(%({"id":#{unsigned.id}}))))
        read["blocked"]["reason"].as_s.should eq(%(this machine has not accepted "Work"'s guidance. Ask the owner to accept it in burl.))
        gs_cascade(db, unsigned).blocked.not_nil!.reason
          .should eq(%(burl-mcp on lenovo changed "Work"'s guidance. This machine has not accepted it.))
      end
    end
  end

  # The name is drawn as a machine's is, and the latest row is the last to
  # reach this file.
  it "shows a person an unsigned writer's name as a machine's name is shown, from the row that arrived last" do
    with_gs_home do |db, lenovo, _mac, _dana|
      note = gs_note(db)
      gs_agent_write(db, note, ["Never push."])
      hash = Burl::Merkle.bin(gs_hash(db, note))
      db.db.exec "DELETE FROM guidance_writes"
      insert = "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, at) VALUES (?, ?, ?, 'mcp', 'elsewhere', ?)"
      db.db.exec insert, note.stable_id, hash, "first\nname" + "x" * 100, "2099-01-01T00:00:00.000Z"
      gs_as(lenovo) do
        gs_cascade(db, note).blocked.not_nil!.reason
          .should eq(%(first name#{"x" * 53}… changed "Work"'s guidance. This machine has not accepted it.))
        db.db.exec insert, note.stable_id, hash, "second name", "2001-01-01T00:00:00.000Z"
        gs_cascade(db, note).blocked.not_nil!.reason
          .should eq(%(second name changed "Work"'s guidance. This machine has not accepted it.))
      end
    end
  end

  # burl-mcp reads the identity store with or without `--as` (GUIDE-SIGN),
  # so a lane can tell whose signature counts. Without `--as` that store
  # must never reach a key: no root signer asked, no alias key minted or
  # read. Both guidance and a body are written, as an agent would.
  it "never reaches a key for burl-mcp without --as, though it reads the store" do
    with_gs_home do |db, lenovo, _mac, _dana|
      with_scratch_path("") do |dir|
        Dir.mkdir_p(dir)
        store = GsSpyStore.new(dir)
        root = lenovo.root
        store.update! { |config| config.global = root }
        before = Dir.children(dir).sort
        saved_identity, saved_process = Burl::Attribution.identity, Burl::Attribution.process
        Burl::Attribution.identity = store
        Burl::Attribution.process = Burl::Attribution.agent(nil)
        begin
          note = Burl::Notes.new(db.db).create(nil, "Agent", body: "a line")
          Burl::Guidance.new(db.db).set(note.id, ["Agent guidance."])
        ensure
          Burl::Attribution.identity, Burl::Attribution.process = saved_identity, saved_process
        end
        store.asked.should eq(0)
        Dir.children(dir).sort.should eq(before)
        db.db.scalar("SELECT count(*) FROM guidance_writes WHERE key_fingerprint <> ''").as(Int64).should eq(0)
        db.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64).should eq(1)
      end
    end
  end

  # A fork of a subtree carries the guidance writers of its own notes only:
  # it was never sent the rest, so it is not told who signed them. A fork
  # made from home as it is still reads unchanged (`Fork::Fresh`).
  it "carries only the forked notes' guidance writers into a fork" do
    with_gs_home do |db, lenovo, _mac, _dana|
      plan = gs_note(db)
      inside = Burl::Notes.new(db.db, writer: nil).create(plan.id, "Inside", body: "x")
      outside = gs_note(db)
      gs_person_write(db, lenovo, inside, ["Inside rule."])
      gs_person_write(db, lenovo, outside, ["Outside rule."])
      with_scratch_path do |path|
        Burl::Fork.write!(db, plan.id, path)
        fork = Burl::Database.open(path)
        begin
          fork.db.query_all("SELECT note_stable_id FROM guidance_writes", as: String).should eq([inside.stable_id])
          Burl::Fork::Fresh.of_copy(fork).should eq(Burl::Fork::Fresh.of_home(db, plan.id))
        ensure
          fork.close
        end
      end
    end
  end
end

# A store that counts every time a key is asked for: the one way a root key
# is reached (`Store#signer`).
private class GsSpyStore < Burl::Identity::Store
  getter asked = 0

  def signer(root : Burl::Identity::Root) : Burl::Identity::Signs
    @asked += 1
    super
  end
end
