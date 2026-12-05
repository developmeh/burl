require "./spec_helper"

# Plan 430, RL6 backlog (1), as REVIEW 2192 ruled it (Paul, 2026-12-05:
# items 1A, 2B, 3A): a `Skip if` or `Only if` line's note is checked while
# you type. A note this notebook does not have is a problem, so the recipe
# does not run (frames rlc-02 and rlc-05a). An archived note gets a gray
# note and the recipe still runs (rlc-04b). A link with a date word in it
# names a different note each day, so it is left to the run (rlc-06).
#
# Predicted before the change: every example below that expects a mark
# fails, because the linter checks a condition's wording and not its note.

private def cl_marks(notes : Burl::Notes, body : String) : Array({Int32, Int32, Int32, String, Bool})
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  Burl::Recipe.marks(body, "recipe", vocabulary).map { |i| {i.line, i.start, i.stop, i.message, i.info} }
end

private def cl_plan(notes : Burl::Notes, body : String) : String?
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  plan.is_a?(String) ? plan : nil
end

private def cl_setup(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", body: "call the bank", format: "todotxt")
    old = notes.create(nil, "Old inbox", body: "", format: "todotxt")
    notes.set_archived(old.id, true)
    yield notes
  end
end

describe "a condition's note, checked while you type" do
  it "marks a misspelled note as a problem, under the link, and the recipe does not run (rlc-02)" do
    cl_setup do |notes|
      body = "Recipe: Date the inbox\n  Only if [[Inbx]] has 1 open task\n  Rename [[Inbox]] to \"Inbox {today}\""
      cl_marks(notes, body).should eq([{2, 10, 18, %(No note is titled "Inbx".), false}])
      cl_plan(notes, body).should eq("1 problem")
    end
  end

  it "marks a note in another notebook as it marks a typo (rlc-05a)" do
    cl_setup do |notes|
      body = "Recipe: r\n  Skip if [[Garden]] exists\n  Rename [[Inbox]] to \"x\""
      cl_marks(notes, body).should eq([{2, 10, 20, %(No note is titled "Garden".), false}])
    end
  end

  it "checks the note of every clause form" do
    cl_setup do |notes|
      ["[[Nope]] has 2 rows", "[[Nope]] has a child \"a\"", "line 1 of [[Nope]] reads \"a\"",
       "cell task of row 1 of [[Nope]] reads \"a\""].each do |clause|
        cl_marks(notes, "Recipe: r\n  Only if #{clause}\n  Rename [[Inbox]] to \"x\"").map(&.[3])
          .should eq([%(No note is titled "Nope".)])
      end
    end
  end

  it "gives an archived note a gray note, and the recipe still runs (rlc-04b)" do
    cl_setup do |notes|
      body = "Recipe: r\n  Only if [[Old inbox]] has 1 open task\n  Rename [[Inbox]] to \"x\""
      cl_marks(notes, body).should eq([{2, 10, 23, "Old inbox is archived.", true}])
      cl_plan(notes, body).should be_nil
    end
  end

  it "leaves a link with a date word in it to the run (rlc-06)" do
    cl_setup do |notes|
      ["[[{today}]] exists", "[[Journal {yesterday}]] exists", "[[{tomorrow}]] has no open tasks"].each do |clause|
        cl_marks(notes, "Recipe: r\n  Only if #{clause}\n  Rename [[Inbox]] to \"x\"").should be_empty
      end
    end
  end

  it "does not mark a note that is there, or Skip if missed" do
    cl_setup do |notes|
      cl_marks(notes, "Recipe: r\n  Only if [[inbox]] has 1 open task\n  Rename [[Inbox]] to \"x\"").should be_empty
      cl_marks(notes, "Recipe: r\n  Schedule: every day at 07:00\n  Skip if missed\n  Rename [[Inbox]] to \"x\"").should be_empty
    end
  end
end
