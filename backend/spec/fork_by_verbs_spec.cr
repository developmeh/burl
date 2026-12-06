require "./spec_helper"

# Plan 2184 FORK-OBJECTS (ADR-0069, option A): fork reads and writes
# objects, edge lists and roots through `Merkle`'s methods, and names none
# of their tables itself. Its record rows (`published_copies`, notes,
# blocks, guidance, identity) are not part of this and stay as SQL.
# Helpers are prefixed `fbv_`, since every backend spec shares one binary.

# fork.cr and fork_rows.cr as compiled, read at compile time so the check
# needs no source tree at run time.
FBV_SOURCES = {
  "fork.cr"      => {{ read_file("#{__DIR__}/../src/burl/fork.cr") }},
  "fork_rows.cr" => {{ read_file("#{__DIR__}/../src/burl/fork_rows.cr") }},
}

# A table named after a SQL verb, the way STORE-MEASURE counted a touch.
FBV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE|DELETE\s+FROM)\s+(objects|object_edges|edge_copies|merkle_roots)\b/

# The one walk left as SQL: `Fork.held` asks what compaction would free,
# and its "other roots" include open merge conflicts' trees, a record kind
# (ADR-0069 leaves Records open). It moves when that is decided.
FBV_HELD = [
  "SELECT hash FROM merkle_roots WHERE name <> ?",
  "SELECT e.child_hash FROM object_edges e JOIN others r ON e.parent_hash = r.hash",
  "SELECT hash FROM merkle_roots WHERE name = ?",
  "SELECT e.child_hash FROM object_edges e JOIN mine r ON e.parent_hash = r.hash",
  "FROM mine m JOIN objects o ON o.hash = m.hash",
]

private def fbv_with_home(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan", body: (1..12).map { |i| "line #{i}" }.join("\n"))
      notes.create(plan.id, "Child", body: "see [[Plan]]\nand more")
      notes.set_body(plan.id, (1..13).map { |i| "line #{i}" }.join("\n"))
      db.save
      yield db, plan.id
    ensure
      db.close
    end
  end
end

# Every object a store holds, with its list as it hashes.
private def fbv_lists(db : DB::Database) : Hash(String, Array(String))
  db.query_all("SELECT hash FROM objects", as: Bytes).to_h do |hash|
    {hash.hexstring, Burl::EdgeLists.resolve(db, hash).map(&.hexstring)}
  end
end

# Home holds every object of the fork file, and reads each one's list as
# the fork does.
private def fbv_holds_the_fork(home : Burl::Database, dest : String) : Int32
  fork = DB.open("sqlite3:#{dest}") { |raw| fbv_lists(raw) }
  held = fbv_lists(home.db)
  fork.each do |hash, list|
    held[hash]?.should eq(list)
  end
  fork.size
end

describe "Burl::Fork through Merkle's methods (plan 2184, FORK-OBJECTS)" do
  it "names no object, edge or root table in fork.cr or fork_rows.cr, but in Fork.held" do
    touches = {} of String => Array(String)
    FBV_SOURCES.each do |file, source|
      touches[file] = source.lines.select { |line| line =~ FBV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
    end
    touches.should eq({"fork.cr" => FBV_HELD, "fork_rows.cr" => [] of String})
  end

  it "stamps home with every object and list of a written fork, and pins it" do
    fbv_with_home do |home, plan_id|
      with_scratch_path do |dest|
        copy_id = Burl::Fork.write!(home, plan_id, dest).copy_id
        fbv_holds_the_fork(home, dest).should be > 0
        root = DB.open("sqlite3:#{dest}") do |raw|
          # The fork keeps only its own tree: no checkpoint survives the build.
          raw.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'checkpoint'").as(Int64).should eq(0)
          raw.query_one("SELECT fork_root FROM published_copies WHERE copy_id = ?", copy_id, as: Bytes)
        end
        home.merkle.root_named("fork:#{copy_id}").try(&.hash).should eq(Burl::Merkle.hex(root))
      end
    end
  end

  it "adopts every object and list of a built fork, a row per chunk, and pins it" do
    fbv_with_home do |home, plan_id|
      with_scratch_path do |dest|
        built = Burl::Fork.build_only!(home, plan_id, dest)
        root = Burl::Fork.adopt!(home, built.copy_id, dest, reason: Burl::Fork::SERVED_REASON, chunk: 1)
        fbv_holds_the_fork(home, dest).should be > 0
        pin = home.merkle.root_named("fork:#{built.copy_id}").not_nil!
        pin.hash.should eq(root)
        pin.reason.should eq(Burl::Fork::SERVED_REASON)
        Burl::Fork.served_ids(home).should contain(built.copy_id)
      end
    end
  end

  describe "the Merkle methods fork uses" do
    it "carries a delta's copied runs with each_stored(copies: true), and only then" do
      fbv_with_home do |home, _|
        merkle = home.merkle
        stable = home.db.scalar("SELECT stable_id FROM notes WHERE title = 'Plan'").as(String)
        versions = home.db.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
          stable, as: Bytes)
        newest, base = versions.last, versions.first
        home.db.using_connection do |conn|
          Burl::EdgeLists.flatten!(conn)
          list = Burl::EdgeLists.resolve(conn, newest)
          conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", newest
          Burl::EdgeLists.store_delta!(conn, newest, list, base, Burl::EdgeLists.resolve(conn, base)).should be_true
        end
        with_copies = nil.as(Burl::Merkle::Stored?)
        merkle.each_stored(copies: true) { |object| with_copies = object if object.hash == newest }
        with_copies.not_nil!.copies.should_not be_empty
        with_copies.not_nil!.edges.should contain({-1_i64, base})
        without = nil.as(Burl::Merkle::Stored?)
        merkle.each_stored { |object| without = object if object.hash == newest }
        without.not_nil!.copies.should be_empty
      end
    end

    it "adopts a list only for a hash the store lists nothing for" do
      fbv_with_home do |home, _|
        merkle = home.merkle
        note = home.db.query_one("SELECT hash FROM objects WHERE kind = 'note' ORDER BY rowid DESC LIMIT 1", as: Bytes)
        stored = merkle.stored(note).not_nil!
        merkle.lists?(note).should be_true
        twisted = Burl::Merkle::Stored.new(stored.hash, stored.kind, stored.size, stored.body,
          stored.edges.reverse, stored.copies)
        home.db.using_connection { |conn| Burl::Merkle.new(conn).adopt_list!(twisted).should be_false }
        merkle.stored(note).not_nil!.edges.should eq(stored.edges)
        home.db.using_connection do |conn|
          conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", note
          conn.exec "DELETE FROM edge_copies WHERE parent_hash = ?", note
          merkle.lists?(note).should be_false
          Burl::Merkle.new(conn).adopt_list!(stored).should be_true
        end
        merkle.stored(note).not_nil!.edges.should eq(stored.edges)
      end
    end

    it "drops every checkpoint and no other root" do
      fbv_with_home do |home, _|
        merkle = home.merkle
        merkle.pin!("keep", reason: "a pin")
        merkle.roots("checkpoint").should_not be_empty
        home.db.using_connection { |conn| Burl::Merkle.new(conn).drop_checkpoints! }
        merkle.roots("checkpoint").should be_empty
        merkle.root_named("keep").try(&.reason).should eq("a pin")
        merkle.root_named("no such root").should be_nil
      end
    end
  end
end
