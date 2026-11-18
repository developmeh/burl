require "raylib-widgets/text_editor"

module Burl
  module UI
    # The source editor's visual rows, in order: every wrapped segment
    # of the buffer, and between them the **slots** -- rows the editor
    # draws that are not in the buffer (plan 185 S2b; an annotation card
    # in edit mode is the first tenant).
    #
    # ## Why one list
    #
    # Before this, "visual row i is drawn at
    # `(i - offset) * ROW_HEIGHT + body_text_top`" was recomputed
    # wherever edit mode needed a row: the draw loop, the click
    # (`#body_position_at`), the spell menu and the link picker, with the
    # scrollbar counting `wrapped.size`. That held only while every row
    # was a buffer segment. One row that is not puts every click below it
    # that many lines off, and the caret can scroll under it, unless all
    # of them change together. So they all ask this.
    #
    # ## Two index spaces, and which one each caller holds
    #
    # A **wrapped index** is a position in `TextEditor#wrapped_lines`.
    # It is what `TextEditor`'s own motion, `#visual_index_of` and
    # `#position_at` count in, and those never see a slot. That is the
    # point: Up/Down step over a card because the editor does not know it
    # is there. A **visual row** counts slots too. It is what the screen,
    # the scroll offset and a pixel count in. `#visual_of` and
    # `#wrapped_at` are the only crossings.
    #
    # ## A slot's height is decided here and nowhere else
    #
    # A slot is whole rows (`Slot#rows`, from `.slot_rows`), so the
    # scrollbar and `body_visible_rows` stay row counts. If slots ever
    # take pixel heights, this struct and `Scrollbar`'s unit are what
    # change, and its callers are not.
    struct BodyRows
      # `rows` visual rows drawn after the last segment of buffer line
      # `after_row` (a logical row). Several slots on one line stack in
      # the order given.
      record Slot, after_row : Int32, rows : Int32

      # Whole rows for a slot `height_px` tall. Never zero: a slot that
      # takes no row has nowhere to be clicked.
      def self.slot_rows(height_px : Int32, row_height : Int32) : Int32
        {(height_px + row_height - 1) // row_height, 1}.max
      end

      NO_SLOTS = [] of Slot

      getter row_height : Int32

      # One entry per visual row: a wrapped index (>= 0), or
      # `-1 - slot index` for a slot's row.
      @entries : Array(Int32)
      @visual_of : Array(Int32)
      @slots : Array(Slot)

      def initialize(wrapped : Array(RaylibWidgets::TextEditor::WrappedLine),
                     @slots : Array(Slot), @row_height : Int32)
        @entries = Array(Int32).new(wrapped.size)
        @visual_of = Array(Int32).new(wrapped.size)
        wrapped.each_with_index do |wl, i|
          @visual_of << @entries.size
          @entries << i
          # A slot hangs under its line's LAST segment, so a wrapped
          # line's card comes after the whole line, not after its first
          # row.
          next unless wrapped[i + 1]?.try(&.logical_row) != wl.logical_row
          @slots.each_with_index do |slot, si|
            next unless slot.after_row == wl.logical_row
            slot.rows.times { @entries << -1 - si }
          end
        end
      end

      # Every visual row, slots included: what the scrollbar scrolls.
      def size : Int32
        @entries.size
      end

      # The visual row a wrapped index is drawn on.
      def visual_of(wrapped_index : Int32) : Int32
        @visual_of[wrapped_index]? || wrapped_index
      end

      # The wrapped index on visual row `visual`, or nil when that row
      # is a slot's or out of range. A click on a slot is not a click on
      # the buffer.
      def wrapped_at(visual : Int32) : Int32?
        return nil if visual < 0
        entry = @entries[visual]? || return nil
        entry >= 0 ? entry : nil
      end

      # The index into the slots this was built with of the slot row at
      # `visual`, or nil on a text row: which of several slot owners
      # (remark cards first, then a recipe's lint reasons) the row is.
      def slot_index_at(visual : Int32) : Int32?
        return nil if visual < 0
        entry = @entries[visual]? || return nil
        entry < 0 ? -1 - entry : nil
      end

      # The slot drawn on visual row `visual`, or nil.
      def slot_at(visual : Int32) : Slot?
        return nil if visual < 0
        entry = @entries[visual]? || return nil
        entry < 0 ? @slots[-1 - entry] : nil
      end

      # Where visual row `visual` is drawn, for a view scrolled to
      # `offset` with its first row at `top`.
      def y_of(visual : Int32, offset : Int32, top : Int32) : Int32
        (visual - offset) * @row_height + top
      end

      # The visual row under pixel `py`, the inverse of `#y_of`. It may
      # be negative or past the end; `#wrapped_at` and `#slot_at` answer
      # nil for both.
      def visual_at(py : Int32, offset : Int32, top : Int32) : Int32
        offset + (py - top) // @row_height
      end
    end
  end
end
