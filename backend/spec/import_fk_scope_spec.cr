require "./spec_helper"

# The source's foreign-key check before a drain (`Import.read_file`,
# rule:importfk) leaves out `object_edges` and `edge_copies`, as
# burl-coordinator ruled on 2026-11-28. The drain reads those rows only
# inside the adoption scope, where other checks cover them, and checking
# the rest of a 13.6M-edge source cost about 3 s per pass. So a dangling
# edge row outside the scope drains as if it were not there, the same row
# inside the scope is still refused, and a dangling row in any other
# table is still refused by the per-table check. Helpers are prefixed
# `ifs_`, since every backend spec shares one binary.

# Home with Alpha and Beta, and a copy that added Planted and edited
# Alpha. Yields home and the copy's path.
private def ifs_with_fork(&)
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

# Write to a file at rest with foreign keys off, a raw connection's
# default, and check the WAL folded back so the drain's at-rest gate
# passes.
private def ifs_tamper(path : String, &)
  DB.open("sqlite3:#{path}") { |raw| yield raw }
  wal = "#{path}-wal"
  (File.exists?(wal) ? File.size(wal) : 0).should eq(0)
end

# What a drain leaves home holding: every live note's title and body.
private def ifs_notes(home : Burl::Database) : Array({String, String})
  home.db.query_all("SELECT title, body FROM notes ORDER BY title", as: {String, String})
end

# The notes an untampered drain of the same fixture leaves home with.
private def ifs_control : Array({String, String})
  result = [] of {String, String}
  ifs_with_fork do |home, copy_path|
    home.import_from!(copy_path)
    result = ifs_notes(home)
  end
  result
end

# The one block object only the copy holds: Planted's first line.
private def ifs_planted_block(raw : DB::Database) : Bytes
  raw.query_one("SELECT hash FROM objects WHERE kind = 'block' AND body LIKE '%after the fork%'", as: Bytes)
end

private def ifs_refusal(home : Burl::Database, copy_path : String) : String
  objects = home.db.scalar("SELECT count(*) FROM objects").as(Int64)
  refusal = expect_raises(Burl::Import::Refused) { home.import_from!(copy_path) }
  home.db.scalar("SELECT count(*) FROM objects").as(Int64).should eq(objects)
  refusal.message.not_nil!
end

describe "Burl::Import's foreign-key check, scoped (rule:importfk)" do
  # Predicted: an edge whose parent no file holds is outside the scope,
  # since the scope is objects. The drain takes the copy's changes as an
  # untampered drain does, and no row under that parent reaches home.
  it "drains a copy holding an edge whose parent no file holds, as if it were not there" do
    control = ifs_control
    ifs_with_fork do |home, copy_path|
      parent = Random.new(11).random_bytes(32)
      ifs_tamper(copy_path) do |raw|
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 0, ?)", parent, ifs_planted_block(raw)
        # The fixture fired: the source's own check sees the row.
        raw.scalar("SELECT count(*) FROM pragma_foreign_key_check('object_edges')").as(Int64).should eq(1)
      end
      home.import_from!(copy_path)
      ifs_notes(home).should eq(control)
      home.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ?", parent).as(Int64).should eq(0)
    end
  end

  # Predicted: the same for a copied run whose parent no file holds.
  it "drains a copy holding a copied run whose parent no file holds, as if it were not there" do
    control = ifs_control
    ifs_with_fork do |home, copy_path|
      parent = Random.new(13).random_bytes(32)
      ifs_tamper(copy_path) do |raw|
        raw.exec "INSERT INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, 0, 0, 1)", parent
        raw.scalar("SELECT count(*) FROM pragma_foreign_key_check('edge_copies')").as(Int64).should eq(1)
      end
      home.import_from!(copy_path)
      ifs_notes(home).should eq(control)
      home.db.scalar("SELECT count(*) FROM edge_copies WHERE parent_hash = ?", parent).as(Int64).should eq(0)
    end
  end

  # Predicted: home's tree from before the fork is held by both files and
  # is not in the copy's live tree, so an edge under its root naming a
  # child neither file holds is outside the scope. The drain takes the
  # copy's changes, and home's old root keeps its own rows.
  it "drains a copy holding an edge to a missing child under an object home holds, outside the scope" do
    control = ifs_control
    ifs_with_fork do |home, copy_path|
      held = hash_bin(home.merkle.root_hash)
      rows = home.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ?", held).as(Int64)
      ifs_tamper(copy_path) do |raw|
        # The fixture fired: the copy holds home's root, and its live root
        # is another one.
        raw.scalar("SELECT count(*) FROM objects WHERE hash = ?", held).as(Int64).should eq(1)
        raw.query_one("SELECT hash FROM merkle_roots WHERE name = 'live'", as: Bytes).should_not eq(held)
        raw.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, 99, ?)", held, Random.new(17).random_bytes(32)
      end
      home.import_from!(copy_path)
      ifs_notes(home).should eq(control)
      home.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ?", held).as(Int64).should eq(rows)
    end
  end

  # Predicted: inside the scope, an edge to a child neither file holds is
  # refused by `.validate_file_objects!`'s edge check, before `.check_file_objects!`
  # runs. The planted block is new in the copy, so deleting it leaves
  # Planted's edge to it dangling.
  it "refuses an edge inside the scope to a child neither file holds, by refuse_missing_children!" do
    ifs_with_fork do |home, copy_path|
      ifs_tamper(copy_path) { |raw| raw.exec "DELETE FROM objects WHERE hash = ?", ifs_planted_block(raw) }
      ifs_refusal(home, copy_path).should match(/names [0-9a-f]{12}\S* at edge \d+, which neither file holds/)
    end
  end

  # Predicted: every other table is still checked, one table at a time:
  # a `note_hashes` row naming no object, and a block naming no note,
  # each refuse by table.
  {"note_hashes -> objects" => "UPDATE note_hashes SET hash = randomblob(32) WHERE note_id = (SELECT min(note_id) FROM note_hashes)",
   "blocks -> notes"        => "UPDATE blocks SET note_id = 999999 WHERE rowid = (SELECT min(rowid) FROM blocks)"}.each do |named, sql|
    it "refuses a dangling #{named} row by the per-table check" do
      ifs_with_fork do |home, copy_path|
        ifs_tamper(copy_path) { |raw| raw.exec sql }
        ifs_refusal(home, copy_path).should contain("dangling references (#{named}")
      end
    end
  end
end
