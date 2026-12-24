require "./spec_helper"
require "file_utils"
require "../src/burl/recipe_timer"
require "../src/burl/recipe_timer/check"

# Plan 430, slice TRIGGER: with burl closed, the recipe timer's check starts
# what a `Trigger:` line asks for (note 2871).

private def with_timer_notebook(&)
  root = File.tempname("trigger-timer")
  # Short, for the socket the check asks whether burl has the file open.
  cache = "/tmp/tt#{Random::Secure.hex(5)}"
  Dir.mkdir_p(root)
  Dir.mkdir_p(cache)
  saved = {ENV["XDG_STATE_HOME"]?, ENV["XDG_CACHE_HOME"]?}
  ENV["XDG_STATE_HOME"] = File.join(root, "state")
  ENV["XDG_CACHE_HOME"] = cache
  Burl::DeviceId.reset!
  begin
    yield File.join(root, "trigger.burl")
  ensure
    saved[0] ? (ENV["XDG_STATE_HOME"] = saved[0]) : ENV.delete("XDG_STATE_HOME")
    saved[1] ? (ENV["XDG_CACHE_HOME"] = saved[1]) : ENV.delete("XDG_CACHE_HOME")
    Burl::DeviceId.reset!
    FileUtils.rm_rf(root)
    FileUtils.rm_rf(cache)
  end
end

# A notebook with a recipe accepted on this computer, and, when `changed`, a
# note added under the watched one since.
private def timer_notebook(path : String, changed : Bool) : Nil
  db = Burl::Database.create(path)
  notes = Burl::Notes.new(db.db)
  trial = notes.create(nil, "Trial", "")
  notes.create(nil, "Log", "")
  recipe = notes.create(nil, "Count", body: "Recipe: Count\n  Trigger: the notes under [[Trial]] change\n" \
                                            "  Add text \"ran\" to [[Log]]", format: "recipe")
  Burl::Recipe::Acceptance.new(db.db, notes).accept!(recipe.id)
  Burl::Recipe::Trigger.accepted!(notes, Burl::Recipe::Trigger::Seen.new(path), recipe)
  notes.create(trial.id, "Page", "") if changed
  db.save
  db.close
end

describe "the recipe timer and a Trigger: line" do
  it "runs a triggered recipe for a change made while burl was closed, once" do
    with_timer_notebook do |path|
      timer_notebook(path, changed: true)
      first = Burl::RecipeTimer::Check.check(path, Time.utc(2099, 1, 5, 10, 0))
      {first.outcome, first.done.map(&.title)}.should eq({"ran", ["Count"]})
      Burl::RecipeTimer::Check.check(path, Time.utc(2099, 1, 5, 10, 5)).outcome.should eq "nothing"
    end
  end

  it "has nothing to do when nothing changed" do
    with_timer_notebook do |path|
      timer_notebook(path, changed: false)
      Burl::RecipeTimer::Check.check(path, Time.utc(2099, 1, 5, 10, 0)).outcome.should eq "nothing"
    end
  end

  # security-coordinator's condition a: the start is called by the timer and
  # the window only, never from the router or a sync's or drain's write.
  it "is the only caller of the start in the backend" do
    src = File.expand_path("../src", __DIR__)
    callers = Dir.glob("#{src}/**/*.cr").select { |file| File.read(file).includes?("Trigger.run_due!(") }
    callers.map(&.lchop("#{src}/")).sort!.should eq ["burl/recipe_timer/check.cr"]
  end
end
