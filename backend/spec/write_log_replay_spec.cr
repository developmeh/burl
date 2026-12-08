require "./spec_helper"

# WLOG-4 (plan 2320, ADR-0070 section 4): a burl that opened its home
# file to write replays the saves an older burl kept in the write log.
# Until WLOG-5, only an entry whose base is exactly the note's current
# lines replays; every other entry stays. Only the three opens that mean
# to write call it, so no opener, copy, fork, sync or import path does.

private def wlr_raw(path : String, &)
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |raw| yield raw }
end

private def wlr_entries(path : String) : Int64
  wlr_raw(path) { |raw| raw.scalar("SELECT COUNT(*) FROM write_log").as(Int64) }
end

private def wlr_lines(db : Burl::Database, id : Int64) : Array(Burl::Blocks::Block)
  Burl::Blocks.new(db.db).of(id)
end

# An entry as an older burl appends it: `base` the given pairs (or the
# unknown marker), `change` the given lines, at a fixed time.
private def wlr_keep(path : String, stable_id : String, base : String,
                     change : Array({String?, String}), at : String = "2026-12-07T10:00:00.000Z",
                     by : String? = nil) : Nil
  wlr_raw(path) do |raw|
    raw.exec "INSERT INTO write_log (at, note, kind, base, change, by, writer) VALUES (?, ?, 'save', ?, ?, ?, 'spec')",
      at, stable_id, base, change.to_json, by
  end
end

private def wlr_base(blocks : Array(Burl::Blocks::Block)) : String
  Burl::WriteLog.base_of(blocks)
end

