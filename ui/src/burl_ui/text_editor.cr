module Burl
  module UI
    # D4: the note-body editor pane. raygui has no multi-line text editor
    # at all (docs/design/0001-ui-overview.md SS4 calls this "the second-
    # largest widget risk after the tree"), so cursor movement, selection,
    # word wrap, undo, cut/copy/paste, and hit-testing over wrapped lines
    # are all hand-built here -- kept independent of raylib for the same
    # reason `TreeView` (D2) and `EditController` (D3) are: this is the
    # part with real logic worth testing without a GPU.
    #
    # Model: a logical line array (`@lines`, no element ever contains
    # "\n") plus a `{row, col}` cursor into it, `col` counted in
    # characters. Word wrap is a read-only *projection* of that model at
    # a caller-supplied `wrap_width` -- `wrapped_lines` -- computed on
    # demand rather than kept incrementally in sync, the same
    # not-worth-optimising-yet call `TreeView#visible_rows` makes, and
    # for the same reason: single-user desktop note bodies are not
    # megabytes of text re-wrapped every frame. `wrap_width` is a
    # parameter to every wrap-aware method rather than stored state,
    # because only the caller (the raylib draw loop) knows the viewport
    # width, same division of responsibility as `TreeView`'s
    # "virtualising is the caller's job" (see its own comment).
    class TextEditor
      record Pos, row : Int32, col : Int32 do
        include Comparable(Pos)

        def <=>(other : Pos)
          r = row <=> other.row
          r.zero? ? col <=> other.col : r
        end
      end

      # One visually-wrapped segment of logical line `logical_row`,
      # `text` being `lines[logical_row][start_col, text.size]`. Segments
      # for a given logical row tile it exactly -- no gap, no overlap,
      # `text.size` summed across a row's segments equals that line's
      # length -- which is what makes hit-testing a simple scan rather
      # than needing any special-casing at segment boundaries.
      record WrappedLine, logical_row : Int32, start_col : Int32, text : String

      private record Snapshot, lines : Array(String), cursor : Pos

      getter cursor : Pos

      def initialize(text : String = "")
        @lines = text.split('\n')
        @lines = [""] of String if @lines.empty?
        @cursor = Pos.new(0, 0)
        @anchor = nil.as(Pos?)
        @undo = [] of Snapshot
        @redo = [] of Snapshot
        @last_action = nil.as(Symbol?)
        @desired_col = nil.as(Int32?)
        @clipboard = ""
      end

      def text : String
        @lines.join('\n')
      end

      def line_count : Int32
        @lines.size
      end

      def line(row : Int32) : String
        @lines[row]
      end

      def selecting? : Bool
        !!@anchor
      end

      # Normalized `{from, to}` (from <= to), or `nil` if there is no
      # selection (anchor unset, or anchor == cursor).
      def selection_range : {Pos, Pos}?
        a = @anchor
        return nil unless a
        return nil if a == @cursor
        a < @cursor ? {a, @cursor} : {@cursor, a}
      end

      def selected_text : String
        range = selection_range
        return "" unless range
        from, to = range
        slice(from, to)
      end

      # ---------------------------------------------------------- wrap

      def wrapped_lines(wrap_width : Int32) : Array(WrappedLine)
        width = {wrap_width, 1}.max
        result = [] of WrappedLine
        @lines.each_with_index do |line, row|
          if line.size <= width
            result << WrappedLine.new(row, 0, line)
            next
          end
          start = 0
          while line.size - start > width
            remaining = line[start..]
            # Break after the last space at-or-before the width limit so
            # segments end on a word boundary; the space itself stays at
            # the end of the segment (not the next one) so segments keep
            # tiling the line exactly with no characters dropped -- a
            # single long word with no such space hard-breaks at the
            # width instead.
            break_at = remaining[0, width].rindex(' ')
            len = break_at ? break_at + 1 : width
            result << WrappedLine.new(row, start, remaining[0, len])
            start += len
          end
          result << WrappedLine.new(row, start, line[start..])
        end
        result
      end

      # The index into `wrapped_lines(wrap_width)` containing `pos`.
      # Segments tile each logical row exactly, so "the last segment on
      # this row whose start_col <= pos.col" is always the unique right
      # answer, including at end-of-line where `pos.col` equals the
      # final segment's `start_col + text.size`.
      def visual_index_of(pos : Pos, wrapped : Array(WrappedLine)) : Int32?
        found = nil
        wrapped.each_with_index do |wl, i|
          next unless wl.logical_row == pos.row
          found = i if wl.start_col <= pos.col
        end
        found
      end

      # Screen hit-testing: the logical `Pos` under wrapped visual row
      # `visual_row`, column `visual_col` (both 0-based, clamped into
      # range) -- what a mouse click maps a pixel-derived row/col to.
      def position_at(wrap_width : Int32, visual_row : Int32, visual_col : Int32) : Pos
        wrapped = wrapped_lines(wrap_width)
        return Pos.new(0, 0) if wrapped.empty?
        wl = wrapped[visual_row.clamp(0, wrapped.size - 1)]
        Pos.new(wl.logical_row, wl.start_col + visual_col.clamp(0, wl.text.size))
      end

      # ------------------------------------------------------ movement

      # A plain (non-extending) Left/Right with an active selection
      # collapses to the selection's near boundary instead of moving one
      # more character from the raw cursor -- the convention every
      # mainstream editor uses (VS Code, Sublime, ...), and the one
      # `paste`'s own spec relies on ("select word, arrow off it, paste
      # right where the selection ended").
      def move_left(extending : Bool = false) : Nil
        @desired_col = nil
        if !extending && (range = selection_range)
          set_cursor(range[0], false)
          return
        end
        p = @cursor
        new_pos = if p.col > 0
                    Pos.new(p.row, p.col - 1)
                  elsif p.row > 0
                    Pos.new(p.row - 1, @lines[p.row - 1].size)
                  else
                    p
                  end
        set_cursor(new_pos, extending)
      end

      def move_right(extending : Bool = false) : Nil
        @desired_col = nil
        if !extending && (range = selection_range)
          set_cursor(range[1], false)
          return
        end
        p = @cursor
        new_pos = if p.col < @lines[p.row].size
                    Pos.new(p.row, p.col + 1)
                  elsif p.row < @lines.size - 1
                    Pos.new(p.row + 1, 0)
                  else
                    p
                  end
        set_cursor(new_pos, extending)
      end

      def move_up(wrap_width : Int32, extending : Bool = false) : Nil
        move_visual(wrap_width, -1, extending)
      end

      def move_down(wrap_width : Int32, extending : Bool = false) : Nil
        move_visual(wrap_width, 1, extending)
      end

      # Logical-line Home/End. A soft-wrap-aware Home/End (jump to the
      # start/end of the *visual* row instead) is a reasonable follow-up
      # but not implemented here -- most plain-text editors ship
      # logical-line Home/End first and add the wrap-aware variant later
      # as a refinement, not a prerequisite.
      def move_home(extending : Bool = false) : Nil
        @desired_col = nil
        set_cursor(Pos.new(@cursor.row, 0), extending)
      end

      def move_end(extending : Bool = false) : Nil
        @desired_col = nil
        set_cursor(Pos.new(@cursor.row, @lines[@cursor.row].size), extending)
      end

      private def move_visual(wrap_width : Int32, direction : Int32, extending : Bool) : Nil
        wrapped = wrapped_lines(wrap_width)
        idx = visual_index_of(@cursor, wrapped)
        return unless idx
        current = wrapped[idx]
        col_in_seg = @desired_col || (@cursor.col - current.start_col)
        target_idx = idx + direction
        return unless target_idx >= 0 && target_idx < wrapped.size
        target = wrapped[target_idx]
        new_col = (target.start_col + col_in_seg).clamp(target.start_col, target.start_col + target.text.size)
        set_cursor(Pos.new(target.logical_row, new_col), extending)
        @desired_col = col_in_seg # sticky column -- set_cursor itself never touches this
      end

      private def set_cursor(pos : Pos, extending : Bool) : Nil
        @anchor = extending ? (@anchor || @cursor) : nil
        @cursor = pos
        @last_action = nil
      end

      # ------------------------------------------------------- editing

      def insert_char(ch : Char) : Nil
        replace_selection_if_any
        line = @lines[@cursor.row]
        coalesce = @last_action == :type && @anchor.nil?
        push_undo unless coalesce
        @lines[@cursor.row] = line[0, @cursor.col] + ch + line[@cursor.col..]
        @cursor = Pos.new(@cursor.row, @cursor.col + 1)
        @anchor = nil
        @desired_col = nil
        @last_action = :type
      end

      def insert_newline : Nil
        replace_selection_if_any
        push_undo
        line = @lines[@cursor.row]
        before = line[0, @cursor.col]
        after = line[@cursor.col..]
        @lines[@cursor.row] = before
        @lines.insert(@cursor.row + 1, after)
        @cursor = Pos.new(@cursor.row + 1, 0)
        @anchor = nil
        @desired_col = nil
        @last_action = nil
      end

      def insert_text(str : String) : Nil
        return if str.empty?
        replace_selection_if_any
        push_undo
        parts = str.split('\n')
        line = @lines[@cursor.row]
        before = line[0, @cursor.col]
        after = line[@cursor.col..]
        if parts.size == 1
          @lines[@cursor.row] = before + parts[0] + after
          @cursor = Pos.new(@cursor.row, before.size + parts[0].size)
        else
          @lines[@cursor.row] = before + parts.first
          middle = parts[1...-1]
          # `Array#insert` takes one object at a time (no variadic
          # form) -- insert each middle line in order, one index
          # further along each time.
          middle.each_with_index { |m, i| @lines.insert(@cursor.row + 1 + i, m) }
          last_row = @cursor.row + parts.size - 1
          @lines.insert(last_row, parts.last + after)
          @cursor = Pos.new(last_row, parts.last.size)
        end
        @anchor = nil
        @desired_col = nil
        @last_action = nil
      end

      def delete_backward : Nil
        if selecting?
          delete_selection
          return
        end
        return if @cursor.row == 0 && @cursor.col == 0
        coalesce = @last_action == :delete_backward
        push_undo unless coalesce
        if @cursor.col > 0
          line = @lines[@cursor.row]
          @lines[@cursor.row] = line[0, @cursor.col - 1] + line[@cursor.col..]
          @cursor = Pos.new(@cursor.row, @cursor.col - 1)
        else
          prev_len = @lines[@cursor.row - 1].size
          @lines[@cursor.row - 1] += @lines[@cursor.row]
          @lines.delete_at(@cursor.row)
          @cursor = Pos.new(@cursor.row - 1, prev_len)
        end
        @desired_col = nil
        @last_action = :delete_backward
      end

      def delete_forward : Nil
        if selecting?
          delete_selection
          return
        end
        return if @cursor.row == @lines.size - 1 && @cursor.col == @lines[@cursor.row].size
        coalesce = @last_action == :delete_forward
        push_undo unless coalesce
        line = @lines[@cursor.row]
        if @cursor.col < line.size
          @lines[@cursor.row] = line[0, @cursor.col] + line[@cursor.col + 1..]
        else
          @lines[@cursor.row] = line + @lines[@cursor.row + 1]
          @lines.delete_at(@cursor.row + 1)
        end
        @desired_col = nil
        @last_action = :delete_forward
      end

      def delete_selection : Nil
        range = selection_range
        return unless range
        push_undo
        from, to = range
        prefix = @lines[from.row][0, from.col]
        suffix = @lines[to.row][to.col..]
        @lines[from.row] = prefix + suffix
        @lines.delete_at((from.row + 1)..(to.row)) if to.row > from.row
        @cursor = from
        @anchor = nil
        @desired_col = nil
        @last_action = nil
      end

      private def replace_selection_if_any : Nil
        return unless selecting?
        range = selection_range
        return unless range
        push_undo
        from, to = range
        prefix = @lines[from.row][0, from.col]
        suffix = @lines[to.row][to.col..]
        @lines[from.row] = prefix + suffix
        @lines.delete_at((from.row + 1)..(to.row)) if to.row > from.row
        @cursor = from
        @anchor = nil
      end

      # ------------------------------------------------- clipboard/undo

      # An in-process buffer, not the real OS clipboard -- raylib does
      # expose `SetClipboardText`/`GetClipboardText`, but wiring those is
      # `ui.cr`'s job (like everything else raylib-specific, unverifiable
      # without a GPU in this sandbox); this class stays testable and
      # only needs *a* buffer to prove cut/copy/paste's editing logic
      # works.
      def copy : Nil
        @clipboard = selected_text
      end

      def cut : Nil
        @clipboard = selected_text
        delete_selection
      end

      def paste : Nil
        insert_text(@clipboard)
      end

      def can_undo? : Bool
        !@undo.empty?
      end

      def can_redo? : Bool
        !@redo.empty?
      end

      def undo : Nil
        snap = @undo.pop?
        return unless snap
        @redo << current_snapshot
        restore(snap)
      end

      def redo : Nil
        snap = @redo.pop?
        return unless snap
        @undo << current_snapshot
        restore(snap)
      end

      private def push_undo : Nil
        @undo << current_snapshot
        @redo.clear
      end

      private def current_snapshot : Snapshot
        Snapshot.new(@lines.dup, @cursor)
      end

      private def restore(snap : Snapshot) : Nil
        @lines = snap.lines.dup
        @cursor = snap.cursor
        @anchor = nil
        @desired_col = nil
        @last_action = nil
      end

      private def slice(from : Pos, to : Pos) : String
        return @lines[from.row][from.col, to.col - from.col] if from.row == to.row
        parts = [] of String
        parts << @lines[from.row][from.col..]
        ((from.row + 1)...to.row).each { |r| parts << @lines[r] }
        parts << @lines[to.row][0, to.col]
        parts.join('\n')
      end
    end
  end
end
