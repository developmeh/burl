require "./spec_helper"
require "../src/burl/cli"

# Sign guidance again (plan 2610; Paul, REVIEW 2592 item 2 and REVIEW
# 2609): one run signs, with this machine's key and a count, the text in
# force on each note whose only signature is this key's own from before
# the count. lenovo is home, pauls-mbp is linked with it. Keys are raw
# Ed25519 and sign through `Attribution.device_signer`, so no agent and no
# key file is reached. Helpers are prefixed `gsa_`, since every backend
# spec shares one binary.

private class GuidanceSignAgainKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  getter seed : Bytes
  # How many signatures this key gives before it refuses; nil for no limit.
  property allow : Int32? = nil
  getter asked = 0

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
    @asked += 1
    if (limit = @allow) && @asked > limit
      raise Burl::Identity::KeyNotInAgent.new(@root.key_path, "ssh-agent does not hold #{@root.key_path}")
    end
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

private GSA_WRITER = Burl::Attribution::Writer.new("lenovo", "cli", "lenovo")

# lenovo is home and signs; pauls-mbp is linked with it.
private def with_gsa_home(&)
  lenovo, mac = GuidanceSignAgainKey.new("lenovo"), GuidanceSignAgainKey.new("pauls-mbp")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) do |conn|
        {lenovo, mac}.each { |m| Burl::Identity.record_root!(conn, m.root) }
      end
      Burl::Identity::Link.sign_half!(db.db, lenovo, mac.fingerprint)
      Burl::Identity::Link.sign_half!(db.db, mac, lenovo.fingerprint)
      with_scratch_path("") do |dir|
        Dir.mkdir_p(dir)
        store = Burl::Identity::Store.new(dir)
        root = lenovo.root
        store.update! { |config| config.global = root }
        saved = {Burl::Attribution.identity, Burl::Attribution.device_signer, Burl::Attribution.process}
        Burl::Attribution.identity = store
        Burl::Attribution.device_signer = lenovo
        Burl::Attribution.process = GSA_WRITER
        begin
          yield db, path, lenovo, mac
        ensure
          Burl::Attribution.identity, Burl::Attribution.device_signer, Burl::Attribution.process = saved
        end
      end
    ensure
      db.close
    end
  end
end

private def gsa_guidance(db : Burl::Database) : Burl::Guidance
  Burl::Guidance.new(db.db, writer: nil)
end

# A note holding `lines` as guidance, written with no row.
private def gsa_note(db : Burl::Database, title : String, lines : Array(String)) : Burl::Note
  note = Burl::Notes.new(db.db, writer: nil).create(nil, title, body: "")
  gsa_guidance(db).set(note.id, lines)
  note
end

private def gsa_hash(db : Burl::Database, note : Burl::Note) : String
  gsa_guidance(db).object_for(note.id).not_nil!.hash
end

# A row as a build before the count signed it: `machine` over the text
# the note holds, counter 0.
private def gsa_old_row(db : Burl::Database, machine : GuidanceSignAgainKey, note : Burl::Note,
                        hash : String = gsa_hash(db, note), author : String? = nil) : Nil
  name = machine.root.name
  author ||= name
  statement = Burl::GuidanceWrites.statement(note.stable_id, Burl::Merkle.bin(hash), author, "ui", name, machine.fingerprint)
  signature = OpenSSL::PKey::Ed25519.from_raw_private_key(machine.seed).sign(Burl::Identity.signed_data(statement))
  db.db.exec "INSERT INTO guidance_writes (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature) " \
             "VALUES (?, ?, ?, 'ui', ?, ?, ?)", note.stable_id, Burl::Merkle.bin(hash), author, name,
    machine.fingerprint, signature
end

private def gsa_counters(db : Burl::Database, note : Burl::Note) : Array(Int64)
  db.db.query_all("SELECT counter FROM guidance_writes WHERE note_stable_id = ? AND key_fingerprint <> '' ORDER BY counter",
    note.stable_id, as: Int64)
end

private def gsa_complete?(db : Burl::Database, note : Burl::Note) : Bool
  gsa_guidance(db).cascade(note.id).complete?
end

