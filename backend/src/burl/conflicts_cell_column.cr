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

    # The row as it is now with one cell set to `text`, which is source
    # (escaped already). Only that cell changes: the drain already merged
    # the row's other cells, and home may have edited them since (R2:
    # "Choosing changes Owner only.").
    #
    # The cell is stored by its index at the drain, and a later move of
    # the table's columns (by hand, or by an import's `TableRemap`) makes
    # that index name another column. So the column is named from the
    # drain's own tree and found by that name in the live table
    # (`#live_index`). Before 2026-11-20 the index was used as it stood,
    # guarded by value only, and a move that left an equal value there
    # (two empty cells) wrote theirs under the moved-in column (plan 1009
    # backlog; burl-support's F2, 2026-11-16).
    #
    # Refused, rather than written by position, when that column cannot
    # be found: the drain's tree is no longer kept (a compaction collects
    # it), or the column is gone or its name is repeated. Then, as
    # before, refused unless the cell still holds the value home's row
    # had at the drain: home editing it since is shown as mine, and the
    # row is the person's to edit by hand.
    private def self.cell_line(db : Database, conn : DB::Connection, row : Pending, cell : Int32,
                               text : String) : String
      live = conn.query_one?("SELECT text FROM blocks WHERE stable_id = :sid", row.block_stable_id, as: String)
      raise Error.new("conflict #{row.id} is about a table row this note no longer holds") unless live
      drain_row = drain_table_rows(db, row.import_id, row.note_stable_id).try(&.[row.block_stable_id]?)
      column = row.column || "cell #{cell + 1}"
      unless drain_row
        raise Error.new("the import's own copy of this table is no longer kept, so which column #{column} " \
                        "was cannot be checked. Edit the row by hand, then keep mine to retire this conflict")
      end
      at = live_index(drain_row, live_table_rows(conn, row.note_stable_id)[row.block_stable_id]?, cell)
      unless at
        raise Error.new("#{column} is no longer a column of this table, or its name is repeated. " \
                        "Edit the row by hand, then keep mine to retire this conflict")
      end
      drained = conn.query_one?("SELECT mine_hash FROM merge_conflicts WHERE id = :id", row.id, as: Bytes?)
      at_drain = drained.try { |h| BurlMd::TableSource.cell(db.merkle.block_object(Merkle.hex(h)).text, cell) }
      now = BurlMd::TableSource.cell(live, at)
      unless now && now == at_drain
        found = now ? "now reads #{now.inspect}" : "is gone"
        raise Error.new("#{column} in this row #{found}, not #{at_drain.inspect} as the import left it: " \
                        "home has edited that cell since. Edit the row by hand, " \
                        "then keep mine to retire this conflict")
      end
      BurlMd::TableSource.replace(live, at, text).not_nil!
    end
  end
end
