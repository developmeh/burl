require "./spec_helper"
require "./support/app_helpers"
require "./support/due_frames"
require "./support/key_input_stub"

# Plan 430, slice OWNRECIPE: which saves of the window vouch for a recipe
# (security-coordinator's condition a on note 2979). Every `vouchwin_` name is
# this file's own.
class Burl::UI::App
  def vouchwin_open!(id : Int64) : Nil
    reload_from_disk!
    @tree.select_item(id)
    reload_body_from_tree!
    @mode = Mode::EditBody
  end

  # The window's own loop over the characters a person typed.
  def vouchwin_type!(text : String) : Nil
    text.each_char { |ch| ch == '\n' ? as_typed { insert_newline! } : typed_char!(ch) }
  end

  # A change to the buffer that no key of a person made.
  def vouchwin_insert!(text : String) : Nil
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def vouchwin_save! : Nil
    flush_body!
  end

  def vouchwin_script_paste! : Nil
    @actions["paste"].call
  end
end

class Burl::UI::App
  # The caret after the last character of the last line.
  # The words at the right of the RUN bar.
  def vouchwin_bar : String
    recipe_run_bar_parts[2]
  end

  def vouchwin_caret_end! : Nil
    at = @body_editor.line_count - 1
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(at, @body_editor.line(at).size))
  end

  def vouchwin_caret_first_line_end! : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, @body_editor.line(0).size))
  end

  def vouchwin_path : String
    @db.path
  end

  def vouchwin_panel : RecipePanel?
    recipe_run_state.try(&.panel)
  end

  def vouchwin_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # One editor frame's chords, through the keymap, as a person's keys go.
  def vouchwin_chord!(chord : String) : Nil
    @key_input = KmStubInput.new(*km_chord(chord))
    update_editor_chords(true)
  ensure
    @key_input = nil
  end

  # The completer brought up to date, as a frame's end does.
  def vouchwin_complete! : Nil
    sync_recipe_complete!
  end

  # A click on the completer's selected row.
  def vouchwin_complete_click! : Nil
    recipe_click_row!(@rc_selected)
  end

  def vouchwin_links! : Nil
    sync_link_picker!
  end

  # Enter over the open link list, through the keymap.
  def vouchwin_link_enter! : Nil
    @key_input = KmStubInput.new(*km_chord("Enter"))
    update_link_picker
  ensure
    @key_input = nil
  end

  # The spell menu's one suggestion for `word`, at `col` of the first line,
  # picked as a click and Return pick a row. The menu itself opens from a
  # pixel hit test and a dictionary, which need a window.
  def vouchwin_spell_pick!(col : Int32, word : String, suggestion : String) : Nil
    @spell_target = SpellTarget.new(0, Spell::Word.new(col, col + word.size, word))
    @spell_suggestions = [suggestion]
    @mode = Mode::SpellMenu
    pick_spell_menu_row!(App.spell_suggest_action(0))
  end

  # A tree drag of `id` released at the top of the tree.
  def vouchwin_drag_to_top!(id : Int64) : Nil
    vouchwin_reveal!(id)
    commit_drag(@tree.drop_target(id, 0, 0))
  end

  def vouchwin_reveal!(id : Int64) : Nil
    reload_from_disk!
    @tree.reveal(id)
    @tree.select_item(id)
  end

  def vouchwin_merge_type!(text : String) : Nil
    @merge_editor.not_nil!.resolution.insert_text(text)
  end
end

private record VouchWin, app : Burl::UI::App, db : Burl::Database, notes : Burl::Notes do
  def body(note : Burl::Note) : String
    notes.find(note.id).not_nil!.body
  end

  def recipe : Burl::Note
    notes.create(nil, "Count", body: "", format: "recipe")
  end

  def accepted?(note : Burl::Note) : Bool
    Burl::Recipe::Acceptance.new(db.db, notes).accepted?(note.id)
  end
end

