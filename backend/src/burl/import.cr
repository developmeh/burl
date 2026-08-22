require "db"
require "uuid"
require "./database"
require "./merkle"
require "./merkle_diff"
require "./diff3"
require "./sort_key"
require "./device_id"
require "./notes"
require "./migrate"

module Burl
  # The reintegration engine (#149, ADR-0026): drain a published copy's
  # changes back into the database that published it.
  #
  # ## The shape of a drain
  #
  # `publish_copy_to` stamped both files with a `copy_id`, a
  # `published_copies` row each, and a `fork:<copy_id>` pin on the root
  # they parted at. A drain therefore never guesses its base: it is the
  # pinned fork root on the first drain, and the recorded
  # `consumed_root` on every drain after — the state of *theirs* that the
  # previous drain consumed, which is the last state both sides provably
  # agreed on.
  #
  # The source is opened by copying it to a scratch file and attaching
  # *that*: the original is never opened writable by the merge itself
  # (ADR-0017 makes published copies read-only to their consumers), and
  # the scratch is also where an older-schema source is migrated forward
  # before being read. Theirs' `objects`/`object_edges` are adopted into
  # the home store wholesale — content-addressed, so `INSERT OR IGNORE`
  # is exact — which both lets `Merkle::Diff` run entirely inside one
  # store and keeps every hash a queued conflict names resolvable at
  # home. Theirs' `notes` and `blocks` **rows** are buffered besides,
  # because note objects deliberately carry no ordinals and the block
  # pass needs theirs' ordinals for the blocks it inserts.
  #
  # ## What merges, what queues (the tiers)
  #
  # Tree first, matched by stable id: a note changed on one side takes
  # that side's fields; fields changed on both sides merge per field; a
  # scalar field (title, parent, format, icon, note-level rich spans,
  # sort key) changed differently on both sides keeps **mine** and
  # queues theirs, with the *note's* stable id standing in
  # `block_stable_id` — a documented convention, safe because both
  # namespaces are UUID hex and cannot collide. Deletion loses to edit,
  # in both directions, at both the tree and the block level: ADR-0016
  # §6 states the rule for trees, and the block rule is kept identical
  # here rather than deciding the same question twice.
  #
  # Bodies merge block by block (blocks are lines, #40): a block changed
  # on one side takes that side; changed on both, `Diff3` merges
  # character regions within the line, and an overlap — or a rich-spans
  # carve-out, where either side carries formatting whose spans no text
  # merge could reposition — queues the block with **mine kept in
  # place**. A conflict never blocks the drain: the queue is the
  # resolution surface, and a second import while conflicts are pending
  # simply queues more rows under its own import id (`UNIQUE (import_id,
  # block_stable_id)` is why the queue is keyed on both).
  #
  # ## The pin advance, and the trap it steps around
  #
  # After a drain the fork pin advances to **theirs' drained root** —
  # `consumed_root` — and deliberately *not* to the merged root. The
  # merged root is not an ancestor of theirs: diffing the next drain
  # against it would read every home-side change since the fork as a
  # theirs-side deletion, and the second drain would quietly delete this
  # database's own work. Theirs' state at this drain is in home already
  # (conflicts parked in the queue aside), so it is the true last-agreed
  # state and the only correct base for the next drain.
  #
  # Every hash a queued conflict names stays reachable: mine via the
  # `history` root the apply retains before touching a row (which is
  # also what makes the whole import revertible, see `Checkout`), and
  # base and theirs via two import-tied pins written only when the
  # import queued anything. Revert removes them with the import's queue;
  # a future resolution surface retires them when the last conflict
  # resolves.
  module Import
    class Error < Exception
    end

    # A precondition refused before anything was written. The message
    # names the gate; nothing about the database changed.
    class Refused < Error
    end

    # What a drain did. `nothing_to_do` is the friendly non-event — the
    # copy is already consumed at exactly this state — and `detail` then
    # names the import that consumed it.
    record Result,
      import_id : String?,
      merged_root : String?,
      conflict_count : Int32,
      nothing_to_do : Bool = false,
      detail : String? = nil

    # Theirs' rows, buffered while the scratch copy is attached. Note
    # objects carry everything else; these carry what they cannot —
    # block ordinals — plus the note rows keyed for parent-chain walks.
    record TheirNote,
      stable_id : String,
      parent_stable_id : String?,
      sort_key : String,
      title : String,
      format : String,
      icon : String?,
      rich_spans : String?

    record TheirBlock,
      stable_id : String,
      ordinal : String,
      text : String,
      rich_spans : String?

    # One block row the apply will write.
    record BlockRow,
      stable_id : String,
      ordinal : String,
      text : String,
      rich_spans : String?

    # One queued conflict, before it has an import id.
    record Conflict,
      note_stable_id : String,
      block_stable_id : String,
      base_hash : String?,
      mine_hash : String?,
      theirs_hash : String

    # Everything read out of the source while its scratch was attached.
    record Source,
      copy_id : String,
      claimed_fork_root : String,
      theirs_root : String,
      pin : String?,
      notes : Hash(String, TheirNote),
      blocks : Hash(String, Array(TheirBlock))

    # The scalar note fields the tree pass merges per field. `body` is
    # deliberately absent — bodies merge as blocks — and the vocabulary
    # must track `Merkle::Diff.differing_fields`'.
    SCALAR_FIELDS = %w[parent sort_key title format icon rich_spans]

    NOW_SQL = "strftime('%Y-%m-%dT%H:%M:%fZ', 'now')"

    # Drain `source_path` into `db`. Raises `Refused` when a
    # precondition fails (nothing written), returns a `nothing_to_do`
    # result when the copy is already consumed at this exact state, and
    # otherwise applies the merge in one transaction and reports what it
    # did.
    def self.apply!(db : Database, source_path : String,
                    device : String = DeviceId.current) : Result
      if File.expand_path(source_path) == File.expand_path(db.path)
        raise Refused.new("#{source_path} is this database, not a copy of it")
      end
      raise Refused.new("#{source_path} does not exist") unless File.exists?(source_path)
      # "At rest" is a precondition, not a hope: a non-empty WAL beside
      # the source means somebody has it open mid-write, and a byte-wise
      # scratch copy of just the main file would silently miss whatever
      # that WAL holds.
      wal = "#{source_path}-wal"
      if File.exists?(wal) && !File.size(wal).zero?
        raise Refused.new("#{source_path} is not at rest (its WAL is not empty) — close it and retry")
      end

      scratch = File.tempname("burl-import", ".burl")
      source =
        begin
          File.copy(source_path, scratch)
          read_source(db, scratch)
        ensure
          {scratch, "#{scratch}-wal", "#{scratch}-shm"}.each do |leftover|
            File.delete(leftover) if File.exists?(leftover)
          end
        end

      home_fork_root = nil.as(String?)
      consumed_root = nil.as(String?)
      db.db.query_one?(<<-SQL, source.copy_id) do |rs|
        SELECT fork_root, consumed_root FROM published_copies WHERE copy_id = :copy_id
        SQL
        home_fork_root = rs.read(String)
        consumed_root = rs.read(String?)
      end
      unless home_fork_root
        raise Refused.new(
          "no common root: #{source_path} (copy #{source.copy_id}) was not published from this database")
      end
      base = consumed_root || home_fork_root.not_nil!

      home_pin = db.merkle.root_hash_named("fork:#{source.copy_id}")
      raise Refused.new("the fork pin fork:#{source.copy_id} is missing here") unless home_pin
      raise Refused.new("the copy carries no fork pin — not a published copy of this lineage") unless source.pin
      unless home_pin == base
        raise Refused.new(
          "the fork pin here names #{home_pin[0, 12]}…, not the recorded base #{base[0, 12]}…")
      end
      if consumed_root.nil? && source.pin != base
        # First drain: the verbatim requirement — the fork pin, present
        # and equal in both files, or no merge. After a drain the copy's
        # own pin only advances best-effort (the file may be read-only),
        # so a re-drain's equivalent proof is that theirs' store still
        # holds the consumed root — `read_source` adopted theirs' store,
        # and the base-presence check inside the transaction covers it.
        raise Refused.new(
          "fork pins disagree: here #{base[0, 12]}…, in the copy #{source.pin.not_nil![0, 12]}… — no common root")
      end

      if source.theirs_root == base
        detail = db.db.query_one?(<<-SQL, source.copy_id, as: String)
          SELECT 'import ' || import_id || ' consumed it at ' || finished_at
          FROM imports WHERE copy_id = :copy_id AND finished_at IS NOT NULL
          ORDER BY finished_at DESC LIMIT 1
          SQL
        return Result.new(nil, nil, 0, nothing_to_do: true,
          detail: detail || "the copy has not changed since it was published")
      end

      import_id = UUID.random.hexstring
      conflicts = [] of Conflict
      merged_root = ""

      db.db.using_connection do |conn|
        conn.exec "BEGIN IMMEDIATE"
        begin
          store = Merkle.new(conn)
          # The base tree must be producible here — the fork pin has
          # kept it reachable since the publish, so a miss means a
          # damaged store, never a gate to skip.
          unless conn.query_one?("SELECT 1 FROM objects WHERE hash = :hash", base, as: Int64)
            raise Refused.new("the base #{base[0, 12]}… is not in this store — no common root to merge from")
          end

          home_live = store.root_hash
          store.retain!("import #{import_id}", home_live)
          conn.exec(<<-SQL, import_id, source.copy_id, base, source.theirs_root, home_live)
            INSERT INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root)
            VALUES (:import_id, 'copy', :copy_id, :fork_root, :theirs_root, :pre_import_root)
            SQL

          mine_changes = Merkle::Diff.between_roots(store, base, store, home_live)
          theirs_changes = Merkle::Diff.between_roots(store, base, store, source.theirs_root)

          pass = Pass.new(conn, store, source, device, import_id,
            mine_changes.index_by(&.stable_id))
          theirs_changes.each { |change| pass.plan(change) }
          pass.apply!
          conflicts = pass.conflicts

          merged_root = store.rebuild!
          conn.exec(<<-SQL, merged_root, import_id)
            UPDATE imports SET merged_root = :merged_root, finished_at = #{NOW_SQL}
            WHERE import_id = :import_id
            SQL

          # The pin advance — to theirs' drained root, never the merged
          # root; the module comment carries the argument. A conflicted
          # import additionally pins base and theirs under its own name,
          # so all three sides of every queued row survive this pin
          # moving again on the next drain.
          store.pin!("fork:#{source.copy_id}", source.theirs_root)
          unless conflicts.empty?
            store.pin!("import:#{import_id}:base", base)
            store.pin!("import:#{import_id}:theirs", source.theirs_root)
          end
          conn.exec(<<-SQL, source.theirs_root, source.copy_id)
            UPDATE published_copies
            SET consumed_at = #{NOW_SQL}, consumed_root = :consumed_root
            WHERE copy_id = :copy_id
            SQL
          conn.exec "COMMIT"
        rescue ex
          begin
            conn.exec "ROLLBACK"
          rescue
            # A failure that already aborted the transaction leaves
            # nothing to roll back; the original exception is the
            # interesting one and must not be replaced by this.
          end
          raise ex
        end
      end

      # Links after commit, titles all in place first — the ordering
      # ADR-0016 §6 requires of any merge-shaped write, and the same
      # discipline `Checkout.revert!` follows. Every note rather than a
      # computed subset: a renamed note changes which *other* bodies
      # resolve to it, so the honest touched-set is the file.
      notes = Notes.new(db.db)
      notes.all.each { |note| notes.sync_links!(note.id, note.body) }

      record_consumption_on_copy(source_path, source.copy_id, source.theirs_root)

      Result.new(import_id, merged_root, conflicts.size)
    end

    # Attach a scratch copy of the source, refuse or migrate its schema,
    # prove it is a published copy, adopt its objects, and buffer its
    # rows. The scratch is attached read-write and thrown away; the
    # original is never touched.
    private def self.read_source(db : Database, scratch : String) : Source
      version = db.db.using_connection do |conn|
        conn.exec "ATTACH DATABASE ? AS theirs", scratch
        begin
          conn.scalar("PRAGMA theirs.user_version").as(Int64)
        ensure
          conn.exec "DETACH theirs"
        end
      end
      if version > Migrate::CURRENT_VERSION
        raise Refused.new(
          "the source is schema v#{version}, newer than this binary's v#{Migrate::CURRENT_VERSION} — " \
          "there is no downgrade path; upgrade burl instead")
      end
      if version < Migrate::CURRENT_VERSION
        # Forward is fine: the scratch takes the same `Migrate` path
        # every opened file takes, and the original stays as it was
        # (ADR-0017 keeps the source read-only; the scratch is ours).
        Database.open(scratch).close
      end

      db.db.using_connection do |conn|
        conn.exec "ATTACH DATABASE ? AS theirs", scratch
        begin
          copy_id = nil.as(String?)
          claimed = nil.as(String?)
          count = 0
          conn.query("SELECT copy_id, fork_root FROM theirs.published_copies WHERE is_copy = 1") do |rs|
            rs.each do
              count += 1
              copy_id = rs.read(String)
              claimed = rs.read(String)
            end
          end
          if count.zero?
            raise Refused.new(
              "not a published copy: no is_copy row, so this is a backup or a live database, not a drain source")
          end
          raise Refused.new("ambiguous source: #{count} rows claim to be the copy") if count > 1

          theirs_root = conn.query_one?(
            "SELECT hash FROM theirs.merkle_roots WHERE name = 'live'", as: String) ||
                        raise Refused.new("the source has no live merkle root to drain")
          pin = conn.query_one?(
            "SELECT hash FROM theirs.merkle_roots WHERE name = :name",
            "fork:#{copy_id}", as: String)

          # Adoption: the whole reason the rest of the engine runs in
          # one store. Content-addressed, so OR IGNORE is exact; objects
          # land before edges so `object_edges.parent_hash`'s foreign
          # key always has its target.
          conn.exec "BEGIN IMMEDIATE"
          begin
            conn.exec <<-SQL
              INSERT OR IGNORE INTO objects (hash, kind, size, body)
              SELECT hash, kind, size, body FROM theirs.objects
              SQL
            conn.exec <<-SQL
              INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash)
              SELECT parent_hash, seq, child_hash FROM theirs.object_edges
              SQL
            conn.exec "COMMIT"
          rescue ex
            begin
              conn.exec "ROLLBACK"
            rescue
            end
            raise ex
          end

          notes = {} of String => TheirNote
          conn.query(<<-SQL) do |rs|
            SELECT n.stable_id, p.stable_id, n.sort_key, n.title, n.format, n.icon, n.rich_spans
            FROM theirs.notes n LEFT JOIN theirs.notes p ON p.id = n.parent_id
            SQL
            rs.each do
              note = TheirNote.new(
                stable_id: rs.read(String), parent_stable_id: rs.read(String?),
                sort_key: rs.read(String), title: rs.read(String),
                format: rs.read(String), icon: rs.read(String?),
                rich_spans: rs.read(String?))
              notes[note.stable_id] = note
            end
          end

          blocks = Hash(String, Array(TheirBlock)).new { |h, k| h[k] = [] of TheirBlock }
          conn.query(<<-SQL) do |rs|
            SELECT n.stable_id, b.stable_id, b.ordinal, b.text, b.rich_spans
            FROM theirs.blocks b JOIN theirs.notes n ON n.id = b.note_id
            ORDER BY b.note_id, b.ordinal
            SQL
            rs.each do
              note_sid = rs.read(String)
              blocks[note_sid] << TheirBlock.new(
                stable_id: rs.read(String), ordinal: rs.read(String),
                text: rs.read(String), rich_spans: rs.read(String?))
            end
          end

          Source.new(copy_id.not_nil!, claimed.not_nil!, theirs_root, pin, notes, blocks)
        ensure
          conn.exec "DETACH theirs"
        end
      end
    end

    # The copy-side consumed record, strictly best-effort and strictly
    # after the home side committed: the home record is authoritative
    # (ADR-0026), and a source on read-only media simply keeps its old
    # stamp. On success the copy's own fork pin advances too — so a copy
    # that keeps living re-passes the pin gate on its next drain — and
    # `save` restores the polyglot tail these writes invalidated.
    private def self.record_consumption_on_copy(source_path : String,
                                                copy_id : String,
                                                consumed_root : String) : Nil
      # Asked before opening, not discovered by failing: SQLite gives a
      # WAL database it cannot write `-shm`/`-wal` sidecars that inherit
      # the file's read-only permissions and outlive the attempt — left
      # beside the copy, they wedge the next *writable* open. Skipping
      # is the documented behaviour anyway.
      return unless File::Info.writable?(source_path)
      copy = Database.open(source_path)
      begin
        copy.db.exec(<<-SQL, consumed_root, copy_id)
          UPDATE published_copies
          SET consumed_at = #{NOW_SQL}, consumed_root = :consumed_root
          WHERE copy_id = :copy_id
          SQL
        copy.merkle.pin!("fork:#{copy_id}", consumed_root)
        copy.save
      ensure
        copy.close
      end
    rescue
      # Read-only, locked, or gone between the drain and here: all
      # fine — the home-side record above is the authoritative one.
    end

    # One drain's working state: the classification of every theirs-side
    # change, then its application in `checkout.cr`'s proven order —
    # creates parents-first, scalar updates, survivor re-parenting,
    # deletes, then blocks in a file-wide two-phase, then the queue.
    private class Pass
      getter conflicts = [] of Conflict

      # stable id -> rowid for every home note, kept current as creates
      # mint rows.
      @ids = {} of String => Int64
      # notes to insert wholesale from theirs: theirs-added, plus
      # mine-deleted-but-theirs-edited resurrections.
      @creates = [] of String
      @created = Set(String).new
      # sid -> field -> the theirs-side value to write.
      @updates = {} of String => Hash(String, String?)
      # sids whose home row is to be deleted.
      @delete_set = Set(String).new
      # sid -> the full block row set the note ends up with.
      @rewrites = {} of String => Array(BlockRow)

      def initialize(@conn : DB::Connection, @store : Merkle, @source : Source,
                     @device : String, @import_id : String,
                     @mine_by_sid : Hash(String, Merkle::Diff::Change))
        @conn.query("SELECT stable_id, id FROM notes") do |rs|
          rs.each { @ids[rs.read(String)] = rs.read(Int64) }
        end
      end

      # Classify one theirs-side change against what mine did to the
      # same note. Every branch here is one line of the tier table in
      # the module comment.
      def plan(change : Merkle::Diff::Change) : Nil
        sid = change.stable_id
        mine = @mine_by_sid[sid]?
        case change.kind
        in .added?
          if mine.nil?
            @creates << sid
            @created << sid
          else
            # Both sides created one stable id — only reachable through
            # something re-planting ids, but the generic per-field merge
            # with an empty base answers it without a special case.
            plan_both_modified(sid, nil, mine.other.not_nil!, change.other.not_nil!)
          end
        in .removed?
          @delete_set << sid if mine.nil?
          # mine removed it too: already gone. mine modified it:
          # deletion loses to edit, theirs' delete drops on the floor.
        in .modified?
          if mine.nil?
            take_theirs(sid, change)
          elsif mine.kind.removed?
            # Deletion loses to edit in the other direction: theirs
            # edited what mine deleted, so theirs' version comes back
            # whole.
            @creates << sid
            @created << sid
          else
            plan_both_modified(sid, change.base, mine.other.not_nil!, change.other.not_nil!)
          end
        end
      end

      # ----------------------------------------------------------------
      # Planning
      # ----------------------------------------------------------------

      # Theirs changed it, mine did not: theirs' changed fields apply
      # as-is, and a changed body is theirs' block rows wholesale.
      private def take_theirs(sid : String, change : Merkle::Diff::Change) : Nil
        fields = @updates[sid] ||= {} of String => String?
        theirs_obj = change.other.not_nil!
        change.fields.each do |field|
          next if field == "body"
          fields[field] = field_of(theirs_obj, field)
        end
        @rewrites[sid] = theirs_rows(sid) if change.fields.includes?("body")
      end

      # Both sides changed the note: merge field by field, then the body
      # block by block. Scalars that collide keep mine and queue the
      # note itself under its own stable id.
      private def plan_both_modified(sid : String, base_obj : Merkle::NoteObject?,
                                     mine_obj : Merkle::NoteObject,
                                     theirs_obj : Merkle::NoteObject) : Nil
        fields = @updates[sid] ||= {} of String => String?
        scalar_conflict = false
        SCALAR_FIELDS.each do |field|
          mine_v = field_of(mine_obj, field)
          theirs_v = field_of(theirs_obj, field)
          next if mine_v == theirs_v
          base_v = base_obj.try { |b| field_of(b, field) }
          if base_obj && base_v == mine_v
            fields[field] = theirs_v
          elsif base_obj && base_v == theirs_v
            # mine's edit stands, theirs never moved this field
          else
            scalar_conflict = true
          end
        end
        if scalar_conflict
          queue(sid, sid, base_obj.try(&.hash), mine_obj.hash, theirs_obj.hash)
        end

        theirs_body = base_obj.nil? || base_obj.blocks != theirs_obj.blocks
        return unless theirs_body
        mine_body = base_obj.nil? || base_obj.blocks != mine_obj.blocks
        if mine_body
          merge_blocks(sid, base_obj)
        else
          @rewrites[sid] = theirs_rows(sid)
        end
      end

      # The block tiers, over one note both sides edited. Kept-mine and
      # merged blocks keep mine's ordinals, theirs-new blocks arrive
      # with theirs' — device-suffixed fractional keys interleave
      # deterministically, and the one same-device collision that can
      # still happen is re-keyed below rather than left to the UNIQUE
      # constraint to veto.
      private def merge_blocks(sid : String, base_obj : Merkle::NoteObject?) : Nil
        base_by = {} of String => Merkle::BlockObject
        base_obj.try &.blocks.each do |hash|
          block = @store.block_object(hash)
          base_by[block.stable_id] = block
        end
        mine_rows = [] of BlockRow
        if id = @ids[sid]?
          @conn.query(<<-SQL, id) do |rs|
            SELECT stable_id, ordinal, text, rich_spans FROM blocks
            WHERE note_id = :id ORDER BY ordinal
            SQL
            rs.each do
              mine_rows << BlockRow.new(rs.read(String), rs.read(String),
                rs.read(String), rs.read(String?))
            end
          end
        end
        their_rows = @source.blocks[sid]? || [] of TheirBlock
        theirs_by = their_rows.index_by(&.stable_id)
        mine_by = mine_rows.index_by(&.stable_id)

        kept = [] of BlockRow
        mine_rows.each do |mine|
          base = base_by[mine.stable_id]?
          if theirs = theirs_by[mine.stable_id]?
            if mine.text == theirs.text && mine.rich_spans == theirs.rich_spans
              kept << mine
            elsif base && base.text == mine.text && base.rich_spans == mine.rich_spans
              kept << BlockRow.new(mine.stable_id, mine.ordinal, theirs.text, theirs.rich_spans)
            elsif base && base.text == theirs.text && base.rich_spans == theirs.rich_spans
              kept << mine
            elsif mine.rich_spans || theirs.rich_spans
              # The carve-out: formatting on either side skips the text
              # merge entirely — no span survives a merge it cannot see.
              queue_block(sid, mine.stable_id, base, mine, theirs)
              kept << mine
            elsif base && (merged = Diff3.merge(base.text, mine.text, theirs.text))
              kept << BlockRow.new(mine.stable_id, mine.ordinal, merged, nil)
            else
              queue_block(sid, mine.stable_id, base, mine, theirs)
              kept << mine
            end
          elsif base.nil?
            kept << mine # mine added it, theirs never saw it
          elsif mine.text == base.text && mine.rich_spans == base.rich_spans
            # theirs deleted an untouched block: the delete wins
          else
            kept << mine # deletion loses to edit
          end
        end
        their_rows.each do |theirs|
          next if mine_by.has_key?(theirs.stable_id)
          base = base_by[theirs.stable_id]?
          if base.nil? || base.text != theirs.text || base.rich_spans != theirs.rich_spans
            # theirs added it, or edited what mine deleted (edit wins).
            kept << BlockRow.new(theirs.stable_id, theirs.ordinal, theirs.text, theirs.rich_spans)
          end
        end
        @rewrites[sid] = rekey_collisions(kept)
      end

      private def theirs_rows(sid : String) : Array(BlockRow)
        (@source.blocks[sid]? || [] of TheirBlock).map do |block|
          BlockRow.new(block.stable_id, block.ordinal, block.text, block.rich_spans)
        end
      end

      # Two files edited by the *same* device can mint the same
      # fractional key for two different new blocks (`key_between` is
      # deterministic on purpose). `blocks` holds `UNIQUE (note_id,
      # ordinal)`, so a duplicate is re-keyed just after its twin rather
      # than left to abort the whole apply.
      private def rekey_collisions(rows : Array(BlockRow)) : Array(BlockRow)
        sorted = rows.sort_by { |row| {row.ordinal, row.stable_id} }
        seen = Set(String).new
        sorted.map_with_index do |row, index|
          if seen.includes?(row.ordinal)
            following = sorted[index + 1..].find { |other| other.ordinal != row.ordinal }
            fresh = SortKey.key_between(row.ordinal, following.try(&.ordinal), @device)
            seen << fresh
            BlockRow.new(row.stable_id, fresh, row.text, row.rich_spans)
          else
            seen << row.ordinal
            row
          end
        end
      end

      private def queue_block(note_sid : String, block_sid : String,
                              base : Merkle::BlockObject?, mine : BlockRow,
                              theirs : TheirBlock) : Nil
        queue(note_sid, block_sid,
          base.try(&.hash),
          Merkle.digest(Merkle.serialize_block(block_sid, mine.text, mine.rich_spans)),
          Merkle.digest(Merkle.serialize_block(block_sid, theirs.text, theirs.rich_spans)))
      end

      private def queue(note_sid : String, key_sid : String, base_hash : String?,
                        mine_hash : String?, theirs_hash : String) : Nil
        conflicts << Conflict.new(note_sid, key_sid, base_hash, mine_hash, theirs_hash)
      end

      # ----------------------------------------------------------------
      # Application
      # ----------------------------------------------------------------

      def apply! : Nil
        @creates.each { |sid| create(sid) }
        @updates.each { |sid, fields| update(sid, fields) }
        reparent_survivors
        @delete_set.each do |sid|
          if id = @ids[sid]?
            @conn.exec "DELETE FROM notes WHERE id = :id", id
          end
        end
        write_blocks
        insert_conflicts
      end

      # Insert one theirs note (and, through `resolve_parent`, any of
      # its ancestors that are also being created), body empty — the
      # block pass fills it and the materialising triggers do the rest.
      private def create(sid : String) : Int64
        if id = @ids[sid]?
          return id
        end
        note = @source.notes[sid]? ||
               raise Error.new("theirs' tree names #{sid} but its rows do not carry it")
        parent_id = resolve_parent(note.parent_stable_id)
        @conn.exec(<<-SQL, parent_id, note.sort_key, note.title, note.icon, note.format, note.rich_spans, sid)
          INSERT INTO notes (parent_id, sort_key, title, body, icon, format, rich_spans, stable_id)
          VALUES (:parent_id, :sort_key, :title, '', :icon, :format, :rich_spans, :stable_id)
          SQL
        id = @conn.scalar("SELECT last_insert_rowid()").as(Int64)
        @ids[sid] = id
        @rewrites[sid] = theirs_rows(sid) unless @rewrites.has_key?(sid)
        id
      end

      # A theirs-side parent, as a home rowid: the parent itself when it
      # survives here, else the nearest ancestor along *theirs'* chain
      # that does — a note theirs filed under something mine deleted
      # (and whose deletion stands) climbs out rather than dying with
      # it, mirroring the survivor rule `reparent_survivors` applies to
      # mine's notes.
      private def resolve_parent(parent_sid : String?) : Int64?
        while parent_sid
          return create(parent_sid) if @created.includes?(parent_sid)
          if !@delete_set.includes?(parent_sid) && (id = @ids[parent_sid]?)
            return id
          end
          parent_sid = @source.notes[parent_sid]?.try(&.parent_stable_id)
        end
        nil
      end

      private def update(sid : String, fields : Hash(String, String?)) : Nil
        id = @ids[sid]? || return
        fields.each do |field, value|
          if field == "parent"
            parent_id = resolve_parent(value)
            if creates_cycle?(id, parent_id)
              # Mine moved an ancestor under this note while theirs
              # moved this note under that ancestor: no tree holds both.
              # Mine's move stands and theirs queues, exactly as any
              # other scalar collision does; theirs' root stands in for
              # the note object hash no diff change carries on this
              # path.
              queue(sid, sid, nil, @store.hash_of(id), @source.theirs_root)
            else
              @conn.exec "UPDATE notes SET parent_id = :parent_id WHERE id = :id", parent_id, id
            end
          else
            column = SCALAR_FIELDS.includes?(field) ? field : raise Error.new("unknown field #{field.inspect}")
            @conn.exec "UPDATE notes SET #{column} = :value WHERE id = :id", value, id
          end
        end
      end

      # Would putting `id` under `parent_id` make `id` its own ancestor?
      # Walked over live rows, because earlier updates this apply
      # already made may be part of the loop.
      private def creates_cycle?(id : Int64, parent_id : Int64?) : Bool
        current = parent_id
        while current
          return true if current == id
          current = @conn.query_one?("SELECT parent_id FROM notes WHERE id = :id", current, as: Int64?)
        end
        false
      end

      # A home note that survives (mine created or edited it) but whose
      # parent is going away climbs to its nearest surviving ancestor
      # *before* the deletes run, so the `ON DELETE CASCADE` can only
      # ever reach notes that are themselves condemned — the same
      # ordering argument `Checkout.apply!` makes.
      private def reparent_survivors : Nil
        @delete_set.each do |sid|
          doomed_id = @ids[sid]? || next
          children = [] of {Int64, String}
          @conn.query("SELECT id, stable_id FROM notes WHERE parent_id = :id", doomed_id) do |rs|
            rs.each { children << {rs.read(Int64), rs.read(String)} }
          end
          children.each do |(child_id, child_sid)|
            next if @delete_set.includes?(child_sid)
            @conn.exec("UPDATE notes SET parent_id = :parent_id WHERE id = :id",
              surviving_ancestor(sid), child_id)
          end
        end
      end

      private def surviving_ancestor(sid : String) : Int64?
        current = sid.as(String?)
        while current
          if !@delete_set.includes?(current) && (id = @ids[current]?)
            return id
          end
          id = @ids[current]? || return nil
          current = @conn.query_one?(<<-SQL, id, as: String?)
            SELECT p.stable_id FROM notes n LEFT JOIN notes p ON p.id = n.parent_id
            WHERE n.id = :id
            SQL
        end
        nil
      end

      # Blocks land in two phases across every rewritten note, never
      # note by note: `blocks.stable_id` is UNIQUE file-wide, and a
      # block that moved between two rewritten notes would collide with
      # its old row if inserts started before every delete had run — the
      # trap `Checkout.apply!` documents, met here for the same reason.
      private def write_blocks : Nil
        @rewrites.each_key do |sid|
          next unless id = @ids[sid]?
          @conn.exec "DELETE FROM blocks WHERE note_id = :id", id
        end
        @rewrites.each do |sid, rows|
          next unless id = @ids[sid]?
          rows.each do |row|
            @conn.exec(<<-SQL, id, row.ordinal, row.text, row.rich_spans, row.stable_id)
              INSERT INTO blocks (note_id, ordinal, text, rich_spans, stable_id)
              VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
              SQL
          end
        end
      end

      # `OR IGNORE` against `UNIQUE (import_id, block_stable_id)`: one
      # import queues one row per block, and a note that hit both the
      # scalar and the cycle path must not abort the apply over saying
      # so twice.
      private def insert_conflicts : Nil
        sql = <<-SQL
          INSERT OR IGNORE INTO merge_conflicts
            (import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash)
          VALUES (:import_id, :note_stable_id, :block_stable_id, :base_hash, :mine_hash, :theirs_hash)
          SQL
        conflicts.each do |conflict|
          @conn.exec(sql, @import_id, conflict.note_stable_id, conflict.block_stable_id,
            conflict.base_hash, conflict.mine_hash, conflict.theirs_hash)
        end
      end

      private def field_of(note : Merkle::NoteObject, field : String) : String?
        case field
        when "parent"     then note.parent_stable_id
        when "sort_key"   then note.sort_key
        when "title"      then note.title
        when "format"     then note.format
        when "icon"       then note.icon
        when "rich_spans" then note.rich_spans
        else                   raise Error.new("unknown scalar field #{field.inspect}")
        end
      end
    end
  end
end
