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

        def initialize(@col, @kind, @lines, @dotted, @both, @hidden, @short, @circle)
        end

        def height : Int32
          @lines.size + 2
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
      private def exo_event(m : Message, index : Hash(String, Int32)) : ExoEv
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
        ExoEv.new(col, kind, Classic.display(m.label), a.style.dotted?, Classic.both_ways?(a),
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
        pos2 = seg(e.col, e.y)[1]
        return pos2 unless e.kind.left_border?
        return pos2 - e.width if e.short?
        e.circle? ? DIAM_CIRCLE : 0.0
      end

      # `MessageExoArrow.getRightEndInternal`, `max_x` being the edge the
      # arrow runs to: the canvas width when it is drawn.
      private def end_x(e : ExoEv, max_x : Float64) : Float64
        # From or to the left, it ends at the live segment's left edge.
        return seg(e.col, e.y)[0] if e.kind.left_border?
        return start_x(e) + e.width if e.short?
        r = {max_x, start_x(e) + e.width}.max
        e.circle? ? r - DIAM_CIRCLE : r
      end

      # `ComponentTextArrow.drawU` over `MessageExoArrow`'s area.
      private def draw_exo(area : CharArea, e : ExoEv) : Nil
        return if e.hidden?
        g = Translated.new(area, start_x(e).to_i, e.y.to_i)
        width = (end_x(e, @max_x) - start_x(e)).to_i
        draw_arrow_body(g, width, e.height, e.lines, e.dotted?, e.kind.rightward?, e.both?)
      end
    end
  end
end
