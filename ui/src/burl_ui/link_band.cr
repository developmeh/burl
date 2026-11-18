module Burl
  module UI
    # The part of a drawn run that a band of x lets through (plan 285, BUG
    # CLIPLINK). The reading view records a link as the box its ink went
    # into, and the scissor cuts each line to a band, so a link's recorded
    # box is its run cut to that band. Kept apart from `App` so that both
    # edges of the cut can be specified directly: the right edge is reached
    # by a narrow window over a code line, but the left one only by a line
    # scrolled sideways, which no fixture puts a link at.
    module LinkBand
      # The part of the run `[x, x + w)` inside the band `[left, right)`,
      # as `{x, w}`, or nil when none of it is.
      def self.clamp(x : Int32, w : Int32, left : Int32, right : Int32) : {Int32, Int32}?
        from = {x, left}.max
        to = {x + w, right}.min
        to > from ? {from, to - from} : nil
      end
    end
  end
end