private def gsa_kinds(db : Burl::Database) : Array({String, String, String?})
  gsa_guidance(db).sign_again_list.map { |entry| {entry.title, entry.kind.to_s, entry.signer} }
end

# Signs, and answers the titles signed and what stopped the run.
private def gsa_sign(db : Burl::Database, writer : Burl::Attribution::Writer = GSA_WRITER) : {Array(String), String?}
  guidance = gsa_guidance(db)
  signed = [] of String
  stopped = guidance.sign_again!(guidance.sign_again_list, writer) { |entry, done| signed << entry.title if done }
  {signed, stopped}
end

# The CLI, with the terminal's answer given: nil is no terminal.
private def gsa_cli(args : Array(String), answer : String? = "yes") : {Int32, String, String}
  saved = Burl::CLI.trust_tty
  asked = [] of String
  Burl::CLI.trust_tty = ->(prompt : String) : String? { asked << prompt; answer }
  stdout, stderr = IO::Memory.new, IO::Memory.new
  begin
    {Burl::CLI.run(args, stdout, stderr), stdout.to_s, stderr.to_s + asked.join}
  ensure
    Burl::CLI.trust_tty = saved
  end
end

describe "Guidance#sign_again (plan 2610)" do
  it "signs the text a note holds under this key's old signature, at the next count, and it stays in force" do
    with_gsa_home do |db, _, lenovo, _|
      note = gsa_note(db, "Work", ["Lanes never push."])
      gsa_old_row(db, lenovo, note)
      gsa_complete?(db, note).should be_true
      root, hash = db.merkle.root_hash, gsa_hash(db, note)
      gsa_kinds(db).should eq([{"Work", "Own", "lenovo"}])
      gsa_sign(db).should eq({["Work"], nil})
      gsa_counters(db, note).should eq([0_i64, 1_i64])
      gsa_complete?(db, note).should be_true
      # The new row names the same text, and no note's hash moved.
      db.db.query_all("SELECT DISTINCT lower(hex(guidance_hash)) FROM guidance_writes WHERE note_stable_id = ?",
        note.stable_id, as: String).should eq([hash])
      db.save
      db.merkle.root_hash.should eq(root)
    end
  end

  it "leaves an old signed text put back on the note out of force once the note is signed again" do
    with_gsa_home do |db, _, lenovo, _|
      note = gsa_note(db, "Work", ["Lanes may push."])
      gsa_old_row(db, lenovo, note)
      gsa_guidance(db).set(note.id, ["Lanes never push."])
      gsa_old_row(db, lenovo, note)
      gsa_sign(db).should eq({["Work"], nil})
      gsa_complete?(db, note).should be_true
      # The earlier text, which this key also signed before the count.
      gsa_guidance(db).set(note.id, ["Lanes may push."])
      gsa_complete?(db, note).should be_false
    end
  end

  it "signs only this key's own: a linked machine's old signature and a press alone are listed and left" do
    with_gsa_home do |db, _, lenovo, mac|
      own = gsa_note(db, "Own", ["Lanes never push."])
      gsa_old_row(db, lenovo, own)
      other = gsa_note(db, "Other", ["Lanes never merge."])
      gsa_old_row(db, mac, other)
      pressed = gsa_note(db, "Pressed", ["Lanes ask first."])
      gsa_guidance(db).accept!(pressed.id)
      open = gsa_note(db, "Open", ["Lanes may push."])
      gsa_kinds(db).should eq([{"Own", "Own", "lenovo"}, {"Other", "Other", "pauls-mbp"},
                               {"Pressed", "Pressed", nil}, {"Open", "Unaccepted", nil}])
      gsa_sign(db).should eq({["Own"], nil})
      {other, pressed, open}.each { |note| gsa_counters(db, note).max?.should_not eq(1_i64) }
      gsa_counters(db, other).should eq([0_i64])
      gsa_complete?(db, open).should be_false
    end
  end

  it "leaves a note that already has a counted signature, so a second run signs nothing" do
    with_gsa_home do |db, _, lenovo, _|
      note = gsa_note(db, "Work", ["Lanes never push."])
      gsa_old_row(db, lenovo, note)
      gsa_sign(db).should eq({["Work"], nil})
      asked = lenovo.asked
      gsa_kinds(db).should eq([{"Work", "Counted", nil}])
      gsa_sign(db).should eq({[] of String, nil})
      lenovo.asked.should eq(asked)
      gsa_counters(db, note).should eq([0_i64, 1_i64])
    end
  end

  it "stops at a refused signature with the notes before it signed, and a rerun signs the rest" do
    with_gsa_home do |db, _, lenovo, _|
      notes = (1..5).map do |n|
        note = gsa_note(db, "Note #{n}", ["Rule #{n}."])
        gsa_old_row(db, lenovo, note)
        note
      end
      lenovo.allow = lenovo.asked + 2
      signed, stopped = gsa_sign(db)
      signed.should eq(["Note 1", "Note 2"])
      stopped.to_s.should contain("ssh-agent does not hold")
      notes.map { |note| gsa_counters(db, note) }.should eq([[0_i64, 1_i64], [0_i64, 1_i64], [0_i64], [0_i64], [0_i64]])
      lenovo.allow = nil
      gsa_sign(db).should eq({["Note 3", "Note 4", "Note 5"], nil})
      notes.all? { |note| gsa_counters(db, note) == [0_i64, 1_i64] }.should be_true
    end
  end

  it "does not sign a note whose text changed after it was listed" do
    with_gsa_home do |db, _, lenovo, _|
      note = gsa_note(db, "Work", ["Lanes never push."])
      gsa_old_row(db, lenovo, note)
      guidance = gsa_guidance(db)
      listed = guidance.sign_again_list
      guidance.set(note.id, ["Lanes may push."])
      done = [] of Bool
      guidance.sign_again!(listed, GSA_WRITER) { |_, signed| done << signed }.should be_nil
      done.should eq([false])
      gsa_counters(db, note).should eq([0_i64])
    end
  end

  it "signs nothing for a writer that is not a person's, and nothing with identity off" do
    with_gsa_home do |db, _, lenovo, _|
      note = gsa_note(db, "Work", ["Lanes never push."])
      gsa_old_row(db, lenovo, note)
      guidance = gsa_guidance(db)
      agent = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
      guidance.sign_again_blocker(agent).should eq("only a person signs guidance again.")
      expect_raises(Burl::Guidance::SignAgain::Refused, "only a person signs guidance again.") { gsa_sign(db, agent) }
      guidance.sign_again_blocker(GSA_WRITER).should be_nil
      Burl::Attribution.device_signer = nil
      Burl::Attribution.identity = nil
      guidance.sign_again_blocker(GSA_WRITER).to_s.should contain("identity is off")
      gsa_counters(db, note).should eq([0_i64])
      db.db.scalar("SELECT count(*) FROM guidance_writes").should eq(1)
    end
  end

  it "reads a text that this key and a linked machine both signed before the count as this key's own" do
    with_gsa_home do |db, _, lenovo, mac|
      note = gsa_note(db, "Both", ["Lanes never push."])
      gsa_old_row(db, mac, note)
      gsa_old_row(db, lenovo, note)
      gsa_kinds(db).should eq([{"Both", "Own", "lenovo"}])
      gsa_sign(db).should eq({["Both"], nil})
      gsa_counters(db, note).should eq([0_i64, 0_i64, 1_i64])
    end
  end

  it "signs nothing when the key that would sign is not this machine's key for the file, or the file has no notebook id" do
    with_gsa_home do |db, _, lenovo, mac|
      note = gsa_note(db, "Work", ["Lanes never push."])
      gsa_old_row(db, lenovo, note)
      Burl::Attribution.device_signer = mac
      gsa_guidance(db).sign_again_blocker(GSA_WRITER).should eq("this machine's key for this file is not the one that would sign.")
      expect_raises(Burl::Guidance::SignAgain::Refused, "not the one that would sign") { gsa_sign(db) }
      Burl::Attribution.device_signer = lenovo
      gsa_guidance(db).sign_again_blocker(GSA_WRITER).should be_nil
      db.db.exec "DELETE FROM notebook_identity"
      gsa_guidance(db).sign_again_blocker(GSA_WRITER).should eq("this file has no notebook id, so nothing in it can be signed.")
      expect_raises(Burl::Guidance::SignAgain::Refused, "no notebook id") { gsa_sign(db) }
      gsa_counters(db, note).should eq([0_i64])
    end
  end

  it "puts the text in force on a linked copy with no press there" do
    with_gsa_home do |db, _, lenovo, mac|
      note = gsa_note(db, "Work", ["Lanes may push."])
      gsa_old_row(db, lenovo, note)
      gsa_guidance(db).set(note.id, ["Lanes never push."])
      gsa_old_row(db, lenovo, note)
      gsa_sign(db).should eq({["Work"], nil})
      db.save
      with_scratch_path do |copy_path|
        db.publish_snapshot_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          with_scratch_path("") do |dir|
            Dir.mkdir_p(dir)
            store = Burl::Identity::Store.new(dir)
            root = mac.root
            store.update! { |config| config.global = root }
            Burl::Attribution.identity = store
            Burl::Attribution.device_signer = nil
            there = Burl::Guidance.new(copy.db, "pauls-mbp-device", writer: nil)
            there.cascade(note.id).complete?.should be_true
            # And the earlier text does not come back there either.
            there.set(note.id, ["Lanes may push."])
            there.cascade(note.id).complete?.should be_false
          end
        ensure
          copy.close
        end
      end
    end
  end
