require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# REMARKFOLLOW (plan 185; Paul, 2026-12-08): a remark stays on its line
# when the line moves -- Enter at its column 0 pushes it down, and a
# cut-and-paste moves it. A copy leaves the remark on the original.
#
# The rule lives in `RaylibWidgets::TextEditor`'s line identity
# (`text_editor_spec.cr`, "an id goes with its line's text"). This file
# is the other half: that the id the editor keeps is the one burl saves,
# so the remark in the database is on the moved line, live, through the
# same `flush_body!` the autosave runs and the same "cut", "paste" and
# "editor-undo" actions the keys reach.
class Burl::UI::App
  def spec_rf_reload! : Bool
    reload_from_disk!
  end

  def spec_rf_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def spec_rf_action!(name : String) : Nil
    @actions[name].call
  end

  def spec_rf_body : RaylibWidgets::TextEditor
    @body_editor
  end

  def spec_rf_remarks : Hash(String, Int32)
    @body_remarks
  end

  # An outside write to the open note, then the reload it causes while
  # the body is being edited.
  def spec_rf_outside_reload! : Nil
    reload_body_preserving_caret!
  end
end

private RF_BODY = "first line\nsecond line, remarked\nthird line\nfourth line"

private alias RFPos = RaylibWidgets::TextEditor::Pos

# The note open in the body editor, every line saved with an id, and one
# remark on line 1.
private def with_rf_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  device = ENV["BURL_DEVICE_ID"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV["BURL_DEVICE_ID"] = "0123456789abcdef0123456789abcdef"
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "remarks", RF_BODY)
        app = Burl::UI::App.new(notes, db)
        app.spec_rf_reload!
        app.spec_rf_select!(note.id)
        app.spec_rf_action!("edit-body")
        line = app.spec_rf_body.line_id(1).not_nil!
        notes.annotate(note.id, line, "is this still true")
        app.refresh_body_remarks!
        RaylibWidgets::Clipboard.reset!
        yield app, notes, note, line
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      device ? (ENV["BURL_DEVICE_ID"] = device) : ENV.delete("BURL_DEVICE_ID")
      RaylibWidgets::Clipboard.reset!
    end
  end
end

# The one remark, as the database holds it after a save: the text of the
# line it is on, or nil when it is retired (its line is gone).
private def rf_remark_line(app, notes, note) : String?
  app.flush_body!
  app.refresh_body_remarks!
  remark = notes.annotations(note.id).first
  return nil if remark.retired?
  body = app.spec_rf_body
  row = (0...body.line_count).find { |r| body.line_id(r) == remark.line_stable_id }
  row.try { |r| body.line(r) }
end

private def rf_select_line!(app, row : Int32) : Nil
  body = app.spec_rf_body
  body.move_to(RFPos.new(row, 0))
  body.move_to(RFPos.new(row + 1, 0), extending: true)
end

