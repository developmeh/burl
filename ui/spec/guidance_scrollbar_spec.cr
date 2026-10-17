require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# BUG GUIDEBAR (plan 285, note 749): the guidance box scrolls by the note
# pane's bar, in the gutter beside the box, and the note's bar starts
# below the box (Paul's (b) on REVIEW note 754). A spec has no window, so
# every word measures 0 px and a guidance line is one row; the frames
# themselves are the goldens' to show.
class Burl::UI::App
  def gb_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def gb_step(step : String) : Nil
    run_script(step)
  end

  def gb_mode : Mode
    @mode
  end

  def gb_guidance_offset : Int32
    @guidance_scroll.offset
  end

  # A 1280x800 window, the size REVIEW note 754's frames were drawn at.
  def gb_window! : Nil
    @window_w = 1280
    @window_h = 800
    # Not `#recompute_layout!`, which reads the size back from Raylib:
    # 0 x 0 with no window.
    apply_pane_row!(@splitter.position)
  end

  # What a frame's draw does before either bar is read: counts the box's
  # rows, lays the note's scroll out, and records the guidance track.
  def gb_lay_out! : Nil
    @mode == Mode::EditGuidance ? guidance_scrolled_rows : guidance_scrolled_reading_rows
    @body_scroll.update(200, body_visible_rows)
    @guidance_bar.drawn(guidance_scrollbar_bounds)
  end

  def gb_guidance_scroll : RaylibWidgets::Scrollbar
    @guidance_scroll
  end

  def gb_body_scroll : RaylibWidgets::Scrollbar
    @body_scroll
  end

  def gb_body_bar : Burl::UI::PaneScrollbar
    @body_bar
  end

  def gb_guidance_bar : Burl::UI::PaneScrollbar
    @guidance_bar
  end

  def gb_edit_body! : Nil
    @mode = Mode::EditBody
  end

  # One held frame of the editor's pointer path, with the button's state
  # passed in: Raylib reports nothing with no window.
  def gb_editor_hold(x : Int32, y : Int32) : Nil
    update_editor_pointer(x, y, @mode == Mode::EditBody, false, clicking: false, held: true)
  end

  def gb_selections : Array({RaylibWidgets::TextEditor::Pos, RaylibWidgets::TextEditor::Pos})
    (@mode == Mode::EditGuidance ? @guidance_editor : @body_editor).selection_ranges
  end

  def gb_press_guidance_bar(x : Int32, y : Int32, down_to : Int32? = nil) : Nil
    @guidance_bar.update(@guidance_scroll, x, y, pressed: true, down: true)
    if to = down_to
      @guidance_bar.update(@guidance_scroll, x, to, pressed: false, down: true)
    end
    @guidance_bar.update(@guidance_scroll, x, down_to || y, pressed: false, down: false)
  end
end

