require "./app"
require "./table_cell"

module Burl
  module UI
    # Plan 1009, slice TABLE-COLUMNS: add and remove a column from the
    # reading view, as frames columns-add-control, columns-added-naming and
    # columns-remove-offer draw them (review 1459, approved by Paul
    # 2026-11-18, with removal taking a column that holds text at once and
    # undone, not asked about).
    #
    # `[ + column ]` sits after `[ + row ]` on the line over a table. It
    # adds a column at the table's right end and puts its name in edit.
    # `[ remove column ]` shows on the line under the table while a
    # header cell's name is being edited, and removes that column.
    #
    # Both are one write: one cell on every line of the table
    # (`BurlMd.add_column`, `BurlMd.remove_column`), through the body
    # editor as one undo entry, so each line keeps its identity and a
    # remark on a row stays on it. Ctrl+Z in the reading view reaches the
    # body editor's entries through nothing, only the tree's history and
    # `#undo_last_answer!`, so the edit is also remembered as the newest
    # one (`#write_question_edits!`) and that same Ctrl+Z takes it back.
    @[Part("window")]
    class App
      # What a new column's name starts as; a number is added until no
      # header already has it.
      NEW_COLUMN_NAME = "Column"

      def self.table_add_column_action(index : Int32) : String
        "table-add-column:#{index}"
      end

      # A header cell's `[ remove column ]`, named by that cell's ordinal.
      def self.table_remove_column_action(ordinal : Int32) : String
        "table-remove-column:#{ordinal}"
      end

      # Whether a table with one more column would still have cells a
      # caret can go in: `[ + column ]` is offered only then, as
      # `#table_row_room?` does for a row.
      private def table_column_room?(table : Markdown::Node, base_ordinal : Int32) : Bool
        rows = table.children.count { |row| Markdown.table_row?(row) }
        base_ordinal + rows * (Markdown.table_grid_columns(table) + 1) <= MAX_TABLE_CELLS
      end

      # "Column 5" for a table of four columns, or the next number up that
      # no header has.
      private def new_column_name(header : Array(String)) : String
        n = header.size + 1
        while header.includes?("#{NEW_COLUMN_NAME} #{n}")
          n += 1
        end
        "#{NEW_COLUMN_NAME} #{n}"
      end

      # `[ + column ]`: a column at table *index*'s right end named
      # "Column N", and the caret in that name with all of it selected, so
      # typing replaces it and Esc keeps it (a column is never left without
      # a name).
      def add_table_column!(index : Int32) : Nil
        return unless table_view_gesture?(index)
        return if gesture_refused?("add a table column")
        commit_table_cell! if @table_cell
        leave_table_filter!
        body = body_text
        document = Markdown.parse(body)
        node = Markdown.tables(document)[index]?
        return unless node && table_column_room?(node, TableCell.base(document, index))
        line = TableCell.header_line(body, index)
        table = line ? BurlMd.tables(body).find { |t| t.line == line } : nil
        return unless table && line
        edits = begin
          BurlMd.add_column(body, table, new_column_name(table.header))
        rescue BurlMd::Error
          return
        end
        return unless write_question_edits!(body, edits, answer: true, what: "column")
        settle_table_views!
        if ordinal = TableCell.ordinal_at(body_text, index, line, table.columns)
          focus_table_cell!(ordinal)
          @table_cell_editor.try &.select_all
        end
      end

      # `[ remove column ]`, offered while column *ordinal*'s name is being
      # edited: that column taken out of every line of its table, at once
      # and whatever it holds. What was typed in the name is dropped with
      # it. A table's only column is never offered.
      def remove_table_column!(ordinal : Int32) : Nil
        return unless @table_cell == ordinal
        return unless @body_format == "markdown" && @body_note_id
        return if editing_body?
        return if gesture_refused?("remove a table column")
        body = body_text
        ref = TableCell.ref(body, ordinal)
        return unless ref && ref.row.zero? && table_view_gesture?(ref.table)
        table = BurlMd.tables(body).find { |t| t.line == ref.line }
        return unless table && table.columns > 1 && ref.column < table.columns
        edits = begin
          BurlMd.remove_column(body, table, ref.column)
        rescue BurlMd::Error
          return
        end
        cancel_table_cell!
        return unless write_question_edits!(body, edits, answer: true, what: "column")
        drop_table_sort_column!(table_view_id(ref.table, ref.line), ref.column)
      end

      # The table's sort follows its columns: one on the removed column
      # goes, and one on a column after it moves left.
      private def drop_table_sort_column!(id : String, removed : Int32) : Nil
        state = table_view(id)
        sort = state.sort
        return unless sort && sort.column >= removed
        @table_views[id] = state.copy_with(sort: sort.column == removed ? nil : TableView::Sort.new(sort.column - 1, sort.direction))
      end

      # The line under a table while one of its column's names is being
      # edited (frame columns-remove-offer): what is being edited, muted,
      # and `[ remove column ]` at the table's right edge. *naming* is the
      # edited header cell's column in this table, or nil.
      private def append_table_remove_offer(lines : Array(StyledLine), pass : TableViewPass, naming : Int32?,
                                            head_line : Int32?, base_ordinal : Int32, table_width : Int32,
                                            size : Int32, indent : Int32) : Nil
        return unless pass.viewed && naming && head_line
        table = md_burl_table(head_line - 1)
        return unless table && table.columns > 1 && naming < table.columns
        small = table_strip_small(size)
        lower = {(ROW_HEIGHT - small) // 2 - 1, 0}.max
        label = "[ remove column ]"
        say = "editing the name of column #{table.header[naming]}"
        x = {table_width - measure_text(label, small), measure_text(say, small) + 24}.max
        lines << StyledLine.new([
          StyledSpan.new(say, Palette.muted, small, x: 0, dy: lower),
          StyledSpan.new(label, Palette.link, small, x: x, dy: lower,
            action: App.table_remove_column_action(base_ordinal + naming)),
        ], indent)
      end
    end
  end
end
