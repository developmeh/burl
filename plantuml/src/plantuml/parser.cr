# The `Parser` skeleton: its state, the line loop and the dispatch. Every
# area file reopens `Parser` with that area's private defs.

module PlantUML
  # :nodoc:
  class Parser
    def initialize(@source : String)
      @elements = [] of Element
      @participants = [] of Participant
      @skinparams = {} of String => String
      @name = nil.as(String?)
      @title = nil.as(String?)
      @header = nil.as(String?)
      @footer = nil.as(String?)
      @caption = nil.as(String?)
      @footbox = true
      @opened = false
      @closed = false
      @box = nil.as(Box?)
    end

    def parse : Diagram
      # The frame loop, comments and line joining: frame.cr (area 01).
      # The oracle drops ONE U+FEFF from the front of every line before it
      # reads it (01 T84; measured 2026-10-05: `<FEFF>participant A`,
      # `<FEFF>== d ==` and a block note's `<FEFF>x y` read as without it,
      # and `<FEFF><FEFF>two` as `<FEFF>two`; two in front of a command,
      # or one after a space, is a syntax error).
      complete = read_frame(@source.lines.map(&.lchop('\u{FEFF}')))
      autonumber_refuse_unstarted_resumes
      refuse_activation_errors

      Diagram.new(
        name: @name, title: @title, header: @header, footer: @footer,
        caption: @caption, elements: @elements, participants: @participants,
        skinparams: @skinparams, footbox: @footbox, complete: complete,
        hides: @hides,
        legend: @legend, legend_vertical: @legend_vertical, legend_horizontal: @legend_horizontal,
        legend_line: @legend_line,
      )
    end

    # Java's `\s` and U+00A0: what the oracle's `[%s]` matches between the
    # parts of a command (02 G1, `Pattern2.java:57`).
    JAVA_SPACE = {' ', '\t', '\n', '\v', '\f', '\r', '\u00A0'}
    # The same as a regex class. Crystal's `\s` is Unicode's (PCRE2 with
    # UCP: it matches U+2003 and U+3000 too), where Java's is ASCII, so a
    # pattern that stands for the oracle's `[%s]` spells it out.
    JAVA_WS = %q([ \t\n\x0B\f\r\x{00A0}])

    # A command's text as the oracle keeps it: the `[%s]*` before it in
    # the pattern takes Java's spaces and U+00A0 off its front, and
    # `String.trim` takes every character up to U+0020 off its end, and
    # nothing else. So a trailing U+00A0 or U+2003, and a leading U+2003,
    # are kept and drawn (03 T164; measured 2026-10-05: `A -> B : abc`
    # then U+00A0 draws `abc&#160;`, 24.908 wide against 21.528).
    # Crystal's `strip` takes every Unicode space at both ends, which burl
    # did until lane-puml-parse2.
    private def text_trim(s : String) : String
      s.lstrip { |c| JAVA_SPACE.includes?(c) }.rstrip { |c| c.ord <= 0x20 }
    end

    # Handle one body line. Returns the index to continue reading from,
    # which the multi-line forms advance past their own terminator.
    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when text.starts_with?('!')
        preprocessor(number, raw, text)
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
          Unsupported::Reason::OutOfScope,
          "not a line of the sequence grammar")
      end
      index
    end
  end
end
