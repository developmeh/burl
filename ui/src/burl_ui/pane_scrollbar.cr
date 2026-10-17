require "raylib-widgets/scrollbar"

module Burl
  module UI
    # A pane's draggable bar: the thumb drags and a press on the track
    # jumps. The note pane's bar is one (plan 285, SLICE NOTEBAR, frames
    # 2, 3 and 4a, approved 2026-10-15), and any other pane that wants
    # the same bar holds another of these rather than a copy of its code.
    #
    # It owns only the pointer state: where the thumb was grabbed, and
    # the track the last draw put on screen. The scroll position stays
    # in the pane's own `RaylibWidgets::Scrollbar`, which is passed in,
    # so a pane's other readers of its offset are unchanged. The pointer
    # is passed in too, so a spec can drive a drag with no window.
    class PaneScrollbar
      # The track the last draw put on screen, as `{x, y, w, h}`, read
      # by the next frame's press. Nil when no bar was drawn, so a press
      # can never land on a bar that is not there.
      getter track : Tuple(Int32, Int32, Int32, Int32)? = nil

      # Where on the thumb it was grabbed, or nil when no drag is held.
      @grab : Int32? = nil

      # Called first thing in a frame that may not draw the bar, so last
      # frame's track cannot take this frame's press.
      def forget! : Nil
        @track = nil
      end

      # Called by the draw with the track it drew, or nil for no bar.
      def drawn(track : Tuple(Int32, Int32, Int32, Int32)?) : Nil
        @track = track
      end

      # A thumb drag is held. The note pane's caller keeps the splitters
      # off the pointer while it is: `Splitter#update` starts a drag on
      # any frame the button is down near a divider, not only on the
      # press, so a thumb dragged across a divider would resize a pane.
      #
      # It holds until the button comes up, even if the track goes away
      # mid-drag (the block stopped overflowing, say). A grab dropped
      # while the button was still held let a splitter start at the
      # CONTEXT edge on the next frame (burl-ff, lane-guidebar).
      def dragging? : Bool
        !@grab.nil?
      end

      # One frame's pointer, in window coordinates. Thumb drag and
      # click-to-jump take one path with one rounding rule
      # (`Scrollbar#offset_for_thumb_position`), and both move `model`
      # through `#scroll` rather than `#scroll_to`: a person moving the
      # view stops it following the caret, as the wheel does.
      def update(model : RaylibWidgets::Scrollbar, mouse_x : Int32, mouse_y : Int32,
                 pressed : Bool, down : Bool) : Nil
        # A press is a new gesture and a release ends one, track or not.
        @grab = nil if pressed || !down
        return unless track = @track
        bx, by, bw, bh = track
        thumb_y, thumb_h = model.thumb(bh)

        if pressed
          return unless mouse_x >= bx && mouse_x < bx + bw && mouse_y >= by && mouse_y < by + bh
          local = mouse_y - by
          if local >= thumb_y && local < thumb_y + thumb_h
            @grab = local - thumb_y
          else
            @grab = thumb_h // 2
            scroll_to!(model, bh, local - thumb_h // 2)
          end
        elsif grab = @grab
          scroll_to!(model, bh, mouse_y - by - grab)
        end
      end

      private def scroll_to!(model : RaylibWidgets::Scrollbar, track_h : Int32,
                             thumb_coord : Int32) : Nil
        target = model.offset_for_thumb_position(track_h, thumb_coord)
        model.scroll(target - model.offset)
      end
    end
  end
end
