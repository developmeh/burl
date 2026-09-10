require "./spec_helper"
require "../src/burl_ui/virtual_note"

# `VirtualNote` (#495, #442): a rendering of a result, addressed by a
# handle and never by a row. What is specced is the part a golden
# cannot say: that the source document's line N is the task whose
# address `#address(N)` answers, that grouping follows the reader's
# order, and that a `TaskSource` re-run against a database that moved
# gives a different note while the handle stays the same object.
private def task(note_id : Int64, note_title : String, line : Int32, text : String)
  Burl::Tasks::Task.new(
    note_id: note_id, note_title: note_title, line: line,
    todo: Todotxt.parse_line(text))
end

private TASKS = [
  task(1, "One", 0, "(A) Call Mom @phone +family"),
  task(1, "One", 2, "x 2026-08-01 Buy milk @errands"),
  task(3, "Three", 0, "Ship it +burl ike:do"),
  task(3, "Three", 1, "Write the ADR +burl due:2026-09-12"),
]

describe Burl::UI::VirtualNote do
  describe "#source" do
    it "is one todo.txt line per task, in order, with no blank lines" do
      note = Burl::UI::VirtualNote.new("TASKS", TASKS)
      lines = Burl::Blocks.split(note.source)
      lines.should eq(TASKS.map(&.todo!.to_line))
      lines.none?(&.blank?).should be_true
    end

    it "parses to exactly as many tasks as it holds, so a lens index is a task index" do
      # The matrix and calendar address a task by its index in
      # `Todotxt.parse` order, and `Todotxt.parse` drops blank lines. A
      # document with none makes that index the `#tasks` index -- which
      # is the equality `#address` relies on and the one a blank line
      # would silently break.
      note = Burl::UI::VirtualNote.new("TASKS", TASKS)
      parsed = Todotxt.parse(note.source)
      parsed.size.should eq(note.count)
      parsed.each_with_index do |todo, index|
        todo.to_line.should eq(note.task(index).not_nil!.todo!.to_line)
      end
    end

    it "is empty for an empty result" do
      note = Burl::UI::VirtualNote.new("TASKS", [] of Burl::Tasks::Task)
      note.empty?.should be_true
      note.source.should eq("")
      note.sections.should be_empty
    end
  end

  describe "#address" do
    it "answers the address each line was read from, and nil past the end" do
      note = Burl::UI::VirtualNote.new("TASKS", TASKS)
      a = note.address(1).not_nil!
      a.note_id.should eq(1_i64)
      a.line.should eq(2)
      a.text.should eq("x 2026-08-01 Buy milk @errands")
      note.address(3).not_nil!.note_id.should eq(3_i64)
      note.address(4).should be_nil
      note.address(-5).should be_nil
    end
  end

  describe "#sections" do
    it "groups a note's run of tasks under its title, by index" do
      note = Burl::UI::VirtualNote.new("TASKS", TASKS)
      note.sections.map { |s| {s.title, s.note_id, s.first, s.count} }
        .should eq([{"One", 1_i64, 0, 2}, {"Three", 3_i64, 2, 2}])
      note.sections[1].range.to_a.should eq([2, 3])
    end

    it "starts a new section when the note changes, even to a title seen before" do
      # Two notes titled the same are two sections: the section is the
      # note, and the title is only what it is called.
      tasks = [task(1, "Same", 0, "a"), task(2, "Same", 0, "b"), task(1, "Same", 1, "c")]
      Burl::UI::VirtualNote.sections_of(tasks).map { |s| {s.note_id, s.first, s.count} }
        .should eq([{1_i64, 0, 1}, {2_i64, 1, 1}, {1_i64, 2, 1}])
    end
  end

  describe Burl::UI::VirtualNote::TaskSource do
    it "labels itself with the panel's word and the tag" do
      Burl::UI::VirtualNote::TaskSource.new.label.should eq("TASKS")
      tag = Burl::UI::TaskList::Tag.new(Burl::UI::TaskList::Kind::Project, "burl")
      Burl::UI::VirtualNote::TaskSource.new(tag).label.should eq("TASKS +burl")
      Burl::UI::VirtualNote::TaskSource.new.with_filter(tag).filter.should eq(tag)
    end

    it "reads todotxt tasks only, filtered the way the reader filters" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Chores", "Call Mom +family\nShip it +burl\n", format: "todotxt")
        notes.create(nil, "Prose", "- [ ] A markdown task +burl\n", format: "markdown")

        all = Burl::UI::VirtualNote::TaskSource.new.build(db.db)
        all.count.should eq(2)
        all.sections.map(&.title).should eq(["Chores"])

        tag = Burl::UI::TaskList::Tag.new(Burl::UI::TaskList::Kind::Project, "burl")
        one = Burl::UI::VirtualNote::TaskSource.new(tag).build(db.db)
        one.count.should eq(1)
        one.address(0).not_nil!.text.should eq("Ship it +burl")
        one.title.should eq("TASKS +burl")
      end
    end
  end

  describe Burl::UI::VirtualNote::Reference do
    it "holds a result and re-reads it on refresh, keeping the handle" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Chores", "Call Mom\n", format: "todotxt")
        ref = Burl::UI::VirtualNote::Reference.open(Burl::UI::VirtualNote::TaskSource.new, db.db)
        ref.note.count.should eq(1)
        ref.lens.should be_nil
        ref.label.should eq("TASKS")

        # The file moves under the handle -- a second writer, or the
        # reference's own tick -- and the note it holds is a stale
        # reading until it is re-taken.
        notes.set_body(note.id, "Call Mom\nPay rent\n")
        ref.note.count.should eq(1)
        before = ref.note
        ref.refresh!(db.db)
        ref.note.count.should eq(2)
        ref.note.should_not be(before)
        ref.note.address(1).not_nil!.text.should eq("Pay rent")
      end
    end

    it "carries a lens as an opaque value" do
      ref = Burl::UI::VirtualNote::Reference.new(
        Burl::UI::VirtualNote::TaskSource.new,
        Burl::UI::VirtualNote.new("TASKS", [] of Burl::Tasks::Task), "matrix")
      ref.lens.should eq("matrix")
      ref.lens = nil
      ref.lens.should be_nil
    end
  end
end
