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

      base_cells = BurlMd::TableSource.texts(base, b)
      mine_cells = BurlMd::TableSource.texts(mine, m)
      their_cells = BurlMd::TableSource.texts(theirs, t)
      taken = {} of Int32 => String
      conflicts = [] of Int32
      from_theirs = [] of Int32
      # Who changed a cell is decided on its value, without the spaces
      # around it: burl's own writers respell a cell's padding
      # (`TableSource.replace`), so re-setting a hand-padded cell to the
      # value it holds is no edit, and must not collide with a real edit
      # on the other copy (burl-support's F1, 2026-11-16). A cell taken
      # from the copy keeps the copy's spelling.
      (b.size - 1).downto(0) do |i|
        base_cell, mine_cell, theirs_cell = base_cells[i], mine_cells[i], their_cells[i]
        next if mine_cell == theirs_cell
        base_value, mine_value, theirs_value = base_cell.strip, mine_cell.strip, theirs_cell.strip
        next if mine_value == theirs_value && base_cell != mine_cell
        if base_value == mine_value && (base_value != theirs_value || base_cell == mine_cell)
          taken[i] = theirs_cell
          from_theirs << i
        elsif base_value != theirs_value && mine_value != theirs_value
          conflicts << i
        end
      end
      Merged.new(splice(mine, m, taken), conflicts.reverse, from_theirs.reverse)
    end

    # One copy removed columns from a table and the other changed what a
    # row holds in one of them (plan 1009, TABLE-REMAP-REMOVED; Paul,
    # review 1611, ruled the row asks). The header names say it: one copy
    # kept base's header, the other's is base's with names left out and
    # nothing else different, and the row's cell under a left-out name
    # differs on the copy that kept the column.
    #
    # Merged as text, such a row either asks (the cell had text) or
    # composes two cells into one neither copy wrote (it was empty, so
    # the removal and the typing touch neighbouring characters). Either
    # way the answer is the whole row: the remover's line has no cell
    # for the other copy's text to be merged into.
    def self.removed_cell_written?(base : String, mine : String, theirs : String,
                                   base_header : Array(String), mine_header : Array(String),
                                   their_header : Array(String)) : Bool
      return false unless base_header.uniq.size == base_header.size
      if mine_header == base_header && their_header != base_header
        kept, removed_header = mine, their_header
      elsif their_header == base_header && mine_header != base_header
        kept, removed_header = theirs, mine_header
      else
        return false
      end
      return false unless removed_header == base_header.select { |name| removed_header.includes?(name) }
      gone = (0...base_header.size).reject { |i| removed_header.includes?(base_header[i]) }
      return false if gone.empty?
      b = BurlMd::TableSource.cells(base)
      k = BurlMd::TableSource.cells(kept)
      return false unless b.size == base_header.size && k.size == base_header.size
      was = BurlMd::TableSource.texts(base, b)
      now = BurlMd::TableSource.texts(kept, k)
      gone.any? { |i| was[i].strip != now[i].strip }
    end

    # A cell conflict for an added row with text in a column the other copy
    # removed (plan 1009, TABLE-REMAP-REMOVED; review 1823, N1 and N2). The
    # row has no base and no line on one side, so the two sides are stored
    # as block objects the conflict can read back: the side holding the
    # text as a line this encodes (the column's name and the cell's source),
    # the other as the row laid out under the table's own columns. Which
    # side holds the text is told by which of the two decodes.
    module Held
      PREFIX = "removed-column cell\t"

      def self.encode(column : String, text : String) : String
        "#{PREFIX}#{column}\t#{text}"
      end

      # {column, text}, or nil for any other line.
      def self.decode(line : String?) : {String, String}?
        return nil unless line && line.starts_with?(PREFIX)
        column, _, text = line[PREFIX.size..].partition('\t')
        {column, text}
      end
    end

    # The line with every cell emptied: its pipes and whatever sits
    # outside them.
    private def self.frame(line : String, cells : Array({Int32, Int32})) : String
      splice(line, cells, Hash(Int32, String).new(""), every: true)
    end

    # *line* with the text of each cell in *taken* put in place of that
    # cell's, or of every cell when *every* is true, built in one pass.
    private def self.splice(line : String, cells : Array({Int32, Int32}), taken : Hash(Int32, String),
                            every : Bool = false) : String
      chars = line.chars
      at = 0
      String.build do |io|
        cells.each_with_index do |(from, to), i|
          next unless every || taken.has_key?(i)
          (at...from).each { |k| io << chars[k] }
          io << taken[i] unless every
          at = to
        end
        (at...chars.size).each { |k| io << chars[k] }
      end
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
