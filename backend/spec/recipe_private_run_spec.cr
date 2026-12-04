require "./spec_helper"
require "../src/burl/mcp"

# Plan 430, slice RL2's AC1 and AC2, run for real: a recipe runs its call
# to a verb written in its own note, and a call runs the clause its
# values' kinds choose, the same clause the linter reads (ADR-0064,
# rulings 2 and 12).

private PRIVATE_RUN_DAY = Time.utc(2026, 12, 3)

private def private_run(notes : Burl::Notes, body : String) : Burl::Recipe::Run
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  raise "did not plan: #{plan}" if plan.is_a?(String)
  run = Burl::Recipe::Run.new(notes, plan, vocabulary, PRIVATE_RUN_DAY)
  run.run!
  run
end

describe "a recipe's own verbs, run" do
  it "runs a call to the note's own private verb (AC1)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      body = "Recipe: r\n  Retire [[Inbox]]\n\n" \
             "Verb: Retire {x: note}\n  Doc: Renames a note Done and archives it.\n  x: the note\n" \
             "  Rename x to \"Done\"\n  Archive x"
      run = private_run(notes, body)
      run.status.done?.should be_true
      found = notes.find(inbox.id).not_nil!
      found.title.should eq("Done")
      found.archived?.should be_true
    end
  end

  # Two clauses of File: one takes a note, one takes text. A link runs the
  # note clause and a quote the text clause, as the linter chose them.
  it "runs the clause the values' kinds choose (AC2)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      inbox = notes.create(nil, "Inbox")
      box = notes.create(nil, "Box")
      clauses = "\n\nVerb: File {x: note} into {to: note}\n  Doc: Renames the note.\n  x: the note\n  to: unused\n" \
                "  Rename x to \"Filed note\"\n\n" \
                "Verb: File {x: text} into {to: note}\n  Doc: Renames the target.\n  x: the new title\n  to: the target\n" \
                "  Rename to to x"
      private_run(notes, "Recipe: r\n  File [[Inbox]] into [[Box]]" + clauses)
      notes.find(inbox.id).not_nil!.title.should eq("Filed note")
      notes.find(box.id).not_nil!.title.should eq("Box")

      private_run(notes, "Recipe: r\n  File \"Hello\" into [[Box]]" + clauses)
      notes.find(box.id).not_nil!.title.should eq("Hello")
    end
  end
end
