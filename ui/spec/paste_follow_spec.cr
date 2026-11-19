require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# BUG PASTEFOLLOW (plan 285, note 798): after a paste, the box and the
# note show the caret, whether the paste came from Ctrl+V or from a
# scripted `paste` step. Both reach `#paste_from_clipboard!` through
# `@actions["paste"]`, so the steps here are the key's path as well.
#
# A spec has no window, so every word measures 0 px and a line is one
# row. The window is set by hand, as `guidance_scrollbar_spec.cr` does.
class Burl::UI::App
  def pf_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def pf_step(step : String) : Nil
    run_script(step)
  end

  def pf_mode : Mode
    @mode
  end

  def pf_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def pf_guidance_offset : Int32
    @guidance_scroll.offset
  end

  def pf_guidance_caret_row : Int32
    guidance_caret_row
  end

  def pf_body_scroll : RaylibWidgets::Scrollbar
    @body_scroll
  end

  def pf_body_caret_row : Int32
    @body_editor.cursor.row
  end

  # One editor frame whose chords are `key` instead of Raylib's, which
  # reports nothing with no window. The edit lands inside
  # `#update_editor_input`, where a real Ctrl+X, Ctrl+Z or Backspace
  # lands, so the frame's own compare is what is under test.
  @pf_key : Proc(RaylibWidgets::TextEditor, Nil)? = nil

  # The signature must match the app's exactly, or this is a second
  # overload nothing calls and the scripted key never runs (it did, once:
  # plan 1501 slice 2c1 dropped the editor parameter).
  private def update_editor_chords(body : Bool) : Nil
    if key = @pf_key
      key.call(input_editor)
      return
    end
    previous_def
  end

  def pf_frame(&key : RaylibWidgets::TextEditor -> Nil) : Nil
    @pf_key = key
    update_editor_input(-1, -1)
  ensure
    @pf_key = nil
  end

  def pf_action(name : String) : Nil
    @actions[name].call
  end

  def pf_body_editor : RaylibWidgets::TextEditor
    @body_editor
  end

  # Another note's buffer, loaded the way a reload loads it, without
  # leaving EditBody: the one way a frame can change notes and still
  # reach `#follow_body_edit!`'s compare. A real arrival (Ctrl+Enter,
  # Alt+Left) leaves the editor first; see the example after this one.
  # The remark editor's window and the caret's wrapped row in it, by the
  # same wrap `#follow_remark_caret!` and the draw read.
  def pf_remark_view : {Int32, Int32, Int32}
    width = remark_width
    rows = remark_row_positions(width)
    cur = @remark_editor.cursor
    caret = rows.index { |(r, from, to)| r == cur.row && cur.col >= from && cur.col <= to } || 0
    {@remark_top, remark_text_rows(width), caret}
  end

  def pf_load_other! : Nil
    other = @tree.items.find! { |note| note.title == "Elsewhere" }
    @tree.select_item(other.id)
    reload_body_from_tree!
  end
end

