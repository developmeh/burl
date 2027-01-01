require "./link_rule"
require "./link_band"
require "./link_break"
require "./row_extent"
require "./app"

module Burl
  module UI
    # The styled-text layout engine the read-only body views are drawn
    # with (Item 3b): the `StyledSpan`/`StyledLine` records, the word
    # wrap that fits them to a width, `#place_structured` which decides
    # where every visible span sits, and the drawing and hit test that
    # both read that one placement.
    #
    # **It knows nothing about markdown, todo.txt or rich text.** It
    # consumes `Array(StyledLine)` and has no opinion about where the
    # lines came from. Four producers hand it that shape, each in its
    # own file:
    #
    #   - `app_markdown.cr`  -- `#markdown_lines`
    #   - `app_todotxt.cr`   -- `#todotxt_lines`
    #   - `app_rich_text.cr` -- `#richtext_lines`
    #   - `app_body.cr`      -- `#structured_body_lines`, the dispatch
    #     that picks one of the three by format, and `#draw_body_pane`,
    #     which decides whether a frame draws a structural view at all.
    #     Both of those are about the body pane's mode and format, not
    #     about how a view lays out.
    #
    # That split is ticket #92, and it is a file split rather than an
    # extraction: every one of these is a `class App` reopening, exactly
    # like `app_context_menu.cr` and `app_file_menu.cr`, and nothing
    # moved between types. It was deferred until #84 and #85 had landed
    # so that the seam was drawn around the final layout model rather
    # than around one about to change -- `SpanBox` and `StyledSpan#x`
    # are #84's, and they are engine, not markdown.
    #
    # `docs/design/0004-bounded-contexts.md` says a boundary stays
    # documented until a second consumer exists; there were three before
    # this file was split, so its own trigger had been met for a while.
    #
    # What deliberately stays elsewhere:
    #   - `markdown.cr`/`rich_text.cr` and `backend/`'s `todotxt.cr` are
    #     the raylib-free parsers. This file is a part that knows what a
    #     pixel is (`#measure_text` for wrap decisions, `Raylib::Color`
    #     on a span), and so are the three producers.
    #   - `app_body.cr` keeps `TOKEN_COLORS` and `#token_runs`: those
    #     colour the *editing* view's raw source through
    #     `SyntaxHighlighter`, a different mechanism from the producers'
    #     AST/parse-based layout, even though both end in coloured runs.
    @[Part("window")]
    class App
      # A filled rectangle drawn where a span's glyphs would have gone,
      # instead of them. `dy`, `w` and `h` are relative to the span's
      # placed origin -- the top-left of the row it sits on -- so a rule
      # can be put anywhere inside that row's `ROW_HEIGHT` band without
      # the band itself having to change size.
      #
      # This is what a table's header separator and its column rules
      # are (ticket #84), and it is *why* they are rectangles: U+2500 box
      # drawing is not in `Fonts::CODEPOINTS`, so it draws as the fallback
      # glyph. Verified by rendering when the atlas was ASCII-only, not
      # assumed -- the same trap `#append_list`'s marker comment records.
      record SpanBox, dy : Int32, w : Int32, h : Int32

      # #93's attachment chip: a `SpanBox` that draws its own label
      # inside itself instead of standing empty.
      #
      # **Its own record beside `box`, exactly as `SpanImage` is**, and
      # for that record's reason rather than a new one. The tempting
      # move is to let the plain-box branch draw `span.text` when there
      # is any, which costs no new type -- and it would make every
      # existing box span's emptiness load-bearing forever, including
      # the ones that inherit a box from another span (`head.box` in
      # `#append_table`). A separate record means the drawer asks
      # "is this a chip" instead of "does this box happen to have text",
      # and nothing that draws a box today changes.
      #
      # `state` is the manifest's word for what clicking will do --
      # `openable`, `absent` or `not attached` -- carried on the span
      # because the frame that drew it is the frame that has to report
      # it, the same contract `SpanImage#state` keeps for `body_images`.
      record SpanChip, name : String, state : String

      # The chip's fill and the air either side of its label.
      #
      # `LIGHTGRAY` and a filled rectangle, which is
      # `reflow_button_bg_color`'s and `extension_button_bg_color`'s choice and
      # their reason: HANDOFF records `draw_rectangle_lines` rasterising
      # about 122 pixels differently between hardware GL and llvmpipe,
      # so an outlined chip would make this feature's goldens meaningful
      # only on the renderer that recorded them.
      #
      # The label keeps `Palette.link`'s blue rather than taking a
      # colour of its own: a chip is a thing you can click that points
      # somewhere, which is what that blue already means everywhere else
      # in this pane.
      private def chip_bg_color : Raylib::Color
        Chrome.control
      end

      CHIP_PAD_X = 4

      # What a chip's click will do, in the manifest's words.
      #
      # Three, not four. `body_images`' vocabulary has a fourth --
      # `file missing`, `TextureCache::ImageFailure::Unreadable` -- and a
      # chip cannot report it: that state is a *read's* answer, and an
      # image pays the read anyway to decode, while a chip reads
      # nothing. Reporting it here would mean a `File.exists?` per chip
      # per frame, would make this the only surface in burl that stats
      # the user's disk in order to draw, and would put a golden's value
      # at the mercy of something outside the `.burl` -- in a corpus
      # where render non-determinism is an open ticket (#107). No other
      # attachment surface reports it either: the CONTEXT column says
      # `(link)` for a shortcut whether or not its file is still there.
      # A moved shortcut is discovered when it is opened, by
      # `#open_attachment!`, which says so in the footer.
      #
      # `absent` and `not attached` are `ImageFailure#label`'s words for
      # the identical states, reused rather than re-minted: that comment
      # calls them "part of an interface rather than phrasing", and two
      # words for one fact is the drift it warns against.
      CHIP_STATE_OPENABLE     = "openable"
      CHIP_STATE_ABSENT       = "absent"
      CHIP_STATE_NOT_ATTACHED = "not attached"

      # One run of same-styled text inside a laid-out line. Carries its
      # own size as well as its colour because a heading line is drawn
      # larger than body text, and `#draw_structured` measures each span
      # to place the next one -- a span that measured at one size and
      # drew at another is the cursor-misalignment bug in miniature.
      #
      # `link` is the `[[target]]` this run is part of, or nil for
      # ordinary text (ticket #17). Carried on the span rather than
      # inferred from `Palette.link` at hit-test time because the colour is
      # ambiguous by design: a real markdown `[text](url)` is drawn in
      # exactly the same blue, and following *that* would navigate to a
      # note named after a URL. It also survives the wrap pass, which
      # splits `[[Getting started]]` into two words on the way to
      # measuring them -- both halves keep the target, so a click on
      # either follows the same link even when the wrap put them on
      # different rows.
      #
      # A `WikiLinks::Ref` rather than the target text since ticket #42:
      # a bound link resolves by *id*, with no title fall-back
      # (`Notes#resolve_ref`), so a span carrying only the text would
      # follow a rename's stale words to whatever is called that now --
      # which is the failure `[[Text::id]]` exists to remove. It is also
      # what lets the draw ask `#dangling_link?` per span without a
      # database query.
      #
      # ## `x` and `box`: the layout model, and why it lives here (#84)
      #
      # Tables were the first thing this view could not lay out. A
      # `StyledLine` carries one `indent` and its spans flow strictly
      # left to right, which is exactly right for prose and has no way
      # to say "this cell starts at x" -- and the font is
      # `DejaVuSans.ttf`, *proportional* (`ui/flake-module.nix`), so the
      # monospace escape hatch of padding with spaces is not available
      # either. Two shapes were on the table:
      #
      #   1. a table becomes its own line/block kind that
      #      `#place_structured` and `#draw_structured` branch on, or
      #   2. a span may pin its own horizontal origin and may paint
      #      something other than glyphs.
      #
      # This is (2), and the reason is the sentence `#place_structured`
      # is written under: layout and hit test must not become two
      # computations. A second line kind forks that method into a text
      # path and a table path, and `#structured_link_at` -- which walks
      # its output -- would then be resolving clicks against whichever
      # of the two branches it happened to agree with. With `x` there is
      # still exactly one loop: the pen advances as it always did, and a
      # span carrying an `x` simply moves it first. A `[[wikilink]]`
      # inside a cell is placed by the same three lines that place a
      # word in a paragraph, so it is clickable where it is drawn for
      # free rather than by a second implementation kept in step by
      # hand.
      #
      # It is also the cheaper base for the two tickets that build on
      # this record:
      #
      #   - **#86, strikethrough.** Wants a flag alongside `color` and
      #     `size`, on this record, unaffected either way -- except that
      #     `SpanBox` also hands it the *drawing* primitive it needs,
      #     since one font face cannot strike anything through and a
      #     1px rectangle over the run is what a strike actually is.
      #   - **#87, inline images.** Wants a block that is not a line of
      #     text. `SpanBox` is that block minus a texture: same explicit
      #     origin, same `dy`/`w`/`h` inside the row band, same
      #     `#span_width` advance. An image is one more optional payload
      #     here (and, being taller than one row, reserves the rows
      #     under it as empty `StyledLine`s -- see `#place_structured`
      #     on why the grid stays fixed).
      #
      # `x` is measured from the *line's* left edge (`@body_pane_x +
      # line.indent`), not from the pane, so a table nested in a list or
      # a block quote moves with its container for free.
      #
      # ## The three flags (#64, #86)
      #
      # `face` picks the atlas (`Fonts::Face`). It is on the span rather
      # than on the line because `**strong**` is a run inside a
      # paragraph, and it joins `size` as something that must be
      # identical at measure time and at draw time -- `#span_width`
      # passes it to `#measure_text` for exactly that reason.
      #
      # `strike` draws a rule through the run *in addition to* its
      # glyphs, which is why it is a flag and not a `SpanBox`: a box
      # replaces the text, and a strikethrough is the one case where
      # something is painted over text that still has to be there. Its
      # width is the span's own, so it needs no second measurement.
      #
      # `hard_break` is a run that ends the line, and it is the only one
      # of the three that is never drawn: `#wrap_rows` consumes it and
      # nothing downstream ever sees it. Carried here rather than as a
      # markdown-side pre-split because a hard break is a layout
      # instruction -- a table cell containing one gets it for free, and
      # so would any future producer.
      #
      # `underline` is `strike`'s sibling and arrived with ticket #77:
      # the same 1px rule, at the foot of the glyphs instead of through
      # them. It exists because a richtext note's colours belong to the
      # user, so "this is a link" could not be said in colour there
      # without silently overruling a swatch somebody applied to those
      # very characters -- and there is no rule for which of the two
      # colour systems would win. An underline says it without spending
      # any colour at all, so no such rule is needed.
      #
      # ## What `link` may point at (#156)
      #
      # It was `Burl::WikiLinks::Ref?` until an `http` URL had to be
      # followable, and it is now `LinkTarget?` -- a union of that and
      # `ExternalLinks::Ref`. The union-versus-second-field argument is
      # made in full where the alias is declared (`external_links.cr`);
      # the short of it is that a span links to exactly one thing, so one
      # nilable field keeps "is this a link?" one question at all four
      # readers, and moves the branching to the one method that genuinely
      # has two answers.
      #
      # ## `action`: the second thing a span can be (#176)
      #
      # A named UI action this run triggers when it is clicked, or nil
      # for ordinary text -- `"todo-toggle:2"` on the `[ ]` at the head
      # of a todo.txt task, and nothing else so far.
      #
      # **Beside `link` rather than inside it.** The tempting move is a
      # third member of the `LinkTarget` union, since both fields mean
      # "this run does something when clicked" and one field would keep
      # that one question. It is the wrong shape here for a reason that
      # is about the union and not about this record: `LinkTarget` is
      # *where a run points*, and every reader of it -- the hand cursor,
      # `#dangling_link?`, `#link_manifest_target`, the manifest's
      # `body_links` -- asks a question about a destination that a
      # checkbox has no answer to. A checkbox does not resolve, cannot
      # dangle, and goes nowhere. Two nilable fields that are never both
      # set is the honest reading; they are disjoint by construction
      # here (a producer sets one or the other on a run, never both) and
      # `#structured_hit_at` finds either in one pass, so "is this run
      # interactive?" is still one question at the one call site that
      # asks it.
      #
      # A `String` and not a `Proc`, which is `RaylibWidgets::Button`'s
      # rule in this file's own terms: the owner looks the name up in
      # `App#build_actions`, so a click cannot reach anything a scripted
      # step or a future keybinding cannot, and this record stays a
      # value with no reach into `App`.
      #
      # ## `image`: the payload #84 predicted (#87)
      #
      # An inline image, or the reason there isn't one -- see `SpanImage`
      # (app_images.cr). It rides *alongside* `box` rather than replacing
      # it, which is the whole of what the paragraph above promised: a
      # thumbnail is a `SpanBox` with a texture painted into it instead
      # of a fill, placed by the same three lines, advanced past by the
      # same `#span_width`, and hit-tested out of the same one placement.
      #
      # Set without a `box` in exactly one case, and it is the important
      # one: a broken image is a run of ordinary text saying so, and it
      # keeps this field so that `app_manifest.cr` can report *that* an
      # image reference was unavailable and where the apology was drawn.
      # An image that failed silently and an image that was never in the
      # body look identical to a golden.
      #
      # ## `src`: where each character came from (#476)
      #
      # One offset into the body text per character of `text`, or nil for
      # a run that was not drawn from the body's characters at all -- a
      # list marker, a checkbox, a thumbnail. -1 marks one character whose
      # source is not known, which only `#coalesce` produces, when it
      # merges a run that has offsets with one that has none.
      #
      # An array and not a start offset, because the drawn text is not
      # the source: see `SourceAlign`. It is what lets the reading view
      # put a caret under a click and copy what a selection covers, and
      # it is carried through `#wrap_rows` and `#coalesce` like every
      # other field, which is the only way a word split off a run keeps
      # knowing where it came from.
      #
      # ## `hover_key`: drawn only while the pointer is in its row (plan 1303)
      #
      # A span that is laid out always, so the line's shape never moves,
      # and placed -- drawn and clickable -- only while the pointer is in
      # its row band, or a script pinned its key (`#hovered_row?`). A
      # question's "mark stale" and "reopen" links are the two (frames
      # S2-r2 and S3-r2 on REVIEW 1306). Kept out of `@body_drawn` and
      # `@body_actions`, which describe the view a row shows without a
      # pointer on it.
      #
      # ## `dy`: text lowered within its row (Open line 348)
      #
      # Pixels below the row's top that a text run is drawn at, which is
      # `SpanBox#dy` for text. Every run is drawn from the top of its row,
      # so text smaller than the body's sits high in it -- right for the
      # embed card's header, which frame L6 draws there, and wrong for the
      # code header's label, which L7 centres in a chip lower in the row.
      # Only the glyphs move: the row grid, the hit test and the strike
      # and underline rules do not read it.
      #
      # ## `under`: a fill painted below every layer under the text
      #
      # A box that is the ground a row's text sits on, such as a code
      # block's band. The body pane paints these first, with
      # `#draw_structured_under`, and only then the layers drawn under the
      # text: the reading selection, Ctrl+F's matches and the row tints.
      # Painted in `#draw_structured`'s pass instead, an opaque band
      # covers those layers, and a selection inside a fence is made but
      # never seen (plan 285, BUG FENCESELECT).
      #
      # ## `cite`: a citation marker's number
      #
      # Set on a marker and nothing else, whether or not it carries a
      # `cite:<n>` action: one past `MAX_CITATIONS` has none, and keying
      # "is this a marker" on the action left those unrecorded and aligned
      # their digits onto the source (plan 188's backlog, burl-ff's F1).
      record StyledSpan, text : String, color : Raylib::Color, size : Int32,
        link : LinkTarget? = nil,
        x : Int32? = nil,
        box : SpanBox? = nil,
        image : SpanImage? = nil,
        chip : SpanChip? = nil,
        face : Fonts::Face = Fonts::Face::Regular,
        strike : Bool = false,
        hard_break : Bool = false,
        underline : LinkRule::Kind = LinkRule::Kind::None,
        action : String? = nil,
        src : Array(Int32)? = nil,
        dy : Int32 = 0,
        hover_key : Int32? = nil,
        under : Bool = false,
        cite : Int32? = nil,
        # A todo.txt pair whose date is not one (app_bad_dates.cr).
        bad_date : BadDateSpot? = nil,
        # A name or a verb's words in a recipe fence
        # (app_recipe_fence_reading.cr). Set on code alone, whose lines never
        # wrap, so the wrap does not carry it.
        recipe : RecipePiece? = nil

      # One laid-out line: its spans left to right, and the pixel indent
      # its left edge sits at within the body pane.
      # *clip*, when set, is the band of x (from the text's left edge, after
      # the indent) that this line may draw in and answer clicks in: a
      # board scrolled sideways (plan 1009, app_board.cr) is cut at the
      # text's left edge as the pane cuts it at the right.
      record StyledLine, spans : Array(StyledSpan), indent : Int32, clip : {Int32, Int32}? = nil

      # One span at the pixel it is drawn at. The structural view's
      # answer to "where is this actually on screen", produced once per
      # frame by `#place_structured` and consumed by both the drawing
      # and the hit test -- see that method for why those two must not
      # be two computations.
      record PlacedSpan, span : StyledSpan, x : Int32, y : Int32, clip : {Int32, Int32}? = nil

      # Draws already-laid-out structural lines, virtualised on exactly
      # the plain path's terms: same `@body_scroll`, same
      # `update(total, @visible_rows)`, same `ROW_HEIGHT` grid, same
      # `TEXT_TOP` origin. The one thing deliberately absent is
      # `follow` -- that call exists to keep the *caret* on screen, and
      # this path only ever runs in `Tree` mode, where there is no
      # caret. (It used to be what made the wheel scroll a read-only
      # body at all: the plain path re-pinned the offset to the cursor's
      # line, always 0 in `Tree` mode, every frame. That was the same
      # bug ticket #75 fixed everywhere else, and the plain path no
      # longer has it -- this path still wants no follow of its own.)
      # Every action a drawn span carried this frame, in view order.
      # Survives the last frame the way `@body_drawn` does, so
      # `#write_manifest` can run after the window has closed.
      @body_actions = [] of String

      getter body_actions : Array(String)

      # `@body_drawn` and `@body_actions` as last computed, and the lines
      # they were computed from. Both walk the *whole* layout, and until
      # Open line 363 they were rebuilt on every drawn frame -- at five
      # copies of note 179 (5,405 lines) that was most of a scroll
      # frame's draw, and hundreds of dropped frames a scroll (Handoffs
      # note 263 has the measurement).
      #
      # Keyed on the lines array's **identity**, not its contents,
      # because identity is what both producers already promise:
      # `#structured_body_lines` and `#virtual_lines` hand back the very
      # same array for as long as their memo keys hold, and a new one
      # the moment anything they read moves. Nothing mutates a laid-out
      # array after its producer returns it. Holding the reference here
      # is also what keeps identity honest: the array cannot be
      # collected and its address reused while this still names it.
      #
      # Cached *beside* the two fields rather than by skipping their
      # assignment, because `#draw_body_pane` clears `@body_drawn` on every
      # frame before it gets here -- a frame that draws no structured
      # view must report none. So a hit still assigns; it only does not
      # re-walk.
      @body_drawn_for : Array(StyledLine)? = nil
      @body_drawn_memo = ""
      @body_actions_memo = [] of String

      # Every laid-out row whose glyphs `#place_structured` puts past the
      # pane's right edge, as `{row, extent, width}` in pixels from the
      # text's left edge -- the manifest's `body_rows_past_pane`. Ink
      # cannot answer this: the scissor stops it at the pane, so a row
      # that fits to its last pixel and a row cut short leave the same
      # last column inked (lane-wrapdrop measured both). Filled by
      # `#draw_structured` on the memo `@body_drawn` uses, and cleared
      # on `@body_drawn`'s terms by `#forget_rows_past_pane!`.
      @body_rows_past_pane = [] of {Int32, Int32, Int32}
      @body_rows_past_pane_memo = [] of {Int32, Int32, Int32}

      getter body_rows_past_pane : Array({Int32, Int32, Int32})

      private def forget_rows_past_pane! : Nil
        @body_rows_past_pane = [] of {Int32, Int32, Int32}
      end

      # The rows of `lines` that end past `body_text_width`, by
      # `#place_structured`'s arithmetic: the indent, a pinned span's `x`,
      # and `#span_width` per span. A wide table or an unbroken word past
      # the edge is listed too; those overflow on purpose, and a rule
      # asks only of a scenario it was written for.
      #
      # A row's extent is where its last INK ends, so a span that draws
      # nothing moves the pen and is not counted. A table's cell hit boxes
      # are such spans (`TABLE_CELL_HIT`, zero alpha): each reaches half a
      # gutter past its column, and counted as ink they listed every row of
      # a pane-filling table as 6 px past the pane with nothing cut
      # (burl-ff, 2026-10-06: 366 of 360 with ink ending at 358;
      # `markdown-table-wikilink` read 166 of 160 on every row).
      private def rows_past_pane(lines : Array(StyledLine)) : Array({Int32, Int32, Int32})
        width = body_text_width
        past = [] of {Int32, Int32, Int32}
        lines.each_with_index do |line, i|
          x = line.indent
          extent = 0
          line.spans.each do |span|
            if pinned = span.x
              x = line.indent + pinned
            end
            x += span_width(span)
            extent = {extent, x}.max if inks?(span)
          end
          # A clipped line inks no further than its band ends.
          line.clip.try { |(_, right)| extent = {extent, line.indent + right}.min }
          past << {i, extent, width} if extent > width
        end
        past
      end

      # Whether `span` puts anything on the frame: `#draw_structured`'s own
      # rule, "zero alpha means geometry, not ink", for a box that carries
      # no image. Text, even in a transparent colour, is not asked about
      # here -- nothing draws text that way.
      private def inks?(span : StyledSpan) : Bool
        !(span.box && span.image.nil? && span.color.a.zero?)
      end

      # Every `under` box of `lines` that is on screen, and nothing else.
      # The caller paints the layers that go under the text next, then
      # calls `#draw_structured` with `under_painted` so these are not
      # painted again over those layers.
      private def draw_structured_under(lines : Array(StyledLine)) : Nil
        each_clipped(place_structured(lines)) do |placed|
          span = placed.span
          next unless under_fill?(span) && (box = span.box)
          Raylib.draw_rectangle(placed.x, placed.y + box.dy, box.w, box.h, span.color)
        end
      end

      # A box `#draw_structured_under` paints, and so one `#draw_structured`
      # leaves alone when told it has been.
      private def under_fill?(span : StyledSpan) : Bool
        span.under && !span.box.nil? && !span.color.a.zero?
      end

      private def draw_structured(lines : Array(StyledLine), under_painted : Bool = false) : Nil
        @body_lines = lines.size
        stale = !lines.same?(@body_drawn_for)
        @body_drawn_for = lines
        # #309: the text of every laid-out line, not only how many there
        # are, and taken from `lines` rather than from the placement
        # loop below -- that loop is virtualised to the rows on screen,
        # and what a rule wants to ask is what the *view* says, not what
        # this scroll offset happens to show. `#draw_structured` is the
        # one place all three producers meet, which is what keeps this
        # one field an answer for markdown, todo.txt and rich text
        # alike.
        @body_drawn_memo = lines.map { |l| l.spans.join { |s| s.hover_key ? "" : s.text } }.join('\n') if stale
        @body_drawn = @body_drawn_memo
        # #364: every action a drawn span carries, in view order.
        #
        # From `lines` and not from the placement loop, for `@body_drawn`'s
        # reason directly above: that loop is virtualised to the rows on
        # screen, and what a rule wants to ask is what the **view** says
        # rather than what this scroll offset happens to show.
        #
        # It exists because #498's results rows carry a token's identity
        # in `span.action` (`tag:+burl`) and nothing wrote it anywhere a
        # `.rules` could see. A scenario could click at a pixel and
        # assert what happened; it could not assert that the token was
        # **there and clickable** without one. Those are different
        # claims, and only the second survives the drawing changing --
        # which is the failure this lane has watched three coordinates
        # meet in a day.
        @body_actions_memo = lines.flat_map { |l| l.spans.reject(&.hover_key).compact_map(&.action) } if stale
        @body_actions = @body_actions_memo
        @body_rows_past_pane_memo = rows_past_pane(lines) if stale
        @body_rows_past_pane = @body_rows_past_pane_memo
        @body_scroll.update(lines.size, body_visible_rows)
        # `#each_clipped`: a clipped line (a board scrolled sideways) draws
        # under its own scissor, inside the body pane's.
        each_clipped(place_structured(lines)) do |placed|
          span = placed.span
          # A hover link is placed only while the pointer is on its row, so
          # this is the one place that says it was drawn (plan 1303).
          record_region("body.question_link", placed.x, placed.y, span_width(span), ROW_HEIGHT) if span.hover_key
          if (box = span.box) && (image = span.image) && (texture = image.texture)
            # A box with a texture in it is #87's thumbnail, and it is
            # the one box that is never a fill. Everything about *where*
            # it goes was decided by the two branches below and by
            # `#place_structured`; only what is painted inside it is
            # new. See `#draw_span_texture` (app_images.cr) for why the
            # source rectangle is the interesting part.
            draw_span_texture(texture, placed, box)
            image.raster.try { |raster| svg_drawn!(raster) }
          elsif (box = span.box) && (image = span.image) && (request = image.svg)
            # An SVG whose raster is still being made off the frame
            # (app_svg_jobs.cr): its box is kept at the picture's size,
            # and being drawn is what asks for the raster.
            draw_svg_waiting(request, placed, box, span.size)
          elsif (box = span.box) && (chip = span.chip)
            # #93's chip: the filled rectangle first, then the label
            # inside it. One span rather than two because `#span_width`
            # returns `box.w` for a boxed span, so the pen advances by
            # the chip's width exactly -- a box span followed by a
            # pinned text span would advance by both and push whatever
            # came next off by the label's width.
            #
            # A chip is opaque and is drawn after the selection's bands
            # (`#draw_read_selection`), so it would hide a selection across
            # it (CHIPSELECT). Inside a drawn band it takes the selection's
            # fill instead of its own, and the label stays on top.
            selected = @drawn_body_selection.any? do |band|
              band.y == placed.y && placed.x < band.x + band.w && placed.x + box.w > band.x
            end
            Raylib.draw_rectangle(placed.x, placed.y + box.dy, box.w, box.h,
              selected ? Chrome.selection : chip_bg_color)
            draw_text(span.text, placed.x + CHIP_PAD_X, placed.y, span.size,
              span.color, span.face)
          elsif box = span.box
            # `placed.y` is the top of the row band, so `dy` is what
            # decides whether a rule sits under a header (`ROW_HEIGHT - 2`)
            # or runs the height of the band (a column rule). Nothing
            # here is clipped by hand: `#draw`'s body-pane scissor
            # (app_draw.cr) is the pane's edge, and a table wider than
            # the pane meets it there -- see `#append_table` on overflow.
            #
            # A box painted in nothing is skipped rather than blended
            # (#213). `App::TABLE_CELL_HIT` is a fully transparent
            # rectangle whose only job is to be *placed*, so that a
            # click in a table cell resolves against the same geometry
            # the cell was drawn with; asking raylib to alpha-blend it
            # would be a draw call per cell per grid row for a
            # guaranteed no-op, and one that a change in somebody's
            # blend path could turn into a golden moving by a rounding
            # error. Written as the general rule rather than as a test
            # for that one constant: zero alpha means "geometry, not
            # ink", and nothing in this app has ever meant anything else
            # by it.
            next if span.color.a.zero?
            next if under_painted && under_fill?(span)
            Raylib.draw_rectangle(placed.x, placed.y + box.dy, box.w, box.h, span.color)
          else
            draw_recipe_piece(placed)
            draw_text(span.text, placed.x, placed.y + span.dy, span.size, span.color, span.face)
            draw_bad_date_span(placed)
            # Strikethrough (#86), drawn after the glyphs and in their
            # own colour, so a struck link stays blue and a struck
            # `**bold**` run stays `Palette.strong`. Deliberately a
            # `draw_rectangle` and not a `draw_line`: HANDOFF records
            # `draw_line` rasterising differently between hardware GL
            # and llvmpipe, which the goldens are pinned to, and a 1px
            # filled rect is the same shape with none of that.
            #
            # Just above the vertical middle of the glyphs rather than
            # the middle of the `ROW_HEIGHT` band -- a struck run at a
            # heading's larger size has its line where its own x-height
            # is, not where body text's would be.
            if span.strike
              Raylib.draw_rectangle(placed.x, placed.y + span.size // 2,
                span_width(span), 1, span.color)
            end
            # An underline (#77), the same rule at the foot of the
            # glyphs. Clamped inside the row band so it can never be
            # drawn into the row below: `span.size` can reach
            # `ROW_HEIGHT` for a heading, and a rule a pixel past the
            # band is the same class of escape the harness caught an
            # oversized heading making.
            #
            # **Solid for a link that resolves, broken for one that does
            # not** (#97). The pattern is `LinkRule`'s and not this
            # file's, because `#draw_body_pane` draws the identical rule
            # from different code and the property that matters is that
            # the two agree -- a link reading dangling in one view and
            # live in the other would be worse than the bug #97 fixes.
            # The solid case is one rectangle, byte-for-byte what stood
            # here, so only the dangling frames can move.
            unless span.underline.none?
              LinkRule.segments(placed.x, span_width(span), span.underline.broken?).each do |(rx, rw)|
                Raylib.draw_rectangle(rx, placed.y + {span.size, ROW_HEIGHT - 2}.min,
                  rw, 1, span.color)
              end
            end
          end
          # An inline image (#87), recorded on exactly the terms the
          # links below are and in the same breath as the drawing: the
          # rectangle reported is the rectangle painted, whether what
          # went into it was a texture or the run of text that says why
          # it wasn't. `state` is what makes the second case assertable
          # -- `body_images` in a `.rules` file can hold a frame to
          # "this image is drawn" or to "this one said it was missing",
          # and a golden can distinguish neither from an image nobody
          # wrote.
          if chip = span.chip
            @drawn_body_chips << DrawnChip.new(name: chip.name, state: chip.state)
          end
          if image = span.image
            box = span.box
            @drawn_body_images << DrawnImage.new(
              name: image.name, state: image.state,
              x: placed.x, y: placed.y + (box.try(&.dy) || 0),
              w: span_width(span), h: box.try(&.h) || ROW_HEIGHT)
          end
          record_citation_marker!(span)
          # Recorded at the moment it is drawn, from the same rectangle
          # the glyphs went into -- `DrawnAttachment`'s contract
          # (app_attachments.cr), for the same reason: the manifest
          # reports this as render-harness ground truth, and a link
          # burl claims to have drawn somewhere it did not is the one
          # thing a golden cannot say out loud.
          next unless ref = span.link
          # **A chip carries a `LinkTarget` and is deliberately not a
          # `body_links` entry** (#93). It is reported by `body_chips`
          # instead, and the reason is about what a `.rules` file
          # asserts rather than about the type: `body_links 2` is a
          # claim about how many links a frame drew, and folding chips
          # into it would change that number in scenarios that have no
          # chip in them and no opinion about attachments -- a rule
          # quietly measuring something other than what it says.
          #
          # **Keyed on the ref's type, not on the span carrying a
          # chip**, and both recording sites ask the same way. The rule
          # is about what a reference *is* -- an attachment reference is
          # never a `body_links` entry -- so a span-shaped test would
          # have been true here and unavailable in `#draw_body_pane`,
          # which records the same array from rich runs that have no
          # `StyledSpan` to ask. One rule, asked twice, rather than two
          # rules that have to agree.
          next if ref.is_a?(AttachmentRefs::Ref)
          record_drawn_link!(span, placed, ref)
        end
      end

      # Yields each of *placed* with the scissor its line's clip asks for,
      # switched only when the clip changes, and puts the body pane's back
      # after the last if any was narrowed.
      private def each_clipped(placed : Array(PlacedSpan), & : PlacedSpan ->) : Nil
        scissored = nil.as({Int32, Int32}?)
        placed.each do |one|
          if one.clip != scissored
            scissor_body_band(one.clip)
            scissored = one.clip
          end
          yield one
        end
        scissor_body_band(nil) if scissored
      end

      # The body pane's scissor narrowed to *clip*'s band of x, or the whole
      # pane again for nil. Raylib's scissor does not nest, so the pane's
      # rectangle is restated rather than restored.
      private def scissor_body_band(clip : {Int32, Int32}?) : Nil
        left, right = body_band(clip)
        Raylib.begin_scissor_mode(left, 0, {right - left, 0}.max, content_h)
      end

      # The x band a line draws into: the body pane, narrowed to *clip*'s
      # band when the line has one. What the scissor cuts to, and so what
      # can be said to have been drawn.
      private def body_band(clip : {Int32, Int32}?) : {Int32, Int32}
        left = @body_pane_x
        right = @body_pane_x + @body_pane_width
        if band = clip
          left = {left, band[0]}.max
          right = {right, band[1]}.min
        end
        {left, right}
      end

      # Records *span*'s link in `@drawn_body_links`, as the part of it the
      # scissor let through.
      #
      # **Only the part of a link that was drawn is recorded** (plan 285,
      # BUG CLIPLINK). A code line is never re-wrapped, so in a narrow
      # window a `[[link]]` late in one can start past the pane's edge:
      # nothing of it reaches the framebuffer, and `#in_body_pane?` keeps a
      # click from ever reaching it. Recording it anyway reported a link at
      # x 597 in an 800 px window, which the harness's "starts inside the
      # body region" rule refused. A link cut in part is recorded cut to
      # the same band `#scissor_body_band` cuts to, so the box is the drawn
      # ink: the scripted hover pin (`app_body.cr`) aims at its centre,
      # which on the uncut box could sit past the pane, and a link
      # scrolled in from the left is still listed (burl-support's break
      # pass, C1 and C2).
      private def record_drawn_link!(span : StyledSpan, placed : PlacedSpan, ref : LinkTarget) : Nil
        left, right = body_band(placed.clip)
        drawn = LinkBand.clamp(placed.x, span_width(span), left, right) || return
        # `target` is the note title for a `[[wikilink]]` and the URL for
        # an external one (#156) -- one string field, because what the
        # manifest is reporting is "where this link says it goes", and a
        # scenario asserting either reads it the same way. No schema
        # change on the harness side: `rules.cr`'s `body_links` already
        # treats it as opaque text.
        @drawn_body_links << DrawnLink.new(
          target: link_manifest_target(ref), x: drawn[0], y: placed.y,
          # **Asked of the ref, not of the underline** (#97). Inferring it
          # from `span.underline.broken?` looked natural and was wrong:
          # only a RICHTEXT span carries an underline at all -- markdown
          # says dangling in `Palette.link_dangling`, a colour -- so this
          # view would have reported every markdown link as live while
          # drawing half of them grey. Caught by the assertion added to
          # `bound-link-id-hidden-in-view` to document markdown's
          # behaviour, which found a bug in mine instead. One predicate at
          # both recorders, which is the same "one rule asked twice" the
          # comment in `#draw_structured` is about.
          dangling: dangling_ref?(ref),
          w: drawn[1], h: ROW_HEIGHT)
      end

      # A GFM table's rules. The header separator is the darker of the
      # two because it is the one a reader uses to find the head of the
      # table; the column rules are chrome and should stay behind the
      # text rather than compete with it.
      #
      # **Kept out of `Palette`, where the rest of the markdown view's
      # colours went** (#163), which is a line worth stating because it
      # is the only markdown colour left behind: `Palette` is ink that
      # forms a glyph in the user's own words, and these two draw a rule
      # *around* words. `md_table_rule_color` sharing `GRAY` with
      # `Palette.muted` is one more coincidence, not a
      # relationship. A theme will very likely want both of these
      # eventually; when it does they arrive on the strength of being
      # chrome a theme should own, not on the strength of the value they
      # already hold.
      private def md_table_rule_color : Raylib::Color
        Chrome.border_quiet
      end

      private def md_table_column_color : Raylib::Color
        Chrome.rule
      end

      # How far the pen advances past `span` -- the one answer both the
      # placement and the hit test use, exactly as `#measure_text` is
      # the one answer the plain path's caret and glyphs use. A box
      # declares its own width; text is measured at the size it will be
      # drawn at.
      private def span_width(span : StyledSpan) : Int32
        if box = span.box
          box.w
        else
          measure_text(span.text, span.size, span.face)
        end
      end

      # Where every visible structural span sits, in one pass.
      #
      # The whole point is that there is exactly one of these. The
      # drawing walks it and the click hit test (`#structured_link_at`)
      # walks it, so the pixel a glyph went to and the pixel a click is
      # resolved against are the same arithmetic rather than two copies
      # of it -- the rule `App#body_position_at`'s own comment states
      # for the plain path, which this view had no equivalent of until
      # a click had to mean something in it.
      #
      # Recomputed on demand rather than read back off the last frame,
      # which is what `DrawnAttachment`'s geometry block gives the same
      # reason for: `#run_script` replays its steps *before the first
      # frame*, so a hit test against what a previous draw recorded
      # would have nothing at all to read and every scripted
      # `click:x:y` into this pane would silently miss. What is recorded
      # (`@drawn_body_links`) is the manifest's ground truth; what is
      # hit-tested is this.
      private def place_structured(lines : Array(StyledLine)) : Array(PlacedSpan)
        placed = [] of PlacedSpan
        offset = @body_scroll.offset
        lines.each_with_index do |line, i|
          next if i >= offset + body_visible_rows
          # #87's one concession, and it is narrower than it looks. A
          # row above the viewport is skipped exactly as it always was
          # -- *unless* it carries an image tall enough to still be on
          # screen, in which case that span alone is placed (at a
          # negative `y`) and the rest of the row is not. An image is
          # the only thing in this view taller than its row, so this is
          # the only kind of line that can be partly visible from above,
          # and `#draw_span_texture` is what stops the invisible half
          # becoming ink outside the pane. Nothing else about the loop
          # moves: the pen still advances span by span, and the row grid
          # is still `i * ROW_HEIGHT`.
          above = i < offset
          next if above && !image_reaches_view?(line, i)
          y = (i - offset) * ROW_HEIGHT + body_text_top
          # `#body_text_x` (#338). The rendered views draw **no** marks
          # -- a `StyledLine` carries spans and an indent and has no way
          # back to the block it came from, so there is nothing to anchor
          # one to -- but they must still *reserve* the gutter, and that
          # is not tidiness. Clicking in a rendered view switches to
          # `Mode::EditBody` and positions the caret from the same
          # pointer, so a column that appeared on the way in would land
          # the caret two characters left of where the person clicked:
          # `#rich_toolbar_reserved?`'s bug rotated ninety degrees.
          left = body_text_x + line.indent
          x = left
          clip = line.clip.try { |(a, b)| {left + a, left + b} }
          line.spans.each do |span|
            # The whole of the layout model ticket #84 added, in two
            # lines: a span with an `x` moves the pen to it first, and
            # everything after it flows from there as usual. The row
            # grid is untouched -- row `i` is still `i * ROW_HEIGHT`
            # from `body_text_top`, which is what keeps
            # `#draw_structured`'s `DrawnLink h: ROW_HEIGHT` honest and
            # keeps virtualisation a row count rather than a running
            # sum of variable heights. A table's rows are grid rows; a
            # cell that wraps takes as many of them as it needs.
            if pinned = span.x
              x = left + pinned
            end
            w = span_width(span)
            # A clipped line places only what reaches into its band: a span
            # wholly scrolled out of it is skipped. Work saved, not a guard --
            # the scissor stops its ink and `#structured_hit_at` its clicks
            # (mutant R11, removing this, is equivalent).
            outside = clip && (x + w <= clip[0] || x >= clip[1])
            hidden = (key = span.hover_key) && !hovered_row?(key, y)
            placed << PlacedSpan.new(span, x, y, clip) unless (above && span.image.nil?) || outside || hidden
            x += w
          end
        end
        placed
      end

      # Whether `line`, which sits at row `index` above the viewport,
      # holds an image that still reaches into it.
      #
      # Pixels rather than rows, and against the same `ROW_HEIGHT` grid
      # `#place_structured` places against, so the answer here and the
      # rectangle drawn there are the same arithmetic -- the rule that
      # method is written under, applied one condition earlier.
      private def image_reaches_view?(line : StyledLine, index : Int32) : Bool
        top_of_view = @body_scroll.offset * ROW_HEIGHT
        line.spans.any? do |span|
          next false unless span.image
          next false unless box = span.box
          index * ROW_HEIGHT + box.dy + box.h > top_of_view
        end
      end

      # The interactive span under the pixel (`px`, `py`) in the
      # structural view, or nil -- a `[[link]]` (ticket #17) or a
      # checkbox carrying a named action (#176).
      #
      # A row band rather than a glyph-exact box vertically: rows tile
      # the pane on the `ROW_HEIGHT` grid the plain path also uses, and
      # a click between two lines of text belongs to one of them, not
      # to nothing.
      #
      # ## Where a checkbox's hit target is, exactly (#176)
      #
      # **The rectangle the `[ ]` run was drawn into, and nothing
      # else.** It is `#place_structured`'s output, so it is the drawn
      # rectangle by identity rather than by agreement -- which is the
      # sentence that method is written under, and a checkbox hit test
      # computed from the row's origin and a hardcoded glyph width would
      # be exactly the second computation it forbids.
      #
      # The two alternatives were both worse in a specific way:
      #
      #   * **The whole line.** A todo.txt task can contain a
      #     `[[wikilink]]` (`demo_seed.cr`'s fixture does), and a
      #     line-wide checkbox would swallow the click that means
      #     "follow it". Ticking a task by clicking a word in the middle
      #     of the sentence is also just wrong: nothing is drawn there
      #     to say the click would do that.
      #   * **A fixed box, or a minimum width.** `[ ]` measures 16px at
      #     the default `font_size` of 18 (probed against the running
      #     binary, not estimated), and a constant near that is the
      #     trouble rather than the fix: `Settings` allows 10 to 20, so
      #     the moment somebody moves the size the box and the glyphs
      #     part company and the pixels between them either ignore
      #     clicks or take ones aimed past them. A *floor* is the same
      #     objection wearing a hat -- at `font_size: 10` a 16px floor
      #     reaches past `]` and into the task text, which is the
      #     swallowing this whole section is about, just narrower. The
      #     run's own width is right at every size because it is the
      #     size.
      #
      # What that leaves is small in one axis -- 16px at the default --
      # and generous in the other: `ROW_HEIGHT` gives it the full 22px
      # band whether or not the glyphs fill it, so a pointer aimed at
      # the box has a 16x22 target and the two rows either side of it
      # belong to the tasks drawn there. A wrapped task's continuation
      # rows have no checkbox run at all, so a click on the second line
      # of a long task takes the caret, which is the honest answer:
      # there is nothing drawn there to tick.
      #
      # The trailing space after `]` deliberately does *not* widen it;
      # `#wrap_rows` gives a separating space the *following* run's
      # style, so that space belongs to the task text, and the run this
      # finds is the two brackets and the gap between them.
      private def structured_hit_at(lines : Array(StyledLine), px : Int32, py : Int32) : StyledSpan?
        structured_span_at(lines, px, py) { |span| !!(span.link || span.action) }
      end

      # The first placed span `wanted` accepts whose drawn rectangle holds
      # the point, by the hit test's own geometry: what a click hits, and
      # what the footer's hover over a citation marker asks for, a marker
      # past `MAX_CITATIONS` included, which is no click target
      # (`#citation_marker_at`).
      private def structured_span_at(lines : Array(StyledLine), px : Int32, py : Int32,
                                     & : StyledSpan -> Bool) : StyledSpan?
        hit = place_structured(lines).find do |placed|
          span = placed.span
          next false unless yield span
          # A span cut by its line's clip answers only inside the band: a
          # board card half scrolled past the text's edge is not clickable
          # in the margin it no longer draws in.
          next false if (band = placed.clip) && !(band[0] <= px < band[1])
          w = span_width(span)
          top, h = hit_band(span)
          px >= placed.x && px < placed.x + w &&
            py >= placed.y + top && py < placed.y + top + h
        end
        hit.try(&.span)
      end

      # The vertical band a span answers clicks in, relative to the top
      # of its placed row: `ROW_HEIGHT` for everything that is a line of
      # text, and the box's own rectangle for #87's thumbnail.
      #
      # An image is the first thing in this view taller than its row, so
      # it is the first thing whose drawn rectangle and whose row band
      # are different rectangles -- and the section above is explicit
      # that a hit target is *the rectangle the span was drawn into*.
      # A 176-pixel-tall picture that could only be clicked in its top
      # 22 pixels would be the fixed-box mistake that section rejects,
      # in the other axis.
      #
      # The band can start above the pane for an image scrolled half off
      # the top, and nothing needs to clamp it: `#body_interaction_at`
      # asks `#in_body_pane?` first, so a pixel outside the pane never
      # reaches here in the first place.
      private def hit_band(span : StyledSpan) : {Int32, Int32}
        box = span.box
        return {0, ROW_HEIGHT} unless span.image && box
        {box.dy, {box.h, ROW_HEIGHT}.max}
      end

      private def append_wrapped(lines : Array(StyledLine), spans : Array(StyledSpan), indent : Int32) : Nil
        lines.concat(wrapped_spans(spans, indent))
      end

      # Greedy word wrap over styled runs.
      #
      # The AST gives structure, not layout, so this is the layout pass:
      # break on whitespace, measure every candidate word with
      # `#measure_text` against the font and size it will actually be
      # drawn at. Deliberately the *same* measurement primitive the plain
      # path's cursor math uses rather than a second approach.
      #
      # This view measured its wrap from the day it was written and the
      # plain path did not, which is why the two disagreed about where a
      # paragraph ends for as long as they did: Escape out of an edit
      # moved every line break, and the editing view was the one wearing
      # the fat right margin. Ticket #209 fixed that from the other end
      # -- `App#body_wrap` is now pixels too, against the same
      # `@body_pane_width` this method uses -- so the remaining
      # difference between the two wrappers is only the one this file
      # exists for: a line here can mix two font sizes and two faces,
      # and is measured run by run rather than segment by segment.
      #
      # A single word wider than the pane is left to overflow rather than
      # broken mid-word: it runs off the right edge and is clipped by the
      # framebuffer. **Except a link** (note 200, option B, 2026-09-26):
      # an address that wide wraps at its own punctuation instead -- see
      # `LinkBreak` -- because clipping one hid the rest of it with
      # nothing to say there was more.
      private def wrapped_spans(spans : Array(StyledSpan), indent : Int32) : Array(StyledLine)
        # `#reserve_image_rows` (app_images.cr) is a no-op for every
        # producer that has no images in it, which is all of them except
        # markdown -- and it runs *after* the wrap because the wrap is
        # what decides which row a thumbnail landed on. It is here and
        # not inside `#wrap_rows` deliberately: a table cell wraps
        # through that method against its column width and reserves
        # nothing, because a cell's height is `#append_table`'s to
        # decide and an image inside one is a case #84 did not open.
        reserve_image_rows(
          wrap_rows(spans, body_text_width - indent).map { |row| StyledLine.new(row, indent) })
      end

      # `#wrapped_spans` without the `StyledLine`, and with the width
      # named rather than derived from the pane.
      #
      # Split out for `#append_table` (ticket #84), which wraps a cell
      # inside its *column* -- the one thing the pane-derived width
      # cannot express. Kept as one method rather than two so a table
      # cell breaks lines by exactly the rules a paragraph does,
      # `#coalesce` included: a cell is prose in a narrower box, and a
      # second wrapper would be a second set of answers to "does this
      # word fit".
      private def wrap_rows(spans : Array(StyledSpan), max_width : Int32) : Array(Array(StyledSpan))
        wrap_rows_widest(spans, max_width)[0]
      end

      # What `span`'s text breaks into: words and the spaces between them.
      # A wikilink that fits on a row is one word, spaces and all, so it
      # moves down whole (note 2441, "Wikilink wraps at its space").
      private def wrap_tokens(span : StyledSpan, max_width : Int32) : Regex
        whole = span.link.is_a?(Burl::WikiLinks::Ref) &&
                measure_text(span.text.strip, span.size, span.face) <= max_width
        whole ? /\s+|\S(?:.*\S)?/ : /\s+|\S+/
      end

      # `#wrap_rows`, and the widest row it made as `RowExtent` measures it
      # -- where that row's last glyph is drawn, unrounded. `#append_table`
      # sizes a column by it, so a column and the wrapper that fills it
      # answer "does this fit" by one rule (lane-wrapdrop, burl-ff's
      # finding: a column sized by summing rounded span widths was
      # narrower than its own widest cell's drawn extent whenever that
      # rounded down, and the cell's last word wrapped).
      private def wrap_rows_widest(spans : Array(StyledSpan), max_width : Int32) : {Array(Array(StyledSpan)), Float32}
        max_width = {max_width, 1}.max
        widest = 0_f32
        lines = [] of Array(StyledSpan)
        current = [] of StyledSpan
        # Where `current`'s last glyph will be drawn: not a sum of word
        # widths, which is what let a row run past the pane (`RowExtent`).
        row = RowExtent(StyledSpan).new
        pending = false
        # #476: the source offset of the whitespace a pending space stands
        # for. The space is drawn in the *following* run's style (below),
        # but it came from wherever the whitespace was.
        pending_src = nil.as(Int32?)
        spans.each do |span|
          # A hard break ends the line here and is never drawn (#86):
          # it is consumed by the wrapper and never joins `current`, so
          # nothing downstream -- `#coalesce`, `#place_structured`,
          # `#draw_structured` -- has to know it existed. Flushed even
          # when `current` is empty, because two breaks in a row mean a
          # blank line and dropping one would silently swallow it.
          if span.hard_break
            widest = {widest, row.width}.max
            lines << coalesce(current)
            current = [] of StyledSpan
            row = RowExtent(StyledSpan).new
            pending = false
            next
          end
          # A span that paints a box is **one token** (#87). It has no
          # text to break on, so the scanner below would emit nothing
          # for it and drop it entirely -- which is how an image would
          # have disappeared the moment it met a wrapper rather than
          # being built into a `StyledLine` by hand, as #84's table
          # cells are. It fits or it starts a new row, exactly as an
          # unbreakable word does, and like an over-wide word it is
          # left to overflow rather than shrunk: the shrinking already
          # happened, in `InlineImages.fit`.
          if span.box
            space = StyledSpan.new(" ", span.color, span.size, span.link,
              face: span.face, strike: span.strike, underline: span.underline,
              action: span.action, cite: span.cite,
              src: pending_src.try { |o| [o] })
            fitted = row_with(pending ? row_with(row, space) : row, span)
            if !current.empty? && fitted.width > max_width
              widest = {widest, row.width}.max
              lines << coalesce(current)
              current = [] of StyledSpan
              row = row_with(RowExtent(StyledSpan).new, span)
              pending = false
            else
              if pending
                current << space
                pending = false
              end
              row = fitted
            end
            current << span
            next
          end
          span.text.scan(wrap_tokens(span, max_width)) do |match|
            token = match[0]
            if token[0].whitespace?
              unless current.empty?
                pending = true
                pending_src = span.src.try(&.[match.begin]?)
              end
              next
            end
            width = measure_text(token, span.size, span.face)
            # A link wider than the row: every row of it but the last is
            # a line of its own, and the last is left open for whatever
            # follows, as any word is. It starts a fresh row first -- the
            # row it would have joined keeps its words, and the address
            # breaks only where it has to ("fresh row first", Paul,
            # 2026-09-26) -- so the separating space is dropped with the
            # line end, as it is for a word that moves down.
            if span.link && width > max_width
              unless current.empty?
                widest = {widest, row.width}.max
                lines << coalesce(current)
                current = [] of StyledSpan
              end
              pending = false
              rows = LinkBreak.rows(token, max_width) { |text| measure_text(text, span.size, span.face) }
              rows.each_with_index do |(from, count), i|
                piece = StyledSpan.new(token[from, count], span.color, span.size, span.link,
                  image: span.image,
                  face: span.face, strike: span.strike, underline: span.underline,
                  action: span.action, cite: span.cite,
                  src: span.src.try(&.[match.begin + from, count]?))
                if i < rows.size - 1
                  widest = {widest, row_with(RowExtent(StyledSpan).new, piece).width}.max
                  lines << coalesce([piece])
                else
                  current = [piece]
                  row = row_with(RowExtent(StyledSpan).new, piece)
                end
              end
              next
            end
            # `image` survives the wrap the way `link` and `action` do,
            # and it is on the separating space for the same reason it is
            # on them (#87). A failed image is a run of ordinary text
            # saying so, and it has to reach the manifest as an image or
            # the "degrade, do not go silent" half of the ticket is
            # unassertable.
            #
            # Withholding it from the space was tried first, on the
            # grounds that a space has no ink and the manifest's
            # contract is that a recorded rectangle does. It is wrong,
            # and the reason is `#coalesce` below: a space that differs
            # from the words either side of it breaks the run into one
            # span per token, and `#measure_text` rounds, so
            # `[image not attached: a.png]` would be drawn six pixels
            # wider than the same characters measured whole -- the
            # rounding trap that file's own header records eleven
            # goldens learning. With the payload on the space the whole
            # run merges back into one span, and there is no lone space
            # left to record.
            word = StyledSpan.new(token, span.color, span.size, span.link,
              image: span.image,
              face: span.face, strike: span.strike, underline: span.underline,
              action: span.action, cite: span.cite, bad_date: span.bad_date,
              src: span.src.try(&.[match.begin, token.size]?))
            # The separating space takes the *following* run's style,
            # `link` and `action` included -- which is what puts the
            # space inside `[[Getting started]]` back together with both
            # of its halves in `#coalesce` below. It also means the space
            # before a link belongs to the link, widening its click
            # target by one space; that is the same latitude the colour
            # has always had (this span has been drawn in `Palette.link`
            # since D7 -- a space has no ink to show it) and is worth
            # strictly more than the alternative, which is two blue runs
            # measured separately and drawn a pixel apart.
            space = StyledSpan.new(" ", span.color, span.size, span.link,
              image: span.image,
              face: span.face, strike: span.strike, underline: span.underline,
              action: span.action, cite: span.cite,
              src: pending_src.try { |o| [o] })
            fitted = row_with(pending ? row_with(row, space) : row, word)
            if !current.empty? && fitted.width > max_width
              widest = {widest, row.width}.max
              lines << coalesce(current)
              current = [] of StyledSpan
              row = row_with(RowExtent(StyledSpan).new, word)
              pending = false
            else
              if pending
                current << space
                pending = false
              end
              row = fitted
            end
            current << word
          end
        end
        unless current.empty?
          widest = {widest, row.width}.max
          lines << coalesce(current)
        end
        {lines, widest}
      end

      # `row` with `piece` drawn after it, as `#place_structured` will draw
      # it: in the open run when `#coalesce` would merge them, as a new run
      # otherwise. See `RowExtent`.
      private def row_with(row : RowExtent(StyledSpan), piece : StyledSpan) : RowExtent(StyledSpan)
        if box = piece.box
          return row.add_box(box.w) { |text, run| measure_text(text, run.size, run.face) }
        end
        same = row.style.try { |run| same_run?(run, piece) } || false
        row.add(piece.text, piece, same, pen_advance(piece.text, piece.size, piece.face)) do |text, run|
          measure_text(text, run.size, run.face)
        end
      end

      # The widest run of non-whitespace in `spans` -- a cell's
      # min-content width (ticket #84).
      #
      # Split on whitespace per span and measured at that span's size,
      # which is exactly what `#wrap_rows` does when it decides whether
      # a token fits, so the two agree on what a "word" is by
      # construction. That includes agreeing on the odd case: a word
      # that a `**bold**` run splits down the middle is two tokens to
      # the wrapper and two tokens here, and neither will break it.
      #
      # **One word the two now answer differently, on purpose: a link
      # wider than its box.** `#wrap_rows` breaks it (`LinkBreak`, note
      # 200) and this still measures it whole. That keeps a link's column
      # as wide as the table can afford, which is the better answer while
      # it can; only when not even every column's minimum fits -- the
      # third case in `#append_table` -- does the cell get less than the
      # address, and there it now wraps inside its cell rather than
      # running into the next column's text.
      #
      # Beside `#wrap_rows` rather than beside its one caller
      # (`#append_table`, app_markdown.cr) precisely because of that
      # sentence: "the two agree by construction" is a claim about these
      # two methods, and it is only checkable while they can be read
      # together. Min-content is a layout measurement, not a markdown
      # one -- the next producer that needs to squeeze something into a
      # box wants this, not a second copy of it.
      # **A span that paints a box is one token here too** (ticket
      # #262). That is the paragraph above being kept true rather than
      # an addition to it: #87 taught `#wrap_rows` that a `SpanBox` has
      # no text to break on and therefore fits or starts a new row, and
      # left this method scanning `span.text` -- which for a thumbnail
      # is `""`. So an image contributed **nothing** to its cell's
      # min-content width, and a table squeezed past its natural size
      # gave that column less room than the picture already occupied,
      # which the wrapper then let overflow into the next column's
      # glyphs. Exactly the failure #84's first recorded golden showed
      # with `[[Getting` sitting on a neighbouring cell, one unbreakable
      # thing later.
      private def widest_word(spans : Array(StyledSpan)) : Int32
        widest = 0
        spans.each do |span|
          if box = span.box
            widest = box.w if box.w > widest
            next
          end
          span.text.scan(/\S+/) do |match|
            width = measure_text(match[0], span.size, span.face)
            widest = width if width > widest
          end
        end
        widest
      end

      # Merges neighbouring runs that share a colour and a size back into
      # one span.
      #
      # Not cosmetic, and not an optimisation: `#measure_text` **rounds**
      # to whole pixels, so measuring "Start", " " and "here." separately
      # and drawing each at the accumulated total lands "here." up to a
      # pixel away from where a single `draw_text("Start here.", ...)`
      # puts it. The wrapper above has to split on whitespace to wrap at
      # all, which means every unstyled paragraph arrives here as a pile
      # of word-sized runs; without this, a plain markdown paragraph
      # would render *almost* like the raw path instead of identically to
      # it, and eleven committed goldens said so when this was first run.
      # Same family as the cursor-misalignment bug: one string measured
      # in pieces is not the same width as that string measured whole.
      private def coalesce(spans : Array(StyledSpan)) : Array(StyledSpan)
        merged = [] of StyledSpan
        spans.each do |span|
          last = merged.last?
          # `link` joins colour and size in the key (ticket #17), so
          # that two *different* links written back to back stay two
          # spans with two targets rather than merging into one blue
          # run that could only follow one of them. It splits nothing
          # that used to merge except that case: every other adjacent
          # pair sharing a colour shares a link (or shares nil), which
          # is why no golden moved.
          # A span that pins its own origin or paints a box is never
          # merged into the run before it (ticket #84): merging would
          # either discard the `x` that put a table cell in its column
          # or concatenate text onto a rectangle. Nothing produces such
          # a span *before* this pass today -- `#append_table` sets `x`
          # on already-coalesced runs -- so this splits nothing that
          # used to merge; it is here so that it cannot start to.
          # `face` and `strike` join the key for the same reason `size`
          # is in it (#64, #86): two runs merged into one are measured
          # and drawn as one string, so merging a bold run into a
          # regular one would measure the whole of it in the wrong
          # atlas. `hard_break` is absent from the key on purpose --
          # `#wrap_rows` consumes those and none ever reaches here.
          # `action` is in it on exactly `link`'s argument (#176): two
          # runs merged into one are hit-tested as one rectangle, so
          # merging a checkbox into the text beside it would make the
          # whole task line tick it. It *has* to merge with itself,
          # though -- `#wrap_rows` splits `[ ]` into three tokens on the
          # way to measuring them, and this is what puts them back.
          # `image` joins the key on `link`'s argument once more (#87):
          # two runs merged into one are *recorded* as one rectangle, so
          # merging two unavailable images into a single run would report
          # one image where the body names two -- and merging one into
          # the prose beside it would claim the whole sentence was the
          # apology. It has to merge with *itself*, though, for the same
          # reason `action` does: `#wrap_rows` splits
          # `[image not attached: a.png]` into five tokens on the way to
          # measuring them, and this is what puts them back.
          if last && same_run?(last, span)
            merged[-1] = StyledSpan.new(last.text + span.text, last.color, last.size, last.link,
              x: last.x, box: last.box, image: last.image,
              face: last.face, strike: last.strike,
              underline: last.underline, action: last.action, cite: last.cite, bad_date: last.bad_date,
              src: merge_src(last, span))
          else
            merged << span
          end
        end
        merged
      end

      # Whether `span` drawn after `last` merges into `last`'s run --
      # `#coalesce`'s rule, and the reasons for each term are above it.
      # A method because `#wrap_rows` asks it too (`#row_with`): the width
      # the wrapper counts is the width of the runs this makes, so the two
      # must agree on where a run ends.
      private def same_run?(last : StyledSpan, span : StyledSpan) : Bool
        span.x.nil? && span.box.nil? && last.box.nil? &&
          last.color == span.color && last.size == span.size && last.link == span.link &&
          last.image == span.image &&
          last.face == span.face && last.strike == span.strike &&
          last.underline == span.underline && last.action == span.action && last.cite == span.cite &&
          last.bad_date == span.bad_date
      end

      # Two runs' `src` joined the way their text is: nil only when
      # neither had any, and -1 for each character of the side that did
      # not (see `StyledSpan#src`).
      private def merge_src(a : StyledSpan, b : StyledSpan) : Array(Int32)?
        sa, sb = a.src, b.src
        return nil if sa.nil? && sb.nil?
        (sa || Array.new(a.text.size, -1)) + (sb || Array.new(b.text.size, -1))
      end
    end
  end
end
