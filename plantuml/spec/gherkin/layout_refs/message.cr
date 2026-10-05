require "../layout_geometry"

# The message tile's refs on the layout. An arrow is its y, and the x
# span from the shaft's far end to the tip whichever way it points: the
# same extent `OracleGeometry` reads off the drawn line and polygon.
LayoutGeometry.ref("arrow") do |g, r|
  m = g.draw(r.n.not_nil!)
  xs = m.head.map(&.[0]) + [m.shaft[0], m.shaft[1]]
  LayoutGeometry::Box.new(LayoutGeometry::Span.new(xs.min, xs.max), LayoutGeometry::Span.new(m.y, m.y))
end
