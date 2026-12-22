require "./spec_helper"

# Plan 430, RL8 unit 5c (absorbing 5b; plan 2767): the step list offers
# the reading steps, labeled built-in, after the steps that change notes,
# each once by its base form, with its Doc line. Each example says what
# was predicted.

private def readers_offered(query : String) : Array(Burl::Recipe::Complete::Offer)
  offers = [] of Burl::Recipe::Complete::Offer
  with_test_db do |db|
    vocabulary = Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db))
    offers = Burl::Recipe::Complete.steps(query, vocabulary)
  end
  offers
end

private def reader_offer?(offer : Burl::Recipe::Complete::Offer) : Bool
  offer.signature.origin.built_in? && BurlRecipe::TaskSets.reader?(offer.signature.name)
end

describe "the step list's reading steps (plan 430, RL8 unit 5c)" do
  # Predicted: one row for Tasks of, its base form for a note, though 3
  # signatures read it; its Doc line names the filters. Decompose's tasks
  # clause answers too, ranked as every built-in is: its registry name,
  # tasks.decompose, starts with the query, and it sorts first by its words.
  # Count, First of and Last of rank below both, "tasks" being inside the
  # pattern each shows, and Notes of last, since only its Doc line says it.
  it "offers Tasks of once, by its base form, with its filters in its Doc line" do
    offers = readers_offered("Tasks").select { |o| reader_offer?(o) }
    offers.map(&.signature.pattern).should eq(["Decompose {x: tasks}", "Tasks of {x: note}", "Count {x: tasks}",
                                               "First of {x: tasks}", "Last of {x: tasks}", "Notes of {x: note}"])
    offers[1].doc[0][1].should contain(%(with status "open" or "done"))
    offers[1].doc.last.should eq({"Writes", "nothing"})
  end

  # Predicted: each reading step answers its own name, after every step
  # that changes notes. Others may answer beside it, by the one ranking
  # rule: "Rows" finds Destructure through row.destructure's letters.
  it "offers each reading step by its name, after the steps that change notes" do
    {"Rows" => "Rows of {n: note}", "Attachments" => "Attachments of {n: note}", "Notes" => "Notes of {x: note}",
     "Find" => "Find table named {tb: text} in {n: note}",
     "First" => "First of {x: tasks}", "Last" => "Last of {x: tasks}",
     "Decompose" => "Decompose {x: tasks}", "Destructure" => "Destructure {r: row}",
     "Count" => "Count {x: tasks}", "Declare" => "Declare {v: text}"}.each do |query, pattern|
      offers = readers_offered(query)
      readers = offers.select { |o| reader_offer?(o) }
      readers.map(&.signature.pattern).should contain(pattern)
      readers.count(&.signature.pattern.==(pattern)).should eq(1)
      first = offers.index! { |o| reader_offer?(o) }
      offers[first..].all? { |o| reader_offer?(o) }.should be_true
    end
  end

  # Predicted: Find has its own row beside the step that pins its table, and
  # First of one row for every list kind, with a number or without.
  it "offers Find, and one row for First of" do
    readers_offered("Find").select { |o| reader_offer?(o) }.map(&.signature.pattern)
      .should contain("Find {what: text}")
    readers_offered("First").count(&.signature.label.starts_with?("First")).should eq 1
  end

  # Predicted (REVIEW 2772 Q3): Notes of's Doc line says archived
  # children are included, and names its filters.
  it "says Notes of includes archived notes" do
    doc = readers_offered("Notes").find { |o| reader_offer?(o) }.not_nil!.doc[0][1]
    doc.should contain("archived ones included")
    doc.should contain(%(with status "archived" or "live"))
  end

  # Predicted (Q1): Destructure's Doc line names a task's parts beside a
  # row's cells; one row is offered for both clauses.
  it "says Destructure names a task's parts" do
    readers_offered("Destructure").find { |o| reader_offer?(o) }.not_nil!.doc[0][1]
      .should contain("a task's parts by name: text, words, project, projects, context, contexts, due, priority, status, created, completed")
  end

  # Predicted: "Ren" (recipe-complete-name) finds one reading step, Rows
  # from, whose words hold r, e and n in that order, the rule every built-in
  # is ranked by; "Re" (recipe-complete-many) offers no Find.
  it "offers only Rows from for Ren" do
    readers_offered("Ren").select { |o| reader_offer?(o) }.map(&.signature.label).should eq ["Rows from"]
    readers_offered("Re").none?(&.signature.pattern.starts_with?("Find")).should be_true
  end
end
