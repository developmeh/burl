require "./spec_helper"

# `Merkle#ingest!` (plan 247 slice B, note 1930's storage seam): the diff
# sync's only write to the object store. Helpers are prefixed `ingest_`,
# since every backend spec shares one binary.

# Every object `root` reaches in `db`, children before parents, each with
# its kind, body and child list, read the way the sync reads them.
private def ingest_closure(db : Burl::Database, root : String) : Array({String, String, String, Array(String)})
  acc = [] of {String, String, String, Array(String)}
  ingest_visit(db, root, Set(String).new, acc)
  acc
end

private def ingest_visit(db : Burl::Database, hash : String, seen : Set(String),
                         acc : Array({String, String, String, Array(String)})) : Nil
  return unless seen.add?(hash)
  children = db.merkle.edges_of(hash)
  children.each { |child| ingest_visit(db, child, seen, acc) }
  kind, body = db.db.query_one("SELECT kind, body FROM objects WHERE hash = ?", Burl::Merkle.bin(hash), as: {String, String})
  acc << {hash, kind, body, children}
end

private def ingest_count(db : Burl::Database, table : String) : Int64
  db.db.scalar("SELECT count(*) FROM #{table}").as(Int64)
end

describe "Burl::Merkle#ingest! (plan 247, slice B)" do
  # Predicted: every object of one notebook's live tree, ingested into a
  # second, reads back with the same body and the same child list, and is
  # reported new once and held the second time.
  it "stores another file's objects as themselves, once" do
    with_test_db do |source|
      notes = Burl::Notes.new(source.db)
      parent = notes.create(nil, "Parent", body: "one\ntwo\nthree")
      notes.create(parent.id, "Child", body: "four")
      source.save
      root = source.merkle.root_hash
      objects = ingest_closure(source, root)
      # The fixture fired: a root, two notes, four blocks and the settings.
      objects.size.should be >= 7
      with_test_db do |target|
        before = ingest_count(target, "objects")
        target.db.transaction do
          objects.each { |h, k, b, c| target.merkle.ingest!(h, k, b, c).should be_true }
        end
        ingest_count(target, "objects").should eq(before + objects.size)
        objects.each do |h, _, b, c|
          target.merkle.edges_of(h).should eq(c)
          target.db.scalar("SELECT body FROM objects WHERE hash = ?", Burl::Merkle.bin(h)).as(String).should eq(b)
        end
        edges = ingest_count(target, "object_edges")
        objects.each { |h, k, b, c| target.merkle.ingest!(h, k, b, c).should be_false }
        ingest_count(target, "objects").should eq(before + objects.size)
        ingest_count(target, "object_edges").should eq(edges)
        # No tree moved: the target's live root is its own.
        target.merkle.root_hash.should_not eq(root)
      end
    end
  end

  # Predicted: a body, a child list or a kind that does not match the hash
  # raises before anything is written.
  it "refuses an object whose hash does not match what it came with, and writes nothing" do
    with_test_db do |source|
      notes = Burl::Notes.new(source.db)
      notes.create(nil, "Only", body: "a\nb")
      source.save
      note_hash, kind, body, children = ingest_closure(source, source.merkle.root_hash).find! { |_, k, _, c| k == "note" && c.size >= 2 }
      with_test_db do |target|
        objects = ingest_count(target, "objects")
        edges = ingest_count(target, "object_edges")
        expect_raises(Burl::Merkle::Error, /hashes to/) do
          target.merkle.ingest!(note_hash, kind, body + "x", children)
        end
        expect_raises(Burl::Merkle::Error, /hashes to/) do
          target.merkle.ingest!(note_hash, kind, body, children.reverse)
        end
        expect_raises(Burl::Merkle::Error, /hashes to/) do
          target.merkle.ingest!(note_hash, kind, body, children[0...-1])
        end
        ingest_count(target, "objects").should eq(objects)
        ingest_count(target, "object_edges").should eq(edges)
        # The control: the same object as it came is accepted.
        target.merkle.ingest!(note_hash, kind, body, children).should be_true
      end
    end
  end

  # Predicted: `base` changes nothing in today's storage; the list is
  # stored whole either way.
  it "takes a base and stores the full list today" do
    with_test_db do |source|
      notes = Burl::Notes.new(source.db)
      note = notes.create(nil, "Versions", body: "a\nb")
      source.save
      v1 = source.merkle.hash_of(note.id).not_nil!
      notes.set_body(note.id, "a\nb\nc")
      source.save
      v2 = source.merkle.hash_of(note.id).not_nil!
      v1.should_not eq(v2)
      with_test_db do |target|
        {v1, v2}.each do |version|
          ingest_closure(source, version).each do |h, k, b, c|
            target.merkle.ingest!(h, k, b, c, base: (h == v2 ? v1 : nil))
          end
        end
        target.merkle.edges_of(v2).should eq(source.merkle.edges_of(v2))
        target.merkle.edges_of(v2).size.should eq(3)
      end
    end
  end
end
