module RaylibCompose
  # The rectangles a 1px line or outline fills, computed once.
  #
  # burl's `App#draw_thin_outline`, `#draw_hrule` and `#draw_vrule` fill
  # these, and `App#record_thin_outline`, `#record_hrule` and
  # `#record_vrule` record the same rectangles as regions (#250, ADR-0024
  # §10). This kit's `RaylibCanvas#outline` fills and records them too.
  # The record has to be the draw, pixel for pixel, or a border's recorded
  # edge and its ink disagree -- and while the arithmetic lived twice,
  # once beside each, nothing could have noticed them drifting: the draw
  # side needs raylib, and the spec binaries link none (#272). One copy
  # here, raylib-free, is what every side calls and what
  # `thin_lines_spec.cr` pins.
  #
  # **Why it lives in the kit rather than in burl** (#571 slice 1): the
  # kit's renderer adapter draws a panel's outline, the adapter cannot
  # require burl, and a second copy of this arithmetic is what this module
  # exists to prevent. burl reaches it as `Burl::UI::ThinLines`, an alias,
  # so no call site in burl moved.
  #
  # Every rectangle is filled with `Raylib.draw_rectangle`, never a GL
  # line: `checks.burl-gl-primitives` refuses anything whose coverage is
  # decided by a device-space tie-break (#324, #329).
  module ThinLines
    # The ring `#draw_thin_outline` draws, as the rectangles it fills in
    # order: top, bottom, left, right. Nothing for an empty box; one
    # rectangle when it is a single row high, two when it is two rows,
    # since the sides would then have no height.
    def self.each_outline_rect(x : Int32, y : Int32, w : Int32, h : Int32, & : Int32, Int32, Int32, Int32 ->) : Nil
      return if w <= 0 || h <= 0
      yield x, y, w, 1
      return if h == 1
      yield x, y + h - 1, w, 1
      return if h == 2
      yield x, y + 1, 1, h - 2
      yield x + w - 1, y + 1, 1, h - 2
    end

    # The 1px horizontal rule at `y`, or nil when it has no width.
    def self.hrule_rect(x : Int32, y : Int32, w : Int32) : Tuple(Int32, Int32, Int32, Int32)?
      return nil if w <= 0
      {x, y, w, 1}
    end

    # The 1px vertical rule for column `x`, or nil when it has no
    # height. It is filled at `x - 1`, which is the convention #329
    # pinned: which side of a coordinate a thin line rasterises on is a
    # GL/driver detail, so the rule is a rectangle at a fixed offset.
    def self.vrule_rect(x : Int32, y : Int32, h : Int32) : Tuple(Int32, Int32, Int32, Int32)?
      return nil if h <= 0
      {x - 1, y, 1, h}
    end
  end
end
