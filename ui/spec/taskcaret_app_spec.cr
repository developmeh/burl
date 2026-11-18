require "./spec_helper"
require "../src/burl_ui/*"

# BUG TASKCARET (plan 285, note 1500; Paul, 2026-11-18: "the tasks item in
# a note should also carry the cursor to the first todo that needs
# attention when you click on the open lable or nubmer in the context like
# annotations do"). A click on the CONTEXT TASKS counts row's `N open`
# puts the caret on the first open task's line, scrolled to it, by the
# question landing's path (`#land_caret_on_line!`). A zero count is not a
# target. An ANNOTATIONS row click takes the same path now
# (burl-coordinator's ruled extension, 2026-11-18): it used to scroll only.
#
# The ANNOTATIONS row click goes through `#handle_context_click`, at a
# point read off the geometry the column draws from, as a press would. The
# TASKS target is measured text, which a headless spec cannot measure, so
# its examples drive the click's verb (`#go_to_first_open_task!`) after
# asserting the target is there, and the render scenarios taskcaret-*
# drive the real click. Helpers are
# prefixed, since every ui spec shares one binary.
class Burl::UI::App
  def tc_open!(url : String) : Nil
    follow_burl_link!(url)
    refresh_body_remarks!
  end

  def tc_click!(px : Int32, py : Int32) : Nil
    handle_context_click(px, py)
  end

  def tc_open_rect : {Int32, Int32, Int32, Int32}?
    tasks_open_rect
  end

  # Where the counts row is, whether or not it is a target.
  def tc_counts_row_y : Int32
    context_tasks_top + ROW_HEIGHT
  end

  def tc_tasks_click?(px : Int32, py : Int32) : Bool
    handle_tasks_open_click(px, py)
  end

  def tc_annotation_row_point(index : Int32) : {Int32, Int32}
    {@context_pane_x + CONTEXT_PAD + 4, context_annotations_top + ROW_HEIGHT * (index + 1) + ROW_HEIGHT // 2}
  end

  def tc_action!(name : String) : Nil
    @actions[name].call
  end

  def tc_mode : Mode
    @mode
  end

  def tc_read_caret_row : Int32?
    read_caret.try { |offset| body_pos_of(offset).row }
  end

  def tc_editor_row : Int32
    @body_editor.cursor.row
  end

  def tc_scroll : Int32
    @body_scroll.offset
  end

  def tc_status : String?
    @link_status
  end

  def tc_question_title(row : Int32) : String
    question_title_at(row)
  end
end

private def tc_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        yield db, notes
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def tc_launch(db, notes : Burl::Notes, note : Burl::Note) : Burl::UI::App
  db.save
  app = Burl::UI::App.new(notes, db)
  app.tc_open!("burl://note/#{note.stable_id}")
  app
end

# `N open` is a target (its rectangle is there), then the click's verb.
# The rectangle's width is measured text, 0 with no font loaded, so a
# headless spec cannot land a click on it: the render scenarios
# taskcaret-* drive the real `click:x:y`.
private def tc_click_open(app) : Nil
  app.tc_open_rect.should_not be_nil # the fixture fired: `N open` is a target
  app.go_to_first_open_task!
end

private def tc_row(notes : Burl::Notes, id : Int64, text : String) : Int32
  notes.blocks.of(id).index! { |b| b.text == text }
end

private TC_FILLER = (1..60).map { |i| "- Filler line #{i}." }

describe "TASKCARET: the TASKS count's `N open` goes to the first open task" do
  it "puts the reading caret on the first open task, below the fold, past a done one" do
    tc_app do |db, notes|
      body = (["# Tasks", "- [x] Already done"] + TC_FILLER + ["- [ ] First open", "- [ ] Second open"]).join('\n')
      note = notes.create(nil, "Tasks", body: body)
      app = tc_launch(db, notes, note)
      app.tc_read_caret_row.should be_nil # nothing placed yet
      tc_click_open(app)
      app.tc_mode.should eq Burl::UI::App::Mode::Tree
      app.tc_read_caret_row.should eq tc_row(notes, note.id, "- [ ] First open")
      app.tc_scroll.should be > 0
    end
  end

  it "lands on a nested open task when it is the first open one" do
    tc_app do |db, notes|
      body = ["# Nested", "- [x] Parent done", "  - [ ] Child open", "- [ ] Later open"].join('\n')
      note = notes.create(nil, "Nested", body: body)
      app = tc_launch(db, notes, note)
      tc_click_open(app)
      app.tc_read_caret_row.should eq tc_row(notes, note.id, "  - [ ] Child open")
    end
  end

  it "lands on the first open line of a todo.txt note" do
    tc_app do |db, notes|
      body = ["x 2026-11-01 Finished thing", "(A) Open thing +burl", "Another open thing"].join('\n')
      note = notes.create(nil, "Todo", body: body, format: "todotxt")
      app = tc_launch(db, notes, note)
      tc_click_open(app)
      app.tc_read_caret_row.should eq 1
    end
  end

  it "is not a target at a zero open count" do
    tc_app do |db, notes|
      body = ["# All done", "- [x] One", "- [x] Two"].join('\n')
      note = notes.create(nil, "All done", body: body)
      app = tc_launch(db, notes, note)
      app.tc_open_rect.should be_nil
      # Where `0 open` is drawn: the press is not this handler's.
      y = app.tc_counts_row_y + Burl::UI::App::ROW_HEIGHT // 2
      app.tc_tasks_click?(app.tc_open_rect.try(&.[0]) || 1100, y).should be_false
      app.tc_click!(1100, y)
      app.tc_read_caret_row.should be_nil
    end
  end

  it "moves the editor's caret when the note is being edited, and stays in the editor" do
    tc_app do |db, notes|
      body = (["# Tasks"] + TC_FILLER + ["- [ ] First open"]).join('\n')
      note = notes.create(nil, "Tasks", body: body)
      app = tc_launch(db, notes, note)
      app.tc_action!("edit-body")
      app.tc_mode.should eq Burl::UI::App::Mode::EditBody
      app.tc_editor_row.should eq 0 # the fixture fired
      tc_click_open(app)
      app.tc_mode.should eq Burl::UI::App::Mode::EditBody
      app.tc_editor_row.should eq tc_row(notes, note.id, "- [ ] First open")
    end
  end
end

describe "TASKCARET's extension: an ANNOTATIONS row puts the caret on its line" do
  it "puts the reading caret on the remarked line, where it used to scroll only" do
    tc_app do |db, notes|
      body = (["# Remarked"] + TC_FILLER + ["The remarked line."]).join('\n')
      note = notes.create(nil, "Remarked", body: body)
      line = notes.blocks.of(note.id).find! { |b| b.text == "The remarked line." }
      notes.annotate(note.id, line.stable_id, "Look here.")
      app = tc_launch(db, notes, note)
      x, y = app.tc_annotation_row_point(0)
      app.tc_click!(x, y)
      app.tc_read_caret_row.should eq tc_row(notes, note.id, "The remarked line.")
      app.tc_scroll.should be > 0
    end
  end
end

# burl-coordinator, 2026-11-18, one rule with NEXTACTION: where the view
# cannot show the caret's target, the footer names it
# (`#announce_unseen_target`, app_unseen_target.cr).
describe "TASKCARET: a target the view cannot show is named in the footer" do
  it "names the first open task in a todo.txt calendar, which draws no reading caret" do
    tc_app do |db, notes|
      body = ["x 2026-11-01 Finished thing", "(A) Open thing +burl due:2026-08-24", "Another open thing"].join('\n')
      note = notes.create(nil, "Todo", body: body, format: "todotxt")
      app = tc_launch(db, notes, note)
      app.tc_action!("set-view-calendar")
      tc_click_open(app)
      status = app.tc_status
      status.should_not be_nil
      status.not_nil!.should start_with("open item on line 2: ")
      status.not_nil!.should contain("Open thing")
    end
  end

  it "says nothing when the reading view shows the task" do
    tc_app do |db, notes|
      body = ["# Nested", "- [x] Parent done", "- [ ] Open one"].join('\n')
      note = notes.create(nil, "Shown", body: body)
      app = tc_launch(db, notes, note)
      tc_click_open(app)
      app.tc_read_caret_row.should eq 2 # the fixture fired: it landed
      app.tc_status.should be_nil
    end
  end
end

# burl-support's re-read of 9bdc48ae: the footer names a question by the
# title BurlMd parses, so a closed question's `{single stale}` marker does
# not reach the footer.
describe "TASKCARET: a question named in the footer is named by its parsed title" do
  it "drops the kind and its state from the heading" do
    tc_app do |db, notes|
      body = ["# Asks", "## Old one? {single stale}", "", "- [ ] Yes", "- [ ] No"].join('\n')
      note = notes.create(nil, "Asks", body: body)
      app = tc_launch(db, notes, note)
      app.tc_question_title(1).should eq "Old one?"
    end
  end
end
