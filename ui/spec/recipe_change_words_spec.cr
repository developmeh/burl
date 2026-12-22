require "./spec_helper"
require "./support/app_helpers"

# The run panel's words for a note a step makes and a file a step moves
# (plan 430, backlog (u)). Before: a Make note step read "would create
# Journal > 2026-11-27" and never named its template, and a move read as
# two renames, the second with no old name. Every `cw_` helper is this
# file's own: every ui spec compiles into one binary.
class Burl::UI::App
  def cw_preview!(id : Int64) : Array(String)
    @tree.select_item(id)
    reload_body_from_tree!
    recipe_preview!
    recipe_preview_lines(recipe_run_state.not_nil!).map(&.[1])
  end
end

describe "the run panel's words for a made note and a moved file" do
  # Predicted: the made note by its own title, under its parent, and the
  # template it copies; its child under the new note; the template's
  # file copied into it. No line keeps the "create Journal > ..." form.
  it "says which note a Make note step makes, under which parent, and what it copies" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Journal")
      template = notes.create(nil, "Day template", body: "Plan")
      notes.create(template.id, "Evening", body: "Review")
      notes.attachments.add(template.id, "map.png", "png".to_slice)
      recipe = notes.create(nil, "Start", %(Recipe: Start\n  Make note "Day 1" under [[Journal]] from template [[Day template]]),
        format: "recipe")
      db.save
      lines = Burl::UI::App.new(notes, db).cw_preview!(recipe.id)
      lines.should contain("would make Day 1 under Journal, a copy of Day template")
      lines.should contain("would copy map.png from Day template to Day 1")
      lines.should contain("would make Evening under Journal > Day 1, a copy of Evening")
      lines.none?(&.includes?("would create")).should be_true
    end
  end

  # Predicted (REVIEW 2859, frame textblock-04): the text a step adds to a
  # note the step above makes is shown, with that note's title and line.
  it "shows the lines a step adds to a note not made yet" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Box")
      recipe = notes.create(nil, "Fill", "Recipe: Fill\n  Make markdown note \"New\" under [[Box]] as new\n" \
                                         "  Add text to new:\n    \"\"\"\n    | Note |\n    |---|\n    \"\"\"\n  Add text \"end\" to new", format: "recipe")
      db.save
      lines = Burl::UI::App.new(notes, db).cw_preview!(recipe.id)
      lines.should contain("would make New under Box")
      at = lines.index!("would add 2 lines to New, which line 2 makes:")
      lines[at + 1, 2].should eq ["| Note |", "|---|"]
      lines.should contain("would add 1 line to New, which line 2 makes:")
      lines.none?(&.includes?("known once")).should be_true
    end
  end

  # Predicted: the notes of a list that can hold no task are counted after
  # the tasks, and a list whose notes all can is not counted.
  it "says how many notes of a list a step passed over" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box")
      notes.create(box.id, "Inbox", body: "Call", format: "todotxt")
      notes.create(box.id, "Raw", body: "Call", format: "plain")
      recipe = notes.create(nil, "Make", "Recipe: Make\n  Notes of [[Box]] as pages\n  Tasks of pages as all\n" +
                                         "  Find table in pages as rows", format: "recipe")
      db.save
      lines = Burl::UI::App.new(notes, db).cw_preview!(recipe.id)
      lines.should contain("gives 2 notes: Inbox, Raw")
      lines.should contain("gives 1 task from 2 notes: Call; 1 cannot hold tasks")
      lines.should contain("gives 0 rows from 2 notes; 2 cannot hold tables")
    end
  end

  # Predicted: one line naming the file, where it leaves and where it
  # goes; no rename line with a blank name.
  it "says a Move attachment step moves the file from one note to another" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      notes.create(nil, "Screenshots")
      notes.attachments.add(inbox.id, "shelf.png", "png".to_slice)
      recipe = notes.create(nil, "File", %(Recipe: File\n  Move attachment "shelf.png" of [[Inbox]] to [[Screenshots]]),
        format: "recipe")
      db.save
      lines = Burl::UI::App.new(notes, db).cw_preview!(recipe.id)
      lines.should contain("would move shelf.png from Inbox to Screenshots")
      lines.none?(&.includes?("rename the attachment")).should be_true
    end
  end

  # Predicted: a lone leaving or arriving file, and a real rename, keep
  # their own words; only a pair with the same name is a move.
  it "keeps a rename a rename, and a lone file's coming or going as itself" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "A")
      b = notes.create(nil, "B")
      app = Burl::UI::App.new(notes, db)
      change = ->(id : Int64, before : String?, after : String?) { Burl::Verbs::Change.new(id, "attachment", before, after) }
      app.recipe_change_texts([change.call(a.id, "x.png", "y.png")]).should eq(["would rename the attachment x.png of A to y.png"])
      app.recipe_change_texts([change.call(a.id, "x.png", nil), change.call(b.id, nil, "z.png")])
        .should eq(["would remove x.png from A", "would add z.png to B"])
      app.recipe_change_texts([change.call(a.id, "x.png", nil), change.call(b.id, nil, "x.png")])
        .should eq(["would move x.png from A to B"])
    end
  end

  # Predicted: the recipe that loses a table, the table and its note.
  it "names the recipe a step would leave without its table" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      pay = notes.create(nil, "Pay")
      app = Burl::UI::App.new(notes, db)
      app.recipe_change_texts([Burl::Verbs::Change.new(pay.id, "table", "Notes", "Weekly")])
        .should eq(["would leave Weekly without the table Notes of Pay"])
    end
  end

  it "says how many open questions go with a note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan")
      app = Burl::UI::App.new(notes, db)
      app.recipe_change_texts([Burl::Verbs::Change.new(plan.id, "question", nil, "1 open question")])
        .should eq(["Plan has 1 open question"])
    end
  end

  # Predicted: a note moved out of one note's guidance and into another's
  # says both, by their titles (epic RECIPES 2, slice 4).
  it "says whose guidance a moved note leaves, and whose it comes under" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      page = notes.create(nil, "Page")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.recipe_change_texts([Burl::Verbs::Change.new(page.id, "guidance", "Work", nil),
                               Burl::Verbs::Change.new(page.id, "guidance", nil, "Rules")])
        .should eq(["would take Page out of the guidance of Work", "would put Page under the guidance of Rules"])
    end
  end

  it "says the line a remark would go on, and what it says" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      page = notes.create(nil, "Page")
      db.save
      app = Burl::UI::App.new(notes, db)
      app.recipe_change_texts([Burl::Verbs::Change.new(page.id, "remark", nil, "Ask Ana", line: 2)])
        .should eq(["would add a remark to line 3 of Page: Ask Ana"])
    end
  end

  it "says which task would move, and where to" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      board = notes.create(nil, "Board")
      app = Burl::UI::App.new(notes, db)
      app.recipe_change_texts([Burl::Verbs::Change.new(board.id, "moved", "Call Ana", "to Done"),
                               Burl::Verbs::Change.new(board.id, "moved", "Pay rent", "before Call Ana")])
        .should eq(["would move Call Ana to Done in Board", "would move Pay rent before Call Ana in Board"])
    end
  end

  it "says what would be deleted from a note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      plan = notes.create(nil, "Plan")
      Burl::UI::App.new(notes, db).recipe_change_texts([Burl::Verbs::Change.new(plan.id, "deleted", "Draft: x", nil)])
        .should eq(["would delete Draft: x from Plan"])
    end
  end
end
