module Burl
  # Which column a table cell conflict asks about, named from the drain's
  # own tree and found in the live table (plan 1009 backlog, 2026-11-20).
  # Kept beside `conflicts.cr` rather than in it, for the file-size rule.
  module Conflicts
    # `#live_table_rows`, read on *q*: `#cell_line` reads inside
    # `#resolve!`'s window, on its connection.
    private def self.live_table_rows(q : DB::Database | DB::Connection, note_sid : String) : Hash(String, TableCells::Row)
      lines = [] of {String, String}
      q.query(<<-SQL, note_sid) do |rs|
          SELECT b.stable_id, b.text FROM blocks b JOIN notes n ON n.id = b.note_id
          WHERE n.stable_id = :sid ORDER BY b.ordinal
          SQL
        rs.each { lines << {rs.read(String), rs.read(String)} }
      end
      TableCells.rows(lines)
    end

    # The body rows of the note's tables as the drain *import_id* wrote
    # them, read from its merged tree (`imports.merged_root`), by line
    # stable id. A cell conflict is stored by the cell's index, and this
    # is what names the column that index meant then (plan 1009 backlog,
    # 2026-11-20).
    #
    # Nil when that cannot be known: the import has no merged tree, or
    # an object on the way to the note has been collected. Nothing pins a
    # merged tree for its conflicts (`Merkle::REACHABLE_CTE` keeps their
    # three line objects and the history roots, which are pruned), so
    # after a compaction this is nil, and `#cell_line` refuses.
    private def self.drain_table_rows(db : Database, import_id : String, note_sid : String) : Hash(String, TableCells::Row)?
      root = db.db.query_one?("SELECT merged_root FROM imports WHERE import_id = :id", import_id, as: Bytes?)
      return nil unless root
      store = db.merkle
      hex = Merkle.hex(root)
      return nil unless store.object(hex)
      queue = store.root_children(hex)
      while hash = queue.pop?
        note = store.note_object?(hash) || return nil
        if note.stable_id == note_sid
          blocks = store.block_objects?(note) || return nil
          return TableCells.rows(blocks.map { |b| {b.stable_id, b.text} })
        end
        queue.concat(note.children)
      end
      nil
    rescue Merkle::Error
      nil
    end

    # Where the column the drain's *cell* named is in the live row's
    # table, or nil when that is not known: no drain row, no live row,
    # the column gone, or a name the drain's header or the live one
    # repeats. A repeated name says nothing about which, so it is found
    # by place only while the header is exactly the drain's.
    private def self.live_index(drain : TableCells::Row?, live : TableCells::Row?, cell : Int32) : Int32?
      return nil unless drain && live
      name = drain.header[cell]? || return nil
      if drain.header.count(name) == 1 && live.header.count(name) == 1
        live.header.index(name)
      elsif live.header == drain.header
        cell
      end
    end

    # A cell row's neighbours the drain merged, by column name: those
    # whose value only the copy changed, then those only home changed.
    # A cell the same drain queued for this row is in neither list,
    # answered or not: both copies changed it, which neither test passes.
    private def self.merged_cells(cell : Int32,
                                  base : String?, mine : String?, theirs : String,
                                  row : TableCells::Row?) : {Array(String), Array(String)}
      from_theirs = [] of String
      from_mine = [] of String
      return {from_theirs, from_mine} unless base && mine
      BurlMd::TableSource.cell_count(base).times do |i|
        next if i == cell
        b = BurlMd::TableSource.cell(base, i)
        m = BurlMd::TableSource.cell(mine, i)
        t = BurlMd::TableSource.cell(theirs, i)
        name = row ? TableCells.column(row, i) : "column #{i + 1}"
        if b == m && b != t
          from_theirs << name
        elsif b == t && b != m
          from_mine << name
        end
      end
      {from_theirs, from_mine}
    end
  end
end
