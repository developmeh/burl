require "../layout_geometry"

# A divider's ref: the line's y, and the x span it is drawn across,
# border to border (README.md: "the divider at element <n>").
LayoutGeometry.ref("divider") do |g, r|
  t = g.layout.tile?(r.n.not_nil! - 1)
  raise GeometrySteps::Failure.new("element #{r.n} is not a laid-out divider") unless t.is_a?(PlantUML::Render::DividerTile)
  lo, hi, y = t.drawn(g.layout)
  GeometrySteps::Box.new(GeometrySteps::Span.new(lo, hi), GeometrySteps::Span.new(y, y))
end
