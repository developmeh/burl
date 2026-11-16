require "burl-md"

module Burl
  # A markdown table row merged cell by cell, three ways (plan 1009,
  # TABLE-RESOLVE). A row is one line, so the import would otherwise merge
  # it as text: two edits to one cell would queue the whole row, and
  # choosing a side would take or drop that side's edits to every other
  # cell of it (`table_merge_spec.cr`, the example pinned before this
  # slice). Here a cell is the unit: a cell one copy changed is kept, a
  # cell both changed to one value is kept, and only a cell both changed
  # differently is a conflict, asked about on its own (Paul, 2026-10-31,
  # review 1034: R2, and R3a for two cells of one row).
  #
  # A cell both copies changed is compared as a whole value. Merged as
  # text, two edits inside one cell can compose into a value neither copy
  # wrote ("2026-11-07" edited to "2026-12-07" and to "2026-11-08" gives
  # "2026-12-08").
  module TableCells
    # The row as merged: home's line with every cell only the copy changed
    # spliced in, in the copy's own spelling. `conflicts` are the cells
    # both copies changed to different values, which keep home's text;
    # `from_theirs` are the cells taken from the copy.
    record Merged, text : String, conflicts : Array(Int32), from_theirs : Array(Int32)

    # Nil when the three lines cannot be merged by cell: a side has a
    # different number of cells (R4: the copies' columns differ), or the
    # text outside the cells differs, such as a closing pipe one side
    # added. The caller merges those as a whole line.
    def self.merge(base : String, mine : String, theirs : String) : Merged?
      b = BurlMd::TableSource.cells(base)
      m = BurlMd::TableSource.cells(mine)
      t = BurlMd::TableSource.cells(theirs)
      return nil if b.empty? || b.size != m.size || b.size != t.size
      frame = frame(base, b)
      return nil unless frame == frame(mine, m) && frame == frame(theirs, t)

      text = mine
      conflicts = [] of Int32
      from_theirs = [] of Int32
      # Right to left, so a splice never moves a range still to be used.
      # Who changed a cell is decided on its value, without the spaces
      # around it: burl's own writers respell a cell's padding
      # (`TableSource.replace`), so re-setting a hand-padded cell to the
      # value it holds is no edit, and must not collide with a real edit
      # on the other copy (burl-support's F1, 2026-11-16). A cell taken
      # from the copy keeps the copy's spelling.
      (b.size - 1).downto(0) do |i|
        base_cell = slice(base, b[i])
        mine_cell = slice(mine, m[i])
        theirs_cell = slice(theirs, t[i])
        next if mine_cell == theirs_cell
        base_value, mine_value, theirs_value = base_cell.strip, mine_cell.strip, theirs_cell.strip
        next if mine_value == theirs_value && base_cell != mine_cell
        if base_value == mine_value && (base_value != theirs_value || base_cell == mine_cell)
          text = "#{text[0...m[i][0]]}#{theirs_cell}#{text[m[i][1]..]}"
          from_theirs << i
        elsif base_value != theirs_value && mine_value != theirs_value
          conflicts << i
        end
      end
      Merged.new(text, conflicts.reverse, from_theirs.reverse)
    end

    # The line with every cell emptied: its pipes and whatever sits
    # outside them.
    private def self.frame(line : String, cells : Array({Int32, Int32})) : String
      String.build do |io|
        at = 0
        cells.each do |(from, to)|
          io << line[at...from]
          at = to
        end
        io << line[at..]
      end
    end

    private def self.slice(line : String, range : {Int32, Int32}) : String
      line[range[0]...range[1]]
    end

    # One body row of a top-level table: its header's names and the row's
    # first cell, which the preview and the dialog name the row by (R1,
    # R2).
    record Row, header : Array(String), label : String

    # The body rows of top-level tables in one side's lines (stable id
    # and text, in order), by stable id.
    def self.rows(lines : Array({String, String})) : Hash(String, Row)
      result = {} of String => Row
      return result unless lines.any? { |(_, text)| text.includes?('|') }
      BurlMd.tables(lines.map(&.[1]).join('\n')).each do |table|
        table.rows.each do |row|
          result[lines[row.line][0]] = Row.new(table.header, BurlMd::TableSource.cell(row.raw, 0) || "")
        end
      end
      result
    end

    # How the preview and the dialog name one cell: `row v1.69.0: Owner`
    # (R1). A cell past the header's last column is named by its place.
    def self.label(row : Row, cell : Int32) : String
      "row #{row.label}: #{column(row, cell)}"
    end

    def self.column(row : Row, cell : Int32) : String
      row.header[cell]? || "column #{cell + 1}"
    end
  end
end
