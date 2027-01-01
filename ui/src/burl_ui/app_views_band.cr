require "./app"
require "./app_tree_filter"
require "./views_band"

module Burl
  module UI
    # **The saved-view band** (#507, W1-C): the smart views of this file,
    # at the top of the outline column, above a divider, collapsible and
    # expanding in place.
    #
    # `views_band.cr` carries the argument for why this is a band beside
    # the tree rather than rows inside it, and what that costs. This file
    # is the App half: where it sits, what it draws, and which of three
    # gestures a click means.
    #
    # ## The three gestures, and why they are three
    #
    # AC 6 and AC 7 are deliberately different: *"expand it to see its
    # filters **without selecting it**"*, and then *"select a saved view:
    # the overlay goes away, and CONTEXT holds its query and filters"*.
    # So the chevron cannot be the row, and the row cannot be the `x`.
    # `ViewsBand.zone` is where those three stay apart, off the same
    # numbers the draw walks.
    #
    # ## Selecting a view is not a new kind of selection
    #
    # The app already has exactly one notion of "which search am I
    # looking at" -- `#shown_reference`, the reference in the main pane
    # -- and `app_searches.cr` says in terms that making up a second one
    # would be a second answer to that question. A view's reference
    # already exists: `#seed_smart_views!` opens one per view and holds
    # it by `view_id`. So selecting a band row is `#show_reference!` on
    # that reference, the band highlights whichever row is shown, and
    # FILTERS follows for free because it reads the shown reference.
    #
    # That is also why deleting a view needs no bookkeeping here beyond
    # the deletion: `#seed_smart_views!` already drops a reference whose
    # view id has gone.
    @[Part("window")]
    class App
      # Session-only, like `@collapsed_sections` (#493, D5): which views
      # are expanded is a property of this window, not of the file. It is
      # not a note field and does not travel -- nobody has asked for a
      # view's chevron to arrive on another machine, and a `.burl` that
      # carried one would be a `.burl` that merges one.
      @expanded_views = Set(Int64).new

      # Was the press that is still down inside the band? See the note at
      # its one writer in `#handle_tree_mouse`.
      @press_in_views_band = false

      # The file's views, read where the references are rebuilt rather
      # than per frame. `#recompute_layout!` asks for this band's height
      # every frame and the band's height is a row count, so a `SELECT`
      # behind it would be a query sixty times a second to answer a
      # question that changes when somebody saves or drains a view.
      # `app_tasks.cr` prices the same trade for the tag scan and says
      # outright that anything asking per frame is asking wrong.
      @view_notes = [] of Note

      # Each view's filter lines, computed with `@view_notes` rather than
      # per frame.
      #
      # `#views_band` has to be a pure function of retained state -- it
      # is asked for the band's *height* by `#recompute_layout!`, which
      # runs every frame -- and a clause line is not free: a scope is
      # note titles resolved live. Caching the words beside the views
      # keeps the band arithmetic and leaves one place that knows when a
      # view's text changed, which is the same place that knows when its
      # reference did.
      @view_clauses = {} of Int64 => Array(String)

      # Rows drawn, for the manifest, on `@drawn_searches`' contract: the
      # strings that were actually inked.
      @drawn_views = [] of String

      getter drawn_views : Array(String)

      # Above the rule and below it, so the divider is not flush against
      # either list. One constant rather than two because the band is
      # symmetrical and a lopsided one would be a decision nobody made.
      VIEWS_DIVIDER_PAD = 4
      VIEWS_DIVIDER_H   = VIEWS_DIVIDER_PAD * 2 + 1

      # --- the model ------------------------------------------------------

      def views_band : ViewsBand
        ViewsBand.new(@view_notes.map do |view|
          ViewsBand::Entry.new(
            id: view.id,
            title: view.title,
            clauses: @view_clauses[view.id]? || [] of String,
            expanded: @expanded_views.includes?(view.id),
          )
        end)
      end

      # Every view's clause lines, rebuilt where the references are.
      def rebuild_view_clauses! : Nil
        @view_clauses = @view_notes.to_h { |view| {view.id, view_clauses(view)} }
      end

      # A view's filters in the words FILTERS already uses.
      #
      # Read off the view's *reference* rather than re-parsed from its
      # body, which matters for more than convenience: the band and the
      # editor then cannot disagree about what a view says. A scope is
      # titles resolved live (`#reference_scope`), a kind is the drawer's
      # own word (`#reference_kinds`), and a chip is `Search::Tag#label`
      # -- three vocabularies that already exist and are already shared
      # with the toggles the person set them with.
      #
      # The query text leads, quoted, because it is the one clause that
      # is somebody's prose rather than a name burl chose.
      def view_clauses(view : Note) : Array(String)
        lines = [] of String
        ref = @references.find { |r| r.view_id == view.id }
        return lines unless ref
        source = ref.source
        if source.is_a?(VirtualNote::SearchSource) && source.query.text?
          lines << "\"#{source.query.text}\""
        end
        reference_chips(ref).each { |chip| lines << chip.label }
        kinds = reference_kinds(ref)
        lines << kinds.join(", ") unless kinds.empty?
        if scope = reference_scope(ref)
          lines << "in #{scope}"
        end
        lines
      end

      # --- geometry -------------------------------------------------------
      #
      # Pure functions of retained state, for `app_searches.cr`'s reason:
      # `#run_script` replays `click:x:y` before a frame exists, so a
      # rectangle the draw wrote down is nothing a scripted click can
      # resolve against.

      # Is the band on screen at all?
      #
      # The outline column has exactly three possible contents
      # (`#draw`'s own branch): the tree, Find's results, and the
      # dictionary's word list -- and the latter two are a
      # *replacement*, not an overlay. The band belongs to the tree, so
      # it is absent in those two modes.
      #
      # Asked by the height as well as by the draw, deliberately. If
      # only the draw asked, `#recompute_layout!` would go on taking the
      # band's pixels out of `@visible_rows` in a mode that never drew
      # it, and the column would be short by a row for no visible
      # reason -- the layout and the picture disagreeing quietly, which
      # is the bug class `#recompute_layout!`'s own comment was written
      # about.
      def views_band_drawn? : Bool
        @mode != Mode::Find && @mode != Mode::Dictionary && !tree_filtering?
      end

      # The first band row's baseline -- where the tree's first row used
      # to be, which is what makes the tree's own `+ views_band_h` the
      # only change on that side.
      def views_band_top : Int32
        TEXT_TOP
      end

      # What the band costs the tree, divider included; zero when there
      # are no views and zero in a mode that does not draw it.
      def views_band_h : Int32
        return TREE_FILTER_H if tree_filtering? && @mode != Mode::Find && @mode != Mode::Dictionary
        return 0 unless views_band_drawn?
        views_band.height(ROW_HEIGHT, VIEWS_DIVIDER_H)
      end

      # Where the chevron's target ends: the row's left pad plus the
      # marker glyph, measured off the drawn string rather than assumed
      # -- `#searches_remove_w`'s rule, from the other edge.
      def views_chevron_right : Int32
        TEXT_X + measure_text(ViewsBand::MARKER_COLLAPSED, @settings.font_size)
      end

      # Where the `x`'s target begins: the last few pixels of the row,
      # the same slot SEARCHES spends on its own remove.
      def views_remove_left : Int32
        @tree_pane_width - PANEL_X - measure_text(ViewsBand::REMOVE, @settings.font_size) -
          VIEWS_DIVIDER_PAD * 2
      end

      # The band row under the pointer and what part of it, or nil.
      #
      # Nil for a pointer past the last row even while it is still over
      # the band's rectangle -- `ViewsBand#row_at` refuses rather than
      # clamps, so the gap above the divider is not the bottom view.
      #
      # `PANEL_Y`, not `#views_band_top`: the hit grid is the highlight
      # band's, which starts two pixels above the text baseline, and
      # `#tree_item_at` resolves the rows below on exactly that origin.
      # Two grids two pixels apart would put every boundary in the wrong
      # place by the same two pixels, which is the kind of thing that
      # reads as "the chevron sometimes does not work".
      def views_band_hit(px : Int32, py : Int32) : {ViewsBand::Row, ViewsBand::Zone}?
        return nil unless views_band_drawn?
        band = views_band
        return nil if band.empty?
        return nil unless px >= 0 && px < @tree_pane_width
        return nil if py < PANEL_Y
        row = band.row_at((py - PANEL_Y) // ROW_HEIGHT)
        return nil unless row
        {row, ViewsBand.zone(row, px, views_chevron_right, views_remove_left)}
      end

      # --- drawing --------------------------------------------------------

      def draw_views_band : Nil
        @drawn_views.clear
        band = views_band
        return if band.empty?
        shown_id = shown_view_id
        font_size = @settings.font_size
        top = views_band_top
        band.rows.each_with_index do |row, index|
          y = top + index * ROW_HEIGHT
          # The tree's own selection band, on the row whose reference is
          # in the main pane. A filter line under it is not highlighted:
          # what is selected is the view, and the view's own row is where
          # that is said.
          if !row.clause && row.view_id == shown_id
            Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, Chrome.selection)
          end
          # A view whose `x` armed the delete guard draws the question in
          # its place, in the armed red, and the manifest records the
          # question: what was drawn (app_delete_guard.cr).
          if !row.clause && armed_delete?(row.view_id)
            text = armed_delete_label(armed_delete_title, views_remove_left - TEXT_X)
            draw_text(text, TEXT_X, y, font_size, CONTEXT_ATTACHMENT_ARMED_COLOR)
          else
            text = row.text
            draw_text(text, TEXT_X, y, font_size, Chrome.ink)
          end
          @drawn_views << text
          next if row.clause
          draw_text(ViewsBand::REMOVE, views_remove_left + VIEWS_DIVIDER_PAD, y,
            font_size, Chrome.hint)
        end
        rule_y = top + band.row_count * ROW_HEIGHT + VIEWS_DIVIDER_PAD
        draw_hrule(PANEL_X, rule_y, @panel_w, Chrome.rule)
        # One name for the band, the rule inside it. It sits wholly
        # within the `tree` region the layout already declares, so the
        # stray-ink union is unchanged -- `#frame_regions`' own note on
        # promoting a sub-region.
        record_region("tree.views", PANEL_X, top - 2, @panel_w, views_band_h)
      end

      # --- gestures -------------------------------------------------------

      # True if the click was the band's, which is what keeps it from
      # falling through to the tree underneath.
      def handle_views_band_click(px : Int32, py : Int32) : Bool
        hit = views_band_hit(px, py)
        return false unless hit
        row, zone = hit
        case zone
        in ViewsBand::Zone::Chevron then toggle_view_expanded!(row.view_id)
        in ViewsBand::Zone::Remove  then with_action_input("views:x") { delete_view!(row.view_id) }
        in ViewsBand::Zone::Row     then select_view!(row.view_id)
        end
        true
      end

      def toggle_view_expanded!(id : Int64) : Nil
        if @expanded_views.includes?(id)
          @expanded_views.delete(id)
        else
          @expanded_views << id
        end
      end

      # AC 7. The reference `#seed_smart_views!` already opened for this
      # view goes into the main pane; nothing else is a selection.
      def select_view!(id : Int64) : Nil
        ref = @references.find { |r| r.view_id == id }
        return unless ref
        show_reference!(ref)
      end

      # Which view the main pane is showing, or nil.
      def shown_view_id : Int64?
        @shown.try(&.view_id)
      end

      # AC 9's delete half. Through the tree's own deletion
      # (`EditController#delete_note!`), so a view's `x` is undoable and
      # restores its clauses by id like any other note -- rather than
      # "a second quieter path", which is the thing Paul ruled out.
      #
      # `#seed_smart_views!` drops the reference by id, and it is called
      # here rather than waited for: the band is drawn from `@view_notes`
      # and the highlight from `@shown`, both of which would otherwise
      # name a row that no longer exists until the next refresh.
      #
      # Through the delete guard: a view with notes under it or files on
      # it asks first (app_delete_guard.cr).
      def delete_view!(id : Int64) : Nil
        view = @view_notes.find { |v| v.id == id }
        return unless view
        delete_guarded!(view, view: true)
      end

      private def delete_view_now!(view : Note, armed_by : String? = nil) : Nil
        id = view.id
        hide_reference! if shown_view_id == id
        @expanded_views.delete(id)
        action_span("delete", armed_by) { @ctl.trash_note!(view) }
        say_status!(DeletedWords.moved(view.title))
        seed_smart_views!
        @tail_autosaver.edited
      end
    end
  end
end
