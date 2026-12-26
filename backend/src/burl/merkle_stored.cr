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

    # Whether `hash` is one of this store's roots: a row of `merkle_roots`,
    # live, pin, history or checkpoint (`Import.file_scope`).
    def rooted?(hash : Bytes) : Bool
      !@db.query_one?("SELECT 1 FROM merkle_roots WHERE hash = ? LIMIT 1", hash, as: Int64).nil?
    end

    # Whether everything under `hash` is held. A root's tree always is; a tree
    # nothing roots can have lost a note's version to an archive in a build
    # up to 1.85.
    def whole?(hash : Bytes) : Bool
      @db.query_one?(<<-SQL, hash, as: Int64).nil?
        WITH RECURSIVE under(hash) AS (
            SELECT ?
            UNION
            SELECT e.child_hash FROM object_edges e JOIN under u ON e.parent_hash = u.hash
        )
        SELECT 1 FROM under u LEFT JOIN objects o ON o.hash = u.hash WHERE o.hash IS NULL LIMIT 1
        SQL
    end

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
    # in `seq` order, one at a time so memory holds one object rather than
    # the store. With `copies`, each delta's copied runs too (ADR-0063),
    # read in full before the walk: a reader opened with one connection
    # (`Database.open_reader`) cannot ask a second query while the walk's
    # is open, and only deltas have runs, so they are few. A file from
    # before ADR-0063 has no `edge_copies` table, and no delta either.
    # Plan 2184 FORK-OBJECTS: `Fork.adopt!` takes a fork file's deltas as
    # they are; the drain reads them one at a time with `stored`.
    def each_stored(copies : Bool = false, & : Stored ->) : Nil
      runs = copies ? copied_runs : {} of Bytes => Array({Int64, Int64, Int64})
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
            current = Stored.new(hash, kind, size, body, [] of {Int64, Bytes},
              runs[hash]? || [] of {Int64, Int64, Int64})
          end
          current.not_nil!.edges << {seq, child} if seq && child
        end
      end
      current.try { |object| yield object }
    end

    # Every delta's copied runs, by the delta's hash, in `seq` order.
    private def copied_runs : Hash(Bytes, Array({Int64, Int64, Int64}))
      runs = {} of Bytes => Array({Int64, Int64, Int64})
      return runs unless @db.query_one?("SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'edge_copies'", as: Int64)
      @db.query("SELECT parent_hash, seq, base_seq, len FROM edge_copies ORDER BY parent_hash, seq") do |rs|
        rs.each { (runs[rs.read(Bytes)] ||= [] of {Int64, Int64, Int64}) << {rs.read(Int64), rs.read(Int64), rs.read(Int64)} }
      end
      runs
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

    # Every named root as {name, tree, created_at, rowid}, but for the pins
    # of an arrival, which name no tree to merge from (`ArrivalPins`).
    def named_rows : Array({String, String, String, Int64})
      @db.query_all("SELECT name, hash, created_at, rowid FROM merkle_roots",
        as: {String, Bytes, String, Int64}).map { |(name, hash, at, rowid)| {name, Merkle.hex(hash), at, rowid} }
        .reject { |row| ArrivalPins.name?(row[0]) } # rule:arrivalpinrows
    end

    # Whether this store keeps any list rows for `hash`: edge rows, a base
    # row or copied runs. Two files can store one hash in different forms
    # (ADR-0063), and another file's rows beside this store's would make
    # its object read as a broken delta.
    def lists?(hash : Bytes) : Bool
      !@db.query_one?("SELECT 1 FROM object_edges WHERE parent_hash = ? LIMIT 1", hash, as: Int64).nil? ||
        !@db.query_one?("SELECT 1 FROM edge_copies WHERE parent_hash = ? LIMIT 1", hash, as: Int64).nil?
    end

    # `object`'s list as another store kept it, unless this store keeps
    # rows for that hash already (`lists?`). Asked and written in the
    # caller's write window, so no other write lands between the two.
    # Answers whether it wrote. Plan 2184 FORK-OBJECTS.
    def adopt_list!(object : Stored) : Bool
      return false if lists?(object.hash)
      adopt_edges!(object)
      true
    end

    # Drops every checkpoint, and no other root. What only they reached
    # is garbage for the next `gc!`. Plan 2184 FORK-OBJECTS: a fork keeps
    # only its own tree.
    def drop_checkpoints! : Nil
      @db.exec("DELETE FROM merkle_roots WHERE kind = 'checkpoint'")
    end

    # The root named `name`, or nil when there is none.
    def root_named(name : String) : Root?
      @db.query_one?("SELECT name, hash, kind, reason, created_at FROM merkle_roots WHERE name = ?", name) do |rs|
        read_root(rs)
      end
    end

    # Every named root in the order its row was written, oldest first:
    # a root another side sends keeps that order (`SyncExchange.up`).
    # Plan 2184 SYNC-ROOTS.
    def roots_written : Array(Root)
      rows = [] of Root
      @db.query("SELECT name, hash, kind, reason, created_at FROM merkle_roots ORDER BY rowid") do |rs|
        rs.each { rows << read_root(rs) }
      end
      rows
    end

    # Names the tree at `hash` as another side named it: its name, kind and
    # time kept, and `reason` saying how it came. A name this store already
    # has keeps its own row. Answers whether it wrote. Plan 2184 SYNC-ROOTS.
    def adopt_root!(name : String, hash : String, kind : String, created_at : String,
                    reason : String = "synced") : Bool
      @db.exec(<<-SQL, name, Merkle.bin(hash), kind, reason, created_at).rows_affected > 0
        INSERT OR IGNORE INTO merkle_roots (name, hash, kind, reason, created_at)
        VALUES (:name, :hash, :kind, :reason, :created_at)
        SQL
    end

    # Drops every root but the live one and those named in `keep`.
    def drop_roots_except!(keep : Enumerable(String) = [] of String) : Nil
      @db.exec("DELETE FROM merkle_roots WHERE name <> ? AND name NOT IN (SELECT value FROM json_each(?))",
        LIVE_ROOT, keep.to_a.to_json)
    end

    # Drops every root whose reason is `reason`.
    def drop_roots_with_reason!(reason : String) : Nil
      @db.exec("DELETE FROM merkle_roots WHERE reason = ?", reason)
    end

    # Drops every pin whose name starts with `prefix`, but `except`, and
    # with `older_than` (a time as `created_at` is written) only those
    # made before it.
    def drop_pins!(prefix : String, except : String? = nil, older_than : String? = nil) : Nil
      pattern = prefix.gsub(/[\\%_]/) { |c| "\\#{c}" } + "%"
      sql = String.build do |io|
        io << "DELETE FROM merkle_roots WHERE kind = 'pin' AND name LIKE ? ESCAPE '\\'"
        io << " AND name <> ?" if except
        io << " AND created_at < ?" if older_than
      end
      args = [pattern] of DB::Any
      except.try { |e| args << e }
      older_than.try { |t| args << t }
      @db.exec(sql, args: args)
    end

    # Drops the pin `name`, and no root of another kind by that name.
    def drop_pin!(name : String) : Nil
      @db.exec("DELETE FROM merkle_roots WHERE name = ? AND kind = 'pin'", name)
    end

    # The names of every root but the live one that name the tree `hash`.
    def root_names_for(hash : String) : Array(String)
      @db.query_all(<<-SQL, Merkle.bin(hash), LIVE_ROOT, as: String)
        SELECT name FROM merkle_roots
         WHERE hash = ? AND name <> ? AND name NOT LIKE '#{ArrivalPins::PREFIX}%'
        SQL
    end

    # Points the root `name` at the tree `hash`, keeping its kind, reason,
    # time and row: a revert rewinds a pin or a consumed record to the
    # tree it named before the drain it undoes (`Checkout`). The caller
    # checks this store holds `hash`. Plan 2184 CHECKOUT-ROOTS.
    def move_root!(name : String, hash : String) : Nil
      raise Error.new("cannot move the live root this way") if name == LIVE_ROOT
      @db.exec("UPDATE merkle_roots SET hash = ? WHERE name = ?", Merkle.bin(hash), name)
    end

    # What dropping each of the roots `names` alone would let compaction
    # free: how many objects it reaches that nothing else does, and their
    # bytes, by name (plan 280 ORPHANFORKS, `Fork.held`; moved here with
    # RECORDS-3, plan 2184). A name that is no root has no entry.
    #
    # "Else" is what `REACHABLE_CTE` starts from, less the one root: every
    # other root, the open merge conflicts' trees and the versions the note
    # log keeps (ADR-0067). Until FORK-HELD-PARITY (plan 2184) it left the
    # note log out, so a fork whose note had since been edited counted the
    # old version as freed, and compaction kept it. Read only.
    #
    # One statement for all the names, so it sees one moment and costs one
    # walk however many there are: what every other root reaches is walked
    # once, then what only the named ones reach, and an object two of them
    # reach is counted for neither. It was two walks of the store a name,
    # 33 s for ten forks of a 642 MB notebook.
    def held_only_by(names : Array(String)) : Hash(String, {Int64, Int64})
      sizes = {} of String => {Int64, Int64}
      return sizes if names.empty?
      marks = (["?"] * names.size).join(", ")
      @db.query_each(<<-SQL, args: names + names + names) do |rs|
        WITH RECURSIVE
        others(hash) AS (
            SELECT hash FROM merkle_roots WHERE name NOT IN (#{marks})
            UNION
            SELECT base_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded') AND base_hash IS NOT NULL
            UNION
            SELECT mine_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded') AND mine_hash IS NOT NULL
            UNION
            SELECT theirs_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded')
            UNION
            SELECT version FROM note_log WHERE version IS NOT NULL
            UNION
            SELECT guidance_hash FROM guidance_acceptance
            UNION
            SELECT guidance_hash FROM guidance_writes
            UNION
            SELECT merged_root FROM (#{RESULT_ROOTS})
            UNION
            SELECT e.child_hash FROM object_edges e JOIN others r ON e.parent_hash = r.hash
        ),
        mine(hash, root) AS (
            SELECT hash, name FROM merkle_roots WHERE name IN (#{marks}) AND hash NOT IN (SELECT hash FROM others)
            UNION
            SELECT e.child_hash, m.root FROM object_edges e JOIN mine m ON e.parent_hash = m.hash
            WHERE e.child_hash NOT IN (SELECT hash FROM others)
        ),
        alone(hash, root) AS (SELECT hash, min(root) FROM mine GROUP BY hash HAVING count(*) = 1),
        sizes(root, objects, bytes) AS (
            SELECT a.root, count(*), sum(o.size) FROM alone a JOIN objects o ON o.hash = a.hash GROUP BY a.root
        )
        SELECT r.name, coalesce(s.objects, 0), coalesce(s.bytes, 0)
        FROM merkle_roots r LEFT JOIN sizes s ON s.root = r.name
        WHERE r.name IN (#{marks})
        SQL
        sizes[rs.read(String)] = {rs.read(Int64), rs.read(Int64)}
      end
      sizes
    end

    # `#held_only_by` of one root; nothing when there is no such root.
    def held_only_by(name : String) : {Int64, Int64}
      held_only_by([name])[name]? || {0_i64, 0_i64}
    end
  end
end
