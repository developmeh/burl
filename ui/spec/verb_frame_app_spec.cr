require "./spec_helper"
require "./support/app_helpers"

# A step's verb words are read once for a frame. Reading them joins and
# hashes the whole note, and the draw loop used to do that for every
# visible row of every markdown note being edited. Each `vf_` helper is
# this file's own.
class Burl::UI::App
  def vf_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # The text the kept answer was read from.
  def vf_read_from : UInt64?
    @recipe_kept.verb_reads_key.try(&.[1])
  end

  # The verb words of row `row`, cut from `verbs` as the draw loop does.
  def vf_verbs(row : Int32, verbs : Burl::UI::App::VerbRuns) : Array(String)
    line = @body_editor.line(row)
    wl = RaylibWidgets::TextEditor::WrappedLine.new(row, 0, line)
    overlay_verb_runs([{0, line.size, :plain}], wl, verbs)
      .select { |(_, _, kind)| kind == :verb }.map { |(from, to, _)| line[from...to] }
  end

  def vf_type!(text : String) : Nil
    @body_editor = RaylibWidgets::TextEditor.new(text)
  end
end

private VF_VERB = "Verb: Tidy {a: note}\n  Doc: Archives a note.\n  a: The note.\n  Archive a"
private VF_BODY = "Prose.\n\n```recipe\nTidy [[X]]\n```"

private def vf_app(db : Burl::Database) : Burl::UI::App
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "Week", VF_BODY, format: "markdown")
  notes.create(nil, "Tidy", VF_VERB, format: "recipe")
  notes.create(nil, "X")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.vf_load!(note.id)
  app
end

describe "the verb words of a frame" do
  it "are read once, and no row reads the note again" do
    with_test_db do |db|
      app = vf_app(db)
      app.run_script("edit-body")
      verbs = app.frame_verb_runs
      app.vf_verbs(3, verbs).should eq ["Tidy"]
      app.vf_verbs(0, verbs).should be_empty
      read = app.vf_read_from
      read.should_not be_nil
      app.vf_type!("#{VF_BODY}\nMore.")
      # A row drawn from the frame's answer leaves the new text unread.
      app.vf_verbs(3, verbs).should eq ["Tidy"]
      app.vf_read_from.should eq read
      # The next frame, and a click between two frames, both read it.
      app.frame_verb_runs
      app.vf_read_from.should_not eq read
    end
  end

  it "are the new text's at the next frame, and at a click before it" do
    with_test_db do |db|
      app = vf_app(db)
      app.run_script("edit-body")
      app.vf_verbs(3, app.frame_verb_runs).should eq ["Tidy"]
      app.vf_type!("Prose.\n```recipe\nTidy [[X]]\n```")
      app.verb_note_at(2, 0).should_not be_nil
      app.verb_note_at(3, 0).should be_nil
      app.vf_verbs(2, app.frame_verb_runs).should eq ["Tidy"]
    end
  end

  it "are none in the reading view of a markdown note" do
    with_test_db do |db|
      vf_app(db).frame_verb_runs.should be_empty
    end
  end
end
