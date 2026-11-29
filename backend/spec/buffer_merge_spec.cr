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

# #277's window, made deterministic.
#
# `#merge_buffer` reads the note's blocks, computes the merged line list
# against that read, and hands it to `#reconcile`, which **reads again**.
# Two queries, no transaction around them -- `#deferring_hash` takes
# none, deliberately and for `#replace_all`'s deadlock reason. A write
# landing between those two reads is invisible to the merge and present
# for the reconcile, and `#reconcile` dooms every block the merged list
# does not name.
#
# The window is a frame's fraction, so a spec that waited for it by luck
# would be a spec that passed by luck. This subclass is the seam: it
# runs a callback after the first `#of` of a call, which is exactly
# between the two reads, and nothing in production has it. Overriding
# the one-argument `#of` catches both sites because `#reconcile` reaches
# it through the same method.
private class InterleavedBlocks < Burl::Blocks
  def initialize(db : DB::Database, @after_first_read : Proc(Nil))
    super(db)
    @reads = 0
  end

  # **Both overloads.** The fix moved the authoritative read from the
  # pool (`#of(note_id)`) onto the transaction's connection
  # (`#of(session, note_id)`), and a seam hooked to only one of them
  # stops firing when that happens -- which is precisely what a
  # regression test must not do quietly. It was caught here by the
  # `fired` assertion below rather than by reading the diff, which is
  # the argument for asserting a fixture fired at all.
  def of(note_id : Int64) : Array(Burl::Blocks::Block)
    fire { super }
  end

  def of(session : DB::Database | DB::Connection,
         note_id : Int64) : Array(Burl::Blocks::Block)
    fire { super }
  end

  private def fire(&)
    rows = yield
    @reads += 1
    @after_first_read.call if @reads == 1
    rows
  end

  getter reads
end

