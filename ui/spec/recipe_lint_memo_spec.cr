require "./spec_helper"
require "./support/app_helpers"

# Plan 430, recipe-lint perf: the lint marks and the verb vocabulary are
# kept until something they read changes (`#recipe_inputs`), and not
# merely until the next commit. burl-screens measured the old keys, which
# held the commit counts, re-reading every note after a note's own body
# autosave: 22-46 ms on a 5,000-note notebook.
#
# Two properties, one per describe. The kept answer always equals a fresh
# one, over random edits made here and from a second connection (the MCP
# server, a drain) followed by the reload. And a note's own autosave keeps
# the vocabulary, which is the speed-up itself. Every `lp_` helper is this
# file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def lp_load!(id : Int64) : Nil
    @tree.select_item(id)
    reload_body_from_tree!
  end

  # The marks the frame would draw from, every row's (the line being
  # typed is held back only at draw time).
  def lp_lint_all : Hash(Int32, Array(Burl::Recipe::Issue))
    refresh_recipe_lint!
    @recipe_lint_all
  end

  # The problems alone. A step may set a name that nothing reads, which has
  # a gray note.
  def lp_problems : Array(String)
    lp_lint_all.values.flatten.reject(&.info).map(&.message)
  end

  def lp_text : String
    @body_editor.text
  end

  # Types `suffix` at the end of the last line and saves it through
  # `#flush_body!`, the autosave's own path (`#write_body!`), which is
  # where the digest is carried over the note's own write.
  def lp_type_and_save!(suffix : String) : Nil
    lp_type!(suffix)
    flush_body!
  end

  # Typing alone. A script step ends by sizing the CONTEXT column, which
  # since plan 430 VERBLINKS sizes CALLS and so reads the digest; a commit
  # made before this step is therefore one the digest has already seen.
  def lp_type!(suffix : String) : Nil
    run_script("edit-body") unless editing_body?
    last = @body_editor.line_count - 1
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(last, @body_editor.line(last).size))
    run_script("type:#{suffix}")
  end

  def lp_flush! : Nil
    flush_body!
  end

  def lp_inputs_when : {Int64, Int64, Int64}?
    @recipe_kept.inputs_when
  end
end

private LP_RECIPE = "Recipe: Lint memo\n  Archive both [[X]] and [[Y]]\n  Tidy up [[X]]\n  Rename [[Missing]] to \"M2\""

private def lp_verb(phrase : String) : String
  "Verb: #{phrase}\n  Doc: Tidies a note.\n  n: The note.\n  Archive n"
end

private LP_PHRASES = ["Tidy up {n: note}", "Tidy away {n: note}", "Archive both {a: note} and {b: note}"]

# A write from a second connection, then the reload the frame loop does
# when `PRAGMA data_version` moves. Same shape as app_trace_spec.cr's.
private def lp_elsewhere(db : Burl::Database, app : Burl::UI::App, &)
  other = Burl::Database.open(db.path)
  begin
    yield Burl::Notes.new(other.db)
  ensure
    other.close
  end
  app.spec_detect_external_change!
end

# The marks a fresh read would draw: problems and information marks
# (`Recipe.marks`), as the app keeps them. `Recipe.lint` leaves the
# information marks out, which equalled the kept marks only while the
# fixture made none; its verb archives, and since plan 430 backlog (h) a
# call to a verb that archives carries one.
private def lp_fresh(notes : Burl::Notes, id : Int64, text : String) : Hash(Int32, Array(Burl::Recipe::Issue))
  vocabulary = Burl::Recipe::Vocabulary.of(notes, {id, text})
  Burl::Recipe.marks(text, Burl::Recipe::FORMAT, vocabulary, id).group_by { |issue| issue.line - 1 }
end

