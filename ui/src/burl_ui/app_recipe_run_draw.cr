require "./app"

module Burl
  module UI
    # Drawing a recipe's RUN bar and panel (app_recipe_run.cr) to review
    # 1483's frames: a bar at the foot of the body pane, and, while a
    # preview or a run is shown, a panel over the pane's lower part with
    # the bar as its header. The recipe's own lines carry the run's marks
    # in the gutter: green for a step done, blue with a band for the next,
    # red with a band for the one that failed.
    class App
      RUN_BAR_H      =  32
      RUN_PANEL_H    = 450
      RUN_BAR_ROWS   =   2
      RUN_PANEL_ROWS =  21
      RUN_PAD        =  11
      RUN_DOC_ROW    =  19
      RUN_BAR_BG     = Raylib::Color.new(r: 0xE6_u8, g: 0xE6_u8, b: 0xE6_u8, a: 255_u8)
      RUN_PANEL_BG   = Raylib::Color.new(r: 0xF9_u8, g: 0xF9_u8, b: 0xF9_u8, a: 255_u8)
      RUN_BUTTON_BG  = Raylib::Color.new(r: 0xCC_u8, g: 0xCC_u8, b: 0xCC_u8, a: 255_u8)
      RUN_OK         = Raylib::Color.new(r: 0x2E_u8, g: 0x7D_u8, b: 0x32_u8, a: 255_u8)
      RUN_NEXT       = Raylib::Color.new(r: 0x1D_u8, g: 0x4E_u8, b: 0x89_u8, a: 255_u8)
      RUN_NEXT_BAND  = Raylib::Color.new(r: 0xCF_u8, g: 0xE3_u8, b: 0xF5_u8, a: 255_u8)
      RUN_FAIL_BAND  = Raylib::Color.new(r: 0xF0_u8, g: 0xD3_u8, b: 0xCF_u8, a: 255_u8)
      # A condition that skipped the run (slice RL6, rl6-04): gray, as a
      # line that did not run.
      RUN_SKIPPED      = Raylib::Color.new(r: 0x87_u8, g: 0x87_u8, b: 0x87_u8, a: 255_u8)
      RUN_SKIPPED_BAND = Raylib::Color.new(r: 0xE8_u8, g: 0xE8_u8, b: 0xE8_u8, a: 255_u8)
      RUN_TRACK        = Raylib::Color.new(r: 0xE2_u8, g: 0xE2_u8, b: 0xE2_u8, a: 255_u8)
      RUN_THUMB        = Raylib::Color.new(r: 0xA8_u8, g: 0xA8_u8, b: 0xA8_u8, a: 255_u8)
      # A line whose call reaches a verb note changed since acceptance
      # (slice 4a), the amber vn-unaccepted-by-verb draws.
      RUN_CHANGED      = Raylib::Color.new(r: 0xB2_u8, g: 0x6A_u8, b: 0x00_u8, a: 255_u8)
      RUN_VERB_CHANGED = "a verb it calls changed"

      # The bar's status while only a schedule waits for an acceptance
      # (plan 430, ACCEPTOFF): the recipe runs by hand, its schedule not.
      SCHEDULE_UNACCEPTED = "schedule not accepted"

      # Where the bar (or the panel, with the bar as its header) starts, or
      # nil when the open note shows none. Computed from the layout, not
      # remembered from a draw, so a click resolves the same with or
      # without a frame between (a script runs before any frame).
      #
      # Never above the content area's top: on a short window, or with a
      # drawer taking height, the panel would otherwise start off screen
      # while the accept panel's arithmetic counted those rows as drawn,
      # and "the end has been on screen" would hold for text nobody saw
      # (burl-support2's V1). Clamped, the panel fills the content area
      # and scrolls.
      def recipe_run_top : Int32?
        return nil unless recipe_bar?
        state = recipe_run_state
        # An example's note covers the whole body pane (rl7-05).
        return 0 if state.try(&.panel.example_note?)
        top = state && !state.panel.none? ? content_h - RUN_PANEL_H : content_h - RUN_BAR_H
        Math.max(0, top)
      end

      # The bar's buttons as laid out, `{x, y, w, h, text, action}`.
      def recipe_run_buttons(top : Int32) : Array({Int32, Int32, Int32, Int32, String, String})
        label, buttons, right = recipe_run_bar_parts
        x = @body_pane_x + RUN_PAD + measure_text(recipe_bar_word, MENU_FONT_SIZE, Fonts::Face::Bold) + RUN_PAD
        x += measure_text(label, MENU_FONT_SIZE, Fonts::Face::Bold) + RUN_PAD unless label.empty?
        fix = buttons.find { |_, a| a == "recipe-fix" }
        buttons = buttons.reject { |_, a| a == "recipe-accept" || a == "recipe-fix" }
        buttons << {"read and accept", "recipe-accept"} if recipe_unaccepted_status?(right)
        boxes = buttons.map do |text, action|
          w = measure_text(text, MENU_FONT_SIZE) + 16
          box = {x, top + 6, w, RUN_BAR_H - 12, text, action}
          x += w + 8
          box
        end
        if fix
          w = measure_text(fix[0], MENU_FONT_SIZE) + 16
          fx = @body_pane_x + @body_pane_width - RUN_PAD - measure_text(right, MENU_FONT_SIZE) - 8 - w
          boxes << {fx, top + 6, w, RUN_BAR_H - 12, fix[0], fix[1]}
        end
        boxes
      end

      # Whether (px, py) is on the bar or the panel. The editor's press
      # router asks it too (`PressRoute`'s `ClickRecipeRun`): the bar sits
      # inside the body pane, so without it a real press there in the editor
      # put the caret on the text behind the bar and fired nothing (BARHIT).
      def on_recipe_run?(px : Int32, py : Int32) : Bool
        top = recipe_run_top || return false
        px >= @body_pane_x - 1 && px < @body_pane_x + @body_pane_width && py >= top && py < content_h
      end

      # A click on the bar or panel: a button runs its action, and anywhere
      # else on them is the panel's too, never the recipe text underneath
      # (found on a real display, where a click on the panel's body started
      # editing the recipe behind it). True when the click was the panel's.
      def recipe_run_clicked!(px : Int32, py : Int32) : Bool
        return false unless on_recipe_run?(px, py)
        top = recipe_run_top || return false
        hit = recipe_run_buttons(top).find { |x, y, w, h, _, _| px >= x && px < x + w && py >= y && py < y + h }
        if hit
          recipe_bar_act!(hit[5])
          return true
        end
        return true if recipe_set_link_clicked!(px, py)
        return true if recipe_list_link_clicked!(px, py)
        return true if recipe_binding_link_clicked!(px, py)
        return true if recipe_schedule_status_clicked!(px, py, top)
        return true if recipe_example_note_clicked!(px, py)
        recipe_verb_clicked!(px, py)
        true
      end

      # A run bar button pressed: in src, leave it first, as Esc does,
      # keeping the text as typed, then do what the button says (plan 2763
      # item 6, Paul 2026-12-20: "they should just force it out of src once
      # I click any"). A leave refused under a held lock keeps the editor
      # and does nothing, as Esc would. The buttons in the recipe's text
      # (a lint row's fix, an Example line's run) are not the bar's and
      # stay in src (burl-coordinator, 2026-12-21).
      def recipe_bar_act!(action : String) : Nil
        return if @mode == Mode::EditBody && !leave_body_editor!
        @actions[action].call
      end

      # --- the recipe's lines ---------------------------------------------

      # The run mark for one wrapped segment of the recipe: a bar in the
      # gutter, and for the next and the failed step a band behind the row.
      private def draw_recipe_run_segment(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32) : Nil
        draw_recipe_example_button(wl, y)
        ink, band = recipe_run_mark(wl.logical_row + 1) || return
        Raylib.draw_rectangle(@body_pane_x + 1, y - 1, LINT_BAR_W, ROW_HEIGHT - 2, ink)
        Raylib.draw_rectangle(body_text_x, y - 2, body_text_width, ROW_HEIGHT, band) if band
      end

      # The mark for note line `line`, as the open recipe's run has it.
      private def recipe_run_mark(line : Int32) : {Raylib::Color, Raylib::Color?}?
        run = recipe_run_state.try(&.run) || return recipe_example_mark(line) || recipe_changed_mark(line)
        recipe_condition_mark(run, line).try { |mark| return mark }
        at = run.records.index { |r| r.step.line == line }
        # The row a set step failed at, marked in the gutter (rl4-04).
        return {LINT_INK, nil} if !at && recipe_failed_row_line(run) == line
        return nil unless at
        outcome = run.records[at].outcome
        return {RUN_OK, nil} if outcome.written? || outcome.already_done? || outcome.skipped?
        return {LINT_INK, RUN_FAIL_BAND} if outcome.failed?
        following = run.next_index
        return nil if run.at_gate?
        going = run.status.paused? || recipe_run_state.try { |state| recipe_starting?(state) }
        return nil unless going && following && following == at
        {RUN_NEXT, RUN_NEXT_BAND}
      end

      # With no run, the line whose call reaches a verb note changed since
      # the recipe was accepted gets an amber bar (REVIEW 1528 item 1,
      # vn-unaccepted-by-verb).
      private def recipe_changed_mark(line : Int32) : {Raylib::Color, Raylib::Color?}?
        return nil unless recipe_acceptance_counts?
        _, at = recipe_changed_verb || return nil
        at == line ? {RUN_CHANGED, nil} : nil
      end

      # The bar's right-hand words when "read and accept" belongs beside
      # them.
      def recipe_unaccepted_status?(right : String) : Bool
        right == "not accepted" || right == RUN_VERB_CHANGED || right == SCHEDULE_UNACCEPTED
      end

      # Whether the bar draws button `action` dimmed while it says
      # `right`: step through and run on a recipe that is not accepted,
      # for either reason (Paul, on plan 430's slice 4a question: "Dim
      # them in both unaccepted states ... one look, as the frame drew
      # it", vn-unaccepted-by-verb); and the accept panel's "accept" until
      # the end of what it accepts has been on screen (F3, frame
      # f3-scroll-top). A dimmed button still takes its click, and its
      # action refuses in the footer, saying why.
      def recipe_run_dimmed?(action : String, right : String) : Bool
        case action
        when "recipe-step", "recipe-run" then Burl::Recipe::Acceptance.gates_runs? && recipe_unaccepted_status?(right)
        when "recipe-accept-confirm"     then !recipe_accept_end_seen?
        else                                  false
        end
      end

      # The bar as the manifest writes it: `label | button, button | right`,
      # a dimmed button `name (dimmed)`, and "read and accept" where the bar
      # offers it.
      private def recipe_run_bar_line(label : String, buttons : Array({String, String}), right : String) : String
        shown = buttons.map { |text, action| recipe_run_dimmed?(action, right) ? "#{text} (dimmed)" : text }
        shown << "read and accept" if recipe_unaccepted_status?(right)
        "#{label} | #{shown.join(", ")} | #{right}".rstrip
      end

      # --- the bar and panel ---------------------------------------------

      # The bar, the marks and the accept panel's lines as this frame drew
      # them, for the manifest. It is written after the window and the
      # database have closed, and after quitting kept an away edit and put
      # the editor back to the file's text, so anything asked for then
      # reads the notebook on a closed pool (which raised while it was
      # away: v1.74.0's KNOWN crash was this, never a frame) or describes
      # text the frame did not show (the accept panel's "read to the end"
      # in the manifest beside a live "accept" on screen). Empty when this
      # frame drew none. The accept panel's lines are its own file's
      # (`@drawn_accept_lines`, app_recipe_accept_panel.cr).
      @drawn_run_bar : String? = nil
      @drawn_run_marks = ""

      private def draw_recipe_run : Nil
        recipe_runs_follow_selection!
        @drawn_run_bar = nil
        forget_drawn_accept_lines!
        forget_drawn_run_panel!
        # Every line's mark, as the gutter draws them; only for a note with
        # a bar, since a mark needs one and asking costs per line.
        @drawn_run_marks = recipe_run_bar? ? (1..@body_editor.line_count).compact_map { |n| recipe_run_mark_name(n).try { |m| "#{n}:#{m}" } }.join(",") : ""
        top = recipe_run_top || return
        state = recipe_run_state
        open = state && !state.panel.none?
        # The bar, or bar and panel, from `top` to the content area's bottom:
        # `top` is `content_h - RUN_BAR_H` or `content_h - RUN_PANEL_H`
        # (`#recipe_run_top`), never a function of the pane's own top, so a
        # row above the note (`#path_row_h`) does not move it. Named so a
        # render proof can tell this box from text that shifted.
        record_region("body.recipe_run", @body_pane_x - 1, top, @body_pane_width + 1, content_h - top)
        Raylib.draw_rectangle(@body_pane_x - 1, top, @body_pane_width + 1, content_h - top, RUN_PANEL_BG) if open
        Raylib.draw_rectangle(@body_pane_x - 1, top, @body_pane_width + 1, RUN_BAR_H, RUN_BAR_BG)
        draw_recipe_run_bar(state, top)
        return unless state && open
        case state.panel
        when .preview?
          if recipe_verb_bar?
            draw_recipe_verb_preview(state, top + RUN_BAR_H + RUN_PAD)
          else
            draw_recipe_preview(state, top + RUN_BAR_H + RUN_PAD)
          end
        when .steps?        then draw_recipe_steps(state, top + RUN_BAR_H + RUN_PAD)
        when .accept?       then draw_recipe_accept(top + RUN_BAR_H + RUN_PAD)
        when .schedule?     then draw_recipe_history(top + RUN_BAR_H + RUN_PAD)
        when .examples?     then draw_recipe_examples(top + RUN_BAR_H + RUN_PAD)
        when .example_note? then draw_recipe_example_note(top + RUN_BAR_H + RUN_PAD)
        end
      end

      # The bar's words, its buttons and what it says on the right.
      def recipe_run_bar_parts : {String, Array({String, String}), String}
        return recipe_verb_bar_parts if recipe_verb_bar?
        if due = recipe_due_bar
          return due
        end
        state = recipe_run_state
        run = state.try(&.run)
        if state && !state.panel.none?
          return recipe_panel_bar(state)
        end
        if run && run.status.paused?
          return {"paused at line #{run.records[run.next_index || 0].step.line}",
                  [{"continue", "recipe-continue"}, {"stop", "recipe-stop"}],
                  "real run  .  #{recipe_written_lines(run)}"}
        end
        buttons = [{"preview", "recipe-preview"}, {"step through", "recipe-step"}, {"run", "recipe-run"}]
        buttons << {"go on", "recipe-go-on"} if recipe_held_words
        buttons << {"stop", "recipe-stop"} if recipe_trigger_active?
        count = recipe_example_count
        buttons << {"examples (#{count})", "recipe-examples"} if count > 0
        # "fix N" (RECIPEFIX, frame fix-02-offered): the marked lines a fix
        # answers, drawn on the right beside the problem count.
        fixable = recipe_fixable_lines
        buttons << {"fix #{fixable}", "recipe-fix"} if fixable > 0
        {"", buttons, recipe_bar_status}
      end

      private def recipe_panel_bar(state : RecipeRunState) : {String, Array({String, String}), String}
        return recipe_accept_bar if state.panel.accept?
        return {"", [{"close", "recipe-close"}], ""} if state.panel.schedule?
        if state.panel.example_note? && (view = recipe_example_view)
          return recipe_example_view_bar(view)
        end
        if state.panel.examples? && (examples = recipe_examples_state)
          return {"examples", [{"run again", "recipe-examples"}, {"close", "recipe-close"}], recipe_examples_summary(examples)}
        end
        run = state.run
        unless run
          return {"preview", [{"run it", "recipe-run"}, {"step through", "recipe-step"}, {"close", "recipe-close"}],
                  "nothing is written"}
        end
        if recipe_starting?(state)
          # A list off the window can be stopped; one on it cannot (note 2897).
          stop = recipe_working? ? [{"stop", "recipe-stop"}] : [] of {String, String}
          return {"run", stop, "running  .  #{state.started}"}
        end
        undo = state.undo_tag && !state.undone ? [{"undo this run", "recipe-undo-run"}] : [] of {String, String}
        case run.status
        when .paused?
          {"step through", recipe_paused_buttons(run), "#{recipe_step_count(run)}  .  real run, paused"}
        when .failed?
          failed = run.records.find(&.outcome.failed?).try(&.step.line)
          {"run", undo + [{"close", "recipe-close"}], "stopped at line #{failed}  .  #{state.started}"}
        when .skipped?
          {"run", [{"close", "recipe-close"}], "skipped  .  #{state.started}"}
        when .stopped?
          left = state.undone ? "this run was undone" : "stopped by you#{recipe_stopped_at(run)}"
          {"step through", undo + [{"close", "recipe-close"}], "#{left}  .  #{state.started}"}
        else
          {"run", undo + [{"close", "recipe-close"}], "done  .  #{state.started}"}
        end
      end

      # A paused run's buttons (REVIEW 1528 item 3, vn-step-at-verb and
      # vn-step-into). "step into" is there when the next step calls a verb
      # note, at any depth; "step out" while a verb note is being stepped
      # through.
      private def recipe_paused_buttons(run : Burl::Recipe::Run) : Array({String, String})
        buttons = [{"step", "recipe-step"}]
        # Not while step into shows a list call read-only: step and continue
        # are what run it now (frame rl8-10).
        buttons << {"step into", "recipe-step-into"} if run.looking.nil? && run.frames.last.next_record.try(&.call?)
        buttons << {"step out", "recipe-step-out"} if run.frames.size > 1
        buttons + [{"continue", "recipe-continue"}, {"stop", "recipe-stop"}]
      end

      # "step N of M": the steps done, as the shipped bar counts them. In
      # the recipe's own frame those are the recipe's steps; inside a verb
      # note they are every step that runs a built-in, the verb's own
      # included, so the count moves at each step the person takes
      # (burl-coordinator, 2026-11-20).
      private def recipe_step_count(run : Burl::Recipe::Run) : String
        if run.frames.size > 1
          leaves = run.records.flat_map(&.leaves)
          return "step #{leaves.count { |r| !r.outcome.pending? }} of #{leaves.size}"
        end
        "step #{run.next_index || 0} of #{run.records.size}"
      end

      private def recipe_stopped_at(run : Burl::Recipe::Run) : String
        index = run.next_index || return ""
        " at line #{run.records[index].step.line}"
      end

      # The bar's status with no run: its problems, or whether this machine
      # accepted it.
      #
      # Asked on every draw of a recipe note, and the draw is outside the
      # frame loop's rescue. Its reads (the lint resolving the recipe's
      # links, the acceptance query) go through the database's open
      # connection, which keeps working while the notebook is moved away:
      # no drawn frame has raised here (probes, plan 430). They raise
      # `PathEmptyRefused` only on a new connection, which the harness's
      # manifest once asked for after the database closed (v1.74.0's KNOWN
      # crash; it now reports `@drawn_run_bar`). Kept for the day a read
      # does need a new connection while the notebook is away: the last
      # status this note had stands (none when it had none), and
      # it is asked again once the notebook is back.
      private def recipe_bar_status : String
        id = @body_note_id || return ""
        @recipe_kept.status[id] = recipe_bar_status_now(id)
      rescue Burl::PathEmptyRefused
        id = @body_note_id
        id ? @recipe_kept.status.fetch(id, Burl::Recipe::Acceptance.gates_runs? ? "not accepted" : "") : ""
      end

      private def recipe_bar_status_now(id : Int64) : String
        text = @body_editor.text
        count = recipe_problem_count(id, text)
        return Burl::Recipe::Run.problems(count) if count > 0
        return "" unless recipe_acceptance_counts?
        gated = Burl::Recipe::Acceptance.gates_runs?
        if recipe_accepted?
          return recipe_auto_status || (gated ? "accepted on this machine" : "")
        end
        return recipe_trigger_parent && !recipe_schedule_status ? "not accepted" : SCHEDULE_UNACCEPTED unless gated
        recipe_changed_verb ? RUN_VERB_CHANGED : "not accepted"
      end

      # "lines 3 and 4 written".
      def recipe_written_lines(run : Burl::Recipe::Run) : String
        lines = run.records.select(&.outcome.written?).map(&.step.line.to_s)
        return "nothing written" if lines.empty?
        return "line #{lines[0]} written" if lines.size == 1
        "lines #{lines[0...-1].join(", ")} and #{lines[-1]} written"
      end

      private def draw_recipe_run_bar(state : RecipeRunState?, top : Int32) : Nil
        label, buttons, right = recipe_run_bar_parts
        @drawn_run_bar = recipe_run_bar_line(label, buttons, right)
        y = top + (RUN_BAR_H - MENU_FONT_SIZE) // 2
        x = @body_pane_x + RUN_PAD
        draw_text(recipe_bar_word, x, y, MENU_FONT_SIZE, Chrome.ink, Fonts::Face::Bold)
        x += measure_text(recipe_bar_word, MENU_FONT_SIZE, Fonts::Face::Bold) + RUN_PAD
        draw_text(label, x, y, MENU_FONT_SIZE, Chrome.ink, Fonts::Face::Bold) unless label.empty?
        recipe_run_buttons(top).each do |bx, by, bw, bh, text, action|
          Raylib.draw_rectangle(bx, by, bw, bh, RUN_BUTTON_BG)
          ink = recipe_run_dimmed?(action, right) ? link_picker_detail_color : Chrome.ink
          draw_text(text, bx + 8, y, MENU_FONT_SIZE, ink)
        end
        ink = right.ends_with?("problem") || right.ends_with?("problems") ? LINT_INK : link_picker_detail_color
        rx = @body_pane_x + @body_pane_width - RUN_PAD - measure_text(right, MENU_FONT_SIZE)
        draw_text(right, rx, y, MENU_FONT_SIZE, ink)
      end
    end
  end
