require "./app"
require "./link_picker"

module Burl
  module UI
    # A verb note's bar and its preview with values (plan 430 slice 4b,
    # REVIEW 1528 item 5, Paul: "(b) Preview it with values you give";
    # frame vn-verb-preview).
    #
    # A verb note never runs on its own: it runs when a recipe calls it,
    # and that recipe's acceptance is what lets it write. So its bar has no
    # run and no step, only "preview": VALUES asks for each slot's value (a
    # note slot takes a `[[link]]`, with the notes a link picker would offer
    # listed under the field), and below them is what the verb's own steps
    # would do with those values, writing nothing. The bar's right side says
    # who calls it.
    #
    # The panel is the RUN panel's (`RecipePanel::Preview` in the note's
    # `RecipeRunState`), drawn by this file when the open note is a verb
    # note. Its lines reach the manifest as a recipe preview's do, so the
    # render rules read them with `recipe_run_line`.
    @[Part("window")]
    class App
      # Whether the open note is a verb note, which shows the VERB bar
      # where a recipe shows RUN.
      def recipe_verb_bar? : Bool
        @body_format == Burl::Recipe::FORMAT && Burl::Recipe.verb_body?(@body_editor.text)
      end

      # Either bar: what the layout makes room for and the clicks reach.
      def recipe_bar? : Bool
        @body_format == Burl::Recipe::FORMAT
      end

      # The bar's first word.
      def recipe_bar_word : String
        return "RUNS" if recipe_run_state.try(&.panel.schedule?)
        recipe_verb_bar? ? "VERB" : "RUN"
      end

      # The VALUES field, one for whichever slot has the keyboard.
      @verb_value_field = RaylibWidgets::LineEdit.new
      # The note and the slot the field is editing, or nil for none. A note
      # id as well as the slot, so the field does not carry over to another
      # verb note with a slot of the same name.
      @verb_value_focus : {Int64, String}? = nil
      # What the slot held when the field took it, which Escape puts back.
      @verb_value_before = ""
      # The highlighted pick under a note slot's field.
      @verb_pick = 0
      @verb_picks = [] of LinkPicker::Candidate

      getter verb_value_field : RaylibWidgets::LineEdit

      VERB_PICKS_MAX    =   5
      VERB_FIELD_W      = 300
      VERB_FIELD_BG     = Raylib::Color.new(r: 0xFF_u8, g: 0xFF_u8, b: 0xFF_u8, a: 255_u8)
      VERB_VALUE_ROW    = RUN_DOC_ROW + 8
      VERB_NOTHING_RUNS = "Nothing is written. To run it, call it from a recipe."

      # Whether the field has the keyboard: its slot's verb note is open and
      # showing its preview.
      def recipe_verb_value_focused? : Bool
        focus = @verb_value_focus || return false
        return false unless focus[0] == @body_note_id && recipe_verb_bar?
        recipe_run_state.try(&.panel.preview?) || false
      end

      # The slots of the clause being previewed, in its pattern's order;
      # none while a verb with several clauses has none picked.
      def recipe_verb_slots : Array(Burl::Verbs::Slot)
        none = [] of Burl::Verbs::Slot
        at = recipe_verb_clause || return none
        recipe_verb_clauses[at]?.try(&.slots) || none
      end

      # A slot's text: the field's while it has the keyboard, else what
      # was typed there last.
      def recipe_verb_value_text(state : RecipeRunState, name : String) : String
        focus = @verb_value_focus
        return @verb_value_field.text if focus && focus[1] == name && recipe_verb_value_focused?
        state.verb_values[name]? || ""
      end

      # --- the bar ----------------------------------------------------------

      def recipe_verb_bar_parts : {String, Array({String, String}), String}
        right = recipe_verb_status
        if recipe_run_state.try(&.panel.preview?)
          return {"preview with values", [{"preview", "recipe-verb-preview"}, {"close", "recipe-close"}], right}
        end
        {"", [{"preview", "recipe-verb-preview"}], right}
      end

      # Its problems, as the RUN bar says them, or who calls it.
      private def recipe_verb_status : String
        id = @body_note_id || return ""
        text = @body_editor.text
        count = recipe_problem_count(id, text)
        return Burl::Recipe::Run.problems(count) if count > 0
        callers = recipe_verb_callers(id)
        who = case callers
              when 0 then "no recipe"
              when 1 then "1 recipe"
              else        "#{callers} recipes"
              end
        "called by #{who}  .  nothing is written"
      end

      # How many recipe notes reach verb note `id`, directly or through a
      # verb note they call. Kept under `#recipe_memo_key`, as the changed
      # verb is, since it reads every note. While the notebook is away the
      # last answer stands.
      private def recipe_verb_callers(id : Int64) : Int32
        key = recipe_memo_key(id)
        memo = @recipe_kept.callers
        return memo[1] if memo && memo[0] == key
        vocabulary = recipe_vocabulary(id, @body_editor.text)
        count = @notes.all.count do |note|
          note.format == Burl::Recipe::FORMAT && !note.archived? && !Burl::Recipe.verb_body?(note.body) &&
            recipe_reaches?(vocabulary, note.body, id)
        end
        @recipe_kept.callers = {key, count}
        count
      rescue Burl::PathEmptyRefused
        @recipe_kept.callers.try(&.[1]) || 0
      end

      private def recipe_reaches?(vocabulary : Burl::Recipe::Vocabulary, body : String, id : Int64) : Bool
        queue = BurlRecipe::Accept.calls(body, vocabulary.library).map(&.callee)
        seen = Set(Int64).new
        while at = queue.shift?
          return true if at == id
          next unless seen.add?(at)
          vocabulary.library.calls[at]?.try(&.each { |call| queue << call.callee })
        end
        false
      end

      # --- actions ----------------------------------------------------------

      # "preview": open the panel, or preview again with the values as they
      # are. A verb note with problems previews nothing, as a recipe does
      # not.
      def recipe_verb_preview! : Nil
        return unless recipe_verb_bar? && recipe_ready_to_read?
        flush_body! if @body_autosaver.dirty?
        state = recipe_state!
        state.run = nil
        state.panel = RecipePanel::Preview
        recipe_verb_refresh!(state)
      end

      # What the picked clause's steps would do with the values given now;
      # nothing while a verb with several clauses has none picked. A clause
      # that goes through a list previews off the frame, as a recipe that
      # does (CARRY1, note 3209): a value typed stops the count and starts
      # it again, so typing never waits for a list.
      private def recipe_verb_refresh!(state : RecipeRunState) : Nil
        id = @body_note_id || return
        unless clause = recipe_verb_clause
          state.counting = nil
          state.foresight = [] of Burl::Recipe::Run::Foresight
          state.verb_refusal = nil
          return
        end
        vocabulary = recipe_vocabulary(id, @body_editor.text)
        given = recipe_verb_given(state, vocabulary)
        made = Burl::Recipe::Run.verb_preview(@notes, vocabulary, id, recipe_run_day, clause)
        if made.is_a?(String)
          state.counting = nil
          state.foresight = [] of Burl::Recipe::Run::Foresight
          state.verb_refusal = made
          return
        end
        run, slots = made
        state.verb_refusal = nil
        if recipe_list_plan?(run.records.map(&.step)) && !@db.in_memory?
          recipe_verb_preview_off_frame!(state, id, clause, given)
        else
          state.counting = nil
          state.foresight = run.preview_given(slots, given)
        end
      end

      # The values typed, each as the verb would be given it: a note slot's
      # `[[link]]` as the note it resolves to, any other slot's text as
      # written. A blank slot, or a link to no note, is not given, so its
      # steps say they need a value.
      private def recipe_verb_given(state : RecipeRunState, vocabulary : Burl::Recipe::Vocabulary) : Hash(String, Burl::Recipe::Run::Value)
        given = {} of String => Burl::Recipe::Run::Value
        # The runner's own date words (`today`, `yesterday`, `tomorrow`, and
        # `{today}` inside text): REVIEW 1651 item 3, "the same rules the
        # recipe runner will use".
        words = Burl::Recipe::Run.new(@notes, [] of Burl::Recipe::Run::Step, vocabulary, recipe_run_day, pressed: true)
        recipe_verb_slots.each do |slot|
          text = recipe_verb_value_text(state, slot.name).strip
          next if text.empty?
          if slot.kind.note?
            note = recipe_verb_note_of(vocabulary, text) || next
            given[slot.name] = note
          else
            given[slot.name] = words.date_words[text]? || words.expand(text)
          end
        end
        given
      end

      # A value as the row shows it: a picked link is `[[Title::stable_id]]`
      # in the field, and `[[Title]]` in the row (REVIEW 1651 item 1).
      def recipe_verb_shown(text : String) : String
        text.gsub(/\[\[([^\]]*?)::[^\]]*\]\]/) { "[[#{$1}]]" }
      end

      private def recipe_verb_note_of(vocabulary : Burl::Recipe::Vocabulary, text : String) : Int64?
        ref = Burl::WikiLinks.extract(text).first? || return nil
        vocabulary.resolve.call(ref)
      end

      # Click into a slot's field: it takes the keyboard with what the slot
      # holds, the caret at its end.
      def focus_recipe_verb_value!(name : String) : Nil
        state = recipe_run_state || return
        id = @body_note_id || return
        blur_recipe_verb_value!(keep: true)
        @verb_value_before = state.verb_values[name]? || ""
        @verb_value_field.set(@verb_value_before)
        @verb_value_focus = {id, name}
        @verb_pick = 0
      end

      # Tab, and the script's way in: the first slot's field, or the one
      # after the field that has the keyboard, round to the first.
      def recipe_verb_value_next! : Nil
        return unless recipe_verb_bar? && recipe_run_state.try(&.panel.preview?)
        names = recipe_verb_slots.map(&.name)
        return if names.empty?
        focus = @verb_value_focus
        at = focus && recipe_verb_value_focused? ? names.index(focus[1]) : nil
        focus_recipe_verb_value!(names[at ? (at + 1) % names.size : 0])
      end

      # Give up the keyboard. `keep: false` is Escape: the slot goes back
      # to what it held when the field took it.
      def blur_recipe_verb_value!(keep : Bool) : Nil
        focus = @verb_value_focus || return
        @verb_value_focus = nil
        state = recipe_run_state || return
        return unless focus[0] == @body_note_id
        state.verb_values[focus[1]] = keep ? @verb_value_field.text : @verb_value_before
        recipe_verb_refresh!(state)
      end

      # Enter: the highlighted pick when a `[[` is open with notes under it,
      # and otherwise the value as typed.
      def recipe_verb_value_commit! : Nil
        return recipe_verb_accept_pick! unless recipe_verb_picks.empty?
        blur_recipe_verb_value!(keep: true)
      end

      def recipe_verb_pick_move!(by : Int32) : Nil
        picks = recipe_verb_picks
        return if picks.empty?
        @verb_pick = (@verb_pick + by).clamp(0, picks.size - 1)
      end

      # The field changed (typed, deleted, pasted): the preview follows it.
      def recipe_verb_value_changed! : Nil
        @verb_pick = 0
        state = recipe_run_state || return
        focus = @verb_value_focus || return
        state.verb_values[focus[1]] = @verb_value_field.text
        recipe_verb_refresh!(state)
      end

      def recipe_verb_type_char(ch : Char) : Nil
        return unless @verb_value_field.insert_char(ch)
        recipe_verb_value_changed!
      end

      # --- the `[[` picks ---------------------------------------------------

      # The notes offered under a note slot's field while a `[[` before the
      # caret is unclosed, as the link picker finds them. Kept for the text
      # and caret they were found for, since the draw asks every frame.
      def recipe_verb_picks : Array(LinkPicker::Candidate)
        none = [] of LinkPicker::Candidate
        return none unless recipe_verb_value_focused?
        slot = recipe_verb_focused_slot || return none
        return none unless slot.kind.note?
        key = {@verb_value_field.text, @verb_value_field.before_caret.size}
        return @verb_picks if key == @recipe_kept.verb_picks_key
        @recipe_kept.verb_picks_key = key
        @verb_picks = if opening = LinkPicker.opening(key[0], key[1])
                        LinkPicker.run(@notes, @tree.items, opening.query).candidates.first(VERB_PICKS_MAX)
                      else
                        none
                      end
      end

      private def recipe_verb_focused_slot : Burl::Verbs::Slot?
        focus = @verb_value_focus || return nil
        recipe_verb_slots.find { |s| s.name == focus[1] }
      end

      # The highlighted pick replaces the `[[query` before the caret with
      # its link.
      def recipe_verb_accept_pick!(index : Int32 = @verb_pick) : Nil
        pick = recipe_verb_picks[index]? || return
        text = @verb_value_field.text
        caret = @verb_value_field.before_caret.size
        opening = LinkPicker.opening(text, caret) || return
        link = LinkPicker.insertion(pick)
        @verb_value_field.set(text[0, opening.start] + link + text[caret..])
        @verb_value_field.move_to(opening.start + link.size)
        recipe_verb_value_changed!
      end

      # --- layout -----------------------------------------------------------

      # The panel's first row, under the bar.
      private def recipe_verb_panel_y : Int32?
        top = recipe_run_top || return nil
        top + RUN_BAR_H + RUN_PAD
      end

      # Each slot's field box, `{name, x, y, w, h}`, as laid out under
      # VALUES, below the CLAUSES list when there is one. Computed from
      # the layout, so a click before any frame resolves as one after it
      # does.
      def recipe_verb_field_boxes : Array({String, Int32, Int32, Int32, Int32})
        y0 = recipe_verb_panel_y.try(&.+ recipe_verb_clauses_h) || return [] of {String, Int32, Int32, Int32, Int32}
        x = recipe_verb_field_x
        recipe_verb_slots.map_with_index do |slot, i|
          {slot.name, x, y0 + RUN_DOC_ROW + i * VERB_VALUE_ROW - 3, VERB_FIELD_W, RUN_DOC_ROW + 4}
        end
      end

      # Where the fields start: after the widest slot name and the widest
      # kind, so they line up.
      private def recipe_verb_field_x : Int32
        slots = recipe_verb_slots
        name_w = slots.max_of? { |s| measure_text(s.name, MENU_FONT_SIZE) } || 0
        kind_w = slots.max_of? { |s| measure_text(s.kind.to_s.downcase, MENU_FONT_SIZE) } || 0
        @body_pane_x + RUN_PAD + name_w + RUN_PAD * 2 + kind_w + RUN_PAD
      end

      # The picks' rows under the focused field, `{x, y, w, h}` each.
      private def recipe_verb_pick_boxes : Array({Int32, Int32, Int32, Int32})
        focus = @verb_value_focus || return [] of {Int32, Int32, Int32, Int32}
        box = recipe_verb_field_boxes.find { |b| b[0] == focus[1] } || return [] of {Int32, Int32, Int32, Int32}
        _, x, y, w, h = box
        recipe_verb_picks.map_with_index { |_, i| {x, y + h + i * RUN_DOC_ROW, w + 120, RUN_DOC_ROW} }
      end

      # A click on the verb panel: a pick, a clause, then a field. True
      # when it was one of them.
      def recipe_verb_clicked!(px : Int32, py : Int32) : Bool
        return false unless recipe_verb_bar? && recipe_run_state.try(&.panel.preview?)
        if (top = recipe_verb_panel_y) && recipe_verb_pick_boxes.empty? && recipe_verb_clause_clicked!(px, py, top)
          return true
        end
        if index = recipe_verb_pick_boxes.index { |x, y, w, h| px >= x && px < x + w && py >= y && py < y + h }
          recipe_verb_accept_pick!(index)
          return true
        end
        hit = recipe_verb_field_boxes.find { |_, x, y, w, h| px >= x && px < x + w && py >= y && py < y + h }
        return false unless hit
        focus_recipe_verb_value!(hit[0])
        true
      end

      # --- keys -------------------------------------------------------------

      # The field's frame, while it has the keyboard over the tree or the
      # editor: a press outside it gives the keyboard up and still reaches
      # what is under it (false), as Ctrl+F's bar does.
      def update_recipe_verb_value : Bool
        if Raylib::MouseButton::Left.pressed?
          mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
          on_field = recipe_verb_field_boxes.any? { |_, x, y, w, h| mx >= x && mx < x + w && my >= y && my < y + h }
          on_pick = recipe_verb_pick_boxes.any? { |x, y, w, h| mx >= x && mx < x + w && my >= y && my < y + h }
          blur_recipe_verb_value!(keep: true) unless on_field || on_pick
          return false
        end
        return true if dispatch_keys(Keys::Chain::VerbValuesCommit) { |row| fire!(row); true }
        if key_input.mods.accel?
          update_text_field_accel
          return true
        end
        update_text_field_keys
        while (code = Raylib.get_char_pressed) != 0
          recipe_verb_type_char(code.chr)
        end
        true
      end

      # --- lines and drawing ------------------------------------------------

      # VALUES, a line per slot (`name  kind  text`, and what a link that
      # names no note says), and the picks under the focused field.
      def recipe_verb_value_lines(state : RecipeRunState) : Array({String, Symbol})
        lines = recipe_verb_clause_lines.map { |text| {text, :hint} }
        return lines unless recipe_verb_clause
        lines << {"VALUES", :hint}
        id = @body_note_id
        vocabulary = id ? recipe_vocabulary(id, @body_editor.text) : nil
        recipe_verb_slots.each do |slot|
          text = recipe_verb_value_text(state, slot.name)
          lines << {"#{slot.name}  #{slot.kind.to_s.downcase}  #{recipe_verb_shown(text)}", :ink}
          # Not while the picks are open under this field: a half-typed link is
          # not an error yet (found rendering recipe-verb-picking).
          picking = recipe_verb_value_focused? && @verb_value_focus.try { |f| f[1] == slot.name } && !recipe_verb_picks.empty?
          if slot.kind.note? && vocabulary && !picking && !text.strip.empty? && !recipe_verb_note_of(vocabulary, text.strip)
            lines << {"#{slot.name}: no note is #{text.strip}", :fail}
          end
        end
        recipe_verb_picks.each_with_index do |pick, i|
          lines << {"#{i == @verb_pick ? ">" : " "} #{pick.title}  #{pick.path.empty? ? "(top level)" : pick.path}", :hint}
        end
        lines
      end

      # What each of the verb's steps would do, numbered by the verb
      # note's own lines, then that nothing is written.
      def recipe_verb_sight_lines(state : RecipeRunState) : Array({Int32, String, Symbol})
        if refusal = state.verb_refusal
          return [{0, refusal, :fail}] of {Int32, String, Symbol}
        end
        lines = [] of {Int32, String, Symbol}
        # Still counting: what a recipe's list preview shows meanwhile.
        if counting = state.counting
          recipe_counting_lines(counting, lines)
          lines = lines.map { |indent, text, ink| {indent, Burl::WikiLinks.as_read(text), ink} }
        end
        state.foresight.each do |sight|
          recipe_sight_lines(sight, lines)
          # What the step binds (REVIEW 1651 items 2, 4: "shot = ..." under the
          # step; a value only its run gives reads "set when it runs").
          if name = sight.binds
            lines << {1, "#{name} = #{sight.bound || "set when it runs"}", :hint}
          end
        end
        lines << {0, VERB_NOTHING_RUNS, :hint}
        lines
      end

      private def draw_recipe_verb_preview(state : RecipeRunState, top : Int32) : Nil
        x = @body_pane_x + RUN_PAD
        values = recipe_verb_value_lines(state)
        sights = recipe_verb_sight_lines(state)
        note_drawn_run_preview!(values.map(&.[0]) + sights.map(&.[1]))
        draw_recipe_verb_clauses(top)
        top += recipe_verb_clauses_h
        unless recipe_verb_clause
          # No clause picked: the hint stands where VALUES would, then the
          # line that nothing is written.
          draw_recipe_lines(sights, x, top + RUN_DOC_ROW + RUN_PAD)
          return
        end
        draw_text("VALUES", x, top, MENU_FONT_SIZE, link_picker_detail_color)
        boxes = recipe_verb_field_boxes
        recipe_verb_slots.each_with_index do |slot, i|
          box = boxes[i]? || next
          _, bx, by, bw, bh = box
          ty = by + (bh - MENU_FONT_SIZE) // 2
          draw_text(slot.name, x, ty, MENU_FONT_SIZE, Chrome.ink)
          kind_x = bx - RUN_PAD - measure_text(slot.kind.to_s.downcase, MENU_FONT_SIZE)
          draw_text(slot.kind.to_s.downcase, kind_x, ty, MENU_FONT_SIZE, link_picker_detail_color)
          Raylib.draw_rectangle(bx, by, bw, bh, VERB_FIELD_BG)
          draw_thin_outline(bx, by, bw, bh, Chrome.border_quiet)
          focus = @verb_value_focus
          if focus && focus[1] == slot.name && recipe_verb_value_focused?
            draw_line_edit(@verb_value_field, bx + 6, ty, MENU_FONT_SIZE, width: bw - 12)
          else
            draw_text(recipe_verb_shown(recipe_verb_value_text(state, slot.name)), bx + 6, ty, MENU_FONT_SIZE, Chrome.ink)
          end
        end
        y = top + RUN_DOC_ROW + boxes.size * VERB_VALUE_ROW + RUN_PAD
        values.each { |text, ink| next unless ink == :fail; draw_text(text, x, y, MENU_FONT_SIZE, LINT_INK); y += RUN_DOC_ROW }
        y += RUN_PAD
        draw_recipe_lines(sights, x, y)
        draw_recipe_verb_picks
      end

      # The picks, over whatever is under the field.
      private def draw_recipe_verb_picks : Nil
        picks = recipe_verb_picks
        recipe_verb_pick_boxes.each_with_index do |(px, py, pw, ph), i|
          pick = picks[i]? || next
          Raylib.draw_rectangle(px, py, pw, ph, i == @verb_pick ? Chrome.selection : VERB_FIELD_BG)
          draw_text(pick.title, px + 6, py + (ph - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
          path = pick.path.empty? ? "(top level)" : pick.path
          draw_text(path, px + pw - 6 - measure_text(path, MENU_FONT_SIZE), py + (ph - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, link_picker_detail_color)
        end
        if (first = recipe_verb_pick_boxes.first?) && (last = recipe_verb_pick_boxes.last?)
          draw_thin_outline(first[0], first[1], first[2], last[1] + last[3] - first[1], Chrome.border_quiet)
        end
      end
    end
  end
end
