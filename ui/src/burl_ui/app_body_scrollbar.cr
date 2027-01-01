require "./app_tree_scrollbar"

module Burl
  module UI
    # The note pane's scroll position, which also says whether this
    # frame's draw laid it out.
    #
    # `@body_scroll` is updated by whichever drawer the frame took --
    # source rows, the structured view, citations, a question field,
    # Ctrl+F's results (eight call sites) -- and a frame that returns
    # early (no note selected) updates nothing, leaving the last note's
    # total behind. A bar read off that total would be drawn for a note
    # that is not on screen. So the model stamps itself: `#laid_out?` is
    # cleared before the body pane draws and set by any `#update`, and
    # the bar is drawn only on a frame that laid the scroll out.
    class BodyScroll < RaylibWidgets::Scrollbar
      property? laid_out : Bool = false

      def update(total : Int32, visible : Int32) : Nil
        super
        @laid_out = true
      end
    end

    @[Part("window")]
    class App
      # --- the note pane's scrollbar (plan 285, Paul 2026-10-15) --------
      #
      # Frames 2, 3 and 4a on plan 285, approved as drawn: Settings' thin
      # bar, in the 20 px gutter between the note pane and CONTEXT, so the
      # note keeps wrapping at its own edge and no text moves. Drawn only
      # when the note does not fit (Paul's Q2 (a)), never in the todo
      # Matrix or Calendar views, which pin `@body_scroll` at 0 and scroll
      # by their own models.
      #
      # The wheel is unchanged (3 rows a notch). The thumb drags and the
      # track jumps, through `PaneScrollbar`.
      BODY_SCROLLBAR_W = 6
      # Into the gutter from the pane's right edge: 6 px from the pane, 7
      # short of CONTEXT's edge, and so 3 px clear of the CONTEXT
      # divider's grab zone (`Splitter#near?`, 4 px either side of it).
      # Frame 2 on plan 285 draws it at x 1046 in a 1280 window.
      BODY_SCROLLBAR_INSET  = 6
      BODY_SCROLLBAR_MARGIN = 4

      @body_bar = PaneScrollbar.new

      # Called first thing in `#draw`: a frame that does not draw the body
      # pane must not leave last frame's track for the next press. The nav
      # tree's bar is forgotten here too (`app_tree_scrollbar.cr`), on the
      # same terms.
      def forget_body_scrollbar! : Nil
        @body_bar.forget!
        forget_tree_scrollbar!
        forget_context_scrollbar!
      end

      # The track, when the note does not fit and the view scrolls by
      # `@body_scroll`. While the guidance box is shown the track starts
      # below it, beside the note's own text, and the box's bar has the
      # gutter beside the box (`#guidance_scrollbar_bounds`; Paul's (b) on
      # REVIEW note 754).
      def body_scrollbar_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil if matrix_view? || calendar_view?
        return nil unless @body_scroll.laid_out?
        return nil unless @body_scroll.total > @body_scroll.visible
        top = guidance_section_shown? ? body_text_top + BODY_SCROLLBAR_MARGIN : BODY_SCROLLBAR_MARGIN
        {@body_pane_x + @body_pane_width + BODY_SCROLLBAR_INSET,
         top,
         BODY_SCROLLBAR_W,
         {content_h - BODY_SCROLLBAR_MARGIN - top, 0}.max}
      end

      # Is this point on the bar the last frame drew? A press here is the
      # bar's, so `#drive_splitters!` offers it to no divider.
      def on_body_scrollbar?(px : Int32, py : Int32) : Bool
        return false unless track = @body_bar.track
        x, y, w, h = track
        px >= x && px < x + w && py >= y && py < y + h
      end

      # `#drive_splitters!` stands aside while either bar in the gutter
      # holds a drag (`PaneScrollbar#dragging?` says why).
      def body_scroll_dragging? : Bool
        @body_bar.dragging? || @guidance_bar.dragging?
      end

      def update_body_scroll_drag : Nil
        # Decorate mode (plan 186 slice 9): a press picks, it does not drag.
        return if decorating? && !@body_bar.dragging?
        @body_bar.update(@body_scroll, Raylib.get_mouse_x, Raylib.get_mouse_y,
          Raylib::MouseButton::Left.pressed?, Raylib::MouseButton::Left.down?)
      end

      # Drawn after the body pane, outside its scissor: the bar is in the
      # gutter, beside the pane rather than inside it. Recorded as
      # `body.scrollbar`, the name `regions.cr` reserved for it.
      private def draw_body_scrollbar : Nil
        @body_bar_reveal.advance(frame_seconds)
        shown = @body_bar_reveal.update(@body_scroll.offset, bar_pointer_over?(@panes.body), @body_bar.dragging?,
          always: !Palette.current.behaviour.autohide_notes)
        track = shown ? body_scrollbar_bounds : nil
        @body_bar.drawn(track)
        return unless track
        x, y, w, h = track
        draw_panel_scrollbar(x, y, w, h, @body_scroll.thumb(h))
        record_region("body.scrollbar", x, y, w, h)
      end
    end
  end
end
