require "./merkle"
require "./edge_lists"

module Burl
  class Merkle
    # One object as this store keeps it: its row, its `object_edges` rows
    # as stored (a delta's base row at `seq = -1` included), and a delta's
    # copied runs (ADR-0063). Plan 2184 STORE-1: what a drain reads out of
    # a copy's own store and adopts into home's, row for row, so neither
    # store's code names the other's tables.
    record Stored, hash : Bytes, kind : String, size : Int64, body : String,
      edges : Array({Int64, Bytes}), copies : Array({Int64, Int64, Int64})

    # Every object the tree at `root` reaches through stored edge rows
    # that this store holds. A delta's base row is an edge, so its base is
    # reached, and through it what the delta's runs copy. The walk does not
    # stop where another store holds an object: the caller asks that per
    # hash, because the answer can change between asking and adopting.
    #
    # **Every join starts from the tree, by `CROSS JOIN`.** SQLite treats
    # `CROSS JOIN` as a fixed join order, and without one the planner,
    # which has no statistics here (burl never runs `ANALYZE`), can put
    # `object_edges` outside and probe the tree once per edge: a scan of
    # every edge in the store, 2.37 s on 3,063,306 edges against 0.003 s
    # (plan 1509). `import_adoption_scope_spec.cr` asks the plan.
    def closure(root : String) : Array(Bytes)
      @db.query_all(CLOSURE_SQL, Merkle.bin(root), as: Bytes)
    end

    CLOSURE_SQL = <<-SQL
      WITH RECURSIVE tree(hash) AS (
          SELECT :root
          UNION
          SELECT e.child_hash FROM tree t CROSS JOIN object_edges e ON e.parent_hash = t.hash
      )
      SELECT o.hash FROM tree t CROSS JOIN objects o ON o.hash = t.hash
      SQL

    # Whether this store holds the object `hash`.
    def holds?(hash : Bytes) : Bool
      !@db.query_one?("SELECT 1 FROM objects WHERE hash = ?", hash, as: Int64).nil?
    end

    # The catalogued kind of `hash`, or nil when this store lacks it.
    def kind_of(hash : Bytes) : String?
      @db.query_one?("SELECT kind FROM objects WHERE hash = ?", hash, as: String)
    end

    # `hash` as stored, or nil when this store lacks it.
    def stored(hash : Bytes) : Stored?
      row = @db.query_one?("SELECT kind, size, body FROM objects WHERE hash = ?", hash,
        as: {String, Int64, String}) || return nil
      kind, size, body = row
      edges = @db.query_all("SELECT seq, child_hash FROM object_edges WHERE parent_hash = ? ORDER BY seq",
        hash, as: {Int64, Bytes})
      copies = @db.query_all("SELECT seq, base_seq, len FROM edge_copies WHERE parent_hash = ? ORDER BY seq",
        hash, as: {Int64, Int64, Int64})
      Stored.new(hash, kind, size, body, edges, copies)
    end

    # Every object in this store, in hash order, each with its edge rows
    # in `seq` order and no copied runs, one at a time so memory holds one
    # object rather than the store.
    def each_stored(& : Stored ->) : Nil
      current = nil.as(Stored?)
      @db.query(<<-SQL) do |rs|
        SELECT o.hash, o.kind, o.size, o.body, e.seq, e.child_hash
          FROM objects o LEFT JOIN object_edges e ON e.parent_hash = o.hash
         ORDER BY o.hash, e.seq
        SQL
        rs.each do
          hash = rs.read(Bytes)
          kind = rs.read(String)
          size = rs.read(Int64)
          body = rs.read(String)
          seq = rs.read(Int64?)
          child = rs.read(Bytes?)
          unless current.try(&.hash) == hash
            current.try { |object| yield object }
            current = Stored.new(hash, kind, size, body, [] of {Int64, Bytes}, [] of {Int64, Int64, Int64})
          end
          current.not_nil!.edges << {seq, child} if seq && child
        end
      end
      current.try { |object| yield object }
    end

    # `hash`'s list as it hashes, resolved from a delta when stored as one;
    # raises `EdgeLists::Damaged` for a delta that breaks a writer's rule.
    def resolved(hash : Bytes) : Array(Bytes)
      EdgeLists.resolve(@db, hash)
    end

    # Takes `object` as another store kept it, unless this store holds it
    # already: the row, then its edge rows and copied runs, verbatim, so a
    # delta stays the delta it was. Inside the caller's write window.
    def adopt!(object : Stored) : Nil
      @db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, ?, ?, ?)",
        object.hash, object.kind, object.size, object.body
    end

    # The edge rows and copied runs of `object`, after every adopted
    # object's row is in, so each row's parent key has its target.
    def adopt_edges!(object : Stored) : Nil
      object.edges.each do |(seq, child)|
        @db.exec "INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)",
          object.hash, seq, child
      end
      object.copies.each do |(seq, base_seq, len)|
        @db.exec "INSERT OR IGNORE INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, ?, ?, ?)",
          object.hash, seq, base_seq, len
      end
    end

    # Every named root as {name, tree, created_at, rowid}.
    def named_rows : Array({String, String, String, Int64})
      @db.query_all("SELECT name, hash, created_at, rowid FROM merkle_roots",
        as: {String, Bytes, String, Int64}).map { |(name, hash, at, rowid)| {name, Merkle.hex(hash), at, rowid} }
    end
  end
end
