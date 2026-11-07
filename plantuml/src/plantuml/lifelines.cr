# Area 04 (formal-spec/04-lifelines-and-activation.md): activation,
# destruction and `return`.

module PlantUML
  # `activate A`, `deactivate A`, `destroy A`, `create A`, and the
  # standalone shorthands `A++` / `A--` (which mean `activate A` and
  # `deactivate A`).
  class Lifeline < Element
    enum Action
      Activate
      Deactivate
      Destroy
      Create
    end

    getter action : Action
    getter target : String
    # The first `#colour`: the activation bar's background. Kept
    # verbatim, not acted on.
    getter color : String?
    # The second `#colour` of `activate B #back #line`: the bar's border.
    getter line_color : String?
    # For `create participant C` (and `create actor "Long" as C`, and
    # every other declaration form): the participant the line declared.
    # `nil` for `create C`, which names C without declaring it.
    getter declaration : Participant?

    def initialize(@line_number, @source, @action, @target, @color = nil,
                   @line_color = nil, @declaration = nil)
    end
  end

  # `return`, the shorthand for a dotted reply that also deactivates.
  # It names no participant: which message it answers is the activation
  # fold's question (the spec's RETURN steps), not the parser's.
  class Return < Element
    getter label : String?
    # `return #red failed`: the reply arrow's colour, kept verbatim.
    getter color : String?
    # `& return`: drawn parallel to the previous message.
    getter? parallel : Bool

    def initialize(@line_number, @source, @label, @color = nil, @parallel = false)
    end
  end

  # A bare `deactivate`, naming no participant. It deactivates the
  # receiver of the message on top of the return stack.
  class BareDeactivate < Element
  end

  # `autoactivate on` / `autoactivate off`, a mode switch that draws
  # nothing.
  class Autoactivate < Element
    getter? on : Bool

    def initialize(@line_number, @source, @on)
    end
  end

  # :nodoc:
  class Parser
    # Every line this area reads, by its first token. Anything matching
    # this and none of the rules below is refused here, as the oracle's
    # syntax error, rather than falling through to another area.
    LIFELINE_LINE = /
      \A(?:(?:activate|deactivate|destroy|create)[ \t\n\x0B\f\r\x{00A0}]
      | deactivate[ \t\n\x0B\f\r\x{00A0}]*\z
      | &?[ \t\n\x0B\f\r\x{00A0}]*return\b
      | autoactivate\b
      | [\p{L}\p{N}_.@]+[ \t\n\x0B\f\r\x{00A0}]*(?:\+\+|--)[ \t\n\x0B\f\r\x{00A0}]*(?:\#\w+)?\z)
    /ix

    # G2: a bare name has no hyphen; a quoted one loses its quotes.
    LIFELINE_WHO = /[\p{L}\p{N}_.@]+|"[^"]+"/
    # G1.
    LIFELINE_CMD = /
      \A(?<word>activate|deactivate|destroy|create)[ \t\n\x0B\f\r\x{00A0}]+
      (?<who>#{LIFELINE_WHO})[ \t\n\x0B\f\r\x{00A0}]*(?<back>\#\w+)?(?:[ \t\n\x0B\f\r\x{00A0}]+(?<line>\#\w+))?\z
    /ix
    # G4.
    LIFELINE_SHORT = /\A(?<who>[\p{L}\p{N}_.@]+)[ \t\n\x0B\f\r\x{00A0}]*(?<act>\+\+|--)[ \t\n\x0B\f\r\x{00A0}]*(?<back>\#\w+)?\z/
    # G6. The colour needs a space after it, so `return #red` is the
    # label `#red`.
    LIFELINE_RETURN = /\A(?<par>&#{JAVA_WS}*)?return#{JAVA_WS}*(?:(?<color>\#\w+)#{JAVA_WS}+)?(?<label>.*)\z/i

    private def lifeline_line(text, raw, number)
      if m = LIFELINE_CMD.match(text)
        lifeline(m, raw, number)
      elsif m = LIFELINE_SHORT.match(text)
        # `CommandActivate2` comes before `CommandReturn` and
        # `CommandAutoactivate`, so `return --` deactivates a participant
        # named `return` in both versions (measured 2026-10-11).
        return if no_such_colour?([m["back"]?], raw, number)
        action = m["act"] == "++" ? Lifeline::Action::Activate : Lifeline::Action::Deactivate
        touch(m["who"], number)
        @elements << Lifeline.new(number, raw, action, m["who"], m["back"]?)
      elsif /\Acreate[ \t\n\x0B\f\r\x{00A0}]/i.match(text)
        create_declaration(text, raw, number)
      elsif /\Adeactivate[ \t\n\x0B\f\r\x{00A0}]*\z/i.match(text)
        @elements << BareDeactivate.new(number, raw)
      elsif m = LIFELINE_RETURN.match(text)
        return if java_line_break?(raw, number, "a return")
        return if no_such_colour?([m["color"]?], raw, number)
        @elements << Return.new(number, raw, nonempty(text_trim(m["label"])),
          m["color"]?, !m["par"]?.nil?)
      elsif m = /\Aautoactivate[ \t\n\x0B\f\r\x{00A0}]+(on|off)\z/i.match(text)
        @elements << Autoactivate.new(number, raw, m[1].downcase == "on")
      else
        unsupported(number, raw, text.split(/[ \t\n\x0B\f\r\x{00A0}]+/).first.downcase,
          Unsupported::Reason::OutOfScope,
          "a syntax error in the reference implementation: a lifeline " \
          "target is one unquoted name without a hyphen, or a quoted one, " \
          "then at most two #colours")
      end
    end

    private def lifeline(m : Regex::MatchData, raw, number)
      return if no_such_colour?([m["back"]?, m["line"]?], raw, number)
      action = case m["word"].downcase
               when "activate"   then Lifeline::Action::Activate
               when "deactivate" then Lifeline::Action::Deactivate
               when "destroy"    then Lifeline::Action::Destroy
               else                   Lifeline::Action::Create
               end
      target = unquote(m["who"])
      touch(target, number)
      @elements << Lifeline.new(number, raw, action, target, m["back"]?, m["line"]?)
    end

    # G10: `create` followed by anything G1 does not accept is a
    # participant declaration that also raises a CREATE --
    # `create participant C`, `create actor "Long" as C`, and a bare
    # `create "Long" as C` or `create C <<S>>`, which declare a
    # `participant`. The separator before a kind is one character:
    # `create  actor C` is a syntax error (probed under 1.2026.3).
    #
    # On a participant that already exists this path is a
    # re-declaration and creates nothing (02-participants.md, D12;
    # its transcript 64), so the line stays a `ParticipantDecl`.
    private def create_declaration(text, raw, number)
      word = "participant"
      rest = text.sub(/\Acreate[ \t\n\x0B\f\r\x{00A0}]+/i, "")
      if m = /\Acreate([ \t\n\x0B\f\r\x{00A0}]+)(#{PARTICIPANT_KEYWORDS.keys.join("|")})[ \t\n\x0B\f\r\x{00A0}]+(.+)\z/i.match(text)
        if m[1].size != 1
          unsupported(number, raw, "create", Unsupported::Reason::OutOfScope,
            "a syntax error in the reference implementation: `create` and " \
            "the participant kind are separated by one space")
          return
        end
        word = m[2].downcase
        rest = m[3].strip
      end
      before = @participants.size
      participant_decl(word, rest, raw, number)
      decl = @elements.last?.as?(ParticipantDecl)
      return unless decl && decl.line_number == number
      return if @participants.size == before
      @elements.pop
      p = decl.participant
      @elements << Lifeline.new(number, raw, Lifeline::Action::Create, p.id,
        p.color, declaration: p)
    end

    # The activation fold's refusals (formal-spec 04, *What is refused*),
    # and nothing else of it: the fold itself is `ActivationFold`, which a
    # layout also reads for answers, attachments and bars. The oracle
    # refuses the whole diagram at its first error, and the fold stops
    # there: that element becomes an `Unsupported` naming the construct,
    # on its own line, with the oracle's message.
    private def refuse_activation_errors : Nil
      refusal = ActivationFold.fold(@elements).refusal
      return unless refusal
      el = @elements[refusal.index]
      @elements[refusal.index] = Unsupported.new(el.line_number, el.source, refusal.construct,
        Unsupported::Reason::OutOfScope,
        "#{ActivationFold::REFUSAL_DETAIL}#{refusal.message}")
    end
  end
end
