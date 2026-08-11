require "./spec_helper"

# `Database.in_memory` and the `#save` guard that comes with it — the
# never-written database the UI's empty-state first launch opens against
# (docs/design/mockups.html rev 2 frame 6).
#
# These are here rather than only exercised through the UI because the
# two properties that make that screen possible are properties of
# `Burl::Database`, not of the drawing: the database is *real* (schema
# applied, notes can be created and read back through the ordinary
# `Notes` API) and it is *not on disk* (nothing at `path`, and `#save`
# says so rather than failing on an errno halfway through).
describe Burl::Database do
  describe ".in_memory" do
    it "applies the schema and takes real notes, with nothing on disk" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        db.path.should eq(path)
        File.exists?(path).should be_false

        notes = Burl::Notes.new(db.db)
        notes.count.should eq(0)
        root = notes.create(nil, "First note")
        root.sort_key.should eq(1.0)
        notes.count.should eq(1)
        notes.all.map(&.title).should eq(["First note"])
      ensure
        db.close
      end
      # Still nothing written, after a create and a read-back: the whole
      # claim of the footer's `no file - in-memory`.
      File.exists?(path).should be_false
    end

    it "survives the repeated pooled checkouts a running app makes" do
      # `:memory:` is per-connection in SQLite, so a pool that opened a
      # second connection would hand back an empty, schema-less database.
      # `#update` runs a `COUNT(*)` every frame against a long-lived
      # database, so "one operation works" is not the interesting claim.
      db = Burl::Database.in_memory(File.tempname("burl-spec", ".burl"))
      begin
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Kept")
        100.times { notes.count.should eq(1) }
        notes.all.map(&.title).should eq(["Kept"])
      ensure
        db.close
      end
    end

    it "cascades deletes, i.e. foreign_keys really is on" do
      db = Burl::Database.in_memory(File.tempname("burl-spec", ".burl"))
      begin
        notes = Burl::Notes.new(db.db)
        parent = notes.create(nil, "Parent")
        notes.create(parent.id, "Child")
        notes.count.should eq(2)
        notes.delete(parent.id)
        notes.count.should eq(0)
      ensure
        db.close
      end
    end
  end

  describe "#save" do
    it "refuses a database that has never been written" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.in_memory(path)
      begin
        expect_raises(Burl::Database::NotFoundError, path) { db.save }
      ensure
        db.close
      end
    end

    it "refuses a `.burl` deleted out from under it" do
      path = File.tempname("burl-spec", ".burl")
      db = Burl::Database.create(path)
      begin
        File.delete(path)
        expect_raises(Burl::Database::NotFoundError, path) { db.save }
      ensure
        db.close
        File.delete(path) if File.exists?(path)
      end
    end
  end

  # The `.burl` file's own lifecycle: the copy the "Save a copy..." menu
  # entry writes, and the markdown directory "Export Markdown..." writes.
  # `#save` itself is covered indirectly by every other spec here (every
  # `with_test_db` goes through `Database.create`, which saves), and
  # directly by `backend/db/polyglot_proof.py` for the part that matters
  # most -- that the result is still a readable ZIP.
  describe "#save_copy_to" do
    it "writes a copy that opens as a database of its own" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        root = notes.create(nil, "Root", body: "copied body")
        notes.create(root.id, "Child")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)

          copy = Burl::Database.open(copy_path)
          begin
            copied = Burl::Notes.new(copy.db)
            copied.all.map(&.title).sort.should eq(["Child", "Root"])
            copied.find(root.id).not_nil!.body.should eq("copied body")
          ensure
            copy.close
          end
        end
      end
    end

    it "copies committed rows without a checkpoint of its own" do
      with_test_db do |db|
        # No `#save` between the write and the copy, so everything here is
        # sitting in the WAL rather than in the main database file. This
        # is the assertion that makes `VACUUM INTO` the right primitive:
        # it reads the database's *logical* state, not the bytes of the
        # file on disk.
        Burl::Notes.new(db.db).create(nil, "Only in the WAL")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).all.map(&.title).should eq(["Only in the WAL"])
          ensure
            copy.close
          end
        end
      end
    end

    it "leaves the original open, connected and still writable" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Before the copy")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)

          # The whole point of "save a copy" rather than "save as": the
          # session continues against the same file.
          after = notes.create(nil, "After the copy")
          notes.all.map(&.title).sort.should eq(["After the copy", "Before the copy"])
          db.save
          Burl::Database.open(db.path).tap { |d| Burl::Notes.new(d.db).find(after.id).should_not be_nil }.close

          # ...and the copy is a snapshot, not a live mirror of it.
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Notes.new(copy.db).all.map(&.title).should eq(["Before the copy"])
          ensure
            copy.close
          end
        end
      end
    end

    it "appends a lean tail, so the copy is a polyglot too" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Tailed")

        with_scratch_path do |copy_path|
          db.save_copy_to(copy_path)
          bytes = File.read(copy_path).to_slice
          # The End Of Central Directory signature, which is what a ZIP
          # reader scans backward for -- present means the tail is really
          # there, past the SQLite image (ADR-0011).
          String.new(bytes).should contain("PK")
          String.new(bytes).should contain("README.txt")
          String.new(bytes).should contain("# Tailed")
        end
      end
    end

    it "refuses to overwrite an existing file" do
      with_test_db do |db|
        with_scratch_path do |copy_path|
          File.write(copy_path, "not a database")
          expect_raises(Burl::Database::AlreadyExistsError) { db.save_copy_to(copy_path) }
          File.read(copy_path).should eq("not a database")
        end
      end
    end
  end

  describe "#export_markdown" do
    it "writes one markdown file per note, mirroring the tail's own layout" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        first = notes.create(nil, "First note", body: "the body")
        second = notes.create(first.id, "Second note", body: "another body")

        with_scratch_path("") do |dir|
          db.export_markdown(dir)

          File.read(File.join(dir, "notes", "#{first.id}-First note.md")).should eq("# First note\n\nthe body\n")
          File.read(File.join(dir, "notes", "#{second.id}-Second note.md")).should eq("# Second note\n\nanother body\n")
          Dir.children(File.join(dir, "notes")).size.should eq(2)
        end
      end
    end

    it "exports what is in the database now, not what the last save wrote" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Edited", body: "old text")
        db.save
        notes.set_body(note.id, "new text")

        with_scratch_path("") do |dir|
          db.export_markdown(dir)
          File.read(File.join(dir, "notes", "#{note.id}-Edited.md")).should contain("new text")
        end
      end
    end

    it "keeps a title with slashes inside the export directory" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "../escaped/title")

        with_scratch_path("") do |dir|
          db.export_markdown(dir)
          Dir.children(File.join(dir, "notes")).should eq(["#{note.id}-..-escaped-title.md"])
        end
      end
    end

    it "refuses to write into an existing directory" do
      with_test_db do |db|
        with_scratch_path("") do |dir|
          Dir.mkdir_p(dir)
          expect_raises(Burl::Database::AlreadyExistsError) { db.export_markdown(dir) }
        end
      end
    end
  end
end
