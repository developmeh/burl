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
    # While the drawer is open `#content_h` is `SEARCH_DRAWER_H` shorter
    # -- the same subtraction the shader offer already makes -- and
    # every pane, the CONTEXT scissor and `@visible_rows` follow, because
    # all of them are already written against `#content_h`. The strip
    # sits between the panes and the shader offer, full width. §11.4's
    # reason is the one that matters: **no result row can ever be hidden
    # under the drawer**, which an overlay cannot promise.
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
    class App
      # The strip's height with nothing wrapped: two pads around three
      # rows. Wrapped chip rows add `SEARCH_ROW_H` each.
      SEARCH_DRAWER_H = 82
      SEARCH_ROWS     =  3
      SEARCH_ROW_H    = 24
      SEARCH_PAD      =  5
      SEARCH_FIELD_H  = 22
      SEARCH_CHIP_H   = 20
      SEARCH_CHIP_PAD =  6
      SEARCH_CHIP_GAP =  4
      SEARCH_GAP      =  8
      SEARCH_CARET_W  =  2
      # The widest a typed query or scope line may grow, the rename
      # field's own limit.
      SEARCH_MAX_CHARS = RENAME_MAX_CHARS
      # The drawer's greys: the find panel's, under their own names for
      # `app_tasks.cr`'s reason.
      SEARCH_LABEL    = Raylib::GRAY
      SEARCH_BORDER   = Raylib::DARKGRAY
      SEARCH_RULE     = Raylib::LIGHTGRAY
      SEARCH_CHIP_OFF = Raylib::GRAY
      SEARCH_CHIP_ON  = Raylib::BLACK
      SEARCH_GREYED   = Raylib::LIGHTGRAY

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

      # The strip's height this frame: the base, plus a row for every
      # chip row past the first (#507 AC 10). Read by `#content_h`, so a
      # chip that wraps moves every pane up with it.
      def search_drawer_h : Int32
        return 0 unless @search_open
        SEARCH_DRAWER_H + (search_chip_rows - 1) * SEARCH_ROW_H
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

      private def search_row_y(row : Int32) : Int32
        search_drawer_bounds[1] + SEARCH_PAD + row * SEARCH_ROW_H
      end

      # Row 1's controls, left to right: the match mode, the four
      # kinds, `lines`. Yielded as `{name, label, lit, greyed, x, y, w}`
      # from one walk the drawing and the hit test share --
      # `#place_structured`'s rule.
      private def each_search_toggle(& : String, String, Bool, Bool, Int32, Int32, Int32 -> Nil) : Nil
        q = @search_query
        y = search_row_y(0) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        # `{name, label, lit, greyed, gap-before}`: the three groups are
        # separated by `SEARCH_GAP`, the chips inside one by
        # `SEARCH_CHIP_GAP`.
        toggles = [] of {String, String, Bool, Bool, Int32}
        toggles << {"search-match-next", SearchDrawer.match_label(q.match), q.match.regexp?, false, 0}
        Search::Query::ALL_KINDS.each_with_index do |kind, i|
          toggles << {App.search_kind_action(kind), SearchDrawer.kind_label(kind),
                      q.kinds.includes?(kind), false, i.zero? ? SEARCH_GAP : 0}
        end
        toggles << {"search-lines-next", SearchDrawer.lines_label(q), false, !q.context_lines_apply?, SEARCH_GAP}
        x = TEXT_X
        toggles.each do |(name, label, lit, greyed, gap)|
          x += gap
          w = measure_text(label, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
          yield name, label, lit, greyed, x, y, w
          x += w + SEARCH_CHIP_GAP
        end
      end

      # Where row 1's toggles end, which is where `Find` begins.
      private def search_toggles_end : Int32
        right = TEXT_X
        each_search_toggle { |_, _, _, _, x, _, w| right = x + w }
        right
      end

      # The `Find` field: after the toggles and the label, up to the
      # hint. The rectangle `drawer.search` names.
      def search_field_bounds : Tuple(Int32, Int32, Int32, Int32)
        x = search_toggles_end + SEARCH_GAP + measure_text(SearchDrawer::FIND_LABEL, MENU_FONT_SIZE) + SEARCH_GAP
        hint_w = measure_text(SearchDrawer::HINT, MENU_FONT_SIZE)
        w = {@window_w - TEXT_X - hint_w - SEARCH_GAP - x, 40}.max
        {x, search_row_y(0) + (SEARCH_ROW_H - SEARCH_FIELD_H) // 2, w, SEARCH_FIELD_H}
      end

      # Row 2's scope chips, after the `in:` label, one walk for the
      # drawing and both hit tests. Titles are looked up as they are
      # drawn: a chip holds a stable id (`search_drawer.cr` says why),
      # and `(gone)` is the answer for one the notebook no longer has.
      private def each_search_chip(& : Search::Place, String, Int32, Int32, Int32 -> Nil) : Nil
        y = search_row_y(1) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        x = TEXT_X + measure_text(SearchDrawer::IN_LABEL, MENU_FONT_SIZE) + SEARCH_GAP
        search_scope_chips.each do |(place, title)|
          label = SearchDrawer.chip_label(title, place.exclude)
          w = measure_text(label, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
          yield place, label, x, y, w
          x += w + SEARCH_CHIP_GAP
        end
      end

      private def search_chips_end : Int32
        right = TEXT_X + measure_text(SearchDrawer::IN_LABEL, MENU_FONT_SIZE) + SEARCH_GAP
        each_search_chip { |_, _, x, _, w| right = x + w + SEARCH_CHIP_GAP }
        right
      end

      # The `in:` field: after the chips, to the status text's left.
      def search_scope_field_bounds : Tuple(Int32, Int32, Int32, Int32)
        x = search_chips_end
        status_w = measure_text(search_status, MENU_FONT_SIZE)
        w = {@window_w - TEXT_X - status_w - SEARCH_GAP - x, 40}.max
        {x, search_row_y(1) + (SEARCH_ROW_H - SEARCH_FIELD_H) // 2, w, SEARCH_FIELD_H}
      end

      private def search_place_title(place : Search::Place) : String?
        id = @notes.resolve_stable_id(place.stable_id)
        id ? @tree.items.find { |note| note.id == id }.try(&.title) : nil
      end

      # --- row 3: the filters (#507) --------------------------------------

      # **The row's x-geometry never asks the strip's y.** The strip's
      # height is a function of how the chips wrap, and how they wrap is
      # a function of the room between the button and `Save as view...`
      # -- x alone. A placement that read `#search_row_y` would ask
      # `#search_drawer_bounds`, which asks `#search_drawer_h`, which
      # asks the placement: the recursion the first build of this row
      # crashed on. So the widths and x-positions below are computed
      # without a y, and only the `*_bounds` methods, which nothing in
      # the height chain calls, add one.

      # The `+ filter` button's width, or the field's while it stands
      # where the button was.
      private def search_filter_w : Int32
        if @search_filter_open
          SEARCH_FILTER_W
        else
          measure_text(SearchDrawer::FILTER_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        end
      end

      private def search_discard_x_w : Tuple(Int32, Int32)
        w = measure_text(SearchDrawer::DISCARD_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        {@window_w - TEXT_X - w, w}
      end

      private def search_save_x_w : Tuple(Int32, Int32)
        dx, _ = search_discard_x_w
        w = measure_text(SearchDrawer::SAVE_LABEL, MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
        {dx - SEARCH_GAP - w, w}
      end

      # The `+ filter` button, or the field that replaces it while a
      # term is being typed: the rectangle `drawer.filter` names.
      def search_filter_bounds : Tuple(Int32, Int32, Int32, Int32)
        y = search_row_y(2) + (SEARCH_ROW_H - SEARCH_FIELD_H) // 2
        {TEXT_X, y, search_filter_w, SEARCH_FIELD_H}
      end

      # `Save as view...` and the discard `x`, right-aligned on the first
      # filters row; the chips wrap in the room to their left.
      def search_discard_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, w = search_discard_x_w
        y = search_row_y(2) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        {x, y, w, SEARCH_CHIP_H}
      end

      def search_save_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, w = search_save_x_w
        y = search_row_y(2) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
        {x, y, w, SEARCH_CHIP_H}
      end

      # A term chip's text and width: the label, then its own `x`.
      private def search_tag_chip_text(tag : Search::Tag) : String
        "#{SearchDrawer.tag_chip_label(tag)}  #{SearchDrawer::CHIP_REMOVE}"
      end

      # The chips laid out by `SearchDrawer.wrap`, from the right of the
      # button to the left of `Save as view...`, in the query's order.
      # `{row, x}` per chip; the same placement feeds the drawing, the
      # hit tests and the strip's height, so the three cannot disagree.
      private def search_tag_placement : Array({Int32, Int32})
        start = TEXT_X + search_filter_w + SEARCH_GAP
        sx, _ = search_save_x_w
        widths = @search_query.tags.map { |tag| search_tag_chip_w(tag) }
        SearchDrawer.wrap(widths, start, sx - SEARCH_GAP, SEARCH_CHIP_GAP)
      end

      private def search_tag_chip_w(tag : Search::Tag) : Int32
        measure_text(search_tag_chip_text(tag), MENU_FONT_SIZE) + 2 * SEARCH_CHIP_PAD
      end

      def search_chip_rows : Int32
        SearchDrawer.wrapped_rows(search_tag_placement)
      end

      # One walk for the drawing and the hit tests: `{tag, text, x, y,
      # w}`, with `y` on the chip's own row.
      private def each_search_tag_chip(& : Search::Tag, String, Int32, Int32, Int32 -> Nil) : Nil
        placed = search_tag_placement
        @search_query.tags.each_with_index do |tag, i|
          row, x = placed[i]
          y = search_row_y(2 + row) + (SEARCH_ROW_H - SEARCH_CHIP_H) // 2
          yield tag, search_tag_chip_text(tag), x, y, search_tag_chip_w(tag)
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
        {fx, y, w, h}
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
        SearchDrawer.status(@search_result, @search_unknown)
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
        @search_unknown = [] of String
        @search_field.clear
        @search_scope_field.clear
        close_search_filter!
        set_search_query!(Search::Query.new)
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
      # field goes. A row the query cannot hold yet, or typed text that
      # spells no term, accepts nothing and leaves the field as it is --
      # `FilterPicker.accept` says which.
      def accept_search_filter! : Nil
        return unless @search_filter_open
        sync_search_picker!
        tag = FilterPicker.accept(@search_picker_rows, @search_picker_selected, @search_filter_field.text)
        return unless tag
        set_search_query!(SearchDrawer.with_tag(@search_query, tag))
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
        return false if @search_query.tags.empty?
        drop_last_search_tag!
        true
      end

      def drop_last_search_tag! : Nil
        return if (last = @search_query.tags.last?).nil?
        set_search_query!(SearchDrawer.without_tag(@search_query, last.kind, last.name))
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
        # A regex that does not compile runs nothing and creates no
        # reference (note 81 §11.7): the status line carries the reason
        # and the pane keeps showing what it showed.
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

      # --- input -----------------------------------------------------------

      private def update_search : Nil
        # The filter field is a layer inside the drawer, and its four
        # keys unwind one layer at a time (#285's rule for the pairs
        # editor): Escape closes the field and not the strip, Enter
        # accepts a term and does not run the search, Up and Down move
        # the offer. Everything else is the field's own typing.
        if @search_filter_open
          if Raylib::KeyboardKey::Escape.pressed?
            @actions["search-filter-cancel"].call
            return
          end
          if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
            @actions["search-filter-accept"].call
            return
          end
          @actions["search-filter-up"].call if key_repeated?(Raylib::KeyboardKey::Up)
          @actions["search-filter-down"].call if key_repeated?(Raylib::KeyboardKey::Down)
        elsif Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        elsif Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["search-submit"].call
          return
        end
        @actions["search-focus-next"].call if Raylib::KeyboardKey::Tab.pressed?
        if @accel_down.call
          # Shift+Ctrl/Cmd+F again closes -- "a trigger that cannot undo
          # itself is one people press twice".
          @actions["escape"].call if Raylib::KeyboardKey::F.pressed? && @shift_down.call
          update_text_field_accel
        else
          if key_repeated?(Raylib::KeyboardKey::Backspace) && (search_backspace_chip? || search_backspace_tag?)
            # Taken: the chip went, the field stays empty.
          else
            update_text_field_keys
          end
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
        case search_row_at(py)
        when 0 then handle_search_find_row_click(px, py)
        when 1 then handle_search_scope_row_click(px, py)
        else        handle_search_filters_row_click(px, py)
        end
      end

      # Which of the strip's rows `py` is on: 0 the toggles and `Find`,
      # 1 `in:`, 2 and up the filters and their wrapped chip rows.
      private def search_row_at(py : Int32) : Int32
        {(py - search_drawer_bounds[1] - SEARCH_PAD) // SEARCH_ROW_H, 0}.max
      end

      private def search_hit?(px : Int32, py : Int32, x : Int32, y : Int32, w : Int32, h : Int32) : Bool
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Row 1: a toggle acts, the `Find` field takes the keys. A press on
      # the row while the filter field is open closes the field first,
      # so the press lands on a strip in its resting shape.
      private def handle_search_find_row_click(px : Int32, py : Int32) : Nil
        close_search_filter! if @search_filter_open
        each_search_toggle do |name, _, _, greyed, x, y, w|
          next unless search_hit?(px, py, x, y, w, SEARCH_CHIP_H)
          @actions[name].call unless greyed
          return
        end
        fx, fy, fw, fh = search_field_bounds
        @search_focus = SEARCH_FOCUS_FIND if search_hit?(px, py, fx, fy, fw, fh)
      end

      # Row 2: the `in:` field and its chips take the keys; a chip's
      # exclusion is its right-click, not a click.
      private def handle_search_scope_row_click(px : Int32, py : Int32) : Nil
        close_search_filter! if @search_filter_open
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

      # Row 3 and the rows the chips wrap onto (#507): the `+ filter`
      # button or the field standing where it was, a term chip's `x`,
      # `Save as view...`, the discard `x`.
      private def handle_search_filters_row_click(px : Int32, py : Int32) : Nil
        fx, fy, fw, fh = search_filter_bounds
        if search_hit?(px, py, fx, fy, fw, fh)
          @search_filter_open ? (@search_focus = SEARCH_FOCUS_FILTER) : @actions["search-filter"].call
          return
        end
        close_search_filter! if @search_filter_open
        each_search_tag_chip do |tag, _, x, y, w|
          next unless search_hit?(px, py, x, y, w, SEARCH_CHIP_H)
          if on_search_tag_remove?(px, x, w)
            set_search_query!(SearchDrawer.without_tag(@search_query, tag.kind, tag.name))
          end
          return
        end
        sx, sy, sw, sh = search_save_bounds
        if search_hit?(px, py, sx, sy, sw, sh)
          @actions["search-keep"].call
          return
        end
        dx, dy, dw, dh = search_discard_bounds
        @actions["search-discard"].call if search_hit?(px, py, dx, dy, dw, dh)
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
        # exclude and back, drawn with a leading `-`.
        each_search_tag_chip do |tag, _, x, y, w|
          next unless px >= x && px < x + w && py >= y && py < y + SEARCH_CHIP_H
          set_search_query!(SearchDrawer.toggle_tag_exclude(@search_query, tag.kind, tag.name))
          return
        end
      end

      # --- drawing ---------------------------------------------------------

      # The strip: a rule along its top, the toggles and the `Find` field
      # on row 1, the chips, the `in:` field and the status on row 2.
      # Nothing here is drawn unless the strip is open, and everything
      # here lands inside `drawer` -- the region the manifest declares on
      # the same predicate.
      def draw_search_drawer : Nil
        return unless @search_open
        x, y, w, h = search_drawer_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        Raylib.draw_rectangle(x, y, w, 1, SEARCH_RULE)
        focused = @mode == Mode::Search

        each_search_toggle do |_, label, lit, greyed, tx, ty, tw|
          Raylib.draw_rectangle(tx, ty, tw, SEARCH_CHIP_H, HIGHLIGHT) if lit
          color = greyed ? SEARCH_GREYED : (lit ? SEARCH_CHIP_ON : SEARCH_CHIP_OFF)
          draw_text(label, tx + SEARCH_CHIP_PAD, ty + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, color)
        end

        row1_text_y = search_row_y(0) + (SEARCH_ROW_H - MENU_FONT_SIZE) // 2
        fx, fy, fw, fh = search_field_bounds
        draw_text(SearchDrawer::FIND_LABEL, fx - SEARCH_GAP - measure_text(SearchDrawer::FIND_LABEL, MENU_FONT_SIZE),
          row1_text_y, MENU_FONT_SIZE, SEARCH_LABEL)
        draw_search_field(@search_field, fx, fy, fw, fh, focused && @search_focus == SEARCH_FOCUS_FIND)
        hint_w = measure_text(SearchDrawer::HINT, MENU_FONT_SIZE)
        draw_text(SearchDrawer::HINT, @window_w - TEXT_X - hint_w, row1_text_y, MENU_FONT_SIZE, SEARCH_LABEL)

        row2_text_y = search_row_y(1) + (SEARCH_ROW_H - MENU_FONT_SIZE) // 2
        draw_text(SearchDrawer::IN_LABEL, TEXT_X, row2_text_y, MENU_FONT_SIZE, SEARCH_LABEL)
        each_search_chip do |place, label, cx, cy, cw|
          Raylib.draw_rectangle(cx, cy, cw, SEARCH_CHIP_H, HIGHLIGHT) unless place.exclude
          draw_text(label, cx + SEARCH_CHIP_PAD, cy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, place.exclude ? SEARCH_CHIP_OFF : SEARCH_CHIP_ON)
        end
        sx, sy, sw, sh = search_scope_field_bounds
        draw_search_field(@search_scope_field, sx, sy, sw, sh, focused && @search_focus == SEARCH_FOCUS_IN)
        status = search_status
        status_w = measure_text(status, MENU_FONT_SIZE)
        draw_text(status, @window_w - TEXT_X - status_w, row2_text_y, MENU_FONT_SIZE, SEARCH_LABEL)

        draw_search_filters_row(focused)
        draw_search_picker
      end

      # Row 3 (#507): the button or its field, the term chips on as many
      # rows as they need, and the two acts at the right end.
      private def draw_search_filters_row(focused : Bool) : Nil
        bx, by, bw, bh = search_filter_bounds
        if @search_filter_open
          draw_search_field(@search_filter_field, bx, by, bw, bh, focused && @search_focus == SEARCH_FOCUS_FILTER)
        else
          draw_thin_outline(bx, by, bw, bh, SEARCH_BORDER)
          draw_text(SearchDrawer::FILTER_LABEL, bx + SEARCH_CHIP_PAD, by + (bh - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, SEARCH_CHIP_ON)
        end
        each_search_tag_chip do |tag, text, cx, cy, cw|
          Raylib.draw_rectangle(cx, cy, cw, SEARCH_CHIP_H, HIGHLIGHT) unless tag.exclude
          draw_text(text, cx + SEARCH_CHIP_PAD, cy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, tag.exclude ? SEARCH_CHIP_OFF : SEARCH_CHIP_ON)
        end
        # `Save as view...` is greyed until there is a transient to keep;
        # `x` likewise has nothing to discard until then. Both stay drawn
        # so the row reads the same before and after the first Enter.
        sx, sy, _, _ = search_save_bounds
        dx, dy, _, _ = search_discard_bounds
        act = @search_transient ? SEARCH_CHIP_ON : SEARCH_GREYED
        draw_text(SearchDrawer::SAVE_LABEL, sx + SEARCH_CHIP_PAD, sy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, act)
        draw_text(SearchDrawer::DISCARD_LABEL, dx + SEARCH_CHIP_PAD, dy + (SEARCH_CHIP_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, act)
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
        draw_thin_outline(x, y, w, h, LINK_PICKER_BORDER)
        each_visible_list_row(rows, @search_picker_scroll, y + SEARCH_PICKER_PAD,
          visible, @search_picker_selected) do |row, i, row_y|
          Raylib.draw_rectangle(x + 1, row_y - 2, w - 2, ROW_HEIGHT, HIGHLIGHT) if i == @search_picker_selected
          color = row.acceptable? ? SEARCH_CHIP_ON : SEARCH_GREYED
          draw_text(row.label, x + SEARCH_PICKER_PAD, row_y, MENU_FONT_SIZE, color)
          count = row.count.to_s
          draw_text(count, x + w - SEARCH_PICKER_PAD - measure_text(count, MENU_FONT_SIZE), row_y,
            MENU_FONT_SIZE, LINK_PICKER_DETAIL)
        end
      end

      # One field: an outline, and the text with a caret only in the
      # field that has the keys -- two carets would be two claims.
      private def draw_search_field(field : RaylibWidgets::LineEdit, x : Int32, y : Int32,
                                    w : Int32, h : Int32, focused : Bool) : Nil
        draw_thin_outline(x, y, w, h, focused ? SEARCH_BORDER : SEARCH_RULE)
        text_y = y + (h - MENU_FONT_SIZE) // 2
        if focused
          draw_line_edit(field, x + SEARCH_CHIP_PAD, text_y, MENU_FONT_SIZE)
        else
          draw_text(field.text, x + SEARCH_CHIP_PAD, text_y, MENU_FONT_SIZE, Palette.text)
        end
      end
    end
  end
end

module Burl
  module UI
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
        note = @notes.create(nil, source.label, body: Burl::SmartView.body(source.query),
          format: Burl::Note::VIEW_FORMAT)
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

      # The kept views' titles, for the manifest.
      def kept_view_titles : Array(String)
        @references.compact_map do |ref|
          (id = ref.view_id) ? @notes.find(id).try(&.title) : nil
        end
      end
    end
  end
end
