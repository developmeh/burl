require "./spec_helper"

# Migration's two sweeps of the object store, over a store that holds
# deltas (ADR-0063). No writer reaches either today on a v38 file, which
# is why each fixture writes its delta rows directly: a one-way format
# meets files nobody wrote that way (burl-coordinator, 2026-11-28).
# Helpers are prefixed `mdc_`, since every backend spec shares one binary.

private def mdc_raw(path : String, & : DB::Database -> T) : T forall T
  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
  begin
    yield raw
  ensure
    raw.close
  end
end

private def mdc_copies(db : DB::Database, hash : Bytes) : Int64
  db.scalar("SELECT count(*) FROM edge_copies WHERE parent_hash = ?", hash).as(Int64)
end

# A notebook whose "Plan" has two versions, the newer stored as a delta of
# the older with copied runs. Returns {newer, older, newer's list}.
private def mdc_with_delta(path : String) : {Bytes, Bytes, Array(Bytes)}
  db = Burl::Database.create(path)
  begin
    notes = Burl::Notes.new(db.db)
    plan = notes.create(nil, "Plan", body: (1..12).map { |i| "line #{i}" }.join("\n"))
    notes.set_body(plan.id, (1..13).map { |i| "line #{i}" }.join("\n"))
    db.save
    stable = db.db.scalar("SELECT stable_id FROM notes WHERE id = ?", plan.id).as(String)
    versions = db.db.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
      stable, as: Bytes)
    newer, older = versions.last, versions.first
    list = [] of Bytes
    db.db.using_connection do |conn|
      Burl::EdgeLists.flatten!(conn)
      list = Burl::EdgeLists.resolve(conn, newer)
      conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", newer
      Burl::EdgeLists.store_delta!(conn, newer, list, older, Burl::EdgeLists.resolve(conn, older)).should be_true
    end
    {newer, older, list}
  ensure
    db.close
  end
end

describe "Burl::Migrate's object-store sweeps over deltas (ADR-0063)" do
  # Predicted: a delta whose base is in a superseded tag is doomed with
  # it, through its `seq = -1` row, and its copied runs go with it. A
  # delta whose base survives keeps its runs and reads back whole.
  it "drops a doomed delta's copied runs and keeps a surviving delta's" do
    with_scratch_path do |path|
      kept, _, kept_list = mdc_with_delta(path)
      doomed = Bytes.empty
      stale = Bytes.empty
      mdc_raw(path) do |raw|
        # A note object in a superseded tag, made from a current body with
        # its tag netstring swapped, as migrate_spec's superseded fixture.
        body = raw.query_one("SELECT body FROM objects WHERE kind = 'note' LIMIT 1", as: String)
        tag = "burl-note-v6"
        stale_body = "#{tag.bytesize}:#{tag}," + body.byte_slice(body.index(',').not_nil! + 1)
        stale = Burl::Merkle.bin(Burl::Merkle.digest(stale_body))
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)", stale, stale_body.bytesize, stale_body
        # A current-tag note stored as a delta of it: one copied run and
        # one added entry.
        doomed = Burl::Merkle.bin(Burl::Merkle.digest(body + "\n(doomed delta)"))
        raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)", doomed, body.bytesize, body
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, -1, ?)", doomed, stale
        raw.exec "INSERT INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, 0, 0, 1)", doomed
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 1, ?)", doomed, kept
        # The fixture fired: both deltas hold copied runs.
        mdc_copies(raw, doomed).should eq(1)
        mdc_copies(raw, kept).should be > 0
      end
      kept_runs = mdc_raw(path) { |raw| mdc_copies(raw, kept) }

      Burl::Database.open(path).close

      mdc_raw(path) do |raw|
        raw.scalar("SELECT count(*) FROM objects WHERE hash IN (?, ?)", stale, doomed).as(Int64).should eq(0)
        mdc_copies(raw, doomed).should eq(0)
        mdc_copies(raw, kept).should eq(kept_runs)
        Burl::EdgeLists.resolve(raw, kept).should eq(kept_list)
        Burl::EdgeLists.digests_to_itself?(raw, kept).should be_true
      end
    end
  end

  # Predicted: a file whose `objects` table is gone keeps edges that name
  # nothing, the copied runs among them. The repair clears them all, and
  # the rebuild leaves a store that describes the notes again.
  it "clears every copied run when the objects table is lost" do
    with_scratch_path do |path|
      kept, _, _ = mdc_with_delta(path)
      mdc_raw(path) do |raw|
        # The fixture fired: the file holds copied runs to clear.
        mdc_copies(raw, kept).should be > 0
        raw.exec "DROP TABLE objects"
      end

      db = Burl::Database.open(path)
      begin
        db.db.scalar("SELECT count(*) FROM edge_copies").as(Int64).should eq(0)
        db.db.scalar("SELECT count(*) FROM object_edges WHERE seq = -1").as(Int64).should eq(0)
        db.merkle.consistent?.should be_true
        db.db.query_one("SELECT body FROM notes WHERE title = 'Plan'", as: String)
          .should eq((1..13).map { |i| "line #{i}" }.join("\n"))
      ensure
        db.close
      end
    end
  end
end
