require "./body_write"
require "./rows_from"

module Burl
  module Verbs
    # text.replace_rows: `Replace rows of table named {tb: text} in {n: note} with
    # {t: rows}` (SPEC 4; note 2877). The table then holds those rows and no
    # others, in their order. Its heading and columns stay, and it is not
    # made when the note has none.
    #
    # A row whose first cell a row of the table has already takes that row's
    # line and its id, and keeps what stands in the columns the new rows do
    # not give: a person's own column stays with its row. The preview names
    # each cell in such a column that goes with a row that goes.
    #
    # It is given the whole list, not one row at a time, so the table is
    # written once. No MCP tool does this: an agent writes the lines.
    class RowsReplace < BodyWrite
      SPEC = Spec.new(
        name: "text.replace_rows",
        pattern: "Replace rows of table named {tb: text} in {n: note} with {t: rows}",
        tool: "burl_text_replace_rows",
        title: "Replace a table's rows",
        description: "Put these rows in the table under a note's heading of that name, in place of the ones it has.",
        params: [
          Param.new("tb", Kind::Text, "The table's name, its heading's text"),
          Param.new("n", Kind::Note, "The markdown note the table is in"),
          Param.new("t", Kind::Rows, "The rows the table is to hold"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "n",
        mcp: false,
        doc: Doc.new(
          summary: "Puts these rows in a named table, in place of the ones it has. A row with the same " \
                   "first cell keeps its cells in the columns these rows do not give.",
          writes: "The table's rows that differ.",
          preview: "The body as the step would leave it, and each cell that goes with its row."),
      )

      def verb_spec : Spec
        SPEC
      end

      def plan(notes : Notes, args : Args) : Plan
        note = writable(notes, args.note(notes, "n"))
        raise Refused.new("#{note.title} has no table") unless note.format == "markdown"
        rows = args.raw["t"]?.try(&.as_a?) || raise Refused.new("Replace rows takes its rows from a recipe step")
        lines = lines_of(notes, note.id)
        table = TableRows.table(lines, Verbs.table_index(notes, note, args)) || raise NotThere.new("#{note.title} has no table")
        given = rows.map { |row| Verbs.row_cells(row, table, note) }
        day = Verbs.run_day(args)
        left = table.rows.group_by { |row| key(row.cell(0) || "") }
        fresh = given.map do |cells|
          same = cells[0]?.try { |first| left[key(first)]?.try(&.shift?) }
          written(cells, same, table, lines, day)
        end
        from = table.line + 2
        all = lines[0, from] + fresh + lines[table.last_line + 1..]
        return Plan.new(note.id, "the table has these rows") if all == lines
        filled = given.flat_map(&.keys).to_set
        Plan.new(note.id, all, gone(note, table, left.values.flatten, filled))
      end

      # One row's line: the line it has when no cell differs, else its cells
      # spelled as `BurlMd.add_row` spells them.
      private def written(cells : Hash(Int32, String), same : BurlMd::Row?, table : BurlMd::Table,
                          lines : Array(Line), day : String) : Line
        return lines[same.line] if same && cells.all? { |k, text| Verbs.cell_is?(same.cell(k) || "", text) }
        texts = table.header.map_with_index do |name, k|
          if text = cells[k]?
            BurlMd::TableSource.escape(text.strip)
          elsif same
            same.cell(k) || ""
          else
            Verbs.same_name?(name, "date") ? day : ""
          end
        end
        text = "| #{texts.join(" | ")} |"
        text += "\r" if table.last_raw.ends_with?('\r')
        {same ? lines[same.line][0] : nil, text}
      end

      # What tells a row of the table from another: its first cell, and for a
      # link the note it is to, whatever title it shows.
      private def key(cell : String) : String
        cell[LINK_ID, 1]? || BurlMd::TableSource.escape(cell.strip)
      end

      # The cells that go with the rows `left`, in the columns the new rows
      # do not give.
      private def gone(note : Note, table : BurlMd::Table, left : Array(BurlMd::Row), filled : Set(Int32)) : Array(Change)
        left.flat_map do |row|
          table.header.each_with_index.compact_map do |name, k|
            cell = row.cell(k) || ""
            next if cell.empty? || filled.includes?(k)
            Change.new(note.id, "cell", cell, "#{name} of #{row.cell(0)}")
          end.to_a
        end
      end
    end

    # table.set_cell and table.clear_cell: `Set {c: text} of {r: row} to {v: text}` and
    # `Clear {c: text} of {r: row}` (SPEC 4). They write one cell of the row
    # the step was given, in the table it was read from. The run passes the
    # row's note and line beside its cells, as `r.note` and `r.line`; a row
    # that was typed or declared has neither, and stops the step.
    #
    # They are no MCP tools: `burl_table_set_cell` writes a cell for an agent.
    class RowSet < BodyWrite
      def self.all : Array(VerbForward)
        [new(false).as(VerbForward), new(true).as(VerbForward)]
      end

      getter verb_spec : Spec

      def initialize(@clear : Bool)
        params = [Param.new("c", Kind::Text, "The column, in quotes"), Param.new("r", Kind::Row, "The row, as read from a table")]
        params << Param.new("v", Kind::Text, "The cell's new text") unless @clear
        does = @clear ? "Empties one cell of a row, in the table it was read from." : "Writes one cell of a row, in the table it was read from."
        @verb_spec = Spec.new(
          name: @clear ? "table.clear_cell" : "table.set_cell",
          pattern: @clear ? "Clear {c: text} of {r: row}" : "Set {c: text} of {r: row} to {v: text}",
          tool: @clear ? "burl_table_clear_cell" : "burl_table_set_a_cell",
          title: @clear ? "Empty a cell" : "Set a cell",
          description: does,
          params: params,
          writes: true,
          sent: true,
          result: nil,
          guards: nil,
          guards_reason: "a row says which note it is in, and the step checks that note itself",
          mcp: false,
          doc: Doc.new(summary: does, writes: "That cell.", preview: "The body with the cell written."),
        )
      end

      def plan(notes : Notes, args : Args) : Plan
        from = args.raw["r.note"]?.try(&.as_i64?)
        id = args.raw["r.line"]?.try(&.as_s?)
        unless from && id
          raise Refused.new("this row was not read from a table, so there is no cell to write; take it from Rows of a note")
        end
        note = writable(notes, from)
        lines = lines_of(notes, note.id)
        body = Blocks.join(lines.map(&.[1]))
        at = lines.index { |line| line[0] == id }
        table = BurlMd.tables(body).find { |each| each.rows.any? { |row| row.line == at } } ||
                raise Refused.new("the row is no longer in a table of #{note.title}")
        which = table.rows.index! { |row| row.line == at }
        column = Verbs.column_index(table, args.text("c"), note)
        text = @clear ? "" : args.text("v")
        return Plan.new(note.id, "the cell has that text") if Verbs.cell_is?(table.rows[which].cell(column) || "", text)
        edit = BurlMd.set_cell(body, table, which, column, text)
        lines[edit.line] = {lines[edit.line][0], edit.after}
        Plan.new(note.id, lines)
      rescue ex : BurlMd::Error
        raise Refused.new(ex.message || "the cell could not be written")
      end
    end
  end
end
