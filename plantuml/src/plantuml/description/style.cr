module PlantUML::Description
  # What the description subset paints, read from the skinparams C4 writes
  # (formal-spec 12 S6). Every key C4_Context writes is known (`KNOWN`).
  # The ones that reach a drawn element are read, and a value this does
  # not draw is refused by name. A key outside `KNOWN` is refused too,
  # rather than drawn as if absent.
  class Style
    ELEMENTS = %w(actor database queue participant person sequencebox package rectangle)
    PROPS    = %w(backgroundcolor bordercolor borderstyle fontcolor stereotypefontcolor stereotypefontsize
      roundcorner diagonalcorner fontstyle style borderthickness)
    ROOT = %w(arrowcolor arrowfontcolor arrowfontsize defaulttextalignment legendbackgroundcolor legendbordercolor
      legendfontcolor maxmessagesize wrapwidth)
    # `arrowthickness` only under a tag: C4's `AddRelTag($lineThickness=…)`
    # writes `arrow<<t>> { thickness N }` (12 S19).
    KNOWN = /\A(?:(?:(?:#{ELEMENTS.join('|')})(?:#{PROPS.join('|')})|#{ROOT.join('|')})(?:<<[^<>]*>>)?|arrowthickness<<[^<>]*>>)\z/

    # A rectangle's border width, which C4 does not set: 1.2026.8's
    # default for a description rectangle (12 T1).
    BORDER = 0.5

    getter stereotype_size : Float64
    getter wrap_width : Float64
    getter arrow : String
    getter arrow_font : String
    getter arrow_size : Float64

    def initialize(@d : Diagram)
      skinparams.each do |el|
        raise Render::Refused.new("skinparam #{el.key} in a description diagram", el.line_number) unless KNOWN.matches?(el.normalized_key)
        # `<<&>>` alone qualifies every stereotype to 1.2026.8, the untagged
        # ones too (burl-support's a6, a8; `Parser::WILDCARD`).
        if el.normalized_key =~ /<<\s*&\s*>>\z/
          raise Render::Refused.new("skinparam #{el.key}, whose <<&>> 1.2026.8 reads as every stereotype", el.line_number)
        end
      end
      if (a = last("defaulttextalignment")) && a.value.strip.downcase != "center"
        raise Render::Refused.new("skinparam defaultTextAlignment #{a.value.strip} in a description diagram", a.line_number)
      end
      ww = last("wrapwidth") || raise Render::Refused.new("a description diagram with no wrapWidth")
      @wrap_width = number(ww)
      @stereotype_size = number(last("rectanglestereotypefontsize") || raise Render::Refused.new("a description diagram with no rectangle StereotypeFontSize"))
      # A person's stereotype line is measured at the rectangle's size, which
      # C4 writes equal (12 each).
      {"personstereotypefontsize", "actorstereotypefontsize"}.each do |k|
        if (p = last(k)) && number(p) != @stereotype_size
          raise Render::Refused.new("skinparam #{p.key} #{p.value.strip}, not the rectangle's", p.line_number)
        end
      end
      @arrow = colour("arrowcolor")
      @arrow_font = colour("arrowfontcolor")
      @arrow_size = number(last("arrowfontsize") || raise Render::Refused.new("a description diagram with no arrow FontSize"))
    end

    private def skinparams : Array(Skinparam)
      @d.elements.compact_map(&.as?(Skinparam))
    end

    # The last write of `key`, unqualified, or qualified by `stereo`
    # (normalized as `Render::Skin.labels` does), the qualified one first.
    def last(key : String, stereo : String? = nil) : Skinparam?
      ps = skinparams
      if stereo
        label = Render::Skin.labels(stereo).first
        ps.reverse_each { |el| return el if el.normalized_key == "#{key}<<#{label}>>" }
      end
      ps.reverse_each { |el| return el if el.normalized_key == key }
      nil
    end

    private def number(el : Skinparam) : Float64
      n = el.value.strip.to_f?
      raise Render::Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number) unless n && n > 0
      n
    end

    private def colour(key : String, stereo : String? = nil) : String
      el = last(key, stereo) || raise Render::Refused.new("a description diagram with no skinparam #{key}#{stereo ? "<<#{stereo}>>" : ""}")
      Render::Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
    end

    # A description rectangle's corner radius when no `RoundCorner` reaches
    # it: 1.2026.8 draws `rx="2.5" ry="2.5"` (12 T6, `rect-default-corner`).
    # C4 writes `RoundCorner 0` for each kind it styles, which draws square.
    DEFAULT_CORNER = 2.5

    # A rectangle's paints under its stereotype: fill, border, its label's
    # color, its stereotype line's, and its corner radius (nil for square).
    # A `RoundCorner` other than 0, a diagonal corner, a border style or a
    # font style is not drawn.
    # `element` is the entity's shape, whose skinparams C4 writes as it
    # writes a rectangle's (`database<<container>>`, `queue<<system>>`).
    def rectangle(stereo : String, at : Int32, element : String = "rectangle") : {String, String, String, String, Float64?}
      p = paint([stereo], element)
      if p.diagonal || p.dash || p.width != BORDER
        raise Render::Refused.new("a diagonal corner, a border style or a border thickness on a drawn #{element}", at)
      end
      {p.fill, p.border, p.font, p.stereo_font, p.corner}
    end

    # An element's paints (12 S6, S19): `fill`, `border`, its label's
    # `font`, its stereotype lines' `stereo_font`, its `corner` radius (nil
    # for square), its `diagonal` cut (an octagon, C4's `EightSidedShape`),
    # its border's `dash` and `width`.
    record Paint, fill : String, border : String, font : String, stereo_font : String, corner : Float64?,
      diagonal : Float64?, dash : Array(Float64)?, width : Float64

    # The paints of an element whose stereotypes are `stereos`, the tags
    # `$tags` writes and then the kind. Each key is the last write qualified
    # by any of them, else the unqualified one (`Style#first`): with x's tag
    # written before y's, `<<x>><<y>>` and `<<y>><<x>>` both take y's fill,
    # and the kind's border when no tag sets one (1.2026.10, plan 1354 M8,
    # 2026-11-17). `RoundCorner N` draws corners of
    # radius N / 2, `DiagonalCorner N` cuts each corner N along both sides,
    # and `BorderStyle dashed` dashes the border 7,7. A diagonal and a round
    # corner together, a diagonal on a database or a queue, any other border
    # style, and a font style are not drawn.
    def paint(stereos : Array(String), element : String = "rectangle") : Paint
      round = first("#{element}roundcorner", stereos).try { |el| corner_size(el) }
      diagonal = first("#{element}diagonalcorner", stereos).try { |el| corner_size(el) }
      if diagonal && diagonal > 0 && round && round > 0
        raise Render::Refused.new("a round and a diagonal corner on one #{element}")
      end
      if diagonal && diagonal > 0 && element != "rectangle"
        raise Render::Refused.new("skinparam #{element}DiagonalCorner on a drawn #{element}")
      end
      corner = round.nil? ? DEFAULT_CORNER : (round > 0 ? round / 2 : nil)
      first("#{element}fontstyle", stereos).try do |el|
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a drawn #{element}", el.line_number) unless plain_value?(el)
      end
      # A stereotype's own StereotypeFontSize: 1.2026.8 draws the lines at it
      # and grows the box (burl-support's s1, s2), and this measures every
      # element's at the one size. Refused unless it is that size.
      if (sfs = first("#{element}stereotypefontsize", stereos)) && Style.qualifier(sfs, "#{element}stereotypefontsize") &&
         number(sfs) != @stereotype_size
        raise Render::Refused.new("skinparam #{sfs.key} #{sfs.value.strip} on a drawn #{element}", sfs.line_number)
      end
      dash = nil
      if el = first("#{element}borderstyle", stereos)
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a drawn #{element}", el.line_number) unless el.value.strip.downcase == "dashed"
        dash = DASHED
      end
      width = first("#{element}borderthickness", stereos).try { |thick| number(thick) } || BORDER
      late_font_colour(element, stereos)
      Paint.new(first_colour("#{element}backgroundcolor", stereos), first_colour("#{element}bordercolor", stereos),
        first_colour("#{element}fontcolor", stereos), first_colour("#{element}stereotypefontcolor", stereos),
        corner, diagonal.try { |d| d > 0 ? d : nil }, dash, width)
    end

    # A qualified FontColor written after the StereotypeFontColor that draws
    # the stereotype lines, in another colour: 1.2026.8 then draws the lines
    # in the FontColor (burl-support-3's q01, q02 on master; q06 with a tag).
    # With the StereotypeFontColor written last (q04), or an unqualified
    # FontColor (q05), it does not, and this draws both. How the two
    # combine across different stereotypes is unmeasured, so the case is
    # refused rather than drawn. C4 writes both keys in one block with the
    # same colour, which this leaves alone.
    private def late_font_colour(element : String, stereos : Array(String)) : Nil
      fc = first("#{element}fontcolor", stereos) || return
      sfc = first("#{element}stereotypefontcolor", stereos) || return
      return unless Style.qualifier(fc, "#{element}fontcolor")
      ps = skinparams
      return unless (ps.index(&.same?(fc)) || -1) > (ps.index(&.same?(sfc)) || -1)
      return if Render::Colour.parse(fc.value, "skinparam #{fc.key}", fc.line_number) ==
                  Render::Colour.parse(sfc.value, "skinparam #{sfc.key}", sfc.line_number)
      raise Render::Refused.new("skinparam #{fc.key} #{fc.value.strip} after the stereotype's StereotypeFontColor, " \
                                "which 1.2026.8 then draws the stereotype in", fc.line_number)
    end

    # A link's paints under its tags (12 S19): its path's and head's
    # colour, its label's colour, its path's dash, and the width of both
    # its path and its head. `arrow<<t>>Color` is read as a sequence
    # message's tag is (`Render::ArrowTag`, 07 T146), each part from the
    # last key, over all its tags, that sets it. Unlike a sequence message's head, which stays
    # 1 wide (07 T146), a description link's head takes `line.bold`'s 2
    # and `thickness`'s N, as its path does (r-bold, r-thick, 2026-11-08):
    # the two diagrams draw a tagged arrow differently, and neither is the
    # other's bug. `line.bold` and a `thickness` together are unmeasured.
    record LinkPaint, colour : String, text : String, dash : Array(Float64)?, width : Float64

    def link(l : Link) : LinkPaint
      # A tag with a `&` matches no key (`first`).
      tags = l.tags.reject(&.includes?('&'))
      return LinkPaint.new(@arrow, @arrow_font, nil, 1.0) if tags.empty?
      tag = Render::ArrowTag.for(@d, tags.map { |t| "<<#{t}>>" }.join, @d.elements.size)
      thick = first("arrowthickness", tags).try { |el| el.normalized_key == "arrowthickness" ? nil : number(el) }
      bold = tag.try(&.bold) || false
      raise Render::Refused.new("a link's tag with both line.bold and a thickness", l.line_number) if bold && thick
      LinkPaint.new(tag.try(&.colour) || @arrow, tag.try(&.text) || @arrow_font, tag.try(&.dash),
        bold ? 2.0 : (thick || 1.0))
    end

    # Whether `FontStyle normal` reaches an element or a group whose
    # stereotypes are `stereos`, as C4 writes it for `rectangle<<node>>`
    # (12 S25). 1.2026.8 then draws the stereotype lines upright, where they
    # are otherwise italic, and a group's title lines regular, where they are
    # otherwise bold; a heading stays bold (k1 to k3, 2026-11-08: with
    # `FontStyle italic`, every line is italic). Any other value is refused
    # where it is read.
    def plain?(stereos : Array(String), element : String = "rectangle") : Bool
      first("#{element}fontstyle", stereos).try { |el| plain_value?(el) } || false
    end

    private def plain_value?(el : Skinparam) : Bool
      el.value.strip.downcase == "normal"
    end

    private def corner_size(el : Skinparam) : Float64
      n = el.value.strip.to_f?
      raise Render::Refused.new("skinparam #{el.key} #{el.value.strip}", el.line_number) unless n && n >= 0
      n
    end

    private def first_colour(key : String, stereos : Array(String)) : String
      el = first(key, stereos) || raise Render::Refused.new("a description diagram with no skinparam #{key}<<#{stereos.last}>>")
      Render::Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
    end
  end
end
