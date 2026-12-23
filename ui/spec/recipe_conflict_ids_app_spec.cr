require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Epic RECIPES 2, slice 3, B4 (note 2892; burl-coordinator, 2026-12-23): where
# two lines of a step conflict, neither is shown with its hidden ids. Every
# `rci_` helper is this file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def rci_open!(id : Int64) : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
    @tree.replace_items(@notes.all)
    @tree.select_item(id)
    sync_body_to_selection!
    run_script("edit-body")
  end

  def rci_restored(text : String, conflict : Burl::Conflicts::Pending) : String
    with_hidden_ids(text, conflict)
  end
end

private RCI_PLAN = "## Costs\n\n| A |\n|---|\n| 1 |\n\n## Log\n\n| B |\n|---|\n| 2 |"

private RCI_ID = /::[0-9a-f]{32}/

# A recipe's step as the editor saves it, its link and its place with ids.
private def rci_recipe(notes : Burl::Notes) : Burl::Note
  notes.create(nil, "Plan", RCI_PLAN, format: "markdown")
  body = %(Recipe: R\n  Find "h2[Costs] > table" in [[Plan]] as got)
  recipe = notes.create(nil, "R", Burl::Recipe::PlaceRefs.bind(notes, body).not_nil!, format: "recipe")
  notes.find(recipe.id).not_nil!
end

private def rci_edit(notes : Burl::Notes, id : Int64, from : String, to : String) : Nil
  notes.set_body_lines(id, notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text.sub(from, to)} })
end

# Home with a step changed both there and in a published copy, the copy's
# change waiting in the resolver.
private def rci_arrived(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      recipe = rci_recipe(notes)
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        there = Burl::Notes.new(copy.db)
        rci_edit(there, there.all.find!(&.title.== "R").id, "Costs", "Log")
        copy.save
      ensure
        copy.close
      end
      rci_edit(notes, recipe.id, "as got", "as costs")
      home.save
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.apply_merge_preview!
      yield app, notes, recipe
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end

describe "a conflict between two lines of a step" do
  # Predicted: the stored lines hold ids, and nothing that shows them does.
  it "shows no hidden id in the proposals list or the resolver" do
    rci_arrived do |app, _, _|
      row = app.proposal_waiting.first
      row.theirs_text.should match(RCI_ID)
      app.proposal_sides_line(row).should_not match(RCI_ID)
      app.proposal_sides_line(row).should contain "h2[Log] > table"
      app.open_conflicts!
      conflict = app.current_conflict.not_nil!
      {"base", "mine", "theirs"}.each do |side|
        shown = app.conflict_side_text(conflict, side).not_nil!
        shown.should contain "[[Plan]]"
        shown.should_not match(RCI_ID)
      end
    end
  end

  # Predicted: the panes show none. A line that reads as one side had it is
  # saved with that side's own ids, so its step still remembers; a line that
  # reads as neither is saved as typed.
  it "shows none in the three-way editor, and saves a side's line with its own" do
    rci_arrived do |app, notes, recipe|
      app.open_conflicts!
      conflict = app.current_conflict.not_nil!
      mine, theirs = conflict.mine_text.not_nil!, conflict.theirs_text
      {mine, theirs}.each { |side| app.rci_restored(side.gsub(RCI_ID, ""), conflict).should eq side }
      app.rci_restored("  Count got", conflict).should eq "  Count got"
      app.open_merge_editor!
      editor = app.merge_editor.not_nil!
      {editor.mine.text, editor.theirs.text, editor.resolution.text}.each(&.should_not(match(RCI_ID)))
      resolved = editor.resolution.text
      app.merge_editor_confirm!
      notes.find(recipe.id).not_nil!.body.lines[1].gsub(RCI_ID, "").should eq resolved
    end
  end

  # Predicted: the same in the card a line opens when a second writer's
  # version of it waits.
  it "shows none in the card under the line" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = rci_recipe(notes)
      editor, base = Burl::UI::BodyBlocks.load(notes, recipe.id, recipe.body)
      editor.move_to(RaylibWidgets::TextEditor::Pos.new(1, editor.line(1).size))
      editor.insert_text(" and rest")
      notes.blocks.set_text(base[1].stable_id, base[1].text.sub("as got", "as costs"))
      Burl::UI::BodyBlocks.flush!(notes, recipe.id, editor, base).conflicts.should eq 1
      app = Burl::UI::App.new(notes, db)
      app.rci_open!(recipe.id)
      app.open_line_conflict!(base[1].stable_id)
      shown = app.conflict_card_texts.join
      shown.should contain "as costs"
      shown.should_not match(RCI_ID)
    end
  end
end
