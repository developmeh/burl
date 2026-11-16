require "./spec_helper"

# ADR-0052, plan 185 slice 1: a remark against one line.
#
# The anchor is kept right by three triggers on `blocks`, not by any
# caller, so the examples below reach the table through *different*
# writers on purpose -- including ones that never call
# `WriteConflicts.sweep!` (`Blocks#delete`, `Blocks#restore_all`). A
# fixture that only used `Notes#set_body` would pass with the triggers
# replaced by a call beside `sweep!`, and prove nothing about the
# decision.
private AUTHOR = "ann-spec-device"

private def line_ids(notes : Burl::Notes, note_id : Int64) : Array(String)
  notes.blocks.of(note_id).map(&.stable_id)
end

private def row_of(db : Burl::Database, stable_id : String) : Burl::Annotations::Annotation
  Burl::Annotations.new(db.db).all.find { |a| a.stable_id == stable_id } ||
    raise "no annotation #{stable_id}"
end

describe Burl::Annotations do
  describe "#annotate" do
    it "stores the remark with its author, time and a snapshot of the line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        line = line_ids(notes, note.id)[1]

        made = notes.annotate(note.id, line, "why two?", AUTHOR)

        made.text.should eq("why two?")
        made.author.should eq(AUTHOR)
        made.line_stable_id.should eq(line)
        made.note_stable_id.should eq(note.stable_id)
        made.line_text.should eq("two")
        made.retired?.should be_false
        notes.annotations(note.id).map(&.stable_id).should eq([made.stable_id])
      end
    end

    it "defaults the author to this device" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one")
        made = notes.annotate(note.id, line_ids(notes, note.id)[0], "hm")
        made.author.should eq(Burl::DeviceId.current)
      end
    end

    # The snapshot is written once and never follows the line: that is
    # the whole of what makes an orphan legible (Paul, 2026-10-05).
    it "keeps the snapshot when the line is later edited in place" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        line = line_ids(notes, note.id)[1]
        made = notes.annotate(note.id, line, "remark", AUTHOR)

        notes.blocks.set_text(line, "two, edited")

        row_of(db, made.stable_id).line_text.should eq("two")
      end
    end

    it "refuses a line that belongs to another note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "a")
        b = notes.create(nil, "B", body: "b")
        expect_raises(Burl::Annotations::Error, /is not a line of note/) do
          notes.annotate(a.id, line_ids(notes, b.id)[0], "x", AUTHOR)
        end
        Burl::Annotations.new(db.db).all.should be_empty
      end
    end

    it "refuses an id that names no line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "a")
        expect_raises(Burl::Annotations::Error, /is not a line/) do
          notes.annotate(a.id, "0" * 32, "x", AUTHOR)
        end
      end
    end

    it "refuses empty text" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "a")
        expect_raises(Burl::Annotations::Error, /needs text/) do
          notes.annotate(a.id, line_ids(notes, a.id)[0], "  ", AUTHOR)
        end
      end
    end

    it "refuses an archived note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A", body: "a")
        line = line_ids(notes, a.id)[0]
        db.db.exec "UPDATE notes SET archived = 1 WHERE id = ?", a.id
        expect_raises(Burl::Annotations::Error, /archived/) do
          notes.annotate(a.id, line, "x", AUTHOR)
        end
      end
    end

    it "keeps two remarks on one line as two rows, in time order" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one")
        line = line_ids(notes, note.id)[0]
        first = notes.annotate(note.id, line, "first", AUTHOR)
        second = notes.annotate(note.id, line, "second", AUTHOR)
        notes.annotations(note.id).map(&.text).should eq(["first", "second"])
        first.stable_id.should_not eq(second.stable_id)
      end
    end

    # Two remarks made back to back can no longer share `at`: the second
    # is stamped at least 1 ms after the first (`Annotations.next_at`), so
    # they read in the order they were made however fast the machine is
    # (plan 281, seen on a fast build box).
    it "keeps two remarks made back to back in the order they were made" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one")
        line = line_ids(notes, note.id)[0]
        first = notes.annotate(note.id, line, "first", AUTHOR)
        second = notes.annotate(note.id, line, "second", AUTHOR)
        second.at.should be > first.at
        notes.annotations(note.id).map(&.text).should eq(["first", "second"])
      end
    end

    # A tie that does reach a file (pinned stamps, or a foreign writer)
    # reads by `stable_id`, which every copy holds, so copies agree. The
    # tie is forced here with the first remark's id the larger.
    it "reads a tie on at by stable_id, not by the order rows were inserted" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one")
        line = line_ids(notes, note.id)[0]
        first = notes.annotate(note.id, line, "first", AUTHOR)
        second = notes.annotate(note.id, line, "second", AUTHOR)
        db.db.exec "UPDATE annotations SET at = ? WHERE stable_id IN (?, ?)", first.at, first.stable_id, second.stable_id
        db.db.exec "UPDATE annotations SET stable_id = ? WHERE stable_id = ?", "f" * 32, first.stable_id
        db.db.exec "UPDATE annotations SET stable_id = ? WHERE stable_id = ?", "0" * 32, second.stable_id
        notes.annotations(note.id).map(&.text).should eq(["second", "first"])
        Burl::Annotations.new(db.db).all.map(&.text).should eq(["second", "first"])
      end
    end

    it "lists live remarks in line order, retired ones last" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        ids = line_ids(notes, note.id)
        notes.annotate(note.id, ids[2], "on three", AUTHOR)
        notes.annotate(note.id, ids[0], "on one", AUTHOR)
        notes.annotate(note.id, ids[1], "on two", AUTHOR)
        notes.blocks.delete(ids[0])
        notes.annotations(note.id).map(&.text).should eq(["on two", "on three", "on one"])
      end
    end
  end

  describe "the triggers" do
    # Follow (Paul, 2026-10-05). A whole-body write re-mints a line whose
    # text changed at its index -- `Blocks#replace_all`'s one UPDATE of
    # `stable_id` -- and the remark goes with it.
    it "follows a line re-minted by a whole-body write" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        old = line_ids(notes, note.id)[1]
        made = notes.annotate(note.id, old, "remark", AUTHOR)

        notes.set_body(note.id, "one\nTWO\nthree")

        fresh = line_ids(notes, note.id)[1]
        fresh.should_not eq(old)
        row = row_of(db, made.stable_id)
        row.line_stable_id.should eq(fresh)
        row.retired?.should be_false
        row.line_text.should eq("two")
      end
    end

    # The cost Paul accepted with *follow*: an index shift re-mints every
    # line below an insertion, and the remark lands on whatever line now
    # holds the old index. Pinned, so nobody mistakes it for a bug later.
    it "follows by index, so an insertion above moves the remark onto the shifted line" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        made = notes.annotate(note.id, line_ids(notes, note.id)[1], "about two", AUTHOR)

        notes.set_body(note.id, "zero\none\ntwo")

        row = row_of(db, made.stable_id)
        notes.blocks.of(note.id).find! { |b| b.stable_id == row.line_stable_id }.text.should eq("one")
      end
    end

    it "retires a remark whose line a whole-body write removed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        made = notes.annotate(note.id, line_ids(notes, note.id)[2], "remark", AUTHOR)

        notes.set_body(note.id, "one\ntwo")

        row = row_of(db, made.stable_id)
        row.retired?.should be_true
        row.line_text.should eq("three")
      end
    end

    # Plan 185 S2a: the footer's "N remarked lines" -- LINES, file-wide,
    # live only. Two remarks on one line are one; a second note counts;
    # a retired remark has no line to mark.
    it "counts lines with a live remark across the file, not remarks" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
        b = notes.create(nil, "Beta", body: "four")
        db.remarked_line_count.should eq(0)
        ids = line_ids(notes, a.id)
        notes.annotate(a.id, ids[0], "first", AUTHOR)
        notes.annotate(a.id, ids[0], "second on the same line", AUTHOR)
        notes.annotate(a.id, ids[2], "third line", AUTHOR)
        notes.annotate(b.id, line_ids(notes, b.id)[0], "other note", AUTHOR)
        db.remarked_line_count.should eq(3)

        notes.set_body(a.id, "one\ntwo")
        db.remarked_line_count.should eq(2)
      end
    end

    # `Blocks#delete` does not call `WriteConflicts.sweep!`. A design that
    # put the retirement beside the sweep would leave this remark live on
    # a line that no longer exists.
    it "retires through Blocks#delete, a path that never sweeps" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        line = line_ids(notes, note.id)[0]
        made = notes.annotate(note.id, line, "remark", AUTHOR)

        notes.blocks.delete(line)

        row_of(db, made.stable_id).retired?.should be_true
      end
    end

    it "does not move a retired remark when another line is re-minted" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        line = line_ids(notes, note.id)[1]
        made = notes.annotate(note.id, line, "remark", AUTHOR)
        notes.set_body(note.id, "one")
        notes.set_body(note.id, "ONE")
        row_of(db, made.stable_id).line_stable_id.should eq(line)
      end
    end

    # Ruling D says never deleted, and the missing foreign key is what
    # keeps that true across a note delete: the blocks cascade, the
    # retire trigger fires, and undo's re-insert under the original ids
    # revives every remark.
    it "retires on note delete and revives on undo, with the row never deleted" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one\ntwo")
        captured_blocks = notes.blocks.of(note.id)
        made = notes.annotate(note.id, captured_blocks[1].stable_id, "remark", AUTHOR)
        captured = notes.find(note.id).not_nil!

        notes.delete(note.id)
        row_of(db, made.stable_id).retired?.should be_true

        notes.restore(captured, blocks: captured_blocks)
        row = row_of(db, made.stable_id)
        row.retired?.should be_false
        notes.annotations(note.id).map(&.stable_id).should eq([made.stable_id])
      end
    end

    # Raw SQL, because the guarantee is about the table: a writer that has
    # never heard of annotations still keeps them right.
    it "holds for a raw sqlite DELETE" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Alpha", body: "one")
        line = line_ids(notes, note.id)[0]
        made = notes.annotate(note.id, line, "remark", AUTHOR)
        db.db.exec "DELETE FROM blocks WHERE stable_id = ?", line
        row_of(db, made.stable_id).retired?.should be_true
      end
    end
  end
end
