module PlantUML
  module Txt
    class Classic
      # The constructs the text art draws so far; anything else is `NotDrawn`,
      # naming the first construct `blockers` finds.
      def self.check(d : Diagram) : Nil
        if first = blockers(d).first?
          raise NotDrawn.new(first)
        end
      end

      # Every construct in `d` the text art does not draw yet, once each,
      # in the order the diagram meets them.
      def self.blockers(d : Diagram) : Array(String)
        found = [] of String
        found << "a refused diagram" unless d.renderable?
        found << "title, header, footer, caption or legend" if d.title || d.header || d.footer || d.caption || d.legend
        found << "skinparam" unless d.skinparams.empty?
        UnlinkedFold.columns(d).each do |p|
          found << "#{p.kind.to_s.downcase} head" unless p.kind.participant?
          found << "box" if p.enclosure
          # Only a plain `<<text>>` is drawn yet. A spot (`<< (C,#ADD1B2) Svc >>`
          # draws `C << Svc >>`, 02 T13), several stereotypes (`<<A>> <<B>>`
          # draw `<<A>><<B>>`, T14) and spaces at the edges are not.
          found << "stereotype with a spot, spaces or several parts" unless plain_stereotype?(p.stereotype)
          text_blockers(p.name, found)
        end
        anchors = GroupFold.group_fold(d.elements).note_anchor
        last_edge = false
        pending = nil.as(String?)
        d.elements.each_with_index do |el, i|
          case el
          when ParticipantDecl
          when Lifeline
            pending = el.target if el.action.create?
            found << "activation on a hidden participant" unless UnlinkedFold.columns(d).any?(&.id.==(el.target))
            # `activate` after a message to or from the edge is tied to it.
            found << "activation tied to a message to or from the edge" if last_edge
          when Message
            last_edge = edge?(el)
            if (el.creates? || (pending && el.receiver == pending)) && edge?(el)
              found << "creation on a message to or from the edge"
            end
            pending = nil
            message_blockers(el, found)
          when Ref
            columns = UnlinkedFold.columns(d).map(&.id)
            found << "ref over a hidden participant" unless el.participants.all? { |p| columns.includes?(p) }
            text_blockers(el.text, found)
          when Spacer
            el.text.try { |t| text_blockers(t, found) }
          when Divider
            text_blockers(el.text, found)
          when Newpage
          when GroupStart
            found << "a parallel group (&)" if el.parallel?
            # `par2` lays its branches side by side on parallel frontiers, with
            # no frame: a different layout, not drawn yet.
            found << "par2" if el.kind.par2?
            el.label.try { |t| text_blockers(t, found) }
          when Return
            # A reply message (`CommandReturn`); `return #red` colours an
            # arrow the text art draws in no colour.
            last_edge = false
            found << "& parallel message" if el.parallel?
            el.label.try { |t| text_blockers(t, found) }
          when GroupElse
          when GroupEnd
            last_edge = false
          when Pragma
            # 1.2026.3 draws text art with the classic engine whatever
            # `!pragma teoz` says: the output is the same with it or without.
            found << "pragma #{el.name}" unless el.name.downcase.gsub(/[^a-z]/, "") == "teoz"
          when Note then note_blockers(d, el, anchors[i]?.try { |a| d.elements[a] }, found)
          else           found << el.class.name.sub("PlantUML::", "")
          end
        end
        found.uniq
      end

      private def self.plain_stereotype?(s : String?) : Bool
        s.nil? || (s == s.strip && !s.includes?("(") && !s.includes?("<<") && !s.includes?(">>"))
      end

      private def self.edge?(m : Message) : Bool
        m.sender.in?("[", "]") || m.receiver.in?("[", "]")
      end

      private def self.message_blockers(m : Message, found : Array(String)) : Nil
        found << "activation on a message to or from the edge" if edge?(m) && m.activation
        found << "& parallel message" if m.parallel?
        # A multicast (`A -> B & C`) draws as its one message: the classic
        # engine never reads `getMulticast`, and the parse has already
        # declared the participants it names.
        m.label.try { |l| text_blockers(l, found) }
        # Nothing of the arrow itself is a blocker. `ComponentTextArrow`
        # and `ComponentTextSelfArrow` read only its direction, whether
        # it is dotted and whether it is hidden: a cross, a thin or half
        # head, a circle, a colour or a slant all draw as `>` and `<`.
      end

      # A note on its own row (`note left of`, `right of`, `over` one or
      # two participants, `across`) is a `NoteBox`. A `note left` or
      # `note right` is drawn with the message it is anchored to
      # (`ArrowAndNoteBox`), on that message's row; one anchored to
      # nothing is not drawn (05 D21). A `return` is a message; a `ref`
      # draws its notes itself (`GraphicalReference`).
      private def self.note_blockers(d : Diagram, n : Note, anchor : Element?, found : Array(String)) : Nil
        case n.position
        when .left?, .right?
          # On a message, a return or a ref it is drawn; on a group's `end`
          # (`GroupingLeaf.addNote`) it is kept and never drawn. An `else`
          # anchor is refused by the parse (D32).
          found << "note on a group's else" if anchor.is_a?(GroupElse)
          found << "note on a message to or from the edge" if anchor.is_a?(Message) && (anchor.sender.in?("[", "]") || anchor.receiver.in?("[", "]"))
        when .top?, .bottom? then found << "note top or bottom"
        end
        found << "note drawn beside the note before it" if n.merged?
        found << "note over more than two participants" if n.participants.size > 2
        columns = UnlinkedFold.columns(d).map(&.id)
        found << "note on a hidden participant" unless n.participants.all? { |p| columns.includes?(p) }
        text_blockers(n.text, found)
      end

      # Text the preprocessor would have rewritten: a builtin call such as
      # `%upper("hi")` (09 T132) or `%autonumber%`. The shard has no
      # preprocessor, so the text art refuses it rather than print it raw.
      private def self.text_blockers(text : String, found : Array(String)) : Nil
        if m = text.match(/%[A-Za-z_]\w*(?:\s*\(|%)/)
          found << "preprocessor call #{m[0]}"
        end
      end
    end
  end
end
