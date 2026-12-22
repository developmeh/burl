require "./spec_helper"

# Epic RECIPES 2 (note 2883, *Where two rulings disagree*, 4 and 5): what a
# step says of a note when the notebook can be read. A path in quotes that
# finds no note is marked while it is written, and a step that takes a
# note's first table says so once the note has more. Each example says what
# was predicted.

private NM_TABLE = "| Task | Date |\n|---|---|\n| Call the bank | 2026-12-08 |"

private def nm_notes(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    journal = notes.create(nil, "Journal", "")
    notes.create(journal.id, "Old", "")
    notes.create(nil, "Inbox", "Call the school", format: "todotxt")
    yield notes
  end
end

# Every mark on `steps`: its line, the text it is under, what it says, and
# whether it is a gray note.
private def nm_marks(notes : Burl::Notes, steps : String) : Array({Int32, String, String, Bool})
  body = "Recipe: R\n#{steps}"
  Burl::Recipe.marks(body, "recipe", Burl::Recipe::Vocabulary.of(notes), nil)
    .map { |m| {m.line, body.lines[m.line - 1][m.start...m.stop], m.message, m.info} }
end

describe "a note path in quotes that finds no note" do
  # Predicted: the first part that names no note is said, up to the first
  # with a word in braces, which only the run knows.
  it "is marked at the part that names none" do
    nm_notes do |notes|
      nm_marks(notes, %(  Rename "Diary > {today}" to "Done")).should eq [{2, %("Diary > {today}"), %(No note is titled "Diary".), false}]
      nm_marks(notes, %(  Rename "Journal > Older > {today}" to "Done")).should eq [
        {2, %("Journal > Older > {today}"), %(Journal has no note titled "Older" under it.), false},
      ]
    end
  end

  # Predicted: a path whose written parts are there, in any case, and one
  # that starts with a word in braces, are not marked.
  it "is not marked when its written parts are there" do
    nm_notes do |notes|
      {"Journal > {today}", "journal > OLD", "{today} > Diary"}.each do |path|
        nm_marks(notes, %(  Rename "#{path}" to "Done")).should eq([] of {Int32, String, String, Bool}), path
      end
    end
  end

  # Predicted: a step above that writes the title may make the note, so the
  # path under it is left to the run. The same step below makes nothing yet.
  it "is not marked when a step above may make it" do
    nm_notes do |notes|
      make = %(  Rename [[Old]] to "Diary")
      nm_marks(notes, %(#{make}\n  Rename "Diary > {today}" to "Done")).should be_empty
      nm_marks(notes, %(  Rename "Diary > {today}" to "Done"\n#{make})).map(&.[2]).should eq [%(No note is titled "Diary".)]
    end
  end
end

describe "a note path in quotes that only the run can check" do
  # Predicted: each of these steps may leave a note Diary at the top, so
  # the path after it is not marked. One that writes another title cannot.
  it "is not marked after a verb, a move, or a title with a name in it" do
    nm_notes do |notes|
      notes.create(nil, "Keep", "Verb: Keep {x: note}\n  Doc: d\n  x: it\n  Rename x to \"Diary\"", format: "recipe")
      last = %(\n  Rename "Diary > {today}" to "Done")
      ["  Keep [[Old]]", "  Move [[Old]] under [[Journal]]",
       %(  Rename [[Old]] to "x" as page\n  Rename [[Inbox]] to "{page}")].each do |steps|
        nm_marks(notes, steps + last).reject(&.[3]).should eq([] of {Int32, String, String, Bool}), steps
      end
      nm_marks(notes, %(  Rename [[Old]] to "Diary {today}") + last).map(&.[2]).should eq [%(No note is titled "Diary".)]
    end
  end

  # Predicted: the recipe that calls a verb may make the note first. The gray
  # note on Archive is not about the path.
  it "is not marked inside a verb" do
    nm_notes do |notes|
      verb = "Verb: Keep {x: note}\n  Doc: d\n  x: it\n  Archive x\n  Archive \"Diary > {today}\""
      Burl::Recipe.marks(verb, "recipe", Burl::Recipe::Vocabulary.of(notes), nil).reject(&.info).map(&.message).should be_empty
    end
  end
end

describe "a step that takes a note's first table" do
  # Predicted: nothing with one table; with two, a gray note that names the
  # first table by its heading, for a read and for a write.
  it "says so once the note has more than one, and how to name it" do
    nm_notes do |notes|
      log = notes.create(nil, "Log", "## This week\n#{NM_TABLE}")
      steps = "  Tasks of [[Inbox]] as new\n  Add rows to [[Log]] from new"
      nm_marks(notes, steps).should be_empty
      notes.set_body(log.id, "## This week\n#{NM_TABLE}\n\n## Filed\n#{NM_TABLE}")
      nm_marks(notes, steps).should eq [
        {3, "[[Log]]", %(Log has 2 tables, and this step takes the first. To keep to that one, write table named "This week" in [[Log]].), true},
      ]
      nm_marks(notes, "  Rows of [[Log]] as all").select(&.[2].starts_with?("Log")).should eq [
        {2, "[[Log]]", %(Log has 2 tables, and this step takes the first. To keep to that one, write Find table named "This week" in [[Log]].), true},
      ]
      nm_marks(notes, %(  Tasks of [[Inbox]] as new\n  Add rows to table named "Filed" in [[Log]] from new)).should be_empty
    end
  end

  # Predicted: a first table with no heading over it, or one whose words a
  # second table has too, cannot be named yet, and the note says what to do.
  it "says to give the first table a heading when no name finds it" do
    nm_notes do |notes|
      {"Log" => "#{NM_TABLE}\n\n## Filed\n#{NM_TABLE}", "Book" => "## Filed\n#{NM_TABLE}\n\n## Filed\n#{NM_TABLE}"}.each do |title, body|
        notes.create(nil, title, body)
        nm_marks(notes, "  Tasks of [[Inbox]] as new\n  Add rows to [[#{title}]] from new").map(&.[2]).should eq [
          "#{title} has 2 tables, and this step takes the first. To keep to that one, give it a heading of its own " \
          "and write table named with the heading's words.",
        ]
      end
    end
  end

  # Predicted: a gray note is no problem, so the recipe runs.
  it "is no problem" do
    nm_notes do |notes|
      notes.create(nil, "Log", "#{NM_TABLE}\n\n#{NM_TABLE}")
      body = "Recipe: R\n  Tasks of [[Inbox]] as new\n  Add rows to [[Log]] from new"
      Burl::Recipe.lint(body, "recipe", Burl::Recipe::Vocabulary.of(notes)).should be_empty
    end
  end
end
