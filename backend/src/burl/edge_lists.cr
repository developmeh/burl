require "db"
require "./merkle"

module Burl
  # An object's child list as it is stored (ADR-0063). A list is stored
  # either in full, as `object_edges` rows at `seq` 0 upward, or as a delta
  # against an older version of the same note: a base row at `seq = -1`,
  # each added child at its operation's index, and each copied run in
  # `edge_copies` at its own index. `.resolve` turns either form back into
  # the list the object hashes over, and is the only reader that may treat
  # rows as a list.
  #
  # The rows can come from a file someone else wrote: a drain attaches the
  # source as `theirs`, and through serve that source can be a phone's
  # upload. So every rule a writer keeps is checked again here, and a
  # breach raises `Damaged` instead of recursing or reading past a list.
  module EdgeLists
    # A full list every 128 versions (Paul, storage review item 4): a delta
    # is at most 127 hops from the full list its chain starts at.
    MAX_DEPTH = 127

    class Damaged < Merkle::Error
    end

    alias Session = DB::Database | DB::Connection

    # Called once for each query a resolve issues. For specs, which count
    # them; nil otherwise.
    class_property on_query : Proc(Nil)? = nil

    # How many entries the resolved lists `.resolve_kept_hex` keeps may hold
    # in all, about 64 bytes each.
    class_property cache_budget : Int32 = 131_072

    # The full list of `hash` in `schema` ("main", or an attached file),
    # in order, as stored hashes. An object with no rows has an empty list.
    def self.resolve(db : Session, hash : Bytes, schema : String = "main") : Array(Bytes)
      resolve_at(db, hash, schema, 0)
    end

    # Hex in, hex out, for callers that hold hashes as text.
    def self.resolve_hex(db : Session, hash : String, schema : String = "main") : Array(String)
      resolve(db, hash.hexbytes, schema).map(&.hexstring)
    end

    # `.resolve_hex` in the main schema, keeping each list it resolved from
    # a delta, for `Merkle#edges_of` (burl-deltaedges, 2026-11-29). A note
    # read's guidance cascade reads every ancestor's list, twice, and each
    # read walked that ancestor's chain back to its full list: on the perf
    # fixture, read.large's +15 ms over master, which failed the v38
    # batch's re-check. burl-ui reads the selected note's guidance each
    # frame the same way.
    #
    # A hash covers its list, so a list is kept only once it digests to
    # its hash, and is then right whichever file asks: one process can
    # hold several notebooks (`burl router`). A list that does not digest
    # is answered as it was read, and read again next time, so damage
    # stays visible until it is repaired. A full list is never kept: it
    # costs one read of its rows, as it did before deltas.
    #
    # The cost, accepted (coordinator, 2026-11-29): rows damaged after a
    # correct read of the same object stay hidden from this process, which
    # answers the right list from here until it restarts. Damage there at
    # the first read still shows, and `.resolve`, which damage checks and
    # attached files use, keeps nothing (ADR-0063, Consequences).
    def self.resolve_kept_hex(db : Session, hash : String) : Array(String)
      if kept = KEPT_LOCK.synchronize { @@kept[hash]? }
        return kept.dup
      end
      bytes = hash.hexbytes
      list = resolve(db, bytes).map(&.hexstring)
      keep(db, hash, bytes, list)
      list
    end

    # Forgets every list `.resolve_kept_hex` kept. For specs.
    def self.forget_resolved : Nil
      KEPT_LOCK.synchronize do
        @@kept.clear
        @@kept_entries = 0
      end
    end

    # The lists, oldest first, and their entries in all. Shared by every
    # thread, so read and written under the lock.
    KEPT_LOCK = Mutex.new
    @@kept = {} of String => Array(String)
    @@kept_entries = 0

    private def self.keep(db : Session, hash : String, bytes : Bytes, list : Array(String)) : Nil
      return if list.size > cache_budget
      on_query.try(&.call)
      return unless db.query_one?("SELECT 1 FROM object_edges WHERE parent_hash = ? AND seq = -1", bytes, as: Int32)
      on_query.try(&.call)
      text = db.query_one?("SELECT body FROM objects WHERE hash = ?", bytes, as: String) || return
      return unless Merkle.digest(Merkle.preimage(text, list)) == hash
      KEPT_LOCK.synchronize do
        return if @@kept.has_key?(hash)
        @@kept[hash] = list.dup
        @@kept_entries += list.size
        while @@kept_entries > cache_budget
          oldest, dropped = @@kept.first
          @@kept.delete(oldest)
          @@kept_entries -= dropped.size
        end
      end
    end

    # Whether `hash`, read from `schema` and resolved, digests to itself:
    # the check a delta needs, because a wrong delta reads as a different
    # list with nothing else to show it. False when `schema` lacks the
    # object.
    def self.digests_to_itself?(db : Session, hash : Bytes, schema : String = "main") : Bool
      row = db.query_one?("SELECT kind, body FROM #{Sql.quote_identifier(schema)}.objects WHERE hash = ?", hash, as: {String, String})
      return false unless row
      kind, body = row
      children = resolve(db, hash, schema).map(&.hexstring)
      Merkle::Blob.of(kind, body, children).hash == hash.hexstring
    end

    # One operation of a delta: copy `len` entries of the base's list from
    # `from`, or add `child`.
    record Copy, from : Int64, len : Int64
    alias Op = Copy | Bytes

    # The operations that turn `base` into `list`: each run of children that
    # sit consecutively in `base` is one `Copy`, and every other child is
    # added. A child `base` holds twice is copied from its first place,
    # which is correct and at worst one operation longer.
    def self.ops(base : Array(Bytes), list : Array(Bytes)) : Array(Op)
      first = {} of String => Int64
      base.each_with_index do |child, i|
        key = child.hexstring
        first[key] = i.to_i64 unless first.has_key?(key)
      end
      out = [] of Op
      list.each do |child|
        at = first[child.hexstring]?
        last = out.last?
        if at && last.is_a?(Copy) && last.from + last.len < base.size && base[last.from + last.len] == child
          out[-1] = Copy.new(last.from, last.len + 1)
        elsif at
          out << Copy.new(at, 1_i64)
        else
          out << child
        end
      end
      out
    end

    # How many deltas `hash` is from a full list: 0 for a full list, and
    # nil when that is more than `MAX_DEPTH`, which a writer must then not
    # extend. At most `MAX_DEPTH + 1` single-row reads.
    def self.depth(db : Session, hash : Bytes) : Int32?
      at = hash
      (0..MAX_DEPTH).each do |d|
        base = db.query_one?("SELECT child_hash FROM object_edges WHERE parent_hash = ? AND seq = -1", at, as: Bytes)
        return d unless base
        at = base
      end
      nil
    end

    # Writes `hash`'s rows for `list` as a delta against `base`, when that
    # is the better form, and answers whether it did. When it answers
    # false it has written nothing, and the caller writes the full list
    # with its own bulk insert (`Merkle#store_edges`). The caller has
    # already ruled `base` out where the object is not a note, the tag
    # differs, or the chain is full (ADR-0063, writer rules 1-3 and 6).
    #
    # The rule kept here: a delta's rows in both tables, base row
    # included, must be fewer than the list's entries (rule 4). That also
    # keeps its `object_edges` rows fewer than the list's length, which is
    # what makes a build without `edge_copies` fail loudly on a delta: it
    # reads those rows as the list, and its parsers refuse a list of the
    # wrong length (rule 5).
    def self.store_delta!(conn : Session, hash : Bytes, list : Array(Bytes),
                          base : Bytes, base_list : Array(Bytes)) : Bool
      delta = ops(base_list, list)
      return false unless delta.size + 1 < list.size
      conn.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, -1, ?)", hash, base
      delta.each_with_index do |op, i|
        case op
        in Copy
          conn.exec "INSERT INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, ?, ?, ?)",
            hash, i.to_i64, op.from, op.len
        in Bytes
          conn.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)", hash, i.to_i64, op
        end
      end
      true
    end

    # Rewrites every delta in `conn`'s file as its full list, or only the
    # deltas among `only`, and answers how many. Any order is safe: a
    # rewrite keeps the list, so a delta whose base was rewritten first
    # still resolves to the same entries.
    def self.flatten!(conn : Session, only : Array(Bytes)? = nil) : Int32
      deltas = conn.query_all("SELECT parent_hash FROM object_edges WHERE seq = -1", as: Bytes)
      if only
        wanted = only.map(&.hexstring).to_set
        deltas.select! { |hash| wanted.includes?(hash.hexstring) }
      end
      write_in_full!(conn, deltas)
      deltas.size
    end

    # Rewrites each of these deltas as its full list. The caller has
    # already found them to be deltas.
    def self.write_in_full!(conn : Session, deltas : Array(Bytes)) : Nil
      deltas.each do |hash|
        list = resolve(conn, hash)
        conn.exec "DELETE FROM edge_copies WHERE parent_hash = ?", hash
        conn.exec "DELETE FROM object_edges WHERE parent_hash = ?", hash
        list.each_with_index do |child, i|
          conn.exec "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)", hash, i.to_i64, child
        end
      end
    end

    private def self.resolve_at(db : Session, hash : Bytes, schema : String, depth : Int32) : Array(Bytes)
      base = nil.as(Bytes?)
      added = {} of Int64 => Bytes
      on_query.try(&.call)
      db.query("SELECT seq, child_hash FROM #{Sql.quote_identifier(schema)}.object_edges WHERE parent_hash = ? ORDER BY seq", hash) do |rs|
        rs.each do
          seq = rs.read(Int64)
          child = rs.read(Bytes)
          if seq == -1
            base = child
          elsif seq < -1
            damaged!(hash, "has an edge numbered #{seq}")
          else
            added[seq] = child
          end
        end
      end
      copies = {} of Int64 => {Int64, Int64}
      on_query.try(&.call)
      db.query("SELECT seq, base_seq, len FROM #{Sql.quote_identifier(schema)}.edge_copies WHERE parent_hash = ?", hash) do |rs|
        rs.each { copies[rs.read(Int64)] = {rs.read(Int64), rs.read(Int64)} }
      end

      unless from = base
        damaged!(hash, "copies from a base it does not name") unless copies.empty?
        return added.values
      end

      if depth >= MAX_DEPTH
        damaged!(hash, "is a delta more than #{MAX_DEPTH} versions from a full list")
      end
      damaged!(hash, "is a delta, and only a note's list may be one") unless kind_of(db, hash, schema) == "note"
      damaged!(hash, "takes its base from an object that is not a note") unless kind_of(db, from, schema) == "note"
      total = added.size + copies.size
      (0_i64...total.to_i64).each do |i|
        next if added.has_key?(i) ^ copies.has_key?(i)
        damaged!(hash, "has no single operation at index #{i}")
      end

      base_list = resolve_at(db, from, schema, depth + 1)
      out = [] of Bytes
      (0_i64...total.to_i64).each do |i|
        if child = added[i]?
          out << child
        else
          start, len = copies[i]
          if start < 0 || len < 1 || start + len > base_list.size
            damaged!(hash, "copies #{len} entries from #{start} of a #{base_list.size}-entry base")
          end
          out.concat(base_list[start, len])
        end
      end
      out
    end

    private def self.kind_of(db : Session, hash : Bytes, schema : String) : String?
      on_query.try(&.call)
      db.query_one?("SELECT kind FROM #{Sql.quote_identifier(schema)}.objects WHERE hash = ?", hash, as: String)
    end

    private def self.damaged!(hash : Bytes, what : String) : NoReturn
      raise Damaged.new("object #{hash.hexstring} #{what}")
    end
  end
end
