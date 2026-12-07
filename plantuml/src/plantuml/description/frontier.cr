module PlantUML::Description
  # A cluster's frame redrawn around its ports (`Cluster.manageEntryExitPoint`,
  # `FrontierCalculator`, read at a00edda): a state composite's entry and exit
  # points (plan 1355 S9) and a composite component's ports (12 S42). Shared by
  # both paths, lifted from the state path (P1d).
  module Frontier
    alias Area = {Float64, Float64, Float64, Float64}
    alias Point = {Float64, Float64}

    # How far a side is pushed out past a port near its corner (`DELTA`).
    PUSH = 18.0

    # Every cluster's frame after one `drawU` of the page: each cluster with
    # ports redrawn by `suggested` from the frame it had, in the order the
    # clusters are drawn, a parent before its children (`Cluster.drawU` calls
    # `manageEntryExitPoint` each time it is drawn, from the frame the last
    # call left). `at` is each node's corner, parallel to `nodes`; `min_ws`
    # each cluster's least width, its title's plus 10, parallel to `clusters`.
    def self.frames(nodes : Array(Dot::Node), clusters : Array(Dot::Cluster), at : Array(Point),
                    frames : Array(Area), min_ws : Array(Float64?)) : Array(Area)
      fs = frames.dup
      clusters.each_with_index do |c, k|
        members = nodes.each_index.select { |i| nodes[i].cluster == c.id }.to_a
        next if members.all? { |i| nodes[i].position.normal? }
        insides = [] of Area
        points = [] of Point
        members.each do |i|
          n = nodes[i]
          x, y = at[i]
          n.position.normal? ? (insides << {x, y, x + n.w, y + n.h}) : (points << {x + n.w / 2, y + n.h / 2})
        end
        clusters.each_with_index { |d, j| insides << fs[j] if d.parent == c.id }
        fs[k] = suggested(fs[k], insides, points, min_ws[k])
      end
      fs
    end

    # `FrontierCalculator`: the union of a frame's normal members and nested
    # frames, stretched to each port's centre; a side no port lies on goes
    # back to `initial`; a side pushed out 18 when a port on a side across it
    # lies within 18 of it, unless a port sits in that corner; then at least
    # `min_w` wide, centred, not left of `initial`.
    def self.suggested(initial : Area, insides : Array(Area), points : Array(Point), min_w : Float64?) : Area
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
          push = {push[0] || (px - x0).abs < PUSH, push[1], push[2] || (px - x1).abs < PUSH, push[3]}
        end
        if px == x0 || px == x1
          push = {push[0], push[1] || (py - y0).abs < PUSH, push[2], push[3] || (py - y1).abs < PUSH}
        end
      end
      points.each do |(px, py)|
        push = {push[0], false, push[2], push[3]} if py == y0 && (px == x0 || px == x1)
        push = {push[0], push[1], push[2], false} if py == y1 && (px == x0 || px == x1)
      end
      x1 += PUSH if push[2]
      x0 -= PUSH if push[0]
      y1 += PUSH if push[3]
      y0 -= PUSH if push[1]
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