private def vouch_window(&)
  previous = {ENV["BURL_UI_SETTINGS"]?, ENV[Burl::UI::Recovered::DIR_ENV]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    ENV[Burl::UI::Recovered::DIR_ENV] = File.join(dir, "recovered")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Log")
    db.save
    app = Burl::UI::App.new(notes, db)
    begin
      yield VouchWin.new(app, db, notes)
    ensure
      app.close_database!
    end
  ensure
    previous[0] ? (ENV["BURL_UI_SETTINGS"] = previous[0].not_nil!) : ENV.delete("BURL_UI_SETTINGS")
    previous[1] ? (ENV[Burl::UI::Recovered::DIR_ENV] = previous[1].not_nil!) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
  end
end

private VOUCHWIN_TEXT = "Recipe: Count\n"

describe "which saves of the window vouch for a recipe" do
  # Condition d of note 2979: the bar's own words say the save let it start.
  it "says on the run bar that the schedule is accepted, at the save that accepts it" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!("Recipe: Count\n  Schedule: every day at 07:00\n  Add text \"ran\" to [[Log]]")
      win.app.vouchwin_bar.should eq("schedule not accepted")
      win.app.vouchwin_save!
      win.app.vouchwin_bar.should match(/\Anext \w{3} 07:00 - not run yet\z/)
    end
  end

  it "vouches for what a person types, save after save" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TEXT)
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_true
      win.app.vouchwin_type!("Doc: Counts.")
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_true
    end
  end

  it "vouches for nothing put into the buffer another way, though a person types after it" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_insert!(VOUCHWIN_TEXT)
      win.app.vouchwin_type!("Doc: Counts.")
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_false
    end
  end

  # The test harness's script calls an action by its name: no person's key.
  it "vouches for nothing an action fired by name put there" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TEXT)
      RaylibWidgets::Clipboard.write("Doc: Pasted by a script.")
      win.app.vouchwin_script_paste!
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_false
    end
  end
end

# A press on run opens the question for the recipe, and nothing is written
# or accepted by it.
private def vouchwin_asks_at_run(win : VouchWin, recipe : Burl::Note) : Nil
  win.app.vouchwin_reveal!(recipe.id)
  win.app.vouchwin_open!(recipe.id)
  before = win.notes.all.map { |n| {n.id, n.title, n.body, n.archived?} }
  win.app.recipe_bar_act!("recipe-run")
  win.app.vouchwin_panel.should eq(Burl::UI::App::RecipePanel::Accept)
  win.notes.all.map { |n| {n.id, n.title, n.body, n.archived?} }.should eq(before)
  win.accepted?(recipe).should be_false
  win.app.recipe_bar_act!("recipe-close")
end

# A person opens the note, types at its end and saves: the recipe still asks.
private def vouchwin_still_asks_after_typing(win : VouchWin, recipe : Burl::Note) : Nil
  win.app.vouchwin_reveal!(recipe.id)
  win.app.vouchwin_open!(recipe.id)
  win.app.vouchwin_caret_end!
  win.app.vouchwin_type!(" Typed.")
  win.app.vouchwin_save!
  win.body(recipe).should contain("Typed.")
  win.accepted?(recipe).should be_false
end

# A recipe the person typed here, so this computer has accepted it.
private def vouchwin_typed_recipe(win : VouchWin, text : String) : Burl::Note
  recipe = win.recipe
  win.app.vouchwin_reveal!(recipe.id)
  win.app.vouchwin_open!(recipe.id)
  win.app.vouchwin_type!(text)
  win.app.vouchwin_save!
  win.accepted?(recipe).should be_true
  recipe
end

# A published copy of the notebook with `edit` made in it, and its path.
private def vouchwin_copy(win : VouchWin, &edit : Burl::Database ->) : String
  win.db.save
  path = File.join(File.dirname(ENV["BURL_UI_SETTINGS"]), "copy.burl")
  win.db.publish_copy_to(path)
  copy = Burl::Database.open(path)
  begin
    edit.call(copy)
    copy.save
  ensure
    copy.close
  end
  path
end

# The received copy at `path`, previewed and applied in the window.
private def vouchwin_apply(win : VouchWin, path : String) : Nil
  win.app.preview_copy!(path)
  win.app.apply_merge_preview!
