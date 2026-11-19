module Burl
  module UI
    # When the nav tree's scrollbar shows (plan 285, SLICE TREEBAR; Paul,
    # 2026-11-18, REVIEW note 1499).
    #
    # The tree's bar is an overlay that hides until it is wanted: Paul's
    # words were *"it autohides so its only visible when the mouse is over
    # the nav ... shows when scrolling with a gesture or mouse wheel so
    # shows when moving"*. So it shows while the pointer is over the tree,
    # while a thumb drag is held, and for `HOLD_SECONDS` after the tree last
    # moved by any means: the wheel, a key, autoscroll, an external write
    # that shifted it, a drag of the thumb itself.
    #
    # "Moved" is read off the offset, not announced by the callers. There
    # are a dozen ways the tree scrolls (`@tree_scroll.scroll`, `follow`,
    # `ensure_visible`, a clamp after the rows changed), and a call site
    # for each would miss the next one added; the offset is the one fact
    # they all end in. The first offset seen is a baseline, not a move, so
    # a window that opens with the tree already scrolled does not flash it.
    #
    # It owns time as well, as a countdown: the caller feeds it the seconds
    # a frame cost (`#advance`), and a script's `wait:` feeds it the seconds
    # it names, so a scenario can let the hold run out without drawing 60
    # frames. No window, no clock and no raylib here, so a spec drives it.
    class TreeBarReveal
      # One second after the tree last moved (Paul, 2026-11-18, question
      # prompt on REVIEW note 1499: *"While the pointer is over the nav,
      # and for 1 second after the tree last moved by any means"*).
      HOLD_SECONDS = 1.0

      @offset : Int32? = nil
      @remaining : Float64 = 0.0

      # Seconds that have passed. A frame's cost, or a script's `wait:`.
      def advance(seconds : Float64) : Nil
        @remaining = {@remaining - seconds, 0.0}.max
      end

      # One drawn frame's answer: should the bar show? `offset` is the
      # tree's offset after this frame's follow and clamp.
      def update(offset : Int32, pointer_over : Bool, dragging : Bool, always : Bool = false) : Bool
        before = @offset
        @offset = offset
        @remaining = HOLD_SECONDS if before && before != offset
        always || pointer_over || dragging || @remaining > 0.0
      end

      # True while the hold is counting down, so the composite redraws each
      # frame until it runs out (`App#repaint_hint?`): nothing the
      # person does ends the hold, so no input would draw the frame that
      # takes the bar away.
      def holding? : Bool
        @remaining > 0.0
      end
    end
  end
end
