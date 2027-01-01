require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # --- script steps -------------------------------------------------------

      # `board-card-drag-hover:N:C[:S]` holds card N (its box's ordinal) over
      # column C, above the S-th of that column's other cards (the end when S
      # is left out or past them), or over the "+" target when C is `new`;
      # `board-card-drop` releases it; `board-card-drag:N:C[:S]` is a whole
      # drag. `board-column-drag-hover:N:S`, `board-column-drop` and
      # `board-column-drag:N:S` hold column N (its name's ordinal) before the
      # S-th column. `board-card-edge`, `board-scroll-to`, `board-name-commit`
      # and `board-card-open` are below. A script cannot move the pointer, so
      # these reach the state and the write a mouse does.
      def run_board_step(step : String) : Bool
        structured_body_lines
        parts = step.split(':')
        case parts[0]
        when "board-card-drag-hover", "board-card-drag"     then run_board_card_step(parts)
        when "board-column-drag-hover", "board-column-drag" then run_board_column_step(parts)
        when "board-card-drop", "board-column-drop"
          if board_held_geo && (slot = @board_slot)
            drop_board!(slot)
          end
          cancel_board_drag
          true
        when "board-card-edge" then run_board_edge_step(parts)
        when "board-scroll-to"
          # `board-scroll-to:I:PX`: board I scrolled PX sideways, as its bar would.
          return false unless (i = parts[1]?.try(&.to_i?)) && (px = parts[2]?.try(&.to_i?))
          set_board_scroll(i, px)
          true
        when "board-name-commit"
          # Enter in the new column's name field.
          commit_board_naming!
          true
        when "board-card-open"
          # A double click's second press on card N's words.
          return false unless n = parts[1]?.try(&.to_i?)
          open_board_card!(n)
          true
        else
          false
        end
      end

      private def run_board_card_step(parts : Array(String)) : Bool
        return false unless (n = parts[1]?.try(&.to_i?)) && (c = parts[2]?)
        return true unless board_hold_card(n)
        pin_board_drag!(BoardDragKind::Card)
        found = board_held_geo
        return true unless found && (card = found[1])
        geo = found[0]
        aim_board_drag!(if c == "new"
          BoardSlot.new(geo.index, geo.columns.size, fresh: true)
        elsif col = c.to_i?
          board_script_card_slot(geo, card, col, parts[3]?.try(&.to_i?))
        end)
        if parts[0] == "board-card-drag"
          @board_slot.try { |slot| drop_board!(slot) }
          cancel_board_drag
        end
        true
      end

      private def run_board_column_step(parts : Array(String)) : Bool
        return false unless (n = parts[1]?.try(&.to_i?)) && (s = parts[2]?.try(&.to_i?))
        return true unless board_hold_column(n)
        pin_board_drag!(BoardDragKind::Column)
        found = board_held_geo
        return true unless found
        aim_board_drag!(BoardSlot.new(found[0].index, s.clamp(0, found[0].columns.size)))
        if parts[0] == "board-column-drag"
          @board_slot.try { |slot| drop_board!(slot) }
          cancel_board_drag
        end
        true
      end

      # `board-card-edge:right:N` (or left): N frames of the held card at
      # that edge of its board's visible part, each laid out afresh.
      private def run_board_edge_step(parts : Array(String)) : Bool
        side = parts[1]?
        frames = parts[2]?.try(&.to_i?) || 1
        return false unless side == "right" || side == "left"
        frames.times do
          structured_body_lines
          held = board_held_geo
          break unless held
          geo = held[0]
          left = body_text_x + geo.indent
          board_edge_frame!(side == "right" ? left + geo.avail - 1 : left)
        end
        structured_body_lines
        true
      end

      private def board_script_card_slot(geo : BoardGeo, card : BoardCardGeo, c : Int32, s : Int32?) : BoardSlot?
        return nil unless 0 <= c < geo.columns.size
        others = geo.cards.select { |k| k.column == c && k.line != card.line }
        BoardSlot.new(geo.index, c, s.try { |i| others[i]? }.try(&.line))
      end
    end
  end
end
