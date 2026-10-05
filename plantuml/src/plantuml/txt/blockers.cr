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
        found << "hide footbox" unless d.footbox?
        UnlinkedFold.columns(d).each do |p|
          found << "#{p.kind.to_s.downcase} head" unless p.kind.participant?
          found << "box" if p.enclosure
          found << "stereotype" if p.stereotype
          text_blockers(p.name, found)
        end
        d.elements.each do |el|
          case el
          when ParticipantDecl
          when Message then message_blockers(el, found)
          when Note    then note_blockers(d, el, found)
          else              found << el.class.name.sub("PlantUML::", "")
          end
        end
        found.uniq
      end

      private def self.message_blockers(m : Message, found : Array(String)) : Nil
        found << "message to or from the diagram's edge" if m.from.in?("[", "]") || m.to.in?("[", "]")
        found << "activation, creation or destruction on a message" if m.activates? || m.deactivates? || m.creates? || m.destroys?
        found << "& parallel message" if m.parallel?
        found << "multicast message" unless m.multicast.empty?
        m.label.try { |l| text_blockers(l, found) }
        # Nothing of the arrow itself is a blocker. `ComponentTextArrow`
        # and `ComponentTextSelfArrow` read only its direction, whether
        # it is dotted and whether it is hidden: a cross, a thin or half
        # head, a circle, a colour or a slant all draw as `>` and `<`.
      end

      # 11c draws a note on its own row: `note left of`, `right of`,
      # `over` one or two participants, and `across`, in all three
      # outlines. A note attached to the message before it is drawn by
      # `ArrowAndNoteBox` instead, a different layout, and is not yet.
      private def self.note_blockers(d : Diagram, n : Note, found : Array(String)) : Nil
        case n.position
        when .left?, .right? then found << "note on a message"
        when .top?, .bottom? then found << "note top or bottom"
        end
        found << "note drawn beside the note before it" if n.merged?
        found << "note over more than two participants" if n.participants.size > 2
        columns = UnlinkedFold.columns(d).map(&.id)
        found << "note on a hidden participant" unless n.participants.all? { |p| columns.includes?(p) }
        # 1.2026.3 draws an empty one-line note, and a block note with one
        # blank line, as a box, and a block note with no body lines as
        # nothing at all (05 T96, D21). The parse gives all three the text
        # `""`, so which one this is cannot be read off the note.
        found << "a note with empty text (05 D21: the parse does not say whether it had body lines)" if n.text.empty?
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
