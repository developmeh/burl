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

      # Indent, in pixels, for a code block's or block quote's contents.
      STRUCT_INDENT_PX = 16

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
      record StyledSpan, text : String, color : Raylib::Color, size : Int32,
        link : Burl::WikiLinks::Ref? = nil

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
          draw_text(span.text, placed.x, placed.y, span.size, span.color)
          # Recorded at the moment it is drawn, from the same rectangle
          # the glyphs went into -- `DrawnAttachment`'s contract
          # (app_attachments.cr), for the same reason: the manifest
          # reports this as render-harness ground truth, and a link
          # burl claims to have drawn somewhere it did not is the one
          # thing a golden cannot say out loud.
          next unless ref = span.link
          @drawn_body_links << DrawnLink.new(
            target: ref.target, x: placed.x, y: placed.y,
            w: measure_text(span.text, span.size), h: ROW_HEIGHT)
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
          x = @body_pane_x + line.indent
          line.spans.each do |span|
            placed << PlacedSpan.new(span, x, y)
            x += measure_text(span.text, span.size)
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
          w = measure_text(placed.span.text, placed.span.size)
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
        when node.type.block_quote?
          node.children.each { |child| append_block(lines, child, indent + STRUCT_INDENT_PX) }
        when node.type.thematic_break?
          lines << StyledLine.new([StyledSpan.new("- - - - -", MD_MARKER, size)], indent)
        else
          # Paragraphs, and everything cmark-gfm can hand back that this
          # has no dedicated treatment for (tables, HTML blocks,
          # footnote definitions): drawn as their inline content, which
          # degrades to readable text rather than to nothing.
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
        max_width = {@body_pane_width - indent, 1}.max
        lines = [] of StyledLine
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
              lines << StyledLine.new(coalesce(current), indent)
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
        lines << StyledLine.new(coalesce(current), indent) unless current.empty?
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
          if last && last.color == span.color && last.size == span.size && last.link == span.link
            merged[-1] = StyledSpan.new(last.text + span.text, last.color, last.size, last.link)
          else
            merged << span
          end
        end
        merged
      end
    end
  end
end
