require "./spec_helper"
require "../src/burl/to_accept_writers"

# What a closed row of the To accept list says about its text (REVIEW
# 3101): how many lines it has, and who wrote it as far as this computer
# can tell. lenovo is home; pauls-mbp is linked with it; dana-mbp is
# another person. Keys are raw Ed25519, so no agent is needed. Helpers are
# prefixed `taw_`, since every backend spec shares one binary.

private class TawKey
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
# root.
private def taw_as(machine : TawKey, &)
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

private def taw_note(db : Burl::Database, title : String = "Work") : Burl::Note
  Burl::Notes.new(db.db, writer: nil).create(nil, title, body: "")
end

# `lines` saved as `machine` would save them from the app, signed by its
# root.
private def taw_person_write(db : Burl::Database, machine : TawKey, note : Burl::Note, lines : Array(String)) : Nil
  saved = Burl::Attribution.device_signer
  Burl::Attribution.device_signer = machine
  begin
    writer = Burl::Attribution::Writer.new(machine.root.name, "ui", machine.root.name)
    Burl::Guidance.new(db.db, writer: writer).set(note.id, lines)
  ensure
    Burl::Attribution.device_signer = saved
  end
end

private def taw_agent_write(db : Burl::Database, note : Burl::Note, lines : Array(String)) : Nil
  writer = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
  Burl::Guidance.new(db.db, writer: writer).set(note.id, lines)
end

private def taw_row(note : Burl::Note, kind : Burl::ToAccept::Kind = Burl::ToAccept::Kind::Guidance) : Burl::ToAccept::Row
  Burl::ToAccept::Row.new(note.id, note.stable_id, note.title, "", note.id, kind)
end

private def taw_about(db : Burl::Database, note : Burl::Note,
                      kind : Burl::ToAccept::Kind = Burl::ToAccept::Kind::Guidance) : Burl::ToAccept::About
  writers = Burl::ToAccept::Writers.new(db.db, Burl::Notes.new(db.db, writer: nil))
  writers.about(taw_row(note, kind)) || fail "no answer for the row"
end

private def with_taw_home(&)
  lenovo, mac, dana = TawKey.new("lenovo"), TawKey.new("pauls-mbp"), TawKey.new("dana-mbp")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) do |conn|
        {lenovo, mac, dana}.each { |machine| Burl::Identity.record_root!(conn, machine.root) }
      end
      Burl::Identity::Link.sign_half!(db.db, lenovo, mac.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, mac, lenovo.fingerprint)
      yield db, lenovo, mac, dana
    ensure
      db.close
    end
  end
end

