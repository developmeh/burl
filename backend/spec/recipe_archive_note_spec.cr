require "./spec_helper"

# A step that archives had a gray note, "cannot be fully undone" (plan 430
# backlog (h)). It was true while an archive dropped a note's history at
# once. Taking a run back now restores everything the archive changed, so
# the step has no mark.

describe "a step that archives" do
  it "has no mark, called directly or through a verb note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Old")
      notes.create(nil, "Tidy", body: "Verb: Tidy {x: note}\n  Doc: d\n  x: it\n  Archive x", format: "recipe")
      vocabulary = Burl::Recipe::Vocabulary.of(notes)
      {"Recipe: r\n  Archive [[Old]]", "Recipe: r\n  Tidy [[Old]]"}.each do |body|
        Burl::Recipe.marks(body, "recipe", vocabulary).should be_empty
        Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil).should_not be_a(String)
      end
    end
  end
end
