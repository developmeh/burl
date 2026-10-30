require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# BUG GUIDEPERF (plan 285, note 736), cause 1: the guidance editor's wrap
# is remembered (`App#guidance_wrap`), because the height asks for it
# about a hundred times a frame.
#
# A remembered wrap is wrong in one way only: it answers for text, a
# width or a font size that has moved. So every example compares the memo against a
# fresh walk -- the walk `#guidance_edit_lines` did on every call before
# the memo -- after the change that has to move it.
class Burl::UI::App
  def gw_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def gw_step(step : String) : Nil
    run_script(step)
  end

  def gw_mode : Mode
    @mode
  end

  def gw_body_width=(width : Int32) : Nil
    @body_pane_width = width
  end

  def gw_body_width : Int32
    @body_pane_width
  end

  def gw_font_size : Int32
    @settings.font_size
  end

  def gw_font_size=(size : Int32) : Nil
    @settings.font_size = size
  end

  def gw_newline! : Nil
    @guidance_editor.insert_newline
  end

  def gw_undo! : Nil
    @guidance_editor.undo
  end

  # The uncached walk, over the editor's lines as `#guidance_wrap` walks
  # them (BUG GUIDECARET).
  def gw_fresh : {Array(String), Array(Tuple(Int32, Int32, Int32))}
    _, _, w, _ = guidance_header_bounds
    width = {w - 2 * GUIDANCE_PAD, 1}.max
    size = @settings.font_size
    lines = [] of String
    positions = [] of Tuple(Int32, Int32, Int32)
    @guidance_editor.line_count.times do |row|
      line = @guidance_editor.line(row)
      wrap_source_rows(line, width, size).each do |from, to|
        lines << line[from...to]
        positions << {row, from, to}
      end
    end
    {lines.empty? ? [""] : lines, positions.empty? ? [{0, 0, 0}] : positions}
  end
end

private def with_guidance_editor(guidance : Array(String), &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Guided", "body", format: "markdown")
        Burl::Guidance.new(db.db).set(note.id, guidance)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.gw_select!(note.id)
        app.gw_step("edit-guidance")
        app.gw_mode.should eq(Burl::UI::App::Mode::EditGuidance) # the door opened
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def should_match_fresh(app : Burl::UI::App) : Nil
  lines, positions = app.gw_fresh
  app.guidance_edit_lines.should eq(lines)
  app.guidance_row_positions.should eq(positions)
end

# Long enough to wrap at any width this spec sets.
describe "the guidance editor's remembered wrap (BUG GUIDEPERF, note 736)" do
  it "answers from the memo while nothing has changed" do
    with_guidance_editor(["first", "second"]) do |app|
      first = app.guidance_edit_lines
      # The control that the memo is what answered: the same array, not
      # an equal one. Without it, every example below would pass on a
      # build that re-wraps on every call.
      app.guidance_edit_lines.should be(first)
      app.guidance_row_positions.should be(app.guidance_row_positions)
      should_match_fresh(app)
    end
  end

  # The caret starts at the top of the buffer, so typing goes in front.
  # A script step is trimmed and split at commas, hence the hyphens.
  it "follows typing" do
    with_guidance_editor(["short"]) do |app|
      app.gw_step("type:longer-")
      app.guidance_edit_lines.should eq(["longer-short"])
      should_match_fresh(app)
      app.gw_newline!
      app.gw_step("type:new-")
      app.guidance_edit_lines.should eq(["longer-", "new-short"])
      should_match_fresh(app)
    end
  end

  it "follows an undo, which restores earlier line objects" do
    with_guidance_editor(["short"]) do |app|
      app.gw_step("type:longer-")
      app.guidance_edit_lines.should eq(["longer-short"])
      app.gw_undo!
      app.guidance_edit_lines.should eq(["short"])
      should_match_fresh(app)
    end
  end

  # A spec has no window, so no font is loaded and every word measures
  # 0 px: no width wraps anything here. What a spec CAN show is that
  # the width is in the key -- the memo answers with a new walk, not the
  # array it held -- and that the walk equals a fresh one. That the wrap
  # itself follows the width is what the guidance goldens draw.
  it "re-wraps when the width changes" do
    with_guidance_editor(["first", "second"]) do |app|
      first = app.guidance_edit_lines
      app.gw_body_width = app.gw_body_width + 200
      app.guidance_edit_lines.should_not be(first)
      should_match_fresh(app)
    end
  end

  it "re-wraps when the font size changes" do
    with_guidance_editor(["first", "second"]) do |app|
      first = app.guidance_edit_lines
      app.gw_font_size = app.gw_font_size + 4
      app.guidance_edit_lines.should_not be(first)
      should_match_fresh(app)
    end
  end

  it "re-wraps for a fresh editor on the same text" do
    with_guidance_editor(["first"]) do |app|
      first = app.guidance_edit_lines
      app.gw_step("escape")
      app.gw_step("edit-guidance")
      app.guidance_edit_lines.should_not be(first)
      should_match_fresh(app)
    end
  end
end

# burl-ff on lane-guidebar: the READING rows' memo
# (`#guidance_markdown_rows`) joined the guidance and compared the text
# on every hit. It is keyed on the view's array now, so it can be wrong
# in one more way than before: answering for guidance that changed under
# the same view.
describe "the guidance box's remembered reading rows" do
  it "answers from the memo while nothing has changed" do
    with_guidance_editor(["first", "second"]) do |app|
      app.gw_step("escape")
      app.gw_mode.should_not eq(Burl::UI::App::Mode::EditGuidance)
      first = app.guidance_reading_rows
      first.map(&.spans.map(&.text).join).should eq(["first", "second"])
      # The control that the memo answered: the same array.
      app.guidance_reading_rows.should be(first)
    end
  end

  it "follows a saved edit" do
    with_guidance_editor(["first"]) do |app|
      app.gw_step("escape")
      first = app.guidance_reading_rows
      first.map(&.spans.map(&.text).join).should eq(["first"])
      app.gw_step("edit-guidance")
      app.gw_step("type:new-")
      app.gw_step("escape")
      app.gw_mode.should_not eq(Burl::UI::App::Mode::EditGuidance)
      app.guidance_reading_rows.map(&.spans.map(&.text).join).should eq(["new-first"])
    end
  end
end

# BUG GUIDECARET (plan 285, note 872): Enter at the end of the buffer
# makes an empty last line, and the caret is on it. `text.each_line`
# yields no row for that line, so a wrap built from it put the caret on
# row 0. `newline` is Enter's verb, and the spec has no window, so no
# word wraps: each line is one row.
describe "Enter in the guidance editor (BUG GUIDECARET, note 872)" do
  it "gives the empty line Enter makes at the end a row, with the caret on it" do
    with_guidance_editor(["short"]) do |app|
      app.gw_step("select-all")
      app.gw_step("type:short")
      app.gw_step("newline")
      app.guidance_edit_lines.should eq(["short", ""])
      app.guidance_row_positions.should eq([{0, 0, 5}, {1, 0, 0}])
      app.guidance_caret_row.should eq(1)
      should_match_fresh(app)
    end
  end

  # The control: Enter before the text leaves no empty last line, so it
  # had a row before the fix too.
  it "puts the caret on the second row after Enter before the text" do
    with_guidance_editor(["short"]) do |app|
      app.gw_step("newline")
      app.guidance_edit_lines.should eq(["", "short"])
      app.guidance_caret_row.should eq(1)
    end
  end
end
