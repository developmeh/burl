module Burl
  # **Who holds a notebook's write lock**, for the footer's count while
  # changes wait (plan 2623 slice 3, REVIEW 2684 item 1, frames q2-2 and
  # q2-3: "2 changes waiting for burl-mcp", or "another program").
  #
  # The lock is SQLite's WAL write lock: a POSIX lock on byte 120 of the
  # notebook's `-shm` file (`WALINDEX_LOCK_OFFSET`, write lock 0, in
  # `sqlite3.c`). Linux lists every POSIX lock in `/proc/locks`, with the
  # holder's pid and the file's device and inode, so the holder is the pid
  # of the WRITE lock over that byte of that file.
  #
  # **It names only programs burl knows, by the name the process gives**
  # (its `comm`): burl-mcp, burl-backend's router, and a burl window this
  # user runs (REVIEW 2768 item 3), by its real uid in `status`; another
  # user's window is not named. Anything else is
  # nil, which the footer says as "another program", so neither a program
  # name nor any part of a command line it was started with reaches the
  # footer. The one argument read is burl-backend's first, to tell the
  # router from a one-off command, and it is compared, never shown.
  #
  # **Every failure is nil, never an error**: a system with no
  # `/proc/locks` (a Mac, Android, a sandbox), one that cannot be read, a
  # notebook with no `-shm`, or a lock list that names nothing for it.
  module LockHolder
    PROC = "/proc"
    # The byte of `-shm` SQLite's WAL write lock covers.
    WRITE_LOCK_BYTE = 120_i64
    ROUTER          = "the router"
    OTHER_WINDOW    = "your other burl window"
    # The names a burl window gives: `burl-ui`, and nix's wrapper,
    # `.burl-ui-wrapped`, which `comm` cuts to 15 characters.
    WINDOWS = {"burl-ui", ".burl-ui-wrappe"}

    # The `-shm` file as `/proc/locks` names it: `MAJOR:MINOR:INODE`, the
    # device numbers in hex.
    record Shm, major : UInt32, minor : UInt32, inode : UInt64

    # The program the render harness's in-process holder stands in for
    # (`Burl::UI::HoldLock`'s `as:`), named when the holder's pid is this
    # process's own. Nil everywhere but a render scenario.
    class_property stands_in_for : String? = nil

    # The name of the program holding `db_path`'s write lock, or nil.
    def self.name_of(db_path : String, proc_root : String = PROC) : String?
      pid = pid_of(db_path, proc_root) || return
      name_of_pid(pid, proc_root)
    end

    # The pid holding `db_path`'s write lock, or nil.
    def self.pid_of(db_path : String, proc_root : String = PROC) : Int32?
      shm = shm_of("#{db_path}-shm") || return
      locks_pid(File.read(File.join(proc_root, "locks")), shm)
    rescue File::Error | IO::Error
      nil
    end

    # The pid of the POSIX WRITE lock over `WRITE_LOCK_BYTE` of `shm` in
    # `/proc/locks`'s text, or nil. A line reads
    # `ID: POSIX  ADVISORY  WRITE PID MAJ:MIN:INODE START END`; a waiter
    # is listed as `ID: -> POSIX ...` and holds nothing, and an
    # open-file-description lock (`OFDLCK`) has no pid.
    def self.locks_pid(text : String, shm : Shm) : Int32?
      file = "#{hex(shm.major)}:#{hex(shm.minor)}:#{shm.inode}"
      text.each_line do |line|
        fields = line.split
        next unless fields.size == 8 && fields[1] == "POSIX" && fields[3] == "WRITE" && fields[5] == file
        next unless covers?(fields[6], fields[7])
        pid = fields[4].to_i?
        return pid if pid && pid > 0
      end
      nil
    end

    # A program burl knows, by its `comm` and, for burl-backend, its first
    # argument, and for a burl window, whether this user runs it; nil for
    # every other.
    def self.name(comm : String, first_argument : String?, own : Bool = false) : String?
      case comm
      when "burl-mcp"     then "burl-mcp"
      when "burl-backend" then first_argument == "router" ? ROUTER : nil
      when .in?(WINDOWS)  then own ? OTHER_WINDOW : nil
      end
    end

    # `pid`'s name, read from `proc_root`, or nil.
    def self.name_of_pid(pid : Int32, proc_root : String = PROC) : String?
      if pid == Process.pid && (standing_in = stands_in_for)
        return name(standing_in, nil, own: true)
      end
      comm = File.read(File.join(proc_root, pid.to_s, "comm")).chomp
      name(comm, comm == "burl-backend" ? first_argument(pid, proc_root) : nil,
        own: WINDOWS.includes?(comm) && own?(pid, proc_root))
    rescue File::Error | IO::Error
      nil
    end

    # Does this user run `pid`? Its real uid, the first of `status`'s
    # `Uid:` line, against ours.
    private def self.own?(pid : Int32, proc_root : String) : Bool
      File.each_line(File.join(proc_root, pid.to_s, "status")) do |line|
        next unless line.starts_with?("Uid:")
        return line.split[1]?.try(&.to_u32?) == LibC.getuid.to_u32
      end
      false
    end

    private def self.first_argument(pid : Int32, proc_root : String) : String?
      File.read(File.join(proc_root, pid.to_s, "cmdline")).split('\0')[1]?
    end

    private def self.covers?(start : String, last : String) : Bool
      from = start.to_i64? || return false
      return from <= WRITE_LOCK_BYTE if last == "EOF"
      to = last.to_i64? || return false
      from <= WRITE_LOCK_BYTE && WRITE_LOCK_BYTE <= to
    end

    private def self.hex(number : UInt32) : String
      number.to_s(16).rjust(2, '0')
    end

    # glibc's `major` and `minor` of `st_dev`, as the kernel prints them.
    private def self.shm_of(path : String) : Shm?
      return nil unless LibC.stat(path, out stat).zero?
      dev = stat.st_dev.to_u64
      major = ((dev >> 8) & 0xfff_u64) | ((dev >> 32) & 0xfffff000_u64)
      minor = (dev & 0xff_u64) | ((dev >> 12) & 0xffffff00_u64)
      Shm.new(major.to_u32, minor.to_u32, stat.st_ino.to_u64)
    end
  end
end
