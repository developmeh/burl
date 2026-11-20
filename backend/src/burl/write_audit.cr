require "db"
require "sqlite3"
require "./connection_setup"

# `sqlite3_update_hook` fires once per row a statement inserts, updates
# or deletes, at the moment it happens, on the connection it happens on;
# `sqlite3_get_autocommit` answers whether that connection has an
# explicit transaction open. Neither is bound by the shard, and the
# `lib` is reopened rather than declared afresh for the reason
# `write_transaction.cr` gives: `SQLite3` stays the type the shard's own
# bindings use.
lib LibSQLite3
  alias UpdateHook = (Void*, Int32, UInt8*, UInt8*, Int64 -> Void)

  fun get_autocommit = sqlite3_get_autocommit(db : SQLite3) : Int32
  fun update_hook = sqlite3_update_hook(db : SQLite3, cb : UpdateHook, arg : Void*) : Void*
end

module Burl
  # Asks SQLite, at the instant of every row write, whether that write is
  # inside a transaction burl opened -- the rule #315/#316/#317/#319/#320
  # each re-established by hand, made into something that fails
  # (ticket #322).
  #
  # ## Why not a grep
  #
  # #322 proposed a grep-based guard over `backend/src/burl/*.cr` and
  # called it crude. It is worse than crude: it cannot see the property.
  #
  # A grep must decide two things from the source text, and gets both
  # wrong here.
  #
  # **Which calls are writes.** `exec` is not the answer: `Merkle#gc!`,
  # `#prune_history!` and `#prune_checkpoints!` write through `exec`, and
  # so do `PRAGMA journal_mode=WAL` and `VACUUM`, which are not the
  # target and cannot be inside a transaction at all. Nor is `exec` the
  # whole list -- `Attachments#add_sqlar` writes through **`query_one`**,
  # an `INSERT ... RETURNING` whose result set is the row it just wrote,
  # and a grep for `.exec` never sees it. That call site is real: it was
  # outside a window, #322's own count of twenty-one missed it, and it is
  # the shape a `.scalar(INSERT ... RETURNING)` in `#add_chunked` already
  # uses one method away.
  #
  # **Which receivers are inside a window.** The convention #317 left is
  # "write on the yielded connection, never on `@db`" -- and `Merkle`
  # does not follow it and should not. `Merkle#transactional` rebinds
  # `@db` to the window's connection for the duration, because a path
  # rehash reaches nine private methods and threading a session argument
  # through all of them would be a worse class than the one being fixed.
  # So every write in `#recompute!`, `#store`, `#store_edges`,
  # `#store_leaves`, `#publish_root!`, `#checkpoint!` and `#rebuild!`
  # reads as a bare `@db.exec` and every one of them is correctly inside
  # a transaction. A grep would flag seven correct writes in the one file
  # that carries the most, which means an exemption for `merkle.cr` --
  # and #205's finding is what happens to an exemption: it is the thing
  # the next file inherits by being copied.
  #
  # ## What this asks instead
  #
  # `sqlite3_update_hook` fires per *row written*, so reads are not a
  # category it has: a `SELECT`, a `PRAGMA`, a `scalar` over a CTE
  # produce nothing at all to classify. Measured on this tree, a
  # `SELECT COUNT(*)` and a `PRAGMA user_version` fire the hook zero
  # times, and `Dictionary#learn` fires it once. That is the
  # write/read distinction #322 asked for, decided by SQLite rather than
  # by a regex over SQL text.
  #
  # The verdict is `sqlite3_get_autocommit`: non-zero means the
  # connection has no explicit transaction, so the row just written was
  # its own implicit one -- a bare write, with the refusal raised as a
  # raw `SQLite3::Exception` and a statement left active on a pooled
  # connection if it had met contention. `Burl::Migrate`'s own
  # `BEGIN IMMEDIATE` passes for the same reason `WriteTransaction`'s
  # does, which is right: it is a window, it just is not this one.
  #
  # ## The one thing autocommit alone gets wrong
  #
  # `notes_fts`'s shadow tables. FTS5 defers part of its index work to
  # the commit, and the rows it writes to `notes_fts_data` there arrive
  # with `sqlite3_get_autocommit` already back to 1 -- measured, three
  # such rows out of twenty-two on one `Notes#create` whose every
  # statement was inside a window.
  #
  # Excluding the shadow tables by name would work and is exactly the
  # exemption argued against above. So the window is tracked instead:
  # `WriteTransaction` says which connections are between their `BEGIN`
  # and their release, and a row written on one of those is inside a
  # window whatever SQLite's autocommit flag has already been reset to.
  # That is not a special case for FTS -- it is the honest reading of
  # "inside a window burl opened", and it happens to be the reading FTS
  # needs.
  #
  # ## Off unless asked, and asked in two steps
  #
  # `.enabled = true` (or `BURL_WRITE_AUDIT=1`) installs the hook;
  # nothing installs it in production, so production pays nothing at
  # all. `.watching { }` is what records, and the split is measured
  # rather than tidy -- see `.watching`.
  #
  # A violation is recorded rather than raised. Raising out of a SQLite
  # callback would unwind a Crystal exception through C frames that are
  # mid-statement, which is a worse bug than the one being reported. The
  # caller of `.watching` reads the list it answers with instead.
  #
  # ## What this does not claim
  #
  # **`backend/` does not satisfy the rule yet, and this measured it.**
  # Armed over the whole backend suite, sixteen call sites in eight
  # source files wrote outside a window when #322 shipped.
  #
  # #347 has closed four of those -- `Database#publish_copy_to` and
  # `#save_copy_to` (one site between them, `#stamp_fork!`'s pair),
  # `#forget_copy!`, and `Shaders#delete` -- and two more this list
  # never had. `Shaders#create` and `#set_source` are `RETURNING` writes
  # read back with `query_one`, so the search that produced the sixteen
  # walked past them exactly as an earlier one had walked past
  # `Attachments#add_sqlar`; the hook sees them, a grep does not.
  # Measured on the paths `write_audit_spec.cr` now names: **seven
  # violations before, none after.**
  #
  # What is left is ticket #341 -- `.apply_schema_to`, `Import.report_on`
  # and `#record_consumption_on_copy`, `Conflicts#resolve!`, and four in
  # `mcp/tools.cr`. Several want an argument
  # rather than a wrapper -- `.apply_schema_to` writes to a database no
  # second process can have opened yet, and `Import.report_on` writes to
  # a mirror it made for itself with `VACUUM INTO`. So this ships as an
  # assertion a spec points at named paths, not as a suite-wide gate,
  # and the gate is one ticket of decisions away rather than one line of
  # code away. `write_audit_spec.cr` says which paths are asserted, and
  # `.watching`'s block is the only thing that says it -- there is no
  # allowlist, on #205's reasoning.
  module WriteAudit
    # A violation, named by the frame that issued the write rather than
    # by the twenty frames of SQLite and crystal-db between.
    record Violation, table : String, backtrace : Array(String) do
      # The first frame inside `backend/src/burl/` that is not this
      # file, which is the line somebody has to change. Falls back to
      # the calling spec, and then to whatever is on top: a write from
      # somewhere unanticipated must still be reported, even badly.
      def site : String
        backtrace.find { |line| line.includes?("src/burl/") && !line.includes?("write_audit.cr") } ||
          backtrace.find { |line| line.includes?("spec/") } ||
          backtrace.first? || "?"
      end

      def to_s(io : IO) : Nil
        io << "wrote " << table << " outside a Burl::WriteTransaction window"
        io << "\n      at " << site
      end
    end

    @@enabled = ENV["BURL_WRITE_AUDIT"]? == "1"
    @@watching = false
    @@open = Set(UInt64).new
    @@violations = [] of Violation

    # Installs the hook on every connection opened after this. The spec
    # suite sets it; nothing else does.
    def self.enabled=(value : Bool) : Bool
      @@enabled = value
    end

    # Records violations for the duration of the block and answers them.
    #
    # **Separate from `.enabled=` because the two costs are not
    # comparable.** Armed but not watching, a row write costs the
    # callback, one `sqlite3_get_autocommit` and a boolean -- nothing
    # measurable. Watching, a *violation* additionally costs `caller`,
    # which unwinds the whole stack, and that is not a per-row price
    # anything can pay: the first measurement of this guard ran with
    # recording always on and took `concurrency_spec.cr`'s torn-read
    # poller from 40 generations to 9, failing it on time rather than on
    # anything it was testing. 22,149 of the 30,000-odd violations that
    # run recorded came from that one example, every one of them a spec
    # writing straight through `db.db.exec`.
    #
    # So the block is also the scope statement: what is inside it is
    # asserted, and there is deliberately no allowlist by which
    # something inside it can be excused.
    def self.watching(&) : Array(Violation)
      previous = @@watching
      @@watching = true
      @@violations.clear
      begin
        yield
        @@violations.dup
      ensure
        @@watching = previous
      end
    end

    # Arms every connection this pool hands out, now and later.
    #
    # crystal-db's per-connection hook (`ConnectionSetup`) is the only
    # place that sees a physical connection being built -- the pool opens
    # them lazily, so installing on whatever is checked out at open time
    # would arm one of them and miss the rest.
    def self.install(db : DB::Database) : Nil
      return unless @@enabled
      ConnectionSetup.set(db, "write-audit") { |conn| arm(conn) }
    end

    # The same, composed with a second per-connection step (Open 360's
    # `PRAGMA query_only`), and installed whether or not the audit is
    # armed -- because the second step is not optional.
    #
    # Set under the same name as `.install(db)`, so installing again with
    # another step replaces the first rather than running both. The hook
    # re-runs on the pool's *idle* connections, which is what lets
    # `Database#upgrade_if_free!` flip them in place (`ConnectionSetup`).
    def self.install(db : DB::Database, &step : DB::Connection -> Nil) : Nil
      armed = @@enabled
      ConnectionSetup.set(db, "write-audit") do |conn|
        arm(conn) if armed
        step.call(conn)
        nil
      end
    end

    private def self.arm(conn : DB::Connection) : Nil
      return unless conn.is_a?(SQLite3::Connection)
      handle = conn.to_unsafe
      # The handle is its own callback argument: the hook is told which
      # table and which row and *not* which connection, and the verdict
      # needs the connection.
      LibSQLite3.update_hook(handle, HOOK, handle.as(Void*))
    end

    # No closure, because a Crystal proc is only a C function pointer
    # when it captures nothing; everything it needs is on the module.
    HOOK = ->(arg : Void*, _op : Int32, _dbname : UInt8*, table : UInt8*, rowid : Int64) do
      if Burl::WriteAudit.watching?
        handle = arg.as(LibSQLite3::SQLite3)
        unless LibSQLite3.get_autocommit(handle).zero? || Burl::WriteAudit.open?(handle)
          Burl::WriteAudit.record(String.new(table), caller)
        end
      end
      Burl::WriteAudit.collect(String.new(table), rowid) if Burl::WriteAudit.collecting?
      nil
    end

    def self.watching? : Bool
      @@watching
    end

    @@written : Hash(String, Set(Int64))? = nil

    # Every row written while the block runs, by table: the rowids the hook
    # saw inserted, updated or deleted, inside a transaction or out, from
    # statements and triggers alike, on any armed connection. For a spec
    # that asserts which rows a write touched: tree_flush_spec.cr holds a
    # body flush to its own note's row in `notes` this way (plan 1509). It
    # needs the hook armed (`.enabled=` before the database opens). An
    # unarmed database collects nothing, so a spec asserting an absence
    # also asserts a presence (the note's own row).
    def self.rows_written(&) : Hash(String, Set(Int64))
      previous = @@written
      written = {} of String => Set(Int64)
      @@written = written
      begin
        yield
        written
      ensure
        @@written = previous
      end
    end

    def self.collecting? : Bool
      !@@written.nil?
    end

    def self.collect(table : String, rowid : Int64) : Nil
      @@written.try { |written| (written[table] ||= Set(Int64).new) << rowid }
    end

    def self.open?(handle : LibSQLite3::SQLite3) : Bool
      @@open.includes?(handle.address)
    end

    def self.record(table : String, backtrace : Array(String)) : Nil
      @@violations << Violation.new(table, backtrace)
    end

    # `WriteTransaction` calls these around the window it owns. Keyed by
    # handle address rather than by object identity so the hook, which
    # has only the C pointer, can ask the same question.
    def self.enter(conn : DB::Connection) : Nil
      return unless @@enabled
      @@open << conn.as(SQLite3::Connection).to_unsafe.address if conn.is_a?(SQLite3::Connection)
    end

    def self.leave(conn : DB::Connection) : Nil
      return unless @@enabled
      @@open.delete(conn.as(SQLite3::Connection).to_unsafe.address) if conn.is_a?(SQLite3::Connection)
    end
  end
end
