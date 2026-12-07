module PlantUML::Activity
  # `partition` (formal-spec 15 S18; `FtileGroup`, `USymbolFrame.asBig`):
  # the body 10 in from each side under a title band, in a frame with a
  # tab round the title.
  class PartitionTile < Tile
    MARGIN = 10.0
    BELOW  = 20.0
    TITLE  = 14.0
    INK    = "#000"
    getter width : Float64
    getter height : Float64
    getter left : Float64
    @inner : Tile
    @supp : Float64
    @band : Float64

    def initialize(body : Tile, @title : Label, @fill : String?)
      @inner = Marged.new(body, MARGIN, MARGIN)
      iw = @inner.width + missing
      @supp = {iw, @title.w + 20}.max - iw
      @width = iw + @supp
      @band = {25.0, @title.h + 20}.max
      @height = @inner.height + @band + BELOW
      @left = @inner.left + @supp / 2
    end

    # What the body draws past its own width, + 5 (`getInnerDimension`,
    # a LimitFinder pass over it).
    private def missing : Float64
      c = Canvas.new
      @inner.draw(c, 0.0, 0.0)
      shapes = (c.shapes + c.empties + c.connections).reject { |s| s.is_a?(Shapes::Text) && s.ghost }
      over = (shapes.max_of? { |s| s.extent[2] } || 0.0) - @inner.width
      over > 0 ? over + 5 : 0.0
    end

    def in_y : Float64
      @inner.in_y + @band
    end

    def out_y : Float64?
      @inner.out_y.try(&.+(@band))
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      # The frame counts only 2 at each end, across and down; the tab
      # nothing across.
      c.shapes << Shapes::Rect.new(x, y, @width, @height, @fill || "none", INK, 1.5, 0.0, skip_both: true)
      tw, cs = @title.w == 0 ? {@width / 3, 7.0} : {@title.w + 10, 10.0}
      th = @title.w == 0 ? 12.0 : @title.h + 3
      tab = [[{x + tw, y}, {x + tw, y + th - cs}, {x + tw - cs, y + th}, {x, y + th}]]
      c.shapes << Shapes::Path.new(tab, {x, y}, "none", INK, 1.5, skip: Axis::X)
      # `SpecialText` when the frame is 25 wider than the title or more:
      # neither the compression nor the page counts it.
      ghost = @width - @title.w >= 25
      @title.texts(x + 3, y + 1).each do |s|
        c.shapes << (ghost && s.is_a?(Shapes::Text) ? s.copy_with(ghost: true, fill: INK, anchor: {x + 3, y + 1}) : s)
      end
      @inner.draw(c, x + @supp / 2, y + @band)
    end
  end

  module PartitionTiles
    def self.of(p : Partition, m : Render::TextMeasure) : Tile
      body = NoteTiles.beside(Draw.tile(p.body, m) || EmptyTile.new, p.note, m, p.line_number)
      PartitionTile.new(body, Label.new(p.title, m, p.line_number, PartitionTile::TITLE), p.fill)
    end
  end
end
