require "./app"

module Burl
  module UI
    # The File menu (Open database / Settings / Quit) and the "Open
    # database" file browser -- reopening `App` the way `app_draw.cr` and
    # `app_manifest.cr` do, for the same reason: every value here
    # (`@mode`, `@file_menu`, `@db`, the window size `#update` just
    # recomputed) is `App`'s own state, and `app.cr` was already the size
    # HANDOFF.md said to split at rather than grow.
    #
    # ## Why F10 opens it, and not a clickable "File" label
    #
    # The two candidates were a always-visible "File" label in the tree
    # pane's top-left corner (click to open) and a key. F10 won, and the
    # reason is worth writing down because "more discoverable" argues the
    # other way:
    #
    #   * F10 is *the* conventional menu-bar key on Linux and Windows
    #     (GTK, Qt and Windows' own common controls all use it), so it is
    #     the thing a user who is hunting for a menu already tries. It is
    #     also unbound here -- F2/rename is the only F-key burl uses.
    #   * It needs no chord. Ctrl/Alt combinations race when sent
    #     atomically by `xdotool` (HANDOFF.md's own note on this), and
    #     more importantly Alt-as-a-menu-key means holding a modifier that
    #     the body editor also wants.
    #   * A visible label costs a row of the tree pane, which every
    #     existing render golden, every `click:x:y` render scenario and
    #     every hit test in `handle_tree_click` measures from `PANEL_Y`.
    #     Moving that origin to make room for a menu bar is a real layout
    #     change and belongs with one -- not smuggled in under a file
    #     menu, and especially not while other work is landing against
    #     the same coordinates in parallel.
    #
    # The honest cost: F10 is not discoverable by looking at the window.
    # The follow-up that fixes it properly is a real menu bar row above
    # the tree (a "File" label the mouse can hit), at which point
    # `"file-menu"` gets a second caller and nothing else here changes --
    # the dropdown itself is already position-independent
    # (`PopupMenu#open_at`).
    class App
      FILE_BROWSER_TITLE = "Open database"
      # The browser is centred and clamped rather than fixed: the window
      # is resizable down to 500x300 (`ui.cr`), and a fixed 480x300 panel
      # would hang off the edge there -- and, worse, would draw outside
      # the region `app_manifest.cr` declares for it, which is the render
      # harness's definition of a bug.
      FILE_BROWSER_MAX_W = 480
      FILE_BROWSER_MAX_H = 300
      FILE_BROWSER_MARGIN =  30
      # Title bar + the button row + the hint line, i.e. everything in the
      # panel that is not the scrolling list.
      FILE_BROWSER_CHROME_H = 104
      # What the list says when nothing has gone wrong. A constant line
      # rather than an empty one so the panel's layout doesn't jump the
      # moment an error appears.
      FILE_BROWSER_HINT = "Enter or Open to choose, Esc to cancel"

      # True between "this frame's browser window was built" and "it was
      # drawn or discarded" -- the exact same bookkeeping
      # `app_context_menu.cr`'s `@nk_frame_built` does for its own panel,
      # and originally *named* the same thing too: both files reopen
      # `App`, so an identically-named ivar in each is one shared field,
      # not two. Found this way -- not by reading -- when the "Open
      # database" scenario's golden stopped matching after Item 5 and
      # Item 6 merged: `draw_context_menu` (unconditional every frame,
      # by its own design) was consuming *this* flag before
      # `#draw_open_database` ever got a chance to look at it, so the
      # browser's built-but-undrawn Nuklear frame was silently dropped,
      # and the next frame's `nk_begin` on the same window then hit
      # nuklear's own `NK_ASSERT(win->seq != ctx->seq)` re-entrancy
      # check. Renamed here to end the collision; `app_context_menu.cr`
      # keeps its own name unchanged.
      @open_database_nk_frame_built : Bool = false

      # The File dropdown's entries. Every one is a key in `@actions`
      # (`build_actions`, app.cr) -- "Settings" is literally the same
      # `"settings"` entry Ctrl+, dispatches to, with no File-menu-
      # specific logic of its own.
      private def file_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        [
          RaylibWidgets::PopupMenu::Entry.new("Open database...", "open-database"),
          RaylibWidgets::PopupMenu::Entry.new("Settings", "settings"),
          RaylibWidgets::PopupMenu::Entry.new("Quit", "quit"),
        ]
      end

      # Keyboard and mouse both dispatch through `@actions`, the same
      # shape (and the same click-away dismissal) `#update_settings` uses
      # -- see its comment for why a mis-typed action string raises here
      # rather than silently doing nothing.
      private def update_file_menu : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # The footer's own trigger is not a click-away. raygui's button
        # fires on *release* (see `App#draw_footer_menu_button`), so
        # without this a click on it while the menu is open would close
        # the menu here on the press and reopen it there on the release
        # -- a toggle that visibly does nothing. Left to the button,
        # which closes it properly.
        return if in_footer_menu?(mx, my)
        idx = @file_menu.index_at(mx, my)
        action = idx ? @file_menu.entries[idx].action : "escape" # click-away dismisses
        unless act = @actions[action]?
          raise "burl: file menu entry #{action.inspect} has no matching action"
        end
        # Closed before dispatching, not after: "Settings" hands over to a
        # different mode with its own panel, and a File menu still marked
        # open underneath it would draw on the next frame.
        @file_menu.close
        act.call
      end

      private def draw_file_menu : Nil
        draw_popup_menu(@file_menu)
      end

      # --- "Open database" ---------------------------------------------

      private def open_file_browser! : Nil
        @browse_error = nil
        # Starts in the directory the current database lives in, which is
        # overwhelmingly where the next one is too -- and it is the one
        # directory this app can name without guessing at the user's
        # habits.
        @file_browser = FileBrowser.new(File.dirname(File.expand_path(@db.path)))
        @mode = Mode::OpenDatabase
      end

      private def close_file_browser! : Nil
        @file_browser = nil
        @browse_error = nil
      end

      # Confirms whatever the browser has selected: a directory just
      # navigates (the picker stays open), a file is opened for real.
      #
      # The `rescue` is deliberately broad. Every failure mode of pointing
      # `Database.open` at an arbitrary file the user picked -- deleted
      # between listing and clicking, unreadable, not actually SQLite,
      # a database from a newer schema -- surfaces as a different
      # exception class from a different library, and none of them are a
      # reason to take the whole app down with a note still open in it.
      # The message goes back into the panel the user is already looking
      # at, and the database they had stays open (see `#open_database!`
      # for the ordering that guarantees that).
      private def activate_browser_selection : Nil
        return unless browser = @file_browser
        return unless path = browser.activate
        begin
          open_database!(path)
          close_file_browser!
        rescue ex
          @browse_error = "could not open #{File.basename(path)}: #{ex.message}"
        end
      end

      # Where the browser panel sits: centred, clamped to the window.
      # Read by three places that must agree exactly -- `nk_begin` below,
      # the "file_browser" region `app_manifest.cr` declares, and
      # `app_draw.cr`'s occlusion test for tree rows hidden behind it --
      # so it is computed once here rather than three times.
      # Centred in the *content* area rather than the window, now that
      # the bottom `FOOTER_H` pixels are the footer: a panel centred on
      # the whole window would sit over the save-state indicator, and
      # this one is modal precisely while a database swap is being
      # decided -- which is when that indicator matters most.
      def file_browser_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {FILE_BROWSER_MAX_W, @window_w - 2 * FILE_BROWSER_MARGIN}.min
        h = {FILE_BROWSER_MAX_H, content_h - 2 * FILE_BROWSER_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      # The Nuklear context, created on first use and rebuilt if the font
      # size changed under it (`InitNuklearEx` bakes the size into the
      # context's user font, so a live "Font size: N" change would
      # otherwise leave this panel alone). `nil` if Nuklear could not
      # initialise at all, which callers must handle rather than
      # dereference -- a null `struct nk_context*` is not a Crystal
      # `nil`, so `IsNuklearValid` is the only honest check.
      #
      # `InitNuklearEx` with `@font`, not `InitNuklear`: the latter uses
      # raylib's built-in bitmap font, which sits very visibly next to
      # the app's real TTF when a modal panel is drawn over the tree.
      private def nuklear_context : Pointer(Nuklear::Context)?
        size = @settings.font_size
        if (existing = @nk) && @nk_font_size != size
          Nuklear.unload_nuklear(existing)
          @nk = nil
        end
        return existing if (existing = @nk)

        ctx = Nuklear.init_nuklear_ex(@font, size.to_f32)
        return nil unless Nuklear.is_nuklear_valid(ctx)
        @nk_font_size = size
        @nk = ctx
      end

      # One frame of the file browser: Nuklear consumes input first, then
      # the panel is laid out (an immediate-mode library only learns what
      # was clicked by running the layout), and `#draw_open_database`
      # renders the result last. That is exactly the coexistence contract
      # `burl_ui/nuklear.cr` spells out; burl's own tree/body input never
      # runs this frame because `#update`'s mode dispatch sent the frame
      # here instead, which is the "consumed" boolean in its simplest
      # possible form.
      private def update_open_database : Nil
        browser = @file_browser
        ctx = browser ? nuklear_context : nil
        # No browser, or no Nuklear to draw it with: refuse to sit in a
        # mode that would render nothing and swallow every keystroke.
        unless browser && ctx
          STDERR.puts "burl: could not open the file browser (Nuklear unavailable)" if browser
          @actions["escape"].call
          return
        end

        Nuklear.update_nuklear(ctx)

        if Raylib::KeyboardKey::Escape.pressed?
          @actions["escape"].call
          return
        end
        @actions["browse-up"].call if Raylib::KeyboardKey::Up.pressed?
        @actions["browse-down"].call if Raylib::KeyboardKey::Down.pressed?
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["browse-open"].call
          # Opening a database leaves `Mode::Tree` behind it (see
          # `#reset_to!`), and building a panel for a browser that is
          # already gone would draw it over the newly-opened tree.
          return unless @mode == Mode::OpenDatabase
        end

        x, y, w, h = file_browser_bounds
        bounds = Nuklear::Rect.new(x: x.to_f32, y: y.to_f32, w: w.to_f32, h: h.to_f32)
        # Not `Movable`/`Scalable`: the manifest declares this panel's
        # rectangle from `file_browser_bounds`, and a window the user
        # could drag would be drawing outside its own declared region a
        # moment later. `NoScrollbar` because the *list* scrolls (the
        # group below), not the panel around it.
        flags = Nuklear::WindowFlags::Border | Nuklear::WindowFlags::Title |
                Nuklear::WindowFlags::NoScrollbar

        open_clicked = false
        cancel_clicked = false
        if Nuklear.nk_begin(ctx, FILE_BROWSER_TITLE, bounds, flags.value)
          # The scrollable list. `nk_group_end` only when `nk_group_begin`
          # returned true -- see the pairing note in `nuklear.cr`.
          Nuklear.nk_layout_row_dynamic(ctx, {h - FILE_BROWSER_CHROME_H, 40}.max.to_f32, 1)
          if Nuklear.nk_group_begin(ctx, "burl-database-list", Nuklear::WindowFlags::Border.value)
            Nuklear.nk_layout_row_dynamic(ctx, ROW_HEIGHT.to_f32, 1)
            browser.entries.each_with_index do |entry, i|
              # `nk_selectable_label` toggles the bool it is handed, so a
              # click on the already-selected row would deselect it. The
              # browser always has exactly one row selected, so any change
              # at all means "this row is now the selection".
              row_selected = i == browser.selected
              if Nuklear.nk_selectable_label(ctx, entry_label(entry), Nuklear::TEXT_LEFT.value, pointerof(row_selected))
                browser.select_index(i)
              end
            end
            Nuklear.nk_group_end(ctx)
          end

          Nuklear.nk_layout_row_dynamic(ctx, 22.0_f32, 1)
          Nuklear.nk_label(ctx, @browse_error || FILE_BROWSER_HINT, Nuklear::TEXT_LEFT.value)

          Nuklear.nk_layout_row_dynamic(ctx, 28.0_f32, 2)
          open_clicked = Nuklear.nk_button_label(ctx, "Open")
          cancel_clicked = Nuklear.nk_button_label(ctx, "Cancel")
        end
        # Always paired, even when nk_begin returned false.
        Nuklear.nk_end(ctx)
        @open_database_nk_frame_built = true

        # Both buttons dispatch through `@actions`, same as the dropdown's
        # entries and the keyboard above: a click here and a scripted
        # `"browse-open"` are one code path.
        if cancel_clicked
          @actions["escape"].call
        elsif open_clicked
          @actions["browse-open"].call
        end
      end

      # A trailing "/" marks a directory apart from a file at a glance,
      # the `ls -F` convention. ".." is left alone -- ".." already reads
      # as "up", and "../" reads as a typo.
      private def entry_label(entry : FileBrowser::Entry) : String
        entry.directory && entry.name != FileBrowser::PARENT_NAME ? "#{entry.name}/" : entry.name
      end

      # Nuklear draws last, on top of everything `app_draw.cr` drew --
      # called from the end of `#draw`.
      #
      # The `nk_clear` branch is the case where a frame's panel was built
      # in `#update_open_database` and then the mode changed before this
      # ran (opening a database does exactly that): those draw commands
      # describe a panel that no longer exists, and leaving them in the
      # buffer would draw them over the newly-opened tree on the next
      # frame that renders anything.
      private def draw_open_database : Nil
        return unless ctx = @nk
        return unless @open_database_nk_frame_built
        @open_database_nk_frame_built = false
        if @mode == Mode::OpenDatabase
          Nuklear.draw_nuklear(ctx)
        else
          Nuklear.nk_clear(ctx)
        end
      end
    end
  end
end
