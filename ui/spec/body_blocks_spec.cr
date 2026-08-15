require "./spec_helper"
require "../src/burl_ui/body_blocks"

# Ticket #46's second half: the body pane persists per block.
#
# `App` cannot be specced -- it requires raylib, and the whole reason
# `BodyBlocks` is its own module is that the interesting part need not.
# What is asserted here is the one thing the change is *for*: that a line
# keeps its block through typing, a split, a join and an undo, and that a
# one-line edit writes one row.
#
# The keystrokes are driven through the real `RaylibWidgets::TextEditor`
# rather than by hand-building id arrays. Hand-built arrays would assert
# that this file agrees with itself; the editor is what actually decides
# which half of a split keeps the id, and it is the half of the ticket
# already merged.
private def note_with(db : Burl::Database, body : String) : {Burl::Notes, Int64}
  notes = Burl::Notes.new(db.db)
  {notes, notes.create(nil, "Note", body: body).id}
end

private def editor_over(notes : Burl::Notes, id : Int64) : RaylibWidgets::TextEditor
  Burl::UI::BodyBlocks.editor_for(notes, id, notes.find(id).not_nil!.body)
end

private def block_ids(notes : Burl::Notes, id : Int64) : Array(String)
  notes.blocks.of(id).map(&.stable_id)
end

# The rowids, which is a strictly stronger question than the stable ids:
# a row deleted and reinserted under the same name would pass the stable
# id check and fail this one.
private def row_ids(notes : Burl::Notes, id : Int64) : Array(Int64)
  notes.blocks.of(id).map(&.id)
end

