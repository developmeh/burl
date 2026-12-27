require "./spec_helper"
require "../src/burl/recipe_timer"

# A change an older burl kept in the write log is added without a writer,
# whichever open replays it, as a launch with the file adds it. History
# still says it came from the log, with the entry's own `by` and `at`. The
# window's own queue is its person's, and a landing keeps their name.
#
# Each example ends with a write the same process makes itself, so "no
# row" is read beside a row. Keys are real `ssh-keygen` files, read by the
# store's file signer, so no agent is needed. Helpers are prefixed `kcw_`.

private KCW_AT = "2026-12-07T10:00:00.000Z"

# The wall clock a trigger check is given: this computer's time, counted as
# if it were UTC.
private def kcw_wall : Time
  Time.utc + Time.local.offset.seconds
end

private def kcw_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

# A file with note Alpha ("one\ntwo"), written with no writer, closed.
private def kcw_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    note = Burl::Notes.new(db.db, writer: nil).create(nil, "Alpha", body: "one\ntwo")
    blocks = Burl::Blocks.new(db.db).of(note.id)
    db.save
    db.close
    yield path, note, blocks
  end
end

# The change that makes Alpha's first line "ONE", as its lines.
private def kcw_change(blocks : Array(Burl::Blocks::Block)) : Array({String?, String})
  [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}]
end

# A save as an older burl keeps it: based on the lines it read.
private def kcw_keep_save(path : String, note : Burl::Note, blocks : Array(Burl::Blocks::Block),
                          change : Array({String?, String}) = kcw_change(blocks)) : Nil
  kcw_raw(path) do |raw|
    raw.exec "INSERT INTO write_log (at, note, kind, base, change, by, writer) VALUES (?, ?, 'save', ?, ?, 'ui', 'spec')",
      KCW_AT, note.stable_id, Burl::WriteLog.base_of(blocks), change.to_json
  end
end

# A kept create of note Beta ("b one\nb two"), and the id it was kept under.
private def kcw_keep_create(path : String) : String
  stable_id = Burl::Notes.new_stable_id
  made = Burl::WriteLog::Created.new("Beta", "markdown", nil, nil, nil, nil, ["b one", "b two"])
  kcw_raw(path) do |raw|
    raw.exec "INSERT INTO write_log (at, note, kind, base, change, by, writer) VALUES (?, ?, 'create', NULL, ?, 'ui', 'spec')",
      KCW_AT, stable_id, made.to_json
  end
  stable_id
end

# Runs the block as a process whose writer is a person's (`client` "ui") or
# a named agent's ("mcp"), with identity on through a key file of its own,
# or off. Yields the root, or nil with identity off.
private def kcw_process(client : String, identity : Bool, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    saved_process = Burl::Attribution.process
    saved_identity = Burl::Attribution.identity
    begin
      root = nil
      Burl::Attribution.identity = nil
      if identity
        key = File.join(dir, "key")
        Process.run("ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", key]).success?.should be_true
        store = Burl::Identity::Store.new(File.join(dir, "config"), nil)
        root = Burl::Identity::Root.from_pub("#{key}.pub", "opener").not_nil!
        store.update! { |config| config.global = root }
        Burl::Attribution.identity = store
      end
      Burl::Attribution.process = client == "ui" ? Burl::Attribution.person("ui") : Burl::Attribution.agent("lane-x")
      yield root
    ensure
      Burl::Attribution.process = saved_process
      Burl::Attribution.identity = saved_identity
    end
  end
end

private def kcw_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

# Every write row: its id, author, client, and the key it is signed under.
private def kcw_writes(db : Burl::Database) : Array({String, String, String, String?})
  db.db.query_all("SELECT write_id, author, client, key_fingerprint FROM attribution_writes ORDER BY rowid",
    as: {String, String, String, String?})
end

