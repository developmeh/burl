module PlantUML::Description
  # An entity's picture as 1.2026.8's `EntityImageDescription` sizes a
  # `rectangle` (formal-spec 12 S3-S5; measured on c4-ctx1 to c4-ctx4,
  # 2026-11-08): its stereotype line, then its label's lines, stacked one
  # block, each line centered on the box, the box the block plus `PAD` on
  # every side.
  #
  # - Each stereotype is one `«stereo»` line in italic at
  #   `StereotypeFontSize`, counted 2 wider than its text (it alone sets the
  #   width of `System(a, "A")`: 47.892 of text in a box 69.892 wide).
  # - The label is split on its written `\n`s. An empty line is one blank at
  #   the font size; a `<$sprite>` line is the sprite alone; every other
  #   line is creole, `==` headings included, cut into words and spaces and
  #   filled greedily to `wrapWidth`, each line in its own size (the
  #   heading's words bold 16, the description's 14).
  # - Each line's baseline is the last one's plus its descent plus this
  #   one's ascent, as a sequence head stacks its name (11 S5).
  class EntityImage
    PAD = 10.0
    # The stereotype line's room beyond its text, each side.
    STEREO_ROOM =  1.0
    SIZE        = 14.0
    PLACE       = "description element"
    # What is left in a run once its creole is read, refused as markup by
    # the box title's narrower rule rather than `DiagramChecks.creole?`:
    # C4's technology lines carry `C#`, `|` and `[x]`, which 1.2026.8 draws
    # as written in an element's line and a link's label (12 S12).
    ESCAPE = ->(t : String) { Render::DiagramChecks.box_title_creole?(t) }

    record Line, pieces : Array(Render::Creole::Piece), width : Float64, room : Float64, stereotype : Bool

    # The text block's margins in each shape, left, right, top and bottom
    # (12 S17; measured on c4-db-*, c4-queue-*, 2026-11-08): a `database`
    # leaves room for its cylinder's caps, a `queue` for its drum's right end.
    MARGINS = {
      "rectangle" => {PAD, PAD, PAD, PAD},
      "database"  => {10.0, 10.0, 24.0, 5.0},
      "queue"     => {5.0, 15.0, 5.0, 5.0},
      "person"    => {PAD, PAD, PAD, PAD},
      "actor"     => {0.0, 0.0, 0.0, 0.0},
    }

    # A person's head, over its body (12 S20; `USymbolPerson`, read at
    # 149874a): a circle whose diameter is this times the square root of
    # the body's area.
    HEAD = 0.42

    getter entity : Entity
    getter lines : Array(Line)
    getter width : Float64
    getter height : Float64
    getter block : Float64
    # The person's head's diameter, which the body sits under; 0 for every
    # other shape.
    getter head : Float64 = 0.0

    # How many of `lines` are stereotype lines, drawn first.
    def stereotype_lines : Int32
      @lines.count(&.stereotype)
    end

    def initialize(@entity, @lines, @m : Render::TextMeasure)
      @block = @lines.max_of { |l| l.width + 2 * l.room }
      left, right, top, bottom = MARGINS[@entity.shape]
      @width = @block + left + right
      @height = @lines.sum { |l| line_height(l) } + top + bottom
      if @entity.shape == "person"
        @head = HEAD * Math.sqrt(@width * @height)
        @height += @head
      elsif actor?
        # The stereotype, the figure and the label, stacked, as wide as the
        # widest (`USymbolSimpleAbstract`, read at 149874a; 12 S21).
        @width = {@block, Actor.width}.max
        @height = @lines.sum { |l| line_height(l) } + Actor.height
      end
    end

    # With `hide`, the stereotype line is neither measured nor drawn
    # (`hide stereotype`; 12 T17).
    def self.of(e : Entity, style : Style, sprites : Hash(String, String), m : Render::TextMeasure, hide : Bool = false) : EntityImage
      lines = [] of Line
      check_escaped_breaks(e.label, PLACE, e.line_number)
      check_separators(e.label, PLACE, e.line_number)
      Actor.check(style, e.line_number) if e.shape == "actor"
      unless hide
        # One line per stereotype: the tags `$tags` writes, then the kind
        # (`«t»`, then `«container»`; 12 S19).
        # Upright under `FontStyle normal`, as C4 writes it for a node (12 S25).
        italic = !style.plain?(e.stereotypes, e.shape)
        e.stereotypes.each do |s|
          stereo = "«#{s}»"
          lines << Line.new([Render::Creole::Piece.new(stereo, italic: italic, size: style.stereotype_size)],
            m.width(stereo, style.stereotype_size, italic: italic), STEREO_ROOM, true)
        end
      end
      # `\l` and `\r` (C4's `Node_L`, `Node_R`) break a line as `\n` does, and
      # an element's lines stay centered (12 S26; b11, b13).
      e.label.split(LINE_BREAK).each do |l|
        if l.empty?
          lines << line([Render::Creole::Piece.new(" ", size: SIZE)], m)
          next
        end
        if Render::LabelTable::ROW.matches?(l)
          # Unmeasured in an element, where C4's `AddProperty` also writes it.
          raise Render::Refused.new("a property table (C4's AddProperty) in a #{PLACE}", e.line_number)
        end
        EntityImage.check_marks(l, PLACE, e.line_number)
        pieces = Render::Creole.pieces(l, SIZE, PLACE, e.line_number, headings: true, sprites: sprites, escape: ESCAPE)
        if pieces.any?(&.sprite)
          # An actor's label is drawn on the page, not on a fill, which a
          # sprite's colours are a gradient from: unmeasured.
          raise Render::Refused.new("a C4 sprite in an actor's label", e.line_number) if e.shape == "actor"
          lines << line(pieces, m)
        else
          wrap(pieces, style.wrap_width, e.line_number, m, PLACE).each { |ps| lines << line(ps, m) }
        end
      end
      new(e, lines, m)
    end

    private def self.line(pieces : Array(Render::Creole::Piece), m : Render::TextMeasure) : Line
      Line.new(pieces, pieces.sum { |p| Render::Creole.width(m, p) }, 0.0, false)
    end

    # Kana, CJK ideographs and their punctuation, as the sequence label's
    # wrap names them (`Render::MessageLabel::CJK`). Under `wrapWidth` the jar
    # draws each one as a `<text>` of its own (c4-ctx-cjk: `用`, `户`), and
    # may break a line between any two of them (`Neutron.isCjkOrJapanese`),
    # which is unmeasured: a line that would wrap with one in it is refused.
    CJK_RANGE = "\\x{3000}-\\x{303F}\\x{3040}-\\x{309F}\\x{30A0}-\\x{30FF}\\x{4E00}-\\x{9FFF}\\x{FF65}-\\x{FF9F}"
    CJK       = Regex.new("[#{CJK_RANGE}]")
    # A wrap's atoms: a run of spaces, one CJK glyph, or a run of anything
    # else.
    ATOM = Regex.new(" +|[#{CJK_RANGE}]|[^ #{CJK_RANGE}]+")

    # A line's creole that `Creole.pieces` reads as text and 1.2026.8 draws
    # styled: `--struck--`, a rule, a heading anywhere but a line's start.
    # Refused by name, as a sequence head's name is (`DiagramChecks`).
    def self.check_marks(line : String, place : String, at : Int32) : Nil
      text = (h = Render::Creole::HEADING.match(line)) ? h[2] : line
      if Render::DiagramChecks.creole_marks?(text, Render::DiagramChecks::LineMarks::Block) || SHORT_RULE.matches?(line.strip)
        raise Render::Refused.new("creole strike-through, a heading or a separator in a #{place}", at)
      end
      # A line that starts and ends `..`, 4 or more long: 1.2026.8 reads it as
      # creole's `..title..` separator and draws a rule (burl-support's
      # qd-g08, 31 dots, where burl drew dots; 2026-11-09). `...`, `..x`,
      # `....x` and `..x.` are text, and are drawn, and so is any line with a
      # `<size>` in front (25 dot lines measured on the jar).
      if line.size >= 4 && SEPARATOR.matches?(line)
        raise Render::Refused.new("a line that 1.2026.8 reads as a .. separator, in a #{place}", at)
      end
    end

    # A line that is only `--` or `__`: 1.2026.8 draws a separator rule for
    # each (burl-support's x41D and x62D, 2026-11-08), which the four-mark
    # rule of `creole_marks?` does not catch. `..` and `==` are the same
    # creole and unmeasured.
    SHORT_RULE = /\A(?:--|__|\.\.|==)\z/

    # Creole's `..` separator line, as 1.2026.8 reads it (`check_marks`).
    SEPARATOR = /\A\.\..*\.\.\z/

    # A line break: `\n`, or `\l` and `\r`, which C4's `Node_L`, `Node_R` and
    # their `Deployment_Node_` forms write (12 S26).
    LINE_BREAK = /\\[nlr]/

    # A `\l` or `\r` where they are not read: in a link's label, which C4
    # never writes them in. Refused by name.
    def self.check_aligned_breaks(label : String, place : String, at : Int32) : Nil
      if label.includes?("\\l") || label.includes?("\\r")
        raise Render::Refused.new("a \\l or \\r line break in a #{place}", at)
      end
    end

    # A `~` before a `\l` or a `\r`, unmeasured: refused by name, as one
    # before a `\n` is (`check_separators`).
    def self.check_escaped_breaks(label : String, place : String, at : Int32) : Nil
      # `\\n` (and `\\l`, `\\r`) as the preprocessor hands it over: 1.2026.8
      # draws `\n` as text, where LINE_BREAK would break after the first `\`
      # (burl-support-2, 2026-11-09: `Person(u, "User", "x\\nmore")`). C4's
      # macros split it themselves in a Rel's label and a technology, so it
      # never reaches here from those (e4, e5 draw EQ).
      if label.matches?(/\\\\[nlr]/)
        raise Render::Refused.new("a \\\\ before n, l or r (an escaped line break) in a #{place}", at)
      end
      if label.includes?("~\\l") || label.includes?("~\\r")
        raise Render::Refused.new("a ~ escaping a \\l or \\r line break in a #{place}", at)
      end
    end

    # User text that escapes the separators C4 writes around it (12 S12;
    # burl-support's break of 88db8c4e). A `[[` with no `]]` after it opens a
    # link that swallows every line break that follows: `Container(c, "Api",
    # "[beta] Java", "Desc")` writes `//<size:12>[[beta] Java]</size>//\n\nDesc`
    # and 1.2026.8 drops the description (t03, b1, x49T). A `~` before a line
    # break, or before the `**` C4 puts around a Rel's label, escapes it
    # (x40L: `Rel(u, c, "~", "HTTPS")` draws `****` and no technology line).
    # At a label's end, after its last line break, neither escapes anything,
    # and both are drawn (`a [[b c` as a description, `[beta] HTTPS` as a
    # Rel's technology).
    def self.check_separators(label : String, place : String, at : Int32) : Nil
      if (i = label.index("[[")) && !label.index("]]", i) && label.index("\\n", i)
        raise Render::Refused.new("an unclosed [[ ahead of a line break in a #{place}", at)
      end
      if label.includes?("~\\n") || label.includes?("~**\\n") || label.ends_with?("~**")
        raise Render::Refused.new("a ~ escaping a line break or C4's ** in a #{place}", at)
      end
    end

    # One line's pieces cut into words and spaces, each a piece in its run's
    # style, then filled greedily to `n` (12 S4; a sequence label's A7 fill,
    # 11 S16): a word that spans runs never breaks inside, and the space at
    # a break is dropped. Runs of spaces, and spaces at either end, are
    # unmeasured here and refused.
    def self.wrap(pieces : Array(Render::Creole::Piece), n : Float64, at : Int32, m : Render::TextMeasure, place : String) : Array(Array(Render::Creole::Piece))
      cut = pieces.flat_map { |p| p.text.scan(ATOM).map { |s| p.copy_with(text: s[0]) } }
      blank = ->(p : Render::Creole::Piece) { p.text.starts_with?(' ') }
      if cut.empty? || blank.call(cut.first) || blank.call(cut.last) || cut.any? { |p| blank.call(p) && p.text.size > 1 } ||
         cut.each_cons_pair.any? { |a, b| blank.call(a) && blank.call(b) }
        raise Render::Refused.new("a run of spaces in a #{place}'s line", at)
      end
      words = [[] of Render::Creole::Piece]
      cut.each { |p| blank.call(p) ? (words << [p] << [] of Render::Creole::Piece) : words.last << p }
      w = ->(ps : Array(Render::Creole::Piece)) { ps.sum { |p| Render::Creole.width(m, p) } }
      result = [words.first]
      width = w.call(words.first)
      words[1..].each_slice(2) do |pair|
        space, word = pair[0], pair[1]
        add = w.call(space) + w.call(word)
        if width + add <= n
          result.last.concat(space).concat(word)
          width += add
        else
          result << word
          width = w.call(word)
        end
      end
      if cut.any? { |p| p.text.matches?(CJK) } && w.call(cut) > n
        raise Render::Refused.new("CJK on a line that wraps, in a #{place}", at)
      end
      result
    end

    def ascent(l : Line) : Float64
      Render::Creole.ascent(@m, l.pieces)
    end

    # A line's height as Svek sums it: its ascent and descent added in
    # float, as Java's `FontMetrics.getStringBounds` returns them
    # (`FileFormat.getJavaDimension:273`, read at 149874a; a
    # `Rectangle2D.Float`, recalled). It shows only in the sixth decimal of a
    # node's size in inches: an actor's figure (61) over one bold 16 line is
    # 1.149889 to the jar, and 1.149890 summed in double (12 S21).
    def line_height(l : Line) : Float64
      (ascent(l) + descent(l)).to_f32.to_f64
    end

    def descent(l : Line) : Float64
      Render::Creole.descent(@m, l.pieces)
    end

    # The text runs, for the box whose top-left is `x`, `y`: each line
    # centered on the text block's middle (`MARGINS`), below a person's
    # head.
    def runs(x : Float64, y : Float64) : Array(Render::TextRun)
      line_runs(x, y).flat_map(&.[1])
    end

    # Each line with its runs, in `@lines`' order. An actor's lines are
    # centred on its box, the stereotype above the figure and the label
    # below it (12 S21).
    def line_runs(x : Float64, y : Float64) : Array({Line, Array(Render::TextRun)})
      if actor?
        cx = x + @width / 2
        baseline, below = y, 0.0
        return @lines.map_with_index do |l, k|
          baseline += below + ascent(l)
          below = descent(l)
          # The label's first line starts below the figure.
          baseline += Actor.height if !l.stereotype && (k == 0 || @lines[k - 1].stereotype)
          {l, Render::Creole.runs(l.pieces, cx - l.width / 2, baseline, below, @m)}
        end
      end
      left, _, top, _ = MARGINS[@entity.shape]
      cx = x + left + @block / 2
      baseline, below = y + @head + top, 0.0
      @lines.map do |l|
        baseline += below + ascent(l)
        below = descent(l)
        {l, Render::Creole.runs(l.pieces, cx - l.width / 2, baseline, below, @m)}
      end
    end

    def actor? : Bool
      @entity.shape == "actor"
    end

    # The stereotype line's height, which an actor's figure sits under.
    def stereo_height : Float64
      @lines.select(&.stereotype).sum { |l| line_height(l) }
    end
  end
end