describe "Plan 430 recipe-lint perf, the kept lint" do
  # Predicted: after every edit the app's kept marks equal a lint made
  # from scratch. Each step picks an edit, and whether it lands here or
  # from a second connection; a step of each kind changes what the lint
  # reads (a verb's phrase, title, kind or archived state, a link target's
  # title or existence, a markdown note) or changes nothing it reads (the
  # recipe's own autosave). The counts at the end say the fixture
  # fired: the marks really changed along the way, and the kept answer
  # was really reused, so the equality is not one fresh lint compared
  # with another.
  [11, 29, 47].each do |seed|
    it "equals a fresh lint after random edits here and elsewhere (seed #{seed})" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        recipe = notes.create(nil, "Lint memo", LP_RECIPE, format: "recipe")
        verb = notes.create(nil, "Tidy", lp_verb(LP_PHRASES[0]), format: "recipe")
        spare = notes.create(nil, "Tidy spare", lp_verb(LP_PHRASES[0]), format: "recipe")
        x = notes.create(nil, "X")
        notes.create(nil, "Y")
        plain = notes.create(nil, "Plain", "nothing")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.lp_load!(recipe.id)
        # The save binds the links that resolve to their notes' ids
        # (`[[X::<id>]]`), and [[Missing]] stays a title: so both of the
        # resolver's paths, by stable id and by title, are in the text.
        text = app.lp_text
        text.should contain("[[X::#{x.stable_id}]]")
        text.should contain("[[Missing]]")

        rng = Random.new(seed)
        created = [] of Int64
        spare_live = true
        seen = Set(String).new
        reused = 0
        vocab = app.recipe_vocabulary(recipe.id, text)
        60.times do |step|
          kind = rng.rand(11)
          here = rng.next_bool
          edit = ->(n : Burl::Notes) do
            case kind
            when 0 then n.set_body(recipe.id, app.lp_text) # the recipe's own autosave
            when 1 then n.set_body(plain.id, "plain #{rng.rand(1000)}")
            when 2 then n.set_body(verb.id, rng.next_bool ? lp_verb(LP_PHRASES.sample(rng)) : "Draft, no verb yet")
            when 3 then n.rename(verb.id, ["Tidy", "Tidy two", "Tidy three"].sample(rng))
            when 4 then n.rename(x.id, rng.next_bool ? "X" : "X gone #{step}")
            when 5 then created << n.create(nil, ["Missing", "Y", "X"].sample(rng)).id
            when 6
              if id = created.shift?
                n.delete(id)
              end
            when 7 then n.set_format(verb.id, rng.next_bool ? "markdown" : "recipe")
            when 8
              if spare_live
                Burl::Archive.archive!(n, spare.id)
                spare_live = false
              end
            end
            nil
          end
          if kind == 9
            # Typing, saved by the autosave's path.
            app.lp_type_and_save!(rng.next_bool ? " x" : " [[Y]]")
          elsif kind == 10
            # A commit that changes what the lint reads, then the note's
            # own save with no frame between: the save must not carry a
            # digest the first commit made stale.
            n = notes
            case rng.rand(3)
            when 0 then n.set_body(verb.id, rng.next_bool ? lp_verb(LP_PHRASES.sample(rng)) : "Draft, no verb yet")
            when 1 then n.rename(verb.id, ["Tidy", "Tidy two", "Tidy three"].sample(rng))
            else        created << n.create(nil, ["Missing", "Y", "X"].sample(rng)).id
            end
            app.lp_type_and_save!(" y")
          elsif here
            edit.call(notes)
          else
            lp_elsewhere(db, app) { |other| edit.call(other) }
          end

          # The editor's text as it is now, not the text loaded at the
          # start: a reload after an edit elsewhere puts the saved body
          # back, and a save binds [[Missing]] to an id once that note
          # exists (found: comparing against the first text failed on the
          # link's span alone).
          fresh = lp_fresh(notes, recipe.id, app.lp_text)
          app.lp_lint_all.should eq(fresh)
          seen << fresh.inspect
          now = app.recipe_vocabulary(recipe.id, app.lp_text)
          reused += 1 if now.same?(vocab)
          vocab = now
        end
        seen.size.should be > 2
        reused.should be > 5
      end
    end
  end
