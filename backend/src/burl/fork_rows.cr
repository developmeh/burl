require "db"
require "./database"
require "./write_transaction"

module Burl
  # The fork's rows into home, `ADOPT_CHUNK` rows to a transaction with a
  # `Fiber.yield` between, for `Fork.adopt!` (fork.cr).
  module Fork
    private def self.copy_rows(home : Database, fork : Database, select_sql : String, insert_sql : String, chunk : Int32,
                               & : DB::ResultSet -> Array(DB::Any)) : Nil
      batch = [] of Array(DB::Any)
      fork.db.query(select_sql) do |rs|
        rs.each do
          batch << (yield rs)
          if batch.size >= chunk
            insert_batch(home, insert_sql, batch)
            Fiber.yield
          end
        end
      end
      insert_batch(home, insert_sql, batch)
    end

    # One object's stored list: its `object_edges` rows and its copied runs.
    private alias StoredList = {Bytes, Array({Int64, Bytes}), Array({Int64, Int64, Int64})}

    # The fork's lists into home, a chunk of whole lists per transaction
    # with a `Fiber.yield` between, as `.copy_rows` does for objects.
    #
    # **A list is copied only when home stores no rows for that hash.** Two
    # files can store one hash in different forms (ADR-0063), and the
    # fork's rows beside home's would make home's object read as a broken
    # delta. Home can write in any yield, so the question is asked inside
    # the transaction that writes, and no list is split across two.
    private def self.copy_lists(home : Database, fork : Database, chunk : Int32) : Nil
      copies = {} of String => Array({Int64, Int64, Int64})
      if fork.db.query_one?("SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'edge_copies'", as: Int64)
        fork.db.query("SELECT parent_hash, seq, base_seq, len FROM edge_copies") do |rs|
          rs.each do
            (copies[rs.read(Bytes).hexstring] ||= [] of {Int64, Int64, Int64}) << {rs.read(Int64), rs.read(Int64), rs.read(Int64)}
          end
        end
      end
      batch = [] of StoredList
      rows = 0
      current = nil.as(Bytes?)
      edges = [] of {Int64, Bytes}
      fork.db.query("SELECT parent_hash, seq, child_hash FROM object_edges ORDER BY parent_hash, seq") do |rs|
        rs.each do
          parent = rs.read(Bytes)
          unless current == parent
            if from = current
              batch << {from, edges, copies[from.hexstring]? || [] of {Int64, Int64, Int64}}
              rows += edges.size
              if rows >= chunk
                insert_lists(home, batch)
                rows = 0
                Fiber.yield
              end
            end
            current = parent
            edges = [] of {Int64, Bytes}
          end
          edges << {rs.read(Int64), rs.read(Bytes)}
        end
      end
      if from = current
        batch << {from, edges, copies[from.hexstring]? || [] of {Int64, Int64, Int64}}
      end
      insert_lists(home, batch)
    end

    private def self.insert_lists(home : Database, batch : Array(StoredList)) : Nil
      return if batch.empty?
      WriteTransaction.open(home.db) do |conn|
        batch.each { |list| insert_list(conn, list) }
      end
      batch.clear
    end

    # Writes one list, unless home already stores rows for that hash.
    private def self.insert_list(conn : DB::Connection, list : StoredList) : Nil
      parent, edges, copies = list
      return if conn.query_one?("SELECT 1 FROM object_edges WHERE parent_hash = ? LIMIT 1", parent, as: Int64)
      return if conn.query_one?("SELECT 1 FROM edge_copies WHERE parent_hash = ? LIMIT 1", parent, as: Int64)
      edges.each do |(seq, child)|
        conn.exec("INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES (?, ?, ?)", parent, seq, child)
      end
      copies.each do |(seq, start, len)|
        conn.exec("INSERT INTO edge_copies (parent_hash, seq, base_seq, len) VALUES (?, ?, ?, ?)", parent, seq, start, len)
      end
    end

    private def self.insert_batch(home : Database, sql : String, batch : Array(Array(DB::Any))) : Nil
      return if batch.empty?
      WriteTransaction.open(home.db) do |conn|
        batch.each { |row| conn.exec(sql, args: row) }
      end
      batch.clear
    end
  end
end
