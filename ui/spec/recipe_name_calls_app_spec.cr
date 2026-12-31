require "./spec_helper"
require "./support/app_helpers"

# REVIEW 3201: the card of a name set inside one of the note's own verbs
# shows its value from the first call, as a preview read it or a run has it.
# Which call and value that is are recipe_first_call_spec.cr's; here are
# the window's card and when it has one. Each `nc_` helper is this file's
# own.
class Burl::UI::App
  def nc_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # The card at the name that ends the step `step`.
  def nc_card(step : String) : Array(String)
    row = (0...@body_editor.text.lines.size).find! { |k| nc_shown(k).strip.ends_with?(step) }
    place = recipe_name_at(row, @body_editor.line(row).rstrip.size - 2).not_nil!
    recipe_name_card_lines(recipe_name_card_for(place))
  end

  private def nc_shown(row : Int32) : String
    line = @body_editor.line(row)
    Burl::UI::BodyDisplay.visible(line, Burl::UI::BodyDisplay.runs(line))
  end

  def nc_preview! : Nil
    run_script("recipe-preview")
    @jobs.drain(10.seconds)
  end

  # The names pass once the text has rested, then the read of the first
  # calls, which starts when that pass has landed.
  def nc_read! : Nil
    recipe_names_tick!(0.0)
    recipe_names_tick!(Burl::UI::NamePassClock::PAUSE)
    @jobs.drain(10.seconds)
    recipe_names_tick!(0.0)
    @jobs.drain(10.seconds)
  end

  def nc_reading? : Bool
    @jobs.busy?(CALLS_JOB)
  end

  def nc_accept! : Nil
    recipe_accept!
    recipe_accept_confirm!
  end

  def nc_edit! : Nil
    @body_editor = RaylibWidgets::TextEditor.new(@body_editor.text + "\n")
  end
end

private NC_BODY = <<-RECIPE
  Recipe: Index the devlog
    Notes of [[Burl]] without title "Index" as entries
    List entries

  Verb: List {t: notes}
    Doc: Writes a line for each note, then its children.
    t: the notes to list
    Decompose t as page and others
    Notes of page as kids
    Add text "- {page.link}" to [[Index]]
    List others

  Verb: List {t: no notes}
    Doc: Nothing is left.
    t: the empty list
  RECIPE

private NC_KIDS = "Notes of page as kids"

# The card of `kids` in the first call, which is Alpha's: it has no
# children, and Beta has one.
private NC_CARD = ["kids  no notes, set on line 9", "line 9 found nothing:", "Notes of page",
                   "call 1 of 2, where page is Alpha"]

private NC_UNREAD = ["kids  notes, set on line 9", "known when a step calls this verb"]

private def nc_app(db : Burl::Database, body = NC_BODY) : {Burl::UI::App, Burl::Notes}
  notes = Burl::Notes.new(db.db)
  burl = notes.create(nil, "Burl")
  notes.create(burl.id, "Index")
  notes.create(burl.id, "Alpha")
  beta = notes.create(burl.id, "Beta")
  notes.create(beta.id, "Beta child")
  recipe = notes.create(nil, "R", body, format: "recipe")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.nc_load!(recipe.id)
  {app, notes}
end

describe "the card of a name set inside a verb" do
  it "shows the first call's value once a preview has read it" do
    with_test_db do |db|
      app, _ = nc_app(db)
      app.nc_card(NC_KIDS).should eq NC_UNREAD
      app.nc_preview!
      card = app.nc_card(NC_KIDS)
      card[...-1].should eq NC_CARD
      card.last.should start_with "from the preview, "
    end
  end

  it "says the value is from before once the notebook changes" do
    with_test_db do |db|
      app, notes = nc_app(db)
      app.nc_preview!
      app.nc_card(NC_KIDS).last.should start_with "from the preview, "
      notes.create(nil, "Another")
      db.save
      app.nc_card(NC_KIDS).should eq NC_CARD + ["from before your last change"]
    end
  end

  it "drops the preview's value when the recipe is edited" do
    with_test_db do |db|
      app, _ = nc_app(db)
      app.nc_preview!
      app.nc_edit!
      app.nc_card(NC_KIDS).should eq NC_UNREAD
    end
  end

  it "says why when the preview's conditions would skip the run" do
    with_test_db do |db|
      app, _ = nc_app(db, NC_BODY.sub("devlog\n", "devlog\n  Only if [[Burl]] has 9 open tasks\n"))
      app.nc_preview!
      app.nc_card(NC_KIDS).should eq ["kids  notes, set on line 10", "not run: the condition on line 2 is not met"]
    end
  end

  it "waits for the line of the call before the run reaches it, then keeps the first call" do
    with_test_db do |db|
      app, _ = nc_app(db)
      app.nc_accept!
      app.run_script("recipe-step")
      app.nc_card(NC_KIDS).should eq ["kids  notes, set on line 9", "known once line 3 has run"]
      app.run_script("recipe-run")
      app.nc_card(NC_KIDS).should eq NC_CARD + ["from this run"]
      app.run_script("recipe-undo-run")
      app.nc_card(NC_KIDS).should eq NC_UNREAD
    end
  end
