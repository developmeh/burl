require "./spec_helper"

# Which signed write of a note's guidance puts its text in force: the
# latest one, by the count each signed write carries (Paul, REVIEW 2559
# item 7). lenovo is home. Keys are raw Ed25519, so no agent is needed.
# Helpers are prefixed `glatest_`, since every backend spec shares one
# binary.

private class GuidanceLatestKey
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

# Runs the block as `machine`: its root is this machine's identity.
private def glatest_as(machine : GuidanceLatestKey, &)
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
private def glatest_signed_write(db : Burl::Database, machine : GuidanceLatestKey, note : Burl::Note, lines : Array(String)) : Nil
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
private def glatest_unsigned_write(db : Burl::Database, note : Burl::Note, lines : Array(String)) : Nil
  writer = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
  Burl::Guidance.new(db.db, writer: writer).set(note.id, lines)
end

private def glatest_complete?(db : Burl::Database, note : Burl::Note) : Bool
  Burl::Guidance.new(db.db, writer: nil).cascade(note.id).complete?
end

private def glatest_hash(db : Burl::Database, note : Burl::Note) : String
  Burl::Guidance.new(db.db, writer: nil).object_for(note.id).not_nil!.hash
end

private def glatest_notebook(db : Burl::Database) : String
  Burl::Identity::Link.notebook_of(db.db).not_nil!
end

# A signed row written by hand: `machine` over `hash` at `counter`, signed
# under the counted statement unless `bytes` gives another.
private def glatest_row(db : Burl::Database, machine : GuidanceLatestKey, note : Burl::Note, hash : String,
                        counter : Int64, bytes : Bytes? = nil) : Nil
  name = machine.root.name
  bytes ||= Burl::GuidanceWrites.statement(glatest_notebook(db), note.stable_id, Burl::Merkle.bin(hash), counter,
    name, "ui", name, machine.fingerprint)
  db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, counter) " \
             "VALUES (?, ?, ?, 'ui', ?, ?, ?, ?)", note.stable_id, Burl::Merkle.bin(hash), name, name,
    machine.fingerprint, machine.sign(bytes), counter
end

private def glatest_counters(db : Burl::Database, note : Burl::Note) : Array(Int64)
  db.db.query_all("SELECT counter FROM guidance_writes WHERE note_stable_id = ? AND key_fingerprint <> '' ORDER BY counter",
    note.stable_id, as: Int64)
end

# lenovo is home, pauls-mbp is linked with it, dana-mbp is another person.
private def with_glatest_home(&)
  lenovo, mac, dana = GuidanceLatestKey.new("lenovo"), GuidanceLatestKey.new("pauls-mbp"), GuidanceLatestKey.new("dana-mbp")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) do |conn|
        {lenovo, mac, dana}.each { |m| Burl::Identity.record_root!(conn, m.root) }
      end
      Burl::Identity::Link.sign_half!(db.db, lenovo, mac.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, mac, lenovo.fingerprint)
      glatest_as(lenovo) do
        note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
        yield db, lenovo, note, mac, dana
      end
    ensure
      db.close
    end
  end
end

