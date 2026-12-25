require "./spec_helper"

# Note 3044, slice 1: what `Find note linking to` finds in a notebook.
# Archived notes come back with `including archived` (Paul, note 3070).

private record Book, notes : Burl::Notes, recipe : Int64

# Alpha and Old plan are under Projects and link the Roadmap, as do Meeting,
# Gone (deleted) and the recipe itself. Beta links nothing.
private def linking_book(step : String, & : Book ->) : Nil
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Roadmap", body: "the plan")
    projects = notes.create(nil, "Projects")
    notes.create(projects.id, "Alpha", body: "see [[Roadmap]] and [[Roadmap]] again")
    notes.create(projects.id, "Beta", body: "nothing")
    old = notes.create(projects.id, "Old plan", body: "was [[Roadmap]]")
    notes.set_archived(old.id, true)
    notes.create(nil, "Meeting", body: "about [[Roadmap]]")
    gone = notes.create(nil, "Gone", body: "[[Roadmap]]")
    notes.delete(gone.id)
    recipe = notes.create(nil, "What points at it", body: "Recipe: What points at it\n#{step}", format: "recipe")
    yield Book.new(notes, recipe.id)
  end
end

private def running(book : Book) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(book.notes)
  body = book.notes.find(book.recipe).not_nil!.body
  reads = BurlRecipe::Calls.step_reads(body, vocabulary.library, book.recipe)
  # The note's own recipe is its first block; a `Verb:` block's steps run by call.
  steps = BurlRecipe::Run.planned(reads.select(&.block.== reads[0].block), reads, vocabulary.library, book.recipe, body: body)
  run = Burl::Recipe::Run.new(book.notes, steps, vocabulary, Time.utc(2026, 12, 25), pressed: true)
  run.run!
  run
end

private def found(step : String) : Array(String)
  titles = [] of String
  linking_book(step) do |book|
    titles = running(book).bindings["pages"].as(BurlRecipe::Notes).item_labels
  end
  titles
end

describe "Find note linking to, in a notebook" do
  # By title, as the backlinks panel lists them. Each once; no archived
  # note, no deleted one, and not the recipe's own.
  it "gives the live notes that link to it, each once" do
    found("  Find note linking to [[Roadmap]] as pages").should eq ["Alpha", "Meeting"]
  end

  # With `in`, as `Find note named` reads a note today: what is directly
  # under it, archived ones included, in tree order.
  it "narrows to the notes directly under a note" do
    found("  Find note linking to [[Roadmap]] in [[Projects]] as pages").should eq ["Alpha", "Old plan"]
  end

  it "brings archived notes back when the words ask" do
    found("  Find note linking to [[Roadmap]] including archived as pages").should eq ["Alpha", "Meeting", "Old plan"]
  end

  # Two computers number their notes differently, so an order that falls
  # back on the row id would differ between them. A stable id normally
  # grows with the row id, so these give the older note the later one.
  it "orders two notes of one title by stable id, not by which is older" do
    linking_book("  Find note linking to [[Roadmap]] as pages") do |book|
      older = book.notes.all.find! { |n| n.title == "Alpha" }.id
      twin = book.notes.create(nil, "Alpha", body: "[[Roadmap]]").id
      book.notes.session.exec("UPDATE notes SET stable_id = 'ffffffff' WHERE id = ?", older)
      running(book).bindings["pages"].as(BurlRecipe::Notes).items.first(2).map(&.id).should eq [twin, older]
    end
  end

  it "orders two siblings in one place by stable id, with `in`" do
    linking_book("  Find note linking to [[Roadmap]] in [[Projects]] as pages") do |book|
      projects = book.notes.all.find! { |n| n.title == "Projects" }.id
      older = book.notes.all.find! { |n| n.title == "Alpha" }.id
      book.notes.session.exec("UPDATE notes SET sort_key = 'a' WHERE parent_id = ?", projects)
      book.notes.session.exec("UPDATE notes SET stable_id = 'ffffffff' WHERE id = ?", older)
      running(book).bindings["pages"].as(BurlRecipe::Notes).item_labels.should eq ["Old plan", "Alpha"]
    end
  end

  it "leaves the recipe's own note out of a find inside a verb it calls" do
    linking_book("  Point at it\n\nVerb: Point at it\n  Doc: d\n  Find note linking to [[Roadmap]] as all") do |book|
      run = running(book)
      run.records[0].children[0].bindings["all"].as(BurlRecipe::Notes).item_labels.should eq ["Alpha", "Meeting"]
    end
  end

  # A list with nothing in it is not the whole notebook.
  it "finds nothing in an empty list" do
    found("  Notes of [[Projects]] with title \"none\" as kids\n  Find note linking to [[Roadmap]] in kids as pages")
      .should be_empty
  end

  it "gives an empty list for a note nothing links to" do
    found("  Find note linking to [[Meeting]] as pages").should be_empty
  end

  # Read once, before the first step (note 3044): the run before this find
  # writes the Roadmap, and then makes Projects link it.
  it "does not see what an earlier step of the run wrote" do
    found("  Add text \"more\" to [[Roadmap]]\n  Add text \"see [[Roadmap]]\" to [[Projects]]\n  Find note linking to [[Roadmap]] as pages")
      .should eq ["Alpha", "Meeting"]
  end
end