end

# A recipe the person typed, whose line 2 both they and a received copy then
# changed: the copy's change waits for an answer.
private def vouchwin_contested(win : VouchWin) : Burl::Note
  recipe = vouchwin_typed_recipe(win, "Recipe: Count\nDoc: Base.")
  path = vouchwin_copy(win) do |copy|
    blocks = Burl::Blocks.new(copy.db)
    blocks.set_text(blocks.of(recipe.id)[1].stable_id, "Doc: Base. Theirs.")
    nil
  end
  win.app.vouchwin_open!(recipe.id)
  win.app.vouchwin_caret_end!
  win.app.vouchwin_type!(" Mine.")
  win.app.vouchwin_save!
  win.accepted?(recipe).should be_true
  vouchwin_apply(win, path)
  win.body(recipe).should eq("Recipe: Count\nDoc: Base. Mine.")
  recipe
end

describe "text the window writes that no person typed vouches for no recipe" do
  it "asks after a waiting proposal is taken in the proposals pane" do
    vouch_window do |win|
      recipe = vouchwin_contested(win)
      win.app.spec_run_script_step("open-proposals")
      row = win.app.proposal_waiting.find! { |r| r.theirs_text == "Doc: Base. Theirs." }
      win.app.proposal_answer!(row.id, Burl::Conflicts::Resolution::Theirs)
      win.body(recipe).should eq("Recipe: Count\nDoc: Base. Theirs.")
      win.accepted?(recipe).should be_false
      win.app.close_proposals!
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  it "asks after theirs is taken in the conflicts panel" do
    vouch_window do |win|
      recipe = vouchwin_contested(win)
      win.db.db.exec("UPDATE imports SET state = 'accepted' WHERE state = 'open'")
      win.app.open_conflicts!
      win.app.spec_actions["conflict-take-theirs"].call
      win.body(recipe).should eq("Recipe: Count\nDoc: Base. Theirs.")
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  it "asks after a merge is confirmed, though a person typed in the merge" do
    vouch_window do |win|
      recipe = vouchwin_contested(win)
      win.db.db.exec("UPDATE imports SET state = 'accepted' WHERE state = 'open'")
      win.app.open_conflicts!
      win.app.spec_actions["conflict-edit"].call
      win.app.vouchwin_merge_type!(" Merged.")
      win.app.spec_actions["merge-confirm"].call
      win.body(recipe).should contain("Merged.")
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  # An assistant's write from a stale reading is filed beside the person's
  # line, and the line's card takes it.
  it "asks after another writer's filed line is taken from the line's card" do
    vouch_window do |win|
      recipe = vouchwin_typed_recipe(win, "Recipe: Count\nDoc: Base.")
      base = win.notes.blocks.of(recipe.id)
      win.app.vouchwin_caret_end!
      win.app.vouchwin_type!(" Mine.")
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_true
      win.notes.merge_body(recipe.id, "Recipe: Count\nDoc: Base. Theirs.", base)
      win.app.vouchwin_reveal!(recipe.id)
      win.app.vouchwin_open!(recipe.id)
      win.app.open_line_conflict!(base[1].stable_id)
      win.app.resolve_line_conflict!(1)
      win.body(recipe).should eq("Recipe: Count\nDoc: Base. Theirs.")
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  it "asks after a saved version of the note is rolled back to" do
    vouch_window do |win|
      recipe = win.recipe
      win.notes.set_body(recipe.id, "Recipe: Count\nDoc: Theirs.")
      seq = Burl::NoteHistory.list(win.db.db, win.db.merkle, recipe.stable_id).first.entry.seq
      win.notes.set_body(recipe.id, "")
      win.app.vouchwin_reveal!(recipe.id)
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!("Recipe: Count\nDoc: Mine.")
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_true
      item = win.app.history_items.find! { |i| i.entry.seq == seq }
      win.app.roll_back_history_entry!(item)
      win.body(recipe).should eq("Recipe: Count\nDoc: Theirs.")
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  # A restore writes no text: what it must not do is accept what comes back.
  it "asks after a note is restored from Deleted by its menu" do
    vouch_window do |win|
      recipe = win.recipe
      win.notes.set_body(recipe.id, "Recipe: Count\nDoc: Theirs.")
      Burl::Deleted.trash!(win.notes, recipe.id)
      win.app.vouchwin_reveal!(recipe.id)
      win.app.spec_context_menu_action!("restore-deleted")
      Burl::Deleted.deleted?(win.notes, recipe.id).should be_false
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  it "asks after a note is dragged out of the Archive" do
    vouch_window do |win|
      recipe = win.recipe
      win.notes.set_body(recipe.id, "Recipe: Count\nDoc: Theirs.")
      Burl::Archive.archive!(win.notes, recipe.id)
      win.app.vouchwin_drag_to_top!(recipe.id)
      win.notes.find(recipe.id).not_nil!.archived?.should be_false
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  # The window makes a note from a template only as a recipe's step, which is
  # also a run that writes a recipe's text.
  it "asks of a recipe note that a run made from a template" do
    vouch_window do |win|
      win.notes.create(nil, "Place")
      win.notes.create(nil, "Tmpl", "Recipe: Count\n  Archive [[Place]]", format: "recipe")
      runner = win.notes.create(nil, "Runner",
        "Recipe: Runner\n  Make note \"Copy\" under [[Place]] from template [[Tmpl]]", format: "recipe")
      win.app.vouchwin_window!
      win.app.vouchwin_reveal!(runner.id)
      win.app.vouchwin_open!(runner.id)
      win.app.spec_accept_recipe!.should be_true
      win.app.recipe_bar_act!("recipe-run")
      made = win.notes.all.find! { |n| n.title == "Copy" }
      made.format.should eq("recipe")
      made.body.should contain("Archive [[Place]]")
      win.accepted?(made).should be_false
      vouchwin_asks_at_run(win, made)
      vouchwin_still_asks_after_typing(win, made)
    end
  end

  it "asks of a recipe whose link a run's rename rewrote" do
    vouch_window do |win|
      win.notes.create(nil, "Z")
      other = win.notes.create(nil, "Other", "Recipe: Other\n  Archive [[Z]]", format: "recipe")
      runner = win.notes.create(nil, "Runner", "Recipe: Runner\n  Rename [[Z]] to \"Z2\"", format: "recipe")
      before = win.body(other)
      win.app.vouchwin_window!
      win.app.vouchwin_reveal!(runner.id)
      win.app.vouchwin_open!(runner.id)
      win.app.spec_accept_recipe!.should be_true
      win.app.recipe_bar_act!("recipe-run")
      win.notes.all.any? { |n| n.title == "Z2" }.should be_true
      win.body(other).should_not eq(before)
      win.accepted?(other).should be_false
      vouchwin_asks_at_run(win, other)
      vouchwin_still_asks_after_typing(win, other)
    end
  end

  # What is accepted is the text with each link resolved to its note, so a
  # rename that only rewrites the link changes nothing that was accepted.
  it "asks nothing of a recipe accepted here whose link a run's rename rewrote" do
    vouch_window do |win|
      win.notes.create(nil, "Z")
      other = win.notes.create(nil, "Other", "Recipe: Other\n  Archive [[Z]]", format: "recipe")
      runner = win.notes.create(nil, "Runner", "Recipe: Runner\n  Rename [[Z]] to \"Z2\"", format: "recipe")
      win.app.vouchwin_window!
      {other, runner}.each do |note|
        win.app.vouchwin_reveal!(note.id)
        win.app.vouchwin_open!(note.id)
        win.app.spec_accept_recipe!.should be_true
      end
      before = win.body(other)
      win.app.recipe_bar_act!("recipe-run")
      win.body(other).should_not eq(before)
      win.accepted?(other).should be_true
      win.app.vouchwin_reveal!(other.id)
      win.app.vouchwin_open!(other.id)
      win.app.recipe_bar_act!("recipe-run")
      win.app.vouchwin_panel.should_not eq(Burl::UI::App::RecipePanel::Accept)
      win.notes.all.find! { |n| n.title == "Z2" }.archived?.should be_true
    end
  end

  it "asks after a received copy's recipe text is applied" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_reveal!(recipe.id)
      path = vouchwin_copy(win) do |copy|
        Burl::Notes.new(copy.db).set_body(recipe.id, "Recipe: Count\nDoc: Theirs.")
      end
      vouchwin_apply(win, path)
      win.body(recipe).should contain("Doc: Theirs.")
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  it "asks after a file dropped on the window puts its tag into the recipe" do
    vouch_window do |win|
      recipe = vouchwin_typed_recipe(win, VOUCHWIN_TEXT)
      path = File.join(File.dirname(ENV["BURL_UI_SETTINGS"]), "dropped.png")
      File.write(path, "png")
      win.app.drop_file!(path)
      win.body(recipe).should contain("dropped.png")
      win.accepted?(recipe).should be_false
      vouchwin_still_asks_after_typing(win, recipe)
    end
  end

  # Undo is a person's key, but what it brings back here no person typed: a
  # script put it there, the person cut it, saved the empty note, and undid.
  it "vouches for nothing an undo brings back that no person typed" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      RaylibWidgets::Clipboard.write("Recipe: Count\nDoc: Pasted by a script.")
      win.app.vouchwin_script_paste!
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_false
      win.app.vouchwin_chord!("accel+A")
      win.app.vouchwin_chord!("accel+X")
      win.app.vouchwin_save!
      win.body(recipe).should eq("")
      win.app.vouchwin_chord!("accel+Z")
      win.app.vouchwin_save!
      win.body(recipe).should contain("Pasted by a script.")
      win.accepted?(recipe).should be_false
    end
  end
