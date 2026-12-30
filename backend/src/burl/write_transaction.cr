require "db"
require "sqlite3"
require "./write_audit"
require "./schema_knowledge"
require "./replacement"
require "./question_ticks"

# `sqlite3_next_stmt` walks the prepared statements a connection holds,
# oldest first, and is the only way to reach one crystal-sqlite3 has
# cached: `DB::Connection`'s statement cache is private. `Burl::
# WriteTransaction` needs it to undo #316's poison -- see there for what
# that is and why nothing above this layer can.
#
# Reopening the shard's `lib` rather than declaring a second one, so
# `Statement` and `SQLite3` stay the same types the shard's own bindings
# use and a pointer cannot be handed to the wrong `fun`.
lib LibSQLite3
  fun next_stmt = sqlite3_next_stmt(db : SQLite3, stmt : Statement) : Statement
end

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

  # A write refused because the file's *schema* -- not its `user_version`
  # -- holds something this build does not recognize (ticket #108,
  # rebuilt per ADR-0025's amendment after the first version of this
  # guard broke three of `migrate_spec.cr`'s own examples; read that
  # amendment before touching this).
  #
  # ## Why this exists at all
  #
  # `Burl::Migrate.run` only ever runs a step whose *schema* is missing
  # (ADR-0025, ticket #162) -- so a file whose schema genuinely holds more
  # than this build's `schema.sql` declares finds every probe already
  # satisfied, is read as fully migrated, and reaches `Database.open` with
  # no error and no warning. That is fine for a read, and ticket #108's
  # own measured evidence is why: opening such a file and reading through
  # it, on the binaries that actually exist, produces correct results and
  # zero bytes on stderr. It is not fine for a write. An old binary's
  # write path only knows how to keep the schema *it* understands
  # consistent, and the ticket measured both ends of what "not fine"
  # means -- an additive schema (an extra empty table, an index) survives
  # a write untouched, because `VACUUM INTO` preserves the header
  # wholesale; a schema that moved *semantics*, the case the ticket names
  # v5's serialisation bump as an example of, would have let an old write
  # silently keep meaning the old thing inside a file that says it means
  # the new one, with nothing to notice and nothing recording that it
  # happened.
  #
  # ## Why the schema, not `PRAGMA user_version`
  #
  # The first version of this guard read the number: `version >
  # Migrate::CURRENT_VERSION`. It shipped, `just spec backend` failed
  # three `migrate_spec.cr` examples that were not wrong, and the reason
  # is ADR-0025 -- extended by an amendment to cover exactly this rather
  # than overridden. Files exist today, in daily use, stamped above their
  # own binary's `CURRENT_VERSION` for reasons that have nothing to do
  # with an unknown schema: `~/Documents/untitled.burl` and `~/repos/
  # burl/burl.burl` were stamped 7 by the shader branch months before it
  # merged (ADR-0025's own context table). `Burl::Migrate.run`'s schema
  # probes bring such a file fully current regardless of what number it
  # carries, and once they have, its schema is byte-for-byte what a fresh
  # database has -- the number stays elevated forever after
  # (`Migrate.run`'s stamp is forward-only), permanently decoupled from
  # what the schema actually is. A guard reading the number cannot tell
  # that file apart from one ticket #108 built by hand -- stamped past
  # `CURRENT_VERSION` with nothing done to its schema -- because the
  # number is identical either way. `Burl::SchemaKnowledge` asks what is
  # actually there instead, which is the one question able to tell them
  # apart, and is the same question ADR-0025 already answers for
  # migration -- see its header for the asymmetry (extra refuses; missing
  # is `Migrate`'s job, not this guard's, and stays quiet).
  #
  # ## Why it is not a case of `WriteRefused`
  #
  # `WriteRefused` means one specific thing -- another writer had the
  # file's lock at `BEGIN IMMEDIATE` or `COMMIT`, and calling again once
  # that writer has moved on is not merely safe, it is the intended
  # recovery (`mcp/tools.cr`'s `RETRY_ADVICE` says exactly that, and the
  # UI footer's `another program is writing` says the human version).
  # Both callers act on `WriteRefused`'s *type*, not its message, so
  # subclassing it would carry the retry advice along for free -- and the
  # advice would be wrong every single time it fired: there is no "in a
  # moment" here, the file's schema will still hold the same unknown
  # objects on the next attempt, and the next, until somebody opens it
  # with a build that understands them. That is precisely the failure
  # ticket #108's second comment names by a different example -- a
  # `Float64`/`String` read error blaming a column when the real cause
  # was a schema gap -- generalised to the write side: reusing
  # `WriteRefused`'s type here would make this refusal blame contention
  # for a schema gap.
  #
  # So this is a sibling, the same shape `Database::CheckpointBusy` is
  # beside `WriteRefused` and for the same reason: a distinct type a
  # caller that cares can rescue by name, that still subclasses
  # `SQLite3::Exception` so every rescue in this codebase that catches
  # that type *by name* -- deliberately, so a bare `rescue` never
  # swallows burl's own bugs -- keeps catching this one too and nothing
  # has to be taught a new type it does not otherwise care about. What
  # differs from `WriteRefused` and `CheckpointBusy` both is the layer
  # that is expected to look at it specifically: `mcp/tools.cr`'s
  # `rescue WriteRefused` does not match this type by construction, so it
  # falls through to the generic `rescue e : Exception` in
  # `mcp/protocol.cr`, which reports `e.message` verbatim rather than
  # `RETRY_ADVICE` -- the honest sentence below, not a borrowed one.
  #
  # No `super` call, for `WriteRefused`'s own reason: the parent's only
  # initializer wants a raw connection handle to read `errmsg`/`errcode`
  # off, and there was no failed SQLite call here to read one from -- the
  # write was refused before any statement of the transaction ran.
  class UnknownSchemaRefused < SQLite3::Exception
    getter unknown : Array(String)

    def initialize(@unknown : Array(String))
      shown = @unknown.first(5).join(", ")
      more = @unknown.size > 5 ? " and #{@unknown.size - 5} more" : ""
      plural = @unknown.size == 1 ? "" : "s"
      @message = "this file's schema includes #{@unknown.size} object" \
                 "#{plural} this build does not recognize (#{shown}#{more}). " \
                 "Writing could silently apply this build's rules to " \
                 "structure it was not written for. Reading is unaffected " \
                 "-- open it with a build that understands this schema to " \
                 "write."
      # No SQLite call failed to read a real one off, so this is a
      # synthetic code rather than a borrowed one -- distinct from both
      # `SQLITE_BUSY` (5, `CheckpointBusy`'s) and whatever `WriteRefused`
      # copied from its cause, so a caller matching on `code` cannot
      # confuse the three.
      @code = 0
    end
  end

  # A write refused because the file's **live tree** was written by a
  # newer burl than this build (#563).
  #
  # ## Why `UnknownSchemaRefused` is not enough
  #
  # That guard reads the *schema*, and **a tag bump deliberately carries
  # no schema change** (see `Merkle::NOTE_TAG`). So a notebook written
  # by a build one tag ahead has a schema this one recognises down to
  # the last column, passes that check, and is written to happily -- in
  # a serialisation its owner's own burl cannot read.
  #
  # ## What it is standing between
  #
  # Measured, and it is not hypothetical: a `burl-mcp` 1.53.0
  # (`burl-note-v6`) **merely opening** a v7 notebook rewrote 93 note
  # objects down to v6, repointed every `note_hashes` row and the live
  # root at them, and said nothing on stderr. The owner's current
  # `burl-ui` then died on the first object it parsed. `Migrate` now
  # refuses that rebuild, and this refuses everything after it.
  #
  # Same shape as `UnknownSchemaRefused` -- an `SQLite3::Exception` with
  # a synthetic code, so `mcp/protocol.cr` reports the message verbatim
  # -- and a **different** message on purpose. "Your schema is
  # unrecognised" sends somebody looking at their file; the truth is
  # that their file is fine and their burl is old.
  class NewerFileRefused < SQLite3::Exception
    def initialize
      @message = "this file was written by a NEWER burl than this one, so it is " \
                 "open read-only. Your notes are fine and nothing here has " \
                 "changed them. Upgrade burl, or restart a long-running " \
                 "burl-mcp so it picks up the current build, then try again."
      # Distinct from `UnknownSchemaRefused`'s 0 and from `SQLITE_BUSY`,
      # for that class's own reason: a caller matching on `code` must be
      # able to tell the three apart.
      @code = -1
    end
  end

  # A write refused because another process moved the file's format past
  # this build's while it was open (BUG MCPFORMATCHECK, plan 284): a
  # 1.69.1 burl-mcp holding burl.burl kept writing after v1.70.0 migrated
  # it to v32. `SchemaKnowledge.recheck!` raises it from inside the write
  # window, so the write rolls back. A `NewerFileRefused`, so every
  # caller that already answers a file from the future answers this one
  # too; the message names both formats, because "which version" is the
  # one thing that refusal leaves out.
  class NewerFormatRefused < NewerFileRefused
    getter version : Int64

    def initialize(@version : Int64)
      super()
      @message = "this file is now format v#{@version}, and this burl writes up " \
                 "to v#{Migrate::CURRENT_VERSION}: a newer burl upgraded it while " \
                 "it was open here. Nothing was written. Upgrade burl, or " \
                 "restart a long-running burl-mcp so it picks up the current " \
                 "build, then try again."
    end
  end

  # A write refused because another process wrote this file's notes in a
  # merkle tag newer than this build knows while it was open here (plan
  # 284's backlog: a tag bump moves neither `user_version` nor the schema
  # cookie, so `NewerFormatRefused`'s arm cannot see it).
  # `SchemaKnowledge.recheck!` raises it from inside the write window, so
  # the write rolls back. A `NewerFileRefused`, so every caller that
  # answers a file from the future answers this one too.
  class NewerTagRefused < NewerFileRefused
    def initialize
      super()
      @message = "a newer burl rewrote this file's notes in a form this burl " \
                 "does not read while it was open here. Nothing was written. " \
                 "Upgrade burl, or restart a long-running burl-mcp so it picks " \
                 "up the current build, then try again."
    end
  end

  # A save a newer file refused, kept in its write log instead (ADR-0070,
  # plan 2320 WLOG-2). Raised after the entry commits, so no caller is
  # told a save landed when it only waits for a newer burl to add it.
  # A `NewerFileRefused`, so every caller that answers a file from the
  # future answers this one as it does today, until WLOG-3 (burl-mcp) and
  # WLOG-8 (the window) catch it by name.
  class KeptInLog < NewerFileRefused
    # The entry's `write_log.seq`.
    getter seq : Int64
    # The note's `stable_id`, as the entry names it.
    getter note : String
    # The refusal the entry stands in for.
    getter refused : Exception

    # Whether another process upgraded the file while this one had it
    # open; false for a file that was newer when it was opened.
    getter? while_open : Bool

    def initialize(@seq : Int64, @note : String, @refused : Exception, @while_open : Bool)
      super()
      why = if while_open
              "a newer burl upgraded this file while it was open here"
            else
              "this file was written by a newer burl than this one"
            end
      @message = "#{why}, so this change was kept in the file's write log for " \
                 "that burl to add. Nothing else was written."
    end
  end

  # A note write kept in the window's queue file instead of the notebook
  # (ADR-0074, plan 2623): another process held the write lock, or changes
  # made before it were still waiting. The window treats it as success,
  # since the change lands once the lock is free.
  #
  # A sibling of every refusal rather than a subclass, so no writer's
  # `rescue` of a refusal catches it on the way out: one change is never
  # queued twice.
  class Queued < SQLite3::Exception
    # The entry's `seq` in the queue file.
    getter seq : Int64
    # The note's `stable_id`, as the entry names it.
    getter note : String
    # The refusal the entry stands in for.
    getter refused : Exception

    def initialize(@seq : Int64, @note : String, @refused : Exception)
      @code = -4
      @message = "another process is writing this file, so this change waits " \
                 "beside it and is added once that process is done."
    end
  end

  # A write refused before it began because the window's queue file still
  # holds changes made earlier (ADR-0074 section 2). Writing now would land
  # it ahead of them, out of order. A note writer turns it into a queue
  # entry (`WriteLog.keep!`); any other write is refused, as a held lock
  # refuses it.
  class QueueAhead < SQLite3::Exception
    def initialize
      @message = "earlier changes are still waiting to be added, so this one " \
                 "has to wait behind them. Nothing was changed."
      # Distinct from `HeldElsewhereRefused`'s -2, for the reason it gives.
      @code = -3
    end
  end

  # A write refused because another process holds this file's write lock
  # and this one opened it to read while it waits (Open 360, note 257:
  # the relaunch during the previous burl's quit tail).
  #
  # **Swallowed silently, and that is Paul's ruling rather than an
  # omission**: an editing key while read-only is "silently ignored" --
  # no flash, no notice. The footer's chip and its "waiting N s" are the
  # whole explanation. So `ui.cr` rescues this class and does nothing,
  # where it answers `NewerFileRefused` with a flash.
  #
  # Raised at `NewerFileRefused`'s chokepoint, for that class's reason:
  # one place every write reaches, so no list of edit controls. It is
  # transient where that one is permanent -- `Database#upgrade_if_free!`
  # clears it when the lock frees -- and checked first, so a file that is
  # both newer and held says nothing while it waits.
  class HeldElsewhereRefused < SQLite3::Exception
    def initialize
      @message = "another process is writing this file, so it is open " \
                 "read-only until that finishes. Nothing was changed."
      # Distinct from `NewerFileRefused`'s -1, `UnknownSchemaRefused`'s 0
      # and `SQLITE_BUSY`, for the reason those give.
      @code = -2
    end
  end

  # A write to a notebook whose reads have already failed with a SQLite
  # error: a damaged page, or a crafted file. burl-ui marks the pool
  # (`Database#damage!`) when it meets the first such error and keeps the
  # notebook open read only (REVIEW 2026 item 2, Paul's answer B). Writing
  # more to a damaged file can add to the damage, which is why
  # `App::FATAL_SQLITE_CODES` used to end the window instead.
  #
  # A `HeldElsewhereRefused` on purpose: the frame's caption reads "read
  # only, as a held file is", and every burl-ui place that rescues a held
  # file's refusal ignores it silently. Being one means no list of those
  # places has to name this class too. Only burl-ui marks a pool, so the
  # held wording that burl-mcp and the CLI give never meets this class.
  class DamagedRefused < HeldElsewhereRefused
    def initialize(reason : String)
      super()
      @message = "this notebook could not be read (#{reason}), so it is " \
                 "open read-only. Nothing was changed."
      # Distinct from every refusal above, -1 to -7, and every SQLite code.
      @code = -8
    end
  end

  # A write to a notebook whose file was not writable on disk when it was
  # opened (`SchemaKnowledge.unwritable?`): `chmod 444`, say. Without this,
  # SQLite answered the first write with "attempt to write a readonly
  # database", and burl-ui, which had opened the file as writable, took
  # typing it could never save and died on that error at quit (RO-CRASH,
  # plan 2320, measured in WLOG-0, note 2324).
  #
  # A `HeldElsewhereRefused` for `DamagedRefused`'s reason: burl-ui ignores
  # a held file's refusal silently wherever it rescues one. Unlike a
  # damaged file, this one is marked at every open, so burl-mcp and the
  # CLI meet it too, and its message is what they answer.
  class UnwritableRefused < HeldElsewhereRefused
    def initialize
      super()
      @message = "this file is not writable on disk, so it is open " \
                 "read-only. Nothing was changed."
      # Distinct from every refusal above, -1 to -8, and every SQLite code.
      @code = -9
    end
  end

  # A save or compaction that had no file of its own to lock: an
  # `.in_memory` session, or a `Database` whose file was replaced on disk
  # after it opened (`Database#lock_path`). A `WriteRefused`, so the
  # rescues every UI write path already has (`App#write_to_database!`,
  # the frame loop's last line in `ui.cr`) turn it into the footer's
  # refused-write notice rather than letting it take the window.
  class NoFileHeldError < WriteRefused
    def initialize(path : String)
      @message = "#{path}: this database holds no file of its own to save into. Nothing was saved into the file."
      # Distinct from `HeldElsewhereRefused`'s -2, `ReadOnly::Refused`'s
      # -3 and plan 285 A1's `ReplacedRefused` at -4, for the reason those
      # give.
      @code = -5
    end
  end

  # A write refused because this notebook's path now names a different
  # file: a sync tool, git or a file manager renamed another file onto it
  # while it was open (plan 285, A1). It lasts for this handle's life, and
  # only a reopen reaches the new file. `Burl::Replacement` says why every
  # connection is refused, not only new ones.
  #
  # burl-ui swallows it silently, as it does `HeldElsewhereRefused`: the
  # footer says the file was replaced, and that is the whole explanation.
  class ReplacedRefused < SQLite3::Exception
    def initialize
      @message = "this notebook was replaced on disk by another file, so it " \
                 "is open read-only. Nothing was changed; reopen it to edit."
      # Distinct from the -1, -2 and -5 above, `ReadOnly::Refused`'s -3,
      # and every SQLite code.
      @code = -4
    end
  end

  # A connection refused because nothing is at the notebook's path: the
  # file was moved or deleted while it was open (F4 on BUG note 666). The
  # pool opens each new connection without `CREATE`
  # (`Database.pool_on_existing`), so a pool that needs one finds nothing
  # to open, where it used to create an empty file there.
  #
  # It is also how a write or a save is refused in that state
  # (`Database#path_empty?`, lane-awaysave): through a connection already
  # open, a commit would land in the old path's `-wal`, which the moved
  # file never reads.
  #
  # It does not last, unlike `ReplacedRefused`: nothing is marked, and
  # once the file is back at the path the next connection opens it. So it
  # is not a `ReplacedRefused`, whose rescues say to reopen or restart,
  # and not a `WriteRefused`, which burl-mcp answers with "retry" even
  # after a commit. Its message says nothing about whether anything was
  # written, because it can come after a commit, at the save.
  class PathEmptyRefused < SQLite3::Exception
    def initialize(path : String)
      @message = "#{path}: nothing is at this notebook's path just now (it was " \
                 "moved or deleted), so it cannot be opened or written until it is back."
      # Distinct from the -1 to -5 above, and every SQLite code.
      @code = -6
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
  #
  # ## Why every window starts by resetting the connection (ticket #316)
  #
  # crystal-sqlite3's `Statement#perform_exec` raises on a step that
  # returned `SQLITE_BUSY` **without calling `sqlite3_reset` first**. The
  # statement is cached on the connection and left *active*, and an
  # active statement is exactly what SQLite refuses a `COMMIT` for:
  #
  #     cannot commit transaction - SQL statements in progress
  #
  # So one refused write poisons the connection for every transaction
  # after it, on a connection that looks perfectly healthy and that the
  # pool goes on handing out. Measured: one refused `@db.exec`, then
  # three ordinary write transactions on the same handle -- all three
  # failed, and so did `Database#close`. The ticket saw twenty in a row.
  # It heals only by accident, when something happens to re-run the same
  # SQL, because `perform_exec` resets before it binds.
  #
  # **A rescue is not enough and discarding the connection is not free.**
  # `ROLLBACK` does not reset a statement either (measured -- the retry
  # after a failed commit failed identically). Closing the connection
  # and letting the pool build another does work, and costs: crystal-db
  # finalises the cached statements before it calls `sqlite3_close`, and
  # finalising *the poisoned one* raises, so the close aborts with the
  # handle still open. Measured over ten poisonings, two file
  # descriptors leaked each time and never came back -- which against
  # the 28,298 refusals #313 measured in 65 seconds is not a leak, it is
  # a countdown.
  #
  # ## And why the repair also runs on the way *out* (ticket #319)
  #
  # #316 put the reset at the top of this method — before the next
  # window's `BEGIN` — and that fixed what #316 was looking at, which was
  # the *next write*. It leaves the connection poisoned in the meantime,
  # and the meantime is where a `.burl`'s owner lives: `burl-ui` reads
  # the database eight times a frame and writes only when something is
  # dirty, so between a refused save and the next attempted one there
  # can be hours of nothing but reads.
  #
  # Those reads are the injury, and it is worse than the failed commit
  # #316 chased. **An active statement holds the connection's implicit
  # read transaction open**, so the first read after a refusal opens a
  # snapshot that never closes: `PRAGMA data_version` stops moving,
  # every query keeps answering out of that snapshot, and *nothing
  # raises*. Measured on this tree, one refused `Notes#set_body` and
  # then four peer commits:
  #
  #     peer wrote gen1; reader data_version=3 sees "gen1"
  #     peer wrote gen2; reader data_version=3 sees "gen1"
  #     peer wrote gen3; reader data_version=3 sees "gen1"
  #     peer wrote gen4; reader data_version=3 sees "gen1"
  #
  # It is not a race — the pin lands on whatever the first read after
  # the refusal happens to see, and holding the lock for longer or
  # shorter changes nothing. Live, that is #319: an editor that showed
  # a note two writes out of date for 2h15m while reporting itself in
  # sync, and would have written that buffer back over the newer one
  # had its owner touched a key.
  #
  # So the window resets on the way out as well as on the way in, on
  # every path including the ordinary one. `sqlite3_reset` on an idle
  # statement is a no-op, so the successful case pays a walk over a few
  # dozen cached pointers and nothing else; the alternative is a second
  # rule about which exits need it, and the exits that need it are
  # exactly the ones nobody is thinking about while adding a third.
  #
  # The `ensure` does it *before* the `ROLLBACK`, not after, and that
  # ordering is load-bearing too: `ROLLBACK` is a statement, and SQLite
  # will not run one while another statement on the connection is
  # active. The rollback that "cannot run" below could not run for the
  # same reason the commit could not.
  #
  # So the poison is undone instead, at the one moment it can be: a
  # connection just checked out is held exclusively and has no result
  # set open on it, so every statement it holds can be reset. That is
  # `sqlite3_next_stmt` plus `sqlite3_reset`, the standard C walk, and it
  # is behind crystal-db's back only in the sense that `perform_exec`
  # does the same reset one statement at a time.
  module WriteTransaction
    # Raises the refusal for a write `session` must not take, or returns.
    # **Every write to a notebook asks this first**: `.open` does, and so
    # does each write that opens its own `BEGIN IMMEDIATE` -- the drain
    # (`Import.apply!`) and its adoption of the copy's objects
    # (`Import.read_file`). A write that skips it writes into a file
    # whose schema this build does not know, or that a newer burl wrote;
    # a drain did, until plan 285 UNKNOWNSCHEMA.
    #
    # `newer: false` is the write log's (ADR-0070 section 3): every arm but
    # the two that say a newer burl owns the file. Only `WriteLog` passes
    # it, for its one INSERT.
    def self.refuse_unwritable!(session : DB::Database, newer : Bool = true) : Nil
      # Ticket #108, rebuilt per ADR-0025's amendment: refuse before the
      # write lock is even asked for, and before a connection is even
      # checked out, when this database's schema -- asked once, at
      # `Database.open`/`.create`/`.in_memory`, and cached against this
      # pool's own identity by `Burl::SchemaKnowledge` -- holds an object
      # this build does not recognise. Reading the cache here costs a
      # hash lookup; see `Burl::SchemaKnowledge`'s header and
      # `UnknownSchemaRefused`'s for why the schema is asked rather than
      # `PRAGMA user_version`, and why "missing something known" is
      # deliberately not this check's business (`Burl::Migrate`'s job,
      # not this guard's -- it is what keeps a `.sql` import of an older
      # schema writing normally, whatever stamp the dump arrived with).
      # #563, and **first** because it is the more specific answer. A
      # file from the future usually trips the schema check too, and
      # "your schema is unrecognised" is the less useful of the two
      # things we could tell somebody whose only problem is an old
      # build. On a pure tag bump it is also the *only* one that fires.
      # A replaced file comes before all of these: the refusals below can
      # clear, and this one lasts until a reopen (`ReplacedRefused`).
      raise ReplacedRefused.new if Replacement.replaced?(session)
      # Nothing at the path: moved away or deleted, and over once the file
      # is back (`Database#path_empty?`). The commit would land in the old
      # path's `-wal`, which the moved file never reads.
      if empty = Replacement.empty_path(session)
        raise PathEmptyRefused.new(empty)
      end
      # Damaged (`DamagedRefused`) ahead of held: it lasts until a reopen,
      # and a held file's lock can free while this one is still damaged.
      SchemaKnowledge.damaged(session).try { |reason| raise DamagedRefused.new(reason) }
      # Not writable on disk at open: lasts until a reopen, as damage does.
      raise UnwritableRefused.new if SchemaKnowledge.unwritable?(session)
      # Open 360: held elsewhere, and first -- see `HeldElsewhereRefused`.
      raise HeldElsewhereRefused.new if SchemaKnowledge.held_elsewhere?(session)
      return unless newer
      raise NewerFileRefused.new if SchemaKnowledge.from_the_future?(session)

      unless (unknown = SchemaKnowledge.unknown_objects_for(session)).empty?
        raise UnknownSchemaRefused.new(unknown)
      end
    end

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
    #
    # `log_only: true` is `WriteLog`'s window and no one else's: it skips
    # the newer-file arms, here and in `SchemaKnowledge.recheck!`, so the
    # log's one INSERT can land on a file a newer burl upgraded. Its block
    # checks the log's frozen shape under the lock before it writes.
    def self.open(session : DB::Database | DB::Connection, log_only : Bool = false, &)
      return yield session if session.is_a?(DB::Connection)

      refuse_unwritable!(session, newer: !log_only)
      # ADR-0074 section 2: while the window's queue holds changes, a new
      # write waits behind them rather than landing first.
      raise QueueAhead.new if WriteQueue.ahead?(session)

      conn = session.checkout
      # Before anything else: undo whatever an earlier refusal left
      # behind on this connection (#316). Without it the `COMMIT` below
      # is the statement that pays for a write that failed minutes ago,
      # somewhere else entirely.
      reset_statements(conn)
      # `.with_busy_timeout`'s override, on this connection for this
      # window only. Restored before BOTH releases below: a pooled
      # connection handed back with the override would make the pool's
      # next ordinary write refuse where it should have waited.
      restore_timeout = apply_busy_timeout(conn)

      begin
        @@windows_begun.add(1, :relaxed)
        conn.exec "BEGIN IMMEDIATE"
        started!(Fiber.current)
      rescue ex : SQLite3::Exception
        # Nothing ran, so nothing has to be undone -- but the refused
        # `BEGIN IMMEDIATE` is itself a statement left active, and a
        # connection handed back to the pool in that state answers every
        # later read out of one frozen snapshot (#319). So it is reset
        # here rather than at the top of the next window: there may not
        # be a next window for hours, and the reads in between are what
        # go wrong.
        reset_statements(conn)
        restore_busy_timeout(conn, restore_timeout)
        conn.release
        raise WriteRefused.new(ex)
      end

      # From here until the release below, this connection is inside a
      # window -- which is the question `Burl::WriteAudit` puts to every
      # row written. It has to be tracked rather than read back off
      # `sqlite3_get_autocommit`, because FTS5 flushes part of its index
      # during the `COMMIT` below with the autocommit flag already
      # reset; see `WriteAudit`'s header. Unarmed, which is every run
      # but the spec suite's, both calls return on their first line.
      WriteAudit.enter(conn)
      committed = false
      begin
        # Inside the window, so a refusal rolls back like any other raise.
        SchemaKnowledge.recheck!(session, conn) unless log_only
        result = yield conn
        # Read under the same lock, so the next write's tag check starts
        # past this write's own objects rather than reading them back; kept
        # only once the COMMIT lands, since rolled-back rowids are reused.
        # Before the COMMIT, so a raise rolls the whole window back.
        QuestionTicks.check!(conn)
        written_to = SchemaKnowledge.objects_high_water(conn)
        begin
          conn.exec "COMMIT"
          committed = true
          # Not the log's window: it skipped the tag check, so moving the
          # mark would step past a newer burl's objects unread, and the
          # next ordinary write would no longer be refused (WLOG-2).
          SchemaKnowledge.mark_written!(session, written_to) unless log_only
        rescue ex : SQLite3::Exception
          # A `COMMIT` that does not commit leaves nothing durable, so
          # the caller is told what a refusal at `BEGIN` tells it:
          # nothing was written, call again. The `ensure` below rolls the
          # window back, and the next window on this connection resets
          # whatever is still active on it. A file replaced since the
          # check above is refused here by `Replacement`'s commit hook,
          # and named as such, and so is a file moved away since.
          raise ReplacedRefused.new if Replacement.replaced?(session)
          if empty = Replacement.empty_path(session)
            raise PathEmptyRefused.new(empty)
          end
          raise WriteRefused.new(ex)
        end
        result
      ensure
        # Before the `ROLLBACK` below and before the release above it:
        # a statement the failed step left active blocks the rollback
        # for the same reason it blocked the commit, and -- the reason
        # #319 exists -- it pins every read this connection serves
        # afterwards to one snapshot, silently.
        reset_statements(conn)
        WriteAudit.leave(conn)
        QuestionTicks.closed
        unless committed
          begin
            conn.exec "ROLLBACK"
          rescue
            # A rollback that cannot run leaves the transaction to be
            # undone by the connection closing, which is what SQLite
            # does with an abandoned one. It must never replace the
            # error the caller is trying to report.
          end
        end
        restore_busy_timeout(conn, restore_timeout)
        conn.release
      end
    end

    # Plan 185's backlog (burl-ff, note 379): a write a person makes from
    # inside a frame -- committing or removing a remark -- refuses at once
    # on a held lock instead of waiting out the connection's
    # `busy_timeout` (5 s, the connection URI's) with the window frozen.
    # Every `.open` inside `block` sets this busy timeout on its own
    # checked-out connection for its own window, and puts the
    # connection's value back before releasing it, so nothing outside
    # the window sees it. Nested scopes restore the outer one.
    #
    # **The opening fiber's alone** (plan 285, lane-busywrites,
    # 2026-10-07). This said "a class variable is enough: one thread, and
    # the frame runs a write to completion before anything else runs" --
    # true while the scope covered one autosave write, and not once it
    # covers a whole frame: anything in the frame that yields hands a turn
    # to another fiber, and the serve host's opt-in POST /receive writes
    # from one. A class-wide 0 refused that fiber's write at once
    # (measured: 0.06 ms against 5 s; write_transaction_busy_spec.cr). So
    # the override is kept per fiber, and the lock is for the one other
    # thread a process here has (`Network::CONTEXT`), which writes nothing
    # today but would not be the first to start.
    @@busy_timeouts = {} of Fiber => Int32
    @@busy_timeouts_lock = Mutex.new

    def self.with_busy_timeout(ms : Int32, &)
      fiber = Fiber.current
      previous = @@busy_timeouts_lock.synchronize do
        @@busy_timeouts[fiber]?.tap { @@busy_timeouts[fiber] = ms }
      end
      begin
        yield
      ensure
        @@busy_timeouts_lock.synchronize do
          previous ? (@@busy_timeouts[fiber] = previous) : @@busy_timeouts.delete(fiber)
        end
      end
    end

    # The ordinary wait, restored for `block` inside any refuse-at-once
    # scope a caller opened (plan 285, lane-busywrites, 2026-10-07): for a
    # path of several windows that must not be cut off part way -- an
    # archive, an import, a conflict resolution. The audit behind the list
    # is in note 404.
    def self.waiting(&)
      with_busy_timeout(Database::BUSY_TIMEOUT_MS) { yield }
    end

    # Plan 2623 slice 6, undo and redo never wait: `block`'s first window
    # refuses at once on a held lock, so a path that cannot begin writes
    # nothing and the frame never waits on it. Once that window has
    # begun, the rest of the path waits as `.waiting` does, so a path of
    # several windows that started is not cut off part way, the reason
    # `.waiting` exists (note 404).
    @@starting_at_once = Set(Fiber).new

    def self.starting_at_once(&)
      fiber = Fiber.current
      outer = @@busy_timeouts_lock.synchronize { !@@starting_at_once.add?(fiber) }
      begin
        with_busy_timeout(0) { yield }
      ensure
        @@busy_timeouts_lock.synchronize { @@starting_at_once.delete(fiber) } unless outer
      end
    end

    # After a window of `.starting_at_once`'s began: the windows after it wait.
    private def self.started!(fiber : Fiber) : Nil
      @@busy_timeouts_lock.synchronize do
        @@busy_timeouts[fiber] = Database::BUSY_TIMEOUT_MS if @@starting_at_once.delete(fiber)
      end
    end

    # **The specs' witness for "refused at once"** (plan 281 LOADBOUNDS):
    # the fiber and the busy timeout of the last scoped window, set just
    # before its `BEGIN IMMEDIATE`. A spec asserts `{Fiber.current, 0}` --
    # the write could not wait -- instead of timing it, which flaked under
    # load. It records a value `#apply_busy_timeout` already computed,
    # inside the lock it already takes: a value-type tuple, so nothing is
    # allocated, and an unscoped window returns before it is written.
    # Nothing reads it but the specs.
    @@last_scoped_begin : {Fiber, Int32}? = nil

    def self.last_scoped_begin : {Fiber, Int32}?
      @@busy_timeouts_lock.synchronize { @@last_scoped_begin }
    end

    def self.forget_last_scoped_begin! : Nil
      @@busy_timeouts_lock.synchronize { @@last_scoped_begin = nil }
    end

    # **The specs' witness for "began no write"** (plan 281 LOADBOUNDS-3):
    # how many windows have reached their `BEGIN IMMEDIATE`, scoped or
    # not. Only a write waits on a held lock (WAL readers never do), so a
    # path that must not wait asserts this did not move, instead of
    # timing itself. `.last_scoped_begin` cannot say it: an unscoped
    # window never writes that. One relaxed atomic add per window; nothing
    # reads it but the specs.
    # It exists only so a spec can witness that event: nothing in the app
    # reads it, and no behaviour should be built on it.
    @@windows_begun = Atomic(Int64).new(0)

    def self.windows_begun : Int64
      @@windows_begun.get(:relaxed)
    end

    # The connection's own busy timeout, when this window overrides it;
    # nil when there is no override to undo.
    private def self.apply_busy_timeout(conn : DB::Connection) : Int64?
      ms : Int32 = @@busy_timeouts_lock.synchronize do
        fiber = Fiber.current
        @@busy_timeouts[fiber]?.tap { |set| @@last_scoped_begin = {fiber, set} if set }
      end || return nil
      own = conn.scalar("PRAGMA busy_timeout").as(Int64)
      conn.exec "PRAGMA busy_timeout = #{ms}"
      own
    end

    private def self.restore_busy_timeout(conn : DB::Connection, own : Int64?) : Nil
      conn.exec "PRAGMA busy_timeout = #{own}" if own
    end

    # The scope's override on one connection for `block`, for a statement
    # that waits on the busy handler outside `.open` -- `Database#save`'s
    # WAL checkpoint (plan 285, lane-autosavefreeze: inside
    # `.with_busy_timeout(0)` it still waited the full 5 s, measured).
    # Restored in `ensure`, as `.open` restores before its releases.
    # Outside a scope it changes nothing.
    def self.under_override(conn : DB::Connection, &)
      own = apply_busy_timeout(conn)
      begin
        yield
      ensure
        restore_busy_timeout(conn, own)
      end
    end

    # The same repair, asked for from outside a write.
    #
    # `Database#close` is the caller: closing finalises every cached
    # statement, and finalising one whose last step was refused raises
    # (`sqlite3_finalize` returns that step's code), which aborts the
    # sweep with the connection's handle still open. Running the reset
    # first makes the close ordinary again.
    #
    # Best-effort by construction: it reaches whichever connection the
    # pool hands over, which for burl's pools is the one there is. A
    # failure here must never stop a close.
    def self.clear_refusals(db : DB::Database) : Nil
      db.using_connection { |conn| reset_statements(conn) }
    rescue
    end

    # The same repair, addressed to a connection the caller already
    # holds (#319).
    #
    # `.clear_refusals` takes whichever connection the pool hands over,
    # which is the right shape for `Database#close` -- it is repairing
    # the pool on the way out and does not care which handle it gets.
    # It is the wrong shape for a caller that is about to *read* on a
    # particular connection, because a repair on connection A does
    # nothing for the frozen snapshot connection B is serving. Hence a
    # second entry point rather than a second argument: the difference
    # is which connection, and the caller is the only one that knows.
    #
    # The safety contract is `.reset_statements`' own and is not
    # weakened by making it reachable: the connection must be one the
    # caller has checked out (so it is held exclusively) with no result
    # set open on it. `DB::Database#using_connection` is exactly that.
    def self.repair(conn : DB::Connection) : Nil
      reset_statements(conn)
    end

    # `BEGIN IMMEDIATE` on a connection the caller already holds, for a
    # transaction that cannot run inside `.open`: the import's two, on the
    # connection its reads are on, and the migration's, which turns foreign
    # keys off before it begins. The caller commits and rolls back.
    #
    # Refused by another connection's lock, it says so as `.open` does:
    # `WriteRefused`, with no statement left active on `conn`, which goes on
    # being used. A bare `BEGIN IMMEDIATE` left one, so the connection's next
    # `COMMIT` failed (#316) and its reads stayed at one snapshot (#319).
    # Any other error is passed on as it is.
    def self.begin!(conn : DB::Connection) : Nil
      conn.exec "BEGIN IMMEDIATE"
    rescue ex : SQLite3::Exception
      reset_statements(conn)
      raise ex unless (ex.code & 0xff) == Database::SQLITE_BUSY
      raise WriteRefused.new(ex)
    end

    # Resets every prepared statement the connection is holding.
    #
    # The repair for #316, and the reason it is safe here and nowhere
    # else: a connection that has just been checked out is held
    # exclusively and can have no result set open on it (a `DB::Database`
    # query that keeps one keeps the connection with it), so nothing is
    # mid-iteration over a statement this touches. `sqlite3_reset` on an
    # idle statement is a no-op, and on the one statement that matters it
    # clears the `SQLITE_BUSY` its last step left behind -- which is the
    # difference between a connection that can commit and one that
    # cannot.
    #
    # The return code is deliberately ignored: `sqlite3_reset` returns
    # the error of the evaluation it is clearing, which is exactly the
    # stale code being thrown away here.
    protected def self.reset_statements(conn : DB::Connection) : Nil
      return unless conn.is_a?(SQLite3::Connection)
      handle = conn.to_unsafe
      stmt = LibSQLite3.next_stmt(handle, Pointer(Void).null.as(LibSQLite3::Statement))
      until stmt.null?
        LibSQLite3.reset(stmt)
        stmt = LibSQLite3.next_stmt(handle, stmt)
      end
    end
  end
end
