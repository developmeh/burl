module BurlRecipe
  # When a recipe's schedule comes due (plan 430, RL3a; ADR-0061). The
  # grammar's marks are `Schedule.check`; this is the arithmetic, and the
  # reading of a parsed note's `Schedule:` and `Skip if missed` lines. The
  # run records stay in the backend, which passes `recorded` in.
  module Schedule
    # `YYYY-MM-DDTHH:MM`: an occurrence as a run record keeps it, ADR-0061.
    # No zone, because two machines must name the same morning the same way.
    def self.stamp(time : Time) : String
      time.to_s("%Y-%m-%dT%H:%M")
    end

    # A `Schedule:` line read as a rule, to say when its latest occurrence was.
    # Times are wall-clock: a `Time` is only a carrier for the fields, and
    # the caller passes the machine's local clock as `Time.utc(y, mo, d,
    # h, mi)`. A line `BurlRecipe::Schedule.check` would mark reads as no rule.
    class Rule
      # How far back a search goes. A cron that matches nothing in a year
      # (31 February) is no schedule worth running.
      LOOKBACK_DAYS = 366

      # Each field is the set of values it allows.
      record Cron, minutes : Array(Int32), hours : Array(Int32), days : Array(Int32),
        months : Array(Int32), weekdays : Array(Int32), any_day : Bool, any_weekday : Bool

      def initialize(@weekdays : Array(Int32), @hour : Int32, @minute : Int32, @cron : Cron? = nil)
      end

      # `text` is the line after `Schedule:`: `a day starts`, `every weekday at
      # 07:00`, `cron "0 7 * * 1-5"`.
      def self.parse(text : String) : Rule?
        words = text.strip.split
        return nil if words.empty?
        lower = words.map(&.downcase)
        return new((0..6).to_a, 0, 0) if lower == %w[a day starts]
        return cron(text.strip) if lower[0] == "cron"
        return nil unless lower[0] == "every" && lower.size >= 2
        days = case lower[1]
               when "day"     then (0..6).to_a
               when "weekday" then (1..5).to_a
               when "weekend" then [0, 6]
               else
                 index = {"sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"}.index(lower[1])
                 return nil unless index
                 [index]
               end
        return new(days, 0, 0) if lower.size == 2
        return nil unless lower.size == 4 && lower[2] == "at"
        return nil unless m = lower[3].match(/\A(\d\d):(\d\d)\z/)
        hour, minute = m[1].to_i, m[2].to_i
        return nil if hour > 23 || minute > 59
        new(days, hour, minute)
      end

      private def self.cron(text : String) : Rule?
        return nil unless m = text.match(/\Acron\s+"([^"]*)"\z/i)
        fields = m[1].split
        return nil unless fields.size == 5
        sets = Schedule::CRON_FIELDS.map_with_index do |(_, low, high), i|
          return nil unless Schedule.cron_field?(fields[i], low, high)
          expand(fields[i], low, high)
        end
        weekdays = sets[4].map { |d| d % 7 }.uniq!
        new([] of Int32, 0, 0, Cron.new(sets[0], sets[1], sets[2], sets[3], weekdays,
          fields[2].starts_with?("*"), fields[4].starts_with?("*")))
      end

      private def self.expand(field : String, low : Int32, high : Int32) : Array(Int32)
        field.split(',').flat_map do |part|
          base, _, step = part.partition('/')
          stride = step.empty? ? 1 : step.to_i
          a, dash, b = base.partition('-')
          first, last = if base == "*"
                          {low, high}
                        elsif dash.empty?
                          {a.to_i, step.empty? ? a.to_i : high}
                        else
                          {a.to_i, b.to_i}
                        end
          (first..last).step(stride).to_a
        end.uniq!.sort!
      end

      # The latest occurrence at or before `now`, or nil.
      def latest(now : Time) : Time?
        day = Time.utc(now.year, now.month, now.day)
        LOOKBACK_DAYS.times do
          if found = on_day(day, day.year == now.year && day.month == now.month && day.day == now.day ? now : nil)
            return found
          end
          day -= 1.day
        end
        nil
      end

      # The latest occurrence on `day`, no later than `limit` when given.
      private def on_day(day : Time, limit : Time?) : Time?
        times_on_day(day).reverse_each.find { |t| limit.nil? || t <= limit }
      end

      # The first occurrence after `now`, or nil.
      def next_after(now : Time) : Time?
        day = Time.utc(now.year, now.month, now.day)
        LOOKBACK_DAYS.times do
          if found = times_on_day(day).find { |t| t > now }
            return found
          end
          day += 1.day
        end
        nil
      end

      # Every occurrence on `day`, earliest first.
      private def times_on_day(day : Time) : Array(Time)
        found = [] of Time
        dow = day.day_of_week.value % 7
        if cron = @cron
          return found unless cron.months.includes?(day.month)
          dom_ok = cron.days.includes?(day.day)
          dow_ok = cron.weekdays.includes?(dow)
          ok = if cron.any_day && cron.any_weekday
                 true
               elsif cron.any_day
                 dow_ok
               elsif cron.any_weekday
                 dom_ok
               else
                 dom_ok || dow_ok
               end
          return found unless ok
          cron.hours.each do |h|
            cron.minutes.each { |mi| found << Time.utc(day.year, day.month, day.day, h, mi) }
          end
          return found
        end
        found << Time.utc(day.year, day.month, day.day, @hour, @minute) if @weekdays.includes?(dow)
        found
      end
    end

    enum Action
      Run
      Skip
    end

    # An occurrence found due: its stamp, whether it is late, and what to
    # do about it.
    record Due, scheduled_for : String, late : Bool, action : Action

    # An occurrence this much past its time is late: one tick of burl-ui
    # (a minute) plus slack. Nothing orders by it; it only picks the word.
    LATE_AFTER = 5.minutes

    # `--now=` for a verb: a stamp as `stamp` writes it, or nil.
    def self.parse_now(text : String) : Time?
      return nil unless m = text.match(/\A(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d)\z/)
      y, mo, d, h, mi = m[1].to_i, m[2].to_i, m[3].to_i, m[4].to_i, m[5].to_i
      return nil unless y >= 1 && 1 <= mo <= 12 && 1 <= d <= Time.days_in_month(y, mo) && h <= 23 && mi <= 59
      Time.utc(y, mo, d, h, mi)
    end

    # The latest occurrence of `rule` at or before `now`, when it has no
    # run record (`recorded` says whether a stamp has one) and is not from
    # before `since` (the time this machine accepted the recipe). Only the
    # latest is ever due: a week closed is one occurrence (ADR-0061). A
    # late occurrence of a recipe that skips if missed is a `Skip`; one
    # on time runs either way.
    def self.due_occurrence(rule : Rule, skip_if_missed : Bool, now : Time,
                            recorded : String -> Bool, since : Time?) : Due?
      at = rule.latest(now) || return nil
      return nil if since && at < since
      stamp = stamp(at)
      return nil if recorded.call(stamp)
      late = now - at >= LATE_AFTER
      Due.new(stamp, late, late && skip_if_missed ? Action::Skip : Action::Run)
    end

    # The recipe's schedule: the first `Schedule:` line of its first block,
    # as the linter reads it, or nil when there is none or it does not read.
    # A misplaced one counts, as the linter marks it but still reads it.
    def self.rule_of(note : NoteModule) : Rule?
      meta = recipe_meta(note).find { |m| m.key == "Schedule" } || return nil
      Rule.parse(meta.value)
    end

    # Whether the recipe says `Skip if missed`. Written in another case it
    # is a step, as the linter reads it, and skips nothing.
    def self.skip_if_missed?(note : NoteModule) : Bool
      recipe_meta(note).any? { |m| m.key == "Skip if" && m.value.downcase == "missed" }
    end

    private def self.recipe_meta(note : NoteModule) : Array(Meta)
      export = note.export
      return [] of Meta unless export && export.kind.recipe?
      export.lines.compact_map(&.as?(Meta))
    end
  end
end
