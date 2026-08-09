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
    # splitter's axis) and whether the mouse button is currently held.
    # Starts a drag on a press near the divider, tracks the pointer while
    # held, and releases on button-up -- a plain press-drag-release state
    # machine, deliberately not an edge-triggered "pressed this frame"
    # API, so the caller doesn't have to detect the up/down transitions
    # itself.
    def update(coord : Int32, mouse_down : Bool) : Nil
      if @dragging
        if mouse_down
          @position = coord.clamp(@min, @max)
        else
          @dragging = false
        end
      elsif mouse_down && near?(coord)
        @dragging = true
        @position = coord.clamp(@min, @max)
      end
    end
  end
end
