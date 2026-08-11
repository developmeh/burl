require "raylib-cr"
require "raylib-cr/raygui"
require "burl-backend/burl"
require "raylib-widgets/tree_view"
require "raylib-widgets/text_editor"
require "raylib-widgets/syntax_highlighter"
require "raylib-widgets/splitter"
require "raylib-widgets/scrollbar"
require "raylib-widgets/popup_menu"
require "./nuklear"
require "./edit_controller"
require "./autosaver"
require "./settings"
require "./footer"
require "./fonts"
require "./file_browser"
require "./rich_text"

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
    # `app.cr`/`app_draw.cr`/`app_manifest.cr`/`app_context_menu.cr` all
    # reopen this one class
    # rather than each owning a fragment of unrelated state -- this file
    # is construction, the keyboard/mouse-model action table, and per-
    # frame input handling; `app_draw.cr` is drawing; `app_manifest.cr`
    # is the ADR-0013 render-harness support; `app_context_menu.cr` is
    # the tree's right-click menu, state and update and draw together
    # since all three are about one overlay nothing else touches.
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
      # returns to `Tree`. They differ only in what draws them --
      # `RaylibWidgets::PopupMenu` for the first, Nuklear for the second
      # (`burl_ui/app_context_menu.cr` says why the newer one is not the
      # older one).
      enum Mode
        Tree
        Rename
        EditBody
        Settings
        ContextMenu
        # The File dropdown (Open database / Settings / Quit), and the
        # "Open database" file browser it leads to. Both are modal
        # overlays over the tree exactly the way `Settings` already is --
        # same shape, deliberately, rather than a second mechanism: each
        # gets an `update_*`/`draw_*` pair (`app_file_menu.cr`) and
        # leaves by the one `"escape"` action every other mode leaves by.
        FileMenu
        OpenDatabase
      end

      ROW_HEIGHT = 22

      # The footer bar (docs/design/mockups.html rev 2, frame 1): one
      # strip across the bottom of the window carrying the system menu,
      # the file details, the mode chips and the save state.
      #
      # 20px is the mockup's own figure and is kept literally, unlike its
      # 26px rows -- a bar of fixed chrome has no reason to track
      # `ROW_HEIGHT` (which is the *document's* row grid and moves with
      # the font size the settings panel controls), and 20px is what the
      # zones below were laid out against.
      #
      # Every other region in the window is now `#content_h` tall rather
      # than `@window_h` tall, which is the whole geometric weight of
      # this item: the tree, the divider and the body pane all stop at
      # the footer's top edge, and `@visible_rows` counts rows into the
      # smaller space.
      FOOTER_H = 20
      # Chrome, so a fixed size rather than `@settings.font_size` -- the
      # same call `MENU_FONT_SIZE` already makes for the popup menus, and
      # for the same reason: a 20px bar cannot grow with the document's
      # font. Smaller than `MENU_FONT_SIZE` because it has to fit inside
      # 20px rather than 22 and sits next to nothing it needs to match.
      FOOTER_FONT_SIZE = 14
      # The `☰ menu` trigger's width. Wide enough for the label at
      # `FOOTER_FONT_SIZE` with raygui's own padding either side.
      FOOTER_MENU_W = 64
      # Gap between footer zones, and from the window's edges.
      FOOTER_PAD = 8
      # Frames the `writing N.N MB...` indicator is held up before the
      # (blocking) write actually runs. Two, not one, because of the
      # buffer swap: what `#draw` renders this frame is presented at the
      # next one, so a single-frame announcement can be replaced by the
      # post-save frame before it has ever been on screen.
      SAVE_ANNOUNCE_FRAMES = 2

      # Where the tree/body split starts -- `Splitter` (raylib-widgets)
      # owns this at runtime, but the render harness's committed goldens
      # were all recorded with the divider here, so moving this default
      # would be a silent break of every one of them, not just a number.
      INITIAL_TREE_PANE_WIDTH = 380
      DIVIDER_GAP             =  20 # px between the divider and the body pane's left edge
      RENAME_BUFFER_SIZE      = 256

      # Layout constants that don't depend on window size at all --
      # PANEL_W/H, tree_pane_width, body_pane_x/width do (see the
      # per-frame recompute in `#update`), so those are instance
      # variables, not constants here.
      PANEL_X  = 4
      PANEL_Y  = 8
      TEXT_X   = 10
      TEXT_TOP = 10

      # Settings panel (docs/design/0001-ui-overview.md's font-size gap,
      # closed this session): a fixed spot inside the tree pane, small
      # enough at `PopupMenu`'s own default 160px width and four 22px
      # rows to stay inside the "tree" region the render-harness manifest
      # already declares unconditionally, so no new region is needed for
      # it. Its own chrome uses a fixed size rather than `@settings.font_size`
      # -- the menu that changes the document's font shouldn't itself
      # balloon along with it.
      #
      # Expanded this item into two blocks stacked at one origin and one
      # width: a **form block** of real raygui controls (see
      # `#draw_settings_panel`) above the `RaylibWidgets::PopupMenu` that
      # still holds what remains of the old click-an-entry rows
      # ("Close"). `#settings_control_bounds` says why a raygui control
      # cannot be a `PopupMenu::Entry`.
      #
      # 40 + 300 = 340, comfortably left of the divider's 380 default:
      # ink outside a declared region fails every render scenario at
      # once, and the "tree" region ends at the divider.
      SETTINGS_PANEL_X = 40
      SETTINGS_PANEL_Y = 60
      SETTINGS_PANEL_W = 300
      # One form row's slot, and the control's own box inside it -- the
      # control is shorter than its row so neighbouring controls don't
      # touch, the same couple of pixels of air `ROW_HEIGHT` leaves the
      # tree's rows.
      SETTINGS_ROW_H     = 26
      SETTINGS_CONTROL_H = 22
      # Labels are drawn by `#draw_text` in the app's own font (exactly
      # as `#draw_popup_menu` draws an entry's label), not handed to
      # raygui as a control's `text` argument: raygui places a control's
      # label from a *global* per-control alignment style, so lining four
      # of them up against this panel's left column would mean mutating
      # four style properties and putting them all back.
      SETTINGS_LABEL_W   = 150
      SETTINGS_CONTROL_W = 140
      # raygui's own `DROPDOWNBOX, DROPDOWN_ITEMS_SPACING` default, read
      # out of `GuiLoadStyleDefault` in raygui.h rather than guessed --
      # `#settings_panel_bounds` needs it to know how far an *open*
      # dropdown reaches below its own row, and raygui offers no way to
      # ask a control how big it currently is.
      SETTINGS_DROPDOWN_SPACING = 2
      MENU_FONT_SIZE            = 16

      # The form rows, in drawn order, as indices into the one row-height
      # grid `#settings_control_bounds` lays out. Named rather than
      # spelled `0`..`3` at each of the four places that need them
      # (drawing, the click-away hit test, the panel's own bounds): those
      # have to agree about where each control is, or the panel stops
      # responding where it looks like it should.
      SETTINGS_ROW_FONT_SIZE = 0
      SETTINGS_ROW_AUTOSAVE  = 1
      SETTINGS_ROW_SAVE_ON_CLOSE = 2
      SETTINGS_ROW_WRAP_AT       = 3
      SETTINGS_FORM_ROWS         = 4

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
      FILE_MENU_X      = 0
      FILE_MENU_ROW_H  = ROW_HEIGHT
      FILE_MENU_WIDTH  = 160

      # A mixed-case-plus-digits sample for `#update`'s body-wrap-column
      # estimate -- long enough that per-glyph rounding averages out, and
      # representative of real note text rather than e.g. an all-narrow
      # "iiii" that would under-estimate every other line's width.
      BODY_WRAP_SAMPLE = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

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

      BACKGROUND = Raylib::RAYWHITE
      HIGHLIGHT  = Raylib::SKYBLUE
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

      getter mode : Mode
      getter tree : RaylibWidgets::TreeView(Note)
      getter body_editor : RaylibWidgets::TextEditor
      getter rename_buffer : Bytes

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
      # The "Open database" browser, non-nil only while `Mode::OpenDatabase`
      # is up -- see `app_file_menu.cr`.
      getter file_browser : FileBrowser?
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
      getter window_w : Int32 = 800
      getter window_h : Int32 = 450
      getter tree_pane_width : Int32
      getter panel_w : Int32
      getter panel_h : Int32 = 0
      getter body_pane_x : Int32
      getter body_pane_width : Int32 = 0
      getter body_wrap_columns : Int32 = 48
      getter visible_rows : Int32 = 0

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

      @ctrl_down : Proc(Bool)
      @shift_down : Proc(Bool)
      @actions : Hash(String, Proc(Nil))

      def initialize(@notes : Notes, @db : Database)
        @font = Raylib.get_font_default
        @rename_buffer = Bytes.new(RENAME_BUFFER_SIZE, 0_u8)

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
        @mode = Mode::Tree
        @body_editor = RaylibWidgets::TextEditor.new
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
        @rich_spans = [] of RichText::Span
        @tree_scroll = RaylibWidgets::Scrollbar.new
        @body_scroll = RaylibWidgets::Scrollbar.new
        @drawn_rows = [] of DrawnRow
        @body_lines = 0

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

        # App-level preferences (currently just font size) -- loaded once
        # at startup and saved back immediately on every change (a JSON
        # file this small doesn't need the body editor's debounce), not
        # per `.burl` file (see `Settings`'s own comment for why).
        @settings = Settings.load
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
        # The File dropdown, the same widget the settings panel uses --
        # `PopupMenu`'s own comment calls out "a menu-bar dropdown (open
        # below a label)" as the second shape it was built for, and this
        # is that shape.
        # Row height and width stated rather than defaulted: the menu now
        # opens *upward* from the footer, so `#build_actions` has to know
        # how tall it will be before it can say where its top edge goes
        # (see `FILE_MENU_X`).
        @file_menu = RaylibWidgets::PopupMenu.new(row_height: FILE_MENU_ROW_H, width: FILE_MENU_WIDTH)
        @file_browser = nil.as(FileBrowser?)
        @browse_error = nil.as(String?)
        # Nuklear (the file browser's scrollable list) is created lazily
        # on first use and torn down in `#shutdown!` -- `InitNuklear`
        # needs a live window, and `App.new` deliberately runs *before*
        # `Raylib.init_window` (see `ui.cr`, and `@font` above for the
        # same constraint). `@nk_font_size` records what the context was
        # built with so a font-size change rebuilds it.
        @nk = nil.as(Pointer(Nuklear::Context)?)
        @nk_font_size = 0
        @nk_frame_built = false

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
        @splitter = RaylibWidgets::Splitter.new(position: INITIAL_TREE_PANE_WIDTH, min: 200, max: 700)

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

        @tree_pane_width = INITIAL_TREE_PANE_WIDTH
        @panel_w = @tree_pane_width - 8
        @body_pane_x = @tree_pane_width + DIVIDER_GAP

        # Footer state. The three text fields are recorded by
        # `#draw_footer` at the moment it draws them and read back by
        # `#write_manifest`, the same "ground truth of what was actually
        # drawn" contract `@drawn_rows` follows -- a manifest that
        # recomputed them would be free to disagree with the pixels.
        @db_file_size = nil.as(Int64?)
        @note_count = 0_i64
        @saving = false
        @save_announced_frame = 0
        @footer_file_text = ""
        @footer_save_text = ""
        @footer_chip = Footer::NAV

        @ctrl_down = -> { Raylib::KeyboardKey::LeftControl.down? || Raylib::KeyboardKey::RightControl.down? }
        @shift_down = -> { Raylib::KeyboardKey::LeftShift.down? || Raylib::KeyboardKey::RightShift.down? }
        @actions = build_actions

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
        @tree = RaylibWidgets::TreeView(Note).new(notes.all)
        @ctl = EditController.new(notes, @tree)
        @mode = Mode::Tree
        @body_editor = RaylibWidgets::TextEditor.new
        @body_note_id = nil
        @body_format = nil
        @rich_spans = [] of RichText::Span
        @press_item_id = nil
        @drag_item_id = nil
        @drag_target = nil
        @tree_scroll = RaylibWidgets::Scrollbar.new
        @body_scroll = RaylibWidgets::Scrollbar.new
        @body_autosaver.saved
        @tail_autosaver.saved
        @drawn_rows.clear
        @body_lines = 0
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
        flush_body! if @mode == Mode::EditBody
        opened = Burl::Database.open(path)
        # The outgoing file gets the same treatment `#shutdown!` gives it
        # -- the lean tail is derived from the notes and would otherwise
        # be left stale on disk (ADR-0011) just because the user switched
        # files instead of quitting.
        @db.save if dirty_needs_save?
        @db.close
        reset_to!(Notes.new(opened.db), opened)
      end

      # Everything that has to happen before the process exits, moved out
      # of `ui.cr` (where it ran against `ui.cr`'s own `db` local) so that
      # it can only ever act on the database this App is *currently*
      # holding. See the `db` getter above for why that distinction is
      # load-bearing now that `#open_database!` exists.
      #
      # Called from `ui.cr` after the frame loop and *before*
      # `Raylib.close_window`: `UnloadNuklear` frees GL textures, so it
      # needs the window it allocated them against to still be there.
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
        flush_body! if @mode == Mode::EditBody
        @db.save if @settings.save_on_close && dirty_needs_save?
        @db.close
        if ctx = @nk
          Nuklear.unload_nuklear(ctx)
          @nk = nil
        end
      end

      def dirty_needs_save? : Bool
        @tail_autosaver.dirty?
      end

      def flush_body! : Nil
        return unless id = @body_note_id
        @notes.set_body(id, @body_editor.text)
        # Styling rides the *same* flush the text does rather than
        # getting a save path of its own, and that is the point: spans
        # are character offsets into the body, so a build that could
        # write one without the other has a window in which the file on
        # disk holds formatting that describes text it doesn't have.
        # Two writes rather than one because they are two columns (see
        # `Notes#set_rich_spans` for why they are not one setter), but
        # one caller, with no path between them that can fail.
        #
        # Skipped entirely for every other format: a plain or markdown
        # note has no spans, and writing `"[]"` over its NULL would
        # touch `updated_at` on every note the user so much as looked
        # at, via schema.sql's `notes_set_updated_at` trigger.
        @notes.set_rich_spans(id, RichText.serialize(@rich_spans)) if @body_format == "richtext"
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
      end

      # --- the footer bar: geometry, then what it says ------------------
      #
      # Geometry first because everything else in the window is defined
      # against it now. `#content_h` is what `@window_h` used to be for
      # every pane and for `@visible_rows`; `#footer_y` is the one line
      # they all stop at.
      #
      # Methods rather than ivars recomputed in `#update`, unlike the
      # rest of the layout: both are pure functions of `@window_h`, so
      # there is nothing to keep in step and no frame in which they can
      # be stale -- including the frames before the first `#update` runs
      # at all, which is where `#run_script` and `#build_actions` (the
      # menu's upward anchor) read them from.

      def content_h : Int32
        Math.max(@window_h - FOOTER_H, 1)
      end

      def footer_y : Int32
        content_h
      end

      # The `☰ menu` trigger's rectangle. One definition, read by
      # `#draw_footer` (which draws the real `Raygui.button` there) and
      # by `#update_file_menu` (which has to know not to treat a press on
      # it as a click-away) -- the same "computed once, not twice" rule
      # `file_browser_bounds` follows.
      def footer_menu_bounds : Tuple(Int32, Int32, Int32, Int32)
        {0, footer_y + 1, FOOTER_MENU_W, FOOTER_H - 1}
      end

      def in_footer_menu?(px : Int32, py : Int32) : Bool
        x, y, w, h = footer_menu_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # `BURL_UI_CLOCK` pins what the `saved HH:MM` indicator prints, the
      # same testability pattern `BURL_UI_SETTINGS`/`SCREENSHOT`/
      # `MANIFEST`/`SCRIPT` already use -- and this one is not optional
      # decoration: a wall clock in a pixel-exact golden would make every
      # committed image expire after a minute. Only the *display* is
      # pinned; whether there is a save to report at all still comes from
      # `Autosaver#last_saved_at`.
      CLOCK_OVERRIDE = ENV["BURL_UI_CLOCK"]?

      private def saved_at_text : String?
        return nil unless at = @tail_autosaver.last_saved_at
        CLOCK_OVERRIDE || at.to_s("%H:%M")
      end

      # How long until the next autosave of either tier -- whichever is
      # nearer, counting only the tiers that actually have something
      # pending. Both count, because both are "work that is not on disk
      # yet" from the user's side of the screen: the short one flushes
      # the editor buffer into SQLite, the long one rebuilds the lean
      # tail (see `Autosaver`'s own comment for the split).
      private def seconds_to_autosave : Float64
        pending = [] of Float64
        pending << @body_autosaver.seconds_until_due if @body_autosaver.dirty?
        pending << @tail_autosaver.seconds_until_due if @tail_autosaver.dirty?
        pending.min? || 0.0
      end

      private def footer_save_state : String
        Footer.save_state(
          writing: saving?,
          dirty: @body_autosaver.dirty? || @tail_autosaver.dirty?,
          # No file, no size: `#update` leaves this nil for a path that
          # isn't there, which is the one signal the app has for "none of
          # this is on disk".
          on_disk: !@db_file_size.nil?,
          size_bytes: @db_file_size,
          seconds_to_save: seconds_to_autosave,
          saved_at: saved_at_text)
      end

      # The file-details zone, which doubles as the transient status line
      # while an operation is in progress (mockup rev 2, frame 5) rather
      # than being a second widget that is empty almost always.
      private def footer_file_details : String
        drag_status_text || Footer.file_details(
          @db_file_size ? File.basename(@db.path) : nil, @db_file_size, @note_count)
      end

      # `move "Another one" -> Getting started - esc cancels`, or nil
      # when no drag is in progress.
      #
      # Reads the drag state `#handle_tree_mouse` already keeps
      # (`@drag_item_id` becomes non-nil only past `DRAG_THRESHOLD_PX`,
      # and `@drag_target` is recomputed every frame for the insertion
      # line) -- this adds no state to the drag and does not touch it.
      # Titles come from the same `visible_rows` snapshot the rows are
      # drawn from, so the footer can only ever name a row that is on
      # screen.
      private def drag_status_text : String?
        return nil unless id = @drag_item_id
        rows = @tree.visible_rows
        return nil unless dragged = rows.find { |r| r.item.id == id }
        parent_id = @drag_target.try(&.parent_id)
        parent = parent_id ? rows.find { |r| r.item.id == parent_id }.try(&.item.title) : nil
        Footer.drag_status(dragged.item.title, parent)
      end

      # Which mode chip is lit.
      #
      # A drag wins over the mode because it is the only one of these
      # that is a *gesture in progress* rather than a resting state --
      # the tree keeps `Mode::Tree` throughout a drag, so without this
      # the chip would say `nav` during the one operation the footer is
      # simultaneously narrating.
      #
      # Every modal overlay (`Settings`/`FileMenu`/`ContextMenu`/
      # `OpenDatabase`/`Rename`) falls to `nav` through the `else`, which
      # is deliberate rather than unhandled: the `Mode` enum's own
      # comment calls them modal overlays *over the tree*, not a third
      # place the keyboard can be. The same `else` is what a later
      # `Mode::Find` displaces -- it adds one `when` here and nothing
      # else (`Footer::FIND` already exists, and `Footer.chips` already
      # handles a third chip name).
      private def mode_chip : String
        return Footer::MOVE if @drag_item_id
        case @mode
        when Mode::EditBody then Footer::SRC
        else                     Footer::NAV
        end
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
      private def draw_text(text : String, x : Int32, y : Int32, size : Int32, color : Raylib::Color) : Nil
        Raylib.draw_text_ex(@font, text,
          Raylib::Vector2.new(x: x.to_f32, y: y.to_f32),
          size.to_f32, Fonts::TEXT_SPACING, color)
      end

      # Rounded, not truncated: this is a width in pixels, and
      # `#visual_column_for_pixel` compares it against a click position,
      # where consistently biasing half a pixel toward zero is a free
      # way to make the caret land one character early on some columns.
      private def measure_text(text : String, size : Int32) : Int32
        Raylib.measure_text_ex(@font, text, size.to_f32, Fonts::TEXT_SPACING).x.round.to_i
      end

      # Named UI actions.
      #
      # The keyboard bindings in `#update` and the scripted steps
      # `#run_script` replays both dispatch through this one table, and
      # that is the point of it: a harness that poked the widget through
      # some private back door would be verifying a code path no user
      # ever takes. Binding a key and making that behaviour testable are
      # the same act here.
      #
      # Anything added to the keyboard model belongs here, and a render
      # scenario naming it belongs in ui/spec/render/scenarios.tsv.
      private def build_actions : Hash(String, Proc(Nil))
        {
          "up"    => ->{ @tree.move_selection(-1); nil },
          "down"  => ->{ @tree.move_selection(1); nil },
          "left"  => ->{ @tree.move_left; nil },
          "right" => ->{ @tree.move_right; nil },

          # D3 tree editing. The `tail_autosaver.edited` calls live here
          # rather than at the binding sites, so a scripted run and a
          # real keypress leave exactly the same state behind, autosave
          # timers included.
          "create-sibling" => ->{ @ctl.create_sibling_after_selected; @tail_autosaver.edited },
          # myBase's `[Outline - New child item]`. No keyboard binding
          # yet -- the right-click menu
          # (`burl_ui/app_context_menu.cr`) is its first and only
          # trigger, which is precisely why it belongs in this table
          # anyway: a menu entry that called `EditController` directly
          # would be exactly the second path `build_actions` exists to
          # prevent, and would be unscriptable besides.
          "create-child"   => ->{ @ctl.create_child_of_selected; @tail_autosaver.edited },
          "delete"         => ->{ @ctl.delete_selected; @tail_autosaver.edited },
          "indent"         => ->{ @ctl.indent_selected; @tail_autosaver.edited },
          "outdent"        => ->{ @ctl.outdent_selected; @tail_autosaver.edited },
          "undo"           => ->{ @ctl.undo; @tail_autosaver.edited },
          "redo"           => ->{ @ctl.redo; @tail_autosaver.edited },

          "rename" => ->{
            if row = @tree.selected_row
              @mode = Mode::Rename
              @rename_buffer.fill(0_u8)
              title_bytes = row.item.title.to_slice
              copy_len = Math.min(title_bytes.size, RENAME_BUFFER_SIZE - 1)
              title_bytes[0, copy_len].copy_to(@rename_buffer)
            end
            nil
          },

          # D4. Hands the caret to the body pane. It no longer *opens*
          # anything: the selected note's body is already loaded and
          # already on screen (`#sync_body_to_selection!`), so all that
          # is left here is who receives keystrokes. Still calls the
          # sync first, because a scripted run replays these actions
          # before the first `#update` ever runs (`ui.cr` calls
          # `run_script` before the frame loop), so "the sync already
          # happened this frame" is true for a real keypress and not for
          # a script step -- `run_script` calls it per step for the same
          # reason, and a second call is a no-op once the ids agree.
          "edit-body" => ->{
            sync_body_to_selection!
            @mode = Mode::EditBody if @tree.selected_row
            nil
          },

          # "Exactly one way back from every state" (design 0003), so a
          # scenario can exercise leaving a mode and not only entering it.
          # Leaving `EditBody` now gives the caret back to the tree and
          # saves immediately; it does *not* hide the body, which stays
          # on screen as the read-only view of the selected note. The
          # `body-closed-again` golden is the visible record of that
          # difference.
          # Doubles as the settings panel's "Close" entry and its
          # click-away dismissal -- nothing settings-specific needs
          # saving here since `font-increase`/`font-decrease` already
          # persist immediately, unlike the body editor's debounced flush.
          "escape" => ->{
            flush_body! if @mode == Mode::EditBody
            if @mode == Mode::Settings
              @settings_menu.close
              # Leaving the panel with the dropdown still flagged open
              # would reopen it that way next time -- the flag is the
              # control's whole memory (see `@wrap_dropdown_open`), and
              # nothing else clears it.
              @wrap_dropdown_open = false
            end
            @file_menu.close if @mode == Mode::FileMenu
            close_file_browser! if @mode == Mode::OpenDatabase
            # ...and abandons a drag-to-reparent in progress. Added by
            # the footer item rather than found there: the status line
            # the mockup specifies for a drag ends in `esc cancels`, and
            # nothing implemented that -- a drag could only ever be
            # committed, by releasing. Shipping the sentence without the
            # behaviour would make the footer lie about the one operation
            # it is narrating, and this is the same "exactly one way back
            # from every state" rule (docs/design/0003-ui-patterns.md)
            # every other mode already follows.
            #
            # It clears the *press* as well as the drag, so the still-held
            # button cannot immediately start a second drag from the same
            # gesture: `#handle_tree_mouse`'s drag branch is guarded on
            # `@press_item_id`, so a cancelled drag stays cancelled until
            # the button goes up and comes down again.
            cancel_drag
            @mode = Mode::Tree
            nil
          },

          # Settings/fonts (this session) -- a small floating panel built
          # on `RaylibWidgets::PopupMenu`, the same widget a future
          # right-click context menu will use. `refresh_settings_menu`
          # rebuilds the entries so the "Font size: N" label reflects the
          # new value immediately rather than on next open.
          "settings" => ->{
            @mode = Mode::Settings
            refresh_settings_menu
            nil
          },
          # The keyboard's (and a scenario's) way to every value the
          # panel's raygui controls can set with the mouse. They are not
          # a parallel implementation of those controls: each one calls
          # the very same `set_*!` method the control's own read-back
          # calls (see `#draw_settings_panel`), so "clicked the spinner"
          # and "pressed +" cannot drift apart in what they persist or in
          # what they push into the live autosaver.
          #
          # Zero-argument, like every other entry in this table, which is
          # what decides their shape: stepping verbs rather than setters.
          # A `"wrap-at"` that took a value would need a second dispatch
          # mechanism for exactly one caller.
          "font-increase" => ->{ set_font_size!(@settings.font_size + 1) },
          "font-decrease" => ->{ set_font_size!(@settings.font_size - 1) },
          "autosave-interval-increase" => ->{
            set_autosave_interval!(@settings.autosave_interval_seconds + 1)
          },
          "autosave-interval-decrease" => ->{
            set_autosave_interval!(@settings.autosave_interval_seconds - 1)
          },
          "save-on-close-toggle" => ->{ set_save_on_close!(!@settings.save_on_close) },
          "wrap-at-next"         => ->{ set_wrap_at_index!(@settings.wrap_at_index + 1) },
          # Not a preference -- the dropdown's open/closed state, which
          # is the one thing about these three rows a click can change
          # without changing a value. In the table because a render
          # scenario has no other way to photograph an *open* dropdown:
          # scripted steps run before the first frame, so raygui never
          # sees the mouse press that would open it.
          "wrap-dropdown-toggle" => ->{
            @wrap_dropdown_open = !@wrap_dropdown_open if @mode == Mode::Settings
            nil
          },

          # File menu (this session) -- see `app_file_menu.cr` for the
          # panel itself, and for why F10 opens it. Every entry in the
          # dropdown dispatches through this same table by name, exactly
          # as the settings panel's entries do, so "click File > Quit"
          # and the scripted `"quit"` step are the same code path rather
          # than two that have to be kept agreeing.
          "file-menu" => ->{
            @mode = Mode::FileMenu
            entries = file_menu_entries
            # Opening upward: the menu's *bottom* edge is the footer's
            # top edge, so the y it opens at is that minus its own
            # height. F10 and a click on the footer's trigger both land
            # here, so there is still exactly one place that decides
            # where this menu appears.
            @file_menu.open_at(FILE_MENU_X, footer_y - entries.size * FILE_MENU_ROW_H, entries)
            nil
          },
          "open-database" => ->{
            @file_menu.close
            open_file_browser!
            nil
          },
          # Sets a flag the frame loop reads; it does *not* call
          # `Raylib.close_window` (see `quit_requested?`). The actual
          # flush/save/close is `#shutdown!`, which runs once after the
          # loop for every way of leaving it -- so quitting from the menu
          # and closing the window with the title bar's X save exactly the
          # same amount.
          "quit" => ->{
            @file_menu.close
            @quit_requested = true
            nil
          },

          # Rich text (this item). One entry per toolbar button, because
          # every entry in this table is zero-argument and "bold" and
          # "red" are different verbs, not one verb with an argument --
          # the same shape the settings panel's `font-increase`/
          # `font-decrease` pair already has.
          #
          # These are in the table rather than called from the toolbar's
          # click handler directly for the reason the whole table exists:
          # a button that reached `RichText.apply` by itself would be a
          # path no render scenario could take, and the scenarios that
          # cover this feature name these strings.
          #
          # No keyboard bindings yet (no Ctrl+B): the toolbar is this
          # item's stated surface, and a binding would need a decision
          # about what Ctrl+B does in a *non*-richtext note that nothing
          # has asked for yet. Being in this table is what makes adding
          # one later a one-line change in `#update_edit_body`.
          "rich-bold"       => ->{ rich_apply_to_selection(bold: true) },
          "rich-italic"     => ->{ rich_apply_to_selection(italic: true) },
          "rich-color-red"  => ->{ rich_apply_to_selection(color: RICH_RED) },
          "rich-color-blue" => ->{ rich_apply_to_selection(color: RICH_BLUE) },

          # The file browser's own verbs. Keyboard (arrows/Enter in
          # `update_open_database`), the Nuklear buttons, and a scripted
          # step all go through these three rather than each poking
          # `FileBrowser` directly.
          "browse-up"   => ->{ @file_browser.try(&.move_selection(-1)); nil },
          "browse-down" => ->{ @file_browser.try(&.move_selection(1)); nil },
          "browse-open" => ->{ activate_browser_selection; nil },

          # Not a keybinding — a harness convenience, so a scenario can
          # reach a deep tree without spelling out a long path of arrow
          # presses. Still goes through the same public expand API the
          # right-arrow does.
          "expand-all" => ->{
            loop do
              collapsed = @tree.visible_rows.select { |r| r.has_children && !r.expanded }
              break if collapsed.empty?
              collapsed.each { |r| @tree.expand(r.item.id) }
            end
            nil
          },
        }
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

        if @mode == Mode::EditBody
          flush_body!
          @mode = Mode::Tree
        end
        @body_note_id = id
        # Re-read the row *after* the flush, not before: `flush_body!`
        # re-snapshots the tree's items, so a row captured earlier would
        # be a copy from the superseded array.
        row = @tree.selected_row
        @body_editor = RaylibWidgets::TextEditor.new(row.try(&.item.body) || "")
        # Loaded here, beside the body, for exactly the reason the body
        # is: this is the one place either can come from, so a note's
        # text and the offsets describing it are always read out of the
        # same row of the same snapshot. `RichText.parse` is tolerant by
        # contract, so a NULL column (every note that has never been
        # styled) and a corrupt one both arrive as "no styling" rather
        # than needing a case here.
        @body_format = row.try(&.item.format)
        @rich_spans = RichText.parse(row.try(&.item.rich_spans) || "")
        @body_scroll.scroll_to(0)
      end

      # Is (`px`, `py`) over the body pane *and* is there a body there to
      # click into? Both halves matter: with nothing selected there is no
      # body pane at all, and a click in that empty space must not put
      # the caret into an editor bound to no note.
      private def in_body_pane?(px : Int32, py : Int32) : Bool
        # `py < footer_y` for the same reason the other two halves are
        # here: the footer runs the full width of the window, so without
        # it a click on the save-state text would put the caret in the
        # body's last line.
        !@body_note_id.nil? && px >= @body_pane_x && py >= TEXT_TOP && py < footer_y
      end

      # Where a left-click goes, for *every* caller: the real mouse (via
      # `#handle_tree_mouse` and `#update_tree`), the click-away path out
      # of `EditBody`, and `run_script`'s `"click:x:y"`. One router rather
      # than three, so a scripted click cannot reach a different outcome
      # than a real one -- the same "no back door" rule `build_actions`
      # states, applied to the one gesture that can't be a zero-argument
      # action.
      #
      # Ctrl+click's half of multi-cursor: drop an additional caret
      # wherever the pointer is, leaving every existing one where it is.
      #
      # A `def`, not a `private def`, for the same reason `handle_click`
      # is: `#update_edit_body`'s real Ctrl+click and `#run_script`'s
      # `"add-cursor:x:y"` both go through this one method, so a
      # scripted multi-cursor scenario exercises the gesture a user
      # actually makes rather than poking `TextEditor` directly.
      def add_body_cursor(px : Int32, py : Int32) : Nil
        return unless in_body_pane?(px, py)
        return unless pos = body_position_at(px, py)
        @body_editor.add_cursor_at(pos)
      end

      # One typed character arriving at the body editor -- the single
      # place that happens, for the real per-frame `GetCharPressed`
      # drain in `#update_edit_body` and for `#run_script`'s `"type:"`
      # alike.
      #
      # It used to be two: the script step called
      # `TextEditor#insert_char` itself, which was harmlessly identical
      # right up until "insert at the cursor" stopped being one
      # unambiguous thing. A scripted typing test that quietly only
      # ever fed one hardcoded cursor would assert nothing at all about
      # the multi-cursor path it looks like it is covering -- the exact
      # "no back door" failure `build_actions`' own comment is about,
      # arrived at from the other direction.
      def type_char(ch : Char) : Nil
        return unless @mode == Mode::EditBody
        @body_editor.insert_char(ch)
      end

      # A click in the body pane hands the caret to the editor *and*
      # positions it in the same gesture; anything else is a tree click.
      def handle_click(px : Int32, py : Int32) : Nil
        if in_body_pane?(px, py)
          # Safe to switch mode before positioning only because the body
          # pane's origin does not depend on the mode -- see
          # `App#rich_toolbar_reserved?` (app_rich_text.cr) for the bug
          # that established that, which this ordering would otherwise
          # reintroduce.
          @mode = Mode::EditBody
          position_body_cursor(px, py, extending: false)
        else
          handle_tree_click(px, py)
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
        return if py < PANEL_Y || py >= footer_y
        row_index = @tree_scroll.offset + (py - PANEL_Y) // ROW_HEIGHT
        rows = @tree.visible_rows
        return unless row = rows[row_index]?
        marker_column_width = (row.depth + 1) * 2 * 8 # "  " per depth + the marker glyph, ~8px/char
        if row.has_children && px < marker_column_width
          @tree.toggle_expand(row.item.id)
        else
          @tree.select_index(row_index)
        end
      end

      # The id of whichever tree row sits under (`px`, `py`), or nil off
      # the row band entirely -- the mouse-down half of drag-to-reparent;
      # `handle_tree_click` above is the analogous "and then do something
      # with it" for a plain click, kept separate because a press doesn't
      # yet know if it's going to become a click or a drag.
      private def tree_item_at(px : Int32, py : Int32) : Int64?
        # Same footer guard, same reason as `#handle_tree_click` -- this
        # is the press half of the gesture that one is the click half of.
        return nil if py < PANEL_Y || py >= footer_y
        row_index = @tree_scroll.offset + (py - PANEL_Y) // ROW_HEIGHT
        @tree.visible_rows[row_index]?.try(&.item.id)
      end

      # Which gap in `@tree.visible_rows` (0..size) the pointer at `py` is
      # over -- rounded to whichever side of the row under it the pointer
      # is closer to, since a drop target is a gap *between* rows, not a
      # row itself the way a click's hit-test is.
      private def insertion_index_for(py : Int32) : Int32
        return 0 if py < PANEL_Y
        local = py - PANEL_Y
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
        in_tree_pane = mx < @tree_pane_width

        # Right-click opens the row's context menu
        # (`burl_ui/app_context_menu.cr`) and consumes the frame -- it
        # deliberately shares nothing with the press/drag/release state
        # machine below, which is entirely about the left button: a
        # right-click is decided the instant it lands, with no threshold
        # to wait out and no release to interpret. Returning here rather
        # than falling through keeps that separation honest, at the cost
        # of one frame's wheel scroll on the frame the menu opens.
        if Raylib::MouseButton::Right.pressed? && in_tree_pane
          open_context_menu_at(mx, my)
          return
        end

        if Raylib::MouseButton::Left.pressed? && in_tree_pane
          @press_item_id = tree_item_at(mx, my)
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
          elsif @press_item_id
            handle_click(@press_x, @press_y)
          end
          @press_item_id = nil
          @drag_item_id = nil
          @drag_target = nil
        end

        wheel = Raylib.get_mouse_wheel_move
        @tree_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && in_tree_pane
      end

      # Replays a comma-separated action list before the first frame is
      # drawn, which is how a render scenario reaches a specific view
      # without an interactive user. Safe to call before the window even
      # opens: these mutate widget state only, and `#draw` is a pure
      # function of that state. `"click:x:y"` steps call
      # `handle_tree_click` directly rather than going through `actions`
      # -- everything else here is zero-argument by design, and a click
      # fundamentally isn't. Colon, not comma, between x and y -- the
      # outer script itself splits on comma, so a step containing one
      # would silently fragment into two garbage steps instead of one
      # click. Found by running it: the first attempt used "click:x,y"
      # and the harness caught it immediately as an IndexError, not a
      # comment that would have caught it first.
      def run_script(script : String) : Nil
        script.split(',').each do |step|
          step = step.strip
          next if step.empty?
          # One step stands in for one frame's input, so the body/
          # selection sync `#update` runs before dispatching a frame's
          # input has to run before dispatching a step's too -- otherwise
          # a scripted "down, then edit-body" would open the body of the
          # row that *was* selected. `run_script` runs before the first
          # `#update` (see `ui.cr`), so there is no earlier sync to lean
          # on here.
          sync_body_to_selection!
          if step.starts_with?("click:")
            x_s, y_s = step[6..].split(':')
            handle_click(x_s.to_i, y_s.to_i)
            next
          end
          # "drag:x1:y1:x2:y2" -- picks up whatever's at (x1,y1) and drops
          # it at (x2,y2), computed the same way a real mouse-down/move/up
          # would (`tree_item_at` + `TreeView#drop_target` +
          # `commit_drag`), just without needing intermediate frames the
          # way a real drag's threshold detection does -- there's no
          # partial-drag state to script here, only the outcome.
          if step.starts_with?("drag:")
            x1_s, y1_s, x2_s, y2_s = step[5..].split(':')
            if item_id = tree_item_at(x1_s.to_i, y1_s.to_i)
              @tree.select_item(item_id)
              target = @tree.drop_target(item_id, insertion_index_for(y2_s.to_i), desired_depth_for(x2_s.to_i))
              commit_drag(target)
            end
            next
          end
          # "drag-hover:x1:y1:x2:y2" -- same pickup/target math as "drag:"
          # but leaves the drag in progress (`@drag_item_id`/`@drag_target`
          # set, nothing committed) for the captured frame instead of
          # releasing it -- the only way to render the actual
          # insertion-line/dashed-row/highlighted-parent visual, since
          # every other scripted mutation captures the frame *after* it
          # lands, not mid-gesture.
          if step.starts_with?("drag-hover:")
            x1_s, y1_s, x2_s, y2_s = step[11..].split(':')
            if item_id = tree_item_at(x1_s.to_i, y1_s.to_i)
              @drag_item_id = item_id
              @tree.select_item(item_id)
              @drag_target = @tree.drop_target(item_id, insertion_index_for(y2_s.to_i), desired_depth_for(x2_s.to_i))
            end
            next
          end
          # "right-click:x:y" -- opens the tree context menu on the row
          # at (x,y), through the very same `open_context_menu_at` a real
          # right-click in `#handle_tree_mouse` calls. Same shape and same
          # reason as `"click:x:y"` above: a coordinate-taking gesture
          # can't be a zero-argument entry in `@actions`, but it still
          # gets exactly one implementation. What this step deliberately
          # does *not* do is fake a mouse event -- there is nothing to
          # fake, because the menu's own entry clicks are nuklear's
          # business and are the half only real X11 input can exercise
          # (which is what the live xdotool pass this landed with was
          # for).
          if step.starts_with?("right-click:")
            x_s, y_s = step[12..].split(':')
            open_context_menu_at(x_s.to_i, y_s.to_i)
            next
          end
          # "select:x1:y1:x2:y2" -- a click-and-drag selection in the
          # body pane, which is two calls to the very same
          # `#position_body_cursor` a real press and the frames of hold
          # that follow it make (see `#update_edit_body`: a drag is
          # nothing more than "move with extending: true"). Not a new
          # capability, and not a call into `TextEditor`'s selection
          # internals -- there was simply no way to reach a *selected
          # range* from a script before, which left the one thing the
          # rich-text toolbar acts on unscriptable.
          if step.starts_with?("select:")
            x1_s, y1_s, x2_s, y2_s = step[7..].split(':')
            position_body_cursor(x1_s.to_i, y1_s.to_i, extending: false)
            position_body_cursor(x2_s.to_i, y2_s.to_i, extending: true)
            next
          end
          # "add-cursor:x:y" -- Ctrl+click, through the same
          # `#add_body_cursor` a real Ctrl+click in the body pane goes
          # through (see `#update_edit_body`). Same colon-separated
          # shape as "click:x:y", and for the same reason: the outer
          # script splits on comma.
          if step.starts_with?("add-cursor:")
            x_s, y_s = step[11..].split(':')
            add_body_cursor(x_s.to_i, y_s.to_i)
            next
          end
          # "type:hello" -- one `#type_char` per character, which is
          # literally the body of the real `GetCharPressed` drain loop
          # in `#update_edit_body`. It used to call
          # `TextEditor#insert_char` here directly; that was the same
          # thing only for as long as there could be one cursor, and a
          # scripted "type" that fed a single hardcoded cursor while
          # the real keyboard fed every one of them would be a harness
          # verifying a path no user takes. `#type_char` is the no-op
          # outside EditBody mode now, so this step behaves like a real
          # keypress in Tree/Rename too (nothing listens for chars).
          if step.starts_with?("type:")
            step[5..].each_char { |c| type_char(c) }
            next
          end
          # "wait:5" -- advances the autosave clocks by that many
          # seconds of *synthetic* time, without acting on the result.
          # The next `#update` ticks them again with a real frame's `dt`,
          # finds the save due, and announces it exactly as if the user
          # had stopped typing for five seconds.
          #
          # Synthetic rather than a real sleep because that is precisely
          # what `Autosaver` was built for (see its own comment: explicit
          # elapsed-time ticks, no clock of its own), and because a
          # scenario that slept five seconds per capture would add
          # minutes to every render run. Same family as
          # `"drag-hover:"` above: a primitive whose only purpose is
          # reaching a state the app really passes through but that
          # nothing else can hold still long enough to photograph.
          if step.starts_with?("wait:")
            seconds = step[5..].to_f
            @body_autosaver.tick(seconds)
            @tail_autosaver.tick(seconds)
            next
          end
          unless action = @actions[step]?
            STDERR.puts "burl: unknown script action #{step.inspect}"
            STDERR.puts "  known actions: #{@actions.keys.sort.join(", ")}, or click:x:y / right-click:x:y / add-cursor:x:y / select:x1:y1:x2:y2 / drag:x1:y1:x2:y2 / drag-hover:x1:y1:x2:y2 / type:text / wait:seconds"
            Raylib.close_window
            @db.close
            exit 2
          end
          action.call
        end
      end

      # One frame's worth of input handling plus the layout recompute
      # every other method here depends on. Call once per frame, before
      # `#draw`.
      def update : Nil
        @frame += 1

        # Recomputed every frame, first, so both this frame's input
        # handling (hit-testing a click, wrapping the body editor for
        # Up/Down) and `#draw` use the same numbers -- resizing the OS
        # window or dragging the divider takes effect on the very next
        # frame, not with a one-frame lag against whichever one happened
        # to read a stale value.
        @window_w = Raylib.get_screen_width
        @window_h = Raylib.get_screen_height
        @splitter.update(Raylib.get_mouse_x, Raylib::MouseButton::Left.down?)
        @tree_pane_width = @splitter.position
        @panel_w = @tree_pane_width - 8
        # `content_h`, not `@window_h`: the footer owns the bottom
        # `FOOTER_H` pixels now, and a row count computed against the
        # whole window would draw its last row underneath it -- which the
        # render harness's "no ink outside the declared regions" rule
        # catches, but only after it has already looked wrong.
        @visible_rows = {(content_h - PANEL_Y) // ROW_HEIGHT, 1}.max
        @panel_h = ROW_HEIGHT * @visible_rows
        @body_pane_x = @tree_pane_width + DIVIDER_GAP
        @body_pane_width = {@window_w - @body_pane_x, 1}.max
        # A real font metric at last (HANDOFF.md's last-remaining flat
        # guess): the average glyph width of a representative sample,
        # measured with `#measure_text` against the actual font and font
        # size settings now control, the same "measure the real glyphs"
        # fix `App#visual_column_for_pixel`/`app_draw.cr`'s cursor math
        # already made for click/cursor positioning. Still an average,
        # not a real line-wrap layout pass -- the font is proportional,
        # so no single column count is exactly right for every line --
        # but it now tracks the pane width *and* the font size instead
        # of being blind to either.
        #
        # `Settings#wrap_at` is the one new axis here: a fixed column
        # count short-circuits the measurement entirely (the whole point
        # of asking for 80 columns is that it does *not* follow the
        # window), and "window" -- the default, and everything burl did
        # before this -- keeps the estimate below. Nothing downstream
        # changes either way: `TextEditor#wrapped_lines` has always taken
        # a column count, and this is still the only place that number is
        # decided.
        @body_wrap_columns = if columns = @settings.wrap_columns
                               columns
                             else
                               avg_char_px = measure_text(BODY_WRAP_SAMPLE, @settings.font_size) / BODY_WRAP_SAMPLE.size.to_f
                               {(@body_pane_width / avg_char_px).to_i, 1}.max
                             end

        # The footer's file details, refreshed here with the rest of the
        # per-frame numbers rather than cached and invalidated. Both are
        # cheap enough to simply ask for -- a `stat`, and a `COUNT(*)`
        # through crystal-db's prepared-statement cache -- and a cache
        # would need invalidating from every one of the dozen places that
        # can add or delete a note, which is precisely the "the one call
        # site nobody remembered" shape of bug this codebase keeps
        # finding by hand. If a database ever gets big enough for the
        # count to matter, `Notes#count` is the one place to fix it.
        #
        # A missing file leaves the size nil rather than raising: the
        # path can legitimately stop existing under a running app, and
        # that is exactly the "nothing is on disk" state the footer has a
        # reading for.
        @db_file_size = File.exists?(@db.path) ? File.size(@db.path) : nil
        @note_count = @notes.count

        # Once per frame, before any input is dispatched: whatever the
        # tree has selected is what the body pane shows, and the note
        # being navigated away from is saved on the way out. Every
        # selection-changing action gets that for free by running after
        # this line -- see `#sync_body_to_selection!`.
        sync_body_to_selection!

        case @mode
        when Mode::Rename
          update_rename
        when Mode::EditBody
          update_edit_body
        when Mode::Settings
          update_settings
        when Mode::ContextMenu
          update_context_menu
        when Mode::FileMenu
          update_file_menu
        when Mode::OpenDatabase
          update_open_database
        else
          update_tree
        end

        dt = Raylib.get_frame_time.to_f64
        flush_body! if @body_autosaver.tick(dt)
        # Announce, then write -- see the `saving?` getter for why the
        # write is deliberately not done on the frame that finds it due.
        # The `elsif` matters: while an announced save is outstanding the
        # autosaver is still dirty and still reporting due on every tick,
        # and re-announcing it every frame would push the write out
        # forever.
        if saving?
          if @frame - @save_announced_frame >= SAVE_ANNOUNCE_FRAMES
            @db.save
            @tail_autosaver.saved
            @saving = false
          end
        elsif @tail_autosaver.tick(dt)
          @saving = true
          @save_announced_frame = @frame
        end
      end

      # --- settings: one committing path per value ---------------------
      #
      # Every write to a setting goes through one of these four, from
      # both of the two surfaces that can make one: the named actions in
      # `#build_actions` (keyboard, and every render scenario) and the
      # raygui controls' per-frame read-back in `#draw_settings_panel`.
      # That is the same "no back door" rule the action table itself is
      # about, applied one level down -- a control that wrote
      # `@settings.font_size` itself would be a second place that has to
      # remember to clamp, to persist, and (for the interval) to tell the
      # running autosaver.
      #
      # Persisted immediately, no debounce: a preferences file this small
      # is not worth the machinery the body editor needs, and this is
      # what the font row has always done.
      private def set_font_size!(size : Int32) : Nil
        return if size == @settings.font_size
        @settings.set_font_size!(size)
        @settings.save
      end

      private def set_autosave_interval!(seconds : Int32) : Nil
        return if seconds == @settings.autosave_interval_seconds
        @settings.set_autosave_interval!(seconds)
        # The live timer, not just the file: a setting that only took
        # effect on the next launch would be indistinguishable from one
        # that did nothing, which is precisely what this row is replacing.
        @tail_autosaver.max_interval_seconds = @settings.autosave_interval_seconds.to_f64
        @settings.save
      end

      private def set_save_on_close!(value : Bool) : Nil
        return if value == @settings.save_on_close
        @settings.save_on_close = value
        @settings.save
      end

      private def set_wrap_at_index!(index : Int32) : Nil
        return if index == @settings.wrap_at_index
        @settings.set_wrap_at_index!(index)
        @settings.save
        # Nothing to push anywhere: `#update` reads `wrap_columns` afresh
        # every frame, so the body pane re-wraps on the next one.
      end

      # --- settings panel geometry -------------------------------------
      #
      # Where one form row's control sits. The single source of truth for
      # it, read by the drawing (`#draw_settings_panel`), by the click
      # router (`#update_settings`, which must *not* treat a press on a
      # control as a click-away) and by `#settings_panel_bounds` -- three
      # callers that have to agree or the panel stops responding where it
      # looks like it should.
      #
      # This is also the answer to "why is a raygui control not a
      # `PopupMenu::Entry`". An entry is a label and an action string, hit
      # tested by the menu and dispatched by name after the fact; a raygui
      # control is the opposite shape -- it hit-tests itself, during
      # drawing, against a live pointer to the value, and (for the
      # dropdown) against state it expects the caller to keep between
      # frames. `PopupMenu` is a zero-dependency geometry widget in a
      # shared shard that has never heard of raylib, and teaching it to
      # host controls would be rewriting it for one consumer. So the two
      # coexist instead: this grid for the controls, the menu for what is
      # left of the click-an-entry rows, one origin and one width between
      # them.
      def settings_control_bounds(row : Int32) : Raylib::Rectangle
        # The checkbox is square: raygui draws a check inside whatever
        # box it is given, so a 140px-wide one would be a 140px-wide
        # check rather than a wide checkbox.
        width = row == SETTINGS_ROW_SAVE_ON_CLOSE ? SETTINGS_CONTROL_H : SETTINGS_CONTROL_W
        Raylib::Rectangle.new(
          x: (SETTINGS_PANEL_X + SETTINGS_LABEL_W).to_f32,
          y: (SETTINGS_PANEL_Y + row * SETTINGS_ROW_H + (SETTINGS_ROW_H - SETTINGS_CONTROL_H) // 2).to_f32,
          width: width.to_f32,
          height: SETTINGS_CONTROL_H.to_f32)
      end

      # The form block as a whole -- everything above the popup menu.
      private def settings_form_h : Int32
        SETTINGS_FORM_ROWS * SETTINGS_ROW_H
      end

      private def in_settings_form?(px : Int32, py : Int32) : Bool
        px >= SETTINGS_PANEL_X && px < SETTINGS_PANEL_X + SETTINGS_PANEL_W &&
          py >= SETTINGS_PANEL_Y && py < SETTINGS_PANEL_Y + settings_form_h
      end

      # Every pixel the panel can be responsible for this frame, form
      # block and popup together -- plus, while the wrap dropdown is
      # open, the list it spills below its own row.
      #
      # Used for the render manifest's occlusion bookkeeping
      # (`App#modal_overlay_bounds`), which is why the spill has to be in
      # here: a tree row covered by the open list really is covered, and
      # a rule asserting its own ink would be asserting that a dropdown
      # is see-through. The *drawn* panel box stays at its closed height
      # (see `#draw_settings_panel`) -- an open list overhanging its
      # panel is what a dropdown looks like.
      def settings_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        h = settings_form_h + @settings_menu.menu_bounds.h
        if @wrap_dropdown_open
          row = settings_control_bounds(SETTINGS_ROW_WRAP_AT)
          # raygui's own arithmetic, from `GuiDropdownBox`: the open box
          # is (items + 1) rows tall, counting the closed control itself.
          open_bottom = row.y.to_i +
                        (Settings::WRAP_AT_OPTIONS.size + 1) * (SETTINGS_CONTROL_H + SETTINGS_DROPDOWN_SPACING)
          h = {h, open_bottom - SETTINGS_PANEL_Y}.max
        end
        {SETTINGS_PANEL_X, SETTINGS_PANEL_Y, SETTINGS_PANEL_W, h}
      end

      # What is left of the panel's click-an-entry rows now that every
      # value in it is a real control: the way out.
      #
      # `PopupMenu` stays rather than this becoming a hand-drawn button,
      # because it is still what routes a click -- including the
      # click-away that dismisses the panel -- through `@actions` by
      # name, and swapping that for a fifth bespoke hit test would be
      # inventing a second dispatch path for the one row that already
      # had one.
      private def settings_entries : Array(RaylibWidgets::PopupMenu::Entry)
        [
          RaylibWidgets::PopupMenu::Entry.new("Close", "escape"),
        ]
      end

      private def refresh_settings_menu : Nil
        @settings_menu.open_at(SETTINGS_PANEL_X, SETTINGS_PANEL_Y + settings_form_h, settings_entries)
      end

      # Keyboard and mouse both dispatch through `@actions` here too, same
      # "no back door" rule `build_actions`'s own comment states -- the
      # entries' `action` strings (`"escape"`, ...) are literally the
      # same table keys a keypress looks up, and a typo in a future
      # entry's action string fails loudly here rather than silently
      # doing nothing.
      #
      # The raygui rows above the menu reach the same table by a
      # different road, and it is worth being precise about why: a
      # control cannot dispatch an action *string* -- it produces a
      # *value*, this frame, from a pointer it was handed. So they meet
      # one level down instead, at the `set_*!` committing methods that
      # every one of these actions also calls.
      private def update_settings : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          # Unwinds one layer at a time, the same rule `#update_edit_body`
          # follows for multiple carets: an open dropdown is a thing you
          # can be inside, and dismissing the whole panel because you
          # changed your mind about one row would cost more than the
          # keypress asked for.
          if @wrap_dropdown_open
            @wrap_dropdown_open = false
          else
            @actions["escape"].call
          end
          return
        end
        @actions["font-increase"].call if Raylib::KeyboardKey::Equal.pressed?
        @actions["font-decrease"].call if Raylib::KeyboardKey::Minus.pressed?

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # A press over the form block belongs to the raygui control under
        # it, which does its own hit-testing later this same frame in
        # `#draw`. Without this the press would be resolved *here* first,
        # find no `PopupMenu` entry under it, and be read as a click-away
        # -- dismissing the panel before the control it was aimed at ever
        # got the chance to see it, on the frame it was clicked.
        #
        # An open dropdown swallows the whole frame's press wherever it
        # landed, for the same reason plus one: raygui closes the list on
        # a press outside it, and that press must not also close the
        # panel underneath.
        return if @wrap_dropdown_open || in_settings_form?(mx, my)
        idx = @settings_menu.index_at(mx, my)
        action = idx ? @settings_menu.entries[idx].action : "escape" # click-away dismisses
        unless act = @actions[action]?
          raise "burl: settings entry #{action.inspect} has no matching action"
        end
        act.call
      end

      private def update_rename : Nil
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          # rename_buffer is a fixed-capacity, null-padded C string
          # buffer that GuiTextBox edits in place -- String.new stops at
          # the first NUL.
          title = String.new(@rename_buffer.to_unsafe.as(Pointer(UInt8)))
          @ctl.rename_selected(title) unless title.empty?
          @tail_autosaver.edited
          @mode = Mode::Tree
        elsif Raylib::KeyboardKey::Escape.pressed?
          @mode = Mode::Tree
        end
      end

      private def update_edit_body : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          # Escape unwinds one layer at a time: with several carets it
          # drops back to one and stays in the editor, and only a
          # second press leaves. Collapsing *and* leaving on the same
          # press would make an accidental Ctrl+D cost the caret
          # position as well as the extra cursors.
          if @body_editor.cursors.size > 1
            @body_editor.collapse_to_primary
            return
          end
          flush_body!
          @mode = Mode::Tree
          return
        end

        # Click-away: pressing anywhere outside the body pane gives the
        # caret back to the tree and saves *now*, rather than leaving the
        # note's text undurable until the 1.5s debounce happens to fire
        # (that stays as the while-you-type backstop, not as the thing
        # that makes leaving safe). The click is then routed exactly as
        # if it had arrived in `Tree` mode -- a click that only dismissed
        # the caret and swallowed itself would make selecting another row
        # take two clicks, which is precisely the "hidden mode" feel this
        # is removing. Restricted to the tree pane's own x range for the
        # routing half, matching `#handle_tree_mouse`'s `in_tree_pane`:
        # the divider and its gap belong to `Splitter`, and a press there
        # is a divider drag, not a row selection.
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # The rich-text toolbar, checked before anything else the mouse
        # can mean in here. It sits inside the body pane's x range but
        # above its text, so `in_body_pane?` says yes to it -- without
        # this the press would fall through to the caret-positioning
        # path below and put the cursor somewhere the user was not
        # pointing. Dispatched through `@actions` by name, the same way
        # the settings panel and the File menu route their entries.
        if Raylib::MouseButton::Left.pressed? && (button = rich_toolbar_button_at(mx, my))
          unless act = @actions[button.action]?
            raise "burl: toolbar button #{button.action.inspect} has no matching action"
          end
          act.call
          return
        end
        if Raylib::MouseButton::Left.pressed? && !in_body_pane?(mx, my)
          flush_body!
          @mode = Mode::Tree
          handle_click(mx, my) if mx < @tree_pane_width
          return
        end

        text_before = @body_editor.text
        extending = @shift_down.call
        @body_editor.move_left(extending) if Raylib::KeyboardKey::Left.pressed?
        @body_editor.move_right(extending) if Raylib::KeyboardKey::Right.pressed?
        @body_editor.move_up(@body_wrap_columns, extending) if Raylib::KeyboardKey::Up.pressed?
        @body_editor.move_down(@body_wrap_columns, extending) if Raylib::KeyboardKey::Down.pressed?
        @body_editor.move_home(extending) if Raylib::KeyboardKey::Home.pressed?
        @body_editor.move_end(extending) if Raylib::KeyboardKey::End.pressed?
        @body_editor.insert_newline if Raylib::KeyboardKey::Enter.pressed?
        @body_editor.delete_backward if Raylib::KeyboardKey::Backspace.pressed?
        @body_editor.delete_forward if Raylib::KeyboardKey::Delete.pressed?

        # Click (or click-and-drag) to position the cursor. A press sets
        # the cursor; continuing to hold and move extends the selection
        # to the new point the same way Shift-arrow does, since both are
        # "move with extending: true" as far as `TextEditor` is concerned
        # -- a drag has no selection logic of its own beyond that.
        clicking = Raylib::MouseButton::Left.pressed?
        dragging = Raylib::MouseButton::Left.down? && !clicking
        if (clicking || dragging) && in_body_pane?(mx, my)
          # Ctrl+click adds a caret instead of moving the one there --
          # the gesture every multi-cursor editor uses, and the one
          # `"add-cursor:x:y"` scripts through `#add_body_cursor`.
          #
          # The Ctrl branch has to swallow the *hold* as well as the
          # press, not just the press: a real click keeps the button
          # down for several frames, every one of which would otherwise
          # fall through to the drag path below and `move_to` -- which
          # collapses every cursor onto one, deleting the caret the
          # press had just added, in the same gesture. Found by
          # Ctrl+clicking the running app and seeing one caret where
          # two were asked for; the scripted `"add-cursor:"` step
          # cannot see it, because a script step is a single frame and
          # this bug needs the second one.
          if @ctrl_down.call
            add_body_cursor(mx, my) if clicking
          else
            position_body_cursor(mx, my, extending: dragging)
          end
        end
        # Mouse wheel scrolls the body pane directly -- independent of
        # where the cursor is, the same "wheel moves the view, arrows
        # move the cursor" split every text editor makes.
        wheel = Raylib.get_mouse_wheel_move
        @body_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && mx >= @body_pane_x

        if @ctrl_down.call
          if Raylib::KeyboardKey::Z.pressed?
            @shift_down.call ? @body_editor.redo : @body_editor.undo
          elsif Raylib::KeyboardKey::Y.pressed?
            @body_editor.redo
          elsif Raylib::KeyboardKey::C.pressed?
            @body_editor.copy
          elsif Raylib::KeyboardKey::X.pressed?
            @body_editor.cut
          elsif Raylib::KeyboardKey::V.pressed?
            @body_editor.paste
          elsif Raylib::KeyboardKey::D.pressed?
            # Sublime's Ctrl+D: select the word under the caret, then
            # add a caret at each further occurrence, one per press.
            @body_editor.select_next_occurrence
          end
        else
          # raylib queues typed characters separately from key-press
          # events specifically so a caller can drain more than one per
          # frame; GetCharPressed returns 0 once the queue is empty.
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
        end

        # A single before/after text compare per frame -- cheap at
        # single-note-body scale (the same "not worth optimising
        # further" call this codebase already makes elsewhere) -- is
        # simpler and just as correct as threading an `edited` call
        # through every one of the dozen call sites above, including
        # undo/redo, which change the text without going through any
        # single "this is an edit" chokepoint.
        text_after = @body_editor.text
        if text_after != text_before
          # The same before/after compare, used a second time: the
          # rich-text spans are offsets into this buffer, so every edit
          # that moved a character has to move them too, and this is the
          # one place in the app that knows an edit happened at all.
          # Hanging the span update off the identical comparison the
          # autosaver already needed is what keeps "the text changed"
          # and "the spans were re-mapped" from being two conditions
          # that can drift apart -- including for undo/redo, which
          # change the text without passing through any single "this is
          # an edit" call above.
          sync_rich_spans!(text_before, text_after)
          @body_autosaver.edited
        end
      end

      # Puts the body editor's cursor under the pixel (`mx`, `my`), or
      # leaves it alone if that pixel is past the last wrapped line.
      #
      # Extracted from `#update_edit_body` because entering the editor by
      # clicking into it (`#handle_click`, from `Tree` mode) has to place
      # the cursor with the *same* arithmetic a click already inside the
      # editor uses -- two copies of this would be two chances for the
      # caret to disagree with the glyphs, which is exactly the bug this
      # session's predecessor spent its time on.
      #
      # The pixel -> character column step uses `#measure_text`
      # against the actual visual line's text (`visual_column_for_pixel`
      # below), not a flat px-per-char division -- the UI font
      # is proportional (an 'i' and a 'w' are not the same width), so a
      # flat divisor drifts out of alignment with the real glyphs by more
      # than a full character within a short line. Found by actually
      # clicking/typing and looking at the cursor, not by reading the
      # math: a screenshot after scripting `"type:hello world"` showed
      # the cursor rendered two characters into the *next* word, not at
      # the end of what was just typed.
      private def position_body_cursor(mx : Int32, my : Int32, extending : Bool) : Nil
        return unless pos = body_position_at(mx, my)
        @body_editor.move_to(pos, extending: extending)
      end

      # The pixel -> logical position half of the above, split out so
      # `#add_body_cursor` (Ctrl+click) computes exactly the same
      # position an ordinary click does. Two copies of this arithmetic
      # is the shape of the cursor-misalignment bug this codebase
      # already had to find by hand once, and a second caret landing a
      # character off from where a first one would is the same bug
      # wearing a hat.
      private def body_position_at(mx : Int32, my : Int32) : RaylibWidgets::TextEditor::Pos?
        wrapped = @body_editor.wrapped_lines(@body_wrap_columns)
        # `body_text_top`, not `TEXT_TOP`: a richtext note's body starts
        # one row lower, to leave the toolbar its strip
        # (`#rich_toolbar_reserved?`), and `app_draw.cr` draws from this
        # same method -- one origin for where a line is drawn and where
        # a click is resolved, the same rule the horizontal
        # `measure_text` half already follows.
        visual_row = @body_scroll.offset + (my - body_text_top) // ROW_HEIGHT
        # Crystal's negative array indexing counts from the end, so a
        # click above the first body line would otherwise resolve to the
        # *last* wrapped line rather than to nothing.
        return nil if visual_row < 0
        return nil unless wl = wrapped[visual_row]?
        visual_col = visual_column_for_pixel(wl.text, mx - @body_pane_x)
        @body_editor.position_at(@body_wrap_columns, visual_row, visual_col)
      end

      # The character column in `text` whose glyph boundary is closest
      # to `target_px` pixels from the line's start, measured with
      # `#measure_text` against the real font/size rather than a
      # flat per-character divisor -- see the comment where this is
      # called for why that matters. A linear scan, not a binary search:
      # body lines are editor-buffer lines, not megabyte strings (the
      # same single-user-desktop scale `TreeView`/`Scrollbar` already
      # assume elsewhere), so this is microseconds, not a hot path worth
      # more machinery.
      private def visual_column_for_pixel(text : String, target_px : Int32) : Int32
        return 0 if target_px <= 0
        0.upto(text.size) do |i|
          return i if measure_text(text[0, i], @settings.font_size) >= target_px
        end
        text.size
      end

      private def update_tree : Nil
        # Every tree-mode binding dispatches through `@actions` — see
        # the note on `build_actions`. Anything reachable only by a
        # direct call here is unreachable from a render scenario, and so
        # goes unverified.
        @actions["up"].call if Raylib::KeyboardKey::Up.pressed?
        @actions["down"].call if Raylib::KeyboardKey::Down.pressed?
        @actions["left"].call if Raylib::KeyboardKey::Left.pressed?
        @actions["right"].call if Raylib::KeyboardKey::Right.pressed?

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
        if Raylib::MouseButton::Left.pressed? && in_body_pane?(mx, my)
          handle_click(mx, my)
          return
        end

        # Escape, in `Tree` mode, means exactly one thing: abandon the
        # drag in progress (the `esc cancels` the footer's status line
        # promises). Gated on there *being* a drag so that Escape with
        # nothing happening stays the no-op it has always been here --
        # dispatching the action unconditionally would still be harmless
        # today, but it would quietly make Tree mode a consumer of every
        # side effect a future `"escape"` entry grows.
        if Raylib::KeyboardKey::Escape.pressed? && @drag_item_id
          @actions["escape"].call
          return
        end

        # Click-to-select/expand, drag-to-reparent, and wheel scrolling --
        # see `#handle_tree_mouse`.
        handle_tree_mouse

        # Wheel over the body pane scrolls it in `Tree` mode too: it is a
        # real, readable view now, not a pane that only exists while it
        # has the caret.
        wheel = Raylib.get_mouse_wheel_move
        @body_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && @body_note_id && mx >= @body_pane_x

        if @ctrl_down.call
          if Raylib::KeyboardKey::Z.pressed?
            @shift_down.call ? @actions["redo"].call : @actions["undo"].call
          elsif Raylib::KeyboardKey::Y.pressed?
            @actions["redo"].call
          elsif Raylib::KeyboardKey::E.pressed?
            @actions["edit-body"].call
          elsif Raylib::KeyboardKey::Comma.pressed?
            @actions["settings"].call
          end
        else
          if Raylib::KeyboardKey::Enter.pressed?
            @actions["create-sibling"].call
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
