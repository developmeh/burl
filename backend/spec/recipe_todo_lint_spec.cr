require "./spec_helper"

# Plan 430 slice 6, item 5 (Paul, 2026-11-26: "As drawn: margin bar and
# the sentence on its own line, on the unticked line only"). A todo.txt
# schedule line (due: or rec:) that links a recipe this machine has not
# accepted is marked; a ticked line, a line with no schedule, a link to a
# note that is not a recipe, and an accepted recipe are not.

describe Burl::Recipe::TodoLint do
  it "marks the unticked schedule line that links an unaccepted recipe, and no other" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Tidy the inbox", body: "Recipe: r\n  Archive [[Inbox]]", format: "recipe")
      notes.create(nil, "Inbox")
      body = [
        "(A) Call Mom @phone +family",
        "x 2026-11-25 Run [[Tidy the inbox]] due:2026-11-25 rec:1d",
        "Run [[Tidy the inbox]] due:2026-11-26 rec:1d",
        "Read [[Inbox]] due:2026-11-26",
        "Look at [[Tidy the inbox]] sometime",
      ].join('\n')
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
      issues = Burl::Recipe::TodoLint.check(body, notes, acceptance)
      issues.map { |i| {i.line, i.message} }.should eq([
        {3, "Tidy the inbox is not accepted on this machine, so this line will not run."},
      ])
      issues[0].start.should eq(4)
      issues[0].stop.should eq(22)
      # Accepted on this machine: no mark. Another machine's acceptance does not count.
      recipe = notes.all.find! { |n| n.title == "Tidy the inbox" }
      Burl::Recipe::Acceptance.new(db.db, notes, "device-b").accept!(recipe.id)
      Burl::Recipe::TodoLint.check(body, notes, acceptance).size.should eq(1)
      acceptance.accept!(recipe.id)
      Burl::Recipe::TodoLint.check(body, notes, acceptance).should be_empty
    end
  end
end
