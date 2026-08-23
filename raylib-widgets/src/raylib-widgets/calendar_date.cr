module RaylibWidgets
  # Which day of the week, numbered the way ISO 8601 numbers it --
  # Monday is 1 and Sunday is 7, which is also `Time::DayOfWeek`'s
  # numbering. Nothing here uses `Time`, and this shard depends on
  # nothing (see `shard.yml`); the numbering matches so that a caller
  # that *does* hold a `Time` can bridge the two with `.value` instead
  # of a lookup table that would eventually disagree by one.
  enum DayOfWeek
    Monday    = 1
    Tuesday   = 2
    Wednesday = 3
    Thursday  = 4
    Friday    = 5
    Saturday  = 6
    Sunday    = 7
  end

  # A calendar date: a year, a month and a day, and deliberately not an
  # instant.
  #
  # This is the whole reason this file exists rather than a `Time` alias.
  # "Due 2026-09-01" is true in every time zone -- it is a fact about a
  # calendar, not about a point on a timeline -- and a value that
  # secretly carried midnight-somewhere would change which day it names
  # the moment it crossed a `Time::Location`, or round-tripped through a
  # serialiser that normalised it to UTC. A due date that silently
  # becomes the day before when read on a laptop three hours west is not
  # a bug anyone finds quickly. So there is no clock in this shard, no
  # `Time::Location`, and no way to ask this type what time it is: the
  # arithmetic below is integers all the way down.
  #
  # ## The range, and why there isn't one
  #
  # Proleptic Gregorian, unbounded in both directions apart from `Int32`
  # day arithmetic (which covers roughly +/-5.8 million years). Bounding
  # it at 0001..9999 was the first draft and it bought nothing but an
  # edge case: December 9999's calendar grid spills into January 10000,
  # so a bounded date type would have forced `DatePicker` to answer
  # "what does the grid look like at the end of the calendar" with a
  # special case, for a month nobody will ever page to.
  #
  # `#to_s` pads the year to four digits and `.parse?` accepts exactly
  # four, so every date a person could plausibly mean round-trips
  # byte-identically; a year outside 0001..9999 formats fine and does not
  # parse back, which is the honest trade and is stated here rather than
  # discovered.
  struct CalendarDate
    include Comparable(CalendarDate)

    # Days in each month, January first, February in its common year
    # form -- `.days_in_month` applies the leap rule on top.
    DAYS_IN_MONTH = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}

    getter year : Int32
    getter month : Int32
    getter day : Int32

    # Raises `ArgumentError` on a date that does not exist -- 31 February
    # and month 13 are programming mistakes, not user input. User input
    # goes through `.new?` or `.parse?`, both of which answer `nil`.
    def initialize(@year : Int32, @month : Int32, @day : Int32)
      unless CalendarDate.valid?(@year, @month, @day)
        raise ArgumentError.new("no such date: #{@year}-#{@month}-#{@day}")
      end
    end

    # The nil-returning constructor, for anything derived from what
    # somebody typed.
    def self.new?(year : Int32, month : Int32, day : Int32) : CalendarDate?
      return nil unless valid?(year, month, day)
      new(year, month, day)
    end

    def self.valid?(year : Int32, month : Int32, day : Int32) : Bool
      return false unless 1 <= month <= 12
      1 <= day <= days_in_month(year, month)
    end

    # The Gregorian leap rule in full: every fourth year, except
    # centuries, except every fourth century.
    def self.leap?(year : Int32) : Bool
      year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
    end

    # Zero for a month outside 1..12 rather than an index error, so
    # `.valid?` can ask without checking twice.
    def self.days_in_month(year : Int32, month : Int32) : Int32
      return 0 unless 1 <= month <= 12
      return 29 if month == 2 && leap?(year)
      DAYS_IN_MONTH[month - 1]
    end

    # `YYYY-MM-DD` and nothing else: exactly ten characters, digits
    # everywhere but the two hyphens, and a date that actually exists.
    #
    # Strict on purpose. `"2026-9-1"`, `"+2026-09-01"` and `" 2026-09-01"`
    # are all rejected, because `String#to_i?` would happily accept the
    # last two and then `#to_s` would hand back a *different* string --
    # which is precisely the round-trip a stored due date has to survive.
    def self.parse?(text : String) : CalendarDate?
      return nil unless text.size == 10
      text.each_char.with_index do |char, i|
        if i == 4 || i == 7
          return nil unless char == '-'
        else
          return nil unless char.ascii_number?
        end
      end
      new?(text[0, 4].to_i, text[5, 2].to_i, text[8, 2].to_i)
    end

    # Days since 1970-01-01, negative before it. The proleptic Gregorian
    # days-from-civil algorithm, shifting the year to start in March so
    # the leap day lands at the end of it and the month-length pattern
    # becomes the arithmetic sequence `(153 * m + 2) / 5`.
    #
    # This is the one piece of real cleverness in the file, and it is
    # here rather than spread around because everything else -- the day
    # of the week, adding a week, the grid `DatePicker` builds -- is a
    # one-liner on top of it.
    def day_number : Int32
      y = @month <= 2 ? @year - 1 : @year
      era = y // 400
      year_of_era = y - era * 400 # 0..399
      day_of_year = (153 * (@month + (@month > 2 ? -3 : 9)) + 2) // 5 + @day - 1
      day_of_era = year_of_era * 365 + year_of_era // 4 - year_of_era // 100 + day_of_year
      era * 146097 + day_of_era - 719468
    end

    # The inverse of `#day_number`.
    def self.from_day_number(days : Int32) : CalendarDate
      z = days + 719468
      era = z // 146097
      day_of_era = z - era * 146097 # 0..146096
      year_of_era = (day_of_era - day_of_era // 1460 + day_of_era // 36524 - day_of_era // 146096) // 365
      year = year_of_era + era * 400
      day_of_year = day_of_era - (365 * year_of_era + year_of_era // 4 - year_of_era // 100)
      mp = (5 * day_of_year + 2) // 153 # 0..11, March-based
      day = day_of_year - (153 * mp + 2) // 5 + 1
      month = mp + (mp < 10 ? 3 : -9)
      year += 1 if month <= 2
      new(year, month, day)
    end

    # 1970-01-01 was a Thursday, which is the whole derivation.
    def day_of_week : DayOfWeek
      DayOfWeek.new((day_number + 3) % 7 + 1)
    end

    # `days` later (or earlier, for a negative). Crosses months and years
    # without being told about them, which is what makes an arrow key
    # walking off the end of a month someone else's non-problem.
    def shift(days : Int32) : CalendarDate
      CalendarDate.from_day_number(day_number + days)
    end

    # `months` later, **clamping the day into the target month** -- 31
    # January plus one month is 28 February (29 in a leap year), not 3
    # March.
    #
    # Clamping rather than overflowing is the answer to the question the
    # ticket asked out loud, and it is the one that keeps paging through
    # months reversible in the way a person expects: from 31 January,
    # forward and back again lands on 28 February and then 28 January,
    # which is a day they can see is wrong, rather than on 3 March and
    # then 3 February, which they cannot.
    def shift_months(months : Int32) : CalendarDate
      total = @year * 12 + (@month - 1) + months
      year = total // 12
      month = total % 12 + 1
      CalendarDate.new(year, month, @day.clamp(1, CalendarDate.days_in_month(year, month)))
    end

    # `years` later, with the same clamp: 29 February plus one year is 28
    # February.
    def shift_years(years : Int32) : CalendarDate
      shift_months(years * 12)
    end

    def first_of_month : CalendarDate
      CalendarDate.new(@year, @month, 1)
    end

    def last_of_month : CalendarDate
      CalendarDate.new(@year, @month, CalendarDate.days_in_month(@year, @month))
    end

    # Same year and month, any day -- what "is this cell part of the
    # month on screen, or spill from the one next door" reduces to.
    def same_month?(other : CalendarDate) : Bool
      @year == other.year && @month == other.month
    end

    # Whole days from `self` to `other`, negative if `other` is earlier.
    def days_until(other : CalendarDate) : Int32
      other.day_number - day_number
    end

    def <=>(other : CalendarDate) : Int32
      {@year, @month, @day} <=> {other.year, other.month, other.day}
    end

    # ISO 8601, and the exact input `.parse?` accepts back.
    def to_s(io : IO) : Nil
      io << sprintf("%04d-%02d-%02d", @year, @month, @day)
    end

    def inspect(io : IO) : Nil
      io << "CalendarDate("
      to_s(io)
      io << ')'
    end
  end
end
