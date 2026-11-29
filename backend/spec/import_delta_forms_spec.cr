require "./spec_helper"

# A drain between files that store one hash in different forms (ADR-0063):
# a full list in one, a delta in the other. Home never takes the source's
# rows for an object home holds, even one home stored after the checks
# ran, and what the scope gains under the write lock is checked there.
# The steps `Import.import_from!` runs are driven one at a time here, so
# home can write between them. Helpers are prefixed `idf_`, since every
# backend spec shares one binary.

# Home with Alpha and Beta, stored in full; a copy that edited Alpha, whose
# writer stored the new version as a delta of the old one. Yields home,
# the copy's path, and the delta's hash.
private def idf_with_delta_copy(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "four\nfive")
      home.save
      home.db.using_connection { |conn| Burl::EdgeLists.flatten!(conn) }
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        alpha = copy_notes.all.find! { |n| n.title == "Alpha" }
        copy_notes.set_body(alpha.id, "one\ntwo\nthree\nfour, in the copy")
      ensure
        copy.save
        copy.close
      end
      delta = DB.open("sqlite3:#{copy_path}") { |raw| idf_alpha_versions(raw).last }
      yield home, copy_path, delta
    end
  end
end

# The copy's two Alpha versions, oldest first.
private def idf_alpha_versions(raw : DB::Database) : Array(Bytes)
  stable = raw.scalar("SELECT stable_id FROM notes WHERE title = 'Alpha'").as(String)
  raw.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid", stable, as: Bytes)
end

private def idf_live_root(path : String) : String
  DB.open("sqlite3:#{path}") do |raw|
    Burl::Merkle.hex(raw.query_one("SELECT hash FROM merkle_roots WHERE name = 'live'", as: Bytes))
  end
end

private def idf_attached(home : Burl::Database, copy_path : String, & : DB::Connection ->) : Nil
  home.db.using_connection do |conn|
    conn.exec "ATTACH DATABASE ? AS theirs", copy_path
    begin
      yield conn
    ensure
      conn.exec "DETACH DATABASE theirs"
    end
  end
end

private def idf_base_rows(db : DB::Database | DB::Connection, hash : Bytes, schema = "main") : Int64
  db.scalar("SELECT count(*) FROM #{schema}.object_edges WHERE parent_hash = ? AND seq = -1", hash).as(Int64) +
    db.scalar("SELECT count(*) FROM #{schema}.edge_copies WHERE parent_hash = ?", hash).as(Int64)
end

describe "Burl::Import across list forms (ADR-0063)" do
  # Predicted: a copy storing Alpha's new version as a delta drains into a
  # home that holds only full lists. Home reads Alpha's new text, and the
  # adopted version reads back as its full list.
  it "drains a copy that stores a version as a delta" do
    idf_with_delta_copy do |home, copy_path, delta|
      DB.open("sqlite3:#{copy_path}") { |raw| idf_base_rows(raw, delta).should be > 0 }
      home.import_from!(copy_path)
      home.db.scalar("SELECT body FROM notes WHERE title = 'Alpha'").as(String).should contain("four, in the copy")
      Burl::EdgeLists.digests_to_itself?(home.db, delta).should be_true
      home.merkle.consistent?.should be_true
    end
  end

  # Predicted: home stores the delta's hash in full after the checks and
  # before the lock. The adoption leaves home's rows alone: no base row,
  # no copies, and the list reads back whole.
  it "never lays the source's delta rows over a full list home stored after the checks" do
    idf_with_delta_copy do |home, copy_path, delta|
      root = idf_live_root(copy_path)
      idf_attached(home, copy_path) do |conn|
        Burl::Import.scope_adoption!(conn, root)
        # The fixture fired: the delta is in the scope the checks saw.
        conn.scalar("SELECT count(*) FROM temp.burl_adopt WHERE hash = ?", delta).as(Int64).should eq(1)
        list = Burl::EdgeLists.resolve(conn, delta, "theirs")
        conn.exec "INSERT INTO main.objects (hash, kind, size, body) SELECT hash, kind, size, body FROM theirs.objects WHERE hash = ?", delta
        list.each_with_index do |child, i|
          conn.exec "INSERT INTO main.object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)", delta, i.to_i64, child
        end
        Burl::Import.adopt!(conn, root)
        idf_base_rows(conn, delta).should eq(0)
        Burl::EdgeLists.resolve(conn, delta).should eq(list)
      end
    end
  end

  # Predicted: home held Beta during the checks and lost it before the
  # lock, as a collection would, and the source's Beta is damaged. The
  # refill brings Beta back into the scope, and the adoption refuses
  # rather than copy an object nothing checked.
  it "checks what the scope gains under the lock" do
    idf_with_delta_copy do |home, copy_path, _delta|
      beta = home.db.scalar("SELECT h.hash FROM note_hashes h JOIN notes n ON n.id = h.note_id WHERE n.title = 'Beta'").as(Bytes)
      DB.open("sqlite3:#{copy_path}") do |raw|
        # Two lines swapped: every child exists, and only the digest is wrong.
        raw.exec "UPDATE object_edges SET seq = 9 WHERE parent_hash = ? AND seq = 0", beta
        raw.exec "UPDATE object_edges SET seq = 0 WHERE parent_hash = ? AND seq = 1", beta
        raw.exec "UPDATE object_edges SET seq = 1 WHERE parent_hash = ? AND seq = 9", beta
      end
      root = idf_live_root(copy_path)
      idf_attached(home, copy_path) do |conn|
        Burl::Import.scope_adoption!(conn, root)
        conn.scalar("SELECT count(*) FROM temp.burl_adopt WHERE hash = ?", beta).as(Int64).should eq(0)
        conn.exec "PRAGMA foreign_keys = OFF"
        conn.exec "DELETE FROM main.object_edges WHERE parent_hash = ?", beta
        conn.exec "DELETE FROM main.objects WHERE hash = ?", beta
        conn.exec "PRAGMA foreign_keys = ON"
        expect_raises(Burl::Import::Refused, /damaged/) { Burl::Import.adopt!(conn, root) }
        conn.scalar("SELECT count(*) FROM main.objects WHERE hash = ?", beta).as(Int64).should eq(0)
      end
    end
  end
end
