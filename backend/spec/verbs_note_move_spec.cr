require "./spec_helper"

# Epic RECIPES 2, slice 4: `Move {x: note} under {parent: note}`, and the
# same for a list of notes (SPEC 4; note 2898). Each example says what was
# predicted.

private def nm_run(notes : Burl::Notes, steps : String, scheduled : Bool = false) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.lint(body, "recipe", vocabulary, recipe.id).map(&.message).should be_empty
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 22), pressed: !scheduled)
end

private def nm_titles(notes : Burl::Notes, parent : Int64?) : Array(String)
  notes.children(parent).map(&.title)
end

private def nm_reasons(run : Burl::Recipe::Run) : Array(String)
  run.records.compact_map(&.reason)
end

describe "Move a note under another" do
  # Predicted: last among the new parent's notes, with what is under it, and
  # the undo puts it back between the two it stood between.
  it "goes last under the parent with its own notes, and back to its place" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      ids = {"One", "Two", "Three"}.map { |title| notes.create(box, title).id }
      notes.create(ids[1], "Under two")
      old = notes.create(nil, "Old").id
      notes.create(old, "First")
      run = nm_run(notes, "  Move [[Two]] under [[Old]]")
      run.preview.flat_map(&.changes).map { |change| {change.note_id, change.field, change.after} }
        .should eq [{ids[1], "parent", old.to_s}]
      nm_titles(notes, box).should eq ["One", "Two", "Three"]
      run.run!
      nm_reasons(run).should be_empty
      nm_titles(notes, box).should eq ["One", "Three"]
      nm_titles(notes, old).should eq ["First", "Two"]
      nm_titles(notes, ids[1]).should eq ["Under two"]
      run.undo!
      nm_titles(notes, box).should eq ["One", "Two", "Three"]
      nm_titles(notes, old).should eq ["First"]
    end
  end

  # Predicted: Paul's recipe (note 2879): each note a filter kept, in order,
  # and a second run finds none.
  it "moves each note of a list, in order" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      project = notes.create(nil, "Project").id
      {"Meeting 1", "Plan", "Meeting 2"}.each { |title| notes.create(project, title) }
      old = notes.create(nil, "Old meetings").id
      steps = "  Notes of [[Project]] with title like \"Meeting *\" as meetings\n  Move meetings under [[Old meetings]]"
      run = nm_run(notes, steps)
      run.run!
      nm_reasons(run).should be_empty
      nm_titles(notes, project).should eq ["Plan"]
      nm_titles(notes, old).should eq ["Meeting 1", "Meeting 2"]
      again = nm_run(notes, steps)
      again.run!
      nm_reasons(again).should be_empty
      nm_titles(notes, old).should eq ["Meeting 1", "Meeting 2"]
      run.undo!
      nm_titles(notes, project).should eq ["Meeting 1", "Plan", "Meeting 2"]
    end
  end

  # Predicted: left in its place among the others, by the recipe and by the
  # step called without one.
  it "leaves a note that is there already where it stands" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      ids = {"One", "Two"}.map { |title| notes.create(box, title).id }
      run = nm_run(notes, "  Move [[One]] under [[Box]]")
      run.preview.flat_map(&.changes).should be_empty
      run.run!
      nm_reasons(run).should be_empty
      args = Burl::Verbs::Args.new(JSON.parse(%({"x":#{ids[0]},"parent":#{box}})))
      Burl::Verbs.find("note.move").not_nil!.run(notes, args)
      nm_titles(notes, box).should eq ["One", "Two"]
    end
  end

  it "stops for a place a note cannot go, and moves nothing" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top = notes.create(nil, "Top").id
      inner = notes.create(top, "Inner").id
      kept = notes.create(nil, "Kept").id
      Burl::Archive.archive!(notes, kept)
      archive = notes.find(kept).not_nil!.parent_id
      deleted = notes.deleted_section!.id
      {
        {top, top}       => "Top cannot go under itself",
        {top, inner}     => "Top cannot go under Inner, which is under it",
        {kept, top}      => "Kept is archived, so it cannot be moved",
        {inner, kept}    => "Kept is archived, so no note can go under it",
        {inner, archive} => "Write Archive to archive a note",
        {inner, deleted} => "Write Delete to move a note to Deleted",
        {deleted, top}   => "Deleted is burl's own, so it cannot be moved",
      }.each do |(note, parent), reason|
        args = Burl::Verbs::Args.new(JSON.parse(%({"x":#{note},"parent":#{parent}})))
        expect_raises(Burl::Verbs::Refused, reason) { Burl::Verbs.find("note.move").not_nil!.preview(notes, args) }
        expect_raises(Burl::Verbs::Refused, reason) { Burl::Verbs.find("note.move").not_nil!.run(notes, args) }
      end
      notes.find(inner).not_nil!.parent_id.should eq top
    end
  end

  # Predicted: a list with one note that cannot go moves none of them.
  it "moves all of a list or none" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      {"One", "Two"}.each { |title| notes.create(box, title) }
      run = nm_run(notes, "  Notes of [[Box]] as pages\n  Move pages under [[Two]]")
      run.run!
      nm_reasons(run).any?(&.includes?("Two cannot go under itself")).should be_true
      nm_titles(notes, box).should eq ["One", "Two"]
    end
  end

  # Predicted: the undo has nowhere to put it, so it stays and says so.
  it "stays where it is when the note it came from is gone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box").id
      one = notes.create(box, "One").id
      old = notes.create(nil, "Old").id
      verb = Burl::Verbs.find("note.move").not_nil!
      done = verb.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"x":#{one},"parent":#{old}}))))
      Burl::Deleted.trash!(notes, box)
      expect_raises(Burl::Verbs::Refused, "the note One was under is gone, so One stays where it is") { verb.undo(notes, done.undo) }
      notes.find(one).not_nil!.parent_id.should eq old
    end
  end

  # Predicted: Work's guidance no longer covers the note and Rules' does.
  it "says in the preview whose guidance the note leaves, and whose it comes under" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work").id
      page = notes.create(work, "Page").id
      rules = notes.create(nil, "Rules").id
      aside = notes.create(work, "Aside").id
      guidance = Burl::Guidance.new(db.db)
      guidance.set(work, ["Be brief."])
      guidance.set(rules, ["Ask first."])
      verb = Burl::Verbs.find("note.move").not_nil!
      changes = ->(parent : Int64) do
        verb.preview(notes, Burl::Verbs::Args.new(JSON.parse(%({"x":#{page},"parent":#{parent}})))).changes
          .select(&.field.== "guidance").map { |change| {change.before, change.after} }
      end
      changes.call(rules).should eq [{"Work", nil}, {nil, "Rules"}]
      changes.call(aside).should be_empty
      verb.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"x":#{page},"parent":#{rules}}))))
      guidance.carriers_above(page).map(&.title).should eq ["Rules"]
    end
  end

  # Predicted: the record of a run keeps the names the preview gave.
  it "keeps whose guidance the note left in the run's record" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work").id
      notes.create(work, "Page")
      notes.create(nil, "Old")
      Burl::Guidance.new(db.db).set(work, ["Be brief."])
      run = nm_run(notes, "  Move [[Page]] under [[Old]]")
      run.run!
      nm_reasons(run).should be_empty
      run.records[0].changes.map { |change| {change.field, change.before} }.should eq [{"parent", work.to_s}, {"guidance", "Work"}]
    end
  end

  # Predicted: moving guidance would change what an assistant obeys, so
  # neither the note that has it nor one above it moves (burl-coordinator,
  # 2026-12-22). A note goes under one that has guidance as under any other.
  it "does not move a note that has guidance, or one with guidance under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top = notes.create(nil, "Top").id
      middle = notes.create(top, "Middle").id
      rules = notes.create(middle, "Rules").id
      old = notes.create(nil, "Old").id
      guidance = Burl::Guidance.new(db.db)
      guidance.set(rules, ["Ask first."])
      {"Rules" => "Rules has guidance, so a recipe cannot move it",
       "Top"   => "Rules, under Top, has guidance, so a recipe cannot move Top"}.each do |title, reason|
        run = nm_run(notes, "  Move [[#{title}]] under [[Old]]")
        run.run!
        nm_reasons(run).should eq [reason]
      end
      notes.children(old).should be_empty
      run = nm_run(notes, "  Move [[Old]] under [[Rules]]")
      run.run!
      nm_reasons(run).should be_empty
      nm_titles(notes, rules).should eq ["Old"]
    end
  end

  # Predicted: nobody reads a preview on a schedule, so the note stays under
  # its guidance and the record names it. Coming under more guidance is no
  # reason to stop (burl-coordinator, 2026-12-22).
  it "leaves a note under its guidance on a schedule, and moves it under more" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      work = notes.create(nil, "Work").id
      page = notes.create(work, "Page").id
      old = notes.create(nil, "Old").id
      rules = notes.create(work, "Rules").id
      guidance = Burl::Guidance.new(db.db)
      guidance.set(work, ["Be brief."])
      guidance.set(rules, ["Ask first."])
      leaving = nm_run(notes, "  Move [[Page]] under [[Old]]", scheduled: true)
      leaving.run!
      nm_reasons(leaving).should eq ["Page is under the guidance of Work, and a scheduled recipe does not take a note out of guidance"]
      notes.find(page).not_nil!.parent_id.should eq work
      down = nm_run(notes, "  Move [[Page]] under [[Rules]]", scheduled: true)
      down.run!
      nm_reasons(down).should be_empty
      notes.find(page).not_nil!.parent_id.should eq rules
      verb = Burl::Verbs.find("note.move").not_nil!
      args = Burl::Verbs::Args.new(JSON.parse(%({"x":#{page},"parent":#{old},"_run_today":"2026-12-22"})))
      expect_raises(Burl::Verbs::Refused, "Page is under the guidance of Work and Rules") { verb.run(notes, args) }
    end
  end
end
