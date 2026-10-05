require "../layout_geometry"

# A group's refs (README.md, the 08 refs): its frame and its tab as
# drawn, and an else's dashed line, frame-wide at its y. `OracleGeometry`
# reads the frame off the `fill="none"` 1.5 rect.
module GroupRefs
  def self.group(g : LayoutGeometry, n : Int32) : PlantUML::Render::GroupTile
    t = g.layout.tile?(n - 1)
    raise GeometrySteps::Failure.new("element #{n} is not a laid-out group") unless t.is_a?(PlantUML::Render::GroupTile)
    t
  end
end

LayoutGeometry.ref("frame") do |g, r|
  LayoutGeometry.rect(GroupRefs.group(g, r.n.not_nil!).drawn(g.layout).frame)
end

LayoutGeometry.ref("tab") do |g, r|
  LayoutGeometry.rect(GroupRefs.group(g, r.n.not_nil!).drawn(g.layout).tab)
end

LayoutGeometry.ref("else line") do |g, r|
  t = g.layout.tile?(r.n.not_nil! - 1)
  raise GeometrySteps::Failure.new("element #{r.n} is not a laid-out else") unless t.is_a?(PlantUML::Render::ElseTile)
  owner = g.layout.groups.find { |gt, _| gt.children.includes?(t) } || raise GeometrySteps::Failure.new("the else at element #{r.n} is in no group")
  _, d = owner
  y, _ = d.elses[owner[0].children.select(PlantUML::Render::ElseTile).index(t).not_nil!]
  GeometrySteps::Box.new(GeometrySteps::Span.new(d.frame.x, d.frame.right), GeometrySteps::Span.new(y, y))
end
