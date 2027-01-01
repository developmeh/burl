require "./app"
require "./table_cell"
require "./table_view"

module Burl
  module UI
    # Plan 1009, slice TABLE-VIEW: sort, filter and `[ + row ]` on a table
    # in the reading view, as frames T1-T3 draw them (approved by Paul,
    # 2026-10-31) with the sort controls of T1c and T2c.
    #
    # One muted line over each top-level table carries its row count, a
    # filter field and `[ + row ]` (Paul: "Top-level only"; burl-md reads
    # no other tables, so no other table could take a row). Sort and
    # filter change only the drawing and never the note: the state lives
    # here, per table, for the note on screen, and resets when another
    # note is selected. `[ + row ]` is the one write, a single line from
    # `BurlMd.add_row`, which never re-pads the table's columns.
    #
    # `table_view.cr` decides which rows draw and in what order, and has
    # the spec; `app_markdown.cr`'s `#append_table` draws them; this file
    # holds the state, the actions and the keys.
    @[Part("window")]
    class App
      # How many of a note's tables get the line's controls, by their
      # index in `Markdown.tables` order. A bound for the named actions, on
      # `MAX_TABLE_CELLS`' argument; a table past it still draws, sorted
      # and filtered never.
      MAX_TABLE_VIEWS = 64

      # Each table's sort and filter, by `#table_view_id`, for note
      # `@table_views_note`.
      @table_views = {} of String => TableView::State
      @table_views_note : Int64? = nil
      # The filter field with the caret: its table's index (what its action
      # names), that table's `#table_view_id`, and its buffer.
      @table_filter : Int32? = nil
      @table_filter_id : String? = nil
      @table_filter_editor : RaylibWidgets::TextEditor? = nil
      # The row `[ + row ]` added, as {table id, index among the table's
      # body rows}, while the caret is still in it. It draws last until
      # then. A body row index, not a source line, so a line inserted above
      # the table does not unpin it (burl-support's V3).
      @table_new_row : {String, Int32}? = nil

      def self.table_add_row_action(index : Int32) : String
        "table-add-row:#{index}"
      end

      def self.table_filter_action(index : Int32) : String
        "table-filter:#{index}"
      end

      # A header cell's `^` or `v` control, named by that cell's ordinal.
      def self.table_sort_action(ordinal : Int32, direction : TableView::Direction) : String
        "table-sort-#{direction.rising? ? "up" : "down"}:#{ordinal}"
      end

      # The sort and filter of the table *id* names, for the note on screen.
      def table_view(id : String) : TableView::State
        settle_table_views!
        @table_views[id]? || TableView::State.new
      end

      # Which table a sort or filter belongs to: its header line's identity
      # in the buffer, so the state follows the table when a line or a
      # whole table is inserted above it, where an index would hand it to
      # whichever table slid into that place (burl-support's V2). A header
      # line the buffer has no identity for yet -- a table typed since the
      # note was last saved -- falls back to the table's index.
      private def table_view_id(index : Int32, header_line : Int32?) : String
        id = header_line && 0 <= header_line < @body_editor.line_count ? @body_editor.line_id(header_line) : nil
        id || "table #{index}"
      end

      # `#table_view_id` for a parsed table, read off its header row.
      private def table_view_id(table : Markdown::Node, index : Int32) : String
        head = table.children.find { |row| Markdown.table_row?(row) }
        line = head.try { |row| Markdown.table_row_line(row) }
        table_view_id(index, line ? line - 1 : nil)
      end

      # Whether table *index* is drawn with the line over it and its sort
      # controls: top-level, outside an embed card, within
      # `MAX_TABLE_VIEWS`, and with every header cell's ordinal under
      # `MAX_TABLE_CELLS`, since a control whose action was never
      # registered would draw and do nothing (burl-support's V4).
      #
      # Never in the changes view (plan 409), which draws the note in its
      # own order with old lines put back beside new ones: a filter set
      # while reading would hide the very rows whose changes that view is
      # for, and a sort would part a row's struck old version from its new
      # one (burl-support's R2).
      private def table_viewed?(table : Markdown::Node, index : Int32, top_level : Bool, base_ordinal : Int32) : Bool
        top_level && !changes_view? && index < MAX_TABLE_VIEWS &&
          base_ordinal + Markdown.table_grid_columns(table) <= MAX_TABLE_CELLS
      end

      # Whether a row added to *table* would still have cells a caret can
      # go in: `[ + row ]` is offered only then, since a row written past
      # `MAX_TABLE_CELLS` gets no caret (burl-support's R1).
      private def table_row_room?(table : Markdown::Node, base_ordinal : Int32) : Bool
        rows = table.children.count { |row| Markdown.table_row?(row) }
        base_ordinal + (rows + 1) * Markdown.table_grid_columns(table) <= MAX_TABLE_CELLS
      end

      # The filter field's text, while it has the caret. For the manifest
      # and the memo key.
      def table_filter_text : String?
        @table_filter_editor.try &.text
      end

      # Everything `#append_table` reads from this file, for
      # `@body_structured_memo`'s key: a sort or a typed filter character
      # changes the drawing with the buffer unchanged.
      alias TableViewsKey = {Array({String, TableView::State}), Int32?, String?, Int32?, {String, Int32}?, TableDragKey, String?}

      private def table_views_key : TableViewsKey
        settle_table_views!
        {@table_views.to_a, @table_filter, table_filter_text,
         @table_filter_editor.try(&.cursor.col), @table_new_row, table_drag_key, table_totals_key}
      end

      # Forget every table's state once another note is on screen.
      private def settle_table_views! : Nil
        return if @table_views_note == @body_note_id
        @table_views.clear
        @table_views_note = @body_note_id
        @table_filter = nil
        @table_filter_id = nil
        @table_filter_editor = nil
        @table_new_row = nil
      end

      # Whether a gesture on a drawn table may run at all: what
      # `#focus_table_cell!` asks, since a named action must not reach a
      # table a click could not.
      private def table_view_gesture?(index : Int32) : Bool
        @body_format == "markdown" && !editing_body? && !@body_note_id.nil? &&
          0 <= index < MAX_TABLE_VIEWS
      end

      # --- sort ---------------------------------------------------------

      # A click on a header cell's `^` or `v` (frames T1c and T2c).
      # *ordinal* is the header cell's, so the table and column come from
      # `TableCell.ref` as a click on the name would find them.
      def sort_table!(ordinal : Int32, direction : TableView::Direction) : Nil
        return unless @body_format == "markdown"
        return if editing_body?
        ref = TableCell.ref(body_text, ordinal)
        return unless ref && ref.row.zero? && table_view_gesture?(ref.table)
        commit_table_cell! if @table_cell
        id = table_view_id(ref.table, ref.line)
        state = table_view(id)
        @table_views[id] = state.copy_with(sort: TableView.toggle(state.sort, ref.column, direction))
      end

      # --- [ + row ] ----------------------------------------------------

      # Frame T3: one row appended after the table's last, an empty cell
      # per column, and the caret in its first cell. The line is
      # `BurlMd.add_row`'s, written as one undo entry; the table's other
      # lines are not touched. Esc leaves the row and never removes it
      # (Paul, 2026-10-31: "Esc never removes").
      def add_table_row!(index : Int32) : Nil
        return unless table_view_gesture?(index)
        return if gesture_refused?("add a table row")
        commit_table_cell! if @table_cell
        leave_table_filter!
        body = body_text
        document = Markdown.parse(body)
        node = Markdown.tables(document)[index]?
        return unless node && table_row_room?(node, TableCell.base(document, index))
        line = TableCell.header_line(body, index)
        table = line ? BurlMd.tables(body).find { |t| t.line == line } : nil
        return unless table
        insertion = begin
          BurlMd.add_row(body, table, [] of String)
        rescue BurlMd::Error
          return
        end
        row = insertion.after + 1
        return unless @body_editor.add_line(row, insertion.text)
        sync_rich_spans!(body, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
        settle_table_views!
        @table_new_row = {table_view_id(index, line), table.rows.size}
        if ordinal = TableCell.ordinal_at(body_text, index, row, 0)
          focus_table_cell!(ordinal)
        end
      end

      # The new row stops drawing last once the caret is out of it.
      # Every frame, from `#update_tree`.
      private def settle_table_new_row! : Nil
        added = @table_new_row
        return unless added
        ordinal = @table_cell
        body = body_text
        ref = ordinal ? TableCell.ref(body, ordinal) : nil
        here = ref ? table_view_id(ref.table, TableCell.header_line(body, ref.table)) : nil
        @table_new_row = nil unless ref && here == added[0] && ref.row - 1 == added[1]
      end

      # The body row `[ + row ]` added to the table *id* names, as an index
      # among its body rows, while it still draws last.
      private def table_new_body_row(id : String) : Int32?
        added = @table_new_row
        added && added[0] == id ? added[1] : nil
      end

      # Table *index*'s drawn rows as source row indexes, the header (0)
      # first: sorted, filtered and with the new row last when *viewed*,
      # and in the note's order otherwise. Shared by `#append_table` and
      # Tab, so the two cannot disagree about which row is next.
      private def table_drawn_rows(table : Markdown::Node, index : Int32, lines : Array(String), viewed : Bool) : Array(Int32)
        cells = TableView.body_cells(lines, table)
        return (0..cells.size).to_a unless viewed
        id = table_view_id(table, index)
        order = TableView.draw_order(cells, table_view(id), table_new_body_row(id))
        [0] + order.map(&.+(1))
      end

      # Tab and Shift-Tab from cell *ordinal*, over the rows as drawn: the
      # target ordinal, or nil at either end of the table.
      private def table_view_step(ordinal : Int32, delta : Int32) : Int32?
        body = body_text
        document = Markdown.parse(body)
        here = TableCell.ref(document, ordinal)
        return nil unless here
        table = Markdown.tables(document)[here.table]?
        return nil unless table
        columns = Markdown.table_grid_columns(table)
        base = TableCell.base(document, here.table)
        # Top-level as burl-md reads it, since a nested table draws in the
        # note's order and Tab must walk what is drawn (burl-support's V2).
        header = TableCell.header_line(body, here.table)
        top_level = BurlMd.tables(body).any? { |t| t.line == header }
        viewed = table_viewed?(table, here.table, top_level, base)
        drawn = table_drawn_rows(table, here.table, body.split('\n'), viewed)
        target = TableView.step(drawn, columns, here.row, here.column, delta) do |r, k|
          o = base + r * columns + k
          o < MAX_TABLE_CELLS && !TableCell.source(body, o).nil?
        end
        target ? base + target[0] * columns + target[1] : nil
      end

      # --- filter -------------------------------------------------------

      # A click on table *index*'s filter field: the caret goes in it, at
      # the end of what it holds, as the cell editor's does. Typing filters
      # the table as it is typed.
      def focus_table_filter!(index : Int32) : Nil
        return unless table_view_gesture?(index)
        commit_table_cell! if @table_cell
        id = table_view_id(index, TableCell.header_line(body_text, index))
        text = table_view(id).filter
        editor = RaylibWidgets::TextEditor.new(text)
        editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, text.size))
        @table_filter = index
        @table_filter_id = id
        @table_filter_editor = editor
      end

      # The caret out of the filter field. The filter stays as typed.
      def leave_table_filter! : Nil
        @table_filter = nil
        @table_filter_id = nil
        @table_filter_editor = nil
      end

      # One typed character into the filter field, or nothing when it does
      # not have the caret. Reached from `#type_char`'s `Mode::Tree` arm.
      def table_filter_type_char(ch : Char) : Nil
        editor = @table_filter_editor
        return unless editor
        return if ch == '\n' || ch == '\r'
        editor.insert_char(ch)
        sync_table_filter!
      end

      private def sync_table_filter! : Nil
        id = @table_filter_id
        editor = @table_filter_editor
        return unless id && editor
        @table_views[id] = table_view(id).copy_with(filter: editor.text)
      end

      # The filter field's keyboard, on the cell editor's terms: Enter and
      # Esc leave it, the arrows and deletion edit it, Ctrl+V pastes one
      # line. True when the field took this frame's keys.
      private def update_table_filter_keys : Bool
        return false unless @table_filter
        editor = @table_filter_editor
        if editor.nil? || @body_format != "markdown" || editing_body? || @table_views_note != @body_note_id
          leave_table_filter!
          return false
        end
        # The keys are the `inline-*` family (`app_inline_field.cr`): with
        # Accel held only Ctrl+V, then Escape or Enter close the field,
        # then the motions and deletions.
        return dispatch_inline(Keys::Chain::InlineAccel, :filter) if key_input.mods.accel?
        return true if dispatch_inline(Keys::Chain::InlineCommit, :filter)
        dispatch_inline(Keys::Chain::InlineMotion, :filter)
        while (ch = Raylib.get_char_pressed) != 0
          table_filter_type_char(ch.chr)
        end
        sync_table_filter!
        true
      end

      # A click anywhere but the field takes the caret out of it. Called
      # from `#handle_click` before it routes.
      private def leave_table_filter_on_click!(px : Int32, py : Int32) : Nil
        index = @table_filter
        return unless index
        return if body_action_at(px, py) == App.table_filter_action(index)
        leave_table_filter!
      end

      # --- drawing ------------------------------------------------------

      # What `#append_table` needs from this file for one table, worked out
      # once: whether the table is viewed (top-level, not in an embed card,
      # within the bound), the rows in drawing order as source row indexes
      # with the header first, the width a header cell keeps for its
      # controls, and the table's sort and filter.
      record TableViewPass, viewed : Bool, id : String, drawn : Array(Int32), room : Int32,
        state : TableView::State, can_add : Bool, can_add_column : Bool

      private def table_view_pass(table : Markdown::Node, index : Int32, indent : Int32, base_ordinal : Int32) : TableViewPass
        forget_table_rows! if index.zero?
        viewed = table_viewed?(table, index, indent.zero? && !@md_embedding, base_ordinal)
        id = table_view_id(table, index)
        drawn = table_drawn_rows(table, index, @md_source_lines, viewed)
        return TableViewPass.new(false, id, drawn, 0, TableView::State.new, false, false) unless viewed
        TableViewPass.new(true, id, drawn, table_sort_controls_w(@settings.font_size), table_view(id),
          table_row_room?(table, base_ordinal), table_column_room?(table, base_ordinal))
      end

      # The muted line over a viewed table, read off its header row's
      # source cells for the name a sort is reported by.
      private def append_table_strip(lines : Array(StyledLine), pass : TableViewPass, rows : Array(Markdown::Node),
                                     index : Int32, table_width : Int32, size : Int32, indent : Int32) : Nil
        return unless pass.viewed
        head = Markdown.table_row_line(rows[0])
        text = head ? @md_source_lines[head - 1]? : nil
        names = text.try { |t| BurlMd::TableSource.cells(t).map { |(a, b)| t[a...b].strip } } || [] of String
        lines.concat(table_strip_lines(index, pass, pass.drawn.size - 1, rows.size - 1, names, table_width, size, indent))
      end

      # Frame T2: while a filter is on, the line under the table says how
      # many rows it hides, every row included. Then TABLE-DRAG's line, while
      # a row of this table is dragged, or hovered while it is sorted.
      private def append_table_hidden(lines : Array(StyledLine), pass : TableViewPass, rows : Int32,
                                      size : Int32, indent : Int32, index : Int32) : Nil
        append_table_drag_line(lines, index, size, indent) if pass.viewed
        return if pass.state.filter.strip.empty?
        lines << table_hidden_line(rows - pass.drawn.size, size, indent)
      end

      # Every source header cell's `^` and `v`, at its right edge. *have*
      # is how many cells the header has in its source, since a padded cell
      # has no column name to sort by.
      private def table_header_controls(pass : TableViewPass, base_ordinal : Int32, have : Int32,
                                        col_x : Array(Int32), widths : Array(Int32), size : Int32) : Array(StyledSpan)
        return [] of StyledSpan unless pass.viewed
        (0...{have, widths.size}.min).flat_map do |k|
          table_sort_controls(base_ordinal + k, k, pass.state.sort, col_x[k] + widths[k], size)
        end
      end

      # The field's width, as frame T1 draws it.
      TABLE_FILTER_W = 130
      # The narrowest the field shrinks to in a narrow pane; below it the
      # field and its label drop and `[ + row ]` stays (Paul, 2026-10-31).
      TABLE_FILTER_MIN_W = 40

      private def table_strip_small(size : Int32) : Int32
        {size - 2, 10}.max
      end

      # The muted line over table *index* (frames T1 and T2): the row
      # count and what the sort controls do, then `filter:` and its field,
      # then `[ + row ]` at the table's right edge -- or, for a table
      # narrower than all that, after the field (burl-coordinator,
      # 2026-10-31: laid out left to right).
      #
      # In a pane too narrow for that one row it wraps to two (Paul,
      # 2026-10-31: "Wrap to two rows"): the count first, then `filter:`,
      # the field and `[ + row ]`. Always exactly two rows: a first row
      # too narrow for the whole text keeps the count alone
      # (`TableView.first_row`). The field shrinks to fit, down to
      # `TABLE_FILTER_MIN_W`, and drops below that.
      private def table_strip_lines(index : Int32, pass : TableViewPass, shown : Int32, total : Int32,
                                    header : Array(String), table_width : Int32,
                                    size : Int32, indent : Int32) : Array(StyledLine)
        small = table_strip_small(size)
        state = pass.state
        count = TableView.strip_text(shown, total, header, state.sort)
        # The smaller text, lowered to sit in the middle of the row and of
        # the field box, as T1 draws it.
        lower = {(ROW_HEIGHT - small) // 2 - 1, 0}.max
        cluster = table_filter_cluster_w(TABLE_FILTER_W, small, pass.can_add_column)
        left = {table_width - cluster, measure_text(count, small) + 24}.max
        room = {body_text_width - indent, 1}.max
        if left + cluster <= room
          spans = [StyledSpan.new(count, Palette.muted, small, x: 0, dy: lower)]
          return [StyledLine.new(spans + table_filter_spans(index, pass, left, TABLE_FILTER_W, small, lower, pass.can_add_column), indent)]
        end
        first = TableView.first_row(shown, total, header, state.sort) { |t| measure_text(t, small) <= room }
        field_w = {TABLE_FILTER_W, room - table_filter_cluster_w(0, small, pass.can_add_column)}.min
        field_w = nil if field_w < TABLE_FILTER_MIN_W
        # A second row too narrow for both links keeps `[ + row ]` alone, as
        # the field drops when it does not fit: a row never runs past the
        # pane. No frame draws this; decided by the lane, reported to
        # burl-coordinator.
        column = pass.can_add_column && (!field_w.nil? || measure_text("[ + row ]", small) + 6 + measure_text("[ + column ]", small) <= room)
        count_line = StyledLine.new([StyledSpan.new(first, Palette.muted, small, x: 0, dy: lower)], indent)
        controls = table_filter_spans(index, pass, 0, field_w, small, lower, column)
        # With no field and no link to show (a full table in a narrow pane)
        # there is nothing for a second row to hold: the count stands alone
        # rather than leaving an empty row over the table.
        controls.empty? ? [count_line] : [count_line, StyledLine.new(controls, indent)]
      end

      # How wide `filter:`, a field *field_w* wide and `[ + row ]` are,
      # with their gaps.
      private def table_filter_cluster_w(field_w : Int32, small : Int32, column : Bool = false) : Int32
        measure_text("filter:", small) + 6 + field_w + 6 + measure_text("[ + row ]", small) +
          (column ? 6 + measure_text("[ + column ]", small) : 0)
      end

      # `filter:`, its field *field_w* wide and `[ + row ]`, starting at
      # *x*. With no *field_w* only `[ + row ]` is drawn, at *x*, and
      # `[ + row ]` only when the table has room for one more row
      # (`#table_row_room?`).
      private def table_filter_spans(index : Int32, pass : TableViewPass, x : Int32, field_w : Int32?,
                                     small : Int32, lower : Int32, column : Bool) : Array(StyledSpan)
        spans = [] of StyledSpan
        add_x = x
        if w = field_w
          field_x = x + measure_text("filter:", small) + 6
          spans << StyledSpan.new("filter:", Palette.muted, small, x: x, dy: lower)
          spans << StyledSpan.new("", md_table_rule_color, small, x: field_x,
            box: SpanBox.new(dy: 2, w: w, h: ROW_HEIGHT - 3), action: App.table_filter_action(index))
          spans << StyledSpan.new("", RENAME_FIELD_BG, small, x: field_x + 1,
            box: SpanBox.new(dy: 3, w: w - 2, h: ROW_HEIGHT - 5))
          focused = @table_filter == index ? @table_filter_editor : nil
          text = focused ? focused.text : pass.state.filter
          spans << StyledSpan.new(text, Palette.text, small, x: field_x + 6, dy: lower) unless text.empty?
          if focused
            caret = focused.cursor.col.clamp(0, text.size)
            dx = caret > 0 ? measure_text(text[0...caret], small) : 0
            spans << StyledSpan.new("", Chrome.ink, small, x: field_x + 6 + dx,
              box: SpanBox.new(dy: 4, w: 2, h: ROW_HEIGHT - 8))
          end
          add_x = field_x + w + 6
        end
        if pass.can_add
          spans << StyledSpan.new("[ + row ]", Palette.link, small, x: add_x,
            action: App.table_add_row_action(index), dy: lower)
        end
        if column
          column_x = add_x + (pass.can_add ? measure_text("[ + row ]", small) + 6 : 0)
          spans << StyledSpan.new("[ + column ]", Palette.link, small, x: column_x,
            action: App.table_add_column_action(index), dy: lower)
        end
        spans
      end

      # The line under a filtered table (frame T2).
      private def table_hidden_line(hidden : Int32, size : Int32, indent : Int32) : StyledLine
        small = {size - 2, 10}.max
        StyledLine.new([StyledSpan.new(TableView.hidden_text(hidden), Palette.muted, small, x: 0)], indent)
      end

      # #213's hit targets for one table row's grid line: one per source
      # cell, tiling the column with no overlap, *first* being the row's
      # first cell ordinal. Past `MAX_TABLE_CELLS` a cell is drawn, wraps
      # and measures exactly as it did, and simply carries no name -- so
      # nothing is ever looked up and missed.
      private def table_cell_hits(first : Int32, columns : Int32, have : Int32, col_x : Array(Int32),
                                  widths : Array(Int32), size : Int32) : Array(StyledSpan)
        hits = [] of StyledSpan
        columns.times do |k|
          next if k >= have
          ordinal = first + k
          next if ordinal >= MAX_TABLE_CELLS
          hits << StyledSpan.new("", TABLE_CELL_HIT, size,
            x: col_x[k] - TABLE_GUTTER_PX // 2,
            box: SpanBox.new(dy: 0, w: widths[k] + TABLE_GUTTER_PX, h: ROW_HEIGHT),
            action: App.table_cell_action(ordinal))
        end
        hits
      end

      # The width a header cell keeps free at its right edge for `^` and
      # `v` (frame T1c), so a name never runs under them.
      private def table_sort_controls_w(size : Int32) : Int32
        small = {size - 2, 10}.max
        measure_text("^", small) + 6 + measure_text("v", small) + 8
      end

      # The `^` and `v` at a header cell's right edge, *right* being that
      # edge in the row's coordinates. The one lit is the table's sort.
      private def table_sort_controls(ordinal : Int32, column : Int32, sort : TableView::Sort?,
                                      right : Int32, size : Int32) : Array(StyledSpan)
        small = {size - 2, 10}.max
        down_w = measure_text("v", small)
        up_w = measure_text("^", small)
        down_x = right - 4 - down_w
        up_x = down_x - 6 - up_w
        [{TableView::Direction::Rising, "^", up_x}, {TableView::Direction::Falling, "v", down_x}].map do |(direction, glyph, x)|
          lit = sort == TableView::Sort.new(column, direction)
          StyledSpan.new(glyph, lit ? Palette.link : Palette.muted, small, x: x,
            face: lit ? Fonts::Face::Bold : Fonts::Face::Regular,
            action: App.table_sort_action(ordinal, direction))
        end
      end
    end
  end
end
