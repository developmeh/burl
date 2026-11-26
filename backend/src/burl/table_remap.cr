require "burl-md"

module Burl
  # Plan 1009, TABLE-REMAP and TABLE-REMAP-GUARD: what an import merges
  # for a table whose columns a copy moved.
  #
  # A table row is one line, and the import merges a line as text
  # (`Import::Pass#merge_rows`). When one copy moved a table's columns,
  # every line of that table changed on that copy, and a row the other
  # copy added or rewrote is still spelled in the old order. Merged as
  # text, it lands under the new header and says something wrong, asking
  # nothing (TABLE-DRAG's probe C3, frame M3 on review 1057). Paul's
  # ruling there, verbatim: *"After the import re-maps a row by header
  # name, so M3 cannot happen; rows now (recommended)"*.
  #
  # So before the line tiers run, every line of such a table, on base and
  # on both copies, is laid out in one column order by column identity,
  # and the tiers then compare like with like: a cell one copy edited is a
  # one-sided change again, and merges as one (probe C2), and only a cell
  # both copies changed asks.
  #
  # ## Column identity
  #
  # A column is known by its header name. A copy that renamed a column
  # without moving or adding anything keeps it known by its place, so
  # home's "Owned by" in Owner's place is Owner, renamed (the probe's
  # G4). A name base does not have is a column that copy added.
  #
  # ## The order the table ends in (burl-coordinator's ruling, 2026-11-01)
  #
  # The moved copy's order, with each added column after the column to
  # its left on the copy that added it, or last when it was last there;
  # a cell a row lacks for a column new to it is empty (G2, G3). When both
  # copies moved the columns, home's order stands, the copy's rows are
  # put into it, and the note is reported as declined, as two different
  # line orders are (#357; the ruling's words: "That's an order, so no
  # content is lost and the precedent fits"). The same move on both
  # copies needs nothing.
  #
  # ## Left to the line merge, as before
  #
  # A table no copy moved; base's columns with two of one name; a column
  # removed by either copy, or renamed by the copy that also moved or
  # added, or the same new name added by both: where identity cannot say
  # which cell goes where, what to do is Paul's question on plan 1009
  # (note 1087). And line by line, a line any side holds with formatting
  # spans (offsets a reorder would point at other words), without one
  # cell per column, or with no closing pipe where a column is added
  # (`TableSource.layout` refuses both), or outside that side's table.
  module TableRemap
    # One side's lines in order: stable id, text and rich spans.
    alias Line = {String, String, String?}

    # A column: base's index for one base had, the name for a new one.
    alias Id = Int32 | String

    # The cells a laid-out row lost: which side wrote the row, and for each
    # removed column its index in base, its name and the cell's source.
    record Held, side : Symbol, cells : Array({Int32, String, String})

    # Texts to merge in place of each side's, by line stable id, and
    # whether home's column order was kept over the copy's.
    class Plan
      getter base = {} of String => String
      getter mine = {} of String => String
      getter theirs = {} of String => String
      property declined = false
      # Added rows holding text in a removed column, by line stable id
      # (TABLE-REMAP-REMOVED): the row was rewritten without the column,
      # and each cell dropped is a question for `Import` to queue.
      getter held = {} of String => Held

      def empty? : Bool
        mine.empty? && theirs.empty?
      end
    end

    # One side of a table: its lines, the table read from them, and each
    # of its columns' identities.
    private record Side, lines : Array(Line), table : BurlMd::Table, ids : Array(Id)

    def self.plan(base : Array(Line), mine : Array(Line), theirs : Array(Line)) : Plan
      result = Plan.new
      return result if base.empty?
      base_tables = tables_by_header(base)
      return result if base_tables.empty?
      mine_tables = tables_by_header(mine)
      their_tables = tables_by_header(theirs)
      base_tables.each do |header_sid, base_table|
        mine_table = mine_tables[header_sid]?
        their_table = their_tables[header_sid]?
        next unless mine_table && their_table
        names = base_table.header
        next unless names.uniq.size == names.size
        next if drop_empty_removed_cells(names, {base, base_table}, {mine, mine_table}, {theirs, their_table}, result)
        mine_ids = identities(names, mine_table.header) || next
        their_ids = identities(names, their_table.header) || next
        mine_moved = moved?(mine_ids)
        theirs_moved = moved?(their_ids)
        # A table no copy moved is laid out only when one copy added a
        # column and a row needs its cells matched by name: one both
        # copies changed, or one a copy added while the other inserted a
        # column before the last (the row would land a cell short, under
        # the wrong name). Every other row stays as the line merge writes it.
        unless mine_moved || theirs_moved
          next unless added?(mine_ids) || added?(their_ids)
          next unless collided_row?(base_table, base, mine, theirs) ||
                      ((inserted_before_last?(mine_ids) || inserted_before_last?(their_ids)) &&
                      row_added?(base, mine_table, mine, their_table, theirs))
        end
        next if rival_renames?(names, {mine_ids, mine_table.header}, {their_ids, their_table.header})
        order = theirs_moved && !mine_moved ? their_ids : mine_ids
        columns = columns(names, order, {mine_ids, mine_table.header}, {their_ids, their_table.header}) || next
        sides = {
          Side.new(base, base_table, (0...names.size).map(&.as(Id))),
          Side.new(mine, mine_table, mine_ids),
          Side.new(theirs, their_table, their_ids),
        }
        lay_out(sides, columns, {result.base, result.mine, result.theirs})
        result.declined = true if mine_moved && theirs_moved && known(mine_ids) != known(their_ids)
      end
      result
    end

    # One copy removed columns and changed nothing else of the header; the
    # other still has them. A row the other copy added there has a cell
    # for each removed column, under the names the merged header no longer
    # has (TABLE-DRAG's M3, probe X3). The row is rewritten without them, so
    # each cell sits under its own name (plan 1009, TABLE-REMAP-REMOVED).
    # A removed column's cell with text in it is recorded in `Plan#held`,
    # and `Import` queues it as a cell conflict (review 1823, N1 and N2).
    # A row base holds is never touched here, because the other
    # copy's edit to its cell is `TableCells.removed_cell_written?`'s.
    #
    # True when this table is a removal and so was handled here.
    private def self.drop_empty_removed_cells(names : Array(String),
                                              base : {Array(Line), BurlMd::Table},
                                              mine : {Array(Line), BurlMd::Table},
                                              theirs : {Array(Line), BurlMd::Table},
                                              result : Plan) : Bool
      if mine[1].header == names && theirs[1].header != names
        kept, removed, out, kept_is_mine = mine, theirs, result.mine, true
      elsif theirs[1].header == names && mine[1].header != names
        kept, removed, out, kept_is_mine = theirs, mine, result.theirs, false
      else
        return false
      end
      return false unless removed[1].header == names.select { |name| removed[1].header.includes?(name) }
      gone = (0...names.size).reject { |i| removed[1].header.includes?(names[i]) }
      return false if gone.empty?
      base_sids = base[0].to_set(&.[0])
      kept[1].rows.each do |row|
        sid, text, spans = kept[0][row.line]
        next if base_sids.includes?(sid) || spans
        ranges = BurlMd::TableSource.cells(text)
        next unless ranges.size == names.size
        pieces = (0...names.size).reject { |i| gone.includes?(i) }.map { |i| text[ranges[i][0]...ranges[i][1]] }
        out[sid] = "#{text[0...ranges.first[0]]}#{pieces.join('|')}#{text[ranges.last[1]..]}"
        written = gone.compact_map do |i|
          cell = text[ranges[i][0]...ranges[i][1]].strip
          {i, names[i], cell} unless cell.empty?
        end
        result.held[sid] = Held.new(kept_is_mine ? :mine : :theirs, written) unless written.empty?
      end
      true
    end

    # Every top-level table in *lines*, by its header line's stable id.
    private def self.tables_by_header(lines : Array(Line)) : Hash(String, BurlMd::Table)
      body = lines.map(&.[1]).join('\n')
      BurlMd.tables(body).to_h { |table| {lines[table.line][0], table} }
    end

    # Each of *header*'s columns as base's index, or its name when base
    # has no such column. Nil when a base column is gone and is not one
    # renamed in place, or the header names one column twice.
    private def self.identities(names : Array(String), header : Array(String)) : Array(Id)?
      return nil unless header.uniq.size == header.size
      ids = header.map { |name| names.index(name) || name }.map(&.as(Id))
      missing = (0...names.size).to_a - known(ids)
      return ids if missing.empty?
      return nil unless header.size == names.size
      header.each_index do |i|
        next if header[i] == names[i]
        return nil unless ids[i].is_a?(String) && missing.includes?(i)
        ids[i] = i
      end
      ids
    end

    private def self.known(ids : Array(Id)) : Array(Int32)
      ids.compact_map(&.as?(Int32))
    end

    private def self.moved?(ids : Array(Id)) : Bool
      known(ids) != known(ids).sort
    end

    # A column this copy added: a name base does not have, so no row of
    # the other copy has a cell for it (plan 1009, TABLE-HEADER).
    private def self.added?(ids : Array(Id)) : Bool
      ids.any?(String)
    end

    # A column this copy added with a base column to its right.
    private def self.inserted_before_last?(ids : Array(Id)) : Bool
      ids.each_with_index.any? { |id, k| id.is_a?(String) && !known(ids[(k + 1)..]).empty? }
    end

    # Some copy holds a row of the table that base does not.
    private def self.row_added?(base : Array(Line), mine_table : BurlMd::Table, mine : Array(Line),
                                their_table : BurlMd::Table, theirs : Array(Line)) : Bool
      held = base.to_set(&.[0])
      mine_table.rows.any? { |row| !held.includes?(mine[row.line][0]) } ||
        their_table.rows.any? { |row| !held.includes?(theirs[row.line][0]) }
    end

    # Some row of the table that base holds was changed on both copies, to
    # different texts: the row `TableCells` would otherwise read by
    # position, with a cell count that differs between the copies.
    private def self.collided_row?(base_table : BurlMd::Table,
                                   base : Array(Line), mine : Array(Line), theirs : Array(Line)) : Bool
      texts = [base, mine, theirs].map { |lines| lines.to_h { |(sid, text, _)| {sid, text} } }
      base_table.rows.any? do |row|
        sid = base[row.line][0]
        b, m, t = texts[0][sid]?, texts[1][sid]?, texts[2][sid]?
        !!(b && m && t && m != b && t != b && m != t)
      end
    end

    # Both copies gave one base column a name each, and the names differ:
    # which is right is not for the import to say, so the table is left
    # to the line merge. `#columns` takes one copy's rename only, which
    # was enough while a copy had to move to be laid out.
    private def self.rival_renames?(names : Array(String), *sides : {Array(Id), Array(String)}) : Bool
      renamed = sides.map do |(ids, header)|
        ids.each_with_index.compact_map { |id, k| id.is_a?(Int32) && header[k] != names[id] ? {id, header[k]} : nil }.to_a
      end
      renamed[0].any? { |(id, name)| renamed[1].any? { |(other, other_name)| other == id && other_name != name } }
    end

    # The table's columns after the merge, each with its header name:
    # base's in *order*'s sequence, named as the copy that renamed one
    # names it, then each copy's new columns where that copy put them.
    # Nil when the result would name two columns alike: both copies added
    # a column of one name.
    private def self.columns(names : Array(String), order : Array(Id),
                             *sides : {Array(Id), Array(String)}) : Array({Id, String})?
      result = known(order).map do |i|
        # Both copies renaming one column differently is refused in
        # `.plan` (`#rival_renames?`), so at most one name differs.
        renamed = sides.map { |(ids, header)| header[ids.index!(i)] }.find { |name| name != names[i] }
        {i.as(Id), renamed || names[i]}
      end
      sides.each do |(ids, header)|
        ids.each_with_index do |id, k|
          next unless id.is_a?(String)
          if known(ids[(k + 1)..]).empty?
            result << {id.as(Id), header[k]}
          else
            left = known(ids[0...k]).last?
            at = left ? result.index! { |(c, _)| c == left } + 1 : 0
            result.insert(at, {id.as(Id), header[k]})
          end
        end
      end
      return nil unless result.map(&.[1]).uniq!.size == result.size
      result
    end

    # Every line of the table on base and both copies, laid out in
    # *columns*. A line is laid out on all three or on none: one that any
    # side holds with spans, without one cell per column, or outside its
    # table is left as it is everywhere.
    private def self.lay_out(sides : {Side, Side, Side}, columns : Array({Id, String}),
                             outs : {Hash(String, String), Hash(String, String), Hash(String, String)}) : Nil
      places = sides.map do |side|
        table = side.table
        ([table.line, table.line + 1] + table.rows.map(&.line)).to_h { |index| {side.lines[index][0], index} }
      end
      holders = sides.map { |side| side.lines.map(&.[0]).to_set }
      sids = places.flat_map(&.keys).uniq!
      sids.each do |sid|
        laid = sides.map_with_index do |side, s|
          next nil unless holders[s].includes?(sid)
          index = places[s][sid]? || break
          laid_line(side, index, columns) || break
        end
        next unless laid.is_a?(Tuple)
        laid.each_with_index do |text, s|
          outs[s][sid] = text if text && text != sides[s].lines[places[s][sid]][1]
        end
      end
    end

    # One line of *side* in *columns*: the header gains a new column's
    # name, the delimiter `---`, and a row an empty cell.
    private def self.laid_line(side : Side, index : Int32, columns : Array({Id, String})) : String?
      _, text, spans = side.lines[index]
      return nil if spans
      picks = columns.map do |(id, name)|
        side.ids.index(id) || (index == side.table.line ? name : index == side.table.line + 1 ? "---" : "")
      end
      BurlMd::TableSource.layout(text, picks.map(&.as(Int32 | String)))
    end
  end
end
