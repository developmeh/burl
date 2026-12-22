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
            j.field "reason_rows", recipe_reason_row_count
            # The 1-based lines whose reason the last frame drew a fix
            # button after (RECIPEFIX).
            j.field "fix_buttons", recipe_fix_button_lines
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
            # A step's card on a rest (RL8 unit 7): the row it is for (-1 for
            # none), and its lines as drawn, each section's phrase line as
            # `heading phrase  detail`, then its doc as `label text`, then
            # the open line and the muted lines.
            j.field "hover" do
              card = recipe_hover_shown.try { |r| recipe_hover_card_for(r) }
              j.object do
                j.field "row", card ? recipe_hover_shown : -1
                # The visual row its line ends on and the one it opens under.
                rows = card ? recipe_hover_rows : nil
                j.field "line_row", rows.try(&.[0]) || -1
                j.field "below_row", rows.try(&.[1]) || -1
                j.field "lines" do
                  j.array { (card ? recipe_hover_lines(card) : [] of String).each { |l| j.string(l) } }
                end
              end
            end
            # The names lit in the text, as `line:start`, and the open card's
            # lines (slice NAMES).
            j.field "names" do
              named = recipe_name_shown.try { |place| recipe_name_card_for(place) }
              j.object do
                j.field("lit") { j.array { recipe_names_lit.each { |place| j.string("#{place.line}:#{place.start}") } } }
                j.field("card") { j.array { (named ? recipe_name_card_lines(named) : [] of String).each { |line| j.string(line) } } }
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
          # The bar, the marks and the accept panel's lines are the ones the
          # photographed frame drew, never asked for now: see
          # `@drawn_run_bar` (app_recipe_run_draw.cr). A dimmed button is
          # written `name (dimmed)`.
          bar = recipe_bar?
          j.field "bar", bar ? (@drawn_run_bar || "") : ""
          state = recipe_run_state
          j.field "panel", state.try(&.panel.to_s.downcase) || "none"
          # Each recipe line carrying a run mark, `line:ok`, `line:next`,
          # `line:skipped` (a condition that skipped the run, slice RL6)
          # or `line:failed`, as the gutter draws them.
          j.field "marks", bar ? @drawn_run_marks : ""
          run = state.try(&.run)
          j.field "status", run.try(&.status.to_s.downcase) || ""
          j.field "steps" { j.array { run.try { |r| recipe_step_lines(r).each { |t, _| j.string t } } } }
          # The right column and a preview's lines as the frame drew them
          # (`@drawn_run_detail`, app_recipe_run_panel.cr): they name notes
          # by title, a read this must not make after the database closed.
          j.field "detail" do
            j.array { bar ? @drawn_run_detail.each { |t| j.string t } : nil }
          end
          j.field "accept" do
            j.array { state.try { |s| s.panel.accept? && bar ? @drawn_accept_lines.each { |t| j.string t } : nil } }
          end
          j.field "schedule" do
            j.array { state.try { |s| s.panel.schedule? && bar ? @drawn_run_schedule.each { |t| j.string t } : nil } }
          end
          j.field "preview" do
            j.array { state.try { |s| s.panel.preview? && bar ? @drawn_run_preview.each { |t| j.string t } : nil } }
          end
          # The `Example:` headers carrying "run example" in this frame.
          j.field "example_buttons", bar ? recipe_example_buttons_drawn.join(",") : ""
          # The examples panel's list as drawn (plan 430 RL7); its right
          # column is `detail`.
          j.field "examples" do
            j.array { state.try { |s| s.panel.examples? && bar ? @drawn_run_examples.each { |t| j.string t } : nil } }
          end
          # An example's note as the view drew it.
          j.field "example_note" do
            j.array { bar ? recipe_example_view_drawn.each { |t| j.string t } : nil }
          end
        end
      end
    end
  end
end
