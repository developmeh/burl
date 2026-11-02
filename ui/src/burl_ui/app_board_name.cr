require "./app"

module Burl
  module UI
    class App
      # --- naming a new column ------------------------------------------------
      #
      # BR3 (Paul, review 1079 item 2) and its name field (review 1098 item
      # 6: "in the target's place, widened into a lane, the card under
      # it"). A card released on the "+" target stays held, by identity,
      # and the target becomes a lane whose name is this field. Enter writes
      # the card's pair with that name and moves its lines to the end of
      # the new column, as one undo entry; a name the pair cannot carry is
      # refused in burl-md's words and the field stays open. Esc, or a
      # click anywhere but the field, writes nothing. On a headings board
      # Enter writes a new `{swimlane}` heading after the last lane and
      # moves the card's lines under it, rewriting none (REVIEW 1100 item 4,
      # frame headings-new-column).

      # The field while it holds the keyboard; nil otherwise.
      @board_naming : RaylibWidgets::TextEditor? = nil

      BOARD_NAME_FIELD_ACTION = "board-name-field"
      # The empty field's muted hint, and the line under the board while it
      # is open (frames new-column-name-field and new-column-name-refused).
      BOARD_NAME_HINT = "column name"
      BOARD_NAME_LINE = "name the new column - Enter to make it, Esc to cancel"

      # Opening the field scrolls its board to the end, where the target
      # was, so the lane it widens into is in view (the board scrolls when
      # it is wider than its pane, review 1098 item 2); the scroll is
      # clamped at layout, and stays put after Enter, so the new column
      # is still in view.
      # The board's one named action: a click on the new column's name
      # field keeps the caret there, which is all it has to do, since any
      # other click gives the name up (`#leave_board_naming_on_click!`).
      private def board_actions : Hash(String, Proc(Nil))
        {
          "board-name-field" => -> { nil },
        } of String => Proc(Nil)
      end

      private def begin_board_naming! : Nil
        @board_naming = RaylibWidgets::TextEditor.new("")
        index = board_held_board
        @board_naming_key = key = index.try { |i| board_scroll_key(i) }
        @board_scroll[key] = Int32::MAX if key
      end

      # The scroll key of the board whose new column is being named, taken
      # when the field opens: by the time it closes, Enter may have moved
      # the card or another writer deleted it, and the board can no longer
      # be found by the card (burl-support, on the first L2 fix).
      @board_naming_key : {Int64, String}? = nil

      def board_naming? : Bool
        !@board_naming.nil?
      end

      def cancel_board_naming : Nil
        return unless @board_naming
        @board_naming_key.try { |key| settle_board_scroll!(key) }
        @board_naming_key = nil
        @board_naming = nil
        forget_board_held!
      end

      def commit_board_naming! : Nil
        editor = @board_naming
        return unless editor
        source = body_text
        board = BurlMd.boards(source).find { |b| b.columns.flat_map(&.cards).any? { |k| board_held_line?(k.line) } }
        card = board.try(&.columns.flat_map(&.cards).find { |k| board_held_line?(k.line) })
        unless board && card
          cancel_board_naming
          return
        end
        if board.headings?
          made = BurlMd.new_lane(source, board, card, editor.text)
          if gesture_refused?("move a card")
            cancel_board_naming
            return
          end
          shift = made.shift
          board_write! { @body_editor.move_lines_and_insert(shift.from, shift.count, shift.to, made.heading) }
          cancel_board_naming
          return
        end
        placement = BurlMd.place(source, board, card, editor.text, nil)
        if gesture_refused?("move a card")
          cancel_board_naming
          return
        end
        rows = placement.edits.map { |e| {e.line, e.after} }
        shift = placement.shift || BurlMd::Shift.new(card.line, card.last - card.line + 1, card.line)
        board_write! { @body_editor.rewrite_and_move_lines(rows, shift.from, shift.count, shift.to) }
        cancel_board_naming
      rescue error : BurlMd::Error
        say_refusal!(error.message || "")
      end

      # One typed character into the field, or nothing when it is closed.
      # Reached from `#type_char`'s `Mode::Tree` arm, as the table filter's.
      def board_naming_type_char(ch : Char) : Nil
        editor = @board_naming
        return unless editor
        return if ch == '\n' || ch == '\r'
        editor.insert_char(ch)
      end

      # The field's keyboard, on the table filter's terms, except that Enter
      # writes the column and Esc gives it up. True when it took the keys.
      private def update_board_naming_keys : Bool
        editor = @board_naming
        return false unless editor
        if @body_format != "markdown" || editing_body? || board_held_geo.nil?
          cancel_board_naming
          return false
        end
        if @accel_down.call
          return false unless Raylib::KeyboardKey::V.pressed?
          text = clipboard_single_line
          editor.insert_text(text) unless text.empty?
          return true
        end
        if Raylib::KeyboardKey::Escape.pressed?
          cancel_board_naming
          return true
        end
        if Raylib::KeyboardKey::Enter.pressed?
          commit_board_naming!
          return true
        end
        extending = @shift_down.call
        editor.move_left(extending) if key_repeated?(Raylib::KeyboardKey::Left)
        editor.move_right(extending) if key_repeated?(Raylib::KeyboardKey::Right)
        editor.delete_backward if key_repeated?(Raylib::KeyboardKey::Backspace)
        editor.delete_forward if key_repeated?(Raylib::KeyboardKey::Delete)
        while (ch = Raylib.get_char_pressed) != 0
          board_naming_type_char(ch.chr)
        end
        true
      end

      # A click anywhere but the field gives the name up. Called from
      # `#handle_click` before it routes, as the table filter's is.
      private def leave_board_naming_on_click!(px : Int32, py : Int32) : Nil
        return unless @board_naming
        return if body_action_at(px, py) == BOARD_NAME_FIELD_ACTION
        cancel_board_naming
      end

      # The lane the "+" target widened into: its name is the field, and
      # the held card is drawn under it in the ghost's colours.
      private def board_name_lane(index : Int32, board : BurlMd::Board, grid : Array(Array(StyledSpan)),
                                  x : Int32, size : Int32) : Nil
        editor = @board_naming
        return unless editor
        card = board.columns.flat_map(&.cards).find { |k| board_held_line?(k.line) }
        return unless card
        head = grid[0]
        head << StyledSpan.new("", Palette.link, size, x: x,
          box: SpanBox.new(dy: BOARD_HEAD_DY, w: BOARD_COL_W, h: ROW_HEIGHT), action: BOARD_NAME_FIELD_ACTION)
        head << StyledSpan.new("", RENAME_FIELD_BG, size, x: x + 1,
          box: SpanBox.new(dy: BOARD_HEAD_DY + 1, w: BOARD_COL_W - 2, h: ROW_HEIGHT - 2))
        text = editor.text
        if text.empty?
          head << StyledSpan.new(BOARD_NAME_HINT, Palette.muted, size, x: x + 6, dy: BOARD_HEAD_DY)
        else
          head << StyledSpan.new(text, Palette.heading, size, x: x + 6, dy: BOARD_HEAD_DY, face: Fonts::Face::Bold)
        end
        caret = editor.cursor.col.clamp(0, text.size)
        dx = caret > 0 ? measure_text(text[0...caret], size, Fonts::Face::Bold) : 0
        head << StyledSpan.new("", Chrome.ink, size, x: x + 6 + dx,
          box: SpanBox.new(dy: BOARD_HEAD_DY + 3, w: 2, h: ROW_HEIGHT - 6))
        board_card_spans(card, x, size, -1, false, Palette.embed_band, Palette.link) do |j, spans|
          board_grow(grid, j + 2)
          grid[j + 1].concat(spans.reject { |s| s.action.try(&.starts_with?("board-card:")) })
        end
      end
    end
  end
end
