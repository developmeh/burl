require "./app"

module Burl
  module UI
    # A write conflict answered from a card that unfolds under its line
    # (plan 2052 S2, REVIEW 2055 item 3, frames cl-3a to cl-3d). It
    # replaces the hover popup and the anchored panel, which cut each
    # version to one row. Paul, 2026-12-02: *"In order to select I need to
    # be able to read al lthe text"*.
    #
    # The card is built like a remark card (`app_annotations.cr`): a band
    # in `Palette.embed_band`, indented `STRUCT_INDENT_PX`, in whole
    # `ROW_HEIGHT` rows. Its rule is in the conflict blue of the gutter
    # mark. From the top it reads: how many versions there are; what the
    # line said before both edits; mine, then each incoming version, each
    # with its words wrapped whole and the button that keeps it; and a
    # hint. There is no row cap.
    #
    # One card is unfolded at a time. While it is, the mode is
    # `Mode::LineConflict`: the card has the keys (`#update_line_conflict`)
    # and its presses. Unfolding writes nothing; only a choice does.
    #
    # The rows come from one builder, `#conflict_card_lines`, so a second
    # view that lays the card out (plan 2052 S2b, the reading view) offers
    # the same words and the same choices.
    @[Part("window")]
    class App
      # One answer on a card: the card row it sits on, the version it
      # takes (0 for mine) and its label.
      record ConflictChoiceRow, row : Int32, version : Int32, label : String

      # A choice as drawn, for the press and the manifest.
      record DrawnConflictChoice, version : Int32, label : String,
        x : Int32, y : Int32, w : Int32, h : Int32 do
        def covers?(px : Int32, py : Int32) : Bool
          px >= x && px < x + w && py >= y && py < y + h
        end
      end

      CONFLICT_HINT = "Nothing changes until you choose. Esc folds the card; the mark stays."
      # A choice's button: its height inside the row, and the space either
      # side of its label.
      CONFLICT_CHOICE_H   = 17
      CONFLICT_CHOICE_PAD =  8
      # The narrowest a label may wrap to beside its button before the
      # button takes a row of its own: about two short words at 12px.
      CONFLICT_LABEL_MIN_W = 80
      # The triangle's left edge in the gutter: 3px clear of the mark and
      # 1px clear of a remark's amber bar at `REMARK_MARK_DX`, which a line
      # can carry too.
      CONFLICT_TRIANGLE_DX = 6

      # This frame's card in the source editor: its rows, its choices, and
      # the slot they take in `BodyRows`. Empty while no card is unfolded.
      @conflict_card_lines = [] of StyledLine
      @conflict_card_choices = [] of ConflictChoiceRow
      @conflict_card_slots = [] of BodyRows::Slot
      # The card and its choices as last drawn, for the press.
      @drawn_conflict_choices = [] of DrawnConflictChoice
      @drawn_conflict_card : {Int32, Int32, Int32, Int32}? = nil

      # The rows `BodyRows` steps over for the unfolded card, after the
      # remark cards' and the recipe reasons' (`#body_rows`).
      def conflict_card_slots : Array(BodyRows::Slot)
        @conflict_card_slots
      end

      def drawn_conflict_choices : Array(DrawnConflictChoice)
        @drawn_conflict_choices
      end

      # The card's text, row by row, for the manifest: what a rule can
      # compare between two views without reading pixels.
      def conflict_card_texts : Array(String)
        lines = if (card = @results_card) && results_document_shown?
                  card[1]
                elsif (card = @reading_conflict_card) && conflict_card_reading?
                  card[1]
                else
                  @conflict_card_lines
                end
        lines.map { |line| line.spans.map(&.text).join }
      end

      # --- the card's rows ------------------------------------------------

      # The card for `rows`, the unanswered versions of one line: its rows,
      # ready to draw, and its choices. Both views call this.
      def conflict_card_lines(rows : Array(Burl::WriteConflicts::Pending)) : {Array(StyledLine), Array(ConflictChoiceRow)}
        spans, choices = conflict_card_spans(rows)
        width = remark_card_width
        lines = spans.map_with_index do |row, k|
          conflict_card_row(row, width, k.zero?, k == spans.size - 1)
        end
        {lines, choices}
      end

      # The words, before the band: a row per wrapped line, and where each
      # choice sits. "N versions" counts mine.
      private def conflict_card_spans(rows : Array(Burl::WriteConflicts::Pending)) : {Array(Array(StyledSpan)), Array(ConflictChoiceRow)}
        inner = remark_editor_box_width
        small = EMBED_HEADER_SIZE
        acc = [] of Array(StyledSpan)
        choices = [] of ConflictChoiceRow
        header = "#{rows.size + 1} versions of this line - choose the one to keep"
        # TAKEBOTH (REVIEW 2242 items 1 and 4): the merge's choice on this
        # first row, "Take all" when more than one version was sent.
        append_conflict_label(acc, choices, header, TAKE_BOTH_VERSION,
          rows.size > 1 ? "Take all" : "Take both", inner, Palette.link_dangling)
        was = "was, before both edits: #{rows.first?.try(&.base_text).try { |text| BodyDisplay.strip(text) } || "not recorded"}"
        acc.concat(wrap_rows([StyledSpan.new(was, Palette.muted, small)], inner))
        append_conflict_label(acc, choices, "mine - in the note now", 0, "Keep mine", inner)
        append_conflict_version(acc, BodyDisplay.strip(rows.first?.try(&.mine_text) || ""), Palette.text, inner)
        several = rows.size > 1
        rows.each_with_index do |row, i|
          version = i + 1
          arrived = "#{row.origin.label} - #{remark_time_label(row.created_at)}"
          append_conflict_label(acc, choices, several ? "#{version} #{arrived}" : arrived,
            version, several ? "Take #{version}" : "Take this", inner)
          append_conflict_version(acc, BodyDisplay.strip(row.theirs_text), Palette.link_dangling, inner)
        end
        acc.concat(wrap_rows([StyledSpan.new(CONFLICT_HINT, Palette.muted, small)], inner))
        {acc, choices}
      end

      # A version's label with its choice at the right end of the label's
      # first row, the label wrapped short of the button. Where the pane is
      # too narrow for a word beside the button (800x450 with the tree
      # open), the label takes the whole width and the button has a row of
      # its own under it, as a remark's "remove" does.
      private def append_conflict_label(acc : Array(Array(StyledSpan)), choices : Array(ConflictChoiceRow),
                                        label : String, version : Int32, choice : String, inner : Int32,
                                        ink : Raylib::Color = Palette.muted) : Nil
        room = inner - measure_text(choice, EMBED_HEADER_SIZE) - 3 * CONFLICT_CHOICE_PAD
        span = StyledSpan.new(label, ink, EMBED_HEADER_SIZE)
        if room >= CONFLICT_LABEL_MIN_W
          choices << ConflictChoiceRow.new(acc.size, version, choice)
          acc.concat(wrap_rows([span], room))
        else
          acc.concat(wrap_rows([span], inner))
          choices << ConflictChoiceRow.new(acc.size, version, choice)
          acc << [] of StyledSpan
        end
      end

      # One version's words, wrapped whole. An empty line is one empty row,
      # so a version that deleted the line still has a place on the card.
      private def append_conflict_version(acc : Array(Array(StyledSpan)), text : String,
                                          ink : Raylib::Color, inner : Int32) : Nil
        wrapped = wrap_rows([StyledSpan.new(text, ink, @settings.font_size)], inner)
        wrapped.empty? ? (acc << [] of StyledSpan) : acc.concat(wrapped)
      end

      # One card row: the band and the rule, then the words from the text
      # inset, as `#remark_card_row` builds a remark card's, with the rule
      # in the conflict blue.
      private def conflict_card_row(spans : Array(StyledSpan), width : Int32, top : Bool, bottom : Bool) : StyledLine
        dy = top ? 3 : 0
        h = ROW_HEIGHT - dy - (bottom ? 3 : 0)
        line = [StyledSpan.new("", Palette.embed_band, 0, x: 0, box: SpanBox.new(dy: dy, w: width, h: h)),
                StyledSpan.new("", Palette.link_dangling, 0, x: 0, box: SpanBox.new(dy: dy, w: EMBED_RULE_W, h: h))]
        spans.each_with_index { |span, j| line << (j.zero? ? span.copy_with(x: EMBED_TEXT_X) : span) }
        StyledLine.new(line, STRUCT_INDENT_PX)
      end

      # --- the source editor ----------------------------------------------

      # Rebuilds the unfolded card's rows and its slot, before the body is
      # laid out, beside `#refresh_remark_cards!`.
      private def refresh_conflict_card! : Nil
        @conflict_card_lines = [] of StyledLine
        @conflict_card_choices = [] of ConflictChoiceRow
        @conflict_card_slots = [] of BodyRows::Slot
        return unless @mode == Mode::LineConflict && (block = @line_conflict_block)
        row = (0...@body_editor.line_count).find { |r| @body_editor.line_id(r) == block } || return
        @conflict_card_lines, @conflict_card_choices = conflict_card_lines(@line_conflict_rows)
        @conflict_card_slots = [BodyRows::Slot.new(after_row: row, rows: @conflict_card_lines.size)]
      end

      # Draws the unfolded card on its slot rows, after the buffer's rows.
      # Its slot is the last one `#body_rows` was given.
      private def draw_conflict_card(rows : BodyRows) : Nil
        @drawn_conflict_choices = [] of DrawnConflictChoice
        @drawn_conflict_card = nil
        return if @conflict_card_lines.empty?
        index = @body_card_slots.size + recipe_lint_slots.size
        first = (0...rows.size).find { |v| rows.slot_index_at(v) == index } || return
        row_y = ->(k : Int32) { rows.y_of(first + k, @body_scroll.offset, body_text_top) }
        shown = ->(k : Int32) { first + k >= @body_scroll.offset && first + k < @body_scroll.offset + body_visible_rows }
        @conflict_card_lines.each_with_index do |line, k|
          draw_card_line(line, row_y.call(k)) if shown.call(k)
        end
        draw_conflict_choices(@conflict_card_lines.size, @conflict_card_choices, row_y, shown)
      end

      # The choices over a card's rows, and the card's region, for either
      # view. Each choice is a button at the row's right end, outlined in
      # the link colour and filled with the highlight under the pointer.
      private def draw_conflict_choices(count : Int32, choices : Array(ConflictChoiceRow),
                                        row_y : Proc(Int32, Int32), shown : Proc(Int32, Bool)) : Nil
        left = body_text_x + STRUCT_INDENT_PX
        width = remark_card_width
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        choices.each do |choice|
          next unless shown.call(choice.row)
          w = measure_text(choice.label, EMBED_HEADER_SIZE) + 2 * CONFLICT_CHOICE_PAD
          x = left + width - EMBED_PAD - w
          y = row_y.call(choice.row) - 2 + (ROW_HEIGHT - CONFLICT_CHOICE_H) // 2
          drawn = DrawnConflictChoice.new(choice.version, choice.label, x, y, w, CONFLICT_CHOICE_H)
          Raylib.draw_rectangle(x, y, w, CONFLICT_CHOICE_H, drawn.covers?(mx, my) ? Chrome.accent : Palette.background)
          draw_thin_outline(x, y, w, CONFLICT_CHOICE_H, Palette.link)
          draw_text(choice.label, x + CONFLICT_CHOICE_PAD, y + 2, EMBED_HEADER_SIZE, Palette.link)
          record_region("body.conflict_choice", x, y, w, CONFLICT_CHOICE_H)
          @drawn_conflict_choices << drawn
        end
        top = row_y.call(0) - 2
        @drawn_conflict_card = {left, top, width, count * ROW_HEIGHT}
        record_region("body.conflict_card", left, top, width, count * ROW_HEIGHT)
      end

      # Forgets the last frame's card and choices, for a view that draws
      # its own card this frame (the results, S6).
      def reset_drawn_conflict_choices! : Nil
        @drawn_conflict_choices = [] of DrawnConflictChoice
        @drawn_conflict_card = nil
      end

      # The choice under the pointer, as drawn last frame, or nil.
      def conflict_choice_at(px : Int32, py : Int32) : DrawnConflictChoice?
        @drawn_conflict_choices.find(&.covers?(px, py))
      end

      # Whether the pointer is over the unfolded card as drawn last frame.
      def conflict_card_at?(px : Int32, py : Int32) : Bool
        x, y, w, h = @drawn_conflict_card || return false
        px >= x && px < x + w && py >= y && py < y + h
      end

      # The gutter's triangle, centred on `yc`: right-facing while the card
      # is folded and turned down while it is unfolded, in the conflict
      # blue. 1px rectangles, for `#draw_reading_mark`'s reason: a filled
      # triangle rasterises differently between hardware GL and llvmpipe.
      private def draw_conflict_triangle(yc : Int32, open : Bool) : Nil
        draw_conflict_triangle_at(@body_pane_x + CONFLICT_TRIANGLE_DX, yc, open)
      end

      # The triangle with its left edge at `x0`: the results draw it in the
      # gutter they leave at the left of a conflict hit (S6).
      private def draw_conflict_triangle_at(x0 : Int32, yc : Int32, open : Bool) : Nil
        ink = Palette.link_dangling
        if open
          READING_MARK_W.times do |r|
            half = (READING_MARK_H // 2) * (READING_MARK_W - r) // READING_MARK_W
            Raylib.draw_rectangle(x0 + 1 - half, yc - 3 + r, 2 * half + 1, 1, ink)
          end
        else
          READING_MARK_W.times do |col|
            half = (READING_MARK_H // 2) * (READING_MARK_W - col) // READING_MARK_W
            Raylib.draw_rectangle(x0 + col, yc - half, 1, 2 * half + 1, ink)
          end
        end
      end

      # --- the reading view (plan 2052 S2b) --------------------------------
      #
      # A markdown or todo.txt note's reading view drew no conflict mark
      # at all before this: `#draw_body_mark` was only called from the
      # source editor's loop, so a conflict there was invisible until the
      # note was edited (the bug recorded under S2 on plan 2052). The
      # reading view now marks the row each conflicted line starts on, and
      # unfolds the same card, from `#conflict_card_lines`, as rows of its
      # own.
      #
      # The rows are emitted by the producer, at the end of the block or
      # task that holds the line, for `app_reading_remarks.cr`'s reason: a
      # card spliced in afterwards would shift every row below it out of
      # step with the tables other features index by row. The rows carry
      # no `src`, so the reading caret, Ctrl+F and a selection pass over
      # them. The choices are drawn over them per frame.

      # From the last body production, kept with the memo it came from:
      # the row each conflicted line starts on, and the unfolded card's
      # first row, its rows and its choices.
      @reading_conflict_rows = {} of String => Int32
      @reading_conflict_card : {Int32, Array(StyledLine), Array(ConflictChoiceRow)}? = nil
      # Armed for one production: each non-blank buffer line's id, in
      # order, for the todo.txt producer, which numbers its tasks that way.
      @reading_todo_ids = [] of String?

      # Whether the unfolded card belongs to the reading view: the card was
      # unfolded from the tree side, not from the editor.
      def conflict_card_reading? : Bool
        @mode == Mode::LineConflict && @line_conflict_return != Mode::EditBody
      end

      # The structural memo's entry for what the card's rows are built
      # from that its other entries do not name.
      def reading_conflicts_key : String
        open = conflict_card_reading? ? (@line_conflict_block || "") : ""
        "#{open}|#{@line_conflict_rows.map(&.id).join(',')}|#{@body_conflicts.keys.join(',')}"
      end

      # Called before the body's producer runs.
      def arm_reading_conflicts! : Nil
        @reading_conflict_rows = {} of String => Int32
        @reading_conflict_card = nil
        @reading_todo_ids = [] of String?
        @body_editor.line_count.times do |row|
          @reading_todo_ids << @body_editor.line_id(row) unless @body_editor.line(row).blank?
        end
      end

      # A line the producer has just laid out, starting on row `first`:
      # recorded when it is conflicted. Returns whether its card is the
      # unfolded one, for the caller to emit after its block.
      def note_reading_conflict!(line_id : String?, first : Int32) : Bool
        return false unless line_id && @body_conflicts.has_key?(line_id)
        @reading_conflict_rows[line_id] ||= first
        conflict_card_reading? && @line_conflict_block == line_id
      end

      # The todo.txt producer's hook, after task `index` was laid out from
      # row `first`: its mark, and its card when it is the unfolded one.
      def reading_todo_conflict!(lines : Array(StyledLine), first : Int32, index : Int32) : Nil
        emit_reading_conflict_card!(lines) if note_reading_conflict!(@reading_todo_ids[index]?, first)
      end

      # The unfolded card's rows, appended after the block that holds its
      # line.
      def emit_reading_conflict_card!(lines : Array(StyledLine)) : Nil
        return if @reading_conflict_card
        card, choices = conflict_card_lines(@line_conflict_rows)
        @reading_conflict_card = {lines.size, card, choices}
        lines.concat(card)
      end

      # The marks, under the reading view's text. Each is the source
      # editor's, drawn on the row its line starts on, so a press on it
      # unfolds the card as it does there.
      def draw_reading_conflicts : Nil
        # The note's own reading view only, never a shown reference over it.
        return unless @shown.nil?
        return if body_gutter_w.zero?
        @reading_conflict_rows.each do |block, row|
          draw_body_mark(block, true, reading_row_y(row)) if reading_row_shown?(row)
        end
      end

      # The unfolded card's choices, over the text: the producer drew the
      # card's band, which would cover anything drawn before it.
      def draw_reading_conflict_choices : Nil
        @drawn_conflict_choices = [] of DrawnConflictChoice
        @drawn_conflict_card = nil
        return unless @shown.nil?
        first, card, choices = @reading_conflict_card || return
        return unless conflict_card_reading?
        draw_conflict_choices(card.size, choices, ->(k : Int32) { reading_row_y(first + k) },
          ->(k : Int32) { reading_row_shown?(first + k) })
      end
    end
  end
end
