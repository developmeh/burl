# Area 01 (formal-spec/01-lexical-and-frame.md): the frame, comments,
# line joining, newpage, and title/header/footer/caption/legend. The
# frame loop is `read_frame`, called once from `Parser#parse`; the
# heading and newpage lines reach `frame_line` from one branch of
# `dispatch`.

module PlantUML
  # The vertical word of a `legend top|bottom ...` block opener (G24).
  # `Diagram#legend_vertical` is nil when none was written, which the
  # reference implementation draws as bottom (T82).
  enum LegendVertical
    Top
    Bottom
  end

  # The horizontal word of a `legend ... left|right|center` block opener
  # (G24). `Diagram#legend_horizontal` is nil when none was written, which
  # the reference implementation draws as center (T82).
  enum LegendHorizontal
    Left
    Right
    Center
  end

  # :nodoc:
  class Parser
    # The last legend read, whole: its text and the position words its
    # own opener wrote, nil for each word not written (T81).
    @legend : String? = nil
    @legend_vertical : LegendVertical? = nil
    @legend_horizontal : LegendHorizontal? = nil
    # The line the last legend opened on, for the SVG's `data-source-line`.
    @legend_line : Int32? = nil
    # The `left`, `right` or `center` the last header and the last footer
    # wrote (S24), by key; absent when none was (08 §8.16 C4).
    @heading_aligns = {} of String => LegendHorizontal
    # The heading keys whose last value was a block with a line that had
    # spaces at either end in the source (08 §8.16 C5), and whether the
    # block `read_block` last read had one.
    @heading_padded = Set(String).new
    @block_padded = false

    # PlantUML's `%s`: `\s` plus the non-breaking space (the grammar's `ws`).
    private FRAME_WS = JAVA_WS

    # G2. `start` is case-sensitive, the type word is not; `\` may stand
    # for `@` (D3, T15).
    private START_DIRECTIVE = /\A[@\\]start([A-Za-z0-9_]*)(?:[ \t\n\x0B\f\r\x{00A0}\x{00A0}{](.*))?\z/

    # G3. Any `@end...` closes, whatever follows it (T12), `\` or `@`.
    private END_DIRECTIVE = /\A[@\\]end/

    # The keywords this file owns when they begin a line: a line that
    # starts with one of them followed by a separator or the end of the
    # line is read here, and refused here if it fits no form.
    private HEADING_HEAD = /\A(?:(left|right|center)#{FRAME_WS}*)?(title|header|footer|caption|legend)(?=[ \t\n\x0B\f\r\x{00A0}\x{00A0}:]|\z)/i

    # G19, G21, G23, G24: the one-line form, `keyword sep text`.
    private HEADING_LINE = /\A(?:(?:left|right|center)#{FRAME_WS}*)?(?:title|header|footer|caption|legend)(?:#{FRAME_WS}*:#{FRAME_WS}*|#{FRAME_WS}+)(.*)\z/i

    # The one-line text: quoted (quotes dropped, tried first), or holding
    # a letter, digit, `_` or `.` (S21).
    private QUOTED_TEXT = /\A["“”](.*)["“”]\z/
    private TEXT_CHAR   = /[\p{L}\p{N}_.]/

    # G20, G22, G23, G24: the block openers.
    private HEADING_BLOCK = /\A(?:(?:left|right|center)#{FRAME_WS}*)?(?:title|header|footer|caption)\z/i
    private LEGEND_BLOCK  = /\Alegend(?:#{FRAME_WS}+(top|bottom))?(?:#{FRAME_WS}+(left|right|center))?\z/i

    # G16-G18.
    private NEWPAGE     = /\A@?newpage(?:(?:#{FRAME_WS}*:#{FRAME_WS}*|#{FRAME_WS}+)(.*))?\z/i
    private IGNORE_PAGE = /\Aignore#{FRAME_WS}*newpage\z/i
    private AUTONEWPAGE = /\Aautonewpage#{FRAME_WS}+\d+\z/i

    @in_comment = false
    @comment_from = 0
    # Set by `ignore newpage`: every later `newpage` is an `IgnoredNewpage`.
    @ignore_newpage = false
    @start_number = nil.as(Int32?)
    @start_raw = nil.as(String?)

    # Set by `!exit` (01 S27): the lines after it are not read.
    @exit_paused = false

    private EXIT_LINE = "!exit"
    private UNPAUSE   = /\A[\t\n\x0B\f\r\x1C-\x1F ]*[@\\]unpause/
    private APPEND    = /\A\W*[@\\](?:append|a)\b/

    # 01 S27, as `BlockUmlBuilder`'s loop frames a block: a line that is
    # `!exit` once Java's whitespace is trimmed pauses the reading; while
    # paused a line is not read, except that a start or end directive is
    # read as always, `@unpause` resumes (and is not read itself), and an
    # `@append` line is read as what follows the word. Nil for a line this
    # leaves to the loop, else the index to go on from.
    private def exit_pause(lines, index, number) : Int32?
      raw = lines[index]
      if @exit_paused
        if START_DIRECTIVE.matches?(raw.strip) || END_DIRECTIVE.matches?(raw.strip)
          @exit_paused = false
          return nil
        end
        if UNPAUSE.matches?(raw)
          @exit_paused = false
        elsif m = APPEND.match(raw)
          text = raw[m[0].size..].strip { |c| Parser.trimmable?(c) }
          return dispatch(text, raw, number, lines, index + 1) unless text.empty?
        end
        return index + 1
      end
      # One in a block comment is a comment, and refused by `exits_alone?`.
      return nil if @in_comment || !Parser.exit_line?(raw)
      @exit_paused = true
      index + 1
    end

    # Whether a line is `!exit` once Java's whitespace is trimmed
    # (`StartUtils.isExit`).
    def self.exit_line?(raw : String) : Bool
      raw.strip { |c| java_whitespace?(c) } == EXIT_LINE
    end

    # Java's `Character.isWhitespace`: the ASCII controls it names and the
    # Unicode separators but the three no-break spaces.
    def self.java_whitespace?(c : Char) : Bool
      return true if c.in?('\t', '\n', '\u000B', '\f', '\r', ' ') || ('\u001C'..'\u001F').includes?(c)
      return false if c.ord < 0x80 || c.in?(' ', ' ', ' ', '\u0085')
      c.whitespace?
    end

    # The frame loop (G1-G4). Returns whether the diagram is complete.
    #
    # Lines before the first start directive and after an end directive
    # are outside the diagram (T10-T12), and ignored, as the oracle
    # ignores them (Paul, 2026-10-12, quirk 6: "reproduce"; until then
    # each was refused by its first word, 09 D5 and Q8). A start
    # directive outside, once a block has closed, is refused as a second
    # diagram, and opens one.
    private def read_frame(lines : Array(String)) : Bool
      lines = restarted(lines)
      first = lines.index { |l| START_DIRECTIVE.matches?(l.strip) }
      outside = !first.nil?
      index = 0
      body_lines = 0

      while index < lines.size
        number = source_line(index)
        if outside
          raw = lines[index]
          index += 1
          text = raw.strip
          if START_DIRECTIVE.matches?(text)
            start_directive(text, raw, number)
            outside = false
          end
          next
        end
        if skip = exit_pause(lines, index, number)
          index = skip
          next
        end

        text, after = logical_line(lines, index)
        raw = lines[index...after].join('\n')
        index = after
        next if text.nil? || text.empty?

        if START_DIRECTIVE.matches?(text)
          start_directive(text, raw, number)
          next
        end
        if END_DIRECTIVE.matches?(text)
          @closed = true
          outside = true
          next
        end

        body_lines += 1
        index = dispatch(text, raw, number, lines, index)
      end

      # D20: a block comment that never closes ate the rest, `@enduml`
      # included. The oracle framed the block before the comment layer
      # ran, so the frame is closed if an end directive came after the
      # comment (T78) -- and what is left is drawn only if it is two
      # lines or more: one is the welcome screen (T35), none "Empty
      # description" (T33).
      eaten = @in_comment
      if eaten && @opened
        @closed ||= lines[@comment_from..].any? { |l| END_DIRECTIVE.matches?(l.strip) }
      end

      # D4: the oracle never draws a sequence diagram with no
      # participants -- it draws the welcome screen, "Empty description",
      # or another diagram type (T18-T24) -- so neither does burl.
      # `hide unlinked` that leaves no column counts as none: the oracle
      # answers `participant A` / `hide unlinked` with "Syntax Error?
      # (Assumed diagram type: class)", exit 200, wherever the hide is
      # written, with one participant or two (02, transcripts 95-97), and
      # draws as soon as one event links a participant (transcripts 98-102).
      #
      # Lanes 01, 03 and 07 reconciled: when the only line that could
      # have named a participant was itself refused (an unknown colour
      # on a lone message, an unterminated <style> block, an unknown
      # arrow), the emptiness is already explained by that refusal, and
      # a second "empty diagram" refusal would name the same cause
      # twice. The empty-diagram refusal fires only when nothing else
      # was refused. The unclosed-comment arm is independent of this:
      # the comment ate the body, and no refusal was recorded for it.
      nothing_refused = @elements.none?(Unsupported)
      no_columns = @participants.empty? || frame_all_unlinked?
      # A page with no participant and a spacer is refused by its first
      # spacer, the construct it holds, not as an empty diagram: 1.2026.10
      # reads such a page by what else it holds, never as a sequence
      # diagram (plan 1354's Backlog: c4core LayoutOptions-23, a C4
      # include and a `...`). Measured 2026-11-18, lane-pumlmono2: a `...`
      # can match the description diagram's link grammar (`...` is an
      # entity `.` linked to itself, `... x...` two entities and a
      # decorated link) and a bare `|||` the state diagram's, each read
      # that way only while no other line is that kind's error
      # (`autonumber`, `autoactivate` or `note across` beside it is an
      # error page; `... x ...`, `||42||` and a mix of the two are error
      # pages alone). Which reading is the jar's is not this name's
      # claim.
      if @participants.empty? && nothing_refused && (sp = @elements.find(&.is_a?(Spacer)).as?(Spacer))
        unsupported(sp.line_number, sp.source, sp.source.strip, Unsupported::Reason::OutOfScope,
          "a #{sp.source.strip} line on a page with no participant, which is not a sequence diagram")
        nothing_refused = false
      end
      if (no_columns && nothing_refused) || (eaten && body_lines <= 1)
        unsupported(@start_number || 1, @start_raw || lines.first? || "",
          "empty diagram", Unsupported::Reason::OutOfScope,
          if @participants.empty?
            "a diagram with no participants is not a sequence diagram"
          elsif no_columns
            "hide unlinked hides every participant, and the reference implementation does not draw a sequence diagram with none"
          else
            "an unclosed block comment leaves one line or none, which the reference implementation does not draw as a sequence diagram"
          end)
      end

      # A body with no frame at all is complete; a frame that opened and
      # never closed is not.
      @opened ? @closed : body_lines > 0
    end

    # `hide unlinked` with no participant linked by any event: every column
    # hidden (`UnlinkedFold`, 02 transcripts 83-94).
    private def frame_all_unlinked? : Bool
      return false unless @hides.unlinked?
      linked = UnlinkedFold.linked(@elements)
      @participants.none? { |p| linked.includes?(p.id) }
    end

    # A start directive inside an open block restarts it: every line
    # before it is discarded, and the block is read from it
    # (`BlockUmlBuilder.java:102-105`; S3, T9; Paul, 2026-10-12, quirk 7:
    # "reproduce"). The oracle decides this on the raw lines, before any
    # comment is read, and so does this. The discarded lines are blanked
    # rather than removed, so every line keeps its number.
    private def restarted(lines : Array(String)) : Array(String)
      open = false
      from = nil
      lines.each_with_index do |l, i|
        t = l.strip
        if START_DIRECTIVE.matches?(t)
          from = i if open
          open = true
        elsif open && END_DIRECTIVE.matches?(t)
          break
        end
      end
      from ? Array.new(from, "") + lines[from..] : lines
    end

    private def start_directive(text, raw, number) : Nil
      m = START_DIRECTIVE.match!(text)
      if m[1].downcase == "uml"
        if @opened
          unsupported(number, raw, "a second @startuml in one source",
            Unsupported::Reason::OutOfScope)
        else
          @opened = true
          @start_number = number
          @start_raw = raw
          @name = m[2]?.try { |n| n.strip.sub(/\A["“”]+/, "").sub(/["“”}]+\z/, "").strip }.presence
        end
      else
        unsupported(number, raw, "@start#{m[1]}",
          Unsupported::Reason::OutOfScope,
          "only sequence diagrams are in scope")
      end
    end

    # The line the commands see, starting at `lines[index]`, and the
    # index after it; the text is nil when the comment layer drops the
    # line.
    #
    # Joining comes first (G12: one trailing `\` joins the next line,
    # skipping `'` lines between; T36-T39, and T79: it joins
    # into `@enduml` too), then the comments in the oracle's order --
    # long, short, inner (G8-G11).
    #
    # `trim_nbsp` is false for a block's body line (`read_block`), which
    # 1.2026.10 keeps as written but for characters up to U+0020: only a
    # command, and a block's closer, go through `trin` and lose a U+00A0.
    private def logical_line(lines, index, trim_nbsp : Bool = true) : {String?, Int32}
      line = lines[index]
      after = index + 1
      while joins?(line)
        while after < lines.size && lines[after].strip.starts_with?('\'')
          after += 1
        end
        break if after >= lines.size
        line = line.rchop('\\') + lines[after]
        after += 1
      end

      # Two trims, because 1.2026.10's comment layer uses both. A long
      # comment's opener and closer and a whole-line `/' .. '/` read the
      # line with `trin` or `[%s]*`, which take a U+00A0 off either end
      # (`nb_text`; `TLineType`, `CodeIteratorLongComment`). An inner
      # comment is cut with Java's `trim`, which stops at U+0020 (`text`;
      # `StringLocated.removeInnerComment`): `A -> B : m /' x '/` then
      # U+00A0 keeps its comment, and the label is `m /' x '/`. Plan 1354
      # M6.
      text = line.strip { |c| c.ord <= 0x20 }
      nb_text = line.strip { |c| Parser.trimmable?(c) }
      if @in_comment
        # G10: only a line whose trimmed text ends with '/ closes (T33).
        @in_comment = false if nb_text.ends_with?("'/")
        return {nil, after}
      end
      if nb_text.starts_with?("/'")
        unless nb_text.includes?("'/")
          @in_comment = true
          @comment_from = index
          return {nil, after}
        end
        return {nil, after} if nb_text.ends_with?("'/") # G9
      end
      if text.starts_with?("/'")
        # G11, lead-inline: the text after the first '/ is kept (T30).
        text = text[(text.index!("'/") + 2)..] if text.includes?("'/")
      end
      return {nil, after} if text.lstrip.starts_with?('\'') # G8
      # G11, tail-inline: the text before the last /' is kept (T31).
      if text.ends_with?("'/") && (k = text.rindex("/'"))
        text = text[0, k]
      end
      {command_trim(text, trim_nbsp), after}
    end

    # The text a command matches: the oracle trims every character up to
    # U+0020 from both ends of a single-line command (`myTrim`, G14), C0
    # controls included, so `A -> B : abc\u0001` is labelled `abc` and
    # `participant A\u0001` declares `A` (03 T161). Since 1.2026.10 it
    # trims U+00A0 as well (`StringUtils.trin`, `isTrimmable`; plan 1354
    # M6), so `A -> B : abc` then U+00A0 is labelled `abc`, and a line
    # that began with U+00A0 is read as if it had not. 1.2026.8 left a
    # U+00A0 at either end to the command (03 T164). It takes nothing
    # else: a U+2003 at either end is the command's (burl took every
    # Unicode space until lane-puml-parse2). A final U+0085,
    # U+2028 or U+2029 goes too: Java's `$` matches before it, so no
    # command sees it (T162; one anywhere else is area 03's
    # `java_line_break?`, which reads the raw line). Only that one
    # character goes, after the trim: a space before it stays for the
    # pattern, so `alt <U+0085>` matches an empty comment and 1.2026.8
    # draws its guard as `[]`.
    private def command_trim(text : String, trim_nbsp : Bool = true) : String
      text = if trim_nbsp
               text.lstrip { |c| Parser.trimmable?(c) }.rstrip { |c| Parser.trimmable?(c) }
             else
               text.lstrip { |c| c.ord <= 0x20 }.rstrip { |c| c.ord <= 0x20 }
             end
      text.ends_with?('\u{85}') || text.ends_with?('\u{2028}') || text.ends_with?('\u{2029}') ? text.rchop : text
    end

    # `StringUtils.endsWithBackslash`, on the line as written: a space or
    # tab after the `\` stops the join, and 1.2026.8 then reads the next
    # line as a command of its own (`a\ ` then `b` is a syntax error at
    # `b`; until lane-puml-creolegap the shard trimmed first and drew `ab`).
    private def joins?(line : String) : Bool
      line.ends_with?('\\') && !line.ends_with?("\\\\")
    end

    # A heading or newpage line, or nil when the line is not one of this
    # area's. Returns the index to continue reading from.
    private def frame_line(text, raw, number, lines, index) : Int32?
      if NEWPAGE.matches?(text) || IGNORE_PAGE.matches?(text) || AUTONEWPAGE.matches?(text)
        return newpage(text, raw, number) ? index : nil
      end
      head = HEADING_HEAD.match(text)
      return nil unless head
      key = head[2].downcase
      return nil if head[1]? && !{"header", "footer"}.includes?(key)

      # The block forms are tried first (T72: `legend right` opens one).
      opener = key == "legend" ? LEGEND_BLOCK.match(text) : HEADING_BLOCK.match(text)
      if opener && (block = read_block(key, lines, index))
        body, after = block
        if body.empty?
          # D13: an empty block is an error in the oracle (T57, T69, T70);
          # for a legend it is "No legend defined" (09, T90, M27).
          unsupported(number, raw, key, Unsupported::Reason::OutOfScope,
            "an empty #{key} block")
        else
          set_heading(key, body.join("\n"), opener, number, head[1]?)
          @heading_padded << key if @block_padded
        end
        return after
      end

      # Then the one-line form (T74; and `legend right` with no end, p3).
      # A one-line legend takes no position: every word after `legend` is
      # its text, `right` and `top` included (T83).
      if (m = HEADING_LINE.match(text)) && (value = heading_text(m[1]))
        set_heading(key, value, nil, number, head[1]?) unless java_line_break?(raw, number, "a #{key}")
      elsif opener
        # D12, D18: a block that never closes is a syntax error on its
        # opening line (T55, T56). The lines after it are read again.
        unsupported(number, raw, key, Unsupported::Reason::OutOfScope,
          "a #{key} block with no end #{key}")
      else
        # D14: no letter, digit, `_` or `.` (T58).
        unsupported(number, raw, key, Unsupported::Reason::OutOfScope,
          "a one-line #{key} needs a letter, a digit, `_` or `.` in its text, or quotes")
      end
      index
    end

    private def heading_text(text : String) : String?
      if q = QUOTED_TEXT.match(text)
        q[1]
      elsif TEXT_CHAR.matches?(text)
        text
      end
    end

    # `opener` is the block opener's match, or nil for the one-line form.
    # Only a legend's carries anything: `LEGEND_BLOCK`'s two position words.
    # `align` is a header's or footer's `left`, `right` or `center`; the
    # last header (or footer) wins whole, so one with no word drops it.
    private def set_heading(key, value, opener : Regex::MatchData? = nil, number : Int32 = 0, align : String? = nil) : Nil
      @heading_padded.delete(key)
      if {"header", "footer"}.includes?(key)
        if align
          @heading_aligns[key] = LegendHorizontal.parse(align)
        else
          @heading_aligns.delete(key)
        end
      end
      case key
      when "title"   then @title = value
      when "header"  then @header = value
      when "footer"  then @footer = value
      when "caption" then @caption = value
      when "legend"
        # The last legend wins whole, its position included: a later legend
        # with no position words leaves both nil, whatever came before (T81).
        @legend = value
        @legend_line = number
        @legend_vertical = opener.try(&.[1]?).try { |w| LegendVertical.parse(w) }
        @legend_horizontal = opener.try(&.[2]?).try { |w| LegendHorizontal.parse(w) }
      end
      @heading_lines[key] = number unless key == "legend"
    end

    # The body of a block opened by `key`, read through the comment
    # layer (T64), up to `end key` or `endkey` -- at most one space
    # between (G20, T55) -- and the index after the terminator. nil when
    # no terminator comes before the end of the diagram; the comment
    # state is then put back, since nothing was consumed.
    private def read_block(key, lines, index) : {Array(String), Int32}?
      terminator = /\Aend#{FRAME_WS}?#{key}\z/i
      saved = @in_comment
      body = [] of String
      @block_padded = false
      leads = Set(String).new
      while index < lines.size
        start = index
        text, index = logical_line(lines, index, trim_nbsp: false)
        next if text.nil?
        # The closer and the diagram's own directives are commands, so a
        # U+00A0 at their ends goes; a body line keeps it.
        command = text.lstrip { |c| Parser.trimmable?(c) }.rstrip { |c| Parser.trimmable?(c) }
        if terminator.matches?(command)
          @block_padded ||= leads.size > 1
          return {body, index}
        end
        break if END_DIRECTIVE.matches?(command) || START_DIRECTIVE.matches?(command)
        # Each line is read trimmed. 1.2026.8 drops only the indentation
        # every line shares (corpus c0053 draws as if trimmed) and
        # measures the rest (c0064), so a block whose lines are indented
        # unequally, or end in spaces, is flagged for whoever draws it
        # (08 §8.16 C5).
        first = lines[start]
        leads << first[0, first.size - first.lstrip { |c| c.ord <= 0x20 }.size]
        @block_padded ||= lines[start...index].any? { |l| l != l.rstrip { |c| c.ord <= 0x20 } }
        body << text
      end
      @in_comment = saved
      nil
    end

    # G16-G18. `newpage`, with or without a title, is a `Newpage`
    # element (Paul, 2026-10-04: "Read it now"). `ignore newpage` and
    # `autonewpage N` are each a `PageSetting`, and a `newpage` after
    # `ignore newpage` an `IgnoredNewpage` (S19, plan 318 SEQPAGE). False
    # when the line is not one of them after all.
    private def newpage(text, raw, number) : Bool
      if IGNORE_PAGE.matches?(text) || AUTONEWPAGE.matches?(text)
        @ignore_newpage = true if IGNORE_PAGE.matches?(text)
        @elements << PageSetting.new(number, raw)
        return true
      end
      return true if java_line_break?(raw, number, "a newpage")
      title = NEWPAGE.match!(text)[1]?
      # G16's page title needs a letter, digit, `_` or `.`.
      return false if title && !TEXT_CHAR.matches?(title)
      @elements << (@ignore_newpage ? IgnoredNewpage.new(number, raw) : Newpage.new(number, raw, title))
      true
    end

    private def skip_to_end(lines, index, terminator) : Int32
      while index < lines.size
        line = lines[index]
        index += 1
        break if terminator.match(line.strip)
      end
      index
    end
  end

  # `newpage` and `newpage title` (G16): the diagram continues on a new
  # page. The element stream runs straight through it -- autonumber
  # keeps counting across it (06, T22) -- and splitting the picture into
  # pages is the renderer's.
  #
  # ```
  # d = PlantUML.parse("A -> B : one\nnewpage second\nA -> B : two")
  # d.elements[1].as(PlantUML::Newpage).title # => "second"
  # ```
  class Newpage < Element
    # The page's title, as written; nil for a bare `newpage`.
    getter title : String?

    def initialize(@line_number, @source, @title = nil)
    end
  end

  # `ignore newpage` or `autonewpage N` (01 S19). Neither draws anything
  # at 1.2026.10: `ignore newpage` makes every later `newpage` an
  # `IgnoredNewpage`, and `autonewpage`'s setter has its body commented
  # out (`SequenceDiagram.java:268-270`, a00eddaf).
  class PageSetting < Element
    def initialize(@line_number, @source)
    end
  end

  # A `newpage` after `ignore newpage` (`SequenceDiagram.newpage` returns
  # at once): no page break, no separator, and its title is dropped.
  class IgnoredNewpage < Element
    def initialize(@line_number, @source)
    end
  end
end
