require "raylib-cr"
require "raylib-cr/raygui"
require "raylib-widgets/button"
require "raylib-widgets/body_memo"
require "raylib-widgets/date_picker"
require "burl-backend/burl"
require "./app"
require "./app_context_pane"
require "./footer"

module Burl
  module UI
    # The raylib half of ticket #178: the TODO section in the CONTEXT
    # column -- priority, due date, project and context for one task --
    # and the four verbs behind it.
    #
    # Its own file reopening `App`, on the pattern `app_reflow.cr` (#158)
    # and `app_code.cr` (#160) set, and for the same reason both of them
    # give: one feature's state, geometry, drawing and click handling
    # together rather than three halves of it scattered through
    # `app.cr`, `app_draw.cr` and `app_context_pane.cr` by *kind*. It
    # keeps this ticket's footprint in `app_context_pane.cr` down to one
    # call in `#draw_context_pane` and one in `#handle_context_click`.
    #
    # Nothing here parses or writes todo.txt. `backend/src/burl/todotxt.cr`
    # does all of it, has never heard of raylib, and is specced over a
    # corpus without a window; this file knows what a pixel is and which
    # line the caret is on.
    #
    # ## Which line does this drive? The caret's, and the section is
    # gated on editing because of it
    #
    # This is the first *per-line* section in a column of per-note ones,
    # and the ticket is right that it is most of the work. EXTENSION and
    # REFLOW are about a note: a note has one language and one wrap
    # column. A todo.txt note is many tasks, and a priority belongs to
    # one of them, so the section has to name one -- and the two
    # candidates are the caret's line and a reading-view selection.
    #
    # **It is the caret's line, and the section is therefore drawn only
    # while the body is being edited** -- `editing_body? && @body_format
    # == "todotxt"`, which is #158's REFLOW gate with a different format
    # in it. That is not a coin toss, and it is not deference to #176; it
    # is the argument `app_reflow.cr` already makes about its own two
    # verbs, met exactly:
    #
    # > `editing_body?` because the scope of both verbs is the selection
    # > or the caret, and neither of those is a thing the user is looking
    # > at outside `EditBody`. A button that acts on a caret you cannot
    # > see is a button that reflows whichever paragraph you last left it
    # > in.
    #
    # Swap "reflows" for "reprioritises" and every word holds. A control
    # whose subject is the caret is honest exactly while the caret is
    # visible; outside `EditBody` the caret is still *somewhere*, which
    # is precisely what makes showing this section there a trap rather
    # than a convenience -- it would name a task the user cannot see it
    # is pointing at, and one click would rewrite that task's text.
    #
    # The reading view is where the other answer lives, and the honest
    # thing to say about it is that **the reading view has no selection
    # today**. `#structured_link_at` is its only hit test and it resolves
    # wikilinks; there is no selected row, no highlight, and nothing for
    # a per-line section to read. #176 is in flight making the `[ ]` box
    # clickable, and it may or may not leave a selection behind -- so
    # this section is built to need nothing from it and to accept
    # something from it later. See `#todo_selected_row` for the one seam
    # that would change, and this file's report for what #176 would have
    # to expose.
    #
    # ## What it shows when the answer is "no line"
    #
    # Two different nothings, and they are deliberately drawn
    # differently:
    #
    #   - **Not a todo.txt note, or not editing.** The section is not
    #     drawn at all, exactly as REFLOW is absent on a code note.
    #     Nothing above it moves, because it is last in the column and
    #     mutually exclusive with the other two sections there (one wants
    #     markdown, one wants code, this one wants todotxt).
    #   - **A todo.txt note whose caret is on a blank line.** The section
    #     is drawn, with its four rows present and every control disabled
    #     and reading `(none)`. Present-but-inert rather than absent,
    #     because this is the state a user walks *through* -- pressing
    #     Return at the end of a task puts the caret on an empty line for
    #     as long as it takes to type the next one -- and a section that
    #     vanished and reappeared under the pointer as you typed would be
    #     the worst of both. `Todotxt.parse` drops blank lines for the
    #     reading view; here a blank line is not a task and the section
    #     says so.
    class App
      # --- the surface ---------------------------------------------------
      #
      # Every control resolves a name in `App#build_actions`
      # (ADR-0018): the render harness cannot manufacture a raygui click,
      # and an input path with no entry in that table is invisible to it
      # by construction. That is why there is a `*-next` stepping verb
      # beside each dropdown and a `*-dropdown-toggle` beside that --
      # #164's theme picker made exactly the same pair for exactly the
      # same reason.

      TODO_LABEL = "TODO"

      # The four rows, as indices into one row grid, named rather than
      # spelled `1`..`4` at the several places that have to agree about
      # where each control is. Row 0 is the section label.
      TODO_ROW_LABEL    = 0
      TODO_ROW_PRIORITY = 1
      TODO_ROW_DUE      = 2
      TODO_ROW_PROJECT  = 3
      TODO_ROW_CONTEXT  = 4
      TODO_ROWS         = 5

      # Their labels, in row order, so the label column can be *measured*
      # rather than guessed -- see `#todo_label_w`. What is actually
      # drawn is `#todo_row_label`, which is these plus the scope
      # qualifier #182 added.
      TODO_ROW_LABELS = ["", "PRIORITY", "DUE", "PROJECT", "CONTEXT"]

      # What separates a label from its `1/3` (#182). A space, and the
      # qualifier is part of the same string rather than a second
      # `draw_text` beside it: `measure_text` rounds to whole pixels, so
      # measuring a label in pieces and summing is not the same width as
      # measuring it once (HANDOFF records eleven goldens disagreeing
      # over exactly that), and the label column is *measured*.
      TODO_LABEL_SCOPE_GAP = " "

      # Chrome sizes, fixed rather than `@settings.font_size`, the same
      # call the rest of this column makes (`CONTEXT_FONT_SIZE`): the
      # column is 170px wide whatever the document's font is doing, and a
      # control that grew with it would run out of column.
      TODO_FONT_SIZE = CONTEXT_SECTION_FONT_SIZE
      TODO_CONTROL_H = ROW_HEIGHT - 4
      # Air between the label column and the control beside it.
      TODO_LABEL_GAP = 6
      # A control narrower than this is not worth drawing, so the label
      # column gives way first on a window narrow enough to matter.
      TODO_MIN_CONTROL_W = 56
      # raygui's own `DROPDOWNBOX, DROPDOWN_ITEMS_SPACING` default, read
      # out of `GuiLoadStyleDefault` in raygui.h rather than guessed --
      # the same number `SETTINGS_DROPDOWN_SPACING` carries next door,
      # and needed here for the same reason: raygui offers no way to ask
      # a control how far it currently reaches when open.
      TODO_DROPDOWN_SPACING = 2

      # Filled rectangles, never `draw_rectangle_lines` -- HANDOFF.md
      # records that primitive rasterising ~122 pixels differently
      # between hardware GL and llvmpipe, which would make these goldens
      # meaningful only on the renderer they were recorded with. Every
      # border below is two filled rects, an outer and an inner.
      TODO_CONTROL_BG   = Raylib::LIGHTGRAY
      TODO_CONTROL_TEXT = Raylib::BLACK
      TODO_DISABLED     = Raylib::GRAY

      # What a control says when the line has no such token, and what the
      # first entry of every one of the three dropdowns is. It is a real
      # choice and not an absence of one: picking it *removes* the token,
      # which is the only way back from a tag or a priority that was set
      # by mistake -- the same argument `EXTENSION_NONE_LABEL` makes one
      # slot up in this column.
      TODO_NONE_LABEL = "(none)"

      # The priorities burl *offers*, and this is an offer rather than
      # the authority -- the same distinction `EXTENSION_CHOICES` draws.
      # The format allows `(A)` through `(Z)`; a 27-entry dropdown opens
      # 670px below its own row, which is more than twice the whole
      # window, so a list has to stop somewhere and A-D is where every
      # todo.txt tool in the world stops.
      #
      # **A line whose priority is off this list is not misreported.**
      # `#todo_priority_options` appends it for that line, so a task
      # somebody else's tool marked `(F)` shows `F` rather than
      # `(none)` -- which would be a control lying about the text right
      # next to it, and one click from overwriting it.
      #
      # `""` is "no priority", stored as the empty string rather than as
      # a nil in the array because `Raygui.dropdown_box` indexes a flat
      # list and the index has to mean the same thing in both halves of
      # the pair.
      TODO_PRIORITY_OPTIONS = ["", "A", "B", "C", "D"]
      # The same list as raygui wants it: `GuiDropdownBox` takes one
      # `;`-separated string plus an index into it, not an array
      # (`GuiTextSplit(text, ';', ...)`, which `#draw_wrap_dropdown`
      # checked against raygui.h rather than assuming).
      #
      # **Derived from the array rather than written out beside it**,
      # which is where this departs from `Settings::WRAP_AT_LABELS` --
      # and the departure is the point rather than a shortcut.
      # `wrap_at`'s two lists have to be written twice because its labels
      # are prose ("80 columns") that its values ("80") do not contain,
      # so `settings_spec.cr` guards them; a mismatch there shows up as
      # the dropdown quietly setting the wrong value. A priority's label
      # *is* its value, so deriving makes the drift unrepresentable
      # instead of merely detected -- which is worth more than a spec,
      # and is what `#todo_tag_labels` does for the two open sets for
      # exactly the same reason.
      TODO_PRIORITY_LABELS =
        TODO_PRIORITY_OPTIONS.map { |v| v.empty? ? TODO_NONE_LABEL : v }.join(';')

      # How many existing tags a `+project`/`@context` dropdown will
      # offer, before `(none)`.
      #
      # **A cap, because an open dropdown has to fit above the footer**,
      # and this is #164's constraint arriving one column over. The
      # arithmetic, at burl's default 800x450 with the demo fixture:
      # `CONTEXT` is the lowest row, its control sits at y=312, an open
      # `GuiDropdownBox` is `(items + 1)` rows tall below its own top at
      # `TODO_CONTROL_H + TODO_DROPDOWN_SPACING` = 20px each, and the
      # content area ends at 430. So `(items + 1) * 20 <= 118`, i.e. four
      # entries, i.e. three tags plus `(none)` -- which is what
      # `todo-context-dropdown-open` photographs.
      #
      # `#todo_tag_limit` recomputes that from the live geometry rather
      # than trusting this number, because `#context_todo_top` moves with
      # the lists above it -- a note with three backlinks pushes every
      # row of this section down. This constant is the ceiling the
      # computed limit is clamped to, so the list is never longer than a
      # thing worth scrolling with the mouse either.
      TODO_TAG_OPTIONS_MAX = 5

      # --- the date picker's chrome (#177 is a model; every pixel here
      # --- is this file's)
      #
      # `RaylibWidgets::DatePicker` answers questions -- which cells the
      # grid has, which are spill, where the cursor is -- and draws
      # nothing, polls nothing, and does not know what a month is called.
      # So the cell geometry, the colours, the month names, the weekday
      # letters and the key/click bindings are all here.
      #
      # Sized to open *inside* the CONTEXT column: 7 * 22 = 154 fits the
      # 158px the column has between its padding, which is what keeps
      # every pixel of it inside the `context` region `app_manifest.cr`
      # already declares (`#174` made both floating panels declare their
      # own; this one needs no new region because it never leaves the
      # column). See `#todo_calendar_bounds` for the vertical budget.
      TODO_CAL_CELL_W    = 22
      TODO_CAL_CELL_H    = 16
      TODO_CAL_HEADER_H  = 18
      TODO_CAL_WEEKDAY_H = 14
      TODO_CAL_FOOTER_H  = 18
      TODO_CAL_FONT_SIZE = 11
      TODO_CAL_NAV_W     = 18

      TODO_CAL_BG       = Raylib::RAYWHITE
      TODO_CAL_BORDER   = Raylib::LIGHTGRAY
      TODO_CAL_TEXT     = Raylib::DARKGRAY
      TODO_CAL_SPILL    = Raylib::GRAY
      TODO_CAL_SELECTED = Raylib::DARKGRAY
      TODO_CAL_ON_TEXT  = Raylib::RAYWHITE
      TODO_CAL_FOCUS    = Raylib::LIGHTGRAY
      # The ring every calendar draws around today, which here is a bar
      # under it -- a ring is `draw_rectangle_lines` and that primitive
      # is not available to a golden (see `TODO_CONTROL_BG`).
      TODO_CAL_TODAY = Raylib::MAROON

      # Three letters is what fits a 22px cell; the *order* comes from
      # `DatePicker#weekday_order` rather than from this list, so the
      # header cannot drift out of step with the grid underneath it (the
      # widget's own comment asks for exactly that).
      TODO_WEEKDAY_LETTERS = {
        RaylibWidgets::DayOfWeek::Monday    => "M",
        RaylibWidgets::DayOfWeek::Tuesday   => "T",
        RaylibWidgets::DayOfWeek::Wednesday => "W",
        RaylibWidgets::DayOfWeek::Thursday  => "T",
        RaylibWidgets::DayOfWeek::Friday    => "F",
        RaylibWidgets::DayOfWeek::Saturday  => "S",
        RaylibWidgets::DayOfWeek::Sunday    => "S",
      }

      TODO_MONTH_NAMES = ["Jan", "Feb", "Mar", "Apr", "May", "Jun",
                          "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

      # `TODAY_OVERRIDE` (`BURL_UI_TODAY`) lives in `app_todotxt.cr`.
      # #176 and #178 each introduced it, independently and identically,
      # in the same wave -- one to stamp a completion date, one to open
      # the picker on today. `class App` is reopened across files, so two
      # definitions is a compile error rather than a silent second copy,
      # which is the good failure. See it there for why it is unvalidated.

      # What the caller considers today. `DatePicker` never asks -- it
      # has no time zone and says so -- so this is the one place burl
      # decides, and it decides *locally*: "due today" is a fact about
      # the calendar on the wall in front of the user, not about UTC.
      def self.today : RaylibWidgets::CalendarDate
        if pinned = TODAY_OVERRIDE.try { |s| RaylibWidgets::CalendarDate.parse?(s) }
          return pinned
        end
        now = Time.local
        RaylibWidgets::CalendarDate.new(now.year, now.month, now.day)
      end

      # --- state ---------------------------------------------------------
      #
      # Declared here with defaults rather than in `app.cr`'s
      # `initialize`, which is what `app_reflow.cr`'s button rows already
      # do: Crystal rejects *indirect* initialization, and a plain
      # default is not that.

      @todo_priority_dropdown_open = false
      @todo_project_dropdown_open = false
      @todo_context_dropdown_open = false

      # The open date picker, or nil for closed. Holding the widget
      # rather than a bare "open" flag is the point of #177 being a
      # model: paging to August to check something and back again is
      # state that has to live somewhere across frames, and it is
      # explicitly *not* a change to the due date.
      @todo_due_picker : RaylibWidgets::DatePicker? = nil
      # Which buffer row whatever is currently open was opened against.
      # The caret can move while it is open -- a scripted step, a click
      # in the body, an external reload -- and a calendar still showing
      # the previous task's date would be one click from writing it onto
      # this one. Nil when nothing has ever been opened; see
      # `#sync_todo_row!` for why it is recorded on open rather than
      # tracked every frame.
      @todo_picker_row : Int32? = nil

      @todo_month_prev = RaylibWidgets::Button.new("<", "todo-due-month-prev",
        width: TODO_CAL_NAV_W, height: TODO_CAL_HEADER_H - 4)
      @todo_month_next = RaylibWidgets::Button.new(">", "todo-due-month-next",
        width: TODO_CAL_NAV_W, height: TODO_CAL_HEADER_H - 4)
      @todo_due_today = RaylibWidgets::Button.new("Today", "todo-due-today",
        width: 40, height: TODO_CAL_FOOTER_H - 4)
      @todo_due_none = RaylibWidgets::Button.new(TODO_NONE_LABEL, "todo-due-clear",
        width: 46, height: TODO_CAL_FOOTER_H - 4)

      # Every `+project` and `@context` in the note being edited, in
      # first-appearance order.
      #
      # Memoised on the buffer's own line objects (`BodyMemo`, #114): a
      # per-frame `Todotxt.parse` of the whole note would re-scan every
      # task on every frame of a note whose tasks had not changed, and
      # this is read twice a frame (the draw and the hit test).
      @todo_tag_pool_memo = RaylibWidgets::BodyMemo({Array(String), Array(String)}, Nil).new

      # --- what the section is looking at ---------------------------------

      # Drawn for a todo.txt note being edited, and absent otherwise --
      # the way this column already degrades when it has nothing to say.
      # See the class comment for why the mode gate is the whole
      # per-line decision rather than a detail of it.
      def todo_section_visible? : Bool
        editing_body? && @body_format == "todotxt"
      end

      # The buffer row this section drives, or nil for "no line".
      #
      # **The one seam a reading-view selection would arrive at.** Today
      # it is the caret and only the caret, and the section is mode-gated
      # so that "the caret" always means a caret the user can see. If
      # #176 (or anything after it) gives the reading view a selected
      # task, this method grows a second arm -- `@structured_selected_row`
      # when not editing -- and `#todo_section_visible?` loses its
      # `editing_body?`. Nothing else in this file has to change, which
      # is the property it was factored for: every other method asks
      # *this* which row, and none of them asks the editor.
      def todo_selected_row : Int32?
        return nil unless todo_section_visible?
        row = @body_editor.cursor.row
        return nil unless 0 <= row < @body_editor.line_count
        row
      end

      # The parsed task this section drives, or nil when the caret is on
      # a blank line.
      #
      # A blank line is deliberately *not* an empty task: `Todotxt.parse`
      # drops blank lines for the reading view because a row of nothing
      # is noise, and a control that offered to put `(A)` on an empty
      # line would be offering to create a task out of a keystroke's
      # worth of whitespace.
      def todo_line : Todotxt::TodoLine?
        return nil unless row = todo_selected_row
        source = @body_editor.line(row)
        return nil if source.blank?
        Todotxt.parse_line(source)
      end

      # --- geometry ------------------------------------------------------
      #
      # Pure functions of the list sizes above them, like every other
      # section in this column and for the reason `app_attachments.cr`'s
      # geometry note gives: `#run_script` replays `click:x:y` before the
      # first frame is drawn, so a rectangle a *draw* wrote down is a
      # rectangle a scripted click has nothing to resolve against.

      # The same slot `#context_reflow_top` and `#context_extension_top`
      # name, computed rather than borrowed. Sharing the expression
      # instead of the method keeps the three features independent: no
      # two of them can be visible at once (markdown / code / todotxt),
      # so they cannot collide, and none has to know the others exist to
      # stay correct.
      def context_todo_top : Int32
        context_links_out_top + context_section_height(links_out_rows.size)
      end

      # Its label and four control rows. No trailing gap: nothing follows
      # it.
      #
      # **Measured before it was committed to, as #164 and #166 were, and
      # then measured again against the running binary at four window
      # sizes rather than only in arithmetic.** At burl's default 800x450
      # the content area is 430px (`content_h`); the demo's todo.txt note
      # -- no backlinks, two attachments, one link out -- puts this
      # section's top at 222 and its bottom at 332, with 98px to spare.
      # The open-dropdown budget is accounted for separately, at
      # `TODO_TAG_OPTIONS_MAX` and `#todo_tag_limit`.
      #
      # **What gives, and it is worth stating plainly: at the 500x300
      # minimum window this section is not drawn.** 110px of section
      # wants more than the 280 that window has below its top, so
      # `#draw_todo_section`'s `content_h` guard drops it -- the same
      # degradation every other section in this column already has, and
      # the reason nothing else had hit it is that this section is a
      # third taller than REFLOW's and EXTENSION's 66. The threshold for
      # that note, watched live: drawn at 800x360, gone at 800x330, so it
      # wants `@window_h >= 352`. A note with more backlinks wants more,
      # and one with none wants 330.
      #
      # That is the honest trade against the alternatives, which were to
      # drop one of the four controls or to stack each label above its
      # control at eight rows. Neither beats "a 300px-tall window does
      # not have room for a form".
      def context_todo_height : Int32
        ROW_HEIGHT * TODO_ROWS
      end

      # A row's label as it is actually drawn: `PROJECT`, or
      # `PROJECT 1/3` on a line carrying three of them (ticket #182).
      #
      # ## The control names one of them and used to look like it named
      # ## all of them
      #
      # `PROJECT [ +family ▾ ]` reads `projects.first?`, and a task
      # carrying `Call Mom @phone @home +family +urgent` renders all four
      # tokens in the body, filters under all four chips in the
      # aggregate, and comes back from `burl_task_list` with all four.
      # The section showed two of them with nothing on screen saying so,
      # which is a reader concluding the task has one project.
      #
      # **This is not a data-loss bug and the fix is not to the setter.**
      # `#with_project` replaces the first token in place and leaves the
      # rest alone deliberately -- #178 argued that at length and it
      # still holds: the edit is the same size as the gesture, and a
      # setter that dropped a line's second project would be losing text
      # the user can see. What was wrong was the *honesty* of the
      # control, so what changes is what the row says about its own
      # scope.
      #
      # ## `1/3`, and why it is on the label rather than in the control
      #
      # `1/3` rather than `+2` because it says the whole fact in three
      # characters: this control names the **first** of three, which is
      # exactly what `#with_project` does. `+2` says how many are hidden
      # and leaves which one is shown to be inferred, and its `+` is the
      # project sigil, one column away from a list of `+family` entries.
      #
      # It goes on the label because the control column cannot carry it.
      # The other three controls are `Raygui.dropdown_box`, which draws
      # the option string it is handed and nothing else -- a count added
      # there would be added to an *option*, i.e. to a tag that a click
      # then writes into the file. The label column, by contrast, is
      # already measured rather than declared (`#todo_label_w`), so it
      # can grow by three characters and the control follows; and
      # `#todo_label_w`'s clamp already refuses to shrink a control below
      # `TODO_MIN_CONTROL_W`, so the widening cannot squeeze the control
      # off the column. #178's 98px of spare room was vertical and this
      # spends none of it: no new row, no taller section, and no change
      # to what an open dropdown reaches.
      #
      # **Display only, and therefore no entry in `App#build_actions`.**
      # Every control in this section resolves a name (ADR-0018) because
      # every control here can *write*; this writes nothing and is a
      # function of the line under the caret, so there is no verb for a
      # scenario to call and nothing for one to call it on.
      def todo_row_label(row : Int32) : String
        label = TODO_ROW_LABELS[row]? || ""
        count = todo_row_tag_count(row)
        return label if count < 2
        "#{label}#{TODO_LABEL_SCOPE_GAP}1/#{count}"
      end

      # How many tags of this row's kind the caret's line carries. Zero
      # for the rows that are not about a tag, and for a line-less
      # section -- `#todo_line` is nil on a blank line, and a qualifier
      # on a row reading `(none)` would be counting a task that is not
      # there.
      private def todo_row_tag_count(row : Int32) : Int32
        return 0 unless todo = todo_line
        case row
        when TODO_ROW_PROJECT then todo.projects.size
        when TODO_ROW_CONTEXT then todo.contexts.size
        else                       0
        end
      end

      # The label column's width, *measured* rather than declared.
      #
      # `PRIORITY` is the longest of the four and the UI font is
      # proportional (`DejaVuSans.ttf`), so a hardcoded number here is a
      # guess that gets found out by a truncated label in a golden. The
      # measurement is cached by `App#measure_text` and the size is fixed
      # chrome, so this is stable frame to frame.
      #
      # Measured over `#todo_row_label` rather than over the constant
      # since #182, because what the column has to hold is what the
      # column draws: `PROJECT 1/3` is wider than `PRIORITY` and a
      # measurement taken from the bare labels would have truncated the
      # qualifier away on the very lines it exists for. It is still
      # stable frame to frame -- the qualifier is a function of the
      # caret's line, so it changes when the caret moves and not
      # otherwise.
      #
      # It gives way before the control does on a narrow window: a
      # dropdown too small to show `2026-09-01` is useless in a way a
      # clipped `PRIORIT` is not.
      def todo_label_w : Int32
        inner = {@window_w - CONTEXT_PAD - (@context_pane_x + CONTEXT_PAD), 1}.max
        wanted = (0...TODO_ROWS).max_of do |row|
          measure_text(todo_row_label(row), TODO_FONT_SIZE)
        end
        {wanted + TODO_LABEL_GAP, {inner - TODO_MIN_CONTROL_W, 0}.max}.min
      end

      # Where one row's control sits. The one computation the draw and
      # the hit test share, so the rectangle a click resolves against and
      # the rectangle the glyphs went into cannot be two different
      # rectangles.
      def todo_control_bounds(row : Int32) : Raylib::Rectangle
        x = @context_pane_x + CONTEXT_PAD + todo_label_w
        w = {@window_w - CONTEXT_PAD - x, 1}.max
        y = context_todo_top + row * ROW_HEIGHT + (ROW_HEIGHT - TODO_CONTROL_H) // 2
        Raylib::Rectangle.new(x: x.to_f32, y: y.to_f32,
          width: w.to_f32, height: TODO_CONTROL_H.to_f32)
      end

      # How far an *open* dropdown on `row` reaches. Written once rather
      # than at each of the three, for the reason `#dropdown_bottom` next
      # door gives: two copies that drift is a rule quietly asserting a
      # dropdown is somewhere it is not.
      private def todo_dropdown_bottom(row : Int32, items : Int32) : Int32
        todo_control_bounds(row).y.to_i +
          (items + 1) * (TODO_CONTROL_H + TODO_DROPDOWN_SPACING)
      end

      # `{x, y, w, h}` of the open date picker.
      #
      # Anchored under the DUE row, and **pulled up rather than clipped**
      # when there is not room below it: a calendar half over the footer
      # is unusable, and one that overlays its own trigger row is merely
      # unusual. Never negative, so a window too short for it at all
      # shows it from the top of the column rather than off it.
      #
      # The clamp reserves a pixel at each end for the border, which is
      # drawn one pixel outside these bounds. Without that the bottom
      # rule lands on `content_h` exactly -- the footer's first row --
      # and this section would be doing the thing #164 moved the theme
      # row to avoid. Measured at 800x450 with the demo's todo.txt note:
      # the calendar is 146px, the DUE row's bottom is 288, and the
      # clamp puts it at 283 so its border ends at 429.
      def todo_calendar_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = TODO_CAL_CELL_W * RaylibWidgets::DatePicker::DAYS_PER_WEEK
        h = TODO_CAL_HEADER_H + TODO_CAL_WEEKDAY_H +
            TODO_CAL_CELL_H * RaylibWidgets::DatePicker::WEEKS_ON_GRID +
            TODO_CAL_FOOTER_H
        x = @context_pane_x + CONTEXT_PAD
        below = context_todo_top + (TODO_ROW_DUE + 1) * ROW_HEIGHT
        y = {below, {content_h - h - 1, 1}.max}.min
        {x, y, w, h}
      end

      # How many existing tags the two tag dropdowns offer. See
      # `TODO_TAG_OPTIONS_MAX` for the arithmetic; this is that
      # arithmetic run against the live geometry, because
      # `#context_todo_top` moves with the lists above this section.
      #
      # A list this cap truncates is not a dead end: the way to reach a
      # tag that is not offered is the way to reach one that does not
      # exist yet -- type it into the task. See `#todo_project_options`.
      private def todo_tag_limit : Int32
        room = content_h - todo_control_bounds(TODO_ROW_CONTEXT).y.to_i
        fits = room // (TODO_CONTROL_H + TODO_DROPDOWN_SPACING) - 2
        fits.clamp(0, TODO_TAG_OPTIONS_MAX)
      end

      # The band this section's controls occupy, including whatever is
      # currently open below them, for the one caller that has to know
      # before the click is routed anywhere -- `#update_edit_body`'s
      # click-away arm (app_body.cr). Without it a real mouse press on
      # any of these controls would flush the body and leave `EditBody`
      # *first*, taking the section's subject away and its geometry with
      # it, so the press would land on a section that no longer existed.
      #
      # HANDOFF records that this bug is invisible to the scripted
      # harness, and it is invisible for a structural reason: a scripted
      # `click:x:y` calls `#handle_click` directly with the mode still
      # `EditBody`. It is #158's and #160's bug, and it is worse here --
      # this section is mode-gated where EXTENSION is not, and its raygui
      # dropdowns act on the *draw*, which never happens if the mode
      # changed during the update that preceded it.
      #
      # A pure geometry predicate, deliberately not a second dispatch.
      def in_todo_controls?(px : Int32, py : Int32) : Bool
        return false unless todo_section_visible?
        # `@panes.context.contains_x?`, not `@context_pane_x` directly
        # (#217) -- same shape as `app_code.cr`'s `#in_extension_controls?`.
        # The y band stays hand-rolled: `#todo_active_bottom` grows past
        # the section's own bottom while a dropdown is open, which a
        # single `Rect#contains_y?` cannot express.
        return false unless @panes.context.contains_x?(px)
        top = context_todo_top + ROW_HEIGHT
        py >= top && py < {todo_active_bottom, content_h}.min
      end

      # The section's bottom, plus whatever is open past it.
      private def todo_active_bottom : Int32
        bottom = context_todo_top + context_todo_height
        if @todo_priority_dropdown_open
          bottom = {bottom, todo_dropdown_bottom(TODO_ROW_PRIORITY,
            todo_priority_options.size)}.max
        end
        if @todo_project_dropdown_open
          bottom = {bottom, todo_dropdown_bottom(TODO_ROW_PROJECT,
            todo_project_options.size)}.max
        end
        if @todo_context_dropdown_open
          bottom = {bottom, todo_dropdown_bottom(TODO_ROW_CONTEXT,
            todo_context_options.size)}.max
        end
        if @todo_due_picker
          _, cy, _, ch = todo_calendar_bounds
          bottom = {bottom, cy + ch}.max
        end
        bottom
      end

      # --- the three dropdowns' options ------------------------------------
      #
      # `Settings#wrap_at`'s shape, four parts each: the value (here a
      # token on the line rather than a property on a record, which is
      # the whole of what makes this section per-line), an options array,
      # a `;`-separated labels string for `Raygui.dropdown_box`, and an
      # `#..._index` into the array.
      #
      # The one thing that could not be copied whole is that `wrap_at`'s
      # array is a *constant*: `+project` and `@context` are open sets,
      # so their options are read off the note. Priority keeps the
      # constant and extends it only for a line that needs it.

      # `["", "A", ...]`, plus this line's own priority if it is not one
      # burl offers. See `TODO_PRIORITY_OPTIONS`.
      def todo_priority_options : Array(String)
        current = todo_line.try(&.priority)
        return TODO_PRIORITY_OPTIONS unless current
        value = current.to_s
        return TODO_PRIORITY_OPTIONS if TODO_PRIORITY_OPTIONS.includes?(value)
        TODO_PRIORITY_OPTIONS + [value]
      end

      # The constant's labels, plus the off-list entry when this line has
      # one. Same derivation as `TODO_PRIORITY_LABELS`, extended -- so
      # the appended entry cannot land in a different slot from the
      # appended option.
      def todo_priority_labels : String
        options = todo_priority_options
        return TODO_PRIORITY_LABELS if options.size == TODO_PRIORITY_OPTIONS.size
        "#{TODO_PRIORITY_LABELS};#{options.last}"
      end

      def todo_priority_index : Int32
        current = todo_line.try(&.priority).try(&.to_s) || ""
        todo_priority_options.index(current) || 0
      end

      # The `+project` options: `(none)`, then the projects that already
      # exist **in this note**, capped.
      #
      # ## Scope: this note, and saying so is the point
      #
      # The ticket names two scopes and asks for the choice to be
      # explicit. Every tag in the whole `.burl` is the more useful
      # answer and it needs #179's cross-note task reader, which does not
      # exist; the tags in this note is the small one and it is what this
      # ships with. It is also not merely the affordable answer -- a
      # todo.txt note *is* the list, and the tags a task wants are
      # overwhelmingly the tags its neighbours already carry. When #179
      # lands, this method is the single place the query changes.
      #
      # ## Adding a tag that does not exist
      #
      # There is deliberately no `+ new...` entry, and that is not a gap
      # left for later. This section is only ever drawn over an *open
      # editor* on a plain-text format whose tags are literally words in
      # the sentence: the way to add `+garden` is to type ` +garden`,
      # which is one gesture, needs no modal, and is the same gesture
      # every other todo.txt tool in the world uses. A dropdown that
      # sprouted a text field would be a second, worse text editor an
      # inch from the real one. What the dropdown is *for* is applying a
      # tag that already exists without retyping it -- and that is also
      # why a tag past the cap is not lost: it is a word, and words can
      # be typed.
      def todo_project_options : Array(String)
        todo_tag_options(todo_tag_pool[0], todo_line.try(&.projects.first?))
      end

      def todo_project_labels : String
        todo_tag_labels(todo_project_options, '+')
      end

      def todo_project_index : Int32
        current = todo_line.try(&.projects.first?) || ""
        todo_project_options.index(current) || 0
      end

      # `@context`, on exactly the terms above.
      def todo_context_options : Array(String)
        todo_tag_options(todo_tag_pool[1], todo_line.try(&.contexts.first?))
      end

      def todo_context_labels : String
        todo_tag_labels(todo_context_options, '@')
      end

      def todo_context_index : Int32
        current = todo_line.try(&.contexts.first?) || ""
        todo_context_options.index(current) || 0
      end

      # `(none)`, the pool truncated to what fits, and -- always -- the
      # tag this line actually carries.
      #
      # **That last clause is the fix for a bug the cap introduced, found
      # by resizing the real window rather than by reading this
      # method.** At 800x360 `#todo_tag_limit` computes to zero, and
      # without this the `PROJECT` row read `(none)` on a line that
      # visibly said `+family` one pane to the left -- a control lying
      # about the text beside it, and one click from overwriting it. It
      # is the same allowance `#todo_priority_options` makes for an
      # off-list priority, for the same reason, and it can exceed the cap
      # by exactly one entry.
      #
      # Which means a very short window can produce a list that overhangs
      # the footer, and that is the trade taken deliberately: an
      # overhanging popup is a cosmetic fault in something transient,
      # while a wrong readout is a data hazard that persists in the file.
      # #164's budget wins where the two do not conflict and loses where
      # they do.
      private def todo_tag_options(pool : Array(String),
                                   current : String?) : Array(String)
        offered = pool.first(todo_tag_limit)
        if current && !offered.includes?(current)
          offered = offered.dup
          offered << current
        end
        [""] + offered
      end

      # The sigil goes on the *label*, not on the option: the option is
      # the tag as `TodoLine` stores it (`family`, not `+family`), which
      # is what the setters take, and putting a `+` in the stored value
      # would mean stripping it again at every write.
      private def todo_tag_labels(options : Array(String), sigil : Char) : String
        options.map { |tag| tag.empty? ? TODO_NONE_LABEL : "#{sigil}#{tag}" }.join(';')
      end

      # Every project and every context in the note being edited, each in
      # first-appearance order and deduplicated.
      #
      # One pass producing both, because they come from the same scan and
      # two memos over the same buffer would be twice the work for the
      # same answer.
      private def todo_tag_pool : Tuple(Array(String), Array(String))
        @todo_tag_pool_memo.get(@body_editor, nil) do |lines|
          projects = [] of String
          contexts = [] of String
          lines.each do |source|
            next if source.blank?
            # `BodyDisplay.strip` for the same reason `#todotxt_lines`
            # calls it: a `[[Text::id]]` link's id half is not part of
            # the sentence the user sees, and a tag inside one is not a
            # tag anybody typed.
            todo = Todotxt.parse_line(BodyDisplay.strip(source))
            todo.projects.each { |t| projects << t unless projects.includes?(t) }
            todo.contexts.each { |t| contexts << t unless contexts.includes?(t) }
          end
          {projects, contexts}
        end
      end

      # --- drawing -------------------------------------------------------

      # Whether this section reaches the framebuffer at all: visible, and
      # with room above the footer for its five rows.
      #
      # One predicate rather than the same expression in `#draw` and in
      # the manifest, which is `app_manifest.cr`'s own rule -- a region
      # declared without being drawn into (or the reverse) is the
      # "manifest disagrees with the pixels" case that whole file exists
      # to prevent, and #182 gave the manifest something to say about
      # this section for the first time.
      def todo_section_drawn? : Bool
        todo_section_visible? &&
          context_todo_top + context_todo_height <= content_h
      end

      def draw_todo_section(x : Int32) : Nil
        top = context_todo_top
        # Same `content_h` bound every other section in this column
        # keeps, asked before anything is drawn: a section whose label
        # would land on the footer is not drawn at all rather than drawn
        # half over it. That is also what keeps this column's ink inside
        # the `context` region `app_manifest.cr` declares -- ink outside
        # a declared region fails every render scenario at once.
        return unless todo_section_drawn?
        place_todo_controls!
        draw_context_row(x, top, TODO_LABEL, CONTEXT_SECTION, CONTEXT_SECTION_FONT_SIZE)
        live = !todo_line.nil?
        (0...TODO_ROWS).each do |row|
          next if row == TODO_ROW_LABEL
          draw_todo_label(row, live)
        end
        # `GuiLock` while anything is open, which is raygui's own answer
        # to an immediate-mode control hit-testing itself against the
        # very press that is picking an item out of the list overhanging
        # it -- one click choosing a `@context` *and* opening the
        # `PROJECT` box under it. `GuiDropdownBox` alone reads
        # `(editMode || !guiLocked)` (raygui.h:2340), so the list that is
        # already open still responds, which is what makes this work
        # rather than freeze. `#draw_settings_panel` states the same rule
        # at length; the calendar joins the condition here because it is
        # burl's own drawing sitting on top of two raygui boxes that
        # would otherwise still be listening.
        #
        # Held in a local rather than re-read at the unlock, for the bug
        # that comment records: the read-back below flips the flag on the
        # frame a list is dismissed, so re-reading the ivar would skip
        # the unlock on exactly that frame and leave raygui locked for
        # the rest of the session.
        locked = todo_popup_open?
        Raygui.lock if locked
        # DUE first, then the three dropdowns in **reverse row order**,
        # and that reversal is the whole of the z-order: raygui draws in
        # call order, an open list overhangs every row below its own, so
        # a list must be drawn after everything it can cover. PRIORITY
        # (row 1) overhangs all three rows under it, PROJECT (row 3)
        # overhangs CONTEXT (row 4), and CONTEXT overhangs nothing.
        #
        # Found by driving the real binary with xdotool rather than by
        # reading this method: the scripted scenarios photograph the
        # CONTEXT list, which is the one row order happened to get right,
        # and an open PRIORITY list came out with `+family` and `@phone`
        # painted across its middle two entries.
        draw_todo_due_control(live)
        draw_todo_context_dropdown(live)
        draw_todo_project_dropdown(live)
        draw_todo_priority_dropdown(live)
        # Last of all: it overhangs everything above, and it is not a
        # raygui control, so nothing after it could cover it anyway.
        draw_todo_calendar
        Raygui.unlock if locked
      end

      # Truncated with `Footer.truncate` and this column's own
      # `#measure_text`, not a copy of it -- the call `#draw_context_row`
      # already makes, for the same reason: the UI font is proportional.
      private def draw_todo_label(row : Int32, live : Bool) : Nil
        bounds = todo_control_bounds(row)
        drawn = Footer.truncate(todo_row_label(row), todo_label_w - TODO_LABEL_GAP) do |s|
          measure_text(s, TODO_FONT_SIZE)
        end
        draw_text(drawn, @context_pane_x + CONTEXT_PAD,
          bounds.y.to_i + (TODO_CONTROL_H - TODO_FONT_SIZE) // 2,
          TODO_FONT_SIZE, live ? CONTEXT_SECTION : TODO_DISABLED)
      end

      # `Raygui.dropdown_box` takes one `;`-separated string of options
      # and an index into it, and does not remember whether it is open:
      # `edit_mode` goes *in* every frame and a click asks the caller to
      # flip it by returning non-zero. `#draw_wrap_dropdown`
      # (app_settings.cr) is the call site all three of these copy, and
      # its comment is the long version.
      #
      # Two things differ from that one, and both are this section being
      # per-line rather than per-note:
      #
      #   - The labels are built per frame, so they are held in a local
      #     before `#to_unsafe` -- a pointer into a string nothing
      #     references is a pointer the collector is entitled to reclaim.
      #   - `#set_todo_priority_index!` is a no-op on the index the line
      #     already has, which is load-bearing rather than an
      #     optimisation: the read-back runs every frame, and a setter
      #     that rewrote the buffer unconditionally would retype the
      #     user's task sixty times a second.
      #
      # `Raygui.disable`/`#enable` around a line-less section, so the
      # controls are visibly inert rather than merely doing nothing --
      # see the class comment for why the section is drawn at all with
      # no task under the caret.
      private def draw_todo_priority_dropdown(live : Bool) : Nil
        labels = todo_priority_labels
        active = todo_priority_index
        Raygui.disable unless live
        clicked = Raygui.dropdown_box(todo_control_bounds(TODO_ROW_PRIORITY),
          labels.to_unsafe.as(Pointer(LibC::Char)),
          pointerof(active), @todo_priority_dropdown_open)
        Raygui.enable unless live
        return unless live
        set_todo_priority_index!(active)
        unless clicked.zero?
          @todo_priority_dropdown_open = !@todo_priority_dropdown_open
          note_todo_popup_row!
        end
      end

      private def draw_todo_project_dropdown(live : Bool) : Nil
        labels = todo_project_labels
        active = todo_project_index
        Raygui.disable unless live
        clicked = Raygui.dropdown_box(todo_control_bounds(TODO_ROW_PROJECT),
          labels.to_unsafe.as(Pointer(LibC::Char)),
          pointerof(active), @todo_project_dropdown_open)
        Raygui.enable unless live
        return unless live
        set_todo_project_index!(active)
        unless clicked.zero?
          @todo_project_dropdown_open = !@todo_project_dropdown_open
          note_todo_popup_row!
        end
      end

      private def draw_todo_context_dropdown(live : Bool) : Nil
        labels = todo_context_labels
        active = todo_context_index
        Raygui.disable unless live
        clicked = Raygui.dropdown_box(todo_control_bounds(TODO_ROW_CONTEXT),
          labels.to_unsafe.as(Pointer(LibC::Char)),
          pointerof(active), @todo_context_dropdown_open)
        Raygui.enable unless live
        return unless live
        set_todo_context_index!(active)
        unless clicked.zero?
          @todo_context_dropdown_open = !@todo_context_dropdown_open
          note_todo_popup_row!
        end
      end

      # DUE is drawn by this file rather than handed to raygui, and it is
      # the one control of the four that is not a dropdown.
      #
      # Two reasons, and the first is the ticket's own picture: the row
      # reads `DUE [ 2026-09-01 ]`, a value, not a list -- there is no
      # finite set of dates to enumerate. The second is that its value is
      # a `String?` that is not required to be a date (`due:tomorrow` is
      # a real token in real files), so what it displays is whatever the
      # file says, while what the *calendar* can express is a subset of
      # that. A control that showed `(none)` for `due:tomorrow` would be
      # lying about the text one pane to the left.
      private def draw_todo_due_control(live : Bool) : Nil
        bounds = todo_control_bounds(TODO_ROW_DUE)
        Raylib.draw_rectangle(bounds.x.to_i, bounds.y.to_i,
          bounds.width.to_i, bounds.height.to_i, TODO_CONTROL_BG)
        value = todo_line.try(&.due) || TODO_NONE_LABEL
        drawn = Footer.truncate(value, bounds.width.to_i - TODO_LABEL_GAP) do |s|
          measure_text(s, TODO_FONT_SIZE)
        end
        draw_text(drawn, bounds.x.to_i + 4,
          bounds.y.to_i + (TODO_CONTROL_H - TODO_FONT_SIZE) // 2,
          TODO_FONT_SIZE, live ? TODO_CONTROL_TEXT : TODO_DISABLED)
      end

      # --- drawing: the calendar ------------------------------------------

      private def draw_todo_calendar : Nil
        return unless picker = @todo_due_picker
        x, y, w, h = todo_calendar_bounds
        # A border made of two filled rectangles rather than
        # `draw_rectangle_lines` -- see `TODO_CONTROL_BG`.
        Raylib.draw_rectangle(x - 1, y - 1, w + 2, h + 2, TODO_CAL_BORDER)
        Raylib.draw_rectangle(x, y, w, h, TODO_CAL_BG)
        draw_todo_calendar_header(picker, x, y, w)
        draw_todo_calendar_weekdays(picker, x, y + TODO_CAL_HEADER_H)
        draw_todo_calendar_grid(picker, x, y + TODO_CAL_HEADER_H + TODO_CAL_WEEKDAY_H)
        draw_todo_calendar_footer
      end

      # `Sep 2026`, with the two month steppers either side of it.
      # `DatePicker` deliberately does not know that a month has a name,
      # so `TODO_MONTH_NAMES` is this file's, and it is abbreviated
      # because `September` does not fit between two nav buttons in a
      # 154px calendar.
      private def draw_todo_calendar_header(picker : RaylibWidgets::DatePicker,
                                            x : Int32, y : Int32, w : Int32) : Nil
        draw_todo_button(@todo_month_prev)
        draw_todo_button(@todo_month_next)
        title = "#{TODO_MONTH_NAMES[picker.month - 1]} #{picker.year}"
        title_w = measure_text(title, TODO_CAL_FONT_SIZE)
        draw_text(title, x + (w - title_w) // 2,
          y + (TODO_CAL_HEADER_H - TODO_CAL_FONT_SIZE) // 2,
          TODO_CAL_FONT_SIZE, TODO_CAL_TEXT)
      end

      # Labelled from `#weekday_order`, never from a list of seven
      # strings written in column order -- the widget asks for exactly
      # that, so that a header and the grid under it cannot drift apart.
      private def draw_todo_calendar_weekdays(picker : RaylibWidgets::DatePicker,
                                              x : Int32, y : Int32) : Nil
        picker.weekday_order.each_with_index do |day, column|
          letter = TODO_WEEKDAY_LETTERS[day]
          letter_w = measure_text(letter, TODO_CAL_FONT_SIZE)
          draw_text(letter,
            x + column * TODO_CAL_CELL_W + (TODO_CAL_CELL_W - letter_w) // 2,
            y + (TODO_CAL_WEEKDAY_H - TODO_CAL_FONT_SIZE) // 2,
            TODO_CAL_FONT_SIZE, TODO_CAL_SPILL)
        end
      end

      private def draw_todo_calendar_grid(picker : RaylibWidgets::DatePicker,
                                          x : Int32, y : Int32) : Nil
        picker.weeks.each_with_index do |week, row|
          week.each_with_index do |cell, column|
            cx = x + column * TODO_CAL_CELL_W
            cy = y + row * TODO_CAL_CELL_H
            if cell.selected?
              Raylib.draw_rectangle(cx, cy, TODO_CAL_CELL_W, TODO_CAL_CELL_H,
                TODO_CAL_SELECTED)
            elsif cell.focused?
              Raylib.draw_rectangle(cx, cy, TODO_CAL_CELL_W, TODO_CAL_CELL_H,
                TODO_CAL_FOCUS)
            end
            # Today's marker is a bar under the number rather than a ring
            # around it, because a ring is `draw_rectangle_lines`.
            if cell.today?
              Raylib.draw_rectangle(cx + 3, cy + TODO_CAL_CELL_H - 3,
                TODO_CAL_CELL_W - 6, 2, TODO_CAL_TODAY)
            end
            label = cell.date.day.to_s
            label_w = measure_text(label, TODO_CAL_FONT_SIZE)
            # Spill is dimmed, not blanked: it is a real date and a click
            # on it pages to its month, which is behaviour people already
            # expect from every desktop calendar (`DatePicker::Cell`).
            color = if cell.selected?
                      TODO_CAL_ON_TEXT
                    elsif cell.spill?
                      TODO_CAL_SPILL
                    else
                      TODO_CAL_TEXT
                    end
            draw_text(label, cx + (TODO_CAL_CELL_W - label_w) // 2,
              cy + (TODO_CAL_CELL_H - TODO_CAL_FONT_SIZE) // 2 - 1,
              TODO_CAL_FONT_SIZE, color)
          end
        end
      end

      # `Today` and `(none)`.
      #
      # `(none)` is the only mouse path to clearing a due date, and it
      # has to exist: `DatePicker` says in as many words that
      # re-selecting the chosen day does *not* toggle it off -- "a click
      # that undoes itself is a trap" -- and asks the caller to bind an
      # explicit gesture to `#clear`. This is burl's, because the keys
      # the widget suggests (Delete, Backspace) are the body editor's
      # while this section is on screen. See `#build_actions` for what a
      # script uses instead.
      private def draw_todo_calendar_footer : Nil
        draw_todo_button(@todo_due_today)
        draw_todo_button(@todo_due_none)
      end

      # A label centred by measuring it with the same primitive it is
      # drawn with, not by a guessed half-width -- the call
      # `#draw_reflow_row` and `#draw_extension_row` both already make.
      private def draw_todo_button(button : RaylibWidgets::Button) : Nil
        b = button.bounds
        Raylib.draw_rectangle(b.x, b.y, b.w, b.h, TODO_CONTROL_BG)
        label_w = measure_text(button.label, TODO_CAL_FONT_SIZE)
        draw_text(button.label, b.x + (b.w - label_w) // 2,
          b.y + (b.h - TODO_CAL_FONT_SIZE) // 2, TODO_CAL_FONT_SIZE,
          button.enabled? ? TODO_CONTROL_TEXT : TODO_DISABLED)
      end

      # --- placement, and the one piece of per-frame housekeeping ----------

      # Lays the calendar's four buttons out and drops any open control
      # that has stopped being about the line it was opened over. Called
      # from the draw *and* from the hit test, so the rectangle a click
      # resolves against is the rectangle the glyphs went into.
      private def place_todo_controls! : Nil
        sync_todo_row!
        x, y, w, h = todo_calendar_bounds
        pad = (TODO_CAL_HEADER_H - @todo_month_prev.height) // 2
        @todo_month_prev.place(x + 2, y + pad)
        @todo_month_next.place(x + w - TODO_CAL_NAV_W - 2, y + pad)
        foot = y + h - TODO_CAL_FOOTER_H + (TODO_CAL_FOOTER_H - @todo_due_today.height) // 2
        @todo_due_today.place(x + 2, foot)
        @todo_due_none.place(x + w - @todo_due_none.width - 2, foot)
      end

      # The caret moved, so everything open is about a different task
      # now. Closing rather than repointing: an open calendar showing the
      # last task's due date is one click from writing it onto this one,
      # and a dropdown whose list is mid-air over a row that changed
      # underneath it is a control nobody aimed.
      #
      # **Asked only when something is open, and the row is recorded when
      # it opens** rather than tracked every frame. The obvious shape --
      # "compare the caret to the last row seen, close on a difference"
      # -- has a first-frame hole that a scripted scenario walks straight
      # into and an interactive user never does: `#run_script` replays
      # its steps *before the first frame*, so a
      # `todo-context-dropdown-toggle` step opens the list against a
      # "last row seen" that no frame has ever set, and the first draw
      # closes it again. The symptom is a golden of a dropdown that is
      # not open, which is a scenario quietly asserting nothing. Found by
      # rendering it, not by reading it.
      private def sync_todo_row! : Nil
        return unless todo_popup_open?
        # The line stopped being a task without the caret moving off it
        # -- the user selected it and deleted it, which is one keystroke.
        # An open dropdown over a section that is about to draw itself
        # disabled would be a control raygui greys out and stops
        # answering, i.e. stuck open with no way to dismiss it.
        return close_todo_popups! if todo_line.nil?
        return if todo_selected_row == @todo_picker_row
        close_todo_popups!
      end

      private def todo_popup_open? : Bool
        !@todo_due_picker.nil? || @todo_priority_dropdown_open ||
          @todo_project_dropdown_open || @todo_context_dropdown_open
      end

      # Whose task the thing that just opened is about. Called from every
      # site that can open one -- the three named toggles, the raygui
      # read-back's own flip, and the date picker -- because "the row it
      # was opened over" is not derivable after the fact.
      private def note_todo_popup_row! : Nil
        @todo_picker_row = todo_selected_row
      end

      # The named half of each dropdown's open/closed state (ADR-0018).
      # A render scenario has no other way to photograph an open list:
      # `GuiDropdownBox` reads the real mouse inside the draw, and
      # scripted steps run before the first frame exists.
      def toggle_todo_priority_dropdown! : Nil
        return unless todo_section_visible?
        @todo_priority_dropdown_open = !@todo_priority_dropdown_open
        note_todo_popup_row!
      end

      def toggle_todo_project_dropdown! : Nil
        return unless todo_section_visible?
        @todo_project_dropdown_open = !@todo_project_dropdown_open
        note_todo_popup_row!
      end

      def toggle_todo_context_dropdown! : Nil
        return unless todo_section_visible?
        @todo_context_dropdown_open = !@todo_context_dropdown_open
        note_todo_popup_row!
      end

      private def close_todo_popups! : Nil
        @todo_due_picker = nil
        @todo_priority_dropdown_open = false
        @todo_project_dropdown_open = false
        @todo_context_dropdown_open = false
      end

      # --- clicks --------------------------------------------------------

      # A left-click in the TODO section: true when this section consumed
      # it, false for anything else so the caller carries on routing.
      #
      # Dispatched through `@actions` by name wherever a *button* is
      # involved, the same way the rich-text toolbar, the REFLOW row, the
      # EXTENSION grid, the settings panel and the File menu route
      # theirs. The three raygui dropdowns are the exception and cannot
      # be otherwise: `GuiDropdownBox` reads the mouse itself, inside the
      # draw, so a click on one is consumed here only to keep it from
      # falling through to the tree -- which is why every one of them
      # also has a `*-next` verb in the table, and why that verb is how a
      # render scenario reaches the value at all.
      def handle_todo_click(px : Int32, py : Int32) : Bool
        return false unless todo_section_visible?
        place_todo_controls!
        if @todo_due_picker
          return true if handle_todo_calendar_click(px, py)
        end
        # An open dropdown swallows the frame's press wherever it landed,
        # exactly as `#update_settings` says of its own: the list is
        # over the rows below it, so routing the click to whatever is
        # nominally at those coordinates would act on a control the user
        # cannot even see.
        if @todo_priority_dropdown_open || @todo_project_dropdown_open ||
           @todo_context_dropdown_open
          return true
        end
        if in_todo_due_control?(px, py)
          @actions["todo-due-toggle"].call
          return true
        end
        # The three dropdown rows. Consumed without dispatching: raygui
        # has already had this press (or will, on the draw that follows),
        # and a second dispatch here would be the parallel input path the
        # action table exists to prevent.
        [TODO_ROW_PRIORITY, TODO_ROW_PROJECT, TODO_ROW_CONTEXT].each do |row|
          return true if todo_row_contains?(row, px, py)
        end
        false
      end

      def in_todo_due_control?(px : Int32, py : Int32) : Bool
        todo_row_contains?(TODO_ROW_DUE, px, py)
      end

      private def todo_row_contains?(row : Int32, px : Int32, py : Int32) : Bool
        b = todo_control_bounds(row)
        return false if b.y.to_i + TODO_CONTROL_H > content_h
        px >= b.x.to_i && px < b.x.to_i + b.width.to_i &&
          py >= b.y.to_i && py < b.y.to_i + TODO_CONTROL_H
      end

      # A click while the calendar is open: a day, one of its four
      # buttons, or anywhere else -- which closes it, the way an open
      # dropdown spends a stray press on closing.
      private def handle_todo_calendar_click(px : Int32, py : Int32) : Bool
        picker = @todo_due_picker
        return false unless picker
        x, y, w, h = todo_calendar_bounds
        unless px >= x && px < x + w && py >= y && py < y + h
          @todo_due_picker = nil
          return true
        end
        if action = @todo_month_prev.click(px, py) || @todo_month_next.click(px, py) ||
                    @todo_due_today.click(px, py) || @todo_due_none.click(px, py)
          unless act = @actions[action]?
            raise "burl: todo button #{action.inspect} has no matching action"
          end
          act.call
          return true
        end
        grid_y = y + TODO_CAL_HEADER_H + TODO_CAL_WEEKDAY_H
        return true if py < grid_y
        row = (py - grid_y) // TODO_CAL_CELL_H
        column = (px - x) // TODO_CAL_CELL_W
        # `#select_at` is the widget's own "handled or missed" answer --
        # nil for a position off the grid, which the footer band is.
        if date = picker.select_at(row, column)
          set_todo_due!(date.to_s)
        end
        true
      end

      # --- the verbs -------------------------------------------------------
      #
      # Every one of them ends in `#rewrite_todo_line!`, which is the one
      # write path: a control that edited the buffer itself would be a
      # second place that has to remember the undo bookkeeping, the rich
      # span remap and the autosaver, which is the "no back door" rule
      # `app_settings.cr` states one level down at its `set_*!` methods.

      private def set_todo_priority_index!(index : Int32) : Nil
        options = todo_priority_options
        return if options.empty?
        wrapped = index % options.size
        return if wrapped == todo_priority_index
        value = options[wrapped]
        rewrite_todo_line! { |todo| todo.with_priority(value.empty? ? nil : value[0]) }
      end

      private def set_todo_project_index!(index : Int32) : Nil
        options = todo_project_options
        return if options.empty?
        wrapped = index % options.size
        return if wrapped == todo_project_index
        value = options[wrapped]
        rewrite_todo_line! { |todo| todo.with_project(value.presence) }
      end

      private def set_todo_context_index!(index : Int32) : Nil
        options = todo_context_options
        return if options.empty?
        wrapped = index % options.size
        return if wrapped == todo_context_index
        value = options[wrapped]
        rewrite_todo_line! { |todo| todo.with_context(value.presence) }
      end

      # Write a due date, or clear it with nil.
      #
      # The value goes in **verbatim**, which is `TodoLine#with_due`'s
      # contract and the reason this takes a `String?` rather than a
      # `CalendarDate?`: the calendar can only ever hand it a real date,
      # but the field it writes into is the one that already holds
      # `due:tomorrow` in files people keep, and a setter that could not
      # express what the reader reads would be the narrower half of a
      # round trip.
      private def set_todo_due!(value : String?) : Nil
        rewrite_todo_line! { |todo| todo.with_due(value) }
      end

      # Open the calendar on this line's due date, or close it.
      #
      # Built fresh on each open, from `#todo_line` rather than from
      # whatever the last one was left showing: `DatePicker.new` opens on
      # the selected date when there is one and on today when there is
      # not, which is what a caller wants in both cases and is why the
      # widget takes `selected` in its constructor.
      #
      # A due token that is not a date (`due:tomorrow`, `due:2026-13-45`)
      # opens on today with nothing selected. That is the honest
      # rendering: the calendar cannot point at a day that is not one,
      # and the DUE control beside it still shows the file's own text.
      private def toggle_todo_due_picker! : Nil
        if @todo_due_picker
          @todo_due_picker = nil
          return
        end
        return unless todo_line
        @todo_due_picker = RaylibWidgets::DatePicker.new(
          App.today,
          selected: todo_line.try(&.due).try { |v| RaylibWidgets::CalendarDate.parse?(v) })
        note_todo_popup_row!
      end

      # Move the open calendar's cursor without choosing anything --
      # `DatePicker`'s focus/selection split, which is what makes paging
      # back to check a date safe. Named methods rather than a key table
      # here, exactly as the widget asks: which physical key reaches
      # which of them is the owner's business, and burl's owner is
      # `#build_actions`.
      private def move_todo_due_focus(days : Int32) : Nil
        @todo_due_picker.try(&.move_focus(days))
      end

      private def move_todo_due_month(months : Int32) : Nil
        @todo_due_picker.try(&.move_month(months))
      end

      # Choose whatever the cursor is on, and write it.
      private def select_todo_due_focused! : Nil
        return unless picker = @todo_due_picker
        set_todo_due!(picker.select_focused.to_s)
      end

      # Today, chosen and written. Distinct from `#move_todo_due_focus`
      # in that it is a *choice*: the button says Today, and a button
      # that only moved the cursor to today would need a second click to
      # mean anything.
      private def select_todo_due_today! : Nil
        return unless picker = @todo_due_picker
        set_todo_due!(picker.select_date(App.today).to_s)
      end

      # No date. `DatePicker#clear` for the widget's own state, and a
      # token removal for the line -- both, because the calendar stays
      # open and would otherwise still be drawing the day it just took
      # off the task.
      private def clear_todo_due! : Nil
        @todo_due_picker.try(&.clear)
        set_todo_due!(nil)
      end

      # Rewrite the task the section is pointing at.
      #
      # ## One undo step, and why the selection dance
      #
      # The whole edit is one `TextEditor#insert_text` over a selection
      # covering the line, which is one `#edit_all` and therefore one
      # entry on the undo stack -- the same shape `#reflow_body!` uses
      # next door, and for the same reason: delete-then-insert costs two,
      # and Ctrl+Z would put the line back in halves.
      #
      # The caret is put back where it was afterwards. Without that it
      # would sit at the end of the rewritten line, which is a visible
      # jump on every dropdown pick and, worse, would move it *off* a
      # line whose text got shorter than the column it was in.
      #
      # ## What it refuses to do
      #
      # Nothing at all when the replacement equals the source. That is
      # not an optimisation: the raygui read-back runs every frame, so an
      # unconditional write would retype the user's task at frame rate,
      # bump `updated_at` forever, and fill the undo stack with
      # identical entries.
      private def rewrite_todo_line!(& : Todotxt::TodoLine -> Todotxt::TodoLine) : Nil
        return unless row = todo_selected_row
        source = @body_editor.line(row)
        return if source.blank?
        replacement = (yield Todotxt.parse_line(source)).to_line
        return if replacement == source

        text_before = body_text
        col = @body_editor.cursor.col
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, 0))
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, source.size),
          extending: true)
        @body_editor.insert_text(replacement)
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row,
          {col, replacement.size}.min))
        # `#sync_rich_spans!` and `@body_autosaver.edited` here rather
        # than left to `#update_edit_body`'s own before/after compare,
        # for the reason `#reflow_body!` and `#insert_link_at_caret!`
        # both state: this click's frame returned before reaching it.
        # Spans are character offsets into the body and a note that was
        # richtext once still carries them, so an edit that did not remap
        # them would move every styled run in the note.
        sync_rich_spans!(text_before, body_text)
        @body_autosaver.edited
      end
    end
  end
end
