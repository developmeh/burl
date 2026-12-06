module PlantUML::Activity
  module Draw
    # A tile for a list of nodes: each node's tile, stacked (S3). A node
    # after a `stop` or an `end` is S9's ("an action after a stop").
    def self.tile(nodes : Array(Node), m : Render::TextMeasure) : Tile?
      tiles = nodes.map { |n| {n, tile_of(n, m)} }
      return nil if tiles.empty?
      acc = tiles.first[1]
      tiles[1..].each do |(n, t)|
        raise Render::Refused.new("an action after a stop or an end in an activity diagram", n.line_number) unless acc.out_y
        acc = Stack.new(acc, t, link(n) || Shapes::INK)
      end
      acc
    end

    private def self.link(n : Node) : String?
      case n
      when Action then n.link
      when If     then n.link
      end
    end

    private def self.tile_of(n : Node, m : Render::TextMeasure) : Tile
      case n
      when Action then BoxTile.new(n, m)
      when Start  then CircleTile.new(:start)
      when Stop   then CircleTile.new(:stop)
      when End    then CircleTile.new(:end)
      when If     then IfTiles.of(n, m)
      else             raise Render::Refused.new("an activity instruction", n.line_number)
      end
    end

    # The page (S4-S6): the tiles drawn, compressed in x and then y,
    # moved so their extent starts at (15, 15), on a page the extent plus 36.
    def self.page(g : Graph, m : Render::TextMeasure = Render::TableMeasure.default) : Render::DL::Document
      t = tile(g.nodes, m) || raise Render::Refused.new("an empty activity diagram")
      c = Canvas.new
      t.draw(c, 0.0, 0.0)
      shapes = c.shapes + c.empties + c.connections
      shapes = Squeeze.apply(shapes, Axis::X)
      shapes = Squeeze.apply(shapes, Axis::Y)
      ex = shapes.map(&.extent)
      min_x, min_y = ex.min_of(&.[0]), ex.min_of(&.[1])
      max_x, max_y = ex.max_of(&.[2]), ex.max_of(&.[3])
      dx, dy = 15.0 - min_x, 15.0 - min_y
      items = [] of Render::DL::Prim
      shapes.each { |s| emit(items, s.moved(dx, dy)) }
      w = (max_x - min_x + 36).to_i
      h = (max_y - min_y + 36).to_i
      Render::DL::Document.new(w, h, items, kind: "ACTIVITY")
    end

    private def self.emit(items : Array(Render::DL::Prim), s : Shape) : Nil
      case s
      when Shapes::Rect
        items << Render::DL::Rect.new(s.x, s.y, s.w, s.h, paint(s.fill, s.stroke, s.sw), s.r, s.r)
      when Shapes::Ellipse
        items << Render::DL::Ellipse.new(s.cx, s.cy, s.rx, s.ry, paint(s.fill, s.stroke, s.sw))
      when Shapes::Poly
        items << Render::DL::Poly.new(s.points, paint(s.fill, s.stroke, s.sw))
      when Shapes::Line
        items << Render::DL::Line.new(s.x1, s.y1, s.x2, s.y2, Render::DL::Paint.new(stroke: Render::DL::Stroke.new(s.stroke, s.sw)))
      when Shapes::Text
        Render::Draw.text(items, s.run, fill: s.run.fill || s.fill)
      end
    end

    private def self.paint(fill : String, stroke : String, sw : Float64) : Render::DL::Paint
      Render::DL::Paint.new(fill: fill, stroke: Render::DL::Stroke.new(stroke, sw))
    end
  end
end
