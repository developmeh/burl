module PlantUML::Activity
  # A tile centred in a fixed height (`FtileHeightFixedCentered`).
  class FixedHeight < Tile
    getter height : Float64

    def initialize(@inner : Tile, @height : Float64)
    end

    private def dy : Float64
      (@height - @inner.height) / 2
    end

    def width : Float64
      @inner.width
    end

    def left : Float64
      @inner.left
    end

    def in_y : Float64
      @inner.in_y + dy
    end

    def out_y : Float64?
      @inner.out_y.try(&.+(dy))
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @inner.draw(c, x, y + dy)
    end
  end

  # A fork's bar (`FtileBlackBlock`): 6 high, as wide as the branches, and
  # wider to the right by its label + 5 when `end fork {label}` gave one.
  class Bar < Tile
    HEIGHT = 6.0
    MARGIN = 5.0
    FILL   = "#555"
    getter height : Float64 = HEIGHT

    def initialize(@w : Float64, @label : Label)
    end

    def width : Float64
      @label.w > 0 ? @w + @label.w + MARGIN : @w
    end

    def left : Float64
      @w / 2
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      c.shapes << Shapes::Rect.new(x, y, @w, HEIGHT, FILL, FILL, 1.0, 2.5, skip: Axis::X)
      @label.draw(c, x + @w + MARGIN, y - @label.h / 2)
    end
  end

  # `fork` … `end fork` or `end merge` (formal-spec 15 S15;
  # `ParallelBuilderFork`, `ParallelBuilderMerge`): the branches side by
  # side, a bar above them and a bar or a diamond below.
  class ForkTile < Tile
    MARGIN = 14.0
    AROUND = 20.0
    getter left : Float64
    getter width : Float64
    @inner_w : Float64
    @inner_h : Float64

    def initialize(@top : Bar, @tiles : Array(Tile), @bottom : Tile, @merge : Bool, @colour : String)
      @inner_w = @tiles.sum(&.width)
      @inner_h = @tiles.max_of(&.height)
      @left = {@inner_w / 2, @bottom.left}.max
      @width = {@left - @inner_w / 2 + @inner_w, @left - @bottom.left + @bottom.width}.max
    end

    def height : Float64
      Bar::HEIGHT + @inner_h + @bottom.height
    end

    # The bar or the diamond below always has a way out, even when no
    # branch reaches it (`FtileAssemblySimple` of the bar).
    def out_y : Float64?
      Bar::HEIGHT + @inner_h + @bottom.out_y.not_nil!
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      x0 = x + @left - @inner_w / 2
      @top.draw(c, x0, y)
      ty = y + Bar::HEIGHT
      by = ty + @inner_h
      bx = x + @left - @bottom.left
      xs = @tiles.accumulate(x0) { |acc, t| acc + t.width }
      # The branches, then every way in (step 1's connections), then every
      # way out (step 2's), the order the jar draws them.
      @tiles.each_with_index { |t, i| t.draw(c, xs[i], ty) }
      @tiles.each_with_index do |t, i|
        lx = xs[i] + t.left
        c.add(Snake.new([{lx, ty}, {lx, ty + t.in_y}], Dir::Down, @colour))
      end
      @tiles.each_with_index do |t, i|
        next unless o = t.out_y
        lx = xs[i] + t.left
        if @merge
          merge_link(c, {lx, ty + o}, bx, by)
        else
          c.add(Snake.new([{lx, ty + o}, {lx, by}], Dir::Down, @colour))
        end
      end
      @bottom.draw(c, bx, by)
    end

    # Down from a branch to the diamond's middle height, then across into
    # its left or right vertex; or straight down into its top when the
    # branch starts above it (`ConnectionHorizontalThenVertical`).
    private def merge_link(c : Canvas, p1 : Point, bx : Float64, by : Float64) : Nil
      ox = bx + @bottom.left
      half = @bottom.width / 2
      p2, dir = if p1[0] < ox - half
                  { {ox - half, by + @bottom.height / 2}, Dir::Right }
                elsif p1[0] > ox + half
                  { {ox + half, by + @bottom.height / 2}, Dir::Left }
                else
                  { {ox, by}, Dir::Down }
                end
      c.add(Snake.new([p1, {p1[0], p2[1]}, p2], dir, @colour))
    end
  end

  module ForkTiles
    # Each branch 14 wider on each side and centred in the tallest + 40
    # (`AbstractParallelFtilesBuilder.computeNewFtile`).
    def self.of(f : Fork, m : Render::TextMeasure) : Tile
      if f.branches.any? { |b| b.first?.try(&.arrow_label) }
        raise Render::Refused.new("an arrow label first in a fork branch in an activity diagram", f.line_number)
      end
      raw = f.branches.map { |b| Draw.tile(b, m) || EmptyTile.new.as(Tile) }
      tall = raw.max_of(&.height)
      tiles = raw.map { |t| FixedHeight.new(Marged.new(t, ForkTile::MARGIN, ForkTile::MARGIN), tall + 2 * ForkTile::AROUND).as(Tile) }
      w = tiles.sum(&.width)
      bottom = if f.merge?
                 Diamond.new(Shapes::FILL, Label.new(nil, m, 0), Label.new(nil, m, 0), Label.new(nil, m, 0)).as(Tile)
               else
                 Bar.new(w, Label.new(f.label, m, f.line_number)).as(Tile)
               end
      ForkTile.new(Bar.new(w, Label.new(nil, m, 0)), tiles, bottom, f.merge?, Shapes::INK)
    end
  end
end
