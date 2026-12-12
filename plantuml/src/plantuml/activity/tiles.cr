module PlantUML::Activity
  # What drawing a tile produces: its shapes, and its connections, which
  # the page draws after every shape (S6).
  class Canvas
    getter shapes = [] of Shape
    # Room a connection reserves (`UEmpty`), drawn while the connections
    # are, and invisible.
    getter empties = [] of Shape
    getter snakes = [] of Snake

    # A connection joins the first held one it meets end to start, or is
    # held on its own (`UGraphicForSnake.addPendingSnake`).
    def add(s : Snake) : Nil
      @snakes.each_with_index do |p, i|
        if m = p.merge(s)
          @snakes[i] = m
          return
        end
      end
      @snakes << s
    end

    # The held connections as drawn (`flushUg`): a snake loses its end head
    # where a mergeable one, not wholly horizontal, starts.
    def connections : Array(Shape)
      @snakes.each do |s|
        s.head = nil if @snakes.any? { |o| !o.same?(s) && o.merge.full? && !o.horizontal? && Snake.same?(s.points.last, o.points.first) }
      end
      @snakes.flat_map(&.shapes)
    end
  end

  # A tile of the ftile engine (`FtileGeometry`): its size, `left`, the x
  # of the line into and out of it, and where that line meets its top and
  # bottom. `out_y` is nil when nothing leaves it (`stop`, `end`).
  abstract class Tile
    abstract def width : Float64
    abstract def height : Float64
    abstract def left : Float64

    def in_y : Float64
      0.0
    end

    def out_y : Float64?
      height
    end

    abstract def draw(c : Canvas, x : Float64, y : Float64) : Nil
  end

  # `:text;` (S1): its lines as creole at 12, 10 in from the box's left and
  # top, the box 20 wider and taller than them.
  class BoxTile < Tile
    PAD  = 10.0
    SIZE = 12.0
    R    = 12.5
    getter width : Float64
    getter height : Float64
    @lines : Array(Array(Render::Creole::Piece))

    # `input` and `output` reach 10 past the box on the right (`shield`),
    # which widens the tile there and leaves its way in where it was.
    SHIELD = 10.0
    @body_w : Float64
    @style : String?
    @line : String
    @font : String
    @fill : String

    def initialize(action : Action, @m : Render::TextMeasure, fill : String = Shapes::FILL)
      @lines = action.lines.map do |l|
        Render::Creole.pieces(Activity.creole(l), SIZE, "box in an activity diagram", action.line_number, underline: true, colours: true)
      end
      @fill = action.fill || fill
      @line = action.line || Shapes::INK
      @font = action.font || "#000"
      @style = action.style
      @body_w = @lines.max_of { |ps| ps.sum { |p| Render::Creole.width(@m, p) } } + 2 * PAD
      @width = @body_w + ({"input", "output"}.includes?(@style) ? SHIELD : 0.0)
      @height = @lines.sum { |ps| line_h(ps) } + 2 * PAD
    end

    private def line_h(ps : Array(Render::Creole::Piece)) : Float64
      ps.empty? ? @m.line_height(SIZE) : Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps)
    end

    def left : Float64
      @body_w / 2
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      outline(c, x, y)
      top = y + PAD
      @lines.each do |ps|
        h = line_h(ps)
        base = top + (ps.empty? ? @m.ascent(SIZE) : Render::Creole.ascent(@m, ps))
        below = ps.empty? ? @m.descent(SIZE) : Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + PAD, base, below, @m).each do |r|
          c.shapes << Shapes::Text.new(r, @m.line_height(r.size), @font)
        end
        top += h
      end
    end

    # The box's outline in its style (S16; `BoxStyle`), `w` by `h` from
    # `x`, `y`: a rounded rect with none.
    private def outline(c : Canvas, x : Float64, y : Float64) : Nil
      w, h, d = @body_w, @height, SHIELD
      poly = ->(pts : Array(Point)) {
        c.shapes << Shapes::Poly.new(pts.map { |(px, py)| {x + px, y + py} }, {x, y}, @fill, @line, 0.5)
        nil
      }
      case @style
      when "input"  then poly.call([{0.0, 0.0}, {w + d, 0.0}, {w, h / 2}, {w + d, h}, {0.0, h}])
      when "output" then poly.call([{0.0, 0.0}, {w, 0.0}, {w + d, h / 2}, {w, h}, {0.0, h}])
      when "load"   then poly.call([{0.0, 0.0}, {w - d, 0.0}, {w, h}, {d, h}])
      when "save"   then poly.call([{d, 0.0}, {w, 0.0}, {w - d, h}, {0.0, h}])
      when "procedure"
        c.shapes << Shapes::Rect.new(x, y, w, h, @fill, @line, 0.5, 0.0)
        {x + 5, x + w - 5}.each { |lx| c.shapes << Shapes::Line.new(lx, y, lx, y + h, @line, 0.5) }
      when "continuous"
        e = 5.0
        runs = [[{x + e, y}, {x, y + h / 2}, {x + e, y + h}], [{x + w - e, y}, {x + w, y + h / 2}, {x + w - e, y + h}]]
        c.shapes << Shapes::Path.new(runs, {x, y}, @fill, @line, 0.5)
      when "task"
        c.shapes << Shapes::Rect.new(x, y, w, h, @fill, @line, 0.5, 0.0)
      else
        c.shapes << Shapes::Rect.new(x, y, w, h, @fill, @line, 0.5, R)
      end
    end
  end

  # `start`, `stop` and `end` (S2).
  class CircleTile < Tile
    getter kind : Symbol

    def initialize(@kind)
    end

    def width : Float64
      @kind == :stop ? 22.0 : 20.0
    end

    def height : Float64
      width
    end

    def left : Float64
      width / 2
    end

    def out_y : Float64?
      @kind == :start ? height : nil
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      cx, cy = x + width / 2, y + width / 2
      ink = Shapes::CIRCLE
      case @kind
      when :start
        c.shapes << Shapes::Ellipse.new(cx, cy, 10.0, 10.0, ink, ink, 1.0)
      when :stop
        c.shapes << Shapes::Ellipse.new(cx, cy, 11.0, 11.0, "none", ink, 1.0)
        c.shapes << Shapes::Ellipse.new(cx, cy, 6.0, 6.0, ink, ink, 1.0)
      else
        # The cross's arms are (20 - 2.5) / sqrt(2) long, centred in the
        # circle (`FtileCircleEndCross.drawU`); the second is written from
        # its upper end, as the jar's SVG writes it (web-beta-06).
        c.shapes << Shapes::Ellipse.new(cx, cy, 10.0, 10.0, "none", ink, 1.5)
        d = (20.0 - 2.5) / Math.sqrt(2.0) / 2
        c.shapes << Shapes::Line.new(cx - d, cy - d, cx + d, cy + d, ink, 2.5)
        c.shapes << Shapes::Line.new(cx + d, cy - d, cx - d, cy + d, ink, 2.5)
      end
    end
  end

  # A tile whose flow `detach` or `kill` ended (S22; `FtileKilled`): the
  # tile as it was, with no way out.
  class Killed < Tile
    def initialize(@inner : Tile)
    end

    def width : Float64
      @inner.width
    end

    def height : Float64
      @inner.height
    end

    def left : Float64
      @inner.left
    end

    def in_y : Float64
      @inner.in_y
    end

    def out_y : Float64?
      nil
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      @inner.draw(c, x, y)
    end
  end

  # Two tiles, one below the other, 35 apart, joined by an arrow when the
  # upper one has a way out (S3; `FtileFactoryDelegatorAssembly`,
  # `FtileAssemblySimple`). The two share their in/out line.
  class Stack < Tile
    GAP = 35.0
    @gap : Float64
    getter left : Float64
    getter width : Float64
    getter height : Float64

    # `label` is `->text;` written before the lower tile (S10): the gap
    # grows by its height, it sits 4 right of the arrow, and the tile widens
    # to it when it runs past (`FtileMargedRight`).
    def initialize(@top : Tile, @bottom : Tile, @colour : String = Shapes::INK, @label : Label? = nil)
      @left = Math.max(@top.left, @bottom.left)
      @width = Math.max(@left - @top.left + @top.width, @left - @bottom.left + @bottom.width)
      @gap = GAP + (@label.try(&.h) || 0.0)
      @height = @top.height + @gap + @bottom.height
      if (l = @label) && @top.out_y
        @width = Math.max(@width, @left + 4 + l.w)
      end
    end

    def in_y : Float64
      @top.in_y
    end

    def out_y : Float64?
      @bottom.out_y.try { |o| @top.height + @gap + o }
    end

    def draw(c : Canvas, x : Float64, y : Float64) : Nil
      tx, bx = x + @left - @top.left, x + @left - @bottom.left
      by = y + @top.height + @gap
      @top.draw(c, tx, y)
      @bottom.draw(c, bx, by)
      return unless o = @top.out_y
      px = x + @left
      s = Snake.new([{px, y + o}, {px, by + @bottom.in_y}], Dir::Down, @colour)
      s.label = @label
      c.add(s)
    end
  end
end
