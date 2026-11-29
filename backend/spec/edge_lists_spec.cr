require "./spec_helper"

# `Burl::EdgeLists` (ADR-0063): a list stored as a delta reads back as the
# list it hashes over, and a delta that breaks a writer's rule is refused as
# damage rather than read. The deltas here are written by `.store_delta!`
# over real note versions, then corrupted by hand where a case needs it.
# Helpers are prefixed `del_`, since every backend spec shares one binary.

# Every stored version of note `id`, oldest first.
private def del_versions(db : Burl::Database, id : Int64) : Array(Bytes)
  stable = db.db.scalar("SELECT stable_id FROM notes WHERE id = ?", id).as(String)
  db.db.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
    stable, as: Bytes)
end

private def del_rows(db : Burl::Database, hash : Bytes) : Array(Bytes)
  db.db.query_all("SELECT child_hash FROM object_edges WHERE parent_hash = ? ORDER BY seq", hash, as: Bytes)
end

# Rewrites `hash`'s full rows as a delta against `base`, as the writer
# would, and answers whether a delta was written.
private def del_rewrite(db : Burl::Database, hash : Bytes, base : Bytes) : Bool
  list = del_rows(db, hash)
  base_list = Burl::EdgeLists.resolve(db.db, base)
  wrote = false
  db.db.using_connection do |conn|
    conn.exec "BEGIN IMMEDIATE"
    conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", hash
    wrote = Burl::EdgeLists.store_delta!(conn, hash, list, base, base_list)
    unless wrote
      list.each_with_index do |child, i|
        conn.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)", hash, i.to_i64, child
      end
    end
    conn.exec "COMMIT"
  end
  wrote
end

# Every list in `db` stored in full, as a file written before v38 holds
# them, so a spec can write its own deltas over a known starting point.
private def del_flatten(db : Burl::Database) : Nil
  db.db.using_connection { |conn| Burl::EdgeLists.flatten!(conn) }
end

# A note of ten lines, appended to `extra` times, each version but the
# first rewritten here as a delta of the one before, whatever the writer
# stored. Yields the note's versions.
private def del_chain(extra : Int32, & : Burl::Database, Array(Bytes) ->) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    body = (1..10).map { |i| "line #{i}" }.join("\n")
    note = notes.create(nil, "Chain", body: body)
    extra.times do |i|
      body += "\nmore #{i}"
      notes.set_body(note.id, body)
    end
    del_flatten(db)
    versions = del_versions(db, note.id)
    # The fixture fired: one version per write, each one line longer.
    versions.size.should eq(extra + 1)
    lists = versions.map { |v| del_rows(db, v) }
    versions.each_cons_pair { |base, v| del_rewrite(db, v, base).should be_true }
    versions.zip(lists) { |v, list| Burl::EdgeLists.resolve(db.db, v).should eq(list) } if extra < 20
    yield db, versions
  end
end

private def del_damaged(db : Burl::Database, hash : Bytes, pattern : Regex) : Nil
  expect_raises(Burl::EdgeLists::Damaged, pattern) { Burl::EdgeLists.resolve(db.db, hash) }
end

