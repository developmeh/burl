require "./nuklear"
require "./app"

module Burl
  module UI
    # The tree's right-click context menu -- the first real UI built on
    # the vendored Nuklear (`burl_ui/nuklear.cr`), and the first thing
    # that makes the D3 editing actions reachable without knowing a
    # keyboard shortcut. Reopens `App` exactly the way `app_draw.cr` and
    # `app_manifest.cr` do, for the same reason: every value it needs
    # (`@mode`, `@tree`, `@actions`, the layout numbers) is `App` state,
    # and `HANDOFF.md` already named `app_context_menu.cr` as the next
    # file to split out rather than growing `app.cr` again.
    #
    # ## Which Nuklear API this actually uses, and why not the obvious one
    #
    # Nuklear has three things that look like the right call here. Two of
    # them are wrong for this app, and that was read out of the vendored
    # `nuklear.h` (the exact pinned copy `ui/flake-module.nix`'s
    # `nuklear-src` builds), not guessed:
    #
    #   - `nk_contextual_begin(ctx, flags, size, trigger_bounds)` is
    #     nuklear's own context menu, and it is the tempting one. But it
    #     opens itself: its body is `is_clicked =
    #     nk_input_mouse_clicked(&ctx->input, NK_BUTTON_RIGHT,
    #     trigger_bounds)`, i.e. *nuklear* decides a right-click happened,
    #     from its own input snapshot. That would be a second input path
    #     into the same gesture, sitting next to `App#handle_tree_mouse`'s
    #     -- and, worse, one `BURL_UI_SCRIPT` could never drive, since a
    #     scripted step has no real X11 button press to offer it. Exactly
    #     the back door `build_actions`' comment rules out. So the trigger
    #     stays ours (`App#open_context_menu_at`), and nuklear is used
    #     only for what it is genuinely better at: laying out and
    #     hit-testing the entries.
    #   - `nk_popup_begin` asserts a current window (`ctx->current`) and
    #     is positioned relative to it, so it needs a *host* `nk_begin`
    #     window to live inside. That host would paint its own background
    #     across whatever bounds it declares, over the tree underneath.
    #
    # What is left is the plain one, and it turns out to be the right
    # one: a small `nk_begin` window sized to the entries, positioned at
    # the click, with `nk_button_label` per entry. Nuklear owns the
    # layout, the hover/press hit-testing and the drawing; burl owns when
    # it opens and what an entry means. One detail makes that work at all
    # -- `nk_begin` only honours the bounds it is passed on *later*
    # frames when the window is neither `NK_WINDOW_MOVABLE` nor
    # `NK_WINDOW_SCALABLE` (`if (!(win->flags & (NK_WINDOW_MOVABLE |
    # NK_WINDOW_SCALABLE))) win->bounds = bounds;`), otherwise nuklear
    # keeps the position it remembered from the first open and a menu
    # opened at a second row would appear at the first row's coordinates.
    # Hence the deliberately bare flag set below.
    #
    # ## Frame shape (the contract in `burl_ui/nuklear.cr`, made real)
    #
    # `UpdateNuklear` -> build the window -> `DrawNuklear`, in that
    # order, and *only while the menu is open*. The "only while open"
    # half is not laziness, it is required: `UpdateNuklear` calls
    # `nk_raylib_input_keyboard`, which drains raylib's typed-character
    # queue with `while ((code = GetCharPressed()))`. Called every frame
    # it would silently eat every keystroke `App#update_edit_body`'s own
    # `Raylib.get_char_pressed` loop is waiting for -- the body editor
    # would stop accepting text entirely. Read out of `raylib-nuklear.h`;
    # this is the kind of thing that would have shipped as "typing broke
    # for no reason" a session later.
    #
    # Skipping frames that way is safe in the other direction too,
    # because nuklear's default button behaviour triggers on *press*
    # (`nk_input_is_mouse_pressed`, since `NK_BUTTON_TRIGGER_ON_RELEASE`
    # is not defined), so the one stale transition a resumed input feed
    # can manufacture -- a button that went down while nuklear was not
    # looking and is up again by the time it is -- reads as `down ==
    # false` and can never fire an entry.
    class App
      # Entry order follows myBase's own outline menu: create above
      # destroy, sibling before child. Each `action` is a key in
      # `App#build_actions`' table -- the same table a keypress and a
      # `BURL_UI_SCRIPT` step look up, so an entry here cannot do
      # anything a keyboard user can't, and nothing is reimplemented.
      CONTEXT_MENU_ENTRIES = [
        {label: "New sibling", action: "create-sibling"},
        {label: "New child", action: "create-child"},
        {label: "Rename", action: "rename"},
        {label: "Delete", action: "delete"},
      ]

      # `notes.format`'s four values (ticket #2), in the order they are
      # offered. schema.sql's `CHECK (format IN (...))` is the authority
      # on the *set* -- `Notes#set_format` deliberately does no
      # validation of its own for exactly that reason -- and this list is
      # only an order to show them in, which is a UI decision.
      #
      # Four flat entries rather than a nested submenu: nuklear's
      # `nk_menu_*` family would be a new binding for a menu that is
      # itself four rows tall, and the submenu would hide the one thing
      # this feature exists to show (which format a note is in) behind a
      # hover. A cycling "Format: markdown >" entry was the other
      # candidate and loses the same way -- it shows the current value
      # but never the choices, so switching to `todotxt` from `plain`
      # means clicking a menu entry twice and reading it in between.
      CONTEXT_MENU_FORMATS = ["plain", "markdown", "todotxt", "richtext"]

      # The header those four sit under, drawn with `nk_label` -- not a
      # button, so nuklear will not hover or click it, which is what a
      # section header should do. Without it, `[ ] plain` sitting
      # directly under `Delete` reads as a fifth verb.
      CONTEXT_MENU_FORMAT_HEADER = "Format:"

      # How the note's current format is marked. ASCII, and deliberately
      # the same `[x]`/`[ ]` pair the todo.txt structural view already
      # draws (`app_structured_view.cr`): nuklear measures and rasterises
      # this menu through raylib's *default* font (see `#nuklear_ctx`),
      # which is the same ~95-glyph ASCII set `Fonts.load` bakes, so a
      # U+2713 checkmark or a bullet would draw as the atlas's fallback
      # box. Checked by rendering, per HANDOFF.md's own note about it.
      CONTEXT_MENU_FORMAT_ON  = "[x] "
      CONTEXT_MENU_FORMAT_OFF = "[ ] "

      CONTEXT_MENU_WIDTH = 170
      # Row height, and the two numbers nuklear adds around each row --
      # `style.window.spacing.y` (4) per row, plus
      # `style.window.padding.y` (4) and `style.window.border` (2) at
      # each end. Taken from `nk_style_default` in the vendored
      # nuklear.h so the window is sized to exactly fit its entries:
      # `NK_WINDOW_NO_SCROLLBAR` means an undersized window silently
      # clips the last entry rather than growing a scrollbar.
      CONTEXT_MENU_ROW_H   = 22
      CONTEXT_MENU_SPACING =  4
      CONTEXT_MENU_CHROME  = 12

      # Nuklear identifies a window by its title's hash, so this string
      # is an identity, not a label -- it is never drawn (no
      # `NK_WINDOW_TITLE` flag) and must stay stable across opens for the
      # bounds-update path above to find the same window.
      CONTEXT_MENU_WINDOW = "burl-tree-context-menu"

      # Where the open menu sits. Clamped into the tree pane at open time
      # (see `#open_context_menu_at`), which is also what keeps its
      # pixels inside the "tree" region `app_manifest.cr` declares -- ink
      # outside a declared region fails every render scenario at once.
      @context_menu_x : Int32 = 0
      @context_menu_y : Int32 = 0

      # Created on first use rather than in `App#initialize`:
      # `InitNuklear` measures text through raylib's default font, which
      # needs a live GL context, and `App.new` deliberately runs *before*
      # `Raylib.init_window` (see `ui.cr`). Never unloaded -- the process
      # is exiting by the time that would matter, and `UnloadNuklear`
      # frees a GL texture, so calling it after `Raylib.close_window` (the
      # only place `ui.cr` could) would be the unsafe option, not the
      # tidy one.
      @nk_ctx : Pointer(Nuklear::Context) = Pointer(Nuklear::Context).null

      # True between "this frame's nuklear window was built" and "it was
      # drawn or discarded". `nk_begin` asserts (`NK_ASSERT(win->seq !=
      # ctx->seq)`) if a window is built twice without the `nk_clear`
      # that `DrawNuklear` performs, so every built frame must be
      # consumed exactly once -- including the frame an entry click
      # closes the menu on, which is why `#draw_context_menu` is called
      # unconditionally and decides for itself.
      @nk_frame_built : Bool = false

      # Right-click on a tree row: select it, then open the menu at the
      # pointer. Selecting first is deliberate and matches every other
      # context menu -- the entries all act on "the selected note"
      # (`EditController` has no other notion), so a menu that acted on
      # the row under the pointer while the highlight stayed elsewhere
      # would be lying about what Delete is about to delete.
      #
      # Off a row (empty space below the tree) opens nothing: there is no
      # note for the entries to act on, and a menu whose every item is a
      # no-op is worse than no menu.
      #
      # The single entry point for both real right-clicks
      # (`App#handle_tree_mouse`) and `BURL_UI_SCRIPT`'s
      # `"right-click:x:y"`, the same one-path rule `#handle_click` follows
      # for left clicks.
      def open_context_menu_at(px : Int32, py : Int32) : Nil
        return unless id = tree_item_at(px, py)
        @tree.select_item(id)
        @context_menu_x = px.clamp(0, {@tree_pane_width - CONTEXT_MENU_WIDTH, 0}.max)
        # `content_h`, not `@window_h`: clamped so the menu stops at the
        # footer's top edge rather than over it, the same shrink every
        # other surface took when the footer landed.
        @context_menu_y = py.clamp(0, {content_h - context_menu_height, 0}.max)
        @mode = Mode::ContextMenu
      end

      # The `- CONTEXT_MENU_SPACING` is not an off-by-one: nuklear puts
      # its row spacing *after* each row and simply leaves the last one
      # unconsumed, so counting it leaves the menu with 10px of padding
      # below the bottom entry against 6px above the top one. Measured
      # off the rendered frame, then corrected -- the sort of thing that
      # looks deliberate forever once a golden is recorded with it.
      private def context_menu_height : Int32
        CONTEXT_MENU_CHROME +
          context_menu_rows * (CONTEXT_MENU_ROW_H + CONTEXT_MENU_SPACING) -
          CONTEXT_MENU_SPACING
      end

      # Every row `#update_context_menu` lays out, counted in one place
      # rather than spelled as a number here: the four verbs, the
      # `Format:` header, and one entry per format. `NK_WINDOW_NO_SCROLLBAR`
      # means a window sized short of its contents silently clips the last
      # rows instead of growing a scrollbar, so this count and that method
      # have to agree -- and a header row that was easy to forget when the
      # format entries landed is exactly what would have clipped
      # `[ ] richtext` off the bottom.
      private def context_menu_rows : Int32
        CONTEXT_MENU_ENTRIES.size + 1 + CONTEXT_MENU_FORMATS.size
      end

      # The action name for "make the selected note `format`". One
      # function rather than two spellings, so the entry the menu builds
      # and the entry `#build_actions` registers cannot drift apart --
      # and if they ever do, `#update_context_menu`'s existing
      # `@actions[action]?` guard raises by name instead of silently
      # doing nothing.
      def self.format_action(format : String) : String
        "set-format-#{format}"
      end

      # `[x] markdown` for the selected note's own format, `[ ] plain`
      # for the rest. The marker is what makes this a *state* display and
      # not just four buttons -- a menu that offered four formats without
      # saying which one is live would leave the user's only way of
      # finding out being to look at how the body pane renders.
      def context_menu_format_label(format : String) : String
        current = @tree.selected_row.try(&.item.format)
        (format == current ? CONTEXT_MENU_FORMAT_ON : CONTEXT_MENU_FORMAT_OFF) + format
      end

      # One frame of the open menu: feed nuklear this frame's input,
      # build the window (which is also what hit-tests it), then act on
      # whatever that produced.
      #
      # Dismissal is checked either side of the build on purpose. Escape
      # is checked first so it costs no frame at all. A click-away can
      # only be checked afterwards, because "is the pointer over the
      # menu" is a question only nuklear can answer once the window has
      # been laid out -- `nk_window_is_any_hovered` is exactly the
      # "consumed" boolean in z-order `burl_ui/nuklear.cr`'s coexistence
      # contract calls for, rather than a second copy of the menu's
      # geometry maintained here.
      def update_context_menu : Nil
        ctx = nuklear_ctx
        Nuklear.update_nuklear(ctx)

        if Raylib::KeyboardKey::Escape.pressed?
          close_context_menu
          return
        end

        clicked : String? = nil
        bounds = Nuklear::Rect.new(
          x: @context_menu_x.to_f32, y: @context_menu_y.to_f32,
          w: CONTEXT_MENU_WIDTH.to_f32, h: context_menu_height.to_f32)
        # Border for a visible edge against RAYWHITE, no scrollbar
        # because the window is sized to its entries -- and neither
        # Movable nor Scalable, which is what lets a later open at a
        # different row actually move the window (see the class comment).
        flags = Nuklear::WindowFlags::Border | Nuklear::WindowFlags::NoScrollbar
        if Nuklear.nk_begin(ctx, CONTEXT_MENU_WINDOW, bounds, flags.value)
          Nuklear.nk_layout_row_dynamic(ctx, CONTEXT_MENU_ROW_H.to_f32, 1)
          CONTEXT_MENU_ENTRIES.each do |entry|
            clicked = entry[:action] if Nuklear.nk_button_label(ctx, entry[:label])
          end
          # Ticket #2. The label is a plain `nk_label`, so nuklear never
          # reports it hovered or clicked; the four below it are ordinary
          # buttons dispatching through `@actions` like every other entry
          # here, which is what makes them reachable from
          # `BURL_UI_SCRIPT` and therefore photographable at all.
          Nuklear.nk_label(ctx, CONTEXT_MENU_FORMAT_HEADER, Nuklear::TEXT_LEFT.value)
          CONTEXT_MENU_FORMATS.each do |format|
            if Nuklear.nk_button_label(ctx, context_menu_format_label(format))
              clicked = App.format_action(format)
            end
          end
        end
        # Paired unconditionally, including when nk_begin returned false
        # -- nuklear's panel stack requires it (see burl_ui/nuklear.cr).
        Nuklear.nk_end(ctx)
        @nk_frame_built = true

        if action = clicked
          # Close *before* dispatching: "rename" puts the app into
          # `Mode::Rename`, and closing afterwards would stomp that back
          # to `Mode::Tree` and silently swallow the rename.
          close_context_menu
          unless act = @actions[action]?
            raise "burl: context menu entry #{action.inspect} has no matching action"
          end
          act.call
          return
        end

        # Click-away dismisses with no side effect -- deliberately not
        # routed on to the tree the way `#update_edit_body`'s click-away
        # is. Leaving a menu is its own gesture; a click that also
        # reselected a row would make dismissing one destructive by
        # accident.
        if Raylib::MouseButton::Left.pressed? && !Nuklear.nk_window_is_any_hovered(ctx)
          close_context_menu
        end
      end

      # Ticket #2: switch the selected note's format.
      #
      # The only caller is the four `"set-format-*"` entries in
      # `#build_actions`, which the menu entries above and a scripted
      # step both dispatch through -- this method is deliberately not
      # called from the click handler directly, the same "no back door"
      # rule every other entry in that table follows.
      #
      # Nothing here rewrites `body`. A format is how the same text is
      # *interpreted* -- markdown source is legal todo.txt and legal
      # plain text -- so switching is a change to one column and to
      # nothing else, and switching back gets the note the user had.
      # Anything that converted the text on the way (adding `- ` markers,
      # stripping `#`) would make the round trip lossy and would be a
      # much bigger promise than a menu entry should make.
      def set_selected_format!(format : String) : Nil
        return unless row = @tree.selected_row
        id = row.item.id
        # A no-op on the format the note already has, so clicking the
        # `[x]` row costs nothing -- notably not an `updated_at` bump via
        # schema.sql's `notes_set_updated_at`, which an unconditional
        # UPDATE would hand every note whose menu was opened and closed.
        return if row.item.format == format

        # Land any unsaved body edits *before* the column changes, under
        # the format they were typed in: `#flush_body!` decides what to
        # write from `@body_format`, so flushing afterwards would apply
        # the new format's rules to the old format's edit. Gated on
        # `dirty?` rather than on the mode for the reason
        # `#open_database!` had to be fixed to -- a flush that is not
        # needed still rewrites `body`, re-derives its links and touches
        # `updated_at`.
        flush_body! if id == @body_note_id && @body_autosaver.dirty?

        @notes.set_format(id, format)

        # `rich_spans` is deliberately left exactly as it is, in both
        # directions, and this is the decision this feature had to make
        # rather than fall into:
        #
        #   richtext -> anything else keeps the column. Spans are
        #   character offsets over `body`, and `body` is not being
        #   rewritten, so the styling still describes this note exactly
        #   -- it is simply not being drawn. Clearing it would make
        #   "switch to plain to see the raw text, switch back" an
        #   unrecoverable loss of every bold run the user made, with no
        #   warning and no undo (format changes are not on
        #   `EditController`'s stack). Keeping it makes the switch
        #   reversible, which is the only honest behaviour for a control
        #   that looks like a toggle.
        #
        #   anything else -> richtext gets whatever the column already
        #   held: NULL for every note that has never been styled, which
        #   `RichText.parse` already reads as "no styling", and its own
        #   previous runs for a note coming back. So switching to
        #   richtext never invents formatting either.
        #
        # `#flush_body!` is what keeps that true rather than merely
        # tidy while the styling is dormant -- see the note there. So
        # there is deliberately no `Notes#set_rich_spans` call anywhere
        # in this method, in either direction.

        # `Note` is an immutable struct and the tree holds a snapshot of
        # them, so the row this method was handed still says the old
        # format -- and the next open of this menu reads its marker from
        # exactly that row. Same re-snapshot `#flush_body!` does after a
        # body write, and for the same reason.
        @tree.replace_items(@notes.all)
        # `#sync_body_to_selection!` will not fix `@body_format` for us:
        # it returns early when the selected id has not changed, which is
        # exactly this case. The body pane reads `@body_format` (not the
        # row) to decide how to draw, deliberately, so this is the one
        # piece of state a format switch has to correct by hand.
        @body_format = format if id == @body_note_id
        # The `.burl` on disk now disagrees with SQLite about this note,
        # same as every other structural edit -- announce it to the
        # tail autosaver rather than waiting for the next body edit.
        @tail_autosaver.edited
      end

      # No flush, no save, nothing else: this menu never touches body or
      # text state, so dismissing it is purely a mode change (unlike
      # `"escape"` out of `EditBody`, which has an unsaved buffer to
      # land). Kept off the `"escape"` action for that reason -- it would
      # otherwise have to grow a fourth mode's worth of special-casing.
      private def close_context_menu : Nil
        @mode = Mode::Tree
      end

      # Called unconditionally from `App#draw`, not gated on the mode the
      # way `draw_settings_menu` is: an entry click closes the menu
      # *during* `#update_context_menu`, after that frame's nuklear
      # window has already been built, and that frame still owes nuklear
      # the `nk_clear` its next `nk_begin` asserts on. So this draws the
      # menu when it is still open and quietly discards the frame when it
      # is not, which also avoids the menu ghosting for one frame on top
      # of whatever the action it dispatched just did.
      def draw_context_menu : Nil
        return unless @nk_frame_built
        @nk_frame_built = false
        ctx = nuklear_ctx
        if @mode == Mode::ContextMenu
          Nuklear.draw_nuklear(ctx) # renders the frame, then nk_clear
        else
          Nuklear.nk_clear(ctx)
        end
      end

      private def nuklear_ctx : Pointer(Nuklear::Context)
        ctx = @nk_ctx
        return ctx unless ctx.null?
        # Sized to the menu's own chrome rather than `@settings.font_size`,
        # the same call `SETTINGS_PANEL_X`/`MENU_FONT_SIZE` already make:
        # a menu is app chrome, and shouldn't balloon with the document's
        # font. Nuklear measures through raylib's *default* font here
        # (`InitNuklear`), not the TTF `Fonts.load` gives the rest of the
        # app -- `InitNuklearEx` takes a raylib `Font` by value, which
        # would mean redeclaring that whole struct in `nuklear.cr`, and
        # is the obvious follow-up if the menu's text ever needs to match
        # the tree's.
        @nk_ctx = Nuklear.init_nuklear(MENU_FONT_SIZE)
      end
    end
  end
end
