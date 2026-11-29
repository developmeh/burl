require "./spec_helper"

# Forks and list forms (ADR-0063). A fork file holds only full lists,
# whatever its build wrote on the way. And home, which can store a hash as
# a delta, keeps its own rows for it when a fork's adoption copies the same
# hash in full, even when home stores it between two of the adoption's
# chunks. Helpers are prefixed `fdf_`, since every backend spec shares one
# binary.

private def fdf_with_home(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", body: (1..12).map { |i| "line #{i}" }.join("\n"))
      notes.create(plan.id, "Child", body: "see [[Plan]]\nand more")
      notes.set_body(plan.id, (1..13).map { |i| "line #{i}" }.join("\n"))
      db.save
      # In full, so each example chooses which lists are deltas.
      db.db.using_connection { |conn| Burl::EdgeLists.flatten!(conn) }
      yield db, plan.id
    ensure
      db.close
    end
  end
end

private def fdf_delta_rows(db : DB::Database | DB::Connection, hash : Bytes) : {Int64, Int64}
  {db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", hash).as(Int64),
   db.scalar("SELECT count(*) FROM edge_copies WHERE parent_hash = ?", hash).as(Int64)}
end

describe "Burl::Fork and list forms (ADR-0063)" do
  # Predicted: no base row and no copied run anywhere in a fresh fork.
  it "builds a fork that holds no delta" do
    fdf_with_home do |home, plan_id|
      with_scratch_path do |dest|
        Burl::Fork.write!(home, plan_id, dest)
        DB.open("sqlite3:#{dest}") do |raw|
          # The fixture fired: the fork holds the note's lists.
          raw.scalar("SELECT count(*) FROM object_edges").as(Int64).should be > 0
          raw.scalar("SELECT count(*) FROM object_edges WHERE seq = -1").as(Int64).should eq(0)
          raw.scalar("SELECT count(*) FROM edge_copies").as(Int64).should eq(0)
        end
      end
    end
  end

  # Predicted: the fork's note hashes as home's current Plan, and home
  # rewrites its own rows for that hash as a delta of its older Plan in the
  # adoption's first yield, while the fork holds the list in full. The
  # adoption, a row per chunk, leaves home's rows as they are: the base row
  # and the copied runs stay, no full-list row joins them, and the list
  # reads back whole.
  it "keeps home's form for a hash home rewrites between the adoption's chunks" do
    fdf_with_home do |home, plan_id|
      with_scratch_path do |dest|
        built = Burl::Fork.build_only!(home, plan_id, dest)
        fork_note, list = DB.open("sqlite3:#{dest}") do |raw|
          stable = raw.scalar("SELECT stable_id FROM notes WHERE title = 'Plan'").as(String)
          hash = raw.query_one("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ?", stable, as: Bytes)
          {hash, Burl::EdgeLists.resolve(raw, hash)}
        end
        stable = home.db.scalar("SELECT stable_id FROM notes WHERE title = 'Plan'").as(String)
        versions = home.db.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
          stable, as: Bytes)
        # The fixture fired: home holds the fork's note in full, and an
        # older Plan to take it as a delta of.
        versions.last.should eq(fork_note)
        fdf_delta_rows(home.db, fork_note).should eq({0_i64, 0_i64})
        base = versions.first
        base.should_not eq(fork_note)
        wrote = Channel(Nil).new(1)
        spawn do
          Burl::WriteTransaction.open(home.db) do |conn|
            conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", fork_note
            conn.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, -1, ?)", fork_note, base
            Burl::EdgeLists.ops(Burl::EdgeLists.resolve(conn, base), list).each_with_index do |op, i|
              case op
              in Burl::EdgeLists::Copy
                conn.exec "INSERT INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, ?, ?, ?)", fork_note, i.to_i64, op.from, op.len
              in Bytes
                conn.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)", fork_note, i.to_i64, op
              end
            end
          end
          wrote.send(nil)
        end
        Burl::Fork.adopt!(home, built.copy_id, dest, chunk: 1)
        # The fixture fired: home's write landed in one of the adoption's
        # yields, not after it returned.
        select
        when wrote.receive
        else
          fail "home's write did not run inside the adoption"
        end
        before = fdf_delta_rows(home.db, fork_note)
        before[0].should eq(1)
        before[1].should be > 0
        Burl::EdgeLists.resolve(home.db, fork_note).should eq(list)
        Burl::EdgeLists.digests_to_itself?(home.db, fork_note).should be_true
      end
    end
  end

  # Predicted: a fork file that stores a version as a delta, which no
  # build writes today but a file can hold, is adopted in that form: the
  # base row and the copied run cross to home, and the list reads back
  # whole and hashes to its object. The delta is written into the built
  # fork directly, as a version of its Plan with one entry added.
  it "copies a delta the fork file holds, and home reads the same list" do
    fdf_with_home do |home, plan_id|
      with_scratch_path do |dest|
        built = Burl::Fork.build_only!(home, plan_id, dest)
        delta, wanted = DB.open("sqlite3:#{dest}") do |raw|
          stable = raw.scalar("SELECT stable_id FROM notes WHERE title = 'Plan'").as(String)
          base = raw.query_one("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ?", stable, as: Bytes)
          body = raw.query_one("SELECT body FROM objects WHERE hash = ?", base, as: String)
          base_list = Burl::EdgeLists.resolve(raw, base)
          list = base_list + [base_list.first]
          hash = Burl::Merkle.bin(Burl::Merkle::Blob.of("note", body, list.map { |b| Burl::Merkle.hex(b) }).hash)
          raw.exec "INSERT INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)", hash, body.bytesize, body
          raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, -1, ?)", hash, base
          raw.exec "INSERT INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, 0, 0, ?)", hash, base_list.size.to_i64
          raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 1, ?)", hash, base_list.first
          # The fixture fired: the fork reads the delta as the list.
          Burl::EdgeLists.resolve(raw, hash).should eq(list)
          Burl::EdgeLists.digests_to_itself?(raw, hash).should be_true
          {hash, list}
        end
        home.db.scalar("SELECT count(*) FROM objects WHERE hash = ?", delta).as(Int64).should eq(0)
        Burl::Fork.adopt!(home, built.copy_id, dest)
        fdf_delta_rows(home.db, delta).should eq({1_i64, 1_i64})
        Burl::EdgeLists.resolve(home.db, delta).should eq(wanted)
        Burl::EdgeLists.digests_to_itself?(home.db, delta).should be_true
      end
    end
  end

  # Predicted: home stores its current Plan as a delta, and the fork, which
  # names the same hash, holds it in full. Stamping home with the fork's
  # store leaves home's rows alone: the base row stays, no full-list row
  # joins it, and the list reads back whole.
  it "keeps home's form when Fork.write! stamps a hash home stores as a delta" do
    fdf_with_home do |home, plan_id|
      stable = home.db.scalar("SELECT stable_id FROM notes WHERE title = 'Plan'").as(String)
      versions = home.db.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
        stable, as: Bytes)
      newest, base = versions.last, versions.first
      list = Burl::EdgeLists.resolve(home.db, newest)
      home.db.using_connection do |conn|
        conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", newest
        Burl::EdgeLists.store_delta!(conn, newest, list, base, Burl::EdgeLists.resolve(conn, base)).should be_true
      end
      with_scratch_path do |dest|
        Burl::Fork.write!(home, plan_id, dest)
        # The fixture fired: the fork names the same hash, in full.
        DB.open("sqlite3:#{dest}") do |raw|
          raw.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq >= 0", newest).as(Int64).should eq(list.size)
        end
        fdf_delta_rows(home.db, newest)[0].should eq(1)
        Burl::EdgeLists.resolve(home.db, newest).should eq(list)
        Burl::EdgeLists.digests_to_itself?(home.db, newest).should be_true
      end
    end
  end
end
