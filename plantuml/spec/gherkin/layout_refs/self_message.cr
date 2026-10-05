require "../layout_geometry"

# A self-message's refs on the layout: the loop is the box of its three
# legs, the extent `OracleGeometry` reads off the drawn lines (T21).
LayoutGeometry.ref("self-loop") do |g, r|
  msg = g.diagram.messages[r.n.not_nil! - 1]? || raise GeometrySteps::Failure.new("no message #{r.n}")
  m = g.layout.self_messages.find(&.message.same?(msg)) || raise GeometrySteps::Failure.new("message #{r.n} is not a self-message")
  xs = m.legs.flat_map { |l| [l[0], l[2]] }
  ys = m.legs.flat_map { |l| [l[1], l[3]] }
  LayoutGeometry::Box.new(LayoutGeometry::Span.new(xs.min, xs.max), LayoutGeometry::Span.new(ys.min, ys.max))
end
