require "./app"
require "./context_section"
require "./reference_row"

module Burl
  module UI
    # **The SEARCHES section** (#497, note 81 §3 and §11 item 6).
    #
    # The references this session holds, one row each, at the top of the
    # CONTEXT column. It is what makes a search *survive a jump* --
    # section 3's "something holds them, rather than the pane
    # remembering" -- and it is the listing half of "removable like an
    # attachment: created by searching, listed, explicitly removed".
    #
    # `@references` and the three verbs are `app_tasks.cr`'s (#495).
    # This file draws them and nothing else: `#remove_reference!` says
    # of itself that #497's `x` calls it, and it does.
    #
    # ## Why it is first in the column and not last
    #
    # Every other section here is about the **selected note** --
    # its backlinks, its attachments, the links it makes, its tasks.
    # SEARCHES is about the **session**, and it is the one section whose
    # whole purpose is to be found again after you have gone somewhere
    # else.
    #
    # That purpose settles the position. Everything below the three list
    # sections moves: REFLOW, EXTENSION and TODO share a slot whose
    # height is 66 or 132 depending on the note's *format*, and TASKS
    # comes and goes with its *content*. A reference list under all of
    # that would sit at a different y on every note -- so the one thing
    # you navigate back and forth to would move every time you navigated.
    # At the top it is at `CONTEXT_ORIGIN_Y` always.
    #
    # The rule that keeps TASKS last does not apply here and it is worth
    # saying why rather than leaving the two looking contradictory.
    # `#context_tasks_top` argues that a section which "resizes on a
    # keystroke must have nothing under it"; this list changes only when
    # somebody searches or removes a row, which is a deliberate act and
    # not a keystroke. It resizes about as often as the note changes,
    # which is what every section below it already does.
    #
    # ## It is absent when there is nothing to list
    #
    # `#tasks_section_visible?`'s rule, for its reason: a permanent
    # `(none)` at the top of the column would cost every section under it
    # 44 real pixels to say something the column can already be read for.
    # A session that never searches never sees it.
    class App
      SEARCHES_LABEL = "SEARCHES"
      FILTERS_LABEL  = "FILTERS"

      # Rows drawn, for the manifest, on `@drawn_backlinks`' contract:
      # the strings that were actually inked, after truncation, so a
      # rule cannot claim a row the frame does not have.
      @drawn_searches = [] of String
      @drawn_filters = [] of String

      getter drawn_searches : Array(String)
      getter drawn_filters : Array(String)

      # --- what the row and FILTERS read off a source ---------------------
      #
      # `Source#scope_label(notes)`, `#kind_glyph` and `#kind_labels`,
      # each answering nothing on the base class and overridden on
      # `SearchSource`. All three are closed now; they were one-line
      # forwards for two commits and the history is worth one paragraph,
      # because the shape is reusable.
      #
      # They were agreed with #496 by name and signature **before either
      # lane built anything**, and forwarded to rather than called while
      # that lane still held them. That was not ceremony: the row's
      # layout was exercised throughout by the task list's reference,
      # which genuinely has no scope and no kinds, so the seam was never
      # a stub standing in for a real state -- it *was* a real state. And
      # the alternative on offer, adding the methods to `virtual_note.cr`
      # in this tree, would have put identical lines in two trees and
      # conflicted at exactly the merge the arrangement existed to make
      # cheap. Closing a seam is a method body; resolving that is not.
      #
      # `#kind_labels` is the one this file added itself, once #496 had
      # merged and `virtual_note.cr` had no active owner -- the hazard
      # expired with the lane. Until then FILTERS had no kinds row *at
      # all*, rather than a row that rendered empty, because
      # `region-promise-check.sh` refused the name: a `filter_row(
      # "context.filters.kinds", ...)` literal reads to that check as a
      # declaration whether or not its branch can ever run, so keeping
      # the code would have meant promising a region nothing drew.
      private def reference_scope(ref : VirtualNote::Reference) : String?
        ref.source.scope_label(@notes)
      end

      private def reference_glyph(ref : VirtualNote::Reference) : String?
        ref.source.kind_glyph
      end

      private def reference_kinds(ref : VirtualNote::Reference) : Array(String)
        ref.source.kind_labels
      end

      # --- geometry ------------------------------------------------------
      #
      # Pure functions of retained state, like every other section in
      # this column and for the reason `app_attachments.cr`'s geometry
      # note gives: `#run_script` replays `click:x:y` before the first
      # frame exists, so a rectangle a draw wrote down is a rectangle a
      # scripted click has nothing to resolve against.

      def searches_section_visible? : Bool
        !@references.empty?
      end

      def searches_section : ContextSection
        context_section("context.searches", SEARCHES_LABEL, @references.size,
          bound: context_row_bound("context.searches"))
      end

      # **The column's origin.** `#context_backlinks_top` was this until
      # #497 put two sections above it; the offset is still spent here
      # and nowhere else, which is #327's one-subtraction rule intact.
      def context_searches_top : Int32
        CONTEXT_ORIGIN_Y - @context_scroll.offset
      end

      # Under SEARCHES -- and, when FILTERS is not drawn, this is also
      # where the rest of the column starts. One expression serving both
      # is deliberate: the alternative is two, and they would have to be
      # kept equal.
      def context_filters_top : Int32
        context_searches_top + searches_section.height(ROW_HEIGHT) +
          CONTEXT_SECTION_GAP
      end

      # The row of SEARCHES under the pointer, or nil.
      #
      # `ContextSection#content_row_at` resolves the grid, so the header,
      # the `... N more` row and the `(none)` placeholder are all
      # correctly *not* rows of the list -- the chevron and the overflow
      # row own those, and they are asked before this in
      # `#handle_context_click`.
      def searches_row_at(px : Int32, py : Int32) : Int32?
        return nil unless searches_section_visible?
        return nil unless @panes.context.contains_x?(px)
        section = searches_section
        top = context_searches_top
        row = (py - top) // ROW_HEIGHT
        return nil if py < top
        index = section.content_row_at(row)
        return nil unless index
        # The same `#context_band_visible?` the draw asks, from the other
        # side, so a click cannot resolve to a row that was scrolled out
        # of the viewport and never painted.
        return nil unless context_band_visible?(top + row * ROW_HEIGHT, ROW_HEIGHT)
        index
      end

      # Is the pointer on that row's `x` rather than on the row?
      #
      # The affordance is the last `#searches_remove_w` pixels of the
      # row's text area -- "the same slot attachments already use for
      # their armed state" (#493) -- and it is measured from the drawn
      # string rather than assumed, so the target and the glyph cannot
      # drift apart.
      def on_searches_remove?(px : Int32) : Bool
        right = @window_w - CONTEXT_PAD
        px >= right - searches_remove_w && px < right
      end

      # How wide the `x` target is. The glyph plus a pad either side, so
      # a 5px character is not a 5px click target.
      def searches_remove_w : Int32
        measure_text(ReferenceRow::REMOVE, CONTEXT_FONT_SIZE) + CONTEXT_PAD * 2
      end

      # --- FILTERS -------------------------------------------------------
      #
      # §14 Q4: the scope rides in the row *and* kinds stay here, shown
      # when a row is selected. "Selected" is the reference in the main
      # pane -- `#shown_reference` -- which is the only notion of a
      # selected reference the app has, and making up a second one would
      # be a second answer to "which search am I looking at".
      #
      # So FILTERS is a read of whatever is on screen: hide the reference
      # and the section goes with it, while SEARCHES goes on listing it.

      def filters_section_visible? : Bool
        return false unless searches_section_visible?
        return false if shown_reference.nil?
        # **And only when it has something to show.** A `TaskSource` has
        # no kinds and no scope by construction, so without this the
        # section would draw `FILTERS` over `(none)` on every frame the
        # task list is open -- 44 pixels, on every task frame, to say
        # what the row above it already says. That is the cost
        # `#searches_section_visible?` refuses for its own section and
        # `#tasks_section_visible?` refused before either.
        #
        # It is also what keeps `context.filters` in `RESERVED` for now:
        # nothing on this tree draws it, and `regions.cr`'s rule is that
        # a name is only promised if something draws into it. It is
        # promoted by the commit that first has a `SearchSource` to fill
        # it, which is this lane's next one.
        !filters_rows.empty?
      end

      def filters_section : ContextSection
        context_section("context.filters", FILTERS_LABEL, filters_rows.size)
      end

      # The rows FILTERS draws, as `{region_id, text}`.
      #
      # A region per row rather than one for the section, because #492's
      # names go that deep: `context.filters.scope` is a target a
      # decoration can bind, and a row that draws nothing declares
      # nothing -- which is `regions.cr`'s rule reaching one level
      # further down than it has had to before.
      #
      # **`context.filters.kinds` and `.chips` are not here yet**, and
      # that is the `RESERVED` mechanism rather than an omission:
      # `Source` exposes no kinds today, and a row that displayed a
      # vocabulary this file invented would be worse than no row.
      def filters_rows : Array({String, String})
        rows = [] of {String, String}
        return rows unless ref = shown_reference
        # Kinds above scope, which is §11 item 6's order read from the
        # other end: the row carries the query and the scope, so FILTERS
        # leads with the thing the row does *not* say.
        #
        # `", "` is this column's, not the engine's. `#kind_labels` hands
        # back an array precisely because kinds have no grammar to
        # decide -- unlike a scope, whose order, `-` and `(gone)` are
        # facts about the scope and are composed in `virtual_note.cr`.
        kinds = reference_kinds(ref)
        rows << filter_row("context.filters.kinds", kinds.join(", ")) unless kinds.empty?
        if scope = reference_scope(ref)
          rows << filter_row("context.filters.scope", scope)
        end
        rows
      end

      # One FILTERS row: its region id and the text it draws.
      #
      # A named constructor rather than a bare tuple, and the reason is
      # `region-promise-check.sh` -- which reads region names off five
      # recognised **declaration spellings** and could not see an id
      # sitting inside a tuple literal. It said so, exactly as it said so
      # in #493 when the section names moved from seven literals into one
      # walk: "context.filters.scope is in PROMISED and nothing emits
      # it". The answer both times was to follow the declaration to its
      # new home rather than to widen the grep, because a check that can
      # be talked out of a finding is not one.
      private def filter_row(id : String, text : String) : {String, String}
        {id, text}
      end

      # --- drawing -------------------------------------------------------

      def draw_searches_section(x : Int32) : Nil
        return unless searches_section_visible?
        section = searches_section
        top = context_searches_top
        if context_band_visible?(top, ROW_HEIGHT)
          draw_context_row(x, top, section.header_text, CONTEXT_SECTION,
            CONTEXT_SECTION_FONT_SIZE)
        end
        return if section.collapsed?

        @references.first(section.shown_rows).each_with_index do |ref, index|
          y = top + (index + 1) * ROW_HEIGHT
          break if y >= content_h
          next unless context_band_visible?(y, ROW_HEIGHT)
          draw_reference_row(x, y, ref)
        end
        draw_context_overflow_row(x, top + (section.overflow_row || 0) * ROW_HEIGHT,
          section)
      end

      # One reference: `"invoice" in Examp..  2 x`.
      #
      # Two draws rather than one string, because the count and the `x`
      # are **right-aligned** (note 81 §11 item 6) and the query is not.
      # `ReferenceRow` composes both halves and decides what gets
      # sacrificed; this method only places them.
      #
      # The row that is *shown* in the main pane is drawn in the body
      # colour and the rest in the dimmed one -- the same distinction
      # `#draw_context_section`'s `dimmed_from` makes for a dangling
      # link, and here it is what says which reference FILTERS below is
      # about.
      private def draw_reference_row(x : Int32, y : Int32,
                                     ref : VirtualNote::Reference) : Nil
        tail = ReferenceRow.tail(ref.note.count)
        tail_w = measure_text(tail, CONTEXT_FONT_SIZE)
        right = @window_w - CONTEXT_PAD
        # The head gets what the tail leaves, less one pad so the two
        # never touch.
        head_w = right - (x + CONTEXT_PAD) - tail_w - CONTEXT_PAD
        head = ReferenceRow.head(ref.label, reference_scope(ref),
          reference_glyph(ref), {head_w, 0}.max) do |s|
          measure_text(s, CONTEXT_FONT_SIZE)
        end
        shown = shown_reference.try(&.same?(ref)) || false
        color = shown ? CONTEXT_TEXT : CONTEXT_SECTION
        draw_text(head, x + CONTEXT_PAD, y + (ROW_HEIGHT - CONTEXT_FONT_SIZE) // 2,
          CONTEXT_FONT_SIZE, color)
        draw_text(tail, right - tail_w, y + (ROW_HEIGHT - CONTEXT_FONT_SIZE) // 2,
          CONTEXT_FONT_SIZE, color)
        @drawn_searches << "#{head}  #{tail}"
      end

      def draw_filters_section(x : Int32) : Nil
        return unless filters_section_visible?
        section = filters_section
        top = context_filters_top
        if context_band_visible?(top, ROW_HEIGHT)
          draw_context_row(x, top, section.header_text, CONTEXT_SECTION,
            CONTEXT_SECTION_FONT_SIZE)
        end
        return if section.collapsed?
        filters_rows.each_with_index do |row, index|
          y = top + (index + 1) * ROW_HEIGHT
          break if y >= content_h
          next unless context_band_visible?(y, ROW_HEIGHT)
          @drawn_filters << draw_context_row(x, y, row[1], CONTEXT_TEXT)
        end
      end

      # --- the two gestures ----------------------------------------------

      # A click on a reference row: show it, or remove it if the pointer
      # is on the `x`.
      #
      # Removing wins over showing, which is the only ordering there is
      # to get wrong here: the `x` is inside the row's own band, so a
      # test that asked "is this row?" first would swallow every remove.
      def handle_searches_click(px : Int32, py : Int32) : Bool
        return false unless index = searches_row_at(px, py)
        return false unless ref = @references[index]?
        if on_searches_remove?(px)
          remove_reference!(ref)
        else
          show_reference!(ref)
        end
        true
      end
    end
  end
end
