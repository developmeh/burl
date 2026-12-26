require "./spec_helper"

# One write window is one `Notes#atomically` (BATCH-TREE). However the
# tree is brought up to date inside it, what it leaves must be what a
# rebuild from the rows gives: the root and every note's hash. A write
# taken back leaves the old ones.

private def stored(db : Burl::Database, notes : Burl::Notes) : {String?, Array({Int64, String})}
  rows = [] of {Int64, String}
  db.db
    .query("SELECT note_id, hash FROM note_hashes ORDER BY note_id") do |rs|
      rs.each { rows << {rs.read(Int64), Burl::Merkle.hex(rs.read(Bytes))} }
    end
  {notes.merkle.stored_root_hash, rows}
end

private def note_ids(conn : DB::Connection) : Array(Int64)
  conn.query_all("SELECT id FROM notes ORDER BY id", as: Int64)
end

private def under?(conn : DB::Connection, id : Int64, above : Int64) : Bool
  current = id.as(Int64?)
  while current
    return true if current == above
    current = conn.query_one("SELECT parent_id FROM notes WHERE id = ?", current, as: Int64?)
  end
  false
end

# Three levels, so a write has ancestors to mark.
private def seeded(notes : Burl::Notes) : {Burl::Note, Burl::Note, Burl::Note, Burl::Note}
  top = notes.create(nil, "Top", body: "top")
  mid = notes.create(top.id, "Mid", body: "mid")
  leaf = notes.create(mid.id, "Leaf", body: "leaf")
  other = notes.create(nil, "Other", body: "other")
  {top, mid, leaf, other}
end

# Reads on the write's own connection, which alone sees what it has done.
private def one_write(conn : DB::Connection, notes : Burl::Notes, random : Random) : Nil
  ids = note_ids(conn)
  if ids.empty?
    notes.create(nil, "First", body: "first")
    return
  end
  id = ids.sample(random)
  case random.rand(8)
  when 0, 1
    notes.create(random.rand(3) == 0 ? nil : id, "New #{random.rand(1_000_000)}", body: "new")
  when 2, 3
    notes.set_body(id, "body #{random.rand(1_000_000)}\nsecond")
  when 4
    notes.rename(id, "Named #{random.rand(1_000_000)}")
  when 5, 6
    targets = ids.reject { |to| under?(conn, to, id) }
    to = targets.empty? || random.rand(3) == 0 ? nil : targets.sample(random)
    notes.move(id, to, notes.next_sort_key(to))
  else
    notes.delete(id) if ids.size > 6
  end
end

