require "./app"

module Burl
  module UI
    # The system menu (mockup rev 2, frame 2: new/open/save/save a
    # copy/settings/export/quit) and the file browser four of those
    # entries lead to -- reopening `App` the way `app_draw.cr` and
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
      # What confirming the file browser is going to *do*. One browser,
      # one mode (`Mode::FileBrowser`), one Nuklear panel -- six verbs.
      #
      # A purpose rather than six modes because the panel is genuinely
      # the same panel: same listing, same navigation, same Escape, same
      # geometry, same declared region. What differs is its title, the
      # label on its confirm button, and the one line of code that runs
      # when that button is pressed. Six modes would be six copies of
      # `#update_file_browser` kept in step by hand, which is the shape
      # of bug this codebase keeps finding by reading (`app_draw.cr`'s
      # `== Mode::Tree` check that stopped being true once three more
      # modes existed).
      enum BrowsePurpose
        OpenDatabase
        NewDatabase
        SaveCopy
        ExportSql
        ExportMarkdown

        # D8 (ticket #6): the whole tree as a small linked static site
        # (`Burl::HtmlExport`). A destination purpose like the two
        # exports above it, and for the same reason -- it writes a
        # directory burl names rather than a file the list can point
        # at.
        ExportHtml
        # D5: pick a file anywhere on the filesystem and attach it to the
        # selected note (`app_attachments.cr`). Extending this enum
        # rather than building a second browser-opening mechanism is the
        # whole reason this enum exists -- and it is the case that turned
        # `FileBrowser`'s listing filter from a `Bool` into a three-state
        # enum, because "any file" is neither of the two answers the
        # previous five purposes needed.
        AttachFile

        # "Save as...": write the session here *and keep working in it*,
        # which is the whole difference from `SaveCopy` beside it. An
        # in-memory session (launched with no path) had no way to become
        # a file-backed one before this existed, so Ctrl+S silently did
        # nothing and "Save a copy..." snapshotted a session that then
        # went on diverging from the snapshot.
        SaveAs

        # Which files this purpose's browser lists. Exhaustive, so an
        # eighth purpose fails to compile here rather than silently
        # inheriting whichever branch an `else` happened to be.
        def listing : FileBrowser::Listing
          case self
          in OpenDatabase then FileBrowser::Listing::Databases
          in AttachFile   then FileBrowser::Listing::AnyFile
          in NewDatabase, SaveCopy, SaveAs, ExportSql, ExportMarkdown, ExportHtml
            FileBrowser::Listing::Directories
          end
        end

        # True for every purpose that *writes* somewhere the user picks,
        # as opposed to opening something that is already there. The
        # whole behavioural split hangs off this one predicate: a
        # destination browser's confirm button writes a file burl names
        # rather than one the list can point at.
        #
        # Derived from `#listing` rather than listed a second time,
        # because they are one fact: a destination browser is exactly the
        # one that lists directories only, and the reason is the same in
        # both directions -- there is no filename field anywhere in this
        # app to type a destination into (see `FileBrowser::Listing`), so
        # a purpose that names its own output file has nothing for a file
        # row to mean, and a purpose that picks an existing file has
        # nothing for a derived name to mean.
        def destination? : Bool
          listing.directories?
        end
      end

      # Which of the five the open browser is serving. Declared here with
      # its default rather than in `app.cr`'s `initialize` (Crystal
      # accepts a declaration-with-default from any file reopening the
      # class, which is how `@open_database_nk_frame_built` below is
      # already declared) -- it belongs beside the enum it names.
      @browse_purpose : BrowsePurpose = BrowsePurpose::OpenDatabase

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
      # What the list says when nothing has gone wrong, for the two
      # purposes that pick an existing file. A constant shape rather than
      # an empty line so the panel's layout doesn't jump the moment an
      # error appears, and the confirm button's own verb rather than a
      # hardcoded "Open" so that the "Attach file" panel does not tell
      # the user to press a button that is not there.
      def self.file_browser_hint(verb : String) : String
        "Double-click, Enter or #{verb} to choose, Esc to cancel"
      end

      # True between "this frame's browser window was built" and "it was
      # drawn or discarded" -- the exact same bookkeeping
      # `app_context_menu.cr`'s `@nk_frame_built` does for its own panel,
      # and originally *named* the same thing too: both files reopen
      # `App`, so an identically-named ivar in each is one shared field,
      # not two. Found this way -- not by reading -- when the "Open
      # database" scenario's golden stopped matching after Item 5 and
      # Item 6 merged: `draw_context_menu` (unconditional every frame,
      # by its own design) was consuming *this* flag before
      # `#draw_file_browser` ever got a chance to look at it, so the
      # browser's built-but-undrawn Nuklear frame was silently dropped,
      # and the next frame's `nk_begin` on the same window then hit
      # nuklear's own `NK_ASSERT(win->seq != ctx->seq)` re-entrancy
      # check. Renamed here to end the collision; `app_context_menu.cr`
      # keeps its own name unchanged.
      @open_database_nk_frame_built : Bool = false

      # The system menu's entries (docs/design/mockups.html rev 2,
      # frame 2). Every one is a key in `@actions` (`build_actions`,
      # app.cr) -- "Settings" is literally the same `"settings"` entry
      # Ctrl+, dispatches to, and "Save" is the same `"save"` Ctrl+S
      # does, with no menu-specific logic anywhere in this file.
      #
      # Order follows the mockup: create/open, then save, then export,
      # then settings, then quit. What the mockup has and this does not:
      #
      #   * **Separators.** `PopupMenu` draws a flat list of labelled
      #     rows and has no separator entry; adding one would mean an
      #     `Entry` that is not clickable, which is a change to a shared
      #     widget (two consumers) for a hairline. The grouping survives
      #     as ordering.
      #   * **Shortcut hints** (`Ctrl-S` etc. right-aligned in the row).
      #     Same reason -- `PopupMenu::Entry` is a label and an action,
      #     and a second column is a widget change. The bindings are all
      #     real (see `#update_tree`); only the reminder is missing.
      #   * **"Import myBase .nyf..."**, deliberately absent rather than
      #     present and disabled: it is a proprietary binary format
      #     parser and its own initiative, and a greyed row promising it
      #     would be a claim this build cannot keep.
      #
      # "Open recent >" (ticket #11) is here now that there is a
      # persisted list behind it (`Settings#recent_paths`), and it is
      # drawn *only* when that list has something openable in it -- the
      # same policy that keeps the `.nyf` import out entirely rather than
      # in and greyed: a row that leads nowhere is a claim this build
      # cannot keep. That makes it the one entry whose presence depends
      # on state, which is why it is appended rather than sitting in the
      # literal.
      private def file_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        entries = [
          RaylibWidgets::PopupMenu::Entry.new("New database...", "new-database"),
          RaylibWidgets::PopupMenu::Entry.new("Open database...", "open-database"),
        ]
        # `>` rather than `...`: every `...` in this menu opens the file
        # browser, and this one replaces the menu with a list of its
        # own. The difference is worth one character.
        unless @settings.existing_recent_paths.empty?
          entries << RaylibWidgets::PopupMenu::Entry.new("Open recent >", "open-recent")
        end
        entries.concat([
          RaylibWidgets::PopupMenu::Entry.new("Save", "save"),
          RaylibWidgets::PopupMenu::Entry.new("Save as...", "save-as"),
          RaylibWidgets::PopupMenu::Entry.new("Save a copy...", "save-copy"),
          RaylibWidgets::PopupMenu::Entry.new("Settings", "settings"),
          RaylibWidgets::PopupMenu::Entry.new("Export SQL...", "export-sql"),
          RaylibWidgets::PopupMenu::Entry.new("Export Markdown...", "export-markdown"),
          RaylibWidgets::PopupMenu::Entry.new("Export HTML...", "export-html"),
          RaylibWidgets::PopupMenu::Entry.new("Quit", "quit"),
        ])
      end

      # --- "Open recent" (ticket #11) ----------------------------------
      #
      # ## Why this is the same panel, with different rows in it
      #
      # Three shapes were possible: the recent paths inlined into the
      # system menu, a second `PopupMenu` floating beside it, or this --
      # `"open-recent"` reopens the *same* `@file_menu` with the recent
      # list as its entries, the way a drill-down menu works on a small
      # screen.
      #
      # Inlining loses on arithmetic before taste gets a say: the menu
      # opens *upward* from the footer, so its top edge is
      # `footer_y - entries.size * 22`, and ten fixed entries plus eight
      # recents is 396px in a window whose minimum height is 300.
      #
      # A second panel loses on everything it drags in behind it. A new
      # `Mode` for its input (and every `case @mode` that would then have
      # to learn about it -- the exact trap HANDOFF.md records twice), a
      # second `update_*`/`draw_*` pair, a second entry in
      # `#modal_overlay_bounds`' occlusion switch, and a second surface
      # for the footer's `☰` toggle to reason about. This shape needs
      # none of it: the mode is still `FileMenu`, the panel is still
      # `@file_menu`, the drawing is still `#draw_file_menu`, Escape and
      # click-away still leave by the one `"escape"` action, and the
      # footer's trigger still closes it. The whole feature is entries.
      #
      # What it costs is a "back" gesture -- Escape leaves the menu
      # entirely rather than returning to the first page. That is the
      # same "exactly one way back from every state"
      # (docs/design/0003-ui-patterns.md) every other overlay here
      # offers, and F10 is one keystroke.
      private def open_menu_with(entries : Array(RaylibWidgets::PopupMenu::Entry)) : Nil
        @mode = Mode::FileMenu
        # Opening upward: the menu's *bottom* edge is the footer's top
        # edge, so the y it opens at is that minus its own height. Both
        # pages of the menu land here, so there is still exactly one
        # place that decides where this menu appears.
        @file_menu.open_at(FILE_MENU_X, footer_y - entries.size * FILE_MENU_ROW_H, entries)
      end

      # The recent list as menu rows. Row *n* is `open-recent:n`, with
      # nothing else in the list -- no "Back" row, no header -- so that
      # the index a user clicks and the index the action opens are the
      # same number by construction rather than by an offset somebody
      # has to remember.
      #
      # Bounded by `Settings#existing_recent_paths`, which trims to
      # `MAX_RECENT_PATHS` on read as well as on write: `#update_file_menu`
      # *raises* on an entry naming an action `@actions` does not have,
      # and `build_actions` registers exactly `MAX_RECENT_PATHS` of these.
      private def recent_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        @settings.existing_recent_paths.map_with_index do |path, i|
          RaylibWidgets::PopupMenu::Entry.new(Settings.recent_label(path), "open-recent:#{i}")
        end
      end

      # Turns the system menu into the recent list.
      #
      # An empty list dismisses the menu rather than showing an empty
      # panel: `PopupMenu#menu_bounds` is sized from `entries.size`, so
      # zero rows is a zero-height box that would still own every
      # keystroke until Escape -- a mode with nothing in it. Only a
      # script or the failure path in `#open_recent!` can get here with
      # nothing to show (the entry that leads here is not drawn
      # otherwise), and for both of those "the list is empty, so there
      # is no list" is the honest outcome.
      private def open_recent_menu! : Nil
        entries = recent_menu_entries
        if entries.empty?
          # Closed by hand rather than through `@actions["escape"]`,
          # which is the router every other exit in this file uses.
          # This method is reachable from a proc `#build_actions`
          # constructs, and Crystal type-checks a proc literal's body --
          # and every method it calls -- at the point the literal is
          # created, which for that table is *while* `@actions` is
          # still being assigned: one `@actions` reference down this
          # path makes the field itself nilable and the compiler says
          # so ("used before it was initialized"). Nothing is lost by
          # it. Escape's remaining work here (flushing the body,
          # cancelling a drag, disarming a queued removal) is all
          # no-op with a menu on screen.
          @file_menu.close
          @mode = Mode::Tree
          return
        end
        open_menu_with(entries)
      end

      # Opens the `index`th *existing* recent database -- the row drawn
      # at that position by `#recent_menu_entries`.
      #
      # The list is recomputed here rather than snapshotted when the menu
      # opened, so there is one definition of "the recent databases" and
      # one place it is filtered. The window that leaves open is a file
      # deleted between the frame that drew the row and the click that
      # chose it, in which case the indexes shift by one and the wrong
      # (or no) database opens; the `rescue` below is what keeps even
      # that from being worse than an error message.
      #
      # A failed open is the one thing that earns `#forget_recent!` --
      # see `Settings#existing_recent_paths` for why a merely *missing*
      # path does not. `Database.open` raising here means the path is
      # there and is not a database burl can open, which no amount of
      # waiting for a volume to be mounted will fix. The list is then
      # shown again, minus the row that failed, which is also the
      # feedback: the row the user clicked is visibly gone.
      private def open_recent!(index : Int32) : Nil
        return unless path = @settings.existing_recent_paths[index]?
        @file_menu.close
        begin
          open_database!(path)
        rescue ex
          # The exception's class as well as its message: what comes back
          # from pointing `Database.open` at a file that is not one is a
          # `SQLite3::Exception` whose `message` is empty, and "could not
          # open X: " with nothing after the colon reads like burl lost
          # the reason rather than like there wasn't one. Verified by
          # doing it, not assumed.
          STDERR.puts "burl: could not open recent database #{path}: #{ex.class}: #{ex.message}"
          @settings.forget_recent!(path)
          begin
            @settings.save
          rescue save_ex : File::Error
            STDERR.puts "burl: could not update recent list: #{save_ex.message}"
          end
          open_recent_menu!
        end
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

      # --- the file browser: open, create, copy, export ----------------

      private def open_file_browser!(purpose : BrowsePurpose = BrowsePurpose::OpenDatabase) : Nil
        @browse_error = nil
        @browse_purpose = purpose
        # Starts in the directory the current database lives in, which is
        # overwhelmingly where the next one is too -- and it is the one
        # directory this app can name without guessing at the user's
        # habits. That reasoning is weakest for `AttachFile` (the file
        # being attached is as likely to be in ~/Downloads as beside the
        # `.burl`), and it is still the honest default: burl has no
        # last-used-directory memory yet, and inventing a hardcoded
        # ~/Documents would be guessing rather than knowing.
        @file_browser = FileBrowser.new(File.dirname(File.expand_path(@db.path)),
          listing: purpose.listing)
        @mode = Mode::FileBrowser
      end

      private def close_file_browser! : Nil
        @file_browser = nil
        @browse_error = nil
      end

      # The panel's own title, which is also its Nuklear window id -- so
      # the five purposes get five windows rather than one window whose
      # title changes under nuklear's own bookkeeping.
      private def browse_title : String
        case @browse_purpose
        in BrowsePurpose::OpenDatabase   then FILE_BROWSER_TITLE
        in BrowsePurpose::NewDatabase    then "New database"
        in BrowsePurpose::SaveCopy       then "Save a copy"
        in BrowsePurpose::SaveAs         then "Save as"
        in BrowsePurpose::ExportSql      then "Export SQL"
        in BrowsePurpose::ExportMarkdown then "Export Markdown"
        in BrowsePurpose::ExportHtml     then "Export HTML"
        in BrowsePurpose::AttachFile     then "Attach file"
        end
      end

      # The verb on the confirm button. Exhaustive `case ... in` here and
      # in every other per-purpose method: a sixth purpose added later
      # should fail to compile, not silently render a blank button.
      private def browse_confirm_label : String
        case @browse_purpose
        in BrowsePurpose::OpenDatabase   then "Open"
        in BrowsePurpose::NewDatabase    then "Create"
        in BrowsePurpose::SaveCopy       then "Save copy"
        in BrowsePurpose::SaveAs         then "Save as"
        in BrowsePurpose::ExportSql      then "Export"
        in BrowsePurpose::ExportMarkdown then "Export"
        in BrowsePurpose::ExportHtml     then "Export"
        in BrowsePurpose::AttachFile     then "Attach"
        end
      end

      # What a destination purpose will write, in the directory the
      # browser is currently showing: `{stem, extension}`, before the
      # collision check below. Derived from the open database's own name
      # rather than asked for, because there is nowhere to ask -- see
      # `FileBrowser#directories_only?`.
      private def destination_name : Tuple(String, String)?
        base = File.basename(@db.path, FileBrowser::EXTENSION)
        case @browse_purpose
        # The two purposes that pick a file that already exists write
        # nothing and so name nothing.
        in BrowsePurpose::OpenDatabase   then nil
        in BrowsePurpose::AttachFile     then nil
        in BrowsePurpose::NewDatabase    then {"untitled", FileBrowser::EXTENSION}
        in BrowsePurpose::SaveCopy       then {"#{base}-copy", FileBrowser::EXTENSION}
        # No `-copy` suffix, unlike `SaveCopy` directly above: this is
        # the session getting its real name, and for the case that
        # motivates it (a never-saved session, whose `@db.path` is
        # `$PWD/untitled.burl` -- `App.untitled_path`) `base` is already
        # exactly the right proposal, "untitled".
        in BrowsePurpose::SaveAs         then {base, FileBrowser::EXTENSION}
        in BrowsePurpose::ExportSql      then {base, ".sql"}
        # A directory, not a file: "Export Markdown" writes one `.md`
        # per note (`Database#export_markdown`), so the thing being
        # named here is the folder they go in.
        in BrowsePurpose::ExportMarkdown then {"#{base}-markdown", ""}
        # Also a directory, for the same reason: "Export HTML" writes
        # an `index.html` plus one page per note
        # (`Database#export_html`).
        in BrowsePurpose::ExportHtml     then {"#{base}-html", ""}
        end
      end

      # The full path a destination purpose would write right now, or nil
      # for "Open database" (which writes nothing).
      #
      # Never an existing path: `untitled.burl`, then `untitled-2.burl`,
      # and so on. Every write path behind this refuses to overwrite
      # (`Database#save_copy_to`/`#export_sql`/`#export_markdown`, and
      # `Database.create` before all of them), so uniquifying here is
      # what turns "that would have clobbered your backup" from an error
      # message into a filename the user can simply accept -- and it is
      # computed fresh on every frame the hint line is drawn, so it
      # tracks the directory the browser has navigated to.
      def destination_path : String?
        return nil unless browser = @file_browser
        return nil unless name = destination_name
        stem, extension = name
        candidate = File.join(browser.directory, "#{stem}#{extension}")
        suffix = 2
        while File.exists?(candidate)
          candidate = File.join(browser.directory, "#{stem}-#{suffix}#{extension}")
          suffix += 1
        end
        candidate
      end

      # The line under the list: whatever went wrong, or what this panel
      # is about to do. ASCII only, like every other string this app
      # draws -- the font atlas holds raylib's 95 default glyphs and
      # nothing else (HANDOFF.md), so an en dash here would render as
      # tofu.
      private def browse_hint : String
        return @browse_error.not_nil! if @browse_error
        hint = App.file_browser_hint(browse_confirm_label)
        return hint unless @browse_purpose.destination?
        return hint unless path = destination_path
        # "Double-click" first and "Enter" second, now that both work:
        # the mouse is what someone looking at a list of folders reaches
        # for, and a hint that names only the keyboard is why the
        # keyboard was the only way in for as long as it was.
        "writes #{File.basename(path)} here; double-click or Enter opens a folder"
      end

      # Confirms whatever the browser has selected: a directory just
      # navigates (the picker stays open), a file is acted on for real.
      #
      # In a destination purpose there are no file rows at all, so this
      # is navigation and nothing else -- the write is
      # `#confirm_browse_destination` below, on its own button.
      #
      # The `rescue` is deliberately broad, and covers both file-picking
      # purposes for the same reason. Every failure mode of pointing
      # `Database.open` at an arbitrary file the user picked -- deleted
      # between listing and clicking, unreadable, not actually SQLite,
      # a database from a newer schema -- surfaces as a different
      # exception class from a different library, and none of them are a
      # reason to take the whole app down with a note still open in it.
      # Attaching has the same shape plus one failure the schema raises
      # itself (a note cannot hold two attachments of the same name --
      # `sqlar`'s primary key, deliberately left to SQLite by
      # `Burl::Attachments#add`), and it is the case that makes the panel
      # staying open with a message load-bearing rather than tidy: "you
      # already attached a file called that" is something the user can
      # act on by picking a different file, right there in the list they
      # are still looking at.
      private def activate_browser_selection : Nil
        return unless browser = @file_browser
        return unless path = browser.activate
        begin
          case @browse_purpose
          in BrowsePurpose::OpenDatabase
            open_database!(path)
            close_file_browser!
          in BrowsePurpose::AttachFile
            attach_file!(path)
            close_file_browser!
            # Unlike opening a database, which lands in `Mode::Tree` via
            # `#reset_to!`, attaching leaves the app exactly where it was
            # -- so this is the one that has to put the mode back itself.
            @mode = Mode::Tree
          in BrowsePurpose::NewDatabase, BrowsePurpose::SaveCopy,
             BrowsePurpose::SaveAs,
             BrowsePurpose::ExportSql, BrowsePurpose::ExportMarkdown,
             BrowsePurpose::ExportHtml
            return
          end
        rescue ex
          @browse_error = "could not use #{File.basename(path)}: #{ex.message}"
        end
      end

      # Performs a destination purpose against the directory on screen:
      # create the new database, write the copy, write the export.
      #
      # `flush_body!` first, and gated on the *body autosaver* rather
      # than on `@mode == Mode::EditBody` the way `#open_database!` and
      # `#shutdown!` gate theirs. That is not a style difference: by the
      # time this runs the mode is `FileBrowser`, two mode changes past
      # the editor, so a mode check here would never fire and every one
      # of these four operations would read a database missing whatever
      # the user typed just before opening the menu. `Autosaver#dirty?`
      # is the direct question -- "is there an edit in the buffer that
      # SQLite has not seen" -- and it is true exactly when there is
      # something to flush, in any mode.
      #
      # Broad `rescue`, same reasoning as `#activate_browser_selection`:
      # a full disk, a read-only directory or a path that vanished
      # between listing and clicking are all ordinary, and none of them
      # is a reason to lose the session. The panel stays open with the
      # message in it.
      private def confirm_browse_destination : Nil
        return unless @browse_purpose.destination?
        return unless path = destination_path
        begin
          flush_body! if @body_autosaver.dirty?
          case @browse_purpose
          in BrowsePurpose::OpenDatabase   then return
          in BrowsePurpose::NewDatabase    then new_database!(path)
          in BrowsePurpose::SaveCopy       then @db.save_copy_to(path)
          in BrowsePurpose::SaveAs         then save_as!(path)
          in BrowsePurpose::ExportSql      then @db.export_sql(path)
          in BrowsePurpose::ExportMarkdown then @db.export_markdown(path)
          # Whole tree. `Database#export_html` also takes a `root_id`
          # for a subtree, which nothing in the UI reaches yet -- the
          # system menu has no note under the pointer to mean, and the
          # place that does (the tree's right-click menu) is a
          # different file and a different item.
          in BrowsePurpose::ExportHtml     then @db.export_html(path)
          # Guarded out by the `destination?` check above; spelled here
          # so the `in` stays exhaustive.
          in BrowsePurpose::AttachFile     then return
          end
          close_file_browser!
          @mode = Mode::Tree
        rescue ex
          @browse_error = "could not write #{File.basename(path)}: #{ex.message}"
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
      # was clicked by running the layout), and `#draw_file_browser`
      # renders the result last. That is exactly the coexistence contract
      # `burl_ui/nuklear.cr` spells out; burl's own tree/body input never
      # runs this frame because `#update`'s mode dispatch sent the frame
      # here instead, which is the "consumed" boolean in its simplest
      # possible form.
      private def update_file_browser : Nil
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
          # Enter is navigation, always -- go into the selected folder,
          # or (for "Open database") open the selected file. Ctrl+Enter
          # is what commits a destination, because plain Enter cannot be
          # both: a destination browser is a list of folders to walk
          # *into*, and a picker where Enter sometimes descends and
          # sometimes writes a file would be one keystroke away from
          # writing in the wrong place. The chord is the same "hold the
          # modifier" shape every other Ctrl binding here uses.
          confirming = @browse_purpose.destination? && @ctrl_down.call
          @actions[confirming ? "browse-confirm" : "browse-open"].call
          # Opening (or creating) a database leaves `Mode::Tree` behind
          # it (see `#reset_to!`), and building a panel for a browser
          # that is already gone would draw it over the newly-opened
          # tree.
          return unless @mode == Mode::FileBrowser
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

        confirm_clicked = false
        cancel_clicked = false
        activate_after_frame = false
        if Nuklear.nk_begin(ctx, browse_title, bounds, flags.value)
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
                # Double-click does what Enter does -- enter the
                # directory, or act on the file. Keyboard-only
                # activation was the gap: the list looks exactly like
                # every file dialog the user has ever double-clicked in,
                # and Enter is not discoverable from looking at one.
                #
                # *Deferred* rather than called here, and that is not
                # tidiness: activating navigates, which replaces
                # `browser.entries` while this loop is iterating it and
                # while Nuklear is still building rows for the directory
                # we just left. The whole panel would be describing a
                # directory that is no longer open. Recorded now,
                # performed after `nk_end` below.
                activate_after_frame = true if double_click?("browse:#{i}")
              end
            end
            Nuklear.nk_group_end(ctx)
          end

          Nuklear.nk_layout_row_dynamic(ctx, 22.0_f32, 1)
          Nuklear.nk_label(ctx, browse_hint, Nuklear::TEXT_LEFT.value)

          Nuklear.nk_layout_row_dynamic(ctx, 28.0_f32, 2)
          confirm_clicked = Nuklear.nk_button_label(ctx, browse_confirm_label)
          cancel_clicked = Nuklear.nk_button_label(ctx, "Cancel")
        end
        # Always paired, even when nk_begin returned false.
        Nuklear.nk_end(ctx)
        @open_database_nk_frame_built = true

        # Both buttons dispatch through `@actions`, same as the dropdown's
        # entries and the keyboard above: a click here and a scripted
        # `"browse-open"`/`"browse-confirm"` are one code path.
        if cancel_clicked
          @actions["escape"].call
        elsif confirm_clicked
          @actions[@browse_purpose.destination? ? "browse-confirm" : "browse-open"].call
        elsif activate_after_frame
          # The deferred half of double-click (see the loop above).
          # `"browse-open"`, not `#activate_browser_selection` directly,
          # so this lands on the same action the Enter key and a scripted
          # step already go through -- the one-router rule the rest of
          # this file follows.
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
      # in `#update_file_browser` and then the mode changed before this
      # ran (opening a database does exactly that): those draw commands
      # describe a panel that no longer exists, and leaving them in the
      # buffer would draw them over the newly-opened tree on the next
      # frame that renders anything.
      private def draw_file_browser : Nil
        return unless ctx = @nk
        return unless @open_database_nk_frame_built
        @open_database_nk_frame_built = false
        if @mode == Mode::FileBrowser
          Nuklear.draw_nuklear(ctx)
        else
          Nuklear.nk_clear(ctx)
        end
      end
    end
  end
end
