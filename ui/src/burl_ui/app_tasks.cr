require "raylib-cr"
require "raylib-widgets/chip_row"
require "./app"
require "./task_list"
require "./tasks_feature"
require "./virtual_note"

module Burl
  module UI
    # The top-level task list (ticket #180), re-based on a virtual note
    # (#495, #442; ADR-0041): every todo.txt task in the `.burl`, or one
    # `+project`'s or `@context`'s share of them, drawn **in the main
    # pane** as a note that is not a row, through the same three lenses
    # a todotxt note has. The raylib-free halves are `virtual_note.cr`
    # (the note, the reference, the source) and `task_list.cr` (the tag
    # vocabulary and the chip rules); the reader underneath is
    # `Burl::Tasks` (#179); the writer is `Burl::TaskWrite`.
    #
    # ## What this is now, and what it used to be
    #
    # This file used to argue at length for a *mode replacing the
    # outline column* -- Find's shape -- as the cheapest of three
    # honest options, and against "a pane, replacing what the body
    # shows" on one invariant: the body pane is the view of the
    # selection, and `#sync_body_to_selection!` is the single place
    # keeping those two agreeing. ADR-0041 §2 answers that objection
    # rather than dodging it. The selection is untouched and that
    # method still does exactly what it did; a held reference is a
    # **third state of the body pane** beside "a selected note" and
    # "nothing", tested before `@body_note_id` in `#draw_body_pane` and
    # `#structured_body_lines`, and released without a reload because
    # the buffer never went anywhere. The outline column is the tree
    # again, which is what "display as a note" (#442, Paul 2026-09-07)
    # asked for.
    #
    # The two identity objections the old header carried -- a synthetic
    # tree row that spreads a guard to a dozen verbs, and a `notes` row
    # that migrates, hashes, syncs and disagrees with what it views --
    # still hold and are now ADR-0041 §1. Nothing here has an id, a tree
    # position or a table.
    #
    # ## The header is permanent; the chips are a tenant
    #
    # Above the lenses the pane draws one header: the title and count
    # (`TASKS - 12`), the lens row, and the tag chips. The title and the
    # lens row are W4's results header and stay. **The chip row is a
    # tenant** (burl-41, 2026-09-10): note 81 §3 decided that filters
    # live in the CONTEXT pane, and #497 moves them into
    # `context.filters`. That eviction has to be *deleting a call*, so
    # the chips share no state with the rest of the header -- they are
    # `#draw_virtual_chips` and one arm of `#handle_virtual_click`, and
    # the header's height simply stops counting their rows.
    #
    # ## The header is outside the structured flow, deliberately
    #
    # The lenses are `#matrix_lines`, `#calendar_lines` and a list
    # producer here, and the first two hand back a *viewport* whose row
    # 0 is drawn at `#body_text_top` (`MatrixLayout#lines`'s own rule).
    # `#matrix_cell_at` and `#handle_calendar_wheel` resolve a pixel
    # against that grid by subtracting `#body_text_top`. So the header
    # cannot be rows *inside* the structured lines -- every hit test in
    # both lenses would be off by its height -- and is instead a band
    # the pane reserves above them, the way `#rich_toolbar_reserved?`
    # reserves the rich toolbar: `#body_text_top` moves down by
    # `#virtual_header_rows` and every consumer of it is correct for
    # free.
    #
    # ## Writes go through the address, never through a buffer
    #
    # `#toggle_todo!` and `#assign_matrix_task!` edit the note on screen
    # through `@body_editor`. While a reference is shown they branch
    # here, and here the write is `Burl::TaskWrite`: the line's own
    # address and text, verified against the note as it is *now*, one
    # line rewritten, merged against the version that was read. A
    # `Stale` answer writes nothing, says so in the header, and re-runs
    # the source, because the list is provably showing a line the note
    # no longer has. ADR-0041 §4 carries the argument; `task_write_spec.cr`
    # shows the guard firing.
    #
    # ## Per-tag views
    #
    # Unchanged from #180: `all`, then one chip per `+project` and
    # `@context` in the file, reached by a click on a chip, Tab/Shift+Tab,
    # and a click on a tag token inside a listed task. There is still no
    # named action per tag, for `build_actions`' reason (an open set that
    # grows as people type), so the table keeps its stepping verbs.
    @[Part("window")]
    class App
      # The header's title row, one row tall, at the top of the pane.
      TASKS_HEADER_H = ROW_HEIGHT
      # The chip row, and the air around each block. The same numbers
      # `FIND_CHIP_*` uses, because this is the same control: chips are
      # one row of small labels with exactly one lit.
      TASKS_CHIP_H   = 20
      TASKS_CHIP_PAD =  6
      TASKS_CHIP_GAP =  4
      TASKS_GAP      =  6

      # How many rows of chips the vocabulary may wrap onto before the
      # rest are keyboard-only. Three rows is 72px of a pane that has
      # ~250 to give at the minimum window height; Tab and Shift+Tab
      # reach every tag past the cap (`TaskList.step_filter`).
      TASKS_CHIP_MAX_ROWS = 3

      # The header's greys. The same values `find_label_color`/`find_chip_off_color`/
      # `find_chip_on_color` hold, and deliberately their own names: two
      # surfaces agreeing on a grey today is not the same fact as one
      # grey shared between them (#173 is where these become themed).
      #
      # **Four, not three: `tasks_chip_dim_color` below belongs to this set**
      # and is named here so #173 cannot theme the chip row and leave
      # one of its states behind. A themed palette that gave `OFF` and
      # `DIM` the same value would silently undo #498 -- see there for
      # why those two being distinguishable *is* the feature.
      private def tasks_label_color : Raylib::Color
        Chrome.hint
      end

      private def tasks_chip_off_color : Raylib::Color
        Chrome.hint
      end

      private def tasks_chip_on_color : Raylib::Color
        Chrome.ink
      end

      # A lens chip that cannot do anything -- #498, Paul 2026-09-10.
      #
      # **A third grey rather than `tasks_chip_off_color` again**, and that
      # is the whole point of the constant: "off" and "unavailable"
      # drawn the same colour would be two states in one picture,
      # which is the defect this greying exists to remove rather than
      # a way to implement it. `LIGHTGRAY` is 200,200,200 against
      # `GRAY`'s 130 (`theme.cr`'s ramp), so the difference survives a
      # photograph.
      private def tasks_chip_dim_color : Raylib::Color
        Chrome.faint
      end

      # What the header says when the last write was refused. ASCII,
      # for `task_list.cr`'s reason.
      TASKS_STALE_NOTICE = "line moved - list re-read"

      # --- the reference ------------------------------------------------
      #
      # `@references` is every handle this session holds and `@shown` is
      # the one in the main pane. Both are declared in `app.cr`'s
      # initializer and cleared by `#reset_to!`; #497 lists the first in
      # the CONTEXT pane. In this wave there is one member -- the task
      # list's -- and the list exists so that the SEARCHES section has
      # something to list rather than a second mechanism.

      # Is the main pane drawing a virtual note this frame? The predicate
      # `app_manifest.cr` declares `body.results` on (ADR-0041 §2).
      def virtual_note_shown? : Bool
        !@shown.nil?
      end

      def shown_reference : VirtualNote::Reference?
        @shown
      end

      # The todo.txt document the lenses lay out: the virtual note's
      # while one is shown, the buffer's otherwise. Every hit test in
      # `app_matrix.cr` and `app_calendar.cr` asks this rather than
      # `#body_text`, so the grid a click is resolved against is the
      # grid that was drawn.
      private def structured_source : String
        (ref = @shown) ? ref.note.source : body_text
      end

      # The task list's own reference: found, or made on first use.
      private def tasks_reference : VirtualNote::Reference
        @references.find { |r| r.source.is_a?(VirtualNote::TaskSource) } ||
          begin
            ref = VirtualNote::Reference.open(VirtualNote::TaskSource.new(@tasks_filter), @db.db)
            @references << ref
            ref
          end
      end

      # --- geometry: the header -----------------------------------------
      #
      # Methods rather than ivars, for `app_find.cr`'s reason: pure
      # functions of the pane and the vocabulary, so there is no frame in
      # which they can be stale -- including the frames before the first
      # `#update`, where `#run_script`'s `click:x:y` reads them.

      def virtual_header_top : Int32
        TEXT_TOP + note_find_inset
      end

      # The lens row, under the title. Its own row rather than the title
      # row's right edge: at the goldens' 200px pane the three labels
      # and `TASKS - 12  esc  enter` overlap, and a control drawn over a
      # label is neither.
      def virtual_lens_y : Int32
        virtual_header_top + TASKS_HEADER_H
      end

      def virtual_chips_y : Int32
        virtual_lens_y + TASKS_CHIP_H + TASKS_CHIP_GAP
      end

      # The header's height in pixels: the title row, the lens row, the
      # chip rows, and the air under them.
      private def virtual_header_h : Int32
        TASKS_HEADER_H + (1 + virtual_chip_rows) * (TASKS_CHIP_H + TASKS_CHIP_GAP) + TASKS_GAP
      end

      # ...and in `ROW_HEIGHT` rows, rounded up, which is what
      # `#body_text_top` and `#body_visible_rows` subtract. Zero when no
      # reference is shown, so every other frame is unmoved.
      def virtual_header_rows : Int32
        return 0 unless virtual_note_shown?
        (virtual_header_h + ROW_HEIGHT - 1) // ROW_HEIGHT
      end

      # The header's left edge and width: the text column the lenses
      # draw in, so the title lines up with the rows under it.
      private def virtual_header_x : Int32
        body_text_x
      end

      private def virtual_header_w : Int32
        @body_pane_x + @body_pane_width - virtual_header_x
      end

      # The chip layout, in one pass, yielded to whoever needs it -- the
      # drawing *and* the hit test walk this one placement, which is
      # `#place_structured`'s rule: a chip drawn by one arithmetic and
      # clicked by another responds somewhere other than where it looks.
      # `RaylibWidgets::ChipRow` does the wrapping (#184).
      private def each_virtual_chip(& : TaskList::Tag?, Int32, Int32, Int32 -> Nil) : Nil
        place_virtual_chips { |tag, x, y, w| yield tag, x, y, w }
        nil
      end

      private def place_virtual_chips(& : TaskList::Tag?, Int32, Int32, Int32 -> Nil) \
         : RaylibWidgets::ChipRow::Placement
          filters = TaskList.filters(@tasks_tags)
          widths = filters.map do |tag|
            measure_text(TaskList.chip_label(tag), MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
          end
          RaylibWidgets::ChipRow.layout(widths,
            available: virtual_header_w,
            gap: TASKS_CHIP_GAP, max_rows: TASKS_CHIP_MAX_ROWS) do |index, x, row, w|
            yield filters[index], virtual_header_x + x,
              virtual_chips_y + row * (TASKS_CHIP_H + TASKS_CHIP_GAP), w
          end
        end

      # At least one, which is `ChipRow::Placement`'s guarantee: `all` is
      # always drawn.
      private def virtual_chip_rows : Int32
        # The chips are the task list's (#180); a search reference (#496)
        # has no tag vocabulary and its header is one row shorter.
        return 0 unless virtual_chips?
        place_virtual_chips { }.rows
      end

      private def virtual_chips? : Bool
        (ref = @shown) ? ref.source.is_a?(VirtualNote::TaskSource) : false
      end

      # The lens row's three labels, left to right on their own row, in
      # `CONTEXT_MENU_VIEWS`' order. Yielded the same way the chips are
      # and for the same reason. The labels are
      # `#context_menu_view_label`'s words without its `[x]` marker; the
      # lit one is drawn as a band, which is this app's word for "the
      # active one" everywhere else.
      private def each_virtual_lens(& : String?, Int32, Int32, Int32 -> Nil) : Nil
        x = virtual_header_x
        CONTEXT_MENU_VIEWS.each do |view|
          label = view || CONTEXT_MENU_VIEW_LIST
          w = measure_text(label, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
          yield view, x, virtual_lens_y, w
          x += w + TASKS_CHIP_GAP
        end
      end

      # Can this lens do anything with what the reference is holding?
      #
      # #498, decided by Paul on 2026-09-10 on section 14 Q3's own
      # logic read the other way round: **a control that cannot change
      # what you see should say so.** Q3 greys the context-lines
      # control when the kinds are tasks alone; this is its mirror --
      # the matrix and the calendar lay out a task projection, and a
      # reference with nothing in that layout has nothing to put in
      # either of them.
      #
      # The list is always available, which is not a special case but
      # the reason the rule is safe: greying every lens would leave
      # somebody who reached the matrix with no chip left to press to
      # get back out of it.
      #
      # **Scoped to "the lens would lay out nothing", not to "the pane
      # would look empty"** -- Paul declined the wider version. A task
      # search with no *dated* tasks still has tasks the calendar is
      # the right lens for; its empty month is #478's problem and not
      # this predicate's.
      #
      # The case that will look like a bug later, so it is written
      # down here: with `#hide_completed_tasks?` on and every task
      # done, the pane draws nothing and these chips stay **live**.
      # That is correct. Hiding is applied inside the lens producers,
      # not to `#tasks`, so the projection is not empty -- and the
      # chips are exactly how somebody gets to a lens that would show
      # them what is hidden. It is the wider rule, and it was
      # declined.
      #
      # It reads the projection rather than asking whether the
      # reference is a search, so the task list with no tasks greys
      # too. That is one rule instead of two, which is what Paul asked
      # for, and it is the reason the `tasks-none` golden moves.
      # ## `#lens?`, not `#empty?`, and the widening is why
      #
      # This asked `!ref.note.empty?` when it was written, and that was
      # the right question for one day. `lane-projection` then widened
      # `#tasks` to every drawn task line and put the hit test in
      # `#lens?`, so **"the projection" acquired two meanings**: the
      # addressable set, which is what `#empty?` reports, and the set
      # the matrix and calendar actually lay out, which is what they
      # skip through `#virtual_lens_index?`.
      #
      # Asking the first one let the second be empty with the chips
      # lit. Measured: a `kinds=[body]` search over a todotxt note
      # gives `tasks=2, empty?=false, lens_visible=0` -- two
      # addressable rows, nothing the matrix would draw, and a live
      # chip promising otherwise. That is the exact failure this
      # predicate exists to prevent, reintroduced underneath it by a
      # change to what its input meant.
      #
      # So it asks the producers' own question. O(n) per chip and n is
      # the drawn rows, which is the same order the frame already
      # costs.
      private def lens_available?(ref : VirtualNote::Reference, view : String?) : Bool
        return true if view.nil?
        (0...ref.note.count).any? { |index| ref.note.lens?(index) }
      end

      # --- state: one committing path ----------------------------------
      #
      # Every change to the filter goes through `#set_tasks_filter!` and
      # every change to the list through `#refresh_references!`, from
      # every surface that can make one: the chips (clicked or cycled), a
      # tag clicked inside a row, entering the mode, a write this pane
      # made, and an external reload. The same "no back door" rule
      # `build_actions` states, one level down.

      # Rescan the file and rebuild every reference.
      #
      # **Two scans when a filter is on, and that is deliberate.** The
      # unfiltered scan is what the tag vocabulary is derived from --
      # derive it from the filtered set and the chip row collapses to
      # whatever is currently selected, with no chip left to press to get
      # back out. The filtered scan is `TaskSource#build`'s, through
      # `Burl::Tasks#all`'s own `project:`/`context:` arguments, so what a
      # chip means is decided in exactly one place.
      #
      # Todotxt only (`source: FORMAT`), restated here rather than
      # inherited (#469): `VirtualNote#source` cannot carry a markdown
      # task at all, and the vocabulary must be derived from the same
      # universe the list is.
      #
      # Affordable because this is a view opening, a write, or an
      # external change -- never a frame. `tasks.cr` prices the scan at
      # single-digit milliseconds and says outright that anything asking
      # sixty times a second is asking wrong.
      #
      # While `TasksFeature` is off (plan 2052 S1) the task list's own
      # reference is never made, because it is made here as well as in
      # `#open_tasks!`, and SEARCHES would list it as "TASKS". The other
      # references, searches and saved views, refresh as before.
      private def refresh_references! : Nil
        unless TasksFeature.on?
          @references.each(&.refresh!(@db.db))
          seed_smart_views!
          return
        end
        all = Burl::Tasks.new(@db.db).all(source: Burl::Tasks::FORMAT)
        @tasks_tags = TaskList.tags(all)
        # A filter naming a tag the file no longer has would leave a chip
        # lit over an empty list with nothing on screen explaining why.
        @tasks_filter = TaskList.surviving_filter(@tasks_filter, @tasks_tags)
        ref = tasks_reference
        ref.retarget!(VirtualNote::TaskSource.new(@tasks_filter), @db.db)
        @references.each { |other| other.refresh!(@db.db) unless other.same?(ref) }
        # #500: the file's kept views join the references here, so a
        # drain that brought one appears and one that removed one leaves.
        seed_smart_views!
        # `@tasks` mirrors the shown note's tasks for the manifest's
        # `tasks` block, which reads it by name.
        #
        # **`#tasks`, not `#hit_count`, and safe because of `ref`.**
        # Since `lane-projection` those two are different questions --
        # the addressable set against the hits. This `ref` is
        # `#tasks_reference` and never a search reference, so for it
        # they coincide and either would do. It is the guard above,
        # not this line, that makes that true.
        @tasks = ref.note.tasks
        # Clamped rather than reset: a write from this pane re-runs the
        # source, and the highlight staying on the task that was just
        # ticked is what makes ticking two in a row a gesture. A filter
        # change resets it itself (`#set_tasks_filter!`).
        @tasks_selected = @tasks.empty? ? 0 : @tasks_selected.clamp(0, @tasks.size - 1)
      end

      # Counted over the shown reference's tasks, which `#open_selected_task!`
      # indexes, rather than `@tasks`: that is only the task list's, and is
      # empty while `TasksFeature` is off (plan 2052 S1), which would leave
      # the arrows dead in a search's results.
      private def move_tasks_selection(delta : Int32) : Nil
        count = (@shown.try(&.note.tasks) || @tasks).size
        return if count == 0
        @tasks_selected = stepped_selection(@tasks_selected, delta, count)
        # Keep the highlighted row on screen, on the list lens. `follow`
        # arms on a *change* of index, so a held arrow keeps handing the
        # view back to the selection (`#update_find`'s pair).
        if line = virtual_line_of(@tasks_selected)
          @body_scroll.follow(line)
        end
      end

      private def set_tasks_filter!(tag : TaskList::Tag?) : Nil
        return if tag == @tasks_filter
        @tasks_filter = tag
        # Back to the top on every change, exactly as
        # `#refresh_find_results!` does: the previous selection was an
        # index into a list that no longer exists, and keeping the
        # number would land on an unrelated task.
        @tasks_selected = 0
        @body_scroll.scroll_to(0)
        refresh_references!
      end

      private def step_tasks_filter!(delta : Int32) : Nil
        set_tasks_filter!(TaskList.step_filter(@tasks_filter, @tasks_tags, delta))
      end

      # Entering the mode: Ctrl/Cmd+T, or the File menu's "Tasks" row.
      #
      # Clears the filter rather than restoring the last one, on
      # `#open_find!`'s argument: a preserved filter would open the note
      # on a subset without anything having asked for it, and "every
      # task in the `.burl`" is what the door says it leads to. The
      # *lens* is kept, because it is the reference's and a reference
      # survives being hidden -- that is note 81 §3's "something holds
      # them, rather than the pane remembering".
      #
      # Does nothing while `TasksFeature` is off (plan 2052 S1), so
      # Ctrl/Cmd+T opens nothing and no "TASKS" reference is made.
      private def open_tasks! : Nil
        return unless TasksFeature.on?
        @tasks_filter = nil
        @tasks_selected = 0
        @virtual_notice = nil
        refresh_references!
        show_reference!(tasks_reference)
      end

      # Put a reference in the main pane and give it the keyboard.
      private def show_reference!(ref : VirtualNote::Reference) : Nil
        # The pane shows one thing: plan 369 slice 3's Updates view goes.
        close_updates!
        close_to_accept_page!
        @shown = ref
        @mode = Mode::Tasks
        # The pane's scroll and the matrix's four cells are about *this*
        # document now -- `#sync_body_to_selection!`'s three resets, on
        # its terms, because the pane is showing something else.
        @body_scroll.scroll_to(0)
        reset_matrix_scroll!
        reset_calendar_view!
      end

      # Take it out of the pane. The reference is still held (#497
      # lists it); only the display changes, and the buffer the
      # selection loaded underneath is drawn again without a reload.
      def hide_reference! : Nil
        return unless @shown
        @shown = nil
        @virtual_notice = nil
        @body_scroll.scroll_to(0)
        reset_matrix_scroll!
        reset_calendar_view!
        @mode = Mode::Tree if @mode == Mode::Tasks
      end

      # Removable, like an attachment (note 81 §3): created by an act,
      # listed, explicitly removed. #497's `x` calls this.
      def remove_reference!(ref : VirtualNote::Reference) : Nil
        hide_reference! if @shown.same?(ref)
        @references.delete(ref)
        # The drawer's one transient (#507) is a reference like any
        # other while it lives; removed here -- SEARCHES' `x` -- the
        # drawer's slot is empty again, or the next Enter would retarget
        # a handle nothing lists.
        @search_transient = nil if @search_transient.same?(ref)
      end

      # Enter: go to where this task actually lives, with the caret on
      # it. The reference is hidden, not removed -- "results survive a
      # jump" -- and the buffer arrives through the ordinary
      # `#navigate_to!` chain.
      #
      # `Task#line` is an index into `Blocks.split(body)` and
      # `TextEditor`'s rows are `text.split('\n')`: the same split, so
      # this is the one number that crosses from the reader into the
      # editor, and it crosses into the raw buffer. Clamped anyway: the
      # scan and this keypress are two moments.
      private def open_selected_task! : Nil
        return unless ref = @shown
        return unless task = ref.note.task(@tasks_selected)
        hide_reference!
        navigate_to!(task.note_id)
        # `navigate_to!` returns early when the pane is already showing
        # this note, so the sync is asked for unconditionally -- a no-op
        # once the ids agree, and without it a script (whose steps all
        # run before the first frame) would move the caret in an editor
        # holding the previous note's text.
        sync_body_to_selection!
        return unless @tree.selected_row
        @mode = Mode::EditBody
        line = task.line.clamp(0, {@body_editor.line_count - 1, 0}.max)
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line, 0))
      end

      # --- writes ---------------------------------------------------------

      private def virtual_today : String
        TODAY_OVERRIDE || Time.local.to_s("%Y-%m-%d")
      end

      # `#toggle_todo!`'s virtual arm: tick or un-tick the `index`-th
      # line of the shown note, where it lives.
      def toggle_virtual_task!(index : Int32) : Nil
        return unless ref = @shown
        return unless task = ref.note.task(index)
        return unless address = ref.note.address(index)
        result = Burl::TaskWrite.new(@notes).complete(address, !task.todo!.done, virtual_today,
          infer_creation: TODAY_OVERRIDE.nil?)
        record_ticked_todo_line!(address.note_id, result)
        after_virtual_write!(result, address)
      end

      # `#assign_matrix_task!`'s virtual arm: a quadrant drag on the
      # shown note. The same address, the same guard, and the reason the
      # guard exists (#442): a drag through a stale line index rewrites
      # the wrong task's `ike:` pair.
      def assign_virtual_task!(index : Int32, quadrant : String) : Nil
        return unless ref = @shown
        return unless address = ref.note.address(index)
        result = Burl::TaskWrite.new(@notes).assign(address, quadrant)
        after_virtual_write!(result, address)
      end

      # What every write ends in.
      #
      # `Written`: the `.burl`'s lean tail is stale exactly as it is
      # after any other write, so the tail autosaver is told; and if the
      # note is the one loaded in `@body_editor`, the buffer is reloaded
      # through the same path ADR-0015's second writer takes, so the
      # pane under the reference is not left describing text the file
      # no longer has. `Stale`: nothing was written and the header says
      # why. Either way the source re-runs, because the note this pane
      # holds is a reading and the file just moved.
      private def after_virtual_write!(result : Burl::TaskWrite::Result,
                                       address : Burl::LineAddress) : Nil
        case result.status
        in .written?
          @virtual_notice = nil
          @tail_autosaver.edited
          reload_note_after_virtual_write!(address.note_id)
        in .stale?
          @virtual_notice = TASKS_STALE_NOTICE
        in .unchanged?, .missing?
          @virtual_notice = nil
        end
        refresh_references!
      end

      # The tree's snapshot and, if it is the loaded note, the buffer --
      # `#reload_from_disk!`'s middle, for one note this pane just wrote.
      # Never in `EditBody`: a shown reference and an editing caret are
      # mutually exclusive by construction (`#show_reference!` sets the
      # mode), so there is no unsaved buffer to flush first.
      private def reload_note_after_virtual_write!(note_id : Int64) : Nil
        selected_id = @tree.selected_row.try(&.item.id)
        @tree.replace_items(@notes.all)
        @tree.reveal(selected_id) if selected_id
        # Not over a dirty buffer (plan 285, note 400): outside the editor
        # one is a Tree-mode edit whose flush a held lock deferred. The
        # autosave's flush merges it against its base (#270), so this
        # write's line survives and a diverged merge rebuilds the buffer.
        reload_body_from_tree! if note_id == @body_note_id && !editing_body? && !@body_autosaver.dirty?
      end

      # --- the lenses -----------------------------------------------------

      # The shown note as `Array(StyledLine)`: what `#structured_body_lines`
      # answers while a reference is up, and what every hit test walks.
      #
      # Memoised on a key rather than through `BodyMemo`, which decides
      # validity from an editor's line objects and there is no editor
      # here. The key names everything a line reads: the note object
      # (a refresh makes a new one), the lens, the font, the pane, the
      # #332 and #374 viewport state, the highlight, and the palette --
      # `#structured_body_lines`' own list, minus the buffer.
      #
      # **#498's document arm adds no term, and that is checked rather
      # than assumed.** `#results_lines` reads the document, the font,
      # the palette and the dropped-notes count. The first rides on
      # `ref.note`, so `object_id` covers it — a refresh makes a new
      # note and therefore a new document. The middle two are already
      # here. The last is derived *from* the document inside
      # `#results_dropped`, so it cannot change while `object_id` does
      # not. Anything the results arm later reads from outside that
      # set has to join this tuple, and the failure if it does not is
      # a pane showing a document that is no longer true, which looks
      # exactly like one that is.
      private def virtual_lines(ref : VirtualNote::Reference) : Array(StyledLine)
        key = {ref.note.object_id, ref.lens, @settings.font_size, @body_pane_width,
               Palette.generation, hide_completed_tasks?, body_visible_rows,
               matrix_scroll_offsets, calendar_month_key, calendar_agenda_offset,
               @tasks_selected, results_conflicts_key}
        if (memo = @virtual_memo) && memo[0] == key
          return memo[1]
        end
        rows = [] of Int32?
        lines = case ref.lens
                when MATRIX_VIEW then matrix_lines(ref.note.source)
                when CALENDAR_VIEW
                  # #478's surface, exactly as it stands: the calendar
                  # arm renders the aggregate through the same producer
                  # a single note uses, and its content problem ("no
                  # useful data, cannot reach a task") is #478's, not
                  # the aggregate's. A reader diagnosing this arm is
                  # diagnosing #478.
                  calendar_lines(ref.note.source)
                else
                  # The list lens has two producers, and which one runs
                  # is decided by what the reference is holding (#498).
                  # A search reference carries a `Document` and draws
                  # as a *document* -- per-note sections, real line
                  # numbers, context lines. A task reference has none
                  # and draws as the list it always did.
                  #
                  # The matrix and calendar arms above are deliberately
                  # outside this choice: they lay out the task
                  # projection, which a search reference has too, so a
                  # task search through the calendar is exactly the
                  # thing note 81 §3 says this design buys.
                  if document = ref.document
                    results_lines(document, ref.note.tasks)
                  else
                    virtual_list_lines(ref.note, rows)
                  end
                end
        @virtual_rows = rows
        @virtual_memo = {key, lines}
        lines
      end

      # The list lens: a note title per section, then that note's tasks
      # through `#todo_spans` -- the body pane's own renderer, with the
      # task's index baked into its checkbox, so a tick here is the same
      # `todo-toggle:N` action a tick in a note is. `rows` receives one
      # entry per emitted line: the task index, or nil for a header. A
      # task that wrapped owns every row it took, so a click on its
      # second line -- where a long task's tags usually are -- is a
      # click on that task; `#virtual_line_of` answers the first.
      private def virtual_list_lines(note : VirtualNote, rows : Array(Int32?)) : Array(StyledLine)
        size = @settings.font_size
        lines = [] of StyledLine
        # `#empty?` is the *addressable* set, which since
        # `lane-projection` is not the same question as "are there
        # hits". Safe here because of the caller: `#virtual_lines`
        # only reaches this producer when `ref.document` is nil, so
        # this only ever sees a `TaskSource` note, where the two
        # coincide. A document goes to `#results_lines` instead.
        if note.empty?
          lines << StyledLine.new([StyledSpan.new(TaskList.empty_text(@tasks_filter), tasks_label_color, size)], 0)
          rows << nil
          return lines
        end
        note.sections.each do |section|
          # A note header, in the app's chrome size: a label about the
          # list, not an item in it.
          lines << StyledLine.new([StyledSpan.new(section.title, tasks_label_color, MENU_FONT_SIZE)], 0)
          rows << nil
          section.range.each do |index|
            next unless todo = note.task(index).try(&.todo)
            before = lines.size
            append_wrapped(lines, todo_spans(todo, size, index), todo_indent_px(todo, size))
            (lines.size - before).times { rows << index }
          end
        end
        lines
      end

      # The line the `index`-th task's first row is on, in the last
      # layout, or nil on a lens with no per-task rows.
      # Does the shown reference lay the `index`-th task out in the matrix
      # and the calendar? `VirtualNote#lens?`, or true with no reference
      # shown: a real note lays out every task it has. The two producers
      # ask this beside their `hide_completed_tasks?` skip, so the
      # document they parse never shrinks under the index they bake.
      private def virtual_lens_index?(index : Int32) : Bool
        (ref = @shown) ? ref.note.lens?(index) : true
      end

      private def virtual_line_of(index : Int32) : Int32?
        @virtual_rows.index(index)
      end

      # --- input ------------------------------------------------------------

      private def update_tasks : Nil
        # #507: while the saved view's query field in CONTEXT has the
        # keyboard it owns these keys outright. `#update_edit_body`'s
        # rule for the pairs panel, and for its reason: two surfaces
        # answering one key is how a field silently stops receiving
        # text. Enter commits the query rather than opening a result,
        # and Escape abandons it rather than closing the view.
        if view_query_focused?
          update_view_query_keys
          handle_click(Raylib.get_mouse_x, Raylib.get_mouse_y) if Raylib::MouseButton::Left.pressed?
          return
        end
        # The rows are `Keys::DefaultRows.dialogs`' Tasks chains. The
        # arrows repeat (ticket #32), for `#update_find`'s reason: a held
        # arrow keeps handing the view back to the selection. Tab cycles
        # the chips; Shift+Tab walks back, which a vocabulary as long as
        # the file makes it needs. Ctrl/Cmd+T again closes -- "a trigger
        # that cannot undo itself is one people press twice".
        return if dispatch_keys(Keys::Chain::TasksCommit) { |row| fire!(row); true }
        dispatch_keys(Keys::Chain::TasksKeys) { |row| fire!(row); true }

        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # The quadrant drag (#325) on the shown note, before the click:
        # `#handle_matrix_mouse` owns the press/drag/release cycle and
        # replays a zero-distance drag as a click itself.
        return if handle_matrix_mouse(mx, my)
        handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
        wheel = Raylib.get_mouse_wheel_move
        return if wheel == 0
        if @panes.tree.contains?(mx, my)
          @tree_scroll.scroll(-(wheel * 3).to_i)
        elsif !handle_matrix_wheel(mx, my, wheel) && !handle_calendar_wheel(mx, my, wheel)
          @body_scroll.scroll(-(wheel * 3).to_i) if in_body_pane?(mx, my)
        end
      end

      # A click in the body pane while a reference is shown: a lens, a
      # chip, a checkbox, a tag inside a row, a row, or nothing.
      #
      # Reached through `App#handle_click` rather than from
      # `#update_tasks` directly, so a real mouse and `#run_script`'s
      # `click:x:y` land in the same place -- the one-router rule
      # `handle_click` states, and what lets a render scenario click a
      # chip at all.
      def handle_virtual_click(px : Int32, py : Int32) : Nil
        # Bound rather than merely tested, because the lens arm below
        # needs the reference to ask whether a chip is available.
        return unless shown = @shown
        return if py >= content_h
        if py < body_text_top
          each_virtual_lens do |view, x, y, w|
            next unless px >= x && px < x + w && py >= y && py < y + TASKS_CHIP_H
            # A greyed chip does not answer. Drawing one dim and
            # letting it work anyway would be the worse half of both
            # options -- the control says it is unavailable and then
            # changes the pane, which is a lie a golden cannot catch
            # and a person finds immediately.
            return unless lens_available?(shown, view)
            @actions[App.view_action(view)].call
            return
          end
          # The chips' arm -- the tenant. #497 deletes this block.
          return unless virtual_chips?
          each_virtual_chip do |tag, x, y, w|
            next unless px >= x && px < x + w && py >= y && py < y + TASKS_CHIP_H
            set_tasks_filter!(tag)
            return
          end
          return
        end
        # A checkbox, in any lens: the span carries `todo-toggle:N` and
        # `#toggle_todo!` branches to `#toggle_virtual_task!`.
        return if trigger_body_action_at?(px, py)
        return unless (ref = @shown) && ref.lens.nil?
        # **The tag first, then the row** -- #17's rule, which #364
        # restores here rather than establishes: "a tag inside the row
        # wins over the row itself; a click on a link follows it,
        # anything else in the same rectangle means the ordinary
        # thing."
        #
        # #498 landed this arm jump-first and said so at length, as a
        # temporary ordering it expected #364 to revise. It was right
        # to: Paul ruled on 2026-09-10 that *"clicking in a search is a
        # filter, clicking in a note edits the note"*, and this pane is
        # the search. So the tag has to win in a results document too,
        # or #17's rule acquires an exception exactly where the newest
        # surface is.
        #
        # It could not be written that way then, and the reason is the
        # one line below that changed: `@virtual_rows` is the task
        # projection's table and a document never fills it, so a
        # reorder alone would have reached a nil index and done
        # nothing -- indistinguishable from the gesture being
        # deliberately off. `SearchResults::Row#task_index` is what
        # closed that, on the same contract `@virtual_rows` has, so
        # this is **one lookup with two sources** rather than two
        # branches. Everything below it is source-independent.
        row = @body_scroll.offset + (py - body_text_top) // ROW_HEIGHT
        hit = ref.document ? results_row_at(px, py) : nil
        index = @virtual_rows[row]? || hit.try(&.task_index)
        if index && (todo = ref.note.task(index).try(&.todo)) &&
           (span = virtual_span_at(px, py)) &&
           (tag = TaskList.tag_of_token(todo, token_of_span(span)))
          filter_shown_by_tag!(ref, tag)
          return
        end
        # A results document answers its own clicks (#498). Its rows
        # are **lines of notes**, so a click that was not a tag means
        # "take me there": `#open_results_row!` re-resolves the address
        # by text and opens the note where the line is now. A row with
        # no address -- a header sentence, a blank, a widening -- is
        # not a place, so nothing happens.
        if ref.document
          # Plan 2052 S6: a conflict hit's mark, or its unfolded card.
          return if results_conflict_press!(px, py)
          open_results_row!(hit) if hit && hit.jumpable?
          return
        end
        return unless index
        @tasks_selected = index
      end

      # The token a span names, however this producer carries it.
      #
      # **Two carriers, because the two producers are different and
      # neither is wrong.** The list lens splits a task into coloured
      # spans whose *text* is the token (`app_todotxt.cr` gives an
      # action only to the checkbox). A results document splits its runs
      # at token boundaries and puts the token's identity in
      # `span.action` as `tag:+burl` -- because a token crossed by a
      # match boundary is drawn as two runs, `+bu` and `rl`, whose text
      # is not a token at all while both halves carry the same identity.
      #
      # So the action is preferred and the text is the fallback, which
      # is the union rather than a branch on which pane is drawn -- and
      # it is what lets everything below this be source-independent.
      #
      # `tag:` is read here and never registered: `app_results.cr`'s own
      # note explains that an unregistered name makes
      # `#trigger_body_action_at?` fall through to this arm, and
      # `app_tasks.cr:83` is why there is no named action per tag -- an
      # open set that grows as people type.
      private def token_of_span(span : StyledSpan) : String
        (action = span.action) && action.starts_with?("tag:") ? action.lchop("tag:") : span.text.strip
      end

      # A tag token clicked in the pane: narrow **the reference being
      # looked at** (#364).
      #
      # **This used to call `#set_tasks_filter!` unconditionally, and
      # that was a defect rather than a simplification.** The guard
      # above asks whether *a* reference is shown, never which kind, and
      # a `SearchSource`'s virtual note carries task hits -- so the
      # gesture fired on a search result and
      # `#refresh_references!` retargeted `#tasks_reference`, which is
      # found by `is_a?(TaskSource)` and is never the shown one. Clicking
      # `+burl` in a search result did nothing to the result, minted a
      # second reference nobody asked for, and left it in the session:
      # `searches` went from one row to two, the second a `TASKS +burl`.
      #
      # It was invisible before #497. The task list's filter changed
      # behind the reader's back with no surface listing references at
      # all; the stray row is only observable because SEARCHES draws
      # them now.
      #
      # Paul, 2026-09-10: *"clicking in a search is a filter, clicking in
      # a note edits the note. So we need to be in a search view for this
      # to apply."* One gesture, routed by what it is pointing at.
      private def filter_shown_by_tag!(ref : VirtualNote::Reference,
                                       tag : TaskList::Tag) : Nil
        source = ref.source
        unless source.is_a?(VirtualNote::SearchSource)
          # The task list keeps its single filter, unchanged: its source
          # has one and `#set_tasks_filter!` is the only writer of it.
          set_tasks_filter!(tag)
          return
        end
        kind = tag.kind.project? ? Search::TagKind::Project : Search::TagKind::Context
        query = SearchDrawer.with_tag(source.query, Search::Tag.new(kind, tag.name))
        return if query == source.query
        ref.retarget!(source.with_query(query), @db.db)
        # #507 AC 8: a chip *added* commits too, on the same terms as
        # one removed in FILTERS. A no-op unless this reference is a
        # saved view.
        commit_view_query!(ref)
        # `#set_tasks_filter!`'s two resets, for its reason: the previous
        # selection indexed a list that no longer exists, so keeping the
        # number lands on an unrelated hit.
        @tasks_selected = 0
        @body_scroll.scroll_to(0)
      end

      # The span under the pointer, whatever it carries --
      # `#structured_hit_at` asks only about links and actions, and a
      # tag token is neither.
      private def virtual_span_at(px : Int32, py : Int32) : StyledSpan?
        lines = structured_body_lines || return nil
        hit = place_structured(lines).find do |placed|
          w = span_width(placed.span)
          px >= placed.x && px < placed.x + w &&
            py >= placed.y && py < placed.y + ROW_HEIGHT
        end
        hit.try(&.span)
      end

      # --- drawing ------------------------------------------------------------

      # The body pane, as the shown reference: header, highlight, and the
      # lens's lines through `#draw_structured` -- the one place all
      # producers meet, so `body_lines` and `body_drawn` in the manifest
      # say what this pane drew exactly as they do for a note.
      private def draw_virtual_note(ref : VirtualNote::Reference) : Nil
        draw_virtual_header(ref)
        draw_virtual_chips
        lines = virtual_lines(ref)
        if ref.lens.nil? && (line = virtual_line_of(@tasks_selected))
          i = line - @body_scroll.offset
          if i >= 0 && i < body_visible_rows
            y = i * ROW_HEIGHT + body_text_top
            Raylib.draw_rectangle(@body_pane_x, y - 2, @body_pane_width, ROW_HEIGHT, Chrome.selection)
          end
        end
        draw_structured(lines)
        # Plan 2052 S6: a results document's conflict marks and card.
        draw_results_conflicts
        draw_matrix_drag
      end

      # The title row: `TASKS - 12`, the hint or the last write's
      # notice, and the lens row on the right.
      private def draw_virtual_header(ref : VirtualNote::Reference) : Nil
        y = virtual_header_top + (TASKS_HEADER_H - MENU_FONT_SIZE) // 2
        # The task list keeps its `TASKS - 12`; a search reference is
        # titled by its source, the same words #497's row will carry.
        #
        # `#count` is the addressable set and `#hit_count` is the
        # hits (`lane-projection` split them). The `is_a?` guard is
        # what makes `#count` right here: it is only read for a
        # `TaskSource`, where every task is a hit. A search reference
        # takes the other arm and never reaches it -- #497's row is
        # where a search's number is drawn, and it reads
        # `#hit_count`.
        title = ref.source.is_a?(VirtualNote::TaskSource) ? TaskList.header(ref.note.count) : ref.label
        draw_text(title, virtual_header_x, y, MENU_FONT_SIZE, tasks_label_color)
        note = @virtual_notice || TaskList::HINT
        note_x = virtual_header_x + measure_text(title, MENU_FONT_SIZE) + 2 * TASKS_CHIP_PAD
        # Only when it fits: a search reference's title is as long as its
        # query, and a hint cut by the pane's scissor reads as a word.
        if note_x + measure_text(note, MENU_FONT_SIZE) <= @body_pane_x + @body_pane_width - CONTEXT_PAD
          draw_text(note, note_x, y, MENU_FONT_SIZE, tasks_label_color)
        end
        each_virtual_lens do |view, x, ly, w|
          lit = view == ref.lens
          # A lit chip keeps its band even when the lens has nothing
          # to draw: it is where you are, and hiding that would leave
          # the pane unexplained.
          Raylib.draw_rectangle(x, ly, w, TASKS_CHIP_H, Chrome.selection) if lit
          colour = if lit
                     tasks_chip_on_color
                   elsif lens_available?(ref, view)
                     tasks_chip_off_color
                   else
                     tasks_chip_dim_color
                   end
          draw_text(view || CONTEXT_MENU_VIEW_LIST, x + TASKS_CHIP_PAD,
            ly + (TASKS_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, colour)
        end
      end

      # The chips -- the tenant. A filled band for the lit one rather
      # than an outlined box for each, for the reason HANDOFF records
      # about `draw_rectangle_lines`.
      private def draw_virtual_chips : Nil
        return unless virtual_chips?
        each_virtual_chip do |tag, x, y, w|
          lit = tag == @tasks_filter
          Raylib.draw_rectangle(x, y, w, TASKS_CHIP_H, Chrome.selection) if lit
          draw_text(TaskList.chip_label(tag), x + TASKS_CHIP_PAD,
            y + (TASKS_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
            lit ? tasks_chip_on_color : tasks_chip_off_color)
        end
      end
    end
  end
end
