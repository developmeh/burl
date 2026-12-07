module PlantUML::Activity
  # A note's outline and text (`Opale`): its text 6 in from the left, 15
  # from the right and 5 from top and bottom, a #FEFFDD outline with a 10
  # fold, and a link to the tile out of the side nearer it, if any.
  module Opale
    LEFT   =  6.0 # Opale.marginX1
    RIGHT  = 15.0 # Opale.marginX2
    MARGIN =  5.0 # Opale.marginY
    CORNER = 10.0
    DELTA  =  4.0
    SIZE   = 13.0
    FILL   = "#FEFFDD"

    def self.width(b : Render::BlockCreole::Block) : Float64
      b.width + LEFT + RIGHT
    end

    def self.height(b : Render::BlockCreole::Block) : Float64
      b.height + 2 * MARGIN
    end

    # `link`: nil, or the x of the link's tip, at the note's middle height.
    def self.draw(c : Canvas, b : Render::BlockCreole::Block, ox : Float64, oy : Float64, link : Float64?, m : Render::TextMeasure) : Nil
      w, h = width(b), height(b)
      pt = ->(op : Char, px : Float64, py : Float64) { Render::DL::Segment.new(op, [ox + px, oy + py]) }
      arc = ->(px : Float64, py : Float64) { Render::DL::Segment.new('A', [0.0, 0.0, 0.0, 0.0, 0.0, ox + px, oy + py]) }
      outline = if link.nil?
                  [pt.call('M', 0.0, 0.0), pt.call('L', 0.0, h), pt.call('L', w, h), pt.call('L', w, CORNER),
                   pt.call('L', w - CORNER, 0.0), pt.call('L', 0.0, 0.0)]
                elsif link < ox
                  # `getPolygonLeft`: out of the left side to the tile.
                  y1 = (h / 2 - DELTA).clamp(0.0, h - 2 * DELTA)
                  [pt.call('M', 0.0, 0.0), pt.call('L', 0.0, y1), pt.call('L', link - ox, h / 2), pt.call('L', 0.0, y1 + 2 * DELTA),
                   pt.call('L', 0.0, h), arc.call(0.0, h), pt.call('L', w, h), arc.call(w, h), pt.call('L', w, CORNER),
                   pt.call('L', w - CORNER, 0.0), pt.call('L', 0.0, 0.0), arc.call(0.0, 0.0)]
                else
                  # `getPolygonRight`: out of the right side to the tile.
                  y1 = (h / 2 - DELTA).clamp(CORNER, h - 2 * DELTA)
                  [pt.call('M', 0.0, 0.0), pt.call('L', 0.0, h), arc.call(0.0, h), pt.call('L', w, h), arc.call(w, h),
                   pt.call('L', w, y1 + 2 * DELTA), pt.call('L', link - ox, h / 2), pt.call('L', w, y1), pt.call('L', w, CORNER),
                   pt.call('L', w - CORNER, 0.0), pt.call('L', 0.0, 0.0), arc.call(0.0, 0.0)]
                end
      c.shapes << Shapes::Curve.new(outline, {ox, oy}, FILL, Shapes::INK, 0.5)
      fold = [pt.call('M', w - CORNER, 0.0), pt.call('L', w - CORNER, CORNER), pt.call('L', w, CORNER), pt.call('L', w - CORNER, 0.0)]
      c.shapes << Shapes::Curve.new(fold, {ox, oy}, FILL, Shapes::INK, 0.5)
      text(c, b, ox, oy, w, m)
    end

    # The block's runs, its separators across the whole outline, and its
    # bullets' dots (S20).
    private def self.text(c : Canvas, b : Render::BlockCreole::Block, ox : Float64, oy : Float64, w : Float64, m : Render::TextMeasure) : Nil
      Render::BlockCreole.draw(b, ox + LEFT, oy + MARGIN, m).each do |item|
        case item
        in Render::TextRun
          c.shapes << Shapes::Text.new(item, m.line_height(item.size), "#000")
        in Render::BlockCreole::RuleAt
          c.shapes << Shapes::Line.new(ox, item.y, ox + w, item.y, Shapes::INK, 1.0)
        in Render::BlockCreole::Dot
          c.shapes << Shapes::Ellipse.new(item.cx, item.cy, item.r, item.r, "#000", "#000", 0.0)
        end
      end
    end

    # A note's lines as a block, at 13.
    def self.block(lines : Array(String), m : Render::TextMeasure, at : Int32) : Render::BlockCreole::Block
      Render::BlockCreole.lay(lines, SIZE, m) do |l|
        Render::Creole.pieces(Activity.creole(l), SIZE, "note in an activity diagram", at, underline: true, colours: true)
      end
    end
  end

  # A note beside its action (formal-spec 15 S19; `FtileWithNoteOpale` with
  # its notes centred): the note 20 from the tile, the two centred on each
  # other's height, and a link from the note's near side unless it floats.
  class NoteTile < Tile
    GAP = 20.0
    getter width : Float64
    getter height : Float64
    @ow : Float64
    @oh : Float64

    def initialize(@tile : Tile, @block : Render::BlockCreole::Block, @right : Bool, @floating : Bool, @m : Render::TextMeasure)
      @ow = Opale.width(@block)
      @oh = Opale.height(@block)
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
      link = @floating ? nil : (@right ? ox - GAP : ox + @ow + GAP)
      Opale.draw(c, @block, ox, oy, link, @m)
      @tile.draw(c, x + dx, y + dy)
    end
  end

  # A note on a partition's whole body (formal-spec 15 S21; `FtileWithNotes`
  # centred): an unlinked note 10 clear on every side, left or right of
  # the body, the two centred on each other's height.
  class NotesBeside < Tile
    CLEAR = 10.0
    getter width : Float64
    getter height : Float64
    @nw : Float64
    @nh : Float64

    def initialize(@tile : Tile, @block : Render::BlockCreole::Block, @right : Bool, @m : Render::TextMeasure)
      @nw = Opale.width(@block) + 2 * CLEAR
      @nh = Opale.height(@block) + 2 * CLEAR
      @width = @tile.width + @nw
      @height = {@nh, @tile.height}.max
    end

    private def dx : Float64
      @right ? 0.0 : @nw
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
      nx = x + (@right ? @width - @nw : 0.0)
      ny = y + (@height - @nh) / 2
      # The margin is reserved, as `TextBlockMarged` draws a `UEmpty` over
      # the note and its margin.
      c.empties << Shapes::Empty.new(nx, ny, @nw, @nh)
      Opale.draw(c, @block, nx + CLEAR, ny + CLEAR, nil, @m)
      @tile.draw(c, x + dx, y + dy)
    end
  end

  module NoteTiles
    # The action's tile, beside its note when it has one.
    def self.wrap(tile : Tile, a : Action, m : Render::TextMeasure) : Tile
      return tile unless n = a.note
      NoteTile.new(tile, Opale.block(n.lines, m, a.line_number), n.right, n.floating, m)
    end

    # A partition's body, beside its note when it has one (S21).
    def self.beside(tile : Tile, n : Note?, m : Render::TextMeasure, at : Int32) : Tile
      return tile unless n
      NotesBeside.new(tile, Opale.block(n.lines, m, at), n.right, m)
    end
  end
end
