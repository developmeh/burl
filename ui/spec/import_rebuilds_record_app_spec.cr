require "./spec_helper"
require "../src/burl_ui/*"

# Plan 2542, REBUILDWAY (REVIEW 2619, DESIGN 2689). File > Import from a
# copy, stopped on a copy whose lines do not match its own record, shows
# one more row under the stop and an "Import unsigned" button. The button
# opens the preview with the copy's record rebuilt, and the preview says
# so in two rows above Apply. A fork gets a row that says it has no way
# through, and no button. The Serve panel's Pull shows the stop and where
# to go, and no button.
#
# Helpers prefixed `uirw_`: every UI spec compiles into one binary.
class Burl::UI::App
  # File > Import from a copy, with `path` picked in its browser.
  def uirw_pick!(path : String) : Nil
    run_script("import-copy")
    import_copy_picked(path)
  end

  def uirw_mode : Mode
    @mode
  end

  def uirw_hint : String
    browse_hint
  end

  # The state a finished fetch leaves: the copy is on disk at `path`.
  def uirw_fetched!(path : String) : Nil
    @mode = Mode::Serve
    @pull_stage = "fetching"
    @pull_done = true
    @pull_failed = nil
    @pull_via_link = false
    @pull_destination = path
  end

  def uirw_handoff! : Bool
    pull_handoff?
  end

  def uirw_pull_error : String?
    @pull_error
  end
end

UIRW_STOP    = "could not use copy.burl: This copy does not match its own record of its notes. Nothing was merged."
UIRW_OFFER   = "Its lines can still be imported, as an unsigned copy."
UIRW_FORK    = "A fork's lines cannot be imported this way."
UIRW_PULL    = "To take its lines anyway, get the file from that machine and use File > Import from a copy."
UIRW_PREVIEW = ["This copy's record was rebuilt from its lines.", "It is imported as an unsigned copy."]

private def uirw_raw(path : String, sql : String) : Nil
  DB.open("sqlite3://#{URI.encode_path(path)}?initial_pool_size=1&max_pool_size=1") do |raw|
    raw.exec sql
  end
end

private def uirw_lines(db : Burl::Database, title : String) : Array(String)
  db.db.query_all("SELECT b.text FROM blocks b JOIN notes n ON n.id = b.note_id WHERE n.title = ? ORDER BY b.ordinal",
    title, as: String)
end

