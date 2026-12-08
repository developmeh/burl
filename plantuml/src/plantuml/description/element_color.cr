module PlantUML::Description
  # An actor's or a use case's own color (12 G10's `element-color`, S53,
  # S54): `#back`, then `;`-separated parts, each `line:c`, `text:c`, or
  # one line style, `line.bold`, `line.dashed` or `line.dotted`. Any other
  # part, or two line styles, is unmeasured and refused by name.
  module ElementColor
    # The line styles' widths and dashes (12 S53; use-case-diagram-26).
    STYLES = {
      "line.bold"   => {2.0, nil},
      "line.dashed" => {1.0, [7.0, 7.0]},
      "line.dotted" => {1.0, [1.0, 3.0]},
    }

    # `base` painted with `color`, or `base` when there is none.
    def self.paint(color : String?, base : Style::Paint, at : Int32) : Style::Paint
      return base unless color
      back, *parts = color.lchop('#').split(';')
      p = base.copy_with(fill: Render::Colour.parse(back, "an element color", at))
      styled = false
      parts.each do |part|
        if style = STYLES[part.downcase]?
          raise Render::Refused.new("an element color with two line styles", at) if styled
          styled = true
          p = p.copy_with(width: style[0], dash: style[1])
          next
        end
        case part
        when /\Aline:(.+)\z/i then p = p.copy_with(border: Render::Colour.parse($1, "an element line color", at))
        when /\Atext:(.+)\z/i then p = p.copy_with(font: Render::Colour.parse($1, "an element text color", at))
        else                       raise Render::Refused.new("an element color part #{part}", at)
        end
      end
      p
    end
  end
end
