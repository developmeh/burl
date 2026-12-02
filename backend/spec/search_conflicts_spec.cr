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
      Search.run(notes, Q.new(kinds: [Kind::Conflicts])).header.should eq("Searching 2 notes for conflicts")
      SV.kind_word(Kind::Conflicts).should eq("conflicts")
      SV.kind_of("conflicts").should eq(Kind::Conflicts)
    end
  end
end