end

describe "Plan 430 recipe-lint perf, a note's own autosave" do
  # Predicted: the vocabulary object survives the note's own body commit,
  # for a markdown note (burl-screens' case: its body is never a verb's)
  # and for a recipe note (its saved body is left out of the inputs,
  # because the vocabulary reads it as typed). The control, in the same
  # body: a verb note's edit replaces it. Before this change both keys
  # held the commit count, and the first assertion failed.
  it "keeps the vocabulary over a markdown note's own autosave, not over a verb's edit" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      page = notes.create(nil, "Long page", "# Long page\n\nsome text")
      verb = notes.create(nil, "Tidy", lp_verb(LP_PHRASES[0]), format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      text = "# Long page\n\nsome text, typed"
      before = app.recipe_vocabulary(page.id, text)
      notes.set_body(page.id, text)
      app.recipe_vocabulary(page.id, text).should be(before)
      notes.set_body(verb.id, lp_verb(LP_PHRASES[1]))
      app.recipe_vocabulary(page.id, text).should_not be(before)
    end
  end

  # Predicted: a markdown note's headings name tables, with no mark to say
  # which note has one, so a write to any markdown note moves the inputs:
  # the step is marked when its table's heading goes, and clean again when
  # it is back. A write to a plain note moves nothing.
  it "lints again when another markdown note changes, for its headings name tables" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      table = "\n| Task | Date |\n|---|---|\n| x | y |"
      log = notes.create(nil, "Log", "## Filed#{table}", format: "markdown")
      plain = notes.create(nil, "Plain", "nothing", format: "plain")
      recipe = notes.create(nil, "Lint memo", %(Recipe: R\n  Find table named "Filed" in [[Log]] as f), format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.lp_load!(recipe.id)
      app.lp_problems.should be_empty
      digest = app.recipe_inputs(recipe.id)
      notes.set_body(plain.id, "something")
      app.recipe_inputs(recipe.id).should eq(digest)
      lp_elsewhere(db, app) { |other| other.set_body(log.id, "## Archive#{table}") }
      app.lp_problems.size.should eq 1
      notes.set_body(log.id, "## Filed#{table}")
      app.lp_problems.should be_empty
    end
  end

  it "keeps the vocabulary over a recipe note's own autosave" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = notes.create(nil, "Lint memo", LP_RECIPE, format: "recipe")
      notes.create(nil, "Tidy", lp_verb(LP_PHRASES[0]), format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      text = LP_RECIPE + "\n  Tidy up [[Y]]"
      before = app.recipe_vocabulary(recipe.id, text)
      notes.set_body(recipe.id, text)
      app.recipe_vocabulary(recipe.id, text).should be(before)
    end
  end

  # Predicted: the autosave's own path carries the digest over its
  # commits, so the next frame asks no query (measured: the query is
  # 11-20 ms on 5,000 notes). The control, in the same body: a rename
  # committed just before the save leaves the digest stale, so the save
  # does not carry it and the next ask reads the file again. The rename
  # sits between the typing and the save, so the digest has not seen it
  # when the save runs (see `#lp_type!`).
  it "carries the digest over the note's own save, and not over a commit before it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      recipe = notes.create(nil, "Lint memo", LP_RECIPE, format: "recipe")
      verb = notes.create(nil, "Tidy", lp_verb(LP_PHRASES[0]), format: "recipe")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.lp_load!(recipe.id)
      digest = app.recipe_inputs(recipe.id)
      before = db.commits
      app.lp_type_and_save!(" x")
      db.commits.should be > before # the fixture: the save committed
      app.lp_inputs_when.not_nil![2].should eq(db.commits)
      app.recipe_inputs(recipe.id).should be(digest)

      app.lp_type!(" y")
      notes.rename(verb.id, "Tidy two")
      app.lp_flush!
      app.lp_inputs_when.not_nil![2].should_not eq(db.commits)
      app.recipe_inputs(recipe.id).should_not eq(digest)
    end
  end
end
