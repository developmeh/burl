require "raylib-cr"
require "raylib-widgets/line_edit"
require "./app"
require "./search_drawer"
require "./filter_picker"
require "./virtual_note"

module Burl
  module UI
    # The search drawer (ticket #496) and scope by pointing (#499): the
    # surfaces that *ask* a search. The engine is `Burl::Search` (#491),
    # the model half is `search_drawer.cr`, and what a search shows is a
    # `VirtualNote::Reference` over a `SearchSource` -- the result, held
    # by a handle, on ADR-0041's terms. What the pane draws for it is
    # #498's; this file draws the drawer.
    #
    # ## Reflow, not overlay (note 81 §14 Q2, Paul)
    #
    # While the drawer is open `#content_h` is `#search_drawer_h`
    # shorter -- a *variable* subtraction since #507 AC 3, because the
    # strip grows a row per group and per wrapped chip row where the
    # shader offer's is fixed -- and every pane, the CONTEXT scissor and
    # `@visible_rows` follow, because all of them are already written
    # against `#content_h`. The strip sits between the panes and the
    # shader offer, full width. §11.4's reason is the one that matters:
    # **no result row can ever be hidden under the drawer**, which an
    # overlay cannot promise.
    #
    # ## Open is a fact about the window; `Mode::Search` is about the
    # ## keyboard
    #
    # `@search_open` says the strip is there. `Mode::Search` says the
    # drawer has the keys, on the `Find`/`Serve` shape: Escape in it
    # closes the drawer, a click into the tree or the pane leaves the
    # mode and leaves the strip up (the reference it produced is on
    # screen and the query is still there to refine), a click back into
    # a field takes the keys again. That split is what lets a right-
    # click in the tree open the context menu over an open drawer
    # without the window reflowing twice.
    #
    # ## Submit-driven, never per keystroke
    #
    # #491 measured the engine at ~0.6s all-kinds on a 10k-note
    # notebook. Enter runs it; typing does not. That is also the
    # independent argument for §14 Q6 keeping `Mode::Find` on FTS as the
    # title quick-jump.
    #
    # ## Every control behind a named action
    #
    # The kinds are a closed set of four, the match modes are the
    # engine's two, and `lines` is 0..2, so each has a stepping or
    # toggling action a render scenario reaches without a pixel. The
    # scope chips are the open set: they are added by pointing
    # (`search-in-note`, the tree menu) or by typing, excluded by
    # right-click, and dropped by Backspace in the empty `in:` field --
    # so a scenario reaches those through `right-click:x:y` and the
    # field, which is what they are.
    #
    # ## The filters row (#507, W8, W9, W13)
    #
    # A third row, under `in:`: the `+ filter` button, the term chips it
    # produced, and at the right end `Save as view...` and the `x` that
    # discards the transient. **`+ filter` is the only way in** -- Paul:
    # "I don't understand how I trigger adding a filter ... I think I
    # need an add button" -- and pressing it puts a small field where
    # the button was and opens the completion over the file's own
    # vocabulary, counted (`Burl::Search::Vocabulary`,
    # `filter_picker.cr`). An accepted term becomes a chip and never
    # text in the query (W3-B), which is what keeps prose and filters
    # from tangling in one string and makes a filter-only search
    # obviously legal (AC 5: `Query#runnable?` already says so).
    #
    # The chips **wrap** rather than truncate (AC 10). The strip grows a
    # row per wrapped row (`SearchDrawer.wrap`), and because every pane
    # is already written against `#content_h`, the results pane reflows
    # above it exactly as it does for the strip itself -- so a wrapped
    # chip can never hide a result row, which is the property reflow
    # was chosen for in the first place. The picker opens *upward*, over
    # the pane, in its own declared rectangle (`drawer.picker`), because
    # the field it serves is at the bottom of the window.
    @[Part("window")]
    class App
      # The rows the strip always has, whatever the query holds: the
      # toggles with `Find`, then `in:`. Everything below them is a
      # group row or the `+ group` row (#507 AC 3), so the strip's
      # height is a function of the query rather than a constant --
      # which is why `SEARCH_DRAWER_H` is gone rather than adjusted.
      #
      # **Since #517 it is a function of the window width too, and so
      # it is `#search_fixed_rows` rather than a constant.** Either of
      # the two fixed rows can split in half: when the right-anchored
      # thing on it -- the acts on row 0, the status on `in:` -- cannot
      # leave the field its floor, it moves to a row of its own instead
      # of overrunning. At 500x300, burl's own minimum window, both do.
      SEARCH_ROW_H   = 24
      SEARCH_PAD     =  5
      SEARCH_FIELD_H = 22
      # The narrowest either field is allowed to be, and the number the
      # split above is decided by rather than clamped to (#517).
      SEARCH_FIELD_MIN_W = 40
      SEARCH_CHIP_H      = 20
      SEARCH_CHIP_PAD    =  6
      SEARCH_CHIP_GAP    =  4
      SEARCH_GAP         =  8
      SEARCH_CARET_W     =  2
      # The widest a typed query or scope line may grow, the rename
      # field's own limit.
      SEARCH_MAX_CHARS = RENAME_MAX_CHARS

      # The drawer's greys: the find panel's, under their own names for
      # `app_tasks.cr`'s reason.
      private def search_label_color : Raylib::Color
        Chrome.hint
      end

      private def search_border_color : Raylib::Color
        Chrome.border
      end

      private def search_rule_color : Raylib::Color
        Chrome.rule
      end

      private def search_chip_off_color : Raylib::Color
        Chrome.hint
      end

      private def search_chip_on_color : Raylib::Color
        Chrome.ink
      end

      private def search_greyed_color : Raylib::Color
        Chrome.faint
      end

      SEARCH_FOCUS_FIND   = "find"
      SEARCH_FOCUS_IN     = "in"
      SEARCH_FOCUS_FILTER = "filter"

      # The picker box over the filter field: rows on offer, and the
      # link picker's own paddings so the two boxes read as one widget.
      SEARCH_PICKER_ROWS  = FilterPicker::DEFAULT_LIMIT
      SEARCH_PICKER_PAD   =   6
      SEARCH_PICKER_MIN_W = 160
      # The filter field's width while it is open where the button was.
      SEARCH_FILTER_W = 120

      # --- geometry ------------------------------------------------------

      # Is the strip on screen this frame? The predicate `#content_h`
      # subtracts on and `app_regions.cr` declares `drawer` on.
      def search_drawer_open? : Bool
        @search_open
      end

      # The strip's height this frame: two pads around however many
      # rows the query needs -- two fixed, one per wrapped group row,
      # and one for `+ group` (#507 AC 3, AC 10). Read by `#content_h`,
      # so adding a group or wrapping a chip moves every pane up with
      # it, and a result row can never end up behind the strip.
      def search_drawer_h : Int32
        return 0 unless @search_open
        2 * SEARCH_PAD + search_total_rows * SEARCH_ROW_H
      end

      # Between the panes and the shader offer: the panes end at
      # `#content_h`, the offer starts where the footer ends.
      def search_drawer_bounds : Tuple(Int32, Int32, Int32, Int32)
        h = search_drawer_h
        {0, footer_y - shader_offer_h - h, @window_w, h}
      end

      def in_search_drawer?(px : Int32, py : Int32) : Bool
        return false unless @search_open
        x, y, w, h = search_drawer_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Does a press at this point belong to the drawer? The strip's own
      # rectangle **and the completion box floating above it** (#510).
      #
      # The two are separate rectangles because the box is deliberately
      # not inside the strip: it grows upward out of the filter field and
      # is clamped to the window, so most of it is above `#content_h` and
      # some of it is over the tree pane. `#handle_search_click` has
      # always known that -- it asks `#search_picker_row_at` *before* its
      # own `in_search_drawer?` guard, with a comment saying the box is
      # drawn outside the strip. Every caller then gated on
      # `#in_search_drawer?` before calling it, so the rows above the
      # strip's top edge could never be reached: a correct hit test,
      # correctly placed, behind a gate nobody checked it against.
      #
      # Measured at 800x450 with the offer open on an empty filter: the
      # strip is `0,348 800x82` and the box is `98,250 160x144`, rows 22
      # tall from the box top plus 6 of padding. Four of the six rows sat
      # entirely above the strip, the fifth overlapped it for 18 of its
      # 22 pixels, and only the sixth was clickable -- in every mode,
      # `Search` included.
      #
      # The whole box rather than `#search_picker_row_at`, so that a
      # press on the box's padding belongs to the drawer too. Which rows
      # exist and which one a press picked stays that method's question;
      # this one only answers whose surface the press is on.
      def on_search_surface?(px : Int32, py : Int32) : Bool
        return false unless @search_open
        return true if in_search_drawer?(px, py)
        return false unless bounds = search_picker_bounds
        x, y, w, h = bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      private def search_row_y(row : Int32) : Int32
        search_drawer_bounds[1] + SEARCH_PAD + row * SEARCH_ROW_H
      end

      # Row 0's controls, left to right: case and regex, the four
      # kinds, `lines`. Yielded as `{name, label, lit, greyed, x, w}`
      # from one walk the drawing and the hit test share --
      # `#place_structured`'s rule.
      #
      # **x only, and that is load-bearing since #517.** The strip's
      # height now depends on where this walk ends -- a row whose acts
      # do not fit beside the field splits in two -- so anything in the
      # height chain that asked for a y would ask
      # `#search_drawer_bounds`, which asks `#search_drawer_h`, which
      # asks this. The section comment below records the same recursion
      # crashing the first build of the group rows; this is that hazard
      # arriving on two more walks, and `#each_search_toggle` is the
      # one-line wrapper that adds the y for the callers that draw.
      private def each_search_toggle_x(& : String, String, Bool, Bool, Int32, Int32 -> Nil) : Nil
        q = @search_query
        # `{name, label, lit, greyed, gap-before}`: the three groups are
        # separated by `SEARCH_GAP`, the chips inside one by
        # `SEARCH_CHIP_GAP`.
        toggles = [] of {String, String, Bool, Bool, Int32}
        # AC 4: two independent toggles where one cycling chip used to
        # be, in the same slot and the same chip group, so `Aa` and
        # `(.*)` read as a pair and the kinds still read as theirs.
        toggles << {"search-case-next", SearchDrawer::CASE_LABEL, q.case_sensitive, false, 0}
        toggles << {"search-match-next", SearchDrawer::REGEX_LABEL, q.match.regexp?, false, 0}
        SearchDrawer::TOGGLE_KINDS.each_with_index do |kind, i|
          toggles << {App.search_kind_action(kind), SearchDrawer.kind_label(kind),
                      q.kinds.includes?(kind), false, i.zero? ? SEARCH_GAP : 0}
        end
        toggles << {"search-lines-next", SearchDrawer.lines_label(q), false, !q.context_lines_apply?, SEARCH_GAP}
        x = TEXT_X
        toggles.each do |(name, label, lit, greyed, gap)|
          x += gap
          w = measure_text(label, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
          yield name, label, lit, greyed, x, w
          x += w + SEARCH_CHIP_GAP
        end
      end

      private def each_search_toggle(& : String, String, Bool, Bool, Int32, Int32, Int32 -> Nil) : Nil
        y = search_row_y(SEARCH_FIND_ROW) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        each_search_toggle_x do |name, label, lit, greyed, x, w|
          yield name, label, lit, greyed, x, y, w
        end
      end

      # Where row 1's toggles end, which is where `Find` begins.
      private def search_toggles_end : Int32
        right = TEXT_X
        each_search_toggle_x { |_, _, _, _, x, w| right = x + w }
        right
      end

      # Where the `Find` field starts: after the toggles and the label.
      # x only, like everything else in this section -- the strip's own
      # comment below says why the geometry may never ask its y.
      private def search_field_x : Int32
        search_toggles_end + SEARCH_GAP +
          measure_text(SearchDrawer::FIND_LABEL, MENU_FONT_SIZE) + SEARCH_GAP
      end

      # `Save as view...`, a gap and the transient `x`, measured as one
      # thing. #517's rule is about the **pair** meeting the field, not
      # about either of them: splitting them would leave `x` at the
      # edge with `Save as view...` on the row below, which is two
      # controls that read as one taken apart by a layout rule.
      #
      # **#538's archived toggle joins this group**, which is what puts
      # it "to the right of the input box": the group is right-anchored,
      # so the toggle sits immediately after the field and immediately
      # before `Save as view...`.
      #
      # Counted here rather than drawn and hoped for. `#row_split` gives
      # the field whatever is left after this width, so a control that
      # did not declare itself would be painted over by the field or
      # would overlap `Save` -- the same defect the link picker's marker
      # had until `#link_picker_width` was taught to count it.
      private def search_acts_w : Int32
        measure_text(SearchDrawer::ARCHIVED_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD +
          SEARCH_GAP +
          measure_text(SearchDrawer::SAVE_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD +
          SEARCH_GAP +
          measure_text(SearchDrawer::DISCARD_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
      end

      # Row 0's split: `{field_w, acts_x, wrapped}` (#517).
      private def search_find_split : {Int32, Int32, Bool}
        SearchDrawer.row_split(search_field_x, search_acts_w, @window_w,
          TEXT_X, SEARCH_GAP, SEARCH_FIELD_MIN_W)
      end

      # The `in:` row's split, on the identical rule with the status
      # line as the right-anchored half.
      #
      # **An empty status never wraps.** `#search_status` is empty
      # until something has run, and a row added for a string with no
      # glyphs is a blank row the panes pay for. The width is still
      # taken from the split, so a wide chip set gets the whole row
      # rather than the 40px floor it used to be given.
      private def search_scope_split : {Int32, Int32, Bool}
        w, right_x, wrapped = SearchDrawer.row_split(search_chips_end,
          measure_text(search_status, MENU_FONT_SIZE), @window_w,
          TEXT_X, SEARCH_GAP, SEARCH_FIELD_MIN_W)
        {w, right_x, wrapped && !search_status.empty?}
      end

      # Row 0 is always the toggles, `Find` and its field. The acts sit
      # there too until they wrap, and every row below them is named
      # relative to that rather than by a literal, because a literal is
      # what made this arithmetic wrong to begin with.
      SEARCH_FIND_ROW = 0

      def search_acts_row : Int32
        search_find_split[2] ? SEARCH_FIND_ROW + 1 : SEARCH_FIND_ROW
      end

      def search_scope_row : Int32
        search_acts_row + 1
      end

      def search_status_row : Int32
        search_scope_split[2] ? search_scope_row + 1 : search_scope_row
      end

      # Two rows, three if either half wrapped, four if both did.
      def search_fixed_rows : Int32
        search_status_row + 1
      end

      # The `Find` field: after the toggles and the label, up to the
      # acts -- or the window's edge on a width where they have moved
      # down. The rectangle `drawer.search` names.
      def search_field_bounds : Tuple(Int32, Int32, Int32, Int32)
        # Row 0 ends in `Save as view...` and the transient `x` rather
        # than the `enter  esc` hint (#507 AC 3, W11-B), so the field
        # stops at the button instead of at the hint -- and since #517
        # it stops there or takes the row, never both.
        w, _, _ = search_find_split
        {search_field_x,
         search_row_y(SEARCH_FIND_ROW) + (SEARCH_ROW_H - SEARCH_FIELD_H) // 2,
         w, SEARCH_FIELD_H}
      end

      # The `in:` row's scope chips, after the label, one walk for the
      # drawing and both hit tests. Titles are looked up as they are
      # drawn: a chip holds a stable id (`search_drawer.cr` says why),
      # and `(gone)` is the answer for one the notebook no longer has.
      #
      # Split x-only from the y-carrying wrapper for the reason
      # `#each_search_toggle_x` gives at length: `#search_chips_end`
      # feeds the row's split, the split feeds the strip's height, and
      # the height feeds every y in it.
      private def each_search_chip_x(& : Search::Place, String, Int32, Int32 -> Nil) : Nil
        x = TEXT_X + measure_text(SearchDrawer::IN_LABEL, MENU_FONT_SIZE) + SEARCH_GAP
        search_scope_chips.each do |(place, title)|
          label = SearchDrawer.chip_label(title, place.exclude)
          w = measure_text(label, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
          yield place, label, x, w
          x += w + SEARCH_CHIP_GAP
        end
      end

      private def each_search_chip(& : Search::Place, String, Int32, Int32, Int32 -> Nil) : Nil
        y = search_row_y(search_scope_row) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        each_search_chip_x { |place, label, x, w| yield place, label, x, y, w }
      end

      private def search_chips_end : Int32
        right = TEXT_X + measure_text(SearchDrawer::IN_LABEL, MENU_FONT_SIZE) + SEARCH_GAP
        each_search_chip_x { |_, _, x, w| right = x + w + SEARCH_CHIP_GAP }
        right
      end

      # The `in:` field: after the chips, to the status line's left --
      # or to the window's edge on a width where the status has moved
      # down to a row of its own (#517).
      def search_scope_field_bounds : Tuple(Int32, Int32, Int32, Int32)
        w, _, _ = search_scope_split
        {search_chips_end,
         search_row_y(search_scope_row) + (SEARCH_ROW_H - SEARCH_FIELD_H) // 2,
         w, SEARCH_FIELD_H}
      end

      # Read off the tree's notes, which carry their stable ids, rather than
      # mapping the id through the database first: the answer is the same
      # (the title came from the tree either way), and the render manifest
      # asks this after the database has closed, where a read opens a new
      # connection and raises while the notebook is away (plan 430's audit;
      # search-away-scope).
      private def search_place_title(place : Search::Place) : String?
        @tree.items.find { |note| note.stable_id == place.stable_id }.try(&.title)
      end

      # --- rows 3 and down: the groups (#507 AC 3) ------------------------

      # **The x-geometry never asks the strip's y.** The strip's height
      # is a function of how many group rows there are and how each
      # group's chips wrap, and how they wrap is a function of the room
      # between the join chip and that group's own `x` -- x alone. A
      # placement that read `#search_row_y` would ask
      # `#search_drawer_bounds`, which asks `#search_drawer_h`, which
      # asks the placement: the recursion the first build of this row
      # crashed on. So the widths and x-positions below are computed
      # without a y, and only the `*_bounds` methods, which nothing in
      # the height chain calls, add one.

      # The left column, wide enough for either word so that every join
      # chip on every row starts at the same x. A ragged left column
      # would make the `and` between groups read as part of the first
      # chip rather than as the operator joining the rows.
      private def search_label_col_w : Int32
        {measure_text(SearchDrawer::FILTERS_LABEL, MENU_FONT_SIZE),
         measure_text(SearchDrawer::AND_LABEL, MENU_FONT_SIZE)}.max
      end

      # The left column's word for one row: the heading on the first,
      # the conjunction on every row after it. **This is AC 3's whole
      # "the groups are AND'd" affordance** -- there is no operator to
      # click between groups and none to teach, because the top level
      # is always AND and W11-B says so in words instead.
      private def search_group_label(index : Int32) : String
        index.zero? ? SearchDrawer::FILTERS_LABEL : SearchDrawer::AND_LABEL
      end

      # The join chip's column, wide enough for either word for the
      # same reason: flipping `any` to `all` must not shuffle the chips
      # to its right.
      private def search_join_col_w : Int32
        widest = {measure_text(SearchDrawer.join_label(Search::Join::Any), MENU_FONT_SIZE),
                  measure_text(SearchDrawer.join_label(Search::Join::All), MENU_FONT_SIZE)}.max
        widest + 2 * SEARCH_CHIP_PAD
      end

      private def search_join_x : Int32
        TEXT_X + search_label_col_w + SEARCH_GAP
      end

      # Where a group's chips begin: past the label and the join chip.
      private def search_chip_start_x : Int32
        search_join_x + search_join_col_w + SEARCH_GAP
      end

      # A group's own `x`, right-aligned on its first row: it removes
      # that group.
      #
      # **Distinct from the strip's `x`, which discards the whole
      # transient and now lives on row 0.** Note 99 §15 gives those two
      # acts very different weights -- one drops a row, the other
      # throws away everything unsaved -- and W11-B puts the group's
      # `x` in exactly the column the transient's used to occupy. Two
      # different acts in one column is the collision that moved the
      # transient `x` up to row 0.
      private def search_group_x_w : Tuple(Int32, Int32)
        w = measure_text(SearchDrawer::DISCARD_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        {@window_w - TEXT_X - w, w}
      end

      # The `+ filter` button's width for one group, or the field's
      # while it stands where that group's button was. Per group,
      # because W11-B gives every group row its own button and only
      # one of them can be the open field.
      private def search_filter_w(index : Int32) : Int32
        if @search_filter_open && index == search_filter_group
          SEARCH_FILTER_W
        else
          measure_text(SearchDrawer::FILTER_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        end
      end

      # Which group owns the `+ filter` affordance this frame.
      #
      # Retained rather than derived, because a completion that opens
      # on group 2 must still be adding to group 2 three keystrokes
      # later -- and because retained state is what a script can set,
      # where a `PopupMenu` selection is not. Clamped rather than
      # asserted: a group can be removed while the field is open, and
      # an index that outlived its row is the ordinary race.
      def search_filter_group : Int32
        groups = @search_query.groups
        return 0 if groups.empty?
        @search_filter_group.clamp(0, groups.size - 1)
      end

      # `{row, x}` for each chip of group `index`, and then for that
      # group's own `+ filter`, which trails the chips and wraps with
      # them (W11-B draws it after the last chip, not before the
      # first). One placement feeds the drawing, the hit tests and the
      # strip's height, so the three cannot disagree.
      private def search_group_placement(index : Int32) : Array({Int32, Int32})
        group = @search_query.groups[index]?
        return [] of {Int32, Int32} unless group
        widths = group.terms.map { |term| search_tag_chip_w(term) }
        widths << search_filter_w(index)
        SearchDrawer.wrap(widths, search_chip_start_x,
          search_group_x_w[0] - SEARCH_GAP, SEARCH_CHIP_GAP)
      end

      private def search_group_rows(index : Int32) : Int32
        SearchDrawer.wrapped_rows(search_group_placement(index))
      end

      # The drawer row this group's first line sits on.
      private def search_group_first_row(index : Int32) : Int32
        row = search_fixed_rows
        index.times { |i| row += search_group_rows(i) }
        row
      end

      # The `+ group` row: always last, always present, never a group.
      def search_add_group_row : Int32
        search_group_first_row(@search_query.groups.size)
      end

      def search_total_rows : Int32
        search_add_group_row + 1
      end

      # A group's `any`/`all` chip, and its `x`.
      def search_group_join_bounds(index : Int32) : Tuple(Int32, Int32, Int32, Int32)
        y = search_row_y(search_group_first_row(index)) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        {search_join_x, y, search_join_col_w, SEARCH_CHIP_H}
      end

      def search_group_remove_bounds(index : Int32) : Tuple(Int32, Int32, Int32, Int32)
        x, w = search_group_x_w
        y = search_row_y(search_group_first_row(index)) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        {x, y, w, SEARCH_CHIP_H}
      end

      # One group's `+ filter` button, or the field standing where it
      # is: its own last placed slot, since the button trails that
      # group's chips and wraps with them.
      def search_group_filter_bounds(index : Int32) : Tuple(Int32, Int32, Int32, Int32)
        placed = search_group_placement(index)
        row, x = placed.last
        y = search_row_y(search_group_first_row(index) + row) + (SEARCH_ROW_H - SEARCH_FIELD_H) // 2
        {x, y, search_filter_w(index), SEARCH_FIELD_H}
      end

      # The `+ filter` the *keyboard* is pointed at: the button or field
      # of whichever group owns the affordance, or the one on the
      # `+ group` row when the query holds no groups at all.
      #
      # This is a focus question, not a naming one. `drawer.filter`
      # names every group's button (see `app_regions.cr`); this picks
      # the single one a keystroke or a click on the open field belongs
      # to, which is what `@search_filter_group` retains and why it
      # clamps rather than asserts.
      def search_filter_bounds : Tuple(Int32, Int32, Int32, Int32)
        if @search_query.groups.empty?
          y = search_row_y(search_add_group_row) + (SEARCH_ROW_H - SEARCH_FIELD_H) // 2
          return {search_chip_start_x, y, search_filter_w(0), SEARCH_FIELD_H}
        end
        search_group_filter_bounds(search_filter_group)
      end

      # `+ group`. When the query holds no groups it shares its row
      # with the one `+ filter`, so that an empty drawer is three rows
      # exactly as it was before AC 3 -- opening the search should not
      # cost a row for a group nobody has made.
      def search_add_group_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = measure_text(SearchDrawer::GROUP_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        x = if @search_query.groups.empty?
              search_chip_start_x + search_filter_w(0) + SEARCH_GAP
            else
              search_chip_start_x
            end
        y = search_row_y(search_add_group_row) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        {x, y, w, SEARCH_CHIP_H}
      end

      # `Save as view...` and the transient `x`, right-aligned on row 0.
      #
      # **They are on row 0 rather than on a filters row, and that is a
      # reading of W11-B rather than of note 99 §9.** §9 put `Save as
      # view...` at the right-hand end of the `+ filter` row, and that
      # sentence is pass 2 describing W8 -- which predates groups
      # entirely. Under AC 3 there is no single `+ filter` row to
      # anchor it to: every group row carries its own, because `+
      # filter` adds to *that* group. W11-B moved it to row 0 for
      # exactly that reason.
      #
      # The `enter  esc` hint gave up this end of row 0. W11-B has
      # already dropped it, and no expectations file asserted it --
      # checked rather than forgotten.
      private def search_discard_x_w : Tuple(Int32, Int32)
        w = measure_text(SearchDrawer::DISCARD_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        {@window_w - TEXT_X - w, w}
      end

      private def search_save_x_w : Tuple(Int32, Int32)
        dx, _ = search_discard_x_w
        w = measure_text(SearchDrawer::SAVE_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        {dx - SEARCH_GAP - w, w}
      end

      def search_discard_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, w = search_discard_x_w
        {x, search_row_y(search_acts_row) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2, w, SEARCH_CHIP_H}
      end

      def search_save_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, w = search_save_x_w
        {x, search_row_y(search_acts_row) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2, w, SEARCH_CHIP_H}
      end

      # #538's archived toggle, immediately left of `Save as view...`
      # and so immediately right of the input -- Paul's placement.
      #
      # Positioned off `#search_save_x_w` rather than from the left,
      # like every other member of this right-anchored group: the chain
      # is `discard` from the window edge, `save` from `discard`, this
      # from `save`. A control measured from the left would drift the
      # moment the field's width changed, which is the one number in
      # this row that moves.
      private def search_archived_x_w : Tuple(Int32, Int32)
        sx, _ = search_save_x_w
        w = measure_text(SearchDrawer::ARCHIVED_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        {sx - SEARCH_GAP - w, w}
      end

      def search_archived_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, w = search_archived_x_w
        {x, search_row_y(search_acts_row) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2, w, SEARCH_CHIP_H}
      end

      # A term chip's text and width: the label, then its own `x`.
      private def search_tag_chip_text(term : Search::Term) : String
        "#{SearchDrawer.tag_chip_label(term)}  #{SearchDrawer::CHIP_REMOVE}"
      end

      private def search_tag_chip_w(term : Search::Term) : Int32
        measure_text(search_tag_chip_text(term), MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
      end

      # One walk for the drawing and the hit tests: `{group, term,
      # text, x, y, w}`, with `y` on the chip's own wrapped row. The
      # group index rides along because every verb AC 3 needs takes
      # one -- a term is removed *from a group*, not from the query.
      private def each_search_tag_chip(& : Int32, Search::Term, String, Int32, Int32, Int32 -> Nil) : Nil
        @search_query.groups.each_with_index do |group, index|
          placed = search_group_placement(index)
          first = search_group_first_row(index)
          group.terms.each_with_index do |term, i|
            row, x = placed[i]
            y = search_row_y(first + row) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
            yield index, term, search_tag_chip_text(term), x, y, search_tag_chip_w(term)
          end
        end
      end

      # Is the pointer on a chip's `x`: the tail of the chip, to its
      # right edge.
      private def on_search_tag_remove?(px : Int32, x : Int32, w : Int32) : Bool
        tail = measure_text(SearchDrawer::CHIP_REMOVE, MENU_FONT_SIZE) + SEARCH_CHIP_PAD
        px >= x + w - tail - SEARCH_CHIP_PAD
      end

      # The picker box, above the filter field and growing upward,
      # clamped to the window: the rectangle `drawer.picker` names while
      # the field is open and something is on offer.
      def search_picker_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil unless @search_filter_open
        rows = @search_picker_rows
        return nil if rows.empty?
        fx, fy, _, _ = search_filter_bounds
        visible = {rows.size, SEARCH_PICKER_ROWS}.min
        h = visible * ROW_HEIGHT + 2 * SEARCH_PICKER_PAD
        widest = rows.max_of do |row|
          measure_text(row.label, MENU_FONT_SIZE) + SEARCH_GAP + measure_text(row.count.to_s, MENU_FONT_SIZE)
        end
        w = (widest + 2 * SEARCH_PICKER_PAD).clamp(SEARCH_PICKER_MIN_W, {@window_w - 2 * TEXT_X, SEARCH_PICKER_MIN_W}.max)
        y = {fy - SEARCH_GAP - h, 0}.max
        # The x is clamped for the same reason the y above it always was,
        # and the asymmetry is the whole finding: the box grows *upward*
        # out of the field, so somebody thought about the top edge and
        # nobody thought about the right one (#510).
        #
        # `fx` is the open group's `+ filter` button, and `SearchDrawer`
        # places that button after the group's chips on the same row
        # whenever it fits -- so it walks right as chips are added, and
        # the box walks with it. At 800x450 the button reaches about 600
        # while the box is at least `SEARCH_PICKER_MIN_W` wide, which
        # puts its right edge past the window. Measured rather than
        # feared: four tag chips in one group put the box at `538,226
        # 160x144`, so the overflow is a few chips further along the
        # same walk.
        #
        # A clamp and not a re-anchor: the box is the field's own
        # completion and has to stay attached to it, so sliding it left
        # to fit is the behaviour, the way the `y` slides down.
        x = fx.clamp(0, {@window_w - w, 0}.max)
        {x, y, w, h}
      end

      private def search_picker_row_at(px : Int32, py : Int32) : Int32?
        return nil unless bounds = search_picker_bounds
        x, y, w, h = bounds
        return nil unless px >= x && px < x + w && py >= y && py < y + h
        index = @search_picker_scroll.offset + (py - y - SEARCH_PICKER_PAD) // ROW_HEIGHT
        @search_picker_rows[index]? ? index : nil
      end

      # --- state ---------------------------------------------------------

      def self.search_kind_action(kind : Search::Kind) : String
        "search-kind-#{SearchDrawer.kind_label(kind)}"
      end

      # The drawer's status line: what the last run said, or the names
      # the `in:` field could not resolve.
      def search_status : String
        SearchDrawer.status(@search_result, @search_unknown, search_stale?)
      end

      # Whether the line above still describes the query on the screen.
      #
      # `@search_result_query` is the query that produced
      # `@search_result`, recorded at the one place a result is ever
      # made. Comparing whole queries rather than tracking a dirty flag
      # is deliberate: a flag has to be set by every mutator and the
      # next mutator somebody adds is the one that forgets, whereas
      # `Search::Query` is a struct and gets structural equality for
      # free, so a query edited and edited back is correctly **not**
      # stale.
      #
      # Typing in the Find field cannot trip this: the typed text is
      # folded into the query by `#submit_search!` and not before, so
      # `@search_query` does not move while somebody types.
      def search_stale? : Bool
        return false unless @search_result
        @search_result_query != @search_query
      end

      # The scope chips in the order they are drawn: by title, `(gone)`
      # last. `Query` normalises its scope by stable id, which is right
      # for equality and wrong for a row of chips -- ids are minted by
      # the clock, so that order would differ between two notebooks that
      # hold the same notes, and between two runs of one render scenario.
      private def search_scope_chips : Array({Search::Place, String?})
        @search_query.scope.map { |place| {place, search_place_title(place)} }
          .sort_by! { |(_, title)| {title.nil? ? 1 : 0, title || ""} }
      end

      # Open the drawer and give it the keys. Ctrl/Cmd+Shift+F, the File
      # menu's "Search" row, and `Search in X...`. The query is kept
      # across open and close for the session -- a refinement is the
      # common next act, and "every task in the file" is not what this
      # door says it leads to, unlike `#open_tasks!`.
      #
      # **Reconsidered under #507 and kept** (Paul, 2026-09-11). A
      # search is transient unless saved, and one build of this lane
      # took that to mean Escape should empty the drawer as well as
      # close it. It should not: the two are different gestures with
      # different meanings, and the argument above still holds for the
      # first. Escape closes the strip and keeps the transient, its
      # query and its chips for the next open; the strip's own `x`
      # (`#discard_search!`) is what throws them away.
      def open_search! : Nil
        @search_open = true
        @mode = Mode::Search
        @search_focus = SEARCH_FOCUS_FIND
        while Raylib.get_char_pressed != 0
        end
      end

      # The strip goes and the panes reflow back. Nothing else does: the
      # transient stays listed and, if it was showing, shown, with the
      # keys on it -- the `"escape"` action closes what is visible, and
      # the strip is the only thing here that is.
      def close_search! : Nil
        @search_open = false
        @mode = Mode::Tree if @mode == Mode::Search
      end

      # Throw the transient away (#507 AC 1, AC 9): the reference the
      # last Enter produced leaves the session's references (and the
      # pane, if it was showing), and the drawer's query, fields and
      # status go back to empty. The strip's own `x`, and
      # `search-discard`; never Escape, which only closes. The strip
      # itself stays as it was, because discarding is about the search
      # and closing is about the window, and `x` does the first without
      # the second. Nothing was ever written, so nothing is recoverable,
      # and nothing needs to be.
      def discard_search! : Nil
        if ref = @search_transient
          remove_reference!(ref)
        end
        empty_search_drawer!
      end

      # The drawer as it is before anything is typed: no transient, no
      # query, no status, the keys on `Find`. Both ways out of the
      # workbench end here -- discarding, and keeping, where the search
      # has become a view and the drawer has nothing left to hold.
      private def empty_search_drawer! : Nil
        @search_transient = nil
        @search_result = nil
        @search_result_query = nil
        @search_unknown = [] of String
        @search_field.clear
        @search_scope_field.clear
        close_search_filter!
        set_search_query!(Search::Query.new)
        # The query is emptied, so its groups are gone and the group
        # the `+ filter` affordance belonged to is gone with them.
        # `#search_filter_group` clamps, so a stale index could not
        # crash -- it would quietly point at whichever group the next
        # search happens to grow first, which is worse than a crash
        # because nothing says so.
        @search_filter_group = 0
        @search_focus = SEARCH_FOCUS_FIND
      end

      def toggle_search! : Nil
        if @mode == Mode::Search
          close_search!
        else
          open_search!
        end
      end

      # Tab: `Find` to `in:` and back. The filter field is not on the
      # cycle -- it exists only while a term is being typed, and Tab
      # out of it closes it, the way leaving the button's row would.
      private def search_focus_next! : Nil
        close_search_filter! if @search_filter_open
        @search_focus = @search_focus == SEARCH_FOCUS_FIND ? SEARCH_FOCUS_IN : SEARCH_FOCUS_FIND
      end

      private def search_focused_field : RaylibWidgets::LineEdit
        case @search_focus
        when SEARCH_FOCUS_IN     then @search_scope_field
        when SEARCH_FOCUS_FILTER then @search_filter_field
        else                          @search_field
        end
      end

      # --- the filter field and its picker (#507 AC 2) --------------------

      # `+ filter` pressed: the field takes the button's place and the
      # keys, and the completion opens over everything the file has --
      # most-used first -- before a letter is typed, because the count
      # beside each word is the point and it is worth seeing whole.
      # The vocabulary is read once per opening: it is a scan of every
      # task in the file (`Tasks#all`), cheap against a keystroke's
      # in-memory prefix match and not worth repeating per frame.
      def open_search_filter! : Nil
        @search_open = true
        @mode = Mode::Search
        @search_filter_open = true
        @search_filter_field.clear
        @search_focus = SEARCH_FOCUS_FILTER
        @search_vocabulary = Burl::Search::Vocabulary.of(@db.db)
        refresh_search_picker!
        while Raylib.get_char_pressed != 0
        end
      end

      # Escape in the field, Tab, a click elsewhere, or a term accepted:
      # the button is back and `Find` has the keys.
      def close_search_filter! : Nil
        return unless @search_filter_open
        @search_filter_open = false
        @search_filter_field.clear
        @search_picker_rows = FilterPicker::EMPTY
        @search_picker_selected = 0
        @search_focus = SEARCH_FOCUS_FIND if @search_focus == SEARCH_FOCUS_FILTER
      end

      # Re-run the offer for the field's text, and remember which text
      # it was run for. `@search_picker_for` is what makes this safe to
      # ask every frame and at every act: a run that already matches the
      # text is not repeated, so the selection survives the frames
      # between two keystrokes, and a run that does not match is caught
      # before it is read -- `#sync_search_picker!` is called at the top
      # of `#accept_search_filter!` because a scripted `type:` inserts
      # its characters and accepts in the same frame, with no update
      # between to notice the text moved. The first build of this row
      # accepted `+burl`, the top of the *unfiltered* list, for every
      # term a scenario typed.
      private def refresh_search_picker! : Nil
        @search_picker_for = @search_filter_field.text
        @search_picker_rows = FilterPicker.run(@search_vocabulary, @search_picker_for)
        @search_picker_selected = 0
        @search_picker_scroll = RaylibWidgets::Scrollbar.new
      end

      private def sync_search_picker! : Nil
        return unless @search_filter_open
        refresh_search_picker! unless @search_picker_for == @search_filter_field.text
      end

      private def move_search_picker_selection(delta : Int32) : Nil
        return unless @search_filter_open
        @search_picker_scroll.follow!
        @search_picker_selected =
          stepped_selection(@search_picker_selected, delta, @search_picker_rows.size)
      end

      # Enter, or a click on a row: the term becomes a chip and the
      # field goes. Typed text that spells no term accepts nothing and
      # leaves the field as it is; `FilterPicker.accept` says which.
      #
      # **Every row on offer can become a chip now** (#519). The
      # sentence here used to name the pair key as the one that could
      # not, which stopped being true when a bare `ike:` became a
      # wildcard in its own right.
      #
      # `term` rather than `tag`: this has been a `Search::Term` since
      # #521, and the union has grown twice since -- it is
      # `Tag | Pair | PairKey | Priority`. The old name read as a claim
      # that only a tag could arrive here, which is how the priority
      # gap stayed invisible from this side.
      def accept_search_filter! : Nil
        return unless @search_filter_open
        sync_search_picker!
        term = FilterPicker.accept(@search_picker_rows, @search_picker_selected, @search_filter_field.text)
        return unless term
        # **Which overload matters.** With no groups the term goes
        # where the default grouping would put it, by kind. With
        # groups, it goes to the group whose `+ filter` was pressed --
        # naming the group on an ungrouped query would drop an
        # `@context` into the projects group, which is the asymmetry
        # `Query`'s two overloads exist for.
        query = if @search_query.groups.empty?
                  @search_query.with_term(term)
                else
                  @search_query.with_term(search_filter_group, term)
                end
        set_search_query!(query)
        close_search_filter!
      end

      private def search_filter_type_char(ch : Char) : Nil
        return unless @search_filter_field.insert_char(ch)
        sync_search_picker!
      end

      # Backspace in the empty filter field takes the last chip, the
      # way it takes the last scope chip from an empty `in:`.
      private def search_backspace_tag? : Bool
        return false unless @search_focus == SEARCH_FOCUS_FILTER && @search_filter_field.empty?
        return false if @search_query.terms.empty?
        drop_last_search_tag!
        true
      end

      def drop_last_search_tag! : Nil
        return if (last = @search_query.terms.last?).nil?
        # `#without_term` names the term itself and passes `groups:`,
        # so it keeps an explicit grouping where `copy_with(tags:)`
        # would re-default it.
        set_search_query!(@search_query.without_term(last))
      end

      private def set_search_query!(query : Search::Query) : Nil
        @search_query = query
      end

      # Enter. The typed `in:` names become chips first, then the
      # query runs, then the result is a reference in the main pane.
      #
      # **Exactly one transient, fixed to the overlay** (#507, Paul's
      # W13 line). This used to mint one reference per distinct query --
      # "created by searching, listed, explicitly removed" (note 81 §3)
      # -- so a session that refined a query five times listed five
      # searches under SEARCHES, every one of them a handle nobody had
      # asked to keep. Now the drawer holds one unkept reference,
      # `@search_transient`: a new query *retargets* it (the same handle
      # asking a different question, `Reference#retarget!`'s reason),
      # and it becomes a second thing only through `#keep_search!`,
      # which is the one act that promotes a search into a view. The
      # listing and the removal are still #497's; they just never see
      # more than one of these.
      def submit_search! : Nil
        parsed = SearchDrawer.parse_scope(@search_scope_field.text) do |name|
          if id = @notes.resolve_title(name)
            @notes.find(id).try(&.stable_id)
          end
        end
        @search_unknown = parsed.unknown
        @search_scope_field.clear
        set_search_query!(SearchDrawer.with_places(
          @search_query.copy_with(text: @search_field.text), parsed.places))
        return unless @search_query.runnable?
        source = VirtualNote::SearchSource.new(@search_query)
        note = source.build(@db.db)
        @search_result = note.document
        # The one place a result is made is the one place its query is
        # recorded, immediately beside it, so the pair cannot drift.
        # Note this is `@search_query` *after* the `#set_search_query!`
        # above folded in the typed text and the scope -- the query the
        # source was built from, which is what the answer describes.
        @search_result_query = @search_query
        # A regex that does not compile runs nothing and creates no
        # reference (note 81 §11.7): the status line carries the reason
        # and the pane keeps showing what it showed. It is recorded
        # above rather than below this line for that reason: the failure
        # describes that query and goes stale with it.
        return if note.document.try(&.failed?)
        if ref = @search_transient
          ref.retarget!(source, @db.db)
        else
          ref = VirtualNote::Reference.new(source, note)
          @references << ref
          @search_transient = ref
        end
        show_reference!(ref)
        # `#show_reference!` hands the keys to the pane; the drawer keeps
        # them, because the next act after seeing a result is usually
        # refining the query.
        @mode = Mode::Search
      end

      # `Search in X...` (#499): the tree's selected note -- the one the
      # menu was opened on -- joins the scope as an include, and the
      # drawer opens on it. Never an exclude: exclusion is a chip's
      # right-click and nothing else.
      def search_in_selected! : Nil
        return unless row = @tree.selected_row
        set_search_query!(SearchDrawer.with_place(@search_query, row.item.stable_id))
        open_search!
      end

      # One typing path for the real keyboard and a scripted `type:`
      # (`App#type_char`'s `Mode::Search` arm): the focused field takes
      # the character, and if that field is the filter's, the offer
      # follows it here rather than a frame later.
      private def search_type_char(ch : Char) : Nil
        if @search_focus == SEARCH_FOCUS_FILTER
          search_filter_type_char(ch)
        else
          search_focused_field.insert_char(ch)
        end
      end

      def search_paste! : Nil
        text = clipboard_single_line
        return if text.empty?
        search_focused_field.insert(text)
      end

      # Backspace in an empty `in:` field takes the last chip; anywhere
      # else it is the field's own backspace.
      private def search_backspace_chip? : Bool
        return false unless @search_focus == SEARCH_FOCUS_IN && @search_scope_field.empty?
        return false if @search_query.scope.empty?
        set_search_query!(SearchDrawer.without_last_place(@search_query))
        true
      end

      # Whether Backspace would take a chip or a tag rather than a
      # character: the two predicates above, without what they do.
      private def search_can_drop_last? : Bool
        (@search_focus == SEARCH_FOCUS_IN && @search_scope_field.empty? && !@search_query.scope.empty?) ||
          (@search_focus == SEARCH_FOCUS_FILTER && @search_filter_field.empty? && !@search_query.terms.empty?)
      end

      # `"search-drop-last"`: Backspace in an empty `in:` field takes the
      # last chip, and in an empty filter field the last tag.
      private def search_drop_last! : Nil
        search_backspace_chip? || search_backspace_tag?
        nil
      end

      # --- input -----------------------------------------------------------

      private def update_search : Nil
        # The filter field is a layer inside the drawer, and its four
        # keys unwind one layer at a time (#285's rule for the pairs
        # editor): Escape closes the field and not the strip, Enter
        # accepts a term and does not run the search, Up and Down move
        # the offer. Everything else is the field's own typing.
        #
        # The rows are `Keys::DefaultRows.dialogs`' Search chains. In
        # `SearchKeys`, Shift+Ctrl/Cmd+F again closes -- "a trigger that
        # cannot undo itself is one people press twice".
        if @search_filter_open
          return if dispatch_keys(Keys::Chain::SearchFilterCommit) { |row| fire!(row); true }
          dispatch_keys(Keys::Chain::SearchFilterKeys) { |row| fire!(row); true }
        else
          return if dispatch_keys(Keys::Chain::SearchCommit) { |row| fire!(row); true }
        end
        dispatch_keys(Keys::Chain::SearchKeys) { |row| fire!(row); true }
        if key_input.mods.accel?
          update_text_field_accel
        else
          # Backspace in an empty scope or filter field takes the last chip
          # or tag, and the field keeps nothing to delete. With none to
          # take, the row declines and the field's own keys run.
          dropped = dispatch_keys(Keys::Chain::SearchChip) do |row|
            next false unless search_can_drop_last?
            fire!(row)
            true
          end
          update_text_field_keys unless dropped
          while (ch = Raylib.get_char_pressed) != 0
            search_type_char(ch.chr)
          end
          # After Backspace, Delete, a paste or a keystroke: the offer
          # follows the text, once per change.
          sync_search_picker!
        end

        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        return if handle_matrix_mouse(mx, my)
        if Raylib::MouseButton::Right.pressed?
          if in_search_drawer?(mx, my)
            handle_search_right_click(mx, my)
          elsif @panes.tree.contains?(mx, my)
            handle_right_click(mx, my)
          end
          return
        end
        handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
        wheel = Raylib.get_mouse_wheel_move
        return if wheel == 0
        if @panes.tree.contains?(mx, my)
          @tree_scroll.scroll(-(wheel * 3).to_i)
        elsif !handle_matrix_wheel(mx, my, wheel) && !handle_calendar_wheel(mx, my, wheel)
          @body_scroll.scroll(-(wheel * 3).to_i) if in_body_pane?(mx, my)
        end
      end

      # A click inside the strip, from any mode. Reached through
      # `App#handle_click` so a real press and `#run_script`'s
      # `click:x:y` land in one place. A click anywhere in the strip
      # gives the drawer the keys.
      #
      # **One method per row.** The strip is rows, a press lands in one
      # of them, and each row's arms live in a method of their own --
      # so "is there an arm for this control" is answered by reading one
      # short method rather than thirty branches. This used to be a
      # single router that grew an arm for every control #507 added,
      # which is exactly the shape that hid the missing right-click arm
      # on #499: a routing method big enough that an absent arm reads as
      # a present one. The picker is asked before the rows because it
      # floats above them, and outside `#in_search_drawer?` because it
      # is drawn outside the strip.
      def handle_search_click(px : Int32, py : Int32) : Nil
        if index = search_picker_row_at(px, py)
          @search_picker_selected = index
          @actions["search-filter-accept"].call
          return
        end
        return unless in_search_drawer?(px, py)
        @mode = Mode::Search unless @mode == Mode::Search
        # **All four row handlers, and which of them a frame has actually
        # witnessed (#534).** The shared hazard is that closing the
        # completion field can un-wrap a group row, and the strip is
        # anchored to the footer, so a row fewer moves every rectangle in
        # it. `#search_row_at` above chooses the row on the pre-close
        # layout, so any handler that closes before it measures asks two
        # layouts one question.
        #
        #   group row   measures first   #510, fixed v1.45.2, has a frame
        #   acts row    measures first   #517, written that way, see below
        #   find row    measures first   #534, MEASURED red then green
        #   `in:` row   measures first   #534, MEASURED red then green
        #
        # **#510's fix named the first of those and nothing recorded that
        # the others existed**, which is how this came back eleven months
        # of comments later. The table is here so the next person does not
        # have to rediscover which were checked; an enumeration that lists
        # only the broken members is a sweep.
        #
        # `Save as view...` and the transient `x` have **no frame of their
        # own for the ordering**, and that is a deliberate shortfall with
        # a reason. They are resolved by the same
        # `#resolve_search_find_row_click` the toggles are, so the toggle
        # frame witnesses that function running before the close, and
        # there is one call site rather than two; their own rectangles
        # have had a frame since #517's `search-save-clicked-at-minimum`.
        # What is unwitnessed is only the combination, and it cannot
        # differ from the parts. A scenario for it would need a transient
        # first, and `search-submit` may close the completion field --
        # which would remove the precondition without the frame saying so
        # and leave a scenario reporting green forever.
        #
        # A spec cannot hold it either: **no `ui/spec` file reaches `App`
        # at all** -- every one requires an extracted module, which is why
        # `press_route_spec.cr` exists -- so a spec-level witness needs
        # this dispatch extracted the way `PressRoute` was. That is worth
        # doing and is not this ticket.
        row = search_row_at(py)
        # **Every arm but the first is a computed row since #517**, and
        # the order matters: with nothing wrapped `search_acts_row` is
        # 0 and `search_status_row` is `search_scope_row`, so the
        # earlier arm wins and the later one is unreachable -- which is
        # the behaviour this had when the rows were literals.
        if row == SEARCH_FIND_ROW
          handle_search_find_row_click(px, py)
        elsif row == search_acts_row
          handle_search_acts_row_click(px, py)
        elsif row == search_scope_row
          handle_search_scope_row_click(px, py)
        elsif row == search_status_row
          # A line of text with no controls on it. Named rather than
          # left to the `else`, which would hand it to the groups.
        else
          # The rows below the fixed ones are a group's rows or the
          # `+ group` row (#507 AC 3), and which is which is arithmetic
          # rather than a constant. `#search_group_at` answers it; a row
          # past the last group is the `+ group` row.
          if group = search_group_at(row)
            handle_search_group_row_click(px, py, group)
          else
            handle_search_add_group_row_click(px, py)
          end
        end
      end

      # Which of the strip's rows `py` is on. Row 0 is the toggles,
      # `Find` and its field; what each row after it means is
      # `#search_acts_row`, `#search_scope_row`, `#search_status_row`
      # and then the group rows, because since #517 two of those rows
      # exist only at some window widths.
      private def search_row_at(py : Int32) : Int32
        {(py - search_drawer_bounds[1] - SEARCH_PAD) // SEARCH_ROW_H, 0}.max
      end

      # The group whose rows include drawer row `row`, or nil for the
      # `+ group` row below them all. A row past the end is the
      # `+ group` row rather than a raise: the strip can be clicked on
      # the frame a group is removed, and that is the ordinary race
      # `Query`'s own out-of-range verbs already treat as a no-op.
      private def search_group_at(row : Int32) : Int32?
        at = search_fixed_rows
        @search_query.groups.each_index do |index|
          span = search_group_rows(index)
          return index if row < at + span
          at += span
        end
        nil
      end

      private def search_hit?(px : Int32, py : Int32, x : Int32, y : Int32, w : Int32, h : Int32) : Bool
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Row 0: a toggle acts, the two acts at the right end act, and
      # the `Find` field takes the keys. A press on the row while the
      # filter field is open closes the field first, so the press
      # lands on a strip in its resting shape.
      # **The press is resolved against the strip as drawn, and the
      # completion field is closed afterwards (#534).**
      #
      # Closing that field can un-wrap a group row, and the strip is
      # anchored to the footer, so one row fewer moves every rectangle
      # in it. `#search_row_at` has already chosen this row using the
      # pre-close layout one call up, so measuring after the close
      # asked two different layouts one question. Measured at 800x450
      # on the ten-chip fixture, where the strip is 154 tall with the
      # field open and 130 with it shut: a press on the `Aa` toggle at
      # its drawn y did nothing at all, and `search_filter_open` going
      # false was the only effect -- the press arrived, closed the
      # field, and was then tested 24px away. The two bands cannot even
      # overlap (row 0 is 281..304 open, the toggles are drawn 307..326
      # shut), so **every control on this row was dead in that state**,
      # not merely some of them.
      #
      # The close still happens on every path, including the ones that
      # act: a press anywhere on this row returns the strip to its
      # resting shape, which is what the line it replaces was for.
      private def handle_search_find_row_click(px : Int32, py : Int32) : Nil
        resolve_search_find_row_click(px, py)
        close_search_filter! if @search_filter_open
      end

      private def resolve_search_find_row_click(px : Int32, py : Int32) : Nil
        each_search_toggle do |name, _, _, greyed, x, y, w|
          next unless search_hit?(px, py, x, y, w, SEARCH_CHIP_H)
          @actions[name].call unless greyed
          return
        end
        # `Save as view...` and the transient `x` live here since AC 3
        # gave the filters row to the groups -- unless #517's split has
        # moved them down, in which case these two rectangles are on
        # another row and the hit test says so on its own. The call is
        # unconditional for that reason: a second `wrapped?` test here
        # would be a second place to get the answer wrong.
        return if handle_search_acts_click(px, py)
        fx, fy, fw, fh = search_field_bounds
        @search_focus = SEARCH_FOCUS_FIND if search_hit?(px, py, fx, fy, fw, fh)
      end

      # The acts on the row of their own that #517's split gives them at
      # narrow widths. Nothing else is on it.
      #
      # **Measured before the filter field is closed, not after, and
      # that is deliberately not what its two neighbours do.** Closing
      # that field can un-wrap a group row, and the strip is anchored to
      # the footer, so one row fewer moves every rectangle on this one.
      # #510 is that defect, `#handle_search_group_row_click` is where
      # it was fixed, and `#handle_search_find_row_click` and
      # `#handle_search_scope_row_click` still open with the close.
      # Those two are read rather than measured and are not changed
      # here; this row is new and starts on the fixed side of it rather
      # than inheriting the pattern from the rows beside it.
      private def handle_search_acts_row_click(px : Int32, py : Int32) : Nil
        return if handle_search_acts_click(px, py)
        close_search_filter! if @search_filter_open
      end

      # `Save as view...` then the transient `x`, wherever they are.
      # True when one of them took the press.
      #
      # **The order against the `Find` field no longer decides
      # anything, and that is the fix rather than a detail of it.**
      # These two were tested before the field and reached it first at
      # every width; what changed is that they can no longer be in the
      # same pixels as it, so whichever is asked first gets the same
      # answer. #517 was that ordering meeting an overlap the layout
      # was free to create.
      private def handle_search_acts_click(px : Int32, py : Int32) : Bool
        sx, sy, sw, sh = search_save_bounds
        if search_hit?(px, py, sx, sy, sw, sh)
          @actions["search-keep"].call
          return true
        end
        # #538's archived toggle, tested with these two because it lives
        # in their chain and cannot overlap them -- `#search_acts_w`
        # counts all three, so `#row_split` keeps the field clear of the
        # lot.
        #
        # Dispatched through the action table rather than calling
        # `SearchDrawer.toggle_archived` here, so the click and the
        # scripted verb are the same path. #561 is the ticket for what
        # that table does when a name is wrong -- nothing, silently --
        # which is why the scenario drives the action by name.
        ax, ay, aw, ah = search_archived_bounds
        if search_hit?(px, py, ax, ay, aw, ah)
          @actions["search-archived-toggle"].call
          return true
        end
        dx, dy, dw, dh = search_discard_bounds
        if search_hit?(px, py, dx, dy, dw, dh)
          @actions["search-discard"].call
          return true
        end
        false
      end

      # The `in:` field and its chips take the keys; a chip's exclusion
      # is its right-click, not a click.
      #
      # Same ordering as row 0 and for the same reason (#534): resolved
      # against the strip as drawn, closed afterwards. **This row's
      # defect was reasoned rather than measured** -- the ten-chip probe
      # read row 0 -- so it is fixed on the strength of carrying the
      # identical opening line rather than on a frame of its own, and
      # that is said here rather than left to look like a measurement.
      private def handle_search_scope_row_click(px : Int32, py : Int32) : Nil
        resolve_search_scope_row_click(px, py)
        close_search_filter! if @search_filter_open
      end

      private def resolve_search_scope_row_click(px : Int32, py : Int32) : Nil
        sx, sy, sw, sh = search_scope_field_bounds
        if search_hit?(px, py, sx, sy, sw, sh)
          @search_focus = SEARCH_FOCUS_IN
          return
        end
        each_search_chip do |_, _, x, y, w|
          next unless search_hit?(px, py, x, y, w, SEARCH_CHIP_H)
          @search_focus = SEARCH_FOCUS_IN
          return
        end
      end

      # One group's row and the rows its chips wrap onto (#507 AC 3):
      # the group's own `+ filter`, its `any`/`all`, a term chip's `x`,
      # and the `x` that removes the whole group.
      private def handle_search_group_row_click(px : Int32, py : Int32, group : Int32) : Nil
        bx, by, bw, bh = search_group_filter_bounds(group)
        if search_hit?(px, py, bx, by, bw, bh)
          if @search_filter_open && group == search_filter_group
            @search_focus = SEARCH_FOCUS_FILTER
          else
            # Which group the completion is adding to is retained
            # before it opens, so the accept knows where the term goes.
            @search_filter_group = group
            @actions["search-filter"].call
          end
          return
        end
        # **Every rectangle below is measured BEFORE the field closes,
        # because closing it moves them.**
        #
        # `#search_filter_w` is `SEARCH_FILTER_W` (120) while the field
        # stands where a group's `+ filter` button was, and about 57 when
        # it is the button again. That 63px difference feeds
        # `#search_group_placement`, so closing the field can un-wrap a
        # row -- which changes `#search_group_rows` and therefore
        # `#search_drawer_h`. The strip is anchored to the footer, so one
        # row fewer moves **every** row in it.
        #
        # `close_search_filter!` used to run one line above the first
        # `#search_group_join_bounds` call, and the hit tests then ran
        # against a layout that did not exist when the press landed.
        # Measured at 800x450 with ten chips on one group: the strip is
        # 154 tall with the field open and 130 closed, so the `any`/`all`
        # chip a person clicked at y 331 was hit-tested at y 355 -- one
        # row out, every time, with the field closing as the only visible
        # effect. The term chips' `x` and the group's own `x` were wrong
        # by the same row.
        #
        # The `+ filter` arm above is unaffected and always was, because
        # it is asked before the close. That is the tell: the one control
        # on these rows that still worked was the one that opens the
        # field.
        join_rect = search_group_join_bounds(group)
        remove_rect = search_group_remove_bounds(group)
        chips = [] of {Search::Term, Int32, Int32, Int32}
        each_search_tag_chip do |index, term, _, x, y, w|
          chips << {term, x, y, w} if index == group
        end
        # The close still happens, and still here rather than at the top
        # of the method: a press anywhere else on a group row dismisses
        # the open field, which is the behaviour. Only the *measuring*
        # moved above it.
        close_search_filter! if @search_filter_open
        jx, jy, jw, jh = join_rect
        if search_hit?(px, py, jx, jy, jw, jh)
          set_search_query!(SearchDrawer.toggle_join(@search_query, group))
          return
        end
        chips.each do |(term, x, y, w)|
          next unless search_hit?(px, py, x, y, w, SEARCH_CHIP_H)
          set_search_query!(@search_query.without_term(group, term)) if on_search_tag_remove?(px, x, w)
          return
        end
        rx, ry, rw, rh = remove_rect
        set_search_query!(@search_query.without_group(group)) if search_hit?(px, py, rx, ry, rw, rh)
      end

      # The `+ group` row: `+ group`, and -- only while the query holds
      # no groups at all -- the one `+ filter`, which adds under the
      # default grouping rather than to any group. `Save as view...`
      # and the transient `x` are deliberately not here; W11-B moved
      # them to row 0 when the filters row became the group rows.
      private def handle_search_add_group_row_click(px : Int32, py : Int32) : Nil
        if @search_query.groups.empty?
          bx, by, bw, bh = search_filter_bounds
          if search_hit?(px, py, bx, by, bw, bh)
            @search_filter_open ? (@search_focus = SEARCH_FOCUS_FILTER) : @actions["search-filter"].call
            return
          end
        end
        close_search_filter! if @search_filter_open
        gx, gy, gw, gh = search_add_group_bounds
        @actions["search-group-add"].call if search_hit?(px, py, gx, gy, gw, gh)
      end

      # The chip's right-click (#499, Paul 2026-09-07): include becomes
      # exclude and back. The only gesture for it, so that the tree menu
      # never grows an "Exclude from search" row.
      def handle_search_right_click(px : Int32, py : Int32) : Nil
        each_search_chip do |place, _, x, y, w|
          next unless px >= x && px < x + w && py >= y && py < y + SEARCH_CHIP_H
          set_search_query!(SearchDrawer.toggle_exclude(@search_query, place.stable_id))
          return
        end
        # A term chip takes the same gesture (#507): include becomes
        # exclude and back, drawn with a leading `-`. Which of
        # `Query#with_exclusion`'s two overloads that means is drawer
        # policy and lives in `SearchDrawer.exclude`, where a spec can
        # reach it -- nothing can spec this method.
        each_search_tag_chip do |group, term, _, x, y, w|
          next unless px >= x && px < x + w && py >= y && py < y + SEARCH_CHIP_H
          set_search_query!(SearchDrawer.exclude(@search_query, group, term))
          return
        end
      end

      # --- drawing ---------------------------------------------------------

      # The strip: a rule along its top, the toggles and the `Find`
      # field, then the chips and the `in:` field, with the acts and
      # the status on those two rows or on rows of their own (#517).
      # Nothing here is drawn unless the strip is open, and everything
      # here lands inside `drawer` -- the region the manifest declares on
      # the same predicate.
      def draw_search_drawer : Nil
        # The first of the strips between the panes and the footer, so the
        # strips' part of a reaching footer band is painted here, open or
        # not (REVIEW 1947 B, app_edge_band.cr). A strip that fills itself,
        # the drawer or an offer, covers it, as a panel does.
        paint_reach_bands_in(reach_panes[:strips])
        return unless @search_open
        x, y, w, h = search_drawer_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        Raylib.draw_rectangle(x, y, w, 1, search_rule_color)
        focused = @mode == Mode::Search

        each_search_toggle do |_, label, lit, greyed, tx, ty, tw|
          Raylib.draw_rectangle(tx, ty, tw, SEARCH_CHIP_H, Chrome.selection) if lit
          # Outlined whether lit, unlit or greyed: all three are states
          # of a control (#529).
          draw_control_outline(tx, ty, tw)
          color = greyed ? search_greyed_color : (lit ? search_chip_on_color : search_chip_off_color)
          draw_text(label, tx + SEARCH_CHIP_PAD, ty + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, color)
        end

        row1_text_y = search_row_y(SEARCH_FIND_ROW) + (SEARCH_ROW_H - MENU_FONT_SIZE) // 2
        fx, fy, fw, fh = search_field_bounds
        draw_text(SearchDrawer::FIND_LABEL, fx - SEARCH_GAP - measure_text(SearchDrawer::FIND_LABEL, MENU_FONT_SIZE),
          row1_text_y, MENU_FONT_SIZE, search_label_color)
        draw_search_field(@search_field, fx, fy, fw, fh, focused && @search_focus == SEARCH_FOCUS_FIND)
        draw_search_acts

        row2_text_y = search_row_y(search_scope_row) + (SEARCH_ROW_H - MENU_FONT_SIZE) // 2
        draw_text(SearchDrawer::IN_LABEL, TEXT_X, row2_text_y, MENU_FONT_SIZE, search_label_color)
        each_search_chip do |place, label, cx, cy, cw|
          Raylib.draw_rectangle(cx, cy, cw, SEARCH_CHIP_H, Chrome.selection) unless place.exclude
          # An excluded scope chip is still a chip you can click to drop
          # (#529): before this it was the fill alone that said so, and
          # excluding one removed the only sign it was operable.
          draw_control_outline(cx, cy, cw)
          draw_text(label, cx + SEARCH_CHIP_PAD, cy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, place.exclude ? search_chip_off_color : search_chip_on_color)
        end
        sx, sy, sw, sh = search_scope_field_bounds
        draw_search_field(@search_scope_field, sx, sy, sw, sh, focused && @search_focus == SEARCH_FOCUS_IN)
        draw_search_status

        draw_search_group_rows(focused)
        draw_search_picker
      end

      # **The strip's one visual rule: an outline means "this is a
      # control" (#529).**
      #
      # It is a permanent property of the element and never of its
      # state. The three properties on these rows each carry exactly one
      # distinction, and before this they carried two between them:
      #
      #   * **outline** -- is this operable *at all*: control or label;
      #   * **fill** -- is this control currently *on*;
      #   * **text colour** -- on (`search_chip_on_color`), off
      #     (`search_chip_off_color`), or unavailable (`search_greyed_color`).
      #
      # A greyed control keeps its outline: it is still a control, and
      # that it cannot be used *now* is what the colour says. Separating
      # those two is what stops `Save as view...` before the first Enter
      # from reading as a label.
      #
      # Why not a fourth grey: raylib offers three and this file has
      # spent all of them -- `LIGHTGRAY` greyed, `GRAY` both label and
      # off-chip, `DARKGRAY` the border -- so a colour fix means a tone
      # whose whole job is being not-quite-another-tone, and control-ness
      # would stay a shade rather than a shape.
      #
      # **This is what Paul reported in #510 and it took two days to
      # read.** He clicked the greyed word `and`, which is a label
      # painted in `search_label_color` -- the same `Chrome.hint` as
      # `search_chip_off_color`, same size, same row as the chips beside it.
      # The model is unchanged and correct: `chips_pass?` is
      # `query.groups.all?`, groups are ANDed, and `and` says so
      # accurately. It was never a wrong word, only a word wearing a
      # control's clothes.
      private def draw_control_outline(x : Int32, y : Int32, w : Int32) : Nil
        draw_thin_outline(x, y, w, SEARCH_CHIP_H, search_border_color)
      end

      # `Save as view...` and the transient `x`, at row 0's right end.
      #
      # Greyed until there is a transient to keep or discard, and drawn
      # either way so the row reads the same before and after the first
      # Enter. Note 99 §15 gives the two acts different weights and the
      # same glyph: this `x` discards something never written, where a
      # group's `x` drops a row and the tree's deletes a note.
      private def draw_search_acts : Nil
        sx, sy, sw, _ = search_save_bounds
        dx, dy, dw, _ = search_discard_bounds
        act = @search_transient ? search_chip_on_color : search_greyed_color
        # #538's archived toggle, drawn with these two because it shares
        # their row and their right-anchored chain -- but **lit by the
        # query rather than greyed by the transient**. Save and discard
        # act on a result that may not exist yet; this one changes what
        # the next search will look at, which is meaningful before the
        # first Enter and after it.
        ax, ay, aw, _ = search_archived_bounds
        draw_control_outline(ax, ay, aw)
        draw_text(SearchDrawer::ARCHIVED_LABEL, ax + SEARCH_CHIP_PAD,
          ay + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
          @search_query.include_archived? ? search_chip_on_color : search_greyed_color)
        # Outlined even with no transient to keep or discard (#529).
        # These two are the clearest case for separating control-ness
        # from availability: greyed, unoutlined and sitting in a row of
        # words, `Save as view...` read as a caption rather than as a
        # button waiting for its first Enter.
        draw_control_outline(sx, sy, sw)
        draw_control_outline(dx, dy, dw)
        draw_text(SearchDrawer::SAVE_LABEL, sx + SEARCH_CHIP_PAD,
          sy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, act)
        draw_text(SearchDrawer::DISCARD_LABEL, dx + SEARCH_CHIP_PAD,
          dy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, act)
      end

      # The status line, right-anchored on whichever row #517's split
      # put it.
      #
      # **Elided from the left on its own row, and only there.** Once
      # the status has a row to itself there is nothing further to give
      # it -- it already has the strip's width less both margins -- and
      # a string wider than that has nowhere to go but off the left
      # edge and across the `in:` label, which is exactly what it did
      # at 500x300 before this: drawn from x=7 against a 10px margin.
      # Where it still shares the row it cannot overrun, because
      # sharing the row is the case where the field got its floor and
      # therefore the status starts at least `SEARCH_FIELD_MIN_W +
      # SEARCH_GAP` right of the field's own x.
      #
      # `.elide_left` carries why the left end goes rather than the
      # right: the right end is #529's staleness marker.
      private def draw_search_status : Nil
        status = search_status
        return if status.empty?
        if search_scope_split[2]
          status = SearchDrawer.elide_left(status, @window_w - 2 * TEXT_X) do |text|
            measure_text(text, MENU_FONT_SIZE)
          end
        end
        draw_text(status, @window_w - TEXT_X - measure_text(status, MENU_FONT_SIZE),
          search_row_y(search_status_row) + (SEARCH_ROW_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, search_label_color)
      end

      # Rows 3 and down (#507 AC 3, W11-B): one row per group -- its
      # label, its `any`/`all`, its chips, its own `+ filter` and its
      # own `x` -- and then the `+ group` row underneath them all.
      private def draw_search_group_rows(focused : Bool) : Nil
        groups = @search_query.groups
        groups.each_with_index do |group, index|
          text_y = search_row_y(search_group_first_row(index)) + (SEARCH_ROW_H - MENU_FONT_SIZE) // 2
          draw_text(search_group_label(index), TEXT_X, text_y, MENU_FONT_SIZE, search_label_color)
          # The join chip, lit on `all`. Lit-means-`all` rather than
          # lit-means-set, because `any` is the value a group is born
          # with: a strip of lit chips saying `any` would be four
          # controls announcing their default.
          jx, jy, jw, _ = search_group_join_bounds(index)
          Raylib.draw_rectangle(jx, jy, jw, SEARCH_CHIP_H, Chrome.selection) if group.join.all?
          # **The chip immediately right of the label Paul clicked**
          # (#529). On `any` -- the value a group is born with -- it had
          # no fill and no outline, so the row read as three grey words
          # of which one happened to be operable.
          draw_control_outline(jx, jy, jw)
          draw_text(SearchDrawer.join_label(group.join), jx + SEARCH_CHIP_PAD,
            jy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
            group.join.all? ? search_chip_on_color : search_chip_off_color)
          rx, ry, rw, _ = search_group_remove_bounds(index)
          draw_control_outline(rx, ry, rw)
          draw_text(SearchDrawer::DISCARD_LABEL, rx + SEARCH_CHIP_PAD,
            ry + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, search_chip_off_color)
          draw_search_filter_control(index, focused)
        end

        each_search_tag_chip do |_, term, text, cx, cy, cw|
          Raylib.draw_rectangle(cx, cy, cw, SEARCH_CHIP_H, Chrome.selection) unless term.exclude
          # Left-click drops the term and right-click flips exclude
          # (#499), so an excluded chip is doubly operable and was drawn
          # with nothing at all saying so (#529).
          draw_control_outline(cx, cy, cw)
          draw_text(text, cx + SEARCH_CHIP_PAD, cy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, term.exclude ? search_chip_off_color : search_chip_on_color)
        end

        add_text_y = search_row_y(search_add_group_row) + (SEARCH_ROW_H - MENU_FONT_SIZE) // 2
        draw_text(search_group_label(groups.size), TEXT_X, add_text_y, MENU_FONT_SIZE, search_label_color)
        # With no groups at all the one `+ filter` shares this row, and
        # adds under the default grouping rather than to any group.
        draw_search_filter_control(0, focused) if groups.empty?
        gx, gy, gw, gh = search_add_group_bounds
        draw_thin_outline(gx, gy, gw, gh, search_border_color)
        draw_text(SearchDrawer::GROUP_LABEL, gx + SEARCH_CHIP_PAD,
          gy + (gh - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, search_chip_on_color)
      end

      # One group's `+ filter`: the button, or the field standing where
      # it was while a term is being typed into that group.
      private def draw_search_filter_control(index : Int32, focused : Bool) : Nil
        bx, by, bw, bh = @search_query.groups.empty? ? search_filter_bounds : search_group_filter_bounds(index)
        if @search_filter_open && index == search_filter_group
          draw_search_field(@search_filter_field, bx, by, bw, bh,
            focused && @search_focus == SEARCH_FOCUS_FILTER)
        else
          draw_thin_outline(bx, by, bw, bh, search_border_color)
          draw_text(SearchDrawer::FILTER_LABEL, bx + SEARCH_CHIP_PAD,
            by + (bh - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, search_chip_on_color)
        end
      end

      # The completion over the filter field, the link picker's box
      # turned upward: filled, outlined, the selected row highlighted,
      # the count right-aligned where the picker puts a tree path, and a
      # row the query cannot hold yet in the greyed colour.
      private def draw_search_picker : Nil
        return unless bounds = search_picker_bounds
        x, y, w, h = bounds
        rows = @search_picker_rows
        visible = {rows.size, SEARCH_PICKER_ROWS}.min
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, link_picker_border_color)
        each_visible_list_row(rows, @search_picker_scroll, y + SEARCH_PICKER_PAD,
          visible, @search_picker_selected) do |row, i, row_y|
          Raylib.draw_rectangle(x + 1, row_y - 2, w - 2, ROW_HEIGHT, Chrome.selection) if i == @search_picker_selected
          color = row.acceptable? ? search_chip_on_color : search_greyed_color
          draw_text(row.label, x + SEARCH_PICKER_PAD, row_y, MENU_FONT_SIZE, color)
          count = row.count.to_s
          draw_text(count, x + w - SEARCH_PICKER_PAD - measure_text(count, MENU_FONT_SIZE), row_y,
            MENU_FONT_SIZE, link_picker_detail_color)
        end
      end

      # One field: an outline, and the text with a caret only in the
      # field that has the keys -- two carets would be two claims.
      private def draw_search_field(field : RaylibWidgets::LineEdit, x : Int32, y : Int32,
                                    w : Int32, h : Int32, focused : Bool) : Nil
        draw_thin_outline(x, y, w, h, focused ? search_border_color : search_rule_color)
        text_y = y + (h - MENU_FONT_SIZE) // 2
        # Scrolled to its caret within the box, focused or not
        # (lane-lineedits); all three fields are `drawer.search.field`.
        draw_boxed_line_edit(field, "drawer.search.field", {x, y, w, h}, x + SEARCH_CHIP_PAD, text_y,
          MENU_FONT_SIZE, marks: focused, color: Palette.text)
      end
    end
  end
end

module Burl
  module UI
    @[Part("window")]
    class App
      # --- smart views (#500) ---------------------------------------------
      #
      # A kept search is a note of `Note::VIEW_FORMAT` whose blocks are
      # the query's clauses (`Burl::SmartView`), hidden from every
      # selection surface by `Notes#all` and travelling with the file.
      # Here it is only ever *made* from the drawer's query and *opened*
      # into the references the CONTEXT pane lists (#497); editing a
      # clause is the smart-view editor's, which Paul asked for as its
      # own piece rather than a text box.

      # Keep the drawer's query: the transient becomes a view, titled by
      # its label. A query that has not run keeps nothing.
      #
      # This is the one act that promotes a search (#507, W7), and the
      # overlay goes away on it -- Paul, note 99 entry 5: "the context is
      # where I edit the filters and search field so the search overlay
      # should go away at this point". The reference is the view's now,
      # still shown in the pane with the keys on it; the drawer closes
      # emptied, so the next Ctrl+Shift+F starts a fresh transient
      # rather than retargeting a handle that belongs to a note in the
      # tree. Where the view is listed is burl-ca's lane (the tree); here
      # it is only made.
      def keep_search! : Nil
        return unless ref = @search_transient
        return unless (source = ref.source).is_a?(VirtualNote::SearchSource)
        # Through `SmartView.create!` rather than composing the three
        # arguments here, because #540 opened a second door onto this:
        # `burl_view_create` keeps a slice a person asked for, and a
        # view kept that way has to be the same note as this one --
        # root, `VIEW_FORMAT`, the query's clauses, the query's default
        # title. Two doors onto one thing that disagree about what they
        # produce is #510's lesson; one function is how they cannot.
        note = Burl::SmartView.create!(@notes, source.query)
        ref.view_id = note.id
        # #507: the tree's saved-view band draws from `@view_notes`, which
        # is refreshed here rather than waited for. Without it the view
        # the person just saved would not appear in the tree until the
        # next external write or reference refresh -- a gesture with no
        # visible result, which reads as the save having failed.
        seed_smart_views!
        # A row in `notes` is a change to the `.burl` exactly as any other
        # write is; the tree does not see it, but the lean tail must.
        @tail_autosaver.edited
        empty_search_drawer!
        close_search!
        @mode = Mode::Tasks if @shown
      end

      # Every smart view in the file, as a reference, once. Called where
      # the references are rebuilt so a view kept on another machine and
      # drained here appears without a restart, and a view deleted there
      # leaves the list.
      #
      # ## When this has to run, as a class rather than a list (#507)
      #
      # Since #507 this also rebuilds the tree's saved-view band, which
      # makes it the one place that answers "which views exist". The rule
      # is narrow enough to state and check:
      #
      #   **The band changes exactly when the set of `format='view'`
      #   rows changes.** Not when a note's body, format, icon or view
      #   changes; not when a non-view note is created or deleted.
      #
      # There are three ways that set can change, and each is covered
      # where it happens rather than by remembering to call this:
      #
      #   1. **Any `EditController` verb**, undo and redo included. They
      #      all funnel through `#refresh`, which fires
      #      `on_notes_changed` -- wired to this method in `#initialize`.
      #      `edit_controller_spec.cr` counts the callback per verb, so a
      #      verb added without it is a failing example.
      #   2. **This file's own three**: `#keep_search!` makes a view,
      #      `#delete_view!` removes one, `#commit_view_query!` rewrites
      #      one. Each calls this or refreshes what it changed.
      #   3. **A second writer** -- `burl-mcp`, another burl, a drain --
      #      through `#reload_from_disk!`'s external-change block, where
      #      it is called unconditionally beside the tree's own
      #      re-projection.
      #
      # The other eight `@tree.replace_items(@notes.all)` sites in this
      # app are re-snapshots after a *field* write (format, extension,
      # view, icon, rich spans, body) and one `Notes#create` of an
      # ordinary note in the link picker. None of them can change which
      # views exist, which is why none of them call this.
      #
      # That enumeration is the thing to re-derive rather than trust if
      # you add a writer. The reason to bother is note 104's chain and
      # undo, which are two faces of one defect: a view is a row the
      # tree deliberately cannot hold, so a verb that changes whether it
      # exists and rebuilds only `@tree` leaves a note that is in the
      # file and drawn nowhere, with no gesture in the app that recovers
      # it. Nothing raises and nothing logs.
      def seed_smart_views! : Nil
        views = @notes.views
        ids = views.map(&.id)
        # #507's band draws from here rather than from `Notes#views` per
        # frame: the band's height is part of the tree's layout, and
        # `#recompute_layout!` asks for it every frame.
        @view_notes = views
        # A view expanded and then deleted somewhere else would otherwise
        # keep its chevron open against nothing.
        @expanded_views = @expanded_views & ids.to_set
        @references.reject! { |ref| (id = ref.view_id) && !ids.includes?(id) }
        held = @references.compact_map(&.view_id)
        views.each do |view|
          next if held.includes?(view.id)
          parsed = Burl::SmartView.parse(view.body)
          ref = VirtualNote::Reference.open(VirtualNote::SearchSource.new(parsed.query), @db.db)
          ref.view_id = view.id
          @references << ref
        end
        # After the references, because #507's band reads a view's
        # clauses off its reference rather than re-parsing its body --
        # which is what keeps the band and the FILTERS section from
        # disagreeing about what a view says.
        rebuild_view_clauses!
      end

      # The kept views' titles, for the manifest: off `@view_notes`, which
      # the views band draws from, never a read made at write time, after
      # the database has closed (plan 430's audit; search-away-kept).
      def kept_view_titles : Array(String)
        @references.compact_map do |ref|
          (id = ref.view_id) ? @view_notes.find { |view| view.id == id }.try(&.title) : nil
        end
      end
    end
  end
end