private def kcw_line_rows(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM line_attributions").as(Int64)
end

# The newest history row of a note: its kind, where it came from, by and at.
private def kcw_history(db : Burl::Database, stable_id : String) : {String, String?, String?, String}
  db.db.query_one("SELECT kind, via, by, at FROM note_log WHERE note = ? ORDER BY seq DESC LIMIT 1", stable_id,
    as: {String, String?, String?, String})
end

private def kcw_author(db : Burl::Database, stable_id : String, text : String) : Burl::Attribution::LineAuthor?
  Burl::Attribution.line_author(db.db, stable_id, text, nil)
end

describe "a kept change is added without a writer, as at launch" do
  it "adds a kept save with no write row, for a person with identity on" do
    kcw_file do |path, note, blocks|
      kcw_keep_save(path, note, blocks)
      kcw_process("ui", identity: true) do |root|
        kcw_open(path) do |db|
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes = Burl::Notes.new(db.db)
          notes.find(note.id).not_nil!.body.should eq("ONE\ntwo")
          kcw_history(db, note.stable_id).should eq({"save", "log", "ui", KCW_AT})
          kcw_writes(db).should be_empty
          kcw_line_rows(db).should eq(0)
          kcw_author(db, blocks[0].stable_id, "ONE").should be_nil

          # The same process's own save is recorded, and signed.
          notes.set_body(note.id, "ONE\nTWO")
          writes = kcw_writes(db)
          writes.map { |row| {row[1], row[2], row[3]} }.should eq([{"opener", "ui", root.not_nil!.fingerprint}])
          Burl::Attribution.verified_author(db.db, writes[0][0]).should eq("opener")
        end
      end
    end
  end

  it "adds a kept create with no write row for the new note's lines" do
    kcw_file do |path, _note, _blocks|
      stable_id = kcw_keep_create(path)
      kcw_process("ui", identity: true) do |root|
        kcw_open(path) do |db|
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes = Burl::Notes.new(db.db)
          made = notes.find(notes.resolve_stable_id(stable_id).not_nil!).not_nil!
          {made.title, made.body}.should eq({"Beta", "b one\nb two"})
          kcw_history(db, stable_id).should eq({"create", "log", "ui", KCW_AT})
          kcw_writes(db).should be_empty
          kcw_line_rows(db).should eq(0)

          notes.create(nil, "Gamma", body: "g one")
          kcw_writes(db).map { |row| {row[1], row[2], row[3]} }.should eq([{"opener", "ui", root.not_nil!.fingerprint}])
        end
      end
    end
  end

  it "adds a kept save with no row that names this computer, with identity off" do
    kcw_file do |path, note, blocks|
      kcw_keep_save(path, note, blocks)
      kcw_process("ui", identity: false) do |_root|
        kcw_open(path) do |db|
          Burl::WriteLog.replay!(db.db).should eq(1)
          notes = Burl::Notes.new(db.db)
          notes.find(note.id).not_nil!.body.should eq("ONE\ntwo")
          kcw_writes(db).should be_empty
          kcw_author(db, blocks[0].stable_id, "ONE").should be_nil

          notes.set_body(note.id, "ONE\nTWO")
          kcw_writes(db).map { |row| {row[1], row[2], row[3]} }.should eq([{Burl::Attribution.host, "ui", nil}])
        end
      end
    end
  end

  it "adds a kept save and a kept create with no write row, for a named agent with identity on" do
    kcw_file do |path, note, blocks|
      kcw_keep_save(path, note, blocks)
      stable_id = kcw_keep_create(path)
      kcw_process("mcp", identity: true) do |root|
        kcw_open(path) do |db|
          Burl::WriteLog.replay!(db.db).should eq(2)
          notes = Burl::Notes.new(db.db)
          notes.find(note.id).not_nil!.body.should eq("ONE\ntwo")
          notes.resolve_stable_id(stable_id).should_not be_nil
          kcw_writes(db).should be_empty
          kcw_line_rows(db).should eq(0)

          # The agent's own save is recorded under its name and signed by
          # its own key, which is not the person's.
          notes.set_body(note.id, "ONE\nTWO")
          writes = kcw_writes(db)
          writes.map { |row| {row[1], row[2]} }.should eq([{"lane-x", "mcp"}])
          writes[0][3].should_not be_nil
          writes[0][3].should_not eq(root.not_nil!.fingerprint)
          Burl::Attribution.verified_author(db.db, writes[0][0]).should eq("lane-x")
        end
      end
    end
  end

  it "still records and signs what the window's own queue lands" do
    kcw_file do |path, note, blocks|
      kcw_process("ui", identity: true) do |root|
        kcw_open(path) do |db|
          notes = Burl::Notes.new(db.db)
          entry = Burl::WriteLog::Entry.new(1_i64, KCW_AT, note.stable_id, "save",
            Burl::WriteLog.base_of(blocks), kcw_change(blocks).to_json, "ui")
          notes.land_queued!([entry], "queue_applied.kcw", 1_i64).should eq(1)
          notes.find(note.id).not_nil!.body.should eq("ONE\ntwo")
          kcw_history(db, note.stable_id).should eq({"save", "queue", "ui", KCW_AT})
          writes = kcw_writes(db)
          writes.map { |row| {row[1], row[2], row[3]} }.should eq([{"opener", "ui", root.not_nil!.fingerprint}])
          Burl::Attribution.verified_author(db.db, writes[0][0]).should eq("opener")
          kcw_author(db, blocks[0].stable_id, "ONE").not_nil!.signed.should be_true
        end
      end
    end
  end

  it "names nobody in a triggered run's reason for a kept save, and the person for their own" do
    with_scratch_path do |path|
      with_scratch_path("") do |state|
        Dir.mkdir_p(state)
        kcw_process("ui", identity: true) do |_root|
          db = Burl::Database.create(path)
          begin
            notes = Burl::Notes.new(db.db)
            trial = notes.create(nil, "Trial", "")
            page = notes.create(trial.id, "Page", "hi\nthere")
            notes.create(nil, "Log", "")
            recipe = notes.create(nil, "Count", body: "Recipe: Count\n  Trigger: the notes under [[Trial]] change\n" \
                                                      "  Add text \"ran\" to [[Log]]", format: "recipe")
            db.save
            acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
            acceptance.accept!(recipe.id)
            seen = Burl::Recipe::Trigger::Seen.new(path, state)
            Burl::Recipe::Trigger.accepted!(notes, seen, recipe)
            log = Burl::Recipe::Trigger::RunLog.new(db.db)
            writer = -> { JSON.parse(log.list(recipe.stable_id).first.detail)["because"]["changes"].as_a.first["writer"] }

            blocks = Burl::Blocks.new(db.db).of(page.id)
            kcw_keep_save(path, page, blocks, [{blocks[0].stable_id.as(String?), "HI"}, {blocks[1].stable_id.as(String?), "there"}])
            Burl::WriteLog.replay!(db.db).should eq(1)
            Burl::Recipe::Trigger.run_due!(notes, acceptance, log, seen, kcw_wall + 10.minutes).map(&.title).should eq(["Count"])
            writer.call.raw.should be_nil

            notes.set_body(page.id, "HI\nTHERE")
            Burl::Recipe::Trigger.run_due!(notes, acceptance, log, seen, kcw_wall + 2.hours).map(&.title).should eq(["Count"])
            {writer.call["author"].as_s, writer.call["here"].as_bool}.should eq({"opener", true})
          ensure
            db.close
          end
        end
      end
    end
  end
end
