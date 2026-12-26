require "./spec_helper"
require "./support/app_helpers"

# Plan 430, slice 4a: the RUN bar's "a verb it calls changed" and the read
# and accept panel, asked of the app directly. Each `rv_` helper is this
# file's own: every ui spec compiles into one binary.
class Burl::UI::App
  # Selects the note and loads its body, as `paste_follow_spec.cr`'s
  # `pf_load_other!` does (found: a `down` step alone left no body loaded,
  # so the RUN bar was not shown and neither example's fixture fired).
  def rv_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  def rv_window!(height : Int32 = 800) : Nil
    @window_w = 1280
    @window_h = height
    apply_pane_row!(@splitter.position)
  end

  # Read and accept, then accept: the panel opens over a reach that fits
  # it, so its end is on screen at once and "accept" is live.
  def rv_accept! : Nil
    recipe_accept!
    recipe_accept_confirm!
  end

  # What the footer says last.
  def rv_status : String?
    @link_status
  end
end

# Run and step through wait for an acceptance only while this is on
# (ACCEPTOFF); the examples of the gate itself turn it on for themselves.
private def rv_gated(&) : Nil
  Burl::Recipe::Acceptance.gates_runs = true
  yield
ensure
  Burl::Recipe::Acceptance.gates_runs = false
end

private RV_VERB = "Verb: Archive both {a: note} and {b: note}\n  Doc: Archives two notes.\n  a: The first.\n  b: The second.\n  Archive a\n  Archive b"

# The app on "Tidy", a recipe that calls the verb note on line 2 and then
# renames Z, with its body loaded; the verb note, the recipe and Z.
private def rv_app(db : Burl::Database, notes : Burl::Notes) : {Burl::UI::App, Burl::Note, Burl::Note, Burl::Note}
  recipe = notes.create(nil, "Tidy", "Recipe: Tidy\n  Archive both [[X]] and [[Y]]\n  Rename [[Z]] to \"Z2\"", format: "recipe")
  verb = notes.create(nil, "Archive both", RV_VERB, format: "recipe")
  notes.create(nil, "X")
  notes.create(nil, "Y")
  z = notes.create(nil, "Z")
  db.save
  app = Burl::UI::App.new(notes, db)
  app.rv_window!
  app.rv_load!(recipe.id)
  {app, verb, recipe, z}
end

