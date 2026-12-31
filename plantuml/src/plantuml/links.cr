module PlantUML
  # The order Svek hands its links to dot in (12 S23): each link joins the
  # end of the run of links already placed between the same two ends, in
  # either direction, hidden or not; a link with no such partner goes last.
  # So `a->b`, `c->d`, `b->a` become `a->b`, `b->a`, `c->d`. Applying it to
  # its own result changes nothing.
  def self.svek_order(links : Array(T)) : Array(T) forall T
    ordered = [] of T
    links.each do |l|
      same = ->(o : T) { (o.from == l.from && o.to == l.to) || (o.from == l.to && o.to == l.from) }
      if i = ordered.index { |o| same.call(o) }
        while i < ordered.size && same.call(ordered[i])
          i += 1
        end
        ordered.insert(i, l)
      else
        ordered << l
      end
    end
    ordered
  end

  # The path's end tangent, unit length: from its last control point to its
  # end (the one before, if those two meet).
  def self.tangent(ps : Array({Float64, Float64})) : {Float64, Float64}
    e = ps[-1]
    c = ps[-2][0] == e[0] && ps[-2][1] == e[1] ? ps[-3] : ps[-2]
    vx, vy = e[0] - c[0], e[1] - c[1]
    len = Math.sqrt(vx * vx + vy * vy)
    raise Render::Refused.new("a Graphviz path with no direction at its end") if len == 0
    {vx / len, vy / len}
  end
end