describe Burl::EdgeLists do
  # Predicted: an append is one COPY of the lines before it and one ADD.
  it "writes an append as a copy and an add, and reads it back as the full list" do
    del_chain(1) do |db, versions|
      newest = versions.last
      db.db.scalar("SELECT count(*) FROM edge_copies WHERE parent_hash = ?", newest).as(Int64).should eq(1)
      db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq >= 0", newest).as(Int64).should eq(1)
      Burl::EdgeLists.digests_to_itself?(db.db, newest).should be_true
      Burl::EdgeLists.depth(db.db, newest).should eq(1)
    end
  end

  # Predicted: rule 4. A list of three gains nothing from a delta, so it is
  # left to the caller to store in full.
  it "declines a delta that is not smaller than the list" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Short", body: "a\nb")
      notes.set_body(note.id, "a\nb\nc")
      del_flatten(db)
      base, newest = del_versions(db, note.id).last(2)
      del_rewrite(db, newest, base).should be_false
      db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ? AND seq = -1", newest).as(Int64).should eq(0)
    end
  end

  # Predicted: rule 5 follows from rule 4. In every delta the chain
  # writes, the `object_edges` rows number fewer than the list's entries.
  it "keeps every delta's object_edges rows fewer than its list's entries" do
    del_chain(12) do |db, versions|
      versions.skip(1).each do |v|
        rows = db.db.scalar("SELECT count(*) FROM object_edges WHERE parent_hash = ?", v).as(Int64)
        rows.should be < Burl::EdgeLists.resolve(db.db, v).size
      end
    end
  end

  # Predicted: a version 127 deltas from its full list reads, and one 128
  # away is refused, so no read opens more than 128 lists.
  it "reads 127 deltas deep and refuses 128" do
    del_chain(128) do |db, versions|
      Burl::EdgeLists.depth(db.db, versions[127]).should eq(127)
      Burl::EdgeLists.depth(db.db, versions[128]).should be_nil
      Burl::EdgeLists.resolve(db.db, versions[127]).size.should eq(10 + 127)
      del_damaged(db, versions[128], /more than 127 versions/)
    end
  end

  # Predicted: a base cycle ends at the depth bound instead of recursing.
  it "refuses a base cycle" do
    del_chain(2) do |db, versions|
      db.db.exec "UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = -1", versions[2], versions[1]
      elapsed = Time.measure { del_damaged(db, versions[2], /more than 127 versions/) }
      elapsed.should be < 1.second
    end
  end

  it "refuses a delta whose base is not a note" do
    del_chain(1) do |db, versions|
      block = db.db.query_one("SELECT hash FROM objects WHERE kind = 'block' LIMIT 1", as: Bytes)
      db.db.exec "UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = -1", block, versions[1]
      del_damaged(db, versions[1], /base from an object that is not a note/)
    end
  end

  it "refuses a delta on an object that is not a note" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "N", body: "one")
      root = db.db.query_one("SELECT hash FROM merkle_roots WHERE kind = 'live'", as: Bytes)
      db.db.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, -1, ?)", root, root
      del_damaged(db, root, /only a note's list may be one/)
    end
  end

  it "refuses a copy past its base's end" do
    del_chain(1) do |db, versions|
      db.db.exec "UPDATE edge_copies SET len = len + 1 WHERE parent_hash = ?", versions[1]
      del_damaged(db, versions[1], /copies 11 entries from 0 of a 10-entry base/)
    end
  end

  it "refuses copies with no base row" do
    del_chain(1) do |db, versions|
      db.db.exec "DELETE FROM object_edges WHERE parent_hash = ? AND seq = -1", versions[1]
      del_damaged(db, versions[1], /copies from a base it does not name/)
    end
  end

  it "refuses a gap in the operations, and an index used twice" do
    del_chain(1) do |db, versions|
      db.db.exec "INSERT INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, 1, 0, 1)", versions[1]
      del_damaged(db, versions[1], /no single operation at index 1/)
      db.db.exec "DELETE FROM edge_copies WHERE parent_hash = ? AND seq = 1", versions[1]
      db.db.exec "UPDATE object_edges SET seq = 2 WHERE parent_hash = ? AND seq = 1", versions[1]
      del_damaged(db, versions[1], /no single operation at index 1/)
    end
  end

  # Predicted: a copy shortened by one is in range, so it reads, and
  # only the digest shows the list is wrong.
  it "tells a wrong delta by its digest" do
    del_chain(1) do |db, versions|
      db.db.exec "UPDATE edge_copies SET len = len - 1 WHERE parent_hash = ?", versions[1]
      Burl::EdgeLists.resolve(db.db, versions[1]).size.should eq(10)
      Burl::EdgeLists.digests_to_itself?(db.db, versions[1]).should be_false
    end
  end
end
