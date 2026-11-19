require "./spec_helper"
require "./support/app_helpers"

# Plan 430, BUG UPCRASH (note 1550): leaving an edited verb note with the
# recipe completer open, then opening a shorter note, drew the stale list
# against that note's text and crashed burl-ui (`recipe_complete_anchor`
# reading a row the note did not have, an IndexError). A spec draws no
# frame, so it cannot crash here; it asserts the state the crash came
# from. Each `uc_` helper is this file's own: every ui spec compiles into
# one binary.
class Burl::UI::App
  def uc_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def uc_step(step : String) : Nil
    run_script(step)
  end

  def uc_window! : Nil
    @window_w = 1280
    @window_h = 800
    apply_pane_row!(@splitter.position)
  end

  # The raw flag the fix stops trusting alone.
  def uc_rc_flag : Bool
    @rc_open
  end

  def uc_mode : Mode
    @mode
  end

  # The close a frame makes at its start, which a spec has no frame to
  # run.
  def uc_frame_close! : Nil
    close_stale_recipe_complete!
  end

  def uc_editor_text : String
    @body_editor.text
  end

  def uc_set_mode!(mode : Mode) : Nil
    @mode = mode
  end

  # The editor's text replaced with no sync after it, as a route nobody
  # has found might.
  def uc_replace_editor!(text : String) : Nil
    @body_editor = RaylibWidgets::TextEditor.new(text)
  end

  def uc_row_in_range? : Bool
    recipe_complete_row_in_range?
  end
end

private UC_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

