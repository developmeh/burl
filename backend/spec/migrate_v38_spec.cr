require "./spec_helper"

# v38 (plan 411, SLICE F4b, note 1862): `key_revocations`, the one table a
# signed revocation of a machine's key is stored in. New, empty and outside
# the hash, so nothing rehashes. Helpers are prefixed `v38_`, since every
# backend spec shares one binary.

private def v38_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

# A v37 file: a fresh one with v38's table taken back out, which is exactly
# master's schema before v38.
private def v38_downgrade!(path : String) : Nil
  v38_raw(path) do |raw|
    raw.exec "DROP TABLE key_revocations"
    raw.exec "PRAGMA user_version = 37"
  end
end

private def v38_stored_ddl(db : DB::Database) : String
  db.scalar("SELECT sql FROM sqlite_schema WHERE name = 'key_revocations'").as(String)
end

describe "Burl::Migrate to v38 (plan 411, F4b)" do
  it "is the current version" do
    Burl::Migrate::CURRENT_VERSION.should eq(38)
  end

  it "creates key_revocations on a v37 file, empty, and stamps 38" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      v38_downgrade!(path)
      v38_raw(path) do |raw|
        raw.scalar("SELECT count(*) FROM sqlite_schema WHERE name = 'key_revocations'").as(Int64).should eq(0)
      end
      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT count(*) FROM key_revocations").as(Int64).should eq(0)
        db.db.scalar("PRAGMA user_version").as(Int64).should eq(38)
      ensure
        db.close
      end
    end
  end

  it "stores the same DDL text in a migrated file as in a fresh one (the comparison a drain makes)" do
    with_scratch_path do |migrated_path|
      Burl::Database.create(migrated_path).close
      v38_downgrade!(migrated_path)
      migrated = Burl::Database.open(migrated_path)
      begin
        with_scratch_path do |fresh_path|
          fresh = Burl::Database.create(fresh_path)
          begin
            v38_stored_ddl(migrated.db).should eq(v38_stored_ddl(fresh.db))
            v38_stored_ddl(fresh.db).should eq(Burl::Migrate::IDENTITY_DDL["key_revocations"])
          ensure
            fresh.close
          end
        end
      ensure
        migrated.close
      end
    end
  end

  it "leaves every existing row alone, and a second open changes nothing" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      Burl::Notes.new(db.db).create(nil, "Kept", body: "x")
      db.save
      db.close
      v38_downgrade!(path)
      first = Burl::Database.open(path)
      root = first.db.scalar("SELECT count(*) FROM notes").as(Int64)
      first.close
      second = Burl::Database.open(path)
      begin
        second.db.scalar("SELECT count(*) FROM notes").as(Int64).should eq(root)
        second.db.scalar("SELECT count(*) FROM key_revocations").as(Int64).should eq(0)
      ensure
        second.close
      end
    end
  end

  it "refuses a row that revokes a key by itself, and a signature that is not 64 bytes" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        expect_raises(Exception, /CHECK/) do
          db.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES ('f', 'f', zeroblob(64))"
        end
        expect_raises(Exception, /CHECK/) do
          db.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES ('a', 'b', x'00')"
        end
        db.db.exec "INSERT INTO key_revocations (revoker_fingerprint, revoked_fingerprint, signature) VALUES ('a', 'b', zeroblob(64))"
        db.db.scalar("SELECT count(*) FROM key_revocations").as(Int64).should eq(1)
      ensure
        db.close
      end
    end
  end
end
