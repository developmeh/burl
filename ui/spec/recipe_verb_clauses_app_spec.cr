require "./spec_helper"
require "./support/app_helpers"

# Plan 430, the VERB bar's clause picker (Paul, 2026-12-11, REVIEW 2468
# item 9: "The clause picker as drawn in 01-06"; frames clause-picker-00
# to -06 on plan 430), asked of the app directly. Every `vc_` helper is
# this file's own: every ui spec compiles into one binary. Each example's
# comment says what was predicted before it first ran.
class Burl::UI::App
  def vc_load!(id : Int64) : Nil
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def vc_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def vc_values : Array(String)
    recipe_verb_value_lines(recipe_run_state.not_nil!).map(&.[0])
  end

  def vc_sights : Array(String)
    recipe_verb_sight_lines(recipe_run_state.not_nil!).map(&.[1])
  end

  def vc_type(text : String) : Nil
    text.each_char { |ch| type_char(ch) }
  end

  # The middle of clause row `i`, as the panel lays it out.
  def vc_clause_row(i : Int32) : {Int32, Int32}
    x, y, w, h = recipe_verb_clause_boxes(recipe_verb_panel_y.not_nil!)[i]
    {x + w // 2, y + h // 2}
  end

  def vc_clause_rows_bottom : Int32
    _, y, _, h = recipe_verb_clause_boxes(recipe_verb_panel_y.not_nil!).last
    y + h
  end

  def vc_field_top(name : String) : Int32
    recipe_verb_field_boxes.find { |b| b[0] == name }.not_nil![2]
  end
end

# Two clauses of Tidy, told apart by the kind of x: a note is archived, a
# text names what Y is renamed to.
private VC_TWO = "Verb: Tidy {x: note}\n  Doc: Archives a note.\n  x: The note.\n  Archive x\n\n" \
                 "Verb: Tidy {x: text}\n  Doc: Renames Y.\n  x: The new title.\n  Rename [[Y]] to x"

private VC_ONE = "Verb: Archive it {a: note}\n  Doc: Archives a note.\n  a: The note.\n  Archive a"

private def vc_app(db : Burl::Database, notes : Burl::Notes, body : String) : Burl::UI::App
  verb = notes.create(nil, "Verb", body, format: "recipe")
  {"X", "Y"}.each { |title| notes.create(nil, title) }
  db.save
  app = Burl::UI::App.new(notes, db)
  app.vc_window!
  app.vc_load!(verb.id)
  app
end

private VC_FOOT = "Nothing is written. To run it, call it from a recipe."

describe "Plan 430, the VERB bar's clause picker" do
  # Predicted: a verb with one clause shows no CLAUSES list, and VALUES
  # asks for its slot at once, as before this change (frame 05).
  it "shows no list for a verb with one clause" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vc_app(db, notes, VC_ONE)
      app.recipe_verb_preview!
      app.recipe_verb_picker?.should be_false
      app.recipe_verb_clauses_h.should eq(0)
      app.vc_values.should eq(["VALUES", "a  note  "])
      app.vc_sights.should eq(["line 4   Archive", "needs a value for a", VC_FOOT])
    end
  end

  # Predicted: two clauses, none picked: the list, each row labeled by the
  # kind it takes, the hint, no VALUES, and nothing previewed (frame 01).
  it "lists the clauses and previews nothing until one is picked" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vc_app(db, notes, VC_TWO)
      app.recipe_verb_preview!
      app.vc_values.should eq(["CLAUSES", "( ) one note  Tidy {x: note}", "( ) text  Tidy {x: text}",
                               "This verb has 2 clauses. Pick one to give it values."])
      app.recipe_verb_slots.should be_empty
      app.vc_sights.should eq([VC_FOOT])
    end
  end

  # Predicted: stepping to clause 1 asks for a note x and previews only
  # line 4; stepping on to clause 2 asks for a text x, and with "Fresh"
  # typed previews only line 9, the rename of Y, writing nothing (frames
  # 02 and 03).
  it "asks for the picked clause's slots and previews only its steps" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vc_app(db, notes, VC_TWO)
      app.recipe_verb_preview!
      app.@actions["recipe-verb-clause-next"].call
      app.vc_values.should eq(["CLAUSES", "(x) one note  Tidy {x: note}", "( ) text  Tidy {x: text}", "VALUES", "x  note  "])
      app.vc_sights.should eq(["line 4   Archive", "needs a value for x", VC_FOOT])
      app.@actions["recipe-verb-clause-next"].call
      app.vc_values.should eq(["CLAUSES", "( ) one note  Tidy {x: note}", "(x) text  Tidy {x: text}", "VALUES", "x  text  "])
      app.@actions["recipe-verb-value-next"].call
      app.vc_type("Fresh")
      sights = app.vc_sights
      sights.first.should eq("line 9   Rename")
      sights.none?(&.starts_with?("line 4")).should be_true
      notes.all.find { |n| n.title == "Y" }.should_not be_nil
    end
  end

  # Predicted: a click on row 2 picks clause 2, and VALUES's field sits
  # below the last row, not over it.
  it "picks a clause by a click on its row, with VALUES below the list" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app = vc_app(db, notes, VC_TWO)
      app.recipe_verb_preview!
      px, py = app.vc_clause_row(1)
      app.recipe_verb_clicked!(px, py).should be_true
      app.recipe_verb_clause.should eq(1)
      app.vc_field_top("x").should be > app.vc_clause_rows_bottom
    end
  end
end
