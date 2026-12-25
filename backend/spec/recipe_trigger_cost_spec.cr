require "./spec_helper"
require "file_utils"

# What one look for a `Trigger:` change reads (note 2871): every note once,
# to ask whether the recipe is accepted, and of the notes under the watched
# one only those whose hash moved. Every `look_` and `Look` name is this
# file's own.

# A notebook that counts its whole reads and which notes are read one by one.
private class LookNotes < Burl::Notes
  getter alls = 0
  getter read = [] of Int64

  def all(including_views : Bool = false) : Array(Burl::Note)
    @alls += 1
    super
  end

  def find(id : Int64, on : Burl::Merkle::Session = @db) : Burl::Note?
    @read << id
    super
  end

  # The whole reads `yield` makes, and how often it reads each of `ids`.
  def look_counts(ids : Array(Int64), &) : {Int32, Array(Int32)}
    alls = @alls
    @read.clear
    yield
    {@alls - alls, ids.map { |id| @read.count(id) }}
  end
end

# A trial note with `pages` under it and an accepted recipe that watches it,
# looked at once since, so nothing is left to run.
private def look_world(pages : Int32, &)
  state = File.tempname("burl-look")
  begin
    with_test_db do |db|
      notes = LookNotes.new(db.db)
      log = notes.create(nil, "Log")
      trial = notes.create(nil, "Trial")
      under = Array.new(pages) { |i| notes.create(trial.id, "Page #{i}", "text #{i}").id }
      recipe = notes.create(nil, "Count", "Recipe: Count\n  Trigger: the notes under [[Trial]] change\n" \
                                          "  Add text \"ran\" to [[#{log.title}]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      acceptance.accept!(recipe.id).should be_true
      seen = Burl::Recipe::Trigger::Seen.new("/look.burl", state)
      Burl::Recipe::Trigger.accepted!(notes, seen, recipe)
      runs = Burl::Recipe::Trigger::RunLog.new(db.db)
      look = -> { Burl::Recipe::Trigger.due_count(notes, acceptance, runs, seen, Time.utc(2099, 1, 5, 10, 0), "device-a") }
      yield notes, under, look
    end
  ensure
    FileUtils.rm_rf(state)
  end
end

describe "what one look for a Trigger change reads" do
  {3, 30}.each do |pages|
    it "reads none of #{pages} unchanged pages, and the notebook once" do
      look_world(pages) do |notes, under, look|
        notes.look_counts(under) { look.call.should eq(0) }.should eq({1, [0] * pages})
      end
    end

    it "reads only the one of #{pages} pages that was saved" do
      look_world(pages) do |notes, under, look|
        notes.set_body(under[1], "saved again")
        counts = [0] * pages
        counts[1] = 2 # once to compare it, once for when it was saved
        notes.look_counts(under) { look.call }.should eq({1, counts})
      end
    end
  end
end
