module PlantUML::Render
  # A note's block creole (formal-spec 15 S20; `CreoleHorizontalLine`,
  # `UHorizontalLine`, `Bullet`): its lines as rows of text, bullets and
  # separators, sized and then drawn from the text's top left. A layout
  # turns what `draw` gives into its own shapes: activity notes do; a
  # sequence note still refuses block creole (plan 2220's backlog), and
  # calls `lay` and `draw` the same way when it takes it.
  module BlockCreole
    enum Kind
      Text
      Bullet
      Rule
      Double
    end

    # One row: its kind, its creole pieces (none for a separator), and its
    # size.
    record Row, kind : Kind, pieces : Array(Creole::Piece), width : Float64, height : Float64

    # The rows, and the block's size.
    record Block, rows : Array(Row), width : Float64, height : Float64

    # A bullet's dot: centre and radius, filled in the text's colour.
    record Dot, cx : Float64, cy : Float64, r : Float64

    # A separator line at `y`, which runs the stencil's whole width (the
    # caller's to give).
    record RuleAt, y : Float64

    # What a block draws, in the order the jar draws it: row by row, a
    # bullet's dot before its text.
    alias Item = TextRun | RuleAt | Dot

    SEP_H    = 10.0 # a separator row (`CreoleHorizontalLine` with no title)
    SEP_DOWN =  5.0 # its line, down the row
    DOUBLE   =  2.0 # a `=` separator's second line, below the first
    BULLET_W = 12.0 # the bullet's width before its text (`Bullet`, order 0)
    DOT_IN   =  5.5 # the dot's centre, in from the text's left
    DOT_UP   =  7.5 # the dot's centre, up from its row's bottom
    DOT_R    =  2.5

    RULE        = /\A-{4,}\z/
    DOUBLE_RULE = /\A={4,}\z/
    BULLET      = /\A\*[ \t](.*)\z/
    # Block creole S20 does not draw: a dotted or underscored rule, a deeper
    # bullet, a numbered item, a table row.
    REFUSED = /\A(?:\.{4,}\z|_{4,}\z|\*\*|#[ \t]|\|)/

    # Whether any line is block creole this piece draws.
    def self.block?(lines : Array(String)) : Bool
      lines.any? { |l| RULE.matches?(l) || DOUBLE_RULE.matches?(l) || BULLET.matches?(l) }
    end

    # The first line this piece refuses, or nil.
    def self.refused(lines : Array(String)) : String?
      lines.find { |l| REFUSED.matches?(l) }
    end

    # Sizes `lines` at `size`, the caller's `pieces` reading a text line or
    # a bullet's text as creole.
    def self.lay(lines : Array(String), size : Float64, m : TextMeasure, &) : Block
      rows = lines.map do |l|
        if RULE.matches?(l)
          Row.new(Kind::Rule, ([] of Creole::Piece), SEP_H, SEP_H)
        elsif DOUBLE_RULE.matches?(l)
          Row.new(Kind::Double, ([] of Creole::Piece), SEP_H, SEP_H)
        elsif bm = BULLET.match(l)
          ps = yield bm[1]
          Row.new(Kind::Bullet, ps, BULLET_W + width(ps, m), height(ps, size, m))
        else
          ps = yield l
          Row.new(Kind::Text, ps, width(ps, m), height(ps, size, m))
        end
      end
      Block.new(rows, rows.max_of?(&.width) || 0.0, rows.sum(&.height))
    end

    private def self.width(ps : Array(Creole::Piece), m : TextMeasure) : Float64
      ps.sum { |p| Creole.width(m, p) }
    end

    private def self.height(ps : Array(Creole::Piece), size : Float64, m : TextMeasure) : Float64
      ps.empty? ? m.line_height(size) : Creole.ascent(m, ps) + Creole.descent(m, ps)
    end

    # The block drawn with its text's top left at `x`, `y`.
    def self.draw(b : Block, x : Float64, y : Float64, m : TextMeasure) : Array(Item)
      items = [] of Item
      top = y
      b.rows.each do |r|
        case r.kind
        in .rule?
          items << RuleAt.new(top + SEP_DOWN)
        in .double?
          items << RuleAt.new(top + SEP_DOWN) << RuleAt.new(top + SEP_DOWN + DOUBLE)
        in .bullet?
          items << Dot.new(x + DOT_IN, top + r.height - DOT_UP, DOT_R)
          line(r.pieces, x + BULLET_W, top, m).each { |run| items << run }
        in .text?
          line(r.pieces, x, top, m).each { |run| items << run }
        end
        top += r.height
      end
      items
    end

    private def self.line(ps : Array(Creole::Piece), x : Float64, top : Float64, m : TextMeasure) : Array(TextRun)
      return [] of TextRun if ps.empty?
      Creole.runs(ps, x, top + Creole.ascent(m, ps), Creole.descent(m, ps), m)
    end
  end
end
