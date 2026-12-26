require "./spec_helper"
require "./support/recipe_wire"

# One write window is one `Notes#atomically` (BATCH-TREE). However the
# tree is brought up to date inside it, what it leaves, and what it
# answers on the way, must be what a rebuild from the rows gives: the
# root and every note's hash. A write taken back leaves the old ones.

# Faults the examples below set and clear. The wrappers change nothing
# while they are nil.
module Burl::Verbs
  # A note `.done` writes and does not report, once.
  class_property scope_spec_unreported : Int64?

  def self.done(notes : Notes, note : Int64, wrote : Enumerable(Int64), data,
                touched : Enumerable(Int64) = [] of Int64) : Done
    if unreported = scope_spec_unreported
      self.scope_spec_unreported = nil
      notes.session.as(DB::Connection).exec("UPDATE notes SET title = 'changed' WHERE id = ?", unreported)
      notes.merkle.touch!(unreported)
    end
    previous_def
  end
end

class Burl::Merkle
  class_property? scope_spec_publish_fails : Bool = false

  private def publish_root!(checkpoint : Bool = true) : String
    raise "the last update failed" if Burl::Merkle.scope_spec_publish_fails?
    previous_def
  end
end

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
# A write an archived note refuses is left refused.
private def one_write(conn : DB::Connection, notes : Burl::Notes, random : Random) : Nil
  ids = note_ids(conn)
  if ids.empty?
    notes.create(nil, "First", body: "first")
    return
  end
  id = ids.sample(random)
  word = random.rand(1_000_000)
  case random.rand(13)
  when 0, 1
    notes.create(random.rand(3) == 0 ? nil : id, "New #{word}", body: "new")
  when 2, 3
    notes.set_body(id, "body #{word}\nsecond")
  when 4
    notes.rename(id, "Named #{word}")
  when 5, 6
    targets = ids.reject { |to| under?(conn, to, id) }
    to = targets.empty? || random.rand(3) == 0 ? nil : targets.sample(random)
    notes.move(id, to, notes.next_sort_key(to))
  when 7
    notes.delete(id) if ids.size > 6
  when 8
    Burl::Archive.archive!(notes, id) if random.rand(3) == 0
  when 9
    Burl::Guidance.new(conn, merkle: notes.merkle).set(id, ["Guide #{word}"])
  when 10
    notes.blocks.of(id).first?.try(&.stable_id).try { |line| notes.annotate(id, line, "Remark #{word}") }
  when 11
    Burl::Attachments.new(conn).add(id, "#{word}.txt", "file #{word}".to_slice)
  else
    gone = notes.find(id).not_nil!
    if ids.size > 6
      notes.delete(id)
      notes.restore(gone)
    end
  end
rescue Burl::ReadOnly::Refused | Burl::Annotations::Error | Burl::Notes::CycleError | Burl::Archive::Error
end

# One of the reads a write makes on its way, against a rebuild.
private def one_read(conn : DB::Connection, notes : Burl::Notes, random : Random, at : String) : Nil
  ids = note_ids(conn)
  return if ids.empty?
  id = ids.sample(random)
  computed = notes.merkle.compute
  case random.rand(4)
  when 0
    fail "#{at}: hash_of #{id}" unless notes.merkle.hash_of(id) == computed.note_hashes[id]
  when 1
    Burl::Notes.hashes_up(conn, [id]).each do |above, hash|
      fail "#{at}: hashes_up of #{id}, at #{above}" unless hash == computed.note_hashes[above]
    end
  when 2
    fail "#{at}: root_hash" unless notes.merkle.root_hash == computed.root_hash
  else
    fail "#{at}: named_trees" unless notes.merkle.named_trees.any?(&.hash.==(computed.root_hash))
  end
end

describe "the tree after one write window" do
  it "is a rebuild's, over a long mixed run of writes and reads" do
    [20261225_u64].each do |seed|
      random = Random.new(seed)
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        seeded(notes)
        60.times do |batch|
          notes.atomically do |conn|
            (1 + random.rand(12)).times do |step|
              one_write(conn, notes, random)
              one_read(conn, notes, random, "seed #{seed}, batch #{batch}, step #{step}") if random.rand(4) == 0
            end
          end
          fail "seed #{seed}, batch #{batch}" unless notes.merkle.consistent?
        end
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

