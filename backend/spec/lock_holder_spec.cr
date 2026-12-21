require "./spec_helper"

# Who holds a notebook's write lock, for the footer's count (plan 2623
# slice 3, frames q2-2 and q2-3). The lock is SQLite's WAL write lock, a
# POSIX lock on byte 120 of the `-shm` file; Linux lists it in
# `/proc/locks` with the holder's pid. The holder is named only from a
# short list of programs burl knows, by the program name the process
# gives (`comm`); anything else, or anything burl cannot read, is nil,
# which the footer says as "another program".

# A scratch directory, made.
private def lh_dir(&)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    yield dir
  end
end

# A fake `/proc` with one process in it.
# `uid`, when given, is the real uid its `status` lists.
private def lh_proc(dir : String, pid : Int32, comm : String?, cmdline : Array(String)? = nil, uid : UInt32? = nil) : Nil
  Dir.mkdir_p(File.join(dir, pid.to_s))
  uid.try { |real| File.write(File.join(dir, pid.to_s, "status"), "Name:\t#{comm}\nUmask:\t0022\nUid:\t#{real}\t#{real}\t#{real}\t#{real}\nGid:\t100\t100\t100\t100\n") }
  comm.try { |name| File.write(File.join(dir, pid.to_s, "comm"), "#{name}\n") }
  cmdline.try { |args| File.write(File.join(dir, pid.to_s, "cmdline"), args.join('\0') + '\0') }
end