end

# Condition b: the note was changed or blanked under the open buffer. What the
# person typed lands, over text they were never asked about.
describe "a save over a note that is no longer what the buffer was built on" do
  it "vouches for nothing when another writer blanked the note" do
    vouch_window do |win|
      recipe = win.recipe
      win.notes.set_body(recipe.id, "Recipe: Count\nDoc: Theirs.")
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_chord!("accel+A")
      win.app.vouchwin_type!("Recipe: Tally\nDoc: Theirs, edited.")
      win.notes.set_body(recipe.id, "")
      win.app.vouchwin_save!
      win.body(recipe).should eq("Recipe: Tally\nDoc: Theirs, edited.")
      win.accepted?(recipe).should be_false
    end
  end

  it "vouches for nothing when another writer put the accepted text back" do
    vouch_window do |win|
      recipe = vouchwin_typed_recipe(win, "Recipe: Count\nDoc: Base.")
      win.notes.set_body(recipe.id, "Recipe: Count\nDoc: Theirs.")
      win.app.vouchwin_reveal!(recipe.id)
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_chord!("accel+A")
      win.app.vouchwin_type!("Recipe: Tally\nDoc: Theirs, edited.")
      win.notes.set_body(recipe.id, "Recipe: Count\nDoc: Base.")
      win.app.vouchwin_save!
      win.body(recipe).should contain("edited.")
      win.accepted?(recipe).should be_false
    end
  end
