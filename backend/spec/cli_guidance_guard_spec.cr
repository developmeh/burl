require "./spec_helper"
require "../src/burl/cli"

# `burl-backend guidance PATH NOTE accept|unaccept|stop|unstop|enable|disable`
# asks before it writes (plan 411 GUIDE-CLI, REVIEW 2187 items 5 to 7, frame
# cli-c2-guidance-accept; plan 2542). lenovo is home. Keys are raw Ed25519,
# so no agent is needed. Helpers are prefixed `ggc_`, since every backend
# spec shares one binary.

private class GuidanceCliGuardKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  getter seed : Bytes
  # Whether the key answers; false reads as a key the agent does not hold.
  property? held = true
  # Whether the key answers with another key's signature.
  property? forging = false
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
    raise Burl::Identity::KeyNotInAgent.new(@root.key_path, "ssh-agent does not hold #{@root.key_path}") unless held?
    seed = forging? ? OpenSSL::PKey::Ed25519.generate.raw_private_key : @seed
    OpenSSL::PKey::Ed25519.from_raw_private_key(seed).sign(Burl::Identity.signed_data(statement))
  end
end

private GGC_WRITER = Burl::Attribution::Writer.new("lenovo", "cli", "lenovo")
private GGC_TEXT   = ["Lanes never push.", "", "Ask first."]

# A file with identity on for lenovo, whose key signs.
private def with_ggc_home(&)
  lenovo = GuidanceCliGuardKey.new("lenovo")
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
      with_scratch_path("") do |dir|
        Dir.mkdir_p(dir)
        store = Burl::Identity::Store.new(dir)
        root = lenovo.root
        store.update! { |config| config.global = root }
        saved = {Burl::Attribution.identity, Burl::Attribution.device_signer, Burl::Attribution.process}
        Burl::Attribution.identity = store
        Burl::Attribution.device_signer = lenovo
        Burl::Attribution.process = GGC_WRITER
        begin
          yield db, path, lenovo
        ensure
          Burl::Attribution.identity, Burl::Attribution.device_signer, Burl::Attribution.process = saved
        end
      end
    ensure
      db.close
    end
  end
end

private def ggc_guidance(db : Burl::Database) : Burl::Guidance
  Burl::Guidance.new(db.db, writer: nil)
end

# A note holding `lines` as guidance, written with no row, and saved.
private def ggc_note(db : Burl::Database, title : String, lines : Array(String) = GGC_TEXT) : Burl::Note
  note = Burl::Notes.new(db.db, writer: nil).create(nil, title, body: "")
  ggc_guidance(db).set(note.id, lines) unless lines.empty?
  db.save
  note
end

private def ggc_short(db : Burl::Database, note : Burl::Note) : String
  "#{ggc_guidance(db).object_for(note.id).not_nil!.hash[0, 8]}..."
end

