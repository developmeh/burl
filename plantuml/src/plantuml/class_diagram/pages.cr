module PlantUML::ClassDiagram
  # `newpage` in a class diagram (formal-spec 14 G13; plan 2216 C8d). 1.2026.10's `-tsvg`
  # writes the first page only, and nothing after the first `newpage` changes it: a later
  # `hide`, skinparam or link to a first-page class draws the same bytes as the first page
  # alone (c8d-np-two and its probes). A line on a later page the class factory does not
  # take is still an error (rc 200), so the later pages are read here as a class diagram
  # of their own, and the first thing that reading refuses is refused, by name.
  class Parser
    PAGE_BREAK   = /\A@?newpage\z/i
    TITLED_BREAK = /\A@?newpage(?:#{ClassDiagram::WS}*:|#{ClassDiagram::WS}+)/i
    PAGE_END     = /\A[@\\]end/

    # A `newpage` line: the first page ends here and the lines up to the diagram's end
    # are kept for `check_later_pages`. Returns the index to go on from, or nil when the
    # line is no `newpage`. A titled one, and one inside a block, are unmeasured.
    private def page_break(text, raw, number, lines, index) : Int32?
      return nil unless PAGE_BREAK.matches?(text) || TITLED_BREAK.matches?(text)
      unless PAGE_BREAK.matches?(text)
        gap(number, raw, "a newpage with a title")
        return index
      end
      unless @group_stack.empty? && @together.nil? && @packages == 0
        gap(number, raw, "a newpage inside a block")
        return index
      end
      stop = (index...lines.size).find { |i| PAGE_END.matches?(lines[i].strip) } || lines.size
      @later = {index, lines[index...stop]}
      stop
    end

    # The pages after the first, read as a class diagram of their own: its first refusal
    # is this diagram's, on the line it came from, and a line that is no class syntax
    # leaves the whole source to the next factory, as on the first page (14 G1).
    private def check_later_pages : Nil
      start, later = @later || return
      g = Parser.new((["@startuml"] + later + ["@enduml"]).join('\n')).graph
      @class_syntax = false unless g.class_syntax?
      g.diagram.unsupported.first?.try do |u|
        unsupported(source_line(start + u.line_number - 2), u.source, u.construct, u.reason, u.detail)
      end
    end
  end
end
