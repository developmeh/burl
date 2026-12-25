require "./spec_helper"

# Note 3044, slice 1: what `Find note linking to` finds in a notebook.
# Archived notes wait for Paul's words (note 3070), and so do the notes a
# recipe writes into.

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

private def found(step : String) : Array(String)
  titles = [] of String
  linking_book(step) do |book|
    vocabulary = Burl::Recipe::Vocabulary.of(book.notes)
    body = book.notes.find(book.recipe).not_nil!.body
    reads = BurlRecipe::Calls.step_reads(body, vocabulary.library, book.recipe)
    steps = BurlRecipe::Run.planned(reads, reads, vocabulary.library, book.recipe)
    run = Burl::Recipe::Run.new(book.notes, steps, vocabulary, Time.utc(2026, 12, 25), pressed: true)
    run.run!
    titles = run.bindings["pages"].as(BurlRecipe::Notes).item_labels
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

  # A list with nothing in it is not the whole notebook.
  it "finds nothing in an empty list" do
    found("  Notes of [[Projects]] with title \"none\" as kids\n  Find note linking to [[Roadmap]] in kids as pages")
      .should be_empty
  end

  it "gives an empty list for a note nothing links to" do
    found("  Find note linking to [[Meeting]] as pages").should be_empty
  end
end
