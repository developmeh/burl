module Burl
  module UI
    # The tree row's marker-column hit test, pulled out of
    # `App#handle_tree_click` into its own raylib-free arithmetic
    # (#208) so it can be asserted directly by number rather than only
    # eyeballed off a screenshot -- the same reason `Footer` lives in
    # its own module instead of inside `App`.
    module TreeHit
      # How far a click's `px` can be, from the tree pane's left edge,
      # and still mean "toggle expand/collapse" rather than "select or
      # rename the row". Anything at or past this belongs to the label.
      #
      # The old formula was `(depth + 1) * 2 * 8` -- two indent-unit
      # widths, "~8px/char" for the "  " prefix and the marker glyph,
      # with nothing for `text_x`. That last omission was the actual
      # bug: `px` is measured from the tree pane's left edge, but the
      # row's text -- marker included -- is drawn starting `text_x`
      # pixels in, not at 0. Leaving `text_x` out did not just make the
      # zone narrow, it spent a chunk of that narrow width on the blank
      # margin in front of the marker rather than on the marker itself,
      # so a root row's whole toggle affordance was two characters
      # squeezed into 16px of which the first several were dead space.
      #
      # This version adds `text_x` back in and keeps the same
      # "one `depth_indent_px` unit per depth, one more for the marker
      # glyph" shape otherwise -- deliberately still an estimate, the
      # same one `App::DEPTH_INDENT_PX`'s own comment already prices for
      # the drag-to-reparent depth math, rather than a switch to real
      # font metrics. #208 widens the zone; it does not replace the
      # estimate.
      #
      # Checked against a real drawn frame rather than trusted (#210's
      # investigation had xdotool and a running binary already up):
      # with `text_x=10, depth_indent_px=16` -- this module's own
      # defaults, and `App`'s real ones today -- a depth-0 root note's
      # title glyph starts at pixel 28, measured column-by-column off a
      # screenshot. This returns 26 for that depth, two pixels short of
      # the label rather than crowding it.
      def self.marker_column_width(depth : Int32, text_x : Int32, depth_indent_px : Int32) : Int32
        text_x + (depth + 1) * depth_indent_px
      end
    end
  end
end
