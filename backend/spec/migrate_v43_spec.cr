require "./spec_helper"

# Format v43 (plan 280, MR-PANE, note 1068): `imports.source_name`,
# `applied_notes` and `applied_blocks`, for the proposal pane's header and
# counts. Outside the hash. Helpers are prefixed `v43_`, since every backend
# spec shares one binary.

private def v43_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private V43_COLUMNS = %w[source_name applied_notes applied_blocks]

private def v43_columns(raw : DB::Database) : Array(String)
  raw.query_all("SELECT name FROM pragma_table_info('imports')", as: String)
end

private def v43_root(path : String) : String
  db = Burl::Database.open(path)
  begin
    db.merkle.root_hash
  ensure
    db.close
  end
end

describe "Burl::Migrate to v43 (plan 280, MR-PANE)" do
  it "is the current version or older" do
    Burl::Migrate::CURRENT_VERSION.should be >= 43
  end

  it "adds the three imports columns to a v42 file, NULL on old rows, and moves no note's hash" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Notes.new(db.db).create(nil, "Kept", body: "a line")
        db.save
      ensure
        db.close
      end
      before = v43_root(path)
      v43_raw(path) do |raw|
        V43_COLUMNS.each { |name| raw.exec "ALTER TABLE imports DROP COLUMN #{name}" }
        raw.exec "PRAGMA user_version = 42"
        (v43_columns(raw) & V43_COLUMNS).should be_empty
      end
      Burl::Database.open(path).close
      v43_raw(path) do |raw|
        (v43_columns(raw) & V43_COLUMNS).should eq(V43_COLUMNS)
        raw.scalar("PRAGMA user_version").as(Int64).should eq(Burl::Migrate::CURRENT_VERSION)
      end
      v43_root(path).should eq(before)
    end
  end
end
