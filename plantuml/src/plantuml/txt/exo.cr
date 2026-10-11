module PlantUML
  module Txt
    class Classic
      # A message to or from the diagram's edge (`[-> A`, `A ->]`, and
      # the short `?` forms): `Step1MessageExo` lays it out, and
      # `MessageExoArrow` places it, drawn with the same
      # `ComponentTextArrow` as any message.
      class ExoEv
        enum Kind
          FromLeft
          ToLeft
          FromRight
          ToRight

          def left_border? : Bool
            from_left? || to_left?
          end

          # `MessageExoType.getDirection`: whether the arrow runs left to
          # right.
          def rightward? : Bool
            from_left? || to_right?
          end
        end

        getter col : Int32
        getter kind : Kind
        getter lines : Array(String)
        getter? dotted : Bool
        getter? both : Bool
        getter? hidden : Bool
        getter? short : Bool
        # A circle written at the border end (`[o->`, `->o]`): Rose's
        # 8-unit circle widens the arrow even in text art, where it is
        # never drawn.
        getter? circle : Bool
        property y = 0.0
        # As `Msg`'s: what its life events were, and which columns they ended.
        getter life_kinds = [] of LifeEv::Kind
        getter ended = [] of Int32
        # `note left :` / `note right :` after it: an `ArrowAndNoteBox`
        # around the `MessageExoArrow`, which pushes the arrow down by half
        # the difference once per note, as `Msg#dy`.
        getter notes = [] of NoteEv
        property dy = 0.0

        def initialize(@col, @kind, @lines, @dotted, @both, @hidden, @short, @circle)
        end

        def self? : Bool
          false
        end

        def creates? : Bool
          false
        end

        def activates? : Bool
          @life_kinds.includes?(LifeEv::Kind::Activate)
        end

        # `isActivateAndDeactive`: 30 rows more, as for `Msg`.
        def activate_and_deactivate? : Bool
          @life_kinds.first? == LifeEv::Kind::Activate && @life_kinds.any? { |k| !k.activate? }
        end

        def arrow_y : Float64
          @y + @dy
        end

        # `MessageExoArrow.getArrowYEndLevel`: the text arrow is not a Rose
        # one, so the level is the row's top plus its height -- not the top,
        # as `MessageArrow`'s is -- and then the 30 when that applies.
        def y_end : Float64
          arrow_y + height + (activate_and_deactivate? ? 30 : 0)
        end

        def height : Int32
          @lines.size + 2
        end

        def row_height : Int32
          @notes.reduce(height) { |h, n| {h, n.height}.max }
        end

        # `MessageExoArrow.getPreferredWidth`: the component's width, plus
        # the circle's diameter when there is one at the border.
        def width : Float64
          Width.display(@lines) + 2 + (@circle ? DIAM_CIRCLE : 0.0)
        end
      end

      # `ComponentRoseArrow.diamCircle`.
      DIAM_CIRCLE = 8.0

      # The edge message `m` names, built from which end is `[` or `]`.
      private def exo_event(m : Message, index : Hash(String, Int32), at : Int32) : ExoEv
        a = m.arrow
        left = m.from == "[" || m.to == "["
        from_border = m.sender.in?("[", "]")
        kind = if left
                 from_border ? ExoEv::Kind::FromLeft : ExoEv::Kind::ToLeft
               else
                 from_border ? ExoEv::Kind::FromRight : ExoEv::Kind::ToRight
               end
        col = index[m.sender.in?("[", "]") ? m.receiver : m.sender]
        circle = left ? a.left_circle? : a.right_circle?
        ExoEv.new(col, kind, label_lines(m.label, at), a.style.dotted?, Classic.both_ways?(a),
          a.hidden?, m.short?, circle)
      end

      # `Step1MessageExo.prepareMessage`: the arrow's width between its
      # column and the border it reaches.
      private def constrain_exo(e : ExoEv) : Nil
        if e.kind.left_border?
          constrain(0, slot(e.col), e.width)
        else
          constrain(slot(e.col), @boxes.size + 1, e.width)
        end
      end

      # `MessageExoArrow.getLeftStartInternal`: to or from the right, the
      # column's live segment's right edge -- past any bar it has; a short
      # one from the left, its own width short of that edge.
      private def start_x(e : ExoEv) : Float64
        pos2 = seg(e.col, e.arrow_y)[1]
        return pos2 unless e.kind.left_border?
        return pos2 - e.width if e.short?
        e.circle? ? DIAM_CIRCLE : 0.0
      end

      # `MessageExoArrow.getRightEndInternal`, `max_x` being the edge the
      # arrow runs to: the canvas width when it is drawn.
      private def end_x(e : ExoEv, max_x : Float64) : Float64
        # From or to the left, it ends at the live segment's left edge.
        return seg(e.col, e.arrow_y)[0] if e.kind.left_border?
        return start_x(e) + e.width if e.short?
        r = {max_x, start_x(e) + e.width}.max
        e.circle? ? r - DIAM_CIRCLE : r
      end

      # A note on an edge message stands against its one participant
      # (`MessageExoArrow.getParticipantAt`), on the side away from the
      # border whatever side it names (`MessageExo.overrideNotePosition`).
      #
      # Inside a group the frame's edge is the member `InGroupableList`
      # picked and cached before the missing space pushed the columns, read
      # after it; around an edge arrow with notes that pick is not
      # reproduced (two crashes and a wrong frame in the hand set), so it is
      # refused by name.
      private def exo_note(n : Note, e : ExoEv) : NoteEv
        raise NotDrawn.new("a note on a message to or from the edge, in a group") unless @open.empty?
        place = e.kind.left_border? ? NoteEv::Place::Right : NoteEv::Place::Left
        NoteEv.new(place, e.col, e.col, Classic.display(n.text), n.shape)
      end

      # `ArrowAndNoteBox.getStartingX` and `getPreferredWidth` around an
      # edge arrow. The arrow's actual width reads the `maxX` that
      # `prepareMissingSpace` gave it once (`setMaxX(freeX)`): the right
      # border before the push, which only a long arrow to the right edge
      # reaches.
      private def exo_reach(e : ExoEv) : {Float64, Float64}
        start = start_x(e)
        w = {e.width, end_x(e, @arrow_max_x) - start}.max
        e.notes.each do |n|
          shift = n.place.right? ? @boxes[n.p1].life.right_shift(e.arrow_y) + 5 : 0.0
          w += note_width(n) + shift
          start = {start, start_x(n)}.min
        end
        {start, w}
      end

      # `ComponentTextArrow.drawU` over `MessageExoArrow`'s area.
      private def draw_exo(area : CharArea, e : ExoEv) : Nil
        return if e.hidden?
        g = Translated.new(area, start_x(e).to_i, e.arrow_y.to_i)
        width = (end_x(e, @max_x) - start_x(e)).to_i
        draw_arrow_body(g, width, e.height, e.lines, e.dotted?, e.kind.rightward?, e.both?)
      end
    end
  end
end
