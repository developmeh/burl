module PlantUML::Description
  class Style
    # A boundary's frame: 1 wide, and `BorderStyle dashed` drawn 7 on, 7
    # off (12 S13; c4-bound-*, 2026-11-08).
    BOUNDARY_BORDER = 1.0
    DASHED          = [7.0, 7.0]

    # The write of `key` that `Render::Skin.applying` picks for `stereos`,
    # else the last unqualified one. Which tag `$tags` lists first does not
    # matter: with `AddElementTag("x")` then `AddElementTag("y")`,
    # `$tags="x+y"` and `"y+x"` both take y's fill, shape, border thickness
    # and shadow, and an `UpdateElementStyle("container")` written after a
    # tag beats the tag (1.2026.10, probes d01, c01 to c06, plan 1354 M8,
    # 2026-11-17).
    #
    # C4's combined tag is a key naming two stereotypes: `AddElementTag(
    # "v1.0&v1.1")` writes `rectangle<<v1.0&v1.1>>`, which applies to an
    # element tagged both `v1.0` and `v1.1` and beats each of their keys.
    # An element's own `«a&b»` is drawn and styled by no key, on 1.2026.8
    # and 1.2026.10 alike (probes e1 to e6, f1, 2026-11-17). (`<<&>>` alone
    # is refused before this is asked: `Style.new`.)
    #
    # A key's stereotype is compared stripped, as the element's is: `AddElementTag(" x")`
    # writes `rectangle<< x>>`, and 1.2026.8 paints `<< x>>`'s element with it
    # (burl-support's n28, n29).
    def first(key : String, stereos : Array(String)) : Skinparam?
      labels = stereos.map { |s| Render::Skin.labels(s).first }
      qualified = skinparams.compact_map { |el| Style.qualifier(el, key).try { |q| {el, q} } }
      Render::Skin.applying(qualified, labels) || last(key)
    end

    # The stereotype `el` qualifies `key` by, stripped, or nil when `el` is
    # not `key<<…>>`.
    def self.qualifier(el : Skinparam, key : String) : String?
      k = el.normalized_key
      return nil unless k.starts_with?("#{key}<<") && k.ends_with?(">>")
      k[key.size + 2...-2].strip
    end

    # A group's paints (12 S13, S25): its frame's `border`, its title's
    # `font` colour, its stereotype lines' `stereo_font` (nil in C4's
    # `transparent`: measured, not drawn), its `fill` (`"none"` when
    # transparent), the stereotypes' `size`, its `dash`, its `corner`
    # radius (nil for square; with no `RoundCorner`, `DEFAULT_CORNER`, as
    # on a plain `Boundary`), and whether `FontStyle normal` reaches it
    # (`plain`), and its frame's `width`: 1, or a `BorderThickness` (a
    # tag's `$borderThickness`; burl-support's t-thick, 2026-11-09).
    record GroupPaint, border : String, font : String, stereo_font : String?, fill : String, size : Float64,
      dash : Array(Float64)?, corner : Float64?, plain : Bool, width : Float64 = BOUNDARY_BORDER

    # A group's paints. C4 writes, for each boundary kind, `BackgroundColor
    # transparent`, `BorderStyle dashed` and no `RoundCorner` other than 0;
    # for a node, a `BackgroundColor`, which fills its frame (#FFFFFF, n1 to
    # n3), and `FontStyle normal`. Any other value is refused by name.
    def boundary(stereos : Array(String)) : GroupPaint
      fill = "none"
      if (bg = first("rectanglebackgroundcolor", stereos)) && bg.value.strip.downcase != "transparent"
        fill = Render::Colour.parse(bg.value, "skinparam #{bg.key}", bg.line_number)
      end
      {"roundcorner", "diagonalcorner"}.each do |k|
        if (el = first("rectangle#{k}", stereos)) && el.value.strip != "0"
          raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a boundary", el.line_number)
        end
      end
      first("rectanglefontstyle", stereos).try do |el|
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a boundary", el.line_number) unless el.value.strip.downcase == "normal"
      end
      dash = nil
      if el = first("rectangleborderstyle", stereos)
        raise Render::Refused.new("skinparam #{el.key} #{el.value.strip} on a boundary", el.line_number) unless el.value.strip.downcase == "dashed"
        dash = DASHED
      end
      border = first("rectanglebordercolor", stereos) || raise Render::Refused.new("a boundary with no skinparam rectangle BorderColor")
      font = first("rectanglefontcolor", stereos) || raise Render::Refused.new("a boundary with no skinparam rectangle FontColor")
      size = first("rectanglestereotypefontsize", stereos) || raise Render::Refused.new("a boundary with no rectangle StereotypeFontSize")
      sfont = first("rectanglestereotypefontcolor", stereos) || raise Render::Refused.new("a boundary with no skinparam rectangle StereotypeFontColor")
      stereo_font = sfont.value.strip.downcase == "transparent" ? nil : Render::Colour.parse(sfont.value, "skinparam #{sfont.key}", sfont.line_number)
      GroupPaint.new(Render::Colour.parse(border.value, "skinparam #{border.key}", border.line_number),
        Render::Colour.parse(font.value, "skinparam #{font.key}", font.line_number), stereo_font, fill,
        number(size), dash, first("rectangleroundcorner", stereos) ? nil : DEFAULT_CORNER, plain?(stereos),
        first("rectangleborderthickness", stereos).try { |thick| number(thick) } || BOUNDARY_BORDER)
    end
  end

  # A group's title, as `ClusterHeader` sizes it (12 S13, read at
  # 149874a and measured on c4-bound-*): one line per stereotype, italic
  # at the stereotype's size, then the label's lines, bold, each in its own
  # size. Each label line is cut into words and filled to `wrapWidth`, as
  # an element's name is (`EntityImage.wrap`), because the title's style
  # inherits the element's `MaximumWidth` (927f7531, read at a00eddaf).
  # So every word and every space is a `<text>` of its own, and a title
  # wider than `wrapWidth` wraps: c4-bound-long's 608 of title draws a
  # 221-wide page on 1.2026.10, not 645. The stereotype lines are not
  # wrapped. The block is its widest line by the sum of its lines' heights.
  # Each run is at least 10 high (`TextMeasure::MIN_RUN_HEIGHT`), so a
  # stereotype at 6 counts 10. The stereotype lines are measured, and drawn
  # unless C4 makes them transparent, as it does for a boundary.
  #
  # Under `FontStyle normal` (a node, 12 S25) the stereotype lines are
  # upright and the label's lines regular, a heading still bold; an empty
  # line is then one regular blank at 14 (c4-dep-nested). An empty line in
  # a bold title is unmeasured and refused.
  class GroupTitle
    PLACE = "boundary's title"
    SIZE  = 14.0
    # Svek writes the title's table this much shorter than the block
    # (`ClusterDotString.java:124`).
    TABLE_SHORT = 5.0
    # A node body's title table beyond its text (12 S45): `node` is 35.378
    # of text in a table 95 x 19, a composite component's 14 high.
    NODE_ROOM_W = 60.0
    NODE_ROOM_H =  5.0
    # A database body's title table beyond its text (12 S49).
    DATABASE_ROOM_H = 15.0
    # How far below the frame's top the block starts (`ClusterDecoration`).
    TOP = 2.0

    getter lines : Array(Array(Render::Creole::Piece))
    # Each line cut at its tabs: one segment, or one more for each `\t`.
    getter segments : Array(Array(Array(Render::Creole::Piece)))
    getter stereo_height : Float64
    getter width : Float64
    getter height : Float64

    getter stereos : Array(String)
    getter stereo_size : Float64
    getter? plain : Bool
    # Whether it is a node body's title (12 S45).
    getter? node : Bool = false
    # Whether it is a package's title (12 S46).
    getter? package : Bool = false
    # A `database`, `storage`, `folder` or `frame` body's shape (12 S49).
    getter shape : String? = nil
    # The label's alignment, `:center`, `:left` or `:right`, and its widest
    # line, which a left or right one aligns to.
    getter align : Symbol
    getter block : Float64
    # C4's `AddProperty` table, the label's last lines (12 S27), and the
    # height of the lines above it.
    getter table : Render::LabelTable?
    getter text_height : Float64

    def initialize(group : Group, style : Style, @stereo_size : Float64, @m : Render::TextMeasure, hide : Bool = false, @plain : Bool = false)
      @node = node = group.node_body?
      @package = group.folder?
      @shape = group.body_shape
      @stereos = stereos = hide ? [] of String : group.stereotypes
      widths = stereos.map { |s| @m.width("«#{s}»", stereo_size, italic: !plain) }
      @stereo_height = stereos.size * @m.line_height(stereo_size)
      EntityImage.check_escaped_breaks(group.label, PLACE, group.line_number)
      # The last `\l` or `\r` aligns every line of the label, `\n` ones too (12
      # S26; readD, `Display.getWithNewlines`; n4, n5).
      @align = case EntityImage.breaks(group.label).reject('n').last?
               when 'l' then :left
               when 'r' then :right
               else          :center
               end
      EntityImage.check_separators(group.label, PLACE, group.line_number)
      raw = EntityImage.split_lines(group.label)
      # An untitled body (12 S50) has no title lines at all.
      raw = [] of String if group.anonymous
      @table = GroupTitle.table(raw, plain, @m, group.line_number)
      raw = raw.reject { |l| Render::LabelTable.row?(l) } if @table
      @segments = raw.flat_map do |l|
        if l.empty?
          raise Render::Refused.new("an empty line in a #{PLACE}", group.line_number) unless plain
          next [[[Render::Creole::Piece.new(" ", size: SIZE)]]]
        end
        if t = GroupTitle.tabbed(l, group.line_number)
          if segments_width(t) > style.wrap_width
            # 1.2026.10 breaks such a line at its tab, a tab being
            # whitespace to `Fission` (burl-support, 2026-11-17: 36 `a`s
            # then `\tx8` puts `x8` on the next line), which is not drawn.
            raise Render::Refused.new("a tabbed heading wider than wrapWidth, in a #{PLACE}", group.line_number)
          end
          next [t]
        end
        # `System_Boundary(b, "")` writes `== ` and nothing after it: 1.2026.8
        # draws one bold blank (burl-support's b10), unmeasured here.
        raise Render::Refused.new("an empty boundary title", group.line_number) if l.matches?(/\A=+[ \t]*\z/)
        EntityImage.check_marks(l, PLACE, group.line_number)
        pieces = Render::Creole.pieces(l, SIZE, PLACE, group.line_number, headings: true, bold: !plain, escape: EntityImage::ESCAPE)
        # A plain composite's title line is one text, not wrapped, as a plain
        # component's name is (12 S32, S45; f07).
        next [[pieces]] if group.composite?
        EntityImage.wrap(pieces, style.wrap_width, group.line_number, @m, PLACE).map { |ps| [ps] }
      end
      @lines = @segments.map(&.flatten)
      # A property table wider than every line widens the block, and a
      # left- or right-aligned line then aligns to the table's edge: Svek
      # aligns every stripe of the title, the table's included, to the
      # widest (`SheetBlock1.initMap`, read at a00eddaf). Measured on
      # 1.2026.10 for `\l` only: bigbankplc-details' `dn` draws a 214.256
      # table, wider than its wrapped lines, and both start at 73.872.
      @block = @segments.max_of? { |segs| segments_width(segs) } || 0.0
      @block = {@block, @table.try(&.width) || 0.0}.max
      if @align != :center && widths.any?(&.>(@block))
        # Whether the block is then the stereotype's width is unmeasured.
        raise Render::Refused.new("a stereotype wider than a left- or right-aligned #{PLACE}", group.line_number)
      end
      @width = (widths + @segments.map { |segs| segments_width(segs) } + [@table.try(&.width) || 0.0]).max
      @text_height = @lines.sum { |ps| Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps) }
      @height = @stereo_height + @text_height + (@table.try(&.height(@m)) || 0.0)
      # A node body's title has the node's room about it (12 S45).
      if node
        @width += NODE_ROOM_W
        @height += NODE_ROOM_H
      end
      # A database body's title table is 15 taller (12 S49;
      # `suppHeightBecauseOfShape`).
      @height += DATABASE_ROOM_H if @shape == "database"
    end

    def line_width(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    # A heading as C4's `== ` writes a node's name, with a `\t` in it or a
    # run of `*`s that closes no `**` (the core samples' `bigbank-api***\tx8`;
    # tb1, 2026-11-08): each stretch between tabs is bold at the heading's
    # size, `*`s as written, and cut into words and single spaces, each its
    # own `<text>`, as the wrap cuts every title line. Measured on 1.2026.10
    # by burl-support (2026-11-17): `one two\tx8` draws `one`, a space and
    # `two` before `x8`, and `a\tx8 y9` draws `x8`, a space and `y9`. A run
    # of two or more spaces is refused, as `EntityImage.wrap` refuses it.
    # The creole reader refuses both, and
    # its rule for a heading is shared with the sequence path, so it is
    # not changed. Nil for any other line; a tab outside such a heading,
    # or with other markup beside it, is refused by name.
    TABBED_TEXT = /\A[^<>\/~\[\]\\|"=]*\z/

    def self.tabbed(line : String, at : Int32) : Array(Array(Render::Creole::Piece))?
      tab = line.includes?("\\t")
      m = /\A== (.*)\z/.match(line)
      stars = m && m[1].includes?("**")
      return nil unless tab || stars
      raise Render::Refused.new("a tab in a #{PLACE}, outside a == heading", at) unless m
      segs = m[1].split("\\t")
      unless segs.all? { |s| TABBED_TEXT.matches?(s) && !s.matches?(/\*\*.+?\*\*|--|__|\^\^|,,|\A\*/) && s == s.strip }
        raise Render::Refused.new("a tab or ** beside other markup in a #{PLACE}", at)
      end
      raise Render::Refused.new("an empty run between tabs in a #{PLACE}", at) if segs[1..].any?(&.empty?) || segs.size < 1
      raise Render::Refused.new("a run of spaces in a #{PLACE}'s line", at) if segs.any?(&.includes?("  "))
      segs.map { |s| s.scan(/ |[^ ]+/).map { |w| Render::Creole::Piece.new(w[0], bold: true, size: SIZE + 2) } }
    end

    # Where each segment of a line starts. A tab advances a fixed 8 spaces
    # of the heading's bold font, 33.28 at 16, wherever it falls: the wrap
    # cuts it out as a word of its own and measures it alone (`Fission`,
    # 927f7531, read at a00eddaf). Measured on 1.2026.10, c4-dep-tab's
    # `a`, `ab`, `abc` and `abcd` each end 33.28 before `x8`; a tab stop
    # at the next multiple of 8 spaces draws every one of them wrong. A
    # line that starts with a tab still starts at 0 (c4-dep-tab's n10).
    def offsets(segs : Array(Array(Render::Creole::Piece))) : Array(Float64)
      x = 0.0
      out = [] of Float64
      segs.each_with_index do |s, i|
        x += 8 * @m.width(" ", SIZE + 2, bold: true) if i > 0 && x > 0
        out << x
        x += line_width(s)
      end
      out
    end

    # C4's `AddProperty` table in a node's title (12 S27): the label's last
    # lines, each a row `| a | b |`, read and drawn as a message label's
    # table is (`Render::LabelTable`, 11 S23). That is what 1.2026.8 draws
    # (n6, the core bigbankplc-details sample): a cell as wide as its runs
    # with their blanks, a `=` cell bold, rows a line at 14 high, 2 above
    # and below, the texts and then the rules, 1 wide in the title's color.
    # A table with no line above it, a line after it, or in a bold title is
    # unmeasured and refused.
    def self.table(raw : Array(String), plain : Bool, m : Render::TextMeasure, at : Int32) : Render::LabelTable?
      first = raw.index { |l| Render::LabelTable.row?(l) } || return nil
      raise Render::Refused.new("a property table in a bold #{PLACE}", at) unless plain
      raise Render::Refused.new("a property table with no line above it in a #{PLACE}", at) if first == 0
      unless raw[first..].all? { |l| Render::LabelTable.row?(l) }
        raise Render::Refused.new("a line after a property table in a #{PLACE}", at)
      end
      Render::LabelTable.of(raw[first..], SIZE, m, at)
    end

    # The table's texts and rules in a frame whose top-left is `x`, `y` and
    # which is `w` wide: below the label's lines, aligned as they are, to
    # the block's edge after a `\l` or `\r` (bigbankplc-details' `dn`).
    def table_drawn(x : Float64, y : Float64, w : Float64) : Array(Render::TextRun | Render::LabelRule)
      t = @table || return [] of Render::TextRun | Render::LabelRule
      tx = case @align
           when :left  then x + (w - @block) / 2
           when :right then x + (w + @block) / 2 - t.width
           else             x + (w - t.width) / 2
           end
      t.drawn(tx, y + TOP + @stereo_height + @text_height, @m)
    end

    def segments_width(segs : Array(Array(Render::Creole::Piece))) : Float64
      offsets(segs).last + line_width(segs.last)
    end

    def table_w : Int32
      @width.to_i
    end

    def table_h : Int32
      (@height - TABLE_SHORT).to_i
    end

    # The title's runs left-aligned at `x`, its first baseline `TOP` below
    # `y` plus its ascent: a package's (12 S46).
    def left_runs(x : Float64, y : Float64) : Array(Render::TextRun)
      ps = @lines.first? || return [] of Render::TextRun
      Render::Creole.runs(ps, x, y + TOP + Render::Creole.ascent(@m, ps), Render::Creole.descent(@m, ps), @m)
    end

    # The stereotype lines' runs in a frame whose top-left is `x`, `y` and
    # which is `w` wide, each centered on the frame, from `TOP` down.
    def stereo_runs(x : Float64, y : Float64, w : Float64) : Array(Render::TextRun)
      lh = @m.line_height(@stereo_size)
      @stereos.each_with_index.flat_map do |s, k|
        ps = [Render::Creole::Piece.new("«#{s}»", italic: !plain?, size: @stereo_size)]
        baseline = y + TOP + k * lh + Render::Creole.ascent(@m, ps)
        Render::Creole.runs(ps, x + (w - line_width(ps)) / 2, baseline, Render::Creole.descent(@m, ps), @m)
      end.to_a
    end

    # The title's runs in a frame whose top-left is `x`, `y` and which is
    # `w` wide: each line centered on the frame.
    def runs(x : Float64, y : Float64, w : Float64) : Array(Render::TextRun)
      baseline, below = y + TOP + @stereo_height, 0.0
      @segments.each_with_index.flat_map do |segs, k|
        ps = @lines[k]
        baseline += below + Render::Creole.ascent(@m, ps)
        below = Render::Creole.descent(@m, ps)
        lw = segments_width(segs)
        left = case @align
               when :left  then x + (w - @block) / 2
               when :right then x + (w + @block) / 2 - lw
               else             x + (w - lw) / 2
               end
        offsets(segs).zip(segs).flat_map do |(dx, s)|
          s.empty? ? [] of Render::TextRun : Render::Creole.runs(s, left + dx, baseline, below, @m)
        end
      end.to_a
    end
  end
end
