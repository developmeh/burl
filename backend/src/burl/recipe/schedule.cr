module Burl
  module Recipe
    # The `Schedule:` line: when a recipe runs by itself. Its grammar is
    # small on purpose, because the linter checks it and autocomplete
    # offers it (plan 430, 2026-10-15). Paul's schedule ruling that day:
    # *"I want to be able to use rec: and due: on a ticked todo as a
    # schedule in a todo.txt but I also what the cron in a recipe"*, then,
    # by question prompt, *"Both: words, with cron as an escape hatch"*. So:
    #
    #     Schedule: a day starts
    #     Schedule: every weekday
    #     Schedule: every monday at 07:00
    #     Schedule: cron "0 7 * * 1-5"
    #
    # It was a `When` line until 2026-11-28, before any release ran one.
    # Paul then made it a meta line beside `Recipe:` (*"I do like the
    # Schedule: sibling to Recipe: and Description so the parser is Recipe,
    # meta amd indented steps"*), and `When` became a step keyword (plan
    # 430, "Recipe header and keywords"). An old `When` schedule line is
    # marked with the line to write instead, and schedules nothing.
    module Schedule
      # The word a schedule line starts with.
      WORD = "Schedule:"

      # `text` stripped, when it is a `Schedule:` line; nil otherwise.
      def self.line_text?(text : String) : String?
        stripped = text.strip
        stripped if stripped == WORD || stripped.starts_with?("#{WORD} ")
      end
    end
  end
end
