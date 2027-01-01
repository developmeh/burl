require "./app"

module Burl
  module UI
    # Plan 1009, slice BOARD-VIEW: dragging a board's cards and columns,
    # as frames B2, BD1, BD2 and BR3 draw it (Paul, review 1079: items 2,
    # 4 and 5, each "as drawn").
    #
    # - **A card to another column** (B2) rewrites its `col:` pair, the
    #   edit `BurlMd.move` names, and nothing else.
    # - **A card within its column** (BD1) moves its line and its subtasks'
    #   lines to just above the card it was dropped over, keeping each
    #   line's identity, as `BurlMd.reorder` names; its pair is untouched.
    # - **A column** (BD2), dragged by its name, rewrites only the heading's
    #   list of columns, as `BurlMd.order_columns` names.
    # - **The "+" target** after the last column (BR3) appears while a
    #   card is dragged. Releasing on it asks for the new column's name.
    #
    # On a headings board (plan 1009 slice 16) the gestures and what is
    # drawn are the same, and only what a drop writes differs: every drop
    # moves lines and rewrites none (Paul, REVIEW 1100 item 4: "As drawn:
    # every drop moves lines, none is rewritten"). A card goes to its new
    # lane as `BurlMd.move_to_lane` names, a lane moves with every line up
    # to the next one as `BurlMd.move_lane` names, and the "+" target
    # writes a new `{swimlane}` heading (app_board_name.cr).
    #
    # The gesture is the table row drag's (app_table_drag.cr), with its
    # traps: the drag holds its card or column by identity (the note, the
    # line's id, its text) and finds it again every frame, so a write
    # mid-drag or a note switch cannot hand it to whatever slid into its
    # place; a drop is taken on the release's edge only; Esc, or a release
    # away from the board, writes nothing. The gap a drag opens and the
    # line under the board are laid out with the board, since they change
    # only with the slot; the ghost and the old place follow the pointer,
    # so they are drawn over the grid.
    @[Part("window")]
    class App
      enum BoardDragKind
        Card
        Column
      end

      # Where a drag would drop. A card's: the board, the column, and the
      # line of the card it would go above, nil for the column's end; or
      # `fresh` for the "+" target. A column's: the board and the column
      # index it would go before, the column count for the end.
      record BoardSlot, board : Int32, column : Int32, before : Int32? = nil, fresh : Bool = false

      @board_press : BoardDragKind? = nil
      @board_press_x = 0
      @board_press_y = 0
      @board_drag : BoardDragKind? = nil
      @board_slot : BoardSlot? = nil
      # What is held: the note, the line's id in the buffer and its text
      # (a card's own line, or a column's board heading), and for a column
      # its name. Re-found every frame, never trusted as a position.
      @board_held : {Int64, String?, String, String?}? = nil
      # How many rows the held card spans, for the gap it opens.
      @board_drag_rows = 2
      # A script cannot move the pointer: a pinned drag draws its ghost at
      # the slot rather than under the mouse.
      @board_drag_pinned = false

      # Everything the board's layout reads that the note's text does not
      # say: the drag, the name field's text and caret (without them a
      # typed key reached the field and drew nothing until something else
      # moved), and each board's sideways scroll.
      alias BoardDragKey = {BoardDragKind?, {Int64, String?, String, String?}?, BoardSlot?, {String, Int32}?, Array({ {Int64, String}, Int32 })}

      private def board_drag_key : BoardDragKey
        naming = @board_naming.try { |e| {e.text, e.cursor.col} }
        {@board_drag, @board_held, @board_slot, naming, @board_scroll.to_a}
      end

      # Each board's sideways scroll in pixels, by note and board heading
      # line (`#board_scroll_key`)
      # (Paul, review 1098 item 2: "b with a scroll bar"; item 9a: "Build
      # it as drawn"). Only a board wider than its pane has one.
      @board_scroll = {} of {Int64, String} => Int32

      # A script's drag, which no pointer moves: held as *kind*, its ghost
      # drawn at its slot (app_board_script.cr).
      private def pin_board_drag!(kind : BoardDragKind) : Nil
        @board_drag = kind
        @board_drag_pinned = true
      end

      # Where a script's drag would drop.
      private def aim_board_drag!(slot : BoardSlot?) : Nil
        @board_slot = slot
      end

      # The held card or column let go of (app_board_name.cr, when a new
      # column's name is written or given up).
      private def forget_board_held! : Nil
        @board_held = nil
        @board_held_lane = nil
      end

      def board_dragging? : Bool
        !@board_drag.nil?
      end

      def cancel_board_drag : Nil
        @board_press = nil
        @board_drag = nil
        # A card being named keeps its identity until the name is written
        # or given up (`#cancel_board_naming`).
        @board_held = nil unless @board_naming
        @board_held_lane = nil
        @board_slot = nil
        @board_drag_pinned = false
      end

      # --- read by the layout ----------------------------------------------

      # Whether *line* of the body is the held line, by its id, or by its
      # text for a line with no id yet.
      private def board_held_line?(line : Int32) : Bool
        held = @board_held
        return false unless held && held[0] == @body_note_id && line < @body_editor.line_count
        id = held[1]
        id ? @body_editor.line_id(line) == id : @body_editor.line(line) == held[2]
      end

      private def board_card_dragged?(index : Int32, line : Int32) : Bool
        (@board_drag == BoardDragKind::Card || !@board_naming.nil?) && board_held_line?(line)
      end

      private def board_column_dragged?(board : BurlMd::Board, c : Int32) : Bool
        return false unless @board_drag == BoardDragKind::Column && board_held_line?(board.line)
        board_held_column(board) == c
      end

      # A held lane of a headings board, by its heading line's id and text,
      # since two lanes can share a name (burl-support's H1); nil otherwise.
      @board_held_lane : {String?, String}? = nil

      # The index in *board*'s columns of the held column: a headings
      # board's by its heading's line, a list board's by its name, which
      # its list keeps unique.
      private def board_held_column(board : BurlMd::Board) : Int32?
        if board.headings?
          lane = @board_held_lane
          return nil unless lane
          return board.columns.index { |c| (at = c.line) && board_line_is?(at, lane) }
        end
        name = @board_held.try(&.[3])
        name ? board.columns.index { |c| board_key(c.name) == board_key(name) } : nil
      end

      # A line with no id yet (one just typed) is matched by its text, the
      # rule a held card follows (`#board_held_line?`): two lanes whose
      # headings read alike, one of them still without an id, resolve to
      # the first. Accepted by burl-coordinator, 2026-11-01, on
      # burl-support's re-pass.
      private def board_line_is?(line : Int32, held : {String?, String}) : Bool
        return false unless line < @body_editor.line_count
        id = held[0]
        id ? @body_editor.line_id(line) == id : @body_editor.line(line) == held[1]
      end

      # How a column name is compared, as burl-md compares one.
      private def board_key(name : String) : String
        name.strip.gsub(/\s+/, "-").downcase
      end

      # The gap a card drag opens in column *c* of board *index* above the
      # card on *before* (nil: at the column's end), with B2's blue bar
      # over it; how many rows it adds.
      private def board_drop_gap(index : Int32, c : Int32, before : Int32?, grid : Array(Array(StyledSpan)),
                                 row : Int32, x : Int32, size : Int32) : Int32
        slot = @board_slot
        return 0 unless @board_drag == BoardDragKind::Card && slot
        return 0 if slot.fresh
        return 0 unless slot.board == index && slot.column == c && slot.before == before
        rows = @board_drag_rows
        board_grow(grid, row + rows)
        grid[row] << StyledSpan.new("", Palette.link, size, x: x, box: SpanBox.new(dy: 0, w: BOARD_COL_W, h: 3))
        rows
      end

      # BR3's "+" target, a narrow lane after the last column, while one of
      # this board's cards is dragged; outlined in blue as BR3 draws it.
      private def board_new_column_target(index : Int32, grid : Array(Array(StyledSpan)), x : Int32, size : Int32) : Nil
        return unless @board_drag == BoardDragKind::Card && board_held_board == index
        board_grow(grid, 4)
        left = x + 4
        fill = @board_slot.try(&.fresh) ? Palette.embed_band : Palette.background
        grid.each_with_index do |spans, k|
          last = k == grid.size - 1
          band = last ? ROW_HEIGHT - BOARD_CARD_GAP : ROW_HEIGHT
          spans.concat(board_box_band(left, BOARD_PLUS_W, band, k.zero?, last, fill, Palette.link, size))
          spans << StyledSpan.new("+", Palette.link, size, x: left + 5, dy: 2) if k.zero?
        end
      end

      BOARD_PLUS_W = 20

      # The index of the board the held card is on, read from this pass's
      # boards; nil when none holds it.
      private def board_held_board : Int32?
        @md_boards.each_value do |(i, board)|
          (board.columns.flat_map(&.cards)).each { |card| return i if board_held_line?(card.line) }
        end
        nil
      end

      # The line under a board while something on it is dragged: B2's, BD1's,
      # BD2's and BR3's words.
      private def append_board_drag_line(lines : Array(StyledLine), index : Int32, size : Int32, indent : Int32) : Nil
        text = board_drag_text(index)
        return unless text
        small = {size - 2, 10}.max
        lines << StyledLine.new([] of StyledSpan, indent)
        lines << StyledLine.new([StyledSpan.new(text, Palette.muted, small, x: 0)], indent)
      end

      private def board_drag_text(index : Int32) : String?
        found = @md_boards.values.find { |(i, _)| i == index }
        return nil unless found
        board = found[1]
        return BOARD_NAME_LINE if @board_naming && board_held_board == index
        case @board_drag
        when BoardDragKind::Card
          return nil unless board_held_board == index
          slot = @board_slot
          return "moving 1 card - release over the board to drop, Esc to cancel" unless slot
          return "moving 1 card to a new column - release to name it, Esc to cancel" if slot.fresh
          column = board.columns[slot.column]?
          return nil unless column
          held = column.cards.find { |k| board_held_line?(k.line) }
          above = slot.before.try { |b| column.cards.find { |k| k.line == b } }
          if held
            others = column.cards.reject { |k| k.line == held.line }
            where = above ? %( above "#{above.text}") : (others.last?.try { |k| %( below "#{k.text}") } || "")
            %(moving 1 card#{where} in #{column.name} - release to drop, Esc to cancel)
          else
            where = above ? %(, above "#{above.text}") : ""
            %(moving 1 card to #{column.name}#{where} - release to drop, Esc to cancel)
          end
        when BoardDragKind::Column
          return nil unless @board_held && board_held_line?(board.line)
          name = board_held_column(board).try { |i| board.columns[i].name } || ""
          slot = @board_slot
          return %(moving column "#{name}" - release over the board to drop, Esc to cancel) unless slot
          where = if before = board.columns[slot.column]?
                    %(before "#{before.name}")
                  else
                    %(after "#{board.columns.last.name}")
                  end
          %(moving column "#{name}" #{where} - release to drop, Esc to cancel)
        end
      end

      # Each board this pass drew, its columns with their cards in drawn
      # order. Asks for the body first, so a spec with no frame between gets
      # the boards as they read now.
      def boards_summary : String
        return "" unless @body_format == "markdown" && structured_body_lines
        drawn_boards_text
      end

      # The manifest's `boards` and `board_drag`: off the boards the
      # photographed frame drew (`@md_boards`, while `@body_drawn` says the
      # structured view was drawn), never by asking `#structured_body_lines`
      # again. The manifest runs after the database has closed, and that
      # memo's key can move by then, so asking it recomputes the body and
      # reads the notebook on a new connection, which raised while it was
      # away (plan 430's audit; decorate-away-bound).
      def manifest_boards_summary : String
        return "" if @body_format != "markdown" || @body_drawn.empty?
        drawn_boards_text
      end

      def manifest_board_drag_summary : String
        return "" if (@board_drag.nil? && !@board_naming) || @body_drawn.empty?
        drawn_board_drag_text
      end

      private def drawn_boards_text : String
        @md_boards.values.sort_by!(&.[0]).map do |(_, board)|
          parts = board.columns.map { |c| "#{c.name}[#{c.cards.map(&.text).join("; ")}]" }
          parts.empty? ? "(no columns)" : parts.join(" ")
        end.join(" || ")
      end

      private def drawn_board_drag_text : String
        @md_boards.values.sort_by!(&.[0]).each do |(i, _)|
          text = board_drag_text(i)
          return text if text
        end
        ""
      end

      # --- finding things on screen ----------------------------------------

      # The geometry of the board the held card or column is on, and for a
      # card its place, found again in this frame's layout.
      private def board_held_geo : {BoardGeo, BoardCardGeo?}?
        structured_body_lines
        @board_geo.each do |geo|
          case @board_drag || @board_press || (@board_naming ? BoardDragKind::Card : nil)
          when BoardDragKind::Card
            card = geo.cards.find { |k| board_held_line?(k.line) }
            return {geo, card} if card
          when BoardDragKind::Column
            return {geo, nil} if board_held_line?(geo.line)
          end
        end
        nil
      end

      private def board_geo_of_card(ordinal : Int32) : {BoardGeo, BoardCardGeo}?
        @board_geo.each do |geo|
          card = geo.cards.find { |k| k.ordinal == ordinal }
          return {geo, card} if card
        end
        nil
      end

      # The board and column a column ordinal names.
      private def board_geo_of_column(ordinal : Int32) : {BoardGeo, Int32}?
        found = @board_column_ordinals[ordinal]?
        return nil unless found
        geo = @board_geo.find { |g| g.index == found[0] }
        geo ? {geo, found[1]} : nil
      end

      private def board_row_y(line : Int32) : Int32
        (line - @body_scroll.offset) * ROW_HEIGHT + body_text_top
      end

      # The slot a release at (*mx*, *my*) would drop the held card at, or
      # nil away from the board: in any column, the card it is above by
      # the middles of that column's cards where they sit with no gap.
      # Over another column too (Paul, review 1098 item 1: "under the
      # pointer; the pair is written and the card's lines move there").
      private def board_card_slot_at(mx : Int32, my : Int32) : BoardSlot?
        held = board_held_geo
        return nil unless held && (card = held[1])
        geo = held[0]
        left = body_text_x + geo.indent
        at = (my - body_text_top) / ROW_HEIGHT.to_f + @body_scroll.offset
        return nil unless geo.header - 1 <= at <= geo.bottom + 1
        dx = mx - left
        return nil if geo.total > geo.avail && !(0 <= dx < geo.avail)
        plus = geo.col_x.last + BOARD_COL_W
        return BoardSlot.new(geo.index, geo.columns.size, fresh: true) if plus <= dx <= plus + 4 + BOARD_PLUS_W + 8
        c = geo.col_x.index { |x| x - BOARD_COL_GAP // 2 <= dx < x + BOARD_COL_W + BOARD_COL_GAP // 2 }
        return nil unless c
        board_card_slot(geo, card, c, at)
      end

      private def board_card_slot(geo : BoardGeo, card : BoardCardGeo, c : Int32, at : Float64?) : BoardSlot
        others = geo.cards.select { |k| k.column == c && k.line != card.line }
        # Above a card when the pointer is above its box's middle, the gap
        # under the box not counted (a real display found the old middle,
        # the row band's, 6px high on a one-line card).
        before = at ? others.find { |k| k.natural + (k.rows * ROW_HEIGHT - BOARD_CARD_GAP) / 2.0 / ROW_HEIGHT > at } : nil
        BoardSlot.new(geo.index, c, before.try(&.line))
      end

      # The column a release at (*mx*, *my*) would drop the held column
      # before: how many column middles are left of the pointer.
      private def board_column_slot_at(mx : Int32, my : Int32) : BoardSlot?
        held = board_held_geo
        return nil unless held
        geo = held[0]
        at = (my - body_text_top) / ROW_HEIGHT.to_f + @body_scroll.offset
        return nil unless geo.header - 1 <= at <= geo.bottom + 1
        dx = mx - (body_text_x + geo.indent)
        return nil if geo.total > geo.avail && !(0 <= dx < geo.avail)
        right = geo.col_x.last + BOARD_COL_W
        return nil unless -BOARD_COL_GAP <= dx <= right + BOARD_COL_GAP
        BoardSlot.new(geo.index, geo.col_x.count { |x| x + BOARD_COL_W / 2 < dx })
      end

      # --- the gesture ------------------------------------------------------

      # One frame of a board drag's mouse: true when it consumed the frame.
      # A press on a card's box or a column's name is the first frame of a
      # possible drag; one that never moves writes nothing. The second
      # press of a double click on a card opens its line instead.
      def handle_board_mouse(mx : Int32, my : Int32) : Bool
        if @body_format != "markdown" || editing_body?
          cancel_board_drag if @board_press
          return false
        end
        if bar = @board_bar
          if Raylib::MouseButton::Left.down?
            board_bar_drag!(bar[0], mx - bar[1])
          else
            release_board_bar!
          end
          return true
        end
        if Raylib::MouseButton::Left.pressed? && in_body_pane?(mx, my)
          action = body_action_at(mx, my)
          return false unless action
          if n = action.lchop?("board-scroll:").try(&.to_i?)
            press_board_bar!(n, mx)
            return true
          end
          if n = action.lchop?("board-card:").try(&.to_i?)
            return true unless board_hold_card(n)
            if double_click?(action)
              cancel_board_drag
              open_board_card!(n)
              # The rest of this press is the editor's now, and a hold it
              # did not place would extend a selection from the card's
              # line to the pointer (found on a real display: the line and
              # half the next selected, the caret mid-word).
              consume_body_press!
              return true
            end
            @board_press = BoardDragKind::Card
          elsif n = action.lchop?("board-column:").try(&.to_i?)
            return true unless board_hold_column(n)
            @board_press = BoardDragKind::Column
          else
            return false
          end
          @board_press_x = mx
          @board_press_y = my
          return true
        end
        return false unless kind = @board_press
        unless board_held_geo
          cancel_board_drag
          return true
        end
        if Raylib::MouseButton::Left.down?
          if @board_drag.nil? &&
             ((mx - @board_press_x).abs > DRAG_THRESHOLD_PX || (my - @board_press_y).abs > DRAG_THRESHOLD_PX)
            @board_drag = kind
          end
          if @board_drag
            board_edge_frame!(mx) if kind.card?
            @board_slot = kind.card? ? board_card_slot_at(mx, my) : board_column_slot_at(mx, my)
          end
          return true
        end
        if Raylib::MouseButton::Left.released? && @board_drag && (slot = @board_slot)
          drop_board!(slot)
        end
        cancel_board_drag
        true
      end

      # Hold the card whose box is *ordinal*: its identity, and the rows
      # it spans. False when no board drew it.
      private def board_hold_card(ordinal : Int32) : Bool
        found = board_geo_of_card(ordinal)
        note = @body_note_id
        return false unless found && note
        line = found[1].line
        return false unless line < @body_editor.line_count
        @board_held = {note, @body_editor.line_id(line), @body_editor.line(line), nil}
        @board_drag_rows = found[1].rows
        true
      end

      # A double click on card *ordinal*'s words (Paul, review 1098 item 7:
      # "double click to B", B being "open the source view at the card's
      # line"): the note's text, with the caret at the start of the card's
      # line. Refused on the editor's own terms, as a `burl://` link to a
      # line is (app_burl_links.cr): an archived or held note stays read.
      # The editor is entered by the "edit-body" action, which owns the
      # mode, and the caret then moved from where that action puts it.
      private def open_board_card!(ordinal : Int32) : Nil
        found = board_geo_of_card(ordinal)
        return unless found
        return if editor_refused?
        @actions["edit-body"].call
        return unless editing_body?
        line = found[1].line.clamp(0, {@body_editor.line_count - 1, 0}.max)
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line, 0))
      end

      private def board_hold_column(ordinal : Int32) : Bool
        found = board_geo_of_column(ordinal)
        note = @body_note_id
        return false unless found && note
        geo, c = found
        return false unless geo.line < @body_editor.line_count
        @board_held = {note, @body_editor.line_id(geo.line), @body_editor.line(geo.line), geo.columns[c]}
        lane = @md_boards.values.find { |(i, _)| i == geo.index }.try { |(_, b)| b.columns[c]?.try(&.line) }
        @board_held_lane = lane && lane < @body_editor.line_count ? {@body_editor.line_id(lane), @body_editor.line(lane)} : nil
        true
      end

      # The drop: one write, through burl-md, as one undo entry; nothing
      # when burl-md makes no edit, and its refusal said in the footer.
      def drop_board!(slot : BoardSlot) : Nil
        return unless @body_format == "markdown"
        return if editing_body?
        return unless @body_note_id
        if slot.fresh
          # The name field is the first half of a write, so it asks the
          # gate the write would (burl-support2, on lane-quitspecs): a
          # notebook replaced on disk or held elsewhere opens no field.
          return if gesture_refused?("move a card") # rule:boardnamegate
          begin_board_naming!
          return
        end
        source = body_text
        board = BurlMd.boards(source)[slot.board]?
        return unless board
        return drop_on_lanes!(source, board, slot) if board.headings?
        case @board_drag
        when BoardDragKind::Card
          card = board.columns.flat_map(&.cards).find { |k| board_held_line?(k.line) }
          column = board.columns[slot.column]?
          return unless card && column
          if column.cards.any? { |k| k.line == card.line }
            before = slot.before.try { |b| column.cards.find { |k| k.line == b } }
            shift = BurlMd.reorder(source, board, card, before)
            return unless shift
            return if gesture_refused?("move a card")
            board_write! { @body_editor.move_lines(shift.from, shift.count, shift.to) }
          else
            before = slot.before.try { |b| column.cards.find { |k| k.line == b } }
            placement = BurlMd.place(source, board, card, column.name, before)
            return if gesture_refused?("move a card")
            rows = placement.edits.map { |e| {e.line, e.after} }
            shift = placement.shift || BurlMd::Shift.new(card.line, card.last - card.line + 1, card.line)
            board_write! { @body_editor.rewrite_and_move_lines(rows, shift.from, shift.count, shift.to) }
          end
        when BoardDragKind::Column
          name = @board_held.try(&.[3])
          return unless name
          names = board.columns.map(&.name)
          from = names.index { |n| board_key(n) == board_key(name) }
          return unless from
          moving = names.delete_at(from)
          names.insert(slot.column > from ? slot.column - 1 : slot.column, moving)
          board_write_edits!(BurlMd.order_columns(source, board, names), "move a column")
        end
      rescue error : BurlMd::Error
        say_refusal!(error.message || "")
      end

      # A drop on a headings board: lines moved, none rewritten, as one
      # undo entry; nothing when burl-md says nothing would change.
      private def drop_on_lanes!(source : String, board : BurlMd::Board, slot : BoardSlot) : Nil
        case @board_drag
        when BoardDragKind::Card
          card = board.columns.flat_map(&.cards).find { |k| board_held_line?(k.line) }
          column = board.columns[slot.column]?
          return unless card && column
          before = slot.before.try { |b| column.cards.find { |k| k.line == b } }
          board_move_lines!(BurlMd.move_to_lane(source, board, card, column, before), "move a card")
        when BoardDragKind::Column
          lane = board_held_column(board).try { |i| board.columns[i] }
          return unless lane
          board_move_lines!(BurlMd.move_lane(source, board, lane, board.columns[slot.column]?), "move a column")
        end
      end

      private def board_move_lines!(shift : BurlMd::Shift?, verb : String) : Nil
        return unless shift
        return if gesture_refused?(verb)
        board_write! { @body_editor.move_lines(shift.from, shift.count, shift.to) }
      end

      private def board_write_edits!(edits : Array(BurlMd::Edit), verb : String) : Nil
        return if edits.empty?
        return if gesture_refused?(verb)
        board_write! { @body_editor.replace_lines(edits.map { |e| {e.line, e.after} }) }
      end

      private def board_write!(& : -> Bool) : Nil
        before = body_text
        return unless yield
        sync_rich_spans!(before, body_text)
        @body_autosaver.edited
        flush_body_or_defer!
      end

      # --- drawing over the grid ---------------------------------------------

      # B2/BD1: the held card's old place as a dashed outline and the card
      # following the pointer; BD2: the held column outlined, a blue bar
      # where it would land and its name following the pointer. After
      # `#draw_structured`, from `#draw_body_pane`.
      def draw_board_drag : Nil
        return unless @board_drag || @board_naming
        held = board_held_geo
        return unless held
        geo = held[0]
        left = body_text_x + geo.indent
        # A board scrolled sideways cuts its outlines where it cuts its lanes;
        # the ghost, which follows the pointer, is not cut.
        clipped = geo.total > geo.avail
        scissor_body_band({left, left + geo.avail}) if clipped
        if card = held[1]
          x = left + geo.col_x[card.column]
          height = card.rows * ROW_HEIGHT - BOARD_CARD_GAP
          draw_dashed_box(x, board_row_y(card.top), BOARD_COL_W, height)
          scissor_body_band(nil) if clipped
          # While it is named, the card is drawn in the new lane instead.
          unless @board_naming
            gx, gy = board_ghost_at(geo, card, left)
            draw_board_card_ghost(card.line, gx, gy, height)
          end
        else
          draw_board_column_drag(geo, left)
          scissor_body_band(nil) if clipped
        end
      end

      # Where the ghost card is drawn: under a script, just inside the gap
      # or the "+" target it is held over; under a mouse, at the pointer.
      private def board_ghost_at(geo : BoardGeo, card : BoardCardGeo, left : Int32) : {Int32, Int32}
        slot = @board_slot
        if @board_drag_pinned && slot
          # BR3 draws the card reaching into the target from its left.
          if slot.fresh
            return {left + geo.col_x.last + BOARD_COL_W + 4 - 170, board_row_y(geo.header) + 50}
          end
          y = board_gap_top(geo, slot)
          return {left + geo.col_x[slot.column] + 10, board_row_y(y) + 8} if y
        end
        {Raylib.get_mouse_x - BOARD_COL_W // 2, Raylib.get_mouse_y - ROW_HEIGHT // 2}
      end

      # The grid line the open gap starts on: just under the last card
      # above it, or the column's first card row.
      private def board_gap_top(geo : BoardGeo, slot : BoardSlot) : Int32?
        cards = geo.cards.select { |k| k.column == slot.column }
        if before = slot.before
          cards.find { |k| k.line == before }.try { |k| k.top - @board_drag_rows }
        else
          last = cards.reject { |k| board_held_line?(k.line) }.max_by?(&.top)
          last ? last.top + last.rows : geo.header + 1
        end
      end

      private def draw_board_card_ghost(line : Int32, x : Int32, y : Int32, height : Int32) : Nil
        card = @md_boards.values.flat_map { |(_, b)| b.columns.flat_map(&.cards) }.find { |k| k.line == line }
        return unless card
        size = @settings.font_size
        Raylib.draw_rectangle(x - 1, y - 1, BOARD_COL_W + 2, height + 2, Palette.link)
        Raylib.draw_rectangle(x, y, BOARD_COL_W, height, Palette.embed_band)
        draw_text(card.checked? ? "[x]" : "[ ]", x + BOARD_MARK_X, y + BOARD_TEXT_DY + 2, size, Palette.marker)
        board_card_rows(card.text, size).each_with_index do |row, j|
          draw_text(row, x + BOARD_TEXT_X, y + BOARD_TEXT_DY + 2 + j * ROW_HEIGHT, size, Palette.text)
        end
      end

      private def draw_board_column_drag(geo : BoardGeo, left : Int32) : Nil
        board = @md_boards.values.find { |(i, _)| i == geo.index }.try(&.[1])
        c = board.try { |b| board_held_column(b) }
        return unless c
        name = geo.columns[c]
        # From just above the column's name, which sits BOARD_HEAD_DY above
        # its row, as BD2 draws the outline.
        top = board_row_y(geo.header) + BOARD_HEAD_DY - 2
        height = (geo.bottom - geo.header) * ROW_HEIGHT - BOARD_HEAD_DY + 2
        draw_dashed_box(left + geo.col_x[c] - 4, top, BOARD_COL_W + 8, height)
        if slot = @board_slot
          bar = slot.column < geo.col_x.size ? geo.col_x[slot.column] - BOARD_COL_GAP // 2 : geo.col_x.last + BOARD_COL_W + BOARD_COL_GAP // 2
          Raylib.draw_rectangle(left + bar - 1, top, 3, height, Palette.link)
        end
        size = @settings.font_size
        cards = geo.cards.count { |k| k.column == c }.to_s
        w = measure_text(name, size, Fonts::Face::Bold) + 12 + measure_text(cards, size) + 16
        gx, gy = if @board_drag_pinned && (slot = @board_slot)
                   bar = slot.column < geo.col_x.size ? geo.col_x[slot.column] : geo.col_x.last + BOARD_COL_W
                   {left + bar + 20, top + 24}
                 else
                   {Raylib.get_mouse_x - w // 2, Raylib.get_mouse_y - ROW_HEIGHT // 2}
                 end
        Raylib.draw_rectangle(gx - 1, gy - 1, w + 2, ROW_HEIGHT + 4, Palette.link)
        Raylib.draw_rectangle(gx, gy, w, ROW_HEIGHT + 2, Palette.embed_band)
        draw_text(name, gx + 8, gy + 3, size, Palette.heading, Fonts::Face::Bold)
        draw_text(cards, gx + 8 + measure_text(name, size, Fonts::Face::Bold) + 12, gy + 3, size, Palette.heading, Fonts::Face::Bold)
      end
    end
  end
end
