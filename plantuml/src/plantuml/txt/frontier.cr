module PlantUML
  module Txt
    class Classic
      # `FrontierStackImpl` over the full participant range, which is the
      # only range `getParticipantRange` ever returns: one y per level.
      # Each level is the y at which its bar opened and the furthest any
      # branch of it has reached (`Stack`'s current and envelop). The
      # last level is the one `add` moves, which `@free_y` is.
      @bars = [] of {Int32, Int32?}

      # `prepareGroupingStart` and `prepareGroupingLeaf` for the frame's
      # three rows, with `openBar`, `restore` and `closeBar` where the
      # header or the leaf is parallel.
      private def layout_grouping(m : GroupEv | ElseEv | TailEv) : Nil
        case m
        in GroupEv
          @free_y += 1 # `GROUPING_SPACE`
          m.y = @free_y.to_f
          @free_y += m.height
          @bars << {@free_y, nil} if m.parallel? # `openBar`
        in ElseEv
          if m.par2?
            restore_bar
            m.y = @free_y.to_f # the else stands at the restored y, 0 tall
          else
            @free_y += 1
          end
        in TailEv
          close_bar if m.header.par2?
          m.header.end_y = @free_y.to_f # `setEndY`
          @free_y += 1                  # `GROUPING_SPACE`
        end
      end

      # `restore`: the branch's end joins the envelope, and the next
      # branch starts where the bar opened.
      private def restore_bar : Nil
        opened, envelop = @bars.pop? || raise NotDrawn.new("par2 else with no bar open")
        envelop = {envelop || @free_y, @free_y}.max
        @bars << {opened, envelop}
        @free_y = opened
      end

      # `closeBar`: the frontier goes on from the furthest branch.
      private def close_bar : Nil
        _, envelop = @bars.pop? || raise NotDrawn.new("par2 end with no bar open")
        @free_y = {envelop || @free_y, @free_y}.max
      end
    end
  end
end
