require "./spec_helper"

# A `Burl::Database` keeps SQLite's SHARED lock on its `.burl` for as long
# as it is open, through every `#save` and `#compact!`.
#
# Without it, a connection in another process can take the file
# exclusively when it closes, decide it is the last connection, checkpoint,
# and unlink `-wal` and `-shm`. Every connection still open is then left on
# sidecars nobody else can see: its `PRAGMA data_version` stops moving, so
# burl-ui stops adopting other writers. Its own commits land in a WAL only
# it can read, and its next checkpoint copies them over pages the other
# process has reused since, leaving two b-trees claiming one page
# (`SQLITE_CORRUPT`). That corrupted the project's own notebook on
# 2026-10-16, during a burl-mcp restart round (plan 285, lane-cliadopt).
#
# The lock goes because POSIX record locks belong to the process, and
# closing *any* descriptor of a file releases all of them. A save that
# opens the `.burl` a second time and closes that descriptor drops
# SQLite's lock with it, and SQLite's own bookkeeping still says it is
# held.
#
# These examples assert the lock itself rather than the unlinked sidecars.
# Whether a closing peer actually deletes them depends on its SQLite
# version and on timing. Measured 2026-10-16 against a lockless burl-ui:
# the sqlite3 3.50.4 CLI deleted them 2 runs of 2, a 3.53.3 CLI 0 of 1,
# and a one-shot burl-mcp linking 3.53.3 2 of 2 with tracing on and 0 of
# 3 without it or under strace. An example built on the deletion passed
# against the broken code.

{% if flag?(:darwin) %}
  SPEC_F_GETLK = 7
  SPEC_F_WRLCK = 3
{% else %}
  SPEC_F_GETLK = 5
  SPEC_F_WRLCK = 1
{% end %}
SPEC_F_UNLCK = 2

# SQLite's SHARED region on the main database file: the 510 bytes after
# `PENDING_BYTE` (0x40000000) and `RESERVED_BYTE`.
SHARED_FIRST = 0x40000002_i64
SHARED_SIZE  =        510_i64

# The probe: this spec binary run again with `BURL_SPEC_LOCK_PROBE` set,
# which asks the kernel who would block a write lock on the SHARED region
# and prints that pid, or 0 when nobody holds it, before the spec runner
# starts.
#
# It has to be another process. `F_GETLK` never reports the asking
# process's own locks, and a forked child inherits SQLite's in-process
# lock table, which keeps saying the parent holds SHARED whatever the
# kernel says.
if probe_path = ENV["BURL_SPEC_LOCK_PROBE"]?
  File.open(probe_path) do |file|
    lock = LibC::Flock.new
    lock.l_type = SPEC_F_WRLCK.to_i16
    lock.l_whence = IO::Seek::Set.value.to_i16
    lock.l_start = SHARED_FIRST
    lock.l_len = SHARED_SIZE
    LibC._exit(3) unless LibC.fcntl(file.fd, SPEC_F_GETLK, pointerof(lock)).zero?
    STDOUT.print(lock.l_type == SPEC_F_UNLCK ? 0 : lock.l_pid)
    STDOUT.flush
  end
  LibC._exit(0)
end

private def shared_lock_holder(path : String) : Int64
  output = IO::Memory.new
  status = Process.run(Process.executable_path.not_nil!,
    env: {"BURL_SPEC_LOCK_PROBE" => path}, output: output, error: Process::Redirect::Inherit)
  status.success?.should be_true
  output.to_s.to_i64
end

