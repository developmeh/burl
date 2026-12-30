require "./spec_helper"
require "./support/app_helpers"

# BUG NAMECARD-VERB (note 3171; Paul, 2026-12-29: "looks like previewing a
# binding always shows counting and it never updates"). `counting...` shows
# only while a pass is due or running: each other way a name can have no
# value has words of its own. Each `nk_` helper is this file's own.
class Burl::UI::App
  def nk_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # A frame reads the marks before it can draw a card; no frame is drawn here.
  def nk_pass! : Nil
    refresh_recipe_lint!
    recipe_names_tick!(0.0)
    recipe_names_tick!(Burl::UI::NamePassClock::PAUSE)
    @jobs.drain
  end

  # The card of the last place of `name` on the line that holds `on`.
  def nk_card(on : String, name : String) : Array(String)
    row = (0...@body_editor.line_count).find! { |k| @body_editor.line(k).includes?(on) }
    col = @body_editor.line(row).rindex!(name)
    recipe_name_card_lines(recipe_name_card_for(recipe_name_at(row, col).not_nil!))
  end
end

private NK_PAUL = <<-RECIPE
  Recipe: Index the devlog
    Notes of [[Burl]] without title "Index" as entries
    List entries

  Verb: List {t: notes}
    Doc: Writes a line for each note, then its children.
    t: the notes to list
    Decompose t as page and others
    Notes of page as kids
    Add text "- {page.link}" to [[Index]]
    Indent kids
    List others

  Verb: List {t: no notes}
    Doc: Nothing is left.
    t: the empty list

  Verb: Indent {t: notes}
    Doc: Writes an indented line for each note.
    t: the notes to list
    Decompose t as child and more
    Add text "  - {child.link}" to [[Index]]
    Indent more

  Verb: Indent {t: no notes}
    Doc: Nothing is left.
    t: the empty list
  RECIPE

private NK_VERB = "Verb: Gather {n: note}\n  Doc: d\n  n: it\n  Notes of n as kids\n  Add text \"{today}\" to n"

private NK_LATE = "Recipe: Late\n  Tasks of [[Inbox]] with status \"open\" as late\n  Tasks of [[Inbox]] with status \"done\" as past"

private def nk_app(db : Burl::Database, body : String) : Burl::UI::App
  notes = Burl::Notes.new(db.db)
  burl = notes.create(nil, "Burl")
  notes.create(burl.id, "Index")
  notes.create(burl.id, "Day one")
  notes.create(nil, "Inbox", "Buy stamps\nRead a book", format: "todotxt")
  recipe = notes.create(nil, "R", body, format: "recipe")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.nk_load!(recipe.id)
  app
end

describe "a name's card with no value to show" do
  it "says a private verb's name is known when a step calls the verb" do
    with_test_db do |db|
      app = nk_app(db, NK_PAUL)
      app.nk_pass!
      app.nk_card("Notes of page", "kids").should eq ["kids  notes, set on line 9", "known when a step calls this verb"]
      # The control: the recipe's own name is read by the same pass.
      app.nk_card("as entries", "entries")[0].should eq "entries  1 note, set on line 2"
    end
  end

  it "says the same in a verb note, where a date word has its day" do
    with_test_db do |db|
      app = nk_app(db, NK_VERB)
      app.nk_pass!
      app.nk_card("as kids", "kids").should eq ["kids  notes, set on line 4", "known when a step calls this verb"]
      app.nk_card("{today}", "today")[1].should match /\A\d{4}-\d\d-\d\d\z/
    end
  end

  it "says the pass stopped at a marked line above the header" do
    with_test_db do |db|
      app = nk_app(db, "  Rename [[Index]] to \"x\"\n#{NK_LATE}")
      app.nk_pass!
      app.nk_card("as late", "late")[1].should eq "not read: line 1 has a problem"
    end
  end

  # No pass starts while a run is paused, so a name the run has not bound
  # and no pass had read stays unread until the run ends.
  it "says a name is not read while a run is paused, and reads it after" do
    with_test_db do |db|
      app = nk_app(db, NK_LATE)
      app.spec_accept_recipe!.should be_true # accepted, so a step by hand starts the run
      app.run_script("recipe-step")
      app.nk_pass!
      app.nk_card("as past", "past")[1].should eq "not read while a run is paused"
      app.run_script("recipe-stop")
      app.nk_pass!
      app.nk_card("as past", "past")[0].should eq "past  no tasks, set on line 3"
    end
  end
end
