require "../layout_geometry"

# The row of element n: its tile's y span on the canvas, A2's `top` to
# `top + height` (08 `the row of element <n>`). Any tile kind has one; a
# message's own row has the `message row` ref instead.
LayoutGeometry.ref("row") do |g, r|
  t = g.layout.tile?(r.n.not_nil! - 1) || raise GeometrySteps::Failure.new("element #{r.n} has no tile")
  top = g.layout.cy(t.top)
  GeometrySteps::Box.new(nil, GeometrySteps::Span.new(top, top + t.height(g.layout.context)))
end