private def with_note(guidance : Array(String), &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = (1..200).map { |i| "line #{i}" }.join("\n") + "\nsee [[Elsewhere]]"
        note = notes.create(nil, "Pasted into", body, format: "markdown")
        notes.create(nil, "Elsewhere", "elsewhere 1\nelsewhere 2", format: "markdown")
        Burl::Guidance.new(db.db).set(note.id, guidance) unless guidance.empty?
        db.save
        app = Burl::UI::App.new(notes, db)
        app.pf_select!(note.id)
        yield app
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      RaylibWidgets::Clipboard.reset!
    end
  end
end

# Forty lines with no commas: a script step splits on commas, and a
# literal `\n` is a newline in a `clipboard:` step.
PASTEFOLLOW_FORTY_LINES = (1..40).map { |i| "pasted #{i}" }.join("\\n")

describe "a paste shows the caret (BUG PASTEFOLLOW)" do
  it "scrolls the guidance box to the caret after a paste" do
    with_note(["rule 1", "rule 2"]) do |app|
      app.pf_step("toggle-guidance-box")
      app.pf_step("edit-guidance")
      app.pf_mode.should eq(Burl::UI::App::Mode::EditGuidance)
      app.pf_window!
      app.pf_guidance_offset.should eq(0)
      app.pf_step("clipboard:#{PASTEFOLLOW_FORTY_LINES}")
      app.pf_step("paste")
      # The paste landed: the caret is at the end of "pasted 40", row 39
      # (no newline follows it), past the box's last visible row, so the
      # box had to move to show it.
      app.pf_guidance_caret_row.should eq(39)
      visible = app.guidance_visible_rows
      visible.should be < 39
      offset = app.pf_guidance_offset
      offset.should be > 0
      (offset <= 39 && 39 < offset + visible).should be_true
    end
  end

  # After a wheel scroll the body stops following the caret, and only
  # a caret that changes visual row re-arms it on its own. A one-word
  # paste at the caret leaves it on its row, so before this change the
  # view stayed where the wheel left it; typing the same word brought it
  # back (#75). `follow` is what the draw calls each frame.
  it "brings the note back to the caret after a wheel scroll and a one-line paste" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      app.pf_mode.should eq(Burl::UI::App::Mode::EditBody)
      scroll = app.pf_body_scroll
      scroll.update(200, 20)
      scroll.follow(app.pf_body_caret_row)
      scroll.scroll(30)
      scroll.following?.should be_false
      scroll.offset.should eq(30)

      app.pf_step("clipboard:word")
      app.pf_step("paste")
      app.pf_body_caret_row.should eq(0)
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(0)
    end
  end

  # The control for the one above: with no paste, the same frame leaves
  # the view where the wheel put it, so that example can fail.
  it "leaves the note where the wheel put it when nothing is pasted (control)" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      scroll = app.pf_body_scroll
      scroll.update(200, 20)
      scroll.follow(app.pf_body_caret_row)
      scroll.scroll(30)
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(30)
    end
  end
end

# burl-ff's sibling of the paste bug on 661a8cfd: cut, undo and redo
# changed the body without handing the view back to the caret, so after
# a wheel scroll, Ctrl+X or Ctrl+Z happened off screen. Ruled to fix at
# the root: any frame that changes the body's text follows it. Every
# edit here keeps the caret on row 0, the one case the scrollbar's own
# row-change re-arm cannot see.
private def scrolled_away(app : Burl::UI::App) : RaylibWidgets::Scrollbar
  scroll = app.pf_body_scroll
  scroll.update(200, 20)
  scroll.follow(app.pf_body_caret_row)
  scroll.scroll(30)
  scroll.following?.should be_false
  scroll.offset.should eq(30)
  scroll
end

private def caret_at(app : Burl::UI::App, col : Int32, select_to : Int32? = nil) : Nil
  ed = app.pf_body_editor
  ed.move_to(RaylibWidgets::TextEditor::Pos.new(0, col))
  select_to.try { |to| ed.move_to(RaylibWidgets::TextEditor::Pos.new(0, to), extending: true) }
end

describe "an edit after a wheel scroll shows the caret (BUG PASTEFOLLOW, sibling)" do
  it "follows a cut" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      caret_at(app, 0, select_to: 4)
      scroll = scrolled_away(app)
      app.pf_frame { app.pf_action("cut") }
      app.pf_body_editor.line(0).should eq(" 1")
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(0)
    end
  end

  it "follows an undo" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      caret_at(app, 4)
      app.pf_body_editor.insert_char('x')
      scroll = scrolled_away(app)
      app.pf_frame(&.undo)
      app.pf_body_editor.line(0).should eq("line 1")
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(0)
    end
  end

  it "follows a redo" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      caret_at(app, 4)
      app.pf_body_editor.insert_char('x')
      app.pf_body_editor.undo
      scroll = scrolled_away(app)
      app.pf_frame(&.redo)
      app.pf_body_editor.line(0).should eq("linex 1")
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(0)
    end
  end

  it "follows a Backspace inside a line" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      caret_at(app, 4)
      scroll = scrolled_away(app)
      app.pf_frame(&.delete_backward)
      app.pf_body_editor.line(0).should eq("lin 1")
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(0)
    end
  end

  it "follows a Delete inside a line" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      caret_at(app, 4)
      scroll = scrolled_away(app)
      app.pf_frame(&.delete_forward)
      app.pf_body_editor.line(0).should eq("line1")
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(0)
    end
  end

  it "follows a scripted cut step" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      caret_at(app, 0, select_to: 4)
      scroll = scrolled_away(app)
      app.pf_step("cut")
      app.pf_body_editor.line(0).should eq(" 1")
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(0)
    end
  end

  # The control: a frame that changes no text, here a copy, leaves the
  # view where the wheel put it, so the examples above can fail.
  it "leaves the view where the wheel put it after a copy (control)" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      caret_at(app, 0, select_to: 4)
      scroll = scrolled_away(app)
      app.pf_frame { app.pf_action("copy") }
      app.pf_body_editor.line(0).should eq("line 1")
      scroll.follow(app.pf_body_caret_row)
      scroll.offset.should eq(30)
    end
  end
end

# burl-ff on db85bbae: the follow compared {note id, text} as one tuple,
# so a note change alone re-armed it, against its own comment. A
# different note is a navigation: the view the arrival set stands.
describe "a note change is not an edit (BUG PASTEFOLLOW, sibling)" do
  it "leaves following off when the frame changes notes without leaving the editor" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      scroll = scrolled_away(app)
      app.pf_frame { app.pf_load_other! }
      app.pf_mode.should eq(Burl::UI::App::Mode::EditBody)
      app.pf_body_editor.line(0).should eq("elsewhere 1")
      scroll.following?.should be_false
    end
  end

  # A real arrival, for the record: Ctrl+Enter on a link leaves the
  # editor, so the compare is never reached and the arrival's own
  # `scroll_to(0)` is the view.
  it "leaves following off after Ctrl+Enter follows a link" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      app.pf_body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(200, 6))
      scroll = app.pf_body_scroll
      scroll.update(201, 20)
      scroll.follow(app.pf_body_caret_row)
      scroll.scroll(-30)
      scroll.following?.should be_false
      app.pf_frame { app.pf_action("follow-link") }
      app.pf_body_editor.line(0).should eq("elsewhere 1")
      app.pf_mode.should eq(Burl::UI::App::Mode::Tree)
      scroll.following?.should be_false
    end
  end
end

# burl-3a's backlog line on plan 285: a scripted `paste` into a remark
# editor did not follow its caret, because only `#update_editor_input`'s
# frame calls `#follow_remark_caret!` and the step skips that frame. A
# real Ctrl+V follows through that frame. Sixty lines are past the
# remark's cap at 1280x800, so the caret on the last one is below the
# editor's window unless it scrolls.
PASTEFOLLOW_SIXTY_LINES = (1..60).map { |i| "remark #{i}" }.join("\\n")

describe "a scripted paste into a remark shows the caret (plan 285 backlog)" do
  it "scrolls the remark editor to the caret's row" do
    with_note([] of String) do |app|
      app.pf_step("edit-body")
      app.pf_step("remark-plus:0")
      app.pf_mode.should eq(Burl::UI::App::Mode::EditRemark)
      app.pf_window!
      app.pf_step("clipboard:#{PASTEFOLLOW_SIXTY_LINES}")
      app.pf_step("paste")
      top, visible, caret = app.pf_remark_view
      # The paste landed past the cap: there are more rows than show.
      caret.should be > visible
      (top <= caret && caret < top + visible).should be_true
    end
  end
end