describe "Plan 430 slice 4a, the app over a changed verb note" do
  # Predicted: once the recipe is accepted, asking which verb changed
  # answers nothing and is kept; an edit to the verb note, written through
  # the app's own file, moves the commits the answer is kept under, so the
  # next ask names the verb and line 2. Asked before the edit on purpose:
  # a render script runs before any frame, so no scenario asks first, and
  # a kept answer that ignored writes (mutant U4) passed every one.
  it "names a verb changed after the recipe was accepted, past a kept answer" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, _, _ = rv_app(db, notes)
      app.recipe_run_bar?.should be_true
      app.rv_accept!
      # The fixture fired: the recipe is accepted, and nothing changed.
      rv_gated { app.recipe_run_bar_parts[2].should eq("accepted on this machine") }
      app.recipe_changed_verb.should be_nil
      notes.set_body(verb.id, RV_VERB + "\n  # tidier")
      app.recipe_changed_verb.should eq({verb.id, 2})
    end
  end

  # Predicted: read and accept after the verb changed opens the panel, and
  # the verb's heading says it changed, in the changed ink (frame
  # vn-accept-transitive). Without the words (mutant U5) every scenario
  # passed: none opened the panel over a changed verb.
  it "marks the changed verb in the read and accept panel" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, _, _ = rv_app(db, notes)
      app.rv_accept!
      notes.set_body(verb.id, RV_VERB + "\n  # tidier")
      app.recipe_accept!
      # The fixture fired: the panel is open over a reach that changed.
      app.recipe_run_bar_parts[0].should eq("read and accept")
      app.recipe_accept_lines.should contain({0, "Archive both   (Archive both)   changed since you accepted it", :changed})
    end
  end

  # Note 3044: what a person accepts says that it reads everything.
  it "says in the read and accept panel that a recipe reads the whole notebook" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _, recipe, _ = rv_app(db, notes)
      line = {0, "Reads the whole notebook.", :ink}
      app.recipe_accept!
      app.recipe_accept_lines.should_not contain(line)
      notes.create(nil, "Roadmap")
      notes.set_body(recipe.id, "Recipe: Tidy\n  Find note linking to [[Roadmap]] as pages")
      wide = Burl::UI::App.new(notes, db)
      wide.rv_window!
      wide.rv_load!(recipe.id)
      wide.recipe_accept!
      wide.recipe_accept_lines.should contain(line)
      wide.recipe_accept_lines.map(&.[1]).none?(&.starts_with?("It may change")).should be_true
      notes.set_body(recipe.id, "Recipe: Tidy\n  Limit: 500 found notes\n  Find note linking to [[Roadmap]] as pages")
      raised = Burl::UI::App.new(notes, db)
      raised.rv_window!
      raised.rv_load!(recipe.id)
      raised.recipe_accept!
      raised.recipe_accept_lines.should contain({0, "It may change 500 found notes in one run. The usual limit is 100.", :changed})
    end
  end

  # Note 3044: a recipe that reads the whole notebook is read before it is
  # accepted, with no verb note to make it so, and what the panel shows is
  # what would be accepted.
  it "opens read and accept for a recipe that only finds across the notebook" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Roadmap")
      recipe = notes.create(nil, "Look", "Recipe: Look\n  Find note linking to [[Roadmap]] as pages", format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.rv_window!
      app.rv_load!(recipe.id)
      app.recipe_accept_confirm!
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_false
      app.rv_status.should eq("This recipe reads the whole notebook. Read it to the end, then accept.")
      app.recipe_accept!
      app.recipe_run_bar_parts[0].should eq("read and accept")
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_false
      app.recipe_accept_lines.should contain({0, "Reads the whole notebook.", :ink})
      app.recipe_accept_confirm!
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_true
    end
  end

  # Predicted (burl-support2's break pass, F2): a run paused after the
  # call, its verb note then edited by another writer and the recipe
  # accepted again by a route that is not this bar (as an agent or another
  # device would), refuses to go on: its verb steps were planned from the
  # old text, and what was accepted is the new. Z is not renamed, and the
  # footer says why. Before, the plan hash covered the recipe's own text
  # only, so the run went on with the old steps.
  it "refuses to continue a paused run whose verb note changed, however it was accepted" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, recipe, z = rv_app(db, notes)
      app.rv_accept!
      app.recipe_step!
      # The fixture fired: the run is paused after the call, Z untouched.
      app.recipe_run_state.not_nil!.run.not_nil!.status.paused?.should be_true
      notes.set_body(verb.id, RV_VERB + "\n  # tidier")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accept!(recipe.id)
      acceptance.accepted?(recipe.id).should be_true
      app.recipe_run!
      notes.find(z.id).not_nil!.title.should eq("Z")
      app.rv_status.should eq("The recipe, or a verb note it calls, changed since this run started: stop it, or run it fresh.")
    end
  end

  # Predicted (F2, the bar's own route): with a run paused, the accept
  # action is refused even when dispatched by name, past the panel that
  # refuses it, and nothing is accepted.
  it "refuses to accept while a run is paused, by the action's own name" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, recipe, _ = rv_app(db, notes)
      app.rv_accept!
      app.recipe_step!
      app.recipe_run_state.not_nil!.run.not_nil!.status.paused?.should be_true
      notes.set_body(verb.id, RV_VERB + "\n  # tidier")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      # The fixture fired: the edit un-accepted the recipe.
      acceptance.accepted?(recipe.id).should be_false
      app.recipe_accept_confirm!
      acceptance.accepted?(recipe.id).should be_false
      app.rv_status.should eq("A run is paused: continue or stop it first.")
    end
  end
end

# Paul, on plan 430's slice 4a question: "Dim them in both unaccepted
# states, 'not accepted' and 'a verb it calls changed'".
describe "Plan 430 slice 4a, the RUN bar's dimmed buttons" do
  # Predicted: never accepted, step through and run are dimmed and preview
  # is not; accepted, none is; the verb then changed, the two are dimmed
  # again. The bar's own words are asserted first, so each state is the
  # one named.
  it "dims step through and run while the recipe is not accepted, for either reason" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, _, _ = rv_app(db, notes)
      rv_gated do
        right = app.recipe_run_bar_parts[2]
        right.should eq("not accepted")
        app.recipe_run_dimmed?("recipe-step", right).should be_true
        app.recipe_run_dimmed?("recipe-run", right).should be_true
        app.recipe_run_dimmed?("recipe-preview", right).should be_false
        app.rv_accept!
        right = app.recipe_run_bar_parts[2]
        right.should eq("accepted on this machine")
        app.recipe_run_dimmed?("recipe-step", right).should be_false
        app.recipe_run_dimmed?("recipe-run", right).should be_false
        notes.set_body(verb.id, RV_VERB + "\n  # tidier")
        right = app.recipe_run_bar_parts[2]
        right.should eq("a verb it calls changed")
        app.recipe_run_dimmed?("recipe-step", right).should be_true
        app.recipe_run_dimmed?("recipe-run", right).should be_true
      end
    end
  end
end

# A verb note far taller than the accept panel: 40 comment lines under its
# steps.
private RV_TALL = RV_VERB + (1..40).map { |n| "\n  # #{n}. A line of explanation." }.join

# burl-support2's F3, and Paul's answer: "Scroll it ... 'accept' is dimmed
# and refused until the end has been drawn once" (frames f3-scroll-top and
# f3-scroll-end).
describe "Plan 430 slice 4a, the accept panel over a reach taller than it" do
  # Predicted: a line breaks at its spaces, each piece as full as fits; a word
  # wider than the panel stays whole on a line of its own, with no empty line
  # before it. No window is open here, so the example gives the widths: a
  # character is one wide.
  it "breaks a long line at its spaces" do
    text = "Moves each open task to Today"
    {29 => [text],
     28 => ["Moves each open task to", "Today"],
     10 => ["Moves each", "open task", "to Today"],
      9 => ["Moves", "each open", "task to", "Today"],
      3 => ["Moves", "each", "open", "task", "to", "Today"]}.each do |room, lines|
      Burl::UI::App.wrap_words(text, room, &.size).should eq(lines)
    end
    Burl::UI::App.wrap_words("", 10, &.size).should eq([""])
  end

  # Predicted: opened, the panel shows its top with rows hidden below,
  # "accept" is dimmed and the bar says why, and accept refuses, accepting
  # nothing. PgDn to the end hides nothing below and makes it live; back
  # at the top it stays live; and accept then accepts.
  it "refuses accept until the end has been on screen, then keeps it live" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, recipe, _ = rv_app(db, notes)
      notes.set_body(verb.id, RV_TALL)
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      app.recipe_accept!
      _, _, above, below = app.recipe_accept_window
      # The fixture fired: the panel is open and its end is hidden.
      app.recipe_run_bar_parts[0].should eq("read and accept")
      above.should eq(0)
      below.should be > 0
      app.recipe_run_bar_parts[2].should eq("read to the end to accept")
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_true
      app.recipe_accept_confirm!
      acceptance.accepted?(recipe.id).should be_false
      app.rv_status.should eq("Read to the end to accept: scroll the panel down.")
      pages = 0
      while app.recipe_accept_window[3] > 0 && pages < 20
        app.@actions["recipe-accept-page-down"].call
        pages += 1
      end
      pages.should be > 1
      _, _, above, below = app.recipe_accept_window
      below.should eq(0)
      above.should be > 0
      app.recipe_run_bar_parts[2].should eq("this recipe and 1 verb note")
      until app.recipe_accept_window[2].zero?
        app.@actions["recipe-accept-page-up"].call
      end
      app.recipe_accept_window[3].should be > 0
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_false
      app.recipe_accept_confirm!
      acceptance.accepted?(recipe.id).should be_true
    end
  end

  # Predicted: a verb it reaches changed after the end was seen starts it
  # over: dimmed again, and accept refuses.
  it "starts over when a verb it reaches changes after the end was seen" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, recipe, _ = rv_app(db, notes)
      notes.set_body(verb.id, RV_TALL)
      app.recipe_accept!
      app.recipe_accept_scroll!(1000).should be_true
      # The fixture fired: the end is on screen and accept is live.
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_false
      app.recipe_accept_window[0].should be > 0
      notes.set_body(verb.id, RV_TALL + "\n  # one more")
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_true
      # And back at its top: a scroll of nothing reads where it now is.
      app.recipe_accept_scroll!(0).should be_true
      app.recipe_accept_window[0].should eq(0)
      app.recipe_accept_confirm!
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_false
    end
  end

  # V3 (burl-support2's break pass on F3): another process writes a verb
  # note the recipe reaches after the end was seen and before accept is
  # clicked, with no frame between to poll the file's data version, so the
  # panel's kept lines still show the old text and accept is still live.
  # Predicted: accept refuses, says why, and records nothing; and the
  # control, the same read with no write, accepts.
  it "refuses to accept a verb note another process changed after the end was seen" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, recipe, _ = rv_app(db, notes)
      app.recipe_accept!
      # The fixture fired: the end is on screen at once and accept is live.
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_false
      other = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(other.db).set_body(verb.id, RV_VERB + "\n  # written elsewhere")
      ensure
        other.close
      end
      # The app has not seen the write: accept is still live.
      notes.find(verb.id).not_nil!.body.should contain("written elsewhere")
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_false
      app.recipe_accept_confirm!
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_false
      app.rv_status.should eq("A verb note changed after you read it: read it again, then accept.")
    end
  end

  it "accepts what was read when nothing changed after the end was seen" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _, recipe, _ = rv_app(db, notes)
      app.recipe_accept!
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_false
      app.recipe_accept_confirm!
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_true
    end
  end

  # Predicted: the accept action dispatched by name with no panel open, on
  # a recipe that reaches a verb note, refuses: nothing it accepts has been
  # on screen. The control: a recipe that reaches none accepts at once.
  it "refuses accept with the panel closed when the recipe reaches a verb note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, _, recipe, _ = rv_app(db, notes)
      app.recipe_accept_confirm!
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(recipe.id).should be_false
      app.rv_status.should eq("Open read and accept first: it shows the verb notes this accepts.")
    end
    # The control, in an app of its own, so the tree holds the note (found:
    # a note created after the app started was not in its tree, so nothing
    # loaded and nothing was accepted).
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plain = notes.create(nil, "Plain", "Recipe: Plain\n  Rename [[Z]] to \"Z3\"", format: "recipe")
      notes.create(nil, "Z")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.rv_window!
      app.rv_load!(plain.id)
      app.recipe_run_bar?.should be_true
      app.recipe_accept_confirm!
      Burl::Recipe::Acceptance.new(db.db, notes).accepted?(plain.id).should be_true
    end
  end

  # Predicted: PgDn and the wheel with the panel closed do nothing to it,
  # and the wheel over the open panel is the panel's.
  it "pages only while the panel is open" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, _, _ = rv_app(db, notes)
      notes.set_body(verb.id, RV_TALL)
      app.recipe_accept_scroll!(5).should be_false
      app.recipe_accept!
      top = app.recipe_run_top.not_nil!
      app.handle_recipe_accept_wheel(app.@body_pane_x + 50, top + 100, -1.0_f32).should be_true
      app.recipe_accept_window[0].should eq(3)
      app.handle_recipe_accept_wheel(app.@body_pane_x + 50, top - 100, -1.0_f32).should be_false
      app.recipe_accept_window[0].should eq(3)
    end
  end

  # burl-support2's V1. Predicted: on the shortest window burl allows
  # (500x300; a drawer takes height the same way), the panel starts at the
  # content area's top, not above it, so a reach that fits the full-height
  # panel but not this one is not "seen" on open: accept is dimmed and
  # refuses until it is paged to the end, and then accepts. Unclamped, the
  # panel's top sat off screen and the arithmetic counted its rows as drawn.
  it "on a short window, counts only the rows that are on screen" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      app, verb, recipe, _ = rv_app(db, notes)
      notes.set_body(verb.id, RV_VERB + (1..4).map { |n| "\n  # #{n}. A line." }.join)
      app.rv_window!(300)
      app.recipe_accept!
      visible = (app.content_h - 32 - 11) // 19
      rows = app.recipe_accept_rows.size
      # The fixture fired: the reach is taller than this window's panel and
      # no taller than the full-height panel's 21 rows.
      rows.should be > visible
      rows.should be <= 21
      app.recipe_run_top.not_nil!.should eq(0)
      app.recipe_accept_window[3].should be > 0
      app.recipe_run_dimmed?("recipe-accept-confirm", "").should be_true
      app.recipe_accept_confirm!
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes)
      acceptance.accepted?(recipe.id).should be_false
      app.recipe_accept_scroll!(1000)
      app.recipe_accept_window[3].should eq(0)
      app.recipe_accept_confirm!
      acceptance.accepted?(recipe.id).should be_true
    end
  end
end
