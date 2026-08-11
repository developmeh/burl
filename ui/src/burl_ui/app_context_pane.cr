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
    #     `@context_pane_width`, `@backlinks`, `@drawn_backlinks`) in
    #     `initialize` -- Crystal rejects indirect initialization, the
    #     same constraint every other reopened file works under -- keeps
    #     the per-frame recompute of the two geometry ivars in `#update`
    #     with the rest of the layout, and keeps the backlinks query
    #     there too, immediately after `#sync_body_to_selection!` (its
    #     own comment there says why that position and not another).
    #   - `app_draw.cr` keeps the call to `#draw_context_pane`: `#draw`
    #     is the frame's composition, and where this column sits in the
    #     z-order relative to the body pane and the footer is that
    #     method's decision, not this one's.
    #   - `app_manifest.cr` keeps the `"context"` region and the drawn
    #     backlink titles, with every other region and every other piece
    #     of render-harness ground truth.
    #
    # ## Two of the three sections have nothing real to show yet
    #
    # ATTACHMENTS and LINKS OUT are drawn as present-but-empty, not
    # hidden and not filled with sample data, and that is the point of
    # building them now: there is no attachments API at all (the
    # `sqlar`/`files`/`note_files` tables exist in schema.sql and no
    # Crystal touches them -- D5), and nothing anywhere writes a `ref`
    # row into `links`, so a note's outgoing links are unknowable today
    # (the wikilink write path is D7). When either lands it fills a list
    # that already has a section header, a row grid, a count and an
    # empty state -- `#draw_context_section` takes the titles it should
    # show, so the change is a query, not a layout.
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
        x = @context_pane_x
        # The column's own edge, drawn like the tree/body divider and
        # stopping where that one does: the footer is one bar across the
        # whole width, and a rule running through it would cut it in two.
        Raylib.draw_line(x, 0, x, content_h, CONTEXT_LINE)

        y = draw_context_header(x)
        unless @body_note_id
          draw_context_row(x, y, CONTEXT_EMPTY, CONTEXT_SECTION)
          return
        end

        # Backlinks first, then the two sections that have nothing to
        # show yet -- the mockup puts attachments at the top, but it is
        # drawing a note that has two of them, and leading a real list
        # with two empty states would put the only thing this column
        # currently knows below the fold of its own header block.
        y = draw_context_section(x, y, "BACKLINKS",
          @backlinks.map(&.title), CONTEXT_BACKLINK_MARKER, record: true)
        # D5 and D7 (see this file's own note). Empty because there is
        # nothing to ask, not because nothing was asked.
        #
        # The parentheses around each `[] of String` are not decoration:
        # an unparenthesised `of` in an argument list makes the type
        # parser swallow the *following* argument as part of the type
        # and then demand a `->` (checked by hitting exactly that error,
        # not anticipated).
        y = draw_context_section(x, y, "ATTACHMENTS", ([] of String), "")
        draw_context_section(x, y, "LINKS OUT", ([] of String), CONTEXT_LINK_OUT_MARKER)
      end

      # The column header and the rule under it (the mockup's `.hdr`,
      # which is one 22px band with a bottom border -- the same 22px
      # `ROW_HEIGHT` this app already uses, which is the one measurement
      # of the mockup's that needed no scaling at all). Returns the y the
      # first section starts at.
      private def draw_context_header(x : Int32) : Int32
        draw_context_row(x, 0, CONTEXT_HEADER_LABEL, CONTEXT_HEADER)
        Raylib.draw_line(x, ROW_HEIGHT, @window_w, ROW_HEIGHT, CONTEXT_LINE)
        ROW_HEIGHT + CONTEXT_SECTION_GAP
      end

      # One section: its label, then a row per title, then an explicit
      # `(none)` when there are none. Returns the y the next section
      # starts at.
      #
      # `titles` rather than the notes themselves so that the two
      # sections with no backing API can be drawn by this same method
      # instead of by a second, emptier one -- when D5/D7 land they hand
      # this a non-empty array and nothing else here changes.
      #
      # `record` is what makes the backlink rows (and only those) turn up
      # in the render manifest: the drawn strings, after truncation, on
      # the same "the manifest cannot disagree with the pixels" contract
      # `@drawn_rows` and the footer's three zones already keep.
      private def draw_context_section(x : Int32, y : Int32, label : String,
                                       titles : Array(String), marker : String,
                                       record : Bool = false) : Int32
        # Out of column: a section whose label would land on the footer
        # is not drawn at all, rather than drawn half over it. Paired
        # with the same test inside the row loop below -- between them
        # nothing this method draws can cross `content_h`, which is what
        # a column with no scrollbar owes the surface underneath it.
        return y if y + ROW_HEIGHT > content_h

        # A count only where there is something to count. The mockup
        # writes `Backlinks (3)`; `(0)` beside a `(none)` row would be
        # the same fact twice.
        heading = titles.empty? ? label : "#{label} (#{titles.size})"
        draw_context_row(x, y, heading, CONTEXT_SECTION, CONTEXT_SECTION_FONT_SIZE)
        y += ROW_HEIGHT

        if titles.empty?
          draw_context_row(x, y, CONTEXT_EMPTY, CONTEXT_SECTION) if y + ROW_HEIGHT <= content_h
          return y + ROW_HEIGHT + CONTEXT_SECTION_GAP
        end

        titles.each do |title|
          # No scrollbar in this column yet: a note with more backlinks
          # than the window is tall simply stops at the footer's top
          # edge rather than drawing over it (which the render harness's
          # "no ink outside the declared regions" rule would catch, but
          # only after it had already looked wrong). `Scrollbar` is
          # already the widget for this if a real database makes it
          # worth wiring.
          break if y + ROW_HEIGHT > content_h
          drawn = draw_context_row(x, y, "#{marker}#{title}", CONTEXT_TEXT)
          @drawn_backlinks << drawn if record
          y += ROW_HEIGHT
        end
        y + CONTEXT_SECTION_GAP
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
