require "./spec_helper"

# Notebook format v42 (plan 2320, ADR-0070, WLOG-1): `write_log`, new and
# empty, and `note_log.via`. Both outside the hash. Helpers are prefixed
# `v42_`, since every backend spec shares one binary.

private def v42_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def v42_sql(db : DB::Database, name : String) : String?
  db.query_one?("SELECT sql FROM sqlite_schema WHERE name = ?", name, as: String)
end

private def v42_columns(db : DB::Database, table : String) : Array(String)
  db.query_all("SELECT name FROM pragma_table_info(?)", table, as: String)
end

# A file this build made, turned into one a v41 build would have left: no
# `write_log`, no `note_log.via`, stamped 41.
private def v42_as_v41!(path : String) : Nil
  v42_raw(path) do |raw|
    raw.exec "DROP TABLE write_log"
    raw.exec "ALTER TABLE note_log DROP COLUMN via"
    raw.exec "PRAGMA user_version = 41"
  end
end

# Every schema object and column a file holds, as `SchemaKnowledge`'s
# guard counts them: `"table write_log"`, `"column note_log.via"`.
private def v42_declared(db : DB::Database) : Set(String)
  found = Set(String).new
  tables = [] of String
  db.query("SELECT type, name FROM sqlite_schema WHERE name NOT LIKE 'sqlite\\_%' ESCAPE '\\'") do |rs|
    rs.each do
      type, name = rs.read(String), rs.read(String)
      found << "#{type} #{name}"
      tables << name if type == "table"
    end
  end
  tables.each { |table| v42_columns(db, table).each { |col| found << "column #{table}.#{col}" } }
  found
end

# The tree's root hash, read through a handle (which migrates the file).
private def v42_root(path : String) : String
  db = Burl::Database.open(path)
  begin
    db.merkle.root_hash
  ensure
    db.close
  end
end

describe "Burl::Migrate to v42 (plan 2320, ADR-0070, WLOG-1)" do
  it "is this version or a later one" do
    Burl::Migrate::CURRENT_VERSION.should be >= 42
  end

  it "adds write_log, empty, and note_log.via to a v41 file, and moves no note's hash" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Kept", body: "a line")
        db.save
      ensure
        db.close
      end
      before = v42_root(path)
      logged = v42_raw(path) { |raw| raw.scalar("SELECT COUNT(*) FROM note_log").as(Int64) }
      logged.should be > 0
      v42_as_v41!(path)
      Burl::Database.open(path).close
      v42_raw(path) do |raw|
        v42_sql(raw, "write_log").should eq(Burl::Migrate::WRITE_LOG_DDL)
        raw.scalar("SELECT COUNT(*) FROM write_log").should eq(0)
        v42_columns(raw, "note_log").last.should eq("via")
        # The rows the note's create wrote are kept, each with no `via`:
        # every one was written directly.
        raw.scalar("SELECT COUNT(*) FROM note_log").should eq(logged)
        raw.scalar("SELECT COUNT(*) FROM note_log WHERE via IS NOT NULL").should eq(0)
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
      end
      v42_root(path).should eq(before)
    end
  end

  # ADR-0070 section 3: the table is frozen, so a fresh file's and a
  # migrated file's must be the same table, and the same as the constant
  # the step creates it from.
  it "creates the same write_log and note_log in a fresh file as in a migrated one" do
    with_scratch_path do |fresh|
      Burl::Database.create(fresh).close
      with_scratch_path do |migrated|
        Burl::Database.create(migrated).close
        v42_as_v41!(migrated)
        Burl::Database.open(migrated).close
        fresh_cols = v42_raw(fresh) { |raw| {v42_columns(raw, "write_log"), v42_columns(raw, "note_log")} }
        v42_raw(migrated) { |raw| {v42_columns(raw, "write_log"), v42_columns(raw, "note_log")} }.should eq(fresh_cols)
        fresh_cols[0].should eq(%w[seq at note kind base change from_parent from_sort_key by writer])
      end
    end
  end

  it "changes nothing on a second open" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      before = v42_raw(path) { |raw| raw.query_all("SELECT name, sql FROM sqlite_schema ORDER BY name", as: {String, String?}) }
      Burl::Database.open(path).close
      v42_raw(path) { |raw| raw.query_all("SELECT name, sql FROM sqlite_schema ORDER BY name", as: {String, String?}) }.should eq(before)
    end
  end

  # ADR-0025 unchanged: a v41 build declares exactly what a v41 file holds
  # (`migrate_spec` holds a migrated file's schema against a fresh one's),
  # so what a v42 file holds beyond a v41 file is what a v41 build's guard
  # reports as unknown, and any of it opens the file read-only there.
  it "holds a table and a column a v41 build does not declare, so a v41 build opens it read-only" do
    with_scratch_path do |v42|
      Burl::Database.create(v42).close
      with_scratch_path do |v41|
        Burl::Database.create(v41).close
        v42_as_v41!(v41)
        extra = v42_raw(v42) { |raw| v42_declared(raw) } - v42_raw(v41) { |raw| v42_declared(raw) }
        write_log_columns = %w[seq at note kind base change from_parent from_sort_key by writer]
        expected = ["column note_log.via", "table write_log"] + write_log_columns.map { |col| "column write_log.#{col}" }
        extra.to_a.sort.should eq(expected.sort)
      end
      # And this build declares both, so it opens its own file writable.
      db = Burl::Database.open(v42)
      begin
        Burl::SchemaKnowledge.unknown_objects_for(db.db).should be_empty
        Burl::SchemaKnowledge.declares?("table", "write_log").should be_true
      ensure
        db.close
      end
    end
  end

  # A copy a v41 build made has neither; draining it brings its notes as
  # any drain does, and its missing log is not a foreign table.
  it "drains a copy a v41 build made" do
    with_scratch_path do |home_path|
      home = Burl::Database.create(home_path)
      begin
        with_scratch_path do |copy_path|
          Burl::Notes.new(home.db).create(nil, "Before the copy", body: "x")
          home.save
          home.db.exec "VACUUM INTO ?", copy_path
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).create(nil, "From the copy", body: "x")
            copy.save
          ensure
            copy.close
          end
          v42_as_v41!(copy_path)
          Burl::Import.apply!(home, copy_path, "v42-copy-device")
          Burl::Notes.new(home.db).all.map(&.title).should contain("From the copy")
        end
      ensure
        home.close
      end
    end
  end
end
