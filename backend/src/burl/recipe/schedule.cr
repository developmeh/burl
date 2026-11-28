require "levenshtein"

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

      # Whether `tokens` are a schedule written the old way: `When`, then
      # what a `Schedule:` line takes (`a day starts`, `every ...` or
      # `cron ...`). Any other line starting `When` is a step keyword.
      def self.old_line?(tokens : Array(Token)) : Bool
        return false unless tokens.size >= 2 && tokens[0].text == "When"
        words = tokens[1..].map(&.text.downcase)
        words == %w[a day starts] || words[0] == "every" || words[0] == "cron"
      end

      # `text` stripped, when it is a `Schedule:` line; nil otherwise.
      def self.line_text?(text : String) : String?
        stripped = text.strip
        stripped if stripped == WORD || stripped.starts_with?("#{WORD} ")
      end

      # The recipe's `Schedule:` line read as a rule, or nil when it has
      # none or has one that `check` would mark.
      def self.rule_of(doc : Document) : Rule?
        doc.body_lines.each do |i|
          words = line_text?(doc.text(i)) || next
          return Rule.parse(words[WORD.size..])
        end
        nil
      end

      def self.schedule_line?(doc : Document) : Bool
        doc.body_lines.any? { |i| line_text?(doc.text(i)) }
      end

      def self.skip_if_missed?(doc : Document) : Bool
        doc.body_lines.any? { |i| doc.text(i).strip.downcase.split == %w[skip if missed] }
      end

      DAYS = %w[day weekday weekend monday tuesday wednesday thursday friday saturday sunday]

      # Each cron field's name and the values it takes, minute first.
      CRON_FIELDS = [{"minute", 0, 59}, {"hour", 0, 23}, {"day of month", 1, 31},
                     {"month", 1, 12}, {"day of week", 0, 7}]

      # The problems with a `Schedule:` line, as issues on line `line`.
      # `tokens` are the line's tokens, the first being `Schedule:`.
      def self.check(tokens : Array(Token), line : Int32) : Array(Issue)
        rest = tokens[1..]
        if rest.empty?
          return [Issue.new(line, tokens[0].start, tokens[0].stop,
            "A schedule says when: \"Schedule: a day starts\", \"Schedule: every weekday at 07:00\" or \"Schedule: cron \\\"0 7 * * 1-5\\\"\".")]
        end
        words = rest.map(&.text.downcase)
        return [] of Issue if words == %w[a day starts]
        return cron(rest, line) if words[0] == "cron"
        return every(rest, line) if words[0] == "every"
        [Issue.new(line, rest[0].start, rest[-1].stop,
          "This is not a schedule: it starts \"a day starts\", \"every\" or \"cron\".")]
      end

      private def self.every(rest : Array(Token), line : Int32) : Array(Issue)
        issues = [] of Issue
        if rest.size < 2
          issues << Issue.new(line, rest[0].start, rest[0].stop, "Every what? One of #{DAYS.join(", ")}.")
          return issues
        end
        day = rest[1]
        unless DAYS.includes?(day.text.downcase)
          near = DAYS.min_by { |d| Levenshtein.distance(d, day.text.downcase) }
          hint = Levenshtein.distance(near, day.text.downcase) <= 2 ? "did you mean #{near}?" : "one of #{DAYS.join(", ")}."
          issues << Issue.new(line, day.start, day.stop, "\"#{day.text}\" is not a schedule word: #{hint}")
        end
        tail = rest[2..]
        return issues if tail.empty?
        if tail[0].text.downcase == "at" && tail.size == 2
          time = tail[1]
          issues << Issue.new(line, time.start, time.stop, "A time is written 07:00.") unless time?(time.text)
        elsif tail[0].text.downcase == "at" && tail.size == 1
          issues << Issue.new(line, tail[0].start, tail[0].stop, "At what time? A time is written 07:00.")
        else
          issues << Issue.new(line, tail[0].start, tail[-1].stop, "A schedule ends with its day, or \"at\" and a time.")
        end
        issues
      end

      private def self.time?(text : String) : Bool
        return false unless m = text.match(/\A(\d\d):(\d\d)\z/)
        m[1].to_i <= 23 && m[2].to_i <= 59
      end

      private def self.cron(rest : Array(Token), line : Int32) : Array(Issue)
        expr = rest[1]?
        unless expr && rest.size == 2 && expr.kind.quoted? && expr.closed
          return [Issue.new(line, rest[0].start, rest[-1].stop,
            "A cron schedule is one quoted expression: cron \"0 7 * * 1-5\".")]
        end
        fields = expr.text.split
        unless fields.size == 5
          return [Issue.new(line, expr.start, expr.stop,
            "A cron expression has five fields (minute hour day month weekday); this has #{fields.size}.")]
        end
        bad = fields.each_with_index.compact_map do |field, i|
          name, low, high = CRON_FIELDS[i]
          "#{name} \"#{field}\" is not #{low}-#{high}, *, a range, a list or a step" unless cron_field?(field, low, high)
        end.to_a
        return [] of Issue if bad.empty?
        [Issue.new(line, expr.start, expr.stop, "In this cron expression the #{bad.join(", and the ")}.")]
      end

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
