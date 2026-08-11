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
end