describe "Burl::Database and SQLite's SHARED lock" do
  it "still holds it after #save" do
    with_test_db do |db|
      db.save
      shared_lock_holder(db.path).should eq(Process.pid)
    end
  end

  it "still holds it after #compact!" do
    with_test_db do |db|
      db.compact!
      shared_lock_holder(db.path).should eq(Process.pid)
    end
  end

  # File > Open and a forwarded `burl://open/` link ask `.database_file?`
  # about a path while the app holds it, and that path can be the open
  # notebook (`App#receive_os_open!`).
  it "still holds it after .database_file? is asked about the open file" do
    with_test_db do |db|
      Burl::Database.database_file?(db.path).should be_true
      shared_lock_holder(db.path).should eq(Process.pid)
    end
  end

  # Attaching a file reads it through a descriptor of its own, so the open
  # notebook cannot be attached to itself.
  it "still holds it when the open file is offered as an attachment, which is refused" do
    with_test_db do |db|
      id = Burl::Notes.new(db.db).create(nil, "Host").id
      expect_raises(Burl::Attachments::OpenNotebookError) do
        Burl::Attachments.new(db.db).add_file(id, db.path, link_threshold_mb: 64)
      end
      shared_lock_holder(db.path).should eq(Process.pid)
    end
  end

  # An import copies its source with a descriptor of its own, so the open
  # notebook is refused as a source by what it is, not by how it was
  # named: a symlink to it is still this database.
  it "still holds it when a symlink to the open file is offered as an import source, which is refused" do
    with_test_db do |db|
      link = "#{db.path}.link.burl"
      File.symlink(db.path, link)
      begin
        expect_raises(Burl::Import::Refused, /is this database, not a copy of it/) do
          db.import_report(link)
        end
        shared_lock_holder(db.path).should eq(Process.pid)
      ensure
        File.delete(link)
      end
    end
  end

  # `App#open_database!` on the path already open opens a second handle
  # and then closes the first. SQLite keeps the lock across that, because
  # it defers closing a descriptor while another connection in the
  # process still holds a lock on the file. This needs nothing from burl:
  # it is why `App#open_database!` has no same-path guard.
  it "still holds it after a second handle opens and the first closes" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      first = Burl::Database.open(path)
      second = Burl::Database.open(path)
      begin
        first.close
        shared_lock_holder(path).should eq(Process.pid)
      ensure
        second.close
      end
    end
  end

  # ...and the held-file count follows the handle still open, not the one
  # that closed.
  it "still holds it after .database_file?, once the first of two handles has closed" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      first = Burl::Database.open(path)
      second = Burl::Database.open(path)
      begin
        first.close
        Burl::Database.database_file?(path).should be_true
        shared_lock_holder(path).should eq(Process.pid)
      ensure
        second.close
      end
    end
  end

  # A handle whose open raised is closed before the error leaves `.open`,
  # so the file is not counted as held for the rest of the process.
  it "does not count a file as held when opening it raised" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
        raw.exec "DROP TABLE notes"
        raw.exec "PRAGMA user_version = 1"
      end
      expect_raises(SQLite3::Exception, /no such table: notes/) { Burl::Database.open(path) }
      Burl::Database.held_by_this_process?(path).should be_false
    end
  end

  # A pool closed behind `#close`'s back has let go of the file, so the
  # same file is no longer counted as held: its inode is free to be reused
  # by a file that is not a notebook.
  it "does not count a file as held once its pool closed without #close" do
    with_test_db do |db|
      db.db.close
      Burl::Database.held_by_this_process?(db.path).should be_false
    end
  end

  # crystal-db opens every new connection by path. Once a sync tool had
  # renamed another file over the notebook, the pool's next connection
  # landed on the replacement while the registry still named the inode
  # the pool was opened on. When the first connection closed, that inode
  # was freed, the pool still counted a connection open, and the next file
  # created could be given the freed inode: `.database_file?` then called
  # a plain text file a notebook (plan 285 backlog, measured by burl-ff
  # 2026-10-17; shipped in v1.65.1). The pool now refuses a connection on
  # the replacement, so its connection stays on the original and the
  # inode cannot be freed while the key is counted. The key goes with the
  # final save, on the first `#replaced?`.
  #
  # Asked by device and inode (`.held_key?`), which is what a path lookup
  # of a file given that inode reduces to.
  it "counts the original as held while its connection is open, after the path was replaced" do
    {% unless flag?(:linux) %}
      pending!("reads /proc/self/fd, which only Linux has")
    {% end %}
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::Database.held_key?(Burl::Database.file_key(path).not_nil!).should be_true
        original = replace_and_refuse_a_new_connection(db)
        Burl::Database.held_key?(original).should be_true
        db.replaced?.should be_true
        Burl::Database.held_key?(original).should be_false
      ensure
        db.close
      end
    end
  end

  # The probe's two controls. A plain connection that has read a WAL file
  # holds the lock until it closes: the probe can see a holder. Nothing
  # open: the probe reports nobody.
  it "is seen by the probe on a plain SQLite connection, and not once it closes" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}?max_pool_size=1") do |plain|
        plain.scalar("SELECT count(*) FROM notes")
        shared_lock_holder(path).should eq(Process.pid)
      end
      shared_lock_holder(path).should eq(0)
    end
  end
end
