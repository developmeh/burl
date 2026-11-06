require "raylib-widgets/line_edit"
require "./app"

module Burl
  module UI
    # **CONTEXT as a saved view's editor** (#507, AC 7 and AC 8).
    #
    # Paul's model settles what this file is for: *"a search is transient
    # unless saved... Once a view is selected the overlay goes away and
    # CONTEXT is where you edit it."* So the drawer and this are not two
    # builders competing for one job; they serve the two states. The
    # drawer builds the transient, and once a search is a note in the
    # tree, the FILTERS section is where its query and its chips are
    # changed.
    #
    # ## Commit on the act, and what "the act" is
    #
    # *"A CONTEXT edit commits on the act, not per keystroke: a chip
    # added or removed saves at once, the query field saves on Enter or
    # blur. A view travels and merges, so nothing half-typed should reach
    # another copy."*
    #
    # A chip is never half-typed, so its gesture commits where it lands
    # (`#handle_filters_click`, `#filter_shown_by_tag!`). A query is
    # half-typed the entire time it is being typed, which is exactly why
    # it is the one control here with a blur: Enter and clicking away
    # commit, Escape abandons. Nothing writes per keystroke.
    #
    # ## Why the field is the seventh caller of `#focused_field`
    #
    # `app_text_field.cr` argues at length that a new field should be a
    # `LineEdit` ivar and one `when` arm rather than a sixth editing
    # model. This is that arm. It is conditional, like `Mode::EditBody`'s
    # and `Mode::FileBrowser`'s: `Mode::Tasks` is a mode that sometimes
    # has a field and mostly does not, and the condition is whether a
    # *saved* view is shown and its query row has been clicked.
    #
    # The transient's query deliberately has no row here. It is in the
    # drawer, which is open while it exists, and a second editable copy
    # of one string would be two places to type it and one of them
    # wrong.
    class App
      # The view's query as a real editable field. One `LineEdit`, so the
      # caret, the selection and Ctrl+A/C/X/V come from the same router
      # every other field in burl uses (#188).
      @view_query_field = RaylibWidgets::LineEdit.new

      # Which view's query the field is editing, or nil for "no field has
      # the keyboard". An id rather than a Bool, because the field must
      # not survive the view changing underneath it: selecting a second
      # view while typing in the first would otherwise commit one view's
      # half-typed text to the other.
      @view_query_focus : Int64? = nil

      getter view_query_field : RaylibWidgets::LineEdit

      def view_query_focused? : Bool
        return false unless id = @view_query_focus
        shown_view_id == id
      end

      # The query row's text: what is in the field while it has the
      # keyboard, and the stored query otherwise.
      #
      # An empty query reads as `(any text)` rather than as nothing,
      # because a filter-only search is legal (#507 AC 5) and a blank row
      # would be indistinguishable from a row that failed to draw.
      def view_query_text : String
        return @view_query_field.text if view_query_focused?
        ref = shown_reference
        source = ref.try(&.source)
        text = source.is_a?(VirtualNote::SearchSource) ? source.query.text : ""
        text.empty? ? VIEW_QUERY_EMPTY : text
      end

      VIEW_QUERY_EMPTY = "(any text)"

      # Does FILTERS draw an editable query row at all? Only for a saved
      # view -- see the file header for why the transient has none.
      def view_query_row? : Bool
        return false unless ref = shown_reference
        return false unless ref.view_id
        ref.source.is_a?(VirtualNote::SearchSource)
      end

      # Click into the row: the field takes the keyboard, loaded with the
      # query as stored rather than with the placeholder, and with
      # everything selected so typing replaces it. The gesture people
      # expect from a one-line field they clicked to change.
      def focus_view_query! : Nil
        return unless view_query_row?
        return unless id = shown_view_id
        ref = shown_reference
        source = ref.try(&.source)
        return unless source.is_a?(VirtualNote::SearchSource)
        @view_query_field.clear
        @view_query_field.insert(source.query.text)
        @view_query_field.select_all
        @view_query_focus = id
      end

      # A click anywhere but the query's own row writes the query and gives
      # up the keyboard. Called from `#handle_click` before it routes, as
      # `#leave_table_filter_on_click!` is.
      private def blur_view_query_on_click!(px : Int32, py : Int32) : Nil
        blur_view_query!(commit: true) if view_query_focused? && !on_view_query_row?(px, py)
      end

      # Give up the keyboard, writing or discarding first.
      #
      # `commit: false` is Escape and is not a lesser version of the
      # other: abandoning what you typed has to leave the note as it was,
      # which means not going through `#commit_view_query!` at all rather
      # than going through it with the old text.
      def blur_view_query!(commit : Bool) : Nil
        return unless view_query_focused?
        text = @view_query_field.text
        @view_query_focus = nil
        return unless commit
        return unless ref = shown_reference
        source = ref.source
        return unless source.is_a?(VirtualNote::SearchSource)
        return if text == source.query.text
        ref.retarget!(source.with_query(source.query.copy_with(text: text)), @db.db)
        # The two resets `#filter_shown_by_tag!` takes for its reason:
        # the previous selection indexed a result list that no longer
        # exists.
        @tasks_selected = 0
        @body_scroll.scroll_to(0)
        commit_view_query!(ref)
        update_context_scroll!
      end

      # --- where the row is ------------------------------------------------
      #
      # Pure functions of retained state, for `app_searches.cr`'s reason:
      # `#run_script` replays `click:x:y` before a frame exists.

      # The query row's top, or nil when FILTERS is not drawing one --
      # no view shown, the section collapsed, the row scrolled out.
      #
      # Found by region id rather than by index, because the row's
      # position in the section depends on what else the query has. A
      # literal `0` would be right today and wrong the first time
      # something is drawn above it, silently.
      def view_query_row_y : Int32?
        return nil unless view_query_row?
        return nil unless filters_section_visible?
        return nil if filters_section.collapsed?
        index = filters_rows.index { |row| row[0] == "context.filters.query" }
        return nil unless index
        context_filters_top + (index + 1) * ROW_HEIGHT
      end

      def on_view_query_row?(px : Int32, py : Int32) : Bool
        return false unless y = view_query_row_y
        return false unless @panes.context.contains_x?(px)
        return false unless py >= y && py < y + ROW_HEIGHT
        # The same `#context_band_visible?` the draw asks, from the other
        # side, so a click cannot focus a row that was scrolled out of
        # the viewport and never painted.
        context_band_visible?(y, ROW_HEIGHT)
      end

      # --- drawing ---------------------------------------------------------

      # The query row. Text while it is somebody else's, a real field
      # with a caret while it is yours.
      #
      # The outline appears only on focus, deliberately: a box drawn on
      # every frame would promise an editable field on the transient's
      # rows too, and would make a column of four read-only rows look
      # like a form. An affordance that appears when you click it is
      # weaker than one that is always visible, and it is what every
      # other row in this column already does -- SEARCHES' `x` is drawn
      # always because it is a target, and a query row is a target only
      # where it says `(any text)`, which is its own invitation.
      #
      # Returns the string it actually inked, for `@drawn_filters` --
      # the manifest's contract for this section, and the reason a rule
      # can tell a focused row from an unfocused one at all.
      private def draw_view_query_row(x : Int32, y : Int32) : String
        text = view_query_text
        top = y + (ROW_HEIGHT - CONTEXT_FONT_SIZE) // 2
        unless view_query_focused?
          return draw_context_row(x, y, text, context_text_color)
        end
        right = @window_w - CONTEXT_PAD
        box = {x + CONTEXT_PAD - 2, y, right - x - CONTEXT_PAD + 2, ROW_HEIGHT}
        draw_thin_outline(*box, Chrome.border_quiet)
        draw_boxed_line_edit(@view_query_field, "context.filters.query.field", box,
          x + CONTEXT_PAD, top, CONTEXT_FONT_SIZE)
        text
      end

      def view_query_type_char(ch : Char) : Nil
        return unless view_query_focused?
        @view_query_field.insert_char(ch)
      end

      # Enter commits, Escape abandons, everything else is the shared
      # field router's. Called from `#update_tasks` before its own keys,
      # so the field and the result list cannot both answer one key --
      # `#update_edit_body`'s rule for the pairs panel, which is the
      # other field that opens inside a mode that already has a surface.
      def update_view_query_keys : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["view-query-cancel"].call
          return
        end
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["view-query-commit"].call
          return
        end
        update_text_field_keys
      end
    end
  end
end
