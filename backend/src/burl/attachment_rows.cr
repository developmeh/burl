# Attachment rows as the drains reach them (plan 2184 RECORDS-8a,
# ADR-0069 R1): a copy's rows read before anything drains, home's rows
# read and written by a pass, and the bytes a pass copies across. Kept
# apart from the add/list/open/remove `attachments.cr` holds, which is
# what a person's own edits go through.
#
# Raw reads and writes, as the drains' own were: no rehash and no
# transaction. Each caller is inside a pass that rebuilds the tree itself.
module Burl
  class Attachments
    # Whether any note has a file here by name alone. A sender asks before
    # it sends such a copy to a host that does not keep files.
    def self.lacks_contents?(conn) : Bool
      !!conn.query_one?(<<-SQL, as: Int64)
        SELECT 1 FROM note_files n JOIN files f ON f.id = n.file_id
         WHERE f.size_raw > 0
           AND NOT EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
         LIMIT 1
        SQL
    end

    # Every attachment name in `source`, any layout, with its note's id
    # and title.
    def self.each_name(source : DB::Database | DB::Connection, & : Int64, String, String ->) : Nil
      source.query(<<-SQL) do |rs|
        SELECT n.id, n.title, s.filename FROM sqlar s JOIN notes n ON n.id = s.note_id
        UNION ALL
        SELECT n.id, n.title, nf.filename FROM note_files nf
          JOIN files f ON f.id = nf.file_id JOIN notes n ON n.id = nf.note_id
        UNION ALL
        SELECT n.id, n.title, sc.filename FROM shortcuts sc JOIN notes n ON n.id = sc.note_id
        SQL
        rs.each { yield rs.read(Int64), rs.read(String), rs.read(String) }
      end
    end

    # Every embedded file in `source`, with its note's id and title, its
    # name, its stored size, its stored bytes and the digest it declares.
    def self.each_embedded(source : DB::Database | DB::Connection,
                           & : Int64, String, String, Int64, Bytes, String ->) : Nil
      source.query(<<-SQL) do |rs|
        SELECT n.id, n.title, s.filename, s.sz, s.data, s.content_hash
          FROM sqlar s JOIN notes n ON n.id = s.note_id
        SQL
        rs.each { yield rs.read(Int64), rs.read(String), rs.read(String), rs.read(Int64), rs.read(Bytes), rs.read(String) }
      end
    end

    # Every `files` row in `source` whose bytes are here (a light handle,
    # with none, is left out): id, name, declared digest, size, codec, and
    # the title of the first note holding it, if any.
    def self.each_stored_file(source : DB::Database | DB::Connection,
                              & : Int64, String, String, Int64, String, String? ->) : Nil
      source.query(<<-SQL) do |rs|
        SELECT f.id, f.name_hint, f.content_hash, f.size_raw, f.codec,
               (SELECT n.title FROM note_files nf JOIN notes n ON n.id = nf.note_id
                 WHERE nf.file_id = f.id ORDER BY n.id LIMIT 1)
          FROM files f
         WHERE NOT (f.size_raw > 0 AND NOT EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id))
        SQL
        rs.each { yield rs.read(Int64), rs.read(String), rs.read(String), rs.read(Int64), rs.read(String), rs.read(String?) }
      end
    end

    # File `file_id`'s chunks in `source`, as stored, in order.
    def self.each_chunk_data(source : DB::Database | DB::Connection, file_id : Int64, & : Bytes ->) : Nil
      source.query("SELECT data FROM file_chunks WHERE file_id = :id ORDER BY seq", file_id) do |rs|
        rs.each { yield rs.read(Bytes) }
      end
    end

    # One attachment of one note as the drains compare them: the note's
    # stable id, the layout, name, digest, size, mime, whether its bytes
    # are here, role, path (a shortcut's) and the key its row is found by.
    alias DrainRow = {String, String, String, String?, Int64, String?, Bool, String, String?, String}

    # Every attachment on `schema` of `conn`'s file, every layout, or only
    # note `note_sid`'s.
    def self.drain_rows(conn : DB::Connection, schema : String, note_sid : String? = nil) : Array(DrainRow)
      only = note_sid ? "WHERE n.stable_id = :sid" : ""
      sql = <<-SQL
        SELECT n.stable_id, 'sqlar', s.filename, s.content_hash, s.sz, s.mime_type, 1,
               'embedded', NULL, s.name
          FROM #{schema}.sqlar s JOIN #{schema}.notes n ON n.id = s.note_id #{only}
        UNION ALL
        SELECT n.stable_id, 'chunked', nf.filename, f.content_hash, f.size_raw, f.mime,
               CASE WHEN f.size_raw > 0 AND NOT EXISTS
                      (SELECT 1 FROM #{schema}.file_chunks c WHERE c.file_id = f.id)
                    THEN 0 ELSE 1 END,
               nf.role, NULL, CAST(f.id AS TEXT)
          FROM #{schema}.note_files nf JOIN #{schema}.files f ON f.id = nf.file_id
          JOIN #{schema}.notes n ON n.id = nf.note_id #{only}
        UNION ALL
        SELECT n.stable_id, 'shortcut', sc.filename, NULL, 0, NULL, 1, 'embedded',
               sc.external_path, CAST(sc.id AS TEXT)
          FROM #{schema}.shortcuts sc JOIN #{schema}.notes n ON n.id = sc.note_id #{only}
        SQL
      args = note_sid ? [note_sid] : [] of String
      rows = [] of DrainRow
      conn.query(sql, args: args) do |rs|
        rs.each do
          rows << {rs.read(String), rs.read(String), rs.read(String), rs.read(String?), rs.read(Int64), rs.read(String?),
                   rs.read(Int64) == 1, rs.read(String), rs.read(String?), rs.read(String)}
        end
      end
      rows
    end

    # The name the `files` row with digest `digest` carries, or nil.
    def self.name_hint_for(session : DB::Database | DB::Connection, digest : String) : String?
      session.query_one?("SELECT name_hint FROM files WHERE content_hash = :h", digest, as: String)
    end

    # The id of the `files` row with digest `digest`, or nil.
    def self.file_id_for(session : DB::Database | DB::Connection, digest : String?) : Int64?
      session.query_one?("SELECT id FROM files WHERE content_hash = :h", digest, as: Int64)
    end

    # The id and size of some `files` row with digest `digest`, or nil.
    def self.file_by_digest(session : DB::Database | DB::Connection, digest : String) : {Int64, Int64}?
      session.query_one?("SELECT id, size_raw FROM files WHERE content_hash = ? LIMIT 1", digest, as: {Int64, Int64})
    end

    # Some embedded file's stored bytes and size by its digest, or nil.
    def self.sqlar_data_by_digest(session : DB::Database | DB::Connection, digest : String) : {Bytes, Int64}?
      session.query_one?("SELECT data, sz FROM sqlar WHERE content_hash = ? LIMIT 1", digest, as: {Bytes, Int64})
    end

    # Embedded file `name`'s stored bytes and size. Raises for no such row.
    def self.sqlar_data(session : DB::Database | DB::Connection, name : String) : {Bytes, Int64}
      session.query_one("SELECT data, sz FROM sqlar WHERE name = ?", name, as: {Bytes, Int64})
    end

    # Whether file `file_id` has any chunk here.
    def self.chunks?(conn : DB::Connection, file_id : Int64) : Bool
      !conn.query_one?("SELECT 1 FROM file_chunks WHERE file_id = ? LIMIT 1", file_id, as: Int64).nil?
    end

    # Copies embedded file `key` from `from` onto note `note_id` on `conn`,
    # every column as stored.
    def self.copy_sqlar!(from : DB::Database, conn : DB::Connection, key : String, note_id : Int64) : Nil
      row = from.query_one("SELECT filename, mime_type, mode, mtime, sz, data, content_hash FROM sqlar WHERE name = ?", key) do |rs|
        Array(DB::Any).new(rs.column_count) { rs.read.as(DB::Any) }
      end
      conn.exec(<<-SQL, args: ["notes/#{note_id}/#{row[0]}", note_id] + row)
        INSERT INTO sqlar (name, note_id, filename, mime_type, mode, mtime, sz, data, content_hash)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        SQL
    end

    # The `files` rows with no chunks, each with its digest.
    def self.empty_files(conn : DB::Connection) : Array({Int64, String})
      conn.query_all(<<-SQL, as: {Int64, String})
        SELECT id, content_hash FROM files f
         WHERE NOT EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
        SQL
    end

    # The digests `db` holds bytes for, in either tier.
    def self.held_digests(db : DB::Database | DB::Connection) : Set(String)
      db.query_all(<<-SQL, as: String?).compact.to_set
        SELECT content_hash FROM sqlar
         UNION SELECT content_hash FROM files f
          WHERE EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
        SQL
    end

    # Writes `from`'s bytes with digest `digest` into `conn`'s `files` row
    # `file_id`, which has no chunks: a large file's chunks as stored, one
    # at a time, or an embedded file's bytes. Returns their size, or nil
    # when `from` has none. Embedded bytes are written only when they
    # are what `digest` names. The caller has held `from`'s chunked rows
    # to their bytes.
    def self.fill_from!(from : DB::Database, conn : DB::Connection, file_id : Int64, digest : String) : Int64?
      row = from.query_one?(<<-SQL, digest, as: {Int64, Int64, Int64, String})
        SELECT id, size_raw, size_stored, codec FROM files f
         WHERE content_hash = ? AND EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
        SQL
      if row
        from_id, size_raw, size_stored, codec = row
        copy_chunks!(from, conn, from_id, file_id)
        set_file_sizes!(conn, file_id, size_raw, size_stored, codec)
        return size_raw
      end
      bytes = local_bytes(from, digest)
      return unless bytes
      bytes.size.to_i64 if fill_row(conn, file_id, bytes)
    end

    # Copies `files` row `file_id` from `from` onto `conn`, with its
    # chunks one at a time, every column as stored. Answers the new id.
    def self.copy_file!(from : DB::Database, conn : DB::Connection, file_id : Int64) : Int64
      row = from.query_one("SELECT content_hash, name_hint, mime, size_raw, size_stored, codec FROM files WHERE id = ?", file_id) do |rs|
        Array(DB::Any).new(rs.column_count) { rs.read.as(DB::Any) }
      end
      id = conn.scalar(<<-SQL, args: row).as(Int64)
        INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
        VALUES (?, ?, ?, ?, ?, ?) RETURNING id
        SQL
      copy_chunks!(from, conn, file_id, id)
      id
    end

    # Writes the chunks of `from`'s `files` row `from_id` as those of
    # `conn`'s row `to_id`, as stored, one at a time.
    def self.copy_chunks!(from : DB::Database, conn : DB::Connection, from_id : Int64, to_id : Int64) : Nil
      from.query("SELECT seq, data, size_raw FROM file_chunks WHERE file_id = ? ORDER BY seq", from_id) do |rs|
        rs.each do
          seq, data, size = rs.read, rs.read, rs.read
          conn.exec "INSERT INTO file_chunks (file_id, seq, data, size_raw) VALUES (?, ?, ?, ?)",
            args: [to_id.as(DB::Any), seq.as(DB::Any), data.as(DB::Any), size.as(DB::Any)]
        end
      end
    end

    # Writes an embedded file onto note `note_id` from its parts.
    def self.insert_sqlar_row!(conn : DB::Connection, note_id : Int64, filename : String, mime : String?,
                               mode : Int64, mtime : Int64, bytes : Bytes, digest : String?) : Nil
      conn.exec(<<-SQL, "notes/#{note_id}/#{filename}", note_id, filename, mime, mode, mtime, bytes.size.to_i64, bytes, digest)
        INSERT INTO sqlar (name, note_id, filename, mime_type, mode, mtime, sz, data, content_hash)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        SQL
    end

    # Writes a `files` row with no chunks yet, stored, and answers its id:
    # a handle (`size_raw` the file's size), or a row the chunks fill next
    # (`size_raw` 0).
    def self.insert_file_row!(conn : DB::Connection, digest : String?, name : String, mime : String?,
                              size_raw : Int64) : Int64
      conn.scalar(<<-SQL, digest, name, mime, size_raw).as(Int64)
        INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
        VALUES (?, ?, ?, ?, 0, 'stored') RETURNING id
        SQL
    end

    # Writes chunk `seq` of file `file_id`.
    def self.insert_chunk!(conn : DB::Connection, file_id : Int64, seq : Int32, data : Bytes, size_raw : Int32) : Nil
      conn.exec "INSERT INTO file_chunks (file_id, seq, data, size_raw) VALUES (?, ?, ?, ?)",
        file_id, seq, data, size_raw
    end

    # Sets file `file_id`'s sizes and codec once its chunks are written.
    def self.set_file_sizes!(conn : DB::Connection, file_id : Int64, raw : Int64, stored : Int64, codec : String) : Nil
      conn.exec "UPDATE files SET size_raw = ?, size_stored = ?, codec = ? WHERE id = ?",
        raw, stored, codec, file_id
    end

    # Renames the file with digest `digest` from `old` to `new` on every
    # note showing it as `old` (Paul, 2026-11-18, plan 430 S1-2: "Rename
    # it everywhere"), and the file's own name when that is `old` too. A
    # note showing the bytes under another name keeps it (v44, #418-b).
    def self.rename_everywhere!(conn : DB::Connection, digest : String, old : String, new : String) : Nil
      conn.exec "UPDATE note_files SET filename = :new WHERE filename = :old AND file_id = " \
                "(SELECT id FROM files WHERE content_hash = :digest)", new, old, digest
      conn.exec "UPDATE files SET name_hint = :new WHERE content_hash = :digest AND name_hint = :old",
        new, digest, old
    end

    # The stable ids of every note showing the file with digest `digest`
    # under `name`: the notes a rename of that name reaches.
    def self.file_holders(session : DB::Database | DB::Connection, digest : String, name : String) : Array(String)
      session.query_all(<<-SQL, digest, name, as: String)
        SELECT DISTINCT n.stable_id FROM note_files nf
          JOIN files f ON f.id = nf.file_id JOIN notes n ON n.id = nf.note_id
         WHERE f.content_hash = :digest AND nf.filename = :name
        SQL
    end

    # The name note `note_id` shows file `file_id` under, or nil when it
    # does not hold it.
    def self.link_name(conn : DB::Database | DB::Connection, note_id : Int64, file_id : Int64) : String?
      conn.query_one?("SELECT filename FROM note_files WHERE note_id = :n AND file_id = :f LIMIT 1",
        note_id, file_id, as: String)
    end

    # Removes embedded file `name`. An empty large-format record of the
    # same bytes takes them first: it may be all the note is left with.
    def self.drop_sqlar!(conn : DB::Connection, name : String) : Nil
      fill_from_sqlar!(conn, name) # rule:dropfills
      conn.exec "DELETE FROM sqlar WHERE name = :name", name
    end

    # The file name of each attachment on a note whose contents are among
    # `held` and are no longer here.
    def self.unheld_names(conn : DB::Connection, held : Set(String)) : Array(String)
      here = held_digests(conn)
      named = conn.query_all(<<-SQL, as: {String, String?})
        SELECT filename, content_hash FROM sqlar
         UNION SELECT n.filename, f.content_hash FROM note_files n JOIN files f ON f.id = n.file_id
        SQL
      named.compact_map do |(filename, digest)|
        filename if digest && held.includes?(digest) && !here.includes?(digest)
      end
    end

    # `#sqlar_bytes?`, and nil too for contents that cannot be unpacked: a
    # stream that is not deflate, is cut short, or runs past its size. A
    # caller may remove a row on nil, so every other error is raised.
    def sqlar_readable?(name : String) : Bytes?
      sqlar_bytes?(name)
    rescue Compress::Zlib::Error | Compress::Deflate::Error | IO::Error | Refused
      nil
    end

    # The contents with digest `hash`, wherever they are attached: an
    # embedded row, then a chunked file. A copy that does not unpack, or is
    # not what `hash` names, is passed over; nil when none is whole. What is
    # answered has been hashed, so a caller need not hash it again.
    def self.local_bytes(conn, hash : String) : Bytes?
      reader = new(conn)
      conn.query_all("SELECT name FROM sqlar WHERE content_hash = ?", hash, as: String).each do |name|
        bytes = reader.sqlar_readable?(name)
        return bytes if bytes && content_digest(bytes) == hash
      end
      id = conn.query_one?("SELECT id FROM files WHERE content_hash = ? LIMIT 1", hash, as: Int64)
      bytes = id && file_readable?(conn, id)
      bytes if bytes && content_digest(bytes) == hash
    end

    # The first copy of digest `hash` as it unpacks, for the copy kept of a
    # file an answer replaces. A copy that does not unpack raises, so the
    # answer stops and removes nothing.
    def self.outgoing_bytes(conn, hash : String) : Bytes?
      if name = conn.query_one?("SELECT name FROM sqlar WHERE content_hash = ? LIMIT 1", hash, as: String)
        return new(conn).sqlar_bytes?(name)
      end
      id = conn.query_one?("SELECT id FROM files WHERE content_hash = ? LIMIT 1", hash, as: Int64)
      id && file_bytes?(conn, id)
    end

    # `.file_bytes?`, and nil too for chunks that cannot be unpacked, as
    # `#sqlar_readable?` has it.
    private def self.file_readable?(conn, file_id : Int64) : Bytes?
      file_bytes?(conn, file_id)
    rescue Compress::Zlib::Error | Compress::Deflate::Error | IO::Error | Refused
      nil
    end

    # Writes embedded file `name`'s bytes into the `files` row with its
    # digest, when that row has no chunks, whatever size it states. Reads
    # the bytes only then. Contents that cannot be unpacked fill nothing.
    private def self.fill_from_sqlar!(conn : DB::Connection, name : String) : Nil
      digest = sqlar_digest(conn, name)
      return unless digest
      file_id = conn.query_one?("SELECT id FROM files WHERE content_hash = :h", digest, as: Int64)
      return unless file_id
      return if chunks?(conn, file_id)
      bytes = new(conn).sqlar_readable?(name)
      fill_row(conn, file_id, bytes) if bytes && content_digest(bytes) == digest
    end

    # Links file `file_id` to note `note_id` in `role` under `filename`,
    # unless it is.
    def self.link_file!(conn : DB::Connection, note_id : Int64, file_id : Int64, role : String,
                        filename : String) : Nil
      conn.exec "INSERT OR IGNORE INTO note_files (note_id, file_id, role, filename) VALUES (:n, :f, :r, :name)",
        note_id, file_id, role, filename
    end

    # Unlinks file `file_id` from note `note_id` in `role`.
    def self.unlink_file!(conn : DB::Connection, note_id : Int64, file_id : Int64, role : String) : Nil
      conn.exec "DELETE FROM note_files WHERE note_id = :n AND file_id = :f AND role = :r",
        note_id, file_id, role
    end

    # RECORDS-8b: what an attachment conflict's answer, a checkout and a
    # strip read and write.

    # Unlinks file `file_id` from note `note_id` in every role.
    def self.unlink_file_any_role!(conn : DB::Connection, note_id : Int64, file_id : Int64) : Nil
      conn.exec "DELETE FROM note_files WHERE note_id = ? AND file_id = ?", note_id, file_id
    end

    # Links file `file_id` to note `note_id` in the default role, under
    # `filename`.
    def self.attach_file!(conn : DB::Connection, note_id : Int64, file_id : Int64?, filename : String) : Nil
      conn.exec "INSERT INTO note_files (note_id, file_id, filename) VALUES (:n, :f, :name)",
        note_id, file_id, filename
    end

    # Whether note `note_id` links file `file_id`, in any role.
    def self.linked?(conn : DB::Database | DB::Connection, note_id : Int64, file_id : Int64) : Bool
      !conn.query_one?("SELECT 1 FROM note_files WHERE note_id = :n AND file_id = :f", note_id, file_id, as: Int64).nil?
    end

    # The size of the `files` row with digest `digest`, and whether its
    # bytes are here (an empty file always is); nil for no such row.
    def self.parked(conn : DB::Database | DB::Connection, digest : String) : {Int64, Bool}?
      conn.query_one?(<<-SQL, digest, as: {Int64, Int64}).try { |(size, here)| {size, here == 1} }
        SELECT size_raw, size_raw = 0 OR EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = files.id)
          FROM files WHERE content_hash = :h
        SQL
    end

    # File `file_id`'s digest, or nil.
    def self.digest_of_file(conn : DB::Database | DB::Connection, file_id : Int64) : String?
      conn.query_one?("SELECT content_hash FROM files WHERE id = :id", file_id, as: String)
    end

    # File `file_id`'s mime type, or nil.
    def self.mime_of_file(conn : DB::Database | DB::Connection, file_id : Int64) : String?
      conn.query_one?("SELECT mime FROM files WHERE id = :id", file_id, as: String?)
    end

    # Drops `files` row `file_id` unless a note links it.
    def self.drop_unlinked_file!(conn : DB::Connection, file_id : Int64) : Nil
      conn.exec "DELETE FROM files WHERE id = :id AND NOT EXISTS " \
                "(SELECT 1 FROM note_files WHERE file_id = :id)", file_id
    end

    # Removes note `note_id`'s embedded file `filename`, and unlinks every
    # file it holds under that name: the way clear before an answer
    # writes theirs' bytes there.
    def self.drop_named!(conn : DB::Connection, note_id : Int64, filename : String) : Nil
      conn.exec "DELETE FROM sqlar WHERE note_id = :n AND filename = :f", note_id, filename
      conn.exec "DELETE FROM note_files WHERE note_id = :n AND filename = :f", note_id, filename
    end

    # How many `files` rows this file holds.
    def self.file_count(session : DB::Database | DB::Connection) : Int32
      session.scalar("SELECT count(*) FROM files").as(Int64).to_i32
    end

    # How many links name a file whose chunks are here, of a file that has
    # bytes at all.
    def self.chunked_link_count(conn : DB::Database | DB::Connection) : Int32
      conn.scalar(<<-SQL).as(Int64).to_i32
        SELECT count(*) FROM note_files nf JOIN files f ON f.id = nf.file_id
        WHERE f.size_raw > 0
          AND EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
        SQL
    end

    # The stored and raw bytes of every file whose chunks are here.
    def self.chunked_sizes(conn : DB::Database | DB::Connection) : {Int64, Int64}
      conn.query_one(<<-SQL, as: {Int64, Int64})
        SELECT coalesce(sum(f.size_stored), 0), coalesce(sum(f.size_raw), 0) FROM files f
        WHERE f.size_raw > 0
          AND EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id)
        SQL
    end

    # Drops every chunk, leaving each file a handle (`Strip`).
    def self.drop_all_chunks!(conn : DB::Connection) : Nil
      conn.exec "DELETE FROM file_chunks"
      conn.exec "UPDATE files SET size_stored = 0, codec = 'stored' WHERE size_raw > 0"
    end

    # Every embedded file's row name, in order.
    def self.sqlar_names(conn : DB::Database | DB::Connection) : Array(String)
      conn.query_all("SELECT name FROM sqlar ORDER BY name", as: String)
    end

    # Embedded file `name`'s note, file name, mime type, size and stored
    # bytes. Raises for no such row.
    def self.sqlar_row(conn : DB::Database | DB::Connection, name : String) : {Int64, String, String?, Int64, Bytes}
      conn.query_one("SELECT note_id, filename, mime_type, sz, data FROM sqlar WHERE name = :name", name,
        as: {Int64, String, String?, Int64, Bytes})
    end

    # Drops every embedded file (`Strip`).
    def self.drop_all_sqlar!(conn : DB::Connection) : Nil
      conn.exec "DELETE FROM sqlar"
    end

    # RECORDS-8c: what the sync, a fork's digest, a picture and the
    # server's blobs read.

    # Some embedded file's size and stored bytes by its digest, or nil.
    def self.sqlar_by_digest(session : DB::Database | DB::Connection, digest : String) : {Int64, Bytes}?
      session.query_one?("SELECT sz, data FROM sqlar WHERE content_hash = ? LIMIT 1", digest, as: {Int64, Bytes})
    end

    # Some embedded file's name by its digest, or nil.
    def self.sqlar_filename_by_digest(session : DB::Database | DB::Connection, digest : String) : String?
      session.query_one?("SELECT filename FROM sqlar WHERE content_hash = :hash LIMIT 1", digest, as: String)
    end

    # Embedded file `name`'s digest, or nil.
    def self.sqlar_digest(session : DB::Database | DB::Connection, name : String) : String?
      session.query_one?("SELECT content_hash FROM sqlar WHERE name = ?", name, as: String)
    end

    # The stored bytes of the embedded file in row `rowid`, or nil.
    def self.sqlar_data_by_rowid(session : DB::Database | DB::Connection, rowid : Int64) : Bytes?
      session.query_one?("SELECT data FROM sqlar WHERE rowid = :r", rowid, as: Bytes?)
    end

    # Every embedded file's mode and mtime, by row name.
    def self.sqlar_modes(conn : DB::Database | DB::Connection) : Hash(String, {Int64, Int64})
      modes = {} of String => {Int64, Int64}
      conn.query("SELECT name, mode, mtime FROM sqlar") do |rs|
        rs.each { modes[rs.read(String)] = {rs.read(Int64), rs.read(Int64)} }
      end
      modes
    end

    # Whether note `note_id` holds a file named `filename`, in either tier.
    def self.named?(conn : DB::Connection, note_id : Int64, filename : String) : Bool
      !conn.query_one?(<<-SQL, note_id, filename, as: Int64).nil?
        SELECT 1 FROM sqlar WHERE note_id = ?1 AND filename = ?2
        UNION ALL SELECT 1 FROM note_files WHERE note_id = ?1 AND filename = ?2
        LIMIT 1
        SQL
    end

    # A note names each of its files once, whichever table holds it: a
    # merge matches a file by its name. A link may share a name with one.
    # Asked on the insert's own write, so nothing comes in between.
    def self.refuse_named!(conn : DB::Connection, note_id : Int64, filename : String) : Nil
      return unless named?(conn, note_id, filename)
      raise Refused.new("This note already has a file named #{filename}. Attach it under another name.")
    end

    # Whether the bytes with digest `digest` are here: an embedded file, or
    # a `files` row with its chunks. A row with no chunks holds them only
    # when it is the empty file's, `empty`.
    def self.held_bytes?(session : DB::Database | DB::Connection, digest : String, empty : String) : Bool
      return true if session.query_one?("SELECT 1 FROM sqlar WHERE content_hash = ? LIMIT 1", digest, as: Int64)
      session.query_one?(<<-SQL, digest, empty, as: Int64) ? true : false
        SELECT 1 FROM files f
        WHERE f.content_hash = ?1
          AND ((f.size_raw = 0 AND f.content_hash = ?2) OR EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id))
        LIMIT 1
        SQL
    end

    # Whether note `note_id` holds the bytes with digest `digest` as an
    # embedded file: burl-ui's stamp attaches a picture once
    # (`store_stamp_picture!`, plan 2184 RECORDS-9a).
    def self.embedded_on_note?(session : DB::Database | DB::Connection, note_id : Int64, digest : String) : Bool
      !session.query_one?("SELECT 1 FROM sqlar WHERE note_id = :note AND content_hash = :hash LIMIT 1",
        note_id, digest, as: Int64).nil?
    end
  end
end
