require "./spec_helper"

# BUG EXPORTRAW (plan 285): File > Export writes each note as its own file,
# in its own format and extension, with its attachments beside it and the
# tree as folders (Paul, REVIEW 1519, items 1b and 1c).

private def rx_bytes(text : String) : Bytes
  text.to_slice.dup
end

private def rx_files(dir : String) : Array(String)
  Dir.glob(File.join(dir, "**", "*")).select { |p| File.file?(p) }.map(&.lchop(dir + "/")).sort
end

describe "Burl::Database#export_markdown, raw (BUG EXPORTRAW)" do
  it "writes each format with its own extension and its text exactly" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Plan", body: "# Heading\n\nprose")
      notes.create(nil, "Tasks", body: "(A) 2026-11-18 Ship it +burl\nx done", format: "todotxt")
      notes.create(nil, "Plain", body: "just text", format: "plain")
      code = notes.create(nil, "bench.cr", body: "puts 1\n", format: "code")
      db.db.exec("UPDATE notes SET extension = '.cr' WHERE id = ?", code.id)

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        rx_files(dir).should eq(["Plain.txt", "Plan.md", "Tasks.txt", "bench.cr.cr"])
        File.read(File.join(dir, "Plan.md")).should eq("# Heading\n\nprose")
        File.read(File.join(dir, "Tasks.txt")).should eq("(A) 2026-11-18 Ship it +burl\nx done")
        File.read(File.join(dir, "bench.cr.cr")).should eq("puts 1\n")
      end
    end
  end

  it "puts a note with children, or with attachments, in a folder holding its own file" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work", body: "root")
      plans = notes.create(work.id, "Plans", body: "plans")
      notes.create(plans.id, "Leaf", body: "leaf")
      pics = notes.create(nil, "Pictures", body: "![a](img/Shot.PNG)")
      notes.attachments.add(pics.id, "shot.png", rx_bytes("PNG"))

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        rx_files(dir).should eq(["Pictures/Pictures.md", "Pictures/shot.png",
                                 "Work/Plans/Leaf.md", "Work/Plans/Plans.md", "Work/Work.md"])
        File.read(File.join(dir, "Pictures", "Pictures.md")).should eq("![a](<shot.png>)")
        File.read(File.join(dir, "Pictures", "shot.png")).should eq("PNG")
      end
    end
  end

  it "numbers a clash in one folder, ignoring case, later in tree order" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Notes", body: "one")
      notes.create(nil, "notes", body: "two")
      notes.create(nil, "Notes", body: "three")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        rx_files(dir).should eq(["Notes-3.md", "Notes.md", "notes-2.md"])
        File.read(File.join(dir, "Notes.md")).should eq("one")
        File.read(File.join(dir, "notes-2.md")).should eq("two")
      end
    end
  end

  it "writes a [[link]] as a relative markdown link, and a dangling one as its label" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work", body: "see [[Leaf|the leaf]]")
      leaf = notes.create(work.id, "Leaf", body: "back to [[Work]] and [[Nowhere]]")
      notes.create(nil, "Other", body: "to [[Leaf::#{leaf.stable_id}]] and `[[Leaf]]` in code")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        File.read(File.join(dir, "Work", "Work.md")).should eq("see [the leaf](<Leaf.md>)")
        File.read(File.join(dir, "Work", "Leaf.md")).should eq("back to [Work](<Work.md>) and Nowhere")
        File.read(File.join(dir, "Other.md")).should eq("to [Leaf](<Work/Leaf.md>) and `[[Leaf]]` in code")
      end
    end
  end

  it "percent-encodes # and % in a link's path, so a title like (#354) still links" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "note ids (#354) at 50%", body: "x")
      notes.create(nil, "Host", body: "see [[note ids (#354) at 50%]]")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        File.read(File.join(dir, "Host.md")).should eq("see [note ids (#354) at 50%](<note ids (%23354) at 50%25.md>)")
        File.exists?(File.join(dir, "note ids (#354) at 50%.md")).should be_true
      end
    end
  end

  it "leaves a standalone embed as written until 1521 is ruled, and links in a todo.txt note too" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      source = notes.create(nil, "Source", body: "the line")
      line = notes.blocks.of(source.id).first.stable_id
      notes.create(nil, "Host", body: "![[Source::#{line}|card]]")
      notes.create(nil, "Todo", body: "see [[Source]]", format: "todotxt")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        File.read(File.join(dir, "Host.md")).should eq("![[Source::#{line}|card]]")
        File.read(File.join(dir, "Todo.txt")).should eq("see [[Source]]")
      end
    end
  end

  it "never writes outside the export, whatever a code note's extension says (burl-support's E1)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      code = notes.create(nil, "x", body: "payload", format: "code")
      db.db.exec("UPDATE notes SET extension = '/../../escaped' WHERE id = ?", code.id)

      with_scratch_path("") do |scratch|
        target = File.join(scratch, "a", "b", "out")
        Dir.mkdir_p(File.dirname(target))
        db.export_markdown(target)
        File.read(File.join(target, "x.txt")).should eq("payload")
        rx_files(scratch).should eq(["a/b/out/x.txt"])
      end
    end
  end

  it "keeps two titles apart that differ only in Unicode normalisation (burl-support's E2)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Café", body: "composed")
      notes.create(nil, "Café", body: "decomposed")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        files = rx_files(dir)
        files.size.should eq(2)
        files.map(&.unicode_normalize(:nfc).downcase).uniq.size.should eq(2)
      end
    end
  end

  it "names a note titled ., .. or /// untitled, inside the export" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "..", body: "a")
      notes.create(nil, ".", body: "b")
      notes.create(nil, "///", body: "c")

      with_scratch_path("") do |dir|
        db.export_markdown(dir)
        rx_files(dir).should eq(["untitled-2.md", "untitled-3.md", "untitled.md"])
      end
    end
  end
end
