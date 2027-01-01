require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # The four fields that open inside the reading view and take its keys
      # (plan 1501 slice 2c2): a table cell, a question's short-answer field,
      # a table's filter and a board's lane name. Their keys are one family
      # of actions, `inline-*`, acting on whichever field has the keys, so
      # the bindings view lists them once.

      # Which field has the keys, in the order `#update_tree` asks them.
      # None outside the tree mode, the only mode whose update reads these
      # chains: a cell left open behind a dialog must not take a scripted
      # or rebound `inline-*` (2c1's rule for the editors' verbs).
      private def inline_field : Symbol?
        return nil unless @mode == Mode::Tree
        if stamp_caption_focused?
          # The stamp panel's caption field (plan 1857 S1d, frame
          # pic-1-tile): the panel has the keyboard while it is open.
          :stamp_caption
        elsif @table_cell && @table_cell_editor
          :cell
        elsif @question_field && @question_field_editor
          :question
        elsif @table_filter && @table_filter_editor
          :filter
        elsif @board_naming
          :board
        elsif uconv_picker_open?
          :convert
        end
      end

      private def inline_editor : RaylibWidgets::TextEditor?
        case inline_field
        when :cell          then @table_cell_editor
        when :question      then @question_field_editor
        when :filter        then @table_filter_editor
        when :board         then @board_naming
        when :convert       then @uconv_editor
        when :stamp_caption then @stamp_caption_editor
        end
      end

      # Whether `field` answers `action` at all. Each field answers only the
      # keys it always did: only a cell and a question move by word, only a
      # question moves by row or swallows Accel+Z and Accel+Y, only a cell
      # steps with Tab, and a lane name has no Home or End.
      private def inline_accepts?(field : Symbol, action : String) : Bool
        case action
        when "word-left", "word-right", "select-word-left", "select-word-right"
          field.in?(:cell, :question)
        when "direct-inline-swallow", "inline-extend-up", "inline-extend-down"
          field == :question
        when "inline-up", "inline-down"
          field.in?(:question, :convert)
        when "inline-next", "inline-prev"
          field == :cell
        when "inline-home", "inline-end", "inline-extend-home", "inline-extend-end"
          field != :board
        else
          true
        end
      end

      # One of the inline chains for `field`, the rows it does not answer
      # dropped before their keys are read. True when a row was taken.
      private def dispatch_inline(chain : Keys::Chain, field : Symbol) : Bool
        accept = ->(row : Keys::Binding) { inline_accepts?(field, row.action) }
        dispatch_keys(chain, accept) do |row|
          case row.action
          when "direct-inline-swallow"
            # Taken and nothing runs: the note's own undo must not run
            # under a question's field.
          when "inline-next", "inline-prev"
            # Tab steps the cell only while the cell owns Tab
            # (`TableCell.tab_owner`); otherwise the row declines.
            next false unless TableCell.tab_owner(true, editing_body?).cell?
            fire!(row)
          else
            fire!(row)
          end
          true
        end
      end

      # --- the verbs ----------------------------------------------------

      private def inline_move!(kind : Symbol, extending : Bool) : Nil
        return unless ed = inline_editor
        case kind
        when :left  then ed.move_left(extending)
        when :right then ed.move_right(extending)
        when :home  then ed.move_home(TABLE_CELL_WRAP, extending)
        when :end   then ed.move_end(TABLE_CELL_WRAP, extending)
        when :up
          inline_field == :convert ? uconv_step!(-1) : (move_question_caret_rows(ed, -1, extending) if inline_field == :question)
        when :down
          inline_field == :convert ? uconv_step!(1) : (move_question_caret_rows(ed, 1, extending) if inline_field == :question)
        end
        nil
      end

      private def inline_delete!(backward : Bool) : Nil
        return unless ed = inline_editor
        backward ? ed.delete_backward : ed.delete_forward
        nil
      end

      # Accel+V. A cell pastes through its own router, which keeps a pasted
      # table row's cells apart; the others take the clipboard's first line.
      private def inline_paste! : Nil
        field = inline_field
        return if field.nil?
        return paste_table_cell! if field == :cell
        return unless ed = inline_editor
        text = clipboard_single_line
        ed.insert_text(text) unless text.empty?
        sync_table_filter! if field == :filter
        uconv_refilter!(typed: true) if field == :convert
        nil
      end

      # Escape. A filter closes on Escape as on Enter.
      private def inline_cancel! : Nil
        case inline_field
        when :cell          then cancel_table_cell!
        when :question      then cancel_question_field!
        when :filter        then leave_table_filter!
        when :board         then cancel_board_naming
        when :convert       then uconv_cancel!
        when :stamp_caption then leave_stamp_caption!
        end
        nil
      end

      # Enter.
      private def inline_commit! : Nil
        case inline_field
        when :cell          then commit_table_cell!
        when :question      then commit_question_field!
        when :filter        then leave_table_filter!
        when :board         then commit_board_naming!
        when :convert       then uconv_commit!
        when :stamp_caption then leave_stamp_caption!
        end
        nil
      end

      private def inline_step!(delta : Int32) : Nil
        step_table_cell!(delta) if inline_field == :cell
        nil
      end

      private def inline_key_actions : Hash(String, Proc(Nil))
        verb_table({
          "inline-left"            => -> { inline_move!(:left, false) },
          "inline-extend-left"     => -> { inline_move!(:left, true) },
          "inline-right"           => -> { inline_move!(:right, false) },
          "inline-extend-right"    => -> { inline_move!(:right, true) },
          "inline-up"              => -> { inline_move!(:up, false) },
          "inline-extend-up"       => -> { inline_move!(:up, true) },
          "inline-down"            => -> { inline_move!(:down, false) },
          "inline-extend-down"     => -> { inline_move!(:down, true) },
          "inline-home"            => -> { inline_move!(:home, false) },
          "inline-extend-home"     => -> { inline_move!(:home, true) },
          "inline-end"             => -> { inline_move!(:end, false) },
          "inline-extend-end"      => -> { inline_move!(:end, true) },
          "inline-delete-backward" => -> { inline_delete!(backward: true) },
          "inline-delete-forward"  => -> { inline_delete!(backward: false) },
          "inline-paste"           => -> { inline_paste! },
          "inline-cancel"          => -> { inline_cancel! },
          "inline-commit"          => -> { inline_commit! },
          "inline-next"            => -> { inline_step!(1) },
          "inline-prev"            => -> { inline_step!(-1) },
        })
      end
    end
  end
end
