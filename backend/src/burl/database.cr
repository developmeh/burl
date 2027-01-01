require "sqlite3"
require "db"
require "digest/sha256"
require "uri"
require "file_utils"
require "./zip_writer"
require "./sql_export"
require "./html_export"
require "./attachments_digest"
require "./raw_export"
require "./citations"
# `Notes` only for `#export_html`'s subtree selection: tree traversal is
# a recursive CTE that ADR-0006 put in exactly one place, and a second
# copy of it here to avoid one `require` would be the wrong trade.
require "./notes"
require "./merkle"
require "./sort_twins"
require "./copies"
require "./write_transaction"
require "./existing_file_connection"
require "./main_file"
require "./connection_setup"
require "./migrate"
require "./schema_knowledge"
require "./device_id"
require "./private_temp"
# #563, ADR-0044 §1: the `burl.db.*` seams. Requiring it switches
# nothing on -- `Burl::Trace.tracer` is `Tracer.disabled` until an entry
# point says otherwise, and its `#span` yields and returns.
require "./trace_db"

# `sqlite3_db_config`, for `SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE` in
# `Database.open_reader`. The shard does not bind it; the `lib` is
# reopened rather than declared afresh, as `write_transaction.cr` does.
lib LibSQLite3
  fun db_config = sqlite3_db_config(db : SQLite3, op : Int32, ...) : Int32
end

