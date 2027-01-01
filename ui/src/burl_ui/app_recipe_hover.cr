require "./app"
require "./tree_tooltip"

module Burl
  module UI
    # A written step's doc on a rest of the pointer (plan 430, RL8 unit 7;
    # Paul, 2026-12-20: "see the docs by hovering a completed line"). After
    # the tree tooltip's one-second rest (REVIEW 2793 Q3) a card opens under
    # the line, in the reading view and the editor: the step's pattern and
    # where it is from, then the doc the step list shows (frames u7-02 and
    # u7-03). A line no verb reads shows the step its mark suggests, under
    # "Nearest step:", and nothing when it suggests none (Q4, u7-04); a
    # line two verbs read shows both, one Doc line each (Q5, u7-05).
    #
    # The card takes no input but its "open" line: a click elsewhere still
    # reaches the text under it, and a key, a click or the wheel hides it,
    # by the tree tooltip's rule (`TreeTooltip::Hover`).
    @[Part("window")]
    class App
      # One card: a heading over the steps ("Nearest step:"), each step as
      # `{phrase, where it is from, doc lines}`, muted lines under them,
      # and for a notebook's verb the line that opens its note.
      record RecipeHoverCard, heading : String?, sections : Array({String, String, Array({String, String})}),
        footer : Array(String), open : {String, Int64}? = nil

      RECIPE_HOVER_LIST = "Ctrl+Space on this line lists the steps that could take its place."

      @recipe_hover = TreeTooltip::Hover(Int32).new
      @recipe_hover_changed = false
      @recipe_hover_ticked = false
      @recipe_hover_waited = 0.0
      # Where the card's "open" line was last drawn, and the note it opens.
      @recipe_hover_open_at : {Int32, Int32, Int32, Int32, Int64}? = nil
      # The body's visual row the card's line ends on, and the one the card
      # opens under, as last drawn: the manifest's, so a render rule reads
      # where the card is in the frame (frame u7-04).
      @recipe_hover_rows : {Int32, Int32}? = nil

      def recipe_hover_rows : {Int32, Int32}?
        @recipe_hover_rows
      end

      def recipe_hover_shown : Int32?
        @recipe_hover.shown
      end

      # One frame's tick, for row `row` under the pointer (nil for none).
      def recipe_hover_tick!(row : Int32?, seconds : Float64, dismiss : Bool) : Nil
        @recipe_hover_changed = @recipe_hover.tick(row, seconds, dismiss) || @recipe_hover_changed
        @recipe_hover_ticked = true
      end

      # The card for 0-based `row` of the open note, or nil when the row is
      # no written step or there is nothing to say about it.
      def recipe_hover_card_for(row : Int32) : RecipeHoverCard?
        id = @body_note_id || return nil
        format = @body_format || ""
        return nil unless format == Burl::Recipe::FORMAT || format == "markdown"
        text = @body_editor.text
        return nil unless row < @body_editor.line_count && recipe_step_line?(row)
        if (memo = @recipe_kept.hover) && memo[0] == row && memo[1] == text.hash
          return memo[2]
        end
        card = recipe_hover_build(id, format, text, row)
        @recipe_kept.hover = {row, text.hash, card}
        card
      end

      private def recipe_hover_build(id : Int64, format : String, text : String, row : Int32) : RecipeHoverCard?
        line = @body_editor.line(row)
        step = line[reopened_step_start(line)..]
        return nil if step.strip.empty? || step.starts_with?(Burl::Recipe::Schedule::WORD)
        vocabulary = recipe_vocabulary(id, text)
        own = format == Burl::Recipe::FORMAT
        body = own ? text : nil
        note = own ? id : nil
        if read = verb_step_reads.find(&.line.== row + 1)
          offer = Burl::Recipe::Complete.offer(read.signature, vocabulary, body)
          return recipe_hover_one(offer)
        end
        mark = Burl::Recipe.lint(text, format, vocabulary, id).find { |issue| issue.line == row + 1 && !issue.info }
        return nil unless mark
        if mark.message.starts_with?("This step reads as")
          offers = Burl::Recipe::Complete.readings(step, vocabulary, body, note)
          return nil if offers.size < 2
          sections = offers.map { |o| {recipe_phrase_text(o.signature.pattern), recipe_detail(o), o.doc.first(1)} }
          fit = offers.size == 2 ? "Both fit this line." : "#{offers.size} steps fit this line."
          return RecipeHoverCard.new(nil, sections, ["#{fit} Ctrl+Space lists them to choose one."])
        end
        return nil unless mark.message.includes?("Did you mean")
        near = Burl::Recipe::Complete.near(step, vocabulary, body, note) || return nil
        RecipeHoverCard.new("Nearest step:", [recipe_hover_section(near)], [RECIPE_HOVER_LIST])
      end

      private def recipe_hover_one(offer : Burl::Recipe::Complete::Offer) : RecipeHoverCard
        sig = offer.signature
        if (note = sig.note_id) && sig.origin.notebook? && !sig.burl_own?
          return RecipeHoverCard.new(nil, [recipe_hover_section(offer)], [] of String, {"open #{verb_title(note)}", note})
        end
        RecipeHoverCard.new(nil, [recipe_hover_section(offer)], [RECIPE_HOVER_LIST])
      end

      private def recipe_hover_section(offer : Burl::Recipe::Complete::Offer) : {String, String, Array({String, String})}
        {recipe_phrase_text(offer.signature.pattern), recipe_detail(offer), offer.doc}
      end

      # --- the frame -------------------------------------------------------

      # The row a card may be asked for under the pointer: a row of a
      # recipe note's text, or of a fence while it is edited, drawn from
      # its source, and not under the run bar or an open list.
      private def recipe_hover_row_at(mx : Int32, my : Int32) : Int32?
        return nil unless @mode == Mode::Tree || @mode == Mode::EditBody
        format = @body_format || ""
        return nil unless format == Burl::Recipe::FORMAT || (format == "markdown" && @mode == Mode::EditBody)
        return nil if structured_body_lines
        return nil if recipe_complete_open? || link_picker_open?
        return nil unless in_body_pane?(mx, my)
        return nil if on_recipe_run?(mx, my)
        body_position_at(mx, my).try(&.row)
      end

      # The card a frame shows changed, so it needs a redraw.
      private def recipe_hover_moved! : Nil
        @recipe_hover_changed = true
      end

      # Called beside `#tick_author_card`, in the reading view and the editor.
      private def tick_recipe_hover : Nil
        pointer = author_card_pointer
        row = pointer.try { |(x, y)| recipe_hover_row_at(x, y) }
        over = !row.nil? || !!pointer.try { |(x, y)| fence_pointer?(x, y) }
        dismiss = over && tree_tooltip_dismissed?
        close_recipe_name_card! if tree_tooltip_dismissed?
        place = over && pointer ? recipe_name_under(pointer[0], pointer[1]) : nil
        recipe_pointer_tick!(row, place, frame_seconds, dismiss)
        if over && @recipe_hover_waited > 0
          recipe_pointer_tick!(row, place, @recipe_hover_waited, false)
          @recipe_hover_waited = 0.0
        end
      end

      private def settle_recipe_hover : Nil
        recipe_pointer_tick!(nil, nil, 0.0, false) unless @recipe_hover_ticked
        @recipe_hover_ticked = false
      end

      private def wait_recipe_hover(seconds : Float64) : Nil
        @recipe_hover_waited += seconds if @body_pointer_pinned
      end

      private def recipe_hover_repaint_hint? : Bool
        changed = @recipe_hover_changed
        @recipe_hover_changed = false
        changed
      end

      # A press on the card's "open" line follows to the verb note, as a
      # click on the purple words does; true when it did.
      def recipe_hover_open_at?(px : Int32, py : Int32) : Bool
        x, y, w, h, note = @recipe_hover_open_at || return false
        return false unless px >= x && px < x + w && py >= y && py < y + h
        follow_verb!(note)
        true
      end

      # The card's lines as the manifest gives them (`app_manifest_recipe.cr`).
      def recipe_hover_lines(card : RecipeHoverCard) : Array(String)
        lines = [] of String
        card.sections.each do |phrase, detail, doc|
          head = card.heading ? "#{card.heading} #{phrase}" : phrase
          lines << (detail.empty? ? head : "#{head}  #{detail}")
          doc.each { |label, text| lines << (label.empty? ? text : "#{label} #{text}") }
        end
        card.open.try { |o| lines << o[0] }
        lines + card.footer
      end

      # --- drawing ---------------------------------------------------------

      def draw_recipe_hover : Nil
        @recipe_hover_open_at = nil
        @recipe_hover_rows = nil
        row = @recipe_hover.shown || return
        card = recipe_hover_card_for(row) || return
        anchor = recipe_hover_anchor(row) || return
        x0, bottom = anchor
        w = recipe_hover_width(card)
        h = recipe_hover_height(card, w)
        y = bottom + LINK_PICKER_GAP
        y = bottom - ROW_HEIGHT - h - LINK_PICKER_GAP if y + h > content_h
        y = y.clamp(0, {content_h - h, 0}.max)
        x = x0.clamp(@body_pane_x, {@body_pane_x + @body_pane_width - w, @body_pane_x}.max)
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, link_picker_border_color)
        top = y + LINK_PICKER_PAD
        card.sections.each_with_index do |(phrase, detail, doc), i|
          draw_hrule(x, top - 2, w) if i > 0
          px = x + LINK_PICKER_PAD
          if heading = card.heading
            draw_text(heading, px, top, @settings.font_size, link_picker_detail_color)
            px += measure_text(heading + "  ", @settings.font_size)
          end
          draw_recipe_phrase(phrase, px, top, nil)
          unless detail.empty?
            dw = measure_text(detail, MENU_FONT_SIZE)
            draw_text(detail, x + w - LINK_PICKER_PAD - dw, top + 2, MENU_FONT_SIZE, link_picker_detail_color)
          end
          top += ROW_HEIGHT
          draw_hrule(x, top - 2, w) if card.sections.size == 1
          top = draw_recipe_hover_doc(doc, x, top + (card.sections.size == 1 ? LINK_PICKER_PAD : 0), w)
        end
        if open = card.open
          ow = measure_text(open[0], MENU_FONT_SIZE)
          draw_text(open[0], x + LINK_PICKER_PAD, top, MENU_FONT_SIZE, Palette.link)
          @recipe_hover_open_at = {x + LINK_PICKER_PAD, top, ow, RC_DOC_ROW, open[1]}
          top += RC_DOC_ROW
        end
        card.footer.each do |line|
          draw_text(line, x + LINK_PICKER_PAD, top + 2, MENU_FONT_SIZE, link_picker_detail_color)
          top += RC_DOC_ROW
        end
      end

      private def draw_recipe_hover_doc(doc : Array({String, String}), x : Int32, top : Int32, w : Int32) : Int32
        y = top
        doc.each do |label, text|
          lx = x + LINK_PICKER_PAD
          unless label.empty?
            draw_text(label, lx, y, MENU_FONT_SIZE, link_picker_detail_color)
            lx += measure_text(label + " ", MENU_FONT_SIZE)
          end
          recipe_wrap(label, text, w).each do |line|
            draw_text(line, lx, y, MENU_FONT_SIZE, Chrome.ink)
            y += RC_DOC_ROW
          end
        end
        y
      end

      private def recipe_hover_width(card : RecipeHoverCard) : Int32
        lead = card.heading.try { |h| measure_text(h + "  ", @settings.font_size) } || 0
        widest = card.sections.max_of? do |phrase, detail, _|
          lead + measure_text(phrase, @settings.font_size) + (detail.empty? ? 0 : measure_text(detail, MENU_FONT_SIZE) + 3 * LINK_PICKER_PAD)
        end || 0
        widest = {widest, card.footer.max_of? { |l| measure_text(l, MENU_FONT_SIZE) } || 0}.max
        (widest + 2 * LINK_PICKER_PAD).clamp(RC_MIN_W, {@body_pane_width - 2, RC_MIN_W}.max)
      end

      private def recipe_hover_height(card : RecipeHoverCard, w : Int32) : Int32
        lines = card.sections.sum { |_, _, doc| doc.sum { |label, text| recipe_wrap(label, text, w).size } }
        lines += card.footer.size + (card.open ? 1 : 0)
        pad = card.sections.size == 1 ? LINK_PICKER_PAD : 0
        card.sections.size * ROW_HEIGHT + lines * RC_DOC_ROW + 2 * LINK_PICKER_PAD + pad + 4
      end

      # The step's left edge and the bottom of row `row`'s last drawn line,
      # on screen; nil when that line is scrolled out of view. Both are
      # measured on the drawn buffer (`#body_layout`), where a bound
      # link's id is hidden.
      private def recipe_hover_anchor(row : Int32) : {Int32, Int32}?
        layout = body_layout
        wrapped = layout.wrapped_lines(@body_wrap)
        last = wrapped.rindex(&.logical_row.== row) || return nil
        rows = body_rows(wrapped)
        visual = rows.visual_of(last)
        line_visual = visual
        # Below the rows drawn under the line, its mark's reason among them
        # (frame u7-04: the card sits under the mark).
        while rows.slot_at(visual + 1)
          visual += 1
        end
        @recipe_hover_rows = {line_visual, visual}
        screen_row = visual - @body_scroll.offset
        return nil if screen_row < 0 || screen_row >= body_visible_rows
        line = layout.line(row)
        start = reopened_step_start(line)
        x = body_text_x + measure_text(line[0, start], @settings.font_size)
        {x, rows.y_of(visual, @body_scroll.offset, body_text_top) + ROW_HEIGHT}
      end
    end
  end
end
