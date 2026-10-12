# How a ref is painted on the layout's side (F2; plan 318 slice 8): the
# paint the shard resolves for that ref's element from the diagram's
# skinparams (`PlantUML::Render::Skin`), with the defaults the emitter
# draws (T1 and 07's cosmetic rows, measured on the oracle 2026-10-11).
#
# **This reads the resolver, not a drawing**: the paint the layout's
# `Paints` decides for a ref's role, which is what the drawers hand the
# display list. F1 (the shard's SVG through `OracleGeometry`) answers
# what was drawn; this answers what was decided, ref by ref.
class LayoutGeometry
  alias Paint = GeometrySteps::Paint
  alias Skin = PlantUML::Render::Skin

  # The skin the layout's own paints were built from (`Layout#paints`).
  def skin : Skin
    @layout.paints.skin
  end

  # The canvas's background as the oracle writes it: absent for
  # `transparent`, else the colour (white by default).
  def background : String?
    c = skin.colour("document", Skin::FILL) || skin.mono("#FFFFFF")
    c == PlantUML::Render::Colour::NONE ? nil : c
  end

  def paint(ref : GeometrySteps::Ref) : Paint
    raise GeometrySteps::Unrecoverable.new("#{ref.text}: paint is read off a base ref, not an edge") if ref.inner
    box!(ref) # the ref must be laid out before its paint means anything
    s = skin
    case ref.kind
    when "head", "footbox"
      p = column(ref.name.not_nil!).participant
      k = p.kind.to_s.downcase
      round = (k.in?("participant", "collections") ? s.number(k, Skin::ROUND, p.stereotype) : nil)
      Paint.new(fill: s.colour!(k, Skin::FILL, p.stereotype), stroke: s.colour!(k, Skin::LINE, p.stereotype),
        width: s.number(k, Skin::THICKNESS, p.stereotype), dash: dash(s.dash(k, p.stereotype)),
        radius: round.try { |r| r / 2 }, text_fill: s.colour!(k, Skin::FONT, p.stereotype), underline: s.underline?,
        stereotype_fill: PlantUML::Render::Heads.stereotype_lines(p, @diagram.hides.stereotype?).empty? ? nil : s.colour!(k, Skin::STEREO_FONT, p.stereotype))
    when "lifeline"
      Paint.new(stroke: s.colour!("lifeline", Skin::LINE), width: 0.5, dash: "5,5")
    when "row"
      Paint.new(stroke: s.colour!("delay", Skin::LINE), width: 0.5, dash: "1,4")
    when "arrow"
      d = draw(ref.n.not_nil!)
      style = dash(s.dash("arrow")) || (d.dotted? ? "2,2" : nil)
      Paint.new(fill: s.colour!("arrow", Skin::LINE), stroke: s.colour!("arrow", Skin::LINE),
        width: s.number("arrow", Skin::THICKNESS), dash: style, text_fill: s.colour!("arrow", Skin::FONT))
    when "self-loop"
      Paint.new(stroke: s.colour!("arrow", Skin::LINE), width: s.number("arrow", Skin::THICKNESS),
        text_fill: s.colour!("arrow", Skin::FONT))
    when "label"
      Paint.new(text_fill: s.colour!("arrow", Skin::FONT))
    when "bar"
      Paint.new(fill: s.colour!("activation", Skin::FILL), stroke: s.colour!("activation", Skin::LINE), width: 1.0)
    when "cross"
      Paint.new(stroke: s.colour!("cross", Skin::LINE), width: 2.0)
    when "note"
      el = @diagram.elements[ref.n.not_nil! - 1]
      raise GeometrySteps::Failure.new("element #{ref.n} is not a note") unless el.is_a?(PlantUML::Note)
      k = {PlantUML::NoteShape::Folded => "note", PlantUML::NoteShape::Hexagon => "hnote", PlantUML::NoteShape::Rectangle => "rnote"}[el.shape]
      inline = PlantUML::Render::NoteTile.colour(el)
      Paint.new(fill: inline ? s.mono(inline) : s.colour!(k, Skin::FILL), stroke: s.colour!(k, Skin::LINE), width: s.number(k, Skin::THICKNESS),
        dash: dash(s.dash(k)), text_fill: s.colour!(k, Skin::FONT))
    when "frame"
      Paint.new(fill: s.colour("groupbody", Skin::FILL) || "none", stroke: s.colour!("group", Skin::LINE),
        width: s.number("group", Skin::THICKNESS))
    else
      raise GeometrySteps::Unrecoverable.new("#{ref.text}: no paint rule on the layout")
    end
  end

  private def dash(d : {Float64, Float64}?) : String?
    d.try { |a, b| "#{PlantUML::Render::Svg.num(a)},#{PlantUML::Render::Svg.num(b)}" }
  end
end