describe Burl::UI::BodyBlocks do
  describe ".editor_for" do
    it "seeds a line id per block, in the note's own order" do
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta\ngamma")
        editor = editor_over(notes, id)
        editor.text.should eq("alpha\nbeta\ngamma")
        editor.line_ids.should eq(block_ids(notes, id))
      end
    end

    it "keeps a blank line's identity, since a blank line is a block" do
      with_test_db do |db|
        notes, id = note_with(db, "a\n\n\nb")
        editor = editor_over(notes, id)
        editor.line_count.should eq(4)
        editor.line_ids.compact.size.should eq(4)
      end
    end

    it "falls back to nil ids for a note with no blocks at all" do
      # A broken state -- `Blocks#desynchronised` reports it -- but a
      # hand-restored database can be in it, and showing an empty pane
      # over a note that visibly has text would look like data loss and
      # then cause some. Nil ids mean the first flush stores every line.
      with_test_db do |db|
        notes, id = note_with(db, "text that will lose its rows")
        db.db.exec "DELETE FROM blocks WHERE note_id = :id", id
        editor = Burl::UI::BodyBlocks.editor_for(notes, id, "text that will lose its rows")
        editor.text.should eq("text that will lose its rows")
        editor.line_ids.should eq([nil])

        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        notes.blocks.text_of(id).should eq("text that will lose its rows")
        notes.blocks.consistent?.should be_true
      end
    end
  end

  describe ".flush!" do
    it "writes one row for one edited line and leaves the rest untouched" do
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta\ngamma")
        before_rows = row_ids(notes, id)
        before_ids = block_ids(notes, id)

        editor = editor_over(notes, id)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(1, 4))
        editor.insert_char('!')
        Burl::UI::BodyBlocks.flush!(notes, id, editor)

        notes.find(id).not_nil!.body.should eq("alpha\nbeta!\ngamma")
        block_ids(notes, id).should eq(before_ids)
        row_ids(notes, id).should eq(before_rows)
        editor.line_ids.should eq(before_ids)
      end
    end

    it "adds exactly one block when Enter splits a line, keeping the ids below" do
      # The headline. Through the whole-buffer path this rewrote and
      # re-minted every block below the caret, because index equality was
      # all it had to match on.
      with_test_db do |db|
        notes, id = note_with(db, "first\nsecond\nthird")
        before_ids = block_ids(notes, id)

        editor = editor_over(notes, id)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 5))
        editor.insert_newline
        Burl::UI::BodyBlocks.flush!(notes, id, editor)

        after = block_ids(notes, id)
        after.size.should eq(4)
        # The upper half kept the id, the three lines that did not move
        # kept theirs, and exactly one identity is new.
        after[0].should eq(before_ids[0])
        after[2].should eq(before_ids[1])
        after[3].should eq(before_ids[2])
        (after - before_ids).size.should eq(1)
        notes.find(id).not_nil!.body.should eq("first\n\nsecond\nthird")
        editor.line_ids.should eq(after)
      end
    end

    it "gives every line an id after a flush, however it was created" do
      with_test_db do |db|
        notes, id = note_with(db, "one")
        editor = editor_over(notes, id)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 3))
        editor.insert_text("\ntwo\nthree")
        editor.line_ids.count(&.nil?).should eq(2)

        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        editor.line_ids.compact.size.should eq(3)
        editor.line_ids.should eq(block_ids(notes, id))
      end
    end

    it "restores the same block, not a new one, when Enter is undone" do
      # Split, flush, join, flush -- the exact sequence a person types and
      # then changes their mind about, and the one where a heuristic
      # matcher produces two plausible and wrong answers.
      with_test_db do |db|
        notes, id = note_with(db, "together\ntail")
        before_ids = block_ids(notes, id)

        editor = editor_over(notes, id)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 2))
        editor.insert_newline
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        block_ids(notes, id).size.should eq(3)

        editor.delete_backward
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        notes.find(id).not_nil!.body.should eq("together\ntail")
        # The upper half's id is the one that survives a join, so the note
        # is back to the identities it started with -- nothing was minted
        # to name text that already had a name.
        block_ids(notes, id).should eq(before_ids)
      end
    end

    it "brings a block back under its own id when the editor's undo does" do
      # `TextEditor`'s snapshot carries the ids, so an undone deletion
      # hands back a line still carrying the id it was stored under. That
      # is what makes an undo an undo to every peer rather than a delete
      # and a create of textually identical content.
      with_test_db do |db|
        notes, id = note_with(db, "keep\ndoomed")
        before_ids = block_ids(notes, id)

        editor = editor_over(notes, id)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(1, 0))
        editor.delete_backward
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        notes.blocks.find(before_ids[1]).should be_nil

        editor.undo
        editor.line_ids.should eq(before_ids)
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        notes.find(id).not_nil!.body.should eq("keep\ndoomed")
        block_ids(notes, id).should eq(before_ids)
      end
    end

    it "leaves the two invariants true after every keystroke it can flush" do
      # `Blocks#desynchronised` and `Merkle#consistent?`, asked after each
      # flush rather than once at the end: the point of the pair is that
      # either can break on its own, and a run of edits that ends
      # consistent can have been inconsistent in the middle -- which is
      # exactly what a second device reading the file would have seen.
      with_test_db do |db|
        notes, id = note_with(db, "one [[Other]]\ntwo\n\nfour")
        notes.create(nil, "Other")
        editor = editor_over(notes, id)
        check = ->(what : String) do
          fail "#{what} desynchronised #{notes.blocks.desynchronised}" unless notes.blocks.consistent?
          fail "#{what} left the tree inconsistent" unless notes.merkle.consistent?
          fail "#{what} left the buffer disagreeing with its blocks" unless editor.text == notes.blocks.text_of(id)
          fail "#{what} left a line unnamed" if editor.line_ids.any?(&.nil?)
          fail "#{what} left the ids out of the note's order" unless editor.line_ids == block_ids(notes, id)
        end

        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 0))
        editor.insert_text("typed ")
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("typing at the top")

        editor.insert_newline
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("a split at the top")

        editor.delete_backward
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("the join that undoes it")

        editor.move_to(RaylibWidgets::TextEditor::Pos.new(3, 0))
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(3, 4), extending: true)
        editor.delete_selection
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("deleting a selection")

        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 0))
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(3, 0), extending: true)
        editor.delete_selection
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("deleting a multi-line selection")

        editor.undo
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("undoing it")

        editor.redo
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("redoing it")

        editor.insert_text("a\nb\nc\nd\ne")
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        check.call("pasting five lines")
      end
    end

    it "keeps the links derived from the body it just wrote" do
      # `Notes#set_body` reconciled `links` from the body; a write path
      # that forgot to would leave the CONTEXT column describing a
      # sentence nobody has any more, and nothing would say so.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Target")
        source = notes.create(nil, "Source", body: "nothing here")

        editor = editor_over(notes, source.id)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 12))
        editor.insert_text(" [[Target]]")
        Burl::UI::BodyBlocks.flush!(notes, source.id, editor)
        notes.backlinks(target.id).map(&.id).should eq([source.id])

        editor.undo
        Burl::UI::BodyBlocks.flush!(notes, source.id, editor)
        notes.backlinks(target.id).should be_empty
      end
    end

    it "adopts a second writer's note wholesale rather than merging into it" do
      # ADR-0015: `burl-mcp` can rewrite a note's blocks while burl has it
      # open. The human's buffer is what wins -- the same promise
      # `Notes#set_body` made -- and the way that has to be spelled here
      # is that a block the buffer does not name is deleted. Without that
      # the other writer's replacement line would survive *beside* the
      # buffer's own and the note would silently grow a duplicate.
      with_test_db do |db|
        notes, id = note_with(db, "mine\nshared")
        editor = editor_over(notes, id)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 4))
        editor.insert_text(" edited")

        notes.set_body(id, "theirs\nshared")

        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        notes.find(id).not_nil!.body.should eq("mine edited\nshared")
        notes.blocks.of(id).size.should eq(2)
        notes.blocks.consistent?.should be_true
        notes.merkle.consistent?.should be_true
      end
    end

    it "re-seeds the ids a reload has to adopt from the other writer" do
      # And the other half of ADR-0015: when the caret is *not* in the
      # pane, `App#reload_from_disk!` rebuilds the editor. It must come
      # back holding the other writer's ids, or the next flush writes
      # stale ones over fresh blocks.
      with_test_db do |db|
        notes, id = note_with(db, "before")
        notes.set_body(id, "after, by somebody else")
        editor = editor_over(notes, id)
        editor.text.should eq("after, by somebody else")
        editor.line_ids.should eq(block_ids(notes, id))

        before_rows = row_ids(notes, id)
        Burl::UI::BodyBlocks.flush!(notes, id, editor)
        row_ids(notes, id).should eq(before_rows)
      end
    end
  end
end
