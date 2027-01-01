require "./app"
require "./table_cell"
require "./table_view"

module Burl
  module UI
    # Plan 1009, slice TABLE-DRAG, the column half: drag a table's column,
    # and the note's text follows (frames D4 and D5 on review 1057; the
    # press that starts it is REVIEW 1849's question).
    #
    # A column is a piece of every line of its table, so the drop is one
    # write of the header, the delimiter row and every row, each a line the
    # table already has (`BurlMd.move_column`), and each keeps its identity.
    # A remark on a row stays on it. The drop goes in as one undo entry and
    # is also remembered as the reading view's newest answer, so Ctrl+Z
    # takes it back as it does a column added or removed.
    #
    # `BurlMd.move_column` refuses a table where a cell could land under
    # the wrong name (two columns with one name, a row with another number
    # of cells than the header, plan 1009 slice 12's residuals), and this
    # file refuses a table with formatting on any of its lines, whose
    # offsets a reorder would point at other words. A refusal writes
    # nothing and says why. A move never also adds, removes or renames a
    # column. Unlike a row, a column drags in a sorted or filtered table,
    # since a column's place does not depend on the rows' order.
    #
    # The column follows the pointer, its old place is a dashed outline and
    # a bar shows where it lands, so they are drawn over the grid after it
    # (`#draw_table_column_drag`), as the row drag's are; the line under
    # the table changes only when the slot does, so it is laid out with it.
    @[Part("window")]
    class App
      # A viewed table's header, as the layout pass drew it: the grid line
      # it starts on and the note line it came from (0-based).
      record TableHeadGeo, grid_line : Int32, source_line : Int32

      @table_head_geo = {} of Int32 => TableHeadGeo
      # The press on a column's name (by the table's header and the
      # column's name, below), where it landed, the column being dragged
      # and the slot a release would drop at: the column it would land
      # before, `columns` for the right end. Nil for none.
      @table_col_press : Int32? = nil
      @table_col_press_x = 0
      @table_col_press_y = 0
      @table_col_drag : Int32? = nil
      @table_col_slot : Int32? = nil
      # What does not move when a line is written above the table: the
      # note, the header line's id in the buffer, its text for a line with
      # no id yet, and the column's name. The table and the column index
      # are re-found from it every frame (as `@table_row_held` is), so a
      # write mid-drag cannot hand the drag to another table's column.
      @table_col_held : {Int64, String?, String, String}? = nil

      # The two scripted drag families, so `#run_script_steps` has one branch for them.
      def table_drag_step?(step : String) : Bool
        step.starts_with?("table-row-") || step.starts_with?("table-col-")
      end

      def run_table_drag_step(step : String) : Bool
        step.starts_with?("table-col-") ? run_table_column_step(step) : run_table_row_step(step)
      end

      def table_column_dragging? : Bool
        !@table_col_drag.nil?
      end

      @body_grab_cursor = false

      # Whether the grab cursor is not what the pointer last showed.
      private def table_grab_cursor_changed?(grab : Bool) : Bool
        grab != @body_grab_cursor
      end

      # The cursor for the pointer: the grab cursor over a column's name, or
      # else the hand over anything that acts. Remembers the grab, so only this
      # file writes it.
      private def table_cursor_for(grab : Bool, hand : Bool) : Raylib::MouseCursor
        @body_grab_cursor = grab
        grab ? Raylib::MouseCursor::ResizeAll : (hand ? Raylib::MouseCursor::PointingHand : Raylib::MouseCursor::Default)
      end

      # Whether the pointer shows the grab cursor: over a header name a press
      # would drag, or while a column is being dragged.
      private def table_column_grab_cursor?(action : String?) : Bool
        return true if table_column_dragging?
        !table_header_cell_of_action(action).nil? && @body_format == "markdown" && !editing_body?
      end

      def cancel_table_column_drag : Nil
        @table_col_pinned = false
        @table_col_press = nil
        @table_col_drag = nil
        @table_col_slot = nil
        @table_col_held = nil
      end

      # --- layout ---------------------------------------------------------

      # Records table *index*'s header, from `#table_row_extras`.
      private def record_table_head!(index : Int32, line : Int32, source_line : Int32) : Nil
        @table_head_geo[index] = TableHeadGeo.new(line, source_line)
      end

      # The held column's table index and column index in the layout on
      # screen now, or nil when its note is no longer the one shown, or its
      # table or column is gone.
      private def table_column_held_now(relay : Bool = true) : {Int32, Int32}?
        structured_body_lines if relay
        held = @table_col_held
        return nil unless held && held[0] == @body_note_id
        @table_head_geo.each do |index, head|
          next unless head.source_line < @body_editor.line_count
          id = held[1]
          same = id ? @body_editor.line_id(head.source_line) == id : @body_editor.line(head.source_line) == held[2]
          next unless same
          text = @md_source_lines[head.source_line]? || next
          column = BurlMd::TableSource.cells(text).index { |(a, b)| text[a...b].strip == held[3] }
          return {index, column} if column
        end
        nil
      end

      # What the line under table *index* says while one of its columns is
      # dragged: D4's "moving column X before Y".
      private def table_column_drag_text(index : Int32) : String?
        column = @table_col_drag
        return nil unless column
        now = table_column_held_now(relay: false)
        return nil unless now && now[0] == index
        head = @table_head_geo[index]?
        text = head ? @md_source_lines[head.source_line]? : nil
        return nil unless text
        names = BurlMd::TableSource.cells(text).map { |(a, b)| text[a...b].strip }
        moving = names[now[1]]? || return nil
        slot = @table_col_slot
        return %(moving column "#{moving}" - release over the table to drop, Esc to cancel) unless slot
        where = slot < names.size ? %(before "#{names[slot]}") : %(after "#{names.last}")
        %(moving column "#{moving}" #{where} - release to drop, Esc to cancel)
      end

      # --- the gesture ----------------------------------------------------

      # Arms a press on column *column*'s name in table *index*: the next
      # frames drag it once the pointer has moved past the threshold. False
      # for a table the drag does not apply to, so the press stays the
      # click it was.
      def arm_table_column_press!(index : Int32, column : Int32, mx : Int32, my : Int32) : Bool
        return false if @body_format != "markdown" || editing_body?
        note = @body_note_id || return false
        head = @table_head_geo[index]?
        geo = @table_row_geo[index]?
        return false unless head && geo && column < geo.columns
        text = @md_source_lines[head.source_line]?
        return false unless text && head.source_line < @body_editor.line_count
        name = BurlMd::TableSource.cell(text, column).try(&.strip)
        return false unless name
        @table_col_held = {note, @body_editor.line_id(head.source_line), @body_editor.line(head.source_line), name}
        @table_col_press = column
        @table_col_press_x = mx
        @table_col_press_y = my
        true
      end

      # One frame of the real mouse; see `#table_column_mouse`.
      def handle_table_column_mouse(mx : Int32, my : Int32) : Bool
        left = Raylib::MouseButton::Left
        table_column_mouse(mx, my, left.pressed?, left.down?, left.released?)
      end

      # One frame of the mouse, the buttons given as arguments so a spec can
      # drive it: true when it consumed the frame.
      #
      # A press on a header cell's name arms the gesture and is consumed, so
      # the click that would open the name for editing waits. Past the drag
      # threshold it is a drag. Released without having moved it was a click
      # after all, and is replayed at the pixel it went down on, as the
      # matrix's press is (`#handle_matrix_mouse`): a zero-distance drag and
      # an ordinary click are one gesture (REVIEW 1849, option B: no drawn
      # handle, a click still edits the name, `^` and `v` still sort).
      #
      # A press held while the editor opens or the note's format changes is
      # dropped there and then, for the reason `#handle_table_row_mouse`
      # gives (burl-support's T3).
      def table_column_mouse(mx : Int32, my : Int32, pressed : Bool, down : Bool, released : Bool) : Bool
        return press_table_column_name(mx, my) if pressed && @table_col_press.nil?
        return false unless @table_col_press
        if @body_format != "markdown" || editing_body?
          cancel_table_column_drag
          return false
        end
        now = table_column_held_now
        unless now
          cancel_table_column_drag
          return true
        end
        @table_col_press = now[1]
        @table_col_drag = now[1] if @table_col_drag
        if down
          if @table_col_drag.nil? &&
             ((mx - @table_col_press_x).abs > DRAG_THRESHOLD_PX || (my - @table_col_press_y).abs > DRAG_THRESHOLD_PX)
            @table_col_drag = now[1]
          end
          @table_col_slot = table_column_slot_at(now[0], mx, my) if @table_col_drag
          return true
        end
        if released && @table_col_drag && (slot = @table_col_slot)
          drop_table_column!(now[0], now[1], slot)
        elsif released && @table_col_drag.nil?
          press_x, press_y = @table_col_press_x, @table_col_press_y
          cancel_table_column_drag
          handle_click(press_x, press_y)
        end
        cancel_table_column_drag
        true
      end

      # The press on a header cell's name: armed when the pointer is on one
      # of a viewed table. A name being edited has no target drawn over it,
      # so a press there places the caret as it always did (a spec holds that
      # to account). A press on `^` or `v`, which carry their own actions,
      # never gets here.
      private def press_table_column_name(mx : Int32, my : Int32) : Bool
        return false unless in_body_pane?(mx, my)
        return false if @body_format != "markdown" || editing_body?
        cell = table_header_cell_of_action(body_action_at(mx, my))
        return false unless cell
        arm_table_column_press!(cell[0], cell[1], mx, my)
      end

      # The header cell *action* is the hit target of, as {table index,
      # column, cell ordinal}: a header cell's ordinal is its table's first
      # ordinal plus its column. Nil for any other action.
      private def table_header_cell_of_action(action : String?) : {Int32, Int32, Int32}?
        n = action.try(&.lchop?("table-cell:")).try(&.to_i?) || return nil
        @table_row_geo.each do |index, geo|
          return {index, n - geo.base, n} if geo.base <= n < geo.base + geo.columns
        end
        nil
      end

      # Whether the pointer at (*mx*, *my*) is over a header name a press
      # would drag: where the grab cursor shows.
      def table_column_grab_at?(mx : Int32, my : Int32) : Bool
        return false unless in_body_pane?(mx, my)
        return false if @body_format != "markdown" || editing_body?
        !table_header_cell_of_action(body_action_at(mx, my)).nil?
      end

      # The slot a release at (*mx*, *my*) would drop the dragged column
      # at: how many columns' middles are left of the pointer. Nil away from
      # the table, so a release there writes nothing.
      private def table_column_slot_at(index : Int32, mx : Int32, my : Int32) : Int32?
        geo = @table_row_geo[index]?
        head = @table_head_geo[index]?
        return nil unless geo && head
        left = body_text_x + geo.indent
        right = left + (geo.col_x.last + geo.widths.last)
        return nil unless left - TABLE_GUTTER_PX <= mx <= right + TABLE_GUTTER_PX
        at = (my - body_text_top) / ROW_HEIGHT.to_f + @body_scroll.offset
        return nil unless head.grid_line - 1 <= at <= geo.bottom + 1
        geo.col_x.each_index.count { |k| left + geo.col_x[k] + geo.widths[k] / 2.0 < mx }
      end

      # D5: column *column* of table *index* moved to just before *slot*,
      # as one undo entry that keeps every line's identity, and written.
      # Refused, writing nothing, for a table that is gone or not drawn, for
      # formatting on any of its lines, and for whatever `BurlMd.move_column`
      # refuses; a refusal that the person can fix says so.
      def drop_table_column!(index : Int32, column : Int32, slot : Int32) : Nil
        return if @body_format != "markdown" || editing_body? || @body_note_id.nil?
        structured_body_lines
        head = @table_head_geo[index]?
        return unless head
        return if gesture_refused?("move a table column")
        commit_table_cell! if @table_cell
        body = body_text
        table = BurlMd.tables(body).find { |t| t.line == head.source_line }
        return unless table && column < table.columns && slot <= table.columns
        if table_has_formatting?(body, table)
          say_status!("column not moved: a line of this table has formatting")
          return
        end
        edits = begin
          BurlMd.move_column(body, table, column, slot)
        rescue error : BurlMd::Error
          say_status!("column not moved: #{error.message}")
          return
        end
        return if edits.empty?
        return unless write_question_edits!(body, edits, answer: true, what: "column move")
        remap_table_sort_column!(table_view_id(index, head.source_line), column, slot)
      end

      # Whether any rich span (bold, italic, colour) touches a line of
      # *table*. A span is an offset into the note, and moving the cells
      # of a line would point it at other words.
      private def table_has_formatting?(body : String, table : BurlMd::Table) : Bool
        return false if @rich_spans.empty?
        lines = body.split('\n')
        first = lines.first(table.line).sum { |l| l.size + 1 }
        last = table.last_line
        from = first
        to = first + lines[table.line..last].sum { |l| l.size + 1 }
        @rich_spans.any? { |span| span.from < to && span.to > from }
      end

      # The table's sort follows its columns: a sort on the moved column
      # follows it, and one on a column it passed shifts by one.
      private def remap_table_sort_column!(id : String, from : Int32, slot : Int32) : Nil
        state = table_view(id)
        sort = state.sort
        return unless sort
        landed = slot > from ? slot - 1 : slot
        order = (0..{sort.column, from, slot}.max).to_a
        order.delete_at(from)
        order.insert(landed, from)
        position = order.index(sort.column) || return
        @table_views[id] = state.copy_with(sort: TableView::Sort.new(position, sort.direction))
      end

      # --- drawing over the grid -------------------------------------------

      # D4 over the grid: the column's old place as a dashed outline, a
      # blue bar where it would land, and the column itself following the
      # pointer. After `#draw_structured`, from `#draw_body_pane`.
      def draw_table_column_drag : Nil
        column = @table_col_drag
        return unless column
        now = table_column_held_now
        return unless now
        index = now[0]
        column = now[1]
        geo = @table_row_geo[index]?
        head = @table_head_geo[index]?
        return unless geo && head
        left = body_text_x + geo.indent
        row_y = ->(line : Int32) { (line - @body_scroll.offset) * ROW_HEIGHT + body_text_top }
        top = row_y.call(head.grid_line)
        height = (geo.bottom - head.grid_line) * ROW_HEIGHT
        x = left + geo.col_x[column] - TABLE_GUTTER_PX // 2
        w = geo.widths[column] + TABLE_GUTTER_PX
        Raylib.draw_rectangle(x + 1, top, w - 1, height, Palette.background)
        draw_dashed_box(x + 1, top, w - 2, height)
        slot = @table_col_slot
        bar_x = nil.as(Int32?)
        if slot
          bar_x = slot < geo.columns ? left + geo.col_x[slot] - TABLE_GUTTER_PX // 2 : left + geo.col_x.last + geo.widths.last + TABLE_GUTTER_PX // 2
          Raylib.draw_rectangle(bar_x - 1, top, 3, height, Palette.link)
        end
        # A script cannot move the pointer, so a pinned drag draws its ghost
        # just right of the bar it would land at; a mouse's follows the pointer.
        ghost_x = if @table_col_pinned && bar_x
                    bar_x + 22
                  else
                    Raylib.get_mouse_x - geo.widths[column] // 2
                  end
        draw_table_column_ghost(geo, head, column, ghost_x, top - 4)
      end

      @table_col_pinned = false

      private def draw_table_column_ghost(geo : TableRowGeo, head : TableHeadGeo, column : Int32, x : Int32, y : Int32) : Nil
        width = geo.widths[column] + 4
        lines = [{head.grid_line, head.source_line}] + geo.rows.map { |row| {row[1], row[2]} }
        height = (geo.bottom - head.grid_line) * ROW_HEIGHT + 8
        Raylib.draw_rectangle(x - 1, y - 1, width + 2, height + 2, Palette.link)
        Raylib.draw_rectangle(x, y, width, height, Palette.background)
        lines.each_with_index do |(grid, source), n|
          text = @md_source_lines[source]? || next
          cell = BurlMd::TableSource.cell(text, column).try(&.strip) || next
          draw_text(cell, x + 6, y + 4 + (grid - head.grid_line) * ROW_HEIGHT + 2, @settings.font_size,
            n.zero? ? Palette.link : Palette.text)
        end
      end

      # --- script steps -----------------------------------------------------

      # `table-col-drag-hover:T:C:S` holds column C of table T (its index in
      # the note) mid-drag over slot S, as a pointer would;
      # `table-col-drop:S` releases a held drag at slot S; and
      # `table-col-drag:T:C:S` is a whole drag, pressed and dropped. A
      # script cannot move the pointer, so these reach the same state and
      # the same write a mouse does.
      def run_table_column_step(step : String) : Bool
        structured_body_lines
        parts = step.split(':')
        case parts[0]
        when "table-col-drag-hover"
          return false unless (t = parts[1]?.try(&.to_i?)) && (c = parts[2]?.try(&.to_i?)) && (s = parts[3]?.try(&.to_i?))
          return true unless arm_table_column_press!(t, c, 0, 0)
          # No `@table_col_press`, which is the mouse's: the next frame's
          # `#handle_table_column_mouse` would find it with no button down
          # and cancel the drag before it was drawn (as the row's step).
          @table_col_press = nil
          @table_col_drag = c
          @table_col_slot = s
          @table_col_pinned = true
        when "table-col-drop"
          return false unless s = parts[1]?.try(&.to_i?)
          now = table_column_held_now
          drop_table_column!(now[0], now[1], s) if now && @table_col_drag
          cancel_table_column_drag
          @table_col_pinned = false
        when "table-col-drag"
          return false unless (t = parts[1]?.try(&.to_i?)) && (c = parts[2]?.try(&.to_i?)) && (s = parts[3]?.try(&.to_i?))
          drop_table_column!(t, c, s)
          cancel_table_column_drag
        else
          return false
        end
        true
      end
    end
  end
end
