require "./app"
require "./table_cell"
require "./table_totals"

module Burl
  module UI
    # Plan 1009, slice TABLE-TOTALS: a total under a table's columns, as
    # frames totals-control, totals-count-and-sum, totals-filtered,
    # totals-mixed-text and totals-marker draw it (review 1459, approved
    # by Paul 2026-11-18).
    #
    # Under each viewed table, a strip with a muted Σ under each column,
    # muted until used as `^` and `v` are. A click cycles the column's
    # total: count, sum, off, with the sum skipped for a column with no
    # number. Which totals are on is the one write: the totals comment
    # under the table (`BurlMd.set_total`), rewritten as one undo entry,
    # and removed with its last entry (burl-coordinator's reading of
    # 2026-11-20 on plan 1009: item 3 was answered after totals-control's
    # caption was drawn, and governs). The numbers are only ever drawn.
    #
    # A total adds up the rows drawn: a filter changes it, a sort does
    # not. Under the strip, a sum that left cells out says how many, and
    # pointing at that line outlines them; a filtered table's totals say
    # how many rows they add up.
    #
    # `table_totals.cr` decides what a total says, and has the spec.
    @[Part("window")]
    class App
      # The total, Σ or left-out line under the pointer, by its action,
      # and a script's pin of it. The pin wins, since a script cannot
      # hover.
      @table_total_hover : String? = nil
      @table_total_hover_pinned : String? = nil
      # Each viewed table's left-out cells, by the header ordinal of
      # their column, as the drawn body rows' source row indexes (the
      # header being 0): what the left-out line's hover outlines.
      # Recorded by the layout pass that drew them.
      @table_total_left_out = {} of Int32 => Array(Int32)
      # The top-level tables burl-md reads in the body being laid out,
      # read once per pass.
      @md_burl_tables : Array(BurlMd::Table)? = nil

      # A column's Σ or total, named by its header cell's ordinal.
      def self.table_total_action(ordinal : Int32) : String
        "table-total:#{ordinal}"
      end

      # The line under a sum that left cells out. A target for the
      # pointer only: a click on it does nothing.
      def self.table_total_out_action(ordinal : Int32) : String
        "table-total-out:#{ordinal}"
      end

      # What the strip reads from here, for `@body_structured_memo`'s key:
      # pointing at a column that cannot be totalled adds a line.
      private def table_totals_key : String?
        @table_total_hover_pinned || @table_total_hover
      end

      # What a column that cannot be totalled says while it is pointed at
      # (burl-coordinator, 2026-11-20, ruling (d) on plan 1009).
      UNSTORABLE_TOTAL_TEXT = "this column's name can't be stored in the totals line"

      # --- the click ------------------------------------------------------

      # A click on a column's Σ or total: the next of count, sum and off,
      # written into the totals comment as one undo entry. Does nothing
      # for a column whose name the comment cannot hold; pointing at one
      # says why.
      def cycle_table_total!(ordinal : Int32) : Nil
        return unless @body_format == "markdown"
        return if editing_body?
        ref = TableCell.ref(body_text, ordinal)
        return unless ref && ref.row.zero? && table_view_gesture?(ref.table)
        return if gesture_refused?("total a table column")
        commit_table_cell! if @table_cell
        leave_table_filter!
        body = body_text
        line = TableCell.header_line(body, ref.table)
        table = line ? BurlMd.tables(body).find { |t| t.line == line } : nil
        return unless table && ref.column < table.columns && BurlMd.storable_total?(table, ref.column)
        has_number = table.rows.any? { |row| TableTotals.number?(row.cell(ref.column).try(&.strip) || "") }
        kind = TableTotals.cycle(BurlMd.totals(body, table).kind(table, ref.column), has_number)
        edit = begin
          BurlMd.set_total(body, table, ref.column, kind)
        rescue BurlMd::Error
          return
        end
        write_totals_edit!(body, edit, [] of {Int32, String})
      end

      # *edit* through the body editor as one undo entry, *rewrite*'s rows
      # (numbered as *before* stands) written in the same entry. True when
      # the buffer changed.
      private def write_totals_edit!(before : String, edit : BurlMd::Edit | BurlMd::Insertion | BurlMd::Removal | Nil,
                                     rewrite : Array({Int32, String})) : Bool
        written = case edit
                  in BurlMd::Edit
                    @body_editor.line(edit.line) == edit.before &&
                      @body_editor.replace_lines(rewrite + [{edit.line, edit.after}])
                  in BurlMd::Insertion
                    rewrite.empty? && @body_editor.line(edit.after) == edit.before &&
                      @body_editor.add_line(edit.after + 1, edit.text)
                  in BurlMd::Removal
                    @body_editor.line(edit.line) == edit.before && @body_editor.remove_line(edit.line, rewrite)
                  in Nil
                    !rewrite.empty? && @body_editor.replace_lines(rewrite)
                  end
        return false unless written
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
        true
      end

      # What a header cell's commit writes beside its own row: the totals
      # comment under the cell's new name (burl-coordinator, 2026-11-20,
      # ruling (c) on plan 1009: a rename made in the reading view
      # rewrites the comment), or removed when the new name cannot be
      # stored and it held the last total. Nil for a body cell, a table
      # burl-md does not read, or a column with no total.
      private def table_total_rename(body : String, ordinal : Int32, replaced : String) : BurlMd::Edit | BurlMd::Removal | Nil
        ref = TableCell.ref(body, ordinal)
        return nil unless ref && ref.row.zero?
        table = BurlMd.tables(body).find { |t| t.line == ref.line }
        return nil unless table && ref.column < table.columns
        name = BurlMd::TableSource.cell(replaced, ref.column).try(&.strip)
        return nil if name.nil? || name == table.header[ref.column]?
        BurlMd.rename_total(body, table, ref.column, name)
      rescue BurlMd::Error
        nil
      end

      # --- layout ---------------------------------------------------------

      # The burl-md table whose header is on 0-based line *line* of the
      # body being laid out, or nil for a table burl-md does not read.
      private def md_burl_table(line : Int32) : BurlMd::Table?
        tables = @md_burl_tables ||= BurlMd.tables(@md_source_lines.join('\n'))
        tables.find { |t| t.line == line }
      end

      # Forget what the last pass recorded: from `#forget_table_rows!`, at
      # the top of a layout pass.
      private def forget_table_totals! : Nil
        @md_burl_tables = nil
        @table_total_left_out.clear
      end

      # The strip under a viewed table, then the lines under it: each sum
      # that left cells out, then, while a filter is on, how many rows the
      # totals add up (burl-coordinator, 2026-11-20, ruling (a)), then why
      # a column pointed at cannot be totalled. Only a table burl-md
      # reads, so only one whose totals comment it can write.
      private def append_table_totals(lines : Array(StyledLine), pass : TableViewPass, head_line : Int32?,
                                      base_ordinal : Int32, col_x : Array(Int32), widths : Array(Int32),
                                      alignments : Array(Markdown::Alignment), column_rules : Array(StyledSpan),
                                      table_width : Int32, size : Int32, indent : Int32) : Nil
        return unless pass.viewed && head_line
        table = md_burl_table(head_line - 1)
        return unless table
        totals = BurlMd.totals(@md_source_lines.join('\n'), table)
        shown = pass.drawn.reject(0)
        small = table_strip_small(size)
        lower = {(ROW_HEIGHT - small) // 2 - 1, 0}.max
        hovered = table_totals_key
        spans = column_rules.dup
        # Two rules over the strip, so it reads as under the table and not
        # as one more row of it (frame totals-control).
        spans << StyledSpan.new("", md_table_rule_color, size, x: 0, box: SpanBox.new(dy: 0, w: table_width, h: 1))
        spans << StyledSpan.new("", md_table_rule_color, size, x: 0, box: SpanBox.new(dy: 3, w: table_width, h: 1))
        notes = [] of StyledSpan
        on = false
        unstorable = false
        {col_x.size, table.columns}.min.times do |k|
          ordinal = base_ordinal + k
          next if ordinal >= MAX_TABLE_CELLS
          storable = BurlMd.storable_total?(table, k)
          kind = storable ? totals.kind(table, k) : nil
          action = App.table_total_action(ordinal)
          unstorable = true if !storable && hovered == action
          align = alignments[k]? || Markdown::Alignment::None
          if kind
            on = true
            total = TableTotals.total(shown.map { |r| table.rows[r - 1]?.try(&.cell(k)) || "" }, kind)
            text = clip_to_width(total.text, widths[k], small, Fonts::Face::Bold)
            spans << StyledSpan.new(text, Palette.heading, small, face: Fonts::Face::Bold, dy: lower, action: action,
              x: aligned_x(col_x[k], widths[k], measure_text(text, small, Fonts::Face::Bold), align))
            unless total.left_out.empty?
              @table_total_left_out[ordinal] = total.left_out.map { |i| shown[i] }
              note = TableTotals.left_out_text(total.left_out.size)
              # Wider than its column, so it keeps the column's own edge
              # and runs into the next column over, as frame
              # totals-mixed-text draws it under a right-aligned sum.
              notes << StyledSpan.new(note, Palette.remark, small, action: App.table_total_out_action(ordinal),
                x: edge_x(col_x[k], widths[k], measure_text(note, small), align))
            end
          else
            spans << StyledSpan.new("Σ", Palette.muted, small, dy: lower, action: action,
              x: aligned_x(col_x[k], widths[k], measure_text("Σ", small), align))
          end
        end
        lines << StyledLine.new(spans, indent)
        lines << StyledLine.new(notes, indent) unless notes.empty?
        if on && !pass.state.filter.strip.empty?
          text = TableTotals.shown_text(shown.size)
          lines << StyledLine.new([StyledSpan.new(text, Palette.muted, small,
            x: {table_width - measure_text(text, small), 0}.max)], indent)
        end
        lines << StyledLine.new([StyledSpan.new(UNSTORABLE_TOTAL_TEXT, Palette.muted, small, x: 0)], indent) if unstorable
      end

      # Where text *w* wide starts in a column at *x*, *width* wide, as the
      # column's cells align: a total sits on the column's own edge (frame
      # totals-count-and-sum).
      private def aligned_x(x : Int32, width : Int32, w : Int32, align : Markdown::Alignment) : Int32
        case align
        when .right?  then x + {width - w, 0}.max
        when .center? then x + {width - w, 0}.max // 2
        else               x
        end
      end

      # `#aligned_x` for text that may be wider than its column: a right-
      # aligned one keeps its right edge and runs left, a centred one
      # stays centred, and any other keeps its left edge, never clamped
      # to the column.
      private def edge_x(x : Int32, width : Int32, w : Int32, align : Markdown::Alignment) : Int32
        case align
        when .right?  then x + width - w
        when .center? then x + (width - w) // 2
        else               x
        end
      end

      # *text* cut to the characters that fit *width* (burl-coordinator,
      # 2026-11-20, ruling (e): a total wider than its column is clipped
      # to it).
      private def clip_to_width(text : String, width : Int32, size : Int32, face : Fonts::Face) : String
        return text if measure_text(text, size, face) <= width
        widths = measure_prefixes(text, size, face)
        fit = widths.index { |w| w > width } || text.size
        text[0, fit]
      end

      # --- hover ----------------------------------------------------------

      # Per frame, from `#update_body_link_cursor`.
      private def note_table_total_hover(action : String?) : Nil
        @table_total_hover = action && (action.starts_with?("table-total:") || action.starts_with?("table-total-out:")) ? action : nil
      end

      # The left-out cells of the sum whose line is pointed at, outlined
      # over the grid (frame totals-mixed-text). After `#draw_structured`,
      # from `#draw_body_pane`, as the row drag's ghost is: a rectangle
      # that changes no geometry stays out of the layout.
      def draw_table_total_left_out : Nil
        ordinal = table_totals_key.try(&.lchop?("table-total-out:")).try(&.to_i?)
        rows = ordinal ? @table_total_left_out[ordinal]? : nil
        return unless ordinal && rows
        geo = @table_row_geo.values.find { |g| g.base <= ordinal < g.base + g.columns }
        return unless geo
        k = ordinal - geo.base
        left = body_text_x + geo.indent + geo.col_x[k] - 3
        width = geo.widths[k] + 6
        ends = geo.rows.map_with_index { |_, i| geo.rows[i + 1]?.try(&.[1]) || geo.bottom }
        geo.rows.each_with_index do |row, i|
          next unless rows.includes?(row[0])
          top = (row[1] - @body_scroll.offset) * ROW_HEIGHT + body_text_top
          draw_dashed_box(left, top + 1, width, (ends[i] - row[1]) * ROW_HEIGHT - 2, Palette.remark)
        end
      end

      # --- script steps -----------------------------------------------------

      # `table-total-hover:N` pins the pointer on the Σ or total of the
      # column whose header ordinal is N, and `table-total-hover-out:N` on
      # its left-out line, as a pointer would; `table-total-hover-off`
      # lets go. A script cannot move the pointer.
      def run_table_total_step?(step : String) : Bool
        return false unless step.starts_with?("table-total-hover")
        structured_body_lines
        if n = step.lchop?("table-total-hover-out:").try(&.to_i?)
          @table_total_hover_pinned = App.table_total_out_action(n)
        elsif n = step.lchop?("table-total-hover:").try(&.to_i?)
          @table_total_hover_pinned = App.table_total_action(n)
        elsif step == "table-total-hover-off"
          @table_total_hover_pinned = nil
        else
          return false
        end
        true
      end
    end
  end
end
