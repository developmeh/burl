module PlantUML
  module Txt
    class Classic
      # `AsciiShape`'s drawings, row by row.
      STICKMAN = ["┌─┐", "║\"│", "└┬┘", "┌┼┐", " │ ", "┌┴┐"]
      BOUNDARY = ["|   ,-.", "+--{   )", "|   `-'"]
      DATABASE = [" ,.-^^-._", "|-.____.-|", "|        |", "|        |", "|        |", "'-.____.-'"]

      # `ComponentTextActor.drawU` and `ComponentTextShape.drawU` over the
      # head's area: blanked, the text below the shape in the head and
      # above it in the footbox (the shape one row down), the shape at
      # `width / 2 - 1` for the stickman and `width / 2 - shape / 2 + 1`
      # for the others, both in integer division.
      private def draw_glyph(g : Translated, b : Box, head : Bool) : Nil
        g.fill_rect(' ', 0, 0, b.width, b.height)
        shape, width = case b.glyph
                       when .actor?    then {STICKMAN, 3}
                       when .boundary? then {BOUNDARY, 8}
                       else                 {DATABASE, 10}
                       end
        x = b.glyph.actor? ? b.width.tdiv(2) - 1 : b.width.tdiv(2) - width.tdiv(2) + 1
        if head
          g.strings(b.lines, 1, b.glyph.rows)
          g.strings(shape, x, 0)
        else
          g.strings(b.lines, 1, 0)
          g.strings(shape, x, 1)
        end
      end
    end
  end
end
