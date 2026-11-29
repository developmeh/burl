require "./spec_helper"

# Plan 1509 (2026-11-19): a drain adopts only the objects the copy holds
# and home lacks, and their edges, through `temp.burl_adopt`. It used to
# copy the whole store with `INSERT OR IGNORE` and check every edge for
# a missing child, which on a 3M-edge notebook cost about 3.5 s to land
# 50 objects. Since plan 247's FORKCLOSURE (2026-11-27) the scope is
# narrower again: only the objects the copy's live root reaches, since
# nothing at home names the rest (fork_closure_spec.cr).
#
# Two things can go wrong, and each has its own example. The scope can
# be too narrow, and a drain then leaves home without objects the merge
# reads. And a statement can be scoped in its SQL and still read the
# whole store, because the planner, with no statistics, scans the large
# table outside and probes the temp table per row: the CROSS JOIN that
# prevents it is one word, so the plans are asked here.

private def with_fork_that_wrote(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "four\nfive")
      home.save
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_notes.create(nil, "Planted", body: "after the fork\nand a second line")
        alpha = copy_notes.all.find! { |n| n.title == "Alpha" }
        copy_notes.set_body(alpha.id, "one\ntwo\nthree\nfour, in the copy")
      ensure
        copy.save
        copy.close
      end
      yield home, copy_path
    end
  end
end

# The copy's live root, read off the file.
private def live_root_of(path : String) : String
  DB.open("sqlite3:#{path}") do |raw|
    Burl::Merkle.hex(raw.query_one("SELECT hash FROM merkle_roots WHERE name = 'live'", as: Bytes))
  end
end

# The objects a root reaches in the attached `theirs`, as a CTE.
private LIVE_TREE = <<-SQL
  WITH RECURSIVE tree(hash) AS (
      SELECT ?
      UNION
      SELECT e.child_hash FROM tree t JOIN theirs.object_edges e ON e.parent_hash = t.hash
  )
  SQL

private MISSING_OBJECTS = <<-SQL
  SELECT count(*) FROM tree t JOIN theirs.objects o ON o.hash = t.hash
   WHERE NOT EXISTS (SELECT 1 FROM main.objects m WHERE m.hash = o.hash)
  SQL

private MISSING_EDGES = <<-SQL
  SELECT count(*) FROM tree t JOIN theirs.object_edges e ON e.parent_hash = t.hash
   WHERE NOT EXISTS (SELECT 1 FROM main.object_edges h
                      WHERE h.parent_hash = e.parent_hash AND h.seq = e.seq
                        AND h.child_hash = e.child_hash)
  SQL

# Rows of the copy's live tree that home does not hold: {objects, edges}.
# The live tree, not the store: since plan 247's FORKCLOSURE a drain adopts
# only what the copy's live root reaches, because nothing at home names the
# copy's checkpoints or history.
private def missing_from_home(home : Burl::Database, copy_path : String) : {Int64, Int64}
  root = Burl::Merkle.bin(live_root_of(copy_path))
  home.db.using_connection do |conn|
    conn.exec "ATTACH DATABASE ? AS theirs", copy_path
    begin
      objects = conn.query_one("#{LIVE_TREE} #{MISSING_OBJECTS}", root, as: Int64)
      edges = conn.query_one("#{LIVE_TREE} #{MISSING_EDGES}", root, as: Int64)
      {objects, edges}
    ensure
      conn.exec "DETACH theirs"
    end
  end
end

