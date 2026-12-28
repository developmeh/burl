require "./sync_up"

module Burl
  # The drain from objects (plan 247, slice B; design note 1930, "Up by
  # diff"): what `.apply!` does with a copy file, done with a sender's
  # live tree that `SyncExchange.ingest_up!` has already stored here, and
  # the rows it sent beside it. Everything after the `Source` is the file
  # drain's own `.drain!`, unchanged.
  #
  # It runs none of the file's refusals or adoption checks
  # (`.source_checks!`, `.validate_file_objects!`): there is no file, and the
  # objects did not arrive by adoption. Their cover is two checks made as
  # they were stored. `Merkle#ingest!` hashes each object over its body
  # and full child list, and `SyncExchange.ingest_up!` refuses a child
  # that is not held once they are in (burl-deltaedges, 2026-11-28).
  module Import
    # Drains `up`, whose objects are already in `db`, and reports what it
    # did, as `.apply!` does for a file. `origin` names where its
    # shortcuts point, as a file's basename does. `spool` is where bytes
    # sent ahead of it wait (`SyncExchange.lacking`). `up` passes
    # `SyncExchange.validate_up!` first, whether or not its objects went
    # through `.ingest_up!`, which asks the same.
    def self.apply_objects!(db : Database, up : SyncExchange::Up, origin : String,
                            device : String = DeviceId.current, spool : String? = nil,
                            peer : String? = nil) : Result
      SyncExchange.validate_up!(db, up) # rule:upvalidate
      WriteTransaction.waiting do
        Trace::Db.span("burl.import.apply_objects", db) do |span|
          drain!(db, span, prepare_objects(db, up, device, spool, peer || Meetings::BY_CODE), device, origin)
        end
      end
    end

    # What is wrong with a note's line ordinals, or nil: each must be one
    # `SortKey` could have written (non-empty, over `SortKey::DIGITS`, not
    # ending in "0", the module's one invariant), and no two the same. The
    # merge keys new lines between theirs' (`SortKey.key_between`), which
    # raises on any of these (the third break pass on 3ac53a8a7).
    def self.ordinal_problem(keys : Enumerable(String), unique : Bool = true) : String?
      seen = Set(String).new
      keys.each do |key|
        return "an empty ordinal" if key.empty?
        unless key.each_char.all? { |c| SortKey::DIGITS.includes?(c) }
          return "the ordinal #{key.inspect}, with a character SortKey does not write"
        end
        return "the ordinal #{key.inspect}, which ends in 0" if key.ends_with?('0')
        return "the ordinal #{key.inspect} twice" if !seen.add?(key) && unique # rule:ordinalunique
      end
      nil
    end

    # `.prepare_file` for a drain from objects: the lineage, the base and the
    # `Source`, read off the tree and `up`'s rows. The lineage is the file
    # drain's: theirs' claims joined against home's own published copies,
    # kept only when home's recorded base is a root theirs names and theirs
    # is not a copy of a lineage home never published. Otherwise the base
    # is discovered from the root rows `up` sent.
    private def self.prepare_objects(db : Database, up : SyncExchange::Up, device : String,
                                     spool : String?, peer : String?) : Prepared
      store = db.merkle
      unless store.object_kind(up.root) == "root"
        raise Refused.new("the sent tree #{up.root[0, 12]}... is not in this store, so nothing was drained")
      end
      rows = up.roots.map { |r| {r.name, r.hash, r.created_at} }
      copy_id = nil.as(String?)
      discovered = nil.as(String?)
      vouched = nil.as(Vouched?)
      db.db.using_connection do |conn|
        chosen = claimed_lineage(conn, up)
        if chosen
          recorded = recorded_base(conn, chosen)
          strange = up.claims.any? do |claim|
            !Copies.known?(conn, claim.copy_id)
          end
          chosen = nil if recorded.nil? || strange || up.roots.none? { |r| r.hash == recorded }
        end
        copy_id = chosen
        unless chosen
          begin
            discovered = discover_base(conn, up.root, rows, peer, up.drains)
          rescue ex : NoCommonRoot
            # As `.file_claims`: a fork this copy did not make. Its base can
            # be read here only if the upload stored it.
            pins = up.roots.to_h { |r| {r.name, r.hash} }
            claims = up.claims.map { |c| {c.copy_id, c.fork_root} }
            vouched = vouched_base(conn, Merkle.new(conn), up.root, claims, pins, ex) # rule:objectsvouch
            copy_id = vouched.try(&.copy_id)
          end
        end
      end
      pin = vouched.try(&.tree) || copy_id.try { |id| up.roots.find { |r| r.name == "fork:#{id}" }.try(&.hash) }
      source = source_from_tree(store, up, copy_id, pin, discovered, device, !vouched.nil?)
      base =
        if tree = vouched.try(&.tree)
          tree
        elsif id = copy_id
          stamped_base(db, "the sent tree", source, id)
        else
          discovered.not_nil!
        end
      detail = source.theirs_root == base ? "import successful, no changes" : nil
      Prepared.new(source, base, detail, nil, Received.new(up, spool), peer: peer)
    end

    # The lineage of theirs' claims that home published, newest by home's
    # clock first, as `.file_claims` joins them.
    private def self.claimed_lineage(conn : DB::Connection, up : SyncExchange::Up) : String?
      found = up.claims.compact_map do |claim|
        at = Copies.claimed_at(conn, claim.copy_id)
        at.try { |time| {time, claim.copy_id} }
      end
      found.max_of?(&.itself).try(&.[1])
    end

    # Theirs' `Source` from the tree at `up.root`, which this store holds,
    # and `up`'s rows: the notes, lines, guidance and remarks a file drain
    # reads from theirs' tables are each note object's own. A line takes
    # the ordinal the sender sent for it (`up.ordinals`, for each note whose
    # object travels), and otherwise a fresh one in stored order, as a
    # checkout writes them: a note whose object home already held is one
    # theirs did not change, and the merge never compares theirs' ordinals
    # with home's (`LineOrder`). A remark's `retired_at` is outside the
    # hash and comes from `up.retired`.
    private def self.source_from_tree(store : Merkle, up : SyncExchange::Up, copy_id : String?,
                                      pin : String?, discovered : String?, device : String,
                                      vouched : Bool = false) : Source
      notes = {} of String => TheirNote
      blocks = Hash(String, Array(TheirBlock)).new { |h, k| h[k] = [] of TheirBlock }
      guidance = Hash(String, Array(TheirBlock)).new { |h, k| h[k] = [] of TheirBlock }
      annotations = Hash(String, Array(Annotations::Annotation)).new { |h, k| h[k] = [] of Annotations::Annotation }
      retired = up.retired.to_h { |r| {r.stable_id, r.retired_at} }
      sent = up.ordinals.to_h { |o| {o.stable_id, o} }
      queue = store.root_children(up.root)
      while hash = queue.pop?
        note = store.note_object(hash)
        if notes.has_key?(note.stable_id)
          raise Refused.new("the sent tree names note #{note.title.inspect} (#{note.stable_id}) twice, so nothing was drained")
        end
        sid = note.stable_id
        notes[sid] = TheirNote.new(stable_id: sid, parent_stable_id: note.parent_stable_id,
          sort_key: note.sort_key, title: note.title, format: note.format, extension: note.extension,
          icon: note.icon, rich_spans: note.rich_spans, archived: note.archived, deleted: note.deleted)
        tree_lines(store, note.blocks, sent[sid]?.try(&.lines), device).each { |line| blocks[sid] << line }
        note.guidance.try do |g|
          tree_lines(store, store.guidance_object(g).blocks, sent[sid]?.try(&.guidance), device).each { |line| guidance[sid] << line }
        end
        store.annotations_of(note).each do |a|
          annotations[sid] << Annotations::Annotation.new(stable_id: a.stable_id, note_stable_id: sid,
            line_stable_id: a.line_stable_id, author: a.author, at: a.at, line_text: a.line_text,
            text: a.text, retired_at: retired[a.stable_id]?, removed: a.removed,
            removed_seq: a.removed_seq, removed_at: a.removed_at)
        end
        ids = [sid] + blocks[sid].map(&.stable_id) + guidance[sid].map(&.stable_id) +
              annotations[sid].flat_map { |a| [a.stable_id, a.line_stable_id] }
        note.parent_stable_id.try { |parent| ids << parent }
        raise OutsideId.new(OutsideIds.sentence(note.title)) unless ids.all? { |id| OutsideIds.valid?(id) } # rule:upids
        queue.concat(note.children)
      end
      # The whole live tree's note keys, as a file's are (REVIEW 1990 D4):
      # the hash covers a key, so a key SortKey never writes is only
      # caught by reading it.
      notes.each_value.find { |n| n.sort_key.size > SortKey::NOTE_LIMIT }.try { |n| refuse_long_note_key!(n.title) } # rule:upnotelimit
      groups = Hash(String?, Array(String)).new { |h, k| h[k] = [] of String }
      notes.each_value { |n| groups[n.parent_stable_id] << n.sort_key }
      refuse_bad_key_groups!(groups)
      Source.new(copy_id, nil, up.root, pin, notes, blocks, discovered, guidance, annotations,
        tree_identity(up), tree_attachments(up),
        up.settings.to_h { |s| {s.key, FileSettings::Pin.new(s.key, s.value, s.updated_at, s.device)} },
        skips: up.skips, drains: up.drains, answers: up.conflict_answers, vouched: vouched)
    end

    # The lines `hashes` name, with the ordinals `sent` gives them when it
    # gives one to every line, in the same order (rule:upordinals), none over
    # `SortKey::LINE_LIMIT`; otherwise fresh ones in stored order.
    private def self.tree_lines(store : Merkle, hashes : Array(String), sent : Array({String, String})?,
                                device : String) : Array(TheirBlock)
      lines = hashes.map { |hash| store.block_object(hash) }
      sent = nil if sent && SortKey.over_limit?(sent.map(&.[1])) # rule:longsent
      if sent && sent.map(&.[0]) == lines.map(&.stable_id)       # rule:upordinals
        # In the tree's order, ascending: they are paired by position, so
        # out of order they would sort the rows against the note's hash
        # (the fourth break pass on 6f31e75bf, L1). /sync/up only; a file's
        # rows are read in ordinal order.
        unless sent.each_cons_pair.all? { |a, b| a[1] < b[1] } # rule:upascend
          raise SyncExchange::Error.new("a note's sent ordinals do not ascend in its order (its lines from #{lines.first?.try(&.stable_id)})")
        end
        return lines.zip(sent).map { |block, (_, ordinal)| TheirBlock.new(stable_id: block.stable_id, ordinal: ordinal, text: block.text, rich_spans: block.rich_spans) }
      end
      lines.zip(SortKey.fresh(lines.size, device)).map do |block, ordinal|
        TheirBlock.new(stable_id: block.stable_id, ordinal: ordinal, text: block.text, rich_spans: block.rich_spans)
      end
    end

    private def self.tree_identity(up : SyncExchange::Up) : IdentityRows
      rows = IdentityRows.new
      up.identity.each do |t|
        rows[t.table] = {t.columns, t.rows.map { |r| r.map { |v| SyncExchange.cell(v).as(DB::Any) } }}
      end
      rows
    end

    private def self.tree_attachments(up : SyncExchange::Up) : Hash(String, Array(AttachmentRow))
      out = Hash(String, Array(AttachmentRow)).new { |h, k| h[k] = [] of AttachmentRow }
      up.notes.each do |note|
        note.attachments.each do |a|
          out[note.stable_id] << AttachmentRow.new(filename: a.filename, kind: Attachment::Kind.from_sql(a.kind),
            digest: a.digest, size: a.size, mime: a.mime, present: a.present, role: a.role,
            external_path: a.external_path)
        end
      end
      out
    end

    # The bytes of a drain from objects: this store's own, found by
    # content digest, or else the file in `spool` named by that digest,
    # checked against it as it is read. They are there before the drain
    # starts, because home answers the digests it lacks
    # (`SyncExchange.lacking`) and the sender sends each one first, into
    # the spool, never into the notebook. A shortcut carries its path in
    # its row.
    class Received < AttachmentBytes
      @modes = {} of {String, String?} => {Int64, Int64}

      # Runs with a spooled file's path between `#chunks_from!`'s check and
      # its store. Specs change the file there.
      class_property between_passes : Proc(String, Nil)? = nil

      def initialize(up : SyncExchange::Up, @spool : String? = nil)
        up.notes.each do |note|
          note.attachments.each do |a|
            mode, mtime = a.mode, a.mtime
            @modes[{a.filename, a.digest}] = {mode, mtime} if mode && mtime
          end
        end
      end

      # The entries here listed by name alone whose contents the sender
      # sent: it was asked for them, since this side does not hold them.
      def fillable(conn : DB::Connection) : Array({Int64, String})
        Attachments.empty_files(conn).select { |(_, digest)| spooled_path(digest) }
      end

      def fill_empty(conn : DB::Connection) : {Int32, Int64}
        count, total = 0, 0_i64
        fillable(conn).each do |(file_id, digest)|
          path = spooled_path(digest) || next
          t = AttachmentRow.new(kind: Attachment::Kind::Chunked, filename: digest, digest: digest,
            size: 0_i64, mime: nil, present: true)
          chunks_from!(conn, file_id, path, t) # rule:upfillunmoved
          count += 1
          total += File.size(path)
        end
        {count, total}
      end

      def copy_sqlar(conn : DB::Connection, note_id : Int64, t : AttachmentRow) : Nil
        bytes = bytes!(conn, t)
        mode, mtime = @modes[{t.filename, t.digest}]? || {33188_i64, Time.utc.to_unix}
        Attachments.insert_sqlar_row!(conn, note_id, t.filename, t.mime, mode, mtime, bytes, t.digest)
      end

      def copy_shortcut(conn : DB::Connection, note_id : Int64, origin : String?, t : AttachmentRow) : Nil
        Attachments.insert_shortcut!(conn, note_id, t.filename, t.external_path, origin)
      end

      # An absent handle arrives as one: the row and no chunks, for a
      # rehydrate to fill (ADR-0038). A present one is copied from the
      # spool a chunk at a time, or, at most an embedded file's size, from
      # bytes this store already holds.
      def copy_file(conn : DB::Connection, t : AttachmentRow) : Int64
        unless t.present
          return Attachments.insert_file_row!(conn, t.digest, t.filename, t.mime, t.size)
        end
        if path = spooled(t)
          id = Attachments.insert_file_row!(conn, t.digest, t.filename, t.mime, 0_i64)
          chunks_from!(conn, id, path, t)
          return id
        end
        Attachments.store_file(conn, t.filename, bytes!(conn, t), t.mime)[0]
      end

      def sqlar_bytes(conn : DB::Connection, t : AttachmentRow) : Bytes
        bytes!(conn, t)
      end

      # An absent handle here gets the bytes that arrived, rather than
      # being taken as it is (the break pass on 7c88b1e95, M3), whatever
      # size it says: the bytes are checked against the digest, so their
      # size is the true one (the second re-run, MEDIUM-LOW 5). The chunks
      # `Attachments#fill!` would write, on the drain's own connection,
      # which already holds the write lock `#fill!` would open.
      def fill(conn : DB::Connection, file_id : Int64, t : AttachmentRow) : Nil
        return if Attachments.chunks?(conn, file_id)
        return if t.digest == SyncExchange::EMPTY_DIGEST
        if path = spooled(t)
          chunks_from!(conn, file_id, path, t) # rule:upfill
        else
          chunks_from!(conn, file_id, IO::Memory.new(bytes!(conn, t)), t)
        end
      end

      # Writes `file_id`'s chunks from the bytes at `source` (a spooled
      # file's path, or the bytes themselves), one chunk in memory at a
      # time, as `Attachments.store_file` would write them: one codec for
      # the whole file, deflate only if it helps in total. Two passes over
      # one open of the file, the first hashing the bytes and sizing them
      # deflated, so the file is never held whole (the second re-run, LOW
      # 7). The second pass hashes what it stores as well, so what is
      # stored is what was checked. Refuses bytes that are not the
      # digest's, on either pass.
      private def chunks_from!(conn : DB::Connection, file_id : Int64, source : String | IO, t : AttachmentRow) : Nil
        io = source.is_a?(String) ? File.open(source) : source
        begin
          digest = OpenSSL::Digest.new("SHA256")
          raw = 0_i64
          deflated = 0_i64
          each_chunk(io) do |chunk|
            digest.update(chunk)
            raw += chunk.size
            deflated += Attachments.deflate(chunk).size
          end
          unless digest.final.hexstring == t.digest
            raise Refused.new("the bytes of #{t.filename} are not #{t.digest}, so nothing was drained")
          end
          if source.is_a?(String)
            Received.between_passes.try(&.call(source))
          end
          use_deflate = deflated < raw
          stored = OpenSSL::Digest.new("SHA256")
          seq = 0
          each_chunk(io) do |chunk|
            stored.update(chunk)
            Attachments.insert_chunk!(conn, file_id, seq, use_deflate ? Attachments.deflate(chunk) : chunk.dup, chunk.size)
            seq += 1
          end
          unless stored.final.hexstring == t.digest
            raise Refused.new("the bytes of #{t.filename} are not #{t.digest}, so nothing was drained")
          end
          Attachments.set_file_sizes!(conn, file_id, raw, use_deflate ? deflated : raw, use_deflate ? "deflate" : "stored")
        ensure
          io.close if source.is_a?(String)
        end
      end

      # Each chunk of `io` from its start.
      private def each_chunk(io : IO, & : Bytes ->) : Nil
        io.rewind
        buffer = Bytes.new(Attachments::CHUNK_BYTES)
        loop do
          filled = 0
          while filled < buffer.size && (read = io.read(buffer[filled..])) > 0
            filled += read
          end
          break if filled.zero?
          yield buffer[0, filled]
          break if filled < buffer.size
        end
      end

      # The spooled file for `t`'s digest, or nil.
      private def spooled(t : AttachmentRow) : String?
        t.digest.try { |digest| spooled_path(digest) }
      end

      private def spooled_path(digest : String) : String?
        spool = @spool || return nil
        return nil unless digest.matches?(/\A[0-9a-f]{64}\z/)
        path = File.join(spool, digest)
        File.info?(path, follow_symlinks: false).try(&.file?) ? path : nil
      end

      # `t`'s bytes whole, for an embedded file: from this store, or the
      # spool, checked against the digest. Never more than an embedded file
      # holds, since they are read whole.
      private def bytes!(conn : DB::Connection, t : AttachmentRow) : Bytes
        digest = t.digest || raise Refused.new("#{t.filename} arrived with no digest, so nothing was drained")
        if row = Attachments.sqlar_data_by_digest(conn, digest)
          data, sz = row
          return data.size == sz ? data : Attachments.inflate(data)
        end
        if found = Attachments.file_by_digest(conn, digest)
          file_id, size = found
          if size <= Attachments::SQLAR_MAX_BYTES
            Attachments.file_bytes?(conn, file_id).try { |bytes| return bytes unless bytes.empty? && digest != SyncExchange::EMPTY_DIGEST }
          end
        end
        if (path = spooled(t)) && File.size(path) <= Attachments::SQLAR_MAX_BYTES
          bytes = File.read(path).to_slice
          return bytes if Attachments.content_digest(bytes) == digest
        end
        raise Refused.new("the bytes of #{t.filename} (#{digest[0, 12]}...) are not here, so nothing was drained")
      end
    end
  end
end