end

describe "what a person pastes or picks in the window vouches for a recipe" do
  it "vouches for a paste by its key" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      RaylibWidgets::Clipboard.write("Recipe: Count\nDoc: Pasted.")
      win.app.vouchwin_chord!("accel+V")
      win.app.vouchwin_save!
      win.body(recipe).should contain("Doc: Pasted.")
      win.accepted?(recipe).should be_true
    end
  end

  it "vouches for a step picked from the recipe completer" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_window!
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TEXT + "  Arch")
      win.app.vouchwin_complete!
      win.app.recipe_complete_open?.should be_true
      win.app.vouchwin_complete_click!
      win.app.vouchwin_save!
      win.body(recipe).should contain("Archive")
      win.accepted?(recipe).should be_true
    end
  end

  it "vouches for a note picked from the link list" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_window!
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TEXT + "  Archive [[Lo")
      win.app.vouchwin_links!
      win.app.link_picker_open?.should be_true
      win.app.vouchwin_link_enter!
      win.app.vouchwin_save!
      win.body(recipe).should contain("[[Log")
      win.accepted?(recipe).should be_true
    end
  end

  it "vouches for a word picked from the spell menu" do
    vouch_window do |win|
      recipe = win.recipe
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!("Recipe: Cuont")
      win.app.vouchwin_spell_pick!(8, "Cuont", "Count")
      win.app.vouchwin_save!
      win.body(recipe).should eq("Recipe: Count")
      win.accepted?(recipe).should be_true
    end
  end
