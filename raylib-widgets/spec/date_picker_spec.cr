require "./spec_helper"
require "../src/raylib-widgets/date_picker"

private alias CalendarDate = RaylibWidgets::CalendarDate
private alias DatePicker = RaylibWidgets::DatePicker
private alias DayOfWeek = RaylibWidgets::DayOfWeek

private def date(year : Int32, month : Int32, day : Int32) : CalendarDate
  CalendarDate.new(year, month, day)
end

# A fixed "today" for every example that does not care what it is:
# a Saturday in a 31-day month, so nothing accidentally passes because
# the month started on the week start.
private TODAY = CalendarDate.new(2026, 8, 22)

private def picker(selected : CalendarDate? = nil) : DatePicker
  DatePicker.new(TODAY, selected)
end

# Every date on the grid, top-left first.
private def grid_dates(p : DatePicker) : Array(CalendarDate)
  p.weeks.flat_map { |week| week.map(&.date) }
end

describe RaylibWidgets::DatePicker do
  describe "opening" do
    it "opens on today when there is no date yet, and selects nothing" do
      p = picker
      p.today.should eq(TODAY)
      p.focus.should eq(TODAY)
      p.selected.should be_nil
      p.selected?.should be_false
      p.year.should eq(2026)
      p.month.should eq(8)
    end

    it "opens on the selected date when there is one" do
      p = picker(date(2027, 3, 9))
      p.focus.should eq(date(2027, 3, 9))
      p.selected.should eq(date(2027, 3, 9))
      p.selected?.should be_true
      p.year.should eq(2027)
      p.month.should eq(3)
    end
  end

  describe "the week start" do
    it "is Monday, and it is a decision rather than a parameter" do
      DatePicker::WEEK_START.should eq(DayOfWeek::Monday)
    end

    it "publishes the column order so a caller need not hardcode labels" do
      picker.weekday_order.should eq([
        DayOfWeek::Monday, DayOfWeek::Tuesday, DayOfWeek::Wednesday,
        DayOfWeek::Thursday, DayOfWeek::Friday, DayOfWeek::Saturday,
        DayOfWeek::Sunday,
      ])
    end

    it "starts every row of the grid on the week start" do
      p = picker(date(2026, 9, 1))
      p.weeks.each do |week|
        week.first.date.day_of_week.should eq(DatePicker::WEEK_START)
      end
    end
  end

  describe "the grid" do
    it "is always six rows of seven, whatever the month" do
      [date(2021, 2, 1), date(2026, 9, 1), date(2026, 8, 1), date(2024, 2, 1)].each do |d|
        p = picker(d)
        p.weeks.size.should eq(6)
        p.weeks.each(&.size.should(eq(7)))
      end
    end

    it "runs consecutive days with no gaps and no repeats" do
      dates = grid_dates(picker(date(2026, 9, 15)))
      dates.size.should eq(42)
      dates.each_cons_pair do |a, b|
        a.days_until(b).should eq(1)
      end
    end

    it "pads the front with the previous month and the back with the next" do
      # 1 September 2026 is a Tuesday, so one leading cell.
      p = picker(date(2026, 9, 1))
      p.leading_spill.should eq(1)
      p.trailing_spill.should eq(42 - 1 - 30)
      p.grid_start.should eq(date(2026, 8, 31))
      dates = grid_dates(p)
      dates.first.should eq(date(2026, 8, 31))
      dates.last.should eq(date(2026, 10, 11))
    end

    it "has no leading spill when the month starts on the week start" do
      # 1 February 2021 was a Monday.
      p = picker(date(2021, 2, 10))
      p.leading_spill.should eq(0)
      p.grid_start.should eq(date(2021, 2, 1))
      grid_dates(p).first.should eq(date(2021, 2, 1))
    end

    it "carries two whole spill weeks when a short month starts on the week start" do
      # The cost of a fixed six-row grid, stated in the class comment and
      # checked here rather than discovered in a screenshot.
      p = picker(date(2021, 2, 10))
      p.trailing_spill.should eq(14)
      grid_dates(p).last.should eq(date(2021, 3, 14))
    end

    it "marks in-month cells and spill cells apart" do
      p = picker(date(2026, 9, 1))
      cells = p.weeks.flatten
      cells.first.in_month?.should be_false
      cells.first.spill?.should be_true
      cells.first.date.should eq(date(2026, 8, 31))
      cells[1].in_month?.should be_true
      cells[1].spill?.should be_false
      cells[1].date.should eq(date(2026, 9, 1))
      cells.count(&.in_month?).should eq(30)
      cells.count(&.spill?).should eq(12)
    end

    it "never calls a same-numbered day in a different year in-month" do
      p = picker(date(2027, 1, 1))
      p.weeks.flatten.each do |cell|
        cell.in_month?.should eq(cell.date.year == 2027 && cell.date.month == 1)
      end
    end

    it "marks exactly one focused cell, and it is the focus" do
      p = picker(date(2026, 9, 17))
      focused = p.weeks.flatten.select(&.focused?)
      focused.size.should eq(1)
      focused.first.date.should eq(date(2026, 9, 17))
    end

    it "marks the selected cell, and none at all when nothing is selected" do
      p = picker(date(2026, 9, 17))
      p.weeks.flatten.count(&.selected?).should eq(1)
      p.clear
      p.weeks.flatten.count(&.selected?).should eq(0)
    end

    it "marks a selected day that is spill in the displayed month" do
      # 1 October 2026 is a Thursday, so October's grid opens on 28
      # September and 30 September is a leading spill cell.
      p = picker(date(2026, 9, 30))
      p.move_month(1) # display October, selection stays on 30 September
      p.selected.should eq(date(2026, 9, 30))
      selected = p.weeks.flatten.select(&.selected?)
      selected.size.should eq(1)
      selected.first.date.should eq(date(2026, 9, 30))
      selected.first.spill?.should be_true
    end

    it "does not mark a selection the displayed month cannot reach" do
      p = picker(date(2026, 9, 1))
      p.move_year(1)
      p.selected.should eq(date(2026, 9, 1))
      p.weeks.flatten.count(&.selected?).should eq(0)
    end

    it "marks today, wherever it falls" do
      p = picker
      today_cells = p.weeks.flatten.select(&.today?)
      today_cells.size.should eq(1)
      today_cells.first.date.should eq(TODAY)
    end

    it "shows today as spill in a neighbouring month, and not at all further away" do
      p = picker
      p.move_month(1)
      p.weeks.flatten.count(&.today?).should eq(0)
      p.move_month(-1)
      p.weeks.flatten.count(&.today?).should eq(1)
    end

    it "hands back the same array until something it is built from changes" do
      p = picker(date(2026, 9, 17))
      first = p.weeks
      p.weeks.should be(first)
      p.move_focus(1)
      p.weeks.should_not be(first)
    end

    it "rebuilds when only the selection changed" do
      p = picker(date(2026, 9, 17))
      before = p.weeks
      p.clear
      after = p.weeks
      after.should_not be(before)
      after.flatten.count(&.selected?).should eq(0)
    end

    it "rebuilds when the focus moved within the same month" do
      p = picker(date(2026, 9, 17))
      p.move_focus(1)
      focused = p.weeks.flatten.select(&.focused?)
      focused.size.should eq(1)
      focused.first.date.should eq(date(2026, 9, 18))
    end
  end

  describe "grid positions" do
    it "resolves a position to a cell" do
      p = picker(date(2026, 9, 1))
      p.cell_at(0, 0).not_nil!.date.should eq(date(2026, 8, 31))
      p.cell_at(0, 1).not_nil!.date.should eq(date(2026, 9, 1))
      p.cell_at(5, 6).not_nil!.date.should eq(date(2026, 10, 11))
    end

    it "answers nil off the grid rather than raising" do
      p = picker
      p.cell_at(-1, 0).should be_nil
      p.cell_at(0, -1).should be_nil
      p.cell_at(6, 0).should be_nil
      p.cell_at(0, 7).should be_nil
    end

    it "is the inverse of #position_of" do
      p = picker(date(2026, 9, 1))
      p.weeks.each_with_index do |week, row|
        week.each_with_index do |cell, column|
          p.position_of(cell.date).should eq({row, column})
        end
      end
    end

    it "has no position for a date off the grid" do
      p = picker(date(2026, 9, 1))
      p.position_of(date(2026, 8, 30)).should be_nil
      p.position_of(date(2026, 10, 12)).should be_nil
      p.position_of(date(2027, 9, 1)).should be_nil
    end

    it "always has a position for the focus" do
      p = picker(date(2026, 9, 1))
      p.focus_position.should eq({0, 1})
      p.move_focus(1)
      p.focus_position.should eq({0, 2})
      p.focus_month_end
      p.cell_at(*p.focus_position).not_nil!.focused?.should be_true
    end
  end

  describe "moving the cursor by day" do
    it "moves one day either way" do
      p = picker(date(2026, 9, 17))
      p.move_focus(1).should eq(date(2026, 9, 18))
      p.focus.should eq(date(2026, 9, 18))
      p.move_focus(-1).should eq(date(2026, 9, 17))
    end

    it "moves a week either way, which is what up and down mean" do
      p = picker(date(2026, 9, 17))
      p.move_focus(7).should eq(date(2026, 9, 24))
      p.move_focus(-7).should eq(date(2026, 9, 17))
    end

    it "walks off the end of the month and takes the display with it" do
      p = picker(date(2026, 1, 31))
      p.move_focus(1)
      p.focus.should eq(date(2026, 2, 1))
      p.month.should eq(2)
      p.year.should eq(2026)
    end

    it "walks across a year boundary in both directions" do
      p = picker(date(2026, 12, 31))
      p.move_focus(1)
      p.focus.should eq(date(2027, 1, 1))
      p.year.should eq(2027)
      p.move_focus(-1)
      p.focus.should eq(date(2026, 12, 31))
      p.year.should eq(2026)
    end

    it "leaves the selection alone" do
      p = picker(date(2026, 9, 17))
      p.move_focus(40)
      p.selected.should eq(date(2026, 9, 17))
    end
  end

  describe "moving the cursor by month" do
    it "steps forward and back" do
      p = picker(date(2026, 9, 17))
      p.next_month.should eq(date(2026, 10, 17))
      p.month.should eq(10)
      p.prev_month.should eq(date(2026, 9, 17))
      p.month.should eq(9)
    end

    it "rolls the year forward at December" do
      p = picker(date(2026, 12, 15))
      p.next_month
      p.year.should eq(2027)
      p.month.should eq(1)
    end

    it "rolls the year back at January" do
      p = picker(date(2026, 1, 15))
      p.prev_month
      p.year.should eq(2025)
      p.month.should eq(12)
    end

    it "clamps a focus the new month does not have" do
      p = picker(date(2026, 1, 31))
      p.next_month.should eq(date(2026, 2, 28))
      p.month.should eq(2)
    end

    it "clamps onto a leap February" do
      p = picker(date(2024, 1, 31))
      p.next_month.should eq(date(2024, 2, 29))
    end

    it "does not un-clamp on the way back" do
      p = picker(date(2026, 1, 31))
      p.next_month
      p.prev_month
      p.focus.should eq(date(2026, 1, 28))
    end

    it "takes a multi-month step" do
      p = picker(date(2026, 9, 17))
      p.move_month(5).should eq(date(2027, 2, 17))
      p.move_month(-5).should eq(date(2026, 9, 17))
    end

    it "leaves a selection the new month does not contain untouched" do
      p = picker(date(2026, 1, 31))
      p.next_month
      p.selected.should eq(date(2026, 1, 31))
      p.focus.should eq(date(2026, 2, 28))
    end
  end

  describe "moving the cursor by year" do
    it "steps whole years" do
      p = picker(date(2026, 9, 17))
      p.move_year(1).should eq(date(2027, 9, 17))
      p.move_year(-2).should eq(date(2025, 9, 17))
    end

    it "clamps 29 February onto a common year" do
      p = picker(date(2024, 2, 29))
      p.move_year(1).should eq(date(2025, 2, 28))
    end
  end

  describe "home and end" do
    it "jumps to the first and last day of the displayed month" do
      p = picker(date(2026, 9, 17))
      p.focus_month_start.should eq(date(2026, 9, 1))
      p.focus_month_end.should eq(date(2026, 9, 30))
      p.month.should eq(9)
    end

    it "knows February's last day in both kinds of year" do
      picker(date(2026, 2, 3)).focus_month_end.should eq(date(2026, 2, 28))
      picker(date(2024, 2, 3)).focus_month_end.should eq(date(2024, 2, 29))
    end
  end

  describe "#focus_on" do
    it "moves the cursor without choosing anything" do
      p = picker
      p.focus_on(date(2027, 5, 4)).should eq(date(2027, 5, 4))
      p.year.should eq(2027)
      p.month.should eq(5)
      p.selected.should be_nil
    end
  end

  describe "choosing a day" do
    it "chooses the day under the cursor" do
      p = picker
      p.move_focus(3)
      p.select_focused.should eq(date(2026, 8, 25))
      p.selected.should eq(date(2026, 8, 25))
      p.selected?.should be_true
    end

    it "chooses an arbitrary date and takes the cursor with it" do
      p = picker
      p.select_date(date(2027, 1, 9))
      p.selected.should eq(date(2027, 1, 9))
      p.focus.should eq(date(2027, 1, 9))
      p.month.should eq(1)
    end

    it "chooses by grid position, which is what a click resolves to" do
      p = picker(date(2026, 9, 1))
      p.select_at(2, 3).should eq(date(2026, 9, 17))
      p.selected.should eq(date(2026, 9, 17))
    end

    it "answers nil for a click off the grid, and changes nothing" do
      p = picker(date(2026, 9, 17))
      p.select_at(9, 9).should be_nil
      p.select_at(0, -1).should be_nil
      p.selected.should eq(date(2026, 9, 17))
      p.focus.should eq(date(2026, 9, 17))
    end

    it "pages to the month of a spill cell that was clicked" do
      p = picker(date(2026, 9, 1))
      p.select_at(5, 6).should eq(date(2026, 10, 11))
      p.month.should eq(10)
      p.weeks.flatten.select(&.selected?).first.in_month?.should be_true
    end

    it "replaces an existing choice rather than accumulating one" do
      p = picker(date(2026, 9, 1))
      p.select_date(date(2026, 9, 2))
      p.selected.should eq(date(2026, 9, 2))
      p.weeks.flatten.count(&.selected?).should eq(1)
    end

    it "does not toggle a re-chosen day off" do
      p = picker(date(2026, 9, 17))
      p.select_date(date(2026, 9, 17))
      p.selected.should eq(date(2026, 9, 17))
      p.select_focused
      p.selected.should eq(date(2026, 9, 17))
    end
  end

  describe "#clear" do
    it "is how a date becomes no date, with no sentinel involved" do
      p = picker(date(2026, 9, 17))
      p.clear
      p.selected.should be_nil
      p.selected?.should be_false
    end

    it "leaves the cursor where the person left it" do
      p = picker(date(2026, 9, 17))
      p.move_month(2)
      p.clear
      p.focus.should eq(date(2026, 11, 17))
      p.month.should eq(11)
    end

    it "is idempotent, and a picker that never had a date can take it" do
      p = picker
      p.clear
      p.clear
      p.selected.should be_nil
    end

    it "lets a date be chosen again afterwards" do
      p = picker(date(2026, 9, 17))
      p.clear
      p.select_focused
      p.selected.should eq(date(2026, 9, 17))
    end
  end

  describe "paging does not choose" do
    it "never moves the selection, however far it pages" do
      p = picker(date(2026, 9, 17))
      p.move_month(-1)
      p.move_month(-1)
      p.move_year(-1)
      p.move_focus(-100)
      p.focus_month_start
      p.selected.should eq(date(2026, 9, 17))
    end

    it "never creates a selection where there was none" do
      p = picker
      p.next_month
      p.move_focus(9)
      p.focus_month_end
      p.move_year(3)
      p.selected.should be_nil
    end
  end

  describe "the grid over a long walk" do
    it "stays consistent month after month for eight years" do
      p = picker(date(2024, 1, 1))
      96.times do
        weeks = p.weeks
        weeks.size.should eq(6)
        in_month = weeks.flatten.count(&.in_month?)
        in_month.should eq(CalendarDate.days_in_month(p.year, p.month))
        (p.leading_spill + in_month + p.trailing_spill).should eq(42)
        p.leading_spill.should be < 7
        p.trailing_spill.should be >= 0
        weeks.flatten.count(&.focused?).should eq(1)
        p.next_month
      end
    end
  end
end
