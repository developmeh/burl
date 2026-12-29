require "./spec_helper"

# `Database.open(path, migrate: false)`: a notebook that is not of this
# build's format is left as it was found, byte for byte.

private def pragma(path : String, sql : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
    raw.scalar(sql)
  end
end

private def with_path(&)
  path = File.tempname("no-migrate", ".burl")
  begin
    yield path
  ensure
    {"", "-wal", "-shm", "-journal"}.each { |tail| File.delete?("#{path}#{tail}") }
  end
end

# A notebook stamped with `version` and left in rollback-journal mode, so a
# switch to WAL would show in its bytes.
private def stamped(path : String, version : Int) : Bytes
  Burl::Database.create(path).close
  pragma(path, "PRAGMA journal_mode = DELETE")
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
    raw.exec "PRAGMA user_version = #{version}"
  end
  bytes_of(path)
end

private def bytes_of(path : String) : Bytes
  File.open(path, "rb", &.getb_to_end)
end

describe "Burl::Database.open with migrate: false" do
  { {"an older", -1}, {"a newer", 1} }.each do |(which, step)|
    it "leaves #{which} notebook byte for byte as it was" do
      with_path do |path|
        version = Burl::Migrate::CURRENT_VERSION + step
        before = stamped(path, version)
        refusal = expect_raises(Burl::Database::OtherFormat) do
          Burl::Database.open(path, migrate: false)
        end
        refusal.version.should eq version
        bytes_of(path).should eq before
      end
    end
  end

  it "does not create a missing file" do
    with_path do |path|
      expect_raises(Burl::Database::NotFoundError) { Burl::Database.open(path, migrate: false) }
      File.exists?(path).should be_false
    end
  end

  it "writes nothing into an empty file" do
    with_path do |path|
      File.write(path, "")
      expect_raises(Burl::Database::OtherFormat) { Burl::Database.open(path, migrate: false) }
      File.size(path).should eq 0
    end
  end

  it "opens a current notebook as an open does" do
    with_path do |path|
      Burl::Database.create(path).close
      db = Burl::Database.open(path, migrate: false)
      begin
        db.migrated_at_open?.should be_false
        Burl::Notes.new(db.db).create(nil, "Note", body: "tea").body.should eq "tea"
        db.db.scalar("PRAGMA journal_mode").should eq "wal"
      ensure
        db.close
      end
    end
  end
end
