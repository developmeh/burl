require "./spec_helper"
require "../src/burl_ui/*"

# BUG BELLCARET (plan 285, note 1494; Paul, 2026-11-18: "when i click a
# question from the bell the caret should move to that quetion in thate
# note"). A Questions row click lands where a search result or an Updates
# row for the question does (`#open_results_question!`, plan 369's Q6,
# ruling (B)): the reading view, the reading caret on the heading. The line
# is found by stable id as the note is at the click.
#
# The bell lists only open questions in live notes (`Bell#open_questions`,
# `WHERE n.archived = 0`), so an answered question, an archived note, a
# moved line and a gone line all reach a click the same way: as a row
# counted before the note changed under it. Each example counts first,
# changes the note, then clicks. A file another process holds is the
# read-only case that is live at the count; its render scenario is
# `bellcaret-held`.
#
# What a frame draws -- the scroll that brings the caret into view, the
# caret itself, the footer's words -- is in the render scenarios
# `bellcaret-*`; this file holds what the click decides. Helpers are
# prefixed, since every ui spec shares one binary.
class Burl::UI::App
  def bc_refresh! : Nil
    refresh_seen!
  end

  # What the app does when another process writes the note (the
  # `replace_items` re-read in `app.cr`): the tree's snapshot of each note
  # is taken again. Without it the click reads the note as it was at the
  # count, and the example tests a world the app never sees.
  def bc_external_write_seen! : Nil
    @tree.replace_items(@notes.all)
  end

  def bc_click_question_row!(note_id : Int64) : Nil
    @bell_tab = BellFace::Tab::Questions
    open_bell_row!(note_id)
  end

  def bc_follow!(url : String) : Bool
    follow_burl_link!(url)
  end

  def bc_asking : Array(Burl::Bell::Asking)
    @bell.not_nil!.asking
  end

  def bc_mode : Mode
    @mode
  end

  def bc_note_id : Int64?
    @body_note_id
  end

  def bc_tint : {Int64?, String}?
    @asked_tint
  end

  # The reading caret's source line, or nil for none.
  def bc_read_caret_row : Int32?
    read_caret.try { |offset| body_pos_of(offset).row }
  end

  def bc_read_focus? : Bool
    read_focus?
  end

  def bc_status : String?
    @link_status
  end

  def bc_scroll : Int32
    @body_scroll.offset
  end

  # A named action, as a key or a script step runs it.
  def bc_action!(name : String) : Nil
    @actions[name].call
  end

  # What `run_script` runs between steps, and what a selection change runs.
  def bc_sync! : Nil
    sync_body_to_selection!
  end

  def bc_editor_row : Int32
    @body_editor.cursor.row
  end

  def bc_buffer_line(row : Int32) : String
    @body_editor.line(row)
  end

  # A line typed at the top of the open editor, not flushed.
  def bc_type_line_at_top! : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 0))
    @body_editor.insert_newline
  end

  def bc_caret_to_last_line! : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(@body_editor.line_count - 1, 0))
  end
end

private BC_FILLER = 60

# A note whose question heading is line `BC_FILLER + 1` (0-based), far
# below the fold of any window, after a heading and filler lines.
private def bc_long_body : String
  lines = ["# Long note"] + (1..BC_FILLER).map { |i| "- Filler line #{i}." }
  lines += ["## Ship below the fold? {single}", "", "- [ ] Yes", "- [ ] No"]
  lines.join('\n')
end

private def bc_heading_row(notes : Burl::Notes, id : Int64, text : String) : Int32
  notes.blocks.of(id).index! { |b| b.text == text }
end

private def bc_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Other", body: "Nothing asked here.")
        long = notes.create(nil, "Long", body: bc_long_body)
        db.save
        app = Burl::UI::App.new(notes, db)
        app.bc_refresh!
        # The fixture fired: the bell counted the question, and its row
        # carries the heading's id.
        row = app.bc_asking.find! { |r| r.note_id == long.id }
        row.line_id.should_not be_nil
        yield app, notes, long.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

BC_HEADING = "## Ship below the fold? {single}"

# Where every question landing puts you (plan 369's Q6, ruling (B)): the
# reading view, the reading caret on the heading with the keys, and the
# heading tinted.
private def bc_landed_on_heading(app, notes : Burl::Notes, id : Int64) : Nil
  heading = notes.blocks.of(id).find! { |b| b.text == BC_HEADING }
  app.bc_mode.should eq Burl::UI::App::Mode::Tree
  app.bc_read_caret_row.should eq bc_heading_row(notes, id, BC_HEADING)
  app.bc_read_focus?.should be_true
  app.bc_tint.should eq({id, heading.stable_id})
end

