module PlantUML
  module Txt
    class Classic
      # `ref over A, B : text`: `GraphicalReference`, drawn with
      # `ComponentTextReference`. `p1` and `p2` are the first and last of
      # its participants in column order (`DrawableSet.getFirst` /
      # `getLast`); its lines are `ref` and then the text's.
      class RefEv
        getter p1 : Int32
        getter p2 : Int32
        getter lines : Array(String)
        property y = 0.0

        def initialize(@p1, @p2, @lines)
        end

        # `ComponentTextReference.getPreferredHeight` / `getPreferredWidth`.
        def height : Int32
          @lines.size + 3
        end

        def comp_width : Int32
          Width.display(@lines) + 4
        end
      end

      private def ref_event(r : Ref, index : Hash(String, Int32)) : RefEv
        cols = r.participants.map { |p| index[p] }
        RefEv.new(cols.min, cols.max, ["ref"] + Classic.display(r.text))
      end

      # `DrawableSetInitializer.prepareReference`: the frame, less half of
      # each end column's head, between those columns -- or between the
      # one column and the next.
      private def constrain_ref(e : RefEv) : Nil
        w = e.comp_width - @boxes[e.p1].width / 2.0 - @boxes[e.p2].width / 2.0
        a = slot(e.p1)
        constrain(a, e.p1 == e.p2 ? a + 1 : slot(e.p2), w)
      end

      # `GraphicalReference.getR1` / `getR2`: from the first column's box to
      # the last one's right margin, or the frame's own width if wider.
      private def ref_span(e : RefEv) : {Float64, Float64}
        r1 = {@boxes[e.p1].x, @boxes[e.p2].x}.min
        diff = {@boxes[e.p1].max_x, @boxes[e.p2].max_x}.max - r1
        {r1, r1 + {diff, e.comp_width.to_f}.max}
      end

      # `ComponentTextReference.drawU` in Unicode: a double rule whose
      # crossings of a lifeline become `╪`, a `REF  /` tab, the text below.
      private def draw_ref(area : CharArea, e : RefEv) : Nil
        r1, r2 = ref_span(e)
        g = Translated.new(area, r1.to_i, e.y.to_i)
        w = (r2 - r1).to_i
        h = e.height
        header = "REF"
        g.h_line('═', 0, 1, w - 1, '│', '╪')
        g.string(header + "  /", 2, 1)
        g.h_line('─', 2, 1, header.size + 4)
        g.v_line('║', 0, 1, h - 1)
        g.v_line('║', w - 1, 1, h - 1)
        g.draw('╟', 0, 2)
        "╤│┘".each_char_with_index { |c, i| g.draw(c, header.size + 4, i) }
        g.draw('╔', 0, 0)
        g.draw('╗', w - 1, 0)
        g.h_line('═', h - 1, 1, w - 1, '│', '╪')
        g.draw('╚', 0, h - 1)
        g.draw('╝', w - 1, h - 1)
        g.strings(e.lines[1..], 2, 3)
      end
    end
  end
end
