require "./spec_helper"

# #525's cascade: what governs a note, and whether the answer is the
# whole of it.
#
# **The two orderings below are the point of this file.** A stop and a
# hole both end the walk and they mean opposite things -- complete
# against incomplete -- so a cascade that recorded only "the walk
# ended" would answer the same for both. These assert the verdicts
# DIFFER over the same four notes, arranged two ways.
private def with_line(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    guidance = Burl::Guidance.new(db.db)
    root = notes.create(nil, "Root", body: "r")
    a = notes.create(root.id, "A", body: "a")
    b = notes.create(a.id, "B", body: "b")
    c = notes.create(b.id, "C", body: "c")
    guidance.set(root.id, ["root rule"])
    guidance.set(a.id, ["never write to production"])
    guidance.set(b.id, ["b rule"])
    guidance.set(c.id, ["deploy freely"])
    db.save
    yield db, guidance, {root: root, a: a, b: b, c: c}
  end
end

describe "Burl::Guidance cascade (#525)" do
  it "is blocked when nothing has been accepted" do
    with_line do |_, guidance, n|
      result = guidance.cascade(n[:c].id)
      result.complete?.should be_false
      result.text.should be_nil
      # Outermost-first, so the FIRST thing unaccepted is the root.
      result.blocked.not_nil!.note_title.should eq("Root")
    end
  end

  it "returns every level, outermost first, once all are accepted" do
    with_line do |_, guidance, n|
      [n[:root], n[:a], n[:b], n[:c]].each { |note| guidance.accept!(note.id) }
      result = guidance.cascade(n[:c].id)
      result.complete?.should be_true
      result.segments.map(&.note_title).should eq(["Root", "A", "B", "C"])
      result.text.not_nil!.should contain("never write to production")
    end
  end

  # **Ordering 1: the hole is ABOVE the boundary.** A person drew a line
  # at B; what is above it was never going to be inherited, so A being
  # unaccepted cannot make C's answer incomplete.
  it "is COMPLETE when the hole sits above the stop" do
    with_line do |_, guidance, n|
      [n[:b], n[:c]].each { |note| guidance.accept!(note.id) }
      guidance.stop!(n[:b].id) # A and Root are outside the span
      result = guidance.cascade(n[:c].id)
      result.complete?.should be_true
      result.segments.map(&.note_title).should eq(["B", "C"])
      result.stopped_at.should eq(n[:b].stable_id)
      result.text.not_nil!.should_not contain("never write to production")
    end
  end

  # **Ordering 2: the hole sits INSIDE the span.** The same unaccepted
  # note, the same stop, moved one level — and the verdict flips. This
  # is the case a unified "the walk ended" would have called complete,
  # handing an agent C's rules with B's prohibition silently absent.
  it "is BLOCKED when the hole sits inside the stop's span" do
    with_line do |_, guidance, n|
      [n[:a], n[:c]].each { |note| guidance.accept!(note.id) }
      guidance.stop!(n[:a].id) # span is A, B, C -- and B is unaccepted
      result = guidance.cascade(n[:c].id)
      result.complete?.should be_false
      result.text.should be_nil
      result.blocked.not_nil!.note_title.should eq("B")
    end
  end

  # The re-arming the content-hash key buys: editing accepted guidance
  # makes it unaccepted again with no invalidation step.
  it "re-arms acceptance when the guidance changes" do
    with_line do |db, guidance, n|
      [n[:root], n[:a], n[:b], n[:c]].each { |note| guidance.accept!(note.id) }
      guidance.cascade(n[:c].id).complete?.should be_true
      guidance.set(n[:a].id, ["never write to production, and never on a Friday"])
      db.save
      result = guidance.cascade(n[:c].id)
      result.complete?.should be_false
      result.blocked.not_nil!.note_title.should eq("A")
    end
  end

  # Acceptance is this machine's, and another machine's row is not it.
  it "does not accept on another device's say-so" do
    with_line do |db, guidance, n|
      [n[:root], n[:a], n[:b], n[:c]].each { |note| guidance.accept!(note.id) }
      db.db.exec("UPDATE guidance_acceptance SET device = 'some-other-laptop'")
      guidance.cascade(n[:c].id).complete?.should be_false
    end
  end

  # **An archived ancestor still governs, and this pins it rather than
  # leaving it true by accident.**
  #
  # `Notes#ancestors` does not filter on `archived` today, so the walk
  # includes such a note and its guidance keeps applying. That is the
  # safe answer of the two available and it is worth an example,
  # because the unsafe one arrives by a plausible edit: adding an
  # `archived = 0` clause to that query would make **archiving a note
  # silently remove guidance from every child beneath it.** A
  # prohibition would disappear because somebody tidied their tree, and
  # nothing would report it -- from the walk's point of view there
  # would be nothing there to report.
  #
  # Archiving hides a note and makes it read-only (#538). It does not
  # revoke what the note said. If that is ever to change, an archived
  # ancestor must become a **hole** -- blocked, with a reason -- and
  # never an absence.
  it "keeps an archived ancestor's guidance governing its children" do
    with_line do |db, guidance, n|
      [n[:root], n[:a], n[:b], n[:c]].each { |note| guidance.accept!(note.id) }
      Burl::Notes.new(db.db).set_archived(n[:a].id, true)
      db.save

      result = guidance.cascade(n[:c].id)
      result.complete?.should be_true
      result.segments.map(&.note_title).should contain("A")
      result.text.not_nil!.should contain("never write to production")
    end
  end
end
