module PlantUML::Description
  # How the description parser reads notes (formal-spec 12 G12, S58): split
  # from parser.cr, which is near the arch limit of 500 non-comment lines.
  class Parser
    NOTE_LINE = /\Anote(?=#{WS}|\z)/i
    # What a note may be on (`DescriptionDiagramFactory`'s `CODE`, read at
    # a00eddaf): `() X`, `() "L"`, `[L]`, `(L)`, `:L:`, `"L"` or a name.
    NOTE_TARGET = %q<\(\)[ \t]*[\p{L}\p{N}_.]+|\(\)[ \t]*"[^"]+"|\[[^\]*]+[^\]]*\]|\((?!\*\))[^)]+\)|:[^:]+:|"[^"]+"|[\p{L}\p{N}_.]+>
    # `note left of A : text` and its block form; what follows the target
    # is read by `note_rest`.
    NOTE_OF = /\Anote#{WS}+(right|left|top|bottom)(?:#{WS}+of#{WS}+(#{NOTE_TARGET})|(?=#{WS}|:|\z))#{WS}*(.*)\z/i
    # `note "text" as N`, and `note as N` with a block.
    NOTE_AS      = /\Anote#{WS}+(?:"([^"]+)"#{WS}+)?as#{WS}+([\p{L}\p{N}_.]+)(?![\p{L}\p{N}_.])#{WS}*(.*)\z/i
    NOTE_ON_LINK = /\Anote#{WS}+(?:(?:right|left|top|bottom)#{WS}+)?on#{WS}+link(?=#{WS}|:|\z)/i
    # A line break written in a block's line, which the jar does not cut there.
    NOTE_BREAK = /\\[nlr]/
    # A note's place under `left to right direction` (`Position.withRankdir`).
    NOTE_TURNED = {"right" => "bottom", "left" => "top", "bottom" => "right", "top" => "left"}
    # A note on an element has no name of its own (the jar's `GMN<n>`); this
    # one no source can write.
    NOTE_KEY = "\u{1}note"
    # The first note read: where its refusal goes should the diagram
    # turn out to have C4's elements (`check_notes`).
    @first_note : {Int32, Int32, String}? = nil

    # A note line (12 G12): read, with its block when it has no text of its
    # own. Returns the index to go on from, or nil when `text` starts no note.
    private def note_line(text, raw, number, lines, index) : Int32?
      return nil unless NOTE_LINE.matches?(text)
      # Beside C4's elements a note is unmeasured, and refused as it was.
      return index.tap { gap(number, raw, "note") } unless @entities.all?(&.plain?) && @groups.all?(&.composite?)
      return index.tap { gap(number, raw, "a note on a link") } if NOTE_ON_LINK.matches?(text)
      on, as_ = NOTE_OF.match(text), NOTE_AS.match(text)
      # Any other line that starts with `note` is read as it was.
      m = on || as_ || return nil
      why = as_ && m[3].starts_with?(':') ? "a note written another way" : Parser.note_rest(m[3])
      return index.tap { gap(number, raw, why) } if why
      @first_note ||= {@elements.size, number, raw}
      one = on ? m[3].lchop?(':').try(&.lstrip) : m[1]?
      body, after = note_text(one, raw, number, lines, index)
      return after unless body
      on ? note_on(m[1].downcase, m[2]?, body, raw, number) : note_as(m[2], body, raw, number)
      after
    end

    # What follows a note's target or name, when it is not its text: the
    # refusal's name, or nil for none or a `: text`.
    def self.note_rest(rest : String) : String?
      case rest
      when "", /\A:/ then nil
      when /\A\$/    then "a tag on a note"
      when /\A<</    then "a stereotype on a note"
      when /\A#/     then "a note color"
      when /\A\[\[/  then "a [[link]] on a note"
      when "{"       then "a note written with { }"
      else                "a note written another way"
      end
    end

    # The note's lines: its one line's text cut at each `\n`, or the block
    # up to `end note`, each line trimmed. Nil when refused, by name.
    private def note_text(one : String?, raw, number, lines, index) : {Array(String)?, Int32}
      if one
        body, after = EntityImage.split_lines(one), index
        why = "a \\l or \\r line break in a note" if EntityImage.breaks(one).any? { |b| b != 'n' }
      elsif block = read_block("note", lines, index)
        body, after = block
        why = "a note whose lines are indented unequally or end in blanks" if @block_padded
        why ||= "a \\n, \\l or \\r in a note's block" if body.any?(&.matches?(NOTE_BREAK))
      else
        return {nil, index}.tap { gap(number, raw, "a note that is never closed") }
      end
      why ||= "a note with no text" if body.empty? || body == [""]
      why ||= "an empty line in a note" if body.any?(&.empty?)
      return {nil, after}.tap { gap(number, raw, why) } if why
      {body, after}
    end

    # `note left of A` (12 S58): a note and its dashed link to A, left and
    # top from the note, right and bottom to it; left and right of length
    # 1, top and bottom of 2. The note is in the body open at its line.
    private def note_on(side : String, target : String?, body : Array(String), raw, number) : Nil
      return gap(number, raw, "a note #{side} of the element written last") unless target
      name = Parser.note_target(target)
      return gap(number, raw, "a note on the body #{name}") if @groups.any?(&.alias.==(name))
      e = @entities.find(&.alias.==(name)) || return gap(number, raw, "a note on an undeclared #{name}")
      return gap(number, raw, "a note on a #{e.port? ? "port" : "note"}") if e.port? || e.shape == "note"
      side = NOTE_TURNED[side] if @left_to_right
      note = "#{NOTE_KEY}#{@entities.count(&.shape.==("note")) + 1}"
      @entities << Entity.new(note, body.join('\n'), "", number, @open.last?, "note")
      from, to = side.in?("left", "top") ? {note, name} : {name, note}
      @links << Link.new(from, to, "", number, side.in?("left", "right") ? 1 : 2, head_to: false, plain: true, dotted: true)
    end

    # `note "text" as N`: a note with no link of its own; a link names it
    # by its alias.
    private def note_as(name : String, body : Array(String), raw, number) : Nil
      return gap(number, raw, "a note named #{name}, as another element is") if taken?(name)
      @entities << Entity.new(name, body.join('\n'), "", number, @open.last?, "note")
    end

    # The name a note's target names (`DescriptionDiagram.cleanId`): what
    # its brackets, colons or quotes hold, or the name after `()`.
    def self.note_target(t : String) : String
      t = t[2..].strip if t.starts_with?("()")
      t.size > 1 && {t[0], t[-1]}.in?({'[', ']'}, {'(', ')'}, {':', ':'}, {'"', '"'}) ? t[1...-1] : t
    end

    # A note beside C4's elements is unmeasured, and refused where and as
    # it was before notes were read. A note beside a frame and a filter
    # beside a note are refused by name.
    private def check_notes : Nil
      return unless @entities.any?(&.shape.==("note"))
      if (first = @first_note) && !(@entities.all?(&.plain?) && @groups.all?(&.composite?))
        why = Unsupported.new(first[1], first[2], "note in a description diagram", Unsupported::Reason::NotImplemented, nil)
        return @elements.insert(first[0], why)
      end
      # A frame's members are not where 1.2026.10 draws them yet, with or
      # without a note, so a note beside a frame stays refused.
      return gap(first[1], first[2], "a note beside a frame") if first && @groups.any?(&.body_shape.==("frame"))
      @filters.first?.try { |f| gap(f[2], "", "#{f[0]} #{f[1]} beside a note") }
    end
  end
end