end

class Burl::UI::App
  # The editor left, then the triggered check's frames, far enough apart to
  # pass any wait and floor.
  def vouchwin_leave_and_check! : Nil
    @mode = Mode::Tree
    vouchwin_check!
  end

  def vouchwin_check! : Nil
    5.times do
      @elapsed += 60.0
      @trigger_wake = 0_i64
      drain_queue!
      run_due_recipes!
      run_triggered_recipes!
    end
  end
end

private def vouchwin_watching(&)
  state = ENV["XDG_STATE_HOME"]?
  vouch_window do |win|
    ENV["XDG_STATE_HOME"] = File.join(File.dirname(ENV["BURL_UI_SETTINGS"]), "state")
    trial = win.notes.create(nil, "Trial").id
    win.notes.create(trial, "Before", body: "there already")
    log = win.notes.children(nil).find! { |n| n.title == "Log" }
    yield win, win.recipe, log, trial
  ensure
    state ? (ENV["XDG_STATE_HOME"] = state) : ENV.delete("XDG_STATE_HOME")
  end
end

private VOUCHWIN_TRIGGERED = "Recipe: Count\n  Trigger: the notes under [[Trial]] change\n  Add text \"ran\" to [[Log]]"

describe "a recipe a typed save accepted, and what it watches" do
  # As at a read and accept: what was there starts nothing.
  it "runs for nothing that was there when it was accepted" do
    vouchwin_watching do |win, recipe, log, _|
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TRIGGERED)
      win.app.vouchwin_save!
      win.accepted?(recipe).should be_true
      win.app.vouchwin_leave_and_check!
      win.body(log).should eq("")
    end
  end

  it "runs for nothing that was there when its Trigger line was typed into an accepted recipe" do
    vouchwin_watching do |win, recipe, log, _|
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!("Recipe: Count\n  Add text \"ran\" to [[Log]]")
      win.app.vouchwin_save!
      win.app.vouchwin_caret_first_line_end!
      # The new line takes the first line's indent, which is none.
      win.app.vouchwin_type!("\n  Trigger: the notes under [[Trial]] change")
      win.app.vouchwin_save!
      win.body(recipe).should eq(VOUCHWIN_TRIGGERED)
      win.accepted?(recipe).should be_true
      win.app.vouchwin_leave_and_check!
      win.body(log).should eq("")
    end
  end

  it "runs after a change made under the watched note once it was accepted, and not before the note is left" do
    vouchwin_watching do |win, recipe, log, trial|
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!(VOUCHWIN_TRIGGERED)
      win.app.vouchwin_save!
      win.notes.create(trial, "After", body: "new")
      sleep 500.milliseconds # past the wait after a change
      win.app.vouchwin_check!
      win.body(log).should eq("")
      win.app.vouchwin_leave_and_check!
      win.body(log).should eq("ran")
    end
  end
end

class Burl::UI::App
  @vouchwin_ahead : Time::Span = 0.seconds

  def schedule_now : Time
    previous_def + @vouchwin_ahead
  end

  def vouchwin_later!(by : Time::Span) : Nil
    @vouchwin_ahead += by
  end

  def vouchwin_over!(mode : Symbol) : Nil
    @mode = case mode
            when :search       then Mode::Search
            when :find         then Mode::Find
            when :settings     then Mode::Settings
            when :help         then Mode::Help
            when :context_menu then Mode::ContextMenu
            else                    Mode::SectionMenu
            end
  end

  # Every due check and triggered check, the editor left as it is.
  def vouchwin_frames! : Nil
    5.times do
      @elapsed += 60.0
      @trigger_wake = 0_i64
      drain_queue!
      due_frames!
      run_triggered_recipes!
    end
  end
