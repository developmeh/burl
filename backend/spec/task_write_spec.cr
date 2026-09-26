require "./spec_helper"

# `Burl::TaskWrite` (#442, #495): one todo.txt line rewritten through an
# address a view read, with the line's own text as the guard. Every
# example here plants a note, reads an address off `Burl::Tasks`, and
# asserts what the *body* says afterwards -- byte for byte, because a
# write that lands on the wrong line looks identical to one that worked
# from every other angle.
#
# The body has a blank line in it and a trailing newline, the shape
# `tasks_spec.cr` uses for the same reason: a naive index into
# `Todotxt.parse`'s array is off by one here and correct on a body with
# no blanks, so a fixture without one cannot fail the test that matters.
private WRITE_BODY = <<-BODY
  (A) Call Mom @phone +family

  Pay rent +family @errands
  x 2026-08-01 Buy milk @errands

  BODY

private def plant(db : Burl::Database, body : String = WRITE_BODY,
                  format : String = "todotxt") : {Burl::Notes, Burl::Note}
  notes = Burl::Notes.new(db.db)
  {notes, notes.create(nil, "Chores", body, format: format)}
end

# A `Notes` that lets one other writer land inside `#merge_body`, after the
# caller has read the rows and before the merge -- the window a second
# process could write in. Used once, then gone.
private class CollidingNotes < Burl::Notes
  property collide : Tuple(String, String)? = nil

  def merge_body(id : Int64, body : String, base : Array(Burl::Blocks::Block)) : Burl::Blocks::BufferMerge
    if pair = @collide
      @collide = nil
      blocks.set_text(pair[0], pair[1])
    end
    super
  end
end

private def address(db : Burl::Database, note_id : Int64, index : Int32) : Burl::LineAddress
  Burl::LineAddress.of(Burl::Tasks.new(db.db).of(note_id)[index])
end

