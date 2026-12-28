require "./spec_helper"
require "./support/app_helpers"

# Plan 430, slice NAMES (note 2884; Paul, 2026-12-21: "I also want tooltips
# and syntax highlighting to show whats a bound variable and its preview
# value"). The window's part: which columns take the name ink, which places
# are lit, when the pass runs, and which card shows. The words of a card
# are name_card_spec.cr's, and the clock's rules name_pass_clock_spec.cr's.
# Each `rn_` helper is this file's own.
class Burl::UI::App
  def rn_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def rn_text!(text : String) : Nil
    @body_editor = RaylibWidgets::TextEditor.new(text)
  end

  def rn_caret!(row : Int32, col : Int32) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, col))
  end

  # The pass, once the text has rested, and its result applied.
  def rn_pass! : Nil
    recipe_names_tick!(0.0)
    recipe_names_tick!(Burl::UI::NamePassClock::PAUSE)
    @jobs.drain
  end

  # A pass on a notebook file that is not there, as a deleted one is.
  def rn_failed_pass! : Nil
    key = names_key.not_nil!
    known = App.recipe_names_job("/nowhere/gone.burl", @body_editor.text, "recipe", key[0], Time.utc(2026, 8, 23), @recipe_kept.name_clock)
    recipe_names_landed!(key, known)
  end

  def rn_started? : Bool
    @jobs.busy?(NAMES_JOB)
  end

  # Row `row` as the buffer holds it. A save adds a hidden id to each link,
  # so its columns are not those of the text the note was made with.
  def rn_line(row : Int32) : String
    @body_editor.line(row)
  end

  # The words of row `row` in the name ink, as the draw loop cuts them: in
  # the line as it is shown, without its hidden ids.
  def rn_inked(row : Int32) : Array({String, Symbol})
    read_name_frame!
    rn_row(row)
  end

  # Row `row`'s, from the names the frame read before its rows.
  def rn_row(row : Int32) : Array({String, Symbol})
    line = Burl::UI::BodyDisplay.visible(rn_line(row), Burl::UI::BodyDisplay.runs(rn_line(row)))
    wl = RaylibWidgets::TextEditor::WrappedLine.new(row, 0, line)
    overlay_name_runs([{0, line.size, :plain}], wl)
      .select { |(_, _, kind)| kind != :plain }.map { |(from, to, kind)| {line[from...to], kind} }
  end

  # The text the kept names were read from.
  def rn_read_from : UInt64?
    @recipe_kept.name_places_key.try(&.[1])
  end

  def rn_card(row : Int32, col : Int32) : Array(String)?
    place = recipe_name_at(row, col) || return nil
    recipe_name_card_lines(recipe_name_card_for(place))
  end

  # The reading view's row that starts with `start`: each piece of text, and
  # the ink it is drawn in. The boxes of the code block's band are no text.
  def rn_reading(start : String) : Array({String, Raylib::Color})
    row = (structured_body_lines || [] of StyledLine).find(&.spans.join(&.text).starts_with?(start))
    row.not_nil!.spans.reject(&.box).map { |span| {span.text, span.color} }
  end
end

private RN_BODY  = "Recipe: Late\n  Tasks of [[Inbox]] with status \"open\" as late\n  Rename [[Plan]] to \"{today} {late}\" as page"
private RN_FENCE = "```recipe\nTasks of [[Inbox]] with status \"open\" as late\n```"

private def rn_app(db : Burl::Database, body = RN_BODY, format = "recipe") : {Burl::UI::App, Int64, Int64}
  notes = Burl::Notes.new(db.db)
  recipe = notes.create(nil, "Late", body, format: format)
  inbox = notes.create(nil, "Inbox", "Buy stamps\nRead a book", format: "todotxt")
  notes.create(nil, "Plan")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.rn_load!(recipe.id)
  {app, recipe.id, inbox.id}
end

