module PlantUML::Description
  # The `database` and `queue` outlines (12 S17), as 1.2026.8 writes them
  # (c4-db-*, c4-queue-*, 2026-11-08): a filled body and an open rim,
  # each filling the box dot placed, `x`, `y`, `w` by `h`.
  #
  # - A database is a cylinder whose caps bulge `CAP` past the box's top
  #   and bottom edges' corners: the body runs down its sides from `CAP`
  #   below the top, and the rim is the top cap's near edge.
  # - A queue is a drum on its side whose ends curve `END` in: the body's
  #   straight edges run between `END` from each end, and the rim is the
  #   right end's near edge.
  module Shapes
    CAP = 10.0
    END =  5.0

    alias Segs = Array(Render::DL::Segment)

    def self.outline(shape : String, x : Float64, y : Float64, w : Float64, h : Float64) : {Segs, Segs}
      shape == "database" ? database(x, y, w, h) : queue(x, y, w, h)
    end

    # A rectangle under `DiagonalCorner d` (C4's `EightSidedShape`, d 18):
    # each corner cut `d` along both sides, written from the top edge's
    # left end clockwise and closed there (e-8, LayoutOptions-06,
    # 2026-11-08).
    def self.octagon(x : Float64, y : Float64, w : Float64, h : Float64, d : Float64) : Segs
      r, b = x + w, y + h
      [seg('M', x + d, y), seg('L', r - d, y), seg('L', r, y + d), seg('L', r, b - d), seg('L', r - d, b),
       seg('L', x + d, b), seg('L', x, b - d), seg('L', x, y + d), seg('L', x + d, y)]
    end

    private def self.seg(op : Char, *args : Float64) : Render::DL::Segment
      Render::DL::Segment.new(op, args.to_a)
    end

    private def self.database(x, y, w, h) : {Segs, Segs}
      mx, r, b = x + w / 2, x + w, y + h
      body = [seg('M', x, y + CAP), seg('C', x, y, mx, y, mx, y), seg('C', mx, y, r, y, r, y + CAP),
              seg('L', r, b - CAP), seg('C', r, b, mx, b, mx, b), seg('C', mx, b, x, b, x, b - CAP),
              seg('L', x, y + CAP)]
      rim = [seg('M', x, y + CAP), seg('C', x, y + 2 * CAP, mx, y + 2 * CAP, mx, y + 2 * CAP),
             seg('C', mx, y + 2 * CAP, r, y + 2 * CAP, r, y + CAP)]
      {body, rim}
    end

    private def self.queue(x, y, w, h) : {Segs, Segs}
      my, r, b = y + h / 2, x + w, y + h
      body = [seg('M', x + END, y), seg('L', r - END, y), seg('C', r, y, r, my, r, my),
              seg('C', r, my, r, b, r - END, b), seg('L', x + END, b), seg('C', x, b, x, my, x, my),
              seg('C', x, my, x, y, x + END, y)]
      rim = [seg('M', r - END, y), seg('C', r - 2 * END, y, r - 2 * END, my, r - 2 * END, my),
             seg('C', r - 2 * END, b, r - END, b, r - END, b)]
      {body, rim}
    end
  end
end
