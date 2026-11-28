require "./spec_helper"
require "../src/raylib-widgets/file_browser"

# `FileBrowser` is the "Open database" picker's whole brain, and it is
# raylib-free on purpose (see its own comment), so all of it is checkable
# here with a real temp directory and no window at all -- the panel in
# `app_file_menu.cr` only draws this and routes clicks into the methods
# below.
#
# Fixtures are real files in a real directory (`with_test_dir`,
# spec_helper.cr), not a stubbed filesystem: what these specs are actually
# asserting is how this behaves against `Dir`/`File`, so faking those out
# would leave the interesting half unexercised.
describe RaylibWidgets::FileBrowser do
  it "lists .burl files and subdirectories, and nothing else" do
    with_test_dir do |dir|
      File.write(File.join(dir, "notes.burl"), "")
      File.write(File.join(dir, "archive.burl"), "")
      File.write(File.join(dir, "readme.txt"), "")
      File.write(File.join(dir, "notes.burl-wal"), "") # SQLite's own sidecar
      File.write(File.join(dir, "noextension"), "")
      File.write(File.join(dir, ".hidden.burl"), "")
      Dir.mkdir(File.join(dir, "projects"))

      browser = RaylibWidgets::FileBrowser.new(dir)
      browser.entries.map(&.name).should eq ["..", "projects", "archive.burl", "notes.burl"]
      browser.entries.map(&.directory).should eq [true, true, false, false]
      browser.entries.last.path.should eq File.join(dir, "notes.burl")
    end
  end

  it "puts .. first, then directories, then files, each sorted by name" do
    with_test_dir do |dir|
      Dir.mkdir(File.join(dir, "zeta"))
      Dir.mkdir(File.join(dir, "alpha"))
      File.write(File.join(dir, "z.burl"), "")
      File.write(File.join(dir, "a.burl"), "")

      RaylibWidgets::FileBrowser.new(dir).entries.map(&.name)
        .should eq ["..", "alpha", "zeta", "a.burl", "z.burl"]
    end
  end

  it "navigates into a subdirectory and back up, reselecting where it came from" do
    with_test_dir do |dir|
      Dir.mkdir(File.join(dir, "aaa"))
      Dir.mkdir(File.join(dir, "inner"))
      File.write(File.join(dir, "inner", "nested.burl"), "")

      browser = RaylibWidgets::FileBrowser.new(dir)
      browser.entries.map(&.name).should eq ["..", "aaa", "inner"]

      browser.select_index(2)
      browser.activate.should be_nil # a directory navigates, it does not confirm
      browser.directory.should eq File.join(dir, "inner")
      browser.entries.map(&.name).should eq ["..", "nested.burl"]

      browser.go_up
      browser.directory.should eq File.expand_path(dir)
      # Back where it started, with the directory just left still under
      # the cursor rather than the selection reset to "..".
      browser.selected_entry.not_nil!.name.should eq "inner"
    end
  end

  it "goes up through the .. entry, reselecting like #go_up does" do
    with_test_dir do |dir|
      Dir.mkdir(File.join(dir, "aaa"))
      Dir.mkdir(File.join(dir, "inner"))
      browser = RaylibWidgets::FileBrowser.new(File.join(dir, "inner"))
      browser.selected_entry.not_nil!.name.should eq ".."
      browser.activate.should be_nil
      browser.directory.should eq File.expand_path(dir)
      # Activating ".." is `#go_up`, not a plain navigate: the cursor
      # lands back on the directory just left, not at the top of the
      # listing. This is a regression test with a story -- it was a plain
      # navigate until the picker was actually used, and stepping out of
      # a directory dumped the selection back to "..".
      browser.selected_entry.not_nil!.name.should eq "inner"
    end
  end

  it "returns the full path of a selected .burl file on activate" do
    with_test_dir do |dir|
      File.write(File.join(dir, "notes.burl"), "")
      browser = RaylibWidgets::FileBrowser.new(dir)
      browser.select_index(1)
      browser.activate.should eq File.join(dir, "notes.burl")
      # Confirming does not navigate anywhere -- the caller opens the
      # database and closes the picker.
      browser.directory.should eq File.expand_path(dir)
    end
  end

  it "clamps the selection instead of wrapping or going out of range" do
    with_test_dir do |dir|
      File.write(File.join(dir, "one.burl"), "")
      browser = RaylibWidgets::FileBrowser.new(dir)
      browser.entries.size.should eq 2

      browser.move_selection(-1)
      browser.selected.should eq 0
      browser.move_selection(1)
      browser.move_selection(1)
      browser.selected.should eq 1
      browser.select_index(99)
      browser.selected.should eq 1
      browser.select_index(-99)
      browser.selected.should eq 0
    end
  end

  it "has no .. entry at the filesystem root" do
    browser = RaylibWidgets::FileBrowser.new("/")
    browser.parent_directory.should be_nil
    browser.entries.map(&.name).should_not contain ".."
    browser.go_up # a no-op rather than an error
    browser.directory.should eq "/"
  end

  it "survives a directory that cannot be listed" do
    missing = File.join(File.tempname("burl-ui-spec-gone"), "child")
    browser = RaylibWidgets::FileBrowser.new(missing)
    # Nothing to list, but the way back out is still there, so the user
    # is not stranded in a dead-end picker.
    browser.entries.map(&.name).should eq [".."]
    browser.activate.should be_nil
  end

  it "lists directories only when it is picking a destination" do
    with_test_dir do |dir|
      Dir.mkdir(File.join(dir, "projects"))
      File.write(File.join(dir, "notes.burl"), "")

      browser = RaylibWidgets::FileBrowser.new(dir,
        listing: RaylibWidgets::FileBrowser::Listing::Directories)
      browser.listing.directories?.should be_true
      # No `.burl` row: "New database..."/"Save a copy..."/the exports
      # choose a directory and let burl name the file, so a file row here
      # would be one nothing could do anything with.
      browser.entries.map(&.name).should eq ["..", "projects"]

      # ...and navigation still works exactly as it does for "Open".
      browser.select_index(1)
      browser.activate.should be_nil
      browser.directory.should eq File.join(dir, "projects")
    end
  end

  # D5's third listing mode. The point of the whole enum: "attach a file
  # to this note" needs every file, not the `.burl` ones and not none of
  # them, which is the answer a `Bool` could not hold.
  it "lists every file, not just databases, when it is picking an attachment" do
    with_test_dir do |dir|
      Dir.mkdir(File.join(dir, "projects"))
      File.write(File.join(dir, "notes.burl"), "")
      File.write(File.join(dir, "photo.png"), "")
      File.write(File.join(dir, "talk.pdf"), "")
      # Still hidden, and deliberately: the dotfile rule is about the
      # platform convention, not about which extensions are interesting,
      # so it applies to all three listings alike.
      File.write(File.join(dir, ".hidden.txt"), "")

      browser = RaylibWidgets::FileBrowser.new(dir,
        listing: RaylibWidgets::FileBrowser::Listing::AnyFile)
      # Directories first, then files, each sorted -- the same total
      # order the default listing keeps, so a golden of this panel is
      # reproducible.
      browser.entries.map(&.name).should eq ["..", "projects", "notes.burl", "photo.png", "talk.pdf"]

      # And activating one hands back its path rather than acting on it,
      # exactly as it does for a `.burl` -- one `#activate` serves both
      # file-picking modes.
      browser.select_index(3)
      browser.activate.should eq File.join(dir, "photo.png")
    end
  end

  # burl plan 1857 S1d, frame pic-2-choose: the "+ picture" browser lists
  # folders and pictures only.
  it "lists folders and pictures only, by extension in any case, when it is picking a sticker's picture" do
    with_test_dir do |dir|
      Dir.mkdir(File.join(dir, "memes"))
      %w(side-eye.gif Team.JPG whiteboard.png old.jpeg scan.bmp notes.burl talk.pdf gif).each do |name|
        File.write(File.join(dir, name), "")
      end

      browser = RaylibWidgets::FileBrowser.new(dir,
        listing: RaylibWidgets::FileBrowser::Listing::Pictures)
      browser.entries.map(&.name).should eq ["..", "memes", "Team.JPG", "old.jpeg", "scan.bmp", "side-eye.gif", "whiteboard.png"]
    end
  end

  it "lists only .burl files by default, which is what opening a database means" do
    with_test_dir do |dir|
      File.write(File.join(dir, "notes.burl"), "")
      File.write(File.join(dir, "photo.png"), "")

      browser = RaylibWidgets::FileBrowser.new(dir)
      browser.listing.should eq RaylibWidgets::FileBrowser::Listing::Databases
      browser.entries.map(&.name).should eq ["..", "notes.burl"]
    end
  end

  it "picks up files created after it was constructed, on refresh" do
    with_test_dir do |dir|
      browser = RaylibWidgets::FileBrowser.new(dir)
      browser.entries.map(&.name).should eq [".."]
      File.write(File.join(dir, "new.burl"), "")
      browser.refresh
      browser.entries.map(&.name).should eq ["..", "new.burl"]
    end
  end
end
