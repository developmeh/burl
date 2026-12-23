require "./spec_helper"
require "./support/app_helpers"

# The reading view's recipe fence (note 2905, Paul's choice C): names and
# verb words are marked in the pieces of text that view keeps, and a click
# and the card read those marks. Each `fr_` helper is this file's own.
class Burl::UI::App
  def fr_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # Every marked piece the reading view would draw: its text, what it is
  # and the ink it has.
  def fr_marked : Array({String, String, Raylib::Color})
    (structured_body_lines || [] of StyledLine).flat_map(&.spans).compact_map do |span|
      case mark = span.recipe
      in Nil                      then nil
      in VerbWords                then {span.text, "verb #{verb_label(mark.target)}", span.color}
      in BurlRecipe::Names::Place then {span.text, "name #{mark.line}", span.color}
      end
    end
  end

  # The note's fence was looked at for names at all.
  def fr_read? : Bool
    !@recipe_kept.name_places_key.nil?
  end

  def fr_card(row : Int32, col : Int32) : Array(String)
    recipe_name_card_lines(recipe_name_card_for(recipe_name_at(row, col).not_nil!))
  end

  def fr_line(row : Int32) : String
    @body_editor.line(row)
  end
end

private FR_VERB = "Verb: Tidy {a: note}\n  Doc: Archives a note.\n  a: The note.\n  Archive a"

private def fr_app(db : Burl::Database, body : String, verb = true) : {Burl::UI::App, Burl::Notes}
  notes = Burl::Notes.new(db.db)
  note = notes.create(nil, "Week", body, format: "markdown")
  notes.create(nil, "Tidy", FR_VERB, format: "recipe") if verb
  notes.create(nil, "Inbox", "Buy stamps", format: "todotxt")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.fr_load!(note.id)
  {app, notes}
end

describe "a recipe fence in the reading view" do
  it "marks each name and each run of a verb note's words, in the recipe note's inks" do
    with_test_db do |db|
      app, _ = fr_app(db, "Prose with late.\n\n```recipe\nTasks of [[Inbox]] as late\nTidy [[Inbox]]\nAdd text \"{late}\" to [[Inbox]]\n```")
      name, verb = Burl::UI::Palette.recipe_name, Burl::UI::Palette.verb
      app.fr_marked.should eq [{"late", "name 4", name}, {"Tidy", "verb Tidy", verb}, {"{late}", "name 6", name}]
    end
  end

  # cmark takes the opening line's indent off every line of the block.
  it "marks the right columns in an indented fence" do
    with_test_db do |db|
      app, _ = fr_app(db, "  ```recipe\n  Tasks of [[Inbox]] as late\n  Tidy [[Inbox]]\n  ```")
      app.fr_marked.map(&.[0]).should eq ["late", "Tidy"]
    end
  end

  it "marks nothing in a fence that holds no recipe, and does not look for names in the note" do
    with_test_db do |db|
      app, _ = fr_app(db, "```sql\nTidy [[Inbox]]\n```")
      app.fr_marked.should be_empty
      app.recipe_name_places.should be_empty
      app.fr_read?.should be_false
    end
  end

  it "marks a verb's words once a verb note has them" do
    with_test_db do |db|
      app, notes = fr_app(db, "```recipe\nTidy [[Inbox]]\n```", verb: false)
      app.fr_marked.should be_empty
      notes.create(nil, "Tidy", FR_VERB, format: "recipe")
      app.fr_marked.map(&.[0]).should eq ["Tidy"]
    end
  end

  # The reading view shows no marks, so the card reads them itself: without
  # them it would say "counting..." for as long as the line is wrong.
  it "says which line stops the preview, as the editor does" do
    with_test_db do |db|
      app, _ = fr_app(db, "```recipe\nTasks of [[Nowhere]] as late\n```")
      col = app.fr_line(1).size - 2
      reading = app.fr_card(1, col)
      reading.should contain "not read: line 2 has a problem"
    end
  end
end
