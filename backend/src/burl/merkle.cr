require "digest/sha256"
require "db"

module Burl
  # The content-addressed object store and the Merkle tree over the note
  # tree (ADR-0016 part 5 and its 2026-08-15 addendum, ticket #45).
  #
  # ## What this replaces
  #
  # Change tracking by content hash rather than by bookkeeping. Every note
  # is serialised to a byte string, that string is stored under the SHA-256
  # of itself, and a note's hash covers its **children's hashes** — so a
  # change anywhere below a note changes that note's hash, and the tree has
  # a single root hash that summarises everything.
  #
  # One mechanism therefore supplies change detection (differing hashes,
  # no dirty flags), the fork point (one root hash per peer), the
  # three-way merge base (the fork-point tree *is* the base), history (a
  # side effect of keeping objects), and tombstones — with a common
  # ancestor, "present in base, absent in mine" is a delete and "absent in
  # base, present in theirs" is a create. That is git's model, and it is
  # why ADR-0016's first draft's per-device counters, per-peer watermarks
  # and tombstone table are all gone.
  #
  # The safety argument is the point, not the simplification. A counter
  # fails **silently** when one write path forgets to bump it, and that
  # invariant is spread across every mutation site. A hash is derived from
  # content, so the invariant lives on the write path only — and
  # `#stale_notes`/`#consistent?` below can *prove* it holds by recomputing
  # the whole tree from the rows and comparing. `backend/spec/merkle_spec.cr`
  # asserts that after every mutation `Notes` offers, which is the same
  # treatment ADR-0015 gave `wal_autocheckpoint=0`: an invisible,
  # load-bearing invariant gets a spec that fails when it is dropped.
  #
  # ## What is in the file
  #
  # - `objects` — the store: `hash` (64 lowercase hex) -> the exact bytes
  #   that hash. Immutable and append-only; two identical notes on two
  #   devices produce one row.
  # - `object_edges` — parent hash -> child hashes, in order. A mirror of
  #   what the serialisation already says, kept in SQL so **garbage
  #   collection never has to parse an object**; see `#gc!`.
  # - `note_hashes` — the live tree's current hash per note. The working
  #   state, cascaded away with the note.
  # - `merkle_roots` — named roots, and the GC root set. `'live'` is the
  #   current tree; a sync client pins a fork point by adding a row.
  #
  # ## Cost
  #
  # `#touch!` is O(depth) up the path from the changed note, plus one read
  # of each level's sibling hashes. Measured in `backend/db/merkle_perf_bench.cr`
  # rather than asserted — per-save work that is done never today needs a
  # number.
  class Merkle
    class Error < Exception
    end

    # The `merkle_roots` row naming the current tree. Every other name in
    # that table is a pin somebody else put there (a peer's fork point, a
    # snapshot), and GC treats them all alike.
    LIVE_ROOT = "live"

    # Format tags, and the reason they are *inside* the hashed bytes: a
    # note object and a root object must never be able to collide, and a
    # future serialisation must never be able to collide with this one.
    # Bumping the version here is what makes a format change a different
    # hash rather than a silent reinterpretation of old bytes.
    NOTE_TAG = "burl-note-v1"
    ROOT_TAG = "burl-tree-v1"

    # Both a `DB::Database` and a bare `DB::Connection` are accepted, and
    # the connection case is not hypothetical: `Burl::Migrate` builds the
    # whole tree inside one `BEGIN IMMEDIATE` on one connection, and
    # reaching for `@db` there would check out a *second* pooled
    # connection that is not in that transaction.
    alias Session = DB::Database | DB::Connection

    # One `notes` row, as much of it as the hash covers.
    record Row,
      id : Int64,
      parent_id : Int64?,
      stable_id : String,
      sort_key : String,
      title : String,
      format : String,
      body : String,
      rich_spans : String?

    # A parsed note object: what `#note_object` gets back out of the store.
    # `children` are hashes, in `sort_key` order.
    record NoteObject,
      hash : String,
      stable_id : String,
      parent_stable_id : String?,
      sort_key : String,
      title : String,
      format : String,
      body : String,
      rich_spans : String?,
      children : Array(String)

    # An object ready to be written: hash, kind, the bytes, its children.
    record Blob,
      hash : String,
      kind : String,
      text : String,
      children : Array(String)

    # A whole tree hashed from the rows, in memory, having written
    # nothing. `blobs` is in **child-before-parent** order, so inserting
    # it front to back never references an object that is not there yet.
    record Computed,
      note_hashes : Hash(Int64, String),
      root_hash : String,
      blobs : Array(Blob)

    # How many objects have been read out of the store through this
    # handle. Not diagnostics for their own sake: "descend only where the
    # hashes differ" is the *entire* claim of the Merkle tree, and an
    # implementation that quietly walked everything would still return
    # the right diff. `backend/spec/merkle_spec.cr` asserts a bound on
    # this across a thousand-note tree with one changed leaf, which is
    # the only way that claim is checked rather than believed.
    getter objects_read = 0_i64

    def initialize(@db : Session)
    end

    # ------------------------------------------------------------------
    # Serialisation
    # ------------------------------------------------------------------
    #
    # Netstrings (`<byte length>:<bytes>,`), fixed field order, a format
    # tag first. See the ADR-0016 addendum for the injectivity argument;
    # the short version is that every variable-length field is preceded by
    # its exact byte length, so no reader and no writer can confuse where
    # one field ends and the next begins, and the field *count* is fixed
    # by the tag.
    #
    # The `,` terminator is redundant given the length and is kept
    # deliberately (djb's own reason for it): a stream that has slipped by
    # one byte fails at a known position rather than reading a plausible
    # wrong answer.

    # `<len>:<bytes>,` for a present value.
    private def self.net(io : IO, value : String) : Nil
      io << value.bytesize << ':' << value << ','
    end

    # `-` for nil, `+` then a netstring for a value. A distinct marker
    # rather than "an empty netstring means nil", because `rich_spans`
    # can legitimately be `""` and a scheme that could not tell that from
    # `NULL` would hash two different notes the same.
    private def self.opt(io : IO, value : String?) : Nil
      if value
        io << '+'
        net(io, value)
      else
        io << '-'
      end
    end

    # The bytes a note hashes to. `parent_stable_id` is the *parent's*
    # stable id, never a rowid, and `children` are hashes in `sort_key`
    # order — which is why ticket #44 had to land first: two devices that
    # disagree on sibling order would hash identical content differently.
    #
    # Deliberately absent: every rowid, `created_at`, `updated_at`. A
    # wall-clock timestamp in the hash makes two devices diverge over
    # nothing at all, which is the whole failure this excludes.
    def self.serialize_note(row : Row, parent_stable_id : String?,
                            children : Array(String)) : String
      String.build do |io|
        net(io, NOTE_TAG)
        net(io, row.stable_id)
        opt(io, parent_stable_id)
        net(io, row.sort_key)
        net(io, row.title)
        net(io, row.format)
        net(io, row.body)
        opt(io, row.rich_spans)
        net(io, children.size.to_s)
        children.each { |child| net(io, child) }
      end
    end

    # The bytes the forest root hashes to. burl's notes are a forest (many
    # `parent_id IS NULL` rows), so the root is a synthetic object over the
    # top-level notes' hashes rather than any one note.
    def self.serialize_root(children : Array(String)) : String
      String.build do |io|
        net(io, ROOT_TAG)
        net(io, children.size.to_s)
        children.each { |child| net(io, child) }
      end
    end

    def self.digest(text : String) : String
      Digest::SHA256.hexdigest(text)
    end

    # Reads back what the two writers above produce. Strict on purpose:
    # a length with a leading zero, a missing terminator or trailing bytes
    # all raise, so the encoding is a bijection onto its own image rather
    # than merely injective. A store that has been corrupted says so here
    # instead of returning a note with a plausible wrong title.
    private class Reader
      def initialize(text : String)
        @bytes = text.to_slice
        @pos = 0
      end

      def net : String
        length = 0
        digits = 0
        loop do
          byte = take
          break if byte === ':'
          unless '0'.ord <= byte <= '9'.ord
            raise Error.new("expected a netstring length digit at #{@pos - 1}")
          end
          raise Error.new("netstring length has a leading zero") if digits == 1 && length == 0
          length = length * 10 + (byte - '0'.ord)
          digits += 1
        end
        raise Error.new("netstring length is empty") if digits == 0
        raise Error.new("netstring runs past the end of the object") if @pos + length > @bytes.size
        value = String.new(@bytes[@pos, length])
        @pos += length
        raise Error.new("netstring is not terminated") unless take === ','
        value
      end

      def opt : String?
        case marker = take
        when '+'.ord then net
        when '-'.ord then nil
        else              raise Error.new("expected '+' or '-', got #{marker}")
        end
      end

      def done! : Nil
        raise Error.new("#{@bytes.size - @pos} bytes left over") unless @pos == @bytes.size
      end

      private def take : Int32
        raise Error.new("object ended early") if @pos >= @bytes.size
        byte = @bytes[@pos].to_i
        @pos += 1
        byte
      end
    end

    def self.parse_note(hash : String, text : String) : NoteObject
      reader = Reader.new(text)
      tag = reader.net
      raise Error.new("#{hash} is not a #{NOTE_TAG} object (tag #{tag.inspect})") unless tag == NOTE_TAG
      stable_id = reader.net
      parent_stable_id = reader.opt
      sort_key = reader.net
      title = reader.net
      format = reader.net
      body = reader.net
      rich_spans = reader.opt
      children = read_children(reader)
      reader.done!
      NoteObject.new(hash, stable_id, parent_stable_id, sort_key, title,
        format, body, rich_spans, children)
    end

    def self.parse_root(text : String) : Array(String)
      reader = Reader.new(text)
      tag = reader.net
      raise Error.new("not a #{ROOT_TAG} object (tag #{tag.inspect})") unless tag == ROOT_TAG
      children = read_children(reader)
      reader.done!
      children
    end

    private def self.read_children(reader : Reader) : Array(String)
      count = reader.net.to_i? || raise Error.new("child count is not a number")
      Array(String).new(count) { reader.net }
    end

    # ------------------------------------------------------------------
    # Reading the store
    # ------------------------------------------------------------------

    # The bytes stored under `hash`, or nil.
    def object(hash : String) : String?
      @objects_read += 1
      @db.query_one?("SELECT body FROM objects WHERE hash = :hash", hash, as: String)
    end

    def note_object(hash : String) : NoteObject
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_note(hash, text)
    end

    def root_children(hash : String) : Array(String)
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_root(text)
    end

    # The live tree's root hash, computed and stored if it has never been.
    def root_hash : String
      stored_root_hash || update_root!
    end

    # The live root as recorded, without computing one. Nil for a database
    # nothing has hashed yet.
    def stored_root_hash : String?
      root_hash_named(LIVE_ROOT)
    end

    def root_hash_named(name : String) : String?
      @db.query_one?("SELECT hash FROM merkle_roots WHERE name = :name", name, as: String)
    end

    def hash_of(note_id : Int64) : String?
      @db.query_one?("SELECT hash FROM note_hashes WHERE note_id = :id", note_id, as: String)
    end

    def object_count : Int64
      @db.scalar("SELECT COUNT(*) FROM objects").as(Int64)
    end

    # ------------------------------------------------------------------
    # Maintaining the tree
    # ------------------------------------------------------------------

    # Rehash `note_id` and every ancestor of it, then the root. **This is
    # the whole write-path invariant**: every mutation in `Burl::Notes`
    # ends in one of these, and nothing else has to remember anything.
    #
    # `nil` means "only the root moved", which is what a deleted or moved
    # *root* note leaves behind — `Notes#delete` touches the deleted
    # note's parent, and for a root note there is not one.
    #
    # O(depth) rehashes, each reading its own children's stored hashes,
    # and **one commit** for all of them -- see `#transactional`, which is
    # not tidiness but the difference between 2 ms and 120 ms per edit on
    # a deep note (`backend/db/merkle_perf_bench.cr` measures both).
    def touch!(note_id : Int64?) : String
      transactional do
        current = note_id
        while current
          recompute!(current)
          current = parent_id_of(current)
        end
        publish_root!
      end
    end

    # One transaction around a whole path rehash, on **one** connection.
    #
    # Two separate reasons, and each alone would be enough. The first is
    # cost: every level of the ascent writes an object, and each `#exec`
    # outside a transaction is its own commit, which in WAL mode is its
    # own fsync. Measured before this existed, a `set_body` on a note 32
    # deep took 123 ms, against 19 ms at depth 1 -- a per-fsync cost
    # masquerading as an algorithmic one. The second is atomicity: a
    # half-ascended path is a tree whose upper nodes describe a subtree
    # they no longer contain, and a crash in the middle of one would leave
    # exactly that.
    #
    # Everything inside runs through `tx.connection`, not `@db`, for the
    # reason `Notes#sync_links!` documents: `@db` would check out a
    # *second* pooled connection, which is not in this transaction and,
    # for a `Database.in_memory` (pool pinned to one connection), would
    # not succeed at all.
    #
    # When `@db` is already a bare connection the caller owns the
    # transaction -- `Burl::Migrate` runs the whole rebuild inside its own
    # `BEGIN IMMEDIATE` -- and this steps aside rather than nesting a
    # savepoint inside it for nothing.
    private def transactional(&block : -> String) : String
      session = @db
      return block.call unless session.is_a?(DB::Database)
      result = ""
      session.transaction do |tx|
        @db = tx.connection
        begin
          result = block.call
        ensure
          @db = session
        end
      end
      result
    end

    # Rehash exactly one note from its row plus its children's *stored*
    # hashes, and record the result. Does not walk up — `#touch!` is what
    # does that, and keeping the two apart is what makes the ascent
    # obviously O(depth).
    def recompute!(note_id : Int64) : String
      row = note_row(note_id) || raise Error.new("no note #{note_id} to hash")
      # Every child id is read into an array before anything is written.
      # `Database.in_memory` pins its pool to one connection, so a write
      # issued while a result set from the same session is still open
      # would deadlock rather than misbehave visibly.
      children = child_ids(note_id).map { |child_id| ensure_hash(child_id) }
      text = Merkle.serialize_note(row, parent_stable_id_of(row.parent_id), children)
      hash = store(Blob.new(Merkle.digest(text), "note", text, children))
      @db.exec(<<-SQL, note_id, hash)
        INSERT INTO note_hashes (note_id, hash) VALUES (:note_id, :hash)
        ON CONFLICT(note_id) DO UPDATE SET hash = excluded.hash
        SQL
      hash
    end

    # Recompute the forest root from the top-level notes' stored hashes
    # and publish it as `'live'`.
    def update_root! : String
      transactional { publish_root! }
    end

    private def publish_root! : String
      children = child_ids(nil).map { |child_id| ensure_hash(child_id) }
      text = Merkle.serialize_root(children)
      hash = store(Blob.new(Merkle.digest(text), "root", text, children))
      @db.exec(<<-SQL, LIVE_ROOT, hash)
        INSERT INTO merkle_roots (name, hash) VALUES (:name, :hash)
        ON CONFLICT(name) DO UPDATE
          SET hash = excluded.hash,
              created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        SQL
      hash
    end

    # Pin the current tree under `name`, so garbage collection keeps every
    # object it reaches. This is how a sync peer records a fork point and
    # how history is kept at all: an object nothing names is garbage by
    # definition.
    def pin!(name : String, hash : String = root_hash) : Nil
      raise Error.new("cannot pin over the live root") if name == LIVE_ROOT
      @db.exec(<<-SQL, name, hash)
        INSERT INTO merkle_roots (name, hash) VALUES (:name, :hash)
        ON CONFLICT(name) DO UPDATE
          SET hash = excluded.hash,
              created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        SQL
    end

    def unpin!(name : String) : Nil
      raise Error.new("cannot unpin the live root") if name == LIVE_ROOT
      @db.exec("DELETE FROM merkle_roots WHERE name = :name", name)
    end

    # The stored hash for a note, hashing its whole subtree first if it has
    # never been hashed at all.
    #
    # Self-healing only for a *missing* hash, never a stale one. That
    # distinction is the point: a writer that bypasses `Burl::Notes`
    # entirely (`ui/src/burl_ui/demo_seed.cr` inserts rows directly) leaves
    # notes with no hash, and this brings them in on first contact rather
    # than raising at a user; a writer that *changed* a row without
    # touching is a bug, and `#consistent?` is what refuses to paper over
    # it.
    private def ensure_hash(note_id : Int64) : String
      hash_of(note_id) || recompute!(note_id)
    end

    private def store(blob : Blob) : String
      result = @db.exec(
        "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (:hash, :kind, :size, :body)",
        blob.hash, blob.kind, blob.text.bytesize, blob.text)
      # Only a genuinely new object needs edges. An object already in the
      # store already has them, by construction — the bytes are the same
      # bytes, so the children are the same children.
      if result.rows_affected > 0
        blob.children.each_with_index do |child, seq|
          @db.exec("INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (:p, :seq, :c)",
            blob.hash, seq, child)
        end
      end
      blob.hash
    end

    private def note_row(note_id : Int64) : Row?
      @db.query_one?(<<-SQL, note_id) { |rs| read_row(rs) }
        SELECT id, parent_id, stable_id, sort_key, title, format, body, rich_spans
        FROM notes WHERE id = :id
        SQL
    end

    private def read_row(rs : DB::ResultSet) : Row
      Row.new(
        id: rs.read(Int64),
        parent_id: rs.read(Int64?),
        stable_id: rs.read(String),
        sort_key: rs.read(String),
        title: rs.read(String),
        format: rs.read(String),
        body: rs.read(String),
        rich_spans: rs.read(String?),
      )
    end

    private def parent_stable_id_of(parent_id : Int64?) : String?
      return nil unless parent_id
      @db.query_one?("SELECT stable_id FROM notes WHERE id = :id", parent_id, as: String)
    end

    private def parent_id_of(note_id : Int64) : Int64?
      @db.query_one?("SELECT parent_id FROM notes WHERE id = :id", note_id, as: Int64?)
    end

    # Children in `sort_key` order — the same plain `ORDER BY sort_key`
    # `Notes#children` uses, and it has to be, since the hash covers the
    # children in exactly this order.
    private def child_ids(parent_id : Int64?) : Array(Int64)
      ids = [] of Int64
      @db.query("SELECT id FROM notes WHERE parent_id IS :parent_id ORDER BY sort_key", parent_id) do |rs|
        rs.each { ids << rs.read(Int64) }
      end
      ids
    end

    # ------------------------------------------------------------------
    # Proving it, and rebuilding it
    # ------------------------------------------------------------------

    # Hash the whole tree from the rows, writing nothing. This is the
    # independent answer that `#consistent?` compares the incrementally
    # maintained state against, and it is what makes "hashing was dropped
    # from a save path" a *provable* failure rather than an invisible one.
    def compute : Computed
      rows = all_rows
      by_parent = Hash(Int64?, Array(Row)).new { |h, k| h[k] = [] of Row }
      stable_ids = {} of Int64 => String
      rows.each do |row|
        by_parent[row.parent_id] << row
        stable_ids[row.id] = row.stable_id
      end

      hashes = {} of Int64 => String
      blobs = [] of Blob
      children = hash_children(nil, by_parent, stable_ids, hashes, blobs)
      root_text = Merkle.serialize_root(children)
      root = Blob.new(Merkle.digest(root_text), "root", root_text, children)
      blobs << root
      Computed.new(hashes, root.hash, blobs)
    end

    # Post-order, so `blobs` comes out child-before-parent and can be
    # inserted straight down the array.
    private def hash_children(parent_id : Int64?,
                              by_parent : Hash(Int64?, Array(Row)),
                              stable_ids : Hash(Int64, String),
                              hashes : Hash(Int64, String),
                              blobs : Array(Blob)) : Array(String)
      (by_parent[parent_id]? || [] of Row).map do |row|
        kids = hash_children(row.id, by_parent, stable_ids, hashes, blobs)
        parent_stable_id = row.parent_id.try { |pid| stable_ids[pid]? }
        text = Merkle.serialize_note(row, parent_stable_id, kids)
        blob = Blob.new(Merkle.digest(text), "note", text, kids)
        blobs << blob
        hashes[row.id] = blob.hash
        blob.hash
      end
    end

    # Every note whose recorded hash disagrees with what its rows say it
    # should be — empty for a database whose write paths all hash.
    def stale_notes : Array(Int64)
      fresh = compute.note_hashes
      stored = {} of Int64 => String
      @db.query("SELECT note_id, hash FROM note_hashes") do |rs|
        rs.each { stored[rs.read(Int64)] = rs.read(String) }
      end
      ids = fresh.keys.to_set | stored.keys.to_set
      ids.select { |id| fresh[id]? != stored[id]? }.to_a.sort!
    end

    # Reads nothing into the store and writes nothing: the question is
    # "does the recorded tree still describe the rows".
    def consistent? : Bool
      computed = compute
      return false unless stored_root_hash == computed.root_hash
      stored = {} of Int64 => String
      @db.query("SELECT note_id, hash FROM note_hashes") do |rs|
        rs.each { stored[rs.read(Int64)] = rs.read(String) }
      end
      stored == computed.note_hashes
    end

    # Hash the whole tree and write the result, replacing whatever was
    # recorded. Used by `Burl::Migrate` to give an existing `.burl` its
    # first tree, and as the repair for a database something wrote behind
    # `Burl::Notes`' back.
    def rebuild! : String
      computed = compute
      transactional do
        computed.blobs.each { |blob| store(blob) }
        @db.exec "DELETE FROM note_hashes"
        computed.note_hashes.each do |note_id, hash|
          @db.exec "INSERT INTO note_hashes (note_id, hash) VALUES (:note_id, :hash)", note_id, hash
        end
        @db.exec(<<-SQL, LIVE_ROOT, computed.root_hash)
          INSERT INTO merkle_roots (name, hash) VALUES (:name, :hash)
          ON CONFLICT(name) DO UPDATE
            SET hash = excluded.hash,
                created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
          SQL
        computed.root_hash
      end
    end

    private def all_rows : Array(Row)
      rows = [] of Row
      # Globally ordered by `sort_key`, which leaves each sibling group in
      # its own order once grouped — the same order the hash is defined
      # over, obtained in one pass.
      @db.query(<<-SQL) do |rs|
        SELECT id, parent_id, stable_id, sort_key, title, format, body, rich_spans
        FROM notes ORDER BY sort_key
        SQL
        rs.each { rows << read_row(rs) }
      end
      rows
    end

    # ------------------------------------------------------------------
    # Garbage collection
    # ------------------------------------------------------------------
    #
    # An object is live if some row in `merkle_roots` reaches it. Nothing
    # else counts — not `note_hashes`, which is reachable from `'live'` by
    # construction, and not age.
    #
    # `UNION`, not `UNION ALL`: the store is a DAG rather than a tree,
    # because identical subtrees on two branches dedupe to one object, so
    # the same hash is genuinely reached by more than one path. Same
    # reason `Notes#reachable` uses it for the link graph.
    #
    # Over `object_edges` rather than by parsing bodies, and that is the
    # entire reason that table exists: GC must keep working across a
    # serialisation version bump, and a collector that had to understand
    # `burl-note-v1` to free a `burl-note-v1` object would not.

    REACHABLE_CTE = <<-SQL
      WITH RECURSIVE reachable(hash) AS (
          SELECT hash FROM merkle_roots
          UNION
          SELECT e.child_hash
          FROM object_edges e
          JOIN reachable r ON e.parent_hash = r.hash
      )
      SQL

    # Bytes the collector would hand back — the serialisations of every
    # object no root reaches.
    #
    # **Everything minus what is reachable**, rather than the anti-join
    # the question is literally asking. That phrasing is not style: an
    # anti-join has to consider every object, and this way the only set
    # that gets walked row by row is the reachable one, which is the live
    # tree plus whatever history somebody pinned — hundreds of rows, not
    # tens of thousands. Measured over a 26k-object store, the three
    # phrasings are 87 ms (`SUM(LENGTH(body)) ... NOT IN`), 59 ms (the
    # same subtraction over `LENGTH(body)`) and 3.9 ms (this one, over the
    # `size` column and its index). `Database#needs_compaction?` asks this
    # on every autosave tick, which is what makes the difference matter.
    def garbage_bytes : Int64
      @db.scalar(<<-SQL).as(Int64)
        #{REACHABLE_CTE}
        SELECT (SELECT COALESCE(SUM(size), 0) FROM objects)
             - (SELECT COALESCE(SUM(o.size), 0)
                FROM reachable r JOIN objects o ON o.hash = r.hash)
        SQL
    end

    # Same subtraction, same reason.
    def garbage_count : Int64
      @db.scalar(<<-SQL).as(Int64)
        #{REACHABLE_CTE}
        SELECT (SELECT COUNT(*) FROM objects)
             - (SELECT COUNT(*) FROM reachable r JOIN objects o ON o.hash = r.hash)
        SQL
    end

    # Delete every unreached object. Returns how many went.
    #
    # Deleting rows does not shrink a SQLite file — it moves pages onto the
    # freelist — so this is only half an answer on its own and is called
    # from inside `Database#compact!`, immediately before the `VACUUM`
    # that turns those pages back into bytes. See ADR-0014 and the
    # ADR-0016 addendum for why it is composed that way rather than run on
    # a schedule of its own.
    #
    # One statement, so the reachable set is computed against the store as
    # it stands and nothing is freed in an order that could free a still-
    # referenced child first. `object_edges` follows its parent by
    # `ON DELETE CASCADE`.
    def gc! : Int64
      @db.exec(<<-SQL).rows_affected
        #{REACHABLE_CTE}
        DELETE FROM objects WHERE hash NOT IN (SELECT hash FROM reachable)
        SQL
    end
  end
end

require "./merkle_diff"
