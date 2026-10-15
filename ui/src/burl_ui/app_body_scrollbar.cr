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
      # track jumps, on `#update_context_scroll_drag`'s shape.
      BODY_SCROLLBAR_W = 6
      # Into the gutter from the pane's right edge: 6 px from the pane, 7
      # short of CONTEXT's edge, and so 3 px clear of the CONTEXT
      # divider's grab zone (`Splitter#near?`, 4 px either side of it).
      # Frame 2 on plan 285 draws it at x 1046 in a 1280 window.
      BODY_SCROLLBAR_INSET  = 6
      BODY_SCROLLBAR_MARGIN = 4

      # Where the thumb was grabbed, or nil when no drag is held.
      @body_scroll_grab : Int32? = nil

      # The track this frame's draw put on screen, read by the next
      # frame's press. Nil when no bar was drawn, so a press can never
      # land on a bar that is not there.
      @body_scrollbar_track : Tuple(Int32, Int32, Int32, Int32)? = nil

      # Called first thing in `#draw`: a frame that does not draw the body
      # pane must not leave last frame's track for the next press.
      def forget_body_scrollbar! : Nil
        @body_scrollbar_track = nil
      end

      # The track, when the note does not fit and the view scrolls by
      # `@body_scroll`.
      def body_scrollbar_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil if matrix_view? || calendar_view?
        return nil unless @body_scroll.laid_out?
        return nil unless @body_scroll.total > @body_scroll.visible
        {@body_pane_x + @body_pane_width + BODY_SCROLLBAR_INSET,
         BODY_SCROLLBAR_MARGIN,
         BODY_SCROLLBAR_W,
         {content_h - 2 * BODY_SCROLLBAR_MARGIN, 0}.max}
      end

      # A thumb drag is held. `#drive_splitters!` stands aside while it
      # is: `Splitter#update` starts a drag on any frame the button is
      # down near a divider, not only on the press, so a thumb dragged
      # across the CONTEXT edge would otherwise resize the column.
      def body_scroll_dragging? : Bool
        !@body_scroll_grab.nil?
      end

      # Thumb drag and click-to-jump, one path with one rounding rule
      # (`Scrollbar#offset_for_thumb_position`), modelled on
      # `#update_context_scroll_drag` and moving through `#scroll` for
      # its reason: a person moving the view drops caret-following, as
      # the wheel does.
      def update_body_scroll_drag : Nil
        # Decorate mode (plan 186 slice 9): a press picks, it does not drag.
        return if decorating? && @body_scroll_grab.nil?
        unless track = @body_scrollbar_track
          @body_scroll_grab = nil
          return
        end
        bx, by, bw, bh = track
        thumb_y, thumb_h = @body_scroll.thumb(bh)

        if Raylib::MouseButton::Left.pressed?
          mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
          return unless mx >= bx && mx < bx + bw && my >= by && my < by + bh
          local = my - by
          if local >= thumb_y && local < thumb_y + thumb_h
            @body_scroll_grab = local - thumb_y
          else
            @body_scroll_grab = thumb_h // 2
            scroll_body_to!(bh, local - thumb_h // 2)
          end
        elsif Raylib::MouseButton::Left.down?
          if grab = @body_scroll_grab
            scroll_body_to!(bh, Raylib.get_mouse_y - by - grab)
          end
        else
          @body_scroll_grab = nil
        end
      end

      private def scroll_body_to!(track_h : Int32, thumb_coord : Int32) : Nil
        target = @body_scroll.offset_for_thumb_position(track_h, thumb_coord)
        @body_scroll.scroll(target - @body_scroll.offset)
      end

      # Drawn after the body pane, outside its scissor: the bar is in the
      # gutter, beside the pane rather than inside it. Recorded as
      # `body.scrollbar`, the name `regions.cr` reserved for it.
      private def draw_body_scrollbar : Nil
        @body_scrollbar_track = track = body_scrollbar_bounds
        return unless track
        x, y, w, h = track
        draw_panel_scrollbar(x, y, w, h, @body_scroll.thumb(h))
        record_region("body.scrollbar", x, y, w, h)
      end
    end
  end
end
