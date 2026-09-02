require "db"
require "sqlite3"

module Burl
  # A write another writer would not let through, told apart from every
  # other SQLite error (ticket #315).
  #
  # It exists so a caller can tell "try again in a moment" from "this can
  # never work" -- `burl-mcp` turns it into an instruction the model can
  # act on rather than handing over a SQLite string. Nothing about the
  # database changed: the refusal happens at `BEGIN IMMEDIATE`, before
  # any statement of the transaction ran.
  #
  # **A subclass of `SQLite3::Exception`, and that is load-bearing rather
  # than taxonomy.** Every recovery path this codebase has -- #311's
  # guarded reads, #313's guarded writes, `App#write_to_database!`,
  # `app_conflicts.cr`, `find.cr` -- rescues `SQLite3::Exception` *by
  # name*, deliberately, so that a bare `rescue` never swallows burl's
  # own bugs. A refusal raised as a sibling type would slip past every
  # one of them and take the window, which is the exact failure #313
  # exists to have fixed. Narrowing an existing type keeps all of it
  # working and lets the one caller that wants the distinction ask for
  # it.
  #
  # No `super` call: `SQLite3::Exception`'s only initializer takes a raw
  # connection handle to read `errmsg`/`errcode` off, and there is no
  # handle here -- the fields are copied from the refusal this stands in
  # for.
  class WriteRefused < SQLite3::Exception
    def initialize(cause : SQLite3::Exception)
      @message = cause.message
      @code = cause.code
    end
  end

  # `BEGIN IMMEDIATE` around a read-modify-write, and the reason the
  # default is not good enough (ticket #315).
  #
  # ## The default takes the write lock too late
  #
  # crystal-db's `Database#transaction` issues a bare `BEGIN`, which
  # SQLite reads as `DEFERRED`: no lock at all until the first statement
  # that needs one. That is fine for a transaction that only writes, and
  # it is wrong for every transaction here, because every one of them
  # reads first and mints something from what it read -- the next
  # `blocks.ordinal`, the next `notes.sort_key`, a note's child hashes.
  #
  # Two things go wrong, and they are usually mistaken for each other.
  #
  # **The read is stale by the time the write lands.** Two `burl-mcp`
  # peers appending to one note both read "the last ordinal is `V`", both
  # compute the same next key, and the second `INSERT` dies on
  # `UNIQUE (note_id, ordinal)`. `Burl::SortKey`'s device suffix cannot
  # save them: it is derived from `BURL_DEVICE_ID`, two processes on one
  # machine share it *by design* (`Burl::DeviceId` says why), so the
  # tiebreaker that separates two machines is exactly the thing two peers
  # do not have.
  #
  # **And `busy_timeout` does not cover the upgrade.** A `DEFERRED`
  # transaction that has already read holds a WAL snapshot; if another
  # writer committed since, SQLite refuses the upgrade with
  # `SQLITE_BUSY_SNAPSHOT` **immediately and without calling the busy
  # handler**, because waiting could not help -- the snapshot is already
  # out of date. So `busy_timeout=5000` buys nothing on the path that
  # needs it most, which is why a contended run failed hundreds of times
  # in seconds rather than blocking for five of them.
  #
  # `BEGIN IMMEDIATE` fixes both at once. The write lock is taken before
  # the first read, so the read cannot be overtaken; and the busy handler
  # *does* apply to acquiring it, so the loser waits its turn instead of
  # being refused. `Burl::Migrate.run` has done this since #162, for the
  # same reason at a different layer -- this is that argument, made
  # reusable.
  #
  # ## What it costs
  #
  # Writers serialise. That is the point, and it is what SQLite does
  # anyway: WAL has exactly one writer at a time. The difference is only
  # whether the loser waits or fails.
  module WriteTransaction
    # Runs `block` inside one write transaction on one connection, and
    # yields that connection -- everything inside must use it, not the
    # pool, for the reason `Blocks#deferring` and `Notes#sync_links!`
    # both spell out: a second checkout is not in this transaction and,
    # for a `Database.in_memory` (pool pinned to one connection), would
    # not succeed at all.
    #
    # A `DB::Connection` steps aside and simply yields: the caller is
    # already inside a transaction it owns (`Burl::Migrate` is the one
    # that does this), and nesting a second `BEGIN` there is an error
    # rather than a saving.
    def self.open(session : DB::Database | DB::Connection, &)
      return yield session if session.is_a?(DB::Connection)

      conn = session.checkout
      begin
        conn.exec "BEGIN IMMEDIATE"
      rescue ex : SQLite3::Exception
        # Nothing ran, so nothing has to be undone -- but the connection
        # has to go back, and the caller has to be told this is the kind
        # of failure another attempt can win.
        conn.release
        raise WriteRefused.new(ex)
      end

      committed = false
      begin
        result = yield conn
        conn.exec "COMMIT"
        committed = true
        result
      ensure
        unless committed
          begin
            conn.exec "ROLLBACK"
          rescue
            # A rollback that cannot run leaves the transaction to be
            # undone by the connection closing, which is what SQLite
            # does with one. It must never replace the error the caller
            # is trying to report.
          end
        end
        conn.release
      end
    end
  end
end
