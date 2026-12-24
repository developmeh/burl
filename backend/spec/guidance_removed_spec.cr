require "./spec_helper"
require "../src/burl/mcp"

# Removing a note's guidance waits for a press, like any other change
# (Paul, REVIEW 2561): until this machine accepts the removal, or a key
# that counts here has signed it, the note blocks every cascade through
# it. lenovo is home, pauls-mbp is linked with it, dana-mbp is another
# person. Keys are raw Ed25519, so no agent is needed. Helpers are
# prefixed `grm_`, since every backend spec shares one binary.

private class GuidanceRemovedKey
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

private def grm_as(machine : GuidanceRemovedKey, &)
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

# A save from the app on `machine`, signed with its key.
private def grm_signed(db : Burl::Database, machine : GuidanceRemovedKey, note : Burl::Note, lines : Array(String)) : Nil
  saved = Burl::Attribution.device_signer
  Burl::Attribution.device_signer = machine
  begin
    writer = Burl::Attribution::Writer.new(machine.root.name, "ui", machine.root.name)
    Burl::Guidance.new(db.db, writer: writer).set(note.id, lines)
  ensure
    Burl::Attribution.device_signer = saved
  end
end

# A save with no key behind it, as a tool run without `--as` makes.
private def grm_unsigned(db : Burl::Database, note : Burl::Note, lines : Array(String)) : Nil
  writer = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
  Burl::Guidance.new(db.db, writer: writer).set(note.id, lines)
end

private def grm_guidance(db : Burl::Database) : Burl::Guidance
  Burl::Guidance.new(db.db, writer: nil)
end

private def grm_cascade(db : Burl::Database, note : Burl::Note) : Burl::Guidance::Cascade
  grm_guidance(db).cascade(note.id)
end

private GRM_NONE = [] of String

# Collection with nothing else holding an earlier version: no history
# point and no note log row, only the live tree.
private def grm_collect(db : Burl::Database) : Nil
  db.db.exec "DELETE FROM note_log"
  db.db.exec "DELETE FROM merkle_roots WHERE name <> ?", Burl::Merkle::LIVE_ROOT
  db.merkle.gc!
end

private def with_grm_home(&)
  lenovo, mac, dana = GuidanceRemovedKey.new("lenovo"), GuidanceRemovedKey.new("pauls-mbp"), GuidanceRemovedKey.new("dana-mbp")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) do |conn|
        {lenovo, mac, dana}.each { |m| Burl::Identity.record_root!(conn, m.root) }
      end
      Burl::Identity::Link.sign_half!(db.db, lenovo, mac.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, mac, lenovo.fingerprint)
      grm_as(lenovo) do
        note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
        yield db, lenovo, note, mac, dana
      end
    ensure
      db.close
    end
  end
end

