require "./app"
require "./app_board_drag"
require "./app_board_name"
require "./app_board_scroll"
require "./app_board_script"

module Burl
  module UI
    # Plan 1009, slice BOARD-VIEW: a kanban board in the reading view, as
    # frames B1 and BR1-BR7 draw it (review 1010 item 5 and review 1079,
    # approved by Paul 2026-10-31 and 2026-11-01).
    #
    # A heading marked `{board}` or `{board: Todo, Doing, Done}` is drawn
    # with its marker hidden behind a muted `board` tag, as a question's
    # heading is (app_question.cr), and under it the board: each column a
    # lane with its name, its card count and a rule, and each card a box
    # holding the task's `[ ]` marker, its words and a count of its own
    # subtasks. burl-md reads the board (`BurlMd.boards`); this file only
    # draws what it read. The cards' list items are left out of the
    # section's text, so a card is drawn once, on the board.
    #
    # A card's words are drawn as written, markup and all (BR4: a `col:`
    # in a code span is the card's words, "with that text as written").
    # A click on its `[ ]` ticks it, through the task toggle every other
    # markdown checkbox uses. The drags are app_board_drag.cr's.
    class App
      # The lane geometry the frames were drawn with
      # (`make-board-frames.pl` on review 1079): a column's width, the
      # gap between two, and where a card's marker and words start.
      BOARD_COL_W   = 196
      BOARD_COL_GAP =  14
      BOARD_MARK_X  =   8
      BOARD_TEXT_X  =  36
      # A card's words sit this far under the top of their row, and its
      # box ends this far above the bottom of its last row, which leaves
      # the frames' 10px between two cards.
      BOARD_TEXT_DY  =  6
      BOARD_CARD_GAP = 10
      # A column's name sits this far above its row's usual place, and its
      # rule this far under the row's top, so the rule clears the name's
      # descenders and the first card starts 8px under it (B1 draws 10px;
      # a card's box starts on its row's top, so the rule moves instead).
      BOARD_HEAD_DY = -6
      BOARD_RULE_DY = 14

      # A board with no columns (BR7), worded for the headings form, the
      # only one that shows it in practice: a list board names a column
      # (Paul, 2026-11-01, REVIEW 1119 item 2: "B: headings form only").
      BOARD_EMPTY_TEXT = "No columns yet. Mark a heading under this one {swimlane} to make one."

      # Where one board's cards and columns were laid out by the pass that
      # drew them. `top` is the card's first grid line, `rows` how many it
      # spans; `header` the grid line of the column names and `bottom` the
      # first after the last card row.
      record BoardCardGeo, ordinal : Int32, column : Int32, line : Int32, top : Int32, rows : Int32, natural : Int32
      # `scroll` is how far the board is scrolled sideways, `total` its
      # width unscrolled and `avail` the pane's width for it; `total >
      # avail` is a board with a scroll bar. `col_x` is already scrolled.
      record BoardGeo, index : Int32, line : Int32, indent : Int32, header : Int32, bottom : Int32,
        col_x : Array(Int32), columns : Array(String), cards : Array(BoardCardGeo),
        scroll : Int32 = 0, total : Int32 = 0, avail : Int32 = 0

      # This pass's boards keyed by their heading's 0-based line, each with
      # its index in the body, and every card's line. Armed by
      # `#arm_boards!` for each `#markdown_lines` pass.
      @md_boards = {} of Int32 => {Int32, BurlMd::Board}
      # Each `{table}` heading by its line (RL9a), read as the boards are.
      @md_named_tables = {} of Int32 => BurlMd::NamedTable
      @md_board_card_lines = Set(Int32).new
      # The lines of every headings board's `{swimlane}` headings: each is
      # drawn as its column's name, not as a heading.
      @md_board_lane_lines = Set(Int32).new
      # The level of the board heading whose section the top-level walk is
      # in, or nil outside one.
      @md_board_section : Int32? = nil
      @board_geo = [] of BoardGeo
      # Every card and column drawn this pass, in order: an ordinal is an
      # index, as a table cell's is.
      @board_card_ordinals = [] of {Int32, Int32}
      @board_column_ordinals = [] of {Int32, Int32}

      def self.board_card_action(ordinal : Int32) : String
        "board-card:#{ordinal}"
      end

      def self.board_column_action(ordinal : Int32) : String
        "board-column:#{ordinal}"
      end

      private def arm_boards!(source : String) : Nil
        @md_boards = {} of Int32 => {Int32, BurlMd::Board}
        @md_named_tables = BurlMd.named_tables(source).to_h { |t| {t.line, t} }
        @md_board_card_lines = Set(Int32).new
        @md_board_lane_lines = Set(Int32).new
        @md_board_pending = nil
        @md_board_section = nil
        @board_geo = [] of BoardGeo
        @board_card_ordinals = [] of {Int32, Int32}
        @board_column_ordinals = [] of {Int32, Int32}
        BurlMd.boards(source).each_with_index do |board, i|
          @md_boards[board.line] = {i, board}
          board.columns.flat_map(&.cards).each { |c| @md_board_card_lines << c.line }
          board.columns.each { |c| c.line.try { |at| @md_board_lane_lines << at } }
        end
      end

      # The named table whose heading `node` is (RL9a); nil inside an embed
      # card, as a board's is.
      private def named_table_at_heading(node : Markdown::Node) : BurlMd::NamedTable?
        return nil if @md_embedding || @md_named_tables.empty?
        start = first_source_start(node)
        return nil unless start && start >= 0
        @md_named_tables[@md_source[0, start].count('\n')]?
      end

      # The board whose heading `node` is, with its index; nil inside an
      # embed card, which draws another note's line as that note has it.
      private def board_at_heading(node : Markdown::Node) : {Int32, BurlMd::Board}?
        return nil if @md_embedding || @md_boards.empty?
        start = first_source_start(node)
        return nil unless start && start >= 0
        @md_boards[@md_source[0, start].count('\n')]?
      end

      # A board whose heading is drawn and whose lanes wait for the walk to
      # reach its first card, with the indent they will draw at (Paul,
      # review 1098 item 3: "text before the first card above the board,
      # the rest below").
      @md_board_pending : {BurlMd::Board, {Int32, BurlMd::Board}, Int32}? = nil

      # Under its heading, a board with nothing to wait for draws at once;
      # one with cards or lanes waits, so the section's text before its
      # first card, or before a headings board's first lane, draws between
      # the heading and the board (on a headings board, the checklist
      # above the first lane: REVIEW 1100 item 3, B).
      private def defer_board(lines : Array(StyledLine), found : {Int32, BurlMd::Board}, indent : Int32) : Nil
        if board_anchor_line(found[1])
          @md_board_pending = {found[1], found, indent}
        else
          append_board(lines, found, indent)
        end
      end

      # The line a waiting board is drawn at: a headings board's first
      # lane heading, or a list board's first card.
      private def board_anchor_line(board : BurlMd::Board) : Int32?
        return board.columns.first?.try(&.line) if board.headings?
        board.columns.flat_map(&.cards).min_of?(&.line)
      end

      # One top-level block of the reading view's walk, before it is drawn:
      # a waiting board drawn first if this block holds or passes its first
      # card, then the block as the board's section draws it
      # (`#board_section_block`), nil when nothing of it is left to draw.
      # A waiting board is always drawn by the block holding its first
      # card or lane heading: every card is a task item of some top-level
      # list, a list is placed by its items' own lines as well as its
      # leaves' ranges, and a heading by its text, so nothing is left
      # waiting at the note's end.
      private def board_walk!(lines : Array(StyledLine), block : Markdown::Node) : Markdown::Node?
        flush_board_before!(lines, block)
        board_section_block(block)
      end

      # Draws the waiting board if *block* holds its first card, ends at or
      # after that card's line, or is a heading that ends its section.
      private def flush_board_before!(lines : Array(StyledLine), block : Markdown::Node) : Nil
        pending = @md_board_pending
        return unless pending
        board, found, indent = pending
        last = last_source_end(block).try { |e| @md_source[0, e].count('\n') }
        first = board_anchor_line(board).not_nil!
        ends = Markdown.heading?(block) && (block.heading_level <= board.level || board_at_heading(block))
        return unless ends || (last && last >= first) || list_reaches?(block, first)
        @md_board_pending = nil
        append_board(lines, found, indent)
      end

      # Whether *block* is a list one of whose task items is at or after
      # line *first*. Read off the items' own lines, which every item has:
      # a card whose words are only raw HTML has no leaf with a range, so
      # `#last_source_end` cannot place its list (burl-support's V1).
      private def list_reaches?(block : Markdown::Node, first : Int32) : Bool
        Markdown.list?(block) && block.children.any? { |i| i.tasklist_item? && i.tasklist_item_line - 1 >= first }
      end

      # Where *node*'s last leaf ends in the source, as `#first_source_start`
      # finds where its first begins; a container carries no range itself.
      private def last_source_end(node : Markdown::Node) : Int32?
        return node.source_end if node.source_end >= 0
        node.children.reverse_each do |child|
          if found = last_source_end(child)
            return found
          end
        end
        nil
      end

      # A top-level block as the reading view draws it while a board's
      # section is open: the same block, a list with its cards taken out
      # (they are on the board), nil for a list that held only cards, or
      # nil for a lane's `{swimlane}` heading, which the board draws as
      # its column's name. A sub-heading without the marker is drawn,
      # below the board, as prose (REVIEW 1117 item 4). The section ends
      # where burl-md's does, at a heading of the board's level or higher,
      # or at another board's heading.
      private def board_section_block(block : Markdown::Node) : Markdown::Node?
        if Markdown.heading?(block)
          level = block.heading_level
          board = board_at_heading(block)
          if (open = @md_board_section) && (level <= open || board)
            @md_board_section = nil
          end
          @md_board_section = board[1].level if board
          return nil if @md_board_section && board_lane_heading?(block)
          return block
        end
        return block unless @md_board_section && Markdown.list?(block)
        kids = block.children.reject do |item|
          item.tasklist_item? && @md_board_card_lines.includes?(item.tasklist_item_line - 1)
        end
        return block if kids.size == block.children.size
        kids.empty? ? nil : block.with_children(kids)
      end

      # Whether *heading* is one of this pass's lanes. Asked only by the
      # top-level walk (`#board_section_block`), never while an embed card
      # lays out another note's line, which goes through `#append_block`
      # alone; so, unlike `#board_at_heading`, it needs no embed guard (a
      # mutant without one changed nothing, lane-boardheadings' U8).
      private def board_lane_heading?(heading : Markdown::Node) : Bool
        return false if @md_board_lane_lines.empty?
        start = first_source_start(heading)
        !start.nil? && start >= 0 && @md_board_lane_lines.includes?(@md_source[0, start].count('\n'))
      end

      # `node` without its `{board}` marker: the reading view hides it, as
      # it hides a question's, and the source view keeps it.
      private def without_board_marker(node : Markdown::Node) : Markdown::Node
        last = node.children.last?
        return node unless last && last.type.text?
        cut = last.literal.sub(/[ \t]*\{(?:board(?::[^{}]*)?|table)\}\z/, "")
        return node if cut == last.literal
        kids = node.children.dup
        kids[-1] = last.with_literal(cut)
        node.with_children(kids)
      end

      # The board under its heading: a blank row, then its lanes; or, with
      # no column to draw, BR7's sentence.
      private def append_board(lines : Array(StyledLine), found : {Int32, BurlMd::Board}, indent : Int32) : Nil
        index, board = found
        size = @settings.font_size
        lines << StyledLine.new([] of StyledSpan, indent)
        if board.columns.empty?
          append_board_empty(lines, board, size, indent)
          return
        end
        header = lines.size
        geo_cards = [] of BoardCardGeo
        natural = board.columns.map_with_index { |_, c| c * (BOARD_COL_W + BOARD_COL_GAP) }
        total = board_total_width(index, natural)
        avail = body_text_width - indent
        scroll = board_scroll_for(index, total, avail)
        col_x = natural.map { |x| x - scroll }
        head = [] of StyledSpan
        board.columns.each_with_index do |column, c|
          ordinal = @board_column_ordinals.size
          @board_column_ordinals << {index, c}
          head.concat(board_column_header(column, col_x[c], size, ordinal, board_column_dragged?(board, c)))
        end
        # The grid's first row is the header, so its line is `header`.
        # Row 0 is the column names; a card's rows follow. A drag may open
        # a gap in a column (B2, BD1), counted in `row` and not in
        # `natural`, which is where the card is with no gap: the drag finds
        # its slot by `natural`, so the gap opening cannot move the slot.
        grid = [head]
        board.columns.each_with_index do |column, c|
          row = 1
          natural = 1
          column.cards.each do |card|
            row += board_drop_gap(index, c, card.line, grid, row, col_x[c], size)
            ordinal = @board_card_ordinals.size
            @board_card_ordinals << {index, card.line}
            rows = board_card_spans(card, col_x[c], size, ordinal, board_card_dragged?(index, card.line)) do |j, spans|
              board_grow(grid, row + j + 1)
              grid[row + j].concat(spans)
            end
            # A dragged card yields no spans, but its old place keeps its
            # rows, which the dashed outline is drawn over: without them a
            # held last card's outline ran into the line under the board.
            board_grow(grid, row + rows)
            geo_cards << BoardCardGeo.new(ordinal, c, card.line, header + row, rows, header + natural)
            row += rows
            natural += rows
          end
          board_drop_gap(index, c, nil, grid, row, col_x[c], size)
        end
        board_new_column_target(index, grid, col_x.last + BOARD_COL_W, size)
        board_name_lane(index, board, grid, col_x.last + BOARD_COL_W + BOARD_COL_GAP, size)
        clip = total > avail ? {0, avail} : nil
        grid.each { |spans| lines << StyledLine.new(spans, indent, clip) }
        bottom = lines.size
        @board_geo << BoardGeo.new(index, board.line, indent, header, bottom, col_x, board.columns.map(&.name), geo_cards,
          scroll, total, avail)
        append_board_scrollbar(lines, index, scroll, total, avail, size, indent) if clip
        append_board_drag_line(lines, index, size, indent)
      end

      # How wide board *index* is with nothing scrolled: its lanes, the "+"
      # target while one of its cards is held, and the name lane while a
      # new column is named (frame board-scrollbar-drag-at-edge-1280).
      private def board_total_width(index : Int32, natural : Array(Int32)) : Int32
        width = natural.last + BOARD_COL_W
        held_here = board_held_board == index
        width += 4 + BOARD_PLUS_W if held_here && @board_drag == BoardDragKind::Card
        width += BOARD_COL_GAP + BOARD_COL_W if held_here && @board_naming
        width
      end

      # Board *index*'s sideways scroll, clamped to what it can scroll; 0
      # for a board that fits.
      private def board_scroll_for(index : Int32, total : Int32, avail : Int32) : Int32
        key = board_scroll_key(index)
        return 0 unless key
        drawn = total > avail ? (@board_scroll[key]? || 0).clamp(0, total - avail) : nil
        settle_board_scroll_at!(key, drawn)
        drawn || 0
      end

      # Where board *index*'s scroll is kept: its note and its heading's
      # words without the marker, counted among boards so titled, so a
      # board added or removed above it does not hand it another board's
      # scroll, as keying by index did (burl-support's L1), and a column
      # drag, which rewrites only the marker, keeps it. Not the heading
      # line's id: a line has none until the note is first written, so
      # the key changed under a board as the name field's Enter saved it
      # (the markdown-board-name-made render found it). Accepted: two boards
      # with one title share the counting, so a same-titled board added
      # above a scrolled one still hands it its neighbour's scroll
      # (burl-support, on the L1 fix).
      private def board_scroll_key(index : Int32) : {Int64, String}?
        note = @body_note_id
        return nil unless note
        titles = @md_boards.values.sort_by!(&.[0]).map { |(i, b)| {i, board_title(b)} }
        mine = titles.find { |(i, _)| i == index }
        return nil unless mine
        nth = titles.count { |(i, t)| i < index && t == mine[1] }
        {note, "#{mine[1]}\u0000#{nth}"}
      end

      private def board_title(board : BurlMd::Board) : String
        (@md_source.split('\n')[board.line]? || "").sub(/[ \t]*\{board(?::[^{}]*)?\}\s*\z/, "")
      end

      BOARD_BAR_H  = 6
      BOARD_BAR_DY = 6
      # The thumb never shrinks below this, so it stays something to grab.
      BOARD_THUMB_MIN = 20

      # Where the thumb sits on a bar *avail* wide: its x and width.
      private def board_thumb(scroll : Int32, total : Int32, avail : Int32) : {Int32, Int32}
        w = {avail * avail // total, BOARD_THUMB_MIN}.max.clamp(0, avail)
        room = total - avail
        x = room > 0 ? (scroll.to_i64 * (avail - w) // room).to_i32 : 0
        {x, w}
      end

      # Frames board-scrollbar-960 and -960-scrolled (Paul, review 1098 item
      # 9a: "Build it as drawn"): the note pane's bar on its side, under
      # the board, in `#draw_panel_scrollbar`'s colours. One row, whose hit
      # box is the bar's action.
      private def append_board_scrollbar(lines : Array(StyledLine), index : Int32, scroll : Int32, total : Int32,
                                         avail : Int32, size : Int32, indent : Int32) : Nil
        tx, tw = board_thumb(scroll, total, avail)
        dy = BOARD_BAR_DY
        h = BOARD_BAR_H
        spans = [
          StyledSpan.new("", Chrome.control, size, x: 0, box: SpanBox.new(dy: dy, w: avail, h: h)),
          StyledSpan.new("", Chrome.thumb, size, x: tx, box: SpanBox.new(dy: dy, w: tw, h: h)),
          StyledSpan.new("", Chrome.border, size, x: 0, box: SpanBox.new(dy: dy, w: avail, h: 1)),
          StyledSpan.new("", Chrome.border, size, x: 0, box: SpanBox.new(dy: dy + h - 1, w: avail, h: 1)),
          StyledSpan.new("", Chrome.border, size, x: 0, box: SpanBox.new(dy: dy, w: 1, h: h)),
          StyledSpan.new("", Chrome.border, size, x: avail - 1, box: SpanBox.new(dy: dy, w: 1, h: h)),
          StyledSpan.new("", TABLE_CELL_HIT, size, x: 0, box: SpanBox.new(dy: 0, w: avail, h: ROW_HEIGHT),
            action: App.board_scroll_action(index)),
        ]
        lines << StyledLine.new(spans, indent)
      end

      def self.board_scroll_action(index : Int32) : String
        "board-scroll:#{index}"
      end

      # One column's name, its card count and the rule under them. The name
      # is what a column drag grabs (BD2); dragged, it is drawn muted.
      private def board_column_header(column : BurlMd::Column, x : Int32, size : Int32, ordinal : Int32,
                                      dragged : Bool) : Array(StyledSpan)
        small = {size - 2, 10}.max
        name_w = measure_text(column.name, size, Fonts::Face::Bold)
        [
          StyledSpan.new(column.name, dragged ? Palette.muted : Palette.heading, size, x: x, dy: BOARD_HEAD_DY,
            face: Fonts::Face::Bold, action: App.board_column_action(ordinal)),
          StyledSpan.new(column.cards.size.to_s, Palette.muted, small, x: x + name_w + 12, dy: BOARD_HEAD_DY + 2),
          StyledSpan.new("", Chrome.rule, size, x: x, box: SpanBox.new(dy: BOARD_RULE_DY, w: BOARD_COL_W, h: 1)),
        ]
      end

      # A card's box, row by row, yielded as (row within the card, spans),
      # and how many rows it spans: one per line of its words, one for its
      # subtask count when it has subtasks, and one that holds the gap to
      # the next card. Each row draws only its own band of the box, so a
      # card cut off by the top of the pane still draws its lower half. A
      # dragged card's place is left empty here; the drag draws its outline.
      private def board_card_spans(card : BurlMd::Card, x : Int32, size : Int32, ordinal : Int32,
                                   dragged : Bool, fill : Raylib::Color = Palette.background,
                                   ink : Raylib::Color = Chrome.rule, & : Int32, Array(StyledSpan) ->) : Int32
        words = board_card_rows(card.text, size)
        rows = words.size + (card.subtasks > 0 ? 1 : 0) + 1
        return rows if dragged
        height = rows * ROW_HEIGHT - BOARD_CARD_GAP
        action = @md_task_ordinals[card.line]?.try { |t| App.todo_toggle_action(t) }
        rows.times do |j|
          band = {ROW_HEIGHT, height - j * ROW_HEIGHT}.min
          spans = board_box_band(x, BOARD_COL_W, band, j.zero?, j == rows - 1, fill, ink, size)
          if j.zero?
            spans << StyledSpan.new(card.checked? ? "[x]" : "[ ]", Palette.marker, size,
              x: x + BOARD_MARK_X, dy: BOARD_TEXT_DY, action: action)
          end
          if line = words[j]?
            spans << StyledSpan.new(line, card.checked? ? Palette.muted : Palette.text, size,
              x: x + BOARD_TEXT_X, dy: BOARD_TEXT_DY)
          elsif card.subtasks > 0 && j == words.size
            spans << StyledSpan.new(board_subtask_count(card), Palette.muted, {size - 3, 10}.max,
              x: x + BOARD_TEXT_X, dy: 2)
          end
          spans << StyledSpan.new("", TABLE_CELL_HIT, size, x: x, box: SpanBox.new(dy: 0, w: BOARD_COL_W, h: band),
            action: App.board_card_action(ordinal))
          yield j, spans
        end
        rows
      end

      # One row's band of a box: its fill, its two sides, and its top or
      # bottom edge on the first and last row. Filled rectangles only
      # (`checks.burl-gl-primitives`).
      private def board_box_band(x : Int32, w : Int32, band : Int32, first : Bool, last : Bool,
                                 fill : Raylib::Color, ink : Raylib::Color, size : Int32) : Array(StyledSpan)
        spans = [
          StyledSpan.new("", fill, size, x: x, box: SpanBox.new(dy: 0, w: w, h: band)),
          StyledSpan.new("", ink, size, x: x, box: SpanBox.new(dy: 0, w: 1, h: band)),
          StyledSpan.new("", ink, size, x: x + w - 1, box: SpanBox.new(dy: 0, w: 1, h: band)),
        ]
        spans << StyledSpan.new("", ink, size, x: x, box: SpanBox.new(dy: 0, w: w, h: 1)) if first
        spans << StyledSpan.new("", ink, size, x: x, box: SpanBox.new(dy: band - 1, w: w, h: 1)) if last
        spans
      end

      # *grid* given empty rows until it has *rows* of them.
      private def board_grow(grid : Array(Array(StyledSpan)), rows : Int32) : Nil
        while grid.size < rows
          grid << [] of StyledSpan
        end
      end

      # B1's "1 of 2 subtasks".
      private def board_subtask_count(card : BurlMd::Card) : String
        "#{card.subtasks_done} of #{card.subtasks} #{card.subtasks == 1 ? "subtask" : "subtasks"}"
      end

      # A card's words wrapped to the width its box leaves them, at word
      # boundaries; a word wider than that stays whole on its own row.
      private def board_card_rows(text : String, size : Int32) : Array(String)
        width = BOARD_COL_W - BOARD_TEXT_X - BOARD_MARK_X
        rows = [] of String
        current = ""
        text.split(' ', remove_empty: true).each do |word|
          tried = current.empty? ? word : "#{current} #{word}"
          if current.empty? || measure_text(tried, size) <= width
            current = tried
          else
            rows << current
            current = word
          end
        end
        rows << current
        rows
      end

      # BR7: a board with no columns says how a column is made. Its
      # checkboxes, which are no cards, draw under it as the checklist
      # they are (REVIEW 1117 item 1: "A: no columns; just a checklist").
      private def append_board_empty(lines : Array(StyledLine), board : BurlMd::Board, size : Int32, indent : Int32) : Nil
        append_wrapped(lines, [StyledSpan.new(BOARD_EMPTY_TEXT, Palette.muted, size)], indent)
      end
    end
  end
end