# Can another connection start a write right now? Asked with
# `busy_timeout=0`, so it answers immediately instead of waiting out
# `Database::BUSY_TIMEOUT_MS` -- five seconds is the honest cost of
# finding this out through a real `Burl::Database` write, and the
# question is only whether the lock is held.
private def write_lock_free?(path : String) : Bool
  # The rescue is around the whole `DB.open`, not around the `exec`
  # alone: a refused `BEGIN IMMEDIATE` leaves the connection with a
  # statement to clean up, and closing the pool is where that surfaces.
  # Catching only at the `exec` let "database is locked" escape from the
  # close instead, which read as the probe failing rather than answering.
  begin
    DB.open("sqlite3://#{path}?busy_timeout=0") do |probe|
      probe.exec "BEGIN IMMEDIATE"
      probe.exec "ROLLBACK"
    end
    true
  rescue SQLite3::Exception
    false
  end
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

    # Ticket #104, and it is the example above with the one condition
    # that makes it a different case removed: **the buffer is untouched.**
    #
    # #104 reports the loss as happening "if toggling between src and nav
    # modes", and the mode toggle is what produces this exact state.
    # `App#leave_body_editor!` calls `#flush_body!` **unconditionally** --
    # there is no dirty guard on it, by design, because a flush that
    # merges costs nothing when there is nothing to merge. So leaving the
    # editor writes, whether or not a key was pressed, and the buffer it
    # writes is one that has never named the appended block.
    #
    # **This was the empty cell of a 2x2**, and the grid is the argument:
    #
    # |               | foreign REWRITE            | foreign APPEND |
    # |---------------|----------------------------|----------------|
    # | buffer TOUCHED| (covered elsewhere)        | line 102       |
    # | buffer IDLE   | lines 194, 213             | **here**       |
    #
    # An idle buffer and an append are separately covered and were never
    # covered together. That matters because they fail differently: a
    # rewrite re-mints an id in an existing slot, which the
    # ordinal-successor matching handles, while an append is a block at
    # an ordinal the base has nothing at -- and pre-#270 it was deleted
    # as a line the buffer never named. An idle buffer names fewer lines
    # than a typed-in one, so it is the weakest case for the splice, not
    # the strongest.
    #
    # An earlier draft of this comment claimed every other example has
    # the buffer differing from its base. That was false when it was
    # typed -- 194 and 213 both pass `buffer_of(base)` untouched -- and a
    # count in a spec file is exactly what the next reader trusts instead
    # of re-counting. "This was the missing cell" is checkable forever.
    #
    # The App-level path this stands in for cannot be scripted today:
    # `App#run_script` replays every step before the first `#update`
    # (`app_script.cr:49`), while `BURL_UI_EXTERNAL_WRITE` fires at a
    # frame number, so "enter the editor, write from outside, leave the
    # editor" is not expressible as a render scenario. This is the same
    # sequence at the layer that actually decides it.
    it "104: an untouched buffer flushed on a mode switch keeps an external append" do
      with_test_db do |db|
        notes, id = note_with(db, "alpha\nbeta")
        base = notes.blocks.of(id)
        # Not edited, not re-keyed, not marked dirty: the buffer as
        # `BodyBlocks.load` built it and as a person who typed nothing
        # leaves it.
        buffer = buffer_of(base)

        notes.set_body(id, "alpha\nbeta\n\nappended by mcp")

        merged = notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
        # `diverged` rather than "nothing happened": the flush has to
        # report that the buffer no longer spells the note, because that
        # is what makes `#flush_body!` rebuild the editor instead of
        # leaving the person looking at text the file does not hold.
        merged.diverged.should be_true
        merged.conflicts.should eq(0)
        merged_and_sane(notes, id).should eq("alpha\nbeta\n\nappended by mcp")
        # And the buffer's own two lines kept their identities rather
        # than being re-minted by a write that had nothing to say about
        # them -- the property a whole-body write would lose silently.
        surviving = notes.blocks.of(id).map(&.stable_id)
        surviving[0, 2].should eq(base.map(&.stable_id))
      end
    end

    # #277, and it is the file's headline example moved a few
    # microseconds later.
    #
    # The first example above is ticket #270's: MCP appends while the
    # editor holds the note, and the appended line survives the flush.
    # This is the identical scenario with the append landing *between*
    # the plan and the write. Measured on `6b9c014`, before the fix:
    # the note ended up `"alpha edited\nbeta"` -- two blocks silently
    # gone -- with `diverged` false, `conflicts` 0 and no
    # `write_conflicts` row. Not merely "pre-#270 semantics": when the
    # same append lands *before* the read, #270 returns `diverged: true`
    # and the editor reloads. In the window it returned false, so the
    # editor believed its buffer and nobody was told.
    #
    # **What this asserts is that the window is closed, not that the
    # race is won.** The fix takes the write lock before the read that
    # the plan is computed from, so at the moment the merge has planned
    # there is no gap for another writer to be in -- and that is what is
    # checked, from inside the gap, on another connection. Asking a real
    # `Burl::Database` write instead would answer the same question by
    # blocking for the full five-second `BUSY_TIMEOUT_MS` and raising.
    #
    # The seam assertions are not decoration. Hooking only the pool
    # overload of `#of` stopped firing the moment the fix moved the read
    # onto the transaction's connection, and `fired` is what said so
    # rather than a careful reading of the diff.
    it "277: holds the write lock across the read its merge is planned from" do
      with_scratch_path do |path|
        home = Burl::Database.create(path)
        begin
          notes = Burl::Notes.new(home.db)
          id = notes.create(nil, "Note", body: "alpha\nbeta").id
          home.save

          base = notes.blocks.of(id)
          buffer = buffer_of(base)
          buffer[0] = {buffer[0][0], "alpha edited"}

          # Sanity, and the control for the probe below: with no merge
          # running, another connection can start a write.
          write_lock_free?(path).should be_true

          free_in_the_window = true
          fired = 0
          blocks = InterleavedBlocks.new(home.db, -> do
            free_in_the_window = write_lock_free?(path)
            fired += 1
            nil
          end)

          merged = blocks.merge_buffer(id, buffer, base, Burl::Blocks::Side::Mine)

          fired.should eq(1)
          blocks.reads.should be >= 1
          # The assertion #277 is: no second writer can be between the
          # plan and the doom, because there is nothing to be between.
          free_in_the_window.should be_false
          # And the lock is given back.
          write_lock_free?(path).should be_true

          # `#merge_buffer` alone, so the hash is discharged here rather
          # than by `Notes#merge_body_lines`' trailing `touch!`.
          notes.merkle.touch!(id)
          notes.blocks.text_of(id).should eq("alpha edited\nbeta")
          merged.diverged.should be_false
          notes.blocks.consistent?.should be_true
          notes.merkle.consistent?.should be_true
        ensure
          home.close
        end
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

