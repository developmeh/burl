module RaylibCompose
  # A rectangle in whole window pixels.
  #
  # Integers, not floats, on purpose: every rectangle a consumer's goldens
  # were recorded from is an `Int32` expression, and ADR-0046 moves those
  # expressions into the kit verbatim. A float here would be a rounding
  # step nobody had before, and a golden moves on half a pixel.
  record Rect, x : Int32, y : Int32, w : Int32, h : Int32 do
    # Grown by `n` pixels on every side. A panel's region is its drawn
    # box grown by one, so the outline sits inside the region rather than
    # on its edge (burl's `panel.<name>`, ADR-0024 §10).
    def grow(n : Int32) : Rect
      Rect.new(x - n, y - n, w + 2 * n, h + 2 * n)
    end

    # Whether the pixel at `px, py` is inside: left and top edges in,
    # right and bottom edges out.
    def contains?(px : Int32, py : Int32) : Bool
      px >= x && px < x + w && py >= y && py < y + h
    end

    # The `{x, y, w, h}` tuple a consumer that predates the kit already
    # speaks.
    def to_tuple : Tuple(Int32, Int32, Int32, Int32)
      {x, y, w, h}
    end
  end

  # The space a placement policy places into: the window's width and the
  # height of the part a panel may cover. For burl that height is
  # `content_h`, the window less its footer, so no panel is placed over
  # the footer.
  record Viewport, w : Int32, h : Int32
end
