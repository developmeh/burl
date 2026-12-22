require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 430, RL9a (slice 2478; Paul, 2026-12-21, REVIEW 2792): a recipe step's
# table name is pinned to its heading's line id when the recipe is saved,
# and the editor hides the id as it hides a link's (Q3); a step
# in a note's own fence is linted again once its table is saved. Helpers
# are prefixed `r9_`, because every UI spec file shares one binary.
class Burl::UI::App
  def r9_select!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def r9_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def r9_flush! : Nil
    flush_body!
  end

  def r9_buffer : String
    @body_editor.text
  end

  # Row `row` of the buffer as `text`, as an edit of that line would.
  def r9_set_line!(row : Int32, text : String) : Nil
    @body_editor.replace_line(row, text)
    @body_autosaver.edited
  end

  # A click that lands on column `col` of row `row`, then the keys: the
  # caret kept out of hidden ids as `#position_body_cursor` keeps it.
  def r9_click!(row : Int32, col : Int32) : Nil
    @body_editor.move_to(atomic_pos(RaylibWidgets::TextEditor::Pos.new(row, col), nil))
  end

  def r9_type!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  # An arrow key, with the frame's correction after it.
  def r9_arrow!(by : Int32) : Nil
    before = @body_editor.cursors.map(&.cursor)
    at = @body_editor.cursor
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(at.row, at.col + by))
    snap_caret_out_of_link!(before)
  end

  # Every mark of the text as it is now, the caret's line included.
  # The problems, without the gray notes: a step here may set a name that
  # nothing reads.
  def r9_marks : Array(String)
    refresh_recipe_lint!
    @recipe_lint_all.values.flatten.reject(&.info).map(&.message)
  end

  def r9_col : Int32
    @body_editor.cursor.col
  end

  # Text added at the end of the buffer, as typing there would.
  def r9_append!(text : String) : Nil
    last = @body_editor.line_count - 1
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, @body_editor.line(last).size))
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end
end

private R9_LOG = "## Filed calls\n| Task | Date |\n|---|---|\n| Call the bank | 2026-12-08 |\n\n" \
                 "## Empty\nNothing yet."

