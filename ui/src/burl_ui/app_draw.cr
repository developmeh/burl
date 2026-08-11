require "./app"
require "./markdown"
require "./todotxt"

module Burl
  module UI
    # Drawing, split from `app.cr`'s state/input into its own file --
    # reopens `App` rather than taking it as a parameter, since every
    # value here (`@tree`, `@mode`, `@tree_pane_width`, ...) is instance
    # state `#update` (in `app.cr`) just finished computing for this
    # exact frame.
    class App
      # What each `RaylibWidgets::SyntaxHighlighter` token kind is drawn
      # in. The mapping lives *here*, on the raylib side, and not in the
      # highlighter: that module is part of a shard whose whole premise
      # is zero dependencies (raylib-cr included), so it deals in
      # `Symbol` kinds and column ranges and has never heard of
      # `Raylib::Color`. `:plain` keeps the body pane's original
      # `DARKGRAY` exactly, so a note with no markdown in it renders
      # pixel-identically to before this existed -- which is what lets
      # every pre-existing golden stand unchanged.
      # A `Hash`, not a `NamedTuple`: the kind arrives as a runtime
      # `Symbol` off a token, and a named tuple can only be indexed by a
      # literal known at compile time.
      TOKEN_COLORS = {
        :heading  => Raylib::DARKBLUE,
        :emphasis => Raylib::DARKPURPLE,
        :code     => Raylib::MAROON,
        :plain    => Raylib::DARKGRAY,
      }

      # One drawn tree row's ground truth, recorded at the moment it's
      # actually drawn -- what `app_manifest.cr` reports as the render
      # harness's manifest (ADR-0013), not reconstructed afterwards from
      # tree state, so the manifest cannot disagree with the pixels
      # about *where* things are.
      record DrawnRow,
        index : Int32,
        depth : Int32,
        marker : String,
        title : String,
        text : String,
        selected : Bool,
        rendered_as : String,
        text_x : Int32,
        text_y : Int32,
        text_w : Int32,
        text_h : Int32,
        band_x : Int32,
        band_y : Int32,
        band_w : Int32,
        band_h : Int32

      # Draws the tree pane, the divider, and -- whenever a note is
      # selected, in either mode -- the body pane, with a caret only when
      # `EditBody` says the body has it. Everything between
      # `Raylib.begin_drawing` and
      # `Raylib.end_drawing`, which `ui.cr` itself brackets this call
      # with. Populates `@drawn_rows`/`@body_lines` for `#write_manifest`
      # to report afterwards.
      def draw : Nil
        rows = @tree.visible_rows
        selected = @tree.selected
        # A modal panel drawn on top of the tree (currently only the file
        # browser -- the settings panel paints itself in `BACKGROUND` and
        # so hides nothing the render rules can see). Rows underneath it
        # are still *drawn*, they are simply invisible afterwards, and the
        # manifest has to say so or the rules will fail them for having no
        # ink of their own. See `rendered_as` below.
        overlay = modal_overlay_bounds
        # Keep the selected row inside the visible window -- the
        # "virtualised" half of D2, delegated to `Scrollbar#ensure_visible`
        # rather than hand-rolled. `update` first so a resize or an edit
        # that changed the row count re-clamps `tree_scroll.offset`
        # before anything reads it this frame.
        @tree_scroll.update(rows.size, @visible_rows)
        @tree_scroll.ensure_visible(selected)
        scroll_offset = @tree_scroll.offset

        @drawn_rows.clear
        rows.each_with_index do |row, i|
          next if i < scroll_offset || i >= scroll_offset + @visible_rows
          y = (i - scroll_offset) * ROW_HEIGHT + TEXT_TOP
          marker = row.has_children ? (row.expanded ? "v " : "> ") : "  "
          text = "#{"  " * row.depth}#{marker}#{row.item.title}"
          # A row being dragged stays `@tree`'s selection throughout (see
          # `App#handle_tree_mouse`), but the ordinary filled selection
          # band would read as "this is what's selected," not "this is
          # what's being moved" -- an outline instead, echoing
          # docs/design/mockups.html frame 3's dashed/dimmed treatment
          # within what raygui can actually draw (no dashed-line
          # primitive exists, so this is the closest faithful approximation).
          dragging_this_row = @drag_item_id == row.item.id
          if i == selected
            if dragging_this_row
              Raylib.draw_rectangle_lines(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, Raylib::GRAY)
            else
              Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, HIGHLIGHT)
            end
          end
          if @mode == Mode::Rename && i == selected
            bounds = Raylib::Rectangle.new(x: TEXT_X, y: y - 2, width: @tree_pane_width - 20, height: ROW_HEIGHT)
            # raygui sizes its own text from a global style property, not
            # from the font it was handed (`GuiSetFont` in raygui 4.0
            # leaves `TEXT_SIZE` alone -- read out of the header, not
            # assumed), and that default is 10px. Left alone, the rename
            # box would be the one piece of text in the app ignoring the
            # font size the settings panel controls -- barely noticeable
            # with the old built-in bitmap font, which was 10px anyway,
            # and glaring next to real 18px text. Set per draw rather
            # than once at load because the user can change the size
            # between any two frames.
            Raygui.set_style(Raygui::Control::Default.value,
              Raygui::DefaultProperty::TextSize.value, @settings.font_size)
            Raygui.text_box(bounds, @rename_buffer.to_unsafe.as(Pointer(LibC::Char)), RENAME_BUFFER_SIZE, true)
          else
            draw_text(text, TEXT_X, y, @settings.font_size, dragging_this_row ? Raylib::GRAY : Raylib::BLACK)
          end

          # `rendered_as` distinguishes the ordinary text row from the
          # raygui text box that replaces it during a rename, and now
          # from a dragged row's outline treatment: all three occupy the
          # same band but look nothing alike, so a region rule that
          # assumed "text" (a highlight-filled band) for all of them
          # would assert the wrong thing about two thirds.
          renaming = @mode == Mode::Rename && i == selected
          rendered_as = if overlay && covers_row?(overlay, y)
                          # Drawn, then covered by a modal panel: the
                          # pixels in this band belong to that panel now,
                          # so the row's own ink/selection-colour rules
                          # cannot hold and `rules.cr` skips them.
                          "occluded"
                        elsif dragging_this_row
                          "drag_outline"
                        elsif renaming
                          "text_box"
                        else
                          "text"
                        end
          @drawn_rows << DrawnRow.new(
            index: i, depth: row.depth, marker: marker.strip, title: row.item.title,
            text: text, selected: i == selected,
            rendered_as: rendered_as,
            text_x: TEXT_X, text_y: y,
            text_w: renaming ? @tree_pane_width - 20 : measure_text(text, @settings.font_size),
            text_h: renaming ? ROW_HEIGHT : @settings.font_size,
            band_x: PANEL_X, band_y: y - 2, band_w: @panel_w, band_h: ROW_HEIGHT)
        end

        if (target = @drag_target) && @drag_item_id
          draw_drag_target(target, scroll_offset)
        end

        # Stops at the footer's top edge, not the window's: the footer is
        # one bar across the whole width (mockup rev 2), so a divider
        # running through it would cut it in three.
        Raylib.draw_line(@tree_pane_width, 0, @tree_pane_width, content_h, Raylib::LIGHTGRAY)

        draw_settings_panel if @mode == Mode::Settings
        # Deliberately *not* gated on the mode the way its neighbours are
        # -- `App#draw_context_menu` (burl_ui/app_context_menu.cr) has
        # its own reason to run on the frame the menu closes on, and
        # explains it there. All three overlays draw here, before the
        # body pane, which costs nothing in z-order: all live inside the
        # tree pane, and the body pane starts on the far side of the
        # divider.
        draw_context_menu
        draw_file_menu if @mode == Mode::FileMenu

        draw_body_pane

        # After both panes and all three raylib overlays, and before
        # Nuklear: the footer owns pixels no other surface is allowed
        # into (every region above it now stops at `content_h`), so
        # z-order against them is moot -- but it contains a live
        # `Raygui.button`, and drawing that last is what keeps a menu
        # opened from it from being painted over on the frame it opens.
        draw_footer

        # Nuklear last, on top of everything above -- the coexistence
        # contract in `burl_ui/nuklear.cr`, and the reason the body pane
        # moved into its own method: it used to end this one with an early
        # `return`, which would have left the file browser drawing
        # *underneath* the body text it overlaps.
        draw_open_database
      end

      # Whether a row band starting at `y` is behind `overlay`. Compared
      # against the band, not the text: a panel edge cutting through the
      # highlight band but missing the glyphs still breaks the
      # selected-row colour rule.
      private def covers_row?(overlay : Tuple(Int32, Int32, Int32, Int32), y : Int32) : Bool
        ox, oy, ow, oh = overlay
        band_top = y - 2
        band_bottom = band_top + ROW_HEIGHT
        ox < PANEL_X + @panel_w && ox + ow > PANEL_X && oy < band_bottom && oy + oh > band_top
      end

      # Whichever modal panel is currently covering the tree, or `nil`.
      #
      # All three are listed, not just the file browser, even though the
      # two `PopupMenu` panels fill themselves with `BACKGROUND` and the
      # settings panel is narrow enough that row text still peeks out
      # from under it today. "A panel is drawn over this row, so the
      # row's own ink rules don't apply to it" is either true of a
      # covering panel or it isn't; making it depend on which panel, or
      # on how wide the text under it happens to be, is how a rule
      # quietly stops meaning anything.
      private def modal_overlay_bounds : Tuple(Int32, Int32, Int32, Int32)?
        case @mode
        when Mode::OpenDatabase
          file_browser_bounds
        when Mode::FileMenu
          popup_bounds(@file_menu)
        when Mode::Settings
          # Not `popup_bounds(@settings_menu)` any more: the menu is now
          # only the bottom strip of a panel that also holds four rows of
          # controls above it and, while it is open, a dropdown list
          # below. See `App#settings_panel_bounds`.
          settings_panel_bounds
        end
      end

      private def popup_bounds(menu : RaylibWidgets::PopupMenu) : Tuple(Int32, Int32, Int32, Int32)
        b = menu.menu_bounds
        {b.x, b.y, b.w, b.h}
      end

      private def draw_body_pane : Nil
        @body_lines = 0
        # Drawn whenever a note is selected, in `Tree` mode as much as in
        # `EditBody` -- the body is a view of the selection, and gating it
        # on the edit mode is what made it a pane nobody could find. The
        # only thing the mode still decides down here is the caret.
        #
        # `app_manifest.cr`'s "body" region is gated on this same
        # `@body_note_id`, and the two have to move together: the render
        # harness fails any frame with ink outside a declared region, so
        # drawing here without declaring there breaks every scenario at
        # once.
        return unless @body_note_id

        # Item 3b: *viewing* a "markdown" or "todotxt" note draws a
        # modest structural rendering of it instead of its raw source.
        # Editing one never does -- `Mode::EditBody` falls straight
        # through to the wrapped-source path below, unchanged, and so do
        # "plain" and "richtext" in either mode. That split is the whole
        # design: there is exactly one editable representation of a note
        # (its source, through `TextEditor`), and this is a read-only
        # view drawn *from* that same buffer, never a second thing the
        # user can put a caret into. See the reversal note dated
        # 2026-08-10 in docs/design/0001-ui-overview.md for why a
        # deliberately narrow version of this is worth doing at all.
        #
        # `!= Mode::EditBody`, not `== Mode::Tree`: the body pane keeps
        # showing behind every later-landing overlay too (the right-click
        # menu, Settings, the File menu, the "Open database" browser) --
        # none of those put a caret in the body, so "not actively
        # editing" is the real condition, and `== Mode::Tree` alone missed
        # every mode added after this was written. Caught by
        # `context-menu-open`'s own golden: right-clicking a todo.txt
        # note's row selected it, and the body pane fell back to raw
        # source underneath the menu instead of showing the checkboxes.
        #
        # An empty structural result (an empty body, or one that parses
        # to nothing drawable) falls through rather than drawing zero
        # lines: the render harness asserts every declared body region
        # reports at least one wrapped line, and the plain path already
        # renders an empty body correctly.
        # `@body_format`, not `@tree.selected_row.try(&.item.format)`:
        # both name the same note for the whole of every drawn frame,
        # but only one of them is *by construction* the format of the
        # note `@body_editor` is holding (see `App#sync_body_to_selection!`,
        # where the two genuinely differ for the length of a flush).
        # Deriving it from the selection was one more place that had to
        # be kept agreeing with the buffer, which is precisely the shape
        # of bug this pane already produced once.
        if @mode != Mode::EditBody
          structured = case @body_format
                       when "markdown" then markdown_lines(@body_editor.text)
                       when "todotxt"  then todotxt_lines(@body_editor.text)
                       when "richtext" then richtext_lines(@body_editor.text)
                       else                 nil
                       end
          if structured && !structured.empty?
            draw_structured(structured)
            return
          end
        end

        wrapped = @body_editor.wrapped_lines(@body_wrap_columns)
        @body_lines = wrapped.size
        # One visual row per caret. The *primary* (index 0) is what the
        # viewport follows: with several carets there is no single
        # "the" cursor to keep on screen, and scrolling to whichever
        # one happens to be last in the list would yank the view around
        # every time Ctrl+D found a match further down.
        caret_rows = @body_editor.cursors.map { |c| @body_editor.visual_index_of(c.cursor, wrapped) || 0 }
        # A richtext note's colours come from its spans, not from
        # markdown tokens, so the whole tokenizer pass is skipped rather
        # than run and discarded -- and, more to the point, a stray `*`
        # in a richtext body is a literal asterisk, not emphasis.
        rich = @body_format == "richtext"
        line_tokens = rich ? [] of Array(RaylibWidgets::SyntaxHighlighter::Token) : body_line_tokens
        # The body pane drew every wrapped line unconditionally before
        # this session -- harmless with the demo seed's short bodies, a
        # real bug the moment a body actually grew past the window. Now
        # virtualised the same way the tree pane always was.
        @body_scroll.update(wrapped.size, body_visible_rows)
        @body_scroll.ensure_visible(caret_rows[0])
        wrapped.each_with_index do |wl, i|
          next if i < @body_scroll.offset || i >= @body_scroll.offset + body_visible_rows
          y = (i - @body_scroll.offset) * ROW_HEIGHT + body_text_top
          if @mode == Mode::EditBody
            # One caret per cursor, each measured against the actual
            # glyphs raylib is about to draw on the next line -- same
            # font, same size, same spacing, because both go through
            # `App#draw_text`/`#measure_text` -- not a flat px-per-char
            # guess. The UI font is proportional, and a flat divisor
            # drifted the cursor a full character or more out of
            # alignment with real text within a single short line.
            # Found by actually typing into the editor and looking at
            # the result, not by reading the math (see
            # `App#visual_column_for_pixel`, which does the same
            # measurement in the other direction for clicks). A second
            # caret computed any other way would drift against the
            # first, which is the same bug with an extra witness.
            @body_editor.cursors.each_with_index do |state, ci|
              next unless caret_rows[ci] == i
              caret_col = (state.cursor.col - wl.start_col).clamp(0, wl.text.size)
              caret_x = @body_pane_x + measure_text(wl.text[0, caret_col], @settings.font_size)
              Raylib.draw_rectangle(caret_x, y - 2, 2, ROW_HEIGHT, Raylib::BLACK)
            end
          end
          # One `draw_text` per coloured run rather than one per line --
          # markdown tokens for most notes, rich-text spans for a
          # richtext one. Both branches produce the same
          # `{from, to, colour}` shape so the placement arithmetic below
          # is written once: whatever decided the colour, a run is
          # positioned by measuring the segment's own prefix, the
          # identical call the caret above uses, so a coloured run and
          # the caret can never disagree about where a column is.
          runs = if rich
                   rich_segment_runs(wl)
                 else
                   token_runs(wl, line_tokens[wl.logical_row]).map do |(from, to, kind)|
                     {from, to, TOKEN_COLORS[kind]? || TOKEN_COLORS[:plain]}
                   end
                 end
          runs.each do |(from, to, color)|
            draw_text(wl.text[from...to],
              @body_pane_x + measure_text(wl.text[0, from], @settings.font_size),
              y, @settings.font_size, color)
          end
        end

        draw_rich_toolbar if rich_toolbar_visible?
      end

      # Tokens for every *logical* body line, in order.
      #
      # Computed for the whole buffer rather than only the visible rows,
      # and per logical line rather than per wrapped segment, because
      # both shortcuts are wrong for the same reason: a fenced code
      # block's state is carried between lines, so a run starting above
      # the scroll window still decides how the visible lines are
      # coloured, and a token that straddles a soft-wrap boundary only
      # exists if the tokenizer sees the unbroken line.
      private def body_line_tokens : Array(Array(RaylibWidgets::SyntaxHighlighter::Token))
        in_code_block = false
        (0...@body_editor.line_count).map do |row|
          result = RaylibWidgets::SyntaxHighlighter.tokenize(@body_editor.line(row), in_code_block)
          in_code_block = result.in_code_block
          result.tokens
        end
      end

      # `{from, to, kind}` runs covering one wrapped segment completely,
      # in segment-local columns, with the gaps between tokens filled in
      # as `:plain`. Complete coverage is the point: the draw loop walks
      # these instead of the segment text, so a gap would be text that
      # silently never got drawn.
      private def token_runs(wl : RaylibWidgets::TextEditor::WrappedLine,
                             tokens : Array(RaylibWidgets::SyntaxHighlighter::Token)) : Array({Int32, Int32, Symbol})
        runs = [] of {Int32, Int32, Symbol}
        seg_start = wl.start_col
        seg_end = seg_start + wl.text.size
        at = seg_start
        tokens.each do |token|
          # Tokens are line-wide; clip them to this segment, since a
          # soft wrap can cut one in half.
          next if token.end_col <= seg_start || token.start_col >= seg_end
          from = {token.start_col, seg_start}.max
          to = {token.end_col, seg_end}.min
          runs << {at - seg_start, from - seg_start, :plain} if from > at
          runs << {from - seg_start, to - seg_start, token.kind}
          at = to
        end
        runs << {at - seg_start, seg_end - seg_start, :plain} if at < seg_end
        runs
      end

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
      record StyledSpan, text : String, color : Raylib::Color, size : Int32

      # One laid-out line: its spans left to right, and the pixel indent
      # its left edge sits at within the body pane.
      record StyledLine, spans : Array(StyledSpan), indent : Int32

      # Draws already-laid-out structural lines, virtualised on exactly
      # the plain path's terms: same `@body_scroll`, same
      # `update(total, @visible_rows)`, same `ROW_HEIGHT` grid, same
      # `TEXT_TOP` origin. The one thing deliberately absent is
      # `ensure_visible` -- that call exists to keep the *caret* on
      # screen, and this path only ever runs in `Tree` mode, where there
      # is no caret. (It is also what makes the wheel actually scroll a
      # read-only body: in `Tree` mode the plain path re-pins the offset
      # to the cursor's line, which is always 0, every frame.)
      private def draw_structured(lines : Array(StyledLine)) : Nil
        @body_lines = lines.size
        @body_scroll.update(lines.size, body_visible_rows)
        lines.each_with_index do |line, i|
          next if i < @body_scroll.offset || i >= @body_scroll.offset + body_visible_rows
          y = (i - @body_scroll.offset) * ROW_HEIGHT + body_text_top
          x = @body_pane_x + line.indent
          line.spans.each do |span|
            draw_text(span.text, x, y, span.size, span.color)
            x += measure_text(span.text, span.size)
          end
        end
      end

      # The whole of a markdown body, laid out. A blank line between
      # top-level blocks, matching how the source itself reads and
      # keeping the line count roughly comparable to the raw view, so
      # toggling between the two doesn't jump the scroll position around.
      private def markdown_lines(source : String) : Array(StyledLine)
        lines = [] of StyledLine
        # `document` owns every node reached below it and frees the whole
        # tree the moment it becomes collectable (markdown.cr says so;
        # `Cmark::Node#finalize` is where). Nothing escapes this method
        # but Crystal `String`s, copied into the spans.
        document = Markdown.parse(source)
        Markdown.blocks(document).each_with_index do |block, i|
          lines << StyledLine.new([] of StyledSpan, 0) unless i.zero?
          append_block(lines, block, 0)
        end
        # Not decoration, and not defensive programming: `blocks` above
        # was `document`'s last *use*, which made the whole tree
        # collectable for the rest of the walk -- and it really was
        # collected mid-walk, freeing every node still being read. That
        # is a `#draw` running sixty times a second, so it allocated hard
        # enough to trigger a GC within seconds: "Invalid memory access
        # (signal 11)" while simply arrowing onto a markdown note in the
        # running app. Invisible to the render harness, which draws four
        # frames and exits. Found by actually driving the binary with
        # real X11 input, then pinned down by re-running it for 1500
        # frames. Reading `document` here is what keeps it live across
        # everything above.
        raise "burl: markdown document freed mid-walk" if document.type.none?
        lines
      end

      # One markdown block, appended to `lines` at `indent` pixels in.
      # Recursive, because lists and block quotes contain blocks.
      private def append_block(lines : Array(StyledLine), node : Cmark::Node, indent : Int32) : Nil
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
          node.literal.chomp('\n').split('\n').each do |code|
            lines << StyledLine.new([StyledSpan.new(code, MD_CODE, size)], indent + STRUCT_INDENT_PX)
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

      # A bulleted, ordered, or GFM task list. The marker sits at
      # `indent` and the item's own content is indented past it, so a
      # wrapped second line hangs under the text rather than under the
      # bullet, and a nested list steps in by exactly one marker width.
      private def append_list(lines : Array(StyledLine), list : Cmark::Node, indent : Int32) : Nil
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
      private def inline_spans(node : Cmark::Node, color : Raylib::Color, size : Int32) : Array(StyledSpan)
        spans = [] of StyledSpan
        append_inline(spans, node, color, size)
        spans
      end

      private def append_inline(spans : Array(StyledSpan), node : Cmark::Node,
                                color : Raylib::Color, size : Int32) : Nil
        node.children.each do |child|
          case
          when child.type.text?
            spans << StyledSpan.new(child.literal, color, size)
          when child.type.code?
            spans << StyledSpan.new(child.literal, MD_CODE, size)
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

      # A todo.txt body: one line per task, `Todotxt.parse` having
      # already dropped blank lines and stripped the structural prefixes.
      private def todotxt_lines(source : String) : Array(StyledLine)
        size = @settings.font_size
        lines = [] of StyledLine
        Todotxt.parse(source).each do |todo|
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
              current << StyledSpan.new(" ", span.color, span.size)
              x += gap
              pending = false
            end
            current << StyledSpan.new(token, span.color, span.size)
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
          if last && last.color == span.color && last.size == span.size
            merged[-1] = StyledSpan.new(last.text + span.text, last.color, last.size)
          else
            merged << span
          end
        end
        merged
      end

      # The insertion-line-and-highlighted-parent visual
      # docs/design/mockups.html frame 3 calls for: "a 1px insertion line
      # at the target depth, and the drop parent highlighted." Drawn
      # after the row loop so it sits on top of the dashed dragged row,
      # not under it. Silently skips whichever half has scrolled out of
      # the visible window -- nothing here auto-scrolls toward the drag
      # edge the way some editors do, so a target off-screen just isn't
      # drawn rather than drawn somewhere wrong.
      private def draw_drag_target(target : RaylibWidgets::TreeView::DropTarget(Note), scroll_offset : Int32) : Nil
        if parent_id = target.parent_id
          if idx = @tree.visible_rows.index { |r| r.item.id == parent_id }
            if idx >= scroll_offset && idx < scroll_offset + @visible_rows
              y = (idx - scroll_offset) * ROW_HEIGHT + TEXT_TOP - 2
              Raylib.draw_rectangle_lines(PANEL_X, y, @panel_w, ROW_HEIGHT, DRAG_LINE)
            end
          end
        end

        return unless target.line_row_index >= scroll_offset && target.line_row_index <= scroll_offset + @visible_rows
        line_y = (target.line_row_index - scroll_offset) * ROW_HEIGHT + TEXT_TOP - 2
        line_x = TEXT_X + target.depth * DEPTH_INDENT_PX
        Raylib.draw_line(line_x, line_y, PANEL_X + @panel_w, line_y, DRAG_LINE)
      end

      # The settings panel: a form of real raygui controls over what is
      # left of the old `PopupMenu` rows, both inside the tree pane so
      # their pixels stay within the "tree" region the manifest already
      # declares unconditionally -- no new region needed for it.
      #
      # **These controls are drawn and updated in the same call, because
      # that is what an immediate-mode control is.** `GuiCheckBox` reads
      # the mouse itself and writes through the pointer it is handed;
      # `GuiSpinner`'s own buttons are `GuiButton`s that fire as they
      # draw. So this method is not "the drawing half" of the three new
      # rows -- it is all of them, and `App#update_settings` deliberately
      # keeps its hands off any press that lands here (see its own note).
      #
      # The values are read out of `@settings` into locals every frame
      # and committed back through `App`'s `set_*!` methods only when
      # they actually changed. Locals rather than instance variables on
      # purpose: `@settings` stays the single source of truth, so there
      # is no second copy of a preference to fall out of step with the
      # file on disk -- `pointerof` on a local is exactly as much state
      # as a control needs to be handed for one frame.
      private def draw_settings_panel : Nil
        px, py, pw, _ = settings_panel_bounds
        # Deliberately the *closed* height, not `settings_panel_bounds`'
        # -- an open dropdown's list is meant to overhang the panel it
        # belongs to, and those bounds exist for the manifest's occlusion
        # bookkeeping, which has to account for the overhang even though
        # nothing paints a box around it.
        box_h = settings_form_h + @settings_menu.menu_bounds.h
        Raylib.draw_rectangle(px, py, pw, box_h, BACKGROUND)
        Raylib.draw_rectangle_lines(px, py, pw, box_h, Raylib::DARKGRAY)

        # raygui sizes its own text from a global style property rather
        # than from the font it was handed (`GuiSetFont` in raygui 4.0
        # leaves `TEXT_SIZE` at its 10px default -- read out of the
        # header, not assumed), so every control below would render in
        # 10px text next to 16px labels without this. Set per draw for
        # the same reason the rename box sets it per draw: the value can
        # change between any two frames.
        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        draw_settings_label("Font size", SETTINGS_ROW_FONT_SIZE)
        font_size = @settings.font_size
        Raygui.spinner(settings_control_bounds(SETTINGS_ROW_FONT_SIZE),
          Pointer(LibC::Char).null, pointerof(font_size),
          Settings::MIN_FONT_SIZE, Settings::MAX_FONT_SIZE, false)
        set_font_size!(font_size)

        draw_settings_label("Autosave (s)", SETTINGS_ROW_AUTOSAVE)
        interval = @settings.autosave_interval_seconds
        Raygui.spinner(settings_control_bounds(SETTINGS_ROW_AUTOSAVE),
          Pointer(LibC::Char).null, pointerof(interval),
          Settings::MIN_AUTOSAVE_INTERVAL_SECONDS, Settings::MAX_AUTOSAVE_INTERVAL_SECONDS, false)
        set_autosave_interval!(interval)

        draw_settings_label("Save on close", SETTINGS_ROW_SAVE_ON_CLOSE)
        save_on_close = @settings.save_on_close
        # `GuiCheckBox` returns 0 unconditionally in raygui 4.0 and
        # toggles through the pointer instead (checked in raygui.h, and
        # it is the sort of thing that would otherwise read as a
        # dead control) -- so the change is detected by comparing, not by
        # believing the return value.
        Raygui.check_box(settings_control_bounds(SETTINGS_ROW_SAVE_ON_CLOSE),
          Pointer(LibC::Char).null, pointerof(save_on_close))
        set_save_on_close!(save_on_close)

        draw_settings_label("Wrap at", SETTINGS_ROW_WRAP_AT)
        # The menu rows are drawn *before* the dropdown, so an open list
        # covers them instead of being covered by them. Nothing else in
        # the panel overlaps anything, and this is the only pair that
        # can, so the ordering lives here rather than in a z-index.
        draw_popup_entries(@settings_menu)
        draw_wrap_dropdown
      end

      # `Raygui.dropdown_box` takes one `;`-separated string of options
      # and an index into it -- not an array, and not one call per option
      # (checked against `GuiTextSplit(text, ';', ...)` in raygui.h; this
      # is burl's first dropdown, so there was no existing call site to
      # copy). It also does not remember whether it is open: `edit_mode`
      # goes *in* every frame, and a click asks the caller to flip it by
      # returning non-zero. That is what `@wrap_dropdown_open` is, and
      # why a checkbox needs no equivalent.
      #
      # The same non-zero return covers "clicked the closed box",
      # "picked an item" and "clicked away while open", so flipping the
      # flag on it is correct for all three: the first opens, the other
      # two close.
      private def draw_wrap_dropdown : Nil
        active = @settings.wrap_at_index
        clicked = Raygui.dropdown_box(settings_control_bounds(SETTINGS_ROW_WRAP_AT),
          Settings::WRAP_AT_LABELS.to_unsafe.as(Pointer(LibC::Char)),
          pointerof(active), @wrap_dropdown_open)
        set_wrap_at_index!(active)
        @wrap_dropdown_open = !@wrap_dropdown_open unless clicked.zero?
      end

      # A form row's label, in the app's own font at the panel's fixed
      # chrome size -- see `App::SETTINGS_LABEL_W` for why raygui is not
      # asked to draw these itself. Vertically centred against the
      # control beside it rather than against the row, so a label and its
      # control share a baseline.
      private def draw_settings_label(text : String, row : Int32) : Nil
        bounds = settings_control_bounds(row)
        draw_text(text, SETTINGS_PANEL_X + 6,
          bounds.y.to_i + (SETTINGS_CONTROL_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, Raylib::BLACK)
      end

      # --- the footer bar ---------------------------------------------

      FOOTER_LINE      = Raylib::LIGHTGRAY
      FOOTER_TEXT      = Raylib::DARKGRAY
      FOOTER_CHIP_OFF  = Raylib::GRAY
      FOOTER_CHIP_ON   = Raylib::BLACK
      # Horizontal padding inside a chip, and the gap between two of
      # them. Small: the pair is one control, not two buttons.
      FOOTER_CHIP_PAD = 4
      FOOTER_CHIP_GAP = 4

      # `☰` in the mockup, and it is not drawn here for the reason
      # `Burl::UI::Footer`'s own comment gives at length: the font atlas
      # holds raylib's default 95 ASCII glyphs and nothing else, so a
      # U+2630 TRIGRAM FOR HEAVEN would render as a tofu box. The word
      # is what the mockup puts beside the glyph anyway.
      FOOTER_MENU_LABEL = "menu"

      # The footer: a 1px rule, the system-menu trigger, the file details
      # (or the current operation's status line), the mode chips, and the
      # save state. Laid out from both ends -- the trigger is pinned
      # left, the save state right, the chips just inside it -- so the
      # zone that can be any length (the file details) is the one that
      # gets whatever is left and is truncated to fit.
      #
      # No filled background bar, unlike the mockup's grey strip: every
      # other surface in this app is `BACKGROUND` with 1px rules dividing
      # it (the pane divider is exactly this), and a filled bar here
      # would also make the render harness's "is the footer actually
      # drawn" ink check trivially true no matter what was in it.
      private def draw_footer : Nil
        y = footer_y
        Raylib.draw_line(0, y, @window_w, y, FOOTER_LINE)
        # Vertically centred by the same arithmetic the chips use, so
        # text and chip fills sit on one baseline.
        text_y = y + (FOOTER_H - FOOTER_FONT_SIZE) // 2

        draw_footer_menu_button

        save_text = footer_save_state
        save_x = @window_w - FOOTER_PAD - measure_text(save_text, FOOTER_FONT_SIZE)
        draw_text(save_text, save_x, text_y, FOOTER_FONT_SIZE, FOOTER_TEXT)

        chips = Footer.chips(mode_chip)
        widths = chips.map { |(label, _)| measure_text(label, FOOTER_FONT_SIZE) + 2 * FOOTER_CHIP_PAD }
        chips_x = save_x - FOOTER_PAD - (widths.sum + (chips.size - 1) * FOOTER_CHIP_GAP)
        x = chips_x
        chips.each_with_index do |(label, lit), i|
          # A filled band for the active chip rather than an outlined box
          # for both: `draw_rectangle_lines` is the thin primitive
          # HANDOFF.md records rasterising differently between hardware
          # GL and llvmpipe, and the filled selection band is already
          # this app's word for "this is the active one" everywhere else.
          Raylib.draw_rectangle(x, y + 2, widths[i], FOOTER_H - 4, HIGHLIGHT) if lit
          draw_text(label, x + FOOTER_CHIP_PAD, text_y, FOOTER_FONT_SIZE,
            lit ? FOOTER_CHIP_ON : FOOTER_CHIP_OFF)
          x += widths[i] + FOOTER_CHIP_GAP
        end

        _, _, menu_w, _ = footer_menu_bounds
        file_x = menu_w + FOOTER_PAD
        file_text = Footer.truncate(footer_file_details, chips_x - FOOTER_PAD - file_x) do |s|
          measure_text(s, FOOTER_FONT_SIZE)
        end
        draw_text(file_text, file_x, text_y, FOOTER_FONT_SIZE, FOOTER_TEXT)

        # Recorded as drawn, for `#write_manifest` -- the truncated
        # string, not the one that was asked for, on the same "the
        # manifest cannot disagree with the pixels" contract
        # `@drawn_rows` keeps.
        @footer_file_text = file_text
        @footer_save_text = save_text
        @footer_chip = mode_chip
      end

      # The system-menu trigger: a real `Raygui.button`, not a hand-drawn
      # rectangle with a label on it.
      #
      # raygui is a live, already-font-synced dependency here
      # (`Fonts.load` calls `GuiSetFont`; the rename row is a real
      # `Raygui.text_box`), and a menu trigger is the single most stock
      # control there is -- reimplementing its border, its hover state
      # and its press state by hand would be inventing a worse copy of
      # something already linked in.
      #
      # Being immediate-mode, it is its own hit test: raygui reports the
      # click from inside this draw call, and it fires on *release*
      # inside the bounds. That is why `#handle_tree_mouse`'s press half
      # needs no footer case beyond the `tree_item_at` guard -- and why
      # this dispatches through `@actions` by name like every other
      # clickable thing in the app rather than calling anything directly.
      #
      # It toggles rather than only opening, because a menu button that
      # cannot close its own menu is a menu button people click twice.
      # `#update_file_menu` deliberately ignores presses inside these
      # bounds so that its click-away path and this toggle do not both
      # fire on the same gesture (close, then immediately reopen).
      private def draw_footer_menu_button : Nil
        x, y, w, h = footer_menu_bounds
        # raygui sizes its own text from a global style property rather
        # than from the font it was handed, and that default is 10px --
        # the same trap `#draw`'s rename box documents. Set per draw
        # because the rename box sets it to a different value on any
        # frame it draws.
        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, FOOTER_FONT_SIZE)
        bounds = Raylib::Rectangle.new(x: x.to_f32, y: y.to_f32,
          width: w.to_f32, height: h.to_f32)
        return if Raygui.button(bounds, FOOTER_MENU_LABEL) == 0
        # Drawn in every mode -- the footer is chrome, and a trigger that
        # vanished while a panel was open would read as the app losing
        # its menu -- but inert in the two modes that own input with
        # something unfinished in hand: the "Open database" browser
        # (which has no click-away dismissal, so this would open a menu
        # *over* a live modal) and an in-progress rename (where it would
        # silently discard the typed title). Stated as an exclusion
        # rather than as a list of the modes where it *does* work, so a
        # mode added later defaults to working -- HANDOFF.md's own
        # lesson from the `== Mode::Tree` check that stopped being true
        # the moment three more modes existed.
        return if @mode == Mode::OpenDatabase || @mode == Mode::Rename
        @actions[@mode == Mode::FileMenu ? "escape" : "file-menu"].call
      end

      # Both `PopupMenu` consumers draw identically -- a `BACKGROUND` box,
      # a border, one label per entry -- so this is that drawing, once.
      # The `BACKGROUND` fill is load-bearing beyond looks: it means a
      # panel over the tree adds no ink of its own where a row's text
      # used to be, which is why the settings panel (and now the File
      # dropdown) need no occlusion handling the way the file browser
      # does.
      private def draw_popup_menu(menu : RaylibWidgets::PopupMenu) : Nil
        bounds = menu.menu_bounds
        Raylib.draw_rectangle(bounds.x, bounds.y, bounds.w, bounds.h, BACKGROUND)
        Raylib.draw_rectangle_lines(bounds.x, bounds.y, bounds.w, bounds.h, Raylib::DARKGRAY)
        draw_popup_entries(menu)
      end

      # The labels alone, without the box around them -- split out
      # because the settings panel draws one box for the form block and
      # the menu together, and would otherwise paint a second border
      # through the middle of itself.
      private def draw_popup_entries(menu : RaylibWidgets::PopupMenu) : Nil
        menu.entries.each_with_index do |entry, i|
          b = menu.bounds_for(i)
          draw_text(entry.label, b.x + 6, b.y + 3, MENU_FONT_SIZE, Raylib::BLACK)
        end
      end
    end
  end
end
