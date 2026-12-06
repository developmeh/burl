module PlantUML::Activity
  enum Dir
    Up
    Down
    Left
    Right

    def self.of(a : Point, b : Point) : Dir?
      dx, dy = b[0] - a[0], b[1] - a[1]
      return nil if dx == 0 && dy == 0
      if dx == 0
        dy > 0 ? Down : Up
      elsif dy == 0
        dx > 0 ? Right : Left
      end
    end
  end

  # A connection's path (formal-spec 15 S8; `Snake`, `Worm`): its points,
  # the arrowhead at its end, the direction whose first segment carries a
  # second head at its midpoint, and its colour. Connections are held until
  # every shape is drawn, merged where one ends where another starts
  # (`UGraphicForSnake.addPendingSnake`), and drawn last.
  enum Merge
    Full
    Limited
    None
  end

  class Snake
    getter points : Array(Point)
    property head : Dir?
    getter emphasis : Dir?
    getter colour : String
    getter merge : Merge
    # Its text (`Snake.withLabel`), and whether it sits at the path's
    # lowest left (`VerticalAlignment.BOTTOM`, a loop's way back).
    property label : Label? = nil
    property? bottom : Bool = false
    # `VerticalAlignment.CENTER`: at the path's left, halfway down less 5.
    property? centre : Bool = false

    def initialize(points : Array(Point), @head, @colour, @emphasis = nil, @merge = Merge::Full)
      @points = [] of Point
      points.each { |p| add(p) }
    end

    # A point equal to the last is dropped (`Worm.addPoint`).
    private def add(p : Point) : Nil
      @points << p unless (l = @points.last?) && l[0] == p[0] && l[1] == p[1]
    end

    def self.same?(a : Point, b : Point) : Bool
      Math.hypot(a[0] - b[0], a[1] - b[1]) < 0.001
    end

    # `Snake.merge`: unless either is unmergeable (`MergeStrategy.max` takes
    # the more restrictive: FULL, LIMITED, NONE), the two joined end to
    # start, either way round, the
    # second's head kept (or the first's, when the second has none), and
    # the result simplified (`Worm.mergeMe`, the two rules a straight `if`
    # path meets: no null vector, no two segments one way).
    def mergeable? : Bool
      !merge.none?
    end

    # A label on the new connection keeps it apart (`Snake.merge`: the
    # other's texts).
    def merge(o : Snake) : Snake?
      strategy = Merge.new(Math.max(merge.value, o.merge.value))
      return nil if strategy.none? || o.label
      if Snake.same?(points.last, o.points.first)
        s = Snake.new(points + o.points, o.head || head, colour, emphasis || o.emphasis, strategy)
        s.label, s.bottom, s.centre = label, bottom?, centre?
        s.simplify
        s
      elsif Snake.same?(points.first, o.points.last)
        o.merge(self)
      end
    end

    protected def simplify : Nil
      loop do
        changed = false
        (0...@points.size - 1).each do |i|
          if Dir.of(@points[i], @points[i + 1]).nil?
            @points.delete_at(i)
            changed = true
            break
          end
        end
        next if changed
        (0...@points.size - 2).each do |i|
          if Dir.of(@points[i], @points[i + 1]) == Dir.of(@points[i + 1], @points[i + 2])
            @points.delete_at(i + 1)
            changed = true
            break
          end
        end
        break unless changed
      end
    end

    def horizontal? : Bool
      points.all? { |p| p[1] == points.first[1] }
    end

    # Each segment a line; the emphasized direction's first segment with a
    # head at its midpoint, drawn before that segment; then the end head
    # (`Worm.drawInternalOneColor`).
    def shapes : Array(Shape)
      acc = [] of Shape
      drawn = false
      points.each_cons_pair do |a, b|
        if !drawn && (e = emphasis) && Dir.of(a, b) == e
          acc << Activity.head(e, {(a[0] + b[0]) / 2, (a[1] + b[1]) / 2}, colour)
          drawn = true
        end
        acc << Shapes::Line.new(a[0], a[1], b[0], b[1], colour, 1.0)
      end
      if h = head
        acc << Activity.head(h, points.last, colour)
      end
      if l = label
        x, y = label_at(l)
        acc.concat(l.texts(x, y))
      end
      acc
    end

    # Where its label sits (`Snake.getTextBlockPosition`): 4 right of its
    # first segment and centred on it; under BOTTOM, at the path's lowest
    # left; beside the first vertical run of an RD or LD path.
    private def label_at(l : Label) : Point
      p1, p2 = points[0], points[1]
      return {points.min_of(&.[0]), points.max_of(&.[1])} if bottom?
      return {points.min_of(&.[0]), (points.first[1] + points.last[1] - 10) / 2 - l.h / 2} if centre?
      code = points.each_cons_pair.map { |(a, b)| Dir.of(a, b).try(&.to_s[0]) || '?' }.join
      if code == "RD" && points.size > 2
        {Math.max(p1[0], p2[0]), (p1[1] + points[2][1]) / 2 - l.h / 2}
      elsif code == "LD" && points.size > 2
        {Math.min(p1[0], p2[0]), (p1[1] + points[2][1]) / 2 - l.h / 2}
      else
        {Math.max(p1[0], p2[0]) + 4, (p1[1] + p2[1]) / 2 - l.h / 2}
      end
    end
  end

  # A line of an action or a label, made ready for the shared creole
  # reader (S1): `__x__` is underlined, as `<u>x</u>` is (web-beta-07), and
  # a `<color:X>` left open runs to the line's end (web-beta-08, where
  # `is (<color:red>red)` draws `red` in `#F00`). The reader reads both
  # forms only closed, so they are written closed here.
  def self.creole(line : String) : String
    s = line.gsub(/__(.+?)__/, "<u>\\1</u>")
    s += "</color>" if s.matches?(/<color[\s:]/) && !s.includes?("</color>")
    s
  end

  # An arrowhead about its tip (`ArrowsRegular`): asToDown and its turns.
  def self.head(d : Dir, tip : Point, colour : String) : Shapes::Poly
    x, y = tip
    pts = case d
          in .down?  then [{x - 4, y - 10}, {x, y}, {x + 4, y - 10}, {x, y - 6}]
          in .up?    then [{x - 4, y + 10}, {x, y}, {x + 4, y + 10}, {x, y + 6}]
          in .right? then [{x - 10, y - 4}, {x, y}, {x - 10, y + 4}, {x - 6, y}]
          in .left?  then [{x + 10, y - 4}, {x, y}, {x + 10, y + 4}, {x + 6, y}]
          end
    Shapes::Poly.new(pts, tip, colour, colour, 1.0)
  end
end
