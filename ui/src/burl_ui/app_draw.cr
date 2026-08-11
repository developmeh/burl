require "./app"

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

        Raylib.draw_line(@tree_pane_width, 0, @tree_pane_width, @window_h, Raylib::LIGHTGRAY)

        draw_settings_menu if @mode == Mode::Settings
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
          popup_bounds(@settings_menu)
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

        wrapped = @body_editor.wrapped_lines(@body_wrap_columns)
        @body_lines = wrapped.size
        # One visual row per caret. The *primary* (index 0) is what the
        # viewport follows: with several carets there is no single
        # "the" cursor to keep on screen, and scrolling to whichever
        # one happens to be last in the list would yank the view around
        # every time Ctrl+D found a match further down.
        caret_rows = @body_editor.cursors.map { |c| @body_editor.visual_index_of(c.cursor, wrapped) || 0 }
        line_tokens = body_line_tokens
        # The body pane drew every wrapped line unconditionally before
        # this session -- harmless with the demo seed's short bodies, a
        # real bug the moment a body actually grew past the window. Now
        # virtualised the same way the tree pane always was.
        @body_scroll.update(wrapped.size, @visible_rows)
        @body_scroll.ensure_visible(caret_rows[0])
        wrapped.each_with_index do |wl, i|
          next if i < @body_scroll.offset || i >= @body_scroll.offset + @visible_rows
          y = (i - @body_scroll.offset) * ROW_HEIGHT + TEXT_TOP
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
          # One `draw_text` per syntax token rather than one per line.
          # Each run is positioned by measuring the segment's own prefix,
          # the identical call the caret above uses, so a coloured run
          # and the caret can never disagree about where a column is.
          token_runs(wl, line_tokens[wl.logical_row]).each do |run|
            from, to, kind = run
            draw_text(wl.text[from...to],
              @body_pane_x + measure_text(wl.text[0, from], @settings.font_size),
              y, @settings.font_size, TOKEN_COLORS[kind]? || TOKEN_COLORS[:plain])
          end
        end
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

      # The settings panel: a plain box at `@settings_menu`'s own
      # geometry (`App#refresh_settings_menu` is what keeps its entries
      # current), positioned inside the tree pane so its pixels stay
      # within the "tree" region the manifest already declares
      # unconditionally -- no new region needed for it.
      private def draw_settings_menu : Nil
        draw_popup_menu(@settings_menu)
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
        menu.entries.each_with_index do |entry, i|
          b = menu.bounds_for(i)
          draw_text(entry.label, b.x + 6, b.y + 3, MENU_FONT_SIZE, Raylib::BLACK)
        end
      end
    end
  end
end