private def ggc_presses(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM guidance_acceptance").as(Int64)
end

# The CLI, with the terminal's answer given: nil is no terminal. Answers
# the exit code, stdout, stderr and each prompt the terminal was shown.
private def ggc_cli(args : Array(String), answer : String?) : {Int32, String, String, Array(String)}
  saved = Burl::CLI.trust_tty
  asked = [] of String
  Burl::CLI.trust_tty = ->(prompt : String) : String? { asked << prompt; answer }
  stdout, stderr = IO::Memory.new, IO::Memory.new
  begin
    {Burl::CLI.run(args, stdout, stderr), stdout.to_s, stderr.to_s, asked}
  ensure
    Burl::CLI.trust_tty = saved
  end
end

describe "burl-backend guidance PATH NOTE accept (GUIDE-CLI)" do
  it "prints who changed the text and every line of it, asks for the word, and then accepts" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      short = ggc_short(db, note)
      code, said, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      {code, err}.should eq({0, ""})
      said.should eq(<<-TEXT + "\n")
        Work's guidance (#{short}).
          | Lanes never push.
          |
          | Ask first.
        accepted "Work"'s guidance (#{short}), signed with lenovo's key
        TEXT
      asked.should eq(["Type accept to accept it on lenovo: "])
      lenovo.asked.should eq(1)
      ggc_guidance(db).cascade(note.id).complete?.should be_true
    end
  end

  # The terminal prints the text the file holds and names it by that
  # text's hash, so an earlier press for other words does not answer for
  # it: it is shown, asked about, and accepted as what it is.
  it "prints and asks about the text now stored, when an accepted line's stored body is another" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work", ["Lanes never push."])
      was = ggc_short(db, note)
      ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")[0].should eq(0)
      store = Burl::Merkle.new(db.db)
      key = ggc_guidance(db).object_for(note.id).not_nil!.blocks.first
      block = store.block_object(key)
      body = Burl::Merkle.serialize_block(block.stable_id, "Lanes always push.", block.rich_spans)
      db.db.exec("UPDATE objects SET body = ?, size = ? WHERE hash = ?", body, body.bytesize, Burl::Merkle.bin(key))
      db.save
      ggc_guidance(db).cascade(note.id).complete?.should be_false
      now = ggc_short(db, note)
      now.should_not eq(was)
      code, said, _, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      code.should eq(0)
      said.lines[0].should start_with("Work's guidance (#{now})")
      said.should contain("  | Lanes always push.\n")
      said.should_not contain("Lanes never push.")
      asked.should eq(["Type accept to accept it on lenovo: "])
      # One press a note and machine: the new one takes the place of the old.
      ggc_presses(db).should eq(1)
      after = ggc_guidance(db).cascade(note.id)
      after.complete?.should be_true
      after.text.should eq("Lanes always push.")
    end
  end

  it "names the writer when a row says who wrote the text" do
    with_ggc_home do |db, path, _|
      note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
      mcp = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
      Burl::Guidance.new(db.db, writer: mcp).set(note.id, ["Lanes never push."])
      db.save
      _, said, _, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      said.lines.first.should eq("Work's guidance (#{ggc_short(db, note)}) was last changed by burl-mcp on lenovo.")
    end
  end

  it "adds the level this machine trusts the writer at" do
    with_ggc_home do |db, path, lenovo|
      dana = GuidanceCliGuardKey.new("dana-mbp")
      Burl::Identity::Trust.record!(db.db, lenovo, dana.fingerprint, "verified", dana.root.public_key, "dana-mbp")
      note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
      Burl::Attribution.device_signer = dana
      Burl::Guidance.new(db.db, writer: Burl::Attribution::Writer.new("dana-mbp", "ui", "dana-mbp")).set(note.id, ["Lanes never push."])
      Burl::Attribution.device_signer = lenovo
      db.save
      _, said, _, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      said.lines.first.should eq("Work's guidance (#{ggc_short(db, note)}) was last changed by dana-mbp (verified).")
    end
  end

  it "adds no level for a signed writer this machine gives no standing" do
    with_ggc_home do |db, path, lenovo|
      dana = GuidanceCliGuardKey.new("dana-mbp")
      note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
      Burl::Attribution.device_signer = dana
      Burl::Guidance.new(db.db, writer: Burl::Attribution::Writer.new("dana-mbp", "ui", "dana-mbp")).set(note.id, ["Lanes never push."])
      Burl::Attribution.device_signer = lenovo
      db.save
      writer = Burl::GuidanceWrites.writer(db.db, note.stable_id, ggc_guidance(db).object_for(note.id).not_nil!.hash).not_nil!
      {writer.signed, writer.fingerprint}.should eq({true, dana.fingerprint})
      _, said, _, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      said.lines.first.should eq("Work's guidance (#{ggc_short(db, note)}) was last changed by dana-mbp.")
    end
  end

  it "prints the stored text, not the note's lines, when a line was written with no rehash" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work", ["Lanes never push."])
      db.db.exec "UPDATE guidance_blocks SET text = 'Push freely.' WHERE note_id = ?", note.id
      db.save
      code, said, _, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      code.should eq(0)
      said.should contain("  | Lanes never push.\n")
      said.should_not contain("Push freely.")
      ggc_guidance(db).cascade(note.id).text.should eq("Lanes never push.")
    end
  end

  it "prints a title and a line from the file with their control characters as spaces" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Wo\e[2Krk", ["Lanes\rnever push\u202E."])
      _, said, _, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      said.should_not match(/[\e\r‮]/)
      said.should contain("  | Lanes never push .\n")
    end
  end

  it "writes nothing for any other answer, a padded word included" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      ["", "yes", "Accept", "accept it", "y"].each do |answer|
        code, _, err, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], answer)
        {code, err}.should eq({1, "burl-backend: nothing was accepted.\n"})
      end
      {ggc_presses(db), lenovo.asked}.should eq({0_i64, 0})
      ggc_cli(["guidance", path, note.id.to_s, "accept"], " accept \n")[0].should eq(0)
    end
  end

  it "is not allowed without a terminal, and shows the text all the same" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      code, said, err, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], nil)
      {code, err}.should eq({1, "burl-backend: accepting from here needs a terminal to type into. Accept in the app instead.\n"})
      said.should contain("  | Ask first.\n")
      {ggc_presses(db), lenovo.asked}.should eq({0_i64, 0})
    end
  end

  it "is not allowed with identity off, and asks nothing" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work")
      saved = Burl::Attribution.identity
      Burl::Attribution.identity = nil
      begin
        code, said, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
        {code, said, asked.size}.should eq({1, "", 0})
        err.should eq("burl-backend: accepting from here needs identity on. Turn it on in Settings > Identity, or accept in the app.\n")
        ggc_presses(db).should eq(0)
      ensure
        Burl::Attribution.identity = saved
      end
    end
  end

  it "is not allowed with the key locked, after the word, and writes nothing" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      lenovo.held = false
      code, _, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      {code, err}.should eq({1, "burl-backend: lenovo's key is locked in ssh-agent. Run ssh-add, then retry.\n"})
      {asked.size, lenovo.asked, ggc_presses(db)}.should eq({1, 1, 0_i64})
    end
  end

  it "writes nothing when the signature the key gave is not this machine's" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      lenovo.forging = true
      code, _, err, _ = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      {code, err}.should eq({1, "burl-backend: lenovo's key gave a signature that does not check, so nothing was written.\n"})
      {lenovo.asked, ggc_presses(db)}.should eq({1, 0_i64})
    end
  end

  it "accepts nothing when the text changed while it was on screen" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work")
      saved = Burl::CLI.trust_tty
      Burl::CLI.trust_tty = ->(_prompt : String) : String? do
        ggc_guidance(db).set(note.id, ["Push freely."])
        "accept"
      end
      stdout, stderr = IO::Memory.new, IO::Memory.new
      begin
        Burl::CLI.run(["guidance", path, note.id.to_s, "accept"], stdout, stderr).should eq(1)
      ensure
        Burl::CLI.trust_tty = saved
      end
      stderr.to_s.should eq("burl-backend: Work's guidance changed while it was on screen, so nothing was accepted. Run it again.\n")
      ggc_presses(db).should eq(0)
    end
  end

  it "says so, and asks nothing, when the note has lines and no stored text" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work", [] of String)
      db.db.exec "INSERT INTO guidance_blocks (note_id, ordinal, text, stable_id) VALUES (?, 'V', 'Push freely.', 'ggc-line-1')", note.id
      db.save
      code, said, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      {code, said, asked.size}.should eq({1, "", 0})
      err.should eq("burl-backend: Work's guidance is not in force and has no text to accept. Open it in burl and save it.\n")
    end
  end

  it "says a note with no guidance carries none, as before, with identity off too" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Plain", [] of String)
      Burl::Attribution.identity = nil
      code, said, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], nil)
      {code, err, asked.size}.should eq({0, "", 0})
      said.should eq("\"Plain\" carries no guidance; nothing to accept\n")
    end
  end

  it "shows a removal's lines and who removed them, and accepts the removal on the word" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work")
      ggc_guidance(db).accept!(note.id)
      mcp = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
      Burl::Guidance.new(db.db, writer: mcp).set(note.id, [] of String)
      db.save
      ggc_guidance(db).removed(note.id).should_not be_nil
      code, said, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      {code, err}.should eq({0, ""})
      said.should eq(<<-TEXT + "\n")
        Work's guidance was removed by burl-mcp on lenovo. It was:
          | Lanes never push.
          |
          | Ask first.
        accepted the removal of "Work"'s guidance, signed with lenovo's key
        TEXT
      asked.should eq(["Type accept to accept the removal on lenovo: "])
      ggc_guidance(db).removed(note.id).should be_nil
    end
  end

  it "asks the key before it accepts a removal, and accepts nothing with the key locked" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      ggc_guidance(db).accept!(note.id)
      mcp = Burl::Attribution::Writer.new("burl-mcp on lenovo", "mcp", "lenovo")
      Burl::Guidance.new(db.db, writer: mcp).set(note.id, [] of String)
      db.save
      # Setup control: a removal waits.
      ggc_guidance(db).removed(note.id).should_not be_nil
      lenovo.held = false
      code, _, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      {code, err}.should eq({1, "burl-backend: lenovo's key is locked in ssh-agent. Run ssh-add, then retry.\n"})
      {asked.size, lenovo.asked}.should eq({1, 1})
      # The removal still waits.
      ggc_guidance(db).removed(note.id).should_not be_nil
    end
  end
