module PlantUML
  module Txt
    class Classic
      # What `build` carries from one element to the next, as
      # `SequenceDiagram` carries it while the parse adds events.
      private class Walk
        getter index : Hash(String, Int32)
        getter anchors : Hash(Int32, Int32?)
        # What a note after element i is drawn against.
        getter msgs = {} of Int32 => Msg | RefEv | GroupEv
        property last : Msg? = nil
        property pending : Int32? = nil
        # A message or a group's `end` has come (`lastEventWithDeactivate`
        # set): life events are tied to it.
        property? tied = false
        # How many `activate` lines each column had before (`incInitialLife`).
        getter initial_count = Hash(Int32, Int32).new(0)
        # The last message went to or from the edge (a `MessageExo`, which
        # `last` does not hold).
        property? last_exo = false

        def initialize(@index, @anchors)
        end
      end

      private def build : Nil
        free_x = 0.0
        index = {} of String => Int32
        UnlinkedFold.columns(@diagram).each do |p|
          box = Box.new(free_x, head_lines(p))
          index[p.id] = @boxes.size
          @boxes << box
          free_x = box.max_x # `DrawableSetInitializer.prepareParticipant`
        end
        @right = free_x
        w = Walk.new(index, GroupFold.group_fold(@diagram.elements).note_anchor)
        @diagram.elements.each_with_index { |el, i| step(el, i, w) }
      end

      private def step(el : Element, i : Int32, w : Walk) : Nil
        case el
        when Lifeline then step_life(el, w)
        when Message  then step_message(el, i, w)
        when Return
          w.tied = true
          m = add_return(el, w.last, w.last_exo?, w.pending)
          w.pending = nil
          w.last_exo = false
          w.msgs[i] = w.last = m
        when Ref
          r = ref_event(el, w.index)
          w.msgs[i] = r
          @events << r
          enclose(r, r.p1, r.p2)
        when GroupStart then open_group(el)
        when GroupElse  then add_else(el)
        when GroupEnd
          # `SequenceDiagram.grouping`: the `end` becomes the event later life
          # events tie to, and it carries no message.
          w.last = nil
          w.last_exo = false
          w.tied = true
          w.msgs[i] = close_group
        when Spacer  then @events << spacer_event(el)
        when Divider then @events << divider_event(el)
        when Newpage then @events << NewpageEv.new
        when Note    then add_note(el, w.anchors[i]?.try { |at| w.msgs[at]? }, w.index)
        end
      end

      private def step_life(el : Lifeline, w : Walk) : Nil
        col = w.index[el.target]
        if el.action.create?
          w.pending = col
          return
        end
        kind = LifeEv::Kind.parse(el.action.to_s)
        initial_life_check(col, kind, w.initial_count) unless w.tied?
        life_event(col, kind, w.last, command: true, initial: !w.tied?)
      end

      private def step_message(el : Message, i : Int32, w : Walk) : Nil
        w.tied = true
        if el.sender.in?("[", "]") || el.receiver.in?("[", "]")
          add_exo(el, w.index)
          w.last_exo = true
          return
        end
        m = add_message(el, w.index, w.pending)
        w.pending = nil
        w.msgs[i] = w.last = m
        w.last_exo = false
      end

      # `Participant.getDisplay`: the name's lines, with the stereotype as a
      # first line `<<text>>` -- unless `hide stereotype` hides it.
      private def head_lines(p : Participant) : Array(String)
        lines = Classic.display(p.name)
        s = p.stereotype
        return lines if s.nil? || @diagram.hides.stereotype?
        ["<<#{s}>>"] + lines
      end

      private def add_exo(el : Message, index : Hash(String, Int32)) : Nil
        e = exo_event(el, index)
        @events << e
        enclose(e, e.col)
      end

      private def add_message(el : Message, index : Hash(String, Int32), pending : Int32?) : Msg
        a = el.arrow
        m = Msg.new(index[el.sender], index[el.receiver], Classic.display(el.label),
          a.style.dotted?, Classic.both_ways?(a), a.direction.right_to_left?, a.hidden?)
        m.creates = el.creates? || pending == m.to
        @events << m
        enclose(m, m.from, m.to)
        message_life(el, m)
        m
      end

      # `CommandReturn`: a message from the receiver of the message on top
      # of the activation stack back to its sender, under that message's
      # arrow made dotted (so a hidden one's reply shows), then a
      # deactivation of that receiver, tied to the reply. With the stack
      # empty it answers the last message and deactivates nothing; the
      # last event being an `end` or a message to or from the edge is
      # "Nowhere to return to.", which the parse refuses before this.
      private def add_return(el : Return, last : Msg?, last_exo : Bool, pending : Int32?) : Msg
        answered = @activating.last?
        close = !answered.nil?
        answered ||= last unless last_exo
        raise NotDrawn.new("a return with nowhere to return to") unless answered
        m = Msg.new(answered.to, answered.from, Classic.display(el.label),
          true, answered.both?, answered.reverse_define?, false)
        m.creates = pending == m.to
        @events << m
        enclose(m, m.from, m.to)
        life_event(m.from, LifeEv::Kind::Deactivate, m) if close
        m
      end

      # A block note with no body lines is not drawn at all; an empty
      # one-line note, or a block with one blank line, is an empty box (05
      # T58, T96, D21: `Note#drawn?`). A note on a message is drawn with
      # it; one anchored to nothing is not drawn (05 D21).
      private def add_note(el : Note, anchor : Msg | RefEv | GroupEv | Nil, index : Hash(String, Int32)) : Nil
        return unless el.drawn?
        if el.position.left? || el.position.right?
          case anchor
          in Msg then anchor.notes << message_note(el, anchor)
          in RefEv
            n = NoteEv.new(el.position.left? ? NoteEv::Place::Left : NoteEv::Place::Right, anchor.p1, anchor.p1, Classic.display(el.text), el.shape)
            el.position.left? ? (anchor.note_left = n) : (anchor.note_right = n)
          in GroupEv
            add_end_note(anchor, NoteEv.new(NoteEv::Place::Right, 0, 0, Classic.display(el.text), el.shape))
          in Nil
          end
        else
          ne = note_event(el, index)
          @events << ne
          enclose(ne)
        end
      end

      # `SequenceDiagram.activate` with no event yet to tie to: an activation
      # is initial life, and a deactivation or destruction of a column with
      # none is refused ("You cannot deactivate here"). The parse accepts one
      # after a divider (1.2026.8's anchor rule, 04 B13); text art follows
      # 1.2026.3 (decision K).
      private def initial_life_check(col : Int32, kind : LifeEv::Kind, count : Hash(Int32, Int32)) : Nil
        if kind.activate?
          count[col] += 1
        elsif count[col] == 0
          raise NotDrawn.new("deactivation before any message: 1.2026.3 refuses it, and 1.2026.8 and the parse accept it after a divider (decision K)")
        end
      end
    end
  end
end
