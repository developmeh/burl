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

      # Builtins whose answer depends on the PlantUML version (see below).
      VERSIONED_BUILTINS = {"%version", "%newline", "%n", "%breakline"}

      # Every construct in `d` the text art does not draw yet, once each,
      # in the order the diagram meets them.
      def self.blockers(d : Diagram) : Array(String)
        found = [] of String
        found << "a refused diagram" unless d.renderable?
        found << "title, header, footer, caption or legend" if d.title || d.header || d.footer || d.caption || d.legend
        found << "skinparam" unless d.skinparams.empty?
        # 1.2026.3's text art rejects a one-line `<style>` (07 T85, T86), and
        # draws a multi-line one as if it were not there (measured 2026-11-18,
        # plan 1354 S12c); the picture draws both.
        found << "a one-line <style>, which 1.2026.3's text art rejects" unless d.style_one_line.empty?
        # The expansion answered these as 1.2026.8 does, and text art's
        # oracle is 1.2026.3: `%version` names the other version, and the
        # line-break builtins break lines another way. Refused until the
        # expander answers for the engine it expands for (318 backlog).
        VERSIONED_BUILTINS.each { |n| found << "preprocessor call #{n}(" if d.preprocessor_calls.includes?(n) }
        UnlinkedFold.columns(d).each do |p|
          # A box draws nothing and moves nothing in text art:
          # `SequenceDiagramTxtMaker` adds every participant with no englober
          # (`addParticipant(p, null)`, line 82).
          text_blockers(p.name, found)
        end
        anchors = GroupFold.group_fold(d.elements).note_anchor
        pending = nil.as(String?)
        d.elements.each_with_index do |el, i|
          case el
          when ParticipantDecl
          when Lifeline
            pending = el.target if el.action.create?
            found << "activation on a hidden participant" unless UnlinkedFold.columns(d).any?(&.id.==(el.target))
          when Message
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
          when Newpage, PageSetting, IgnoredNewpage
          when GroupStart
            # `par2` and `&` groups run on parallel frontiers (frontier.cr).
            el.label.try { |t| text_blockers(t, found) }
          when Return
            # A reply message (`CommandReturn`); `return #red` colours an
            # arrow the text art draws in no colour.
            el.label.try { |t| text_blockers(t, found) }
          when GroupElse
          when GroupEnd
          when Autonumber
            # Its numbers are drawn in the labels (number.cr).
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

      private def self.edge?(m : Message) : Bool
        m.sender.in?("[", "]") || m.receiver.in?("[", "]")
      end

      private def self.message_blockers(m : Message, found : Array(String)) : Nil
        # `&` before a message is read by teoz alone (`isParallelWith`, in
        # `LiveBoxes`): the classic engine draws it as the next message.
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
        when .left?, .right?, .top?, .bottom?
          # On a message, a return or a ref it is drawn (`note top` and
          # `note bottom` as `note left`, and not at all on a ref); on a group's `end`
          # (`GroupingLeaf.addNote`) it is kept and never drawn. An `else`
          # anchor is refused by the parse (D32).
          found << "note on a group's else" if anchor.is_a?(GroupElse)
        end
        # `&` before a note is read by teoz alone; `/` merges it with the note
        # event before it (`SequenceDiagram.addNote`, notes_row.cr).
        found << "note over more than two participants" if n.participants.size > 2
        columns = UnlinkedFold.columns(d).map(&.id)
        found << "note on a hidden participant" unless n.participants.all? { |p| columns.includes?(p) }
        text_blockers(n.text, found)
      end

      # Text the preprocessor would have rewritten and the shard did not.
      # A call to a builtin 1.2026.8 registers never gets here: the parser
      # expands it or refuses the diagram at its line (09 S12), so the
      # call arm is a guard. Any other `%name(` is text to the oracle,
      # drawn as written (09 T133). `%name%` (`%autonumber%`) is refused.
      private def self.text_blockers(text : String, found : Array(String)) : Nil
        if m = text.match(Preproc::BUILTIN_CALL) || text.match(/%[A-Za-z_]\w*%/)
          found << "preprocessor call #{m[0]}"
        end
      end
    end
  end
end
