require "levenshtein"

module BurlRecipe
  # The schedule grammar of a recipe's `Schedule:` line, and the marks for
  # a line that does not read (plan 430, slice 6; SCHEDULEHDR). Which
  # occurrence is due is still the backend's (`Recipe::Schedule`), until
  # the interpreter moves here.
  module Schedule
    WORD = "Schedule:"

    DAYS = %w[day weekday weekend monday tuesday wednesday thursday friday saturday sunday]

    CRON_FIELDS = [{"minute", 0, 59}, {"hour", 0, 23}, {"day of month", 1, 31},
                   {"month", 1, 12}, {"day of week", 0, 7}]

    # A line written the old way, `When a day starts`, `When every ...` or
    # `When cron ...`, which `Schedule:` replaced.
    def self.old_line?(tokens : Array(Token)) : Bool
      return false unless tokens.size >= 2 && tokens[0].text == "When"
      words = tokens[1..].map(&.text.downcase)
      words == %w[a day starts] || words[0] == "every" || words[0] == "cron"
    end

    # The marks for a `Schedule:` line, read as `tokens` with the word
    # `Schedule:` first, on note line `line`.
    def self.check(tokens : Array(Token), line : Int32) : Array(Problem)
      rest = tokens[1..]
      if rest.empty?
        return [Problem.new(line, tokens[0].start, tokens[0].stop,
          "A schedule says when: \"Schedule: a day starts\", \"Schedule: every weekday at 07:00\" or \"Schedule: cron \\\"0 7 * * 1-5\\\"\".")]
      end
      words = rest.map(&.text.downcase)
      return [] of Problem if words == %w[a day starts]
      return cron(rest, line) if words[0] == "cron"
      return every(rest, line) if words[0] == "every"
      [Problem.new(line, rest[0].start, rest[-1].stop,
        "This is not a schedule: it starts \"a day starts\", \"every\" or \"cron\".")]
    end

    private def self.every(rest : Array(Token), line : Int32) : Array(Problem)
      problems = [] of Problem
      if rest.size < 2
        problems << Problem.new(line, rest[0].start, rest[0].stop, "Every what? One of #{DAYS.join(", ")}.")
        return problems
      end
      day = rest[1]
      unless DAYS.includes?(day.text.downcase)
        near = DAYS.min_by { |d| Levenshtein.distance(d, day.text.downcase) }
        hint = Levenshtein.distance(near, day.text.downcase) <= 2 ? "did you mean #{near}?" : "one of #{DAYS.join(", ")}."
        problems << Problem.new(line, day.start, day.stop, "\"#{day.text}\" is not a schedule word: #{hint}")
      end
      tail = rest[2..]
      return problems if tail.empty?
      if problem = tail_problem(tail, line)
        problems << problem
      end
      problems
    end

    private def self.tail_problem(tail : Array(Token), line : Int32) : Problem?
      if tail[0].text.downcase == "at" && tail.size == 2
        time = tail[1]
        time?(time.text) ? nil : Problem.new(line, time.start, time.stop, "A time is written 07:00.")
      elsif tail[0].text.downcase == "at" && tail.size == 1
        Problem.new(line, tail[0].start, tail[0].stop, "At what time? A time is written 07:00.")
      else
        Problem.new(line, tail[0].start, tail[-1].stop, "A schedule ends with its day, or \"at\" and a time.")
      end
    end

    private def self.time?(text : String) : Bool
      return false unless m = text.match(/\A(\d\d):(\d\d)\z/)
      m[1].to_i <= 23 && m[2].to_i <= 59
    end

    private def self.cron(rest : Array(Token), line : Int32) : Array(Problem)
      expr = rest[1]?
      unless expr && rest.size == 2 && expr.kind.quoted? && expr.closed
        return [Problem.new(line, rest[0].start, rest[-1].stop,
          "A cron schedule is one quoted expression: cron \"0 7 * * 1-5\".")]
      end
      fields = expr.text.split
      unless fields.size == 5
        return [Problem.new(line, expr.start, expr.stop,
          "A cron expression has five fields (minute hour day month weekday); this has #{fields.size}.")]
      end
      bad = fields.each_with_index.compact_map do |field, i|
        name, low, high = CRON_FIELDS[i]
        "#{name} \"#{field}\" is not #{low}-#{high}, *, a range, a list or a step" unless cron_field?(field, low, high)
      end.to_a
      return [] of Problem if bad.empty?
      [Problem.new(line, expr.start, expr.stop, "In this cron expression the #{bad.join(", and the ")}.")]
    end

    # Whether one cron field reads: `*`, a number, a range, a list of
    # those, each with an optional `/step`, inside `low..high`.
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