end

require "./app_recipe_run_panel"
require "./app_recipe_run_sets"
require "./app_recipe_run_tasks"
require "./app_recipe_run_conditions"
require "./app_recipe_accept_panel"
require "./app_recipe_verb_preview"
require "./app_recipe_verb_clauses"

module Burl
  module UI
    class App
      # The mark on note line `line` by name, for the manifest.
      def recipe_run_mark_name(line : Int32) : String?
        ink, _ = recipe_run_mark(line) || return nil
        case ink
        when RUN_OK      then "ok"
        when RUN_NEXT    then "next"
        when RUN_CHANGED then "changed"
        when RUN_SKIPPED then "skipped"
        else                  "failed"
        end
      end
    end
  end
end

module Burl
  module UI
    class App
      # The footer's click targets, then the RUN bar and panel, then a lint
      # reason's fix button: the arms `#handle_click` takes before any
      # pane, joined so its router stays under the complexity limit.
      # The To accept page covers the last three, so they take no press
      # while it is shown.
      private def footer_or_run_clicked!(px : Int32, py : Int32) : Bool
        return true if footer_target_clicked!(px, py)
        return false if to_accept_page_shown?
        recipe_run_clicked!(px, py) || recipe_fix_clicked!(px, py) || recipe_example_button_clicked!(px, py)
      end
    end
  end
end
