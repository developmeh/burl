require "../layout_geometry"

# A note's ref is its drawn outline, not its padded tile (README.md, the
# 08 refs): the same box `OracleGeometry` reads off the `#FEFFDD` shape.
LayoutGeometry.ref("note") do |g, r|
  t = g.layout.tile?(r.n.not_nil! - 1)
  raise GeometrySteps::Failure.new("element #{r.n} is not a laid-out note") unless t.is_a?(PlantUML::Render::NoteTile)
  LayoutGeometry.rect(t.drawn(g.layout).ink)
end
