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

      # `Skip if missed` (ADR-0061): the recipe line that opts out of a late
      # run. A line of the recipe beside `Schedule:`, not a step.
      def self.skip_line?(tokens : Array(Token)) : Bool
        tokens.size == 3 && tokens.map(&.text.downcase) == %w[skip if missed]
      end

      # A schedule line, which no step reads: `Schedule: ...` or `Skip if
      # missed`.
      def self.line?(tokens : Array(Token)) : Bool
        tokens[0].text == WORD || skip_line?(tokens)
      end

      # `text` stripped, when it is a `Schedule:` line; nil otherwise.
      def self.line_text?(text : String) : String?
        stripped = text.strip
        stripped if stripped == WORD || stripped.starts_with?("#{WORD} ")
      end

      # The recipe's `Schedule:` line read as a rule, or nil when it has
      # none or has one that `BurlRecipe::Schedule.check` would mark.
      def self.rule_of(doc : Document) : Rule?
        doc.body_lines.each do |i|
          words = line_text?(doc.text(i)) || next
          return Rule.parse(words[WORD.size..])
        end
        nil
      end

      def self.skip_if_missed?(doc : Document) : Bool
        doc.body_lines.any? { |i| doc.text(i).strip.downcase.split == %w[skip if missed] }
      end

      # Each cron field's name and the values it takes, minute first.
      CRON_FIELDS = [{"minute", 0, 59}, {"hour", 0, 23}, {"day of month", 1, 31},
                     {"month", 1, 12}, {"day of week", 0, 7}]

      # One cron field: `*`, a number, `a-b`, a step on either (`*/5`,
      # `1-10/2`), or a comma list of those, each number inside its
      # field's range.
      def self.cron_field?(field : String, low : Int32, high : Int32) : Bool
        field.split(',').all? do |part|
          base, slash, step = part.partition('/')
          next false if !slash.empty? && !(step.to_i? || 0).positive?
          next true if base == "*"
          a, dash, b = base.partition('-')
          nums = dash.empty? ? [a] : [a, b]
          values = nums.map(&.to_i?)
          next false if values.any?(Nil)
          ints = values.compact
          ints.all? { |v| low <= v <= high } && (ints.size == 1 || ints[0] <= ints[1])
        end
      end
    end
  end
end
