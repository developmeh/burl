require "./spec_helper"
require "./support/app_helpers"

# The window with no file lists the recent notebooks under its hints
# (REVIEW 2026-12-28, note 3130).

private def er_window(recent : Array(String), &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    paths = recent.map do |name|
      path = File.join(dir, name)
      Burl::Database.create(path).close
      path
    end
    settings = Burl::UI::Settings.load
    paths.reverse_each { |path| settings.record_recent!(path) }
    settings.save.should be_true
    db = Burl::Database.in_memory(File.join(dir, "untitled.burl"))
    app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
    begin
      yield app, dir, paths
    ensure
      app.db.close
    end
  end
ensure
  previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
end

describe "the recent notebooks on the empty page" do
  it "lists them newest first, named as Open recent names them, with their paths" do
    er_window(["work.burl", "recipes.burl"]) do |app, _, paths|
      app.empty_recent_entries.should eq(Burl::UI::Settings.recent_labels(paths).zip(paths))
    end
  end

  it "leaves out a file that is gone" do
    er_window(["work.burl", "gone.burl"]) do |app, _, paths|
      File.delete(paths[1])
      app.empty_recent_entries.map(&.[1]).should eq([paths[0]])
    end
  end

  it "lists none once the window holds a note" do
    er_window(["work.burl"]) do |app, _, _|
      app.spec_step("create-sibling")
      app.empty_recent_entries.should be_empty
    end
  end

  it "lists none in a notebook that has a file and no notes" do
    er_window(["work.burl"]) do |app, _, paths|
      app.open_empty_recent!(0)
      app.db.path.should eq(paths[0])
      app.empty_recent_entries.should be_empty
    end
  end

  it "opens the one pressed" do
    er_window(["work.burl", "recipes.burl"]) do |app, _, paths|
      app.open_empty_recent!(1)
      app.db.path.should eq(paths[1])
    end
  end

  it "writes the home directory in a path as ~" do
    Burl::UI::App.empty_recent_shown("#{Path.home}/notes/a.burl").should eq("~/notes/a.burl")
    Burl::UI::App.empty_recent_shown("/srv/notes/a.burl").should eq("/srv/notes/a.burl")
  end

  it "shows the newest rows that fit a short window" do
    Burl::UI::App.empty_recent_fit(800, 8).should eq(8)
    Burl::UI::App.empty_recent_fit(280, 8).should be < 8
    Burl::UI::App.empty_recent_fit(280, 8).should be > 0
    Burl::UI::App.empty_recent_fit(80, 8).should eq(0)
  end
end

# The rows as `draw_empty_recent` leaves them, one under the other.
class Burl::UI::App
  def er_rows!(x : Int32, y : Int32) : Nil
    @empty_recent_rows.clear
    empty_recent_entries.each_with_index do |(_, path), i|
      @empty_recent_rows << EmptyRecentRow.new(x, y + i * EMPTY_RECENT_ROW, 180, i, path)
    end
  end

  def er_tick : Int32?
    tick_empty_recent
    @empty_recent_over
  end
end

describe "the path tip over the recent notebooks" do
  it "leaves the row it covers to be pointed at and pressed" do
    er_window((1..8).map { |n| "n#{n}.burl" }) do |app, _, paths|
      app.er_rows!(550, 300)
      app.spec_step("pointer:640:#{300 + 3 * 22 + 11}")
      app.er_tick.should eq(3)
      # The tip of row 3 is drawn where row 4 is.
      app.spec_step("pointer:640:#{300 + 4 * 22 + 11}")
      app.er_tick.should eq(4)
      app.spec_step("click:640:#{300 + 4 * 22 + 11}")
      app.db.path.should eq(paths[4])
    end
  end
end
