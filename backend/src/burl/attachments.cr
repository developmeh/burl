require "compress/zlib"
require "digest/sha256"
require "json"
require "./attachment"
require "./write_transaction"

module Burl
  # Add/list/open/remove over `schema.sql`'s three attachment shapes
  # (ADR-0011's two embedded tiers plus `shortcuts`), the same way `Notes`
  # is add/list/move/remove over `notes` -- one class per domain concern,
  # taking the same `DB::Database` every caller already has. Each method
  # here is a transcription of one query in `backend/db/queries.sql`, in
  # the same order and with the same caveats; if `queries.sql` changes,
  # change this to match, not the other way around.
  #
  # ## Which tier a file lands in, and who decides
  #
  # Two independent boundaries, deliberately kept apart:
  #
  # - **link vs. embed** is a *preference*, so its threshold is a caller
  #   parameter (`#add_file`'s `link_threshold_mb`), read by the UI from
  #   `Settings` and passed down. This class never reads `Settings`, for
  #   the same layering reason `Notes` doesn't: the backend must stay
  #   usable without a UI.
  # - **tier 1 vs. tier 2** is a *fact about the schema* -- `sqlar`'s own
  #   `CHECK (sz <= 67108864)` -- so it is `SQLAR_MAX_BYTES` here, not a
  #   parameter. Nothing about a user preference can move it.
  #
  # ## Compression
  #
  # `Compress::Zlib`, never `Compress::Deflate`, and the difference is not
  # cosmetic. `Compress::Deflate::Writer` opens zlib with a *negative*
  # window size (`deflateInit2(..., -MAX_BITS, ...)`, read in the stdlib
  # source, not assumed), which is zlib's way of asking for raw RFC-1951
  # DEFLATE: no header, no checksum trailer. SQLite's own
  # `sqlar_uncompress()` -- what the stock `sqlite3 file.burl -A x`
  # extractor calls, and the entire point of storing tier 1 in true sqlar
  # layout -- calls `uncompress()`, which expects RFC-1950 zlib-wrapped
  # DEFLATE. `Compress::Zlib::Writer` is the wrapped one (it writes the
  # CMF/FLG header and the Adler-32 trailer around exactly that same
  # deflate stream). Using the raw form would round-trip perfectly inside
  # burl and silently break the "recoverable with zero burl code" promise
  # schema.sql makes for this tier -- which is why `attachments_spec.cr`
  # proves it by shelling out to the real `sqlite3` binary rather than
  # trusting a Crystal-side round trip.
  #
  # Tier 2 uses the same zlib wrapping per chunk, for the analogous
  # reason one tier down the recovery ladder: ADR-0011 documents tier-2
  # recovery as a short Python `sqlite3` + `zlib` snippet, and
  # `zlib.decompress(chunk)` with no arguments is the zlib-wrapped form.
  # Per *chunk*, not one stream across the whole file, so a reader holds
  # one chunk at a time rather than the whole attachment.
  #
  # That is **bounded memory, and it is not the random access ADR-0011
  # names as a benefit of chunking** -- a distinction #345 had to make
  # and #398 records. Inflating chunk N still requires inflating the N-1
  # before it, because a chunk's original length is recorded nowhere:
  # the row carries its *stored* length and `files.size_raw` is a total
  # for the file. A reader seeking to byte N walks and discards.
  class Attachments
    # Raised by `#open_bytes` for a `Shortcut`: there are no bytes in the
    # database to open. Its caller wants `Attachment#external_path` and
    # the OS's default handler instead, which is a different action, not a
    # recoverable form of this one.
    #
    # This is the only nested exception here, and that is deliberate. The
    # other candidates are all already enforced by the schema and are
    # better left to it, exactly as `Notes#set_format` leaves `format` to
    # its CHECK: oversized tier-1 blobs raise on `sqlar`'s
    # `CHECK (sz <= 67108864)`, a duplicate attachment raises on the
    # relevant primary key, and a bad `codec` raises on `files`' CHECK.
    # Tier 2 has no ceiling to check at all -- "arbitrarily large,
    # chunked" is the design, and inventing a limit to raise about would
    # be inventing a constraint burl does not have.
    class NotEmbeddedError < Exception
      def initialize(filename : String)
        super("#{filename} is a shortcut, not an embedded attachment; use its external_path")
      end
    end

    # Raised by `#open_bytes` for an attachment whose bytes were left
    # behind by `Burl::Strip` (ADR-0037, ticket #333).
    #
    # A second nested exception, against the argument the paragraph above
    # makes for there being only one -- so it owes a reason. The schema
    # cannot enforce this: absence *is* a legal state of the schema, and
    # what makes it an error is the request, not the row. And the
    # distinction it draws is the one that decides whether a stripped
    # file reads as light or as corrupt. A caller that hits SQLite's own
    # "no rows" out of `#chunked_bytes` learns that something is broken;
    # what is actually true is that this file never carried these bytes
    # and names, in `content_hash`, exactly which bytes they were.
    #
    # The message carries the hash for that reason: it is the handle, and
    # it is what a re-hydrating client would ask a peer for.
    # `Attachment#absent?` is there for callers that want to ask before
    # calling, and every surface that draws attachments does.
    class AbsentError < Exception
      getter content_hash : String

      def initialize(filename : String, @content_hash : String)
        super("#{filename} is absent from this .burl: its bytes were left behind by a " \
              "stripped export, and its content hash is #{@content_hash}")
      end
    end

    # `sqlar`'s own ceiling, from schema.sql's `CHECK (sz <= 67108864)` --
    # 64 MiB, measured on the *original* bytes (`sz`), not the stored
    # ones. At or below this, a file is one tier-1 blob; above it, tier 2.
    SQLAR_MAX_BYTES = 67_108_864_i64

    # How much of a tier-2 file goes in one `file_chunks` row. 1 MiB is
    # small enough that a reader streaming a large attachment holds one
    # chunk rather than the file, and large enough that a 1 GiB file is
    # ~1000 rows rather than ~4000.
    #
    # Nothing in the schema constrains it, and changing it later affects
    # only newly stored files: old ones keep reading back correctly.
    #
    # **Nothing may compute an offset from this number**, and that rule
    # survived #398 rather than being retired by it. A reader that
    # assumed 1 MiB would return the wrong bytes for any file written
    # under a different constant, silently, and the only thing that
    # would notice is a digest check at the far end. What #398 added is
    # the honest version of the same arithmetic: `file_chunks.size_raw`
    # records what each chunk actually inflates to, so
    # `#chunk_start?` reads the layout off the file instead of assuming
    # the one this build happens to write. Change this constant freely;
    # every file keeps saying how it was chunked.
    CHUNK_BYTES = 1_048_576

    # How much of an inflating read is held at once. Only the streaming
    # readers use it (#345); it bounds nothing that is stored.
    STREAM_BYTES = 64 * 1024

    # `mode`'s schema default spelled out, for `RETURNING`-free clarity:
    # 33188 = 0100644, a regular file, rw-r--r--. Not passed on insert
    # (the column defaults to it); named here so the one place that cares
    # -- a reader wondering what `sqlite3 -A x` will chmod the extracted
    # file to -- has something to read.
    SQLAR_MODE = 33188

    # Every `RETURNING`/`SELECT` in this class hands back the same nine
    # columns in the same order, which is what lets one
    # `Attachment.from_result_set` read all three storage shapes: kind,
    # note_id, filename, mime, size, created_at, file_id, shortcut_id,
    # external_path. The literals fill in the columns a given table simply
    # does not have -- `shortcuts` has no size, `sqlar` has no file id --
    # rather than each kind getting its own reader to keep in sync.
    #
    # Same shape and same reason as `Notes::RETURNING_NOTE`: the column
    # list is written once, next to the struct that reads it positionally.
    #
    # The eleventh is the `sqlar` rowid (`Attachment#row_id`), NULL for the
    # other two tables; `sqlar_list_idx` carries the rowid, so the listing
    # still never reaches past `data`.
    #
    # The tenth column is `Attachment::Presence`, and the literal
    # `'present'` is honest in both clauses rather than convenient: the
    # only thing that ever mints an absent handle is `Burl::Strip`, which
    # runs on a published copy and never on a live database, and which
    # empties `sqlar` rather than leaving rows in it.
    RETURNING_SQLAR = "RETURNING 'sqlar', note_id, filename, mime_type, sz, created_at, " \
                      "NULL, NULL, NULL, 'present', rowid, NULL"

    RETURNING_SHORTCUT = "RETURNING 'shortcut', note_id, filename, NULL, NULL, created_at, " \
                         "NULL, id, external_path, 'present', NULL, origin"

    # A connection rather than the database when the caller is inside a
    # write window already (`Notes#atomically`, through `Notes#attachments`):
    # every write here then joins that window, since `WriteTransaction.open`
    # yields a connection straight through.
    def initialize(@db : DB::Database | DB::Connection)
    end

    # Attaches the file at `path` to `note_id`, choosing between linking
    # and embedding by `link_threshold_mb` -- the settings-driven entry
    # point (docs/design/mockups.html rev 2's "Link instead above [N] MB"),
    # and the one method here that touches the filesystem.
    #
    # Strictly above the threshold links; at or below it embeds. MB means
    # MiB (1024 * 1024), matching both `sqlar`'s own 64 MiB ceiling and
    # `Burl::UI::Footer.human_size`, so a file the footer calls "3.0 MB"
    # is the same 3.0 MB the threshold compares against.
    #
    # Above the threshold this never reads the file: it stats it, records
    # the path, and returns. That is the whole point of the tier, and it
    # is also why this is a separate method from `#add` rather than an
    # optional path parameter on it -- `#add` takes the bytes it is going
    # to store, and a signature that took both bytes and a path would be
    # asking every caller to read a 4 GiB file into memory to be told burl
    # was only ever going to store its name.

    # An attachment write and the note hash over it, in one transaction
    # (#60, ADR-0042).
    #
    # `Notes#publishing`'s shape and its reason: since v4 a note's hash
    # covers its attachments, so a write that changed one and left the
    # hash alone would leave the file in exactly the state
    # `Merkle#body_mismatches` (#445) was built to *measure* -- rows
    # ahead of the object naming them. The window #412 closed for bodies
    # is the window this closes for attachments, and closing it here
    # rather than asking every call site to remember is the whole point
    # of a seam.
    #
    # `#touch!` walks to the root, so the note's ancestors and the live
    # root move too; nothing else has to know an attachment changed.
    private def publishing(note_id : Int64, write : ReadOnly::Write, &)
      WriteTransaction.open(@db) do |conn|
        # Plan 285: an archived note refuses an attach and allows a removal,
        # and `ReadOnly`'s allow-list is what says which.
        ReadOnly.check!(conn, note_id, write)
        result = yield conn
        Merkle.new(conn).touch!(note_id)
        result
      end
    end

    # A notebook this process has open, offered as an attachment. Reading
    # it would close a descriptor of the file, which drops SQLite's SHARED
    # lock on it (`Database.held_by_this_process?`).
    class OpenNotebookError < Exception
      def initialize(path : String)
        super("#{File.basename(path)} is the notebook burl has open, so it cannot be attached")
      end
    end

    # Attaches the file at `path`: its bytes, or for one over
    # `link_threshold_mb` only its path. Raises `Refused` for anything but a
    # regular file, asked of the opened file and not of the path, so what is
    # checked is what is read. A device or a pipe has no end to read to.
    def add_file(note_id : Int64, path : String, link_threshold_mb : Int32,
                 mime : String? = nil, filename : String = File.basename(path)) : Attachment
      raise OpenNotebookError.new(path) if Database.held_by_this_process?(path)
      limit = link_threshold_mb.to_i64 * 1024 * 1024
      bytes = Attachments.regular_file_bytes(path, limit)
      bytes ? add(note_id, filename, bytes, mime) : add_shortcut(note_id, path, filename)
    end

    # Embeds `bytes` under `note_id`, in whichever tier the schema allows
    # for that size (see `SQLAR_MAX_BYTES`). The caller that already has
    # the bytes in hand -- a paste, a generated export -- uses this
    # directly; the one that has a path uses `#add_file`.
    #
    # Attaching the same `filename` to the same note twice raises out of
    # SQLite on `sqlar`'s primary key (and, in tier 2, on `note_files`'),
    # rather than being silently ignored or silently duplicated. That is
    # the schema being the validator, the same call `Notes#set_format`
    # makes; a UI that wants "replace" asks for `#remove` first.

    # The SHA-256 a `sqlar` row's `content_hash` holds, computed from
    # bytes already in hand (ADR-0042).
    #
    # The same call `#add_chunked` uses for `files.content_hash`, spelled
    # once here so the two tiers cannot drift into hashing different
    # things. Over the **uncompressed** bytes, always: `data` is deflate
    # output, which is not guaranteed identical across zlib versions or
    # levels, so hashing what is stored would make two devices holding
    # one file disagree.
    def self.content_digest(bytes : Bytes) : String
      Digest::SHA256.hexdigest(bytes)
    end

    # :ditto:, from a `sqlar` row as stored -- what the v20 migration has
    # rather than the original bytes.
    #
    # Streams rather than inflating into one buffer: the cap is 64 MiB
    # and the largest attachment measured in the wild is 32 MiB, so a
    # backfill that materialised each one would peak at the size of the
    # biggest file in the notebook for no reason.
    #
    # `sz == data.size` is sqlar's own "stored, not deflated" convention
    # -- exactly what `sqlar_uncompress()` tests, which is why
    # `#add_sqlar` writes it that way.
    def self.stored_digest(data : Bytes, sz : Int64) : String
      return content_digest(data) if sz == data.size
      digest = Digest::SHA256.new
      reader = Compress::Zlib::Reader.new(IO::Memory.new(data))
      begin
        buffer = Bytes.new(STREAM_BYTES)
        while (read = reader.read(buffer)) > 0
          digest << buffer[0, read]
        end
      ensure
        reader.close
      end
      digest.hexfinal
    end

    def add(note_id : Int64, filename : String, bytes : Bytes, mime : String? = nil) : Attachment
      if bytes.size <= SQLAR_MAX_BYTES
        add_sqlar(note_id, filename, bytes, mime)
      else
        add_chunked(note_id, filename, bytes, mime)
      end
    end

    # Tier 1: one whole-file blob in `sqlar`, true sqlar layout.
    #
    # `sz` is the *original* size and `data` is the zlib-compressed form
    # -- unless compressing made it bigger (already-compressed formats:
    # JPEG, PNG, zip), in which case the raw bytes go in as-is and `sz`
    # equals `length(data)`. That "equal means stored" convention is not
    # burl's invention: it is exactly what `sqlar_uncompress()` tests, so
    # matching it is what makes the stock shell's extractor read these
    # rows without knowing burl exists.
    #
    # Public, though `#add` normally picks it: forcing a tier is a
    # legitimate thing for a caller to do, and it is also how
    # `attachments_spec.cr` exercises tier 2 without a 64 MiB fixture.
    #
    # ## The write a grep for `.exec` does not see (#322)
    #
    # This is an `INSERT`, and it is issued through **`query_one`**,
    # because `RETURNING` makes the row it just wrote its own result
    # set. #322 counted twenty-one bare writes left outside a window by
    # searching for `@db.exec` and missed this one for exactly that
    # reason -- which is the strongest argument in the ticket against
    # settling the rule with a grep, and it is written down here rather
    # than only in `Burl::WriteAudit` because this is the call site that
    # makes it concrete. `#add_chunked` one method below already writes
    # through `.scalar(INSERT ... RETURNING)`, inside a window; so does
    # this now.
    def add_sqlar(note_id : Int64, filename : String, bytes : Bytes, mime : String? = nil) : Attachment
      Attachments.check_new_filename!(filename)
      publishing(note_id, ReadOnly::Write::Attach) do |conn|
        refuse_named!(conn, note_id, filename)
        Attachments.insert_sqlar(conn, note_id, filename, bytes, mime)
      end
    end

    # `#add_sqlar`'s insert, on a connection already inside a window, so
    # `#replace` can put it in the same window as its delete, and a drain
    # or the conflict resolver can write on the window they hold
    # (ADR-0055).
    def self.insert_sqlar(conn, note_id : Int64, filename : String, bytes : Bytes, mime : String?) : Attachment
      compressed = Attachments.deflate(bytes)
      data = compressed.size < bytes.size ? compressed : bytes
      # ADR-0042: minted here, from the bytes in hand, rather than
      # computed later from `data`.
      content_hash = Attachments.content_digest(bytes)
      conn.query_one(<<-SQL, "notes/#{note_id}/#{filename}", note_id, filename, mime, bytes.size, data, content_hash) { |rs| Attachment.from_result_set(rs) }
        INSERT INTO sqlar (name, note_id, filename, mime_type, sz, data, content_hash)
        VALUES (:name, :note_id, :filename, :mime_type, :sz, :data, :content_hash)
        #{RETURNING_SQLAR}
        SQL
    end

    # Tier 2: `files` + `file_chunks`, referenced by a `note_files` row.
    #
    # Content-hash deduped for real, not just schema-capable-of-dedup: the
    # SHA-256 of the raw bytes is looked up first, and an existing `files`
    # row means nothing is re-stored -- only the `note_files` row that
    # references it. Two notes attaching the same 200 MiB video cost 200
    # MiB once.
    #
    # The whole write is one `Burl::WriteTransaction`, the first write in
    # this codebase to need a transaction at all: `files` + N
    # `file_chunks` + `note_files` is three statement kinds, and a
    # half-written file (chunks with no `files` row, or a `files` row
    # with no chunks) is exactly the state `#open_bytes` could not
    # distinguish from a truncated file. Every statement inside goes
    # through the yielded connection, not `@db` -- `@db` would check out
    # a *second* pooled connection, which would neither join this
    # transaction nor, for a `Database.in_memory` database (whose pool is
    # pinned to one connection on purpose), succeed at all.
    #
    # `Burl::WriteTransaction` rather than `@db.transaction` since #315:
    # the `content_hash` lookup below is a read this write is minted
    # from, and `BEGIN IMMEDIATE` is what stops a second writer landing
    # between the two.
    def add_chunked(note_id : Int64, filename : String, bytes : Bytes, mime : String? = nil) : Attachment
      Attachments.check_new_filename!(filename)
      publishing(note_id, ReadOnly::Write::Attach) do |cnn|
        refuse_named!(cnn, note_id, filename)
        insert_chunked(cnn, note_id, filename, bytes, mime)
      end
    end

    # A note names each of its files once, whichever table holds it: a
    # merge matches a file by its name. A link may share a name with one.
    # Asked on the insert's own write, so nothing comes in between.
    private def refuse_named!(conn : DB::Connection, note_id : Int64, filename : String) : Nil
      return unless Attachments.named?(conn, note_id, filename)
      raise Refused.new("This note already has a file named #{filename}. Attach it under another name.")
    end

    # `#add` on a window the caller already holds, without rehashing the
    # note. Only for a caller that hashes the whole tree itself afterwards:
    # `Fork.build` adds every carried attachment and then calls
    # `Merkle#rebuild!` once. Through `#add`, each attachment rehashed the
    # note and its ancestors and named a checkpoint, so a fork of a note
    # with 1,217 attachments held 1,222 whole-tree checkpoints, owning
    # 912,762 of its 975,573 edge rows (plan 247, FORKCLOSURE, measured on a
    # copy of burl.burl). No `ReadOnly` check either: the fork's rows are
    # its own, archived or not.
    def insert_unhashed(conn : DB::Connection, note_id : Int64, filename : String, bytes : Bytes,
                        mime : String? = nil, large : Bool = false) : Attachment
      Attachments.check_filename!(filename)
      if !large && bytes.size <= SQLAR_MAX_BYTES
        Attachments.insert_sqlar(conn, note_id, filename, bytes, mime)
      else
        insert_chunked(conn, note_id, filename, bytes, mime)
      end
    end

    # `#add_chunked`'s writes, on a connection already inside a window, so
    # `#replace` can put them in the same window as its delete.
    private def insert_chunked(cnn, note_id : Int64, filename : String, bytes : Bytes, mime : String?) : Attachment
      file_id, _, stored_mime, size_raw = Attachments.store_file(cnn, filename, bytes, mime)

      # `RETURNING created_at` only: SQLite forbids subqueries in a
      # RETURNING clause, so the mime/size half of the row -- which lives
      # in `files`, not here -- is carried in Crystal from the values just
      # written (or just read back, on the dedup path) rather than
      # re-SELECTed. The name is this note's own (v44, #418-b), even when
      # the bytes were already here under another.
      created_at = cnn.scalar(<<-SQL, note_id, file_id, filename).as(String)
        INSERT INTO note_files (note_id, file_id, filename) VALUES (:note_id, :file_id, :filename)
        RETURNING created_at
        SQL

      Attachment.new(
        kind: Attachment::Kind::Chunked, note_id: note_id, filename: filename,
        mime: stored_mime, size: size_raw, created_at: created_at, file_id: file_id)
    end

    # `#insert_chunked`'s `files` and `file_chunks` half: the bytes stored
    # under their digest and attached to no note. Returns the row's id,
    # name hint, mime and size, read back when the bytes were already
    # here. A drain parks a conflict's incoming bytes this way (ADR-0055).
    #
    # A row already here without its bytes is filled: what is returned
    # must hold them, since the caller may delete the copy it passed in.
    def self.store_file(cnn, filename : String, bytes : Bytes, mime : String?) : {Int64, String, String?, Int64}
      hash = Digest::SHA256.hexdigest(bytes)

      existing = cnn.query_one?(
        "SELECT id, name_hint, mime, size_raw FROM files WHERE content_hash = :content_hash",
        hash, as: {Int64, String, String?, Int64})

      if existing
        file_id, stored_name, stored_mime, size_raw = existing
        size_raw = bytes.size.to_i64 if fill_row(cnn, file_id, bytes) # rule:storefills
      else
        chunks = Attachments.chunk(bytes)
        compressed = chunks.map { |c| Attachments.deflate(c) }
        # One codec for the whole file, because `files.codec` is one
        # column for the whole file: compression "helped" only if it
        # helped in total, and a mixed file would have no honest value
        # to write here.
        stored_total = compressed.sum(&.size)
        use_deflate = stored_total < bytes.size
        stored = use_deflate ? compressed : chunks

        file_id = cnn.scalar(<<-SQL, hash, filename, mime, bytes.size, use_deflate ? stored_total : bytes.size, use_deflate ? "deflate" : "stored").as(Int64)
          INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
          VALUES (:content_hash, :name_hint, :mime, :size_raw, :size_stored, :codec)
          RETURNING id
          SQL

        # `chunks[seq].size` and not `data.size`: the column is the
        # *original* length of the chunk, which is the whole of what
        # #398 was about. Written on the `stored` path too, where the
        # two are equal -- see `queries.sql`.
        stored.each_with_index do |data, seq|
          cnn.exec "INSERT INTO file_chunks (file_id, seq, data, size_raw) " \
                   "VALUES (:file_id, :seq, :data, :size_raw)",
            file_id, seq, data, chunks[seq].size
        end

        stored_name, stored_mime, size_raw = filename, mime, bytes.size.to_i64
      end
      {file_id, stored_name, stored_mime, size_raw}
    end

    # A path outside the `.burl` file, recorded and nothing else -- myBase's
    # Alt-drag shortcut, reached here by exceeding `#add_file`'s threshold.
    # Nothing is copied and nothing is verified: the path is not read, not
    # stat'd, and not required to exist, which is what makes this cheap for
    # the multi-gigabyte files it exists for and what makes a shortcut able
    # to dangle later.
    #
    # Tier 3, and the second write in this file that a search for
    # `.exec` cannot see: `RETURNING` makes the row it inserts its own
    # result set, so it is issued through `query_one` exactly as
    # `#add_sqlar` is. Both were outside a window and neither was in
    # #322's count of twenty-one (#322).
    #
    # **Stored absolute** (plan 284's backlog, lane-relpath). A relative
    # path is resolved against this process's working directory now, at
    # add time, because it means nothing later: it named a file relative
    # to wherever burl-mcp was started when an agent attached it, and
    # burl-ui resolved it against its own directory when the chip was
    # clicked, which opened nothing, or a different file. Expanding is
    # lexical, so the "never read or stat'd" property above still holds.
    def add_shortcut(note_id : Int64, external_path : String,
                     filename : String = File.basename(external_path)) : Attachment
      Attachments.check_new_filename!(filename)
      external_path = File.expand_path(external_path)
      publishing(note_id, ReadOnly::Write::Attach) do |conn|
        conn.query_one(<<-SQL, note_id, filename, external_path) { |rs| Attachment.from_result_set(rs) }
          INSERT INTO shortcuts (note_id, filename, external_path)
          VALUES (:note_id, :filename, :external_path)
          #{RETURNING_SHORTCUT}
          SQL
      end
    end

    # The query `#list` runs, as a constant so a spec can ask SQLite to
    # `EXPLAIN QUERY PLAN` the *same* string the app executes.
    #
    # That indirection earns itself: the tier-1 arm's cost depends on the
    # planner choosing `sqlar_list_idx` and covering it (ticket #65 --
    # reaching `created_at` past `data` otherwise walks the blob's overflow
    # chain, 44 ms for one 60 MB attachment). A spec holding its own copy
    # of this SQL would keep passing while the real query drifted out of
    # the index's coverage, which is precisely the regression worth
    # catching.
    # ## The presence column, and why it is a subquery rather than a flag
    #
    # `Attachment::Presence` is answered here, in SQL, so that a caller
    # can draw or report an absent attachment without opening a blob --
    # the "named state, not a failed read" ADR-0037 asks for.
    #
    # **Absent is `files` row, no `file_chunks`,** and that predicate is
    # sound rather than merely plausible because `#add_chunked` writes
    # `files` + N chunks + `note_files` inside one `WriteTransaction`.
    # Its own comment names the reason: "a half-written file (chunks with
    # no `files` row, or a `files` row with no chunks) is exactly the
    # state `#open_bytes` could not distinguish from a truncated file".
    # So the one shape that could have made this ambiguous is the shape
    # that transaction exists to prevent, and the only thing left that
    # can produce it is `Burl::Strip`.
    #
    # `f.size_raw > 0` is the one exception, and it is a real row rather
    # than defensive padding: `#chunk` of an empty slice returns no
    # chunks, so `add_chunked(note, "empty", Bytes.empty)` writes a
    # `files` row with no `file_chunks` and nothing is missing from it.
    # `#chunked_bytes` reads it back as the empty slice correctly. It is
    # unreachable from `#add` (tier 2 starts above 64 MiB) and reachable
    # from `#add_chunked`, which is public on purpose.
    #
    # A stripped row's `size_stored` is also 0, which corroborates this
    # and is deliberately not what is tested: `size_stored` is a number
    # somebody could write, and the chunks are the bytes themselves.
    LIST_SQL = <<-SQL
      SELECT 'sqlar' AS kind, note_id, filename, mime_type AS mime, sz AS size,
             created_at, NULL AS file_id, NULL AS shortcut_id, NULL AS external_path,
             'present' AS presence, rowid AS row_id, NULL AS origin
      FROM sqlar WHERE note_id = :note_id
      UNION ALL
      SELECT 'chunked', nf.note_id, nf.filename, f.mime, f.size_raw,
             nf.created_at, f.id, NULL, NULL,
             CASE WHEN f.size_raw > 0
                   AND NOT EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
                  THEN 'absent' ELSE 'present' END, NULL, NULL
      FROM note_files nf JOIN files f ON f.id = nf.file_id
      WHERE nf.note_id = :note_id
      UNION ALL
      SELECT 'shortcut', note_id, filename, NULL, NULL,
             created_at, NULL, id, external_path, 'present', NULL, origin
      FROM shortcuts WHERE note_id = :note_id
      ORDER BY filename
      SQL

    # Every attachment of `note_id`, all three storage shapes in one list,
    # ordered by filename so the CONTEXT column's ATTACHMENTS section has a
    # stable order across refreshes regardless of which table a row is in.
    #
    # A SQL `UNION ALL` rather than three queries concatenated in Crystal:
    # the ordering has to be across the whole list, not within each tier,
    # and doing it here keeps `Attachment.from_result_set`'s one column
    # order the single description of what a row looks like. `:note_id`
    # appears three times but binds once -- see the note atop
    # backend/db/queries.sql.
    def list(note_id : Int64) : Array(Attachment)
      rows(LIST_SQL, note_id)
    end

    # `LIST_SQL`'s three shapes for every note, bound at or after `at`, a
    # `created_at` value (BUG STRANDATTACH). At, not after: a save and an
    # attach in one millisecond count as unsaved, which errs wide.
    ADDED_SINCE_SQL = <<-SQL
      SELECT 'sqlar' AS kind, note_id, filename, mime_type AS mime, sz AS size,
             created_at, NULL AS file_id, NULL AS shortcut_id, NULL AS external_path,
             'present' AS presence, rowid AS row_id, NULL AS origin
      FROM sqlar WHERE created_at >= :at
      UNION ALL
      SELECT 'chunked', nf.note_id, nf.filename, f.mime, f.size_raw,
             nf.created_at, f.id, NULL, NULL, 'present', NULL, NULL
      FROM note_files nf JOIN files f ON f.id = nf.file_id
      WHERE nf.created_at >= :at
      UNION ALL
      SELECT 'shortcut', note_id, filename, NULL, NULL,
             created_at, NULL, id, external_path, 'present', NULL, origin
      FROM shortcuts WHERE created_at >= :at
      ORDER BY note_id, filename
      SQL

    # Every attachment, of any note, bound to it at or after `at`: what a
    # notebook moved away before its next save holds only in the old WAL
    # (`Database#saved_at`).
    def added_since(at : String) : Array(Attachment)
      rows(ADDED_SINCE_SQL, at)
    end

    # The original bytes of an embedded attachment, decompressed.
    #
    # Raises `NotEmbeddedError` for a `Shortcut` rather than returning nil:
    # a shortcut is not an attachment whose bytes happen to be missing, it
    # is a different kind of thing, and its caller has a different action
    # to take (launch `Attachment#external_path`). A nil return would push
    # that distinction into a nil check at every call site and lose the
    # reason for it; `Attachment#embedded?` is there for callers that want
    # to ask before calling.
    #
    # Raises `AbsentError` for a tier-2 handle a stripped export left
    # without its bytes, for the same reason in the other direction:
    # absent is a state this file is legitimately in, not damage, and
    # `Attachment#absent?` answers it without a read (ADR-0037).
    def open_bytes(attachment : Attachment) : Bytes
      case attachment.kind
      in Attachment::Kind::Sqlar    then sqlar_bytes(attachment.sqlar_name)
      in Attachment::Kind::Chunked  then chunked_bytes(attachment.file_id.not_nil!)
      in Attachment::Kind::Shortcut then raise NotEmbeddedError.new(attachment.filename)
      end
    end

    # Detaches `attachment` from its note.
    #
    # Tier 2 deletes only the `note_files` row: schema.sql's
    # `note_files_gc_delete` trigger drops the `files` row (and its chunks,
    # by `ON DELETE CASCADE`) if and only if that was the last reference,
    # which is the one behaviour a Crystal-side delete could not get right
    # -- it would either race the trigger or destroy a blob another note
    # is still using.
    # One `Burl::WriteTransaction` window whichever branch runs (#322).
    # The `note_files` branch is the one that most obviously wants it --
    # `note_files_gc_delete` fires inside the transaction, so the row and
    # the `files`/`file_chunks` rows it cascades into commit together --
    # but the reason all three have one is #317's other half: a bare
    # `exec` the other writer refuses raises a raw `SQLite3::Exception`
    # rather than the `Burl::WriteRefused` the recovery paths catch by
    # name, and leaves a statement active on the pooled connection that
    # pins every later read to one snapshot (#316, #319).
    def remove(attachment : Attachment) : Nil
      publishing(attachment.note_id, ReadOnly::Write::RemoveAttachment) do |conn|
        delete_row(conn, attachment)
      end
    end

    private def delete_row(conn, attachment : Attachment) : Nil
      case attachment.kind
      in Attachment::Kind::Sqlar
        conn.exec "DELETE FROM sqlar WHERE name = :name", attachment.sqlar_name
      in Attachment::Kind::Chunked
        conn.exec "DELETE FROM note_files WHERE note_id = :note_id AND file_id = :file_id",
          attachment.note_id, attachment.file_id
      in Attachment::Kind::Shortcut
        conn.exec "DELETE FROM shortcuts WHERE id = :id", attachment.shortcut_id
      end
    end

    # An embedded attachment's bytes swapped for `bytes` under the same
    # name and note, as ONE write: the delete and the insert share a
    # window, so the note never holds neither (plan 418 slice 1b,
    # burl-ff's F4). Its first caller rewrote an SVG's hrefs as `#remove`
    # then `#add`, in two windows, and a refusal between them -- another
    # writer's lock, a schema check -- left the note without its SVG.
    #
    # An attach to the note, as far as `ReadOnly` is concerned, so an
    # archived note refuses it before anything is deleted. A shortcut has
    # no bytes here to replace, and is refused.
    def replace(attachment : Attachment, bytes : Bytes) : Attachment
      raise ArgumentError.new("#{attachment.filename} is a link; it has no bytes to replace") if attachment.kind.shortcut?
      publishing(attachment.note_id, ReadOnly::Write::Attach) do |conn|
        delete_row(conn, attachment)
        if bytes.size <= SQLAR_MAX_BYTES
          Attachments.insert_sqlar(conn, attachment.note_id, attachment.filename, bytes, attachment.mime)
        else
          insert_chunked(conn, attachment.note_id, attachment.filename, bytes, attachment.mime)
        end
      end
    end

    # One tier-1 row exactly as it is stored, which is the only form in
    # which its length and its bytes are read atomically.
    #
    # `length(data) = sz` is sqlar's own "stored, not compressed" marker
    # (see `#add_sqlar`), and reading it the same way the extension does
    # is what keeps a blob written by burl and one written by the stock
    # `sqlite3 -A c` command mutually readable. **That test lives here
    # and nowhere else now** (#345): two callers used to spell it out and
    # a ranged read for the serve host would have been a third, which is
    # how this repo keeps paying for the same defect.
    #
    # A row is read whole because a row *is* whole -- `sqlar` stores one
    # blob per attachment and SQLite hands the column back in one piece,
    # so there is no seek to be had here at any price. What
    # `#sqlar_read` then avoids is the **second** copy, the inflated one,
    # which is the 64 MiB half rather than whatever it compressed to.
    record SqlarRow, size : Int64, stored : Bytes do
      def deflated? : Bool
        stored.size != size
      end
    end

    private def sqlar_bytes(name : String) : Bytes
      sqlar_bytes?(name) || raise DB::Error.new("sqlar has no row named #{name}")
    end

    # The `content_hash` of a tier-2 file, which is the handle a stripped
    # `.burl` still carries for bytes it does not have (ADR-0037).
    #
    # Nil for anything that is not `Chunked`: `sqlar` has no content hash
    # at all -- the gap #60 names, and the reason `Burl::Strip` has to
    # mint one on the way out rather than copy one across.
    def content_hash(attachment : Attachment) : String?
      return nil unless file_id = attachment.file_id
      @db.query_one?("SELECT content_hash FROM files WHERE id = :id", file_id, as: String)
    end

    # Raised by `#fill!` when the bytes offered for a handle are not the
    # bytes that handle names (ticket #337, ADR-0038).
    #
    # **This is the whole of re-hydration's trust model, so it is raised
    # from inside the write rather than checked by the caller.** A
    # content hash names its bytes: anything that hashes to it *is* the
    # attachment, whoever handed it over, and anything that does not is
    # not -- which is what lets a client fetch from a host it trusts for
    # availability and for nothing else. Put the check in the caller and
    # the property becomes a thing every future caller has to remember;
    # put it here and there is one door.
    #
    # It carries the handle's hash and, when there was one, the hash the
    # bytes actually had: a host answering with somebody else's file is
    # a different problem from a transfer that got mangled, and the
    # person reading the sentence is the one who can tell them apart.
    #
    # `actual` is nil for the length refusal, which fires before the
    # SHA-256 runs. That is not a hedge -- it is what "refused before it
    # hashed them" means, and a hash reported there would be a hash
    # nothing computed.
    class DigestMismatch < Exception
      getter expected : String
      getter actual : String?

      # Both messages end the same way on purpose. Whatever went wrong,
      # the fact the reader needs is that this attachment is in exactly
      # the state it was in before -- there is no half-written middle for
      # a re-hydration to leave behind.
      def self.wrong_bytes(filename : String, expected : String, actual : String) : DigestMismatch
        new("#{filename} was offered bytes hashing to #{actual}, and its handle names " \
            "#{expected}; nothing was written and the attachment is still absent",
          expected, actual)
      end

      def self.wrong_length(filename : String, expected : String,
                            offered : Int32, named : Int64) : DigestMismatch
        new("#{filename} was offered #{offered} bytes rather than the #{named} its handle " \
            "names; nothing was written and the attachment is still absent",
          expected, nil)
      end

      def initialize(message : String, @expected : String, @actual : String?)
        super(message)
      end
    end

    # One absent handle: everything this `.burl` still knows about an
    # attachment whose bytes were left behind (ADR-0037 SS4).
    #
    # `content_hash` is the only field a peer needs, and the other three
    # are what a person needs to be told which file is being fetched and
    # how much it will cost.
    record Handle,
      file_id : Int64,
      content_hash : String,
      name_hint : String,
      mime : String?,
      size_raw : Int64 do
      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "content_hash", content_hash
          json.field "name_hint", name_hint
          json.field "mime", mime
          json.field "size_raw", size_raw
        end
      end
    end

    # Every handle in this database whose bytes are absent, newest last.
    #
    # The predicate is `LIST_SQL`'s, spelled the same way and for the
    # same reason -- a `files` row, `size_raw > 0`, no `file_chunks` --
    # and it is asked of the whole database rather than of one note,
    # because a re-hydration is a property of the file and not of
    # whatever the reader happens to be looking at.
    #
    # **One row per `files` row, not per `note_files` row.** The bytes
    # hang off `files`; a blob attached to four notes is one fetch that
    # makes four attachments present at once, and a list that repeated it
    # four times would make a caller fetch it four times or remember not
    # to. That is also the answer to what `role` a re-hydrated
    # `note_files` row carries: this query does not read `role`, and
    # `#fill!` does not write one -- see ADR-0038 SS2.
    #
    # A `files` row with no `note_files` row at all cannot survive
    # schema.sql's `note_files_gc_delete` trigger, so this does not join
    # to check for one; a row that somehow existed would still be a
    # handle worth filling.
    def absent_handles : Array(Handle)
      handles = [] of Handle
      @db.query(<<-SQL) do |rs|
        SELECT id, content_hash, name_hint, mime, size_raw FROM files
        WHERE size_raw > 0
          AND NOT EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = files.id)
        ORDER BY id
        SQL
        rs.each do
          handles << Handle.new(
            file_id: rs.read(Int64), content_hash: rs.read(String),
            name_hint: rs.read(String), mime: rs.read(String?), size_raw: rs.read(Int64))
        end
      end
      handles
    end

    # The bytes this database holds under `content_hash` **in tier 2**,
    # or nil (ticket #337, ADR-0038).
    #
    # Half of "does this host hold these bytes": `files.content_hash` is
    # `UNIQUE`, so this is one index lookup. `Serve::Blobs#open?` asks
    # `sqlar.content_hash` for the tier-1 half.
    #

    # A tier-2 file whose bytes this database actually holds, named by
    # its content hash: what it takes to answer for it without reading
    # a byte of it (#345).
    #
    # `size` is `files.size_raw`, so a `Content-Length` and a
    # `Content-Range` are answerable off an index lookup -- which is the
    # luxury a whole-`.burl` fetch does not have, where the length is a
    # property of a snapshot that has to be published first.
    record ChunkedBlob, file_id : Int64, size : Int64, codec : String

    def chunked_blob_for_hash?(hash : String) : ChunkedBlob?
      row = @db.query_one?(<<-SQL, hash, as: {Int64, Int64, String})
        SELECT id, size_raw, codec FROM files WHERE content_hash = :hash
          AND EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = files.id)
        SQL
      return nil unless row
      ChunkedBlob.new(*row)
    end

    # `blob`'s original bytes, one chunk at a time, in `seq` order,
    # starting at chunk `from_seq` rather than at the beginning.
    #
    # `from_seq` is only ever a number `#chunk_start?` returned. A caller
    # that computed one itself would be the bug `CHUNK_BYTES`' comment
    # refuses.
    def chunked_read(blob : ChunkedBlob, from_seq : Int32 = 0, & : Bytes ->) : Nil
      read_chunks(blob.file_id, blob.codec, ChunkBudget.new(blob.size), from_seq) { |slice| yield slice }
    end

    # Where original byte `offset` of `blob` lives: `{seq, the offset of
    # that chunk's first byte}`, or nil when this file cannot say.
    #
    # This is ticket #398, and the *nil* is as much of it as the tuple
    # is. Three populations of tier-2 file exist on disk and they are not
    # equally answerable:
    #
    # - written since #398: every chunk carries its original length, so
    #   the map is exact for both codecs;
    # - written before it with `files.codec = 'stored'`: `length(data)`
    #   *is* the original length, so the map is exact anyway and costs
    #   one more query;
    # - written before it with `codec = 'deflate'`: nothing on disk says
    #   how long a chunk inflates to, so there is no answer and the
    #   caller walks, exactly as it did before this method existed.
    #
    # The third case is why this returns nil rather than raising or
    # guessing. It is not a rare shape: the codec is chosen by whether
    # deflate shrank the file *at all*, and a census of the 23 files over
    # 64 MiB on one developer's machine put 14 of them in `deflate`,
    # nine of those saving under 1.5% -- git packs and FLACs, not text.
    # An offset map that assumed `CHUNK_BYTES` would have been "right"
    # on every one of them here and wrong on any file written under a
    # different constant, which is the failure this refuses to have.
    #
    # ## Two guards, and neither is defensive
    #
    # The lengths have to **add up to `files.size_raw`**, and the `seq`
    # values have to be contiguous from 0. Both come free with the map
    # and both catch the same thing: a file whose chunk rows and whose
    # `files` row disagree. Answering from a map that does not total the
    # length the caller is about to put in a `Content-Range` would
    # produce a transfer that is the right size and the wrong bytes,
    # which is precisely the failure `#read_chunks` refused to risk by
    # inferring offsets. A disagreement here means walk, not raise:
    # `#read_chunks` is still correct on such a file.
    #
    # ## One statement at a time, nothing held
    #
    # Both queries are drained into an array before this returns, so no
    # result set is open when the caller starts writing to a socket --
    # `#read_chunks` argues why that matters (#320, #345). The array is
    # two integers per chunk, so ~16 KB for a 1 GiB attachment.
    def chunk_start?(blob : ChunkedBlob, offset : Int64) : {Int32, Int64}?
      return nil if offset <= 0 || offset >= blob.size

      lengths = recorded_chunk_lengths(blob.file_id)
      lengths = stored_chunk_lengths(blob.file_id) if lengths.nil? && blob.codec == "stored"
      return nil unless lengths
      return nil unless lengths.sum == blob.size

      start = 0_i64
      lengths.each_with_index do |length, seq|
        return {seq, start} if offset < start + length
        start += length
      end
      nil
    end

    # The offset map's query, a constant for `LIST_SQL`'s reason: a spec
    # asserts its `EXPLAIN QUERY PLAN`, and a plan assertion against a
    # re-typed copy of a query proves nothing about the one that runs.
    #
    # **It must report `USING COVERING INDEX file_chunks_map_idx`.**
    # `size_raw` is positioned behind a megabyte of `data` in the record,
    # so a plan that visits the table walks that overflow chain per
    # chunk -- which is the cost this map exists to avoid, and it would
    # be invisible to every other assertion here. schema.sql's comment on
    # the index has the numbers.
    CHUNK_MAP_SQL = <<-SQL
      SELECT seq, size_raw FROM file_chunks WHERE file_id = :file_id ORDER BY seq
      SQL

    # The same map read out of a pre-#398 `stored` file, where the stored
    # length is the original length. A blob's own length lives in the
    # record header, so this does not walk the overflow chain either;
    # `queries.sql` says why it is a separate statement rather than a
    # `COALESCE` over `CHUNK_MAP_SQL`.
    STORED_CHUNK_MAP_SQL = <<-SQL
      SELECT seq, length(data) FROM file_chunks WHERE file_id = :file_id ORDER BY seq
      SQL

    # `file_chunks.size_raw` for one file in `seq` order, or nil if any
    # row is missing it or the sequence has a hole.
    private def recorded_chunk_lengths(file_id : Int64) : Array(Int64)?
      chunk_lengths(CHUNK_MAP_SQL, file_id)
    end

    private def stored_chunk_lengths(file_id : Int64) : Array(Int64)?
      chunk_lengths(STORED_CHUNK_MAP_SQL, file_id)
    end

    private def chunk_lengths(sql : String, file_id : Int64) : Array(Int64)?
      out = [] of Int64
      complete = true
      @db.query(sql, file_id) do |rs|
        rs.each do
          seq = rs.read(Int64)
          length = rs.read(Int64?)
          complete = false if length.nil? || seq != out.size
          out << (length || 0_i64)
        end
      end
      complete && !out.empty? ? out : nil
    end

    # A tier-1 row by name, or nil if it has since gone.
    #
    # Nilable where `#open_bytes`' path is not: a caller holding a name it
    # read a moment ago from a database somebody else may be editing sees
    # a row detached in between as an ordinary event, not an error.
    def sqlar_row?(name : String) : SqlarRow?
      row = @db.query_one?("SELECT sz, data FROM sqlar WHERE name = :name", name,
        as: {Int64, Bytes})
      return nil unless row
      size, data = row
      SqlarRow.new(size, data)
    end

    # `row`'s **original** bytes, in pieces, in order (#345).
    #
    # Why this is not `#sqlar_bytes?` followed by a slice: a caller
    # answering a byte range, or hashing a row in order to index it,
    # needs every byte to pass through its hands and needs none of them
    # kept. A stored row is one yield of the column itself; a deflated
    # one is `STREAM_BYTES` at a time out of the zlib reader, so the
    # inflated copy never exists all at once.
    def sqlar_read(row : SqlarRow, & : Bytes ->) : Nil
      if row.deflated?
        Attachments.inflate_stream(row.stored, row.size) { |slice| yield slice }
      else
        yield row.stored
      end
    end

    # The bytes of any attachment in this file whose content hash is
    # `hash`, wherever it is attached: a tier-1 row first, then a chunked
    # file. Nil when no row holds them. Both the diff sync's switch and a
    # revert's attachments pass look for bytes this way.
    def self.local_bytes(conn, hash : String) : Bytes?
      if name = conn.query_one?("SELECT name FROM sqlar WHERE content_hash = ? LIMIT 1", hash, as: String)
        return Attachments.new(conn).sqlar_bytes?(name)
      end
      if file_id = conn.query_one?("SELECT id FROM files WHERE content_hash = ? LIMIT 1", hash, as: Int64)
        return Attachments.file_bytes?(conn, file_id)
      end
      nil
    end

    # A tier-1 blob by name, whole, or nil if the row has since gone.
    def sqlar_bytes?(name : String) : Bytes?
      row = sqlar_row?(name)
      return nil unless row
      out = IO::Memory.new(row.size)
      sqlar_read(row) { |slice| out.write(slice) }
      out.to_slice
    end

    # Puts bytes back under an absent handle, and refuses anything that
    # is not what the handle names (ticket #337, ADR-0038).
    #
    # Returns true when this call is what made the attachment present,
    # and false when it was already present -- which is not an error and
    # not a no-op worth raising about: two re-hydrations of one file, or
    # a blob attached to a note twice, both reach here with the work
    # already done.
    #
    # ## Everything about this method is the digest gate
    #
    # The hash is computed before `BEGIN IMMEDIATE`, so bytes that are
    # wrong never open a write window at all, and the refusal leaves the
    # row exactly as absent as it was. There is no partial state to be
    # in: `file_chunks` for one file go in inside one transaction, the
    # same shape and the same reason as `#add_chunked` -- "a half-written
    # file (chunks with no `files` row, or a `files` row with no chunks)
    # is exactly the state `#open_bytes` could not distinguish from a
    # truncated file", and here it would also be a `.burl` that had
    # stopped being honestly absent without becoming present.
    #
    # `size_raw` is checked first and separately even though the digest
    # subsumes it -- a preimage of the right hash is the right length --
    # because it is free, it fires before a SHA-256 over 64 MiB, and it
    # names the likelier failure ("this is a different file") in its own
    # words.
    #
    # ## The row it leaves behind is the row `#add_chunked` would write
    #
    # Same chunking, same per-file codec decision, same `size_stored`
    # arithmetic -- deliberately, and asserted rather than described.
    # After a fill there is nothing in `files` or `file_chunks` that
    # distinguishes an attachment that was fetched from one that was
    # added here, which is ADR-0037 SS5's reason for `Fetched` not being
    # a `Presence`: a fetched file *is* present.
    #
    # `name_hint`, `mime` and every `note_files` row are untouched. The
    # strip carried them and they are what the handle *is*; a fill that
    # rewrote them from a peer's answer would be trusting the host for
    # something the hash does not cover.
    def fill!(handle : Handle, bytes : Bytes) : Bool
      if bytes.size != handle.size_raw
        raise DigestMismatch.wrong_length(handle.name_hint, handle.content_hash,
          bytes.size, handle.size_raw)
      end
      actual = Digest::SHA256.hexdigest(bytes)
      unless actual == handle.content_hash
        raise DigestMismatch.wrong_bytes(handle.name_hint, handle.content_hash, actual)
      end

      filled = false
      WriteTransaction.open(@db) do |cnn|
        # Asked inside the window, not before it: two processes filling
        # one handle is exactly what `BEGIN IMMEDIATE` serialises, and
        # whichever arrives second must see the first one's chunks rather
        # than a snapshot taken before them.
        filled = Attachments.fill_row(cnn, handle.file_id, bytes)
      end
      filled
    end

    # The chunks of a `files` row that has none, written from `bytes`,
    # which the caller has matched to the row's digest. False, with
    # nothing written, when the row has its chunks already or `bytes` is
    # empty. The caller holds the write window.
    #
    # The row's size is set too: it came with the record from another
    # file, with no bytes to check it against.
    def self.fill_row(cnn, file_id : Int64, bytes : Bytes) : Bool
      return false if bytes.empty?
      return false if cnn.query_one?(
                        "SELECT 1 FROM file_chunks WHERE file_id = :file_id LIMIT 1", file_id, as: Int64)

      chunks = Attachments.chunk(bytes)
      compressed = chunks.map { |c| Attachments.deflate(c) }
      stored_total = compressed.sum(&.size)
      use_deflate = stored_total < bytes.size
      stored = use_deflate ? compressed : chunks

      # `#add_chunked`'s insert, for `#add_chunked`'s reason: the
      # column is the chunk's original length, so a re-hydrated file
      # is as seekable as one that was never stripped.
      stored.each_with_index do |data, seq|
        cnn.exec "INSERT INTO file_chunks (file_id, seq, data, size_raw) " \
                 "VALUES (:file_id, :seq, :data, :size_raw)",
          file_id, seq, data, chunks[seq].size
      end
      cnn.exec "UPDATE files SET size_raw = :size_raw, size_stored = :size_stored, codec = :codec WHERE id = :id",
        bytes.size, use_deflate ? stored_total : bytes.size, use_deflate ? "deflate" : "stored",
        file_id
      true
    end

    # The absence test rides the row lookup this method was making
    # anyway, as `EXISTS`, rather than being a second query after it --
    # so a present attachment pays nothing for a state it is not in, and
    # the name and hash the refusal needs are already in hand.
    #
    # It is a question asked of the schema rather than a conclusion drawn
    # from reading nothing back, which is ADR-0037's rule and matters
    # here specifically: without it a stripped handle would return an
    # empty slice for a file whose `size_raw` says 4 MiB, and every
    # caller would meet a truncated file rather than an absent one. The
    # predicate is `LIST_SQL`'s, spelled the same way, for the caller
    # that arrived holding an `Attachment` from somewhere else.
    # `attachment`'s bytes written to `io`, a tier-2 file one chunk at a
    # time (plan 285 backlog: the HTML export assembled a 1 GiB file whole
    # through `#open_bytes`). What `#open_bytes` refuses, this refuses.
    def copy_to(attachment : Attachment, io : IO) : Nil
      case attachment.kind
      in Attachment::Kind::Sqlar    then io.write(sqlar_bytes(attachment.sqlar_name))
      in Attachment::Kind::Chunked  then copy_chunked(attachment.file_id.not_nil!, io)
      in Attachment::Kind::Shortcut then raise NotEmbeddedError.new(attachment.filename)
      end
    end

    private def copy_chunked(file_id : Int64, io : IO) : Nil
      codec, size_raw, content_hash, name_hint, has_chunks = chunked_header(file_id)
      raise AbsentError.new(name_hint, content_hash) if size_raw > 0 && has_chunks.zero?
      read_chunks(file_id, codec, ChunkBudget.new(size_raw)) { |slice| io.write(slice) } # rule:exportstream
    end

    private def chunked_header(file_id : Int64) : {String, Int64, String, String, Int64}
      @db.query_one(<<-SQL, file_id,
        SELECT codec, size_raw, content_hash, name_hint,
               EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = files.id)
        FROM files WHERE id = :id
        SQL
        as: {String, Int64, String, String, Int64})
    end

    private def chunked_bytes(file_id : Int64) : Bytes
      codec, size_raw, content_hash, name_hint, has_chunks = chunked_header(file_id)

      raise AbsentError.new(name_hint, content_hash) if size_raw > 0 && has_chunks.zero?

      out = IO::Memory.new(size_raw)
      read_chunks(file_id, codec, ChunkBudget.new(size_raw)) { |slice| out.write(slice) }
      out.to_slice
    end

    # Every chunk of `file_id`, inflated if `codec` says so, in `seq`
    # order -- the one place the per-chunk codec test is written.
    #
    # ## One statement per chunk, and that is the point of it
    #
    # This used to be a single `ORDER BY seq` query with the whole read
    # inside the result-set block, which is the cheaper shape and the
    # wrong one as soon as a caller writes what it reads to a **socket**
    # (#345). A `.burl` served over a slow link would then hold a read
    # statement open on the pooled connection for the length of the
    # transfer, and a long-lived reader is exactly what #320 measured:
    # `wal_checkpoint(TRUNCATE)` comes back `busy=1, checkpointed=0`, so
    # the owner's own `#save` starts raising `Database::CheckpointBusy`
    # for as long as somebody is downloading an attachment. Fetching one
    # row at a time costs an index seek per megabyte and holds nothing
    # between them.
    #
    # `seq` is contiguous from 0 by construction -- `#add_chunked` and
    # `#fill!` both write `0...n` inside one transaction -- so the first
    # gap is the end.
    #
    # **The seek is not here, and `from_seq` is not this method's
    # arithmetic** (#398). This used to say a seek was impossible, and
    # for a file whose chunks do not record their original lengths it
    # still is -- the stored length is in the row, `files.size_raw` is a
    # whole-file total, and a reader wanting byte N of such a file has
    # to inflate the chunks before it and throw them away. What changed
    # is that `file_chunks.size_raw` now records the missing number, so
    # `#chunk_start?` can answer "which chunk, at what offset" off the
    # schema and hand the answer down here. Nothing computes a `seq`
    # from `CHUNK_BYTES`; a caller that cannot get an answer from
    # `#chunk_start?` passes 0 and walks, which is exactly the old
    # behaviour and is still correct.
    # A `files` row's bytes, whole, read on a caller's connection; nil when
    # the row is an absent handle. The conflict resolver's read of bytes a
    # drain parked (ADR-0055).
    def self.file_bytes?(conn, file_id : Int64) : Bytes?
      codec, size_raw = conn.query_one("SELECT codec, size_raw FROM files WHERE id = :id",
        file_id, as: {String, Int64})
      out = IO::Memory.new(size_raw)
      budget = ChunkBudget.new(size_raw)
      conn.query("SELECT data FROM file_chunks WHERE file_id = :id ORDER BY seq", file_id) do |rs|
        rs.each do
          data = rs.read(Bytes)
          budget.take(data, codec) { |slice| out.write(slice) }
        end
      end
      return nil if size_raw > 0 && out.pos.zero?
      out.to_slice
    end

    private def read_chunks(file_id : Int64, codec : String, budget : ChunkBudget, from_seq : Int32 = 0,
                            & : Bytes ->) : Nil
      seq = from_seq
      loop do
        data = @db.query_one?(
          "SELECT data FROM file_chunks WHERE file_id = :file_id AND seq = :seq",
          file_id, seq, as: Bytes)
        break unless data
        budget.take(data, codec) { |slice| yield slice }
        seq += 1
      end
    end

    def self.chunk(bytes : Bytes) : Array(Bytes)
      out = [] of Bytes
      offset = 0
      while offset < bytes.size
        out << bytes[offset, Math.min(CHUNK_BYTES, bytes.size - offset)]
        offset += CHUNK_BYTES
      end
      out
    end

    # RFC 1950 (zlib-wrapped), never RFC 1951 (raw) -- see this class's own
    # header for why that distinction is the whole ballgame here.
    def self.deflate(bytes : Bytes) : Bytes
      io = IO::Memory.new
      Compress::Zlib::Writer.open(io) { |writer| writer.write(bytes) }
      io.to_slice
    end

    def self.inflate(bytes : Bytes, limit : Int64? = nil) : Bytes
      out = IO::Memory.new
      Attachments.inflate_stream(bytes, limit) { |slice| out.write(slice) }
      out.to_slice
    end

    # The same inflation, handed over in pieces rather than all at once.
    #
    # Not nested inside `Compress::Zlib::Reader.open`'s block: a `yield`
    # two block-frames deep still compiles, and a `break` out of the
    # caller's block through both of them is the kind of thing that is
    # true until it is not. `#copy_to`'s early exit depends on it.
    #
    # `limit` is the most the stream may inflate to: a row's `sz`, or a
    # chunk's size. `sz` bounds what a row declares and not what its
    # stream holds, so a copy's row can carry a few kilobytes that
    # inflate to gigabytes (security pass 3, D5). Past `limit` this
    # raises `Refused` before yielding the piece that crosses it.
    def self.inflate_stream(bytes : Bytes, limit : Int64? = nil, & : Bytes ->) : Nil
      reader = Compress::Zlib::Reader.new(IO::Memory.new(bytes))
      total = 0_i64
      begin
        buffer = Bytes.new(STREAM_BYTES)
        while (read = reader.read(buffer)) > 0
          raise Refused.new("an attachment's stream inflates past its declared size of #{limit} bytes") if limit && (total += read) > limit
          yield buffer[0, read]
        end
      ensure
        reader.close
      end
    end

    private def rows(sql : String, *args) : Array(Attachment)
      attachments = [] of Attachment
      @db.query(sql, *args) { |rs| rs.each { attachments << Attachment.from_result_set(rs) } }
      attachments
    end
  end
end

require "./attachment_names"
require "./attachment_source"
require "./attachments_budget"
require "./attachments_keep"
