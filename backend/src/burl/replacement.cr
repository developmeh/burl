require "db"
require "sqlite3"

# `sqlite3_commit_hook` runs on every commit a connection makes, explicit
# or autocommit, and turns it into a rollback when it returns non-zero.
# The shard does not bind it; the `lib` is reopened for the reason
# `write_audit.cr` gives.
lib LibSQLite3
  alias CommitHook = (Void* -> Int32)

  fun commit_hook = sqlite3_commit_hook(db : SQLite3, cb : CommitHook, arg : Void*) : Void*
end

module Burl
  # Whether a pool's notebook has been replaced on disk, asked by the
  # writers that hold only the pool (plan 285, A1 on note 632).
  #
  # A pool is replaced once its path names a different file from the one
  # it opened. From then on no write may run on any of its connections:
  # SQLite names `-wal` and `-shm` after the path, so even the original
  # connection writes into the WAL the replacement's readers use
  # (`replaced_file_spec.cr`). `Database#replaced?` answers the question;
  # this module carries that answer to `WriteTransaction.open` and to the
  # commit hook, which see a `DB::Database` or a raw connection and never
  # the `Database` around it.
  #
  # It carries one more answer the same way: whether anything is at the
  # path at all (`Database#path_empty?`). A notebook moved away or deleted
  # takes no writes either, for the same reason: the WAL is the old path's.
  module Replacement
    @@checks = {} of DB::Database => Box(Bool -> Bool)
    # The path each watched pool opened, for `.empty_path`.
    @@paths = {} of DB::Database => String
    @@mutex = Mutex.new

    # The commit hook. It returns 1, refusing the commit, when the pool
    # it was installed for is replaced or nothing is at its path. It
    # must not raise: an exception cannot unwind through SQLite's C
    # frames. It asks with `false`, "do not save": a checkpoint cannot
    # run inside a commit (`Database#replaced?`).
    private HOOK = ->(arg : Void*) : Int32 do
      Box(Bool -> Bool).unbox(arg).call(false) ? 1 : 0
    end

    def self.watch(db : DB::Database, path : String, &check : Bool -> Bool) : Nil
      @@mutex.synchronize do
        @@checks[db] = Box.new(check)
        @@paths[db] = path
      end
    end

    def self.forget(db : DB::Database) : Nil
      @@mutex.synchronize do
        @@checks.delete(db)
        @@paths.delete(db)
      end
    end

    # The path of a watched pool when nothing is at it just now, else nil
    # (`Database#path_empty?`). For `WriteTransaction.open`, which sees the
    # pool and not the `Database`, and needs the path to name in its
    # refusal. One `stat`.
    def self.empty_path(db : DB::Database) : String?
      return nil unless path = @@mutex.synchronize { @@paths[db]? }
      Database.file_key(path) ? nil : path
    end

    # False for a pool nobody watches: an in-memory database has no file
    # to be replaced.
    def self.replaced?(db : DB::Database) : Bool
      check = @@mutex.synchronize { @@checks[db]? }
      check ? check.object.call(true) : false
    end

    # Installs the commit hook on one connection of `db`'s pool. This is
    # the refusal for writers that never pass through `WriteTransaction`:
    # a raw `exec`, on any connection, commits through here. Its refusal
    # reaches the caller as SQLite's `SQLITE_CONSTRAINT_COMMITHOOK`, and
    # the commit writes nothing to the WAL.
    #
    # The box stays in `@@checks` until `.forget`, which `Database#close`
    # calls after the pool is closed, so the pointer SQLite holds outlives
    # every connection that can call it.
    def self.guard(db : DB::Database, conn : DB::Connection) : Nil
      return unless conn.is_a?(SQLite3::Connection)
      return unless check = @@mutex.synchronize { @@checks[db]? }
      LibSQLite3.commit_hook(conn.to_unsafe, HOOK, check.as(Void*))
    end
  end
end
