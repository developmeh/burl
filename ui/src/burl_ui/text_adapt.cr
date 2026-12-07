require "./theme"

module Burl
  module UI
    # What the ground under a pane looks like, coarsely: its luminance (in
    # linear light) on a grid of `cols` by `rows` cells over the pane's
    # rectangle, read back from the ground's own shader (`App#measure_grounds!`).
    # Row 0 is the pane's top.
    class GroundProfile
      getter x : Int32, y : Int32, w : Int32, h : Int32, cols : Int32, rows : Int32

      def initialize(@x : Int32, @y : Int32, @w : Int32, @h : Int32,
                     @cols : Int32, @rows : Int32, @lum : Array(Float64))
      end

      # The mean luminance of the cells the screen rectangle
      # x0...x1, y0...y1 overlaps, or nil when it misses the pane.
      def average(x0 : Int32, x1 : Int32, y0 : Int32, y1 : Int32) : Float64?
        return nil if x1 <= @x || x0 >= @x + @w || y1 <= @y || y0 >= @y + @h || @w < 1 || @h < 1
        c0 = ((x0 - @x) * @cols // @w).clamp(0, @cols - 1)
        c1 = ((x1 - 1 - @x) * @cols // @w).clamp(0, @cols - 1)
        r0 = ((y0 - @y) * @rows // @h).clamp(0, @rows - 1)
        r1 = ((y1 - 1 - @y) * @rows // @h).clamp(0, @rows - 1)
        sum = 0.0
        (r0..r1).each { |r| (c0..c1).each { |c| sum += @lum[r * @cols + c] } }
        sum / ((r1 - r0 + 1) * (c1 - c0 + 1))
      end
    end

    # Text that adapts to the ground behind it (plan 1857 TEXT-ADAPT; Paul
    # ruled on the "Text that adapts" review, 2026-12-05, and chose the
    # step on its frame). The ground is drawn exactly as its shader wrote
    # it; the letters change instead.
    #
    # ## The rule, in Paul's words
    #
    # *"A but we should do this contrast calc on the average of the line
    # not per letter and average the gradient of the adjacent lines so
    # there is a standard step max between each to keep it from looking
    # blotchy"*, with the step at 1.5:1.
    #
    # So a line of text is worked out against the average of the ground
    # behind it, not letter by letter. Its ink keeps the contrast it has on
    # the plain page, capped at the Text contrast setting: body text at the
    # setting, a done task or a comment at its own lower ratio, so it stays
    # quieter than the text around it. Dark ink goes darker; where no dark
    # ink could keep the ratio, the line goes light instead.
    #
    # ## The neighbors
    #
    # Text is drawn where it falls, a line at a time, so a line cannot wait
    # to see the whole page. Each line looks at the lines above and below
    # it instead, over its own width, and works in log(L + 0.05), where a
    # contrast ratio is a difference. It averages each line's need with
    # its two neighbors'. Where those averages change by less than the step
    # from line to line, that average is the answer. Where they jump, the
    # line takes the midpoint of two envelopes: the highest any line's
    # average allows once it may fall by the step per line of distance,
    # and the lowest once it may rise by the step. Each envelope changes
    # by at most the step between neighbors, so their midpoint does too.
    # A line `reach(step)` away can no longer move either envelope, since
    # no two lines differ by more than 21:1, so that window gives the same
    # answer the whole page would.
    module TextAdapt
      STEP = 1.5

      # How finely a ground is read back (`App#measure_grounds!`): this
      # many cells across a pane, and one row per this many pixels down.
      MEASURE_COLS = 32
      MEASURE_ROW  =  4

      def self.ink_for(ink : Theme::RGB, fill : Theme::RGB, x0 : Int32, x1 : Int32, y : Int32,
                       line_h : Int32, profile : GroundProfile, cap : Float64, step : Float64 = STEP) : Theme::RGB
        li = ink.luminance
        target = {cap, ratio(li, fill.luminance)}.min
        r = reach(step) + 1
        wants = (-r..r).map do |k|
          top = y + k * line_h
          profile.average(x0, x1, top, top + line_h).try { |lg| want(li, lg, target, cap) }
        end
        lum = smoothed(wants, step) || return ink
        return ink if (lum - li).abs < 1e-9
        apply(ink, li, lum)
      end

      # The luminance `ink` (luminance `li`) needs over a line whose ground
      # averages `lg`: unchanged when it already keeps `target`, otherwise
      # darker, or lighter where no dark ink can keep the body's `cap`.
      private def self.want(li : Float64, lg : Float64, target : Float64, cap : Float64) : Float64
        return li if ratio(li, lg) >= target
        if (lg + 0.05) / cap - 0.05 >= 0
          {li, {0.0, (lg + 0.05) / target - 0.05}.max}.min
        else
          {li, {1.0, target * (lg + 0.05) - 0.05}.min}.max
        end
      end

      # How many lines away a line can still move another's ink: past
      # this, even a 21:1 difference is used up by the steps between them.
      def self.reach(step : Float64) : Int32
        (Math.log(21.0) / Math.log(step)).ceil.to_i
      end

      # The middle line's luminance: the midpoint of the upper and lower
      # envelopes of the lines' averaged needs, each sloping by `step` a
      # line (see the module comment).
      private def self.smoothed(wants : Array(Float64?), step : Float64) : Float64?
        logs = wants.map { |w| w.try { |v| Math.log(v + 0.05) } }
        mid = logs.size // 2
        return unless logs[mid]
        slope = Math.log(step)
        upper = lower = nil.as(Float64?)
        (1...logs.size - 1).each do |i|
          m = around(logs, i) || next
          d = slope * (i - mid).abs
          upper = {upper || m - d, m - d}.max
          lower = {lower || m + d, m + d}.min
        end
        Math.exp((upper.not_nil! + lower.not_nil!) / 2) - 0.05
      end

      # The mean of `logs[i]` and its neighbors that exist, or nil when
      # line `i` is outside the pane.
      private def self.around(logs : Array(Float64?), i : Int32) : Float64?
        return nil unless logs[i]?
        near = (i - 1..i + 1).compact_map { |j| logs[j]? if j >= 0 }
        near.sum / near.size
      end

      # `ink` moved to luminance `lum`: darker by scaling its linear color,
      # lighter by mixing it toward white, so its hue stays.
      private def self.apply(ink : Theme::RGB, li : Float64, lum : Float64) : Theme::RGB
        lin = {Theme::RGB.to_linear(ink.r), Theme::RGB.to_linear(ink.g), Theme::RGB.to_linear(ink.b)}
        moved = if lum <= li
                  k = li > 0 ? lum / li : 0.0
                  lin.map { |c| c * k }
                else
                  t = li < 1 ? (lum - li) / (1.0 - li) : 0.0
                  lin.map { |c| c * (1 - t) + t }
                end
        Theme::RGB.new(Theme::RGB.from_linear(moved[0]), Theme::RGB.from_linear(moved[1]), Theme::RGB.from_linear(moved[2]))
      end

      private def self.ratio(a : Float64, b : Float64) : Float64
        ({a, b}.max + 0.05) / ({a, b}.min + 0.05)
      end

      # An animated ground is read back once in this many frames that draw
      # it (plan 1857 TEXT-ADAPT-N). Reading back waits for the GPU, and
      # the text's color can trail the ground by this many frames less one.
      #
      # 15 is once a second at Animation fps 15. The shader bench's lag
      # table measured how far the page's ink moves on cloud-meadow, the
      # one animated ground shipped: at most 0.38 CIE76 delta E after 15
      # frames and 1.15 after 120, where about 2.3 is the least a person
      # sees. So no N tested shows. The lag is held to a second anyway:
      # a ground someone writes can move faster than cloud-meadow, and
      # past 15 the read-back left to save is under a millisecond a second.
      ANIMATED_MEASURE_EVERY = 15

      # When `App#measure_grounds!` reads a ground back. A ground is
      # measured the first frame it draws and whenever its key (its
      # shader, rectangle and source) changes; an animated one also once
      # in every `every` frames that draw it, a still one never again.
      class MeasureSchedule
        @measured_key = {} of String => String
        # Frames that drew the region since it was last measured.
        @drawn_since = {} of String => Int32

        def initialize(@every : Int32 = ANIMATED_MEASURE_EVERY)
        end

        # A frame drew `region`'s ground: whether to measure it now.
        def frame_drawn?(region : String, key : String, animated : Bool) : Bool
          return true unless @measured_key[region]? == key
          drawn = @drawn_since[region] = @drawn_since.fetch(region, 0) + 1
          animated && drawn >= @every
        end

        # `region` was measured from `key`.
        def measured!(region : String, key : String) : Nil
          @measured_key[region] = key
          @drawn_since[region] = 0
        end
      end
    end
  end
end
