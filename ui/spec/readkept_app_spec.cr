require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285 D1 (note 1496), Paul's rulings on REVIEW 1539: after Escape out
# of the editor, the reading caret stays drawn, dimmed, where the editor's
# caret was. Each `describe` is one of the four questions he answered. The
# outside writes go through the `remote-*` script steps, the path
# CARETBOUNCE's spec uses (`caretbounce_app_spec.cr`). Helpers carry an
# `rk_` prefix, since every ui spec shares one binary.
class Burl::UI::App
  def rk_open!(url : String) : Nil
    follow_burl_link!(url)
  end

  def rk_action!(name : String) : Nil
    @actions[name].call
  end

  def rk_mode : Mode
    @mode
  end

  def rk_editor_to!(row : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
  end

  def rk_editor_row : Int32
    @body_editor.cursor.row
  end

  def rk_line_id(row : Int32) : String?
    @body_editor.line_id(row)
  end

  def rk_kept_row : Int32?
    read_kept.try { |offset| body_pos_of(offset).row }
  end

  def rk_kept_line_id : String?
    read_kept.try { |offset| @body_editor.line_id(body_pos_of(offset).row) }
  end

  # The dimmed caret's stop in the lines the pane would draw, or nil when
  # it would draw none (`#draw_read_kept` paints exactly this stop).
  def rk_kept_stop : ReadStop?
    lines = read_caret_lines || return nil
    read_kept_stop(lines)
  end

  def rk_read_caret : Int32?
    read_caret
  end

  def rk_jump!(line : Int32) : Nil
    jump_to_line!(line)
  end

  def rk_scroll : Int32
    @body_scroll.offset
  end

  def rk_scroll_to!(offset : Int32) : Nil
    @body_scroll.update(@body_editor.line_count, body_visible_rows)
    @body_scroll.scroll_to(offset)
  end

  def rk_screen_row : Int32?
    caret_screen_row
  end

  def rk_draw_body! : Nil
    apply_deferred_caret_screen_row!
  end

  # A real click on laid-out row `row` of the reading view, through
  # `#handle_click`, with the view scrolled so that row is on screen.
  def rk_click_row!(row : Int32) : Nil
    rk_scroll_to!(row)
    handle_click(body_text_x + 4, body_text_top + ROW_HEIGHT // 2)
  end

  def rk_read_row : Int32?
    read_caret.try { |offset| body_pos_of(offset).row }
  end

  def rk_lines : Int32
    @body_editor.line_count
  end

  def rk_trace : JSON::Any
    JSON.parse(caret_trace_line)
  end
end

private RK_LINES = 60

private def rk_app(format = "markdown", &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = (1..RK_LINES).map { |i| "- Line #{i}." }.join('\n')
        note = notes.create(nil, "Lines", body: body, format: format)
        other = notes.create(nil, "Other", body: "- Elsewhere.", format: "markdown")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.rk_open!("burl://note/#{note.stable_id}")
        yield app, notes, note, other
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# Enter on line 30 (row 29), then Escape: the state every frame of 1539
# starts from.
private def rk_escape_from(app, row = 29) : String
  app.rk_action!("edit-body")
  app.rk_editor_to!(row)
  line = app.rk_line_id(row).not_nil!
  app.rk_action!("escape")
  app.rk_mode.should eq Burl::UI::App::Mode::Tree # the fixture fired: the editor was left
  line
end

describe "Plan 285 D1, Q1: the kept caret is drawn, dimmed, where the editor's caret was" do
  it "stands on the editor's line after Escape, with no live caret" do
    rk_app do |app, _notes, _note, _other|
      line = rk_escape_from(app)
      app.rk_read_caret.should be_nil
      app.rk_kept_line_id.should eq line
      app.rk_kept_stop.should_not be_nil
    end
  end

  it "is not drawn before any Escape" do
    rk_app do |app, _notes, _note, _other|
      app.rk_kept_stop.should be_nil
    end
  end

  it "goes when a live caret is placed, and a blur does not bring it back" do
    rk_app do |app, _notes, _note, _other|
      rk_escape_from(app)
      app.rk_kept_stop.should_not be_nil # the fixture fired
      app.rk_jump!(10)
      app.rk_read_caret.should_not be_nil
      app.rk_kept_stop.should be_nil
      app.rk_action!("read-blur")
      app.rk_read_caret.should be_nil
      app.rk_kept_stop.should be_nil
    end
  end

  it "is reported by the caret trace" do
    rk_app do |app, _notes, _note, _other|
      line = rk_escape_from(app)
      trace = app.rk_trace
      trace["kept_line_id"].as_s.should eq line
      trace["kept_row"].as_i.should eq 29
      trace["read_line_id"]?.should be_nil
    end
  end
end

describe "Plan 285 D1, Q2: Ctrl+E picks the kept caret up; Enter stays the tree's" do
  it "opens the editor on the kept line, and the dimmed caret goes" do
    rk_app do |app, _notes, _note, _other|
      rk_escape_from(app)
      app.rk_editor_to!(0) # so only the kept position can put it back on row 29
      app.rk_action!("edit-body")
      app.rk_mode.should eq Burl::UI::App::Mode::EditBody
      app.rk_editor_row.should eq 29
      app.rk_kept_row.should be_nil
    end
  end

  # Enter staying create-sibling is a fact of the keymap, which D1 does not
  # touch; `keymap_dispatch_spec.cr`'s inventory holds {"tree", "Enter",
  # "create-sibling"} and fails if it moves.
end

describe "Plan 285 D1, Q2: a click places a live caret where it lands, and clears the kept one" do
  # Paul, REVIEW 1539 (the click question, answered 2026-11-18): "The
  # click works as it does today: a live reading caret goes where you
  # clicked, and the dimmed caret is cleared".
  it "puts the caret under a click far from the kept line, and the kept one is gone for good" do
    rk_app do |app, _notes, _note, _other|
      rk_escape_from(app)
      app.rk_kept_row.should eq 29 # the fixture fired
      app.rk_click_row!(5)
      app.rk_mode.should eq Burl::UI::App::Mode::Tree
      app.rk_read_row.should eq 5
      app.rk_kept_row.should be_nil
      app.rk_action!("read-blur")
      app.rk_kept_row.should be_nil
      app.rk_kept_stop.should be_nil
    end
  end
end

describe "Plan 285 D1, Q3: selecting another note clears it" do
  it "is gone on the other note, and coming back shows none" do
    rk_app do |app, _notes, note, other|
      rk_escape_from(app)
      app.rk_open!("burl://note/#{other.stable_id}")
      app.rk_kept_stop.should be_nil
      app.rk_open!("burl://note/#{note.stable_id}")
      app.rk_kept_row.should be_nil
      app.rk_kept_stop.should be_nil
    end
  end
end

describe "Plan 285 D1, Q4: an outside write leaves it on its line, at its height" do
  it "stays on its line when lines are written above it" do
    rk_app do |app, notes, note, _other|
      line = rk_escape_from(app)
      app.run_script((1..10).map { |k| "remote-insert:2:- Inserted #{k}." }.join(','))
      notes.find(note.id).not_nil!.body.lines.size.should eq RK_LINES + 10 # the fixture fired
      app.rk_kept_line_id.should eq line
      app.rk_kept_row.should eq 39
    end
  end

  # Plan 285's backlog ("Ctrl+E's kept position is still a byte offset",
  # burl-support on CARETBOUNCE, 2026-11-18): its AC end to end. D1 keeps
  # the position by line id and column (87047814); this is the chain the
  # two examples either side of it hold in halves -- Escape, an outside
  # write above, Ctrl+E -- with the EDITOR's caret on the line Escape left.
  it "opens the editor on its line, found by id, after lines are written above it" do
    rk_app do |app, notes, note, _other|
      line = rk_escape_from(app)
      app.run_script((1..10).map { |k| "remote-insert:2:- Inserted #{k}." }.join(','))
      notes.find(note.id).not_nil!.body.lines.size.should eq RK_LINES + 10 # the fixture fired
      app.rk_editor_to!(0)                                                 # so only the kept position can put it back
      app.rk_action!("edit-body")
      app.rk_mode.should eq Burl::UI::App::Mode::EditBody
      app.rk_line_id(app.rk_editor_row).should eq line
      app.rk_editor_row.should eq 39
    end
  end

  it "keeps its line on the same screen row" do
    rk_app do |app, _notes, _note, _other|
      rk_escape_from(app, 54)
      app.rk_scroll_to!(54)
      screen = app.rk_screen_row.not_nil! # the fixture fired: on screen
      app.run_script((1..10).map { |k| "remote-insert:2:- Inserted #{k}." }.join(','))
      app.rk_draw_body!
      app.rk_kept_row.should eq 64
      app.rk_screen_row.should eq screen
      app.rk_scroll.should eq 64
    end
  end

  it "is cleared when its own line is deleted" do
    rk_app do |app, notes, note, _other|
      rk_escape_from(app)
      app.run_script("remote-remove:29:")
      notes.find(note.id).not_nil!.body.lines.size.should eq RK_LINES - 1 # the fixture fired
      app.rk_kept_row.should be_nil
      app.rk_kept_stop.should be_nil
    end
  end
end

# N3 (c5241c2e) makes the merge preview's Apply keep the note and the live
# caret across `#reset_to!`. The kept position is the same caret asleep,
# so Apply keeps it too, by its line (Q4: a write leaves it on its line).
# The route is N3's: Import a copy, preview it, Apply.
private def rk_fork(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      long = notes.create(nil, "Long", body: (1..RK_LINES).map { |i| "- Line #{i}." }.join('\n'))
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        note = copy_notes.all.find! { |n| n.title == "Long" }
        lines = copy_notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
        10.times { |k| lines.insert(2, {nil.as(String?), "- From the copy #{k + 1}."}) }
        copy_notes.set_body_lines(note.id, lines)
        copy.save
      ensure
        copy.close
      end
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.rk_open!("burl://note/#{long.stable_id}")
      yield app, copy_path
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

describe "Plan 285 D1 with N3: Apply keeps the kept caret on its line" do
  it "is still on its line after a merge wrote lines above it" do
    rk_fork do |app, copy_path|
      line = rk_escape_from(app)
      app.rk_action!("import-copy")
      app.preview_copy!(copy_path)
      app.apply_merge_preview!
      app.rk_lines.should eq RK_LINES + 10 # the fixture fired: ten lines arrived above
      app.rk_kept_row.should eq 39
      app.rk_kept_line_id.should eq line
      app.rk_read_caret.should be_nil
      app.rk_mode.should eq Burl::UI::App::Mode::Tree
    end
  end
end

class Burl::UI::App
  def rk_kept_col : Int32?
    read_kept.try { |offset| body_pos_of(offset).col }
  end

  def rk_editor_to_col!(row : Int32, col : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
  end
end

# burl-support2's F1 on 49267dbe: a reading-view gesture that rewrites the
# buffer without a reload -- here a table cell's commit -- must not move the
# kept caret off the place it was kept.
describe "Plan 285 D1, Q4 within the reading view: a cell commit above leaves it where it was" do
  it "keeps its line and column when a table cell above it is made longer" do
    body = (["| Name | Value |", "| --- | --- |", "| alpha | one |"] + (4..RK_LINES).map { |i| "- Line #{i}." }).join('\n')
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Table", body: body, format: "markdown")
          db.save
          app = Burl::UI::App.new(notes, db)
          app.rk_open!("burl://note/#{note.stable_id}")
          app.rk_action!("edit-body")
          app.rk_editor_to_col!(19, 5)
          line = app.rk_line_id(19).not_nil!
          app.rk_action!("escape")
          app.rk_kept_col.should eq 5 # the fixture fired
          app.focus_table_cell!(3)
          app.run_script("type:onemore,table-cell-commit")
          app.rk_line_id(2).should_not be_nil
          notes.find(note.id).not_nil!.body.should contain("onemore") # the fixture fired: the cell was written
          app.rk_kept_line_id.should eq line
          app.rk_kept_col.should eq 5
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end

class Burl::UI::App
  def rk_reload! : Nil
    reload_from_disk!
  end
end

describe "Plan 285 D1, Q4: once its line is deleted it stays cleared" do
  it "does not come back when a writer later restores a line with the same id" do
    rk_app do |app, notes, note, _other|
      line = rk_escape_from(app)
      app.run_script("remote-remove:29:")
      app.rk_kept_row.should be_nil
      lines = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
      lines.insert(29, {line.as(String?), "- Line 30, restored."})
      notes.set_body_lines(note.id, lines)
      app.rk_reload!
      app.rk_line_id(29).should eq line # the fixture fired: the line is back, with its id
      app.rk_kept_row.should be_nil
      app.rk_kept_stop.should be_nil
    end
  end
end
