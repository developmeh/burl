# The numbering fold (06-autonumber.md, *The numbering fold*).

module PlantUML
  # Which number each message gets: a pure function over a parsed
  # diagram's element stream, in source order, with the reference
  # implementation's five-field state (06-autonumber.md, *The state*).
  #
  # Every `Message` and every `Return` consumes a number while numbering
  # is running; nothing else touches the state except `Autonumber`
  # elements. The parser has already refused every line the reference
  # implementation crashes on (D10), so the fold meets no unset number.
  #
  # ```
  # d = PlantUML.parse("autonumber 10 5\nA -> B : one\nA -> B : two")
  # n = PlantUML::AutonumberFold.fold(d)
  # n[1].try(&.markup) # => "<b>10</b>"
  # n[2].try(&.markup) # => "<b>15</b>"
  # ```
  module AutonumberFold
    # The format a start without one uses (`AutoNumber.java`).
    DEFAULT_FORMAT = "<b>0</b>"

    # The creole tags a number's visible text drops, each measured to
    # draw as styling and no text: `<b>`, `<font ...>` and `<size:...>`
    # in T24, T26 and T27; `<u> <i> <s> <color:...> <back:...> <&icon>`
    # and their closers in T47.
    TEXT_TAGS = %r(</?(?:b|u|i|s)>|<(?:color|back|size):[^<>]*>|</(?:color|back|size|font)>|<font(?:\s[^<>]*)?>|<&[^<>]*>)

    # Inline creole the visible text does not interpret, refused by name
    # wherever it stands: the oracle draws each differently from its
    # characters (T47, T48). These are FontStyle's doubled marks and
    # guillemets; `~~`, `~`, `[[`, tags and entities have narrower rules
    # in `Number#text`, each the shape T47 and T48 measured.
    TEXT_REFUSED = {"**", "//", "__", "--", "<<"}

    # Line-level creole (`CreoleStripeSimpleParser.java:69-76`), which
    # the oracle reads off the whole number and draws without its marks
    # (T48): a leading `#`, `=` or `*`, a `|...|` table row, a `..x..`
    # line. `--x--` is refused as `--` above.
    TEXT_LINE_MARKS = {
      /\A#/            => "numbered list #",
      /\A=/            => "heading =",
      /\A\*/           => "list *",
      /\A\|.*\|\z/     => "table |",
      /\A\.\..*\.\.\z/ => "line ..",
    }

    # A part of `java.text.DecimalFormat` this formatter does not
    # implement. Plan 193's ruling (Paul, 2026-10-04): a subset, and the
    # rest refused by name rather than approximated.
    class NotImplemented < Exception
      def initialize(feature : String, pattern : String)
        super("not implemented: #{feature} (pattern #{pattern.inspect})")
      end
    end

    # The number one element took: a dotted value, or a plain value with
    # the format it is drawn in.
    struct Number
      getter value : Int32
      getter dotted : String?
      getter format : String

      def initialize(@value, @dotted, @format)
      end

      # The string the fold hands the drawing, before creole: a dotted
      # number is `<b>d.d.d</b>` whatever the format (T12, T13); a plain
      # one is the format's output.
      def markup : String
        if d = dotted
          "<b>#{d}</b>"
        else
          AutonumberFold.format(format, value)
        end
      end

      # The visible text: the markup with the tags removed that the
      # reference implementation was measured to draw as styling only
      # (`TEXT_TAGS`). Every shape the oracle was measured drawing as its
      # own characters is kept (a lone `<` or `>`, `^^`, `,,`, `%`, an
      # unclosed `[[`, a `~` before a letter, digit, space or the end);
      # every other creole shape is refused by name, and so is any
      # `<...>` not on the list -- the oracle draws `<x>` literally, but
      # which tags are creole is a list this does not carry
      # (06-autonumber.md, T47 and T48).
      def text : String
        m = markup
        TEXT_REFUSED.each do |mark|
          raise NotImplemented.new("creole #{mark}", format) if m.includes?(mark)
        end
        TEXT_LINE_MARKS.each do |re, name|
          raise NotImplemented.new("creole #{name}", format) if re.matches?(m)
        end
        raise NotImplemented.new("creole link [[", format) if m.matches?(/\[\[.*\]\]/)
        raise NotImplemented.new("creole entity &...;", format) if m.matches?(/&(?:#\d+|\w+);/)
        text_tildes(m)
        text_backslashes(m)
        rest = text_strip_tags(m)
        if tag = rest.match(/<[^<>]*>/)
          raise NotImplemented.new("creole tag #{tag[0]}", format)
        end
        rest
      end

      # `TEXT_TAGS` removed in order. An opener is dropped; a closer only
      # when it closes the innermost open tag of its name with something
      # drawn since it opened. The oracle draws a stray closer literally
      # (`</b>7`, `7</b>`), and an empty pair's closer too for `b u i s
      # back` though not for `color` or `size` (T49), so every closer
      # that is not that plain case is refused by name rather than
      # modelled.
      private def text_strip_tags(m : String) : String
        drawn = String::Builder.new
        open = [] of {String, Int32}
        count = 0
        pos = 0
        while tag = TEXT_TAGS.match(m, pos)
          before = m[pos...tag.begin(0)]
          drawn << before
          count += before.size
          if closer = tag[0].lchop?("</").try(&.rchop(">"))
            top = open.last?
            unless top && top[0] == closer && count > top[1]
              raise NotImplemented.new("creole #{tag[0]} with nothing drawn inside an open <#{closer}>", format)
            end
            open.pop
          elsif name = tag[0].match(/\A<(b|u|i|s|color|back|size|font)\b/).try(&.[1])
            open << {name, count}
          end
          pos = tag.end(0)
        end
        drawn << m[pos..]
        drawn.to_s
      end

      # `~~` closed by a second `~~` is a wave underline (T47); one
      # unclosed `~~` is drawn as written (T48). A single `~` is drawn as
      # written before a letter, a digit, a space or the end (T47, T48),
      # and escapes anything else (`~[`, `~**`, `~<b>`: T47, T48).
      private def text_tildes(m : String) : Nil
        raise NotImplemented.new("creole ~~", format) if m.includes?("~~~") || m.scan("~~").size >= 2
        pair = m.index("~~")
        m.each_char_with_index do |ch, i|
          next unless ch == '~'
          next if pair && (i == pair || i == pair + 1)
          after = m[i + 1]?
          next if after.nil? || after.whitespace? || after.letter? || after.number?
          raise NotImplemented.new("creole ~ escape", format)
        end
      end

      # `\\`, `\n` and `\x` are drawn as written; `\t` is not (T47, T48).
      # Any other backslash was not measured.
      private def text_backslashes(m : String) : Nil
        i = 0
        while i < m.size
          if m[i] == '\\'
            after = m[i + 1]?
            raise NotImplemented.new("creole backslash \\#{after}", format) unless after && {'\\', 'n', 'x'}.includes?(after)
            i += 1
          end
          i += 1
        end
      end
    end

    # The fold's state as it walks the stream.
    private class State
      property running = false
      property components : Array(Int32)? = nil
      property separators = [] of String
      property increment = 1
      property format = DEFAULT_FORMAT

      def start(a : Autonumber) : Nil
        @running = true
        @components = (a.components || [1]).dup
        @separators = (a.separators || [] of String).dup
        @increment = a.increment || 1
        @format = a.format || DEFAULT_FORMAT
      end

      def resume(a : Autonumber) : Nil
        @running = true
        a.increment.try { |i| @increment = i }
        a.format.try { |f| @format = f }
      end

      # `DottedNumber.incrementIntermediate`: bump one component and set
      # every later one to 1, running or not (T14).
      def inc(a : Autonumber) : Nil
        comps = components || return
        k = a.component || (comps.size == 1 ? 0 : comps.size - 2)
        return unless k < comps.size
        comps[k] = comps[k] &+ 1
        ((k + 1)...comps.size).each { |i| comps[i] = 1 }
      end

      # `getNextMessageNumber`: the number, then the last component
      # stepped, wrapping as Java's `int` does.
      def take : Number?
        comps = components
        return nil unless running && comps
        number = Number.new(comps.last, comps.size > 1 ? dotted(comps) : nil, format)
        comps[-1] = comps[-1] &+ increment
        number
      end

      private def dotted(comps) : String
        String.build do |io|
          comps.each_with_index do |c, i|
            io << separators[i - 1] if i > 0
            io << c
          end
        end
      end
    end

    # Each element's number, by 0-based element index; a message or
    # return with no number, and every other element, is absent.
    def self.fold(diagram : Diagram) : Hash(Int32, Number)
      state = State.new
      numbers = {} of Int32 => Number
      diagram.elements.each_with_index do |el, i|
        case el
        when Autonumber
          case el.action
          in .start?  then state.start(el)
          in .stop?   then state.running = false
          in .resume? then state.resume(el)
          in .inc?    then state.inc(el)
          end
        when Message, Return
          state.take.try { |n| numbers[i] = n }
        end
      end
      numbers
    end

    # `new DecimalFormat(pattern).format(value)`, for the subset of
    # patterns that are a literal prefix, a run of `#` and `0`, and a
    # literal suffix, with `'` quoting. Under en-US, the reference
    # implementation's measured default (D15). Anything else raises
    # `NotImplemented` naming the feature.
    def self.format(pattern : String, value : Int32) : String
      prefix, zeros, suffix, negative = parse(pattern)
      raise NotImplemented.new("negative subpattern ;", pattern) if negative && value < 0
      digits = value.to_i64.abs.to_s.rjust({zeros, 1}.max, '0')
      "#{value < 0 ? "-" : ""}#{prefix}#{digits}#{suffix}"
    end

    # The pattern as {prefix, minimum integer digits, suffix, whether it
    # has a negative subpattern}.
    private def self.parse(pattern : String) : {String, Int32, String, Bool}
      prefix = String::Builder.new
      suffix = String::Builder.new
      zeros = 0
      phase = 0 # 0 prefix, 1 number, 2 suffix
      in_quote = false
      negative = false
      chars = pattern.chars
      pos = 0
      while pos < chars.size
        ch = chars[pos]
        affix = phase == 0 ? prefix : suffix
        if in_quote
          if ch == '\'' && chars[pos + 1]? == '\''
            affix << '\''
            pos += 1
          elsif ch == '\''
            in_quote = false
          else
            affix << ch
          end
        elsif phase == 1 && (ch == '#' || ch == '0')
          zeros += 1 if ch == '0'
        elsif ch == '#' || ch == '0' || ch == ',' || ch == '.'
          feature_refused(ch, phase, pattern)
          phase = 1
          zeros += 1 if ch == '0'
        elsif ch == 'E' && phase == 1
          raise NotImplemented.new("exponent E", pattern)
        elsif ch == '\''
          phase = 2 if phase == 1
          affix = phase == 0 ? prefix : suffix
          if chars[pos + 1]? == '\''
            affix << '\''
            pos += 1
          else
            in_quote = true
          end
        elsif ch == ';'
          # The negative subpattern: a non-negative value never uses it
          # (T24 `0;(0)`), and a negative one, which the 32-bit wrap
          # reaches, is refused by `format` (T46).
          negative = true
          break
        elsif ch == '%' || ch == '‰' || ch == '¤'
          raise NotImplemented.new({'%' => "percent %", '‰' => "per mille ‰", '¤' => "currency ¤"}[ch], pattern)
        else
          phase = 2 if phase == 1
          (phase == 0 ? prefix : suffix) << ch
        end
        pos += 1
      end
      {prefix.to_s, zeros, suffix.to_s, negative}
    end

    # A number character the subset does not take: grouping, a decimal
    # point, or any number character once the suffix has begun (T25:
    # the reference implementation joins it back to the number).
    private def self.feature_refused(ch : Char, phase : Int32, pattern : String) : Nil
      raise NotImplemented.new("digits rejoining the number after a literal", pattern) if phase == 2
      raise NotImplemented.new("grouping ,", pattern) if ch == ','
      raise NotImplemented.new("fraction .", pattern) if ch == '.'
    end
  end
end
