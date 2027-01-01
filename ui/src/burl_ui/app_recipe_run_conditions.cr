require "./app"

module Burl
  module UI
    # A recipe's `Skip if` and `Only if` lines in the RUN panel (plan 430,
    # slice RL6; frames rl6-03 to rl6-06, REVIEW 2149). A condition is the
    # first row of STEPS, and the right column says what it found in plain
    # words: "Skipped: Inbox has 0 open tasks, not 1." A skipped run writes
    # nothing, so it has nothing to undo and no override.
    @[Part("window")]
    class App
      # The condition's line as a person reads it, trimmed: a link a run
      # bound to its note (`[[Inbox::<id>]]`) shows without the id, as the
      # editor draws it.
      private def recipe_condition_text(checked : Burl::Recipe::Run::Checked) : String
        line = @body_editor.text.split('\n')[checked.condition.line - 1]?.try(&.strip) || ""
        line.gsub(/\[\[([^\]]*?)::[0-9a-f]+\]\]/) { "[[#{$~[1]}]]" }
      end

      private def recipe_condition_key(checked : Burl::Recipe::Run::Checked) : String
        checked.condition.skip ? "Skip if" : "Only if"
      end

      private def recipe_truth(checked : Burl::Recipe::Run::Checked) : String
        checked.verdict.truth ? "true" : "false"
      end

      # STEPS' rows for the conditions checked: "ok" for one that let the
      # run go on, "-" for the one that skipped it, and ">" for the one
      # step-through stopped on.
      def recipe_condition_rows(run : Burl::Recipe::Run) : Array({String, Symbol})
        run.checked.map_with_index do |checked, i|
          head = "line #{checked.condition.line}  #{recipe_condition_key(checked)}"
          if run.at_gate? && i == run.checked.size - 1
            {">  #{head}", :next}
          elsif checked.stops?
            {"-   #{head}  #{recipe_truth(checked)}", :ink}
          else
            {"ok  #{head}  #{recipe_truth(checked)}", :ok}
          end
        end
      end

      # The right column's CONDITION section: each condition checked, what
      # it found, and what that did to the run.
      def recipe_condition_details(run : Burl::Recipe::Run) : Array({String, Symbol})
        lines = [] of {String, Symbol}
        run.checked.each do |checked|
          lines << {"CONDITION, line #{checked.condition.line}", :hint}
          lines << {recipe_condition_text(checked), :ink}
          says = checked.verdict.says
          truth = recipe_truth(checked).capitalize
          lines << if checked.stops?
            {"Skipped: #{says}.", :ink}
          elsif run.at_gate?
            {"#{truth}: #{says}.", :ok}
          else
            {"#{truth}: #{says}, so the run went on.", :ok}
          end
        end
        if run.status.skipped?
          lines << {"", :ink}
          lines << {"Nothing was changed.", :ink}
        elsif run.at_gate? && (first = run.records.first?)
          lines << {"Press step to run line #{first.step.line}. Nothing has changed yet.", :hint}
        end
        lines
      end

      # A preview's conditions, onto `lines`. True when one would skip the
      # run, which is then all the preview says (rl6-05).
      def recipe_preview_conditions(state : RecipeRunState, lines : Array({Int32, String, Symbol})) : Bool
        state.conditions.each do |checked|
          lines << {0, "line #{checked.condition.line}   #{recipe_condition_key(checked)}", :bold}
          truth = recipe_truth(checked).capitalize
          lines << {1, "#{truth}: #{checked.verdict.says}.", checked.stops? ? :ink : :ok}
        end
        return false unless state.conditions.last?.try(&.stops?)
        lines << {0, "Run now, it would be skipped and nothing would change.", :hint}
        true
      end

      # The editor's mark for a condition's line once a run has checked
      # it: green when it let the run go on, gray with a band when it
      # skipped it, and the next-step band while step-through stops on it.
      private def recipe_condition_mark(run : Burl::Recipe::Run, line : Int32) : {Raylib::Color, Raylib::Color?}?
        at = run.checked.index { |c| c.condition.line == line } || return nil
        checked = run.checked[at]
        return {RUN_NEXT, RUN_NEXT_BAND} if run.at_gate? && at == run.checked.size - 1
        return {RUN_SKIPPED, RUN_SKIPPED_BAND} if checked.stops?
        {RUN_OK, nil}
      end
    end
  end
end
