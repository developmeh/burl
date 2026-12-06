require "json"
require "./sync_exchange"
require "./conflict_answers"

module Burl
  # The up direction of the diff sync (plan 247, slice B; design note 1930,
  # "Up by diff"): a phone's upload and the desk's send, as the objects of
  # the sender's live tree home lacks and the sender's rows outside the
  # tree. Home ingests them through `Merkle#ingest!` and drains them with
  # `Import.apply_objects!`, the same merge a copy file gets.
  module SyncExchange
    # One attachment of a note as the drain from objects reads it: what
    # `Import.attachment_rows` reads off a file, plus an `sqlar` row's own
    # mode and mtime. The bytes travel apart, by `digest`.
    record UpAttachment, filename : String, kind : String, digest : String?, size : Int64,
      mime : String?, present : Bool, role : String, external_path : String?,
      mode : Int64? = nil, mtime : Int64? = nil do
      include JSON::Serializable
    end

    # A note's attachment rows, for the up direction, shortcuts and absent
    # handles included. Not its times or view: a file drain reads neither
    # of theirs (`.source_rows` selects neither), so neither travels here.
    record UpNote, stable_id : String, attachments : Array(UpAttachment) do
      include JSON::Serializable
    end

    # One `file_settings` row, evidence included (ADR-0040 section 6).
    record SettingRow, key : String, value : String, updated_at : String, device : String do
      include JSON::Serializable
    end

    # One `published_copies` claim of the sender's: a lineage it is a copy
    # of (`is_copy = 1`).
    record ClaimRow, copy_id : String, fork_root : String do
      include JSON::Serializable
    end

    # A note's line ordinals, by line stable id, for its body and its
    # guidance. No hash covers an ordinal, but the merge reads theirs' to
    # place lines both sides inserted at one spot, so a drain from objects
    # that made fresh ones would interleave them as a file drain does not.
    record Ordinals, stable_id : String, lines : Array({String, String}),
      guidance : Array({String, String}) do
      include JSON::Serializable
    end

    # What the sender sends home. `root` is its live tree, whose objects
    # home lacks are in `objects` (oldest first, list deltas as down). The
    # rest is what a drain reads of a copy file and no hash covers: its
    # lineage claims, its named roots (for the base), its notes' rows, the
    # line ordinals of each note whose object it sends, remarks'
    # retirement, identity rows, settings, and what its own imports
    # recorded about skipped attachments.
    #
    # `conflict_answers` are the write conflicts the sender answered (plan
    # 2052 PHONEQUEUE P3, `conflict_answers.cr`). Optional: an older
    # sender sends none, and an older home ignores the key (measured on
    # 1.80.2, 2026-12-02).
    record Up, root : String, objects : Array(WireObject), claims : Array(ClaimRow),
      roots : Array(RootRow), notes : Array(UpNote), ordinals : Array(Ordinals),
      retired : Array(RetiredRow), identity : Array(IdentityTable), settings : Array(SettingRow),
      skips : Array({String, String}), drains : Array({String, String}),
      conflict_answers : Array(WriteConflicts::Answer) = [] of WriteConflicts::Answer do
      include JSON::Serializable
    end

    # What `db` sends home: its live tree minus what the roots `held`
    # reach, which home holds too. A held hash `db` lacks is skipped, so a
    # wrong list sends more, never less. With `whole_identity` the identity
    # tables go whole (a phone's file is one note's fork); without it the
    # attribution rows are cut to the lines sent, as a pull cuts them.
    def self.up(db : Database, held : Array(String), whole_identity : Bool = false) : Up
      merkle = db.merkle
      reached = Set(String).new
      bases = Bases.new
      held.each { |hash| walk(merkle, hash, reached, bases) { } if merkle.object_kind(hash) }
      objects = [] of WireObject
      root = merkle.root_hash
      walk(merkle, root, reached, bases) { |object| objects << object }
      identity = whole_identity ? identity_rows(db) : tree_identity(db, objects)
      settings, skips, drains = db.db.using_connection do |conn|
        {FileSettings.rows_on(conn).values.map { |p| SettingRow.new(p.key, p.value, p.updated_at, p.device) },
         Import.recorded_skips(conn, "main", ""), Import.unsettled_old_drains(conn, "main", "")}
      end
      sent = objects.compact_map { |o| note_stable_id(o.body) if o.kind == "note" }.uniq!
      Up.new(root, objects, claim_rows(db), up_roots(db), up_notes(db), up_ordinals(db, sent),
        retired_rows(db), identity, settings, skips, drains, WriteConflicts.answers(db.db))
    end

    # The line ordinals of the notes `sent`, in stored order.
    private def self.up_ordinals(db : Database, sent : Array(String)) : Array(Ordinals)
      sent.map do |sid|
        lines = db.db.query_all(<<-SQL, sid, as: {String, String})
          SELECT b.stable_id, b.ordinal FROM blocks b JOIN notes n ON n.id = b.note_id
          WHERE n.stable_id = ? ORDER BY b.ordinal
          SQL
        guidance = db.db.query_all(<<-SQL, sid, as: {String, String})
          SELECT g.stable_id, g.ordinal FROM guidance_blocks g JOIN notes n ON n.id = g.note_id
          WHERE n.stable_id = ? ORDER BY g.ordinal
          SQL
        Ordinals.new(sid, lines, guidance)
      end
    end

    # The content digests of `up`'s attachments whose bytes `db` holds in
    # no `sqlar` row and no chunked `files` row, and that are not waiting
    # in `spool` (`.spooled_bytes`). A shortcut and an absent handle carry
    # no bytes.
    def self.lacking(db : Database, up : Up, spool : String? = nil) : Array(String)
      wanted = up.notes.flat_map(&.attachments).select { |a| a.kind != "shortcut" && a.present }.compact_map(&.digest).uniq!
      wanted.reject { |digest| held_bytes?(db, digest) || (spool && File.exists?(File.join(spool, digest))) }
    end

    # The SHA-256 of no bytes: the one digest a `files` row of size 0 can
    # honestly hold without chunks.
    EMPTY_DIGEST = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    # Whether `db` holds bytes whose digest is `digest`. A `files` row
    # with no chunks holds them only when it is the empty file's: an
    # absent handle of size 0 for any other digest is a forgery (the break
    # pass on 7c88b1e95, L1), and counting it would leave an honest
    # upload's bytes unsent.
    def self.held_bytes?(db : Database, digest : String) : Bool
      return true if db.db.query_one?("SELECT 1 FROM sqlar WHERE content_hash = ? LIMIT 1", digest, as: Int64)
      db.db.query_one?(<<-SQL, digest, EMPTY_DIGEST, as: Int64) ? true : false
        SELECT 1 FROM files f
        WHERE f.content_hash = ?1
          AND ((f.size_raw = 0 AND f.content_hash = ?2) OR EXISTS (SELECT 1 FROM file_chunks c WHERE c.file_id = f.id))
        LIMIT 1
        SQL
    end

    # Every check the file drain makes over a copy file's rows, made over
    # `up` before anything is written (design note 1930, "What the object
    # path checks"; the break pass on 7c88b1e95). Raises `Error`, the
    # route's 409.
    #
    # - Identity rows go into home's own tables by name, so the name must
    #   be one of the format's identity tables and every column one home's
    #   table has (C1): `.union_identity!` writes both into its SQL.
    # - Every attachment filename passes `Attachments.check_filename!`, as
    #   `.refuse_unsafe_attachment_names!` makes a file's pass (H1).
    # - An absent handle names bytes of some size above 0 (L1), and an
    #   embedded one fits an `sqlar` row (`Attachments::SQLAR_MAX_BYTES`),
    #   since it is read whole.
    # - Every hash the upload names is 64 hex digits, attachment digests
    #   included: a digest names a spool file by path (the second re-run on
    #   ea60c7056, HIGH). No hash is sent twice, and every list entry is a
    #   hash or, beside a base, a run of it.
    # - An identity table's key columns (`Migrate::IDENTITY_KEYS`) are all
    #   there, and every cell is one `.cell` reads.
    def self.validate_up!(db : Database, up : Up) : Nil
      validate_objects!(up)
      validate_attachments!(up)
      validate_ordinals!(up)
      validate_identity!(db, up)
    end

    # Every hash is one, no object is sent twice, and every list entry is a
    # hash or, beside a base, a run of it.
    private def self.validate_objects!(up : Up) : Nil
      hashes = [up.root] + up.roots.map(&.hash) + up.claims.map(&.fork_root) + up.drains.map(&.[1]) +
               up.objects.flat_map { |o| [o.hash] + (o.base.try { |b| [b] } || [] of String) }
      if bad = hashes.find { |h| !h.matches?(/\A[0-9a-f]{64}\z/) }
        raise Error.new("the upload names #{bad.inspect}, which is not a hash")
      end
      seen = Set(String).new
      up.objects.each do |o|
        raise Error.new("the upload sends #{o.hash} twice") unless seen.add?(o.hash) # rule:uptwice
        o.list.each do |entry|
          next if entry.matches?(/\A[0-9a-f]{64}\z/) || (o.base && entry.matches?(/\A=\d{1,9}:\d{1,9}\z/)) # rule:uplist
          raise Error.new("#{o.hash}'s list names #{entry.inspect}, which is neither a hash nor a run of its base")
        end
      end
    end

    # Every attachment's name, kind, digest and size.
    private def self.validate_attachments!(up : Up) : Nil
      up.notes.each do |note|
        note.attachments.each do |a|
          begin
            Attachments.check_filename!(a.filename) # rule:upname
          rescue ex : Attachments::Refused
            raise Error.new("note #{note.stable_id} has an attachment named #{a.filename.inspect}: #{ex.message}")
          end
          raise Error.new("#{a.filename.inspect} is of kind #{a.kind.inspect}") unless {"sqlar", "chunked", "shortcut"}.includes?(a.kind)
          if a.kind != "shortcut" && !a.digest.try(&.matches?(/\A[0-9a-f]{64}\z/)) # rule:updigesthex
            raise Error.new("#{a.filename.inspect} names the digest #{a.digest.inspect}, which is not a hash")
          end
          if a.kind == "sqlar" && a.size > Attachments::SQLAR_MAX_BYTES
            raise Error.new("#{a.filename.inspect} is #{a.size} bytes, over what an embedded file holds")
          end
          if !a.present && (a.kind != "chunked" || a.size <= 0) # rule:upabsent
            raise Error.new("#{a.filename.inspect} is an absent handle of size #{a.size}; only a chunked file of some size can be absent")
          end
        end
      end
    end

    # Every note's line ordinals (`Import.ordinal_problem`).
    private def self.validate_ordinals!(up : Up) : Nil
      up.ordinals.each do |o|
        {o.lines, o.guidance}.each do |lines|
          problem = Import.ordinal_problem(lines.map(&.[1])) || next # rule:upordinalcheck
          raise Error.new("note #{o.stable_id}'s lines have #{problem}, which SortKey never writes")
        end
      end
    end

    # Every identity table, its columns, its key columns and its cells.
    private def self.validate_identity!(db : Database, up : Up) : Nil
      columns_of = Hash(String, Set(String)).new # rule:uppragmaonce
      up.identity.each do |t|
        unless Migrate::IDENTITY_DDL.has_key?(t.table) # rule:upidtable
          raise Error.new("the upload names #{t.table.inspect} as an identity table, which it is not")
        end
        home_columns = columns_of[t.table] ||= db.db.query_all("SELECT name FROM pragma_table_info(?)", t.table, as: String).to_set
        if (stray = t.columns.find { |c| !home_columns.includes?(c) }) || t.columns.uniq.size != t.columns.size # rule:upidcolumns
          raise Error.new("the upload's #{t.table} rows name the column #{(stray || "a column twice").inspect}, which that table here does not have")
        end
        if t.rows.any? { |r| r.size != t.columns.size }
          raise Error.new("the upload's #{t.table} rows do not have #{t.columns.size} cells each")
        end
        keys = Migrate::IDENTITY_KEYS[t.table]? || [] of String
        if t.columns.empty? || (missing = keys.find { |k| !t.columns.includes?(k) }) # rule:upidkeys
          raise Error.new("the upload's #{t.table} rows leave out the key column #{(missing || "every column").inspect}")
        end
        t.rows.each do |row|
          row.each do |value|
            begin
              cell(value)
            rescue ex : KeyError | TypeCastError | Base64::Error | Error # rule:upcell
              raise Error.new("the upload's #{t.table} rows hold #{value.to_json[0, 40]}, which is not a cell")
            end
          end
        end
      end
    end

    # The name of home's pin on an upload in flight, `sync-up:<id>`. A
    # drain's base discovery leaves these out (`Import.discover_base`).
    UP_PIN_PREFIX = "sync-up:"

    # How long a pin on an upload in flight is kept before the next
    # upload drops it, for the one a crash left between its ingest and
    # its release.
    UP_PIN_MAX_AGE = 1.day

    # Stores `up`'s objects in `db` and pins its root, in one write
    # transaction, so they land whole or not at all, and the pin keeps them
    # while the drain runs. A drain that refuses leaves them unreferenced
    # once `.release_up!` drops the pin: garbage, collected by the next
    # `Merkle#gc!` as any unreferenced object is, and counted by
    # `garbage_bytes` until then (the third break pass on 3ac53a8a7). A
    # file drain's refusal after adoption leaves its objects the same way.
    # Returns the pin's
    # name, for `.release_up!`.
    #
    # The file drain's adoption checks, made over the objects instead
    # (design note 1930, "What the object path checks"): `.validate_up!`
    # first; then each object not already held passes
    # `Merkle.check_object!` before `Merkle#ingest!` stores it, as
    # `.check_adopted!` makes each adopted object pass. That parses the
    # body by its declared kind, which no hash covers, and checks each
    # child's kind by position (the break pass on 7c88b1e95, H2). Every
    # sent object must be one the root reaches, as only the root's closure
    # is adopted from a file (`.validate_file_objects!`). A child neither sent nor
    # held fails `check_object!` too, since it checks every edge's kind
    # (`.validate_file_objects!`'s edge check), which `ingest!` does not ask.
    def self.ingest_up!(db : Database, up : Up) : String
      validate_up!(db, up)
      pin = "#{UP_PIN_PREFIX}#{Random::Secure.hex(8)}"
      WriteTransaction.open(db.db) do |conn|
        stale = (Time.utc - UP_PIN_MAX_AGE).to_rfc3339(fraction_digits: 3)
        conn.exec "DELETE FROM merkle_roots WHERE kind = 'pin' AND name LIKE ? AND created_at < ?",
          "#{UP_PIN_PREFIX}%", stale
        merkle = Merkle.new(conn)
        declared = up.objects.to_h { |o| {o.hash, o.kind} }
        lists = {} of String => Array(String)
        held = Set(String).new
        up.objects.each do |object|
          # Held already: its stored list and kind stand, and the sent ones
          # are not read (the second re-run, MEDIUMs 2 and 3).
          if merkle.object_kind(object.hash) # rule:upheldwalk
            held << object.hash
            next
          end
          children = expanded(merkle, object)
          lists[object.hash] = children
          # The stored kind first: a held child's kind is the store's, never
          # the sender's.
          kinds = children.map { |child| merkle.object_kind(child) || declared[child]? } # rule:upstoredkind
          begin
            Merkle.check_object!(object.hash, object.kind, object.body.bytesize.to_i64, object.body, children, kinds) # rule:upkind
          rescue ex : Merkle::Error
            raise Error.new("#{object.hash}: #{ex.message}")
          end
          merkle.ingest!(object.hash, object.kind, object.body, children, base: object.base)
        end
        reached = Set(String).new
        queue = [up.root]
        while hash = queue.pop?
          next unless reached.add?(hash)
          if children = lists[hash]?
            queue.concat(children)
          elsif held.includes?(hash)
            # A held object's sent list never counts (rule:upheldwalk); its
            # list is home's own. Under it, only what was sent is followed,
            # so the walk costs no more than the upload. A sender re-sends a
            # held note with its held lines whenever an edit brings the note
            # back to a state home once held -- taking a write conflict's
            # version, for one (plan 2052 PHONEQUEUE P3) -- and those lines
            # are under its root as truly as new ones (rule:upheldreach).
            # Nothing is excused: a sent object, held or not, that the root
            # does not reach through these lists is still a stray.
            queue.concat(merkle.edges_of(hash).select { |child| declared.has_key?(child) })
          end
        end
        if stray = up.objects.find { |o| !reached.includes?(o.hash) } # rule:upscope
          raise Error.new("#{stray.hash} is not one the sent root #{up.root} reaches")
        end
        raise Error.new("the root #{up.root} neither arrived nor is here") unless merkle.object_kind(up.root) == "root"
        merkle.pin!(pin, up.root)
      end
      pin
    end

    # `.expand` for a sent object, whose runs are the sender's to write:
    # one that is not two numbers, or falls outside its base, is the
    # upload's error, not an `ArgumentError` or an `IndexError` (L2).
    private def self.expanded(merkle : Merkle, object : WireObject) : Array(String)
      expand(merkle, object)
    rescue ex : ArgumentError | IndexError # rule:uprun
      raise Error.new("#{object.hash}: its list delta has a run that is not one: #{ex.message}")
    end

    # Drops the pin `.ingest_up!` set, once the drain has committed (and
    # pinned theirs' root under its own record) or refused.
    def self.release_up!(db : Database, pin : String) : Nil
      WriteTransaction.open(db.db) do |conn|
        conn.exec "DELETE FROM merkle_roots WHERE name = ? AND kind = 'pin'", pin
      end
    end

    # One identity cell as it travels, back as a cell (a BLOB arrives as
    # `{"b64": ...}`).
    def self.cell(value : JSON::Any) : DB::Any
      from_json_any(value)
    end

    # The bytes of any attachment in `db` whose content digest is
    # `digest`, for the sender to send when home asks.
    def self.bytes_of(db : Database, digest : String) : Bytes?
      local_bytes(db, digest)
    end

    private def self.claim_rows(db : Database) : Array(ClaimRow)
      db.db.query_all("SELECT copy_id, fork_root FROM published_copies WHERE is_copy = 1 ORDER BY copy_id",
        as: {String, Bytes}).map { |(id, root)| ClaimRow.new(id, Merkle.hex(root)) }
    end

    # The sender's named roots, but not the history the diff sync brought
    # from home ('synced'), which names home's versions under wrappers
    # home never held.
    private def self.up_roots(db : Database) : Array(RootRow)
      db.db.query_all(<<-SQL, as: {String, Bytes, String, String})
        SELECT name, hash, kind, created_at FROM merkle_roots
        WHERE reason IS NULL OR reason <> 'synced' ORDER BY rowid
        SQL
        .map { |(name, hash, kind, at)| RootRow.new(name, Merkle.hex(hash), kind, at) }
    end

    private def self.up_notes(db : Database) : Array(UpNote)
      db.db.using_connection do |conn|
        rows = Import.attachment_rows(conn, "main")
        modes = {} of String => {Int64, Int64}
        conn.query("SELECT name, mode, mtime FROM sqlar") do |rs|
          rs.each { modes[rs.read(String)] = {rs.read(Int64), rs.read(Int64)} }
        end
        conn.query_all("SELECT stable_id FROM notes ORDER BY stable_id", as: String).map do |sid|
          attachments = (rows[sid]? || [] of Import::AttachmentRow).map do |a|
            mode, mtime = a.kind.sqlar? ? (modes[a.key]? || {nil, nil}) : {nil, nil}
            UpAttachment.new(a.filename, a.kind.to_s.downcase, a.digest, a.size, a.mime, a.present, a.role,
              a.external_path, mode, mtime)
          end
          UpNote.new(sid, attachments)
        end
      end
    end
  end
end
