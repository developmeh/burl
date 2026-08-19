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
# Most specs here use two independent `Burl::Database` handles on one
# path. That is a genuine test of the cross-process case and not a
# simulation of it: `flock` is held per *open file description*, and the
# WAL is shared through the filesystem, so two handles in one process see
# exactly the same locking and the same shared WAL two processes would.
#
# The one place that stops being true is the last group in this file, the
# race that *becomes* WAL — see its own header for why that one has to
# fork.

# Puts an existing `.burl` back into SQLite's default rollback-journal
# mode, which is the state ticket #54 is about and which nothing in burl
# produces on purpose any more.
#
# A raw handle rather than `Burl::Database`, for the obvious reason: the
# whole job of `Database.connect` is to make this state not happen, so it
# is no use for arranging it.
def force_rollback_journal(path : String) : Nil
  handle = uninitialized LibSQLite3::SQLite3
  code = LibSQLite3.open_v2(path, pointerof(handle),
    SQLite3::Flag::READWRITE, nil)
  raise SQLite3::Exception.new(handle) unless code.zero?
  begin
    code = LibSQLite3.exec(handle, "PRAGMA journal_mode=DELETE;",
      nil, nil, nil)
    raise SQLite3::Exception.new(handle) unless code.zero?
  ensure
    LibSQLite3.close(handle)
  end
end

# What journal mode a file is *in*, asked by a connection that sets no
# pragmas at all.
#
# Deliberately not `Burl::Database.open`: that now puts the file into WAL
# on the way in, so asking it would only ever confirm that it had just
# done so. This has to be the question a fresh, uninvolved reader asks —
# which is also exactly what the second process in the race is.
def journal_mode_of(path : String) : String
  mode = ""
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
    mode = db.scalar("PRAGMA journal_mode").as(String)
  end
  mode
end

# A throwaway `.burl` that is *not* in WAL mode, and its sidecars cleaned
# up afterwards — a failed race leaves a `-wal`/`-shm` pair behind that
# the next iteration must not inherit.
def with_rollback_journal_db(&)
  path = File.tempname("burl-spec-nonwal", ".burl")
  Burl::Database.create(path).close
  force_rollback_journal(path)
  begin
    yield path
  ensure
    [path, "#{path}-wal", "#{path}-shm"].each do |p|
      File.delete(p) if File.exists?(p)
    end
  end
end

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

        File.open(Burl::Database.lock_path_for(db.path), "a") do |holder|
          # Stand in for the other process mid-save, on the lock the
          # other process would actually take (ticket #110 moved it off
          # the `.burl` itself). `flock` is held per open file
          # description, so this excludes `#save`'s own handle exactly as
          # a second process would.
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
        File.open(Burl::Database.lock_path_for(db.path), "a") do |holder|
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

    # The macOS deadlock, as a spec that fails on Linux (ticket #110).
    #
    # An `flock` on the `.burl` itself must not block a save, because
    # burl's own SQLite connection holds a POSIX read lock on that file
    # for as long as it is open (WAL's SHARED region) — and on BSD
    # kernels, macOS among them, `flock` and `fcntl` locks share one
    # namespace. An exclusive `flock` on `@path` therefore waited on a
    # lock the saving process itself held and never released: every save
    # on a Mac hung forever, with Linux unaffected because it keeps the
    # two namespaces separate.
    #
    # So this cannot be tested by *observing* the deadlock here — Linux
    # will not produce it. What it pins instead is the property that
    # makes the deadlock impossible: nothing burl locks is on the `.burl`
    # itself. Move the mutex back and this fails on Linux, immediately,
    # rather than on somebody's Mac after a release.
    it "does not take its lock on the .burl itself (#110)" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")

        saved = false
        failure = nil.as(Exception?)

        File.open(db.path, "r+") do |holder|
          holder.flock_exclusive
          spawn do
            begin
              db.save
              saved = true
            rescue e
              failure = e
            end
          end

          20.times { break if saved || failure; sleep 40.milliseconds }
          raise failure.not_nil! if failure
          saved.should be_true
          holder.flock_unlock
        end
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