end

# A recipe with both a time and a watched note, typed and still in the editor,
# its time passed and a change landed under the note.
private def vouchwin_due_in_editor(&)
  vouchwin_watching do |win, recipe, log, trial|
    win.app.vouchwin_open!(recipe.id)
    win.app.vouchwin_type!("Recipe: Count\n  Schedule: every day at 07:00\n" \
                           "  Trigger: the notes under [[Trial]] change\n  Add text \"ran\" to [[Log]]")
    win.app.vouchwin_save!
    win.accepted?(recipe).should be_true
    win.notes.create(trial, "After", body: "new")
    sleep 500.milliseconds # past the wait after a change
    win.app.vouchwin_later!(2.days)
    yield win, log
  end
end

describe "a recipe still open in the editor" do
  it "does not start, by its time or a change, until the note is left, and then runs once" do
    vouchwin_due_in_editor do |win, log|
      win.app.vouchwin_frames!
      win.body(log).should eq("")
      win.app.vouchwin_leave_and_check!
      win.body(log).lines.uniq.should eq(["ran"])
    end
  end

  {% for over in [:search, :find, :settings, :help, :context_menu, :section_menu] %}
    it "does not start under " + {{ over.id.stringify }} + " opened over the editor" do
      vouchwin_due_in_editor do |win, log|
        win.app.vouchwin_frames!
        win.app.vouchwin_over!({{ over }})
        win.app.vouchwin_frames!
        win.body(log).should eq("")
      end
    end
  {% end %}

  it "does not start while the link list is open in the editor" do
    vouchwin_due_in_editor do |win, log|
      win.app.vouchwin_window!
      win.app.vouchwin_caret_end!
      win.app.vouchwin_type!("\n  Archive [[Lo")
      win.app.vouchwin_links!
      win.app.link_picker_open?.should be_true
      win.app.vouchwin_frames!
      win.body(log).should eq("")
    end
  end

  it "does not start under search opened while a save waited for the lock" do
    vouchwin_due_in_editor do |win, log|
      DB.open("sqlite3://#{URI.encode_path(win.app.vouchwin_path)}") do |holder|
        holder.using_connection do |conn|
          conn.exec "BEGIN IMMEDIATE"
          # A write to another note waits: the recipe stays accepted.
          begin
            Burl::WriteTransaction.with_busy_timeout(0) { win.notes.create(nil, "Other") }
          rescue Burl::Queued
          end
          win.app.queue_waiting?.should be_true
          win.app.vouchwin_frames!
          win.app.vouchwin_over!(:search)
          conn.exec "ROLLBACK"
        end
      end
      win.app.vouchwin_frames!
      win.app.queue_waiting?.should be_false
      win.body(log).should eq("")
      win.app.vouchwin_leave_and_check!
      win.body(log).lines.uniq.should eq(["ran"])
    end
  end

  # A step whose narrowing is not typed yet is a whole recipe. It waits too,
  # and once left runs as it stands.
  it "holds a half-written Delete while it is typed" do
    vouchwin_watching do |win, recipe, _, trial|
      old = win.notes.create(nil, "Old").id
      win.app.vouchwin_open!(recipe.id)
      win.app.vouchwin_type!("Recipe: Count\n  Trigger: the notes under [[Trial]] change\n  Delete [[Old]]")
      win.app.vouchwin_save!
      win.notes.create(trial, "After", body: "new")
      sleep 500.milliseconds
      win.app.vouchwin_frames!
      win.notes.find(old).not_nil!.deleted?.should be_false
      win.app.vouchwin_leave_and_check!
      win.notes.find(old).not_nil!.deleted?.should be_true
    end
  end
end