describe "names in a recipe's text" do
  it "draws each name in the name ink, in both views of a recipe note" do
    with_test_db do |db|
      app, _, _ = rn_app(db)
      app.rn_inked(1).should eq [{"late", :name}]
      app.rn_inked(2).should eq [{"{today}", :name}, {"{late}", :name}, {"page", :name}]
      app.run_script("edit-body")
      app.rn_inked(1).should eq [{"late", :name}]
    end
  end

  # Paul, 2026-12-22 (note 2905, choice C): a fence is drawn as a recipe
  # note is, so its names have the same ink.
  it "draws a fence's names in the ink a recipe note's have, in src" do
    with_test_db do |db|
      app, _, _ = rn_app(db, RN_FENCE, "markdown")
      app.run_script("edit-body")
      app.rn_inked(1).should eq [{"late", :name}]
    end
  end

  # The other half of choice C: the step words, `with`, `as` and the quoted
  # text lose their code colors, and links are drawn as links.
  it "draws a fence's step words as text, its links as links and its names in their ink, in the reading view" do
    with_test_db do |db|
      app, _, _ = rn_app(db, RN_FENCE, "markdown")
      app.rn_reading("Tasks of").should eq [
        {"Tasks of ", Burl::UI::Palette.text}, {"[[Inbox]]", Burl::UI::Palette.link},
        {" with status \"open\" as ", Burl::UI::Palette.text}, {"late", Burl::UI::Palette.recipe_name},
      ]
      Burl::UI::Palette.token_colors[:step].should eq Burl::UI::Palette.text
    end
  end

  it "keeps the code colors of a fence whose text only looks like a recipe, in the reading view" do
    with_test_db do |db|
      app, _, _ = rn_app(db, "````\n#{RN_FENCE}\n````", "markdown")
      app.rn_reading("Tasks of").map(&.[1]).should contain Burl::UI::Palette.code
    end
  end

  # Reading the names joins and hashes the whole note, so a frame does it
  # once and not for every row.
  it "reads them once for a frame, and no row reads the note again" do
    with_test_db do |db|
      app, _, _ = rn_app(db, "#{RN_FENCE}\nProse.", "markdown")
      app.run_script("edit-body")
      app.rn_inked(1).should eq [{"late", :name}]
      read = app.rn_read_from
      read.should_not be_nil
      app.rn_text!("#{app.rn_line(0)}\n#{app.rn_line(1)}\n```\nOther prose.")
      app.rn_row(1).should eq [{"late", :name}]
      app.rn_read_from.should eq read
      app.rn_inked(1).should eq [{"late", :name}]
      app.rn_read_from.should_not eq read
    end
  end

  # Slice NAMES: "With the caret or the pointer on a name, every other
  # place that uses it in that block is lit."
  it "lights every place of the name at the caret, in src" do
    with_test_db do |db|
      app, _, _ = rn_app(db)
      app.recipe_names_lit.should be_empty
      app.run_script("edit-body")
      app.rn_caret!(1, app.rn_line(1).size)
      app.recipe_names_lit.map(&.line).should eq [2, 3]
      app.rn_caret!(1, 3)
      app.recipe_names_lit.should be_empty
    end
  end
end

