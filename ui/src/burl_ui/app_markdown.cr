require "raylib-widgets/syntax_highlighter"
require "./app"
require "./app_structured_view"
require "./body_display"
require "./markdown"
require "./source_align"
require "burl-md/table_source"

module Burl
  module UI
    # The markdown producer: everything that turns a markdown body into
    # the `Array(StyledLine)` `app_structured_view.cr` lays out, draws
    # and hit-tests. Blocks, lists, tables, fenced code, inline styling,
    # and the palette all three of those are coloured from.
    #
    # Its own file since ticket #92, on the pattern `app_rich_text.cr`
    # set: a producer beside its raylib-free parser (`markdown.cr` here,
    # `rich_text.cr` there), reopening `App` the way
    # `app_context_menu.cr` and `app_file_menu.cr` do. Nothing moved
    # between types in that split, and nothing here is reachable except
    # through `#markdown_lines`.
    #
    # The line between this file and the engine is the one worth
    # keeping: **this file knows what markdown is, and nothing about
    # where a pixel ends up.** It measures (`#measure_text`, through
    # `#span_width` and `#widest_word`) because column widths cannot be
    # decided without measuring, but it never places and never draws.
    # `#append_table`'s `x` offsets are relative to the line, and the
    # engine is what turns them into screen coordinates.
    class App
      # --- read-only structural rendering (Item 3b) -------------------
      #
      # **The palette this file draws in lives in `palette.cr`, not
      # here** (ticket #163). It used to: seven `MD_*` constants sat at
      # this spot, `app_body.cr`'s `TOKEN_COLORS` aliased them and added
      # three code-token colours of its own, and between the two of them
      # nothing said whether `MD_MARKER` and `:keyword` both being
      # `DARKBLUE` was a relationship or an accident. `Palette` answers
      # that -- one name per role across all three views, two names with
      # one value where two roles merely collided -- and the reasoning
      # that used to be here is there now, next to the constants it is
      # about.
      #
      # What is still worth saying *here*, because it is about this
      # file's producer rather than about the colours:
      #
      # **Four font faces since ticket #96, so "bold" and "italic" are
      # each a weight and a colour.** From #64 until #96 this paragraph
      # said two faces and *"italic is still only a colour"*: there was
      # no oblique atlas, and raylib offers no synthetic slanting, so
      # `*emphasis*` was `Palette.emphasis` and nothing else.
      #
      # The slanting half is still true, and is exactly why this needed
      # a face rather than a transform -- `Fonts` loads faces, it does
      # not shear them. `load_oblique` and `load_bold_oblique` are what
      # arrived, out of the same `dejavu_fonts` store path the other two
      # already came from.
      #
      # Both colours stay alongside their faces: at `MIN_FONT_SIZE` on a
      # 2x-reduced atlas the weight is a stem a pixel wider and the
      # slant a couple of pixels of shear -- real, but not much, and
      # neither colour was the complaint.
      #
      # Body text keeps the plain path's own grey deliberately: a
      # markdown note that is one paragraph of prose should render
      # identically whether it went through here or through the raw
      # path, so the *only* visible difference is real structure.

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

      # The deepest heading level drawn in the bold face; deeper ones are
      # regular weight in `Palette.heading`. Two, by Paul's ruling of
      # 2026-09-24 -- see `#append_block`'s heading arm for why it was
      # every level before. The same two levels `HEADING_BUMP` enlarges,
      # which is a coincidence of the ruling rather than a derivation.
      BOLD_HEADING_MAX_LEVEL = 2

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

      # The whole of a markdown body, laid out. A blank line between
      # top-level blocks, matching how the source itself reads and
      # keeping the line count roughly comparable to the raw view, so
      # toggling between the two doesn't jump the scroll position around.
      # The body `#markdown_lines` is laying out, for `#attach_source`
      # (#476). Set at the top of every pass, like the counters beside it.
      @md_source = ""
      # The same body as a `SourceAlign::Source`, built once per pass so
      # every `#attach_source` of it reads characters in constant time
      # (#574).
      @md_align_source = SourceAlign::Source.new("")
      # And the source ranges of its inline markup -- every emphasis, strong,
      # strikethrough, link, image and code span, markers included -- which
      # a reading-view copy widens over whole so the paste is valid
      # markdown (#476, Paul's answer: whole tokens).
      @md_markup = [] of {Int32, Int32}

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
        # #213's two counters and the source they are counted against,
        # armed for exactly this pass. `#append_block` recurses -- a
        # table inside a list item or a block quote is a table on screen
        # -- so nothing here is a loop that could carry an index, and
        # `#append_table` advances them as it reaches each table. The
        # order that produces is depth-first document order, which is
        # `Markdown.tables`' order, which is what makes a cell's ordinal
        # mean the same thing to the renderer and to the click.
        #
        # `split('\n')` rather than `#lines`, because the coordinate
        # system is `TextEditor`'s: its rows are exactly this split, and
        # `#lines` would chomp differently at the end of the body.
        @md_table_index = 0
        @md_table_cell_ordinal = 0
        @md_source_lines = source.split('\n')
        # #476: what `#attach_source` aligns drawn text against.
        @md_source = source
        @md_align_source = SourceAlign::Source.new(source)
        @md_markup = markup_ranges(document, @md_align_source)
        # #522's ordinals, armed here for the two counters' reason and
        # then *not* counted: `#append_list` looks a box's number up by
        # its source line rather than incrementing as it walks, so the
        # number a click carries is `MarkdownTasks.scan`'s position by
        # identity and not by two walks agreeing. `.ordinals` argues
        # that at length, including why the todo.txt view is allowed the
        # agreement this one is not.
        #
        # A second cmark parse of the same body, and it is affordable
        # for the reason `@md_source_lines` is split here rather than
        # read per row: this method runs once per `@body_structured_memo`
        # miss, not once per frame.
        @md_task_ordinals = MarkdownTasks.ordinals(source, MAX_TODO_TOGGLES)
        # #262's indent, armed the same way and for the same reason.
        # Every `#append_block` below rewrites it, so this only matters
        # for a document with no blocks at all -- but leaving one pass's
        # value visible to the next is exactly the shape of bug the two
        # counters above are armed here to avoid.
        forget_card_margin!
        forget_embed_ticks!
        # Slice 6's numbers, plan 308's questions and plan 1009's boards,
        # before any block is drawn (`#arm_markers!`, app_question.cr).
        arm_markers!(document, source)
        @md_indent = 0
        Markdown.blocks(document).each_with_index do |block, i|
          # Plan 1009 (app_board.cr): a board waiting under its heading is
          # drawn before the block holding its first card, and a list that
          # held only cards draws nothing, since its cards are on the board.
          block = board_walk!(lines, block) || next
          # ...unless an embed card just left its margin row here (plan note
          # 188, app_embed.cr): that row already separates the two blocks.
          lines << StyledLine.new([] of StyledSpan, 0) unless i.zero? || @md_card_margin_at == lines.size
          append_block(lines, block, 0)
        end
        append_sources_foot(lines)
        lines
      end

      # True while `#embedded_block_lines` lays another note's line out
      # inside this pass (plan note 188). Read by `#attach_source`, by the
      # image and attachment arms (which would resolve against *this*
      # note's attachments), by `#append_list` (this note's task ordinals
      # and hide-done filter), and by `#append_paragraph_with_embeds`,
      # whose check of it is the whole of depth one.
      @md_embedding = false

      # `node`, one line of ANOTHER note parsed alone, laid out at `base`
      # inside this pass for an embed card (plan note 188, app_embed.cr).
      #
      # The pass's per-pass state is swapped to that line for the length
      # of it and put back: its source, so anything reading `@md_source`
      # reads offsets against the text they came from (the first cut of the
      # depth fix read the host's, which stopped a cycle by accident and
      # hid the missing guard from its own mutation); and its indent, which
      # the line's block rewrites; and #574's `@md_align_source`, the
      # same source as a table, or a card's offsets would read the host's.
      # the line's block rewrites. Here rather than in app_embed.cr because
      # this file owns that state (`checks.burl-seams`).
      private def embedded_block_lines(text : String, node : Markdown::Node, base : Int32) : Array(StyledLine)
        saved = {@md_embedding, @md_indent, @md_source, @md_source_lines, @md_align_source}
        @md_embedding = true
        @md_source = text
        @md_align_source = SourceAlign::Source.new(text)
        @md_source_lines = text.split('\n')
        lines = [] of StyledLine
        begin
          append_block(lines, node, base)
        ensure
          @md_embedding, @md_indent, @md_source, @md_source_lines, @md_align_source = saved
        end
        lines
      end

      # One markdown block, appended to `lines` at `indent` pixels in.
      # Recursive, because lists and block quotes contain blocks.
      private def append_block(lines : Array(StyledLine), node : Markdown::Node, indent : Int32) : Nil
        size = @settings.font_size
        # #262: this is the one method that knows an indent, and
        # `#append_image` -- several frames of inline recursion below
        # every `#inline_spans` call in the `case` -- is the one that
        # needs it. Written here, once, before the dispatch: every arm
        # that produces inline content does so without re-entering this
        # method, and the two arms that *do* re-enter it (a list item's
        # blocks, a block quote's) set the field again on the way in
        # with the deeper indent they are passing. See
        # `App#image_max_width` for why a field rather than a parameter.
        @md_indent = indent
        case
        when Markdown.heading?(node)
          level = Markdown.heading_level(node) || 1
          heading_size = {size + (HEADING_BUMP[level]? || 0), ROW_HEIGHT, Fonts::BASE_FONT_SIZE}.min
          # **Bold for h1 and h2, regular weight from h3 down** (Paul,
          # 2026-09-24, choosing from rendered alternatives on note 83
          # entry 7b: "I just don't like the default ... bolding").
          #
          # This used to be bold at every level, which was ticket #64's
          # fix: `###` and deeper drew at exactly body-text size,
          # leaving `Palette.heading`'s colour against the body's as the
          # only difference, and the reporter said the view "is not
          # showing its weight". The ruling narrows that fix rather than
          # undoing it: the two levels that carry a document's structure
          # keep the weight, and below them the heading colour is the
          # signal again, which is the trade #64 was about.
          #
          # `HEADING_BUMP` deliberately still has no h3-h6 entry. The
          # ticket offered that as direction 1 and called it a stopgap,
          # correctly: `heading_size` is capped at
          # `Fonts::BASE_FONT_SIZE`, so at the top of the settings range
          # a bump for h3 would round to nothing, and `ROW_HEIGHT` caps
          # it again before a heading could overlap the row below. Size
          # was never able to carry this signal. An h1 is still a point
          # or two larger than an h2 where there is room for it, which
          # is now a refinement on top of the weight rather than the
          # whole of the distinction.
          face = level <= BOLD_HEADING_MAX_LEVEL ? Fonts::Face::Bold : Fonts::Face::Regular
          # Plan 308: a question's heading hides its marker (app_question.cr).
          append_heading(lines, node, heading_size, face, indent)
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
          # place in the app an id is still on screen. Only the 34
          # characters nobody typed go.
          #
          # **A link in here is a link** (#583; Paul, 2026-09-26: "a
          # [[link]] inside code IS a link"). This comment used to say it
          # was not coloured or clickable and never would be. Each line's
          # links are laid over its highlighting by `#link_code_runs`
          # (app_code_block.cr), on the raw line the id was hidden from.
          #
          # Syntax highlighted since ticket #85, and the highlighting is
          # careful to be *within* a line rather than across one: each
          # source line still becomes exactly one `StyledLine`, appended
          # straight to `lines` and never through `#append_wrapped`, so
          # nothing here can introduce a wrap. All that changed is how
          # many spans that one line is made of.
          #
          # **`Markdown.code_language(node)` is what picks the rules**,
          # since ticket #160. This comment used to say the opposite at
          # length -- that the tag was parsed, available and deliberately
          # unread, because there was one tokenizer rather than a
          # per-language set. That was true and it is the behaviour a
          # fence with no tag, or a tag nothing recognises, still gets:
          # `SyntaxHighlighter.language` answers `SHARED` for both, which
          # is exactly the rules this branch used to apply to everything.
          # What changed is that ```` ```sql ```` now gets SQL's `--`
          # comments and its shouted keywords instead of rules that read
          # `--` as prose and `#` as a comment.
          #
          # The tag is resolved **once per block**, not once per line:
          # every line of a fence is in the same language by definition,
          # and `#language` normalises a string on every call.
          #
          # **The tokenising moved out of `#code_spans` and into this
          # loop** (ticket #165), which is the same move `BodyTokens
          # .for_lines` made on the editing side and for the same
          # reason: a `/* */` or a `"""` runs between lines, so the
          # delimiter left open by one line has to reach the next one,
          # and this loop is the only thing here that sees a block as a
          # block. `#code_spans` below now colours the tokens it is
          # handed instead of finding them.
          #
          # **A header row above the code names its language, and the
          # block lies on a band** (Open line 348; Paul, 2026-09-26, "l6
          # everywhere for code blocks" and "the blue offset", frames L10
          # and L10b on note 254). The header goes in before `first_line`,
          # so the source alignment below never sees it: the row is
          # chrome, drawn from no character of the body. Neither inside a
          # card (`@md_embedding`): a card is already a band with a header
          # row, and that header is where a card names its language (L11).
          header = lines.size
          lines << code_header_line(Markdown.code_language(node), indent) unless @md_embedding
          language = RaylibWidgets::SyntaxHighlighter.language(Markdown.code_language(node))
          open = nil.as(RaylibWidgets::SyntaxHighlighter::Delimiter?)
          first_line = lines.size
          raw = node.literal.chomp('\n').split('\n')
          BodyDisplay.strip(node.literal).chomp('\n').split('\n').each_with_index do |code, i|
            result = RaylibWidgets::SyntaxHighlighter.tokenize_code(code, language, open)
            open = result.open
            spans = link_code_runs(code_spans(code, size, result.tokens), raw[i]? || code)
            lines << StyledLine.new(spans, indent + STRUCT_INDENT_PX)
          end
          attach_code_block_source(lines, first_line, node)
          band_code_block(lines, header, indent) unless @md_embedding
        when Markdown.table?(node)
          append_table(lines, node, indent)
        when node.type.block_quote?
          node.children.each { |child| append_block(lines, child, indent + STRUCT_INDENT_PX) }
        when node.type.thematic_break?
          lines << StyledLine.new([StyledSpan.new("- - - - -", Palette.marker, size)], indent)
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
          #
          # A paragraph holding an embed alone on one of its lines draws it
          # as a card between its prose runs (plan note 188, app_embed.cr).
          unless Markdown.paragraph?(node) && append_paragraph_with_embeds(lines, node, indent)
            append_wrapped(lines, inline_spans(node, Palette.text, size), indent)
          end
        end
        # A remarked line's card goes after the block holding it
        # (app_reading_remarks.cr). A list or a block quote reaches here
        # after its children, which have placed their own cards.
        reading_remarks_after_block(lines)
      end

      # One line of a fenced code block, split into coloured runs
      # (ticket #85).
      #
      # `Palette.code` is the base: everything `tokenize_code` does *not*
      # cover keeps the exact colour the whole line used to be drawn in.
      # That is what makes this change invisible where it has nothing to
      # say -- a block of `foo.bar(baz)` produces no tokens, takes the
      # early return, and renders the identical single span it always
      # did, so the goldens that move are only the ones with something
      # in them to colour.
      #
      # The kind-to-colour lookup is `Palette.token_colors`, the same
      # map the editing view reads, rather than a second table beside
      # `Palette.code`: the whole complaint behind this ticket was the two
      # views disagreeing about a fenced block, and a copied palette is
      # how they would start disagreeing again. It lived in
      # `app_body.cr` as `TOKEN_COLORS` until #164 moved it next to the
      # roles it is built from -- see that file's note, which still
      # carries the reasoning, from the other end. `|| Palette.code`
      # rather than `|| Palette.token_colors[:plain]` for a kind that
      # map has not heard of, so an unmapped token degrades to the
      # surrounding code colour instead of to body-text grey.
      #
      # **`tokens` used to be a `language`, and this method used to do
      # its own tokenising** (ticket #165). The note here argued that
      # the profile had to be passed in rather than looked up, because
      # this method is per line and a tag is per block — and the same
      # argument, followed one step further, is why the tokens are now
      # passed in too. A block comment is per *block* as well: the
      # scanner has to be told what the line above left open, and only
      # the caller walking the block knows. What is left here is the
      # part that was always per line, which is turning column ranges
      # into coloured spans.
      private def code_spans(code : String, size : Int32,
                             tokens : Array(RaylibWidgets::SyntaxHighlighter::Token)) : Array(StyledSpan)
        return [StyledSpan.new(code, Palette.code, size)] if tokens.empty?
        spans = [] of StyledSpan
        at = 0
        tokens.each do |token|
          spans << StyledSpan.new(code[at...token.start_col], Palette.code, size) if token.start_col > at
          spans << StyledSpan.new(code[token.start_col...token.end_col],
            Palette.token_colors[token.kind]? || Palette.code, size)
          at = token.end_col
        end
        spans << StyledSpan.new(code[at..], Palette.code, size) if at < code.size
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
          # Plan 308: a question's option draws itself (app_question.cr).
          found = item.tasklist_item? ? question_item_at(item.tasklist_item_line) : nil
          next append_question_option(lines, item, found, indent) if found
          # #296's filter, the markdown half. `Task#done` dispatches to
          # `MarkdownTasks::Item#checked` for a GFM item and to
          # `TodoLine#done` for a todo.txt line, which is what lets one
          # toggle in the CONTEXT column serve both grammars; this is
          # that same predicate read where the drawing happens, because
          # this producer walks cmark's tree and has no line numbers to
          # match a `Burl::Task` against.
          #
          # **After `number += 1`, deliberately.** An ordered list keeps
          # the numbers the source gives it, so hiding `2.` leaves `1.`
          # and `3.` rather than renumbering the survivors -- the same
          # decision `#todotxt_lines` makes about its toggle index, and
          # for a weaker version of the same reason: a number that moved
          # when a filter was applied would be the view disagreeing with
          # the file about what the file says.
          #
          # A checked item takes its whole subtree with it, nested lists
          # included. That is the honest reading of an indented list
          # under a finished item -- it is part of that item -- and it
          # is also the only one available here, since the sub-list is a
          # child of the node being skipped.
          # An embedded done task stays visible under the host's Hide done
          # (Paul, 2026-09-26); the filter is the host's (plan note 188).
          #
          # Ctrl+F shows one anyway while a match in it is current, and all
          # of them while it is counting (plan 410 slice 2, F8). Both
          # predicates are `app_note_find.cr`'s.
          next unless note_find_draws_md?(item)
          content_indent = indent + measure_text(marker, size)
          first_line = lines.size
          # #309: an **adopted** checkbox item does not draw the `x` and
          # the dates its own line carries.
          #
          # The whole of the reasoning is `Burl::MarkdownDisplay`'s, and
          # the two halves that are *this* file's are here. First, the
          # question is asked of the body line rather than of cmark's
          # item text -- `Node#tasklist_item_line` exists for that and
          # argues it -- so "has burl written this line" has exactly one
          # answer in this codebase and not a second one read off the
          # screen. Second, the suppression edits the snapshot before
          # the walk, so the characters are gone before `#append_wrapped`
          # measures anything and a task that wraps breaks where it
          # looks like it should; `Markdown.without_run` argues that
          # against the two other places it could have gone.
          #
          # Every step of it refuses rather than guesses -- no sentinel,
          # no creation date, nothing to hide, or a literal that does
          # not hold the characters the line does -- and each refusal
          # draws the item exactly as it was written. That is the
          # `source == item.raw` rule `#flush_markdown_tasks!` states
          # next door, on the read side: the one thing worse than
          # drawing a date is hiding the wrong characters.
          #
          # Nothing here writes. The buffer keeps the `x` and both
          # dates, the file keeps them, the editing view draws them, and
          # `markdown-adopted-item-drawn` asserts `body_text` to say so
          # -- ADR-0031 rule 4's boundary, which a rendering change must
          # not cross.
          children = item.children
          # `> 0` rather than trusting the flag: `tasklist_item_line` is
          # 1-based with 0 as its zero value, and Crystal reads
          # `array[-1]?` as the *last* element -- so an unset line would
          # silently address the bottom of the note instead of missing.
          #
          # **Inside a card too** (plan note 188, "keep the line's look"):
          # a task ticked through an embed is adopted, and its card must
          # read `[x] write the ADR` as the source note does, not show the
          # dates. `#embedded_block_lines` swaps `@md_source_lines` to the
          # embedded line, so line 1 here is that line.
          if item.tasklist_item? && item.tasklist_item_line > 0 &&
             (raw = @md_source_lines[item.tasklist_item_line - 1]?) &&
             (hidden = Burl::MarkdownDisplay.hidden(raw)) &&
             (shown = Markdown.without_run(item, hidden.at, hidden.run))
            children = shown
          end
          children.each do |child|
            if Markdown.list?(child)
              append_list(lines, child, content_indent)
            else
              append_block(lines, child, content_indent)
            end
          end
          # The marker goes on the item's first line, pulled back to the
          # item's own indent. An item that laid out to nothing at all
          # (an empty `-`) still gets a line, so the list keeps its shape.
          #
          # ## #522: and for a checkbox it is the clickable thing
          #
          # The `action` is a *name* the click resolves in
          # `#build_actions`, which is what keeps a mouse press and a
          # scripted `todo-toggle:2` one code path -- `#todo_spans` says
          # the same sentence about the todo.txt view's box, and this is
          # the second producer to say it.
          #
          # **The hit target is this rectangle by identity**, and it is
          # #176's rule reached by a different road rather than #176's
          # assertion inherited. That ticket's rectangle is a todotxt
          # span; nothing it asserts runs over this draw. What carries
          # is the mechanism: `#place_structured` walks these spans and
          # `#structured_hit_at` walks the same output, so the pixels
          # the marker went to *are* the pixels a click is tested
          # against, at any font size, with no second arithmetic to
          # drift. The trailing space after `]` belongs to this run and
          # widens the target by one space's width, exactly as it does
          # there, because `marker` is the whole `"[ ] "`.
          #
          # Only the box carries it, so a click on the item's sentence
          # still reaches whatever is under it -- a `[[wikilink]]` in a
          # task line still follows, which the todo.txt view has always
          # done and which this ticket's acceptance criteria ask for by
          # name.
          #
          # Nil for every non-task marker (`- `, `1. `), and nil for a
          # task with no ordinal: past `MAX_TODO_TOGGLES` there is no
          # registered name to put on, so the box is drawn and is simply
          # not interactive. `#todotxt_lines` states that limitation for
          # its own view and this is the same one, arrived at through
          # `.ordinals` rather than through a comparison here.
          toggle = if !@md_embedding && item.tasklist_item? && (line = item.tasklist_item_line) > 0
                     @md_task_ordinals[line - 1]?
                   end
          # Inside a card an OPEN box carries the card's tick instead
          # (`@md_embed_tick`, plan note 188): an ordinal here would count
          # the source note's tasks against the host's table. A done box
          # carries nothing -- ticking through an embed completes, and
          # unticking is not ruled.
          action = if toggle
                     App.todo_toggle_action(toggle)
                   elsif @md_embedding && item.tasklist_item? && !item.tasklist_item_checked?
                     @md_embed_tick
                   end
          marker_span = StyledSpan.new(marker, Palette.marker, size, action: action)
          if head = lines[first_line]?
            lines[first_line] = StyledLine.new([marker_span] + head.spans, indent)
          else
            lines << StyledLine.new([marker_span], indent)
          end
          note_find_record_hidden(true, item.tasklist_item_line, lines, first_line) if md_done_hidden?(item)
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
      #
      # Cyclomatic complexity 57 against the tree's limit of 30 (#304),
      # and the highest in the project. Unlike the other three
      # exemptions this one is not a dispatch table: it is column
      # measurement, three width strategies, and the wrap/overflow
      # decision above, all of which read the *same* `natural` and
      # `minimum` arrays. Splitting it would mean passing those two plus
      # `columns`, `avail` and `indent` across a seam, and the seam is
      # the thing that has to stay in agreement -- so the exemption is
      # here rather than a refactor being pretended at.
      # ameba:disable Metrics/CyclomaticComplexity
      private def append_table(lines : Array(StyledLine), table : Markdown::Node, indent : Int32) : Nil
        size = @settings.font_size
        rows = table.children.select { |row| Markdown.table_row?(row) }
        return if rows.empty?

        # `max` of the delimiter row's declaration and the widest body
        # row, because GFM tolerates a ragged body row. That `max` moved
        # to `Markdown.table_grid_columns` for #213 and is move-only:
        # the click that focuses a cell has to count columns the same
        # way this does, and two copies of one `max` is exactly the kind
        # of agreement that stops being one. Alignment is still only
        # declared for the columns cmark counted, so the extras fall
        # back to `None` below.
        columns = Markdown.table_grid_columns(table)
        return if columns.zero?
        alignments = Markdown.table_alignments(table)

        # --- #213: which table is this, and which of its cells are
        # editable -------------------------------------------------------
        #
        # The counters are advanced *here*, before any early return
        # below could skip them -- there is none after this point, and
        # there must not be one: a table that laid no lines out but did
        # not consume its ordinals would renumber every cell after it.
        table_index = @md_table_index
        base_ordinal = @md_table_cell_ordinal
        @md_table_index = table_index + 1
        @md_table_cell_ordinal = base_ordinal + rows.size * columns

        # Plan 1009, TABLE-VIEW (app_table_view.cr): a top-level table gets
        # the muted line over it and the sort controls in its header, and
        # draws its rows sorted and filtered. Only the drawing order moves:
        # every cell keeps its source row's ordinal, so a click on a sorted
        # row still edits the line it came from.
        pass = table_view_pass(table, table_index, indent, base_ordinal)

        # The focused cell, expressed in this table's own coordinates,
        # or nil when the caret is in some other table or in none.
        focus_row = nil.as(Int32?)
        focus_col = nil.as(Int32?)
        if focus = @table_cell
          local = focus - base_ordinal
          if local >= 0 && local < rows.size * columns
            focus_row = local // columns
            focus_col = local % columns
          end
        end

        # How many cells each row has **as source**, which is not how
        # many it has on screen: cmark pads a short body row out to the
        # declared column count, so `| 1 |` under a three-column header
        # renders three cells and can only be written back into one.
        # Read off the line the row was parsed from
        # (`Node#table_row_line`, #213) rather than out of the tree,
        # because the tree is where the padding is.
        source_cells = table_source_cell_counts(rows)

        # Cell contents laid out once, before any width is decided --
        # measuring a cell means measuring its spans, and its spans are
        # what get drawn, so this is the same "measure what you draw"
        # rule `StyledSpan#size` exists for. A header cell inherits
        # `Palette.heading` the way a heading's plain words do; a
        # `**bold**` or `[[wikilink]]` run inside it still comes out of
        # `#inline_spans` with its own colour and its own `link`.
        cells = rows.map do |row|
          # The header row is bold as well as `Palette.heading`-coloured
          # now that there is a face for it (ticket #64) -- the same
          # treatment a heading gets, for the same reason, and it is
          # what makes the header separator a confirmation of where the
          # head ends rather than the only sign of it. Measured with the
          # bold face too, since `#span_width` reads `span.bold`: a
          # header cell widening its column is the correct answer, and
          # getting it wrong would be the column-width version of the
          # measure-what-you-draw rule this method is built on.
          header = Markdown.table_header_row?(row)
          color = header ? Palette.heading : Palette.text
          row.children.select { |cell| Markdown.table_cell?(cell) }
            .map { |cell| inline_spans(cell, color, size, face: header ? Fonts::Face::Bold : Fonts::Face::Regular) }
        end

        # #213: the focused cell shows its **source**, and it is
        # substituted here -- before the widths are measured -- so that
        # the column is measured against the string that is going to be
        # drawn in it. `**bold**` is nine characters and draws as one
        # bold word; a column measured against the word and drawn with
        # the markup is the measure-what-you-draw rule broken in the one
        # place a caret is standing.
        #
        # Plain `Palette.text` and never the header's bold, even in the
        # header row: what is on screen is markdown source now, and
        # drawing source in the face its render would have had is the
        # kind of half-state that reads as a bug.
        if (fr = focus_row) && (fc = focus_col)
          raw = @table_cell_editor.try(&.text) || ""
          row_cells = cells[fr].dup
          # A padded column has no entry to replace. It cannot be
          # focused (`#table_cell_source` refuses one), so this only
          # ever runs for a column the source really has -- the grow is
          # here so that a disagreement would draw a cell in the wrong
          # place rather than raise on somebody's note.
          while row_cells.size <= fc
            row_cells << ([] of StyledSpan)
          end
          row_cells[fc] = [StyledSpan.new(raw, Palette.text, size)]
          cells[fr] = row_cells
        end

        # Two widths per column, which is what stops a squeezed table
        # from spilling one column's text across the next one's rule.
        #
        #   `natural` -- the widest cell drawn on one line. What the
        #     column gets if the table fits.
        #   `minimum`  -- the widest thing `#wrap_rows` cannot break,
        #     i.e. the longest single word. A column narrower than this
        #     does not wrap, it *overflows*: the wrapper leaves an
        #     over-wide word alone rather than breaking mid-word. (An
        #     over-wide *link* is the exception since note 200: it
        #     breaks at its punctuation -- see `#widest_word` for why
        #     this is still its whole width.)
        #     In a paragraph that overflow runs into empty pane; in a
        #     table it runs into the neighbouring column, which is what
        #     the first recorded golden of this showed, with
        #     `[[Getting` sitting on top of the next cell's text.
        natural = Array.new(columns, 0)
        minimum = Array.new(columns, 0)
        cells.each_with_index do |row, r|
          # The header keeps room for its sort controls at each cell's
          # right edge (frame T1c), so a name never runs under them.
          row.each_with_index do |spans, k|
            next if k >= columns
            # The wrapper's own measure of the cell on one row, ceiled:
            # summing `#span_width` rounded each run and could fall below
            # where the last glyph is drawn, and `#wrap_rows` then broke
            # the widest cell's last word into a column sized for it.
            width = wrap_rows_widest(spans, Int32::MAX)[1].ceil.to_i + (r.zero? ? pass.room : 0)
            natural[k] = width if width > natural[k]
            word = widest_word(spans) + (r.zero? ? pass.room : 0)
            minimum[k] = word if word > minimum[k]
          end
        end

        gutters = TABLE_GUTTER_PX * (columns - 1)
        # `#body_text_width`, not `@body_pane_width`: text starts after the
        # body gutter (#338, and every markdown note since plan 185 S2a), so
        # a table budgeted on the whole pane ran past its right edge by the
        # gutter (`markdown-table-wikilink`: rows ending at 159px of 144).
        avail = {body_text_width - indent - gutters, columns}.max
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
        # In that last case a column can be narrower than its name and its
        # `^ v` side by side, and the name was drawn under them. So the
        # pair goes on a line of its own under the header, and the name
        # wraps and aligns across the whole column (Paul, 2026-11-18,
        # review 1463: "on a line under the name, so the header is two
        # lines tall in a narrow pane only"). Every other table keeps
        # its one-line header.
        stacked = pass.room > 0 && total_natural > avail && total_minimum > avail

        # #213: the focused table's columns stop moving for the duration
        # of the edit.
        #
        # Everything above measures a column from its content, so
        # without this every keystroke re-lays the whole table and the
        # text under the caret slides sideways as it is typed -- and not
        # by a little: one character added to the widest cell of a
        # column that is squeezed redistributes the surplus across
        # *every* column. Frozen at the first layout after focus, which
        # is a layout the person has seen (the cell is already showing
        # its source by then), rather than at the render before it.
        #
        # Re-measured if the pane width or the font size changes, since
        # both feed `avail` -- widths that no longer add up to the pane
        # would let a table run off the edge for the rest of an edit.
        if focus_row
          frozen = @table_cell_widths
          if frozen && frozen.size == columns &&
             @table_cell_widths_pane == body_text_width && @table_cell_widths_size == size
            widths = frozen
            stacked = @table_cell_stacked
          else
            @table_cell_widths = widths
            @table_cell_widths_pane = body_text_width
            @table_cell_widths_size = size
            @table_cell_stacked = stacked
          end
        end
        header_room = stacked ? 0 : pass.room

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
          StyledSpan.new("", md_table_column_color, size,
            x: col_x[k] - TABLE_GUTTER_PX // 2,
            box: SpanBox.new(dy: 0, w: 1, h: ROW_HEIGHT))
        end

        # The header separator, built once rather than at the one place
        # it is emitted, because since #262 there are two: a header row
        # whose tallest cell holds a thumbnail ends several grid rows
        # below where its glyphs are, and the rule has to land under the
        # *last* of them or it would be drawn through the picture.
        header_rule = StyledSpan.new("", md_table_rule_color, size,
          x: 0, box: SpanBox.new(dy: ROW_HEIGHT - 2, w: table_width, h: 1))

        append_table_strip(lines, pass, rows, table_index, table_width, size, indent)

        pass.drawn.map { |r| {rows[r], r} }.each do |(row, r)|
          row_cells = cells[r]
          # #213: the focused cell wraps by character offset rather than
          # through `#wrap_rows`, because the caret has to be placed at
          # a *character* and `#wrap_rows` hands back spans it has
          # already coalesced and re-spaced. Same greedy rule, same
          # `#measure_text`, one extra fact kept: which characters ended
          # up on which grid row. See `#wrap_source_rows`.
          caret_rows = nil.as(Array({Int32, Int32})?)
          caret_text = ""
          if focus_row == r && (fc = focus_col)
            caret_text = @table_cell_editor.try(&.text) || ""
            caret_rows = wrap_source_rows(caret_text, widths[fc], size)
          end
          wrapped = Array.new(columns) do |k|
            if focus_row == r && focus_col == k && (ranges = caret_rows)
              ranges.map { |(a, b)| [StyledSpan.new(caret_text[a...b], Palette.text, size)] }
            else
              spans = row_cells[k]?
              spans ? wrap_rows(spans, {widths[k] - (r.zero? ? header_room : 0), 1}.max) : [] of Array(StyledSpan)
            end
          end
          height = {wrapped.max_of(&.size), 1}.max
          header = Markdown.table_header_row?(row)

          height.times do |j|
            spans = [] of StyledSpan
            spans.concat(column_rules)
            columns.times do |k|
              # #213's focused cell paints its own band first, so the
              # glyphs land on top of it -- and it is emitted whether or
              # not the cell has any text, which is the whole reason it
              # is here rather than folded in below: an empty cell being
              # edited has nothing to draw and still has to look
              # focused.
              if focus_row == r && focus_col == k && (ranges = caret_rows)
                if j < ranges.size
                  spans << StyledSpan.new("", HIGHLIGHT, size,
                    x: col_x[k] - TABLE_GUTTER_PX // 2,
                    box: SpanBox.new(dy: 0, w: widths[k] + TABLE_GUTTER_PX, h: ROW_HEIGHT))
                end
              end
              cell_row = wrapped[k][j]?
              if focus_row == r && focus_col == k && (ranges = caret_rows)
                # Text, then caret, in that order and both pinned to the
                # column's left edge: a cell showing source is never
                # centred or right-aligned, because the caret's x is
                # measured from that edge and an alignment that moved
                # with the text would move the caret out from under it
                # every keystroke.
                if cell_row && !cell_row.empty?
                  head = cell_row.first
                  spans << StyledSpan.new(head.text, head.color, head.size, head.link,
                    x: col_x[k], box: head.box, face: head.face, strike: head.strike)
                  spans.concat(cell_row[1..])
                end
                if caret = table_caret_span(caret_text, ranges, j, col_x[k], size)
                  spans << caret
                end
                next
              end
              next if cell_row.nil? || cell_row.empty?
              # The alignment marker, honoured: `:---:` and `---:` are
              # in the AST (`Markdown::Alignment`, read off the table
              # node -- a cell carries no alignment of its own) and a
              # proportional font means they can only be honoured by
              # arithmetic. Per *wrapped* row rather than per cell, so
              # a centred cell that wraps stays centred line by line.
              # A header cell aligns within the width it was wrapped to,
              # left of the room kept for `^` and `v`, so a right- or
              # centre-aligned name never lands under them.
              align = alignments[k]? || Markdown::Alignment::None
              used = cell_row.sum { |span| span_width(span) }
              spare = {widths[k] - (r.zero? ? header_room : 0) - used, 0}.max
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
              #
              # **`image`, `action` and `underline` are carried across**
              # (ticket #262). Rebuilding a record field by field is a
              # copy that silently drops whatever was added to that
              # record afterwards, and #87 added two of these three: a
              # thumbnail that happened to be the *first* thing in its
              # cell arrived here as a `SpanBox` with no texture and no
              # name, which `#draw_structured` paints as a solid white
              # rectangle and `#structured_hit_at` refuses to open. Only
              # the first span, only in a table, and only when the image
              # leads -- which is why it survived #87's own scenarios.
              head = cell_row.first
              spans << StyledSpan.new(head.text, head.color, head.size, head.link,
                x: col_x[k] + dx, box: head.box, image: head.image,
                face: head.face, strike: head.strike, underline: head.underline,
                action: head.action, cite: head.cite)
              spans.concat(cell_row[1..])
            end
            # #213's hit targets, **after every cell's text and before
            # the header rule**, and the order is the whole of the
            # gesture rule.
            #
            # `#structured_hit_at` returns the *first* interactive span
            # under the pixel, so a wikilink drawn inside a cell is
            # found before the cell that contains it and a click on
            # `[[Getting started]]` still follows it (ticket #17's rule,
            # which #213 must not quietly repeal). Everything else in
            # the cell -- plain words, empty space, the padding either
            # side of the text -- falls through to this rectangle and
            # takes the caret.
            #
            # One per *source* cell, tiling the column with no overlap
            # (`col_x[k] - gutter/2` for `widths[k] + gutter`, and the
            # next column starts exactly where this one ends), on every
            # grid row of the table row -- so the second line of a
            # wrapped cell is as clickable as the first, which is the
            # opposite of the checkbox's answer in #176 and right for
            # the opposite reason: there *is* something drawn there.
            #
            # Gathered into their own array since #262 rather than
            # appended straight to `spans`: a grid row that reserves
            # rows under a thumbnail has to repeat them, or the pixels
            # beside a picture would stop taking the caret halfway down
            # the cell they belong to.
            # Plan 1009's `^` and `v` on the header, and a body row's grab
            # handle (TABLE-DRAG), before the hit targets so a click on one
            # sorts or grabs and a click anywhere else in the cell still
            # edits it (Paul, 2026-10-31).
            # A stacked header (above) draws its controls on their own
            # line, after its last.
            if j.zero? && !(header && stacked)
              spans.concat(table_row_extras(pass, table_index, base_ordinal, r, header, source_cells[r], col_x, widths, size, lines.size, Markdown.table_row_line(row)))
            end
            hits = table_cell_hits(base_ordinal + r * columns, columns, source_cells[r], col_x, widths, size)
            spans.concat(hits)
            # **#262: an image in a cell reserves the rows under it, and
            # it does so with #87's mechanism rather than a new one.**
            #
            # `#reserve_image_rows` cannot reach here -- it runs inside
            # `#wrapped_spans`, the pane-width wrapper, and this method
            # builds its lines by hand through `#wrap_rows` and owns its
            # own heights. So a thumbnail in a cell was drawn straight
            # over the table rows beneath it.
            #
            # The fear recorded in ADR-0029 and in #262 was that fixing
            # it meant deciding what a table row's *height* is, which is
            # the variable-row-height question #84 and #87 both refused.
            # It does not. A table row is already `height` grid rows of
            # `ROW_HEIGHT` and nothing else; an image needing eight rows
            # simply makes the grid row it landed on into eight grid
            # rows. Row *i* is still `i * ROW_HEIGHT`, virtualisation is
            # still a row count, and `#image_rows_under` (app_images.cr)
            # is the same arithmetic the paragraph path reserves by --
            # one definition of "how far down does this line's tallest
            # picture reach", read from both.
            #
            # The reserved rows are **not** empty, which is the one
            # thing that differs from the paragraph case and is forced
            # by what a table draws: the column rules tile per grid row
            # into continuous vertical lines, so a gap of blank rows
            # would break every rule in the table at the picture. They
            # carry the rules and the cell hit targets and no glyphs.
            reserved = image_rows_under(spans)
            # The separator goes on the last grid row this table row
            # emits, which is the last reserved one when there is one.
            # Under #87 it was `j == height - 1` and there was nothing
            # after that line; a rule left there now would be drawn
            # across the middle of a header thumbnail.
            # A stacked header's rule goes under its controls line instead.
            last_of_row = j == height - 1 && !stacked
            spans << header_rule if header && last_of_row && reserved.zero?
            # Where the focused cell ended up on the grid, recorded at
            # the moment it is laid out so `#reveal_table_cell!` can
            # scroll to it. `lines.size` is this line's index because it
            # is about to become it -- the same record-what-you-did
            # contract `DrawnLink` is written under, one pass earlier.
            @table_cell_line = lines.size if focus_row == r && j.zero?
            lines << StyledLine.new(spans, indent)
            reserved.times do |e|
              under = [] of StyledSpan
              under.concat(column_rules)
              under.concat(hits)
              under << header_rule if header && last_of_row && e == reserved - 1
              lines << StyledLine.new(under, indent)
            end
          end
          # The stacked header's `^ v` line: every column's pair at its
          # right edge, under the names, with the column rules, the
          # header cells' targets and the rule.
          if header && stacked
            under = [] of StyledSpan
            under.concat(column_rules)
            under.concat(table_row_extras(pass, table_index, base_ordinal, r, true, source_cells[r], col_x, widths, size, lines.size, nil))
            under.concat(table_cell_hits(base_ordinal + r * columns, columns, source_cells[r], col_x, widths, size))
            under << header_rule
            lines << StyledLine.new(under, indent)
          end
        end
        # Frame T2: while a filter is on, the line under the table says how
        # many rows it hides, every row included.
        append_table_hidden(lines, pass, rows.size, size, indent, table_index)
      end

      # Greedy word wrap over a *plain string*, reported as character
      # ranges rather than as spans (#213).
      #
      # `#wrap_rows` is the wrapper everything else in this file uses
      # and it cannot answer this question: it takes styled runs,
      # coalesces them, and gives a separating space to the following
      # run, so the string it hands back is not sliceable back into the
      # string it was given. A caret is a character offset, so the
      # focused cell needs the offsets kept.
      #
      # Same rules otherwise, deliberately: break on whitespace and
      # measure every candidate with `#measure_text` at the size it will
      # be drawn at.
      #
      # **An over-wide word breaks by `LinkBreak`** (Open line 331; Paul
      # ruled "Yes, wrap (P1)", note 258, 2026-09-26): after
      # `/ ? # = - .`, and by character only inside a segment wider than
      # the column, starting on a row of its own. That is note 200's
      # option B, the rule `#wrap_rows` applies to an over-wide *link*,
      # so a focused cell holding an address wraps where the same cell
      # wraps unfocused, instead of running its source past the column's
      # divider and under the next column (frame T1). Before this, the
      # word overflowed here while its cell was edited and wrapped once
      # focus left it.
      #
      # **Any** over-wide word, not only a link, and that is the one
      # place this still differs from `#wrap_rows`: the focused cell is
      # source text with no link spans to tell a URL from a word, and a
      # cell being edited is the one place the whole of what you type
      # has to stay on screen. The column stays frozen for the edit
      # (`@table_cell_widths`), so the row grows downward and nothing
      # slides out from under the caret.
      #
      # A break with no space in it is ONE character index, both the end
      # of one row and the start of the next, and `#table_caret_span`
      # takes the first row that holds it: the caret at the break draws
      # at the end of the upper row (note 258's frame C1).
      #
      # Always at least one range, so an empty cell still has a row to
      # put a caret on.
      private def wrap_source_rows(text : String, width : Int32, size : Int32) : Array({Int32, Int32})
        rows = [] of {Int32, Int32}
        width = {width, 1}.max
        n = text.size
        start = 0   # the first character of the row being built
        row_end = 0 # one past the last word already placed on it
        i = 0
        while i < n
          ws = i
          while ws < n && text[ws].whitespace?
            ws += 1
          end
          break if ws >= n
          we = ws + 1
          while we < n && !text[we].whitespace?
            we += 1
          end
          # Break *before* a word when the row already has one on it...
          if row_end > start && measure_text(text[start...we], size) > width
            rows << {start, row_end}
            start = ws
          end
          # ...and a word that is alone on its row and still does not
          # fit is laid out by `LinkBreak`: every piece but the last is a
          # row of its own, and the last carries on as this row, so what
          # follows it can still join it.
          if row_end <= start && measure_text(text[start...we], size) > width
            pieces = LinkBreak.rows(text[ws...we], width) { |piece| measure_text(piece, size) }
            pieces[0...-1].each_with_index do |(from, count), p|
              rows << {p == 0 ? start : ws + from, ws + from + count}
            end
            start = ws + pieces.last[0] if pieces.size > 1
          end
          row_end = we
          i = we
        end
        # To `n` rather than to `row_end`, so trailing whitespace stays
        # on the last row and the caret can stand after it.
        rows << {start, n}
        rows
      end

      # The caret rectangle for the focused cell on grid row `j`, or nil
      # when the caret is on some other row of it (#213).
      #
      # Two pixels wide and the full `ROW_HEIGHT` band, in
      # `Chrome.ink` -- the same caret the body editor draws
      # (`#draw_body_pane`), because a second caret that looked
      # different would be saying there are two kinds of caret.
      #
      # Measured as the width of the *prefix*, never as a sum of slice
      # widths: `#measure_text` adds inter-character spacing, so
      # `measure(a) + measure(b)` is a different and slightly wrong
      # number from `measure(a + b)`. That is the rule the plain path's
      # selection bands already state, and the two paths disagreeing
      # about a column would put the caret between the wrong glyphs.
      private def table_caret_span(text : String, rows : Array({Int32, Int32}),
                                   j : Int32, x : Int32, size : Int32) : StyledSpan?
        editor = @table_cell_editor
        return nil unless editor
        caret = editor.cursor.col.clamp(0, text.size)
        # The last row that could hold it, so a caret at the very end of
        # the text lands on the final row rather than nowhere.
        row = rows.index { |(a, b)| caret >= a && caret <= b } || rows.size - 1
        return nil unless row == j
        a, _ = rows[row]
        dx = caret > a ? measure_text(text[a...caret], size) : 0
        StyledSpan.new("", Chrome.ink, size,
          x: x + dx, box: SpanBox.new(dy: 0, w: 2, h: ROW_HEIGHT))
      end

      # The inline content of `node`, flattened into styled runs.
      # `color`, `face` and `strike` are what unstyled text inherits,
      # which is how a heading's plain words come out heading-coloured
      # and heading-weight while a `**strong**` run inside it still
      # stands out -- and how `~~a ~~struck~~ [[link]]~~` keeps its rule
      # across the link without the link losing its own colour.
      private def inline_spans(node : Markdown::Node, color : Raylib::Color, size : Int32,
                               face : Fonts::Face = Fonts::Face::Regular, strike : Bool = false) : Array(StyledSpan)
        spans = [] of StyledSpan
        append_inline(spans, node, color, size, face, strike)
        spans
      end

      private def append_inline(spans : Array(StyledSpan), node : Markdown::Node,
                                color : Raylib::Color, size : Int32,
                                face : Fonts::Face = Fonts::Face::Regular, strike : Bool = false) : Nil
        append_inline_nodes(spans, node.children, color, size, face, strike)
      end

      # `#append_inline` over a run of sibling nodes rather than one node's
      # children: what a paragraph split around an embed card hands over
      # (plan note 188, `#append_paragraph_with_embeds`).
      private def append_inline_nodes(spans : Array(StyledSpan), nodes : Array(Markdown::Node),
                                      color : Raylib::Color, size : Int32,
                                      face : Fonts::Face = Fonts::Face::Regular, strike : Bool = false) : Nil
        # A bound link cmark split at the markup in its text half draws as
        # one link (app_split_links.cr), and that draws the whole run.
        return if append_split_links(spans, nodes, color, size, face, strike)
        nodes.each do |child|
          case
          when child.type.text?
            # Its links, its citations' markers (plan note 188, slice 6) and
            # where each character came from: app_citations.cr.
            append_text_node(spans, child, color, size, face, strike)
          when child.type.code?
            # Stripped for the same reason a fenced block is, and its links
            # made links the same way (#583); see there.
            # Regular weight even inside a `**bold**` run: inline code is
            # a quotation of source, and the one thing that must stay
            # true of it is that it looks like the characters that were
            # typed.
            first = spans.size
            spans.concat(link_code_runs([StyledSpan.new(BodyDisplay.strip(child.literal), Palette.code, size,
              strike: strike)], child.literal))
            attach_source(spans, first, child)
          when Markdown.strong?(child)
            # Bold is *weight* now, not only a colour (ticket #64). The
            # `Palette.strong` colour stays alongside it rather than being
            # retired: at `MIN_FONT_SIZE` on a 2x-reduced atlas the
            # weight difference is a stem a pixel wider, which is real
            # but not much, and the colour was never the complaint.
            #
            # `face.with_bold`, not `Face::Bold`: inline styles nest, and
            # replacing the inherited face here threw the outer one away.
            # Invisible with two members -- bold-inside-emphasis and bold
            # alone were the same face -- and the difference between
            # `BoldOblique` and `Bold` with four (ticket #96).
            append_inline(spans, child, Palette.strong, size, face.with_bold, strike)
          when Markdown.emphasis?(child)
            # A face as well as a colour since #96, on exactly the
            # arrangement `**strong**` has had since #64 -- and for the
            # same reason the colour stays alongside it: at
            # `MIN_FONT_SIZE` on a 2x-reduced atlas the slant is a
            # couple of pixels of shear, which is real but not much.
            #
            # It is still true that raylib offers no synthetic slanting;
            # what changed is that `DejaVuSans-Oblique.ttf` is now
            # loaded. `Fonts` loads faces, it does not transform them.
            append_inline(spans, child, Palette.emphasis, size, face.with_oblique, strike)
          when Markdown.strikethrough?(child)
            # GFM `~~text~~` (ticket #86). The colour is *inherited*
            # rather than set to something dimmer, because a rule
            # through the glyphs already says "struck" unambiguously and
            # a second signal would take the decision away from whatever
            # the run actually is -- a struck link stays link-coloured.
            append_inline(spans, child, color, size, face, true)
          when child.type.link?
            # **Followable now** (ticket #156). This comment used to say
            # the opposite, at length, and the reason it gave was
            # honest and has been answered: opening a URL means handing a
            # string from a note body to the OS, the only mechanism burl
            # had for that was the hardcoded `xdg-open` in
            # `#open_attachment`, and ticket #94 wanted that behind a
            # seam rather than spread to a second call site. #94's seam
            # is `Burl::UI::Platform`, `#open_attachment` goes through it
            # now, and so does this -- one call site became one call site.
            #
            # `append_link` is where the destination is attached to the
            # spans the link's children produce; see there for why the
            # children are re-walked rather than replaced by the URL
            # text, and for what happens to a `javascript:` destination.
            append_link(spans, child, size, face, strike)
          when child.type.image?
            # A thumbnail now (#87), resolved against this note's own
            # attachments -- `#append_image` (app_images.cr) is the whole
            # of it, and every way it can fail to find one degrades to a
            # run of text naming the file and the reason.
            #
            # This arm was split out of the link arm above by #156, on
            # the grounds that an image's `url` is a *source* and not a
            # destination: clicking one in a browser does nothing, and
            # burl was not going to invent a gesture nobody had asked
            # for. #87 answered that open question, and the answer was
            # the gesture burl already had -- a click hands the
            # attachment to the OS's default handler, exactly as the
            # CONTEXT column's ATTACHMENTS row does. See ADR-0019, which
            # was rejected in favour of precisely that.
            #
            # Inside an embed card it resolves against the SOURCE note's
            # attachments (`@card_attachments`, plan 188, frames IMG-2 to
            # IMG-4). A card with no source to read them from keeps the
            # alt text, which is what every card drew before.
            if @md_embedding && @card_attachments.nil?
              append_inline(spans, child, color, size, face, strike)
            else
              append_image(spans, child, size, face, strike)
            end
          when child.type.linebreak?
            # A GFM hard break -- two trailing spaces, or a backslash --
            # now ends the line for real (ticket #86). It was a space
            # until the wrapper learned to take an instruction, which is
            # all `hard_break` is; see `StyledSpan`.
            spans << StyledSpan.new("", color, size, hard_break: true)
          when child.type.softbreak?
            # A *soft* break stays a space, which is not a limitation:
            # it is a newline the author's editor inserted for wrapping,
            # and markdown's own semantics are that it does not break
            # the line.
            spans << StyledSpan.new(" ", color, size, face: face, strike: strike)
          else
            # Footnote references and definitions, inline and block HTML,
            # and anything cmark grows later: keep the text, lose the
            # styling. Also decided rather than inherited (#86) --
            #
            # Raw HTML stays literal text. Interpreting it would make a
            # note body a document burl renders two languages of, and
            # every HTML feature worth having (a table, a heading, a
            # link) markdown already has. A reader seeing `<b>` see the
            # characters that are in their file.
            #
            # A footnote reference renders as its own marker text, which
            # reads acceptably inline; giving it real superscript
            # numbering means a second numbering pass and a definition
            # block laid out apart from the flow, and no note in this
            # database has one. Left here knowingly.
            append_inline(spans, child, color, size, face, strike)
          end
        end
      end

      # A cmark `link` node: its text, in link blue, carrying its
      # destination (ticket #156).
      #
      # The children are walked by `#append_inline` exactly as they were
      # before this method existed, and the destination is stapled onto
      # the spans that walk produced. Three consequences, all wanted:
      #
      #   - `[**bold** text](url)` keeps its bold run, and every span of
      #     it is clickable. Replacing the children with the URL text
      #     would have been simpler and would have shown the reader an
      #     address where the document says a sentence.
      #   - A **bare autolink** needs no special case at all: cmark's
      #     autolink extension gives it one text child equal to the
      #     address, so the span text and the destination coincide by
      #     construction rather than by burl arranging it.
      #   - A `[[wikilink]]` nested inside a markdown link keeps its own
      #     target -- `#append_text_with_links` already set one, and the
      #     `next if` below refuses to overwrite it. Absurd markdown, but
      #     the rule that decides it ("the innermost link wins") is the
      #     one a reader would guess.
      #
      # Empty spans are skipped: a `hard_break` carries no glyphs, so a
      # click could never land on it and recording it would put a
      # zero-width box in the manifest that `rules.cr`'s "has visible
      # ink" check would rightly fail.
      #
      # **Nothing is filtered here.** A `javascript:` destination is
      # attached like any other, and stays blue. That is deliberate: the
      # refusal belongs at the boundary that does the handing
      # (`Platform.open_url`), and a link burl silently rendered as
      # ordinary text would leave a reader unable to tell a refused
      # address from a paragraph. What they get instead is a link that
      # keeps the arrow cursor and, on a click, a line on stderr and the
      # caret in the text -- the same treatment a dangling `[[wikilink]]`
      # has had since #17, arrived at for the same reason.
      private def append_link(spans : Array(StyledSpan), node : Markdown::Node,
                              size : Int32, face : Fonts::Face, strike : Bool) : Nil
        url = node.url
        # #93: a destination naming an attachment of this note is a
        # chip, not a run of blue text. Asked before the children are
        # walked, because a chip is one span carrying its own label and
        # `#append_inline` would produce a run per styled fragment.
        #
        # A destination that names no attachment falls through to the
        # ordinary link path below, which is #93's own answer to the
        # question it left open -- "probably yes", because a note is
        # edited before it is complete and a reference to an attachment
        # somebody has not added yet should read as the text they typed.
        # Not inside an embed card, whose line is another note's and whose
        # attachments this note does not hold (plan note 188).
        if !url.empty? && !@md_embedding && (attachment = AttachmentRefs.resolve(@attachments, url))
          append_attachment_chip(spans, node, url, attachment, size, face, strike)
          return
        end

        first = spans.size
        append_inline(spans, node, Palette.link, size, face, strike)
        return if url.empty?
        target = ExternalLinks::Ref.new(url)
        (first...spans.size).each do |i|
          span = spans[i]
          next if span.link || span.action
          next if span.text.empty?
          spans[i] = span.copy_with(link: target)
        end
      end

      # #93's chip: one span that is its own background, its own label
      # and its own link.
      #
      # **One span rather than a box plus a pinned label**, because
      # `#span_width` answers `box.w` for a boxed span: the pen advances
      # by the chip's width and nothing after it moves. Two spans would
      # advance by the box *and* the label.
      #
      # The label is the link text as written, falling back to the
      # destination -- `AttachmentRefs::Ref#display`'s rule, so
      # `[](notes.pdf)` still says something a person can read. Its width
      # is measured at the size it will be drawn at, for the reason every
      # measurement in this file is: a span that measured at one size and
      # drew at another is the cursor-misalignment bug in miniature.
      #
      # `state` is what a click will do, decided here because this is the
      # frame that has the attachment in hand. An `absent` chip still
      # draws -- the reference is real and the bytes are not -- and
      # `#followable_link?` is what stops the pointer promising a follow
      # for it.
      private def append_attachment_chip(spans : Array(StyledSpan),
                                         node : Markdown::Node, url : String,
                                         attachment : Burl::Attachment,
                                         size : Int32, face : Fonts::Face,
                                         strike : Bool) : Nil
        # `#inline_spans` and join, which is `#image_alt`'s way of
        # asking a node for its text and is the only one that survives
        # a label carrying emphasis.
        written = inline_spans(node, Palette.link, size).map(&.text).join.strip
        ref = AttachmentRefs::Ref.new(url, written.presence)
        label = ref.display
        state = attachment.absent? ? CHIP_STATE_ABSENT : CHIP_STATE_OPENABLE
        width = measure_text(label, size, face) + 2 * CHIP_PAD_X
        spans << StyledSpan.new(label, Palette.link, size, ref,
          box: SpanBox.new(dy: 0, w: width, h: ROW_HEIGHT - 2),
          chip: SpanChip.new(name: attachment.filename, state: state),
          face: face, strike: strike)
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
      # `Palette.link`, the same colour a real markdown link gets,
      # because it is the same thing to the reader: text that names
      # somewhere else.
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
                                         color : Raylib::Color, size : Int32,
                                         face : Fonts::Face = Fonts::Face::Regular, strike : Bool = false) : Nil
        refs = ExternalLinks.reading_view_refs(text)
        if refs.empty?
          spans << StyledSpan.new(text, color, size, face: face, strike: strike)
          return
        end
        at = 0
        refs.each do |ref|
          # A citation's marker can begin one before its ref (app_citations.cr).
          lead = ref.is_a?(Burl::WikiLinks::Ref) ? citation_lead(ref) : ref.start
          spans << StyledSpan.new(text[at...lead], color, size, face: face, strike: strike) if lead > at
          if ref.is_a?(ExternalLinks::Ref)
            # A bare `burl://` run (#520): the colour a cmark link node
            # gets, and the target `#follow_body_link_at?` routes.
            spans << StyledSpan.new(text[ref.start, ref.size], Palette.link, size, ref,
              face: face, strike: strike)
            at = ref.end_index
            next
          end
          # The one place a span is given a `link` (ticket #17): this is
          # where `Burl::WikiLinks` -- the one scanner -- has already
          # said where the link starts and ends, so the span that gets
          # drawn blue and the span a click can follow are one span,
          # decided once. Ticket #42 adds the colour to that list: a
          # link pointing at nothing is drawn in
          # `Palette.link_dangling`, from the list
          # `#refresh_dangling_links!` keeps, so this stays a layout
          # pass with no database in it.
          #
          # An embed inside a sentence is a citation: its number, raised
          # (plan note 188, slice 6, app_citations.cr).
          if marker = citation_marker(ref, size)
            spans << marker
            at = ref.end_index
            next
          end
          # Asked of the link's raw source partner where it has one, so an
          # escaped `\![[...]]` is coloured as the plain link it is
          # (`#reading_dangling?`, app_citations.cr). And the span CARRIES
          # that partner, so the manifest's recorder, the hover hand and a
          # click all ask of the same ref the colour did (#97's "one rule
          # asked twice"): with the literal ref, P2's escaped link drew
          # live and recorded dangling. Its text is still the literal's.
          link_color = reading_dangling?(ref) ? Palette.link_dangling : Palette.link
          spans << StyledSpan.new(ref.literal(text), link_color, size, reading_link(ref),
            face: face, strike: strike)
          at = ref.end_index
        end
        spans << StyledSpan.new(text[at..], color, size, face: face, strike: strike) if at < text.size
      end
    end
  end
end
