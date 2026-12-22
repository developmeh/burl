require "./spec_helper"

# Plan 430, RL8 unit 5c (plan 2767 Q6; REVIEW 2772 Q3): `Notes of` in a
# real notebook. It gives a note's children, in tree order, archived ones
# included. Archiving moves a note into the Archive section, so a live
# note's children are live; an archived note's are all archived, and so
# are the Archive section's, though the section itself is not. *Archive
# each project* goes through Projects' children with a person's verb,
# a clause for a note, one for notes and one for none. Each example says
# what was predicted.

private def no_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 20))
end

# The titles `body`'s run binds as `got`, and whether each is archived.
private def no_got(notes : Burl::Notes, body : String) : Array({String, Bool})
  run = no_run(notes, body)
  run.run!
  run.status.done?.should be_true
  run.bindings["got"].as(BurlRecipe::Notes).items.map { |item| {item.title, item.archived} }
end

# Projects holds Alpha, Beta and Gamma, in that order.
private def no_projects(notes : Burl::Notes) : Burl::Note
  projects = notes.create(nil, "Projects", format: "markdown", body: "Projects")
  %w[Alpha Beta Gamma].each { |title| notes.create(projects.id, title, format: "markdown", body: title) }
  projects
end

private NO_ARCHIVE_EACH = "Verb: Archive each of {p: note}\n" \
                          "  Doc: Archives one project.\n" \
                          "  p: the project\n" \
                          "  Archive p\n" \
                          "\n" \
                          "Verb: Archive each of {ps: notes}\n" \
                          "  Doc: Archives the first project, then goes on with the rest.\n" \
                          "  ps: the projects left\n" \
                          "  Decompose ps as p and others\n" \
                          "  Archive each of p\n" \
                          "  Archive each of others\n" \
                          "\n" \
                          "Verb: Archive each of {ps: no notes}\n" \
                          "  Doc: No project is left.\n" \
                          "  ps: the empty list"

describe "Notes of, in a notebook (plan 430, RL8 unit 5c)" do
  # Predicted (Q3, side a): a live note's children, in tree order, all
  # live; a child archived since has left for the Archive.
  it "gives a live note's children, without the ones archived away" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      projects = no_projects(notes)
      gamma = notes.children(projects.id).find { |n| n.title == "Gamma" }.not_nil!
      Burl::Archive.archive!(notes, gamma.id)
      no_got(notes, "Recipe: R\n  Notes of [[Projects]] as got").should eq [{"Alpha", false}, {"Beta", false}]
    end
  end

  # Predicted (Q3, side b): an archived note's children are all given,
  # each archived, and with status "archived" keeps them all.
  it "gives an archived note's children, archived" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      projects = no_projects(notes)
      Burl::Archive.archive!(notes, projects.id)
      all = [{"Alpha", true}, {"Beta", true}, {"Gamma", true}]
      no_got(notes, "Recipe: R\n  Notes of [[Projects]] as got").should eq all
      no_got(notes, %(Recipe: R\n  Notes of [[Projects]] with status "archived" as got)).should eq all
      no_got(notes, %(Recipe: R\n  Notes of [[Projects]] with status "live" as got)).should be_empty
    end
  end

  # Predicted (burl-coordinator, 2026-12-22): a note in Deleted still gives
  # its children, and neither status picks one: they are in Deleted too.
  it "gives a deleted note's children, neither live nor archived" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      projects = no_projects(notes)
      Burl::Deleted.trash!(notes, projects.id)
      notes.children(projects.id).all?(&.deleted?).should be_true
      no_got(notes, "Recipe: R\n  Notes of [[Projects]] as got").map(&.[0]).should eq %w[Alpha Beta Gamma]
      no_got(notes, %(Recipe: R\n  Notes of [[Projects]] with status "live" as got)).should be_empty
      no_got(notes, %(Recipe: R\n  Notes of [[Projects]] with status "archived" as got)).should be_empty
    end
  end

  # Predicted: the Archive section's children are the notes archived at
  # the top, each archived; the section itself is not archived, and is not
  # one of them.
  it "gives the Archive section's notes, archived" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      projects = no_projects(notes)
      gamma = notes.children(projects.id).find { |n| n.title == "Gamma" }.not_nil!
      Burl::Archive.archive!(notes, gamma.id)
      notes.archive_section!.archived?.should be_false
      no_got(notes, %(Recipe: R\n  Notes of [[Archive]] with status "archived" as got)).should eq [{"Gamma", true}]
    end
  end

  # Predicted (Archive each project): each child of Projects moves into
  # the Archive, archived; Projects is left with none; one undo puts all
  # three back under it, live.
  it "archives each project, and undoes it in one" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      projects = no_projects(notes)
      notes.create(nil, "Archive each of", body: NO_ARCHIVE_EACH, format: "recipe")
      run = no_run(notes, "Recipe: Archive each project\n  Notes of [[Projects]] as projects\n  Archive each of projects")
      run.run!
      run.status.done?.should be_true
      notes.children(projects.id).should be_empty
      notes.children(notes.archive_section!.id).map { |n| {n.title, n.archived?} }
        .should eq [{"Alpha", true}, {"Beta", true}, {"Gamma", true}]
      run.undo!
      notes.children(projects.id).map { |n| {n.title, n.archived?} }
        .should eq [{"Alpha", false}, {"Beta", false}, {"Gamma", false}]
    end
  end
end

describe "Notes of by title, in a notebook (plan 430, RL8 unit 6c)" do
  # Predicted (Paul's Finish Day, REVIEW 2774 Q2): every note under the
  # project but Finish Day and the ones titled like a date.
  it "reads Finish Day's notes" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      project = notes.create(nil, "tutabridge", format: "markdown", body: "")
      ["2026-12-20", "Finish Day", "Bridge notes", "2026-12-21", "Week 51 plan"].each do |title|
        notes.create(project.id, title, format: "markdown", body: title)
      end
      no_got(notes, %(Recipe: R\n  Notes of [[tutabridge]] without title "Finish Day" and without title like "????-??-??" as got))
        .should eq [{"Bridge notes", false}, {"Week 51 plan", false}]
      no_got(notes, %(Recipe: R\n  Notes of [[tutabridge]] with title matching "week.*" as got)).should eq [{"Week 51 plan", false}]
    end
  end
end
