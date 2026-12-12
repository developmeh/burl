module PlantUML::Activity
  module Draw
    # A tile for a list of nodes: each node's tile, stacked (S3). A node
    # after a `stop` or an `end` is S9's ("an action after a stop"); one
    # after a flow only `detach` or `kill` ended is stacked, unjoined (S22).
    def self.tile(nodes : Array(Node), m : Render::TextMeasure) : Tile?
      tiles = [] of {Node, Tile, Bool}
      i = 0
      while i < nodes.size
        n = nodes[i]
        nx = nodes[i + 1]?
        if n.is_a?(While) && (nx.is_a?(Stop) || nx.is_a?(End))
          # A stop or end written right after `endwhile` is the loop's own
          # way out, drawn beside it (S11, `OutSpecial`).
          tiles << {n, LoopTiles.while_tile(n, tile_of(nx, m), m), true}
          i += 2
        else
          tiles << {n, tile_of(n, m), stops?(n)}
          i += 1
        end
      end
      return nil if tiles.empty?
      acc = tiles.first[1]
      tiles.each_cons_pair do |(_, _, stopped), (n, t, _)|
        raise Render::Refused.new("an action after a stop or an end in an activity diagram", n.line_number) if stopped && !acc.out_y
        acc = Stack.new(acc, t, n.link || Shapes::INK, n.arrow_label.try { |a| Label.new(a, m, n.line_number) })
      end
      acc
    end

    # Whether a `stop` or an `end` ends a flow in `n`.
    private def self.stops?(n : Node) : Bool
      n.is_a?(Stop) || n.is_a?(End) || n.bodies.any?(&.any? { |c| stops?(c) })
    end

    private def self.tile_of(n : Node, m : Render::TextMeasure) : Tile
      case n
      when Action
        t = NoteTiles.wrap(BoxTile.new(n, m), n, m)
        n.killed? ? Killed.new(t) : t
      when Start     then CircleTile.new(:start)
      when Stop      then CircleTile.new(:stop)
      when End       then CircleTile.new(:end)
      when If        then IfTiles.of(n, m)
      when While     then LoopTiles.while_tile(n, nil, m)
      when Repeat    then LoopTiles.repeat_tile(n, m)
      when Switch    then SwitchTiles.of(n, m)
      when Fork      then ForkTiles.of(n, m)
      when Partition then PartitionTiles.of(n, m)
      else                raise Render::Refused.new("an activity instruction", n.line_number)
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
      # A ghost text (`SpecialText`, S18) is no part of the page's extent.
      ex = shapes.reject { |s| s.is_a?(Shapes::Text) && s.ghost }.map(&.extent)
      min_x, min_y = ex.min_of(&.[0]), ex.min_of(&.[1])
      max_x, max_y = ex.max_of(&.[2]), ex.max_of(&.[3])
      # The diagram's block is its extent + 25 across; a warnings banner
      # (S14, 07 T138) widens it to the banner + 10 and moves the diagram
      # down by its height, the banner 5 in. The page is the block + 11
      # across.
      block_w = max_x - min_x + 25
      banner = g.warnings.empty? ? nil : Render::Banner.new(g.warnings, m)
      below = 0.0
      items = [] of Render::DL::Prim
      if banner
        block_w, _ = banner.around(block_w, 0.0)
        below = banner.height
        Render::Draw.banner(items, banner.drawn(5.0, 5.0, block_w), Render::Paints.new(Render::Skin.for(g.diagram)))
      end
      dx, dy = 15.0 - min_x, 15.0 - min_y + below
      shapes.each { |s| emit(items, s.moved(dx, dy)) }
      w = (block_w + 11).to_i
      h = (max_y - min_y + 36 + below).to_i
      Render::DL::Document.new(w, h, items, kind: "ACTIVITY")
    end

    private def self.emit(items : Array(Render::DL::Prim), s : Shape) : Nil
      case s
      when Shapes::Rect
        r = s.r > 0 ? s.r : nil
        items << Render::DL::Rect.new(s.x, s.y, s.w, s.h, paint(s.fill, s.stroke, s.sw), r, r)
      when Shapes::Ellipse
        items << Render::DL::Ellipse.new(s.cx, s.cy, s.rx, s.ry, paint(s.fill, s.stroke, s.sw))
      when Shapes::Poly
        items << Render::DL::Poly.new(s.points, paint(s.fill, s.stroke, s.sw))
      when Shapes::Path
        segs = s.runs.flat_map do |run|
          [Render::DL::Segment.new('M', [run[0][0], run[0][1]])] + run[1..].map { |(px, py)| Render::DL::Segment.new('L', [px, py]) }
        end
        items << Render::DL::Path.new(segs, paint(s.fill, s.stroke, s.sw))
      when Shapes::Curve
        items << Render::DL::Path.new(s.segs, paint(s.fill, s.stroke, s.sw))
      when Shapes::Line
        items << Render::DL::Line.new(s.x1, s.y1, s.x2, s.y2, Render::DL::Paint.new(stroke: Render::DL::Stroke.new(s.stroke, s.sw)))
      when Shapes::Text
        Render::Draw.text(items, s.run, fill: s.run.fill || s.fill)
      end
    end

    private def self.paint(fill : String, stroke : String, sw : Float64) : Render::DL::Paint
      # A width of 0 is no stroke (a bullet's dot, S20).
      return Render::DL::Paint.new(fill: fill) if sw == 0
      Render::DL::Paint.new(fill: fill, stroke: Render::DL::Stroke.new(stroke, sw))
    end
  end
end
