# Area 09 (formal-spec/09-errors-and-refusal.md): the element that keeps
# the subset honest.

module PlantUML
  # A line the sequence grammar does not accept, or accepts and this
  # shard does not implement, or hands to a preprocessor this shard does
  # not run.
  #
  # **This is the element that keeps the subset honest.** A renderer is
  # expected to refuse a diagram that holds one of these, naming
  # `#construct`, rather than drawing the rest and hoping.
  #
  # The distinction between the reasons is not academic. A construct
  # PlantUML itself rejects is a *bug in the note*; one PlantUML accepts
  # and this shard does not is a *gap in burl*, and only the second is a
  # promise to the reader. A preprocessor directive is neither: it is a
  # program burl will not run.
  #
  # ```
  # d = PlantUML.parse("!include common.puml\nAlice -> Bob : hi")
  # d.unsupported.first.reason  # => PlantUML::Unsupported::Reason::Preprocessor
  # d.unsupported.first.message # => "burl does not run the PlantUML preprocessor: !include"
  # ```
  class Unsupported < Element
    enum Reason
      # In PlantUML's sequence grammar, not implemented here: the
      # reference implementation reads the line as sequence syntax, in
      # some context, and burl does not draw it yet.
      NotImplemented
      # Not in the sequence grammar at all: another diagram type, a
      # second diagram, or a line the reference implementation rejects
      # or reads as some other diagram type.
      OutOfScope
      # A preprocessor line, one whose first non-blank character is `!`.
      # The reference implementation runs it before the diagram sees the
      # source, or hands it to the diagram (`!assume`, an unknown word);
      # burl runs none of them. `!pragma` is the exception: it is not
      # refused but recorded, as a `Pragma` (area 07).
      Preprocessor
    end

    getter construct : String
    getter reason : Reason
    getter detail : String?

    def initialize(@line_number, @source, @construct, @reason, @detail = nil)
    end

    # What a renderer tells the reader, worded by `#reason`: only a
    # construct in the grammar is promised for later.
    def message : String
      base = case reason
             in .not_implemented? then "burl does not draw this yet: #{construct}"
             in .out_of_scope?    then "not sequence-diagram syntax: #{construct}"
             in .preprocessor?    then "burl does not run the PlantUML preprocessor: #{construct}"
             end
      detail ? "#{base} (#{detail})" : base
    end
  end

  # :nodoc:
  class Parser
    private def unsupported(number, raw, construct, reason, detail = nil)
      @elements << Unsupported.new(number, raw, construct, reason, detail)
    end

    # A `!` line, named by its first word: the directive, or for
    # `!$x = v` the variable it assigns. A `!pragma` line is not refused
    # here: the reference implementation hands it to the diagram, and
    # area 07's `pragma` (skinparam.cr) records it.
    private def preprocessor(number, raw, text)
      return pragma(number, raw, text) if text =~ /\A!pragma(?:[ \t\n\x0B\f\r\x{00A0}]|\z)/i
      unsupported(number, raw, text.split(/[ \t\n\x0B\f\r\x{00A0}]/).first, Unsupported::Reason::Preprocessor)
    end
  end
end