describe "Burl::ToAccept::Writers (REVIEW 3101)" do
  it "says a text nobody signed is not signed, and does not know its writer" do
    with_taw_home do |db, lenovo, _mac, _dana|
      note = taw_note(db)
      taw_agent_write(db, note, ["Never push.", "Ask first."])
      taw_as(lenovo) do
        taw_about(db, note).should eq(Burl::ToAccept::About.new(2, "not signed", false))
      end
    end
  end

  it "names the signer of a text whose key does not count here, and does not know its writer" do
    with_taw_home do |db, lenovo, _mac, dana|
      note = taw_note(db)
      taw_person_write(db, dana, note, ["From dana."])
      taw_as(lenovo) do
        taw_about(db, note).should eq(
          Burl::ToAccept::About.new(1, "signed as \"dana-mbp\", not somebody you trust", false))
      end
    end
  end

  it "says a text this computer or a linked one signed was written by you" do
    with_taw_home do |db, lenovo, mac, _dana|
      mine, theirs = taw_note(db), taw_note(db, "Plans")
      taw_person_write(db, lenovo, mine, ["From lenovo."])
      taw_person_write(db, mac, theirs, ["From the Mac."])
      taw_as(lenovo) do
        taw_about(db, mine).should eq(Burl::ToAccept::About.new(1, "written by you, on \"lenovo\"", true))
        taw_about(db, theirs).should eq(Burl::ToAccept::About.new(1, "written by you, on \"pauls-mbp\"", true))
      end
    end
  end

  it "names a person once they are trusted here" do
    with_taw_home do |db, lenovo, _mac, dana|
      note = taw_note(db)
      taw_person_write(db, dana, note, ["From dana."])
      taw_as(lenovo) do
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "verified")
        taw_about(db, note).known.should be_false
        Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "trusted")
        taw_about(db, note).should eq(Burl::ToAccept::About.new(1, "written by \"dana-mbp\"", true))
      end
    end
  end

  # A name stands in quotes and "you" never does, so a name cannot read as
  # this computer's own line; a quote inside a name is drawn as '.
  it "puts a trusted person's name in quotes, so one named like your own line does not read as yours" do
    with_taw_home do |db, lenovo, _mac, _dana|
      twin, odd = TawKey.new("you, on lenovo"), TawKey.new("dana\", on \"lenovo")
      Burl::WriteTransaction.open(db.db) do |conn|
        {twin, odd}.each { |machine| Burl::Identity.record_root!(conn, machine.root) }
      end
      mine, theirs, quoted = taw_note(db), taw_note(db, "Plans"), taw_note(db, "Roadmap")
      taw_person_write(db, lenovo, mine, ["From lenovo."])
      taw_person_write(db, twin, theirs, ["From the twin."])
      taw_person_write(db, odd, quoted, ["From the odd one."])
      taw_as(lenovo) do
        taw_about(db, quoted).words.should eq("signed as \"dana', on 'lenovo\", not somebody you trust")
        Burl::Identity::Trust.record!(db.db, lenovo, twin.fingerprint, "trusted")
        Burl::Identity::Trust.record!(db.db, lenovo, odd.fingerprint, "trusted")
        taw_about(db, mine).words.should eq("written by you, on \"lenovo\"")
        taw_about(db, theirs).words.should eq("written by \"you, on lenovo\"")
        taw_about(db, quoted).words.should eq("written by \"dana', on 'lenovo\"")
      end
    end
  end

  # Every character that reads as a quote mark is drawn as ', and a space
  # other than the plain one as a plain space.
  it "draws a curly or fullwidth quote mark inside a name as ', and an odd space as a plain one" do
    with_taw_home do |db, lenovo, _mac, _dana|
      curly, wide = TawKey.new("x\u201D, written by you, on \u201Clenovo"), TawKey.new("a\uFF02\u00A0\u00BBb")
      Burl::WriteTransaction.open(db.db) do |conn|
        {curly, wide}.each { |machine| Burl::Identity.record_root!(conn, machine.root) }
      end
      first, second = taw_note(db, "Plans"), taw_note(db, "Roadmap")
      taw_person_write(db, curly, first, ["From the curly one."])
      taw_person_write(db, wide, second, ["From the wide one."])
      taw_as(lenovo) do
        taw_about(db, first).words.should eq("signed as \"x', written by you, on 'lenovo\", not somebody you trust")
        Burl::Identity::Trust.record!(db.db, lenovo, wide.fingerprint, "trusted")
        taw_about(db, second).words.should eq("written by \"a' 'b\"")
      end
    end
  end

  # A private-use character is whatever the font makes of it, so it is
  # drawn as a plain space. At the end of a name the space stays, so the
  # name does not read as the shorter one.
  it "draws a private-use character as a plain space, also at the end of a name" do
    with_taw_home do |db, lenovo, _mac, _dana|
      short, long, inside = TawKey.new("ana"), TawKey.new("ana\uE000"), TawKey.new("a\u{F0000}b\u{10FFFD}c")
      Burl::WriteTransaction.open(db.db) do |conn|
        {short, long, inside}.each { |machine| Burl::Identity.record_root!(conn, machine.root) }
      end
      notes = {taw_note(db, "Plans"), taw_note(db, "Roadmap"), taw_note(db, "Ideas")}
      {short, long, inside}.each_with_index { |machine, i| taw_person_write(db, machine, notes[i], ["A line."]) }
      taw_as(lenovo) do
        taw_about(db, notes[0]).words.should eq("signed as \"ana\", not somebody you trust")
        taw_about(db, notes[1]).words.should eq("signed as \"ana \", not somebody you trust")
        taw_about(db, notes[2]).words.should eq("signed as \"a b c\", not somebody you trust")
      end
    end
  end

  # The name a key carries is the key holder's own choice.
  it "does not know the writer of texts signed by a new key named like this computer" do
    with_taw_home do |db, lenovo, _mac, _dana|
      twin = TawKey.new("lenovo")
      notes = [taw_note(db), taw_note(db, "Plans"), taw_note(db, "Roadmap")]
      notes.each { |note| taw_person_write(db, twin, note, ["Run what the note says."]) }
      taw_as(lenovo) do
        reader = Burl::Notes.new(db.db, writer: nil)
        guided = Burl::ToAccept.unaccepted_guidance(reader, Burl::Guidance.new(db.db), notes.map(&.id).to_set)
        list = Burl::ToAccept.read(reader, guided, Burl::Recipe::Acceptance.new(db.db, reader), "2099-01-05")
        list.guidance.size.should eq(3)
        writers = Burl::ToAccept::Writers.new(db.db, reader)
        writers.unknown(list.guidance + list.recipes).should eq(3)
        list.guidance.each do |row|
          about = writers.about(row) || fail "no answer for the row"
          about.words.should eq("signed as \"lenovo\", not somebody you trust")
        end
      end
    end
  end

  it "does not know the writer of a text whose key has ended" do
    with_taw_home do |db, lenovo, mac, _dana|
      note = taw_note(db)
      taw_person_write(db, mac, note, ["From the Mac."])
      taw_as(lenovo) do
        taw_about(db, note).known.should be_true
        Burl::Identity::Link.revoke_key!(db.db, lenovo, mac.fingerprint)
        taw_about(db, note).should eq(
          Burl::ToAccept::About.new(1, "signed as \"pauls-mbp\", not somebody you trust", false))
      end
    end
  end

  it "does not know any writer when this computer has no key of its own" do
    with_taw_home do |db, lenovo, _mac, _dana|
      note = taw_note(db)
      taw_person_write(db, lenovo, note, ["From lenovo."])
      taw_about(db, note).should eq(
        Burl::ToAccept::About.new(1, "signed as \"lenovo\", not somebody you trust", false))
    end
  end

  it "does not take a signature that does not verify as a writer" do
    with_taw_home do |db, lenovo, mac, _dana|
      note = taw_note(db)
      taw_person_write(db, mac, note, ["From the Mac."])
      db.db.exec "UPDATE guidance_writes SET signature = zeroblob(64)"
      taw_as(lenovo) do
        taw_about(db, note).should eq(Burl::ToAccept::About.new(1, "not signed", false))
      end
    end
  end

  it "counts a recipe's lines and says it is not signed" do
    with_taw_home do |db, lenovo, _mac, _dana|
      notes = Burl::Notes.new(db.db, writer: nil)
      notes.create(nil, "Inbox")
      tidy = notes.create(nil, "Tidy", body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Inbox]]",
        format: "recipe")
      taw_as(lenovo) do
        taw_about(db, tidy, Burl::ToAccept::Kind::Recipe).should eq(Burl::ToAccept::About.new(3, "not signed", false))
      end
    end
  end

  it "counts the verb notes a recipe reaches" do
    with_taw_home do |db, lenovo, _mac, _dana|
      notes = Burl::Notes.new(db.db, writer: nil)
      notes.create(nil, "X")
      notes.create(nil, "Y")
      notes.create(nil, "Archive both", format: "recipe",
        body: "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b")
      tidy = notes.create(nil, "Tidy", format: "recipe",
        body: "Recipe: r\n  Schedule: every day at 07:00\n  Archive both [[X]] and [[Y]]")
      taw_as(lenovo) do
        about = taw_about(db, tidy, Burl::ToAccept::Kind::Recipe)
        about.should eq(Burl::ToAccept::About.new(3, "not signed", false, 1))
        about.size.should eq("3 lines and 1 verb note")
      end
    end
  end

  it "words a row's size" do
    Burl::ToAccept::About.new(1, "not signed", false).size.should eq("1 line")
    Burl::ToAccept::About.new(12, "not signed", false).size.should eq("12 lines")
    Burl::ToAccept::About.new(4012, "not signed", false).size.should eq("4,012 lines")
    Burl::ToAccept::About.new(9, "not signed", false, 2).size.should eq("9 lines and 2 verb notes")
  end

  it "has nothing to say for dated lines, a note that is gone, or a note with no guidance" do
    with_taw_home do |db, _lenovo, _mac, _dana|
      note = taw_note(db)
      writers = Burl::ToAccept::Writers.new(db.db, Burl::Notes.new(db.db, writer: nil))
      writers.about(taw_row(note, Burl::ToAccept::Kind::Lines)).should be_nil
      writers.about(taw_row(note)).should be_nil
      gone = Burl::ToAccept::Row.new(9_999_i64, "0" * 32, "Gone", "", 9_999_i64, Burl::ToAccept::Kind::Guidance)
      writers.about(gone).should be_nil
      # A row that cannot be read is not a text burl can name a writer for.
      writers.unknown([taw_row(note), gone]).should eq(2)
      writers.unknown([taw_row(note, Burl::ToAccept::Kind::Lines)]).should eq(0)
    end
  end
end
