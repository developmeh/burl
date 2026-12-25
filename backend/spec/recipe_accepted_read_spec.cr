require "./spec_helper"
require "../src/burl/to_accept"

# Whether recipes are accepted here, asked for many of them over one read
# of the notebook (`Burl::Recipe::AcceptedRead`), and the passes that use
# it. Helpers are prefixed `ar_`, since every backend spec shares one
# binary.

private AR_PUBLIC    = "Verb: Tidy {x: note}\n  Doc: Archives a note.\n  x: The note.\n  Archive x"
private AR_CALLS     = "Recipe: Weekly\n  Schedule: every day at 07:00\n  Tidy [[Box]]"
private AR_SCHEDULED = "Recipe: r\n  Schedule: every day at 07:00\n  Archive [[Box]]"
private AR_OWN       = "Recipe: Own\n  Schedule: every day at 07:00\n  Tidy [[Box]]\n  Mine [[Box]]\n\n" \
                       "Verb: Mine {x: note}\n  Doc: Renames it.\n  x: The note.\n  Rename x to \"Done\""
private AR_TODAY = "2099-01-05"

# A notebook that counts how often every note is read.
private class ArNotes < Burl::Notes
  getter alls = 0

  def all(including_views : Bool = false) : Array(Burl::Note)
    @alls += 1
    super
  end
end

private def ar_world(&)
  with_test_db do |db|
    notes = ArNotes.new(db.db)
    notes.create(nil, "Box")
    verbs = notes.create(nil, "Verbs")
    tidy = notes.create(verbs.id, "Tidy", AR_PUBLIC, format: "recipe")
    weekly = notes.create(nil, "Weekly", AR_CALLS, format: "recipe")
    plain = notes.create(nil, "Plain", AR_SCHEDULED, format: "recipe")
    never = notes.create(nil, "Never", AR_SCHEDULED, format: "recipe")
    acceptance = Burl::Recipe::Acceptance.new(db.db, notes, "device-a")
    acceptance.accept!(weekly.id).should be_true
    acceptance.accept!(plain.id).should be_true
    yield notes, acceptance, {tidy: tidy.id, weekly: weekly.id, plain: plain.id, never: never.id}
  end
end

private def ar_answers(notes, acceptance, ids) : Array(Bool)
  read = Burl::Recipe::AcceptedRead.new(acceptance, notes)
  ids.map { |id| read.accepted?(id) }
end

describe Burl::Recipe::AcceptedRead do
  it "answers as accepted? does for an accepted recipe, one that calls a verb note, and one never accepted" do
    ar_world do |notes, acceptance, n|
      ids = [n[:weekly], n[:plain], n[:never], n[:tidy]]
      ar_answers(notes, acceptance, ids).should eq([true, true, false, false])
      ids.map { |id| acceptance.accepted?(id) }.should eq([true, true, false, false])
    end
  end

  it "says no once the recipe's own text is edited" do
    ar_world do |notes, acceptance, n|
      notes.set_body(n[:plain], AR_SCHEDULED + "\n  Archive [[Box]]")
      ar_answers(notes, acceptance, [n[:plain], n[:weekly]]).should eq([false, true])
      acceptance.accepted?(n[:plain]).should be_false
    end
  end

  it "says no once a verb note the recipe calls is edited" do
    ar_world do |notes, acceptance, n|
      notes.set_body(n[:tidy], AR_PUBLIC + "\n  Archive x")
      ar_answers(notes, acceptance, [n[:weekly], n[:plain]]).should eq([false, true])
      acceptance.accepted?(n[:weekly]).should be_false
    end
  end

  it "answers as accepted? does for a recipe with a verb of its own beside the verb note it calls" do
    ar_world do |notes, acceptance, _|
      own = notes.create(nil, "Own", AR_OWN, format: "recipe")
      acceptance.accept!(own.id).should be_true
      acceptance.accepted?(own.id).should be_true
      ar_answers(notes, acceptance, [own.id]).should eq([true])
      notes.set_body(own.id, AR_OWN.sub("to \"Done\"", "to \"Filed\""))
      acceptance.accepted?(own.id).should be_false
      ar_answers(notes, acceptance, [own.id]).should eq([false])
    end
  end

  it "answers as accepted? does once a verb note the recipe calls is in Deleted" do
    ar_world do |notes, acceptance, n|
      notes.delete(n[:tidy])
      ar_answers(notes, acceptance, [n[:weekly], n[:plain]]).should eq([acceptance.accepted?(n[:weekly]), true])
    end
  end

  it "says no for a note that is not in its read" do
    ar_world do |notes, acceptance, _|
      ar_answers(notes, acceptance, [987_654_i64]).should eq([false])
    end
  end

  it "reads every note once, however many recipes it is asked about" do
    ar_world do |notes, acceptance, n|
      before = notes.alls
      read = Burl::Recipe::AcceptedRead.new(acceptance, notes)
      3.times { [n[:weekly], n[:plain], n[:never]].each { |id| read.accepted?(id) } }
      (notes.alls - before).should eq(1)
    end
  end
end

describe "the passes over one read of the notebook" do
  it "lists the recipes not accepted from one read of every note" do
    ar_world do |notes, acceptance, n|
      before = notes.alls
      Burl::Recipe::Schedule.unaccepted(notes, acceptance).map(&.id).should eq([n[:never]])
      (notes.alls - before).should eq(1)
    end
  end

  it "lists what waits for an accept from one read of every note, due lines included" do
    ar_world do |notes, acceptance, n|
      notes.create(nil, "Chores", "Sweep [[Plain]] due:2099-01-05\nMop [[Never]] due:2099-01-05", format: "todotxt")
      before = notes.alls
      list = Burl::ToAccept.read(notes, Set(Int64).new, acceptance, AR_TODAY)
      (notes.alls - before).should eq(1)
      list.recipes.map(&.note).should eq([n[:never]])
      list.lines.map { |row| {row.note, row.word} }.should eq([{n[:plain], "1 line waits"}])
    end
  end

  it "finds the same due lines with a read handed in as without one" do
    ar_world do |notes, acceptance, _|
      notes.create(nil, "Chores", "Sweep [[Plain]] due:2099-01-05\nMop [[Never]] due:2099-01-05", format: "todotxt")
      read = Burl::Recipe::AcceptedRead.new(acceptance, notes)
      handed = Burl::Recipe::TodoSchedule.due_lines(notes, acceptance, AR_TODAY, read)
      bare = Burl::Recipe::TodoSchedule.due_lines(notes, acceptance, AR_TODAY)
      handed.map { |entry| {entry.note.id, entry.line, entry.recipe.id} }.should eq(bare.map { |entry| {entry.note.id, entry.line, entry.recipe.id} })
      handed.size.should eq(1)
    end
  end
end
