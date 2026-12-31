require "./doc"
require "./question"
require "./table_source"

module BurlMd
  # How a column's cells are aligned, read off the delimiter row's colons:
  # `:---` left, `:---:` centre, `---:` right, `---` none.
  enum Alignment
    None
    Left
    Center
    Right
  end

  # One body row of a table: its line, as the body had it, and its cells.
  struct Row
    # 0-based line in the body.
    getter line : Int32
    # That line, whole. An edit carries it as its `before`, so a write
    # over a line that changed since it was read is refused.
    getter raw : String
    # Each cell's source text, stripped: `**bold**`, `\|` and
    # `[[wikilink]]` as typed, not as drawn. As many as the line has in
    # its source, which for a ragged row is not the table's column count
    # (`TableSource`'s module comment says why the source is what counts).
    getter cells : Array(String)

    def initialize(@line : Int32, @raw : String, @cells : Array(String), @header : Array(String))
    end

    # The cell in column *index*, or nil when this row's source has no
    # such cell.
    def cell(index : Int32) : String?
      # A negative index would count from the end in `Array#[]?`.
      return nil if index < 0
      @cells[index]?
    end

    # The cell under the header named *name*, or nil when this row's
    # source has no such cell. Raises `Error` as `Table#column` does.
    def cell(name : String) : String?
      cell(Table.column(@header, name))
    end
  end

  # A GFM table at the top level of a body (plan 1009, TABLE-MODEL).
  #
  # Only a table that is a direct child of the document is read. A row
  # inside a block quote or a list item starts with that container's
  # marker (`> `), which `TableSource` would read as part of the first
  # cell, and an edit computed from that would write the marker into
  # the wrong place. Leaving those tables out means nothing is ever
  # written through the misreading.
  struct Table
    # 0-based line of the header row. The delimiter row is the next one.
    getter line : Int32
    # The header's cell texts, stripped, as `Row#cells` are.
    getter header : Array(String)
    getter alignments : Array(Alignment)
    getter rows : Array(Row)
    # How many columns cmark gives the table: the header's cell count.
    getter columns : Int32
    # The table's last line as the body had it, which `add_row` writes
    # after and checks first.
    getter last_raw : String

    def initialize(@line : Int32, @header : Array(String), @alignments : Array(Alignment),
                   @rows : Array(Row), @columns : Int32, @last_raw : String)
    end

    # The table's last line: its last body row, or the delimiter row
    # when it has none.
    def last_line : Int32
      if last = @rows.last?
        last.line
      else
        @line + 1
      end
    end

    # The index of the column whose header reads *name*. Raises `Error`
    # when no column has that name, or more than one does: a write by
    # name that picked one of two columns would be a guess.
    #
    # A name is the header cell's source text, stripped, as `#header`
    # holds it: `**Owner**` and `Owner` are different names, and a `|`
    # in a name is written `\|`.
    def column(name : String) : Int32
      Table.column(@header, name)
    end

    # `#column` over a bare header, for `Row#cell` by name.
    def self.column(header : Array(String), name : String) : Int32
      matches = header.each_index.select { |i| header[i] == name }.to_a
      raise Error.new("the table has no column named #{name.inspect}") if matches.empty?
      raise Error.new("#{matches.size} columns are named #{name.inspect}") if matches.size > 1
      matches.first
    end
  end

  # One line to add after line *after*, which read *before* when the
  # insertion was computed. `Edit` replaces a line and cannot say this.
  record Insertion, after : Int32, before : String, text : String

  module Tables
    def self.read(body : String) : Array(Table)
      lines = body.split('\n')
      line_of = Doc.line_map(body)
      tables = [] of Table
      Doc.with_tree(body) do |root|
        Doc.children(root) do |node|
          next unless type_name(node) == "table"
          if table = table(node, lines, line_of)
            tables << table
          end
        end
      end
      tables
    end

    # The edit that puts *text* in one cell. *text* is stripped and
    # escaped (`TableSource.escape`), as the reading view's cell editor
    # writes it, so a `|` typed into a cell cannot end the cell early.
    #
    # A short row, one GFM draws with empty cells after its last source
    # cell, gains those cells in its source first, so a cell that is
    # drawn can be written. A column past the table's last is refused:
    # GFM does not draw a long row's extra cells, so a write there would
    # land where nobody sees it.
    def self.set_cell(body : String, table : Table, row : Int32, column : Int32 | String, text : String) : Edit
      # Checked before indexing: `Array#[]?` counts a negative row from
      # the end, and would write to the last row.
      raise Error.new("the table has no row #{row}") if row < 0
      target = table.rows[row]? || raise Error.new("the table has no row #{row}")
      index = column.is_a?(String) ? table.column(column) : column
      unless 0 <= index < table.columns
        raise Error.new("the table has #{table.columns} columns, so no column #{index}")
      end
      lines = body.split('\n')
      unless lines[target.line]? == target.raw
        raise Stale.new("line #{target.line} has changed since the table was read")
      end
      padded = pad(target.raw, index + 1)
      after = TableSource.replace(padded, index, TableSource.escape(text.strip)) ||
              raise Error.new("row #{row} has no column #{index} in its source")
      Edit.new(target.line, target.raw, after)
    end

    # *raw* with empty cells added until it has *count* in its source.
    # A row with no pipe at all (a plain line GFM read as a one-cell row)
    # is first written as `| text |`; a row with no closing pipe gets
    # one, because the cells that follow need a delimiter before them.
    private def self.pad(raw : String, count : Int32) : String
      have = source_cells(raw).size
      return raw if have >= count
      ending = raw.ends_with?('\r') ? "\r" : ""
      line = raw.rchop('\r').rstrip
      if TableSource.cells(line).empty?
        line = "| #{line.strip} |"
      elsif !closed?(line)
        line += " |"
      end
      line + "  |" * (count - have) + ending
    end

    # Whether *line* ends in a delimiter, rather than an escaped `\|`
    # that belongs to its last cell.
    private def self.closed?(line : String) : Bool
      return false unless line.ends_with?('|')
      body = line.rchop
      (body.size - body.rstrip('\\').size).even?
    end

    # A row's source cells. A line with no pipe that cmark still reads
    # as a row (a plain line straight after a table) is one cell, as GFM
    # draws it.
    private def self.source_cells(raw : String) : Array(String)
      cells = TableSource.texts(raw).map(&.strip)
      return cells unless cells.empty?
      text = raw.strip
      text.empty? ? cells : [text]
    end

    # The edits that add a column named *name* at *table*'s right end
    # (plan 1009, TABLE-COLUMNS): one cell on every line of the table, the
    # name in the header, `---` in the delimiter row and nothing in each
    # row. A short row is padded to the table's columns first, so the new
    # cell lands in the new column; a long row's extra cells, which are
    # not drawn, stay to its right. Each edit is a line the table already
    # has, so every line keeps its identity.
    #
    # Refused, writing nothing, for a name with nothing in it, for a table
    # line with no closing pipe, and for a line that has changed since
    # *table* was read.
    def self.add_column(body : String, table : Table, name : String) : Array(Edit)
      name = TableSource.escape(name.strip)
      raise Error.new("a column needs a name") if name.empty?
      column_edits(body, table) do |raw, role|
        text = role.header? ? name : role.delimiter? ? "---" : ""
        padded = pad(raw, table.columns)
        TableSource.insert_cell(padded, table.columns, text) ||
          raise Error.new("a line of the table has no closing pipe, so a cell cannot be added after its last")
      end
    end

    # The edits that remove column *column* (an index, or a header name)
    # from every line of *table*. A row too short to have that cell is
    # left as it is. Refused, writing nothing, for the table's only
    # column and for a line that has changed since *table* was read.
    def self.remove_column(body : String, table : Table, column : Int32 | String) : Array(Edit)
      index = column.is_a?(String) ? table.column(column) : column
      unless 0 <= index < table.columns
        raise Error.new("the table has #{table.columns} columns, so no column #{index}")
      end
      raise Error.new("a table's only column cannot be removed") if table.columns < 2
      column_edits(body, table) do |raw, role|
        if TableSource.cell_count(raw) <= index && role.row?
          raw
        else
          TableSource.remove_cell(raw, index) ||
            raise Error.new("line #{raw.inspect} cannot lose a cell")
        end
      end
    end

    # The edits that move column *from* of *table* to just before column
    # *before* (`table.columns` for the right end), a cell moved on every
    # line of the table (plan 1009, TABLE-DRAG). Each edit is a line the
    # table already has, so every line keeps its identity. Empty for a
    # move that leaves the column where it is.
    #
    # A move never guesses where a cell belongs, so it is refused, writing
    # nothing, for a table where the cells and the names could part: two
    # columns with one name, a row whose cell count is not the header's
    # (a long row's extra cells are not drawn, a short row's missing ones
    # are), and a line the cells cannot be moved on (no closing pipe,
    # `TableSource.layout`). It moves one column and changes no name and no
    # count, so it is never also an add, a remove or a rename.
    def self.move_column(body : String, table : Table, from : Int32, before : Int32) : Array(Edit)
      unless 0 <= from < table.columns
        raise Error.new("the table has #{table.columns} columns, so no column #{from}")
      end
      unless 0 <= before <= table.columns
        raise Error.new("the table has #{table.columns} columns, so no place #{before}")
      end
      return [] of Edit if before == from || before == from + 1
      if table.header.uniq.size != table.header.size
        raise Error.new("two columns have the same name, so a cell cannot be told which column it is in")
      end
      order = (0...table.columns).to_a
      order.delete_at(from)
      order.insert(before > from ? before - 1 : before, from)
      picks = order.map(&.as(Int32 | String))
      column_edits(body, table) do |raw, _|
        unless TableSource.cell_count(raw) == table.columns
          raise Error.new("line #{raw.inspect} does not have #{table.columns} cells")
        end
        TableSource.layout(raw, picks) ||
          raise Error.new("line #{raw.inspect} cannot have its cells moved")
      end
    end

    private enum LineRole
      Header
      Delimiter
      Row
    end

    # One `Edit` for each line of *table* the block turns into something
    # else, the block being given the line as it stands and what it is.
    private def self.column_edits(body : String, table : Table, & : String, LineRole -> String) : Array(Edit)
      lines = body.split('\n')
      lines_of = [{table.line, LineRole::Header}, {table.line + 1, LineRole::Delimiter}] +
                 table.rows.map { |row| {row.line, LineRole::Row} }
      lines_of.compact_map do |(number, role)|
        raw = lines[number]? || raise Stale.new("line #{number} has changed since the table was read")
        if role.row? && (table.rows.find { |r| r.line == number }.try(&.raw) != raw)
          raise Stale.new("line #{number} has changed since the table was read")
        end
        after = yield raw, role
        after == raw ? nil : Edit.new(number, raw, after)
      end
    end

    # The line a new last row is: one cell per column, the ones not
    # given left empty, each escaped as `set_cell` escapes. Spelled with
    # a pipe either side and one space around each cell, as
    # `TableSource.replace` spells a cell, so a table burl writes never
    # gains re-padded columns (plan 1009: a re-pad rewrites every row).
    def self.add_row(body : String, table : Table, cells : Array(String)) : Insertion
      if cells.size > table.columns
        raise Error.new("#{cells.size} cells for a table of #{table.columns} columns")
      end
      lines = body.split('\n')
      last = table.last_line
      unless lines[last]? == table.last_raw
        raise Stale.new("line #{last} has changed since the table was read")
      end
      padded = cells + Array.new(table.columns - cells.size, "")
      text = "| " + padded.map { |cell| TableSource.escape(cell.strip) }.join(" | ") + " |"
      text += "\r" if table.last_raw.ends_with?('\r')
      Insertion.new(last, table.last_raw, text)
    end

    # The table at *node*, or nil when one of its lines is not a whole
    # burl line: a lone carriage return inside a row joins two of
    # cmark's lines into one of burl's, and an edit to that burl line
    # would rewrite text that is not the row. Left out for the reason a
    # table in a block quote is.
    private def self.table(node : Doc::NodeP, lines : Array(String), line_of : Array(Int32)) : Table?
      columns = Doc::Lib.cmark_gfm_extensions_get_table_columns(node).to_i
      # cmark's own line for the table and its header row, and the line the
      # header is on (`Doc.table_header_line`).
      start = Doc.line(node)
      first = Doc.table_header_line(start, columns) { |i| line_of[i]?.try { |n| lines[n]? } }
      line = line_of[first]? || return nil
      alignments = alignments(node, columns)
      header = [] of String
      rows = [] of Row
      last_cmark = first + 1
      Doc.children(node) do |row|
        cmark_line = Doc.line(row)
        cmark_line = first if cmark_line == start
        last_cmark = cmark_line if cmark_line > last_cmark
        row_line = line_of[cmark_line]? || return nil
        raw = lines[row_line]? || return nil
        cells = source_cells(raw)
        if cmark_line == first
          header = cells
        else
          rows << Row.new(row_line, raw, cells, header)
        end
      end
      # One burl line per cmark line, in step. A lone CR inside the table
      # puts two of cmark's lines on one of burl's and breaks the step.
      (first..last_cmark).each do |c|
        burl = line_of[c]? || return nil
        return nil unless burl == line + (c - first)
      end
      last = rows.last?.try(&.raw) || lines[line + 1]
      Table.new(line, header, alignments, rows, columns, last)
    end

    private def self.alignments(node : Doc::NodeP, columns : Int32) : Array(Alignment)
      pointer = Doc::Lib.cmark_gfm_extensions_get_table_alignments(node)
      return Array.new(columns, Alignment::None) if pointer.null?
      Array(Alignment).new(columns) do |i|
        case pointer[i]
        when 'l'.ord then Alignment::Left
        when 'c'.ord then Alignment::Center
        when 'r'.ord then Alignment::Right
        else              Alignment::None
        end
      end
    end

    # GFM's node types are registered at runtime, so a table is known by
    # cmark's type string rather than by `Doc.type`, which reads `None`.
    private def self.type_name(node : Doc::NodeP) : String
      String.new(Doc::Lib.cmark_node_get_type_string(node))
    end
  end

  # Every table at the top level of *body*, in document order.
  def self.tables(body : String) : Array(Table)
    Tables.read(body)
  end

  # The edit that sets one cell: row *row* of *table*'s body rows, and
  # the column by index or by header name.
  def self.set_cell(body : String, table : Table, row : Int32, column : Int32 | String, text : String) : Edit
    Tables.set_cell(body, table, row, column, text)
  end

  # The line that adds *cells* as *table*'s new last row.
  def self.add_row(body : String, table : Table, cells : Array(String)) : Insertion
    Tables.add_row(body, table, cells)
  end

  # The edits that add a column named *name* at *table*'s right end.
  def self.add_column(body : String, table : Table, name : String) : Array(Edit)
    Tables.add_column(body, table, name)
  end

  # The edits that remove one column of *table*, by index or header name.
  def self.remove_column(body : String, table : Table, column : Int32 | String) : Array(Edit)
    Tables.remove_column(body, table, column)
  end

  # The edits that move one column of *table* to just before another.
  def self.move_column(body : String, table : Table, from : Int32, before : Int32) : Array(Edit)
    Tables.move_column(body, table, from, before)
  end

  # *body* with *insertion*'s line added. Raises `Stale` when the line it
  # goes after no longer reads as it did.
  def self.apply(body : String, insertion : Insertion) : String
    lines = body.split('\n')
    unless lines[insertion.after]? == insertion.before
      raise Stale.new("line #{insertion.after} has changed since the row was computed")
    end
    lines.insert(insertion.after + 1, insertion.text)
    lines.join('\n')
  end
end
