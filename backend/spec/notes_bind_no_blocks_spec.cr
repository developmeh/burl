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

    # burl-44's rename undo (lane-renameundo): with no blocks before the
    # write there is no "before" line to restore, so the Binding records
    # `lines = []`, and `#unbind!` leaves the note -- bound -- alone.
    it "records nothing to reverse, and an undo neither raises nor unbinds" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Ghost]] here.")
        strip_blocks!(db, host.id, "Host [[Ghost]] here.")
        notes.blocks.desynchronised.should eq([host.id])

        _, recorded = notes.recording_bindings { notes.rename(x.id, "Ghost") }
        recorded.map(&.note_id).should eq([host.id])
        recorded.first.lines.should be_empty

        notes.unbind!(recorded)
        notes.find(host.id).not_nil!.body.should eq("Host [[Ghost::#{x.stable_id}]] here.")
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
