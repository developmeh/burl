require "./app"

module Burl
  module UI
    # Drawing, split from `app.cr`'s state/input into its own file --
    # reopens `App` rather than taking it as a parameter, since every
    # value here (`@tree`, `@mode`, `@tree_pane_width`, ...) is instance
    # state `#update` (in `app.cr`) just finished computing for this
    # exact frame.
    #
    # What is left here after the per-concern splits is the frame's
    # *composition*: `#draw`'s top-level dispatch (the tree pane, then
    # each overlay, then the body pane, the footer, and the file browser
    # last), the tree rows themselves and their `DrawnRow` ground truth,
    # the occlusion bookkeeping every overlay shares, and the `PopupMenu`
    # drawing all three menu consumers share. The per-concern drawing lives
    # with its concern: `app_body.cr` (the body pane),
    # `app_structured_view.cr` (the read-only views' layout engine, fed
    # by `app_markdown.cr` and `app_todotxt.cr`),
    # `app_settings.cr` (the settings panel), `app_footer.cr` (the
    # footer bar), `app_rich_text.cr` (the rich-text toolbar).
    class App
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
        # The outline column has exactly four possible contents, and
        # this is where that is decided: the tree; while `Mode::Find` is
        # up, the query field, the scope chips and the results
        # (`app_find.cr`, mockup rev 2 frame 4); and while `Mode::Tasks`
        # is up, the task list and its tag chips (`app_tasks.cr`, #180).
        # Both of the latter are a *replacement*, not an
        # overlay, which is why they are branches here rather than another
        # `draw_*_if_mode` line below beside the three panels that float
        # over the tree: the rows underneath are not drawn at all, so
        # there is nothing for the manifest to call `occluded`.
        #
        # Everything after it is unconditional and unchanged -- the
        # divider, the overlays, the body pane, the footer -- because
        # find takes the column, not the window. That is also why the
        # tree's own drawing moved into a method of its own rather than
        # this becoming an early `return` with a copy of the tail after
        # it: two copies of the composition is exactly the kind of drift
        # that leaves one mode missing the footer.
        if @mode == Mode::Find
          draw_find_panel
        elsif @mode == Mode::Tasks
          # #180's aggregate, on exactly the terms above: a *replacement*
          # for the column's contents, not an overlay, so it is a second
          # arm of this one branch rather than another `draw_*_if_mode`
          # line below. Everything after it -- the divider, the overlays,
          # the body pane, the footer -- is untouched, which is the whole
          # reason the branch is here and not an early return with a copy
          # of the tail after it.
          draw_tasks_panel
        elsif @mode == Mode::Dictionary
          # #252's word list, the column's fourth possible occupant and
          # a third arm of this one branch on exactly the terms above.
          # The comment two blocks up said the column has "exactly three
          # possible contents"; it has four, and the count is the only
          # part of that paragraph this changes.
          draw_dictionary_panel
        else
          # Clipped to the outline column, for the same reason the body
          # pane below is clipped to its own -- and it is the same bug,
          # found from the other side of the divider. A row's title is
          # drawn at its full length, with nothing anywhere measuring it
          # against the column it has to fit in, so a note named longer
          # than the pane is wide ran straight over the divider and into
          # the body pane's text. Whoever drew last won, which for a
          # title is the body: the overshoot did not even reliably
          # paint, it interleaved.
          #
          # A scissor rather than a truncation with an ellipsis, because
          # those are different features: this one is about ink staying
          # inside its pane and costs nothing to be sure of, and the
          # ellipsis is a decision about *what the user reads* on a row
          # too narrow for its title -- which also has to answer the
          # rename field, the hit test, and what `#measure_text` means
          # afterwards. The splitter makes the column wider, which is
          # the affordance that already exists for reading the rest.
          #
          # The rectangle is exactly the one `app_manifest.cr` emits as
          # the `"tree"` region, so that region stays a true statement
          # about where this pass's ink can be rather than an
          # approximate one.
          Raylib.begin_scissor_mode(0, 0, @tree_pane_width, content_h)
          draw_tree_column
          Raylib.end_scissor_mode
          # With no rows at all, the loop above drew nothing and the body
          # pane below will draw nothing either (there is no selection to
          # show a body for) -- so both panes get their placeholder
          # instead. See `app_empty_state.cr`; `app_manifest.cr` declares
          # the region the right-hand half draws into on the same
          # condition.
          #
          # Gated on the same `@mode != Mode::Find` the manifest's own
          # region declaration uses, not just on `empty_tree?`: a
          # database with zero notes can still have Find open (nothing
          # stops Ctrl+F), and that column is the find panel's, already
          # showing its own "no results yet" state -- drawing the
          # outline's placeholder text underneath/instead would be
          # asserting two different things occupy the same pixels.
          #
          # Outside the scissor above, and it has to be: this is the one
          # thing in this branch that is *not* the outline column's ink.
          # `#draw_empty_state` is two halves -- `#draw_empty_outline` in
          # the tree pane and `#draw_empty_body` in the body pane -- so
          # clipping it to the tree throws the right-hand half away
          # entirely. Caught by the harness rather than by reading: with
          # it inside, `empty-state` failed its own `ink ratio` rule at
          # 0.0 and 393 pixels differed from the golden.
          draw_empty_state if empty_tree?
        end

        # Stops at the footer's top edge, not the window's: the footer is
        # one bar across the whole width (mockup rev 2), so a divider
        # running through it would cut it in three.
        Raylib.draw_line(@tree_pane_width, 0, @tree_pane_width, content_h, Raylib::LIGHTGRAY)

        # All three overlays draw here, before the body pane, which costs
        # nothing in z-order: all live inside the tree pane, and the body
        # pane starts on the far side of the divider. Each is gated on
        # its own mode: nothing here owes a toolkit a per-frame teardown
        # that would force an unconditional draw (ADR-0018).
        draw_settings_panel if @mode == Mode::Settings
        # #166's editor, in the tree pane and gated on its own mode the
        # same way. Inside the tree pane rather than over the body,
        # which is the whole design: the note beside it is the live
        # preview (`app_theme_editor.cr`).
        draw_theme_editor if @mode == Mode::ThemeEditor
        # #149's resolver, same gating and the same pane. Drawn after
        # the theme editor purely to keep this list in the order the
        # modes were added; the two can never be open at once.
        draw_conflicts if @mode == Mode::Conflicts
        # ADR-0027 (#215): the editable three-way diff a `Conflicts` row's
        # "Edit..." opens. Drawn after `#draw_conflicts` for the same
        # "list order matches when each mode was added" reason as
        # everything above it -- the two are mutually exclusive (this
        # mode leaves back to `Conflicts`, never overlaps it), so ordering
        # between them is arbitrary and this just picks one.
        draw_merge_editor if @mode == Mode::MergeEditor
        draw_context_menu if @mode == Mode::ContextMenu
        draw_file_menu if @mode == Mode::FileMenu

        # Clipped to its own pane, which it never was before there was
        # anything to its right: the wrap column count is an *average*
        # glyph width (see `#update`), so a line of unusually wide
        # characters can measure a little past `@body_pane_width`. That
        # overshoot used to run off the right edge of the window, where
        # nothing could see it; with the CONTEXT column there it would
        # paint over a backlink instead. One scissor rectangle is the
        # cheap, exact fix -- and it is what makes the "body" region in
        # `app_manifest.cr` a true statement about where the body pane's
        # pixels can be rather than an approximate one.
        Raylib.begin_scissor_mode(@body_pane_x, 0, @body_pane_width, content_h)
        draw_body_pane
        # Inside the same scissor, and after the text it floats over
        # (ticket #41). The scissor rectangle *is* the "body" region
        # `app_manifest.cr` declares, so a dropdown anchored near the
        # pane's edge is clipped rather than becoming ink outside a
        # declared region -- which fails every render scenario at once.
        draw_link_picker
        # The spell menu (#115), inside the same scissor and for the
        # identical reason the link picker is: it is anchored under a
        # pointer that may be near the pane's right edge, and the scissor
        # rectangle is what makes the "body" region a true statement
        # about where these pixels can land.
        draw_spell_menu if @mode == Mode::SpellMenu
        Raylib.end_scissor_mode

        # The third column, after the body pane it now bounds and before
        # the footer that bounds them both.
        draw_context_pane

        # After both panes and all three overlays, and before the file
        # browser: the footer owns pixels no other surface is allowed
        # into (every region above it now stops at `content_h`), so
        # z-order against them is moot -- but it contains a live
        # `Raygui.button`, and drawing that last is what keeps a menu
        # opened from it from being painted over on the frame it opens.
        draw_footer

        # The file browser last, on top of everything above -- it is the
        # one modal that crosses both panes, and it is the reason the body
        # pane moved into its own method: this used to end with an early
        # `return`, which would have left the browser drawing *underneath*
        # the body text it overlaps. Since ticket #71 the panel is burl's
        # own drawing, so the ordering here is plain z-order and nothing
        # else.
        draw_file_browser
      end

      # The outline column's ordinary contents: the tree's virtualised
      # rows, their selection band, and the drag-to-reparent visual.
      # Split out of `#draw` when find-as-you-type gave that column a
      # second thing it can be -- see the branch above.
      private def draw_tree_column : Nil
        rows = @tree.visible_rows
        selected = @tree.selected
        # A modal panel drawn on top of the tree (currently only the file
        # browser -- the settings panel paints itself in `Palette.background` and
        # so hides nothing the render rules can see). Rows underneath it
        # are still *drawn*, they are simply invisible afterwards, and the
        # manifest has to say so or the rules will fail them for having no
        # ink of their own. See `rendered_as` below.
        overlay = modal_overlay_bounds
        # Keep the selected row inside the visible window -- the
        # "virtualised" half of D2, delegated to `Scrollbar#follow`
        # rather than hand-rolled. `update` first so a resize or an edit
        # that changed the row count re-clamps `tree_scroll.offset`
        # before anything reads it this frame.
        #
        # `follow` rather than `ensure_visible` since ticket #75: this
        # runs in the *draw* pass, after `#handle_tree_mouse` has already
        # turned the wheel in the update pass, so pinning the offset to
        # the selection unconditionally undid the wheel on the same frame
        # and the tree's mouse read as dead. `Scrollbar` owns that
        # arbitration now (see `follow`), which is why nothing else here
        # changed.
        @tree_scroll.update(rows.size, @visible_rows)
        @tree_scroll.follow(selected)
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
            draw_rename_field(y)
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
      # Every one of them is listed, not just the file browser, even
      # though the
      # `PopupMenu` panels fill themselves with `Palette.background` and the
      # settings panel is narrow enough that row text still peeks out
      # from under it today. "A panel is drawn over this row, so the
      # row's own ink rules don't apply to it" is either true of a
      # covering panel or it isn't; making it depend on which panel, or
      # on how wide the text under it happens to be, is how a rule
      # quietly stops meaning anything.
      #
      # `ContextMenu` was the one mode with no arm here, and never had
      # one (ticket #73). The gap did not show up as a failure, it showed
      # up as a scenario written around it: `context-menu-open` opens the
      # menu low on the *last* row and says so in its comment, because a
      # menu laid over a row's text would have been asserted to be that
      # row's own ink. It is also the overlay most likely to land on a
      # row, being the only one whose position the user chooses -- it
      # opens under the pointer, and the pointer was on a row.
      private def modal_overlay_bounds : Tuple(Int32, Int32, Int32, Int32)?
        modal_overlay.try &.last
      end

      # The same answer with the panel's name on it, for
      # `#write_manifest` (#191, #256).
      #
      # One `case` producing both rather than a second one producing the
      # name: the render suite now fails a frame whose overlay does not
      # fit above the footer, and an overlay the manifest forgot to name
      # is an overlay that rule cannot see. Two case statements is one
      # arm short of exactly that, which is the shape `ContextMenu`'s
      # missing arm above already took once.
      #
      # The names are the ones `#write_manifest` already declares its
      # regions under, so a `.rules` file naming `settings_panel` and a
      # failure naming `settings_panel` are talking about the same box.
      private def modal_overlay : Tuple(String, Tuple(Int32, Int32, Int32, Int32))?
        case @mode
        when Mode::FileBrowser
          {"file_browser", file_browser_bounds}
        when Mode::FileMenu
          {"file_menu", popup_bounds(@file_menu)}
        when Mode::ContextMenu
          {"context_menu", popup_bounds(@context_menu)}
        when Mode::SpellMenu
          {"spell_menu", popup_bounds(@spell_menu)}
        when Mode::Settings
          # Not `popup_bounds(@settings_menu)` any more: the menu is now
          # only the bottom strip of a panel that also holds four rows of
          # controls above it and, while it is open, a dropdown list
          # below. See `App#settings_panel_bounds`.
          {"settings_panel", settings_panel_bounds}
        when Mode::Conflicts
          # A fixed box with nothing overhanging it, so like the theme
          # editor and unlike the settings panel it needs no open-list
          # arithmetic.
          {"conflict_panel", conflict_panel_bounds}
        when Mode::MergeEditor
          # :ditto: -- ADR-0027 (#215).
          {"merge_editor_panel", merge_editor_panel_bounds}
        when Mode::ThemeEditor
          # A fixed box with nothing overhanging it -- there is no
          # dropdown in this panel -- so unlike the settings arm above
          # it needs no open-list arithmetic.
          {"theme_editor", theme_panel_bounds}
        end
      end

      private def popup_bounds(menu : RaylibWidgets::PopupMenu) : Tuple(Int32, Int32, Int32, Int32)
        b = menu.menu_bounds
        {b.x, b.y, b.w, b.h}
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

      # Both `PopupMenu` consumers draw identically -- a `Palette.background` box,
      # a border, one label per entry -- so this is that drawing, once.
      # The `Palette.background` fill is load-bearing beyond looks: it means a
      # panel over the tree adds no ink of its own where a row's text
      # used to be, which is why the settings panel (and now the File
      # dropdown) need no occlusion handling the way the file browser
      # does.
      # The in-place rename editor over the selected row: a border, the
      # title, a selection block behind whatever part of it is selected,
      # and a caret. Since #188 that is a real range rather than
      # all-or-nothing, and the drawing of all three is
      # `#draw_line_edit` below.
      #
      # **No longer a `Raygui.text_box`.** It was one until double-click
      # rename needed the title to arrive selected, and raygui's box has
      # no way to express that -- it owns its own keyboard handling, does
      # its editing inside its own draw call, and exposes neither a
      # selection nor a caret position to set. `app_find.cr`'s
      # `#draw_find_field` had already made exactly this argument and
      # hand-rolled its own field for it; the comment there says "none of
      # that applies to the rename row, which is why raygui is still
      # right there," and that stopped being true the moment this row
      # needed a selection. So it is drawn the way find's field is,
      # sharing its constants rather than inventing a parallel set.
      #
      # Two things fall out that are worth more than the selection
      # itself. Typing here now goes through `#type_char` like every
      # other typed character in the app, so `"type:"` reaches this field
      # and a render scenario can photograph a rename *in progress* --
      # the old box could only ever be photographed pre-filled, which
      # `#draw_find_field` calls out by name. And it is one raygui call
      # site fewer (ticket #12).
      private def draw_rename_field(y : Int32) : Nil
        w = @tree_pane_width - TEXT_X - 10
        Raylib.draw_rectangle(TEXT_X, y - 2, w, ROW_HEIGHT, RENAME_FIELD_BG)
        Raylib.draw_rectangle_lines(TEXT_X, y - 2, w, ROW_HEIGHT, FIND_BORDER)
        # The band is taller than the glyphs and starts a pixel above
        # them, which is this row's own geometry rather than the default
        # `#draw_line_edit` uses -- the field is a whole tree row here,
        # not a box drawn around one line of text.
        draw_line_edit(@rename_field, TEXT_X + 4, y, @settings.font_size,
          band_y: y - 1, band_h: ROW_HEIGHT - 2)
      end

      # A `RaylibWidgets::LineEdit` on screen: the selection behind the
      # text, the text, and the caret over it (#188). The one place all
      # three hand-built fields are drawn, which is what stops them
      # looking like three different controls now that all three have
      # something to say about a caret and a selection.
      #
      # The selection is drawn *behind* the text and only as wide as the
      # characters it covers. A full-width band would read as "this row
      # is highlighted" -- which, in the rename row, every selected row
      # already is -- rather than "these characters are selected", and
      # the difference between those two is the entire message the field
      # has to get across before the next keystroke replaces them.
      #
      # Both ends of the band are measured as *prefixes of the whole
      # string*, never as the width of the selected slice. Raylib rounds
      # every measurement to whole pixels, so a string's width is not
      # the sum of its pieces' widths (HANDOFF has the eleven goldens
      # that proved it), and a band measured from the slice would drift
      # away from the glyphs it is meant to sit under by a pixel per
      # rounding. Two prefix measurements subtract exactly.
      private def draw_line_edit(field : RaylibWidgets::LineEdit, x : Int32, y : Int32,
                                 font_size : Int32,
                                 band_y : Int32? = nil, band_h : Int32? = nil) : Nil
        if r = field.selection_range
          x0 = x + measure_prefix(field, r[0], font_size)
          x1 = x + measure_prefix(field, r[1], font_size)
          Raylib.draw_rectangle(x0, band_y || y, x1 - x0, band_h || font_size, HIGHLIGHT)
        end
        draw_text(field.text, x, y, font_size, Raylib::BLACK)
        Raylib.draw_rectangle(line_edit_caret_x(field, x, font_size), y,
          FIND_CARET_W, font_size, FIND_CARET)
      end

      # Where the caret sits, for a caller that needs it for something
      # other than drawing the caret -- the find field pushes its
      # placeholder past it (`#draw_find_field`).
      #
      # The caret sits in the two-pixel gap beside the boundary it marks:
      # *after* the preceding glyph when there is one, and *before* the
      # following glyph when there is not. The second half is why index
      # 0 is its own branch -- `prefix + 2` there is two pixels into the
      # first character rather than in front of it, and the caret draws
      # a black bar down the middle of it. That is precisely the failure
      # `#draw_find_field`'s placeholder comment records ("a placeholder
      # starting there put a black bar through its first letter"),
      # reached from the only direction that field could reach it before
      # #188 gave it a Home key.
      #
      # Two pixels left of the text inset is still inside every one of
      # the three boxes: find's border is at `PANEL_X` (4) with text at
      # 10, the rename row's at `TEXT_X` (10) with text at 14, and the
      # hex field's at its panel inset with text four past it.
      private def line_edit_caret_x(field : RaylibWidgets::LineEdit, x : Int32,
                                    font_size : Int32) : Int32
        return x - FIND_CARET_W if field.caret <= 0
        x + measure_prefix(field, field.caret, font_size) + 2
      end

      # `measure_text` of a prefix, short-circuited at zero characters.
      # Not defensiveness: `MeasureTextEx` on an empty string is one
      # more thing that would have to be true for the caret to stay put
      # at the left inset of an empty field, and it costs one comparison
      # to not depend on it.
      private def measure_prefix(field : RaylibWidgets::LineEdit, n : Int32,
                                 font_size : Int32) : Int32
        return 0 if n <= 0
        measure_text(field.prefix(n), font_size)
      end

      private def draw_popup_menu(menu : RaylibWidgets::PopupMenu) : Nil
        bounds = menu.menu_bounds
        Raylib.draw_rectangle(bounds.x, bounds.y, bounds.w, bounds.h, Palette.background)
        Raylib.draw_rectangle_lines(bounds.x, bounds.y, bounds.w, bounds.h, Raylib::DARKGRAY)
        draw_popup_entries(menu)
      end

      # The labels alone, without the box around them -- split out
      # because the settings panel draws one box for the form block and
      # the menu together, and would otherwise paint a second border
      # through the middle of itself.
      #
      # A non-clickable entry (`PopupMenu::Entry.heading` -- the context
      # menu's `Format:`) is drawn in the border's grey rather than
      # black. That is the only thing distinguishing it from the rows
      # around it, because this menu gives an entry no chrome of its own
      # to withhold: every row is text on the panel's one background.
      # Without it a header would be indistinguishable from a verb that
      # happens to do nothing when clicked.
      private def draw_popup_entries(menu : RaylibWidgets::PopupMenu) : Nil
        menu.entries.each_with_index do |entry, i|
          b = menu.bounds_for(i)
          colour = entry.clickable ? Raylib::BLACK : Raylib::DARKGRAY
          draw_text(entry.label, b.x + 6, b.y + 3, MENU_FONT_SIZE, colour)
        end
      end
    end
  end
end
