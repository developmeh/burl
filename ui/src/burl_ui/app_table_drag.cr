require "./app"
require "./table_cell"
require "./table_view"

module Burl
  module UI
    # Plan 1009, slice TABLE-DRAG: drag a table's row by its handle, and
    # the note's text follows (frames D1, D2, D3 and D6, approved by Paul,
    # 2026-10-31).
    #
    # A body row of a viewed table carries a grab target in the gutter
    # left of it, and the row under the pointer shows its handle (`::`).
    # Pressing on it and moving starts a drag. A release over the table
    # moves that one line in the note, keeping its identity, so a remark
    # on the row goes with it; Esc, or a release away from the table,
    # writes nothing. While the table is sorted the handle is greyed and
    # does not drag, because the drawing is not the note's order; while it
    # is only filtered, a drop lands right after the drawn row above it
    # (Paul: "No row drag while sorted; rows drag while filtered").
    #
    # The ghost row, the old place and the drop line follow the pointer,
    # so they are drawn over the grid after it, as the matrix's drag
    # target is: in the layout they would relay the note every frame. The
    # handle and the line under the table change only when the hovered
    # row or the drop slot does, so they are laid out with the table.
    @[Part("window")]
    class App
      # Where one viewed table's rows were laid out, recorded by the pass
      # that drew them, for the drag to turn a pointer into a slot and to
      # draw over. `rows` are the drawn body rows in drawing order:
      # {source row index, first grid line, source line}.
      record TableRowGeo, base : Int32, columns : Int32, indent : Int32,
        col_x : Array(Int32), widths : Array(Int32), top : Int32,
        rows : Array({Int32, Int32, Int32}), bottom : Int32, sorted : Bool

      @table_row_geo = {} of Int32 => TableRowGeo
      # The row under the pointer, by its first cell's ordinal, and a
      # script's pin of it. The pin wins, since a script cannot hover.
      @table_row_hover : Int32? = nil
      @table_row_hover_pinned : Int32? = nil
      # The press on a handle, the row being dragged (both by first-cell
      # ordinal) and the slot a release would drop at; nil for none.
      @table_row_press : Int32? = nil
      @table_row_press_x = 0
      @table_row_press_y = 0
      @table_row_drag : Int32? = nil
      @table_row_slot : Int32? = nil
      # Which row is held, by what does not move when lines are written
      # above it: the note, the row's line id in the buffer, and its text
      # for a line with no id yet. The ordinals above are re-found from it
      # every frame, so a write mid-drag cannot hand the drag to whichever
      # row slid into its place, nor a note switch to another note's table
      # (burl-support's T1 and T2).
      @table_row_held : {Int64, String?, String}? = nil

      # What the line under the table and the handle read from here, for
      # `@body_structured_memo`'s key.
      alias TableDragKey = {Int32?, Int32?, Int32?, Int32?, Int32?}

      private def table_drag_key : TableDragKey
        {@table_row_hover_pinned || @table_row_hover, @table_row_drag, @table_row_slot, @table_col_drag, @table_col_slot}
      end

      def self.table_row_grab_action(ordinal : Int32) : String
        "table-row-grab:#{ordinal}"
      end

      def table_row_dragging? : Bool
        !@table_row_drag.nil?
      end

      # Esc's answer for the body pane's two drags, the matrix's quadrant
      # drag and this one: one call, so the Escape arm stays one line.
      def cancel_body_drags : Nil
        cancel_matrix_drag
        cancel_table_row_drag
        cancel_table_column_drag
        cancel_board_drag
        cancel_board_naming
      end

      # Abandon a drag or a press: Esc's whole answer, and a release's
      # cleanup.
      def cancel_table_row_drag : Nil
        @table_row_press = nil
        @table_row_drag = nil
        @table_row_held = nil
        @table_row_slot = nil
      end

      # --- layout ---------------------------------------------------------

      # What `#append_table` adds to a grid row's first line beyond its
      # cells: the header's sort controls (TABLE-VIEW), or a body row's
      # grab target and, on the hovered row, its handle. A body row's place
      # is recorded here as it is laid out, *line* being the grid line it
      # starts on and *source_line* the note line it came from.
      private def table_row_extras(pass : TableViewPass, index : Int32, base_ordinal : Int32, r : Int32,
                                   header : Bool, have : Int32, col_x : Array(Int32), widths : Array(Int32),
                                   size : Int32, line : Int32, source_line : Int32?) : Array(StyledSpan)
        return table_header_controls(pass, base_ordinal, have, col_x, widths, size) if header
        return [] of StyledSpan unless pass.viewed && source_line
        record_table_row!(pass, index, base_ordinal, col_x, widths, r, line, source_line - 1)
        ordinal = base_ordinal + r * col_x.size
        spans = [StyledSpan.new("", TABLE_CELL_HIT, size, x: -BODY_GUTTER_W,
          box: SpanBox.new(dy: 0, w: BODY_GUTTER_W, h: ROW_HEIGHT), action: App.table_row_grab_action(ordinal))]
        if (@table_row_hover_pinned || @table_row_hover) == ordinal && !table_row_dragging?
          greyed = !pass.state.sort.nil?
          spans.unshift(StyledSpan.new("::", greyed ? Chrome.rule : Palette.muted, size, x: -BODY_GUTTER_W + 3,
            face: Fonts::Face::Bold))
        end
        spans
      end

      private def record_table_row!(pass : TableViewPass, index : Int32, base : Int32, col_x : Array(Int32),
                                    widths : Array(Int32), r : Int32, line : Int32, source_line : Int32) : Nil
        geo = @table_row_geo[index]? || TableRowGeo.new(base, col_x.size, @md_indent, col_x, widths, line,
          [] of {Int32, Int32, Int32}, line, !pass.state.sort.nil?)
        geo.rows << {r, line, source_line}
        @table_row_geo[index] = geo
      end

      # Closes table *index*'s recorded place at grid line *bottom*, the
      # line after its last row: before the totals strip under it
      # (TABLE-TOTALS), so a drop and an outline end at the rows.
      private def close_table_rows!(index : Int32, bottom : Int32) : Nil
        geo = @table_row_geo[index]?
        @table_row_geo[index] = geo.copy_with(bottom: bottom) if geo
      end

      # The line under a viewed table while one of its rows is dragged
      # (D2's "moving 1 row above ..."), or while a row of it is hovered
      # and it is sorted (D6).
      private def append_table_drag_line(lines : Array(StyledLine), index : Int32, size : Int32, indent : Int32) : Nil
        if column_text = table_column_drag_text(index)
          small = {size - 2, 10}.max
          lines << StyledLine.new([StyledSpan.new(column_text, Palette.muted, small, x: 0)], indent)
          return
        end
        geo = @table_row_geo[index]?
        return unless geo
        text = table_drag_text(geo)
        return unless text
        small = {size - 2, 10}.max
        lines << StyledLine.new([StyledSpan.new(text, Palette.muted, small, x: 0)], indent)
      end

      private def table_drag_text(geo : TableRowGeo) : String?
        if (dragged = @table_row_drag) && table_row_geo_of(dragged).try(&.base) == geo.base
          slot = @table_row_slot
          return "moving 1 row - release over the table to drop, Esc to cancel" unless slot
          name = ->(row : {Int32, Int32, Int32}) { table_row_name(row[2]) }
          where = slot < geo.rows.size ? %(above "#{name.call(geo.rows[slot])}") : %(below "#{name.call(geo.rows.last)}")
          return "moving 1 row #{where} - release to drop, Esc to cancel"
        end
        hovered = @table_row_hover_pinned || @table_row_hover
        if geo.sorted && hovered && table_row_geo_of(hovered).try(&.base) == geo.base
          return "rows move in the note's order: clear the sort to drag one"
        end
        nil
      end

      # A row's first cell, as its source has it, to name the row by.
      private def table_row_name(source_line : Int32) : String
        text = @md_source_lines[source_line]?
        text ? BurlMd::TableSource.cell(text, 0).try(&.strip) || "" : ""
      end

      # The recorded table a row's first-cell *ordinal* is in.
      private def table_row_geo_of(ordinal : Int32) : TableRowGeo?
        @table_row_geo.values.find { |geo| geo.rows.any? { |row| geo.base + row[0] * geo.columns == ordinal } }
      end

      # Forget every table's recorded place: at the top of a layout pass,
      # from `#table_view_pass` on its first table, so a table that is gone
      # leaves nothing behind for a pointer to find.
      private def forget_table_rows! : Nil
        @table_row_geo.clear
        @table_head_geo.clear
        forget_table_totals!
      end

      # --- hover ----------------------------------------------------------

      # Per frame, from `#update_body_link_cursor`: the row under the
      # pointer, whether over its grab target or over one of its cells.
      private def note_table_row_hover(action : String?) : Nil
        @table_row_hover = action ? table_row_of_action(action) : nil
      end

      private def table_row_of_action(action : String) : Int32?
        if n = action.lchop?("table-row-grab:").try(&.to_i?)
          return n
        end
        n = action.lchop?("table-cell:").try(&.to_i?)
        return nil unless n
        @table_row_geo.values.each do |geo|
          next unless n >= geo.base
          row = (n - geo.base) // geo.columns
          first = geo.base + row * geo.columns
          return first if geo.rows.any? { |r| r[0] == row }
        end
        nil
      end

      # --- the gesture ----------------------------------------------------

      # One frame of the handle's mouse: true when it consumed the frame.
      # A press on a sorted table's handle is consumed and does nothing,
      # so it cannot fall through and start some other gesture.
      #
      # A press held while the editor opens, or the note's format changes,
      # is dropped there and then: otherwise the release, unseen while
      # editing, would leave the press and slot armed, and the first frame
      # back would drop with no gesture at all (burl-support's T3). For the
      # same reason the drop is taken on the release's edge only, as the
      # matrix's is.
      def handle_table_row_mouse(mx : Int32, my : Int32) : Bool
        if @body_format != "markdown" || editing_body?
          cancel_table_row_drag if @table_row_press
          return false
        end
        if Raylib::MouseButton::Left.pressed? && in_body_pane?(mx, my)
          ordinal = body_action_at(mx, my).try(&.lchop?("table-row-grab:")).try(&.to_i?)
          return false unless ordinal
          geo = table_row_geo_of(ordinal)
          return true if geo.nil? || geo.sorted
          commit_table_cell! if @table_cell
          leave_table_filter!
          @table_row_held = table_row_identity(ordinal)
          return true unless @table_row_held
          @table_row_press = ordinal
          @table_row_press_x = mx
          @table_row_press_y = my
          return true
        end
        return false unless @table_row_press
        held = table_row_held_ordinal
        unless held
          cancel_table_row_drag
          return true
        end
        @table_row_press = held
        @table_row_drag = held if @table_row_drag
        if Raylib::MouseButton::Left.down?
          if @table_row_drag.nil? &&
             ((mx - @table_row_press_x).abs > DRAG_THRESHOLD_PX || (my - @table_row_press_y).abs > DRAG_THRESHOLD_PX)
            @table_row_drag = held
          end
          @table_row_slot = table_row_slot_at(mx, my) if @table_row_drag
          return true
        end
        if Raylib::MouseButton::Left.released? && @table_row_drag && (slot = @table_row_slot)
          drop_table_row!(held, slot)
        end
        cancel_table_row_drag
        true
      end

      # What does not move about the row whose first cell is *ordinal*:
      # its note, its line's id in the buffer, and its text. Nil when no
      # viewed table has that row.
      private def table_row_identity(ordinal : Int32) : {Int64, String?, String}?
        note = @body_note_id
        geo = table_row_geo_of(ordinal)
        return nil unless note && geo
        line = geo.rows.find { |row| geo.base + row[0] * geo.columns == ordinal }.try(&.[2])
        return nil unless line && line < @body_editor.line_count
        {note, @body_editor.line_id(line), @body_editor.line(line)}
      end

      # The held row's first-cell ordinal in the layout on screen now, or
      # nil when its note is no longer the one shown, the row is gone, or
      # its table is now sorted. Found by the row's line id, or by its text
      # for a line with no id yet.
      private def table_row_held_ordinal : Int32?
        # Laid out first (memoised: it relays only if the buffer moved), so
        # a write that landed this frame is looked up in this frame's rows,
        # not the last one's (burl-support's re-read).
        structured_body_lines
        held = @table_row_held
        return nil unless held && held[0] == @body_note_id
        @table_row_geo.each_value do |geo|
          next if geo.sorted
          geo.rows.each do |(r, _, line)|
            next unless line < @body_editor.line_count
            id = held[1]
            same = id ? @body_editor.line_id(line) == id : @body_editor.line(line) == held[2]
            return geo.base + r * geo.columns if same
          end
        end
        nil
      end

      # The slot a release at (*mx*, *my*) would drop the dragged row at:
      # how many of the drawn rows' middles are above the pointer. Nil
      # away from the table, so a release there writes nothing.
      private def table_row_slot_at(mx : Int32, my : Int32) : Int32?
        dragged = @table_row_drag
        geo = dragged ? table_row_geo_of(dragged) : nil
        return nil unless geo
        left = body_text_x + geo.indent
        right = left + (geo.col_x.last + geo.widths.last)
        return nil unless left - BODY_GUTTER_W <= mx <= right + BODY_GUTTER_W
        at = (my - body_text_top) / ROW_HEIGHT.to_f + @body_scroll.offset
        return nil unless geo.top - 1 <= at <= geo.bottom + 1
        ends = geo.rows.map_with_index { |_, i| geo.rows[i + 1]?.try(&.[1]) || geo.bottom }
        geo.rows.each_index.count { |i| (geo.rows[i][1] + ends[i]) / 2.0 < at }
      end

      # D3: the dragged row's line moved to where *slot* says, as one undo
      # entry that keeps its identity, and written. Refused, writing
      # nothing, for a table that is sorted, gone, or no longer drawn.
      def drop_table_row!(ordinal : Int32, slot : Int32) : Nil
        return unless @body_format == "markdown"
        return if editing_body?
        return unless @body_note_id
        structured_body_lines
        geo = table_row_geo_of(ordinal)
        return if geo.nil? || geo.sorted
        moving = geo.rows.find { |row| geo.base + row[0] * geo.columns == ordinal }.try(&.[2])
        return unless moving
        to = TableView.drop_line(geo.rows.map(&.[2]), moving, slot)
        return unless to
        return if gesture_refused?("move a table row")
        before = body_text
        return unless @body_editor.move_line(moving, to)
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
      end

      # --- drawing over the grid -------------------------------------------

      # D2 over the grid: the dragged row's old place as a dashed outline,
      # a blue line where it would land, and the row itself following the
      # pointer. After `#draw_structured`, from `#draw_body_pane`.
      def draw_table_row_drag : Nil
        dragged = @table_row_drag
        return unless dragged
        geo = table_row_geo_of(dragged)
        return unless geo
        index = geo.rows.index { |row| geo.base + row[0] * geo.columns == dragged }
        return unless index
        left = body_text_x + geo.indent
        width = geo.col_x.last + geo.widths.last
        row_y = ->(line : Int32) { (line - @body_scroll.offset) * ROW_HEIGHT + body_text_top }
        ends = geo.rows.map_with_index { |_, i| geo.rows[i + 1]?.try(&.[1]) || geo.bottom }
        top = row_y.call(geo.rows[index][1])
        height = (ends[index] - geo.rows[index][1]) * ROW_HEIGHT
        Raylib.draw_rectangle(left - TABLE_GUTTER_PX // 2, top, width + TABLE_GUTTER_PX, height, Palette.background)
        draw_dashed_box(left - 2, top, width + 4, height)
        if slot = @table_row_slot
          line = slot < geo.rows.size ? geo.rows[slot][1] : geo.bottom
          Raylib.draw_rectangle(left - 4, row_y.call(line) - 1, width + 8, 3, Palette.link)
        end
        # A script cannot move the pointer, so a pinned drag draws its ghost
        # just under the line it would land at; a mouse's follows the pointer.
        pinned_slot = @table_row_hover_pinned ? @table_row_slot : nil
        ghost_y = if pinned_slot
                    row_y.call(pinned_slot < geo.rows.size ? geo.rows[pinned_slot][1] : geo.bottom) + 4
                  else
                    Raylib.get_mouse_y - ROW_HEIGHT // 2
                  end
        draw_table_row_ghost(geo, geo.rows[index][2], left + 10, ghost_y, width)
      end

      private def draw_table_row_ghost(geo : TableRowGeo, source_line : Int32, x : Int32, y : Int32, width : Int32) : Nil
        Raylib.draw_rectangle(x - 1, y - 1, width + 2, ROW_HEIGHT + 2, Palette.link)
        Raylib.draw_rectangle(x, y, width, ROW_HEIGHT, Palette.background)
        text = @md_source_lines[source_line]? || ""
        BurlMd::TableSource.cells(text).each_with_index do |(a, b), k|
          next unless k < geo.col_x.size
          draw_text(text[a...b].strip, x + geo.col_x[k], y + 2, @settings.font_size, Palette.text)
        end
      end

      # A dashed outline of filled rectangles (`checks.burl-gl-primitives`).
      private def draw_dashed_box(x : Int32, y : Int32, w : Int32, h : Int32, ink : Raylib::Color = Chrome.rule) : Nil
        (0...w).step(6) do |dx|
          Raylib.draw_rectangle(x + dx, y, {3, w - dx}.min, 1, ink)
          Raylib.draw_rectangle(x + dx, y + h - 1, {3, w - dx}.min, 1, ink)
        end
        (0...h).step(6) do |dy|
          Raylib.draw_rectangle(x, y + dy, 1, {3, h - dy}.min, ink)
          Raylib.draw_rectangle(x + w - 1, y + dy, 1, {3, h - dy}.min, ink)
        end
      end

      # --- script steps -----------------------------------------------------

      # `table-row-hover:N` pins the hovered row; `table-row-drag-hover:N:S`
      # holds row N's drag over slot S, as a pointer mid-drag would;
      # `table-row-drop:S` releases a held drag at slot S; and
      # `table-row-drag:N:S` is a whole drag, pressed and dropped. N is the row's first-cell
      # ordinal. A script cannot move the pointer, so these reach the same
      # state and the same write a mouse does.
      def run_table_row_step(step : String) : Bool
        # Steps replay before the first frame, so lay the note out first:
        # the rows' places are recorded by the layout (HANDOFF: a scripted
        # action must read the model, not last frame's drawing).
        structured_body_lines
        parts = step.split(':')
        case parts[0]
        when "table-row-hover"
          @table_row_hover_pinned = parts[1]?.try(&.to_i?)
        when "table-row-drag-hover"
          return false unless (n = parts[1]?.try(&.to_i?)) && (s = parts[2]?.try(&.to_i?))
          geo = table_row_geo_of(n)
          return true if geo.nil? || geo.sorted
          @table_row_held = table_row_identity(n)
          return true unless @table_row_held
          @table_row_hover_pinned = n
          # No `@table_row_press`: that is the mouse's, and the next frame's
          # `#handle_table_row_mouse` would find it with no button down and
          # cancel the drag before it was ever drawn (combined check 1101q,
          # `markdown-table-drag-dragging`).
          @table_row_drag = n
          @table_row_slot = s
        when "table-row-drop"
          # The release of a held drag, at slot S, found by the held row's
          # identity as a mouse release is: nothing if that row is gone or
          # its note is not the one on screen.
          return false unless s = parts[1]?.try(&.to_i?)
          held = table_row_held_ordinal
          drop_table_row!(held, s) if held && @table_row_drag
          cancel_table_row_drag
        when "table-row-drag"
          return false unless (n = parts[1]?.try(&.to_i?)) && (s = parts[2]?.try(&.to_i?))
          drop_table_row!(n, s)
          cancel_table_row_drag
        else
          return false
        end
        true
      end
    end
  end
end
