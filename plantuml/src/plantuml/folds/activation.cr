# Area 04 (formal-spec/04-lifelines-and-activation.md): the activation
# fold and the depth fold, as pure functions over the element stream.
#
# The fold is the renderer's first pass and the parser's last: the
# parser asks it only for its refusal (`Parser#refuse_activation_errors`),
# and a layout asks it which message every `return` answers, where each
# life event attaches, and from that, every activation bar.

module PlantUML
  module ActivationFold
    # Where a life event attaches (fold steps 3, 4 and 6).
    enum Attachment
      # Raised before any anchor: the bar starts at the top of the
      # lifeline (T9, T43).
      Initial
      # On the anchor message (or `return` reply) `Event#attached_to` names.
      Anchored
      # Its anchor is a group `end` or a divider, or does not involve
      # its participant [87fe16c]: it stays at its own place in the
      # stream and attaches to nothing.
      Detached
    end

    # One life event, as LIFE(p, type, colour) raised it.
    record Event,
      action : Lifeline::Action,
      participant : String,
      color : String?,
      # The 0-based element index of what raised it: a `Lifeline`, a
      # `BareDeactivate`, or the `Message` or `Return` that carried it.
      raised : Int32,
      attachment : Attachment,
      # The 0-based element index of the `Message` or `Return` it is
      # attached to; nil unless `attachment` is `Anchored`.
      attached_to : Int32?

    # The start of the `Unsupported#detail` the parser gives the fold's
    # refusal (`Parser#refuse_activation_errors`), followed by the
    # oracle's message. A layout step tells the fold's refusal from any
    # other `Unsupported` naming the same construct by it.
    REFUSAL_DETAIL = "the reference implementation refuses the diagram here: "

    # The diagram's first error, where the oracle refuses the whole
    # picture: the 0-based index of the element at fault, the construct
    # it names and the oracle's message (*What is refused*).
    record Refusal, index : Int32, construct : String, message : String

    # One activation bar of one participant (*The depth fold*, step 3).
    # `from` and `to` are 0-based element indices of the `Message` or
    # `Return` the opening and closing events attach to, or of the
    # detached event's own line; nil for an initial bar's `from` and an
    # unclosed bar's `to`. `opening` and `closing` are the events
    # themselves: a layout needs an initial bar's raising line and which
    # action closed a bar (plan 318 slice 3, T64 and T50).
    record Bar, participant : String, from : Int32?, to : Int32?,
      from_detached : Bool, to_detached : Bool, level : Int32,
      opening : Event, closing : Event?

    # What the fold produced, up to its refusal if it refused.
    class Result
      getter events : Array(Event)
      # `return` element index => the element index of the `Message` or
      # `Return` it answers.
      getter answers : Hash(Int32, Int32)
      # Creating message's element index => the participant it creates.
      # A found or lost message is never in it: it moves no head.
      getter creations : Hash(Int32, String)
      # The found or lost messages that took a create. Their head stays at
      # the top. A note on one at the left edge, which is always drawn on
      # the right, is placed as on a creating message
      # (`CommunicationTileNoteRight.isCreate` asks the message); a note at
      # the right edge is drawn on the left and does not move.
      getter exo_creations : Set(Int32)
      getter refusal : Refusal?

      def initialize(@events, @answers, @creations, @exo_creations, @refusal)
      end

      # The number of bars of `participant` the arrow of the element at
      # `index` meets (*The depth fold*, step 2): the level after every
      # event raised before it, plus the ACTIVATEs attached to it. The
      # DEACTIVATEs and DESTROYs it carries are not subtracted.
      def depth(participant : String, index : Int32) : Int32
        level = 0
        events.each do |e|
          next unless e.participant == participant && e.raised < index
          level = ActivationFold.step_level(level, e.action)
        end
        level + events.count { |e|
          e.participant == participant && e.attached_to == index && e.action.activate?
        }
      end

      # Every bar of `participant`, in the order their ACTIVATEs were
      # raised: each ACTIVATE paired with the next unpaired DEACTIVATE or
      # DESTROY of the same participant, innermost first. A closing event
      # with nothing open closes nothing (T4).
      def bars(participant : String) : Array(Bar)
        open = [] of {Event, Int32}
        done = [] of {Int32, Bar}
        order = 0
        events.each do |e|
          next unless e.participant == participant
          case e.action
          when .activate?
            open << {e, order}
            order += 1
          when .deactivate?, .destroy?
            if top = open.pop?
              done << {top[1], bar(top[0], e, open.size + 1)}
            end
          end
        end
        open.each_with_index { |(e, i), k| done << {i, bar(e, nil, k + 1)} }
        done.sort_by(&.[0]).map(&.[1])
      end

      private def bar(opening : Event, closing : Event?, level : Int32) : Bar
        Bar.new(opening.participant, place(opening), closing.try { |c| place(c) },
          opening.attachment.detached?, !!closing.try(&.attachment.detached?), level,
          opening, closing)
      end

      private def place(e : Event) : Int32?
        case e.attachment
        in .initial?  then nil
        in .anchored? then e.attached_to
        in .detached? then e.raised
        end
      end
    end

    # A level after one event (*The depth fold*, step 1).
    def self.step_level(level : Int32, action : Lifeline::Action) : Int32
      case action
      when .activate?              then level + 1
      when .deactivate?, .destroy? then {0, level - 1}.max
      else                              level
      end
    end

    # Run the activation fold over `elements` in source order. It stops
    # at the first refusal, as the oracle does: the state after an error
    # means nothing. Elements it has no rule for, `Unsupported` included,
    # change nothing.
    def self.fold(elements : Array(Element)) : Result
      State.new.run(elements)
    end

    # A message, a return's reply, a group `end` or a `==` divider: the
    # things a life event can attach to (the fold's *anchors*).
    private class ActivationAnchor
      enum Kind
        Arrow
        Exo
        End
        Divider
      end

      getter kind : Kind
      getter index : Int32
      getter sender : String?
      getter receiver : String?
      getter events = [] of {Lifeline::Action, String}

      def initialize(@kind, @index, @sender = nil, @receiver = nil)
      end

      def message? : Bool
        kind.arrow? || kind.exo?
      end

      def involves?(p : String) : Bool
        message? && (sender == p || receiver == p)
      end

      def reply(index : Int32) : ActivationAnchor
        ActivationAnchor.new(kind, index, receiver, sender)
      end

      # Sender and receiver, which are not `from` and `to`: for a
      # left-pointing arrow the sender is the right-hand name. A found or
      # lost message's sender and receiver are both its one participant.
      def self.of(m : Message, index : Int32) : ActivationAnchor
        edges = {"[", "]"}
        if edges.includes?(m.from) || edges.includes?(m.to)
          p = edges.includes?(m.from) ? m.to : m.from
          return new(Kind::Exo, index, p, p)
        end
        new(Kind::Arrow, index, m.sender, m.receiver)
      end
    end

    private class Refused < Exception
      getter construct : String

      def initialize(@construct, message)
        super(message)
      end
    end

    # The fold's state (*The activation fold*, **State**).
    private class State
      @stack = [] of ActivationAnchor
      @last : ActivationAnchor? = nil
      @delay = false
      @pending : String? = nil
      @auto = false
      @initial = Hash(String, Int32).new(0)
      @events = [] of Event
      @answers = {} of Int32 => Int32
      @creations = {} of Int32 => String
      @exo_creations = Set(Int32).new
      @index = 0

      def run(elements : Array(Element)) : Result
        refusal = nil
        elements.each_with_index do |el, index|
          @index = index
          begin
            case el
            when Message        then message(el, ActivationAnchor.of(el, index))
            when Return         then self.return(el)
            when Lifeline       then life(el.target, el.action, el.color, el.action.to_s.downcase, true)
            when BareDeactivate then bare_deactivate
            when Autoactivate   then @auto = el.on?
            when GroupEnd       then @last = ActivationAnchor.new(ActivationAnchor::Kind::End, index)
            when Divider        then @last = ActivationAnchor.new(ActivationAnchor::Kind::Divider, index)
            when Spacer         then @delay = true if el.kind.delay?
            end
          rescue e : Refused
            refusal = Refusal.new(index, e.construct, e.message.not_nil!)
            break
          end
        end
        Result.new(@events, @answers, @creations, @exo_creations, refusal)
      end

      # LIFE(p, action). `from_line` is true for a lifeline command
      # (G1, G4, G5) and false for an event a message or a return raised.
      private def life(p : String, action : Lifeline::Action, color : String?,
                       construct : String, from_line : Bool) : Nil
        # `**` straight after `...` is accepted; `create C` is not (probed
        # under 1.2026.3).
        if @delay && (from_line || !action.create?)
          raise Refused.new(construct, "You cannot Activate/Deactivate just after a ...")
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
            raise Refused.new(construct, "You cannot deactivate here")
          end
          @events << Event.new(action, p, color, @index, Attachment::Initial, nil)
          return
        end
        # Detached [87fe16c]: touches no stack, attaches to nothing.
        unless anchor.involves?(p)
          @events << Event.new(action, p, color, @index, Attachment::Detached, nil)
          return
        end
        if action.activate?
          @stack << anchor
        elsif action.deactivate?
          @stack.pop?
        end
        # The check is on a lifeline command only: `A -> A --++` is
        # accepted (probed under 1.2026.3).
        if from_line && action.activate? &&
           anchor.events.any? { |(a, q)| q == p && (a.deactivate? || a.destroy?) }
          raise Refused.new(construct, "Activate/Deactivate already done on #{p}")
        end
        anchor.events << {action, p}
        @events << Event.new(action, p, color, @index, Attachment::Anchored, anchor.index)
      end

      # MESSAGE steps 2 and 3, for a message or a return's reply.
      private def arrive(anchor : ActivationAnchor) : Nil
        @last = anchor
        @delay = false
        if want = @pending
          @pending = nil
          ok = anchor.receiver == want && (anchor.kind.exo? || anchor.sender != want)
          unless ok
            raise Refused.new("create", %(After create command, you have to send a message to "#{want}"))
          end
          # A found or lost message takes the create and moves no head: its
          # participant's head stays at the top, as if no create were
          # written. 1.2026.8 attaches the event, but only a message
          # between two participants moves the head
          # (`CommunicationTile.java:94`; `CommunicationExoTile` has no
          # `goCreate`; T192 t192a-t192d).
          if anchor.kind.exo?
            @exo_creations << anchor.index
          else
            @creations[anchor.index] = want
          end
        end
      end

      private def message(el : Message, anchor : ActivationAnchor) : Nil
        receiver = anchor.receiver.not_nil!
        sender = anchor.sender.not_nil!
        life(receiver, Lifeline::Action::Create, nil, "create", false) if el.creates?
        arrive(anchor)
        if el.activates? || el.deactivates? || el.creates? || el.destroys?
          # `--++` closes the sender's bar before opening the receiver's;
          # `++--` and a lone token open first (S4, T27). The order
          # matters to no refusal, because the already-done check is for
          # lifeline commands only.
          if el.activation.try(&.starts_with?("--"))
            life(sender, Lifeline::Action::Deactivate, nil, "--", false) if el.deactivates?
            life(receiver, Lifeline::Action::Activate, el.life_color, "++", false) if el.activates?
          else
            life(receiver, Lifeline::Action::Activate, el.life_color, "++", false) if el.activates?
            life(sender, Lifeline::Action::Deactivate, nil, "--", false) if el.deactivates?
          end
          life(receiver, Lifeline::Action::Destroy, nil, "!!", false) if el.destroys?
        elsif @auto && ActivationFold.autoactivates?(el)
          if el.arrow.style.dotted?
            life(sender, Lifeline::Action::Deactivate, nil, "autoactivate", false)
          else
            life(receiver, Lifeline::Action::Activate, el.life_color, "autoactivate", false)
          end
        end
      end

      # RETURN(r): the top of the stack, read without popping it; with
      # the stack empty, the previous anchor if it is an arrow message,
      # and no bar closes.
      private def return(el : Return) : Nil
        if answered = @stack.last?
          close = true
        else
          answered = @last
          unless answered && answered.kind.arrow?
            raise Refused.new("return", "Nowhere to return to.")
          end
          close = false
        end
        @answers[@index] = answered.index
        arrive(answered.reply(@index))
        life(answered.receiver.not_nil!, Lifeline::Action::Deactivate, nil, "return", false) if close
      end

      private def bare_deactivate : Nil
        top = @stack.last?
        raise Refused.new("deactivate", "Nothing to deactivate.") unless top
        life(top.receiver.not_nil!, Lifeline::Action::Deactivate, nil, "deactivate", true)
      end
    end

    # `autoactivate` acts on a normal or an async head, not on `x` or `o`
    # (T41).
    def self.autoactivates?(m : Message) : Bool
      head = m.arrow.direction.right_to_left? ? m.arrow.left_head : m.arrow.right_head
      !(head.cross? || head.circle? || head.none?)
    end
  end
end