describe "Import adoption scope (plan 1509)" do
  it "leaves home holding every object and edge of the copy's live tree" do
    with_fork_that_wrote do |home, copy_path|
      # The fixture fired: the copy holds objects and edges home lacks.
      objects, edges = missing_from_home(home, copy_path)
      objects.should be > 0
      edges.should be > 0

      result = home.import_from!(copy_path)
      result.import_id.should_not be_nil

      missing_from_home(home, copy_path).should eq({0_i64, 0_i64})
      # And the tree the merge recorded is the one its rows describe.
      home.merkle.consistent?.should be_true
      Burl::Notes.new(home.db).all.map(&.title).should contain("Planted")
    end
  end

  # The example above cannot see a scope that is too narrow: the merge
  # and the tree rebuild after it write the merged tree's objects into
  # home themselves, so home ends up holding the copy's store either way
  # (measured: a scope that left out every block object passed it). The
  # adoption is asked here on its own, before anything else writes.
  it "adopts, on its own, every row of the copy's live tree that home lacks" do
    with_fork_that_wrote do |home, copy_path|
      objects, edges = missing_from_home(home, copy_path)
      objects.should be > 0
      edges.should be > 0
      root = live_root_of(copy_path)
      home.db.using_connection do |conn|
        conn.exec "ATTACH DATABASE ? AS theirs", copy_path
        begin
          Burl::Import.scope_adoption!(conn, root)
          conn.query_one("SELECT count(*) FROM temp.burl_adopt", as: Int64).should eq(objects)
          conn.exec "BEGIN IMMEDIATE"
          begin
            conn.exec Burl::Import::ADOPT_OBJECTS_SQL
            conn.exec Burl::Import::ADOPT_EDGES_SQL
            bin = Burl::Merkle.bin(root)
            missing = conn.query_one("#{LIVE_TREE} #{MISSING_OBJECTS}", bin, as: Int64) +
                      conn.query_one("#{LIVE_TREE} #{MISSING_EDGES}", bin, as: Int64)
            missing.should eq(0)
          ensure
            conn.exec "ROLLBACK"
          end
        ensure
          conn.exec "DROP TABLE IF EXISTS temp.burl_adopt"
          conn.exec "DETACH theirs"
        end
      end
      missing_from_home(home, copy_path).should eq({objects, edges})
    end
  end

  # burl-support2's D1: an edge whose parent no object table holds is
  # outside the scope, so neither the missing-child check nor the
  # adoption reads it. It used to be refused anyway, by the source's
  # foreign-key check, until that check left the edge tables out
  # (burl-coordinator, 2026-11-28; `import_fk_scope_spec.cr`). It now
  # drains, and nothing under that parent reaches home.
  {"present" => true, "missing" => false}.each do |which, present|
    it "drains past an edge whose parent no file holds, its child #{which}, and adopts nothing under it" do
      with_fork_that_wrote do |home, copy_path|
        parent = Random.new(11).random_bytes(32)
        DB.open("sqlite3:#{copy_path}") do |raw|
          child = present ? raw.query_one("SELECT hash FROM objects LIMIT 1", as: Bytes) : Random.new(7).random_bytes(32)
          raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 0, ?)", parent, child
        end
        home.import_from!(copy_path).nothing_to_do.should be_false
        home.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ?", parent).as(Int64).should eq(0)
        home.db.scalar("SELECT count(*) FROM objects WHERE hash = ?", parent).as(Int64).should eq(0)
      end
    end
  end

  # The same edge in a source whose `object_edges` declares no foreign
  # key: `PRAGMA foreign_key_check` checks only declared keys, and the
  # schema check reports only what is extra (burl-support2's D1, again).
  it "refuses a source whose object_edges does not declare its parent" do
    with_fork_that_wrote do |home, copy_path|
      DB.open("sqlite3:#{copy_path}") do |raw|
        raw.exec "PRAGMA foreign_keys = OFF"
        raw.exec <<-SQL
          CREATE TABLE object_edges_bare (
              parent_hash BLOB NOT NULL,
              seq         INTEGER NOT NULL,
              child_hash  BLOB NOT NULL,
              PRIMARY KEY (parent_hash, seq)
          ) STRICT, WITHOUT ROWID
          SQL
        raw.exec "INSERT INTO object_edges_bare SELECT parent_hash, seq, child_hash FROM object_edges"
        raw.exec "DROP TABLE object_edges"
        raw.exec "ALTER TABLE object_edges_bare RENAME TO object_edges"
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 0, ?)",
          Random.new(11).random_bytes(32), raw.query_one("SELECT hash FROM objects LIMIT 1", as: Bytes)
        # The fixture fired: the key is gone and the orphan is in.
        raw.query_all("PRAGMA foreign_key_list(object_edges)", as: Int64).should be_empty
        raw.query_one("SELECT count(*) FROM pragma_foreign_key_check", as: Int64).should eq(0)
      end
      objects = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
      expect_raises(Burl::Import::Refused, /object_edges table does not declare its parent_hash/) do
        home.import_from!(copy_path)
      end
      home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects)
    end
  end

  # burl-support2's D2: the scope is filled before the checks, and the
  # write lock is taken only for the adoption. An object home held when
  # the scope was filled and lost before the adoption (another process's
  # `Merkle#gc!`) has to be adopted, as adopting the whole store did.
  it "adopts an object home lost between the scope and the adoption" do
    with_fork_that_wrote do |home, copy_path|
      home.db.using_connection do |conn|
        conn.exec "ATTACH DATABASE ? AS theirs", copy_path
        begin
          Burl::Import.scope_adoption!(conn, live_root_of(copy_path))
          lost = conn.query_one(<<-SQL, as: Bytes)
            SELECT o.hash FROM theirs.objects o JOIN main.objects m ON m.hash = o.hash
             WHERE o.kind = 'block' LIMIT 1
            SQL
          conn.query_one("SELECT count(*) FROM temp.burl_adopt WHERE hash = ?", lost, as: Int64).should eq(0)
          conn.exec "DELETE FROM main.objects WHERE hash = ?", lost
          Burl::Import.adopt!(conn, live_root_of(copy_path))
          conn.query_one("SELECT count(*) FROM main.objects WHERE hash = ?", lost, as: Int64).should eq(1)
        ensure
          conn.exec "DROP TABLE IF EXISTS temp.burl_adopt"
          conn.exec "DETACH theirs"
        end
      end
    end
  end

  it "starts every statement that reads the scope from it, never from the store" do
    with_fork_that_wrote do |home, copy_path|
      home.db.using_connection do |conn|
        conn.exec "ATTACH DATABASE ? AS theirs", copy_path
        begin
          Burl::Import.scope_adoption!(conn, live_root_of(copy_path))
          conn.query_one("SELECT count(*) FROM temp.burl_adopt", as: Int64).should be > 0
          Burl::Import::ADOPTION_SCOPED_SQL.each do |name, sql|
            plan = [] of {Int64, String}
            conn.query("EXPLAIN QUERY PLAN #{sql}") do |rs|
              rs.each do
                rs.read(Int64)
                parent = rs.read(Int64)
                rs.read
                plan << {parent, rs.read(String)}
              end
            end
            loops = plan.select { |(parent, detail)| parent == 0 && detail =~ /^(SCAN|SEARCH) / }.map(&.[1])
            {name, loops.first?}.should eq({name, "SCAN a"})
            {name, loops.any?(&.=~(/^SCAN (e|o)\b/))}.should eq({name, false})
          end
        ensure
          conn.exec "DROP TABLE IF EXISTS temp.burl_adopt"
          conn.exec "DETACH theirs"
        end
      end
    end
  end
end