describe "the tree after one write window" do
  it "is a rebuild's, over a long mixed run of writes" do
    seed = ENV["BURL_SPEC_SEED"]?.try(&.to_u64) || 20261225_u64
    random = Random.new(seed)
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      seeded(notes)
      40.times do |batch|
        notes.atomically do |conn|
          (1 + random.rand(12)).times { one_write(conn, notes, random) }
        end
        fail "seed #{seed}, batch #{batch}" unless notes.merkle.consistent?
      end
    end
  end

  it "is a rebuild's when a child and then its parent are written" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, mid, leaf, _ = seeded(notes)

      notes.atomically do
        notes.set_body(leaf.id, "leaf, edited")
        notes.set_body(mid.id, "mid, edited")
      end

      notes.merkle.consistent?.should be_true
      # The parent's saved version names the child as edited.
      logged = db.db.query_one(
        "SELECT version FROM note_log WHERE note = ? AND kind = 'save' ORDER BY seq DESC LIMIT 1",
        mid.stable_id, as: Bytes)
      Burl::Merkle.hex(logged).should eq(notes.merkle.hash_of(mid.id))
    end
  end

  it "is a rebuild's when a note is edited, its parent moved and the old place deleted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top, mid, leaf, other = seeded(notes)

      notes.atomically do
        notes.set_body(leaf.id, "leaf, edited")
        notes.move(mid.id, other.id, notes.next_sort_key(other.id))
        notes.delete(top.id)
      end

      notes.merkle.consistent?.should be_true
    end
  end

  it "is a rebuild's when a note is archived beside another write" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, mid, leaf, other = seeded(notes)

      notes.atomically do
        notes.set_body(leaf.id, "leaf, edited")
        Burl::Archive.archive!(notes, mid.id)
        notes.set_body(other.id, "other, edited")
      end

      notes.merkle.consistent?.should be_true
    end
  end

  it "reads current hashes inside the window" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top, _, leaf, _ = seeded(notes)

      notes.atomically do
        notes.set_body(leaf.id, "leaf, edited")
        computed = notes.merkle.compute
        notes.merkle.hash_of(top.id).should eq(computed.note_hashes[top.id])
        notes.merkle.root_hash.should eq(computed.root_hash)
      end
    end
  end

  it "is the old one when the write is taken back halfway" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top, mid, leaf, other = seeded(notes)
      before = stored(db, notes)

      expect_raises(Exception, "taken back") do
        notes.atomically do
          notes.set_body(leaf.id, "leaf, edited")
          notes.create(mid.id, "Added", body: "added")
          notes.move(top.id, other.id, notes.next_sort_key(other.id))
          raise "taken back"
        end
      end

      stored(db, notes).should eq(before)
      notes.merkle.consistent?.should be_true

      # And nothing of it is left to reach the next write.
      notes.set_body(other.id, "other, edited")
      notes.merkle.consistent?.should be_true
    end
  end
end

private def checkpoints(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM merkle_roots WHERE kind = 'checkpoint'").as(Int64)
end

# The tree the delete of `note` left a history point for.
private def kept_for(db : Burl::Database, note : Burl::Note) : String
  Burl::Merkle.hex(db.db.query_one(
    "SELECT hash FROM merkle_roots WHERE kind = 'history' AND reason = ?",
    "delete #{note.stable_id}", as: Bytes))
end

describe "what one write window leaves behind (BATCH-TREE)" do
  it "is one checkpoint, however many notes it wrote" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, mid, leaf, other = seeded(notes)
      before = checkpoints(db)

      notes.atomically do
        notes.set_body(leaf.id, "leaf, edited")
        notes.set_body(mid.id, "mid, edited")
        notes.set_body(other.id, "other, edited")
      end

      checkpoints(db).should eq(before + 1)
    end
  end

  it "keeps the tree from before the write for a delete of a note it had not changed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, _, leaf, other = seeded(notes)
      before = notes.merkle.stored_root_hash

      notes.atomically do
        notes.set_body(leaf.id, "leaf, edited")
        notes.delete(other.id)
      end

      kept_for(db, other).should eq(before)
    end
  end

  it "keeps the tree as it stood for a delete of a note with an edit under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, mid, leaf, _ = seeded(notes)
      stood = ""

      notes.atomically do
        notes.set_body(leaf.id, "leaf, edited")
        stood = notes.merkle.compute.root_hash
        notes.delete(mid.id)
      end

      kept_for(db, mid).should eq(stood)
    end
  end

  it "keeps the tree as it stood for a delete of a note under one the write moved" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, mid, leaf, other = seeded(notes)
      stood = ""

      notes.atomically do
        notes.move(mid.id, other.id, notes.next_sort_key(other.id))
        stood = notes.merkle.compute.root_hash
        notes.delete(leaf.id)
      end

      kept_for(db, leaf).should eq(stood)
    end
  end

  it "is seen by a Merkle of another writer's own" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, _, leaf, other = seeded(notes)

      notes.atomically do |conn|
        notes.set_body(leaf.id, "leaf, edited")
        Burl::Merkle.new(conn).touch!(other.id)
        notes.set_body(other.id, "other, edited")
      end

      notes.merkle.consistent?.should be_true
    end
  end
end
