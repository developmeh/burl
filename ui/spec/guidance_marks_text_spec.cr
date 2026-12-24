require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Which of the tree's guidance marks are held to the text the file holds.
#
# A press names a guidance hash, and every reader that shows or hands out
# a text compares the press with the hash of the bodies it reads. Reading
# every body of every guided note is what that costs, and the marks are
# rebuilt after every write, so the tree asks it only for the note the
# person is looking at and the notes above it: those are the marks that
# sit beside a box and a "from above" list on the same screen. Every
# other mark goes by the name stored for the note's guidance
# (`Burl::Guidance#stored_hash_unchecked`), and the note's own box says
# what its text is the moment it is selected.
# Counts each read of a guidance object's bodies, for its lines or for
# the verdict alone, by the name stored for it, so an example can say how
# many times one refresh read a text.
class Burl::Merkle
  class_getter gmt_reads = Hash(String, Int32).new(0)

  def guidance_as_read(guidance : GuidanceObject) : GuidanceRead
    Burl::Merkle.gmt_reads[guidance.hash] += 1
    previous_def(guidance)
  end

  def guidance_intact?(guidance : GuidanceObject) : Bool
    Burl::Merkle.gmt_reads[guidance.hash] += 1
    previous_def(guidance)
  end
end

class Burl::UI::App
  def gmt_frame! : Nil
    refresh_from_database!
  end

  def gmt_select!(id : Int64) : Nil
    @tree.reveal(id)
    @tree.select_item(id)
  end

  def gmt_selected : Int64?
    @tree.selected_row.try(&.item.id)
  end

  def gmt_unaccepted : Set(Int64)
    @unaccepted_notes
  end

  def gmt_box : GuidanceView?
    guidance_view
  end
end

# Top carries guidance and holds Middle, which carries guidance and holds
# Leaf, which carries none. Aside carries guidance and is under nothing.
# This machine has accepted all three texts.
private def with_gmt(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        guidance = Burl::Guidance.new(db.db)
        top = notes.create(nil, "Top", "body", format: "markdown")
        middle = notes.create(top.id, "Middle", "body", format: "markdown")
        leaf = notes.create(middle.id, "Leaf", "body", format: "markdown")
        aside = notes.create(nil, "Aside", "body", format: "markdown")
        [{top, "Top rule."}, {middle, "Middle rule."}, {aside, "Aside rule."}].each do |(note, line)|
          guidance.set(note.id, [line])
          guidance.accept!(note.id)
        end
        db.save
        app = Burl::UI::App.new(notes, db)
        yield app, db, {top: top, middle: middle, leaf: leaf, aside: aside}
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def gmt_show!(app : Burl::UI::App, note : Burl::Note) : Nil
  app.gmt_select!(note.id)
  2.times { app.gmt_frame! }
  app.gmt_selected.should eq(note.id)
end

# The body stored for `note`'s one guidance line becomes `now`, through a
# second connection and with no guidance write: the row is changed where
# it lies, as a file that is only rows allows.
private def gmt_rewrite_stored!(db : Burl::Database, note : Burl::Note, now : String) : Nil
  other = Burl::Database.open(db.path)
  begin
    store = Burl::Merkle.new(other.db)
    key = Burl::Guidance.new(other.db).object_for(note.id).not_nil!.blocks.first
    block = store.block_object(key)
    body = Burl::Merkle.serialize_block(block.stable_id, now, block.rich_spans)
    other.db.exec("UPDATE objects SET body = ?, size = ? WHERE hash = ?", body, body.bytesize, Burl::Merkle.bin(key))
  ensure
    other.close
  end
end

describe "the tree's guidance marks and the text the file holds" do
  it "marks every accepted note as accepted, and lists the notes above the selected one" do
    with_gmt do |app, _db, n|
      gmt_show!(app, n[:leaf])
      app.gmt_unaccepted.should be_empty
      app.guidance_ancestors.map { |(id, _, accepted)| {id, accepted} }.to_set
        .should eq(Set{ {n[:top].id, true}, {n[:middle].id, true} })
    end
  end

  it "holds the selected note's mark to the text its box shows" do
    with_gmt do |app, db, n|
      gmt_show!(app, n[:aside])
      app.gmt_box.not_nil!.own_accepted.should be_true
      gmt_rewrite_stored!(db, n[:aside], "Aside rule, changed.")
      app.gmt_frame!
      app.gmt_box.not_nil!.own_accepted.should be_false
      app.gmt_unaccepted.should eq(Set{n[:aside].id})
    end
  end

  it "holds the mark of each note above the selected one to the text listed from above" do
    with_gmt do |app, db, n|
      gmt_show!(app, n[:leaf])
      gmt_rewrite_stored!(db, n[:top], "Top rule, changed.")
      app.gmt_frame!
      app.guidance_ancestors.map { |(id, _, accepted)| {id, accepted} }.to_set
        .should eq(Set{ {n[:top].id, false}, {n[:middle].id, true} })
      app.gmt_unaccepted.should eq(Set{n[:top].id})
    end
  end

  # The other side of the rule, so that it is a decision and not an
  # accident: a note that is neither selected nor above the selection
  # keeps the mark its stored name earns, and gets the true one, with its
  # box, when the person goes to it.
  it "marks any other note by its stored name, and by its text once it is selected" do
    with_gmt do |app, db, n|
      gmt_show!(app, n[:leaf])
      gmt_rewrite_stored!(db, n[:aside], "Aside rule, changed.")
      app.gmt_frame!
      app.gmt_unaccepted.should be_empty
      gmt_show!(app, n[:aside])
      app.gmt_unaccepted.should eq(Set{n[:aside].id})
      app.gmt_box.not_nil!.own_accepted.should be_false
    end
  end

  # One refresh reads each text on screen once, and the mark, the box and
  # the list from above all take that one read: reading a text is the
  # cost of a refresh, and answers from one read cannot disagree.
  it "reads the selected note's text and each text above it once a refresh, and no other" do
    with_gmt do |app, db, n|
      gmt_show!(app, n[:middle])
      stored = [n[:top], n[:middle], n[:aside]].map do |note|
        Burl::Guidance.new(db.db).stored_hash_unchecked(note.id).not_nil!
      end
      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).create(nil, "Arrived", "body", format: "markdown")
      ensure
        other.close
      end
      Burl::Merkle.gmt_reads.clear
      app.gmt_frame!
      stored.map { |hash| Burl::Merkle.gmt_reads[hash] }.should eq([1, 1, 0])
      app.gmt_unaccepted.should be_empty
      app.gmt_box.not_nil!.own_accepted.should be_true
      app.gmt_box.not_nil!.shown.should eq(["Middle rule."])
      app.guidance_ancestors.map { |(id, _, accepted)| {id, accepted} }.should eq([{n[:top].id, true}])
    end
  end

  # `stored_hash_unchecked` answers for a mark and nothing else. One file
  # of the window names it; a second caller would be a reader that acts
  # on a guidance hash without the text behind it.
  it "names the unchecked read in app.cr alone" do
    src = File.expand_path("../src", __DIR__)
    files = Dir.glob(File.join(src, "**", "*.cr"))
    files.size.should be > 50
    named = files.select { |file| File.read(file).includes?("stored_hash_unchecked") }
    named.map { |file| file.lchop(src + "/") }.should eq(["burl_ui/app.cr"])
    File.read(named.first).scan("stored_hash_unchecked").size.should eq(1)
  end
end
