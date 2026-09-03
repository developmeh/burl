module Burl
  module UI
    # The tree row's marker-column hit test, pulled out of
    # `App#handle_tree_click` into its own raylib-free arithmetic
    # (#208) so it can be asserted directly by number rather than only
    # eyeballed off a screenshot -- the same reason `Footer` lives in
    # its own module instead of inside `App`.
    module TreeHit
      # **`App#handle_tree_click` no longer calls this**, and the reason
      # belongs here rather than in a deletion.
      #
      # ADR-0023 §4's icon gutter reserves a second cell between the
      # marker and the title, so at depth 0 a row's title starts at 45
      # rather than 28 -- and the estimate below, tuned to land "two
      # pixels short of the label" against the old layout, stops halfway
      # through the icon cell against the new one. Ticket #126 had
      # already answered the same question the other way, with
      # `App#title_pen_x`: the boundary taken from the expression that
      # *draws* the row, which cannot drift when the layout does. That is
      # what the hit test asks now.
      #
      # Kept, with its spec, because the arithmetic is still correct
      # about what it describes and because #208's measurement -- read
      # column by column off a real frame -- is written down nowhere
      # else. Whether it should outlive its caller is a decision for
      # whoever next touches #208, not one a merge should make for them.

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
