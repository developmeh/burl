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

private def with_glatest_home(&)
  lenovo = GuidanceLatestKey.new("lenovo")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
      glatest_as(lenovo) do
        note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
        yield db, lenovo, note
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

  it "keeps a text in force when the key that signed it earlier saves it again" do
    with_glatest_home do |db, lenovo, note|
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_signed_write(db, lenovo, note, ["Lanes never push.", "Lanes never merge."])
      glatest_signed_write(db, lenovo, note, ["Lanes never push."])
      glatest_complete?(db, note).should be_true
    end
  end
end