describe Burl::TaskWrite do
  describe "LineAddress.of" do
    it "carries the line's own bytes, which is what the guard compares" do
      tasks = Burl::Tasks.of_body(7_i64, "Chores", WRITE_BODY)
      lines = Burl::Blocks.split(WRITE_BODY)
      tasks.each do |task|
        a = Burl::LineAddress.of(task)
        a.note_id.should eq(7_i64)
        a.line.should eq(task.line)
        a.text.should eq(lines[task.line])
      end
    end
  end

  describe "#complete" do
    it "ticks the addressed line and leaves every other byte alone" do
      with_test_db do |db|
        notes, note = plant(db)
        a = address(db, note.id, 1) # `Pay rent`, on line 2 of the body
        a.line.should eq(2)

        result = Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10")

        result.status.should eq(Burl::TaskWrite::Status::Written)
        result.line.should eq(2)
        result.before.should eq("Pay rent +family @errands")
        after = result.after.not_nil!
        after.should start_with("x 2026-09-10 ")
        after.should end_with(" Pay rent +family @errands")
        # The merge ran against the version the write read, and nothing
        # collided, because nothing else wrote in between.
        merge = result.merge.not_nil!
        merge.diverged.should be_false
        merge.conflicts.should eq(0)

        lines = Burl::Blocks.split(notes.find(note.id).not_nil!.body)
        lines[2].should eq(after)
        # Position, not just outcome: the blank line, the trailing
        # newline and both other tasks are where they were.
        (lines - [after]).should eq(Burl::Blocks.split(WRITE_BODY) - ["Pay rent +family @errands"])
      end
    end

    it "stamps the creation date off the block's own id (ADR-0031 rule 3)" do
      with_test_db do |db|
        notes, note = plant(db)
        block = notes.blocks.of(note.id)[2]
        minted = Burl::TaskDates.minted_on?(block.stable_id).not_nil!

        result = Burl::TaskWrite.new(notes).complete(address(db, note.id, 1), true, "2026-09-10")

        todo = Todotxt.parse_line(result.after.not_nil!)
        todo.done.should be_true
        todo.completion_date.should eq("2026-09-10")
        todo.creation_date.should eq(minted)
      end
    end

    it "stamps today instead of the id when told not to infer" do
      # `App::TODAY_OVERRIDE`'s case: the block was minted seconds ago, so
      # the inferred date is the real clock and the caller has a reason
      # to want the pinned one instead. Asserted against the id's own
      # answer, so the example fails if inference silently ran.
      with_test_db do |db|
        notes, note = plant(db)
        minted = Burl::TaskDates.minted_on?(notes.blocks.of(note.id)[2].stable_id).not_nil!
        minted.should_not eq("2020-01-01")

        result = Burl::TaskWrite.new(notes).complete(address(db, note.id, 1), true, "2020-01-01",
          infer_creation: false)

        todo = Todotxt.parse_line(result.after.not_nil!)
        todo.completion_date.should eq("2020-01-01")
        todo.creation_date.should eq("2020-01-01")
      end
    end

    it "reopens without inventing a date, and is a no-op in the current state" do
      with_test_db do |db|
        notes, note = plant(db)
        writer = Burl::TaskWrite.new(notes)
        done = address(db, note.id, 2) # `x 2026-08-01 Buy milk`

        writer.complete(done, true, "2026-09-10").status
          .should eq(Burl::TaskWrite::Status::Unchanged)

        result = writer.complete(done, false, "2026-09-10")
        result.status.should eq(Burl::TaskWrite::Status::Written)
        result.after.should eq("Buy milk @errands")
        Burl::Blocks.split(notes.find(note.id).not_nil!.body)[3].should eq("Buy milk @errands")
      end
    end
  end

  describe "#assign" do
    it "moves the line into a quadrant, out again, and refuses to rewrite an identical line" do
      with_test_db do |db|
        notes, note = plant(db)
        writer = Burl::TaskWrite.new(notes)
        a = address(db, note.id, 0)

        moved = writer.assign(a, Burl::Ike::DO)
        moved.status.should eq(Burl::TaskWrite::Status::Written)
        moved.after.should eq("(A) Call Mom @phone +family ike:do")
        Burl::Ike.of(Burl::Blocks.split(notes.find(note.id).not_nil!.body)[0]).should eq("do")

        # The address the view holds is now stale by its own text --
        # the line grew a pair -- so a second drag has to read again.
        writer.assign(a, Burl::Ike::DROP).status.should eq(Burl::TaskWrite::Status::Stale)

        fresh = address(db, note.id, 0)
        writer.assign(fresh, Burl::Ike::DO).status.should eq(Burl::TaskWrite::Status::Unchanged)
        writer.assign(fresh, nil).after.should eq("(A) Call Mom @phone +family")
      end
    end
  end

  describe "staleness" do
    # The guard has to be shown *firing*, not merely present: a check
    # that never trips is indistinguishable from one that always passes.
    # Each example makes the address stale in a different way and asserts
    # both what happened and where.

    it "follows a line that moved when its text is still unique" do
      with_test_db do |db|
        notes, note = plant(db)
        a = address(db, note.id, 1) # `Pay rent`, line 2
        # Somebody inserts a task at the top while the view is open.
        notes.set_body(note.id, "New task at the top\n" + WRITE_BODY)
        Burl::Tasks.new(db.db).of(note.id).size.should eq(4)

        result = Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10")

        result.status.should eq(Burl::TaskWrite::Status::Written)
        result.line.should eq(3)
        lines = Burl::Blocks.split(notes.find(note.id).not_nil!.body)
        lines[3].should end_with(" Pay rent +family @errands")
        # And line 2 -- the address's own line, now the blank -- is
        # untouched, which is the corruption a blind write would have
        # produced.
        lines[2].should eq("")
        lines[0].should eq("New task at the top")
      end
    end

    it "refuses when the address's line changed and the text is not unique" do
      with_test_db do |db|
        notes, note = plant(db)
        a = address(db, note.id, 1)
        body = "Pay rent +family @errands\n" + WRITE_BODY
        notes.set_body(note.id, body)

        result = Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10")

        result.status.should eq(Burl::TaskWrite::Status::Stale)
        result.line.should be_nil
        result.merge.should be_nil
        notes.find(note.id).not_nil!.body.should eq(body)
      end
    end

    it "refuses when the line at the address was edited" do
      with_test_db do |db|
        notes, note = plant(db)
        a = address(db, note.id, 1)
        body = WRITE_BODY.sub("Pay rent", "Pay the rent")
        notes.set_body(note.id, body)

        result = Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10")

        result.status.should eq(Burl::TaskWrite::Status::Stale)
        notes.find(note.id).not_nil!.body.should eq(body)
      end
    end

    it "refuses when the task was deleted" do
      with_test_db do |db|
        notes, note = plant(db)
        a = address(db, note.id, 1)
        body = WRITE_BODY.sub("Pay rent +family @errands\n", "")
        notes.set_body(note.id, body)

        Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10").status
          .should eq(Burl::TaskWrite::Status::Stale)
        notes.find(note.id).not_nil!.body.should eq(body)
      end
    end
  end

  describe "missing" do
    it "answers Missing for a note that is not there" do
      with_test_db do |db|
        notes, _ = plant(db)
        a = Burl::LineAddress.new(999_i64, 0, "Call Mom")
        Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10").status
          .should eq(Burl::TaskWrite::Status::Missing)
      end
    end

    it "answers Missing for a markdown note, whose lines are not todo.txt" do
      with_test_db do |db|
        notes, note = plant(db, "- [ ] Call Mom\n", "markdown")
        task = Burl::Tasks.new(db.db).of(note.id).first
        a = Burl::LineAddress.of(task)
        Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10").status
          .should eq(Burl::TaskWrite::Status::Missing)
        notes.find(note.id).not_nil!.body.should eq("- [ ] Call Mom\n")
      end
    end
  end

  # The tick through an embed (plan note 188; Paul, 2026-09-26: "Tick
  # through the embed"). Addressed by the line's id, guarded by the text
  # the card drew. The property every example below leans on is the one
  # the feature cannot survive without: **the ticked line keeps its id**,
  # so the embed that was clicked still names it afterwards.
  describe "#complete_line" do
    embed_body = "Notes for the week\n\n- [ ] write the ADR\n- [x] read the ticket\n"

    it "ticks a markdown task by its line id, and the line keeps that id" do
      with_test_db do |db|
        notes, note = plant(db, embed_body, "markdown")
        ids = notes.blocks.of(note.id).map(&.stable_id)
        id = ids[2]

        result = Burl::TaskWrite.new(notes).complete_line(id, "- [ ] write the ADR", "2026-09-10",
          infer_creation: false)

        result.status.should eq(Burl::TaskWrite::Status::Written)
        result.line.should eq(2)
        # `App#toggle_markdown_task!`'s bytes: adopted on the click, with
        # the creation date and the completion date, and the box ticked.
        result.after.should eq("- [x] x 2026-09-10 2026-09-10 write the ADR")
        notes.blocks.find(id).not_nil!.text.should eq(result.after)
        notes.blocks.of(note.id).map(&.stable_id).should eq(ids)
        Burl::Blocks.split(notes.find(note.id).not_nil!.body).should eq(
          ["Notes for the week", "", "- [x] x 2026-09-10 2026-09-10 write the ADR", "- [x] read the ticket", ""])
      end
    end

    it "ticks a todo.txt task by its line id, and the line keeps that id" do
      with_test_db do |db|
        notes, note = plant(db)
        ids = notes.blocks.of(note.id).map(&.stable_id)

        result = Burl::TaskWrite.new(notes).complete_line(ids[2], "Pay rent +family @errands", "2026-09-10",
          infer_creation: false)

        result.status.should eq(Burl::TaskWrite::Status::Written)
        result.after.should eq("x 2026-09-10 2026-09-10 Pay rent +family @errands")
        notes.blocks.find(ids[2]).not_nil!.text.should eq(result.after)
        notes.blocks.of(note.id).map(&.stable_id).should eq(ids)
      end
    end

    it "finds the line by its id after a line was inserted above it" do
      with_test_db do |db|
        notes, note = plant(db, embed_body, "markdown")
        id = notes.blocks.of(note.id)[2].stable_id
        rows = notes.blocks.of(note.id)
        notes.blocks.insert(note.id, "A line somebody added", after: rows[1].ordinal, before: rows[2].ordinal)
        notes.blocks.of(note.id).index { |b| b.stable_id == id }.should eq(3)

        result = Burl::TaskWrite.new(notes).complete_line(id, "- [ ] write the ADR", "2026-09-10",
          infer_creation: false)

        result.status.should eq(Burl::TaskWrite::Status::Written)
        result.line.should eq(3)
        notes.blocks.find(id).not_nil!.text.should start_with("- [x] ")
      end
    end

    it "is Stale, and writes nothing, when the line no longer reads what the card drew" do
      with_test_db do |db|
        notes, note = plant(db, embed_body, "markdown")
        id = notes.blocks.of(note.id)[2].stable_id
        notes.blocks.set_text(id, "- [ ] write the ADR, and the plan")
        body = notes.find(note.id).not_nil!.body

        result = Burl::TaskWrite.new(notes).complete_line(id, "- [ ] write the ADR", "2026-09-10")

        result.status.should eq(Burl::TaskWrite::Status::Stale)
        notes.find(note.id).not_nil!.body.should eq(body)
      end
    end

    it "is Missing, and writes nothing, for a line id that names no line" do
      with_test_db do |db|
        notes, note = plant(db, embed_body, "markdown")
        body = notes.find(note.id).not_nil!.body

        result = Burl::TaskWrite.new(notes).complete_line("0" * 32, "- [ ] write the ADR", "2026-09-10")

        result.status.should eq(Burl::TaskWrite::Status::Missing)
        notes.find(note.id).not_nil!.body.should eq(body)
      end
    end

    it "is Unchanged for a done task: it completes, it never unticks" do
      with_test_db do |db|
        notes, note = plant(db, embed_body, "markdown")
        id = notes.blocks.of(note.id)[3].stable_id
        body = notes.find(note.id).not_nil!.body

        result = Burl::TaskWrite.new(notes).complete_line(id, "- [x] read the ticket", "2026-09-10")

        result.status.should eq(Burl::TaskWrite::Status::Unchanged)
        notes.find(note.id).not_nil!.body.should eq(body)
      end
    end

    # The coordinator's ruling (c02142): no pending state and no conflict
    # state are drawn, because the write is one call; what is pinned is that
    # a second writer landing INSIDE that call is merged by the write-conflict
    # machinery and not overwritten. `CollidingNotes` is that writer, at the
    # one instant a real one could arrive: after the read, before the merge.
    #
    # Two examples, because the merge is per character and not per line: a
    # second edit elsewhere in the line composes with the tick, and only one
    # that touches the same characters -- here the box itself -- collides.
    it "composes with another writer's edit to a different part of the line, inside the call" do
      with_test_db do |db|
        notes = CollidingNotes.new(db.db)
        note = notes.create(nil, "Chores", embed_body, format: "markdown")
        id = notes.blocks.of(note.id)[2].stable_id
        notes.collide = {id, "- [ ] write the ADR by Friday"}

        result = Burl::TaskWrite.new(notes).complete_line(id, "- [ ] write the ADR", "2026-09-10",
          infer_creation: false)

        result.status.should eq(Burl::TaskWrite::Status::Written)
        merge = result.merge.not_nil!
        merge.diverged.should be_true
        merge.conflicts.should eq(0)
        notes.blocks.find(id).not_nil!.text.should eq("- [x] x 2026-09-10 2026-09-10 write the ADR by Friday")
        Burl::WriteConflicts.pending_for_block(db, id).should be_empty
      end
    end

    it "queues a write conflict, and keeps the line the database holds, when another writer changes the box inside the call" do
      with_test_db do |db|
        notes = CollidingNotes.new(db.db)
        note = notes.create(nil, "Chores", embed_body, format: "markdown")
        id = notes.blocks.of(note.id)[2].stable_id
        notes.collide = {id, "- [-] write the ADR"}

        result = Burl::TaskWrite.new(notes).complete_line(id, "- [ ] write the ADR", "2026-09-10",
          infer_creation: false)

        result.status.should eq(Burl::TaskWrite::Status::Written)
        result.merge.not_nil!.conflicts.should eq(1)
        # The other writer's line keeps the slot and keeps the id -- the
        # card reads it back from there -- and the tick waits as a queued
        # version for the owner to answer.
        notes.blocks.find(id).not_nil!.text.should eq("- [-] write the ADR")
        pending = Burl::WriteConflicts.pending_for_block(db, id)
        pending.size.should eq(1)
        pending[0].theirs_text.should eq("- [x] x 2026-09-10 2026-09-10 write the ADR")
      end
    end

    it "is Missing for a markdown line that is not a task" do
      with_test_db do |db|
        notes, note = plant(db, embed_body, "markdown")
        id = notes.blocks.of(note.id)[0].stable_id

        Burl::TaskWrite.new(notes).complete_line(id, "Notes for the week", "2026-09-10").status
          .should eq(Burl::TaskWrite::Status::Missing)
      end
    end
  end
end
