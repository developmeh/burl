module PlantUML::State
  # A composite's entry and exit points, pins and expansion nodes (plan
  # 1355 S9), as 1.2026.10 lays them out and draws them (read at a00edda:
  # `EntityPosition`, `EntityImageStateBorder`, `ClusterDotString`,
  # `Cluster.manageEntryExitPoint`, `FrontierCalculator`; measured on w15,
  # w16, w17 and scxml state3 and state4).
  module Draw
    # `EntityPosition.RADIUS`: every symbol is 12 across, an expansion
    # node 4 cells of 12 wide; drawn 1.5 wide.
    PORT_R     = 6.0
    PORT_WIDTH = 1.5
    PORT_CELLS =   4
    # An entry or exit point's label wider than this makes its dot node a
    # padded table; the padding rows are at least `PORT_PAD_MIN` wide
    # (`SvekNode.appendLabelHtmlSpecialForPort`).
    PORT_TABLE_OVER = 40
    PORT_PAD_MIN    = 10
    # How far `FrontierCalculator` pushes a frame's side out past a port
    # near its corner (`DELTA`, 3 radii).
    FRONTIER_PUSH = 3 * PORT_R

    # A port's image: its symbol's size, and its label's width.
    def self.port_image(e : Entity, m : Render::TextMeasure) : Image
      w = e.kind.expansion_input? || e.kind.expansion_output? ? 2 * PORT_R * PORT_CELLS : 2 * PORT_R
      Image.new(w, 2 * PORT_R, m.width(e.label, NAME_SIZE))
    end

    # A port's dot node: ranked in its composite's cluster, named by its
    # port `P` if it is an entry or exit point, and then a padded table if
    # its label is wider than 40.
    def self.port_node(e : Entity, img : Image, id : Int32, cluster : Int32?) : Description::Dot::Node
      named = e.kind.entry_point? || e.kind.exit_point?
      label_w = img.name_w.to_i
      pad = named && label_w > PORT_TABLE_OVER ? {label_w - PORT_TABLE_OVER, PORT_PAD_MIN}.max : nil
      pos = e.kind.input? ? Description::Dot::Position::Input : Description::Dot::Position::Output
      Description::Dot::Node.new(id, img.w, img.h, cluster, Description::Dot::Shape::Rect, pos, named, pad)
    end

    # Whether a port's label goes above its symbol: its node's top is above
    # its composite's frame's centre (`EntityImageStateBorder.upPosition`).
    def self.port_up?(at : Point, frame : {Float64, Float64, Float64, Float64}) : Bool
      at[1] < (frame[1] + frame[3]) / 2
    end

    # The label's corner: centred on the symbol, above it or 12 below its
    # top.
    private def self.port_label_at(img : Image, at : Point, up : Bool, m : Render::TextMeasure) : Point
      th = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
      x = at[0] - (img.name_w - 2 * PORT_R) / 2
      {x, up ? at[1] - 2 * PORT_R - th : at[1] + 2 * PORT_R}
    end

    # The label, then the symbol (`EntityPosition.drawSymbol`): a circle
    # for an entry point, with a cross for an exit point; a square for a
    # pin; a strip of 4 cells for an expansion node.
    private def self.draw_port(items : Array(Render::DL::Prim), e : Entity, img : Image, at : Point, up : Bool,
                               m : Render::TextMeasure) : Nil
      lx, ly = port_label_at(img, at, up, m)
      text(items, e.label, lx, ly + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number)
      x, y = at
      stroke = Render::DL::Stroke.new(BORDER, PORT_WIDTH)
      paint = Render::DL::Paint.new(fill: FILL, stroke: stroke)
      line = Render::DL::Paint.new(stroke: stroke)
      case e.kind
      when .entry_point?, .exit_point?
        items << Render::DL::Ellipse.new(x + PORT_R, y + PORT_R, PORT_R, PORT_R, paint)
        if e.kind.exit_point?
          c, r = PORT_R + 0.5, PORT_R - 0.5
          {Math::PI / 4, -Math::PI / 4}.each do |a|
            p1 = {x + c + r * Math.cos(a), y + c + r * Math.sin(a)}
            p2 = {x + c + r * Math.cos(a + Math::PI), y + c + r * Math.sin(a + Math::PI)}
            items << Render::DL::Line.new(p1[0], p1[1], p2[0], p2[1], line)
          end
        end
      when .input_pin?, .output_pin?
        items << Render::DL::Rect.new(x, y, img.w, img.h, paint)
      else
        items << Render::DL::Rect.new(x, y, img.w, img.h, paint)
        (1...PORT_CELLS).each do |k|
          vx = x + k * 2 * PORT_R
          items << Render::DL::Line.new(vx, y, vx, y + img.h, line)
        end
      end
    end

    # A port's extent, as `LimitFinder` takes it: its label as a text, to
    # its width past its start (`drawText`; scxml state3's exitAx, the
    # page's right edge), a circle from its corner to 1 short, a rect from
    # 1 above and left.
    private def self.port_boxes(e : Entity, img : Image, at : Point, up : Bool, m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      lx, ly = port_label_at(img, at, up, m)
      base = ly + m.ascent(NAME_SIZE)
      x, y = at
      symbol = if e.kind.entry_point? || e.kind.exit_point?
                 {x, y, x + img.w - 1, y + img.h - 1}
               else
                 {x - 1, y - 1, x + img.w - 1, y + img.h - 1}
               end
      [{lx, base - m.line_height(NAME_SIZE) + 1.5, lx + img.name_w, base + 1.5}, symbol]
    end

    # What 1.2026.10 draws around ports and this subset does not, refused
    # by name: a transition to the composite itself (`setProjectionCluster`
    # clips it at the redrawn frame), one between two ports of one
    # composite (`hasTwoEntryPointsSameContainer`: `constraint=false`), and
    # a note on a port.
    private def self.check_ports(g : Graph, groups : Array(Entity), links : Array(Description::Link), linked : Set(String)) : Nil
      ported = groups.select { |c| g.entities.any? { |e| e.parent == c.alias && e.kind.port? } }
      ported.each do |c|
        raise Render::Refused.new("a transition to or from a composite state with entry or exit points or pins", c.line_number) if linked.includes?(c.alias)
      end
      kinds = g.entities.to_h { |e| {e.alias, e} }
      links.each do |l|
        a, b = kinds[l.from]?, kinds[l.to]?
        next unless a && b
        if l.tags.includes?(NOTE_TAG) && (a.kind.port? || b.kind.port?)
          raise Render::Refused.new("a note on an entry or exit point or pin", l.line_number)
        end
        if a.kind.port? && b.kind.port? && a.parent == b.parent
          raise Render::Refused.new("a transition between two entry or exit points or pins of one composite state", l.line_number)
        end
      end
    end

    alias Area = {Float64, Float64, Float64, Float64}

    # Every cluster's frame after one `drawU` of the page: each cluster
    # with ports redrawn by `frontier` from the frame it had, in the order
    # the clusters are drawn, a parent before its children
    # (`Cluster.drawU` calls `manageEntryExitPoint` each time it is drawn,
    # from the frame the last call left). `LimitFinder` measures the page
    # after one pass and the page is drawn after a second.
    private def self.port_frames(pl : RunPlan, at : Array(Point), frames : Array(Area)) : Array(Area)
      fs = frames.dup
      pl.clusters.each_with_index do |c, k|
        members = pl.nodes.each_index.select { |i| pl.nodes[i].cluster == c.id }.to_a
        next if members.all? { |i| pl.nodes[i].position.normal? }
        insides = [] of Area
        points = [] of Point
        members.each do |i|
          n = pl.nodes[i]
          x, y = at[i]
          n.position.normal? ? (insides << {x, y, x + n.w, y + n.h}) : (points << {x + n.w / 2, y + n.h / 2})
        end
        pl.clusters.each_with_index { |d, j| insides << fs[j] if d.parent == c.id }
        hd = pl.headers[k]
        min_w = hd.table_w > 0 && hd.table_h > 0 ? hd.table_w + 10.0 : nil
        fs[k] = frontier(fs[k], insides, points, min_w)
      end
      fs
    end

    # The frames and the ports' label sides after the measuring pass and
    # after the drawing pass.
    private def self.port_passes(pl : RunPlan, at : Array(Point), frames : Array(Area))
      measured = port_frames(pl, at, frames)
      drawn = port_frames(pl, at, measured)
      {measured, drawn, port_ups(pl, at, measured), port_ups(pl, at, drawn)}
    end

    # Whether the `k`th cluster has ports, and so its title at 5 under its
    # frame's top (`manageEntryExitPoint`: `xyTitle`).
    private def self.ported?(pl : RunPlan, k : Int32) : Bool
      pl.nodes.any? { |n| n.cluster == pl.clusters[k].id && !n.position.normal? }
    end

    # Whether each port's label goes above it, against its cluster's frame.
    private def self.port_ups(pl : RunPlan, at : Array(Point), frames : Array(Area)) : Hash(String, Bool)
      ups = {} of String => Bool
      pl.ents.each_with_index do |e, i|
        next unless e.kind.port?
        k = pl.clusters.index!(&.id.==(pl.nodes[i].cluster))
        ups[e.alias] = port_up?(at[i], frames[k])
      end
      ups
    end

    # A frame redrawn around its ports (`FrontierCalculator`): the union of
    # its normal members and nested frames, stretched to each port's
    # centre; a side no port lies on goes back to `initial`; a side pushed
    # out 18 when a port on a side across it lies within 18 of it, unless a
    # port sits in that corner; then at least `min_w` wide, centred, not
    # left of `initial`.
    def self.frontier(initial : Area, insides : Array(Area), points : Array(Point), min_w : Float64?) : Area
      core = insides.reduce? { |a, b| {Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.max(a[2], b[2]), Math.max(a[3], b[3])} }
      unless core
        cx, cy = (initial[0] + initial[2]) / 2, (initial[1] + initial[3]) / 2
        core = {cx - 1, cy - 1, cx + 1, cy + 1}
      end
      points.each { |(px, py)| core = {Math.min(core[0], px), Math.min(core[1], py), Math.max(core[2], px), Math.max(core[3], py)} }
      x0, y0, x1, y1 = core
      x0 = initial[0] unless points.any? { |p| p[0] == x0 }
      x1 = initial[2] unless points.any? { |p| p[0] == x1 }
      y0 = initial[1] unless points.any? { |p| p[1] == y0 }
      y1 = initial[3] unless points.any? { |p| p[1] == y1 }
      push = {false, false, false, false}
      points.each do |(px, py)|
        if py == y0 || py == y1
          push = {push[0] || (px - x0).abs < FRONTIER_PUSH, push[1], push[2] || (px - x1).abs < FRONTIER_PUSH, push[3]}
        end
        if px == x0 || px == x1
          push = {push[0], push[1] || (py - y0).abs < FRONTIER_PUSH, push[2], push[3] || (py - y1).abs < FRONTIER_PUSH}
        end
      end
      points.each do |(px, py)|
        push = {push[0], false, push[2], push[3]} if py == y0 && (px == x0 || px == x1)
        push = {push[0], push[1], push[2], false} if py == y1 && (px == x0 || px == x1)
      end
      x1 += FRONTIER_PUSH if push[2]
      x0 -= FRONTIER_PUSH if push[0]
      y1 += FRONTIER_PUSH if push[3]
      y0 -= FRONTIER_PUSH if push[1]
      if min_w && (d = x1 - x0 - min_w) < 0
        nx0, nx1 = x0 + d / 2, x1 - d / 2
        if (err = nx0 - initial[0]) < 0
          nx0 -= err
          nx1 -= err
        end
        x0, x1 = nx0, nx1
      end
      {x0, y0, x1, y1}
    end
  end
end
