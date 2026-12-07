module PlantUML::ClassDiagram
  # A declaration's own colours (formal-spec 14 S34; plan 2216 C8c): `#back`, then `;`-
  # separated `back:c`, `line:c`, `line.bold`, `line.dashed`, `line.dotted`,
  # `line.STYLE:c` and `text:c`, or `#back ##[STYLE]line` (`ColorParser`, a00eddaf;
  # c8c-w66, w67, w68). `style` is `:bold` (2 wide), `:dashed` (1, 7,7), `:dotted` (1,
  # 1,3) or nil (the border's own 0.5).
  record ClassPaint, back : String? = nil, line : String? = nil, style : Symbol? = nil, text : String? = nil do
    # The border's stroke, `colour` and `width` the class's own otherwise.
    def stroke(colour : String, width : Float64) : Render::DL::Stroke
      c = line || colour
      case style
      when :bold   then Render::DL::Stroke.new(c, 2.0)
      when :dashed then Render::DL::Stroke.new(c, 1.0, [7.0, 7.0])
      when :dotted then Render::DL::Stroke.new(c, 1.0, [1.0, 3.0])
      else              Render::DL::Stroke.new(c, width)
      end
    end
  end

  class Parser
    # A colour after a declaration's name (and before its `{`): `#...`, and `##...`.
    DECL_COLOUR = /#{ClassDiagram::WS}+(?<c>#[^\s{]+(?:#{ClassDiagram::WS}+##\S+)?)(?<rest>#{ClassDiagram::WS}*\{?#{ClassDiagram::WS}*)\z/

    # The declaration with its colour taken off, and the colour read; nil when the line
    # has none. A colour this does not draw is refused by name.
    private def decl_colour(text : String, raw : String, number : Int32) : {String, ClassPaint?}?
      return nil unless text =~ /\A(?:[-#+~])?#{ClassDiagram::WS}*(?:#{KINDS})#{ClassDiagram::WS}/i
      m = DECL_COLOUR.match(text) || return nil
      plain = text[0, m.begin(0)] + m["rest"]
      return nil unless DECLARE.matches?(plain)
      {plain, class_paint(m["c"], raw, number)}
    end

    private def class_paint(spec : String, raw : String, number : Int32) : ClassPaint?
      main, _, second = spec.partition(/#{ClassDiagram::WS}+##/)
      p = ClassPaint.new
      main.lchop('#').split(';').each_with_index do |part, i|
        part = part.strip
        if (m = /\A(back|line|text|line\.(bold|dashed|dotted))(?::(.+))?\z/i.match(part)) && (i > 0 || m[3]? || m[2]?)
          if s = m[2]?
            p = p.copy_with(style: s.downcase == "bold" ? :bold : s.downcase == "dashed" ? :dashed : :dotted)
          end
          if c = m[3]?
            colour = paint_colour(c, raw, number) || return nil
            p = case m[1].downcase.split('.').first
                when "back" then p.copy_with(back: colour)
                when "text" then p.copy_with(text: colour)
                else             p.copy_with(line: colour)
                end
          end
        elsif i == 0 && !part.includes?(':')
          p = p.copy_with(back: paint_colour(part, raw, number) || return nil)
        else
          return gap(number, raw, "a class colour #{part}")
        end
      end
      unless second.empty?
        m = /\A(?:\[(bold|dashed|dotted)\])?(.+)\z/i.match(second) || return gap(number, raw, "a class line colour ###{second}")
        m[1]?.try { |s| p = p.copy_with(style: s.downcase == "bold" ? :bold : s.downcase == "dashed" ? :dashed : :dotted) }
        p = p.copy_with(line: paint_colour(m[2], raw, number) || return nil)
      end
      p
    end

    # One colour; a gradient (`a|b`, `a/b`, `a-b`, `a\b`) is refused by name, unmeasured.
    private def paint_colour(c : String, raw : String, number : Int32) : String?
      c = c.lchop('#')
      return gap(number, raw, "a gradient #{c}") if c =~ /[|\/\\]/ || (c.includes?('-') && !Render::Colour.parse?(c))
      Render::Colour.parse?(c) || Render::Colour.parse?("#" + c) || gap(number, raw, "a class colour #{c}")
    end
  end
end
