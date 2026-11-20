require "./app"

module Burl
  module UI
    class App
      # Plan 430 slice 2: a recipe's lint marks as the body pane holds
      # them, and the completer (app_recipe_complete.cr). Each mark is
      # `line:start-end message`, 1-based line and buffer columns, so a
      # rule names the same mark `burl_recipe_lint` answers with.
      # `reason_rows` is how many reason rows the last frame laid out (a
      # wrapped reason takes several),
      # which is the drawn half: a mark with no row under it is a reason
      # nobody can read.
      private def manifest_recipe(j : JSON::Builder) : Nil
        j.field "recipe" do
          j.object do
            j.field "lint" do
              j.array do
                recipe_lint_issues.sort_by { |i| {i.line, i.start} }.each do |issue|
                  j.string "#{issue.line}:#{issue.start}-#{issue.stop} #{issue.message}"
                end
              end
            end
            j.field "reason_rows", recipe_lint_slots.sum(&.rows)
            j.field "run" { manifest_recipe_run(j) }
            # The completer: whether it is up, at a step or a slot, each
            # row as `text  detail` (the detail after two spaces, none when
            # a row has none), the selected row, each doc line as
            # `label text`, and the muted line of keys.
            j.field "complete" do
              j.object do
                j.field "open", recipe_complete_open?
                j.field "stage", @rc_stage.to_s.downcase
                j.field "rows" do
                  j.array do
                    (recipe_complete_open? ? recipe_complete_rows : [] of {String, String}).each do |text, detail|
                      j.string(detail.empty? ? text : "#{text}  #{detail}")
                    end
                  end
                end
                j.field "selected", @rc_selected
                j.field "doc" do
                  j.array do
                    (recipe_complete_open? ? recipe_complete_doc : [] of {String, String}).each do |label, text|
                      j.string(label.empty? ? text : "#{label} #{text}")
                    end
                  end
                end
                j.field "footer", recipe_complete_open? ? recipe_complete_footer : ""
              end
            end
          end
        end
      end

      # The RUN bar and panel (plan 430 slice 3): the bar as
      # `label | button, button | right` (label empty when the bar has
      # none), which panel is open, the run's status, the STEPS column, the
      # right column, and a preview's lines; and (slice 4a) the accept
      # panel's lines.
      private def manifest_recipe_run(j : JSON::Builder) : Nil
        j.object do
          if recipe_run_bar?
            label, buttons, right = recipe_run_bar_parts
            # A dimmed button is written `name (dimmed)`.
            shown = buttons.map { |text, action| recipe_run_dimmed?(action, right) ? "#{text} (dimmed)" : text }
            shown << "read and accept" if recipe_unaccepted_status?(right)
            j.field "bar", "#{label} | #{shown.join(", ")} | #{right}"
          else
            j.field "bar", ""
          end
          state = recipe_run_state
          j.field "panel", state.try(&.panel.to_s.downcase) || "none"
          # Each recipe line carrying a run mark, `line:ok`, `line:next`
          # or `line:failed`, as the gutter draws them.
          j.field "marks", (1..@body_editor.line_count).compact_map { |n| recipe_run_mark_name(n).try { |m| "#{n}:#{m}" } }.join(",")
          run = state.try(&.run)
          j.field "status", run.try(&.status.to_s.downcase) || ""
          j.field "steps" { j.array { run.try { |r| recipe_step_lines(r).each { |t, _| j.string t } } } }
          j.field "detail" do
            j.array { (state && run) ? recipe_detail_lines(state, run).each { |t, _| j.string t } : nil }
          end
          j.field "accept" do
            j.array { state.try { |s| s.panel.accept? ? recipe_accept_lines.each { |_, t, _| j.string t } : nil } }
          end
          j.field "preview" do
            j.array { state.try { |s| s.panel.preview? ? recipe_preview_lines(s).each { |_, t, _| j.string t } : nil } }
          end
        end
      end
    end
  end
end
