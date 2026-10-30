module RaylibWidgets
  # A draggable divider between two panes -- press near it, drag, release.
  # One axis (a single coordinate: an x for a vertical divider between
  # left/right panes, a y for a horizontal one between top/bottom); the
  # caller decides which axis it means by which coordinate it feeds in.
  #
  # Pure state machine over plain ints, same "no renderer, caller draws"
  # split as every other widget here: `update` takes whatever this
  # frame's mouse state is and returns nothing to draw, only a new
  # `position` to draw *around*.
  class Splitter
    getter position : Int32
    getter? dragging : Bool

    def initialize(@position : Int32, @min : Int32, @max : Int32, @hit_tolerance : Int32 = 4)
      @dragging = false
    end

    # True if `coord` is within grabbing distance of the divider --
    # what the caller uses to decide whether to show a resize cursor,
    # independent of whether a drag is actually in progress.
    def near?(coord : Int32) : Bool
      (coord - @position).abs <= @hit_tolerance
    end

    # Call once per frame with the current pointer coordinate (along the
    # splitter's axis), whether the button went down this frame
    # (`pressed`) and whether it is held now (`mouse_down`). Starts a drag
    # on a press near the divider, tracks the pointer while held, and
    # releases on button-up.
    #
    # A drag starts only on a press. A button already held when the
    # pointer arrives belongs to a press made somewhere else -- a text
    # selection in a pane -- and a divider that took it would resize a
    # pane in the middle of that selection (plan 285, DIVIDERGRAB).
    #
    # The press comes from the caller's input layer for this frame, not
    # from a level remembered across calls: a caller that skips frames
    # (burl-ui skips them in decorate mode) would otherwise hand the
    # widget a stale "up", and a button held through the skip would then
    # read as a fresh press.
    def update(coord : Int32, pressed : Bool, mouse_down : Bool) : Nil
      if @dragging
        if mouse_down
          @position = coord.clamp(@min, @max)
        else
          @dragging = false
        end
      elsif pressed && near?(coord)
        @dragging = true
        @position = coord.clamp(@min, @max)
      end
    end
  end
end
