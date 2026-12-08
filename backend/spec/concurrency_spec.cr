require "./spec_helper"
require "compress/zip"

# The other writer, as another process: this spec binary run again with
# `BURL_SPEC_SAVE_THROUGH` set to a name for a `.burl`. It opens that
# name, prints "opened", writes a note and saves, prints "saved", and
# exits before the spec runner starts.
#
# The hard-link examples in "the save lock" need it to be another
# process. The `flock` alone would contend between two handles in one
# process, but the writer the AC is about is burl-mcp or the CLI, and only
# another process has its own SQLite locks and its own way of naming the
# file (`shared_lock_spec.cr` says why a fork will not do).
#
# A method, so its locals stay its own: a top-level local is captured by
# every block below it, the examples' included.
private def save_through(path : String) : NoReturn
  db = Burl::Database.open(path)
  STDOUT.puts "opened"
  STDOUT.flush
  Burl::Notes.new(db.db).create(nil, "From the other process")
  db.save
  db.close
  STDOUT.puts "saved"
  STDOUT.flush
  LibC._exit(0)
end

if through = ENV["BURL_SPEC_SAVE_THROUGH"]?
  save_through(through)
end

# The save lock a burl from v1.65.2 or earlier takes for `path`, named by
# its realpath. Copied rather than asked of `Burl::Database`: this stands
# in for a binary that has already shipped, whose derivation does not
# move when this tree's does.
private def pre_a2_lock_path(path : String) : String
  File.join(Burl::Database.lock_dir, "#{Digest::SHA256.hexdigest(File.realpath(path))[0, 32]}.lock")
