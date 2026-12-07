module PlantUML::Description
  # A composite component's ports (12 S43), as 1.2026.10 lays them out and
  # draws them (read at a00edda: `ClusterDotString.hasPort`,
  # `Cluster.manageEntryExitPoint`, `FrontierCalculator`, `EntityImagePort`).
  module Draw
    # `EntityImagePort`: a 12 x 12 rect, drawn 1.5 wide; its name 14pt.
    PORT_SIZE   = 12.0
    PORT_STROKE =  1.5
    PORT_FILL   = "#F1F1F1"
    PORT_NAME   = 14.0
    # A port's name wider than this makes its dot node a padded table, its
    # padding rows at least `PORT_PAD_MIN` wide (`SvekNode.appendLabelHtmlSpecialForPort`,
    # as a state's entry point's; plan 1355 S9).
    PORT_TABLE_OVER = 40
    PORT_PAD_MIN    = 10

    # A port's dot node: ranked first (`port`, `portin`) or last (`portout`)
    # in its composite's cluster, and named by its port `P`.
    def self.port_node(e : Entity, id : Int32, cluster : Int32, m : Render::TextMeasure) : Dot::Node
      w = m.width(e.label, PORT_NAME).to_i
      pad = w > PORT_TABLE_OVER ? {w - PORT_TABLE_OVER, PORT_PAD_MIN}.max : nil
      pos = e.shape == "portout" ? Dot::Position::Output : Dot::Position::Input
      Dot::Node.new(id, PORT_SIZE, PORT_SIZE, cluster, Dot::Shape::Rect, pos, true, pad)
    end

    # A composite's number among the elements and composites, in the order
    # they were declared, from 1: its title's point is `zaent<uid>`.
    def self.uid(g : Graph, grp : Group) : Int32
      1 + g.entities.count(&.line_number.<(grp.line_number)) + g.groups.count(&.line_number.<(grp.line_number))
    end

    # What 1.2026.10 draws round ports and this path does not, refused by
    # name (12 S43), as the state path refuses them (plan 1355 S9): a link
    # between two ports of one composite. A link to a composite itself is
    # refused at the link, as any link to a composite is (S35).
    def self.check_ports(g : Graph) : Nil
      ports = g.entities.select(&.port?).to_h { |e| {e.alias, e} }
      return if ports.empty?
      g.links.each do |l|
        a, b = ports[l.from]?, ports[l.to]?
        if a && b && a.group == b.group
          raise Render::Refused.new("a link between two ports of one composite component", l.line_number)
        end
      end
    end

    alias Frame = {Float64, Float64, Float64, Float64}

    # Each frame, as top-left, width and height (`Frontier.frames`): a
    # composite with ports redrawn round them, every other frame dot's own.
    # 1.2026.10 frames a composite once to measure the page and again to
    # draw it, from the measured frame; where the two differ, its page
    # reaches past both (probes u1 to u9, unmeasured), and it is
    # refused by name (12 S43).
    def self.port_frames(g : Graph, pl : Plan, at : Array(Point), frames : Array(Frame)) : Array(Frame)
      return frames unless pl.clusters.any?(&.ported)
      areas = frames.map { |(x, y, w, h)| {x, y, x + w, y + h} }
      min_ws = pl.titles.map { |t| t.table_w > 0 && t.table_h > 0 ? t.table_w + 10.0 : nil }
      measured = Frontier.frames(pl.nodes, pl.clusters, at, areas, min_ws)
      drawn = Frontier.frames(pl.nodes, pl.clusters, at, measured, min_ws)
      frames.map_with_index do |f, k|
        next f unless pl.clusters[k].ported
        raise Render::Refused.new("a composite component whose ports' frame does not settle", g.groups[k].line_number) unless measured[k] == drawn[k]
        x0, y0, x1, y1 = measured[k]
        {x0, y0, x1 - x0, y1 - y0}
      end
    end

    # Whether a port's name goes above it: its top is above its composite's
    # frame's centre (`EntityImagePort.upPosition`).
    private def self.port_up?(at : Point, frame : Frame) : Bool
      at[1] < (frame[1] + frame[1] + frame[3]) / 2
    end

    # A port's name, centred on it, ending 12 above its top or starting 12
    # below it (`EntityImagePort.drawU`).
    private def self.port_name(e : Entity, at : Point, frame : Frame, m : Render::TextMeasure) : Render::TextRun
      w = m.width(e.label, PORT_NAME)
      th = m.ascent(PORT_NAME) + m.descent(PORT_NAME)
      top = port_up?(at, frame) ? at[1] - PORT_SIZE - th : at[1] + PORT_SIZE
      Render::TextRun.new(e.label, at[0] - (w - PORT_SIZE) / 2, top + m.ascent(PORT_NAME), w, PORT_NAME)
    end

    # Each port's name, as `LimitFinder` takes a text: to its width past its
    # start. Its rect is an entity's (`plain_extent`).
    def self.port_label_boxes(g : Graph, pl : Plan, at : Array(Point), frames : Array(Frame),
                              m : Render::TextMeasure) : Array(Frame)
      g.entities.each_with_index.select { |(e, _)| e.port? }.map do |(e, i)|
        t = port_name(e, at[i], frames[g.groups.index!(&.alias.==(e.group))], m)
        {t.x, t.y - m.line_height(PORT_NAME) + 1.5, t.x + t.width, t.y + 1.5}
      end.to_a
    end

    # A port, among the entities in source order: its name, then a 12 x 12
    # rect at dot's node corner (12 S43).
    def self.port(items : Array(Render::DL::Prim), e : Entity, at : Point, frame : Frame,
                  move : Proc(Point, Point), m : Render::TextMeasure) : Nil
      paint = Render::DL::Paint.new(fill: PORT_FILL, stroke: Render::DL::Stroke.new("#181818", PORT_STROKE))
      t = port_name(e, at, frame, m)
      x, y = move.call({t.x, t.y})
      Render::Draw.text(items, t.copy_with(x: x, y: y), fill: "#000000")
      px, py = move.call(at)
      items << Render::DL::Rect.new(px, py, PORT_SIZE, PORT_SIZE, paint)
    end
  end
end
