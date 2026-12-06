module PlantUML::Activity
  # A note beside its action (formal-spec 15 S19; `FtileWithNoteOpale` with
  # its notes centred, `Opale`): the note 20 from the tile, the two centred
  # on each other's height, and a link from the note's near side unless
  # the note floats.
  class NoteTile < Tile
    GAP    = 20.0
    LEFT   =  6.0 # Opale.marginX1
    RIGHT  = 15.0 # Opale.marginX2
    MARGIN =  5.0 # Opale.marginY
    CORNER = 10.0
    DELTA  =  4.0
    SIZE   = 13.0
    FILL   = "#FEFFDD"
    getter width : Float64
    getter height : Float64
    @ow : Float64
    @oh : Float64

    def initialize(@tile : Tile, @text : Label, @right : Bool, @floating : Bool)
      @ow = @text.w + LEFT + RIGHT
      @oh = @text.h + 2 * MARGIN
      @width = @tile.width + @ow + GAP
      @height = {@oh, @tile.height}.max
    end

    private def dx : Float64
      @right ? 0.0 : @ow + GAP
    end

    private def dy : Float64
      (@height - @tile.height) / 2
    end

    def left : Float64
      @tile.left + dx
    end

    def in_y : Float64
      @tile.in_y + dy
    end

    def out_y : Float64?
      @tile.out_y.try(&.+(dy))
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      ox = x + (@right ? @width - @ow : 0.0)
      oy = y + (@height - @oh) / 2
      seg = ->(op : Char, args : Array(Float64)) { Render::DL::Segment.new(op, args) }
      pt = ->(op : Char, px : Float64, py : Float64) { seg.call(op, [ox + px, oy + py]) }
      arc = ->(px : Float64, py : Float64) { seg.call('A', [0.0, 0.0, 0.0, 0.0, 0.0, ox + px, oy + py]) }
      w, h = @ow, @oh
      outline = if @floating
                  [pt.call('M', 0.0, 0.0), pt.call('L', 0.0, h), pt.call('L', w, h), pt.call('L', w, CORNER),
                   pt.call('L', w - CORNER, 0.0), pt.call('L', 0.0, 0.0)]
                elsif @right
                  # `getPolygonLeft`: out of the left side to the tile.
                  y1 = (h / 2 - DELTA).clamp(0.0, h - 2 * DELTA)
                  [pt.call('M', 0.0, 0.0), pt.call('L', 0.0, y1), pt.call('L', -GAP, h / 2), pt.call('L', 0.0, y1 + 2 * DELTA),
                   pt.call('L', 0.0, h), arc.call(0.0, h), pt.call('L', w, h), arc.call(w, h), pt.call('L', w, CORNER),
                   pt.call('L', w - CORNER, 0.0), pt.call('L', 0.0, 0.0), arc.call(0.0, 0.0)]
                else
                  # `getPolygonRight`: out of the right side to the tile.
                  y1 = (h / 2 - DELTA).clamp(CORNER, h - 2 * DELTA)
                  [pt.call('M', 0.0, 0.0), pt.call('L', 0.0, h), arc.call(0.0, h), pt.call('L', w, h), arc.call(w, h),
                   pt.call('L', w, y1 + 2 * DELTA), pt.call('L', w + GAP, h / 2), pt.call('L', w, y1), pt.call('L', w, CORNER),
                   pt.call('L', w - CORNER, 0.0), pt.call('L', 0.0, 0.0), arc.call(0.0, 0.0)]
                end
      c.shapes << Shapes::Curve.new(outline, {ox, oy}, FILL, Shapes::INK, 0.5)
      fold = [pt.call('M', w - CORNER, 0.0), pt.call('L', w - CORNER, CORNER), pt.call('L', w, CORNER), pt.call('L', w - CORNER, 0.0)]
      c.shapes << Shapes::Curve.new(fold, {ox, oy}, FILL, Shapes::INK, 0.5)
      @text.draw(c, ox + LEFT, oy + MARGIN)
      @tile.draw(c, x + dx, y + dy)
    end
  end

  module NoteTiles
    # The action's tile, beside its note when it has one.
    def self.wrap(tile : Tile, a : Action, m : Render::TextMeasure) : Tile
      return tile unless n = a.note
      NoteTile.new(tile, Label.new(n.lines.join("\\n"), m, a.line_number, NoteTile::SIZE), n.right, n.floating)
    end
  end
end
