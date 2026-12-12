module PlantUML::ClassDiagram
  # A class's box, measured and drawn as `EntityImageClass` draws it (formal-spec 14 S1).
  class Box
    SIZE   = 14.0
    FILL   = "#F1F1F1"
    BORDER = 0.5
    # Each keyword's spot: its letter and its colour (`EntityImageClassHeader.getCircledChar`
    # and `plantuml.skin`, a00eddaf; formal-spec 14 S13). Protocol and struct have no
    # colour of their own and take the box's.
    SPOTS_BY_KIND = {
      "class" => {'C', "#ADD1B2"}, "abstract" => {'A', "#A9DCDF"}, "interface" => {'I', "#B4A7E5"},
      "enum" => {'E', "#EB937F"}, "annotation" => {'@', "#E3664A"}, "entity" => {'E', "#ADD1B2"},
      "protocol" => {'P', FILL}, "struct" => {'S', FILL}, "exception" => {'X', "#D94321"},
      "metaclass" => {'M', "#CCCCCC"}, "stereotype" => {'S', "#FF77FF"}, "dataclass" => {'D', "#7E57C2"},
      "record" => {'R', "#FF8F00"},
    }
    # The stereotype line's font (`classDiagram/class/stereotype`: 12, italic) and its
    # margin, 1 left and right (14 S14).
    STEREO_SIZE = 12.0
    STEREO_PAD  =  1.0
    CORNER      =  2.5
    # The spot's block (`EntityImageClassHeader`: a circle of radius 11 with margins 4,
    # 0, 5, 5) and the header's least height (`HeaderLayout`).
    SPOT_W   = 26.0
    SPOT_R   = 11.0
    HEADER_H = 32.0
    NAME_PAD =  3.0
    # A compartment's margins (`MethodsOrFieldsArea`: 6 left and right, 4 above and below).
    MEMBER_X = 6.0
    MEMBER_Y = 4.0
    # A visibility icon's block and the column its compartment's text moves right by
    # (formal-spec 14 S8: `classAttributeIconSize` 10, plus 1; `circledCharacterRadius` + 3).
    ICON     = 11.0
    ICON_COL = 14.0
    # A class's own icon: its block with the 4 above it (14 S9).
    CLASS_ICON_H = 15.0
    # A titled separator's width beyond its title's (14 S11).
    TITLE_PAD = 8.0
    # Generic parameters: their font, and the margin inside and outside their box (14 S12).
    GENERIC_SIZE = 12.0
    PLACE        = "class's name"
    MEMBERS      = "class's member"

    # The stroke and fill of each visibility's icon (formal-spec 14 S8).
    ICONS = {'-' => {"#C82930", "#F24D5C"}, '#' => {"#B38D22", "#FFFF44"},
             '~' => {"#1963A0", "#4177AF"}, '+' => {"#038048", "#84BE84"}}

    # One member as drawn: its text, its visibility and whether it is a method.
    record Row, pieces : Array(Render::Creole::Piece), visibility : Char?, method : Bool, source : String = ""

    # A compartment, or one block of a body cut by separators (formal-spec 14 S11): the
    # mark of the line above it (`_` for the plain line), its title, and its rows.
    record Block, mark : Char, title : Array(Render::Creole::Piece)?, rows : Array(Row) do
      def icons? : Bool
        rows.any?(&.visibility)
      end
    end

    getter entity : Entity
    getter width : Float64
    getter height : Float64
    getter header_w : Float64
    @name : Array(Render::Creole::Piece)

    # Its name's pieces: a circle's, for its shield (14 S28).
    def name_pieces : Array(Render::Creole::Piece)
      @name
    end

    # Its stereotype lines, one per label shown (14 S14).
    @stereos = [] of Array(Render::Creole::Piece)
    @generic : Array(Render::Creole::Piece)?
    @blocks : Array(Block)

    # `spot` false when `hide circle` took the spot away (14 S15): its block is then 0 by 0.
    # A note's image, or a tips entity's notes (14 S23, S24), instead of a class's box.
    @note_img : Notes::Image?
    @tips_imgs : Array(Notes::Image)?
    # A note's pointer, when its one link is drawn as one (14 S23).
    property pointer : State::Draw::Pointer?
    # A tips entity's class, and that class's corner from this one's (14 S24).
    property tips_target : {Box, {Float64, Float64}}?

    def initialize(@entity, @m : Render::TextMeasure, @portions : Portions = Portions.new, @skin : Skin = Skin.new, @shown : Proc(Member, Bool) = ->(_f : Member) { true })
      @spot = @portions.circle
      if Smalls.small?(entity)
        # A circle, diamond, lollipop or association point (14 S28-S30).
        @name = Smalls.name(entity, entity.line_number)
        @blocks = [] of Block
        @header_w = 0.0
        @width = @height = Smalls::SIZES[entity.kind]
        return
      end
      if entity.kind.in?("note", "tips")
        @name = [] of Render::Creole::Piece
        @blocks = [] of Block
        @header_w = 0.0
        if entity.kind == "note"
          img = Notes.image(entity.note || [] of String, entity.fill, entity.line_number, @m)
          @note_img = img
          @width, @height = img.w, img.h
        else
          imgs = Notes.tips(entity, @m)
          @tips_imgs = imgs
          @width, @height = Notes.tips_size(imgs)
        end
        return
      end
      # Drawn by the jar with no icon and its name 1 further right, unmeasured (14 S26).
      raise Render::Refused.new("a class's own mark with classAttributeIconSize 0", entity.line_number) if entity.visibility && !@skin.icons?
      # Abstract classes and interfaces have their name in italic (14 S13).
      italic = entity.kind.in?("abstract", "interface")
      @name = text(entity.label, PLACE, entity.line_number).map(&.copy_with(italic: italic))
      st_size = @skin.stereo_size(entity.stereotype) || STEREO_SIZE
      if @portions.stereotype
        @stereos = (@portions.labels || entity.stereotypes).map { |s| text("«#{s}»", PLACE, entity.line_number, st_size).map(&.copy_with(italic: true)) }
      end
      @generic = entity.generic.try { |g| text(g, PLACE, entity.line_number, GENERIC_SIZE).map(&.copy_with(italic: true)) }
      @blocks = blocks(entity)
      @header_w = spot_w + {stereo_w, name_w}.max + generic_w
      body_w = @blocks.max_of? { |b| block_w(b) } || 0.0
      @width = {@header_w, body_w}.max
      @height = header_h + @blocks.sum { |b| block_h(b) }
    end

    # At least `w` wide: a class with qualifiers is 1.3 times as wide as the larger of
    # its qualifiers above and below, side by side (`EntityImageClass.
    # calculateDimensionSlow`, `getKalWidth`; formal-spec 14 S19).
    def widen(w : Float64) : Nil
      @natural_width ||= @width
      @width = {@width, w}.max
    end

    # Its widest line of text: the name, the stereotype and each member and title. A
    # line wider than `wrapWidth` would be cut, which is unmeasured for a class (14 S26).
    def widest : Float64
      lines = [@name] + @stereos + @blocks.flat_map { |b| b.rows.map(&.pieces) + [b.title].compact }
      lines.max_of { |ps| line_w(ps) }
    end

    # Its width before any widening.
    @natural_width : Float64?

    # Two compartments, fields then methods; or, with a separator in the body, one block
    # per separator in source order, the first under the header's plain line (14 S11).
    private def blocks(e : Entity) : Array(Block)
      # A compartment `hide` takes is not drawn at all, and a member whose visibility is
      # hidden is not in it (14 S31).
      unless e.separated?
        parts = [] of Block
        parts << Block.new('_', nil, e.fields.select { |f| @shown.call(f) }.map { |f| row(f) }) if @portions.fields
        parts << Block.new('_', nil, e.methods.select { |f| @shown.call(f) }.map { |f| row(f) }) if @portions.methods
        return parts
      end
      unless @portions.fields && @portions.methods && e.body.all? { |i| !i.is_a?(Member) || @shown.call(i) }
        raise Render::Refused.new("a hidden compartment or visibility in a class with separators", e.line_number)
      end
      out = [Block.new('_', nil, [] of Row)]
      e.body.each do |item|
        case item
        when Separator
          out << Block.new(item.mark, item.title.try { |t| text(t, MEMBERS, item.line_number) }, [] of Row)
        when Member
          out.last.rows << row(item)
        end
      end
      out
    end

    # With `classAttributeIconSize 0` a member keeps its mark in its text and draws no
    # icon (14 S26, c8-w13).
    private def row(f : Member) : Row
      icons = @skin.icons?
      ps = text(f.text, MEMBERS, f.line_number).map(&.copy_with(underline: f.underline, italic: f.italic))
      # The mark is no creole (`#field2` is no numbered list, `~method1()` no escape): it
      # leads the first run as written.
      if !icons && (marked = f.marked) && (first = ps.first?)
        ps[0] = first.copy_with(text: marked[0, marked.size - f.text.size] + first.text)
      end
      Row.new(ps, icons ? f.visibility : nil, f.method?, f.text)
    end

    # `\~` is a `~` written as itself; every other creole form is the reader's.
    private def text(s : String, place : String, at : Int32, size : Float64 = SIZE) : Array(Render::Creole::Piece)
      Render::Creole.pieces(s.gsub("\\~", "~"), size, place, at, tilde: true, plain_chars: true)
    end

    private def line_w(ps : Array(Render::Creole::Piece)) : Float64
      ps.sum { |p| Render::Creole.width(@m, p) }
    end

    private def line_h(ps : Array(Render::Creole::Piece)) : Float64
      Render::Creole.ascent(@m, ps) + Render::Creole.descent(@m, ps)
    end

    private def name_w : Float64
      line_w(@name) + 2 * NAME_PAD + (@entity.visibility ? ICON : 0.0)
    end

    # The generic parameters' width with both margins, 0 when there are none.
    private def generic_w : Float64
      @generic.try { |g| line_w(g) + 4 } || 0.0
    end

    # The spot's block: 26 by 32, or nothing under `hide circle` (14 S15).
    private def spot_w : Float64
      @spot ? SPOT_W : 0.0
    end

    # The stereotype line's width and height with its margin, 0 when there is none.
    private def stereo_w : Float64
      @stereos.max_of? { |s| line_w(s) + 2 * STEREO_PAD } || 0.0
    end

    private def stereo_h : Float64
      @stereos.sum { |s| line_h(s) }
    end

    # `HeaderLayout`: the spot's height, the stereotype and name with 10 more, or the
    # generic box's, whichever is the most (14 S1, S14).
    def header_h : Float64
      {@spot ? HEADER_H : 0.0, stereo_h + line_h(@name) + 10, @generic.try { |g| line_h(g) + 4 } || 0.0}.max
    end

    private def block_w(b : Block) : Float64
      rows = b.rows.max_of? { |r| line_w(r.pieces) + 2 * MEMBER_X + (b.icons? ? ICON_COL : 0.0) } || 0.0
      {rows, b.title.try { |t| line_w(t) + TITLE_PAD } || 0.0}.max
    end

    # The member a member note names, as `getBestMatch` and `getInnerPosition` find it
    # (formal-spec 14 S24): the row whose text scores lowest, and that text's left and
    # right and its row's middle, from the box's corner; nil when none matches.
    def member_row(member : String) : {Float64, Float64, Float64}?
      best = nil.as({Float64, Float64, Float64}?)
      score = Int64::MAX
      at = header_h
      @blocks.each do |b|
        ty = b.title.try { |t| at + line_h(t) } || at + MEMBER_Y
        tx = MEMBER_X + (b.icons? ? ICON_COL : 0.0)
        b.rows.each do |r|
          rh = line_h(r.pieces)
          s = Notes.match_score(r.source, member)
          if s < score
            score = s
            best = {tx, tx + line_w(r.pieces), ty + rh / 2}
          end
          ty += rh
        end
        at += block_h(b)
      end
      best
    end

    private def block_h(b : Block) : Float64
      rows = b.rows.sum { |r| line_h(r.pieces) }
      b.title.try { |t| line_h(t) + rows + MEMBER_Y } || 2 * MEMBER_Y + rows
    end

    # Where the drawing reaches, for a page laid out by dot (formal-spec 14 S1, S12): the
    # box from 1 above and left of its corner to its far corner, the generic box's rect
    # and text, and each icon that is a polygon (protected's diamond, package's
    # triangle), 10 wider each way, as `LimitFinder` takes any polygon
    # (`HACK_X_FOR_POLYGON`; 14 S8, measured on c5-w17: `#fff` reaches 3 left of its box).
    # A note's or a tips entity's notes at `x`, `y`, each with its corner and pointer;
    # none for a class.
    private def notes(x : Float64, y : Float64) : Array({Notes::Image, {Float64, Float64}, State::Draw::Pointer?})
      if img = @note_img
        return [{img, {x, y}, @pointer}]
      end
      imgs = @tips_imgs || return [] of {Notes::Image, {Float64, Float64}, State::Draw::Pointer?}
      cls, off = @tips_target || raise Render::Refused.new("member notes on no class", @entity.line_number)
      dx, dy = off
      Notes.tips_placed(@entity, imgs, x, y, cls, x + dx, y + dy).map { |(i, p, ptr)| {i, p, ptr.as(State::Draw::Pointer?)} }
    end

    # The page its name asks for when it is drawn alone at `x`, `y` (14 S4), if it has
    # a name outside its block: a circle's.
    def reach(x : Float64, y : Float64) : {Int32, Int32}?
      Smalls.reach(@entity, @name, x, y, @m) if Smalls.small?(@entity)
    end

    def extent(x : Float64, y : Float64) : Array({Float64, Float64, Float64, Float64})
      return Smalls.extent(@entity, @name, x, y, @m) if Smalls.small?(@entity)
      placed = notes(x, y)
      return placed.map { |(img, (nx, ny), ptr)| Notes.extent(img, nx, ny, ptr) } if placed.size > 0 || @tips_imgs
      # A widened box's rect reaches 1 short of its far side (`LimitFinder.drawRectangle`);
      # what it draws inside reaches its own width (c5-qualified002: Shop, 151.4 wide).
      right = @natural_width.try { |n| {x + @width - 1, x + n}.max } || x + @width
      out = [{x - 1, y - 1, right, y + @height}]
      prims = [] of Render::DL::Prim
      draw(prims, x, y)
      prims.each do |p|
        next unless p.is_a?(Render::DL::Poly)
        p.points.each { |(px, py)| out << {px - 10, py, px + 10, py} }
      end
      if g = @generic
        gx, gy, gw, gh = generic_rect(x, y, g)
        out << {gx - 1, gy - 1, gx + gw + 1, gy + gh + 1}
        Render::Creole.runs(g, gx + 1, gy + 1 + Render::Creole.ascent(@m, g), Render::Creole.descent(@m, g), @m).each do |t|
          out << {t.x, t.y - @m.line_height(t.size) + 1.5, t.x + t.width + 1, t.y + 1.5}
        end
      end
      out
    end

    # The generic box's rect: 1 inside its outer margin, standing out of the class's top
    # right corner by 4 (`HeaderLayout`, formal-spec 14 S12).
    private def generic_rect(x, y, g) : {Float64, Float64, Float64, Float64}
      {x + @width - generic_w + 4 + 1, y - 4 + 1, line_w(g) + 2, line_h(g) + 2}
    end

    # The box at `x`, `y`: its rect, the spot and its letter, the class's icon, the name,
    # the generic box, then each compartment or block, in 1.2026.10's order.
    def draw(items : Array(Render::DL::Prim), x : Float64, y : Float64) : Nil
      return Smalls.draw(items, @entity, @name, x, y, @m) if Smalls.small?(@entity)
      placed = notes(x, y)
      placed.each { |(img, (nx, ny), ptr)| Notes.draw(items, img, nx, ny, ptr, @m) }
      return if !placed.empty? || @tips_imgs
      st = @entity.stereotype
      # Its own colours first (14 S34), then the skinparams (S26).
      paint = @entity.paint || ClassPaint.new
      line = paint.stroke(@skin.class_border(st) || LINE, BORDER)
      items << Render::DL::Rect.new(x, y, @width, @height, Render::DL::Paint.new(fill: paint.back || @skin.class_back(st) || FILL, stroke: line), CORNER, CORNER)
      header(items, x, y)
      at = y + header_h
      @blocks.each do |b|
        if title = b.title
          th = line_h(title)
          ly = at + th / 2
          rows(items, b, x, ly + th / 2)
          tw = line_w(title)
          tx = x + (@width - tw) / 2
          separator(items, b.mark, x + 1, tx, ly)
          Render::Creole.runs(title, tx, ly - th / 2 - 0.5 + Render::Creole.ascent(@m, title), Render::Creole.descent(@m, title), @m).each do |t|
            Render::Draw.text(items, t, fill: INK)
          end
          separator(items, b.mark, tx + tw, x + @width - 1, ly)
        else
          separator(items, b.mark, x + 1, x + @width - 1, at)
          rows(items, b, x, at + MEMBER_Y)
        end
        at += block_h(b)
      end
    end

    # The spot and its letter (14 S3, S13), drawn about `cx`, `cy`.
    private def spot(items, cx : Float64, cy : Float64) : Nil
      letter, colour = SPOTS_BY_KIND[@entity.kind]
      letter = @entity.spot || letter
      # `stereotypeCBackgroundColor` is a class's spot colour, not another kind's (14 S26).
      colour = @entity.spot_colour || (@entity.kind == "class" ? @skin.spot_back(@entity.stereotype) : nil) || colour
      items << Render::DL::Ellipse.new(cx, cy, SPOT_R, SPOT_R, Render::DL::Paint.new(fill: colour, stroke: Render::DL::Stroke.new(LINE, 1.0)))
      segs = SPOTS[letter].map do |(op, args)|
        Render::DL::Segment.new(op, args.map_with_index { |v, i| v + (i.even? ? cx : cy) })
      end
      items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: INK))
    end

    # The header: the spot, the stereotype, the class's icon, the name and the generic
    # box. `HeaderLayout`: the header's spare width is shared out round the spot and the
    # stereotype and name, each centred in their column (14 S1, S14).
    private def header(items, x : Float64, y : Float64) : Nil
      surplus = @width - @header_w
      h2 = {spot_w / 4, surplus * 0.1}.min
      h1 = (surplus - h2) / 2
      hh = header_h
      spot(items, x + h1 + 4 + SPOT_R, y + (hh - HEADER_H) / 2 + 5 + SPOT_R) if @spot
      column = {stereo_w, name_w}.max
      sh = stereo_h
      nh = line_h(@name)
      # Each stereotype line centred in the stereotype block, one under another (c8d-stereo2).
      sy = y + (hh - sh - nh) / 2
      @stereos.each do |s|
        sx = x + spot_w + (column - stereo_w) / 2 + h1 + h2 + (stereo_w - line_w(s)) / 2
        Render::Creole.runs(s, sx, sy + Render::Creole.ascent(@m, s), Render::Creole.descent(@m, s), @m).each do |t|
          Render::Draw.text(items, t, fill: @skin.stereo_ink(@entity.stereotype) || INK)
        end
        sy += line_h(s)
      end
      top = y + (hh - sh - nh) / 2 + sh
      nx = x + spot_w + (column - name_w) / 2 + h1 + h2 + NAME_PAD
      if v = @entity.visibility
        Box.icon(items, v, true, nx, top + ({CLASS_ICON_H, nh}.max - CLASS_ICON_H) / 2 + 4)
        nx += ICON
      end
      Render::Creole.runs(@name, nx, top + Render::Creole.ascent(@m, @name), Render::Creole.descent(@m, @name), @m).each do |t|
        Render::Draw.text(items, t, fill: @entity.paint.try(&.text) || INK)
      end
      if g = @generic
        gx, gy, gw, gh = generic_rect(x, y, g)
        items << Render::DL::Rect.new(gx, gy, gw, gh, Render::DL::Paint.new(fill: "#FFFFFF", stroke: Render::DL::Stroke.new(LINE, 1.0, [2.0, 2.0])))
        Render::Creole.runs(g, gx + 1, gy + 1 + Render::Creole.ascent(@m, g), Render::Creole.descent(@m, g), @m).each do |t|
          Render::Draw.text(items, t, fill: INK)
        end
      end
    end

    # A block's rows from `ty` down, each with its icon when it has a visibility (14 S8).
    private def rows(items, b : Block, x : Float64, ty : Float64) : Nil
      tx = x + MEMBER_X + (b.icons? ? ICON_COL : 0.0)
      b.rows.each do |r|
        rh = line_h(r.pieces)
        r.visibility.try { |v| Box.icon(items, v, r.method, x + MEMBER_X, ty + (rh - ICON) / 2 + 2) }
        Render::Creole.runs(r.pieces, tx, ty + Render::Creole.ascent(@m, r.pieces), Render::Creole.descent(@m, r.pieces), @m).each do |t|
          Render::Draw.text(items, t, fill: INK)
        end
        ty += rh
      end
    end

    # A separator's line from `x1` to `x2` at `y` (formal-spec 14 S11): `_` the plain 0.5
    # line, `-` 1 wide, `.` 1 wide dashed 1,2, `=` two lines 1 wide and 2 apart.
    private def separator(items, mark : Char, x1 : Float64, x2 : Float64, y : Float64) : Nil
      # The class's border colour (`classBorderColor`; c8-w53).
      ink = @skin.class_border(@entity.stereotype) || LINE
      stroke = case mark
               when '_' then (@entity.paint || ClassPaint.new).stroke(ink, BORDER)
               when '.' then Render::DL::Stroke.new(ink, 1.0, [1.0, 2.0])
               else          Render::DL::Stroke.new(ink, 1.0)
               end
      items << Render::DL::Line.new(x1, y, x2, y, Render::DL::Paint.new(stroke: stroke))
      items << Render::DL::Line.new(x1, y + 2, x2, y + 2, Render::DL::Paint.new(stroke: stroke)) if mark == '='
    end

    # A visibility icon in its 11-square block at `bx`, `by` (formal-spec 14 S8): a field's
    # unfilled, a method's filled.
    def self.icon(items, v : Char, filled : Bool, bx : Float64, by : Float64, width : Float64 = 1.0) : Nil
      stroke, fill = ICONS[v]
      paint = Render::DL::Paint.new(fill: filled ? fill : "none", stroke: Render::DL::Stroke.new(stroke, width))
      case v
      when '-' then items << Render::DL::Rect.new(bx + 2, by + 2, 6.0, 6.0, paint)
      when '+' then items << Render::DL::Ellipse.new(bx + 5, by + 5, 3.0, 3.0, paint)
      when '#' then items << Render::DL::Poly.new([{bx + 5, by}, {bx + 9, by + 4}, {bx + 5, by + 8}, {bx + 1, by + 4}], paint)
      else          items << Render::DL::Poly.new([{bx + 5, by + 1}, {bx + 1, by + 7}, {bx + 9, by + 7}], paint)
      end
    end
  end
end

module PlantUML::ClassDiagram
  class Box
    # The ports links name on its members (`MethodsOrFieldsArea.getPorts`, translated by
    # the header; formal-spec 14 S27): each member's port id, the top of the row that
    # scores best for it (`BodierAbstract.matchScore`) and that row's height.
    def port_rows(members : Array(String)) : Array({String, Float64, Float64})
      members.uniq.compact_map do |member|
        best = nil.as({Float64, Float64}?)
        score = Int64::MAX
        at = header_h
        @blocks.each do |b|
          ty = b.title.try { |t| at + line_h(t) } || at + MEMBER_Y
          b.rows.each do |r|
            rh = line_h(r.pieces)
            s = Notes.match_score(r.source, member)
            if s < score
              score = s
              best = {ty, rh}
            end
            ty += rh
          end
          at += block_h(b)
        end
        best.try { |(top, h)| {"p#{Digest::MD5.hexdigest(member)}", top, h} }
      end
    end
  end
end
