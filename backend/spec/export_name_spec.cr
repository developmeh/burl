require "./spec_helper"

# An attachment, or a code note in the raw export, is never written under the
# name of a database's side file. A program
# that opens a database reads the files named after it, so an export that
# writes a database and such a name side by side would hand it a file of
# somebody else's making.

private NAMES = ["trip.burl", "trip.burl-journal", "trip.BURL-Queue", "a.burl.burl", "a.burl.burl-queue",
                 "trip.burl:queue", "trip.burl.png", "trip.db-WAL", "trip.db-wal.", "trip.db-shm",
                 ".burl", ".BURL", "my.burlap.md", "#{"x" * 190}.burl-journal"]

# Everything under `dir`, folders and dot files too, by its own name.
private def names_under(dir : String) : Array(String)
  Dir.glob(File.join(dir, "**", "*"), match: File::MatchOptions::All).map { |path| File.basename(path) }
end

private def should_hold_no_side_name(names : Array(String)) : Nil
  names.should_not be_empty
  names.select(&.matches?(/\.burl[-.]|-(journal|wal|shm)\z/i)).should be_empty
end

private def with_held(names : Array(String), &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Held", body: "![a picture](trip.burl.png)")
    names.each { |name| notes.attachments.add(note.id, name, name.to_slice.dup) }
    yield db, notes, note
  end
end

describe Burl::ExportName do
  describe ".final" do
    it "changes the dot of .burl when the name goes on after it" do
      Burl::ExportName.final("trip.burl-queue").should eq("trip_burl-queue")
      Burl::ExportName.final("trip.burl.png").should eq("trip_burl.png")
    end

    it "changes every one, not the first alone" do
      Burl::ExportName.final("a.burl.burl-queue").should eq("a_burl_burl-queue")
      Burl::ExportName.final("a.burl.burl").should eq("a_burl.burl")
    end

    it "adds .txt to an SQLite ending" do
      Burl::ExportName.final("trip.db-journal").should eq("trip.db-journal.txt")
      Burl::ExportName.final("trip.db-wal").should eq("trip.db-wal.txt")
      Burl::ExportName.final("trip.burl-shm").should eq("trip_burl-shm.txt")
    end

    it "ignores case in both" do
      Burl::ExportName.final("Trip.BURL-Queue").should eq("Trip_BURL-Queue")
      Burl::ExportName.final("trip.db-WAL").should eq("trip.db-WAL.txt")
    end

    it "leaves every other name as it is" do
      ["trip.burl", "my.burlap.md", "burl-queue", "journal", "a-journal.md", "wal-notes"].each do |name|
        Burl::ExportName.final(name).should eq(name)
      end
    end
  end

  describe ".unique" do
    it "keeps to the rule when the number is what makes the name" do
      Burl::ExportName.unique(".burl", "", Set{".burl"}).should eq("_burl-2")
    end

    it "numbers a name that the rule makes the same as another" do
      Burl::ExportName.unique("trip", ".burl-queue", Set{"trip_burl-queue"}).should eq("trip-2_burl-queue")
    end
  end

  it "holds for every attachment in an HTML export, and the page shows the picture by its new name" do
    with_held(NAMES) do |db, _notes, note|
      with_scratch_path("") do |dir|
        db.export_html(dir)
        should_hold_no_side_name(names_under(dir))
        held = File.join(dir, "notes", "#{note.id}-files")
        Dir.children(held).size.should eq(NAMES.size)
        File.read(File.join(held, "trip_burl.png")).should eq("trip.burl.png")
        page = File.read(File.join(dir, "notes", Burl::HtmlExport.filename_for(note)))
        page.should contain(%(src="#{note.id}-files/trip_burl.png"))
      end
    end
  end

  it "holds for every attachment in a raw export, and the note names the picture's file" do
    with_held(NAMES) do |db, _notes, _note|
      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        should_hold_no_side_name(names_under(dir))
        Dir.children(File.join(dir, "Held")).size.should eq(NAMES.size + 1)
        File.read(File.join(dir, "Held", "trip_burl.png")).should eq("trip.burl.png")
        File.read(File.join(dir, "Held", "Held.md")).should eq("![a picture](<trip_burl.png>)")
      end
    end
  end

  it "holds for a code note in the raw export, alone or in a folder of its own" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      alone = notes.create(nil, "trip", body: "text", format: "code")
      parent = notes.create(nil, "road", body: "text", format: "code")
      db.db.exec("UPDATE notes SET extension = '.burl-journal' WHERE id IN (?, ?)", alone.id, parent.id)
      notes.create(parent.id, "Child", body: "see [[trip]] and [[road]]")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        should_hold_no_side_name(names_under(dir))
        File.read(File.join(dir, "trip_burl-journal.txt")).should eq("text")
        File.read(File.join(dir, "road", "road_burl-journal.txt")).should eq("text")
        File.read(File.join(dir, "road", "Child.md")).should eq("see [trip](<../trip_burl-journal.txt>) and [road](<road_burl-journal.txt>)")
      end
    end
  end

  # A published link names a page, so a page keeps its name. It ends in
  # .html, and no program reads it as a side file.
  it "leaves a page, a folder and a markdown note's file as they are named" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "plan.burl", body: "text")
      notes.create(note.id, "Child", body: "text")
      Burl::HtmlExport.filename_for(note).should eq("#{note.id}-plan.burl.html")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        File.read(File.join(dir, "plan.burl", "plan.burl.md")).should eq("text")
      end
    end
  end
end
