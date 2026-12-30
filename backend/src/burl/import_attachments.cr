require "./import_fill"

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
      Attachments.each_name(source) do |id, title, name|
        begin
          Attachments.check_filename!(name)
        rescue Attachments::Refused
          bad << "note #{title.inspect} (id #{id} in the copy) has an attachment named #{name.inspect}"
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
      Attachments.each_embedded(source) do |id, title, name, sz, data, declared|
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
      Attachments.each_stored_file(source) do |file_id, name, declared, size_raw, codec, title|
        problem = forged_file_problem(source, file_id, declared, size_raw, codec)
        bad << "#{title ? "note #{title.inspect}, " : ""}attachment #{name.inspect} (file #{file_id} in the copy): #{problem}" if problem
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
      Attachments.each_chunk_data(source, file_id) do |data|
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
      Attachments.drain_rows(conn, schema, note_sid).each do |(sid, kind, filename, digest, size, mime, present, role, path, key)|
        out[sid] << AttachmentRow.new(
          kind: Attachment::Kind.from_sql(kind), filename: filename,
          digest: digest, size: size, mime: mime,
          present: present, role: role,
          external_path: path, key: key)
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
    # under that name. A chunked entry carries its note's own name
    # (ADR-0056, and per note since v44); one written before names were
    # hashed has none, and borrows its `files` row's name here.
    def self.object_digest(conn, note : Merkle::NoteObject, filename : String) : String?
      if entry = note.attached.files.find { |e| e.filename == filename }
        return entry.content_hash
      end
      note.attached.linked.each do |e|
        name = e.name || Attachments.name_hint_for(conn, e.content_hash)
        return e.content_hash if name == filename
      end
      nil
    end

    # Every digest `note` gives `filename`: one, unless an older burl left
    # the note with two files of that name.
    def self.object_digests(conn, note : Merkle::NoteObject, filename : String) : Array(String)
      found = note.attached.files.select { |e| e.filename == filename }.map(&.content_hash)
      note.attached.linked.each do |e|
        found << e.content_hash if (e.name || Attachments.name_hint_for(conn, e.content_hash)) == filename
      end
      found
    end

    # Which of mine's files of one name a question shows, and "take theirs"
    # replaces: one whose bytes are here, one theirs does not hold, then by
    # digest, so the drain, the card and the answer pick the same.
    def self.shown_mine(rows : Array(AttachmentRow), theirs : Enumerable(String)) : AttachmentRow
      rows.min_by { |r| {r.present ? 0 : 1, theirs.includes?(r.digest) ? 1 : 0, r.digest.to_s} }
    end

    # Which of theirs' files of one name is asked about: one whose bytes
    # came, then by digest.
    def self.offered_of(rows : Array(AttachmentRow)) : AttachmentRow
      rows.min_by { |r| {r.present ? 0 : 1, r.digest.to_s} }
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
    # being drained, read through its own connection, or this one. Both
    # are `main` on their own connection, so the schema cannot say.
    def self.recorded_skips(conn : DB::Connection, schema : String, current : String,
                            theirs : Bool = false) : Array(SkipKey)
      row = Drains.latest_skips(conn, schema, current)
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
      Drains.unsettled_old(conn, schema, current)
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
    # copy file reads them out of the copy, open as its own `Database`
    # (`TheirsStore`).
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
      # bytes of `t` when this source has them.
      def fill(conn : DB::Connection, file_id : Int64, t : AttachmentRow) : Nil
      end

      # The `files` rows on `conn` with no chunks whose bytes this source
      # holds, whether or not the drain moves an attachment that names
      # them. A drain from objects names none: it holds only what home
      # asked it for.
      def fillable(conn : DB::Connection) : Array({Int64, String})
        [] of {Int64, String}
      end

      # Fills each of `#fillable`, on the caller's write window. Returns how
      # many, and their bytes.
      def fill_empty(conn : DB::Connection) : {Int32, Int64}
        {0, 0_i64}
      end
    end

    # The bytes in theirs' scratch, read through the copy's own open
    # `Database` (plan 2184 STORE-1), by theirs' own row ids
    # (`AttachmentRow#key`): each row read on the copy's connection and
    # written on home's, its values as stored. A file's chunks are copied
    # one at a time, so the file is never held whole.
    class TheirsStore < AttachmentBytes
      def initialize(@theirs : Database)
      end

      def copy_sqlar(conn : DB::Connection, note_id : Int64, t : AttachmentRow) : Nil
        Attachments.copy_sqlar!(@theirs.db, conn, t.key, note_id)
      end

      def copy_shortcut(conn : DB::Connection, note_id : Int64, origin : String?, t : AttachmentRow) : Nil
        filename, path = Attachments.shortcut_at(@theirs.db, t.key.to_i64)
        Attachments.insert_shortcut!(conn, note_id, filename, path, origin)
      end

      def copy_file(conn : DB::Connection, t : AttachmentRow) : Int64
        Attachments.copy_file!(@theirs.db, conn, t.key.to_i64)
      end

      def sqlar_bytes(conn : DB::Connection, t : AttachmentRow) : Bytes
        data, sz = Attachments.sqlar_data(@theirs.db, t.key)
        data.size == sz ? data : Attachments.inflate(data)
      end

      # The copy's rows were held to their bytes before this
      # (`.refuse_forged_attachment_bytes!`).
      def fill(conn : DB::Connection, file_id : Int64, t : AttachmentRow) : Nil
        return if Attachments.chunks?(conn, file_id)
        t.digest.try { |digest| Attachments.fill_from!(@theirs.db, conn, file_id, digest) }
      end

      def fillable(conn : DB::Connection) : Array({Int64, String})
        empty = Attachments.empty_files(conn)
        return empty if empty.empty?
        held = Attachments.held_digests(@theirs.db)
        empty.select { |(_, digest)| held.includes?(digest) }
      end

      def fill_empty(conn : DB::Connection) : {Int32, Int64}
        count, total = 0, 0_i64
        fillable(conn).each do |(file_id, digest)|
          size = Attachments.fill_from!(@theirs.db, conn, file_id, digest) || next
          count += 1
          total += size
        end
        {count, total}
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
      property! byte_source : AttachmentBytes

      # The attachments, by note stable id and filename, an older drain
      # skipped. Only these are never deleted by their absence on one side
      # (answer 3; Paul, 2026-11-04, "Narrow it"), and the side that lacks
      # one receives it, whatever the base lists (Paul, 2026-12-09, which
      # replaced "Keep it out"). Every other attachment syncs by the base.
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

      @empty_before = [] of EmptyHeld

      # The tree both sides had, which says what names a filled file showed.
      property! fill_base : String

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
            bs = base.select { |r| r.match_key == key }
            ms = mine.select { |r| r.match_key == key }
            ts = theirs.select { |r| r.match_key == key }
            # rule:twoofaname
            if !key[1] && {bs.size, ms.size, ts.size}.any?(&.> 1)
              merge_same_name(sid, note_id, key[0], bs, ms, ts, base_obj, theirs_obj)
            else
              merge_attachment(sid, note_id, key[0], bs.first?, ms.first?, ts.first?, base_obj, theirs_obj)
            end
          end
        end
        bring_skipped
        @skipped = @kept_skipped.to_a.sort!
      end

      # The bytes that arrived for records this notebook holds empty, on
      # notes whose attachments did not change too. Without this the copy,
      # once deleted, may have held the only ones.
      private def fill_empty_records : Nil
        count, total = Import.fill_and_name(@conn, @source.attachments, byte_source, @store, fill_base, @empty_before)
        @attachment_count += count
        @attachment_bytes += total
      end

      # The skipped attachments theirs holds and mine lacks, on the notes
      # the plan did not reach. The plan reaches a note only where theirs
      # changed its attachments since the base, and a notebook kept out
      # of them before 2026-12-09 holds a base that already lists them:
      # without this they would arrive only when home next touched the
      # note, which for an archived one is never (SYNCREFETCH, plan 280:
      # the Mac lacked 547 such files, on 39 live and 39 archived notes,
      # and fetched them again on every pull). Only skipped keys move
      # here, and only towards mine.
      private def bring_skipped : Nil
        @kept_skipped.map(&.[0]).uniq!.each do |sid|
          next if @attachment_notes.has_key?(sid) || @delete_set.includes?(sid)
          note_id = @ids[sid]? || next
          theirs = @source.attachments[sid]? || next
          mine = Import.attachment_rows(@conn, "main", sid)[sid]? || [] of AttachmentRow
          theirs.each do |t|
            next if t.kind.shortcut? || mine.any? { |m| m.match_key == t.match_key }
            # A large file is one row per digest with one name (ADR-0056),
            # so the note already holds these bytes under its own name.
            # Linking them again writes nothing but counts as a change.
            next if t.kind.chunked? && mine.any? { |m| m.kind.chunked? && m.digest == t.digest }
            add_attachment(note_id, t) if skipped?(sid, t.filename, t) # rule:bringskipped
          end
        end
      end

      # A large file whose name differs between the two sides (ADR-0056).
      # A rename cannot be matched by filename within one note: the delete
      # and the add name one `note_files` key, `(note_id, file_id, role)`,
      # so the add is ignored and the delete unlinks the file. Paired here
      # by digest instead, before the filename match:
      #
      # - the base names it as mine does, so theirs renamed it: the name is
      #   set on every note showing the bytes under mine's name (Paul's
      #   S1-2, "Rename it everywhere"; each note's own row since v44,
      #   #418-b), and theirs' row is read under the new name;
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
          if base_name == m.filename && rename_reaches_every_holder?(digest, m.filename, t.filename)
            Attachments.rename_everywhere!(@conn, digest, m.filename, t.filename)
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

      # Whether theirs' rename of a large file from `old` to `new` can be
      # applied everywhere (burl-support's NH1, NH2). Every home note
      # showing the file as `old` must be one theirs also holds under
      # `new`: theirs' rename rewrote the links in those notes, and those
      # bodies drain, while a home-only holder's links would be left naming
      # the old name. And no holder may already have another attachment named
      # `new`, in any tier, since a note's attachments are named apart.
      # Otherwise the pair is queued and mine's name stands.
      private def rename_reaches_every_holder?(digest : String, old : String, new : String) : Bool
        holders = Attachments.file_holders(@conn, digest, old)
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

      # Whether to keep a small name the base has and theirs lacks, since
      # theirs may never have shown it. A copy without attachments holds one
      # name per contents on a note: the large way's where the note has one,
      # whatever the names' order, else the first in byte order (`Strip`).
      # Filled other than by a merge, it keeps that shape. So a name comes
      # back where the two cannot be told apart. Each clause keeps; none
      # removes.
      private def never_held?(sid : String, row : AttachmentRow, base_obj : Merkle::NoteObject?) : Bool
        base = base_obj.try(&.attached) || return false
        return false unless base.files.any? { |f| f.filename == row.filename && f.content_hash == row.digest }
        same = (@source.attachments[sid]? || [] of AttachmentRow).select { |r| r.digest == row.digest }
        earlier = base.files.any? { |f| f.content_hash == row.digest && f.filename < row.filename }
        hidden = earlier || base.linked.any? { |l| l.content_hash == row.digest }
        # Theirs shows these contents the large way here.
        return true if hidden && same.any?(&.kind.chunked?) # rule:neverheldlarge
        # Theirs shows one of the base's small names the small way, so it has
        # its own view of them: what it lacks it removed.
        return false if same.any? { |r| r.kind.sqlar? && base.files.any? { |f| f.filename == r.filename && f.content_hash == r.digest } } # rule:showssmall
        (earlier && Import.holds_small_large?(@source.attachments)) ||                                                                    # rule:neverheldearlier
          (hidden && Import.names_only?(@source.attachments))                                                                             # rule:neverheldempty
      end

      private def merge_attachment(sid : String, note_id : Int64, filename : String,
                                   b : AttachmentRow?, m : AttachmentRow?, t : AttachmentRow?,
                                   base_obj : Merkle::NoteObject?,
                                   theirs_obj : Merkle::NoteObject?) : Nil
        skipped = skipped?(sid, filename, b, m, t)
        # Both sides made the same change.
        return if AttachmentRow.same?(t, m)
        # One an older drain skipped, on one side only: neither side's
        # absence is a deletion (answer 3), so it is never deleted from
        # mine. Theirs' arrives when mine lacks it, whatever the base
        # lists (Paul, 2026-12-09, overruling "Keep it out": "yes, they
        # arrive on the next pull; deletion stays blocked and different
        # bytes still wait for me"). Only those; any other attachment
        # moves by the base (Paul, "Narrow it").
        if m.nil? != t.nil? && skipped
          add_attachment(note_id, t) if t # rule:skiparrives
          return
        end
        # One an older drain skipped, with different bytes on both sides:
        # the side that lacked it never held the base's bytes, so its own
        # are not a change from them but a second file under the same
        # name. Mine stays and theirs is queued, whichever side the base
        # agrees with (the review's U5; Paul, 2026-11-05, "Queue a
        # conflict", then "Always ask, never replace").
        return queue_attachment(sid, filename, m, t, base_obj, theirs_obj) if m && t && skipped
        # Theirs did not change it.
        return if AttachmentRow.same?(t, b)
        # A name theirs could never hold is not one it removed.
        return if t.nil? && b && never_held?(sid, b, base_obj) # rule:neverheld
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

      # A name with more than one file on some side, as an older burl could
      # leave it. Compared by the files' digests and never by which row
      # comes first, and no file is taken for a new version of another:
      #
      # - of those theirs holds that mine and the base lack, one is asked
      #   about, its bytes preferred over a name alone; the others are listed
      #   beside mine, so none is left out unsaid;
      # - one the base and mine hold and theirs no longer does is removed
      #   when theirs brings nothing new, but where mine holds two only if
      #   its contents are not here: theirs still having the name says
      #   nothing about who is right, and they may be the last;
      # - where removing it would leave mine without the name while theirs has
      #   it, each side having let a different file go, theirs is asked about.
      private def merge_same_name(sid : String, note_id : Int64, filename : String,
                                  bs : Array(AttachmentRow), ms : Array(AttachmentRow),
                                  ts : Array(AttachmentRow), base_obj : Merkle::NoteObject?,
                                  theirs_obj : Merkle::NoteObject?) : Nil
        skipped = (ms + ts).count { |r| skipped?(sid, filename, r) } > 0
        # One an older drain skipped: mine never held the shared ones, so
        # nothing is read from them (`rule:skiparrives`).
        base = skipped ? Set(String).new : bs.compact_map(&.digest).to_set
        mine = ms.compact_map(&.digest).to_set
        theirs = ts.compact_map(&.digest).to_set
        fresh = ts.reject { |r| r.digest.try { |d| mine.includes?(d) || base.includes?(d) } }
        if ms.empty?
          fresh.each { |r| list_attachment(note_id, r) }
          return
        end
        if fresh.empty?
          gone = ms.select { |r| r.digest.try { |d| base.includes?(d) && !theirs.includes?(d) } }
          if gone.size == ms.size && !ts.empty?
            kept = Import.offered_of(ts)
            queue_attachment(sid, filename, Import.shown_mine(ms, theirs), kept, base_obj, theirs_obj)
            return
          end
          gone.reject!(&.present) if ms.size > 1 && !ts.empty?
          gone.each { |r| remove_attachment(note_id, r) }
          return
        end
        offered = Import.offered_of(fresh)
        fresh.each { |r| list_attachment(note_id, r) unless r.digest == offered.digest }
        queue_attachment(sid, filename, Import.shown_mine(ms, theirs), offered, base_obj, theirs_obj)
      end

      # Theirs' file added to the note under its name, whatever the note
      # already holds there: a second embedded file of one name has no row
      # to go in, so it is stored in `files`.
      private def list_attachment(note_id : Int64, t : AttachmentRow) : Nil
        return add_attachment(note_id, t) unless t.kind.sqlar? && Attachments.named?(@conn, note_id, t.filename)
        @attachment_count += 1
        @attachment_bytes += t.size
        file_id = Attachments.store_file(@conn, t.filename, byte_source.sqlar_bytes(@conn, t), t.mime)[0]
        Attachments.attach_file!(@conn, note_id, file_id, t.filename)
      end

      private def queue_attachment(sid : String, filename : String, m : AttachmentRow,
                                   t : AttachmentRow, base_obj : Merkle::NoteObject?,
                                   theirs_obj : Merkle::NoteObject?, preview : String? = nil) : Nil
        return if asked_before?(sid, filename, m, t)
        park_attachment(t)
        t.digest.try { |d| @waiting << d }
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
        Conflicts.attachment_rows(@conn, sid, filename).any? do |mine_hash, theirs_hash|
          sides = [mine_hash, theirs_hash.as(String?)].map do |hash|
            obj = hash.try { |h| @store.note_object?(h) }
            obj ? Import.object_digests(@conn, obj, filename) : [] of String
          end
          if sides.all? { |digests| digests.size <= 1 }
            next sides.map(&.first?).sort_by!(&.to_s) == pair
          end
          # More than one file of the name on a side: the two asked about
          # are one held by each side and not by the other.
          a, b = sides[0], sides[1]
          [{m.digest, t.digest}, {t.digest, m.digest}].any? do |one, other|
            !!one && !!other && a.includes?(one) && b.includes?(other) && !a.includes?(other)
          end
        end
      end

      private def remove_attachment(note_id : Int64, m : AttachmentRow, counted : Bool = true) : Nil
        case m.kind
        in .sqlar?
          Attachments.drop_sqlar!(@conn, m.key)
        in .chunked?
          Attachments.unlink_file!(@conn, note_id, m.key.to_i64, m.role)
        in .shortcut?
          Attachments.drop_shortcut!(@conn, m.key.to_i64)
        end
        @attachment_count += 1 if counted
      end

      private def add_attachment(note_id : Int64, t : AttachmentRow) : Nil
        @attachment_count += 1
        case t.kind
        in .sqlar?
          byte_source.copy_sqlar(@conn, note_id, t)
          @attachment_bytes += t.size
        in .chunked?
          file_id = import_file(t)
          Attachments.link_file!(@conn, note_id, file_id, t.role, t.filename)
        in .shortcut?
          # Ruling 3: the path, and the machine it points into. No bytes.
          byte_source.copy_shortcut(@conn, note_id, @attachment_origin, t)
        end
      end

      # Theirs' `files` row here, by digest: home's own when it already
      # holds those bytes, otherwise copied with its chunks. A light copy's
      # handle copies with none, so it arrives absent and a rehydrate can
      # fill it later (ADR-0038).
      private def import_file(t : AttachmentRow, counted : Bool = true) : Int64
        if id = Attachments.file_id_for(@conn, t.digest)
          byte_source.fill(@conn, id, t) if t.present
          return id
        end
        id = byte_source.copy_file(@conn, t)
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
        Attachments.store_file(@conn, t.filename, byte_source.sqlar_bytes(@conn, t), t.mime)
      end
    end
  end
end
