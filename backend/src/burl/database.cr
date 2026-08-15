require "sqlite3"
require "db"
require "uri"
require "./zip_writer"
require "./sql_export"
require "./html_export"
# `Notes` only for `#export_html`'s subtree selection: tree traversal is
# a recursive CTE that ADR-0006 put in exactly one place, and a second
# copy of it here to avoid one `require` would be the wrong trade.
require "./notes"
require "./migrate"

module Burl
  # A `.burl` file, opened or freshly created (ADR-0011: SQLite database +
  # derived ZIP "lean tail"; ADR-0012: this is a library `ui/` links
  # in-process, not a service).
  class Database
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

    # Embedded at compile time, not read from a runtime-relative path — the
    # packaged binary must not depend on `backend/db/schema.sql` still
    # being next to it on disk.
    SCHEMA_SQL = {{ read_file("#{__DIR__}/../../db/schema.sql") }}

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

    private def initialize(@path, @db)
    end

    # Opens an existing `.burl`. SQLite parses a file from the front and
    # records its own true size in its header, so a trailing ZIP tail
    # (which SQLite never sees) is simply invisible to it — opening a
    # polyglot file is an ordinary SQLite open, nothing polyglot-specific
    # to do here.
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
    def self.open(path : String) : Database
      raise NotFoundError.new(path) unless File.exists?(path)
      database = new(path, connect(path))
      database.save if Migrate.run(database.db)
      database
    end

    # Creates a brand-new `.burl`: a fresh SQLite database with
    # `schema.sql` applied, then an initial lean tail so the file is a
    # valid polyglot from the moment `create` returns (see `#save`).
    def self.create(path : String) : Database
      raise AlreadyExistsError.new(path) if File.exists?(path)
      apply_schema(path)
      database = new(path, connect(path))
      database.save
      database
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
      db = DB.open("sqlite3::memory:?foreign_keys=1" \
                   "&initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1" \
                   "&checkout_timeout=0.5&retry_attempts=0")
      apply_schema_to(db)
      new(path, db)
    end

    def close : Nil
      @db.close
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
    def data_version : Int64
      @db.scalar("PRAGMA data_version").as(Int64)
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
    # `Save as…` is what gives it a file), and a `.burl` deleted out from
    # under a running app. Without this the failure was an `Errno` out of
    # `File.open(@path, "r+")` two statements below — after the WAL
    # checkpoint had already run — which named neither the cause nor the
    # file.
    def save : Nil
      raise NotFoundError.new(@path) unless File.exists?(@path)
      with_exclusive_file { |file| rebuild_lean_tail(file) }
    end

    # The cross-process mutex ADR-0015 puts around every sequence that
    # rewrites `@path` out from under SQLite.
    #
    # `flock` rather than anything SQLite offers, because the dangerous
    # steps are the ones SQLite cannot see: `File#truncate` and the
    # append are raw file operations on bytes SQLite has no lock on and
    # no opinion about. It is advisory and, on Linux, an entirely
    # separate mechanism from the `fcntl` record locks SQLite itself
    # uses — so taking it cannot deadlock against or interfere with
    # SQLite's own locking, which is the property that makes locking the
    # `.burl` itself safe.
    #
    # And the `.burl` itself rather than a sidecar `<path>.lock`: a lock
    # file next to the database would be a second file to leave behind,
    # to clean up, and to explain, against ADR-0010's whole premise that
    # a `.burl` is one portable file you can mail to somebody.
    #
    # Blocking, deliberately. The peer holds this for a few milliseconds
    # (`backend/db/save_perf_bench.cr`), and the alternative — skip the
    # save when it is contended — is a silent lie: the caller believes
    # the file was written.
    private def with_exclusive_file(&)
      File.open(@path, "r+") do |file|
        file.flock_exclusive { yield file }
      end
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
    private def rebuild_lean_tail(file : File) : Nil
      @db.exec "PRAGMA wal_checkpoint(TRUNCATE)"
      page_count = @db.scalar("PRAGMA page_count").as(Int64)
      page_size = @db.scalar("PRAGMA page_size").as(Int64)
      true_size = page_count * page_size

      # Built before the truncate, not after. Either order is correct,
      # but this one keeps the window in which the file on disk is a bare
      # SQLite database rather than a polyglot down to a single write —
      # and `tail_entries` reads every note body, which is by far the
      # slowest part of this method.
      tail = ZipWriter.build(tail_entries)

      file.truncate(true_size)
      # `truncate` does not move the file position, and the handle is
      # open in `r+` rather than append mode, so without this the tail
      # would land at offset zero — on top of the database header.
      file.seek(true_size)
      file.write(tail)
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

    # Both PRAGMAs above are header reads, not scans, so this is cheap
    # enough to ask on every autosave tick rather than on a schedule of
    # its own.
    def needs_compaction?(min_bytes : Int64 = COMPACT_MIN_BYTES,
                          min_ratio : Float64 = COMPACT_MIN_RATIO) : Bool
      # Nothing on disk is nothing to compact -- an `.in_memory`
      # session, or a file deleted out from under a running app. Same
      # guard `#save` makes, and asked first so the PRAGMAs below are
      # not run for a database that could not be rewritten anyway.
      return false unless File.exists?(@path)
      free = reclaimable_bytes
      return false if free < min_bytes
      total = @db.scalar("PRAGMA page_count").as(Int64) *
              @db.scalar("PRAGMA page_size").as(Int64)
      return false if total.zero?
      free.to_f / total.to_f >= min_ratio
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
    def compact! : Nil
      raise NotFoundError.new(@path) unless File.exists?(@path)
      with_exclusive_file do |file|
        @db.exec "VACUUM"
        rebuild_lean_tail(file)
      end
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
    # one).
    def save_copy_to(path : String) : Nil
      raise AlreadyExistsError.new(path) if File.exists?(path)
      @db.exec "VACUUM INTO :path", path
      File.open(path, "a") { |f| f.write(ZipWriter.build(tail_entries)) }
    end

    # Every note as a markdown file under `directory`, mirroring the note
    # tree -- the "Export Markdown..." menu entry.
    #
    # This is deliberately not a second markdown export. `#notes_as_markdown`
    # already builds precisely this content on every single `#save`, into
    # the `.burl` file's ZIP tail (ADR-0011), and it stays the one
    # function that decides what a note looks like as markdown; the only
    # thing that differs here is where the bytes land. Writing the files
    # from that same hash rather than unzipping the tail off disk is what
    # keeps this honest in the other direction too: the tail is only as
    # fresh as the last save, and an export that quietly handed back
    # yesterday's text because nothing had saved since would be worse
    # than no export at all.
    #
    # The README that shares the tail with those notes is not written
    # out: it explains the polyglot `.burl` format, which is exactly the
    # thing a directory of markdown files no longer is.
    def export_markdown(directory : String) : Nil
      raise AlreadyExistsError.new(directory) if File.exists?(directory)
      notes_as_markdown.each do |name, body|
        path = File.join(directory, markdown_export_path(name))
        Dir.mkdir_p(File.dirname(path))
        File.write(path, body)
      end
    end

    # A tail entry name (`notes/<id>-<title>.md`) as a path safely under
    # the export directory. Everything past the leading directory
    # collapses into one filename component: a note titled `../../etc`
    # is a perfectly ordinary ZIP entry name and a directory escape as a
    # filesystem path, and this is the one place the two representations
    # differ enough to matter.
    private def markdown_export_path(name : String) : String
      parts = name.split('/')
      return parts[0] if parts.size == 1
      File.join(parts[0], parts[1..].join('-'))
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
    # Refuses to overwrite, the same call `#export_markdown` makes.
    def export_html(directory : String, root_id : Int64? = nil,
                    depth : Int32 = HTML_EXPORT_MAX_DEPTH) : Nil
      raise AlreadyExistsError.new(directory) if File.exists?(directory)
      notes = Notes.new(@db)
      selected =
        if root_id
          root = notes.find(root_id)
          raise ArgumentError.new("no note #{root_id} to export") unless root
          [root] + notes.subtree(root_id, depth)
        else
          notes.all
        end
      HtmlExport.write(selected, directory, title: File.basename(@path))
    end

    # The whole SQL text of this database (schema + rows) at `path` --
    # the "Export SQL..." menu entry. See `Burl::SqlExport` for what it
    # emits and why it is not the sqlite3 shell's `.dump`.
    #
    # Refuses to overwrite, the same call `#save_copy_to` makes for the
    # same reason.
    def export_sql(path : String) : Nil
      raise AlreadyExistsError.new(path) if File.exists?(path)
      File.open(path, "w") { |f| SqlExport.write(@db, f) }
    end

    # The lean tail's contents: the README, then every note as markdown.
    # One definition, because `#save` and `#save_copy_to` write the same
    # tail to different files and a copy whose tail was built a second
    # way would not be the same document.
    private def tail_entries : Array(ZipWriter::Entry)
      entries = [ZipWriter::Entry.new("README.txt", README_TEXT.to_slice)]
      notes_as_markdown.each do |name, body|
        entries << ZipWriter::Entry.new(name, body.to_slice)
      end
      entries
    end

    private def notes_as_markdown : Hash(String, String)
      out = {} of String => String
      @db.query "SELECT id, title, body FROM notes ORDER BY id" do |rs|
        rs.each do
          id = rs.read(Int64)
          title = rs.read(String)
          body = rs.read(String)
          out["notes/#{id}-#{title}.md"] = "# #{title}\n\n#{body}\n"
        end
      end
      out
    end

    # Applies schema.sql to a brand-new file via a raw sqlite3_exec call,
    # bypassing crystal-db entirely for this one bootstrapping step:
    # crystal-db's prepared-statement API only compiles one statement at a
    # time, but schema.sql's triggers contain `;`-separated statements
    # inside their own BEGIN..END bodies, which a naive split-on-`;` would
    # break. sqlite3_exec (the same call crystal-sqlite3's own Connection
    # uses internally for its pragma_statement) parses the whole script
    # correctly in one call.
    private def self.apply_schema(path : String) : Nil
      handle = uninitialized LibSQLite3::SQLite3
      flags = SQLite3::Flag::READWRITE | SQLite3::Flag::CREATE
      code = LibSQLite3.open_v2(path, pointerof(handle), flags, nil)
      raise SQLite3::Exception.new(handle) unless code.zero?

      begin
        err = Pointer(UInt8).null
        code = LibSQLite3.exec(handle, SCHEMA_SQL, nil, nil, pointerof(err))
        raise SQLite3::Exception.new(handle) unless code.zero?
      ensure
        LibSQLite3.close(handle)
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
    private def self.apply_schema_to(db : DB::Database) : Nil
      db.using_connection do |conn|
        handle = conn.as(SQLite3::Connection).to_unsafe
        err = Pointer(UInt8).null
        code = LibSQLite3.exec(handle, SCHEMA_SQL, nil, nil, pointerof(err))
        raise SQLite3::Exception.new(handle) unless code.zero?
      end
    end

    private def self.connect(path : String) : DB::Database
      # journal_mode=WAL and foreign_keys=1 are set via URI query params,
      # which crystal-sqlite3's Connection applies as a PRAGMA statement on
      # every physical connection it opens (SQLite has both off by default
      # per-connection) — exactly the "every opener must set these"
      # requirement ADR-0011 spells out.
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
      encoded = URI.encode_path(File.expand_path(path))
      DB.open("sqlite3://#{encoded}?journal_mode=WAL&foreign_keys=1" \
              "&busy_timeout=#{BUSY_TIMEOUT_MS}&wal_autocheckpoint=0")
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
