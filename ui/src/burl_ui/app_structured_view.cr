require "raylib-widgets/syntax_highlighter"
require "./app"
require "./body_display"
require "./markdown"
require "./todotxt"

module Burl
  module UI
    # The read-only structural rendering (Item 3b): the layout passes
    # that turn a markdown or todo.txt body into `StyledLine`s, the
    # word-wrap that fits them to the pane, and `#draw_structured`,
    # which draws any already-laid-out lines. Split out of `app_draw.cr`
    # because it is a self-contained layout engine with exactly one
    # caller (`#draw_body_pane`, in `app_body.cr`) and two peers that
    # produce the same `StyledLine` shape -- `app_rich_text.cr`'s
    # `#richtext_lines` is the third producer and already lived in its
    # own file, which is the precedent this follows.
    #
    # What deliberately stays behind, and where:
    #   - `app_body.cr` keeps `#draw_body_pane`, the dispatch that
    #     decides whether a frame draws a structural view at all --
    #     that decision is about the body pane's mode/format, not about
    #     how a view lays out.
    #   - `app_body.cr` keeps `TOKEN_COLORS` and `#token_runs`: those
    #     colour the *editing* view's raw source through
    #     `SyntaxHighlighter`, a different mechanism from this file's
    #     AST/parse-based layout, even though both end in coloured runs.
    #     `#code_spans` below is the one place the two meet: it reads
    #     `TOKEN_COLORS` rather than owning a palette, because a fenced
    #     block coloured one way while you edit it and another way while
    #     you read it is the complaint ticket #85 was about.
    #   - `markdown.cr`/`todotxt.cr` stay the raylib-free parsers; this
    #     file is the part that knows what a pixel is (`#measure_text`
    #     for wrap decisions, `Raylib::Color` for styling).
    class App
      # --- read-only structural rendering (Item 3b) -------------------
      #
      # **One font face, so "bold" is a colour.** `Fonts.load` loads a
      # single DejaVu Sans regular atlas -- no bold face, no italic face,
      # no synthetic slanting -- so `**strong**` and `*emphasis*` below
      # are drawn in distinct *colours* rather than distinct weights.
      # That is a stated v1 limitation of this item, not an oversight:
      # loading and juggling three atlases (and deciding what happens at
      # bold-italic) is its own piece of work, and the point here is a
      # modest structural view, not a typesetter. If a second face ever
      # lands, these two constants are where it plugs in.
      #
      # Body text keeps the plain path's own `DARKGRAY` deliberately: a
      # markdown note that is one paragraph of prose should render
      # identically whether it went through here or through the raw
      # path, so the *only* visible difference is real structure.
      MD_TEXT     = Raylib::DARKGRAY
      MD_HEADING  = Raylib::BLACK
      MD_STRONG   = Raylib::MAROON
      MD_EMPHASIS = Raylib::DARKPURPLE
      MD_MARKER   = Raylib::DARKBLUE
      MD_CODE     = Raylib::DARKGREEN
      MD_LINK     = Raylib::BLUE

      TODO_TEXT     = Raylib::DARKGRAY
      # A completed task stays legible but recedes -- the todo.txt
      # equivalent of a strikethrough, which one font face cannot draw
      # either.
      TODO_DONE     = Raylib::GRAY
      TODO_BOX      = Raylib::DARKGRAY
      TODO_PRIORITY = Raylib::MAROON
      TODO_PROJECT  = Raylib::DARKGREEN
      TODO_CONTEXT  = Raylib::DARKBLUE

      # How much bigger a heading is than body text, by level.
      #
      # Small numbers, and the ceiling below is the real reason. Headings
      # are capped at `Fonts::BASE_FONT_SIZE` -- the size the one font
      # atlas was rasterised at, which is deliberately `MAX_FONT_SIZE`
      # exactly (see fonts.cr's long note) so that nothing in the app is
      # ever *magnified* out of that atlas. Asking for 22 out of a 20px
      # atlas is a 1.1x bilinear upsample, and it is not merely soft: it
      # bled a pixel of ink to the *left* of the body pane's declared
      # region, which the render harness caught on the first recorded
      # frame. So h1 gets +2 and h2 +1 rather than +4/+2, and at the
      # maximum font size headings are distinguished by colour alone.
      # `ROW_HEIGHT` is the second cap for the same class of reason:
      # everything below draws on the plain path's fixed 22px row grid.
      HEADING_BUMP = {1 => 2, 2 => 1}

      # A GFM table's rules. The header separator is the darker of the
      # two because it is the one a reader uses to find the head of the
      # table; the column rules are chrome and should stay behind the
      # text rather than compete with it.
      MD_TABLE_RULE   = Raylib::GRAY
      MD_TABLE_COLUMN = Raylib::LIGHTGRAY

      # Indent, in pixels, for a code block's or block quote's contents.
      STRUCT_INDENT_PX = 16

      # The horizontal space between two table columns' text: the column
      # rule sits in the middle of it, so each cell gets half of it as
      # padding on each side.
      TABLE_GUTTER_PX = 14

      # The narrowest a column is squeezed to when a table does not fit.
      # Roughly four or five characters of body text, which is about
      # where word wrap inside a cell stops producing anything readable.
      TABLE_MIN_COL_PX = 32

      # A filled rectangle drawn where a span's glyphs would have gone,
      # instead of them. `dy`, `w` and `h` are relative to the span's
      # placed origin -- the top-left of the row it sits on -- so a rule
      # can be put anywhere inside that row's `ROW_HEIGHT` band without
      # the band itself having to change size.
      #
      # This is what a table's header separator and its column rules
      # are (ticket #84), and it is *why* they are rectangles: `Fonts.load`
      # rasterises raylib's default 95-glyph ASCII set, so U+2500 box
      # drawing draws as the fallback glyph. Verified by rendering, not
      # assumed -- the same trap `#append_list`'s marker comment records.
      record SpanBox, dy : Int32, w : Int32, h : Int32

      # One run of same-styled text inside a laid-out line. Carries its
      # own size as well as its colour because a heading line is drawn
      # larger than body text, and `#draw_structured` measures each span
      # to place the next one -- a span that measured at one size and
      # drew at another is the cursor-misalignment bug in miniature.
      #
      # `link` is the `[[target]]` this run is part of, or nil for
      # ordinary text (ticket #17). Carried on the span rather than
      # inferred from `MD_LINK` at hit-test time because the colour is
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
      record StyledSpan, text : String, color : Raylib::Color, size : Int32,
        link : Burl::WikiLinks::Ref? = nil,
        x : Int32? = nil,
        box : SpanBox? = nil

      # One laid-out line: its spans left to right, and the pixel indent
      # its left edge sits at within the body pane.
      record StyledLine, spans : Array(StyledSpan), indent : Int32

      # One span at the pixel it is drawn at. The structural view's
      # answer to "where is this actually on screen", produced once per
      # frame by `#place_structured` and consumed by both the drawing
      # and the hit test -- see that method for why those two must not
      # be two computations.
      record PlacedSpan, span : StyledSpan, x : Int32, y : Int32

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
      private def draw_structured(lines : Array(StyledLine)) : Nil
        @body_lines = lines.size
        @body_scroll.update(lines.size, body_visible_rows)
        place_structured(lines).each do |placed|
          span = placed.span
          if box = span.box
            # `placed.y` is the top of the row band, so `dy` is what
            # decides whether a rule sits under a header (`ROW_HEIGHT - 2`)
            # or runs the height of the band (a column rule). Nothing
            # here is clipped by hand: `#draw`'s body-pane scissor
            # (app_draw.cr) is the pane's edge, and a table wider than
            # the pane meets it there -- see `#append_table` on overflow.
            Raylib.draw_rectangle(placed.x, placed.y + box.dy, box.w, box.h, span.color)
          else
            draw_text(span.text, placed.x, placed.y, span.size, span.color)
          end
          # Recorded at the moment it is drawn, from the same rectangle
          # the glyphs went into -- `DrawnAttachment`'s contract
          # (app_attachments.cr), for the same reason: the manifest
          # reports this as render-harness ground truth, and a link
          # burl claims to have drawn somewhere it did not is the one
          # thing a golden cannot say out loud.
          next unless ref = span.link
          @drawn_body_links << DrawnLink.new(
            target: ref.target, x: placed.x, y: placed.y,
            w: span_width(span), h: ROW_HEIGHT)
        end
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
          measure_text(span.text, span.size)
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
        lines.each_with_index do |line, i|
          next if i < @body_scroll.offset || i >= @body_scroll.offset + body_visible_rows
          y = (i - @body_scroll.offset) * ROW_HEIGHT + body_text_top
          left = @body_pane_x + line.indent
          x = left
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
            if offset = span.x
              x = left + offset
            end
            placed << PlacedSpan.new(span, x, y)
            x += span_width(span)
          end
        end
        placed
      end

      # The `[[target]]` under the pixel (`px`, `py`) in the structural
      # view, or nil (ticket #17).
      #
      # A row band rather than a glyph-exact box vertically: rows tile
      # the pane on the `ROW_HEIGHT` grid the plain path also uses, and
      # a click between two lines of text belongs to one of them, not
      # to nothing.
      private def structured_link_at(lines : Array(StyledLine), px : Int32, py : Int32) : Burl::WikiLinks::Ref?
        hit = place_structured(lines).find do |placed|
          next false unless placed.span.link
          w = span_width(placed.span)
          px >= placed.x && px < placed.x + w &&
            py >= placed.y && py < placed.y + ROW_HEIGHT
        end
        hit.try(&.span.link)
      end

      # The whole of a markdown body, laid out. A blank line between
      # top-level blocks, matching how the source itself reads and
      # keeping the line count roughly comparable to the raw view, so
      # toggling between the two doesn't jump the scroll position around.
      private def markdown_lines(source : String) : Array(StyledLine)
        lines = [] of StyledLine
        # `document` is a plain Crystal object tree holding Crystal
        # `String`s -- no cmark memory reaches this file at all, and none
        # of it is alive by the time `Markdown.parse` returns (ticket #37;
        # markdown.cr explains why that is the fix rather than a style).
        #
        # This used to end with `raise if document.type.none?`, reading the
        # document one last time so the collector could not free the C tree
        # out from under a walk that had stopped referencing it. That was a
        # real bug and a real fix -- "Invalid memory access (signal 11)"
        # while simply arrowing onto a markdown note, invisible to a render
        # harness that draws four frames and exits -- and it is now
        # impossible by construction rather than by a line somebody has to
        # remember not to delete.
        document = Markdown.parse(source)
        Markdown.blocks(document).each_with_index do |block, i|
          lines << StyledLine.new([] of StyledSpan, 0) unless i.zero?
          append_block(lines, block, 0)
        end
        lines
      end

      # One markdown block, appended to `lines` at `indent` pixels in.
      # Recursive, because lists and block quotes contain blocks.
      private def append_block(lines : Array(StyledLine), node : Markdown::Node, indent : Int32) : Nil
        size = @settings.font_size
        case
        when Markdown.heading?(node)
          level = Markdown.heading_level(node) || 1
          heading_size = {size + (HEADING_BUMP[level]? || 0), ROW_HEIGHT, Fonts::BASE_FONT_SIZE}.min
          append_wrapped(lines, inline_spans(node, MD_HEADING, heading_size), indent)
        when Markdown.list?(node)
          append_list(lines, node, indent)
        when Markdown.code_block?(node)
          # A code block is the one place markdown's own line breaks are
          # the layout: re-wrapping `puts "hello"` at the pane width
          # would be actively wrong. Drawn line for line, indented, and
          # left to run off the right edge if it must.
          # `BodyDisplay.strip`, for the same reason `#append_text_with_links`
          # uses `Ref#literal` (ticket #42): a code block draws its source
          # verbatim, and `WikiLinks` has no code-fence awareness -- a
          # `[[like this]]` inside a fence *is* extracted and so *is*
          # bound, which would otherwise leave a fenced block as the one
          # place in the app an id is still on screen. It is not coloured
          # or clickable in here, and does not become so; only the 34
          # characters nobody typed go.
          #
          # Syntax highlighted since ticket #85, and the highlighting is
          # careful to be *within* a line rather than across one: each
          # source line still becomes exactly one `StyledLine`, appended
          # straight to `lines` and never through `#append_wrapped`, so
          # nothing here can introduce a wrap. All that changed is how
          # many spans that one line is made of.
          #
          # **`Markdown.code_language(node)` is deliberately not
          # consulted.** The fence's tag is parsed and available -- it
          # has been since markdown.cr learned to read it -- and every
          # fenced block is nonetheless highlighted the same way, tag or
          # no tag, recognised or not. There is one tokenizer, not a
          # per-language set (see `SyntaxHighlighter.tokenize_code`,
          # where the same decision is written from the other side), and
          # the honest v1 of this is a shared set of rules rather than a
          # language table nobody would keep current. So: the tag is
          # unused on purpose, not forgotten, and `#code_language` is
          # where a future per-language pass plugs in.
          BodyDisplay.strip(node.literal).chomp('\n').split('\n').each do |code|
            lines << StyledLine.new(code_spans(code, size), indent + STRUCT_INDENT_PX)
          end
        when Markdown.table?(node)
          append_table(lines, node, indent)
        when node.type.block_quote?
          node.children.each { |child| append_block(lines, child, indent + STRUCT_INDENT_PX) }
        when node.type.thematic_break?
          lines << StyledLine.new([StyledSpan.new("- - - - -", MD_MARKER, size)], indent)
        else
          # Paragraphs, and everything cmark-gfm can hand back that this
          # has no dedicated treatment for (HTML blocks, footnote
          # definitions): drawn as their inline content, which degrades
          # to readable text rather than to nothing. Tables used to land
          # here too, and it is worth recording what that looked like,
          # because "degrades to readable text" is not what it did:
          # rows and cells hold no literal of their own, so every cell
          # in the table concatenated into one wrapped paragraph with no
          # grid, no alignment and no row boundaries (ticket #84).
          append_wrapped(lines, inline_spans(node, MD_TEXT, size), indent)
        end
      end

      # One line of a fenced code block, split into coloured runs
      # (ticket #85).
      #
      # `MD_CODE` is the base: everything `tokenize_code` does *not*
      # cover keeps the exact colour the whole line used to be drawn in.
      # That is what makes this change invisible where it has nothing to
      # say -- a block of `foo.bar(baz)` produces no tokens, takes the
      # early return, and renders the identical single span it always
      # did, so the goldens that move are only the ones with something
      # in them to colour.
      #
      # The kind-to-colour lookup is `TOKEN_COLORS`, the editing view's
      # own map (app_body.cr), rather than a second table beside
      # `MD_CODE`: the whole complaint behind this ticket was the two
      # views disagreeing about a fenced block, and a copied palette is
      # how they would start disagreeing again. `|| MD_CODE` rather than
      # `|| TOKEN_COLORS[:plain]` for a kind that map has not heard of,
      # so an unmapped token degrades to the surrounding code colour
      # instead of to body-text grey.
      private def code_spans(code : String, size : Int32) : Array(StyledSpan)
        tokens = RaylibWidgets::SyntaxHighlighter.tokenize_code(code)
        return [StyledSpan.new(code, MD_CODE, size)] if tokens.empty?
        spans = [] of StyledSpan
        at = 0
        tokens.each do |token|
          spans << StyledSpan.new(code[at...token.start_col], MD_CODE, size) if token.start_col > at
          spans << StyledSpan.new(code[token.start_col...token.end_col],
            TOKEN_COLORS[token.kind]? || MD_CODE, size)
          at = token.end_col
        end
        spans << StyledSpan.new(code[at..], MD_CODE, size) if at < code.size
        spans
      end

      # A bulleted, ordered, or GFM task list. The marker sits at
      # `indent` and the item's own content is indented past it, so a
      # wrapped second line hangs under the text rather than under the
      # bullet, and a nested list steps in by exactly one marker width.
      private def append_list(lines : Array(StyledLine), list : Markdown::Node, indent : Int32) : Nil
        size = @settings.font_size
        ordered = Markdown.ordered_list?(list)
        number = {list.list_start.to_i, 1}.max
        list.children.each do |item|
          next unless Markdown.list_item?(item)
          # ASCII only, and not a stylistic choice: `Fonts.load` calls
          # `LoadFontEx` with a null codepoint list, which rasterises
          # raylib's default 95-glyph ASCII set and nothing else, so
          # U+2022 BULLET or U+2611 BALLOT BOX WITH CHECK would draw as
          # the atlas's fallback glyph rather than as themselves.
          # Checked by rendering them, not assumed.
          marker = if item.tasklist_item?
                     item.tasklist_item_checked? ? "[x] " : "[ ] "
                   elsif ordered
                     "#{number}. "
                   else
                     "- "
                   end
          number += 1
          content_indent = indent + measure_text(marker, size)
          first_line = lines.size
          item.children.each do |child|
            if Markdown.list?(child)
              append_list(lines, child, content_indent)
            else
              append_block(lines, child, content_indent)
            end
          end
          # The marker goes on the item's first line, pulled back to the
          # item's own indent. An item that laid out to nothing at all
          # (an empty `-`) still gets a line, so the list keeps its shape.
          marker_span = StyledSpan.new(marker, MD_MARKER, size)
          if head = lines[first_line]?
            lines[first_line] = StyledLine.new([marker_span] + head.spans, indent)
          else
            lines << StyledLine.new([marker_span], indent)
          end
        end
      end

      # A GFM table (ticket #84).
      #
      # ## It stays on the `ROW_HEIGHT` grid
      #
      # Every line this appends is an ordinary `StyledLine`, so row `i`
      # is still `i * ROW_HEIGHT + body_text_top` and the scroll is
      # still a row count. What varies is how many grid rows one *table*
      # row takes: a cell that does not fit its column wraps, and the
      # table row is as tall as its tallest cell. That is deliberately
      # the opposite of teaching the grid variable heights -- the grid
      # is what `#draw_structured` reports every `DrawnLink` with
      # (`h: ROW_HEIGHT`), what `#structured_link_at` bands a click
      # into, and what the plain path scrolls by, and a table is not
      # worth making all three of those conditional.
      #
      # ## Overflow: shrink, then wrap, then clip -- in that order
      #
      # Columns are first measured at their natural width (the widest
      # cell in each). If they fit, they are drawn at it. If they do
      # not, every column is scaled down in proportion to what it asked
      # for, with a `TABLE_MIN_COL_PX` floor, and the cells that no
      # longer fit wrap onto further grid rows. Only when even the
      # floors do not fit -- a genuinely narrow pane, or a table with
      # many columns -- does the table run past the pane's right edge,
      # where `#draw`'s body-pane scissor cuts it off.
      #
      # Chosen against the two alternatives on purpose. *Clipping
      # first* would silently drop text, which is the one thing a
      # read-only view exists not to do. *Horizontal scrolling* would be
      # the only horizontal scroll anywhere in the body pane, needing a
      # second offset that the plain path, the editor and the hit test
      # would all have to learn -- a bigger change than the table it
      # would serve, and one no other block type would use.
      private def append_table(lines : Array(StyledLine), table : Markdown::Node, indent : Int32) : Nil
        size = @settings.font_size
        rows = table.children.select { |row| Markdown.table_row?(row) }
        return if rows.empty?

        # `max` of the two, because GFM tolerates a ragged body row: a
        # row with more cells than the delimiter row declared keeps
        # them, and cmark hands them over. Alignment is still only
        # declared for the columns cmark counted, so the extras fall
        # back to `None` below.
        widest_row = rows.max_of { |row| row.children.count { |cell| Markdown.table_cell?(cell) } }
        columns = {Markdown.table_columns(table), widest_row}.max
        return if columns.zero?
        alignments = Markdown.table_alignments(table)

        # Cell contents laid out once, before any width is decided --
        # measuring a cell means measuring its spans, and its spans are
        # what get drawn, so this is the same "measure what you draw"
        # rule `StyledSpan#size` exists for. A header cell inherits
        # `MD_HEADING` the way a heading's plain words do; a `**bold**`
        # or `[[wikilink]]` run inside it still comes out of
        # `#inline_spans` with its own colour and its own `link`.
        cells = rows.map do |row|
          color = Markdown.table_header_row?(row) ? MD_HEADING : MD_TEXT
          row.children.select { |cell| Markdown.table_cell?(cell) }
            .map { |cell| inline_spans(cell, color, size) }
        end

        # Two widths per column, which is what stops a squeezed table
        # from spilling one column's text across the next one's rule.
        #
        #   `natural` -- the widest cell drawn on one line. What the
        #     column gets if the table fits.
        #   `minimum`  -- the widest thing `#wrap_rows` cannot break,
        #     i.e. the longest single word. A column narrower than this
        #     does not wrap, it *overflows*: the wrapper leaves an
        #     over-wide word alone rather than breaking mid-word (which
        #     is the right answer for a URL and the reason it does).
        #     In a paragraph that overflow runs into empty pane; in a
        #     table it runs into the neighbouring column, which is what
        #     the first recorded golden of this showed, with
        #     `[[Getting` sitting on top of the next cell's text.
        natural = Array.new(columns, 0)
        minimum = Array.new(columns, 0)
        cells.each do |row_cells|
          row_cells.each_with_index do |spans, k|
            next if k >= columns
            width = spans.sum { |span| span_width(span) }
            natural[k] = width if width > natural[k]
            word = widest_word(spans)
            minimum[k] = word if word > minimum[k]
          end
        end

        gutters = TABLE_GUTTER_PX * (columns - 1)
        avail = {@body_pane_width - indent - gutters, columns}.max
        total_natural = natural.sum
        total_minimum = minimum.sum
        widths =
          if total_natural <= avail || total_natural.zero?
            natural.map { |w| {w, 1}.max }
          elsif total_minimum <= avail
            # Every column keeps enough to wrap without overflowing, and
            # the space left over is shared out in proportion to how
            # much each column still *wants* -- so a table of one long
            # prose column and three short ones spends the slack on the
            # prose rather than padding the short ones evenly.
            slack = Array.new(columns) { |k| {natural[k] - minimum[k], 0}.max }
            surplus = avail - total_minimum
            slack_total = slack.sum
            Array.new(columns) do |k|
              share = slack_total.zero? ? 0 : (surplus.to_i64 * slack[k] // slack_total).to_i
              minimum[k] + share
            end
          else
            # Not even the unbreakable words fit: a very narrow pane, or
            # a table with more columns than it has room for. Scaled
            # down anyway, floored at `TABLE_MIN_COL_PX`, and whatever
            # still does not fit meets the body pane's scissor. This is
            # the one case where the table is knowingly cut off, and it
            # is the last of the three, not the first.
            minimum.map { |w| {(w.to_i64 * avail // {total_minimum, 1}.max).to_i, TABLE_MIN_COL_PX}.max }
          end

        col_x = Array.new(columns, 0)
        pen = 0
        columns.times do |k|
          col_x[k] = pen
          pen += widths[k] + TABLE_GUTTER_PX
        end
        table_width = pen - TABLE_GUTTER_PX

        # One column rule per internal boundary, repeated on every grid
        # row of the table, each `ROW_HEIGHT` tall -- so they tile into
        # continuous vertical lines from the header to the last row
        # without anything having to know how many rows there are.
        # ASCII has no vertical line that is not a `|` glyph with its
        # own leading and its own gaps; a 1px rectangle is the thing
        # itself.
        column_rules = (1...columns).map do |k|
          StyledSpan.new("", MD_TABLE_COLUMN, size,
            x: col_x[k] - TABLE_GUTTER_PX // 2,
            box: SpanBox.new(dy: 0, w: 1, h: ROW_HEIGHT))
        end

        rows.each_with_index do |row, r|
          row_cells = cells[r]
          wrapped = Array.new(columns) do |k|
            spans = row_cells[k]?
            spans ? wrap_rows(spans, widths[k]) : [] of Array(StyledSpan)
          end
          height = {wrapped.max_of(&.size), 1}.max
          header = Markdown.table_header_row?(row)

          height.times do |j|
            spans = [] of StyledSpan
            spans.concat(column_rules)
            columns.times do |k|
              cell_row = wrapped[k][j]?
              next if cell_row.nil? || cell_row.empty?
              # The alignment marker, honoured: `:---:` and `---:` are
              # in the AST (`Markdown::Alignment`, read off the table
              # node -- a cell carries no alignment of its own) and a
              # proportional font means they can only be honoured by
              # arithmetic. Per *wrapped* row rather than per cell, so
              # a centred cell that wraps stays centred line by line.
              align = alignments[k]? || Markdown::Alignment::None
              used = cell_row.sum { |span| span_width(span) }
              spare = {widths[k] - used, 0}.max
              dx = case align
                   when .right?  then spare
                   when .center? then spare // 2
                   else               0
                   end
              # Only the first span of the cell is pinned; the rest flow
              # off it exactly as they do in a paragraph. That is what
              # keeps this one computation with the hit test -- a
              # wikilink in the middle of a cell is placed by
              # `#place_structured`'s ordinary pen advance, not by a
              # second copy of this arithmetic.
              head = cell_row.first
              spans << StyledSpan.new(head.text, head.color, head.size, head.link,
                x: col_x[k] + dx, box: head.box)
              spans.concat(cell_row[1..])
            end
            # The header separator, on the header's *last* grid row and
            # at the bottom of that row's band -- so it costs no row of
            # its own and lands between the header text and the first
            # body row wherever the header happened to wrap to.
            if header && j == height - 1
              spans << StyledSpan.new("", MD_TABLE_RULE, size,
                x: 0, box: SpanBox.new(dy: ROW_HEIGHT - 2, w: table_width, h: 1))
            end
            lines << StyledLine.new(spans, indent)
          end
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
      private def widest_word(spans : Array(StyledSpan)) : Int32
        widest = 0
        spans.each do |span|
          span.text.scan(/\S+/) do |match|
            width = measure_text(match[0], span.size)
            widest = width if width > widest
          end
        end
        widest
      end

      # The inline content of `node`, flattened into styled runs.
      # `color` is what unstyled text inherits, which is how a heading's
      # plain words come out heading-coloured while a `**strong**` run
      # inside it still stands out.
      private def inline_spans(node : Markdown::Node, color : Raylib::Color, size : Int32) : Array(StyledSpan)
        spans = [] of StyledSpan
        append_inline(spans, node, color, size)
        spans
      end

      private def append_inline(spans : Array(StyledSpan), node : Markdown::Node,
                                color : Raylib::Color, size : Int32) : Nil
        node.children.each do |child|
          case
          when child.type.text?
            append_text_with_links(spans, child.literal, color, size)
          when child.type.code?
            # Stripped for the same reason a fenced block is; see there.
            spans << StyledSpan.new(BodyDisplay.strip(child.literal), MD_CODE, size)
          when Markdown.strong?(child)
            append_inline(spans, child, MD_STRONG, size)
          when Markdown.emphasis?(child)
            append_inline(spans, child, MD_EMPHASIS, size)
          when child.type.link?, child.type.image?
            append_inline(spans, child, MD_LINK, size)
          when child.type.softbreak?, child.type.linebreak?
            # Both become a space. A hard break deserves a real line
            # break and doesn't get one in v1 -- honouring it means
            # splitting a span run mid-wrap, and it is the rarest of
            # markdown's constructs in a note body.
            spans << StyledSpan.new(" ", color, size)
          else
            # Strikethrough, HTML inline, footnote references, anything
            # cmark grows later: keep the text, lose the styling.
            append_inline(spans, child, color, size)
          end
        end
      end

      # One run of literal text, with any `[[...]]` in it split out and
      # coloured as a link (D7, ticket #1).
      #
      # cmark has never heard of a wikilink, so `[[Storage engine]]`
      # reaches this method as ordinary text inside whatever paragraph
      # or heading it was written in -- which is exactly why the split
      # happens here, on the literal, rather than anywhere earlier: the
      # structural rendering is cmark's, and this is one more inline
      # style laid over its output, not a change to how it parses.
      #
      # `MD_LINK`, the same colour a real markdown link gets, because it
      # is the same thing to the reader: text that names somewhere else.
      # The brackets stay visible (the editing view keeps them too, and
      # the view is drawn from the same source the editor edits) -- but
      # the *id* does not, in either view (ticket #42).
      #
      # `Ref#literal`, not a slice of `text` and not a re-rendering from
      # the parsed parts: it hands back the link character for character
      # as somebody typed it, whitespace and `|` included, minus only the
      # 34 characters nobody typed. `Burl::HtmlExport` leans on the same
      # method for the same reason.
      private def append_text_with_links(spans : Array(StyledSpan), text : String,
                                         color : Raylib::Color, size : Int32) : Nil
        refs = Burl::WikiLinks.extract(text)
        if refs.empty?
          spans << StyledSpan.new(text, color, size)
          return
        end
        at = 0
        refs.each do |ref|
          spans << StyledSpan.new(text[at...ref.start], color, size) if ref.start > at
          # The one place a span is given a `link` (ticket #17): this is
          # where `Burl::WikiLinks` -- the one scanner -- has already
          # said where the link starts and ends, so the span that gets
          # drawn blue and the span a click can follow are one span,
          # decided once. Ticket #42 adds the colour to that list: a
          # link pointing at nothing is drawn in `LINK_DANGLING`, from
          # the list `#refresh_dangling_links!` keeps, so this stays a
          # layout pass with no database in it.
          link_color = dangling_link?(ref) ? LINK_DANGLING : MD_LINK
          spans << StyledSpan.new(ref.literal(text), link_color, size, ref)
          at = ref.end_index
        end
        spans << StyledSpan.new(text[at..], color, size) if at < text.size
      end

      # A todo.txt body: one line per task, `Todotxt.parse` having
      # already dropped blank lines and stripped the structural prefixes.
      private def todotxt_lines(source : String) : Array(StyledLine)
        size = @settings.font_size
        lines = [] of StyledLine
        # Stripped on the way in (ticket #42). This view colours whole
        # space-separated tokens and a two-word `[[...]]` is not one, so
        # it has never coloured wikilinks -- a known cosmetic gap, and
        # not one this ticket closes. What it *does* close is the id
        # showing through: fixing it at the source is the whole of the
        # change here, because `Todotxt.parse` indexes into the text it
        # is given and nothing downstream needs an offset back into the
        # body.
        Todotxt.parse(BodyDisplay.strip(source)).each do |todo|
          spans = [] of StyledSpan
          # A completed task recedes *whole*: its priority and its tags
          # dim along with its text rather than staying bright inside a
          # greyed-out line. Looked at rather than reasoned about -- the
          # first recorded golden kept "@errands" bright blue on a done
          # line, and the finished task was the loudest thing in the
          # pane.
          done = todo.done
          spans << StyledSpan.new(done ? "[x] " : "[ ] ", done ? TODO_DONE : TODO_BOX, size)
          if priority = todo.priority
            spans << StyledSpan.new("(#{priority}) ", done ? TODO_DONE : TODO_PRIORITY, size)
          end
          rest = done ? TODO_DONE : TODO_TEXT
          # `TodoLine#text` keeps its +project/@context tokens in place
          # (see todotxt.cr) and the parsed arrays are an index into it,
          # so membership -- not a bare leading `+`/`@` -- is what makes
          # a token a tag here. That is what keeps "C++" and an email
          # address out of the highlighted set for free.
          todo.text.split(' ').each_with_index do |token, i|
            spans << StyledSpan.new(" ", rest, size) unless i.zero?
            color = if done
                      rest
                    elsif token.starts_with?('+') && todo.projects.includes?(token[1..])
                      TODO_PROJECT
                    elsif token.starts_with?('@') && todo.contexts.includes?(token[1..])
                      TODO_CONTEXT
                    else
                      rest
                    end
            spans << StyledSpan.new(token, color, size)
          end
          append_wrapped(lines, spans, 0)
        end
        lines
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
      # path's cursor math uses rather than a second approach -- the
      # column-count estimate `body_wrap_columns` holds is an average
      # glyph width, which is the right tool for a monostyled buffer and
      # the wrong one here, where one line can mix two font sizes.
      #
      # A single word wider than the pane is left to overflow rather than
      # broken mid-word: it runs off the right edge and is clipped by the
      # framebuffer. Breaking inside a word is a worse answer for a URL,
      # which is what that case actually is.
      private def wrapped_spans(spans : Array(StyledSpan), indent : Int32) : Array(StyledLine)
        wrap_rows(spans, @body_pane_width - indent).map { |row| StyledLine.new(row, indent) }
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
        max_width = {max_width, 1}.max
        lines = [] of Array(StyledSpan)
        current = [] of StyledSpan
        x = 0
        pending = false
        spans.each do |span|
          span.text.scan(/\s+|\S+/) do |match|
            token = match[0]
            if token[0].whitespace?
              pending = true unless current.empty?
              next
            end
            gap = pending ? measure_text(" ", span.size) : 0
            width = measure_text(token, span.size)
            if !current.empty? && x + gap + width > max_width
              lines << coalesce(current)
              current = [] of StyledSpan
              x = 0
              pending = false
            elsif pending
              # The separating space takes the *following* run's style,
              # `link` included -- which is what puts the space inside
              # `[[Getting started]]` back together with both of its
              # halves in `#coalesce` below. It also means the space
              # before a link belongs to the link, widening its click
              # target by one space; that is the same latitude the
              # colour has always had (this span has been drawn in
              # `MD_LINK` since D7 -- a space has no ink to show it) and
              # is worth strictly more than the alternative, which is
              # two blue runs measured separately and drawn a pixel
              # apart.
              current << StyledSpan.new(" ", span.color, span.size, span.link)
              x += gap
              pending = false
            end
            current << StyledSpan.new(token, span.color, span.size, span.link)
            x += width
          end
        end
        lines << coalesce(current) unless current.empty?
        lines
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
          if last && span.x.nil? && span.box.nil? && last.box.nil? &&
             last.color == span.color && last.size == span.size && last.link == span.link
            merged[-1] = StyledSpan.new(last.text + span.text, last.color, last.size, last.link,
              x: last.x, box: last.box)
          else
            merged << span
          end
        end
        merged
      end
    end
  end
end
