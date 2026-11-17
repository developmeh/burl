# Area 05 (formal-spec/05-groups-notes-dividers.md): groups, notes,
# `ref`, dividers and spacers.

module PlantUML
  # A `note`, `hnote` or `rnote`, in either its one-line or its
  # `end note` form.
  class Note < Element
    getter position : NotePosition
    getter shape : NoteShape
    getter participants : Array(String)
    getter text : String
    getter color : String?
    # The text between `<<` and `>>`, read and not acted on. It styles
    # the note; it is never part of a participant's name (T57).
    getter stereotype : String?
    # A leading `/` or `&` (T56): `merged?` is either. They differ: `&`
    # draws the note in the previous tile's row (`parallel?`), and `/`
    # merges it with the note just before it, if that is a note
    # (`vmerge?`; `SequenceDiagram.addNote`, `tryMerge`).
    getter? merged : Bool
    getter? parallel : Bool
    getter? vmerge : Bool
    # How many lines the text was written on: 1 for a one-line note, and
    # a block's body-line count, blank lines included. `text` is `""` for
    # all three of `note over A :`, a block with one blank body line and
    # a block with none, and the oracle draws the first two as an empty
    # box and the third as nothing at all (05 T96, T112); this is what
    # tells them apart. Zero only for a block whose closer follows its
    # opener at once.
    getter body_lines : Int32
    # The `[[...]]` link written after the position and colour, verbatim,
    # as a message's and a ref's are recorded. The oracle accepts it on
    # every note form and wraps the drawn note in an `<a href>` (T114).
    getter url : String?
    # Whether the note was written as a block (`note over A` ... `end
    # note`), whose lines are its text's real line breaks alone: a `\n`
    # written in a block's line is text in 1.2026.8, not a break (burl-ff's
    # CR-4 pass, 2026-10-16), where in `note over A : a\nb` it breaks.
    getter? block : Bool

    def initialize(@line_number, @source, @position, @shape,
                   @participants, @text, @color = nil, @stereotype = nil,
                   @merged = false, @body_lines = 1, @url = nil, @parallel = false, @vmerge = false,
                   @block = false)
    end

    # False only for a block note with no body lines, which the oracle
    # does not draw (T96).
    def drawn? : Bool
      body_lines > 0
    end

    SLASH_DEPRECATED = "The leading '/' note-merge syntax is deprecated; use '&' to place notes on the same row instead."

    # A `/` note over, left of or right of one participant warns, whether
    # or not it merges (`FactorySequenceNoteCommand`, upstream 2c679666,
    # read at a00eddaf). A `/` note over several does not: another command
    # reads it, and that one has no warning.
    def warning : Array(String)?
      return nil unless vmerge? && drawn? && participants.size == 1
      return nil unless position.over? || position.left_of? || position.right_of?
      [SLASH_DEPRECATED]
    end
  end

  # A `ref over ...` reference frame, in its one-line or its block form
  # (`CommandReferenceOverSeveral`, `CommandReferenceMultilinesOverSeveral`
  # @ 87fe16c0). It points at another diagram by name only: the oracle
  # draws a labelled frame across the columns and resolves nothing
  # (formal-spec/05, S10-S14; T29-T36).
  class Ref < Element
    # The participants it names, each once, in the order first written
    # (`Reference.uniq`, S11). Each is created if it did not exist (S10).
    getter participants : Array(String)
    # The frame's text: the one-line form's text, or the block's body
    # lines with only their shared indentation removed (S13), joined by
    # newlines. A `\n` in the one-line text is kept as written; breaking
    # it is the renderer's, as for a note (D25).
    getter text : String
    # `ref#pink over`: the colour glued to the keyword, read and not
    # acted on (G11). The block form's second, trailing colour is parsed
    # by the oracle and never applied, so it is not recorded.
    getter color : String?
    # The `[[...]]` link, verbatim.
    getter url : String?

    def initialize(@line_number, @source, @participants, @text, @color = nil, @url = nil)
    end

    # The text's lines, as the frame draws them for a block.
    def lines : Array(String)
      text.split('\n')
    end
  end

  # `alt` / `opt` / `loop` / `par` / `par2` / `break` / `critical` /
  # `group` / `partition`.
  class GroupStart < Element
    getter kind : GroupKind
    getter label : String?
    # `group A [B]` -- the bracketed second label PlantUML draws on the
    # right of the frame. Only `group` has one (G8).
    getter secondary_label : String?
    # `alt#gold`: the header's background, read and not acted on (G3).
    getter color : String?
    # `alt #pink`: the body's background, read and not acted on (G3).
    getter body_color : String?
    # `& group`: starts level with the previous group (G7, T27).
    getter? parallel : Bool

    def initialize(@line_number, @source, @kind, @label, @secondary_label = nil,
                   @color = nil, @body_color = nil, @parallel = false)
    end
  end

  # `else`, which separates the branches of every multi-branch group.
  #
  # **Including `par`.** `and` is not a keyword in this grammar; see
  # `CONFORMANCE.md`.
  #
  # `also` is the same rule (G5).
  class GroupElse < Element
    getter label : String?
    # `else #pink`: the next branch's background, read and not acted on.
    getter color : String?

    def initialize(@line_number, @source, @label, @color = nil)
    end
  end

  # `end`, closing the innermost open group.
  class GroupEnd < Element
  end

  # `== text ==`.
  class Divider < Element
    getter text : String
    # The label as `CommandDivider`'s group captures it, before any trim:
    # Java's spaces and U+00A0 gone from its front, everything after them
    # kept. 1.2026.3's text art draws this, controls included.
    getter label : String
    # Whether the whitespace after the text holds a tab (`== sect<TAB>==`).
    # 1.2026.8 sizes the box with the tab expanded to its next tab stop
    # (75.04 for `== sect<TAB>==`, 102.08 for `== sect <TAB>==`; burl-ff,
    # 2026-10-16), which is not measured, so the tile refuses it by name.
    getter trailing_tab : Bool

    def initialize(@line_number, @source, @text, @label, @trailing_tab = false)
    end

    # What the label keeps after the text: the spaces and C0 controls
    # `CommandDivider`'s greedy group captures (`CommandDivider.java:56-62`)
    # and `text` trims. 1.2026.8 sizes the box with every one of them and
    # draws none: `== sect ==` keeps one space, `==sect==` nothing, and
    # `== d<VT> ==` a VT and a space. Counting only the spaces at the very
    # end drew that last one 8.206 too narrow (08 T142; plan 318, BUG
    # SVGDIVTRIM).
    def tail : String
      @label[@text.size..]
    end
  end

  # `...`, `...text...`, `|||` and `||42||` -- the two ways a diagram
  # asks for vertical space.
  class Spacer < Element
    enum Kind
      # `...` or `...five minutes later...`
      Delay
      # `|||` or `||42||`
      Gap
    end

    getter kind : Kind
    getter text : String?
    getter pixels : Int32?

    def initialize(@line_number, @source, @kind, @text = nil, @pixels = nil)
    end
  end

  # :nodoc:
  class Parser
    GROUP_KEYWORDS = {
      "alt"       => GroupKind::Alt,
      "opt"       => GroupKind::Opt,
      "loop"      => GroupKind::Loop,
      "par"       => GroupKind::Par,
      "par2"      => GroupKind::Par2,
      "break"     => GroupKind::Break,
      "critical"  => GroupKind::Critical,
      "group"     => GroupKind::Group,
      "partition" => GroupKind::Partition,
    }

    # `CommandGrouping.java:70-80`: `[&] keyword [#colour1] [ws #colour2]
    # [ws comment]`. The keyword must be followed by whitespace, a colour
    # or the end of the line (G1), and `end` takes any comment (G4).
    GROUP_LINE = /
      \A(?<amp>&#{JAVA_WS}*)?
      (?<kw>opt|alt|loop|par2|par|break|critical|else|end|also|group|partition)
      (?<c1>\#\w+)?
      (?:#{JAVA_WS}+(?<c2>\#\w+))?
      (?:#{JAVA_WS}+(?<comment>.*))?\z
    /xi

    # The groups open at this point in the source. The oracle rejects an
    # `else` or `end` with none (S4), so the parser has to count them.
    @group_depth = 0

    private def grouping(m, raw, number)
      if java_line_break?(raw, number, "a group line")
        # A refused opener still opens, so its `end` reads as it would.
        @group_depth += 1 unless m["kw"].downcase.in?("else", "also", "end")
        return
      end
      kw = m["kw"].downcase
      # Kept when it matched, even empty: `alt <U+0085>` matches an empty
      # comment (the final line break is invisible to the pattern, the
      # space before it is not), and 1.2026.8 draws its guard as `[]`.
      comment = m["comment"]?.try { |c| text_trim(c) }
      unless kw.in?("else", "also", "end")
        @group_depth += 1
        # Counted as open even when refused, so its `end` closes it and
        # the one refusal stands alone, as the oracle's one error does.
        return if no_such_colour?([m["c1"]?, m["c2"]?], raw, number)
        return group(kw, comment, m["c1"]?, m["c2"]?, !!m["amp"]?, raw, number)
      end
      if m["c1"]?
        unsupported(number, raw, kw, Unsupported::Reason::OutOfScope,
          "a colour glued to `#{kw}` is not in the sequence grammar; the reference implementation rejects this line")
      elsif @group_depth == 0
        unsupported(number, raw, kw, Unsupported::Reason::OutOfScope,
          "Cannot create group -- no group is open here, and the reference implementation rejects the diagram")
      elsif kw == "end"
        @group_depth -= 1
        @elements << GroupEnd.new(number, raw) unless no_such_colour?([m["c2"]?], raw, number)
      else
        @elements << GroupElse.new(number, raw, comment, m["c2"]?) unless no_such_colour?([m["c2"]?], raw, number)
      end
    end

    private def group(word, comment, color, body_color, parallel, raw, number)
      label = comment
      secondary = nil
      # Only `group` has a second label (G8, T6), split off by
      # `CommandGrouping.java:82-83`'s pattern.
      if word == "group" && comment && (b = /\A(.*\[\[.*\]\].*?|.*?)\[(.*)\]\z/.match(comment))
        label = nonempty(text_trim(b[1]))
        secondary = b[2]
      end
      # An empty `group` label draws the keyword, where an empty guard on
      # any other kind draws `[]` (both measured on 1.2026.8).
      label = nonempty(label) if word == "group"
      @elements << GroupStart.new(number, raw, GROUP_KEYWORDS[word], label, secondary,
        color, body_color, parallel)
    end

    # Dispatch's one call for a group line, a note or a ref. Returns the
    # index to continue reading from, or nil when the line is none of
    # them.
    private def group_or_note(text, raw, number, lines, index) : Int32?
      case
      when m = GROUP_LINE.match(text)
        grouping(m, raw, number)
      when /\A(?:&[ \t\n\x0B\f\r\x{00A0}]*)?(?:\/[ \t\n\x0B\f\r\x{00A0}]*)?[hr]?note\b/i.match(text), glued_note?(text)
        return note(text, raw, number, lines, index)
      when /\Aref\b/i.match(text)
        return reference(text, raw, number, lines, index)
      else
        return nil
      end
      index
    end

    # `CommandDivider.java:61-68`: the label is greedy, so extra `=` are
    # part of it (G21, T69).
    DIVIDER = /\A==#{JAVA_WS}*(.*)#{JAVA_WS}*==\z/
    # `CommandDelay.java:62-66`: `...` or `…`, optionally a greedy label
    # that itself ends in `...` or `…` (G22).
    DELAY = /\A(?:\.\.\.|…)(?:(.*)(?:\.\.\.|…))?\z/
    # `CommandHSpace.java:61-66`: `||`, optional digits, one or more `|`.
    GAP = /\A\|\|(\d*)\|+\z/

    # Dispatch's one call for a divider, a delay or a gap. (Page breaks
    # are area 01's `frame_line`, tried before this.)
    # True when the line was one, and has been recorded.
    private def spacing(text, raw, number) : Bool
      case
      when m = DIVIDER.match(text)
        tab = m[1][m[1].rstrip.size..].includes?('\t')
        @elements << Divider.new(number, raw, text_trim(m[1]), m[1], tab) unless java_line_break?(raw, number, "a divider")
      when m = DELAY.match(text)
        # `......` stays bare, as the SVG draws it; `...   ...` keeps its
        # label of three spaces, which both oracles draw (D1, 2026-10-05).
        # `presence` would drop that label too.
        @elements << Spacer.new(number, raw, Spacer::Kind::Delay, text: m[1]?.try { |t| t unless t.empty? }) unless java_line_break?(raw, number, "a delay")
      when (m = GAP.match(text)) && !m[1].empty? && !m[1].to_i?
        # Java's Integer.parseInt: a count past Int32 is an exception
        # there, exit 200 (area 09, T85).
        unsupported(number, raw, "||", Unsupported::Reason::OutOfScope,
          "a gap of #{m[1]} pixels does not fit an int; the reference implementation fails on it")
      when m = GAP.match(text)
        @elements << Spacer.new(number, raw, Spacer::Kind::Gap, pixels: m[1].to_i?)
      else
        return false
      end
      true
    end

    # `name | "quoted name"` (`Pattern2.java:56,59`): a Unicode letter or
    # digit, `_`, `.` or `@`, or anything between quotes.
    QNAME = %q{(?:[\p{L}\p{N}_.@]+|["\x{201C}\x{201D}][^"\x{201C}\x{201D}]+["\x{201C}\x{201D}])}
    # `ColorParser.java:43`: at least two word characters.
    COLOUR    = %q{\#\w+[-\\|/]?\w+}
    NOTE_LINK = %q{\[\[[^\]]*\]\]}

    REF_OVER  = /\Aref(?<color>#{COLOUR})?[ \t\n\x0B\f\r\x{00A0}]+over[ \t\n\x0B\f\r\x{00A0}]+(?<parts>#{QNAME}(?:[ \t\n\x0B\f\r\x{00A0}]*,[ \t\n\x0B\f\r\x{00A0}]*#{QNAME})*)[ \t\n\x0B\f\r\x{00A0}]*(?<url>#{NOTE_LINK})?[ \t\n\x0B\f\r\x{00A0}]*/i
    REF_LINE  = /#{REF_OVER}:(?<text>.*)\z/i
    REF_BLOCK = /#{REF_OVER}(?:\#\w+)?\z/i
    REF_PART  = Regex.new(QNAME)
    # `"end" [ws] ["ref"]`: a bare `end` closes a ref too (G12, T34).
    REF_END = /\Aend(?:[ \t\n\x0B\f\r\x{00A0}]?ref)?\z/i

    # `ref`, read in both forms the oracle accepts (Paul, 2026-10-04:
    # "Read and draw it"; D11 was a refusal until then). The block form
    # consumes its body and its closer, so a bare `end` inside it never
    # reaches grouping. The two forms the oracle rejects stay refused as
    # out of scope: no `over` (D13, T37), and a block with no closer,
    # refused on its opening line with the lines after it read as usual
    # (D12, T38).
    private def reference(text, raw, number, lines, index) : Int32
      if m = REF_LINE.match(text)
        ref(m, text_trim(m["text"]), raw, number) unless java_line_break?(raw, number, "a ref")
        return index
      end
      unless m = REF_BLOCK.match(text)
        unsupported(number, raw, "ref", Unsupported::Reason::OutOfScope,
          "`ref` needs `over` and a participant; the reference implementation rejects this line")
        return index
      end
      if closer = block_closer(lines, index, REF_END)
        # As a block note's: the oracle checks the colour when it executes
        # the block and reports it on the closer's line, an empty body
        # included (measured 2026-10-05: `ref#nosuchcolour over A` closed
        # by `end ref` or a bare `end` on line N gives `ERROR` / `N - 1`).
        ref(m, shared_indent_removed(lines[index...closer]), raw, number,
          {closer_line(number, index, closer), lines[closer]})
        closer + 1
      else
        unsupported(number, raw, "ref", Unsupported::Reason::OutOfScope,
          "a multi-line `ref` with no `end ref`; the reference implementation rejects it")
        index
      end
    end

    # One `Ref`: its participants scanned out of `parts` by the same name
    # pattern the grammar matched them with, unquoted, each once in
    # first-written order (S11), and each created if new (S10, T33).
    private def ref(m, body : String, raw, number, colour_at = {number, raw}) : Nil
      return if no_such_colour?([m["color"]?], colour_at[1], colour_at[0])
      ids = [] of String
      m["parts"].scan(REF_PART) do |part|
        id = unquote(part[0])
        ids << id unless ids.includes?(id)
      end
      ids.each { |id| touch(id, number) }
      @elements << Ref.new(number, raw, ids, body, m["color"]?, m["url"]?)
    end

    # The index of the first line from `index` on that `terminator`
    # matches once trimmed as a command is, or nil when no line does.
    # Characters up to U+0020 and U+00A0 go: `end note` followed by U+00A0
    # closes the block on 1.2026.10, as it does a one-line command (1.2026.8
    # left the block open, 03 T164). `end note` followed by U+2003 is no
    # closer to either, so the block never closes and is refused on its
    # opener.
    private def block_closer(lines, index, terminator) : Int32?
      (index...lines.size).find { |i| terminator.match(lines[i].strip { |c| Parser.trimmable?(c) }) }
    end

    # The four note commands of `SequenceDiagramFactory.java:116-145`, in
    # the order they are tried there: a participant note, a note over two,
    # a note across, and an arrow note -- each first with its `: text`,
    # and then as a block. `NOTE_TAIL` is `stereo [colour] ws* [url] ws*`.
    NOTE_PREFIX = %q{\A(?:(?<amp>&)[ \t\n\x0B\f\r\x{00A0}]*)?(?<slash>/)?[ \t\n\x0B\f\r\x{00A0}]*}
    NOTE_STYLE  = %q{(?<style>[hr]?note)[ \t\n\x0B\f\r\x{00A0}]*(?:<<(?<stereo1>.*?)>>)?[ \t\n\x0B\f\r\x{00A0}]*}
    NOTE_TAIL   = %q{[ \t\n\x0B\f\r\x{00A0}]*(?:<<(?<stereo2>.*?)>>)?[ \t\n\x0B\f\r\x{00A0}]*(?<color>} + COLOUR + %q{)?[ \t\n\x0B\f\r\x{00A0}]*(?<url>} + NOTE_LINK + %q{)?[ \t\n\x0B\f\r\x{00A0}]*}

    # `of` takes any amount of whitespace in a block's opener
    # (`of[%s]+`), and exactly one character of it in the one-line form
    # (`of[%s]`, `FactorySequenceNoteCommand.java:84, 101`): there, two
    # spaces leave no sequence command matching, and the oracle draws a
    # class diagram (D16, T52). Paul ruled 2026-10-05, on open question 4:
    # refuse it by name. It was read as a note on the participant until
    # then; the line form is `NOTE_ON` with `of[ws]+` to restore that.
    NOTE_ON      = /#{NOTE_PREFIX}#{NOTE_STYLE}(?<pos>right|left|over)[ \t\n\x0B\f\r\x{00A0}]+(?:of[ \t\n\x0B\f\r\x{00A0}]+)?(?<p1>#{QNAME})#{NOTE_TAIL}/i
    NOTE_ON_LINE = /#{NOTE_PREFIX}#{NOTE_STYLE}(?<pos>right|left|over)[ \t\n\x0B\f\r\x{00A0}]+(?:of[ \t\n\x0B\f\r\x{00A0}])?(?<p1>#{QNAME})#{NOTE_TAIL}/i
    NOTE_OVER2   = /#{NOTE_PREFIX}#{NOTE_STYLE}(?<pos>over)[ \t\n\x0B\f\r\x{00A0}]+(?<p1>#{QNAME})[ \t\n\x0B\f\r\x{00A0}]*,[ \t\n\x0B\f\r\x{00A0}]*(?<p2>#{QNAME})#{NOTE_TAIL}/i
    NOTE_ACROSS  = /\A(?<slash>\/)?[ \t\n\x0B\f\r\x{00A0}]*#{NOTE_STYLE}(?<pos>across|accross)#{NOTE_TAIL}/i
    NOTE_ARROW   = /\A#{NOTE_STYLE}(?<pos>right|left|bottom|top)#{NOTE_TAIL}/i

    NOTE_FORMS = [NOTE_ON, NOTE_OVER2, NOTE_ACROSS, NOTE_ARROW]
    NOTE_LINES = [NOTE_ON_LINE, NOTE_OVER2, NOTE_ACROSS, NOTE_ARROW].map { |r| Regex.new("#{r.source}:(?<text>.*)\\z", r.options) }
    # The one-line form as burl read it before Paul's ruling (D16).
    NOTE_OF_WIDE = Regex.new("#{NOTE_ON.source}:(?<text>.*)\\z", NOTE_ON.options)
    NOTE_BLOCKS  = NOTE_FORMS.map { |r| Regex.new("#{r.source}\\z", r.options) }

    # Any closer closes any participant note, with at most one whitespace
    # character after `end` (G19, T53, T98); an arrow note's block closes
    # only on `end note` (`FactorySequenceNoteOnArrowCommand.java:185`).
    NOTE_END       = /\Aend[ \t\n\x0B\f\r\x{00A0}]?[hr]?note\z/i
    ARROW_NOTE_END = /\Aend[ \t\n\x0B\f\r\x{00A0}]?note\z/i

    # `noteleft of A : n`: the keyword glued to its position word. The
    # oracle's `style stereo` is `[hr]?note` then `ws*` (the optional
    # `<<...>>` is wrapped in `ws*`), so no space is needed before the
    # position (G25, T106, T107). Only a line one of the note forms
    # matches is a note this way; anything else that begins `note...`
    # (`notebook -> A`, T108) is left to the rest of dispatch.
    private def glued_note?(text) : Bool
      return false unless /\A(?:&[ \t\n\x0B\f\r\x{00A0}]*)?(?:\/[ \t\n\x0B\f\r\x{00A0}]*)?[hr]?note/i.match(text)
      NOTE_LINES.any?(&.matches?(text)) || NOTE_BLOCKS.any?(&.matches?(text))
    end

    private def note(text, raw, number, lines, index) : Int32
      block = false
      m = NOTE_LINES.each.compact_map(&.match(text)).first?
      unless m
        m = NOTE_BLOCKS.each.compact_map(&.match(text)).first?
        block = true
      end
      style = /\A[&\/ \t\n\x0B\f\r\x{00A0}]*([hr]?note)/i.match(text).try(&.[1].downcase) || "note"
      if !m && NOTE_OF_WIDE.matches?(text)
        unsupported(number, raw, style, Unsupported::Reason::OutOfScope,
          "more than one whitespace character after `of` in a one-line note; no sequence command takes it in the reference implementation, which reads a plain `note` as a class diagram and an `hnote` or `& note` as a syntax error (D16)")
        return index
      end
      unless m
        unsupported(number, raw, style, Unsupported::Reason::OutOfScope,
          "not a note the sequence grammar accepts; the reference implementation rejects this line")
        return index
      end

      return index if !block && java_line_break?(raw, number, "a note")
      pos = m["pos"].downcase
      if pos == "accross"
        unsupported(number, raw, style, Unsupported::Reason::OutOfScope,
          "Use 'across' instead of 'accross' -- the reference implementation's own message")
        return index
      end

      targets = [m["p1"]?, m["p2"]?].compact.map { |t| unquote(t) }
      position = note_position(pos, targets.empty?)

      if block
        arrow = position.left? || position.right? || position.top? || position.bottom?
        closer = block_closer(lines, index, arrow ? ARROW_NOTE_END : NOTE_END)
        unless closer
          unsupported(number, raw, style, Unsupported::Reason::OutOfScope,
            "a multi-line note with no `end note`; the reference implementation rejects it")
          return index
        end
        body = shared_indent_removed(lines[index...closer])
        count = closer - index
        # The oracle checks a block note's colour when it executes the
        # block, and reports it on the closer's line (T109; measured
        # 2026-10-05 for note, hnote, rnote and an arrow note: `end note`
        # on line 6 gives `ERROR` / `5`). A block with no body lines is
        # never made into a note, so its colour is never checked: it is
        # accepted, and not drawn (T96).
        colour_number, colour_raw = closer_line(number, index, closer), lines[closer]
        index = closer + 1
      else
        body = text_trim(m["text"])
        count = 1
        colour_number, colour_raw = number, raw
      end
      # After the block's closer is found, so a refused block note takes
      # its body with it and the refusal stands alone.
      return index if count > 0 && no_such_colour?([m["color"]?], colour_raw, colour_number)

      if position.in?(NotePosition::Left, NotePosition::Right, NotePosition::Top, NotePosition::Bottom) &&
         note_anchor_is_else?
        unsupported(number, raw, style, Unsupported::Reason::OutOfScope,
          "a note after `else` is not drawn by PlantUML: it attaches to the else and the reference implementation drops it silently")
        return index
      end

      targets.each { |t| touch(t, number) }
      @elements << Note.new(number, raw, position, note_shape(style), targets, body,
        m["color"]?, m["stereo1"]? || m["stereo2"]?, !!(m["amp"]? || m["slash"]?), count, m["url"]?,
        parallel: !!m["amp"]?, vmerge: !!m["slash"]?, block: !!block)
      index
    end

    # The note's position word, read with whether it named a participant:
    # `left`/`right` alone sit against the previous message.
    private def note_position(pos : String, no_target : Bool) : NotePosition
      case pos
      when "across" then NotePosition::Across
      when "top"    then NotePosition::Top
      when "bottom" then NotePosition::Bottom
      when "over"   then NotePosition::Over
      when "left"   then no_target ? NotePosition::Left : NotePosition::LeftOf
      else               no_target ? NotePosition::Right : NotePosition::RightOf
      end
    end

    private def note_shape(style : String) : NoteShape
      case style
      when "hnote" then NoteShape::Hexagon
      when "rnote" then NoteShape::Rectangle
      else              NoteShape::Folded
      end
    end

    # Whether an arrow note written now would be drawn against an `else`:
    # the last element the group fold counts as an anchor is a
    # `GroupElse`. The oracle attaches the note there and draws nothing
    # (T102), so burl refuses it by name rather than keeping a line that
    # would vanish (D32; Paul, 2026-10-04: "Refuse it by name").
    private def note_anchor_is_else? : Bool
      @elements.reverse_each do |el|
        return el.is_a?(GroupElse) if GroupFold.group_fold_anchor?(el)
      end
      false
    end

    # A block's lines as `BlocLines.removeEmptyColumns` leaves them (S28,
    # T99): while every line that is not empty starts with a space or a
    # tab, one character goes from the front of each. Nothing goes from
    # the end -- trailing spaces and tabs are drawn, and a line of spaces
    # is not empty, so it counts and is trimmed with the rest (u59,
    # measured 2026-10-11 on 1.2026.3 and 1.2026.8, text art and teoz
    # SVG alike). A U+00A0 or U+2003 is never removed (03 T164). A CRLF
    # source's `\r` never gets here: `String#lines` takes it with the
    # `\n`.
    private def shared_indent_removed(body : Array(String)) : String
      lines = body
      while removable_column?(lines)
        lines = lines.map { |l| l.empty? ? l : l[1..] }
      end
      lines.join("\n")
    end

    private def removable_column?(lines : Array(String)) : Bool
      present = lines.reject(&.empty?)
      !present.empty? && present.all? { |l| l[0] == ' ' || l[0] == '\t' }
    end
  end
end
