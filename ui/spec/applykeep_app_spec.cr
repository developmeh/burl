require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285, N3 (note 1523; burl-coordinator, 2026-11-18: "Apply after a
# merge throws away where you were"). The merge preview's Apply rebuilds
# the app from the merged file (`#reset_to!`); it now puts back the note
# you had open, the tree's expansion and the caret, by its line's stable
# id and its row on screen. Each example drains a copy that wrote ten
# lines above the caret's line, as an agent on another machine would.
# Helpers are prefixed, since every ui spec shares one binary.
class Burl::UI::App
  def ak_open!(url : String) : Nil
    follow_burl_link!(url)
  end

  def ak_note_id : Int64?
    @body_note_id
  end

  def ak_mode : Mode
    @mode
  end

  def ak_read_line_id : String?
    read_caret.try { |offset| @body_editor.line_id(body_pos_of(offset).row) }
  end

  def ak_expanded?(id : Int64) : Bool
    @tree.expanded?(id)
  end

  def ak_expand!(id : Int64) : Nil
    @tree.expand(id)
  end

  def ak_action!(name : String) : Nil
    @actions[name].call
  end

  def ak_editor_to!(row : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
  end

  def ak_editor_line_id : String?
    @body_editor.line_id(@body_editor.cursor.row)
  end

  def ak_scroll_to!(offset : Int32) : Nil
    @body_scroll.update(@body_editor.line_count, body_visible_rows)
    @body_scroll.scroll_to(offset)
  end

  def ak_screen_row : Int32?
    caret_screen_row
  end

  # What the next frame's body draw does first (`#draw_body_pane`).
  def ak_draw_body! : Nil
    apply_deferred_caret_screen_row!
  end

  def ak_lines : Int32
    @body_editor.line_count
  end
end

private AK_LINES = 60

private def ak_fork(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      folder = notes.create(nil, "Folder", body: "a folder")
      notes.create(folder.id, "Inside", body: "inside it")
      long = notes.create(nil, "Long", body: (1..AK_LINES).map { |i| "- Line #{i}." }.join('\n'))
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      yield home, copy_path, long, folder
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

# Ten lines written above line 30 in the copy, ids kept on every other line.
private def ak_write_above_in_copy(path : String, title : String) : Nil
  copy = Burl::Database.open(path)
  begin
    notes = Burl::Notes.new(copy.db)
    note = notes.all.find! { |n| n.title == title }
    lines = notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
    10.times { |k| lines.insert(2, {nil.as(String?), "- From the copy #{k + 1}."}) }
    notes.set_body_lines(note.id, lines)
    copy.save
  ensure
    copy.close
  end
end

# The real route to the preview: Import a copy opens the file browser (which
# records the view it covers), and picking the file is `#preview_copy!`.
# Calling `#preview_copy!` straight from the editor is a shortcut no person
# takes, and it hid burl-support2's F1 (the editor's caret was dropped).
private def ak_apply(app, copy_path : String) : Nil
  app.ak_action!("import-copy")
  app.preview_copy!(copy_path)
  app.apply_merge_preview!
end

describe "N3: the merge preview's Apply keeps your place" do
  it "keeps the note, the reading caret's line and the tree's expansion" do
    ak_fork do |home, copy_path, long, folder|
      ak_write_above_in_copy(copy_path, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_expand!(folder.id)
      app.ak_open!("burl://note/#{long.stable_id}")
      app.jump_to_line!(30)
      line = app.ak_read_line_id.not_nil!
      ak_apply(app, copy_path)
      # The fixture fired: the drain arrived, read off the file, not the app.
      Burl::Notes.new(home.db).find(long.id).not_nil!.body.lines.size.should eq AK_LINES + 10
      app.ak_note_id.should eq long.id
      app.ak_read_line_id.should eq line
      app.ak_expanded?(folder.id).should be_true
    end
  end

  it "puts you back in the editor, its caret on the same line, when the preview was opened from it" do
    ak_fork do |home, copy_path, long, _folder|
      ak_write_above_in_copy(copy_path, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_open!("burl://note/#{long.stable_id}")
      app.ak_action!("edit-body")
      app.ak_editor_to!(29)
      line = app.ak_editor_line_id.not_nil!
      ak_apply(app, copy_path)
      app.ak_note_id.should eq long.id
      app.ak_mode.should eq Burl::UI::App::Mode::EditBody
      app.ak_editor_line_id.should eq line
    end
  end

  # burl-support2's F2: entering the editor from a reading caret leaves that
  # caret set (`enter_edit_from_read!` does not blur it), and it used to win
  # over where you had typed to.
  it "takes the editor's caret, not the reading caret you came in by" do
    ak_fork do |home, copy_path, long, _folder|
      ak_write_above_in_copy(copy_path, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_open!("burl://note/#{long.stable_id}")
      app.jump_to_line!(30)
      app.ak_action!("read-edit")
      app.ak_mode.should eq Burl::UI::App::Mode::EditBody
      app.ak_editor_to!(39)
      line = app.ak_editor_line_id.not_nil!
      line.should_not eq app.ak_read_line_id # the fixture fired: two carets, two lines
      ak_apply(app, copy_path)
      app.ak_mode.should eq Burl::UI::App::Mode::EditBody
      app.ak_editor_line_id.should eq line
    end
  end

  # The first full render on ebdb9a22 found this: the editor's cursor sits at
  # the top of every note, and restoring it whenever there was no reading
  # caret drew a caret nobody had placed (12 scenarios moved by it).
  it "draws no caret when none was placed, and keeps the note" do
    ak_fork do |home, copy_path, long, _folder|
      ak_write_above_in_copy(copy_path, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_open!("burl://note/#{long.stable_id}")
      app.ak_read_line_id.should be_nil # the fixture fired: no caret placed
      ak_apply(app, copy_path)
      app.ak_note_id.should eq long.id
      app.ak_mode.should eq Burl::UI::App::Mode::Tree
      app.ak_read_line_id.should be_nil
    end
  end

  # Headless, the body pane is one row tall (`#body_visible_rows` is 1), so
  # "on screen" is row 0: the caret's line is put back on row 0 at the next
  # body draw, with the ten drained rows above it scrolled past.
  it "keeps the caret's line at its row on screen" do
    ak_fork do |home, copy_path, long, _folder|
      ak_write_above_in_copy(copy_path, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_open!("burl://note/#{long.stable_id}")
      app.jump_to_line!(30)
      screen = app.ak_screen_row.not_nil! # the fixture fired: on screen
      ak_apply(app, copy_path)
      app.ak_draw_body!
      app.ak_screen_row.should eq screen
    end
  end
end

class Burl::UI::App
  def ak_footer : String?
    @link_status
  end

  def ak_keep_place=(on : Bool)
    @settings.keep_place = on
  end
end

private def ak_delete_in_copy(path : String, title : String) : Nil
  copy = Burl::Database.open(path)
  begin
    notes = Burl::Notes.new(copy.db)
    notes.delete(notes.all.find! { |n| n.title == title }.id)
    copy.save
  ensure
    copy.close
  end
end

# The follow-up unit (note 1548): the merge deletes the note you had open.
describe "N3: Apply when the merge deletes the note you had open" do
  it "lands on the next sibling and says so in the footer" do
    ak_fork do |home, copy_path, long, _folder|
      notes = Burl::Notes.new(home.db)
      tail = notes.create(nil, "Tail", body: "the tail")
      home.save
      home.publish_copy_to(copy_path2 = copy_path + ".2")
      ak_delete_in_copy(copy_path2, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_open!("burl://note/#{long.stable_id}")
      ak_apply(app, copy_path2)
      # The fixture fired: the merge deleted it.
      Burl::Notes.new(home.db).find(long.id).should be_nil
      app.ak_note_id.should eq tail.id
      app.ak_footer.not_nil!.should contain(%("Long" was deleted by the merge; opened "Tail"))
    end
  end

  it "lands on the previous sibling when none follows" do
    ak_fork do |home, copy_path, long, folder|
      ak_delete_in_copy(copy_path, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_open!("burl://note/#{long.stable_id}")
      ak_apply(app, copy_path)
      Burl::Notes.new(home.db).find(long.id).should be_nil
      app.ak_note_id.should eq folder.id
      app.ak_footer.not_nil!.should contain(%(opened "Folder"))
    end
  end

  it "keeps today's landing, and says nothing, with Keep my place off" do
    ak_fork do |home, copy_path, long, folder|
      ak_delete_in_copy(copy_path, "Long")
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.ak_keep_place = false
      app.ak_open!("burl://note/#{long.stable_id}")
      ak_apply(app, copy_path)
      Burl::Notes.new(home.db).find(long.id).should be_nil
      (app.ak_footer || "").should_not contain("deleted by the merge")
    end
  end
end
