require "./pane_scrollbar"
require "./app_keep_place"
require "./tree_bar_reveal"
require "./tree_autoscroll"

module Burl
  module UI
    @[Part("window")]
    class App
      # --- the nav tree's scrollbar (plan 285, SLICE TREEBAR) -----------
      #
      # Paul's rulings on REVIEW note 1499, 2026-11-18, each in his words:
      # an overlay on the tree's left edge (*"The left edge, x 4-10, over
      # the expand markers"*, then *"Left edge of the tree"* at a question
      # prompt, which superseded his earlier *"the right hand side might be
      # a better location"*); track and thumb (*"the track and thum so I can
      # click to jump"*); drawn only while wanted (*"it autohides so its
      # only visible when the mouse is over the nav ... shows when scrolling
      # with a gesture or mouse wheel"*, and *"for 1 second after the tree
      # last moved by any means"*); and kept up while a row is lifted
      # (*"Stays drawn and does not act on the lifted row"*).
      #
      # It sits at x 4-10, inside the pane, over rows. Every row's text
      # starts at x 10 whatever its depth (measured on a nested tree, frames
      # 10 and 11 on note 1499), so it covers only the first 6 px of each
      # row's selection band and no ink. It takes no gutter, so no row
      # narrows and the divider and the body are untouched. The note pane's
      # bar is a different thing and always shows (`app_body_scrollbar.cr`).
      #
      # When it shows is `TreeBarReveal`'s. The thumb drag and the track
      # jump are `PaneScrollbar`'s, as the note bar's are. A press on it is
      # taken before the tree reads a row press at the same pixel
      # (`#update_tree_scroll_drag`, called ahead of `#handle_tree_mouse`).
      TREE_BAR_W      = 6
      TREE_BAR_MARGIN = 4

      @tree_bar = PaneScrollbar.new
      @tree_bar_reveal = TreeBarReveal.new
      @tree_autoscroll = TreeAutoscroll.new

      # Called first thing in `#draw`, through `#forget_body_scrollbar!`: a
      # frame that does not draw the tree must not leave last frame's track
      # for the next press to land on.
      def forget_tree_scrollbar! : Nil
        @tree_bar.forget!
      end

      # The tree column and, over its rows, the bar. One call from
      # `#draw_tree_pane`'s tree scissor, so the bar is drawn in the same
      # pass and the same clip as the rows it overlays. (Not named
      # `draw_tree_pane`: that is `app_draw.cr`'s, which picks between this
      # and the find column.)
      private def draw_tree_column_and_bar : Nil
        draw_tree_column
        draw_tree_scrollbar
      end

      # The track, when the rows do not all fit. Below the saved-view band,
      # which sits above the first row (`#views_band_h`).
      def tree_scrollbar_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil unless @tree_scroll.total > @tree_scroll.visible
        top = TREE_BAR_MARGIN + views_band_h
        h = content_h - TREE_BAR_MARGIN - top
        return nil if h <= 0
        {PANEL_X, top, TREE_BAR_W, h}
      end

      # Is this point on the bar the last frame drew? Nil track (bar hidden)
      # is never a hit, so a press where the bar is not is a row press.
      def on_tree_scrollbar?(px : Int32, py : Int32) : Bool
        return false unless track = @tree_bar.track
        x, y, w, h = track
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Where the pointer is for the bar's purposes: the harness's pinned
      # one (`tree-hover:`), or the real one while it is inside the window.
      private def tree_bar_pointer : {Int32, Int32}?
        if pinned = @tree_pointer_pinned
          pinned
        elsif cursor_in_window?
          {Raylib.get_mouse_x, Raylib.get_mouse_y}
        end
      end

      # The other two panes' bars hide by the same rule when the theme says
      # so (`Theme::Behaviour`): the note pane's and the CONTEXT column's.
      @body_bar_reveal = TreeBarReveal.new

      private def bar_pointer_over?(pane : Layout::Rect) : Bool
        return false unless pointer = tree_bar_pointer
        pane.contains?(pointer[0], pointer[1])
      end

      # Over the tree pane and not under the CONTEXT column, which overlaps
      # it in a narrow window (the tooltip's rule, `#tree_tooltip_row_at`).
      private def tree_bar_pointer_over? : Bool
        return false unless pointer = tree_bar_pointer
        @panes.tree.contains?(pointer[0], pointer[1]) && !@panes.context.contains?(pointer[0], pointer[1])
      end

      # One frame of the thumb and the track, from the real pointer. The
      # script's `tree-press:` family reaches the tree's row path, not this.
      def update_tree_scroll_drag : Nil
        # Decorate mode (plan 186 slice 9): a press picks, it does not drag.
        return if decorating? && !@tree_bar.dragging?
        @tree_bar.update(@tree_scroll, Raylib.get_mouse_x, Raylib.get_mouse_y,
          Raylib::MouseButton::Left.pressed?, Raylib::MouseButton::Left.down?)
      end

      # Autoscroll while a row is carried (SLICE TREEBAR (c), `TreeAutoscroll`):
      # called once a frame after the tree's mouse handling, which has just
      # set `@drag_pointer` for a dragging frame. Only a pointer over the tree
      # pane scrolls it, so a row carried out over the body scrolls nothing.
      # `#scroll_tree!` re-aims the drop target under the stationary pointer,
      # and the offset it moves is what shows the bar (`TreeBarReveal`).
      def tick_tree_autoscroll : Nil
        pointer = @drag_pointer
        unless @drag_item_id && pointer && @panes.tree.contains?(pointer[0], pointer[1].clamp(0, content_h - 1))
          @tree_autoscroll.reset!
          return
        end
        rows = @tree_autoscroll.step(frame_seconds, pointer[1], PANEL_Y + views_band_h, content_h, ROW_HEIGHT)
        scroll_tree!(rows) unless rows == 0
      end

      # A script's `wait:` lets the hold run out.
      def wait_tree_bar(seconds : Float64) : Nil
        @tree_bar_reveal.advance(seconds)
      end

      # Drawn at the end of the tree column, inside its scissor, over the
      # rows. Recorded as `tree.scrollbar`, the name `regions.cr` held back
      # until something drew it.
      private def draw_tree_scrollbar : Nil
        @tree_bar_reveal.advance(frame_seconds)
        shown = @tree_bar_reveal.update(@tree_scroll.offset, tree_bar_pointer_over?, @tree_bar.dragging?,
          always: !Palette.current.behaviour.autohide_tree)
        track = shown ? tree_scrollbar_bounds : nil
        @tree_bar.drawn(track)
        return unless track
        x, y, w, h = track
        draw_panel_scrollbar(x, y, w, h, @tree_scroll.thumb(h))
        record_region("tree.scrollbar", x, y, w, h)
      end
    end
  end
end
