module PlantUML::Activity
  # The merge's diamond, 24 by 24 (`FtileDiamond`); `north` labels above
  # it push it down.
  class Diamond < Tile
    HALF = 12.0

    def initialize(@fill : String, @north : Label, @west : Label, @east : Label)
    end

    def width : Float64
      2 * HALF
    end

    def height : Float64
      2 * HALF + @north.h
    end

    def left : Float64
      HALF
    end

    def in_y : Float64
      @north.h
    end

    def out_y : Float64?
      2 * HALF + @north.h
    end

    def label_h : Float64
      Math.max(@east.h, @west.h)
    end

    # The diamond's own height, as a repeat's condition (S17).
    def hex_h : Float64
      2 * HALF
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      top = y + @north.h
      pts = [{HALF, 0.0}, {2 * HALF, HALF}, {HALF, 2 * HALF}, {0.0, HALF}, {HALF, 0.0}]
      c.shapes << Shapes::Poly.new(pts.map { |(px, py)| {x + px, top + py} }, {x, top}, @fill, Shapes::INK, 0.5)
      @north.draw(c, x + 1.5 * HALF, y)
      @west.draw(c, x - @west.w, top - @west.h + HALF)
      @east.draw(c, x + 2 * HALF, top - @east.h + HALF)
    end
  end

  # `conditionStyle InsideDiamond` on a repeat (S17; `FtileDiamondSquare`):
  # a four-point diamond its condition's size + 24 each way (24 by 24 with
  # none), the condition centred in it, `east` beside it and `south` below.
  class DiamondSquare < Tile
    HALF = 12.0
    getter width : Float64
    getter height : Float64

    def initialize(@test : Label, @fill : String, @east : Label, @south : Label)
      if @test.w == 0 || @test.h == 0
        @width, @height = 2 * HALF, 2 * HALF
      else
        @width, @height = @test.w + 2 * HALF, @test.h + 2 * HALF
      end
    end

    def left : Float64
      @width / 2
    end

    def hex_h : Float64
      @height
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      w, h = @width, @height
      pts = [{w / 2, 0.0}, {w, h / 2}, {w / 2, h}, {0.0, h / 2}]
      c.shapes << Shapes::Poly.new(pts.map { |(px, py)| {x + px, y + py} }, {x, y}, @fill, Shapes::INK, 0.5)
      @test.draw(c, x + (w - @test.w) / 2, y + (h - @test.h) / 2)
      @south.draw(c, x + 4 + w / 2, y + h)
      @east.draw(c, x + w, y - @east.h + HALF + 5)
    end
  end
end
