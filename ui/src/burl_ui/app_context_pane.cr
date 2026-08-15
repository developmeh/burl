require "raylib-cr"
require "./app"
require "./footer"

module Burl
  module UI
    # The CONTEXT column: the third pane (docs/design/mockups.html rev 2,
    # frame 1), a fixed-width strip off the right edge of the window
    # carrying what is *around* the selected note rather than what is in
    # it -- its backlinks, its attachments, and the links it makes.
    #
    # One file holding the column's constants, its geometry, its
    # per-frame query and its drawing, on the pattern `app_footer.cr`
    # and `app_settings.cr` set: this is one surface nothing else owns,
    # and splitting it by *kind* across `app.cr`/`app_draw.cr` is what
    # made both of those expensive to read in the first place.
    #
    # What deliberately stays behind, and where:
    #   - `app.cr` keeps the ivars (`@context_pane_x`,
    #     `@context_pane_width`, `@backlinks`, `@drawn_backlinks`,
    #     `@attachments`, `@drawn_attachments`, `@attachment_store`) in
    #     `initialize` -- Crystal rejects indirect initialization, the
    #     same constraint every other reopened file works under -- keeps
    #     the per-frame recompute of the two geometry ivars in `#update`
    #     with the rest of the layout, and keeps the two list queries
    #     there too, immediately after `#sync_body_to_selection!` (its
    #     own comment there says why that position and not another).
    #   - `app_draw.cr` keeps the call to `#draw_context_pane`: `#draw`
    #     is the frame's composition, and where this column sits in the
    #     z-order relative to the body pane and the footer is that
    #     method's decision, not this one's.
    #   - `app_manifest.cr` keeps the `"context"` region and the drawn
    #     backlink and attachment rows, with every other region and
    #     every other piece of render-harness ground truth.
    #   - `app_attachments.cr` keeps everything about the ATTACHMENTS
    #     section except its position in the column -- see below.
    #
    # ## Two sections of text, and one that grew a whole feature
    #
    # BACKLINKS and LINKS OUT are what this file was written for: a
    # label and a list of strings, drawn by `#draw_context_section`.
    # Both are hit-tested now (D7, ticket #1) -- a row is a note and
    # clicking it goes there -- but they are still lists of strings as
    # far as the drawing is concerned, which is what has kept one
    # method serving four sections.
    #
    # ATTACHMENTS stopped being that in D5's last item and moved out to
    # `app_attachments.cr`, which now owns its query, its labels, its
    # own section drawer, its per-row bounds and the three verbs a click
    # on it can mean. `#draw_context_pane` below calls one method and
    # gets a y back; that is the entire remaining relationship, and it
    # is why this file is still about a column of text. The reasoning
    # for the split (and for the add/open/remove interaction shape,
    # which the mockup only partly specifies) is in that file's own
    # header rather than restated here.
    #
    # LINKS OUT was empty-but-drawn for two sessions, waiting for
    # something to write a `ref` row into `links`. D7 (ticket #1) is
    # that something, and it filled a section that already had a header,
    # a row grid, a count and an empty state -- exactly the way
    # ATTACHMENTS' did while it was still one of these two. It carries
    # one thing neither of the others does: rows for links that resolve
    # to *nothing*, dimmed and suffixed `(new)`, because a note's typo'd
    # `[[Stroage engine]]` is invisible everywhere else in the app.
    #
    # ## ASCII only, same constraint the footer already established
    #
    # `Burl::UI::Footer`'s own comment gives the reasoning at length:
    # `Fonts.load` calls `LoadFontEx` with a null codepoint list, which
    # rasterises raylib's default 95-glyph ASCII set and nothing else,
    # so the mockup's `↩` (backlink), `↪` (link out) and `⌄` (the column
    # header's collapse chevron) would each come out as the atlas's
    # fallback tofu box. The substitutions are stated one by one below.
    class App
      # Fixed, and off the right edge of the window -- no `Splitter`, no
      # second draggable divider (this is v1 of the column, and the plan
      # that scoped it is explicit that a resizable third pane is not
      # part of it).
      #
      # 170px is the mockup's own proportion carried over rather than
      # its literal pixels, which docs/design/mockups.html states are
      # illustrative: its column grid is 250 / 1fr / 210 inside a frame
      # about 1010px wide, so the context column is ~21% of the window,
      # which is 166px of burl's default 800 -- rounded to 170. What it
      # is *not* is 210: this app's rows, fonts and divider default
      # (`INITIAL_TREE_PANE_WIDTH = 380`) are all different numbers from
      # the mockup's, and copying one of its measurements literally into
      # a layout built from the others would be arithmetic about nothing.
      #
      # Being fixed is what makes a wider window widen the *body*, which
      # is the mockup's own `1fr` on the middle column: the two side
      # columns hold lists of short titles and gain nothing from more
      # room, and the editor gains everything.
      # One link that points at nothing: its stable id (nil when the
      # link is unbound) and its text half.
      #
      # A pair rather than the bare target string it was before ticket
      # #42, and the same pair `Notes#sync_links!` dedupes on -- after
      # `[[Text::id]]` two links that *read* the same can point at
      # different notes, and two that read differently (a stale text
      # half beside a fresh one) can point at the same. Position would
      # have been the other candidate key and is the wrong one: this
      # list is refreshed on selection change and body flush, so an
      # offset in it is stale for as long as the user is typing, while a
      # pair keeps naming the same link no matter what moves around it.
      alias DanglingLink = {String?, String}

      CONTEXT_PANE_W = 170

      # Chrome, so a fixed size rather than `@settings.font_size` -- the
      # same call the footer makes (`FOOTER_FONT_SIZE`), and here it is
      # load-bearing rather than stylistic: this column's width does not
      # change with the font, so text that grew with the document's font
      # would run out of column and be truncated to nothing at the sizes
      # the settings panel can already reach.
      CONTEXT_FONT_SIZE = 14
      # Section labels (`BACKLINKS (2)`), smaller and greyer than the
      # rows under them -- the mockup's own `.sect` treatment, which is
      # 11px against its 12px rows.
      CONTEXT_SECTION_FONT_SIZE = 12
      # Horizontal padding from the column's rule to its text, and from
      # its text to the window's right edge.
      CONTEXT_PAD = 6
      # Vertical air above a section label, so a section reads as
      # starting rather than as one more row of the list above it.
      CONTEXT_SECTION_GAP = 6

      CONTEXT_LINE    = Raylib::LIGHTGRAY
      CONTEXT_HEADER  = Raylib::BLACK
      CONTEXT_SECTION = Raylib::GRAY
      CONTEXT_TEXT    = Raylib::DARKGRAY

      # `CONTEXT ⌄` in the mockup, and the chevron is deliberately not
      # substituted here the way the footer substitutes `·` for ` - `.
      #
      # A substitution is right when the glyph carries meaning the ASCII
      # can carry too; `⌄` carries an *affordance* -- "this column
      # collapses" -- and nothing collapses it yet. The tree already
      # spells that pair `v `/`> ` (app_draw.cr's row markers), so when
      # a collapse gesture lands this header gains a `v` and this
      # comment loses a paragraph. Drawing one now would be the inert
      # control the plan for this batch tells the settings panel not to
      # ship: a widget that looks clickable and is not.
      CONTEXT_HEADER_LABEL = "CONTEXT"

      # `↩` in the mockup. A backlink points *at* the selected note, so
      # the arrow points back at the reader -- the same `->`/`<-`
      # spelling `Footer::ARROW` already uses for the drag status line.
      CONTEXT_BACKLINK_MARKER = "<- "
      # `↪`. The mirror of the above, for the day D7 makes it real.
      CONTEXT_LINK_OUT_MARKER = "-> "
      # `—` in the mockup's own empty-state frame. Spelled out rather
      # than reduced to a bare `-`, which at this size reads as a
      # rendering fault rather than as a statement.
      CONTEXT_EMPTY = "(none)"

      # --- geometry -----------------------------------------------------
      #
      # Instance variables recomputed in `#update`, not methods, unlike
      # the footer's `#content_h`/`#footer_y`: those are read before the
      # first `#update` ever runs (`#build_actions` anchors the system
      # menu against `footer_y`), while these are read only by `#draw`
      # and `#write_manifest`, both of which run after `#update` on
      # every frame. That puts them with `@body_pane_x`/
      # `@body_pane_width`, which they are computed alongside and must
      # agree with.

      # Where the column starts. Clamped to the window so a pathologically
      # narrow window gives the column what is left rather than a
      # negative origin; the body pane's own `{..., 1}.max` does the
      # matching job from the other side.
      def context_pane_left : Int32
        {@window_w - CONTEXT_PANE_W, 1}.max
      end

      # --- vertical geometry: where each section starts ------------------
      #
      # Pure functions of the two list sizes, not a `y` threaded from one
      # section's drawing into the next's -- which is what this was until
      # ATTACHMENTS became clickable. The difference is the same one
      # `app_find.cr`'s geometry note spells out: a threaded y only exists
      # *during* a draw, and `#run_script` hit-tests before the first
      # frame has ever run, so a scripted `click:x:y` into this column had
      # nothing to resolve against. Now the drawing and the hit test read
      # the same three numbers, and neither can be stale because neither
      # is stored.
      #
      # Nothing about the drawn output moved: in any window tall enough
      # for the sections to fit -- which is every window the committed
      # goldens were recorded at -- these compute exactly the y's the
      # threading produced.

      # One link section's total height: its label, its rows (or the one
      # `(none)` row that stands in for them), and the air under it.
      # `{rows, 1}.max` because an empty section still costs one row.
      def context_section_height(rows : Int32) : Int32
        ROW_HEIGHT + {rows, 1}.max * ROW_HEIGHT + CONTEXT_SECTION_GAP
      end

      # Under the column header and its rule.
      def context_backlinks_top : Int32
        ROW_HEIGHT + CONTEXT_SECTION_GAP
      end

      # ATTACHMENTS' own top is `app_attachments.cr`'s
      # `#context_attachments_top`, with the section it owns; LINKS OUT
      # follows both.
      def context_links_out_top : Int32
        context_attachments_top + context_attachments_height
      end

      # The backlinks of whatever note is selected, as of this frame.
      #
      # Queried once per frame in `#update` rather than cached and
      # invalidated, which is the call `#update` already makes for the
      # footer's `@db_file_size`/`@note_count` and for the same reason:
      # a cache would have to be invalidated from every place that can
      # create, delete or move a note *and* from every place that could
      # ever write a link, which is precisely the "the one call site
      # nobody remembered" shape of bug this codebase keeps finding by
      # hand. The query is one indexed lookup on `links_dst_id_kind_idx`
      # against a single-user desktop database.
      #
      # It is deliberately *not* loaded in `#sync_body_to_selection!`
      # beside the body editor, even though both follow the selection.
      # The editor's buffer is loaded there because it is *edit state*:
      # re-deriving it per frame would throw away what the user typed.
      # A backlink list is read-only derived data with nothing to lose,
      # so it belongs with the other per-frame reads, and hanging it off
      # the sync would make the sync a second thing (a data loader) on
      # top of the one thing its own comment says it is.
      def refresh_backlinks : Nil
        @backlinks = if id = @body_note_id
                       @notes.backlinks(id)
                     else
                       [] of Note
                     end
      end

      # The selected note's *resolved* outgoing links, as of this frame
      # -- the same per-frame indexed lookup `#refresh_backlinks` makes,
      # for the same reason, on the other end of the same table.
      #
      # Per frame rather than on edit, unlike its dangling counterpart
      # below, and the asymmetry is real: this list changes when a
      # *different* note is created or renamed (`Notes#resync_referrers!`
      # resolves `[[Ideas]]` here the moment a note called Ideas exists
      # anywhere), which nothing about the selected note's own editing
      # would ever notice.
      def refresh_links_out : Nil
        @links_out = if id = @body_note_id
                       @notes.links_out(id)
                     else
                       [] of Note
                     end
      end

      # The links whose text names no note. Recomputed on the two events
      # that can change it -- the selection moving, and a body flush --
      # rather than per frame, because unlike the query above this one
      # has to *scan the body text*, and doing that sixty times a second
      # would allocate a character array per line per frame for an
      # answer that changes when the user pauses typing.
      #
      # That gives a dangling link the same latency the resolved kind
      # already has: `[[Nope]]` shows up in the column when the 1.5s
      # body autosave lands, which is exactly when `Notes#sync_links!`
      # would have made it a row if it resolved. Two lists, one clock.
      # `#resolve_ref`, not `#resolve_title` (ticket #42): a bound link
      # resolves by its id and has no title fall-back, so asking by
      # title would call a perfectly good link dangling the moment its
      # target was renamed -- the identical link that `Notes#links_out`
      # resolves correctly on the row above. It would also miss the
      # opposite case, a link whose id names a note this database does
      # not have (deleted, or written on a device that has not synced),
      # which reads as linked and goes nowhere.
      #
      # Keyed on `{id, target}`, the pair `Notes#sync_links!` dedupes
      # on: after `[[Text::id]]`, two links that read the same can point
      # at different notes.
      #
      # Deduped before the query, so a note mentioning `[[Ideas]]` eight
      # times asks once -- what `WikiLinks.targets` used to do for free
      # and a pair cannot.
      #
      # Assigned rather than cleared-and-refilled, and that is
      # load-bearing rather than style: this array is part of
      # `@body_structured_memo`'s key (app_body.cr), which compares keys
      # with `==` -- mutating the very array the memo is holding would
      # make every comparison trivially true and leave a link's colour
      # one flush behind for as long as the note stayed selected.
      def refresh_dangling_links! : Nil
        unless @body_note_id
          @dangling_links = [] of DanglingLink
          return
        end
        found = [] of DanglingLink
        seen = Set(DanglingLink).new
        Burl::WikiLinks.extract(body_text).each do |ref|
          key = {ref.id, ref.target}
          next unless seen.add?(key)
          found << key unless @notes.resolve_ref(ref)
        end
        @dangling_links = found
      end

      # --- ticket #42: saying what just got linked ----------------------
      #
      # Creating or renaming a note runs `Notes#resync_referrers!`, which
      # binds an id into every note that was already writing
      # `[[that title]]` and turns each of them into a real link. That is
      # the *most* useful thing burl does on its own and it happened
      # entirely silently: the notes that changed are other notes, and
      # the user is looking at this one.
      #
      # The footer's file zone is where it goes -- its own comment calls
      # that "the transient status line for things happening *to* the
      # database", which is exactly what this is, and `Footer.drag_status`
      # is the standing precedent for borrowing it.
      #
      # ## Counting them without a new backend return value
      #
      # `#resync_referrers!` returns nothing, and giving it a count is a
      # backend change this ticket does not need: the number of notes it
      # just linked *is* the number of backlinks the note now has.
      # Before a create there were none (nothing can link to a note that
      # does not exist -- a link to its title resolved to nothing, which
      # is the whole reason this event happens at all), and for a rename
      # the difference across the call is the same number. One indexed
      # query, on the same `links_dst_id_kind_idx` this column already
      # reads every frame.
      #
      # ## Why there is no "see what linked" panel behind it
      #
      # The ticket floats a clickable message focusing the new note's
      # backlinks. It would be redundant: both paths leave that note
      # *selected* (`EditController#create_*` calls `select_item`;
      # rename never moves the selection), so BACKLINKS in this very
      # column is already listing precisely the notes the message is
      # counting, one row each, clickable, on the same frame. The
      # cheapest honest version of "see what linked" turned out to be
      # already on screen.

      # How many notes point at the selected one right now -- the
      # "before" half of the rename measurement.
      def selected_backlink_count : Int32
        id = @tree.selected_row.try(&.item.id)
        id ? @notes.backlinks(id).size : 0
      end

      # Say so in the footer, if anything was linked.
      def announce_new_links!(note : Note?, before : Int32 = 0) : Nil
        return unless note
        gained = @notes.backlinks(note.id).size - before
        return if gained <= 0
        @link_status = Footer.linked_notes(gained, note.title)
        @link_status_frame = @frame
      end

      # --- drawing ------------------------------------------------------

      # The CONTEXT column: a rule, a header, and three sections.
      #
      # Drawn in every mode and whether or not a note is selected --
      # chrome, like the footer, and for the same reason: a column that
      # vanished when the selection moved to nothing would read as the
      # window losing a pane. With no note selected it degrades the way
      # the body pane does (`App#draw_body_pane` returns early on the
      # same `@body_note_id`), except that the header stays: the mockup's
      # own empty-state frame draws exactly that, a CONTEXT header over a
      # single `—`.
      #
      # `app_manifest.cr`'s "context" region is declared unconditionally
      # to match, and the two have to move together -- the render
      # harness fails any frame with ink outside a declared region.
      private def draw_context_pane : Nil
        @drawn_backlinks.clear
        @drawn_links_out.clear
        @drawn_attachments.clear
        x = @context_pane_x
        # The column's own edge, drawn like the tree/body divider and
        # stopping where that one does: the footer is one bar across the
        # whole width, and a rule running through it would cut it in two.
        Raylib.draw_line(x, 0, x, content_h, CONTEXT_LINE)

        draw_context_header(x)
        unless @body_note_id
          draw_context_row(x, context_backlinks_top, CONTEXT_EMPTY, CONTEXT_SECTION)
          return
        end

        # The two sections with a real query behind them first, and the
        # one that still has nothing to ask last. The mockup puts
        # attachments above backlinks; the order between those two is
        # arbitrary now that both are real (it was not when this column
        # was built, and the reason it was backlinks-first then no
        # longer applies), and reordering them would move rows in every
        # committed golden to settle a question the mockup itself is
        # only illustrative about. What is *not* arbitrary is LINKS OUT
        # staying at the bottom: an empty section is worth drawing, and
        # not worth putting above two full ones.
        draw_context_section(x, context_backlinks_top, "BACKLINKS",
          @backlinks.map(&.title), CONTEXT_BACKLINK_MARKER, record: @drawn_backlinks)
        # The one section that is no longer a list of strings -- it has
        # a hit-testable row grid, an armed state and a trailing
        # affordance now, so it draws itself (`app_attachments.cr`)
        # rather than being handed to the primitive below.
        draw_attachments_section(x)
        # D7, real since ticket #1. Resolved links first, then the ones
        # whose text names nothing -- drawn, not hidden, and dimmed to
        # say so (see `#links_out_rows`).
        draw_context_section(x, context_links_out_top, "LINKS OUT",
          links_out_rows, CONTEXT_LINK_OUT_MARKER,
          record: @drawn_links_out, dimmed_from: @links_out.size)
      end

      # The LINKS OUT rows, in the order they are drawn and hit-tested:
      # every resolved link, then every dangling one.
      #
      # A dangling link is shown rather than dropped, because dropping
      # it makes a typo indistinguishable from a working link -- the
      # note says `[[Stroage engine]]`, the column would say nothing at
      # all, and the only symptom would be a backlink that never
      # appeared somewhere else. The `(new)` suffix is the mockup's own
      # vocabulary for a target that does not exist yet, and it is what
      # makes the dimmed row a statement rather than a rendering
      # accident.
      #
      # One array rather than two sections, because they are one
      # question -- "what does this note point at" -- and the count in
      # the section heading should answer it once.
      # The dangling half is filtered against the resolved half here,
      # every frame, rather than trusted as computed: the two lists are
      # refreshed on different clocks (per frame vs. per body flush), so
      # a `[[Ideas]]` that was dangling when the body was last flushed
      # and resolves now -- because a note called Ideas was created in
      # the meantime, in this app, by this user -- would otherwise be
      # drawn twice, once as a link and once as a ghost of itself.
      # The filter is narrowed to *unbound* links since ticket #42, and
      # the narrowing is the point rather than an optimisation: a bound
      # link resolves by id, and a note created since carries a fresh
      # stable id, so a bound dangling link cannot start resolving
      # because something was created with its text. Filtering it on its
      # text would hide a real dangling link whose stale words happen to
      # match a working link's title -- which is exactly the pair
      # `[[Ideas]]` beside `[[Ideas::<dead id>]]`.
      def links_out_rows : Array(String)
        dangling = @dangling_links.reject do |(id, target)|
          id.nil? && @links_out.any? { |note| note.title.compare(target, case_insensitive: true) == 0 }
        end
        # The text half, which is all a dangling link has: its id names
        # nothing here by definition, and `Ref#display` has never
        # included it.
        @links_out.map(&.title) + dangling.map { |(_, target)| "#{target} (new)" }
      end

      # The column header and the rule under it (the mockup's `.hdr`,
      # which is one 22px band with a bottom border -- the same 22px
      # `ROW_HEIGHT` this app already uses, which is the one measurement
      # of the mockup's that needed no scaling at all).
      private def draw_context_header(x : Int32) : Nil
        draw_context_row(x, 0, CONTEXT_HEADER_LABEL, CONTEXT_HEADER)
        Raylib.draw_line(x, ROW_HEIGHT, @window_w, ROW_HEIGHT, CONTEXT_LINE)
      end

      # One section: its label, then a row per title, then an explicit
      # `(none)` when there are none. Starts at the `y` its caller
      # computed from `#context_section_height` -- it no longer hands the
      # next section a y, because a number that only exists while a draw
      # is in progress is a number the hit test cannot read (see the
      # geometry note above).
      #
      # `titles` rather than the notes themselves so that a section with
      # no backing API can be drawn by this same method instead of by a
      # second, emptier one -- when ATTACHMENTS gained a real query it
      # handed this a non-empty array and nothing else here changed, and
      # D7's LINKS OUT is the same change again. (ATTACHMENTS has since
      # outgrown this method entirely; see the file header.)
      #
      # `record` is the array a section's drawn rows are appended to, or
      # nil for a section nothing asserts: the drawn strings, after
      # truncation, on the same "the manifest cannot disagree with the
      # pixels" contract `@drawn_rows` and the footer's three zones
      # already keep. A destination array rather than the `Bool` this
      # started as, kept that way after ATTACHMENTS moved out: a flag
      # would need a second parameter (or a `case` on the label) naming
      # which recorder it meant the moment a second section wanted one,
      # and D7 gives LINKS OUT exactly that.
      # `dimmed_from` is the index at which rows stop being real notes:
      # LINKS OUT draws its dangling links after its resolved ones and
      # greys them, and passing an index rather than a second array (or
      # a colour per row) keeps this method's contract "a list of
      # strings" -- the property that has let it serve four sections
      # without becoming a switch on which one it is drawing.
      private def draw_context_section(x : Int32, y : Int32, label : String,
                                       titles : Array(String), marker : String,
                                       record : Array(String)? = nil,
                                       dimmed_from : Int32? = nil) : Nil
        # Out of column: a section whose label would land on the footer
        # is not drawn at all, rather than drawn half over it. Paired
        # with the same test inside the row loop below -- between them
        # nothing this method draws can cross `content_h`, which is what
        # a column with no scrollbar owes the surface underneath it.
        return if y + ROW_HEIGHT > content_h

        # A count only where there is something to count. The mockup
        # writes `Backlinks (3)`; `(0)` beside a `(none)` row would be
        # the same fact twice.
        heading = titles.empty? ? label : "#{label} (#{titles.size})"
        draw_context_row(x, y, heading, CONTEXT_SECTION, CONTEXT_SECTION_FONT_SIZE)
        y += ROW_HEIGHT

        if titles.empty?
          draw_context_row(x, y, CONTEXT_EMPTY, CONTEXT_SECTION) if y + ROW_HEIGHT <= content_h
          return
        end

        titles.each_with_index do |title, index|
          # No scrollbar in this column yet: a note with more backlinks
          # than the window is tall simply stops at the footer's top
          # edge rather than drawing over it (which the render harness's
          # "no ink outside the declared regions" rule would catch, but
          # only after it had already looked wrong). `Scrollbar` is
          # already the widget for this if a real database makes it
          # worth wiring.
          break if y + ROW_HEIGHT > content_h
          dimmed = dimmed_from && index >= dimmed_from
          drawn = draw_context_row(x, y, "#{marker}#{title}",
            dimmed ? CONTEXT_SECTION : CONTEXT_TEXT)
          record << drawn if record
          y += ROW_HEIGHT
        end
      end

      # --- hit tests ----------------------------------------------------
      #
      # Both link sections became navigable with D7 (ticket #1) --
      # BACKLINKS had been drawn-but-inert since the column landed, and
      # making one clickable while leaving the other a label would be a
      # distinction nothing on screen explains.
      #
      # Computed from the same pure geometry the drawing uses
      # (`#context_backlinks_top`, `#context_links_out_top`,
      # `ROW_HEIGHT`) rather than from recorded rectangles, which is the
      # call `app_attachments.cr` made differently and for a reason that
      # does not apply here: an attachment row has a trailing affordance
      # and an armed state, so *what* it drew matters to the hit test. A
      # link row is a whole row of text, and the row grid is a function
      # of two list sizes both of these methods can read directly.

      # Which BACKLINKS row is under the pointer, or nil.
      def backlink_row_at(px : Int32, py : Int32) : Int32?
        context_list_row_at(context_backlinks_top, @backlinks.size, px, py)
      end

      # Which LINKS OUT row is under the pointer, or nil. Indexes
      # `#links_out_rows`, so an index at or past `@links_out.size` is a
      # dangling link.
      def links_out_row_at(px : Int32, py : Int32) : Int32?
        context_list_row_at(context_links_out_top, links_out_rows.size, px, py)
      end

      private def context_list_row_at(top : Int32, count : Int32,
                                      px : Int32, py : Int32) : Int32?
        return nil if count.zero?
        return nil if px < @context_pane_x
        # Past the section label, which is a row of the grid and not a
        # row of the list.
        first = top + ROW_HEIGHT
        index = (py - first) // ROW_HEIGHT
        return nil if index < 0 || index >= count
        # Rows the draw loop stopped short of are not there to click:
        # the same `content_h` bound it breaks on, asked from the other
        # side so the hit test cannot resolve a row that was never
        # painted.
        return nil if first + (index + 1) * ROW_HEIGHT > content_h
        index
      end

      # One row of the column, truncated to fit. Returns what was
      # actually drawn.
      #
      # The truncation is `Footer.truncate`, the footer's own pure
      # helper, handed this column's `#measure_text` -- not a copy of
      # it. It takes a measuring block precisely because the UI font is
      # proportional, which is the same reason `App#measure_text` exists
      # at all, and a second implementation here would be a second place
      # for a width to drift from the glyphs that get drawn.
      private def draw_context_row(x : Int32, y : Int32, text : String,
                                   color : Raylib::Color,
                                   size : Int32 = CONTEXT_FONT_SIZE) : String
        max_w = @window_w - CONTEXT_PAD - (x + CONTEXT_PAD)
        drawn = Footer.truncate(text, max_w) { |s| measure_text(s, size) }
        draw_text(drawn, x + CONTEXT_PAD, y + (ROW_HEIGHT - size) // 2, size, color)
        drawn
      end
    end
  end
end
