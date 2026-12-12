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
    #
    # A line here is already cut (`split_lines`), so `\n`, `\l`, `\r` and
    # `\\` left in it are text, and are drawn as written (12 S30). Creole
    # still reads a `\t` as a tab, after any number of `\` (`x\\\\tmore`
    # draws `x\\\`, a gap, `more`), and a `\~` loses a `\` by a rule not
    # read: both stay refused.
    ESCAPE = ->(t : String) do
      t.includes?("\\t") || t.includes?("\\~") || Render::DiagramChecks.box_title_creole?(t.gsub(/\\[nlr\\]/, ""))
    end

    record Line, pieces : Array(Render::Creole::Piece), width : Float64, room : Float64, stereotype : Bool

    # A `..title..` separator and the lines below it, to the next one
    # (12 S31): the jar cuts an element's body into sections at each, as a
    # note's body is cut at `--title--` (`BodyEnhanced2`).
    record Section, title : Line, body : Array(Line)

    # A separator's rule, one of the two pieces either side of its title.
    record Rule, x1 : Float64, x2 : Float64, y : Float64

    # The text block's margins in each shape, left, right, top and bottom
    # (12 S17; measured on c4-db-*, c4-queue-*, 2026-11-08): a `database`
    # leaves room for its cylinder's caps, a `queue` for its drum's right end.
    MARGINS = {
      "rectangle" => {PAD, PAD, PAD, PAD},
      "database"  => {10.0, 10.0, 24.0, 5.0},
      "queue"     => {5.0, 15.0, 5.0, 5.0},
      "person"    => {PAD, PAD, PAD, PAD},
      "actor"     => {0.0, 0.0, 0.0, 0.0},
      # A plain component (12 S32; `USymbolComponent2.getMargin`).
      "component" => {15.0, 25.0, 20.0, 10.0},
      # A node takes a component's margins (12 S37; `USymbolNode.getMargin`).
      "node" => {15.0, 25.0, 20.0, 10.0},
      # A note's leave room for its fold on the right (12 S58; `EntityImageNote`).
      "note" => {6.0, 15.0, 5.0, 5.0},
      # A file's are 10 all round (12 S45; `USymbolFile`).
      "file" => {PAD, PAD, PAD, PAD},
      # A card's are 10 left and right, 3 above and below (12 S46).
      "card" => {PAD, PAD, 3.0, 3.0},
      # A storage's are 10 all round (12 S49; `USymbolStorage`). A plain
      # database takes C4's, above (`USymbolDatabase`).
      "storage" => {PAD, PAD, PAD, PAD},
      # A folder's tab, 15 high, is above its name (12 S49; `USymbolFolder`
      # with no title: 13 and the tab's 15).
      "folder" => {PAD, 20.0, 28.0, PAD},
      # A frame's (12 S49; `USymbolFrame`).
      "frame" => {15.0, 25.0, 20.0, 10.0},
      # A cloud's are 15 all round (12 S50; `USymbolCloud`).
      "cloud" => {15.0, 15.0, 15.0, 15.0},
      # An interface is its 18 x 18 node; its name is drawn below it (12 S39).
      "interface" => {9.0, 9.0, 9.0, 9.0},
      # A port is its 12 x 12 node; its name is drawn beside it (12 S43).
      "port"    => {6.0, 6.0, 6.0, 6.0},
      "portin"  => {6.0, 6.0, 6.0, 6.0},
      "portout" => {6.0, 6.0, 6.0, 6.0},
      # A use case is its ellipse, fitted round its label (12 S52).
      "usecase" => {0.0, 0.0, 0.0, 0.0},
    }

    # A folder's tab's width with no title (12 S49; `USymbolFolder`'s 40).
    FOLDER_TAB = 40.0

    # A person's head, over its body (12 S20; `USymbolPerson`, read at
    # 149874a): a circle whose diameter is this times the square root of
    # the body's area.
    HEAD = 0.42

    getter entity : Entity
    # The lines above the first separator, the stereotype lines first.
    getter lines : Array(Line)
    getter sections : Array(Section)
    getter width : Float64
    getter height : Float64
    getter block : Float64
    # The person's head's diameter, which the body sits under; 0 for every
    # other shape.
    getter head : Float64 = 0.0
    # An actor's figure (12 S21, S51, S53), and its stroke's width, which
    # is the room round it (12 S53).
    getter figure : Actor::Figure
    getter t : Float64
    # A use case's label block's corner, from its box's (12 S52).
    @label_at = {0.0, 0.0}

    # How many of `lines` are stereotype lines, drawn first.
    def stereotype_lines : Int32
      @lines.count(&.stereotype)
    end

    # The margins this image's text block takes: its shape's, or 10 all
    # round for a component under `componentStyle rectangle` (12 S36).
    def margins : {Float64, Float64, Float64, Float64}
      return {10.0, 10.0, 10.0, 10.0} if @rect
      # A leaf-keyword symbol's are its own (12 S55), C4's rectangle and queue
      # MARGINS', and any other kind must be there.
      @entity.plain? && LEAF_KINDS.includes?(@entity.shape) ? Render::USymbol.margins(@entity.shape, @block) : MARGINS[@entity.shape]
    end

    # Whether a component is drawn as its box alone (12 S36).
    def rect? : Bool
      @rect
    end

    # The measure its text was read with.
    def measure : Render::TextMeasure
      @m
    end

    def initialize(@entity, @lines, @m : Render::TextMeasure, @sections = [] of Section, @rect : Bool = false, @family : String? = nil,
                   @figure : Actor::Figure = Actor::Figure::Awesome, @t : Float64 = Actor::T)
      @block = (@lines.map { |l| l.width + 2 * l.room } + @sections.map { |s| section_width(s) }).max? || 0.0
      left, right, top, bottom = margins
      @width = @block + left + right
      @height = @lines.sum { |l| line_height(l) } + @sections.sum { |s| section_height(s) } + top + bottom
      # A folder's tab, 40 wide, is as wide as its name or wider (12 S49).
      @width = {@width, FOLDER_TAB + left + right}.max if @entity.shape == "folder"
      if @entity.shape == "person"
        @head = HEAD * Math.sqrt(@width * @height)
        @height += @head
      elsif figure?
        # The stereotype, the figure and the label, stacked, as wide as the
        # widest (`USymbolSimpleAbstract`, read at 149874a; 12 S21).
        @width = {@block, figure_width}.max
        @height = @lines.sum { |l| line_height(l) } + figure_height
      elsif usecase?
        margin = @entity.business ? Usecase::BUSINESS_MARGIN : 0.0
        @width, @height, dx, dy = Usecase.fit(@lines.map { |l| {l.width + 2 * l.room, l.width, line_height(l), ascent(l)} }, margin)
        @label_at = {dx, dy}
      end
    end

    # An actor's figure and its stroke's width, which is its room (12 S51,
    # S53): a plain actor's is its diagram's `actorStyle`, the stick man by
    # default, and a business actor's always the stick man. C4's actor is
    # the awesome one.
    private def self.figure_of(e : Entity, style : Style) : {Actor::Figure, Float64}
      return {Actor::Figure::Awesome, Actor::T} unless e.shape == "actor"
      unless e.plain?
        Actor.check(style, e.line_number)
        return {Actor::Figure::Awesome, Actor::T}
      end
      figure = e.business ? Actor::Figure::Stick : style.actor_figure
      t = ElementColor.paint(e.color, Draw::COMPONENT_PAINT, e.line_number).width
      raise Render::Refused.new("a line style on an awesome actor", e.line_number) if figure.awesome? && t != Actor::T
      {figure, t}
    end

    # A plain actor's or use case's stereotypes, italic, with 1 of room
    # each side: an actor's above its figure (12 S53), a use case's above
    # its label in the block its ellipse is fitted round (12 S54;
    # use-case-diagram-13).
    private def self.usecase_stereos(e : Entity, m : Render::TextMeasure) : Array(Line)
      return [] of Line unless e.shape.in?("actor", "usecase") && e.plain?
      e.stereos.map do |s|
        piece = Render::Creole::Piece.new("«#{s}»", italic: true, size: SIZE)
        Line.new([piece], Render::Creole.width(m, piece), STEREO_ROOM, true)
      end
    end

    # With `hide`, the stereotype line is neither measured nor drawn
    # (`hide stereotype`; 12 T17).
    def self.of(e : Entity, style : Style, sprites : Hash(String, String), m : Render::TextMeasure, hide : Bool = false) : EntityImage
      head_lines = [] of Line
      check_escaped_breaks(e.label, PLACE, e.line_number)
      check_separators(e.label, PLACE, e.line_number)
      figure, t = figure_of(e, style)
      unless hide || e.plain?
        # One line per stereotype: the tags `$tags` writes, then the kind
        # (`«t»`, then `«container»`; 12 S19).
        # Upright under `FontStyle normal`, as C4 writes it for a node (12 S25).
        italic = !style.plain?(e.stereotypes, e.shape)
        e.stereotypes.each do |s|
          stereo = "«#{s}»"
          head_lines << Line.new([Render::Creole::Piece.new(stereo, italic: italic, size: style.stereotype_size)],
            m.width(stereo, style.stereotype_size, italic: italic), STEREO_ROOM, true)
        end
      end
      # A plain component's stereotypes, italic, in its font and size
      # (12 S44); Courier is measured as the monospace, upright or not.
      plain_size, mono = SIZE, false
      if e.shape == "component" && e.plain?
        plain_size = style.component_size
        mono = style.component_family.try(&.[1]) || false
        unless hide
          e.stereos.each do |s|
            piece = Render::Creole::Piece.new("«#{s}»", italic: true, size: plain_size, mono: mono)
            head_lines << Line.new([piece], Render::Creole.width(m, piece), STEREO_ROOM, true)
          end
        end
      end
      head_lines.concat(usecase_stereos(e, m)) unless hide
      sections = [] of Section
      # `\l` and `\r` (C4's `Node_L`, `Node_R`) break a line as `\n` does, and
      # an element's lines stay centered (12 S26; b11, b13).
      # A component whose brackets hold nothing has no line (12 S35).
      labels = (e.plain? && e.label.empty?) || e.shape == "interface" || e.port? ? [] of String : split_lines(e.label)
      labels.each do |l|
        if title = separator_title(l, e.line_number)
          unless e.shape.in?("rectangle", "person")
            # A database draws the title on a box of its own, and a queue
            # and an actor are unmeasured (c4-sep-db, c4-sep-queue).
            raise Render::Refused.new("a .. separator in a #{e.shape}", e.line_number)
          end
          pieces = Render::Creole.pieces(title, SIZE, PLACE, e.line_number, escape: ESCAPE)
          raise Render::Refused.new("a C4 sprite in a .. separator's title", e.line_number) if pieces.any?(&.sprite)
          sections << Section.new(line(pieces, m), [] of Line)
          next
        end
        lines = sections.last?.try(&.body) || head_lines
        if l.empty?
          lines << line([Render::Creole::Piece.new(" ", size: SIZE)], m)
          next
        end
        if Render::LabelTable::ROW.matches?(l)
          # Unmeasured in an element, where C4's `AddProperty` also writes it.
          raise Render::Refused.new("a property table (C4's AddProperty) in a #{PLACE}", e.line_number)
        end
        EntityImage.check_marks(l, PLACE, e.line_number)
        pieces = Render::Creole.pieces(l, plain_size, PLACE, e.line_number, headings: true, sprites: sprites, escape: ESCAPE)
        pieces = pieces.map(&.copy_with(mono: true)) if mono
        if pieces.any?(&.sprite)
          # An actor's label is drawn on the page, not on a fill, which a
          # sprite's colours are a gradient from: unmeasured.
          raise Render::Refused.new("a C4 sprite in an actor's label", e.line_number) if e.shape == "actor"
          raise Render::Refused.new("a C4 sprite below a .. separator", e.line_number) unless sections.empty?
          lines << line(pieces, m)
        elsif e.plain?
          # A plain component's line is not wrapped: no wrapWidth is set (12 S32).
          lines << line(pieces, m)
        else
          wrap(pieces, style.wrap_width, e.line_number, m, PLACE).each { |ps| lines << line(ps, m) }
        end
      end
      new(e, head_lines, m, sections, e.shape == "component" && style.component_rect?, mono ? style.component_family.try(&.[0]) : nil, figure, t)
    end

    # A label cut into lines as 1.2026.10's `Display.getWithNewlines` cuts
    # it (12 S30): `\n`, `\l` and `\r` end a line, `\\` is one `\`, and any
    # other `\` is kept with what follows it, `\t` included, which creole
    # reads as a tab later. So `x\\nmore` is the one line `x\nmore`
    # (c4-esc-desc-n), and `x\\\\` is `x\\` (c4-esc-desc-pair).
    def self.split_lines(label : String) : Array(String)
      lines = [] of String
      line = String::Builder.new
      reader = Char::Reader.new(label)
      while reader.has_next?
        c = reader.current_char
        n = reader.next_char
        if c == '\\' && n.in?('n', 'l', 'r', '\\')
          if n == '\\'
            line << '\\'
          else
            lines << line.to_s
            line = String::Builder.new
          end
          reader.next_char
        else
          line << c
        end
      end
      lines << line.to_s
    end

    # The letters of a label's line breaks, in order: `n`, `l` or `r`, as
    # `split_lines` reads them, so an escaped `\\l` is none.
    def self.breaks(label : String) : Array(Char)
      found = [] of Char
      reader = Char::Reader.new(label)
      while reader.has_next?
        c = reader.current_char
        n = reader.next_char
        if c == '\\' && n.in?('n', 'l', 'r', '\\')
          found << n unless n == '\\'
          reader.next_char
        end
      end
      found
    end

    # A separator's title: a line that starts and ends `..`, 4 or more
    # long, less those and trimmed (12 S31; `.....` titles `.`, `.. a ..`
    # titles `a`). `....`, whose title is empty, draws its rule at the
    # top of a section 8 high (c4-sep-untitled), unread, and is refused.
    def self.separator_title(line : String, at : Int32) : String?
      return nil unless line.size >= 4 && SEPARATOR.matches?(line)
      title = line[2...-2].strip
      raise Render::Refused.new("an untitled .. separator in a #{PLACE}", at) if title.empty?
      check_marks(title, PLACE, at, separator: false)
      title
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
    def self.check_marks(line : String, place : String, at : Int32, separator : Bool = true) : Nil
      h = Render::Creole::HEADING.match(line)
      text = h ? h[2] : line
      # A heading is one stripe, so `== ..x..` is drawn as written
      # (c4-sep-name, c4-sep-boundary-title; 12 S31).
      marks = h && text.strip.matches?(Render::DiagramChecks::DOTTED) ? Render::DiagramChecks::LineMarks::None : Render::DiagramChecks::LineMarks::Block
      # The line is already cut (`split_lines`), so a `\n` left in it is text.
      if Render::DiagramChecks.creole_marks?(text, marks, split: false) || SHORT_RULE.matches?(line.strip)
        raise Render::Refused.new("creole strike-through, a heading or a separator in a #{place}", at)
      end
      # A line that starts and ends `..`, 4 or more long: 1.2026.8 reads it as
      # creole's `..title..` separator and draws a rule (burl-support's
      # qd-g08, 31 dots, where burl drew dots; 2026-11-09). `...`, `..x`,
      # `....x` and `..x.` are text, and are drawn, and so is any line with a
      # `<size>` in front (25 dot lines measured on the jar). An element
      # draws it (`separator_title`; 12 S31); a title and a link's label
      # refuse it, and a separator's own title is text.
      if separator && line.size >= 4 && SEPARATOR.matches?(line)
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

    # A `\l` or `\r` where they are not read: in a link's label, which C4
    # never writes them in. Refused by name. An escaped `\\l` is text.
    def self.check_aligned_breaks(label : String, place : String, at : Int32) : Nil
      if breaks(label).any? { |b| b != 'n' }
        raise Render::Refused.new("a \\l or \\r line break in a #{place}", at)
      end
    end

    # A `~` before a `\l` or a `\r`, unmeasured: refused by name, as one
    # before a `\n` is (`check_separators`).
    def self.check_escaped_breaks(label : String, place : String, at : Int32) : Nil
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
      if figure?
        cx = x + @width / 2
        baseline, below = y, 0.0
        # A plain actor's label lines are left-aligned in their block, which
        # is centered, as a plain component's are (12 S51; c04's
        # `Another\nactor`).
        label = @lines.reject(&.stereotype).max_of?(&.width) || 0.0
        return @lines.map_with_index do |l, k|
          baseline += below + ascent(l)
          below = descent(l)
          # The label's first line starts below the figure.
          baseline += figure_height if !l.stereotype && (k == 0 || @lines[k - 1].stereotype)
          lx = @entity.plain? && !l.stereotype ? cx - label / 2 : cx - l.width / 2
          {l, Render::Creole.runs(l.pieces, lx, baseline, below, @m)}
        end
      end
      if usecase?
        # Each line centered in the block the ellipse was fitted round
        # (12 S52).
        bx, by = x + @label_at[0], y + @label_at[1]
        baseline, below = by, 0.0
        return @lines.map do |l|
          baseline += below + ascent(l)
          below = descent(l)
          {l, Render::Creole.runs(l.pieces, bx + (@block - l.width) / 2, baseline, below, @m)}
        end
      end
      left, _, top, _ = margins
      cx = x + left + @block / 2
      baseline, below = y + @head + top, 0.0
      # A plain component's label lines are left-aligned in their block
      # (12 S32; k06), and that block and each stereotype line are centred
      # (12 S44; d07, a04).
      label = @lines.reject(&.stereotype).max_of?(&.width) || 0.0
      @lines.map do |l|
        baseline += below + ascent(l)
        below = descent(l)
        lx = @entity.plain? && !l.stereotype ? cx - label / 2 : cx - l.width / 2
        {l, Render::Creole.runs(l.pieces, lx, baseline, below, @m)}
      end
    end

    # Everything the text block draws, in the jar's order (12 S31): the
    # lines above the first separator, then each section's lines, the rule
    # left of its title, the title, and the rule right of it
    # (`TextBlockLineBefore.drawU` draws its block before its line).
    #
    # A section starts where the line above it ends, at `top`. Its rule is
    # half its title's height th below that; the title's top is 0.5 above
    # `top`, centered on the box, and the rule runs from the box's left + 1
    # to its right - 1, broken around the title. The section's lines start
    # th below `top`, as a block placed at the section's left and each line
    # centered in it.
    def drawn(x : Float64, y : Float64) : Array(Render::TextRun | Rule)
      acc = [] of Render::TextRun | Rule
      line_runs(x, y).each { |(_, ts)| acc.concat(ts) }
      return acc if @sections.empty?
      left, _, top, _ = margins
      cx = x + left + @block / 2
      at = y + @head + top + @lines.sum { |l| line_height(l) }
      @sections.each do |s|
        th, tw = line_height(s.title), s.title.width
        lw = s.body.max_of?(&.width) || 0.0
        x0 = cx - section_width(s) / 2
        baseline, below = at + th, 0.0
        s.body.each do |l|
          baseline += below + ascent(l)
          below = descent(l)
          acc.concat(Render::Creole.runs(l.pieces, x0 + (lw - l.width) / 2, baseline, below, @m))
        end
        tx, rule = cx - tw / 2, at + th / 2
        acc << Rule.new(x + 1, tx, rule)
        acc.concat(Render::Creole.runs(s.title.pieces, tx, at - 0.5 + ascent(s.title), descent(s.title), @m))
        acc << Rule.new(tx + tw, x + @width - 1, rule)
        at += section_height(s)
      end
      acc
    end

    # The text block onto `items`, for the box whose top-left is `x`, `y`
    # in paint `p`: the stereotype lines in its stereotype font, the rest
    # in its font, a sprite in its fill and font, and each separator's
    # rule dotted 1,2 and 1 wide in its border colour (c4-desc-dots,
    # c4-sep-person; 12 S31).
    def draw_text(items : Array(Render::DL::Prim), x : Float64, y : Float64, p : Style::Paint) : Nil
      if !@sections.empty? && p.diagonal
        raise Render::Refused.new("a .. separator in an element with a diagonal corner", @entity.line_number)
      end
      k = -1
      drawn(x, y).each do |t|
        if t.is_a?(Rule)
          items << Render::DL::Line.new(t.x1, t.y, t.x2, t.y, Render::DL::Paint.new(stroke: Render::DL::Stroke.new(p.border, 1.0, [1.0, 2.0])))
          next
        end
        k += 1
        if name = t.sprite
          items << Render::Sprite.prim(name, t.x, t.y, t.size, Render::DL::Colour.new(p.fill), Render::DL::Colour.new(p.font), t.scale)
        else
          fill = k < stereotype_lines ? p.stereo_font : p.font
          # A monospace run is written in its named family (12 S44).
          if (f = @family) && t.mono
            Render::Draw.text(items, t.copy_with(mono: false), fill: fill, family: f)
          else
            Render::Draw.text(items, t, fill: fill)
          end
        end
      end
    end

    # A section's width: its title's and 4 each side, or its lines' and 3
    # each side, whichever is wider (`TextBlockLineBefore`; w1, w2).
    def section_width(s : Section) : Float64
      {s.title.width + 8, (s.body.max_of?(&.width) || 0.0) + 6}.max
    end

    # A section's height: half its title's height above the rule, then the
    # title's height or its lines' and 4 more after half the title's,
    # whichever is taller (s05, s06, w5).
    def section_height(s : Section) : Float64
      th = line_height(s.title)
      th / 2 + {th, th / 2 + s.body.sum { |l| line_height(l) } + 4}.max
    end

    def actor? : Bool
      @entity.shape == "actor"
    end

    # Drawn as a figure over its label (`USymbolSimpleAbstract`): an actor (12
    # S21, S51), or a `boundary`, `control` or `entity` (12 S56).
    def figure? : Bool
      actor? || Render::USymbol::FIGURES.includes?(@entity.shape)
    end

    def figure_width : Float64
      actor? ? Actor.width(@figure, @t) : Render::USymbol::Figure.width(@entity.shape)
    end

    def figure_height : Float64
      actor? ? Actor.height(@figure, @t) : Render::USymbol::Figure.height(@entity.shape)
    end

    def usecase? : Bool
      @entity.shape == "usecase"
    end

    # A business actor or use case (12 S53, S54).
    def business? : Bool
      @entity.business
    end

    # The stereotype line's height, which an actor's figure sits under.
    def stereo_height : Float64
      @lines.select(&.stereotype).sum { |l| line_height(l) }
    end
  end
end
