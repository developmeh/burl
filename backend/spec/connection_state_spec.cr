require "./spec_helper"

# #563: what one open handle looks like, and whether a report built from
# it could name the crash that has survived thirteen reproduction arms.
#
# **Every example here is written against one rule, and it is the rule
# the ticket makes necessary.** Most of what this reader says is
# "everything normal" -- and "everything normal" is also what a broken
# reader says. So a field is only asserted here beside a case where it
# says something *else*: the inode comparison is checked against a file
# that really was replaced, the sidecar rows against a `-wal` that really
# was unlinked, the counters against a handle that really did save, and
# the totality against a connection that really has stopped answering.
# An example that only ever sees the boring answer cannot tell a working
# field from a field that is stuck.
describe Burl::ConnectionState do
  describe ".of" do
    it "reports the file's own pragmas" do
      with_test_db do |db|
        state = Burl::ConnectionState.of(db)

        state.path.should eq(db.path)
        state.in_memory.should be_false
        # Read off the file rather than compared against
        # `CURRENT_VERSION` as a constant: the value of having it in a
        # report is the occurrence where the two disagree.
        state.user_version.should eq(Burl::Migrate::CURRENT_VERSION.to_i64)
        state.page_size.not_nil!.should be > 0
        state.page_count.not_nil!.should be > 0
        state.freelist_count.should_not be_nil
        state.schema_cookie.not_nil!.should be > 0
        state.data_version.should_not be_nil
        state.file_bytes.not_nil!.should be > 0
        state.unreadable.should be_empty
      end
    end

    # Plan 281, OPENFAST (ADR-0044 §2, amended): a cold handle's garbage
    # figure is a full walk of the object store, 11.27 s on a copy of
    # burl.burl, and the open span asking for it held burl-mcp past its
    # client's connect budget. The state reports what the session knows.
    it "walks nothing for the garbage figure on a handle nothing has walked" do
      with_scratch_path do |path|
        Burl::Database.create(path).close
        db = Burl::Database.open(path)
        begin
          state = Burl::ConnectionState.of(db)
          state.garbage_bytes.should be_nil
          state.reclaimable_bytes.should be_nil
          # Not known is not unreadable: nothing raised.
          state.unreadable.should be_empty
          # And the walk did not happen: a walk leaves its memo behind.
          db.merkle.known_garbage_bytes.should be_nil
        ensure
          db.close
        end
      end
    end

    it "reports the garbage figure once the session has walked for it" do
      with_scratch_path do |path|
        Burl::Database.create(path).close
        db = Burl::Database.open(path)
        begin
          walked = db.garbage_bytes
          state = Burl::ConnectionState.of(db)
          state.garbage_bytes.should eq(walked)
          state.reclaimable_bytes.should eq(state.freelist_bytes.not_nil! + walked)
        ensure
          db.close
        end
      end
    end

    it "distinguishes the schema cookie from the user version" do
      # Not a tautology about two numbers: `Burl::Stats` calls
      # `user_version` its `schema_version`, so the one mistake a reader
      # of both reports can make is assuming these are the same field.
      # `PRAGMA schema_version` counts DDL statements and a fresh
      # `.burl` has run dozens; `user_version` is the integer
      # `Burl::Migrate` stamps.
      with_test_db do |db|
        state = Burl::ConnectionState.of(db)
        state.schema_cookie.should_not eq(state.user_version)
      end
    end

    it "has no path inode for an in-memory session even when a file sits at the path" do
      # `.in_memory`'s path names where the database *would* go, and
      # `Database#in_memory?` warns that a file can already be there.
      # This plants exactly that file, so the example fails if the
      # in-memory case ever starts reading it -- which would be reporting
      # a stranger's inode as this handle's.
      with_scratch_path do |path|
        planted = Burl::Database.create(path)
        planted.close
        File.exists?(path).should be_true

        db = Burl::Database.in_memory(path)
        begin
          state = Burl::ConnectionState.of(db)
          state.in_memory.should be_true
          state.opened_inode.should be_nil
          state.current_inode.should be_nil
          state.inode_replaced?.should be_nil
        ensure
          db.close
        end
      end
    end
  end

  describe "the handle's own counters" do
    it "counts a save that was issued" do
      with_test_db do |db|
        # `.create` saves once on the way out, so the baseline is taken
        # rather than assumed to be zero.
        before = db.saves_issued
        Burl::Notes.new(db.db).create(title: "counted", parent_id: nil)
        db.save

        db.saves_issued.should eq(before + 1)
        Burl::ConnectionState.of(db).saves_issued.should eq(before + 1)
      end
    end

    it "counts a save that did no file work" do
      # The "issued, not completed" reading, and the example that pins
      # it: the second save finds the lean tail already current and
      # returns without truncating or appending anything. It is still a
      # save this handle issued.
      with_test_db do |db|
        Burl::Notes.new(db.db).create(title: "counted", parent_id: nil)
        db.save
        bytes = File.size(db.path)
        before = db.saves_issued

        db.save

        File.size(db.path).should eq(bytes)
        db.saves_issued.should eq(before + 1)
      end
    end

    it "counts a compaction that was issued" do
      with_test_db do |db|
        before = db.compactions_issued
        db.compact!

        db.compactions_issued.should eq(before + 1)
        Burl::ConnectionState.of(db).compactions_issued.should eq(before + 1)
      end
    end

    it "counts an external change only when something records one" do
      with_test_db do |db|
        db.external_changes_seen.should eq(0)
        db.note_external_change!
        db.note_external_change!
        db.external_changes_seen.should eq(2)
        Burl::ConnectionState.of(db).external_changes_seen.should eq(2)
      end
    end

    it "reads the compaction gate's last answer back without asking again" do
      with_test_db do |db|
        # Three states, not two, and the first is what makes the field
        # worth having: a session that never reached an autosave tick
        # has not asked, which is not the same answer as "no".
        Burl::ConnectionState.of(db).needs_compaction.should be_nil

        db.needs_compaction?.should be_false
        Burl::ConnectionState.of(db).needs_compaction.should be_false

        # Forced to the other answer by moving the thresholds rather than
        # by building a megabyte of garbage: what is under test is that
        # the answer is *carried*, and a field that only ever reports
        # false is a field that cannot be shown to carry anything.
        db.needs_compaction?(min_bytes: 0_i64, min_ratio: 0.0).should be_true
        Burl::ConnectionState.of(db).needs_compaction.should be_true
      end
    end

    it "records whether the migration ladder wrote on the way in" do
      with_test_db do |db|
        # `.create` applies schema.sql at `CURRENT_VERSION`, so nothing
        # migrates. The positive control is the reopen below, driven
        # through a file stamped backwards.
        db.migrated_at_open?.should be_false
      end
    end

    it "records a migration that did run" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        # Forced rather than waited for: the ladder is probe-driven
        # (ADR-0025), so dropping a table it builds is what makes a step
        # find its own work missing and do it again.
        db.db.exec "DROP TABLE guidance_stops"
        db.close

        reopened = Burl::Database.open(path)
        begin
          reopened.migrated_at_open?.should be_true
          Burl::ConnectionState.of(reopened).migrated_at_open.should be_true
        ensure
          reopened.close
        end
      end
    end
  end

  describe "the file under the handle" do
    it "reports the same inode twice for a file nobody touched" do
      with_test_db do |db|
        state = Burl::ConnectionState.of(db)
        state.opened_inode.should_not be_nil
        state.current_inode.should eq(state.opened_inode)
        state.inode_replaced?.should be_false
      end
    end

    it "reports a different inode when the file at the path was replaced" do
      # **The positive control for the example above.** "The inodes
      # match" is worthless on its own: a reader that returned one
      # constant, or read the same path twice by accident, would satisfy
      # it forever. This produces the case the #563 specimen is a
      # variant of -- a handle still writing to an inode that is no
      # longer what the path names.
      with_test_db do |db|
        opened = Burl::ConnectionState.of(db).opened_inode.not_nil!

        replacement = "#{db.path}.replacement"
        File.write(replacement, "not a burl at all")
        File.rename(replacement, db.path)

        state = Burl::ConnectionState.of(db)
        state.opened_inode.should eq(opened)
        state.current_inode.should_not be_nil
        state.current_inode.should_not eq(opened)
        state.inode_replaced?.should be_true
      end
    end

    it "reports the -wal and -shm beside the database" do
      with_test_db do |db|
        # A committed write with `wal_autocheckpoint=0` is what puts
        # frames in the WAL and keeps them there, so this is the
        # ordinary mid-session shape rather than a contrived one.
        Burl::Notes.new(db.db).create(title: "in the wal", parent_id: nil)

        state = Burl::ConnectionState.of(db)
        state.wal.present.should be_true
        state.wal.bytes.not_nil!.should be > 0
        state.shm.present.should be_true
      end
    end

    it "reports a -wal that was unlinked from under the open handle" do
      # The #563 specimen's signature: sidecars gone while the main
      # database inode is unchanged. Without this case, `present: true`
      # is the only answer the field has ever been seen to give.
      with_test_db do |db|
        Burl::Notes.new(db.db).create(title: "in the wal", parent_id: nil)
        File.delete("#{db.path}-wal")

        state = Burl::ConnectionState.of(db)
        state.wal.present.should be_false
        state.wal.bytes.should be_nil
        # ...and the main file is untouched, which is the half that makes
        # the pair diagnostic rather than just alarming.
        state.inode_replaced?.should be_false
        state.unreadable.should_not contain("wal")
      end
    end
  end

  describe "a connection that has stopped answering" do
    # **The single most important property in this slice**, and the case
    # it exists for: the connection *is* the thing that broke.
    #
    # The world this builds is the #563 specimen's own -- the file at the
    # path is no longer the database this handle was opened on. Closing
    # the pool is what makes SQLite go back to the path for its next
    # query, and what it finds there is not a database, so every read
    # that needs one raises. `Burl::Database#close` on its own does *not*
    # produce this: crystal-db reconnects on the next checkout, so a
    # closed handle keeps answering (measured -- it returned a page count
    # of 69 after `#close`), which is worth knowing and is not this
    # property's positive control.
    it "still returns a state, with the reads that raised named" do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          opened = db.opened_inode.not_nil!
          # The session walked for its garbage figure while it could, so
          # reporting it means asking the connection to bring that memo up
          # to date -- a read that raises below. A handle that never
          # walked reports nil without asking anything (OPENFAST).
          db.garbage_bytes

          File.write("#{path}.replacement", "not a burl at all")
          File.rename("#{path}.replacement", path)
          db.db.close

          state = Burl::ConnectionState.of(db)

          # The plain fields are ivars and survive.
          state.path.should eq(path)
          state.opened_inode.should eq(opened)
          state.saves_issued.should be > 0

          # The queried ones are nil AND named. Either alone is
          # ambiguous -- a nil could be a database with nothing to report.
          state.data_version.should be_nil
          state.page_count.should be_nil
          state.user_version.should be_nil
          state.schema_cookie.should be_nil
          state.freelist_bytes.should be_nil
          state.garbage_bytes.should be_nil
          state.reclaimable_bytes.should be_nil
          %w[data_version page_count freelist_count schema_cookie
            user_version freelist_bytes garbage_bytes].each do |name|
            state.unreadable.should contain(name)
          end

          # `PRAGMA page_size` used to answer anyway: SQLite hands back the
          # compile-time default without needing the file. It is gone too
          # now, because there is no connection to ask: the pool refuses a
          # new connection on a file other than the one opened (BUG note
          # 666's backlog, `Database#refuse_stranger!`).
          state.page_size.should be_nil
          state.unreadable.should contain("page_size")

          # The filesystem is still readable, so those reads are not in the
          # list -- which is what stops `unreadable` degenerating into
          # "everything, whenever anything fails".
          state.file_bytes.should eq(File.size(path).to_i64)
          state.unreadable.should_not contain("file_bytes")

          # ...and the inode comparison names what happened, which is the
          # whole point of having it beside the failed reads.
          state.inode_replaced?.should be_true
        ensure
          db.close
        end
      end
    end
  end
end
