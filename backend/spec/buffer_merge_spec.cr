require "./spec_helper"

# Ticket #270: a buffer flushed against the **base** it was loaded from,
# so a second writer's blocks survive the flush instead of dying as
# lines the buffer "deleted".
#
# The external writes here are made through the same calls the real
# second writers make -- `Notes#set_body` is what the MCP server's
# append and set-body tools call (and it re-mints a changed line's
# stable id, which is half of what the merge has to see through), and
# `Blocks#set_text` is the per-block write another burl instance's own
# flush performs. The "buffer" is what `BodyBlocks` would hand over: one
# `{stable_id, text}` per line, ids from the load-time read.
private def note_with(db : Burl::Database, body : String) : {Burl::Notes, Int64}
  notes = Burl::Notes.new(db.db)
  {notes, notes.create(nil, "Note", body: body).id}
end

# The buffer as loaded: every line still spelling its base block.
private def buffer_of(base : Array(Burl::Blocks::Block)) : Array({String?, String})
  base.map { |block| {block.stable_id.as(String?), block.text} }
end

private def merged_and_sane(notes : Burl::Notes, id : Int64) : String
  notes.blocks.consistent?.should be_true
  notes.merkle.consistent?.should be_true
  notes.blocks.text_of(id)
end

describe Burl::Blocks do
  describe "#merge_buffer" do
    it "keeps an externally appended block through a flush that edits another line" do
      # The ticket's headline: MCP appends while the editor holds the
      # note, the user keeps typing, and the very next flush used to
      # delete the appended block as a line the buffer never named.
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta")
        base = notes.blocks.of(id)
        buffer = buffer_of(base)
        buffer[0] = {buffer[0][0], "alpha edited"}

        notes.set_body(id, "alpha\nbeta\n\nappended by mcp")

        merged = notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_true
        merged.conflicts.should eq(0)
        merged_and_sane(notes, id).should eq("alpha edited\nbeta\n\nappended by mcp")
      end
    end

    it "adopts a set_body rewrite under an idle buffer without resurrecting the old line" do
      # `set_body` -> `replace_all` re-mints a changed line's stable id
      # in the same slot. Without the ordinal-successor matching the
      # idle buffer would resurrect its dead id *beside* the rewrite and
      # the note would spell the line twice.
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta")
        base = notes.blocks.of(id)

        notes.set_body(id, "alpha\nbeta rewritten outside")

        merged = notes.merge_body_lines(id, buffer_of(base), base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_true
        merged.conflicts.should eq(0)
        merged_and_sane(notes, id).should eq("alpha\nbeta rewritten outside")
        notes.blocks.count(id).should eq(2)
      end
    end

    it "keeps a per-block foreign edit under an idle line rather than the stale buffer text" do
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta")
        base = notes.blocks.of(id)

        notes.blocks.set_text(base[1].stable_id, "beta from the other burl")

        merged = notes.merge_body_lines(id, buffer_of(base), base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_true
        merged_and_sane(notes, id).should eq("alpha\nbeta from the other burl")
      end
    end

    it "composes both sides' edits to one block when the regions do not overlap" do
      # Diff3's own doctrine example, at the granularity it was scoped
      # to: one line, two disjoint character regions.
      with_test_db do |db|
        notes, id = note_with(db, "(A) task")
        base = notes.blocks.of(id)

        notes.blocks.set_text(base[0].stable_id, "(A) task +tag")

        merged = notes.merge_body_lines(id, [{base[0].stable_id.as(String?), "(B) task"}], base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_true
        merged.conflicts.should eq(0)
        merged_and_sane(notes, id).should eq("(B) task +tag")
      end
    end

    it "keeps the editor's line and queues the foreign text when the two edits genuinely overlap" do
      # Ticket #338, and this example is where its behaviour changed.
      # It used to assert the doubling -- both texts as adjacent lines,
      # `diverged` true -- on the grounds that keeping both destroys
      # nothing. It destroyed nothing and told nobody, permanently, and
      # the count went over the wire to the *other* writer.
      #
      # Now: the buffer's line stands, the foreign text is queued
      # against the block's `stable_id` for the person to answer, and
      # `diverged` is **false** -- the note spells exactly what the
      # buffer holds, so the editor keeps its ids and its caret. The
      # reload the old shape forced was the cost of the inserted line,
      # not of the collision.
      with_test_db do |db|
        notes, id = note_with(db, "shared line\ntail")
        base = notes.blocks.of(id)
        buffer = buffer_of(base)
        buffer[0] = {buffer[0][0], "shared line mine"}

        notes.blocks.set_text(base[0].stable_id, "shared line theirs")

        merged = notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_false
        merged.conflicts.should eq(1)
        merged_and_sane(notes, id).should eq("shared line mine\ntail")

        queued = Burl::WriteConflicts.pending(db)
        queued.size.should eq(1)
        queued[0].block_stable_id.should eq(base[0].stable_id)
        queued[0].base_text.should eq("shared line")
        queued[0].mine_text.should eq("shared line mine")
        queued[0].theirs_text.should eq("shared line theirs")
        queued[0].number.should eq(1)
        queued[0].of_line.should eq(1)
      end
    end

    it "still deletes a line the user deleted when nobody else touched it" do
      with_test_db do |db|
        notes, id = note_with(db, "keep\ndoomed")
        base = notes.blocks.of(id)

        merged = notes.merge_body_lines(id, [buffer_of(base)[0]], base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_false
        merged_and_sane(notes, id).should eq("keep")
      end
    end

    it "lets a foreign edit outlive the user's deletion of the same line" do
      # `Import`'s own rule -- deletion loses to edit -- applied across
      # the buffer boundary.
      with_test_db do |db|
        notes, id = note_with(db, "keep\ncontested")
        base = notes.blocks.of(id)

        notes.blocks.set_text(base[1].stable_id, "contested, edited outside")

        merged = notes.merge_body_lines(id, [buffer_of(base)[0]], base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_true
        merged_and_sane(notes, id).should eq("keep\ncontested, edited outside")
      end
    end

    it "lets a set_body rewrite outlive the user's deletion, through the re-mint" do
      # Same rule, arriving in `replace_all`'s clothing: the foreign
      # edit shows up as a new stable id in the deleted line's slot.
      with_test_db do |db|
        notes, id = note_with(db, "keep\ncontested")
        base = notes.blocks.of(id)

        notes.set_body(id, "keep\ncontested, rewritten outside")

        merged = notes.merge_body_lines(id, [buffer_of(base)[0]], base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_true
        merged_and_sane(notes, id).should eq("keep\ncontested, rewritten outside")
      end
    end

    it "adopts a foreign deletion of a line the user left alone" do
      with_test_db do |db|
        notes, id = note_with(db, "keep\ngone outside")
        base = notes.blocks.of(id)

        notes.blocks.delete(base[1].stable_id)

        merged = notes.merge_body_lines(id, buffer_of(base), base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_true
        merged_and_sane(notes, id).should eq("keep")
      end
    end

    it "resurrects a foreign-deleted line the user had edited" do
      # The other direction of deletion-loses-to-edit.
      with_test_db do |db|
        notes, id = note_with(db, "keep\ncontested")
        base = notes.blocks.of(id)
        buffer = buffer_of(base)
        buffer[1] = {buffer[1][0], "contested, edited here"}

        notes.blocks.delete(base[1].stable_id)

        merged = notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_false
        merged_and_sane(notes, id).should eq("keep\ncontested, edited here")
      end
    end

    it "is the plain flush when nothing external happened: ids parallel, identities kept" do
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta\ngamma")
        base = notes.blocks.of(id)
        buffer = buffer_of(base)
        buffer[1] = {buffer[1][0], "beta!"}

        merged = notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
        merged.diverged.should be_false
        merged.conflicts.should eq(0)
        merged.ids.should eq(base.map(&.stable_id))
        merged_and_sane(notes, id).should eq("alpha\nbeta!\ngamma")
      end
    end

    it "derives links from the merged body, not the buffer's" do
      # The three obligations rule: an incoming `[[Wiki link]]` written
      # by the other side has to become an edge off *this* flush, since
      # this flush is the write that makes its text the note's body.
      with_test_db do |db|
        notes, id = note_with(db, "plain line")
        target = notes.create(nil, "Target")
        base = notes.blocks.of(id)

        notes.set_body(id, "plain line\n\nsee [[Target]]")

        notes.merge_body_lines(id, buffer_of(base), base, Burl::Blocks::Side::Mine)
        notes.links_out(id).map(&.id).should contain(target.id)
      end
    end
  end
end
