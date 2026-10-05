require "../layout_geometry"

# The activation refs on the layout (plan 318 slice 3). **The bar of X
# at message n** is X's bar whose y span holds where message n meets
# it -- its arrow, or a self-message's return leg (A10) -- and of those
# the innermost, the rightmost: the rule `OracleGeometry` reads off the
# drawn `<rect>`s. **The destroy cross of X** is its 18 by 18 box.
class LayoutGeometry
  def bar_y(n : Int32) : Float64
    msg = @diagram.messages[n - 1]? || raise GeometrySteps::Failure.new("message #{n}: the parser has #{@diagram.messages.size}")
    @layout.self_messages.find(&.message.same?(msg)).try(&.legs[2][1]) || draw(n).y
  end
end

LayoutGeometry.ref("bar") do |g, r|
  y = g.bar_y(r.n.not_nil!)
  bars = PlantUML::Render::ActivationGeometry.bars(g.layout).select do |b|
    b.participant == r.name && b.rect.y <= y + 0.0005 && y <= b.rect.bottom + 0.0005
  end
  bars.max_by?(&.rect.x).try { |b| LayoutGeometry.rect(b.rect) }
end

LayoutGeometry.ref("cross") do |g, r|
  h = PlantUML::Render::ActivationGeometry::CROSS_HALF
  crosses = PlantUML::Render::ActivationGeometry.crosses(g.layout).select(&.participant.==(r.name))
  raise GeometrySteps::Failure.new("#{crosses.size} destroy crosses on #{r.name.inspect}") if crosses.size > 1
  crosses.first?.try do |c|
    LayoutGeometry::Box.new(LayoutGeometry::Span.new(c.x - h, c.x + h), LayoutGeometry::Span.new(c.y - h, c.y + h))
  end
end
