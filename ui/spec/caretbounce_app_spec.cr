require "./spec_helper"
require "../src/burl_ui/*"

# BUG CARETBOUNCE (plan 285, note 1496; Paul, 2026-11-18: "the caret is
# also rather bouncy between nav and src when there are a lot of elements
# that change"), measured in note 1523. An outside write to the open note
# reaches the app through `#adopt_database_rows!` and
# `#reload_body_preserving_caret!`; the `remote-*` script steps take that
# same path (`#script_remote_lines!` → `#reload_from_disk!`), so each
# example writes through them and reads where the caret ended up, by line
# stable id. Helpers are prefixed, since every ui spec shares one binary.
class Burl::UI::App
  def cb_open!(url : String) : Nil
    follow_burl_link!(url)
  end

  def cb_action!(name : String) : Nil
    @actions[name].call
  end

  def cb_editor_to!(row : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
  end

  def cb_editor_line_id : String?
    @body_editor.line_id(@body_editor.cursor.row)
  end

  def cb_editor_row : Int32
    @body_editor.cursor.row
  end

  def cb_mode : Mode
    @mode
  end

  def cb_line_id(row : Int32) : String?
    @body_editor.line_id(row)
  end

  def cb_jump!(line : Int32) : Nil
    jump_to_line!(line)
  end

  def cb_read_line_id : String?
    read_caret.try { |offset| @body_editor.line_id(body_pos_of(offset).row) }
  end

  def cb_scroll : Int32
    @body_scroll.offset
  end

  def cb_scroll_to!(offset : Int32) : Nil
    @body_scroll.update(@body_editor.line_count, body_visible_rows)
    @body_scroll.scroll_to(offset)
  end

  def cb_screen_row : Int32?
    caret_screen_row
  end

  # What the next frame's body draw does first (`#draw_body_pane`).
  def cb_draw_body! : Nil
    apply_deferred_caret_screen_row!
  end
end

private CB_LINES = 60

private def cb_app(format = "markdown", body : String? = nil, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body ||= (1..CB_LINES).map { |i| "- Line #{i}." }.join('\n')
        note = notes.create(nil, "Lines", body: body, format: format)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.cb_open!("burl://note/#{note.stable_id}")
        yield app, notes, note
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# Ten lines written above row 2, as an agent's insert_lines would.
private def cb_insert_above(app, count = 10) : Nil
  app.run_script((1..count).map { |k| "remote-insert:2:- Inserted #{k}." }.join(','))
end

private def cb_remove_above(app, count = 5) : Nil
  app.run_script((1..count).map { "remote-remove:2:" }.join(','))
end

describe "CARETBOUNCE C2: the editor's caret keeps its LINE across an outside write" do
  it "stays on its line when lines are written above it" do
    cb_app do |app, notes, note|
      app.cb_action!("edit-body")
      app.cb_editor_to!(29)
      line = app.cb_editor_line_id.not_nil!
      cb_insert_above(app)
      notes.find(note.id).not_nil!.body.lines.size.should eq CB_LINES + 10 # the fixture fired
      app.cb_mode.should eq Burl::UI::App::Mode::EditBody
      app.cb_editor_line_id.should eq line
      app.cb_editor_row.should eq 39
    end
  end

  it "stays on its line when lines above it are removed" do
    cb_app do |app, notes, note|
      app.cb_action!("edit-body")
      app.cb_editor_to!(29)
      line = app.cb_editor_line_id.not_nil!
      cb_remove_above(app)
      notes.find(note.id).not_nil!.body.lines.size.should eq CB_LINES - 5 # the fixture fired
      app.cb_editor_line_id.should eq line
      app.cb_editor_row.should eq 24
    end
  end

  it "keeps the old row when its own line is gone" do
    cb_app do |app, notes, note|
      app.cb_action!("edit-body")
      app.cb_editor_to!(29)
      app.run_script("remote-remove:29:")
      notes.find(note.id).not_nil!.body.lines.size.should eq CB_LINES - 1 # the fixture fired
      app.cb_editor_row.should eq 29
    end
  end
end

describe "CARETBOUNCE C1: the reading caret keeps its LINE across an outside write" do
  it "stays on its line when lines are written above it" do
    cb_app do |app, _notes, _note|
      app.cb_jump!(30)
      line = app.cb_read_line_id.not_nil!
      cb_insert_above(app)
      app.cb_read_line_id.should eq line
    end
  end

  it "stays on its line when ONE line above it is made longer" do
    cb_app do |app, notes, note|
      app.cb_jump!(30)
      line = app.cb_read_line_id.not_nil!
      app.run_script("remote-set:4:- Line 5 now rewritten by an agent with a good deal more text than before")
      notes.find(note.id).not_nil!.body.should contain("a good deal more text") # the fixture fired
      app.cb_read_line_id.should eq line
    end
  end

  it "stays on its line in a rich-text note" do
    cb_app("richtext") do |app, _notes, _note|
      app.cb_jump!(30)
      line = app.cb_read_line_id.not_nil!
      app.run_script("remote-set:4:- Line 5 now rewritten by an agent with a good deal more text than before")
      app.cb_read_line_id.should eq line
    end
  end

  it "stays on its line when a table cell above it is made longer" do
    body = (["| Name | Value |", "| --- | --- |", "| alpha | one |"] + (4..CB_LINES).map { |i| "- Line #{i}." }).join('\n')
    cb_app(body: body) do |app, _notes, _note|
      app.cb_jump!(30)
      line = app.cb_read_line_id.not_nil!
      app.run_script("remote-set:2:| alpha | one now rewritten much longer than before by an agent |")
      app.cb_read_line_id.should eq line
    end
  end
end

# Headless, the body pane is one row tall (`#body_visible_rows` is 1 with
# no window laid out), so "on screen" here is row 0 and the scroll moves
# by exactly the rows inserted above. The real-display gesture measures it
# at full height.
describe "CARETBOUNCE C3: the caret's line stays where you were looking" do
  it "keeps the reading caret's line on the same screen row when lines arrive above it" do
    cb_app do |app, _notes, _note|
      app.cb_jump!(55)
      line = app.cb_read_line_id.not_nil!
      screen = app.cb_screen_row.not_nil!
      before = app.cb_scroll
      before.should be > 0 # the fixture fired: scrolled
      cb_insert_above(app)
      app.cb_draw_body!
      app.cb_read_line_id.should eq line
      app.cb_screen_row.should eq screen
      app.cb_scroll.should eq before + 10
    end
  end

  it "keeps the editor caret's line on the same screen row when lines arrive above it" do
    cb_app do |app, _notes, _note|
      app.cb_action!("edit-body")
      app.cb_editor_to!(54)
      app.cb_scroll_to!(54)
      screen = app.cb_screen_row.not_nil! # the fixture fired: on screen
      cb_insert_above(app)
      app.cb_editor_row.should eq 64
      app.cb_screen_row.should eq screen
      app.cb_scroll.should eq 64
    end
  end

  it "leaves the view alone when the caret was off screen" do
    cb_app do |app, _notes, _note|
      app.cb_action!("edit-body")
      app.cb_editor_to!(54)
      app.cb_scroll_to!(0)
      # The fixture fired: the caret is 54 rows below a view at the top,
      # read off the raw numbers rather than the guarded `caret_screen_row`.
      app.cb_editor_row.should eq 54
      app.cb_scroll.should eq 0
      cb_insert_above(app)
      app.cb_scroll.should eq 0
    end
  end
end

# burl-coordinator, merging onto TASKCARET (b92ecb7d): TASKCARET lands the
# reading caret through `#land_caret_on_line!`, and C1 changes how the
# reading caret is anchored across a reload. The two were never in one
# tree before this; this example is them together.
describe "CARETBOUNCE C1 with TASKCARET: the caret 'N open' lands keeps its line" do
  it "stays on the task's line when lines are written above it" do
    body = ((1..39).map { |i| "- Line #{i}." } + ["- [ ] First open"] + (41..CB_LINES).map { |i| "- Line #{i}." }).join('\n')
    cb_app(body: body) do |app, notes, note|
      app.go_to_first_open_task!
      task_line = app.cb_read_line_id.not_nil!
      notes.blocks.of(note.id).find! { |b| b.stable_id == task_line }.text.should eq "- [ ] First open" # the fixture fired
      cb_insert_above(app)
      app.cb_read_line_id.should eq task_line
    end
  end
end
