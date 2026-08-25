require "./spec_helper"
require "../src/burl_ui/browser_mark"

# Which mark a file browser row wears (#249), specced rather than only
# photographed -- and this is the only place it *is* asserted. #78
# records that the browser's rows are invisible to the render manifest:
# nothing publishes which entries were drawn or which is selected, so a
# golden is the whole claim on the pixel side and cannot say which row
# got which shape. The classification is the half that can be wrong
# without the picture looking wrong, and it is checked here.
describe Burl::UI::BrowserMark do
  describe ".for" do
    it "marks the parent row as the way out rather than as a directory" do
      # `FileBrowser` reports ".." as a directory, because it is one --
      # so the order of the branches in `.for` is the whole method, and
      # this is the example that fails if they are ever swapped.
      Burl::UI::BrowserMark.for("..", true).should eq(Burl::UI::BrowserMark::Kind::Parent)
    end

    it "marks a directory" do
      Burl::UI::BrowserMark.for("Documents", true).should eq(Burl::UI::BrowserMark::Kind::Directory)
    end

    it "marks a .burl as a database" do
      Burl::UI::BrowserMark.for("notes.burl", false).should eq(Burl::UI::BrowserMark::Kind::Database)
    end

    it "marks everything else as a plain file" do
      # The `AttachFile` listing, which is unfiltered by design: these
      # are exactly the rows that used to be indistinguishable from a
      # `.burl` and from each other.
      Burl::UI::BrowserMark.for("holiday.jpeg", false).should eq(Burl::UI::BrowserMark::Kind::File)
      Burl::UI::BrowserMark.for("export.sql", false).should eq(Burl::UI::BrowserMark::Kind::File)
      Burl::UI::BrowserMark.for("README", false).should eq(Burl::UI::BrowserMark::Kind::File)
    end

    it "does not call a directory a database because of its name" do
      # A directory called `archive.burl` is legal, `Listing::Databases`
      # lists it as a directory, and Enter on it navigates into it. The
      # mark has to say what Enter will do.
      Burl::UI::BrowserMark.for("archive.burl", true).should eq(Burl::UI::BrowserMark::Kind::Directory)
    end

    it "wants the extension at the end, not anywhere in the name" do
      Burl::UI::BrowserMark.for("notes.burl.bak", false).should eq(Burl::UI::BrowserMark::Kind::File)
      Burl::UI::BrowserMark.for("burl-notes", false).should eq(Burl::UI::BrowserMark::Kind::File)
    end

    it "reads an Entry the same way it reads a name and a flag" do
      entry = RaylibWidgets::FileBrowser::Entry.new(
        name: "notes.burl", path: "/tmp/notes.burl", directory: false)
      Burl::UI::BrowserMark.for(entry).should eq(Burl::UI::BrowserMark::Kind::Database)
    end
  end

  describe ".mark_top" do
    it "centres the mark in the row's selection band" do
      # `App::ROW_HEIGHT` is 22 and `MARK_H` is 13, so the mark sits 4px
      # below the band's top with 5 left under it. Passed explicitly
      # rather than reaching for `App`'s constant, which lives behind a
      # raylib require this suite deliberately does not have.
      Burl::UI::BrowserMark.mark_top(100, 22).should eq(104)
    end

    it "does not hang the mark off the top of a band shorter than itself" do
      # A row height at or under `MARK_H` cannot centre anything, and
      # what matters is that it clamps toward the band rather than
      # drifting above it. Integer division floors toward zero for the
      # non-negative case, so the worst it does is start at the top.
      Burl::UI::BrowserMark.mark_top(100, Burl::UI::BrowserMark::MARK_H).should eq(100)
    end
  end

  describe "the slot" do
    it "costs the label exactly the mark plus the gap" do
      # `#draw_file_browser_list` moves the name right by `SLOT_W` and
      # takes `SLOT_W` off `Footer.truncate`'s budget in the same
      # breath. The two have to be one number, or a label that moved
      # without its budget moving runs past the panel's border and the
      # "no ink outside the declared regions" invariant fails.
      Burl::UI::BrowserMark::SLOT_W.should eq(
        Burl::UI::BrowserMark::MARK_W + Burl::UI::BrowserMark::MARK_GAP)
    end
  end
end