describe "a remark stays on its line when the line moves (REMARKFOLLOW)" do
  it "goes down with its line when Enter is pressed at the line's start (AC 1)" do
    with_rf_app do |app, notes, note, line|
      app.spec_rf_body.move_to(RFPos.new(1, 0))
      app.spec_rf_body.insert_newline
      app.spec_rf_body.text.should eq("first line\n\nsecond line, remarked\nthird line\nfourth line")
      rf_remark_line(app, notes, note).should eq("second line, remarked")
      # The gutter's count is on the moved line, and only there.
      app.spec_rf_remarks.should eq({line => 1})
      app.spec_rf_body.line_id(2).should eq(line)
    end
  end

  it "stays with the upper half when Enter splits the line in the middle (AC 2)" do
    with_rf_app do |app, notes, note, _|
      app.spec_rf_body.move_to(RFPos.new(1, 6))
      app.spec_rf_body.insert_newline
      rf_remark_line(app, notes, note).should eq("second")
    end
  end

  it "moves with its line on a cut and a paste elsewhere in the note (AC 3)" do
    with_rf_app do |app, notes, note, line|
      rf_select_line!(app, 1)
      app.spec_rf_action!("cut")
      app.spec_rf_body.move_to(RFPos.new(2, 0))
      app.spec_rf_action!("paste")
      app.spec_rf_body.text.should eq("first line\nthird line\nsecond line, remarked\nfourth line")
      rf_remark_line(app, notes, note).should eq("second line, remarked")
      app.spec_rf_remarks.should eq({line => 1})
    end
  end

  it "comes back with its line when the note was saved between the cut and the paste (AC 3)" do
    with_rf_app do |app, notes, note, _|
      rf_select_line!(app, 1)
      app.spec_rf_action!("cut")
      # The autosave runs while the line is out: the remark is retired.
      rf_remark_line(app, notes, note).should be_nil
      app.spec_rf_body.move_to(RFPos.new(0, 0))
      app.spec_rf_action!("paste")
      rf_remark_line(app, notes, note).should eq("second line, remarked")
    end
  end

  it "moves a block of whole lines, every remark with its own line (AC 3)" do
    with_rf_app do |app, notes, note, _|
      third = app.spec_rf_body.line_id(2).not_nil!
      notes.annotate(note.id, third, "and this one")
      body = app.spec_rf_body
      body.move_to(RFPos.new(1, 0))
      body.move_to(RFPos.new(3, 0), extending: true)
      app.spec_rf_action!("cut")
      body.move_to(RFPos.new(0, 0))
      app.spec_rf_action!("paste")
      body.text.should eq("second line, remarked\nthird line\nfirst line\nfourth line")
      app.flush_body!
      live = notes.annotations(note.id).reject(&.retired?)
      live.size.should eq 2
      live.map { |r| body.line((0...body.line_count).find { |i| body.line_id(i) == r.line_stable_id }.not_nil!) }
        .sort.should eq ["second line, remarked", "third line"]
    end
  end

  it "keeps a cut line's remark through a reload an outside write causes" do
    with_rf_app do |app, notes, note, _|
      rf_select_line!(app, 1)
      app.spec_rf_action!("cut")
      app.flush_body!
      # Another program appends to the note while the line is out.
      notes.set_body(note.id, notes.find(note.id).not_nil!.body + "\nfrom elsewhere")
      app.spec_rf_reload!
      app.spec_rf_outside_reload!
      app.spec_rf_body.text.should end_with("from elsewhere")
      app.spec_rf_body.move_to(RFPos.new(0, 0))
      app.spec_rf_action!("paste")
      rf_remark_line(app, notes, note).should eq("second line, remarked")
    end
  end

  it "stays on the original when the line is copied and pasted (AC 4)" do
    with_rf_app do |app, notes, note, line|
      rf_select_line!(app, 1)
      app.spec_rf_action!("copy")
      app.spec_rf_body.move_to(RFPos.new(3, 0))
      app.spec_rf_action!("paste")
      body = app.spec_rf_body
      body.text.should eq("first line\nsecond line, remarked\nthird line\nsecond line, remarked\nfourth line")
      rf_remark_line(app, notes, note).should eq("second line, remarked")
      body.line_id(1).should eq(line)
      body.line_id(3).should_not eq(line)
      app.spec_rf_remarks.should eq({line => 1})
    end
  end

  it "mints nothing and keeps the remark for Enter then Backspace at the line's start (AC 5)" do
    with_rf_app do |app, notes, note, line|
      ids = app.spec_rf_body.line_ids
      app.spec_rf_body.move_to(RFPos.new(1, 0))
      app.spec_rf_body.insert_newline
      app.spec_rf_body.delete_backward
      app.spec_rf_body.line_ids.should eq(ids)
      rf_remark_line(app, notes, note).should eq("second line, remarked")
      app.spec_rf_body.line_id(1).should eq(line)
    end
  end

  it "goes back where it was on undo of each of these (AC 6)" do
    with_rf_app do |app, notes, note, line|
      body = app.spec_rf_body
      body.move_to(RFPos.new(1, 0))
      body.insert_newline
      app.spec_rf_action!("editor-undo")
      body.text.should eq(RF_BODY)
      body.line_id(1).should eq(line)
      rf_select_line!(app, 1)
      app.spec_rf_action!("cut")
      body.move_to(RFPos.new(2, 0))
      app.spec_rf_action!("paste")
      app.spec_rf_action!("editor-undo")
      app.spec_rf_action!("editor-undo")
      body.text.should eq(RF_BODY)
      rf_remark_line(app, notes, note).should eq("second line, remarked")
      body.line_id(1).should eq(line)
    end
  end
end
