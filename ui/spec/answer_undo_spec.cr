require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 285, Q15 (REVIEW 1604 item 15, ruled): Ctrl+Z in the reading view
# takes back the last answer when it is the newest edit, and otherwise
# falls through to the tree's undo.
#
# Fit for which undo wins and what the body holds afterwards. Not fit for
# the frame; the scenario `answer_undo` draws the footer line.
class Burl::UI::App
  def spec_au_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
    structured_body_lines unless editing_body?
  end

  def spec_au_click!(index : Int32) : Nil
    @actions[App.todo_toggle_action(index)].call
  end

  def spec_au_undo! : Nil
    @actions["undo"].call
  end

  def spec_au_redo! : Nil
    @actions["redo"].call
  end

  def spec_au_body : String
    body_text
  end

  def spec_au_type_into_body!(ch : Char) : Nil
    @body_editor.insert_char(ch)
  end

  def spec_au_create_child!(parent : Int64, title : String) : Nil
    @ctl.create_child_of(parent, title)
  end

  def spec_au_status : String?
    @link_status
  end
end

private ASKED = "## Pick one {single}\n\n- [ ] Yes\n- [ ] No"
private YES   = "## Pick one {single}\n\n- [x] Yes\n- [ ] No"

private def with_answer_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "questions", ASKED)
        app = Burl::UI::App.new(notes, db)
        app.spec_au_select!(note.id)
        app.spec_au_body.should eq ASKED
        yield app, notes, note.id
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "Ctrl+Z after answering a question in the reading view (plan 285, Q15)" do
  it "puts the question back as it was, in the app and in the note" do
    with_answer_app do |app, notes, id|
      app.spec_au_click!(0)
      app.spec_au_body.should eq YES
      app.spec_au_undo!
      app.spec_au_body.should eq ASKED
      app.spec_au_status.should eq "answer undone"
      notes.find(id).not_nil!.body.should eq ASKED
    end
  end

  # An undone answer has no redo: a second Ctrl+Z finds nothing to take
  # back, rather than answering again.
  it "does not answer again on a second Ctrl+Z" do
    with_answer_app do |app, _, _|
      app.spec_au_click!(0)
      app.spec_au_undo!
      app.spec_au_undo!
      app.spec_au_body.should eq ASKED
      app.spec_au_status.should eq "nothing to undo"
    end
  end

  # A tree verb after the answer is the newest edit, so Ctrl+Z takes it
  # back and leaves the answer alone.
  it "undoes a later tree edit and leaves the answer" do
    with_answer_app do |app, notes, id|
      app.spec_au_click!(0)
      app.spec_au_create_child!(id, "child")
      notes.all.size.should eq 2
      app.spec_au_undo!
      notes.all.size.should eq 1
      app.spec_au_body.should eq YES
      app.spec_au_status.should_not eq "answer undone"
    end
  end

  # A typed edit after the answer makes it no longer the newest edit.
  it "does nothing to the answer once the body was typed into" do
    with_answer_app do |app, _, _|
      app.spec_au_click!(0)
      app.spec_au_type_into_body!('z')
      typed = app.spec_au_body
      typed.should_not eq YES
      app.spec_au_undo!
      app.spec_au_body.should eq typed
      app.spec_au_status.should_not eq "answer undone"
    end
  end

  # Paul, REVIEW 1797: "Yes, Ctrl+Shift+Z redoes it."
  it "puts an undone answer back on Ctrl+Shift+Z, and Ctrl+Z takes it back again" do
    with_answer_app do |app, notes, id|
      app.spec_au_click!(0)
      app.spec_au_undo!
      app.spec_au_body.should eq ASKED
      app.spec_au_redo!
      app.spec_au_body.should eq YES
      app.spec_au_status.should eq "answer redone"
      notes.find(id).not_nil!.body.should eq YES
      app.spec_au_undo!
      app.spec_au_body.should eq ASKED
    end
  end

  # A tree edit after the undo is newer: Ctrl+Shift+Z is the tree's redo
  # (which has nothing to redo here) and the answer stays undone.
  it "leaves the answer undone when a tree edit came after the undo" do
    with_answer_app do |app, notes, id|
      app.spec_au_click!(0)
      app.spec_au_undo!
      app.spec_au_create_child!(id, "child")
      app.spec_au_redo!
      app.spec_au_body.should eq ASKED
      app.spec_au_status.should_not eq "answer redone"
      notes.all.size.should eq 2
    end
  end

  # The absence control: with no answer given, Ctrl+Z says nothing to undo.
  it "says nothing to undo when nothing was answered" do
    with_answer_app do |app, _, _|
      app.spec_au_undo!
      app.spec_au_body.should eq ASKED
      app.spec_au_status.should eq "nothing to undo"
    end
  end
end
