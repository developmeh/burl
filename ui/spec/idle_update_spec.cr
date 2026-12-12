require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/draw_stub"

# Plan 1509 IDLEUPDATE: an idle pass asks the database and lays out the
# body only when what it reads changed. Each memo has one example that
# changes its input and requires the work to run again.

class Burl::UI::App
  def iu_open!(id : Int64, body : String, format : String = "markdown") : Nil
    @body_note_id = id
    @body_format = format
    @body_editor = RaylibWidgets::TextEditor.new(body)
  end

  def iu_edit_line!(row : Int32, text : String) : Nil
    @body_editor.replace_line(row, text)
  end

  def iu_queued_conflicts : Int32
    refresh_queued_conflicts
    @queued_conflicts
  end

  def iu_attachments : Array(String)
    refresh_attachments
    @attachments.map(&.filename)
  end

  def iu_hover_at!(x : Int32, y : Int32) : Nil
    @body_pointer_pinned = {x, y}
    update_body_link_cursor
  end

  def iu_hover_key : {Int32, Int32, Bool, Int32}?
    @body_hover_key
  end

  def iu_external_change! : Nil
    @external_change_frame = @frame
  end

  def iu_external_change_text : String?
    external_change_text
  end
end

private def with_iu_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        yield Burl::UI::App.new(notes, db), notes, db
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "LINKS OUT's fence filter (plan 1509 IDLEUPDATE)" do
  it "answers again when a line of the buffer changes" do
    with_iu_app do |app, notes, _db|
      target = notes.create(nil, "Target", "x", format: "markdown")
      body = "```recipe\nRecipe: R\n  Archive [[Target]]\n```\nprose"
      host = notes.create(nil, "Host", body, format: "markdown")
      app.iu_open!(host.id, body)
      linked = [target]
      # Linked only from inside the fence: ruling C drops it.
      app.without_fence_only_links(linked).should be_empty
      # The prose line now links it too, with nothing else changed.
      app.iu_edit_line!(4, "see [[Target]]")
      app.without_fence_only_links(linked).map(&.id).should eq([target.id])
    end
  end

  it "answers again when the file changes under it" do
    with_iu_app do |app, notes, db|
      target = notes.create(nil, "Target", "x", format: "markdown")
      body = "```recipe\nRecipe: R\n  Archive [[Target]]\n```\nsee [[Renamed]]"
      host = notes.create(nil, "Host", body, format: "markdown")
      app.iu_open!(host.id, body)
      linked = [target]
      app.without_fence_only_links(linked).should be_empty
      # A rename makes the prose link resolve to the same note.
      notes.rename(target.id, "Renamed")
      app.without_fence_only_links(linked).map(&.id).should eq([target.id])
    end
  end
end

describe "the queued-conflicts count (plan 1509 IDLEUPDATE)" do
  it "counts again after a commit through this window" do
    with_iu_app do |app, _notes, db|
      app.iu_queued_conflicts.should eq(0)
      db.db.exec "PRAGMA foreign_keys = OFF"
      db.db.exec "INSERT INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash) VALUES ('iu', 'n', 'b', x'00')"
      db.db.exec "PRAGMA foreign_keys = ON"
      app.iu_queued_conflicts.should eq(1)
    end
  end
end

describe "the attachment list (plan 1509 IDLEUPDATE)" do
  it "lists again after an attachment is added" do
    with_iu_app do |app, notes, _db|
      note = notes.create(nil, "Has files", "x", format: "markdown")
      app.iu_open!(note.id, "x")
      app.iu_attachments.should be_empty
      Burl::Attachments.new(app.db.db).add(note.id, "a.txt", "hello".to_slice)
      app.iu_attachments.should eq(["a.txt"])
    end
  end

  it "lists again for another note" do
    with_iu_app do |app, notes, _db|
      a = notes.create(nil, "A", "x", format: "markdown")
      b = notes.create(nil, "B", "x", format: "markdown")
      Burl::Attachments.new(app.db.db).add(b.id, "b.txt", "hi".to_slice)
      app.iu_open!(a.id, "x")
      app.iu_attachments.should be_empty
      app.iu_open!(b.id, "x")
      app.iu_attachments.should eq(["b.txt"])
    end
  end
end

describe "the hover hit test (plan 1509 IDLEUPDATE)" do
  it "runs again when the pointer moves, and when a new frame is drawn" do
    with_iu_app do |app, notes, _db|
      note = notes.create(nil, "Body", "a line", format: "markdown")
      app.iu_open!(note.id, "a line")
      app.iu_hover_at!(500, 100)
      first = app.iu_hover_key
      first.should_not be_nil
      app.iu_hover_at!(501, 100)
      app.iu_hover_key.should_not eq(first)
      moved = app.iu_hover_key
      app.advance_clock!
      app.begin_redraw_due! # a frame was drawn
      app.iu_hover_at!(501, 100)
      app.iu_hover_key.should_not eq(moved)
    end
  end
end

describe "the external-change notice (plan 1509 IDLEUPDATE)" do
  it "asks for a redraw on its own frame and the next, then names its expiry instead" do
    with_iu_app do |app, _notes, _db|
      app.begin_redraw_due!
      app.iu_external_change!
      app.repaint_hint?.should be_true
      app.advance_clock!
      app.repaint_hint?.should be_true
      app.advance_clock!
      app.repaint_hint?.should be_false
      app.iu_external_change_text.should_not be_nil
      app.redraw_due_frame.should eq(app.frame - 2 + Burl::UI::App::EXTERNAL_CHANGE_FRAMES)
    end
  end
end