# #548: `Notes#merge_body` pairs the caller's lines with `base` **by
# index**, and its own comment names the premise that makes that sound
# -- *"this indexes into the base the caller actually read"*.
#
# **That premise is false whenever the base is one version older than
# the body the caller read**, and the ticket gives two ways in. The one
# specced here is the second and the one that needs no race at all:
# `#blocks_at` accepts **any** real hash of the note, so a caller
# reusing a hash from an earlier read is an accepted input. The MCP
# instructions tell a caller to pass `burl_note_read`'s hash as `base`,
# so a client that reads once and writes twice is already here.
#
# **The first way in -- the touch! window -- is not reachable and is not
# what this asserts.** Every merge path has run its `touch!` inside the
# window since #412, and the remaining nine methods were closed
# alongside this file. #548's own correction comment establishes that;
# it is recorded here because a reader meeting both changes together
# will otherwise read this example as the window's.
#
# The failure is silent. `conflicts` is 0 and `diverged` is true, which
# is exactly the signal a correct concurrent merge gives -- so this
# example exists to make the duplicate itself the assertion rather than
# the status.
describe "Notes#merge_body with a base older than the body the caller read" do
  # **`pending`, and deliberately not evidence of anything.** #548 is
  # open: this is the contract it names, written down where the fix will
  # have to make it pass, not a guard that currently guards. A pending
  # example is invisible in a green run -- it proves nothing and must
  # never be counted as though it did.
  #
  # It was red, measured, before it was marked: `["x", "a", "b", "c'"]`
  # expected, `["x", "a", "b", "c'", "c"]` got, `conflicts` 0. Delete the
  # `pending ` and it fails again today.
  pending "does not duplicate a line" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "n", "a\nb\nc").id
      stale = notes.blocks.of(id) # B0 = a,b,c
      stale_hash = db.merkle.hash_of(id).not_nil!

      # The owner's flush: a line inserted at the top, ids re-minted.
      notes.set_body(id, "x\na\nb\nc")

      # The caller read the NEW body and, through either way in, holds
      # the OLD hash.  It edits the last line and sends the whole body.
      base = notes.blocks_at(id, stale_hash).not_nil!
      merged = notes.merge_body(id, "x\na\nb\nc'", base)

      # The status says nothing is wrong, which is the point.
      merged.conflicts.should eq(0)

      # **The assertion is the text.** Every line the caller sent is
      # present, and no line is present twice.
      lines = merged.body.split('\n')
      lines.should eq(["x", "a", "b", "c'"])
      lines.size.should eq(lines.uniq.size)
    end
  end

  # #276's follow-up (note 664): a diverged caller has to find the line
  # each of its own lines became, a newly typed one included, or its
  # styling is lost. `buffer_ids` is parallel to the caller's lines: the
  # id each ended up under, the minted one for a line never stored, and
  # nil for one that adopted a foreign deletion.
  it "says, line for line, which id each buffer line ended up under, a new line's minted one included" do
    with_test_db do |db|
      notes, id = note_with(db, "a\nb\nc")
      base = notes.blocks.of(id)
      # Another writer adds a line at the top and deletes "c".
      notes.blocks.insert(id, "x", before: base[0].ordinal)
      notes.blocks.delete(base[2].stable_id)

      buffer = [
        {base[0].stable_id.as(String?), "a"},
        {nil.as(String?), "new one"},
        {base[1].stable_id.as(String?), "b"},
        {base[2].stable_id.as(String?), "c"}, # unchanged, so it adopts the deletion
        {nil.as(String?), "new two"},
      ]
      merged = notes.blocks.merge_buffer(id, buffer, base, Burl::Blocks::Side::Mine)
      notes.merkle.touch!(id)

      merged.diverged.should be_true
      merged.buffer_ids.size.should eq(5)
      merged.buffer_ids[0].should eq(base[0].stable_id)
      merged.buffer_ids[2].should eq(base[1].stable_id)
      merged.buffer_ids[3].should be_nil
      text_of = merged.blocks.to_h { |b| {b.stable_id, b.text} }
      text_of[merged.buffer_ids[1].not_nil!].should eq("new one")
      text_of[merged.buffer_ids[4].not_nil!].should eq("new two")
      merged_and_sane(notes, id).should eq("x\na\nnew one\nb\nnew two")
    end
  end
end