# Home with Alpha ("one", "two") and Other, and `dir/copy.burl`: a
# published copy when `fork` is false, a fork of Alpha when it is true.
# The copy's second line is then changed behind burl when `by_hand`, and
# through burl when it is not.
private def uirw_world(fork : Bool = false, by_hand : Bool = true, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        alpha = notes.create(nil, "Alpha", body: "one\ntwo")
        notes.create(nil, "Other", body: "o")
        home.save
        copy_path = File.join(dir, "copy.burl")
        fork ? Burl::Fork.write!(home, alpha.id, copy_path) : home.publish_copy_to(copy_path)
        if by_hand
          uirw_raw(copy_path, "UPDATE blocks SET text = 'two, by hand' WHERE text = 'two'")
        else
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Blocks.new(copy.db).set_text(Burl::Blocks.new(copy.db).of(alpha.id)[1].stable_id, "two, on the train")
          ensure
            copy.save
            copy.close
          end
        end
        app = Burl::UI::App.new(notes, home)
        app.action_failure_io = IO::Memory.new
        yield app, home, copy_path
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "File > Import from a copy on a copy that does not match its own record (plan 2542, REBUILDWAY)" do
  it "shows the stop, the row that says its lines can still be imported, and the button" do
    uirw_world do |app, home, copy_path|
      root = home.merkle.root_hash
      app.uirw_pick!(copy_path)
      app.uirw_mode.should eq(Burl::UI::App::Mode::FileBrowser)
      app.uirw_hint.should eq(UIRW_STOP)
      app.browse_stop_row.should eq(UIRW_OFFER)
      app.import_unsigned_offered?.should be_true
      home.merkle.root_hash.should eq(root)
    end
  end

  it "opens the preview on the button, says the record was rebuilt in two rows, and Apply takes the line" do
    uirw_world do |app, home, copy_path|
      app.uirw_pick!(copy_path)
      app.run_script("import-unsigned")
      app.uirw_mode.should eq(Burl::UI::App::Mode::MergePreview)
      app.merge_preview_rebuilt_rows.should eq(UIRW_PREVIEW)
      uirw_lines(home, "Alpha").should eq(["one", "two"])
      app.apply_merge_preview!
      uirw_lines(home, "Alpha").should eq(["one", "two, by hand"])
      app.import_unsigned_offered?.should be_false
    end
  end

  it "leaves home as it was on Cancel, and offers nothing when the browser is opened again" do
    uirw_world do |app, home, copy_path|
      root = home.merkle.root_hash
      app.uirw_pick!(copy_path)
      app.run_script("import-unsigned")
      app.run_script("escape")
      app.uirw_mode.should_not eq(Burl::UI::App::Mode::MergePreview)
      home.merkle.root_hash.should eq(root)
      app.run_script("import-copy")
      app.browse_stop_row.should be_nil
      app.import_unsigned_offered?.should be_false
      # With nothing offered the button's action does nothing.
      app.run_script("import-unsigned")
      app.uirw_mode.should eq(Burl::UI::App::Mode::FileBrowser)
      home.merkle.root_hash.should eq(root)
    end
  end

  it "shows a fork the stop and the row that says a fork has no way through, with no button" do
    uirw_world(fork: true) do |app, home, copy_path|
      root = home.merkle.root_hash
      app.uirw_pick!(copy_path)
      app.uirw_hint.should eq(UIRW_STOP)
      app.browse_stop_row.should eq(UIRW_FORK)
      app.import_unsigned_offered?.should be_false
      app.run_script("import-unsigned")
      app.uirw_mode.should eq(Burl::UI::App::Mode::FileBrowser)
      home.merkle.root_hash.should eq(root)
    end
  end

  it "previews a copy that matches its record as today, with no row about a rebuilt record" do
    uirw_world(by_hand: false) do |app, _home, copy_path|
      app.uirw_pick!(copy_path)
      app.uirw_mode.should eq(Burl::UI::App::Mode::MergePreview)
      app.merge_preview_rebuilt_rows.should be_empty
      app.browse_stop_row.should be_nil
    end
  end

  it "previews a copy that matches its record with the say as today: no row says its record was rebuilt" do
    uirw_world(by_hand: false) do |app, _home, copy_path|
      app.preview_copy!(copy_path, nil, true)
      app.uirw_mode.should eq(Burl::UI::App::Mode::MergePreview)
      app.merge_preview_rebuilt_rows.should be_empty
    end
  end
end

describe "the Serve panel's Pull on a fetched copy that does not match its own record (plan 2542, REBUILDWAY)" do
  it "shows the stop and where to go, offers no button, and takes nothing" do
    uirw_world do |app, home, copy_path|
      root = home.merkle.root_hash
      app.uirw_fetched!(copy_path)
      app.uirw_handoff!.should be_false
      app.uirw_mode.should eq(Burl::UI::App::Mode::Serve)
      app.uirw_pull_error.should eq(UIRW_STOP)
      app.pull_stop_row.should eq(UIRW_PULL)
      app.import_unsigned_offered?.should be_false
      app.run_script("import-unsigned")
      app.uirw_mode.should eq(Burl::UI::App::Mode::Serve)
      home.merkle.root_hash.should eq(root)
    end
  end

  it "shows no such row for a fetched copy stopped for another reason" do
    uirw_world(by_hand: false) do |app, _home, copy_path|
      File.write(copy_path, "not a notebook")
      app.uirw_fetched!(copy_path)
      app.uirw_handoff!.should be_false
      app.uirw_pull_error.should_not be_nil
      app.pull_stop_row.should be_nil
    end
  end
end
