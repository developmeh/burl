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

    # Texts to merge in place of each side's, by line stable id, and
    # whether home's column order was kept over the copy's.
    class Plan
      getter base = {} of String => String
      getter mine = {} of String => String
      getter theirs = {} of String => String
      property declined = false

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
        mine_ids = identities(names, mine_table.header) || next
        their_ids = identities(names, their_table.header) || next
        mine_moved = moved?(mine_ids)
        theirs_moved = moved?(their_ids)
        next unless mine_moved || theirs_moved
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

    # The table's columns after the merge, each with its header name:
    # base's in *order*'s sequence, named as the copy that renamed one
    # names it, then each copy's new columns where that copy put them.
    # Nil when the result would name two columns alike: both copies added
    # a column of one name.
    private def self.columns(names : Array(String), order : Array(Id),
                             *sides : {Array(Id), Array(String)}) : Array({Id, String})?
      result = known(order).map do |i|
        # Only a copy that moved nothing renames in place, and nothing is
        # laid out unless a copy moved, so at most one copy renamed it.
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
