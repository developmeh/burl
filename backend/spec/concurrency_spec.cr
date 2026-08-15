require "./spec_helper"
require "compress/zip"

# Two writers on one `.burl` (ADR-0015, ticket #29).
#
# ADR-0012 assumed "one `.burl` file open at a time, no multi-client
# story", and `burl-mcp` ends that: an assistant writes to the same file
# its owner has open in burl. SQLite handles the *rows* — that is what WAL
# is for. What it does not handle is ADR-0011's save, which reaches around
# SQLite to truncate the file and staple a ZIP tail onto the end. This
# file is about that seam.
#
# Every spec here uses two independent `Burl::Database` handles on one
# path. That is a genuine test of the cross-process case and not a
# simulation of it: `flock` is held per *open file description*, and the
# WAL is shared through the filesystem, so two handles in one process see
# exactly the same locking and the same shared WAL two processes would.

describe "two writers on one .burl" do
  describe "the pragmas that make it safe" do
    it "leaves automatic checkpointing off" do
      with_test_db do |db|
        # The single most important assertion in this file, and the one
        # most likely to regress silently: with automatic checkpointing
        # on, *any* connection can push pages into the main file at any
        # moment, including between another process's `page_count` read
        # and its truncate — which cuts committed data off the end. On a
        # single writer, turning it back on changes nothing observable,
        # so nothing but this would notice the day it came back.
        db.db.scalar("PRAGMA wal_autocheckpoint").as(Int64).should eq(0)
      end
    end

    it "waits rather than failing when the other writer holds the lock" do
      with_test_db do |db|
        # Zero, SQLite's default, is what this must not be: the first
        # collision between two writers would return SQLITE_BUSY
        # immediately, which is not something either side can retry its
        # way out of.
        db.db.scalar("PRAGMA busy_timeout").as(Int64)
          .should eq(Burl::Database::BUSY_TIMEOUT_MS)
      end
    end
  end

  describe "the save lock" do
    it "makes #save wait for a lock another writer is holding" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")

        saved = false
        failure = nil.as(Exception?)

        File.open(db.path, "r+") do |holder|
          # Stand in for the other process mid-save. `flock` is held per
          # open file description, so this excludes `#save`'s own handle
          # exactly as a second process would.
          holder.flock_exclusive

          spawn do
            begin
              db.save
              saved = true
            rescue e
              failure = e
            end
          end

          # Crystal's blocking `flock` retries around a fiber-yielding
          # `sleep`, so the saving fiber really does get scheduled here —
          # it just never gets past the lock. Without that, this spec
          # would deadlock rather than fail, which is worth knowing
          # before changing it.
          5.times { sleep 40.milliseconds }
          saved.should be_false
          failure.should be_nil

          holder.flock_unlock
        end

        20.times { break if saved || failure; sleep 40.milliseconds }
        raise failure.not_nil! if failure
        saved.should be_true
      end
    end

    it "serialises #compact! against the same lock" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")

        compacted = false
        File.open(db.path, "r+") do |holder|
          holder.flock_exclusive
          spawn { db.compact!; compacted = true }
          3.times { sleep 40.milliseconds }
          # `VACUUM` rewrites the whole database file, so a compaction
          # that took the lock only for its trailing save would leave the
          # dangerous half unprotected — the same corruption
          # `wal_autocheckpoint=0` prevents, arriving by another road.
          # The lock has to cover the vacuum too, and this is what says
          # it does.
          compacted.should be_false
          holder.flock_unlock
        end

        20.times { break if compacted; sleep 40.milliseconds }
        compacted.should be_true
      end
    end
  end

  describe "interleaved work from both handles" do
    it "keeps the database sound and the tail readable" do
      with_test_db do |first|
        second = Burl::Database.open(first.path)
        begin
          one = Burl::Notes.new(first.db)
          two = Burl::Notes.new(second.db)

          # Alternating writers, each saving on top of the other's work —
          # the shape of an assistant and a person editing at once.
          root = one.create(nil, "Root", body: "from the app")
          first.save
          child = two.create(root.id, "Child", body: "from the assistant")
          second.save
          one.set_body(root.id, "from the app, revised")
          first.save
          two.rename(child.id, "Renamed by the assistant")
          second.save

          first.db.scalar("PRAGMA integrity_check").should eq("ok")

          # Both handles agree, which is really a statement about the
          # shared WAL: neither is reading a private snapshot.
          one.all.map(&.title).sort.should eq(["Renamed by the assistant", "Root"])
          two.find(root.id).not_nil!.body.should eq("from the app, revised")
        ensure
          second.close
        end
      end
    end

    it "leaves a polyglot a real ZIP reader can open" do
      with_test_db do |first|
        second = Burl::Database.open(first.path)
        begin
          Burl::Notes.new(first.db).create(nil, "Written by the app")
          first.save
          Burl::Notes.new(second.db).create(nil, "Written by the assistant")
          second.save

          # Not the EOCD-signature spot check the other specs use: after
          # two writers have each truncated and re-appended, the question
          # is whether the tail is *coherent*, not whether four bytes are
          # in the right place. A reader that parses the whole central
          # directory answers that.
          #
          # The tail is sliced off first rather than handing the reader
          # the `.burl`. A ZIP's central-directory offsets are relative
          # to the start of the archive, and in a polyglot the archive
          # starts at `page_count * page_size`, not at byte zero — so a
          # reader has to detect the prepended data and rebase. `unzip`
          # does (it says "attempting to process anyway" and carries on,
          # which is how self-extracting archives have always worked);
          # Crystal's `Compress::Zip::File` does not, and seeks straight
          # into the SQLite image. That is a property of the readers, not
          # of the file, and it predates any of this — the slice is what
          # asks the question this spec actually means to ask.
          page_count = first.db.scalar("PRAGMA page_count").as(Int64)
          page_size = first.db.scalar("PRAGMA page_size").as(Int64)
          bytes = File.read(first.path).to_slice
          tail = bytes[(page_count * page_size)..]

          names = [] of String
          Compress::Zip::File.open(IO::Memory.new(tail)) do |zip|
            zip.entries.each { |entry| names << entry.filename }
          end
          names.should contain("README.txt")
          names.should contain("notes/1-Written by the app.md")
          names.should contain("notes/2-Written by the assistant.md")
        ensure
          second.close
        end
      end
    end

    it "survives a compaction while the other handle is open" do
      with_test_db do |first|
        second = Burl::Database.open(first.path)
        begin
          one = Burl::Notes.new(first.db)
          note = one.create(nil, "Root", body: "x" * 2048)
          first.save

          first.compact!

          # `VACUUM` renumbers pages under a connection that had nothing
          # to do with it. SQLite is meant to cope; this says it does,
          # rather than leaving it assumed.
          two = Burl::Notes.new(second.db)
          two.find(note.id).not_nil!.body.size.should eq(2048)
          two.create(nil, "After the vacuum").id.should be > 0
          second.db.scalar("PRAGMA integrity_check").should eq("ok")
        ensure
          second.close
        end
      end
    end
  end

  describe "seeing the other writer's work" do
    it "moves data_version when the other handle commits, and not for itself" do
      with_test_db do |first|
        second = Burl::Database.open(first.path)
        begin
          # This is the signal the running UI refreshes on (ticket #30),
          # and its exact semantics are what make that possible: SQLite
          # bumps `data_version` for commits made on *other* connections
          # and leaves it alone for the connection's own. So the app can
          # tell "somebody else wrote" from "I wrote" without tracking
          # its own writes at all.
          before = first.db.scalar("PRAGMA data_version").as(Int64)

          Burl::Notes.new(first.db).create(nil, "Mine")
          first.db.scalar("PRAGMA data_version").as(Int64).should eq(before)

          Burl::Notes.new(second.db).create(nil, "Theirs")
          first.db.scalar("PRAGMA data_version").as(Int64).should_not eq(before)
        ensure
          second.close
        end
      end
    end
  end
end
