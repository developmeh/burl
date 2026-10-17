require "./spec_helper"
require "compress/zip"

# A `.burl` seen by something that holds no locks (ADR-0017, ticket #50).
#
# ADR-0015's `flock` and `wal_autocheckpoint=0` make two *writers* safe on
# one file. Neither reaches the third party this file is about: `rsync`, a
# Drive client, a backup daemon, `cp` — a process that opens the file, reads
# it over many syscalls, and ships whatever it saw. Nothing tells it a save
# is in progress and nothing waits for it.
#
# The observer here is a real `cp` subprocess rather than a fiber reading
# the file, and that is the point: Crystal's file IO does not yield mid-
# write, so an in-process reader cannot land inside the window the way an
# unrelated process can. Crystal *does* yield while waiting on a
# subprocess, so `cp` runs concurrently with real work on the main fiber.
#
# Run against `#save` these specs would fail: measured with this exact
# mechanism, about one copy in five taken during a save loop comes back
# torn (the numbers are in ADR-0017). That is not a bug to fix in place —
# a ZIP's End Of Central Directory record lives at the end of the file, so
# any in-place update must rewrite the last bytes — it is the reason
# `#publish_copy_to` exists.

# Everything an outside observer can work out from the bytes of a file it
# copied: is this a valid polyglot, and if so what is in its tail?
#
# `unzip`'s job, done by hand, because the question is precisely whether
# the file is readable at all — handing it to a reader that raises tells us
# far less than knowing *which* half failed. The tail is sliced off at
# `page_count * page_size` first: a ZIP's offsets are relative to the start
# of the archive, and Crystal's `Compress::Zip::File` (unlike `unzip`) does
# not rebase them, so it would seek straight into the SQLite image.
private def polyglot_verdict(path : String) : {Symbol, Array(String)}
  return {:missing, [] of String} unless File.exists?(path)
  bytes = File.read(path).to_slice
  return {:not_sqlite, [] of String} if bytes.size < 100
  return {:not_sqlite, [] of String} unless String.new(bytes[0, 15]) == "SQLite format 3"

  # Page size at offset 16 (big-endian, 1 means 65536) and page count at
  # offset 28 — the SQLite header fields that define where the database
  # ends and the tail is allowed to begin.
  page_size = (bytes[16].to_u32 << 8) | bytes[17].to_u32
  page_size = 65536_u32 if page_size == 1
  page_count = (bytes[28].to_u32 << 24) | (bytes[29].to_u32 << 16) |
               (bytes[30].to_u32 << 8) | bytes[31].to_u32
  true_size = page_size.to_i64 * page_count.to_i64
  return {:no_tail, [] of String} if bytes.size < true_size + 22

  names = [] of String
  begin
    Compress::Zip::File.open(IO::Memory.new(bytes[true_size..])) do |zip|
      zip.entries.each { |entry| names << entry.filename }
    end
  rescue
    return {:broken_tail, [] of String}
  end
  {:valid, names}
end

private def tail_entry_names(path : String) : Array(String)
  verdict, names = polyglot_verdict(path)
  verdict.should eq(:valid)
  names
end

# What "a publish temporary is lying around here" means, as one
# expression (#552).
#
# Named so the example below and the control that proves it can fire
# read the **same** instrument rather than two copies of it: a control
# over a second copy of the predicate establishes that the copy works.
private def publish_temporaries_in(directory : String) : Array(String)
  Dir.children(directory).select(&.includes?(".publish-"))
end

