require "raylib-cr"
require "raylib-widgets/chip_row"
require "./app"
require "./task_list"

module Burl
  module UI
    # The top-level task list (ticket #180): every todo.txt task in the
    # `.burl` in one place, and the same list filtered to one `+project`
    # or one `@context`. Geometry, state, input and drawing, on the
    # pattern `app_find.cr` set -- the raylib-free half is `task_list.cr`
    # and the reader underneath is `Burl::Tasks` (#179).
    #
    # ## What this *is*, which was most of the ticket
    #
    # "Top level" suggests the tree, and the tree is where a person would
    # look. But **the tree is notes**, and this is not a note: the hard
    # constraint is that it must never be a row in `notes`, because a
    # virtual entry materialised into the database becomes a thing to
    # migrate, to hash, to sync (#149), and a thing that can disagree
    # with the tasks it is a view of. The moment it is a real note it
    # stops being a view.
    #
    # Three shapes were honestly available. This is **a mode**, in the
    # shape `Mode::Find` set rather than the shape `Mode::Settings` set:
    # it *replaces the outline column's contents* while it is up and
    # floats over nothing. Here is what the other two lose.
    #
    # **A synthetic tree root** -- a row the tree renderer knows about
    # and the database does not -- is the most discoverable option and
    # the ticket says so. It is also the one that spreads. `TreeView(T)`
    # is a projection of `parent_id`/`sort_key` over items with an id,
    # and *every* verb hanging off a tree row would need an answer for a
    # row that has none: rename, delete, indent/outdent, reorder,
    # drag-to-reparent's drop targets, the right-click menu's twelve
    # entries, `#sync_body_to_selection!`, the CONTEXT column's
    # backlinks/attachments, `EditController`'s undo. That is a dozen
    # guards whose *only* content is "...unless it is the fake row",
    # which is the `notes`-row constraint leaking out of the database
    # and into a dozen call sites instead of being enforced in one.
    # `app_find.cr` already wrote down why a results list is not a
    # `TreeView` -- "its two group headers are not notes and have no id"
    # -- and this list has exactly the same shape and exactly the same
    # headers.
    #
    # **A pane**, replacing what the body shows, loses on a single
    # invariant: the body pane *is* the view of the selected note, and
    # `#sync_body_to_selection!` is the one place that keeps those two
    # agreeing. A pane showing something that is not the selection is
    # that invariant deliberately broken, and the render rules keyed to
    # the `body` region (which assert a line count from an editor) would
    # have to be taught about a pane with no editor in it.
    #
    # What the mode buys beyond being cheapest is that it composes with
    # the ticket's other half. This list is **read-only, deliberately**
    # -- an editable aggregate has to answer what happens when the note
    # and the aggregate disagree about a line -- and #176 makes a task
    # completable *where it lives*. Sitting in the outline column means
    # the body pane keeps drawing beside it, so moving the highlight
    # already shows the note the task is in (`#sync_tasks_selection!` ->
    # `TreeView#reveal` -> `#sync_body_to_selection!`, the exact chain
    # find uses), and Enter puts the caret on that task's own line. The
    # aggregate is a way *to* the place editing is allowed, rather than a
    # second place that allows it.
    #
    # ## Per-tag views
    #
    # A chip row under the header: `all`, then one chip per `+project`
    # and `@context` in the file. Reached three ways, all of which land
    # on the same `#set_tasks_filter!` -- a click on a chip, Tab/Shift+Tab
    # cycling through them, and a click on a `+project`/`@context` token
    # inside a listed task, which is the affordance `app_todotxt.cr`
    # already argued for when it called those two colours
    # cross-references ("a tag you would want to click to see every task
    # carrying it").
    #
    # **There is no named action per tag, and that is forced rather than
    # chosen.** `App#build_actions` holds zero-argument entries, so "go
    # to +Family" would have to be a name like `open-recent:3` --
    # and `build_actions`' own comment says exactly when that is
    # affordable: when the set is "fixed, small, statically known"
    # rather than one that grows with the database. Tags are an open set
    # that changes as people type, so the table gets *stepping* verbs
    # (`tasks-filter-next`/`-prev`) and the vocabulary is derived every
    # time the panel opens -- the same reason the aggregate is not a
    # note.
    #
    # ## What is deliberately not here
    #
    # No completion, no editing, no reordering: see above. No `done`
    # filter either -- a finished task already recedes to grey through
    # `#todo_spans`, and one more chip that means something different
    # from all the others (a *state*, not a tag) was not asked for.
    #
    # And nothing indexes into `Todotxt.parse`'s array. `Burl::Tasks`
    # exists precisely so that a task's line number is computed in one
    # place over `Blocks.split` -- every line, blanks counted -- and the
    # one thing here that uses a line number (`#open_selected_task!`)
    # feeds it to `TextEditor::Pos`, whose rows are `text.split('\n')`:
    # the same coordinate system, checked rather than assumed. The body
    # pane's *read-only* todotxt view is on a different grid (it drops
    # blank lines, being `Todotxt.parse`'s output), which is why the jump
    # goes through `EditBody` and not through `@body_scroll`.
    class App
      # The header line (`TASKS - 12`), one row tall, where the tree's
      # first row would be -- and where find's `RESULTS - 6` goes.
      TASKS_HEADER_H = ROW_HEIGHT
      # Left inset for everything in the panel, matching the tree rows'
      # own `TEXT_X` so the list sits in the column the outline it
      # replaced did.
      TASKS_TEXT_X = TEXT_X
      # The chip row, and the air around each block. The same numbers
      # `FIND_CHIP_*` uses, because this is the same control: chips are
      # one row of small labels with exactly one lit.
      TASKS_CHIP_H   = 20
      TASKS_CHIP_PAD =  6
      TASKS_CHIP_GAP =  4
      TASKS_GAP      =  6

      # How many rows of chips the vocabulary may wrap onto before the
      # rest are keyboard-only.
      #
      # Find has three chips and can hard-code their row; a tag
      # vocabulary is however many tags the file has, so this has to wrap
      # and therefore has to have a limit -- without one, a file with
      # sixty tags would spend the whole outline column on chips and
      # leave no rows for the tasks they filter. Three rows is 72px of a
      # panel that has ~250 to give at the minimum window height.
      #
      # What is past the cap is not unreachable: Tab and Shift+Tab cycle
      # the whole vocabulary (`TaskList.step_filter`), and the lit chip
      # is drawn wherever it falls. That is the trade, stated: the mouse
      # reaches the first N tags, the keyboard reaches all of them.
      TASKS_CHIP_MAX_ROWS = 3

      # The panel's greys.
      #
      # The same values `FIND_LABEL`/`FIND_CHIP_OFF`/`FIND_CHIP_ON` hold,
      # and deliberately their own names rather than a reach across into
      # constants named for the find panel. That is the call
      # `app_todotxt.cr` makes about its six colours, for its reason: two
      # surfaces agreeing on a grey today is not the same fact as one
      # grey shared between them, and naming it once would assert a
      # relationship nobody has decided on. #173 is where the app's
      # chrome colours become themed, and it will want to move these
      # separately or together on purpose.
      TASKS_LABEL    = Raylib::GRAY
      TASKS_CHIP_OFF = Raylib::GRAY
      TASKS_CHIP_ON  = Raylib::BLACK

      # --- geometry ----------------------------------------------------
      #
      # Methods rather than ivars recomputed in `#update`, exactly as
      # `app_find.cr`'s are and for its reason: all of these are pure
      # functions of `PANEL_Y`/`@panel_h`/the tag vocabulary, so there is
      # no frame in which they can be stale -- including the frames
      # before the first `#update` runs at all, which is where
      # `#run_script`'s `click:x:y` steps read them from.

      def tasks_chips_y : Int32
        PANEL_Y + TASKS_HEADER_H
      end

      # Where the first task row sits.
      def tasks_list_top : Int32
        tasks_chips_y + tasks_chip_rows * (TASKS_CHIP_H + TASKS_CHIP_GAP) + TASKS_GAP
      end

      # How many rows fit between the chips and the bottom of the panel
      # `app_manifest.cr` declares.
      #
      # Bounded by `@panel_h`, not by `content_h`, for the render
      # harness's rule rather than taste: every drawn row is checked to
      # be *inside the panel* (`rules.cr`), so a list running to the
      # footer's edge would fail every scenario here at once on its last
      # row.
      def tasks_visible_rows : Int32
        {(PANEL_Y + @panel_h - tasks_list_top) // ROW_HEIGHT, 1}.max
      end

      # The chip layout, in one pass, yielded to whoever needs it.
      #
      # One method for the drawing *and* the hit test, which is the same
      # rule `#place_structured` is written under: a chip drawn by one
      # arithmetic and clicked by another is a control that responds
      # somewhere other than where it looks. Widths are measured rather
      # than fixed because a tag is whatever somebody typed, in a
      # proportional font.
      #
      # **The wrapping itself is `RaylibWidgets::ChipRow` since #184**,
      # and what is left here is exactly the part that knows about burl:
      # which chips there are, what a chip is called, how wide the panel
      # is, and where the row of them starts. The widget takes widths and
      # returns positions and a row index; the `y` is this method's,
      # because a row height is a number the widget has no other use for.
      # #183's tag editor is the second caller, which is what made the
      # move a boundary rather than a tidy-up.
      #
      # Wraps at the panel's right edge and stops after
      # `TASKS_CHIP_MAX_ROWS`; a chip is never split across two rows.
      private def each_tasks_chip(& : TaskList::Tag?, Int32, Int32, Int32 -> Nil) : Nil
        place_tasks_chips { |tag, x, y, w| yield tag, x, y, w }
        nil
      end

      # The same walk, keeping the widget's own answer about it -- how
      # many rows it took and how many chips the cap dropped.
      private def place_tasks_chips(& : TaskList::Tag?, Int32, Int32, Int32 -> Nil) \
         : RaylibWidgets::ChipRow::Placement
          filters = TaskList.filters(@tasks_tags)
          widths = filters.map do |tag|
            measure_text(TaskList.chip_label(tag), MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
          end
          RaylibWidgets::ChipRow.layout(widths,
            available: PANEL_X + @panel_w - TASKS_TEXT_X,
            gap: TASKS_CHIP_GAP, max_rows: TASKS_CHIP_MAX_ROWS) do |index, x, row, w|
            yield filters[index], TASKS_TEXT_X + x,
              tasks_chips_y + row * (TASKS_CHIP_H + TASKS_CHIP_GAP), w
          end
        end

      # How many rows of chips the current vocabulary actually takes --
      # at least one, so the list never rides up over an empty chip row
      # in a file with no tags at all (`all` is always drawn). The
      # at-least-one is `ChipRow::Placement`'s guarantee now rather than
      # this method's, and the second traversal that used to count the
      # rows a walk had just walked is gone with it.
      private def tasks_chip_rows : Int32
        place_tasks_chips { }.rows
      end

      # One task's coloured runs, placed, and cut off at the panel's
      # right edge.
      #
      # The truncation is the render harness's rule again: `rules.cr`
      # checks every drawn row's text box is inside the panel, and a task
      # line is prose rather than a note title -- it *will* be wider than
      # a 372px column. The tree solves the same problem with a scissor,
      # which clips the ink and leaves the manifest claiming a box that
      # runs off the edge; this list cuts the text instead, with
      # `Footer.truncate`'s `..` marking that it did, so what the
      # manifest reports and what reached the framebuffer are the same
      # string.
      #
      # Yielded rather than returned so the drawing and
      # `#tasks_tag_at` walk one placement, for `#each_tasks_chip`'s
      # reason: a token that was cut off is not clickable, because it is
      # not on screen.
      private def each_task_span(task_index : Int32, & : StyledSpan, Int32 -> Nil) : Nil
        return unless task = @tasks[task_index]?
        # This panel scans todotxt only (`#refresh_tasks!` says why), so
        # a markdown task cannot reach here; the guard is the type's,
        # not a live branch.
        return unless todo = task.todo
        right = PANEL_X + @panel_w
        x = TASKS_TEXT_X
        todo_spans(todo, @settings.font_size).each do |span|
          room = right - x
          return if room <= 0
          width = measure_text(span.text, span.size)
          if width > room
            cut = Footer.truncate(span.text, room) { |s| measure_text(s, span.size) }
            yield StyledSpan.new(cut, span.color, span.size), x unless cut.empty?
            return
          end
          yield span, x
          x += width
        end
      end

      # The tag under the pointer on a task row, or nil.
      #
      # `TaskList.tag_of_token` decides, which is the same method
      # `#todo_spans` colours with -- so the word drawn in project green
      # is exactly the word that filters to that project, and a `C++` or
      # an email address is neither in both places at once.
      private def tasks_tag_at(task_index : Int32, px : Int32) : TaskList::Tag?
        return nil unless task = @tasks[task_index]?
        # See `#each_task_span`: this panel never holds a markdown task.
        return nil unless todo = task.todo
        found = nil.as(TaskList::Tag?)
        each_task_span(task_index) do |span, x|
          next if found
          next unless px >= x && px < x + measure_text(span.text, span.size)
          found = TaskList.tag_of_token(todo, span.text)
        end
        found
      end

      # --- state: one committing path ----------------------------------
      #
      # Every change to the filter goes through `#set_tasks_filter!` and
      # every change to the list through `#refresh_tasks!`, from all four
      # surfaces that can make one: the chips (clicked or cycled), a tag
      # clicked inside a row, entering the mode, and an external reload.
      # The same "no back door" rule `build_actions` states, one level
      # down -- exactly as `app_settings.cr`'s `set_*!` methods are.

      # Rescan the file and rebuild the list.
      #
      # **Two scans when a filter is on, and that is deliberate.** The
      # unfiltered scan is what the tag vocabulary is derived from --
      # derive it from the filtered set and the chip row collapses to
      # whatever is currently selected, with no chip left to press to get
      # back out. The filtered scan goes through `Burl::Tasks#all`'s own
      # `project:`/`context:` arguments rather than a predicate written
      # here, so what a chip means is decided in exactly one place: that
      # reader documents at length why a `+project` is a parsed token and
      # not a `LIKE`, and a second opinion here would be the version that
      # matched `+FamilyDinner`.
      #
      # Affordable because this is a *view opening*, not a frame drawing.
      # `tasks.cr` prices the scan (single-digit milliseconds at burl's
      # stated scale, and filtering is cheaper than not) and says outright
      # that anything asking sixty times a second is asking wrong.
      # Nothing here is called from `#draw`.
      #
      # A fresh `Burl::Tasks` per call rather than an ivar: it holds
      # nothing but the `DB::Database`, and an ivar would be one more
      # thing `#reset_to!` has to remember to rebuild when the open file
      # changes -- which is the shape of bug this codebase keeps finding
      # by hand.
      private def refresh_tasks! : Nil
        reader = Burl::Tasks.new(@db.db)
        # Todotxt only, for now, and stated rather than inherited: since
        # #273 the reader also finds GFM `- [ ]` items in markdown
        # notes, but every row this panel draws goes through
        # `#todo_spans`' todotxt colouring and the `+tag` chip
        # machinery, none of which a markdown task participates in.
        # Listing them here as bare grey lines is a feature that
        # deserves its own drawing pass, not a side effect of a filter
        # default.
        all = reader.all(source: Burl::Tasks::FORMAT)
        @tasks_tags = TaskList.tags(all)
        # A filter naming a tag the file no longer has would leave a chip
        # lit over an empty list with nothing on screen explaining why.
        @tasks_filter = TaskList.surviving_filter(@tasks_filter, @tasks_tags)
        # `source:` on both, restating the paragraph above rather than
        # inheriting it (#469). `Tasks#all` defaults `source` to nil and
        # nil means *both* grammars, as its own comment says -- so these
        # two calls used to widen the universe that `all` above had
        # deliberately narrowed, and an adopted markdown checkbox
        # carrying `+burl` was hidden from "all" and appeared the moment
        # the `+burl` chip was lit. "All" and a filter of "all"
        # disagreed, in the direction that shows more.
        #
        # The comment above names this outcome while arguing against it
        # -- listing markdown tasks here is "a feature that deserves its
        # own drawing pass, not a side effect of a filter default" -- so
        # the disagreement was resolved towards the branch that had a
        # stated reason. `tasks-markdown-tag-filtered` is the frame that
        # holds it: without these two arguments it draws three rows, and
        # the extra one is *blank*, because a markdown task goes through
        # none of the `+tag` colouring the panel draws every row with.
        @tasks = case tag = @tasks_filter
                 in Nil then all
                 in TaskList::Tag
                   if tag.kind.project?
                     reader.all(project: tag.name, source: Burl::Tasks::FORMAT)
                   else
                     reader.all(context: tag.name, source: Burl::Tasks::FORMAT)
                   end
                 end
        @tasks_rows = TaskList.build(@tasks)
        # Back to the top on every change, exactly as
        # `#refresh_find_results!` does: the previous selection was an
        # index into a list that no longer exists, and keeping the number
        # would land on an unrelated task.
        @tasks_selected = 0
        @tasks_scroll.scroll_to(0)
        sync_tasks_selection!
      end

      # A highlighted task *is* its note being selected -- the tree
      # follows the list and everything downstream happens on its own,
      # because `#update` calls `#sync_body_to_selection!` once per frame
      # before dispatching any input. So the body pane shows the note the
      # highlighted task lives in without this file ever touching
      # `@body_editor`, which is the whole reason not to load the body
      # here.
      #
      # `TreeView#reveal`, not `#select_item`: a task arrives carrying a
      # bare `note_id` from a scan that never looked at the outline, and
      # `select_item` is documented to ignore an item buried inside a
      # collapsed parent -- which, in the demo tree as it opens, is most
      # of it.
      #
      # `Task#note_id` is a local rowid rather than a `stable_id`, which
      # is exactly what `TreeView` keys on, and exactly why a `Task` must
      # not be written into anything synced. A view is the one place that
      # number is the right one.
      private def sync_tasks_selection! : Nil
        return unless task = @tasks[@tasks_selected]?
        @tree.reveal(task.note_id)
      end

      private def move_tasks_selection(delta : Int32) : Nil
        return if @tasks.empty?
        @tasks_selected = stepped_selection(@tasks_selected, delta, @tasks.size)
        sync_tasks_selection!
      end

      private def set_tasks_filter!(tag : TaskList::Tag?) : Nil
        return if tag == @tasks_filter
        @tasks_filter = tag
        refresh_tasks!
      end

      private def step_tasks_filter!(delta : Int32) : Nil
        set_tasks_filter!(TaskList.step_filter(@tasks_filter, @tasks_tags, delta))
      end

      # Entering the mode.
      #
      # Clears the filter rather than restoring the last one, on
      # `#open_find!`'s argument: a preserved filter would open the panel
      # on a subset without anything having asked for it, and "every task
      # in the `.burl`" is what the door says it leads to.
      #
      # That is also what makes the filter safe by construction across
      # render scenarios: it lives nowhere but this object. `Settings`
      # has no field for it and `settings.json` is never written by
      # anything here, so a scenario that leaves a chip lit cannot leak
      # it into the next one even if `BURL_UI_SETTINGS` were shared --
      # which #166 checked rather than assumed, and so did this.
      private def open_tasks! : Nil
        @mode = Mode::Tasks
        @tasks_filter = nil
        refresh_tasks!
      end

      # Enter: go to where this task actually lives, with the caret on
      # it.
      #
      # This is the ticket's read-only stance made useful rather than
      # merely enforced. The aggregate never edits a task; it hands you
      # to the note that owns the line, in `EditBody`, at that line --
      # which is where #176 makes it completable, and where the note is
      # the only writer of its own text.
      #
      # `Task#line` is an index into `Blocks.split(body)` -- every line,
      # blanks counted -- and `TextEditor`'s rows are `text.split('\n')`,
      # which is the same split (`Blocks.split` is literally that call).
      # So this is the one number that crosses from the reader into the
      # editor, and it crosses into the *raw buffer*, never into the
      # read-only todotxt view, whose rows are `Todotxt.parse`'s output
      # with the blank lines dropped. Indexing that view by this number
      # is precisely the off-by-a-blank-line bug `Burl::Tasks` exists to
      # prevent.
      #
      # Clamped anyway: the scan and this keypress are two moments, and
      # a note that lost lines in between should move the caret to the
      # end rather than raise.
      private def open_selected_task! : Nil
        return unless task = @tasks[@tasks_selected]?
        navigate_to!(task.note_id)
        # `navigate_to!` returns early when the pane is already showing
        # this note, so the sync is asked for unconditionally -- it is a
        # no-op once the ids agree, and without it a script (whose steps
        # all run before the first frame) would move the caret in an
        # editor holding the previous note's text.
        sync_body_to_selection!
        return unless @tree.selected_row
        @mode = Mode::EditBody
        line = task.line.clamp(0, {@body_editor.line_count - 1, 0}.max)
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line, 0))
      end

      # --- input -------------------------------------------------------

      private def update_tasks : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["tasks-open"].call
          return
        end
        # `#key_repeated?` (ticket #32) rather than `.pressed?`, and
        # `follow!` re-armed on every repeat -- the pair `#update_find`
        # documents, for its reason: an arrow hands the view back to the
        # selection whether or not the selection can move, and a *held*
        # arrow has to keep handing it back or a wheel-scrolled list
        # watches the selection walk off the bottom edge.
        up = key_repeated?(Raylib::KeyboardKey::Up)
        down = key_repeated?(Raylib::KeyboardKey::Down)
        @tasks_scroll.follow! if up || down
        @actions["tasks-up"].call if up
        @actions["tasks-down"].call if down
        # Tab cycles the chips, as it does in the find panel. Shift+Tab
        # walks back, which find has no need of (three chips) and this
        # does: a vocabulary is as long as the file makes it, and cycling
        # forward through forty tags to reach the one before the current
        # is not a keyboard model.
        if Raylib::KeyboardKey::Tab.pressed?
          @actions[@shift_down.call ? "tasks-filter-prev" : "tasks-filter-next"].call
        end

        if @accel_down.call
          # Ctrl/Cmd+T again closes -- "a trigger that cannot undo itself
          # is one people press twice", the same half-of-one-binding
          # `#update_find` keeps for Ctrl+F.
          @actions["escape"].call if Raylib::KeyboardKey::T.pressed?
        end

        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
        wheel = Raylib.get_mouse_wheel_move
        # `@panes.tree.contains?`, not `mx < @tree_pane_width` alone
        # (#217, the same fix as `#update_find`'s identical wheel guard):
        # the old test carried no y bound, so a wheel over the footer's
        # left strip scrolled the task list underneath it. The pane's
        # height already ends at `content_h` (== `footer_y`), so asking
        # the rectangle closes that for free.
        @tasks_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && @panes.tree.contains?(mx, my)
      end

      # A click inside the outline column while the task list is up: a
      # chip, a tag inside a row, a row, or nothing.
      #
      # Reached through `App#handle_click` rather than from
      # `#update_tasks` directly, so a real mouse and `#run_script`'s
      # `click:x:y` land in the same place -- the one-router rule
      # `handle_click` states, and what lets a render scenario click a
      # chip at all.
      def handle_tasks_click(px : Int32, py : Int32) : Nil
        # Below the last drawable row is the footer, not more list. The
        # same guard `#handle_find_click` and `#handle_tree_click` carry,
        # for the same reason: the rows are virtualised, so without it a
        # press on the save-state text resolves to a scrolled-past task
        # nobody can see.
        return if py >= footer_y
        if py >= tasks_chips_y && py < tasks_list_top
          each_tasks_chip do |tag, x, y, w|
            next unless px >= x && px < x + w && py >= y && py < y + TASKS_CHIP_H
            set_tasks_filter!(tag)
            return
          end
          return
        end
        return if py < tasks_list_top
        row_index = @tasks_scroll.offset + (py - tasks_list_top) // ROW_HEIGHT
        return unless row = @tasks_rows[row_index]?
        # A note header is a label, not a row: clicking one does nothing
        # rather than selecting whatever happens to be under it. (Not
        # "navigate to that note" either -- the row below it already
        # does that by being selected, and a header that navigated would
        # be a second, quieter way to leave this panel.)
        return unless index = row.task_index
        # A tag inside the row wins over the row itself, which is the
        # gesture rule ticket #17 already established for the body pane:
        # a click on a link follows it, anything else in the same
        # rectangle means the ordinary thing. Selecting the task *and*
        # filtering would be two outcomes from one press.
        if tag = tasks_tag_at(index, px)
          set_tasks_filter!(tag)
          return
        end
        @tasks_selected = index
        sync_tasks_selection!
      end

      # --- drawing -----------------------------------------------------

      # The outline column, as the task list: header, chips, and the
      # tasks grouped under the note each lives in.
      #
      # Populates `@drawn_rows` exactly as the tree's own row loop and
      # the find panel do, because for this frame these *are* the rows
      # the outline column drew -- the manifest's contract is "what was
      # actually drawn", and a frame reporting the tree's rows would be
      # describing a pane that is not on screen.
      private def draw_tasks_panel : Nil
        @drawn_rows.clear
        draw_tasks_header
        draw_tasks_chips
        draw_tasks_rows
      end

      private def draw_tasks_header : Nil
        y = PANEL_Y + (TASKS_HEADER_H - MENU_FONT_SIZE) // 2
        draw_text(TaskList.header(@tasks.size), TASKS_TEXT_X, y, MENU_FONT_SIZE, TASKS_LABEL)
        hint_w = measure_text(TaskList::HINT, MENU_FONT_SIZE)
        draw_text(TaskList::HINT, PANEL_X + @panel_w - hint_w, y, MENU_FONT_SIZE, TASKS_LABEL)
      end

      # The chips, drawn the way the find panel's and the footer's are: a
      # filled band for the active one rather than an outlined box for
      # each. `draw_rectangle_lines` is the thin primitive HANDOFF.md
      # records rasterising differently between hardware GL and llvmpipe,
      # and a filled band is already this app's word for "this is the
      # active one" everywhere else.
      private def draw_tasks_chips : Nil
        each_tasks_chip do |tag, x, y, w|
          lit = tag == @tasks_filter
          Raylib.draw_rectangle(x, y, w, TASKS_CHIP_H, HIGHLIGHT) if lit
          draw_text(TaskList.chip_label(tag), x + TASKS_CHIP_PAD,
            y + (TASKS_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
            lit ? TASKS_CHIP_ON : TASKS_CHIP_OFF)
        end
      end

      # The list: a note title per group, then that note's tasks, on one
      # `ROW_HEIGHT` grid, virtualised through the same
      # `RaylibWidgets::Scrollbar` the tree, the body pane and the find
      # panel use.
      #
      # A task row is drawn with `#todo_spans` -- the body pane's own
      # renderer -- rather than as one flat string, so a task looks the
      # same in the aggregate as it does in the note it came from. That
      # is not decoration: the `[ ]`/`[x]` box is how a completed task is
      # told apart at a glance in a list that deliberately shows both.
      private def draw_tasks_rows : Nil
        rows = @tasks_rows
        if rows.empty?
          draw_text(TaskList.empty_text(@tasks_filter), TASKS_TEXT_X, tasks_list_top,
            @settings.font_size, TASKS_LABEL)
          return
        end

        keep = rows.index { |r| r.task_index == @tasks_selected }
        each_visible_list_row(rows, @tasks_scroll, tasks_list_top, tasks_visible_rows, keep) do |row, _i, y|
          unless index = row.task_index
            # A note header, in the app's fixed chrome size rather than
            # the document font: it is a label about the list, not an
            # item in it. Same call `#draw_find_results` makes about its
            # section headers, and the same consequence -- it is not a
            # `DrawnRow`, so `rows N` in an expectations file counts
            # tasks and not headings.
            draw_text(row.text, TASKS_TEXT_X, y, MENU_FONT_SIZE, TASKS_LABEL)
            next
          end
          selected = index == @tasks_selected
          Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, HIGHLIGHT) if selected
          drawn = ""
          width = 0
          each_task_span(index) do |span, x|
            draw_text(span.text, x, y, span.size, span.color)
            drawn += span.text
            width = x + measure_text(span.text, span.size) - TASKS_TEXT_X
          end
          @drawn_rows << DrawnRow.new(
            index: index, depth: 0, marker: "", title: drawn,
            text: drawn, selected: selected, rendered_as: "text",
            text_x: TASKS_TEXT_X, text_y: y,
            text_w: width, text_h: @settings.font_size,
            band_x: PANEL_X, band_y: y - 2, band_w: @panel_w, band_h: ROW_HEIGHT,
            # A task row is a flat hit, not a tree node: it has no
            # expansion marker (`marker: ""` above), so it has no slot
            # either. `nil` rather than a zero rect, for the reason the
            # field's comment in `app_draw.cr` gives -- an empty
            # rectangle at the origin is a claim, and a false one.
            # `app_find.cr`'s results take the identical three values for
            # the identical reasons.
            slot: nil,
            # No slot, so nothing painted into one.
            slot_paint: "none",
            # ...and no icon reported, for a reason of its own rather
            # than by extension: a row here is a todo.txt *line*, and the
            # `notes.icon` that could decorate it belongs to the note the
            # line came out of, not to the line. Reporting the note's
            # would be reporting an icon this panel never paints, which
            # is exactly the manifest/pixels disagreement `DrawnRow`
            # exists to make impossible.
            icon: nil)
        end
      end
    end
  end
end
