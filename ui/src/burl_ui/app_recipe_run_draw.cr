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

      # Where the bar (or the panel, with the bar as its header) starts, or
      # nil when the open note shows none. Computed from the layout, not
      # remembered from a draw, so a click resolves the same with or
      # without a frame between (a script runs before any frame).
      def recipe_run_top : Int32?
        return nil unless recipe_run_bar?
        state = recipe_run_state
        state && !state.panel.none? ? content_h - RUN_PANEL_H : content_h - RUN_BAR_H
      end

      # The bar's buttons as laid out, `{x, y, w, h, text, action}`.
      def recipe_run_buttons(top : Int32) : Array({Int32, Int32, Int32, Int32, String, String})
        label, buttons, right = recipe_run_bar_parts
        x = @body_pane_x + RUN_PAD + measure_text("RUN", MENU_FONT_SIZE, Fonts::Face::Bold) + RUN_PAD
        x += measure_text(label, MENU_FONT_SIZE, Fonts::Face::Bold) + RUN_PAD unless label.empty?
        buttons = buttons.reject { |_, a| a == "recipe-accept" }
        buttons << {"read and accept", "recipe-accept"} if right == "not accepted"
        buttons.map do |text, action|
          w = measure_text(text, MENU_FONT_SIZE) + 16
          box = {x, top + 6, w, RUN_BAR_H - 12, text, action}
          x += w + 8
          box
        end
      end

      # A click on the bar or panel: a button runs its action, and anywhere
      # else on them is the panel's too, never the recipe text underneath
      # (found on a real display, where a click on the panel's body started
      # editing the recipe behind it). True when the click was the panel's.
      def recipe_run_clicked!(px : Int32, py : Int32) : Bool
        top = recipe_run_top || return false
        return false unless px >= @body_pane_x - 1 && px < @body_pane_x + @body_pane_width && py >= top && py < content_h
        hit = recipe_run_buttons(top).find { |x, y, w, h, _, _| px >= x && px < x + w && py >= y && py < y + h }
        @actions[hit[5]].call if hit
        true
      end

      # --- the recipe's lines ---------------------------------------------

      # The run mark for one wrapped segment of the recipe: a bar in the
      # gutter, and for the next and the failed step a band behind the row.
      private def draw_recipe_run_segment(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32) : Nil
        ink, band = recipe_run_mark(wl.logical_row + 1) || return
        Raylib.draw_rectangle(@body_pane_x + 1, y - 1, LINT_BAR_W, ROW_HEIGHT - 2, ink)
        Raylib.draw_rectangle(body_text_x, y - 2, body_text_width, ROW_HEIGHT, band) if band
      end

      # The mark for note line `line`, as the open recipe's run has it.
      private def recipe_run_mark(line : Int32) : {Raylib::Color, Raylib::Color?}?
        run = recipe_run_state.try(&.run) || return nil
        at = run.records.index { |r| r.step.line == line }
        return nil unless at
        outcome = run.records[at].outcome
        return {RUN_OK, nil} if outcome.written? || outcome.already_done?
        return {LINT_INK, RUN_FAIL_BAND} if outcome.failed?
        following = run.next_index
        return nil unless run.status.paused? && following && following == at
        {RUN_NEXT, RUN_NEXT_BAND}
      end

      # --- the bar and panel ---------------------------------------------

      private def draw_recipe_run : Nil
        recipe_runs_follow_selection!
        top = recipe_run_top || return
        state = recipe_run_state
        open = state && !state.panel.none?
        Raylib.draw_rectangle(@body_pane_x - 1, top, @body_pane_width + 1, content_h - top, RUN_PANEL_BG) if open
        Raylib.draw_rectangle(@body_pane_x - 1, top, @body_pane_width + 1, RUN_BAR_H, RUN_BAR_BG)
        draw_recipe_run_bar(state, top)
        return unless state && open
        case state.panel
        when .preview? then draw_recipe_preview(state, top + RUN_BAR_H + RUN_PAD)
        when .steps?   then draw_recipe_steps(state, top + RUN_BAR_H + RUN_PAD)
        end
      end

      # The bar's words, its buttons and what it says on the right.
      def recipe_run_bar_parts : {String, Array({String, String}), String}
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
        {"", [{"preview", "recipe-preview"}, {"step through", "recipe-step"}, {"run", "recipe-run"}],
         recipe_bar_status}
      end

      private def recipe_panel_bar(state : RecipeRunState) : {String, Array({String, String}), String}
        run = state.run
        unless run
          return {"preview", [{"run it", "recipe-run"}, {"step through", "recipe-step"}, {"close", "recipe-close"}],
                  "nothing is written"}
        end
        undo = state.undo_tag && !state.undone ? [{"undo this run", "recipe-undo-run"}] : [] of {String, String}
        case run.status
        when .paused?
          index = run.next_index || 0
          {"step through", [{"step", "recipe-step"}, {"continue", "recipe-continue"}, {"stop", "recipe-stop"}],
           "step #{index} of #{run.records.size}  .  real run, paused"}
        when .failed?
          failed = run.records.find(&.outcome.failed?).try(&.step.line)
          {"run", undo + [{"close", "recipe-close"}], "stopped at line #{failed}  .  #{state.started}"}
        when .stopped?
          left = state.undone ? "this run was undone" : "stopped by you#{recipe_stopped_at(run)}"
          {"step through", undo + [{"close", "recipe-close"}], "#{left}  .  #{state.started}"}
        else
          {"run", undo + [{"close", "recipe-close"}], "done  .  #{state.started}"}
        end
      end

      private def recipe_stopped_at(run : Burl::Recipe::Run) : String
        index = run.next_index || return ""
        " at line #{run.records[index].step.line}"
      end

      # The bar's status with no run: its problems, or whether this machine
      # accepted it.
      #
      # Asked on every draw of a recipe note, and the draw is outside the
      # frame loop's rescue. With the notebook moved away a read on the
      # lint's line raised `PathEmptyRefused` and took burl-ui down on the
      # next frame (v1.74.0, KNOWN; recipe-away-open, and probes at 21ae52bc
      # placing it on that line; which read on it raises is not placed).
      # Acceptance is a query too. While it is away the last status this
      # note had stands ("not accepted" when it had none), and it is asked
      # again once the notebook is back.
      private def recipe_bar_status : String
        id = @body_note_id || return ""
        @recipe_status_kept[id] = recipe_bar_status_now(id)
      rescue Burl::PathEmptyRefused
        id = @body_note_id
        id ? @recipe_status_kept.fetch(id, "not accepted") : ""
      end

      # The last status `#recipe_bar_status` read for each recipe note.
      @recipe_status_kept = {} of Int64 => String

      private def recipe_bar_status_now(id : Int64) : String
        text = @body_editor.text
        count = Burl::Recipe.lint(text, @body_format || "", recipe_vocabulary(id, text), id).size
        return Burl::Recipe::Run.problems(count) if count > 0
        recipe_accepted? ? "accepted on this machine" : "not accepted"
      end

      # "lines 3 and 4 written".
      def recipe_written_lines(run : Burl::Recipe::Run) : String
        lines = run.records.select(&.outcome.written?).map(&.step.line.to_s)
        return "nothing written" if lines.empty?
        return "line #{lines[0]} written" if lines.size == 1
        "lines #{lines[0...-1].join(", ")} and #{lines[-1]} written"
      end

      private def draw_recipe_run_bar(state : RecipeRunState?, top : Int32) : Nil
        label, _, right = recipe_run_bar_parts
        y = top + (RUN_BAR_H - MENU_FONT_SIZE) // 2
        x = @body_pane_x + RUN_PAD
        draw_text("RUN", x, y, MENU_FONT_SIZE, Chrome.ink, Fonts::Face::Bold)
        x += measure_text("RUN", MENU_FONT_SIZE, Fonts::Face::Bold) + RUN_PAD
        draw_text(label, x, y, MENU_FONT_SIZE, Chrome.ink, Fonts::Face::Bold) unless label.empty?
        recipe_run_buttons(top).each do |bx, by, bw, bh, text, _|
          Raylib.draw_rectangle(bx, by, bw, bh, RUN_BUTTON_BG)
          draw_text(text, bx + 8, y, MENU_FONT_SIZE, Chrome.ink)
        end
        ink = right.ends_with?("problem") || right.ends_with?("problems") ? LINT_INK : link_picker_detail_color
        rx = @body_pane_x + @body_pane_width - RUN_PAD - measure_text(right, MENU_FONT_SIZE)
        draw_text(right, rx, y, MENU_FONT_SIZE, ink)
      end
    end
  end
end

require "./app_recipe_run_panel"

module Burl
  module UI
    class App
      # The mark on note line `line` by name, for the manifest.
      def recipe_run_mark_name(line : Int32) : String?
        ink, _ = recipe_run_mark(line) || return nil
        case ink
        when RUN_OK   then "ok"
        when RUN_NEXT then "next"
        else               "failed"
        end
      end
    end
  end
end

module Burl
  module UI
    class App
      # The footer's click targets, then the RUN bar and panel: the two
      # arms `#handle_click` takes before any pane, joined so its router
      # stays under the complexity limit.
      private def footer_or_run_clicked!(px : Int32, py : Int32) : Bool
        footer_target_clicked!(px, py) || recipe_run_clicked!(px, py)
      end
    end
  end
end