module Burl
  # A `.burl` file, opened or freshly created (ADR-0011: SQLite database +
  # derived ZIP "lean tail"; ADR-0012: this is a library `ui/` links
  # in-process, not a service).
  class Database
    # A copy's tree is no longer in home's store, so home cannot record it.
    class CopyBaseGone < Exception
    end

    class AlreadyExistsError < Exception
      def initialize(path : String)
        super("#{path} already exists")
      end
    end

    class NotFoundError < Exception
      def initialize(path : String)
        super("#{path} does not exist")
      end
    end

    # What `.open` raises under `migrate: false` for a file that is not
    # stamped with this build's format. Nothing in it was changed.
    class OtherFormat < Exception
      getter version : Int64

      def initialize(path : String, @version : Int64)
        super("#{path} is notebook format v#{@version}, not v#{Migrate::CURRENT_VERSION}")
      end
    end

    # A save that could not drain the WAL, and therefore did not write
    # (ticket #320).
    #
    # ## What was wrong
    #
    # `#rebuild_lean_tail` ran `PRAGMA wal_checkpoint(TRUNCATE)` and threw
    # the result row away. That row is `(busy, log, checkpointed)`, and a
    # checkpoint blocked by any long-lived reader's WAL read mark comes
    # back `busy=1, checkpointed=0` having copied nothing — after which
    # the rest of the sequence sized and rewrote the file as though it
    # had, and `#save` returned success. Measured on this tree: one
    # reader holding a `BEGIN`/`SELECT` snapshot, twenty writes,
    # `busy=1 log=313 checkpointed=0`, `save: ok`, a 1.3 MB WAL, and the
    # `.burl` read entirely on its own still answering `"gen0"` where the
    # database said `"gen20"`. **ADR-0011's iron rule — a saved `.burl`
    # carries everything — was quietly false, and nothing said so.**
    #
    # ## Why raising, rather than retrying or saving anyway
    #
    # **Retrying is not an option this code gets to choose, because it
    # has already happened.** `wal_checkpoint(TRUNCATE)` runs SQLite's
    # busy handler while it waits for readers, so `busy=1` means the full
    # `BUSY_TIMEOUT_MS` has already been spent — measured at 5004 ms
    # against a 5000 ms timeout. A retry here would be a second five
    # seconds aimed at a party this process does not control (a second
    # burl-ui, a `burl-mcp` peer mid-query, a `sqlite3` session somebody
    # left open), taken while holding `#with_exclusive_file`'s `flock`,
    # which is the lock every *other* writer's save needs. That is not
    # patience; it is #313's lesson about retrying into contention, one
    # layer down.
    #
    # **Saving anyway and reporting it is what the old code did**, and
    # what makes it untenable is not the missing warning: the sequence
    # below is actively destructive when the WAL did not drain. It
    # truncates the file to `page_count * page_size` — a size that counts
    # pages living only in the WAL — and appends a fresh tail over the
    # top, so the valid, merely-stale polyglot that was on disk is
    # replaced by one whose ZIP tail and whose SQLite header both claim
    # content the file does not contain. Doing nothing is strictly better
    # than that, and doing nothing is what raising here achieves.
    #
    # **And raising costs the callers nothing to handle, because they
    # already handle it.** `#save`'s postcondition is exactly
    # `!unflushed?`, and `#unflushed?` — one `stat`, no lock — keeps
    # answering `true` afterwards, so the standing question is still
    # there to be asked. `App#write_to_database!` rescues
    # `SQLite3::Exception` into #313's frame backoff, leaving the tail
    # autosaver dirty and the footer reading `unsaved`; Ctrl+S rescues
    # the same type and says so. Both are the right behaviour for a WAL
    # that could not be drained *this instant* and probably can be in a
    # moment, and neither needed a line changed.
    #
    # ## Why it subclasses `SQLite3::Exception`
    #
    # `Burl::WriteRefused`'s reason, verbatim: every recovery path in
    # this codebase rescues `SQLite3::Exception` **by name**, deliberately,
    # so that a bare `rescue` never swallows burl's own bugs. An error
    # raised as a sibling type would slip past all of them and take the
    # window. No `super` call for the same reason `WriteRefused` has
    # none — the parent's only initializer wants a raw connection handle
    # to read `errmsg` off, and there is no failed SQLite call here to
    # read one from. SQLite reported this outcome in a result row rather
    # than as an error, which is the whole reason it went unnoticed.
    class CheckpointBusy < SQLite3::Exception
      getter path : String

      def initialize(@path : String)
        @message = "#{@path}: the WAL could not be checkpointed - another " \
                   "reader is holding it open, so nothing was written"
        @code = 5 # SQLITE_BUSY, which is what this is a report of, in a
        # result row rather than as an error.
      end
    end

    # `.open` met a write lock another process held for longer than
    # `BUSY_TIMEOUT_MS`. Every open takes one -- `Migrate.run` starts with
    # `BEGIN IMMEDIATE` (migrate.cr) whether or not there is anything to
    # migrate -- so this is what a second burl sees while the first is
    # still compacting on its way out: measured 2026-09-26, a relaunch
    # during that tail died on "database is locked" as an unhandled
    # exception, no window, a crash report. A refusal is not a crash, so
    # the open closes the handle it made and raises this instead, named
    # for what happened and carrying the path.
    #
    # A subclass of `SQLite3::Exception` for `CheckpointBusy`'s reason
    # above: every recovery path rescues that type by name, and File >
    # Open's already shows its message in the browser.
    #
    # `CLI.with_source` raises it too, for report and snapshot, which did
    # open the file and timed out reading it. So the message says only
    # what holds for every raiser: the file is busy, and to try again.
    class OpenBusy < SQLite3::Exception
      getter path : String

      def initialize(@path : String)
        @message = "#{@path} is busy: another process held its write lock " \
                   "for over #{BUSY_TIMEOUT_MS / 1000} s; try again once it has finished"
        @code = SQLITE_BUSY
      end
    end

    SQLITE_BUSY = 5

    # sqlite3.h's op code for `sqlite3_db_config`; see `.open_reader`.
    SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE = 1006

    # Embedded at compile time, not read from a runtime-relative path — the
    # packaged binary must not depend on `backend/db/schema.sql` still
    # being next to it on disk.
    SCHEMA_SQL = {{ read_file("#{__DIR__}/../../db/schema.sql") }}

    # What a brand-new notebook is built from: `SCHEMA_SQL` with each
    # `--` comment and the blanks before it removed. SQLite keeps a
    # CREATE statement's text in `sqlite_schema` exactly as written,
    # comments included, so the commented source cost every new file 6
    # pages (24,576 B; an empty file is 102 pages, 96 stripped -- plan
    # 247 S2, measured 2026-11-24). Only the stored text changes: the
    # tables, columns, indexes and triggers are the same objects, an
    # existing notebook is not rewritten, and the format stays v37.
    # `schema.sql` keeps its comments as the source people read.
    # Stripping per line is safe because no statement in the file holds
    # `--` inside a quoted string; `database_spec.cr` compares the two
    # schemas structurally, so one that did would show there.
    STORED_SCHEMA_SQL = SCHEMA_SQL.lines.map(&.sub(/[ \t]*--.*$/, "")).join("\n") + "\n"

    README_TEXT = <<-TEXT
      This is a SQLite database (burl format, ADR-0011).

      Everything from the "PK" marker below onward is a ZIP archive — a
      derived, disposable export, safe to ignore if you only want the live
      data. It contains this README plus every note as markdown, mirroring
      the note tree.

      For the live data, including attachments, open this file with any
      SQLite tool:

        sqlite3 this-file.burl

      Small attachments (see the `sqlar` table) extract with zero extra
      tooling:

        sqlite3 this-file.burl -A x

      Large attachments are chunked and deflate-compressed in the `files`/
      `file_chunks` tables (recovery needs a short script — see
      docs/adr/0011-sqlite-lean-tail-polyglot.md in the burl source tree
      for one, and for the full format rationale).
      TEXT

    getter path : String
    getter db : DB::Database

    # The Merkle store over this database (ADR-0016 part 5, ticket #45).
    # `Database` only ever asks it two things -- how much of it is garbage
    # and to collect it -- and both are part of ADR-0014's reclaim story,
    # not a second one beside it. See `#needs_compaction?` and `#compact!`.
    getter merkle : Merkle

    # Is this the `.in_memory` session — a real database whose `path`
    # names where it *would* go rather than where it is?
    #
    # Deliberately a flag set by the one constructor that can know,
    # rather than `File.exists?(@path)` asked at the point of use. Those
    # two questions look interchangeable and are not: `.in_memory`'s path
    # is `$PWD/untitled.burl` (`App.untitled_path`), and a file can
    # perfectly well already be sitting there — yesterday's session's, or
    # another window's. Anything answering "is any of this on disk?" by
    # looking would read a stranger's file as this database's own.
    #
    # `#save_copy_to` is the one caller today (#220), and it asks because
    # the answer decides whether there is a home to keep the other half
    # of a lineage in.
    getter? in_memory : Bool

    # ## What this handle has been through (#563, ADR-0044 §2)
    #
    # Six pieces of connection state, and the reason they are here
    # rather than in a tracing side table is the reason ADR-0044 §2
    # gives: they are worth having with tracing switched off for ever.
    # `Burl::ConnectionState` is the reader that assembles them, and
    # `CrashReport::Context` is the consumer that exists today.
    #
    # The ticket is what decides the list. burl crashed once with
    # `database disk image is malformed`, the report it wrote carried
    # mode, selected note, frame, save-in-flight and body-unsaved --
    # everything about the app and nothing about the connection -- and
    # thirteen reproduction arms exist because no occurrence has ever
    # carried these.
    #
    # All of them are plain fields on this object: no query, no lock, no
    # allocation, and nothing here can raise. That matters because the
    # one consumer reads them while something is already going wrong.

    # When this handle was opened.
    #
    # **Wall clock, so a handle's age moves if the system clock does.**
    # The alternative is `Time.monotonic`, which is immune to that and
    # excludes time the machine spent suspended -- and "how many hours
    # has this been open" is the question #563 asked about a laptop
    # notebook, where the suspended hours are hours the handle was open.
    # Neither answer is unconditionally right; this one is the one the
    # ticket wanted, and this sentence is why.
    getter opened_at : Time

    # The inode at `@path` when this handle opened it, or nil for an
    # `.in_memory` session and for a path that could not be `stat`ed.
    #
    # **It is a proxy for the inode SQLite holds, not that inode.** The
    # honest read would be the descriptor inside SQLite, which Crystal
    # cannot reach and `/proc` only reaches on Linux. What makes the
    # proxy sound is that SQLite keeps the main database file open for
    # the life of the connection and does not reopen it, so the inode it
    # holds is the one that was at the path when `.connect` ran -- which
    # is what this records.
    #
    # Compared against the inode *now* at the path, it answers the
    # question the #563 specimen turned on: that file had its `-wal` and
    # `-shm` marked `(deleted)` while the main database inode was
    # unchanged, and that divergence is the single most diagnostic fact
    # anybody recovered from it.
    getter opened_inode : UInt64?

    # How many times `App#detect_external_change!` has seen
    # `#observed_version` move on this handle -- a commit from another
    # connection, or a drain this process committed on this one (plan
    # 284); `#note_external_change!` is the increment point.
    #
    # It counts *consumed* moves: the UI increments at the line where it
    # adopts the new version, after the reload, so a poll that raised
    # and will be retried next frame is counted once when it finally
    # succeeds rather than once per attempt.
    getter external_changes_seen : Int32 = 0

    # How many drains have committed their merge on this handle -- the
    # one write `PRAGMA data_version` cannot report to the reader that
    # polls it. The predicate is `Import.apply!`'s one COMMIT that changes
    # notes, blocks or roots, and nothing earlier.
    #
    # **Not "a drain that wrote nothing" -- a refused or `nothing_to_do`
    # drain can have committed.** `Import.read_file` runs on this
    # handle's connection and commits theirs' merkle objects and edges
    # (`INSERT OR IGNORE`) before `stamped_base` can refuse and before the
    # `nothing_to_do` decision. What those commit is nothing a view reads,
    # so counting them would make `#external_changes_seen` report a
    # change nobody can see. `#note_drain_committed!` is the increment
    # point; see `#observed_version`.
    getter drains_in_process : Int64 = 0

    # How many times `#save` has been entered on this handle past its
    # missing-file refusal.
    #
    # **"Issued", not "completed", and the difference is deliberate.** A
    # save that found the lean tail already current did no file work; a
    # save that raised `CheckpointBusy` wrote nothing at all. Both are
    # counted, because what a diagnosis wants from this number is how
    # hard this handle has been driven, and a save refused by a peer
    # holding the WAL is a fact about the session rather than a
    # non-event.
    getter saves_issued : Int32 = 0

    # :ditto: for `#compact!`, on the same "issued" reading.
    getter compactions_issued : Int32 = 0

    # Did `Migrate.run` write anything on the way in?
    #
    # **This is not the `migrated_by_version` ADR-0044 §2 names**, and
    # the difference is that this one does not survive the process: it
    # is a fact about *this* open, not about the file. The persistent
    # field needs somewhere in the `.burl` to live and this file has no
    # table it can honestly go in -- `file_settings` is ADR-0040's
    # portable allowlist and is inside the Merkle hash -- so it is a
    # schema decision rather than an implementation detail, and it is
    # deliberately not taken here.
    #
    # What this buys in the meantime is the #542 shape: a report saying
    # "migrated at open: yes" beside a `burl version` line names the
    # binary that ran the ladder on the file this session is holding.
    getter? migrated_at_open : Bool = false

    # The answer `#needs_compaction?` last gave, or nil if it has never
    # been asked on this handle.
    #
    # **Read back, never recomputed**, and that is the whole reason it
    # exists: `#needs_compaction?` walks the object graph with a
    # recursive CTE, and a crash report that re-ran it would be doing
    # the most expensive read in this class against a database that has
    # just stopped answering. "Never asked" and "asked, said no" stay
    # different answers, which is what `nil` is for.
    getter last_needs_compaction : Bool?

    # The live merkle root as of this handle's last save: what the file at
    # `@path` holds on its own, as near as one read can say (plan 285, BUG
    # KEEPEDITS). A notebook moved away keeps everything committed since in
    # the WAL at the old path, and `#close` does not checkpoint a database
    # whose file has moved, so those edits are lost if it never comes back.
    # `Merkle::Diff.between_roots` from this to the live root names them,
    # through the connection that still reads that WAL.
    #
    # Read **before** each save's checkpoint and kept once it succeeds, so a
    # write that lands between the read and the checkpoint is counted as
    # unsaved: an answer too wide, never too narrow. Set at open too, so a
    # session with no save yet compares against the file it opened. Nil
    # for a database nothing has hashed. Another process's save makes it
    # older than the file, which also errs wide, and another process's
    # compaction can collect its objects, which the caller has to expect.
    getter saved_root : String?

    # When `#saved_root` was read, on SQLite's own clock and in the form
    # every attachment row's `created_at` takes, so "committed since the
    # last save" is one comparison (BUG STRANDATTACH). Attachments are in a
    # note's hash but not in `Merkle::Diff`'s fields, so the diff cannot
    # name them. Read beside `#saved_root` and errs wide the same way, and
    # read first, at every site: an attachment that lands between the two
    # reads is then listed although the root already holds it, never the
    # other way round. `created_at` is stamped at INSERT, not COMMIT, so
    # what covers a writer still open at this read is where it is read.
    # After a save or a compaction it is kept only once its checkpoint
    # completed, which no open write transaction survives.
    #
    # At open and in `.upgrade_held` there is no checkpoint, so it is read
    # before `Migrate.run` and the root after it. A writer that inserted
    # before this read holds the write lock until it commits, so the
    # migration's `BEGIN IMMEDIATE` waits for it and the root includes it.
    # A writer that inserts after this read is listed, even one that
    # commits before the migration takes the lock: also too wide, never
    # too narrow. Read after the migration, it would miss a writer that
    # took the lock in between and was still open at the read: that
    # attachment is in neither the root nor the list (plan 285,
    # STRANDGAP; `saved_at_gap_spec.cr`).
    getter saved_at : String?

    def remember_saved_root!(at : String? = db_now?) : Nil
      @saved_at = at
      @saved_root = live_root?
    end

    # SQLite's `now`, as `created_at` defaults are written, or nil when the
    # read is refused. Public so `.open` and `.upgrade_held` can read it
    # before the migration, for `#saved_at`.
    def db_now? : String?
      @db.scalar("SELECT strftime('%Y-%m-%dT%H:%M:%fZ', 'now')").as(String)
    rescue SQLite3::Exception
      nil
    end

    # The live root, or nil where there is none to read: a database older
    # than the merkle tables (schema v1), which a migration is about to
    # give one, has no `merkle_roots` to ask, and its save must not fail
    # for a record kept only to name unsaved edits.
    private def live_root? : String?
      @merkle.stored_root_hash
    rescue SQLite3::Exception
      nil
    end

    private def initialize(@path, @db, @in_memory = false)
      @merkle = Merkle.new(@db)
      @opened_at = Time.local
      # Not for an in-memory session: `.in_memory`'s path names where the
      # database *would* go, and `#in_memory?`'s own comment is the
      # warning -- a file can perfectly well be sitting there already,
      # and recording its inode would be recording a stranger's.
      @opened_inode = @in_memory ? nil : self.class.inode_of(@path)
      # Read off the descriptor SQLite opened (`MainFile.key_of`), not a
      # `stat` of the path: a rename landing between `.connect` and here
      # would otherwise key this handle on the replacement, and
      # `#replaced?` would then never see the replacement it is on.
      @held_key = @in_memory ? nil : (@db.using_connection { |conn| MainFile.key_of(conn) } || self.class.file_key(@path))
      @opened_key = @held_key
      if key = @held_key
        @@held_mutex.synchronize { (@@held_files[key] ||= [] of Database) << self }
        # crystal-db opens every new connection by path. If another file
        # has been renamed onto `@path`, the new connection is on that
        # file, so it is closed and refused before the pool can hand it
        # out (`#refuse_stranger!`), and this notebook is marked replaced
        # on disk (`#replaced?`). Every connection the pool keeps is then
        # on the file opened, so every read comes from it and the key
        # still names it. The file is the one the connection opened, read
        # off its descriptor, so a rename between the open and this step
        # cannot change the answer.
        #
        # Only where `MainFile.key_of` cannot answer is the path `stat`ed,
        # and there only a file that is there and different counts, and
        # nothing is refused: the step also re-runs over idle connections
        # whenever a hook is installed again, and a `stat` cannot tell an
        # idle connection on the file opened from one on the replacement.
        # Nothing at the path means a rename away that has not come back
        # yet. A key let go then would stay gone: `.database_file?` would
        # open and close a descriptor on the notebook, dropping SQLite's
        # lock (`connection_setup_spec.cr`).
        ConnectionSetup.set(@db, "held-key") do |conn|
          if on = MainFile.key_of(conn)
            refuse_stranger!(conn) unless on == key
          elsif (now = self.class.file_key(@path)) && now != key
            # Untested on the 64-bit unix VFS, where `key_of` always
            # answers and cannot be made nil from a spec: the held-files
            # registry specs (`shared_lock_spec.cr`, `instance_spec.cr`)
            # now run the descriptor arm above, so this arm letting the key
            # go -- the guard against counting a freed inode as held -- has
            # no spec on such a host.
            mark_replaced!
          end
        end
        # Every connection gets the commit hook that refuses writes once
        # the file is replaced, the first one included (`Burl::Replacement`).
        Replacement.watch(@db, @path) do |save|
          refused = replaced?(save)
          # Only the commit hook passes `save: false`; it counts each
          # commit it lets through (`#commits`) or refuses
          # (`#commits_refused`). It also refuses a commit while nothing
          # is at the path (`#path_empty?`), which `WriteTransaction`
          # asks about on its own, to raise the refusal that names it, and
          # counts that apart (`#commits_refused_away`).
          unless save
            if refused
              @commits_refused.add(1)
            elsif path_empty?
              refused = true
              @commits_refused_away.add(1)
            else
              @commits.add(1)
            end
          end
          refused
        end
        ConnectionSetup.set(@db, "replaced-guard") { |conn| Replacement.guard(@db, conn) }
      end
    end

    # The files this process holds a connection to, by device and inode,
    # with the `Database`s that hold each. `.database_file?` answers from
    # here rather than opening one of them: closing that descriptor would
    # drop SQLite's SHARED lock, for `#with_exclusive_file`'s reason
    # (`shared_lock_spec.cr`).
    #
    # A holder counts only while its pool has a connection open, and only
    # while its key still names a file every connection is on. An open
    # connection is not enough on its own: crystal-db reconnects by path,
    # so after a rename onto the path a pool can count a connection on the
    # replacement while the key's inode has been freed, and the next file
    # created can be given that inode. `#initialize`'s "held-key" step lets
    # the key go when a new connection lands elsewhere (`shared_lock_spec.cr`,
    # "does not count a stranger file as held ..."). A pool closed without
    # `#close` (`db.db.close`) has no connection, so it does not count
    # either. Holding the `Database` here keeps an unclosed one from being
    # collected while it is counted.
    @@held_files = {} of {UInt64, UInt64} => Array(Database)
    @@held_mutex = Mutex.new
    @held_key : {UInt64, UInt64}? = nil
    # The key `@held_key` started as, kept after the held-key step lets
    # that go, because `#replaced?` compares against it.
    @opened_key : {UInt64, UInt64}? = nil
    # Set by `#replaced_on_path?`, which the commit hook calls inside a
    # commit, so an atomic rather than a field behind a lock.
    @replaced = Atomic(Bool).new(false)
    # Commits through this handle that the replacement's commit hook let
    # through: a caller compares two readings to learn whether something
    # it ran wrote before a refusal. Zero in memory, where no hook runs.
    # The hook runs before SQLite writes the commit, so a commit it let
    # through that then failed is counted too (accepted, burl-fb's ruling
    # on burl-ff's re-pass).
    @commits = Atomic(Int64).new(0)
    # Commits the hook refused because the file was replaced. SQLite
    # reports one as a bare "constraint failed"; crystal-sqlite3 exposes
    # only the primary code, not SQLITE_CONSTRAINT_COMMITHOOK, so a caller
    # tells it from any other constraint failure by this count moving.
    @commits_refused = Atomic(Int64).new(0)

    def commits : Int64
      @commits.get
    end

    def commits_refused : Int64
      @commits_refused.get
    end

    # Commits the hook refused because nothing was at the path
    # (`#path_empty?`), counted apart so a caller can tell a move, which
    # is over once the file is back, from a replacement, which is not
    # (burl-ff's pass on lane-awaysave, W3).
    @commits_refused_away = Atomic(Int64).new(0)

    def commits_refused_away : Int64
      @commits_refused_away.get
    end

    # Whether a `#replaced?` that may save has seen the replacement yet.
    @replacement_noticed = false
    # Set when the replacement is first seen, until `#save_original!` runs.
    @final_save_owed = false

    # `File.expand_path(path)`, without asking for the working directory
    # when `path` is already absolute. Crystal's `expand_path` reads
    # `Dir.current` on every call, even when it does not need it, and
    # that read raises once the directory the process started in is
    # deleted. burl-mcp's `#save` span hashed the notebook's absolute
    # path this way after every commit, so every write answered "Error
    # getting current directory" while it landed (BUG MCPDEADCWD). The
    # answer is byte for byte `expand_path`'s, trailing slash included;
    # a relative path still resolves against the working directory, and
    # still raises without one.
    def self.expand_path(path : String) : String
      File.expand_path(path, Path.new(path).absolute? ? "/" : nil)
    end

    # The device and inode at `path`, or nil if it cannot be `stat`ed.
    def self.file_key(path : String) : {UInt64, UInt64}?
      return nil unless LibC.stat(path, out stat).zero?
      {stat.st_dev.to_u64, stat.st_ino.to_u64}
    end

    def self.held_by_this_process?(path : String) : Bool
      return false unless key = file_key(path)
      held_key?(key)
    end

    # `.held_by_this_process?` by device and inode rather than by path,
    # for an inode no file may have yet: a spec asks whether a freed key
    # is still counted, without waiting for the kernel to reuse it
    # (`shared_lock_spec.cr`).
    def self.held_key?(key : {UInt64, UInt64}) : Bool
      @@held_mutex.synchronize do
        return false unless holders = @@held_files[key]?
        holders.reject! { |holder| holder.db.pool.stats.open_connections.zero? }
        @@held_files.delete(key) if holders.empty?
        !holders.empty?
      end
    end

    # The format of a file this process holds (`.held_by_this_process?`),
    # asked through the connection that holds it: closing a descriptor of
    # one's own on that file drops SQLite's SHARED lock. Nil when that
    # connection cannot answer: SQLite cannot read the file, or a pool with
    # room for no second connection has its one in use.
    def self.held_version(path : String) : Int32?
      return nil unless key = file_key(path)
      holder = @@held_mutex.synchronize { @@held_files[key]?.try(&.first?) }
      holder.try(&.db.scalar("PRAGMA user_version").as(Int64).to_i32)
    rescue DB::Error | SQLite3::Exception
      nil
    end

    # Whether `path` names the file this database has open: the same
    # spelling, or the same device and inode, so a symlink, a symlinked
    # directory or a hard link to it all count. Never for an in-memory
    # database, whose path only says where it would be saved.
    def this_file?(path : String) : Bool
      return false if @in_memory
      return true if Database.expand_path(path) == Database.expand_path(@path)
      return false unless key = Database.file_key(path)
      key == Database.file_key(@path)
    end

    # Whether `path` names the inode this connection holds, compared with
    # the key taken at open and never with the spelling or a fresh `stat`
    # of `@path`. Once another file is moved onto `@path`, `#this_file?`
    # still says yes and this says no, and only a reopen reaches the new
    # file. False for an in-memory database and once closed: neither
    # holds a file.
    def holds?(path : String) : Bool
      return false unless key = @held_key
      Database.file_key(path) == key
    end

    # Whether this database still holds the key it took at open: false
    # in memory, once closed, and once the "held-key" step has let it go.
    # Answered without a `stat`, so a caller may ask every frame.
    def holding? : Bool
      !@held_key.nil?
    end

    # Has another file been put at this notebook's path since it was
    # opened? Then every write through this handle is refused
    # (`ReplacedRefused`), because each one could reach that file
    # (`replaced_file_spec.cr`). Once true it stays true until a reopen,
    # even if the original comes back: what this handle wrote meanwhile
    # is not known to be in it.
    #
    # One `stat` until it is true, so a writer may ask before every
    # commit. Nothing at the path is not a replacement: that is a rename
    # away or a delete, which `#path_empty?` answers. False in memory.
    #
    # The first answer of true from a caller that may save runs
    # `#save_original!` once. The commit hook passes `save: false`: it
    # runs inside SQLite's commit, holding the connection's mutex, so it
    # only compares and sets a flag (`#replaced_on_path?`) and takes no
    # lock (burl-fb's ruling, 2026-10-17).
    def replaced?(save : Bool = true) : Bool
      return false unless replaced_on_path?
      return true unless save
      unless @replacement_noticed
        @replacement_noticed = true
        # Already decided when the held-key step had to `stat` the path to
        # see the replacement (`FinalSave::MixedPool`).
        @final_save_owed = @final_save.nil?
      end
      save_original! if @final_save_owed
      true
    end

    # A `stat` of the path against the file opened, and an atomic flag.
    # Nothing else, because the commit hook calls it.
    private def replaced_on_path? : Bool
      return true if @replaced.get
      return false unless key = @opened_key
      now = self.class.file_key(@path)
      return false unless now && now != key
      @replaced.set(true)
      true
    end

    # Is nothing at this notebook's path just now? It was moved away or
    # deleted while open (BUG note 666's backlog, lane-awaysave). Every
    # write is refused while it lasts (`PathEmptyRefused`), by
    # `WriteTransaction`, the commit hook, `#save` and `#compact!`. SQLite
    # writes a commit into `<path>-wal`, named after the path at open, so
    # the moved file never reads it (measured), and a save has no file at
    # the path to rewrite. Unlike `#replaced?` it does not stick: it is
    # over once the file is back.
    #
    # One `stat`, so the commit hook may ask on every commit. False in
    # memory, where the path names only where a save would go.
    def path_empty? : Bool
      return false unless @opened_key
      self.class.file_key(@path).nil?
    end

    # How `#save_original!` went, or nil before it has run.
    enum FinalSave
      # X was checkpointed and its tail rebuilt through its own connection.
      Saved
      # A connection was on the replacement, so a save could read the
      # replacement's notes into X's tail. Nothing was done. In production,
      # only where a connection's file cannot be read off its descriptor:
      # elsewhere the pool refuses such a connection (`#refuse_stranger!`).
      MixedPool
      # The pool had no connection open -- it was closed, or its connection
      # was lost -- so none was on X to save through, and a new one would
      # open the replacement and be refused. Nothing was done.
      NoConnection
      # The checkpoint was refused or failed. Nothing more was done.
      Failed
    end

    getter final_save : FinalSave? = nil

    # A connection landed on another file, seen by a `stat` of the path
    # because its descriptor could not be read (the held-key step): this pool
    # now spans two files, so the key goes at once and no final save is
    # owed (`FinalSave::MixedPool`).
    private def mark_replaced! : Nil
      @replaced.set(true)
      @final_save_owed = false
      @final_save = FinalSave::MixedPool
      release_held_key
    end

    # A new connection opened on the replacement, Y: closed before the
    # pool can hand it out, and the checkout raises `ReplacedRefused`.
    # Kept, it would serve reads from Y, and crystal-db, keeping one idle
    # connection, could close X's and leave only Y's (BUG note 666's
    # backlog: reads after a replacement are not pinned to one file).
    #
    # It is closed with no checkpoint. It shares `<path>-wal` with X's
    # connection, and SQLite's last close of a file checkpoints that WAL
    # into it: MEASURED, a plain close moved X's unsaved frames into Y
    # and emptied the WAL; with `SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE` both
    # were left as they were (`replaced_file_spec.cr`).
    #
    # Only the flag is set, not the held key: every connection the pool
    # keeps is still on the file opened. The first `#replaced?` that may
    # save then runs the final save, as for a replacement found by `stat`.
    private def refuse_stranger!(conn : DB::Connection) : NoReturn
      @replaced.set(true)
      if conn.is_a?(SQLite3::Connection)
        LibSQLite3.db_config(conn.to_unsafe, SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE, 1, Pointer(Int32).null)
      end
      conn.close
      raise ReplacedRefused.new
    end

    # Writes what this handle committed into the file it opened, X, once
    # X has been replaced at the path: a checkpoint and a tail rebuild,
    # through X's own connection (plan 285, A1b).
    #
    # Committed frames sit in `<path>-wal` until a checkpoint, and that
    # WAL is named after the path, so the replacement's first opener --
    # the person reopening from the footer, a burl-mcp -- would read them
    # as its own and checkpoint them into it. Emptying the WAL into X
    # first leaves the replacement's opener nothing to take, and leaves X
    # complete, which is strictly better wherever X went (a sync tool's
    # conflict copy, a backup).
    #
    # Only while the pool's one connection is on X, checked off its
    # descriptor. With a connection on the replacement, the tail's reads
    # could come from it. No prunes: they delete, and a commit here is
    # refused. The held key is kept until this has run, so the save lock
    # still names X.
    private def save_original! : Nil
      stats = @db.pool.stats
      # A connection checked out or being opened: ask again on a later
      # call rather than decide now.
      # Nothing else runs between this read and the tail: one fiber at a
      # time on the default single-scheduler context (`Burl::Runtime`).
      return unless stats.open_connections == stats.idle_connections && stats.in_flight_connections.zero?
      @final_save_owed = false
      @final_save = write_original(stats.open_connections)
      release_held_key
    end

    # The save lock first, then the pool's one connection: the tail's
    # reads, the checkpoint and page_count all run on that connection, so
    # there is no second checkout, and a second checkout is what could
    # open a connection on the replacement (crystal-db opens by path).
    # `#with_exclusive_file`'s own checkout is released before its block
    # runs, so the checkout here is that same idle connection.
    private def write_original(connections : Int32) : FinalSave
      return FinalSave::NoConnection if connections.zero?
      return FinalSave::MixedPool unless connections == 1
      with_exclusive_file do |_file|
        @db.using_connection { |conn| write_original_on(conn) }
      end
    rescue CheckpointBusy | SQLite3::Exception | IO::Error
      FinalSave::Failed
    end

    # Everything the final save writes or reads, on `conn` alone, and only
    # if `conn` is on the file opened. Checked off its descriptor, since a
    # connection on the replacement would checkpoint the original's frames
    # INTO the replacement and truncate the original to the replacement's
    # size (burl-ff's pass, burl-fb's ruling).
    private def write_original_on(conn : DB::Connection) : FinalSave
      return FinalSave::MixedPool unless conn.is_a?(SQLite3::Connection) && MainFile.key_of(conn) == @opened_key
      rebuild_lean_tail(MainFile.of(conn, @path), conn)
      FinalSave::Saved
    end

    private def release_held_key : Nil
      return unless key = @held_key
      @held_key = nil
      @@held_mutex.synchronize do
        if holders = @@held_files[key]?
          holders.reject!(&.same?(self))
          @@held_files.delete(key) if holders.empty?
        end
      end
    end

    # The inode at `path`, or nil if it cannot be `stat`ed.
    #
    # `LibC.stat` rather than `File.info`, because `File::Info` exposes
    # no inode -- measured on crystal 1.19.1, where `info.inode` is
    # `undefined method` -- and reaching into its private `@stat` would
    # be a worse way to say the same thing. See `#with_exclusive_file`,
    # whose lock key wants the same number for a different reason.
    def self.inode_of(path : String) : UInt64?
      return nil unless LibC.stat(path, out stat).zero?
      stat.st_ino.to_u64
    end

    # Record that `#observed_version` moved. `App#detect_external_change!`
    # is the only production caller; see `#external_changes_seen`.
    def note_external_change! : Int32
      @external_changes_seen += 1
    end

    # Record that the migration ladder wrote to this file on the way in.
    # `.open` is the only caller; see `#migrated_at_open?`.
    protected def note_migration! : Nil
      @migrated_at_open = true
    end

    # Opens an existing `.burl`. SQLite parses a file from the front and
    # records its own true size in its header, so a trailing ZIP tail
    # (which SQLite never sees) is simply invisible to it — opening a
    # polyglot file is an ordinary SQLite open, nothing polyglot-specific
    # to do here.
    # SQLite's file header, which every `.burl` starts with -- fifteen
    # characters and a NUL, measured on this repo's own `burl.burl`
    # rather than copied off the format's spec sheet. ADR-0011's
    # polyglot puts the ZIP structures in the *tail*, so the front of a
    # `.burl` is ordinary SQLite and this is a stable thing to look at.
    SQLITE_HEADER = "SQLite format 3\0"

    # **Is this file one of ours, answered by a READ (#520).**
    #
    # `.open` decides by opening: it connects, runs the migration ladder
    # and saves. So asking it "is this a burl database" about a path
    # that turns out not to be one means burl has already written to the
    # file. That is acceptable when a person picked the file out of
    # their own browser and it is not when the path arrived in a URL
    # from a web page -- `burl://open/<path>` has to be able to refuse a
    # wrong path *without having touched it*.
    #
    # So this reads sixteen bytes and closes. It does **not** promise
    # the file is a valid or current burl database; `.open` and the
    # migration ladder still own that, and a truncated or corrupt one
    # fails there exactly as it always did. It promises only that
    # opening it is not obviously a mistake, which is the question a
    # caller holding an untrusted path actually has.
    #
    # A file this process already holds is answered without reading it,
    # because closing the descriptor the read needs would drop SQLite's
    # SHARED lock on it (`.held_by_this_process?`).
    def self.database_file?(path : String) : Bool
      return false unless File.file?(path)
      return true if held_by_this_process?(path)
      File.open(path) do |io|
        header = Bytes.new(SQLITE_HEADER.bytesize)
        io.read_fully?(header) ? String.new(header) == SQLITE_HEADER : false
      end
    rescue File::Error
      # Unreadable is not ours, for this question's purpose. A caller
      # that needs to tell "absent" from "forbidden" apart has
      # `File.exists?` and its own error; this one is a gate.
      false
    end

    # Every `.burl` that is opened is also brought up to the current
    # schema (`Burl::Migrate`, keyed on `PRAGMA user_version`). A file
    # already at the current version costs one header read and nothing
    # else; a 0.x file is rewritten in place, once.
    #
    # The `#save` afterwards is not tidiness and it is why this returns
    # the way it does. A migration is a write, ADR-0011's iron rule is
    # that any write which grows the database clobbers the ZIP lean tail,
    # and a file left with a stale tail is a `.burl` that is no longer a
    # polyglot — `unzip` on it would hand back yesterday's notes. Saving
    # here is the same three steps `#save` always does, taken at the one
    # moment we know the tail is wrong.
    #
    # `defensive` opens every connection with `SQLITE_DBCONFIG_DEFENSIVE`
    # (`SchemaTrust`), for a file another program wrote that is about to
    # be migrated: the import's copy.
    #
    # `migrate` false raises `OtherFormat` for any file not of this build's
    # format, read on the connection just opened and before anything is
    # written through it, so no open of that kind migrates.
    #
    # `repair` false leaves sibling notes under one sort key where they are,
    # for a file that is somebody else's.
    def self.open(path : String, defensive : Bool = false, repair : Bool = true,
                  migrate : Bool = true) : Database
      Trace.tracer.span("burl.db.open", Burl::OTel::Attributes{"burl.db.verb" => "open"}) do |span|
        # The identity goes on before anything can raise, so a refused
        # open still names which notebook was refused -- hashed, per
        # ADR-0044 §3.
        Trace::Db.identify(span, path, false)
        raise NotFoundError.new(path) unless File.exists?(path)
        # RO-SIDEFILES: a file locked down on disk, already at this build's
        # format or a newer one, opens immutable, with no side files.
        if locked_down?(path) && (header_version(path) || 0_i64) >= Migrate::CURRENT_VERSION
          found = header_version(path) || 0_i64
          raise OtherFormat.new(path, found) unless migrate || found == Migrate::CURRENT_VERSION
          next open_locked_down(path, span)
        end
        # #578: `connect` is inside the busy-to-`OpenBusy` conversion too.
        # A file not yet in WAL mode is switched to it there, a step
        # `busy_timeout` does not cover (see `.enter_wal_mode`), and its own
        # deadline re-raised a bare SQLite3::Exception that burl-ui turned
        # into a crash. `connect` closes its own handle before re-raising,
        # so there is nothing to close here.
        connection = begin
          connect(path, defensive, migrate)
        rescue exception : SQLite3::Exception
          raise OpenBusy.new(path) if exception.code == SQLITE_BUSY
          raise exception
        end
        database = new(path, connection)
        begin
          # Before the migration takes the lock (`#saved_at`).
          opened_at = database.db_now?
          # Parented explicitly, because this shard has no ambient current
          # span (ADR-0044 §6 propagates no context) and a migration that
          # was not a child of the open it happened inside would be a
          # separate trace nobody could join.
          migrated = Migrate.run(database.db, parent: span)
          # Ticket #108, after ADR-0025's amendment: computed once, here,
          # after the migration ladder has done whatever repair it is going
          # to do and before this `Database` is handed to any caller that
          # might write through it. `Burl::WriteTransaction.open` reads the
          # cached answer rather than asking again -- see
          # `Burl::SchemaKnowledge`'s header for why the schema is asked
          # instead of `PRAGMA user_version`.
          SchemaKnowledge.remember!(database.db)
          settle_write_conflicts(database) unless defensive
          repaired = !defensive && repair && repair_sort_twins(database)
          # #563: recorded whether or not the save below succeeds. What a
          # report wants to know is that the ladder wrote to this file under
          # this binary; a busy checkpoint afterwards leaves that true.
          database.note_migration! if migrated
          if migrated || repaired
            begin
              database.save
            rescue CheckpointBusy
              # The tail refresh here is opportunistic, not a durability
              # boundary, and #320's raise must not turn "somebody else is
              # reading this file" into "your notes will not open".
              #
              # The migration itself is committed; what a busy checkpoint
              # costs is a stale ZIP tail, which is the ordinary state of
              # every `.burl` between saves anyway. `#unflushed?` answers
              # `true` for it, and the first save of the session that
              # follows puts it right. Narrow on purpose -- every other
              # failure out of `#save` still aborts the open, which is what
              # `.create`'s save and this one always did.
            end
          end
          # ADR-0044 §2: the connection fields attach here and to
          # `burl.db.close`, and to any span that ends in an error -- hence
          # the same call in both arms. A failed open is the case #563 was
          # filed about, and it is the one where a `user_version` read off
          # the file is worth the most (#542's skew).
          # A migration's save set it; otherwise this is the file as opened.
          database.remember_saved_root!(opened_at) unless database.saved_root
          Trace::Db.attach(span, database)
          database
        rescue exception
          Trace::Db.attach(span, database)
          # Closed on every failure, so a handle that never reached the
          # caller is not left counted in `@@held_files`.
          database.close
          raise OpenBusy.new(path) if exception.is_a?(SQLite3::Exception) && exception.code == SQLITE_BUSY
          raise exception
        end
      end
    end

    # `.open` for a file locked down on disk (RO-SIDEFILES): one immutable
    # read-only connection, so SQLite makes no `-wal` and no `-shm` beside
    # it. No WAL switch, no migration and no settling, since all three
    # write. `SchemaKnowledge` remembers the file unwritable (RO-CRASH), so
    # every write is refused with `UnwritableRefused` and the window opens
    # read-only, its footer sentence the same as for any read-only file.
    #
    # **Staleness is accepted** (coordinator, 2026-12-08): an immutable
    # reader takes no locks, so another process still writing the file
    # through a handle it opened before the file was locked down is not
    # seen until a reopen. Nothing is lost.
    private def self.open_locked_down(path : String, span) : Database
      connection = pool_on_existing(path, "foreign_keys=1&initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1",
        read_only: true, immutable: true)
      database = new(path, connection)
      begin
        SchemaKnowledge.remember!(database.db)
        database.remember_saved_root!
        Trace::Db.attach(span, database)
        database
      rescue exception
        Trace::Db.attach(span, database)
        database.close
        raise exception
      end
    end

    # Closes the write conflicts an older build left open after their
    # line came to say the incoming text (`WriteConflicts.settle!`, plan
    # 2052 CONFLICTSAME). Reads first, so an open with nothing to close
    # writes nothing. A file this build may not write, or a busy one, is left
    # for a later open: this is housekeeping, and it must not stop a notebook
    # from opening.
    private def self.settle_write_conflicts(database : Database) : Nil
      return unless WriteConflicts.settleable?(database.db)
      # rule:opensettle
      WriteTransaction.open(database.db) { |conn| WriteConflicts.settle!(conn) }
    rescue NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | ReplacedRefused | PathEmptyRefused | QueueAhead | WriteRefused
    rescue exception : SQLite3::Exception
      raise exception unless exception.code == SQLITE_BUSY
    end

    # Moves apart sibling notes that share a sort key (`SortTwins`), in a
    # file this build may write. One it may not is left for a later open.
    private def self.repair_sort_twins(database : Database) : Bool
      return false unless SortTwins.any?(database.db)
      WriteTransaction.open(database.db) { |conn| SortTwins.repair!(conn) } # rule:openrepair
      true
    rescue NewerFileRefused | UnknownSchemaRefused | HeldElsewhereRefused | ReplacedRefused | PathEmptyRefused | WriteRefused
      false
    rescue exception : SQLite3::Exception
      raise exception unless exception.code == SQLITE_BUSY
      false
    end

    # Creates a brand-new `.burl`: a fresh SQLite database with
    # `schema.sql` applied, then an initial lean tail so the file is a
    # valid polyglot from the moment `create` returns (see `#save`).
    def self.create(path : String) : Database
      Trace.tracer.span("burl.db.open", Burl::OTel::Attributes{"burl.db.verb" => "create"}) do |span|
        Trace::Db.identify(span, path, false)
        raise AlreadyExistsError.new(path) if File.exists?(path)
        apply_schema(path)
        database = new(path, connect(path))
        begin
          # Freshly written from `schema.sql` itself, so this is trivially
          # empty -- computed anyway rather than assumed, for the same reason
          # `.open` computes it after a migration that turned out to change
          # nothing: the cost is one comparison against a schema this build
          # already has to build once for its own reference copy.
          SchemaKnowledge.remember!(database.db)
          database.mint_notebook_id!
          # An empty forest still has a root hash, and a database that has one
          # from its first instant is one `Merkle#consistent?` can be asked
          # about immediately. Without this the honest answer for a brand-new
          # `.burl` would be "not yet hashed", which is indistinguishable from
          # "something wrote behind `Burl::Notes`' back" -- the one state that
          # check exists to catch.
          database.merkle.update_root!
          database.save
          Trace::Db.attach(span, database)
          database
        rescue exception
          Trace::Db.attach(span, database)
          database.close # `.open`'s reason
          raise exception
        end
      end
    end

    # A brand-new database that has never been written to disk: a real,
    # fully usable SQLite database held entirely in memory, whose `path`
    # names where it *would* go rather than where it is.
    #
    # This is what burl opens with when it is launched with no `.burl`
    # argument at all — the empty-state first launch of
    # docs/design/mockups.html rev 2 frame 6, whose whole premise is that
    # "a new database is real and usable before it has ever been written
    # to disk". `.create` cannot express that: it writes the file (and
    # its lean tail) before it returns, so a database made that way is on
    # disk from its first instant and the footer's `no file - in-memory` /
    # `unsaved -- never written` pair — specced in `ui/spec/footer_spec.cr`
    # since the footer landed — had nothing that could produce it.
    #
    # `path` is still a `String` rather than becoming nilable, and that is
    # deliberate: it is the answer to "where would this be saved", which
    # every caller that reads it actually wants (the file browser opens in
    # its directory), and the one question that distinguishes this from a
    # normal database — "is any of this on disk?" — already has an answer
    # every caller can compute, `File.exists?(path)`. Making the field
    # nilable would push a `nil` check into a dozen call sites to encode a
    # fact none of them were asking about.
    #
    # ## Why the pool is pinned to one connection
    #
    # `:memory:` is per-*connection* in SQLite: two connections opened
    # against it are two unrelated empty databases. crystal-db hands out a
    # pooled connection per operation and will open a second one if a
    # checkout ever overlaps another, which for an on-disk file is
    # invisible and here would mean queries silently landing in a
    # different, schema-less database. Pinning the pool to exactly one
    # connection that is never retired makes that impossible; a nested
    # checkout (nothing in `Notes` or `#save` does one today) fails loudly
    # on the timeout instead of quietly reading an empty database.
    #
    # `foreign_keys=1` is set for the same reason `.connect` sets it (the
    # schema's `ON DELETE CASCADE` is load-bearing for `Notes#delete`);
    # `journal_mode=WAL` deliberately is not, because SQLite has no WAL
    # for a `:memory:` database — there is no file for a write-ahead log
    # to live beside — and asking for it would leave a pragma that
    # silently did nothing. Nothing is lost by that: WAL's job here is
    # crash safety for committed writes (ADR-0011), and nothing about an
    # in-memory database survives the process either way, which is
    # precisely what the footer says about it the whole time it is open.
    def self.in_memory(path : String) : Database
      Trace.tracer.span("burl.db.open", Burl::OTel::Attributes{"burl.db.verb" => "in_memory"}) do |span|
        db = DB.open("sqlite3::memory:?foreign_keys=1" \
                     "&initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1" \
                     "&checkout_timeout=0.5&retry_attempts=0")
        WriteAudit.install(db) # a no-op unless armed (#322)
        apply_schema_to(db)
        SchemaKnowledge.remember!(db) # see `.create`'s own call for why this runs anyway
        database = new(path, db, in_memory: true)
        database.mint_notebook_id!
        database.merkle.update_root! # see `.create` for why an empty tree still gets one
        Trace::Db.attach(span, database)
        database
      end
    end

    # Closing survives a connection that met a refused write (#316).
    #
    # `sqlite3_finalize` returns the error code of the statement's *most
    # recent evaluation*, and crystal-sqlite3 raises whatever it returns.
    # A statement whose last step was `SQLITE_BUSY` and which was never
    # re-run therefore reports `database is locked` at close time, hours
    # after the contention that caused it and with nothing wrong now.
    # `Database#close` is what every session ends in — `burl-mcp`'s
    # `ensure`, the UI closing a file — so that arrived as an unhandled
    # exception out of `main` in four processes out of four, on a file
    # that was already saved and completely sound.
    #
    # **It is a stale code and not a leak.** `sqlite3_finalize` destroys
    # the statement whatever it returns, which is why swallowing this is
    # safe rather than merely convenient — the ticket's reading of it
    # ("the signature of a statement that was never finalised") is the
    # one thing about #316 that measurement contradicted.
    #
    # What is genuinely lost is the rest of the sweep: crystal-db closes
    # its cached statements before calling `sqlite3_close`, so a raise
    # partway leaves that connection's handle open until the process
    # exits. Hence the reset first and the rescue second, in that order:
    # the reset is what makes the ordinary close ordinary, and the rescue
    # is only there for a connection the reset could not reach -- a pool
    # holding more than the one connection burl's query patterns
    # actually use.
    def close : Nil
      # ADR-0074: a window's queue goes with its database. Its file stays
      # beside the notebook; its handle, its `flock` and its place in the
      # registry, keyed by this pool, do not outlive it.
      WriteQueue.detach(@db)
      Trace.tracer.span("burl.db.close") do |span|
        # #563: read *before* the handle goes away, because every field
        # below is a question only a live connection can answer and this
        # span's whole value (ADR-0044 §2) is the state at the moment of
        # closing -- handle age, `data_version`, the WAL that did or did
        # not get flushed.
        #
        # It cannot disturb what follows: `ConnectionState.of` never
        # raises (its own contract), takes no lock and writes nothing, so
        # the reset/rescue/forget sequence below runs in the order and the
        # condition it ran in before.
        Trace::Db.attach(span, self)
        begin
          WriteTransaction.clear_refusals(@db)
          @db.close
        rescue SQLite3::Exception
        ensure
          # Ticket #108: drops the cached schema verdict this pool's identity
          # keyed, so a process opening many `.burl` files in turn -- or a
          # spec suite opening thousands -- does not grow that table forever.
          SchemaKnowledge.forget(@db)
          ConnectionSetup.forget(@db)
          Replacement.forget(@db)
          # After the pool, so an idle compactor elsewhere cannot start
          # before this window's last write has closed (plan 247).
          release_interactive!
          release_held_key
        end
      end
    end

    # A counter that moves when **another connection** commits, and stays
    # put for this one's own writes (ADR-0015, ticket #30).
    #
    # That asymmetry is the whole value: it lets a running burl tell "the
    # assistant wrote something" from "I wrote something" without tracking
    # its own writes at all — which is the version of this that would rot,
    # since it would need every mutation site in the UI to remember to
    # re-baseline, and this codebase has repeatedly found that the one
    # call site nobody remembered is where the bug lives.
    #
    # Two header reads, no scan, so it is cheap enough to ask once a
    # frame, which is what `App#detect_external_change!` does.
    #
    # The value is only meaningful compared against *itself* on one
    # connection; SQLite makes no promise about what it means across two.
    # In practice the pool never opens a second connection under burl's
    # query patterns (queries are sequential and never nested — measured
    # over 2000 simulated frames, one distinct value throughout), which is
    # why this reads straight off `@db` rather than pinning a connection
    # of its own. If that ever stops being true the symptom is a UI that
    # reloads every frame, and `#in_memory`'s pinning is the fix.
    #
    # ## Why it repairs the connection before reading it (ticket #319)
    #
    # This counter is how burl learns that anything at all has happened
    # to the file, and there is one state in which it lies: a connection
    # holding a statement some earlier refused write left *active* never
    # closes its implicit read transaction, so it keeps answering out of
    # one frozen snapshot. `PRAGMA data_version` then returns the same
    # integer for the rest of the session, every query agrees with it,
    # and **nothing raises** — which is why #311's `Footer::UNREADABLE`
    # could not fire for #319 and why no rescue anywhere would have
    # helped. Measured: one refused `Notes#set_body`, then four peer
    # commits, and the reader reported `data_version=3` and the first
    # body all four times.
    #
    # `WriteTransaction.open` now resets on the way out of every window,
    # so a refusal *through it* leaves nothing behind. This is here
    # anyway, and deliberately, because that fix is only as complete as
    # the list of write sites that go through it, and that list has
    # never yet been all of them. Making the frame's change signal safe
    # on its own terms costs a walk over a few dozen cached statement
    # pointers once a frame, and does not depend on anybody having found
    # every write.
    #
    # **This paragraph used to name `Notes#rename` and `Blocks#set_text`
    # as the bare `exec`s, and both went through a window before #347
    # was even filed.** It named the two that got fixed and none of the
    # ones that did not, which is how a stale example makes a true
    # sentence read as a solved problem — the reader checks the two
    # names, finds them clean, and concludes the walk below is dead
    # code. So no names here any more, on purpose. `Burl::WriteAudit`
    # (#322) is the list, it is derived from what SQLite actually wrote
    # rather than from what a comment remembers, and #341 is the ticket
    # for the sites it still reports.
    #
    # The connection has to be the *same* one, hence `#using_connection`
    # rather than `WriteTransaction.clear_refusals(@db)`: repairing a
    # connection the pool picks and then reading on a connection the
    # pool picks again is two questions with one answer only by luck.
    def data_version : Int64
      @db.using_connection do |conn|
        WriteTransaction.repair(conn)
        conn.scalar("PRAGMA data_version").as(Int64)
      end
    end

    # `#data_version`, plus every drain this process ran on this handle:
    # the number `App#detect_external_change!` polls.
    #
    # **A drain received by burl-ui's own Serve panel is invisible to
    # `PRAGMA data_version`**, and that is SQLite's documented contract
    # rather than a gap in it -- the pragma moves for commits made by
    # *other* connections, never for the connection asking. The panel
    # hands `Serve::Host` this very `Database`, the pool is pinned to one
    # connection ("Why the pool is pinned", above), so `POST /receive`
    # commits on the connection the UI polls and the poll answers
    # "unchanged" forever. Measured on master 7e88ad62 (plan 284, Paul's
    # bug of 2026-10-15): the file held the drained notes, the window
    # went on drawing the old tree 10 s later, and only the next write
    # from another process -- or a reload -- brought it all in at once.
    # `burl-backend merge` and an external `serve --receive` were
    # adopted inside a second; they are other connections.
    #
    # A sum rather than a second field the caller compares, so every
    # place that keys on "the version" (`@db_data_version` and the
    # caches built on it) learns about the drain without being told.
    # Both terms only ever grow, so the sum moves whenever either does.
    # A drain the UI runs itself (the Import dialog) moves it too. When
    # the dialog completes, `#reset_to!` re-baselines on this number after
    # the drain, so the next poll sees nothing. When it does not -- a
    # raise from `Import.record_consumption_on_copy` after the count --
    # `#reset_to!` is skipped and the next poll adopts the drain, which is
    # the right answer for a home that did change.
    def observed_version : Int64
      data_version + @drains_in_process
    end

    # Record that a drain committed on this handle. `Import.apply!` is
    # the only caller, at the line after its COMMIT; see
    # `#drains_in_process`.
    def note_drain_committed! : Int64
      @drains_in_process += 1
    end

    # The ADR-0011 iron rule: checkpoint WAL, truncate the file to the
    # database's true (page-count-derived) size, append a fresh ZIP tail.
    # The tail is a derived artifact and this is the only place it's
    # allowed to be written — never assume an existing tail is still
    # valid, because any write that grows the database clobbers it
    # (verified in `backend/db/polyglot_proof.py`).
    #
    # Refuses outright when there is no file at `@path` to rewrite. Two
    # states reach that, and neither is a programming error worth a
    # crash-by-errno: a database from `.in_memory` (never written, and
    # `Save as…` is what gives it a file, `NotFoundError`), and a `.burl`
    # moved away or deleted out from under a running app
    # (`PathEmptyRefused`, a write refusal like any other, so the window's
    # autosave backs off on it rather than ending; lane-awaysave). Without
    # this the failure was an `Errno` out of `File.open(@path, "r+")` two
    # statements below — after the WAL checkpoint had already run — which
    # named neither the cause nor the file.
    #
    # This rewrites the live file in place and is **not** atomic to
    # anything reading that file without the lock. `#rebuild_lean_tail`
    # documents the window and what has been done about it;
    # `#publish_copy_to` is where a sync client or a backup daemon is
    # pointed instead (ADR-0017).
    #
    # The checkpoint cascade runs here, before the file work and outside
    # the lock, and `#prune_checkpoints_if_due!` argues for both. It is
    # the one line that makes ADR-0026's tiering execute at all: until
    # it, the only caller was `#compact!`, whose own gate could not open
    # until the pruning had already happened (ticket #446).
    def save : Nil
      # ADR-0044 §1: the span is at the METHOD BOUNDARY, bracketing the
      # whole body rather than sitting between any two statements of it.
      # That is what makes it unable to disturb the ordering the
      # paragraph below spends ten lines on -- there is nowhere for it to
      # go except outside, so the refusal is still the first thing that
      # runs, the counter is still after the refusal and above
      # `#with_exclusive_file`, and the lock is still taken and released
      # inside a span that was already open.
      #
      # It is also the reason a later auto-instrumentation layer can
      # delete this line: it wraps `#save`, and a span wrapping `#save`
      # is what this is.
      #
      # No connection state on the success path. ADR-0044 §2: eight
      # PRAGMAs on every save would be an instrument that changed what it
      # measured. `Trace::Db.span` attaches them on the error path only.
      Trace::Db.span("burl.db.save", self) do |_span|
        raise PathEmptyRefused.new(@path) if path_empty?
        raise NotFoundError.new(@path) unless File.exists?(@path)
        # A replaced file: the checkpoint and the tail would reach the file
        # now at the path, through its WAL or a connection on it
        # (`#replaced?`). File writes, so `Replacement`'s commit hook
        # does not see them either.
        raise ReplacedRefused.new if replaced?
        # Open 360: a pool opened to read while another process holds the
        # write lock must not rewrite the file under that process. The
        # checkpoint, the truncate and the tail below are file writes that
        # `query_only` does not see, so this is the guard, not a belt.
        raise HeldElsewhereRefused.new if held?
        # A damaged file (`DamagedRefused`): rewriting it can add to the
        # damage, so nothing is checkpointed or rewritten.
        damaged.try { |reason| raise DamagedRefused.new(reason) }
        # A file not writable on disk (`UnwritableRefused`): the checkpoint
        # and the tail below would meet SQLite's own refusal part-way.
        raise UnwritableRefused.new if SchemaKnowledge.unwritable?(@db)
        # A newer burl upgraded the file while it was open here, and a
        # write has been refused for it (BUG STALEUI, plan 284). The file is
        # that build's now: the checkpoint, the prunes and the tail below
        # would rewrite it from a build that does not know its format.
        raise NewerFileRefused.new if SchemaKnowledge.refused_while_open?(@db)
        # No file of this database's own: an `.in_memory` session, or one
        # whose key was let go after a replace (`#lock_path`, which
        # refuses the same thing). Here, ahead of the prunes, because
        # theirs are DELETEs through this pool, and after a replace the
        # pool may be writing to the file put in its place.
        raise NoFileHeldError.new(@path) unless @held_key
        # #563, and the placement is the whole of what there is to say
        # about it. `#rebuild_lean_tail` owns an ordering nothing may
        # disturb -- the checkpoint's result row is read, and a blocked
        # checkpoint raises *before* `page_count`, before the truncate,
        # before a byte moves. This is a field write on this object above
        # all of that: it takes no lock, touches no SQLite state, reads no
        # file and cannot raise, so every statement below it runs in the
        # order and the condition it ran in before.
        @saves_issued += 1
        # `#saved_root`, read before the checkpoint (its comment says why).
        at = db_now?
        root = live_root?
        prune_checkpoints_if_due!
        prune_consumed_records_if_due!
        with_exclusive_file { |file| rebuild_lean_tail(file) }
        @saved_root = root
        @saved_at = at
      end
    end

    # Is there committed state that the `.burl` at `@path`, **on its
    # own**, does not carry? Then a `#save` is owed before this handle
    # goes away (#220).
    #
    # `wal_autocheckpoint=0` (see `.connect`) is what makes this a real
    # question rather than a theoretical one. Nothing checkpoints
    # implicitly here, so every committed page sits in `<path>-wal` until
    # `#save` flushes it — and SQLite's own checkpoint-on-last-close only
    # runs when this *is* the last connection. Under ADR-0015 it often is
    # not: burl and `burl-mcp` on one file is the configuration that
    # design exists for, and there the WAL simply stays.
    #
    # That is not "slightly stale". ADR-0010's promise is a single
    # portable file, and a `.burl` copied, mailed or synced while its WAL
    # holds committed pages is missing them. Measured on the case that
    # named this: *Save as…* writes the `published_copies` row and the
    # `fork:<copy_id>` pin into the parent, and with a second writer
    # attached the parent file was still 2005421 bytes with 16512 bytes
    # of WAL beside it — the fork stamp nowhere in the `.burl` itself, so
    # a copy of it could never absorb the child it had just published.
    #
    # Deliberately about *committed* state rather than about what this
    # session did: it is answered by looking at the file, so it is
    # equally true of the other writer's commits, and flushing those on
    # the way out is right for the same reason.
    #
    # Cheap on purpose — one `stat`, no tail build, no query — because
    # the callers ask it at close and swap time where a wrong answer
    # costs a file and a right one costs nothing.
    # The save after a write that is already committed. It raises where a
    # reopen may not find the write: the file was replaced or moved away,
    # judged damaged, or no longer held. Any other SQLite or IO refusal
    # leaves the commit in the file's log, so it does not change what the
    # caller reports: the block is told, and the file's tail is left to the
    # next save.
    def save_committed(& : Exception ->) : Nil
      save
    rescue ex : ReplacedRefused | PathEmptyRefused | DamagedRefused | NoFileHeldError
      raise ex
    rescue ex : SQLite3::Exception | IO::Error
      yield ex
    end

    def save_committed : Nil
      save_committed { }
    end

    def unflushed? : Bool
      return false unless File.exists?(@path)
      wal = "#{@path}-wal"
      File.exists?(wal) && !File.size(wal).zero?
    end

    # The cross-process mutex ADR-0015 puts around every sequence that
    # rewrites `@path` out from under SQLite.
    #
    # `flock` rather than anything SQLite offers, because the dangerous
    # steps are the ones SQLite cannot see: `File#truncate` and the
    # append are raw file operations on bytes SQLite has no lock on and
    # no opinion about.
    #
    # Blocking, deliberately. The peer holds this for a few milliseconds
    # (`backend/db/save_perf_bench.cr`), and the alternative — skip the
    # save when it is contended — is a silent lie: the caller believes
    # the file was written.
    #
    # ## Why the lock is not on the `.burl` itself (ticket #110)
    #
    # It was, and that deadlocked every save on macOS — a permanent
    # beachball on the first one, with Linux entirely unaffected.
    #
    # A connection in WAL mode holds a **POSIX read lock on the database
    # file** for as long as it is open: SQLite's SHARED region,
    # `PENDING_BYTE 0x40000000 + 2`, 510 bytes. So burl asking for
    # `flock(LOCK_EX)` on `@path` is asking for an exclusive lock over a
    # region its own SQLite connection already holds. On Linux `flock`
    # and `fcntl` locks are separate namespaces and the request is
    # granted instantly, which is what the old comment here asserted —
    # while explicitly scoping the claim to Linux. BSD kernels, macOS
    # among them, put both in **one** namespace with different owners
    # (the process for `fcntl`, the open file description for `flock`),
    # so they conflict and the blocking flock waits forever on a lock
    # that is only released when the database closes.
    #
    # The lock therefore has to live on a descriptor SQLite never touches.
    # It stays `flock` on a real file rather than becoming an `fcntl`
    # range lock on some byte SQLite reserves but never uses, because
    # POSIX record locks are dropped when the process closes *any*
    # descriptor to that file — and SQLite opens and closes descriptors
    # to a `.burl` on its own schedule, so that lock could evaporate
    # mid-save with nothing to observe it.
    #
    # ## What the key has to preserve
    #
    # Two `Database` handles must exclude each other exactly when they
    # are on the same file, whether they are in two processes (burl and
    # `burl-mcp`, the pair ADR-0015 exists for) or in one — the latter
    # being what `backend/spec/concurrency_spec.cr` leans on to test the
    # cross-process case honestly, and it holds here for the same reason
    # it held before: `flock` is per open file description, and each
    # `#with_exclusive_file` opens its own.
    #
    # Hence the key is the file's device and inode, not any name for it:
    # two openers that reached one file by different names, through a
    # symlink or through a hard link, land on one lock. Which pairs of
    # openers exclude each other is `backend/spec/concurrency_spec.cr`'s
    # subject ("through a hard link"), so a change to the key starts
    # there. `#lock_path` says which inode, and why not the one at `@path`.
    #
    # ## What this gives up
    #
    # A lock on the `.burl` was reachable by anybody who could open the
    # file. A lock under `$XDG_CACHE_HOME` is per user, so two *different*
    # users with the same `.burl` open no longer serialise. That is a real
    # narrowing and it is deliberate: ADR-0015's scenario is one person's
    # burl and one person's assistant on one machine, and the alternative
    # on offer — a sidecar `<path>.lock` next to the database — is what
    # ADR-0010 rules out, a second file to leave behind, clean up and
    # explain beside a `.burl` that is meant to be one file you can mail.
    #
    # ## Why the `.burl` itself is not opened here
    #
    # The truncate and the append go through SQLite's own descriptor
    # (`MainFile`). Opening `@path` here and closing it would release
    # SQLite's SHARED lock on the file, for the POSIX reason above, and a
    # peer's close could then unlink `-wal` and `-shm` under this
    # connection (`shared_lock_spec.cr`).
    #
    # ## Two locks, for one release
    #
    # A burl from before plan 285's A2 locks only by realpath
    # (`.realpath_lock_path_for`). So that one and a burl from after it
    # still exclude each other on the same file, this takes that lock
    # too, always first and the inode's always second. A fixed order
    # means two burls from after A2 cannot each hold one and wait on the
    # other. Drop the realpath lock in the first release after the one
    # that ships A2, once no burl or burl-mcp older than that one can
    # still be holding the file (plan 285 backlog).
    #
    # ## A third, at the account's own site (#416)
    #
    # The two above live under `XDG_CACHE_HOME`, which is per process: a
    # burl and a burl-mcp of one person that disagree about it took two
    # locks on one file, which is no lock, and nothing noticed. So the
    # inode's lock is also taken under `Paths.account_cache_dir`, which
    # every process of the account computes alike, last of the three.
    # Where the environment sets nothing that is the same file as the
    # second, and is not taken twice: `flock` is per open file
    # description, so this process would wait on itself. A site that
    # cannot be written -- a sandbox that sees no home -- is skipped, and
    # that process excludes others as it did before.
    private def with_exclusive_file(&)
      path = lock_path
      account = self.class.account_lock_path_for_key(@held_key.not_nil!)
      file = @db.using_connection { |conn| MainFile.of(conn.as(SQLite3::Connection), @path) }
      File.open(self.class.realpath_lock_path_for(@path), "a", perm: Paths::PRIVATE_FILE) do |old_lock|
        old_lock.flock_exclusive do
          File.open(path, "a", perm: Paths::PRIVATE_FILE) do |lock|
            lock.flock_exclusive do
              self.class.with_account_lock(account, path) { yield file }
            end
          end
        end
      end
    end

    # The lock `#save` takes for the `.burl` at `path`, held while the
    # block runs, by a process that has no `Database` on that file: the
    # realpath lock first, the inode's second and the account site's
    # third (#416), in `#with_exclusive_file`'s order, so this and a
    # saving burl exclude each other and cannot deadlock (ticket #431: a
    # drain copying its source). The third is taken through the same
    # `.with_account_lock`, so the two orders cannot drift apart.
    def self.with_file_locked(path : String, &)
      held = lock_path_for(path)
      account = account_lock_path_for(path)
      File.open(realpath_lock_path_for(path), "a", perm: Paths::PRIVATE_FILE) do |old_lock|
        old_lock.flock_exclusive do
          File.open(held, "a", perm: Paths::PRIVATE_FILE) do |lock|
            lock.flock_exclusive do
              with_account_lock(account, held) { yield }
            end
          end
        end
      end
    end

    # The third lock of `#with_exclusive_file` and `.with_file_locked`,
    # when there is a third.
    protected def self.with_account_lock(account : String?, held : String, &)
      lock = account.try { |site| open_account_lock(site) }
      if lock.nil? || File.same?(held, lock.path)
        lock.try(&.close)
        return yield
      end
      begin
        lock.flock_exclusive { yield }
      ensure
        lock.close
      end
    end

    # The lock file for the inode this database opened (`@held_key`),
    # created on first use.
    #
    # Not the inode at `@path` now: after another file is renamed onto
    # `@path`, the truncate still goes through this connection's
    # descriptor, so a lock named for the new file would guard a file
    # this save does not write. A nil key is that case, once the
    # "held-key" step has let the key go, or an `.in_memory` session,
    # which opened no file. Either way there is no file of this
    # database's own to lock, and saving would write into a stranger's,
    # so this raises. `#save` refuses the same case earlier, ahead of
    # its prunes, and plan 285's A1 refuses a replaced file at the top of
    # `#save` and `#compact!`. This is the backstop under both.
    #
    # A lock file outlives its inode, and a new file can be given that
    # inode. The two then share an empty lock file, which is harmless:
    # the inode is free only once no connection holds the old file, so
    # nothing on it can still be saving.
    private def lock_path : String
      key = @held_key || raise NoFileHeldError.new(@path)
      self.class.lock_path_for_key(key)
    end

    # Where the mutex for the `.burl` at `path` lives, by the device and
    # inode there now. Public so a peer that wants to take the lock can
    # ask rather than assume, which is what
    # `backend/spec/concurrency_spec.cr` does when it stands in for the
    # other writer. A derivation copied into the spec could drift from
    # this one and leave the spec passing while it excluded nothing.
    def self.lock_path_for(path : String) : String
      key = file_key(path) || raise File::NotFoundError.new("Unable to stat", file: path)
      lock_path_for_key(key)
    end

    # The lock a burl from before plan 285's A2 takes for the `.burl` at
    # `path`: named by its realpath, so two hard links get two of them.
    # Taken first by `#with_exclusive_file` until the release that drops
    # it. It has to stay byte-for-byte what those builds compute, which
    # `backend/spec/concurrency_spec.cr` checks with a copy of their
    # derivation ("makes another process's save wait for a writer holding
    # only the realpath lock").
    protected def self.realpath_lock_path_for(path : String) : String
      dir = lock_dir
      Paths.make_dirs(dir, Paths::PRIVATE_DIR)
      File.join(dir, "#{Digest::SHA256.hexdigest(File.realpath(path))[0, 32]}.lock")
    end

    # The same `<dev>:<ino>` spelling and hash as `Instance.socket_path_for`,
    # so one notebook's lock and handoff socket share a stem in
    # `.lock_dir`.
    protected def self.lock_path_for_key(key : {UInt64, UInt64}) : String
      dir = lock_dir
      Paths.make_dirs(dir, Paths::PRIVATE_DIR)
      File.join(dir, "#{Digest::SHA256.hexdigest("#{key[0]}:#{key[1]}")[0, 32]}.lock")
    end

    # The same lock's name at the account's site (#416), or nil where the
    # account has no home or the site cannot be made. Public beside
    # `.lock_path_for` for its reason: a peer standing in for another
    # writer asks rather than re-deriving.
    def self.account_lock_path_for(path : String) : String?
      key = file_key(path) || raise File::NotFoundError.new("Unable to stat", file: path)
      account_lock_path_for_key(key)
    end

    protected def self.account_lock_path_for_key(key : {UInt64, UInt64}) : String?
      dir = account_lock_dir || return nil
      File.join(dir, "#{Digest::SHA256.hexdigest("#{key[0]}:#{key[1]}")[0, 32]}.lock")
    end

    # `.lock_dir` at the account's site (#416), made if missing, or nil
    # where the account has no home or the directory cannot be made. The
    # handoff socket's second site uses it too (`Instance.socket_dirs`).
    #
    # A directory once made is remembered (support2's Low 2 on #416), so
    # a save does not stat it every time; it is remembered by its path,
    # so a spec that moves the account home still gets the new one. One
    # that cannot be made is said once on stderr and skipped.
    def self.account_lock_dir : String?
      base = Paths.account_cache_dir || return nil
      dir = File.join(base, "locks")
      return dir if @@account_lock_dirs_made.includes?(dir)
      Paths.make_dirs(dir, Paths::PRIVATE_DIR)
      @@account_lock_dirs_made << dir
      dir
    rescue ex : File::Error
      Paths.warn_account_site_once("#{dir} could not be made (#{ex.os_error || ex.message})")
      nil
    end

    @@account_lock_dirs_made = Set(String).new

    # The account site's lock file, opened for `.with_account_lock`, or
    # nil (said once) when it cannot be. A directory `.account_lock_dir`
    # remembers making can have been emptied since -- the one-off clean of
    # ~/.cache/burl/locks plan 284 leaves to Paul is exactly that -- so a
    # missing one is made again before giving up.
    private def self.open_account_lock(site : String) : File?
      begin
        File.open(site, "a", perm: Paths::PRIVATE_FILE)
      rescue File::NotFoundError
        Paths.make_dirs(File.dirname(site), Paths::PRIVATE_DIR)
        File.open(site, "a", perm: Paths::PRIVATE_FILE)
      end
    rescue ex : File::Error
      Paths.warn_account_site_once("#{site} could not be opened (#{ex.os_error || ex.message})")
      nil
    end

    # Deliberately the same `XDG_CACHE_HOME`-or-`~/.cache` shape
    # `Settings` uses for `XDG_CONFIG_HOME`, rather than a second
    # convention.
    #
    # **This is the "when it does" this comment used to promise.** It
    # said macOS wants `~/Library/Application Support` and
    # `~/Library/Caches`, that burl did not do that anywhere yet, and
    # that when it did, this would "move with the rest rather than
    # having already moved on its own". #94 is that moment:
    # `Burl::Paths.cache_dir` now owns the decision for every base
    # directory burl uses, and the darwin arm lives there beside the
    # config and state ones instead of here on its own.
    #
    # Two burl versions that disagree about this directory would not
    # exclude each other, so it is a compatibility surface, not a detail
    # -- which is why #94 changed no answer on Linux. `Paths.cache_dir`
    # returns exactly what the two lines here returned.
    #
    # **This follows the environment, and #416 is why that is not the
    # whole lock.** Two processes with different `XDG_CACHE_HOME` get
    # two of these directories for one `.burl`, so `#with_exclusive_file`
    # also takes the inode's lock at `.account_lock_path_for_key`, which
    # no environment variable moves. This directory stays where it was so a burl
    # from before #416 and one from after it still meet here.
    def self.lock_dir : String
      File.join(Paths.cache_dir, "locks")
    end

    # ADR-0011's three steps, on an already-locked handle.
    #
    # Extracted from `#save` so `#compact!` can hold *one* lock across
    # `VACUUM` and this, rather than vacuuming outside the lock and then
    # taking it. That is not tidiness: `VACUUM` rewrites the whole
    # database file, so a vacuum landing between another process's
    # `page_count` read and its truncate is the same corruption
    # `wal_autocheckpoint=0` exists to prevent, arriving by a different
    # road. `flock` is not reentrant, so the pair must never both take
    # it — hence one taker, one worker.
    #
    # ## The window this leaves open, and why it is ordered this way
    #
    # An outside observer — `rsync`, a Drive client, `cp`, **and a second
    # burl process** — holds neither the `flock` nor any SQLite lock, and
    # reads the file in its own time.
    #
    # That last one was missing from this list until #311, and it is the
    # only observer the project actually ships. This paragraph was written
    # about backup tools, and reads as though the exposure were somebody
    # else's problem; ADR-0015's whole design is burl and `burl-mcp` on one
    # file, which puts a reader on the other side of this window by
    # default. `App#detect_external_change!` polls `#data_version` every
    # frame and reads every row on a note switch, so it samples this window
    # constantly rather than occasionally — measured live, two of seven
    # `burl-mcp` saves killed the editor with
    # `database disk image is malformed`, which is the same ~19% below,
    # collected by a different victim.
    #
    # SQLite's locking cannot help a reader here, and the reason is worth
    # having in front of anyone editing this method: the truncate and the
    # append are plain file operations SQLite never sees, so it has nothing
    # to serialise them against. Nor is the answer a shared `flock` on the
    # reader — that would make every save wait on the editor's frame loop,
    # and `flock` is not reentrant (see above). The reader's answer is to
    # expect the window and look again, which is what
    # `App#detect_external_change!` now does.
    #
    # From the checkpoint below to the last byte of the append, the file
    # on disk is *not* a valid polyglot: the checkpoint pushes fresh pages
    # over the front of the old tail, the truncate removes what is left of
    # it, and the write puts a new one back. Measured with a real `cp`
    # racing a save loop (ADR-0017): about a third of the copies taken
    # during that loop came back torn before the reordering below, about
    # a fifth after it.
    #
    # That window cannot be closed in place — the ZIP's End Of Central
    # Directory record lives at the very end of the file, so *any* update
    # has to rewrite the last bytes, and no ordering makes every
    # intermediate state readable. What can be done is to make it as
    # short and as rare as possible, which is what the two departures from
    # the naive sequence below are for; `#publish_copy_to` is where an
    # observer that needs a genuinely atomic file is sent instead.
    #
    # **The tail is built before the checkpoint**, not between the
    # `page_count` read and the truncate where it used to sit.
    # `tail_entries` reads every note body and is by far the slowest part
    # of this method, and it was inside the window for no reason: it reads
    # committed data through the connection, which a checkpoint does not
    # change.
    #
    # **`page_count` is still read after the checkpoint**, and that order
    # is load-bearing in the other direction. Reading it first would let a
    # commit from the other writer land in between, be flushed by our own
    # `TRUNCATE` checkpoint (which resets the WAL), and then be cut off
    # the end of the file by a truncate sized before it existed — the
    # `.burl` would keep a header claiming pages the file no longer holds.
    # Read after, the worst a late commit costs is a tail sitting past the
    # size the file's own header declares, which every ZIP reader rebases
    # around and SQLite never looks at.
    #
    # **The checkpoint's result row is read, and a blocked checkpoint
    # stops the sequence here** (ticket #320). See `CheckpointBusy` for
    # the whole argument; the one thing that belongs at this line is
    # *where* it raises. Before `page_count`, before the truncate, before
    # a single byte moves — so a save that cannot drain leaves the file
    # exactly as it found it: the previous tail, valid and merely stale,
    # rather than a fresh one stapled onto pages that are still in the
    # WAL. Everything below this point assumes the WAL drained, and every
    # one of those assumptions is wrong when it did not.
    private def rebuild_lean_tail(file : MainFile, session : Merkle::Session = @db) : Nil
      tail = ZipWriter.build(tail_entries(session), at: tail_timestamp(session))
      return if lean_tail_current?(file, tail, session)

      # On one checked-out connection, so a `WriteTransaction.with_busy_timeout`
      # scope reaches it: the checkpoint waits on the busy handler, and the
      # frame's autosave runs it under `with_busy_timeout(0)` (plan 285,
      # lane-autosavefreeze).
      busy, _log, _checkpointed = checkpoint_on(session)
      raise CheckpointBusy.new(@path) unless busy.zero?
      Database.at_window("save.after_checkpoint")
      page_count = session.scalar("PRAGMA page_count").as(Int64)
      page_size = session.scalar("PRAGMA page_size").as(Int64)
      true_size = page_count * page_size

      file.truncate(true_size)
      Database.at_window("save.after_truncate")
      file.write_at(true_size, tail)
    end

    # The checkpoint, on `session` itself when it is one connection (the
    # final save, `#write_original_on`), and otherwise on one checkout of
    # the pool, as `#save` has always done.
    private def checkpoint_on(session : Merkle::Session) : {Int64, Int64, Int64}
      case session
      in DB::Connection then checkpoint_through(session)
      in DB::Database   then session.using_connection { |conn| checkpoint_through(conn) }
      end
    end

    private def checkpoint_through(conn : DB::Connection) : {Int64, Int64, Int64}
      WriteTransaction.under_override(conn) do
        conn.query_one("PRAGMA wal_checkpoint(TRUNCATE)", as: {Int64, Int64, Int64})
      end
    end

    # Is the file already, byte for byte, what the sequence above would
    # write? Then writing it again would open the torn window for nothing.
    #
    # Three conditions, all of them necessary:
    #
    # - **The WAL is empty**, so every committed page is already in the
    #   main file. This is the one that keeps ADR-0015's promise that a
    #   `.burl` on its own is complete the moment a save returns: an
    #   attachment written since the last save changes no tail bytes and
    #   no page count, and skipping *that* would leave the file behind its
    #   own WAL. SQLite exposes no read-only frame count, so this asks the
    #   filesystem about `<path>-wal` — the same name SQLite derives.
    # - **The file is exactly `true_size + tail.size` long**, with no
    #   slack either side.
    # - **The bytes past `true_size` are the tail we just built.**
    #
    # With all three true, running the full sequence is provably a no-op:
    # a checkpoint of an empty WAL writes nothing, `page_count` cannot
    # have moved, and the truncate-and-append would put back the bytes
    # already there. This only ever fires because `#tail_timestamp` makes
    # the tail a function of the database's content rather than of the
    # clock; with a wall-clock timestamp in it, every save produced
    # different bytes for identical notes.
    #
    # The other writer can commit between the WAL check and the return,
    # and the answer stays safe: the file is left a complete, valid
    # polyglot that is stale by those frames, which is the ordinary
    # mid-session state ADR-0011 already designs for — and that writer
    # saves for itself.
    private def lean_tail_current?(file : MainFile, tail : Bytes, session : Merkle::Session = @db) : Bool
      wal = "#{@path}-wal"
      return false if File.exists?(wal) && !File.size(wal).zero?

      true_size = session.scalar("PRAGMA page_count").as(Int64) *
                  session.scalar("PRAGMA page_size").as(Int64)
      return false unless file.size == true_size + tail.size

      on_disk = Bytes.new(tail.size)
      file.read_at(true_size, on_disk)
      on_disk == tail
    end

    # ZIP stores DOS timestamps, which start in 1980 and run out in 2107.
    # Outside that range the packed fields are nonsense rather than
    # wrong-but-readable, so the clamp below is not defensive tidying.
    ZIP_EPOCH    = Time.utc(1980, 1, 1)
    ZIP_LAST_DAY = Time.utc(2107, 12, 31)

    # By `notes_updated_at_idx` (v36): without it, a scan of every note on
    # every save. The spec reads this constant's query plan; `Notes` owns
    # the statement (plan 2184 RECORDS-9d).
    TAIL_TIMESTAMP_SQL = Notes::TAIL_TIMESTAMP_SQL

    # The timestamp every tail entry carries: the newest `updated_at` in
    # the database, not the wall clock.
    #
    # It has to be derived from content for `#lean_tail_current?` to ever
    # be able to say yes, and that is the point — but it is also the more
    # honest answer of the two. The tail is a snapshot of the notes, and
    # "when were these notes last touched" is what a person unzipping a
    # `.burl` years later actually wants from a file date; "when did some
    # autosave tick happen" is not.
    private def tail_timestamp(db : Merkle::Session = @db) : Time
      newest = db.scalar(TAIL_TIMESTAMP_SQL).as(String?)
      return ZIP_EPOCH unless newest
      parsed = begin
        Time.parse_rfc3339(newest)
      rescue
        # schema.sql writes these itself, so a value this cannot parse
        # means somebody wrote the row by hand. Not worth failing a save
        # over.
        ZIP_EPOCH
      end
      parsed.clamp(ZIP_EPOCH, ZIP_LAST_DAY)
    end

    # Below this much reclaimable space, compaction is not worth a
    # whole-database rewrite: a session's worth of note edits frees a
    # few pages and reclaiming them would cost more than it saves. The
    # case this feature exists for -- a removed attachment -- is orders
    # of magnitude above it.
    COMPACT_MIN_BYTES = 1_048_576_i64

    # ...and it also has to be a meaningful *share* of the file, so a
    # 400 MB database carrying 2 MB of freelist is left alone. Both
    # conditions, not either: the byte floor stops pointless work on
    # small files, the ratio stops expensive work on large ones.
    COMPACT_MIN_RATIO = 0.25

    # ...but a share is the wrong test for a big file: 15% of a 400 MB
    # notebook is 62 MB of garbage, which the ratio above leaves in place
    # for good. So reclaimable bytes at or past this size fire the gate
    # whatever their share (Paul, 2026-11-24, REVIEW 1762 G: "Also
    # compact when the reclaimable bytes pass a size, e.g. 50 MB,
    # whatever the share"). A small file keeps the share rule alone.
    # 50 MiB, in the units of the byte floor above.
    COMPACT_SIZE_BYTES = 50_i64 * 1_048_576_i64

    # The rule of the gate that fires for `free` reclaimable bytes in a
    # database of `total` bytes: "size" (`min_size` or more, whatever the
    # share), "share" (`min_ratio` or more of the file), or nil. Below
    # `min_bytes` nothing fires, and `total` of 0 is nil. Pure, so the
    # numbers of a 400 MB notebook are specced without building one.
    # "size" wins when both would fire: it is the rule that explains a
    # share too small for the ratio.
    def self.compaction_rule(free : Int64, total : Int64,
                             min_bytes : Int64 = COMPACT_MIN_BYTES,
                             min_ratio : Float64 = COMPACT_MIN_RATIO,
                             min_size : Int64 = COMPACT_SIZE_BYTES) : String?
      return nil if free < min_bytes || total.zero?
      return "size" if free >= min_size
      return "share" if free.to_f / total.to_f >= min_ratio
      nil
    end

    # Retention policy (ticket #153, ADR-0026): how many 'history' roots
    # `#compact!` keeps, and how old the oldest may be. Both bounds, not
    # either -- the count stops a delete-happy afternoon pinning the
    # whole store forever, the age stops two hundred ancient snapshots
    # surviving on count alone. Retained history is *reachable*, so
    # `garbage_bytes` never counted it and these bounds are the only
    # thing standing between a `.burl` and monotonic growth.
    HISTORY_KEEP_COUNT    = 200
    HISTORY_KEEP_MAX_DAYS =  90

    # Checkpoint tiering (ADR-0026's proposed fourth kind, ticket #195):
    # how long a `kind = 'checkpoint'` root stays dense before being
    # thinned to one-per-day, how long it stays daily before being
    # thinned again to one-per-month, and the outer ceiling past which a
    # month's lone survivor is dropped outright. Unlike `HISTORY_KEEP_*`
    # above, these bound a *cascade* rather than a single delete -- see
    # `Merkle#prune_checkpoints!`. Starting numbers rather than measured
    # ones (48 hours to hold a fork day open for an exact-match drain
    # without needing convergence, a year of daily granularity, a decade
    # of monthly), overridable per call exactly as `HISTORY_KEEP_*` are.
    CHECKPOINT_DENSE_HOURS       =   48
    CHECKPOINT_DAILY_KEEP_DAYS   =  365
    CHECKPOINT_MONTHLY_KEEP_DAYS = 3650

    # How long a discovered source's `import:<id>:consumed` record
    # survives without being superseded (ticket #392). Deliberately the
    # same number as `CHECKPOINT_DAILY_KEEP_DAYS` rather than one of its
    # own: past that window the checkpoints such a record would be
    # drained against are themselves down to one a month, so a record
    # older than it is outliving the history it exists to improve on.
    # `Merkle#retirable_consumed_records` carries the argument, and why
    # the population this bounds is only ever the sources that never
    # came back.
    CONSUMED_KEEP_DAYS = CHECKPOINT_DAILY_KEEP_DAYS

    # Pages SQLite has freed but kept -- a removed attachment's blob,
    # mostly -- expressed as the bytes they occupy in the file.
    #
    # This is the measurement `#save` cannot make use of: `#save`
    # truncates to `page_count * page_size`, and `page_count` *counts*
    # freelist pages, so the truncate reclaims exactly none of this. A
    # 40 MB attachment added and removed leaves a 40 MB file with 40 MB
    # of nothing in it, forever, until something vacuums.
    def reclaimable_bytes : Int64
      free_pages = @db.scalar("PRAGMA freelist_count").as(Int64)
      free_pages * @db.scalar("PRAGMA page_size").as(Int64)
    end

    # Superseded objects in the Merkle store: every note edit writes a new
    # object for that note and for each of its ancestors, and the previous
    # ones stay until nothing names them (ADR-0016 part 5, ticket #45).
    #
    # These are not on the freelist -- they are live rows -- so
    # `#reclaimable_bytes` above cannot see them, and `#compact!` gives
    # them back only because it collects them first.
    #
    # "Rows", not "bodies", and the distinction is what ticket #194 was:
    # the `object_edges` that cascade away with those objects outweigh
    # their bodies on a block-heavy file, and while this counted only
    # bodies the gate below under-reported by 4.6x and never fired. See
    # `Merkle#garbage_bytes`.
    # `at` is the clock `Merkle#garbage_bytes` rate-limits its root-loss
    # walk by (#573); only specs pass it.
    def garbage_bytes(at : Time = Time.utc) : Int64
      @merkle.garbage_bytes(at)
    end

    # Both PRAGMAs in `#reclaimable_bytes` are header reads rather than
    # scans, and that used to be the whole of this method's cost. It is
    # not any more: `#garbage_bytes` walks the object graph with a
    # recursive CTE, because object churn is now a second thing that
    # bloats a `.burl` and a gate that could not see it would never fire
    # for a file whose only bloat was history.
    #
    # That ordering trap is worth stating, since getting it wrong is
    # silent: garbage collection only *creates* freelist pages, so a
    # `#needs_compaction?` that measured the freelist alone would answer
    # "no", the collector would never run, and the store would grow
    # without bound while the gate kept saying the file was fine.
    #
    # The cost is measured, not assumed, and the first measurement
    # expired. **8.6 ms** over a 500-note file became **~7.6 s** over
    # #569's 4000-note, 185 MB one, on every autosave, with the answer 0
    # (#573): the walk is proportional to the whole store, and every
    # checkpoint keeps its history reachable. `Merkle#garbage_bytes` now
    # remembers its answer and brings it up to date from what changed,
    # walking the whole graph only when a root has gone away or the
    # store was rewritten underneath it -- which is exactly when garbage
    # can appear, so the trap above stays covered. Across a lost root it
    # is up to `Merkle::GARBAGE_REWALK_WINDOW` late: that walk is
    # rate-limited, because checkpoint tiering can retire a root on most
    # saves. Late, never not at all.
    # `backend/db/garbage_gate_bench.cr` measures both paths by size.
    #
    # ## `walk: false`, and the trap it reopens a little
    #
    # Even remembered, the *first* ask on a handle walks, and burl-ui
    # asked it on the frame: the first autosave after the first edit
    # froze one frame for 847.7 ms on a copy of burl.burl (116 MB,
    # 118,182 objects), 5.87 s after Escape, and a second edit's autosave
    # 43.0 ms (2026-09-26). Paul's ruling: the autosave never walks, and
    # the walk moves to the quit, after the window has gone. So
    # `walk: false` counts the garbage it already knows
    # (`Merkle#known_garbage_bytes`) and **none at all when that is
    # nothing** -- a cold handle, or a memo a lost root has invalidated.
    #
    # **The trap above, narrowed rather than closed.** A burl-ui session
    # that is killed, crashes, or quits with `save_on_close` off never
    # reaches the walking ask, so history-only bloat is never compacted
    # by that session; the gate answers from the freelist alone, which
    # is exactly the silent failure #194 was. A clean quit catches it,
    # and every later session's quit gets another chance. Every caller
    # but the autosave keeps the default and walks.
    #
    # The answer is kept in `#last_needs_compaction` on the way out
    # (#563). Only the answer -- the thresholds it was taken against are
    # arguments, and a caller that passed its own would make a
    # remembered pair of them a thing to keep in sync for no reader.
    def needs_compaction?(min_bytes : Int64 = COMPACT_MIN_BYTES,
                          min_ratio : Float64 = COMPACT_MIN_RATIO,
                          at : Time = Time.utc,
                          walk : Bool = true,
                          min_size : Int64 = COMPACT_SIZE_BYTES) : Bool
      rule = measure_compaction_rule(min_bytes, min_ratio, at, walk, min_size)
      @last_compaction_rule = rule
      @last_needs_compaction = !rule.nil?
    end

    # Which rule made `#needs_compaction?` say yes the last time it was
    # asked: "size" or "share" (`Database.compaction_rule`), nil when it
    # said no or was never asked. Read back like `#last_needs_compaction`,
    # for `burl-backend stats`, which prints it.
    getter last_compaction_rule : String?

    private def measure_compaction_rule(min_bytes : Int64,
                                        min_ratio : Float64,
                                        at : Time,
                                        walk : Bool,
                                        min_size : Int64) : String?
      # Nothing on disk is nothing to compact -- an `.in_memory`
      # session, or a file deleted out from under a running app. Same
      # guard `#save` makes, and asked first so the PRAGMAs below are
      # not run for a database that could not be rewritten anyway.
      return nil unless File.exists?(@path)
      garbage = walk ? garbage_bytes(at) : (@merkle.known_garbage_bytes(at) || 0_i64)
      free = reclaimable_bytes + garbage
      return nil if free < min_bytes
      total = @db.scalar("PRAGMA page_count").as(Int64) *
              @db.scalar("PRAGMA page_size").as(Int64)
      Database.compaction_rule(free, total, min_bytes, min_ratio, min_size)
    end

    # How many checkpoint roots the tiering policy would retire right
    # now (ticket #446). `Merkle#retirable_checkpoints` carries the
    # argument for why this question exists beside `#needs_compaction?`
    # rather than inside it; the short version is that the two gates
    # guard costs an order of magnitude apart and only one of them can
    # be asked about bytes without asking about its own effect.
    def retirable_checkpoints(dense_hours : Int32 = CHECKPOINT_DENSE_HOURS,
                              daily_keep_days : Int32 = CHECKPOINT_DAILY_KEEP_DAYS,
                              monthly_keep_days : Int32 = CHECKPOINT_MONTHLY_KEEP_DAYS) : Int64
      @merkle.retirable_checkpoints(dense_hours, daily_keep_days, monthly_keep_days)
    end

    # Run the checkpoint cascade if it has anything to retire, and
    # report how many rows went. `#save` calls this; ticket #446 is why.
    #
    # ## Why `#save` and not the autosave tick
    #
    # `#save` is the one place every writer in the project passes
    # through -- `App#save_or_compact!` and `#shutdown!`, `burl-mcp`'s
    # tool writes, the CLI's verbs, `serve/host.cr`'s drain, and
    # `Import.apply!`'s save of the copy. Hanging maintenance off the
    # UI's tick instead would have left a notebook that is only ever
    # written by an assistant growing exactly as it does today, and this
    # repo's own `burl.burl` is that notebook.
    #
    # Before the file work rather than inside it, and that ordering is
    # load-bearing: `#rebuild_lean_tail`'s `wal_checkpoint(TRUNCATE)` is
    # what puts these deletes into the `.burl` itself, so a prune after
    # it would sit in the WAL until something else flushed.
    #
    # ## Why a refused pass is not a failed save
    #
    # `Merkle#prune_checkpoints!` opens a write window, so a peer
    # holding the file's write lock can refuse it (`WriteRefused`,
    # #315) -- and a `#save` that has never raised that must not start,
    # because the callers that rescue it are shaped for a *write of the
    # user's own*, not for housekeeping. Nothing is lost by deferring:
    # the pass is idempotent, the cutoffs are wall-clock rather than
    # cursor-based, and there is always a next save. The rescue is
    # `WriteRefused` alone and deliberately not `SQLite3::Exception`,
    # for the reason that type exists at all -- a bare rescue here would
    # swallow burl's own bugs in the cascade and report them as a quiet
    # file that never shrinks, which is the failure this ticket already
    # is.
    def prune_checkpoints_if_due!(dense_hours : Int32 = CHECKPOINT_DENSE_HOURS,
                                  daily_keep_days : Int32 = CHECKPOINT_DAILY_KEEP_DAYS,
                                  monthly_keep_days : Int32 = CHECKPOINT_MONTHLY_KEEP_DAYS) : Int64
      return 0_i64 if retirable_checkpoints(dense_hours, daily_keep_days,
                        monthly_keep_days).zero?
      begin
        @merkle.prune_checkpoints!(dense_hours, daily_keep_days, monthly_keep_days)
      rescue WriteRefused
        0_i64
      end
    end

    # How many consumed records the age bound would retire right now
    # (ticket #392) -- `#prune_consumed_records_if_due!`'s gate, and the
    # same shape as `#retirable_checkpoints` above for the same reason:
    # the pruning is cheap and the question that starts it must not be
    # a question about its own result.
    def retirable_consumed_records(max_age_days : Int32 = CONSUMED_KEEP_DAYS) : Int64
      @merkle.retirable_consumed_records(max_age_days)
    end

    # Age out the consumed records nothing has superseded, and report
    # how many went. `#save` calls this beside
    # `#prune_checkpoints_if_due!`, which is what Paul's "pruned with
    # the checkpoints" means mechanically -- the two are separate passes
    # over separate populations with separate clocks, and folding them
    # into one gate would mean a count that could not say which of the
    # two had work.
    #
    # The `WriteRefused` rescue is `#prune_checkpoints_if_due!`'s, for
    # its reason: housekeeping a peer's write lock turned away is
    # deferred to the next save, never a failure of the save.
    def prune_consumed_records_if_due!(max_age_days : Int32 = CONSUMED_KEEP_DAYS) : Int64
      return 0_i64 if retirable_consumed_records(max_age_days).zero?
      begin
        @merkle.prune_consumed_records!(max_age_days)
      rescue WriteRefused
        0_i64
      end
    end

    # Hand the freelist back to the filesystem: a full `VACUUM`, then
    # the ordinary `#save` sequence (ADR-0014).
    #
    # `VACUUM` rather than `PRAGMA auto_vacuum = INCREMENTAL` plus
    # chunked `incremental_vacuum` calls, which would be the cheaper
    # steady-state answer and is genuinely attractive for a 60fps app.
    # It is not an alternative here, it is a *later* step: `auto_vacuum`
    # can only be set before a database's first table is created, so
    # every `.burl` in existence -- every one this repo has ever written
    # -- can adopt it only by being fully vacuumed first. Building the
    # full vacuum is therefore the prerequisite either way, and it is
    # the only one of the two that helps a file that already exists.
    #
    # `#save` afterwards is not optional and not a convenience:
    # `VACUUM` rewrites the database, which changes the page count,
    # which invalidates the lean tail (ADR-0011's iron rule -- any write
    # that grows or reshapes the database clobbers it). In WAL mode the
    # vacuumed pages land in the WAL and the file itself does not shrink
    # until something checkpoints; `#save`'s `wal_checkpoint(TRUNCATE)`
    # plus truncate-to-page-count is precisely that something, and the
    # append puts a fresh, valid tail back on the end. A bare `VACUUM`
    # here would leave a `.burl` that is not a polyglot.
    #
    # Cost is a whole-database rewrite through a temporary file (in
    # `SQLITE_TMPDIR`/`TMPDIR`, needing room for a second copy), so this
    # is a "when the file is measurably bloated" operation, never a
    # per-write one -- see `#needs_compaction?` and
    # `backend/db/compact_perf_bench.cr` for what it actually costs.
    # `VACUUM` and the save it forces are one locked unit, not a vacuum
    # followed by a call to `#save` — see `#with_exclusive_file` for why
    # a vacuum outside the lock is as dangerous as an unserialised
    # checkpoint.
    #
    # ## Where Merkle garbage collection lives, and why it is here
    #
    # Inside this method, immediately before the `VACUUM` -- not on a timer
    # of its own and not beside this (ADR-0016 part 5, ticket #45). Since
    # plan 247 it runs just before the `flock` rather than inside it, in
    # batches; the comment at the call says why. Three things put it
    # exactly here:
    #
    # - Deleting object rows gives back **no bytes**. It moves pages onto
    #   the freelist, which is precisely the state ADR-0014 was written
    #   about, and only the `VACUUM` below turns those pages back into
    #   file size. A collector that ran anywhere else would leave the
    #   file exactly as large and the freelist larger.
    # - This is already the "the file is measurably bloated" moment.
    #   `#needs_compaction?` counts unreachable objects toward the same
    #   two thresholds, so history that has grown into real space is one
    #   of the things that brings us here in the first place.
    # - `VACUUM` cannot run inside a transaction, and the collector's
    #   batches are each committed before it, so the two compose without
    #   either one having to know about the other's locking.
    #
    # What survives a collection is what some row in `merkle_roots`
    # reaches: the live tree always, plus every fork point a sync peer
    # pinned. History nobody named is what gets reclaimed, which is the
    # only definition of garbage that does not require guessing.
    #
    # It is not free, and the collection is the expensive half rather than
    # the vacuum: measured over a store with 10,848 unreachable objects
    # (~15 MB), 1150 ms to collect and 49 ms to vacuum and save, taking
    # the file from 17.2 MB to 1.6 MB. That is roughly 100 us per object
    # freed, so the cost is proportional to the garbage rather than to the
    # database -- which is why the gate above measures the garbage.
    # History pruning sits immediately before the collection, because
    # dropping a `'history'` root frees nothing by
    # itself -- it makes objects collectable, `gc!` makes them freelist
    # pages, and the `VACUUM` makes those pages bytes. Three steps, one
    # composition, each useless without the next (ADR-0026; the
    # gc!/VACUUM half of that argument is ADR-0014's, above).
    #
    # Checkpoint pruning composes into the identical explanation and sits
    # right beside history pruning for it: `Merkle#prune_checkpoints!`
    # also only drops or collapses *names*, so it is exactly as useless
    # without the `gc!`/`VACUUM` that follow, and exactly as safe to run
    # before them -- collapsing a bucket to its newest survivor never
    # touches the live root or a sync pin, the same way history pruning
    # never does (ADR-0026's proposed fourth-kind amendment, ticket
    # #195).
    #
    # `checkpoint_now` is `Merkle#prune_checkpoints!`'s `now`, for a spec.
    #
    # `identity_prune: false` skips `Identity::Prune`, and only burl-ui's
    # autosave passes it. That compaction runs on the UI thread, and the
    # prune checks a signature per identity row: about 2 ms on burl.burl,
    # but 24 s with 100,000 junk rows (measured 2026-11-30). Every other
    # compaction prunes, including burl-ui's on close, after the window
    # has gone.
    def compact!(history_keep : Int32 = HISTORY_KEEP_COUNT,
                 history_max_age_days : Int32 = HISTORY_KEEP_MAX_DAYS,
                 checkpoint_dense_hours : Int32 = CHECKPOINT_DENSE_HOURS,
                 checkpoint_daily_keep_days : Int32 = CHECKPOINT_DAILY_KEEP_DAYS,
                 checkpoint_monthly_keep_days : Int32 = CHECKPOINT_MONTHLY_KEEP_DAYS,
                 consumed_keep_days : Int32 = CONSUMED_KEEP_DAYS,
                 checkpoint_now : String = "now",
                 identity_prune : Bool = true) : Nil
      # `#save`'s argument, in a method whose composition is even less
      # tolerant of an insertion: the span brackets the whole body, so
      # the refusal, the counter and the six-step sequence inside the
      # lock are in the order and the condition they were in before.
      Trace::Db.span("burl.db.compact", self) do |span|
        # Moved away or deleted: refused -- see `#save`.
        raise PathEmptyRefused.new(@path) if path_empty?
        raise NotFoundError.new(@path) unless File.exists?(@path)
        # A replaced file writes nothing -- see `#save`.
        raise ReplacedRefused.new if replaced?
        # Open 360: a held pool writes nothing -- see `#save`.
        raise HeldElsewhereRefused.new if held?
        # A damaged pool writes nothing either -- see `#save`.
        damaged.try { |reason| raise DamagedRefused.new(reason) }
        # Nor a file not writable on disk -- see `#save`.
        raise UnwritableRefused.new if SchemaKnowledge.unwritable?(@db)
        # Nor a pool refused because a newer burl upgraded the file -- see `#save`.
        raise NewerFileRefused.new if SchemaKnowledge.refused_while_open?(@db)
        # #563, outside `#with_exclusive_file` for `#save`'s reason: the
        # prune/prune/prune/gc/VACUUM/rebuild sequence inside the lock is
        # one composition where each step is useless without the next, and
        # a counter has no business between any two of them. Above the
        # lock it cannot reorder anything, and it cannot raise.
        @compactions_issued += 1
        # `#saved_root`, read before the lock as `#save` reads it.
        at = db_now?
        root = live_root?
        # Two `stat`s rather than the eight PRAGMAs §2 rations, and they
        # are the measurement this span exists for: what the VACUUM gave
        # back. Read here and below rather than through
        # `ConnectionState`, which reports one state and not a
        # difference. Outside the lock for the counter's reason -- it
        # takes nothing, touches no SQLite state and cannot raise on a
        # file the refusal above has just proved exists.
        before = span.recording? ? File.size(@path).to_i64 : nil
        # Plan 247, COMPACTMCP: a writer that waited out busy_timeout
        # behind this run can tell it lost to a compaction
        # (`#compacting_elsewhere?`), and say so.
        with_compacting_marker do
          # The prunes and the collection run before the save flock, not
          # inside it (plan 247, COMPACTMCP). They are row writes like any
          # other writer's, and the flock never excluded those: it guards
          # the file rewrite below. `Merkle#gc!` is safe beside other
          # writers by its own check (`data_version`), and in batches it
          # took 11 s on a copy of burl.burl, a wait no other burl's save
          # should sit behind. The order of the steps is unchanged.
          @merkle.prune_history!(history_keep, history_max_age_days)
          Conflicts.prune_undo!(self, history_max_age_days)
          @merkle.prune_checkpoints!(checkpoint_dense_hours, checkpoint_daily_keep_days,
            checkpoint_monthly_keep_days, checkpoint_now)
          # #392's age bound, here as well as on `#save` for
          # `#prune_history!`'s reason: this is already the moment the
          # file is being rewritten, and a name dropped anywhere else
          # frees nothing until a `gc!`/`VACUUM` follows it.
          @merkle.prune_consumed_records!(consumed_keep_days)
          # REVIEW 1989, I1: identity rows that verify against nothing.
          # Here for the prunes' reason, since the VACUUM below is what turns
          # their pages back into bytes. It checks a signature per row with
          # no write lock held; `Identity::Prune` says why that is safe.
          Identity::Prune.run!(@db) if identity_prune
          @merkle.gc!
          with_exclusive_file do |file|
            # Plan 247 S1: FTS5 merges its segments lazily, so the index
            # an autosave-fed notebook carries is ~2.4x its optimal size
            # (2,218 pages against 1,462 on a 405 MB copy, 2026-11-24).
            # Here, and not on the autosave tick, because the merge of a
            # large index can take seconds on the one UI thread; compaction
            # is already the moment a rewrite is expected, and the VACUUM
            # below hands the freed pages back to the file.
            @db.exec "INSERT INTO notes_fts(notes_fts) VALUES('optimize')"
            @db.exec "VACUUM"
            rebuild_lean_tail(file)
          end
        end
        @saved_root = root
        @saved_at = at
        if start_bytes = before
          span.attributes["burl.db.file_bytes_before"] = start_bytes
          span.attributes["burl.db.file_bytes_after"] = File.size(@path).to_i64
        end
      end
    end

    # Rewrite the tree to match the root named `name` — a retained
    # `'history'` snapshot or a sync pin — returning the name of the
    # snapshot taken of the tree it replaced, so a revert is itself
    # always revertible. The verb of ticket #153; `Burl::Checkout` owns
    # the mechanics and the guarantees.
    #
    # An ordinary write from the file's point of view: the autosave/save
    # cycle owns the WAL and the lean tail afterwards, exactly as it does
    # for any other mutation.
    def revert_to!(name : String) : String
      Checkout.revert!(self, name)
    end

    # Drain a published copy's changes back into this database — the
    # reintegration verb of ticket #149. `Burl::Import` owns the
    # preconditions, the merge tiers and the conflict queue; see its
    # module comment for the whole story.
    #
    # An ordinary write from the file's point of view, exactly as
    # `#revert_to!` is: the autosave/save cycle owns the WAL and the
    # lean tail afterwards.
    #
    # `origin` names the machine a carried shortcut points into (ADR-0055):
    # a pull passes the host it fetched from, and without it the drain
    # uses the copy's file name.
    #
    # `from_network` is a copy that arrived over the network (`POST
    # /receive`), which is refused unless it is at this build's format.
    def import_from!(source_path : String, origin : String? = nil,
                     from_network : Bool = false, rebuild_record : Bool = false) : Import::Result
      Import.apply!(self, source_path, origin: origin, from_network: from_network, rebuild_record: rebuild_record)
    end

    # What `#import_from!` *would* do, having done none of it (#149).
    #
    # Not a write at all from this file's point of view — no WAL, no
    # save, no lean tail — which is the one property the whole method
    # exists for. `Burl::Import.report` gets there by draining onto a
    # `VACUUM INTO` mirror of this database and describing what happened
    # there; see its module comment for why that rather than a second
    # differ.
    #
    # Here beside `#import_from!` for that method's reason: a caller
    # holding a `Database` should not have to know which module
    # implements a verb.
    def import_report(source_path : String) : Import::Report
      Import.report(self, source_path)
    end

    # `#import_report` on a person's say for a copy that does not match
    # its own record (plan 2542 REBUILDWAY): the report, and whether the
    # copy's record was rebuilt for it.
    def import_report_rebuilt(source_path : String) : {Import::Report, Bool}
      Import.report_rebuilt(self, source_path)
    end

    # The conflict queue a drain left behind, and the two verbs over it
    # (#149). `Burl::Conflicts` owns the reasoning; these are here for
    # the same reason `#import_from!` is, which is that the UI and the
    # MCP server hold a `Database` and should not have to know which
    # module implements a verb.
    #
    # `#pending_conflict_count` is a COUNT and `#pending_conflicts` is
    # not: the footer asks how many every frame, and answering that by
    # building the list would resolve three store objects per row, per
    # frame, to render one number.
    def pending_conflicts : Array(Conflicts::Pending)
      Conflicts.pending(self)
    end

    def pending_conflict_count : Int32
      Conflicts.pending_count(self)
    end

    def resolve_conflict!(id : Int64, resolution : Conflicts::Resolution,
                          edited_text : String? = nil) : Nil
      Conflicts.resolve!(self, id, resolution, edited_text)
    end

    # The *other* conflict queue and its one verb (#338).
    #
    # Here beside the three above for their reason -- a caller holding a
    # `Database` should not have to know which module implements a verb
    # -- and separate from them because they are separate mechanisms
    # answering separate questions. `Burl::WriteConflicts`' module
    # comment is where the difference is argued; the short version is
    # that these rows are queued by a *live* merge between two writers on
    # this open file, are anchored to a block rather than to an import,
    # and are answered one line at a time in the body editor's gutter
    # rather than in a modal.
    #
    # `#write_conflict_count` is a COUNT and `#write_conflicts` is not,
    # `#pending_conflict_count`'s reason exactly: the footer asks how
    # many every frame and must not pay for anybody's text to render one
    # number. `#write_conflicts_for_note` is the third shape because the
    # gutter's question is per note, and asking it file-wide would make
    # opening a small note cost the size of the whole queue.
    def write_conflicts : Array(WriteConflicts::Pending)
      WriteConflicts.pending(self)
    end

    def write_conflicts_for_note(note_id : Int64) : Array(WriteConflicts::Pending)
      WriteConflicts.pending_for_note(self, note_id)
    end

    def write_conflict_count : Int32
      WriteConflicts.pending_count(self)
    end

    # Lines in the whole file carrying a live remark, for the footer
    # beside `#write_conflict_count` (plan 185 S2a).
    def remarked_line_count : Int32
      Annotations.new(db).remarked_line_count
    end

    def resolve_write_conflict!(block_stable_id : String,
                                resolution : WriteConflicts::Resolution,
                                version : Int32? = nil,
                                edited_text : String? = nil) : Nil
      WriteConflicts.resolve_line!(self, block_stable_id, resolution, version, edited_text)
    end

    # Writes the whole database out to a second path, leaving this one
    # open, connected and unchanged -- the "Save a copy..." menu entry.
    #
    # `VACUUM INTO`, not "close, copy the file, reopen". That choice was
    # the open question in this item and it was settled by reading
    # `#save` above rather than guessing: `#save`'s three steps
    # (checkpoint, `truncate` to the page-derived size, append a tail)
    # all name `@path` specifically, and the truncate is destructive to
    # whatever is at the end of that file. There is no way to point that
    # sequence at another path without either parameterising `@path`
    # through it -- one method that sometimes writes the live file and
    # sometimes doesn't -- or tearing down the live connection to copy
    # the bytes, which would put the app through an open/close cycle
    # (and a window where the file on disk is the only copy of anything
    # unflushed) purely to produce a backup.
    #
    # `VACUUM INTO` is SQLite's own answer to exactly this: it writes a
    # fresh, defragmented database at `path` from a read transaction on
    # the current connection. Nothing about `@path`, the WAL, or the
    # connection pool is touched, and the copy sees committed WAL
    # content without needing a checkpoint first (verified in
    # `backend/spec/database_spec.cr`, which copies without checkpointing
    # and reads the rows back).
    #
    # The output is exactly `page_count * page_size` bytes with no
    # trailing slack, so the lean tail goes straight on the end the same
    # way `#save` appends it -- and the copy is a valid `.burl`
    # polyglot, not a bare SQLite file, from the moment this returns.
    #
    # Refuses to overwrite. A copy is a backup; silently replacing an
    # existing file with one is the single worst thing this method could
    # do, and `VACUUM INTO` itself refuses too (the explicit check is
    # what turns that into burl's own error rather than a raw SQLite
    # one). `#publish_copy_to` is the sibling that *does* replace, for
    # the one case where repeatedly overwriting one path is the point.
    #
    # A refusal to overwrite is only worth having if a failed attempt
    # leaves nothing to refuse over, which until #223 it did not: a raise
    # anywhere past the `VACUUM INTO` left the half-written file at the
    # destination, and the retry the user then made at the same path was
    # turned away by this very check, on the strength of the wreck the
    # first attempt had left there. `#write_polyglot_copy` unmakes what
    # it could not finish; see it for why the fix is that and not the
    # temporary-then-rename its sibling uses.
    #
    # **Stamps a fork point, like its sibling** (#195). It did not, and
    # that made the copy this menu entry produces the one kind of `.burl`
    # reintegration refuses: every drain needs an agreed base, only a
    # stamp recorded one, and only `#publish_copy_to` stamped — which
    # nothing outside the specs and `play.cr` calls. So *Save a copy...*
    # wrote a file that could never be drained back, and said so with a
    # message about `is_copy` rows that no user could act on.
    #
    # The stamp is not bookkeeping for its own sake. Measured on this
    # repo's own `burl.burl`: **one** row in `merkle_roots`, the live
    # one. Nothing names the tree a copy forked from, so once both sides
    # move on the fork tree is an unnamed object waiting for the next
    # `#compact!` — and a base that may or may not still exist is not a
    # base. Naming it is what makes the drain a promise rather than a
    # race, and it costs one root: the *intermediate* trees stay
    # collectable, which is the whole reason `#compact!`'s history policy
    # exists.
    #
    # ## …except from a session with no home (#220)
    #
    # `nil` back, and a plain unstamped `.burl`, when this is the
    # `.in_memory` session. A lineage has two halves and they have to
    # outlive each other: the `is_copy = 1` row in the copy, and the
    # `is_copy = 0` row plus the `fork:<copy_id>` pin *here*. An
    # in-memory database cannot keep its half — the UI's *Save as…* is
    # what calls this, and it closes the session moments later
    # (`App#save_as!` → `#open_database!` → `#close`), taking the row and
    # the pin with it. Nothing is left that could ever be the other end
    # of the drain.
    #
    # What that cost, before this returned early: the file the user is
    # now working in — their main `.burl`, born from the empty-state
    # session `burl` opens with when launched with no argument — carries
    # `is_copy = 1` for an orphan lineage **for the rest of its life**,
    # and `VACUUM INTO` copies that row into everything ever saved from
    # it. So the *next* Save as… produces a file with two rows claiming
    # to be the copy, and draining it home is refused with
    # `ambiguous source: 2 rows claim to be the copy` while the other
    # direction still works through `.discover_base` — one Save as… from
    # the user's point of view, and reintegration already asymmetric.
    #
    # Not a raise, because *Save as…* on a never-saved session is the
    # ordinary way an in-memory session gets a file and must keep
    # working. Nothing is lost by the missing stamp: the session does not
    # stay behind to be drained into, it *becomes* the file.
    def save_copy_to(path : String) : String?
      Trace::Db.span("burl.db.snapshot", self,
        Burl::OTel::Attributes{"burl.db.verb" => "save_copy"}) do |span|
        raise AlreadyExistsError.new(path) if File.exists?(path)
        # `return write_polyglot_copy(path)` until #333 gave that method a
        # return value: an in-memory database has no lineage to stamp, and
        # this verb's `String?` is the copy id or nothing.
        if in_memory?
          write_polyglot_copy(path)
          # The size is written in both arms rather than once after the
          # `if`, because the early `return` is load-bearing here (#333)
          # and rewriting it into an expression to save a line would be
          # changing control flow for a telemetry field. A `return` out
          # of this block still ends the span: `Tracer#span` finishes and
          # sinks it in an `ensure`.
          note_snapshot_bytes(span, path)
          return nil
        end
        copy_id = stamp_fork!(path) { |id, based| write_polyglot_copy(path, mark_copy: id, based: based) }
        note_snapshot_bytes(span, path)
        copy_id
      end
    end

    # The one measurement a `burl.db.snapshot` span is for: how big the
    # file it just wrote is. A `stat`, not a PRAGMA, so it is nothing
    # like ADR-0044 §2's rationed connection state -- and it is skipped
    # entirely when the span is not recording.
    private def note_snapshot_bytes(span : Burl::OTel::Span, path : String) : Nil
      return unless span.recording?
      span.attributes["burl.db.snapshot_bytes"] = File.size(path).to_i64
    end

    # Mint a copy id, record the fork point, pin the tree it names, and
    # let the caller write the bytes. Shared by `#save_copy_to` and
    # `#publish_copy_to` so that "burl produced this file" means exactly
    # one thing to `Import` no matter which verb produced it.
    #
    # Row and pin are written *before* the block so the copy carries both
    # inside itself; both are rolled back if the write fails, because a
    # home claiming a copy that never existed holds a pin nothing can
    # ever retire — the unreachable-forever leak ADR-0026 warns about.
    #
    # **The rollback was the only thing that made them one unit, and a
    # rollback only runs when the block raises (#347).** Until then these
    # were two separately autocommitted writes: the `published_copies`
    # INSERT here, and a `merkle_roots` pin in a transaction of
    # `Merkle#pin!`'s own. A refusal on the *second* one -- burl-mcp
    # holding the write lock past `busy_timeout` in the gap -- leaves a
    # fork row with no GC root behind it, and it leaves it by raising out
    # of a method that has not reached its `begin` yet, so nothing undoes
    # the first write either. The rollback pair had the mirror-image hole:
    # a refused unpin left the row, a refused delete left the pin.
    #
    # Both pairs are one window now, so each is all-or-nothing and a
    # refusal is a `WriteRefused` the caller can act on rather than a half
    # state nobody can see. `@merkle.on_connection` is what puts the pin
    # inside this window rather than in one of its own: a nested
    # `WriteTransaction.open` takes a second connection out of the pool
    # and then asks it for the write lock this window is holding, so it
    # blocks for the full five-second `busy_timeout` and raises
    # `WriteRefused` -- "database is locked", naming another program when
    # the other program is this one. Measured; `Merkle#on_connection`
    # carries the numbers and `write_audit_spec.cr` asserts it.
    #
    # The block is deliberately **outside** the window. It is the actual
    # file publication -- `VACUUM INTO`, a WAL checkpoint, a truncate and
    # an ADR-0011 tail rewrite, against a second path -- and holding the
    # write lock across it would serialise every writer in the process on
    # a whole-file copy. What has to be atomic is the pair of rows, not
    # the megabytes.
    #
    # **Both callers must have a home that outlives the copy**, which is
    # the mirror of that rule and what #220 was: a row and a pin written
    # into a `.in_memory` database are gone the moment it closes, leaving
    # the copy stamped for a lineage with no other end. `#save_copy_to`
    # checks `in_memory?` and declines rather than passing through here.
    # `#publish_copy_to` does not check, and today it cannot need to —
    # nothing reaches it from an in-memory session (`play.cr` is its only
    # caller outside the specs, on a file it just created) — so the guard
    # would be a claim about a call that does not exist. If one appears,
    # it belongs here rather than in a second copy of the check.
    private def stamp_fork!(path : String, &) : String
      copy_id = Copies.new_id
      fork_root = @merkle.root_hash
      WriteTransaction.open(@db) do |conn|
        Copies.record!(conn, copy_id, fork_root, is_copy: false)
        @merkle.on_connection(conn) { @merkle.pin!("fork:#{copy_id}", fork_root) }
      end
      begin
        yield copy_id, ->(taken : String) { rebase_fork!(copy_id, taken) unless taken == fork_root }
      rescue ex
        # The undo is a window too, so the pin and the row go together or
        # not at all -- the same guarantee the pair above needs, in the
        # direction that removes them.
        begin
          WriteTransaction.open(@db) do |conn|
            @merkle.on_connection(conn) { @merkle.unpin!("fork:#{copy_id}") }
            Copies.forget!(conn, copy_id)
          end
        rescue SQLite3::Exception
          # The undo was refused as well. Both rows then survive
          # *together* -- which is what the window buys -- so home claims
          # a copy that was never written and holds the pin that keeps its
          # tree reachable: a leak `#forget_copy!` can retire later, and
          # strictly better than the half state this code had before.
          #
          # Swallowed on purpose, and only here. This runs with the
          # caller's own failure already in flight, and that is the one
          # they can act on: somebody asked to publish a file and needs to
          # be told why *that* did not happen, not why the cleanup after
          # it did not. Letting this escape would replace a real error
          # with a lock message from a call the caller never made.
        end
        raise ex
      end
      copy_id
    end

    # The copy's image holds a later tree than the one recorded before it
    # was taken (a commit landed in between): home's row and pin follow.
    private def rebase_fork!(copy_id : String, root : String) : Nil
      unless @merkle.object_kind(root)
        raise CopyBaseGone.new("the notebook was compacted while the copy was written; save the copy again")
      end
      WriteTransaction.open(@db) do |conn|
        Copies.rebase!(conn, copy_id, root)
        @merkle.on_connection(conn) { @merkle.pin!("fork:#{copy_id}", root) }
      end
    end

    # The same complete copy, published *over* whatever is at `path`, and
    # atomically: an outside observer sees the whole old file or the whole
    # new one and never anything in between (ADR-0017, ticket #50).
    #
    # This is the answer to the question `#save` cannot answer. A sync
    # client — `rsync`, a Drive folder, a backup daemon — holds neither
    # the `flock` nor a SQLite lock, reads a file over many syscalls, and
    # will happily ship whatever it saw. `#save` rewrites the live
    # `.burl` in place, which means a window (see `#rebuild_lean_tail`)
    # where the file is not a valid polyglot; and even with that window
    # closed, a file being rewritten under a reader that takes many reads
    # is not a snapshot of anything. Point the sync client at a path only
    # this method writes and both problems go away at once, because every
    # publication is a *new inode*: a reader that opened the old one keeps
    # reading a file whose bytes nobody will touch again.
    #
    # Mechanism: `VACUUM INTO` a hidden sibling temporary, append the same
    # lean tail `#save` would, `fsync`, then `rename(2)` into place —
    # rename being the only POSIX primitive that swaps a path's contents
    # in one step. The temporary is a sibling so the rename stays within
    # one filesystem (across filesystems it is a copy, and not atomic),
    # and dot-prefixed because the directory this writes into is by
    # assumption one something else is watching.
    #
    # What it deliberately does not do is touch `@path`. `VACUUM INTO`
    # reads through a read transaction on the live connection (see
    # `#save_copy_to`), so the pool, the WAL and the running app are
    # unaffected, and this stays safe to call while the *other* writer of
    # ADR-0015 is mid-edit. That is also why renaming the live `.burl`
    # itself is not on offer here: it would swap the inode under an open
    # SQLite handle whose `-wal`/`-shm` are named from the path, leaving
    # every writer addressing a file nobody else can see — the trap
    # ADR-0017 rejects write-and-rename over.
    #
    # One-way, and only as far as the bytes: this publishes a copy for
    # something else to carry. Copying a `.burl` *back* over a live one is
    # not sync and is not made safe by any of this (ADR-0016).
    #
    # ## The fork stamp (#149, ADR-0026)
    #
    # Every publication is also the start of a lineage the reintegration
    # engine can later drain, so it mints a `copy_id` and stamps three
    # things before returning it:
    #
    # - a `published_copies` row *here* (`is_copy = 0`): the home-side
    #   record of the lineage and the root it forked from;
    # - a `fork:<copy_id>` pin on that root, which both keeps the fork
    #   tree reachable across `compact!` and names the merge base a
    #   drain will diff against — found, never guessed;
    # - the same row inside the copy, flipped to `is_copy = 1` in the
    #   temporary *before* the rename, so the published artifact is born
    #   complete — that flag is what later *proves* a file is a published
    #   copy rather than somebody's live database, because nothing else
    #   in a `.burl` says.
    #
    # Row and pin are written before the `VACUUM INTO` so the copy
    # carries both inside itself. A commit can land between the pin and
    # the copy, so the base both sides record is the root the copy holds
    # (`Copies.mark_copy_sql`, `#rebase_fork!`).
    def publish_copy_to(path : String) : String
      refuse_publishing_onto_self!(path)
      # The rollback that used to live here — unpin, delete the row — is
      # `#stamp_fork!`'s now, because a failed publish and a failed
      # *Save a copy...* leave home wrong in exactly the same way: it
      # claims a copy that never existed, holding a pin nothing can ever
      # retire.
      stamp_fork!(path) { |copy_id, based| publish_atomically(path, mark_copy: copy_id, based: based) }
    end

    # The same complete `.burl`, published the same atomic way, and
    # **stamping nothing** (ADR-0034 §1 and §3, ticket #323).
    #
    # This is what a LAN client is handed. Everything `#publish_copy_to`
    # guarantees about the bytes holds here unchanged — `VACUUM INTO` from
    # a read transaction on the live connection, so committed WAL content
    # is included with no checkpoint and `@path`, the pool and the running
    # app are untouched; the same lean tail; `fsync`; `rename(2)`, so an
    # observer sees a whole file that then stops changing.
    #
    # What it does not do is mint a lineage, and that is the decision
    # rather than an omission. `#publish_copy_to` writes a
    # `published_copies` row *here* and pins `fork:<copy_id>` in
    # `merkle_roots`, and a pin is a GC root: it holds its whole tree
    # through every `#compact!` until somebody runs `#forget_copy!`. Doing
    # that per network request would make an authenticated fetch a durable
    # write to somebody else's database with unbounded retention — a
    # hundred fetches, a hundred pinned trees. **A fetch writes nothing.**
    #
    # The copy is still drainable, because what makes two `.burl` files
    # reintegrable is not a stamp: it is that their `merkle_roots` sets
    # intersect, and the newest tree both files *name* is the base
    # (`Import.discover_base`, #195). A snapshot is a `VACUUM INTO` of
    # this database, so it carries every root this file names — the live
    # one, every retained `checkpoint`, every `history` row — and the
    # intersection is non-empty by construction at the moment it is taken.
    # It stays non-empty for as long as this file keeps naming one of
    # them, which is `Merkle#prune_checkpoints!`'s three tiers and
    # therefore, since ADR-0034, a networking parameter.
    #
    # A stamp would only have bought the *fast path* through
    # `Import.read_file`, and ADR-0026 says what that is worth in its
    # own words: an older base "costs a bigger diff and more conflicts,
    # never a wrong merge", and the ordering is "a *quality* choice, not a
    # correctness one". A permanent GC root per fetch is the wrong price
    # for it.
    #
    # Returns the path, so a caller that generated the name does not have
    # to hold on to two things.
    def publish_snapshot_to(path : String) : String
      Trace::Db.span("burl.db.snapshot", self,
        Burl::OTel::Attributes{"burl.db.verb" => "publish_snapshot"}) do |span|
        refuse_publishing_onto_self!(path)
        publish_atomically(path, mark_copy: nil)
        note_snapshot_bytes(span, path)
        path
      end
    end

    # The same snapshot with **every embedded attachment's bytes left
    # behind**, and a `Burl::Strip::Report` of what that cost (ticket
    # #333, ADR-0037).
    #
    # A third publication verb rather than a flag on the second, and the
    # reason is ADR-0034 rather than taste: `#publish_snapshot_to` is
    # what `Burl::Serve` hands a LAN client, its contract is "the whole
    # database, complete by construction", and a boolean parameter on it
    # would put a way to serve an incomplete file one typo from the
    # server's own call site. Nothing about the served snapshot changes
    # here.
    #
    # **The source is not modified.** This is the same sequence
    # `#publish_snapshot_to` runs -- a `VACUUM INTO` out of a read
    # transaction on the live connection, into a hidden sibling
    # temporary, then `rename(2)` -- with one step added *on the
    # temporary*, before its lean tail is written. `@path` is opened by
    # nothing here, no statement in `Burl::Strip` names it, and the pool,
    # the WAL and a running app are as untouched as they are for a
    # complete snapshot. The owner's phrasing on #333 was explicit that
    # attachments must not be deleted, and `strip_spec.cr` asserts it the
    # only way that is worth anything: by hashing the source file before
    # and after.
    #
    # It mints no lineage, for §3's reason, so a stripped copy is
    # reintegrable on exactly the terms every other copy is -- and it
    # genuinely is reintegrable, because `Merkle#serialize_note` reads no
    # attachment table (#60). Stripping moves no hash at all: the two
    # files name identical roots, which under ADR-0034 §2 is the whole
    # definition of related. That property is free today and would stop
    # being free the moment #60 puts attachments in the tree, which is
    # why ADR-0037 says so and `strip_spec.cr` asserts it.
    def publish_stripped_snapshot_to(path : String) : Strip::Report
      refuse_publishing_onto_self!(path)
      publish_atomically(path, mark_copy: nil, strip_attachments: true).not_nil!
    end

    # Publishing onto the live `.burl` would swap the inode under an open
    # SQLite handle whose `-wal`/`-shm` are named from the path — the trap
    # ADR-0017 rejects write-and-rename over. Every publication verb asks,
    # because every one of them renames.
    #
    # By device and inode as well as by name (`#this_file?`), because a
    # path through a symlinked directory shares no text with `@path` and
    # its rename lands in the notebook's own directory. Another notebook
    # this process holds is refused too: the rename would leave that
    # connection on an unlinked inode in the same way. The spelling is
    # still compared for an in-memory database, which `#this_file?`
    # leaves out.
    private def refuse_publishing_onto_self!(path : String) : Nil
      if this_file?(path) || Database.expand_path(path) == Database.expand_path(@path)
        raise ArgumentError.new("#{path} is this database; publish elsewhere")
      end
      return unless Database.held_by_this_process?(path)
      raise ArgumentError.new("#{path} is open in this process; publish elsewhere")
    end

    # The temporary-then-`rename(2)` half both publication verbs share, so
    # that "burl published this file" means one sequence of operations on
    # disk no matter which verb produced it — the same argument
    # `#write_polyglot_copy` makes one level down about a backup and a
    # published copy not drifting into two different documents.
    #
    # The temporary is a sibling so the rename stays inside one filesystem
    # (across filesystems it is a copy, and not atomic), and dot-prefixed
    # because the directory being published into is by assumption one
    # something else is watching.
    #
    # **That assumption is also why the name carries a device and not
    # only a pid** (#83). A hard kill between the write and the rename
    # leaves the temporary behind, and a directory something else is
    # watching is a directory something else is *replicating* — so the
    # leftover is not only this machine's problem, and neither is any
    # sweep of it. `#sweep_stale_publish_temps` argues that at length.
    private def publish_atomically(path : String, mark_copy : String?,
                                   strip_attachments : Bool = false,
                                   based : Proc(String, Nil)? = nil) : Strip::Report?
      directory = File.dirname(path)
      sweep_stale_publish_temps(directory)
      temp = Database.publish_temp_path(path)
      begin
        report = write_polyglot_copy(temp, mark_copy: mark_copy,
          strip_attachments: strip_attachments, based: based)
        Database.at_window("publish.before_rename")
        File.rename(temp, path)
        report
      rescue ex
        # Narrower than it looks since #223: `#write_polyglot_copy`
        # removes its own partial output now, whichever path it was
        # given, so what is left for this line is the window between a
        # *complete* temporary and the rename that was supposed to
        # consume it.
        File.delete(temp) if File.exists?(temp)
        raise ex
      end
    end

    # **A spec's seam into four windows (#409), and nothing else.** A
    # kill-and-reopen spec runs this binary again as a child writer, sets
    # this hook to park at one named point, and SIGKILLs the child once it
    # says it is there. A window reached by construction rather than by
    # racing a kill at it. The points: `save.after_checkpoint` and
    # `save.after_truncate` in `#rebuild_lean_tail`, the start and the end
    # of ADR-0017's window, which opens AT the checkpoint (checkpointed
    # pages past the old size land on the old tail) and closes at the
    # append -- not the narrower truncate-to-append reading the ADR
    # corrects; at the second there is no tail on disk; `copy.before_image`
    # and `copy.after_image` in `#write_polyglot_copy`, no image yet, and
    # the image written and no tail yet; `copy.before_base`, a linked copy
    # marked and its base not yet matched at home; and
    # `publish.before_rename`, the temp complete and the destination still
    # the old copy. nil, a no-op, everywhere but there.
    class_property window_hook : Proc(String, Nil)? = nil

    def self.at_window(point : String) : Nil
      window_hook.try &.call(point)
    end

    # A fresh name for a publish temporary of `path`:
    # `.<name>.publish-<device>-<pid>-<random>`, a sibling of `path`.
    #
    # **Public, and named, so that a spec can build the exact filename
    # the writer builds** (#83). The sweep below recognises its leftovers
    # by this shape, and a writer and a sweeper that disagree about the
    # shape fail in the quietest way available: the sweep matches
    # nothing, every file leaks, and every example asserting that a
    # hand-typed leftover gets swept still passes. Generating the
    # fixture from here is what makes that drift a red example instead.
    #
    # `pid` is a parameter for the same reason — a spec needs a leftover
    # whose writer is *gone*, and the honest way to express that is the
    # real namer with a pid nothing is using.
    def self.publish_temp_path(path : String, pid : Int = Process.pid) : String
      File.join(File.dirname(path),
        ".#{File.basename(path)}.publish-#{publish_device_tag}-" \
        "#{pid}-#{Random::Secure.hex(6)}")
    end

    # The device half of a publish temporary's name (#83): twelve hex
    # characters standing for `Burl::DeviceId.current`.
    #
    # **Hashed rather than used raw, for the reason `SortKey.suffix_for`
    # already states**: `DeviceId.current` returns `BURL_DEVICE_ID`
    # verbatim when that is set, and the override exists so a spec can
    # say `device-a` and have it "work exactly as well as a real one".
    # Anything that assumed 32 hex characters would be putting an
    # arbitrary string — a `/` included — into a filename.
    #
    # Not `SortKey.suffix_for` itself, though it would fit: that alphabet
    # deliberately omits `MIN_DIGIT` so that no suffix is a prefix of
    # another, which is an *ordering* constraint this has no stake in.
    # Borrowing it would let a change in how sort keys compare silently
    # rename every publish temporary.
    #
    # **Deliberately not memoised**, unlike `SortKey`'s table.
    # `DeviceId.current` re-reads the environment on every call precisely
    # so a spec can switch devices between examples, and a tag cached
    # here would take that back — a two-device spec would quietly be
    # measuring one device, which is the failure it exists to catch.
    def self.publish_device_tag : String
      Digest::SHA256.hexdigest(DeviceId.current)[0, 12]
    end

    # Delete publish temporaries **this device** left behind and whose
    # writer is gone (#83).
    #
    # ## Why a pid alone is unsound here, which is the whole of this
    #
    # #83 proposed sweeping "only for pids that are gone". In this
    # directory that is not a weak test, it is the wrong process table.
    # ADR-0017 assumes the publish target is a directory something else
    # watches, and #83's own report is of a sync client *replicating* the
    # leftover — so a temporary found here may have been written on
    # another machine, and the pid in its name indexes **that machine's**
    # processes. Both answers are then wrong, in opposite directions:
    #
    # - this machine happens to have a live pid 12345 → a genuinely
    #   stale file is skipped forever
    # - this machine has no pid 12345 → we delete another machine's
    #   publish *in flight*, and the watcher replicates the delete
    #
    # A cleanup that turns into a distributed delete is a worse bug than
    # the leak it fixes. So the name carries a device tag and this only
    # ever considers temporaries whose tag is ours, where the pid means
    # what it says. Another device's leftovers are swept when that device
    # next publishes here, and otherwise not at all: a residue accepted
    # deliberately, in preference to the alternative.
    #
    # ## Which way it fails
    #
    # **Safe.** The single case it gets wrong is a pid recycled on this
    # machine, and it errs toward *skipping*: `Process.exists?` answers
    # true for a live process this user does not own — measured, pid 1 as
    # uid 1000 — so a recycled pid reads as alive and its file is left
    # alone. It can fail to delete a dead writer's temporary; it cannot
    # delete a live one's.
    #
    # It is also not allowed to make publishing fail. An unreadable
    # directory, or an entry that vanishes between the listing and the
    # delete — another burl sweeping the same directory is exactly that —
    # is a reason to sweep nothing further and carry on.
    private def sweep_stale_publish_temps(directory : String) : Nil
      marker = ".publish-#{Database.publish_device_tag}-"
      Dir.children(directory).each do |name|
        begin
          next unless name.starts_with?('.')
          next unless index = name.index(marker)
          pid = name[(index + marker.size)..].split('-', 2).first.to_i?
          next unless pid && pid > 0
          next if Process.exists?(pid)
          File.delete(File.join(directory, name))
        rescue File::Error | IO::Error
          # One entry we could not stat or delete is not a reason to
          # abandon the others.
        end
      end
    rescue File::Error | IO::Error
      # No listing, no sweep. This is housekeeping and the caller came
      # here to publish.
    end

    # This notebook's id, for links and for nothing else (plan 1629,
    # ADR-0059): sixteen random bytes in lowercase hex, minted once when the
    # file is created or first migrated to v37, carried by every copy of the
    # file, given to a fork by `Fork.write!`, and never changed by a drain.
    def notebook_id : String
      @db.scalar("SELECT id FROM notebook_identity").as(String)
    end

    # Mints the id of a brand-new notebook. `.create` and `.in_memory` call
    # it once; an existing file gets its id from `Migrate`'s v37 step.
    protected def mint_notebook_id! : Nil
      @db.exec("INSERT INTO notebook_identity (id) VALUES (?)", Random::Secure.hex(16))
    end

    # One row of `published_copies` as a person would need to read it.
    record PublishedCopy,
      copy_id : String,
      fork_root : String,
      consumed_at : String?,
      created_at : String do
      def consumed? : Bool
        !consumed_at.nil?
      end
    end

    # Every copy this database has published and not forgotten, newest
    # first. The list `#forget_copy!` is meant to be chosen from.
    def published_copies : Array(PublishedCopy)
      Copies.published(@db).map { |(id, root, consumed, created)| PublishedCopy.new(id, root, consumed, created) }
    end

    # The copy id this database carries as a fork, or nil when it is not
    # one. The machine it was forked from pins the same id as
    # `fork:<copy_id>`, which is how the Serve panel's Send recognises
    # that machine (plan 412 F3-P2). A whole-notebook copy also has an
    # `is_copy = 1` row, so a fork is told apart by `fork_of`, the setting
    # only `Fork.write!` sets.
    def fork_copy_id : String?
      return nil unless FileSettings.new(@db, merkle).get("fork_of")
      Copies.own_copy_id(@db)
    end

    # Forget a published copy: drop its fork pin and its row. Returns
    # false if this database never published that copy.
    #
    # ## The question this answers
    #
    # ADR-0026 asks it directly and leaves it open: *who removes a pin
    # once a reintegration is finished?* Nothing did. `#publish_copy_to`
    # mints `fork:<copy_id>`, every drain **advances** it (deliberately —
    # that is what lets a copy be drained again next week), and no code
    # path ever retired one. So a fork pin is a root that lives forever,
    # and a root keeps a whole tree reachable: publish ten copies over a
    # year and this database carries ten pinned trees it can never free.
    # `garbage_bytes` reports none of it, because reachable is the
    # definition of not-garbage. That is the slow leak the ADR names.
    #
    # ## Why this is a verb and not a policy
    #
    # The obvious alternative was retention, the way `'history'` roots
    # already work (`#compact!` prunes by count and age). It was rejected,
    # and not on effort: an age policy would silently destroy the ability
    # to drain a copy that still exists. The USB stick in a drawer is the
    # whole point of reintegration, and "burl refuses my file" three
    # months later — with the reason being a background sweep nobody
    # watched — is precisely the failure #149 rejected when it chose to
    # let a consumed copy keep living rather than refusing it on sight.
    #
    # A copy stops mattering when the person says so, because only they
    # know whether the stick is still in the drawer.
    #
    # ## What forgetting costs
    #
    # It is not reversible and it is not meant to be: the stamp is gone,
    # so a later drain of that copy is judged as a stranger's file would
    # be, and once home has moved off the tree they forked at nothing
    # names it any more and the drain refuses with "no common root".
    #
    # **What it stopped promising, since #195.** It used to say *never
    # drained again*, full stop, and that was true while a resolving
    # `copy_id` was the only route to a base. `Import` discovers one from
    # the two stores' shared roots now, and this verb cannot un-share a
    # tree something else still names — most obviously home's own live
    # root, when home has not written since the copy went out. That
    # residue is a fast-forward of the copy's work onto an unchanged
    # home, not the accident the warning is about; the accident is a
    # stale stick landing on a database that moved on, and moving on is
    # exactly what takes the last name off the fork tree.
    #
    # The objects the pin was holding are not deleted here, only
    # unrooted. They become ordinary garbage, `garbage_bytes` starts
    # reporting them, and the next `#compact!` frees them — which is the
    # point: the leak was that they could never *become* garbage.
    # Unpin and delete are **one window** since #347. They were two
    # autocommits, and the order made the failure the bad one: the unpin
    # went first, so a refusal on the delete left a `published_copies`
    # row whose GC root had already been retired -- home still claiming a
    # copy, with nothing keeping that copy's tree reachable, which is the
    # opposite of the state this method exists to reach safely. Reversing
    # the two would only have swapped which half survived. The read stays
    # outside: it is a read, and `WriteTransaction` is for writes.
    #
    # A drained copy forgets like any other since v30 (BUG FORGETFK, plan
    # 280). Its drains' `imports` rows stay and keep naming it, which is
    # what `audit-drains` prints. Before v30 they referenced this row, and
    # the delete failed with `FOREIGN KEY constraint failed`.
    def forget_copy!(copy_id : String) : Bool
      return false unless Copies.published?(@db, copy_id)
      WriteTransaction.open(@db) do |conn|
        @merkle.on_connection(conn) do
          @merkle.unpin!("fork:#{copy_id}")
          # A fork's tree as it was written (plan 412 F2b); absent for a
          # Save As copy, and removing an absent name is a no-op.
          @merkle.unpin!("fork-written:#{copy_id}")
        end
        Copies.forget!(conn, copy_id)
      end
      true
    end

    # A whole `.burl` at `path`, built from the live connection: the
    # database by `VACUUM INTO`, then the same lean tail `#save` writes.
    # Shared by `#save_copy_to` and `#publish_copy_to` so a backup and a
    # published snapshot cannot drift into being two different documents.
    #
    # `fsync` before returning because `#publish_copy_to` renames this
    # into a name something else reads: without it the rename can reach
    # the directory before the data reaches the disk, and a crash in
    # between publishes an empty file under a name that promises a
    # complete one. (The directory entry itself is not fsynced — Crystal
    # has no handle to fsync a directory with — so a crash can still lose
    # the *rename*. Losing a publication is not the failure mode this
    # guards against; publishing a truncated file is.)
    #
    # ## Why the copy is put into WAL mode here (ticket #54)
    #
    # `VACUUM INTO` writes a database in SQLite's default rollback-journal
    # mode, and says nothing about it. Every `.burl` this produced was
    # therefore a file that the *first two* processes to open it would
    # race over — see `.enter_wal_mode` — and it is the one way a non-WAL
    # `.burl` reliably reached a user, since everything `#save` touches
    # has been in WAL since it was created. Setting it on the copy is the
    # half of the fix that stops making the problem; `.enter_wal_mode` is
    # the half that survives the copies already out there.
    #
    # Two orderings here are load-bearing, and both are about the fact
    # that a WAL database is *three* files while it is open:
    #
    # - **Before the tail, not after.** The switch is itself a write, and
    #   a write is what ADR-0011 says invalidates a tail. Doing it second
    #   would leave a `.burl` whose ZIP half no longer matches its
    #   database half.
    # - **On a raw handle that is fully closed before this returns.**
    #   SQLite names `-wal` and `-shm` from the database's path and only
    #   checkpoints and unlinks them when the last connection closes. A
    #   handle still open at `#publish_copy_to`'s `File.rename` would
    #   leave both sidecars stranded under the temporary's name, in the
    #   directory a sync client is watching, describing a file that no
    #   longer exists there. `LibSQLite3` directly rather than `DB.open`
    #   for exactly that reason: a pool decides for itself when its
    #   connections close, and here the close has to be an event this
    #   method can order against.
    #
    # ## All of it, or none of it (#223)
    #
    # Everything after the `VACUUM INTO` can fail — a full disk, a quota,
    # a stick pulled out of the socket — and until this rescue existed
    # the failure left the half-written database exactly where it was
    # being written. That is a real reachable state, not a theoretical
    # one: under `RLIMIT_FSIZE` set between the database image and the
    # end of the tail, the append raises `IO::Error: File too large` and
    # leaves a file one byte short of complete. It opens as a SQLite
    # database and as a `Burl::Database`, and `unzip` refuses it (exit 9,
    # "cannot find zipfile directory") — a `.burl` whose two halves
    # disagree, which is the one thing ADR-0011 asks this file not to
    # produce. Worse, `.mark_as_copy` has already run by then, so what is
    # left claims to be the published copy of a lineage whose home-side
    # row `#stamp_fork!` has just rolled back: a stamp naming a home that
    # never heard of it.
    #
    # So the bookkeeping half of a failed copy cleans up after itself and
    # the file half now does too, in the same shape and for the same
    # reason.
    #
    # **Delete-in-place rather than `#publish_copy_to`'s
    # temporary-then-rename**, and the two verbs stay different verbs.
    # Rename is the primitive for *replacing* a path, and its atomicity
    # buys a reader nothing here, because `#save_copy_to`'s destination
    # by contract did not exist a moment ago — there is no old version
    # anybody could be reading. What it would cost is the refusal
    # itself: `rename(2)` clobbers unconditionally, so a file that
    # appeared between the `File.exists?` check and the rename would be
    # silently destroyed by the one method whose contract is that it
    # never overwrites anything. Writing at the destination keeps
    # `VACUUM INTO`'s own "output file already exists" as a second,
    # kernel-side enforcement of that contract, minted at the moment of
    # creation rather than a check away from it. (`link(2)`, which fails
    # with `EEXIST` and would give both properties, was considered and
    # rejected: it is unsupported on precisely the removable filesystems
    # — exFAT, FAT32 — that a *Save as…* is most often aimed at, so
    # it would trade a rare orphan for a common refusal.)
    #
    # What that trade genuinely gives up is the crash: `SIGKILL` or a
    # power cut in the middle of the block below still leaves a partial
    # file at the destination, where the temporary-and-rename shape would
    # leave a partial hidden sibling instead. No rescue clause in any
    # language covers that, and the honest scope of this one is *raises*,
    # not *deaths*.
    #
    # ## Only what this call made
    #
    # Deleting a file at a path the user chose is destructive, so the
    # rescue removes only files that were not there when it started. The
    # `VACUUM INTO` is the line that creates `path`, and it refuses to
    # write a path that already exists — so reaching the `begin` below at
    # all proves the file there is this call's own. The sidecars need the
    # explicit census: SQLite derives their names from `path` and a
    # crash long ago could have left one, and someone else's debris is
    # not ours to tidy.
    #
    # A failed `VACUUM INTO` needs nothing from us. It cleans up its own
    # partial output — measured, not assumed: with the limit set below
    # the database image, it raises `disk I/O error` and there is no file
    # at `path` afterwards.
    # ## Where a stripped export happens, and why it is here (#333)
    #
    # `strip_attachments` runs `Burl::Strip.apply!` on the copy, and its
    # position in the sequence below is the whole of what makes it safe.
    # It is **after** the `VACUUM INTO`, so the only read of the live
    # database is the one that already happened, inside a read
    # transaction, and nothing this method does afterwards can reach
    # `@path` at all. It is **before** the lean tail, for the reason the
    # WAL switch is: a write is what ADR-0011 says invalidates a tail,
    # and deleting every chunk in the file is emphatically a write.
    # `Strip.apply!` ends with its own `VACUUM`, which is both the
    # compaction #333 asks for and what puts the file's size back to
    # `page_count * page_size` with no freelist slack, which is the
    # property the append one block down depends on.
    #
    # It is also before `.mark_as_copy`, which today only matters for
    # tidiness -- the stripped verb never marks -- but the ordering that
    # would be wrong is the interesting one: a `VACUUM` after a stamp is
    # fine, a stamp after a tail is not, and keeping every write to this
    # file above the append is the rule that stays true if a fourth one
    # ever arrives.
    private def write_polyglot_copy(path : String, mark_copy : String? = nil,
                                    strip_attachments : Bool = false,
                                    based : Proc(String, Nil)? = nil) : Strip::Report?
      strangers = COPY_ARTIFACTS.map { |suffix| path + suffix }.select { |p| File.exists?(p) }

      # The copy takes this file's permission bits, not the umask's.
      PrivateTemp.empty_like!(path, @path) unless in_memory? || File.exists?(path)
      Database.at_window("copy.before_image")
      @db.exec "VACUUM INTO :path", path
      Database.at_window("copy.after_image")

      begin
        # ADR-0067: the copy starts with an empty note log. The versions
        # only the log kept stay as garbage until the copy's first
        # compaction, as any other garbage it is copied with does.
        NoteLog.strip_copy!(path)
        # ADR-0070: and with no write-log entries (WLOG-4).
        WriteLog.strip_copy!(path)
        report = strip_attachments ? Strip.apply!(path) : nil
        Database.mark_as_copy(path, mark_copy) if mark_copy
        # The tail is read from the COPY, not from this handle: off the
        # frame (plan 196 S3) the frame can commit between `VACUUM INTO`
        # and here, and a tail read from the source then disagreed with
        # the SQLite half it is appended to (burl-3a, X1). The copy is the
        # one moment `VACUUM INTO` took, so the two halves are that moment
        # by construction. Before the WAL switch, so this read opens no
        # `-wal`/`-shm` beside a file that is still in rollback mode.
        root = nil.as(String?)
        tail = Database.tail_of_copy(path) do |copy|
          root = mark_copy.try { |id| Copies.fork_root_of(copy, id) }
          ZipWriter.build(tail_entries(copy), at: tail_timestamp(copy))
        end
        # Before the copy is put in place, so a refusal here discards it.
        Database.at_window("copy.before_base") if root
        root.try { |taken| based.try &.call(taken) }
        Database.enter_wal_mode_on_new_file(path)
        File.open(path, "a") do |f|
          f.write(tail)
          f.flush
          f.fsync
        end
        report
      rescue ex
        discard_partial_copy(path, except: strangers)
        raise ex
      end
    end

    # A copy under construction, and every name it can occupy: the file
    # itself, plus the three sidecars SQLite derives from it. All four are
    # reachable in the seconds `#write_polyglot_copy` takes — the
    # `VACUUM INTO` output is a rollback-journal database, so
    # `.mark_as_copy`'s `UPDATE` opens a `-journal` beside it, and
    # `.enter_wal_mode_on_new_file` then makes the `-wal`/`-shm` pair.
    # Each is unlinked by the close that follows it, unless the close is
    # what failed. `Import.report`'s throwaway mirror lists the same four
    # names for the same reason.
    COPY_ARTIFACTS = {"", "-wal", "-shm", "-journal"}

    # Unmake a copy that could not be finished, leaving `except`
    # untouched — see `#write_polyglot_copy` for why that list is the
    # difference between cleaning up and deleting somebody's file.
    #
    # Best effort, and deliberately silent: this runs inside a rescue
    # whose whole job is to re-raise the exception that got it here, and
    # a directory that will not let us delete is a worse thing to report
    # than the full disk that caused it.
    private def discard_partial_copy(path : String, except keep : Array(String)) : Nil
      COPY_ARTIFACTS.each do |suffix|
        leftover = path + suffix
        next if keep.includes?(leftover)
        begin
          File.delete?(leftover)
        rescue
        end
      end
    end

    # Reads a copy under construction, read-only, for its zip tail (see
    # `#write_polyglot_copy`). Before the copy's WAL switch, so it is in
    # rollback mode and a read leaves no sidecar behind to strand; the
    # stranded-sidecar reason the two raw-handle helpers below give is a
    # writer's, and does not apply.
    protected def self.tail_of_copy(path : String, & : DB::Database -> T) : T forall T
      encoded = URI.encode_path(Database.expand_path(path))
      DB.open("sqlite3://#{encoded}?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1") do |copy|
        copy.exec "PRAGMA query_only = 1"
        yield copy
      end
    end

    # Flip the copy's own `published_copies` row to `is_copy = 1` — the
    # one byte of the stamp that must differ between the two files, and
    # it happens in the temporary, before the WAL flip and the tail, so
    # no observer ever sees a published copy that does not yet know it is
    # one. Raw `LibSQLite3` for the same close-ordering reason
    # `enter_wal_mode_on_new_file` gives below; the id is a UUID
    # hexstring minted two statements ago, which is why inlining it into
    # the SQL is not an injection surface.
    protected def self.mark_as_copy(path : String, copy_id : String) : Nil
      handle = uninitialized LibSQLite3::SQLite3
      code = LibSQLite3.open_v2(path, pointerof(handle),
        SQLite3::Flag::READWRITE, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?

      begin
        code = LibSQLite3.exec(handle,
          Copies.mark_copy_sql(copy_id),
          nil, nil, nil)
        raise SQLite3::Exception.new(handle) unless code.zero?
      rescue ex
        LibSQLite3.close(handle)
        raise ex
      end

      raise SQLite3::Exception.new(handle) unless LibSQLite3.close(handle).zero?
    end

    # `PRAGMA journal_mode=WAL` on a database nobody else has open, with
    # the handle guaranteed shut — and its `-wal`/`-shm` guaranteed gone —
    # before it returns. See `#write_polyglot_copy`, its only caller, for
    # why both guarantees are needed.
    #
    # No retry loop, unlike `.enter_wal_mode`: this file was created by
    # the `VACUUM INTO` one statement earlier, under a name nothing else
    # can have guessed, so there is no second opener to lose to. If the
    # pragma fails here it is a real failure and the copy is not written.
    #
    # The close is checked, which `.apply_schema` next door does not
    # bother with. `sqlite3_close` returns `SQLITE_BUSY` rather than
    # closing when anything is still outstanding, and a close that
    # silently did not happen is precisely the stranded-sidecar bug this
    # method is ordered to avoid — so it has to be an error and not a
    # shrug.
    protected def self.enter_wal_mode_on_new_file(path : String) : Nil
      handle = uninitialized LibSQLite3::SQLite3
      code = LibSQLite3.open_v2(path, pointerof(handle),
        SQLite3::Flag::READWRITE, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?

      begin
        code = LibSQLite3.exec(handle, "PRAGMA journal_mode=WAL;",
          nil, nil, nil)
        raise SQLite3::Exception.new(handle) unless code.zero?
      rescue ex
        LibSQLite3.close(handle)
        raise ex
      end

      raise SQLite3::Exception.new(handle) unless LibSQLite3.close(handle).zero?
    end

    # File > Export: every note as its own file under `directory`, in its
    # own format and extension, with its attachments beside it and the tree
    # as folders (`Burl::RawExport`; plan 285, BUG EXPORTRAW). Paul,
    # 2026-11-18: export is *"a raw filesystem rep with files of the correct
    # format in their format and extension"*.
    #
    # It no longer shares `#notes_as_markdown`, which builds the `.burl`'s
    # ZIP tail on every `#save`. The tail is part of the `.burl`'s own
    # format and stays exactly as it was (burl-coordinator, 2026-11-18);
    # the export is a separate document with rules of its own. It reads the
    # notebook as it is now, not the last save's tail.
    #
    # Built in a hidden sibling and renamed in (#229): see
    # `#write_export_tree` for why this one *cannot* take
    # `#save_copy_to`'s write-in-place-then-delete shape, the way
    # `#export_sql` does.
    def export_markdown(directory : String) : Nil
      raise AlreadyExistsError.new(directory) if File.exists?(directory)
      notes = Notes.new(@db)
      selected = notes.all
      store = notes.attachments
      attachments = {} of Int64 => Array(Attachment)
      selected.each do |note|
        held = store.list(note.id).select { |a| a.embedded? && a.present? }
        attachments[note.id] = held unless held.empty?
      end
      resolve = ->(ref : WikiLinks::Ref) { notes.resolve_ref(ref) }
      line = ->(line_id : String) do
        notes.blocks.find(line_id).try { |b| notes.find(b.note_id).try { |source| {b.text, source.id, source.title} } }
      end
      write_export_tree(directory, "markdown") do |temp|
        RawExport.write(selected, temp, attachments, resolve, line) { |attachment, file| store.copy_to(attachment, file) } # rule:rawstream
      end
    end

    # "Every level", for `#export_html`'s subtree depth. A number rather
    # than a nullable parameter threaded into `Notes#subtree`'s
    # `WHERE s.depth < :depth`, because burl's tree is hand-built by a
    # person one note at a time -- a thousand levels of nesting is not a
    # tree anyone has, and a query that says "less than 1000" is easier
    # to read than one with two shapes.
    HTML_EXPORT_MAX_DEPTH = 1000

    # Every note as a linked HTML page under `directory` -- the
    # "Export HTML..." menu entry (D8, ticket #6). With `root_id`, only
    # that note and its descendants: the same export, over fewer notes.
    #
    # The whole document decision lives in `Burl::HtmlExport` (what a
    # page looks like, how a `[[wikilink]]` becomes an `<a href>`, why
    # PDF is not here); this method's entire job is *which* notes go in,
    # which is the one question that needs the database. That split is
    # deliberate and it is why `HtmlExport.write` takes an
    # `Array(Note)`: "export this subtree" and "export everything" are
    # then the same code path with a different list, and neither the
    # exporter nor its specs need SQLite to prove anything.
    #
    # Unlike `#export_markdown`, this does *not* go through the ZIP
    # tail's `#notes_as_markdown`. It cannot: that hash is keyed by a
    # tail entry name and carries only title and body, and this needs
    # `parent_id` (for the index tree), `format` (markdown renders,
    # todo.txt does not) and `id` (for link targets). The one thing they
    # must not disagree about -- what a note *is* -- comes from the same
    # `notes` rows either way.
    #
    # Refuses to overwrite, the same call `#export_markdown` makes, and
    # for the same reason built in a hidden sibling and renamed in
    # (#229) -- see `#write_export_tree`.
    #
    # `absolute` false writes relative links (the default). True writes
    # every inter-page href absolute (#583, `HtmlExport::Page`): under
    # `base_url`, or -- when that is nil or empty -- under `directory`'s
    # own absolute path (Paul, 2026-09-26: "export absolute to the export
    # location"). The FINAL directory, not the hidden sibling the tree is
    # written into first: a link has to name where the pages end up.
    #
    # `answerable` marks the question cards for the phone's engine to
    # answer from a tap (`HtmlExport.write`); every desktop caller leaves
    # it off.
    #
    # `title` heads the index page; nil is the file's name, as the desktop
    # has always published. The phone names its notebook instead, since
    # every copy there is called phone.burl (Paul, REVIEW 1908 item 1, M1).
    #
    # `stylesheet` is a CSS file of the site's own, copied in and linked
    # from every page after burl's (`HtmlExport.write`).
    def export_html(directory : String, root_id : Int64? = nil,
                    depth : Int32 = HTML_EXPORT_MAX_DEPTH, absolute : Bool = false,
                    base_url : String? = nil, answerable : Bool = false, title : String? = nil,
                    stylesheet : String? = nil) : Nil
      base = if !absolute
               nil
             elsif (url = base_url) && !url.empty?
               url
             else
               URI.encode_path(File.expand_path(directory))
             end
      raise AlreadyExistsError.new(directory) if File.exists?(directory)
      notes = Notes.new(@db)
      selected, lines, attachments = html_export_inputs(notes, root_id, depth)
      store = notes.attachments
      write_export_tree(directory, "html") do |temp|
        HtmlExport.write(selected, temp, title || File.basename(@path), lines, base, attachments, answerable,
          stylesheet: stylesheet) do |attachment, file|
          store.copy_to(attachment, file)
        end
      end
    end

    # The whole notebook's pages, as `#export_html` writes them with
    # `answerable`, into the folder they were written to last time, or an
    # empty one: only the files that differ are written (`HtmlExport::Kept`).
    def update_html(directory : String, title : String? = nil) : Nil
      notes = Notes.new(@db)
      selected, lines, attachments = html_export_inputs(notes, nil, HTML_EXPORT_MAX_DEPTH)
      store = notes.attachments
      HtmlExport.write(selected, directory, title || File.basename(@path), lines, nil, attachments,
        answerable: true, kept: kept_tree(directory, store)) do |attachment, file|
        store.copy_to(attachment, file)
      end
    end

    private def kept_tree(directory : String, store : Attachments) : HtmlExport::Kept
      HtmlExport::Kept.new(directory, ->(attachment : Attachment) { store.stored_digest(attachment) })
    end

    # One note's page, written again into a tree `#export_html` already
    # wrote with `answerable` (the phone's engine, plan 1507, after an
    # answer). It writes in place, over the old page and its files, and
    # touches nothing else in the tree. `root_id` and `depth` must be the
    # ones the tree was written with, so the page's links resolve the same.
    def republish_html_page(directory : String, note_id : Int64, root_id : Int64? = nil,
                            depth : Int32 = HTML_EXPORT_MAX_DEPTH) : Nil
      notes = Notes.new(@db)
      selected, lines, attachments = html_export_inputs(notes, root_id, depth)
      raise ArgumentError.new("note #{note_id} is not in this export") unless selected.any? { |n| n.id == note_id }
      store = notes.attachments
      HtmlExport.write(selected, directory, File.basename(@path), lines, nil, attachments,
        answerable: true, only: note_id, kept: kept_tree(directory, store)) do |attachment, file|
        store.copy_to(attachment, file)
      end
    end

    # The notes an HTML export writes, the lines their embeds name, and the
    # attachments whose bytes go beside the pages: what `#export_html` and
    # `#republish_html_page` both hand `HtmlExport.write`.
    private def html_export_inputs(notes : Notes, root_id : Int64?, depth : Int32) : {Array(Note), Hash(String, HtmlExport::EmbeddedLine), Hash(Int64, Array(Attachment))}
      selected =
        if root_id
          root = notes.find(root_id)
          raise ArgumentError.new("no note #{root_id} to export") unless root
          [root] + notes.subtree(root_id, depth)
        else
          notes.all
        end
      # The lines the selected notes embed, from anywhere in the database
      # rather than from `selected` alone -- see `HtmlExport::Site#line`.
      lines = {} of String => HtmlExport::EmbeddedLine
      HtmlExport.embedded_line_ids(selected).each do |line_id|
        next unless block = notes.blocks.find(line_id)
        next unless source = notes.find(block.note_id)
        lines[line_id] = HtmlExport::EmbeddedLine.new(block.text, source.format, source.id)
      end
      # Every attachment whose bytes are in this file, written beside the
      # pages (BUG EXPORTIMG). A shortcut points at a file outside the
      # `.burl`, and a stripped handle has no bytes, so neither is written
      # and a link to one stays as typed.
      store = notes.attachments
      attachments = {} of Int64 => Array(Attachment)
      selected.each do |note|
        held = store.list(note.id).select { |a| a.embedded? && a.present? }
        attachments[note.id] = held unless held.empty?
      end
      # And the notes an embedded line comes from that a subtree export
      # left out (plan 285, item 9): handed over so a picture in that line
      # is written rather than drawn broken. `HtmlExport::Site` writes only
      # the ones the embedded lines name, never the rest of that note.
      lines.each_value do |line|
        next unless source = line.note_id
        next if attachments.has_key?(source)
        held = store.list(source).select { |a| a.embedded? && a.present? }
        attachments[source] = held unless held.empty?
      end
      {selected, lines, attachments}
    end

    # ## A directory export, whole or not at all (#229)
    #
    # `#export_markdown` and `#export_html` both refuse to overwrite
    # `directory` and then, until this, wrote straight into it -- one
    # `File.write` per note, with nothing between the first of those and
    # the last that would undo them if a later one raised. A full disk,
    # an exceeded quota or a yanked stick partway through leaves however
    # many pages had landed sitting at exactly the path the user chose,
    # and the refusal above then turns away the retry on the strength of
    # the wreck the first attempt left. #223 is the identical shape one
    # level up, for the single file `#save_copy_to` writes.
    #
    # **Not #223's shape**, though, and deliberately not: that fix writes
    # `#save_copy_to`'s destination in place and deletes it on failure,
    # which is safe there because `VACUUM INTO` itself refuses to write a
    # path that already exists -- reaching the write at all is kernel-side
    # proof the file is this call's own. `Dir.mkdir_p` has no such
    # refusal; it is `mkdir -p`, silently content with a directory that
    # is already there. Without that proof, a write-in-place-then-delete
    # shape here would have nothing behind it but the `File.exists?`
    # check above, and deleting a whole tree on that alone risks
    # unmaking a directory that only *happened* to be empty -- the
    # sharper version of the ticket's warning that this rescue is an
    # `rm_rf` at a path someone typed.
    #
    # So this writes into a hidden sibling instead -- unguessable
    # (pid plus six random hex bytes, `#publish_copy_to`'s own naming),
    # so a failure's cleanup needs no census of what was already there;
    # it is *all* ours by construction -- and `File.rename`s it onto
    # `directory` only once every page has landed. The sibling shares
    # `directory`'s parent, so the rename stays inside one filesystem and
    # is atomic there: an outside reader sees no `directory`, or the
    # complete one, never a partial tree under that name. And because
    # `rename(2)` itself refuses to replace a non-empty directory
    # (`ENOTEMPTY`/`EEXIST`/`ENOTDIR`, platform-dependent), the final
    # step recovers the kernel-side refusal `Dir.mkdir_p` does not have --
    # the same property #223 got from `VACUUM INTO` for free, arrived at
    # here by a different route because the write itself does not offer
    # it.
    #
    # What this still cannot cover is what #223 already named as out of
    # scope: a `SIGKILL` or a power cut mid-write. That leaves the hidden
    # sibling behind rather than `directory` itself, which is strictly
    # better than the wreck this ticket exists to remove -- the retry
    # sees no file at the name it asked for -- but the sibling is not
    # self-cleaning across process death, only across a raise this
    # method catches.
    private def write_export_tree(directory : String, tag : String, &) : Nil
      temp = File.join(File.dirname(directory),
        ".#{File.basename(directory)}.#{tag}-#{Process.pid}-#{Random::Secure.hex(6)}")
      begin
        yield temp
        rename_export_into_place(temp, directory)
      rescue ex
        # Best effort and silent, like `#discard_partial_copy`: `temp` is
        # ours alone, nothing else could have named it, so there is no
        # census to take here -- and this already runs inside a rescue
        # whose job is to re-raise the exception that got it here, not
        # to replace it with whatever unlinking a stubborn directory
        # entry raises instead. `FileUtils.rm_rf` already swallows
        # `File::Error` on its own.
        FileUtils.rm_rf(temp)
        raise ex
      end
    end

    # The one rename `#write_export_tree` makes, with the three errnos a
    # directory already standing at `directory` can raise it as folded
    # into the same refusal the check at the top of each export method
    # makes -- so a race that slips past that check is still caught,
    # just later and by the kernel instead of by us.
    private def rename_export_into_place(temp : String, directory : String) : Nil
      File.rename(temp, directory)
    rescue ex : File::Error
      raise AlreadyExistsError.new(directory) if {Errno::EEXIST, Errno::ENOTEMPTY, Errno::ENOTDIR}.includes?(ex.os_error)
      raise ex
    end

    # The whole SQL text of this database (schema + rows) at `path` --
    # the "Export SQL..." menu entry. See `Burl::SqlExport` for what it
    # emits and why it is not the sqlite3 shell's `.dump`.
    #
    # Refuses to overwrite, the same call `#save_copy_to` makes for the
    # same reason.
    #
    # **Deletes what it wrote if `SqlExport.write` cannot finish (#229)**,
    # `#save_copy_to`'s shape and not `#export_markdown`'s: one file,
    # opened once, with the `File.exists?` check immediately above as
    # the only proof needed that reaching `File.open` at all means this
    # call is the file's sole author -- there is no directory tree
    # underneath it that a second actor could have been populating in
    # the meantime, which is the distinction the directory exporters
    # could not make. The same narrow TOCTOU window `#save_copy_to`
    # accepted for `VACUUM INTO` -- something else creating `path`
    # between the check and the write -- applies here too and is no
    # wider than it already was; this only adds cleanup for the raise,
    # not a stronger guarantee against the race.
    def export_sql(path : String) : Nil
      raise AlreadyExistsError.new(path) if File.exists?(path)
      begin
        File.open(path, "w") { |f| SqlExport.write(@db, f) }
      rescue ex
        File.delete(path) if File.exists?(path)
        raise ex
      end
    end

    # The lean tail's contents: the README, then every note as markdown.
    # One definition, because `#save` and `#save_copy_to` write the same
    # tail to different files and a copy whose tail was built a second
    # way would not be the same document.
    private def tail_entries(db : Merkle::Session = @db) : Array(ZipWriter::Entry)
      entries = [ZipWriter::Entry.new("README.txt", README_TEXT.to_slice)]
      notes_as_markdown(db).each do |name, body|
        entries << ZipWriter::Entry.new(name, body.to_slice)
      end
      entries
    end

    #
    # A markdown note's citations -- an embed inside a sentence -- are GFM
    # footnotes here, as in the HTML export and numbered by the same
    # `Burl::Citations` (Paul, 2026-09-26 night, plan note 188): `[^cite-n]` where
    # each sat and a definition carrying the cited line. Everything else is
    # the note as written. Only a body holding `![[` is scanned, and a cited
    # line is looked up only once the whole result set has been read, so no
    # query runs inside another.
    private def notes_as_markdown(db : Merkle::Session = @db) : Hash(String, String)
      rows = Notes.markdown_rows(db)
      notes = Notes.new(db)
      out = {} of String => String
      rows.each do |(id, title, body, format)|
        body = cited_as_footnotes(notes, body) if format == "markdown"
        out["notes/#{id}-#{title}.md"] = "# #{title}\n\n#{body}\n"
      end
      out
    end

    # `body` with its citations written as footnotes (`Citations
    # .to_markdown_footnotes`), each cited line looked up by its id.
    private def cited_as_footnotes(notes : Notes, body : String) : String
      return body unless body.includes?("![[")
      Citations.to_markdown_footnotes(body) do |line_id|
        block = notes.blocks.find(line_id)
        source = block.try { |b| notes.find(b.note_id) }
        Citations::Line.new(block.not_nil!.text, source.title) if block && source
      end
    end

    # Applies schema.sql to a brand-new file via a raw sqlite3_exec call,
    # bypassing crystal-db entirely for this one bootstrapping step:
    # crystal-db's prepared-statement API only compiles one statement at a
    # time, but schema.sql's triggers contain `;`-separated statements
    # inside their own BEGIN..END bodies, which a naive split-on-`;` would
    # break. sqlite3_exec (the same call crystal-sqlite3's own Connection
    # uses internally for its pragma_statement) parses the whole script
    # correctly in one call.
    # `SCHEMA_SQL` wrapped in one transaction, for the file bootstrap
    # only (#546).
    #
    # ## What it is worth
    #
    # The handle below carries **no pragmas at all** -- not
    # `synchronous`, not `journal_mode` -- so SQLite's compiled-in
    # defaults apply: rollback journal at `synchronous = FULL`, and each
    # of `schema.sql`'s 44 top-level statements is its own implicit
    # transaction. Measured with `strace -f -c -w`: **172 fsyncs and
    # 0.14-0.16 s** for one bootstrap, about four per statement --
    # journal header, journal, directory, database.
    #
    # One transaction takes that to **4 fsyncs and ~0.004 s**, ~40x, for
    # the identical 62 objects in `sqlite_master`. It is paid once per
    # new `.burl`: once per notebook a person creates, and once per spec
    # example that builds one.
    #
    # ## Two things that look like the fix and are not
    #
    # **`synchronous=NORMAL` on this handle buys 25%, not 40x** (172 ->
    # 129). It is the obvious one-line change and it is the wrong one.
    #
    # **Switching this handle to WAL makes it WORSE.** `WAL + NORMAL +
    # one transaction` measures 8 fsyncs against the plain transaction's
    # 4, because the mode switch and the close checkpoint each cost
    # their own. The WAL switch belongs where it already is, on
    # `.enter_wal_mode_on_new_file`, afterwards.
    #
    # ## Why the wrapper is here and not in `schema.sql`
    #
    # The script is shared. `.apply_schema_to` runs it on `:memory:`,
    # `SchemaKnowledge.reference` execs it on `:memory:`, and two specs
    # read the DDL text as text. A transaction in the file would reach
    # all of them for the benefit of none -- an in-memory database has
    # no journal to fsync -- and would change a string those specs
    # match against. Wrapping at this call site is the narrowest place
    # that gets the whole win.
    #
    # The newlines around `COMMIT` are not decoration: `schema.sql` ends
    # in a statement today, and the day it ends in a `--` comment a
    # concatenated `COMMIT` on the same line would be commented out and
    # the transaction would silently never close.
    private BOOTSTRAP_SQL = "BEGIN;\n#{STORED_SCHEMA_SQL}\nCOMMIT;\n"

    private def self.apply_schema(path : String) : Nil
      applied = false
      begin
        handle = uninitialized LibSQLite3::SQLite3
        flags = SQLite3::Flag::READWRITE | SQLite3::Flag::CREATE
        code = LibSQLite3.open_v2(path, pointerof(handle), flags, nil)
        raise SQLite3::Exception.new(handle) unless code.zero?

        begin
          err = Pointer(UInt8).null
          code = LibSQLite3.exec(handle, BOOTSTRAP_SQL, nil, nil, pointerof(err))
          raise SQLite3::Exception.new(handle) unless code.zero?
          applied = true
        ensure
          LibSQLite3.close(handle)
        end
      ensure
        # **The transaction gives rollback, not absence** (#546), and the
        # two differ in a way that matters: a failed bootstrap used to
        # leave a half-built file and would now leave an *empty* one, and
        # both are stuck -- `.create` refuses the path because it exists,
        # and `.open` hands it to `Migrate` at `user_version` 0 with no
        # tables to migrate.
        #
        # **Unlinking is safe rather than merely convenient**, because
        # this method has exactly one caller: `.create` at the line
        # immediately after `raise AlreadyExistsError.new(path) if
        # File.exists?(path)`. So the only file this can remove is one
        # this call made. The narrow write-write race between that check
        # and the `open_v2` above is inherited from `.create` and is not
        # introduced here.
        #
        # **This `ensure` wraps `open_v2` as well as the exec**, which
        # the first version of it did not: `open_v2` carries `CREATE`, so
        # a failure *inside it* -- a read-only directory, a full disk at
        # the wrong moment -- can leave the file behind on its way out.
        # An ensure that only covered the exec would have left exactly
        # the residue this exists to prevent, in the case hardest to
        # reproduce.
        #
        # `delete?` rather than `delete`: the raising form turns a clean
        # "could not create" into a second exception **from inside an
        # ensure**, which replaces the real error with a misleading one.
        File.delete?(path) unless applied
      end
    end

    # The same bootstrapping step for a database that has no filename to
    # open — `.in_memory`'s. It has to reach the raw handle of the pooled
    # connection rather than opening its own (a second `open_v2` on
    # `:memory:` would create a second, unrelated database, which is the
    # whole reason that pool is pinned to one connection), but it is the
    # identical `sqlite3_exec` of the identical script, and for the
    # identical reason: `schema.sql`'s triggers contain `;`-separated
    # statements inside their own `BEGIN..END` bodies, so nothing that
    # prepares one statement at a time can apply it.
    #
    # **Not windowed, deliberately (#341).** `WriteTransaction` exists to
    # protect a live file against a *second* connection or process
    # reading or writing it while a window is open. Neither can happen
    # here: this is `:memory:`, opened by `.in_memory` with
    # `max_pool_size=1` moments before this runs, and a SQLite
    # `:memory:` database is per-*connection* by construction — there is
    # no path a second `sqlite3_open` could even name to reach this one.
    # A window would buy uniformity and nothing else, which #341
    # explicitly rejects as a reason on its own.
    #
    # No `WriteRefused` conversion either, and not by oversight: a
    # refusal (`SQLITE_BUSY`) means another writer holds the lock, and
    # there is no other writer this could ever contend with. A raise out
    # of the `LibSQLite3.exec` above is a genuine bug — a malformed
    # `SCHEMA_SQL`, not contention — so a raw `SQLite3::Exception` is the
    # honest report; wrapping it in `WriteRefused` would misname a
    # startup defect as "try again in a moment" advice that is never
    # true here.
    private def self.apply_schema_to(db : DB::Database) : Nil
      db.using_connection do |conn|
        handle = conn.as(SQLite3::Connection).to_unsafe
        err = Pointer(UInt8).null
        code = LibSQLite3.exec(handle, STORED_SCHEMA_SQL, nil, nil, pointerof(err))
        raise SQLite3::Exception.new(handle) unless code.zero?
      end
    end

    # A second handle on `path` that can only read, for work that runs off
    # burl-ui's frame (plan 196 S3: export; ADR-0050 B's read half).
    #
    # Not `.open`: that migrates and may save, and the frame's own handle
    # has already done both, so this skips straight to a connection. **One
    # connection, not a pool**, so `#snapshot`'s `BEGIN` and every query
    # inside it are on the same one; and `query_only`, so nothing run
    # through it can write the notebook the frame is editing. The
    # `wal_autocheckpoint=0` is kept for the reason `.connect` gives: a
    # reader that checkpointed would be the second writer of the WAL.
    #
    # `query_only: false` is for `VACUUM INTO` alone (the stripped
    # export, `#publish_stripped_snapshot_to`): SQLite refuses it under
    # `query_only` as a write, although it writes only the new file.
    # Measured 2026-10-14: "attempt to write a readonly database".
    #
    # `checkpoint_on_close: false` stops SQLite checkpointing when this
    # handle is the last connection to close. That checkpoint backfills
    # any committed frames left in `-wal` -- by a crash, say -- into
    # `path` and truncates it to `page_count * page_size`, which rewrites
    # the file and cuts off its zip tail (cli_spec, "leaves a source with
    # crash-left WAL frames byte-identical"). `wal_autocheckpoint=0` does
    # not cover the close. The frames stay in `-wal` for the next writer.
    # `mode=ro` would do the same, and crystal-sqlite3 drops it: it passes
    # no URI flag, so SQLite never reads the query string.
    #
    # `read_only: true` opens the file `SQLITE_OPEN_READONLY`, through
    # `existing_file_connection.cr`'s constructor rather than the shard's,
    # which has no flags. SQLite then refuses every write through the
    # handle, whatever `query_only` says, and `VACUUM INTO` still works,
    # since it writes only the new file. For a caller that must never write
    # `path`: `burl-backend report` and `snapshot`. With `query_only: false`
    # and a read-write open, an INSERT through that handle committed, and
    # its frame stayed in `-wal` for the next writer to adopt (measured on
    # ac839e92, lane-readonlyopen).
    def self.open_reader(path : String, query_only : Bool = true,
                         checkpoint_on_close : Bool = true, read_only : Bool = false) : Database
      raise NotFoundError.new(path) unless File.exists?(path)
      # RO-SIDEFILES: a read-only reader of a file locked down on disk opens
      # immutable, so it leaves no side files either. A reader migrates
      # nothing, so the file's format does not matter here.
      db = pool_on_existing(path, "foreign_keys=1" \
                                  "&busy_timeout=#{BUSY_TIMEOUT_MS}&wal_autocheckpoint=0" \
                                  "&initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1",
        read_only: read_only, immutable: read_only && locked_down?(path))
      begin
        unless checkpoint_on_close
          ConnectionSetup.set(db, "no-checkpoint-on-close") do |conn|
            code = LibSQLite3.db_config(conn.as(SQLite3::Connection).to_unsafe,
              SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE, 1, Pointer(Int32).null)
            raise SQLite3::Exception.new(conn.as(SQLite3::Connection).to_unsafe) unless code.zero?
          end
        end
        db.exec "PRAGMA query_only = 1" if query_only
      rescue ex
        db.close
        ConnectionSetup.forget(db)
        raise ex
      end
      new(path, db)
    end

    # Runs the block inside one read transaction, so everything it reads
    # is the notebook as it stood at its first read, whatever another
    # handle commits meanwhile (WAL readers keep their snapshot). Meant for
    # `.open_reader`'s single connection; on `.open`'s pool a later query
    # could take a different connection and see past the snapshot.
    def snapshot(&)
      @db.exec "BEGIN"
      begin
        yield
      ensure
        @db.exec "COMMIT"
      end
    end

    # The file another computer sent, opened for checking and nothing more:
    # no migration, no WAL switch, nothing recorded. Its own schema may call
    # nothing and may not be rewritten, no extension loads and nothing is
    # attached, each asked of the connection before it is used.
    def self.on_arrived(path : String, & : DB::Database -> T) : T forall T
      db = pool_on_existing(path, "initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1", defensive: true)
      begin
        db.using_connection { |conn| assert_arrived_guards!(conn) }
        yield db
      ensure
        db.close
      end
    end

    private def self.assert_arrived_guards!(conn : DB::Connection) : Nil
      handle = conn.as(SQLite3::Connection).to_unsafe
      # -1 asks a db_config switch how it stands and leaves it so.
      defensive = 0
      LibSQLite3.db_config(handle, SchemaTrust::SQLITE_DBCONFIG_DEFENSIVE, -1, pointerof(defensive))
      loading = 0
      LibSQLite3.db_config(handle, SQLITE_DBCONFIG_ENABLE_LOAD_EXTENSION, -1, pointerof(loading))
      held = defensive == 1 && loading == 0 &&
             conn.query_one("PRAGMA trusted_schema", as: Int64) == 0 &&
             conn.query_one("PRAGMA writable_schema", as: Int64) == 0 &&
             conn.query_all("SELECT name FROM pragma_database_list", as: String) == ["main"]
      raise "the connection for an arrived file is not guarded" unless held
    end

    SQLITE_DBCONFIG_ENABLE_LOAD_EXTENSION = 1005

    # The notebook file at `path` read by itself, no log beside it looked at:
    # what a rename of that one file carries.
    def self.read_alone(path : String, & : DB::Database -> T) : T forall T
      db = pool_on_existing(path, "initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1",
        read_only: true, immutable: true)
      begin
        yield db
      ensure
        db.close
      end
    end

    # The notebook at `path` read as it stands, while another program may
    # hold it open: what that program committed and has not folded into the
    # file is read too. The file and its `-wal` keep every byte, no file is
    # made or removed, and `path` is taken as it is written, so a `+` or a
    # `%20` in a name is that name.
    #
    # With a `-wal` and a `-shm` there, the read goes through both, on a
    # read-only handle that does not checkpoint; at most the `-shm`, which
    # is an index of the `-wal`, is written again. Otherwise the file is
    # read alone (`.read_alone`). A `-wal` with no `-shm` is therefore not
    # read, since reading it would make a `-shm`: the block then sees the
    # notebook without the commits a stopped program left there.
    #
    # Raises `NotFoundError` when nothing is at `path`, and `DB::Error` or
    # `SQLite3::Exception` for a file that is no notebook or is damaged.
    def self.read_beside(path : String, & : DB::Database -> T) : T forall T
      raise NotFoundError.new(path) unless File.exists?(path)
      # SQLite keeps the two files beside the file a link leads to.
      real = File.realpath(path)
      unless File.exists?("#{real}-wal") && File.exists?("#{real}-shm") # rule:besidelog
        return read_alone(real) { |db| yield db }
      end
      reader = open_reader(real, read_only: true, checkpoint_on_close: false)
      begin
        yield reader.db
      ensure
        reader.close
      end
    end

    # `DB.open("sqlite3://<path>?<params>")`, except that each connection
    # is opened without `CREATE` (F4 on BUG note 666). crystal-db opens a
    # pool's every new connection by path, and crystal-sqlite3 opens with
    # `CREATE`, so a pool that grew while the notebook was moved away made
    # an empty file at its path. The held-key step refused that file as a
    # stranger, and the notebook stayed read-only after it came back.
    # Now that growth raises `PathEmptyRefused`, nothing is marked, and the
    # next growth once the file is back opens it.
    #
    # Every pool on a notebook's file is built here; none of them needs
    # `CREATE`. A brand-new notebook's file is made by `.apply_schema`'s own
    # open, which keeps it, before `.create` reaches `.connect`.
    protected def self.pool_on_existing(path : String, params : String, read_only : Bool = false,
                                        defensive : Bool = false, immutable : Bool = false) : DB::Database
      uri = URI.parse("sqlite3://#{URI.encode_path(Database.expand_path(path))}?#{params}")
      query = HTTP::Params.parse(params)
      driver = SQLite3::Driver.new
      options = driver.connection_options(query)
      sqlite3_options = SQLite3::Connection::Options.from_uri(uri)
      DB::Database.new(options, driver.pool_options(query)) do
        SQLite3::Connection.new(options, sqlite3_options, existing_file: true, read_only: read_only,
          defensive: defensive, immutable: immutable)
      end
    end

    # May this file be opened with no side files (RO-SIDEFILES, plan 2320's
    # backlog)? When this process cannot write it and no `-wal` beside it
    # holds anything: an immutable reader would ignore those commits.
    # Measured with sqlite3: `mode=ro` alone still makes a `-wal` and a
    # `-shm`; only `immutable=1` makes neither.
    def self.locked_down?(path : String) : Bool
      return false if File::Info.writable?(path)
      wal = "#{path}-wal"
      !File.exists?(wal) || File.size(wal).zero?
    end

    # The file's `user_version`, from its header (bytes 60 to 63, big
    # endian), without opening it, or nil when it is not that long.
    def self.header_version(path : String) : Int64?
      return held_version(path).try(&.to_i64) if held_by_this_process?(path)
      File.open(path) do |file|
        file.seek(60)
        bytes = Bytes.new(4)
        return nil unless file.read_fully?(bytes)
        IO::ByteFormat::BigEndian.decode(UInt32, bytes).to_i64
      end
    rescue IO::Error
      nil
    end

    private def self.connect(path : String, defensive : Bool = false,
                             migrate : Bool = true) : DB::Database
      # foreign_keys=1 is set via a URI query param, which
      # crystal-sqlite3's Connection applies as a PRAGMA statement on
      # every physical connection it opens (SQLite has it off by default
      # per-connection) — exactly the "every opener must set these"
      # requirement ADR-0011 spells out. `journal_mode=WAL` used to sit
      # beside it and no longer can; `.enter_wal_mode` below is where it
      # went, and why.
      #
      # `wal_autocheckpoint=0` joins them as ADR-0015's half of that rule,
      # and it is the load-bearing line of this whole file for a `.burl`
      # two processes have open at once. `#save` is: checkpoint, read
      # `page_count`, truncate the file to `page_count * page_size`,
      # append the tail. Every one of those steps assumes nothing else
      # moves the main file's true size in between — and SQLite's
      # automatic checkpointer, which fires on its own in *any*
      # connection once the WAL passes a page threshold, does exactly
      # that. A second process auto-checkpointing inside that window
      # pushes pages past the size we just measured and the truncate cuts
      # committed data off the end.
      #
      # Turning it off makes `#save` the only thing in either process
      # that ever checkpoints, which is what `#with_exclusive_file` can
      # then serialise. Nothing checkpoints implicitly any more; the WAL
      # simply grows until the next save, and both writers save often
      # enough (burl on its 5s tail debounce, `burl-mcp` after every
      # mutating tool call) to keep it small. **Do not drop this
      # parameter**: on one writer it changes nothing observable, so a
      # removal looks harmless right up until the day two writers meet.
      db = pool_on_existing(path, "foreign_keys=1" \
                                  "&busy_timeout=#{BUSY_TIMEOUT_MS}&wal_autocheckpoint=0",
        defensive: defensive)
      refuse_other_format(db, path) unless migrate
      # A no-op unless armed (#322). Installed before `enter_wal_mode`
      # so the pragma's own connection is armed too, rather than being the
      # one physical connection the guard never sees.
      WriteAudit.install(db)
      begin
        enter_wal_mode(db)
      rescue ex
        # An open that raises must not leak the pool it had already
        # built: `.open`/`.create` are the only callers and neither has a
        # handle to close.
        db.close
        ConnectionSetup.forget(db)
        raise ex
      end
      db
    end

    # Reads the format on the pool's connection and closes `db` if it is
    # another one. That close must not checkpoint, which would write a
    # waiting log into the file.
    private def self.refuse_other_format(db : DB::Database, path : String) : Nil
      version = db.using_connection do |conn|
        handle = conn.as(SQLite3::Connection).to_unsafe
        no_checkpoint = ->(on : Int32) do
          code = LibSQLite3.db_config(handle, SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE, on,
            Pointer(Int32).null)
          raise SQLite3::Exception.new(handle) unless code.zero?
        end
        no_checkpoint.call(1)
        found = conn.scalar("PRAGMA user_version").as(Int64)
        no_checkpoint.call(0) if found == Migrate::CURRENT_VERSION
        found
      end
      return if version == Migrate::CURRENT_VERSION
      db.close
      raise OtherFormat.new(path, version)
    rescue ex : SQLite3::Exception
      db.close
      raise ex
    end

    # Puts the *file* into WAL mode, waiting out a peer that is holding
    # the lock the switch needs (ticket #54).
    #
    # This is a hand-written pragma rather than the `journal_mode=WAL`
    # URI parameter it used to be, and that move is the whole fix.
    # Switching a database *into* WAL needs exclusive access for an
    # instant, and that one step is not covered by `busy_timeout`: the
    # pragma's earlier steps do go through SQLite's busy handler and wait
    # politely, but the upgrade to an exclusive lock returns `SQLITE_BUSY`
    # straight to the caller. So two processes that opened the same
    # `.burl` while it was not *already* in WAL raced for that instant and
    # the loser died — which is precisely the burl + `burl-mcp` pair
    # ADR-0015 exists to enable. Measured before this fix: 23 deaths in
    # 200 simultaneous opens.
    #
    # It stayed invisible because every file burl writes is already in
    # WAL, so the switch is a no-op that needs no lock. What made it
    # reachable is `#write_polyglot_copy`: `VACUUM INTO` output is in
    # rollback-journal mode, so a published copy (ADR-0017) was a `.burl`
    # with the hazard baked in. That end is fixed there; this end is for
    # every other way a non-WAL `.burl` can arrive — a 0.x file, a
    # database somebody ran `sqlite3` against, a copy made before this.
    #
    # ## Why the retry cannot live in the URI
    #
    # crystal-sqlite3 emits every URI pragma inside
    # `Connection#initialize` and ends that method
    # `rescue raise DB::ConnectionRefused.new`, so a failed
    # `journal_mode` is not an error a caller can see and retry — the
    # whole connection is refused, with the cause thrown away. There is
    # no per-attempt failure to catch until the pragma is out of the URI,
    # which is why the parameter had to go rather than gain a wrapper.
    #
    # ## Why one connection is enough for the whole pool
    #
    # Journal mode is a persistent property of the *file*, recorded in
    # its header, not of the connection. Once any connection has flipped
    # it, every later one — another checkout from this pool, or the other
    # process entirely — opens a database that is already in WAL and
    # needs no pragma at all. That is the difference between this and its
    # two neighbours: `foreign_keys` and `wal_autocheckpoint` really are
    # per-connection, so those two stay in the URI where the driver
    # applies them to every connection it ever opens.
    #
    # Running it through `db.scalar` also forces the pool to make its
    # first real connection here, which is worth having on its own: the
    # file is known to be in WAL by the time `.open` returns rather than
    # whenever the first query happens to run.
    #
    # ## The two ways out other than success
    #
    # **The pragma keeps raising until the deadline** — a peer has held
    # the lock for `BUSY_TIMEOUT_MS`, which is no longer contention but a
    # stuck writer, and the SQLite error is re-raised for someone to read.
    # Same budget as the busy timeout, for the same reason it was chosen.
    # Note that the budget can be spent by a *single* attempt: when the
    # step that blocks is one the busy handler does cover, SQLite has
    # already waited the whole five seconds by the time it gives up. That
    # is the right answer either way — the retries here are for the
    # failure that comes back instantly, which is the one that killed
    # openers.
    #
    # **The pragma runs cleanly and reports a mode that is not WAL** —
    # nothing is contending, this filesystem simply cannot do WAL (a
    # network mount is the usual reason; WAL needs shared memory between
    # the processes). Retrying that would burn five seconds on every open
    # to arrive at the same answer, so it does not: the pragma having run
    # is taken at its word. That is also exactly what the URI parameter
    # did, silently, and a `.burl` in rollback-journal mode is still a
    # working `.burl` for one writer — which is all such a mount can
    # carry anyway.
    private def self.enter_wal_mode(db : DB::Database) : Nil
      deadline = Time.instant + BUSY_TIMEOUT_MS.milliseconds
      loop do
        begin
          db.scalar("PRAGMA journal_mode = WAL")
          return
        rescue ex : SQLite3::Exception
          raise ex if Time.instant >= deadline
        end
        # Jittered rather than a fixed interval, because the case this
        # exists for is two openers arriving at the same instant: in
        # lockstep they would collide on every retry as reliably as they
        # collided on the first.
        sleep(Random.rand(2..20).milliseconds)
      end
    end

    # How long to wait for the other writer before giving up (ADR-0015).
    #
    # Zero — SQLite's default — means the first collision between burl and
    # `burl-mcp` returns `SQLITE_BUSY` immediately, which is not a race
    # either side can retry its way out of; it is a feature the user
    # watches fail. Five seconds is far longer than any write here takes
    # (`#save` measures at 3.6 ms on a realistic database) and still short
    # enough to surface a genuinely stuck peer rather than hanging the
    # frame loop forever.
    BUSY_TIMEOUT_MS = 5_000
  end
end
