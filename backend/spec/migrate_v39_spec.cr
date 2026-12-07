require "./spec_helper"

# v39 (ADR-0066, plan 285 DELETEGUARD F1): `notes.deleted`, the deleted
# twins of the four note tags, and the conversion of notes deleted by
# position before the column existed.

private def v39_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# Each live note's tag, by title.
private def v39_tags(db : DB::Database) : Hash(String, String)
  db.query_all(<<-SQL, as: {String, String}).to_h
    SELECT n.title, substr(o.body, 1, instr(o.body, ','))
      FROM notes n JOIN note_hashes h ON h.note_id = n.id JOIN objects o ON o.hash = h.hash
    SQL
end

private def v39_hash(db : DB::Database, title : String) : String
  Burl::Merkle.hex(db.scalar(<<-SQL, title).as(Bytes))
    SELECT h.hash FROM note_hashes h JOIN notes n ON n.id = h.note_id WHERE n.title = ?
    SQL
end

# A file in D1's shape at v38: "Gone" and its child under the Deleted
# section, flagged `archived` as D1 flagged them, hashed as D1 hashed
# them (no `deleted` anywhere), and "Kept" outside. Built by the current
# build with `deleted` still 0, rehashed, then wound back: the column and
# its trigger mention removed, the version stamped 38.
private def v39_d1_shaped(path : String, reach : Bool = false) : String
  db = Burl::Database.create(path)
  kept_hash = ""
  begin
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Kept", "outside")
    gone = notes.create(nil, "Gone", "deleted the D1 way")
    notes.create(gone.id, "Gone child", "under it")
    db.db.exec <<-SQL, Burl::Deleted::SECTION_STABLE_ID
      INSERT INTO notes (parent_id, sort_key, title, body, format, stable_id)
      VALUES (NULL, 'z', 'Deleted', '', 'markdown', ?)
      SQL
    section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!
    db.db.exec "UPDATE notes SET parent_id = ? WHERE id = ?", section, gone.id
    db.db.exec "UPDATE notes SET archived = 1 WHERE title IN ('Gone', 'Gone child')"
    if reach
      settings = Burl::FileSettings.new(db.db, db.merkle)
      settings.set!(Burl::FileSettings.reach_key("top"), "3")
      settings.set!("theme", "dark")
    end
    Burl::Merkle.new(db.db).rebuild!
    db.save
    kept_hash = v39_hash(db.db, "Kept")
  ensure
    db.close
  end
  v39_raw(path) do |raw|
    raw.exec "DROP TRIGGER notes_set_updated_at"
    raw.exec <<-SQL
      CREATE TRIGGER notes_set_updated_at
          AFTER UPDATE OF parent_id, sort_key, title, body, icon, format, rich_spans, extension, archived ON notes
          FOR EACH ROW
          BEGIN
              UPDATE notes SET updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
              WHERE id = NEW.id;
          END
      SQL
    raw.exec "DROP INDEX notes_deleted_idx"
    raw.exec "ALTER TABLE notes DROP COLUMN deleted"
    raw.exec "PRAGMA user_version = 38"
  end
  kept_hash
end

# The live root's settings object (ADR-0040 §5): its hash, the root's
# edge at seq 0 when the root has pins, and its body.
private def v39_settings(db : DB::Database) : {String, String}
  hash, body = db.query_one(<<-SQL, Burl::Merkle::LIVE_ROOT, as: {Bytes, String})
    SELECT o.hash, o.body
      FROM merkle_roots r
      JOIN object_edges e ON e.parent_hash = r.hash AND e.seq = 0
      JOIN objects o ON o.hash = e.child_hash
     WHERE r.name = ? AND o.kind = 'settings'
    SQL
  {Burl::Merkle.hex(hash), body}
end