end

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
# path. For `Database`'s own `flock` and for the WAL, that is the
# cross-process case and not a simulation of it: `flock` is held per
# *open file description*, so two handles contend as two processes would,
# and the WAL is shared through the filesystem.
#
# It is not the cross-process case for SQLite's own locks. Those are
# POSIX record locks, which belong to the process: two connections in one
# process never contend for them in the kernel, because SQLite arbitrates
# between them in its own memory, and closing any descriptor of the file
# drops every such lock the process holds. So no spec here can show
# whether a connection still holds its SHARED lock, or what a peer does
# when it believes it is the last connection. `shared_lock_spec.cr` asks
# the kernel from a separate process, since `F_GETLK` never reports the
# asker's own locks and a fork inherits SQLite's lock table.
#
# Two of the groups here fork instead of opening a second handle: the
# race that *becomes* WAL at the bottom of the file, and #311's polling
# reader. Each one's own header says why.
#
# Every group above them is about writers. #311 is the reminder that this
# file had no spec about a **reader** at all, and that the hole was not in
# the lock: readers take nothing, correctly, and a torn read is what
# ADR-0011's save leaves for one anyway.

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

    # Plan 285, A2. Two hard links are two names for one inode, so the
    # kernel treats them as one file, and the save has to as well. A
    # window and a burl-mcp or CLI writer that reached the notebook by two
    # such names must still take one lock, or both rewrite the ZIP tail
    # at once.
    describe "through a hard link" do
      it "gives both names one lock" do
        with_test_db do |db|
          link = "#{db.path}.link.burl"
          File.link(db.path, link)
          begin
            Burl::Database.lock_path_for(link).should eq(Burl::Database.lock_path_for(db.path))
          ensure
            File.delete(link)
          end
        end
      end

      # The control for the one above, which one lock for every file
      # would also pass. A copy has the same bytes and another inode, so
      # it is another file with another lock.
      it "gives a copy of the file a lock of its own" do
        with_test_db do |db|
          copy = "#{db.path}.copy.burl"
          File.copy(db.path, copy)
          begin
            Burl::Database.lock_path_for(copy).should_not eq(Burl::Database.lock_path_for(db.path))
          ensure
            File.delete(copy)
          end
        end
      end

      # The first example's shape, with the holder asking by the other
      # name: the lock is held through the link, and the save goes
      # through the name the database was opened by.
      it "makes #save wait for a lock held through the other name" do
        with_test_db do |db|
          Burl::Notes.new(db.db).create(nil, "Note")
          link = "#{db.path}.link.burl"
          File.link(db.path, link)
          begin
            saved = false
            failure = nil.as(Exception?)

            File.open(Burl::Database.lock_path_for(link), "a") do |holder|
              holder.flock_exclusive
              spawn do
                begin
                  db.save
                  saved = true
                rescue e
                  failure = e
                end
              end

              5.times { sleep 40.milliseconds }
              saved.should be_false
              failure.should be_nil

              holder.flock_unlock
            end

            20.times { break if saved || failure; sleep 40.milliseconds }
            raise failure.not_nil! if failure
            saved.should be_true
          ensure
            File.delete(link)
          end
        end
      end

      # Two writers in two processes. The other one opens the notebook
      # through the link and saves with its own lock key, not with this
      # spec's call to `.lock_path_for`. Meanwhile this process holds the
      # lock under the name the database was opened by.
      it "makes another process's save through the link wait for this one's lock" do
        with_test_db do |db|
          link = "#{db.path}.link.burl"
          File.link(db.path, link)
          begin
            File.open(Burl::Database.lock_path_for(db.path), "a") do |holder|
              holder.flock_exclusive
              writer = Process.new(Process.executable_path.not_nil!,
                env: {"BURL_SPEC_SAVE_THROUGH" => link},
                output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
              begin
                # "opened" comes before the save, so the child's start-up
                # does not count toward the wait below. A child that dies
                # before printing it fails here, not as a lock that held.
                writer.output.gets.should eq("opened")

                # A save on a notebook this small takes milliseconds, so a
                # child holding another lock would be gone by now. That
                # assumes a box not so loaded that the child has not yet
                # reached its save: a green run under load shows less, and
                # a red run still means the two did not share the lock.
                10.times { sleep 40.milliseconds }
                writer.terminated?.should be_false

                holder.flock_unlock
                writer.output.gets.should eq("saved")
                writer.wait.success?.should be_true
              ensure
                writer.terminate unless writer.terminated?
              end
            end
          ensure
            File.delete(link)
          end
        end
      end
    end

    # The lock is named by the file this database opened. An `.in_memory`
    # session opened none, and its path only says where it would be
    # saved, so a file sitting at that path is a stranger's. `#save`'s
    # file check passes on it, and the refusal has to come from knowing
    # that this database holds no file.
    it "refuses #save for an in-memory database with a file at its path" do
      stranger = File.tempname("burl-spec-stranger", ".burl")
      File.write(stranger, "not this database\n")
      db = Burl::Database.in_memory(stranger)
      begin
        expect_raises(Burl::NoFileHeldError) { db.save }
        File.read(stranger).should eq("not this database\n")
      ensure
        db.close
        File.delete(stranger)
      end
    end

    # After another file is renamed onto the path and the pool's
    # connection is gone, its next connection would open the replacement
    # (crystal-db opens by path); the "held-key" step refuses it. The save
    # must refuse before its prunes, whose DELETEs would go through that
    # pool. The counter sits just ahead of the prunes, so a save that got
    # as far as them has counted itself. The refusal is plan 285 A1's
    # `ReplacedRefused`, which comes first; `NoFileHeldError` is left to
    # the in-memory case above.
    it "refuses #save after a replace, before it prunes anything" do
      with_test_db do |db|
        replacement = "#{db.path}.replacement.burl"
        Burl::Database.create(replacement).close
        File.rename(replacement, db.path)
        db.db.close
        # The setup, controlled: the reconnect is refused, so this example
        # is about a replaced notebook, not one that still holds its file.
        expect_raises(Burl::ReplacedRefused) { db.db.scalar("SELECT 1") }

        issued = db.saves_issued
        expect_raises(Burl::ReplacedRefused) { db.save }
        db.saves_issued.should eq(issued)
      end
    end

    # A burl from before plan 285's A2 takes only the realpath lock. Until
    # the release that drops it, a burl from after takes that one too, so
    # the two still exclude each other on one file. This stands in for
    # the old writer in this process and runs the new one as another.
    it "makes another process's save wait for a writer holding only the realpath lock" do
      with_test_db do |db|
        File.open(pre_a2_lock_path(db.path), "a") do |holder|
          holder.flock_exclusive
          writer = Process.new(Process.executable_path.not_nil!,
            env: {"BURL_SPEC_SAVE_THROUGH" => db.path},
            output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
          begin
            writer.output.gets.should eq("opened")
            10.times { sleep 40.milliseconds }
            writer.terminated?.should be_false

            holder.flock_unlock
            writer.output.gets.should eq("saved")
            writer.wait.success?.should be_true
          ensure
            writer.terminate unless writer.terminated?
          end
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

# --- ticket #311: the reader on the other side of the save -------------
#
# Everything above this line is about writers, and that was the hole. The
# `flock` and `wal_autocheckpoint=0` serialise two writers around ADR-0011's
# checkpoint-truncate-append, and they do it correctly; a **reader** takes
# neither and needs neither, because WAL hands it a consistent snapshot of
# the rows. What WAL cannot hand it is a consistent view of a file that is
# being truncated and re-appended behind SQLite's back — those are plain
# file operations SQLite never sees, which is why the failure #311 reports
# is `database disk image is malformed` and not `database is locked`.
#
# `#save`'s own comment names the exposed parties and, until #311, named
# `rsync`, a Drive client and `cp` — every one of them a tool somebody else
# ships. The observer this project actually ships is a second burl process,
# and it is the one that got hurt: `App#detect_external_change!` polls
# `PRAGMA data_version` every frame and reads every row on a note switch,
# so it samples that window ~120 times a second. Live, two of seven
# `burl-mcp` saves killed the editor.
#
# So the question these specs ask is not the one the groups above ask.
# It is not "does the lock hold" — the reader never wanted the lock. It is
# **what does a reader that polls straight through a save loop actually
# get**, and there are only three answers worth distinguishing: the right
# rows, an exception, or wrong rows. The first is fine and the second is
# survivable (catch it, consume nothing, look again next frame — which is
# what the app now does). The third would make catch-and-retry a wrong
# answer rather than merely an incomplete one, because nothing downstream
# could tell it had happened.

# The census a polling reader takes, as one row of three integers:
# how many notes it can see, how many distinct bodies they hold, and the
# highest generation marker among them.
#
# One statement, so it is one implicit read transaction and therefore one
# snapshot. Two of the three columns are the coherence test: the writer
# stamps every note's body in a single `UPDATE`, so any snapshot of a
# committed state has exactly `NOTE_COUNT` rows all carrying one body. A
# reader holding half of one generation and half of another — or a short
# table — is a reader that adopted a torn read, and it shows up here as a
# distinct count above one or a row count that is not the expected one.
POLL_CENSUS_SQL = "SELECT count(*), count(DISTINCT body), " \
                  "max(CAST(body AS INTEGER)) FROM notes"

# What the poll costs before it counts as an error: `PRAGMA data_version`
# is the header read `App#detect_external_change!` does every frame, and
# it is asked here for the same reason the app asks it — it is the cheap
# question that precedes the expensive one, and it can raise too.
POLL_VERSION_SQL = "PRAGMA data_version"

# One statement, stepped once, with up to three integer columns copied
# out. Returns false on any SQLite error, which is the whole point of it:
# the child that calls this must never raise, allocate or unwind.
#
# `LibSQLite3` directly rather than `Burl::Database`, for the reason the
# WAL race at the bottom of this file gives at length — this runs in a
# forked child, and a forked child in a Crystal process is only safe while
# it stays inside C calls and exits with `LibC._exit`.
private def poll_step(handle, sql : UInt8*, cols : Int64*) : Bool
  stmt = uninitialized LibSQLite3::Statement
  return false unless LibSQLite3.prepare_v2(handle, sql, -1, pointerof(stmt), nil).zero?
  rc = LibSQLite3.step(stmt)
  if rc == LibSQLite3::Code::ROW.value
    count = LibSQLite3.column_count(stmt)
    count = 3 if count > 3
    i = 0
    while i < count
      cols[i] = LibSQLite3.column_int64(stmt, i)
      i += 1
    end
  end
  LibSQLite3.finalize(stmt)
  rc == LibSQLite3::Code::ROW.value
end

describe "a reader polling while the other writer saves (#311)" do
  # How many notes the reader is counting, how many times the writer
  # restamps every one of them, and the backstop that stops the child if
  # the parent dies before it reaches the last generation.
  #
  # Sixty notes with two-kilobyte bodies rather than a handful, so the
  # census is a read over many pages instead of one: the crash #311
  # reports lands on a note switch, which is the moment
  # `App#reload_from_disk!` reads every row, and a one-page table would
  # be asking a much easier question than the one that broke.
  note_count = 60
  generations = 40
  # **The backstop was firing as a limit, and #313 is what found it.**
  # At 20,000 it ended the child before the writer reached generation 40
  # and the example failed on `highest.should eq(generations)` with 28 --
  # twice, identically, inside `nix flake check`, while passing every time
  # outside it. That is the ratio and not a race: the child polls flat out
  # and the writer's saves are what it is counting, so "polls per save"
  # rises with anything that slows the *writer* down, which a loaded
  # machine and a sandbox both do. This tree runs several
  # `nix flake check`s at once by design, so the busy case is the normal
  # one and 20,000 was a cap sized against the quiet one.
  #
  # Raised rather than removed, because a backstop is still wanted -- a
  # parent that died leaves this child polling forever otherwise -- and
  # 500,000 keeps that job while leaving the ratio room it needs. For
  # scale, the live measurement in this group's comment took 43.9 million
  # polls across 1400 saves, so this is a backstop by three orders of
  # magnitude rather than a budget.
  poll_cap = 500_000

  # This one has to fork, and for a different reason from the WAL race at
  # the bottom of the file.
  #
  # There, two handles in one process cannot overlap because the pragma is
  # one blocking C call. Here it is `#save` that is the blocking call —
  # Crystal's file IO does not yield mid-write, so a reader fiber cannot
  # be scheduled between the truncate and the append no matter how it is
  # written, and an in-process reader would be structurally incapable of
  # landing in the window this spec exists to enter.
  # `backend/spec/atomic_save_spec.cr` makes the same argument and reaches
  # for a `cp` subprocess; the observer here has to be a burl-shaped
  # reader rather than a byte copier, so it is a forked child running
  # crystal-sqlite3's own connection handshake — which is what the other
  # burl process does, in the order it does it.
  it "never adopts a torn read, and survives every one it meets" do
    with_test_db do |writer|
      notes = Burl::Notes.new(writer.db)
      note_count.times { |i| notes.create(nil, "Note #{i}", body: "0 #{"x" * 2000}") }
      writer.save

      # Prepared on this side of the fork, deliberately: the child may not
      # allocate, and a Crystal `String` is already the NUL-terminated
      # `UInt8*` the C API wants.
      path_ptr = writer.path.to_unsafe
      handshake_ptr = ("PRAGMA busy_timeout=#{Burl::Database::BUSY_TIMEOUT_MS};" \
                       "PRAGMA foreign_keys=1;PRAGMA journal_mode=WAL;" \
                       "PRAGMA wal_autocheckpoint=0;").to_unsafe
      version_ptr = POLL_VERSION_SQL.to_unsafe
      census_ptr = POLL_CENSUS_SQL.to_unsafe

      report_path = File.tempname("burl-spec-poll", ".bin")
      report = File.new(report_path, "w")
      begin
        pid = LibC.fork
        if pid == 0
          # polls, errors, incoherent, lowest generation, highest.
          stats = uninitialized StaticArray(Int64, 5)
          i = 0
          while i < 5
            stats[i] = 0_i64
            i += 1
          end
          cols = uninitialized StaticArray(Int64, 3)

          handle = uninitialized LibSQLite3::SQLite3
          if LibSQLite3.open_v2(path_ptr, pointerof(handle),
               SQLite3::Flag::READWRITE, nil).zero?
            LibSQLite3.exec(handle, handshake_ptr, nil, nil, nil)
            while stats[4] < generations && stats[0] + stats[1] < poll_cap
              cols[0] = cols[1] = cols[2] = -1_i64
              if !poll_step(handle, version_ptr, cols.to_unsafe)
                stats[1] += 1
              elsif !poll_step(handle, census_ptr, cols.to_unsafe)
                stats[1] += 1
              else
                stats[0] += 1
                stats[2] += 1 unless cols[0] == note_count && cols[1] == 1
                stats[3] = cols[2] if stats[3] == 0 || cols[2] < stats[3]
                stats[4] = cols[2] if cols[2] > stats[4]
              end
            end
            LibSQLite3.close(handle)
          end
          LibC.write(report.fd, pointerof(stats).as(Void*),
            (5 * sizeof(Int64)).to_u64)
          LibC._exit(0)
        end
        raise "fork failed" if pid < 0

        begin
          # The writer, doing what `burl-mcp` does: commit, then ADR-0011's
          # save. One `UPDATE` for the whole generation, so every state the
          # reader could legitimately see has one body across all rows —
          # anything else it sees came from the file rather than from the
          # database.
          generations.times do |i|
            writer.db.exec("UPDATE notes SET body = ?", "#{i + 1} #{"x" * 2000}")
            writer.save
          end
        ensure
          status = 0
          LibC.waitpid(pid, pointerof(status), 0)
          report.close
        end

        bytes = File.read(report_path).to_slice
        bytes.size.should eq(5 * sizeof(Int64))
        counters = Array(Int64).new(5) do |i|
          IO::ByteFormat::SystemEndian.decode(Int64, bytes[i * 8, 8])
        end
        polls, errors, incoherent, lowest, highest = counters

        # It really did overlap: it read many times, and it watched the
        # generation marker move under it. Without this the assertions
        # below could all pass by never racing anything, which is the
        # failure mode `atomic_save_spec.cr` guards the same way.
        polls.should be > 100
        highest.should eq(generations)
        lowest.should be < highest

        # **Never wrong rows.** This is the assertion the fix rests on: a
        # read either comes back whole or does not come back at all, so
        # "catch it and look again" is a complete answer rather than a way
        # of hiding half a file. If this ever fails, the app's rescue is
        # not enough and the reader needs a snapshot it can verify.
        incoherent.should eq(0)

        # **And whatever it met, it kept going.** The reader reached the
        # last generation on the same connection it started with, which is
        # the property `App#detect_external_change!` leans on when it
        # leaves `@db_data_version` unconsumed and comes back 16 ms later:
        # a connection poisoned by one bad read would never get here.
        #
        # `errors` is deliberately not asserted to be non-zero, and the
        # measurement behind that is worth recording rather than leaving
        # as caution. Pointed at real `burl-mcp` saves outside the spec
        # suite — 600 saves against a 2.6 MB `.burl` with a reader polling
        # flat out, then 800 saves from two writers at once — the reader
        # took **43.9 million polls and 1421 whole-database reloads for
        # zero errors**. Not one torn read, in either configuration.
        #
        # That is a result, not an absence of one, and it says the story
        # in #311's first comment is incomplete. A reader is exposed to
        # `truncate` → `write(tail)`, which is two syscalls on a file whose
        # *database* half neither of them invalidates; the window ADR-0017
        # measured at ~19% is the **polyglot** being invalid, which is
        # `cp`'s problem and not SQLite's. So this spec pins coherence and
        # survival, and does not pretend to reproduce the crash. What did
        # reproduce it was a real burl-ui with the file truncated under it,
        # and the fix is written for that.
        errors.should be >= 0

        # And the file the writer was rewriting all along is sound, which
        # is what #311 reported and worth pinning: the crash was a reader
        # meeting a moment, not a database being damaged.
        writer.db.scalar("PRAGMA integrity_check").should eq("ok")
        Burl::Notes.new(writer.db).all.size.should eq(note_count)
      ensure
        report.close rescue nil
        File.delete(report_path) if File.exists?(report_path)
      end
    end
  end

  # The other half, and the deterministic one.
  #
  # The spec above races a real save loop and cannot promise to land in
  # the window; this one puts the file into the state ADR-0011 says a save
  # passes through — **shorter than its own header claims** — holds it
  # there, and asks the two questions `App#detect_external_change!`'s
  # rescue is built on. Both have to be true for "catch it and look again"
  # to be a complete answer rather than a way of hiding a half-read file:
  #
  #   1. the reader **raises** rather than returning short or mixed rows,
  #      because nothing downstream could tell wrong rows from right ones;
  #   2. the same connection **recovers** the moment the file is whole,
  #      because the app's answer is to come back on the next frame with
  #      the connection it already has, and a pool that had to be rebuilt
  #      would make that a much bigger fix.
  #
  # Truncation rather than a race, and that is honest about what it is: a
  # stand-in for the moment, not a reproduction of it. It is the same
  # stand-in that settled the question live — a running burl-ui with its
  # `.burl` truncated under it died on the first round with
  # `disk I/O error`, and with #311's rescue in place survived every one.
  #
  # **Two outcomes pass, and one fails** (#544, its fourth member). The
  # read may raise, which is the guard being asked its question. Or it may
  # be served whole from SQLite's page cache, never reaching the cut, and
  # then it must return all 200 notes exactly as written: the guard was
  # not exercised, and the rows are still right. What fails is the read
  # #311 was about, rows that are short or wrong with no exception. Before
  # this, the example wrapped the read in `expect_raises` and kept nothing
  # it returned, so a cached read made it fail as loudly as a torn one,
  # and a red could not say which it was.
  #
  # The raise is SQLite's, not burl's: its page-1 clamp and its
  # overflow-chain-end check catch the truncation (#544 measured about
  # 1400 cut reads and found none wrong). This example does not pin those
  # checks; it pins what burl's reader returns while they hold.
  it "raises rather than returning a half-file, and recovers on the same connection" do
    with_test_db do |writer|
      notes = Burl::Notes.new(writer.db)
      # Big enough that the reader has to go to the disk for it. A table
      # that fits inside SQLite's page cache can be re-read from memory
      # with the file in any state at all, so the read would come back
      # whole and the truncation would never be met -- and #311's crash
      # landed on a note switch precisely because that is the read a
      # cache cannot answer.
      written = (0...200).map { |i| {"Note #{i}", "body #{i}. " * 3000} }
      written.each { |title, body| notes.create(nil, title, body: body) }
      writer.save

      reader = Burl::Database.open(writer.path)
      begin
        reader_notes = Burl::Notes.new(reader.db)
        reader_notes.all.size.should eq(200)

        whole = File.read(writer.path).to_slice
        File.open(writer.path, "r+") { |f| f.truncate(whole.size // 3) }

        # The whole-table read the app does, every row's title and body
        # kept, so a read that did not raise can be checked rather than
        # trusted.
        read = nil
        begin
          read = reader_notes.all.map { |n| {n.title, n.body} }
        rescue SQLite3::Exception
          # The guard asked its question, and the rows never arrived.
        end
        if read
          # Compared row by row and reported by title: a whole-array
          # `should eq` would print 200 bodies of 30 KB each.
          read.size.should eq(written.size)
          wrong = written.sort.zip(read.sort).reject { |want, got| want == got }.map { |want, _| want[0] }
          wrong.should be_empty
        end

        File.write(writer.path, whole)

        # The next attempt, on the same connection, whichever way the read
        # above went. This is the frame after, 16 ms later, and it is the
        # whole retry.
        reader_notes.all.size.should eq(200)
      ensure
        reader.close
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

          # The temporary is `.<name>.publish-<device>-<pid>-<hex>`, so SQLite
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

# --- ticket #313: the writer on the other side of the lock -------------
#
# #311's group above asks what a *reader* gets while a peer saves. This
# one asks the mirror question and gets a different answer, which is why
# it is a group of its own rather than another example up there.
#
# A reader takes no lock and needs none: WAL hands it a snapshot, and the
# one thing that can spoil that is ADR-0011's tail rewrite happening
# behind SQLite's back -- so the failure is `database disk image is
# malformed` and nobody has reproduced it from `#save` yet. A **writer**
# is the case SQLite's locking is entirely about, so the failure is the
# one it is designed to report: `database is locked`, and it reproduces
# on demand.
#
# It also reproduces in the running app, which is where #313 came from.
# burl-ui open on a `.burl` with three `burl-mcp` peers appending to it
# died **three seconds** after they started, `SQLite3::Exception` at
# `main`, from the body autosave at the end of the frame -- and the same
# build with `App#write_to_database!`'s rescue survived 65 seconds and
# 28,298 refused peer writes, then wrote its own buffer to disk once the
# peers stopped.
#
# Two properties hold that fix up, and this is where they are pinned,
# because both are about `Burl::Database` rather than about the app:
#
#   * a refused write **raises** rather than quietly writing nothing --
#     if it ever returned normally, "try again next frame" would be
#     covering for a lost edit rather than for a late one;
#   * and the handle that met one **still works afterwards** -- if a
#     refusal poisoned the connection, retrying would be pointless and
#     the app would need to reopen the file instead.
#
# The exception class is asserted rather than assumed, since it is the
# class `App#write_to_database!` names: a rescue for `SQLite3::Exception`
# is only a fix while this is one.

# `holding_the_write_lock` lives in `spec_helper.cr` since #315, because
# `mcp_spec.cr` needs the same peer to check what a refused tool call
# tells the model.

describe "a writer refused by the other writer (#313)" do
  it "raises rather than silently not writing, and recovers afterwards", tags: "busy_wait" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "One", body: "one")
      db.save

      refused = nil.as(Exception?)
      elapsed = Time::Span.zero
      holding_the_write_lock(db.path) do
        started = Time.instant
        begin
          notes.rename(note.id, "blocked")
        rescue ex : SQLite3::Exception
          refused = ex
        end
        elapsed = Time.instant - started
      end

      # **It raises, and it raises this.** `App#write_to_database!` and
      # `App#save_now!` both rescue `SQLite3::Exception` by name -- never
      # a bare `rescue`, which would swallow burl's own bugs -- so this
      # example is what keeps that name the right one.
      refused.should be_a(SQLite3::Exception)
      refused.try(&.message).should eq("database is locked")

      # **And nothing was written.** The refusal is not a partial write
      # dressed up as an error: the row is exactly as it was, which is
      # what makes "leave it for the retry" a complete answer.
      notes.find(note.id).try(&.title).should eq("One")

      # It spent the busy timeout getting there, which is worth pinning
      # because it is the shape of failure the *app* pays for in frame
      # time. This is the slow half of `database is locked`: a peer
      # holding the lock, SQLite's busy handler waiting out
      # `BUSY_TIMEOUT_MS`, and the frame stalled for all of it. The
      # common half is the fast one -- a write from inside a read
      # snapshot the peer has already committed past, which SQLite
      # refuses immediately without calling the busy handler at all, and
      # which is what three hammering peers produce hundreds of times a
      # second. Both are this message and both are now caught.
      elapsed.should be >= (Burl::Database::BUSY_TIMEOUT_MS - 500).milliseconds

      # **The same handle still works.** No reopen, no new `Notes`, no
      # pool trick -- the next attempt simply succeeds, which is the
      # whole of what the app's backoff is waiting for.
      notes.rename(note.id, "recovered")
      notes.find(note.id).try(&.title).should eq("recovered")
      db.save
      db.db.scalar("PRAGMA integrity_check").should eq("ok")
    end
  end
end

# Two peers appending to one note (ticket #315).
#
# The failure that filed the ticket, and the reason it is not something
# `Burl::SortKey` could ever have caught: a sort key's six-character
# suffix names a **device**, and two `burl-mcp` peers on one machine
# share `BURL_DEVICE_ID` by design (`Burl::DeviceId` argues why at
# length). The tiebreaker that keeps two *machines* apart is exactly the
# thing two peers do not have, so the moment they mint an ordinal from
# the same read they mint the same string.
#
# Two `Burl::Database` handles on one path, as everywhere else in this
# file: `flock` is per open file description and the WAL is shared
# through the filesystem, so this is the cross-process case rather than a
# simulation of it.
describe "two peers appending to one note (#315)" do
  it "cannot tell itself apart from its peer by sort key alone" do
    # The lead in the ticket, pinned as fact rather than left as a
    # plausible story -- and the whole argument for why the fix is not in
    # `SortKey`. Making two same-device minters differ would break the
    # property #44 built the suffix for (two devices converge without
    # exchanging anything) to paper over a stale read, which would then
    # go on losing lines silently instead of failing loudly.
    one = Burl::SortKey.key_between("V", nil, "one-machine")
    two = Burl::SortKey.key_between("V", nil, "one-machine")
    one.should eq(two)
    Burl::SortKey.key_between("V", nil, "other-machine").should_not eq(one)
  end

  it "does not collide through #append_paragraph, whoever gets there first" do
    # The same two peers, the same shared device id, the same note --
    # and no window between the read and the insert for the other one to
    # land in, because both are inside one `BEGIN IMMEDIATE`.
    with_test_db do |first|
      second = Burl::Database.open(first.path)
      begin
        one = Burl::Notes.new(first.db, device_id: "one-machine")
        two = Burl::Notes.new(second.db, device_id: "one-machine")
        note = one.create(nil, "Log")

        20.times do |i|
          one.append_body(note.id, "app #{i}")
          two.append_body(note.id, "assistant #{i}")
        end

        blocks = one.blocks.of(note.id)
        blocks.map(&.ordinal).uniq.size.should eq(blocks.size)
        blocks.map(&.ordinal).should eq(blocks.map(&.ordinal).sort)
        written = blocks.map(&.text).reject(&.empty?)
        written.size.should eq(40)
        written.uniq.size.should eq(40)
        one.blocks.consistent?.should be_true
        first.db.scalar("PRAGMA integrity_check").should eq("ok")
      ensure
        second.close
      end
    end
  end

  it "keeps both peers' lines where a whole-body append lost one" do
    # The other half of the same race, and the one with no error message
    # attached to it. `burl_note_append` used to read the body, compose
    # `body + "\n\n" + text` and hand the result to `#set_body` -- so a
    # peer whose read was one append old did not collide, it *deleted*
    # what the other peer had written, durably and silently.
    with_test_db do |first|
      second = Burl::Database.open(first.path)
      begin
        one = Burl::Notes.new(first.db, device_id: "one-machine")
        two = Burl::Notes.new(second.db, device_id: "one-machine")
        note = one.create(nil, "Log", body: "shared")

        # What the old shape held across the write: a body read before
        # the other peer got there.
        stale = two.find(note.id).not_nil!.body
        one.append_body(note.id, "from the app")

        two.set_body(note.id, "#{stale.rstrip('\n')}\n\nfrom the assistant")
        one.find(note.id).not_nil!.body.should_not contain("from the app")

        # And the same interleaving through the path that replaced it.
        # Nothing above the append is read, so there is no stale read to
        # be wrong about.
        one.append_body(note.id, "app again")
        two.append_body(note.id, "assistant again")
        body = one.find(note.id).not_nil!.body
        body.should contain("app again")
        body.should contain("assistant again")
      ensure
        second.close
      end
    end
  end

  it "refuses rather than writing, and says so as a SQLite3::Exception" do
    with_short_busy_timeout do
      # `Burl::WriteRefused` narrows `SQLite3::Exception` on purpose: every
      # recovery path in the UI rescues that type *by name* (#311, #313),
      # and a refusal raised as a sibling would slip past all of them and
      # take the window. This is what keeps the subclassing honest.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Log", body: "one")

        refused = nil.as(Exception?)
        holding_the_write_lock(db.path) do
          begin
            notes.append_body(note.id, "two")
          rescue ex : SQLite3::Exception
            refused = ex
          end
        end

        refused.should be_a(Burl::WriteRefused)
        refused.try(&.message).should eq("database is locked")
        # Nothing was written, which is what makes "call it again" a
        # complete answer rather than a way to append twice.
        notes.find(note.id).not_nil!.body.should eq("one")

        notes.append_body(note.id, "two")
        notes.find(note.id).not_nil!.body.should eq("one\n\ntwo")
      end
    end
  end
end

# A refusal inside a transaction used to poison the connection (#316).
#
# The chain, measured rather than reasoned about:
#
#   1. crystal-sqlite3's `Statement#perform_exec` raises on a step that
#      returned `SQLITE_BUSY` **without calling `sqlite3_reset`**. The
#      statement is cached on the connection and left active.
#   2. SQLite refuses to `COMMIT` while a statement is active, so the
#      *next* write transaction on that connection fails --
#      `cannot commit transaction - SQL statements in progress` -- and so
#      does the one after that, forever. The ticket watched twenty.
#   3. `Database#close` raises too, because `sqlite3_finalize` returns
#      the code of the statement's most recent evaluation.
#
# **Step 3 is not a leaked statement**, which is what the ticket
# suspected: `sqlite3_finalize` destroys the statement whatever it
# returns. It is a stale code, reported once, hours after the contention
# that produced it. What *is* lost is the rest of crystal-db's close
# sweep, which stops at the raise with the connection's handle open --
# ten forced poisonings leaked two file descriptors each, never
# recovered.
#
# The repair is `sqlite3_reset` over everything the connection holds, at
# the one moment it is safe: a connection just checked out, with no
# result set open on it. `Burl::WriteTransaction` does it on the way in,
# and `Database#close` does it on the way out.
describe "a connection that met a refused write (#316)" do
  it "still commits the transactions that follow, on the same connection" do
    with_short_busy_timeout do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Poison", body: "one")

        # A bare `@db.exec` write -- the shape `Blocks#set_text` and
        # `Notes#rename` still have, and the one that leaves the statement
        # behind. `Notes#rename` is used rather than raw SQL so this stays
        # a statement burl actually issues.
        refused = nil.as(Exception?)
        holding_the_write_lock(db.path) do
          begin
            notes.rename(note.id, "blocked")
          rescue ex : SQLite3::Exception
            refused = ex
          end
        end
        refused.should be_a(SQLite3::Exception)

        # Every one of these failed before the reset, and the first is the
        # one that matters: the connection is usable *immediately*, not
        # after some later statement happens to re-run the poisoned SQL.
        3.times { |i| notes.append_body(note.id, "after #{i}") }
        notes.find(note.id).not_nil!.body.should eq("one\n\nafter 0\n\nafter 1\n\nafter 2")
        notes.blocks.consistent?.should be_true
      end
    end
  end

  it "closes cleanly afterwards, with no write in between to heal it" do
    with_short_busy_timeout do
      # The narrow case: a refusal, and then nothing at all until the
      # session ends. Nothing re-runs the poisoned statement, so this is
      # `Database#close`'s own reset doing the work rather than a write's.
      path = File.tempname("burl-spec-poison", ".burl")
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Poison", body: "one")
        holding_the_write_lock(path) do
          begin
            notes.rename(note.id, "blocked")
          rescue SQLite3::Exception
          end
        end
        db.close
      ensure
        [path, "#{path}-wal", "#{path}-shm"].each { |p| File.delete(p) if File.exists?(p) }
      end
    end
  end

  it "collides on blocks.ordinal through the non-atomic #append, and survives it" do
    # #315's reported error, reproduced exactly -- through `Blocks#append`,
    # which still reads `MAX(ordinal)` in autocommit and inserts
    # afterwards. It is kept for its spec callers and its comment says it
    # is not concurrency-safe; this is what makes that comment checkable.
    #
    # It lives with #316 rather than with #315 because closing the handle
    # afterwards is half the assertion: a failed `INSERT` leaves the same
    # un-reset statement a refused one does, and before the reset this
    # example passed its own expectation and then died in `with_test_db`'s
    # `ensure`.
    with_test_db do |first|
      second = Burl::Database.open(first.path)
      begin
        one = Burl::Notes.new(first.db, device_id: "one-machine")
        two = Burl::Blocks.new(second.db, device_id: "one-machine")
        note = one.create(nil, "Log", body: "first")

        # Both peers ask the same question and get the same answer, which
        # is the whole race in one line.
        peer_max = two.max_ordinal(note.id)
        one.blocks.append(note.id, "from the app")

        expect_raises(SQLite3::Exception, /UNIQUE constraint failed/) do
          two.insert(note.id, "from the assistant", after: peer_max)
        end

        # The handle that met the collision is still a working handle.
        two.append_paragraph(note.id, "from the assistant")
        one.find(note.id).not_nil!.body.should contain("from the assistant")
      ensure
        second.close
      end
    end
  end
end

# --- ticket #319: the reader a refused write froze ---------------------
#
# #316 is one bug above this line and this is the other half of it, and
# the half that can destroy work. Its group asks whether the *next write*
# on a poisoned connection succeeds; this one asks what every **read**
# between the refusal and that next write returns, and the answer before
# the fix was "whatever was there when the refusal happened, forever".
#
# The chain, and every step of it measured on this tree rather than
# reasoned about:
#
#   1. A write is refused. crystal-sqlite3 raises without resetting, so
#      the statement is left *active* (#316's finding, unchanged).
#   2. An active statement holds the connection's implicit read
#      transaction open. The next read on that connection therefore opens
#      a snapshot that is never closed.
#   3. From there `PRAGMA data_version` never moves again and every query
#      answers out of that snapshot. **Nothing raises**, so no rescue
#      anywhere sees it and `Footer::UNREADABLE` cannot light.
#
# It is deterministic rather than a race: holding the peer's lock for
# longer or shorter only changes *which* snapshot gets pinned. Four peer
# commits after one refused `#set_body`, before the fix:
#
#     peer wrote gen1; reader data_version=3 sees "gen1"
#     peer wrote gen2; reader data_version=3 sees "gen1"
#     peer wrote gen3; reader data_version=3 sees "gen1"
#     peer wrote gen4; reader data_version=3 sees "gen1"
#
# Live, this is an editor that displayed a note two writes out of date
# for 2h15m while reporting `body unsaved: no`, and that would have
# written that buffer back over the newer one by last-writer-wins the
# moment its owner touched a key.
#
# Two handles in one process can show this defect, because both halves
# of it happen inside SQLite. SQLite arbitrates the write lock between
# two connections in one process in its own memory, so a writer that
# finds it taken is refused (the `expect_raises` below). The snapshot a
# refused connection keeps is that connection's own state. The handles
# cannot show what the kernel's locks do: POSIX record locks belong to
# the process, so these handles share them (`shared_lock_spec.cr` asks
# from a separate process). Nor can they reach ADR-0011's save, and this
# defect does not live there.
describe "a reader whose write was refused (#319)" do
  it "still sees the other writer's commits, through the transactional path" do
    with_short_busy_timeout do
      with_test_db do |reader|
        peer = Burl::Database.open(reader.path)
        begin
          rn = Burl::Notes.new(reader.db)
          pn = Burl::Notes.new(peer.db)
          note = rn.create(nil, "Target", body: "gen0")
          rn.find(note.id) # the read whose statement the pool caches

          before = reader.data_version
          holding_the_write_lock(reader.path) do
            expect_raises(Burl::WriteRefused) { rn.set_body(note.id, "ours") }
          end

          # Four generations rather than one: a single peer commit cannot
          # tell a connection that recovered from one that pinned itself on
          # the newest snapshot it happened to see.
          4.times do |generation|
            pn.set_body(note.id, "gen#{generation + 1}")
            rn.find(note.id).not_nil!.body.should eq("gen#{generation + 1}")
          end
          reader.data_version.should_not eq(before)
        ensure
          peer.close
        end
      end
    end
  end

  it "still sees them after a bare-exec write, which no transaction wraps" do
    with_short_busy_timeout do
      # `Notes#rename` is an `@db.exec` and not a `WriteTransaction` window
      # -- the shape #316's own group picked for the same reason, because
      # it is a statement burl really issues. So the repair on the way out
      # of a write window cannot reach it, and this is what says the
      # frame's change signal does not depend on that reach.
      with_test_db do |reader|
        peer = Burl::Database.open(reader.path)
        begin
          rn = Burl::Notes.new(reader.db)
          pn = Burl::Notes.new(peer.db)
          note = rn.create(nil, "Target", body: "gen0")
          rn.find(note.id)

          holding_the_write_lock(reader.path) do
            expect_raises(SQLite3::Exception) { rn.rename(note.id, "blocked") }
          end

          4.times do |generation|
            pn.set_body(note.id, "gen#{generation + 1}")
            reader.data_version # the frame's change signal, and the repair
            rn.find(note.id).not_nil!.body.should eq("gen#{generation + 1}")
          end
        ensure
          peer.close
        end
      end
    end
  end

  it "does not hold a read mark that stops the other writer checkpointing" do
    with_short_busy_timeout do
      # The consequence one layer out, and the reason this is worth more
      # than a stale screen. A pinned reader holds a WAL read mark, so the
      # peer's `wal_checkpoint(TRUNCATE)` inside ADR-0011's `#save` returns
      # `busy=1, checkpointed=0` and copies nothing -- while `#save` itself
      # returns successfully and sizes the file as though it had. Measured
      # before the fix: twenty peer writes, `#save` reporting ok, and the
      # `.burl` read on its own holding a five-byte body with all of it
      # still in an 8 MB WAL. The iron rule ADR-0011 states -- a saved
      # `.burl` carries everything -- was quietly not true.
      with_test_db do |reader|
        peer = Burl::Database.open(reader.path)
        begin
          rn = Burl::Notes.new(reader.db)
          pn = Burl::Notes.new(peer.db)
          note = rn.create(nil, "Target", body: "gen0")
          rn.find(note.id)

          holding_the_write_lock(reader.path) do
            expect_raises(Burl::WriteRefused) { rn.set_body(note.id, "ours") }
          end
          reader.data_version
          rn.find(note.id)

          pn.set_body(note.id, "committed by the peer")
          peer.save
          busy, _, checkpointed = peer.db.query_one(
            "PRAGMA wal_checkpoint(TRUNCATE)", as: {Int64, Int64, Int64})
          busy.should eq(0)
          checkpointed.should eq(0) # nothing left to copy, not nothing copied

          # And the file on its own is what it says it is.
          alone = "#{reader.path}.alone"
          File.copy(reader.path, alone)
          begin
            check = DB.open("sqlite3://#{URI.encode_path(alone)}?immutable=1")
            begin
              check.scalar("SELECT body FROM notes WHERE id = ?", note.id)
                .should eq("committed by the peer")
            ensure
              check.close
            end
          ensure
            File.delete(alone) if File.exists?(alone)
          end
        ensure
          peer.close
        end
      end
    end
  end
end

# Every write `Blocks` and `Notes` offer, met by the other writer
# (ticket #317).
#
# #317 read four of these -- `Blocks#set_text`, `#delete`, `#reorder` and
# `Notes#rename` -- as writes minting a value from a read with no
# transaction around either, and asked whether all four do it or only
# `#reorder`. Measured on this tree, the answer is **none of them**:
#
# - `#set_text` and `#delete` read `blocks.note_id`, a column nothing in
#   the codebase ever updates, and use it only to address the trailing
#   `#touch!`.
# - `#reorder` does mint a `UNIQUE`-constrained ordinal, and mints it
#   from `after`/`before` **its caller read**, so no window opened inside
#   it can cover that read. Its own comment carries the measurement.
# - `#rename` reads the previous title, but `notes.title` is deliberately
#   not `UNIQUE` and the read only decides which referrers get a
#   convergent, idempotent reconciliation.
#
# What *is* true of all four, and of every other bare `@db.exec` write in
# those two classes, is the half of #317 that came from #316 and #319:
# a bare `exec` that meets contention leaves a statement active on the
# pooled connection, and the first read after it opens an implicit read
# transaction that never closes. `Database#data_version` repairs that
# once a frame -- for a process that *has* a frame loop. `burl-mcp` does
# not: a refused `burl_note_rename` followed by read-only tool calls
# served every one of them out of the frozen snapshot, with nothing
# raising. Measured before the fix, on all four paths: three peer commits
# and three stale answers.
#
# So the fix is one window per mutator rather than four special cases,
# and this group is the list of what "per mutator" means. It is written
# as a table on purpose: the failure it guards against is a *new* write
# path added without one, and a table is the shape somebody adds a line
# to.
describe "a refused write, on every mutator (#317)" do
  # `{name, arrange, write}` -- `arrange` plants whatever the write needs
  # and hands back the argument, so each row is one line of intent.
  it "raises WriteRefused, not a bare SQLite3::Exception" do
    with_short_busy_timeout do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        blocks = notes.blocks
        note = notes.create(nil, "Target", body: "one\ntwo\nthree")
        other = notes.create(nil, "Elsewhere")
        rows = blocks.of(note.id)

        writes = {
          "Blocks#set_text"       => -> { blocks.set_text(rows[0].stable_id, "x") },
          "Blocks#set_rich_spans" => -> { blocks.set_rich_spans(rows[0].stable_id, nil) },
          "Blocks#insert"         => -> { blocks.insert(note.id, "x", after: rows[2].ordinal); nil },
          "Blocks#delete"         => -> { blocks.delete(rows[1].stable_id) },
          "Blocks#reorder"        => -> { blocks.reorder(rows[2].stable_id, before: rows[0].ordinal) },
          "Notes#rename"          => -> { notes.rename(note.id, "renamed") },
          "Notes#set_format"      => -> { notes.set_format(note.id, "todotxt") },
          "Notes#set_icon"        => -> { notes.set_icon(note.id, "star") },
          "Notes#set_extension"   => -> { notes.set_extension(note.id, "rb") },
          "Notes#set_rich_spans"  => -> { notes.set_rich_spans(note.id, "[]") },
          "Notes#move"            => -> { notes.move(note.id, other.id, "a") },
          "Notes#delete"          => -> { notes.delete(note.id) },
        }

        writes.each do |name, write|
          holding_the_write_lock(db.path) do
            # `WriteRefused` and not merely `SQLite3::Exception`: the
            # distinction is what `burl-mcp` turns into retry advice and
            # what #313's backoff reads, and a bare `exec` could not make
            # it. Being a *subclass* is what keeps every existing
            # `rescue SQLite3::Exception` working -- see
            # `Burl::WriteRefused` for why that is load-bearing rather
            # than taxonomy.
            expect_raises(Burl::WriteRefused, /./, "#{name} was not refused as WriteRefused") do
              write.call
            end
          end
        end
      end
    end
  end

  it "leaves the connection reading the file rather than a frozen snapshot" do
    with_short_busy_timeout do
      # #319's injury, reached through a mutator rather than through
      # `Notes#set_body`, and **without** the frame loop's `data_version`
      # repair standing in the way -- because `burl-mcp` has no frame loop,
      # and it is the process this file's whole ADR-0015 story is about.
      #
      # The read directly after the refusal is the one that used to land
      # the pin, so it is taken here on purpose rather than skipped.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Target", body: "gen0")

        holding_the_write_lock(db.path) do
          expect_raises(Burl::WriteRefused) { notes.rename(note.id, "blocked") }
        end
        notes.find(note.id) # the read that used to freeze the snapshot

        peer = Burl::Database.open(db.path)
        begin
          peer_notes = Burl::Notes.new(peer.db)
          3.times do |i|
            peer_notes.set_body(note.id, "gen#{i + 1}")
            notes.find(note.id).not_nil!.body.should eq("gen#{i + 1}")
          end
        ensure
          peer.close
        end
      end
    end
  end
end

# Ticket #480. `Checkout.revert!` is the longest write this codebase
# performs -- a whole-tree `apply!`, a settings restore, a full
# `Merkle#rebuild!` and an import unwind -- and it hand-rolled its own
# window: `db.db.using_connection` plus a raw `BEGIN IMMEDIATE`. Same
# transaction, none of the discipline.
#
# **This is the example that decides whether that changed**, and it is
# deliberately not an audit assertion. `WriteAudit`'s hook records only
# when `sqlite3_get_autocommit` is non-zero -- outside *any*
# transaction -- so a hand-rolled `BEGIN IMMEDIATE` satisfied it exactly
# as well as a window, and an audit example here passed against the
# unfixed build. Measured, not predicted; `write_audit_spec.cr`'s #341
# example already says the same of `Import.apply!`.
#
# What does discriminate is the class. Before #480 a revert refused by
# the other writer raised a bare `SQLite3::Exception` from that raw
# `BEGIN IMMEDIATE`; `WriteTransaction.open` converts it. And the class
# is not decoration -- `App#write_to_database!` and Ctrl+S both key on
# it, so this asserts the property the app actually depends on rather
# than a proxy for it.
describe "a revert refused by the other writer (#480)" do
  it "refuses as a typed WriteRefused rather than a bare SQLite error" do
    with_short_busy_timeout do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Only", body: "first")
        checkpoint = db.merkle.retain!("before edit")
        notes.set_body(note.id, "second")
        db.save

        holding_the_write_lock(db.path) do
          expect_raises(Burl::WriteRefused) { db.revert_to!(checkpoint) }
        end

        # Nothing was written, and the retention did not survive the
        # refusal either -- #438's row, now undone by the `ROLLBACK`
        # rather than by a rescue arm, which is what makes it survive a
        # kill as well as an exception.
        Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("second")
        db.db.scalar(
          "SELECT count(*) FROM merkle_roots WHERE reason LIKE 'revert to %'")
          .as(Int64).should eq(0)

        # And the handle still works, which is #319's half: a refusal that
        # poisoned the connection would make retrying pointless.
        db.revert_to!(checkpoint)
        Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("first")
      end
    end
  end
end

# ADR-0011's iron rule, asked under the one condition that used to break
# it silently (ticket #320).
#
# `#rebuild_lean_tail` ran `PRAGMA wal_checkpoint(TRUNCATE)` and threw
# away the `(busy, log, checkpointed)` row it returns. A checkpoint
# blocked by a reader's WAL read mark comes back `busy=1, checkpointed=0`
# having copied nothing, after which the rest of the sequence sized and
# rewrote the file as though it had drained -- and `#save` returned
# success. Measured before the fix: a reader holding one `BEGIN`/`SELECT`
# snapshot, twenty writes, `busy=1 log=313 checkpointed=0`, `save: ok`,
# a 1.3 MB WAL, and the `.burl` read entirely on its own still answering
# `"gen0"` where the database said `"gen20"`.
#
# **Nothing in this file could have caught it, and that is the finding
# rather than the bug.** Every group above is about two *writers*, each
# of which finishes its transaction before it saves; a writer never holds
# a read mark across another's checkpoint. The polyglot assertions --
# here, in `atomic_save_spec.cr`, in `database_spec.cr` -- have only ever
# run against a drained WAL, so they proved the tail was coherent and
# never that it was complete.
describe "a save that cannot drain the WAL (#320)" do
  it "raises rather than reporting a save it did not make" do
    with_short_busy_timeout do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Target", body: "gen0")
        db.save

        holding_a_read_mark(db.path) do
          20.times { |i| notes.set_body(note.id, "gen#{i + 1}") }

          # `SQLite3::Exception` as well as the specific class, because
          # that is how every recovery path in the app catches it:
          # `App#write_to_database!` into #313's frame backoff, Ctrl+S into
          # the footer. Neither needed a line changed, and neither would
          # have seen a sibling type.
          error = expect_raises(Burl::Database::CheckpointBusy) { db.save }
          error.should be_a(SQLite3::Exception)

          # And the standing question still answers, which is what makes
          # the raise a report rather than the only signal.
          db.unflushed?.should be_true
        end
      end
    end
  end

  it "leaves the file it could not update exactly as it found it" do
    with_short_busy_timeout do
      # The half that matters more than the raise. The sequence below the
      # checkpoint truncates to `page_count * page_size` -- a size counting
      # pages that are still in the WAL -- and staples a fresh tail over
      # the top, so running it after a blocked checkpoint *replaces* a
      # valid, merely-stale polyglot with one whose ZIP tail and SQLite
      # header both claim content the file does not hold. Doing nothing is
      # strictly better, and doing nothing is what raising before
      # `page_count` achieves.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Target", body: "gen0")
        db.save
        before = File.read(db.path).to_slice

        holding_a_read_mark(db.path) do
          20.times { |i| notes.set_body(note.id, "gen#{i + 1}") }
          expect_raises(Burl::Database::CheckpointBusy) { db.save }
        end

        File.read(db.path).to_slice.should eq(before)
      end
    end
  end

  it "drains, and tells the truth about it, once the reader lets go" do
    with_short_busy_timeout do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Target", body: "gen0")
        db.save

        holding_a_read_mark(db.path) do
          20.times { |i| notes.set_body(note.id, "gen#{i + 1}") }
          expect_raises(Burl::Database::CheckpointBusy) { db.save }
        end

        db.save
        db.unflushed?.should be_false

        # The rule itself: the `.burl` on its own, with no `-wal` beside
        # it, is everything.
        alone = "#{db.path}.alone"
        File.copy(db.path, alone)
        begin
          check = DB.open("sqlite3://#{URI.encode_path(alone)}?immutable=1")
          begin
            check.scalar("SELECT body FROM notes WHERE id = ?", note.id)
              .should eq("gen20")
          ensure
            check.close
          end
        ensure
          File.delete(alone) if File.exists?(alone)
        end
      end
    end
  end
end

# The same table, for the writes #317 left outside a window (ticket #322).
#
# #317 covered `Blocks` and `Notes` and stopped there, deliberately,
# leaving `Merkle`'s public writers, `Attachments` and `Dictionary`
# documented rather than done. Every one of them had both of #317's
# defects and neither had been observed in the wild, which is why this
# group exists at all: the failure is silent on both sides, so the only
# way it gets noticed is a spec that arranges it.
#
# Kept as a second group rather than folded into #317's so that the two
# ticket boundaries stay legible in the failure output. What must not
# drift is the *union*: `write_audit_spec.cr` asserts that every mutator
# named in either table still writes inside a window, by asking SQLite
# rather than by reading this file.
describe "a refused write, on the mutators #317 left (#322)" do
  it "raises WriteRefused, not a bare SQLite3::Exception" do
    with_short_busy_timeout do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        merkle = Burl::Merkle.new(db.db)
        dictionary = Burl::Dictionary.new(db.db)
        attachments = Burl::Attachments.new(db.db)
        note = notes.create(nil, "Target", body: "one\ntwo")
        # Garbage for `Merkle#gc!`: since plan 247 it deletes in batches and
        # takes no write window when there is nothing to delete, so a store
        # with no garbage has nothing to refuse. The first version, named by
        # nothing once the checkpoints go, is that garbage.
        notes.set_body(note.id, "one\ntwo\nthree")
        db.db.exec("DELETE FROM merkle_roots WHERE kind IN ('checkpoint', 'history')")
        merkle.pin!("existing")
        sqlar = attachments.add_sqlar(note.id, "small.txt", "hello".to_slice)

        writes = {
          "Merkle#recompute!"         => -> { merkle.recompute!(note.id) },
          "Merkle#update_root!"       => -> { merkle.update_root! },
          "Merkle#pin!"               => -> { merkle.pin!("blocked") },
          "Merkle#unpin!"             => -> { merkle.unpin!("existing") },
          "Merkle#prune_history!"     => -> { merkle.prune_history!(keep: 0, max_age_days: 0); nil },
          "Merkle#prune_checkpoints!" => -> {
            merkle.prune_checkpoints!(dense_hours: 0, daily_keep_days: 0, monthly_keep_days: 0)
            nil
          },
          "Merkle#rebuild!"          => -> { merkle.rebuild! },
          "Merkle#gc!"               => -> { merkle.gc!; nil },
          "Blocks#materialise!"      => -> { notes.blocks.materialise!(note.id) },
          "Dictionary#learn"         => -> { dictionary.learn("blocked"); nil },
          "Dictionary#forget"        => -> { dictionary.forget("blocked"); nil },
          "Attachments#add_sqlar"    => -> { attachments.add_sqlar(note.id, "b.txt", "b".to_slice); nil },
          "Attachments#add_shortcut" => -> { attachments.add_shortcut(note.id, "/tmp/t322.bin"); nil },
          "Attachments#remove"       => -> { attachments.remove(sqlar) },
        }

        writes.each do |name, write|
          holding_the_write_lock(db.path) do
            expect_raises(Burl::WriteRefused, /./, "#{name} was not refused as WriteRefused") do
              write.call
            end
          end
        end
      end
    end
  end

  # #319's injury, reached through a `Merkle` writer rather than a
  # `Notes` one -- and `Merkle#gc!` is the one on this list `burl-mcp`
  # actually reaches, through `burl_database_compact`. No frame loop
  # there, so nothing repairs `data_version` afterwards; before the
  # window, a refused sweep left every later read-only tool call
  # answering out of one frozen snapshot until the process restarted.
  it "leaves the connection reading the file rather than a frozen snapshot" do
    with_short_busy_timeout do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        merkle = Burl::Merkle.new(db.db)
        note = notes.create(nil, "Target", body: "gen0")
        # Garbage, so the batched gc has a batch to be refused (see above).
        notes.set_body(note.id, "gen0, again")
        notes.set_body(note.id, "gen0")
        db.db.exec("DELETE FROM merkle_roots WHERE kind IN ('checkpoint', 'history')")

        holding_the_write_lock(db.path) do
          expect_raises(Burl::WriteRefused) { merkle.gc! }
        end
        notes.find(note.id) # the read that used to land the pin

        peer = Burl::Database.open(db.path)
        begin
          peer_notes = Burl::Notes.new(peer.db)
          3.times do |i|
            peer_notes.set_body(note.id, "gen#{i + 1}")
            notes.find(note.id).not_nil!.body.should eq("gen#{i + 1}")
          end
        ensure
          peer.close
        end
      end
    end
  end
end