# A file with note Alpha ("one\ntwo"), closed, and its path and note.
private def wlr_file(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    note = Burl::Notes.new(db.db).create(nil, "Alpha", body: "one\ntwo")
    blocks = wlr_lines(db, note.id)
    db.save
    db.close
    yield path, note, blocks
  end
end

private def wlr_open(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db, Burl::Notes.new(db.db)
  ensure
    db.close
  end
end

describe "replaying the write log (WLOG-4)" do
  it "puts a save kept by WLOG-2's own path into its note on the next open that means to write" do
    wlr_file do |path, note, _blocks|
      wlr_open(path) do |db, notes|
        read = wlr_lines(db, note.id)
        wlr_raw(path) { |raw| raw.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
        Burl::NoteLog.by = "mcp:spec"
        begin
          expect_raises(Burl::KeptInLog) { notes.merge_body(note.id, "one\nTWO", read) }
        ensure
          Burl::NoteLog.by = nil
        end
      end
      at = wlr_raw(path) { |raw| raw.scalar("SELECT at FROM write_log").as(String) }
      wlr_raw(path) { |raw| raw.exec "DROP TABLE from_a_newer_burl" }

      wlr_open(path) do |db, notes|
        notes.find(note.id).not_nil!.body.should eq("one\ntwo") # an open alone replays nothing
        Burl::WriteLog.replay!(db.db).should eq(1)
        notes.find(note.id).not_nil!.body.should eq("one\nTWO")
        wlr_entries(path).should eq(0)
        row = wlr_raw(path) do |raw|
          raw.query_one("SELECT seq, kind, via, by, at FROM note_log WHERE note = ? ORDER BY seq DESC LIMIT 1",
            note.stable_id, as: {Int64, String, String?, String?, String})
        end
        row[1].should eq("save")
        row[2].should eq("log")
        row[3].should eq("mcp:spec")
        row[4].should eq(at)
        Burl::NoteLog.by.should be_nil # the override is put back
        Burl::NoteLog.via.should be_nil

        # Roll back undoes it like any other save.
        before = wlr_raw(path) do |raw|
          raw.query_one("SELECT seq FROM note_log WHERE note = ? AND seq < ? ORDER BY seq DESC LIMIT 1",
            note.stable_id, row[0], as: Int64)
        end
        notes.roll_back!(note.id, before).should be_true
        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
      end
    end
  end

  it "applies nothing twice: a second replay finds no entry and changes nothing" do
    wlr_file do |path, note, blocks|
      wlr_keep(path, note.stable_id, wlr_base(blocks), [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}])
      wlr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(1)
        logged = wlr_raw(path) { |raw| raw.scalar("SELECT COUNT(*) FROM note_log").as(Int64) }
        Burl::WriteLog.replay!(db.db).should eq(0)
        notes.find(note.id).not_nil!.body.should eq("ONE\ntwo")
        wlr_raw(path) { |raw| raw.scalar("SELECT COUNT(*) FROM note_log").as(Int64) }.should eq(logged)
      end
    end
  end

  it "leaves an entry whose base is unknown, and the note as it is (WLOG-5 asks about it)" do
    wlr_file do |path, note, _blocks|
      wlr_keep(path, note.stable_id, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), "replaced"}])
      wlr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(0)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
        wlr_entries(path).should eq(1)
      end
    end
  end

  it "leaves an entry whose base the note has moved past, and the newer text" do
    wlr_file do |path, note, blocks|
      wlr_keep(path, note.stable_id, wlr_base(blocks), [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}])
      wlr_open(path) do |db, notes|
        notes.set_body(note.id, "one\ntwo\nthree")
        Burl::WriteLog.replay!(db.db).should eq(0)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo\nthree")
        wlr_entries(path).should eq(1)
      end
    end
  end

  it "leaves an entry for a note in Deleted" do
    wlr_file do |path, note, blocks|
      wlr_keep(path, note.stable_id, wlr_base(blocks), [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}])
      wlr_open(path) do |db, notes|
        Burl::Deleted.trash!(notes, note.id)
        Burl::WriteLog.replay!(db.db).should eq(0)
        wlr_entries(path).should eq(1)
      end
    end
  end

  it "replays in the order the entries were kept" do
    wlr_file do |path, note, blocks|
      first = [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}]
      wlr_keep(path, note.stable_id, wlr_base(blocks), first, at: "2026-12-07T10:00:00.000Z")
      # The second was read after the first: its base is the first's change.
      second_base = first.map { |(id, text)| [id, text] }.to_json
      wlr_keep(path, note.stable_id, second_base, [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "TWO"}],
        at: "2026-12-07T10:00:01.000Z")
      # Kept out of seq order, so `at` is what orders them.
      wlr_raw(path) { |raw| raw.exec "UPDATE write_log SET seq = 10 + (3 - seq)" }
      wlr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(2)
        notes.find(note.id).not_nil!.body.should eq("ONE\nTWO")
      end
    end
  end

  it "leaves the log alone on a file this build may not write" do
    wlr_file do |path, note, blocks|
      wlr_keep(path, note.stable_id, wlr_base(blocks), [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}])
      wlr_raw(path) { |raw| raw.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
      wlr_open(path) do |db, notes|
        Burl::WriteLog.replay!(db.db).should eq(0)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
      end
      wlr_entries(path).should eq(1)
    end
  end

  describe "no open but the three that mean to write replays" do
    it "leaves an entry through Database.open, a read-only open_reader, a query-only one and open_or_hold" do
      wlr_file do |path, note, blocks|
        wlr_keep(path, note.stable_id, wlr_base(blocks), [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}])
        Burl::Database.open(path).close
        Burl::Database.open_reader(path, read_only: true).close
        Burl::Database.open_reader(path, query_only: true).close
        Burl::Database.open_or_hold(path).close
        wlr_entries(path).should eq(1)
        wlr_open(path) { |_db, notes| notes.find(note.id).not_nil!.body.should eq("one\ntwo") }
      end
    end

    it "leaves the home file's entry through an import dry run, whose mirror is a VACUUM of it" do
      wlr_file do |path, note, blocks|
        with_scratch_path do |copy_path|
          wlr_open(path) { |db, _notes| db.publish_copy_to(copy_path) }
          wlr_keep(path, note.stable_id, wlr_base(blocks), [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}])
          wlr_open(path) do |db, notes|
            Burl::Import.report(db, copy_path)
            notes.find(note.id).not_nil!.body.should eq("one\ntwo")
          end
          wlr_entries(path).should eq(1)
        end
      end
    end

    # burl-ui's two are held to the same rule by ui/spec/write_log_replay_callers_spec.cr:
    # this suite's sandbox has no ui/src.
    it "is called from burl-mcp's start and from nowhere else in the backend" do
      src = File.expand_path("../src", __DIR__)
      callers = [] of String
      Dir.glob("#{src}/**/*.cr").each do |file|
        File.each_line(file) do |line|
          callers << file.sub("#{src}/", "") if line.includes?("WriteLog.replay!(") && !line.strip.starts_with?("#")
        end
      end
      callers.sort.should eq(["mcp.cr"])
    end
  end

  describe "copies" do
    it "carry no entries: a published copy and a sync snapshot start with an empty log" do
      wlr_file do |path, note, blocks|
        wlr_keep(path, note.stable_id, Burl::WriteLog::UNKNOWN_BASE, [{nil.as(String?), "x"}])
        with_scratch_path do |copy_path|
          with_scratch_path do |snapshot_path|
            wlr_open(path) do |db, _notes|
              db.publish_copy_to(copy_path)
              db.publish_snapshot_to(snapshot_path)
            end
            wlr_entries(copy_path).should eq(0)
            wlr_entries(snapshot_path).should eq(0)
            wlr_entries(path).should eq(1)
          end
        end
      end
    end
  end
end
