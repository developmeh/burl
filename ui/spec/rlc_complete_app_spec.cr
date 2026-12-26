require "./spec_helper"
require "./support/app_helpers"

# Plan 430 RLC (REVIEW 2127, Paul 2026-12-04). In a recipe note whose own
# Archive both shadows the public verb note of that name, the step list
# offers the note's own verb first, lists the public one dimmed, and
# nothing inserts it: not Enter, not Tab, not a click. Each `rlc_` helper
# is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def rlc_step(step : String) : Nil
    run_script(step)
  end

  def rlc_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def rlc_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # The caret put after `col` on 0-based `row`, and the completer synced
  # as a frame's end would.
  def rlc_caret!(row : Int32, col : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
    sync_recipe_complete!
  end

  def rlc_offers : Array({Int32?, Bool, String})
    @rc_offers.map { |o| {o.local_line, o.shadowed, o.signature.pattern} }
  end

  def rlc_selected : Int32
    @rc_selected
  end

  def rlc_line(row : Int32) : String
    @body_editor.line(row)
  end

  def rlc_select_row!(index : Int32) : Nil
    @rc_selected = index
  end
end

private RLC_BODY = "Recipe: Tidy the inbox\n  Archive [[Old]]\n  Arch\n\n" \
                   "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

private RLC_PUBLIC = "Verb: Archive both {a: note} and {b: note}\n  Doc: Public.\n  a: x\n  b: y\n  Archive a"

private def rlc_app(db) : Burl::UI::App
  notes = Burl::Notes.new(db.db)
  above = notes.create(nil, "Above")
  notes.create(nil, "Tidy the inbox", RLC_BODY, format: "recipe")
  verbs = notes.create(nil, "Verbs")
  notes.create(verbs.id, "Archive both", RLC_PUBLIC, format: "recipe")
  notes.create(nil, "Old")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.rlc_window!
  app.rlc_select!(above.id)
  app
end

describe "RLC: the step list and a note's own verbs" do
  # Predicted: seven rows -- the note's own verb (line 5), the public one
  # shadowed, the built-in Archive, Make rich text note (RL8 unit 6), burl's
  # own Move tasks from by its form with matching (unit 6, second half), Find
  # note linking to, whose Doc line says "archived" too (note 3044), then
  # Notes of, whose Doc line says "archived" (RL8 unit 5c) -- with the
  # first selected.
  it "lists the note's own verb first and the shadowed public one dimmed under it" do
    with_test_db do |db|
      app = rlc_app(db)
      ["down", "edit-body"].each { |s| app.rlc_step(s) }
      app.rlc_caret!(2, 6)
      app.recipe_complete_open?.should be_true
      app.rlc_offers.should eq [
        {5, false, "Archive both {a: note} and {b: note}"},
        {nil, true, "Archive both {a: note} and {b: note}"},
        {nil, false, "Archive {id: note}"},
        {nil, false, "Make rich text note {title: text} under {parent: note}"},
        {nil, false, "Move tasks from {from: note} matching {q: text} to {to: note}"},
        {nil, false, "Find note linking to {to: note}"},
        {nil, false, "Notes of {x: note}"},
      ]
      app.rlc_selected.should eq 0
    end
  end

  # Predicted: Down from row 0 lands on row 2, the built-in, and Up comes
  # back to row 0; neither ever stops on row 1.
  it "steps Up and Down over the shadowed row" do
    with_test_db do |db|
      app = rlc_app(db)
      ["down", "edit-body"].each { |s| app.rlc_step(s) }
      app.rlc_caret!(2, 6)
      app.rlc_step("recipe-complete-down")
      app.rlc_selected.should eq 2
      app.rlc_step("recipe-complete-up")
      app.rlc_selected.should eq 0
    end
  end

  # Predicted: with the shadowed row selected by force, Enter and Tab write
  # nothing, and a click on it neither selects nor inserts; line 3 still
  # reads "  Arch" after all three.
  it "never inserts the shadowed row by Enter, Tab or a click" do
    with_test_db do |db|
      app = rlc_app(db)
      ["down", "edit-body"].each { |s| app.rlc_step(s) }
      app.rlc_caret!(2, 6)
      app.rlc_select_row!(1)
      app.rlc_step("recipe-complete-accept")
      app.rlc_line(2).should eq "  Arch"
      app.rlc_step("recipe-complete-tab")
      app.rlc_line(2).should eq "  Arch"
      app.rlc_select_row!(0)
      app.recipe_click_row!(1)
      app.rlc_selected.should eq 0
      app.rlc_line(2).should eq "  Arch"
    end
  end

  # Predicted: the control. Enter on the note's own verb writes its words
  # up to the first slot, as a verb note's would.
  it "inserts the note's own verb's words on Enter" do
    with_test_db do |db|
      app = rlc_app(db)
      ["down", "edit-body"].each { |s| app.rlc_step(s) }
      app.rlc_caret!(2, 6)
      app.rlc_step("recipe-complete-accept")
      app.rlc_line(2).should start_with "  Archive both "
    end
  end
end
