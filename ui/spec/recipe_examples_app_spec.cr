require "./spec_helper"
require "./support/app_helpers"

# Plan 430 RL7, REVIEW 2152 items 1, 3 and 4: "examples (N)" on the RUN
# bar runs a recipe's examples and the EXAMPLES panel says how each went,
# asked of the app directly. Every `rx_` helper is this file's own: every
# ui spec compiles into one binary.
class Burl::UI::App
  def rx_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def rx_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def rx_bar : {String, Array(String), String}
    label, buttons, right = recipe_run_bar_parts
    {label, buttons.map(&.[0]), right}
  end

  def rx_list : Array(String)
    recipe_example_list(recipe_examples_state.not_nil!).map(&.[0])
  end

  def rx_detail : Array(String)
    recipe_example_detail(recipe_examples_state.not_nil!).map(&.[0])
  end

  def rx_mark(line : Int32) : String?
    recipe_run_mark_name(line)
  end

  def rx_note_id : Int64?
    @body_note_id
  end

  def rx_caret!(line : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line - 1, 0))
  end

  # Types `text` where the cursor is, as a keystroke would.
  def rx_type!(text : String) : Nil
    @body_editor.insert_text(text)
  end
end

# Line 4 passes; line 11's sample is titled Other, so the recipe's
# [[Inbox]] names no note where it runs.
private RX_BODY = "Recipe: Tidy\n  Archive [[Inbox]]\n\n" \
                  "Example: archives the inbox\n  Sample [[Inbox]]:\n    \"\"\"todo.txt\n    Buy stamps\n    \"\"\"\n  Run\n\n" \
                  "Example: needs its inbox\n  Sample [[Other]]:\n    \"\"\"\n    \"\"\"\n  Run"

private def rx_dir(&)
  dir = File.tempname("burl-ui-examples", "")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def rx_app(db : Burl::Database, notes : Burl::Notes, dir : String, body = RX_BODY) : {Burl::UI::App, Burl::Note}
  recipe = notes.create(nil, "Tidy", body, format: "recipe")
  notes.create(nil, "Inbox")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.recipe_examples_dir = dir
  app.rx_window!
  app.rx_load!(recipe.id)
  {app, recipe}
end

describe "Plan 430 RL7, a recipe's examples in the app" do
  # Predicted (rl7-02): the bar has a fourth button naming the count; the
  # recipe is not accepted and the button is not dimmed (ruling 11).
  it "offers examples (N) on the bar of a recipe with examples" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir)
        label, buttons, right = app.rx_bar
        buttons.should eq(["preview", "step through", "run", "examples (2)"])
        right.should eq("") # no acceptance is asked for (ACCEPTOFF)
        app.recipe_run_dimmed?("recipe-examples", right).should be_false
      end
    end
  end

  it "offers no examples button on a recipe without examples" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir, "Recipe: Tidy\n  Archive [[Inbox]]")
        app.rx_bar[1].should eq(["preview", "step through", "run"])
      end
    end
  end

  # Predicted (rl7-03, rl7-04): one passed and one failed, the failed one
  # selected and its reason shown with the line; the header marks are
  # green and red; this notebook's Inbox is not archived (item 4: and the
  # recipe is still not accepted, so nothing else changed).
  it "runs every example, unaccepted, and shows which failed and why" do
    with_test_db do |db|
      rx_dir do |dir|
        notes = Burl::Notes.new(db.db)
        app, recipe = rx_app(db, notes, dir)
        app.recipe_examples!
        app.recipe_run_state.not_nil!.panel.examples?.should be_true
        label, buttons, right = app.rx_bar
        label.should eq("examples")
        buttons.should eq(["run again", "close"])
        right.should match(/\A1 of 2 failed  \.  \d\d:\d\d\z/)
        app.rx_list.should eq(["ok  line 4  archives the inbox", "X  line 11  needs its inbox"])
        detail = app.rx_detail
        detail[0].should eq("Example: needs its inbox")
        detail.should contain("1 problem")
        detail.should contain("line 2: No note is titled \"Inbox\".")
        detail.should contain("Other  .  sample")
        detail.should contain("Ran on its samples only. Your notes were not changed.")
        app.rx_mark(4).should eq("ok")
        app.rx_mark(11).should eq("failed")
        notes.all.find(&.title.== "Inbox").not_nil!.archived?.should be_false
        Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_false
      end
    end
  end

  # Predicted (rl7-03, rl7-04): Archive leaves Inbox's one task, so line
  # 10 is true and line 11 false, saying it found 1; the example fails,
  # and each Expect line gets its own gutter mark.
  it "lists each Expect line, and under a false one what it found" do
    with_test_db do |db|
      rx_dir do |dir|
        body = "Recipe: Tidy\n  Archive [[Inbox]]\n\n" \
               "Example: archives the inbox\n  Sample [[Inbox]]:\n    \"\"\"todo.txt\n    Buy stamps\n    \"\"\"\n  Run\n" \
               "  Expect [[Inbox]] has 1 open task\n  Expect [[Inbox]] has 2 open tasks"
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir, body)
        app.recipe_examples!
        app.rx_list.should eq(["X  line 4  archives the inbox"])
        detail = app.rx_detail
        detail[1, 3].should eq([
          "ok  line 10  [[Inbox]] has 1 open task",
          "X  line 11  [[Inbox]] has 2 open tasks",
          "    Inbox has 1 open task, not 2",
        ])
        app.rx_mark(4).should eq("failed")
        app.rx_mark(10).should eq("ok")
        app.rx_mark(11).should eq("failed")
      end
    end
  end

  it "shows the passed example's notes when it is selected" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir)
        app.recipe_examples!
        app.recipe_example_select!(-1)
        detail = app.rx_detail
        detail[0].should eq("Example: archives the inbox")
        detail.should contain("Inbox  .  sample, changed by the run")
        detail.should contain("Archive  .  made by the run")
      end
    end
  end

  # Predicted (item 3, A): after an edit the result says it is from
  # before it, and the marks leave the gutter; closing keeps the results.
  it "marks a result from before an edit, and keeps it when the panel closes" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir)
        app.recipe_examples!
        app.rx_type!("\n")
        app.rx_bar[2].should end_with("  .  before your last edit")
        app.rx_mark(4).should be_nil
        app.recipe_close!
        app.recipe_examples_state.should_not be_nil
      end
    end
  end