private def scope_copy(from : Burl::Database, &)
  with_scratch_path do |path|
    from.save
    File.copy(from.path, path)
    db = Burl::Database.open(path)
    begin
      yield db
    ensure
      db.close
    end
  end
end

describe "what a write window must not let through (BATCH-TREE)" do
  it "leaves two copies given the same writes, in one window and step by step, the same tree" do
    with_test_db do |home|
      top, mid, leaf, other = seeded(Burl::Notes.new(home.db))
      scope_copy(home) do |desk|
        writes = ->(notes : Burl::Notes) do
          lines = notes.blocks.of(leaf.id).map { |b| {b.stable_id.as(String?), "leaf, edited"} }
          notes.set_body_lines(leaf.id, lines)
          notes.rename(mid.id, "Middle")
          notes.move(mid.id, other.id, notes.next_sort_key(other.id))
          notes.delete(top.id)
        end
        one = Burl::Notes.new(home.db)
        one.atomically { writes.call(one) }
        steps = Burl::Notes.new(desk.db)
        writes.call(steps)

        one.merkle.stored_root_hash.should eq(steps.merkle.stored_root_hash)
        one.merkle.consistent?.should be_true
      end
    end
  end

  it "counts an attachment added inside it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, _, leaf, _ = seeded(notes)

      notes.atomically do |conn|
        notes.set_body(leaf.id, "leaf, edited")
        Burl::Attachments.new(conn).add(leaf.id, "a.txt", "a".to_slice)
      end

      notes.merkle.consistent?.should be_true
    end
  end

  it "refuses a sent recipe that wrote a note put away without saying so" do
    with_wire do |_, notes, tools|
      old = notes.create(nil, "Old", "kept")
      live = notes.create(nil, "Live", "live")
      tools.call("burl_note_archive", JSON.parse(%({"id":#{old.id}})))

      Burl::Verbs.scope_spec_unreported = old.id
      begin
        answer = wire_run(tools, wire_recipe("Rename [[Live]] to \"Other\""), base: wire_base(tools, live.id))
        answer.status.should eq("failed")
        answer.reason.should contain(%(("Old") is archived))
      ensure
        Burl::Verbs.scope_spec_unreported = nil
      end
      notes.find(old.id).not_nil!.title.should eq("Old")
    end
  end

  it "keeps the old tree and no marks when the last update fails" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, _, leaf, other = seeded(notes)
      before = stored(db, notes)

      Burl::Merkle.scope_spec_publish_fails = true
      begin
        expect_raises(Exception, "the last update failed") do
          notes.atomically { notes.set_body(leaf.id, "leaf, edited") }
        end
      ensure
        Burl::Merkle.scope_spec_publish_fails = false
      end

      stored(db, notes).should eq(before)
      notes.set_body(other.id, "other, edited")
      notes.merkle.consistent?.should be_true
    end
  end
end

describe "what has been seen, asked inside a write window (BATCH-TREE)" do
  it "names a note the window has edited" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      _, _, leaf, _ = seeded(notes)
      Burl::Seen.new(db.db, notes, "device-a").enable!

      notes.atomically do |conn|
        # The block writer marks the note and logs nothing: a logged write
        # would hash it before anything was asked.
        notes.blocks.replace_all(leaf.id, "leaf, edited")
        Burl::Seen.new(conn, notes, "device-a").unseen_ids.should contain(leaf.id)
      end
    end
  end

  it "records a note the window has made, when it catches up" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      seeded(notes)
      Burl::Seen.new(db.db, notes, "device-a").enable!
      db.db.exec("DELETE FROM note_seen WHERE note_stable_id = ?", Burl::Seen::CATCH_UP_MARK)

      notes.atomically do |conn|
        made = notes.create(nil, "Made", body: "made")
        notes.blocks.replace_all(made.id, "made, edited")
        Burl::Seen.new(conn, notes, "device-a").catch_up!.should be_true
        recorded = conn.scalar("SELECT n.seen_hash FROM note_seen n JOIN notes m ON m.stable_id = n.note_stable_id WHERE m.id = ?", made.id)
        Burl::Merkle.hex(recorded.as(Bytes)).should eq(notes.merkle.compute.note_hashes[made.id])
      end
    end
  end
end