describe "BUG UPCRASH" do
  # Predicted: the pasted last line, "  # tidier", is read as a step being
  # typed with no match, so the list opens on the verb note (the fixture
  # firing: the raw flag is set after the save). Esc leaves the editor and
  # takes the list with it (`leave_body_editor!`), so no stale row is left
  # for a re-entry (burl-support2, F1), and after `up` nothing is open on
  # the next note. Before the fix the flag stayed set through Esc, and
  # `recipe_complete_open?` was that flag.
  it "does not count a list left by an edited note as open on the next" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = notes.create(nil, "Tidy the inbox",
        "Recipe: Tidy the inbox\n  Rename [[Inbox]] to \"Inbox {today}\" as box\n  Archive both box and [[Old]]", format: "recipe")
      verbs = notes.create(nil, "Verbs")
      notes.create(verbs.id, "Archive both", UC_VERB, format: "recipe")
      notes.create(nil, "Inbox")
      notes.create(nil, "Old")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.uc_window!
      app.uc_select!(recipe.id)
      steps = ["expand-all", "down", "down", "edit-body", "select-all",
               "clipboard:#{UC_VERB.gsub("\n", "\\n")}\\n  # tidier", "paste", "save"]
      steps.each { |step| app.uc_step(step) }
      # The fixture fired: the pasted last line opened the list.
      app.uc_rc_flag.should be_true
      app.uc_step("escape")
      app.uc_mode.should eq(Burl::UI::App::Mode::Tree)
      # Leaving the editor closed it, so nothing stale is left to draw
      # from on a re-entry (burl-support2, F1).
      app.uc_rc_flag.should be_false
      app.recipe_complete_open?.should be_false
      app.uc_step("up")
      app.recipe_complete_open?.should be_false
    end
  end

  # burl-coordinator's ask: the per-frame close must not over-close.
  # Predicted: with the list open while the verb note is still being
  # edited, the close a frame makes at its start leaves it open, flag and
  # all, on the note it was opened on. A close that ignored the editor
  # would shut every list mid-typing.
  it "keeps a list open while its editor is open" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      above = notes.create(nil, "Above")
      notes.create(nil, "Archive both", UC_VERB, format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.uc_window!
      app.uc_select!(above.id)
      # A step onto the verb note loads its body, as the render script
      # does; selecting the row alone does not (found: the paste went
      # into an empty editor and the list never opened).
      ["down", "edit-body", "select-all", "clipboard:#{UC_VERB.gsub("\n", "\\n")}\\n  # tidier", "paste", "save"].each { |step| app.uc_step(step) }
      app.uc_mode.should eq(Burl::UI::App::Mode::EditBody)
      app.recipe_complete_open?.should be_true
      app.uc_frame_close!
      app.uc_rc_flag.should be_true
      app.recipe_complete_open?.should be_true
    end
  end

  # burl-support2's R1. Predicted: with the list open on the verb note's
  # seventh line and the buffer clean (saved), an external write shortens
  # the note; the frame's external-change poll reloads the editor's text
  # (the fixture firing: the editor holds the short text), and the list,
  # which is rows of the old text, is closed.
  it "closes the list when an external write replaces the editor's text" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      above = notes.create(nil, "Above")
      verb = notes.create(nil, "Archive both", UC_VERB, format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.uc_window!
      app.uc_select!(above.id)
      # A step onto the verb note loads its body, as the render script
      # does; selecting the row alone does not (found: the paste went
      # into an empty editor and the list never opened).
      ["down", "edit-body", "select-all", "clipboard:#{UC_VERB.gsub("\n", "\\n")}\\n  # tidier", "paste", "save"].each { |step| app.uc_step(step) }
      app.uc_rc_flag.should be_true
      short = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes."
      # A second connection, closed after, as another process would write.
      other_db = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other_db.db).set_body(verb.id, short)
      ensure
        other_db.close
      end
      app.spec_detect_external_change!
      app.uc_editor_text.should eq(short)
      app.uc_rc_flag.should be_false
    end
  end

  # burl-support2's R2. Predicted: a line conflict over the editor counts
  # as editing for other purposes, but the list belongs to the editor
  # itself, so the close a frame makes at its start shuts it there.
  it "closes the list in a line conflict over the editor" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      above = notes.create(nil, "Above")
      notes.create(nil, "Archive both", UC_VERB, format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.uc_window!
      app.uc_select!(above.id)
      # A step onto the verb note loads its body, as the render script
      # does; selecting the row alone does not (found: the paste went
      # into an empty editor and the list never opened).
      ["down", "edit-body", "select-all", "clipboard:#{UC_VERB.gsub("\n", "\\n")}\\n  # tidier", "paste", "save"].each { |step| app.uc_step(step) }
      app.uc_rc_flag.should be_true
      app.uc_set_mode!(Burl::UI::App::Mode::LineConflict)
      app.uc_frame_close!
      app.uc_rc_flag.should be_false
    end
  end

  # burl-coordinator's last line of defence. Predicted: the editor's text
  # shrinks under an open list with no sync (a route nobody has found);
  # accepting the list does not raise, it closes the list.
  it "closes, rather than raising, when the list's row is past the text" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      above = notes.create(nil, "Above")
      notes.create(nil, "Archive both", UC_VERB, format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.uc_window!
      app.uc_select!(above.id)
      # A step onto the verb note loads its body, as the render script
      # does; selecting the row alone does not (found: the paste went
      # into an empty editor and the list never opened).
      ["down", "edit-body", "select-all", "clipboard:#{UC_VERB.gsub("\n", "\\n")}\\n  # tidier", "paste", "save"].each { |step| app.uc_step(step) }
      app.recipe_complete_open?.should be_true
      app.uc_replace_editor!("Verb: Archive both {a: note} and {b: note}")
      # The guard every row-indexing reader asks first (the anchor that
      # crashed, and the three handlers): a row past the text answers no
      # and closes the list. Asked directly: a spec draws no frame, so the
      # anchor is not reached, and the handlers write on the cursor's row,
      # so accepting alone could not show the guard (mutant M6, the check
      # made always true, survived that version).
      app.uc_row_in_range?.should be_false
      app.uc_rc_flag.should be_false
      app.accept_recipe_complete!
    end
  end
end
