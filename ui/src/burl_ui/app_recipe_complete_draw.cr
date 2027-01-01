require "./app"

module Burl
  module UI
    # Drawing the recipe completer (app_recipe_complete.cr) to review
    # 1483's frames: a box under the line being typed, left-aligned with
    # the step; six rows at most, each a phrase with its slots in blue and
    # on the right where the verb comes from; under them a rule and the
    # selected verb's doc, then a muted line of keys. The box's colours are
    # the link picker's, which the frames sampled.
    @[Part("window")]
    class App
      # The frames' SLOT ink, #1D4E89.
      RC_SLOT_INK = Raylib::Color.new(r: 0x1D_u8, g: 0x4E_u8, b: 0x89_u8, a: 255_u8)
      # The slot being filled, shaded behind its text (auto-slot).
      RC_SLOT_SHADE = Raylib::Color.new(r: 0xDD_u8, g: 0xEB_u8, b: 0xF7_u8, a: 255_u8)
      # The rule between this notebook's verbs and built-ins, #C8C8C8.
      RC_RULE    = Raylib::Color.new(r: 0xC8_u8, g: 0xC8_u8, b: 0xC8_u8, a: 255_u8)
      RC_DOC_ROW =  18
      RC_MIN_W   = 430

      # The lines drawn under the rows, each `{label, text}`, the label
      # muted: the selected verb's doc at a step, the slot's own at a slot.
      def recipe_complete_doc : Array({String, String})
        if @rc_stage.step?
          return recipe_no_match_doc if @rc_offers.empty?
          offer = @rc_offers[@rc_selected]? || return [] of {String, String}
          offer.doc + recipe_left_out(offer.signature)
        else
          slot = recipe_current_slot || return [] of {String, String}
          meaning = @rc_phrase.try { |sig| Burl::Recipe::Complete.spec_of(sig) }.try { |s| s.params.find(&.name.== slot.name).try(&.description) } || ""
          meaning += "." unless meaning.empty? || meaning.ends_with?(".")
          tail = slot.kind.note? ? " A [[link]] or a binding of kind note." : ""
          [{slot.name, "#{slot.kind.to_s.downcase}. #{meaning}#{tail}".strip}]
        end
      end

      private def recipe_no_match_doc : Array({String, String})
        [{"", %(The line will be marked when the caret leaves it: "#{@rc_query}" is not a verb.)},
         {"", "To make one, write a verb note. Nothing here creates it."}]
      end

      # Item 5: at a step only verbs are offered, so a plain note sharing
      # the selected verb note's name is left out, and the doc says so.
      private def recipe_left_out(phrase : BurlRecipe::Signature) : Array({String, String})
        return [] of {String, String} if phrase.burl_own? || !phrase.origin.notebook?
        return [] of {String, String} unless id = phrase.note_id
        others = @tree.items.select { |n| n.id != id && n.title.compare(phrase.name, case_insensitive: true) == 0 }
        others.map do |n|
          where = n.parent_id ? "the note \"#{n.title}\"" : "the top-level note \"#{n.title}\""
          {"Not offered", "#{where} is a note, not a verb."}
        end
      end

      # The muted line under the doc.
      def recipe_complete_footer : String
        if @rc_stage.slot?
          row = @rc_values[@rc_selected]?
          value = row.try(&.insert)
          value = "[[#{row.create}]], a new note" if row && row.create
          value = "[[#{row.text}]]" if row && value && value.starts_with?("[[") && !row.create
          return value ? "Enter inserts #{value}  .  Tab goes to the next slot" : "Tab goes to the next slot  .  Esc closes"
        end
        return "Esc closes" if @rc_offers.empty?
        if @rc_offers.size > LINK_PICKER_VISIBLE_ROWS
          order = @rc_offers.any?(&.local_line) ? "this note's verbs first, then this notebook's, then built-ins" : "this notebook's verbs first, then built-ins"
          return "#{LINK_PICKER_VISIBLE_ROWS} of #{@rc_offers.size} shown; #{order}  .  Up and Down scroll"
        end
        "Enter or Tab inserts it  .  Up and Down choose  .  Esc closes"
      end

      # Each row as drawn: its phrase and its detail.
      def recipe_complete_rows : Array({String, String})
        if @rc_stage.slot?
          return @rc_values.map { |v| {v.text, v.detail} }
        end
        return [{"No verb or built-in matches \"#{@rc_query}\"", ""}] if @rc_offers.empty?
        @rc_offers.map { |o| {recipe_phrase_text(o.signature.pattern), recipe_detail(o)} }
      end

      # Where a row's verb comes from, on its right: a built-in's name, a
      # verb note's parent, or this note and the line of its own verb. A
      # verb note this note shadows says it is not used here (REVIEW 2127).
      private def recipe_detail(offer : Burl::Recipe::Complete::Offer) : String
        # The step a written line already reads, first in a list reopened on
        # it (RL8 unit 7, frame u7-01).
        return "this line  #{recipe_detail(offer.copy_with(this_line: false))}" if offer.this_line
        return "this note  line #{offer.local_line}" if offer.local_line
        return "not used in this note" if offer.shadowed
        phrase = offer.signature
        # burl's own verb text ships with burl, under no note (RL8 unit 4b1).
        return "built-in" if phrase.burl_own?
        # A reading step is the language's own, with no registry name (RL8 5c).
        return "built-in" if phrase.origin.built_in? && BurlRecipe::TaskSets.reader?(phrase.name)
        if spec = Burl::Recipe::Complete.spec_of(phrase)
          return "built-in  #{spec.name}"
        end
        parent = phrase.note_id.try { |id| @tree.items.find(&.id.== id) }.try(&.parent_id)
        path = parent.try { |pid| @tree.items.find(&.id.== pid).try(&.title) } || "(top level)"
        "verb note  #{path}"
      end

      def draw_recipe_complete : Nil
        return unless recipe_complete_open?
        return unless anchor = recipe_complete_anchor
        x0, caret_y = anchor
        rows = recipe_complete_rows
        doc = recipe_complete_doc
        header = @rc_stage.slot? ? 1 : 0
        visible = {rows.size, LINK_PICKER_VISIBLE_ROWS}.min
        w = recipe_complete_width(rows, doc)
        doc_lines = doc.sum { |label, text| recipe_wrap(label, text, w).size }
        h = (header + visible) * ROW_HEIGHT + (doc_lines + 1) * RC_DOC_ROW + 4 * LINK_PICKER_PAD
        y = caret_y + ROW_HEIGHT + LINK_PICKER_GAP
        y = caret_y - h - LINK_PICKER_GAP if y + h > content_h
        y = y.clamp(0, {content_h - h, 0}.max)
        x = x0.clamp(@body_pane_x, {@body_pane_x + @body_pane_width - w, @body_pane_x}.max)
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, link_picker_border_color)
        top = y + LINK_PICKER_PAD
        if header == 1
          draw_recipe_phrase(@rc_phrase.try(&.pattern) || "", x + LINK_PICKER_PAD, top, @rc_slot)
          top += ROW_HEIGHT
          draw_hrule(x, top - 2, w)
        end
        remember_recipe_box(x, top, w, visible)
        top = draw_recipe_rows(rows, x, top, w, visible)
        draw_hrule(x, top, w)
        draw_recipe_doc(doc, x, top + LINK_PICKER_PAD, w)
      end

      private def draw_recipe_rows(rows : Array({String, String}), x : Int32, top : Int32, w : Int32, visible : Int32) : Int32
        muted = @rc_stage.step? && @rc_offers.empty?
        first_built = @rc_offers.index(&.signature.origin.built_in?)
        each_visible_list_row(rows, @rc_scroll, top, visible, @rc_selected) do |row, i, row_y|
          if muted
            draw_text(row[0], x + LINK_PICKER_PAD, row_y, @settings.font_size, link_picker_detail_color, Fonts::Face::Oblique)
            next
          end
          Raylib.draw_rectangle(x + 1, row_y - 2, w - 2, ROW_HEIGHT, Chrome.selection) if i == @rc_selected
          if @rc_stage.step? && recipe_offer_shadowed?(i)
            # Dimmed whole, slots too: listed so the public verb is seen, and
            # never picked (REVIEW 2127 item 2, frame rc-04).
            draw_text(row[0], x + LINK_PICKER_PAD, row_y, @settings.font_size, link_picker_detail_color)
          elsif @rc_stage.step?
            draw_recipe_phrase(row[0], x + LINK_PICKER_PAD, row_y, nil)
            draw_hrule(x, row_y - 2, w) if first_built && first_built > 0 && i == first_built
          else
            draw_text(row[0], x + LINK_PICKER_PAD, row_y, @settings.font_size, Chrome.ink)
          end
          # The detail gets what the phrase leaves, as the link picker's
          # path does, and is left out when nothing fits: a long phrase is
          # never drawn under it.
          room = w - measure_text(row[0], @settings.font_size) - 3 * LINK_PICKER_PAD
          detail = LinkPicker.fit_path(row[1], room) { |t| measure_text(t, MENU_FONT_SIZE) }
          next if detail.empty?
          draw_text(detail, x + w - LINK_PICKER_PAD - measure_text(detail, MENU_FONT_SIZE),
            row_y + (@settings.font_size - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, link_picker_detail_color)
        end
        top + visible * ROW_HEIGHT
      end

      # A pattern as the completer draws it: its words single-spaced and
      # each slot `{name: kind}`, however the pattern spaced or cased them.
      # What is measured for a row is this, so a measure and a draw agree.
      def recipe_phrase_text(pattern : String) : String
        BurlRecipe::Pattern.elements(pattern).map { |e| e.is_a?(String) ? e : "{#{e.name}: #{e.kind.to_s.downcase}}" }.join(" ")
      end

      # A phrase with its slots in blue; slot `shade` (an index) shaded.
      private def draw_recipe_phrase(pattern : String, x : Int32, y : Int32, shade : Int32?) : Nil
        slot = 0
        BurlRecipe::Pattern.elements(pattern).each_with_index do |element, i|
          text = element.is_a?(String) ? element : "{#{element.name}: #{element.kind.to_s.downcase}}"
          text = " #{text}" unless i.zero?
          width = measure_text(text, @settings.font_size)
          if element.is_a?(Burl::Verbs::Slot)
            if shade == slot
              lead = measure_text(" ", @settings.font_size)
              Raylib.draw_rectangle(x + lead, y - 1, width - lead, ROW_HEIGHT - 4, RC_SLOT_SHADE)
            end
            slot += 1
          end
          draw_text(text, x, y, @settings.font_size, element.is_a?(String) ? Chrome.ink : RC_SLOT_INK)
          x += width
        end
      end

      private def draw_recipe_doc(doc : Array({String, String}), x : Int32, top : Int32, w : Int32) : Nil
        y = top
        doc.each do |label, text|
          # A hanging indent: every line of a wrapped entry starts where its
          # text started, after the label, which is the width it was
          # wrapped to.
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
        draw_text(recipe_complete_footer, x + LINK_PICKER_PAD, y + 2, MENU_FONT_SIZE, link_picker_detail_color)
      end

      # `text` broken into lines that fit the box after `label`.
      private def recipe_wrap(label : String, text : String, w : Int32) : Array(String)
        room = w - 2 * LINK_PICKER_PAD - (label.empty? ? 0 : measure_text(label + " ", MENU_FONT_SIZE))
        lines = [""]
        text.split(' ').each do |word|
          trial = lines[-1].empty? ? word : "#{lines[-1]} #{word}"
          if measure_text(trial, MENU_FONT_SIZE) > room && !lines[-1].empty?
            lines << word
          else
            lines[-1] = trial
          end
        end
        lines
      end

      private def recipe_complete_width(rows : Array({String, String}), doc : Array({String, String})) : Int32
        widest = rows.max_of? do |text, detail|
          measure_text(text, @settings.font_size) + (detail.empty? ? 0 : measure_text(detail, MENU_FONT_SIZE) + 3 * LINK_PICKER_PAD)
        end || 0
        widest = {widest, measure_text(recipe_phrase_text(@rc_phrase.try(&.pattern) || ""), @settings.font_size),
                  measure_text(recipe_complete_footer, MENU_FONT_SIZE)}.max
        (widest + 2 * LINK_PICKER_PAD).clamp(RC_MIN_W, {@body_pane_width - 2, RC_MIN_W}.max)
      end

      private def draw_hrule(x : Int32, y : Int32, w : Int32) : Nil
        Raylib.draw_rectangle(x + 1, y, w - 2, 1, RC_RULE)
      end

      # The step's left edge and the caret row's top, on screen: at a step
      # the column the step starts at, at a slot the slot's.
      private def recipe_complete_anchor : {Int32, Int32}?
        return nil unless caret = link_picker_caret_pixel
        # A row the text no longer has closes the list (BUG UPCRASH).
        return nil unless recipe_complete_row_in_range?
        line = @body_editor.line(@rc_row)
        col = {@rc_start, line.size}.min
        start_px = body_text_x + measure_text(line[0, col], @settings.font_size)
        {start_px, caret[1]}
      end
    end
  end
end
