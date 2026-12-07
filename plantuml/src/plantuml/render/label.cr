module PlantUML::Render
  # A message's label as the oracle draws it (A5, A6, A7): its lines, and
  # the autonumber in front of them when numbering is on. Every arrow
  # kind draws its label through this, so a self-message, a found
  # message and a return all measure and place text the same way.
  #
  # Measured on 1.2026.3 / 208af3a, 2026-10-05:
  # - `\n` breaks the label; each line is drawn one line height below the
  #   last, and an empty line as a no-break space (`x\n\ny`: `&#160;`,
  #   3.38 wide);
  # - the number is its own text, and the lines start 4 right of it
  #   (`1` then `x` at +7.8423 + 4; `10` at +15.6845 + 4; `100` at
  #   +23.5268 + 4). It is bold for a `<b>…</b>` format and regular for
  #   one with no creole (1.2026.8, 2026-11-06: `"0"` puts `m` at +7.436
  #   + 4, 08 T180); with no label the line is a no-break space, so an
  #   unlabelled numbered arrow still draws one line;
  # - the number's baseline is centred on the block: first line's
  #   baseline + (lines - 1) × line height / 2 (`first\nsecond`: 69.9649
  #   and 87.6709, the number at 78.8179);
  # - under `skinparam maxMessageSize N` (A7, T52) a line is cut into
  #   words, each drawn as its own text with a no-break space between,
  #   wrapped or not (`short label fits` at 200: five texts). Words join a
  #   line while it stays at most N wide; a word wider than N stands
  #   alone, unbroken (`averyveryverylongsingleword`, 180.0891 at 60).
  class MessageLabel
    SIZE       = 13.0 # a message's label, in points
    NUMBER_GAP =  4.0 # from the number's right edge to the lines
    NBSP       = "\u00A0"

    # Each line, as the pieces drawn on it, left to right: a word of a
    # wrapped line, or a run of one creole style (formal-spec 11).
    getter lines : Array(Array(Creole::Piece))
    getter number : Creole::Piece?
    # A table written in the label (`LabelTable`), drawn before the line
    # `table_at` of `lines` (11 S23).
    getter table : LabelTable?
    getter table_at : Int32

    def initialize(@lines, @number, @table = nil, @table_at = 0)
    end

    # `skinparam SequenceMessagePadding N` or `SequenceMessageMargin N` (07,
    # T56, T57; measured on 1.2026.3, 2026-10-05): the label takes N more on
    # every side, so its arrow is 2N lower and its row 2N taller, and its
    # texts move N right and down. Each draws an invisible rect just before
    # the texts: Padding around the whole, Margin around the texts. Both
    # set is refused, which of them wins being unmeasured.
    def self.padding(ctx : Context) : {Float64, Bool}
      p, m = ctx.skinparam("sequencemessagepadding"), ctx.skinparam("sequencemessagemargin")
      raise Refused.new("skinparam SequenceMessagePadding with SequenceMessageMargin") if p && m
      v = p || m || return {0.0, false}
      n = v.strip.to_i?
      raise Refused.new("skinparam #{p ? "SequenceMessagePadding" : "SequenceMessageMargin"} #{v}") unless n && n >= 0
      {n.to_f, !p.nil?}
    end

    # The invisible rect a padded label draws, for a label whose box (its
    # padding included) starts at `x`, `top`; nil with no padding.
    def box(ctx : Context, x : Float64, top : Float64) : Rect?
      n, outer = MessageLabel.padding(ctx)
      return nil if n == 0.0
      w, h = width(ctx), height(ctx)
      outer ? Rect.new(x, top, w, h) : Rect.new(x + n, top + n, w - 2 * n, h - 2 * n)
    end

    # A label's size: `ArrowFontSize`, else `defaultFontSize`, else 13
    # (07, T48: the autonumber follows it too).
    def self.size(ctx : Context) : Float64
      ctx.font_size("arrow", SIZE)
    end

    # The label of a message or return, or nil when it draws no text.
    # A piece of a line as drawn, and how far right of where it is sized
    # from: without the blanks at either end, from where its first
    # character would have been, as a note's line is (u59). A piece of
    # blanks alone is drawn as that many U+00A0. The line keeps its width
    # as written (measured 2026-10-11, 1.2026.8: `A -> B : x \ny` draws
    # `x`, the box as wide as `x `; `x\n y` draws `y` 3.38 in; the same
    # for a self, edge or return label and a participant's name).
    #
    # A creole run is trimmed the same way, its blanks measured in its own
    # size and style (11 S4: `x** b**` draws `b` 3.380 past the bold
    # run's start; a run of blanks alone is drawn as U+00A0s).
    def self.trimmed(ctx : Context, piece : Creole::Piece) : {String, Float64}
      Creole.trimmed(ctx.measure, piece)
    end

    # A piece's width in its own size and style.
    def self.width_of(ctx : Context, p : Creole::Piece) : Float64
      Creole.width(ctx.measure, p)
    end

    def self.of(text : String?, index : Int32, ctx : Context, line : Int32) : MessageLabel?
      number = ctx.number(index, line)
      if text.nil? && number.nil?
        # A padded message with no label still takes the padding: an empty
        # label 2N square (measured 2026-10-05). Under a margin the oracle
        # itself fails (`IllegalArgumentException: height=0.0`), so that
        # is refused by name.
        n, outer = padding(ctx)
        return nil if n == 0.0
        raise Refused.new("an unlabelled message under SequenceMessageMargin", line) unless outer
        return new([] of Array(Creole::Piece), nil)
      end
      raw = text ? Creole.label_lines(text) : [""]
      base = size(ctx)
      table, table_at = table(raw, number, base, ctx, line)
      wrap = wrap_width(ctx, line)
      # The lines drawn above a table, and below it: a line cut by a wrap
      # width is several (`pc06`).
      read = ->(ls : Array(String)) { ls.flat_map { |l| line_pieces(l, wrap, base, ctx, line) } }
      above = table_at ? read.call(raw[0...table_at]) : [] of Array(Creole::Piece)
      lines = above + read.call(table_at ? raw[table_at..].reject { |l| LabelTable.row?(l) } : raw)
      # A number is centred on lines of one height; on lines of mixed sizes
      # where it goes is unmeasured.
      if number && lines.any?(&.any?(&.size.!=(base)))
        raise Refused.new("creole <size> in a numbered label", line)
      end
      # A line of icons alone is shorter than a line of text, and 1.2026.8
      # centres it on the number's line (T13, `p21`), a rule this does not
      # draw.
      if number && lines.any? { |l| Creole.text_less?(l) }
        raise Refused.new("an OpenIconic icon alone on a line of a numbered label", line)
      end
      new(lines, number, table, above.size)
    end

    # One line of a label as the lines it draws: itself, or under a wrap
    # width the lines it is cut into.
    private def self.line_pieces(l : String, wrap : Float64?, base : Float64, ctx : Context, line : Int32) : Array(Array(Creole::Piece))
      # A `<U+…>` is drawn as its character, and a `[[…]]` as its link's
      # label, so a line holding either is cut as creole is, never as the
      # written text (11 S19, T22). Where a wrap cuts a `\\` (11 S28) is
      # unmeasured.
      raise Refused.new("a \\\\ in a wrapped label", line) if wrap && l.includes?("\\\\")
      if wrap && (Creole.markup?(l) || l.matches?(Creole::UNICODE_IN) || l.includes?("[["))
        wrapped_creole(l, wrap, base, ctx, line)
      elsif wrap
        wrapped(l, wrap, ctx, line).map { |ws| ws.map { |w| Creole::Piece.new(w, size: base) } }
      else
        [l.empty? ? [Creole::Piece.new(NBSP, size: base)] : Creole.pieces(l, base, "label", line, icons: true, underline: true, tilde: true, stars: true, unicode: true, links: true, plain_chars: true, backslashes: true)]
      end
    end

    # The label's table and the line it stands before, or nil when no line
    # is a table's row. Its rows are consecutive; a table beside a number
    # or under padding is unmeasured.
    private def self.table(raw : Array(String), number : Creole::Piece?, base : Float64, ctx : Context, line : Int32) : {LabelTable?, Int32?}
      first = raw.index { |l| LabelTable.row?(l) } || return {nil, nil}
      last = raw.rindex { |l| LabelTable.row?(l) }.as(Int32)
      raise Refused.new("two tables in a label", line) unless raw[first..last].all? { |l| LabelTable.row?(l) }
      raise Refused.new("a table in a numbered label", line) if number
      raise Refused.new("a table in a padded label", line) unless padding(ctx)[0] == 0.0 && TextPadding.of(ctx.diagram) == 0.0
      {LabelTable.of(raw[first..last], base, ctx.measure, line), first}
    end

    # The wrap width, from the first of these set (07, T2-T4; measured
    # 2026-10-05): `wrapWidth`, the style's, wins over both others, then
    # `wrapMessageWidth` over `maxMessageSize`. All three wrap alike.
    WRAP_KEYS = {"wrapwidth" => "wrapWidth", "wrapmessagewidth" => "wrapMessageWidth", "maxmessagesize" => "maxMessageSize"}

    private def self.wrap_width(ctx : Context, line : Int32) : Float64?
      key, v = WRAP_KEYS.each { |k, name| (s = ctx.skinparam(k)) && break({name, s}) } || return styled_wrap(ctx, line)
      n = v.strip.to_i? || raise Refused.new("skinparam #{key} #{v}", line)
      raise Refused.new("skinparam #{key} #{v}", line) unless n > 0
      n.to_f
    end

    # A `<style>` arrow MaximumWidth (plan 1354 S12c), which wraps a label as
    # maxMessageSize does (`Rose.java:289`, read at a00eddaf). `SeqStyle`
    # refuses it beside any of `WRAP_KEYS`, so none is set here. A whole
    # number is what pop25013 writes; any other is unmeasured.
    private def self.styled_wrap(ctx : Context, line : Int32) : Float64?
      v = SeqStyle.of(ctx.diagram).arrow_wrap || return nil
      n = v.strip.to_i?
      raise Refused.new("a <style> arrow MaximumWidth #{v.strip}", line) unless n && n > 0
      n.to_f
    end

    # A7's greedy wrap of one line into lines of word texts.
    private def self.wrapped(line : String, n : Float64, ctx : Context, at : Int32) : Array(Array(String))
      return [[NBSP]] if line.empty?
      raise Refused.new("CJK in a wrapped label", at) if line.matches?(CJK)
      raise Refused.new("a wrapped label with a run of spaces", at) if line.includes?("  ") || line != line.strip
      m = ctx.measure
      space = m.width(" ", MessageLabel.size(ctx))
      result = [[] of String]
      width = 0.0
      line.split(' ').each do |word|
        w = m.width(word, MessageLabel.size(ctx))
        if result.last.empty?
          result.last << word
          width = w
        elsif width + space + w <= n
          result.last << NBSP << word
          width += space + w
        else
          result << [word]
          width = w
        end
      end
      result
    end

    # Kana, CJK ideographs and their punctuation: 1.2026.8 may break a line
    # between any two of them (`Neutron.isCjkOrJapanese`), unmeasured here.
    CJK = /[\x{3000}-\x{303F}\x{3040}-\x{309F}\x{30A0}-\x{30FF}\x{4E00}-\x{9FFF}\x{FF65}-\x{FF9F}]/

    # One line of creole under a wrap width (11 S16): its runs cut into
    # words and spaces, each a piece of its own in its run's style, then
    # filled greedily as A7 fills a plain line. A word that spans runs
    # (`abc**def**`) never breaks inside, and the space at a break is
    # dropped (`Fission.getSplitted`). Blanks other than single spaces
    # between words and CJK are unmeasured, and refused. An icon is a word
    # of its own, or part of one, as in a line that does not wrap (11 S13).
    private def self.wrapped_creole(text : String, n : Float64, base : Float64, ctx : Context, at : Int32) : Array(Array(Creole::Piece))
      raise Refused.new("a wrapped label with a run of spaces", at) if text.includes?("  ") || text != text.strip
      if text.each_char.any? { |c| c != ' ' && c.whitespace? && !c.in?('\u00A0', '\u2007', '\u202F') }
        raise Refused.new("a wrapped label with a blank other than a space", at)
      end
      raise Refused.new("CJK in a wrapped label with creole", at) if text.matches?(CJK)
      pieces = Creole.pieces(text, base, "label", at, icons: true, underline: true, tilde: true, stars: true, unicode: true, links: true, plain_chars: true)
      cut = pieces.flat_map { |p| p.text.scan(/ +|[^ ]+/).map { |s| p.copy_with(text: s[0]) } }
      blank = ->(p : Creole::Piece) { p.text.starts_with?(' ') }
      # Spaces meeting across runs (`**a ** b`) are two texts, and a run's
      # edge at the line's: both unmeasured.
      if blank.call(cut.first) || blank.call(cut.last) || cut.each_cons_pair.any? { |a, b| blank.call(a) && blank.call(b) } ||
         cut.any? { |p| p.text.size > 1 && blank.call(p) }
        raise Refused.new("a wrapped label with a run of spaces", at)
      end
      words = [[] of Creole::Piece]
      cut.each { |p| blank.call(p) ? (words << [p] << [] of Creole::Piece) : words.last << p }
      m = ctx.measure
      w = ->(ps : Array(Creole::Piece)) { ps.sum { |p| Creole.width(m, p) } }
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
      result
    end

    def height(ctx : Context) : Float64
      @lines.sum { |l| ascent(ctx, l) + descent(ctx, l) } + (@table.try(&.height(ctx.measure)) || 0.0) +
        2 * MessageLabel.padding(ctx)[0] + 2 * text_pad(ctx)
    end

    # A line's largest ascent and descent, over its pieces' sizes (11 S5).
    private def ascent(ctx : Context, line : Array(Creole::Piece)) : Float64
      Creole.ascent(ctx.measure, line)
    end

    private def descent(ctx : Context, line : Array(Creole::Piece)) : Float64
      Creole.descent(ctx.measure, line)
    end

    # `skinparam padding N` (`TextPadding`): the text's block and the
    # number's are each N larger on every side. A label with no lines
    # draws no text, and is not padded.
    private def text_pad(ctx : Context) : Float64
      @lines.empty? ? 0.0 : TextPadding.of(ctx.diagram)
    end

    private def number_width(ctx : Context) : Float64
      (n = @number) ? MessageLabel.width_of(ctx, n) + NUMBER_GAP + 2 * text_pad(ctx) : 0.0
    end

    private def line_width(ctx : Context, line : Array(Creole::Piece)) : Float64
      line.sum { |p| MessageLabel.width_of(ctx, p) }
    end

    def width(ctx : Context) : Float64
      number_width(ctx) + block(ctx) + 2 * MessageLabel.padding(ctx)[0] + 2 * text_pad(ctx)
    end

    # The widest line, or the table when it is wider.
    private def block(ctx : Context) : Float64
      {@lines.max_of? { |l| line_width(ctx, l) } || 0.0, @table.try(&.width) || 0.0}.max
    end

    # The texts, the number first, for a label whose left edge is `x`
    # and whose first line starts at `top` (the line's top, not its
    # baseline). Each line sits in the block of the widest one by
    # `align`: left, centred, or right (measured 2026-10-05: `two` over
    # `lines here`, centred at +18.486, right at +36.972).
    #
    # Creole (formal-spec 11): each line's baseline is the last line's,
    # plus that line's largest descent, plus this one's largest ascent
    # (S5); a run smaller than its line sits with its descent on the
    # line's (S6); and each run starts where the last one's whole width
    # ended, its own blanks included (S4).
    def runs(ctx : Context, x : Float64, top : Float64, align : String = "left") : Array(TextRun | LabelRule)
      m = ctx.measure
      pad = MessageLabel.padding(ctx)[0] + text_pad(ctx)
      x, top = x + pad, top + pad
      runs = [] of TextRun | LabelRule
      if n = @number
        # Lines of one size (`MessageLabel.of` refuses others): centred.
        lh = m.line_height(MessageLabel.size(ctx))
        first = top + m.ascent(MessageLabel.size(ctx))
        drawn, dx = MessageLabel.trimmed(ctx, n)
        runs << TextRun.new(drawn, x + dx, first + (@lines.size - 1) * lh / 2, MessageLabel.width_of(ctx, n.copy_with(text: drawn)), n.size, bold: n.bold)
      end
      lx = x + number_width(ctx)
      block = block(ctx)
      baseline = top
      below = 0.0
      shift = ->(w : Float64) { lx + (align == "right" ? block - w : align == "center" ? (block - w) / 2 : 0.0) }
      # A table stands on the bottom of the line above it, and the next
      # line on its own bottom (11 S23).
      table = -> {
        @table.try do |t|
          runs.concat(t.drawn(shift.call(t.width), baseline + below, m))
          baseline, below = baseline + below + t.height(m), 0.0
        end
      }
      @lines.each_with_index do |pieces, i|
        table.call if i == @table_at
        baseline += below + ascent(ctx, pieces)
        below = descent(ctx, pieces)
        tx = shift.call(line_width(ctx, pieces))
        runs.concat(Creole.runs(pieces, tx, baseline, below, m))
      end
      table.call if @table_at >= @lines.size
      runs
    end
  end

  class Context
    @numbers : Hash(Int32, AutonumberFold::Number)? = nil

    # The autonumber element `index` takes, as the piece drawn, or nil
    # when numbering is off for it. A format of bold digits (`<b>0</b>`,
    # the default, and dotted numbers) draws the number bold, and one
    # with no creole at all (`0`, `[000]`, `Step 0`) in the label's
    # regular weight (08 T180). Any other creole is quirk 21, refused
    # permanently.
    def number(index : Int32, line : Int32) : Creole::Piece?
      numbers = (@numbers ||= AutonumberFold.fold(@diagram))
      return nil unless n = numbers[index]?
      begin
        markup, text = n.markup, n.text
      rescue e : AutonumberFold::NotImplemented
        raise Refused.new("an autonumber format: #{e.message}", line)
      end
      size = MessageLabel.size(self)
      return Creole::Piece.new(text, size: size) if markup == text
      return Creole::Piece.new(text, bold: true, size: size) if markup == "<b>#{text}</b>"
      raise Refused.new("an autonumber format with creole other than bold digits (#{markup})", line)
    end
  end

  # An autonumber command draws nothing itself; the fold numbers the
  # arrows after it.
  Tiles.register(Autonumber) { |_el, _index, _ctx| nil }

  {"maxmessagesize", "wrapmessagewidth", "wrapwidth", "sequencemessagealignment", "responsemessagebelowarrow",
   "sequencemessagepadding", "sequencemessagemargin"}.each do |key|
    DiagramChecks.accept_skinparam(key)
  end
end
