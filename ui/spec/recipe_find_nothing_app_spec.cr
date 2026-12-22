require "./spec_helper"
require "./support/app_helpers"

# Plan 430, slice NAMES (burl-coordinator, 2026-12-21): the gray note on a
# Find that finds nothing now, in the window. It comes from the pass that
# reads the names, and while a new pass is pending it stays, so that the
# lines below it do not move (burl-coordinator, 2026-12-22). Every `fz_` helper is this file's own.
class Burl::UI::App
  def fz_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def fz_pass! : Nil
    recipe_names_tick!(0.0)
    recipe_names_tick!(Burl::UI::NamePassClock::PAUSE)
    @jobs.drain
  end

  # The notes drawn under the lines, as {line, message}.
  def fz_said : Array({Int32, String})
    refresh_recipe_lint!
    recipe_lint_issues.select(&.info).map { |issue| {issue.line, issue.message} }
  end

  # One frame: the clock, then the rows under the lines as they are drawn.
  # A pass that has started lands on the frame after, when `land`.
  def fz_frame!(seconds : Float64, land = false) : Int32
    @jobs.drain if land
    recipe_names_tick!(seconds)
    refresh_recipe_lint!
    recipe_reason_row_count
  end

  def fz_edit!(text : String, row : Int32) : Nil
    run_script("edit-body") unless editing_body?
    @body_editor = RaylibWidgets::TextEditor.new(text)
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
  end
end

private FZ_BODY = "Recipe: R\n  Find task like \"Call *\" in [[Inbox]] as calls\n  Rename [[Plan]] to \"{today}\"\n  Count calls as n\n  Rename [[Plan]] to \"{n}\""
private FZ_SAID = [{2, "This finds nothing now."}]

private def fz_app(db : Burl::Database, body = FZ_BODY, format = "recipe") : {Burl::UI::App, Burl::Notes, Int64}
  notes = Burl::Notes.new(db.db)
  recipe = notes.create(nil, "R", body, format: format)
  inbox = notes.create(nil, "Inbox", "Buy stamps", format: "todotxt")
  notes.create(nil, "Plan")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.fz_load!(recipe.id)
  {app, notes, inbox.id}
end

describe "the note on a Find that finds nothing" do
  it "shows once the pass has read the text, and is no problem" do
    with_test_db do |db|
      app, _, _ = fz_app(db)
      app.fz_said.should be_empty
      app.fz_pass!
      app.fz_said.should eq FZ_SAID
      app.recipe_fixable_lines.should eq 0
    end
  end

  it "goes when the text changes, until the next pass" do
    with_test_db do |db|
      app, _, _ = fz_app(db)
      app.fz_pass!
      app.fz_edit!(FZ_BODY.sub("Call", "Buy"), 0)
      app.fz_said.should be_empty
      app.fz_pass!
      app.fz_said.should be_empty
      app.fz_edit!(FZ_BODY, 0)
      app.fz_pass!
      app.fz_said.should eq FZ_SAID
    end
  end

  # Another note now holds what the step looks for.
  it "stays when the notebook changes, until the pass answers" do
    with_test_db do |db|
      app, notes, inbox = fz_app(db)
      app.fz_pass!
      app.fz_said.should eq FZ_SAID
      notes.set_body(inbox, "Buy stamps\nCall Ana")
      db.save
      app.fz_said.should eq FZ_SAID
      app.fz_pass!
      app.fz_said.should be_empty
    end
  end

  # Predicted: one row at every frame, through each letter, each save of
  # the notebook and each pass, started or landed. A count of 0 on one
  # frame is every line below moving up and back.
  it "keeps the rows still while a person types below it" do
    with_test_db do |db|
      app, notes, _ = fz_app(db)
      app.fz_edit!(FZ_BODY, 4)
      app.fz_pass!
      other = notes.create(nil, "Other", "").id
      rows = [app.fz_frame!(0.0)]
      typed = ""
      "  Rename [[Plan]] to \"x\"".each_char_with_index do |char, k|
        typed += char
        app.fz_edit!("#{FZ_BODY}\n#{typed}", 5)
        rows << app.fz_frame!(0.1)
        if k % 5 == 4
          notes.set_body(other, typed)
          db.save
          rows << app.fz_frame!(0.1) << app.fz_frame!(0.3) << app.fz_frame!(0.4) << app.fz_frame!(0.1, land: true)
        end
      end
      rows.size.should be > 30
      rows.uniq.should eq [1]
    end
  end

  # The line being typed is marked once the caret leaves it, as every mark.
  it "is not said on the caret's line" do
    with_test_db do |db|
      app, _, _ = fz_app(db)
      app.fz_edit!(FZ_BODY, 1)
      app.fz_pass!
      app.fz_said.should be_empty
      app.fz_edit!(FZ_BODY, 2)
      app.fz_said.should eq FZ_SAID
    end
  end

  # One row holds both notes, this one first.
  it "stands before the note on an unused name" do
    with_test_db do |db|
      app, _, _ = fz_app(db, "Recipe: R\n  Find task like \"Call *\" in [[Inbox]] as calls\n  Rename [[Plan]] to \"x\"")
      app.fz_pass!
      app.fz_said.should eq FZ_SAID + [{2, "calls is never used"}]
      app.recipe_row_fixable?(1).should be_true
    end
  end
end