describe "removing a note's guidance" do
  it "asks for a press when an unsigned writer clears guidance a signature held in force" do
    with_grm_home do |db, lenovo, note|
      child = Burl::Notes.new(db.db, writer: nil).create(note.id, "Lane", body: "")
      grm_signed(db, lenovo, note, ["Lanes never push."])
      grm_cascade(db, child).text.should eq("Lanes never push.")
      grm_unsigned(db, note, GRM_NONE)
      blocked = grm_cascade(db, child).blocked.not_nil!
      {blocked.kind, blocked.note_title, blocked.removed, blocked.guidance_hash}
        .should eq({Burl::Guidance::BlockedKind::Unaccepted, "Work", true, nil})
      grm_cascade(db, child).text.should be_nil
    end
  end

  it "asks for a press when an unsigned writer clears guidance a press held in force" do
    with_grm_home do |db, _lenovo, note|
      grm_unsigned(db, note, ["Lanes never push."])
      grm_guidance(db).accept!(note.id)
      grm_cascade(db, note).text.should eq("Lanes never push.")
      grm_unsigned(db, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_false
    end
  end

  it "reads complete when the guidance cleared was never in force here" do
    with_grm_home do |db, _lenovo, note|
      grm_unsigned(db, note, ["Lanes may push."])
      grm_cascade(db, note).complete?.should be_false
      grm_unsigned(db, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_true
      grm_guidance(db).removed(note.id).should be_nil
      grm_guidance(db).removals_waiting.should be_empty
      grm_guidance(db).accept_removal!(note.id).should be_false
    end
  end

  it "removes the level once the removal is accepted, and waits again for a text signed and cleared after that" do
    with_grm_home do |db, lenovo, note|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      grm_unsigned(db, note, GRM_NONE)
      removed = grm_guidance(db).removed(note.id).not_nil!
      removed.lines.should eq(["Lanes never push."])
      grm_guidance(db).removals_waiting.should eq([note.id])
      grm_guidance(db).accept_removal!(note.id).should be_true
      grm_cascade(db, note).complete?.should be_true
      grm_cascade(db, note).text.should be_nil
      grm_guidance(db).removals_waiting.should be_empty
      grm_guidance(db).removed(note.id).should be_nil

      grm_signed(db, lenovo, note, ["Lanes never merge."])
      grm_unsigned(db, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_false
      grm_guidance(db).removed(note.id).not_nil!.lines.should eq(["Lanes never merge."])
    end
  end

  it "takes a removal signed by a key that counts with no press, and waits for one signed by a key that does not" do
    with_grm_home do |db, lenovo, note, mac, dana|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      grm_signed(db, mac, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_true
      db.db.query_one("SELECT hex(guidance_hash), counter FROM guidance_writes WHERE key_fingerprint = ?",
        mac.fingerprint, as: {String, Int64}).should eq({Burl::GuidanceWrites::REMOVED.upcase, 2_i64})

      grm_signed(db, lenovo, note, ["Lanes never merge."])
      grm_signed(db, dana, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_false
    end
  end

  # A removal signed by a machine that is ended later is not in force by
  # that signature any more, as its text would not be.
  it "waits for a press on a removal whose signer was ended since" do
    with_grm_home do |db, lenovo, note, mac|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      grm_signed(db, mac, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_true
      Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
      grm_cascade(db, note).complete?.should be_false
      grm_guidance(db).removed(note.id).not_nil!.lines.should eq(["Lanes never push."])
      grm_guidance(db).accept_removal!(note.id).should be_true
      grm_cascade(db, note).complete?.should be_true
    end
  end

  it "asks for a press when a text pressed after a signed removal is cleared" do
    with_grm_home do |db, lenovo, note|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      grm_signed(db, lenovo, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_true
      grm_unsigned(db, note, ["Lanes never merge."])
      grm_guidance(db).accept!(note.id)
      grm_cascade(db, note).text.should eq("Lanes never merge.")
      grm_unsigned(db, note, GRM_NONE)
      grm_cascade(db, note).complete?.should be_false
      grm_guidance(db).removed(note.id).not_nil!.lines.should eq(["Lanes never merge."])
    end
  end

  it "names who removed it to a person, and to an agent only when a signature verifies" do
    with_grm_home do |db, lenovo, note, _mac, dana|
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: nil), db)
      read = -> { JSON.parse(tools.call("burl_guidance_read", JSON.parse(%({"id":#{note.id}})))) }
      # A key signed the removal and does not count here.
      grm_signed(db, lenovo, note, ["Lanes never push."])
      grm_signed(db, dana, note, GRM_NONE)
      answer = read.call
      answer["complete"].as_bool.should be_false
      answer["text"]?.should be_nil
      blocked = answer["blocked"]
      {blocked["note_title"].as_s, blocked["kind"].as_s, blocked["guidance_hash"].raw}.should eq({"Work", "unaccepted", nil})
      blocked["reason"].as_s.should eq(%(dana-mbp removed "Work"'s guidance. This machine has not accepted it. Ask the owner to accept it in burl.))
      grm_cascade(db, note).blocked.not_nil!.reason.should eq(%(dana-mbp removed "Work"'s guidance. This machine has not accepted it.))

      # No key: a person reads the name the row holds, an agent does not.
      grm_signed(db, lenovo, note, ["Lanes never merge."])
      db.db.exec "DELETE FROM guidance_writes WHERE key_fingerprint = ?", dana.fingerprint
      grm_unsigned(db, note, GRM_NONE)
      read.call["blocked"]["reason"].as_s.should eq(%(Someone removed "Work"'s guidance. This machine has not accepted it. Ask the owner to accept it in burl.))
      grm_cascade(db, note).blocked.not_nil!.reason
        .should eq(%(burl-mcp on lenovo removed "Work"'s guidance. This machine has not accepted it.))

      # Nobody recorded: lines that went with no writer.
      db.db.exec "DELETE FROM guidance_writes WHERE key_fingerprint = ''"
      grm_cascade(db, note).blocked.not_nil!.reason
        .should eq(%(Someone removed "Work"'s guidance. This machine has not accepted it.))
    end
  end

  it "tells the agent that cleared it that the removal waits" do
    with_grm_home do |db, lenovo, note|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: nil), db)
      saved = Burl::Attribution.process
      Burl::Attribution.process = Burl::Attribution::Writer.new("burl-44", "mcp", "lenovo")
      begin
        wrote = JSON.parse(tools.call("burl_guidance_write", JSON.parse(%({"id":#{note.id},"lines":[]}))))
        wrote["accepted"].as_bool.should be_false
        wrote["reason"].as_s.should eq(%(Someone removed "Work"'s guidance. This machine has not accepted it. Ask the owner to accept it in burl.))
      ensure
        Burl::Attribution.process = saved
      end
    end
  end

  it "keeps the text that was in force through collection, whatever rows arrive for the note" do
    with_grm_home do |db, lenovo, note, _mac, dana|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      # A row by a key that does not count here, above every other.
      other = OpenSSL::Digest.new("SHA256").update("a stranger's text").final
      statement = Burl::GuidanceWrites.statement(Burl::Identity::Link.notebook_of(db.db).not_nil!, note.stable_id,
        other, 9_i64, "dana-mbp", "ui", "dana-mbp", dana.fingerprint)
      db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, counter) " \
                 "VALUES (?, ?, 'dana-mbp', 'ui', 'dana-mbp', ?, ?, 9)", note.stable_id, other, dana.fingerprint, dana.sign(statement)
      grm_unsigned(db, note, GRM_NONE)
      grm_collect(db)
      grm_guidance(db).removed(note.id).not_nil!.lines.should eq(["Lanes never push."])
    end
  end

  it "keeps the text a press held in force through collection" do
    with_grm_home do |db, _lenovo, note|
      grm_unsigned(db, note, ["Lanes never push."])
      grm_guidance(db).accept!(note.id)
      held = grm_guidance(db).object_for(note.id).not_nil!.hash
      grm_unsigned(db, note, GRM_NONE)
      db.db.exec "DELETE FROM guidance_writes"
      grm_collect(db)
      grm_guidance(db).removed(note.id).not_nil!.lines.should eq(["Lanes never push."])
      # The control: with the press gone too, nothing holds the text.
      db.db.exec "DELETE FROM guidance_acceptance"
      grm_collect(db)
      db.merkle.object(held).should be_nil
    end
  end

  it "shows no text, and still takes the press, when the file no longer holds what was in force" do
    with_grm_home do |db, lenovo, note|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      held = grm_guidance(db).object_for(note.id).not_nil!.hash
      grm_unsigned(db, note, GRM_NONE)
      db.db.exec "DELETE FROM objects WHERE hash = ?", Burl::Merkle.bin(held)
      removed = grm_guidance(db).removed(note.id).not_nil!
      removed.lines.should be_nil
      grm_guidance(db).accept_removal!(note.id).should be_true
      grm_cascade(db, note).complete?.should be_true
    end
  end
end

# The drain: a removal travels as a change of the note's guidance, and
# each machine waits or not by what it held.
private def with_grm_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      note = Burl::Notes.new(home.db).create(nil, "Alpha", body: "one")
      Burl::Guidance.new(home.db).set(note.id, ["prefer short sentences", "cite the ticket"])
      Burl::Guidance.new(home.db).accept!(note.id)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path, note
    end
  end
end

private def grm_clear_in_copy(copy_path : String) : Nil
  copy = Burl::Database.open(copy_path)
  begin
    note = Burl::Notes.new(copy.db).all.find { |n| n.title == "Alpha" }.not_nil!
    Burl::Guidance.new(copy.db).set(note.id, GRM_NONE)
    copy.save
  ensure
    copy.close
  end
end

describe "a drain that brings a removal of guidance" do
  it "waits for a press here when the copy cleared guidance this machine had accepted" do
    with_grm_fork do |home, copy_path, note|
      grm_clear_in_copy(copy_path)
      Burl::Notes.new(home.db).rename(note.id, "Alpha renamed")
      home.save
      home.import_from!(copy_path)
      guidance = Burl::Guidance.new(home.db)
      guidance.of(note.id).should be_empty
      guidance.cascade(note.id).complete?.should be_false
      guidance.removed(note.id).not_nil!.lines.should eq(["prefer short sentences", "cite the ticket"])
    end
  end

  it "keeps the line this machine edited when the copy cleared the guidance, as a text nobody accepted" do
    with_grm_fork do |home, copy_path, note|
      grm_clear_in_copy(copy_path)
      guidance = Burl::Guidance.new(home.db)
      guidance.set_line(guidance.of(note.id)[1].stable_id, "cite the ticket URL")
      guidance.accept!(note.id)
      home.save
      home.import_from!(copy_path)
      guidance.of(note.id).map(&.text).should contain("cite the ticket URL")
      blocked = guidance.cascade(note.id).blocked.not_nil!
      {blocked.kind, blocked.removed}.should eq({Burl::Guidance::BlockedKind::Unaccepted, false})
    end
  end
end

describe "a removal's accept this computer did not sign" do
  # A row that says this computer accepted the removal, with no signature
  # of its host key, is no press: the removal still waits.
  it "leaves the removal waiting, where this computer's own press would take it" do
    with_grm_home do |db, lenovo, note|
      grm_signed(db, lenovo, note, ["Lanes never push."])
      grm_unsigned(db, note, GRM_NONE)
      grm_guidance(db).removals_waiting.should eq([note.id])
      removed = Burl::Merkle.bin(Burl::GuidanceWrites::REMOVED)
      db.db.exec "INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, at_counter) VALUES (?, ?, ?, 99)",
        note.stable_id, Burl::DeviceId.current, removed
      grm_guidance(db).removals_waiting.should eq([note.id])
      grm_cascade(db, note).complete?.should be_false
      # The control: the same row, signed by this computer.
      spec_press!(db, note.stable_id, removed, 99_i64)
      grm_guidance(db).removals_waiting.should be_empty
      grm_cascade(db, note).complete?.should be_true
    end
  end
end

describe "the accept of a removal" do
  it "is signed as any press is, and is no press once its signature is gone" do
    with_grm_home do |db, _lenovo, note|
      grm_unsigned(db, note, ["Lanes never push."])
      grm_guidance(db).accept!(note.id)
      grm_unsigned(db, note, GRM_NONE)
      grm_guidance(db).removals_waiting.should eq([note.id])
      grm_guidance(db).accept_removal!(note.id).should be_true
      hash, signature = db.db.query_one("SELECT guidance_hash, signature FROM guidance_acceptance WHERE note_stable_id = ?",
        note.stable_id, as: {Bytes, Bytes?})
      hash.should eq(Burl::Merkle.bin(Burl::GuidanceWrites::REMOVED))
      signature.not_nil!.size.should eq(64)
      grm_guidance(db).press(note.stable_id).not_nil!.hash.should eq(Burl::GuidanceWrites::REMOVED)
      db.db.exec "UPDATE guidance_acceptance SET signature = NULL"
      grm_guidance(db).press(note.stable_id).should be_nil
    end
  end
end
