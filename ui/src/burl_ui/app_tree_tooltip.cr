require "./tree_tooltip"

module Burl
  module UI
    @[Part("window")]
    class App
      # The tree row tooltip (plan 285, BUG TOOLTIP; burl.burl note 813,
      # Revision 1): which row's title is showing, and where this frame
      # drew it. The timing, wrap and placement are `TreeTooltip`'s; this
      # file feeds it the pointer and draws what it answers.
      @tree_tip = TreeTooltip::Hover(Int64).new

      # Set by `#tick_tree_tooltip` on a frame `#update_tree` reached it,
      # and read by `#settle_tree_tooltip` after the mode dispatch: a frame
      # that did not reach it hides the tooltip, so every other mode, and
      # every early return out of `#update_tree` (a press elsewhere, a drag
      # through the read view, Escape), hides it with no list of modes to
      # keep in step.
      @tree_tip_ticked = false

      # Whether the row shown changed this frame, for `#repaint_hint?`: a
      # tooltip appears after a second of no input, which is exactly the
      # frame `Composite` would otherwise reuse.
      @tree_tip_changed = false

      # `tree-hover:x:y`'s pin: the pointer for every frame after, as
      # `pointer:x:y` pins the body's. A script runs before the first frame
      # and cannot move the mouse.
      @tree_pointer_pinned : {Int32, Int32}? = nil

      # One frame's tooltip, as `#draw_tree_column` laid it out: the row it
      # belongs to, its lines, its box, and where its first line's text
      # starts. Recorded rather than recomputed for the manifest, so the
      # manifest describes the box that was drawn.
      record TreeTipLayout,
        item_id : Int64,
        row_index : Int32,
        title : String,
        lines : Array(String),
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32,
        text_x : Float32,
        text_y : Int32,
        face : Fonts::Face do
        def bounds : Tuple(Int32, Int32, Int32, Int32)
          {x, y, w, h}
        end
      end

      @tree_tip_layout : TreeTipLayout? = nil

      def pin_tree_pointer!(x : Int32, y : Int32) : Nil
        @tree_pointer_pinned = {x, y}
      end

      # The row whose tooltip the pointer at (`mx`, `my`) asks for: on a
      # row's band, inside the tree pane and not under the CONTEXT pane,
      # which overlaps the tree in a narrow window. Resting anywhere on the
      # visible band counts, not only on the text (note 813, Revision 1).
      private def tree_tooltip_row_at(mx : Int32, my : Int32) : Int64?
        return nil unless @panes.tree.contains?(mx, my)
        return nil if @panes.context.contains?(mx, my)
        return nil unless mx >= PANEL_X && mx < PANEL_X + @panel_w
        return nil if @press_item_id || @drag_item_id
        tree_item_at(mx, my)
      end

      # Called by `#update_tree` once its presses are routed, on every frame
      # that reaches the tree's own mouse handling.
      #
      # A pointer that has left the window is on no row. raylib keeps
      # reporting its last position inside, so without the check the
      # tooltip stayed up after the pointer left (measured on a real
      # display, 2026-10-17). A pinned pointer skips the check: the render
      # harness's real one is wherever Xvfb left it.
      private def tick_tree_tooltip : Nil
        row = if pinned = @tree_pointer_pinned
                tree_tooltip_row_at(pinned[0], pinned[1])
              elsif cursor_in_window?
                tree_tooltip_row_at(Raylib.get_mouse_x, Raylib.get_mouse_y)
              end
        dismiss = !row.nil? && tree_tooltip_dismissed?
        @tree_tip_changed = @tree_tip.tick(row, frame_seconds, dismiss)
        @tree_tip_ticked = true
      end

      private def settle_tree_tooltip : Nil
        @tree_tip_changed = @tree_tip.tick(nil, 0.0, false) unless @tree_tip_ticked
        @tree_tip_ticked = false
      end

      # raylib's `IsCursorOnScreen`, looked up by name. raylib-cr binds it
      # with no return type, so `Raylib.cursor_on_screen?` answers nil
      # whatever raylib says (raylib-cr efaf862a,
      # `src/raylib-cr/raylib.cr:797`), and a second binding of the symbol
      # with one is refused ("fun redefinition with different signature").
      # Null when the symbol is not exported, as in a static build.
      CURSOR_ON_SCREEN_FN = LibC.dlsym(LibC::RTLD_DEFAULT, "IsCursorOnScreen")

      # Whether the pointer is inside the window, or true when raylib's
      # answer cannot be had, which keeps the tooltip working and loses only
      # the hide on leaving the window.
      private def cursor_in_window? : Bool
        fn = CURSOR_ON_SCREEN_FN
        return true if fn.null?
        Proc(Bool).new(fn, Pointer(Void).null).call
      end

      # A key, click or wheel turn this frame. `key_pressed?` over every key
      # rather than `Raylib.get_key_pressed`, which takes the key out of the
      # queue the tree's own handlers read from. Asked only while the
      # pointer is on a row, so a frame with the pointer elsewhere does not
      # pay for the sweep.
      private def tree_tooltip_dismissed? : Bool
        return true if Raylib::MouseButton::Left.pressed? ||
                       Raylib::MouseButton::Right.pressed? ||
                       Raylib::MouseButton::Middle.pressed?
        return true if Raylib.get_mouse_wheel_move != 0
        (1..Composite::KEY_MAX).any? { |key| Raylib.key_pressed?(Raylib::KeyboardKey.new(key)) }
      end

      # `wait:`'s share: the pinned pointer's row rests for `seconds` of
      # synthetic time, as the autosave clocks do.
      #
      # Two ticks: a row's first tick only notes the row and counts none of
      # its seconds, which costs a real frame 1/60 s and would cost a
      # `wait:` all of them.
      private def wait_tree_tooltip(seconds : Float64) : Nil
        return unless pinned = @tree_pointer_pinned
        row = tree_tooltip_row_at(pinned[0], pinned[1])
        @tree_tip.tick(row, 0.0, false)
        @tree_tip.tick(row, seconds, false)
      end

      # Lays the shown row's tooltip out against this frame's rows and
      # records it, or records none when none is showing or its row is
      # scrolled out of view. Called by `#draw_tree_column` before its row
      # loop, so the rows under the box can say they are covered.
      private def lay_out_tree_tooltip!(rows, scroll_offset : Int32, band_h : Int32) : TreeTipLayout?
        @tree_tip_layout = tree_tooltip_layout_for(rows, scroll_offset, band_h)
      end

      private def forget_tree_tooltip_layout! : Nil
        @tree_tip_layout = nil
      end

      private def tree_tooltip_layout_for(rows, scroll_offset : Int32, band_h : Int32) : TreeTipLayout?
        return nil unless id = @tree_tip.shown
        return nil unless i = rows.index { |r| r.item.id == id }
        return nil if i < scroll_offset || i >= scroll_offset + @visible_rows
        row = rows[i]
        title = row.item.title
        return nil if title.strip.empty?
        font = @settings.font_size
        face = unseen_note?(id) ? Fonts::Face::Bold : Fonts::Face::Regular
        text_y = (i - scroll_offset) * ROW_HEIGHT + TEXT_TOP + band_h
        title_x = title_pen_x(row, font)
        lines = TreeTooltip.wrap(title, TreeTooltip.max_text_width(@window_w),
          TreeTooltip.max_lines(content_h, ROW_HEIGHT)) { |s| measure_text(s, font, face) }
        text_w = lines.max_of { |l| measure_text(l, font, face) }
        natural_x = title_x.round.to_i - TreeTooltip::PAD_X
        x, y, w, h = TreeTooltip.place(title_x.round.to_i, text_y, text_w, lines.size,
          ROW_HEIGHT, font, @window_w, content_h)
        # Unmoved, the text is drawn at the row title's own sub-pixel x, so
        # it lands on the row's glyphs exactly; moved, by the same amount.
        TreeTipLayout.new(item_id: id, row_index: i, title: title, lines: lines,
          x: x, y: y, w: w, h: h, text_x: title_x + (x - natural_x),
          text_y: y + TreeTooltip.text_inset(ROW_HEIGHT, font), face: face)
      end

      # The box in the menus' own colours, the page fill and the border
      # outline (`#draw_popup_menu`; Paul's ruling on note 813, Revision 1).
      private def draw_tree_tooltip : Nil
        return unless tip = @tree_tip_layout
        Raylib.draw_rectangle(tip.x, tip.y, tip.w, tip.h, Palette.background)
        draw_thin_outline(tip.x, tip.y, tip.w, tip.h, Chrome.border)
        font = @settings.font_size
        tip.lines.each_with_index do |line, k|
          draw_text_at(line, tip.text_x, tip.text_y + k * ROW_HEIGHT, font, Chrome.ink, tip.face)
        end
      end

      private def tree_tooltip_repaint_hint? : Bool
        @tree_tip_changed
      end

      # The manifest's `tree_tooltip`: null, or the box this frame drew.
      private def write_tree_tooltip_manifest(j : JSON::Builder) : Nil
        j.field "tree_tooltip" do
          if tip = @tree_tip_layout
            j.object do
              j.field "row", tip.row_index
              j.field "title", tip.title
              wrapped = tip.lines
              j.field "lines" { j.array { wrapped.each { |l| j.string l } } }
              j.field "bbox" { j.array { tip.bounds.each { |v| j.number v } } }
              j.field "text_x", tip.text_x.round.to_i
              j.field "text_y", tip.text_y
            end
          else
            j.null
          end
        end
      end
    end
  end
end
