require "./spec_helper"
require "../src/burl"

# Search finds write conflicts (plan 2052 S5, REVIEW 2055 item 2): a
# `conflicts` kind lists every line with an unanswered write conflict, as
# a hit with its context lines, so the Conflicts view is a search and a
# person can save one of their own.

private alias Search = Burl::Search
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind
private alias SV = Burl::SmartView

# One collision on line `row` of note `id`: both sides add something
# different after a shared prefix, the shape that always collides
# (`write_conflicts_spec.cr`'s `collide!` says why).
private def collide_at!(notes : Burl::Notes, id : Int64, row : Int32, mine : String, theirs : String) : Nil
  base = notes.blocks.of(id)
  buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
  buffer[row] = {buffer[row][0], mine}
  notes.blocks.set_text(base[row].stable_id, theirs)
  notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
end

# Two notes. The first has conflicts on its second and fourth lines; the
# second has none, and mentions the same words.
private def with_conflicts(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    first = notes.create(nil, "Release", body: "intro\nshared line\nmiddle\nshared tail\nend").id
    notes.create(nil, "Quiet", body: "shared line\nnothing owed here")
    collide_at!(notes, first, 1, "shared line, mine", "shared line, theirs")
    collide_at!(notes, first, 3, "shared tail, mine", "shared tail, theirs")
    yield notes, first, db
  end
end

describe "search's conflicts kind" do
  it "is not a default kind, and alone is a search" do
    Q.new.kinds.should_not contain(Kind::Conflicts)
    Q.new(kinds: [Kind::Conflicts]).runnable?.should be_true
    Q.new(kinds: [Kind::Body]).runnable?.should be_false
  end

  it "lists every conflicted line, with its context, and nothing else" do
    with_conflicts do |notes, first, _|
      document = Search.run(notes, Q.new(kinds: [Kind::Conflicts]))
      document.sections.map(&.note_id).should eq([first])
      section = document.sections.first
      section.hit_lines.map(&.number).should eq([1, 3])
      section.hit_lines.flat_map(&.reasons).uniq.should eq([Kind::Conflicts])
      # One context line either side, as any search draws a hit.
      section.lines.map(&.number).should eq([0, 1, 2, 3, 4])
    end
  end

  it "stops listing a line once it is answered" do
    with_conflicts do |notes, first, db|
      block = notes.blocks.of(first)[1].stable_id
      Burl::WriteConflicts.resolve_line!(db, block, Burl::WriteConflicts::Resolution::Mine)
      document = Search.run(notes, Q.new(kinds: [Kind::Conflicts]))
      document.sections.first.hit_lines.map(&.number).should eq([3])
    end
  end

  it "keeps only the conflicted lines that match the text" do
    with_conflicts do |notes, _, _|
      document = Search.run(notes, Q.new(text: "tail", kinds: [Kind::Conflicts]))
      document.sections.flat_map(&.hit_lines).map(&.number).should eq([3])
    end
  end

  it "names itself in the header and in a view note" do
    with_conflicts do |notes, _, _|
      # Alone, the kind is the Conflicts view, and its header counts lines (S7).
      Search.run(notes, Q.new(kinds: [Kind::Conflicts])).header.should eq("2 lines in 1 note - newest first")
      SV.kind_word(Kind::Conflicts).should eq("conflicts")
      SV.kind_of("conflicts").should eq(Kind::Conflicts)
    end
  end
end

# Plan 2052 S7: the Conflicts view's own document -- the conflicts kind
# alone, with no text or chips.
describe "the Conflicts view's document" do
  it "counts lines and notes in its header, newest conflict first" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      older = notes.create(nil, "Older", body: "one\ntwo").id
      newer = notes.create(nil, "Newer", body: "three\nfour").id
      collide_at!(notes, older, 0, "one, mine", "one, theirs")
      collide_at!(notes, older, 1, "two, mine", "two, theirs")
      collide_at!(notes, newer, 0, "three, mine", "three, theirs")
      db.db.exec("UPDATE write_conflicts SET created_at = '2026-11-24T10:00:00.000Z'")
      db.db.exec("UPDATE write_conflicts SET created_at = '2026-12-01T10:00:00.000Z' WHERE block_stable_id = ?",
        notes.blocks.of(newer)[0].stable_id)
      document = Search.run(notes, Q.new(kinds: [Kind::Conflicts]))
      document.header.should eq("3 lines in 2 notes - newest first")
      document.sections.map(&.note_id).should eq([newer, older])
      # The control: the same kind with text is an ordinary search.
      Search.run(notes, Q.new(text: "one", kinds: [Kind::Conflicts])).header.should eq("Searching 2 notes for \"one\"")
    end
  end

  it "says there is nothing to answer, and offers no widening, when nothing is owed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Calm", body: "nothing owed")
      document = Search.run(notes, Q.new(kinds: [Kind::Conflicts]))
      document.sections.should be_empty
      document.empty_text.should eq(Burl::Search::Document::CONFLICTS_EMPTY)
      document.widenings.should be_empty
    end
  end
end

# Plan 2052 CONFLICTLIST (Paul, 2026-12-05: "the search doesn't list those
# conflicts using the chip"). The chip counts every unanswered line, and
# all three in Paul's file were on an archived note, which a search leaves
# out unless it asks. The view the chip opens lists them after the live
# ones, in the archived band, and its header counts what the chip counts.
describe "the Conflicts view the chip opens" do
  it "lists a conflict on an archived note, and its header matches the chip" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      live = notes.create(nil, "Live", body: "one\ntwo").id
      settled = notes.create(nil, "Settled", body: "three\nfour").id
      collide_at!(notes, live, 0, "one, mine", "one, theirs")
      collide_at!(notes, settled, 1, "four, mine", "four, theirs")
      # The archived note's conflict is the newer one, so newest first
      # alone would put it ahead of the live note.
      db.db.exec("UPDATE write_conflicts SET created_at = '2026-11-24T10:00:00.000Z'")
      db.db.exec("UPDATE write_conflicts SET created_at = '2026-12-01T10:00:00.000Z' WHERE block_stable_id = ?",
        notes.blocks.of(settled)[1].stable_id)
      Burl::Archive.archive!(notes, settled)
      Burl::WriteConflicts.pending_count(db).should eq(2)

      document = Search.run(notes, Q.conflicts_view)
      document.sections.map(&.note_id).should eq([live, settled])
      document.sections.map(&.archived).should eq([false, true])
      document.archived_band?.should be_true
      document.header.should eq("2 lines in 2 notes - newest first")
    end
  end

  it "lists an archived note's conflict when it is the only one, rather than the empty state" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      settled = notes.create(nil, "Settled", body: "three\nfour").id
      collide_at!(notes, settled, 0, "three, mine", "three, theirs")
      Burl::Archive.archive!(notes, settled)
      document = Search.run(notes, Q.conflicts_view)
      document.sections.map(&.note_id).should eq([settled])
      document.header.should eq("1 line in 1 note - newest first")
      document.empty_text.should be_nil
    end
  end

  it "is still the Conflicts view: its own header and empty state" do
    Q.conflicts_view.conflicts_only?.should be_true
    with_test_db do |db|
      document = Search.run(Burl::Notes.new(db.db), Q.conflicts_view)
      document.empty_text.should eq(Burl::Search::Document::CONFLICTS_EMPTY)
    end
  end
end
