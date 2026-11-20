require "./spec_helper"
require "../src/burl_ui/body_blocks"

# Ticket #46's second half: the body pane persists per block.
#
# This specs `BodyBlocks`, not an `App`. An `App` can be built here, with
# no window (`action_table_app_spec.cr` does); what this suite cannot
# link is raylib-cr itself, which `burl-ui-spec` leaves out (#280). But
# `BodyBlocks` is its own module so that the interesting part needs no
# `App` at all, and this asserts it there.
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

# A second writer adding one line to a note, keeping every existing
# block's identity (#417). Through `Blocks#reconcile` rather than
# `Notes#set_body`, because `#replace_all` re-mints every `stable_id` in
# the note and the scenario needs one foreign *insert* beside untouched
# lines, not a whole note that reads as foreign.
private def append_block(notes : Burl::Notes, id : Int64, text : String) : String
  lines = notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
  lines << {nil.as(String?), text}
  notes.blocks.reconcile(id, lines).last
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

  # Ticket #270: the flush `App` actually calls now carries the base
  # snapshot `#load` was captured with, and merges instead of clobbering.
  # The set-level matrix lives in backend/spec/buffer_merge_spec.cr;
  # what is asserted here is the half only this module owns -- the id
  # write-back discipline around `diverged`, and the base moving forward
  # across the editor's own saves.
  describe ".flush! against a base" do
    it "keeps an MCP append through a flush, and reports the buffer stale" do
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta")
        editor, base = Burl::UI::BodyBlocks.load(notes, id, notes.find(id).not_nil!.body)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 5))
        editor.insert_char('!')

        notes.set_body(id, "alpha\nbeta\n\nappended by mcp")

        merged = Burl::UI::BodyBlocks.flush!(notes, id, editor, base)
        merged.diverged.should be_true
        notes.find(id).not_nil!.body.should eq("alpha!\nbeta\n\nappended by mcp")
        # Diverged means the ids are not parallel to this buffer, so
        # none were written back -- the owner's job is a reload, and a
        # partial assignment here would be exactly the misalignment the
        # module header warns about.
        editor.line_count.should eq(2)
        editor.line_ids.should eq(base.map(&.stable_id))
      end
    end

    it "adopts an external edit under an idle buffer instead of flushing stale text over it" do
      # The DB-side half of "an idle-open note adopts the change": the
      # flush must not undo what the other writer wrote, and must say
      # the buffer no longer spells the note so `App` reloads it.
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta")
        editor, base = Burl::UI::BodyBlocks.load(notes, id, notes.find(id).not_nil!.body)

        notes.set_body(id, "alpha\nbeta rewritten outside")

        merged = Burl::UI::BodyBlocks.flush!(notes, id, editor, base)
        merged.diverged.should be_true
        notes.find(id).not_nil!.body.should eq("alpha\nbeta rewritten outside")
      end
    end

    it "does not conflict with its own previous save once the base moves forward" do
      # `App#flush_body!` re-reads the blocks into `@body_base` after
      # every undiverged save. Skip that and the user's last edit reads
      # as "both sides moved" on their next one -- the buffer would
      # fight itself, one save later.
      with_test_db do |db|
        notes, id = note_with(db, "line one\ntail")
        editor, base = Burl::UI::BodyBlocks.load(notes, id, notes.find(id).not_nil!.body)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 8))
        editor.insert_text(" first")
        Burl::UI::BodyBlocks.flush!(notes, id, editor, base).diverged.should be_false
        base = notes.blocks.of(id)

        editor.insert_text(" second")
        merged = Burl::UI::BodyBlocks.flush!(notes, id, editor, base)
        merged.diverged.should be_false
        merged.conflicts.should eq(0)
        notes.find(id).not_nil!.body.should eq("line one first second\ntail")
        editor.line_ids.should eq(block_ids(notes, id))
      end
    end

    # #417, and the example directly above is where it hid: that one
    # advances the base with `notes.blocks.of(id)` because that is what
    # `App#flush_body!` used to do, and with only one writer the two
    # answers are identical -- which is why the property held for a year
    # while the window was open the whole time.
    #
    # The window is between `#merge_buffer`'s COMMIT and that re-read.
    # A second writer landing in it puts its block into the *base*
    # without putting it into the editor, and on the next flush
    # `#merge_buffer` sees a base block the buffer does not name whose
    # base and live text are equal, excludes it from `foreign`, and
    # `#reconcile`'s doom-list deletes it as the person's own deletion.
    # No conflict row and no signal -- the pre-#270 clobber, arriving
    # through the path #270 was written to close.
    #
    # `merge.blocks` is read on the merge's own connection inside the
    # transaction that wrote them, so there is no gap. This is #277's
    # fix one layer up.
    it "417: the base a flush hands back cannot name a write that landed after it" do
      with_test_db do |db|
        notes, id = note_with(db, "line one\ntail")
        editor, base = Burl::UI::BodyBlocks.load(notes, id, notes.find(id).not_nil!.body)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 8))
        editor.insert_text(" first")

        merged = Burl::UI::BodyBlocks.flush!(notes, id, editor, base)
        merged.diverged.should be_false

        # A second writer lands in exactly the old gap. Through
        # `#reconcile` with the existing ids rather than `#set_body`,
        # because `#replace_all` re-mints every `stable_id` and would
        # make the whole note read as foreign -- this has to be one
        # foreign *insert* beside two untouched lines.
        foreign_id = append_block(notes, id, "from the assistant")

        # The assertion the fix is: the base handed back describes the
        # note as the flush left it, not as it stands now.
        merged.blocks.map(&.stable_id).should_not contain(foreign_id)
        notes.blocks.of(id).map(&.stable_id).should contain(foreign_id)

        # ...so the next flush meets the block as foreign and keeps it.
        editor.insert_text(" second")
        again = Burl::UI::BodyBlocks.flush!(notes, id, editor, merged.blocks)
        again.diverged.should be_true
        notes.blocks.of(id).map(&.text).should contain("from the assistant")
        notes.blocks.of(id).map(&.stable_id).should contain(foreign_id)
      end
    end

    # The presence the example above is only meaningful against.
    #
    # "The foreign block survived" proves nothing unless the same
    # sequence can be made to lose it, and this is the sequence: the
    # identical scenario with the base taken the way `App#flush_body!`
    # used to take it. It asserts a defect rather than a behaviour on
    # purpose, and it is the only place in this file that re-reads the
    # rows into a base -- if a change ever makes this example pass by
    # keeping the block, the fix above has stopped being load-bearing
    # and both should go together.
    it "417: and the re-read it replaced loses that write, which is why" do
      with_test_db do |db|
        notes, id = note_with(db, "line one\ntail")
        editor, base = Burl::UI::BodyBlocks.load(notes, id, notes.find(id).not_nil!.body)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 8))
        editor.insert_text(" first")

        Burl::UI::BodyBlocks.flush!(notes, id, editor, base).diverged.should be_false
        foreign_id = append_block(notes, id, "from the assistant")

        # The old line, verbatim: a fresh query, after the merge
        # committed, absorbing a write the editor never saw.
        stale_base = notes.blocks.of(id)
        stale_base.map(&.stable_id).should contain(foreign_id)

        editor.insert_text(" second")
        again = Burl::UI::BodyBlocks.flush!(notes, id, editor, stale_base)

        # Gone, silently: not diverged, no conflict queued, no row.
        again.diverged.should be_false
        again.conflicts.should eq(0)
        notes.blocks.of(id).map(&.stable_id).should_not contain(foreign_id)
      end
    end

    # This used to be "keeps both texts, user's line first", and both
    # halves of what it now asserts were the other way round before #338:
    # the note spelled two lines and the flag said so.
    #
    # The **`diverged` false** is the half that matters to this file, and
    # it is a property of the editor rather than of the merge. A flush
    # that diverges rebuilds the buffer from the rows, which throws away
    # the caret's column and the undo stack -- and the old behaviour
    # forced that on somebody *mid-word*, as the price of a line they did
    # not ask for. The line the buffer already holds is the line the note
    # now spells, so the ids stay parallel and nothing is yanked away.
    it "keeps the typist's line and queues the other, without a reload" do
      with_test_db do |db|
        notes, id = note_with(db, "contested")
        editor, base = Burl::UI::BodyBlocks.load(notes, id, notes.find(id).not_nil!.body)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 9))
        editor.insert_text(" by me")

        notes.blocks.set_text(base[0].stable_id, "contested by them")

        merged = Burl::UI::BodyBlocks.flush!(notes, id, editor, base)
        merged.diverged.should be_false
        merged.conflicts.should eq(1)
        notes.find(id).not_nil!.body.should eq("contested by me")
        # The ids are parallel again, which is the whole of what
        # `diverged: false` licenses a caller to do.
        editor.line_ids.should eq(block_ids(notes, id))

        queued = Burl::WriteConflicts.pending(db)
        queued.size.should eq(1)
        queued[0].mine_text.should eq("contested by me")
        queued[0].theirs_text.should eq("contested by them")
        queued[0].base_text.should eq("contested")
        # `Stored` and not `Submitted`: on this path the buffer is the
        # person's and the losing version is what a second writer had
        # already saved into the file.
        queued[0].origin.should eq(Burl::WriteConflicts::Origin::Stored)
        queued[0].block_stable_id.should eq(base[0].stable_id)

        notes.blocks.consistent?.should be_true
        notes.merkle.consistent?.should be_true
      end
    end

    it "hands `load`'s two halves over from the same read" do
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta")
        editor, base = Burl::UI::BodyBlocks.load(notes, id, notes.find(id).not_nil!.body)
        editor.line_ids.should eq(base.map(&.stable_id))
        base.map(&.text).should eq(["alpha", "beta"])
      end
    end
  end
end
