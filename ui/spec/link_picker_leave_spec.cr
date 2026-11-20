require "./spec_helper"
require "./support/app_helpers"

# Plan 285 backlog (burl-support2, read off source during plan 430's BUG
# UPCRASH review, 2026-11-18): the `[[` dropdown is closed only by its own
# hook, which runs in editing frames, and its host surface draws it in
# every mode. Leave the editor with the list up by a click on a tree row
# (Escape closes it first, through `#update_link_picker`) and the list was
# drawn over the reading view at the old caret until the next edit. It is
# now closed where the editor is left, and at the start of every frame
# that is not an editing one, as UPCRASH closes the recipe completer.
class Burl::UI::App
  def lp_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def lp_step(step : String) : Nil
    run_script(step)
  end

  def lp_mode : Mode
    @mode
  end

  # What `#draw_link_picker` draws from: a list with rows is drawn.
  def lp_drawn_rows : Int32
    @link_picker_results.rows.size
  end

  # The editor's own route for a press outside it (app_body.cr's
  # `update_edit_body`): leave, then hand the click on.
  def lp_click_tree_row_from_editor!(index : Int32) : Nil
    x = @panes.tree.x + @panes.tree.w // 2
    y = PANEL_Y + views_band_h + index * ROW_HEIGHT + ROW_HEIGHT // 2
    leave_body_editor_then { handle_click(x, y) }
  end

  # The close a frame makes at its start, which a spec has no frame to run.
  def lp_frame_close! : Nil
    close_stale_link_picker!
  end

  def lp_set_mode!(mode : Mode) : Nil
    @mode = mode
  end
end

private def lp_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Host", body: "text")
        notes.create(nil, "Fieldwork", body: "a target")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.lp_window!
        # A step syncs the picker before it runs, as a frame syncs the input
        # before it, so `wait:0` is the frame after the typing.
        ["edit-body", "type:see [[Fie", "wait:0"].each { |step| app.lp_step(step) }
        # The fixture fired: the list is up with a row to draw.
        app.link_picker_open?.should be_true
        app.lp_drawn_rows.should be > 0
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the [[ dropdown once the editor is left (plan 285 backlog)" do
  it "is not drawn after a click on a tree row leaves the editor" do
    lp_app do |app|
      app.lp_click_tree_row_from_editor!(1)
      app.lp_mode.should_not eq(Burl::UI::App::Mode::EditBody)
      app.link_picker_open?.should be_false
      app.lp_drawn_rows.should eq(0)
    end
  end

  # Any other route out of the editor: the frame's own close.
  it "is closed by the next frame when the mode left editing some other way" do
    lp_app do |app|
      app.lp_set_mode!(Burl::UI::App::Mode::Tree)
      app.lp_frame_close!
      app.lp_drawn_rows.should eq(0)
    end
  end

  # The frame's close must not over-close: mid-typing, the list stays.
  it "stays open through the frame's close while the editor is open" do
    lp_app do |app|
      app.lp_frame_close!
      app.link_picker_open?.should be_true
    end
  end
end
