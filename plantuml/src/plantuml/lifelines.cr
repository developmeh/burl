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
      \A(?:(?:activate|deactivate|destroy|create)\s
      | deactivate\s*\z
      | &?\s*return\b
      | autoactivate\b
      | [\p{L}\p{N}_.@]+\s*(?:\+\+|--)\s*(?:\#\w+)?\z)
    /ix

    # G2: a bare name has no hyphen; a quoted one loses its quotes.
    LIFELINE_WHO = /[\p{L}\p{N}_.@]+|"[^"]+"/
    # G1.
    LIFELINE_CMD = /
      \A(?<word>activate|deactivate|destroy|create)\s+
      (?<who>#{LIFELINE_WHO})\s*(?<back>\#\w+)?(?:\s+(?<line>\#\w+))?\z
    /ix
    # G4.
    LIFELINE_SHORT = /\A(?<who>[\p{L}\p{N}_.@]+)\s*(?<act>\+\+|--)\s*(?<back>\#\w+)?\z/
    # G6. The colour needs a space after it, so `return #red` is the
    # label `#red`.
    LIFELINE_RETURN = /\A(?<par>&\s*)?return\s*(?:(?<color>\#\w+)\s+)?(?<label>.*)\z/i

    private def lifeline_line(text, raw, number)
      if m = LIFELINE_CMD.match(text)
        lifeline(m, raw, number)
      elsif /\Acreate\s/i.match(text)
        create_declaration(text, raw, number)
      elsif /\Adeactivate\s*\z/i.match(text)
        @elements << BareDeactivate.new(number, raw)
      elsif m = LIFELINE_RETURN.match(text)
        @elements << Return.new(number, raw, m["label"].strip.presence,
          m["color"]?, !m["par"]?.nil?)
      elsif m = /\Aautoactivate\s+(on|off)\z/i.match(text)
        @elements << Autoactivate.new(number, raw, m[1].downcase == "on")
      elsif m = LIFELINE_SHORT.match(text)
        action = m["act"] == "++" ? Lifeline::Action::Activate : Lifeline::Action::Deactivate
        touch(m["who"], number)
        @elements << Lifeline.new(number, raw, action, m["who"], m["back"]?)
      else
        unsupported(number, raw, text.split(/\s+/).first.downcase,
          Unsupported::Reason::OutOfScope,
          "a syntax error in the reference implementation: a lifeline " \
          "target is one unquoted name without a hyphen, or a quoted one, " \
          "then at most two #colours")
      end
    end

    private def lifeline(m : Regex::MatchData, raw, number)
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
      rest = text.sub(/\Acreate\s+/i, "")
      if m = /\Acreate(\s+)(#{PARTICIPANT_KEYWORDS.keys.join("|")})\s+(.+)\z/i.match(text)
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

    # A message, a return's reply, a group `end` or a `==` divider: the
    # things a life event can attach to (the fold's *anchors*).
    private class Anchor
      enum Kind
        Arrow
        Exo
        End
        Divider
      end

      getter kind : Kind
      getter sender : String?
      getter receiver : String?
      getter events = [] of {Lifeline::Action, String}

      def initialize(@kind, @sender = nil, @receiver = nil)
      end

      def message? : Bool
        kind.arrow? || kind.exo?
      end

      def involves?(p : String) : Bool
        message? && (sender == p || receiver == p)
      end

      def reply : Anchor
        Anchor.new(kind, receiver, sender)
      end
    end

    private class Refusal < Exception
      getter construct : String

      def initialize(@construct, message)
        super(message)
      end
    end

    # The state of the activation fold, as far as its refusals need it
    # (formal-spec 04, *The activation fold*).
    private class ActivationCheck
      @stack = [] of Anchor
      @last : Anchor? = nil
      @delay = false
      @pending : String? = nil
      @auto = false
      @initial = Hash(String, Int32).new(0)

      # LIFE(p, action). `from_line` is true for a lifeline command
      # (G1, G4, G5) and false for an event a message or a return raised.
      def life(p : String, action : Lifeline::Action, construct : String, from_line : Bool) : Nil
        # `**` straight after `...` is accepted; `create C` is not (probed
        # under 1.2026.3).
        if @delay && (from_line || !action.create?)
          raise Refusal.new(construct, "You cannot Activate/Deactivate just after a ...")
        end
        if action.create?
          @pending = p
          return
        end
        anchor = @last
        if anchor.nil?
          if action.activate?
            @initial[p] += 1
          elsif @initial[p] == 0
            raise Refusal.new(construct, "You cannot deactivate here")
          end
          return
        end
        # Detached [87fe16c]: touches no stack, attaches to nothing.
        return unless anchor.involves?(p)
        if action.activate?
          @stack << anchor
        elsif action.deactivate?
          @stack.pop?
        end
        # The check is on a lifeline command only: `A -> A --++` is
        # accepted (probed under 1.2026.3).
        if from_line && action.activate? &&
           anchor.events.any? { |(a, q)| q == p && (a.deactivate? || a.destroy?) }
          raise Refusal.new(construct, "Activate/Deactivate already done on #{p}")
        end
        anchor.events << {action, p}
      end

      # MESSAGE steps 2 and 3, for a message or a return's reply.
      def arrive(anchor : Anchor) : Nil
        @last = anchor
        @delay = false
        if want = @pending
          @pending = nil
          ok = anchor.receiver == want && (anchor.kind.exo? || anchor.sender != want)
          unless ok
            raise Refusal.new("create", %(After create command, you have to send a message to "#{want}"))
          end
        end
      end

      def message(el : Message, anchor : Anchor) : Nil
        receiver = anchor.receiver.not_nil!
        sender = anchor.sender.not_nil!
        life(receiver, Lifeline::Action::Create, "create", false) if el.creates?
        arrive(anchor)
        if el.activates? || el.deactivates? || el.creates? || el.destroys?
          # `++--` and `--++` are not told apart by `Message`; the order
          # matters to no refusal, because the check above is for
          # lifeline commands only.
          life(receiver, Lifeline::Action::Activate, "++", false) if el.activates?
          life(sender, Lifeline::Action::Deactivate, "--", false) if el.deactivates?
          life(receiver, Lifeline::Action::Destroy, "!!", false) if el.destroys?
        elsif @auto && Parser.autoactivates?(el)
          if el.arrow.style.dotted?
            life(sender, Lifeline::Action::Deactivate, "autoactivate", false)
          else
            life(receiver, Lifeline::Action::Activate, "autoactivate", false)
          end
        end
      end

      def return(el : Return) : Nil
        if answered = @stack.last?
          close = true
        else
          answered = @last
          unless answered && answered.kind.arrow?
            raise Refusal.new("return", "Nowhere to return to.")
          end
          close = false
        end
        arrive(answered.reply)
        life(answered.receiver.not_nil!, Lifeline::Action::Deactivate, "return", false) if close
      end

      def bare_deactivate : Nil
        top = @stack.last?
        raise Refusal.new("deactivate", "Nothing to deactivate.") unless top
        life(top.receiver.not_nil!, Lifeline::Action::Deactivate, "deactivate", true)
      end

      def auto=(@auto : Bool)
      end

      def last=(@last : Anchor?)
      end

      def delay! : Nil
        @delay = true
      end
    end

    # The activation fold's refusals (formal-spec 04, *What is refused*),
    # and nothing else of it: which message a `return` answers and where
    # each bar starts and ends are the renderer's.
    #
    # One pass over the elements in source order, written against
    # plantuml 87fe16c (a life event whose anchor does not involve its
    # participant is detached, fold step 4). The oracle refuses the
    # whole diagram at its first error, and the state after that error
    # means nothing, so the pass stops at the first refusal: that
    # element becomes an `Unsupported` naming the construct, on its own
    # line, with the oracle's message.
    private def refuse_activation_errors : Nil
      check = ActivationCheck.new
      @elements.each_with_index do |el, index|
        begin
          case el
          when Message        then check.message(el, message_anchor(el))
          when Return         then check.return(el)
          when Lifeline       then check.life(el.target, el.action, el.action.to_s.downcase, true)
          when BareDeactivate then check.bare_deactivate
          when Autoactivate   then check.auto = el.on?
          when GroupEnd       then check.last = Anchor.new(Anchor::Kind::End)
          when Divider        then check.last = Anchor.new(Anchor::Kind::Divider)
          when Spacer         then check.delay! if el.kind.delay?
          end
        rescue e : Refusal
          @elements[index] = Unsupported.new(el.line_number, el.source, e.construct,
            Unsupported::Reason::OutOfScope,
            "the reference implementation refuses the diagram here: #{e.message}")
          return
        end
      end
    end

    # Sender and receiver, which are not `from` and `to`: for a
    # left-pointing arrow the sender is the right-hand name. A found or
    # lost message's sender and receiver are both its one participant.
    private def message_anchor(m : Message) : Anchor
      edges = {"[", "]"}
      if edges.includes?(m.from) || edges.includes?(m.to)
        p = edges.includes?(m.from) ? m.to : m.from
        return Anchor.new(Anchor::Kind::Exo, p, p)
      end
      if m.arrow.direction.right_to_left?
        Anchor.new(Anchor::Kind::Arrow, m.to, m.from)
      else
        Anchor.new(Anchor::Kind::Arrow, m.from, m.to)
      end
    end

    # `autoactivate` acts on a normal or an async head, not on `x` or `o`
    # (T41).
    protected def self.autoactivates?(m : Message) : Bool
      head = m.arrow.direction.right_to_left? ? m.arrow.left_head : m.arrow.right_head
      !(head.cross? || head.circle? || head.none?)
    end
  end
end
