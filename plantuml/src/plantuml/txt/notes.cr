module PlantUML
  module Txt
    class Classic
      # `Step1Abstract.createNoteBox`: a note on a message stands against
      # the message's leftmost column (`note left`) or its rightmost
      # (`note right`), as `MessageArrow.getParticipantAt` picks them. On
      # a self-message, `note right` is pushed past the loop, and on a
      # reversed one `note left` is pushed back by the loop's width.
      private def message_note(n : Note, m : Msg) : NoteEv
        lines = Classic.display(n.text)
        left = !n.position.right? # `note top` and `note bottom` too
        col = if m.self?
                m.from
              else
                a, b = m.from, m.to
                (@boxes[a].center < @boxes[b].center) == left ? a : b
              end
        ev = NoteEv.new(left ? NoteEv::Place::Left : NoteEv::Place::Right, col, col, lines, n.shape)
        # `createArrowCreate`: a right note clears the created head.
        ev.dx = @boxes[m.to].width / 2.0 if m.creates? && !left
        ev
      end

      # `DrawableSetInitializer.createNoteBox`: over two columns, the two
      # are taken in left-to-right order; `across` names none, and is over
      # the first column and the last.
      private def note_event(n : Note, index : Hash(String, Int32)) : NoteEv
        note_event_placed(n, index).tap do |ne|
          cols = n.participants.map { |p| index[p] }
          ne.written = {cols.first, cols.last} unless cols.empty?
        end
      end

      private def note_event_placed(n : Note, index : Hash(String, Int32)) : NoteEv
        lines = Classic.display(n.text)
        cols = n.participants.map { |p| index[p] }
        case n.position
        when .left_of?  then NoteEv.new(NoteEv::Place::Left, cols[0], cols[0], lines, n.shape)
        when .right_of? then NoteEv.new(NoteEv::Place::Right, cols[0], cols[0], lines, n.shape)
        when .across?   then NoteEv.new(NoteEv::Place::Several, 0, @boxes.size - 1, lines, n.shape)
        else
          return NoteEv.new(NoteEv::Place::Over, cols[0], cols[0], lines, n.shape) if cols.size == 1
          a, b = cols[0], cols[1]
          a, b = b, a if @boxes[a].center > @boxes[b].center
          NoteEv.new(NoteEv::Place::Several, a, b, lines, n.shape)
        end
      end

      # `NoteBox.getStartingX`, with every lifeline at level 0, so its
      # live segment is the column's centre alone. Truncated as the
      # reference truncates it, to an `int`, before `pushToRight` is added.
      private def start_x(n : NoteEv) : Float64
        w = note_width(n)
        c = @boxes[n.p1].center
        a1, b1 = seg(n.p1, n.y)
        a2, b2 = seg(n.p1, n.y + n.height)
        x = case n.place
            in .left?    then {a1, a2}.min - w
            in .right?   then {b1, b2}.max
            in .over?    then c - w / 2
            in .several? then (c + @boxes[n.p2].center) / 2.0 - w / 2.0
            end
        x.to_i + n.dx
      end

      # `NoteBox.getPreferredWidth`: over two columns, at least from the
      # first head's left edge to the second's right margin.
      private def note_width(n : NoteEv) : Float64
        w = n.comp_width.to_f
        return w unless n.place.several?
        span = @boxes[n.p2].max_x - (@boxes[n.p1].x + OUT_MARGIN)
        span > w ? span : w
      end

      # `ComponentTextNote.drawU`, in the area `NoteBox` gives it: the
      # preferred width, truncated, less one.
      private def draw_note(area : CharArea, n : NoteEv) : Nil
        draw_note_box(area, start_x(n).to_i, n.y.to_i, note_width(n), n)
      end

      private def draw_note_box(area : CharArea, x : Int32, y : Int32, w : Float64 | Int32, n : NoteEv) : Nil
        g = Translated.new(area, x, y)
        width = w.to_i - 1
        height = n.height
        g.fill_rect(' ', 2, 1, width - 3, height - 2)
        if n.shape.folded?
          g.note_unicode(2, 0, width - 2, height)
        else
          g.box_unicode(2, 0, width - 2, height)
        end
        g.strings(n.lines, 3, 1)
      end
    end
  end
end