# Getting *into* WAL, which everything above takes for granted (ticket
# #54).
#
# `PRAGMA journal_mode = WAL` needs exclusive access for an instant, and
# `busy_timeout` does not cover the lock it fails on. Two processes
# opening the same `.burl` while it is not already in WAL therefore raced
# for that instant, and the loser died with `DB::ConnectionRefused` — the
# burl + `burl-mcp` pair of ADR-0015, killed by the pragma that exists to
# make that pair safe.
#
# Nothing above could have caught it, because every file those specs
# touch comes from `Burl::Database.create` and is in WAL before the first
# assertion runs. The two ways a non-WAL `.burl` reaches a person are a
# file from before any of this (0.x, or anything a `sqlite3` shell has
# been pointed at) and — the one burl was manufacturing itself —
# `VACUUM INTO` output, which is where `#save_copy_to` and
# `#publish_copy_to` get their bytes.
describe "a .burl that is not already in WAL" do
  # Two `Burl::Database` handles, opened back to back. This is *not* the
  # race — the first handle converts the file, so the second finds WAL
  # already there and never needs the lock — and it is here for what it
  # does prove: that the file ends up in WAL, that both handles work, and
  # that moving `journal_mode` out of the connection URI left the two
  # pragmas that genuinely are per-connection where they were.
  #
  # Looped, because the failure it is standing in for is probabilistic and
  # a single pass proves nothing about a flaky one.
  it "ends up in WAL for every handle that opens it" do
    25.times do
      with_rollback_journal_db do |path|
        journal_mode_of(path).should eq("delete")

        first = Burl::Database.open(path)
        second = Burl::Database.open(path)
        begin
          [first, second].each do |db|
            db.db.scalar("PRAGMA journal_mode").should eq("wal")
            # ADR-0015's rule is "every opener sets these", and these two
            # are per-*connection* — unlike the journal mode, which is a
            # property of the file. Taking one pragma out of the URI must
            # not have taken the others with it.
            db.db.scalar("PRAGMA wal_autocheckpoint").as(Int64).should eq(0)
            db.db.scalar("PRAGMA foreign_keys").as(Int64).should eq(1)
          end

          note = Burl::Notes.new(first.db).create(nil, "After the switch")
          second.db.scalar("PRAGMA data_version") # both handles still live
          Burl::Notes.new(second.db).find(note.id).not_nil!
            .title.should eq("After the switch")
        ensure
          first.close
          second.close
        end
      end
    end
  end

  # The real thing, and the only spec in this file that needs a second
  # *process*.
  #
  # Two handles in one process cannot produce this race at all, for a
  # reason worth writing down rather than rediscovering: Crystal's fibers
  # are cooperative, `PRAGMA journal_mode = WAL` is one blocking C call,
  # and so the second handle can only ever start after the first has
  # finished converting the file. The overlap is the whole bug. Holding a
  # lock from a second connection does not substitute either — that route
  # blocks in SQLite's busy handler and waits the full `busy_timeout`,
  # which is a different failure from the one reported here, and one both
  # the old code and the new survive identically.
  #
  # So: `LibC.fork`, and a child that makes only C calls before
  # `LibC._exit` — no allocation, no fibers, no `at_exit` (which in a
  # spec binary would print a second set of results). What it runs is
  # exactly crystal-sqlite3's connection handshake, in the driver's own
  # order, because standing in for the other burl process means doing
  # what the other burl process does.
  #
  # Probabilistic, and honestly so. Measured against the code before the
  # fix: 23 failures in 200 iterations. Forty iterations therefore catch
  # a regression better than 99 times in 100, and the fixed code came
  # through 400 consecutive iterations without one.
  it "does not lose the race when a second process opens it at the same instant" do
    child_handshake = "PRAGMA busy_timeout=#{Burl::Database::BUSY_TIMEOUT_MS};" \
                      "PRAGMA foreign_keys=1;PRAGMA journal_mode=WAL;" \
                      "PRAGMA wal_autocheckpoint=0;"

    40.times do
      with_rollback_journal_db do |path|
        pid = LibC.fork
        if pid == 0
          handle = uninitialized LibSQLite3::SQLite3
          if LibSQLite3.open_v2(path, pointerof(handle),
               SQLite3::Flag::READWRITE, nil).zero?
            LibSQLite3.exec(handle, child_handshake, nil, nil, nil)
            LibSQLite3.close(handle)
          end
          LibC._exit(0)
        end
        raise "fork failed" if pid < 0

        begin
          db = Burl::Database.open(path)
          begin
            db.db.scalar("PRAGMA journal_mode").should eq("wal")
          ensure
            db.close
          end
        ensure
          status = 0
          LibC.waitpid(pid, pointerof(status), 0)
        end
      end
    end
  end

  # The end ticket #54 called "the practical way to reach it": every
  # `.burl` burl handed out as a copy was in rollback-journal mode,
  # because that is what `VACUUM INTO` writes and nothing said otherwise.
  # Opening one of those with two processes is the race above, shipped to
  # somebody else's machine.
  describe "the copies burl writes" do
    it "gives #save_copy_to's output the same WAL mode as the original" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note", body: "kept")
        db.save

        with_scratch_path do |copy|
          db.save_copy_to(copy)
          journal_mode_of(copy).should eq("wal")

          # Still a working `.burl` and still a polyglot: the switch is a
          # write, and a write is exactly what invalidates a lean tail, so
          # the ordering inside `#write_polyglot_copy` is load-bearing
          # rather than cosmetic.
          reopened = Burl::Database.open(copy)
          begin
            Burl::Notes.new(reopened.db).all.map(&.title).should eq(["Note"])
            reopened.db.scalar("PRAGMA integrity_check").should eq("ok")
          ensure
            reopened.close
          end
          bytes = File.read(copy).to_slice
          bytes[-22, 4].should eq("PK\x05\x06".to_slice)
        end
      end
    end

    it "gives #publish_copy_to's output WAL mode and leaves no sidecars behind" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Note")
        db.save

        with_scratch_path do |published|
          # Twice: publishing over an existing file is the case this
          # method exists for, and a stranded `-wal` from the first round
          # would be a second file in a directory something is watching.
          db.publish_copy_to(published)
          db.publish_copy_to(published)

          journal_mode_of(published).should eq("wal")

          # The temporary is `.<name>.publish-<pid>-<hex>`, so SQLite
          # would name its sidecars from that and `File.rename` would
          # leave them behind under a name whose database no longer
          # exists. This is the assertion that says the handle really was
          # closed before the rename.
          directory = File.dirname(published)
          leftovers = Dir.glob(
            File.join(directory, ".#{File.basename(published)}.publish-*"))
          leftovers += ["#{published}-wal", "#{published}-shm"]
            .select { |p| File.exists?(p) }
          leftovers.should be_empty
        end
      end
    end
  end
end
