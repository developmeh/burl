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
    end
  end
end