describe "BELLCARET: a bell question row puts the caret on its question" do
  it "opens the note in the reading view with the reading caret on the heading, scrolled down to it" do
    bc_app do |app, notes, id|
      app.bc_click_question_row!(id)
      app.bc_note_id.should eq id
      bc_landed_on_heading(app, notes, id)
      # Below the fold: the heading is line 61, so the view had to move.
      bc_heading_row(notes, id, BC_HEADING).should eq BC_FILLER + 1
      app.bc_scroll.should be > 0
      app.bc_status.should be_nil
    end
  end

  it "lands on the heading of a question answered after the bell counted it" do
    bc_app do |app, notes, id|
      lines = notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text == "- [ ] Yes" ? "- [x] Yes" : b.text} }
      notes.set_body_lines(id, lines)
      app.bc_external_write_seen!
      notes.find(id).not_nil!.body.should contain("- [x] Yes") # the fixture fired
      app.bc_click_question_row!(id)
      bc_landed_on_heading(app, notes, id)
    end
  end

  it "follows the heading by its id when the line moved within the note" do
    bc_app do |app, notes, id|
      blocks = notes.blocks.of(id)
      heading = blocks.find! { |b| b.text == BC_HEADING }
      rest = blocks.reject { |b| b.stable_id == heading.stable_id }
      # The heading moved up to line 2, its id kept.
      moved = [rest[0], heading] + rest[1..]
      notes.set_body_lines(id, moved.map { |b| {b.stable_id.as(String?), b.text} })
      app.bc_external_write_seen!
      bc_heading_row(notes, id, BC_HEADING).should eq 1 # the fixture fired
      app.bc_click_question_row!(id)
      bc_landed_on_heading(app, notes, id)
    end
  end

  it "opens a note archived since the count read-only, with the reading caret on the heading" do
    bc_app do |app, notes, id|
      notes.set_archived(id, true)
      app.bc_external_write_seen!
      app.bc_click_question_row!(id)
      app.bc_note_id.should eq id
      bc_landed_on_heading(app, notes, id)
    end
  end

  it "opens the note at the top and says so when the question's line is gone" do
    bc_app do |app, notes, id|
      kept = notes.blocks.of(id).reject { |b| b.text == BC_HEADING }
      notes.set_body_lines(id, kept.map { |b| {b.stable_id.as(String?), b.text} })
      app.bc_external_write_seen!
      notes.find(id).not_nil!.body.should_not contain(BC_HEADING) # the fixture fired
      app.bc_click_question_row!(id)
      app.bc_note_id.should eq id
      app.bc_mode.should_not eq Burl::UI::App::Mode::EditBody
      app.bc_read_caret_row.should be_nil
      app.bc_scroll.should eq 0
      app.bc_status.should eq Burl::UI::App::LINE_GONE
    end
  end
end

describe "BELLCARET's ruling (A): a burl:// line link shares the bell's landing" do
  it "puts the reading caret on the line in an archived note" do
    bc_app do |app, notes, id|
      notes.set_archived(id, true)
      app.bc_external_write_seen!
      note = notes.find(id).not_nil!
      line_id = notes.blocks.of(id).find! { |b| b.text == BC_HEADING }.stable_id
      app.bc_follow!("burl://note/#{note.stable_id}##{line_id}").should be_true
      app.bc_mode.should_not eq Burl::UI::App::Mode::EditBody
      app.bc_read_caret_row.should eq bc_heading_row(notes, id, BC_HEADING)
    end
  end

  it "says so when the link's line is gone, and says nothing for a note-level link" do
    bc_app do |app, notes, id|
      note = notes.find(id).not_nil!
      app.bc_follow!("burl://note/#{note.stable_id}#0000000000000000000000000000dead").should be_true
      app.bc_status.should eq Burl::UI::App::LINE_GONE
      app.bc_scroll.should eq 0
    end
    bc_app do |app, notes, id|
      app.bc_follow!("burl://note/#{notes.find(id).not_nil!.stable_id}").should be_true
      app.bc_status.should be_nil
    end
  end
end

describe "BELLCARET, burl-support's break pass on b60976a1" do
  # B2: the heading is found in the buffer, which a line typed above it and
  # not yet flushed puts one below its stored row.
  it "lands on the heading of the note being edited, with an unflushed line typed above it" do
    bc_app do |app, notes, id|
      app.bc_follow!("burl://note/#{notes.find(id).not_nil!.stable_id}")
      app.bc_action!("edit-body")
      app.bc_mode.should eq Burl::UI::App::Mode::EditBody
      app.bc_type_line_at_top!
      stored = bc_heading_row(notes, id, BC_HEADING)
      app.bc_buffer_line(stored + 1).should eq BC_HEADING # the fixture fired: not flushed
      app.bc_click_question_row!(id)
      app.bc_read_caret_row.should eq stored + 1
      app.bc_buffer_line(app.bc_read_caret_row.not_nil!).should eq BC_HEADING
    end
  end

  # B1, read and found closed: Enter on the reading caret asks for the
  # editor, and the refusal every door shares (`#sync_body_to_selection!`
  # here, as between script steps; the end of `#update` for a real key)
  # takes it back, so a typed key reaches nothing.
  it "does not open an archived note for editing from the reading caret it lands on" do
    bc_app do |app, notes, id|
      notes.set_archived(id, true)
      app.bc_external_write_seen!
      app.bc_click_question_row!(id)
      app.bc_read_caret_row.should_not be_nil # the fixture fired: the caret has the keys
      app.bc_action!("read-edit")
      app.bc_sync!
      app.bc_mode.should eq Burl::UI::App::Mode::Tree
      app.type_char('Z')
      app.bc_buffer_line(bc_heading_row(notes, id, BC_HEADING)).should eq BC_HEADING
    end
  end

  # The gone-line notice in the editor: the caret goes to the top too, or
  # the draw's follow scrolls back to it.
  it "puts the editor's caret at the top when a followed line is gone in the note being edited" do
    bc_app do |app, notes, id|
      sid = notes.find(id).not_nil!.stable_id
      app.bc_follow!("burl://note/#{sid}")
      app.bc_action!("edit-body")
      app.bc_caret_to_last_line!
      app.bc_editor_row.should be > 0 # the fixture fired
      app.bc_follow!("burl://note/#{sid}#0000000000000000000000000000dead").should be_true
      app.bc_status.should eq Burl::UI::App::LINE_GONE
      app.bc_editor_row.should eq 0
    end
  end
end
