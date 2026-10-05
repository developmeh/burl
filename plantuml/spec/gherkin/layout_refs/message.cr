require "../layout_geometry"

# The message tile's refs on the layout. An arrow is its y, and the x
# span from the shaft's far end to the tip whichever way it points: the
# same extent `OracleGeometry` reads off the drawn line and polygon.
LayoutGeometry.ref("arrow") do |g, r|
  m = g.draw(r.n.not_nil!)
  xs = m.head.map(&.[0]) + [m.shaft[0], m.shaft[1]]
  LayoutGeometry::Box.new(LayoutGeometry::Span.new(xs.min, xs.max), LayoutGeometry::Span.new(m.y, m.y))
end

# A message's row: its tile's y span (A2), which the SVG draws nowhere
# and the layout knows exactly. A parallel member's row is its own tile,
# placed on the shared contact line.
LayoutGeometry.ref("message row") do |g, r|
  msg = g.diagram.messages[r.n.not_nil! - 1]? || raise GeometrySteps::Failure.new("no message #{r.n}")
  ctx = g.layout.context
  t = g.layout.all_tiles.find { |u| u.element.same?(msg) && !u.is_a?(PlantUML::Render::ParallelRow) } ||
      raise GeometrySteps::Failure.new("message #{r.n} has no tile")
  top = g.layout.cy(t.top)
  LayoutGeometry::Box.new(nil, LayoutGeometry::Span.new(top, top + t.height(ctx)))
end

# A message's label: the box of its texts, the number included, from the
# first line's top to the last one's bottom (ascent above each baseline,
# descent below). The SVG does not carry the ascent, so only the layout
# reads this ref; `OracleGeometry` leaves it to F2.
LayoutGeometry.ref("label") do |g, r|
  msg = g.diagram.messages[r.n.not_nil! - 1]? || raise GeometrySteps::Failure.new("no message #{r.n}")
  runs = g.layout.messages.find(&.message.same?(msg)).try(&.labels) ||
         g.layout.self_messages.find(&.message.same?(msg)).try(&.labels) ||
         raise GeometrySteps::Failure.new("message #{r.n} is not laid out")
  raise GeometrySteps::Failure.new("message #{r.n} has no label") if runs.empty?
  m = g.layout.context.measure
  LayoutGeometry::Box.new(
    LayoutGeometry::Span.new(runs.min_of(&.x), runs.max_of { |t| t.x + t.width }),
    LayoutGeometry::Span.new(runs.min_of { |t| t.y - m.ascent(t.size) }, runs.max_of { |t| t.y + m.descent(t.size) }))
end
