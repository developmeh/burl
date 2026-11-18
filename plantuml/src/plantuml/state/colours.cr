module PlantUML::State
  # A state's inline colours and border style (plan 1355 S10), as
  # 1.2026.10 reads them (`CommandCreateState`, `ColorParser`, `Colors`,
  # read at 149874a; measured on w26, w31, w32 and w33): a background,
  # which may be a two-colour gradient, a border colour, a name colour,
  # and a border style.
  #
  # `back2` and `policy` make the background a gradient from `back` to
  # `back2`: `|` across, `-` down, `\` and `/` corner to corner
  # (`SvgGraphics.createSvgGradient`).
  # `title` and `body_none` are a `<style>`'s on a composite (S12b): its
  # title's ink, which an inline `text:` does not give (S10), and a body
  # left unfilled by a `transparent` one.
  record Style, back : String? = nil, back2 : String? = nil, policy : Char? = nil, line : String? = nil,
    text : String? = nil, dash : Symbol? = nil, title : String? = nil, body_none : Bool = false do
    def gradient? : Bool
      !policy.nil?
    end
  end

  class Parser < PlantUML::Parser
    # `ColorParser`'s two forms, the longer first: `#back;key:value;…` and
    # a bare `#colour` or `#c1-c2` gradient.
    COLOUR_TOKEN = %q([A-Za-z0-9_]+[-\\|/]?[A-Za-z0-9_]+)
    COLOURS      = %r{#(?:#{COLOUR_TOKEN};)?(?:(?:text|back|header|line|line\.dashed|line\.dotted|line\.bold|shadowing)(?::#{COLOUR_TOKEN})?(?:;|(?![A-Za-z0-9_;:.])))+|##{COLOUR_TOKEN}}i
    # The legacy border: `##[dotted]blue`, `##blue`, `##[bold]`.
    LEGACY = /##(?:\[(dotted|dashed|bold)\])?([A-Za-z0-9_]+)?/i

    # Records the style a `state` line writes for `name`, or false with
    # its refusal recorded. Each declaration sets the colours afresh
    # (`ent.setColors`), so one with none clears them. A colour on anything
    # but a state or a composite is unmeasured.
    private def styled(name : String, kind : Kind, m : Regex::MatchData, raw, number, composite : Bool = false) : Bool
      spec, dash, line = m["colours"]?, m["ldash"]?, m["lline"]?
      unless spec || dash || line
        @styles.delete(name)
        return true
      end
      # On a composite's opening line, a spec that begins with a `key:`
      # pair is an error in 1.2026.10, "No such color" (burl-support's break
      # pass on 23d87f08: `#line:red {`, `#text:red;line:blue {`); on a
      # plain state it draws.
      if composite && (s = spec) && s.matches?(/\A#[A-Za-z]+:/)
        gap(number, raw, "a composite's colour that begins with #{s.split(':').first.lchop('#')}: (1.2026.10: No such color)")
        return false
      end
      unless kind.state?
        gap(number, raw, "a colour or a line style on a pseudo-state")
        return false
      end
      case st = style_of(spec, dash, line)
      in String
        gap(number, raw, st)
        false
      in Style
        @styles[name] = st
        true
      end
    end

    # The style `spec` (`#…`) and the legacy border write, or the reason it
    # is refused (`Colors(String)`: lower-cased, `#` dropped, split at `;`;
    # a bare token is the background, `key:value` a colour by its key; the
    # border style is the first of dashed, dotted and bold written
    # anywhere). A name the jar does not know, a gradient anywhere but the
    # background, `header` and `shadowing` are refused, unmeasured.
    private def style_of(spec : String?, legacy_dash : String?, legacy_line : String?) : Style | String
      st = Style.new
      if spec
        data = spec.downcase.delete('#')
        data.split(';').reject(&.empty?).each do |tok|
          key, colon, value = tok.partition(':')
          if colon.empty?
            next if tok.includes?('.')
            st = back_of(st, tok) || return "a state's colour #{tok}"
          else
            case key
            when "back" then st = back_of(st, value) || return "a state's colour #{value}"
            when "line" then st = st.copy_with(line: plain(value) || return "a state's line colour #{value}")
            when "text" then st = st.copy_with(text: plain(value) || return "a state's text colour #{value}")
            else             return "#{key}: in a state's colour"
            end
          end
        end
        dash = {"line.dashed" => :dashed, "line.dotted" => :dotted, "line.bold" => :bold}.find { |k, _| data.includes?(k) }
        st = st.copy_with(dash: dash[1]) if dash
      end
      if c = legacy_line
        st = st.copy_with(line: plain(c) || return "a state's line colour #{c}")
      end
      st = st.copy_with(dash: legacy_dash.downcase == "dashed" ? :dashed : legacy_dash.downcase == "dotted" ? :dotted : :bold) if legacy_dash
      st
    end

    # A background: one colour, or a gradient of two.
    private def back_of(st : Style, tok : String) : Style?
      if m = tok.match(/\A([a-z0-9_]+)([-\\|\/])([a-z0-9_]+)\z/)
        a, b = plain(m[1]), plain(m[3])
        return nil unless a && b
        return st.copy_with(back: a, back2: b, policy: m[2][0])
      end
      c = plain(tok) || return nil
      st.copy_with(back: c, back2: nil, policy: nil)
    end

    # A colour as the oracle writes it; `transparent` and its kin are
    # unmeasured on a state, so refused with the rest.
    private def plain(tok : String) : String?
      c = Render::Colour.parse?(tok)
      c == Render::Colour::NONE ? nil : c
    end
  end

  # `UmlSource.seed` (read at 149874a and a00edda): a hash of the block's
  # lines as the preprocessor hands them on, from its last `@start…`
  # before its first `@end…` through that line, each `String.hashCode`,
  # in Java's 64-bit arithmetic. The jar's SVG names its gradients by it
  # (w31 and w32: `g` + the seed in base 36 + a number). Those lines keep
  # tabs, blank lines and trailing spaces, but not comments, `!`
  # directives or a BOM, and variables are substituted (burl-support's
  # break pass on 23d87f08: g2tab, g10b, g13trail; g4bom, g5cmt, g6pre).
  # `lines` are the preprocessor's output. The CLI hands the parser its
  # first and last lines bare, so they are taken from `raw`, the block as
  # written (q07: `@startuml   ` hashes with its spaces). Nil when a block
  # comment shares a line with text, whose hashing is unmeasured.
  def self.seed(lines : Array(String), raw : String) : Int64?
    lines = lines.dup
    ends = PlantUML.source_lines(raw).map { |l| l.lchop('\u{FEFF}').tr("–", "-") }
    lines[0] = ends.first if lines.first? && ends.first? && lines.first.strip == ends.first.strip
    lines[-1] = ends.last if lines.last? && ends.last? && lines.last.strip == ends.last.strip
    kept = [] of String
    in_block = false
    lines.each do |l|
      s = l.strip
      if in_block
        next unless s.includes?("'/")
        return nil unless s.ends_with?("'/")
        in_block = false
      elsif s.starts_with?("/'")
        in_block = !s.includes?("'/")
        return nil if !in_block && !s.ends_with?("'/")
      elsif s.includes?("/'")
        return nil
      elsif !s.starts_with?("'")
        kept << l
      end
    end
    stop = kept.index { |l| l.strip.downcase.starts_with?("@end") } || kept.size - 1
    start = (0..stop).reverse_each.find { |i| kept[i].strip.downcase.starts_with?("@start") } || 0
    h = 1125899906842597_i64
    kept[start..stop].each do |l|
      j = 0_i32
      l.to_utf16.each { |u| j = j &* 31 &+ u.to_i32 }
      h = h &* 31 &+ j.to_i64
      h = h &* 31 &+ 10_i64
    end
    h
  end
end

module PlantUML::State
  module Draw
    # The border a style draws (measured on w33 and w31): bold 2 wide,
    # dashed 7 on 7 off and dotted 1 on 3 off, both 1 wide, otherwise the
    # default 0.5; in the style's line colour, or the default.
    def self.border(st : Style?) : Render::DL::Stroke
      colour = st.try(&.line) || BORDER
      case st.try(&.dash)
      when :dashed then Render::DL::Stroke.new(colour, 1.0, [7.0, 7.0])
      when :dotted then Render::DL::Stroke.new(colour, 1.0, [1.0, 3.0])
      when :bold   then Render::DL::Stroke.new(colour, 2.0)
      else              Render::DL::Stroke.new(colour, BORDER_WIDTH)
      end
    end

    # A name's colour: the style's text colour, or the default.
    def self.ink(st : Style?) : String
      st.try(&.text) || INK
    end

    # The fill a style's background draws: its colour, its gradient as
    # this page names it, or `default`.
    def self.back(st : Style?, default : String) : Render::DL::Colour | String
      st || return default
      b = st.back || return default
      return b unless st.gradient?
      (@@gradients || raise Render::Refused.new("a gradient drawn outside a page")).fill(b, st.back2.not_nil!, st.policy.not_nil!)
    end

    # The page's gradients, named as `SvgGraphics` names them: `g`, the
    # block's seed in base 36, and a number, one per distinct pair and
    # direction, in the order they are first drawn.
    class Gradients
      getter list = [] of Render::DL::Gradient

      def initialize(@seed : Int64?)
      end

      def fill(from : String, to : String, policy : Char) : Render::DL::Colour
        seed = @seed || raise Render::Refused.new("a gradient in a block with a comment beside text on one line")
        raise Render::Refused.new("a gradient in a block whose seed is Long.MIN_VALUE") if seed == Int64::MIN
        g = @list.find { |x| x.from == from && x.to == to && x.policy == policy }
        unless g
          g = Render::DL::Gradient.new("g#{seed.abs.to_s(36)}#{@list.size}", from, to, policy)
          @list << g
        end
        Render::DL::Colour.gradient(g.id)
      end
    end

    @@gradients : Gradients? = nil

    # Draws the page with a registry for its gradients, and returns them.
    def self.with_gradients(seed : Int64?, & : -> Nil) : Array(Render::DL::Gradient)
      reg = Gradients.new(seed)
      @@gradients = reg
      begin
        yield
      ensure
        @@gradients = nil
      end
      reg.list
    end
  end
end

module PlantUML::State
  module Draw
    # A composite's frame, as `RoundedContainer` draws it for a cluster
    # (`Cluster.drawUState`) and for a composite in its own run
    # (`InnerStateAutonom`): the name's band filled; a description's band
    # under it; the body filled only when the style gives a background
    # (`RoundedSouth`: the default body is transparent; w26); the outline;
    # and the line under the name. Returns the border, for the lines a
    # caller draws after.
    private def self.container(items : Array(Render::DL::Prim), x : Float64, y : Float64, w : Float64, h : Float64,
                               y_line : Float64, desc_h : Float64, st : Style?) : Render::DL::Stroke
      r = CORNER
      fill = back(st, FILL)
      # A gradient band or body is stroked in its gradient, 1 wide; a
      # plain one is not stroked (q01, q02 against w26).
      paint = if fill.is_a?(Render::DL::Colour)
                Render::DL::Paint.new(fill: fill, stroke: Render::DL::Stroke.new(fill, 1.0))
              else
                Render::DL::Paint.new(fill: fill)
              end
      band = [
        Render::DL::Segment.new('M', [x + r, y]),
        Render::DL::Segment.new('L', [x + w - r, y]),
        Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x + w, y + r]),
        Render::DL::Segment.new('L', [x + w, y_line]),
        Render::DL::Segment.new('L', [x, y_line]),
        Render::DL::Segment.new('L', [x, y + r]),
        Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x + r, y]),
      ]
      items << Render::DL::Path.new(band, paint)
      # A description's band, stroked in its own fill 1 wide, under the
      # name's line (w37: 24.068 tall for one line, 19.068 and 5).
      if desc_h > 0
        raise Render::Refused.new("a gradient on a composite state with a description") if st.try(&.gradient?)
        items << Render::DL::Rect.new(x, y_line, w, desc_h, Render::DL::Paint.new(fill: fill, stroke: Render::DL::Stroke.new(fill.to_s, 1.0)))
      end
      if st.try(&.back) && !st.try(&.body_none)
        ys = y_line + desc_h
        body = [
          Render::DL::Segment.new('M', [x, ys]),
          Render::DL::Segment.new('L', [x + w, ys]),
          Render::DL::Segment.new('L', [x + w, y + h - r]),
          Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x + w - r, y + h]),
          Render::DL::Segment.new('L', [x + r, y + h]),
          Render::DL::Segment.new('A', [r, r, 0.0, 0.0, 1.0, x, y + h - r]),
          Render::DL::Segment.new('L', [x, ys]),
        ]
        items << Render::DL::Path.new(body, paint)
      end
      line = border(st)
      items << Render::DL::Rect.new(x, y, w, h, Render::DL::Paint.new(fill: "none", stroke: line), CORNER, CORNER)
      items << Render::DL::Line.new(x, y_line, x + w, y_line, Render::DL::Paint.new(stroke: line))
      line
    end
  end
end
