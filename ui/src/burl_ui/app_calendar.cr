require "burl-backend/burl"
require "raylib-widgets/date_picker"
require "raylib-widgets/scrollbar"
require "./app"
require "./app_structured_view"
require "./body_display"
require "./footer"
require "./palette"

module Burl
  module UI
    # A calendar over a todo.txt note's `due:` dates: the fourth *view*
    # in #325's family, after the list, the Eisenhower matrix and
    # (still to come) sorted and grouped. Ticket #374, first half.
    #
    # ## It is a view, on ADR-0033's exact terms
    #
    # `notes.format` still says `todotxt`, the buffer is still the same
    # bytes, and every other reader of the note is untouched. What
    # changes is one column -- `notes.view`, now carrying a third value
    # -- and which producer `#structured_body_lines` asks for its
    # `Array(StyledLine)`. Nothing here writes a date, moves a line or
    # invents a row, so a calendar is a rendering of *any* todo.txt
    # file: one in a `.burl`, one imported off disk, one somebody else
    # wrote. That is the whole claim #374's first half makes, and it is
    # the reason that half is cheap while its second half (events) is
    # not.
    #
    # `notes.view` needed no migration and no schema change to gain a
    # third value, which is ADR-0033 part 7's own prediction coming
    # true rather than a coincidence: the column carries no `CHECK`
    # precisely so that a build with one more view than the file's
    # writer can still open it.
    #
    # ## `due:` is an opaque string, and this is the file that has to
    # ## decide what that means
    #
    # The `todotxt` shard does not parse `due:`. Its documented
    # round-trip property is `parse_line(s).to_line == s`, so
    # `Todotxt.parse_line("Book flights due:tomorrow").due` is the
    # string `"tomorrow"` and the shard is right to leave it there:
    # todo.txt says a line may carry `key:value` pairs and says nothing
    # about what any value looks like. Real files contain
    # `due:tomorrow`, `due:next-week`, `due:2026-13-45` and typos.
    #
    # **So a calendar must interpret `due:`, and the interesting
    # decision is what it does with a value it cannot read.** Three
    # answers were available and only one of them is honest:
    #
    #   * **Drop it.** A task carrying `due:tomorrow` would simply not
    #     appear. That is a task silently vanishing from a calendar
    #     because of how somebody spelled a word -- the worst failure
    #     available here, because the note still says the task is due
    #     and the picture says nothing at all.
    #   * **Guess.** Resolve `tomorrow` against a clock. That means
    #     picking a time zone, and `RaylibWidgets::CalendarDate` refuses
    #     to have one for a stated reason: a due date that becomes the
    #     day before when read on a laptop three hours west is not a bug
    #     anyone finds quickly. It also invents an answer the *text*
    #     does not contain, which is the opposite of what a view is.
    #   * **Show it, unplaced.** Which is what this does.
    #
    # **That choice was already made, and finding out so is the point of
    # having written it down.** ADR-0039 -- "a parser refuses rather
    # than guesses, and never discards a line" -- says an unrecognised
    # input keeps its position and its bytes, the reader is shown what
    # was not understood, and the subset can be asked whether it
    # understood everything. Its own Status says it was written "so the
    # fourth does not have to rediscover it", after todo.txt, #321's
    # tokeniser and #339's PlantUML arrived at the same rule separately.
    # This is the fourth: the `UNDATED` band is 0039's "can be asked
    # whether it understood everything" with a count beside it, and the
    # two rejected answers above are its two named failure modes.
    #
    # A task whose `due:` does not parse as `YYYY-MM-DD` is listed under
    # `CALENDAR_UNDATED_LABEL` at the foot of the agenda, with its raw
    # value visible in the line exactly as the file spells it. It is not
    # in a cell, because burl does not know which cell; it is not
    # hidden, because burl knows it is due. The remedy -- editing the
    # value into a date -- is one keystroke away in the view next door,
    # and this is the surface that says it is needed.
    #
    # **A task with no `due:` at all is a different case and is simply
    # not drawn.** It has told the calendar nothing, so there is nothing
    # to place and nothing to report; that is ADR-0033 part 3's
    # lossiness, restated one view over. The distinction this file draws
    # is between *silence* and *something burl could not read*, and only
    # the second is a finding.
    #
    # `rec:1m` -- the todo.txt community's recurrence convention, which
    # appears in the shard's own doc examples -- is deliberately not
    # read. It is not RFC 5545, burl has no recurrence concept, and a
    # calendar that expanded one would be inventing rows that are not in
    # the text. It reaches this file as an ordinary `key:value` token on
    # the line and is drawn as one.
    #
    # ## The month grid answers "when", the agenda answers "what"
    #
    # Seven columns of task text do not fit in this pane and never will:
    # the body pane is 210px at the render suite's 800x450, so a seventh
    # is thirty pixels, in which every task, every count and every
    # header truncates to `..`. That is the "rendering that gave up"
    # ADR-0033 part 8 refuses to ship, and it is a property of the
    # arithmetic rather than of this fixture -- widening the window
    # helps and does not fix it, because a calendar week is always seven
    # of whatever you have.
    #
    # So the two questions are drawn in the two places that can hold
    # them. **The grid is one row per week and carries day numbers and
    # counts** -- `7 3` is "three things due on the 7th", and fits in
    # thirty pixels. **The agenda underneath is full pane width** and
    # carries the tasks themselves, in date order, with their checkboxes
    # live. Every calendar that has ever had to fit in a column does
    # this, and it is the shape that made a minimum-width refusal nearly
    # unreachable rather than routine.
    #
    # The grid is `DatePicker`'s, not a second one. #178's due-date
    # picker in the CONTEXT column already computes six week rows from a
    # Monday, with spill days flagged and today marked, and it is the
    # one piece of real arithmetic in `CalendarDate`
    # (`#day_number`/`#from_day_number`). A view whose month grid
    # disagreed with the picker that sets the dates it draws would be a
    # fact stored twice -- ADR-0016's standing rule -- so this holds a
    # `DatePicker` and reads `#weeks` off it. It never calls
    # `#select_date`: the picker's *selection* is what a person chose,
    # and nothing in a view chooses anything.
    #
    # ## What it does not do, and why that is not an oversight
    #
    # **Nothing here writes a `due:` date.** Dragging a task from the
    # 7th to the 9th is the obvious next gesture and it is a *write*, of
    # exactly the kind #325's matrix drag is; #374's first half is the
    # rendering, and the ticket says so. The one write reachable from
    # this view is the checkbox `#todo_spans` already puts on every
    # task, which is `#toggle_todo!` resolving a buffer row -- the same
    # write the list view has always offered, from the same method, with
    # no code of its own here.
    #
    # **There are no events.** #374's second half needs four answers
    # that do not exist yet -- what an event is, date-only versus
    # datetimes with zones, whether it lands in the Merkle hash, whether
    # it is read-only first -- and `grep -niE
    # '(vevent|vtodo|icalendar|caldav|rrule|dtstart|recurrence)'` over
    # `backend/src` and `ui/src` still returns nothing. A start time is
    # the boundary: anything in this file that needed one would have
    # left the half of the ticket it belongs to.
    @[Part("window")]
    class App
      # `notes.view`'s value for this view, beside `MATRIX_VIEW`. One
      # place, because the column, the menu entry and the manifest field
      # all have to agree about the string.
      CALENDAR_VIEW = "calendar"

      # Seven columns and six week rows, both read off `DatePicker`
      # rather than spelled again. The widget argues for the fixed six
      # in place: as many whole weeks as the month needs is more honest
      # and worse to use, because the grid changes height as you page
      # through it and every row under it jumps. That argument is
      # stronger here than it is there -- the agenda is what is under
      # it, and a month that gave the agenda one more row than the month
      # before it would move a reader's place in a list every time they
      # paged.
      CALENDAR_COLUMNS   = RaylibWidgets::DatePicker::DAYS_PER_WEEK
      CALENDAR_WEEK_ROWS = RaylibWidgets::DatePicker::WEEKS_ON_GRID

      # The grid's own rows: the month header, the weekday header, and
      # one row per week. The agenda gets everything below it, minus its
      # own header.
      CALENDAR_GRID_ROWS = 2 + CALENDAR_WEEK_ROWS

      # A column narrower than this cannot hold a two-digit day number,
      # which is the least this view can be and still be a calendar.
      #
      # `MATRIX_MIN_COL_PX`'s decision at a seventh of the scale, and it
      # is nearly unreachable on purpose: a seventh of burl's own 210px
      # body pane is 30px, so the default window draws the grid rather
      # than a refusal. That is the whole reason the tasks are in an
      # agenda and not in the cells -- with text in the cells this
      # constant would have to be `MATRIX_MIN_COL_PX` and the refusal
      # would be what the default window showed.
      CALENDAR_MIN_COL_PX = 20

      # And the other axis, which the matrix never had to state because
      # its grid is two rows tall and this one is eight. A pane that
      # cannot hold the grid *and* an agenda header *and* one row of
      # agenda is not showing a calendar, so it says so instead of
      # drawing a grid with nothing under it.
      CALENDAR_MIN_ROWS = CALENDAR_GRID_ROWS + 2

      # What the pane says when it cannot hold the view.
      #
      # Two words for `MATRIX_NARROW_LABEL`'s reason -- the widest pane
      # that can be in this state is 139px, by the refusal's own
      # arithmetic -- and "small" rather than "narrow" because unlike
      # the matrix this one refuses in both axes and a message naming
      # the wrong one sends the reader to the wrong edge.
      #
      # That arithmetic is about the **widest** pane that can be in this
      # state and says nothing about the narrowest, which is where #466
      # found it: `calendar-too-small` is pinned to 850x450 precisely so
      # the drag leaves 100px, because at the harness's own 800x450 the
      # same drag leaves 50px and `Footer.truncate` cut this to
      # `Too s..` -- the frame whose entire subject is burl *saying* the
      # pane is too small, photographing burl failing to say it.
      CALENDAR_SMALL_LABEL = "Too small"

      # The same refusal for panes narrower than those two words fit,
      # longest rung first (#466). `MATRIX_NARROW_LABELS` carries the
      # argument for the ladder itself; this is the same one over the
      # same `Footer.first_fitting`.
      #
      # **`Small` keeps the adjective where the matrix's rung keeps a
      # verb, and that asymmetry is the point rather than an oversight.**
      # That view refuses on one axis, so it can say `Widen` and be
      # right. This one refuses in *both* -- `CALENDAR_MIN_COL_PX` and
      # `CALENDAR_MIN_ROWS` -- so a remedy here would have to name an
      # edge it does not know, which is precisely the "message naming
      # the wrong one sends the reader to the wrong edge" the paragraph
      # above rejects. It keeps the symptom because the symptom is the
      # part it can state truthfully at this width.
      #
      # It fits, measured rather than assumed: `Small` draws whole at
      # the 50px pane the 800x450 harness reaches, which is the width
      # `calendar-too-small` is pinned away from. `Narrow` did not fit
      # the same pane one file over, so neither word's fit predicts the
      # other's -- the letterforms differ more than the character counts
      # do.
      #
      # Not shared with the matrix's tuple even though the shape is
      # identical: the two views refuse for different reasons and about
      # different edges, and one constant naming both would be the
      # message naming the wrong axis that this label's own paragraph
      # above exists to prevent.
      CALENDAR_SMALL_LABELS = {CALENDAR_SMALL_LABEL, "Small", "!"}

      # The rules, sharing the markdown table's two roles for
      # `matrix_rule_color`'s reason: this is the same kind of thing a table
      # rule is -- chrome separating the cells of a grid -- and a third
      # pair of greys would claim it was a different kind of thing.
      # Filled rectangles only, never `draw_line`, on the same HANDOFF
      # note about llvmpipe.
      private def calendar_rule_color : Raylib::Color
        md_table_rule_color
      end

      private def calendar_column_color : Raylib::Color
        md_table_column_color
      end

      # The agenda's two section headers. `DUE` is what the grid placed;
      # `UNDATED` is what it could not.
      #
      # "Undated" rather than "unparsed" or "invalid": the word is about
      # the *task* as this view can see it, not about a failure of the
      # parser, and a person reading `UNDATED 1` above `Book flights
      # due:tomorrow` has been told everything they need to fix it. Both
      # carry a count, on `#matrix_header_text`'s reasoning -- the
      # agenda scrolls, so the number beside the name is the only thing
      # on screen saying how much is below the fold.
      CALENDAR_AGENDA_LABEL  = "DUE"
      CALENDAR_UNDATED_LABEL = "UNDATED"

      # What the agenda says when the month placed nothing and nothing
      # was undated. `MATRIX_EMPTY_LABEL`'s value and its reason: a real
      # answer beats an empty box, and a band drawn with no rows under a
      # header reads as a rendering that failed.
      CALENDAR_EMPTY_LABEL = MATRIX_EMPTY_LABEL

      # Three letters where they fit, and `TODO_WEEKDAY_LETTERS`' single
      # letter where they do not.
      #
      # A second list rather than a truncation of this one, because
      # `Footer.truncate` would spend its two dots saying nothing:
      # `M..` is wider than `M` and carries no more information. The
      # order comes from `DatePicker#weekday_order` in both cases, so
      # neither list can drift out of step with the grid under it --
      # which is what the widget's own comment asks a caller to do.
      CALENDAR_WEEKDAY_NAMES = {
        RaylibWidgets::DayOfWeek::Monday    => "Mon",
        RaylibWidgets::DayOfWeek::Tuesday   => "Tue",
        RaylibWidgets::DayOfWeek::Wednesday => "Wed",
        RaylibWidgets::DayOfWeek::Thursday  => "Thu",
        RaylibWidgets::DayOfWeek::Friday    => "Fri",
        RaylibWidgets::DayOfWeek::Saturday  => "Sat",
        RaylibWidgets::DayOfWeek::Sunday    => "Sun",
      }

      # How today is marked: `[7]` rather than a colour alone.
      #
      # A colour is invisible to `body_drawn`, which is the manifest
      # field a `.rules` file asserts a rendering with, so a golden
      # would be the *only* evidence that the right day was ringed --
      # and a golden cannot tell "today is marked" from "some day is
      # marked". Brackets are ASCII, inside the atlas `Fonts.load`
      # bakes, and they put the claim in text where a rule can name it.
      # The colour is there too; this is the half that can be asserted.
      CALENDAR_TODAY_OPEN  = "["
      CALENDAR_TODAY_CLOSE = "]"

      # How wide the "something is due here" bar under a day number is.
      # Six pixels: wide enough to see at a glance in a thirty-pixel
      # cell, narrow enough not to be mistaken for the rule that closes
      # the week row three pixels below it.
      CALENDAR_MARKER_W = 6

      # How far one notch of the wheel moves the agenda.
      # `MATRIX_WHEEL_ROWS`' value by reference rather than by copy: an
      # agenda is a long list and every long list in burl scrolls at
      # three.
      CALENDAR_WHEEL_ROWS = MATRIX_WHEEL_ROWS

      # --- state -----------------------------------------------------------

      # The month on screen, held as the `DatePicker` that computes it.
      #
      # A whole picker rather than a bare `CalendarDate` because
      # `#weeks` is the thing this view actually needs and the widget
      # already has it -- six rows from a Monday, spill days flagged,
      # today marked, memoised against its own inputs. Nothing here ever
      # calls `#select_date`, `#select_at` or `#clear`: a selection is
      # an answer somebody gave, and a view gives none.
      #
      # `App.today` fixes what "today" means for the life of the app,
      # which is `DatePicker`'s own stated limitation (a picker left
      # open across midnight keeps yesterday's ring) and is what
      # `BURL_UI_TODAY` pins so a committed golden does not expire at
      # midnight or change shape monthly.
      #
      # An ivar with a class-body initializer, so it needs no line in
      # `App#initialize` -- the allowance `@matrix_scroll` and
      # `@matrix_view_button` already take one file over.
      @calendar_picker : RaylibWidgets::DatePicker = RaylibWidgets::DatePicker.new(App.today)

      # The agenda's scrollbar. One, not four: the agenda is a single
      # list, so #332's per-cell scrolling has nothing to be per here.
      @calendar_scroll : RaylibWidgets::Scrollbar = RaylibWidgets::Scrollbar.new

      # Is the selected note drawn as a calendar right now?
      #
      # `@body_view` rather than the selected row's column, and gated on
      # the format as well as the value, for the two reasons
      # `#matrix_view?` states next door: `#sync_body_to_selection!`
      # flushes the outgoing note after the selection has moved, and a
      # `view` left on a note somebody then switched to markdown must be
      # inert rather than wrong.
      def calendar_view? : Bool
        # `#matrix_view?`'s reference arm, for its reason (#495).
        if ref = @shown
          return ref.lens == CALENDAR_VIEW
        end
        @body_format == Burl::Tasks::FORMAT && @body_view == CALENDAR_VIEW
      end

      # `"2026-09"` -- the month on screen, for the manifest and the
      # `.rules` file that asserts a page.
      #
      # A field rather than something read off `body_drawn`, on
      # `matrix_scroll`'s reasoning: the header prints a month name and
      # a golden shows a grid, and neither says which month the *model*
      # thinks it is on. A wheel that redrew the grid without moving the
      # focus, or the reverse, is exactly the class of failure #296's
      # click-addressing bug was.
      def calendar_month_key : String
        sprintf("%04d-%02d", @calendar_picker.year, @calendar_picker.month)
      end

      # How far the agenda is scrolled -- `StructuredKey`'s field and
      # the manifest's `calendar_scroll`.
      def calendar_agenda_offset : Int32
        @calendar_scroll.offset
      end

      # Back to today's month and the top of the agenda.
      #
      # A selection *move* only, beside `#reset_matrix_scroll!` and on
      # its reasoning: arriving at a different note starts at the top of
      # it, and a note whose text changed under the reader should not
      # yank them anywhere. Not on a view toggle either -- somebody who
      # pages to November, glances at the list and comes back has not
      # asked to be sent home.
      def reset_calendar_view! : Nil
        @calendar_picker.focus_on(App.today)
        @calendar_scroll.scroll_to(0)
      end

      # The body pane's own scrollbar, held at zero while the calendar
      # is drawn. `#pin_body_scroll_for_matrix!`'s job and its argument:
      # this producer hands `#place_structured` the *viewport*, so a
      # body offset left over from the list view would be a second
      # subtraction applied to rows that already are the visible ones.
      private def pin_body_scroll_for_calendar! : Nil
        @body_scroll.scroll_to(0) if calendar_view?
      end

      # --- the layout ------------------------------------------------------

      # A laid-out calendar: the lines to draw, and what the agenda
      # underneath them is showing.
      #
      # `grid_rows` is how many of `lines` the grid and its two headers
      # occupy, which is the boundary `#handle_calendar_wheel` resolves
      # against -- above it the wheel pages the month, below it the
      # wheel scrolls the agenda. One number off the walk that emitted
      # the rows, rather than a rectangle computed a second time, on
      # `MatrixLayout`'s rule: a hit test that re-derives geometry the
      # draw already decided is a second arithmetic waiting to disagree.
      #
      # **`lines` is the viewport, not the document**, exactly as
      # `MatrixLayout`'s is. The agenda's offset is applied here, when
      # its rows are chosen, so there is nowhere downstream to subtract
      # it again.
      record CalendarLayout,
        lines : Array(StyledLine),
        grid_rows : Int32,
        agenda_rows : Int32,
        agenda_total : Int32,
        agenda_offset : Int32

      # The calendar as `Array(StyledLine)` -- what
      # `#structured_body_lines` asks for.
      private def calendar_lines(source : String) : Array(StyledLine)
        calendar_layout(source).lines
      end

      # One entry in the agenda: which task, and the date it was placed
      # on (`nil` for an undated one, and for a header or a
      # continuation row).
      record CalendarEntry,
        index : Int32,
        todo : Todotxt::TodoLine,
        date : RaylibWidgets::CalendarDate?

      # Lay the whole thing out.
      #
      # `BodyDisplay.strip` on the way in for `#todotxt_lines`' reason:
      # a `[[Text::id]]` in a task keeps its id in the buffer, because
      # `Task#line` has to index the real body, and the id is hidden at
      # the one point that is about drawing.
      #
      # #296's filter is applied after `each_with_index` has handed out
      # the number and never before, which is the same rule every
      # producer in this family keeps: that number is what a checkbox's
      # action name is built from and what `#todo_row_at` walks the
      # *buffer* to resolve, and the buffer knows nothing about the
      # filter.
      private def calendar_layout(source : String) : CalendarLayout
        size = @settings.font_size
        hide = hide_completed_tasks?

        # One pass over the note, bucketing by what `due:` turned out to
        # be. Three outcomes, and the middle one is this ticket's whole
        # decision: a readable date, a value that is not one, and no
        # `due:` at all.
        dated = Hash(String, Array(CalendarEntry)).new do |h, k|
          h[k] = [] of CalendarEntry
        end
        undated = [] of CalendarEntry
        dated_total = 0
        Todotxt.parse(BodyDisplay.strip(source)).each_with_index do |todo, index|
          next if hide && todo.done
          # A shown search reference lays out only the lines a task kind
          # matched (#498, `VirtualNote#lens?`); the index is untouched.
          next unless virtual_lens_index?(index)
          next unless raw = todo.due
          if date = RaylibWidgets::CalendarDate.parse?(raw)
            dated[date.to_s] << CalendarEntry.new(index, todo, date)
            dated_total += 1
          else
            undated << CalendarEntry.new(index, todo, nil)
          end
        end

        # Seven columns from the pane rather than a fixed cell width, so
        # the rightmost column ends at the pane's edge and the rounding
        # is spread one pixel at a time instead of piling up on the
        # last one.
        col_x = Array.new(CALENDAR_COLUMNS) { |i| @body_pane_width * i // CALENDAR_COLUMNS }
        col_w = Array.new(CALENDAR_COLUMNS) do |i|
          @body_pane_width * (i + 1) // CALENDAR_COLUMNS - col_x[i]
        end
        return calendar_small_layout(size) if col_w.min < CALENDAR_MIN_COL_PX
        return calendar_small_layout(size) if body_visible_rows < CALENDAR_MIN_ROWS

        weeks = @calendar_picker.weeks
        order = @calendar_picker.weekday_order

        # **How much a cell says is decided once for the whole grid, not
        # once per cell** -- and the first draft did it per cell and read
        # as a bug. Thirty pixels holds three glyphs at the default font,
        # so `[23]` fits and `25 2` does not; a grid that made the call
        # cell by cell drew a count on the 2nd and the 9th and withheld
        # it from the 25th and the 31st, which looks like the counting
        # having failed rather than like a column that ran out of room.
        # It is `#matrix_header_text`'s `DO (1)` beside a bare `SCHEDULE`
        # at forty-two positions instead of four.
        #
        # So two questions, each answered for the frame, in the order
        # they matter: does today's `[23]` fit everywhere, and does the
        # widest day-plus-count fit everywhere. The second is asked with
        # the first's answer in hand, because brackets and a count are
        # charged to the same cell.
        #
        # The weekday header below takes the same all-or-nothing vote,
        # and `#calendar_marker_span` is what makes losing the counts
        # survivable: the shape of the month is *drawn* rather than
        # spelled, so a grid with no room for a number still says which
        # days have something on them.
        fits = ->(brackets : Bool, with_count : Bool) {
          weeks.all? do |week|
            (0...CALENDAR_COLUMNS).all? do |i|
              cell = week[i]
              count = dated[cell.date.to_s]?.try(&.size) || 0
              measure_text(calendar_day_text(cell, count, brackets, with_count), size) <= col_w[i]
            end
          end
        }
        brackets = fits.call(true, false)
        with_count = fits.call(brackets, true)
        weekday_names = (0...CALENDAR_COLUMNS).all? do |i|
          measure_text(CALENDAR_WEEKDAY_NAMES[order[i]], size) <= col_w[i]
        end

        lines = [] of StyledLine

        # The month header. `Sep 2026 4/9` -- the month on screen, and
        # how many of the note's readable due dates this grid actually
        # holds.
        lines << StyledLine.new([
          StyledSpan.new(
            calendar_month_text(placed_in_grid(dated), dated_total, size, @body_pane_width),
            Palette.heading, size, x: 0),
        ], 0)

        # The weekday header, and the rule that closes the grid's top.
        header = [] of StyledSpan
        order.each_with_index do |day, i|
          header << StyledSpan.new(
            weekday_names ? CALENDAR_WEEKDAY_NAMES[day] : TODO_WEEKDAY_LETTERS[day],
            Palette.muted, size, x: col_x[i])
        end
        header << StyledSpan.new("", calendar_rule_color, size,
          x: 0, box: SpanBox.new(dy: ROW_HEIGHT - 2, w: @body_pane_width, h: 1))
        lines << StyledLine.new(header, 0)

        # Six week rows. Every one carries the six column rules and a
        # rule under itself, so the pieces tile into a grid without any
        # row having to know how many rows there are -- `#append_table`
        # does the identical thing with its column rules and for the
        # identical reason.
        weeks.each do |week|
          spans = [] of StyledSpan
          week.each_with_index do |cell, i|
            count = dated[cell.date.to_s]?.try(&.size) || 0
            spans << StyledSpan.new(
              calendar_day_text(cell, count, brackets, with_count),
              calendar_day_color(cell, count), size, x: col_x[i])
            spans << calendar_marker_span(size, col_x[i]) if count > 0
            next if i.zero?
            spans << StyledSpan.new("", calendar_column_color, size,
              x: col_x[i] - 1, box: SpanBox.new(dy: 0, w: 1, h: ROW_HEIGHT))
          end
          spans << StyledSpan.new("", calendar_column_color, size,
            x: 0, box: SpanBox.new(dy: ROW_HEIGHT - 1, w: @body_pane_width, h: 1))
          lines << StyledLine.new(spans, 0)
        end

        # The agenda: everything the grid placed, in date order, then
        # everything it could not place. Laid out in full and then
        # sliced, because a task wraps to a number of rows only its own
        # layout knows -- the same reason `#matrix_column_rows` lays out
        # a whole quadrant to find out how tall it is.
        rows = calendar_agenda_rows(dated, undated, size)
        agenda_rows = body_visible_rows - CALENDAR_GRID_ROWS - 1
        @calendar_scroll.update(rows.size, agenda_rows)
        offset = @calendar_scroll.offset

        # The agenda's own header, carrying the rule that separates it
        # from the grid. At `dy: 0` rather than on a row of its own:
        # the grid is eight rows and the pane is nineteen, so a row
        # spent on a rule is a row the agenda does not get.
        lines << StyledLine.new([
          StyledSpan.new("", calendar_rule_color, size,
            x: 0, box: SpanBox.new(dy: 0, w: @body_pane_width, h: 1)),
          StyledSpan.new(
            calendar_section_text(CALENDAR_AGENDA_LABEL, placed_in_grid(dated),
              size, @body_pane_width),
            Palette.heading, size, x: 0),
        ], 0)

        agenda_rows.times do |row|
          entry = rows[offset + row]?
          lines << StyledLine.new(entry ? entry : [] of StyledSpan, 0)
        end

        CalendarLayout.new(lines, CALENDAR_GRID_ROWS, agenda_rows, rows.size, offset)
      end

      # The whole view, when the pane will not hold it.
      #
      # One row, one sentence, no grid and no agenda -- so
      # `#handle_calendar_wheel` finds no rows to route against and is
      # inert here without having to ask whether the grid was drawn.
      # `MATRIX_MIN_COL_PX`'s shape one view over.
      private def calendar_small_layout(size : Int32) : CalendarLayout
        label = Footer.first_fitting(CALENDAR_SMALL_LABELS, @body_pane_width) do |s|
          measure_text(s, size)
        end
        CalendarLayout.new(
          [StyledLine.new([StyledSpan.new(label, Palette.muted, size)], 0)],
          1, 0, 0, 0)
      end

      # How many of the note's dated tasks the grid on screen holds.
      #
      # Counted off the grid rather than by comparing months, because
      # the grid is six weeks and therefore reaches into the two months
      # either side of it: a task due on 31 August is drawn in
      # September's grid, and a count that said otherwise would
      # disagree with the picture beside it.
      private def placed_in_grid(dated : Hash(String, Array(CalendarEntry))) : Int32
        @calendar_picker.weeks.sum do |week|
          week.sum { |cell| dated[cell.date.to_s]?.try(&.size) || 0 }
        end
      end

      # The month header's text: `Sep 2026 4/9`.
      #
      # **The fraction is the answer to "where did my task go".** A
      # month grid can only ever draw six weeks of a file that may hold
      # years, so a task due in December is not on this page -- and
      # without this it would be indistinguishable from a task the view
      # had dropped. `4/9` says four of the nine readable due dates in
      # this note are in front of you, which turns a silent absence into
      # a number you can page towards.
      #
      # Two attempts rather than one truncation of the whole string, on
      # `#matrix_header_text`'s reasoning: truncating `Sep 2026 4/9`
      # produces `Sep 2026 4..`, a header that has thrown away the half
      # it was truncated for. The month is what must survive.
      private def calendar_month_text(placed : Int32, total : Int32,
                                      size : Int32, width : Int32) : String
        name = "#{TODO_MONTH_NAMES[@calendar_picker.month - 1]} #{@calendar_picker.year}"
        return Footer.truncate(name, width) { |s| measure_text(s, size) } if total.zero?
        with_count = "#{name} #{placed}/#{total}"
        return with_count if measure_text(with_count, size) <= width
        Footer.truncate(name, width) { |s| measure_text(s, size) }
      end

      # One day cell: the day number, in brackets when it is today, with
      # the count of tasks due after it.
      #
      # Both extras are *arguments* rather than decisions taken here,
      # which is the whole of the fix in `#calendar_layout`'s `fits`
      # lambda: a cell cannot know whether the cell three columns over
      # had room, and the answer has to be the same in all forty-two of
      # them. No truncation either -- `CALENDAR_MIN_COL_PX` guarantees
      # two digits fit, and everything past that is a vote.
      private def calendar_day_text(cell : RaylibWidgets::DatePicker::Cell,
                                    count : Int32, brackets : Bool,
                                    with_count : Bool) : String
        day = cell.date.day.to_s
        day = "#{CALENDAR_TODAY_OPEN}#{day}#{CALENDAR_TODAY_CLOSE}" if brackets && cell.today?
        return day unless with_count && count > 0
        "#{day} #{count}"
      end

      # The mark under a day that has something due: a small filled bar,
      # drawn whether or not the count beside it fits.
      #
      # **This is the half of the grid that cannot be voted away**, and
      # it is why losing the counts is survivable rather than fatal. A
      # thirty-pixel column holds three glyphs, so at burl's own window
      # the numbers go and the shape of the month has to be carried by
      # something that costs no glyphs at all.
      #
      # It is deliberately redundant with the count when the count is
      # there. That is not a fact stored twice in ADR-0016's sense --
      # there is one fact and one producer, drawn twice in one place --
      # and the alternative is a grid whose marks appear and disappear
      # with the font size.
      #
      # A filled rectangle, never `draw_line`: HANDOFF records that
      # primitive rasterising ~122 pixels differently between hardware
      # GL and llvmpipe, and the goldens are pinned to llvmpipe.
      private def calendar_marker_span(size : Int32, x : Int32) : StyledSpan
        StyledSpan.new("", Palette.marker, size,
          x: x, box: SpanBox.new(dy: ROW_HEIGHT - 5, w: CALENDAR_MARKER_W, h: 2))
      end

      # Three states, in the order they win: today, a day with something
      # due, a day in the month, a day spilled in from the month either
      # side. `Palette.marker` for today is the slot #178's picker
      # already marks today's cell with, so the two surfaces agree about
      # which colour "today" is.
      private def calendar_day_color(cell : RaylibWidgets::DatePicker::Cell,
                                     count : Int32) : Raylib::Color
        return Palette.marker if cell.today?
        return Palette.muted if cell.spill?
        count.zero? ? Palette.text : Palette.heading
      end

      # A section header: `DUE 4`, or `UNDATED 1`. `#matrix_header_text`
      # one view over, including the bracket-free count and the reason
      # for it -- brackets cost about twenty pixels, which is the
      # difference between a count that is always there and one that
      # appears only when the word beside it is short.
      private def calendar_section_text(label : String, count : Int32,
                                        size : Int32, width : Int32) : String
        with_count = "#{label} #{count}"
        return with_count if measure_text(with_count, size) <= width
        Footer.truncate(label, width) { |s| measure_text(s, size) }
      end

      # Every agenda row in full: the grid's tasks in date order, then
      # the undated ones under their own header.
      #
      # Date order and not file order, which is the one place this view
      # holds an opinion the matrix deliberately does not. The matrix
      # keeps the file's order inside a quadrant because a quadrant has
      # no order of its own; a calendar's whole subject *is* an
      # ordering, and an agenda that ran in file order would be a list
      # with dates printed beside it. Ties inside a day keep the file's
      # order, which is the only thing left to keep.
      #
      # No line is reordered, moved or rewritten by any of this --
      # ADR-0033 part 6's promise, and it costs nothing to keep here
      # because the sort is over a list of indices this method built.
      private def calendar_agenda_rows(dated : Hash(String, Array(CalendarEntry)),
                                       undated : Array(CalendarEntry),
                                       size : Int32) : Array(Array(StyledSpan))
        rows = [] of Array(StyledSpan)
        # The gutter the date labels sit in, measured off the widest
        # label this view can produce rather than guessed: three letters,
        # a space and two digits, plus the pad every other column in
        # burl leaves.
        gutter = measure_text("Mmm 00", size) + CONTEXT_PAD
        width = {@body_pane_width - gutter, 1}.max

        last_label = ""
        @calendar_picker.weeks.each do |week|
          week.each do |cell|
            entries = dated[cell.date.to_s]?
            next unless entries
            entries.each do |entry|
              # The date once per day, not once per task: a second
              # `Sep 07` under the first is noise, and its absence is
              # what makes a day read as a group.
              label = calendar_date_label(cell.date)
              shown = label == last_label ? "" : label
              last_label = label
              rows.concat(calendar_task_rows(entry, shown, gutter, width, size))
            end
          end
        end

        unless undated.empty?
          rows << [
            StyledSpan.new("", calendar_rule_color, size,
              x: 0, box: SpanBox.new(dy: ROW_HEIGHT - 2, w: @body_pane_width, h: 1)),
            StyledSpan.new(
              calendar_section_text(CALENDAR_UNDATED_LABEL, undated.size,
                size, @body_pane_width),
              Palette.heading, size, x: 0),
          ]
          undated.each do |entry|
            rows.concat(calendar_task_rows(entry, "", gutter, width, size))
          end
        end

        if rows.empty?
          rows << [StyledSpan.new(CALENDAR_EMPTY_LABEL, Palette.muted, size)]
        end
        rows
      end

      # One task's rows: its date label in the gutter, then the same
      # spans the list view draws, wrapped to what is left.
      #
      # `#todo_spans` with the task's index, not a read-only copy of it.
      # Read-only would have been the easier choice and the wrong one,
      # for `#matrix_column_rows`' reason: `#toggle_todo!` resolves the
      # index by walking the *buffer*, which this view has not touched,
      # so ticking a task off in the calendar is the same write it is
      # anywhere else and needs no code here.
      private def calendar_task_rows(entry : CalendarEntry, label : String,
                                     gutter : Int32, width : Int32,
                                     size : Int32) : Array(Array(StyledSpan))
        wrapped = wrap_rows(todo_spans_with_source(entry.todo, size, entry.index, body_text), width)
        wrapped = [[] of StyledSpan] if wrapped.empty?
        wrapped.map_with_index do |spans, i|
          row = [] of StyledSpan
          # Only on the first row of a task, and only for the first task
          # of a day. A continuation row carrying the date again would
          # claim to be a second task.
          if i.zero? && !label.empty?
            row << StyledSpan.new(label, Palette.muted, size, x: 0)
          end
          # **Only the first span carries an `x`**, and the rest flow
          # from it -- `#matrix_layout`'s rule, and it is the same trap:
          # `#place_structured` moves the pen to a pinned `x` before
          # drawing, so pinning every span would stack a task's runs on
          # top of each other at the gutter's edge.
          spans.each_with_index do |span, j|
            row << (j.zero? ? span.copy_with(x: span.x || gutter) : span)
          end
          row
        end
      end

      # `Sep 07` -- the month as well as the day, because the grid
      # reaches into the months either side of the one it is named
      # after and a bare `31` under `Sep 2026` would be read as the 31st
      # of September.
      private def calendar_date_label(date : RaylibWidgets::CalendarDate) : String
        sprintf("%s %02d", TODO_MONTH_NAMES[date.month - 1], date.day)
      end

      # --- the wheel -------------------------------------------------------

      # One frame's wheel over the calendar. True when the calendar owns
      # it, so `#update` can carry on routing when it does not.
      #
      # **Two gestures, resolved by where the pointer is**, which is
      # #332's decision applied to a view with two regions instead of
      # four cells: over the grid the wheel pages the month, over the
      # agenda it scrolls the list. Positional rather than modal, so
      # there is no "active region" to keep, to show or to get wrong.
      #
      # **A notch is one month, not `wheel` months.** Every other wheel
      # in burl multiplies by three because it is moving a list by rows;
      # a month is a page, and three of them per notch would make the
      # header unreadable while it went past. The sign is the one every
      # consumer here uses -- raylib reports +1 for a push away from
      # you, which means forward, which means the next month.
      #
      # True even when nothing moved, on `#handle_matrix_wheel`'s
      # reasoning: over this pane the calendar is the answer to "whose
      # wheel is this", and handing it on to `@body_scroll` would work
      # only because that scrollbar happens to be pinned.
      def handle_calendar_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false unless calendar_view?
        # The calendar is not drawn while the body is being edited
        # (`#structured_body_lines` returns nil there), so the editor's
        # own wheel is the right one in that mode and this is not.
        return false if editing_body?
        return false if wheel == 0
        return false unless in_body_pane?(mx, my)
        return true if my < body_text_top

        layout = calendar_layout(structured_source)
        return true if layout.agenda_rows.zero?
        row = (my - body_text_top) // ROW_HEIGHT
        if row < layout.grid_rows
          @calendar_picker.move_month(wheel < 0 ? 1 : -1)
        else
          @calendar_scroll.scroll(-(wheel * CALENDAR_WHEEL_ROWS).to_i)
        end
        true
      end
    end
  end
end
