require "./spec_helper"

# Epic RECIPES 2, slice 2: a recipe writes into a note in one copy of a
# notebook while a person types in the same note in another, and the two
# are merged. What the person typed is never lost. Each example says what
# was predicted.

private WT_PLAN = "Intro\n\n## Log\none\ntwo\n\n## Next\nkeep"

# Note Plan at home after the merge, and what waits there for an answer:
# `step` is run by hand in the copy, and at home the person makes `line`
# into `typed`.
private def wt_merge(step : String, line : String, typed : String) : {String, Array({String?, String})}
  body, waiting = "", [] of {String?, String}
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", body: WT_PLAN)
    recipe = notes.create(nil, "R", body: "Recipe: R\n  #{step}", format: "recipe")
    home.save
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        there = Burl::Notes.new(copy.db)
        ran = there.all.find! { |note| note.stable_id == recipe.stable_id }
        vocabulary = Burl::Recipe::Vocabulary.of(there)
        steps = Burl::Recipe::Run.plan(ran.body, "recipe", vocabulary, ran.id).as(Array(Burl::Recipe::Run::Step))
        run = Burl::Recipe::Run.new(there, steps, vocabulary, Time.utc(2026, 12, 21))
        run.run!
        run.records.compact_map(&.reason).should be_empty
      ensure
        copy.save
        copy.close
      end
      block = notes.blocks.of(plan.id).find! { |each| each.text == line }
      notes.blocks.set_text(block.stable_id, typed)
      home.save
      home.import_from!(copy_path)
      body = notes.find(plan.id).not_nil!.body
      waiting = Burl::Conflicts.pending(home).map { |row| {row.mine_text, row.theirs_text} }
    end
  end
  {body, waiting}
end

describe "a recipe's write merged with what a person typed" do
  # Predicted: the replaced line keeps its id, so the two meet on one line.
  # The person's text stays and the recipe's waits beside it.
  it "asks about a line both changed, and leaves the person's in place" do
    body, waiting = wt_merge(%(Replace line like "two" in [[Plan]] with "Filed by the recipe"), "two", "Call the bank")
    body.should eq WT_PLAN.sub("two", "Call the bank")
    waiting.should eq [{"Call the bank", "Filed by the recipe"}]
  end

  # Predicted: lines the recipe does not change keep their ids, so both
  # changes go in and nothing is asked.
  it "takes both when they changed different lines" do
    body, waiting = wt_merge(%(Replace line like "two" in [[Plan]] with "Filed by the recipe"), "keep", "kept, and more")
    body.should eq WT_PLAN.sub("two", "Filed by the recipe").sub("keep", "kept, and more")
    waiting.should be_empty
  end

  # Predicted: the line the person typed in outlives the recipe's Delete,
  # in the note or in a question about it.
  it "keeps a line typed in a section the recipe deletes" do
    body, waiting = wt_merge(%(Delete heading named "Log" in [[Plan]]), "two", "Call the bank")
    (body.includes?("Call the bank") || waiting.any? { |(mine, _)| mine == "Call the bank" }).should be_true
  end
end
