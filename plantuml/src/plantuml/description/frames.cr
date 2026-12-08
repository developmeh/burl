module PlantUML::Description
  module Draw
    # Every group's frame and title, in color-id order (12 S13, S25): its
    # rectangle, its stereotype lines when C4 draws them, its label's lines,
    # and a node's property table. Kept apart from `draw.cr`, which is at the
    # arch limit of 500 non-comment lines.
    private def self.draw_frames(items : Array(Render::DL::Prim), g : Graph, pl : Plan,
                                 frames : Array({Float64, Float64, Float64, Float64}), move : Proc(Point, Point)) : Nil
      pl.order.each do |(kind, i)|
        next unless kind == :group
        grp = g.groups[i]
        fx, fy = move.call({frames[i][0], frames[i][1]})
        if shape = grp.body_shape
          next shape_body(items, pl, i, shape, fx, fy, frames[i][2], frames[i][3])
        end
        next package(items, pl, i, fx, fy, frames[i][2], frames[i][3]) if grp.package?
        next composite(items, pl, i, fx, fy, frames[i][2], frames[i][3], grp.node_body?) if grp.composite?
        gp = pl.style.boundary(grp.stereotypes)
        items << Render::DL::Rect.new(fx, fy, frames[i][2], frames[i][3],
          Render::DL::Paint.new(fill: gp.fill, stroke: Render::DL::Stroke.new(gp.border, gp.width, gp.dash)), gp.corner, gp.corner)
        # A node's stereotype is drawn above its label (12 S25); a
        # boundary's, in C4's transparent, is not.
        if sf = gp.stereo_font
          pl.titles[i].stereo_runs(fx, fy, frames[i][2]).each { |t| Render::Draw.text(items, t, fill: sf) }
        end
        pl.titles[i].runs(fx, fy, frames[i][2]).each { |t| Render::Draw.text(items, t, fill: gp.font) }
        # A node's property table: its texts, then its rules, in the title's
        # color, 1 wide (12 S27).
        pl.titles[i].table_drawn(fx, fy, frames[i][2]).each do |t|
          if t.is_a?(Render::LabelRule)
            items << Render::DL::Line.new(t.x1, t.y1, t.x2, t.y2, Render::DL::Paint.new(stroke: Render::DL::Stroke.new(gp.font, 1.0)))
          else
            Render::Draw.text(items, t, fill: gp.font)
          end
        end
      end
    end
  end
end
