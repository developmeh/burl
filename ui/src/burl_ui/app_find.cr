require "raylib-cr"
require "./app"
require "./find"

module Burl
  module UI
    # Find-as-you-type, whole: the query field's geometry, the scope
    # chips, the results list that takes the outline column's place while
    # `Mode::Find` is up, `#update_find`, and the drawing. Split out of
    # `app.cr`/`app_draw.cr` on the pattern `app_settings.cr` and
    # `app_footer.cr` set, and for the same reason both give: state,
    # update and draw here are all about one surface nothing else owns,
    # and splitting a concern by *kind* across two large files is what
    # made every one of them expensive to read.
    #
    # It has a sibling since ticket #180: `app_tasks.cr` is the
    # top-level task list, and it takes this file's shape whole --
    # replacing the column rather than floating over it, a chip row it
    # cycles with Tab, a virtualised list through `#each_visible_list_row`
    # below, `TreeView#reveal` on the selection, and a raylib-free half
    # of its own. Where the two diverge is stated there; what is worth
    # knowing here is that `#stepped_selection` and
    # `#each_visible_list_row` now have three callers rather than two.
    #
    # The raylib-free half already lives elsewhere: `find.cr` holds the
    # scope enum, the search dispatch and the TITLES/BODY grouping
    # (`Find.run`, `Find.build`, `Find.header`), and is specced against a
    # real `.burl` with no window.
    #
    # What deliberately stays behind, and where:
    #   - `app.cr` keeps the ivars (`@find_field`, `@find_scope`,
    #     `@find_results`, `@find_selected`, `@find_scroll`) in
    #     `initialize` (Crystal rejects indirect initialization), keeps
    #     `Mode::Find` in the enum, keeps the `"find"`/`"find-up"`/
    #     `"find-down"`/`"find-open"`/`"find-scope-next"` entries in
    #     `build_actions` -- the caret's verbs are the shared
    #     `"field-*"` ones (#188, `app_text_field.cr`) -- that table
    #     staying whole in one findable place is the "no back door" rule
    #     itself -- and keeps `Ctrl/Cmd+F` beside the other accelerator
    #     bindings in `#update_tree`.
    #   - the `"escape"` action (`app_actions_modes.cr`) is the one way
    #     out, with a branch per mode rather than a second dismissal
    #     mechanism per overlay.
    #   - `app.cr` keeps `#handle_click`, the one router that decides
    #     which surface a click belongs to; it gains a `Mode::Find` arm
    #     rather than this file growing a second mouse entry point.
    #   - `app_body.cr` keeps `#type_char`: one typed character has one
    #     destination-deciding method for the whole app, and Find is now
    #     its second destination.
    #   - `app_draw.cr` keeps `#draw`'s composition, which chooses
    #     between the tree rows and this panel.
    class App
      # Find-as-you-type (docs/design/mockups.html rev 2, frame 4): while
      # `Mode::Find` is up, the outline column's *contents* are replaced
      # by a query field, three scope chips and the results -- the column
      # itself, the divider, the body pane and the footer are all
      # untouched. That is the mockup's own framing ("results are a tree
      # too"), and it is why nothing here needs new geometry outside the
      # tree pane or a new render-harness region: every pixel below
      # lands inside the "tree" region `app_manifest.cr` already declares
      # unconditionally.
      #
      # The header line (`RESULTS - 6`), one row tall, where the tree's
      # first row would be.
      FIND_HEADER_H = ROW_HEIGHT
      # The query field's box. Taller than a row: it is a control with a
      # border, not a line of text.
      FIND_FIELD_H = 24
      # The chip row, and the air above and below each block. Small: the
      # three chips are one control, not three buttons.
      FIND_CHIP_H   = 20
      FIND_CHIP_PAD =  6
      FIND_CHIP_GAP =  4
      FIND_GAP      =  6
      # Left inset for everything in the panel, matching the tree rows'
      # own `TEXT_X` so the results sit in the same column the outline
      # they replaced did.
      FIND_TEXT_X = TEXT_X
      # The query caret, the same 2px bar the body editor draws.
      FIND_CARET_W = 2

      # How long a query may get (ticket #16). Typing has never needed a
      # cap -- a human hand is its own bound -- but a paste has no bound
      # at all, and a clipboard is routinely a whole document: the query
      # is re-measured with `measure_text` and drawn every frame and
      # re-run against FTS5 on every change, none of which should be
      # asked to carry a megabyte because someone hit Ctrl+V in the
      # wrong box. Deliberately the same number as `RENAME_MAX_CHARS`
      # rather than a second opinion: these are the app's two one-line
      # fields, and there is no reason for them to disagree about how
      # long "one line" is.
      FIND_QUERY_MAX_CHARS = RENAME_MAX_CHARS

      private def find_label_color : Raylib::Color
        Chrome.hint
      end

      private def find_border_color : Raylib::Color
        Chrome.border
      end

      private def find_caret_color : Raylib::Color
        Chrome.ink
      end

      private def find_chip_off_color : Raylib::Color
        Chrome.hint
      end

      private def find_chip_on_color : Raylib::Color
        Chrome.ink
      end

      # `esc ↩` in the mockup's header. ASCII, for the reason
      # `Burl::UI::Footer`'s own comment gives at length: U+21A9 is not in
      # `Fonts::CODEPOINTS`, so it would draw as `?`.
      FIND_HINT = "esc  enter"

      # --- geometry ----------------------------------------------------
      #
      # Methods rather than ivars recomputed in `#update`, like
      # `#content_h`/`#footer_y`: all of these are pure functions of
      # `PANEL_Y`/`@panel_h`, so there is no frame in which they can be
      # stale -- including the frames before the first `#update` runs at
      # all, which is where `#run_script`'s `click:x:y` steps read them
      # from.

      def find_field_y : Int32
        PANEL_Y + FIND_HEADER_H
      end

      def find_chips_y : Int32
        find_field_y + FIND_FIELD_H + FIND_GAP
      end

      # Where the first result row's text baseline sits.
      def find_list_top : Int32
        find_chips_y + FIND_CHIP_H + FIND_GAP
      end

      # How many result rows fit between the chips and the bottom of the
      # panel `app_manifest.cr` declares.
      #
      # Bounded by `@panel_h`, not by `content_h`, and that is the render
      # harness's rule rather than taste: every drawn row is checked to
      # be *inside the panel* (`rules.cr`'s "row N is inside the panel"),
      # so a list that ran to the footer's edge would fail every find
      # scenario at once on its last row.
      def find_visible_rows : Int32
        {(PANEL_Y + @panel_h - find_list_top) // ROW_HEIGHT, 1}.max
      end

      # One scope chip's box, in chip order. Widths are measured rather
      # than fixed because the labels are three different lengths
      # (`all`/`.re`/`tree`) in a proportional font -- the same reason
      # `Footer.truncate` takes a measuring block.
      def find_chip_bounds(index : Int32) : Tuple(Int32, Int32, Int32, Int32)
        x = FIND_TEXT_X
        Find.scopes.each_with_index do |scope, i|
          w = measure_text(Find.chip_label(scope), MENU_FONT_SIZE) + 2 * FIND_CHIP_PAD
          return {x, find_chips_y, w, FIND_CHIP_H} if i == index
          x += w + FIND_CHIP_GAP
        end
        {x, find_chips_y, 0, FIND_CHIP_H}
      end

      # --- query state: one committing path ----------------------------
      #
      # Every change to the query or the scope goes through
      # `#refresh_find_results!`, from all four surfaces that can make
      # one: a typed character, Backspace, the scope chips (clicked or
      # cycled with Tab), and entering the mode. That is the same "no
      # back door" rule `build_actions` states, applied one level down --
      # exactly as `app_settings.cr`'s `set_*!` methods are.
      #
      # **No debounce, deliberately.** "As you type" is the entire
      # feature (Tidwell's *Dynamic Queries*, which the mockup cites by
      # name), and a debounce would be a timer whose only observable
      # effect is making the claim false. The body editor's own 1.5s
      # debounce is not a precedent for it: that one exists because its
      # sink is a disk write, and this one's is an indexed read.

      # What a `:n` query reads its lines from (plan 410, frame F11): the
      # note open when it is typed, as the source holds it.
      private def find_open_note : Find::OpenNote?
        return nil unless (id = @body_note_id) && (note = @notes.find(id))
        Find::OpenNote.new(id, note.title, body_text)
      end

      private def refresh_find_results! : Nil
        @find_results = Find.run(@notes, find_query, @find_scope, open_note: find_open_note)
        # Back to the top on every change to the query: the previous
        # selection was an index into a list that no longer exists, and
        # keeping the number would land on an unrelated note.
        @find_selected = 0
        @find_scroll.scroll_to(0)
        sync_find_selection!
      end

      # A result being selected *is* that note being selected -- the tree
      # follows the list, and everything downstream of a tree selection
      # then happens on its own: `#update` calls
      # `#sync_body_to_selection!` once per frame, before dispatching any
      # input, so the body pane shows the highlighted result without this
      # file ever touching `@body_editor`. That is the whole reason not
      # to load the body here: a second loader would be the one call site
      # nobody remembered to keep in step (see
      # `#sync_body_to_selection!`'s own comment).
      #
      # `TreeView#reveal`, not `#select_item`: a hit arrives as a bare id
      # from a query that never looked at the outline, and `select_item`
      # is documented to ignore an item buried inside a collapsed parent
      # -- which, in the demo tree as it opens, is four of its six notes.
      # So the
      # ancestors are expanded on the way, which is also what makes the
      # note visible in the tree the moment Escape returns to it.
      private def sync_find_selection! : Nil
        return unless hit = @find_results.hits[@find_selected]?
        @tree.reveal(hit.id)
      end

      private def move_find_selection(delta : Int32) : Nil
        return if @find_results.hits.empty?
        @find_selected = stepped_selection(@find_selected, delta, @find_results.hits.size)
        sync_find_selection!
      end

      # --- shared with the wikilink dropdown ---------------------------
      #
      # Ticket #41's picker is structurally this panel anchored to the
      # caret rather than to the outline column's edge, and these two
      # methods are the part that is genuinely the same rather than
      # merely similar. They live here, in the file that had them first,
      # because moving them somewhere neutral would leave `app_find.cr`
      # reaching for a "shared list utilities" module that exists for two
      # callers -- and because the *reason* they are shared is that the
      # dropdown is a find panel, which is a fact about this file.
      #
      # What deliberately is not shared: what a row *says* and what
      # selecting one *does*. A find hit reveals a note in the tree; a
      # picker row rewrites the text under the caret. Extracting those
      # into a common shape would have meant a callback per difference
      # and no code saved.

      # Clamping a selection step, so a list that cannot move past its
      # ends does not have to say so twice. Deliberately not "wrap": Down
      # at the bottom of a search result list should stay put, which is
      # what every result list in this app does and the opposite of what
      # the *chips* do (`Find.next_scope` wraps, because a cycling chip
      # has no ends).
      def stepped_selection(selected : Int32, delta : Int32, count : Int32) : Int32
        return selected if count.zero?
        (selected + delta).clamp(0, count - 1)
      end

      # The virtualised window of a scrolling row list: update the
      # scrollbar for this frame's row count, keep row `keep` on screen,
      # and yield every row that is actually visible with its index and
      # its y.
      #
      # Generic over the row type on purpose -- `Find::Row` and
      # `LinkPicker::Row` have different fields and neither should grow
      # the other's. What is identical, and is the part worth having in
      # one place, is the arithmetic: `update` before anything reads
      # `offset` (a resize or an edit can have changed the row count
      # since last frame), `follow` on the *selection* rather than on the
      # top (which is what makes Down past the bottom edge work at all),
      # and the half-open `offset ... offset + visible` window that
      # decides which rows are drawn.
      #
      # `keep` is what the list is following, and a caller passes it
      # unconditionally: whether the view is *currently* chasing it or
      # the wheel has taken over is `Scrollbar`'s own state, not
      # something each panel threads a nullable through to say (ticket
      # #75 -- the file browser had that flag locally first, and one
      # mechanism beats three copies of it). `nil` is left meaning what
      # it always did: a list with no selection at all, which the find
      # panel has whenever the query matches nothing selectable.
      def each_visible_list_row(rows : Array(T), scroll : RaylibWidgets::Scrollbar,
                                top : Int32, visible : Int32, keep : Int32?,
                                & : T, Int32, Int32 -> Nil) : Nil forall T
        scroll.update(rows.size, visible)
        scroll.follow(keep) if keep
        rows.each_with_index do |row, i|
          next if i < scroll.offset || i >= scroll.offset + visible
          yield row, i, (i - scroll.offset) * ROW_HEIGHT + top
        end
      end

      # One typed character reaching the query -- called from
      # `#type_char` (app_body.cr), which is the single place a typed
      # character is routed for the whole app, for the real per-frame
      # `GetCharPressed` drain and `#run_script`'s `"type:"` alike.
      #
      # That routing is why this item adds no script primitive for
      # typing: `"type:hello"` already means "one `#type_char` per
      # character", and a scripted query is now the same code path a
      # keyboard takes rather than a second one written to look like it.
      def find_type_char(ch : Char) : Nil
        # At the caret since #188, and replacing the selection if there
        # is one -- both of those are `LineEdit`'s rules rather than
        # this method's, which is why appending is no longer spelled
        # out here and neither is `FIND_QUERY_MAX_CHARS`.
        return unless @find_field.insert_char(ch)
        refresh_find_results!
      end

      # What the field holds. A method rather than the `String` ivar
      # this used to be (#188): the query, the caret and the anchor are
      # one `LineEdit` now, and everything outside the field that
      # wanted the query -- `Find.run`, the empty-list text, the render
      # manifest -- wanted exactly this and nothing else.
      def find_query : String
        @find_field.text
      end

      # Ctrl+V into the query (ticket #16), through the same
      # `#refresh_find_results!` a typed character goes through -- which
      # is the whole reason this is four lines: "every change to the
      # query re-runs the search" is stated once, above, and a paste is
      # a change to the query like any other. A paste that re-ran
      # nothing would leave the box saying one thing and the list
      # showing the answer to another.
      #
      # Called from `App#paste_from_clipboard!`, which is where the
      # newline rule and the "an empty clipboard pastes nothing" rule
      # both live (`#clipboard_single_line`), so this file does not get
      # a second opinion about either.
      def find_paste! : Nil
        text = clipboard_single_line
        return if text.empty?
        return unless @find_field.insert(text)
        refresh_find_results!
      end

      private def set_find_scope!(scope : Find::Scope) : Nil
        return if scope == @find_scope
        @find_scope = scope
        refresh_find_results!
      end

      # Entering the mode. Clears the query rather than restoring the
      # last one: a preserved query would re-run on open and *move the
      # tree's selection* to its first hit, so merely pressing Ctrl+F
      # would navigate somewhere. Opening a search box should ask a
      # question, not answer an old one.
      #
      # The character queue is drained and discarded on the way in, and
      # that is a real bug rather than defensiveness: raylib queues typed
      # characters until someone reads them, and `#update_tree` never
      # does -- so anything typed at the tree (where letters do nothing)
      # would still be sitting in the queue and would land in the query
      # box on the first frame of Find mode.
      private def open_find! : Nil
        @mode = Mode::Find
        @find_field.clear
        while Raylib.get_char_pressed != 0
        end
        refresh_find_results!
      end

      # --- input -------------------------------------------------------

      private def update_find : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["find-open"].call
          return
        end
        # `#key_repeated?` (ticket #32), not `.pressed?`: a results list
        # is the surface where a missing repeat is most obvious -- a held
        # Down that moves one row and stops reads as the app having
        # ignored the key, which is exactly what the wikilink dropdown
        # already avoids (`#update_link_picker`).
        #
        # Read into locals, and re-asked of `follow!` on every repeat
        # rather than only on the press, because the two features meet
        # here: an arrow hands the view back to the selection whether or
        # not the selection can actually move (ticket #75), and a *held*
        # arrow has to keep handing it back or a wheel-scrolled list
        # would re-arm once and then watch the selection walk off the
        # bottom edge. `Scrollbar#follow` re-arms itself whenever the
        # followed index changes, so this line is load-bearing only at
        # the two ends of the list -- where a repeat is precisely what
        # keeps arriving.
        up = key_repeated?(Raylib::KeyboardKey::Up)
        down = key_repeated?(Raylib::KeyboardKey::Down)
        @find_scroll.follow! if up || down
        @actions["find-up"].call if up
        @actions["find-down"].call if down
        # Tab cycles the chips. The tree pane's own Tab (indent) is not
        # reachable from here -- `#update` dispatches one mode's input
        # per frame -- and a list with no text fields to move between has
        # nothing else for Tab to mean.
        @actions["find-scope-next"].call if Raylib::KeyboardKey::Tab.pressed?

        if @accel_down.call
          # Ctrl/Cmd+F again closes, the same "a trigger that cannot undo
          # itself is one people press twice" reasoning the footer's menu
          # button already documents. This half has to move with the
          # opening half or the reasoning stops holding (ticket #150) --
          # they are one binding, written twice. Ctrl/Cmd+G opens it too
          # (plan 410 slice 3), so it closes it too.
          @actions["escape"].call if Raylib::KeyboardKey::F.pressed? || Raylib::KeyboardKey::G.pressed?
          # Ctrl+A/C/X/V (#188, and #16 for the V). The paragraph that
          # used to sit here explained why there was no Ctrl+C
          # companion: "this field has no selection model at all -- no
          # caret to move, no anchor, Backspace is the entire editing
          # model", so a copy could only have meant the whole query,
          # which is a different verb from the Ctrl+C everywhere else in
          # the app. The premise is what changed. There is an anchor
          # now, `LineEdit#copy` copies nothing when nothing is
          # selected, and it is the same verb after all.
          update_text_field_accel
        else
          # The caret keys (#188), then the typed characters. raylib
          # queues typed characters separately from key-press events
          # specifically so a caller can drain more than one per frame;
          # GetCharPressed returns 0 once the queue is empty. Both are
          # guarded by the Ctrl branch for the same reason
          # `#update_edit_body` guards its drain: a chord is not text.
          #
          # Up/Down are *not* in `#update_text_field_keys` and never
          # will be: they belong to the results list here (above), to
          # the swatch grid in the theme editor, and to nothing at all
          # in the rename row. A single-line field has no use for them,
          # which is the one thing that makes this collision resolvable
          # rather than a trade.
          update_text_field_keys
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
        end

        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
        wheel = Raylib.get_mouse_wheel_move
        # `@panes.tree.contains?`, not `mx < @tree_pane_width` alone
        # (#217): the old test had no y bound at all, so a wheel over the
        # footer's left strip -- same x, below `content_h` -- scrolled
        # the Find results underneath it. The pane's height already ends
        # at `content_h`, which is `footer_y`, so asking the rectangle
        # closes that for free.
        @find_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && @panes.tree.contains?(mx, my)
      end

      # A click inside the outline column while Find is up: a chip, or a
      # result row, or neither.
      #
      # Reached through `App#handle_click` rather than from
      # `#update_find` directly, so the real mouse and `#run_script`'s
      # `"click:x:y"` land in the same place -- the same one-router rule
      # `handle_click`'s own comment states, and what lets a render
      # scenario click a chip at all (raygui-style immediate-mode
      # controls cannot be scripted, which is half of why this panel does
      # not use them; see `#draw_find_field`).
      def handle_find_click(px : Int32, py : Int32) : Nil
        # Below the last drawable row is the footer, not more list --
        # the same guard `#handle_tree_click` carries and for the same
        # reason: the rows are virtualised, so without it a press on the
        # save-state text resolves to a scrolled-past result nobody can
        # see.
        return if py >= content_h
        if py >= find_chips_y && py < find_chips_y + FIND_CHIP_H
          Find.scopes.each_with_index do |scope, i|
            # Only the horizontal half of the chip is tested here: the
            # `py` guard above already answered the vertical one, and
            # every chip shares that one row's band.
            x, _, w, _ = find_chip_bounds(i)
            next unless px >= x && px < x + w
            set_find_scope!(scope)
            return
          end
          return
        end
        return if py < find_list_top
        row_index = @find_scroll.offset + (py - find_list_top) // ROW_HEIGHT
        return unless row = @find_results.rows[row_index]?
        # A section header is a label, not a row: clicking one does
        # nothing rather than selecting whatever happens to be under it.
        return unless index = row.hit_index
        @find_selected = index
        sync_find_selection!
      end

      # --- drawing -----------------------------------------------------

      # The outline column, in find mode: header, query field, chips, and
      # the grouped results.
      #
      # Populates `@drawn_rows` exactly as the tree's own row loop does,
      # because for this frame these *are* the rows the outline column
      # drew -- the render manifest's contract is "what was actually
      # drawn", and a find frame reporting the tree's rows would be a
      # manifest describing a pane that is not on screen.
      private def draw_find_panel : Nil
        @drawn_rows.clear
        draw_find_header
        draw_find_field
        draw_find_chips
        draw_find_results
      end

      private def draw_find_header : Nil
        y = PANEL_Y + (FIND_HEADER_H - MENU_FONT_SIZE) // 2
        draw_text(Find.header(@find_results), FIND_TEXT_X, y, MENU_FONT_SIZE, find_label_color)
        hint_w = measure_text(FIND_HINT, MENU_FONT_SIZE)
        draw_text(FIND_HINT, PANEL_X + @panel_w - hint_w, y, MENU_FONT_SIZE, find_label_color)
      end

      # The query box: a border, the query in the app's own font, and a
      # caret after it.
      #
      # **Not a `Raygui.text_box`**, and the difference is not
      # stylistic. raygui's text box owns its own keyboard handling: it
      # reads raylib's input itself, from inside
      # the draw call, and writes into a C buffer. Three things follow.
      # It cannot be driven by `BURL_UI_SCRIPT` at all -- scripted steps
      # run before the first frame, so raygui never sees them, which is
      # precisely why the `renaming` scenario can only ever photograph
      # the box with a *pre-filled* title and why no golden could ever
      # show a typed query. It reports no change, so "the query changed,
      # re-run the search" would have to be re-derived by diffing the
      # buffer every frame. And it takes the keystrokes away from the
      # list, where Up/Down/Enter have to keep working while the caret is
      # in the field.
      #
      # This paragraph used to end "none of that applies to the rename
      # row, which is why raygui is still right there" -- it isn't, and
      # hasn't been since double-click rename needed the title to arrive
      # *selected*, which raygui's box cannot express. That row is now
      # hand-drawn from these same constants and types through the same
      # `#type_char` router (`app_draw.cr#draw_rename_field`,
      # `App#rename_type_char`), which is also why ticket #16 needed one
      # paste branch per field and no raygui plumbing at all.
      #
      # What this used to give up was raygui's selection and cursor
      # movement inside the field. The paragraph here argued that away
      # -- "a find query is a short string that is retyped rather than
      # edited, and Backspace is the whole editing model the mockup
      # shows" -- and #188 is that argument being wrong: retyping
      # nineteen characters to fix the third is not an editing model, it
      # is the absence of one. The field is a `RaylibWidgets::LineEdit`
      # now and `#draw_line_edit` (app_draw.cr) draws all three of them.
      private def draw_find_field : Nil
        y = find_field_y
        draw_thin_outline(PANEL_X, y, @panel_w, FIND_FIELD_H, find_border_color)
        text_y = y + (FIND_FIELD_H - @settings.font_size) // 2
        draw_boxed_line_edit(@find_field, "tree.find_field", {PANEL_X, y, @panel_w, FIND_FIELD_H},
          FIND_TEXT_X, text_y, @settings.font_size)
        return unless @find_field.empty?
        # Pushed past the caret rather than drawn under it: with an
        # empty query the caret sits at the field's own left inset,
        # and a placeholder starting there put a black bar through its
        # first letter. Nothing shifts when the first character lands,
        # because the placeholder is not there any more -- it is
        # replaced, not moved.
        caret_x = line_edit_caret_x(@find_field, FIND_TEXT_X, @settings.font_size)
        draw_text(Find::PLACEHOLDER,
          caret_x + FIND_CARET_W + 4, text_y, @settings.font_size, find_label_color)
      end

      # The three chips, drawn the way the footer's mode chips are: a
      # filled band for the active one rather than an outlined box for
      # each. `draw_rectangle_lines` is the thin primitive HANDOFF.md
      # records rasterising differently between hardware GL and llvmpipe,
      # and a filled band is already this app's word for "this is the
      # active one" everywhere else.
      private def draw_find_chips : Nil
        Find.scopes.each_with_index do |scope, i|
          x, y, w, h = find_chip_bounds(i)
          lit = scope == @find_scope
          Raylib.draw_rectangle(x, y, w, h, HIGHLIGHT) if lit
          draw_text(Find.chip_label(scope), x + FIND_CHIP_PAD,
            y + (h - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
            lit ? find_chip_on_color : find_chip_off_color)
        end
      end

      # The results themselves: section headers and hits on one row grid,
      # virtualised through the same `RaylibWidgets::Scrollbar` the tree
      # and the body pane use.
      #
      # This is deliberately *not* a `TreeView`. The mockup's "results
      # are a tree too, so the same virtualised widget renders both" is
      # right about the mechanism and this reuses all of it -- one
      # `ROW_HEIGHT` grid, `Scrollbar` for the virtualisation, the same
      # filled selection band, the same `DrawnRow` ground truth. What it
      # cannot reuse is `TreeView` itself, and the reason is what that
      # class actually is: a projection of `parent_id`/`sort_key` into a
      # flattened list with per-item expand state. A result list has no
      # hierarchy to flatten (a note whose parent also matched is not its
      # child *here*), its two group headers are not notes and have no
      # id, and `TreeView(T)` is generic over items with an id, a parent
      # and a sort key -- so feeding it results would mean fabricating a
      # fake `Note` per section header purely to make the type check.
      # Every part of the widget that would then run is the part being
      # worked around.
      private def draw_find_results : Nil
        rows = @find_results.rows
        if rows.empty?
          # `nil` for a query nobody has typed yet: the box's own
          # placeholder is already saying what to do, and repeating it
          # here said the same thing twice in one column.
          #
          # A number that names no note says so first, a row above the text
          # search's own answer (plan 410 slice 3, frame F7).
          line_y = find_list_top
          if missing = Find.missing_text(@find_results)
            draw_text(missing, FIND_TEXT_X, line_y, @settings.font_size, find_label_color)
            line_y += ROW_HEIGHT
          end
          if text = Find.empty_text(find_query, @find_results)
            draw_text(text, FIND_TEXT_X, line_y, @settings.font_size, find_label_color)
          end
          return
        end

        # Follows the *selection*, not the caret: keeping the highlighted
        # result on screen is what makes Down past the bottom edge work
        # at all, and it is the same call the tree's own draw loop makes.
        # `#each_visible_list_row` is the shared half (see its comment);
        # everything inside the block is what a *find* row looks like.
        keep = rows.index { |r| r.hit_index == @find_selected }
        each_visible_list_row(rows, @find_scroll, find_list_top, find_visible_rows, keep) do |row, _i, y|
          unless index = row.hit_index
            # A section header, in the app's fixed chrome size rather
            # than the document font: it is a label about the list, not
            # an item in it.
            # Cut like a row: `LINE n OF <title>` carries a whole title.
            header = Footer.truncate(row.text, @panel_w - (FIND_TEXT_X - PANEL_X) - 6) { |s| measure_text(s, MENU_FONT_SIZE) }
            draw_text(header, FIND_TEXT_X, y, MENU_FONT_SIZE, find_label_color)
            next
          end
          selected = index == @find_selected
          Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, HIGHLIGHT) if selected
          # Cut to the panel with `..` (a `:n` row is a whole source line,
          # plan 410 frame F11, and a title can be as long); the title stays
          # whole in the manifest.
          drawn = Footer.truncate(row.text, @panel_w - (FIND_TEXT_X - PANEL_X) - 6) { |s| measure_text(s, @settings.font_size) }
          draw_text(drawn, FIND_TEXT_X, y, @settings.font_size, Chrome.ink)
          @drawn_rows << DrawnRow.new(
            index: index, depth: 0, marker: "", title: row.text,
            text: drawn, selected: selected, rendered_as: "text",
            text_x: FIND_TEXT_X, text_y: y,
            text_w: measure_text(drawn, @settings.font_size),
            text_h: @settings.font_size,
            band_x: PANEL_X, band_y: y - 2, band_w: @panel_w, band_h: ROW_HEIGHT,
            # A result is a flat hit, not a tree node: it has no
            # expansion marker (`marker: ""` above), so it has no slot
            # either. `nil` rather than a zero rect for the reason the
            # field's comment in `app_draw.cr` gives -- an empty
            # rectangle at the origin is a claim, and a false one.
            slot: nil,
            # No slot, so nothing painted into one.
            slot_paint: "none",
            # ...and no icon reported either, for a reason of its own
            # rather than by extension: a find hit is a `Find::Row`, not
            # a `Note`, so this panel does not have the note's `icon`
            # column to report. Reporting one would mean a second query
            # per drawn row for a field this panel does not paint.
            icon: nil,
            # ...and no section count, for the same kind of reason one
            # step further: a find hit is a flat match, not a section
            # standing for anything, so there is no number here even in
            # principle. `nil` rather than `0`, which would claim this
            # row is a section holding nothing (#538).
            section_count: nil)
        end
      end
    end
  end
end
