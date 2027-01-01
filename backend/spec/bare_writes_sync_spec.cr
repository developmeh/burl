require "./spec_helper"

# A send that waits for the peer is replaced, and a confirmed one joins the
# peer's record, in one write transaction each: refused or stopped, the
# rows stay as they were. Both tables are WITHOUT ROWID, so the write
# audit's hook does not see them; these read the rows instead.

private BWY_PEER  = "SHA256:phone"
private BWY_SCOPE = "note-one"

private def bwy_roots(db : Burl::Database, scope : String) : Array(String)
  Burl::SyncExchange.recorded_roots(db, BWY_PEER, scope).to_a.sort
end

private def bwy_pending(id : String) : String
  "#{Burl::SyncExchange::PENDING}#{id}:#{BWY_SCOPE}"
end

private def bwy_waiting(&)
  with_test_db do |db|
    Burl::SyncExchange.pending!(db, BWY_PEER, BWY_SCOPE, "first", ["a", "b"])
    yield db
  end
end

describe "the rows of a send that waits for its peer" do
  it "keeps the waiting send where a newer one is refused" do
    bwy_waiting do |db|
      other = DB.open("sqlite3://#{URI.encode_path(File.expand_path(db.path))}")
      other.exec "CREATE TABLE mystery_table (x)"
      other.close
      expect_raises(Burl::UnknownSchemaRefused) do
        Burl::SyncExchange.pending!(db, BWY_PEER, BWY_SCOPE, "second", ["c"])
      end
      bwy_roots(db, bwy_pending("first")).should eq(["a", "b"])
    end
  end

  it "records nothing where a confirm is stopped at the send's own row" do
    bwy_waiting do |db|
      db.db.exec "CREATE TEMP TRIGGER stop_the_last BEFORE DELETE ON sync_peers " \
                 "BEGIN SELECT RAISE(ABORT, 'stopped'); END"
      expect_raises(SQLite3::Exception) do
        Burl::SyncExchange.confirm!(db, BWY_PEER, BWY_SCOPE, "first")
      end
      bwy_roots(db, BWY_SCOPE).should eq([] of String)
      bwy_roots(db, bwy_pending("first")).should eq(["a", "b"])
    end
  end

  it "replaces the waiting send, and joins it to the record once confirmed" do
    bwy_waiting do |db|
      Burl::SyncExchange.pending!(db, BWY_PEER, BWY_SCOPE, "second", ["c"])
      bwy_roots(db, bwy_pending("first")).should eq([] of String)
      Burl::SyncExchange.confirm!(db, BWY_PEER, BWY_SCOPE, "second").should be_true
      bwy_roots(db, BWY_SCOPE).should eq(["c"])
      bwy_roots(db, bwy_pending("second")).should eq([] of String)
    end
  end
end
