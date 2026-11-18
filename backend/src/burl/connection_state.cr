require "./database"

module Burl
  # What one open handle on a `.burl` looks like right now (#563,
  # ADR-0044 §2).
  #
  # ## What it is for, which decides everything else about it
  #
  # burl crashed once with `database disk image is malformed`, on
  # 2026-09-16, and thirteen reproduction arms across two sessions have
  # all come back green. The reason it is unreproduced is not a missing
  # arm. The report burl wrote that day carried mode, selected note,
  # frame, save-in-flight and body-unsaved -- everything about the *app*
  # and nothing about the *connection*. One occurrence carrying what is
  # below would have named it.
  #
  # So the question this struct is built to answer is not "how is the
  # database doing". It is: **if that crash happened again tomorrow,
  # would the report on disk let somebody name the cause?**
  #
  # ## It cannot fail, and that is the single most important property
  #
  # Every read below is taken individually and every one of them is
  # allowed to fail on its own. `.of` never raises, whatever state the
  # connection is in — because the case this exists for is precisely a
  # database that has stopped answering, and a reader that took the
  # connection down with it would be absent from every report it was
  # written for.
  #
  # A failed read leaves its field `nil` **and puts the field's name in
  # `#unreadable`**. Those two facts together are what keep "this
  # database has no WAL" and "asking about the WAL raised" apart. A nil
  # on its own cannot say which, and a reader whose failure is
  # indistinguishable from a boring answer is a reader nobody can quote.
  #
  # The bare `rescue Exception` in `.read` is deliberate, and it is the
  # exception to this repo's standing refusal of them (`Burl::Cli.run`
  # argues that case, and it is right everywhere else). The argument
  # there is that a swallowed `NilAssertionError` hides a burl bug. Here
  # the *entire contract* is totality in the fault path: the caller is
  # an `at_exit` with an unhandled exception already in flight, and
  # anything this method raises replaces the exception the person
  # actually needs.
  #
  # ## What it does not do
  #
  # **It is not `Burl::Stats` and does not build one.** `Stats.of`
  # already computes `page_size`, `page_count` and — through
  # `Database#reclaimable_bytes` and `#garbage_bytes` — the reclaimable
  # figures, so this reuses those two `Database` methods rather than
  # re-deriving anything from PRAGMAs, and names its fields the way
  # `Stats` names them so the two can be read side by side.
  #
  # What it does not do is construct a `Stats`, for two reasons that are
  # both about the fault path. A `Stats` is all-or-nothing: one raise
  # anywhere in it and a caller gets no fields at all, where this one
  # loses exactly the field that failed. And it costs a full `objects`
  # scan plus `Merkle#tag_mismatches` and `#body_mismatches` — three
  # walks nothing here asked for, over a database that has just broken.
  #
  # **It reads no note content of any kind**, and that is a boundary
  # rather than an oversight. ADR-0044 §3 permits a span to carry counts,
  # byte sizes, page counts, durations, version numbers, pragma values
  # and booleans, and refuses bodies, titles, queries and paths. Every
  # field below but `#path` is in the permitted list. `#path` is here
  # because the crash report is written to the person's own disk and
  # goes nowhere (§3's own contrast, which names `CrashReport::Context`);
  # **anything exporting this must decide about `#path` for itself.**
  #
  # **And it walks nothing.** `#garbage_bytes` is what the session
  # already knows (`Merkle#known_garbage_bytes`), and nil when only a
  # full walk of the object store could say. That walk is what
  # `Database#garbage_bytes` does on a cold handle, and it took 11.27 s
  # on a copy of burl.burl (334 MB): run from the `burl.db.open` span,
  # it held every traced burl-mcp's `initialize` past the client's 30-s
  # connect budget (plan 281, OPENFAST). An open, a close and a crash
  # each ask for this, and none of them is a reason to start a full walk;
  # a remembered answer is still brought up to date from the roots added
  # since it was taken, which is bounded by those roots.
  #
  # **And it is named for what it is.** Nothing in it belongs to an
  # exporter, nothing in it needs one, and with the OpenTelemetry work
  # cancelled tomorrow every field would still be worth having.
  struct ConnectionState
    # A `-wal` or `-shm` beside the database.
    #
    # `present` is separate from `bytes` because absence is the
    # interesting answer. In WAL mode both sidecars exist for as long as
    # a connection is open, so **a missing one under a live handle is the
    # `(deleted)` the #563 specimen showed** — somebody unlinked it out
    # from under SQLite, which goes on writing to the inode it still
    # holds. A `present: false` beside an `opened_inode` that still
    # matches the path is that specimen's exact signature.
    record Sidecar, present : Bool, bytes : Int64?

    getter path : String
    getter in_memory : Bool

    # `Database#opened_at`, and how long ago that was. Wall clock; see
    # that field for why, and for what it costs.
    getter opened_at : Time
    getter open_for : Time::Span

    getter external_changes_seen : Int32
    getter saves_issued : Int32
    getter compactions_issued : Int32
    getter migrated_at_open : Bool

    # The inode this handle opened, against the one at the path now.
    # `Database#opened_inode` carries the argument for why the first is
    # a sound proxy for the descriptor SQLite holds.
    getter opened_inode : UInt64?
    getter current_inode : UInt64?

    # `PRAGMA data_version` — the counter that moves when *another*
    # connection commits. Read through `Database#data_version`, which
    # repairs the connection first (#319); asking `@db` directly would
    # be a second implementation of a rule that exists because the naive
    # read lies without raising.
    getter data_version : Int64?

    getter page_size : Int64?
    getter page_count : Int64?
    getter freelist_count : Int64?

    # `PRAGMA schema_version` — the schema cookie SQLite bumps on every
    # DDL statement. **Not `user_version`**, which is the next field, and
    # the two are easy to confuse: `Burl::Stats` calls `user_version`
    # its `schema_version`, so a reader holding both reports needs to
    # know that `Stats#schema_version` and `ConnectionState#schema_cookie`
    # are different numbers about different things.
    getter schema_cookie : Int64?

    # `PRAGMA user_version` — the integer `Burl::Migrate` stamps. Read
    # off the file rather than assumed from `Migrate::CURRENT_VERSION`,
    # because the whole value of having it in a crash report is the case
    # where they disagree (#542 was exactly that).
    getter user_version : Int64?

    getter file_bytes : Int64?
    getter wal : Sidecar
    getter shm : Sidecar

    # `Database#reclaimable_bytes`, which is the freelist in bytes —
    # named as `Stats` names it, because `Database` calls the same number
    # `reclaimable_bytes` and `Stats` calls it `freelist_bytes`, and only
    # one of those two can be right beside `#garbage_bytes`.
    getter freelist_bytes : Int64?
    # Nil on a handle nothing has walked yet: see this struct's header.
    getter garbage_bytes : Int64?

    # `Database#last_needs_compaction`: the answer the gate last gave on
    # this handle, **never recomputed here**. Nil means the gate has not
    # been asked this session, which is a different fact from "no".
    getter needs_compaction : Bool?

    # The names of the fields above whose read raised, in the order they
    # were attempted. Empty in the ordinary case, which is what makes a
    # non-empty list worth reading.
    getter unreadable : Array(String)

    def initialize(@path, @in_memory, @opened_at, @open_for,
                   @external_changes_seen, @saves_issued, @compactions_issued,
                   @migrated_at_open, @opened_inode, @current_inode,
                   @data_version, @page_size, @page_count, @freelist_count,
                   @schema_cookie, @user_version, @file_bytes, @wal, @shm,
                   @freelist_bytes, @garbage_bytes, @needs_compaction,
                   @unreadable)
    end

    # Has the file at `#path` been replaced since this handle opened it?
    #
    # Three answers, not two. `nil` is "one of the two inodes is
    # unknown", which is the ordinary state of an in-memory session and
    # is not evidence either way.
    def inode_replaced? : Bool?
      opened = @opened_inode
      current = @current_inode
      return nil if opened.nil? || current.nil?
      opened != current
    end

    # Everything a compaction would hand back: the same sum
    # `Stats#reclaimable_bytes` reports, and nil unless both halves were
    # readable — a sum missing one term is not a smaller sum, it is a
    # wrong one.
    def reclaimable_bytes : Int64?
      free = @freelist_bytes
      garbage = @garbage_bytes
      return nil if free.nil? || garbage.nil?
      free + garbage
    end

    # Read the state of `database`. **Never raises**; see this struct's
    # header for why that is the property the whole thing is built
    # around.
    #
    # The plain fields come first and cannot fail — they are ivars on
    # `Database`. Everything after them touches SQLite or the
    # filesystem, and every one of those is taken through `.read`.
    def self.of(database : Database, now : Time = Time.local) : ConnectionState
      failed = [] of String
      path = database.path
      ConnectionState.new(
        path: path,
        in_memory: database.in_memory?,
        opened_at: database.opened_at,
        open_for: now - database.opened_at,
        external_changes_seen: database.external_changes_seen,
        saves_issued: database.saves_issued,
        compactions_issued: database.compactions_issued,
        migrated_at_open: database.migrated_at_open?,
        opened_inode: database.opened_inode,
        # Not read for an in-memory session, for the reason
        # `Database#in_memory?` gives: that path names where the database
        # *would* go, and a file already sitting there belongs to
        # somebody else.
        current_inode: database.in_memory? ? nil : Database.inode_of(path),
        data_version: read(failed, "data_version") { database.data_version },
        page_size: read(failed, "page_size") { database.db.scalar("PRAGMA page_size").as(Int64) },
        page_count: read(failed, "page_count") { database.db.scalar("PRAGMA page_count").as(Int64) },
        freelist_count: read(failed, "freelist_count") { database.db.scalar("PRAGMA freelist_count").as(Int64) },
        schema_cookie: read(failed, "schema_cookie") { database.db.scalar("PRAGMA schema_version").as(Int64) },
        user_version: read(failed, "user_version") { database.db.scalar("PRAGMA user_version").as(Int64) },
        file_bytes: read(failed, "file_bytes") { file_size(path) },
        wal: sidecar(failed, "wal", "#{path}-wal"),
        shm: sidecar(failed, "shm", "#{path}-shm"),
        freelist_bytes: read(failed, "freelist_bytes") { database.reclaimable_bytes },
        garbage_bytes: read(failed, "garbage_bytes") { database.merkle.known_garbage_bytes },
        needs_compaction: database.last_needs_compaction,
        unreadable: failed,
      )
    end

    # One read, its failure recorded rather than raised. See the header
    # for why the rescue is this broad here and nowhere else.
    private def self.read(failed : Array(String), name : String, & : -> T) : T? forall T
      yield
    rescue Exception
      failed << name
      nil
    end

    # Nil rather than zero for a file that is not there, which is the
    # distinction the whole sidecar question turns on.
    private def self.file_size(path : String) : Int64?
      File.exists?(path) ? File.size(path).to_i64 : nil
    end

    private def self.sidecar(failed : Array(String), name : String, path : String) : Sidecar
      bytes = read(failed, name) { file_size(path) }
      # `present` off the size rather than off a second `File.exists?`:
      # two questions asked a moment apart can disagree, and a sidecar is
      # exactly the file another process is unlinking. A read that raised
      # reports `present: false` and has its name in `#unreadable`, which
      # is the pair a reader needs to tell it from a real absence.
      Sidecar.new(present: !bytes.nil?, bytes: bytes)
    end
  end
end
