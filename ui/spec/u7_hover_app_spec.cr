require "./spec_helper"
require "./support/app_helpers"

# Plan 430, RL8 unit 7 (Paul, 2026-12-20: "see the docs by hovering a
# completed line"; REVIEW 2793, 2026-12-21: Q3 "1 second, as the tree
# tooltip waits", Q4 "The doc of the step the mark suggests, headed
# \"Nearest step:\"; no card when it suggests none", Q5 "Both readings, one
# Doc line each"). The card a rest on a step line shows, asked of the app
# directly; its timing is the tree tooltip's (`TreeTooltip::Hover`,
# tree_tooltip_spec.cr). Each `u7h_` helper is this file's own.
class Burl::UI::App
  def u7h_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def u7h_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  def u7h_mode : Mode
    @mode
  end

  # The lint mark on 0-based `row` of the open note.
  def u7h_mark(row : Int32) : String
    id = @body_note_id.not_nil!
    text = @body_editor.text
    Burl::Recipe.lint(text, @body_format || "", recipe_vocabulary(id, text), id).find!(&.line.== row + 1).message
  end
end

private U7H_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Rename a to \"Done\"\n  Rename b to \"Done\""

# "Tidy the inbox": a built-in on line 2, the verb note Archive both on
# line 3, a line no verb reads on line 4, and one two verbs read on line 5.
private U7H_BODY = "Recipe: Tidy the inbox\n  Rename [[Inbox]] to \"Inbox {today}\" as box\n  Archive both box and [[Old]]\n" \
                   "  Archive [[Old]] now\n  Use \"logo.png\" and \"Banner\""

private def u7h_app(db : Burl::Database, body = U7H_BODY) : {Burl::UI::App, Int64}
  notes = Burl::Notes.new(db.db)
  recipe = notes.create(nil, "Tidy the inbox", body, format: "recipe")
  verbs = notes.create(nil, "Verbs")
  verb = notes.create(verbs.id, "Archive both", U7H_VERB, format: "recipe")
  notes.create(verbs.id, "Use as picture", "Verb: Use {a: text} and {b: attachment}\n  Doc: Posts a with b as its picture.\n  a: the post\n  b: the picture\n  Rename [[Inbox]] to a", format: "recipe")
  notes.create(verbs.id, "Use as file", "Verb: Use {a: attachment} and {b: text}\n  Doc: Files a under the note named b.\n  a: the file\n  b: the title\n  Rename [[Inbox]] to b", format: "recipe")
  notes.create(nil, "Inbox")
  notes.create(nil, "Old")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.u7h_window!
  app.u7h_load!(recipe.id)
  {app, verb.id}
end

describe "RL8 unit 7: a step's doc on a rest (REVIEW 2793 Q3-Q5)" do
  # Predicted: a built-in's card is its pattern, where it is from, and the
  # doc the step list shows, then how to list what could take its place.
  it "shows a built-in's pattern, its doc and the Ctrl+Space line" do
    with_test_db do |db|
      app, _ = u7h_app(db)
      card = app.recipe_hover_card_for(1).not_nil!
      card.heading.should be_nil
      card.sections.map { |s| {s[0], s[1]} }.should eq [{"Rename {id: note} to {title: text}", "built-in  note.retitle"}]
      card.sections[0][2][0].should eq({"", "Changes a note's title. A title that folds to nothing is rejected."})
      card.footer.should eq ["Ctrl+Space on this line lists the steps that could take its place."]
      card.open.should be_nil
    end
  end

  # Predicted: a step that calls a notebook's verb shows that note's Doc:
  # and slot lines, where they come from, and a way to open the note.
  it "shows a notebook verb's doc and opens its note" do
    with_test_db do |db|
      app, verb = u7h_app(db)
      card = app.recipe_hover_card_for(2).not_nil!
      card.sections.map { |s| {s[0], s[1]} }.should eq [{"Archive both {a: note} and {b: note}", "verb note  Verbs"}]
      card.sections[0][2].should contain({"", "Archives two notes."})
      card.sections[0][2].should contain({"Doc from", "the Doc: line of the verb note Archive both."})
      card.open.should eq({"open Archive both", verb})
    end
  end

  # Predicted: a line no verb reads shows the step its mark suggests,
  # headed "Nearest step:"; a line whose mark suggests none shows no card.
  it "shows the nearest step for a marked line, and no card when the mark suggests none" do
    with_test_db do |db|
      app, _ = u7h_app(db)
      card = app.recipe_hover_card_for(3).not_nil!
      card.heading.should eq "Nearest step:"
      card.sections.size.should eq 1
      app.u7h_mark(3).should eq %(No verb reads this step. Did you mean "#{card.sections[0][0]}"?)
      card.footer.should eq ["Ctrl+Space on this line lists the steps that could take its place."]
    end
    with_test_db do |db|
      app, _ = u7h_app(db, "Recipe: Tidy the inbox\n  Frobnicate [[Old]]")
      app.recipe_hover_card_for(1).should be_nil
    end
  end

  # Predicted: a line two verbs read shows both, each with its Doc line
  # only, and says Ctrl+Space lists them to choose.
  it "shows both readings of a line two verbs read, one Doc line each" do
    with_test_db do |db|
      app, _ = u7h_app(db)
      card = app.recipe_hover_card_for(4).not_nil!
      card.sections.map(&.[0]).sort!.should eq ["Use {a: attachment} and {b: text}", "Use {a: text} and {b: attachment}"]
      card.sections.map(&.[2]).sort_by!(&.to_s).should eq [[{"", "Files a under the note named b."}], [{"", "Posts a with b as its picture."}]]
      card.footer.should eq ["Both fit this line. Ctrl+Space lists them to choose one."]
    end
  end

  # Predicted: the header line, a blank line and a line that is no step
  # show nothing.
  it "shows nothing on a line that is no step" do
    with_test_db do |db|
      app, _ = u7h_app(db)
      app.recipe_hover_card_for(0).should be_nil
      app.recipe_hover_card_for(9).should be_nil
    end
  end

  # Predicted: in nav and in src the card waits for a rest of a second on
  # the line, moving off it closes it, and a click closes it.
  it "shows after a second's rest, in nav and in src, and closes on leaving or a click" do
    with_test_db do |db|
      app, _ = u7h_app(db)
      app.recipe_hover_tick!(1, 0.0, false)
      app.recipe_hover_tick!(1, 0.6, false)
      app.recipe_hover_shown.should be_nil
      app.recipe_hover_tick!(1, 0.5, false)
      app.recipe_hover_shown.should eq 1
      app.recipe_hover_tick!(nil, 0.1, false)
      app.recipe_hover_shown.should be_nil
      app.run_script("edit-body")
      app.u7h_mode.should eq Burl::UI::App::Mode::EditBody
      app.recipe_hover_tick!(2, 0.0, false)
      app.recipe_hover_tick!(2, 1.0, false)
      app.recipe_hover_shown.should eq 2
      app.recipe_hover_tick!(2, 0.1, true)
      app.recipe_hover_shown.should be_nil
    end
  end
end
