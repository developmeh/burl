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
    @[Part("window")]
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
      # Titled off the tree's notes, as the drawer's chips are
      # (`#search_place_title`), so FILTERS reads nothing to draw, and the
      # render manifest, which lays this out after the database has closed,
      # reads nothing either (plan 430's audit; searches-scoped). The tree
      # holds every note but the views, which are never a scope.
      private def reference_scope(ref : VirtualNote::Reference) : String?
        items = @tree.items
        ref.source.scope_label_with(->(stable : String) { items.find { |note| note.stable_id == stable }.try(&.title) })
      end

      private def reference_glyph(ref : VirtualNote::Reference) : String?
        ref.source.kind_glyph
      end

      private def reference_kinds(ref : VirtualNote::Reference) : Array(String)
        ref.source.kind_labels
      end

      # The term chips on this reference's query, or none for a source
      # that has no query (#364).
      #
      # **Every term, not every tag.** A chip has been a tag, a
      # `key:value` pair or a priority since the `Term` union, and
      # this read only the first -- so a pair chip on a saved view was
      # drawn nowhere and removable never.
      #
      # Typed as `Search::Term` rather than reduced to strings here,
      # because the `x` beside each one names it back to
      # `Query#without_term` as a term -- a label would have to be
      # re-parsed, and `+`/`@` is exactly the kind of round trip that
      # goes wrong on a name containing one.
      def reference_chips(ref : VirtualNote::Reference) : Array(Search::Term)
        source = ref.source
        source.is_a?(VirtualNote::SearchSource) ? source.query.terms : [] of Search::Term
      end

      # This reference's query, or nil for a source that has no query.
      #
      # `#reference_chips` above reads `source.query.terms` through the
      # same `is_a?` and this is that read stopping one step earlier --
      # #560 needs three scalar fields rather than the terms, and a
      # second narrowing written out longhand beside the first would be
      # two places to keep agreeing about which sources have a query.
      private def reference_query(ref : VirtualNote::Reference) : Search::Query?
        source = ref.source
        source.is_a?(VirtualNote::SearchSource) ? source.query : nil
      end

      # --- geometry ------------------------------------------------------
      #
      # Pure functions of retained state, like every other section in
      # this column and for the reason `app_attachments.cr`'s geometry
      # note gives: `#run_script` replays `click:x:y` before the first
      # frame exists, so a rectangle a draw wrote down is a rectangle a
      # scripted click has nothing to resolve against.

      # The references SEARCHES lists: every one this session holds that
      # is **not** a saved view.
      #
      # #507 moved saved views into the tree (`app_views_band.cr`), and a
      # view listed in both places would be one view drawn twice -- with
      # two different affordances on it, since the band's `x` deletes the
      # note and this section's `x` only drops the handle. Paul's model
      # separates them by *kind* rather than by place: "a search is
      # transient unless saved", and saving is what moves it out of here.
      #
      # What is left is exactly what burl-eb's lane leaves: at most one
      # unkept search reference, plus the task list's. Nothing is
      # removed from `@references` -- a kept view is still a live handle,
      # still refreshed, still what the band selects -- only from this
      # listing.
      def searches_references : Array(VirtualNote::Reference)
        @references.reject(&.kept?)
      end

      def searches_section_visible? : Bool
        !searches_references.empty?
      end

      def searches_section : ContextSection
        context_section("context.searches", SEARCHES_LABEL, searches_references.size,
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
        # #507: SEARCHES can be absent while FILTERS is drawn, which it
        # could not be before. A saved view is shown from the *tree*
        # now, and a session whose only reference is that view lists
        # nothing here -- so the offset has to ask whether the section
        # above is really there rather than assume it, exactly as
        # `#context_backlinks_top` already asks about both.
        return context_searches_top unless searches_section_visible?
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
        # **Not gated on SEARCHES any more** (#507). It was, and the
        # reason was sound while every reference had a row up there:
        # FILTERS describes the selected one. A saved view is now
        # selected from the tree and is deliberately absent from
        # SEARCHES, so keeping that guard would have made the one
        # section AC 7 is about disappear exactly when a view was
        # chosen. What FILTERS actually depends on is below: a
        # shown reference, with something to say.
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
        # #364's chips, above the kinds: they are what the reader just
        # did, and the kinds are the standing state of the query.
        #
        # **One chip per row, with an `x` at the right edge**, rather
        # than a flow of several per row. Note 81 §11 item 1 sketched
        # "chips two per row", but that was option (a) for the 158px
        # column Paul overrode by widening to 220, and §14 never
        # respecified it. One per row is what every other list in this
        # column does, it is #493's per-row remove unchanged, and it
        # draws at 170 without a second layout idiom being invented for
        # one section.
        #
        # Every chip row declares `context.filters.chips`, so that name
        # is **N rectangles under one id** -- which `regions.cr` supports
        # by design and argues for at length (`body.caret` is the
        # founding case, the tree's icons the shipped one). A decoration
        # binds the chips, not chip three.
        # #507: the saved view's query, editable, above everything else
        # this section says about it. First because it is the clause a
        # person reads the view by -- the chips and the kinds qualify a
        # search for something, and this is the something.
        #
        # Only for a *kept* view (`#view_query_row?`). A transient's
        # query is in the drawer, which is open for as long as the
        # transient exists, and two editable copies of one string is one
        # place to type it and one place to be wrong.
        rows << filter_row("context.filters.query", view_query_text) if view_query_row?
        reference_chips(ref).each do |chip|
          rows << filter_row("context.filters.chips", chip.label)
        end
        kinds = reference_kinds(ref)
        rows << filter_row("context.filters.kinds", kinds.join(", ")) unless kinds.empty?
        if scope = reference_scope(ref)
          rows << filter_row("context.filters.scope", scope)
        end
        # #560's three: `case_sensitive`, `context_lines` and
        # `include_archived`, each drawn only when it is not at this
        # query's default. `FiltersPanel` decides them and lives in its
        # own raylib-free file so the deciding can be specced -- `App`
        # cannot be constructed without a GPU, so a rule written as a
        # method here is a rule nothing asserts.
        #
        # **The ids are literals here rather than built there**, because
        # `region-promise-check.sh` reads a declaration off
        # `filter_row("name", ...)` and cannot see an id inside a tuple
        # -- and its own note says to move the declaration rather than
        # widen the grep, which is what #493 and #507 each did.
        #
        # Last, under the scope row, because they qualify a search the
        # rows above have already identified. A reader who stops at the
        # scope row has read what the search is *for*; these say how it
        # runs, and one of them says which notes it may return at all.
        if q = reference_query(ref)
          if text = FiltersPanel.case_text(q)
            rows << filter_row("context.filters.case", text)
          end
          if text = FiltersPanel.lines_text(q)
            rows << filter_row("context.filters.lines", text)
          end
          if text = FiltersPanel.archived_text(q)
            rows << filter_row("context.filters.archived", text)
          end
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
          draw_context_row(x, top, section.header_text, context_section_color,
            CONTEXT_SECTION_FONT_SIZE)
        end
        return if section.collapsed?

        searches_references.first(section.shown_rows).each_with_index do |ref, index|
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
        tail = ReferenceRow.tail(ref.hit_count)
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
        color = shown ? context_text_color : context_section_color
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
          draw_context_row(x, top, section.header_text, context_section_color,
            CONTEXT_SECTION_FONT_SIZE)
        end
        return if section.collapsed?
        filters_rows.each_with_index do |row, index|
          y = top + (index + 1) * ROW_HEIGHT
          break if y >= content_h
          next unless context_band_visible?(y, ROW_HEIGHT)
          # A chip row carries the `x` that removes it; a kinds or scope
          # row is text about the query and has nothing to remove. Both
          # are rows of one section, which is why the row knows which it
          # is by its own region id rather than by its index.
          if row[0] == "context.filters.query"
            @drawn_filters << draw_view_query_row(x, y)
          elsif row[0] == "context.filters.chips"
            @drawn_filters << draw_chip_row(x, y, row[1])
          else
            @drawn_filters << draw_context_row(x, y, row[1], context_text_color)
          end
        end
      end

      # One chip: its label, and the `x` at the row's right edge.
      #
      # The same slot and the same width as a SEARCHES row's remove
      # (#493's "remove is per row, never on the header"), so the two
      # affordances in this column are one target in one place rather
      # than two conventions. `#on_searches_remove?` answers for both.
      private def draw_chip_row(x : Int32, y : Int32, label : String) : String
        right = @window_w - CONTEXT_PAD
        tail = ReferenceRow::REMOVE
        tail_w = measure_text(tail, CONTEXT_FONT_SIZE)
        drawn = Footer.truncate(label, right - (x + CONTEXT_PAD) - tail_w - CONTEXT_PAD) do |s|
          measure_text(s, CONTEXT_FONT_SIZE)
        end
        top = y + (ROW_HEIGHT - CONTEXT_FONT_SIZE) // 2
        draw_text(drawn, x + CONTEXT_PAD, top, CONTEXT_FONT_SIZE, context_text_color)
        draw_text(tail, right - tail_w, top, CONTEXT_FONT_SIZE, context_text_color)
        "#{drawn}  #{tail}"
      end

      # Which chip's row is under the pointer, or nil.
      #
      # Off `#filters_rows` rather than off the chips directly, because
      # the chips are not the only rows in the section -- the kinds and
      # scope rows sit below them, and a hit test that counted only chips
      # would resolve a click on the kinds row to the last chip.
      def filters_chip_at(px : Int32, py : Int32) : Search::Term?
        return nil unless filters_section_visible?
        return nil unless @panes.context.contains_x?(px)
        section = filters_section
        return nil if section.collapsed?
        top = context_filters_top
        row = (py - top) // ROW_HEIGHT
        return nil if py < top || row < 1
        index = row - 1
        rows = filters_rows
        return nil unless rows[index]?.try(&.[](0)) == "context.filters.chips"
        return nil unless context_band_visible?(top + row * ROW_HEIGHT, ROW_HEIGHT)
        # The chip rows come first and in query order, so the row index
        # *is* the chip index. That is `#filters_rows`' ordering said
        # once here rather than a second parallel list to keep in step.
        reference_chips(shown_reference.not_nil!)[index]?
      end

      # --- the two gestures ----------------------------------------------

      # A click on a reference row: show it, or remove it if the pointer
      # is on the `x`.
      #
      # Removing wins over showing, which is the only ordering there is
      # to get wrong here: the `x` is inside the row's own band, so a
      # test that asked "is this row?" first would swallow every remove.
      # A click on a FILTERS chip: remove it if the pointer is on the
      # `x`, and otherwise do nothing (#364).
      #
      # **Nothing rather than something**, deliberately. The obvious
      # candidate for a bare chip click is "toggle it to an exclude",
      # which is what a scope chip's *right*-click does in the drawer
      # (#499, Paul 2026-09-07). Binding it to a left click here would
      # give one gesture two meanings across two surfaces, and exclusion
      # has a decided home already. A chip that does nothing when
      # clicked in its middle is the honest state until somebody asks
      # for the verb.

      # --- committing an edit to a saved view (#507 AC 8) ------------------

      # Write the shown reference's query back to the view it came from,
      # now.
      #
      # "A CONTEXT edit commits on the act, not per keystroke: a chip
      # added or removed saves at once, the query field saves on Enter or
      # blur." The reason is in the same sentence Paul gave it: a view
      # travels and merges, so nothing half-typed should reach another
      # copy. A chip is never half-typed -- the gesture is over the
      # moment it lands -- so a chip calls this directly.
      #
      # **`#set_body_lines` through `SmartView.rewrite`, never
      # `#set_body`.** The whole-body path matches blocks across two
      # versions by index equality, so removing a clause re-mints the
      # stable id of every clause below it, and #500's per-clause merge
      # silently stops being per-clause: the other copy sees N clauses
      # deleted and N created rather than one removed, applies it
      # confidently, and queues nothing. Only a second copy can see that,
      # which is why `smart_view_spec.cr` asserts the surviving ids
      # rather than the surviving count.
      #
      # A transient reference has no `view_id` and nothing to commit to,
      # which is what makes this safe to call from every edit gesture
      # rather than from the ones that happen to be over a view.
      def commit_view_query!(ref : VirtualNote::Reference) : Nil
        return unless id = ref.view_id
        source = ref.source
        return unless source.is_a?(VirtualNote::SearchSource)
        return unless view = @notes.find(id)
        # The title tracks the query only while nobody has given the view
        # a name of its own. A view is titled from its query when it is
        # kept, so a query edited afterwards would otherwise leave a row
        # in the tree reading `SEARCH "burl"` over a search for something
        # else -- and the tree is the one place a view is named. The test
        # is against the *stored* query's label, which is the only
        # evidence available of whether the title was ever anything but
        # automatic; there is no rename gesture for a view yet, and the
        # day there is, this is the line that has to notice.
        #
        # Both labels are compared folded, as `Notes#rename` stores a title
        # (plan 285, BUG NULTITLE). A label always starts "SEARCH", so it
        # never folds to nothing and the rename below cannot refuse it. But
        # its query text is `inspect`ed and its chip names are not, so a
        # chip holding a control character would make an unfolded
        # comparison read the view as named by hand after its first rename.
        was_auto = view.title == Burl::Notes.fold_title(VirtualNote::SearchSource.new(
          Burl::SmartView.parse(view.body).query).label)
        auto_title = Burl::Notes.fold_title(source.label)
        # **The sequence comes from here now, not from inside
        # `.rewrite`** (#531). It is parsed from the BLOCKS rather than
        # from `view.body` because the blocks' text is what `.rewrite`
        # used to parse internally, and the two are only the same while
        # nothing has written one without the other -- a difference this
        # line must not be the first to discover. `existing` below is
        # the id pool and nothing else; preservation comes from `parsed`.
        blocks = @notes.blocks.of(id)
        body_parsed = Burl::SmartView.parse(Burl::Blocks.join(blocks.map(&.text)))
        # Two windows, and a refused rename after the rewrite would leave the
        # new query under its old automatic title for good (`was_auto` reads
        # the stored query). Waits for the lock (plan 285, lane-busywrites;
        # the audit, note 404).
        waiting_for_lock do
          @notes.set_body_lines(id, Burl::SmartView.rewrite(body_parsed, source.query, blocks))
          @notes.rename(id, auto_title) if was_auto && view.title != auto_title
        end
        # `@view_notes` holds the rows the band draws its titles from and
        # `@view_clauses` the words under them; both just changed.
        @view_notes = @notes.views
        rebuild_view_clauses!
        @tail_autosaver.edited
      end

      def handle_filters_click(px : Int32, py : Int32) : Bool
        # #507: the query row takes the keyboard. Before the chip arm
        # because they are different rows and this one is asked by
        # rectangle rather than by chip.
        if on_view_query_row?(px, py)
          focus_view_query!
          return true
        end
        return false unless chip = filters_chip_at(px, py)
        return true unless on_searches_remove?(px)
        return false unless ref = shown_reference
        source = ref.source
        return false unless source.is_a?(VirtualNote::SearchSource)
        query = source.query.without_term(chip)
        ref.retarget!(source.with_query(query), @db.db)
        # #507 AC 8: on a saved view this chip is a clause of a note, and
        # removing it commits now. A no-op on a transient.
        commit_view_query!(ref)
        @tasks_selected = 0
        @body_scroll.scroll_to(0)
        update_context_scroll!
        true
      end

      def handle_searches_click(px : Int32, py : Int32) : Bool
        return false unless index = searches_row_at(px, py)
        return false unless ref = searches_references[index]?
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
