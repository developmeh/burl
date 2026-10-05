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
      complete = read_frame(@source.lines)
      autonumber_refuse_unstarted_resumes
      refuse_activation_errors

      Diagram.new(
        name: @name, title: @title, header: @header, footer: @footer,
        caption: @caption, elements: @elements, participants: @participants,
        skinparams: @skinparams, footbox: @footbox, complete: complete,
        hides: @hides,
        legend: @legend, legend_vertical: @legend_vertical, legend_horizontal: @legend_horizontal,
      )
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
        unsupported(number, raw, text.split(/\s+/).first,
          Unsupported::Reason::OutOfScope,
          "not a line of the sequence grammar")
      end
      index
    end
  end
end
