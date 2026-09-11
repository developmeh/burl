require "raylib-cr"
require "raylib-widgets/line_edit"
require "./app"
require "./search_drawer"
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
    class App
      SEARCH_DRAWER_H = 58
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

      SEARCH_FOCUS_FIND = "find"
      SEARCH_FOCUS_IN   = "in"

      # --- geometry ------------------------------------------------------

      # Is the strip on screen this frame? The predicate `#content_h`
      # subtracts on and `app_regions.cr` declares `drawer` on.
      def search_drawer_open? : Bool
        @search_open
      end

      def search_drawer_h : Int32
        @search_open ? SEARCH_DRAWER_H : 0
      end

      # Between the panes and the shader offer: the panes end at
      # `#content_h`, the offer starts where the footer ends.
      def search_drawer_bounds : Tuple(Int32, Int32, Int32, Int32)
        {0, footer_y - shader_offer_h - SEARCH_DRAWER_H, @window_w, SEARCH_DRAWER_H}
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
      # menu's "Search" row, and `Search in X...`. "Every task in the
      # file" is not what this door says it leads to, unlike
      # `#open_tasks!`.
      #
      # The query used to be kept across open and close for the session,
      # on the grounds that a refinement is the common next act. Since
      # #507 it is not: Escape throws the transient away, query and all
      # (`#discard_search!`), because the overlay is a workbench and a
      # search is transient unless saved (W7). What survives a close is
      # a *kept* view, in the tree, which is the one act that promotes a
      # search.
      def open_search! : Nil
        @search_open = true
        @mode = Mode::Search
        @search_focus = SEARCH_FOCUS_FIND
        while Raylib.get_char_pressed != 0
        end
      end

      # The strip goes and the panes reflow back. What the pane shows is
      # untouched here: the `"escape"` action discards the transient
      # first, and a kept view's reference is not the strip's to hide.
      def close_search! : Nil
        @search_open = false
        @mode = Mode::Tree if @mode == Mode::Search
      end

      # Throw the transient away (#507 AC 1, AC 9): the reference the
      # last Enter produced leaves the session's references (and the
      # pane, if it was showing), and the drawer's query, fields and
      # status go back to empty. Escape and the strip's own `x`; also
      # `search-discard`. The strip itself stays as it was, because
      # discarding is about the search and closing is about the window,
      # and `x` does the first without the second. Nothing was ever
      # written, so nothing is recoverable, and nothing needs to be.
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

      private def search_focus_next! : Nil
        @search_focus = @search_focus == SEARCH_FOCUS_FIND ? SEARCH_FOCUS_IN : SEARCH_FOCUS_FIND
      end

      private def search_focused_field : RaylibWidgets::LineEdit
        @search_focus == SEARCH_FOCUS_IN ? @search_scope_field : @search_field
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

      private def search_type_char(ch : Char) : Nil
        search_focused_field.insert_char(ch)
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
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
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
          if key_repeated?(Raylib::KeyboardKey::Backspace) && search_backspace_chip?
            # Taken: the chip went, the field stays empty.
          else
            update_text_field_keys
          end
          while (ch = Raylib.get_char_pressed) != 0
            search_type_char(ch.chr)
          end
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

      # A click inside the strip, from any mode: a toggle, a field, or
      # nothing. Reached through `App#handle_click` so a real press and
      # `#run_script`'s `click:x:y` land in one place. A click anywhere
      # in the strip gives the drawer the keys.
      def handle_search_click(px : Int32, py : Int32) : Nil
        return unless in_search_drawer?(px, py)
        @mode = Mode::Search unless @mode == Mode::Search
        each_search_toggle do |name, _, _, greyed, x, y, w|
          next unless px >= x && px < x + w && py >= y && py < y + SEARCH_CHIP_H
          @actions[name].call unless greyed
          return
        end
        fx, fy, fw, fh = search_field_bounds
        if px >= fx && px < fx + fw && py >= fy && py < fy + fh
          @search_focus = SEARCH_FOCUS_FIND
          return
        end
        sx, sy, sw, sh = search_scope_field_bounds
        if px >= sx && px < sx + sw && py >= sy && py < sy + sh
          @search_focus = SEARCH_FOCUS_IN
          return
        end
        each_search_chip do |_, _, x, y, w|
          next unless px >= x && px < x + w && py >= y && py < y + SEARCH_CHIP_H
          @search_focus = SEARCH_FOCUS_IN
          return
        end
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
      def seed_smart_views! : Nil
        views = @notes.views
        ids = views.map(&.id)
        @references.reject! { |ref| (id = ref.view_id) && !ids.includes?(id) }
        held = @references.compact_map(&.view_id)
        views.each do |view|
          next if held.includes?(view.id)
          parsed = Burl::SmartView.parse(view.body)
          ref = VirtualNote::Reference.open(VirtualNote::SearchSource.new(parsed.query), @db.db)
          ref.view_id = view.id
          @references << ref
        end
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
