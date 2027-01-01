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
    # Nothing here parses or writes todo.txt. The `todotxt` shard
    # (`todotxt/src/todotxt.cr`, extracted out of burl by #280)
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
    #     is drawn, with its five rows present and every control disabled
    #     and reading `(none)`. Present-but-inert rather than absent,
    #     because this is the state a user walks *through* -- pressing
    #     Return at the end of a task puts the caret on an empty line for
    #     as long as it takes to type the next one -- and a section that
    #     vanished and reappeared under the pointer as you typed would be
    #     the worst of both. `Todotxt.parse` drops blank lines for the
    #     reading view; here a blank line is not a task and the section
    #     says so.
    @[Part("window")]
    class App
      # Which of the two tag rows something is about (#183). A pair of
      # roles rather than a boolean, because `kind.project?` reads at the
      # call site and `if project` does not -- and because a third kind
      # is not inconceivable (todo.txt's key/value extensions are an open
      # set too, and `due:` is already one of them handled separately).
      enum TodoTagKind
        Project
        Context
      end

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

      # The five rows, as indices into one row grid, named rather than
      # spelled `1`..`5` at the several places that have to agree about
      # where each control is. Row 0 is the section label.
      #
      # PAIRS is the fifth (#284): the line's `key:value` pairs, in the
      # tag rows' shape, and since #285 a click on it opens the third
      # floating control of the family (`#draw_todo_pairs_panel`). Last
      # in the grid rather than beside DUE, so the four rows that had
      # goldens kept their y and only the section grew.
      TODO_ROW_LABEL    = 0
      TODO_ROW_PRIORITY = 1
      TODO_ROW_DUE      = 2
      TODO_ROW_PROJECT  = 3
      TODO_ROW_CONTEXT  = 4
      TODO_ROW_PAIRS    = 5
      TODO_ROWS         = 6

      # Their labels, in row order, so the label column can be *measured*
      # rather than guessed -- see `#todo_label_w`. What is actually
      # drawn is `#todo_row_label`.
      TODO_ROW_LABELS = ["", "PRIORITY", "DUE", "PROJECT", "CONTEXT", "PAIRS"]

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
      private def todo_control_bg_color : Raylib::Color
        Chrome.control
      end

      private def todo_control_text_color : Raylib::Color
        Chrome.ink
      end

      private def todo_disabled_color : Raylib::Color
        Chrome.hint
      end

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

      # --- the tag set editor (ticket #183) --------------------------------
      #
      # `+project` and `@context` are **sets**. todo.txt puts no bound on
      # either, `TodoLine` holds arrays, the body colours every token in
      # place, #180's aggregate lists a task under every tag it carries
      # and #181 returns both arrays whole -- and this column was the one
      # place in burl that edited the first and only the first.
      #
      # ## Why the rows stopped being `Raygui.dropdown_box`
      #
      # A dropdown is a control that picks one value out of a list, which
      # is the right shape for PRIORITY (a single letter, one slot on the
      # line) and the wrong shape for a set. Keeping it *and* adding a
      # set editor would put two controls on one row that write the same
      # field by different rules -- one replacing the first token, one
      # adding to the set -- which is the ambiguity #182 was filed about,
      # reintroduced deliberately. So the PROJECT and CONTEXT rows are
      # burl's own drawing now: a value box in `#draw_todo_due_control`'s
      # exact shape, showing the whole set, and opening an editor when
      # clicked. That is the same pair DUE has been since #178 -- a value
      # you can read, and a picker over it that floats -- and it is why
      # this ticket needed no new mode, no new manifest region and no new
      # dismissal path.
      #
      # ## Where it goes, having been measured first
      #
      # The panel is anchored under its row and pulled up when there is
      # not room below, exactly like `#todo_calendar_bounds`, and it is
      # sized to stay *inside* the CONTEXT column so every pixel lands in
      # the `context` region `app_manifest.cr` already declares. #178
      # measured 98px of vertical spare at 800x450 and #183 asked for a
      # measurement before committing: a two-section panel over the demo
      # note is 74px, against a calendar that is already 146 and fits.
      # The column is 158px of inner width, and a chip is a tag plus 8px,
      # so two or three chips to a row -- which is what makes a *wrapping*
      # chip row the shape here and a single row the shape in the control
      # above it.
      TODO_TAG_PANEL_PAD =  4
      TODO_TAG_CHIP_H    = 16
      TODO_TAG_CHIP_PAD  =  4
      TODO_TAG_CHIP_GAP  =  3
      TODO_TAG_HEADER_H  = 14
      TODO_TAG_FONT_SIZE = TODO_CAL_FONT_SIZE

      # How many rows of chips either section may take.
      #
      # #180's filter chips took the same cap for the same reason and
      # spent it differently: there, a tag past the cap is reachable by
      # Tab, so the row simply stops. Here the panel is the only place
      # the set is visible at all, so the cap has to *say* what it cut --
      # `ADD (2 more)` -- which is `ChipRow::Placement#dropped` being
      # reported rather than swallowed (#184 moved the layout out on
      # exactly that condition).
      #
      # Two, not three: the REMOVE section is bounded by the line the
      # user wrote and the ADD section by the note's whole vocabulary, so
      # the second one is the one that grows without bound, and a panel
      # that could reach 6 chip rows would be taller than the calendar
      # that already fits with 4px to spare on a short window.
      TODO_TAG_MAX_ROWS = 2

      # The two section headers. They name **what a click does**, which
      # is the whole of the panel's affordance: there is no `x` glyph on
      # a chip (see the headers' comment below for why), and a chip that
      # looked identical in both sections while meaning opposite things
      # would be the trap.
      TODO_TAG_REMOVE_LABEL = "REMOVE"
      TODO_TAG_ADD_LABEL    = "ADD"
      # What either section says when it is empty. A line with no tags
      # has nothing to remove; a note whose whole vocabulary is already
      # on this line has nothing left to offer.
      TODO_TAG_EMPTY_LABEL = "(none)"

      # --- the pairs editor (ticket #285) ----------------------------------
      #
      # The third floating control, under the PAIRS row, and the one
      # #284 said would be a different control from the tag panel. It
      # is half the same: the line's pairs are chips under a REMOVE
      # header, hit-tested by the `ChipRow` walk that draws them, and a
      # click takes the pair off with `TodoLine#with_pair(key, nil)`.
      # The other half is what a tag panel cannot have -- a pair's
      # value is free text, so there is no pool to pick from and the
      # panel carries **one text field** under a SET header instead. It
      # takes one `key:value` token; Enter (or `todo-pairs-commit`)
      # lexes it with the shard and writes it with `#with_pair`, which
      # replaces an existing key in place and appends a new one.
      #
      # ## The field is `RaylibWidgets::LineEdit`, not `Raygui.text_box`
      #
      # #166 and #178 both found that raygui's box reads the keyboard
      # inside its own draw call, so `BURL_UI_SCRIPT` can never type
      # into it and a golden of it asserts nothing. `LineEdit` is the
      # field burl's rename row, find query and theme hex already use
      # (`app_text_field.cr`), it is drawn by the same
      # `#draw_line_edit`, and `type:rec:1m` reaches it through the same
      # `#type_char` router -- which is why this panel needs no new
      # script primitive. What it did need is a router arm: the panel
      # opens inside `Mode::EditBody`, where the body editor owns every
      # key, so `#focused_field` and the handful of mode-routed gestures
      # (`#type_char`, paste, copy, cut, select-all, word motion) each
      # ask `#todo_pairs_panel_open?` before handing a key to the body.
      #
      # ## What a refusal looks like
      #
      # A commit that is not exactly one `key:value` token -- two tokens,
      # a bare word, `a:b:c`, which the format reads as no pair at all --
      # is refused *inline*: the message is drawn under the field, the
      # text is kept for correcting, and nothing is written. The message
      # clears on the next edit. It is one fixed string rather than the
      # shard's own `ArgumentError` wording because the column is 158px
      # wide and the shard's sentence is a hundred characters; and the
      # shard cannot raise here anyway, since a token its own lexer read
      # as a pair is by construction a key and a value it will accept.
      TODO_PAIRS_SET_LABEL   = "SET"
      TODO_PAIRS_PLACEHOLDER = "key:value"
      TODO_PAIRS_REFUSED     = "not one key:value token"
      TODO_PAIRS_FIELD_H     = 18
      TODO_PAIRS_MESSAGE_H   = TODO_TAG_HEADER_H
      # A cap on the token, 24 being wider than any the format's own
      # extensions produce (`due:2026-09-01` is 14). It does not bound the
      # width: the field scrolls to its caret within its box
      # (lane-lineedits), and the scissor round it stays as a backstop.
      TODO_PAIRS_MAX_CHARS = 24

      # --- the quadrant control (ticket #325) -------------------------------
      #
      # Four chips -- DO, SCHEDULE, DELEGATE, DROP -- inside the pairs
      # editor, between its REMOVE section and its SET field. Clicking
      # one puts the task under the caret in that quadrant of the
      # Eisenhower matrix (`app_matrix.cr`, ADR-0033), by writing the
      # line's `ike:` pair and nothing else.
      #
      # ## Why here and not on a row of its own
      #
      # It was a seventh TODO row first -- `IKE`, beside PAIRS -- and
      # the goldens refused it. The column is *full*: at 800x450 with a
      # todo.txt note being edited, BACKLINKS, ATTACHMENTS, LINKS OUT
      # and this section's six rows already leave the TASKS section
      # under them with less than one row of slack, and
      # `#draw_tasks_section` declines to draw at all when its own
      # height will not fit. So the seventh row did not push a control
      # off the bottom, it took **the task counts** with it, on every
      # frame with a caret in a task list. Measured rather than
      # predicted: `todo-controls` and `todo-pairs-row` both came back
      # with `task_counts` empty.
      #
      # ## Why here is right rather than merely available
      #
      # **A quadrant is a `key:value` pair, and this is the pair
      # editor.** #285 built this panel to put pairs on a line and take
      # them off, and `ike:do` is a pair like `rec:1m` -- so what these
      # chips add is not a new capability, it is four buttons for the
      # one pair burl has a *view* for. Everything else follows from
      # that rather than being arranged:
      #
      #   - **Unassigning already works and already has a name.** An
      #     assigned line carries `ike:do` as a chip in the panel's
      #     REMOVE section, and clicking it there clears the pair. That
      #     is `TODO_TAG_REMOVE_LABEL`, in place, with no code of its
      #     own -- which is what the ticket meant by REMOVE being the
      #     precedent for unassigning.
      #   - **The current quadrant is already shown**, in that same
      #     section and on the PAIRS row's control text besides. So
      #     these chips need no lit state and no second reading of the
      #     line to keep in step with the first.
      #   - **It is caret-scoped for free**, because the whole section
      #     is: `#rewrite_todo_line!` writes the line the caret is on,
      #     and anything else was never available here.
      #
      # ## The labels, and why the set is fixed
      #
      # From `Burl::Ike::QUADRANTS`, upcased, in Eisenhower's order --
      # derived rather than written out beside it, on
      # `TODO_PRIORITY_LABELS`' argument: a label that *is* its value
      # makes the drift unrepresentable instead of merely detected.
      #
      # Unlike the two tag sections above, this set is closed and small,
      # which is what makes a named action per chip affordable
      # (ADR-0018's own test: "fixed, small, statically known"). So
      # `todo-ike-do` and its three siblings exist, and a render
      # scenario reaches a quadrant by name rather than by a pixel that
      # moves whenever a font does.
      #
      # And because the set is closed, **the row cap must not be able to
      # drop one**. `TODO_TAG_MAX_ROWS` exists for sets that grow
      # without bound -- a vocabulary somebody is still typing -- where
      # `(2 more)` is honest because the way to reach the rest is to
      # type it. There is no way to type a fifth quadrant, so a dropped
      # chip here would be a quadrant with no gesture at all.
      # `#todo_ike_placement` gives this section its own cap for that
      # reason, and `#todo_ike_rows` is what the panel is sized from.
      TODO_IKE_LABEL    = "IKE"
      TODO_IKE_LABELS   = Burl::Ike::QUADRANTS.map { |q| Burl::Ike.label(q) }
      TODO_IKE_MAX_ROWS = Burl::Ike::QUADRANTS.size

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

      TODO_CAL_BG = Raylib::RAYWHITE

      private def todo_cal_border_color : Raylib::Color
        Chrome.rule
      end

      private def todo_cal_text_color : Raylib::Color
        Chrome.text
      end

      private def todo_cal_spill_color : Raylib::Color
        Chrome.hint
      end

      private def todo_cal_selected_color : Raylib::Color
        Chrome.control_on
      end

      TODO_CAL_ON_TEXT = Raylib::RAYWHITE

      private def todo_cal_focus_color : Raylib::Color
        Chrome.selection_dim
      end

      # The ring every calendar draws around today, which here is a bar
      # under it -- a ring is `draw_rectangle_lines` and that primitive
      # is not available to a golden (see `todo_control_bg_color`).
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

      # Which row's tag editor is open, or nil for closed (#183).
      #
      # **One panel serving two rows rather than two panels**, which is
      # the `FileBrowser`/`@browse_purpose` answer to the same question
      # one mode up: what is on screen is one surface, and which verb it
      # is serving is state. #183 asks whether `+project` and `@context`
      # are one control or two, and #173's answer -- they are different
      # *roles*, a project names a thing you could follow and a context
      # is a condition on doing -- is about the two **rows**, which stay
      # separate, keep their own labels, their own sigils, their own
      # palette slots and their own verbs. The editing *gesture* over a
      # set of words is identical for both, and two copies of it would be
      # two places for a hit test to drift.
      @todo_tag_panel : TodoTagKind? = nil

      # Whether the pairs editor is open (#285), its field, and the
      # refusal it is showing, if any. The field is one `LineEdit` for
      # the life of the app and is cleared on every open, which is the
      # calendar's "built fresh on each open" with a cheaper object.
      @todo_pairs_panel = false
      @todo_pairs_field = RaylibWidgets::LineEdit.new(max_chars: TODO_PAIRS_MAX_CHARS)
      @todo_pairs_error : String? = nil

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
      # a blank line or on one that is not UTF-8, which is no task
      # (`Tasks.of_body`) and keeps its bytes.
      #
      # A blank line is deliberately *not* an empty task: `Todotxt.parse`
      # drops blank lines for the reading view because a row of nothing
      # is noise, and a control that offered to put `(A)` on an empty
      # line would be offering to create a task out of a keystroke's
      # worth of whitespace.
      def todo_line : Todotxt::TodoLine?
        return nil unless row = todo_selected_row
        source = @body_editor.line(row)
        return nil if source.blank? || !source.valid_encoding?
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
        # Under CITATIONS when it is drawn (plan note 188, app_citations.cr).
        context_after_citations_top
      end

      # Its label and four control rows. No trailing gap: nothing follows
      # it.
      #
      # **Measured before it was committed to, as #164 and #166 were, and
      # then measured again against the running binary at four window
      # sizes rather than only in arithmetic.** At the 800x450 the render
      # suite photographs -- burl's own default until #461 -- the content
      # area is 430px (`content_h`); the demo's todo.txt note
      # -- no backlinks, two attachments, one link out -- puts this
      # section's top at 222 and its bottom at 332, with 98px to spare.
      # What opens *past* the section is budgeted separately, by the
      # thing that opens it: `#todo_calendar_bounds` and
      # `#todo_tag_panel_bounds`, which are both anchored under their own
      # row and clamped against `content_h`.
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
      #
      # **One row taller since #284**, when PAIRS joined the grid, so
      # every figure above is `ROW_HEIGHT` (22px) short: 132px of
      # section, a bottom of 354 on the demo note at 800x450 with 76px
      # to spare, and a threshold of `@window_h >= 374` for that note.
      # Arithmetic on the measurements above rather than a fresh watch
      # of the binary, and stated as such.
      def context_todo_height : Int32
        todo_section.height(ROW_HEIGHT)
      end

      # A row's label as it is drawn.
      #
      # **This carried #182's `PROJECT 1/3` scope qualifier for exactly
      # one commit, and #183 took it back off, which is the supersession
      # both tickets said was coming.** The qualifier was on the *label*
      # because the control could not hold it: `Raygui.dropdown_box`
      # draws the option string it is handed and nothing else, so a
      # count added there would have been added to an option -- a tag a
      # click then writes into the file. #183 takes the PROJECT and
      # CONTEXT controls back from raygui, and the moment the control is
      # burl's own drawing the count belongs beside the tags it counts
      # (`#todo_tag_control_text`) rather than on the far side of a
      # 150px label column.
      #
      # It stays a method rather than reverting to `TODO_ROW_LABELS[row]`
      # at the two call sites, because the draw and the manifest have to
      # agree about the string and #182's `todo_labels` rule is what
      # asserts that they do.
      def todo_row_label(row : Int32) : String
        TODO_ROW_LABELS[row]? || ""
      end

      # The label column's width, *measured* rather than declared.
      #
      # `PRIORITY` is the longest of the four and the UI font is
      # proportional (`DejaVuSans.ttf`), so a hardcoded number here is a
      # guess that gets found out by a truncated label in a golden. The
      # measurement is cached by `App#measure_text` and the size is fixed
      # chrome, so this is stable frame to frame.
      #
      # Measured over `#todo_row_label` rather than over the constant,
      # because what the column has to hold is what the column draws --
      # the two were briefly different (#182) and the method is the seam
      # that made that a one-line change rather than a five-site one.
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

      # `{x, y, w, h}` of the open tag editor (#183), on the calendar's
      # terms above: anchored under the row it edits, pulled up rather
      # than clipped, and a pixel of slack at each end for the border it
      # draws outside these bounds.
      #
      # The width is the column's, so the panel cannot leave the
      # `context` region. The height is *derived from the chips* rather
      # than fixed, because a set editor with a fixed height would either
      # waste rows on a line with one tag or clip a note with a dozen --
      # `ChipRow::Placement#rows` is what makes that a cheap question,
      # and asking it needs only the width, which is why this is not
      # circular.
      def todo_tag_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        x = @context_pane_x + CONTEXT_PAD
        w = todo_tag_panel_w
        kind = @todo_tag_panel || TodoTagKind::Context
        on, add = todo_tag_sections
        h = 2 * TODO_TAG_PANEL_PAD + 2 * TODO_TAG_HEADER_H +
            (todo_tag_rows(kind, on) + todo_tag_rows(kind, add)) *
            (TODO_TAG_CHIP_H + TODO_TAG_CHIP_GAP)
        below = context_todo_top + (todo_tag_row(kind) + 1) * ROW_HEIGHT
        y = {below, {content_h - h - 1, 1}.max}.min
        {x, y, w, h}
      end

      # `{x, y, w, h}` of the open pairs editor (#285), on the same
      # terms again: anchored under PAIRS, pulled up rather than
      # clipped, a pixel of slack for the border, the column's width.
      #
      # PAIRS is the section's last row, so "below it" is closer to the
      # footer than either sibling's anchor and the pull-up is the
      # ordinary case rather than the short-window one: on the demo
      # note at 800x450 the row's bottom is 354 and a two-chip-row
      # panel is 92px, so it opens at 337 and overlays its own row --
      # which `#todo_calendar_bounds` already calls "merely unusual".
      # With a refusal showing it is 109px and opens over CONTEXT too.
      def todo_pairs_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        x = @context_pane_x + CONTEXT_PAD
        w = todo_tag_panel_w
        # Three headers now (#325): REMOVE, IKE, SET.
        h = 2 * TODO_TAG_PANEL_PAD + 3 * TODO_TAG_HEADER_H +
            (todo_pairs_rows + todo_ike_rows) * (TODO_TAG_CHIP_H + TODO_TAG_CHIP_GAP) +
            TODO_PAIRS_FIELD_H
        h += TODO_TAG_CHIP_GAP + TODO_PAIRS_MESSAGE_H if @todo_pairs_error
        below = context_todo_top + (TODO_ROW_PAIRS + 1) * ROW_HEIGHT
        y = {below, {content_h - h - 1, 1}.max}.min
        {x, y, w, h}
      end

      # The panel's width, which is the column's inner width and depends
      # on nothing else here -- see `#todo_tag_panel_bounds` for why that
      # independence matters.
      private def todo_tag_panel_w : Int32
        {@window_w - CONTEXT_PAD - (@context_pane_x + CONTEXT_PAD), 1}.max
      end

      private def todo_pairs_rows : Int32
        todo_chip_placement(todo_pairs_on_line) { }.rows
      end

      private def todo_ike_rows : Int32
        todo_ike_placement { }.rows
      end

      # The quadrant chips' own walk (#325): `#todo_chip_placement` with
      # one number changed, and a named method for exactly that number.
      #
      # `TODO_IKE_MAX_ROWS` is the size of the set rather than
      # `TODO_TAG_MAX_ROWS`' two, so this section can never report
      # `dropped?`. A cap is right for a vocabulary that grows -- the
      # header says what it cut and the way to reach the rest is to type
      # it -- and wrong for four fixed choices, where a chip past the cap
      # would be a quadrant with no gesture at all. One chip per row is
      # the worst it can cost, which the panel is sized for.
      private def todo_ike_placement(top : Int32 = 0,
                                     & : Int32, Int32, Int32, Int32 -> Nil) \
         : RaylibWidgets::ChipRow::Placement
          todo_chip_placement(TODO_IKE_LABELS, top,
            max_rows: TODO_IKE_MAX_ROWS) do |index, x, y, w|
            yield index, x, y, w
          end
        end

      # How many chip rows a section's tags take, capped -- and at least
      # one, which is `ChipRow::Placement`'s guarantee rather than this
      # method's and is what leaves room for the `(none)` an empty
      # section draws instead of chips.
      private def todo_tag_rows(kind : TodoTagKind, tags : Array(String)) : Int32
        todo_tag_placement(kind, tags) { }.rows
      end

      # One walk over a section's chips, in panel coordinates. The
      # drawing and the hit test both go through it, which is the whole
      # of why `#each_tasks_chip`'s layout was worth moving into
      # `raylib-widgets` (#184): a chip drawn by one arithmetic and
      # clicked by another is a control that answers somewhere other than
      # where it looks.
      #
      # `top` is where the section's first chip row starts; the caller
      # owns that y because the widget deals in rows, not pixels.
      private def todo_tag_placement(kind : TodoTagKind, tags : Array(String),
                                     top : Int32 = 0,
                                     & : Int32, Int32, Int32, Int32 -> Nil) \
         : RaylibWidgets::ChipRow::Placement
          todo_chip_placement(todo_tag_labels(kind, tags), top) do |index, x, y, w|
            yield index, x, y, w
          end
        end

      # The walk itself, over the labels as drawn (#285). The tag panel
      # hands it sigilled tags and the pairs editor hands it `key:value`
      # tokens; the layout does not know which, and that is what lets
      # the two panels share one hit test and one summary.
      #
      # `max_rows` defaults to the cap the two tag sections and the
      # pairs section want, and is a parameter only because #325's
      # quadrant chips are a *closed* set: see `#todo_ike_placement` for
      # why a cap that can drop one of four fixed choices is a different
      # thing from a cap that can drop the tenth tag somebody typed.
      private def todo_chip_placement(labels : Array(String), top : Int32 = 0,
                                      max_rows : Int32 = TODO_TAG_MAX_ROWS,
                                      & : Int32, Int32, Int32, Int32 -> Nil) \
         : RaylibWidgets::ChipRow::Placement
          x0 = @context_pane_x + CONTEXT_PAD + TODO_TAG_PANEL_PAD
          RaylibWidgets::ChipRow.layout(todo_chip_widths(labels),
            available: todo_tag_panel_w - 2 * TODO_TAG_PANEL_PAD,
            gap: TODO_TAG_CHIP_GAP, max_rows: max_rows) do |index, x, row, w|
            yield index, x0 + x, top + row * (TODO_TAG_CHIP_H + TODO_TAG_CHIP_GAP), w
          end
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
        py >= todo_active_top && py < {todo_active_bottom, content_h}.min
      end

      # The section's top, or the top of a floating panel that was pulled
      # up above it.
      #
      # The floating pair are anchored under their own row and clamped
      # upward when they do not fit below (`#todo_calendar_bounds`), so
      # on a short window either can start *above* the section's first
      # control row -- and this band is what decides whether a real mouse
      # press goes to this section at all. Before #183 it was the
      # section's own top, which meant a calendar pushed up over the
      # LINKS OUT rows had a strip along its top edge that flushed the
      # body and left `EditBody` instead of taking the click.
      private def todo_active_top : Int32
        # From the header, not the row under it: the chevron on it is this
        # section's own control (#493), and a press there that left the editor
        # first would hide the section it was meant to collapse (plan 285).
        top = context_todo_top
        if @todo_due_picker
          _, cy, _, _ = todo_calendar_bounds
          top = {top, cy - 1}.min
        end
        if @todo_tag_panel
          _, py, _, _ = todo_tag_panel_bounds
          top = {top, py - 1}.min
        end
        if @todo_pairs_panel
          _, py, _, _ = todo_pairs_panel_bounds
          top = {top, py - 1}.min
        end
        top
      end

      # The section's bottom, plus whatever is open past it.
      private def todo_active_bottom : Int32
        bottom = context_todo_top + context_todo_height
        if @todo_priority_dropdown_open
          bottom = {bottom, todo_dropdown_bottom(TODO_ROW_PRIORITY,
            todo_priority_options.size)}.max
        end
        if @todo_due_picker
          _, cy, _, ch = todo_calendar_bounds
          bottom = {bottom, cy + ch}.max
        end
        if @todo_tag_panel
          _, py, _, ph = todo_tag_panel_bounds
          bottom = {bottom, py + ph}.max
        end
        if @todo_pairs_panel
          _, py, _, ph = todo_pairs_panel_bounds
          bottom = {bottom, py + ph}.max
        end
        bottom
      end

      # --- PRIORITY's options ----------------------------------------------
      #
      # `Settings#wrap_at`'s shape, four parts: the value (here a token
      # on the line rather than a property on a record, which is the
      # whole of what makes this section per-line), an options array, a
      # `;`-separated labels string for `Raygui.dropdown_box`, and an
      # `#..._index` into the array.
      #
      # **The last dropdown of the three, since #183.** PROJECT and
      # CONTEXT had this shape too and stopped: `wrap_at`'s array is a
      # constant and theirs was read off the note, which was the point
      # where the analogy already strained, and a set is not a thing you
      # pick one of. Priority is -- a line has one, the format says so --
      # so this row keeps the shape whole.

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

      # --- the tag set: what is on the line, and what may be added ---------

      # Which row a kind is drawn on, and the inverse. Two two-line
      # methods rather than a hash, because they are the only place the
      # enum and the row grid have to agree and a table would be a third
      # thing to keep in step with both.
      def todo_tag_row(kind : TodoTagKind) : Int32
        kind.project? ? TODO_ROW_PROJECT : TODO_ROW_CONTEXT
      end

      # The caret's line's tags of this kind, in the order the sentence
      # has them -- which is `TodoLine`'s own order and therefore the
      # order the body pane colours them in, one pane to the left. Empty
      # for a blank line, where there is no task to have tags.
      def todo_tags_on_line(kind : TodoTagKind) : Array(String)
        return [] of String unless todo = todo_line
        kind.project? ? todo.projects : todo.contexts
      end

      # What the ADD section offers: the tags that exist **in this note**
      # and are not already on this line.
      #
      # ## Scope: this note, and saying so is the point
      #
      # #178 named two scopes and asked for the choice to be explicit,
      # and this is unchanged from its answer. Every tag in the whole
      # `.burl` is the more useful one; it needs #179's cross-note
      # reader, which exists now, and it is still not what this uses,
      # because a todo.txt note *is* the list and the tags a task wants
      # are overwhelmingly the tags its neighbours already carry. This
      # method is the single place that query would change.
      #
      # ## Adding a tag that does not exist yet
      #
      # There is deliberately no text field, and #183 anticipated this
      # inheriting #178's escape hatch: this panel is only ever open over
      # an *open editor* on a plain-text format whose tags are literally
      # words in the sentence, so the way to add `+garden` is to type
      # ` +garden` -- one gesture, no modal, and the same gesture every
      # other todo.txt tool in the world uses. A panel that sprouted a
      # text field would be a second, worse text editor an inch from the
      # real one, and #166 and #178 both found that raygui's text box
      # reads the keyboard inside its own draw call and is therefore
      # invisible to `BURL_UI_SCRIPT`. What this panel is *for* is
      # applying a tag that already exists without retyping it -- which
      # is also why the row cap below is not a dead end.
      def todo_tags_offered(kind : TodoTagKind) : Array(String)
        on = todo_tags_on_line(kind)
        pool = kind.project? ? todo_tag_pool[0] : todo_tag_pool[1]
        pool.reject { |tag| on.includes?(tag) }
      end

      # The open panel's two sections. `{[] , []}` when nothing is open,
      # so the geometry above can ask without a nil check on every line.
      private def todo_tag_sections : Tuple(Array(String), Array(String))
        kind = @todo_tag_panel
        return {[] of String, [] of String} unless kind
        {todo_tags_on_line(kind), todo_tags_offered(kind)}
      end

      # A tag as it reads on the line: sigil first. The sigil is *not*
      # stored -- `TodoLine` holds `family`, which is what the setters
      # take -- so it goes on at the last moment, the same call
      # `#todo_tag_labels` used to make for the dropdown, and the same
      # reason: a `+` in the stored value would have to be stripped again
      # at every write.
      def todo_tag_label(kind : TodoTagKind, tag : String) : String
        "#{kind.project? ? '+' : '@'}#{tag}"
      end

      private def todo_tag_labels(kind : TodoTagKind, tags : Array(String)) : Array(String)
        tags.map { |tag| todo_tag_label(kind, tag) }
      end

      private def todo_chip_widths(labels : Array(String)) : Array(Int32)
        labels.map do |label|
          measure_text(label, TODO_TAG_FONT_SIZE) + 2 * TODO_TAG_CHIP_PAD
        end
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
      # Wholly inside the scrolling viewport, both edges (#327).
      #
      # This is the section `#context_band_inside?` was written for, and
      # the strongest case for the rule. The other control sections hold
      # burl's own `Button`s, whose clicks are routed through
      # `#handle_context_click` where a guard can reach them. PRIORITY is
      # `Raygui.dropdown_box`, and raygui reads the mouse **itself**,
      # from inside the call that draws it -- so a scissor cannot stop it
      # responding to a press on pixels it never showed, and neither can
      # anything in this file. Drawing the section only when it fits
      # whole is what keeps raygui's idea of where it is and the frame's
      # idea of where it is the same thing.
      #
      # The trade is visible and worth stating: on a column long enough
      # to scroll past this section, it blinks out while its top is under
      # the header rather than sliding under it. That is one section
      # briefly absent instead of one control silently mis-aimed, and it
      # is the same "arrives in one piece" bargain the buttons make.
      def todo_section_drawn? : Bool
        todo_section_visible? &&
          context_band_inside?(context_todo_top, context_todo_height)
      end

      def draw_todo_section(x : Int32) : Nil
        top = context_todo_top
        # The fit test is `#todo_section_drawn?` below, which since #327
        # asks `#context_band_inside?` -- both edges of the scrolling
        # viewport, and containment rather than overlap for the reason
        # that method states at length. What used to keep this column's
        # ink inside the `context` region `app_manifest.cr` declares is
        # now `#draw_context_pane`'s scissor.
        #
        # `#sync_todo_row!` *before* that guard rather than only inside
        # `#place_todo_controls!` (#285). It closes whatever is open
        # when `#todo_line` is nil, and `#todo_line` is nil the moment
        # the mode leaves `EditBody` -- so this one call is what makes
        # leaving the editor close the three floating controls. Before
        # it, a calendar left open survived an Escape and was open
        # again on the next `edit-body`, which was odd; the pairs editor
        # owns the keyboard while it is open, so for it the same
        # survival would have been the next note's first keystrokes
        # landing in a field the user had not opened.
        sync_todo_row!
        return unless todo_section_drawn?
        draw_context_row(x, top, todo_section.header_text, context_section_color,
          CONTEXT_SECTION_FONT_SIZE)
        # Before the placement, for the reason `#draw_reflow_section`
        # states -- and it matters more here than there, because
        # PRIORITY is a `Raygui.dropdown_box` that reads the mouse from
        # inside raygui, where neither the scissor nor
        # `#handle_context_click`s guard can reach it. `#sync_todo_row!`
        # stays above this return: it closes whatever is open, and a
        # collapse while the calendar is up must close the calendar.
        return if todo_section.collapsed?
        place_todo_controls!
        live = !todo_line.nil?
        (0...TODO_ROWS).each do |row|
          next if row == TODO_ROW_LABEL
          draw_todo_label(row, live)
        end
        # `GuiLock` while anything is open, which is raygui's own answer
        # to an immediate-mode control hit-testing itself against the
        # very press that is picking an item out of the list overhanging
        # it. `GuiDropdownBox` alone reads `(editMode || !guiLocked)`
        # (raygui.h:2340), so the list that is already open still
        # responds, which is what makes this work rather than freeze.
        # `#draw_settings_panel` states the same rule at length; the
        # calendar and the tag panel join the condition because they are
        # burl's own drawing sitting on top of a raygui box that would
        # otherwise still be listening.
        #
        # Held in a local rather than re-read at the unlock, for the bug
        # that comment records: the read-back below flips the flag on the
        # frame a list is dismissed, so re-reading the ivar would skip
        # the unlock on exactly that frame and leave raygui locked for
        # the rest of the session.
        locked = todo_popup_open?
        Raygui.lock if locked
        # In **reverse row order**, which is the whole of the z-order:
        # everything that floats overhangs the rows below its own, so a
        # control must be drawn after everything it can cover. There is
        # one raygui box left of the three (#183 took the two tag rows
        # back), and it is PRIORITY, the topmost -- so it overhangs all
        # three rows under it and is drawn last of the four.
        #
        # The order was found by driving the real binary with xdotool
        # rather than by reading this method: before it, an open PRIORITY
        # list came out with `+family` and `@phone` painted across its
        # middle two entries, and the scripted scenarios could not see it
        # because they photographed the *bottom* row's list, which
        # overhangs nothing.
        #
        # PAIRS is the bottom row now (#284) and floats nothing, so it
        # goes first; the tag panel opened on CONTEXT overhangs it and
        # is drawn after it, as before.
        draw_todo_pairs_control(live)
        draw_todo_tag_control(TodoTagKind::Context, live)
        draw_todo_tag_control(TodoTagKind::Project, live)
        draw_todo_due_control(live)
        draw_todo_priority_dropdown(live)
        # Last of all: the three floating panels overhang everything
        # above, and none is a raygui control, so nothing after them
        # could cover them anyway. They are mutually exclusive by
        # construction (opening any one closes the other two), so the
        # order among them is arbitrary rather than load-bearing.
        draw_todo_calendar
        draw_todo_tag_panel
        draw_todo_pairs_panel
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
          TODO_FONT_SIZE, live ? context_section_color : todo_disabled_color)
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
      # A line-less section draws the dropdown in raygui's disabled
      # state, so it is visibly inert rather than merely doing nothing --
      # see the class comment for why the section is drawn at all with
      # no task under the caret. `GuiSetState`, not `Raygui.disable`:
      # the pinned raylib-cr binds `disable` to `GuiEnable`, and
      # `ui/raygui-state-check.sh` refuses it.
      private def draw_todo_priority_dropdown(live : Bool) : Nil
        labels = todo_priority_labels
        active = todo_priority_index
        # The state is raygui's one global, so it goes back to normal in
        # an `ensure`: left disabled, every raygui control drawn after
        # this one would draw disabled and ignore the mouse.
        clicked = begin
          unless live
            todo_dropdown_disabled_style!
            Raygui.set_state(Raygui::State::Disabled.value)
          end
          Raygui.dropdown_box(todo_control_bounds(TODO_ROW_PRIORITY),
            labels.to_unsafe.as(Pointer(LibC::Char)),
            pointerof(active), @todo_priority_dropdown_open)
        ensure
          Raygui.set_state(Raygui::State::Normal.value) unless live
        end
        record_todo_control("context.todo.priority", todo_control_bounds(TODO_ROW_PRIORITY))
        return unless live
        set_todo_priority_index!(active)
        unless clicked.zero?
          @todo_priority_dropdown_open = !@todo_priority_dropdown_open
          note_todo_popup_row!
        end
      end

      # The disabled dropdown wears the boxes this file draws beside it:
      # their fill, no border, and the hint grey their `(none)` is
      # written in. raygui's own disabled colours are a blue-grey nothing
      # else in burl uses. Set on every disabled draw, because the theme
      # can change between any two frames.
      #
      # These three styles are DROPDOWNBOX's, global to raygui, and are
      # never put back: every dropdown drawn disabled after this one
      # wears them too. Today this is the only one. A second disabled
      # dropdown that wants a different look has to set its own before
      # it draws.
      private def todo_dropdown_disabled_style! : Nil
        box = Raygui::Control::DropdownBox.value
        fill = Raylib.color_to_int(todo_control_bg_color)
        Raygui.set_style(box, Raygui::ControlProperty::BorderColorDisabled.value, fill)
        Raygui.set_style(box, Raygui::ControlProperty::BaseColorDisabled.value, fill)
        Raygui.set_style(box, Raygui::ControlProperty::TextColorDisabled.value,
          Raylib.color_to_int(todo_disabled_color))
      end

      # One control's box, under `name`: `context.todo.priority` for the
      # raygui dropdown and `context.todo.field` for each box this file
      # fills. Recorded so a rule can hold the dropdown to the fields'
      # look while the section is line-less (`region_look` in
      # todo-no-task-under-caret.rules).
      private def record_todo_control(name : String, bounds : Raylib::Rectangle) : Nil
        record_region(name, bounds.x.to_i, bounds.y.to_i, bounds.width.to_i, bounds.height.to_i)
      end

      # PROJECT and CONTEXT: the whole set, in the DUE row's shape
      # (ticket #183).
      #
      # A filled box with text in it, drawn by this file, because what
      # the row has to show is a *set* and `Raygui.dropdown_box` shows
      # one option out of a list. Clicking it opens the editor, which is
      # exactly the pair DUE has had since #178 -- a value you can read,
      # and a picker over it that floats.
      private def draw_todo_tag_control(kind : TodoTagKind, live : Bool) : Nil
        draw_todo_set_control(todo_tag_row(kind), live) do |width|
          todo_tag_control_text(kind, width)
        end
      end

      # PAIRS: the line's `key:value` pairs, in the same shape (#284),
      # opening the pairs editor on a click (#285) exactly as the tag
      # rows open theirs -- a value you can read, and a panel over it
      # that floats.
      private def draw_todo_pairs_control(live : Bool) : Nil
        draw_todo_set_control(TODO_ROW_PAIRS, live) do |width|
          todo_pairs_control_text(width)
        end
      end

      # A filled box with a set's summary in it, the one drawing the
      # three set rows share. `live` is "the caret is on a task"; the
      # block is asked for the text only then, with the width it has to
      # fit, and a line-less section reads `(none)` in the disabled grey
      # without asking.
      private def draw_todo_set_control(row : Int32, live : Bool,
                                        & : Int32 -> String) : Nil
        bounds = todo_control_bounds(row)
        Raylib.draw_rectangle(bounds.x.to_i, bounds.y.to_i,
          bounds.width.to_i, bounds.height.to_i, todo_control_bg_color)
        record_todo_control("context.todo.field", bounds)
        text = live ? yield(bounds.width.to_i - TODO_LABEL_GAP) : TODO_NONE_LABEL
        draw_text(text, bounds.x.to_i + 4,
          bounds.y.to_i + (TODO_CONTROL_H - TODO_FONT_SIZE) // 2,
          TODO_FONT_SIZE, live ? todo_control_text_color : todo_disabled_color)
      end

      # What a tag box says: every tag on the line that fits, and a count
      # in parentheses when they do not all fit. `#todo_set_control_text`
      # over the sigilled labels; the argument for the shape is there.
      def todo_tag_control_text(kind : TodoTagKind, width : Int32) : String
        tags = todo_tags_on_line(kind).map { |tag| todo_tag_label(kind, tag) }
        todo_set_control_text(tags, width)
      end

      # What the PAIRS box says: the line's pairs as the `key:value`
      # tokens they are in the sentence, on the same terms.
      def todo_pairs_control_text(width : Int32) : String
        todo_set_control_text(todo_pairs_on_line, width)
      end

      # The caret's line's `key:value` pairs as tokens, in the sentence's
      # order, **minus the two the section already shows** (#284): `due`
      # has the DUE row, and `pri` is the priority when the line spells
      # it that way (`Placement::KeyValue`, todo.sh's completed form) and
      # the PRIORITY row is already saying `A`. A `pri:` that is *not*
      # the priority -- `pri:urgent`, or `pri:A` on an open line, where
      # the format's own slot is `(A)` and the shard does not read the
      # pair as one -- is an ordinary pair and is listed.
      #
      # `todo.pairs` is one value per key (the first), so a key repeated
      # on the line appears once here, with its first value -- the same
      # answer the body pane gives when it colours only the token the
      # index holds (`#todo_pair_token?`).
      def todo_pairs_on_line : Array(String)
        return [] of String unless todo = todo_line
        hidden_pri = todo.layout.priority_at.key_value?
        todo.pairs.compact_map do |key, value|
          next if key == "due"
          next if key == "pri" && hidden_pri
          "#{key}:#{value}"
        end
      end

      # Every member of a set that fits, and a count in parentheses when
      # they do not all fit.
      #
      # **The count is `(3)` and it is the total**, which is the
      # convention this column already keeps two sections up --
      # `ATTACHMENTS (2)`, `LINKS OUT (1)`. A `+2` meaning "two more"
      # would read as a tag called `2` in a row whose every other token
      # starts with `+`, which is the collision that kept #182's own
      # count off this control and on the label. Now that the control is
      # burl's drawing rather than raygui's, the count can sit beside the
      # tags it counts, and #182's label qualifier came off in the same
      # commit that put it here.
      #
      # Dropping whole members from the end rather than letting
      # `Footer.truncate` cut one in half: `+fam..` is a tag that does
      # not exist, and this row is read against the sentence one pane to
      # the left. The count is what covers what was dropped, so it is
      # never the thing that goes.
      private def todo_set_control_text(members : Array(String), width : Int32) : String
        return TODO_NONE_LABEL if members.empty?
        members.size.downto(1) do |shown|
          text = todo_set_summary(members, shown)
          return text if measure_text(text, TODO_FONT_SIZE) <= width
        end
        # Not even one member and its count fit. What is left to say is
        # the count -- or, on a line with a single very long member, that
        # member cut by the same `Footer.truncate` every other string in
        # this column falls back to.
        Footer.truncate(todo_set_summary(members, members.size > 1 ? 0 : 1),
          width) { |s| measure_text(s, TODO_FONT_SIZE) }
      end

      private def todo_set_summary(members : Array(String), shown : Int32) : String
        parts = members.first(shown)
        parts << "(#{members.size})" if members.size > shown
        parts.join(' ')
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
          bounds.width.to_i, bounds.height.to_i, todo_control_bg_color)
        record_todo_control("context.todo.field", bounds)
        value = todo_line.try(&.due) || TODO_NONE_LABEL
        drawn = Footer.truncate(value, bounds.width.to_i - TODO_LABEL_GAP) do |s|
          measure_text(s, TODO_FONT_SIZE)
        end
        draw_text(drawn, bounds.x.to_i + 4,
          bounds.y.to_i + (TODO_CONTROL_H - TODO_FONT_SIZE) // 2,
          TODO_FONT_SIZE, live ? todo_control_text_color : todo_disabled_color)
      end

      # --- drawing: the calendar ------------------------------------------

      private def draw_todo_calendar : Nil
        return unless picker = @todo_due_picker
        x, y, w, h = todo_calendar_bounds
        # A border made of two filled rectangles rather than
        # `draw_rectangle_lines` -- see `todo_control_bg_color`.
        Raylib.draw_rectangle(x - 1, y - 1, w + 2, h + 2, todo_cal_border_color)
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
          TODO_CAL_FONT_SIZE, todo_cal_text_color)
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
            TODO_CAL_FONT_SIZE, todo_cal_spill_color)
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
                todo_cal_selected_color)
            elsif cell.focused?
              Raylib.draw_rectangle(cx, cy, TODO_CAL_CELL_W, TODO_CAL_CELL_H,
                todo_cal_focus_color)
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
                      todo_cal_spill_color
                    else
                      todo_cal_text_color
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
        Raylib.draw_rectangle(b.x, b.y, b.w, b.h, todo_control_bg_color)
        label_w = measure_text(button.label, TODO_CAL_FONT_SIZE)
        draw_text(button.label, b.x + (b.w - label_w) // 2,
          b.y + (b.h - TODO_CAL_FONT_SIZE) // 2, TODO_CAL_FONT_SIZE,
          button.enabled? ? todo_control_text_color : todo_disabled_color)
      end

      # --- drawing: the tag editor (#183) ----------------------------------

      # Two sections of chips over the row that opened it: the tags this
      # line carries, and the tags the note has that it does not.
      #
      # The headers say **what a click does** rather than what the chips
      # are, and that is the panel's whole affordance. There is no `x`
      # glyph on a chip: when this was written the atlas was ASCII-only
      # and a real multiplication sign drew as the fallback (U+00D7 is in
      # `Fonts::CODEPOINTS` since plan note 255 slice 1, and the ASCII
      # stays for `footer.cr`'s reason); and two rows of identical-looking
      # chips that meant opposite things would be the trap that replaces.
      private def draw_todo_tag_panel : Nil
        return unless kind = @todo_tag_panel
        x, y, w, h = todo_tag_panel_bounds
        # A border of two filled rectangles rather than
        # `draw_rectangle_lines` -- see `todo_control_bg_color`.
        Raylib.draw_rectangle(x - 1, y - 1, w + 2, h + 2, todo_cal_border_color)
        Raylib.draw_rectangle(x, y, w, h, TODO_CAL_BG)
        on, add = todo_tag_sections
        top = y + TODO_TAG_PANEL_PAD
        top = draw_todo_tag_section(kind, on, TODO_TAG_REMOVE_LABEL, top)
        draw_todo_tag_section(kind, add, TODO_TAG_ADD_LABEL, top)
      end

      # One section, returning where the next one starts.
      private def draw_todo_tag_section(kind : TodoTagKind, tags : Array(String),
                                        label : String, top : Int32) : Int32
        draw_todo_chip_section(todo_tag_labels(kind, tags), label, top)
      end

      # A header and the chips under it, as drawn by both panels (#285
      # lifted it out of the tag section so the pairs editor's REMOVE
      # section is the same pixels rather than a second copy of them).
      private def draw_todo_chip_section(labels : Array(String),
                                         label : String, top : Int32,
                                         max_rows : Int32 = TODO_TAG_MAX_ROWS) : Int32
        chips_top = top + TODO_TAG_HEADER_H
        placement = todo_chip_placement(labels, chips_top, max_rows) do |index, cx, cy, cw|
          Raylib.draw_rectangle(cx, cy, cw, TODO_TAG_CHIP_H, todo_control_bg_color)
          draw_text(labels[index], cx + TODO_TAG_CHIP_PAD,
            cy + (TODO_TAG_CHIP_H - TODO_TAG_FONT_SIZE) // 2,
            TODO_TAG_FONT_SIZE, todo_control_text_color)
        end
        # What the cap cut, said out loud in the header -- the caller's
        # half of the bargain `ChipRow::Placement#dropped` exists for.
        # It is not a dead end and the panel does not pretend otherwise:
        # the way to reach a tag past the cap is the way to reach one
        # that does not exist yet, which is to type it into the task
        # (see `#todo_tags_offered`).
        header = placement.dropped? ? "#{label} (#{placement.dropped} more)" : label
        draw_text(header, @context_pane_x + CONTEXT_PAD + TODO_TAG_PANEL_PAD,
          top + (TODO_TAG_HEADER_H - TODO_TAG_FONT_SIZE) // 2,
          TODO_TAG_FONT_SIZE, todo_cal_spill_color)
        # An empty section keeps its one row and says so, rather than
        # collapsing: a REMOVE header with nothing under it reads as a
        # panel that failed to draw, and the row is `ChipRow`'s
        # at-least-one anyway.
        if labels.empty?
          draw_text(TODO_TAG_EMPTY_LABEL,
            @context_pane_x + CONTEXT_PAD + TODO_TAG_PANEL_PAD,
            chips_top + (TODO_TAG_CHIP_H - TODO_TAG_FONT_SIZE) // 2,
            TODO_TAG_FONT_SIZE, todo_disabled_color)
        end
        chips_top + placement.rows * (TODO_TAG_CHIP_H + TODO_TAG_CHIP_GAP)
      end

      # --- drawing: the pairs editor (#285) ---------------------------------

      # A REMOVE section of the line's pairs, a SET header, one text
      # field, and the refusal under it when there is one. See
      # `TODO_PAIRS_SET_LABEL` for the argument.
      private def draw_todo_pairs_panel : Nil
        return unless @todo_pairs_panel
        x, y, w, h = todo_pairs_panel_bounds
        Raylib.draw_rectangle(x - 1, y - 1, w + 2, h + 2, todo_cal_border_color)
        Raylib.draw_rectangle(x, y, w, h, TODO_CAL_BG)
        top = y + TODO_TAG_PANEL_PAD
        top = draw_todo_chip_section(todo_pairs_on_line, TODO_TAG_REMOVE_LABEL, top)
        # #325's four quadrants, between the pairs already on the line
        # and the field that sets a new one -- which is the order the
        # panel reads in: what is here, what burl offers a button for,
        # and then anything else you can type.
        top = draw_todo_chip_section(TODO_IKE_LABELS, TODO_IKE_LABEL, top,
          TODO_IKE_MAX_ROWS)
        draw_text(TODO_PAIRS_SET_LABEL, x + TODO_TAG_PANEL_PAD,
          top + (TODO_TAG_HEADER_H - TODO_TAG_FONT_SIZE) // 2,
          TODO_TAG_FONT_SIZE, todo_cal_spill_color)
        field_y = top + TODO_TAG_HEADER_H
        draw_todo_pairs_field(x + TODO_TAG_PANEL_PAD, field_y, w - 2 * TODO_TAG_PANEL_PAD)
        return unless message = @todo_pairs_error
        # The calendar's today-bar colour: the one red this section
        # already has, and a refusal is the one thing in it that is red.
        draw_text(message, x + TODO_TAG_PANEL_PAD,
          field_y + TODO_PAIRS_FIELD_H + TODO_TAG_CHIP_GAP +
          (TODO_PAIRS_MESSAGE_H - TODO_TAG_FONT_SIZE) // 2,
          TODO_TAG_FONT_SIZE, TODO_CAL_TODAY)
      end

      # The field, in the control boxes' grey and drawn by the same
      # `#draw_line_edit` as the rename row, the find query and the hex
      # field, so a caret and a selection look the same here as there.
      # The placeholder is pushed past the caret rather than drawn under
      # it, for the reason `#draw_find_field` gives. Scissored to its
      # box: see `TODO_PAIRS_MAX_CHARS`.
      private def draw_todo_pairs_field(x : Int32, y : Int32, w : Int32) : Nil
        Raylib.draw_rectangle(x, y, w, TODO_PAIRS_FIELD_H, todo_control_bg_color)
        text_x = x + 4
        text_y = y + (TODO_PAIRS_FIELD_H - TODO_TAG_FONT_SIZE) // 2
        Raylib.begin_scissor_mode(x, y, w, TODO_PAIRS_FIELD_H)
        draw_boxed_line_edit(@todo_pairs_field, "context.todo.pairs_field", {x, y, w, TODO_PAIRS_FIELD_H},
          text_x, text_y, TODO_TAG_FONT_SIZE)
        if @todo_pairs_field.empty?
          caret_x = line_edit_caret_x(@todo_pairs_field, text_x, TODO_TAG_FONT_SIZE)
          draw_text(TODO_PAIRS_PLACEHOLDER, caret_x + FIND_CARET_W + 4, text_y,
            TODO_TAG_FONT_SIZE, todo_disabled_color)
        end
        Raylib.end_scissor_mode
      end

      # The open editor as one line of ground truth for the render
      # harness: `REMOVE +family +urgent | ADD +burl (2 more)`, or the
      # empty string when it is shut.
      #
      # Built from the same sections and the same `ChipRow` walk the draw
      # uses, so a manifest that claimed a chip the panel did not place
      # would be a manifest disagreeing with its own pixels -- which is
      # the failure `app_manifest.cr` exists to make impossible rather
      # than unlikely.
      def todo_tag_panel_summary : String
        return "" unless kind = @todo_tag_panel
        on, add = todo_tag_sections
        String.build do |io|
          io << TODO_TAG_REMOVE_LABEL
          todo_tag_summary_section(io, kind, on)
          io << " | " << TODO_TAG_ADD_LABEL
          todo_tag_summary_section(io, kind, add)
        end
      end

      private def todo_tag_summary_section(io : IO, kind : TodoTagKind,
                                           tags : Array(String)) : Nil
        todo_chip_summary(io, todo_tag_labels(kind, tags))
      end

      private def todo_chip_summary(io : IO, labels : Array(String)) : Nil
        placement = todo_chip_placement(labels) do |index, _x, _y, _w|
          io << ' ' << labels[index]
        end
        io << ' ' << TODO_TAG_EMPTY_LABEL if labels.empty?
        io << " (#{placement.dropped} more)" if placement.dropped?
      end

      # The pairs editor as one line, on the tag panel's terms (#285):
      # `REMOVE rec:1m id:7 | SET`, with ` | <message>` appended while a
      # refusal is drawn, and `""` when it is shut. The field's own text
      # and caret are the manifest's `text_field` object, which reports
      # whichever field has the keyboard and so reports this one while
      # the panel is open -- they are not repeated here.
      def todo_pairs_panel_summary : String
        return "" unless @todo_pairs_panel && todo_section_drawn?
        String.build do |io|
          io << TODO_TAG_REMOVE_LABEL
          todo_chip_summary(io, todo_pairs_on_line)
          # #325's section, between the two that were already here and
          # reported for the reason they are: the summary is the panel's
          # ground truth, so a section the panel draws and this line does
          # not mention is a section no rule can see went missing.
          io << " | " << TODO_IKE_LABEL
          todo_chip_summary(io, TODO_IKE_LABELS)
          io << " | " << TODO_PAIRS_SET_LABEL
          if message = @todo_pairs_error
            io << " | " << message
          end
        end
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
      # `todo-context-tags-toggle` step opens the panel against a "last
      # row seen" that no frame has ever set, and the first draw closes
      # it again. The symptom is a golden of a control that is not open,
      # which is a scenario quietly asserting nothing. Found by
      # rendering it, not by reading it -- with the CONTEXT dropdown that
      # used to be the example here, and the hole is the same one for
      # everything this method can close.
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
          !@todo_tag_panel.nil? || @todo_pairs_panel
      end

      # Whose task the thing that just opened is about. Called from every
      # site that can open one -- the named toggles, the raygui
      # read-back's own flip, and the date picker -- because "the row it
      # was opened over" is not derivable after the fact.
      private def note_todo_popup_row! : Nil
        @todo_picker_row = todo_selected_row
      end

      # The named half of the dropdown's open/closed state (ADR-0018).
      # A render scenario has no other way to photograph an open list:
      # `GuiDropdownBox` reads the real mouse inside the draw, and
      # scripted steps run before the first frame exists.
      def toggle_todo_priority_dropdown! : Nil
        return unless todo_section_visible?
        @todo_priority_dropdown_open = !@todo_priority_dropdown_open
        note_todo_popup_row!
      end

      # The tag editor's open/closed state, one verb per row (#183).
      #
      # Two verbs rather than one taking a kind, because every entry in
      # `App#build_actions` is zero-argument -- the same reason
      # `font-increase`/`font-decrease` are two names for one method with
      # a sign underneath.
      #
      # Toggling *off* on the same row and *over* from the other one, so
      # a click on the PROJECT row while the CONTEXT editor is open moves
      # the panel rather than closing it and requiring a second click.
      # The calendar closes with it: both float over the same few inches
      # of a 170px column and neither is legible under the other.
      def toggle_todo_tag_panel!(kind : TodoTagKind) : Nil
        return unless todo_section_visible?
        @todo_due_picker = nil
        close_todo_pairs_panel!
        @todo_tag_panel = @todo_tag_panel == kind ? nil : kind
        note_todo_popup_row!
      end

      private def close_todo_popups! : Nil
        @todo_due_picker = nil
        @todo_priority_dropdown_open = false
        @todo_tag_panel = nil
        close_todo_pairs_panel!
      end

      # --- clicks --------------------------------------------------------

      # A left-click in the TODO section: true when this section consumed
      # it, false for anything else so the caller carries on routing.
      #
      # Dispatched through `@actions` by name wherever a *button* is
      # involved, the same way the rich-text toolbar, the REFLOW row, the
      # EXTENSION grid, the settings panel and the File menu route
      # theirs. The PRIORITY dropdown is the exception and cannot be
      # otherwise: `GuiDropdownBox` reads the mouse itself, inside the
      # draw, so a click on it is consumed here only to keep it from
      # falling through to the tree -- which is why it also has a `-next`
      # verb in the table, and why that verb is how a render scenario
      # reaches the value at all.
      def handle_todo_click(px : Int32, py : Int32) : Bool
        return false unless todo_section_visible?
        place_todo_controls!
        # The two floating panels first, and before the row grid rather
        # than after it: both are anchored under their own row and pulled
        # *up* when they do not fit below, so on a short window either can
        # be over a row that is nominally at these coordinates.
        if @todo_due_picker
          return true if handle_todo_calendar_click(px, py)
        end
        if @todo_tag_panel
          return true if handle_todo_tag_panel_click(px, py)
        end
        if @todo_pairs_panel
          return true if handle_todo_pairs_panel_click(px, py)
        end
        # An open dropdown swallows the frame's press wherever it landed,
        # exactly as `#update_settings` says of its own: the list is
        # over the rows below it, so routing the click to whatever is
        # nominally at those coordinates would act on a control the user
        # cannot even see.
        return true if @todo_priority_dropdown_open
        if in_todo_due_control?(px, py)
          @actions["todo-due-toggle"].call
          return true
        end
        # The two tag rows, dispatched by name like every other button in
        # this app -- they are burl's own drawing since #183, so there is
        # no raygui read-back racing this press and nothing to consume it
        # silently for.
        if todo_row_contains?(TODO_ROW_PROJECT, px, py)
          @actions["todo-project-tags-toggle"].call
          return true
        end
        if todo_row_contains?(TODO_ROW_CONTEXT, px, py)
          @actions["todo-context-tags-toggle"].call
          return true
        end
        # PAIRS, by name like the two tag rows (#285).
        if todo_row_contains?(TODO_ROW_PAIRS, px, py)
          @actions["todo-pairs-toggle"].call
          return true
        end
        # PRIORITY. Consumed without dispatching: raygui has already had
        # this press (or will, on the draw that follows), and a second
        # dispatch here would be the parallel input path the action table
        # exists to prevent.
        todo_row_contains?(TODO_ROW_PRIORITY, px, py)
      end

      # A click while the tag editor is open: a chip, or anywhere else --
      # which closes it, the way an open dropdown spends a stray press on
      # closing.
      #
      # **The chips are hit-tested by the same walk that drew them**
      # (`#todo_tag_placement`), which is `ChipRow`'s whole reason for
      # being a shared layout rather than two arithmetics. A click inside
      # the panel but on no chip is *consumed* rather than passed on: the
      # panel is over the rows below it, and there is nothing at those
      # coordinates the user can see.
      #
      # The panel stays open after a chip, deliberately. Editing a set is
      # rarely one edit -- taking two tags off is the ordinary case -- and
      # a panel that closed on each would make the second one a
      # three-click gesture. It is the same call `#draw_settings_panel`
      # makes about its own rows.
      #
      # No named verb per chip, on the exemption the calendar's day cells
      # already have (ADR-0018): `build_actions` is zero-argument and its
      # own comment says when a named-index action is affordable -- for a
      # set that is "fixed, small, statically known", which a tag
      # vocabulary that grows as people type is not.
      private def handle_todo_tag_panel_click(px : Int32, py : Int32) : Bool
        return false unless kind = @todo_tag_panel
        x, y, w, h = todo_tag_panel_bounds
        unless px >= x && px < x + w && py >= y && py < y + h
          return false if on_todo_opening_row?(px, py)
          @todo_tag_panel = nil
          return true
        end
        on, add = todo_tag_sections
        top = y + TODO_TAG_PANEL_PAD + TODO_TAG_HEADER_H
        hit_on = todo_tag_chip_at(kind, on, top, px, py)
        if tag = hit_on
          set_todo_tag!(kind, tag, remove: true)
          return true
        end
        top += todo_tag_rows(kind, on) * (TODO_TAG_CHIP_H + TODO_TAG_CHIP_GAP) +
               TODO_TAG_HEADER_H
        if tag = todo_tag_chip_at(kind, add, top, px, py)
          set_todo_tag!(kind, tag, remove: false)
        end
        true
      end

      private def todo_tag_chip_at(kind : TodoTagKind, tags : Array(String),
                                   top : Int32, px : Int32, py : Int32) : String?
        index = todo_chip_at(todo_tag_labels(kind, tags), top, px, py)
        index ? tags[index] : nil
      end

      # Which chip of a section is under the point, by the walk that
      # drew it, or nil for none.
      private def todo_chip_at(labels : Array(String), top : Int32,
                               px : Int32, py : Int32) : Int32?
        found = nil
        todo_chip_placement(labels, top) do |index, cx, cy, cw|
          next unless px >= cx && px < cx + cw &&
                      py >= cy && py < cy + TODO_TAG_CHIP_H
          found = index
        end
        found
      end

      # A click while the pairs editor is open (#285): a chip removes
      # its pair, anywhere else inside the panel is consumed, and
      # outside closes it -- with the same exemption for the rows that
      # open something (`#on_todo_opening_row?`) the tag panel keeps, so
      # a press on DUE with this open swaps panels in one click. The
      # panel stays open after a removal for the reason the tag panel's
      # does; and there is no verb per chip, on the same exemption.
      private def handle_todo_pairs_panel_click(px : Int32, py : Int32) : Bool
        return false unless @todo_pairs_panel
        x, y, w, h = todo_pairs_panel_bounds
        unless px >= x && px < x + w && py >= y && py < y + h
          return false if on_todo_opening_row?(px, py)
          close_todo_pairs_panel!
          return true
        end
        tokens = todo_pairs_on_line
        top = y + TODO_TAG_PANEL_PAD + TODO_TAG_HEADER_H
        if index = todo_chip_at(tokens, top, px, py)
          remove_todo_pair!(todo_pair_key(tokens[index]))
          return true
        end
        # #325's quadrant chips, under the REMOVE section and walked by
        # the same layout that drew them. The `+ TODO_TAG_HEADER_H` is
        # this section's own header, exactly as the tag panel steps over
        # its ADD header one method up.
        top += todo_pairs_rows * (TODO_TAG_CHIP_H + TODO_TAG_CHIP_GAP) +
               TODO_TAG_HEADER_H
        if index = todo_ike_chip_at(top, px, py)
          set_todo_ike!(Burl::Ike::QUADRANTS[index])
        end
        true
      end

      # Which quadrant chip is under the point, by the walk that drew
      # it, or nil for none.
      private def todo_ike_chip_at(top : Int32, px : Int32, py : Int32) : Int32?
        found = nil
        todo_ike_placement(top) do |index, cx, cy, cw|
          next unless px >= cx && px < cx + cw &&
                      py >= cy && py < cy + TODO_TAG_CHIP_H
          found = index
        end
        found
      end

      def in_todo_due_control?(px : Int32, py : Int32) : Bool
        todo_row_contains?(TODO_ROW_DUE, px, py)
      end

      # A press on one of the three rows that open something that floats,
      # and which the open tag editor therefore lets through instead of
      # spending on closing.
      #
      # An open control spends a stray press on closing, which is the
      # rule every popup in this app keeps: the open thing is over the
      # rows below it, so routing the click to whatever is nominally at
      # those coordinates would act on a control the user cannot see.
      # These rows are the exception and they are **one** exception
      # rather than three -- the press is not stray, it is aimed at the
      # section's other control, and all three are above the panel
      # rather than under it. Without it the section behaves one way from
      # a script and another from a mouse: `todo-due-toggle` closes the
      # tag editor and opens the calendar in one verb, while clicking DUE
      # took two clicks, the first of which looks exactly like the second
      # and does something else.
      #
      # Found by driving the built binary with xdotool, twice: the tag
      # rows on the first pass and DUE on the second. A scripted step
      # cannot see either, because it never reaches this method at all.
      #
      # PRIORITY is deliberately not here. It is `Raygui.dropdown_box`,
      # and `#draw_todo_section` holds `Raygui.lock` for as long as
      # anything of ours is open, so a press let through to it would be
      # ignored by raygui and consumed by nothing -- a click that looks
      # handled and is not.
      private def on_todo_opening_row?(px : Int32, py : Int32) : Bool
        todo_row_contains?(TODO_ROW_DUE, px, py) ||
          todo_row_contains?(TODO_ROW_PROJECT, px, py) ||
          todo_row_contains?(TODO_ROW_CONTEXT, px, py) ||
          todo_row_contains?(TODO_ROW_PAIRS, px, py)
      end

      private def todo_row_contains?(row : Int32, px : Int32, py : Int32) : Bool
        b = todo_control_bounds(row)
        return false unless context_band_inside?(b.y.to_i, TODO_CONTROL_H)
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
          # No exemption for the rows below, unlike the tag panel's
          # matching branch: this calendar is 146px tall and anchored
          # under DUE, so it *covers* the PROJECT and CONTEXT rows
          # outright. A press at their coordinates is a press on the
          # grid, and letting it through would be routing a click to a
          # control the user cannot see -- which is the rule, not the
          # exception to it.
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

      # Put a tag on the line, or take it off (#183).
      #
      # **`#with_project_added`/`#with_project_removed`, never
      # `#with_project`.** The positional setters rewrite whichever token
      # of a kind comes first, which is right behind a control that names
      # one and wrong behind a chip the user pointed at: clicking
      # `+urgent` in a panel would have taken `+family` off the line
      # because it happened to be written first. #178's setters are
      # untouched and still correct for what they are; these are a
      # different question with different verbs, and the naming keeps
      # them apart (`todotxt.cr` argues that at the definitions).
      #
      # Both directions are idempotent at the `TodoLine` layer, so the
      # `#rewrite_todo_line!` underneath sees an unchanged string and
      # writes nothing -- which matters because a chip can be clicked
      # twice as fast as a frame.
      private def set_todo_tag!(kind : TodoTagKind, tag : String,
                                remove : Bool) : Nil
        rewrite_todo_line! do |todo|
          if remove
            kind.project? ? todo.with_project_removed(tag) : todo.with_context_removed(tag)
          else
            kind.project? ? todo.with_project_added(tag) : todo.with_context_added(tag)
          end
        end
      end

      # The scripted half of the two chip sections (ADR-0018).
      #
      # A render scenario reaches a chip by clicking it -- the panel is
      # burl's own hit test, so `click:x:y` goes through exactly the code
      # a mouse does, which is what `tasks-chip-clicked` already does for
      # #180's filter chips. These two exist for the other half: the
      # *first* tag of each section, by name, so a scenario can assert an
      # add and a removal without hardcoding a pixel that moves whenever
      # a font or a column width does.
      private def toggle_todo_first_tag!(kind : TodoTagKind, remove : Bool) : Nil
        return unless @todo_tag_panel == kind
        tags = remove ? todo_tags_on_line(kind) : todo_tags_offered(kind)
        return unless tag = tags.first?
        set_todo_tag!(kind, tag, remove: remove)
      end

      # --- the pairs editor's verbs (#285) ----------------------------------

      # Open while the section is live and the caret is on a task, or
      # closed. `@todo_pairs_panel` alone is the flag; this is the
      # question every keyboard router asks, and it is mode-gated so a
      # flag that outlived the editor by a frame cannot claim a key.
      def todo_pairs_panel_open? : Bool
        @todo_pairs_panel && todo_section_visible?
      end

      # Open the editor over this line, or close it. The other two
      # floating controls close with it, and the field starts empty --
      # what was half-typed before an Escape is not offered again, on
      # the calendar's "built fresh on each open".
      def toggle_todo_pairs_panel! : Nil
        return close_todo_pairs_panel! if @todo_pairs_panel
        return unless todo_line
        @todo_due_picker = nil
        @todo_tag_panel = nil
        @todo_pairs_field.clear
        @todo_pairs_error = nil
        @todo_pairs_panel = true
        note_todo_popup_row!
      end

      private def close_todo_pairs_panel! : Nil
        @todo_pairs_panel = false
        @todo_pairs_error = nil
      end

      # Enter, or `todo-pairs-commit`: the field as one `key:value`.
      #
      # The lexer is the shard's own `Todotxt.pairs`, and the rule is
      # exactly one token that it reads as exactly one pair -- so `rec
      # 1m`, `hello` and `a:b:c` are all refused with one message. An
      # empty field commits nothing and says nothing: there is nothing
      # to refuse.
      #
      # **`https://example.com` is refused too** (#302), and by the same
      # line of code rather than by a URL rule of this app's own: the
      # shard stopped reporting a value beginning `//` as a pair, so
      # `Todotxt.pairs` reads nothing out of it and the PAIRS row would
      # not list it. Asking the lexer instead of asking the shape is
      # what makes a change to the shard's mind arrive here for free.
      #
      # `#with_pair` cannot raise here, and now for two reasons. Its
      # older `ArgumentError` is for a key or value that is empty or
      # carries whitespace or a colon, and a token `KEY_VALUE` matched
      # is two runs of `[^\s:]+` by definition; its newer one is for a
      # value the reading would not read back, which is exactly the case
      # the guard above has already turned away. The field is cleared on
      # success and the panel stays open, so setting two pairs is two
      # tokens and two Enters.
      private def commit_todo_pair! : Nil
        return unless todo_pairs_panel_open?
        text = @todo_pairs_field.text.strip
        return if text.empty?
        pairs = Todotxt.pairs(text)
        unless text.split.size == 1 && pairs.size == 1
          @todo_pairs_error = TODO_PAIRS_REFUSED
          return
        end
        key, value = pairs.first
        rewrite_todo_line! { |todo| todo.with_pair(key, value) }
        @todo_pairs_field.clear
        @todo_pairs_error = nil
      end

      # Every token for the key off the line -- `#with_pair(key, nil)`'s
      # contract, so a key the sentence repeats goes whole.
      private def remove_todo_pair!(key : String) : Nil
        rewrite_todo_line! { |todo| todo.with_pair(key, nil) }
      end

      # The scripted half of the REMOVE section: the first chip, by
      # name, on `toggle_todo_first_tag!`'s terms.
      private def remove_todo_first_pair! : Nil
        return unless todo_pairs_panel_open?
        return unless token = todo_pairs_on_line.first?
        remove_todo_pair!(todo_pair_key(token))
      end

      # --- the quadrant control's verbs (#325) ------------------------------

      # Put the task under the caret in a quadrant, or -- with `nil` --
      # take it out of the matrix.
      #
      # `Burl::Ike.assign` rather than `#with_pair` spelled out here, so
      # that the one place burl *writes* an `ike:` token is the module
      # that owns the vocabulary: it refuses a value that is not a
      # quadrant, which is what keeps `Ike.of`'s tolerance of somebody
      # else's `ike:someday` from becoming a way to create a fifth
      # quadrant from this panel.
      #
      # Idempotent at the `TodoLine` layer, so clicking the quadrant a
      # task is already in writes nothing -- `#rewrite_todo_line!` sees
      # an unchanged string and returns. That matters because a chip can
      # be clicked twice as fast as a frame.
      private def set_todo_ike!(quadrant : String?) : Nil
        rewrite_todo_line! { |todo| Burl::Ike.assign(todo, quadrant) }
      end

      # The named half of the four chips (ADR-0018). Unlike the tag
      # panels' `*-first-tag` verbs, these name the *value* rather than a
      # position, because the set is closed and small -- so a render
      # scenario asks for DELEGATE by name and cannot be reading a
      # different chip than the one it meant.
      #
      # Gated on the panel being open, which is `#build_actions`' "no
      # back door" rule: a named action must not be able to do what the
      # gesture behind it cannot.
      private def set_todo_ike_named!(quadrant : String) : Nil
        return unless todo_pairs_panel_open?
        set_todo_ike!(quadrant)
      end

      # Take the caret's task out of the matrix.
      #
      # A verb of its own even though clicking the line's `ike:` chip in
      # the REMOVE section already does it: that chip is only there when
      # the line has the pair, and `#remove_todo_first_pair!` next door
      # removes *whichever* pair is first rather than this one. A
      # scenario asserting an unassignment should not have to know which
      # other pairs the line happens to carry.
      private def remove_todo_ike! : Nil
        return unless todo_pairs_panel_open?
        set_todo_ike!(nil)
      end

      # The caret line's quadrant, or the empty string -- the manifest's
      # one line of ground truth about this control (#325).
      #
      # Read straight off the line through `Burl::Ike`, never off the
      # chips, so a manifest that claimed a quadrant the *text* does not
      # carry would be impossible rather than unlikely. That is the same
      # rule `#todo_pairs_on_line` keeps one method down, and it is the
      # whole reason this field is worth having: the assertion a golden
      # cannot make is that the pair went onto the line burl said it did.
      def todo_ike_value : String
        todo_line.try { |todo| Burl::Ike.of(todo) } || ""
      end

      # A chip's key. Exact rather than approximate: the shard's key is
      # `[^\s:]+`, so the first colon is the only one in the key half.
      private def todo_pair_key(token : String) : String
        token.split(':', 2)[0]
      end

      # `#type_char`'s arm for this field. A refusal is about the text
      # that was refused, so any edit to it takes the message down.
      def todo_pairs_type_char(ch : Char) : Nil
        return unless @todo_pairs_field.insert_char(ch)
        @todo_pairs_error = nil
      end

      # Ctrl+V into the field: the clipboard's first line, on the rename
      # field's terms (`#rename_paste!`).
      def todo_pairs_paste! : Nil
        text = clipboard_single_line
        return if text.empty?
        return unless @todo_pairs_field.insert(text)
        @todo_pairs_error = nil
      end

      # The keyboard while the pairs editor is open, called from
      # `#update_edit_body` in place of the body editor's own key block.
      # The field's motions and deletions are `app_text_field.cr`'s
      # shared bindings, reached because `#focused_field` names this
      # field in `EditBody` while the panel is open; Enter is the
      # commit; Escape is answered before this is reached, at the top
      # of `#update_edit_body`, where the editor's other Escape layer
      # is. Typed characters drain through `#type_char` like every
      # other field's, which is what makes `type:rec:1m` a scenario
      # step here.
      private def update_todo_pairs_keys : Nil
        if key_input.mods.accel?
          update_text_field_accel
          return
        end
        update_text_field_keys
        dispatch_keys(Keys::Chain::TodoPairsKeys) { |row| fire!(row); true }
        while (ch = Raylib.get_char_pressed) != 0
          type_char(ch.chr)
        end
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
        # The tag editor and the pairs editor close with it -- see
        # `#toggle_todo_tag_panel!` for why the floating panels are
        # mutually exclusive.
        @todo_tag_panel = nil
        close_todo_pairs_panel!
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
        return if source.blank? || !source.valid_encoding?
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