private def with_guided_note(guidance_lines : Int32, show = true, edit = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = (1..200).map { |i| "line #{i}" }.join("\n")
        note = notes.create(nil, "Guided", body, format: "markdown")
        Burl::Guidance.new(db.db).set(note.id, (1..guidance_lines).map { |i| "rule #{i}" })
        db.save
        app = Burl::UI::App.new(notes, db)
        app.gb_select!(note.id)
        app.gb_step("toggle-guidance-box") if show
        app.gb_step("edit-guidance") if edit
        app.gb_window!
        app.gb_lay_out!
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the guidance box's scrollbar" do
  [false, true].each do |edit|
    context(edit ? "while editing" : "while reading") do
      it "sits in the note bar's gutter beside the box, and the note bar starts below it" do
        with_guided_note(60, edit: edit) do |app|
          app.gb_mode.should eq(edit ? Burl::UI::App::Mode::EditGuidance : Burl::UI::App::Mode::Tree)
          g = app.guidance_scrollbar_bounds.should_not be_nil
          n = app.body_scrollbar_bounds.should_not be_nil
          gx, gy, gw, gh = g
          nx, ny, nw, nh = n
          {gx, gw}.should eq({nx, nw})
          # NOTEBAR's x in a 1280 window (frame 2 on plan 285, and 754's (b)).
          gx.should eq(1046)
          gy.should eq(app.guidance_section_top + Burl::UI::App::GUIDANCE_HEADER_H + 4)
          (gy + gh).should eq(app.guidance_section_top + app.guidance_section_h - 4)
          ny.should eq(app.body_text_top + 4)
          (ny + nh).should eq(app.content_h - 4)
          (gy + gh).should be < ny
        end
      end

      it "draws no bar for guidance that fits, and the note bar still starts below the box" do
        with_guided_note(2, edit: edit) do |app|
          app.guidance_scrollbar_bounds.should be_nil
          n = app.body_scrollbar_bounds.should_not be_nil
          n[1].should eq(app.body_text_top + 4)
        end
      end

      it "scrolls the box by a press on its track, and by dragging the thumb back" do
        with_guided_note(60, edit: edit) do |app|
          x, y, _, h = app.guidance_scrollbar_bounds.should_not be_nil
          app.on_guidance_scrollbar?(x, y + h - 1).should be_true
          app.gb_press_guidance_bar(x, y + h - 1)
          app.gb_guidance_offset.should be > 0
          bottom = app.gb_guidance_offset
          app.gb_press_guidance_bar(x, y + h - 1, down_to: y - 50)
          app.gb_guidance_offset.should eq(0)
          bottom.should eq(60 - app.guidance_visible_rows)
          app.gb_mode.should eq(edit ? Burl::UI::App::Mode::EditGuidance : Burl::UI::App::Mode::Tree)
        end
      end
    end
  end

  it "leaves the note bar where it was when the box is not shown" do
    with_guided_note(60, show: false) do |app|
      app.guidance_scrollbar_bounds.should be_nil
      n = app.body_scrollbar_bounds.should_not be_nil
      n[1].should eq(4)
      (n[1] + n[3]).should eq(app.content_h - 4)
    end
  end

  it "keeps a press beside the box's bar off it" do
    with_guided_note(60) do |app|
      x, y, w, _ = app.guidance_scrollbar_bounds.should_not be_nil
      app.on_guidance_scrollbar?(x - 1, y).should be_false
      app.on_guidance_scrollbar?(x + w, y).should be_false
      app.on_guidance_scrollbar?(x, y - 1).should be_false
    end
  end

  # burl-ff's G1 on lane-guidebar: a thumb drag that drifts into the text
  # beside its bar selected text while it scrolled. The bar's press is
  # not the editor's, but nothing latched that, so on the held frames
  # that followed `PressRoute.body_caret` saw a pointer in the text and
  # answered DragExtend. Each case has a control: the same held frame
  # with no bar holding the drag does select, so the case can fail.
  context "while a thumb drag drifts into the text it scrolls" do
    it "selects nothing in the guidance box" do
      with_guided_note(60, edit: true) do |app|
        x, y, _, h = app.guidance_scrollbar_bounds.should_not be_nil
        app.guidance_body_at?(x - 200, y + h // 2).should be_true
        before = app.gb_selections

        # On the thumb where it sits, so the press scrolls nothing.
        app.gb_guidance_bar.update(app.gb_guidance_scroll, x, y + 1, pressed: true, down: true)
        app.gb_guidance_bar.dragging?.should be_true
        app.gb_editor_hold(x - 200, y + h // 2)
        app.gb_selections.should eq(before)
      end
    end

    it "selects in the guidance box on the same held frame with no drag (control)" do
      with_guided_note(60, edit: true) do |app|
        x, y, _, h = app.guidance_scrollbar_bounds.should_not be_nil
        before = app.gb_selections
        app.gb_editor_hold(x - 200, y + h // 2)
        app.gb_selections.should_not eq(before)
      end
    end

    it "selects nothing in the note" do
      with_guided_note(60, show: false) do |app|
        app.gb_step("edit-body")
        # The step lays the window out again at Raylib's 0 x 0.
        app.gb_window!
        app.gb_mode.should eq(Burl::UI::App::Mode::EditBody)
        app.gb_lay_out!
        app.gb_body_bar.drawn(app.body_scrollbar_bounds)
        x, y, _, h = app.body_scrollbar_bounds.should_not be_nil
        before = app.gb_selections

        # On the thumb where it sits, so the press scrolls nothing.
        app.gb_body_bar.update(app.gb_body_scroll, x, y + 1, pressed: true, down: true)
        app.gb_body_bar.dragging?.should be_true
        app.gb_editor_hold(x - 200, y + h // 2)
        app.gb_selections.should eq(before)
      end
    end

    it "selects in the note on the same held frame with no drag (control)" do
      with_guided_note(60, show: false) do |app|
        app.gb_step("edit-body")
        # The step lays the window out again at Raylib's 0 x 0.
        app.gb_window!
        app.gb_lay_out!
        x, y, _, h = app.body_scrollbar_bounds.should_not be_nil
        before = app.gb_selections
        app.gb_editor_hold(x - 200, y + h // 2)
        app.gb_selections.should_not eq(before)
      end
    end
  end
end
