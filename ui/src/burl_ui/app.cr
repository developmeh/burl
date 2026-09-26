require "raylib-cr"
require "raylib-cr/raygui"
require "burl-backend/burl"
require "raylib-widgets/tree_view"
require "raylib-widgets/text_editor"
require "raylib-widgets/syntax_highlighter"
require "raylib-widgets/splitter"
require "raylib-widgets/scrollbar"
require "raylib-widgets/popup_menu"
require "raylib-widgets/clipboard"
require "raylib-widgets/file_browser"
require "raylib-widgets/three_way_merge"
require "./layout"
require "./clay_render"
require "./edit_controller"
require "./body_blocks"
require "./autosaver"
require "./settings"
require "./spell"
require "./footer"
require "./tree_hit"
require "./press_route"
require "./find"
require "./link_picker"
require "./fonts"
require "./rich_text"
require "./shader_cache"
require "./shader_inventory"
require "./shader_trust"
require "./platform"
require "./external_links"
require "./palette"
require "./chrome"
require "./task_list"
require "./search_results"
require "./virtual_note"
require "./search_drawer"
require "./word_list"
require "./overlay"

module Burl
  module UI
    # Everything `ui.cr`'s frame loop needs between one frame and the
    # next: which mode it's in, the tree/body widgets, the mouse/scroll
    # state, the layout numbers recomputed every frame. Pulled out of
    # `ui.cr` into its own class specifically because Crystal does not
    # share top-level local variables across `require`d files (checked,
    # not assumed) -- the ~15 loose locals this used to be (`mode`,
    # `tree`, `body_editor`, `splitter`, the autosavers, ...) had nowhere
    # else to go if `ui.cr` itself was ever going to shrink below one
    # file holding the whole app.
    #
    # Every `app_*.cr` file reopens this one class rather than each
    # owning a fragment of unrelated state -- this file is construction
    # (every ivar's declaration, since Crystal rejects indirect
    # initialization), the keyboard/mouse-model action table, `#update`'s
    # mode dispatch, and the tree's own input handling; `app_draw.cr` is
    # `#draw`'s composition plus the tree rows; `app_body.cr` is the
    # body editor's input and drawing; `app_structured_view.cr` is the
    # read-only views' layout engine, with `app_markdown.cr` and
    # `app_todotxt.cr` the two producers feeding it; `app_settings.cr` is the
    # settings panel; `app_footer.cr` is the footer bar; `app_find.cr`
    # is find-as-you-type; `app_tasks.cr` is the top-level task list,
    # which is the *other* occupant of the outline column and is written
    # on find's own shape for that reason (its raylib-free half is
    # `task_list.cr`, as `find.cr` is find's);
    # `app_context_pane.cr` is the CONTEXT column's frame and its two
    # link sections; `app_attachments.cr` is that column's ATTACHMENTS
    # section, whole -- its query, its rows, its hit testing and the
    # add/open/remove verbs a click on one can mean;
    # `app_manifest.cr` is the ADR-0013 render-harness support;
    # `app_context_menu.cr` is the tree's right-click menu;
    # `app_file_menu.cr` is the File menu and "Open database" browser;
    # `app_rich_text.cr` is the rich-text toolbar and span plumbing --
    # each holds one concern's state/update/draw together, since
    # splitting a concern by *kind* across two growing files is what
    # made every one of them expensive to read.
    # `ui.cr` itself is left as
    # a thin entrypoint: env vars, window setup, the frame loop's own
    # begin/end-drawing bracket, nothing else.
    class App
      # `Tree` and `EditBody` are not "body hidden" and "body shown" --
      # that reading is what made the body pane a hidden mode nobody
      # could discover without knowing Ctrl+E. The body pane is a *view*
      # of the selected note and is drawn in both; the modes differ only
      # in **who has the caret**. `Tree` = keys drive the tree, body
      # shown read-only (no caret). `EditBody` = keys drive the body
      # editor, caret drawn. See `#sync_body_to_selection!` for the one
      # place that keeps the shown body and the tree selection agreeing.
      # `Settings` and `ContextMenu` are both modal overlays over the
      # tree: a floating surface owns the input, Escape or a click away
      # returns to `Tree`. Both are drawn by `RaylibWidgets::PopupMenu`
      # (`burl_ui/app_context_menu.cr` says why the context menu is drawn
      # by burl rather than by a toolkit).
      enum Mode
        Tree
        Rename
        EditBody
        # #525: typing into the guidance section above the note text.
        #
        # Its own mode rather than a sub-state of `EditBody`, on
        # `SpellMenu`'s and `ViewMenu`'s reasoning: a different surface
        # with a different buffer. `EditBody` writes `notes.body`
        # through `BodyBlocks.flush!`; this writes `guidance_blocks`
        # through `Guidance#set`, which re-hashes the guidance object --
        # and that is the load-bearing consequence. **Editing guidance
        # un-accepts it**, because the acceptance row names the hash and
        # the hash has moved. A sub-state sharing the body's flush would
        # have written the rules into the note.
        EditGuidance
        Settings
        ContextMenu
        # The CONTEXT column's view-menu button (#403, #441): a small
        # permanent control beside the matrix/list toggle, listing every
        # `notes.view` a todotxt note can be drawn in -- List, Matrix,
        # Calendar -- with the same `[x]`/`[ ]` markers the tree's own
        # right-click `View:` section already draws. Its own mode rather
        # than a second `ContextMenu` state for the same reason
        # `SpellMenu` is one: different trigger, different pane, and it
        # leaves back to `Tree` because the click that opened it already
        # left `EditBody` on the way in (`PressRoute`'s `LeaveAndClick`,
        # the same handling the toggle button beside it gets). See
        # `app_matrix.cr`.
        ViewMenu
        # The CONTEXT section header's right-click menu (#494): `Show 5 /
        # 10 / 20 / all`, writing the per-section row bound §14 Q5 asks
        # for. Its own mode rather than a second `ContextMenu` state on
        # exactly `ViewMenu`'s and `SpellMenu`'s reasoning above --
        # different trigger, different pane -- and one more besides:
        # every entry of the tree's menu acts on the selected note, and
        # these act on a **region id**. See `app_section_menu.cr`.
        SectionMenu
        # The body pane's right-click menu: hunspell's suggestions for
        # the misspelled word under the pointer (ADR-0022, #115). Its own
        # mode rather than a second `ContextMenu` state because it leaves
        # back to `EditBody` rather than to `Tree` -- it is opened from
        # inside the editor and the caret has not gone anywhere. See
        # `app_spell_menu.cr`.
        SpellMenu
        # The system menu (new/open/save/save a copy/settings/export/
        # quit), and the file browser four of its entries lead to. Both
        # are modal overlays over the tree exactly the way `Settings`
        # already is -- same shape, deliberately, rather than a second
        # mechanism: each gets an `update_*`/`draw_*` pair
        # (`app_file_menu.cr`) and leaves by the one `"escape"` action
        # every other mode leaves by.
        #
        # `FileBrowser` was `OpenDatabase` until the system menu grew
        # four more entries that all need a path chosen ("New
        # database...", "Save a copy...", and the two exports). It is one
        # panel serving five verbs, not five panels -- which one is being
        # served is `@browse_purpose` (`app_file_menu.cr`), and the mode
        # is named for the surface rather than for whichever verb opened
        # it, so that "the file browser is up" stays one fact.
        FileMenu
        FileBrowser
        # The theme editor (#166): sixteen swatches, a colour picker and
        # a hex field, over the tree. A modal overlay over the tree
        # exactly as `Settings` is -- it is opened *from* that panel and
        # Escape goes back to `Tree` -- so it takes the `Settings`
        # shape whole rather than the `SpellMenu` one, and in particular
        # `#editing_body?` gets no arm for it: the keyboard was never in
        # the body. See `app_theme_editor.cr`.
        ThemeEditor
        # Find-as-you-type (Ctrl/Cmd+F, mockup rev 2 frame 4). The first
        # mode here that is *not* a modal overlay over the tree: it takes
        # the outline column's contents rather than floating above them,
        # and is a third place the keyboard can genuinely be -- which is why
        # it is the case the footer's `find` chip exists for
        # (`app_footer.cr`'s `#mode_chip`, which had already reserved
        # it), while every overlay above still falls to `nav`. Leaves by
        # the same one `"escape"` action every other mode leaves by.
        Find
        # The icon picker (ADR-0023 §4, ticket #123) -- the surface that
        # finally writes `notes.icon`. A modal overlay in the tree pane,
        # the same shape `ContextMenu` and `Settings` are, opened from
        # the tree's own context menu and acting on the note that menu
        # selected. See `app_icon_picker.cr`, including for why it is a
        # mode where the wikilink dropdown deliberately is not.
        IconPicker
        # The top-level task list (#180): every todo.txt task in the
        # file, and the same list filtered to one `+project` or one
        # `@context`. The *second* mode that is not an overlay -- it
        # replaces the outline column's contents exactly as `Find` does,
        # and for the same reason it is a mode at all rather than a row
        # in the tree: the tree is notes, an aggregate of task lines is
        # not a note, and it must never become one. `app_tasks.cr` argues
        # that out against the two alternatives the ticket named (a
        # synthetic tree root, a pane).
        #
        # Its own footer chip, like `Find`'s and for the same reason:
        # this is a place the keyboard genuinely is, not an overlay over
        # the tree. `#editing_body?` gets no arm for it -- the keyboard
        # was never in the body -- and `"escape"` needs no cleanup arm,
        # because everything the panel holds is rebuilt on the way *in*
        # (`#open_tasks!`).
        Tasks
        # The search drawer (#496): the strip across the bottom has the
        # keys. Its own mode on `Find`'s terms -- Escape leaves it, a
        # click into a field takes it back -- while the strip itself
        # staying open is `@search_open`'s fact, not the mode's. See
        # `app_search.cr`.
        Search
        # The merge conflict resolver (#149): what a drain could not
        # merge, one row at a time, with the two answers. A modal overlay
        # over the tree, so it takes the `Settings`/`ThemeEditor` shape
        # whole -- `#editing_body?` gets no arm for it (the keyboard was
        # never in the body), it leaves by the one `"escape"` action
        # every other mode leaves by, and its bounds go in
        # `#modal_overlay_bounds`' switch.
        #
        # Reached from `#import_copy!` and not from a menu row, which is
        # the wiring rather than an omission: the queue only ever exists
        # because a drain just made it, so the surface that shows it is
        # where that drain lands. A "Merge conflicts" row reading zero on
        # every day but two is an entry that teaches people to skip over
        # it. See `app_conflicts.cr`.
        Conflicts
        # ADR-0027 (#215): the editable three-way diff a `Conflicts` row's
        # "Edit..." button opens on the one conflict currently on screen.
        # Same modal-overlay shape as `Conflicts` itself -- `#modal_overlay_bounds`
        # gets an arm, `#editing_body?` gets none -- but it leaves back to
        # `Conflicts`, not to `Tree`, because confirming or cancelling an
        # edit is answering *one row* of a queue that is still open, not
        # leaving the resolver. See `app_merge_editor.cr`.
        MergeEditor
        # The preview a drain gets before it happens (#434, #149).
        # `Database#import_report` was written so "the UI and the MCP
        # server" could ask what a drain *would* do; the CLI and the MCP
        # server both ask, and `ui/` never did -- so the one surface
        # where a click lands a merge into the file being edited was the
        # only one that applied without showing anything. Its own mode
        # rather than a confirmation dialog because a drain is not a
        # yes/no question: it names what changes, how many conflicts it
        # would queue, and which base it diffed from. See
        # `app_merge_preview.cr`.
        MergePreview
        # #520 S3: an import link arrived with no burl running, so this
        # one started with no notebook, and the person picks which one
        # to import into -- recent notebooks first, Browse under them.
        # Paul's ruling 1 ("launch, then let the person pick"). See
        # `app_import_pick.cr`.
        ImportPick
        # The personal dictionary's word list (#252): what this `.burl`
        # has learned, and the only place a word can be taken back out.
        # The **third** mode that is not an overlay -- it replaces the
        # outline column's contents exactly as `Find` and `Tasks` do,
        # and for the same reason it is a mode at all rather than a row
        # in the tree: the tree is notes, a table of words is not a
        # note, and it must never become one.
        #
        # Its own footer chip, like those two and for their reason: this
        # is a place the keyboard genuinely is. `#editing_body?` gets no
        # arm -- the keyboard was never in the body -- and `"escape"`
        # gets one line, `#disarm_dictionary!`, which is the only thing
        # the panel holds that is not rebuilt on the way *in*.
        # `app_dictionary.cr` argues the shape out against the three
        # smaller surfaces #252 names.
        Dictionary
        # Ticket #338: the three-way for **one line**, opened by clicking
        # that line's mark in the body editor's gutter.
        #
        # An overlay like `Conflicts` and unlike `Dictionary` -- it gets
        # a `#modal_overlay_bounds` arm -- but it is not centred on the
        # window and that is the whole design. A live-write conflict
        # happens in the note somebody is typing in, about a line that is
        # on screen, so the panel is anchored under its own mark and the
        # surrounding text stays visible. Lifting the person out of that
        # into a modal would throw away the context that makes the
        # decision easy.
        #
        # `#editing_body?` **does** get an arm, and it is `SpellMenu`'s
        # rather than `Conflicts`': this panel is opened from inside the
        # buffer and floats over it, so the caret has not gone anywhere
        # and neither has the editor's rendering. Leaving that arm out
        # was a real bug for one build -- the pane flipped to the
        # rendered view under the panel, which draws no marks, so the
        # panel lost the very anchor it is attached to.
        #
        # It leaves back to whichever mode opened it -- `EditBody` if the
        # caret was in the body, `Tree` otherwise -- because answering
        # one line is not leaving the note. See `app_write_conflicts.cr`.
        LineConflict
        # burl-ui(1), pre-rendered to plain text at build time and shown
        # from the File menu's "Help" row (#352). A modal overlay over
        # the tree, so it takes the `Settings`/`ThemeEditor` shape whole:
        # `#editing_body?` gets no arm (the keyboard was never in the
        # body), `mode_chip` gets no arm either (it is an overlay over
        # the tree, not a third place the keyboard is), and `"escape"`
        # needs no cleanup arm of its own -- `@help_panel` is rebuilt
        # fresh every time the row opens it (`app_actions.cr`), so there
        # is nothing in the panel that is only true while it is open.
        # See `app_help.cr`.
        Help
        # Ticket #394: the panel `"Serve..."` opens -- the passphrase-and-
        # fingerprint display, the "reach the LAN" checkbox, and the
        # Start/Stop button for `Burl::Serve::Host`. A modal overlay over
        # the tree, taking the `Help`/`ThemeEditor` shape whole:
        # `#editing_body?` gets no arm (the keyboard was never in the
        # body), it leaves by the one `"escape"` action every other mode
        # leaves by, and it gets a `#modal_overlay_bounds` arm.
        #
        # **What does not stop at Escape, and is the one way this mode
        # differs from every neighbour above it**: a running
        # `Burl::Serve::Host` is not panel state, it is a live socket, and
        # closing the panel must not silently drop a connection a person
        # on another machine may be mid-fetch through. Escape leaves the
        # mode; stopping the server is its own action, reached from the
        # panel's own "Stop" button, precisely so leaving the panel and
        # stopping the server are two different gestures. See
        # `app_serve.cr`, and ADR-0034 §6's 2026-09-06 amendment for why
        # this mode is allowed to exist at all.
        Serve
        # #563 S6b: the Tracing panel the settings popup's `Tracing...`
        # row opens -- the "send traces to a collector" checkbox, the
        # collector address and CA file, what the exporter's health
        # record currently says, and a button that sends one span and
        # prints its trace id (ADR-0044 §4 and §7).
        #
        # A modal overlay over the tree, taking the `ThemeEditor` shape
        # whole rather than `Serve`'s: `#editing_body?` gets no arm (the
        # keyboard was never in the body), it leaves by the one
        # `"escape"` action every other mode leaves by, it gets a
        # `#modal_overlay_bounds` arm, and -- unlike `Serve` -- **nothing
        # it starts outlives it**, because this panel starts nothing. It
        # writes `settings.json` and reads `Burl::Trace.tracer.health`;
        # installing a tracer is an entry point's job (`Burl::Trace`'s
        # own header). See `app_tracing.cr`.
        Tracing
      end

      ROW_HEIGHT = 22

      # Frames the `writing N.N MB...` indicator is held up before the
      # (blocking) write actually runs. Two, not one, because of the
      # buffer swap: what `#draw` renders this frame is presented at the
      # next one, so a single-frame announcement can be replaced by the
      # post-save frame before it has ever been on screen.
      SAVE_ANNOUNCE_FRAMES = 2

      # How many link-follows `#navigate_back!` can unwind. Bounded
      # because the stack grows on every jump and nothing ever clears
      # it; 64 is well past any real sitting's worth of hopping.
      NAV_HISTORY_MAX = 64

      # Where the tree/body split starts -- `Splitter` (raylib-widgets)
      # owns this at runtime, but the render harness's committed goldens
      # were all recorded with the divider here, so moving this default
      # would be a silent break of every one of them, not just a number.
      INITIAL_TREE_PANE_WIDTH = 380
      DIVIDER_GAP             =  20 # px between the divider and the body pane's left edge

      # The tree divider's drag limits, named rather than left as the
      # two literals `Splitter.new` was called with (#451). #451's
      # clamp on the CONTEXT column reads the minimum, and a clamp
      # reading one number while the splitter enforces another is
      # exactly how the two drift apart.
      TREE_PANE_MIN_WIDTH = 200
      TREE_PANE_MAX_WIDTH = 700

      # The narrowest body pane the CONTEXT column's clamp will ever
      # leave behind (#451). A consequence, not a preference:
      #
      #     500 - 170 - 200 - 40 = 90
      #      |     |     |    `--- DIVIDER_GAP twice -- the divider
      #      |     |     |         strip and the gutter on the body's
      #      |     |     |         other side (see `Layout.pane_row`)
      #      |     |     `------- TREE_PANE_MIN_WIDTH
      #      |     `------------- Settings::MIN_CONTEXT_PANE_W
      #      `------------------- Settings::MIN_WINDOW_WIDTH
      #
      # -- what burl's own narrowest supported window already gives the
      # editor once the tree and the column are both at their minimums.
      #
      # **This is not a claim that 90px is a usable editor.** Whether
      # the editor deserves a chosen floor is a real question and it is
      # deliberately unanswered: nothing in this layout has a body
      # minimum today, Clay's `grow(min: 1)` being the only one, and
      # picking a number here would be answering it by accident. What
      # this guarantees is narrower and is the whole job -- *widening
      # the column* can never take the editor below where the window
      # minimum already put it.
      #
      # It is a constant rather than an expression at the one call site
      # for a reason worth keeping: while #451 was being scoped this
      # arithmetic was got wrong three times in a row, always as 128,
      # by counting one gap and a 2px divider the tree does not have.
      # There was no named number for those readings to contradict.
      BODY_PANE_MIN_WIDTH = 90

      # A title long enough that nothing real hits it, short enough that a
      # held-down key cannot grow a row without bound. Replaces the old
      # `RENAME_BUFFER_SIZE = 256`, which was a *C buffer* length that
      # `Raygui.text_box` wrote into; the field is ours now (see
      # `#draw_rename_field`) and holds a Crystal `String`, so this is a
      # policy about titles rather than a fact about memory.
      RENAME_MAX_CHARS = 255

      # How close together two clicks on the same thing have to be to
      # count as a double-click. 400ms is what desktop toolkits use (GTK
      # and Qt both default to 400, Windows to 500) rather than anything
      # measured here.
      #
      # There is deliberately no pixel-slop companion to this the way
      # `DRAG_THRESHOLD_PX` might suggest: `#double_click?` keys on the
      # *identity of the thing clicked* (a row id, a browser index), not
      # on coordinates, so a second click 3px away is already the same
      # click as far as this is concerned, and one that lands on the next
      # row already is not -- which is the question, asked directly.
      DOUBLE_CLICK_SECONDS = 0.4.seconds

      # Layout constants that don't depend on window size at all --
      # PANEL_W/H, tree_pane_width, body_pane_x/width do (see the
      # per-frame recompute in `#update`), so those are instance
      # variables, not constants here.
      PANEL_X  =  4
      PANEL_Y  =  8
      TEXT_X   = 10
      TEXT_TOP = 10

      # The app's fixed chrome text size -- the popup menus, the settings
      # panel's labels, the context menu and the rich-text toolbar all
      # use it, which is why it lives here rather than in
      # `app_settings.cr` with the panel's own layout constants: chrome
      # deliberately does not balloon with the document font the settings
      # panel controls.
      MENU_FONT_SIZE = 16

      # The system menu, anchored at the footer's bottom-left corner and
      # opening *upward* over the content (mockup rev 2, frame 2) --
      # where it used to hang off the tree pane's top-left corner at
      # `PANEL_X`/`PANEL_Y`, before there was a footer for it to belong
      # to. Same `PopupMenu`, same entries, same `"file-menu"` action:
      # only the anchor moved, which `PopupMenu#open_at` already made a
      # position-only decision (`app_file_menu.cr` predicted exactly this
      # follow-up).
      #
      # Upward means the y it opens at depends on how tall it is, and
      # `PopupMenu` computes its height from the row height it was
      # constructed with -- which is why `@file_menu` is now built with
      # that number stated here rather than left to the widget's default.
      # A menu that grew an entry and silently started opening 22px too
      # low would be a genuinely confusing bug; this way the arithmetic
      # is the widget's own.
      FILE_MENU_X     = 0
      FILE_MENU_ROW_H = ROW_HEIGHT
      FILE_MENU_WIDTH = 160

      # Pixels the pointer must move from its mouse-down point before a
      # press on a tree row becomes a drag rather than a click -- without
      # this, every ordinary click (which never lands at the exact same
      # pixel on press and release) would register as a zero-distance
      # drag-to-reparent instead of a selection.
      DRAG_THRESHOLD_PX = 4
      # Indent width per tree depth, in pixels -- the same "two spaces at
      # ~8px/char" unit `handle_tree_click`'s marker-column hit test and
      # `#draw`'s `"  " * row.depth` indentation already assume, so a
      # dragged row's target depth lines up with wherever it looks like
      # it would land.
      DEPTH_INDENT_PX = 16

      # The page colour used to be `App::BACKGROUND` here, aliasing
      # `Palette::BACKGROUND` so that `ui.cr`'s `clear_background`,
      # every popup panel that fills itself so the text underneath
      # cannot show through, and `app_manifest.cr` could keep the short
      # name they already used.
      #
      # **It is `Palette.background` at every one of those call sites
      # now (#164), and the alias could not survive.** A constant is
      # fixed at compile time; a theme chosen from the settings panel
      # changes the page colour while the app is running, and an alias
      # would have gone on returning `RAYWHITE` after the page stopped
      # being white. There is no way to write that alias correctly, so
      # there is no alias -- which is the same conclusion `Palette`
      # reached about its own ten constants, for the same reason.
      #
      # `HIGHLIGHT` stays a constant, and stays here, because the
      # selection band is chrome rather than ink: it is the app's
      # furniture, not a glyph in the user's note, which is exactly the
      # line `palette.cr`'s scope section draws. `Theme::BURL` records
      # it in `base02` ("Selection Background") and nothing reads that
      # slot; reading it is the smallest first step of #171, which is
      # where the app's furniture becomes themed.
      HIGHLIGHT = Raylib::SKYBLUE
      # The rename field's own fill: pure white against the page's
      # off-white, the ordinary desktop convention for "this is a box you
      # type into". Deliberately *not* `Palette.background` -- the field is drawn
      # over the selected row's highlight, so painting it the page colour
      # would leave the row being renamed looking less active than every
      # other selected row in the app, and would break the render rule
      # that asserts exactly that (`rules.cr`, "renaming row is visibly
      # active"). Caught by that rule, not by looking.
      RENAME_FIELD_BG = Raylib::WHITE
      # Drag-to-reparent visual (docs/design/mockups.html frame 3): the
      # insertion line and the drop-target parent's border. A distinct
      # colour from `HIGHLIGHT` on purpose -- a filled `SKYBLUE` band
      # already means "this is the selection," and the dragged row stays
      # selected throughout the drag, so the drop target needs its own
      # visual language rather than reusing that one for a different fact.
      DRAG_LINE = Raylib::BLUE

      # The face every `#draw_text`/`#measure_text` below renders with.
      # Settable rather than loaded here because loading a font needs a
      # live GL context and `App.new` deliberately runs *before*
      # `Raylib.init_window` (see `ui.cr`) so that constructing an App
      # stays possible with no window at all; `ui.cr` assigns the real
      # one the moment the window is ready. The default is safe to call
      # this early — raylib's `GetFontDefault` reads a static global and
      # simply returns it zeroed before `InitWindow` has filled it in.
      property font : Raylib::Font

      # The bold face of the same family, assigned by `ui.cr` beside
      # `#font=` and for the same reasons (ticket #64). When no bold
      # atlas could be loaded `ui.cr` assigns the *regular* face here,
      # so this is never a font that cannot draw -- a build without a
      # bold path renders bold text in the regular face, which is
      # exactly how burl looked before #64.
      property bold_font : Raylib::Font

      # The oblique pair (ticket #96), on exactly the arrangement above.
      # `ui.cr` assigns the regular face here when no oblique atlas could
      # be loaded, and the *bold* face for a missing bold-oblique, so
      # neither is ever a font that cannot draw. A build without them
      # renders emphasis in the regular face, which is how burl looked
      # before this.
      property oblique_font : Raylib::Font
      property bold_oblique_font : Raylib::Font

      getter mode : Mode
      getter tree : RaylibWidgets::TreeView(Note)
      getter body_editor : RaylibWidgets::TextEditor

      # The rename row's field (#188). These two used to be stored state
      # -- a `String` and a `Bool` -- and are now reads of one
      # `LineEdit`, which is the whole point of the change: "all of the
      # title is still selected" *was* this field's selection model, and
      # it is now one question a real one answers.
      def rename_text : String
        @rename_field.text
      end

      def rename_select_all : Bool
        @rename_field.all_selected?
      end

      @last_click_token : String?
      @last_click_at : Time::Instant

      # The database this App currently has open -- *the* one, not a copy
      # of whichever one it was handed at startup.
      #
      # This exists because `#open_database!` can now swap it. `ui.cr`
      # used to keep its own top-level `db` local and run the end-of-run
      # `save`/`close` against that, which was already a latent bug and
      # became a real one the moment the App could be holding a different
      # database than the local did: the shutdown would have saved and
      # closed the *original* file while leaking the one actually in use.
      # `#shutdown!` (below) is the fix -- the cleanup lives here, where
      # it can only ever see the current `@db` -- and this getter is what
      # lets the few remaining places in `ui.cr` that need the database
      # (the early GL-failure exits) reach the same one rather than a
      # second reference that can go stale.
      getter db : Database
      # The file browser (open a database, or pick where to write a new
      # one/a copy/an export), non-nil only while `Mode::FileBrowser` is
      # up -- see `app_file_menu.cr`.
      getter file_browser : RaylibWidgets::FileBrowser?
      # Set by the File menu's "Quit" entry; `ui.cr`'s frame loop reads it
      # (`until Raylib.close_window? || app.quit_requested?`). Deliberately
      # a flag rather than a `Raylib.close_window` call from inside the
      # menu: that is a mid-frame call into GLFW state the frame loop
      # around it does not expect to have been torn down.
      getter? quit_requested : Bool = false

      # Layout, recomputed every frame by `#update` -- `app_draw.cr` and
      # `app_manifest.cr` both read these afterwards, so they have to be
      # instance state, not method-locals of `#update` itself.
      getter frame : Int32 = 0
      # Read by `ui.cr` to construct `Composite` and `Pacer` (#326), so
      # that the one `Settings.load` this process does is the one those
      # two obey. A second `Settings.load` in `ui.cr` would be a second
      # answer, free to disagree with the panel the user is looking at.
      getter settings : Settings
      # Seconds of frame time this window has accumulated, and the clock
      # `Composite` and `Pacer` measure their half-seconds against
      # (#326).
      #
      # **Not `Raylib.get_time`, and that distinction is the whole
      # reason this exists.** `BURL_UI_FRAME_TIME` pins `get_frame_time`
      # and nothing reaches the absolute clock, so a floor read off
      # `get_time` redraws or does not depending on how fast the machine
      # got from frame 1 to frame 2 -- which made three scenarios fail,
      # and would have made them fail differently on a busier machine.
      # Accumulating the pinned per-frame delta is the same measurement
      # in a clock the harness can hold still, and it stays correct when
      # `Pacer` lowers the frame rate, because a slower frame contributes
      # a proportionally larger delta.
      #
      # #326 built this for `Composite` and `Pacer`. #268 made it the
      # app's only absolute clock: the link picker's debounce, the key
      # repeat timer and the icon shaders' `u_time` all read it now,
      # because each of them was the same bug one file over. So this is
      # no longer a compositing detail with a comment about clocks
      # attached -- it *is* the clock, and a new reader of absolute time
      # anywhere in `App` should reach for this rather than for raylib.
      getter elapsed : Float64 = 0.0
      getter window_w : Int32 = 800
      getter window_h : Int32 = 450
      # The last size this window was seen at while it was **not**
      # maximised (#331), or nil if it has been maximised since its
      # first frame.
      #
      # This ivar is the entire reason the size burl remembers is not
      # simply read at shutdown, and the reason is measurable rather
      # than theoretical. Driving a raylib window through Mutter with
      # `wmctrl` and printing both on every change:
      #
      #     frame 116: max=false 1100x700
      #     frame 206: max=true  1920x1170
      #     frame 325: max=false 1100x700
      #
      # `Raylib.get_screen_width`/`_height` report the *maximised* size
      # while a window is maximised -- correctly; that is the size it
      # is -- so a shutdown-time read of a maximised window would save
      # 1920x1170, which is exactly the number the owner said not to
      # save. The size has to be sampled while it is still true, which
      # means every frame, which means here.
      #
      # That trace is also what confirms `window_maximized?` reports
      # what its name says on this platform, which was worth checking
      # rather than assuming: `IsRenderTextureReady` does not even link
      # here (raylib-cr's bindings are 5.x, the flake links raylib 6.0,
      # which renamed that family to `IsXxxValid`). `IsWindowMaximized`
      # *is* exported by the 6.0 this tree links -- `nm -D` on
      # `libraylib.so` says so -- and the run above says it also tracks
      # a maximise the **window manager** performed, not only raylib's
      # own `MaximizeWindow`. Both halves mattered: a user maximises
      # from the titlebar, and GLFW has to be reading `_NET_WM_STATE`
      # for that to register.
      getter restored_window_size : Tuple(Int32, Int32)? = nil
      # The four pane rectangles Clay placed this frame (#211,
      # ADR-0028). The `@tree_pane_width`/`@body_pane_x`/
      # `@body_pane_width`/`@context_pane_x`/`@context_pane_width` below
      # are reads of these boxes -- see `#apply_pane_row!` -- and every
      # hit test that used to re-assert a pane boundary by hand asks one
      # of these four `#contains?` instead.
      #
      # Kept beside the ivars it feeds rather than replacing them: a lot
      # of drawing code reads those five names, and renaming them in the
      # same change that moved where they come from would have made the
      # diff unreadable.
      getter panes : Layout::Panes = Layout::Panes.zero
      # Zero until `#apply_pane_row!` runs, which is the last thing
      # `#initialize` does with the layout and the first thing every
      # frame does. The defaults exist so the five of them can be
      # assigned from *one* place: Crystal wants a non-nilable ivar
      # assigned directly inside `initialize`, and moving that assignment
      # into a method called from there -- which is the whole point of
      # collapsing the two copies -- means declaring them here instead.
      getter tree_pane_width : Int32 = 0
      getter panel_w : Int32 = 0
      getter panel_h : Int32 = 0
      getter body_pane_x : Int32 = 0
      getter body_pane_width : Int32 = 0
      # How wide a visual row of the body pane may be (ticket #209).
      #
      # A `WrapWidth`, not the column count this was for its whole life,
      # and the difference is the whole ticket: the default carries the
      # pane's width **in pixels** plus the function that measures a
      # segment against it, so a row of `WWWW` and a row of `iiii` break
      # at the same place on screen instead of at the same character
      # count. `Settings#wrap_columns` still produces a column wrap, and
      # `RaylibWidgets::TextEditor` still implements both -- see
      # `#recompute_layout!` for which is chosen when, and `WrapWidth`
      # itself for why a column count is the wrong unit for a
      # proportional font.
      #
      # The 48 columns here are only ever read before the first
      # `#recompute_layout!`, which is the first line of the first
      # frame; they are the same placeholder the column count was.
      getter body_wrap : RaylibWidgets::TextEditor::WrapWidth = RaylibWidgets::TextEditor::WrapWidth.columns(48)

      getter visible_rows : Int32 = 0
      # The CONTEXT column (`app_context_pane.cr`): a fixed width off the
      # right edge, which the body pane above now stops short of. Ivars
      # rather than the methods the footer's geometry uses -- see the
      # geometry note in that file for the difference.
      getter context_pane_x : Int32 = 0
      getter context_pane_width : Int32 = 0

      # The database's size on disk and its note count, refreshed once
      # per frame in `#update` for the footer's file-details zone. Ivars
      # rather than queries at the point of drawing so that `#draw` and
      # `#write_manifest` report the same numbers for the same frame,
      # exactly like every layout value above.
      #
      # `nil` size means there is no file to size -- see
      # `Footer.save_state` for why that is currently unreachable
      # through the app and built anyway.
      getter db_file_size : Int64?
      getter note_count : Int64

      # The selected note's backlinks, refreshed once per frame in
      # `#update` -- see `App#refresh_backlinks` (app_context_pane.cr)
      # for why they are queried there rather than cached beside the
      # body editor in `#sync_body_to_selection!`. `@drawn_backlinks` is
      # what `#draw_context_pane` actually put on screen (truncated to
      # the column's width), for `#write_manifest` to report, exactly
      # like the footer's three text zones.
      getter backlinks : Array(Note)
      getter drawn_backlinks : Array(String)

      # D7's mirror of the pair above: the resolved outgoing links, the
      # link text that resolves to nothing, and what the column actually
      # drew for both (`app_manifest.cr` reports it, the same "ground
      # truth of what was drawn" contract every other recorded list
      # keeps).
      getter links_out : Array(Note)
      # `{id, target}` pairs, not bare target text, since ticket #42 --
      # see `App#refresh_dangling_links!` (app_context_pane.cr) for why
      # two links that read the same are not the same link.
      getter dangling_links : Array(DanglingLink)
      getter drawn_links_out : Array(String)

      # The selected note's attachments, and the rows the CONTEXT column
      # actually drew for them -- the same pair as the two above, on the
      # same per-frame contract, refreshed immediately after them in
      # `#update` (`App#refresh_attachments`, app_attachments.cr).
      #
      # `Array(Attachment)` rather than the display strings the column
      # shows: the rows are clickable now, and opening or removing one
      # needs the kind/id behind it to route on. Formatting stays where
      # it belongs, at the point of drawing.
      #
      # `Array(DrawnAttachment)` rather than the `Array(String)` it was
      # while these rows were only ever read: a drawn row now has to
      # carry its rectangle as well as its text, so that the hit test and
      # the glyphs come from one recording rather than from two
      # computations that can drift. `app_manifest.cr` reports the text
      # half of it, exactly as before.
      getter attachments : Array(Attachment)
      getter drawn_attachments : Array(DrawnAttachment)

      # The attachments API for the currently-open database, the exact
      # counterpart of `@notes` -- a domain class over the same
      # `DB::Database` handle, rebuilt by `#reset_to!` whenever that
      # handle is replaced.
      #
      # Not named `@attachments`, which would be the obvious mirror of
      # `@notes`: that name goes to the *list* above, so that the CONTEXT
      # column's `@attachments.map` reads the way `@backlinks.map` beside
      # it does. Only one of the two can have the plain name, and the one
      # the drawing code touches every frame is the one that earns it.
      @attachment_store : Attachments

      # The personal dictionary of the currently-open database (ADR-0022,
      # ticket #116), and the spellchecker holding its words.
      #
      # Both are per-*file*, which is the whole of #116's decision, so
      # both are rebuilt by `#reset_to!` beside `@attachment_store` and
      # for the same reason -- a `Dictionary` carried across a database
      # swap would query the file that was just closed, and a `Checker`
      # carried across one would go on accepting words from a document
      # nobody is looking at any more.
      #
      # `@speller` is nil for two different reasons that need no telling
      # apart: the setting is off (#117), or no dictionary was baked in
      # and `Checker.open` answered nil. Every reader treats nil as "no
      # spellcheck".
      @dictionary : Dictionary
      @speller : Spell::Checker?
      # This file's pinned settings (ADR-0040): a function of the
      # database, opened where `@dictionary` is and replaced with it.
      @file_settings : FileSettings

      # A `Database#save` that has been announced in the footer and not
      # yet performed, plus the frame the announcement went up on.
      #
      # `Database#save` is synchronous and fast (HANDOFF.md's own bench:
      # ~1-4ms for a 500-note/40MB `.burl`), so a naive "set a flag,
      # save, clear it" would set and clear the flag *between* two
      # frames and `writing N.N MB...` would be a state no eye and no
      # screenshot could ever catch. Making the save asynchronous to fix
      # that would be a much larger change to the durability story than
      # an indicator is worth.
      #
      # So the frame that finds a save due does not perform it: it puts
      # the indicator up and lets the write happen a couple of frames
      # later, by which time the announcement has actually reached the
      # glass. Two frames rather than one because of double buffering --
      # the frame `#draw` renders is presented at the *next* swap (the
      # same fact `ui.cr`'s screenshot code documents from the other
      # side), so a one-frame announcement can be overwritten before
      # anyone sees it. The cost is ~33ms of latency on an autosave that
      # already waited five seconds for the user to stop typing.
      getter? saving : Bool
      @save_announced_frame : Int32

      # When the current unbroken run of unreadable frames began, on
      # `#elapsed`'s clock, or nil while reads are coming back whole
      # (#311). A moment rather than a count of frames since #351, for
      # the reason `TORN_READ_SECONDS_BEFORE_NOTICE` gives: the threshold
      # is two seconds, and two seconds is not a fixed number of frames
      # in a window `Pacer` slows down.
      @torn_read_since : Float64?

      # How many consecutive frames the `.burl` has refused a write, and
      # the frame before which `#write_to_database!` will not try another
      # (#313). The counter is not a display value the way
      # `@torn_read_since` is -- nothing reads it but the backoff, for
      # the reason `WRITE_RETRY_FRAMES_MIN` gives at length.
      @write_refusals : Int32
      @write_retry_frame : Int32

      @accel_down : Proc(Bool)
      @shift_down : Proc(Bool)
      # Alt, the third modifier, added for Alt+Up/Alt+Down (reorder
      # within siblings). Both physical keys, like the two above: the
      # right Alt is `AltGr` on many European layouts and does compose
      # characters there, but nothing in the tree consumes typed
      # characters, so accepting it costs nothing and refusing it would
      # make the binding half-work on those keyboards.
      @alt_down : Proc(Bool)
      @actions : Hash(String, Proc(Nil))

      def initialize(@notes : Notes, @db : Database)
        @font = Raylib.get_font_default
        @bold_font = Raylib.get_font_default
        @oblique_font = Raylib.get_font_default
        @bold_oblique_font = Raylib.get_font_default
        # Every `#measure_text` in the app goes through this. It keys on
        # the font as well as (text, size), so assigning `#font=` later --
        # which `ui.cr` does, once the GL context exists -- needs no
        # cooperation from here.
        @measure_cache = Fonts::MeasureCache.new
        # A *second* cache rather than a `bold` component in the first
        # one's key (ticket #64). `MeasureCache` invalidates by comparing
        # the font it was handed against the one it last saw and clearing
        # on a mismatch -- which is exactly right for one face and
        # pathological for two, since alternating regular and bold spans
        # in a single line would empty the cache on every call and turn a
        # memo into a slowdown. One cache per face keeps that guard
        # doing what it was written to do, adds no hashing to the hot
        # path, and needed no change to the class.
        @bold_measure_cache = Fonts::MeasureCache.new
        # One per face, four faces since #96, on the reasoning directly
        # above: the cache clears on a font mismatch, so sharing one
        # across faces turns a memo into a slowdown on any line that
        # alternates them.
        @oblique_measure_cache = Fonts::MeasureCache.new
        @bold_oblique_measure_cache = Fonts::MeasureCache.new
        # And the pen-position memos behind `#pen_advance`, one per face
        # for the same reason the measure caches are one per face. They
        # are separate from those two on purpose: a measured width and a
        # drawn pen position are different numbers (see
        # `Fonts.pen_advance`), and merging the two memos would force one
        # of them to be rounded on read.
        @pen_cache = Fonts::PenCache.new
        @bold_pen_cache = Fonts::PenCache.new
        @oblique_pen_cache = Fonts::PenCache.new
        @bold_oblique_pen_cache = Fonts::PenCache.new
        # Key repeat's whole state (ticket #32). Nothing repeats until a
        # key is actually pressed, so the initial instant is never read.
        @repeat_key = nil
        @repeat_next_at = 0.0
        @repeat_fires = false
        # The rename field's whole state (#188). A `LineEdit`, not the
        # `String` plus select-all `Bool` this used to be, and not the C
        # `Bytes` buffer it was before that: the text, the caret and the
        # anchor are one object, and `RENAME_MAX_CHARS` is a property of
        # it rather than a check each of its three writers remembered
        # separately.
        @rename_field = RaylibWidgets::LineEdit.new(max_chars: RENAME_MAX_CHARS)
        # `#double_click?`'s two-field memory. A monotonic instant rather
        # than a frame counter, so the window is a real 400ms regardless
        # of frame rate. The initial reading is never compared against
        # anything -- the first click of a session pairs with a nil
        # token and loses on that alone -- it just has to be *a*
        # `Time::Instant`, which has no zero value to reach for.
        @last_click_token = nil
        @last_click_at = Time.instant

        # --- placeholders, immediately replaced by `reset_to!` below ---
        #
        # Everything derived from a `Notes`+`Database` pair is built by
        # `#reset_to!`, which `#open_database!` calls again when the user
        # opens a different file. It would be assigned *only* there if
        # Crystal allowed it, but it does not: assigning an instance
        # variable inside a method `initialize` calls is rejected outright
        # ("instance variable '@tree' ... was not initialized directly in
        # all of the 'initialize' methods ... Indirect initialization is
        # not supported" -- checked against the compiler, not assumed).
        #
        # So these are deliberately the emptiest possible values rather
        # than a second copy of the real construction: `reset_to!` on the
        # last line of this method replaces every one of them, and a real
        # duplicate is exactly what would drift out of step with it later.
        @tree = RaylibWidgets::TreeView(Note).new([] of Note)
        @ctl = EditController.new(@notes, @tree)
        # #507: the saved-view band is the second projection of the query
        # the tree is the first projection of, so every verb that changes
        # the set of notes rebuilds both. `EditController#refresh` is the
        # one place all of them funnel through -- undo and redo included,
        # which is how this stopped being a pair of special cases in the
        # action table.
        @ctl.on_notes_changed = -> { seed_smart_views! }
        # #538: an undo of the archive gesture acknowledges itself --
        # `un-archived "Foo"` -- so a person knows the key landed. It
        # carried a count of versions the undo could not restore until
        # that premise was refuted (`EditController#archive_selected`);
        # it restores everything a delete undo restores. Wired at BOTH
        # construction sites, here and in
        # `#reset_to!`, because a reporter set in one of them is a
        # sentence that goes missing after opening a second database and
        # nowhere else, which is the shape of bug that gets found by a
        # person and never by a spec.
        @ctl.on_archive_undone = ->(title : String) do
          say_status!(Footer.un_archived_note(title))
        end
        @mode = Mode::Tree
        @body_editor = RaylibWidgets::TextEditor.new
        @body_base = [] of Blocks::Block
        @body_entry_text = {} of String => String
        @body_note_id = nil.as(Int64?)
        # The `format` and `rich_spans` of the note `@body_editor` is
        # currently holding -- deliberately *not* re-derived from
        # `@tree.selected_row` at the point of use, even though the two
        # agree for almost the whole frame. `#sync_body_to_selection!`
        # flushes the outgoing note *after* the selection has already
        # moved, so during that flush the selected row is the note being
        # arrived at and these two are the note being left. Reading the
        # format off the selection there would write one note's spans
        # against another note's format.
        @body_format = nil.as(String?)
        # The selected note's `notes.extension` (ticket #160), beside
        # `@body_format` and loaded from the same row for the same
        # reason: the CONTEXT column's EXTENSION control and
        # `#code_language` both read the ivar rather than the row, so
        # neither can be looking at a different note than the pane is.
        @body_extension = nil.as(String?)
        # The selected note's `notes.view` (ticket #325), beside those
        # two and loaded from the same row for the same reason: the
        # matrix renderer and the CONTEXT column's VIEW control both
        # read the ivar rather than the row, so neither can be looking
        # at a different note than the pane is drawing.
        @body_view = nil.as(String?)
        @rich_spans = [] of RichText::Span
        # #545: whether the column this buffer came from could be read at
        # all, the bytes themselves when it could not, and the text its
        # offsets describe. Reset together with the spans, because a
        # stale one of these would describe a different note.
        @rich_spans_unreadable = false
        @rich_spans_stored = nil.as(String?)
        @body_text_at_load = ""
        # An edit `RichText.diff` cannot describe, waiting for the next
        # `#sync_rich_spans!` to apply *instead* of the before/after
        # compare (#187): `{rows and their deltas, the body text they
        # were measured against}`, and `nil` the rest of the time.
        # `#shift_rich_spans_by_row!` says why a multi-line indent is
        # that edit, and why the description travels to the one place
        # that maps spans rather than the remap being done on the spot.
        @rich_row_shifts = nil.as(Tuple(Array({Int32, Int32}), String)?)
        @tree_scroll = RaylibWidgets::Scrollbar.new
        @body_scroll = RaylibWidgets::Scrollbar.new
        @drawn_rows = [] of DrawnRow
        # Where `#draw_drag_target` actually put the drop visual this
        # frame, as `{row index, y}` -- the outlined parent and the
        # insertion line, `nil` on a frame that drew neither (#508).
        #
        # The *drawn* position rather than the target the model resolved,
        # and that distinction is the only reason these exist.
        # `#insertion_index_for` was right about the row throughout #508
        # and the drawing was a band-height above it, so a field
        # reporting what the app *meant* would have read identically
        # before and after the fix and asserted nothing. `matrix_drag`
        # one pane over is deliberately the other way round, because
        # there it is the hit test that goes wrong -- see its own note in
        # `app_manifest.cr`.
        @drag_target_parent = nil.as(Tuple(Int32, Int32)?)
        @drag_target_line = nil.as(Tuple(Int32, Int32)?)
        @body_lines = 0
        @body_drawn = ""

        # Find-as-you-type state (`app_find.cr`). The query string, the
        # scope chip it runs under, whatever the last run produced, and
        # which hit is highlighted -- `@find_selected` indexes
        # `@find_results.hits`, which `Find` returns in display order
        # precisely so that this one number means the same thing to the
        # arrow keys and to the draw loop.
        #
        # `@find_results` starts as the shared empty value rather than
        # running a query here: `App.new` has no window yet, and an
        # empty query is not a search anyway.
        @find_field = RaylibWidgets::LineEdit.new(max_chars: FIND_QUERY_MAX_CHARS)
        @find_scope = Find::Scope::All
        @find_results = Find::EMPTY
        @find_selected = 0
        @find_scroll = RaylibWidgets::Scrollbar.new

        # The top-level task list's state (`app_tasks.cr`, ticket #180):
        # the tag vocabulary the chips are drawn from, which chip is lit,
        # the tasks that chip selects, the rows they group into, and
        # which task is highlighted -- `@tasks_selected` indexes
        # `@tasks`, and `TaskList::Row#task_index` is an index into the
        # same array, precisely so that one number means the same thing
        # to the arrow keys and to the draw loop.
        #
        # All empty here rather than scanned: `App.new` has no window
        # yet, and a scan is what *opening the panel* costs
        # (`Burl::Tasks` prices it and says outright that it is a view
        # opening, not a frame). A frame that never opened this panel
        # therefore reports zero tasks and no tags in the manifest, which
        # is a true statement about a file nothing has asked about.
        #
        # `@tasks_filter` is deliberately not in `Settings`: which tag
        # you were last looking at is a moment, not a preference, and
        # `#open_tasks!` clears it anyway.
        @tasks_tags = [] of TaskList::Tag
        @tasks_filter = nil.as(TaskList::Tag?)
        @tasks = [] of Burl::Tasks::Task
        @tasks_selected = 0
        @tasks_scroll = RaylibWidgets::Scrollbar.new
        # The references this session holds and the one in the main pane
        # (`virtual_note.cr`, #495; ADR-0041), with the shown note's last
        # layout beside them: the lines, one task index per line for the
        # list lens's hit test, and the header's notice about the last
        # write. Empty here for the reason the task list above is:
        # opening one is what a scan costs.
        @references = [] of VirtualNote::Reference
        @shown = nil.as(VirtualNote::Reference?)
        @virtual_memo = nil.as({Tuple(UInt64, String?, Int32, Int32, UInt64, Bool, Int32, Array(Int32), String, Int32, Int32), Array(StyledLine)}?)
        @virtual_rows = [] of Int32?
        @virtual_notice = nil.as(String?)
        # The search drawer (`app_search.cr`, #496): whether the strip is
        # up, the one query every control rewrites, the two fields, which
        # of them has the keys, the names the last `in:` could not
        # resolve, and the reference the last Enter produced.
        @search_open = false
        @search_query = Search::Query.new
        @search_field = RaylibWidgets::LineEdit.new(max_chars: SEARCH_MAX_CHARS)
        @search_scope_field = RaylibWidgets::LineEdit.new(max_chars: SEARCH_MAX_CHARS)
        @search_focus = SEARCH_FOCUS_FIND
        @search_unknown = [] of String
        @search_transient = nil.as(VirtualNote::Reference?)
        @search_result = nil.as(Search::Document?)
        # The query `@search_result` answers. Nil exactly when there is
        # no result, which is why `#search_stale?` asks about the result
        # first and never reads a nil as "the query changed".
        @search_result_query = nil.as(Search::Query?)
        # The filters row's field and picker (#507): whether the field
        # has replaced the `+ filter` button, what is typed in it, the
        # file's counted vocabulary read when it opened, and the rows on
        # offer with the one selected.
        @search_filter_open = false
        # Which group the `+ filter` affordance belongs to (#507 AC 3).
        # Retained rather than derived: a completion opened on group 2
        # must still be adding to group 2 three keystrokes later, and
        # retained state is something `BURL_UI_SCRIPT` can set where a
        # menu selection is not. Read through `#search_filter_group`,
        # which clamps it -- the group may be gone by the time it is
        # asked.
        @search_filter_group = 0
        @search_filter_field = RaylibWidgets::LineEdit.new(max_chars: SEARCH_MAX_CHARS)
        @search_vocabulary = [] of Burl::Search::Vocabulary::Entry
        @search_picker_rows = FilterPicker::EMPTY
        @search_picker_for = ""
        @search_picker_selected = 0
        @search_picker_scroll = RaylibWidgets::Scrollbar.new
        # #498's results document: the rows the last layout drew,
        # for `#results_row_at` to resolve a click against. The same
        # shape and the same reason as `@virtual_rows` above.
        @results_rows = [] of SearchResults::Row
        @results_last = nil.as(Burl::Search::Document?)
        @results_dropped = nil.as(SearchResults::Dropped?)

        # The personal dictionary's panel (`app_dictionary.cr`, #252):
        # the words the file has learned, which one is highlighted, the
        # virtualised view over them, and which one has been asked about
        # but not yet removed.
        #
        # Empty here rather than read, on `@tasks_tags`' argument one
        # panel over: `App.new` has no window yet, and the `SELECT` is
        # what *opening the panel* costs. A frame that never opened it
        # reports no words in the manifest, which is a true statement
        # about a table nothing has asked about.
        #
        # `@dictionary_armed` is an index into `@dictionary_words`, not a
        # word: the question on screen is about the row the highlight is
        # on, and the two must move together or a confirmed removal takes
        # a word the question never named. Everything that can move the
        # list clears it -- see `#refresh_dictionary!`.
        @dictionary_words = [] of String
        @dictionary_selected = 0
        @dictionary_scroll = RaylibWidgets::Scrollbar.new
        @dictionary_armed = nil.as(Int32?)

        # Drag-to-reparent state -- see `#handle_tree_mouse`. `@press_item_id`
        # is set on mouse-down and cleared on release; `@drag_item_id` only
        # becomes non-nil once the pointer has actually moved past
        # `DRAG_THRESHOLD_PX`, which is what distinguishes an in-progress
        # drag from an ordinary click still being decided.
        @press_item_id = nil.as(Int64?)
        @press_x = 0
        @press_y = 0
        @drag_item_id = nil.as(Int64?)
        @drag_target = nil.as(RaylibWidgets::TreeView::DropTarget(Note)?)

        # Did the press that started the gesture currently under the
        # mouse select a word in the body (#231)? Written by both of the
        # body's press sites -- `#handle_click`'s body arm and
        # `#update_edit_body`'s -- and read only by the latter's drag
        # path, which must not sweep away a selection the same gesture's
        # press just made. Here rather than in `app_body.cr` for the
        # reason that file's header gives: Crystal rejects indirect
        # initialization, so every ivar is declared in this `initialize`
        # whatever else owns it.
        @body_word_selected = false

        # ...and did it land on the rich-text toolbar (#98)? The same
        # latch one gesture over, and here for the same declaration
        # reason. A press on the strip is answered and returned in
        # `#update_edit_body`'s routing block, but a real click stays
        # down for several frames after it, and those frames reach the
        # caret block with the pointer over a strip `#in_body_pane?`
        # says yes to -- so the drag path moved the selection's active
        # end to wherever the pointer had got to, and `B` then `I`
        # styled different characters.
        #
        # Written on the press and cleared when the button comes back
        # up, so it answers "did this gesture start on the toolbar",
        # not "is the pointer over the toolbar" -- a sweep that starts
        # in the text and wanders up onto the strip is still a drag.
        @body_toolbar_press = false

        # App-level preferences (currently just font size) -- loaded once
        # at startup and saved back immediately on every change (a JSON
        # file this small doesn't need the body editor's debounce), not
        # per `.burl` file (see `Settings`'s own comment for why).
        @settings = Settings.load
        # Which `.burl` files this person has agreed to run GLSL from
        # (ADR-0023 §5, ticket #124). Loaded once and outliving every
        # database swap, exactly like `@settings` above and for the
        # identical reason: it describes the person, not the document.
        # See `shader_trust.cr` for why it is not a field on `Settings`.
        #
        # The path is captured here rather than re-read from the
        # environment on every save, so a `BURL_UI_SHADER_TRUST` that
        # changed mid-session could not make a grant land in one file and
        # the next in another.
        @shader_trust_path = ShaderTrust.default_path
        @shader_trust = ShaderTrust::Store.load(@shader_trust_path)
        # Per-database, recomputed by `#reset_to!`. Given values here
        # because Crystal rejects indirect initialization, and given the
        # *safe* values: no shaders known, nothing trusted. If
        # `#refresh_shader_trust!` ever failed to run, this is the state
        # it would be failing into, and it is the state where nothing
        # executes.
        @shader_count = 0
        @shader_digest = nil.as(String?)
        @shaders_trusted = false
        @shader_offer_dismissed = false
        # The strip's height is latched once per frame rather than read
        # live, so that a shader arriving mid-frame cannot resize every
        # pane between the hit tests and the draw (ticket #129). False
        # here, and false is also the safe value: `#settle_shader_offer!`
        # runs from `#recompute_layout!` before the first frame is drawn,
        # so the only thing this default decides is that a window which
        # somehow never laid out reserves nothing.
        @shader_offer_shown = false
        # The compiled programs (ADR-0023 §2, ticket #121). One per
        # process because a GL program belongs to one context, and burl
        # has one -- so this outlives every database swap exactly as
        # `@shader_trust` does, and for a different reason: the key is
        # the source's content hash, so the identical diamond in two
        # notebooks is one program either way. Its logfile path is
        # resolved now, once, for the reason `@shader_trust_path` above
        # is. Nothing compiles here; see `app_shader_icons.cr`.
        @shader_cache = ShaderCache.new
        # The text palette, before anything can draw with it (#164).
        # `Palette` is module state rather than something `App` holds,
        # because everything that draws a glyph reaches it directly and
        # threading a `Theme` through eleven call sites would be a
        # parameter nobody could forget to pass *and* nobody could see.
        # An id `Theme.find?` does not know -- a scheme removed since
        # this `settings.json` was written, or one a newer burl added --
        # falls back to burl's own rather than raising, matching what
        # `Settings#theme_index` shows in the dropdown for it. Since
        # #166 that resolution also has to rebuild `"custom"` out of
        # sixteen stored hex strings, which is why it is a method
        # (`#settings_theme`, app_theme_editor.cr) rather than the one
        # expression it used to be.
        Palette.current = settings_theme
        # The spellchecker (ADR-0022) and this file's personal dictionary
        # (#116) are both opened by `#reset_to!` at the bottom of this
        # method, because both are functions of the *database* rather
        # than of the session -- the words hunspell is told about come
        # out of the file, so the two cannot be opened at different
        # times. These are what the compiler needs to see assigned here;
        # `#reopen_speller!` is what actually decides.
        @dictionary = Dictionary.new(@db.db)
        @speller = nil
        # The file's pins (ADR-0040) go onto `@settings` before anything
        # reads an effective value, and the palette is resolved again
        # afterwards because the theme may be one of them -- the line
        # above this block chose a scheme off settings.json alone.
        @file_settings = FileSettings.new(@db.db, @db.merkle)
        load_pins!
        Palette.current = settings_theme
        # Wider than `PopupMenu`'s 160px default so both blocks of the
        # settings panel share one edge -- the form block's labels and
        # controls need the room, and a popup narrower than the form
        # above it would read as two panels rather than one.
        @settings_menu = RaylibWidgets::PopupMenu.new(width: SETTINGS_PANEL_W)
        # The one piece of per-frame state a raygui control needs kept
        # for it: an immediate-mode dropdown is handed its own open/
        # closed flag every frame and returns "the user clicked me,
        # flip it" rather than remembering anything itself (checked
        # against `GuiDropdownBox` in raygui.h -- it takes `editMode` as
        # a plain `bool` and never writes to it). The checkbox and the
        # spinners need nothing like this: they mutate their value
        # through the pointer they are given and are done.
        @wrap_dropdown_open = false
        # The THEME row's own copy of the same flag (#164). A second
        # `Bool` rather than one "which dropdown is open" index because
        # raygui's contract is per control: each `GuiDropdownBox` is
        # handed *its* `editMode` every frame, and an index would have
        # to be unpacked back into two booleans at both call sites.
        @theme_dropdown_open = false
        # The settings form's scroll offset (#330) -- the *wanted* one.
        # `App#settings_scroll` clamps it against a `Overlay::Scroll`
        # derived from the live window every time it is read, so this
        # ivar is a request rather than a state and a resize can never
        # strand it out of range. Written only by `#update_settings`,
        # which is what makes the offset a frame uses fixed before that
        # frame is drawn -- see `Overlay::Scroll` for why that matters.
        @settings_scroll_row = 0
        # The theme editor's two pieces of state (#166): which of the
        # sixteen slots is selected, and what is in the hex field.
        #
        # Here rather than in `app_theme_editor.cr` for the reason every
        # other reopened file's ivars are here -- Crystal rejects
        # indirect initialization, so `initialize` has to name them all.
        #
        # There is deliberately no third ivar holding the theme being
        # edited. `Palette.current` is the theme being edited: it is
        # what the app draws with, `Theme` is a struct so there is
        # nothing to alias, and a copy here would be a second answer to
        # "what colours are we looking at" that could disagree with the
        # screen.
        @theme_slot = 0
        @theme_hex_field = RaylibWidgets::LineEdit.new(max_chars: THEME_HEX_MAX_CHARS)
        # Whether the mouse button that opened the editor is still
        # down. One frame's worth of "this press was not for you" --
        # `#open_theme_editor!` says what happens without it, and it is
        # not a hypothetical.
        @theme_press_swallowed = false
        # The File dropdown, the same widget the settings panel uses --
        # `PopupMenu`'s own comment calls out "a menu-bar dropdown (open
        # below a label)" as the second shape it was built for, and this
        # is that shape.
        # Row height and width stated rather than defaulted: the menu now
        # opens *upward* from the footer, so `#build_actions` has to know
        # how tall it will be before it can say where its top edge goes
        # (see `FILE_MENU_X`).
        @file_menu = RaylibWidgets::PopupMenu.new(row_height: FILE_MENU_ROW_H, width: FILE_MENU_WIDTH)
        # The rows `#open_menu_with` could not fit above the footer, and
        # that `More >` is holding for the next page (#191). Empty
        # whenever the menu fit, which at every window size anybody
        # actually uses is always -- see that method.
        @file_menu_overflow = [] of RaylibWidgets::PopupMenu::Entry
        @file_browser = nil.as(RaylibWidgets::FileBrowser?)
        @browse_error = nil.as(String?)
        @browse_notice = nil.as(String?)

        # Mouse widgets (raylib-widgets): the divider drag, and the
        # tree/body panes' scroll position. Both start life owning
        # exactly the fixed values `ui.cr` used to hardcode (380, and
        # the keep-selection-visible arithmetic that used to be inlined
        # in the draw loop), so a default run's first frame is pixel-
        # identical to before either widget existed -- verified by the
        # unchanged golden images, not assumed.
        #
        # The splitter is *not* rebuilt by `#reset_to!`: where the user
        # put the divider is a property of the window, not of the file
        # being looked at, so opening a different database leaves it
        # where it was. The two scrollbars are rebuilt, because a scroll
        # offset into the old file's rows means nothing in the new one.
        @splitter = RaylibWidgets::Splitter.new(position: INITIAL_TREE_PANE_WIDTH,
          min: TREE_PANE_MIN_WIDTH, max: TREE_PANE_MAX_WIDTH)

        # The CONTEXT column's own divider (#451), and the one thing to
        # know before reading it anywhere else: **it is driven in width
        # space, not in x**. Its `position` is how wide the column is,
        # and `#update` is fed `@window_w - mouse_x` rather than
        # `mouse_x`.
        #
        # That is what lets its `min`/`max` be constants. `Splitter`
        # takes its bounds once and exposes no setter, while the
        # column's left *edge* moves with every window resize -- so an
        # x-space splitter would need bounds it has no way to be given.
        # In width space the bounds are 170 and 700 at every window
        # size, and `near?` still answers the same question it does for
        # the tree: `|width - position| <= tolerance` is
        # `|mouse_x - (window_w - position)| <= tolerance`, the same
        # pixels under the same pointer.
        #
        # Unlike `@splitter` this one is *restored* from preferences
        # (#451 asked for the width to persist), which is also why it is
        # not rebuilt by `#reset_to!`: like the divider, where the user
        # put the column is a property of the window rather than of the
        # file being looked at. The tree divider still does not persist,
        # which predates this ticket and is not changed by it.
        @context_splitter = RaylibWidgets::Splitter.new(
          position: initial_context_pane_width,
          min: Settings::MIN_CONTEXT_PANE_W,
          max: Settings::MAX_CONTEXT_PANE_W)

        # Two-tier autosave (HANDOFF.md's previously-open question): a
        # short debounce flushes the in-memory `TextEditor` buffer into
        # `Notes#set_body` -- a single cheap `UPDATE`, WAL-protected the
        # instant it runs -- so an in-progress edit doesn't sit undurable
        # in memory for minutes just because the user hasn't pressed
        # Escape yet. A longer debounce drives the actual `Database#save`
        # (WAL checkpoint + lean-tail ZIP rebuild), which is O(every
        # note) and not worth paying on every keystroke now that WAL
        # (not `#save`) is what makes committed writes crash-safe --
        # `#save`'s remaining job is keeping the derived tail fresh and
        # bounding WAL file growth.
        #
        # The tail autosaver's ceiling is the one the user can now see
        # and set (`Settings#autosave_interval_seconds`, default 30s,
        # replacing the 60 that was hardcoded here). That tier and not
        # the body one, because `Database#save` is what "autosave" means
        # to someone watching a file: the body flush is a sub-second
        # detail of not losing a half-typed sentence, has its own 1.5s
        # debounce, and is not something a preference should be able to
        # push out to ten minutes.
        @body_autosaver = Autosaver.new(idle_seconds: 1.5, max_interval_seconds: 15.0)
        @tail_autosaver = Autosaver.new(idle_seconds: 5.0,
          max_interval_seconds: @settings.autosave_interval_seconds.to_f64)

        # The pane geometry, given real values here rather than left at
        # the getters' zeros until the first `#update`, because
        # `#in_body_pane?` has an upper bound and `#run_script`
        # hit-tests against it *before* any frame has run: a zero-width
        # body pane made every scripted click into the editor land in
        # the tree instead. Found by the render harness, which failed
        # `body-click-to-edit` and `body-two-carets-typed` the moment
        # the bound went in.
        #
        # The five formulas that used to stand here -- byte-identical to
        # the five in `#recompute_layout!` except for reading
        # `INITIAL_TREE_PANE_WIDTH` where that one reads
        # `@splitter.position` -- are gone (#211). The divider's starting
        # position is still the only difference between the two calls,
        # but it is now an *argument* to one layout rather than the first
        # line of a second copy of it.
        apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
        @backlinks = [] of Note
        @drawn_backlinks = [] of String
        # D7's other half of the same pair. `@links_out` is the resolved
        # edges (`Notes#links_out`); `@dangling_links` is the link
        # *text* that names no note -- unknowable from the `links` table,
        # since an unresolved link has no row to be. Both are refreshed
        # per frame beside `@backlinks`.
        @links_out = [] of Note
        @dangling_links = [] of DanglingLink
        @drawn_links_out = [] of String
        # What `#navigate_back!` unwinds: note ids, pushed by every
        # link follow. Not a general undo of the selection -- arrowing
        # around the tree pushes nothing, because "back" after a *jump*
        # is the only case where the user cannot see where they came
        # from.
        @nav_history = [] of Int64
        @attachment_store = Attachments.new(@db.db)
        @attachments = [] of Attachment
        @drawn_attachments = [] of DrawnAttachment

        # Footer state. The three text fields are recorded by
        # `#draw_footer` at the moment it draws them and read back by
        # `#write_manifest`, the same "ground truth of what was actually
        # drawn" contract `@drawn_rows` follows -- a manifest that
        # recomputed them would be free to disagree with the pixels.
        @db_file_size = nil.as(Int64?)
        @note_count = 0_i64
        # #230: how many rows `merge_conflicts` is still holding. The
        # footer's file zone reports it and the system menu's "Resolve
        # conflicts (n)" row is both drawn and counted from it.
        #
        # Deliberately *not* `app_conflicts.cr`'s `@conflicts`, which is
        # the resolver's snapshot of a queue it is currently showing and
        # is 0 until the panel has been opened. This one is a count over
        # the table, and is the number that has to be right on the frame
        # a database with a stranded queue is first drawn.
        # `#refresh_queued_conflicts` is the only writer.
        @queued_conflicts = 0
        @guided_notes = Set(Int64).new
        @guidance_view = nil.as(GuidanceView?)
        @unaccepted_notes = Set(Int64).new
        # ADR-0015/ticket #30: the last `PRAGMA data_version` seen, and
        # the frame an external change was last adopted on (for the
        # footer's transient notice). Baselined by `#reset_to!`, since a
        # different database has an unrelated counter.
        @db_data_version = 0_i64
        @external_change_frame = -EXTERNAL_CHANGE_FRAMES
        # #311: when the current run of unreadable frames began (nil
        # while the file is readable -- `#note_torn_read!` sets it on the
        # first failure of a run, so a frame in which two separate reads
        # fail still starts one run), and whether a reload got part-way
        # through before one did. Both are reset by `#reset_to!` for the
        # same reason `@db_data_version` is: they describe a file this
        # app has stopped looking at.
        @torn_read_since = nil
        @reload_incomplete = false
        @saving = false
        @save_announced_frame = 0
        # #313's pair, the write side of the two above and reset by
        # `#reset_to!` for the identical reason: a run of refusals is a
        # fact about a file, and the new one has not refused anything.
        @write_refusals = 0
        @write_retry_frame = 0
        @footer_file_text = ""
        @footer_save_text = ""
        @footer_chip = Footer::NAV

        # The accelerator modifier -- Ctrl everywhere, and Command as
        # well on macOS (ticket #118).
        #
        # It was `@ctrl_down` and hardcoded to Control alone, which made
        # every one of burl's twelve chords reachable on a Mac only by
        # pressing a key no Mac user's hands go to. The rename is not
        # cosmetic: the name is what a reader trusts about which physical
        # key this is, and "ctrl" stopped being the answer here.
        #
        # **Both, not either.** Command is what macOS expects and Control
        # is what somebody arriving from Linux will press; accepting both
        # costs one `||` and no ambiguity, because burl binds nothing to
        # Control on darwin that Command should not also reach.
        #
        # A compile-time `flag?(:darwin)` rather than a runtime check,
        # for the reason every other platform decision here is
        # compile-time: this runs inside the per-frame input poll.
        #
        # No character can leak past this. GLFW only fires its character
        # callback when the keypress is "plain", and both backends
        # exclude exactly these modifiers -- `!(mods & GLFW_MOD_SUPER)`
        # in `cocoa_window.m`, `!(mods & (GLFW_MOD_CONTROL |
        # GLFW_MOD_ALT))` in `x11_window.c`, with `input.c` gating the
        # callback on it. So the `else` branches that drain
        # `GetCharPressed` cannot receive a chord's letter and no
        # defensive drain is needed here. Read out of the GLFW raylib
        # bundles, not assumed -- it was the open question on #118.
        @accel_down = -> {
          {% if flag?(:darwin) %}
            return true if Raylib::KeyboardKey::LeftSuper.down? ||
                           Raylib::KeyboardKey::RightSuper.down?
          {% end %}
          Raylib::KeyboardKey::LeftControl.down? || Raylib::KeyboardKey::RightControl.down?
        }
        @shift_down = -> { Raylib::KeyboardKey::LeftShift.down? || Raylib::KeyboardKey::RightShift.down? }
        @alt_down = -> { Raylib::KeyboardKey::LeftAlt.down? || Raylib::KeyboardKey::RightAlt.down? }
        # `#import_pick_actions` (#520 S3) are the picker's own names,
        # kept beside the picker rather than in the 429-line table --
        # the direction Paul chose for that table on 2026-09-22.
        @actions = build_actions.merge(import_pick_actions).merge(read_actions)

        reset_to!(@notes, @db)
      end

      # (Re)builds everything that is a function of one `Notes`+`Database`
      # pair. Called once from `#initialize` and again from
      # `#open_database!` -- the two ways an App can come to be looking at
      # a database, deliberately sharing one implementation so "open a
      # different file" and "start up against a file" cannot diverge.
      #
      # What is *not* here is as deliberate: `@settings`, `@splitter`, the
      # font, the action table and the two autosavers all outlive a
      # database swap, because none of them describe the document. The
      # autosavers are reset rather than replaced (`#saved` clears the
      # dirty flag and the timers) -- a pending "this needs saving" from
      # the file just closed must not survive into the new one, where it
      # would trigger a `Database#save` of something nothing had edited.
      private def reset_to!(notes : Notes, db : Database) : Nil
        @notes = notes
        @db = db
        # Rebuilt, not reused: `Attachments` holds the `DB::Database` it
        # was constructed with, so an instance carried across a database
        # swap would keep querying the file that was just closed -- the
        # same reason `Notes` is handed in freshly by every caller here.
        @attachment_store = Attachments.new(db.db)
        # The same rule, one layer further: the personal dictionary is
        # this file's (#116), so the checker holding its words is too.
        # `#reopen_speller!` closes the old handle rather than
        # subtracting from it -- see `Checker#learn_all` for why that is
        # the only way to be sure none of the previous file's words
        # survive.
        @dictionary = Dictionary.new(db.db)
        reopen_speller!
        # The previous file's pins do not survive the switch any more
        # than its words do: the overlay is replaced whole, and the
        # palette follows whatever this file pins or does not.
        @file_settings = FileSettings.new(db.db, db.merkle)
        load_pins!
        Palette.current = settings_theme
        @tree = RaylibWidgets::TreeView(Note).new(notes.all)
        @ctl = EditController.new(notes, @tree)
        # As in `#initialize`: both projections, one seam.
        @ctl.on_notes_changed = -> { seed_smart_views! }
        # #538: an undo of the archive gesture acknowledges itself --
        # `un-archived "Foo"` -- so a person knows the key landed. It
        # carried a count of versions the undo could not restore until
        # that premise was refuted (`EditController#archive_selected`);
        # it restores everything a delete undo restores. Wired at BOTH
        # construction sites, here and in
        # `#reset_to!`, because a reporter set in one of them is a
        # sentence that goes missing after opening a second database and
        # nowhere else, which is the shape of bug that gets found by a
        # person and never by a spec.
        @ctl.on_archive_undone = ->(title : String) do
          say_status!(Footer.un_archived_note(title))
        end
        @mode = Mode::Tree
        # The icon picker's rows are `shaders` rows and a `notes.icon`
        # from the file being closed, and `@icon_picker_note_id` is a
        # rowid that means something else (or nothing) in the one being
        # opened -- the same class of stale-index bug the attachment
        # arming and the nav history below are cleared for. The mode
        # reset above already stops it drawing; this is what stops a
        # write landing on whatever note inherited that id.
        close_icon_picker!
        @body_editor = RaylibWidgets::TextEditor.new
        @body_base = [] of Blocks::Block
        @body_entry_text = {} of String => String
        @body_note_id = nil
        @body_format = nil
        @body_extension = nil
        @body_view = nil
        @rich_spans = [] of RichText::Span
        # #545: whether the column this buffer came from could be read at
        # all, the bytes themselves when it could not, and the text its
        # offsets describe. Reset together with the spans, because a
        # stale one of these would describe a different note.
        @rich_spans_unreadable = false
        @rich_spans_stored = nil.as(String?)
        @body_text_at_load = ""
        @press_item_id = nil
        @drag_item_id = nil
        @drag_target = nil
        @tree_scroll = RaylibWidgets::Scrollbar.new
        @body_scroll = RaylibWidgets::Scrollbar.new
        # A query's *results* are ids in the file just closed, so they
        # are cleared with everything else derived from it -- selecting a
        # stale hit would reveal an unrelated note in the new tree. The
        # scope chip is not: which kind of search you prefer is a
        # property of the person, like the divider position, not of the
        # document.
        @find_field.clear
        @find_results = Find::EMPTY
        @find_selected = 0
        @find_scroll = RaylibWidgets::Scrollbar.new
        # The task list names rows of the file just closed, and its tag
        # vocabulary describes that file's text -- both are meaningless
        # against the one being opened, and a `Task#note_id` from the old
        # database would reveal an unrelated note in the new tree. The
        # same rule the find results above follow, and the filter goes
        # with them for the same reason (a `+project` that existed there
        # need not exist here), unlike find's *scope*, which is a
        # property of the person rather than of the document.
        @tasks_tags = [] of TaskList::Tag
        @tasks_filter = nil
        @tasks = [] of Burl::Tasks::Task
        @tasks_selected = 0
        @tasks_scroll = RaylibWidgets::Scrollbar.new
        # A reference is a reading of the file that was just closed, and
        # a `Task#note_id` inside one would name a row of the old
        # database -- the same rule the find results above follow.
        @references = [] of VirtualNote::Reference
        @shown = nil
        @virtual_memo = nil
        @virtual_rows = [] of Int32?
        @virtual_notice = nil
        # #500: the file's kept views are references from the moment it
        # opens, so the CONTEXT pane can list them before any search runs.
        seed_smart_views!
        # A scope names stable ids of the file that was just closed.
        @search_open = false
        @search_query = Search::Query.new
        @search_field.clear
        @search_scope_field.clear
        @search_unknown = [] of String
        @search_transient = nil
        @search_result = nil
        # Cleared with the result rather than left holding the closed
        # file's query: a stale marker driven by a notebook that is no
        # longer open would be the same class of wrong this whole change
        # exists to remove.
        @search_result_query = nil
        # The vocabulary is the closed file's; the field and its offer
        # go with it.
        close_search_filter!
        @search_vocabulary = [] of Burl::Search::Vocabulary::Entry
        @results_rows = [] of SearchResults::Row
        @results_last = nil
        @results_dropped = nil
        # The words belong to the file that was just closed -- the same
        # rule `@dictionary` itself follows two dozen lines up, where it
        # is rebuilt rather than reused. Leaving the list would show the
        # previous notebook's vocabulary over the new one's notes, and
        # `#forget_dictionary_word!` would then delete out of the file
        # now open a word it never held.
        @dictionary_words = [] of String
        @dictionary_selected = 0
        @dictionary_scroll = RaylibWidgets::Scrollbar.new
        @dictionary_armed = nil
        # #538's armed archive, beside `@dictionary_armed` above because
        # it is the same kind of state and **the consequence of missing
        # it here is the worst of the three**.
        #
        # This method opens a *different database*. `@armed_archive` is a
        # note id, and an id from the old file is a perfectly valid id in
        # the new one -- pointing at some unrelated note. The per-frame
        # sweep in `#update` retires an arm whose id is not the
        # selection, which covers almost every case and not the one that
        # matters: if the new tree's selection happens to carry the same
        # id, the question stays up, now attached to a note the person
        # has never seen, one press from archiving it.
        #
        # `app_attachments.cr` guards the identical hazard for its own
        # arm and says why in the same terms -- *"a red `remove ...?`
        # pointing at a file the user never armed"*. That is a deleted
        # handle; this is a note's version history.
        #
        # The named method rather than a bare assignment, matching
        # `#disarm_attachment!` twenty lines down -- this file already
        # cleared BOTH other arms here, which is what makes this an
        # omission from a complete enumeration rather than a gap in an
        # incomplete one.
        #
        # `initialize` needs no such line: `@armed_archive` is declared
        # with a default in `app_archive_gesture.cr`. This method is the
        # one that re-enters a constructed app.
        disarm_archive!
        @body_autosaver.saved
        @tail_autosaver.saved
        @drawn_rows.clear
        @drag_target_parent = nil
        @drag_target_line = nil
        @body_lines = 0
        # The `open` ramps are keyed by note id, and an id in the file
        # being closed names something else (or nothing) in the one being
        # opened -- the same stale-index rule the two scrollbars and the
        # find results above follow. See `app_icon_paint.cr`.
        clear_icon_state!
        @body_drawn = ""
        # Backlinks and attachments both name rows of the file just
        # closed, and the ids in it mean something else (or nothing) in
        # the one being opened. `#update` recomputes all four on the next
        # frame anyway; clearing them here is the same "no state from the
        # old database survives into the new one" rule the two scrollbars
        # and the body editor above follow.
        @backlinks.clear
        @drawn_backlinks.clear
        @links_out.clear
        # Replaced rather than cleared: `@body_structured_memo` holds
        # this array in its key and compares keys with `==`, so mutating
        # it in place would leave the memo unable to notice (see
        # `#refresh_dangling_links!`).
        @dangling_links = [] of DanglingLink
        @drawn_links_out.clear
        # ...and the link-follow history, which is a list of note ids
        # from the file being closed. Not clearing it would make Alt+Left
        # in the newly-opened database jump to whatever note happens to
        # carry that id there -- the same class of bug as the stale
        # attachment index below, and the reason both are cleared here
        # rather than left to be overwritten.
        @nav_history.clear
        @attachments.clear
        @drawn_attachments.clear
        # ...and the textures decoded out of the old file's attachments
        # (#87). This one *unloads* rather than clearing, which is the
        # whole difference between `TextureCache` and the memos around
        # it: a `Texture2D` the Crystal collector reclaims is a GL
        # object the driver still holds. Here rather than in
        # `#open_database!` because `#new_database!` and `#initialize`
        # reach this same method, and the cache key's `note_id` means a
        # row in *a* database -- an entry that survived the swap would
        # serve one file's picture inside another file's note.
        @textures.clear
        # ...and the pending remove that named a row of the old file's
        # list. Everything about it -- the index, the note id it was
        # taken against -- means something else in the database being
        # opened, and a confirm gesture that survived a file swap would
        # delete whatever landed in that slot.
        disarm_attachment!
        # `db_on_disk?` reads `@db_file_size`, which `#update` refreshes
        # once per frame -- and every call to this method happens
        # *between* frames, so without this the guard below would be
        # answering about the database just closed (or, from
        # `#initialize`, about nothing at all). Refreshing here rather
        # than asking `File.exists?` a second way keeps one definition of
        # "is this database on disk", the one the footer shows the user.
        #
        # It also closes a small latent hole this method already had:
        # `save_now!` routes Ctrl+S to "Save as..." when `db_on_disk?` is
        # false, and a scripted `open-database,save` ran both before the
        # first `#update` ever set the size.
        refresh_db_file_size
        # Baselined against the database being adopted, not carried over:
        # `data_version` counters from two different files have nothing
        # to do with each other, so keeping the old number would make the
        # very first frame after a swap look like somebody else had
        # written -- reloading a tree that was just built and clearing an
        # undo stack that was just created.
        @db_data_version = db.data_version
        @external_change_frame = -EXTERNAL_CHANGE_FRAMES
        # ...and for the same reason, #311's two: a run of unreadable
        # frames and a half-applied reload are both facts about the file
        # being left behind. Carrying `@reload_incomplete` across would be
        # the worse of the two -- it would make the first frame on the new
        # database re-run a reload the new tree has no business being
        # given.
        @torn_read_since = nil
        @reload_incomplete = false
        # ...and #313's write-side pair, on exactly those terms: a
        # backoff carried across a swap would make the new database's
        # first frames refuse to write it on the strength of the old
        # one's contention.
        @write_refusals = 0
        @write_retry_frame = 0
        # Whether *this* file's shaders may run, and whether to offer
        # (ADR-0023 §5, ticket #124). Here for the same reason
        # `#record_recent_database!` below is: this is the one choke
        # point every way of coming to be looking at a database passes
        # through, and a trust answer computed for the previous file
        # would be a silent decision to run somebody else's GLSL. See
        # `app_shader_offer.cr`.
        refresh_shader_trust!
        # And, for a file that *is* trusted, compiles what it carries --
        # a no-op for every other file and for the launch path, which
        # reaches here before there is a GL context. See
        # `#warm_shader_cache!` for both.
        warm_shader_cache!
        record_recent_database!
      end

      # A spellchecker holding exactly the words `@dictionary` holds, or
      # nil (ADR-0022, ticket #116).
      #
      # The one place a `Checker` is opened, so that "which words does it
      # know" has one answer: a database swap goes through `#reset_to!`
      # above and the settings toggle through `#set_spellcheck!`, and
      # both arrive here. A second `Checker.open` anywhere else would be
      # a handle with an empty personal dictionary that nothing says is
      # empty.
      #
      # Opened only if the setting says so -- a session with spellcheck
      # off never loads a dictionary, which is what makes "off" mean the
      # work does not happen. `.open` answers nil when no dictionary was
      # baked in (a `crystal build` outside nix) or the files are gone,
      # and every reader treats nil as "no spellcheck" rather than as an
      # error: a notebook that refuses to start because a word list moved
      # would be a poor trade for a squiggle.
      #
      # The words are read once, here. `Checker#generation` is what tells
      # `@misspellings_memo` that the answers moved, and it is bumped by
      # the same `#learn` this uses -- so a file whose dictionary has
      # words invalidates the memo on open for free, exactly as a
      # right-click does.
      private def reopen_speller! : Nil
        @speller.try(&.close)
        speller = @settings.spellcheck ? Spell::Checker.open : nil
        speller.try(&.learn_all(@dictionary.words))
        @speller = speller
      end

      # Ticket #11's one recording point.
      #
      # Deliberately here and nowhere else: `#open_database!`,
      # `#new_database!`, `"new-empty-database"` and `#initialize` (the
      # launch path, via `ui.cr`) all end in `#reset_to!`, and
      # `#save_as!` gets there through `#open_database!` -- so this is
      # the single choke point every way of coming to be looking at a
      # database passes through. Five call sites each remembering to
      # call a `record_recent!` themselves is precisely the "the one
      # call site nobody remembered" shape of bug this codebase keeps
      # finding by hand.
      #
      # `db_on_disk?` is what keeps an in-memory session out of the
      # list: `Database.in_memory`'s `path` names where it *would* be
      # saved (`App.untitled_path`), and offering "Open recent >
      # untitled.burl" for a file nothing has written is exactly the
      # dead row this list is filtered to avoid. It is the app's own
      # existing question rather than a second one asked here, which
      # means this and the footer's `no file - in-memory` can never
      # disagree about what counts.
      #
      # The write is rescued, unlike `app_settings.cr`'s: those save in
      # response to the user changing a setting, where a failure is
      # worth hearing about at the moment it happens, and this one runs
      # on every launch and every database swap for something nobody
      # asked for. A read-only or full config directory must not be able
      # to stop burl opening a file.
      private def record_recent_database! : Nil
        return unless db_on_disk?
        @settings.record_recent!(@db.path)
        @settings.save
      rescue ex : File::Error
        STDERR.puts "burl: could not record #{@db.path} as recent: #{ex.message}"
      end

      # Opens a different `.burl` in place, the File menu's "Open
      # database" landing point.
      #
      # Order matters: the new database is opened *first*, so a path that
      # turns out to be missing, unreadable or not a database raises
      # before anything about the currently-open one has been touched --
      # the caller (`app_file_menu.cr`) catches it and shows the message
      # in the browser, and the user is still looking at the file they
      # had. Tearing down first and opening second would leave the App
      # holding a closed database on exactly that path.
      def open_database!(path : String) : Nil
        # `@body_autosaver.dirty?`, not `@mode == Mode::EditBody`. The
        # mode check was wrong here and had been since this method was
        # written -- found while adding the four write-somewhere-else
        # entries below, which all need the same flush: every caller of
        # this method comes *from the file browser*, so by the time it
        # runs the mode is `FileBrowser` and the flush it asks for could
        # never fire. An edit typed and then abandoned via the menu
        # (Ctrl+E, type, F10, Open) survived only because `#update`'s
        # 1.5s body-autosave debounce happened to get there first.
        # Asking the autosaver whether there is anything to flush is the
        # direct question, and it is true in exactly the cases where a
        # write is needed, in any mode.
        flush_body! if @body_autosaver.dirty?
        opened = Burl::Database.open(path)
        # The outgoing file gets the same treatment `#shutdown!` gives it
        # -- the lean tail is derived from the notes and would otherwise
        # be left stale on disk (ADR-0011) just because the user switched
        # files instead of quitting.
        @db.save if dirty_needs_save?
        # #394: a `Burl::Serve::Host` was constructed against *this*
        # `@db` and its background fiber reads it on every request. `@db`
        # is about to become a different object below, and a request that
        # lands after `@db.close` but before the reassignment would be
        # publishing a snapshot of a closed connection. Stopped here,
        # before the close, on `#shutdown!`'s own ordering.
        stop_serving!
        @db.close
        reset_to!(Notes.new(opened.db), opened)
      end

      # Creates a brand-new `.burl` at `path` and switches to it -- the
      # system menu's "New database..." landing point, and the other half
      # of the pair `#open_database!` above is one of.
      #
      # Same ordering, for the same reason: `Database.create` runs
      # *first*, so a path that already exists or a directory that cannot
      # be written raises before anything about the currently-open file
      # has been touched, and the caller (`app_file_menu.cr`) shows the
      # message in the panel with the user's own database still open
      # behind it.
      #
      # No in-memory or path-less database anywhere in this: `Database`
      # has exactly two constructors and both take a real path
      # (`backend/src/burl/database.cr`), so "new" means "a new file on
      # disk", chosen the same way an existing one is.
      def new_database!(path : String) : Nil
        flush_body! if @body_autosaver.dirty?
        created = Burl::Database.create(path)
        @db.save if dirty_needs_save?
        # #394, `#open_database!`'s own reason: whatever `@db` used to be
        # is about to stop existing, and a `Burl::Serve::Host` bound to it
        # must stop before that happens rather than after.
        stop_serving!
        @db.close
        reset_to!(Notes.new(created.db), created)
      end

      # A `Database#save` right now, on the user's say-so: the system
      # menu's "Save" entry and Ctrl+S, which are one action with two
      # callers rather than two paths that have to agree.
      #
      # Deliberately *not* routed through the announce-then-write dance
      # `#update` performs for an autosave (see the `saving?` getter).
      # That delay exists so a background save the user did not ask for
      # is on screen for at least one presented frame before the blocking
      # write happens -- the whole point being that nobody knew it was
      # coming. A manual save is the opposite case: the user just asked
      # for it and is waiting for it, the write is ~1-4ms
      # (`backend/db/save_perf_bench.cr`), and deferring it two frames
      # would only widen the window in which "I pressed save" and "it is
      # saved" disagree. So it writes here, and the footer shows
      # `saved HH:MM` on the very next frame from `@tail_autosaver`'s own
      # timestamp -- the same field the autosave path updates, which is
      # why the footer needed no changes for this at all.
      #
      # `@saving = false` because a manual save can land on top of an
      # announced-but-not-yet-performed autosave; leaving that flag set
      # would have `#update` write the whole file a second time two
      # frames later, against a database nothing had touched in between.
      #
      # `db_on_disk?` guards the write for a reason this method predates:
      # `Database#save` now raises for a never-written database (the
      # empty-state screen's `Database.in_memory`, added after this was
      # written), and Ctrl+S/menu-Save has no other guard between the
      # keypress and this call -- unlike the file browser's four
      # write-somewhere-else verbs, which already run inside a broad
      # `rescue` (`#confirm_browse_destination`). Flushing still happens
      # either way: there is a real body edit to keep even when there is
      # nowhere yet to write the file it belongs to.
      def save_now! : Nil
        flush_body! if @body_autosaver.dirty?
        # A session with nowhere to write is not a save that fails, it is
        # a save that has not been told where to go yet -- so ask, rather
        # than return silently as this did until now. That silence was
        # the whole of "saving doesn't work": Ctrl+S on a session
        # launched with no path did nothing, said nothing, and left a
        # footer reading `unsaved -- never written` that the user had
        # every reason to read as a bug.
        #
        # This is the standard desktop contract (Save on an untitled
        # document opens Save As), and it is reachable from the keyboard
        # alone, which matters: Ctrl+S is the gesture people use, and
        # before this the only way out of an in-memory session was a menu
        # entry that did not exist.
        unless db_on_disk?
          @actions["save-as"].call
          return
        end
        @db.save
        @tail_autosaver.saved
        @saving = false
        @write_refusals = 0
      rescue SQLite3::Exception
        # The other side has the file, exactly as it can have it in
        # `#write_to_database!` -- but this one the person asked for and
        # is waiting on, so it says so (#313). `@tail_autosaver` is left
        # dirty and the frame's own save comes round again on its
        # backoff; a Ctrl+S is not what sets that, deliberately, so a
        # second press is always allowed to try immediately.
        #
        # `#flush_body!` above is inside the same rescue on purpose: it
        # is a write, it can be refused by the same lock, and "Ctrl+S did
        # nothing" is the same sentence whichever half of the save was
        # turned away.
        refuse_write!("save")
      end

      # `could not save - another program is writing`, in the footer's
      # transient acknowledgement zone (#313).
      #
      # The zone is the one a dropped attachment and a copied reference
      # already use -- `@link_status`, which `app_footer.cr` describes as
      # "a gesture the user just made" -- and a refused Ctrl+S or a
      # refused conflict answer is precisely that: a deliberate act that
      # produced nothing, on a screen where nothing else changed to show
      # it. `App::WRITE_RETRY_FRAMES_MIN` argues at length why the two
      # autosaves get no such message and this does.
      private def refuse_write!(verb : String) : Nil
        @link_status = Footer.write_refused(verb)
        @link_status_frame = @frame
      end

      # Put a transient message in the footer, for the frame budget
      # `#link_status_text` allows it.
      #
      # `#refuse_write!` above is the same two lines and has been since
      # it was written; this is that pair with the message passed in.
      #
      # It exists because `checks.burl-seams` said so. `@link_status`
      # and `@link_status_frame` are app state, and the seam rule is
      # **"app state is written in one file"** -- the baseline carries
      # five files already, and #538's gesture would have made a sixth:
      #
      #     @link_status ui/src/burl_ui/app_archive_gesture.cr multi-writer
      #
      # The check offers raising the baseline, in as many words, and
      # that is the wrong answer here: a baseline line is permanent and
      # a helper is two lines. A new writer of an ivar five files
      # already fight over is the drift the rule exists to stop, and the
      # gesture needed a *message*, never the fields.
      private def say_status!(message : String) : Nil
        @link_status = message
        @link_status_frame = @frame
      end

      # Write this session to `path` and then *continue in it* -- the
      # verb an in-memory session needs to become a file-backed one.
      #
      # Built entirely out of two already-verified paths rather than a
      # third write routine: `Database#save_copy_to` produces a complete
      # `.burl` at the new path (VACUUM INTO plus the ADR-0011 lean
      # tail), and `#open_database!` then adopts it exactly the way "Open
      # database..." adopts any other file -- closing the old handle,
      # rebuilding `Notes`/`Attachments`/the tree, resetting the mode.
      # The alternative, teaching `Database` to re-point `@path` at a new
      # file underneath a live connection, would be a genuinely new and
      # much sharper thing to get right, for no behaviour this does not
      # already have.
      #
      # `flush_body!` first for the reason `#confirm_browse_destination`
      # states: by the time this runs the mode is `FileBrowser`, so a
      # `@mode == Mode::EditBody` check would never fire and the copy
      # would be missing whatever was typed just before the menu opened.
      # (`#open_database!` flushes too, but that is one flush *after* the
      # copy is written -- far too late to be in it.)
      #
      # The two cases this has always been are worth naming, because #220
      # was the difference between them going unnoticed. From a
      # file-backed session the old file stays on disk as a real parent,
      # and the fork stamp `#save_copy_to` writes is the point: the two
      # can be drained back together. From the never-saved session
      # (`Database.in_memory`) there is no parent -- the session *becomes*
      # the file, and `#open_database!` closes the in-memory database on
      # the next line -- so there is nowhere for the home half of a
      # lineage to live. `Database#save_copy_to` is the one that knows
      # the difference and declines to stamp; see it for what stamping
      # anyway cost.
      def save_as!(path : String) : Nil
        flush_body! if @body_autosaver.dirty?
        @db.save_copy_to(path)
        open_database!(path)
      end

      # Everything that has to happen before the process exits, moved out
      # of `ui.cr` (where it ran against `ui.cr`'s own `db` local) so that
      # it can only ever act on the database this App is *currently*
      # holding. See the `db` getter above for why that distinction is
      # load-bearing now that `#open_database!` exists.
      #
      # Called from `ui.cr` after the frame loop and before
      # `Raylib.close_window`; see the note there on why that order is no
      # longer a constraint.
      # `Settings#save_on_close` gates the `Database#save` here and
      # nowhere else, deliberately on both counts.
      #
      # It gates the save and not the flush: `flush_body!` is a single
      # cheap `UPDATE` that WAL makes durable the moment it runs, so the
      # note's text lands either way and turning the setting off costs
      # nothing anyone typed. What it does cost is the *derived* lean
      # tail (ADR-0011), left stale on disk until the next save -- which
      # is the whole point of the setting on a database big enough for
      # that rebuild to be felt on the way out.
      #
      # And it gates *this* path only, not `#open_database!`'s otherwise
      # identical save: that one is not a close, it is a handover, and
      # leaving a file the user is switching away from mid-session with
      # a stale tail is a different (and worse) trade than the one this
      # setting offers.
      def shutdown! : Nil
        # #331, and first rather than last on purpose. This is a
        # *preferences* write, and a preferences write must never be
        # able to cost somebody the save of their notes -- so it happens
        # before the database work, where a failure it does not swallow
        # would still be a failure of its own and not of `@db.save`.
        # `#remember_window_size!` swallows them all anyway, which is
        # `Settings.load`'s tolerance for a broken config file pointed
        # in the other direction.
        remember_window_size!
        remember_context_pane_width!
        # `dirty?` rather than the mode, for the reason spelled out on
        # `#open_database!` -- and it is not hypothetical here either:
        # quitting through the menu (Ctrl+E, type, F10, Quit) leaves the
        # mode at `FileMenu`, so the mode-gated flush this used to do
        # would silently drop the last edit on the way out.
        flush_body! if @body_autosaver.dirty?
        # Two reasons to write on the way out, and compaction is the one
        # that does not need the database to be dirty: "removed a big
        # attachment, pressed Ctrl+S, quit" leaves a clean autosaver and
        # a file still carrying the removed bytes, and the exit is
        # exactly where a whole-database rewrite costs the user nothing
        # -- nothing more is going to be drawn. Both stay inside
        # `save_on_close`, because a session that setting told not to
        # write must not write, however good the reason.
        if @settings.save_on_close && db_on_disk?
          begin
            if @db.needs_compaction?
              @db.compact!
            elsif dirty_needs_save?
              @db.save
            end
          rescue Burl::Database::CheckpointBusy
            # #320 made a save that cannot drain the WAL raise, and this
            # is the one save path with nobody left to tell. Every other
            # one has a next frame: `#write_to_database!` retries on
            # #313's backoff, Ctrl+S says so in the footer and lets the
            # user press it again. A quit has neither, and dying here
            # would skip `@db.close` below -- which is the `flock`, the
            # statement sweep and the pool -- to report a condition
            # caused by somebody *else* still reading the file.
            #
            # Nothing is lost by carrying on: every edit is committed,
            # `wal_autocheckpoint=0` means it stays in the WAL beside the
            # `.burl` rather than being flushed by chance, and the next
            # session's `Database.open`/save cycle drains it. That is
            # exactly the state `#unflushed?` exists to name, and the
            # narrow rescue keeps every other save failure fatal.
          end
        end
        # #394. Before `@db.close`, on `#open_database!`'s own reasoning:
        # a `Burl::Serve::Host` listens in a background fiber against
        # this exact `@database`, and the process is about to exit, not
        # hand off to a different one -- so this is the last chance to
        # close the socket before the connection under it goes away.
        stop_serving!
        @db.close
        # The GPU's turn, and the ordering above it is the point (#87,
        # ADR-0029). `ui.cr` calls this method *before*
        # `Raylib.close_window`, and `UnloadTexture` after that window
        # is gone is a call into a destroyed GL context -- the same trap
        # `app_context_menu.cr` documented for `UnloadNuklear` before
        # ADR-0018 deleted the toolkit that needed it. That ordering
        # used to be load-bearing and became a habit when the last
        # toolkit context went; this ticket makes it load-bearing again,
        # so the note in `ui.cr` says so rather than describing a
        # database flush that no longer minds.
        #
        # Last in this method rather than first, for the reason it is in
        # this method at all: nothing after `@db.close` can want a
        # picture, and putting it here keeps "give the GPU its memory
        # back" beside "give the file handle back" instead of inventing
        # a second teardown hook for one line.
        @textures.clear
      end

      # Write down the size the next run should open at (#331).
      #
      # ## Why `BURL_UI_WINDOW` switches this off entirely
      #
      # It is a test hook, not a preference -- `ui.cr`'s own note beside
      # it says so, in the same breath as `BURL_UI_SCREENSHOT` -- and
      # `spec/render/harness.sh` sets it on the environment of every one
      # of its scenarios, `BURL_UI_WINDOW="${window:-$HARNESS_WINDOW}"` --
      # the harness's own 800x450 for the ones that do not pin a size of
      # their own (#460). Two things follow. A person who
      # exports it once to reproduce a bug has not thereby asked burl to
      # forget the size they actually work at. And a scenario must not
      # be able to write one either.
      #
      # `ui.cr` declines to *read* the stored size under exactly this
      # condition too, so a run with that variable present in the
      # environment neither takes a size from `settings.json` nor puts
      # one back. That is what makes it structurally impossible for a
      # stored size to move a golden -- a stronger guarantee than the
      # harness's per-scenario `$(mktemp -d)/settings.json`, which is
      # real isolation but is isolation of the *file*, and would still
      # be the only thing standing between a developer's own window and
      # 257 goldens if it were ever dropped.
      #
      # Note the presence test rather than `!empty?`, which is where
      # `ui.cr`'s *override* parse differs: an empty value means "the
      # harness did not pin a size", not "there is no harness". Since
      # #460 the harness always sends a real one, so nothing in-tree
      # depends on that reading any more -- but a person who exports the
      # variable empty to reproduce a bug has still not asked burl to
      # forget the size they work at, and the presence test is what says
      # so.
      #
      # ## Why a session spent maximised writes nothing
      #
      # `@restored_window_size` is nil in exactly one case: this window
      # was maximised from its first frame to its last, so there is no
      # restored size to remember. Leaving the stored value alone is the
      # answer to both halves of "maximized means nothing and we
      # remember the last window size not the maximized" -- the
      # maximised size is not recorded, and the last size the person
      # actually chose survives a session they happened to spend
      # maximised, which is the behaviour that makes the feature feel
      # like it works rather than like it forgets.
      #
      # It also makes the first-run case fall out with no branch of its
      # own: a `settings.json` that has never held a window size loads
      # `DEFAULT_WINDOW_WIDTH`/`_HEIGHT`, so "keep what is stored" and
      # "fall back to the default" are the same sentence there.
      #
      # A window that was never resized at all needs no case either. It
      # samples the size it opened at on every frame and would write
      # that same pair straight back, which the equality test below
      # turns into no write at all -- so quitting burl repeatedly does
      # not rewrite `settings.json` for nothing.
      # The width `@context_splitter` starts at (#451): the one the
      # last session left, or `DEFAULT_CONTEXT_PANE_W` on a first run.
      #
      # Gated on `BURL_UI_WINDOW` exactly as `ui.cr` gates the stored
      # *window* size, and it is worth being precise about which
      # mechanism is doing the work, because the two are not equal.
      # What actually isolates every golden from a developer's own
      # column width is the harness's per-scenario
      # `$(mktemp -d)/settings.json` -- a file that has never held a
      # width cannot leak one, and that is true with or without this
      # line. The gate is **defence in depth**: it is one condition, it
      # makes a leak impossible rather than merely absent, and the
      # failure it forecloses is a golden that is silently wrong rather
      # than a test that fails. `remember_context_pane_width!` is the
      # write half and carries the same gate for the same reason.
      private def initial_context_pane_width : Int32
        return Settings::DEFAULT_CONTEXT_PANE_W if ENV["BURL_UI_WINDOW"]?
        @settings.context_pane_width_clamped
      end

      # One pointer, two dividers, and they overlap at ordinary window
      # sizes rather than only at extreme ones (#451). `context_pane_x`
      # is `window_w - context_w`, so an 800px window with the column
      # at its default puts the column's edge at 630 -- inside the tree
      # divider's own 200..700 range, and 800x450 is what the whole
      # render corpus is photographed at. Reading "these can collide" as
      # a minimum-window curiosity is the wrong reading; it is the
      # common case at narrow-to-middling widths, and it gets *more*
      # common when the default widens to 220 and the edge moves to
      # 580.
      #
      # So the pointer is offered to exactly one of them per frame. A
      # drag already in progress keeps it, which is what stops a drag
      # that wanders across the other divider's range from handing
      # itself over mid-gesture. Otherwise the column gets first
      # refusal and the tree divider is offered the frame only if the
      # column did not take it -- either order works, and this one is
      # chosen because the column's edge is the one that moves when the
      # window is resized, so it is the harder of the two to grab
      # deliberately.
      #
      # The alternative considered and rejected: clamp the tree
      # divider's `max` so the two ranges cannot overlap at all. That
      # is arguably more honest -- the tree divider has no business
      # being draggable into the column -- but it changes the tree
      # divider's behaviour, which is outside this ticket, and it would
      # make `@splitter`'s bounds window-dependent, which is the exact
      # thing `@context_splitter` is driven in width space to avoid.
      #
      # The column's coordinate is clamped to what this window can
      # afford *before* it reaches the widget, so a drag on a window too
      # narrow to grant the width moves the edge the pointer is on
      # rather than storing a width nothing draws. Merely *resizing* the
      # window does not go through here and so does not touch the stored
      # width -- squeezing burl and widening it again returns the column
      # the person chose.
      private def drive_splitters! : Nil
        down = Raylib::MouseButton::Left.down?
        mouse_x = Raylib.get_mouse_x
        column_coord = (@window_w - mouse_x).clamp(0, context_pane_ceiling)

        if @splitter.dragging?
          @splitter.update(mouse_x, down)
          return
        end
        @context_splitter.update(column_coord, down)
        return if @context_splitter.dragging?
        @splitter.update(mouse_x, down)
      end

      # The widest the CONTEXT column may be in the window as it stands.
      # `Layout.context_pane_width`'s ceiling, named here because both
      # the drag above and the layout below have to agree about it.
      private def context_pane_ceiling : Int32
        {@window_w - TREE_PANE_MIN_WIDTH - 2 * DIVIDER_GAP - BODY_PANE_MIN_WIDTH,
         Settings::MIN_CONTEXT_PANE_W}.max
      end

      # What this frame draws the column at: the stored/dragged width,
      # taken down to what the window can afford.
      #
      # Not to be confused with the `context_pane_width` getter above,
      # which is the Clay *box* the row came back with. This is the
      # width handed to the layout; that is the width the layout
      # produced. They agree everywhere except a starved window, where
      # Clay's `grow(min: 1)` has the last word -- and keeping the two
      # names apart is what stops somebody feeding the output back in
      # as the input. See
      # `Layout.context_pane_width` for why the arithmetic is what it is
      # and why the stored value is left alone when the two differ.
      private def effective_context_pane_w : Int32
        Layout.context_pane_width(
          window_w: @window_w,
          requested: @context_splitter.position,
          tree_min: TREE_PANE_MIN_WIDTH,
          divider_gap: DIVIDER_GAP,
          body_min: BODY_PANE_MIN_WIDTH,
          column_min: Settings::MIN_CONTEXT_PANE_W,
        )
      end

      # #451's write half, beside `#remember_window_size!` and called
      # from the same place for the same reason. See
      # `#initial_context_pane_width` for why the `BURL_UI_WINDOW` gate
      # is here and what it is and is not doing.
      #
      # It saves for itself rather than leaning on the call above it,
      # and the tempting "the other one already saved" is wrong: that
      # one saves only when the *window* size changed, so a session
      # that dragged the column and never resized the window would
      # write nothing at all. Two saves in the rare frame where both
      # changed is the cheaper mistake. The equality test is what keeps
      # a session that touched neither from rewriting anything, which
      # is the common case by a wide margin.
      private def remember_context_pane_width! : Nil
        return if ENV["BURL_UI_WINDOW"]?
        return if @context_splitter.position == @settings.context_pane_width
        @settings.set_context_pane_width!(@context_splitter.position)
        @settings.save
      rescue
        # `#remember_window_size!`'s reasoning exactly: a preferences
        # file that cannot be written costs a remembered column width
        # and nothing else, and there is nobody left to tell.
      end

      private def remember_window_size! : Nil
        return if ENV["BURL_UI_WINDOW"]?
        return unless size = @restored_window_size
        return if size == {@settings.window_width, @settings.window_height}
        @settings.set_window_size!(size[0], size[1])
        @settings.save
      rescue
        # A preferences file that cannot be written costs the remembered
        # window size and nothing else. See the caller: this runs on the
        # way out of the process, with a database still to flush behind
        # it, and there is nobody left to tell either way.
      end

      # Is the file behind this session owed a `Database#save` before the
      # handle goes away?
      #
      # Two questions, and it needed both (#220). `@tail_autosaver` knows
      # about *body edits* — the thing the ADR-0011 lean tail is derived
      # from — and that is all it knows about. Every other write burl
      # makes to a `.burl` is invisible to it: the `published_copies` row
      # and the `fork:<copy_id>` pin *Save as…* stamps into the outgoing
      # database (`Database#save_copy_to`), the rows a drain writes
      # (`#import_from!`), an attachment added and nothing typed since.
      # All four leave a clean autosaver, so all four were closed without
      # a flush by the three callers of this — `#open_database!`,
      # `#new_database!` and `#shutdown!`, which is every way a database
      # is put down.
      #
      # `Database#unflushed?` is the other half and it asks the file,
      # not the session: is there committed state the `.burl` does not
      # carry on its own? See it for what that costs when the answer is
      # yes and nobody asked — the short version is that with a second
      # writer attached (ADR-0015) SQLite's checkpoint-on-last-close does
      # not run, and the fork stamp *Save as…* just wrote stays in the
      # `-wal` where copying, mailing or syncing the `.burl` loses it.
      #
      # `db_on_disk?` still gates both, unchanged: a session with nothing
      # at `@db.path` has nowhere to write, and `Database#save` raises
      # rather than guess.
      def dirty_needs_save? : Bool
        return false unless db_on_disk?
        @tail_autosaver.dirty? || @db.unflushed?
      end

      # The autosave write, with ticket #15's reclaim folded into it: an
      # ordinary `Database#save` unless the file is measurably carrying
      # dead weight, in which case the same save preceded by a `VACUUM`
      # (`Database#compact!`).
      #
      # Deliberately here and not in `#save_now!`. Compaction is a
      # whole-database rewrite -- milliseconds on a normal `.burl`,
      # a visible fraction of a second on one that just lost a large
      # attachment -- and this is the one write path that is *announced*
      # a frame before it happens, so the footer is already reading
      # `writing N.N MB...` while it runs. Ctrl+S has no such
      # announcement and is documented as immediate, so it stays a plain
      # save; nothing is lost by that, because `#needs_compaction?` asks
      # about the state of the file rather than about what just
      # happened, so the reclaim simply lands on the next autosave --
      # this session's or a later one's.
      #
      # No guard of its own: both call sites have already established
      # `db_on_disk?`, and `#needs_compaction?` answers `false` for a
      # database with nothing at `path` anyway rather than trusting them.
      #
      # #563: `burl.ui.autosave` is ADR-0044 §1's *"the save an
      # `Autosaver#tick` fires"*, and this method is that save -- its one
      # live caller is `#write_to_database!`'s announced write. Ctrl+S
      # goes through `#save_now!` and deliberately carries no span of
      # this name: the question #563 asks is what the app did on its own,
      # and a save somebody pressed a key for is already dated by the
      # keypress.
      #
      # **The whole body is the span and the span is the whole body**
      # (ADR-0044 §1, §8): a later auto-instrumentation layer wraps named
      # methods and cannot replace a span buried inside one.
      #
      # `burl.ui.compacted` is the one thing a duration cannot separate.
      # A VACUUM and a save differ by an order of magnitude and are
      # otherwise the same span, so without this the slow occurrences
      # read as a pathology rather than as a reclaim. It is a boolean
      # about the file and not content (§3), and it is read from the same
      # call the branch below uses rather than asked twice.
      private def save_or_compact! : Nil
        Burl::Trace.tracer.span("burl.ui.autosave") do |span|
          compacting = @db.needs_compaction?
          span.attributes["burl.ui.compacted"] = compacting
          compacting ? @db.compact! : @db.save
        end
      end

      # `BURL_UI_FRAME_TIME` pins how much time `#update` believes has
      # passed since the last frame, which is the same testability
      # pattern `BURL_UI_CLOCK` and `BURL_UI_TODAY` already use one axis
      # over -- and, like those two, it is not optional decoration.
      #
      # `Raylib.get_frame_time` is a wall clock, and it drives the two
      # autosavers, and the footer *draws* what they say: `unsaved -
      # autosave in 5s` counts down in real seconds. So a frame whose
      # capture takes longer than usual is a frame with different ink in
      # it, and how long a frame takes is a fact about how busy the
      # machine is (#263).
      #
      # #263 guessed this was about the two scenarios that create a
      # database, on the strength of those being the only two ever seen
      # to flake. Counting the manifests says otherwise: **80 scenarios
      # end dirty** and draw this countdown -- 68 at `5s` from
      # the tail autosaver, 12 at `2s` from the body one, which debounces
      # at 1.5s and so has half a second of margin rather than a whole
      # one. What singles the two database scenarios out is not exposure
      # but cost, and it is the first frames that are dear:
      # `get_frame_time` after `InitWindow` bills the font atlas upload
      # and llvmpipe's warm start, and `#run_script` replays *before* the
      # first frame, so `Database.create` plus a seeded schema plus a
      # note all land inside that first sample. Those two bank the most
      # elapsed time and so cross a whole second first.
      #
      # The digit is 8x11 pixels at the right edge of the footer, and a
      # `5s` that should have stayed `5s` costs 11 -- which is exactly
      # what #116 measured, and what #233's first sighting (still open
      # for it) measured on the other scenario.
      #
      # Pinned, not disabled. The autosavers still tick, still fire, and
      # still put `saved 14:32` in the footer when a scenario runs long
      # enough to reach one -- what changes is that "long enough" becomes
      # a count of frames rather than a question about the host. A
      # regression that moved the autosave interval would still move
      # these goldens, which is the property that makes them worth
      # keeping at `MAX_DIFF_PIXELS=0`.
      #
      # Unparseable is fatal rather than ignored: this is a knob only the
      # harness sets, and a silently-ignored value would restore the
      # flake while looking fixed.
      #
      # **This is `get_frame_time`, and since #268 that is no longer a
      # gap** -- but it is still not the same sentence as "the app's
      # clocks are pinned", and the difference is where the bugs live.
      # `Raylib.get_time`, the absolute one, is not pinned and cannot be:
      # nothing in this process owns it. What changed is that no reader
      # of it is left in the render path. The three that were --
      # `#flush_link_picker_query!`'s debounce, `#tick_key_repeat!` and
      # `#key_repeated?`, and `#draw_queued_icons`' `u_time` uniform --
      # all read `#elapsed` now, which is this constant accumulated one
      # frame at a time. So there is **one** clock a scenario controls
      # and not two, which is the property #268 is actually about; a
      # second override would have been a second thing to remember to
      # set.
      #
      # `#elapsed` is the seam rather than a `Raylib.get_time` wrapper
      # for a reason worth keeping: a wrapper would have to decide what
      # to return when the override is absent, and "real absolute time,
      # except in the harness" is exactly the two-behaviour clock that
      # makes a scenario's meaning depend on how it was run. Accumulating
      # is one behaviour in both, and #326 had already built it.
      #
      # `grep -rn 'Raylib\.get_time' ui/src` is the guard, and it should
      # come back with comments only.
      FRAME_TIME_OVERRIDE = ENV["BURL_UI_FRAME_TIME"]?.try do |raw|
        raw.to_f64? || raise ArgumentError.new(
          "BURL_UI_FRAME_TIME is #{raw.inspect}, which is not a number of seconds")
      end

      private def frame_seconds : Float64
        FRAME_TIME_OVERRIDE || Raylib.get_frame_time.to_f64
      end

      # Is there a file at `@db.path` for `Database#save` to rewrite?
      #
      # Two states say no, and both are real: a `Database.in_memory` that
      # has never been written (the empty-state first launch -- see
      # `app_empty_state.cr`), and a `.burl` deleted out from under a
      # running app. `Database#save` refuses either outright rather than
      # failing on an errno halfway through, so this is the guard that
      # keeps the app from ever asking.
      #
      # Reads `@db_file_size` rather than calling `File.exists?` again:
      # `#update` already refreshed it this frame for the footer's file
      # zone, and it is the very same question -- so the guard and the
      # `no file - in-memory` the user is looking at can never disagree.
      def db_on_disk? : Bool
        !@db_file_size.nil?
      end

      # The `stat` behind `#db_on_disk?` and the footer's file zone.
      #
      # A missing file leaves the size nil rather than raising: the path
      # can legitimately stop existing under a running app, and that is
      # exactly the "nothing is on disk" state the footer has a reading
      # for.
      #
      # Its own method rather than a line inside `#update` because
      # `#reset_to!` needs it too (ticket #11) -- a database swap changes
      # the answer, and the next frame is too late for the two callers
      # that ask between frames.
      private def refresh_db_file_size : Nil
        @db_file_size = File.exists?(@db.path) ? File.size(@db.path) : nil
      end

      # The `COUNT(*)` behind the footer's conflict field and the system
      # menu's "Resolve conflicts (n)" row (#230).
      #
      # A count query, not `pending_conflicts.size`: `Database` splits
      # the two for exactly this caller (`#pending_conflicts` resolves
      # three store objects per row through the merkle store, which is
      # what the *resolver* needs and what a number in a footer must
      # never pay for). Its own comment there already anticipated the
      # footer asking every frame.
      #
      # Asked rather than cached-and-invalidated, on the argument
      # `#update_after_layout` makes for the `stat` and the note
      # `COUNT(*)` beside it: a cache would have to be invalidated from a
      # drain, from every resolution, and from an external writer -- and
      # the last of those is not a call site in this program at all
      # (`burl merge` in a terminal, or a second window, can queue rows
      # under a running app). A per-frame count is the only version of
      # this that is right in that case, and it is the same shape of
      # query as the one already here.
      #
      # Its own method rather than a line inside `#update_after_layout`
      # for `#refresh_db_file_size`'s reason: `#file_menu_entries` needs
      # the answer *between* frames. `run_script` dispatches a whole
      # `BURL_UI_SCRIPT` before the first `#update` ever runs, so a menu
      # built from the per-frame value alone would be built from a zero
      # -- the scripted menu would be missing the row the real one shows,
      # and the golden would bake that in.

      # #525. Which notes carry guidance of their OWN, and which of
      # those this machine has not accepted — one query each, refreshed
      # with the rest of the tree's facts rather than asked per row per
      # frame.
      #
      # **Own guidance only, which is Paul's ruling and has a
      # consequence worth stating where the set is built:** a note
      # governed only by an ancestor's guidance shows nothing here. He
      # took that over the inherited and two-glyph options and accepted
      # out loud that the tree is silent about inheritance. The note
      # view is where that is made good — see `app_guidance.cr`, whose
      # header says why "no guidance" would be a lie there.
      #
      # Read from `guidance_blocks` rather than from the merkle object
      # because the question is *does this note carry lines*, which is
      # a fact about rows — and because rows are what a seeded fixture
      # can write, which is what makes the mark photographable at all.

      # #525's view of the SELECTED note's OWN guidance.
      #
      # **Own-only, and that is what makes Paul's rule structural.** He
      # ruled the UI must not show the cascade -- *"the MCP sees the
      # cascade but the user does not"* -- and the way that is enforced
      # here is not care at eleven call sites but the absence of the
      # data: `ui/` never calls `Guidance#cascade`, so it cannot show
      # the cascade's text, its blocking or its precedence, and a
      # future lane cannot reintroduce them by reading a field that
      # happened to be left in place.
      #
      # The CONTEXT column's "from above" links are NOT an exception.
      # They are an ancestor walk plus "does this note have guidance of
      # its own, and has this device accepted that note's own hash" --
      # the same question `#refresh_guidance_marks!` already asks for
      # the tree gutter. No stop resolution, no blocking, no text.
      #
      # `enabled` is the file's `guidance_enable` pin, carried here so
      # the header's `- disabled` and the strip's shape read one
      # answer per frame rather than asking twice.
      record GuidanceView,
        note_id : Int64,
        own : Array(String),
        own_hash : String?,
        own_accepted : Bool,
        enabled : Bool

      private def refresh_guidance_marks! : Nil
        guided = Set(Int64).new
        @db.db.query("SELECT DISTINCT note_id FROM guidance_blocks") do |rs|
          rs.each { guided << rs.read(Int64) }
        end
        @guided_notes = guided
        # Unaccepted is the DEFAULT, and the set is built that way round
        # deliberately: a note drops out of it only when a matching
        # acceptance row is found, so a missing row, a row for another
        # device and a row naming an older hash all leave the alert on.
        unaccepted = Set(Int64).new(guided)
        guidance = Burl::Guidance.new(@db.db)
        guided.each do |note_id|
          object = guidance.object_for(note_id)
          next unless object
          sid = @notes.find(note_id).try(&.stable_id)
          next unless sid
          unaccepted.delete(note_id) if guidance.accepted?(sid, object.hash)
        end
        @unaccepted_notes = unaccepted
        @guidance_ancestors = compute_guidance_ancestors
        refresh_guidance_view!
      end

      # The selected note's view, recomputed in the same pass as the
      # marks so the gutter and the two guidance surfaces are answers
      # about one frame.
      #
      # Nil when nothing is selected, which is the empty-state frame and
      # every mode that has no note in the body pane. Both consumers
      # return zero height on nil, so a frame with no selection is
      # byte-identical to one from before this feature -- the same
      # property `#shader_offer_h` was built for.
      # The selected note's guidance view, built on demand and **keyed
      # on the selection**.
      #
      # `@guidance_view ||= build` was wrong and the way it was wrong is
      # worth keeping: `||=` is a memo with NO KEY, and the key here is
      # which note is selected. `#recompute_layout!` runs before every
      # scripted step and reaches `#body_text_top`, which reaches
      # `#guidance_section_shown?` -- so the first step of
      # `expand-all,down,...` built and cached a view for the note
      # selected BEFORE the `down`. Every later step then read a view
      # belonging to a different note, and a box whose note has
      # guidance reported `shown=false`.
      #
      # It presented as the wheel doing nothing, which is the same
      # symptom as the three before-frame-1 bugs -- and it is a
      # different cause. That is why it survived the lazy build that
      # fixed those: the view existed, it was simply the wrong note's.
      #
      # The frame loop still calls `#refresh_guidance_view!` once per
      # frame; this is what makes a reader arriving between frames, or
      # before the first one, get an answer about the note that is
      # actually selected now.
      private def guidance_view : GuidanceView?
        id = @tree.selected_row.try(&.item.id)
        return nil unless id
        cached = @guidance_view
        return cached if cached && cached.note_id == id
        @guidance_view = build_guidance_view
      end

      private def refresh_guidance_view! : Nil
        @guidance_view = build_guidance_view
      end

      private def build_guidance_view : GuidanceView?
        # `@body_note_id` first, for `#guidance_ancestors`' reason: the
        # empty state has a tree selection before the database has a
        # schema, and every line below this one is a query.
        return nil unless @body_note_id
        id = @tree.selected_row.try(&.item.id)
        return nil unless id
        guidance = Burl::Guidance.new(@db.db)
        own = guidance.of(id).map(&.text)
        object = guidance.object_for(id)
        sid = @notes.find(id).try(&.stable_id)
        accepted = if (hash = object.try(&.hash)) && sid
                     guidance.accepted?(sid, hash)
                   else
                     # No object means nothing to have accepted. Rows
                     # with no object are a real state -- raw SQL, a
                     # damaged file, a `#set` whose `touch!` raised --
                     # and this answers the FAIL-CLOSED way: not
                     # accepted, so the strip stays up and says so.
                     false
                   end
        GuidanceView.new(note_id: id, own: own, own_hash: object.try(&.hash),
          own_accepted: accepted, enabled: guidance.guidance_enabled?)
      rescue ex : SQLite3::Exception
        # **A database being swapped underneath a layout pass.**
        # `#guidance_section_h` feeds `#body_text_top`, so this runs
        # during LAYOUT as well as during drawing -- and
        # `new-empty-database` closes one database before adopting
        # another, which took the binary down with `no such table:
        # notes` before this rescue existed.
        #
        # Nil is the right answer for THAT case: there is no view of a
        # database that is not there, every consumer already handles
        # nil as "nothing to show", and the next frame builds it
        # properly.
        #
        # **But nil is also what a real error produces, and that is a
        # miss in the direction nobody sees**: no view means no Accept
        # strip, so a genuine failure would quietly stop telling
        # somebody that guidance needs agreeing to. That is the
        # fail-OPEN direction for this feature.
        #
        # So it is SAID, once per process, on stderr. Not raised --
        # the swap case is legitimate and common and must not crash --
        # and not silent. Once rather than per frame because this runs
        # in layout: a real error would otherwise write sixty lines a
        # second and bury itself.
        unless @guidance_query_failed
          @guidance_query_failed = true
          STDERR.puts "burl: guidance could not be read (#{ex.message}); " \
                      "the Accept strip will not appear until this clears"
        end
        nil
      end

      # Every ancestor of the selected note that carries guidance of its
      # OWN, outermost first, with whether this device accepted it.
      #
      # **This is not the cascade and must not become it.** It is
      # `#ancestors` filtered by "has own guidance", each asked the
      # same question the tree gutter asks. No stops, no precedence, no
      # text -- Paul's amendment allows the UI to say WHICH notes above
      # you carry rules and let you jump to them, not what those rules
      # say.
      #
      # Excludes the selected note itself: `#ancestors` includes it, and
      # its own guidance is the box's subject rather than something
      # "from above".
      @guidance_ancestors = [] of Tuple(Int64, String, Bool)

      # Set once when a guidance query fails, so the message above is
      # written a single time rather than once per layout pass.
      @guidance_query_failed = false

      # The cached list the CONTEXT section reads.
      #
      # **Cached, because `#context_backlinks_top` chains off this
      # section's height and therefore runs during LAYOUT.** A query
      # there runs before the frame is drawn and outside
      # `#refresh_from_database!`'s rescue -- and `empty-state-first-note`
      # proved it, crashing the binary with `no such table: notes` while
      # the database was being swapped for a new one. Every other CONTEXT
      # section reads cached state (`@backlinks`, `@attachments`) for the
      # same reason; this one was the odd member.
      def guidance_ancestors : Array(Tuple(Int64, String, Bool))
        @guidance_ancestors
      end

      private def compute_guidance_ancestors : Array(Tuple(Int64, String, Bool))
        # `@body_note_id` as well as the selection, for
        # `#guidance_context_titles`' reason: the empty state has a
        # selection before it has a schema.
        return [] of Tuple(Int64, String, Bool) unless @body_note_id
        id = @tree.selected_row.try(&.item.id)
        return [] of Tuple(Int64, String, Bool) unless id
        guidance = Burl::Guidance.new(@db.db)
        found = [] of Tuple(Int64, String, Bool)
        @notes.ancestors(id).each do |note|
          next if note.id == id
          next if guidance.of(note.id).empty?
          object = guidance.object_for(note.id)
          accepted = if hash = object.try(&.hash)
                       guidance.accepted?(note.stable_id, hash)
                     else
                       false
                     end
          found << {note.id, note.title, accepted}
        end
        found
      end

      private def refresh_queued_conflicts : Nil
        @queued_conflicts = @db.pending_conflict_count
      end

      # #563: `burl.ui.flush_body` (ADR-0044 §1) -- *"the cheap `UPDATE`
      # that is not gated on save-on-close"*, and the one write burl
      # makes while somebody is still typing.
      #
      # **The span is this method and the work is `#write_body!`**, which
      # is the shape ADR-0044 §1 requires rather than a preference: a
      # span goes at a named method boundary because the later
      # auto-instrumentation layer §8 describes wraps names, and cannot
      # reach into a body. Splitting rather than wrapping the existing
      # body in place also keeps this file's diff readable -- the work
      # below is unchanged, line for line.
      #
      # Both attributes are read **before** the write, so they describe
      # what this flush was asked to do rather than what it left behind,
      # and both are booleans about the app's own state. Neither is
      # content (§3): `body_open` is whether a note is loaded at all --
      # the early return in `#write_body!` -- and `body_dirty` is the
      # autosaver's predicate, which is what makes a flush that had
      # nothing to write distinguishable from one that did.
      def flush_body! : Nil
        Burl::Trace.tracer.span("burl.ui.flush_body") do |span|
          span.attributes["burl.ui.body_open"] = !@body_note_id.nil?
          span.attributes["burl.ui.body_dirty"] = @body_autosaver.dirty?
          write_body!
        end
      end

      # The body of `#flush_body!`, unchanged, living one method down so
      # that method can be a boundary. Nothing else calls it, and nothing
      # else should: the span is not optional instrumentation of this
      # work, it is where #563 learns the work happened at all.
      private def write_body! : Nil
        return unless id = @body_note_id
        # Per block, not per body (ticket #46). The editor has carried an
        # id per line since the first half of that ticket landed, so this
        # writes the lines that actually changed and leaves every other
        # block's row -- and, more to the point, every other block's
        # *identity* -- exactly where it was. `Notes#set_body` is still
        # what the MCP server, an import and `demo_seed.cr` call, because
        # they hand over a document and have no ids to hand over with it.
        #
        # The whole read-diff-write-assign cycle is inside this one call
        # and finishes before it returns; see `BodyBlocks` for why that is
        # load-bearing rather than incidental.
        #
        # Against `@body_base` -- the snapshot this buffer was loaded
        # from -- since #270: a block a second writer created or edited
        # while the buffer was open is merged, not flushed away as a
        # deletion. When the merge `diverged` the buffer no longer
        # spells the note and gets rebuilt from the database below.
        merge = BodyBlocks.flush!(@notes, id, @body_editor, @body_base)
        # Styling rides the *same* flush the text does rather than
        # getting a save path of its own, and that is the point: spans
        # are character offsets into the body, so a build that could
        # write one without the other has a window in which the file on
        # disk holds formatting that describes text it doesn't have.
        # Two writes rather than one because they are two columns (see
        # `Notes#set_rich_spans` for why they are not one setter), but
        # one caller, with no path between them that can fail.
        #
        # Skipped entirely for every other format *that has no spans*: a
        # plain or markdown note has none, and writing `"[]"` over its
        # NULL would touch `updated_at` on every note the user so much as
        # looked at, via schema.sql's `notes_set_updated_at` trigger.
        #
        # The second half of that condition is ticket #2's:
        # `#set_selected_format!` keeps a richtext note's spans when it is
        # switched to another format, and `#update_edit_body` keeps
        # re-mapping them through `#sync_rich_spans!`, which is not gated
        # on the format either. Writing only under `"richtext"` would
        # leave the *shifted* offsets in memory and the *original* ones
        # on disk, so a note edited as markdown and switched back to
        # richtext would come back styled over whatever words now sit at
        # the old offsets -- the exact silent-corruption failure keeping
        # the column was supposed to avoid. A note that has never been
        # styled still writes nothing, which is what preserves the
        # `updated_at` reasoning above.
        #
        # ...and skipped when the merge diverged (#270): spans are
        # offsets into the buffer's text, and the note now spells
        # different text. Writing them anyway would be the exact
        # formatting-over-other-words corruption this block exists to
        # prevent -- the same reasoning `Conflicts#apply_scalars!` gives
        # for never applying spans across a text merge. The reload
        # below re-reads spans and text out of the same row together.
        # ...and #545: a column this buffer could not READ is never
        # written from this buffer's parse.
        #
        # `RichText.read` reports the distinction `.parse` cannot --
        # "parsed to no spans" and "could not be parsed" are the same
        # empty array -- and writing the second back is the data loss
        # this branch exists to stop. `Array(Span).from_json` is
        # all-or-nothing, so a single element missing its required `from`
        # discards every readable span beside it, and the next flush
        # persisted that.
        #
        # **The repair is the backend's, and it already existed.**
        # `Burl::RichSpans.remap` reads the stored bytes element-wise:
        # anything carrying `from`/`to` is shifted against the edit, and
        # anything it cannot read is passed through byte for byte
        # (`rich_spans_spec.cr` pins both). So the readable elements stay
        # pointing at the same characters, the unreadable ones survive,
        # and the person's typing is kept.
        #
        # **Leaving the column untouched would have been wrong**, and the
        # reason is worth keeping: the argument for it was that a
        # malformed column has no valid offsets to misalign. That is a
        # property of `Array(Span).from_json` -- all-or-nothing -- and
        # NOT a property of the data, which is usually good elements with
        # one bad one among them. Left unshifted, those good offsets go
        # stale on the first edit and the first repair restores bold over
        # the wrong characters. The UI's body write is the one path that
        # does not remap this column on its own (`remap_rich_spans!` runs
        # only from `set_body`, `append_body` and the merge), so nothing
        # else would have shifted them.
        if !merge.diverged && @rich_spans_unreadable
          after = @body_editor.text
          remapped = RichText.write_back(@rich_spans_stored, true, @rich_spans, @body_text_at_load, after)
          @notes.set_rich_spans(id, remapped)
          # Advanced together, so the next flush remaps from where this
          # one left off rather than re-applying this edit on top of
          # itself.
          @rich_spans_stored = remapped
          @body_text_at_load = after
          note_spans_unreadable!
        elsif !merge.diverged && (@body_format == "richtext" || !@rich_spans.empty?)
          @notes.set_rich_spans(id, RichText.write_back(nil, false, @rich_spans, "", ""))
        end
        @body_autosaver.saved
        @tail_autosaver.edited
        # `Note` is an immutable struct and `@tree` holds a snapshot of
        # them taken at load time, so a body written to SQLite leaves the
        # tree's own copy of that note stale. Harmless while the body was
        # a hidden mode nobody re-entered often; a live bug now that
        # `#sync_body_to_selection!` reloads the editor from
        # `row.item.body` every time the selection comes back to a note
        # -- without this, typing, selecting away, and selecting back
        # would show the *old* text and then flush that old text over the
        # good one. Same `replace_items` re-read `EditController#refresh`
        # does after a structural edit, and for the same reason; it keeps
        # `@expanded` and clamps rather than resets the selection, and a
        # body edit changes no ordering, so nothing moves under the user.
        @tree.replace_items(@notes.all)
        if merge.diverged
          # The note spells lines this buffer does not hold -- a foreign
          # block kept, a foreign edit adopted, a conflict pair. The
          # buffer is rebuilt from the fresh rows (base included), with
          # the caret kept where it was; the guards inside skip the
          # rebuild when the selection has already moved off this note
          # (`#sync_body_to_selection!` reloads the arriving note
          # itself). Not under an open spell menu, though: #115's menu
          # holds columns into this exact buffer, and the next flush
          # merges again anyway.
          reload_body_preserving_caret! unless @mode == Mode::SpellMenu
        else
          # The buffer and the note agree line for line, so the base
          # moves forward to this save -- without this, the user's own
          # last edit would read as "both sides moved" on the next
          # flush and conflict with itself.
          #
          # **From the rows the flush wrote, never a re-read (#417).**
          # This was `@notes.blocks.of(id)`, and d556622's message for
          # it said "the base advances to the rows just written" while
          # the code asked the database again. That question is asked
          # after the merge has committed, outside the write, with
          # nothing bounding the gap -- so a second writer landing in it
          # put its block into the base without putting it into the
          # editor, and the *next* flush found a base block the buffer
          # did not name with base and live text equal, excluded it from
          # `foreign`, and doomed it as the person's own deletion. No
          # conflict row and no signal: the pre-#270 clobber, through
          # the path #270 was written to close.
          #
          # The poll does not cover it, either way round. A write that
          # landed before `@tree.replace_items` above leaves
          # `#reload_from_disk!`'s equality guard looking at a tree that
          # already holds it, so it reloads nothing; and when the buffer
          # is dirty that method flushes *first* and then skips the
          # rebuild because it flushed -- so the flush the poll triggers
          # is the one that deletes.
          #
          # `merge.blocks` is read on the merge's own connection inside
          # the transaction that wrote them, which is the same answer
          # this line wanted with no gap to land in. It is #277's fix
          # one layer up, and the rule `BodyBlocks` states at the top of
          # its file: a base captured anywhere other than the read that
          # built the buffer describes some other moment.
          @body_base = merge.blocks
        end
        # #338. A collision on *this* flush queues a row and, on the
        # `Side::Mine` path the editor takes, deliberately does not
        # diverge -- the body keeps the line the buffer already holds,
        # so the caret is not yanked out from under somebody mid-word.
        # That is the good outcome and it is also why neither branch
        # above can be trusted to notice: the mark has to be asked for
        # off the count the merge returned.
        refresh_body_conflicts! if merge.conflicts > 0
        # The flush is what turned the typed text into `links` rows
        # (`Notes#set_body` -> `#sync_links!`), so it is also when the
        # links that resolved to *nothing* can have changed. Recomputed
        # here rather than per frame, and after the write rather than
        # before it, so the dimmed rows and the real ones describe the
        # same moment.
        refresh_dangling_links!
      end

      # --- ADR-0015: somebody else is writing to this .burl -------------
      #
      # How long the footer says so for, in frames. Long enough to be
      # read at a glance, short enough that a working session with an
      # assistant is not a permanently-lit status line.
      EXTERNAL_CHANGE_FRAMES = 150

      # How long the database must go on being unreadable before the
      # footer says so (#311).
      #
      # **Seconds, not frames, and this is `Composite::FLOOR_SECONDS`'s
      # argument arriving one file late (#351).** It was
      # `TORN_READ_FRAMES_BEFORE_NOTICE = 120`, commented "two seconds at
      # 60fps", and 60fps is exactly what the window is not while this
      # counter runs. A torn read against a clean buffer *is* the idle
      # case: nothing in `#repaint_hint?` is true of it -- `@saving` is
      # down, both autosavers are clean, and `@external_change_frame` is
      # only advanced by a reload that *succeeded* -- so no input for
      # `Pacer::IDLE_AFTER_SECONDS` and the window is already at
      # `Settings::DEFAULT_IDLE_FPS`, 15. 120 frames at 15fps is **eight
      # seconds**, so the one frame constant in this file the pacer could
      # stretch is the one it stretched; the other three sit behind
      # `#repaint_hint?` and are held at 60fps by it. `#elapsed` does not
      # care what the frame rate is, and unlike `Raylib.get_time` it is
      # the clock the render harness can hold still.
      #
      # The number is chosen against what the failure it is reporting
      # actually looks like. A save's window is milliseconds -- ADR-0011's
      # checkpoint, truncate and append, measured at 1.7 ms for a
      # steady-state save in ADR-0017 -- so a real one costs a frame or
      # two and must stay invisible: a status line that flickered on every
      # `burl-mcp` write would be narrating burl working exactly as
      # designed. Two seconds of *continuous* failure is not that. It is a
      # file being rewritten over and over underneath the app, or one that
      # has stopped being a database, and either way the person is looking
      # at contents that are no longer what is on disk and deserves to be
      # told rather than left to find out.
      TORN_READ_SECONDS_BEFORE_NOTICE = 2.0

      # ...and, on the write side, how long the frame waits before trying
      # a refused write again -- the first wait and the longest one
      # (#313). `#write_retry_frames` argues both numbers;
      # `#write_to_database!` argues why a writer wants a backoff where
      # #311's reader deliberately did not.
      WRITE_RETRY_FRAMES_MIN =   4
      WRITE_RETRY_FRAMES_MAX = 120

      # ## And why there is no footer state to go with them
      #
      # The pair above look symmetrical and are not, and the asymmetry is
      # the whole answer to "should a writer that cannot save say so".
      #
      # #311's `Footer::UNREADABLE` earned its own string because a
      # failed *read* is otherwise silent: the app knows the file moved,
      # cannot say what it now holds, and goes on drawing the contents it
      # last managed to read. Nothing on screen contradicts that, so
      # without a message the person is looking at a lie and has no way
      # to know.
      #
      # A failed *write* has no such silence to break. The save indicator
      # is already lit and already saying the true thing -- `unsaved -
      # autosave in 0s`, because the edits really are not on disk and a
      # save really is overdue -- and it says it in the vocabulary
      # `Footer.save_state` has had since the mockup. A second string
      # beside it would have to distinguish "not saved yet" from "cannot
      # save", and the person's answer to both is the same: keep working,
      # or press Ctrl+S. There is nothing burl could offer that `unsaved`
      # does not already cover.
      #
      # It would also be *worse* than nothing at this rate. #311's
      # threshold exists because "a status line that flickered on every
      # `burl-mcp` write would be narrating burl working exactly as
      # designed", and a refused write is far commoner than a torn read:
      # three writers on one `.burl` refuse each other constantly, and
      # every one of those refusals ends in a save a moment later.
      #
      # What does get a word is the write a *person* asked for and did
      # not get -- `#save_now!` and `App#resolve_current!`, both of which
      # would otherwise be a keystroke that silently did nothing. See
      # `Footer.write_refused`.

      # Once a frame: has another connection committed since we last
      # looked, and if so, does this app's view of the database still
      # match it?
      #
      # Two questions rather than one, because they have different costs.
      # `Database#data_version` is two header reads and answers "has
      # *anything* changed" — cheap enough to sit beside the `stat` and
      # the `COUNT(*)` already here. `#reload_from_disk!` reads every row
      # and answers "has anything changed *that we are showing*", which
      # is only worth asking once the first says maybe.
      #
      # ## Why this reads a file that is sometimes not a database (#311)
      #
      # `Database#save`'s comment lists who is exposed to ADR-0011's
      # checkpoint-truncate-append window -- "an outside observer --
      # `rsync`, a Drive client, `cp` -- holds neither the `flock` nor any
      # SQLite lock". **This method is an outside observer too**, and that
      # list did not say so until #311; the comment was written thinking
      # about backup tools, and the one observer the project actually
      # ships is a second burl process.
      #
      # SQLite's own locking cannot cover it. `flock_exclusive` is taken
      # in exactly one place in this codebase -- `Database#save`'s
      # `#with_exclusive_file` -- so writers serialise against writers,
      # and readers take nothing and normally need nothing, because WAL
      # hands a reader a consistent snapshot. What breaks that here is
      # that the truncate and the append happen *behind SQLite's back*:
      # plain file operations on a file SQLite has open, which it never
      # sees and therefore cannot serialise against. Hence
      # `database disk image is malformed` rather than
      # `database is locked`.
      #
      # Measured, live, before this rescue existed: seven `burl-mcp` saves
      # landing while burl-ui had the same `.burl` open killed the window
      # twice. That is the ~19% ADR-0017 measured for a racing `cp`,
      # arriving at a different victim, and it is high rather than rare
      # because this poll is not sampling occasionally -- at 60fps it is
      # ~120 header reads a second, and every note switch widens that to
      # `#reload_from_disk!`'s full every-row read.
      #
      # ## Why the version is consumed *after* the reload and not before
      #
      # It used to be the line above the reload, and the obvious rescue on
      # top of that would have been worse than the crash. Swallowing the
      # error having already recorded the version as seen makes the app
      # never retry it: it sits showing stale content until some later,
      # unrelated write happens to bump the counter again. "Fails to
      # reload" becomes permanent instead of momentary, and silent instead
      # of loud.
      #
      # So the failed poll leaves `@db_data_version` where it was and the
      # next frame tries the whole thing again -- 16 ms later, against a
      # window that lasts milliseconds. `@db.data_version` can raise for
      # the same reason and sits above anything being consumed, which is
      # why one rescue covers both.
      #
      # ## The failure this rescue could never have caught (#319)
      #
      # Everything above is about a read that *raises*, and #319 is a
      # read that does not. A refused write leaves a statement active on
      # the pooled connection, an active statement holds that
      # connection's implicit read transaction open, and from the next
      # read onward the connection answers every query -- this poll
      # included -- out of one frozen snapshot. `#data_version` returns
      # the same integer for the rest of the session, `#reload_from_disk!`
      # is never called because nothing looks changed, `@torn_read_since`
      # stays nil so `Footer::UNREADABLE` never lights, and the app
      # goes on drawing content it believes is current. Live: 2h15m of
      # it, two writes out of date, `body unsaved: no`.
      #
      # **No rescue here was ever going to see that, and no footer string
      # could have been decided on.** A pinned connection is internally
      # consistent -- every read agrees with every other -- so the app
      # holds no observation that distinguishes "nothing has changed"
      # from "I stopped being able to notice". That is why the remedy is
      # in `Database#data_version` and `WriteTransaction.open` rather
      # than here: the condition has to be made impossible, because it
      # cannot be made visible.
      #
      # `SQLite3::Exception` specifically, never a bare `rescue`: a nil
      # dereference inside the reload is a bug in burl, and
      # `Burl::Cli.run` already argues at length why a bug that prints one
      # tidy line is a bug nobody reports.
      private def detect_external_change! : Nil
        version = @db.data_version
        if version == @db_data_version && !@reload_incomplete
          @torn_read_since = nil
          return
        end

        adopt_external_change!(version)
      rescue SQLite3::Exception
        # The other writer is mid-save and the file is briefly not a
        # polyglot (ADR-0011 accepts that; ADR-0017's title concedes it).
        # Nothing is consumed, so the next frame retries.
        #
        # Still on this method rather than on the one below, and that is
        # the placement rather than an accident of where the code was:
        # `@db.data_version` above can raise for the identical reason,
        # and one rescue covering both is what the paragraph headed "Why
        # the version is consumed *after* the reload" already argues for.
        note_torn_read!
      end

      # #563: `burl.ui.detect_external_change` (ADR-0044 §1), and **this
      # method exists so that the span can be conditional and still sit
      # at a boundary.**
      #
      # The poll above runs every frame. ADR-0044 §1 names this as its
      # one conditional emitter in as many words -- *"a span per frame is
      # not instrumentation, it is a denial of service against the
      # collector"* -- so the span cannot go on `#detect_external_change!`
      # itself, and putting it after that method's early return would
      # bury it in a body, which §1 forbids for the auto-instrumentation
      # reason §8 gives.
      #
      # A method is the resolution of those two. The name an
      # auto-instrumentation layer would wrap is this one, and wrapping
      # it produces exactly the spans this hand-written call does --
      # which is not true of any arrangement that leaves the gate and the
      # span in one method.
      #
      # `burl.ui.reload_incomplete` is read at entry because it is the
      # other way in: the gate above falls through on an unmoved version
      # when the *previous* run did not finish, so a span with this true
      # is a retry rather than a fresh write, and the two would otherwise
      # be indistinguishable in a trace.
      private def adopt_external_change!(version : Int64) : Nil
        Burl::Trace.tracer.span("burl.ui.detect_external_change") do |span|
          span.attributes["burl.ui.reload_incomplete"] = @reload_incomplete
          adopt_external_change_work!(version)
        end
      end

      # The body `#detect_external_change!` used to carry, unchanged,
      # moved down so the method above can be the boundary. `#write_body!`
      # sits under `#flush_body!` for the same reason.
      private def adopt_external_change_work!(version : Int64) : Nil
        # The write may have been to `shaders` rather than to `notes`,
        # and `#reload_from_disk!` compares notes -- so it would answer
        # "nothing differed" for a shader that had just been added,
        # edited or deleted, and the session would go on running (or go
        # on ignoring) the set it had at open. That is ticket #129, and
        # it is a trust gap rather than a stale picture: a shader is
        # executable content, the digest is what the user's yes was
        # recorded against, and new GLSL has to expire that yes and ask
        # again.
        #
        # First, so that one frame sees one file: `#reload_from_disk!`
        # can re-snapshot the tree, and a row drawn from the new notes
        # against the old shader set would be a row whose icon and whose
        # title came from two different moments.
        shaders_moved = refresh_shader_trust_if_changed!
        notes_moved = reload_from_disk!
        # #338, and it has to be here rather than inside
        # `#reload_from_disk!` -- which is the whole point of the line.
        # A concurrent write that collides on a line leaves the body
        # holding what the person at the screen already had, so `Notes`
        # compares *equal*, that method takes its early return, and the
        # only thing that moved is a row in `write_conflicts`. Refreshed
        # off the version bump instead, which is the fact that is
        # actually true: something wrote to this file.
        refresh_body_conflicts!
        # ...and the saved-view band (#507), hoisted here for the reason
        # the two lines above were, and #543 is what it cost to have it
        # inside instead.
        #
        # **A view is a row `#reload_from_disk!` cannot see.** That
        # method's early return compares `@notes.all` against
        # `@tree.items`, and **both sides are view-free by
        # construction** -- `Notes#all` filters `NOT_A_VIEW` and the tree
        # deliberately cannot hold one. So a write that adds *only* a
        # view is, to that comparison, indistinguishable from no write at
        # all: it returns `false` before reaching anything, and the band
        # never learns. Exactly #129's shape one table over, and exactly
        # the sentence `#refresh_body_conflicts!` already carries above.
        #
        # **The comment this replaces was true about the wrong gate.** It
        # said the call was unconditional "where the line above is
        # gated", meaning `refresh_references! unless @references.empty?`
        # -- and it really did beat that one. The gate that stopped it is
        # the early return 120 lines earlier, which nothing in that
        # paragraph was looking at.
        #
        # Three writers reach this and none of them can call the seed by
        # hand: a view created over the MCP (#540's `burl_view_create`,
        # which is how this surfaced), one arriving by drain, and one
        # written by a second burl on the same file. The in-app paths
        # call it themselves.
        #
        # Unconditional rather than gated on `notes_moved`, because the
        # case that matters is precisely the one where nothing else
        # moved. It is idempotent -- it opens a reference only for a view
        # it is not already holding -- and this runs on a version bump
        # rather than per frame.
        seed_smart_views!
        # Both only once the read came back whole. `@reload_incomplete`
        # is cleared inside `#reload_from_disk!`, at the end of the run
        # that finished.
        #
        # #563's counter goes on this line and not at the top of the
        # method, and the placement is the whole of the decision. The
        # early return above is `version == @db_data_version &&
        # !@reload_incomplete`, so an *incomplete* reload falls through
        # it with the version unmoved -- counting at entry would count
        # those, and counting after the early return would count a torn
        # read once per retrying frame. Here the question asked is the
        # one the field's name claims: did `PRAGMA data_version` move,
        # and did this session finish adopting the move.
        @db.note_external_change! if version != @db_data_version
        @db_data_version = version
        @torn_read_since = nil

        # Only once one of the two found a real difference. Announcing a
        # change that did not reach the screen would be noise.
        #
        # The undo stack is cleared for the notes half alone. An undo
        # whose closures predate somebody else's *note* edit does not
        # fail loudly when replayed -- it silently writes captured rows
        # back over their work (see `EditController#clear_history!`) --
        # but nothing on that stack has ever touched the `shaders`
        # table, so throwing the user's undo away because an assistant
        # saved an icon would be a cost with nothing bought by it.
        @ctl.clear_history! if notes_moved
        return unless notes_moved || shaders_moved
        @external_change_frame = @frame
      end

      # A frame in which the database could not be read, opening a run if
      # one is not already open (#311).
      #
      # **`||=` is the whole of what used to be a frame guard**, and
      # #351's move to a clock is what retired it. Both rescues call
      # this, and they can both fire in one frame -- this method swallows
      # its own exception rather than re-raising, so a failure here does
      # not stop `#refresh_from_database!` going on to try the five reads
      # below it and failing again. While this incremented a counter that
      # had to be caught: two increments in one frame put the footer's
      # notice up in half the time on exactly the frames where the most
      # had gone wrong. A run's *start* cannot be reached twice -- the
      # second call finds it already set and leaves it -- so the guarantee
      # is the same one with nothing left to keep in sync.
      private def note_torn_read! : Nil
        @torn_read_since ||= @elapsed
      end

      # Adopt whatever is in the database now, keeping the user where
      # they are. Returns whether anything actually differed.
      #
      # Neither existing method does this, and the gap between them is
      # the point. `#reset_to!` re-reads everything but deliberately
      # destroys the user's place -- new `TreeView` (so the tree
      # collapses and the selection drops to row 0), new
      # `EditController`, cleared mode, find and history -- because it
      # means "this is a different file". `EditController#refresh` keeps
      # the place but is one private line that only touches the tree.
      # This is the third thing: same file, same place, new contents.
      #
      # Written for ADR-0015's second writer and no longer only about
      # one. `App#resolve_current!` (app_conflicts.cr) is the second
      # caller since #240, because "same file, same place, new contents"
      # turns out to describe answering a merge conflict word for word --
      # the writer is us, and every consequence below is identical. That
      # method's own comment argues why reusing this beat keeping the
      # two-line refresh it had; what matters here is that a caller
      # arriving from a write *it* just made must flush before making it,
      # not leave the flush on line 3 of this method to land on the far
      # side of its own change.
      #
      # **Everything above describes the work, and the work is now
      # `#adopt_database_rows!` one method down.** This method is the
      # span boundary and nothing else.
      #
      # #563: `burl.ui.reload_from_disk` (ADR-0044 §1), and the ticket's
      # own reason for it -- *"the UI didn't update" is #563's one
      # unexplained phrase*. It is the only seam that can say whether a
      # reload was reached, whether it found anything, and how long it
      # took.
      #
      # Unconditional, unlike `#detect_external_change!`'s: the three
      # callers are a version bump and two conflict resolutions, none of
      # them per frame, so there is no flood to gate against. A span on
      # the run that takes the equality guard and returns `false` is the
      # *interesting* one for the ticket's phrase -- "reached, compared,
      # found nothing" is a different answer from "never called", and
      # only one of those two is a picture that should have updated.
      #
      # `burl.ui.changed` is that answer, and `burl.ui.note_count` is
      # read after the work so it describes the tree the frame will draw.
      # Both are counts (§3); neither names a note.
      private def reload_from_disk! : Bool
        Burl::Trace.tracer.span("burl.ui.reload_from_disk") do |span|
          changed = adopt_database_rows!
          span.attributes["burl.ui.changed"] = changed
          span.attributes["burl.ui.note_count"] = @tree.items.size
          changed
        end
      end

      # The body of `#reload_from_disk!`, unchanged, one method down for
      # the boundary reason `#write_body!` and
      # `#adopt_external_change_work!` are.
      private def adopt_database_rows! : Bool
        fresh = @notes.all
        # `Note` is a struct, so this is a value comparison of every
        # column of every row. Sorted because neither side promises an
        # order (`Notes#all` is an unordered `SELECT`, `TreeView#items`
        # flattens a hash of sibling lists).
        #
        # This guard is what makes the whole mechanism safe to be wrong
        # about: any spurious trigger -- a `data_version` read that
        # landed on a different pooled connection, our own write seen
        # from the wrong side -- costs one comparison and stops here,
        # rather than clearing an undo stack the user still wants.
        #
        # `@reload_incomplete` is what suspends it, and only for one run
        # (#311). See the paragraph below for why an unfinished reload has
        # to bypass a guard whose whole job is to stop unnecessary ones.
        if !@reload_incomplete && fresh.sort_by(&.id) == @tree.items.sort_by(&.id)
          return false
        end

        # ## Everything past here mutates, and any of it can raise
        #
        # This method reads the database in five more places after the
        # first thing it changes -- `#flush_body!` writes, then
        # `@notes.all` again, then the caret-preserving body reload, then
        # the find/task/dictionary refreshes -- and every one of those
        # reads can meet ADR-0011's window and raise
        # (`#detect_external_change!` argues the mechanism). So a torn
        # read does not only fail this reload; it can fail it *half done*,
        # with the tree replaced and the open task panel still listing
        # rows that no longer exist.
        #
        # Leaving the version unconsumed is not enough on its own to
        # recover from that, and this is the part that is easy to miss:
        # the retry would come back next frame, find `fresh` now equal to
        # the tree it already replaced, take the guard above and return
        # `false`. The reload would be reported as "nothing differed" --
        # so the undo history that is now unsafe never gets cleared, the
        # panels stay stale, and the footer never says a word. The crash
        # would have been traded for a quieter wrong answer, which is
        # exactly what #311 says not to do.
        #
        # Hence a flag rather than a comparison: a run that does not reach
        # the bottom leaves it set, and the next attempt ignores the guard
        # and re-applies the whole thing. It costs a `true` from a reload
        # that may have changed nothing visible the second time round --
        # an undo stack cleared once too often -- and that is the right
        # side to be wrong on, for the same reason the guard exists at
        # all.
        @reload_incomplete = true

        # The human's in-progress typing outranks the other writer, and
        # goes in first so the reload below reads a database that already
        # contains it. Guarded on the autosaver rather than the mode, the
        # same predicate every other destructive path here uses: a flush
        # that is not needed still rewrites `body`, re-derives its links
        # and touches `updated_at`.
        #
        # "Outranks" stopped meaning "overwrites" with #270: the flush
        # merges against the buffer's base snapshot, so the other
        # writer's blocks survive it, and a diverged merge has already
        # rebuilt the buffer by the time it returns -- which is why the
        # caret-preserving reload further down skips the flushed case.
        flushed = @body_autosaver.dirty?
        flush_body! if flushed

        # By id, not by index: `replace_items` clamps `@selected` by
        # *index*, so a note inserted above the selection would silently
        # leave a different row highlighted -- the same bug the
        # drag-to-reparent work found by looking at a golden and noticing
        # the wrong row was blue.
        selected_id = @tree.selected_row.try(&.item.id)
        # Re-read rather than reusing `fresh`: the flush above may have
        # written to it, and `flush_body!` re-snapshots the tree from its
        # own query.
        @tree.replace_items(@notes.all)
        @tree.reveal(selected_id) if selected_id

        # The body pane, in three cases rather than the two it had
        # before #270.
        #
        # Outside the editor the pane is a read-only view -- and "a
        # read-only view cannot have diverged from the database", the
        # invariant `#sync_body_to_selection!` documents, is exactly
        # what stops being true when a second writer exists. This is
        # where it gets put back, wholesale, as ever.
        #
        # In `EditBody` with nothing flushed above, the buffer is
        # *idle*: the user is looking at it, not mid-word in it, and an
        # MCP append they asked for should appear rather than sit
        # invisible in the file (#270's second bug). The caret-keeping
        # reload adopts it without moving them; its own guards make it
        # a no-op when this note is not the one that changed. When the
        # flush *did* run, it merged and -- if anything diverged --
        # already rebuilt the buffer itself, so reloading again here
        # would only cost the editor's undo history for nothing.
        #
        # An open spell menu still blocks any reload: #115's menu holds
        # columns into the buffer behind it.
        if @mode == Mode::EditBody
          reload_body_preserving_caret! unless flushed
        elsif !editing_body?
          reload_body_from_tree!
        end

        # Find results carry titles and ids copied out of the database
        # when the query was last run, so an open find panel would go on
        # offering rows that have been renamed or deleted.
        refresh_find_results! if @mode == Mode::Find
        # ...and the task list, which is a view over exactly the bodies
        # that just changed underneath it. An open aggregate is the
        # surface most likely to be *wrong* after an external write:
        # `burl-mcp` completing a task (#181) rewrites one line of one
        # note, and a panel that went on listing the old text would be
        # showing a task as open that the assistant beside it has just
        # ticked off.
        refresh_references! unless @references.empty?
        # ...and the word list (#252). The narrowest of the three and
        # still the same fact: a second burl on this file, or a person
        # at `sqlite3`, can add or remove a row while this panel is up,
        # and an open list offering to forget a word that has already
        # gone is the panel disagreeing with the file it is a view of.
        refresh_dictionary! if @mode == Mode::Dictionary
        # The last statement, deliberately: everything above it has run,
        # so there is nothing left for a retry to finish (#311).
        @reload_incomplete = false
        true
      end

      # Reload the body pane's four ivars from the tree's current
      # snapshot of the selected row.
      #
      # Extracted from `#sync_body_to_selection!`, which cannot be reused
      # wholesale here: it returns early when the selected id has not
      # changed, and that is precisely this case -- same note, different
      # contents. Its other two jobs (flushing the outgoing note, resetting
      # the scroll) belong to a selection *move* and would be wrong here,
      # where the reading position should survive.
      private def reload_body_from_tree! : Nil
        row = @tree.selected_row
        @body_note_id = row.try(&.item.id)
        # Seeded with the note's block ids, which is what makes the next
        # flush a per-block write rather than a whole-buffer one -- and
        # what stops a reload from writing *stale* ids over fresh blocks
        # when the second writer of ADR-0015 is the reason we are here.
        # This method is that reload as well as the selection load, so
        # re-seeding in one place covers both.
        #
        # The base snapshot rides the same read (#270): it is what the
        # next flush merges against, so it must describe the exact rows
        # this buffer was built from -- captured here and advanced by
        # `#flush_body!` after each save, it can never describe a buffer
        # other than the one beside it.
        @body_editor, @body_base = BodyBlocks.load(@notes, @body_note_id, row.try(&.item.body) || "")
        # #338's marks belong to the note this buffer now holds, and
        # they decide the pane's own geometry (`#body_gutter_w`), so
        # they are re-asked here rather than left to the draw pass. This
        # method is the selection load *and* the reload, so once covers
        # both -- the same sentence the block ids above are seeded under.
        refresh_body_conflicts!
        # The **entry snapshot**: block id to the text that block held
        # when this buffer was built (#292). It looks like `@body_base`
        # under another name, and the difference is the whole of why it
        # exists -- `@body_base` moves forward on every autosave flush,
        # and this does not move until the buffer is rebuilt.
        #
        # `#body_row_written?` is what reads it, and #289 is why it has
        # to exist. "Did this session write row N" cannot be asked of
        # `@body_base` without the answer depending on whether the 1.5s
        # debounce happened to fire, which is a coin toss rather than a
        # rule. Nor can it be asked of `TextEditor#line_id` alone: a
        # line typed and then autosaved comes back *with* an id, so a
        # nil id proves a line is new and a non-nil one proves nothing.
        # Against a snapshot the autosaver cannot touch, both questions
        # answer the same way whatever the timer did.
        #
        # A `Hash` rather than the `Array(Block)` beside it because the
        # lookup is by id, once per row, on the way out of the editor.
        @body_entry_text = @body_base.to_h { |block| {block.stable_id, block.text} }
        # Text and the offsets describing it, always out of the same row
        # of the same snapshot -- `#flush_body!` writes them together for
        # the same reason.
        @body_format = row.try(&.item.format)
        @body_extension = row.try(&.item.extension)
        @body_view = row.try(&.item.view)
        # #545's three pieces of state, captured here because this is the
        # only place a buffer is loaded and they must describe the same
        # row as the spans beside them.
        #
        # `.read` rather than `.parse`: **"parsed to no spans" and "could
        # not be parsed" are the same empty array**, and writing the
        # second back on the next flush destroys every span in the note.
        # `Array(Span).from_json` is all-or-nothing, so one bad element
        # discards its readable neighbours too.
        reading = RichText.read(row.try(&.item.rich_spans) || "")
        @rich_spans = reading.spans
        @rich_spans_unreadable = reading.unreadable
        # The bytes as stored, kept only when they could not be read --
        # they are what `Burl::RichSpans.remap` is given instead of this
        # buffer's parse, so the elements the backend CAN read stay
        # aligned and the ones it cannot survive byte for byte.
        @rich_spans_stored = reading.unreadable ? row.try(&.item.rich_spans) : nil
        # ...and the text those offsets describe, which is `remap`'s
        # `before`. Taken from the editor rather than from `item.body`
        # because the editor is what `BodyBlocks.load` actually built --
        # from joined blocks when the note has them and from the body
        # only when it does not, and an offset measured against the wrong
        # one of those is an offset into a different string.
        @body_text_at_load = @body_editor.text
        refresh_dangling_links!
      end

      # `#reload_body_from_tree!` for a buffer somebody is *in* (#270):
      # same wholesale reload, with the caret put back where it was --
      # `TextEditor#move_to` clamps, so a caret past the new text's end
      # lands on the nearest position that exists.
      #
      # The guards are the method's other half. It rebuilds nothing when
      # the selection has moved off the loaded note (that reload belongs
      # to `#sync_body_to_selection!`, which is mid-flight in exactly
      # that case) and nothing when the tree's copy already reads like
      # the buffer -- an external change to some *other* note must not
      # cost this one its editor undo history, which a rebuild discards.
      private def reload_body_preserving_caret! : Nil
        row = @tree.selected_row
        return unless row && row.item.id == @body_note_id
        return if @body_editor.text == row.item.body
        cursor = @body_editor.cursor
        reload_body_from_tree!
        @body_editor.move_to(cursor)
      end

      # --- text: one pair of primitives, not seven raw raylib calls ---
      #
      # Every piece of text in the app goes through these two, and both
      # `app.cr` and `app_draw.cr` call them (same class, reopened). The
      # wrapping is not cosmetic: `draw_text_ex`/`measure_text_ex` take a
      # font *and* a spacing on top of the size the old
      # `draw_text`/`measure_text` took, and the body caret's whole
      # correctness rests on the drawn glyphs and the measured width
      # having been produced from an identical (font, size, spacing)
      # triple. Every open-coded call site would be another chance for
      # one of those three to drift out of step — which is exactly how
      # the cursor-misalignment bug got in, back when the "measurement"
      # was a flat 10px-per-character constant sitting next to a
      # proportional font.
      #
      # `Int32` in and out, so every caller keeps the integer pixel
      # coordinates the layout math is written in and the float
      # conversion lives in exactly one place.
      # `face` picks the atlas (ticket #64 added the second one). It is a
      # parameter on this pair rather than a field somewhere because that
      # is the whole point of the pair: the drawn glyphs and the measured
      # width have to come from an identical `(font, size, spacing)`
      # triple, and a *mode* somebody could forget to set back would be a
      # fourth way for those to drift apart. Passing the face as an
      # argument makes every call site state which one it means.
      #
      # ## The three resolvers are the only places that know the mapping
      #
      # There are three pairs of parallel names -- `@font`/`@bold_font`,
      # `@pen_cache`/`@bold_pen_cache`,
      # `@measure_cache`/`@bold_measure_cache` -- and before this they
      # were each unpacked at the point of use by a ternary on a `Bool`.
      # Six such ternaries, all of which had to agree, and a third face
      # would have needed six more names chosen in six places.
      #
      # Now the pairs are storage and the `case` is the lookup. **Each
      # one is `in`, not `when`**, so adding `Face::Oblique` (#96) is a
      # compile error in exactly three places rather than a silent
      # fallthrough to the regular atlas in any of them. That is the
      # completeness guarantee this widening is for; `Fonts::Face` argues
      # the rest.
      private def face_font(face : Fonts::Face) : Raylib::Font
        case face
        in .regular?      then @font
        in .bold?         then @bold_font
        in .oblique?      then @oblique_font
        in .bold_oblique? then @bold_oblique_font
        end
      end

      private def face_pen_cache(face : Fonts::Face) : Fonts::PenCache
        case face
        in .regular?      then @pen_cache
        in .bold?         then @bold_pen_cache
        in .oblique?      then @oblique_pen_cache
        in .bold_oblique? then @bold_oblique_pen_cache
        end
      end

      private def face_measure_cache(face : Fonts::Face) : Fonts::MeasureCache
        case face
        in .regular?      then @measure_cache
        in .bold?         then @bold_measure_cache
        in .oblique?      then @oblique_measure_cache
        in .bold_oblique? then @bold_oblique_measure_cache
        end
      end

      private def draw_text(text : String, x : Int32, y : Int32, size : Int32, color : Raylib::Color,
                            face : Fonts::Face = Fonts::Face::Regular) : Nil
        Raylib.draw_text_ex(face_font(face), text,
          Raylib::Vector2.new(x: x.to_f32, y: y.to_f32),
          size.to_f32, Fonts::TEXT_SPACING, color)
      end

      # The same call with a `Float32` x, for the one caller that has a
      # sub-pixel position worth keeping: a row split into
      # `[slot][title]` places the title at
      # `TEXT_X + pen_advance(prefix)`, and rounding that to an `Int32`
      # here would move every title by up to half a pixel relative to the
      # single `DrawTextEx` the split replaced. The render goldens run at
      # `MAX_DIFF_PIXELS=0`; half a pixel is not a rounding preference,
      # it is a failing test.
      #
      # A second method rather than an `x : Int32 | Float32` parameter or
      # an overload of the name above, so the integer discipline the
      # pair's comment describes stays visible at every call site:
      # `draw_text` means "the layout math is in whole pixels", and
      # `draw_text_at` means "this x came out of `#pen_advance` and is
      # deliberately not whole". `y` stays `Int32` because row layout
      # genuinely is integral, and `face` is here for the same reason it
      # is on the pair: whoever draws bold text must pen-walk it with the
      # bold face too, and a parameter is what makes each call site say
      # which it meant.
      private def draw_text_at(text : String, x : Float32, y : Int32, size : Int32, color : Raylib::Color,
                               face : Fonts::Face = Fonts::Face::Regular) : Nil
        Raylib.draw_text_ex(face_font(face), text,
          Raylib::Vector2.new(x: x, y: y.to_f32),
          size.to_f32, Fonts::TEXT_SPACING, color)
      end

      # Where the pen stands after `text` -- the companion of
      # `#draw_text_at`, and the only correct way to ask "what x does the
      # next glyph start at" for a string this app draws.
      #
      # Not `#measure_text`. `Fonts.pen_advance` carries the full
      # argument for why those are different numbers; the short version
      # is that a measured width is rounded and is computed by a
      # different expression than the one `DrawTextEx` walks.
      private def pen_advance(text : String, size : Int32,
                              face : Fonts::Face = Fonts::Face::Regular) : Float32
        face_pen_cache(face).advance(face_font(face), text, size)
      end

      # Rounded, not truncated: this is a width in pixels, and
      # `#visual_column_for_pixel` compares it against a click position,
      # where consistently biasing half a pixel toward zero is a free
      # way to make the caret land one character early on some columns.
      #
      # The rounding, the spacing and the font now live inside
      # `Fonts::MeasureCache#measure` rather than here, because the memo
      # has to cache the *final* integer: caching the float and rounding
      # afterwards would be a second place for the drawn caret and the
      # measured width to drift apart, which is the one thing this pair
      # of wrappers exists to prevent. See that class for why measuring
      # the same strings every frame was 15-23% of the frame.
      private def measure_text(text : String, size : Int32,
                               face : Fonts::Face = Fonts::Face::Regular) : Int32
        face_measure_cache(face).measure(face_font(face), text, size)
      end

      # --- burl as a Clay render target (#216) ---
      #
      # `Burl::UI::ClayRender` walks a `ClayCR::RenderCommands` and calls
      # these four; the walk itself names no raylib and knows nothing
      # about burl. This is deliberately *here*, immediately under the
      # text pair above, because that adjacency is the whole argument for
      # the seam being an interface rather than a pair of injected procs:
      # #216's second requirement is "text through burl's own path, not a
      # second one", and `#clay_draw_text` below is one line long and
      # calls the same `#draw_text` every other glyph in this app goes
      # through. A proc parameter would have let each call site restate
      # that, and the shortest thing to pass would have been a raw
      # `Raylib.draw_text_ex` closure -- the second text pipeline,
      # arriving as a convenience. See `clay_render.cr`'s header.
      #
      # Public rather than private only because Crystal will not accept a
      # private method as the implementation of a `Target` abstract def.
      # Nothing outside `ClayRender` should call them.
      include ClayRender::Target

      def clay_fill_rect(x : Int32, y : Int32, width : Int32, height : Int32,
                         color : LibClay::Color) : Nil
        Raylib.draw_rectangle(x, y, width, height, raylib_color(color))
      end

      # No `face` argument, and that is not an oversight -- see
      # `clay_render.cr`'s "What is *not* claimed here". Clay's text
      # config carries a `font_id`, not a weight, and no surface burl
      # declares through Clay asks for a non-regular face yet, so every
      # face `#prefix_width` selects is unexercised through this path
      # rather than covered by it. This said "the bold atlas" until #96,
      # when there were two faces to be unexercised rather than four.
      def clay_draw_text(text : String, x : Int32, y : Int32, size : Int32,
                         color : LibClay::Color) : Nil
        draw_text(text, x, y, size, raylib_color(color))
      end

      # Replaces the current scissor rather than nesting under it --
      # raylib's own semantics, and what `ClayRender` expects, because
      # the nesting is the executor's stack rather than this method's
      # business.
      def clay_begin_clip(x : Int32, y : Int32, width : Int32, height : Int32) : Nil
        Raylib.begin_scissor_mode(x, y, width, height)
      end

      def clay_end_clip : Nil
        Raylib.end_scissor_mode
      end

      # Clay's colours are `Float32` per channel; raylib's are `UInt8`.
      # Lives here beside the two methods that need it rather than in
      # `clay_render.cr`, which is written entirely in `LibClay::Color`
      # so that the walk compiles and specs without linking raylib at
      # all.
      private def raylib_color(c : LibClay::Color) : Raylib::Color
        Raylib::Color.new(r: c.r.to_u8, g: c.g.to_u8, b: c.b.to_u8, a: c.a.to_u8)
      end

      # Keeps the body pane showing whatever the tree has selected, and
      # is the *only* place `@body_note_id`/`@body_editor` are loaded.
      #
      # That single-point-ness is the whole design. Every action that can
      # change the selection -- arrows, a click, a completed drag-to-
      # reparent, delete, undo/redo, and whatever gets added next -- gets
      # the right body shown and the previous one saved without knowing
      # this method exists, because `#update` calls it once per frame
      # before dispatching any of them. The alternative (teaching each
      # of those call sites to reload the body) is the shape of bug this
      # codebase keeps finding by hand: the one call site nobody
      # remembered.
      #
      # Order matters twice here. `flush_body!` reads `@body_note_id`, so
      # the old note is saved *before* anything is reassigned. And the
      # flush only happens when the caret was in the body (`EditBody`) --
      # in `Tree` mode the pane is a read-only view that cannot have
      # diverged from the database, and writing it back would resurrect
      # the body of a note that was just deleted.
      private def sync_body_to_selection! : Nil
        id = @tree.selected_row.try(&.item.id)
        return if id == @body_note_id

        # #213: the selection is leaving the note a table cell is being
        # edited in, so the cell is written *now*, while the buffer it
        # was numbered against is still the one loaded. This is the same
        # gap the `EditBody` flush below closes, one surface further in
        # -- and it is the reason `#commit_table_cell!` exists as
        # something other than a keybinding. Arrowing off a note
        # mid-edit keeps the cell, exactly as arrowing off it mid-
        # sentence keeps the sentence.
        commit_table_cell! if table_cell_focused?

        leave_body_editor! if @mode == Mode::EditBody
        # Read *after* the flush, not before: `flush_body!` re-snapshots
        # the tree's items, so a row captured earlier would be a copy
        # from the superseded array. `#reload_body_from_tree!` is where
        # the four body ivars are loaded (it is also ADR-0015's reload
        # path, which needs them without any of this method's other
        # jobs); `RichText.parse` being tolerant by contract is why a
        # NULL `rich_spans` needs no case here.
        reload_body_from_tree!
        # Belongs to a selection *move* specifically, which is why it is
        # here and not in the shared loader: arriving at a different note
        # starts at its top, but a note whose text changed underneath the
        # reader should not yank them back to the top of it.
        @body_scroll.scroll_to(0)
        # #332's four, on exactly the same terms and in the same breath,
        # because they are the same fact about a different pane: a
        # quadrant's offset is a place in *this* note's DO column and
        # means nothing in the next note's.
        reset_matrix_scroll!
        # #374's calendar is the same fact once more, and one step
        # further from the buffer: the month somebody paged to and the
        # place they had scrolled the agenda to are both about *this*
        # note's dates, and neither means anything in the next note's.
        reset_calendar_view!
      end

      # --- D7: following a link ------------------------------------------

      # Select `id`, remembering where we were.
      #
      # `#reveal` rather than `#select_item` for the reason
      # `app_find.cr` gives: a link target arrives as a bare id from a
      # query that never looked at the outline, and `select_item` is
      # documented to ignore a row buried inside a collapsed parent --
      # which most of a real tree is. The `sync_body_to_selection!` on
      # the end is what makes the jump land within this call rather than
      # on the next frame, which matters for `run_script` (it dispatches
      # a whole scenario before the first frame is drawn) and costs a
      # real keypress nothing.
      #
      # That sync is also what saves the note being left: it flushes the
      # body and drops out of `EditBody` when the selected id changes,
      # so following a link mid-sentence keeps the sentence.
      def navigate_to!(id : Int64) : Nil
        return if id == @body_note_id
        if from = @body_note_id
          @nav_history << from
          # Bounded so a long session of link-hopping cannot grow this
          # without limit. 64 is far past what "go back" is ever used
          # for in one sitting and small enough to be free.
          @nav_history.shift if @nav_history.size > NAV_HISTORY_MAX
        end
        @tree.reveal(id)
        sync_body_to_selection!
      end

      # Alt+Left: back to where the last link was followed from.
      #
      # Pops rather than walking a cursor along a list, so there is no
      # "forward" -- deliberately, for now: forward is only meaningful
      # with a cursor that back does not truncate, and a second
      # direction is worth adding when something asks for it rather than
      # on the theory that a browser has one.
      def navigate_back! : Nil
        return unless id = @nav_history.pop?
        # Not through `#navigate_to!`, which would push the note we are
        # leaving onto the very stack we are unwinding -- back, then
        # back again, would bounce between two notes forever.
        @tree.reveal(id)
        sync_body_to_selection!
      end

      # Ctrl+Enter: follow the `[[...]]` -- or, since #156, the
      # `http`/`https` URL -- the caret is inside.
      #
      # **This is the editing view's whole gesture**, and it is the
      # binding that already existed rather than a new one. The rule
      # `app_body.cr` states at length is that a click follows a link in
      # the read-only body and places the caret in the editable one, with
      # Ctrl+Enter as the caret's way to follow; a URL joins that rule
      # instead of getting a third. Ctrl+click was asked for and is
      # the caret's way to follow while editing, and Ctrl+click is
      # the *pointer's* -- `#add_body_cursor` (app_body.cr) gives a URL
      # priority over multi-cursor in the one place the two overlap.
      # Two gestures for the same verb because the caret and the pointer
      # are two places a person can be pointing from; neither is a
      # special case of the other.
      #
      # Reads the *editor buffer*, not the note's saved body, because
      # the caret is an offset into the buffer -- and because a link
      # typed thirty seconds ago and not yet autosaved is still a link
      # the user can see on screen and expects to work.
      #
      # A dangling target is a no-op, and silently so: the CONTEXT
      # column is already saying that link points nowhere (dimmed, with
      # `(new)`), and a keystroke that opened an error box for a typo
      # would be a worse way to learn the same fact.
      def follow_link_at_caret! : Nil
        return unless @body_note_id
        text = @body_editor.text
        offset = body_caret_offset
        ref = Burl::WikiLinks.at(text, offset)
        unless ref
          # The URL half (#156). Asked second, the same precedence the
          # click hit test and the source view's colouring use -- a
          # caret inside `[[see https://x.test]]` follows the wikilink,
          # because that is the run the editor drew blue.
          #
          # `Platform.open_url` is what enforces the `http`/`https`
          # allowlist and what makes this the *same* call site the click
          # path uses rather than a second way to reach the OS. Its
          # `false` is dropped here rather than surfaced, matching the
          # dangling-target no-op two paragraphs up: a keystroke that
          # opened an error box for a `javascript:` link would be a worse
          # way to learn the same fact than the stderr line it already
          # prints.
          if url = ExternalLinks.at(text, offset)
            Platform.open_url(url.url)
          end
          return
        end
        # `#resolve_ref`, not `#resolve_title` (ticket #42): the id is
        # authoritative and the text half is presentation, so once the
        # target has been renamed this is the whole difference between
        # following the link and doing nothing at all -- while
        # `Notes#links_out` went on resolving that same link correctly
        # in the CONTEXT column beside it.
        return unless id = @notes.resolve_ref(ref)
        navigate_to!(id)
      end

      # The primary caret as a character offset into the whole body --
      # `TextEditor` counts in `{row, col}`, `WikiLinks` in offsets from
      # the start of the text, and this is the one place they meet.
      #
      # `+ 1` per line for the newline that `#text`'s `join` puts back
      # between them: the editor's model has no `\n` inside any line, so
      # the separators exist only in the joined string the extractor
      # scans.
      private def body_caret_offset : Int32
        pos = @body_editor.cursor
        offset = 0
        (0...pos.row).each { |row| offset += @body_editor.line(row).size + 1 }
        offset + pos.col
      end

      # Where a left-click goes, for *every* caller: the real mouse (via
      # `#handle_tree_mouse` and `#update_tree`), the click-away path out
      # of `EditBody`, and `run_script`'s `"click:x:y"`. One router rather
      # than three, so a scripted click cannot reach a different outcome
      # than a real one -- the same "no back door" rule `build_actions`
      # states, applied to the one gesture that can't be a zero-argument
      # action.
      #
      # A click in the body pane hands the caret to the editor *and*
      # positions it in the same gesture; anything else is a tree click.
      def handle_click(px : Int32, py : Int32) : Nil
        # #213: a click anywhere that is not the cell the caret is in
        # commits that cell first. Here rather than inside one of the
        # arms below because *every* arm is "somewhere else" -- a tree
        # row, a backlink, another cell, the blank space under the table
        # -- and the one thing none of them may do is discard what
        # somebody typed. See `#commit_table_cell_on_click!` for why
        # commit and not cancel, and for the same-cell test that stops a
        # second click inside the focused cell resetting its caret.
        commit_table_cell_on_click!(px, py) if table_cell_focused?
        # #507 AC 8'"'"'s "or blur", beside #213'"'"'s rule above and for the
        # identical reason: every arm below is somewhere else, and none
        # of them may discard what somebody typed. Committing rather than
        # cancelling, for `#commit_table_cell_on_click!`'"'"'s reason -- a
        # person who typed a query and clicked a result meant the query.
        blur_view_query!(commit: true) if view_query_focused? && !on_view_query_row?(px, py)
        # #457: the footer's marked-line count, checked before every
        # pane arm because it is in none of them -- the footer is below
        # `content_h`, so a press here would otherwise fall through to
        # whichever arm's rectangle reaches furthest down.
        #
        # `#in_footer_marked?` is false on every frame that did not draw
        # a count, so this costs one nil check when nothing is marked,
        # which is almost always. It returns rather than falling
        # through, for `#update_context_menu`'s reason: a click that
        # both went somewhere *and* reselected a row underneath would
        # make the gesture do two things.
        if in_footer_marked?(px, py)
          @actions["goto-next-marked-line"].call
          return
        end
        # The search drawer (#496), before every pane arm because it is
        # in none of them: the strip sits below `content_h`, where no
        # pane reaches, and a press in it is a toggle, a field or a chip.
        #
        # `#on_search_surface?` rather than `#in_search_drawer?` since
        # #510, because the strip is only half the drawer's surface. The
        # completion box grows *upward* out of the filter field, so it is
        # above `content_h` and partly over the tree pane. This gate
        # asked for the strip alone while the method it guards asks the
        # picker first -- and says in its own comment that the box is
        # drawn outside the strip. Four of six offered rows could not be
        # clicked, in every mode. The predicate carries the measurement.
        if on_search_surface?(px, py)
          handle_search_click(px, py)
          return
        end
        # The CONTEXT column, checked first because it is disjoint from
        # the other three. Before D5's interaction item there was no arm
        # for it at all and a press out here fell through to
        # `#handle_tree_click`, which happily resolved its y into a
        # *tree* row -- so clicking a backlink selected an unrelated
        # note. See `#handle_context_click` (app_attachments.cr).
        #
        # It used to say "decided by x alone", and that was the residue
        # of the same bug rather than a property worth having (#211):
        # the pane stops at the footer, and a press on the footer at
        # this x is not a press in this column. It asks the rectangle
        # Clay placed now, so the arm and the pixels cannot drift apart.
        if @panes.context.contains?(px, py)
          handle_context_click(px, py)
          # While Find is up the outline column is the results list, not
          # the tree, so a press in that column is a chip or a result --
          # resolving it against `visible_rows` would select a note the
          # user cannot even see. Only the column: a click in the body pane
          # still means "put the caret here" and still leaves Find, which
          # is the same click-into-the-body path every other mode has.
          # #507's saved-view band, which occupies the top of the outline
          # column whenever the tree is what that column is showing. It
          # returns false everywhere it is not, so this arm is the band's
          # own rectangle and nothing else.
          #
          # **Above the `Mode::Tasks` arm on purpose.** That one opens
          # with `hide_reference!` -- a click in the tree column while a
          # reference is shown is a jump away from it -- and a band click
          # is the opposite gesture: it is how a view gets *shown*. Below
          # it, selecting a view would hide the view it had just
          # selected, and the frame would look exactly like a click that
          # did nothing.
        elsif @panes.tree.contains?(px, py) && handle_views_band_click(px, py)
          # Consumed by the band.
        elsif @mode == Mode::Find && @panes.tree.contains?(px, py)
          handle_find_click(px, py)
          # ...and the same for the task list (#180), which replaces that
          # column on identical terms: a press in it is a chip, a tag
          # inside a task, or a task, and resolving it against
          # `visible_rows` would select a note that is not on screen.
        elsif @mode == Mode::Tasks && @panes.tree.contains?(px, py)
          # The outline column is the tree again while a reference is
          # shown (#495), so a press there is a tree click -- and a
          # jump. The reference is hidden, not dropped: "results survive
          # a jump" is what the handle is for (note 81 §3).
          hide_reference!
          handle_tree_click(px, py)
          # #525's guidance box, BEFORE either body-pane arm.
          #
          # It has to come first because both arms below resolve a
          # point into the note's text, and the box sits inside the
          # pane above `#body_text_top`. Left to fall through, a press
          # on it would put the caret on the note's first line --
          # the click landing somewhere other than where it looks.
          #
          # **The header no longer toggles.** It is a plain label since
          # the approved frames made the CONTEXT column's
          # `[ show ]` / `[ hide ]` the only show/hide, so a press on
          # the header is swallowed and does nothing. Swallowed rather
          # than passed on: it is inside the box, and a label that
          # dropped the caret into the note under it would be worse
          # than one that ignores you.
        elsif guidance_header_at?(px, py)
          nil
          # ...and a press in the section's TEXT enters the editor.
          # Same reason the header arm is above both body-pane arms:
          # the box sits inside the pane, above `#body_text_top`, and a
          # press left to fall through would put the caret on the
          # note's first line instead.
        elsif guidance_body_at?(px, py)
          enter_guidance_editor!
        elsif @shown && in_body_pane?(px, py)
          # The main pane is a virtual note (#495): a lens, a chip, a
          # checkbox, a tag, or a row -- never a caret, because there is
          # no buffer under the pointer to put one in.
          handle_virtual_click(px, py)
          # ...and #252's word list, the third occupant of that column,
          # on identical terms: a press in it is a word or it is the
          # blank space that disarms, and resolving it against
          # `visible_rows` would select a note that is not on screen.
        elsif @mode == Mode::Dictionary && @panes.tree.contains?(px, py)
          handle_dictionary_click(px, py)
        elsif in_body_pane?(px, py)
          # Ticket #17's gesture rule, and the one place it is decided:
          # while the body pane is read-only, a click that lands on a
          # `[[link]]` follows it instead of taking the caret. Anything
          # else in the pane -- ordinary text, blank space below the
          # last line, a link that resolves to nothing -- falls through
          # to the click this has always been. `#follow_body_link_at?`
          # (app_body.cr) holds the full reasoning, including why the
          # editor's own clicks are excluded there rather than here:
          # `run_script`'s `click:x:y` arrives at this same method in
          # every mode, so a guard written on this side would let a
          # scripted click reach an outcome a real one cannot.
          #
          # #176 adds the second half of the same rule and deliberately
          # in the same `unless`: a click on a todo.txt `[ ]` ticks the
          # task instead of taking the caret. The two are asked in
          # drawing order rather than in priority order, because there
          # is no priority to settle -- a span carries a link or an
          # action and never both (`StyledSpan#action`), so no pixel can
          # answer yes to both and swapping these two lines would change
          # nothing. Everything else in the pane still falls through to
          # the click this has always been.
          # #338 adds the third arm, and it goes *first* rather than
          # third in the chain below because unlike those two it is not
          # a question about a span: the gutter is a column reserved to
          # the left of every line, no text is drawn in it, and a click
          # landing there can mean nothing else. Asking it last would
          # work today and would stop working the day something else
          # wants the column, which is precisely how the two below came
          # to need the paragraph above.
          if block = body_mark_at(px, py)
            open_line_conflict!(block)
          elsif trigger_body_action_at?(px, py) || follow_body_link_at?(px, py)
            # Answered: a link followed or a box ticked.
          elsif @mode == Mode::Tree && (offset = calendar_offset_at(px, py))
            # #476, the calendar (Paul, Q-K): a click still enters the
            # editor, and now with the caret on the clicked character.
            # The word-select latch as in the arm below, so a double-click
            # there behaves as it always has -- and held on a plain press
            # too, until the pointer moves (`#release_calendar_hold`):
            # the hold is answered against the SOURCE layout, where this
            # pixel is a different character, so an unmoved hold would
            # otherwise select from the caret to there.
            @mode = Mode::EditBody
            @body_editor.move_to(atomic_pos(body_pos_of(offset), nil), extending: false)
            word = select_word_on_double_click!
            @body_word_selected = true
            hold_calendar_press(word ? nil : {px, py})
          elsif @mode == Mode::Tree && read_press!(px, py)
            # #476, Paul's gesture set for a markdown note's reading view:
            # a click puts the caret under it and stays reading (the arm
            # below used to enter the editor here, resolving the pixel
            # against the *source* layout while the rendered one was on
            # screen -- the bug), and a double-click enters the editor
            # with the caret where the reading one is. The first press of
            # a double-click is an ordinary click, which is what arms the
            # token.
            if (caret = read_caret) && double_click?(read_double_click_token(caret))
              enter_edit_from_read!
              # The hold after the second press is answered by
              # `#update_edit_body`, against the source layout; the latch
              # swallows it rather than letting it drag a selection to
              # wherever the pointer sits in the other wrap.
              @body_word_selected = true
            end
          else
            # Safe to switch mode before positioning only because the body
            # pane's origin does not depend on the mode -- see
            # `App#rich_toolbar_reserved?` (app_rich_text.cr) for the bug
            # that established that, which this ordering would otherwise
            # reintroduce.
            @mode = Mode::EditBody
            position_body_cursor(px, py, extending: false)
            # The latch is set from *both* body press sites (#231), not
            # only from the editor's own. This one is the press that
            # enters the editor, and the frames that follow it -- the
            # hold, before the button comes up -- are answered by
            # `#update_edit_body`, which is where the latch is read. A
            # site that positioned a caret without writing it would
            # leave whatever the previous gesture decided in place, so
            # a drag begun from `Tree` would inherit a `true` from a
            # double-click two gestures ago and refuse to select.
            @body_word_selected = select_word_on_double_click!
          end
        else
          # #476: a click on the tree gives it back the keys.
          read_blur!
          handle_tree_click(px, py)
        end
      end

      # #476: the editor, entered from the reading view with its caret
      # and selection -- a double-click, or Enter while the body has the
      # keys. Here, beside `#handle_click`, because a `@mode` write
      # belongs in a file that already makes them.
      private def enter_edit_from_read! : Nil
        return unless read_caret
        @mode = Mode::EditBody
        read_leave_for_editor!
      end

      # Where a *right*-click goes, for every caller: the real mouse (via
      # `#handle_tree_mouse` and `#update_tree`) and `#run_script`'s
      # `"right-click:x:y"`. The mirror of `#handle_click` above, and it
      # exists for the same reason -- until D5 gave the CONTEXT column a
      # right-click gesture of its own there was only one thing a right
      # click could ever mean, and `"right-click:x:y"` called
      # `#open_context_menu_at` directly.
      #
      # Three arms, each of them a pane Clay placed (#211): the CONTEXT
      # column arms (or confirms) an attachment removal, the body pane
      # offers spelling suggestions, and everything else opens the tree's
      # own context menu. The tree menu keeps its own `in_tree_pane`
      # guard at its call site rather than being re-guarded here, so the
      # divider and its two gaps stay exactly as unresponsive to a
      # right-click as they were.
      #
      # The middle arm used to read `px >= @body_pane_x`, which claimed
      # the gutter and the CONTEXT column as well and got away with it
      # because the column is answered above and `#open_spell_menu_at`
      # declines the gutter on its own. Asking the pane is the same
      # answer arrived at once instead of twice.
      def handle_right_click(px : Int32, py : Int32) : Nil
        # The search drawer (#499), first for `#handle_click`'s reason: the
        # strip is below every pane, and a right-click on a scope chip is
        # the one gesture that excludes a note from a search.
        #
        # **This router's `else` is a tree-shaped default, so every new
        # pane inherits "right-click does nothing" until it declares an
        # arm here.** The body pane met that (#115, the arm below); the
        # drawer met it again -- a real mouse on a chip fell through to
        # `#open_context_menu_at`, whose `in_tree_pane` guard declined
        # it, and exclusion had no gesture at all. The next pane to land
        # (`context.filters`, the results body) should read this sentence
        # before its first right-click.
        if in_search_drawer?(px, py)
          handle_search_right_click(px, py)
        elsif @panes.context.contains?(px, py)
          handle_context_right_click(px, py)
        elsif @panes.body.contains?(px, py)
          # The body pane's arm (#115). It was the third case all along
          # and used to fall through to `#open_context_menu_at`, whose
          # own `in_tree_pane` guard then declined it -- so a right-click
          # in the body did nothing, which is still what happens here for
          # a click that is not on a misspelled word.
          open_spell_menu_at(px, py)
        else
          open_context_menu_at(px, py)
        end
      end

      # Mouse click on the tree pane at (`px`, `py`) -- a click in the
      # marker column of a row that has children toggles expand/collapse,
      # any other click on a row selects it. Real mouse handling (in
      # `#update`) and `#run_script`'s `"click:x:y"` steps both call this
      # directly, the same "one path, not a scripted-only back door" rule
      # `build_actions` follows above, just not foldable into that table
      # since it takes coordinates rather than being zero-argument.
      def handle_tree_click(px : Int32, py : Int32) : Nil
        # Below the last drawable row is the footer, not more tree. Rows
        # are virtualised, so without this the arithmetic below happily
        # resolves a y inside the footer to a scrolled-past row that is
        # nowhere on screen -- selecting something the user cannot see by
        # clicking on a status bar.
        # #507's saved-view band sits above the tree's first row, so
        # every row index here is measured from under it.
        # `#handle_click` has already offered the click to the band, so a
        # `py` still inside it at this point is the gap above the
        # divider -- and must not resolve to row zero.
        top = PANEL_Y + views_band_h
        return if py < top || py >= content_h
        row_index = @tree_scroll.offset + (py - top) // ROW_HEIGHT
        rows = @tree.visible_rows
        return unless row = rows[row_index]?
        # Everything left of the title toggles: the indent and both
        # gutter cells, the chevron's and the icon's. Derived from the
        # same expression that *draws* the row rather than from an
        # "~8px/char" estimate of it -- see `#title_pen_x` for what the
        # estimate cost (ticket #126: at depth 0 the live region stopped
        # at 16px while the marker drew out to 24, so clicking the
        # chevron did nothing and clicking the padding at 2 toggled), and
        # for why the icon cell is deliberately live too (#132/#134).
        #
        # **This is also #208's fix, and it supersedes it.** That ticket
        # found the same bug from the other side and answered it with
        # `TreeHit.marker_column_width`, an estimate widened to include
        # `TEXT_X` -- 26px at depth 0, "two pixels short of the label"
        # against a title that then started at 28. With the icon gutter
        # the title starts at 45, so that number now stops halfway
        # through the icon cell: right about the old layout, wrong about
        # this one, and wrong silently. `#title_pen_x` cannot drift that
        # way because it is the expression the draw pass uses. See
        # `tree_hit.cr`, which still holds #208's arithmetic and its
        # spec and is no longer what this line asks.
        if row.has_children && px < title_pen_x(row, @settings.font_size)
          @tree.toggle_expand(row.item.id)
          # A second click on the expand marker is a second *toggle*, not
          # a rename -- so it must not leave a token behind that the next
          # click on the row's text could pair with. Cleared rather than
          # left alone: expand, collapse, then click the label should
          # select, not rename.
          @last_click_token = nil
        else
          @tree.select_index(row_index)
          # Double-click to rename, with the title selected. Decided here
          # rather than in `#handle_tree_mouse` so that it sits on the
          # one path a click actually resolves to a row through -- the
          # real mouse and `#run_script`'s `"click:x:y"` both arrive
          # here, which is what lets a render scenario click twice and
          # get a rename (see `#double_click?`).
          @actions["rename"].call if double_click?("row:#{row.item.id}")
        end
      end

      # Does this click on `token` complete a double-click?
      #
      # One helper for both places that need the gesture -- the tree
      # (double-click to rename) and the file browser (double-click to
      # enter a directory) -- because "was this the second click on the
      # same thing, soon enough" is one question, and two copies of it
      # would be two things to keep in step.
      #
      # `token` is the identity of what was clicked, not a position:
      # `"row:17"`, `"browse:3"`. That is what makes this correct without
      # a pixel threshold (see `DOUBLE_CLICK_SECONDS`) and what keeps the
      # two callers from colliding -- a click in the browser cannot arm a
      # rename in the tree behind it.
      #
      # Clearing the token on a hit is what stops a triple click being
      # two double-clicks: the third click starts a fresh pair rather
      # than firing again against the second.
      #
      # `Time.instant` (Crystal's monotonic clock -- `Time.monotonic` is
      # the deprecated spelling), not `Raylib.get_time`: this has to give the
      # same answer under `#run_script`, which replays steps before the
      # first frame exists and therefore before raylib's clock has
      # meaningfully started. Two scripted clicks land microseconds
      # apart, so `"click:x:y"` twice in a row *is* a double-click, which
      # is exactly why the render scenarios need no special primitive.
      private def double_click?(token : String) : Bool
        now = Time.instant
        hit = @last_click_token == token && (now - @last_click_at) <= DOUBLE_CLICK_SECONDS
        @last_click_token = hit ? nil : token
        @last_click_at = now
        hit
      end

      # The id of whichever tree row sits under (`px`, `py`), or nil off
      # the row band entirely -- the mouse-down half of drag-to-reparent;
      # `handle_tree_click` above is the analogous "and then do something
      # with it" for a plain click, kept separate because a press doesn't
      # yet know if it's going to become a click or a drag.
      private def tree_item_at(px : Int32, py : Int32) : Int64?
        # Same footer guard, same reason as `#handle_tree_click` -- this
        # is the press half of the gesture that one is the click half of.
        top = PANEL_Y + views_band_h
        return nil if py < top || py >= content_h
        row_index = @tree_scroll.offset + (py - top) // ROW_HEIGHT
        @tree.visible_rows[row_index]?.try(&.item.id)
      end

      # Which gap in `@tree.visible_rows` (0..size) the pointer at `py` is
      # over -- rounded to whichever side of the row under it the pointer
      # is closer to, since a drop target is a gap *between* rows, not a
      # row itself the way a click's hit-test is.
      private def insertion_index_for(py : Int32) : Int32
        # The band's rows are not drop targets: a drag into it is a drag
        # to the top of the tree, which is the gap under it.
        top = PANEL_Y + views_band_h
        return 0 if py < top
        local = py - top
        row = local // ROW_HEIGHT
        extra = (local % ROW_HEIGHT) >= ROW_HEIGHT // 2 ? 1 : 0
        (@tree_scroll.offset + row + extra).clamp(0, @tree.visible_rows.size)
      end

      # The indent depth the pointer's horizontal position is asking for --
      # `TreeView#drop_target` clamps this into whatever's structurally
      # possible at the target gap, so over-asking (dragging far to the
      # right) is safe to just floor-divide without its own clamp here.
      private def desired_depth_for(px : Int32) : Int32
        {(px - TEXT_X) // DEPTH_INDENT_PX, 0}.max
      end

      # Applies a completed drag: `target` is `nil` only if `dragging_id`
      # somehow stopped being visible mid-drag (shouldn't happen). Reuses
      # `EditController#move_selected_to` rather than a drag-specific
      # method -- the dragged item is always `@tree`'s current selection
      # (set the moment the drag became real, in `#handle_tree_mouse`), so
      # this is exactly the keyboard indent/outdent's own reparent path.
      # `CycleError` is `drop_target`'s job to have already prevented by
      # excluding the dragged item's own subtree from candidacy, so this
      # rescue is a backstop against a rejected drop, not the expected
      # path -- same "caller shows a rejected-drop, not a crash" contract
      # `move_selected_to`'s own comment documents.
      private def commit_drag(target : RaylibWidgets::TreeView::DropTarget(Note)?) : Nil
        return unless target
        key = @notes.sort_key_between(target.prev_sibling.try(&.sort_key), target.next_sibling.try(&.sort_key))
        begin
          @ctl.move_selected_to(target.parent_id, key)
          @tail_autosaver.edited
        rescue Notes::CycleError
        end
      end

      # Mouse-down/drag/up over the tree pane, all in one place since the
      # three phases share state no single frame's input has on its own:
      # press records a candidate row and where the pointer started;
      # continued movement either stays a candidate or, past
      # `DRAG_THRESHOLD_PX`, becomes a real drag (`@drag_item_id` set,
      # selection follows it, `@drag_target` recomputed every frame for
      # `app_draw.cr`'s insertion-line visual); release commits a real
      # drag or, for a press that never moved, falls back to
      # `handle_tree_click` -- an ordinary click and a zero-distance drag
      # are the same gesture until release decides which one happened.
      # Abandons an in-progress drag, leaving the tree exactly as it was.
      # A plain state reset, and deliberately not a "move it back" --
      # nothing has been moved yet, which is the whole reason a drag can
      # be cancelled at no cost.
      private def cancel_drag : Nil
        @press_item_id = nil
        @drag_item_id = nil
        @drag_target = nil
      end

      private def handle_tree_mouse : Nil
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # The pane, not its x-band (#211). Below the footer's top edge is
        # the footer, and every one of the three gestures this guard
        # gates -- the context menu, the press half of a drag, the wheel
        # -- already had to decline a y down there on its own account
        # (`#tree_item_at` and `#handle_tree_click` both open with the
        # same `py >= footer_y` return).
        in_tree_pane = @panes.tree.contains?(mx, my)

        # Right-click opens the row's context menu
        # (`burl_ui/app_context_menu.cr`) and consumes the frame -- it
        # deliberately shares nothing with the press/drag/release state
        # machine below, which is entirely about the left button: a
        # right-click is decided the instant it lands, with no threshold
        # to wait out and no release to interpret. Returning here rather
        # than falling through keeps that separation honest, at the cost
        # of one frame's wheel scroll on the frame the menu opens.
        if Raylib::MouseButton::Right.pressed? && in_tree_pane
          handle_right_click(mx, my)
          return
        end

        if Raylib::MouseButton::Left.pressed? && in_tree_pane
          # #476: pressing on the tree takes the keys back from the body.
          read_blur!
          @press_item_id = tree_item_at(mx, my)
          # #507: a press in the saved-view band resolves to no tree row,
          # and the release arm below only calls `#handle_click` when the
          # press found one -- so without this the band would be inert to
          # a real mouse while working perfectly under `BURL_UI_SCRIPT`,
          # which dispatches into `#handle_click` directly. That is the
          # exact blindness `CLAUDE.md` warns the scripted harness has.
          @press_in_views_band = !views_band_hit(mx, my).nil?
          @press_x = mx
          @press_y = my
        elsif Raylib::MouseButton::Left.down? && (pressed_id = @press_item_id)
          if @drag_item_id.nil? && ((mx - @press_x).abs > DRAG_THRESHOLD_PX || (my - @press_y).abs > DRAG_THRESHOLD_PX)
            @drag_item_id = pressed_id
            @tree.select_item(pressed_id)
          end
          if dragging_id = @drag_item_id
            @drag_target = @tree.drop_target(dragging_id, insertion_index_for(my), desired_depth_for(mx))
          end
        elsif Raylib::MouseButton::Left.released?
          if @drag_item_id
            commit_drag(@drag_target)
          elsif @press_item_id || @press_in_views_band
            handle_click(@press_x, @press_y)
          end
          @press_item_id = nil
          @press_in_views_band = false
          @drag_item_id = nil
          @drag_target = nil
        end

        # #374's calendar takes its refusal beside the matrix's and for
        # the identical reason: in that view the body pane is a month
        # grid over an agenda, so a notch means "page" in one band and
        # "scroll" in the other, and `PressRoute.wheel_scrolls_body?`
        # has one answer for the whole pane. `#handle_calendar_wheel`
        # returns false whenever the calendar is not what is on screen,
        # so the two arms are mutually exclusive by construction --
        # `notes.view` cannot be both values at once.
        wheel = Raylib.get_mouse_wheel_move
        @tree_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && in_tree_pane
      end

      # One frame's worth of input handling plus the layout recompute
      # every other method here depends on. Call once per frame, before
      # `#draw`.
      # This ran behind an `idle` gate between #324 and #326, skipping
      # layout and input dispatch on frames `Composite` had decided not
      # to redraw. It does not any more, and the reason is worth keeping
      # because it is an argument about ordering rather than about cost.
      #
      # To gate this method the verdict had to be computed *before* it,
      # which meant anything this method itself made true was decided
      # against before it existed. The autosave's announce-then-write is
      # the case that proves it: `@saving` goes up in
      # `#write_to_database!` precisely so a frame showing it is
      # presented before the blocking write, and a verdict taken one
      # line earlier skipped exactly that frame. `footer-writing`
      # photographs frame 2 of that dance and caught it.
      #
      # It was also the cheapest of the three gates by a wide margin --
      # 0.1-0.2 points of one core, against the ~3.4 that compositing
      # and `Pacer` buy together. Paying an ordering constraint that
      # subtle for the smallest of three wins was the wrong trade, and
      # `ui.cr` now decides after this returns.
      def update : Nil
        @frame += 1
        @elapsed += frame_seconds
        # A shown reference owns the keyboard (ADR-0041 §2). An overlay
        # opened over it -- Settings, the view menu, the File menu --
        # leaves back to `Tree` by its own exit, and this puts the
        # keyboard back where the pane is, so the two cannot drift for
        # more than a frame.
        @mode = Mode::Tasks if @mode == Mode::Tree && @shown

        # Before any dispatch, so every `#key_repeated?` in this frame
        # gets the same answer regardless of which mode reads it first.
        tick_key_repeat!
        # A drop is the year's quietest input: GLFW hands the window a
        # list of paths between frames and nothing else in this app ever
        # asks. Polled here, ahead of everything mode-specific, so a
        # drop is answered in the frame it arrived in -- and ahead of the
        # mouse handling so the frame that releases a drag cannot also
        # swallow the files that drag released. See
        # `#handle_dropped_files!` for what it does and what it
        # deliberately does not (#269: one file, no queue).
        handle_dropped_files!
        drive_splitters!
        # Recomputed every frame, first, so both this frame's input
        # handling and `#draw` use the same numbers -- see
        # `#recompute_layout!`.
        recompute_layout!
        update_after_layout
        # An archived note is read-only (#538), and this is the one place
        # that is enforced for the body.
        #
        # **An invariant re-asserted every frame, not a guard on a door**,
        # on the `@mode = Mode::Tasks if ... && @shown` line at the top of
        # this method -- same shape, same reason. There are seven places
        # that set `Mode::EditBody`: the `edit-body` action, a click in
        # the body pane, and five that jump to a note and open it at a
        # line (a task, a `burl:` link, a search result, a conflict, an
        # attachment). Guarding seven doors means a new door inherits
        # nothing; asserting the invariant once means every door, present
        # and future, is covered by construction.
        #
        # **At the END of `update` rather than the top, and that is not a
        # detail.** A click is handled inside `#update_after_layout`, so
        # a check at the top would let the mode the click just set
        # survive until the *next* frame -- and `#draw` runs in between,
        # painting one frame of a caret in a note that cannot be edited.
        # Here, the door and its correction are the same frame.
        #
        # Deliberately the ONLY mechanism for this arm: `begin_rename!`
        # and `EditController#perform_move` refuse at their own
        # chokepoints, and neither overlaps this one. Two layers refusing
        # the same thing would make both unwitnessable -- delete either
        # and every frame looks identical, which is a guard no scenario
        # can hold.
        @mode = Mode::Tree if @mode == Mode::EditBody && archived_selection?
        # ...and #538's armed archive is retired the moment the
        # selection leaves the row it is about. `#refresh_attachments`'s
        # rule -- *"an arm is about one row ... any change to either fact
        # retires it"* -- applied to the tree instead of the CONTEXT
        # column.
        #
        # **Here and not beside that method**, which is where it was
        # first written and was wrong: `#refresh_attachments` is called
        # from `#refresh_from_database!`, which runs when the file
        # changes underneath the app and not on an ordinary frame. An
        # arm retired only by an external write is an arm that survives
        # every arrow key, which is the entire population of ways a
        # person leaves a row.
        #
        # A stale arm cannot archive the wrong note -- `#archive_selected!`
        # re-reads the selection and re-arms rather than acting -- so
        # this is about the *drawing*: a red `Archive "Foo"?` sitting on
        # a row nothing has selected is a question nobody asked and no
        # key answers.
        #
        # Keyed on the tree's selection rather than `@body_note_id`,
        # because the selection is what `#archive_selected!` reads and
        # the two can differ (clicking a search result moves the body
        # without moving the tree).
        if armed = @armed_archive
          disarm_archive! if @tree.selected_row.try(&.item.id) != armed
        end
      end

      # Whether the tree's selected note is archived (#538).
      #
      # The Archive section itself answers `false` -- it is a container a
      # person made room in, so it stays renameable and movable, and
      # `Burl::Archive.section?` is the other question. `Note#archived?`
      # is the predicate and the column behind it is the source of truth,
      # not ancestry: where a note sits is an organisational fact a person
      # may change, and whether it is archived decides what may be written
      # to it.
      private def archived_selection? : Bool
        return false unless row = @tree.selected_row
        row.item.archived?
      end

      # The pane row, laid out by Clay, and the five ivars that are now
      # reads of what it placed (#211, ADR-0028).
      #
      # The one place either of the two former copies survives. Both of
      # them wrote the same five formulas -- `@panel_w`, `@body_pane_x`,
      # `@context_pane_x`, `@context_pane_width`, `@body_pane_width` --
      # and differed only in where the divider was: `#initialize` passed
      # `INITIAL_TREE_PANE_WIDTH`, `#recompute_layout!` passes
      # `@splitter.position`. That difference is this method's only
      # argument, which is what it always should have been.
      #
      # `@panel_w` stays arithmetic rather than becoming a fifth
      # rectangle: it is the tree pane inset by `PANEL_X` either side and
      # is drawn, not hit-tested, so nothing can drift out of step with
      # it the way the pane boundaries could.
      private def apply_pane_row!(tree_pane_width : Int32) : Nil
        @panes = Layout.pane_row(
          window_w: @window_w,
          content_h: content_h,
          tree_pane_width: tree_pane_width,
          divider_gap: DIVIDER_GAP,
          context_pane_w: effective_context_pane_w,
        )
        @tree_pane_width = @panes.tree.w
        @panel_w = @tree_pane_width - 2 * PANEL_X
        @body_pane_x = @panes.body.x
        @body_pane_width = @panes.body.w
        @context_pane_x = @panes.context.x
        @context_pane_width = @panes.context.w
      end

      # Every layout number the rest of this class reads, recomputed
      # from the window and the divider.
      #
      # Its own method, and called from `#run_script` as well as from
      # `#update`, because a script step *is* a frame's input as far as
      # everything downstream is concerned -- and a hit test resolved
      # against numbers no frame ever had is a scripted gesture that
      # cannot reach what a real one reaches. That was live, not
      # theoretical: `@visible_rows` and `@body_wrap` sat at
      # their declaration defaults (0 and 48 columns) until the first `#update`,
      # so a scripted `click:x:y` into the body pane resolved against a
      # one-row-tall pane wrapped at 48 columns while the frame it was
      # photographing drew nineteen rows wrapped at twenty-seven.
      # Clicking a `[[link]]` (ticket #17) is the first gesture precise
      # enough for that to matter, and the caret every earlier body
      # click placed was landing on the wrong character for the same
      # reason -- silently, because nothing asserted which character.
      # `@body_pane_width`'s own "given a real value here" note in
      # `#initialize` is the same bug, patched one ivar at a time; this
      # is the general form of that patch.
      #
      # Deliberately *not* including `@splitter.update`, which reads the
      # live mouse: this is the layout that follows from the divider's
      # position, not the input that moves it.
      private def recompute_layout! : Nil
        @window_w = Raylib.get_screen_width
        @window_h = Raylib.get_screen_height
        # #331's sample, taken off the reads the layout is already
        # doing rather than a second pair of its own: this is the one
        # place in burl that asks how big it is, so it is the one place
        # that can answer "how big was it last, not counting maximised".
        #
        # The floor test is **not** the clamp `Settings#set_window_size!`
        # applies, and conflating the two would be wrong. A reported
        # size below `set_window_min_size`'s 500x300 is not a small
        # window that wants rounding up; it is the window manager
        # reporting something that is not a size at all -- an iconified
        # frame, or a ConfigureNotify caught mid-transition. Clamping
        # such a sample *up* to the floor would record a size the person
        # never had and quietly replace the one they did. Dropping it
        # keeps the last real sample, which is the right answer for
        # every reading of the anomaly.
        unless Raylib.window_maximized?
          if @window_w >= Settings::MIN_WINDOW_WIDTH && @window_h >= Settings::MIN_WINDOW_HEIGHT
            @restored_window_size = {@window_w, @window_h}
          end
        end
        # Before `content_h` is read below, which is the first thing the
        # shader-trust strip's reserved 28 pixels come out of. The strip
        # is the one piece of chrome whose height can change because
        # *another process* wrote to the file (ticket #129), so it is
        # settled here, once, rather than asked live — a frame that
        # hit-tested against one height and drew at another would put a
        # tree row underneath it. See `#settle_shader_offer!`.
        settle_shader_offer!
        # `content_h`, not `@window_h`: the footer owns the bottom
        # `FOOTER_H` pixels now, and a row count computed against the
        # whole window would draw its last row underneath it -- which the
        # render harness's "no ink outside the declared regions" rule
        # catches, but only after it has already looked wrong.
        # #507: the saved-view band comes out of the tree's rows before
        # they are counted, so a view kept or expanded reflows the outline
        # rather than drawing over its last row. Zero-height when the file
        # has no views, which is every file until somebody saves one.
        @visible_rows = {(content_h - PANEL_Y - views_band_h) // ROW_HEIGHT, 1}.max
        @panel_h = ROW_HEIGHT * @visible_rows
        apply_pane_row!(@splitter.position)
        # A real line-wrap layout pass at last (ticket #209), and the
        # end of HANDOFF.md's last-remaining flat guess.
        #
        # What stood here divided the pane width by the average glyph
        # width of a representative sample and handed the quotient to
        # `TextEditor#wrapped_lines` as a **column count**. Its own
        # comment was honest that no single column count is exactly
        # right for a proportional font, and understated what that
        # costs, twice over:
        #
        #   - A row of wide glyphs reached the column count while its
        #     pixels were still well short of the pane's right edge, so
        #     the body sat inside a gutter nobody chose and that the
        #     *reading* view -- which has measured its own wrap since
        #     #33 (`app_structured_view.cr#wrap_rows`) -- never had. The
        #     report that opened this ticket is exactly that asymmetry:
        #     "the edit view's right margin is much greater than the nav
        #     margin".
        #   - The column count was a step function of `@body_pane_width`,
        #     so dragging the splitter one pixel either changed nothing
        #     or re-wrapped every paragraph in the note at once. That is
        #     the other half of the same report, "which makes the text
        #     reflow aggressively".
        #
        # So the budget handed down is the pane's width in pixels, and
        # `#body_measure_with` measures a candidate segment against it.
        # The
        # full `@body_pane_width` and not some inset of it, because the
        # body's text starts at `@body_pane_x` exactly: the air either
        # side of this pane is `DIVIDER_GAP`, subtracted above, and the
        # margins are equal precisely when the wrap may use everything
        # between them. It is also, by construction, the same budget
        # `#wrapped_spans` gives the reading view, which is what makes
        # Escape out of an edit stop moving the line breaks.
        #
        # `Settings#wrap_at` is unchanged and still short-circuits: a
        # fixed column count is a column count, because the whole point
        # of asking for 80 columns is that it does *not* follow the
        # window. That path now short-circuits the *measurement* rather
        # than an estimate, which is the same sentence with the middle
        # term removed.
        @body_wrap = if columns = @settings.wrap_columns
                       RaylibWidgets::TextEditor::WrapWidth.columns(columns)
                     else
                       # The tokens are fetched *here*, once, and closed
                       # over -- see `#body_measure_with` for why that is
                       # not an optimisation but the difference between
                       # affordable and not.
                       tokens = @body_format == "richtext" ? NO_LINE_TOKENS : body_line_tokens(body_layout)
                       # `#body_text_width`, not `@body_pane_width`: a
                       # note with an unresolved write conflict reserves
                       # a gutter (#338), and a wrap computed against the
                       # full pane would run the last column of every
                       # line past the right margin `body_right_margin`
                       # asserts. Zero-width gutter for every other note,
                       # so this is the same number it always was.
                       RaylibWidgets::TextEditor::WrapWidth.pixels(
                         body_text_width, body_wrap_key(tokens), body_measure_with(tokens))
                     end
      end

      # How wide a candidate segment will be **as drawn**, which is the
      # only definition of width under which the wrap and the caret
      # cannot disagree.
      #
      # It goes through `#prefix_width`, the one place in this app that
      # converts a column to an x: the caret, the selection band, every
      # coloured run's origin, the misspelling squiggles and the click
      # hit-test all come through it, so they agree about where a column
      # is by construction. Wrapping through anything else would be a
      # second opinion about that, which is the exact bug this pane's
      # comments record being found by hand.
      #
      # The bold ranges are why a `WrappedLine` is the argument rather
      # than a `String`: while a markdown note is being *edited*, a
      # heading's source is drawn in the bold atlas (`TOKEN_BOLD`), so
      # the same eight characters are two different widths depending on
      # which logical row they sit on.
      #
      # ## Why `tokens` is a parameter and not `#segment_face_ranges`
      #
      # `#segment_face_ranges` is the same three lines and asks
      # `#body_line_tokens` for the array itself. That is right for a
      # click -- one call, and the memo is already warm -- and wrong
      # here by two orders of magnitude, because `BodyMemo` validates by
      # comparing *every* line object in the buffer and this function is
      # called several times per line per wrap. On a 60 KB note that is
      # a few thousand O(lines) validations to avoid a re-tokenise that
      # would have been one.
      #
      # So the caller fetches the array once and this closes over it,
      # and `#body_wrap_key` carries the array's identity so that a
      # re-tokenise invalidates the wrap cache. Identity and not
      # contents: `BodyMemo` returns the very same array while the
      # buffer is unchanged, and hands back a new one when it is not.
      # **Richtext takes its own arm since #95, and that is a premise
      # expiring rather than a special case being added.**
      #
      # A richtext body is wrapped with `NO_LINE_TOKENS` -- it has no
      # syntax tokens, correctly -- and until #95 that also meant it had
      # no non-regular faces, so measuring every segment on the regular
      # atlas was exact rather than merely close. Now that the B and I
      # buttons draw real faces, a styled run is wider than this would
      # measure it, and a segment measured narrow wraps *late*: the last
      # column runs past the right margin `body_right_margin` asserts.
      #
      # The arms differ in where the faces come from and in nothing
      # else. `#prefix_width` and the agreement it holds together --
      # caret, selection band, run origin, hit test -- are shared.
      private def body_measure_with(tokens : Array(Array(RaylibWidgets::SyntaxHighlighter::Token))) : RaylibWidgets::TextEditor::WrapWidth::Measure
        if @body_format == "richtext"
          # Both of this arm's inputs are fetched once and closed over,
          # for the reason the section above gives about the tokens and
          # against the same two costs: `#rich_display_spans` is a
          # `BodyMemo` that validates by comparing *every* line object
          # in the buffer, and a per-`wl` offset would walk the rows
          # above it. Hoisted, a wrap is linear in the note; left in the
          # closure it is quadratic with an O(lines) check inside each
          # step -- the identical trap, one arm away from where it is
          # explained.
          spans = rich_display_spans
          starts = rich_line_starts(body_layout)
          return ->(wl : RaylibWidgets::TextEditor::WrappedLine) do
            base = (starts[wl.logical_row]? || 0) + wl.start_col
            prefix_width(wl.text, rich_face_ranges_at(spans, base, wl.text.size), wl.text.size)
          end
        end
        ->(wl : RaylibWidgets::TextEditor::WrappedLine) do
          line_tokens = tokens[wl.logical_row]? || NO_TOKENS
          prefix_width(wl.text, face_ranges(token_runs(wl, line_tokens)), wl.text.size)
        end
      end

      # Everything `#body_measure_with`'s closure reads that is not the
      # segment it is handed, as one integer -- see `WrapWidth#key`, which exists
      # because a `Proc` cannot be compared and the wrap cache has to
      # know when the same pane width means a different answer.
      #
      # Each term is here because the measurement genuinely moves with
      # it, and the list is the checkable half of that claim:
      #
      #   - `font_size` scales every glyph.
      #   - the two font atlases: `ui.cr` assigns the real faces after
      #     the GL context exists, so the very first frames measure
      #     against raylib's default bitmap font and every later one
      #     does not. `MeasureCache` guards itself with the same three
      #     fields, for the same reason and against the same trap --
      #     raylib recycles GL texture names, so the id alone is not an
      #     identity.
      #   - the token array's identity: the tokens decide which runs are
      #     drawn bold, `BodyMemo` hands back the same array for as long
      #     as they have not changed, and a fresh one the moment they
      #     have. That covers the note's `extension` and every other
      #     input to tokenising without naming any of them, which is the
      #     point of using the array rather than its inputs.
      #   - the format: `#recompute_layout!` branches on it before the
      #     tokens are asked for at all, so it is an input to the
      #     measurement that the token array cannot speak for.
      #   - **the rich spans' identity (ticket #95).** Until #95 the
      #     bullet above read "a richtext body has no token bold", and
      #     the token array's identity therefore covered every input to
      #     every measurement. That stopped being true when the B and I
      #     buttons started drawing faces: a richtext body is wrapped
      #     with `NO_LINE_TOKENS`, whose identity never changes, so
      #     styling a run would otherwise move its width with **nothing
      #     in this key moving at all** -- a stale wrap that looks like
      #     a wrapping bug rather than a cache bug. `#rich_display_spans`
      #     is memoised on the editor and `@rich_spans`, so its array is
      #     the same object until the spans change, exactly as
      #     `BodyMemo`'s is for tokens.
      #
      # What is deliberately *absent* is the buffer. `TextEditor`
      # validates its wrap cache against its own line objects, which is
      # a stronger test than anything this could carry and is already
      # paid for.
      private def body_wrap_key(tokens : Array(Array(RaylibWidgets::SyntaxHighlighter::Token))) : Int32
        {@settings.font_size,
         @font.texture.id, @font.base_size, @font.glyph_count,
         @bold_font.texture.id, @bold_font.base_size, @bold_font.glyph_count,
         @oblique_font.texture.id, @oblique_font.base_size, @oblique_font.glyph_count,
         @bold_oblique_font.texture.id, @bold_oblique_font.base_size,
         @bold_oblique_font.glyph_count,
         @body_format, tokens.object_id, rich_wrap_identity}.hash.to_i32!
      end

      # The rich spans' identity for the key above, and zero for every
      # format that has none -- so a markdown or plain note's key is
      # unchanged in value as well as in meaning, and its goldens cannot
      # move for this.
      private def rich_wrap_identity : UInt64
        return 0_u64 if @body_format != "richtext"
        rich_display_spans.object_id
      end

      # The rest of one frame: the selection/body sync, the CONTEXT
      # column's three queries, the mode's own input handling, and the
      # two autosave clocks. Split from `#update` only so the layout
      # above it could become callable on its own (see
      # `#recompute_layout!`); nothing here is called from anywhere
      # else, and the pair is still exactly what "one frame" means.
      # Everything one frame asks the `.burl`, in the order it has to ask
      # it, behind one `rescue` (#311).
      #
      # ## The eight lines
      #
      # The footer's file details are refreshed here with the rest of the
      # per-frame numbers rather than cached and invalidated. Both are
      # cheap enough to simply ask for -- a `stat`, and a `COUNT(*)`
      # through crystal-db's prepared-statement cache -- and a cache would
      # need invalidating from every one of the dozen places that can add
      # or delete a note, which is precisely the "the one call site nobody
      # remembered" shape of bug this codebase keeps finding by hand. If a
      # database ever gets big enough for the count to matter,
      # `Notes#count` is the one place to fix it.
      #
      # The size itself is `#refresh_db_file_size`, which `#reset_to!`
      # calls too -- a database swap changes the answer and cannot wait
      # for this line to come round again.
      #
      # Deliberately on the far side of the layout split (ticket #11
      # landed these here; ticket #17 made the split above them). They are
      # per-*frame* data, not layout, and `#recompute_layout!` runs once
      # per scripted step as well as once per frame -- putting a
      # `COUNT(*)` there would newly run one per script step, a change
      # neither ticket asked for. `#reset_to!`'s own direct call is what
      # keeps `db_on_disk?` honest between frames.
      #
      # ## Why they are a method, and why it rescues
      #
      # They were eight statements inline in `#update_after_layout` until
      # #311, and the ticket is what makes the grouping worth a name: they
      # are not merely "the start of the frame", they are **every database
      # read a frame makes before it dispatches input**, and that is a
      # property with a consequence. ADR-0011's save leaves the `.burl`
      # briefly unreadable to anyone holding no lock, this app holds none
      # and reads eight times a frame, and any one of those raising
      # `SQLite3::Exception` used to reach `main` and take the window.
      #
      # #311 named `#detect_external_change!` as the fault site and it is
      # the *likeliest* one -- a note switch makes it read every row --
      # but a rescue there alone is provably not enough, which was
      # measured rather than reasoned about. With that method guarded and
      # nothing else, a running burl still died with the identical
      # `database disk image is malformed`, from `@notes.count` two lines
      # above it: the first read of the frame, run unconditionally, every
      # frame, on a file that was briefly not a database. Guarding the
      # method the ticket named and stopping there would have moved the
      # crash rather than fixed it.
      #
      # So the unit is the block, and the answer for all eight is the same
      # one `#detect_external_change!` argues at length: consume nothing,
      # keep last frame's numbers, come back in 16 ms. Every value these
      # lines write is a fresh per-frame snapshot that the next frame
      # recomputes from scratch, so a skipped frame costs a note count one
      # frame stale and nothing else. The one line here that *writes* is
      # `#sync_body_to_selection!`'s flush, and it is safe to lose the same
      # way: `#flush_body!` calls `@body_autosaver.saved` only after the
      # write returns, so a flush that raises leaves the buffer dirty and
      # the next tick writes it again.
      #
      # `SQLite3::Exception` and never a bare `rescue`, for the reason
      # `Burl::Cli.run` gives about its own: a nil dereference in here is a
      # bug in burl and has to stay loud.
      private def refresh_from_database! : Nil
        refresh_db_file_size
        @note_count = @notes.count
        # ...and how many conflicts a past drain left queued (#230),
        # beside the two above rather than on an invalidation scheme of
        # its own, for the identical reason and with the identical cost:
        # one `COUNT(*)` over a table that is empty in almost every
        # session. See `#refresh_queued_conflicts` for why the alternative
        # is worse here than it is for the note count.
        refresh_queued_conflicts
        refresh_guidance_marks!
        # ADR-0015: and has anyone *else* written to this `.burl` since
        # the last frame? Beside the two above rather than on a timer of
        # its own, for the same reason and with the same justification --
        # `PRAGMA data_version` is two header reads, and asking every
        # frame is what makes "the assistant added a note" land within
        # one frame instead of whenever the user next happens to click
        # something.
        #
        # Before `#sync_body_to_selection!`, not after: the reload can
        # replace the tree's items and re-reveal the selection, and the
        # sync below reads `@tree.selected_row`. This order means one
        # frame sees one consistent tree.
        #
        # It has a rescue of its own as well as this one, and that is not
        # redundant: the version it must not consume on failure is state
        # that outlives the frame, so the method has to be safe on its own
        # terms rather than by grace of its caller.
        detect_external_change!

        # Once per frame, before any input is dispatched: whatever the
        # tree has selected is what the body pane shows, and the note
        # being navigated away from is saved on the way out. Every
        # selection-changing action gets that for free by running after
        # this line -- see `#sync_body_to_selection!`.
        sync_body_to_selection!
        # ...and the CONTEXT column follows the very same
        # `@body_note_id` the body pane does, so this is deliberately
        # *after* the sync rather than up with the footer's per-frame
        # queries: a backlink list computed before it would describe the
        # note being navigated away from while the body beside it
        # already showed the new one. Both now lag a selection change by
        # exactly the same nothing.
        refresh_backlinks
        # Same position, same reason, same `@body_note_id`: the CONTEXT
        # column's two other lists.
        refresh_links_out
        refresh_attachments
        # #327: the column's height is a function of the three lists
        # immediately above, so its scrollbar is re-clamped here and not
        # a line earlier -- a `total` computed before them would describe
        # the note being navigated away from, which is the same argument
        # `#refresh_backlinks` makes about its own position.
        #
        # Inside the `rescue` below with them, deliberately: a torn read
        # leaves the three lists holding last frame's rows, and clamping
        # against those is exactly right for a frame that is going to
        # draw them.
        update_context_scroll!
        # The thumb's own press, read here in the update pass so the
        # offset is one fact for the whole frame -- `#draw_context_pane`
        # then only draws it.
        update_context_scroll_drag
      rescue SQLite3::Exception
        # Somebody else is mid-save. `#detect_external_change!` swallows
        # its own, so reaching here means one of the other seven lines --
        # and `#note_torn_read!` is what keeps a frame in which both went
        # wrong from counting twice.
        note_torn_read!
      end

      private def update_after_layout : Nil
        # Everything this frame asks the database, in one place and under
        # one rescue (#311). Its own comment carries the ordering, which
        # is load-bearing, and the argument for the rescue.
        refresh_from_database!

        # The shader-trust offer (ticket #124) gets the frame's press
        # before any mode does, and swallows the mode dispatch when it
        # takes one.
        #
        # Swallowing is needed rather than tidy. The offer reserves a
        # strip out of `#content_h` above the footer, and two of this
        # app's hit tests are bounded in x only -- `#handle_tree_mouse`
        # ("is the pointer left of the divider") and `#update_tree`'s
        # CONTEXT column branch ("is it right of the column's edge") --
        # so a press on either of the strip's buttons would otherwise
        # *also* be a press in a pane, and clicking "Not now" would move
        # the tree selection out from under the prompt that is asking
        # the question. The pane-side guards that do have a vertical
        # bound were spelling it `#footer_y` where they meant
        # `#content_h`; those are corrected in the same change, which
        # covers hover and drag, and this covers the press.
        #
        # Deliberately not an early `return`: the two autosave clocks at
        # the bottom of this method run on every frame regardless of what
        # the pointer did, and a frame that skipped them would push a due
        # save out for as long as the offer stayed up. It is nested
        # inside the `idle` guard rather than outside it (#324) because
        # an idle frame is by definition one in which nothing was
        # pressed, so there is no press for the offer to take.
        # #525's strip takes a press before the shader offer, because it
        # sits above it. Two reserved strips cannot overlap, so the
        # order here is about which is ASKED first rather than about
        # occlusion -- and each returns false for a press outside
        # itself, so the chain is an ordering and not a priority.
        unless update_guidance_offer || update_shader_offer
          case @mode
          in Mode::Rename
            update_rename
          in Mode::EditBody
            # The wikilink dropdown (ticket #41) is a *sub-state* of this
            # mode rather than a mode of its own, and this is the one place
            # that decides which of the two owns a frame's input.
            # `#update_link_picker` handles the four keys the list owns and
            # then calls `#update_edit_body` itself, so typing never stops
            # reaching the buffer -- the caret has not gone anywhere, which
            # is exactly why the picker is not a mode. See
            # `app_link_picker.cr`.
            link_picker_open? ? update_link_picker : update_edit_body
          in Mode::Settings
            update_open_kit_panel
          in Mode::ThemeEditor
            update_open_kit_panel
          in Mode::ContextMenu
            update_open_kit_panel
          in Mode::ViewMenu
            update_open_kit_panel
          in Mode::SectionMenu
            update_open_kit_panel
          in Mode::IconPicker
            update_open_kit_panel
          in Mode::SpellMenu
            update_open_kit_panel
          in Mode::FileMenu
            update_open_kit_panel
          in Mode::FileBrowser
            update_open_kit_panel
          in Mode::Find
            update_find
          in Mode::Conflicts
            update_open_kit_panel
          in Mode::MergeEditor
            update_open_kit_panel
          in Mode::Tasks
            update_tasks
          in Mode::Search
            update_search
          in Mode::Dictionary
            update_dictionary
          in Mode::LineConflict
            update_open_kit_panel
          in Mode::EditGuidance
            update_edit_guidance
          in Mode::Help
            update_open_kit_panel
          in Mode::Serve
            update_open_kit_panel
          in Mode::MergePreview
            update_open_kit_panel
          in Mode::ImportPick
            update_open_kit_panel
          in Mode::Tracing
            update_open_kit_panel
            # **`in Mode::Tree` with no `else`, and that is a guard
            # rather than a tidy-up (#510).**
            #
            # This was `else update_tree`, and an `else` silently adopts
            # every mode nobody wrote an arm for. Measured when it was
            # changed: `Mode` has 22 members and this dispatch named 21,
            # so exactly one mode reached the `else` -- and nothing
            # anywhere said so. Add a mode tomorrow and forget its arm
            # and it lands in `#update_tree`, which is the one update
            # method that offers a press to the search drawer
            # (`PressRoute.tree_press`). A modal overlay mode would then
            # take drawer clicks through the panel drawn over the top of
            # it, and nothing in this tree could see it: a scripted
            # `click:x:y` already reaches the drawer in every mode, and
            # `app_*.cr` is in no spec's require graph.
            #
            # Exhausting the `case` makes that a **compile error in the
            # `burl-ui` build**. That the file is unreachable from any
            # spec is exactly what makes the compiler the only instrument
            # that can reach it, and it fails safe: the arm cannot be
            # forgotten rather than being reported after it shipped.
            #
            # A future mode that genuinely wants the tree's frame is
            # `in Mode::Tree, Mode::Whatever` -- one token, and a
            # decision somebody made on purpose.
          in Mode::Tree
            update_tree
          end
        end

        # After the mode dispatch, because it describes what a click
        # *would* do and the mode is what decides that (ticket #17):
        # the pointer turns into a hand over a link the read-only body
        # pane would follow, and stays an arrow everywhere else --
        # including over a dangling one, which a click deliberately
        # does not follow. See `#update_body_link_cursor`
        # (app_body.cr).
        update_body_link_cursor
        # Beside it and for its reason (#338): whether the pointer is on
        # a conflict mark is a property of the pointer, not of a mode,
        # and computing it inside one mode's arm would make the hover
        # wink out the moment the person did anything.
        update_body_conflict_hover

        # Everything this frame writes to the database, in one place and
        # under one rescue and one backoff (#313) -- the twin of the
        # `#refresh_from_database!` line at the top of this method.
        write_to_database!(frame_seconds)
      end

      # Everything one frame *writes* to the `.burl`, behind one rescue
      # and one backoff (#313).
      #
      # `#refresh_from_database!` is this method's twin and its argument
      # carries over unchanged: these are not merely "the end of the
      # frame", they are **every database write a frame makes on its
      # own** -- with nobody's hand on the keyboard, off two timers --
      # and any one of them raising `SQLite3::Exception` used to reach
      # `main` and take the window.
      #
      # ## This is not #311's torn read, and the difference picks the
      # ## remedy
      #
      # #311 was `database disk image is malformed`: a *reader* meeting
      # ADR-0011's checkpoint-truncate-append window, a file that is
      # briefly not a database, and an exposure nobody could reproduce
      # afterwards -- 43.9 million polls across 1400 real saves found not
      # one. This is `database is locked`: ordinary SQLite contention, a
      # *writer* that could not have the file this instant, and it
      # reproduces in seconds. Measured on this tree with burl-ui open on
      # a `.burl` and three `burl-mcp` writers appending to it, the
      # unguarded build died **three seconds** after the writers started
      # -- `frame 220`, `save in flight: no`, `body unsaved: yes`, so the
      # first thing it killed was `#flush_body!` below and not the tail
      # save #313 named.
      #
      # A refusal comes back in milliseconds rather than after
      # `Database::BUSY_TIMEOUT_MS`, which says the step that fails is one
      # SQLite does not run the busy handler for. So it is cheap to meet
      # and cheap to meet *again*, and that is the trap: the naive answer
      # -- consume nothing, the autosaver is still dirty, the next frame
      # tries again -- is a sixty-attempts-a-second retry loop aimed at a
      # peer that is trying to finish the very save it is competing with.
      # Every attempt takes `Database`'s `flock`, and
      # `#save_or_compact!`'s runs a WAL checkpoint behind it. Retrying
      # that hard is not patience, it is contention with extra steps.
      #
      # Hence a backoff, which is exactly what #311's reader did not want
      # and this writer does. A reader that skips a frame shows a number
      # 16 ms stale; a writer that skips a frame has left the user's
      # words in memory. Opposite costs, opposite urgencies -- so #313
      # says not to force the two into one mechanism, and this does not.
      #
      # ## Why both writes share one gate
      #
      # They are refused by the same thing. `database is locked` is a
      # fact about the *file*, not about the statement: if the body flush
      # cannot have it this frame, neither can the save. A second timer
      # would only be two clocks discovering one answer at two moments.
      # It also keeps an ordering that already mattered -- the flush is
      # what makes the tail autosaver dirty, so "flushed, then could not
      # save" is the ordinary case and both halves want the same wait.
      #
      # ## What a skipped write costs, and what it does not
      #
      # Nothing is consumed on failure, the same discipline
      # `#detect_external_change!` argues for the version counter.
      # `#flush_body!` calls `@body_autosaver.saved` only after the write
      # returns, so a refused flush leaves the buffer dirty and the next
      # attempt writes it again; `@tail_autosaver.saved` sits below the
      # save for the same reason. Both *ticks* stay outside the gate,
      # because they are the clocks the footer draws: `unsaved - autosave
      # in 5s` counts down in real seconds, and stopping it while burl
      # waited would make the countdown lie about a save that is still
      # coming.
      #
      # The footer needs nothing new here, and that is a decision rather
      # than an omission -- `WRITE_RETRY_FRAMES_MIN` argues it.
      #
      # `SQLite3::Exception` and never a bare `rescue`, for the reason
      # `Burl::Cli.run` gives about its own: a nil dereference in here is
      # a bug in burl and has to stay loud.
      private def write_to_database!(dt : Float64) : Nil
        # Both ticks first, ahead of the gate, for the reason above. The
        # tail one keeps the `unless saving?` it always had: while an
        # announced save is outstanding the autosaver is still dirty and
        # still reporting due on every tick, and re-announcing it every
        # frame would push the write out forever.
        body_due = @body_autosaver.tick(dt)
        tail_due = saving? ? false : @tail_autosaver.tick(dt)
        return if @frame < @write_retry_frame

        flush_body! if body_due
        # Announce, then write -- see the `saving?` getter for why the
        # write is deliberately not done on the frame that finds it due.
        # `db_on_disk?` gates the announcement rather than the write:
        # there is nothing to write for a never-written in-memory
        # database, and a `writing 0 B...` flashing over the top of the
        # `unsaved -- never written` the footer is otherwise showing
        # would be the app narrating a save that cannot happen.
        if saving?
          if @frame - @save_announced_frame >= SAVE_ANNOUNCE_FRAMES
            save_or_compact!
            @tail_autosaver.saved
            @saving = false
            @write_refusals = 0
          end
        elsif tail_due && db_on_disk?
          @saving = true
          @save_announced_frame = @frame
        end
      rescue SQLite3::Exception
        note_write_refused!
      end

      # One frame in which the `.burl` would not take a write, and how
      # long to wait before trying again (#313).
      #
      # `@saving = false` is the first thing it does and it is not
      # bookkeeping: while that flag is up the footer reads
      # `writing 4.2 MB...`, and nothing is being written. Down, the same
      # footer falls back to `unsaved - autosave in 0s` -- which is the
      # true sentence, in the vocabulary the save indicator already has,
      # for a database with edits that are not on disk and an app that
      # means to put them there. The announcement goes back up before the
      # retry, so `writing...` keeps its contract of being on screen for
      # a presented frame before each real attempt.
      private def note_write_refused! : Nil
        @saving = false
        @write_refusals += 1
        @write_retry_frame = @frame + write_retry_frames(@write_refusals)
      end

      # `4, 8, 16, ... 120` frames, doubling per consecutive refusal.
      #
      # Bounded at both ends on purpose. The floor is small because the
      # ordinary refusal is a peer holding the lock for the few
      # milliseconds `backend/db/save_perf_bench.cr` measures a save at,
      # so the first retry should be almost immediate -- 4 frames is
      # ~66 ms, long enough that the two are no longer stepping on each
      # other and short enough to be invisible.
      #
      # The ceiling is `TORN_READ_SECONDS_BEFORE_NOTICE`'s two seconds,
      # deliberately the same interval: #311 chose it as the point where
      # a peer's save stops being a plausible explanation, and that
      # judgement is about the file rather than about which side of it
      # you are on. Still counted in frames on this side, and it stays
      # two seconds rather than becoming eight the way the read side's
      # 120 quietly had (#351), because a backoff only ever runs while
      # there are unsaved edits -- `@body_autosaver.dirty?` or
      # `@tail_autosaver.dirty?` is true throughout, `#repaint_hint?`
      # answers yes, and the window is held at `Pacer::ACTIVE_FPS`.
      # Waiting longer than that would also be slower than
      # simply forgetting -- the tail autosaver's own debounce is five
      # seconds, so a backoff past it would have the app deciding a save
      # was due less often than it decides one is due.
      private def write_retry_frames(refusals : Int32) : Int32
        # `1 << n` overflows an Int32 at 31 refusals and this counter has
        # no bound, so the shift is capped rather than the product.
        shift = {refusals - 1, 8}.min
        {WRITE_RETRY_FRAMES_MIN << shift, WRITE_RETRY_FRAMES_MAX}.min
      end

      # One typed character into the rename field. Public and routed
      # through `#type_char` (app_body.cr) like every other typed
      # character in this app, so `#run_script`'s `"type:"` reaches the
      # rename row exactly the way it already reaches the body editor and
      # the find query -- something the raygui text box this replaced
      # could never offer (`app_find.cr#draw_find_field` documents why).
      # Open the selected row's title field, with the whole title
      # selected so the first thing typed replaces it. That is what
      # makes rename-then-retype one gesture instead of "rename, then
      # clear it yourself" -- the overwhelmingly common case is a new
      # name, not an edit to the old one, and the rare edit costs one
      # End or Left to reach. `#rename_type_char` and `#update_rename`
      # own what clears it.
      #
      # A method rather than the body of the `"rename"` action since
      # ticket #24, because creating a note now ends here too: a brand
      # new row is called "New note", which is never what anyone meant,
      # so the create actions open the field instead of leaving the
      # user to go and ask for it. Both callers want the identical
      # three lines, and the `"rename"` entry reaching for this is what
      # keeps `build_actions` a table of input verbs rather than
      # something that dispatches into itself by string.
      #
      # Silently does nothing with no selected row, which is what makes
      # it safe for `"create-child"` on an empty tree: that create is a
      # no-op for exactly the same reason, so the two agree without
      # either having to check the other's condition.
      private def begin_rename! : Nil
        return unless row = @tree.selected_row
        # An archived note is read-only (#538). Refused here rather than
        # at each caller because this is the single chokepoint every
        # rename goes through -- the `rename` action, the two creates,
        # and a double-click on a row all arrive at this method.
        #
        # **The Archive section itself is renameable**, and that falls
        # out of asking `archived?` rather than "is this in the Archive":
        # the section is a container a person made room in and never
        # carries the flag, so `SECTION_TITLE` is a default rather than
        # an identity and renaming the row changes nothing.
        return if row.item.archived?
        @mode = Mode::Rename
        # Arrives selected, so the first keystroke replaces it -- which
        # is what a double-click rename needed and what raygui's box
        # could not express. Since #188 that is a real selection rather
        # than a flag: `Left` collapses it to the start of the title
        # with the text intact, which is the escape hatch for "I meant
        # to edit this name, not throw it away", and the caret is then
        # somewhere rather than nowhere.
        @rename_field.set(row.item.title, select_all: true)
      end

      def rename_type_char(ch : Char) : Nil
        # The selection is spent by the first character, and spending it
        # means *replacing* -- which is now `LineEdit#insert`'s general
        # rule ("every edit replaces the selection first") rather than a
        # special case this method had to remember, along with the
        # `RENAME_MAX_CHARS` check that used to sit under it.
        @rename_field.insert_char(ch)
      end

      # Ctrl+V's one destination-deciding method -- the same shape, and
      # for the same reason, as `#type_char` (app_body.cr) is for one
      # typed character. Ticket #16: #8 wired the real OS clipboard into
      # `TextEditor`, which backs the note body and nothing else, so the
      # app's two other places that accept typed text had no paste at
      # all -- not a failure, not a beep, nothing.
      #
      # `Mode::EditBody` is listed here so this method means "paste
      # wherever the caret is" rather than "paste, except in the one
      # place it already worked". `#update_edit_body`'s own Ctrl+V still
      # calls `@body_editor.paste` directly; both land on the identical
      # `TextEditor#paste`, so routing that chord through this table
      # entry too is a one-line follow-up rather than a behaviour
      # change, and it belongs in a diff that owns `app_body.cr`.
      private def paste_from_clipboard! : Nil
        case @mode
        # The pairs editor's field while it is open (#285), the body
        # otherwise -- the same second question `#type_char`'s arm asks.
        when Mode::EditBody
          todo_pairs_panel_open? ? todo_pairs_paste! : @body_editor.paste
        when Mode::EditGuidance then @guidance_editor.paste
        when Mode::Find         then find_paste!
        when Mode::Search       then search_paste!
        when Mode::Rename       then rename_paste!
          # #188. The hex field had no paste at all before it -- the
          # editor's Ctrl guard existed only to stop a Ctrl+V typing a
          # `v` into it -- and transcribing a scheme is exactly the
          # gesture a paste is for. `#theme_paste!` filters what lands,
          # which is the same thing `#theme_type_char` does to a keystroke.
        when Mode::ThemeEditor then theme_paste!
          # ADR-0027 (#215): the Resolution pane is the one editable buffer
          # of the three -- `.try` rather than `.not_nil!`, matching every
          # other `@merge_editor` read in `app_merge_editor.cr`, because a
          # scripted `"paste"` step reaching this table entry with the mode
          # somehow stale is a no-op instead of a crash.
        when Mode::MergeEditor then @merge_editor.try &.resolution.paste
          # #248's filename field. A path is exactly what somebody has on
          # the clipboard when they reach a Save As, which is why this arm
          # is worth having at all -- `#browse_paste!` keeps the
          # characters and drops the separators.
        when Mode::FileBrowser then browse_paste!
          # #434's serve/pull panel. An address and a six-digit code are
          # exactly what somebody has on a clipboard when they reach this
          # panel -- the other machine is showing both and copying them is
          # the obvious next move, which is the same argument #188 made
          # for the hex field. Whichever of the two fields has the
          # keyboard takes it, so neither is the one that mysteriously
          # does not paste.
        when Mode::Serve then focused_field.try &.insert(clipboard_single_line)
          # #563's tracing panel, and the argument is the serve panel's
          # with more force rather than a new one. Its main field is a
          # **URL** and its other a **filesystem path to a certificate**
          # -- two things nobody types from memory, and both of which
          # arrive on a clipboard from a terminal or a README. A panel of
          # two pasteable fields where Ctrl+V does nothing is the inert
          # control this panel's own precedent refuses, one layer along:
          # the gesture is bound on every other field in the app, so its
          # silence here reads as broken rather than as unimplemented.
          #
          # Added at merge rather than by the panel's slice, which
          # stopped at the edge of its declared `app.cr` exception and
          # handed this over instead of widening it. That was the right
          # call; this is the other half of it.
        when Mode::Tracing then focused_field.try &.insert(clipboard_single_line)
        end
      end

      # The clipboard as a *one-line* field can hold it: everything up
      # to the first newline, and nothing after it.
      #
      # `RaylibWidgets::Clipboard.read` normalizes `\r\n`/`\r` to `\n`
      # (see its own comment) but deliberately does not strip them --
      # `TextEditor` wants the line breaks, being a multi-line editor.
      # Neither of this method's two callers can hold one: a note title
      # is a single row in the outline and a find query is a single
      # line in a box, and a `\n` sitting inside either would be an
      # invisible character shifting every column measurement after it,
      # which is the exact hazard `Clipboard`'s normalization exists to
      # avoid one step earlier.
      #
      # **First line, not "joined with spaces" and not "newlines
      # stripped".** Clipboard text with a trailing newline is the
      # overwhelmingly common multi-line case here -- a line yanked out
      # of a terminal, a file, or a list -- and first-line is exactly
      # right for it while both joining rules would leave a trailing
      # space or silently glue on whatever came next. For a genuinely
      # multi-paragraph clipboard the result is visibly the first line,
      # which the user can see and fix, rather than a 400-character
      # run-on that reads as neither a title nor a query and would be
      # truncated by the length cap anyway. The one case this loses on
      # is a clipboard whose *first* line is empty ("\nfoo"), where the
      # paste does nothing; that is rare, and it is the same nothing an
      # empty clipboard does rather than a new failure mode.
      #
      # `#index` and one slice rather than `#lines.first?`: a clipboard
      # can legitimately be megabytes, and there is no reason to
      # allocate an array of every line of it to look at one.
      private def clipboard_single_line : String
        text = RaylibWidgets::Clipboard.read
        if newline = text.index('\n')
          text = text[0, newline]
        end
        text
      end

      # Ctrl+V into the rename field (ticket #16).
      #
      # An empty result is not a paste: it returns *before* spending the
      # select-all state, so Ctrl+V with an empty clipboard leaves the
      # title alone instead of quietly destroying it. `#write`'s own
      # "an empty selection copies nothing" rule from #8 is the same
      # decision seen from the other end -- with a real system clipboard
      # in play, a no-op is always cheaper than a surprise.
      # A paste over a selection replaces it, exactly as the first typed
      # character does, and the truncate-rather-than-refuse policy for a
      # paste too long for the field are both `LineEdit`'s rules now
      # rather than this method's -- which is why what is left here is
      # the empty-clipboard guard and nothing else.
      def rename_paste! : Nil
        text = clipboard_single_line
        return if text.empty?
        @rename_field.insert(text)
      end

      # --- key repeat (ticket #32) ------------------------------------
      #
      # `IsKeyPressed` is true for exactly one frame per physical press,
      # so every binding written against it needs the key tapped again to
      # fire again. That is right for a command (Ctrl+S, F10) and wrong
      # for a *motion* -- holding Down to walk the tree, or Backspace to
      # delete a word, are gestures where the hold is the input.
      #
      # Rolled here rather than taken from raylib's own
      # `IsKeyPressedRepeat`, which does exist in raylib 6.0 and is a
      # near-miss for two reasons. It reports GLFW's `GLFW_REPEAT`
      # events, whose delay and rate come from the *X server's* autorepeat
      # settings -- so the feel of holding Down in burl would be whatever
      # `xset r rate` happens to say on the machine, differ between two
      # people's desktops, and be untunable from here. And the same
      # settings drive `GetCharPressed`, which is where typed characters
      # already come from, so adopting them would not even make the two
      # halves consistent unless the whole app went that way. Two
      # constants a reader can find and change are worth more than the
      # platform's opinion.
      #
      # X11's own defaults are a 660 ms delay at 25 Hz; these are
      # deliberately quicker on both counts, because every consumer of
      # this is a text or list motion rather than a game control, and
      # 660 ms of nothing happening reads as a dropped keypress.
      KEY_REPEAT_DELAY_SECONDS    = 0.35
      KEY_REPEAT_INTERVAL_SECONDS = 0.04

      # Exactly one key repeats at a time -- the most recently pressed
      # one -- which is what every terminal, text field and window
      # manager does and what somebody rolling a finger from Down onto
      # Right expects.
      @repeat_key : Int32?
      @repeat_next_at : Float64
      @repeat_fires : Bool

      # Once per frame, from `#update`, before anything dispatches.
      #
      # Splitting "has the interval elapsed" (here, once) from "did this
      # key fire" (`#key_repeated?`, as often as asked) is what makes the
      # query idempotent. A helper that advanced its own clock would be
      # *consumed* by the first caller, and two branches testing the same
      # key -- which `app_body.cr`'s Alt+Left/Left pair already does --
      # would silently disagree about whether it fired.
      private def tick_key_repeat! : Nil
        @repeat_fires = false
        return unless key = @repeat_key
        # Released, or the window lost focus while it was held: stop, and
        # require a real press to start again.
        unless Raylib.key_down?(key)
          @repeat_key = nil
          return
        end
        # `#elapsed` rather than `Raylib.get_time` (#268): one clock, and
        # the one `BURL_UI_FRAME_TIME` can hold still. Nothing here reads
        # differently in production -- `#elapsed` is `get_frame_time`
        # accumulated, and both sides of this comparison are stamped from
        # it, so only the difference matters and the offset cancels.
        now = @elapsed
        return if now < @repeat_next_at
        @repeat_fires = true
        # `now +`, not `@repeat_next_at +`: a frame that ran long should
        # produce one repeat, not a burst catching up on the ones it
        # missed. A held key is a rate request, not a debt.
        @repeat_next_at = now + KEY_REPEAT_INTERVAL_SECONDS
      end

      # "This key should act this frame" -- the drop-in replacement for
      # `KeyboardKey#pressed?` at any binding where holding the key
      # should keep it happening. Commands deliberately keep `.pressed?`.
      private def key_repeated?(key : Raylib::KeyboardKey) : Bool
        if key.pressed?
          @repeat_key = key.to_i
          @repeat_next_at = @elapsed + KEY_REPEAT_DELAY_SECONDS
          return true
        end
        @repeat_fires && @repeat_key == key.to_i
      end

      # Accept the rename field's contents and go back to the tree.
      #
      # Its own method, on the `#begin_rename!` precedent next door,
      # because committing a rename had exactly one caller -- the
      # `Enter.pressed?` branch below -- and that made it the one input
      # path in the app a script could not reach. `BURL_UI_SCRIPT` can
      # open the field (`create-sibling` ends in `#begin_rename!`) and
      # can type into it (`type:` reaches `#rename_type_char` through
      # `#type_char`), and then had nowhere to go: `"escape"` abandons
      # the edit, and nothing else finishes it. So no render scenario
      # could put a title of its own choosing on a row, which is why
      # there was no scenario for a title too long for its column until
      # this existed.
      def commit_rename! : Nil
        # An all-whitespace title is as unusable as an empty one and
        # arrives the same way (select-all, space, Enter), so both are
        # refused by the same guard -- refused as in "keep the old
        # title", not as in an error: there is nothing to tell the user
        # that the row still showing its name does not already say.
        title = rename_text.strip
        unless title.empty?
          # Measured across the rename (ticket #42): a title that
          # starts existing is what makes every `[[that title]]`
          # elsewhere resolve and get bound, and the difference in
          # backlinks is exactly how many notes that was. See
          # `#announce_new_links!` (app_context_pane.cr) for why the
          # count is measured here rather than returned from the
          # backend.
          before = selected_backlink_count
          @ctl.rename_selected(title)
          announce_new_links!(@tree.selected_row.try(&.item), before)
        end
        @tail_autosaver.edited
        @mode = Mode::Tree
      end

      private def update_rename : Nil
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          # `#commit_rename!` and not `@actions["rename-commit"].call`,
          # for the reason `build_actions`' own comment gives about
          # `#begin_rename!`: this method *is* the input path, and
          # reaching into the table from inside it would make the table
          # its own caller.
          commit_rename!
          return
        end

        if Raylib::KeyboardKey::Escape.pressed?
          @mode = Mode::Tree
          return
        end

        # Same `GetCharPressed` drain, and the same Ctrl guard for the
        # same reason, as `#update_find` and `#update_edit_body`: a chord
        # is not text.
        if @accel_down.call
          # Ctrl+A/C/X/V, all four of them, in the one place all three
          # hand-built fields share (#188). Ctrl+C and Ctrl+X used to be
          # deliberately *unbound* here, and the reason they were is
          # gone: this field's only selection state was the binary
          # `@rename_select_all`, so "copy" could only have meant "copy
          # the whole field whether or not anything is selected", which
          # is a different verb from the body editor's Ctrl+C. With a
          # real anchor it is the same verb, and `LineEdit#copy` keeps
          # the same "an empty selection copies nothing" rule #8 gave
          # the editor.
          update_text_field_accel
        else
          # Left/Right/Home/End, Shift+those, Backspace and Delete --
          # also shared, and also #188. What used to be here was one
          # branch clearing the select-all flag on any arrow key,
          # because there was no caret position for an arrow to move.
          update_text_field_keys
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
        end
      end

      # Cyclomatic complexity 46 against the tree's limit of 30 (#304),
      # for the same reason `#update_edit_body` is exempt and with the
      # same argument: this is the other half of the per-frame input
      # router, and which handler is polled first is the behaviour
      # #115, #210, #217 and #231 all turned on.
      # ameba:disable Metrics/CyclomaticComplexity
      private def update_tree : Nil
        # #213: a focused table cell owns this frame's keyboard, and
        # this line is where that is *decided* rather than left to
        # whichever handler happens to be polled first.
        #
        # The three bindings it takes back from the tree are the ones
        # the tree also wants and a caret needs more: the arrows (walk
        # the outline / move in the text), Escape (abandon a drag /
        # abandon the edit) and the plain-key chain at the bottom, which
        # is where **Tab** lives -- `Tab` indents the selected note here
        # and moves to the next cell there. `#update_table_cell_keys`
        # holds the whole Tab argument, including why #187's body Tab is
        # not a collision with this one.
        #
        # Only the keyboard. The mouse blocks below run either way, so a
        # click on a tree row, a drag, a wheel scroll and a press in the
        # CONTEXT column all still work with a caret in a table -- and
        # `#handle_click` commits the cell on the way through, which is
        # what makes "click somewhere else" a way of finishing an edit
        # rather than a way of losing it.
        cell_keys = update_table_cell_keys
        # #476: a reading caret with the keys answers the arrows, Enter and
        # Escape before the tree can, the way a focused table cell does.
        read_keys = !cell_keys && update_read_keys
        # Every tree-mode binding dispatches through `@actions` — see
        # the note on `build_actions`. Anything reachable only by a
        # direct call here is unreachable from a render scenario, and so
        # goes unverified.
        #
        # Alt turns the vertical arrows from "move the cursor" into
        # "move the row" (mockup rev 2, frame 7), so it has to be read
        # before them rather than beside them -- these four `if`s are
        # deliberately independent rather than an `elsif` chain (two
        # arrows pressed in one frame both count), so an Alt+Up that
        # also fell through to `"up"` would reorder the row *and* walk
        # off it in the same frame.
        #
        # Alt+Left is the mockup's "go back through followed links", and
        # it is real since D7 (ticket #1) -- it was left as plain
        # collapse until then rather than binding half of a navigation
        # pair. Alt+Right stays expand: there is no forward, on purpose
        # (see `#navigate_back!`), and binding one would be the same
        # half-a-pair mistake in the other direction.
        #
        # All four repeat (`#key_repeated?`, ticket #32): walking a long
        # outline by tapping Down once per row is the complaint that
        # opened that ticket. Alt+Up/Alt+Down repeat too, and that is a
        # deliberate call rather than an oversight -- holding them drags
        # a note up through its siblings, which is the same "the hold is
        # the gesture" argument, and each step is a single undoable
        # reorder either way.
        #
        # An arrow also hands the view back to the selection, whether or
        # not it moves one (ticket #75): `Scrollbar#follow` re-arms itself
        # when the selected index changes, so this is what covers Left
        # and Right expanding or collapsing a row in place, and Up on the
        # first row or Down on the last. "The mouse looks, the arrows
        # choose" -- after a wheel scroll, an arrow is the gesture that
        # means "back to where I am".
        alt = @alt_down.call
        unless cell_keys || read_keys
          if Raylib::KeyboardKey::Up.pressed? || Raylib::KeyboardKey::Down.pressed? ||
             Raylib::KeyboardKey::Left.pressed? || Raylib::KeyboardKey::Right.pressed?
            @tree_scroll.follow!
          end
          @actions[alt ? "reorder-up" : "up"].call if key_repeated?(Raylib::KeyboardKey::Up)
          @actions[alt ? "reorder-down" : "down"].call if key_repeated?(Raylib::KeyboardKey::Down)
          if alt
            # The one arrow that does *not* repeat. Alt+Left is "go back
            # through followed links", a history command rather than a
            # motion, and there is no forward to undo it with
            # (`#navigate_back!`) -- so a hold at 25 a second would unwind
            # the whole bounded history past every note the person was
            # trying to stop at, irrecoverably.
            @actions["nav-back"].call if Raylib::KeyboardKey::Left.pressed?
          else
            @actions["left"].call if key_repeated?(Raylib::KeyboardKey::Left)
          end
          @actions["right"].call if key_repeated?(Raylib::KeyboardKey::Right)
        end

        # Click into the shown body to start editing it -- the discovery
        # path that replaces "you had to know about Ctrl+E". Handled on
        # *press* rather than release (unlike a tree click, which can
        # still turn out to be a drag-to-reparent): the caret lands where
        # the pointer went down, and holding and moving from there is
        # then an ordinary body selection drag, which `#update_edit_body`
        # already implements for the next frame onward.
        #
        # Checked before `#handle_tree_mouse` and returning past it
        # because that method's own hit test only ever looks at the tree
        # pane -- a press out here would otherwise be silently dropped.
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # Escape, and it is asked **before the mouse arms below rather
        # than after them**, which it did not have to be until #325.
        #
        # The tree's drag is answered by `#handle_tree_mouse` at the
        # bottom of this method, so an Escape block sitting above that
        # call was reached on every frame of a tree drag whatever the
        # button was doing. `#handle_matrix_mouse` is not at the bottom
        # -- it has to intercept the *press*, ahead of the arm that
        # opens the editor -- and it consumes the frame for as long as
        # the button is held. Left where it was, this branch was
        # unreachable for the whole of a quadrant drag, and Escape
        # cancelled nothing.
        #
        # Found by driving the built binary with xdotool, which is the
        # only thing that could: a scripted step reaches
        # `#assign_matrix_task!` directly and never runs this method at
        # all, so no render scenario is capable of seeing it. HANDOFF
        # says that in general; this is the specific case.
        #
        # In `Tree` mode Escape means abandon whatever gesture is
        # half-finished: the tree drag (the `esc cancels` the footer's
        # status line promises), #325's quadrant drag, an armed
        # attachment removal (the CONTEXT column's red `remove ...?`
        # row), or the shader-trust offer (ticket #124, the one of the
        # four that is not a gesture but is still a state the app sits
        # in and that Escape is the only key for). Gated on one of them
        # *being* in progress so that Escape with nothing happening
        # stays the no-op it has always been here -- dispatching the
        # action unconditionally would still be harmless today, but it
        # would quietly make Tree mode a consumer of every side effect a
        # future `"escape"` entry grows.
        #
        # ...and the search drawer (#507 AC 12): a strip left up after
        # the keys went elsewhere is a state the app sits in, and Escape
        # is the key that closes what is visible. Without this arm the
        # strip could be drawn in `Tree` with no key reaching it.
        #
        # ...and #538's armed archive, which is the sixth member and was
        # **missed when it was added**. The gesture landed with
        # `disarm_archive!` inside the `"escape"` entry, which is correct
        # and was unreachable: this guard is an explicit enumeration of
        # the states Escape may leave, and a state not named here cannot
        # dispatch the action that would leave it. So Escape did nothing
        # at all on an armed row.
        #
        # Worth the paragraph because of how it stayed hidden. The
        # scenario written for it -- `archive-disarmed`, script
        # `archive,escape` -- dispatches `"escape"` straight into
        # `#build_actions` and **never runs this method**, so it passed
        # against the broken build and would pass against it forever.
        # That is precisely what the note at the top of this comment
        # says about `#assign_matrix_task!`, one member and one lane
        # apart, and it was read while this was being written.
        #
        # This one is the most costly of the six to have missing: the
        # other five abandon a drag, a removal, an offer or a strip, and
        # this one is the only question standing in front of a step that
        # squashes a note's history.
        if !cell_keys && Raylib::KeyboardKey::Escape.pressed? &&
           (@drag_item_id || matrix_dragging? || @armed_attachment ||
           shader_offer_visible? || @search_open || @armed_archive)
          @actions["escape"].call
          return
        end

        # #325's quadrant drag, before the press-opens-the-editor arm
        # below and *because* of it: in the matrix a press on a task is
        # the first frame of a possible drag, so letting that arm have
        # it would open the editor on the first pixel and leave no grid
        # to drag in. It consumes the frame only for a press that landed
        # on a drawn task, and replays that press as an ordinary click
        # on release when the pointer never moved -- the trade
        # `#handle_tree_mouse` has always made, here for its reason. See
        # `#handle_matrix_mouse`.
        return if handle_matrix_mouse(mx, my)

        # #476: the frames after a press that placed a reading caret. Ahead
        # of the press routing so a held button is answered here, as a
        # drag, and never reaches the tree's own drag-to-reparent.
        if @read_dragging
          read_drag!(mx, my, Raylib::MouseButton::Left.down?)
          return if @read_dragging
        end

        # The three arms below used to be three hit tests written out
        # here; since #510 they are `PressRoute.tree_press`'s arms, for
        # the reason that module was built and the reason it had only
        # half of what it needed.
        #
        # **The drawer's arm is the one that was missing, and it is why
        # this is a table now.** All three of these arms were pane-shaped
        # -- the body pane, the CONTEXT column, and `#handle_tree_mouse`,
        # which hit-tests the tree pane alone. The search strip is in
        # none of them: it sits below `#content_h`, where no pane
        # reaches. So a press in it reached no router at all in this
        # mode, and every gesture the drawer has was inert here (#510).
        #
        # `Mode::Search` was never meant to be the only mode the strip is
        # live in. `Mode`'s own comment says a click into the tree or the
        # pane leaves the mode and leaves the strip up, and that "a click
        # back into a field takes the keys again" -- the half that was
        # never wired. `#update_tasks`, `#update_dictionary` and
        # `#update_find` each call `#handle_click` unconditionally and so
        # were always fine; this mode is the one that hit-tests instead,
        # which is exactly how it acquired a hole the others could not.
        #
        # **Deliberately here, inside the mode's own method, rather than
        # before the `case @mode` in `#update`.** Fifteen modes are modal
        # overlays -- the settings panel, the theme editor, the two
        # menus, the icon and spell pickers, the file menu and browser,
        # the conflict resolver and merge editor, the line conflict, help,
        # serve, the merge preview -- and a press on furniture behind a
        # modal belongs to the modal. An arm up there would make the
        # drawer clickable under all fifteen, and nothing would go red:
        # `#handle_click` has no mode gating of its own, so a scripted
        # `click:x:y` already reaches the drawer in every mode.
        # `ui/tree-press-check.sh` is what fails if this call moves.
        case PressRoute.tree_press(mx, my,
          left_pressed: Raylib::MouseButton::Left.pressed?,
          right_pressed: Raylib::MouseButton::Right.pressed?,
          panes: @panes,
          in_body_pane: in_body_pane?(mx, my),
          on_search_surface: on_search_surface?(mx, my))
        in PressRoute::TreePress::ClickDrawer
          handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
          handle_right_click(mx, my) if Raylib::MouseButton::Right.pressed?
          return
        in PressRoute::TreePress::ClickBody
          handle_click(mx, my)
          return
          # The CONTEXT column, on the same "checked before
          # `#handle_tree_mouse` and returning past it" footing as the
          # body pane above, and for the identical reason: that method's
          # press/drag/release state machine only ever hit-tests the tree
          # pane, so a press out here would be silently dropped. Both
          # buttons, because this column is the one surface where they
          # mean two different things (open, and arm-then-remove) -- see
          # `app_attachments.cr`.
        in PressRoute::TreePress::ClickContext
          handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
          handle_right_click(mx, my) if Raylib::MouseButton::Right.pressed?
          return
        in PressRoute::TreePress::TreeMouse
          # Falls through: click-to-select/expand, drag-to-reparent, and
          # the wheel below -- see `#handle_tree_mouse`. This arm is
          # reached on every frame with no press in it, which is what the
          # drag's own `down?` and `released?` frames need.
        end

        handle_tree_mouse

        # Wheel over the body pane scrolls it in `Tree` mode too: it is a
        # real, readable view now, not a pane that only exists while it
        # has the caret.
        #
        # Over the body *pane*, which is narrower than the `mx >=
        # @body_pane_x` this used to ask (#211): that reached everything
        # to the right of the divider, so a wheel over the CONTEXT
        # column's backlink list scrolled the note underneath it.
        #
        # Through `PressRoute` since #235, which is the same predicate
        # `#update_edit_body` now asks. These were two lines in two
        # files, and that is precisely why #211 fixed this one and left
        # the editor's copy reading an unbounded x-band until #217 found
        # it again.
        #
        # #332's matrix gets first refusal, and only in this mode: the
        # body pane holds four independently scrolled cells there, so
        # "the body pane" is not one scrollable thing and
        # `PressRoute.wheel_scrolls_body?`'s single answer is the wrong
        # shape. `#handle_matrix_wheel` returns false whenever the
        # matrix is not the thing on screen -- including all of
        # `EditBody`, which is why `#update_edit_body`'s copy of these
        # two lines is deliberately *not* given the same arm rather than
        # given a dead one.
        #
        # #327's CONTEXT column takes first refusal ahead of both, and
        # the ordering is the same argument the matrix's makes from the
        # other side: `PressRoute.wheel_scrolls_body?` deliberately does
        # *not* reach this column (#211 narrowed it off exactly this
        # band), so the column and the body cannot both claim a notch --
        # but the column has to be asked first anyway, because asking it
        # last would mean a `false` from the matrix arm had already
        # decided the question. `#handle_context_wheel` returns false
        # when the column does not scroll, which is what keeps a wheel
        # over a short column doing what it has always done here:
        # nothing.
        # #374's calendar takes its refusal beside the matrix's and for
        # the identical reason: in that view the body pane is a month
        # grid over an agenda, so a notch means "page" in one band and
        # "scroll" in the other, and `PressRoute.wheel_scrolls_body?`
        # has one answer for the whole pane. `#handle_calendar_wheel`
        # returns false whenever the calendar is not what is on screen,
        # so the two arms are mutually exclusive by construction --
        # `notes.view` cannot be both values at once.
        wheel = Raylib.get_mouse_wheel_move
        unless handle_guidance_wheel(mx, my, wheel) || handle_context_wheel(mx, my, wheel)
          unless handle_matrix_wheel(mx, my, wheel) || handle_calendar_wheel(mx, my, wheel)
            if PressRoute.wheel_scrolls_body?(mx, my, wheel, @panes, !@body_note_id.nil?)
              @body_scroll.scroll(-(wheel * 3).to_i)
            end
          end
        end

        # #213: the focused cell already answered this frame's keys, and
        # this is the chain that holds `Tab` -> indent. Returning rather
        # than wrapping it in an `unless` keeps the whole "who owns the
        # keyboard" question to the two lines that ask it.
        return if cell_keys

        if @accel_down.call
          if Raylib::KeyboardKey::Z.pressed?
            @shift_down.call ? @actions["redo"].call : @actions["undo"].call
          elsif Raylib::KeyboardKey::Y.pressed?
            @actions["redo"].call
          elsif Raylib::KeyboardKey::E.pressed?
            @actions["edit-body"].call
          elsif Raylib::KeyboardKey::C.pressed?
            # #476: copies a reading-view selection's source. The same
            # `"copy"` every other mode's Ctrl+C names, so the verb stays
            # one verb; `#copy_to_clipboard!` decides what it means here.
            @actions["copy"].call
          elsif Raylib::KeyboardKey::Comma.pressed?
            @actions["settings"].call
          elsif Raylib::KeyboardKey::I.pressed?
            # Ctrl-I: the icon picker (ADR-0023 §4, ticket #123). Beside
            # Ctrl-E and Ctrl-, for the reason Ctrl-F is -- it is the same
            # kind of binding, "go to that surface", and one `if` chain
            # is what keeps the keyboard model readable in one place.
            #
            # It has a context-menu row beside it (`Icon...`, ticket
            # #130) and keeps the chord anyway, on the rule `Rename`
            # already established with F2: a chord is for the person who
            # knows the verb exists, a menu row is how anyone finds out,
            # and a per-note verb wants both.
            @actions["icon"].call
          elsif Raylib::KeyboardKey::F.pressed?
            # Ctrl/Cmd+F: find-as-you-type (ticket #150; mockup rev 2,
            # frame 4 drew this as Ctrl-K). Beside Ctrl-E and Ctrl-,
            # because it is the same kind of binding -- "go to that
            # surface" -- and because keeping every chord in one `if`
            # chain is what makes the keyboard model readable in one
            # place.
            #
            # `F` rather than `K` because search is not the place to be
            # original: every other application the user has open binds
            # it here, and the cost of being wrong is that people
            # conclude burl has no search. "Or Cmd" needed nothing new --
            # `@accel_down` has meant "Ctrl on Linux, Cmd on darwin"
            # since it was written.
            #
            # Ctrl-K is *not* kept as an alias, and that is a decision
            # rather than an oversight (#150 left it open). Two `elsif`
            # arms are free at runtime but not free in the keyboard
            # model, which is a document people read; and in an app whose
            # bodies are full of `[[wiki links]]`, `K` is the letter an
            # insert-link chord will want, which an alias for a verb that
            # already has a menu row would be squatting on. The
            # discoverable route #150 named as the condition for retiring
            # it -- the File menu's "Find" row -- landed with this change
            # (#151), so the condition is met rather than deferred.
            # With Shift, the search drawer (#496): Sublime's own "Find in
            # Files" chord, the reference note 81 §2 names, ratified by
            # Paul 2026-09-10. Ctrl+F stays the title quick-jump (§14 Q6).
            @actions[@shift_down.call ? "search" : "find"].call
          elsif Raylib::KeyboardKey::T.pressed?
            # Ctrl/Cmd+T: the top-level task list (#180). Beside Ctrl+F
            # because it is the same kind of binding -- "go to that
            # surface" -- and in this same `if` chain because keeping
            # every chord in one place is what makes the keyboard model
            # readable at all.
            #
            # `T` for tasks, and it was free: this app has no tabs for it
            # to mean what a browser means by it, and nothing else here
            # wanted the letter. The closing half of the binding lives in
            # `#update_tasks` (Ctrl+T again dismisses), which is the same
            # one-binding-written-twice `Ctrl+F` documents above.
            #
            # The File menu's "Tasks" row is the discoverable route --
            # #150's own condition for a chord not being the only way to
            # learn a feature exists, met on the way in rather than
            # deferred this time.
            @actions["tasks"].call
            # The four file verbs the mockup's keyboard model gives a
            # chord (frame 7). `"open-database"` and `"quit"` already
            # existed and were reachable only through the menu; this is
            # a second caller for each, not a second implementation --
            # which is the whole reason they were in `@actions` rather
            # than in the menu's own click handler.
          elsif Raylib::KeyboardKey::S.pressed?
            @actions["save"].call
          elsif Raylib::KeyboardKey::O.pressed?
            @actions["open-database"].call
          elsif Raylib::KeyboardKey::N.pressed?
            @actions["new-database"].call
          elsif Raylib::KeyboardKey::Q.pressed?
            @actions["quit"].call
          end
        else
          if read_keys && (Raylib::KeyboardKey::Delete.pressed? || Raylib::KeyboardKey::Backspace.pressed? ||
             Raylib::KeyboardKey::Tab.pressed?)
            # #476: Delete and Tab belong to the body while it has the
            # keys, and do nothing to a view; Enter was answered in
            # `#update_read_keys`. F2 and F10 below still mean what they
            # meant.
          elsif read_keys && Raylib::KeyboardKey::Enter.pressed?
            # Already answered: it entered the editor.
          elsif Raylib::KeyboardKey::Enter.pressed?
            # Shift+Enter is "new child" (mockup frame 7), the binding
            # `"create-child"` had been waiting for since the right-click
            # menu introduced it.
            @actions[@shift_down.call ? "create-child" : "create-sibling"].call
          elsif Raylib::KeyboardKey::Delete.pressed? || Raylib::KeyboardKey::Backspace.pressed?
            @actions["delete"].call
          elsif Raylib::KeyboardKey::Tab.pressed?
            @shift_down.call ? @actions["outdent"].call : @actions["indent"].call
          elsif Raylib::KeyboardKey::F2.pressed?
            @actions["rename"].call
          elsif Raylib::KeyboardKey::F10.pressed?
            # F10 opens the File menu -- see `app_file_menu.cr` for why
            # this key and not a clickable "File" label in the tree pane.
            @actions["file-menu"].call
          end
        end
      end
    end
  end
end