# A publish temporary belonging to somebody else, in the **shared** temp
# directory, for the length of the block (#552).
#
# This exists to keep the population fix below from rotting. The
# leftovers assertion used to read `File.dirname(published)` where
# `published` came from `with_scratch_path` -- so it read the shared temp
# directory, and one crashed run anywhere on the machine reddened it
# until somebody deleted a file they had no reason to suspect. Moving the
# example into a directory of its own is the fix; this is what makes
# moving it back **fail** instead of quietly working again on a tidy box.
#
# Three things it has to be, and each of them is load-bearing:
#
# - **In the directory `with_scratch_path` hands out**, derived by asking
#   it rather than by naming `Dir.tempdir` here. A plant written down
#   independently stops being in the population the moment that helper
#   moves, and stops being in it silently.
# - **Built by the production namer**, for #83's reason one screen up:
#   a hand-typed shape that the writer no longer produces is a fixture
#   that can only pass.
# - **Owned by a live pid.** `#sweep_stale_publish_temps` runs at the
#   start of every publication and deletes this device's temporaries
#   whose writer is gone -- so a plant with a dead pid would be swept by
#   the very call under test, and the reverted example would go green for
#   a reason that has nothing to do with the defect. A live writer is the
#   case the sweep deliberately refuses to touch, which is exactly the
#   case the assertion had no business reading. Our own pid is the only
#   one guaranteed to be alive, and the fixture asserts that below rather
#   than assuming it.
private def with_stray_publish_temporary(&)
  with_scratch_path do |neighbour|
    stray = Burl::Database.publish_temp_path(neighbour, pid: Process.pid)
    # The fixture asserts its own premise: were this pid dead, the sweep
    # would remove the plant and the guard would pass for the wrong
    # reason.
    Process.exists?(Process.pid).should be_true
    File.write(stray, "a publish still in flight somewhere else")
    begin
      yield stray
    ensure
      File.delete(stray) if File.exists?(stray)
    end
  end
end

# A directory of our own to publish into (#83).
#
# `with_scratch_path` hands out names in the **shared** temp directory,
# which is right for everything else here and wrong for these: the sweep
# reads the whole directory it is publishing into, so a neighbouring spec
# process's leftovers would be in the population under test and the
# assertions would be about somebody else's machine state.
private def with_publish_directory(&)
  directory = File.tempname("burl-spec-publish", "")
  Dir.mkdir_p(directory)
  begin
    yield directory
  ensure
    FileUtils.rm_rf(directory)
  end
end

# Run a block as though this were a different machine (#83).
#
# `Burl::DeviceId` re-reads `BURL_DEVICE_ID` on every call precisely so
# this works, and `Database.publish_device_tag` deliberately does not
# memoise for the same reason -- a cached tag would make the two-device
# example quietly measure one device.
private def with_device_id(id : String, &)
  previous = ENV["BURL_DEVICE_ID"]?
  ENV["BURL_DEVICE_ID"] = id
  begin
    yield
  ensure
    if previous
      ENV["BURL_DEVICE_ID"] = previous
    else
      ENV.delete("BURL_DEVICE_ID")
    end
  end
end