describe "Burl::Migrate to v39 (ADR-0066)" do
  # v40 (plan 411) came after it; a file opened here goes on to the current one.
  it "is at or below the current version" do
    Burl::Migrate::CURRENT_VERSION.should be >= 39
  end

  it "sets up the D1-shaped fixture as a v38 file with no deleted column" do
    with_scratch_path do |path|
      v39_d1_shaped(path)
      v39_raw(path) do |raw|
        raw.scalar("SELECT count(*) FROM pragma_table_info('notes') WHERE name = 'deleted'").as(Int64).should eq(0)
        raw.scalar("PRAGMA user_version").as(Int64).should eq(38)
        v39_tags(raw)["Gone"].should eq("12:burl-note-v7,")
      end
    end
  end

  it "converts notes deleted by position, and rehashes only what is in Deleted" do
    with_scratch_path do |path|
      kept_hash = v39_d1_shaped(path)
      db = Burl::Database.open(path)
      begin
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        rows = db.db.query_all("SELECT title, archived, deleted FROM notes", as: {String, Int64, Int64})
          .to_h { |(title, archived, deleted)| {title, {archived, deleted}} }
        rows["Gone"].should eq({0_i64, 1_i64})
        rows["Gone child"].should eq({0_i64, 1_i64})
        rows["Deleted"].should eq({0_i64, 1_i64})
        rows["Kept"].should eq({0_i64, 0_i64})

        tags = v39_tags(db.db)
        tags["Gone"].should eq("13:burl-note-v11,")
        tags["Gone child"].should eq("13:burl-note-v11,")
        tags["Deleted"].should eq("13:burl-note-v11,")
        tags["Kept"].should eq("12:burl-note-v7,")
        v39_hash(db.db, "Kept").should eq(kept_hash)
      ensure
        db.close
      end
    end
  end

  # G5 (plan 1857) keeps a binding's reach in `file_settings` as
  # `decor.reach.<region>`. v39 touches `notes` alone, and the rebuild
  # after it reads `file_settings` as it is, so the pins come through
  # and their settings object keeps its bytes and its hash.
  it "carries the file's pins, decor.reach keys among them, through unchanged" do
    with_scratch_path do |path|
      v39_d1_shaped(path, reach: true)
      before = v39_raw(path) { |raw| v39_settings(raw) }
      before[1].should contain("decor.reach.top")

      db = Burl::Database.open(path)
      begin
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
        Burl::FileSettings.reaches(db.db).should eq({"top" => 3})
        db.db.scalar("SELECT value FROM file_settings WHERE key = 'theme'").should eq("dark")
        v39_settings(db.db).should eq(before)
        v39_tags(db.db)["Gone"].should eq("13:burl-note-v11,")
      ensure
        db.close
      end
    end
  end

  it "converts once: a second open changes nothing" do
    with_scratch_path do |path|
      v39_d1_shaped(path)
      Burl::Database.open(path).close
      before = v39_raw(path) { |raw| v39_tags(raw).keys.map { |t| {t, v39_hash(raw, t)} } }
      Burl::Database.open(path).close
      after = v39_raw(path) { |raw| v39_tags(raw).keys.map { |t| {t, v39_hash(raw, t)} } }
      after.sort.should eq(before.sort)
    end
  end

  # The guard an older build runs (ADR-0052, extended by ADR-0066): it
  # sweeps objects in tags it does not read, and the trigger stored in the
  # file refuses to let a deleted twin go that way.
  it "refuses a raw delete of a deleted twin object outside the collectors" do
    with_scratch_path do |path|
      v39_d1_shaped(path)
      Burl::Database.open(path).close
      # The abort surfaces when the statement is finalised, so the raise is
      # awaited around the whole connection.
      expect_raises(Exception, /NEWER burl/) do
        v39_raw(path) { |raw| raw.exec "DELETE FROM objects WHERE substr(body, 1, 17) = '13:burl-note-v11,'" }
      end
      v39_raw(path) do |raw|
        raw.scalar("SELECT count(*) FROM objects WHERE substr(body, 1, 17) = '13:burl-note-v11,'").as(Int64).should be > 0
      end
    end
  end
end
