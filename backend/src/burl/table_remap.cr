require "burl-md"

module Burl
  # Plan 1009, TABLE-REMAP: what an import merges for a table whose
  # columns one copy moved.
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
  # So before the line tiers run, each such row is put into the new order
  # by header name, and so is its base, so the tiers compare like with
  # like: a cell the other copy edited is a one-sided change again, and
  # merges as one (probe C2), and only a cell both copies changed asks.
  #
  # ## When a table counts as moved
  #
  # Matched by its header line's stable id, which all three sides must
  # hold. One side's header names are base's in another order, the other
  # side's are base's exactly, and base's are all different. Anything
  # else is left to the line merge as before: both sides moved (the same
  # move merges whole; different ones queue the header), a column added,
  # removed or renamed alongside the move, or two columns of one name,
  # where a name cannot say which cell goes where.
  #
  # ## Which rows
  #
  # On the side that did not move: every line of the table, delimiter
  # row included, that it added or changed from base. A line it left
  # alone needs nothing, since the moved side's version of it is taken.
  # A row is left as it is when it or its base has formatting spans
  # (offsets into the text that a reorder would point at other words) or
  # does not have one cell per column (`TableSource.reorder` refuses).
  module TableRemap
    # One side's lines in order: stable id, text and rich spans.
    alias Line = {String, String, String?}

    # Texts to merge in place of each side's, by line stable id. `base`
    # holds the reordered base of every row in `mine` or `theirs` that
    # base had.
    record Plan,
      base : Hash(String, String),
      mine : Hash(String, String),
      theirs : Hash(String, String) do
      def empty? : Bool
        mine.empty? && theirs.empty?
      end
    end

    def self.plan(base : Array(Line), mine : Array(Line), theirs : Array(Line)) : Plan
      result = Plan.new({} of String => String, {} of String => String, {} of String => String)
      return result if base.empty?
      base_tables = tables_by_header(base)
      return result if base_tables.empty?
      mine_tables = tables_by_header(mine)
      their_tables = tables_by_header(theirs)
      base_by = base.to_h { |(sid, text, spans)| {sid, {text, spans}} }
      base_tables.each do |header_sid, base_table|
        mine_table = mine_tables[header_sid]?
        their_table = their_tables[header_sid]?
        next unless mine_table && their_table
        names = base_table.header
        next unless names.uniq.size == names.size
        if mine_table.header == names && moved?(names, their_table.header)
          remap(order(names, their_table.header), mine, mine_table, base_by, result.mine, result.base)
        elsif their_table.header == names && moved?(names, mine_table.header)
          remap(order(names, mine_table.header), theirs, their_table, base_by, result.theirs, result.base)
        end
      end
      result
    end

    # Every top-level table in *lines*, by its header line's stable id.
    private def self.tables_by_header(lines : Array(Line)) : Hash(String, BurlMd::Table)
      body = lines.map(&.[1]).join('\n')
      BurlMd.tables(body).to_h { |table| {lines[table.line][0], table} }
    end

    private def self.moved?(names : Array(String), other : Array(String)) : Bool
      other != names && other.sort == names.sort
    end

    # Cell `j` of a reordered row is cell `order[j]` of the old one.
    private def self.order(old : Array(String), new : Array(String)) : Array(Int32)
      new.map { |name| old.index!(name) }
    end

    private def self.remap(order : Array(Int32), lines : Array(Line), table : BurlMd::Table,
                           base_by : Hash(String, {String, String?}),
                           out_side : Hash(String, String), out_base : Hash(String, String)) : Nil
      ([table.line + 1] + table.rows.map(&.line)).each do |index|
        sid, text, spans = lines[index]
        base = base_by[sid]?
        next if base && base[0] == text
        next if spans || base.try(&.[1])
        reordered = BurlMd::TableSource.reorder(text, order) || next
        if base
          out_base[sid] = BurlMd::TableSource.reorder(base[0], order) || next
        end
        out_side[sid] = reordered
      end
    end
  end
end
