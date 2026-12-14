require "./spec_helper"

# The note log (ADR-0067, plan 285 DELETEGUARD F2): one row per change
# this machine's own writers make, outside the hash, a root for garbage
# collection, read by Restore, and left out of every copy of the file.

# "Parent" with a child, and "Other", in a fresh notebook, with the log
# their three `create` rows wrote emptied, so an example sees only its
# own rows.
private def nl_world(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    parent = notes.create(nil, "Parent", "body")
    child = notes.create(parent.id, "Child", "body")
    other = notes.create(nil, "Other", "body")
    db.db.exec "DELETE FROM note_log"
    yield db, notes, parent, child, other
  end
end

private def nl_rows(db : Burl::Database) : Array({String, String, String?, String?, String?})
  db.db.query_all(<<-SQL, as: {String, String, Bytes?, String?, String?})
    SELECT note, kind, version, from_parent, from_sort_key FROM note_log ORDER BY seq
    SQL
    .map { |(note, kind, version, parent, key)| {note, kind, version.try { |v| Burl::Merkle.hex(v) }, parent, key} }
end

private def nl_hash(db : Burl::Database, id : Int64) : String
  Burl::Merkle.hex(db.db.scalar("SELECT hash FROM note_hashes WHERE note_id = ?", id).as(Bytes))
end

private def nl_object?(db : Burl::Database, hash : String) : Bool
  db.db.scalar("SELECT count(*) FROM objects WHERE hash = ?", Burl::Merkle.bin(hash)).as(Int64) > 0
end

describe Burl::NoteLog do
  it "is in a fresh notebook, and a file stamped 39 without it gains it with its index" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.scalar("SELECT count(*) FROM sqlite_schema WHERE name IN ('note_log', 'note_log_note_idx')").should eq(2)
        raw.exec "DROP TABLE note_log"
        # Stamped 39 by hand: a fresh file is at the current format, 40
        # since plan 411's trust tables, and the case is a v39 file.
        raw.exec "PRAGMA user_version = 39"
      ensure
        raw.close
      end
      Burl::Database.open(path).close
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        raw.scalar("SELECT count(*) FROM sqlite_schema WHERE name IN ('note_log', 'note_log_note_idx')").should eq(2)
      ensure
        raw.close
      end
    end
  end

  it "logs a rename with the version it left, and a rename to the same title not at all" do
    nl_world do |db, notes, parent, _child, _other|
      notes.rename(parent.id, "Parent")
      nl_rows(db).should be_empty
      notes.rename(parent.id, "Renamed")
      nl_rows(db).should eq([{parent.stable_id, "rename", nl_hash(db, parent.id), nil, nil}])
    end
  end

  it "logs a move with where it came from, the top of the tree as a nil parent" do
    nl_world do |db, notes, parent, child, other|
      notes.move(other.id, parent.id, "m")
      notes.move(child.id, nil, "n")
      nl_rows(db).should eq([
        {other.stable_id, "move", nl_hash(db, other.id), nil, other.sort_key},
        {child.stable_id, "move", nl_hash(db, child.id), parent.stable_id, child.sort_key},
      ])
    end
  end

  it "reads one note's rows back oldest first, with who made each (the history view's read)" do
    nl_world do |db, notes, parent, child, other|
      notes.rename(parent.id, "First")
      notes.move(other.id, parent.id, "m")
      Burl::NoteLog.by = "mcp:spec"
      begin
        notes.rename(parent.id, "Second")
      ensure
        Burl::NoteLog.by = nil
      end
      second = nl_hash(db, parent.id)
      notes.move(child.id, nil, "n")
      entries = Burl::NoteLog.entries(db.db, parent.stable_id)
      entries.map { |e| {e.note, e.kind, e.by} }.should eq([
        {parent.stable_id, "rename", nil},
        {parent.stable_id, "rename", "mcp:spec"},
      ])
      entries[0].seq.should be < entries[1].seq
      entries[1].version.should eq(second)
      entries[1].version.should_not eq(nl_hash(db, parent.id)) # moving the child out changed it since
      entries[1].at.should match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/)
      Burl::NoteLog.entries(db.db, other.stable_id).map(&.from_sort_key).should eq([other.sort_key])
    end
  end

  it "logs a delete with its old place and its deleted twin, and a restore once" do
    nl_world do |db, notes, parent, child, _other|
      Burl::Deleted.trash!(notes, child.id)
      twin = nl_hash(db, child.id)
      Burl::Deleted.restore!(notes, child.id)
      nl_rows(db).should eq([
        {child.stable_id, "delete", twin, parent.stable_id, child.sort_key},
        {child.stable_id, "restore", nl_hash(db, child.id), nil, nil},
      ])
    end
  end

  it "logs the undo of a delete as a restore" do
    nl_world do |db, notes, _parent, child, _other|
      trashed = Burl::Deleted.trash!(notes, child.id)
      Burl::Deleted.untrash!(notes, trashed)
      nl_rows(db).map { |r| r[1] }.should eq(["delete", "restore"])
    end
  end

  it "restores a note to its old place from the log once the history point is gone" do
    nl_world do |db, notes, parent, child, _other|
      Burl::Deleted.trash!(notes, child.id)
      db.db.exec "DELETE FROM merkle_roots WHERE kind = 'history'"
      Burl::Deleted.old_place(notes, child.stable_id).should be_nil

      restored = Burl::Deleted.restore!(notes, child.id)
      restored.parent_id.should eq(parent.id)
      notes.find(child.id).not_nil!.sort_key.should eq(child.sort_key)
    end
  end

  it "logs a create, and a save for each body write that changes the note (HV1)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Saved", "one")
      created = nl_hash(db, note.id)
      notes.set_body(note.id, "one")
      notes.set_body(note.id, "two")
      two = nl_hash(db, note.id)
      notes.append_body(note.id, "three")
      three = nl_hash(db, note.id)
      notes.set_body_lines(note.id, [{nil, "four"}] of {String?, String})
      four = nl_hash(db, note.id)
      nl_rows(db).should eq([
        {note.stable_id, "create", created, nil, nil},
        {note.stable_id, "save", two, nil, nil},
        {note.stable_id, "save", three, nil, nil},
        {note.stable_id, "save", four, nil, nil},
      ])
    end
  end

  it "thins versions past 30 days to each note's last of each day, in the zone it is given (HV1)" do
    nl_world do |db, _notes, parent, _child, other|
      zone = Time::Location.fixed("spec", -5 * 3600)
      now = Time.utc(2026, 12, 4, 12, 0, 0)
      day = Time.local(2026, 10, 20, location: zone)
      rows = [
        {parent.stable_id, day + 9.hours, 1},               # not that day's last: cleared
        {parent.stable_id, day + 23.hours + 30.minutes, 2}, # that day's last, 04:30 UTC the next day
        {parent.stable_id, day + 1.day + 8.hours, 3},       # the next local day's only row
        {other.stable_id, day + 10.hours, 4},               # another note's own day
        {parent.stable_id, now - 2.days, 5},                # inside 30 days: every save is kept
        {parent.stable_id, now - 2.days + 1.minute, 6},
      ]
      rows.each do |(note, at, n)|
        db.db.exec "INSERT INTO note_log (at, note, kind, version) VALUES (?, ?, 'save', ?)",
          at.to_utc.to_s("%Y-%m-%dT%H:%M:%S.%LZ"), note, Bytes.new(32, n.to_u8)
      end
      db.merkle.prune_history!(100, 365, now: now, location: zone)
      kept = db.db.query_all("SELECT version FROM note_log ORDER BY seq", as: Bytes?).map { |v| v.try(&.[0].to_i) }
      kept.should eq([nil, 2, 3, 4, 5, 6])
      db.db.scalar("SELECT count(*) FROM note_log").should eq(6)
    end
  end

  it "clears more than one batch of versions past 30 days, five hundred rows to a statement" do
    nl_world do |db, _notes, parent, _child, _other|
      zone = Time::Location.fixed("spec", 0)
      now = Time.utc(2026, 12, 4, 12, 0, 0)
      day = Time.utc(2026, 10, 20, 0, 0, 0)
      502.times do |i|
        db.db.exec "INSERT INTO note_log (at, note, kind, version) VALUES (?, ?, 'save', ?)",
          (day + i.seconds).to_s("%Y-%m-%dT%H:%M:%S.%LZ"), parent.stable_id, Bytes.new(32, 1_u8)
      end
      Burl::NoteLog.thin!(db.db, now, zone).should eq(501)
      db.db.scalar("SELECT count(*) FROM note_log WHERE note = ? AND at < '2026-11-01' AND version IS NOT NULL", parent.stable_id).should eq(1)
      db.db.scalar("SELECT max(seq) FROM note_log WHERE note = ? AND at < '2026-11-01' AND version IS NOT NULL", parent.stable_id)
        .should eq(db.db.scalar("SELECT max(seq) FROM note_log WHERE note = ? AND at < '2026-11-01'", parent.stable_id))
    end
  end

  it "keeps no version of a note removed without a purge, such as an undone create (HV1)" do
    nl_world do |db, notes, parent, child, other|
      notes.set_body(parent.id, "saved")
      notes.set_body(child.id, "saved")
      notes.set_body(other.id, "saved")
      notes.delete(parent.id)
      nl_rows(db).map { |r| {r[0], r[2].nil?} }.should eq([
        {parent.stable_id, true},
        {child.stable_id, true},
        {other.stable_id, false},
      ])
    end
  end

  it "restores a thinned delete to its old place once the history point is gone (HV1)" do
    nl_world do |db, notes, parent, child, _other|
      Burl::Deleted.trash!(notes, child.id)
      noon = Time.utc.at_beginning_of_day - 40.days + 12.hours
      db.db.exec "UPDATE note_log SET at = ?", noon.to_s("%Y-%m-%dT%H:%M:%S.%LZ")
      db.db.exec "INSERT INTO note_log (at, note, kind, version) VALUES (?, ?, 'save', ?)",
        (noon + 1.hour).to_s("%Y-%m-%dT%H:%M:%S.%LZ"), child.stable_id, Burl::Merkle.bin(nl_hash(db, child.id))
      db.merkle.prune_history!(0, 0, location: Time::Location::UTC)
      nl_rows(db).first.should eq({child.stable_id, "delete", nil, parent.stable_id, child.sort_key})
      Burl::Deleted.old_place(notes, child.stable_id).should be_nil

      restored = Burl::Deleted.restore!(notes, child.id)
      restored.parent_id.should eq(parent.id)
      notes.find(child.id).not_nil!.sort_key.should eq(child.sort_key)
    end
  end

  it "logs a purge for the note and its subtree, and clears their versions" do
    nl_world do |db, notes, parent, child, _other|
      notes.rename(child.id, "Child renamed")
      Burl::Deleted.trash!(notes, parent.id)
      Burl::Deleted.purge!(notes, parent.id)
      rows = nl_rows(db)
      rows.map { |r| {r[0], r[1]} }.should eq([
        {child.stable_id, "rename"},
        {parent.stable_id, "delete"},
        {parent.stable_id, "purge"},
        {child.stable_id, "purge"},
      ])
      rows.map { |r| r[2] }.should eq([nil, nil, nil, nil])
    end
  end

  it "logs a purge for everything Empty Deleted removes" do
    nl_world do |db, notes, parent, child, other|
      Burl::Deleted.trash!(notes, parent.id)
      Burl::Deleted.trash!(notes, other.id)
      Burl::Deleted.empty!(notes).should eq(3)
      nl_rows(db).select { |r| r[1] == "purge" }.map(&.[0]).sort.should eq(
        [parent.stable_id, child.stable_id, other.stable_id].sort)
      nl_rows(db).all? { |r| r[2].nil? }.should be_true
    end
  end

  it "keeps a version only the log names through garbage collection" do
    nl_world do |db, notes, parent, _child, _other|
      notes.rename(parent.id, "First")
      first = nl_hash(db, parent.id)
      notes.rename(parent.id, "Second")
      db.db.exec "DELETE FROM merkle_roots WHERE name <> ?", Burl::Merkle::LIVE_ROOT
      db.merkle.gc!
      nl_object?(db, first).should be_true

      db.db.exec "UPDATE note_log SET version = NULL"
      db.merkle.gc!
      nl_object?(db, first).should be_false
    end
  end

  it "leaves the log out of a Save As copy, whose first compaction frees what only the log kept" do
    nl_world do |db, notes, parent, _child, _other|
      notes.rename(parent.id, "First")
      first = nl_hash(db, parent.id)
      notes.rename(parent.id, "Second")
      db.db.exec "DELETE FROM merkle_roots WHERE name <> ?", Burl::Merkle::LIVE_ROOT
      with_scratch_path do |copy_path|
        db.save_copy_to(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          copy.db.scalar("SELECT count(*) FROM note_log").should eq(0)
          copy.db.scalar("SELECT count(*) FROM objects WHERE hash = ?", Burl::Merkle.bin(first)).should eq(1)
          copy.compact!
          copy.db.scalar("SELECT count(*) FROM objects WHERE hash = ?", Burl::Merkle.bin(first)).should eq(0)
          copy.db.scalar("SELECT count(*) FROM notes").should eq(db.db.scalar("SELECT count(*) FROM notes"))
        ensure
          copy.close
        end
      end
      nl_rows(db).size.should eq(2)
    end
  end

  it "keeps a row and clears its version when an open drops the object as superseded" do
    nl_world do |db, notes, parent, _child, _other|
      notes.rename(parent.id, "Renamed")
      old = Bytes.new(32, 7_u8)
      db.db.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', 16, 'burl-note-v5,x,')", old
      db.db.exec "UPDATE note_log SET version = ?", old
      notices = IO::Memory.new
      Burl::Migrate.notices = notices
      begin
        Burl::Migrate.run(db.db)
      ensure
        Burl::Migrate.notices = STDERR
      end
      db.db.query_one?("SELECT 1 FROM objects WHERE hash = ?", old, as: Int32).should be_nil
      nl_rows(db).should eq([{parent.stable_id, "rename", nil, nil, nil}])
    end
  end

  it "writes the log's table and none of its rows into the SQL export" do
    nl_world do |db, notes, parent, _child, _other|
      notes.rename(parent.id, "Renamed")
      with_scratch_path(".sql") do |sql_path|
        db.export_sql(sql_path)
        dump = File.read(sql_path)
        dump.should contain("CREATE TABLE note_log")
        dump.should_not contain("INSERT INTO note_log")
        dump.should_not contain(%(INSERT INTO "note_log"))
      end
    end
  end
end
