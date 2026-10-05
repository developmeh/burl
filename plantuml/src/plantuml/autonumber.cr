# Area 06 (formal-spec/06-autonumber.md): `autonumber`.

module PlantUML
  # `autonumber`, in each of its four commands.
  #
  # The parser reads each line and decides nothing about which number a
  # message gets: that is a fold over the element stream (06-autonumber.md,
  # *The numbering fold*), and it belongs with the renderer. What the
  # parser guarantees is that every field the fold needs is here, and
  # that a line the reference implementation refuses or crashes on is an
  # `Unsupported` instead of one of these.
  #
  # ```
  # a = PlantUML.parse("autonumber 1.1.1").elements.first.as(PlantUML::Autonumber)
  # {a.start, a.components, a.separators}
  # # => {nil, [1, 1, 1], [".", "."]}
  # ```
  class Autonumber < Element
    enum Action
      # `autonumber [START] [STEP] ["F"]`: numbering on, and every field
      # replaced -- a missing one by its default, not by what was there.
      Start
      # `autonumber stop`.
      Stop
      # `autonumber resume [M] ["F"]`: numbering on from the value it
      # had; `increment` and `format` replace the old ones only if given.
      Resume
      # `autonumber inc [X]`: bump one component of the current number.
      Inc
    end

    getter action : Action
    # The start value when `START` is one plain number (`autonumber 10`);
    # nil for a dotted one (`1.1.1`) and when there is no `START`.
    getter start : Int32?
    # `STEP` for a start, `M` for a resume.
    getter increment : Int32?
    # `autonumber "<b>[000]"` -- a `java.text.DecimalFormat` pattern, kept
    # verbatim. It has been checked to be a pattern the reference
    # implementation compiles (`DecimalPattern.error`); what it draws is
    # the renderer's.
    getter format : String?
    # `START`'s runs of digits, each read as an integer, so leading zeros
    # are gone: `01.02` is `[1, 2]`, `010` is `[10]`. Nil with no `START`.
    getter components : Array(Int32)?
    # The runs of non-digits between `components`, verbatim: `1-2` has
    # `["-"]`, `1..2` has `[".."]`. Always one fewer than `components`.
    getter separators : Array(String)?
    # `inc`'s letter as a 0-based component index, `a` = 0; nil when no
    # letter was written, which means the second-to-last component (the
    # only one, for a plain number).
    getter component : Int32?

    def initialize(@line_number, @source, @action, @start = nil,
                   @increment = nil, @format = nil, @components = nil,
                   @separators = nil, @component = nil)
    end

    # True when `START` has more than one component. A dotted number
    # ignores every format, its own and any later `resume`'s.
    def dotted? : Bool
      (components.try(&.size) || 0) > 1
    end

    # `START` as the reference implementation prints it: the components
    # and separators in order, leading zeros gone. `"1.2"` for `01.02`.
    def start_number : String?
      comps = components || return nil
      seps = separators || [] of String
      String.build do |io|
        comps.each_with_index do |c, i|
          io << seps[i - 1] if i > 0
          io << c
        end
      end
    end
  end

  # Whether a `java.text.DecimalFormat` pattern compiles, as
  # `new DecimalFormat(pattern)` decides it: a port of the JDK's
  # `DecimalFormat.applyPattern` with every statement that cannot throw
  # left out. Formatting is not here; that is the renderer's.
  #
  # This is the whole check, not a subset: `%`, `‰`, `¤`, `E`, `;` and
  # quoting are read as the JDK reads them, so a pattern this accepts is
  # one the oracle compiles, and one it refuses the oracle refuses with
  # `Error in pattern`. It was checked against the oracle's own JVM
  # (openjdk 21.0.12) over the patterns of 06-autonumber.md's format
  # table and a generated set.
  #
  # ```
  # PlantUML::DecimalPattern.error("<b>[000]") # => nil
  # PlantUML::DecimalPattern.error("0.0.0")
  # # => "Multiple decimal separators in pattern \"0.0.0\""
  # ```
  module DecimalPattern
    QUOTE     = '\''
    DIGIT     = '#'
    ZERO      = '0'
    GROUPING  = ','
    DECIMAL   = '.'
    SEPARATOR = ';'
    PERCENT   = '%'
    PER_MILLE = '‰'
    CURRENCY  = '¤'
    EXPONENT  = 'E'
    NUMBER    = {DIGIT, ZERO, GROUPING, DECIMAL}

    # The JDK's `IllegalArgumentException` message, or nil when the
    # pattern compiles. `applyPattern` reads the positive subpattern and
    # then the negative one after `;`; `Subpattern` is one of those reads.
    def self.error(pattern : String) : String?
      chars = pattern.chars
      start = 0
      use_exponent = false # shared by both subpatterns, as in the JDK
      j = 1                # 1 is the positive subpattern, 0 the negative one after `;`
      while j >= 0 && start < chars.size
        sub = Subpattern.new(pattern, chars, start, j, use_exponent)
        if err = sub.scan
          return err
        end
        use_exponent = sub.use_exponent
        start = sub.next_start
        j -= 1
      end
      nil
    end

    # One subpattern of `applyPattern`: prefix, number part and suffix,
    # with the JDK's counters as fields so that each phase is one
    # method. `scan` returns the JDK's message or nil.
    private class Subpattern
      getter next_start : Int32
      getter use_exponent : Bool

      def initialize(@pattern : String, @chars : Array(Char), @pos : Int32, @j : Int32, @use_exponent : Bool)
        @len = @chars.size
        @bad = "in pattern \"#{@pattern}\""
        @in_quote = false
        @decimal_pos = -1
        @multiplier = 1
        @digit_left = 0
        @zeros = 0
        @digit_right = 0
        @grouping = -1 # a Java `byte`: past 127 it wraps and stops counting
        @phase = 0     # 0 prefix, 1 number, 2 suffix
        @done = false  # set by `;`, which ends this subpattern early
        @next_start = @len
      end

      def scan : String?
        while @pos < @len && !@done
          err = @phase == 1 ? number_char : affix_char
          return err if err
        end
        validate
      end

      # One character of the prefix or the suffix (phase 0 or 2). A
      # number character does not advance: the number part is entered
      # at it, even in the suffix (T25).
      private def affix_char : String?
        ch = @chars[@pos]
        if @in_quote
          if ch == QUOTE
            if @pos + 1 < @len && @chars[@pos + 1] == QUOTE
              @pos += 1
            else
              @in_quote = false
            end
          end
        elsif NUMBER.includes?(ch)
          @phase = 1
          return nil
        elsif ch == CURRENCY
          @pos += 1 if @pos + 1 < @len && @chars[@pos + 1] == CURRENCY
        elsif ch == QUOTE
          if @pos + 1 < @len && @chars[@pos + 1] == QUOTE
            @pos += 1
          else
            @in_quote = true
          end
        elsif ch == SEPARATOR
          return "Unquoted special character '#{ch}' #{@bad}" if @phase == 0 || @j == 0
          @next_start = @pos + 1
          @done = true
          return nil
        elsif ch == PERCENT || ch == PER_MILLE
          return "Too many percent/per mille characters #{@bad}" if @multiplier != 1
          @multiplier = ch == PERCENT ? 100 : 1000
        end
        @pos += 1
        nil
      end

      # One character of the number part (phase 1). Anything that is not
      # a number character ends the part without being consumed.
      private def number_char : String?
        if @j == 0
          # The negative subpattern's number part is skipped unread.
          while @pos < @len && (NUMBER.includes?(@chars[@pos]) || @chars[@pos] == EXPONENT)
            @pos += 1
          end
          @phase = 2
          return nil
        end
        case @chars[@pos]
        when DIGIT
          @zeros > 0 ? (@digit_right += 1) : (@digit_left += 1)
          count_grouping
        when ZERO
          return "Unexpected '0' #{@bad}" if @digit_right > 0
          @zeros += 1
          count_grouping
        when GROUPING
          @grouping = 0
        when DECIMAL
          return "Multiple decimal separators #{@bad}" if @decimal_pos >= 0
          @decimal_pos = @digit_left + @zeros + @digit_right
        when EXPONENT
          return exponent
        else
          @phase = 2
          return nil
        end
        @pos += 1
        nil
      end

      # A digit after a grouping separator, before the decimal point.
      private def count_grouping : Nil
        return unless @grouping >= 0 && @decimal_pos < 0
        @grouping = @grouping == 127 ? -128 : @grouping + 1
      end

      # `E` and its zeros; what follows is the suffix.
      private def exponent : String?
        return "Multiple exponential symbols #{@bad}" if @use_exponent
        @use_exponent = true
        @pos += 1
        exponent_digits = 0
        while @pos < @len && @chars[@pos] == ZERO
          exponent_digits += 1
          @pos += 1
        end
        return "Malformed exponential pattern \"#{@pattern}\"" if @digit_left + @zeros < 1 || exponent_digits < 1
        @phase = 2
        nil
      end

      # The JDK's checks once the subpattern is read.
      private def validate : String?
        if @zeros == 0 && @digit_left > 0 && @decimal_pos >= 0
          n = @decimal_pos == 0 ? 1 : @decimal_pos
          @digit_right = @digit_left - n
          @digit_left = n - 1
          @zeros = 1
        end
        if (@decimal_pos < 0 && @digit_right > 0) ||
           (@decimal_pos >= 0 && (@decimal_pos < @digit_left || @decimal_pos > @digit_left + @zeros)) ||
           @grouping == 0 || @in_quote
          return "Malformed pattern \"#{@pattern}\""
        end
        nil
      end
    end
  end

  # :nodoc:
  class Parser
    # The grammar's macros (06-autonumber.md, *Grammar*): `%s`, `%g`, and
    # what a format may hold.
    AUTONUMBER_WS      = %q([ \t\n\x0B\f\r\x{00A0}\x{00A0}])
    AUTONUMBER_QUOTE   = %q(["\x{201C}\x{201D}\x{E121}])
    AUTONUMBER_UNQUOTE = %q([^"\x{201C}\x{201D}\x{E121}])
    AUTONUMBER_FORMAT  = "(?:#{AUTONUMBER_WS}+#{AUTONUMBER_QUOTE}(?<format>#{AUTONUMBER_UNQUOTE}+)#{AUTONUMBER_QUOTE})?"

    # `START` is `\d(?:(?:[^%pLN%s]+|\d+)*\d)?` in the oracle; this is the
    # same language without the nested quantifier.
    AUTONUMBER_START = Regex.new(
      "\\Aautonumber#{AUTONUMBER_WS}*" \
      "(?<start>\\d(?:(?:\\d|[^\\p{L}\\p{N} \\t\\n\\x0B\\f\\r\\x{00A0}\\x{00A0}])*\\d)?)?" \
      "(?:#{AUTONUMBER_WS}+(?<step>\\d+))?" \
      "#{AUTONUMBER_FORMAT}#{AUTONUMBER_WS}*\\z", Regex::Options::IGNORE_CASE)
    AUTONUMBER_STOP = Regex.new(
      "\\Aautonumber#{AUTONUMBER_WS}+stop#{AUTONUMBER_WS}*\\z", Regex::Options::IGNORE_CASE)
    AUTONUMBER_RESUME = Regex.new(
      "\\Aautonumber#{AUTONUMBER_WS}+resume#{AUTONUMBER_WS}*" \
      "(?:#{AUTONUMBER_WS}+(?<inc>\\d+))?#{AUTONUMBER_FORMAT}\\z", Regex::Options::IGNORE_CASE)
    AUTONUMBER_INC = Regex.new(
      "\\Aautonumber#{AUTONUMBER_WS}+inc(?:#{AUTONUMBER_WS}+(?<pos>[a-z]))?#{AUTONUMBER_WS}*\\z",
      Regex::Options::IGNORE_CASE)
    # `autonumber -1`: a sign where `START` would be.
    AUTONUMBER_SIGNED = Regex.new("\\Aautonumber#{AUTONUMBER_WS}*-\\d", Regex::Options::IGNORE_CASE)
    # Which command a line the grammar refuses was trying to be, for the
    # refusal's name.
    AUTONUMBER_KEYWORD = Regex.new(
      "\\Aautonumber#{AUTONUMBER_WS}+(stop|resume|inc)(?!\\p{L})", Regex::Options::IGNORE_CASE)

    # The dispatch predicate. A line any of the four grammars accepts,
    # `autonumber10` included (T34); otherwise `autonumber` as a word,
    # to be refused -- unless the line is a message, which the oracle
    # reads it as when the grammars fail: `autonumber -> B : x` is a
    # message from a participant named `autonumber` (probe p16). A signed
    # start is not one, though `MESSAGE` would take `-1` for an arrow and
    # a target (T40).
    private def autonumber_line?(text) : Bool
      return true if {AUTONUMBER_START, AUTONUMBER_STOP, AUTONUMBER_RESUME, AUTONUMBER_INC}.any?(&.matches?(text))
      return true if AUTONUMBER_SIGNED.matches?(text)
      text.matches?(/\Aautonumber\b/i) && !MESSAGE.matches?(text)
    end

    private def autonumber(text, raw, number)
      if m = AUTONUMBER_START.match(text)
        autonumber_start(m, raw, number)
      elsif AUTONUMBER_STOP.matches?(text)
        @elements << Autonumber.new(number, raw, Autonumber::Action::Stop)
      elsif m = AUTONUMBER_RESUME.match(text)
        autonumber_resume(m, raw, number)
      elsif m = AUTONUMBER_INC.match(text)
        autonumber_inc(m, raw, number)
      else
        autonumber_refused(text, raw, number)
      end
    end

    private def autonumber_start(m, raw, number)
      components = separators = nil
      if start = m["start"]?
        components = [] of Int32
        separators = [] of String
        start.scan(/\d+|\D+/) do |run|
          if run[0][0].ascii_number?
            value = run[0].to_i32? || return autonumber_overflow(run[0], "autonumber", raw, number)
            components << value
          else
            separators << run[0]
          end
        end
      end
      step = nil
      if digits = m["step"]?
        step = digits.to_i32? || return autonumber_overflow(digits, "autonumber", raw, number)
      end
      format = m["format"]?
      return if format && autonumber_bad_format(format, "autonumber", raw, number)
      plain = components.try { |c| c.size == 1 ? c.first : nil }
      @elements << Autonumber.new(number, raw, Autonumber::Action::Start,
        start: plain, increment: step, format: format,
        components: components, separators: separators)
    end

    private def autonumber_resume(m, raw, number)
      inc = nil
      if digits = m["inc"]?
        inc = digits.to_i32? || return autonumber_overflow(digits, "autonumber resume", raw, number)
      end
      format = m["format"]?
      return if format && autonumber_bad_format(format, "autonumber resume", raw, number)
      @elements << Autonumber.new(number, raw, Autonumber::Action::Resume,
        increment: inc, format: format)
    end

    # `inc` acts at its own line, so both ways the oracle crashes on it
    # are decidable here: no start before it (T38), or a letter past the
    # last component of the number the latest start made (T39).
    private def autonumber_inc(m, raw, number)
      letter = m["pos"]?
      component = letter.try { |l| l.downcase[0] - 'a' }
      latest = nil
      @elements.reverse_each do |el|
        if (a = el.as?(Autonumber)) && a.action.start?
          latest = a
          break
        end
      end
      unless latest
        return unsupported(number, raw, "autonumber inc", Unsupported::Reason::OutOfScope,
          "there is no autonumber start before it, and the reference " \
          "implementation crashes at this line (NullPointerException)")
      end
      size = latest.components.try(&.size) || 1
      if component && component >= size
        return unsupported(number, raw, "autonumber inc", Unsupported::Reason::OutOfScope,
          "component #{letter} of a #{size}-component number, and the " \
          "reference implementation crashes at this line (IndexOutOfBoundsException)")
      end
      @elements << Autonumber.new(number, raw, Autonumber::Action::Inc, component: component)
    end

    private def autonumber_refused(text, raw, number)
      construct = if k = AUTONUMBER_KEYWORD.match(text)
                    "autonumber #{k[1].downcase}"
                  else
                    "autonumber"
                  end
      detail = if AUTONUMBER_SIGNED.matches?(text)
                 "a signed start is not an autonumber line: the reference " \
                 "implementation stops reading the whole diagram as a " \
                 "sequence diagram"
               else
                 "not a form of #{construct} the reference implementation " \
                 "accepts: it is a syntax error there"
               end
      unsupported(number, raw, construct, Unsupported::Reason::OutOfScope, detail)
    end

    private def autonumber_overflow(digits, construct, raw, number)
      unsupported(number, raw, construct, Unsupported::Reason::OutOfScope,
        "#{digits} does not fit the reference implementation's 32-bit " \
        "integer, and it stops with NumberFormatException")
    end

    # True, having refused the line, when `format` is not a pattern the
    # reference implementation compiles (T36).
    private def autonumber_bad_format(format, construct, raw, number) : Bool
      error = DecimalPattern.error(format) || return false
      unsupported(number, raw, construct, Unsupported::Reason::OutOfScope,
        "Error in pattern : #{format} -- #{error}")
      true
    end

    # A `resume` with no start before it leaves the number unset, and the
    # reference implementation crashes at the first message numbered
    # after it (T37). Whether one follows is only known at the end, so
    # this runs once over the finished elements: each such `resume` that
    # a numbered message follows becomes the refusal.
    private def autonumber_refuse_unstarted_resumes : Nil
      started = false
      running = false
      pending = [] of Int32
      @elements.each_with_index do |el, i|
        case el
        when Autonumber
          case el.action
          when .start?
            started = running = true
            pending.clear
          when .stop?
            running = false
          when .resume?
            running = true
            pending << i unless started
          end
        when Message, Return
          next if started || !running
          pending.each do |at|
            resume = @elements[at]
            @elements[at] = Unsupported.new(resume.line_number, resume.source,
              "autonumber resume", Unsupported::Reason::OutOfScope,
              "there is no autonumber start before it, and the reference " \
              "implementation crashes at the next message (NullPointerException)")
          end
          pending.clear
        end
      end
    end
  end
end