describe Burl::LockHolder do
  describe ".locks_pid" do
    shm = Burl::LockHolder::Shm.new(0x103_u32, 0x02_u32, 8399062_u64)

    it "finds the pid of a POSIX write lock over byte 120 of the -shm file" do
      text = <<-LOCKS
        1: POSIX  ADVISORY  READ 3870642 103:02:3361090 128 128
        2: POSIX  ADVISORY  WRITE 4242 103:02:8399062 120 120
        3: POSIX  ADVISORY  READ 258251 103:02:8399062 128 128
        LOCKS
      Burl::LockHolder.locks_pid(text, shm).should eq(4242)
    end

    it "finds a write lock whose range covers byte 120, to EOF too" do
      Burl::LockHolder.locks_pid("7: POSIX  ADVISORY  WRITE 77 103:02:8399062 100 130\n", shm).should eq(77)
      Burl::LockHolder.locks_pid("8: POSIX  ADVISORY  WRITE 88 103:02:8399062 0 EOF\n", shm).should eq(88)
    end

    # Each a near miss of the line above, so a parse that skipped one
    # check would name a process that does not hold the lock.
    it "names nothing for a read lock, another byte, another file or another device" do
      Burl::LockHolder.locks_pid("1: POSIX  ADVISORY  READ 11 103:02:8399062 120 120\n", shm).should be_nil
      Burl::LockHolder.locks_pid("1: POSIX  ADVISORY  WRITE 11 103:02:8399062 128 128\n", shm).should be_nil
      Burl::LockHolder.locks_pid("1: POSIX  ADVISORY  WRITE 11 103:02:8399063 120 120\n", shm).should be_nil
      Burl::LockHolder.locks_pid("1: POSIX  ADVISORY  WRITE 11 103:03:8399062 120 120\n", shm).should be_nil
    end

    # A process waiting for the lock is listed under the holder with
    # `->`; an open-file-description lock has no pid (-1).
    it "names nothing for a waiter or a lock with no pid" do
      Burl::LockHolder.locks_pid("2: -> POSIX  ADVISORY  WRITE 99 103:02:8399062 120 120\n", shm).should be_nil
      Burl::LockHolder.locks_pid("2: OFDLCK ADVISORY  WRITE -1 103:02:8399062 120 120\n", shm).should be_nil
    end

    it "names nothing, and never raises, for an empty or unreadable list" do
      Burl::LockHolder.locks_pid("", shm).should be_nil
      Burl::LockHolder.locks_pid("not a lock\n1: POSIX\n\n:::: WRITE x y z\n", shm).should be_nil
    end
  end

  describe ".name" do
    it "names burl-mcp, and burl-backend's router as the router" do
      Burl::LockHolder.name("burl-mcp", nil).should eq("burl-mcp")
      Burl::LockHolder.name("burl-backend", "router").should eq("the router")
    end

    # The AC's sqlite3, and burl-backend doing anything but serving.
    it "names nothing for a program burl does not know" do
      Burl::LockHolder.name("sqlite3", nil).should be_nil
      Burl::LockHolder.name("burl-backend", "export").should be_nil
      Burl::LockHolder.name("burl-backend", nil).should be_nil
      Burl::LockHolder.name("", nil).should be_nil
    end
  end

  describe ".name_of_pid" do
    it "reads the program name a process gives, never its arguments" do
      lh_dir do |root|
        lh_proc(root, 41, "burl-mcp", ["burl-mcp", "/home/someone/secret plans.burl"])
        Burl::LockHolder.name_of_pid(41, root).should eq("burl-mcp")
        lh_proc(root, 42, "burl-backend", ["burl-backend", "router", "serve", "--token", "hunter2"])
        Burl::LockHolder.name_of_pid(42, root).should eq("the router")
      end
    end

    # The render harness's stand-in (`Burl::UI::HoldLock`'s `as:`)
    # names only this process: any other pid is read as it is.
    it "names another process by its own program name while a stand-in is set" do
      lh_dir do |root|
        lh_proc(root, 43, "sqlite3", ["sqlite3", "notes.burl"])
        Burl::LockHolder.stands_in_for = "burl-mcp"
        begin
          Burl::LockHolder.name_of_pid(43, root).should be_nil
          Burl::LockHolder.name_of_pid(Process.pid.to_i32, root).should eq("burl-mcp")
        ensure
          Burl::LockHolder.stands_in_for = nil
        end
      end
    end

    # REVIEW 2768 item 3 (frame h1): a burl window run by this user, by
    # either name it gives: `burl-ui`, or nix's wrapper, `comm` cut to 15
    # characters.
    it "names a burl window this user runs as your other burl window" do
      lh_dir do |root|
        me = LibC.getuid.to_u32
        lh_proc(root, 46, "burl-ui", ["burl-ui", "/home/someone/secret plans.burl"], uid: me)
        Burl::LockHolder.name_of_pid(46, root).should eq("your other burl window")
        lh_proc(root, 47, ".burl-ui-wrappe", ["/nix/store/x/bin/.burl-ui-wrapped"], uid: me)
        Burl::LockHolder.name_of_pid(47, root).should eq("your other burl window")
      end
    end

    # Another user's window still reads as "another program".
    it "names nothing for another user's burl window, or a window whose user cannot be read" do
      lh_dir do |root|
        lh_proc(root, 48, "burl-ui", ["burl-ui"], uid: LibC.getuid.to_u32 &+ 1)
        Burl::LockHolder.name_of_pid(48, root).should be_nil
        lh_proc(root, 49, ".burl-ui-wrappe", ["burl-ui"])
        Burl::LockHolder.name_of_pid(49, root).should be_nil
      end
    end

    it "names nothing for an unknown program, a gone process or an unreadable one" do
      lh_dir do |root|
        lh_proc(root, 43, "sqlite3", ["sqlite3", "notes.burl"])
        Burl::LockHolder.name_of_pid(43, root).should be_nil
        Burl::LockHolder.name_of_pid(44, root).should be_nil
        lh_proc(root, 45, nil)
        Burl::LockHolder.name_of_pid(45, root).should be_nil
      end
    end
  end

  # Wherever `/proc/locks` is not there or cannot be read (a Mac,
  # Android, a sandbox), or names nothing for this notebook, the answer
  # is nil and the footer says "another program" (q2-3); it never raises.
  describe ".name_of" do
    it "names nothing where the process list does not exist" do
      with_test_db do |db|
        holding_the_write_lock(db.path) do
          Burl::LockHolder.name_of(db.path, "/nonexistent-proc").should be_nil
          Burl::LockHolder.pid_of(db.path, "/nonexistent-proc").should be_nil
        end
      end
    end

    it "names nothing where the lock list cannot be read" do
      with_test_db do |db|
        lh_dir do |root|
          Dir.mkdir_p(File.join(root, "locks"))
          holding_the_write_lock(db.path) do
            Burl::LockHolder.name_of(db.path, root).should be_nil
          end
        end
      end
    end

    it "names nothing for a notebook with no -shm file" do
      lh_dir do |dir|
        Burl::LockHolder.name_of(File.join(dir, "none.burl")).should be_nil
      end
    end

    {% if flag?(:linux) %}
      # The real list: SQLite's own write lock, held by a connection in
      # this process, is listed under this process's pid. The control:
      # with the lock given back, no pid.
      it "finds this process holding the real write lock, and nobody once it is given back" do
        with_test_db do |db|
          holding_the_write_lock(db.path) do
            Burl::LockHolder.pid_of(db.path).should eq(Process.pid)
          end
          Burl::LockHolder.pid_of(db.path).should be_nil
        end
      end
    {% end %}
  end
end
