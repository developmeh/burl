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
  # promise to the reader. A preprocessor form outside the subset burl
  # runs (formal-spec 09 S12) is neither: it is a program burl will not
  # run.
  #
  # ```
  # d = PlantUML.parse("!theme plain\nAlice -> Bob : hi")
  # d.unsupported.first.reason  # => PlantUML::Unsupported::Reason::Preprocessor
  # d.unsupported.first.message # => "not in burl's preprocessor subset: !theme"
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
      # burl runs the subset C4-PlantUML uses (09 S12) and refuses the
      # rest, a builtin call outside it included. `!pragma` is the
      # exception: it is not refused but recorded, as a `Pragma` (area 07).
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
             in .preprocessor?    then "not in burl's preprocessor subset: #{construct}"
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
      return if number == @preproc_refused
      unsupported(number, raw, text.split(/[ \t\n\x0B\f\r\x{00A0}]/).first, Unsupported::Reason::Preprocessor)
    end

    # The preprocessor subset (09 S12), run only on a source that uses
    # it (`Preproc.wanted?`); any other source is read as written. The
    # expansion's lines are read in place of the source's, each charged
    # to the source line that made it. A form outside the subset refuses
    # the diagram at its line, by the name `Preproc::Error` gives it, and
    # the source is then read unexpanded, so every other `!` line is
    # refused by its directive as before. A local `!include` is refused:
    # a fence in a note has no folder to resolve it against.
    private def preprocess(lines : Array(String)) : Array(String)
      return lines unless Preproc.wanted?(lines)
      return lines if exits_alone?(lines)
      expanded = Preproc.expand(lines, called: @preproc_called, warnings: @preproc_warnings)
      @origins = expanded.map(&.origin)
      expanded.map(&.text)
    rescue e : Preproc::Error
      line = e.line || 1
      @preproc_refused = line
      unsupported(line, lines[line - 1]? || "", e.construct, Unsupported::Reason::Preprocessor)
      lines
    end

    # A source whose only preprocessor lines are `!exit`s (01 S27) is read
    # unexpanded, the frame loop pausing at each. An `!exit` beside any
    # other preprocessor line, or inside a block comment, is refused by
    # name: 1.2026.10 draws its welcome screen for `!exit` in a comment
    # and in a false `!if`, which nothing here explains. False for a
    # source with no `!exit`, which the preprocessor reads as before.
    private def exits_alone?(lines : Array(String)) : Bool
      exits = lines.each_index.select { |i| Parser.exit_line?(lines[i]) }.to_a
      return false if exits.empty?
      others = lines.any? do |l|
        t = Preproc.java_trim(l)
        (t.starts_with?('!') && !Parser.exit_line?(l) && !Preproc::PRAGMA.matches?(t)) || Preproc::BUILTIN_CALL.matches?(l)
      end
      at = exits.first
      if others
        unsupported(at + 1, lines[at], "!exit", Unsupported::Reason::NotImplemented, "an !exit beside other preprocessor lines")
      elsif c = exits.find { |i| in_block_comment?(lines, i) }
        unsupported(c + 1, lines[c], "!exit", Unsupported::Reason::NotImplemented, "an !exit inside a block comment")
      end
      true
    end

    # Whether line `at` lies inside a `/' ... '/` block opened on a line
    # before it (G9, G10), read as the frame loop reads comments.
    private def in_block_comment?(lines : Array(String), at : Int32) : Bool
      inside = false
      lines[0...at].each do |l|
        t = l.strip { |c| Parser.trimmable?(c) }
        if inside
          inside = false if t.ends_with?("'/")
        elsif t.starts_with?("/'") && !t.includes?("'/")
          inside = true
        end
      end
      inside
    end

    # The source line of the line at `index` of what the parser reads.
    private def source_line(index : Int32) : Int32
      @origins.try(&.[index]?) || index + 1
    end

    # The line a block's closer at `closer` is reported on, the block
    # having opened on `number` and its body starting at `index`.
    private def closer_line(number : Int32, index : Int32, closer : Int32) : Int32
      @origins.try(&.[closer]?) || number + (closer - index + 1)
    end
  end
end
