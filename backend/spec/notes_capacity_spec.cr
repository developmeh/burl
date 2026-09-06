require "./spec_helper"

# Ticket #106: a `.burl` past 65,534 notes could be neither saved,
# compacted, nor copied out -- `entries.size.to_u16` in `ZipWriter.build`
# raised a bare `OverflowError`, and `compact!`, the only in-app recovery
# path, raised identically. The decision recorded on #106 is "cap and
# refuse legibly" rather than full ZIP64 support: this proves both halves
# of that -- the ceiling is enforced with a named, actionable error
# instead of the bare `OverflowError`, a database already at the ceiling
# keeps working exactly as before (no regression), and a save or compact
# that hits the ceiling still leaves the existing file exactly as it
# found it (the property the ticket says is worth preserving
# deliberately).
#
# `Burl::Notes::MAX_NOTES` (65,534) is `UInt16::MAX - 1`: the classic
# EOCD's entry-count fields are `UInt16`, and the lean tail always adds
# one entry beyond the notes themselves (`README.txt`), so the ceiling on
# notes is one less than the ceiling on entries. `backend/db/
# note_count_bench.cr` reaches the identical number independently.
#
# Seeded with raw `INSERT`s rather than `Notes#create`, the same choice
# `note_count_bench.cr` makes and for the same reason: this is a test of
# what the database does once it *holds* this many rows, not of how
# expensive `#create`'s block/link machinery is to run 65,534 times, and
# a real run of that machinery here would cost minutes rather than
# seconds. It is also the shape `checkout.cr` and `import.cr` write
# through -- both insert notes with raw SQL rather than through
# `Notes#create` -- so it doubles as the fixture for the paths that
# bypass `#create`'s guard entirely and rely on `ZipWriter.build`'s
# backstop.
private def seed_notes_directly!(db, n : Int32) : Nil
  db.exec "BEGIN"
  n.times do |i|
    db.exec(
      "INSERT INTO notes (parent_id, sort_key, title, body, stable_id) " \
      "VALUES (NULL, :k, :t, :b, :s)",
      "V#{i.to_s.rjust(9, '0')}1", "Note #{i}", "body", "seed-#{i}-#{Random.rand(1_000_000_000)}")
  end
  db.exec "COMMIT"
end

describe Burl::ZipWriter do
  describe ".build" do
    it "writes exactly UInt16::MAX entries -- the format's real ceiling" do
      entries = Array.new(UInt16::MAX.to_i32) { |i| Burl::ZipWriter::Entry.new("f#{i}.txt", Bytes.empty) }
      bytes = Burl::ZipWriter.build(entries)
      bytes.size.should be > 0
    end

    it "refuses one more with a named error, not a bare OverflowError" do
      entries = Array.new(UInt16::MAX.to_i32 + 1) { |i| Burl::ZipWriter::Entry.new("f#{i}.txt", Bytes.empty) }
      expect_raises(Burl::ZipWriter::TooManyEntriesError, /65536/) do
        Burl::ZipWriter.build(entries)
      end
    end
  end
end

describe Burl::Notes do
  describe "#create" do
    it "refuses the note that would push the .burl over the format ceiling, " \
       "and leaves the table exactly as it found it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        seed_notes_directly!(db.db, Burl::Notes::MAX_NOTES)
        notes.count.should eq(Burl::Notes::MAX_NOTES.to_i64)

        expect_raises(Burl::Notes::TooManyNotesError, /65534/) do
          notes.create(nil, "one too many")
        end

        # The guard runs before the INSERT -- no partial row left behind.
        notes.count.should eq(Burl::Notes::MAX_NOTES.to_i64)
      end
    end
  end
end

describe Burl::Database do
  describe "at the note-count ceiling (#106)" do
    it "still saves, copies and compacts normally right at the ceiling -- no regression" do
      with_test_db do |db|
        seed_notes_directly!(db.db, Burl::Notes::MAX_NOTES)

        db.save # must not raise

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)
          File.exists?(copy_path).should be_true
        end

        db.compact! # must not raise
      end
    end

    it "raises a named error instead of a bare OverflowError once something " \
       "bypasses #create's guard, and leaves the already-saved file untouched" do
      with_test_db do |db|
        seed_notes_directly!(db.db, Burl::Notes::MAX_NOTES)
        db.save
        before = File.read(db.path)

        # Simulate the one thing that can still get a `.burl` over the
        # line: a caller that writes `notes` directly the way
        # `checkout.cr` and `import.cr` do, bypassing `Notes#create`'s
        # guard entirely.
        db.db.exec(
          "INSERT INTO notes (parent_id, sort_key, title, body, stable_id) " \
          "VALUES (NULL, :k, :t, :b, :s)",
          "Vzzzzzzzzz1", "one too many", "body", "over-ceiling-seed")

        expect_raises(Burl::ZipWriter::TooManyEntriesError) { db.save }
        # ZipWriter.build's raise runs before the checkpoint and the
        # truncate (`#rebuild_lean_tail`), so a failed save costs access,
        # never data: the file on disk is byte-for-byte what it was.
        File.read(db.path).should eq(before)

        # compact! -- the ticket's "only recovery path" -- raises the
        # same named error rather than the identical bare OverflowError
        # it used to.
        expect_raises(Burl::ZipWriter::TooManyEntriesError) { db.compact! }
      end
    end
  end
end
