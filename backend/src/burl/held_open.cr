require "sqlite3"
require "db"
require "uri"
require "./database"
require "./terminal_text"

module Burl
  # **Opening a `.burl` whose write lock another process holds: read it
  # now, write it when the lock frees** (Open 360; Paul's rulings on
  # note 257, measured feasible on note 262).
  #
  # ## What it is for
  #
  # burl closes its window first and then walks and compacts headless
  # (`App#close_database!`). A relaunch during that tail used to wait on
  # the write lock `Migrate.run`'s `BEGIN IMMEDIATE` asks for -- up to
  # `BUSY_TIMEOUT_MS` with no window, and then `OpenBusy`. This opens the
  # file for reading at once, and upgrades the same pool in place when
  # the lock frees, so the note on screen stays at the same scroll.
  #
  # ## How it reads without writing
  #
  # `PRAGMA query_only=1` on every connection of the pool, composed into
  # `WriteAudit`'s hook (see `WriteAudit.install(db, &)` for why it must be
  # composed). A true `SQLITE_OPEN_READONLY` handle is stronger but is not
  # available here: crystal-sqlite3 opens every connection `READWRITE |
  # CREATE` and drops `mode=ro` from the URI (note 262), and a read-only
  # handle cannot become writable without a reopen, which is the thing
  # this exists to avoid. `query_only` is the belt: `WriteTransaction`'s
  # `HeldElsewhereRefused` and `#save`/`#compact!`'s own refusal are the
  # braces, and they are what a person's gesture actually meets.
  #
  # What the held pool skips, and why each is a write:
  #
  # - `.enter_wal_mode`. Switching a file into WAL needs an exclusive
  #   lock for an instant; under a held lock on a rollback-journal file
  #   that is #578's five-second wait. It runs at the upgrade instead.
  # - `Migrate.run`, whose first statement is `BEGIN IMMEDIATE`. Also at
  #   the upgrade.
  #
  # ## Reads stay short, and that is a constraint rather than a habit
  #
  # Note 262 measured it: a reader that HOLDS one read transaction across
  # the other burl's tail makes its final `wal_checkpoint(TRUNCATE)` wait,
  # and past about 7.7 s it fails and leaves a WAL the size of the file
  # beside it. burl-ui's reads are single statements on an autocommit
  # connection, so each is its own short transaction, and nothing here
  # opens a longer one.
  #
  # ## Why the lock is probed while the held pool is open, never before
  #
  # The probe is a raw connection that asks `BEGIN IMMEDIATE` with no busy
  # timeout and rolls back. Closing a connection that is the LAST one on a
  # WAL file checkpoints that WAL into the file -- which moves the file's
  # size under the lean tail and makes `#unflushed?` answer `false` for a
  # file whose tail is stale. So the probe only ever runs beside a pool
  # that already holds a connection, and a launch whose lock is free goes
  # through the same in-place upgrade as one that waited. That also means
  # the upgrade runs on every launch, not only on the rare one that
  # needed it.
  class Database
    # The per-connection steps, as procs so `WriteAudit.install` can
    # compose them. `query_only` is per connection, not per file, which is
    # why it cannot live anywhere but this hook.
    #
    # Through the raw handle, not `conn.exec`: crystal-db's `exec` on a
    # connection *releases it to the pool* when it is done, and this runs
    # from inside `#setup_connection`'s walk of the pool's idle list -- so
    # the ordinary call handed a connection back to the list being walked,
    # and raised. Measured, not supposed: every upgrade in
    # `held_open_spec.cr` died there.
    private QUERY_ONLY_ON  = ->(conn : DB::Connection) { set_query_only(conn, true) }
    private QUERY_ONLY_OFF = ->(conn : DB::Connection) { set_query_only(conn, false) }

    private def self.set_query_only(conn : DB::Connection, on : Bool) : Nil
      return unless conn.is_a?(SQLite3::Connection)
      handle = conn.to_unsafe
      code = LibSQLite3.exec(handle, "PRAGMA query_only = #{on ? 1 : 0}", nil, nil, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?
    end

    # Opens `path` for burl-ui's launch: writable at once when its write
    # lock is free, and otherwise read-only until it frees, with the pool
    # marked held (`SchemaKnowledge.held_elsewhere?`).
    #
    # **Falls back to `.open`'s wait when the file is behind this build.**
    # A held pool cannot migrate, and reading a schema older than the one
    # this build's queries were written against is not a read that can be
    # trusted to succeed. `user_version` is only a hint (ADR-0025), but it
    # is the hint a closing burl of this build leaves, which is the case
    # this exists for. The fallback is today's behaviour: a wait, then
    # `OpenBusy`.
    #
    # `wait_when_behind: false` is for an open a person makes from inside
    # a running burl (plan note 284, slice 4; Paul's P1 ruling): there the
    # wait freezes a window that is already on screen, so the same case
    # raises `HeldBehind` at once instead, and the caller says so.
    def self.open_or_hold(path : String, wait_when_behind : Bool = true) : Database
      database = hold(path)
      begin
        return database if database.upgrade_if_free!
      rescue ex
        # An upgrade that raised has already gone back to held, so the
        # pool is whole, but nobody will ever get it: close it rather than
        # leave its connections and its place in `.held_by_this_process?`
        # behind (plan 285's backlog, HELDRAISE; burl-p0's pass on
        # d5858cd0).
        begin
          database.close
        rescue
          # The upgrade's exception is the one worth raising, and must not
          # be replaced by this.
        end
        raise ex
      end
      return database unless database.behind_this_build?

      # The pool is not the last connection to close -- somebody holds the
      # lock -- so this close checkpoints nothing.
      database.close
      raise HeldBehind.new(path) unless wait_when_behind
      open(path)
    end

    # A file another process is writing whose schema is older than this
    # build's, refused at once rather than waited on (`.open_or_hold`'s
    # `wait_when_behind: false`). A held pool cannot migrate it, so there
    # is nothing to show until the other process lets go.
    class HeldBehind < Exception
      getter path : String

      def initialize(@path : String)
        super("#{@path} is being written by another program and is older than this burl")
      end
    end

    # The held open itself: a `query_only` pool, no WAL switch, no
    # migration, `SchemaKnowledge` asked (both of its questions are reads)
    # and the pool marked held.
    private def self.hold(path : String) : Database
      Trace.tracer.span("burl.db.open", Burl::OTel::Attributes{"burl.db.verb" => "hold"}) do |span|
        Trace::Db.identify(span, path, false)
        raise NotFoundError.new(path) unless File.exists?(path)
        # `.connect`'s parameters, and its warning about the last one.
        db = pool_on_existing(path, "foreign_keys=1" \
                                    "&busy_timeout=#{BUSY_TIMEOUT_MS}&wal_autocheckpoint=0")
        begin
          WriteAudit.install(db, &QUERY_ONLY_ON)
          SchemaKnowledge.hold!(db)
          SchemaKnowledge.remember!(db)
        rescue ex
          db.close
          ConnectionSetup.forget(db)
          raise ex
        end
        database = new(path, db)
        Trace::Db.attach(span, database)
        database
      end
    end

    # Is this pool open read-only because another process holds the write
    # lock? Per pool, so it follows a swap the way `#from_the_future?` does.
    def held? : Bool
      SchemaKnowledge.held_elsewhere?(@db)
    end

    # The SQLite message that marked this pool damaged, or nil. See
    # `DamagedRefused`: once marked, every write, save and compaction is
    # refused, and reads go on.
    def damaged : String?
      SchemaKnowledge.damaged(@db)
    end

    def damage!(reason : String) : Nil
      SchemaKnowledge.damage!(@db, reason)
    end

    # Has this file's `user_version` not yet reached this build's? See
    # `.open_or_hold` for why that decides whether waiting read-only is safe.
    def behind_this_build? : Bool
      @db.scalar("PRAGMA user_version").as(Int64) < Migrate::CURRENT_VERSION
    end

    # Becomes writable in place if the lock has freed, and says whether it
    # did. `false`, doing nothing, on a pool that is not held.
    #
    # **Probes before it asks**, so a frame never blocks on a lock that is
    # still held: `.write_lock_free?` costs about a millisecond and does not
    # wait. When it says free, this is `.open`'s sequence on the pool that
    # is already open -- `query_only` off on every connection, the WAL
    # switch, `Migrate.run`, `SchemaKnowledge` asked again, the save a
    # migration owes -- and the held mark goes last, once all of it has
    # succeeded.
    #
    # A process that takes the lock between the probe and `Migrate.run`'s
    # `BEGIN IMMEDIATE` makes that wait the ordinary busy timeout and then
    # refuse. That race is answered by going back to held and trying again
    # on a later probe, never by raising into the frame.
    #
    # **And it waits for every connection to be back in the pool.**
    # `query_only` is per connection, and `DB::Database#setup_connection`
    # re-runs its hook over the pool's IDLE connections only
    # (`Pool#each_resource` walks `@idle`). A connection checked out at the
    # moment of the upgrade would keep `query_only=1`, go back to the pool
    # later, and fail the first write it was handed with `SQLITE_READONLY`,
    # far from anything that explains it. Found by the seat (burl-a1) and
    # the coordinator reading ce79132a, before it was ever seen. So the
    # upgrade does not happen while one is out; the next probe asks again.
    # Then "every connection" and "every idle connection" are the same set,
    # by construction rather than by timing.
    #
    # No caller is known to be out at that moment today. This was first
    # argued from `Serve::Host`'s fiber mid-fetch, but serve holds no
    # connection across a socket write: an attachment is read one
    # statement per chunk (`Attachments#read_chunks`, #345), and its other
    # routes finish their query before they print. The guard stays because
    # it makes the premise true by construction rather than by that reading.
    #
    # **And not while the path names another inode** (plan 285's backlog,
    # P1). Moved away, `.write_lock_free?` cannot open the path and
    # answers "free"; replaced, it probes the stranger's lock. Either way
    # the upgrade then writes to a file the path no longer names, and
    # SQLite or the commit hook refuses it: measured, the WAL switch
    # raised `attempt to write a readonly database` and the migration's
    # COMMIT raised `constraint failed`, neither a `SQLITE_BUSY`, so the
    # probe raised into the frame. `save: false`: a probe must not run
    # `#replaced?`'s save.
    def upgrade_if_free! : Bool
      return false unless held?
      return false if path_empty? || replaced?(save: false)
      return false unless every_connection_idle?
      return false unless self.class.write_lock_free?(@path)
      self.class.upgrade_held(self)
    end

    # Are all of this pool's connections idle, none checked out and none
    # being established? `open - idle` is what is checked out.
    private def every_connection_idle? : Bool
      stats = @db.pool.stats
      stats.open_connections == stats.idle_connections && stats.in_flight_connections.zero?
    end

    # `#upgrade_if_free!`'s second half, a class method so it can reach
    # `.enter_wal_mode`, which is private to the class.
    def self.upgrade_held(database : Database) : Bool
      db = database.db
      Trace.tracer.span("burl.db.upgrade") do |span|
        # Before the migration takes the lock (`Database#saved_at`).
        taken_at = database.db_now?
        # Nil when it went back to held: a `SQLITE_BUSY`, which is a wait.
        migrated = begin
          WriteAudit.install(db, &QUERY_ONLY_OFF)
          enter_wal_mode(db)
          ran = Migrate.run(db, parent: span)
          SchemaKnowledge.remember!(db)
          ran
        rescue ex
          # Still held: back to reading, and nothing half-done to undo --
          # a refused `BEGIN IMMEDIATE` ran nothing, `Migrate.run` rolls
          # back whatever raised inside its transaction, and the WAL
          # switch is idempotent. `SchemaKnowledge.remember!` is inside
          # too: it is a read, and until `.release!` below the pool is
          # still marked held, so holding it again is still the truth.
          #
          # Every exception, not only SQLite's (plan 285's backlog,
          # HELDRAISE). `Migrate::Error` is not one, and it used to leave
          # the pool marked held with `query_only` off on every
          # connection: read-only to burl's own checks and writable to
          # SQLite. Only `SQLITE_BUSY` is a wait; anything else is
          # re-raised for the caller to report, on a pool held again.
          # The primary code is masked out, as `.write_lock_free?` masks
          # it, so the test does not depend on whether this pool's
          # connections report extended codes.
          SchemaKnowledge.hold!(db)
          WriteAudit.install(db, &QUERY_ONLY_ON)
          raise ex unless ex.is_a?(SQLite3::Exception) && (ex.code & 0xff) == SQLITE_BUSY
          nil
        end
        next false if migrated.nil?

        # From here the pool is this window's, and nothing holds it again:
        # whatever the migration wrote is committed.
        SchemaKnowledge.release!(db)
        # What the file holds as this window takes it, as `.open`
        # remembers it (plan 285's backlog, lane-heldroot). Here and not
        # at the hold: a held window cannot commit, so every root change
        # until now is the other program's, and the away keep must not
        # call those this window's edits. Before this, `#saved_root`
        # stayed nil until the first save. A migration's save below
        # remembers it again.
        database.remember_saved_root!(taken_at)
        if migrated
          database.note_migration!
          begin
            database.save
          rescue ex
            # `.open`'s reason for `CheckpointBusy`, word for word: the
            # tail refresh is opportunistic, and the migration is
            # committed. A full disk, an I/O error, a notebook moved since
            # (`WriteRefused`), or anything else are the same case here
            # (burl-p0's passes on d5858cd0 and a44c6871, R1 and E2).
            # Raised on, they held again a pool that had already migrated,
            # and the window stopped asking for good; or, raised past
            # `.release!`, they reached the window as a failure to become
            # writable on a pool that already was. Instead it is writable,
            # its tail stays stale as an autosave refused by the same
            # causes leaves it, and the next save refreshes it.
            #
            # Said once (E1), because swallowing it would hide a save that
            # fails the same way every time.
            TerminalText::ERROR.puts "burl: #{database.path} migrated, but its tail was not refreshed: #{ex.class}: #{ex.message}"
          end
        end
        true
      end
    end

    # The probe's busy timeout: it asks once and never waits.
    PROBE_BUSY_MS = 0

    # **The specs' witness for "held, answered at once"** (plan 281
    # LOADBOUNDS-2), as `WriteTransaction.last_scoped_begin` is for a
    # write: the fiber and the busy timeout of the last probe that found
    # the lock held. A spec asserts `{Fiber.current, 0}` instead of timing
    # `.open_or_hold` or `#upgrade_if_free!`, which flaked under load. It
    # records the value the probe just applied, only on the BUSY answer:
    # a value-type tuple, so nothing is allocated. Nothing reads it but
    # the specs.
    @@last_busy_probe : {Fiber, Int32}? = nil
    @@probe_lock = Mutex.new

    def self.last_busy_probe : {Fiber, Int32}?
      @@probe_lock.synchronize { @@last_busy_probe }
    end

    def self.forget_last_busy_probe! : Nil
      @@probe_lock.synchronize { @@last_busy_probe = nil }
    end

    # Is `path`'s write lock free right now? A raw connection asks
    # `BEGIN IMMEDIATE` with no busy timeout, then rolls back.
    #
    # Only `SQLITE_BUSY` answers "held". Any other failure answers "free",
    # on purpose: this is a question about contention, and a file that
    # cannot be opened or written for some other reason is `.open`'s to
    # report in its own words, not this probe's to disguise as a wait.
    #
    # See the header for why this must never be the last connection on
    # the file when it closes.
    def self.write_lock_free?(path : String) : Bool
      rc = LibSQLite3.open_v2(path, out handle, SQLite3::Flag::READWRITE, nil)
      begin
        return true unless rc == 0
        # A raw handle's busy timeout is already 0; saying so makes it a
        # value the witness below records rather than assumes.
        LibSQLite3.exec(handle, "PRAGMA busy_timeout = #{PROBE_BUSY_MS}", nil, nil, nil)
        rc = LibSQLite3.exec(handle, "BEGIN IMMEDIATE", nil, nil, nil)
        if (rc & 0xff) == SQLITE_BUSY
          @@probe_lock.synchronize { @@last_busy_probe = {Fiber.current, PROBE_BUSY_MS} }
          return false
        end
        LibSQLite3.exec(handle, "ROLLBACK", nil, nil, nil) if rc == 0
        true
      ensure
        LibSQLite3.close_v2(handle)
      end
    end
  end
end
