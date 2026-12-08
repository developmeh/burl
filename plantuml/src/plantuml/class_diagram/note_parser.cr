module PlantUML::ClassDiagram
  # How the class parser reads notes (formal-spec 14 G9): split from parser.cr, which is
  # near the arch limit of 500 non-comment lines.
  class Parser
    NOTE_SIDE = "(?<side>top|bottom|left|right)"
    NOTE_FILL = "(?:#{ClassDiagram::WS}*(?<colour>#\\w+))?"
    # A note's target: a name, its words joined by anything but `::`, which starts a member.
    NOTE_TARGET = %q((?:[\p{L}\p{N}_$]+(?:(?:\.|\\\\|\\)[\p{L}\p{N}_$]+)*|"[^"]+"))
    NOTE_TEXT   = "(?:#{ClassDiagram::WS}*:#{ClassDiagram::WS}*(?<text>.*))?"
    # A stereotype, which picks the note's `noteBackgroundColor<<name>>` (14 S26).
    NOTE_STEREO = "(?:#{ClassDiagram::WS}*<<(?<stereo>[^<>]+)>>)?"
    # `note left of A : text` and its block form, on a class or, with `::`, on a member
    # (`CommandFactoryNoteOnEntity`, `CommandFactoryTipOnEntity`, a00eddaf).
    NOTE_OF = /\Anote#{ClassDiagram::WS}+#{NOTE_SIDE}#{ClassDiagram::WS}+of#{ClassDiagram::WS}+(?<target>#{NOTE_TARGET})(?:::(?<member>"[^"]+"|[^\s#:"<]+))?#{NOTE_STEREO}#{NOTE_FILL}#{NOTE_TEXT}\z/i
    # `note left : text`: on the class declared last.
    NOTE_LAST = /\Anote#{ClassDiagram::WS}+#{NOTE_SIDE}#{NOTE_STEREO}#{NOTE_FILL}#{NOTE_TEXT}\z/i
    # `note "text" as N` and `note as N` with a block: a floating note.
    NOTE_FLOAT = /\Anote#{ClassDiagram::WS}+(?:"(?<quoted>[^"]+)"#{ClassDiagram::WS}+)?as#{ClassDiagram::WS}+(?<alias>[\p{L}\p{N}_]+)#{NOTE_FILL}\z/i
    # `note on link : text` and its block form: on the link written last.
    NOTE_ON_LINK = /\Anote#{ClassDiagram::WS}+(?:#{NOTE_SIDE}#{ClassDiagram::WS}+)?on#{ClassDiagram::WS}+link#{NOTE_FILL}#{NOTE_TEXT}\z/i
    # Any other line a note starts, so the hand-off and the refusal can name it.
    NOTE_ANY = /\Anote(?=#{ClassDiagram::WS}|\z)/i
    NOTE_END = /\Aend#{ClassDiagram::WS}*note\z/i

    # A note line (14 G9): read, with its block when it has no `: text`. Returns the
    # index to go on from, or nil when `text` starts no note.
    private def note(text : String, raw : String, number : Int32, lines : Array(String), index : Int32) : Int32?
      return nil unless NOTE_ANY.matches?(text)
      m = NOTE_OF.match(text) || NOTE_LAST.match(text) || NOTE_FLOAT.match(text) || NOTE_ON_LINK.match(text)
      unless m
        gap(number, raw, "a note written another way")
        return index
      end
      fill = nil
      if c = m["colour"]?
        fill = Render::Colour.parse?(c) || (gap(number, raw, "a note color #{c}"); return index)
      end
      fill ||= stereo_fill(m["stereo"]?)
      if m["member"]? && m["text"]?
        # The jar reads a member's note in its block form only (`CommandFactoryTipOnEntity`).
        gap(number, raw, "a one-line note on a member")
        return index
      end
      body, after = note_body(m, lines, index)
      return after unless body
      if NOTE_FLOAT.matches?(text)
        floating(m["alias"], body, fill, number)
      elsif NOTE_ON_LINK.matches?(text)
        on_link(body, fill, m["side"]?.try(&.downcase), raw, number)
      elsif m["member"]?
        member_note(m, body, fill, raw, number)
      else
        class_note(m, body, fill, raw, number)
      end
      after
    end

    # The note's lines: after `:`, cut at each `\n`; else the block up to `end note`,
    # each line trimmed. Nil when the block never ends, refused by name.
    private def note_body(m, lines : Array(String), index : Int32) : {Array(String)?, Int32}
      if t = (m["text"]? || m["quoted"]?)
        return {t.split("\\n"), index}
      end
      i = index
      body = [] of String
      while i < lines.size
        line = lines[i].strip
        return {body, i + 1} if NOTE_END.matches?(line)
        body << line
        i += 1
      end
      gap(source_line(index - 1), lines[index - 1]? || "", "a note that is never closed")
      {nil, lines.size}
    end

    private def note_entity(key : String, label : String, body : Array(String), fill : String?, number : Int32) : Entity
      e = make(key, label, @group_stack.last?, number)
      e.kind = "note"
      e.note = body
      e.fill = fill
      e
    end

    # `note "text" as N`: a note with no link of its own; links name it by its alias.
    private def floating(name : String, body : Array(String), fill : String?, number : Int32) : Nil
      note_entity(name, name, body, fill, number)
    end

    # `note left of A`: a note and its link to A (14 S23): left and top from the note,
    # right and bottom to it; left and right of length 1, top and bottom of 2.
    private def class_note(m, body : Array(String), fill : String?, raw : String, number : Int32) : Nil
      # A note on a package: the jar notes the package, where entity() would make a class.
      return gap(number, raw, "a note on a package") if (t = m["target"]?) && package_end(unquote(t))
      target = if t = m["target"]?
                 entity(unquote(t), number)
               else
                 @entities.reverse.find { |x| x.kind != "note" && x.kind != "tips" }
               end
      return gap(number, raw, "a note on no class") unless target
      return gap(number, raw, "a note on a note") if target.kind == "note"
      @notes += 1
      n = note_entity("#{NOTE_KEY}#{@notes}", "", body, fill, number)
      side = m["side"].downcase
      from, to = side.in?("left", "top") ? {n.name, target.name} : {target.name, n.name}
      length = side.in?("left", "right") ? 1 : 2
      # Dashed, as `CommandFactoryNoteOnEntity` makes it (`goDashed`).
      @links << Link.new(from, to, "", "", length, nil, nil, number, UNSET_LINE, 1.0, [7.0, 7.0], false, ClassDiagram::INK)
    end

    # `note right of A::m` (14 S24): the member's note joins the one tips entity of that
    # class and side, made at its first note with an invisible link of length 1 from the
    # class (right) or to it (left). A second note on one member replaces the first.
    private def member_note(m, body : Array(String), fill : String?, raw : String, number : Int32) : Nil
      side = m["side"].downcase
      return gap(number, raw, "a note #{side} of a member") unless side.in?("left", "right")
      target = entity(unquote(m["target"]), number) || return
      key = "#{NOTE_KEY}tips#{KEY_SEP}#{target.name}#{KEY_SEP}#{side}"
      tips = @entities.find(&.name.==(key))
      unless tips
        tips = make(key, "", target.group, number)
        tips.kind = "tips"
        from, to = side == "right" ? {target.name, key} : {key, target.name}
        @links << Link.new(from, to, "", "", 1, nil, nil, number, UNSET_LINE, 1.0, nil, false, ClassDiagram::INK, invisible: true)
      end
      member = unquote(m["member"])
      if i = tips.tips.index(&.[0].==(member))
        tips.tips[i] = {member, body, fill}
      else
        tips.tips << {member, body, fill}
      end
    end

    # `note on link`: the link written last takes it, beside its label on the side named,
    # below it when none is (14 S25).
    private def on_link(body : Array(String), fill : String?, side : String?, raw : String, number : Int32) : Nil
      last = @links.rindex { |l| !l.invisible }
      return gap(number, raw, "a note on no link") unless last
      l = @links[last]
      # Beside a label's `<` or `>` glyph or its mark's icon is unmeasured.
      return gap(number, raw, "a note on a link with a < or > glyph") if l.glyph
      @links[last] = l.copy_with(note_on: {body, fill, side})
    end
  end
end

module PlantUML::ClassDiagram
  class Parser
    # A note's `<<name>>` colour (`Colors.applyStereotypeForNote`, a00eddaf; 14 S26): the
    # `noteBackgroundColor<<name>>` set by the lines read so far, as the jar reads it when
    # the note's line runs; a colour the note names wins over it.
    private def stereo_fill(stereo : String?) : String?
      key = "notebackgroundcolor<<#{stereo.try(&.downcase) || return nil}>>"
      found = @elements.reverse_each.find { |e| e.is_a?(PlantUML::Skinparam) && PlantUML::Skinparam.normalize(e.key) == key }
      found.as?(PlantUML::Skinparam).try { |p| Render::Colour.parse?(p.value.strip) }
    end

    # The plain `noteBackgroundColor`, for each note that names no colour (14 S26).
    private def paint_notes : Nil
      back = @skin.note_back(nil) || return
      @entities.each do |e|
        e.fill ||= back if e.kind == "note"
        e.tips.map! { |(mem, body, fill)| {mem, body, fill || back} }
      end
      @links.map! { |l| (n = l.note_on) && n[1].nil? ? l.copy_with(note_on: {n[0], back, n[2]}) : l }
    end
  end
end
