require "./spec_helper"

# Notebook format v41 (plan 411, REVIEW 2247, SHADER-TRUST): `shader_writes`,
# new and empty, outside the hash. Helpers are prefixed `v41_`, since every
# backend spec shares one binary.

private def v41_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def v41_sql(db : DB::Database, name : String) : String?
  db.query_one?("SELECT sql FROM sqlite_schema WHERE name = ?", name, as: String)
end

# A file this build made, turned into one a v40 build would have left: no
# `shader_writes`, stamped 40.
private def v41_as_v40!(path : String) : Nil
  v41_raw(path) do |raw|
    raw.exec "DROP TABLE shader_writes"
    raw.exec "PRAGMA user_version = 40"
  end
end

# The tree's root hash, read through a handle (which migrates the file).
private def v41_root(path : String) : String
  db = Burl::Database.open(path)
  begin
    db.merkle.root_hash
  ensure
    db.close
  end
end

describe "Burl::Migrate to v41 (plan 411, REVIEW 2247, SHADER-TRUST)" do
  it "is this version or a later one" do
    Burl::Migrate::CURRENT_VERSION.should be >= 41
  end

  it "adds shader_writes, empty, to a v40 file, and moves no note's hash" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Kept", body: "a line")
        db.save
      ensure
        db.close
      end
      before = v41_root(path)
      v41_as_v40!(path)
      Burl::Database.open(path).close
      v41_raw(path) do |raw|
        v41_sql(raw, "shader_writes").should eq(Burl::Migrate::IDENTITY_DDL["shader_writes"])
        raw.scalar("SELECT COUNT(*) FROM shader_writes").should eq(0)
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
      end
      v41_root(path).should eq(before)
    end
  end

  it "changes nothing on a second open" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      before = v41_raw(path) { |raw| raw.query_all("SELECT name, sql FROM sqlite_schema ORDER BY name", as: {String, String?}) }
      Burl::Database.open(path).close
      v41_raw(path) { |raw| raw.query_all("SELECT name, sql FROM sqlite_schema ORDER BY name", as: {String, String?}) }.should eq(before)
    end
  end

  # A copy a v40 build made has no `shader_writes`; draining it is not a
  # foreign identity table, and brings its notes as any drain does.
  it "drains a copy a v40 build made" do
    with_scratch_path do |home_path|
      home = Burl::Database.create(home_path)
      begin
        with_scratch_path do |copy_path|
          # A note before the copy, so the two share a tree other than the
          # empty one (`Import::NoCommonRoot`).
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
          v41_as_v40!(copy_path)
          Burl::Import.apply!(home, copy_path, "v41-copy-device")
          Burl::Notes.new(home.db).all.map(&.title).should contain("From the copy")
        end
      ensure
        home.close
      end
    end
  end
end
