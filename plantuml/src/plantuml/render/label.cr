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
  # - the number is its own bold text, and the lines start 4 right of it
  #   (`1` then `x` at +7.8423 + 4; `10` at +15.6845 + 4; `100` at
  #   +23.5268 + 4); with no label the line is a no-break space, so an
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

    # Each line, as the texts drawn on it, left to right.
    getter lines : Array(Array(String))
    getter number : String?

    def initialize(@lines, @number)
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
    def self.trimmed(ctx : Context, piece : String) : {String, Float64}
      return {piece, 0.0} if piece.includes?('\t')
      return {piece.gsub(' ', ' '), 0.0} if !piece.empty? && piece.each_char.all?(' ')
      s = piece.lstrip(' ')
      lead = piece[0, piece.size - s.size]
      {s.rstrip(' '), lead.empty? ? 0.0 : ctx.measure.width(lead, size(ctx))}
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
        return new([] of Array(String), nil)
      end
      raw = text ? text.split("\\n") : [""]
      wrap = wrap_width(ctx, line)
      lines = wrap ? raw.flat_map { |l| wrapped(l, wrap, ctx, line) } : raw.map { |l| [l.empty? ? NBSP : l] }
      new(lines, number)
    end

    # The wrap width, from the first of these set (07, T2-T4; measured
    # 2026-10-05): `wrapWidth`, the style's, wins over both others, then
    # `wrapMessageWidth` over `maxMessageSize`. All three wrap alike.
    WRAP_KEYS = {"wrapwidth" => "wrapWidth", "wrapmessagewidth" => "wrapMessageWidth", "maxmessagesize" => "maxMessageSize"}

    private def self.wrap_width(ctx : Context, line : Int32) : Float64?
      key, v = WRAP_KEYS.each { |k, name| (s = ctx.skinparam(k)) && break({name, s}) } || return nil
      n = v.strip.to_i? || raise Refused.new("skinparam #{key} #{v}", line)
      raise Refused.new("skinparam #{key} #{v}", line) unless n > 0
      n.to_f
    end

    # A7's greedy wrap of one line into lines of word texts.
    private def self.wrapped(line : String, n : Float64, ctx : Context, at : Int32) : Array(Array(String))
      return [[NBSP]] if line.empty?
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

    def height(ctx : Context) : Float64
      @lines.size * ctx.measure.line_height(MessageLabel.size(ctx)) + 2 * MessageLabel.padding(ctx)[0] + 2 * text_pad(ctx)
    end

    # `skinparam padding N` (`TextPadding`): the text's block and the
    # number's are each N larger on every side. A label with no lines
    # draws no text, and is not padded.
    private def text_pad(ctx : Context) : Float64
      @lines.empty? ? 0.0 : TextPadding.of(ctx.diagram)
    end

    private def number_width(ctx : Context) : Float64
      (n = @number) ? ctx.measure.width(n, MessageLabel.size(ctx), bold: true) + NUMBER_GAP + 2 * text_pad(ctx) : 0.0
    end

    private def line_width(ctx : Context, line : Array(String)) : Float64
      line.sum { |t| ctx.measure.width(t, MessageLabel.size(ctx)) }
    end

    def width(ctx : Context) : Float64
      number_width(ctx) + (@lines.max_of? { |l| line_width(ctx, l) } || 0.0) + 2 * MessageLabel.padding(ctx)[0] + 2 * text_pad(ctx)
    end

    # The texts, the number first, for a label whose left edge is `x`
    # and whose first line starts at `top` (the line's top, not its
    # baseline). Each line sits in the block of the widest one by
    # `align`: left, centred, or right (measured 2026-10-05: `two` over
    # `lines here`, centred at +18.486, right at +36.972).
    def runs(ctx : Context, x : Float64, top : Float64, align : String = "left") : Array(TextRun)
      m = ctx.measure
      pad = MessageLabel.padding(ctx)[0] + text_pad(ctx)
      x, top = x + pad, top + pad
      lh = m.line_height(MessageLabel.size(ctx))
      first = top + m.ascent(MessageLabel.size(ctx))
      runs = [] of TextRun
      if n = @number
        runs << TextRun.new(n, x, first + (@lines.size - 1) * lh / 2, m.width(n, MessageLabel.size(ctx), bold: true), MessageLabel.size(ctx), bold: true)
      end
      lx = x + number_width(ctx)
      block = @lines.max_of? { |l| line_width(ctx, l) } || 0.0
      @lines.each_with_index do |texts, i|
        slack = block - line_width(ctx, texts)
        tx = lx + (align == "right" ? slack : align == "center" ? slack / 2 : 0.0)
        texts.each do |t|
          w = m.width(t, MessageLabel.size(ctx))
          drawn, dx = MessageLabel.trimmed(ctx, t)
          runs << TextRun.new(drawn, tx + dx, first + i * lh, m.width(drawn, MessageLabel.size(ctx)), MessageLabel.size(ctx))
          tx += w
        end
      end
      runs
    end
  end

  class Context
    @numbers : Hash(Int32, AutonumberFold::Number)? = nil

    # The autonumber element `index` takes, as the text drawn, or nil
    # when numbering is off for it. Slice 2 draws a number whose format
    # is bold digits (`<b>0</b>`, the default, and dotted numbers);
    # any other format is refused by name.
    def number(index : Int32, line : Int32) : String?
      numbers = (@numbers ||= AutonumberFold.fold(@diagram))
      return nil unless n = numbers[index]?
      begin
        markup, text = n.markup, n.text
      rescue e : AutonumberFold::NotImplemented
        raise Refused.new("an autonumber format: #{e.message}", line)
      end
      raise Refused.new("an autonumber format other than bold digits (#{markup})", line) unless markup == "<b>#{text}</b>"
      text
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