describe "RL9a: a table's id hidden in a step (REVIEW 2792 Q3)" do
  id = "0123456789abcdef0123456789abcdef"

  # Predicted: a pinned table name's id is a hidden run, as a bound link's
  # is, from its `::` to the end of the id.
  it "hides the id of a pinned table name" do
    line = %(  Find table named "Filed calls::#{id}" in [[Calls log]] as filed)
    runs = Burl::UI::BodyDisplay.runs(line)
    runs.size.should eq 1
    at, size = runs[0]
    line[at, size].should eq "::#{id}"
  end

  # Predicted: with a bound link on the line too, both ids are hidden, in
  # order; an unpinned name and a quote that is no table name hide nothing.
  it "hides a link's and a table name's ids together, and nothing unpinned" do
    line = %(  Find table named "Filed::#{id}" in [[Calls log::#{id}]] as filed)
    Burl::UI::BodyDisplay.runs(line).map { |(at, size)| line[at, size] }.should eq ["::#{id}", "::#{id}"]
    Burl::UI::BodyDisplay.runs(%(  Find table named "Filed calls" in [[Calls log]] as f)).should be_empty
    # An id this burl does not know, before the heading's, is hidden too.
    two = %(  Find table named "Filed::#{id}::#{id}" in [[Calls log]] as f)
    Burl::UI::BodyDisplay.runs(two).map { |(at, size)| two[at, size] }.should eq ["::#{id}::#{id}"]
    Burl::UI::BodyDisplay.runs(%(  Rename [[Calls log]] to "Filed::#{id}")).should be_empty
  end
end

describe "RL9a: a recipe's table name pinned when it is saved" do
  # Predicted: saving the recipe in the editor writes the heading's id into
  # the step and into the buffer, so the two agree, and the line as drawn
  # is as typed.
  it "pins the name on save, in the store and the buffer alike" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Calls log", format: "markdown", body: R9_LOG)
      recipe = notes.create(nil, "Calls this week", format: "recipe", body: "Recipe: Calls this week")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.r9_window!
      app.r9_select!(recipe.id)
      app.run_script("edit-body")
      app.r9_append!(%(\n  Find table named "Filed calls" in [[Calls log]] as filed))
      app.r9_flush!
      heading = notes.blocks.of(log.id).find!(&.text.== "## Filed calls").stable_id
      stored = notes.find(recipe.id).not_nil!.body
      stored.should contain %(table named "Filed calls::#{heading}")
      app.r9_buffer.should eq stored
    end
  end
end

describe "RL9a: pinning a table name is no undo step (REVIEW 2792 Q3)" do
  # Predicted: type a step, save, press Ctrl+Z once: the typed step is gone,
  # id and all, and the next save puts nothing back.
  it "undoes the typed step with one undo after the save that pinned it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Calls log", format: "markdown", body: R9_LOG)
      recipe = notes.create(nil, "Calls this week", format: "recipe", body: "Recipe: Calls this week")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.r9_window!
      app.r9_select!(recipe.id)
      app.run_script("edit-body")
      app.r9_append!(%(\n  Find table named "Filed calls" in [[Calls log]] as filed))
      app.r9_flush!
      app.r9_buffer.should contain "::"
      app.run_script("editor-undo")
      app.r9_buffer.should eq "Recipe: Calls this week"
      app.r9_flush!
      notes.find(recipe.id).not_nil!.body.should eq "Recipe: Calls this week"
    end
  end
end

# The app on a recipe pinned to Filed calls, in the editor; yields the app,
# the notes, the recipe, the id, and the column its `::` starts at on row 1.
private def r9_editing(&) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    log = notes.create(nil, "Calls log", format: "markdown", body: R9_LOG)
    heading = notes.blocks.of(log.id).first.stable_id
    recipe = notes.create(nil, "Calls this week", format: "recipe",
      body: %(Recipe: Calls this week\n  Find table named "Filed calls::#{heading}" in [[Calls log]] as filed))
    db.save
    app = Burl::UI::App.new(notes, db)
    app.r9_window!
    app.r9_select!(recipe.id)
    app.run_script("edit-body")
    at = app.r9_buffer.lines[1].index!("::#{heading}\"")
    yield app, notes, recipe, heading, at
  end
end

describe "RL9a: a pinned table name edited in the step (plan 430, for 1.85)" do
  # Predicted: a click at the end of the name lands before the hidden id,
  # not after it, so what is typed joins the name and the id stays hidden.
  # Saved, the name finds no heading and the id is gone.
  it "types at the end of the name, before the hidden id" do
    r9_editing do |app, notes, recipe, id, at|
      app.r9_click!(1, at + 34)
      app.r9_col.should eq at
      app.r9_type!("s")
      line = app.r9_buffer.lines[1]
      line.should contain %("Filed callss::#{id}")
      Burl::UI::BodyDisplay.visible(line, Burl::UI::BodyDisplay.runs(line)).should contain %("Filed callss" in)
      app.r9_flush!
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Filed callss" in [[Calls log)
      app.r9_buffer.should eq notes.find(recipe.id).not_nil!.body
    end
  end

  # Predicted: Backspace at the end of the name takes its last letter, and
  # typing it again gives the name its id back on the save.
  it "takes a letter of the name with Backspace, never of the id" do
    r9_editing do |app, notes, recipe, id, at|
      app.r9_click!(1, at + 34)
      app.run_script("editor-delete-backward")
      app.r9_buffer.lines[1].should contain %("Filed call::#{id}")
      app.r9_flush!
      app.r9_buffer.lines[1].should contain %("Filed call" in)
      app.r9_type!("s")
      app.r9_flush!
      notes.find(recipe.id).not_nil!.body.should contain %(table named "Filed calls::#{id}")
    end
  end

  # Predicted: Right from the end of the name passes the id and the quote
  # in one press, Left from there comes back in one, and Backspace behind
  # the quote takes the id with it, so none is left on screen.
  it "passes the id with an arrow, and takes it with its closing quote" do
    r9_editing do |app, _, _, _, at|
      app.r9_click!(1, at)
      app.r9_arrow!(1)
      app.r9_col.should eq at + 35
      app.r9_arrow!(-1)
      app.r9_col.should eq at
      app.r9_arrow!(1)
      app.run_script("editor-delete-backward")
      app.r9_buffer.lines[1].should contain %(table named "Filed calls in [[Calls log]] as filed)
    end
  end
end

describe "RL9: a step in a note's own fence (plan 430, for 1.85)" do
  # Predicted: a table typed above a step that names it leaves the step
  # marked while the note is unsaved, since a table is looked up in the
  # saved note, and the save takes the mark away with nothing typed after.
  it "loses its mark when the note's own table is saved" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Calls log", format: "markdown",
        body: %(## Archive\n| Task | Date |\n|---|---|\n| x | y |\n\n```recipe\nFind table named "Filed calls" in [[Calls log]] as f\n```\n))
      db.save
      app = Burl::UI::App.new(notes, db)
      app.r9_window!
      app.r9_select!(log.id)
      app.run_script("edit-body")
      app.r9_marks.size.should eq 1
      app.r9_set_line!(0, "## Filed calls")
      app.r9_marks.size.should eq 1
      app.r9_flush!
      app.r9_marks.should be_empty
    end
  end
end

describe "RL9b: a renamed heading reaches the recipe it pins (slice 2478, AC 5a)" do
  # Predicted: renaming the Filed calls heading in Calls log's editor and
  # saving rewrites the pinned recipe; opening the recipe then shows the
  # new name in its buffer, with the id kept.
  it "shows the new name in the recipe's buffer after the heading is renamed and saved" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      log = notes.create(nil, "Calls log", format: "markdown", body: R9_LOG)
      heading = notes.blocks.of(log.id).first.stable_id
      recipe = notes.create(nil, "Calls this week", format: "recipe",
        body: %(Recipe: Calls this week\n  Find table named "Filed calls::#{heading}" in [[Calls log]] as filed))
      db.save
      app = Burl::UI::App.new(notes, db)
      app.r9_window!
      app.r9_select!(log.id)
      app.run_script("edit-body")
      app.r9_set_line!(0, "## Calls filed")
      app.r9_flush!
      app.run_script("escape")
      app.r9_select!(recipe.id)
      app.r9_buffer.should contain %(table named "Calls filed::#{heading}")
    end
  end
end
