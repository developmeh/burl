require "./spec_helper"

# Plan 1967, REVIEW 1994 F2's third part: `SQLITE_DBCONFIG_DEFENSIVE` on
# the open that migrates a file from elsewhere (`Import.source_checks!`
# passes `defensive: true`). Apart from `security_schema_trust_spec.cr`
# because `Database.open` took no `defensive` before the fix, so this file
# did not compile there.

private def sdo_shadow_write(db : Burl::Database) : Nil
  db.db.using_connection do |conn|
    conn.exec "BEGIN"
    begin
      conn.exec "INSERT INTO notes_fts_config (k, v) VALUES ('sdo-probe', 1)"
    ensure
      conn.exec "ROLLBACK"
    end
  end
end

describe "Database.open with defensive" do
  it "refuses a direct write to fts5's shadow tables" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      db = Burl::Database.open(path, defensive: true)
      begin
        expect_raises(SQLite3::Exception, /may not be modified/) { sdo_shadow_write(db) }
      ensure
        db.close
      end
    end
  end

  it "leaves an ordinary open as it was (the absence control)" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      db = Burl::Database.open(path)
      begin
        sdo_shadow_write(db)
      ensure
        db.close
      end
    end
  end
end