end

describe "burl-backend guidance PATH NOTE unaccept|stop|unstop|enable|disable (GUIDE-CLI)" do
  it "asks each for its own word, says what it will do first, and signs" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      id = note.id.to_s
      ggc_guidance(db).accept!(note.id)
      db.save
      {
        "unaccept" => {"lenovo's acceptance of Work's guidance will be withdrawn.", "Type unaccept to withdraw it on lenovo: ",
                       "withdrew acceptance of \"Work\"'s guidance, signed with lenovo's key"},
        "stop" => {"The cascade will stop at Work: notes under it will inherit nothing above it.", "Type stop to stop it at Work: ",
                   "the cascade now stops at \"Work\": its subtree inherits nothing above it, signed with lenovo's key"},
        "unstop" => {"Work will no longer stop the cascade.", "Type unstop to lift the stop at Work: ",
                     "\"Work\" no longer stops the cascade, signed with lenovo's key"},
        "disable" => {"This file's guidance will stay in the file and will not instruct an assistant.", "Type disable to turn it off: ",
                      "this file's guidance is present and will not instruct an agent, signed with lenovo's key"},
        "enable" => {"This file's guidance will be able to instruct an assistant.", "Type enable to turn it on: ",
                     "this file's guidance may instruct an agent, signed with lenovo's key"},
      }.each do |verb, (first, prompt, last)|
        code, said, err, asked = ggc_cli(["guidance", path, id, verb], verb)
        {verb, code, err}.should eq({verb, 0, ""})
        said.should eq("#{first}\n#{last}\n")
        asked.should eq([prompt])
      end
      lenovo.asked.should eq(5)
    end
  end

  it "writes what each verb wrote before" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work")
      id = note.id.to_s
      ggc_guidance(db).accept!(note.id)
      db.save
      ggc_cli(["guidance", path, id, "unaccept"], "unaccept")
      ggc_presses(db).should eq(0)
      ggc_cli(["guidance", path, id, "stop"], "stop")
      db.db.scalar("SELECT count(*) FROM guidance_stops").should eq(1)
      ggc_cli(["guidance", path, id, "unstop"], "unstop")
      db.db.scalar("SELECT count(*) FROM guidance_stops").should eq(0)
      ggc_cli(["guidance", path, id, "disable"], "disable")
      ggc_guidance(db).guidance_enabled?.should be_false
      ggc_cli(["guidance", path, id, "enable"], "enable")
      ggc_guidance(db).guidance_enabled?.should be_true
    end
  end

  it "writes nothing for another verb's word, with no terminal or with the key locked, or with identity off" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      id = note.id.to_s
      ggc_guidance(db).accept!(note.id)
      db.save
      refusals = {
        "unaccept" => {"withdrawing", "", ""},
        "stop"     => {"stopping", "", ""},
        "unstop"   => {"unstopping", "", ""},
        "disable"  => {"disabling", ", or change it in Settings in the app", " Change it in Settings in the app instead."},
        "enable"   => {"enabling", ", or change it in Settings in the app", " Change it in Settings in the app instead."},
      }
      refusals.each do |verb, (doing, or_app, app_instead)|
        ggc_cli(["guidance", path, id, verb], "accept")[2].should eq("burl-backend: nothing was changed.\n")
        ggc_cli(["guidance", path, id, verb], nil)[2].should eq("burl-backend: #{doing} from here needs a terminal to type into.#{app_instead}\n")
        lenovo.held = false
        ggc_cli(["guidance", path, id, verb], verb)[2].should eq("burl-backend: lenovo's key is locked in ssh-agent. Run ssh-add, then retry.\n")
        lenovo.held = true
        # Identity off (REVIEW 2187, item 7; Paul on note 2664 for unaccept,
        # stop and unstop: "Not allowed with identity off, the same as accept").
        saved = Burl::Attribution.identity
        Burl::Attribution.identity = nil
        begin
          code, said, err, asked = ggc_cli(["guidance", path, id, verb], verb)
          {code, said, asked.size}.should eq({1, "", 0})
          err.should eq("burl-backend: #{doing} from here needs identity on. Turn it on in Settings > Identity#{or_app}.\n")
        ensure
          Burl::Attribution.identity = saved
        end
      end
      {ggc_presses(db), db.db.scalar("SELECT count(*) FROM guidance_stops")}.should eq({1_i64, 0_i64})
      ggc_guidance(db).guidance_enabled?.should be_true
    end
  end

  it "leaves show asking nothing and needing no identity" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      Burl::Attribution.identity = nil
      code, _, err, asked = ggc_cli(["guidance", path, note.id.to_s, "show"], nil)
      {code, err, asked.size, lenovo.asked}.should eq({0, "", 0, 0})
    end
  end
