require "./spec_helper"

# The writer side of ADR-0063: a note version is stored as a delta of the
# version it replaced, a full list every 128 versions, and only where the
# writer's rules allow. Every version, in either form, reads back as the
# list it hashes over. Helpers are prefixed `mdw_`, since every backend
# spec shares one binary.

private def mdw_versions(db : Burl::Database, id : Int64) : Array(Bytes)
  stable = db.db.scalar("SELECT stable_id FROM notes WHERE id = ?", id).as(String)
  db.db.query_all("SELECT hash FROM objects WHERE kind = 'note' AND substr(body, instr(body, ',32:') + 4, 32) = ? ORDER BY rowid",
    stable, as: Bytes)
end

private def mdw_is_delta?(db : Burl::Database, hash : Bytes) : Bool
  !db.db.query_one?("SELECT 1 FROM object_edges WHERE parent_hash = ? AND seq = -1", hash, as: Int64).nil?
end

private def mdw_rows(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM object_edges").as(Int64) +
    db.db.scalar("SELECT count(*) FROM edge_copies").as(Int64)
end

private def mdw_lines(n : Int32, tag = "line") : String
  (1..n).map { |i| "#{tag} #{i}" }.join("\n")
end

describe "Merkle's delta writer (ADR-0063)" do
  # Predicted: one line appended to a 3,500-line note two levels down
  # stores 30 rows or fewer across the note and its ancestors. Today's
  # writer stores the note's whole list again, 3,501 rows for the note.
  it "stores an append in proportion to the change, not to the note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top = notes.create(nil, "Work", body: mdw_lines(12, "work"))
      mid = notes.create(top.id, "Handoffs", body: mdw_lines(40, "handoff"))
      body = mdw_lines(3_500)
      note = notes.create(mid.id, "Todo", body: body)
      notes.set_body(note.id, body + "\nlater 1")
      before = mdw_rows(db)
      notes.set_body(note.id, body + "\nlater 1\nlater 2")
      written = mdw_rows(db) - before
      # The fixture fired: the append made a new version, stored as a delta.
      newest = mdw_versions(db, note.id).last
      mdw_is_delta?(db, newest).should be_true
      Burl::EdgeLists.resolve(db.db, newest).size.should eq(3_502)
      written.should be <= 30
    end
  end

  # Predicted: versions 1 to 127 are deltas, 127 deep at the last, and
  # the 128th is a full list; the 129th starts the next chain.
  it "stores a full list every 128 versions" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      body = mdw_lines(10)
      note = notes.create(nil, "Chain", body: body)
      129.times do |i|
        body += "\nmore #{i}"
        notes.set_body(note.id, body)
      end
      versions = mdw_versions(db, note.id)
      versions.size.should eq(130)
      Burl::EdgeLists.depth(db.db, versions[0]).should eq(0)
      Burl::EdgeLists.depth(db.db, versions[1]).should eq(1)
      Burl::EdgeLists.depth(db.db, versions[127]).should eq(127)
      Burl::EdgeLists.depth(db.db, versions[128]).should eq(0)
      Burl::EdgeLists.depth(db.db, versions[129]).should eq(1)
    end
  end

  # Predicted: rule 1. No object but a note ever has a base row, though
  # every write above made a new root and a guidance edit a new guidance
  # object.
  it "stores roots and every other kind in full" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Plain", body: mdw_lines(20))
      notes.create(note.id, "Kid", body: "kid")
      10.times { |i| notes.set_body(note.id, mdw_lines(20) + "\nedit #{i}") }
      # The fixture fired: roots were written, and notes became deltas.
      db.db.scalar("SELECT count(*) FROM objects WHERE kind = 'root'").as(Int64).should be > 10
      db.db.scalar("SELECT count(*) FROM object_edges e JOIN objects o ON o.hash = e.parent_hash " \
                   "WHERE e.seq = -1 AND o.kind = 'note'").as(Int64).should be > 0
      db.db.scalar("SELECT count(*) FROM object_edges e JOIN objects o ON o.hash = e.parent_hash " \
                   "WHERE e.seq = -1 AND o.kind <> 'note'").as(Int64).should eq(0)
    end
  end

  # Predicted: rule 2. Gaining a large file changes the note's tag
  # (ADR-0056), so that version is a full list though a base exists.
  it "stores a version in full when its tag differs from the one it replaced" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Talk", body: mdw_lines(20))
      notes.set_body(note.id, mdw_lines(21))
      notes.attachments.add_chunked(note.id, "talk.pdf", "pdf bytes".to_slice)
      db.merkle.touch!(note.id)
      versions = mdw_versions(db, note.id)
      tags = versions.map { |v| db.db.scalar("SELECT substr(body, 1, instr(body, ',')) FROM objects WHERE hash = ?", v).as(String) }
      # The fixture fired: the last version's tag is not the one before it.
      tags.last.should_not eq(tags[-2])
      mdw_is_delta?(db, versions[-2]).should be_true
      mdw_is_delta?(db, versions.last).should be_false
    end
  end

  # Predicted: rule 6. A rebuild writes the new version in full.
  it "stores what a rebuild writes in full" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Rebuilt", body: mdw_lines(20))
      notes.set_body(note.id, mdw_lines(21))
      db.db.exec "UPDATE blocks SET text = 'changed under the tree' WHERE note_id = ? AND ordinal = (SELECT min(ordinal) FROM blocks WHERE note_id = ?)", note.id, note.id
      db.merkle.rebuild!
      newest = mdw_versions(db, note.id).last
      mdw_is_delta?(db, newest).should be_false
      db.merkle.consistent?.should be_true
    end
  end

  # Predicted: after 600 writes of every shape across six notes (appends,
  # inserts, deletes, swapped lines, edits, new children),
  # every object with a list reads back a list that digests to its hash,
  # and the live tree is consistent.
  it "reads every version back as the list it hashes over" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      rng = Random.new(247)
      ids = (1..6).map { |i| notes.create(nil, "N#{i}", body: mdw_lines(30, "n#{i}")).id }
      bodies = ids.to_h { |id| {id, (1..30).map { |j| "n#{id} #{j}" }} }
      600.times do |step|
        id = ids.sample(rng)
        lines = bodies[id]
        case rng.rand(6)
        when 0 then lines << "added #{step}"
        when 1 then lines.insert(rng.rand(lines.size + 1), "inserted #{step}")
        when 2 then lines.delete_at(rng.rand(lines.size)) if lines.size > 3
        when 3
          a = rng.rand(lines.size)
          b = rng.rand(lines.size)
          lines[a], lines[b] = lines[b], lines[a]
        when 4 then lines[rng.rand(lines.size)] = "edited #{step}"
        else
          notes.create(ids.sample(rng), "kid #{step}", body: "kid #{step}")
        end
        notes.set_body(id, lines.join("\n"))
      end
      with_lists = db.db.query_all("SELECT DISTINCT parent_hash FROM object_edges", as: Bytes)
      deltas = db.db.scalar("SELECT count(*) FROM object_edges WHERE seq = -1").as(Int64)
      # The fixture fired: hundreds of versions, most of them deltas.
      with_lists.size.should be > 600
      deltas.should be > 300
      with_lists.each { |hash| Burl::EdgeLists.digests_to_itself?(db.db, hash).should be_true }
      db.merkle.consistent?.should be_true
    end
  end

  # Predicted: `#ingest!` stores a received note version as a delta of the
  # base slice B names, and a received root in full though a base is
  # named (rule 1). `#ingest!` checks a hash against the body and list it
  # came with and parses neither, so each received object here is a held
  # one's body with a longer list.
  it "takes ingest!'s base for a note, and never for a root" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Synced", body: mdw_lines(20))
      db.db.using_connection { |conn| Burl::EdgeLists.flatten!(conn) }
      base = mdw_versions(db, note.id).last.hexstring
      list = db.merkle.edges_of(base)
      body = db.db.scalar("SELECT body FROM objects WHERE hash = ?", base.hexbytes).as(String)
      children = list + [list.first]
      received = Burl::Merkle::Blob.of("note", body, children)
      db.merkle.ingest!(received.hash, "note", body, children, base: base).should be_true
      mdw_is_delta?(db, received.hash.hexbytes).should be_true
      db.merkle.edges_of(received.hash).should eq(children)

      # Two received roots, the second one entry longer than the first and
      # naming it as base. Long enough that a delta would be smaller, so
      # only rule 1 keeps the second in full.
      root_body = db.db.scalar("SELECT body FROM objects WHERE hash = ?", db.merkle.root_hash.hexbytes).as(String)
      first_children = db.merkle.edges_of(db.merkle.root_hash) + list
      first = Burl::Merkle::Blob.of("root", root_body, first_children)
      db.merkle.ingest!(first.hash, "root", root_body, first_children).should be_true
      second_children = first_children + [received.hash]
      second = Burl::Merkle::Blob.of("root", root_body, second_children)
      db.merkle.ingest!(second.hash, "root", root_body, second_children, base: first.hash).should be_true
      mdw_is_delta?(db, second.hash.hexbytes).should be_false
      db.merkle.edges_of(second.hash).should eq(second_children)
    end
  end
end
