require "./calendar_date"

module RaylibWidgets
  # A month calendar's *model*: which month is on screen, which cells the
  # grid has and which of them are spill from the neighbouring months,
  # where the keyboard cursor is, and which day (if any) is chosen.
  #
  # It draws nothing and it polls nothing. That is `TreeView`'s and
  # `Button`'s split and it is the shard's whole claim (`shard.yml`): the
  # model answers questions, the caller draws the answers, and the answers
  # are checkable with a bare `crystal spec` -- no GPU, no display, no
  # raylib link step. Concretely, nothing in this file knows about
  # pixels, fonts, colours, month names, weekday abbreviations, or which
  # physical key was pressed.
  #
  # ## Three decisions the ticket asked to be made rather than assumed
  #
  # **Week start is Monday, and it is a decision, not a parameter.**
  # A parameter nobody sets is a parameter that rots -- it accumulates a
  # default, one caller, and no test of the other branch, and then breaks
  # the first time someone flips it. Monday because the rest of this
  # model is ISO 8601 already (`CalendarDate#to_s`, `DayOfWeek`'s
  # numbering) and a calendar whose week starts on a different day from
  # the standard its dates are written in is two conventions where one
  # would do. It is `WEEK_START`, one line, read by `#leading_spill` and
  # `#weekday_order` and by nothing else -- so if burl ever grows a
  # locale setting, this is the single place a parameter would go in, and
  # `#weekday_order` is already the accessor a caller labels its columns
  # from rather than hardcoding a list that would then disagree.
  #
  # **Clearing is `#clear`, and "no date" is `nil`.** `selected` is a
  # `CalendarDate?`. There is no zero date, no 1970-01-01 standing in for
  # absent, and no sentinel a caller has to recognise -- a due date is
  # genuinely optional and the type says so, so a caller that forgets to
  # handle "none" gets a compile error rather than a note due half a
  # century ago. Note the deliberate non-behaviour: clicking or
  # re-selecting the already-selected day does *not* toggle it off. A
  # click that undoes itself is a trap, and the caller is expected to
  # bind an explicit key (burl's would be Delete or Backspace) to
  # `#clear`.
  #
  # **Keyboard navigation lives here, key codes do not.** Every movement
  # is a named method taking no input state: `#move_focus`, `#move_month`,
  # `#move_year`, `#focus_month_start`, `#focus_month_end`,
  # `#select_focused`, `#clear`. Which physical key reaches which of them
  # is the owner's table (burl's `App#build_actions`), for the reason
  # `Button` states at length: a widget that read the keyboard itself
  # would open a second input path that a scripted step could never
  # drive, because a script has no real X11 keypress to offer it. The
  # binding these were designed against, and what a caller should
  # implement unless it has a reason not to:
  #
  #     Left / Right        move_focus(-1) / move_focus(1)
  #     Up / Down           move_focus(-7) / move_focus(7)
  #     PageUp / PageDown   move_month(-1) / move_month(1)
  #     Shift+PageUp/Down   move_year(-1) / move_year(1)
  #     Home / End          focus_month_start / focus_month_end
  #     Enter / Space       select_focused
  #     Delete / Backspace  clear
  #
  # ## Focus and selection are two different things
  #
  # `focus` is the cursor: always a real date, never nil, and it is what
  # decides which month is displayed (`#year`, `#month`). `selected` is
  # the answer: nullable, and moved only by `#select_date`,
  # `#select_focused`, `#select_at` and `#clear`.
  #
  # Keeping them apart is what makes paging safe. Someone who opens a
  # note due in September and pages back to August to check something has
  # not thereby changed when the note is due; nothing but an explicit
  # selection does that. It also means the displayed month never has to
  # answer "what if the focus is somewhere else" -- there is only one
  # month, the focused one, and an arrow key that walks off the end of it
  # simply lands in the next one and takes the display with it.
  class DatePicker
    # See the class comment: a decision, not a parameter.
    WEEK_START = DayOfWeek::Monday

    DAYS_PER_WEEK = 7

    # Six rows, always, even for a February that fits in four.
    #
    # The alternative -- as many whole weeks as the month needs, 4 to 6 --
    # is more honest about the month and worse to use: the grid changes
    # height as you page through it, so every control under it jumps, and
    # the cell under the pointer becomes a different day between one
    # frame and the next. A fixed grid costs a couple of extra spill
    # weeks in the rare short month and nothing else, and it is what
    # every desktop calendar does.
    WEEKS_ON_GRID = 6

    CELLS_ON_GRID = WEEKS_ON_GRID * DAYS_PER_WEEK

    # One square of the grid, with every question a draw loop asks about
    # it already answered -- so drawing is `if cell.focused?` rather than
    # four comparisons against picker state that each call site would get
    # subtly differently.
    #
    # `in_month?` is the spill flag the ticket asked for: false means this
    # is a real date from the month before or after, drawn dimmed by
    # convention. It is a real date and not a blank on purpose -- a blank
    # cannot be clicked, and "click the greyed 1st to jump to next month"
    # is behaviour people already expect.
    struct Cell
      getter date : CalendarDate
      getter? in_month : Bool
      getter? selected : Bool
      getter? focused : Bool
      getter? today : Bool

      def initialize(@date : CalendarDate, @in_month : Bool,
                     @selected : Bool, @focused : Bool, @today : Bool)
      end

      # The complement of `#in_month?`, because both readings appear in
      # draw code and `!cell.in_month?` inverted at the call site is the
      # sort of thing that ends up inverted in one of them.
      def spill? : Bool
        !@in_month
      end
    end

    # The date the caller considers "today", for the ring every calendar
    # draws around it. Passed in and never derived: working out what day
    # it is means picking a time zone, and this shard does not have one
    # (see `CalendarDate`). It is also fixed for the life of the picker,
    # which is a real if uninteresting limitation -- a picker left open
    # across midnight keeps yesterday's ring.
    getter today : CalendarDate

    # The keyboard cursor. Always a real date; the displayed month is
    # this date's month.
    getter focus : CalendarDate

    # The chosen day, or `nil` for "no date". See the class comment.
    getter selected : CalendarDate?

    # Opens on the selected date when there is one, on `today` when there
    # is not -- which is the behaviour a caller wants in both cases and
    # saves every one of them writing `selected || today` itself.
    def initialize(today : CalendarDate, selected : CalendarDate? = nil)
      @today = today
      @selected = selected
      @focus = selected || today
      @grid = nil.as(Tuple(CalendarDate, CalendarDate?, Array(Array(Cell)))?)
    end

    # --- what is on screen --------------------------------------------

    def year : Int32
      @focus.year
    end

    def month : Int32
      @focus.month
    end

    def selected? : Bool
      !@selected.nil?
    end

    # The seven weekdays in the order the columns run, starting at
    # `WEEK_START`. The caller labels its header from this rather than
    # from a list of its own, so the labels cannot drift out of step with
    # the grid underneath them.
    def weekday_order : Array(DayOfWeek)
      Array.new(DAYS_PER_WEEK) do |i|
        DayOfWeek.new((WEEK_START.value - 1 + i) % 7 + 1)
      end
    end

    # How many cells before the 1st belong to the previous month: 0 when
    # the month happens to start on `WEEK_START`, up to 6.
    def leading_spill : Int32
      (@focus.first_of_month.day_of_week.value - WEEK_START.value) % 7
    end

    # How many cells after the last day belong to the next month. Larger
    # than a week whenever the month is short enough that the fixed six
    # rows overshoot it -- February 2021 started on a Monday and has 28
    # days, so its grid carries two whole spill weeks.
    def trailing_spill : Int32
      CELLS_ON_GRID - leading_spill - CalendarDate.days_in_month(year, month)
    end

    # The date in the grid's top-left cell.
    def grid_start : CalendarDate
      @focus.first_of_month.shift(-leading_spill)
    end

    # The grid: `WEEKS_ON_GRID` rows of `DAYS_PER_WEEK` cells, every row
    # starting on `WEEK_START`.
    #
    # Memoised against the state it is built from -- the focus (which
    # carries the displayed month) and the selection -- rather than
    # against a scattering of `invalidate!` calls in every mutator. A
    # cache key that is simply *the inputs* cannot go stale when a new
    # mutator is added and its author forgets one, which is the failure
    # mode the `TreeView` version of this has to stay alert to.
    #
    # The returned array is the memo, not a copy; treat it as read-only,
    # the same contract `TreeView#visible_rows` documents.
    def weeks : Array(Array(Cell))
      if cached = @grid
        cached_focus, cached_selected, rows = cached
        return rows if cached_focus == @focus && cached_selected == @selected
      end
      rows = build_weeks
      @grid = {@focus, @selected, rows}
      rows
    end

    # The cell at a grid position, or `nil` if the position is off the
    # grid -- what a caller resolves a click to after doing its own
    # pixels-to-row-and-column arithmetic, which is the only part of hit
    # testing this model cannot do.
    def cell_at(row : Int32, column : Int32) : Cell?
      return nil unless 0 <= row < WEEKS_ON_GRID
      return nil unless 0 <= column < DAYS_PER_WEEK
      weeks[row][column]
    end

    # Where `date` sits in the current grid as `{row, column}`, or `nil`
    # if this month's grid does not reach it. Index arithmetic rather
    # than a scan, and the inverse of `#cell_at`.
    def position_of(date : CalendarDate) : Tuple(Int32, Int32)?
      offset = grid_start.days_until(date)
      return nil unless 0 <= offset < CELLS_ON_GRID
      {offset // DAYS_PER_WEEK, offset % DAYS_PER_WEEK}
    end

    # Where the cursor is, for a caller drawing it without scanning 42
    # cells. Never nil: the grid is built around the focused month, so it
    # always contains the focus.
    def focus_position : Tuple(Int32, Int32)
      offset = grid_start.days_until(@focus)
      {offset // DAYS_PER_WEEK, offset % DAYS_PER_WEEK}
    end

    # --- moving the cursor --------------------------------------------
    #
    # All of these return the new focus, so a caller can act on it
    # without a second read.

    # `days` forward (or back). Crossing out of the displayed month
    # brings the display with it: Right on 31 January shows February,
    # because the alternative -- a cursor that stops at the edge -- makes
    # the last week of a month unreachable except by paging.
    def move_focus(days : Int32) : CalendarDate
      @focus = @focus.shift(days)
    end

    # `months` forward (or back), clamping the day into the target month
    # (31 January -> 28 February) and rolling the year at December.
    # The selection does not move; see the class comment.
    def move_month(months : Int32) : CalendarDate
      @focus = @focus.shift_months(months)
    end

    def next_month : CalendarDate
      move_month(1)
    end

    def prev_month : CalendarDate
      move_month(-1)
    end

    # `years` forward (or back), with the same clamp: 29 February in a
    # leap year lands on the 28th.
    def move_year(years : Int32) : CalendarDate
      @focus = @focus.shift_years(years)
    end

    def focus_month_start : CalendarDate
      @focus = @focus.first_of_month
    end

    def focus_month_end : CalendarDate
      @focus = @focus.last_of_month
    end

    # Put the cursor on a specific date without choosing it -- what a
    # "today" button does, and what a caller reopening on a date it holds
    # can use.
    def focus_on(date : CalendarDate) : CalendarDate
      @focus = date
    end

    # --- choosing, and un-choosing -------------------------------------

    # Choose `date`, moving the cursor to it as well -- so a click on a
    # spill cell selects that day *and* pages to its month, which is what
    # clicking the greyed 1st in the last row visibly means.
    def select_date(date : CalendarDate) : CalendarDate
      @focus = date
      @selected = date
      date
    end

    # Choose whatever the cursor is on. The Enter key.
    def select_focused : CalendarDate
      select_date(@focus)
    end

    # Choose the day at a grid position, or nothing if the position is
    # off the grid. Returns the date chosen, `nil` if none was -- so a
    # caller routing a click can tell "handled" from "missed" the way
    # `Button#click` lets it.
    def select_at(row : Int32, column : Int32) : CalendarDate?
      cell = cell_at(row, column)
      return nil unless cell
      select_date(cell.date)
    end

    # No date. The whole answer to "a due date is optional": not a
    # sentinel, not a zero date, just `nil`.
    #
    # Leaves the cursor where it was rather than jumping it back to
    # today -- clearing a date is usually followed by picking a different
    # one nearby, and a cursor that teleports on the way would undo the
    # paging that got there.
    def clear : Nil
      @selected = nil
    end

    private def build_weeks : Array(Array(Cell))
      start = grid_start
      displayed_year = year
      displayed_month = month
      selected = @selected
      Array.new(WEEKS_ON_GRID) do |row|
        Array.new(DAYS_PER_WEEK) do |column|
          date = start.shift(row * DAYS_PER_WEEK + column)
          Cell.new(
            date,
            date.year == displayed_year && date.month == displayed_month,
            selected == date,
            date == @focus,
            date == @today,
          )
        end
      end
    end
  end
end
