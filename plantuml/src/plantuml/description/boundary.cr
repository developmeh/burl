module PlantUML::Description
  class Style
    # A boundary's frame: 1 wide, and `BorderStyle dashed` drawn 7 on, 7
    # off (12 S13; c4-bound-*, 2026-11-08).
    BOUNDARY_BORDER = 1.0
    DASHED          = [7.0, 7.0]

    # The last write of `key` qualified by the first of `stereos` that has
    # one (`system_boundary` before `boundary`), or unqualified.
    #
    # A stereotype with a `&` in it matches no key: 1.2026.8 draws
    # `«a&b»` and styles it with nothing `rectangle<<a&b>>` or
    # `arrow<<a&b>>` sets (e-amp, e-amp2, r-amp, README-18; 2026-11-08).
    # (`<<&>>` alone is refused before this is asked: `Style.new`.)
    #
    # A key's stereotype is compared stripped, as the element's is: `AddElementTag(" x")`
    # writes `rectangle<< x>>`, and 1.2026.8 paints `<< x>>`'s element with it
    # (burl-support's n28, n29).
    def first(key : String, stereos : Array(String)) : Skinparam?
      stereos.each do |s|
        next if s.includes?('&')
        label = Render::Skin.labels(s).first
        skinparams.reverse_each { |el| return el if Style.qualifier(el, key) == label }
      end
      last(key)
    end

    # The stereotype `el` qualifies `key` by, stripped, or nil when `el` is
    # not `key<<…>>`.
    def self.qualifier(el : Skinparam, key : String) : String?
      k = el.normalized_key
      return nil unless k.starts_with?("#{key}<<") && k.ends_with?(">>")
      k[key.size + 2...-2].strip
    end

    # A boundary's paints: its border, its title's color, its stereotype's
    # size, its dash, and its corner radius (nil for square; with no
    # `RoundCorner`, `DEFAULT_CORNER`, as on a plain `Boundary`). C4 writes `BackgroundColor transparent`,
    # `BorderStyle dashed` and no `RoundCorner` other than 0 for each
    # boundary kind; any other value is refused by name.
    def boundary(stereos : Array(String)) : {String, String, Float64, Array(Float64)?, Float64?}
      if (bg = first("rectanglebackgroundcolor", stereos)) && bg.value.strip.downcase != "transparent"
        raise Render::Refused.new("skinparam #{bg.key} #{bg.value.strip} on a boundary", bg.line_number)
      end
      {"roundcorner", "diagonalcorner"}.each do |k|
        if (el = first("rectangle#{k}", stereos)) && el.value.strip != "0"
          raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a boundary", el.line_number)
        end
      end
      first("rectanglefontstyle", stereos).try { |el| raise Render::Refused.new("skinparam #{el.key} on a boundary", el.line_number) }
      dash = nil
      if el = first("rectangleborderstyle", stereos)
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a boundary", el.line_number) unless el.value.strip.downcase == "dashed"
        dash = DASHED
      end
      border = first("rectanglebordercolor", stereos) || raise Render::Refused.new("a boundary with no skinparam rectangle BorderColor")
      font = first("rectanglefontcolor", stereos) || raise Render::Refused.new("a boundary with no skinparam rectangle FontColor")
      size = first("rectanglestereotypefontsize", stereos) || raise Render::Refused.new("a boundary with no rectangle StereotypeFontSize")
      {Render::Colour.parse(border.value, "skinparam #{border.key}", border.line_number),
       Render::Colour.parse(font.value, "skinparam #{font.key}", font.line_number),
       number(size), dash, first("rectangleroundcorner", stereos) ? nil : DEFAULT_CORNER}
    end
  end

  # A boundary's title, as `ClusterHeader` sizes it (12 S13, read at
  # 149874a and measured on c4-bound-*): one line per stereotype, italic
  # at the stereotype's size, then the label's lines, bold, each in its own
  # size, never wrapped (a 608-wide title is one line: c4-bound-long);
  # the block is its widest line by the sum of its lines' heights.
  # Each run is at least 10 high (`TextMeasure::MIN_RUN_HEIGHT`), so a
  # stereotype at 6 counts 10. The stereotype lines are measured and, in
  # C4's transparent color, not drawn.
  class GroupTitle
    PLACE = "boundary's title"
    SIZE  = 14.0
    # Svek writes the title's table this much shorter than the block
    # (`ClusterDotString.java:124`).
    TABLE_SHORT = 5.0
    # How far below the frame's top the block starts (`ClusterDecoration`).
    TOP = 2.0

    getter lines : Array(Array(Render::Creole::Piece))
    getter stereo_height : Float64
    getter width : Float64
    getter height : Float64

    def initialize(group : Group, style : Style, stereo_size : Float64, @m : Render::TextMeasure, hide : Bool = false)
      stereos = hide ? [] of String : group.stereotypes
      widths = stereos.map { |s| @m.width("«#{s}»", stereo_size, italic: true) }
      @stereo_height = stereos.size * @m.line_height(stereo_size)
      EntityImage.check_separators(group.label, PLACE, group.line_number)
      @lines = group.label.split("\\n").map do |l|
        raise Render::Refused.new("an empty line in a #{PLACE}", group.line_number) if l.empty?
        # `System_Boundary(b, "")` writes `== ` and nothing after it: 1.2026.8
        # draws one bold blank (burl-support's b10), unmeasured here.
        raise Render::Refused.new("an empty boundary title", group.line_number) if l.matches?(/\A=+[ \t]*\z/)
        EntityImage.check_marks(l, PLACE, group.line_number)
        pieces = Render::Creole.pieces(l, SIZE, PLACE, group.line_number, headings: true, bold: true, escape: EntityImage::ESCAPE)
        pieces
      end
      @width = (widths + @lines.map { |ps| line_width(ps) }).max
      @height = @stereo_height + @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) }
    end

    def line_width(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    def table_w : Int32
      @width.to_i
    end

    def table_h : Int32
      (@height - TABLE_SHORT).to_i
    end

    # The title's runs in a frame whose top-left is `x`, `y` and which is
    # `w` wide: each line centered on the frame.
    def runs(x : Float64, y : Float64, w : Float64) : Array(Render::TextRun)
      baseline, below = y + TOP + @stereo_height, 0.0
      @lines.flat_map do |ps|
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        Render::Creole.runs(ps, x + (w - line_width(ps)) / 2, baseline, below, @m)
      end
    end
  end
end