end

describe "burl-backend guidance PATH sign-again's list (GUIDE-CLI)" do
  it "lists the first line of the stored text it would sign, not of the note's lines" do
    with_ggc_home do |db, path, _|
      note = ggc_note(db, "Work", ["Lanes never push."])
      db.db.exec "UPDATE guidance_blocks SET text = 'Push freely.' WHERE note_id = ?", note.id
      db.save
      code, said, _, _ = ggc_cli(["guidance", path, "sign-again", "--list"], nil)
      code.should eq(0)
      said.should contain("\"Work\": Lanes never push.\n")
      said.should_not contain("Push freely.")
    end
  end
end

describe "burl-backend guidance PATH NOTE accept, for a stored text it cannot read (plan 2542, GUIDEONE)" do
  it "prints no text, asks nothing and accepts nothing when a line of the stored text cannot be read" do
    with_ggc_home do |db, path, lenovo|
      note = ggc_note(db, "Work")
      line = ggc_guidance(db).object_for(note.id).not_nil!.blocks.first
      db.db.exec "DELETE FROM objects WHERE hash = ?", Burl::Merkle.bin(line)
      # Setup control: the stored text is there, and its lines cannot be read.
      ggc_guidance(db).object_for(note.id).should_not be_nil
      ggc_guidance(db).stored_lines(note.id).should be_nil
      code, said, err, asked = ggc_cli(["guidance", path, note.id.to_s, "accept"], "accept")
      {code, said, err}.should eq({1, "", "burl-backend: Work's guidance is stored in a form this burl cannot read. Nothing was accepted.\n"})
      {asked.size, lenovo.asked, ggc_presses(db)}.should eq({0, 0, 0_i64})
    end
  end
end
