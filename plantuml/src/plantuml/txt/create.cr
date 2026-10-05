module PlantUML
  module Txt
    class Classic
      # Creation: `create C` before a message to C, or `A -> C **`.
      # `Step1Message.createArrowCreate` makes the message an
      # `ArrowAndParticipant`: C's head is drawn on the message's row, and
      # its lifeline starts there (`LivingParticipantBox.create`).

      # How a column's head, lifeline and tail are drawn, from
      # `DrawableSet.drawLineU22` and `drawHeadTailU` against the one page
      # text art has. `newpage2` is the body's height, measured from the
      # body's top, while the create y is measured from the canvas's top --
      # the reference compares the two as they are. So a column created
      # lower than the body is tall is not drawn at all: no lifeline, no
      # head, no tail (the creating message still draws its head).
      enum Shown
        Normal
        Created
        None
      end

      private def shown(b : Box) : Shown
        create = b.create || return Shown::Normal
        newpage2 = (@free_y - @head_height).to_f
        return Shown::None if create > newpage2
        create >= 0 && create < newpage2 ? Shown::Created : Shown::Normal
      end

      # `ArrowAndParticipant`'s `paddingArrowHead`: half the created head's
      # width (the participant's margin is 0 in text art). The arrow is
      # that much shorter, and when it runs leftward it also starts that
      # much further right.
      private def create_pad(m : Msg) : Float64
        @boxes[m.to].width / 2.0
      end

      # `ArrowAndParticipant.drawInternalU`: the head, on the foreground
      # pass only, at the message's row -- lower by however much taller the
      # arrow is than the head.
      private def draw_created_head(area : CharArea, m : Msg) : Nil
        b = @boxes[m.to]
        diff = {m.height - b.height, 0}.max
        draw_head(area, b, m.y + m.head_dy + diff, true)
      end
    end
  end
end