end

describe "Plan 430 RL7, run example on one header" do
  # Predicted (rl7-02): with the caret inside the second example, run
  # example runs that one alone and shows it, selected; the first, never
  # run, is not listed.
  it "runs only the example the caret is in" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir)
        app.rx_caret!(13)
        app.recipe_example_at_caret!
        app.rx_list.should eq(["X  line 11  needs its inbox"])
        app.rx_detail[0].should eq("Example: needs its inbox")
        app.rx_mark(4).should be_nil
      end
    end
  end

  # Predicted: after all ran, one run of the first keeps the second's
  # result beside it, in line order, and selects the first.
  it "replaces one example's result among current ones" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir)
        app.recipe_examples!
        app.recipe_examples!(4)
        app.rx_list.should eq(["ok  line 4  archives the inbox", "X  line 11  needs its inbox"])
        app.rx_detail[0].should eq("Example: archives the inbox")
      end
    end
  end

  it "says where to put the caret when it is above every example" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir)
        app.rx_caret!(2)
        app.recipe_example_at_caret!
        app.recipe_examples_state.should be_nil
      end
    end
  end
end

describe "Plan 430 RL7, an example's note, read only" do
  # Predicted (rl7-05, item 5 A's words): the first example's Inbox opens
  # over the body pane with its run's text, read only, the recipe still
  # the open note; back to recipe returns to the panel as it was.
  it "opens a note an example left, and goes back to the panel" do
    with_test_db do |db|
      rx_dir do |dir|
        app, recipe = rx_app(db, Burl::Notes.new(db.db), dir)
        app.recipe_examples!
        app.recipe_example_select!(-1)
        app.recipe_example_open!(0)
        app.recipe_run_state.not_nil!.panel.example_note?.should be_true
        label, buttons, right = app.rx_bar
        {label, buttons, right}.should eq({"Inbox", ["back to recipe"], "Made by an example. Read only."})
        view = app.recipe_example_view.not_nil!
        app.recipe_example_view_lines(view).map(&.[0]).should eq [
          "From the example \"archives the inbox\", run #{app.recipe_examples_state.not_nil!.ran_at}.",
          "Read only. Replaced when the example runs again.",
          "",
          "Buy stamps",
        ]
        app.recipe_run_top.should eq(0)
        app.rx_note_id.should eq(recipe.id)
        app.recipe_close!
        app.recipe_run_state.not_nil!.panel.examples?.should be_true
        app.rx_detail[0].should eq("Example: archives the inbox")
      end
    end
  end

  it "says so when the example's notebook is gone" do
    with_test_db do |db|
      rx_dir do |dir|
        app, _ = rx_app(db, Burl::Notes.new(db.db), dir)
        app.recipe_examples!
        FileUtils.rm_rf(Dir.children(dir).map { |c| File.join(dir, c) })
        app.recipe_example_open!(0)
        app.recipe_run_state.not_nil!.panel.examples?.should be_true
      end
    end
  end
end