describe "the value card of a recipe's name" do
  it "says it is counting until a pass lands, then shows the value" do
    with_test_db do |db|
      app, _, _ = rn_app(db)
      col = app.rn_line(1).size - 2
      app.rn_card(1, col).should eq ["late  tasks, set on line 2", "counting..."]
      app.rn_pass!
      app.rn_card(1, col).not_nil!.first(3).should eq ["late  2 tasks, set on line 2", "1  Buy stamps", "2  Read a book"]
      app.rn_card(1, col).not_nil!.last.should start_with "from the preview, "
    end
  end

  # Paul's choice C asks for the card in a fence too, where a preview has
  # the value: the pass reads each fence as a recipe of its own.
  it "shows the value of a fence's name, in both views" do
    with_test_db do |db|
      app, _, _ = rn_app(db, RN_FENCE, "markdown")
      col = app.rn_line(1).size - 2
      app.rn_pass!
      app.rn_card(1, col).not_nil!.first(3).should eq ["late  2 tasks, set on line 2", "1  Buy stamps", "2  Read a book"]
      app.run_script("edit-body")
      app.rn_pass!
      app.rn_card(1, col).not_nil!.first(3).should eq ["late  2 tasks, set on line 2", "1  Buy stamps", "2  Read a book"]
    end
  end

  # Slice NAMES: "the card says the value is from before, until the next
  # pass". A line added above the step moves it, and its value goes along.
  it "keeps the last value after a change, and says it is from before" do
    with_test_db do |db|
      app, _, _ = rn_app(db)
      app.rn_pass!
      app.rn_text!(RN_BODY.sub("Recipe: Late\n", "Recipe: Late\n  Doc: d\n"))
      card = app.rn_card(2, RN_BODY.lines[1].size - 2).not_nil!
      card.first.should eq "late  2 tasks, set on line 3"
      card.last.should eq "from before your last change"
    end
  end

  # The value is what the notebook holds, so a change to a note it read
  # asks for a new pass, though the recipe's own text is the same.
  it "reads again after a note changes" do
    with_test_db do |db|
      app, _, inbox = rn_app(db)
      app.rn_pass!
      Burl::Notes.new(db.db).set_body(inbox, "Buy stamps")
      db.save
      app.rn_pass!
      app.rn_card(1, app.rn_line(1).size - 2).not_nil!.first.should eq "late  1 task, set on line 2"
    end
  end

  # The control is the pass before it, which gives the value. After a
  # change the card counts again, since the next pass may read it.
  it "says the preview could not run when a pass fails, until the next change" do
    with_test_db do |db|
      app, _, _ = rn_app(db)
      app.rn_failed_pass!
      app.rn_card(1, app.rn_line(1).size - 2).should eq ["late  tasks, set on line 2", "the preview could not run"]
      app.rn_text!(RN_BODY + "\n")
      app.rn_card(1, app.rn_line(1).size - 2).should eq ["late  tasks, set on line 2", "counting..."]
    end
  end

  # burl-recipewrite, 2026-12-22: the note a run made is gone after its undo,
  # and the card showed that note's fields empty. The step that read is
  # still done after an undo, which only takes the steps that wrote back.
  it "shows a run's value until the run is undone, then what the preview says" do
    with_test_db do |db|
      app, _, _ = rn_app(db, "Recipe: Late\n  Tasks of [[Inbox]] with status \"open\" as late\n  Make note \"Day\" under [[Inbox]] from template [[Plan]] as page")
      app.spec_accept_recipe!.should be_true
      app.run_script("recipe-run")
      app.rn_card(2, app.rn_line(2).size - 2).not_nil!.last.should eq "from this run"
      app.run_script("recipe-undo-run")
      app.rn_pass!
      app.rn_card(2, app.rn_line(2).size - 2).not_nil!.last.should eq "known once line 3 has run"
    end
  end

  it "reads nothing for a note that holds no recipe" do
    with_test_db do |db|
      app, _, inbox = rn_app(db)
      app.rn_load!(inbox)
      app.recipe_names_tick!(0.0)
      app.recipe_names_tick!(5.0)
      app.rn_started?.should be_false
    end
  end

  # Ctrl+I (burl-coordinator, 2026-12-21). A second press, or any other
  # key, hides it; the script has no keys, so the action is run twice.
  it "opens for the name at the caret, and not for a word that is none" do
    with_test_db do |db|
      app, _, _ = rn_app(db)
      app.run_script("edit-body")
      app.rn_caret!(1, 3)
      app.run_script("recipe-name-card")
      app.recipe_name_shown.should be_nil
      app.rn_caret!(1, app.rn_line(1).size)
      app.run_script("recipe-name-card")
      app.recipe_name_shown.try(&.name).should eq "late"
      app.run_script("recipe-name-card")
      app.recipe_name_shown.should be_nil
    end
  end

  # Predicted: moving from the step's words to a name starts the second
  # again, and only one of the two cards shows.
  it "shows after a second's rest on the name, in place of the step's card" do
    with_test_db do |db|
      app, _, _ = rn_app(db)
      place = app.recipe_name_at(1, app.rn_line(1).size - 2).not_nil!
      app.recipe_pointer_tick!(1, nil, 0.0, false)
      app.recipe_pointer_tick!(1, nil, 1.0, false)
      {app.recipe_hover_shown, app.recipe_name_shown}.should eq({1, nil})
      app.recipe_pointer_tick!(1, place, 0.5, false)
      {app.recipe_hover_shown, app.recipe_name_shown}.should eq({nil, nil})
      app.recipe_pointer_tick!(1, place, 1.0, false)
      app.recipe_hover_shown.should be_nil
      app.recipe_name_shown.should eq place
      app.recipe_pointer_tick!(1, place, 0.1, true)
      app.recipe_name_shown.should be_nil
    end
  end
end