describe "a .burl seen from outside" do
  describe "#publish_copy_to" do
    it "is never caught half-written by a process copying it" do
      with_test_db do |db|
        with_scratch_path do |published|
          notes = Burl::Notes.new(db.db)
          root = notes.create(nil, "Generation 0")
          200.times { |i| notes.create(root.id, "Note #{i}", body: "body #{i}. " * 40) }
          # Incompressible, so the file is genuinely a couple of megabytes
          # and the observer's `cp` takes long enough to overlap the
          # publications it is racing.
          Burl::Attachments.new(db.db).add(root.id, "blob.bin", Random.new(50).random_bytes(2_000_000))
          db.save
          db.publish_copy_to(published)

          copy = File.tempname("burl-spec-observer", ".burl")
          verdicts = [] of Symbol
          generations = Set(String).new
          inconsistent = [] of String
          done = false

          spawn do
            until done
              Process.run("cp", [published, copy])
              verdict, names = polyglot_verdict(copy)
              verdicts << verdict
              if verdict == :valid
                seen = names.select(&.includes?("Generation"))
                # A copy that is *some* whole generation and not a
                # mixture: one generation marker, and the same entry
                # count every complete tail has.
                inconsistent << "#{seen} of #{names.size}" unless seen.size == 1 && names.size == 202
                generations.concat(seen)
              end
              File.delete(copy) if File.exists?(copy)
            end
          end

          40.times do |i|
            notes.rename(root.id, "Generation #{i + 1}")
            db.publish_copy_to(published)
            Fiber.yield
          end
          done = true
          10.times { sleep 20.milliseconds }

          # The observer really did race: it looked more than once, and
          # saw more than one publication go by. Without this the
          # assertions below could pass by never overlapping anything.
          #
          # This is a probabilistic guard on top of a structural
          # argument, and the honest strength of it was measured rather
          # than hoped for: the same harness pointed at `#save` instead,
          # on this database and this iteration count, caught a torn file
          # within a single run.
          verdicts.size.should be >= 3
          generations.size.should be >= 2
          inconsistent.should be_empty
          verdicts.reject(&.==(:valid)).should be_empty
        ensure
          File.delete(copy) if copy && File.exists?(copy)
        end
      end
    end

    it "replaces what is already there and leaves no temporary behind" do
      with_test_db do |db|
        # A directory of this example's own, and a publish temporary
        # planted in the **shared** one it used to read (#552).
        #
        # `File.dirname` of a `with_scratch_path` name is the shared temp
        # directory, so the emptiness below used to be a claim about every
        # process on the machine: one run that died mid-publish left a
        # `.publish-` file that does not age out, and every later
        # `crystal spec` here was red until somebody deleted it. The
        # failure named files the reader had never heard of, so it read as
        # *"my change broke a save"* rather than as *"somebody's process
        # died yesterday"*.
        with_stray_publish_temporary do |stray|
          with_publish_directory do |directory|
            published = File.join(directory, "notes.burl")
            notes = Burl::Notes.new(db.db)
            notes.create(nil, "First")
            db.publish_copy_to(published)
            tail_entry_names(published).should contain("notes/1-First.md")

            notes.create(nil, "Second")
            db.publish_copy_to(published)
            names = tail_entry_names(published)
            names.should contain("notes/1-First.md")
            names.should contain("notes/2-Second.md")

            # The temporary this writes through is a sibling of the target
            # (a rename across filesystems is a copy, and not atomic), so
            # it lands in a directory something else is watching. It has to
            # be gone by the time this returns.
            #
            # The population is this example's own directory, which holds
            # `notes.burl` and whatever `#publish_copy_to` left beside it.
            # The stray is real, is a `.publish-` file, and is somewhere
            # this no longer looks -- which is the whole of the fix, and
            # why it is asserted rather than merely created.
            publish_temporaries_in(directory).should be_empty
            File.exists?(stray).should be_true
            File.dirname(stray).should_not eq(directory)

            # Now that the emptiness has been read, watch the thing that
            # reported it report a presence. An assertion whose population
            # is wrong returns empty, and empty is also what it returns
            # when it is right -- so the line above is evidence only once
            # this has gone the other way in the same directory, through
            # the same expression.
            #
            # **Last, and that ordering is load-bearing.** Written first,
            # it ran first, and a leaking `#publish_copy_to` was caught by
            # *this* line instead -- measured, by mutating `File.rename` to
            # `File.copy`: the example went red naming the decoy
            # comparison, and `should be_empty` never ran. A control that
            # can pre-empt the assertion it exists to qualify makes the
            # named check untested while reporting it covered.
            #
            # Planted after the publications for the same reason from the
            # other side: `#sweep_stale_publish_temps` runs at the start of
            # each one, and a control the call under test is free to delete
            # is not a control. `eq` rather than `should_not be_empty`,
            # because seeing exactly one entry is what says the directory
            # is private.
            decoy = Burl::Database.publish_temp_path(published)
            File.write(decoy, "")
            publish_temporaries_in(directory).should eq([File.basename(decoy)])
            File.delete(decoy)
          end
        end
      end
    end

    it "refuses to publish over its own database" do
      with_test_db do |db|
        # Renaming a fresh file over `@path` is exactly the write-and-
        # rename trap ADR-0017 rejects: the live connection would keep
        # writing to an unlinked inode while its `-wal` stayed at the
        # path, and the next process to open the file would recover that
        # WAL onto pages it does not describe.
        expect_raises(ArgumentError, db.path) { db.publish_copy_to(db.path) }
      end
    end

    it "leaves the live file and the live connection alone" do
      with_test_db do |db|
        with_scratch_path do |published|
          notes = Burl::Notes.new(db.db)
          notes.create(nil, "Still open")
          db.save
          before = File.read(db.path)
          before_page_count = db.db.scalar("PRAGMA page_count").as(Int64)

          db.publish_copy_to(published)

          # No checkpoint, no truncate, no tail rewrite: publishing reads
          # through a read transaction on the live connection and touches
          # `@path` not at all.
          File.read(db.path).should eq(before)
          db.db.scalar("PRAGMA page_count").as(Int64).should eq(before_page_count)

          notes.create(nil, "Written afterwards")
          db.save
          tail_entry_names(db.path).should contain("notes/2-Written afterwards.md")
        end
      end
    end

    it "publishes a database that has never been on disk" do
      with_scratch_path(".burl") do |would_be|
        with_scratch_path(".burl") do |published|
          db = Burl::Database.in_memory(would_be)
          begin
            Burl::Notes.new(db.db).create(nil, "Never written")
            db.publish_copy_to(published)
            tail_entry_names(published).should contain("notes/1-Never written.md")
            File.exists?(would_be).should be_false
          ensure
            db.close
          end
        end
      end
    end
  end

  # #83: a hard kill between writing the temporary and the `rename(2)`
  # that consumes it leaves `.<name>.publish-...` behind, in a directory
  # ADR-0017 assumes something else is watching — so a sync client
  # uploads it and replicates it to every peer. Nothing removed it.
  #
  # **The ticket's own suggested fix — sweep "only for pids that are
  # gone" — is unsound, and these examples are mostly about why.** In a
  # replicated directory the leftover may have been written on another
  # machine, and the pid in its name indexes *that machine's* process
  # table. Reading it locally is not a weak test, it is the wrong
  # question, and it is wrong in both directions: a live local pid 12345
  # hides a genuinely stale file forever, and an absent one makes us
  # delete another machine's publish *in flight* — a delete the watcher
  # then replicates. The name carries a device tag for that reason and
  # the third example is the one that holds it.
  describe "stale publish temporaries (#83)" do
    # A pid that cannot be live rather than one that probably is not:
    # Linux caps `pid_max` at 4194304, far below this. Spawning a process
    # and reaping it would give a pid that is merely *likely* free, and a
    # flake here would look exactly like the sweep being wrong.
    dead_pid = 2147483647

    it "removes a leftover this device wrote whose writer is gone" do
      with_publish_directory do |directory|
        # The fixture is built by the **production namer**, not typed out
        # here. A writer and a sweeper that disagreed about the filename
        # would fail silently — the sweep would match nothing, every file
        # would leak, and a hand-typed fixture would still be swept — so
        # generating it from `#publish_temp_path` is what turns that
        # drift into a red example rather than a green one.
        leftover = Burl::Database.publish_temp_path(
          File.join(directory, "notes.burl"), pid: dead_pid)
        File.write(leftover, "a dead writer's partial output")

        # The fixture asserts its own premise: if this pid were live the
        # example would pass for the wrong reason.
        Process.exists?(dead_pid).should be_false

        # Two files the sweep has no business touching, because "deletes
        # the right thing" and "deletes only that" are separate claims.
        bystander = File.join(directory, ".hidden-but-not-ours")
        ordinary = File.join(directory, "notes.txt")
        File.write(bystander, "not a publish temporary")
        File.write(ordinary, "plainly not one either")

        with_test_db do |db|
          db.publish_copy_to(File.join(directory, "notes.burl"))
        end

        File.exists?(leftover).should be_false
        File.exists?(bystander).should be_true
        File.exists?(ordinary).should be_true
      end
    end

    it "leaves a leftover alone while its writer is still running" do
      with_publish_directory do |directory|
        # Our own pid, which is live by definition: this is the shape of
        # a second burl on this machine publishing into the same
        # directory right now, and deleting it would be the bug the
        # sweep exists to avoid rather than the leak it exists to fix.
        live = Burl::Database.publish_temp_path(
          File.join(directory, "notes.burl"), pid: Process.pid)
        File.write(live, "a live writer's partial output")

        with_test_db do |db|
          db.publish_copy_to(File.join(directory, "notes.burl"))
        end

        File.exists?(live).should be_true
      end
    end

    it "leaves another device's leftover alone however dead its pid is" do
      with_publish_directory do |directory|
        target = File.join(directory, "notes.burl")
        foreign = with_device_id("a-device-on-another-machine") do
          Burl::Database.publish_temp_path(target, pid: dead_pid)
        end
        mine = Burl::Database.publish_temp_path(target, pid: dead_pid)

        # Without this the example could pass with no device tag in the
        # name at all: it asserts that the two fixtures really are
        # distinguishable before asking the sweep to distinguish them.
        File.basename(foreign).should_not eq(File.basename(mine))

        File.write(foreign, "another machine's partial output")
        File.write(mine, "ours, and its writer is gone")

        with_test_db { |db| db.publish_copy_to(target) }

        # Ours goes, theirs stays. The pid is identical and dead in both
        # names, so the tag is the only thing that can be deciding it.
        File.exists?(mine).should be_false
        File.exists?(foreign).should be_true
      end
    end

    it "names the temporary after the device, re-reading it every call" do
      with_publish_directory do |directory|
        target = File.join(directory, "notes.burl")
        a = with_device_id("device-a") { Burl::Database.publish_temp_path(target) }
        b = with_device_id("device-b") { Burl::Database.publish_temp_path(target) }
        again = with_device_id("device-a") { Burl::Database.publish_temp_path(target) }

        tag = ->(name : String) { File.basename(name).split('-')[1] }
        tag.call(a).should_not eq(tag.call(b))
        tag.call(a).should eq(tag.call(again))

        # `device-a` is not hex, and that is the point: `BURL_DEVICE_ID`
        # is returned verbatim by `DeviceId.current` so a spec can
        # simulate two machines, which is exactly why this is hashed
        # before it goes anywhere near a filename. A scheme that assumed
        # 32 hex characters would put an arbitrary string — a `/`
        # included — into a path.
        tag.call(a).should match(/\A[0-9a-f]{12}\z/)
      end
    end
  end

  # ADR-0034, ticket #323. The sibling `#publish_copy_to` has, minus the
  # lineage -- which is the decision, not an omission, and the third
  # example is the one that holds it.
  describe "#publish_snapshot_to" do
    it "writes a complete polyglot, not a bare SQLite file" do
      with_test_db do |db|
        with_scratch_path do |snapshot|
          Burl::Notes.new(db.db).create(nil, "Served")
          db.save
          db.publish_snapshot_to(snapshot).should eq(snapshot)
          tail_entry_names(snapshot).should contain("README.txt")
        end
      end
    end

    it "carries committed WAL content with no checkpoint, so it cannot be short" do
      # This is the claim #323 doubted, and it is the reason
      # `CheckpointBusy` is not this feature's signal. `VACUUM INTO`
      # reads through a read transaction on the live connection, so a
      # note committed but not yet saved is *in* the snapshot -- while
      # the live file on disk still does not have it.
      with_test_db do |db|
        with_scratch_path do |snapshot|
          db.save
          Burl::Notes.new(db.db).create(nil, "Committed, never saved")

          # The premise, asserted rather than assumed: the WAL really is
          # holding that commit at the moment the snapshot is taken.
          db.unflushed?.should be_true

          db.publish_snapshot_to(snapshot)
          fetched = Burl::Database.open(snapshot)
          begin
            fetched.db.scalar(
              "SELECT count(*) FROM notes WHERE title = 'Committed, never saved'")
              .as(Int64).should eq(1)
          ensure
            fetched.close
          end
        end
      end
    end

    it "mints no lineage: no published_copies row and no fork pin" do
      # `#publish_copy_to` writes a row here and pins `fork:<copy_id>` in
      # `merkle_roots`, and a pin is a GC root -- held through every
      # `#compact!` until `#forget_copy!`. Serving over a network through
      # that verb would make an authenticated request a durable write to
      # somebody else's database with unbounded retention.
      with_test_db do |db|
        with_scratch_path do |snapshot|
          Burl::Notes.new(db.db).create(nil, "Served")
          db.save
          before = db.merkle.roots.map(&.name)

          db.publish_snapshot_to(snapshot)

          db.published_copies.should be_empty
          db.merkle.roots.map(&.name).should eq(before)
          db.db.scalar("SELECT count(*) FROM published_copies").as(Int64).should eq(0)
        end
      end
    end

    it "shares every root with its source, which is what makes it drainable" do
      # ADR-0034 SS2: two `.burl` files are reintegrable iff their
      # `merkle_roots` sets intersect on a non-trivial tree. A snapshot
      # is a `VACUUM INTO`, so the intersection is not merely non-empty
      # -- it is total at the moment the snapshot is taken.
      with_test_db do |db|
        with_scratch_path do |snapshot|
          notes = Burl::Notes.new(db.db)
          root = notes.create(nil, "Root")
          3.times { |i| notes.create(root.id, "Child #{i}") }
          db.save
          db.publish_snapshot_to(snapshot)

          fetched = Burl::Database.open(snapshot)
          begin
            mine = db.merkle.roots.map(&.hash).to_set
            theirs = fetched.merkle.roots.map(&.hash)
            theirs.should_not be_empty
            theirs.count { |hash| mine.includes?(hash) }.should eq(theirs.size)
            fetched.merkle.root_hash.should eq(db.merkle.root_hash)
          ensure
            fetched.close
          end
        end
      end
    end

    it "still lets its stamping sibling stamp" do
      # The two verbs share one temporary-then-rename writer now, and a
      # refactor that quietly dropped the stamp from `#publish_copy_to`
      # would break reintegration's fast path with every other spec
      # green.
      with_test_db do |db|
        with_scratch_path do |copy|
          Burl::Notes.new(db.db).create(nil, "Served")
          db.save
          copy_id = db.publish_copy_to(copy)

          db.published_copies.map(&.copy_id).should contain(copy_id)
          db.merkle.roots.map(&.name).should contain("fork:#{copy_id}")
        end
      end
    end

    it "refuses to publish onto the live database" do
      with_test_db do |db|
        expect_raises(ArgumentError, /is this database/) { db.publish_snapshot_to(db.path) }
      end
    end

    # Another name for the same file is the same file. The symlinked
    # directory is the case that does damage: its path shares no text
    # with `db.path`, and the rename lands in the notebook's real
    # directory, so the live connection is left on an unlinked inode.
    # A symlinked or hard-linked file only replaces that name, but that
    # name opened the notebook a moment ago, and afterwards it opens a
    # copy that has split from it.
    it "refuses to publish onto the live database through a symlink, a symlinked directory or a hard link" do
      with_test_db do |db|
        with_scratch_path("") do |dir|
          Dir.mkdir(dir)
          File.symlink(db.path, File.join(dir, "file-link.burl"))
          File.symlink(File.dirname(db.path), File.join(dir, "dir-link"))
          File.link(db.path, File.join(dir, "hard-link.burl"))
          inode = Burl::Database.inode_of(db.path)

          {File.join(dir, "file-link.burl"),
           File.join(dir, "dir-link", File.basename(db.path)),
           File.join(dir, "hard-link.burl")}.each do |alias_path|
            expect_raises(ArgumentError, /is this database/) { db.publish_snapshot_to(alias_path) }
            expect_raises(ArgumentError, /is this database/) { db.publish_copy_to(alias_path) }
            expect_raises(ArgumentError, /is this database/) { db.publish_stripped_snapshot_to(alias_path) }
          end
          Burl::Database.inode_of(db.path).should eq(inode)
        end
      end
    end

    # The same trap with a different victim: a second notebook this
    # process holds is left on an unlinked inode exactly as this one
    # would be.
    it "refuses to publish onto another notebook this process holds open" do
      with_test_db do |db|
        with_test_db do |other|
          expect_raises(ArgumentError, /is open in this process/) { db.publish_snapshot_to(other.path) }
        end
      end
    end
  end

  describe "#save" do
    it "rewrites nothing when the database has not changed since the last save" do
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Only note")
        db.save

        bytes = File.read(db.path)
        modified = File.info(db.path).modification_time
        sleep 10.milliseconds
        db.save

        # Every rewrite is another window for an outside reader to fall
        # into, so a save with nothing to say must not take one. This can
        # only hold because `#tail_timestamp` derives the tail's dates
        # from the notes rather than the clock — with a wall-clock
        # timestamp the bytes differed on every call.
        File.read(db.path).should eq(bytes)
        File.info(db.path).modification_time.should eq(modified)
      end
    end

    it "still rewrites when a note changed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Before")
        db.save

        notes.rename(note.id, "After")
        db.save
        tail_entry_names(db.path).should contain("notes/#{note.id}-After.md")
      end
    end

    it "does not skip a save whose only change the tail cannot see" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Holds a file")
        db.save

        # An attachment changes no tail bytes and no page the tail is
        # compared against, so a "has the tail changed?" test on its own
        # would skip this save and leave the committed blob in the WAL —
        # breaking ADR-0015's promise that the `.burl` alone is complete
        # the moment a save returns. Asserted the only way that means
        # anything: against a copy of the file *without* its sidecars.
        Burl::Attachments.new(db.db).add(note.id, "blob.bin", Bytes.new(4096, 9_u8))
        db.save

        with_scratch_path do |alone|
          File.copy(db.path, alone)
          copy = Burl::Database.open(alone)
          begin
            copy.db.scalar("SELECT COUNT(*) FROM sqlar").as(Int64).should eq(1)
          ensure
            copy.close
          end
        end
      end
    end

    it "dates the tail from the notes, not from the clock" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Dated")
        db.save

        updated = db.db.scalar("SELECT updated_at FROM notes WHERE id = ?", note.id).as(String)
        newest = Time.parse_rfc3339(updated)

        Compress::Zip::File.open(IO::Memory.new(tail_bytes(db))) do |zip|
          entry = zip.entries.find { |e| e.filename.includes?("Dated") }.not_nil!
          # DOS timestamps have two-second resolution, which is the whole
          # of the slack here.
          (entry.time - newest).abs.should be <= 2.seconds
        end
      end
    end
  end
end

# The ZIP half of a `.burl`, sliced at the offset its SQLite header
# declares — see `polyglot_verdict` for why it cannot be handed to
# Crystal's reader whole.
private def tail_bytes(db : Burl::Database) : Bytes
  true_size = db.db.scalar("PRAGMA page_count").as(Int64) *
              db.db.scalar("PRAGMA page_size").as(Int64)
  File.read(db.path).to_slice[true_size..]
end
