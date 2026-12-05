require "./spec_helper"

# Plan 430 RL7, AC 2 and AC 5 (ADR-0064, section 8 and ruling 11): an
# example writes only its throwaway notebook, and needs no acceptance.

private EA_DAY = Time.utc(2026, 12, 4)

private EA_BODY = "Recipe: Tidy\n  Schedule: every day at 07:00\n  Archive [[Inbox]]\n\n" \
                  "Example: archives the inbox\n  Sample [[Inbox]]:\n    \"\"\"todo.txt\n    Buy stamps\n    \"\"\"\n  Run"

private def ea_dir(&)
  dir = File.tempname("burl-examples", "")
  Dir.mkdir_p(dir)
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def ea_run(notes : Burl::Notes, recipe : Burl::Note, dir : String) : Burl::Recipe::ExampleRun::Result
  recipe = notes.find(recipe.id).not_nil!
  line = BurlRecipe::Examples.blocks(BurlRecipe::Parser.note(recipe.body)).first.line
  Burl::Recipe::ExampleRun.new(notes, Burl::Recipe::Vocabulary.of(notes), recipe, line, EA_DAY, dir).run!
end

private def ea_runs(db : Burl::Database) : Int64
  db.db.query_one("SELECT count(*) FROM recipe_runs", as: Int64)
end

describe "a recipe's example and this notebook" do
  # AC 2. Predicted: the stored live root and a recomputed one both equal
  # the root before the run, the real Inbox is not archived, and
  # recipe_runs gains no row; the example's own Inbox is archived.
  it "leaves this notebook's Merkle root and recipe_runs as they were (AC 2)" do
    with_test_db do |db|
      ea_dir do |dir|
        notes = Burl::Notes.new(db.db)
        inbox = notes.create(nil, "Inbox", "the real one", format: "todotxt")
        recipe = notes.create(nil, "Tidy", EA_BODY, format: "recipe")
        Burl::Recipe::Acceptance.new(db.db, notes, "device-a").accept!(recipe.id).should be_true
        root = db.merkle.update_root!
        runs = ea_runs(db)

        result = ea_run(notes, recipe, dir)
        result.status.should eq(BurlRecipe::Run::Status::Done)

        db.merkle.stored_root_hash.should eq(root)
        db.merkle.update_root!.should eq(root)
        ea_runs(db).should eq(runs)
        notes.find(inbox.id).not_nil!.archived?.should be_false
        example = Burl::Database.open(result.path.not_nil!)
        begin
          Burl::Notes.new(example.db).all.find(&.title.== "Inbox").not_nil!.archived?.should be_true
        ensure
          example.close
        end
      end
    end
  end

  # AC 5. Predicted: the recipe is not accepted on this device, and its
  # example still runs to the end.
  it "runs an example of a recipe that is not accepted (AC 5)" do
    with_test_db do |db|
      ea_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        recipe = notes.create(nil, "Tidy", EA_BODY, format: "recipe")
        Burl::Recipe::Acceptance.new(db.db, notes, "device-a").accepted?(recipe.id).should be_false
        ea_run(notes, recipe, dir).status.should eq(BurlRecipe::Run::Status::Done)
      end
    end
  end

  # AC 5, the other way in: accepted, then its recipe edited so it is no
  # longer accepted. Predicted: the example runs the edited recipe.
  it "runs the edited recipe of an example whose acceptance lapsed (AC 5)" do
    with_test_db do |db|
      ea_dir do |dir|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Inbox")
        recipe = notes.create(nil, "Tidy", EA_BODY, format: "recipe")
        acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
        acceptance.accept!(recipe.id).should be_true
        notes.set_body(recipe.id, EA_BODY.sub("Archive [[Inbox]]", "Rename [[Inbox]] to \"Done\""))
        acceptance.accepted?(recipe.id).should be_false
        result = ea_run(notes, notes.find(recipe.id).not_nil!, dir)
        result.status.should eq(BurlRecipe::Run::Status::Done)
        example = Burl::Database.open(result.path.not_nil!)
        begin
          Burl::Notes.new(example.db).all.map(&.title).sort.should eq ["Done", "Tidy"]
        ensure
          example.close
        end
      end
    end
  end
end
