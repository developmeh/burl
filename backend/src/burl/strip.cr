require "compress/zlib"
require "digest/sha256"
require "json"
require "uri"
require "db"
require "sqlite3"

module Burl
  # Turns a freshly published copy of a `.burl` into a **stripped** one:
  # every embedded attachment keeps its handle -- name, mime, size and a
  # SHA-256 of its bytes -- and loses its bytes (ticket #333, ADR-0037).
  #
  # This runs on the copy, between `Database#write_polyglot_copy`'s
  # `VACUUM INTO` and the lean tail it appends, and it is the only thing
  # in burl that ever produces `Attachment::Presence::Absent`. **It never
  # opens the source.** The source is read once, by the `VACUUM INTO`
  # that made the copy, inside a read transaction on the live connection;
  # everything below happens on a file that did not exist a moment ago
  # and that nothing else has a handle to.
  #
  # ## The ticket's premise was half true, and the false half is the
  # common case
  #
  # #333 describes the work as "copy every table except one" -- `files`
  # and `note_files` without `file_chunks` -- on the grounds that the
  # split is already the schema and `files.content_hash` is already the
  # handle. That is exactly right **for tier 2**, and tier 2 is the tier
  # almost nothing is in.
  #
  # `Attachments#add` sends anything at or under `SQLAR_MAX_BYTES` (64
  # MiB, `sqlar`'s own CHECK) to tier 1, and a tier-1 row holds
  # `filename`, `mime_type`, `sz` **and** `data` together, with no
  # content hash anywhere in it. The UI cannot reach tier 2 at all:
  # `App#attach_file!`'s own comment says "this flow can only ever
  # produce tier 1 or a shortcut", because `Settings`' link threshold is
  # capped at exactly the 64 MiB where tier 2 begins. Measured on the
  # author's live database, 2026-09-05: **2 rows in `sqlar` totalling
  # 75,690 bytes, 0 rows in `files`, 0 in `file_chunks`.** An export that
  # dropped `file_chunks` and copied the rest would have reported success
  # and stripped nothing.
  #
  # So a strip cannot copy a handle across for tier 1. It has to **mint**
  # one, by hashing the bytes on the way out -- and that is what makes
  # the handle reliable rather than a second identity to keep in sync. A
  # tier-1 file and a tier-2 file of the same content get the same
  # `content_hash`, because both are `Digest::SHA256` of the original
  # bytes, which is what `Attachments#add_chunked` already computes.
  #
  # ## So the strip promotes, and absence has one shape rather than two
  #
  # Every `sqlar` row becomes a `files` row with no chunks plus its
  # `note_files` row, and then `sqlar` is emptied. Every `files` row that
  # was already there loses its chunks. Afterwards there is exactly one
  # shape for "a handle without bytes" -- `Attachments::LIST_SQL`'s
  # `CASE` is one predicate, not two -- and re-hydration would have one
  # shape to fill.
  #
  # Three alternatives were considered and are worse:
  #
  # - **Emptying `sqlar.data` in place.** `data` is `BLOB NOT NULL`, so
  #   it would have to be `X''`, and then `length(data) = 0 != sz`, which
  #   is precisely the condition `sqlar_uncompress()` reads as
  #   "compressed". The stock `sqlite3 file.burl -A x` -- the recovery
  #   ladder ADR-0011 builds tier 1 for -- would extract a corrupt file
  #   and say nothing. There is also nowhere in the row to put a hash.
  # - **Deleting the `sqlar` rows outright.** Honest to the archive and
  #   useless: the whole ask is a handle that survives, and this is the
  #   tier every real attachment is in.
  # - **A fourth table, or a `content_hash` column on `sqlar`.** Both are
  #   schema changes, so both are a `user_version` bump and a migration
  #   step in every `.burl` anybody has, to describe a state that only
  #   ever exists in a file burl itself just wrote. The promotion needs
  #   no schema change at all.
  #
  # What the promotion costs is that a stripped attachment reports
  # `Attachment::Kind::Chunked` where the original said `Sqlar`, and a
  # re-hydration would put the bytes back in tier 2 rather than tier 1.
  # The content is identical and `content_hash` proves it; the tier is a
  # storage decision the schema makes by size, and bytes that are not
  # there do not need one.
  #
  # ## Dedup, and the one place it loses something
  #
  # `files.content_hash` is `UNIQUE`, so two attachments with identical
  # bytes collapse onto one row -- across notes that is the dedup the
  # tier was built for, and each note keeps its own `note_files` row.
  # **Within one note it is a real loss**: `note_files`' primary key is
  # `(note_id, file_id, role)`, so a note carrying the same bytes twice
  # under two filenames ends up with one attachment, named after
  # whichever `sqlar` row sorted first. burl already has that limitation
  # in tier 2 -- `#add_chunked` raises on exactly this primary key -- and
  # this is the first place it can happen without somebody asking for it,
  # so `Report#collapsed` counts it and every caller prints it. Not
  # silent, and not a refusal: nothing is lost from the source, which
  # still has both rows.
  module Strip
    class Error < Exception
    end

    # What one strip did, in the terms somebody deciding whether to trust
    # the file would ask about.
    #
    # `bytes` is the *stored* size that left -- `length(data)` for tier
    # 1, `size_stored` for tier 2 -- rather than the original size,
    # because it is the number that predicts how much smaller the file
    # gets, and the two differ by however well the content compressed.
    # `raw_bytes` is the original total, which is what the handles still
    # claim and what a re-hydration would have to fetch.
    #
    # `shortcuts` counts the copy's shortcuts (#420): attachments that are
    # a path on this machine, which no copy carries. Strip leaves them as
    # they are, since there are no bytes to strip, so they are counted
    # rather than stripped, beside `handles`, because a person carrying
    # the copy elsewhere has rows there that can never open.
    record Report,
      attachments : Int32,
      handles : Int32,
      collapsed : Int32,
      bytes : Int64,
      raw_bytes : Int64,
      shortcuts : Int32 do
      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "attachments", attachments
          json.field "handles", handles
          json.field "shortcuts", shortcuts
          json.field "collapsed", collapsed
          json.field "bytes_left_behind", bytes
          json.field "bytes_named", raw_bytes
        end
      end
    end

    # The sentence every surface that publishes a copy says when the copy
    # carries shortcuts (#420): the CLI's snapshot, the export footer,
    # and Save As. Nil for none: a field saying "0 shortcuts" is one most
    # people never need and it costs the tail of every message.
    def self.shortcuts_sentence(count : Int32) : String?
      return nil if count == 0
      if count == 1
        "1 shortcut points at a file on this machine and does not travel with the copy"
      else
        "#{count} shortcuts point at files on this machine and do not travel with the copy"
      end
    end

    # How many shortcuts a database holds: a path each, on this machine.
    def self.shortcut_count(db : DB::Database | DB::Connection) : Int32
      db.scalar("SELECT count(*) FROM shortcuts").as(Int64).to_i32
    end

    # Strips `path` in place and says what it did.
    #
    # `path` must be a `.burl` **under construction** -- the output of a
    # `VACUUM INTO`, before its lean tail is appended. Two things follow,
    # and neither is defensive: the file is in SQLite's default
    # rollback-journal mode, so the `-journal` this opens and closes is
    # already in `Database::COPY_ARTIFACTS`' census, and no tail exists
    # yet for the deletes below to invalidate.
    #
    # Opened with `DB.open` rather than the raw `LibSQLite3` handle
    # `.mark_as_copy` and `.enter_wal_mode_on_new_file` use, because this
    # one has to read blobs into Crystal to hash them and hand them to
    # `Compress::Zlib` -- which is the job, and not something
    # `sqlite3_exec` can do. The pool is pinned to one connection for
    # `Database.in_memory`'s reason, and the block form closes it before
    # this returns, so nothing is left holding the file when the caller
    # appends to it.
    #
    # **Tier 2 first, then tier 1**, and the order is load-bearing rather
    # than arbitrary. Promotion looks a tier-1 file's hash up in `files`
    # and reuses the row when it is already there, so a tier-1 and a
    # tier-2 attachment of identical bytes end up on one row -- which
    # would be counted twice if the tier-2 pass ran afterwards and found
    # a `note_files` row the tier-1 pass had just added. Done this way
    # round, every attachment is counted by exactly one pass.
    def self.apply!(path : String) : Report
      # One nilable holder assigned inside the block and read after it,
      # rather than five accumulators declared out here: that is
      # `Attachments#add_chunked`'s shape, and HANDOFF.md's note about a
      # local assigned both inside a block and at method level is why it
      # is worth copying rather than improvising.
      report = nil.as(Report?)

      encoded = URI.encode_path(File.expand_path(path))
      DB.open("sqlite3://#{encoded}?foreign_keys=1&initial_pool_size=1&max_pool_size=1" \
              "&max_idle_pool_size=1") do |db|
        db.transaction do |tx|
          cnn = tx.connection

          chunked, chunked_bytes, chunked_raw = drop_chunks!(cnn)
          promoted, collapsed, promoted_bytes, promoted_raw = promote_sqlar!(cnn)

          report = Report.new(
            attachments: chunked + promoted,
            handles: cnn.scalar("SELECT count(*) FROM files").as(Int64).to_i32,
            collapsed: collapsed,
            bytes: chunked_bytes + promoted_bytes,
            raw_bytes: chunked_raw + promoted_raw,
            shortcuts: Strip.shortcut_count(cnn))
        end

        # Outside the transaction because SQLite forbids `VACUUM` inside
        # one, and after the deletes rather than instead of them: the
        # rows are what stop being reachable, and only this turns the
        # pages they were on back into a smaller file. That is the "allow
        # the file to be compacted when exported" half of #333, and it is
        # a correctness requirement as well as a saving --
        # `Database#write_polyglot_copy` appends the lean ZIP tail
        # straight onto the end of this file, which is only sound while
        # its size is exactly `page_count * page_size` with no trailing
        # slack. Deleting rows leaves a freelist; `VACUUM` hands it back.
        db.exec "VACUUM"
      end

      report.not_nil!
    end

    # Tier 2 to a handle: the chunks go, the `files` row stays.
    #
    # `size_stored = 0` and `codec = 'stored'` afterwards so the row stays
    # self-consistent -- it now stores nothing, and a row claiming to
    # store 4 MiB of deflate would be the one field in the handle that
    # lies. `Attachments::LIST_SQL` deliberately does **not** read either
    # of them to decide presence: the chunks are the bytes, and these two
    # columns are a description of them.
    #
    # Counted per `note_files` row rather than per `files` row, because
    # `Report#attachments` counts attachments and a deduped blob is
    # attached to as many notes as reference it -- the same number the
    # ATTACHMENTS sections of those notes will now show as absent.
    #
    # `size_raw > 0` throughout, matching `LIST_SQL`'s predicate: a
    # zero-byte tier-2 file has no chunks to begin with and nothing to
    # strip, and counting it would report work that did not happen.
    private def self.drop_chunks!(cnn : DB::Connection) : {Int32, Int64, Int64}
      count = cnn.scalar(<<-SQL).as(Int64).to_i32
        SELECT count(*) FROM note_files nf JOIN files f ON f.id = nf.file_id
        WHERE f.size_raw > 0
          AND EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
        SQL

      bytes, raw = cnn.query_one(<<-SQL, as: {Int64, Int64})
        SELECT coalesce(sum(f.size_stored), 0), coalesce(sum(f.size_raw), 0) FROM files f
        WHERE f.size_raw > 0
          AND EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
        SQL

      cnn.exec "DELETE FROM file_chunks"
      cnn.exec "UPDATE files SET size_stored = 0, codec = 'stored' WHERE size_raw > 0"

      {count, bytes, raw}
    end

    # Tier 1 to a handle: every `sqlar` row becomes a `files` row with no
    # chunks and a `note_files` row, then `sqlar` is emptied.
    #
    # The hash is over the **original** bytes, inflating first when the
    # row is stored compressed, so it is the same SHA-256 `#add_chunked`
    # would have written for the same content and the same one a peer
    # holding the file could compute for itself. `length(data) = sz` is
    # sqlar's own "stored, not compressed" marker, read here exactly as
    # `Attachments#sqlar_bytes` reads it.
    #
    # The names are collected first and each blob read on its own, rather
    # than selecting `data` for every row at once: a tier-1 blob can be
    # 64 MiB and there is no reason for a strip to hold all of them at
    # the same time. It also keeps the writes below off the connection's
    # open cursor.
    private def self.promote_sqlar!(cnn : DB::Connection) : {Int32, Int32, Int64, Int64}
      names = [] of String
      cnn.query("SELECT name FROM sqlar ORDER BY name") do |rs|
        rs.each { names << rs.read(String) }
      end

      count = 0
      collapsed = 0
      bytes = 0_i64
      raw_bytes = 0_i64

      names.each do |name|
        note_id, filename, mime, sz, data = cnn.query_one(
          "SELECT note_id, filename, mime_type, sz, data FROM sqlar WHERE name = :name", name,
          as: {Int64, String, String?, Int64, Bytes})

        original = data.size == sz ? data : inflate(data)
        hash = Digest::SHA256.hexdigest(original)

        file_id = cnn.query_one?("SELECT id FROM files WHERE content_hash = :h", hash, as: Int64)
        file_id ||= cnn.scalar(<<-SQL, hash, filename, mime, sz).as(Int64)
          INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
          VALUES (:content_hash, :name_hint, :mime, :size_raw, 0, 'stored')
          RETURNING id
          SQL

        # The one place this module tolerates a write that does nothing,
        # and the module header argues it: the collision is a note
        # carrying byte-identical content twice, `note_files`' primary
        # key is what burl already uses to refuse that in tier 2, and
        # refusing a whole export over it would be worse than counting
        # it. Asked before the insert rather than inferred from it, so
        # that a row already present under a different `role` is reported
        # as the collapse it is.
        if cnn.query_one?("SELECT 1 FROM note_files WHERE note_id = :n AND file_id = :f",
             note_id, file_id, as: Int64)
          collapsed += 1
        else
          cnn.exec "INSERT INTO note_files (note_id, file_id) VALUES (:note_id, :file_id)",
            note_id, file_id
        end

        count += 1
        bytes += data.size
        raw_bytes += sz
      end

      cnn.exec "DELETE FROM sqlar"
      {count, collapsed, bytes, raw_bytes}
    end

    # RFC 1950, the wrapped form `Attachments#deflate` writes -- see that
    # class's header for why the distinction is the whole ballgame.
    private def self.inflate(bytes : Bytes) : Bytes
      Compress::Zlib::Reader.open(IO::Memory.new(bytes)) { |reader| reader.getb_to_end }
    end
  end
end
