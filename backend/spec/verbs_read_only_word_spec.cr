require "./spec_helper"

# burl-coordinator, 2026-12-22: a step that is not allowed to write to a
# read-only note says where the note is, "in Deleted" or "archived". These
# five said "archived" of both. Each example says what was predicted.

private def row_args(pairs : Hash(String, Int64 | String), task : BurlRecipe::Task? = nil) : Burl::Verbs::Args
  raw = pairs.transform_values { |value| JSON::Any.new(value) }
  raw["_item"] = task.to_json_any if task
  Burl::Verbs::Args.new(JSON::Any.new(raw))
end

describe "a step that names a read-only note (plan 430)" do
  # Predicted: each of the five says "is in Deleted" of a note that was
  # deleted and "is archived" of one that was archived, and writes nothing.
  {"in Deleted" => true, "archived" => false}.each do |word, trashed|
    it "says the note is #{word}" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        inbox = notes.create(nil, "Inbox", format: "todotxt", body: "Buy stamps +home")
        page = notes.create(nil, "Page", format: "markdown", body: "| Task |\n|---|\n| One |")
        list = notes.create(nil, "List", format: "todotxt", body: "Walk +home")
        template = notes.create(nil, "Template", format: "markdown", body: "Hello")
        [page, list].each { |n| trashed ? Burl::Deleted.trash!(notes, n.id) : Burl::Archive.archive!(notes, n.id) }
        task = BurlRecipe::TaskSets.task(inbox.id, "Buy stamps +home").not_nil!
        before = notes.all.map { |n| {n.id, n.title, n.body} }
        calls = {
          "rows.add"           => row_args({"n" => page.id} of String => Int64 | String, task),
          "tasks.move"         => row_args({"n" => list.id} of String => Int64 | String, task),
          "note.make_todotxt"  => row_args({"title" => "New", "parent" => page.id} of String => Int64 | String),
          "note.from_template" => row_args({"title" => "New", "parent" => page.id, "template" => template.id} of String => Int64 | String),
          "task.move"          => row_args({"project" => "home", "from" => inbox.id, "to" => list.id} of String => Int64 | String),
        }
        calls.each do |name, args|
          verb = Burl::Verbs.find(name) || fail("no verb #{name}")
          expect_raises(Burl::Verbs::Refused, "is #{word}, so it is read-only") { verb.preview(notes, args) }
          expect_raises(Burl::Verbs::Refused, "is #{word}, so it is read-only") { verb.run(notes, args) }
        end
        notes.all.map { |n| {n.id, n.title, n.body} }.should eq before
      end
    end
  end
end
