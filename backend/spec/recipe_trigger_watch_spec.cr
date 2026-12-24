require "./spec_helper"

# Plan 430, slice TRIGGER: which changes under a watched note count. The
# notes directly under it, and only those; never how they were written.

private def with_watched(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    watched = notes.create(nil, "Trial", "intro")
    plan = notes.create(watched.id, "Plan", "## Costs")
    trip = notes.create(watched.id, "Trip", "## Packing")
    other = notes.create(nil, "Other", "")
    yield notes, watched, plan, trip, other
  end
end

# The notes a change left different from what was seen before it.
private def differing(notes, watched, &) : Array(String)
  entry = Burl::Recipe::Trigger.look(notes, watched)
  yield
  Burl::Recipe::Trigger.changes(notes, entry).keys.sort!
end

private def ids(*them) : Array(String)
  them.to_a.map(&.stable_id).sort!
end

describe "what counts as a change under a watched note" do
  it "is nothing when nothing changed" do
    with_watched do |notes, watched|
      differing(notes, watched) { }.should be_empty
    end
  end

  it "counts a note added" do
    with_watched do |notes, watched|
      added = nil
      got = differing(notes, watched) { added = notes.create(watched.id, "New", "") }
      got.should eq [added.not_nil!.stable_id]
    end
  end

  it "counts a note removed" do
    with_watched do |notes, watched, plan|
      differing(notes, watched) { notes.delete(plan.id) }.should eq ids(plan)
    end
  end

  it "counts a note archived, and restored" do
    with_watched do |notes, watched, plan|
      differing(notes, watched) { notes.set_archived(plan.id, true) }.should eq ids(plan)
      differing(notes, watched) { notes.set_archived(plan.id, false) }.should eq ids(plan)
    end
  end

  it "counts a note renamed" do
    with_watched do |notes, watched, plan|
      differing(notes, watched) { notes.rename(plan.id, "Plans") }.should eq ids(plan)
    end
  end

  it "counts a note's text saved" do
    with_watched do |notes, watched, plan|
      differing(notes, watched) { notes.set_body(plan.id, "## Costs\n## Log") }.should eq ids(plan)
    end
  end

  it "counts a note moved out, and moved in" do
    with_watched do |notes, watched, plan, _, other|
      differing(notes, watched) { notes.move(plan.id, other.id, plan.sort_key) }.should eq ids(plan)
      differing(notes, watched) { notes.move(other.id, watched.id, "zz") }.should eq ids(other)
    end
  end

  it "counts a note put in another order" do
    with_watched do |notes, watched, plan, trip|
      first = notes.find(plan.id).not_nil!.sort_key
      differing(notes, watched) do
        notes.move(trip.id, watched.id, Burl::SortKey.between(nil, first))
      end.should eq ids(trip)
    end
  end

  # The one below is beside "a note's text saved": the watched note's own
  # text does not count.
  it "does not count the watched note's own text" do
    with_watched do |notes, watched|
      differing(notes, watched) { notes.set_body(watched.id, "another intro") }.should be_empty
    end
  end

  it "does not count a note added or saved deeper down" do
    with_watched do |notes, watched, plan|
      deep = nil
      differing(notes, watched) { deep = notes.create(plan.id, "Deep", "") }.should be_empty
      differing(notes, watched) { notes.set_body(deep.not_nil!.id, "words") }.should be_empty
    end
  end

  it "does not count a change outside the watched note" do
    with_watched do |notes, watched, _, _, other|
      differing(notes, watched) { notes.set_body(other.id, "words") }.should be_empty
    end
  end

  it "takes the state seen at the check, so a write made after it is still new" do
    with_watched do |notes, watched, plan|
      entry = Burl::Recipe::Trigger.look(notes, watched)
      notes.set_body(plan.id, "one")
      found = Burl::Recipe::Trigger.changes(notes, entry)
      notes.set_body(plan.id, "two")
      Burl::Recipe::Trigger.apply!(entry, found)
      Burl::Recipe::Trigger.changes(notes, entry).keys.should eq ids(plan)
    end
  end

  it "takes the current state of the notes a run wrote, and only theirs" do
    with_watched do |notes, watched, plan, trip|
      entry = Burl::Recipe::Trigger.look(notes, watched)
      notes.set_body(plan.id, "by the run")
      notes.set_body(trip.id, "by someone else")
      Burl::Recipe::Trigger.take!(notes, entry, [plan.id])
      Burl::Recipe::Trigger.changes(notes, entry).keys.should eq ids(trip)
    end
  end

  it "drops a note the run moved away, and keeps one it made" do
    with_watched do |notes, watched, plan, _, other|
      entry = Burl::Recipe::Trigger.look(notes, watched)
      notes.move(plan.id, other.id, plan.sort_key)
      made = notes.create(watched.id, "Made", "")
      Burl::Recipe::Trigger.take!(notes, entry, [plan.id, made.id])
      Burl::Recipe::Trigger.changes(notes, entry).should be_empty
    end
  end
end