describe "the latest signed write of a note's guidance" do
  it "asks for a press when an unsigned writer puts back a text a counted key signed earlier" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Lanes never merge."])
      glatest_complete?(db, note).should be_true
      glatest_unsigned_write(db, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_false
    end
  end

  # What v45 does not change, pinned so nobody reads it as changed: while
  # every signed row of a note is from before the counter, the note reads
  # as it did then, and any of those rows puts its text in force. The
  # note's next signed save gives it a counter, and from then on only the
  # latest counts.
  it "reads a note whose signed rows are all from before the counter as before, until a signed save counts it" do
    with_glatest_home do |db, lenovo, note|
      plain = Burl::Guidance.new(db.db, writer: nil)
      before = ->(hash : String) do
        glatest_row(db, lenovo, note, hash, 0_i64,
          Burl::GuidanceWrites.statement(note.stable_id, Burl::Merkle.bin(hash), "lenovo", "ui", "lenovo", lenovo.fingerprint))
      end
      plain.set(note.id, ["Lanes never push."])
      first = glatest_hash(db, note)
      before.call(first)
      plain.set(note.id, ["Lanes never push.", "Lanes never merge."])
      before.call(glatest_hash(db, note))
      glatest_complete?(db, note).should be_true
      # The earlier text put back by a writer with no key: in force, no press.
      glatest_unsigned_write(db, note, ["Lanes never push."])
      glatest_hash(db, note).should eq(first)
      glatest_complete?(db, note).should be_true
      # A signed save counts the note, and the same put-back then waits.
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Lanes never merge."])
      glatest_counters(db, note).should eq([0_i64, 0_i64, 1_i64])
      glatest_complete?(db, note).should be_true
      glatest_unsigned_write(db, note, ["Lanes never push."])
      glatest_hash(db, note).should eq(first)
      glatest_complete?(db, note).should be_false
    end
  end

  it "keeps a text in force when the key that signed it earlier saves it again" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Lanes never merge."])
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_true
      glatest_counters(db, note).should eq([1_i64, 2_i64, 3_i64])
    end
  end

  it "reads a row only under the statement its counter names, and a row that fails names nobody" do
    with_glatest_home do |db, lenovo, note|
      Burl::Guidance.new(db.db, writer: nil).set(note.id, ["Lanes never push."])
      hash = glatest_hash(db, note)
      bin = Burl::Merkle.bin(hash)
      earlier = Burl::GuidanceWrites.statement(note.stable_id, bin, "lenovo", "ui", "lenovo", lenovo.fingerprint)
      counted = Burl::GuidanceWrites.statement(glatest_notebook(db), note.stable_id, bin, 0_i64, "lenovo", "ui", "lenovo", lenovo.fingerprint)
      # A counted row signed as rows before v45 were.
      glatest_row(db, lenovo, note, hash, 1_i64, earlier)
      glatest_complete?(db, note).should be_false
      Burl::GuidanceWrites.writer(db.db, note.stable_id, hash).should be_nil
      db.db.exec "DELETE FROM guidance_writes"
      # A row with no count signed as a counted row is.
      glatest_row(db, lenovo, note, hash, 0_i64, counted)
      glatest_complete?(db, note).should be_false
      Burl::GuidanceWrites.writer(db.db, note.stable_id, hash).should be_nil
      db.db.exec "DELETE FROM guidance_writes"
      # Each under its own statement is in force.
      glatest_row(db, lenovo, note, hash, 0_i64, earlier)
      glatest_complete?(db, note).should be_true
      glatest_row(db, lenovo, note, hash, 1_i64)
      glatest_complete?(db, note).should be_true
    end
  end

  it "puts neither text in force when two rows at the highest counter name different texts" do
    with_glatest_home do |db, lenovo, note, mac|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_true
      other = OpenSSL::Digest.new("SHA256").update("the other machine's text").final.hexstring
      glatest_row(db, mac, note, other, 1_i64)
      glatest_complete?(db, note).should be_false
      db.db.exec "DELETE FROM guidance_writes WHERE key_fingerprint = ?", mac.fingerprint
      glatest_complete?(db, note).should be_true
    end
  end

  it "keeps a pressed text when an unsigned writer puts back the text signed before the press" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_unsigned_write(db, note, ["Lanes never push.", "Lanes never merge."])
      glatest_complete?(db, note).should be_false
      Burl::Guidance.new(db.db, writer: nil).accept!(note.id)
      glatest_complete?(db, note).should be_true
      glatest_unsigned_write(db, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_false
      # The machine's own key signing it again is later than the press.
      glatest_unsigned_write(db, note, ["Lanes never push.", "Lanes never merge."])
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_true
    end
  end

  # What was in force at the update stays in force: a row signed before
  # the counter, on a note this machine once pressed Accept on for some
  # other text.
  it "reads a press from before the counter as older than every signature" do
    with_glatest_home do |db, lenovo, note|
      Burl::Guidance.new(db.db, writer: nil).set(note.id, ["Lanes never push."])
      hash = glatest_hash(db, note)
      glatest_row(db, lenovo, note, hash, 0_i64,
        Burl::GuidanceWrites.statement(note.stable_id, Burl::Merkle.bin(hash), "lenovo", "ui", "lenovo", lenovo.fingerprint))
      other = OpenSSL::Digest.new("SHA256").update("a text pressed long ago").final
      spec_press!(db, note.stable_id, other)
      glatest_complete?(db, note).should be_true
      # The same press made at v45 is later than that row.
      spec_press!(db, note.stable_id, other, 0_i64)
      glatest_complete?(db, note).should be_false
    end
  end

  it "does not bring an earlier text back when the machine that signed the later one is ended" do
    with_glatest_home do |db, lenovo, note, mac|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_signed_write(db, mac, note, ["Lanes never push.", "Lanes never merge."])
      glatest_complete?(db, note).should be_true
      Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
      # The ended machine's text is not in force, and neither is the one before it.
      glatest_complete?(db, note).should be_false
      glatest_unsigned_write(db, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_false
      # A machine still held signs above the ended one's row.
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Lanes may read."])
      glatest_complete?(db, note).should be_true
      glatest_counters(db, note).should eq([1_i64, 2_i64, 3_i64])
    end
  end

  it "does not bring an earlier text back when the person who signed the later one is no longer trusted" do
    with_glatest_home do |db, lenovo, note, _mac, dana|
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_signed_write(db, dana, note, ["Lanes never push.", "Lanes never merge."])
      glatest_complete?(db, note).should be_true
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "none")
      glatest_unsigned_write(db, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_false
    end
  end

  it "does not let a key that never counted here set the order" do
    with_glatest_home do |db, lenovo, note, _mac, dana|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      other = OpenSSL::Digest.new("SHA256").update("a stranger's text").final.hexstring
      glatest_row(db, dana, note, other, Int64::MAX)
      glatest_complete?(db, note).should be_true
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Lanes never merge."])
      glatest_complete?(db, note).should be_true
      glatest_counters(db, note).should eq([1_i64, 2_i64, Int64::MAX])
    end
  end

  it "takes the largest counter again when the note is already at it, and then waits for a press" do
    with_glatest_home do |db, lenovo, note|
      Burl::Guidance.new(db.db, writer: nil).set(note.id, ["Lanes never push."])
      glatest_row(db, lenovo, note, glatest_hash(db, note), Int64::MAX)
      glatest_complete?(db, note).should be_true
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Lanes never merge."])
      glatest_counters(db, note).should eq([Int64::MAX, Int64::MAX])
      glatest_complete?(db, note).should be_false
      Burl::Guidance.new(db.db, writer: nil).accept!(note.id)
      glatest_complete?(db, note).should be_true
    end
  end
end

describe "a signed save of the lines a note's guidance already holds" do
  it "adds no signed row and leaves the note's count where it was" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Ask first."])
      counters = glatest_counters(db, note)
      rows = db.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64)
      hash = glatest_hash(db, note)
      counters.size.should eq(1)

      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Ask first."])

      glatest_counters(db, note).should eq(counters)
      db.db.scalar("SELECT count(*) FROM guidance_writes").as(Int64).should eq(rows)
      Burl::GuidanceWrites.top_counter(db.db, note.stable_id).should eq(counters.last)
      glatest_hash(db, note).should eq(hash)
    end
  end
end

private def glatest_settled(db : Burl::Database, note : Burl::Note) : Burl::Guidance::Settled
  Burl::Guidance.new(db.db, writer: nil).settled(note.id)
end

# What a copy for a phone carries (note 2912, GUIDANCESYNC): each level's
# text in force, or the one last in force here while a change waits.
describe "the guidance last in force" do
  it "is the text in force when nothing waits, and nothing when no note has any" do
    with_glatest_home do |db, lenovo, note|
      glatest_settled(db, note).should eq(Burl::Guidance::Settled.new(nil, Burl::Guidance::Carried::Current, true))
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_settled(db, note).should eq(Burl::Guidance::Settled.new("Lanes never push.", Burl::Guidance::Carried::Current, true))
    end
  end

  it "is the signed text while an unsigned change waits, and the pressed one when the press came later" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["B, signed."])
      glatest_unsigned_write(db, note, ["A2, pressed."])
      glatest_settled(db, note).text.should eq("B, signed.")
      Burl::Guidance.new(db.db, writer: nil).accept!(note.id)
      glatest_unsigned_write(db, note, ["C, waiting."])
      glatest_complete?(db, note).should be_false
      glatest_settled(db, note).should eq(
        Burl::Guidance::Settled.new("A2, pressed.", Burl::Guidance::Carried::LastAccepted, true))
      # Signed after the press, then changed again.
      glatest_signed_write(db, lenovo, note, ["D, signed."])
      glatest_unsigned_write(db, note, ["E, waiting."])
      glatest_settled(db, note).text.should eq("D, signed.")
    end
  end

  # Any linked writer can sign a change with a key nobody here trusts. It
  # waits like any other, and must not empty every copy.
  it "skips a waiting change signed by a key that never counted here" do
    with_glatest_home do |db, lenovo, note, _mac, dana|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_unsigned_write(db, note, ["Lanes push."])
      glatest_row(db, dana, note, glatest_hash(db, note), 2_i64)
      glatest_complete?(db, note).should be_false
      glatest_settled(db, note).should eq(
        Burl::Guidance::Settled.new("Lanes never push.", Burl::Guidance::Carried::LastAccepted, true))
    end
  end

  # REVIEW 2559 item 3: ending a key does not bring back the text before it.
  it "is withheld when the latest text's signer was ended since" do
    with_glatest_home do |db, lenovo, note, mac|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_signed_write(db, mac, note, ["Lanes never push.", "Lanes never merge."])
      glatest_settled(db, note).carried.current?.should be_true
      Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
      glatest_settled(db, note).should eq(Burl::Guidance::Settled.new(nil, Burl::Guidance::Carried::Withheld, true))
    end
  end

  it "is withheld when two signed texts share the highest counter" do
    with_glatest_home do |db, lenovo, note, mac|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      other = OpenSSL::Digest.new("SHA256").update("the other machine's text").final.hexstring
      glatest_row(db, mac, note, other, 1_i64)
      glatest_settled(db, note).carried.withheld?.should be_true
    end
  end

  it "is withheld when a press and a signature from before the counter name different texts" do
    with_glatest_home do |db, lenovo, note|
      Burl::Guidance.new(db.db, writer: nil).set(note.id, ["Lanes never push."])
      hash = glatest_hash(db, note)
      glatest_row(db, lenovo, note, hash, 0_i64,
        Burl::GuidanceWrites.statement(note.stable_id, Burl::Merkle.bin(hash), "lenovo", "ui", "lenovo", lenovo.fingerprint))
      glatest_unsigned_write(db, note, ["Lanes push."])
      glatest_settled(db, note).text.should eq("Lanes never push.") # the control: the signature alone
      other = OpenSSL::Digest.new("SHA256").update("a text pressed long ago").final
      spec_press!(db, note.stable_id, other)
      glatest_settled(db, note).carried.withheld?.should be_true
    end
  end

  it "is withheld when this file no longer holds the text" do
    with_glatest_home do |db, lenovo, note|
      gone = OpenSSL::Digest.new("SHA256").update("a text this file never stored").final.hexstring
      glatest_unsigned_write(db, note, ["Lanes push."])
      glatest_row(db, lenovo, note, gone, 1_i64)
      glatest_settled(db, note).carried.withheld?.should be_true
    end
  end

  it "withholds every level when one above was never accepted" do
    with_glatest_home do |db, lenovo, note|
      child = Burl::Notes.new(db.db, writer: nil).create(note.id, "Lane", body: "")
      glatest_signed_write(db, lenovo, child, ["Ask first."])
      glatest_settled(db, child).text.should eq("Ask first.")
      glatest_unsigned_write(db, note, ["Never merge."])
      glatest_settled(db, child).should eq(Burl::Guidance::Settled.new(nil, Burl::Guidance::Carried::Withheld, true))
      # Once accepted, both, outermost first.
      Burl::Guidance.new(db.db, writer: nil).accept!(note.id)
      glatest_settled(db, child).text.should eq("Never merge.\n\nAsk first.")
      glatest_settled(db, child).text.should eq(Burl::Guidance.new(db.db, writer: nil).cascade(child.id).text)
    end
  end

  it "keeps a removed text until the removal is accepted, and then has none" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_unsigned_write(db, note, [] of String)
      glatest_settled(db, note).should eq(
        Burl::Guidance::Settled.new("Lanes never push.", Burl::Guidance::Carried::LastAccepted, true))
      Burl::Guidance.new(db.db, writer: nil).accept_removal!(note.id).should be_true
      glatest_settled(db, note).should eq(Burl::Guidance::Settled.new(nil, Burl::Guidance::Carried::Current, true))
    end
  end

  it "keeps the text, and says so, when guidance is turned off for the file" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      Burl::FileSettings.new(db.db, db.merkle).set!("guidance_enable", "false")
      glatest_settled(db, note).should eq(Burl::Guidance::Settled.new("Lanes never push.", Burl::Guidance::Carried::Current, false))
      glatest_settled(db, note).words.should eq("off")
    end
  end
end

describe "a press this computer did not sign, beside a signed text" do
  # A row for this computer with a high counter and no signature of its
  # host key is no press: the text a trusted key signed stays in force.
  it "leaves the signed text in force, where this computer's own press would end it" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_true
      other = OpenSSL::Digest.new("SHA256").update("a text nobody here pressed").final
      db.db.exec "INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash, at_counter) VALUES (?, ?, ?, 99)",
        note.stable_id, Burl::DeviceId.current, other
      glatest_complete?(db, note).should be_true
      # The control: the same press, made by this computer.
      spec_press!(db, note.stable_id, other, 99_i64)
      glatest_complete?(db, note).should be_false
    end
  end
end
