require "./spec_helper"

# Plan 430 RL7: an example runs on its samples alone (ADR-0064, section
# 8). The Background's samples and steps come first, then the example's
# lines in order, and `Run` runs the recipe there.

private ER_DAY = Time.utc(2026, 12, 4)

private def er_dir(&)
  dir = File.tempname("burl-examples", "")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def er_run(notes : Burl::Notes, note : Burl::Note, dir : String, nth = 0) : Burl::Recipe::ExampleRun::Result
  # As the app has it: read back, its links bound to this notebook's notes.
  note = notes.find(note.id).not_nil!
  line = BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(note.body))[nth].line
  Burl::Recipe::ExampleRun.new(notes, Burl::Recipe::Vocabulary.of(notes), note, line, ER_DAY, dir).run!
end

# What the example's notebook holds afterward, opened again from its file.
private def er_notes(path : String) : Array({String, String, Bool})
  db = Burl::Database.open(path)
  begin
    Burl::Notes.new(db.db).all.map { |n| {n.title, n.body, n.archived?} }.sort_by(&.[0])
  ensure
    db.close
  end
end

private ER_RENAME = "Recipe: Weekly\n  Rename [[Inbox]] to \"Filed\"\n\n" \
                    "Example: renames the inbox\n  Sample [[Inbox]]:\n    \"\"\"todo.txt\n    Buy stamps\n    \"\"\"\n  Run"

describe "running a recipe's example" do
  it "runs the recipe on the example's samples, in its own notebook" do
    with_test_db do |db|
      er_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox", "the real one", format: "todotxt")
        recipe = notes.create(nil, "Weekly", ER_RENAME, format: "recipe")
        result = er_run(notes, recipe, dir)
        result.reason.should be_nil
        result.status.should eq(BurlRecipe::Run::Status::Done)
        path = result.path.not_nil!
        path.should eq(File.join(dir, "#{recipe.stable_id}-1.burl"))
        er_notes(path).map { |t, b, _| {t, t == "Filed" ? b : ""} }.should eq [{"Filed", "Buy stamps"}, {"Weekly", ""}]
        result.notes.map { |n| {n.title, n.what} }.should eq [{"Filed", "sample, changed by the run"}]
        notes.all.map(&.title).sort.should eq ["Inbox", "Weekly"]
      end
    end
  end

  it "runs the Background's steps on its samples before the example's lines" do
    with_test_db do |db|
      er_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        body = "Recipe: Weekly\n  Rename [[Inbox]] to \"Filed\"\n\n" \
               "Background:\n  Sample [[Box]]:\n    \"\"\"\n    \"\"\"\n  Rename [[Box]] to \"Shelf\" as shelf\n\n" \
               "Example: archives the box\n  Sample [[Inbox]]:\n    \"\"\"\n    \"\"\"\n  Archive shelf\n  Run"
        recipe = notes.create(nil, "Weekly", body, format: "recipe")
        result = er_run(notes, recipe, dir)
        result.status.should eq(BurlRecipe::Run::Status::Done)
        er_notes(result.path.not_nil!).map { |t, _, archived| {t, archived} }.should eq [
          {"Archive", false}, {"Filed", false}, {"Shelf", true}, {"Weekly", false},
        ]
        result.notes.map { |n| {n.title, n.what} }.should eq [
          {"Shelf", "sample, changed by the run"}, {"Filed", "sample, changed by the run"}, {"Archive", "made by the run"},
        ]
      end
    end
  end

  it "runs nothing of the recipe when the example has no Run line" do
    with_test_db do |db|
      er_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        recipe = notes.create(nil, "Weekly", ER_RENAME.sub("\n  Run", ""), format: "recipe")
        result = er_run(notes, recipe, dir)
        result.status.should eq(BurlRecipe::Run::Status::Done)
        er_notes(result.path.not_nil!).map(&.[0]).should eq ["Inbox", "Weekly"]
        result.notes.map { |n| {n.title, n.what} }.should eq [{"Inbox", "sample"}]
      end
    end
  end

  # The example's notebook holds only its samples: a note the recipe links
  # and no sample makes is not there, so the recipe does not run.
  it "fails, naming the line, when the recipe links a note no sample makes" do
    with_test_db do |db|
      er_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        body = ER_RENAME.sub("Sample [[Inbox]]", "Sample [[Other]]")
        recipe = notes.create(nil, "Weekly", body, format: "recipe")
        result = er_run(notes, recipe, dir)
        result.status.should be_nil
        result.reason.should eq("1 problem")
        result.issues.map { |i| {i.line, i.message} }.should eq [{2, "No note is titled \"Inbox\"."}]
        result.notes.map { |n| {n.title, n.what} }.should eq [{"Other", "sample"}]
      end
    end
  end

  it "copies the public verb notes the recipe reaches into the example's notebook" do
    with_test_db do |db|
      er_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        tidy = "Verb: Tidy {x: note}\n  Doc: Archives a note.\n  x: The note.\n  Archive x"
        notes.create(nil, "Tidy", tidy, format: "recipe")
        body = "Recipe: Weekly\n  Tidy [[Inbox]]\n\nExample: tidies\n  Sample [[Inbox]]:\n    \"\"\"\n    \"\"\"\n  Run"
        recipe = notes.create(nil, "Weekly", body, format: "recipe")
        result = er_run(notes, recipe, dir)
        result.reason.should be_nil
        er_notes(result.path.not_nil!).map { |t, _, archived| {t, archived} }.should eq [
          {"Archive", false}, {"Inbox", true}, {"Tidy", false}, {"Weekly", false},
        ]
      end
    end
  end

  it "names each example's notebook by its place in the note" do
    with_test_db do |db|
      er_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        recipe = notes.create(nil, "Weekly", ER_RENAME + "\n\nExample: again\n  Sample [[Inbox]]:\n    \"\"\"\n    \"\"\"\n  Run", format: "recipe")
        er_run(notes, recipe, dir, 1).path.should eq(File.join(dir, "#{recipe.stable_id}-2.burl"))
      end
    end
  end
end
