module Burl
  # The attachment step of a drain (ADR-0055, plan 280, #588).
  #
  # A drain merges attachments three ways, one note at a time, for the
  # notes the tree diff reports with an `attachments` field. An attachment
  # is identified by its note and its filename. The digest decides whether
  # a side changed; which table holds the bytes, and whether they are
  # present, never counts. Paul's five rulings of 2026-11-03 and his
  # answers of 2026-11-04 are mapped below, at the point each one acts.
  module Import
    # Refuses a whole drain whose source holds an attachment named by
    # something that is not a filename (plan 430 backlog (f); ruled by
    # burl-coordinator, 2026-11-18: refuse whole). Asked of the source
    # before anything is read out of it, by every drain (the Import
    # dialog's preview and apply, `burl-backend merge`, serve's
    # /receive), because a drain copies each name into home as written
    # and a tier-1 file's name is the path `sqlite3 -A x` extracts it to.
    # `Attachments.check_filename!` is the rule, the one every add and a
    # rename ask. A copy can hold such a name only from before that rule,
    # or from an edit outside burl.
    def self.refuse_unsafe_attachment_names!(source : DB::Database) : Nil
      bad = [] of String
      source.query(<<-SQL) do |rs|
        SELECT n.id, n.title, s.filename FROM sqlar s JOIN notes n ON n.id = s.note_id
        UNION ALL
        SELECT n.id, n.title, f.name_hint FROM note_files nf
          JOIN files f ON f.id = nf.file_id JOIN notes n ON n.id = nf.note_id
        UNION ALL
        SELECT n.id, n.title, sc.filename FROM shortcuts sc JOIN notes n ON n.id = sc.note_id
        SQL
        rs.each do
          id, title, name = rs.read(Int64), rs.read(String), rs.read(String)
          begin
            Attachments.check_filename!(name)
          rescue Attachments::Refused
            bad << "note #{title.inspect} (id #{id} in the copy) has an attachment named #{name.inspect}"
          end
        end
      end
      return if bad.empty?
      raise Refused.new(
        "the sync stopped and nothing was written: the copy holds #{bad.size} attachment" \
        "#{bad.size == 1 ? "" : "s"} whose name is not a filename (a /, a NUL, . or .., or " \
        "blank), which would be extracted outside the notebook's folder -- " \
        "#{bad.join("; ")}. Rename each in the copy (attachment.rename, or the " \
        "burl_attachment_rename tool on the copy), then drain again.")
    end

    # Refuses a whole drain whose source holds an attachment row that
    # disagrees with its own bytes (security pass 3, D1 and D5). A drain
    # copies a row's digest, size and codec as the copy wrote them, and
    # a note's hash covers the digest and not the bytes, so without this
    # a row naming other bytes drains with no conflict, and later answers
    # those bytes for a digest they do not have. Asked of the source
    # beside `.refuse_unsafe_attachment_names!`, before anything is read
    # out of it, so nothing is written.
    #
    # An embedded row's stream must inflate to exactly `sz` bytes whose
    # SHA-256 is `content_hash`. A chunked file's chunks, each inflated
    # to at most a chunk, must total `size_raw` bytes with that digest.
    # A light handle (no chunks, `size_raw` above zero: the bytes are
    # elsewhere) has nothing to measure and is left alone.
    def self.refuse_forged_attachment_bytes!(source : DB::Database) : Nil
      bad = [] of String
      source.query(<<-SQL) do |rs|
        SELECT n.id, n.title, s.filename, s.sz, s.data, s.content_hash
          FROM sqlar s JOIN notes n ON n.id = s.note_id
        SQL
        rs.each do
          id, title, name = rs.read(Int64), rs.read(String), rs.read(String)
          sz, data, declared = rs.read(Int64), rs.read(Bytes), rs.read(String)
          problem = begin
            actual = verified_stored_digest(data, sz)
            actual == declared ? nil : "its bytes hash to #{actual}, not the #{declared} it declares"
          rescue ex : Attachments::Refused
            ex.message
          rescue ex : Compress::Zlib::Error | Compress::Deflate::Error | IO::Error
            "its stream is not a valid deflate stream (#{ex.message})"
          end
          bad << "note #{title.inspect} (id #{id} in the copy), attachment #{name.inspect}: #{problem}" if problem
        end
      end
      source.query(<<-SQL) do |rs|
        SELECT f.id, f.name_hint, f.content_hash, f.size_raw, f.codec,
               (SELECT n.title FROM note_files nf JOIN notes n ON n.id = nf.note_id
                 WHERE nf.file_id = f.id ORDER BY n.id LIMIT 1)
          FROM files f
         WHERE NOT (f.size_raw > 0 AND NOT EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id))
        SQL
        rs.each do
          file_id, name, declared, size_raw, codec = rs.read(Int64), rs.read(String), rs.read(String), rs.read(Int64), rs.read(String)
          title = rs.read(String?)
          problem = forged_file_problem(source, file_id, declared, size_raw, codec)
          bad << "#{title ? "note #{title.inspect}, " : ""}attachment #{name.inspect} (file #{file_id} in the copy): #{problem}" if problem
        end
      end
      return if bad.empty?
      raise Refused.new(
        "the sync stopped and nothing was written: the copy holds #{bad.size} attachment" \
        "#{bad.size == 1 ? "" : "s"} whose row does not match its own bytes, so the copy " \
        "was edited or damaged outside burl -- #{bad.join("; ")}. Drain from a copy " \
        "burl wrote.")
    end

    # `Attachments.stored_digest` for bytes a copy supplied, which may not
    # be believed: the stream must inflate to exactly `sz` bytes (a stored
    # row's `sz` is its length by definition). Raises `Attachments::Refused`
    # on a stream that runs past `sz` or stops short of it.
    private def self.verified_stored_digest(data : Bytes, sz : Int64) : String
      return Attachments.content_digest(data) if sz == data.size
      digest = Digest::SHA256.new
      total = 0_i64
      Attachments.inflate_stream(data, sz) do |slice|
        total += slice.size
        digest << slice
      end
      raise Attachments::Refused.new("an attachment's stream inflates to #{total} bytes, not its declared #{sz}") unless total == sz
      digest.hexfinal
    end

    # Why the chunks of `files` row `file_id` are not the bytes the row
    # declares, or nil when they are.
    private def self.forged_file_problem(source : DB::Database, file_id : Int64, declared : String,
                                         size_raw : Int64, codec : String) : String?
      digest = Digest::SHA256.new
      total = 0_i64
      source.query("SELECT data FROM file_chunks WHERE file_id = :id ORDER BY seq", file_id) do |rs|
        rs.each do
          data = rs.read(Bytes)
          if codec == "deflate"
            Attachments.inflate_stream(data, Attachments::CHUNK_BYTES.to_i64) do |slice|
              total += slice.size
              digest << slice
            end
          else
            total += data.size
            digest << data
          end
          return "its chunks hold more than the #{size_raw} bytes it declares" if total > size_raw
        end
      end
      return "its chunks hold #{total} bytes, not the #{size_raw} it declares" unless total == size_raw
      actual = digest.hexfinal
      actual == declared ? nil : "its bytes hash to #{actual}, not the #{declared} it declares"
    rescue ex : Attachments::Refused
      ex.message
    rescue ex : Compress::Zlib::Error | Compress::Deflate::Error | IO::Error
      "its stream is not a valid deflate stream (#{ex.message})"
    end

    # One attachment as the step compares it, on any of the three sides.
    #
    # `digest` is nil only for a shortcut, which is compared by name alone
    # (ADR-0042). `present` is false for a light copy's handle, whose
    # bytes are elsewhere. `key` says where the row is: the `sqlar` name,
    # the `files` id, or the `shortcuts` id. A base entry has no row, so
    # its `key` is empty.
    record AttachmentRow,
      filename : String,
      kind : Attachment::Kind,
      digest : String?,
      size : Int64,
      mime : String?,
      present : Bool,
      role : String = "embedded",
      external_path : String? = nil,
      key : String = "" do
      # A shortcut and an embedded file can share a filename on one note;
      # they are different attachments.
      def match_key : {String, Bool}
        {filename, kind.shortcut?}
      end

      # Same attachment on two sides: both absent, or both present with one
      # digest. Presence of the bytes is not part of it (ruling 4).
      def self.same?(a : AttachmentRow?, b : AttachmentRow?) : Bool
        return a.nil? && b.nil? unless a && b
        a.digest == b.digest
      end
    end

    # Every attachment of every note in one attached database, keyed by
    # note stable id. `schema` is `main` or `theirs`.
    def self.attachment_rows(conn : DB::Connection, schema : String,
                             note_sid : String? = nil) : Hash(String, Array(AttachmentRow))
      out = Hash(String, Array(AttachmentRow)).new { |h, k| h[k] = [] of AttachmentRow }
      only = note_sid ? "WHERE n.stable_id = :sid" : ""
      sql = <<-SQL
        SELECT n.stable_id, 'sqlar', s.filename, s.content_hash, s.sz, s.mime_type, 1,
               'embedded', NULL, s.name
          FROM #{schema}.sqlar s JOIN #{schema}.notes n ON n.id = s.note_id #{only}
        UNION ALL
        SELECT n.stable_id, 'chunked', f.name_hint, f.content_hash, f.size_raw, f.mime,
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
      conn.query(sql, args: args) do |rs|
        rs.each do
          sid = rs.read(String)
          out[sid] << AttachmentRow.new(
            kind: Attachment::Kind.from_sql(rs.read(String)), filename: rs.read(String),
            digest: rs.read(String?), size: rs.read(Int64), mime: rs.read(String?),
            present: rs.read(Int64) == 1, role: rs.read(String),
            external_path: rs.read(String?), key: rs.read(String))
        end
      end
      out
    end

    # The base's attachments, from its note object. A chunked entry there
    # has a digest and no filename, so it takes the name of whichever
    # side's row has that digest; one neither side has is named by its
    # digest, which no row matches, so it reads as gone on both sides and
    # moves nothing.
    def self.base_attachments(base : Merkle::NoteObject,
                              sides : Array(AttachmentRow)) : Array(AttachmentRow)
      rows = base.attached.files.map do |e|
        AttachmentRow.new(e.filename, Attachment::Kind::Sqlar, e.content_hash, 0_i64, e.mime, true)
      end
      base.attached.linked.each do |e|
        # ADR-0056: the base's own name when its object carries one. One
        # written before names were hashed has none, and borrows a side's
        # only when both sides agree on it (burl-support's Q2: borrowing
        # mine reverted a rename theirs made). `#rename_large_files` has
        # already settled any pair that disagrees.
        names = sides.select { |r| !r.kind.shortcut? && r.digest == e.content_hash }.map(&.filename).uniq!
        name = e.name || (names.size == 1 ? names.first : nil)
        rows << AttachmentRow.new(name || "\0#{e.content_hash}",
          Attachment::Kind::Chunked, e.content_hash, 0_i64, e.mime, true, e.role)
      end
      base.attached.shortcuts.each do |e|
        rows << AttachmentRow.new(e.filename, Attachment::Kind::Shortcut, nil, 0_i64, nil, true)
      end
      rows
    end

    # The digest one side's note object gives `filename`, for a conflict
    # row read back after the drain: a named entry, or else a chunked one
    # whose `files` row here carries that name.
    def self.object_digest(conn, note : Merkle::NoteObject, filename : String) : String?
      if entry = note.attached.files.find { |e| e.filename == filename }
        return entry.content_hash
      end
      note.attached.linked.each do |e|
        hint = conn.query_one?("SELECT name_hint FROM files WHERE content_hash = :h",
          e.content_hash, as: String)
        return e.content_hash if hint == filename
      end
      nil
    end

    # An attachment conflict's `block_stable_id`: one key per note and
    # filename, so two rows on one note stay apart under the queue's
    # one-row-per-key index.
    def self.attachment_key(note_sid : String, filename : String) : String
      Digest::SHA256.hexdigest("attachment\0#{note_sid}\0#{filename}")[0, 32]
    end

    ATTACHMENT_SIZE_UNITS = {"KB", "MB", "GB"}

    # The count line's size, as the wireframe drew it: "12 MB" (Paul,
    # 2026-11-04), where the UI footer prints "12.0 MB". Bytes under
    # 1 KB. Above that, the largest unit reached, to one decimal under 10
    # and whole from 10, with a ".0" dropped. A size that rounds to 1024
    # of a unit moves up one.
    def self.attachment_size(bytes : Int64) : String
      return "#{bytes} B" if bytes < 1024
      value = attachment_size_round(bytes / 1024.0)
      unit = 0
      while value >= 1024 && unit < ATTACHMENT_SIZE_UNITS.size - 1
        value = attachment_size_round(value / 1024)
        unit += 1
      end
      text = value == value.floor ? value.to_i64.to_s : value.to_s
      "#{text} #{ATTACHMENT_SIZE_UNITS[unit]}"
    end

    private def self.attachment_size_round(value : Float64) : Float64
      value < 10 ? (value * 10).round / 10 : value.round
    end

    # An attachment by its note's stable id and its filename.
    alias SkipKey = {String, String}

    # The attachments an older drain skipped, as the latest drain on
    # `schema`'s side recorded them (`imports.skipped_attachments`). Each
    # drain records the whole set it read, so the latest
    # row is the side's current answer, whatever tree a drain later picks
    # as its base. A record that does not parse refuses the drain rather
    # than protecting nothing (burl-coordinator's ruling, 2026-11-04):
    # read as empty, it would let the next drain delete what it named.
    #
    # `theirs` says whose record it is, for the refusal: the notebook
    # being drained, read attached as `theirs` or through its own
    # connection as `main`, or this one.
    def self.recorded_skips(conn : DB::Connection, schema : String, current : String,
                            theirs : Bool = schema != "main") : Array(SkipKey)
      row = conn.query_one?(<<-SQL, current, as: {String, String?})
        SELECT import_id, skipped_attachments FROM #{schema}.imports
         WHERE carried_attachments = 1 AND import_id != :current
         ORDER BY rowid DESC LIMIT 1
        SQL
      return [] of SkipKey unless row && (value = row[1])
      parse_skips(value) || raise Refused.new(
        "import #{row[0]} in #{theirs ? "the notebook being drained" : "this notebook"} records " \
        "skipped_attachments #{value.inspect}, which is not a list of [note, filename] " \
        "pairs. Nothing was written. Correct or clear that value, then drain again.")
    end

    private def self.parse_skips(value : String) : Array(SkipKey)?
      Array(SkipKey).from_json(value)
    rescue JSON::ParseException | TypeCastError
      nil
    end

    # The drains before ADR-0055 on `schema`'s side that have not been
    # settled: no record, because they recorded nothing, each with the
    # tree it consumed.
    def self.unsettled_old_drains(conn : DB::Connection, schema : String,
                                  current : String) : Array({String, String})
      conn.query_all(<<-SQL, current, as: {String, Bytes}).map { |id, root| {id, Merkle.hex(root)} }
        SELECT import_id, theirs_root FROM #{schema}.imports
         WHERE carried_attachments = 0 AND skipped_attachments IS NULL AND import_id != :current
        SQL
    end

    # What an old drain skipped, read off the trees: what the tree it
    # consumed lists and the side that drained (`rows`, at `side_root`)
    # lacks now. Diffed rather than walked, so only notes whose
    # attachments differ are read. Nil when that tree is no longer held.
    # A superset only where that side deleted such an attachment itself
    # since, which is then kept where the other side has it.
    def self.skipped_by(store : Merkle, consumed : String, side_root : String,
                        rows : Hash(String, Array(AttachmentRow))) : Array(SkipKey)?
      return nil unless store.object(consumed)
      out = [] of SkipKey
      Merkle::Diff.between_roots(store, consumed, store, side_root).each do |change|
        listed = change.base || next
        next if change.kind.removed? || !change.fields.includes?("attachments")
        side = rows[change.stable_id]? || [] of AttachmentRow
        base_attachments(listed, side).each do |b|
          out << {change.stable_id, b.filename} if side.none? { |r| r.match_key == b.match_key }
        end
      end
      out
    end

    # Where a drain's arriving attachment bytes come from. A drain from a
    # copy file reads them out of theirs' attached scratch (`TheirsFile`).
    # A drain from objects reads them from what the sender sent beside its
    # objects. Either way they are copied in inside the apply's window.
    abstract class AttachmentBytes
      # Theirs' `sqlar` row for `t`, inserted under `note_id`.
      abstract def copy_sqlar(conn : DB::Connection, note_id : Int64, t : AttachmentRow) : Nil

      # Theirs' shortcut `t`, inserted under `note_id` and naming `origin`.
      abstract def copy_shortcut(conn : DB::Connection, note_id : Int64, origin : String?, t : AttachmentRow) : Nil

      # Theirs' `files` row for `t` and its chunks, inserted; the new id.
      abstract def copy_file(conn : DB::Connection, t : AttachmentRow) : Int64

      # Theirs' `sqlar` bytes for `t`, decoded.
      abstract def sqlar_bytes(conn : DB::Connection, t : AttachmentRow) : Bytes

      # Gives the existing `files` row `file_id`, an absent handle, the
      # bytes of `t` when this source has them. A file drain leaves the
      # handle as it is.
      def fill(conn : DB::Connection, file_id : Int64, t : AttachmentRow) : Nil
      end
    end

    # The bytes in theirs' scratch, attached as `theirs`, by theirs' own
    # row ids (`AttachmentRow#key`).
    class TheirsFile < AttachmentBytes
      def copy_sqlar(conn : DB::Connection, note_id : Int64, t : AttachmentRow) : Nil
        # Copied row to row out of the attached scratch, so the bytes
        # never pass through this process.
        conn.exec(<<-SQL, note_id, note_id, t.key)
          INSERT INTO sqlar (name, note_id, filename, mime_type, mode, mtime, sz, data, content_hash)
          SELECT 'notes/' || :id || '/' || filename, :note_id, filename, mime_type, mode, mtime,
                 sz, data, content_hash
            FROM theirs.sqlar WHERE name = :name
          SQL
      end

      def copy_shortcut(conn : DB::Connection, note_id : Int64, origin : String?, t : AttachmentRow) : Nil
        conn.exec(<<-SQL, note_id, origin, t.key.to_i64)
          INSERT INTO shortcuts (note_id, filename, external_path, origin)
          SELECT :note_id, filename, external_path, :origin FROM theirs.shortcuts WHERE id = :id
          SQL
      end

      def copy_file(conn : DB::Connection, t : AttachmentRow) : Int64
        id = conn.scalar(<<-SQL, t.key.to_i64).as(Int64)
          INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
          SELECT content_hash, name_hint, mime, size_raw, size_stored, codec
            FROM theirs.files WHERE id = :id
          RETURNING id
          SQL
        conn.exec(<<-SQL, id, t.key.to_i64)
          INSERT INTO file_chunks (file_id, seq, data, size_raw)
          SELECT :file_id, seq, data, size_raw FROM theirs.file_chunks WHERE file_id = :id
          SQL
        id
      end

      def sqlar_bytes(conn : DB::Connection, t : AttachmentRow) : Bytes
        data, sz = conn.query_one("SELECT data, sz FROM theirs.sqlar WHERE name = :name",
          t.key, as: {Bytes, Int64})
        data.size == sz ? data : Attachments.inflate(data)
      end
    end

    # The bytes in theirs' scratch, read through the copy's own open
    # `Database` (plan 2184 STORE-1), by theirs' own row ids
    # (`AttachmentRow#key`): `TheirsFile`'s copies, each row read on the
    # copy's connection and written on home's, its values as stored. A
    # file's chunks are copied one at a time.
    class TheirsStore < AttachmentBytes
      def initialize(@theirs : Database)
      end

      def copy_sqlar(conn : DB::Connection, note_id : Int64, t : AttachmentRow) : Nil
        row = stored_row("SELECT filename, mime_type, mode, mtime, sz, data, content_hash FROM sqlar WHERE name = ?", t.key)
        conn.exec(<<-SQL, args: ["notes/#{note_id}/#{row[0]}", note_id] + row)
          INSERT INTO sqlar (name, note_id, filename, mime_type, mode, mtime, sz, data, content_hash)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
          SQL
      end

      def copy_shortcut(conn : DB::Connection, note_id : Int64, origin : String?, t : AttachmentRow) : Nil
        row = stored_row("SELECT filename, external_path FROM shortcuts WHERE id = ?", t.key.to_i64)
        conn.exec "INSERT INTO shortcuts (note_id, filename, external_path, origin) VALUES (?, ?, ?, ?)",
          args: [note_id.as(DB::Any)] + row + [origin.as(DB::Any)]
      end

      def copy_file(conn : DB::Connection, t : AttachmentRow) : Int64
        row = stored_row("SELECT content_hash, name_hint, mime, size_raw, size_stored, codec FROM files WHERE id = ?", t.key.to_i64)
        id = conn.scalar(<<-SQL, args: row).as(Int64)
          INSERT INTO files (content_hash, name_hint, mime, size_raw, size_stored, codec)
          VALUES (?, ?, ?, ?, ?, ?) RETURNING id
          SQL
        @theirs.db.query("SELECT seq, data, size_raw FROM file_chunks WHERE file_id = ? ORDER BY seq", t.key.to_i64) do |rs|
          rs.each do
            seq, data, size = rs.read, rs.read, rs.read
            conn.exec "INSERT INTO file_chunks (file_id, seq, data, size_raw) VALUES (?, ?, ?, ?)",
              args: [id.as(DB::Any), seq.as(DB::Any), data.as(DB::Any), size.as(DB::Any)]
          end
        end
        id
      end

      def sqlar_bytes(conn : DB::Connection, t : AttachmentRow) : Bytes
        data, sz = @theirs.db.query_one("SELECT data, sz FROM sqlar WHERE name = ?", t.key, as: {Bytes, Int64})
        data.size == sz ? data : Attachments.inflate(data)
      end

      # One row of the copy's, every column as stored.
      private def stored_row(sql : String, key : DB::Any) : Array(DB::Any)
        @theirs.db.query_one(sql, key) do |rs|
          Array(DB::Any).new(rs.column_count) { rs.read.as(DB::Any) }
        end
      end
    end

    private class Pass
      # What this drain did to attachments, for the preview's count line
      # (ruling 5): every attachment added, replaced, removed or linked, and
      # the bytes that arrive. A queued row is not one: it is in the
      # conflict count, as every other conflict is (Paul, 2026-11-04,
      # "Only what it changes").
      getter attachment_count = 0
      getter attachment_bytes = 0_i64

      # Set by the caller after planning.
      property attachment_origin : String? = nil

      # Where arriving bytes come from; set by the caller from `Prepared`.
      property byte_source : AttachmentBytes = TheirsFile.new

      # The attachments, by note stable id and filename, an older drain
      # skipped. Only these are kept from moving by their absence on one
      # side (answer 3; Paul, 2026-11-04, "Narrow it"), whether or not the
      # base lists them (Paul, "Keep it out"); every other attachment syncs.
      property kept_skipped = Set(SkipKey).new

      # The protected attachments after this drain, which the caller
      # records on its import for the next drain: all of them, for good
      # (Paul, 2026-11-05, "Always ask, never replace"). No drain can tell
      # that every notebook agrees. Both sides lacking it let a third
      # notebook's only copy be deleted (the review's F5), and both holding
      # the same bytes let a third notebook's other bytes be replaced
      # (burl-support's S1).
      getter skipped = [] of SkipKey

      @attachment_notes = {} of String => {Merkle::NoteObject?, Merkle::NoteObject?}

      private def plan_attachments(sid : String, base_obj : Merkle::NoteObject?,
                                   theirs_obj : Merkle::NoteObject?) : Nil
        @attachment_notes[sid] = {base_obj, theirs_obj}
      end

      # Run inside the apply's window, with theirs' scratch attached as
      # `theirs`, which is where every byte that arrives is copied from.
      private def write_attachments : Nil
        @attachment_notes.each do |sid, (base_obj, theirs_obj)|
          next if @delete_set.includes?(sid)
          note_id = @ids[sid]? || next
          mine = Import.attachment_rows(@conn, "main", sid)[sid]? || [] of AttachmentRow
          theirs = @source.attachments[sid]? || [] of AttachmentRow
          mine, theirs = rename_large_files(sid, mine, theirs, base_obj, theirs_obj)
          base = base_obj ? Import.base_attachments(base_obj, mine + theirs) : [] of AttachmentRow
          (base + mine + theirs).map(&.match_key).uniq!.each do |key|
            b = base.find { |r| r.match_key == key }
            m = mine.find { |r| r.match_key == key }
            t = theirs.find { |r| r.match_key == key }
            merge_attachment(sid, note_id, key[0], b, m, t, base_obj, theirs_obj)
          end
        end
        @skipped = @kept_skipped.to_a.sort!
      end

      # A large file whose name differs between the two sides (ADR-0056).
      # Its name is one `files.name_hint` every holding note shares, so a
      # rename cannot be matched by filename within one note: the delete and
      # the add would reuse the shared row and keep home's name. Paired here
      # by digest instead, before the filename match:
      #
      # - the base names it as mine does, so theirs renamed it: the name is
      #   set on the shared row, which renames it for every note holding it,
      #   and theirs' row is read under the new name;
      # - the base names it as theirs does, so mine renamed it: mine stands;
      # - otherwise, neither or both renamed it, or the base has no name (a
      #   base from before ADR-0056, or the same bytes attached under two
      #   names in two copies, Paul's N1): mine stands and the pair is queued
      #   as an attachment conflict, so nothing is dropped silently. Settling
      #   it once, everywhere, is NH-2.
      #
      # Returns both sides' rows with every settled pair under one name.
      private def rename_large_files(sid : String, mine : Array(AttachmentRow), theirs : Array(AttachmentRow),
                                     base_obj : Merkle::NoteObject?,
                                     theirs_obj : Merkle::NoteObject?) : {Array(AttachmentRow), Array(AttachmentRow)}
        renamed = {} of String => String
        queued = Set(String).new
        mine.each do |m|
          next unless m.kind.chunked? && (digest = m.digest)
          t = theirs.find { |r| r.kind.chunked? && r.digest == digest } || next
          next if t.filename == m.filename || renamed.has_key?(digest) || queued.includes?(digest)
          base_name = base_obj.try(&.attached.linked.find { |e| e.content_hash == digest }).try(&.name)
          if base_name == m.filename && rename_reaches_every_holder?(digest, t.filename)
            @conn.exec "UPDATE files SET name_hint = :name WHERE content_hash = :digest", t.filename, digest
            @attachment_count += 1
            renamed[digest] = t.filename
          elsif base_name == t.filename
            renamed[digest] = m.filename
          else
            queue_attachment(sid, m.filename, m, t, base_obj, theirs_obj,
              "#{m.filename} here is #{t.filename} in the copy, the same file; choosing which name " \
              "it keeps is asked when you settle it") if theirs_obj
            queued << digest
          end
        end
        settle = ->(rows : Array(AttachmentRow)) do
          rows.compact_map do |r|
            digest = r.digest
            next r unless r.kind.chunked? && digest
            next nil if queued.includes?(digest)
            name = renamed[digest]?
            name ? r.copy_with(filename: name) : r
          end
        end
        {settle.call(mine), settle.call(theirs)}
      end

      # Whether theirs' rename of a large file to `new` can be
      # applied to the one shared name (burl-support's NH1, NH2). Every
      # home note holding the file must be one theirs also holds under
      # `new`: theirs' rename rewrote the links in those notes, and those
      # bodies drain, while a home-only holder's links would be left naming
      # the old name. And no holder may already have another attachment named
      # `new`, in any tier, since a note's attachments are named apart.
      # Otherwise the pair is queued and mine's name stands.
      private def rename_reaches_every_holder?(digest : String, new : String) : Bool
        holders = @conn.query_all(<<-SQL, digest, as: String)
          SELECT DISTINCT n.stable_id FROM note_files nf
            JOIN files f ON f.id = nf.file_id JOIN notes n ON n.id = nf.note_id
           WHERE f.content_hash = :digest
          SQL
        holders.all? do |holder|
          theirs = @source.attachments[holder]? || [] of AttachmentRow
          next false unless theirs.any? { |r| r.kind.chunked? && r.digest == digest && r.filename == new }
          mine = Import.attachment_rows(@conn, "main", holder)[holder]? || [] of AttachmentRow
          mine.none? { |r| r.filename == new && !(r.kind.chunked? && r.digest == digest) }
        end
      end

      # Whether an older drain skipped this attachment. A tree names a
      # chunked file by its digest alone, so the side that lacked one could
      # record it only as "\0<digest>" (`.skipped_by`), which no filename
      # matches (burl-support's K11). Any row here holding those bytes names
      # it, and the name is then kept, so the record holds it by name from
      # this drain on, whatever bytes later sit under it.
      private def skipped?(sid : String, filename : String, *rows : AttachmentRow?) : Bool
        return true if @kept_skipped.includes?({sid, filename})
        return false unless rows.any? { |r| r.try(&.digest).try { |d| @kept_skipped.includes?({sid, "\0#{d}"}) } }
        @kept_skipped << {sid, filename}
        true
      end

      private def merge_attachment(sid : String, note_id : Int64, filename : String,
                                   b : AttachmentRow?, m : AttachmentRow?, t : AttachmentRow?,
                                   base_obj : Merkle::NoteObject?,
                                   theirs_obj : Merkle::NoteObject?) : Nil
        skipped = skipped?(sid, filename, b, m, t)
        # Both sides made the same change.
        return if AttachmentRow.same?(t, m)
        # One an older drain skipped, on one side only: neither side's
        # absence is a deletion (answer 3), and it does not arrive either,
        # even from a base that never listed it (Paul, "Keep it out").
        # Only those; any other attachment moves (Paul, "Narrow it").
        return if m.nil? != t.nil? && skipped
        # One an older drain skipped, with different bytes on both sides:
        # the side that lacked it never held the base's bytes, so its own
        # are not a change from them but a second file under the same
        # name. Mine stays and theirs is queued, whichever side the base
        # agrees with (the review's U5; Paul, 2026-11-05, "Queue a
        # conflict", then "Always ask, never replace").
        return queue_attachment(sid, filename, m, t, base_obj, theirs_obj) if m && t && skipped
        # Theirs did not change it.
        return if AttachmentRow.same?(t, b)
        if t.nil?
          # Ruling 2: theirs deleted it. Delete if home left it alone;
          # otherwise home's change stands and nothing queues (answer 4).
          remove_attachment(note_id, m.not_nil!) if m && AttachmentRow.same?(m, b)
        elsif m.nil?
          # Theirs added it, or changed one home deleted, which brings it
          # back as an edit beats a deletion for notes (reading 1).
          add_attachment(note_id, t)
        elsif AttachmentRow.same?(m, b) && (t.present || t.kind.shortcut?)
          remove_attachment(note_id, m, counted: false)
          add_attachment(note_id, t)
        else
          # Ruling 1, both changed the bytes under one name; or ruling 4, a
          # light copy changed them to bytes it does not carry, which can
          # never overwrite home's (answer 5). Mine stays, theirs is parked.
          queue_attachment(sid, filename, m, t, base_obj, theirs_obj)
        end
      end

      private def queue_attachment(sid : String, filename : String, m : AttachmentRow,
                                   t : AttachmentRow, base_obj : Merkle::NoteObject?,
                                   theirs_obj : Merkle::NoteObject?, preview : String? = nil) : Nil
        return if asked_before?(sid, filename, m, t)
        park_attachment(t)
        mine_obj = @mine_by_sid[sid]?.try(&.other) || base_obj
        queue(sid, Import.attachment_key(sid, filename), base_obj.try(&.hash),
          mine_obj.try(&.hash), theirs_obj.not_nil!.hash, preview || filename,
          kind: "attachment", attachment: filename)
      end

      # This notebook already queued these two files under this name,
      # answered or not, whichever side each is on now: the person's
      # choice stands and is not asked again (Paul, 2026-11-05, "Always
      # ask, never replace"; burl-support's S2, where an answered row came
      # back on every drain). A row's two digests are read off the note
      # objects it names: mine's is home's tree at that drain, or the base
      # when home had not changed the note, which then lists the same bytes.
      private def asked_before?(sid : String, filename : String,
                                m : AttachmentRow, t : AttachmentRow) : Bool
        pair = [m.digest, t.digest].sort_by!(&.to_s)
        rows = @conn.query_all(<<-SQL, sid, filename, as: {Bytes?, Bytes})
          SELECT mine_hash, theirs_hash FROM main.merge_conflicts
           WHERE kind = 'attachment' AND note_stable_id = :sid AND attachment = :filename
          SQL
        rows.any? do |mine_hash, theirs_hash|
          asked = [mine_hash, theirs_hash].map do |hash|
            hash.try { |h| @store.note_object?(Merkle.hex(h)) }.try { |obj| Import.object_digest(@conn, obj, filename) }
          end
          asked.sort_by!(&.to_s) == pair
        end
      end

      private def remove_attachment(note_id : Int64, m : AttachmentRow, counted : Bool = true) : Nil
        case m.kind
        in .sqlar?
          @conn.exec "DELETE FROM sqlar WHERE name = :name", m.key
        in .chunked?
          @conn.exec "DELETE FROM note_files WHERE note_id = :n AND file_id = :f AND role = :r",
            note_id, m.key.to_i64, m.role
        in .shortcut?
          @conn.exec "DELETE FROM shortcuts WHERE id = :id", m.key.to_i64
        end
        @attachment_count += 1 if counted
      end

      private def add_attachment(note_id : Int64, t : AttachmentRow) : Nil
        @attachment_count += 1
        case t.kind
        in .sqlar?
          @byte_source.copy_sqlar(@conn, note_id, t)
          @attachment_bytes += t.size
        in .chunked?
          file_id = import_file(t)
          @conn.exec "INSERT OR IGNORE INTO note_files (note_id, file_id, role) VALUES (:n, :f, :r)",
            note_id, file_id, t.role
        in .shortcut?
          # Ruling 3: the path, and the machine it points into. No bytes.
          @byte_source.copy_shortcut(@conn, note_id, @attachment_origin, t)
        end
      end

      # Theirs' `files` row here, by digest: home's own when it already
      # holds those bytes, otherwise copied with its chunks. A light copy's
      # handle copies with none, so it arrives absent and a rehydrate can
      # fill it later (ADR-0038).
      private def import_file(t : AttachmentRow, counted : Bool = true) : Int64
        if id = @conn.query_one?("SELECT id FROM files WHERE content_hash = :h", t.digest, as: Int64)
          @byte_source.fill(@conn, id, t) if t.present
          return id
        end
        id = @byte_source.copy_file(@conn, t)
        @attachment_bytes += t.size if counted && t.present
        id
      end

      # Theirs' bytes for a conflict, kept in `files` under their digest
      # with no `note_files` row, so they outlive the scratch. An `sqlar`
      # row has to be decoded to be chunked, which is the one place a
      # drain holds an attachment in memory.
      private def park_attachment(t : AttachmentRow) : Nil
        if t.kind.chunked?
          import_file(t, counted: false)
          return
        end
        Attachments.store_file(@conn, t.filename, @byte_source.sqlar_bytes(@conn, t), t.mime)
      end
    end
  end
end
