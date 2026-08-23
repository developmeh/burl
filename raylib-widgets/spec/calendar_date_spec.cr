require "./spec_helper"
require "../src/raylib-widgets/calendar_date"

private alias CalendarDate = RaylibWidgets::CalendarDate
private alias DayOfWeek = RaylibWidgets::DayOfWeek

private def date(year : Int32, month : Int32, day : Int32) : CalendarDate
  CalendarDate.new(year, month, day)
end

describe RaylibWidgets::CalendarDate do
  describe "construction" do
    it "keeps the three fields it was handed" do
      d = date(2026, 9, 1)
      d.year.should eq(2026)
      d.month.should eq(9)
      d.day.should eq(1)
    end

    it "refuses a date that does not exist" do
      expect_raises(ArgumentError) { date(2026, 2, 29) }
      expect_raises(ArgumentError) { date(2026, 13, 1) }
      expect_raises(ArgumentError) { date(2026, 0, 1) }
      expect_raises(ArgumentError) { date(2026, 4, 31) }
      expect_raises(ArgumentError) { date(2026, 1, 0) }
    end

    it "answers nil rather than raising for anything a person typed" do
      CalendarDate.new?(2026, 2, 29).should be_nil
      CalendarDate.new?(2026, 2, 28).should eq(date(2026, 2, 28))
    end

    it "accepts 29 February only in a leap year" do
      CalendarDate.new?(2024, 2, 29).should_not be_nil
      CalendarDate.new?(2000, 2, 29).should_not be_nil
      CalendarDate.new?(1900, 2, 29).should be_nil
      CalendarDate.new?(2100, 2, 29).should be_nil
    end
  end

  describe ".leap?" do
    it "applies all three clauses of the Gregorian rule" do
      CalendarDate.leap?(2024).should be_true
      CalendarDate.leap?(2026).should be_false
      CalendarDate.leap?(1900).should be_false # century
      CalendarDate.leap?(2000).should be_true  # fourth century
    end
  end

  describe ".days_in_month" do
    it "knows the lengths, February included" do
      CalendarDate.days_in_month(2026, 1).should eq(31)
      CalendarDate.days_in_month(2026, 2).should eq(28)
      CalendarDate.days_in_month(2024, 2).should eq(29)
      CalendarDate.days_in_month(2026, 4).should eq(30)
      CalendarDate.days_in_month(2026, 12).should eq(31)
    end

    it "answers zero for a month that is not one, rather than blowing up" do
      CalendarDate.days_in_month(2026, 0).should eq(0)
      CalendarDate.days_in_month(2026, 13).should eq(0)
    end
  end

  describe "#day_of_week" do
    it "agrees with dates whose weekday is a matter of record" do
      date(1970, 1, 1).day_of_week.should eq(DayOfWeek::Thursday)
      date(2000, 1, 1).day_of_week.should eq(DayOfWeek::Saturday)
      date(2026, 9, 1).day_of_week.should eq(DayOfWeek::Tuesday)
      date(2026, 8, 22).day_of_week.should eq(DayOfWeek::Saturday)
      date(2024, 2, 29).day_of_week.should eq(DayOfWeek::Thursday)
    end

    it "works before the epoch, where the arithmetic goes negative" do
      date(1969, 12, 31).day_of_week.should eq(DayOfWeek::Wednesday)
      date(1900, 1, 1).day_of_week.should eq(DayOfWeek::Monday)
    end

    it "numbers weekdays the way ISO 8601 does" do
      DayOfWeek::Monday.value.should eq(1)
      DayOfWeek::Sunday.value.should eq(7)
    end
  end

  describe "#day_number" do
    it "counts from the epoch" do
      date(1970, 1, 1).day_number.should eq(0)
      date(1970, 1, 2).day_number.should eq(1)
      date(1969, 12, 31).day_number.should eq(-1)
    end

    it "round-trips through .from_day_number over a long stretch" do
      d = date(1997, 3, 14)
      2_0000.times do
        CalendarDate.from_day_number(d.day_number).should eq(d)
        d = d.shift(1)
      end
    end

    it "advances by exactly one across every month and year boundary" do
      d = date(1999, 11, 28)
      previous = d.day_number
      500.times do
        d = d.shift(1)
        (d.day_number - previous).should eq(1)
        previous = d.day_number
      end
    end
  end

  describe "#shift" do
    it "crosses a month boundary without being told about it" do
      date(2026, 1, 31).shift(1).should eq(date(2026, 2, 1))
      date(2026, 2, 1).shift(-1).should eq(date(2026, 1, 31))
    end

    it "crosses a year boundary" do
      date(2026, 12, 31).shift(1).should eq(date(2027, 1, 1))
      date(2027, 1, 1).shift(-1).should eq(date(2026, 12, 31))
    end

    it "knows February's length in both kinds of year" do
      date(2026, 2, 28).shift(1).should eq(date(2026, 3, 1))
      date(2024, 2, 28).shift(1).should eq(date(2024, 2, 29))
      date(2024, 2, 29).shift(1).should eq(date(2024, 3, 1))
    end

    it "moves a whole week, which is what an up or down arrow means" do
      date(2026, 9, 1).shift(7).should eq(date(2026, 9, 8))
      date(2026, 9, 1).shift(-7).should eq(date(2026, 8, 25))
    end

    it "is a no-op for zero" do
      date(2026, 9, 1).shift(0).should eq(date(2026, 9, 1))
    end
  end

  describe "#shift_months" do
    it "clamps a day that does not exist in the target month" do
      date(2026, 1, 31).shift_months(1).should eq(date(2026, 2, 28))
      date(2024, 1, 31).shift_months(1).should eq(date(2024, 2, 29))
      date(2026, 3, 31).shift_months(-1).should eq(date(2026, 2, 28))
      date(2026, 5, 31).shift_months(1).should eq(date(2026, 6, 30))
    end

    it "leaves a day that does exist alone" do
      date(2026, 1, 15).shift_months(1).should eq(date(2026, 2, 15))
    end

    it "wraps the year in both directions" do
      date(2026, 12, 15).shift_months(1).should eq(date(2027, 1, 15))
      date(2026, 1, 15).shift_months(-1).should eq(date(2025, 12, 15))
      date(2026, 1, 15).shift_months(-13).should eq(date(2024, 12, 15))
      date(2026, 12, 15).shift_months(13).should eq(date(2028, 1, 15))
    end

    it "does not un-clamp on the way back" do
      # The property the doc comment claims: paging forward then back
      # from 31 January lands on a day the person can see moved.
      date(2026, 1, 31).shift_months(1).shift_months(-1).should eq(date(2026, 1, 28))
    end
  end

  describe "#shift_years" do
    it "clamps 29 February onto a common year" do
      date(2024, 2, 29).shift_years(1).should eq(date(2025, 2, 28))
      date(2024, 2, 29).shift_years(4).should eq(date(2028, 2, 29))
    end
  end

  describe "#first_of_month / #last_of_month" do
    it "finds both ends, February included" do
      date(2026, 9, 17).first_of_month.should eq(date(2026, 9, 1))
      date(2026, 9, 17).last_of_month.should eq(date(2026, 9, 30))
      date(2026, 2, 3).last_of_month.should eq(date(2026, 2, 28))
      date(2024, 2, 3).last_of_month.should eq(date(2024, 2, 29))
    end
  end

  describe "#same_month?" do
    it "ignores the day and not the year" do
      date(2026, 9, 1).same_month?(date(2026, 9, 30)).should be_true
      date(2026, 9, 1).same_month?(date(2026, 10, 1)).should be_false
      date(2026, 9, 1).same_month?(date(2025, 9, 1)).should be_false
    end
  end

  describe "#days_until" do
    it "signs the distance" do
      date(2026, 9, 1).days_until(date(2026, 9, 8)).should eq(7)
      date(2026, 9, 8).days_until(date(2026, 9, 1)).should eq(-7)
      date(2026, 9, 1).days_until(date(2026, 9, 1)).should eq(0)
    end
  end

  describe "comparison" do
    it "orders by year, then month, then day" do
      (date(2025, 12, 31) < date(2026, 1, 1)).should be_true
      (date(2026, 1, 31) < date(2026, 2, 1)).should be_true
      (date(2026, 1, 1) < date(2026, 1, 2)).should be_true
      date(2026, 1, 1).should eq(date(2026, 1, 1))
    end

    it "sorts" do
      dates = [date(2026, 3, 1), date(2025, 12, 31), date(2026, 1, 15)]
      dates.sort.map(&.to_s).should eq(["2025-12-31", "2026-01-15", "2026-03-01"])
    end

    it "is usable as a hash key" do
      seen = {} of CalendarDate => String
      seen[date(2026, 9, 1)] = "due"
      seen[date(2026, 9, 1)].should eq("due")
    end
  end

  describe "#to_s and .parse?" do
    it "formats ISO 8601 with padding" do
      date(2026, 9, 1).to_s.should eq("2026-09-01")
      date(2026, 12, 31).to_s.should eq("2026-12-31")
      date(7, 1, 2).to_s.should eq("0007-01-02")
    end

    it "round-trips byte-identically" do
      ["2026-09-01", "1970-01-01", "2024-02-29", "0001-01-01", "9999-12-31"].each do |text|
        parsed = CalendarDate.parse?(text)
        parsed.should_not be_nil
        parsed.to_s.should eq(text)
      end
    end

    it "rejects anything that is not exactly YYYY-MM-DD" do
      CalendarDate.parse?("2026-9-1").should be_nil
      CalendarDate.parse?("2026/09/01").should be_nil
      CalendarDate.parse?(" 2026-09-01").should be_nil
      CalendarDate.parse?("2026-09-01 ").should be_nil
      CalendarDate.parse?("+2026-09-01").should be_nil
      CalendarDate.parse?("2026-09-01T00:00:00Z").should be_nil
      CalendarDate.parse?("").should be_nil
      CalendarDate.parse?("today").should be_nil
      CalendarDate.parse?("20260901").should be_nil
    end

    it "rejects a well-formed string naming a day that does not exist" do
      CalendarDate.parse?("2026-02-29").should be_nil
      CalendarDate.parse?("2026-13-01").should be_nil
      CalendarDate.parse?("2026-00-01").should be_nil
      CalendarDate.parse?("2026-04-31").should be_nil
    end

    it "accepts 29 February in a leap year" do
      CalendarDate.parse?("2024-02-29").should eq(date(2024, 2, 29))
    end
  end
end
