require "./spec_helper"

# Plan 280, H2 (burl-ff, 2026-10-06; ruled tolerant, AC (b)): renaming a
# note crashed with `Burl::Blocks::Error: note N has 0 blocks, not M` when
# a note linking to it had a body but no `blocks` rows. No burl write path
# produces that state (measured on a copy of the repo's own notebook: 0 of
# 304 notes), but the render seeds make it on purpose and a person editing
# the file with stock sqlite3 can; `BodyBlocks.load` already tolerates it
# ("the first flush stores every line and the note repairs itself"), and
# the rename was the one path that crashed on it.
#
# The fixture is the seeds' recipe: drop the note's blocks (the
# materialising trigger empties the body) and write the body back with
# SQL. Every example first asserts that it fired -- no blocks, and
# `Blocks#desynchronised` naming exactly this note -- because a fixture
# that quietly failed would make every assertion below pass on a note
# that was never in the state.
private def strip_blocks!(db : Burl::Database, id : Int64, body : String) : Nil
  db.db.exec "DELETE FROM blocks WHERE note_id = ?", id
  db.db.exec "UPDATE notes SET body = ? WHERE id = ?", body, id
end

describe Burl::Notes do
  describe "#bind_link_ids! over a referrer with no blocks rows (plan 280, H2)" do
    it "binds the referrer on a rename, giving it the blocks that spell its body" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.\nA second line.")
        strip_blocks!(db, host.id, "Host [[Ghost]] here.\nA second line.")
        notes.blocks.of(host.id).should be_empty
        notes.blocks.desynchronised.should eq([host.id])

        notes.rename(x.id, "Ghost")

        bound = "Host [[Ghost::#{x.stable_id}]] here.\nA second line."
        notes.find(host.id).not_nil!.body.should eq(bound)
        notes.blocks.of(host.id).map(&.text).should eq(Burl::Blocks.split(bound))
        notes.blocks.desynchronised.should be_empty
        notes.links_out(host.id).map(&.id).should eq([x.id])
      end
    end

    # burl-44's rename undo (lane-renameundo), lane-h2b: the Binding records
    # the fresh blocks the bind gave the note, each with its pre-bind text,
    # so an undo (rename back, then `#unbind!`) reverts it as it reverts a
    # note that had blocks. Until lane-h2b this recorded `lines = []` and
    # the undo left the note bound.
    it "records the fresh blocks, and an undo reverts the note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.")
        strip_blocks!(db, host.id, "Host [[Ghost]] here.")
        notes.blocks.desynchronised.should eq([host.id])

        _, recorded = notes.recording_bindings { notes.rename(x.id, "Ghost") }
        recorded.map(&.note_id).should eq([host.id])
        recorded.first.lines.map { |(_, before, after)| {before, after} }
          .should eq([{"Host [[Ghost]] here.", "Host [[Ghost::#{x.stable_id}]] here."}])
        recorded.first.lines.first[0].should eq(notes.blocks.of(host.id).first.stable_id)

        notes.rename(x.id, "Second root note")
        notes.unbind!(recorded)
        notes.find(host.id).not_nil!.body.should eq("Host [[Ghost]] here.")
        notes.blocks.desynchronised.should be_empty
      end
    end

    # burl-ff's h3 (2026-10-06): a no-blocks referrer that ALSO links the
    # renamed note's old title and another note. A rename binds it in two
    # passes; the first gave it its blocks and recorded nothing, the second
    # recorded only its own lines, and the undo reverted half the note
    # (`[[Ghost]]` back, `[[Welcome::id]]` and `[[Getting started::id]]`
    # left bound). Now both passes are recorded and the undo is whole --
    # and it matches the same text in a referrer WITH blocks (burl-ff's
    # h3e), which is the control: the two must agree.
    it "undoes a two-pass rename whole, as it does for a referrer with blocks" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Welcome")
        x = notes.create(nil, "Getting started")
        text = "Two [[Ghost]] and [[Ghost|again]] and [[Welcome]] and [[Getting started]]."
        bare = notes.create(nil, "Bare host", body: text)
        held = notes.create(nil, "Held host", body: text)
        # Both hosts were created after Welcome and Getting started, so the
        # create bound those two already; write the unbound text back so
        # the rename is what binds them. `held` keeps its blocks (the
        # control); `bare` loses them (the fixture), and that has to fire.
        notes.set_body(held.id, text)
        strip_blocks!(db, bare.id, text)
        notes.find(held.id).not_nil!.body.should eq(text)
        notes.blocks.of(held.id).size.should eq(1)
        notes.blocks.desynchronised.should eq([bare.id])

        _, recorded = notes.recording_bindings { notes.rename(x.id, "Ghost") }
        notes.find(bare.id).not_nil!.body.should_not eq(text)

        notes.rename(x.id, "Getting started")
        notes.unbind!(recorded)
        notes.find(held.id).not_nil!.body.should eq(text)
        notes.find(bare.id).not_nil!.body.should eq(text)
        notes.blocks.desynchronised.should be_empty
      end
    end

    # The competing arm: a referrer WITH blocks still goes through
    # `Blocks#rewrite_texts`, which keeps each line's id. `#replace_all`
    # would mint a fresh one for the changed line, so an id that survives
    # says the tolerant branch did not take a referrer it had no business
    # taking.
    it "still rewrites a referrer that has blocks in place, keeping its line's id" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.")
        before = notes.blocks.of(host.id)
        before.size.should eq(1)

        notes.rename(x.id, "Ghost")

        after = notes.blocks.of(host.id)
        after.map(&.stable_id).should eq(before.map(&.stable_id))
        after.first.text.should eq("Host [[Ghost::#{x.stable_id}]] here.")
      end
    end

    # And `#rewrite_texts`' own refusal is untouched: it still raises for a
    # rewrite that would change a note's line structure, the case it exists
    # to refuse. The tolerant branch is for a note with NO blocks only.
    it "leaves rewrite_texts refusing a line-count change" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        host = notes.create(nil, "Host", body: "one\ntwo")
        expect_raises(Burl::Blocks::Error, /has 2 blocks, not 1/) do
          notes.blocks.rewrite_texts(host.id, ["one"])
        end
      end
    end
  end
end