end

describe "burl-backend guidance PATH sign-again (plan 2610)" do
  it "lists every note that holds guidance with its class and signer, asks no key and writes no row" do
    with_gsa_home do |db, path, lenovo, mac|
      gsa_old_row(db, lenovo, gsa_note(db, "Own", ["Lanes never push.", "Second line."]))
      gsa_old_row(db, mac, gsa_note(db, "Other", ["Lanes never merge."]))
      gsa_guidance(db).accept!(gsa_note(db, "Pressed", ["Lanes ask first."]).id)
      gsa_note(db, "Open", ["Lanes may push."])
      db.save
      rows, asked = db.db.scalar("SELECT count(*) FROM guidance_writes"), lenovo.asked
      code, said, err = gsa_cli(["guidance", path, "sign-again", "--list"], answer: nil)
      {code, err}.should eq({0, ""})
      said.should eq(<<-TEXT + "\n")
        will sign  "Own": Lanes never push.
                   lenovo's signature from before the update
        not signed "Other": Lanes never merge.
                   pauls-mbp's signature from before the update. Sign again on that machine.
        not signed "Pressed": Lanes ask first.
                   accepted on this machine, with no signature
        not signed "Open": Lanes may push.
                   not accepted on this machine
        1 note, 1 signature.
        TEXT
      db.db.scalar("SELECT count(*) FROM guidance_writes").should eq(rows)
      lenovo.asked.should eq(asked)
    end
  end

  it "signs after yes typed at the terminal, and says how many wait for another signer" do
    with_gsa_home do |db, path, lenovo, mac|
      own = gsa_note(db, "Own", ["Lanes never push."])
      gsa_old_row(db, lenovo, own)
      gsa_old_row(db, mac, gsa_note(db, "Other", ["Lanes never merge."]))
      gsa_guidance(db).accept!(gsa_note(db, "Pressed", ["Lanes ask first."]).id)
      db.save
      code, said, err = gsa_cli(["guidance", path, "sign-again"])
      {code, err}.should eq({0, "Type yes to sign: "})
      said.lines.last(2).should eq([%(signed "Own"), "1 signed. 1 waits for another signer. 1 accepted on this machine only."])
      gsa_counters(db, own).should eq([0_i64, 1_i64])
      # Again: nothing is left for this key, so nothing is asked.
      code, said, err = gsa_cli(["guidance", path, "sign-again"])
      {code, err}.should eq({0, ""})
      said.lines.last(2).should eq(["0 notes, 0 signatures.", "0 signed. 1 waits for another signer. 1 accepted on this machine only."])
    end
  end

  it "signs nothing with no terminal, and nothing on any answer but yes" do
    with_gsa_home do |db, path, lenovo, _|
      own = gsa_note(db, "Own", ["Lanes never push."])
      gsa_old_row(db, lenovo, own)
      db.save
      asked = lenovo.asked
      code, _, err = gsa_cli(["guidance", path, "sign-again"], answer: nil)
      {code, err}.should eq({1, "burl-backend: sign-again needs a terminal to ask before it signs.\nType yes to sign: "})
      {"y", "", "YES", "no"}.each do |answer|
        code, _, err = gsa_cli(["guidance", path, "sign-again"], answer: answer)
        {code, err}.should eq({1, "burl-backend: nothing was signed.\nType yes to sign: "})
      end
      gsa_counters(db, own).should eq([0_i64])
      lenovo.asked.should eq(asked)
    end
  end

  # The list is what the person says yes to. A title, a first line and a
  # signer's name can each be text that arrived from another copy.
  it "prints a title, a first line and a signer's name with nothing that moves the cursor, each cut to a length" do
    with_gsa_home do |db, path, lenovo, mac|
      other = gsa_note(db, "Other\"\e[1A\rOwn\\x", ["\e[2K\e[1Awill sign  \"Own\"\rLanes never merge.\u{202e}"])
      gsa_old_row(db, mac, other, author: "pauls\e[31m-mbp\r\u{202e}")
      long = gsa_note(db, "T" * 300, ["x" * 500])
      gsa_old_row(db, lenovo, long)
      db.save
      code, said, err = gsa_cli(["guidance", path, "sign-again", "--list"], answer: nil)
      {code, err}.should eq({0, ""})
      said.each_char.reject { |char| char == '\n' }.select { |char| char.control? || char == '\u{202e}' }.to_a.should be_empty
      said.lines.should eq([
        # A quote or a backslash in a title is escaped, so a title cannot close
        # its own quotes.
        %q(not signed "Other\" [1A Own\\x": [2K [1Awill sign  "Own" Lanes never merge.),
        "           pauls [31m-mbp's signature from before the update. Sign again on that machine.",
        %(will sign  "#{"T" * 77}...": #{"x" * 77}...),
        "           lenovo's signature from before the update",
        "1 note, 1 signature.",
      ])
      code, said, _ = gsa_cli(["guidance", path, "sign-again"])
      code.should eq(0)
      said.lines[-2].should eq(%(signed "#{"T" * 77}..."))
    end
  end

  it "says how far it got when a signature is refused" do
    with_gsa_home do |db, path, lenovo, _|
      notes = (1..3).map do |n|
        note = gsa_note(db, "Note #{n}", ["Rule #{n}."])
        gsa_old_row(db, lenovo, note)
        note
      end
      db.save
      lenovo.allow = lenovo.asked + 1
      code, said, _ = gsa_cli(["guidance", path, "sign-again"])
      code.should eq(1)
      said.lines.last(2).should eq([%(signed "Note 1"), "Signed 1 of 3. Run it again to sign the rest."])
      notes.map { |note| gsa_counters(db, note).size }.should eq([2, 1, 1])
    end
  end
end

describe "burl-backend guidance PATH sign-again, for a stored text it cannot read (plan 2542, GUIDEONE)" do
  it "names the note as one it cannot read, does not offer to sign it, asks nothing and writes no row" do
    with_gsa_home do |db, path, lenovo, _|
      note = gsa_note(db, "Own", ["Lanes never push.", "Second line."])
      gsa_old_row(db, lenovo, note)
      db.save
      # Setup control: a run would sign it.
      gsa_kinds(db).should eq([{"Own", "Own", "lenovo"}])
      line = gsa_guidance(db).object_for(note.id).not_nil!.blocks.first
      db.db.exec "DELETE FROM objects WHERE hash = ?", Burl::Merkle.bin(line)
      gsa_guidance(db).stored_lines(note.id).should be_nil
      rows, asked = db.db.scalar("SELECT count(*) FROM guidance_writes"), lenovo.asked
      code, said, err = gsa_cli(["guidance", path, "sign-again"], answer: "yes")
      {code, err}.should eq({0, ""})
      said.should eq(<<-TEXT + "\n")
        not signed "Own"
                   its guidance is stored in a form this burl cannot read
        0 notes, 0 signatures.
        0 signed. 0 wait for another signer.
        TEXT
      db.db.scalar("SELECT count(*) FROM guidance_writes").should eq(rows)
      lenovo.asked.should eq(asked)
    end
  end
end