end

describe "the card of a name set inside a verb, with no preview" do
  it "shows the first call's value once the background has read it" do
    with_test_db do |db|
      app, _ = nc_app(db)
      app.nc_read!
      card = app.nc_card(NC_KIDS)
      card[...-1].should eq NC_CARD
      card.last.should start_with "read just now, "
    end
  end

  it "shows the preview's value over the one read in the background" do
    with_test_db do |db|
      app, _ = nc_app(db)
      app.nc_read!
      app.nc_preview!
      app.nc_card(NC_KIDS).last.should start_with "from the preview, "
    end
  end

  it "says the value is from before until it is read again" do
    with_test_db do |db|
      app, notes = nc_app(db)
      app.nc_read!
      notes.create(nil, "Another")
      app.nc_card(NC_KIDS).last.should eq "from before your last change"
      app.nc_read!
      app.nc_card(NC_KIDS).last.should start_with "read just now, "
    end
  end

  it "says why when the conditions would skip the run" do
    with_test_db do |db|
      app, _ = nc_app(db, NC_BODY.sub("devlog\n", "devlog\n  Only if [[Burl]] has 9 open tasks\n"))
      app.nc_read!
      app.nc_card(NC_KIDS).should eq ["kids  notes, set on line 10", "not run: the condition on line 2 is not met"]
    end
  end

  it "starts no read for a recipe with no name inside a verb" do
    with_test_db do |db|
      app, _ = nc_app(db, "Recipe: R\n  Notes of [[Burl]] as entries\n")
      app.recipe_names_tick!(0.0)
      app.recipe_names_tick!(Burl::UI::NamePassClock::PAUSE)
      app.@jobs.drain(10.seconds)
      app.recipe_names_tick!(0.0)
      app.nc_reading?.should be_false
    end
  end

  it "leaves the notebook's folder as it was, byte for byte" do
    dir = File.tempname("burl-calls")
    Dir.mkdir(dir)
    begin
      path = File.join(dir, "n.burl")
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      burl = notes.create(nil, "Burl")
      notes.create(burl.id, "Index")
      notes.create(burl.id, "Alpha")
      recipe = notes.create(nil, "R", NC_BODY, format: "recipe").id
      db.save
      db.close
      bytes = -> { Dir.children(dir).sort!.map { |name| {name, File.read(File.join(dir, name))} } }
      before = bytes.call
      clock = Burl::UI::NamePassClock(Burl::UI::App::NamesKey).new
      read = Burl::UI::App.recipe_calls_job(path, NC_BODY, "recipe", recipe, Time.utc(2026, 8, 23), clock)
      read.as(Burl::Recipe::NamePass::Calls).calls.should_not be_empty
      bytes.call.should eq before
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "gives way once the text it was started for has changed" do
    with_test_db do |db|
      clock = Burl::UI::NamePassClock(Burl::UI::App::NamesKey).new
      clock.tick({1_i64, 1_u64, 0_i64, 0_i64}, 0.0, quiet: true, running: false)
      clock.tick({1_i64, 1_u64, 0_i64, 0_i64}, 1.0, quiet: true, running: false).should be_true
      clock.tick({1_i64, 2_u64, 0_i64, 0_i64}, 0.0, quiet: true, running: false)
      read = Burl::UI::App.recipe_calls_job(db.path, NC_BODY, "recipe", 1_i64, Time.utc(2026, 8, 23), clock)
      read.should eq Burl::UI::App::NamesEnd::GaveWay
    end
  end
end
