# The `Parser` skeleton: its state, the line loop and the dispatch. Every
# area file reopens `Parser` with that area's private defs.

module PlantUML
  # :nodoc:
  class Parser
    def initialize(@source : String)
      @elements = [] of Element
      @participants = [] of Participant
      @skinparams = {} of String => String
      @style_sheet = StyleSheet::Sheet.new
      @style_lines = [] of Int32
      @style_one_line = [] of Int32
      @name = nil.as(String?)
      @title = nil.as(String?)
      @header = nil.as(String?)
      @footer = nil.as(String?)
      @caption = nil.as(String?)
      @heading_lines = {} of String => Int32
      @footbox = true
      @opened = false
      @closed = false
      @box = nil.as(Box?)
      # The expanded line's source line, by index, when the preprocessor
      # ran (09 S12); and the line it refused, if it refused one.
      @origins = nil.as(Array(Int32)?)
      @preproc_refused = nil.as(Int32?)
      @preproc_called = Set(String).new
      @preproc_warnings = [] of Array(String)
    end

    def parse : Diagram
      # The frame loop, comments and line joining: frame.cr (area 01).
      # The oracle drops ONE U+FEFF from the front of every line before it
      # reads it (01 T84; measured 2026-10-05: `<FEFF>participant A`,
      # `<FEFF>== d ==` and a block note's `<FEFF>x y` read as without it,
      # and `<FEFF><FEFF>two` as `<FEFF>two`; two in front of a command,
      # or one after a space, is a syntax error). Then it reads every en
      # dash (U+2013) as `-`, in any position (`ReadLineReader.readLine`,
      # v1.2026.8: `s.replace('–', '-')`; measured on 1.2026.3,
      # 2026-10-11: `A –> B : x` is an arrow, `...d–e...` reads as
      # `...d-e...`, and of 712 codepoints in a label only U+2013 is drawn
      # differently in text art).
      complete = read_frame(preprocess(PlantUML.source_lines(@source).map { |l| l.lchop('\u{FEFF}').tr("–", "-") }))
      autonumber_refuse_unstarted_resumes
      refuse_activation_errors

      Diagram.new(
        name: @name, title: @title, header: @header, footer: @footer,
        caption: @caption, elements: @elements, participants: @participants,
        skinparams: @skinparams, footbox: @footbox, complete: complete,
        hides: @hides,
        legend: @legend, legend_vertical: @legend_vertical, legend_horizontal: @legend_horizontal,
        legend_line: @legend_line, heading_lines: @heading_lines, heading_aligns: @heading_aligns,
        heading_padded: @heading_padded,
        preprocessor_calls: @preproc_called,
        preprocessor_warnings: @preproc_warnings,
        style_sheet: @style_sheet, style_lines: @style_lines, style_one_line: @style_one_line,
      )
    end

    # Java's `\s` and U+00A0: what the oracle's `[%s]` matches between the
    # parts of a command (02 G1, `Pattern2.java:57`).
    JAVA_SPACE = {' ', '\t', '\n', '\v', '\f', '\r', '\u00A0'}
    # The same as a regex class. Crystal's `\s` is Unicode's (PCRE2 with
    # UCP: it matches U+2003 and U+3000 too), where Java's is ASCII, so a
    # pattern that stands for the oracle's `[%s]` spells it out.
    JAVA_WS = %q([ \t\n\x0B\f\r\x{00A0}])

    # What `StringUtils.trin` takes off a string: every character up to
    # U+0020, and U+00A0 (`StringUtils.isTrimmable`, a00eddaf). 1.2026.8's
    # `trin` took only the first kind. U+2003 and the other Unicode spaces
    # are trimmable in neither.
    def self.trimmable?(c : Char) : Bool
      c.ord <= 0x20 || c == '\u00A0'
    end

    # A command's text as the oracle keeps it: the `[%s]*` before it in
    # the pattern takes Java's spaces and U+00A0 off its front, and
    # `String.trim` takes every character up to U+0020 off its end, and
    # nothing else. This is for a text the pattern cuts out of the middle
    # of the line, `== abc<U+00A0> ==` or `group abc<U+00A0> [s]`, whose
    # U+00A0 is not at the line's end: both 1.2026.8 and 1.2026.10 keep it
    # and draw `abc&#160;` (24.908 wide against 21.528; 03 T164, and plan
    # 1354 M6 on 1.2026.10). A U+00A0 at the end of the LINE goes first,
    # in `command_trim`, since 1.2026.10 trims the line with `trin`.
    # Crystal's `strip` takes every Unicode space at both ends, which burl
    # did until lane-puml-parse2.
    private def text_trim(s : String) : String
      s.lstrip { |c| JAVA_SPACE.includes?(c) }.rstrip { |c| c.ord <= 0x20 }
    end

    # A trimmed text, or nil when it is empty. Crystal's `presence` also
    # drops a text made only of Unicode spaces, and the oracle draws one:
    # `A -> B : <U+3000>` is labelled U+3000 in 1.2026.8.
    private def nonempty(s : String?) : String?
      s.nil? || s.empty? ? nil : s
    end

    # U+000B on a line with no other whitespace (03 T166). `[%s]` takes it,
    # but the oracle tries a command whose pattern has a bare `[%s]+`
    # between its words only on a line holding a space, a tab, CR, LF, FF
    # or U+00A0 (`RegexConcat.java:141-151`, `FoxSignature.java:48-79`,
    # `RegexLeaf.java:160-162`). So `participant\vA` is a syntax error
    # there, and `alt\va`, `box\v"b"` and `hide\vfootbox`, whose patterns
    # nest it or have none, are read. These are the commands burl reads
    # that have one, read from v1.2026.3's sources.
    FOX_SPACE = /[ \t\n\f\r\x{00A0}]/
    VT_ONLY   = [
      /\A(?:participant|actor|create|boundary|control|entity|queue|database|collections|activate|deactivate|destroy|autoactivate|autonewpage|skin|skinparam|skinparamlocked|scale|minwidth|page|sprite|set|url|!pragma|!assume)\x0B/i,
      /\Aautonumber\x0B+(?:inc|resume|stop)/i,
      /\A(?:hide|show)\x0B(?!\x0B*footbox\z)/i,
      /\Aref(?:#\w+)?\x0B/i,
    ]

    private def vt_only?(text, raw, number) : Bool
      return false if !text.includes?('\v') || FOX_SPACE.matches?(text)
      notes = {NOTE_LINES, NOTE_BLOCKS}.any? { |forms| forms[0, 2].any?(&.matches?(text)) }
      return false unless notes || VT_ONLY.any?(&.matches?(text))
      unsupported(number, raw, text.split('\v').first, Unsupported::Reason::OutOfScope,
        "U+000B is the only whitespace on the line, and the reference implementation does not try this command then")
      true
    end

    # The oracle hands a line to the first command that accepts it, in
    # `SequenceDiagramFactory.initCommandsList`'s order (v1.2026.8:98-156),
    # and `CommandArrow` comes before every command but the headings, the
    # common ones (pragma, skinparam, skin, scale, hide and show),
    # `activate`/`deactivate`/`destroy`/`create X`, a bare `deactivate`
    # and the declarations. So a line the message grammar matches is a
    # message whatever keyword starts it, unless one of those takes it
    # first: `alt x-y` is a message from `alt` to `y` (a ` x` dressing and
    # a `-` body), whose `end` then has no group to close, and `...d-e...`
    # is an arrow with no head, which is no sequence diagram (03 G8a,
    # measured on 1.2026.3 and 1.2026.8, 2026-10-11).
    private def arrow_first?(text) : Bool
      # `autonumber -1` would be refused here as a headless arrow, and is
      # by the autonumber area under its own name, which says more (T40).
      MESSAGE.matches?(text) && !before_arrow?(text) && !AUTONUMBER_SIGNED.matches?(text)
    end

    # The commands ahead of `CommandArrow`, as this shard reads them.
    private def before_arrow?(text) : Bool
      return true if HEADING_HEAD.matches?(text)
      return true if SKINPARAM_LINE.matches?(text) || SKINPARAM_OPEN.matches?(text)
      return true if text =~ /\A(?:skin|scale)[ \t\n\x0B\f\r\x{00A0}]/i
      if m = /\A(?:hide|show)[ \t\n\x0B\f\r\x{00A0}]+(.+)\z/i.match(text)
        return true if KNOWN_HIDE.matches?(m[1])
      end
      return true if LIFELINE_CMD.matches?(text) || /\Adeactivate[ \t\n\x0B\f\r\x{00A0}]*\z/i.matches?(text)
      !declaration_form(text).nil?
    end

    # The catch-all's detail: no sequence command matched the line, where
    # 1.2026.8 moves on to the next diagram factory (01 G7). The
    # description parser takes a source over on it (formal-spec 12 G1).
    NOT_SEQUENCE = "not a line of the sequence grammar"

    # Handle one body line. Returns the index to continue reading from,
    # which the multi-line forms advance past their own terminator.
    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when vt_only?(text, raw, number)
      when text.starts_with?('!')
        preprocessor(number, raw, text)
      when arrow_first?(text) && message(text, raw, number)
        # area 03, arrows.cr, ahead of every area below but the ones
        # `before_arrow?` names (03 G8a).
      when i = skinparam_area(text, raw, number, lines, index)
        return i
      when box_command(text, raw, number)
      when after = frame_line(text, raw, number, lines, index)
        return after
      when autonumber_line?(text)
        autonumber(text, raw, number)
      when spacing(text, raw, number)
        # A divider, delay or gap: area 05, groups_notes.cr.
      when LIFELINE_LINE.matches?(text)
        lifeline_line(text, raw, number)
      when next_index = group_or_note(text, raw, number, lines, index)
        # A group line, a note or a ref: area 05, groups_notes.cr.
        return next_index
      when text =~ /\Aand\b/i
        # Not a keyword here, whatever a Mermaid habit suggests. The
        # reference implementation rejects the whole diagram; so does
        # this, by name.
        unsupported(number, raw, "and", Unsupported::Reason::OutOfScope,
          "`par` branches are separated by `else`; `and` is a syntax error")
      when next_index = declaration(text, raw, number, lines, index)
        return next_index
      when message(text, raw, number)
        # area 03, arrows.cr: a message, an edge message or an anchor link
      when hyphenated(text, raw, number)
      else
        unsupported(number, raw, text.split(/[ \t\n\x0B\f\r\x{00A0}]+/).first,
          Unsupported::Reason::OutOfScope, NOT_SEQUENCE)
      end
      index
    end
  end
end
