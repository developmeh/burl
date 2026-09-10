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

private def address(db : Burl::Database, note_id : Int64, index : Int32) : Burl::TaskWrite::Address
  Burl::TaskWrite::Address.of(Burl::Tasks.new(db.db).of(note_id)[index])
end

describe Burl::TaskWrite do
  describe "Address.of" do
    it "carries the line's own bytes, which is what the guard compares" do
      tasks = Burl::Tasks.of_body(7_i64, "Chores", WRITE_BODY)
      lines = Burl::Blocks.split(WRITE_BODY)
      tasks.each do |task|
        a = Burl::TaskWrite::Address.of(task)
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
        a = Burl::TaskWrite::Address.new(999_i64, 0, "Call Mom")
        Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10").status
          .should eq(Burl::TaskWrite::Status::Missing)
      end
    end

    it "answers Missing for a markdown note, whose lines are not todo.txt" do
      with_test_db do |db|
        notes, note = plant(db, "- [ ] Call Mom\n", "markdown")
        task = Burl::Tasks.new(db.db).of(note.id).first
        a = Burl::TaskWrite::Address.of(task)
        Burl::TaskWrite.new(notes).complete(a, true, "2026-09-10").status
          .should eq(Burl::TaskWrite::Status::Missing)
        notes.find(note.id).not_nil!.body.should eq("- [ ] Call Mom\n")
      end
    end
  end
end
