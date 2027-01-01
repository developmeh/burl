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
require "raylib-widgets/double_click"
require "raylib-widgets/key_repeat"
require "raylib-widgets/hold_to_drag"
require "raylib-compose/raylib_adapter"
require "./part"
require "./layout"
require "./clay_render"
require "./edit_controller"
require "./frame_trace"
require "./animation_gate"
require "./body_blocks"
require "./autosaver"
require "./settings"
require "./spell"
require "./footer"
require "./browse_path"
require "./press_route"
require "./find"
require "./link_picker"
require "./fonts"
require "./rich_text"
require "./shader_cache"
require "./shader_inventory"
require "./shader_trust"
require "./shader_gate"
require "./first_draw"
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
    # state, the layout numbers recomputed every frame.
    # Why: docs/design/app/header-and-mode.md#app-is-a-class
    #
    # Every `app_*.cr` file reopens this one class. This file is where
    # `#initialize`, `#reset_to!`, `#update` and the tree's own input
    # (`#update_tree`) live. The action table is `#build_actions`
    # (`app_actions.cr`), and the per-mode dispatch is
    # `#update_mode_answer` (`app_kit.cr`). `ui.cr` requires these files,
    # opens the window and runs the frame loop.
    # Why: docs/design/app/header-and-mode.md#app-file-map
    @[Part("window")]
    class App
      # `Tree` and `EditBody` are not "body hidden" and "body shown" --
      # that reading is what made the body pane a hidden mode nobody
      # could discover without knowing Ctrl+E. The body pane is a *view*
      # of the selected note and is drawn in both; the modes differ only
      # in **who has the caret**. `Tree` = keys drive the tree, body
      # shown read-only (no caret). `EditBody` = keys drive the body
      # editor, caret drawn. `#sync_body_to_selection!` keeps the shown
      # body and the tree selection agreeing.
      # `Settings` and `ContextMenu` are both modal overlays over the
      # tree: a floating surface owns the input, Escape or a click away
      # returns to `Tree`. While a reference is shown, `#update` then
      # hands the keys to `Tasks` (ADR-0041 §2), and that holds for every
      # "back to `Tree`" below. Both are drawn by `RaylibWidgets::PopupMenu`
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
        # A remark being typed under a line (plan 185 S2d, frames C3 and
        # C5): the card's own editor, inside the body's edit view. A mode
        # for `EditGuidance`'s reason -- a different buffer, written by
        # `Notes#annotate` and never by the body's flush -- and in
        # `#editing_body?` for `LineConflict`'s: the edit view behind it
        # must keep drawing, or the card loses the line it hangs under.
        # Every site that asks for `EditBody` itself (the body's keys,
        # paste, the link picker) is therefore false while a remark has
        # the keyboard, which is the slice's invariant. See
        # `app_remark_editor.cr`.
        EditRemark
        # Decorate mode (plan 186 slice 9, ADR-0024 §10): every press picks
        # a region rather than acting on it. Covers nothing; see
        # `app_decorate.cr`. Reachable only by the `decorate` action until
        # `ShaderFeature::ENABLED` flips.
        Decorate
        # Decorate mode's bind panel (`panel.bind`), floating over the
        # frame. Its own mode on `SpellMenu`'s reasoning: a different
        # surface owns the input, and Esc leads back to `Decorate`.
        DecorateBind
        # The shader editor (`panel.shader_editor`, plan 186 slice 10),
        # opened from the bind panel and floating over the frame in its
        # place. Its own mode on `DecorateBind`'s reasoning; Esc leads back
        # to `DecorateBind`. See `app_shader_editor.cr`.
        ShaderEdit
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
        # The footer bell's popup (plan 369 slice 2, `app_bell.cr`): a brief
        # overview of what changed and what is asked, over the footer. Leaves
        # by the `"escape"` action, a click outside, or the bell again.
        Bell
        # The composition view (plan 186, REVIEW 1532 RV4, `app_composition.cr`):
        # which regions are decorated, by which shader, and what each costs.
        # Leaves by the `"escape"` action or a click outside.
        Composition
        # The system menu (its entries are `app_file_menu.cr`'s), and the
        # file browser its path-choosing entries lead to. Both are modal
        # overlays over the tree exactly the way `Settings` already is --
        # same shape, deliberately, rather than a second mechanism: each
        # gets an `update_*`/`draw_*` pair (`app_file_menu.cr`) and
        # leaves by the `"escape"` action, except that an import target's
        # browser goes back to `ImportPick` (`#browse_escape!`).
        #
        # `FileBrowser` is one panel serving every `BrowsePurpose`, not a
        # panel per verb -- which one is being served is
        # `@browse_purpose` (`app_file_menu.cr`), and the mode is named
        # for the surface rather than for whichever verb opened it, so
        # that "the file browser is up" stays one fact.
        # Why: docs/design/app/header-and-mode.md#file-browser-one-panel
        FileMenu
        FileBrowser
        # The theme editor (#166): a swatch per `Theme::SLOT_COUNT`
        # slot, a colour picker and a hex field, over the tree. A modal
        # overlay over the tree exactly as `Settings` is -- it is opened
        # *from* that panel and Escape goes back to `Tree` -- so it takes
        # the `Settings`
        # shape whole rather than the `SpellMenu` one, and in particular
        # `#editing_body?` gets no arm for it: the keyboard was never in
        # the body. See `app_theme_editor.cr`.
        ThemeEditor
        # The key bindings view (plan 1501 slice 3-2), opened from Settings'
        # "Key bindings..." row and floating over the tree, the theme
        # editor's shape. See `app_key_bindings.cr`.
        KeyBindings
        # Find-as-you-type (Ctrl/Cmd+F, mockup rev 2 frame 4). *Not* a
        # modal overlay over the tree: it takes the outline column's
        # contents rather than floating above them, and is a place the
        # keyboard can genuinely be -- which is why it is the case the
        # footer's `find` chip exists for (`app_footer.cr`'s
        # `#mode_chip`, which had already reserved it), while every
        # overlay falls to `nav` except `SpellMenu`, which opens over the
        # body and reads `src`. Leaves by the `"escape"` action.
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
        # `@context`. Since #495 (ADR-0041) it is a virtual note, held as
        # a reference and drawn in the body pane, and this mode says that
        # reference has the keys (`#show_reference!`, `app_tasks.cr`).
        # The tree stays in the outline column beside it.
        # Why: docs/design/app/header-and-mode.md#tasks-was-a-column
        #
        # Its own footer chip, like `Find`'s and for the same reason:
        # this is a place the keyboard genuinely is, not an overlay over
        # the tree. `#editing_body?` gets no arm for it -- the keyboard
        # was never in the body. `"escape"` hides the reference
        # (`#hide_reference!`), which stays held (#497), and leaves to
        # `Tree`.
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
        # never in the body), it leaves by the `"escape"` action, and
        # `#mode_answer` answers its kit panel.
        #
        # Opened by `#open_conflicts!`: after a drain that queued
        # conflicts (`app_merge_preview.cr`), and from the File menu's
        # `Resolve conflicts (N)` row, which is there only while the
        # queue is non-empty (#230). See `app_conflicts.cr`.
        # Why: docs/design/app/header-and-mode.md#conflicts-no-menu-row
        Conflicts
        # ADR-0027 (#215): the editable three-way diff a `Conflicts` row's
        # "Edit..." button opens on the one conflict currently on screen.
        # Same modal-overlay shape as `Conflicts` itself -- `#mode_answer`
        # answers its kit panel, `#editing_body?` gets no arm -- but it
        # leaves back to `Conflicts`, not to `Tree`, because confirming
        # or cancelling an edit is answering *one row* of a queue that is
        # still open, not leaving the resolver. See `app_merge_editor.cr`.
        MergeEditor
        # The proposal pane (plan 280, MR-PANE, note 1068; REVIEW 1045 and
        # REVIEW 2332): open proposals and the arrivals they replaced, each
        # item answered with Mine, Theirs or Edit..., and each answer
        # undone one at a time (ADR-0071). It takes the body and the
        # CONTEXT column; the tree and the footer stay. See
        # `app_proposals.cr`.
        Proposals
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
        # Plan 418 slice 1b: an SVG just attached names local pictures,
        # and this panel offers to copy them in as attachments (frame
        # 1b-1). See `app_svg_offer.cr`.
        SvgOffer
        # Plan 1591: a PlantUML diagram at its natural size, opened by a
        # click on the fitted one (REVIEW 2157 H). See `app_puml.cr`.
        PumlView
        # Plan 280, ORPHANFORKS: the forks this notebook holds for a phone,
        # from the File menu, each with a Forget (REVIEW 1589). See
        # `app_held_forks.cr`.
        HeldForks
        # The personal dictionary's word list (#252): what this `.burl`
        # has learned, and the only place a word can be taken back out.
        # It is not an overlay -- it replaces the outline column's
        # contents exactly as `Find` does (`#draw_tree_pane`), and it is
        # a mode at all rather than a row in the tree because the tree
        # is notes, a table of words is not a note, and it must never
        # become one.
        #
        # Its own footer chip, like `Find`'s and `Tasks`' and for their
        # reason: this is a place the keyboard genuinely is.
        # `#editing_body?` gets no arm -- the keyboard was never in the
        # body -- and `"escape"`
        # gets one line, `#disarm_dictionary!`, which is the only thing
        # the panel holds that is not rebuilt on the way *in*.
        # `app_dictionary.cr` argues the shape out against the three
        # smaller surfaces #252 names.
        Dictionary
        # Ticket #338: the three-way for **one line**, opened by clicking
        # that line's mark in the body editor's gutter.
        #
        # An overlay like `Conflicts` and unlike `Dictionary` --
        # `#mode_answer` answers its kit panel -- but anchored under its
        # own mark rather than centred on the window, so the surrounding
        # text stays visible.
        # Why: docs/design/app/header-and-mode.md#line-conflict-anchored
        #
        # `#editing_body?` **does** get an arm, and it is `SpellMenu`'s
        # rather than `Conflicts`': this panel is opened from inside the
        # buffer and floats over it, so the caret has not gone anywhere
        # and neither has the editor's rendering.
        # Why: docs/design/app/header-and-mode.md#line-conflict-editing-body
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
        # fresh every time the row opens it (`app_actions_modes.cr`), so there
        # is nothing in the panel that is only true while it is open.
        # See `app_help.cr`.
        Help
        # The session's footer notices, newest first, shown from the File
        # menu's "Notices" row (plan 285 SLICE 4, REVIEW 1751). A modal
        # overlay taking `Help`'s shape whole: `#editing_body?` and
        # `mode_chip` get no arm, it leaves by `"escape"`, and `#mode_answer`
        # answers `@notices_panel`, rebuilt from the log every time the row
        # opens it (`app_notices.cr`).
        Notices
        # Ticket #394: the panel `"Serve..."` opens -- the passphrase-and-
        # fingerprint display, the "reach the LAN" checkbox, and the
        # Start/Stop button for `Burl::Serve::Host`. A modal overlay over
        # the tree, taking the `Help`/`ThemeEditor` shape whole:
        # `#editing_body?` gets no arm (the keyboard was never in the
        # body), it leaves by the `"escape"` action, and `#mode_answer`
        # answers its kit panel.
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
        # keyboard was never in the body), it leaves by the `"escape"`
        # action, `#mode_answer` answers its kit panel, and -- unlike
        # `Serve` -- **nothing it starts outlives it**, because this
        # panel starts nothing. It writes `settings.json` and reads
        # `Burl::Trace.tracer.health`; installing a tracer is an entry
        # point's job (`Burl::Trace`'s own header). See `app_tracing.cr`.
        Tracing
        # Plan 411 ID1-ROOT: the identity walkthrough the Settings rows'
        # "set up...", "change..." and "pin..." open. `Tracing`'s shape: a
        # modal overlay that leaves by `"escape"` and starts nothing that
        # outlives it. See `app_identity.cr`.
        Identity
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

      # Pixels the pointer may wander from its mouse-down point and still
      # be a click, since no ordinary click lands on the pixel it pressed.
      # On a tree row it is `RaylibWidgets::HoldToDrag`'s slop (Open 365):
      # leaving it before the hold makes the press a click, and leaving it
      # after the lift starts the drag. The body's selection and the
      # matrix still read it as a plain movement threshold.
      DRAG_THRESHOLD_PX = 4
      # How far a row a hold has lifted rises above its slot (Open 365,
      # frame 2 on note 271: "raised 2 px", approved as drawn).
      LIFT_PX = 2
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
      # The selection band was a constant here, `HIGHLIGHT`, a fixed
      # SKYBLUE. Since plan 1857's theme item 5d (A) it is
      # `Chrome.selection`, the scheme's base02, which `Theme::BURL`
      # holds as that same SKYBLUE. What drew the old constant and is
      # not a selection kept it as `Chrome.accent`.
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
      # colour from `Chrome.selection` on purpose -- a filled band
      # already means "this is the selection," and the dragged row stays
      # selected throughout the drag, so the drop target needs its own
      # visual language rather than reusing that one for a different fact.
      DRAG_LINE = Raylib::BLUE

      # The four faces every `#draw_text`/`#measure_text` renders with
      # (#64, #96), assigned by `ui.cr` once the window exists, and the
      # one `RaylibCompose::FaceSet` that pairs each with its caches. The
      # set says why they are settable and why no member is ever a font
      # that cannot draw.
      delegate :font, :font=, :bold_font, :bold_font=, :oblique_font, :oblique_font=,
        :bold_oblique_font, :bold_oblique_font=, to: @faces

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
      # (through `#leave_frame_loop?`). Deliberately
      # a flag rather than a `Raylib.close_window` call from inside the
      # menu: that is a mid-frame call into GLFW state the frame loop
      # around it does not expect to have been torn down.
      getter? quit_requested : Bool = false

      # The frame loop's exit test (plan 285, note 400): a way out was
      # asked for, and what quitting keeps is in the file
      # (`#ready_to_quit?`). The window's X is latched into
      # `@window_closed` because raylib reports it for one poll only: its
      # `PollInputEvents` copies GLFW's close flag and then resets it. So
      # a loop that kept running past an X would otherwise forget it. Its
      # own ivar rather than `@quit_requested`, which the File menu writes:
      # app state has one writing file (`burl-seams`).
      def leave_frame_loop?(close_pressed : Bool) : Bool
        @window_closed = true if close_pressed
        # Plan 196 S3-5 (P3b): a quit waits for every export, running and
        # queued, and the save zone says "finishing ..., then quitting".
        (@quit_requested || @window_closed) && !exports_pending? && !held_after_exports? && ready_to_quit? &&
          # Plan 2623 slice 4: up to 5 s for changes waiting on the lock.
          !quit_waits_for_answer? && queue_lets_close?(close_pressed)
      end

      @window_closed = false

      # Takes the window's X back (`#refuse_quit_once!`, plan 285,
      # NEWERQUITLOSS-R2). Here because `@window_closed` is written only
      # in this file (`checks.burl-seams`).
      private def withdraw_window_close! : Nil
        @window_closed = false
      end

      # Text typed after Stay in the leave box is kept by the next quit too.
      # Here because `@quit_kept` is written only in this file.
      private def keep_again_at_next_quit! : Nil
        @quit_kept = false
      end

      # Set by `#open_database!` when it is asked for the notebook already
      # open, and taken once a frame by `ui.cr`, which raises the window
      # there as it does for a handoff's `open`: raylib is not reentrant,
      # so nothing mid-frame calls into the window.
      @raise_requested = false

      def take_raise_request! : Bool
        requested = @raise_requested
        @raise_requested = false
        requested
      end

      # Layout, recomputed every frame by `#update` -- `app_draw.cr` and
      # `app_manifest.cr` both read these afterwards, so they have to be
      # instance state, not method-locals of `#update` itself.
      getter frame : Int32 = 0
      # Times this frame's phases, and reports a slow one (`FrameTrace`).
      # `ui.cr` times the phases outside `#update`.
      getter frame_trace : FrameTrace = FrameTrace.new
      # What each redraw painted with a shader, and whether an animation
      # is due its next frame (plan 186). `Composite` asks it; the draw
      # path records into it.
      getter animation_gate : AnimationGate = AnimationGate.new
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
      # Whether the window was maximised on the last frame it was
      # visible (Open 359). Nil until the first such frame. Sampled
      # beside `@restored_window_size`, and for its reason: the window
      # is still up when `#shutdown!` runs, but a minimised one no longer
      # says reliably what it was.
      @window_was_maximized : Bool? = nil
      # The state `ui.cr` asked the window to open in: the stored size
      # after the monitor clamp, and the stored maximised flag. What
      # `#remember_window_size!` measures "did the person change it"
      # against -- the request rather than the first frame, because a
      # maximise is asynchronous and the first frame may predate it.
      @window_opened_as : { {Int32, Int32}, Bool }? = nil

      def window_opened_as!(size : {Int32, Int32}, maximized : Bool) : Nil
        @window_opened_as = {size, maximized}
      end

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
      @actions : RaylibCompose::ActionTable

      def initialize(@notes : Notes, @db : Database)
        @faces = RaylibCompose::FaceSet.new(Fonts::TEXT_SPACING)
        # Key repeat's whole state (ticket #32); `RaylibWidgets::KeyRepeat`
        # says why burl rolls its own.
        @key_repeat = RaylibWidgets::KeyRepeat.new
        # The rename field's whole state (#188). A `LineEdit`, not the
        # `String` plus select-all `Bool` this used to be, and not the C
        # `Bytes` buffer it was before that: the text, the caret and the
        # anchor are one object, and `RENAME_MAX_CHARS` is a property of
        # it rather than a check each of its three writers remembered
        # separately.
        @rename_field = RaylibWidgets::LineEdit.new(max_chars: RENAME_MAX_CHARS)
        # `#double_click?`'s memory; the gesture's reasoning is in
        # `RaylibWidgets::DoubleClick`.
        @double_click = RaylibWidgets::DoubleClick.new
        # Press and hold before a tree drag (Open 365); the gesture's
        # reasoning is in `RaylibWidgets::HoldToDrag`.
        @tree_hold = RaylibWidgets::HoldToDrag.new(slop_px: DRAG_THRESHOLD_PX)

        # --- placeholders, immediately replaced by `reset_to!` below ---
        #
        # Everything derived from a `Notes`+`Database` pair is built by
        # `#reset_to!`, which runs again whenever the App comes to look at
        # another database. Crystal rejects indirect initialization, so each
        # of those ivars is also assigned here.
        # Why: docs/design/app/initialize-and-reset.md#placeholders
        #
        # So these are deliberately the emptiest possible values rather
        # than a second copy of the real construction: `reset_to!` on the
        # last line of this method replaces every one of them, and a real
        # duplicate is exactly what would drift out of step with it later.
        @tree = RaylibWidgets::TreeView(Note).new([] of Note)
        @ctl = EditController.new(@notes, @tree)
        # #507: the saved-view band is the second projection of the query
        # the tree is the first projection of, so every verb that changes
        # the set of notes rebuilds both, through `EditController#refresh`
        # -- the one place all of them funnel through, undo and redo
        # included.
        # Why: docs/design/app/initialize-and-reset.md#notes-changed-seam
        @ctl.on_notes_changed = -> { seed_smart_views! }
        # #538: an undo of the archive gesture acknowledges itself --
        # `un-archived "Foo"` -- so a person knows the key landed. Wired
        # at BOTH construction sites, here and in `#reset_to!`: a reporter
        # set in only one goes missing after opening a second database.
        # Why: docs/design/app/initialize-and-reset.md#archive-undone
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
        @body_scroll = BodyScroll.new
        @drawn_rows = [] of DrawnRow
        # Where `#draw_drag_target` actually put the drop visual this
        # frame, as `{row index, y}` -- the outlined parent and the
        # insertion line, `nil` on a frame that drew neither (#508).
        #
        # The *drawn* position rather than the target the model resolved,
        # and that distinction is the only reason these exist.
        # A field reporting what the app *meant* could not catch a drawing a
        # band off the row it resolved. `matrix_drag` is deliberately the
        # other way round (`#matrix_drag_summary`, app_matrix.cr).
        # Why: docs/design/app/initialize-and-reset.md#drag-target-drawn
        @drag_target_parent = nil.as(Tuple(Int32, Int32)?)
        @drag_target_line = nil.as(Tuple(Int32, Int32, Int32, Int32)?)
        # Where the pointer is during a tree drag, for the raised copy
        # that follows it (`#draw_drag_copy`); nil outside a drag.
        @drag_pointer = nil.as(Tuple(Int32, Int32)?)
        # Where in its row the press that started a tree drag landed, as
        # `{x, y}` from the band's top-left -- the grab point the carried
        # copy keeps under the pointer (`#draw_drag_copy`).
        @drag_grab = {0, 0}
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
        @virtual_memo = nil.as({Tuple(UInt64, String?, Int32, Int32, UInt64, Bool, Int32, Array(Int32), String, Int32, Int32, String), Array(StyledLine)}?)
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
        # becomes non-nil once a hold has lifted the row and the pointer
        # has then moved past `DRAG_THRESHOLD_PX` (`@tree_hold`, Open 365),
        # which is what distinguishes an in-progress drag from an ordinary
        # click still being decided.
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
        # initialization, and this `initialize` assigns the body's ivars.
        @body_word_selected = false

        # ...and did it land on the rich-text toolbar (#98)? The same
        # latch one gesture over: the frames after a press on the strip
        # reach the caret block, whose drag path must not move the
        # selection's active end.
        # Why: docs/design/app/initialize-and-reset.md#toolbar-press
        #
        # Written on the press and cleared when the button comes back
        # up, so it answers "did this gesture start on the toolbar",
        # not "is the pointer over the toolbar" -- a sweep that starts
        # in the text and wanders up onto the strip is still a drag.
        @body_toolbar_press = false

        # App-level preferences (`Settings`) -- loaded once
        # at startup and saved back immediately on every change (a JSON
        # file this small doesn't need the body editor's debounce), not
        # per `.burl` file (see `Settings`'s own comment for why).
        @settings = Settings.load
        # Your own keys over the default table (plan 1501 slice 3-1).
        rebuild_keymap!
        wire_settings_refusal!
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
        # A first-draw mark left by a burl that died drawing a shader stops
        # that shader in its file before anything can draw it again (plan
        # 411, REVIEW 2247 item 4 A). Read once, here, where the store is.
        FirstDraw.recover!(@shader_trust, @shader_trust_path)
        @first_draw = FirstDraw.new(@shader_trust_path)
        # Per-database, recomputed by `#reset_to!`. Given values here
        # because Crystal rejects indirect initialization, and given the
        # *safe* values: no shaders known, nothing trusted. If
        # `#refresh_shader_trust!` ever failed to run, this is the state
        # it would be failing into, and it is the state where nothing
        # executes.
        @shader_count = 0
        @shader_digest = nil.as(String?)
        # Each shader's answer (`ShaderGate`, SHADER-TRUST): none known, so
        # none draws.
        @shader_verdicts = {} of String => ShaderGate::Verdict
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
        # because everything that draws a glyph reaches it directly. An id
        # `Theme.find?` does not know falls back to burl's own rather than
        # raising, matching what `Settings#theme_index` shows in the dropdown
        # for it; `#settings_theme` (app_theme_editor.cr) is that resolution,
        # and rebuilds `"custom"` from its stored hex strings.
        # Why: docs/design/app/initialize-and-reset.md#palette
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
        # afterwards because the theme may be one of them -- the
        # `Palette.current` above chose a scheme off settings.json alone.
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
        # strand it out of range. Written only on the update side, by
        # `#set_settings_scroll!` and `#update_settings_scroll`'s reset
        # (app_settings.cr), which is what makes the offset a frame uses
        # fixed before that frame is drawn -- see `Overlay::Scroll` for
        # why that matters.
        @settings_scroll_row = 0
        # The theme editor's two pieces of state (#166): which of the
        # `Theme::SLOT_COUNT` slots is selected, and what is in the hex
        # field.
        #
        # Here rather than declared with a default in `app_theme_editor.cr`,
        # beside the settings panel's own. Either satisfies Crystal's rule
        # against indirect initialization.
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
        # opens *upward* from the footer, so `#open_menu_with` has to know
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
        # tree/body panes' scroll position.
        # Why: docs/design/app/initialize-and-reset.md#splitter-first-frame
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
        # and `#drive_context_divider!` feeds it `@window_w - mouse_x`
        # rather than `mouse_x`.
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

        # Two-tier autosave. The body tier flushes the `TextEditor` buffer
        # into `Notes#set_body` -- one `UPDATE`, WAL-protected the instant it
        # runs -- so an edit is durable without leaving the editor. The tail
        # tier drives `Database#save`, which is O(every note): it keeps the
        # derived tail fresh and bounds WAL growth, and WAL, not `#save`, is
        # what makes a committed write crash-safe.
        #
        # Only the tail tier's ceiling is a preference
        # (`Settings#autosave_interval_seconds`): `Database#save` is what
        # "autosave" means to someone watching a file, and the body flush is
        # not something a preference should push out to minutes.
        # Why: docs/design/app/initialize-and-reset.md#two-tier-autosave
        @body_autosaver = Autosaver.new(idle_seconds: 1.5, max_interval_seconds: 15.0)
        @tail_autosaver = Autosaver.new(idle_seconds: 5.0,
          max_interval_seconds: @settings.autosave_interval_seconds.to_f64)

        # The pane geometry, given real values here rather than left at
        # the getters' zeros until the first `#update`, because
        # `#in_body_pane?` has an upper bound and `#run_script`
        # hit-tests against it *before* any frame has run. It is the layout
        # `#recompute_layout!` runs, from the divider's starting position.
        # Why: docs/design/app/initialize-and-reset.md#pane-geometry
        apply_pane_row!(INITIAL_TREE_PANE_WIDTH)
        @backlinks = [] of Note
        @drawn_backlinks = [] of String
        # D7's other half of the same pair. `@links_out` is the resolved
        # edges (`Notes#links_out`); `@dangling_links` is the link
        # *text* that names no note -- unknowable from the `links` table,
        # since an unresolved link has no row to be. `@links_out` is
        # refreshed per frame beside `@backlinks`; `@dangling_links` whenever
        # the body is loaded or written (`#refresh_dangling_links!`).
        @links_out = [] of Note
        @dangling_links = [] of DanglingLink
        @drawn_links_out = [] of String
        @drawn_guidance_rows = [] of String
        # What `#navigate_back!` unwinds: note ids, pushed by every
        # link follow. Not a general undo of the selection -- arrowing
        # around the tree pushes nothing, because "back" after a *jump*
        # is the only case where the user cannot see where they came
        # from.
        @nav_history = [] of NavEntry
        @attachment_store = Attachments.new(@db.db)
        @attachments = [] of Attachment
        @drawn_attachments = [] of DrawnAttachment

        # Footer state. The three text fields are recorded through
        # `#footer_drawn` (app_footer.cr) as the footer draws them, and read
        # back by `#write_manifest`, the same "ground truth of what was actually
        # drawn" contract `@drawn_rows` follows -- a manifest that
        # recomputed them would be free to disagree with the pixels.
        @db_file_size = nil.as(Int64?)
        @last_db_file_size = nil.as(Int64?)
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
        @write_refused_since = nil
        clear_sign_refusal!
        @write_retry_frame = 0
        @footer_file_text = ""
        @footer_save_text = ""
        @footer_chip = Footer::NAV

        # The accelerator modifier -- Ctrl everywhere, and Command as
        # well on macOS (ticket #118).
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
        # No character can leak past this: GLFW fires its character callback
        # only for a "plain" keypress, so the `else` branches that drain
        # `GetCharPressed` cannot receive a chord's letter and no defensive
        # drain is needed here.
        # Why: docs/design/app/initialize-and-reset.md#accel-history
        @accel_down = -> {
          {% if flag?(:darwin) %}
            return true if Raylib::KeyboardKey::LeftSuper.down? ||
                           Raylib::KeyboardKey::RightSuper.down?
          {% end %}
          Raylib::KeyboardKey::LeftControl.down? || Raylib::KeyboardKey::RightControl.down?
        }
        @shift_down = -> { Raylib::KeyboardKey::LeftShift.down? || Raylib::KeyboardKey::RightShift.down? }
        # `@alt_held_by_script` is the `alt-down` / `alt-up` steps: a
        # script presses no keys, and the File menu's chord column is
        # drawn only while this reads true.
        @alt_down = -> { @alt_held_by_script || Raylib::KeyboardKey::LeftAlt.down? || Raylib::KeyboardKey::RightAlt.down? }
        # `#import_pick_actions` (#520 S3) are the picker's own names,
        # kept beside the picker rather than in `#build_actions`' table --
        # the direction Paul chose for that table on 2026-09-22.
        @actions = build_actions.merge!(import_pick_actions).merge!(svg_offer_actions).merge!(puml_view_actions).merge!(held_forks_actions).merge!(read_actions)

        reset_to!(@notes, @db)
      end

      # (Re)builds everything that is a function of one `Notes`+`Database`
      # pair. Called from `#initialize` and from every way an App comes to
      # be looking at another database -- `#open_database!`,
      # `#new_database!`, the `"new-empty-database"` action
      # (`app_actions_file.cr`) and the reload after a merge
      # (`app_merge_preview.cr`) -- deliberately sharing one implementation
      # so "open a different file" and "start up against a file" cannot
      # diverge.
      #
      # What is *not* here is as deliberate: `@settings`, both splitters,
      # `@faces`, the shader trust store and cache, the action table and the
      # two autosavers all outlive a database swap, because none of them
      # describe the document. The autosavers are reset rather than
      # replaced (`#saved` clears the dirty flag and the timers) -- a
      # pending "this needs saving" from
      # the file just closed must not survive into the new one, where it
      # would trigger a `Database#save` of something nothing had edited.
      private def reset_to!(notes : Notes, db : Database) : Nil
        # From here to `#end_notebook_swap!`, an error ends the process
        # rather than being survived (`app_action_rescue.cr`). Every call
        # between `@db = db` and `@tree` must stay read-only: a refused
        # write there reaches ui.cr's refusal arms, which survive it with
        # `@db` and `@tree` naming different notebooks.
        begin_notebook_swap!
        # Another notebook: the remark drafts belong to this one, and are
        # kept under its name before it goes (BUG KEEPEDITS). A reset to the
        # same notebook keeps them, as its lines are the same lines.
        leave_remark_drafts! unless db.path == @db.path
        # The footer's message was about the notebook going: an attach, a
        # drop, a copied link, a refusal. It would otherwise stay up in the
        # next one for the rest of its 150 frames (plan 285, FOOTERSWITCH).
        # A reset to the same notebook (startup, a merge's Apply) keeps it,
        # since a message said around that reset is about this file. So
        # does a switch whose own guidance leave kept the text this frame:
        # that line says where the text went, and is the one thing on
        # screen that does (J1's rule, `#guidance_kept_this_frame?`).
        clear_status! unless db.path == @db.path || guidance_kept_this_frame?
        forget_queued_todo_lines! unless db.path == @db.path
        forget_kept_offers! unless db.path == @db.path
        # The kept sentence was about the notebook going (WLOG-8).
        forget_kept!
        # ADR-0074: the outgoing notebook's queue file stays for its next
        # open. It closed already, and detaching touches only the file.
        detach_queue!(@db)
        forget_recipes!(db)
        @notes = notes
        @db = db
        attach_queue!(db)
        # Plan 247, COMPACTMCP: a burl-mcp elsewhere does not compact a
        # notebook a window has open. Takes a flock, not the file; never raises.
        db.hold_interactive!
        @animation_gate.composition.all_on! # a shader name is per file (plan 186 RV4)
        restart_animation_measure!          # nor are its frames this one's cost (RV2)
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
        # The Deleted row shows only while something is in it (REVIEW 2078
        # Q3). Emptying it leaves the section note in the file, so the
        # tree is what hides it.
        @tree.hide_while_empty { |note| Burl::Deleted.section?(note) }
        @ctl = EditController.new(notes, @tree)
        # As in `#initialize`: both projections, one seam.
        @ctl.on_notes_changed = -> { seed_smart_views! }
        # As in `#initialize` (#538): the archive undo's reporter.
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
        # Nor does the identity dialog keep anything of the notebook going:
        # its lists, a passphrase, or a press half made (`#identity_reset!`).
        identity_reset!
        @body_editor = RaylibWidgets::TextEditor.new
        @body_base = [] of Blocks::Block
        @body_entry_text = {} of String => String
        @body_note_id = nil
        @body_format = nil
        @body_extension = nil
        @body_view = nil
        # The open note's dwell with it: the next file's note 1 is not this
        # one's, and arriving at it must start from nothing (burl-ff).
        @seen_dwell.reset!
        # The bell's counts and its per-note memo are the old file's.
        forget_bell!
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
        @tree_hold.cancel
        @drag_pointer = nil
        @tree_scroll = RaylibWidgets::Scrollbar.new
        @body_scroll = BodyScroll.new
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
        # longer open would describe a file nobody is looking at.
        @search_result_query = nil
        # The vocabulary is the closed file's; the field and its offer
        # go with it.
        close_search_filter!
        @search_vocabulary = [] of Burl::Search::Vocabulary::Entry
        @results_rows = [] of SearchResults::Row
        @results_last = nil
        @results_dropped = nil
        # The words belong to the file that was just closed -- the same
        # rule `@dictionary` itself follows at the top of this method, where it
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
        # `#disarm_attachment!` below; with `@dictionary_armed` above, this
        # method clears all three of the app's arms.
        # Why: docs/design/app/initialize-and-reset.md#armed-archive-enumeration
        #
        # `initialize` needs no such line: `@armed_archive` is declared
        # with a default in `app_archive_gesture.cr`. This method is the
        # one that re-enters a constructed app.
        disarm_archive!
        disarm_delete!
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
        clear_stamp_state!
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
        forget_links_out_dangling!
        @drawn_links_out.clear
        @drawn_guidance_rows.clear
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
        reset_svgs!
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
        @db_data_version = db.observed_version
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
        @write_refused_since = nil
        clear_sign_refusal!
        @write_retry_frame = 0
        # ...and the held-open count and probe (plan note 284, slice 4),
        # which describe the file being left as much as these do.
        reset_held_state!
        # ...and whether that file was replaced on disk.
        reset_replaced_state!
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
        end_notebook_swap!
        # Plan 430 RECIPE-TIMERS T2: what the timer ran while burl was closed.
        say_recipe_timer_on_open!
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
      # This runs on every launch and every database swap, so a read-only
      # or full config directory must not be able to stop burl opening a
      # file. It cannot: `Settings#save` rescues its own failure and says
      # so on stderr.
      private def record_recent_database! : Nil
        return unless db_on_disk?
        @settings.record_recent!(@db.path)
        @settings.save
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
      def open_database!(path : String, outgoing_save_optional : Bool = false) : Nil
        # Not while the open notebook is away from its path (BUG AWAYREADERS):
        # File > Open, Open recent and New all arrive here. Save As does not
        # reach it while away, because its copy is refused first.
        return if refuse_while_away!
        # Nor while it is replaced on disk with text a keep cannot write.
        return if refuse_switch_while_replaced! || refuse_switch_losing_drafts! # rule:switchkeep-open
        # An export still running holds this switch until the whole queue
        # has landed, as a quit waits (Paul, 2026-10-14; plan 196 S3). Even
        # for the file already open: the queued open supersedes a pending
        # Save As switch, and the footer says it waits
        # (`export-saveas-then-open`, `export-switch-held`).
        return if switch_waits_for_exports?(path) { open_database!(path, outgoing_save_optional) }
        # The file this connection holds, by any name for it: show it
        # rather than reopen it, as a Linux handoff's `open` does
        # (`ui.cr`). Reopening opened a second connection and reset the
        # window to it, and on macOS a Finder or Dock open of the same
        # file comes here (plan 285 backlog). `#holds?`, not
        # `#this_file?`: a file moved onto this path since the open is a
        # different file, and reopening is how it gets loaded.
        #
        # A show writes nothing and leaves the mode alone: it can arrive
        # from any mode (a macOS open, a deferred switch), and must not
        # take the person out of an editor. A caller that took a menu or
        # panel down puts its own mode back (`#open_recent!`,
        # `#activate_browser_selection`).
        if @db.holds?(path)
          @raise_requested = true
          return
        end
        return if ask_before_new? { open_database!(path, outgoing_save_optional) }
        # The guidance box is written before the swap, which resets the
        # mode, and a refused leave keeps it and opens nothing (plan 285,
        # GUIDEHIDESTRAND). The body is flushed below; guidance never was.
        return unless guidance_editor_left?(arrival: true)
        # Waits for the lock, as before the frame's scope existed (plan
        # 285, lane-busywrites). **The outgoing save comes first** (plan
        # 285 (e), lane-busy2): it used to follow the open, so a save the
        # lock still refused left the new file's connection open with
        # nothing to close it (probe P4: four descriptors on the target).
        # Saved first, a refusal leaves nothing behind. A target that will
        # not open still fails after a save, which is what an autosave
        # would have done anyway.
        waiting_for_lock do
          # Its one write holds what the save below would checkpoint.
          recipe_leave_whole!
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
          # The outgoing file gets the same treatment `#shutdown!` gives it
          # -- the lean tail is derived from the notes and would otherwise
          # be left stale on disk (ADR-0011) just because the user switched
          # files instead of quitting. Not when the outgoing file is itself
          # held: `#save` refuses there (`#close_database!`'s own guard).
          if dirty_needs_save? && !held_elsewhere? && !damaged? && !unwritable_on_disk?
            begin
              @db.save
            rescue ex : Burl::WriteRefused | Burl::Database::CheckpointBusy
              # Save As's switch (`outgoing_save_optional`): what is owed
              # is already committed, so the switch goes on and home's tail
              # is rewritten at its next save.
              raise ex unless outgoing_save_optional
            end
          end
          # A file another process is writing opens read-only at once, as a
          # launch does, instead of freezing this window for
          # `BUSY_TIMEOUT_MS` and refusing (plan note 284, slice 4; Paul's
          # P1). One held file cannot be held -- older than this build -- and
          # raises `Database::HeldBehind` at once; each caller says so.
          opened = Burl::Database.open_or_hold(path, wait_when_behind: false)
          # ADR-0070, WLOG-4: as at start, before the first frame on it.
          Burl::WriteLog.replay!(opened.db)
          # #394: a `Burl::Serve::Host` was constructed against *this*
          # `@db` and its background fiber reads it on every request. `@db`
          # is about to become a different object below, and a request that
          # lands after `@db.close` but before the reassignment would be
          # publishing a snapshot of a closed connection. Stopped here,
          # before the close, on `#shutdown!`'s own ordering.
          stop_serving!
          begin_notebook_swap!
          @db.close
          reset_to!(Notes.new(opened.db), opened)
        end
      end

      # Creates a brand-new `.burl` at `path` and switches to it -- the
      # system menu's "New database..." landing point, and the other half
      # of the pair `#open_database!` above is one of.
      #
      # Same ordering, for the same reason: the outgoing save first, then
      # `Database.create`, so a refused save leaves no new file on disk
      # (plan 285 (e), lane-busy2; probe P4 found New's file left behind),
      # and a path that already exists or a directory that cannot be
      # written raises with the person's own database still open behind
      # the panel's message (`app_file_menu.cr`).
      #
      # No in-memory or path-less database anywhere in this: `Database`
      # has exactly two constructors and both take a real path
      # (`backend/src/burl/database.cr`), so "new" means "a new file on
      # disk", chosen the same way an existing one is.
      def new_database!(path : String) : Nil
        # Not while the open notebook is away from its path, as
        # `#open_database!` refuses (BUG AWAYREADERS).
        return if refuse_while_away!
        return if refuse_switch_while_replaced! || refuse_switch_losing_drafts! # rule:switchkeep-new
        # Waits for running exports, as `#open_database!` does.
        return if switch_waits_for_exports?(path) { new_database!(path) }
        return if ask_before_new? { new_database!(path) }
        # Waits for the lock, as before the frame's scope existed (plan
        # 285, lane-busywrites).
        waiting_for_lock do
          recipe_leave_whole!
          flush_body! if @body_autosaver.dirty?
          @db.save if dirty_needs_save?
          created = Burl::Database.create(path)
          # #394, `#open_database!`'s own reason: whatever `@db` used to be
          # is about to stop existing, and a `Burl::Serve::Host` bound to it
          # must stop before that happens rather than after.
          stop_serving!
          begin_notebook_swap!
          @db.close
          reset_to!(Notes.new(created.db), created)
        end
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
        # Nothing at the notebook's path (burl-fb's ruling on burl-ff's pass,
        # BUG KEEPEDITS): Ctrl+S opens nothing and says the away line again,
        # which names the one thing that fixes it. Ahead of the flush, whose
        # refusal reached the rescue below and said "another program is
        # writing", and of `#db_on_disk?`, which is false while away and
        # opened Save As -- whose open then met the refused switch. What
        # was typed is kept in the away file as a refused flush keeps it.
        return if refuse_while_away!
        # Plan SAVEKEEPS: Ctrl+S tries a rename that failed again, and
        # nothing is saved while its title is only in the field.
        return commit_rename! if @mode.rename? && @save_failure
        return if whole_writing? && say_recipe_blocks!("save")
        # The one flush that asks a silent agent again (F2; `#sign_paused?`).
        clear_sign_refusal!
        raise_armed_save_fault!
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
        save_landed!
        @tail_autosaver.saved
        @saving = false
        @write_refusals = 0
        @write_refused_since = nil
        clear_sign_refusal!
        retract_refusal!("save")
      rescue ex : SQLite3::Exception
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
        return refuse_write!("save", cause: ex) if save_refusal?(ex)
        raise ex if @notebook_swap_unfinished
        save_failed!(ex)
      rescue ex
        raise ex if @notebook_swap_unfinished || loop_refusal?(ex)
        save_failed!(ex)
      end

      # While nothing is at the notebook's path, a save, a switch to
      # another file or a new notebook is refused: what was typed is kept
      # in the away file, as a refused flush keeps it, and the away line is
      # said again. Answers whether it refused. A switch has to ask before
      # its outgoing save, which a clean body skips (`#dirty_needs_save?`),
      # so with nothing typed the window used to switch away silently
      # (plan 285, BUG AWAYREADERS).
      private def refuse_while_away! : Bool
        return false unless notebook_away?
        keep_away_edits!
        say_refusal!(Footer::NOT_AT_PATH)
        true
      end

      # `could not save - another program is writing`, in the footer's
      # transient zone and in the error ink, as every refused write is
      # (plan 285; Paul, 2026-10-07: "one ink for every refused write").
      # A refused Ctrl+S or conflict answer is a deliberate act that
      # produced nothing, on a screen where nothing else changed to show
      # it (#313). The two autosaves say nothing when refused;
      # `App::WRITE_RETRY_FRAMES_MIN` gives the reason.
      private def refuse_write!(verb : String, hint : String? = nil, cause : Exception? = nil) : Nil
        # A refusal to sign is not another program writing (plan 411,
        # ID1-ROOT): the footer says what to run instead, for as long as it
        # lasts (`#sign_refusal_text`).
        return if note_sign_refusal!(cause)
        return if say_recipe_blocks!("make that change")
        say_refusal!(Footer.write_refused(verb, hint))
      end

      # A write that lands takes back the refusal `#refuse_write!` said for
      # the same verb. Without this, a Ctrl+S that saves after a refused
      # one leaves "could not save" up, in the error ink, beside the save
      # zone's "saved" (burl-ff F2). Only that exact refusal is cleared: a
      # message said since, by this write or another, stays.
      private def retract_refusal!(verb : String, hint : String? = nil) : Nil
        refusal = Footer.write_refused(verb, hint)
        clear_status! if @link_status == refusal && link_status_refusal == refusal
      end

      # A person's write, named (plan 285, lane-busywrites, 2026-10-07):
      # refused by another connection's lock -- at once, under the frame's
      # scope -- it says `could not <verb> - another program is writing`
      # instead of reaching ui.cr's backstop with nothing to say. False
      # when refused, and the refusal is taken back when it lands. Every
      # write a gesture makes is one atomic `WriteTransaction` or a path
      # the audit (note 404) made wait, so a refusal here has changed
      # nothing.
      private def refusing(verb : String, hint : String? = nil, &) : Bool
        yield
        retract_refusal!(verb, hint)
        true
      rescue ex : Burl::Verbs::Refused
        # A verb's refusal is a reason written for a person (a recipe run's
        # undo refusing because a note changed since, plan 430 slice 3).
        say_status!(ex.message || verb)
        false
      rescue ex : Burl::AcceptSignature::NoKey
        # This computer's key could not be read or made, so nothing was
        # recorded. The message says so and names the file.
        say_status!(ex.message || verb)
        false
      rescue ex : Burl::WriteRefused | Burl::Database::CheckpointBusy
        refuse_write!(verb, hint, cause: ex)
        false
      end

      # What ui.cr's backstop says for a title that folds to nothing
      # (plan 285, BUG NULTITLE). Nothing was written.
      def note_title_refused! : Nil
        say_refusal!(Footer::TITLE_FOLDS_EMPTY)
      end

      # What ui.cr's backstop says for a refused write no gesture named.
      # Never taken back by `#retract_refusal!`: no gesture is named, so
      # no later write is the same one landing, and the message expires
      # after its 150 frames.
      #
      # A rename refused because nothing is at the notebook's path lands
      # here, and its title is then only in the field. So the unwritten
      # edits go to the recovered file now, as a refused body flush's do,
      # rather than only at quit (plan 285, BUG KEEPEDITS).
      def note_refused_write!(cause : Exception? = nil) : Nil
        refuse_write!("make that change", cause: cause)
        note_write_refused!(cause)
        keep_away_edits! if @db.path_empty?
      end

      # A path that must not be cut off between two of its transactions
      # (plan 285, lane-busywrites; the audit, note 404) waits for the
      # lock as it did before the frame's scope existed: an inner scope at
      # the connection's own busy_timeout, then the path's own rescue or
      # the backstop. The window freezes for that wait, as it always did
      # for these.
      private def waiting_for_lock(&)
        Burl::WriteTransaction.waiting { yield }
      end

      # Put a transient message in the footer, for the frame budget
      # `#link_status_text` allows it.
      #
      # Another file says a message by calling this, never by writing
      # `@link_status` and `@link_status_frame` itself. `checks.burl-seams`
      # holds app state to one writing file, and its baseline already
      # lists five files that write these two; a sixth fails the check
      # (#538). Raising the baseline is the wrong answer: a baseline line
      # is permanent, and this helper is two lines.
      private def say_status!(message : String, short : String? = nil) : Nil
        recipe_say_stopped(message)
        @link_status = message
        @link_status_short = short ? {message, short} : nil
        @link_status_fit = nil
        @link_status_frame = @frame
        # Plan 1509 IDLECPU: often said from `#update` with no key behind it.
        async_changed!
      end

      # #563's footer line, as `TracingNotice` decided it this pass. It
      # comes and goes with the export thread's health, not with a key, so
      # a change asks for a redraw (plan 1509 IDLECPU).
      private def note_tracing_line!(line : String?) : Nil
        async_changed! if line != @tracing_notice_line
        @tracing_notice_line = line
      end

      # A refused write, said in the footer's error ink (plan 185, frame
      # R7). Remembered as its TEXT rather than a flag: five files write
      # `@link_status` directly, and a flag one of them never cleared would
      # paint the next ordinary status red. The ink follows the words, so
      # it goes when they do.
      @link_status_refusal : String? = nil

      # The message just said is fitted to the footer's width by `fit`.
      private def fit_status!(message : String, fit : Proc(Int32, Proc(String, Int32), String)) : Nil
        @link_status_fit = {message, fit}
      end

      # `#say_status!` for a message that `fit` fits to the footer's width.
      private def say_status_fitted!(message : String, fit : Proc(Int32, Proc(String, Int32), String)) : Nil
        say_status!(message)
        @link_status_fit = {message, fit}
      end

      private def say_refusal!(message : String, short : String? = nil) : Nil
        say_status!(message, short)
        @link_status_refusal = message
      end

      # Drops the footer's transient message, so the next frame shows the
      # file line again. For an undo or a redo (plan 285 backlog,
      # lane-footertruth): the message on screen is the claim of the action
      # being reversed -- `linked 1 note to "Ghost"` stayed up after the
      # rename it announced was undone -- and the footer must never repeat
      # an undone action's claim. Cleared BEFORE the undo runs, so anything
      # the undo itself has to say (a refusal) is what is left.
      private def clear_status! : Nil
        @link_status = nil
        @link_status_refusal = nil
      end

      def link_status_refusal : String?
        @link_status_refusal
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
        # The whole Save As waits for running exports, the copy as well as
        # its switch (burl-3a's W1, coordinator's ruling): text typed while
        # waiting is then in the copy the window switches to, as it would
        # be with no export running.
        return if save_as_waits_for_exports?(path)
        # Before the copy, so a refused switch leaves no copy behind.
        return if refuse_switch_while_replaced! || refuse_switch_losing_drafts! # rule:switchkeep-saveas
        return if ask_before_leaving?("Save As", "save under a new name") { save_as!(path) }
        # Waits for the lock, as before the frame's scope existed (plan
        # 285, lane-busywrites). The outgoing save first, as for
        # `#open_database!` (plan 285 (e), lane-busy2), so a refused save
        # leaves no copy behind. The switch then saves home again, for the
        # copy's fork row and pin (their rows are already committed by
        # `#save_copy_to`'s own window; the save rewrites home's tail for
        # them), but **a refusal of that save does not stop the switch**
        # (`outgoing_save_optional`). A lock arriving after the copy used to
        # refuse it there and leave the copy behind with its connection
        # open (P4's late case, `switch_refused_spec.cr`). Skipping that
        # save outright was tried and left home's tail 2.1 KB behind on
        # every Save As (12 render goldens, `quit-leaves-merge-queued`
        # among them).
        waiting_for_lock do
          write_copy_as!(path)
          open_database!(path, outgoing_save_optional: true)
        end
      end

      # Save As's copy, without its switch. Its own method because a
      # Save As that waited for exports always writes its copy, while a
      # later Open or a quit may take its switch (burl-3a's W3, the
      # coordinator's ruling). The caller holds `#waiting_for_lock`.
      private def write_copy_as!(path : String) : Nil
        flush_body! if @body_autosaver.dirty?
        @db.save if dirty_needs_save? && !held_elsewhere? && !damaged? && !unwritable_on_disk?
        @db.save_copy_to(path)
      end

      # Everything that has to happen before the process exits, moved out
      # of `ui.cr` (where it ran against `ui.cr`'s own `db` local) so that
      # it can only ever act on the database this App is *currently*
      # holding. See the `db` getter above for why that distinction is
      # load-bearing now that `#open_database!` exists.
      #
      # **Two halves since the first-edit stall's fix, split by the
      # window.** This one is everything that needs the window or its GL
      # context, and `ui.cr` calls it *before* `Raylib.close_window`.
      # `#close_database!` is everything that needs only the file, and
      # `ui.cr` calls it *after* -- Paul, 2026-09-26: "the chrome can go
      # away immediatly and the process can cleanup". The database work
      # moved because it now carries the gate's full garbage walk (841 ms
      # on a copy of burl.burl) and any compaction that walk fires, and
      # nobody should watch a frozen window through either.
      # What quitting keeps (#579, Paul's ruling of 2026-09-26), run first
      # by `#shutdown!` on every way out -- Ctrl+Q from any mode, File >
      # Quit, the window's X -- and by the `keep-open-edits` script step,
      # so a scenario can photograph exactly this.
      #
      # - **The body is flushed**, as autosave flushes it. `dirty?` rather
      #   than the mode, for the reason spelled out on `#open_database!`
      #   -- and it is not hypothetical here either: quitting through the
      #   menu (Ctrl+E, type, F10, Quit) leaves the mode at `FileMenu`, so
      #   a mode-gated flush would silently drop the last edit on the way
      #   out.
      # - **Guidance being typed is written**, as Escape writes it.
      # - **A rename in progress is committed**, as Enter commits it.
      # - **A table cell being typed in is committed**, as a click away
      #   commits it (#213), and before the body's flush, which is what
      #   writes it. Escape would have abandoned it, but quitting is
      #   leaving with the text on screen, which is the click away's case.
      #   Unlike the other keeps it also drops the cell's focus.
      # - **A merge in progress is NOT written.** Writing a merge is a
      #   decision, not a flush, so it stays queued exactly as it was.
      #
      # The writes only, never the mode: Enter's write without Enter's
      # leaving (`#write_rename!`) and Escape's without Escape's
      # (`#write_guidance!`). What is kept is what reaches the file; the
      # screen is about to go. It also matters to the render harness,
      # whose manifest is written after `#shutdown!` from the frame it
      # photographed -- a keep that left the mode made every scenario
      # ending in a rename or the guidance editor report `Tree`.
      #
      # The rename and guidance keeps are keyed on the mode, and can be:
      # the footer's menu button refuses to open over a rename, so a
      # pending rename is always `Mode::Rename` at quit. Guidance is kept
      # the same way. A press outside the box leaves the editor and writes
      # (`#guidance_editor_press?`), and the menu button fires on the
      # release, by which time the mode is `Tree` when the leave went:
      # measured 2026-10-16 on a real display, typed guidance was in the
      # file once the button was pressed, before Quit or Escape (plan
      # 285, lane-guidemenu). A leave that was refused keeps the mode
      # `EditGuidance`, and the button refuses to open over that (plan
      # 285, GUIDEHIDESTRAND), so unwritten guidance is always
      # `Mode::EditGuidance` at quit.
      #
      # **A file a newer burl wrote, or whose schema this build does not
      # know, keeps its unwritten text in the recovered folder** (plan 285,
      # BUG NEWERQUITLOSS; Paul, REVIEW 1083). It is asked about first
      # (`#read_only?`), before any write, and nothing is written to it.
      #
      # **Other refusals are rescued by name** -- one another program holds
      # (plan 284 slice 4, `HeldElsewhereRefused`), and the two above if a
      # write reaches them anyway. The frame loop in `ui.cr` answers them,
      # but this runs after the loop, where nothing would catch them, and
      # an unhandled one takes the process down on the way out. They are
      # rescued the way `ui.cr` does: the refusal is raised at the write
      # chokepoint, so a new kind of refusal reaches this rescue without
      # anyone keeping a list.
      # `Burl::ReadOnly::Refused` (plan 285) joins them: an archived note's
      # pending edit is refused, not kept.
      #
      # **A held lock is waited out, not raised** (plan 285, note 400).
      # The keep is `#ready_to_quit?`'s, which answers false while another
      # connection holds the lock; here, where nothing could wait, the
      # answer is dropped rather than raised. The frame loop asks
      # `#ready_to_quit?` before it lets the window go, so by the time
      # `#shutdown!` runs this the edits are already kept.
      def keep_open_edits! : Nil
        keep_edits_for_quit unless @quit_kept
      end

      # What the frame loop in `ui.cr` asks before it leaves, on every way
      # out (plan 285, note 400; coordinator, 2026-10-07): true once what
      # quitting keeps is in the file, false while a held lock refuses it.
      #
      # Each attempt waits out the ordinary `busy_timeout`, so the window
      # is frozen up to 5 s at a time -- acceptable at quit, since the
      # person asked to leave -- and draws a frame between attempts with
      # the footer's `waiting N s`. That is master's behaviour made
      # deliberate. Master raised `WriteRefused` out of `#shutdown!` after
      # the same 5 s (measured headless, 5006 ms) and survived a 40 s hold
      # on a real display only because its own autosave froze the window
      # until the release, so the key was taken late.
      #
      # Guidance refused as busy is waited for the same way: its write
      # swallows the error and keeps the text in the box, which at quit is
      # a box about to close.
      def ready_to_quit? : Bool
        @quit_kept ||= keep_edits_for_quit
      end

      # Set by the first `#ready_to_quit?` that kept the edits, so
      # `#shutdown!`'s keep does not write a rename a second time. Only
      # the frame loop's question sets it: the `keep-open-edits` script
      # step keeps without it, and a scenario may go on typing.
      @quit_kept = false

      private def keep_edits_for_quit : Bool
        # First, and on every path: remarks never reach the notebook at
        # quit, so nothing below can refuse them (BUG KEEPEDITS). A draft
        # whose write failed refuses the quit once, like any other text
        # (plan 285, NEWERQUITLOSS-R2; burl-support's Q3).
        quit_keep_began!
        drafts_kept = keep_remark_drafts!
        kept = keep_edits_for_quit_arms
        return false unless kept
        # One refusal per quit, for everything it could not keep.
        !refuse_quit_once!(lost_at_quit(drafts_kept))
      end

      private def keep_edits_for_quit_arms : Bool
        # Already kept, in a file, when the replacement was seen, or tried
        # again if that keep failed.
        return keep_replaced_at_quit! if replaced_on_disk?
        # Moved away or deleted: kept in a file now, rather than waited for.
        return keep_unwritten_at_quit! if @db.path_empty?
        # Read-only for good, so kept in a file now (BUG NEWERQUITLOSS).
        # Asked first rather than rescued: a refused guidance write is
        # swallowed by `#write_guidance!`, so it never reaches the rescue.
        return keep_read_only_at_quit! if read_only?
        # Plan SAVEKEEPS: the armed failure, only where something is to be written.
        raise_armed_save_fault! if @body_autosaver.dirty? || @mode.rename?
        case @mode
        when Mode::Rename then write_rename!
        when Mode::EditGuidance
          if !write_guidance!(at_quit: true) && @guidance_write_failed == GUIDANCE_NOT_SAVED_BUSY
            note_write_refused!
            return false
          end
        end
        # A newer burl may have upgraded the file since the last frame,
        # and a refused guidance write is swallowed rather than raised, so
        # it is asked again here (BUG STALEUI, plan 284).
        return keep_read_only_at_quit! if read_only?
        commit_table_cell! if table_cell_focused?
        flush_body! if @body_autosaver.dirty?
        # What an earlier failure marked to be offered is saved now.
        save_landed! unless @save_failure.try(&.disk?)
        # Kept mode (WLOG-8): the body went to the write log above, but a
        # guidance edit is not something the log keeps, and its refusal
        # is swallowed by `#write_guidance!`. So it goes to the recovered
        # folder, as it did when this window turned read-only.
        return keep_read_only_at_quit! if kept_mode? && @guidance_write_failed
        true
      rescue ex : Burl::Queued
        # A rename or a cell commit at quit, kept in the window's queue
        # (ADR-0074): the queue file holds it for the next open. Waiting
        # up to 5 s for the lock at close is slice 4's.
        note_queued!(ex)
        true
      rescue ex : Burl::KeptInLog
        # A rename or a cell commit at quit, kept in the write log (WLOG-8):
        # it is saved there, so there is nothing to keep in a recovered
        # file and nothing to wait on.
        note_kept!(ex)
        true
      rescue Burl::NewerFileRefused | Burl::UnknownSchemaRefused
        # This quit is the first write to learn that a newer burl upgraded
        # the file while it was open (BUG STALEUI, plan 284). Its unwritten
        # text is kept as the read-only arm above keeps it; answered `true`
        # alone, as before, the text was dropped.
        keep_read_only_at_quit!
      rescue Burl::HeldElsewhereRefused | Burl::ReadOnly::Refused | Burl::ReadOnly::FromHomeRefused | Burl::ReplacedRefused
        true
      rescue ex : Burl::Identity::SignRefused
        # Unsigned text is not waited for at quit: the agent may never
        # answer. It goes to the recovered folder (F2 residual).
        note_sign_refusal!(ex)
        keep_unsigned_at_quit!
      rescue ex : Burl::WriteRefused | Burl::QueueAhead | Burl::Database::CheckpointBusy
        note_write_refused!(ex)
        false
      rescue Burl::PathEmptyRefused
        # Moved away between the check above and a write.
        keep_unwritten_at_quit!
      rescue ex
        # Plan SAVEKEEPS: any other failure to write. The quit is refused once,
        # with the text in the recovered folder.
        raise ex if @notebook_swap_unfinished || loop_refusal?(ex)
        return keep_failed_at_quit!(ex) unless save_refusal?(ex)
        # Another program's lock: refused as `WriteRefused` is above.
        note_write_refused!(ex)
        false
      end

      def shutdown! : Nil
        drop_held_look!
        recipe_abandon_work!
        end_recipe_counts!
        # #331, and first rather than last on purpose. This is a
        # *preferences* write, and a preferences write must never be
        # able to cost somebody the save of their notes -- so it happens
        # before the database work, where a failure it does not swallow
        # would still be a failure of its own and not of `@db.save`.
        # `#remember_window_size!` swallows them all anyway, which is
        # `Settings.load`'s tolerance for a broken config file pointed
        # in the other direction. It reads the window, so it is this
        # half's by necessity.
        remember_window_size!
        remember_context_pane_width!
        # What quitting keeps (#579). In this half rather than the other
        # because each keep is one cheap write, and the edit should be in
        # the file before the window that showed it goes.
        keep_open_edits!
        # The GPU's turn (#87, ADR-0029). `ui.cr` calls this method
        # *before* `Raylib.close_window`, and `UnloadTexture` after that
        # window is gone is a call into a destroyed GL context -- the same
        # trap `app_context_menu.cr` documented for `UnloadNuklear` before
        # ADR-0018 deleted the toolkit that needed it. Nothing after this
        # line in either half draws, so nothing can want a picture.
        @textures.clear
        unload_svg_textures!
      end

      # The file's half of the exit, run by `ui.cr` after
      # `Raylib.close_window`: nothing here may touch raylib, and nothing
      # here is drawn. See `#shutdown!` for the split.
      #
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
      def close_database! : Nil
        # ID1-SENDER: the last save before closing names this machine (app_root_sign.cr).
        root_sign_now!
        # Two reasons to write on the way out, and compaction is the one
        # that does not need the database to be dirty: "removed a big
        # attachment, pressed Ctrl+S, quit" leaves a clean autosaver and
        # a file still carrying the removed bytes, and the exit is
        # exactly where a whole-database rewrite costs the user nothing
        # -- nothing more is going to be drawn. Both stay inside
        # `save_on_close`, because a session that setting told not to
        # write must not write, however good the reason.
        #
        # `walk: true` is spelled out rather than left to the default,
        # because this is now **the only ask in a burl-ui session that
        # walks** (the autosave passes `walk: false`), and so the only
        # point at which history-only garbage can fire a compaction. A
        # session that never gets here -- killed, crashed, or quit with
        # `save_on_close` off -- never compacts for garbage;
        # `Database#needs_compaction?` states that trap in full.
        #
        # Open 360: and never while another process still holds the file.
        # This session wrote nothing, and the holder -- usually the burl
        # that is compacting on ITS way out -- is the one whose save or
        # compaction this would collide with. `Database#save`/`#compact!`
        # refuse it themselves; this spares the whole garbage walk that
        # would come first.
        #
        # Nor while nothing is at the path (lane-awaysave): both refuse
        # with `PathEmptyRefused`, which nothing here would catch, and the
        # quit has already kept what was unwritten (`#keep_edits_for_quit`).
        if @settings.save_on_close && db_on_disk? && !held_elsewhere? && !damaged? && !unwritable_on_disk? && !replaced_on_disk? && !@db.path_empty?
          begin
            raise_armed_save_fault!
            if @db.needs_compaction?(walk: true)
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
          rescue Burl::PathEmptyRefused
            # Moved away after the guard above asked: during the garbage
            # walk, which takes seconds on a large file (burl-ff's pass on
            # lane-awaysave, W1). Raising here skipped `@db.close` and the
            # two stops before it. The edits are committed, in the WAL at
            # the old path, which the file reads again once it is back, and
            # the quit has already kept what was unwritten.
          rescue Burl::NewerFileRefused | Burl::UnknownSchemaRefused
            # A newer burl upgraded the file while it was open here (BUG
            # STALEUI, plan 284). The save refuses a file already known to
            # be refused, and a prune inside it is a write, so it is also
            # how a quit with nothing typed first learns of the upgrade.
            # Raising here skipped `@db.close`, as the arm above says, and
            # is the likeliest shape of the crash in Paul's account. Nothing
            # was written, and the quit has already kept what was unwritten.
            # What this session committed before the upgrade stays in the
            # WAL, as for `CheckpointBusy` above.
          rescue ex : SQLite3::Exception | IO::Error | Burl::Merkle::Error
            # Plan SAVEKEEPS: the edits are committed, and there is no window left
            # to keep. Carry on to `@db.close`.
            report_save_failure(ex, crash_report: true) unless save_refusal?(ex)
          end
        end
        # #394. Before `@db.close`, on `#open_database!`'s own reasoning:
        # a `Burl::Serve::Host` listens in a background fiber against
        # this exact `@database`, and the process is about to exit, not
        # hand off to a different one -- so this is the last chance to
        # close the socket before the connection under it goes away.
        stop_serving!
        close_discovery!
        detach_queue!(@db, now: true)
        @db.close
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
      # ## Two things are written: the restored size, and maximised
      #
      # #331 wrote only the size, and a session spent maximised wrote
      # nothing -- "maximized means nothing and we remember the last
      # window size not the maximized". The first half of that is kept:
      # the maximised *size* is never recorded, and the size written is
      # the last one the window had while not maximised, which is what
      # un-maximising should return to. The second half was Open 359:
      # Paul runs burl maximised, so every session of his wrote nothing,
      # and burl reopened un-maximised at a size he had never chosen.
      # So the flag is written beside the size, and `ui.cr` maximises
      # on the way up when it is set.
      #
      # `@restored_window_size` is nil when this window was maximised
      # from its first frame to its last (or only ever reported sizes
      # below the floor, which `#recompute_layout!` drops). Then there
      # is no restored size to remember, and the stored one -- possibly
      # none -- is carried forward untouched rather than replaced by the
      # default, which would pin today's default into the file as
      # though somebody had chosen it. That pinning is how Paul's file
      # came to say 800x450. `@window_was_maximized` is nil only when no
      # visible frame was ever drawn, and then nothing is written.
      #
      # Two comparisons gate the write. The first is against
      # `@window_opened_as`, the state `ui.cr` opened this window in: a
      # window nobody resized or (un)maximised writes nothing. The
      # second burl of two is why that matters. Without it, the one
      # closed last wrote whatever it had opened at over the size the
      # person had just chosen in the other. The second is against the
      # file, re-read here, not `@settings`, which another burl may have
      # overtaken. Between them, quitting burl repeatedly does not
      # rewrite `settings.json` for nothing.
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
      # The tree divider cannot be dragged into the column either: it
      # stops where the editor keeps `BODY_PANE_MIN_WIDTH`, so its edge
      # is always at least 130px left of the column's. `@splitter`'s own
      # bounds stay the constants; the window-dependent limit is applied
      # to the pointer in `#drive_tree_divider!` (plan 285, TREEOVERFLOW).
      #
      # The column's divider is driven the same way, in
      # `#drive_context_divider!`: a press is taken only on the edge as
      # drawn, and a drag is clamped to what this window can afford.
      # Merely *resizing* the window does not go through here and so does
      # not touch the stored width -- squeezing burl and widening it again
      # returns the column the person chose.
      private def drive_splitters! : Nil
        drive_splitters_at!(Raylib.get_mouse_x, Raylib.get_mouse_y,
          Raylib::MouseButton::Left.pressed?, Raylib::MouseButton::Left.down?)
      end

      # One frame of both dividers, from this pointer and button state.
      # The script's `divider-gesture:` step calls this too, so a scenario
      # presses where a person would and the dividers decide what the
      # press is, as they do for a mouse.
      private def drive_splitters_at!(mouse_x : Int32, mouse_y : Int32,
                                      pressed : Bool, down : Bool) : Nil
        # Decorate mode repurposes every press (plan 186 slice 9): a press
        # on the divider picks it, it does not start a drag.
        return if decorating? && !@splitter.dragging? && !@context_splitter.dragging?
        # A held thumb on a gutter bar, the note's or the guidance box's,
        # owns the pointer (plan 285). `Splitter#update` starts a drag
        # only on a press, so a thumb dragged across a divider resizes
        # nothing either way; this return keeps the dividers out of a
        # thumb drag entirely.
        return if body_scroll_dragging?
        # `Splitter#near?` tests x alone, over the window's full height,
        # and this runs before any mode's dispatch. So a press on anything
        # drawn across a divider's x -- a panel, the merge editor, a gutter
        # bar -- would start that divider's drag under it. A press there
        # is that thing's, and no divider is offered it (plan 285,
        # DIVIDERGRAB, burl-p0's X1 and X2). A divider already dragging
        # keeps its drag, so a release over a panel still ends it.
        unless @splitter.dragging? || @context_splitter.dragging?
          return if @mode == Mode::MergeEditor
          return if press_owned_elsewhere?(mouse_x, mouse_y)
        end
        if @splitter.dragging?
          drive_tree_divider!(mouse_x, pressed, down)
          return
        end
        drive_context_divider!(mouse_x, pressed, down)
        return if @context_splitter.dragging?
        drive_tree_divider!(mouse_x, pressed, down)
      end

      # One frame of the CONTEXT column's divider, from the pointer's x.
      # The script's `context-split-drag:` step calls this too.
      #
      # `@context_splitter` works in width space, `window_w - x`. The
      # column is drawn at `effective_context_pane_w`, which is less than
      # `@context_splitter.position` when the window cannot afford the
      # width the person dragged to. So, as for the tree divider:
      #
      #   - a press near the *drawn* edge rebuilds the splitter there
      #     before offering it the press, or a squeezed column could not
      #     be grabbed. The remembered width is given up only then, by the
      #     person taking hold of the edge;
      #   - any other press is not offered at all.
      #
      # The press is tested against the raw pointer and only then clamped
      # to `#context_pane_ceiling`, as every dragging frame is, so the
      # column never stores a width nothing draws. Clamping before the
      # test would make a press anywhere left of the column read as near
      # an edge sitting at the ceiling, and a press on a tree row would
      # start a drag of the column (plan 285, CONTEXTGRAB).
      private def drive_context_divider!(mouse_x : Int32, pressed : Bool, down : Bool) : Nil
        width = @window_w - mouse_x
        unless @context_splitter.dragging?
          return unless pressed
          drawn_w = effective_context_pane_w
          unless @context_splitter.position == drawn_w
            drawn = context_splitter_at(drawn_w)
            return unless drawn.near?(width)
            @context_splitter = drawn
          end
          return unless @context_splitter.near?(width)
        end
        @context_splitter.update(width.clamp(0, context_pane_ceiling), pressed, down)
      end

      # A CONTEXT column divider at `width`, with the drag limits every
      # column divider has.
      private def context_splitter_at(width : Int32) : RaylibWidgets::Splitter
        RaylibWidgets::Splitter.new(position: width,
          min: Settings::MIN_CONTEXT_PANE_W, max: Settings::MAX_CONTEXT_PANE_W)
      end

      # One frame of the tree divider, from the pointer's x. The script's
      # `split-drag:` step calls this too, so a scenario grabs the
      # divider the way a mouse does.
      #
      # The divider is drawn at `@tree_pane_width`, which is less than
      # `@splitter.position` when the window cannot afford the width the
      # person dragged to (`Layout.tree_pane_width`). `Splitter#near?`
      # tests the stored position, so in that state:
      #
      #   - a press near the *drawn* divider rebuilds the splitter there
      #     before offering it the press, or the visible divider could
      #     not be grabbed. The remembered width is given up only then,
      #     by the person taking hold of the divider;
      #   - any other press is not offered at all, because the stored
      #     position is inside the editor or under CONTEXT and a press
      #     there is not on a divider.
      #
      # The press is tested against the raw pointer and only then clamped
      # to `#tree_pane_ceiling`, as every dragging frame is, so the
      # divider never stores a width nothing draws. Clamping before the
      # test would make a press anywhere right of the limit read as near
      # a divider sitting at it.
      private def drive_tree_divider!(mouse_x : Int32, pressed : Bool, down : Bool) : Nil
        unless @splitter.dragging?
          return unless pressed
          unless @splitter.position == @tree_pane_width
            drawn = tree_splitter_at(@tree_pane_width)
            return unless drawn.near?(mouse_x)
            @splitter = drawn
          end
          return unless @splitter.near?(mouse_x)
        end
        @splitter.update(mouse_x.clamp(0, tree_pane_ceiling), pressed, down)
      end

      # A tree divider at `position`, with the drag limits every tree
      # divider has.
      private def tree_splitter_at(position : Int32) : RaylibWidgets::Splitter
        RaylibWidgets::Splitter.new(position: position,
          min: TREE_PANE_MIN_WIDTH, max: TREE_PANE_MAX_WIDTH)
      end

      # The widest the tree may be drawn beside this frame's CONTEXT
      # column. `Layout.tree_pane_width`'s ceiling, named here because
      # the drag above and the layout have to agree about it.
      private def tree_pane_ceiling : Int32
        Layout.tree_pane_width(
          window_w: @window_w,
          requested: Int32::MAX,
          context_w: effective_context_pane_w,
          divider_gap: DIVIDER_GAP,
          body_min: BODY_PANE_MIN_WIDTH,
        )
      end

      # Whether the pointer is over a modal panel or a gutter bar, either
      # of which takes a press made there.
      private def press_owned_elsewhere?(x : Int32, y : Int32) : Bool
        if overlay = modal_overlay_bounds
          ox, oy, ow, oh = overlay
          return true if x >= ox && x < ox + ow && y >= oy && y < oy + oh
        end
        on_body_scrollbar?(x, y) || on_guidance_scrollbar?(x, y)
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
        return if (maximized = @window_was_maximized).nil?
        size = @restored_window_size
        # A window nobody resized or (un)maximised says nothing about the
        # person, so it writes nothing -- even when the file says
        # otherwise, because the file then holds what another burl was
        # changed to, and that is the choice to keep.
        # A nil `size` changed nothing about the size: the window was
        # maximised throughout.
        if opened = @window_opened_as
          return if maximized == opened[1] && (size.nil? || size == opened[0])
        end
        # Against the FILE rather than `@settings`: another burl may have
        # written since this one loaded, and "unchanged" has to mean
        # unchanged from what the next launch will read.
        stored = Settings.load
        now = size ? {size[0], size[1], maximized} : {*stored.window_size, maximized}
        return if now == {*stored.window_size, stored.window_maximized?}
        if size
          @settings.set_window_state!(size[0], size[1], maximized)
        else
          @settings.set_window_state!(stored.window_width, stored.window_height, maximized)
        end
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
        # A checkpoint cannot run under the write a recipe holds across frames.
        return false if whole_writing?
        return false if replaced_on_disk?
        # A newer burl's file this window writes to only through the write
        # log (WLOG-8): it has no save this build may make.
        return false if kept_mode?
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
      #
      # `walk: false` is the first-edit stall's fix: the gate's garbage
      # walk ran here, on the frame, once per session and after each lost
      # root (847.7 ms on a copy of burl.burl). It now runs only in
      # `#close_database!`, after the window has gone -- and a session
      # that never gets there never compacts for garbage.
      # `Database#needs_compaction?` states that trap in full.
      private def save_or_compact! : Nil
        Burl::Trace.tracer.span("burl.ui.autosave") do |span|
          compacting = @db.needs_compaction?(walk: false)
          span.attributes["burl.ui.compacted"] = compacting
          # Each timed as its own phase (plan 1509), so a slow write frame
          # says save or compaction; the `needs_compaction?` check above
          # stays in the write's own time, outside both.
          if compacting
            @frame_trace.time(:compact) { @db.compact!(identity_prune: false) }
            # A compaction can free a version some note was last looked at
            # in, and `Seen#changes` then answers nil (ADR-0053 §7) where a
            # kept diff would not.
            @seen_memo.clear!
          else
            @frame_trace.time(:save) { @db.save }
            root_sign_after_save!
          end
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

      # This pass's step, measured once in `#update_in_frame` so every
      # reader in the pass agrees. A wall-clock difference rather than
      # `Raylib.get_frame_time`, which stands still while a pass skips the
      # frame: see `FrameClock` (plan 1509 IDLECPU).
      @frame_step = 0.0
      @frame_clock = FrameClock.new

      private def frame_seconds : Float64
        FRAME_TIME_OVERRIDE || @frame_step
      end

      # Advances `#frame` and `#elapsed` by one pass. Public so a spec can
      # drive the clock without a window.
      def advance_clock! : Nil
        @frame_step = @frame_clock.tick
        @frame += 1
        @elapsed += frame_seconds
      end

      # For specs: the clock `#advance_clock!` reads.
      def frame_clock=(@frame_clock : FrameClock) : FrameClock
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

      # The OS window title: `<number> <title>` for the note the body pane
      # holds, the number being the id that Find's numbered search takes
      # (Paul, 2026-10-17: "include the note number at the start"; plan
      # 285, BUG WINTITLE). With no note open it is the notebook's file
      # name, as the footer's file zone shows it, and `DEFAULT_TITLE` for a
      # session with no file. A notebook away from its path is still the one
      # open, so it keeps its name (plan 285, BUG AWAYREADERS). `ui.cr` sets
      # it on the window whenever this changes, so a rename, a switch to
      # another note and a close all reach the title on the next frame.
      #
      # Read off the tree's selected row rather than the database: it is
      # the row the body was loaded from (`#reload_body_from_tree!`), and
      # a rename updates it in the same frame without a query.
      #
      # A note's title is whatever was written, and an assistant writing
      # through burl-mcp can put a newline, a tab or a NUL in one
      # (`Notes#rename` keeps them). So the title is made one line of
      # valid UTF-8 before it reaches the window manager, and capped:
      # a NUL would cut it short at the C boundary, and how a window
      # manager draws a newline or an over-long title is its own business
      # (burl-fb's ruling on burl-ff's review, 2026-10-17; recalled, not
      # measured).
      def window_title : String
        title =
          if (id = @body_note_id) && (row = @tree.selected_row) && row.item.id == id
            "#{id} #{row.item.title}"
          elsif @db.in_memory? || (!db_on_disk? && !notebook_away?)
            DEFAULT_TITLE
          else
            File.basename(@db.path)
          end
        title = title.scrub.gsub(/[[:cntrl:]\s]+/, " ").strip
        title.size > TITLE_MAX ? "#{title[0, TITLE_MAX - 1]}…" : title
      end

      # What `ui.cr` passes to `Raylib.init_window`, and the title of a
      # window with no note open and no file.
      DEFAULT_TITLE = "burl"

      # The longest window title, in characters, the ellipsis included.
      TITLE_MAX = 200

      # The `stat` behind `#db_on_disk?` and the footer's file zone.
      #
      # A missing file leaves the size nil rather than raising: the path
      # can legitimately stop existing under a running app, and that is
      # exactly the "nothing is on disk" state the footer has a reading
      # for.
      #
      # An in-memory session is nil whatever is at its path. That path is
      # `App.untitled_path`, and a file already sitting there is somebody
      # else's: counted as this session's, the autosave and the close
      # would ask `Database#save` to write into it (plan 285, A4;
      # `untitled_stranger_spec.cr`).
      #
      # Its own method rather than a line inside `#update` because
      # `#reset_to!` needs it too (ticket #11) -- a database swap changes
      # the answer, and the next frame is too late for the two callers
      # that ask between frames.
      private def refresh_db_file_size : Nil
        @db_file_size = !@db.in_memory? && File.exists?(@db.path) ? File.size(@db.path) : nil
        # The size the file had the last time it was there, for the footer's
        # file zone while nothing is at the path (BUG KEEPEDITS, as burl-66
        # drew it on note 666): the window still has that notebook, so the
        # zone names it rather than saying "no file - in-memory".
        # `@db_file_size` itself stays nil, since `#db_on_disk?` reads it.
        @last_db_file_size = @db.in_memory? ? nil : (@db_file_size || @last_db_file_size)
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
        own_hash : String?,
        own_accepted : Bool,
        enabled : Bool,
        # What the box draws in reading mode, and how the note's lines
        # stand against its stored text (`Burl::Guidance#reading`; plan
        # 2542, REVIEW 2656). The editor opens the lines, read again there.
        shown : Array(String),
        standing : Burl::Guidance::Standing,
        # Whether the note holds guidance lines of its own: the editor opens
        # them, and the stored text when it holds none.
        own_lines : Bool,
        # A removal of this note's guidance that waits for a press here (Paul,
        # REVIEW 2561), or nil. Only ever set when the note holds no lines.
        removed : Burl::Guidance::Removed? = nil,
        # The waiting removal as the press names it (`Guidance#removal_mark`).
        removal_mark : String? = nil

      # Everything `#refresh_guidance_marks!`'s answer is computed from,
      # read out of live state: `ContextLinksKey`'s rule and its reasons.
      #
      #   - `data_version` -- **somebody else wrote.** Read live from
      #     `@db`, not from `@db_data_version`: the frame asks for the
      #     marks BEFORE `#detect_external_change!` adopts a write, and
      #     the marks describe the file as it is on that frame.
      #   - `note_id`, `body_note_id` -- the selection, which the view and
      #     the "from above" ancestors are about.
      #   - `tree_rows` -- **we wrote.** A move, a delete, an archive or a
      #     restore changes which notes carry guidance or what is above
      #     the selection, and every local write rebuilds the tree's rows
      #     (`ContextLinksKey` names the paths).
      #
      # Our own writes to guidance itself -- an edit, an accept, the
      # file's on/off pin -- move none of these, so each of the three
      # calls `#refresh_guidance_marks!` itself (grep the name).
      #
      # Rebuilding on every frame instead is not free: burl-ff measured
      # it at 57% of the main thread on Paul's idle window, 2026-10-17
      # (BUG GUIDEPERF, note 736).
      record GuidanceMarksKey,
        data_version : Int64,
        note_id : Int64?,
        body_note_id : Int64?,
        tree_rows : RaylibWidgets::Fingerprint(RaylibWidgets::TreeView::Row(Note))

      @guidance_marks_key : GuidanceMarksKey? = nil

      private def guidance_marks_key : GuidanceMarksKey
        GuidanceMarksKey.new(@db.observed_version, @tree.selected_row.try(&.item.id),
          @body_note_id, RaylibWidgets::Fingerprint.of(@tree.visible_rows))
      end

      # The frame's call: the rebuild, only when its key has moved.
      private def refresh_guidance_marks_if_moved! : Nil
        key = guidance_marks_key
        refresh_guidance_marks!(key) unless key == @guidance_marks_key
      end

      # The key is taken before the queries, so a write landing during
      # them moves the key again and the next frame catches it. It is
      # stored only after they all return: a torn read raises out of here
      # and leaves the old key, so the next frame tries again.
      private def refresh_guidance_marks!(key : GuidanceMarksKey = guidance_marks_key) : Nil
        guided = Set(Int64).new
        @db.db.query("SELECT DISTINCT note_id FROM guidance_blocks") do |rs|
          rs.each { guided << rs.read(Int64) }
        end
        guidance = Burl::Guidance.new(@db.db)
        # A note whose guidance was removed keeps its mark until this machine
        # accepts the removal (REVIEW 2561): it holds no line, so the query
        # above never names it.
        waiting = guidance.removals_waiting
        guided.concat(waiting)
        @guided_notes = guided
        # Unaccepted is the DEFAULT, and the set is built that way round
        # deliberately: a note drops out of it only when a matching
        # acceptance row is found, so a missing row, a row for another
        # device and a row naming an older hash all leave the alert on.
        #
        # The selected note and the notes above it are asked by the text
        # the file holds, each once here: the selected note for its hash
        # and lines (`Guidance#text_for`), a note above for its hash alone
        # (`Guidance#hash_for`, which parses no line). Both are handed to
        # the list from above and the box below as `seen`, so the three
        # come from one read and cannot disagree on one screen.
        # Every other note is asked by its stored name, which reads no
        # line of it: this runs after every write, and reading them all
        # is what a person would feel while typing.
        unaccepted = Set(Int64).new(guided)
        hashes = Hash(Int64, String?).new
        own = nil.as(Tuple(Int64, Burl::Guidance::Text?)?)
        if selected = key.note_id
          if guided.includes?(selected)
            text = guidance.text_for(selected)
            own = {selected, text}
            hashes[selected] = text.try(&.hash)
          end
          @notes.ancestors(selected).each do |note|
            hashes[note.id] = guidance.hash_for(note.id) if guided.includes?(note.id) && !hashes.has_key?(note.id)
          end
        end
        seen = GuidanceSeen.new(hashes, own)
        guided.each do |note_id|
          hash = hashes.has_key?(note_id) ? hashes[note_id] : guidance.stored_hash_unchecked(note_id)
          next unless hash
          sid = @notes.find(note_id).try(&.stable_id)
          next unless sid
          unaccepted.delete(note_id) if guidance.accepted?(sid, hash)
        end
        @unaccepted_notes = unaccepted
        # The bell's To accept tab lists notes of `guided`: read again when asked.
        forget_to_accept!
        @guidance_ancestors = compute_guidance_ancestors(seen)
        @guidance_from_home = compute_guidance_from_home
        refresh_guidance_view!(seen)
        @guidance_marks_key = key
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
      # The frame loop calls `#refresh_guidance_view!` whenever
      # `GuidanceMarksKey` moves; the key here is what makes a reader
      # arriving between frames, or before the first one, get an answer
      # about the note that is actually selected now.
      private def guidance_view : GuidanceView?
        id = @tree.selected_row.try(&.item.id)
        return nil unless id
        cached = @guidance_view
        return cached if cached && cached.note_id == id
        @guidance_view = build_guidance_view
      end

      private def refresh_guidance_view!(seen : GuidanceSeen? = nil) : Nil
        @guidance_view = build_guidance_view(seen)
      end

      # What one rebuild has read of the stored guidance on screen: the
      # hash of the text the file holds for the selected note and each
      # note above it, and the selected note's text. A value
      # `#refresh_guidance_marks!` makes and hands down, gone when it
      # returns. A note it does not hold is read where it is asked for.
      record GuidanceSeen, hashes : Hash(Int64, String?), own : Tuple(Int64, Burl::Guidance::Text?)?

      private def build_guidance_view(seen : GuidanceSeen? = nil) : GuidanceView?
        # `@body_note_id` first, for `#guidance_ancestors`' reason: the
        # empty state has a tree selection before the database has a
        # schema, and every line below this one is a query.
        return nil unless @body_note_id
        id = @tree.selected_row.try(&.item.id)
        return nil unless id
        guidance = Burl::Guidance.new(@db.db)
        own = guidance.of(id).map(&.text)
        removed = own.empty? ? guidance.removed(id) : nil
        read = seen.try(&.own)
        text = read && read[0] == id ? read[1] : guidance.text_for(id)
        sid = @notes.find(id).try(&.stable_id)
        accepted = if (hash = text.try(&.hash)) && sid
                     guidance.accepted?(sid, hash)
                   else
                     # No object means nothing to have accepted. Rows
                     # with no object are a real state -- raw SQL, a
                     # damaged file, a `#set` whose `touch!` raised --
                     # and this answers the FAIL-CLOSED way: not
                     # accepted, so the strip stays up and says so.
                     false
                   end
        reading = guidance.reading(id, text.try(&.lines))
        GuidanceView.new(note_id: id, own_hash: text.try(&.hash),
          own_accepted: accepted, enabled: guidance.guidance_enabled?,
          shown: reading.lines, standing: reading.standing,
          own_lines: !own.empty?, removed: removed,
          removal_mark: removed && sid ? guidance.removal_mark(sid) : nil)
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

      private def compute_guidance_ancestors(seen : GuidanceSeen? = nil) : Array(Tuple(Int64, String, Bool))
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
          if guidance.of(note.id).empty?
            # A removal that waits blocks what is under it, so it is listed
            # as an unaccepted note is, to go and press there.
            found << {note.id, note.title, false} if guidance.removal_waiting?(note.stable_id)
            next
          end
          hashes = seen.try(&.hashes)
          accepted = if hash = (hashes && hashes.has_key?(note.id) ? hashes[note.id] : guidance.hash_for(note.id))
                       guidance.accepted?(note.stable_id, hash)
                     else
                       false
                     end
          found << {note.id, note.title, accepted}
        end
        found
      end

      # Whether the selected note's guidance is a fork's guidance from
      # home (plan 412, F1b): GUIDANCE marks it and the editor refuses
      # it. Cached beside `@guidance_ancestors`, for that list's reason.
      @guidance_from_home = false

      def guidance_from_home? : Bool
        @guidance_from_home
      end

      private def compute_guidance_from_home : Bool
        return false unless @body_note_id
        id = @tree.selected_row.try(&.item.id)
        return false unless id
        Burl::ReadOnly.from_home?(@db.db, id)
      end

      # Re-read only when the file could have changed: another writer
      # (`@db_data_version`) or this window's own commit (`Database#commits`,
      # counted by the commit hook for every commit through this handle).
      # Both are facts the database keeps, so no writer has to remember to
      # invalidate this (plan 1509 IDLEUPDATE). An in-memory notebook runs no
      # hook, so it re-reads every pass, as before. The `Database` itself is
      # in the key, by identity, so a file swap (`#reset_to!`) cannot match
      # the old file's numbers.
      @queued_conflicts_key : {Database, Int64, Int64}? = nil

      private def refresh_queued_conflicts : Nil
        key = {@db, @db_data_version, @db.commits}
        return if db_on_disk? && key == @queued_conflicts_key
        @queued_conflicts_key = key
        @queued_conflicts = @db.pending_conflict_count
        refresh_proposal_footer!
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
        refuse_while_sign_paused!
        Burl::Trace.tracer.span("burl.ui.flush_body") do |span|
          span.attributes["burl.ui.body_open"] = !@body_note_id.nil?
          span.attributes["burl.ui.body_dirty"] = @body_autosaver.dirty?
          write_body!
        end
      rescue ex : Burl::Queued
        # Another process holds the lock, and the buffer went to the
        # window's queue (ADR-0074): that is this flush's save, as the
        # write log's is below.
        @body_note_id.try { |id| body_queued!(id, ex) }
      rescue ex : Burl::KeptInLog
        # A newer burl owns the file, and the buffer went to its write log
        # (WLOG-8). That is this flush's save: the buffer is clean, so the
        # autosave does not append it again each tick, and a quit keeps no
        # recovered file for text that is already kept.
        @body_autosaver.saved
        note_kept!(ex)
      rescue ex : Burl::ReadOnly::Refused
        # Plan 285, burl-ff's break pass: the note was archived by another
        # program while this buffer held unsaved typing. The refusal is
        # right; losing the typing silently is not. F3's shape: the text
        # goes to the clipboard, the footer says so, the buffer reloads
        # from the file, and the editor is left (coordinator, 2026-10-07).
        keep_refused_buffer!(ex)
        @mode = Mode::Tree if @mode == Mode::EditBody
      end

      # A flush made mid-gesture, once the gesture's edit is already in the
      # buffer and marked (plan 285, note 400): a task ticked, a cell
      # committed, a quadrant moved, an image tag dropped. Under a held
      # lock it is refused at once, as the autosave's is, and the edit
      # stays in the buffer for the autosave's retry; the footer says
      # `waiting N s`. False when refused. Raising instead, as master
      # did after a 5 s freeze, crossed out of a gesture whose edit was
      # already made.
      private def flush_body_or_defer! : Bool
        Burl::WriteTransaction.with_busy_timeout(0) do
          raise_armed_save_fault!
          flush_body!
        end
        # After a disk failure only Ctrl+S says the file is saved.
        save_landed! unless @save_failure.try(&.disk?)
        true
      rescue ex : Burl::WriteRefused | Burl::QueueAhead | Burl::Database::CheckpointBusy
        note_write_refused!(ex)
        false
      rescue ex
        # Plan SAVEKEEPS: a leave that cannot save stays on the note.
        raise ex if @notebook_swap_unfinished || save_refusal?(ex)
        save_failed!(ex)
        false
      end

      # The body of `#flush_body!`, unchanged, living one method down so
      # that method can be a boundary. Nothing else calls it, and nothing
      # else should: the span is not optional instrumentation of this
      # work, it is where #563 learns the work happened at all.
      private def write_body! : Nil
        return unless id = @body_note_id
        # The empty stand-in for a text that could not be read is not the
        # note's text (`app_damaged.cr`).
        if @body_unread
          return if @body_editor.text.empty?
          raise UnreadBodyTyped.new
        end
        unpinned = pin_places!(id)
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
        #
        # Styling rides the *same* flush the text does rather than
        # getting a save path of its own, and that is the point: spans
        # are character offsets into the body, so a build that could
        # write one without the other has a window in which the file on
        # disk holds formatting that describes text it doesn't have.
        # Two writes because they are two columns (see
        # `Notes#set_rich_spans` for why they are not one setter), in
        # **one write window** (`Notes#atomically`; plan 285, lane-busy2):
        # a refusal of either leaves both as they were. Until 2026-10-14
        # they were two windows, and this comment said there was "no path
        # between them that can fail". There was one: another program
        # holding the lock refused the spans write after the text had
        # committed, and the file held new text under old spans until the
        # next flush (probe P6; `spans_window_spec.cr`).
        #
        # After a rollback the editor still holds the ids `BodyBlocks.flush!`
        # gave its new lines, and those blocks were never kept. That needs
        # no undoing: a line naming an id the note does not hold is
        # written under that id (`Blocks#reconcile_on`, #576). So the next
        # flush writes it once, with no conflict, from the same base
        # (`spans_window_spec.cr`'s added-line case; restoring the old ids
        # first was measured to change nothing).
        spans_written = nil.as({String?, String}?)
        commits_before = @db.commits
        merge = begin
          @notes.atomically do
            flushed = vouching_save(id, unpinned || @body_editor.text) { flush_keeping_accept!(id, unpinned) }
            record_edited_todo_lines!(flushed)
            spans_written = write_rich_spans!(id, flushed)
            flushed
          end
        rescue ex : Burl::NewerFileRefused | Burl::UnknownSchemaRefused | Burl::HeldElsewhereRefused | Burl::WriteRefused | Burl::QueueAhead
          raise ex if ex.is_a?(Burl::KeptInLog)
          raise ex unless kept_mode? || (queuing? && (Burl::WriteQueue.lock?(ex) || queue_waiting?))
          # The same for the lock under a queue (ADR-0074): the save asked
          # alone goes to the queue, and its writer raises `Burl::Queued`.
          # A newer burl owns the file (WLOG-8): the one window above is
          # refused before the save inside it runs, so the save is asked
          # alone, and its writer keeps it in the write log and raises
          # `Burl::KeptInLog`. The log keeps lines, not rich spans, so a
          # style change made here is not kept (plan 2320's backlog).
          BodyBlocks.flush!(@notes, id, @body_editor, @body_base)
        end
        recipe_inputs_body_written!(id, commits_before)
        recipe_saved_triggered!(id)
        # Any line this flush wrote may be drawn in another note as an
        # embed (plan note 188); see `StructuredKey`'s last entry.
        embeds_moved!
        if written = spans_written
          # Advanced together, so the next flush remaps from where this
          # one left off rather than re-applying this edit on top of
          # itself. Only once the window has committed.
          @rich_spans_stored, @body_text_at_load = written
          note_spans_unreadable!
        end
        @body_autosaver.saved
        # What is saved unvouched is not accepted, so the next save can be
        # judged on its own.
        @typed_buffer.loaded(@body_editor.text, @body_editor.object_id, unpinned || @body_editor.text)
        @tail_autosaver.edited
        # `Note` is an immutable struct and `@tree` holds a snapshot of
        # them taken at load time, so a body written to SQLite leaves the
        # tree's own copy of that note stale. Harmless while the body was
        # a hidden mode nobody re-entered often; a live bug now that
        # `#sync_body_to_selection!` reloads the editor from
        # `row.item.body` every time the selection comes back to a note
        # -- without this, typing, selecting away, and selecting back
        # would show the *old* text and then flush that old text over the
        # good one. It keeps `@expanded` and clamps rather than resets the
        # selection, and a body edit changes no ordering, so nothing moves
        # under the user.
        #
        # Only this note is re-read (plan 1509): a body flush writes no
        # other note's row (`resync_id_referrers!` writes only `links`), and
        # the tree holds notes rows alone. Re-reading every note cost
        # 22-38 ms a flush on 5,000 notes. `tree_flush_spec.cr` holds the
        # result equal to a full `@notes.all` re-read over a random run of
        # writes, and fails if a flush writes any other note's row. A note
        # that has moved or left the tree falls back to the full re-read.
        fresh = @notes.find(id)
        @tree.replace_items(@notes.all) unless fresh && @tree.replace_item(fresh)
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
          # The poll does not cover it, either way round. A write to this
          # note that landed before the tree re-read it above leaves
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
        #
        # #587: and on any flush while a conflict is standing, because a
        # flush can also *retire* one -- your own edit deleting the line
        # sweeps its row (`Blocks#merge_buffer`) -- and the footer kept
        # saying "1 marked line" until something else refreshed it. Not on
        # every flush, as `refresh_body_remarks!` below is: the refresh is
        # two queries, and with nothing standing a flush can only add a
        # conflict, which `merge.conflicts` reports.
        refresh_body_conflicts! if merge.conflicts > 0 || @queued_write_conflicts > 0
        # Plan 185 S2a: every flush, not only a colliding one -- a flush
        # that deletes a remarked line retires its remark (the triggers on
        # `blocks`), and the mark has to go with it.
        refresh_body_remarks!
        # Plan 409 slice 4: a flush moves this note's hash, and with it what
        # changed since you looked (app_seen.cr).
        refresh_seen!
        # The flush is what turned the typed text into `links` rows
        # (`Notes#set_body` -> `#sync_links!`), so it is also when the
        # links that resolved to *nothing* can have changed. Recomputed
        # here rather than per frame, and after the write rather than
        # before it, so the dimmed rows and the real ones describe the
        # same moment.
        refresh_dangling_links!
      end

      # The spans half of `#write_body!`'s window. Returns the stored
      # spans and the text they were remapped against when the column
      # was one this buffer could not read (the caller advances both
      # once the window commits), and nil otherwise.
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
      # ...and, when the merge DIVERGED, remapped onto the merged text
      # before they are written (#276, `#merged_spans`). Spans are offsets
      # into the buffer's text, and the note now spells different text.
      # This used to skip the write (#270), on the reasoning that writing
      # buffer offsets into other text is formatting over other words. It
      # was right about that and wrong that skipping avoided it: the column
      # then kept its LAST-SAVED offsets, which the merge had moved too,
      # and the reload read them back -- bold over "XXBo" where the person
      # had "Bold" (burl-ff on master; `spans_window_spec.cr`), and from
      # there into the buffer. `#write_body!`'s reload re-reads spans and
      # text out of the same row together, now both right.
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
      private def write_rich_spans!(id : Int64, merge : Blocks::BufferMerge) : {String?, String}?
        if @rich_spans_unreadable
          after = @body_editor.text
          remapped = merged_spans(RichText.write_back(@rich_spans_stored, true, @rich_spans, @body_text_at_load, after), merge)
          @notes.set_rich_spans(id, remapped)
          {remapped, merge.diverged ? merge.body : after}
        elsif @body_format == "richtext" || !@rich_spans.empty?
          @notes.set_rich_spans(id, merged_spans(RichText.write_back(nil, false, @rich_spans, "", ""), merge))
          nil
        end
      end

      # The buffer's spans as the merged note spells them: unchanged when
      # the merge kept the buffer's text, and otherwise carried through the
      # merge by line identity (`RichSpans.through_lines`), each run's ends
      # on the same lines they were on -- the other writer's added text
      # styled exactly as typing it there would be (burl-fb, AC 3), a run
      # over a line they removed shrunk or dropped.
      #
      # A line typed since the last save has no id in the buffer; it is
      # named by the id the merge minted for it (`BufferMerge#buffer_ids`),
      # so its styling is carried to it (#276's follow-up, note 664: it was
      # matched to nothing and dropped).
      private def merged_spans(json : String?, merge : Blocks::BufferMerge) : String?
        return json unless merge.diverged
        buffer = @body_editor.line_ids.map_with_index do |line_id, row|
          {line_id || merge.buffer_ids[row]? || "", @body_editor.line(row)} # rule:newlinespans
        end
        Burl::RichSpans.through_lines(json, buffer, merge.blocks.map { |b| {b.stable_id, b.text} })
      end

      # --- ADR-0015: somebody else is writing to this .burl -------------
      #
      # How long the footer says so for, in frames. Long enough to be
      # read at a glance, short enough that a working session with an
      # assistant is not a permanently-lit status line.
      EXTERNAL_CHANGE_FRAMES = 150

      # How many frames a reload counts as a reason to redraw: its own and
      # the next, which is where a relayout lands (`#repaint_hint?`).
      EXTERNAL_CHANGE_HINT_FRAMES = 2

      # How long the database must go on being unreadable before the
      # footer says so (#311).
      #
      # **Seconds, not frames** (#351). `Pacer` slows an idle window, and
      # a torn read against a clean buffer is the idle case, so a frame
      # count would stretch. `#elapsed` does not care what the frame rate
      # is, and unlike `Raylib.get_time` it is the clock the render harness
      # can hold still.
      #
      # A real save costs a frame or two and must stay invisible. Two
      # seconds of *continuous* failure is a file being rewritten over and
      # over, or one that has stopped being a database.
      # Why: docs/design/app/external-change.md#torn-read-seconds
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
      # A failed *read* is silent without `Footer::UNREADABLE`: nothing on
      # screen contradicts the stale contents. A failed *write* is not
      # silent, because the save indicator already says `unsaved`, truly,
      # and writers on one `.burl` refuse each other constantly. What does
      # get a word is a write a person asked for and did not get:
      # `#refuse_write!` and `Footer.write_refused`.
      # Why: docs/design/app/external-change.md#no-write-footer

      # Once a frame: has another connection committed since we last
      # looked, and if so, does this app's view of the database still
      # match it?
      #
      # Two questions rather than one, because they have different costs.
      # `Database#observed_version` is one `PRAGMA` plus a counter and
      # answers "has *anything* changed" — cheap enough to sit beside the
      # `stat` and the `COUNT(*)` already here. `#reload_from_disk!` reads
      # every row and answers "has anything changed *that we are
      # showing*", which is only worth asking once the first says maybe.
      #
      # ## Why this reads a file that is sometimes not a database (#311)
      #
      # This method is an outside observer of ADR-0011's
      # checkpoint-truncate-append window. The truncate and the append
      # happen behind SQLite's back, so SQLite's locking cannot cover them,
      # and a read here can raise `database disk image is malformed`.
      # Why: docs/design/app/external-change.md#outside-observer
      #
      # ## Why the version is consumed *after* the reload and not before
      #
      # Why: docs/design/app/external-change.md#version-consumed-after
      #
      # So the failed poll leaves `@db_data_version` where it was and the
      # next frame tries the whole thing again, against a
      # window that lasts milliseconds. `@db.data_version` can raise for
      # the same reason and sits above anything being consumed, which is
      # why one rescue covers both.
      #
      # ## The failure this rescue could never have caught (#319)
      #
      # A read that does not raise: a connection pinned to one frozen
      # snapshot answers every poll consistently and wrongly. That cannot
      # be detected here, so it is prevented, in `Database#data_version`
      # and `WriteTransaction.open`.
      # Why: docs/design/app/external-change.md#pinned-snapshot
      #
      # ## Why `observed_version` and not `data_version` (plan 284)
      #
      # The pragma never moves for this connection's own commits, and a
      # drain received by the Serve panel is one: it runs on this very
      # `@db`. `Database#observed_version` argues it and counts it.
      #
      # `SQLite3::Exception` specifically, never a bare `rescue`: a nil
      # dereference inside the reload is a bug in burl, and
      # `Burl::Cli.run` already argues at length why a bug that prints one
      # tidy line is a bug nobody reports.
      private def detect_external_change! : Nil
        version = @db.observed_version
        if version == @db_data_version && !@reload_incomplete
          @torn_read_since = nil
          return
        end

        # Another writer moved the file: the "+ copy" rows may be about
        # bytes that changed under them (plan 418 slice 1b, finding A).
        invalidate_svg_reoffers!
        # An older burl may have kept changes in the write log meanwhile
        # (ADR-0070 section 4, plan 2320 WLOG-9): applied before the change
        # is adopted, so the reload below shows them within a frame or two.
        # A file this build may not write is left alone, and an empty log
        # costs one query.
        Burl::WriteLog.replay!(@db.db)
        say_kept_not_moved_after_change!
        adopt_external_change!(version)
      rescue ex : SQLite3::Exception
        # Adopting flushed first, and the flush was refused for want of a
        # signature (burl-fable item 1): a refused write, which pauses
        # signing after a silent agent, and no torn read.
        return note_write_refused!(ex) if ex.is_a?(Burl::Identity::SignRefused)
        # The other writer is mid-save and the file is briefly not a
        # polyglot (ADR-0011 accepts that; ADR-0017's title concedes it).
        # Nothing is consumed, so the next frame retries.
        #
        # Still on this method rather than on the one below, and that is
        # the placement rather than an accident of where the code was:
        # `@db.data_version` above can raise for the identical reason,
        # and one rescue covering both is what the paragraph headed "Why
        # the version is consumed *after* the reload" already argues for.
        #
        # A run of them counts toward the latch as any failed read does (Paul,
        # REVIEW 2791 item 1): a real save tears a read for a frame or two,
        # never two seconds, and a file only this reload finds broken is
        # called damaged. Only a read that found the file damaged counts
        # (`DAMAGED_READ_CODES`): this rescue covers the log's replay and the
        # flush, whose disk-full or permission errors are no damage, and a
        # lock or a refusal is a torn read as before.
        survive_damage?(ex) if DAMAGED_READ_CODES.includes?(ex.code & 0xff)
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

      # The work, one method down so the method above can be the boundary.
      # `#write_body!` sits under `#flush_body!` for the same reason.
      private def adopt_external_change_work!(version : Int64) : Nil
        # Any outside commit, a drain included, can bring attribution rows
        # for text that did not change (app_author_card.cr).
        forget_author_card!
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
        # Read before anything is adopted, so a failed read leaves nothing
        # half done for the next frame's retry.
        seen_clock = Burl::Seen.new(@db.db, @notes).clock
        views_before = @view_notes
        loads = @body_loads
        notes_moved = reload_from_disk!
        # A rebuilt buffer has already run every refresh in this method
        # against the rows just adopted, so none of them runs twice.
        reloaded = @body_loads != loads
        # Seen and the dangling list (below) run only when what they read
        # moved: a notes row, or for seen its own rows and switch
        # (`Seen#clock`). Each outside write bumps the version twice, for
        # its commit and for its writer's tail save, and the tail save
        # moves neither. Measured 2026-10-30 on master fff81387, 12
        # appends to the open 1080-line note ran each refresh 36 times.
        refresh_seen! if !reloaded && (notes_moved || seen_clock != @seen_clock)
        # #338, and it has to be here rather than inside
        # `#reload_from_disk!` -- which is the whole point of the line.
        # A concurrent write that collides on a line leaves the body
        # holding what the person at the screen already had, so `Notes`
        # compares *equal*, that method takes its early return, and the
        # only thing that moved is a row in `write_conflicts`. Refreshed
        # off the version bump instead, which is the fact that is
        # actually true: something wrote to this file.
        unless reloaded
          refresh_body_conflicts!
          refresh_body_remarks!
        end
        # ...and the saved-view band (#507), hoisted here for the reason
        # the two lines above were (#543).
        # Why: docs/design/app/external-change.md#wrong-gate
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
        # one the field's name claims: did `#observed_version` move,
        # and did this session finish adopting the move.
        @db.note_external_change! if version != @db_data_version
        # Another writer may have moved a line an open note embeds (plan
        # note 188). The card's layout needs nothing here: a write that
        # moved a line changed its note's row, so `#reload_from_disk!`
        # rebuilt the tree's rows, which `#embed_writes_key` names. This
        # used to bump `@embed_generation` as well, on every commit, the
        # tail save's included, and so re-laid out every open note, card
        # or not (BUG REPARSE, note 815).
        # The CONTEXT column's embed rows are on the dangling list's clock,
        # so they are re-read here, or a line deleted elsewhere would
        # vanish from the body's card and stay live in LINKS OUT. A view
        # moves no notes row the tree holds, but a link can resolve to its
        # title (`Notes#resolve_title`), so the views the seed above just
        # read count as well.
        refresh_dangling_links! if !reloaded && (notes_moved || @view_notes != @dangling_views)
        @seen_clock = seen_clock
        @dangling_views = @view_notes
        @db_data_version = version
        @torn_read_since = nil
        # MR-PANE (note 1068): an answer an agent or another window gave
        # while the proposal pane is open shows there at once.
        refresh_proposals! if @mode == Mode::Proposals

        # Only once one of the two found a real difference. Announcing a
        # change that did not reach the screen would be noise.
        #
        # The undo stack loses steps for the notes half alone. An undo
        # whose closures predate somebody else's *note* edit does not
        # fail loudly when replayed -- it silently writes captured rows
        # back over their work (see `EditController#clear_history!`) --
        # but nothing on that stack has ever touched the `shaders`
        # table, so throwing the user's undo away because an assistant
        # saved an icon would be a cost with nothing bought by it. And
        # only the steps naming a note that moved (BUG UNDOCLEAR).
        drop_undo_for_outside_write!(notes_moved, views_before)
        return unless notes_moved || shaders_moved
        @external_change_frame = @frame
        # For the frame ring: this frame carries the adopted version, so
        # a driver can match the write by identity (plan 1509).
        mark_external_adoption!(version)
      end

      # A frame in which the database could not be read, opening a run if
      # one is not already open (#311).
      #
      # Both rescues call this, and both can fire in one frame. `||=` makes
      # that harmless: a run's *start* cannot be reached twice.
      # Why: docs/design/app/external-change.md#torn-read-guard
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
      # the place but only replaces the tree's items and fires
      # `on_notes_changed`.
      # This is the third thing: same file, same place, new contents.
      #
      # Its callers are the version bump and the two conflict resolutions
      # (`app_conflicts.cr`, `app_write_conflicts.cr`). A caller arriving
      # from a write *it* just made must flush before making it.
      # Why: docs/design/app/external-change.md#reload-callers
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
        @frame_trace.time(:reload) do
          Burl::Trace.tracer.span("burl.ui.reload_from_disk") do |span|
            changed = adopt_database_rows!
            span.attributes["burl.ui.changed"] = changed
            span.attributes["burl.ui.note_count"] = @tree.items.size
            changed
          end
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
        before = @tree.items
        if !@reload_incomplete && fresh.sort_by(&.id) == before.sort_by(&.id)
          @notes_moved_ids = Set(Int64).new
          return false
        end
        # Which notes the other writer changed, so the open note re-lays
        # out only when it, or a note it embeds, is one of them (BUG
        # REPARSE, note 815). A retry of an unfinished run cannot tell
        # (the tree may already hold `fresh`), so it counts as every note.
        retrying = @reload_incomplete
        @notes_moved_ids = retrying ? fresh.map(&.id).to_set : moved_note_ids(before, fresh)
        # What an outside write takes from the undo history (BUG UNDOCLEAR,
        # `app_undo_scope.cr`): nil on a retry, which cannot see a removed row.
        @undo_scope = retrying ? nil : Burl::UI::App.undo_scope(before, fresh, @notes_moved_ids)

        # ## Everything past here mutates, and any of it can raise
        #
        # This method reads the database several more times after the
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
        #
        # Refused at once under a held lock (plan 285, note 400), and the
        # refusal still raises: `#detect_external_change!`'s rescue keeps
        # `@reload_incomplete` for the next frame, before anything here
        # replaced the tree or the buffer. At the ordinary timeout this
        # froze each frame 5 s while a dirty buffer met a held lock.
        #
        # While signing is paused the body cannot be written until Ctrl+S
        # (`#sign_paused?`), so the flush is not tried, and its refusal
        # does not stop every frame's adoption (burl-fable item 4): the
        # other rows are adopted and the buffer is kept as typed, held for
        # the flush that merges it against its base (#270).
        # Typing that waits in the queue behind a run is held the same way.
        held = (sign_paused? && (@body_autosaver.dirty? || body_differs_from_base?)) || typing_waits_behind_run?
        flushed = @body_autosaver.dirty? && !held
        Burl::WriteTransaction.with_busy_timeout(0) { flush_body! } if flushed

        # By id, not by index: `replace_items` clamps `@selected` by
        # *index*, so a note inserted above the selection would silently
        # leave a different row highlighted -- the same bug the
        # drag-to-reparent work found by looking at a golden and noticing
        # the wrong row was blue.
        selected_id = @tree.selected_row.try(&.item.id)
        # Re-read only after a flush, which may have written to `fresh`
        # (and `flush_body!` re-snapshots the tree from its own query).
        # Otherwise `fresh` is what a second read would return, and on a
        # big notebook the read is the cost: every body, every write.
        keep_place_replace!(keep_place_capture(before), flushed ? @notes.all : fresh, selected_id)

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
        # EditRemark too (plan 185 S2d, burl-ff's F3): a remark being typed
        # borrows the keyboard, not the body, so the body reloads under it
        # exactly as it does under the caret, and an editor whose line the
        # outside write deleted closes with its draft on the clipboard.
        if @mode == Mode::EditBody || @mode == Mode::EditRemark
          reload_body_preserving_caret! unless flushed || held
        elsif !editing_body? && !held
          # A write to another note leaves this one's row equal, and a new
          # buffer would re-parse and re-lay out all of it for nothing
          # (BUG REPARSE: twice per outside write, on any note). The
          # refreshes that read other notes -- dangling links, remarks,
          # conflicts, seen -- still run in `#adopt_external_change_work!`.
          reload_body_from_tree! if retrying || open_note_moved?
        end
        drop_remark_for_lost_line! if remark_editing_line && !remark_line_present?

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

      # The notes the last `#adopt_database_rows!` found changed: added,
      # removed, or any column different. Empty when nothing was. Read by
      # `#open_note_moved?`.
      @notes_moved_ids = Set(Int64).new

      # The notes whose undo steps the last outside write drops: those it
      # changed and their parents, old and new. Nil means it cannot say
      # (a retried run), so the whole history goes, as before UNDOCLEAR.
      @undo_scope : Set(Int64)? = nil

      private def moved_note_ids(before : Array(Note), fresh : Array(Note)) : Set(Int64)
        old = before.to_h { |note| {note.id, note} }
        moved = fresh.reject { |note| old.delete(note.id) == note }.map(&.id).to_set
        moved.concat(old.keys)
      end

      # Does the open note need a new buffer? Yes when its row changed,
      # and when the pane no longer shows the selected note (it was
      # removed, or nothing was open).
      private def open_note_moved? : Bool
        id = @body_note_id
        return true unless id && @tree.selected_row.try(&.item.id) == id
        @notes_moved_ids.includes?(id)
      end

      # Reload the body pane's state from the tree's current snapshot of
      # the selected row.
      #
      # Extracted from `#sync_body_to_selection!`, which cannot be reused
      # wholesale here: it returns early when the selected id has not
      # changed, and that is precisely this case -- same note, different
      # contents. Its other jobs (committing a table cell, leaving and
      # flushing the editor, resetting the scroll, the matrix and the
      # calendar) belong to a selection *move* and would be wrong here,
      # where the reading position should survive.
      # How many buffers `#reload_body_from_tree!` has built, so a caller
      # can tell whether the refreshes that method ends with have run.
      @body_loads = 0_u64
      # What the last adopted outside change saw of the seen rows and of
      # the views (`#adopt_external_change_work!`). Nil until the first,
      # so the first refreshes both.
      @seen_clock : String? = nil
      @dangling_views : Array(Note)? = nil

      private def reload_body_from_tree! : Nil
        @body_loads &+= 1
        # The reading caret by line, put back after the rebuild below
        # (CARETBOUNCE C1, `#restore_read_line_anchor!`).
        read_at = read_line_anchor
        # And where it sat on screen, for C3 (`app_caret_anchor.cr`). The
        # reading view keeps it here: an outside write reaches it through
        # this reload without `#reload_body_preserving_caret!`, which keeps
        # the editor's after its own caret move.
        prior_note = @body_note_id
        row = @tree.selected_row
        # Measured only when the reload stays on the same note, the one
        # case `#defer_caret_screen_row!` below uses it in. Moving to
        # another note used to measure the old one's caret anyway, and
        # after an edit that lays the whole old note out again: 151-169 ms
        # of the 3,000-line note when a link was followed with the editor
        # dirty, thrown away (plan 1509, the dirty switch).
        read_screen = editing_body? || row.try(&.item.id) != prior_note ? nil : caret_screen_row_to_keep(prior_note)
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
        @body_editor, @body_base = readable_body_blocks(row, same_note: @body_note_id == prior_note)
        # #338's marks belong to the note this buffer now holds, and
        # they decide the pane's own geometry (`#body_gutter_w`), so
        # they are re-asked here rather than left to the draw pass. This
        # method is the selection load *and* the reload, so once covers
        # both -- the same sentence the block ids above are seeded under.
        refresh_body_conflicts!
        refresh_body_remarks!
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
        forget_view_switch_row_if_back_in_list!
        # What changed since you looked, which is also how a leave clears the
        # note just left (plan 409 slice 4, F7). After the format, which
        # decides whether its lines are marked.
        refresh_seen!
        # The note now open starts its dwell; the same note reloaded keeps it.
        @seen_dwell.arrive(@body_note_id)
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
        @typed_buffer.loaded(@body_text_at_load, @body_editor.object_id)
        refresh_dangling_links!
        restore_read_line_anchor!(read_at)
        # The position the last Escape kept is held by line, so the rebuild
        # only has to drop it for another note or a line that is gone (plan
        # 285 D1).
        restore_read_kept!(prior_note)
        # Always set, so a keep pending for another note never survives a
        # switch to this one.
        defer_caret_screen_row!(@body_note_id, prior_note == @body_note_id && !editing_body? ? read_screen : nil)
      end

      # `#reload_body_from_tree!` for a buffer somebody is *in* (#270):
      # same wholesale reload, with the caret put back where it was --
      # `TextEditor#move_to` clamps, so a caret past the new text's end
      # lands on the nearest position that exists.
      #
      # "Where it was" is the caret's LINE, by its stable id, not its row
      # number (CARETBOUNCE, C2, measured in note 1523). This reload is how
      # an outside write reaches the open note (`#adopt_database_rows!`),
      # and the row number survived it while the lines under it moved: ten
      # lines written above the caret left it on row 29, now ten lines
      # earlier in the note, and the next keystroke went there. Only when
      # the line itself is gone does the old row stand in.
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
        line_id = @body_editor.line_id(cursor.row)
        # Where the caret sat on screen, kept after the rebuild (C3,
        # `app_caret_anchor.cr`).
        screen = caret_screen_row
        before = @body_editor
        reload_body_from_tree!
        # The same note, rebuilt: a line cut before the outside write still
        # carries its id when it is pasted after it (REMARKFOLLOW).
        @body_editor.adopt_cut(before)
        # The text was replaced under the editor (an external write: an MCP
        # client, a drain), so the recipe completer's list, which is rows
        # of the old text, closes; the caret re-derives it on the next
        # editing frame (plan 430, BUG UPCRASH; burl-support2's R1).
        close_recipe_complete!
        # One row answers: the rebuilt buffer is the note's `blocks` rows,
        # whose `stable_id` is UNIQUE file-wide (migrate.cr), so no twin
        # can pull the caret elsewhere (burl-support's K1).
        line = line_id.try { |id| annotation_buffer_row(id) } || cursor.row
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line, cursor.col))
        keep_caret_screen_row!(screen)
      end

      # --- text: one pair of primitives, not seven raw raylib calls ---
      #
      # Every piece of text in the app goes through `#draw_text` and
      # `#measure_text` (and `app_draw.cr` calls them too, same class
      # reopened), which hand it to `@faces`. The drawn glyphs and the
      # measured width must come from an identical (font, size, spacing)
      # triple, and a face is an argument, never a mode:
      # `RaylibCompose::FaceSet` says why for both. `Int32` in and out,
      # so callers keep the integer pixels the layout math is written in.
      private def draw_text(text : String, x : Int32, y : Int32, size : Int32, color : Raylib::Color,
                            face : Fonts::Face = Fonts::Face::Regular) : Nil
        color = adapted_ink(text, x.to_f32, y, size, color, face)
        @faces.draw(text, x.to_f32, y, size, color, face)
      end

      # The same call with a `Float32` x, for the one caller that has a
      # sub-pixel position worth keeping: a row split into
      # `[slot][title]` places the title at `TEXT_X + pen_advance(prefix)`,
      # and rounding that here would move every title by up to half a
      # pixel against the single `DrawTextEx` the split replaced -- a
      # failing golden at `MAX_DIFF_PIXELS=0`, not a preference. A second
      # name rather than a union parameter, so each call site says which
      # discipline it follows.
      private def draw_text_at(text : String, x : Float32, y : Int32, size : Int32, color : Raylib::Color,
                               face : Fonts::Face = Fonts::Face::Regular) : Nil
        color = adapted_ink(text, x, y, size, color, face)
        @faces.draw(text, x, y, size, color, face)
      end

      # Where the pen stands after `text` -- the companion of
      # `#draw_text_at`, and not `#measure_text`: see
      # `RaylibCompose.pen_advance` for why those are different numbers.
      private def pen_advance(text : String, size : Int32,
                              face : Fonts::Face = Fonts::Face::Regular) : Float32
        @faces.advance(text, size, face)
      end

      # Rounded, not truncated: this is a width in pixels, and
      # `#visual_column_for_pixel` compares it against a click position.
      # See `RaylibCompose::MeasureCache`.
      private def measure_text(text : String, size : Int32,
                               face : Fonts::Face = Fonts::Face::Regular) : Int32
        @faces.measure(text, size, face)
      end

      # `#measure_text` of each prefix of `text`, in one pass: element k is
      # `measure_text(text[0, k + 1], size, face)`. See
      # `RaylibCompose.measure_prefixes`.
      private def measure_prefixes(text : String, size : Int32,
                                   face : Fonts::Face = Fonts::Face::Regular) : Array(Int32)
        @faces.measure_prefixes(text, size, face)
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
        # A filter that matches nothing leaves the note that was open open
        # (REVIEW 1751, frame filter-2-no-match).
        return if id.nil? && tree_filtering?
        if id == @body_note_id
          # Plan 285: a SCRIPTED door into the editor on the note already
          # shown. A real one is undone, the same frame, by the last line
          # of `#update`; a `BURL_UI_SCRIPT` runs every step before the
          # first `#update`, so `edit-body,type:Z` on a selected archived
          # note typed Z into the buffer and its flush stored it (measured
          # on master d77fe007). A script step runs this sync between
          # steps, so refusing here closes that; it says the same as the
          # end of `#update` does (an archived note speaks, held is silent).
          @mode = Mode::Tree if @mode == Mode::EditBody && editor_refused? && gesture_refused?("edit")
          return
        end

        # Plan 369 slice 3: the Updates view closes when the selection
        # moves, and '← Updates' stays only on the note a row opened.
        updates_selection_moved!(id)
        # The To accept page closes with it (REVIEW 3101).
        close_to_accept_page!

        # #213: the selection is leaving the note a table cell is being
        # edited in, so the cell is written *now*, while the buffer it
        # was numbered against is still the one loaded. This is the same
        # gap the `EditBody` flush below closes, one surface further in
        # -- and it is the reason `#commit_table_cell!` exists as
        # something other than a keybinding. Arrowing off a note
        # mid-edit keeps the cell, exactly as arrowing off it mid-
        # sentence keeps the sentence.
        commit_table_cell! if table_cell_focused?
        # Plan 308's field, for the same reason. A commit that refuses
        # keeps its field open, which a note being left cannot do, so
        # what was typed becomes the field's Esc draft instead.
        cancel_question_field! if question_field_focused? && !commit_question_field!
        # A remark's draft, kept for the session rather than written (plan
        # 185 S2d). In any mode, not only `EditRemark`: a click outside
        # leaves the editor open and unfocused, and it is that click that
        # moved the selection. Parking returns the keyboard to `EditBody`,
        # so the line below then leaves the editor as it always has.
        park_remark!

        # Note 400 (coordinator, 2026-10-07): a leave refused under a held
        # lock refuses the selection change. The tree goes back to the
        # note being edited and the buffer stays loaded, unsaved, for the
        # autosave's retry; the footer says `waiting N s`. Carrying the
        # buffer to another note was the alternative, and was ruled out.
        #
        # Outside the editor the buffer is dirty only when a Tree-mode edit
        # (a tick, a quadrant move) had its flush deferred by the lock, and
        # it gets the same: flushed now, or the selection refused. Not for
        # a note that is gone, which is the resurrection the paragraph
        # above guards against.
        kept = if @mode == Mode::EditBody
                 leave_body_editor!
               elsif @body_autosaver.dirty? && @body_note_id.try { |b| @notes.find(b) }
                 flush_body_or_defer!
               else
                 true
               end
        unless kept
          @body_note_id.try { |held| @tree.select_item(held) }
          return
        end
        # The leave is final here: the note being left counts as looked at
        # (plan 409 slice 4, Q1). A no-op unless the file's switch is on.
        record_note_seen!(@body_note_id)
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
          @nav_history << NavEntry.new(from)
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
      #
      # An entry with a place (a same-note follow, app_nav_place.cr) goes
      # back to that place in the note too; a leave refused under a held
      # lock keeps the entry for the next press.
      def navigate_back! : Nil
        return unless entry = @nav_history.pop?
        # Not through `#navigate_to!`, which would push the note we are
        # leaving onto the very stack we are unwinding -- back, then
        # back again, would bounce between two notes forever.
        @tree.reveal(entry.note)
        sync_body_to_selection!
        place = entry.place
        return unless place && entry.note == @body_note_id
        @nav_history << entry unless return_to_place!(place)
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
          # A verb's words follow to its note, as a link does (plan 430,
          # VERBLINKS item 2, app_verb_links.cr).
          return if follow_verb_at?(@body_editor.cursor.row, @body_editor.cursor.col)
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
        # A note that waits in the window's queue resolves too, and opens
        # as any note does (plan 2623 slice 2b).
        id = @notes.resolve_ref(ref) || return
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
        # Plan 369: a question result's tint lasts until the next click,
        # this one included. First, so the click that opens a question
        # sets a fresh one after it.
        clear_asked_tint!
        # #213: a click anywhere that is not the cell the caret is in
        # commits that cell first. Here rather than inside one of the
        # arms below because *every* arm is "somewhere else" -- a tree
        # row, a backlink, another cell, the blank space under the table
        # -- and the one thing none of them may do is discard what
        # somebody typed. See `#commit_table_cell_on_click!` for why
        # commit and not cancel, and for the same-cell test that stops a
        # second click inside the focused cell resetting its caret.
        commit_table_cell_on_click!(px, py) if table_cell_focused?
        # Plan 308's field, for the same reason; a no-op with none open.
        commit_question_field_on_click!(px, py)
        # Plan 1009's table filter field: the filter stays as typed.
        leave_table_filter_on_click!(px, py)
        leave_board_naming_on_click!(px, py)
        # #507 AC 8'"'"'s "or blur", beside #213'"'"'s rule above and for the
        # identical reason: every arm below is somewhere else, and none
        # of them may discard what somebody typed. Committing rather than
        # cancelling, for `#commit_table_cell_on_click!`'"'"'s reason -- a
        # person who typed a query and clicked a result meant the query.
        blur_view_query_on_click!(px, py)
        # The footer's click targets (`#footer_target_clicked!`: the
        # conflicts chip, the changes chip, the bell), checked before every
        # pane arm because they are in none of them -- the footer is below
        # `content_h`, so a press here would otherwise fall through to
        # whichever arm's rectangle reaches furthest down.
        #
        # Each is false on a frame that did not draw it. It returns rather
        # than falling through, for `#update_context_menu`'s reason: a click that
        # both went somewhere *and* reselected a row underneath would
        # make the gesture do two things.
        #
        # The controls outside the panes (`PaneChrome`), the row above the
        # open note among them: inside the body pane's rectangle and not the
        # body, `#in_body_pane?` starts below it.
        return if pane_chrome_clicked!(px, py)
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
          # Plan 369 slice 3's view and its '← Updates', ahead of the body
          # arms and the guidance box on that box's reasoning: the view has
          # no note text under it, and the link floats over a note's first
          # line, which would otherwise take the press. See `#updates_press!`.
        elsif pane_page_press!(px, py)
          # Consumed by the To accept page or the Updates view, its link, or
          # the tree click that closes either.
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
          if reading_body_chrome_press!(px, py)
            # SLICE NAVREMARKS: a markdown note's reading view answers a
            # press on a remark triangle or an open card here, and the note
            # stays in the reading view (app_reading_remarks.cr). First, for
            # #338's reason below: the gutter can mean nothing else, and a
            # press on a card left to fall through would enter the editor.
            nil
          elsif block = body_mark_at(px, py)
            open_line_conflict!(block)
          elsif trigger_body_action_at?(px, py) || follow_body_link_at?(px, py)
            # Answered: a link followed or a box ticked.
            #
            # A follow that landed in the editor -- an embed card's header
            # (plan 188, slice 3), or a `burl://` link with a line -- has
            # put the caret at that line in ANOTHER layout, while the button
            # is still down over this one's pixel. The latch swallows the
            # rest of the hold, as it does for the press that enters the
            # editor below; without it the hold dragged a selection from
            # the cited line to wherever the pointer sat in the new note
            # (measured on a real display: "It also points at ..." through
            # "draw," selected, the caret after "draw,"). An assignment
            # rather than an `if`: a click that stayed in nav mode is a new
            # gesture, and a new gesture clears the latch anyway.
            @body_word_selected = editing_body?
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
          # #476: a click on the tree gives it back the keys. A click in a
          # gap beside the body pane lands here too, and is not a tree click
          # (`#handle_tree_click`'s x guard, BUG GUTTERCLICK).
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
        # A right-click ends any left-button tree gesture in progress
        # (#581). Whatever it opens owns `#update` from here, so the left
        # button's release is never seen by `#handle_tree_mouse`: the
        # pressed row and its hold survived, and the press that later
        # dismissed the menu carried them on into a drop. Here, at the one
        # door every right-click menu goes through, rather than at each of
        # its callers -- the tree, the body, CONTEXT and the drawer all
        # arrive here.
        cancel_drag
        @press_in_views_band = false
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
        if updates_right_click(px, py)
          # The Updates view's row menu (plan 369 slice 5).
        elsif in_search_drawer?(px, py)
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
      # any other click on a row selects it. Reached only through
      # `#handle_click`, which real mouse handling, a drag's release and
      # `#run_script`'s `"click:x:y"` steps all call, the same "one path,
      # not a scripted-only back door" rule `build_actions` follows above,
      # just not foldable into that table since it takes coordinates
      # rather than being zero-argument.
      def handle_tree_click(px : Int32, py : Int32) : Nil
        # Below `#content_h` is not more tree: it is the offer strips and
        # the search drawer when they are up, then the footer. Rows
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
        # Nor is beside the tree (plan 285 BUG GUTTERCLICK): a click in the
        # gap either side of the body pane reaches here through
        # `#handle_click`'s last arm, and selected the row level with it.
        return unless @panes.tree.contains?(px, py) # rule:gutterclick
        row_index = @tree_scroll.offset + (py - top) // ROW_HEIGHT
        rows = @tree.visible_rows
        return unless row = rows[row_index]?
        # Everything left of the title toggles: the indent and both gutter
        # cells. Derived from `#title_pen_x`, the expression the draw pass
        # uses, never an estimate (#126, #208).
        # Why: docs/design/app/tree-input.md#tree-click-toggle-zone
        if tree_toggle_zone?(row, px)
          @tree.toggle_expand(row.item.id)
          # A second click on the expand marker is a second *toggle*, not
          # a rename -- so it must not leave a token behind that the next
          # click on the row's text could pair with. Cleared rather than
          # left alone: expand, collapse, then click the label should
          # select, not rename.
          @double_click.forget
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

      # Does this click on `token` complete a double-click? Every caller
      # (the tree, the file browser, the import picker, word selection)
      # asks the one `RaylibWidgets::DoubleClick`, which says why a token.
      private def double_click?(token : String) : Bool
        @double_click.click(token)
      end

      # The id of whichever tree row sits under (`px`, `py`), or nil off
      # the row band entirely -- the mouse-down half of drag-to-reparent;
      # `handle_tree_click` above is the analogous "and then do something
      # with it" for a plain click, kept separate because a press doesn't
      # yet know if it's going to become a click or a drag.
      # Is a press at `px` on `row` in its disclosure triangle's zone --
      # the indent and both gutter cells left of the title, on a row with
      # children? `#handle_tree_click` toggles there, and `#tree_press!`
      # never arms the hold there (Open 365, the support seat's finding):
      # a slow press on a triangle is still a click on it, because Paul's
      # "a drag needs intent" is about carrying a note, not about opening
      # one. One predicate so the two cannot disagree about the zone.
      private def tree_toggle_zone?(row, px : Int32) : Bool
        row.has_children && px < title_pen_x(row, @settings.font_size)
      end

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

      # The indent depth the pointer's horizontal position is asking for:
      # the deepest depth whose drop line starts at or left of `px`, so a
      # pointer on a drawn line asks for that line's depth (#139).
      # `TreeView#drop_target` clamps this into whatever's structurally
      # possible at the target gap, so over-asking (dragging far to the
      # right) needs no clamp here.
      #
      # The walk stops if a level adds no width, which would otherwise
      # never end.
      private def desired_depth_for(px : Int32) : Int32
        depth = 0
        here = drop_line_x(0)
        while (deeper = drop_line_x(depth + 1)) <= px && deeper > here
          depth += 1
          here = deeper
        end
        depth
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
      #
      # A drop that moves nothing writes nothing (plan 285's backlog,
      # burl-ff's pass on lane-busy2): a drop back between the note's own
      # neighbours, under its own parent, is not a move at all, so it
      # neither rewrites the sort key nor pushes an undo entry, and the
      # footer stays as it was. And the tail is armed only when
      # `move_selected_to` says it moved something, as the keyboard's
      # indent, outdent and reorder already do (an archived note dropped
      # inside the Archive moves nothing either).
      private def commit_drag(target : RaylibWidgets::TreeView::DropTarget(Note)?) : Nil
        return unless target
        return if (row = @tree.selected_row) && drop_in_place?(row.item, target)
        key = @notes.sort_key_between(target.prev_sibling.try(&.sort_key), target.next_sibling.try(&.sort_key),
          under: target.parent_id)
        begin
          @tail_autosaver.edited if @ctl.move_selected_to(target.parent_id, key)
        rescue Notes::CycleError
        end
      end

      # Whether `target` is the gap `note` already sits in: the same
      # parent, and the same siblings either side of it.
      private def drop_in_place?(note : Note, target : RaylibWidgets::TreeView::DropTarget(Note)) : Bool
        return false unless target.parent_id == note.parent_id
        siblings = @notes.children(note.parent_id).reject { |n| n.id == note.id }
        before = siblings.reverse_each.find { |n| n.sort_key < note.sort_key }
        after = siblings.find { |n| n.sort_key > note.sort_key }
        target.prev_sibling.try(&.id) == before.try(&.id) && target.next_sibling.try(&.id) == after.try(&.id)
      end

      # Abandons an in-progress drag, leaving the tree exactly as it was.
      # A plain state reset, and deliberately not a "move it back" --
      # nothing has been moved yet, which is the whole reason a drag can
      # be cancelled at no cost.
      private def cancel_drag : Nil
        @press_item_id = nil
        @drag_item_id = nil
        @drag_target = nil
        @drag_pointer = nil
        @tree_hold.cancel
      end

      # The row a hold has lifted and no movement has yet dragged, for
      # `app_draw.cr` to raise (Open 365, frame 2 on note 271). Nil for a
      # dragging row: from the first frame of the drag it is drawn as a
      # drag, which is what `@drag_item_id` already says.
      private def tree_lifted_id : Int64?
        @press_item_id if @tree_hold.phase.lifted?
      end

      # Mouse-down/drag/up over the tree pane, all in one place since the
      # three phases share state no single frame's input has on its own:
      # press records a candidate row and where the pointer started;
      # holding still for `HoldToDrag::DEFAULT_HOLD_SECONDS` lifts the
      # row and selects it; movement past `DRAG_THRESHOLD_PX` after the
      # lift becomes a real drag (`@drag_item_id` set, `@drag_target`
      # recomputed every frame for `app_draw.cr`'s insertion-line
      # visual). Release commits a real drag, does nothing after a lift
      # that never moved, and otherwise falls back to `#handle_click` at
      # the press point -- including a press that moved before it
      # lifted, which is the whole of Open 365: movement alone no longer
      # drags. `RaylibWidgets::HoldToDrag` holds the phases and why.
      #
      # The three arms are methods of their own so `app_script.cr`'s
      # `tree-press:`, `tree-move:` and `tree-release:` steps drive the
      # same code a real mouse does, with the clock as an argument --
      # a script runs before the first frame, so a hold can only be
      # scripted by saying how long after the press each step lands.
      private def handle_tree_mouse : Nil
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # The pane, not its x-band (#211). Below `#content_h` is not tree
        # (the offer strips, the search drawer, the footer), and every one
        # of the three gestures this guard
        # gates -- the context menu, the press half of a drag, the wheel
        # -- already had to decline a y down there on its own account
        # (`#tree_item_at` and `#handle_tree_click` both open with the
        # same `py >= content_h` return).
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
          tree_press!(mx, my, @elapsed)
        elsif Raylib::MouseButton::Left.down? && @press_item_id
          tree_press_held!(mx, my, @elapsed)
        elsif Raylib::MouseButton::Left.released?
          tree_press_released!(@elapsed)
        end

        wheel = Raylib.get_mouse_wheel_move
        scroll_tree!(-(wheel * 3).to_i) if wheel != 0 && in_tree_pane
      end

      # `drag-hover:`'s half of a carried row (app_script.cr): where the
      # gesture was picked up and where the pointer is now, so the raised
      # copy has a grab point to keep. Here rather than in the script
      # step so the drag's state is written in one file.
      private def carry_from!(press_x : Int32, press_y : Int32,
                              pointer_x : Int32, pointer_y : Int32) : Nil
        @press_x = press_x
        @press_y = press_y
        @drag_grab = {press_x - PANEL_X, (press_y - (PANEL_Y + views_band_h)) % ROW_HEIGHT}
        @drag_pointer = {pointer_x, pointer_y}
      end

      # Scrolls the tree by `lines` rows, as a wheel over it does, and
      # answers whether the tree moved. One method for the real wheel
      # and `app_script.cr`'s `tree-wheel:`, so a scenario scrolls the
      # tree the way a hand does -- including in the middle of a drag.
      private def scroll_tree!(lines : Int32) : Bool
        before = @tree_scroll.offset
        @tree_scroll.scroll(lines)
        moved = @tree_scroll.offset != before
        # A scroll under a live drag moves the rows under a still pointer,
        # so the drop target is re-aimed now rather than on the next
        # frame's `#tree_press_held!` -- one frame stale in the app, and
        # stale until the next `tree-move:` in a script (handoff note 290).
        if moved && (dragging_id = @drag_item_id) && (pointer = @drag_pointer)
          aim_drag!(dragging_id, pointer[0], pointer[1])
        end
        moved
      end

      # Where a drag at `mx`,`my` would drop. Only a pointer over the tree
      # has a drop target (#582): outside it -- the body, CONTEXT, the
      # footer -- `#insertion_index_for` and `#desired_depth_for` still
      # resolve a row for any `y`, and a release there reparented the note
      # to the end of the tree. Nil instead: no drop line, `#commit_drag`
      # moves nothing, and the footer falls back to file details
      # (`#drag_status_text`). The copy still follows the pointer out, as
      # Paul ruled for 365.
      private def aim_drag!(dragging_id : Int64, mx : Int32, my : Int32) : Nil
        @drag_target = if @panes.tree.contains?(mx, my)
                         @tree.drop_target(dragging_id, insertion_index_for(my), desired_depth_for(mx))
                       end
      end

      private def tree_press!(mx : Int32, my : Int32, now : Float64) : Nil
        # A press on the nav tree's bar is the bar's (plan 285, SLICE TREEBAR):
        # `#update_tree_scroll_drag` has already taken it, and the row under
        # the same pixel must not also be pressed. Here rather than at the
        # one call in `#handle_tree_mouse` so the script's `tree-press:` and
        # `tree-bar-press:` take the same road.
        return if on_tree_scrollbar?(mx, my)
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
        # Where in its row the press landed, for the raised copy to keep
        # under the pointer (Open 365): x from the band's left edge, y from
        # its top. Taken now because it is the one moment the row and the
        # pointer are known to agree -- a wheel mid-drag moves the row and
        # not the pointer, and a copy placed from the row followed it off
        # the pointer (the support seat's second finding).
        top = PANEL_Y + views_band_h
        @drag_grab = {mx - PANEL_X, (my - top) % ROW_HEIGHT}
        # Only a row can be lifted, and not from its triangle. A band press
        # or a triangle press left `Idle` releases as `Idle` and so still
        # reaches `#handle_click`, however long it was held.
        row = @tree.visible_rows[@tree_scroll.offset + (my - top) // ROW_HEIGHT]? if my >= top
        if @press_item_id && !(row && tree_toggle_zone?(row, mx))
          @tree_hold.press(mx, my, now)
        else
          @tree_hold.cancel
        end
      end

      private def tree_press_held!(mx : Int32, my : Int32, now : Float64) : Nil
        return unless pressed_id = @press_item_id
        was = @tree_hold.phase
        phase = @tree_hold.update(mx, my, now)
        # Frame 2: the lifted row becomes the selection, so the body and
        # the guidance strip follow it -- as a drag's row already did.
        @tree.select_item(pressed_id) if phase.lifted? && !was.lifted?
        if phase.dragging?
          @drag_item_id ||= pressed_id
          @drag_pointer = {mx, my}
          # Nil outside the tree pane (#582); see `#aim_drag!`.
          aim_drag!(pressed_id, mx, my)
        end
      end

      private def tree_press_released!(now : Float64) : Nil
        ended = @tree_hold.release(now)
        if @drag_item_id
          commit_drag(@drag_target)
        elsif ended.lifted?
          # Lifted and let go without moving: the row settles back and
          # nothing opens (Paul, 2026-09-26). The selection the lift made
          # stays, as frame 2 shows it.
        elsif @press_item_id || @press_in_views_band
          handle_click(@press_x, @press_y)
        end
        @press_item_id = nil
        @press_in_views_band = false
        @drag_item_id = nil
        @drag_target = nil
        @drag_pointer = nil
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
        # Plan 285 HARNESSPOINTER: a harness frame reads the pointer the
        # script put there, or none, never Xvfb's (app_harness_pointer.cr).
        # First, before anything in the frame reads the mouse.
        pin_harness_pointer! if @harness_run
        # Plan 369 slice 2: the bell is counted by `#refresh_seen!`, which a
        # note loading runs. A notebook with no note open -- empty, or just
        # created -- loads none, so the first frame counts it here, once.
        refresh_seen! if @bell.nil?
        trust_look_tick!
        # **The frame's scope** (plan 285, lane-busywrites, 2026-10-07):
        # every write a frame reaches refuses at once when another
        # connection holds the write lock, rather than waiting out
        # `busy_timeout` with the window frozen. Each one names its verb
        # (`#refusing`) or reaches ui.cr's backstop, which says so. A path
        # that must not be cut off between two transactions opens a
        # waiting scope of its own inside this one (`#waiting_for_lock`,
        # and the reconciliations in the backend). The scope is this
        # fiber's alone (`WriteTransaction.with_busy_timeout`), so the
        # serve host's own fiber still waits. Quit is not in it:
        # `#ready_to_quit?` runs from the loop's condition and waits, as
        # ruled for note 400.
        @frame_trace.time(:update) do
          Burl::WriteTransaction.with_busy_timeout(0) { update_in_frame }
        end
      end

      # `#poll_replaced_on_disk!`, then the editors close once their text
      # is kept, and `#editor_refused?` keeps the doors shut after. Here
      # because `@mode` is written only in this file (`checks.burl-seams`).
      # The same once-a-frame place keeps what the window holds when the
      # notebook is away (`#poll_away!`, BUG KEEPEDITS).
      private def notice_replaced_on_disk! : Nil
        poll_replaced_on_disk!
        poll_away!
        poll_link_search!
        # A rename or guidance edit whose keep failed stays open
        # (`#keep_open_for_retry?`, plan 285, NEWERQUITLOSS-R1).
        return if keep_open_for_retry?
        @mode = Mode::Tree if replaced_on_disk? && @mode.in?(Mode::Rename, Mode::EditGuidance, Mode::EditBody)
      end

      private def update_in_frame : Nil
        # Plan 430, BUG UPCRASH: the recipe completer's list belongs to the
        # editor it was opened in. Its own hook closes it only in editing
        # frames, so a list open when the editor was left survived, and a
        # re-entry drew it from a row the note might no longer have
        # (burl-support2, F1). Closed here, before any draw, whatever left
        # the editor -- Esc, a click, a mode another arm set.
        close_stale_recipe_complete!
        # ...and the `[[` list, for the same reason (app_link_picker.cr).
        close_stale_link_picker! # rule:linkpickerleave-frame
        # Plan 285 GUIDEHELDSWITCH: a switch and copies held behind a refused
        # guidance leave go on once the box is left (app_export_jobs.cr).
        resume_held_switch!
        advance_clock!
        # Plan 409 slice 4: the open note's dwell runs on the same `dt`.
        @seen_dwell.tick(frame_seconds)
        # #563: the footer's tracing line is decided once a frame, on the
        # clock that just advanced; see `TracingNotice`.
        note_tracing_line!(@tracing_notice.observe(Burl::Trace.tracer.health, @elapsed))
        # Open 360: a file held by another process asks whether it has
        # freed, and becomes writable here, before this frame reads or
        # dispatches anything -- so the whole frame agrees on which it is.
        poll_held_elsewhere!
        accept_page_ask! if @accept_page_failed
        to_accept_ask! if @to_accept_unread
        # ADR-0074: then what waits in the queue lands, on the same cadence,
        # never waiting on the lock.
        drain_queue!
        # A notebook replaced on disk is seen here too, for the same reason
        # (`app_replaced.cr`).
        notice_replaced_on_disk!
        # Plan 1509 IDLECPU: and a request the Serve host answered.
        notice_serve_requests!
        tend_discovery!
        # ID1-SENDER: a copy idle since its last save signs its root (app_root_sign.cr).
        tend_root_sign!
        # Plan 430 slice 6: a recipe's Schedule: line, once a minute (app_recipe_schedule.cr).
        run_due_recipes!
        # Plan 430 TRIGGER: a recipe's Trigger: line (app_recipe_trigger.cr).
        run_triggered_recipes!
        # A send that finished says so whether or not the Serve panel is
        # open, and stops holding Pull locked (`app_send.cr`).
        send_handoff!
        # A sync goes on to its next half (`app_sync.cr`).
        tend_sync!
        # The next SVG raster the last draw asked for, off the frame
        # (app_svg_jobs.cr). One is in flight at a time.
        pump_svgs!
        # A shown reference owns the keyboard (ADR-0041 §2). An overlay
        # opened over it -- Settings, the view menu, the File menu --
        # leaves back to `Tree` by its own exit, and this puts the
        # keyboard back where the pane is, so the two cannot drift for
        # more than a frame.
        @mode = Mode::Tasks if @mode == Mode::Tree && @shown

        # Before any dispatch, so every `#key_repeated?` in this frame
        # gets the same answer regardless of which mode reads it first.
        tick_key_repeat! { |key| Raylib.key_down?(key) }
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
        # An open merge is kept once the caret has left it (TAKEBOTH).
        tick_line_merge!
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
        # The only mechanism for a REAL door: `begin_rename!` and
        # `EditController#perform_move` refuse at their own chokepoints,
        # and neither overlaps this one. A scripted step is the exception
        # and has its own: `BURL_UI_SCRIPT` runs every step before the
        # first `#update`, so a scripted `edit-body,type:Z` typed into the
        # buffer before this line ever ran (measured, plan 285). The
        # same-note branch of `#sync_body_to_selection!`, which a script
        # step runs between steps, refuses there. Each layer has its own
        # witness: a real Ctrl+E reaches only this line (lane-readonly's
        # real-display probe), and a scripted door reaches only that one
        # (`archive-edit-refused`).
        #
        # Open 360 joins it on the same line, for the same reason: a file
        # held by another process, with no write queue to keep its typing
        # (ADR-0074), is read-only as a whole, and typing into
        # the editor would be an edit in memory that nothing refuses until
        # the flush -- where it would be dropped with the buffer still
        # showing it. Here it simply never starts, which is "silently
        # ignored" (note 257). An archived note says so (plan 285:
        # `could not edit - "<title>" is read-only`); `#gesture_refused?`
        # is the one question for both, speaking for one and not the other.
        @mode = Mode::Tree if @mode == Mode::EditBody && editor_refused? && gesture_refused?("edit")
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
        # ...and the delete guard's (app_delete_guard.cr).
        disarm_delete_off_selection!
        # ...and Decorate's list and frozen panel go when Decorate does, by
        # whatever door (D1; `#release_decorate_unless_decorating!`).
        release_decorate_unless_decorating!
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
      #
      # A note in Deleted answers `true` as well (ADR-0066): since F1 a
      # delete sets `deleted` and leaves `archived` alone, and the backend's
      # `ReadOnly` refuses both. The Deleted section is in Deleted too
      # (B1), so it is read-only here as it is there. Asking `archived?`
      # alone opened the editor on a deleted note, and the D2 frame
      # delete-view-in-deleted lost its read-only chip.
      private def archived_selection? : Bool
        return false unless row = @tree.selected_row
        row.item.read_only?
      end

      # Whether the editor may not open on the selected note: it is
      # archived (#538), another process holds the file (Open 360), the
      # file was replaced on disk (plan 285, A1), or its schema holds
      # objects this build does not know (`#unknown_schema?`, plan 285,
      # UNKNOWNSCHEMA).
      # **The one predicate for "read-only" as the editor means it**, asked
      # by the tree's refusal (`#sync_body_to_selection!`) and by a follow
      # that would enter the editor at a line (`#follow_to_line!`), so the
      # two doors cannot disagree. A file whose live tree a newer burl
      # wrote (#563, `SchemaKnowledge.from_the_future?`) is not in it: that
      # one lets the editor open and refuses each write with a flash, which
      # is its own design.
      private def editor_refused? : Bool
        archived_selection? || held_read_only? || replaced_on_disk? || (unknown_schema? && !kept_mode?) || damaged? || unwritable_on_disk? || @body_unread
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
        context_w = effective_context_pane_w
        @panes = Layout.pane_row(
          window_w: @window_w,
          content_h: content_h,
          tree_pane_width: Layout.tree_pane_width(
            window_w: @window_w,
            requested: tree_pane_width,
            context_w: context_w,
            divider_gap: DIVIDER_GAP,
            body_min: BODY_PANE_MIN_WIDTH,
          ),
          divider_gap: DIVIDER_GAP,
          context_pane_w: context_w,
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
        # The floor test is **not** the clamp `Settings#set_window_state!`
        # applies, and conflating the two would be wrong. A reported
        # size below `set_window_min_size`'s 500x300 is not a small
        # window that wants rounding up; it is the window manager
        # reporting something that is not a size at all -- an iconified
        # frame, or a ConfigureNotify caught mid-transition. Clamping
        # such a sample *up* to the floor would record a size the person
        # never had and quietly replace the one they did. Dropping it
        # keeps the last real sample, which is the right answer for
        # every reading of the anomaly.
        #
        # Open 359's maximised flag is sampled here too, skipping a
        # minimised frame: whether an iconified maximised window still
        # reads as maximised is the window manager's call, and what a
        # person reopening burl wants is the state it was last *visible*
        # in.
        maximized = Raylib.window_maximized?
        @window_was_maximized = maximized unless Raylib.window_minimized?
        unless maximized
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
        recompute_body_wrap!
      end

      # The wrap `#recompute_layout!` ends with, on its own so a spec can
      # lay the body out at a width with no window (plan 285 N1,
      # relayout_app_spec.cr). The comment above the call is its reasoning.
      private def recompute_body_wrap! : Nil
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
                       # asserts. Zero-width gutter for every other note
                       # that is not markdown (plan 185 S2a),
                       # so this is the same number it always was.
                       # Per line (plan 1509): a markdown or plain note's
                       # measure reads a row's text and tokens and nothing
                       # else, so it declares so and each line wraps on its
                       # own. Rich text reads spans across rows and does not.
                       rich = @body_format == "richtext"
                       RaylibWidgets::TextEditor::WrapWidth.pixels(
                         body_text_width, body_wrap_key(tokens), body_measure_with(tokens),
                         line_key: rich ? nil : body_wrap_line_key,
                         row_tokens: rich ? nil : tokens)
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
      # `#body_wrap_key` without the buffer's token identity: what a single
      # line's wrap depends on beside its text and tokens (plan 1509). Kept
      # beside it so a new input to the measure is added to both.
      private def body_wrap_line_key : Int32
        {@settings.font_size,
         font.texture.id, font.base_size, font.glyph_count,
         bold_font.texture.id, bold_font.base_size, bold_font.glyph_count,
         oblique_font.texture.id, oblique_font.base_size, oblique_font.glyph_count,
         bold_oblique_font.texture.id, bold_oblique_font.base_size,
         bold_oblique_font.glyph_count,
         @body_format}.hash.to_i32!
      end

      private def body_wrap_key(tokens : Array(Array(RaylibWidgets::SyntaxHighlighter::Token))) : Int32
        {@settings.font_size,
         font.texture.id, font.base_size, font.glyph_count,
         bold_font.texture.id, bold_font.base_size, bold_font.glyph_count,
         oblique_font.texture.id, oblique_font.base_size, oblique_font.glyph_count,
         bold_oblique_font.texture.id, bold_oblique_font.base_size,
         bold_oblique_font.glyph_count,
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
        refresh_guidance_marks_if_moved!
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
        @frame_trace.time(:detect_external_change) { detect_external_change! }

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
        settle_history_view!
        update_context_scroll!
        # The thumb's own press, read here in the update pass so the
        # offset is one fact for the whole frame -- `#draw_context_pane`
        # then only draws it.
        update_context_scroll_drag
        # The note pane's bar (plan 285), and the guidance box's beside
        # it (BUG GUIDEBAR), on the same terms.
        update_body_scroll_drag
        update_guidance_scroll_drag
      rescue SQLite3::Exception
        # Somebody else is mid-save. `#detect_external_change!` swallows
        # its own, so reaching here means one of the other seven lines --
        # and `#note_torn_read!` is what keeps a frame in which both went
        # wrong from counting twice.
        note_torn_read!
      end

      private def update_after_layout : Nil
        observe_notices!
        # Ctrl+Q quits from every mode (#579, Paul's ruling of 2026-09-26),
        # so it is asked here, before the offers and before any mode's own
        # keys, rather than as one arm of `#update_tree`'s chord chain --
        # where it used to be, and where a burl in EditBody (or any mode
        # whose update does not run that chain) never heard it. What is
        # kept on the way out is `#keep_open_edits!`'s, which
        # `#shutdown!` runs for every way of leaving. The key is the
        # table's `Everywhere` row (plan 1501 slice 3-1), so it can be
        # rebound like any other.
        return if @leave_question.nil? && dispatch_keys(Keys::Chain::Everywhere) { |row| fire!(row); true }
        # Plan 186: the frame view's one link, "details", ahead of whatever
        # mode would otherwise take the press (`#frame_view_details_click?`).
        return if @leave_question.nil? && Raylib::MouseButton::Left.pressed? && frame_view_details_click?(Raylib.get_mouse_x, Raylib.get_mouse_y)
        # Everything this frame asks the database, in one place and under
        # one rescue (#311). Its own comment carries the ordering, which
        # is load-bearing, and the argument for the rescue.
        @frame_trace.time(:refresh_from_database) { refresh_from_database! }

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
        # In Decorate mode the offer strips are regions to pick, not buttons.
        if @leave_question
          update_leave_question
        elsif decorating? || !(update_guidance_offer || update_shader_offer)
          # Every mode's update, from the one registry (#571 slice 5,
          # `App#mode_answer` in `app_kit.cr`): a panel through its kit
          # declaration, a mode that opens nothing through its own update.
          # The exhaustive `case @mode` that stood here moved into that
          # registry whole, with its #510 argument for `in` with no `else`
          # and #41's for the link picker being a sub-state of EditBody.
          update_mode_answer
        end
        # After the dispatch, so a frame no mode's tree handling reached
        # hides the tree tooltip (app_tree_tooltip.cr), and the changes
        # view's author card with it (app_author_card.cr).
        settle_tree_tooltip
        settle_author_card
        settle_bad_date
        settle_recipe_hover
        # After it, so a pass is asked for once a frame in every mode.
        recipe_names_tick!(frame_seconds)

        # After the mode dispatch, because it describes what a click
        # *would* do and the mode is what decides that (ticket #17):
        # the pointer turns into a hand over a link the read-only body
        # pane would follow, and stays an arrow everywhere else --
        # including over a dangling one, which a click deliberately
        # does not follow. See `#update_body_link_cursor`
        # (app_body.cr).
        update_body_link_cursor
        # Plan 185 S2a's line hover, on the same terms.
        update_body_line_hover

        # Everything this frame writes to the database, in one place and
        # under one rescue and one backoff (#313) -- the twin of the
        # `#refresh_from_database!` line at the top of this method.
        @frame_trace.time(:write_to_database) { write_to_database!(frame_seconds) }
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
      # **Amended 2026-10-07 (plan 285, lane-autosavefreeze):** "comes back
      # in milliseconds" holds for the step measured here, and is false
      # for a peer holding the lock with `BEGIN IMMEDIATE` (another burl,
      # the MCP): then the flush's `BEGIN IMMEDIATE` and the save's WAL
      # checkpoint both waited out `busy_timeout`, 5005 / 5009 ms
      # measured, with the window frozen for each attempt (burl-ff, note
      # 379). Both now run under `WriteTransaction.with_busy_timeout(0)`,
      # so every refusal is the cheap kind this paragraph assumed, and the
      # backoff below is what spaces the attempts.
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
      # **Amended 2026-10-07 (plan 285, the coordinator's ruling (i)):**
      # past TORN_READ_SECONDS_BEFORE_NOTICE of continuous refusal the
      # save zone says `waiting N s` -- the state a held file already
      # draws -- instead of `unsaved - autosave in 0s`, which under a
      # long hold reads as a save about to happen that is not. Before the
      # two seconds nothing changes, so the ordinary contention this
      # paragraph was about stays invisible. `#write_waiting_seconds`.
      #
      # `SQLite3::Exception` and never a bare `rescue`, for the reason
      # `Burl::Cli.run` gives about its own: a nil dereference in here is
      # a bug in burl and has to stay loud.
      private def write_to_database!(dt : Float64) : Nil
        # A replaced notebook takes no writes, and its unwritten text was
        # kept when the replacement was seen (`#keep_unwritten_edits!`).
        return if replaced_on_disk?
        # Both ticks first, ahead of the gate, for the reason above. The
        # tail one keeps the `unless saving?` it always had: while an
        # announced save is outstanding the autosaver is still dirty and
        # still reporting due on every tick, and re-announcing it every
        # frame would push the write out forever.
        body_due = @body_autosaver.tick(dt)
        tail_due = saving? || whole_writing? ? false : @tail_autosaver.tick(dt)
        # Plan 285, 2026-10-07: a run of refusals with nothing owed is over,
        # because nothing will retry it. A one-shot write refused under a
        # held lock (an F2 rename, through ui.cr's backstop) otherwise left
        # the footer counting `waiting N s` with body and tail clean, and
        # a later refusal counting from the stale one (lane-autosavefreeze,
        # measured on 7c104577: "waiting 33 s", and "32 s" for 2).
        unless write_owed?
          @write_refusals = 0
          @write_refused_since = nil
          clear_sign_refusal!
        end
        return if @frame < @write_retry_frame
        # An agent that did not answer waits for Ctrl+S (`#sign_paused?`).
        return if sign_paused?
        return if save_retry_held?(body_due)
        if @save_failure
          body_due = @body_autosaver.dirty?
          tail_due = !saving? && !whole_writing? && (body_due || @tail_autosaver.dirty?)
        end

        # Plan 285 (burl-ff, note 379): both writes refuse at once on a
        # held lock instead of waiting out `busy_timeout` with the window
        # frozen -- the flush at its `BEGIN IMMEDIATE`, the save at its
        # WAL checkpoint (`WriteTransaction.under_override`). The refusal
        # lands in the rescue below and #313's backoff retries on a later
        # frame, so each attempt costs well under a frame.
        wrote = false
        Burl::WriteTransaction.with_busy_timeout(0) do
          if body_due
            raise_armed_save_fault!
            @frame_trace.time(:flush) { flush_body! }
            save_landed! unless db_on_disk?
            wrote = true
          end
          # Announce, then write -- see the `saving?` getter for why the
          # write is deliberately not done on the frame that finds it due.
          # `db_on_disk?` gates the announcement rather than the write:
          # there is nothing to write for a never-written in-memory
          # database, and a `writing 0 B...` flashing over the top of the
          # `unsaved -- never written` the footer is otherwise showing
          # would be the app narrating a save that cannot happen.
          if saving? && !whole_writing?
            if @frame - @save_announced_frame >= SAVE_ANNOUNCE_FRAMES
              raise_armed_save_fault!
              save_or_compact!
              save_landed!
              @tail_autosaver.saved
              @saving = false
              retract_refusal!("save")
              wrote = true
            end
          elsif tail_due && kept_mode?
            # A newer burl owns the file (WLOG-8): this build cannot save
            # it, and what it may write went to the write log already. A
            # save asked here would only be refused, every tick.
            @tail_autosaver.saved
          elsif tail_due && db_on_disk?
            @saving = true
            @save_announced_frame = @frame
          end
        end
        note_write_accepted! if wrote
      rescue ex : SQLite3::Exception
        raise ex if @notebook_swap_unfinished && !save_refusal?(ex)
        return save_failed!(ex) unless save_refusal?(ex)
        # Nothing at the path: the edits wait here for the file, and are
        # kept in a recovered file meanwhile (`#keep_away_edits!`).
        keep_away_edits! if ex.is_a?(Burl::PathEmptyRefused)
        note_write_refused!(ex)
      rescue ex
        raise ex if @notebook_swap_unfinished || loop_refusal?(ex)
        save_failed!(ex)
      end

      # A write the file took: the run of refusals is over, so the backoff
      # starts from its floor again and the footer's `waiting` goes
      # (plan 285). Only on a write actually made -- a frame with nothing
      # due says nothing about the lock.
      private def note_write_accepted! : Nil
        @write_refusals = 0
        @write_refused_since = nil
        clear_sign_refusal!
        forget_away_file!
      end

      # Nothing is being written: the announced save is over (`#save_failed!`).
      private def stop_saving! : Nil
        @saving = false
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
      def note_write_refused!(cause : Exception? = nil) : Nil
        # Plan 411 ID1-ROOT: a refusal to sign says why, in the footer, and
        # pauses signing when it was a silent agent (`#note_sign_refusal!`).
        note_sign_refusal!(cause)
        @saving = false
        @write_refusals += 1
        @write_retry_frame = @frame + write_retry_frames(@write_refusals)
        # When this run of refusals began, on the frame's own clock: the
        # footer says `waiting N s` once it has lasted
        # TORN_READ_SECONDS_BEFORE_NOTICE (plan 285, `#write_waiting_seconds`).
        @write_refused_since ||= @elapsed
      end

      # When the current run of refused autosaves began, or nil when the
      # last attempt was taken.
      @write_refused_since : Float64? = nil

      # Whole seconds the autosave has been refused for, once that is past
      # TORN_READ_SECONDS_BEFORE_NOTICE; nil before then, and while
      # writes are being taken. The footer's `waiting N s` -- the drawn
      # state a held file already uses -- reads it (plan 285, the
      # coordinator's ruling (i)).
      def write_waiting_seconds : Int32?
        since = @write_refused_since || return nil
        waited = @elapsed - since
        waited >= TORN_READ_SECONDS_BEFORE_NOTICE ? waited.floor.to_i : nil
      end

      # Something a refused write left for a retry to carry: the body or
      # the tail still dirty, or a quit still waiting to keep its edits
      # (`#ready_to_quit?`). Without one of them nothing retries, so
      # nothing is waiting (plan 285, 2026-10-07).
      private def write_owed? : Bool
        @body_autosaver.dirty? || @tail_autosaver.dirty? ||
          ((@quit_requested || @window_closed) && !@quit_kept)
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

      # Open the selected row's title field, with the whole title
      # selected so the first thing typed replaces it. That is what
      # makes rename-then-retype one gesture instead of "rename, then
      # clear it yourself" -- the overwhelmingly common case is a new
      # name, not an edit to the old one, and the rare edit costs one
      # End or Left to reach. `#rename_type_char` and `#update_rename`
      # own what clears it.
      #
      # Called by the `"rename"` action and by both creates (#24).
      # Why: docs/design/app/rename-paste-clipboard.md#begin-rename-a-method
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
        # an identity and renaming the row changes nothing. A note in
        # Deleted, and the section, are read-only as the backend refuses
        # them (ADR-0066).
        return if row.item.read_only?
        # Open 360: and the whole file is, while another process holds its
        # lock with no queue to keep the rename (ADR-0074), or once it was
        # replaced on disk. Refused here for the archived arm's reason -- the rename
        # would be typed in memory before any write was asked for.
        return if held_read_only? || replaced_on_disk? || damaged? || unwritable_on_disk?
        # And a schema this build does not know, where every write is
        # refused: the title would be typed and then lost (plan 285,
        # UNKNOWNSCHEMA). It flashes, as `#gesture_refused?` does for it.
        if unknown_schema? && !kept_mode?
          note_read_only_refusal!
          return
        end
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

      # One typed character into the rename field. Public and routed
      # through `#type_char` (app_body.cr) like every other typed
      # character in this app, so `#run_script`'s `"type:"` reaches the
      # rename row exactly the way it already reaches the body editor and
      # the find query -- something the raygui text box this replaced
      # could never offer (`app_find.cr#draw_find_field` documents why).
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
      # place it already worked". Every editor's Ctrl+V reaches it
      # through `@actions["paste"]` (`#update_editor_chords`), and so
      # does a scripted `paste` step.
      #
      # **A paste shows the caret, in the body, the box and a remark, by
      # either route** (BUG PASTEFOLLOW, note 798). Measured on a real
      # display: a real Ctrl+V in the guidance box followed the caret,
      # because `#update_editor_input` follows on any frame that changed
      # the text, but the scripted step skips that frame and left the box
      # where it was. A remark editor had the same gap (plan 285's
      # backlog). In the body, after a wheel scroll, typing brought the
      # view back to the caret and a paste did not: `Scrollbar#follow`
      # re-arms only when the caret changes visual row, and a short paste
      # leaves it on the same one. The box and a remark follow their carets
      # here, where both routes meet. The body follows any edit, a paste
      # among them, in `#follow_body_edit!` and in `#run_script`'s
      # per-step compare, because cut, undo and Backspace had the same bug.
      #
      # A new arm joins one of two families. A multi-line editor (a
      # `TextEditor`) takes the whole clipboard through its own `#paste`;
      # a one-line field reads `#clipboard_single_line`, below, directly
      # or through its own `*_paste!`. A mode with no arm gets nothing
      # from this method: the `case` has no `else`, and says nothing.
      private def paste_from_clipboard! : Nil
        # Ctrl+F's bar, one line like every other field (plan 410 slice 2).
        return field_edit(&.insert(clipboard_single_line)) if note_find_open? || recipe_verb_value_focused?
        case @mode
        # The pairs editor's field while it is open (#285), the body
        # otherwise -- the same second question `#type_char`'s arm asks.
        when Mode::EditBody
          if todo_pairs_panel_open?
            todo_pairs_paste!
          else
            @body_editor.paste
          end
        when Mode::EditGuidance
          @guidance_editor.paste
          follow_guidance_caret!
        when Mode::EditRemark
          @remark_editor.paste
          follow_remark_caret!
        when Mode::ShaderEdit
          if @shader_name_focused
            text = clipboard_single_line
            @shader_name_field.insert(text) unless text.empty?
          else
            @shader_editor.paste
            follow_shader_caret!
          end
        when Mode::Find   then find_paste!
        when Mode::Search then search_paste!
        when Mode::Rename then rename_paste!
          # #188. The hex field had no paste at all before it -- the
          # editor's Ctrl guard existed only to stop a Ctrl+V typing a
          # `v` into it -- and transcribing a scheme is exactly the
          # gesture a paste is for. `#theme_paste!` filters what lands,
          # which is the same thing `#theme_type_char` does to a keystroke.
        when Mode::ThemeEditor then theme_paste!
        when Mode::KeyBindings then @kb_filter.insert(clipboard_single_line)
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
        when Mode::Tracing  then focused_field.try &.insert(clipboard_single_line)
        when Mode::Identity then focused_field.try &.insert(clipboard_single_line)
        end
      end

      # The clipboard as a *one-line* field can hold it: everything up
      # to the first newline, and nothing after it.
      #
      # This is for a field that cannot hold a line break; a caller that
      # can wants the whole clipboard, through `TextEditor#paste`. What a
      # caller does with the line afterwards (filtering it, dropping
      # characters) is its own business. It is the first line rather
      # than a join or a strip.
      #
      # `RaylibWidgets::Clipboard.read` has already normalized `\r\n` and
      # `\r` to `\n`, so `\n` is the only line break to look for here. Do
      # not add a `\r` strip.
      # Why: docs/design/app/rename-paste-clipboard.md#clipboard-single-line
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

      # --- key repeat (ticket #32): `RaylibWidgets::KeyRepeat` -----------

      # The keyboard owner the repeat last ticked under. A held key acts
      # only for the owner it was pressed under: hold Down in the File
      # menu, press Return on "Open database...", and the browser's
      # selection must not go on moving until Down is pressed again (plan
      # 285 backlog, B5). Compared once a frame below, rather than at
      # each place an owner opens.
      @key_repeat_owner : Tuple(Mode, Bool, Bool, Bool)? = nil

      # Who reads this frame's keys. The mode, and the three lists that
      # take Up and Down without changing it: the link picker inside
      # EditBody, note-find inside Tree and EditBody, and the tree's
      # submenu inside ContextMenu (plan 285, BUG MENUTIDY item 3).
      private def key_repeat_owner : Tuple(Mode, Bool, Bool, Bool)
        {@mode, link_picker_open?, note_find_open?, @context_submenu.open?}
      end

      # Once per frame, from `#update`, before anything dispatches, so
      # every `#key_repeated?` in the frame gets the same answer. The
      # clock is `#elapsed` (#268), the one a scenario can pin. The block
      # answers whether a key is still held: `Raylib.key_down?` in a
      # frame, and a spec's own answer in `key_repeat_owner_spec.cr`.
      private def tick_key_repeat!(& : Int32 -> Bool) : Nil
        owner = key_repeat_owner
        unless owner == @key_repeat_owner
          @key_repeat.reset
          @key_repeat_owner = owner
        end
        @key_repeat.tick(@elapsed) { |key| yield key }
      end

      # "This key should act this frame" -- for a motion, where holding
      # the key should keep it happening. Commands keep `.pressed?`.
      private def key_repeated?(key : Raylib::KeyboardKey) : Bool
        @key_repeat.repeated?(key.to_i, key.pressed?, @elapsed)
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
      #
      # **Refused, the field stays open** (plan 285, lane-busywrites; the
      # coordinator's ruling (b), 2026-10-07): under another program's
      # lock the rename says `could not rename - another program is
      # writing`, keeps the typed title in the field, and Enter tries
      # again. A plain message rather than a retry, because a rename is a
      # decision made when the person makes it; a retry landing later
      # could rename a note they had stopped looking at. A refusal part
      # way through changed no meaning: the referrers are bound before the
      # rename, to the title that still resolves (notes.cr's
      # `bind_referrers!`, argued convergent).
      def commit_rename! : Nil
        renamed = refusing("rename", Footer::RETRY_WITH_ENTER) do
          raise_armed_save_fault!
          write_rename!
        end
        return unless renamed
        save_landed! unless @body_autosaver.dirty?
        @mode = Mode::Tree
      rescue ex
        # Plan SAVEKEEPS: the field stays open with what was typed.
        raise ex if @notebook_swap_unfinished || save_refusal?(ex)
        save_failed!(ex)
      end

      # Enter's write, without leaving the field: `#commit_rename!`'s
      # first half, and all of what `#keep_open_edits!` does with a
      # rename in progress at quit (#579).
      private def write_rename! : Nil
        # An all-whitespace title is as unusable as an empty one and
        # arrives the same way (select-all, space, Enter), so both are
        # refused by the same guard -- refused as in "keep the old
        # title", not as in an error: there is nothing to tell the user
        # that the row still showing its name does not already say. Folded
        # first, as `Notes#rename` will store it, so a pasted title of
        # control characters keeps the old one here too, rather than
        # reaching the rename's refusal (plan 285, BUG NULTITLE).
        title = Burl::Notes.fold_title(rename_text.strip)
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
          if queued = @ctl.take_queued
            # Another process holds the lock (ADR-0074): the rename waits in
            # the queue, and the tree and the heading show it at once (Q6,
            # slice 2b). Its links bind when it lands.
            note_queued!(queued)
            return
          end
          announce_new_links!(@tree.selected_row.try(&.item), before)
          # A title that starts or stops existing changes which links
          # point at nothing, in the open note's body and in every note
          # its cards quote -- and the rename binds `[[that title]]` in the
          # stored lines a card re-reads, so without this the card drew the
          # link live while the host still drew it dangling (burl-ff's H1,
          # plan 188).
          refresh_dangling_links!
        end
        @tail_autosaver.edited
      end

      # Escape gives up the typed title, and with it a failure that was
      # only about the rename.
      private def cancel_rename! : Nil
        save_landed! unless @body_autosaver.dirty?
        @mode = Mode::Tree
      end

      private def update_rename : Nil
        # Enter commits through `#commit_rename!` and not
        # `@actions["rename-commit"].call`, for the reason `build_actions`'
        # own comment gives about `#begin_rename!`: this method *is* the
        # input path, and reaching into the table from inside it would make
        # the table its own caller. Escape leaves the field.
        done = dispatch_keys(Keys::Chain::RenameCommit) do |row|
          row.action == "direct-rename-commit" ? commit_rename! : cancel_rename!
          traced!(row)
          true
        end
        return if done

        # Same `GetCharPressed` drain, and the same Ctrl guard for the
        # same reason, as `#update_find` and `#update_edit_body`: a chord
        # is not text.
        if key_input.mods.accel?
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
          if @save_failure && key_input.pressed?(Keys::Key::S)
            commit_rename!
          else
            update_text_field_accel
          end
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

      # Where a press at (mx, my) goes in `Mode::Tree`: the one answer a real
      # press (`#update_tree`) and a scripted `click:` (`#scripted_click`) both
      # read, so a target this route does not offer cannot be reached by a
      # script and missed by a pointer (plan 285, REVIEW 1698: the path row's
      # ancestors passed every scenario while a real click did nothing).
      private def tree_press_route(mx : Int32, my : Int32, left_pressed : Bool, right_pressed : Bool) : PressRoute::TreePress
        PressRoute.tree_press(mx, my,
          left_pressed: left_pressed,
          right_pressed: right_pressed,
          panes: @panes,
          in_body_pane: in_body_pane?(mx, my),
          on_search_surface: on_search_surface?(mx, my),
          # Any control outside the panes, the footer's targets among them.
          on_footer_target: left_pressed && !pane_chrome_at(mx, my).nil?,
          updates_shown: updates_shown? || to_accept_page_shown?)
      end

      # Cyclomatic complexity 46 against the tree's limit of 30 (#304),
      # for the same reason `#update_edit_body` is exempt and with the
      # same argument: this is the other half of the per-frame input
      # router, and which handler is polled first is the behaviour
      # #115, #210, #217 and #231 all turned on.
      # ameba:disable Metrics/CyclomaticComplexity
      private def update_tree : Nil
        # The delete guard's question takes every key while it is up
        # (app_delete_guard.cr), ahead of a table cell or the reading caret.
        return if answer_armed_delete_keys!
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
        # Plan 308's short-answer field holds the keyboard the same way,
        # and so does plan 1009's table filter field.
        settle_table_new_row!
        cell_keys = update_table_cell_keys || update_question_field_keys || update_table_filter_keys ||
                    update_board_naming_keys || update_uconv_keys
        # #476: a reading caret with the keys answers the arrows, Enter and
        # Escape before the tree can, the way a focused table cell does.
        read_keys = !cell_keys && update_read_keys
        return if !cell_keys && !read_keys && update_tree_filter_keys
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
        # Alt+Left goes back through followed links; Alt+Right expands, and
        # there is no forward, on purpose (`#navigate_back!`). All four
        # repeat, Alt+Up/Alt+Down included (#32).
        # Why: docs/design/app/tree-input.md#tree-alt-arrows
        #
        # An arrow also hands the view back to the selection, whether or
        # not it moves one (ticket #75): `Scrollbar#follow` re-arms itself
        # when the selected index changes, so this is what covers Left
        # and Right expanding or collapsing a row in place, and Up on the
        # first row or Down on the last. "The mouse looks, the arrows
        # choose" -- after a wheel scroll, an arrow is the gesture that
        # means "back to where I am".
        #
        # The rows are `Keys::DefaultRows.tree_arrows`: four arms, one per
        # arrow, and the reason Alt+Left alone does not repeat; then PgUp and
        # PgDn, which page the RUN bar's accept panel (plan 430 slice 4a).
        unless cell_keys || read_keys
          input = key_input
          if input.pressed?(Keys::Key::Up) || input.pressed?(Keys::Key::Down) ||
             input.pressed?(Keys::Key::Left) || input.pressed?(Keys::Key::Right)
            @tree_scroll.follow!
          end
          dispatch_keys(Keys::Chain::TreeArrows) do |row|
            fire!(row)
            true
          end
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
        # It must stay above `#handle_matrix_mouse`, which consumes every
        # frame of a quadrant drag (#325); only a real display can see it.
        # Why: docs/design/app/tree-input.md#escape-before-the-mouse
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
        # ...and #538's armed archive. This guard is an explicit enumeration
        # of the states Escape may leave: a state not named here cannot
        # dispatch the action that would leave it.
        #
        # No render scenario can verify this guard. A scenario's `escape`
        # step calls `@actions["escape"]` directly (`#run_script`'s
        # lookup in app_script.cr) and never passes through this
        # condition, and no script step presses a key. `archive-disarmed`
        # proves the action, not this condition.
        # Why: docs/design/app/tree-input.md#escape-armed-archive
        #
        # ...and plan 369 slice 3's Updates view, and '← Updates' on a note a
        # row opened: Esc closes the one and goes back from the other (U11).
        # Found by `updates-gesture.sh`, as this comment says it would be:
        # every scenario passed with these two missing.
        #
        # The guard below is that enumeration. The table's `TreeEscape` row
        # names the action it decides on.
        unless cell_keys
          escaped = dispatch_keys(Keys::Chain::TreeEscape) do |row|
            next false unless @drag_item_id || matrix_dragging? || table_row_dragging? || table_column_dragging? || board_dragging? ||
                              @armed_attachment || shader_offer_visible? || @search_open || @armed_archive ||
                              updates_shown? || updates_back_offered? || recipe_panel_open? || to_accept_page_shown?
            fire!(row)
            true
          end
          return if escaped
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
        # Plan 1009's table row drag, on the matrix's terms (app_table_drag.cr).
        return if handle_table_row_mouse(mx, my)
        return if handle_table_column_mouse(mx, my)
        # Plan 1009's board drags, on the same terms (app_board_drag.cr).
        return if handle_board_mouse(mx, my)

        # #476: the frames after a press that placed a reading caret. Ahead
        # of the press routing so a held button is answered here, as a
        # drag, and never reaches the tree's own drag-to-reparent.
        if @read_dragging
          read_drag!(mx, my, Raylib::MouseButton::Left.down?)
          return if @read_dragging
        end

        # The three arms are `PressRoute.tree_press`'s (#510), and the search
        # strip has one because it sits below `#content_h`, where no pane
        # reaches.
        # Why: docs/design/app/tree-input.md#tree-press-routing
        #
        # **Deliberately here, inside the mode's own method, rather than
        # in `#update`'s call tree, where `#update_after_layout` dispatches
        # every mode through `#update_mode_answer` (app_kit.cr).** Every
        # mode `#mode_answer` maps to a panel is a modal overlay, and a
        # press on furniture behind a modal belongs
        # to the modal. An arm in `#update` would make the drawer
        # clickable under every one of them, and nothing would go red:
        # `#handle_click` offers a click to the search surface before it
        # tests any mode, so a scripted `click:x:y` already reaches the
        # drawer in every mode.
        # `ui/tree-press-check.sh` is what fails if this call moves.
        #
        # Plan 369 slice 3: a real press in the tree closes the Updates
        # view first, as a scripted one does in `#handle_click`, even on the
        # note already selected, where the selection does not move.
        close_updates! if updates_shown? && Raylib::MouseButton::Left.pressed? && @panes.tree.contains?(mx, my)
        close_to_accept_page! if to_accept_page_shown? && Raylib::MouseButton::Left.pressed? && @panes.tree.contains?(mx, my)
        case tree_press_route(mx, my, Raylib::MouseButton::Left.pressed?, Raylib::MouseButton::Right.pressed?)
        in PressRoute::TreePress::ClickDrawer
          handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
          handle_right_click(mx, my) if Raylib::MouseButton::Right.pressed?
          return
        in PressRoute::TreePress::ClickFooter
          handle_click(mx, my)
          return
        in PressRoute::TreePress::RightUpdates
          handle_right_click(mx, my)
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

        # The nav tree's own bar (plan 285, SLICE TREEBAR): its thumb and track
        # take a press before the tree reads it as a row press.
        update_tree_scroll_drag
        handle_tree_mouse
        tick_tree_autoscroll
        tick_tree_tooltip
        tick_empty_recent
        tick_author_card
        tick_bad_date
        tick_recipe_hover
        tick_updates(frame_seconds)

        # Wheel over the body pane scrolls it in `Tree` mode too: it is a
        # real, readable view now, not a pane that only exists while it
        # has the caret.
        #
        # Over the body *pane*, not everything right of the divider, through
        # `PressRoute` -- the same predicate `#update_edit_body` asks.
        # Why: docs/design/app/tree-input.md#tree-wheel-body-pane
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
        # Plan 308's field takes the wheel over itself first (frame Q3c).
        # Plan 369 slice 3's view scrolls its own rows, never the note under it.
        unless handle_updates_wheel(mx, my, wheel) || handle_accept_page_wheel(mx, my, wheel) ||
               handle_question_field_wheel(mx, my, wheel) ||
               handle_guidance_wheel(mx, my, wheel) || handle_context_wheel(mx, my, wheel) ||
               handle_recipe_accept_wheel(mx, my, wheel)
          # Plan 1009: Shift and the wheel over a board scroll it sideways.
          unless handle_matrix_wheel(mx, my, wheel) || handle_calendar_wheel(mx, my, wheel) ||
                 handle_board_wheel(mx, my, wheel)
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

        # The Accel chain, then the plain one. Each is one `elsif` in the
        # table, so one action a frame, and Accel decides which of the two
        # can match. The rows, and the reason for each chord, are in
        # `Keys::DefaultRows.tree_accel` and `.tree_plain`. Ctrl+Q is in
        # neither: it quits from every mode, so `#update_after_layout`
        # answers it ahead of every mode's keys (#579).
        dispatch_keys(Keys::Chain::TreeAccel) do |row|
          fire!(row)
          true
        end
        dispatch_keys(Keys::Chain::TreePlain) do |row|
          # #476: while the reading caret has the keys, Enter was answered
          # in `#update_read_keys`, and Delete and Tab belong to the body,
          # which does nothing with them. The row is still taken, so no
          # later row fires; nothing runs, so it is not traced. F2 and
          # F10 keep their meaning.
          unless tree_plain_swallowed?(row.action, read_keys)
            fire!(row)
          end
          true
        end
      end

      # The tree's plain-chain actions a reading caret's keys stop (#476).
      READ_CARET_SWALLOWS = {"create-sibling", "create-child", "delete", "indent", "outdent"}

      # Whether a plain-chain row is taken and nothing runs: those actions
      # while the reading caret has the keys, and while the To accept page
      # is shown, where no key may create, delete or move a note behind it
      # (REVIEW 3101).
      def tree_plain_swallowed?(action : String, read_keys : Bool) : Bool
        (read_keys || to_accept_page_shown?) && READ_CARET_SWALLOWS.includes?(action)
      end
    end
  end
end
