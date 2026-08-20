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
require "./edit_controller"
require "./body_blocks"
require "./autosaver"
require "./settings"
require "./spell"
require "./footer"
require "./find"
require "./link_picker"
require "./fonts"
require "./file_browser"
require "./rich_text"
require "./shader_cache"
require "./shader_inventory"
require "./shader_trust"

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
    # is find-as-you-type;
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
        Settings
        ContextMenu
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
        # Find-as-you-type (Ctrl-K, mockup rev 2 frame 4). The one mode
        # here that is *not* a modal overlay over the tree: it takes the
        # outline column's contents rather than floating above them, and
        # is a third place the keyboard can genuinely be -- which is why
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
      PANEL_X  = 4
      PANEL_Y  = 8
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
      # The rename field's own fill: pure white against the page's
      # off-white, the ordinary desktop convention for "this is a box you
      # type into". Deliberately *not* `BACKGROUND` -- the field is drawn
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

      getter mode : Mode
      getter tree : RaylibWidgets::TreeView(Note)
      getter body_editor : RaylibWidgets::TextEditor
      getter rename_text : String
      getter rename_select_all : Bool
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
      # The CONTEXT column (`app_context_pane.cr`): a fixed width off the
      # right edge, which the body pane above now stops short of. Ivars
      # rather than the methods the footer's geometry uses -- see the
      # geometry note in that file for the difference.
      getter context_pane_x : Int32
      getter context_pane_width : Int32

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
        # And the pen-position memos behind `#pen_advance`, one per face
        # for the same reason the measure caches are one per face. They
        # are separate from those two on purpose: a measured width and a
        # drawn pen position are different numbers (see
        # `Fonts.pen_advance`), and merging the two memos would force one
        # of them to be rounded on read.
        @pen_cache = Fonts::PenCache.new
        @bold_pen_cache = Fonts::PenCache.new
        # Key repeat's whole state (ticket #32). Nothing repeats until a
        # key is actually pressed, so the initial instant is never read.
        @repeat_key = nil
        @repeat_next_at = 0.0
        @repeat_fires = false
        # The rename field's whole state: the text being edited, and
        # whether it is still entirely selected (see `#draw_rename_field`
        # and `#rename_type_char`). A `String`, not the C `Bytes` buffer
        # this used to be -- nothing writes into it from outside any more
        # now that the field is drawn by hand rather than by raygui.
        @rename_text = ""
        @rename_select_all = false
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
        @find_query = ""
        @find_scope = Find::Scope::All
        @find_results = Find::EMPTY
        @find_selected = 0
        @find_scroll = RaylibWidgets::Scrollbar.new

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
        # The spellchecker (ADR-0022), opened only if the setting says
        # so -- a session with it off never loads a dictionary, which is
        # what makes "off" mean the work does not happen. `.open` answers
        # nil when no dictionary was baked in (a `crystal build` outside
        # nix) or the files are gone, and every reader below treats nil
        # as "no spellcheck" rather than as an error: a notebook that
        # refuses to start because a word list moved would be a poor
        # trade for a squiggle.
        @speller = @settings.spellcheck ? Spell::Checker.open : nil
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
        @context_pane_x = context_pane_left
        @context_pane_width = @window_w - @context_pane_x
        # Given a real value here, not left at the getter's 0 until the
        # first `#update`, because `#in_body_pane?` now has an upper
        # bound and `#run_script` hit-tests against it *before* any
        # frame has run: a zero-width body pane made every scripted
        # click into the editor land in the tree instead. Found by the
        # render harness, which failed `body-click-to-edit` and
        # `body-two-carets-typed` the moment the bound went in -- the
        # pane's pre-first-frame width had simply never been able to
        # matter before.
        @body_pane_width = {@context_pane_x - DIVIDER_GAP - @body_pane_x, 1}.max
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
        # ADR-0015/ticket #30: the last `PRAGMA data_version` seen, and
        # the frame an external change was last adopted on (for the
        # footer's transient notice). Baselined by `#reset_to!`, since a
        # different database has an unrelated counter.
        @db_data_version = 0_i64
        @external_change_frame = -EXTERNAL_CHANGE_FRAMES
        @saving = false
        @save_announced_frame = 0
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
        # Rebuilt, not reused: `Attachments` holds the `DB::Database` it
        # was constructed with, so an instance carried across a database
        # swap would keep querying the file that was just closed -- the
        # same reason `Notes` is handed in freshly by every caller here.
        @attachment_store = Attachments.new(db.db)
        @tree = RaylibWidgets::TreeView(Note).new(notes.all)
        @ctl = EditController.new(notes, @tree)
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
        @body_note_id = nil
        @body_format = nil
        @rich_spans = [] of RichText::Span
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
        @find_query = ""
        @find_results = Find::EMPTY
        @find_selected = 0
        @find_scroll = RaylibWidgets::Scrollbar.new
        @body_autosaver.saved
        @tail_autosaver.saved
        @drawn_rows.clear
        @body_lines = 0
        # The `open` ramps are keyed by note id, and an id in the file
        # being closed names something else (or nothing) in the one being
        # opened -- the same stale-index rule the two scrollbars and the
        # find results above follow. See `app_icon_paint.cr`.
        clear_icon_state!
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
          if @db.needs_compaction?
            @db.compact!
          elsif dirty_needs_save?
            @db.save
          end
        end
        @db.close
      end

      def dirty_needs_save? : Bool
        @tail_autosaver.dirty? && db_on_disk?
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
      private def save_or_compact! : Nil
        @db.needs_compaction? ? @db.compact! : @db.save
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

      def flush_body! : Nil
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
        BodyBlocks.flush!(@notes, id, @body_editor)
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
        @notes.set_rich_spans(id, RichText.serialize(@rich_spans)) if @body_format == "richtext" || !@rich_spans.empty?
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
      private def detect_external_change! : Nil
        version = @db.data_version
        return if version == @db_data_version
        @db_data_version = version
        # The write may have been to `shaders` rather than to `notes`,
        # and `#reload_from_disk!` below compares notes -- so it would
        # answer "nothing differed" for a shader that had just been
        # added, edited or deleted, and the session would go on running
        # (or go on ignoring) the set it had at open. That is ticket
        # #129, and it is a trust gap rather than a stale picture: a
        # shader is executable content, the digest is what the user's
        # yes was recorded against, and new GLSL has to expire that yes
        # and ask again.
        #
        # First, so that one frame sees one file: `#reload_from_disk!`
        # can re-snapshot the tree, and a row drawn from the new notes
        # against the old shader set would be a row whose icon and whose
        # title came from two different moments.
        shaders_moved = refresh_shader_trust_if_changed!
        notes_moved = reload_from_disk!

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
      private def reload_from_disk! : Bool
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
        return false if fresh.sort_by(&.id) == @tree.items.sort_by(&.id)

        # The human's in-progress typing outranks the other writer, and
        # goes in first so the reload below reads a database that already
        # contains it. Guarded on the autosaver rather than the mode, the
        # same predicate every other destructive path here uses: a flush
        # that is not needed still rewrites `body`, re-derives its links
        # and touches `updated_at`.
        flush_body! if @body_autosaver.dirty?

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

        # The body pane is reloaded only when the caret is not in it.
        #
        # In `EditBody` the buffer is the newer of the two by definition
        # and was just flushed, so the database has the user's text;
        # rebuilding the `TextEditor` under them would throw away their
        # caret and scroll position mid-keystroke. Everywhere else the
        # pane is a read-only view -- and "a read-only view cannot have
        # diverged from the database", the invariant
        # `#sync_body_to_selection!` documents, is exactly what stops
        # being true when a second writer exists. This is where it gets
        # put back.
        # `editing_body?`, so an open spell menu is as protected from an
        # external reload as the editor under it is: the buffer behind
        # the menu is unsaved editing state, and #115's menu holds
        # columns into it.
        reload_body_from_tree! unless editing_body?

        # Find results carry titles and ids copied out of the database
        # when the query was last run, so an open find panel would go on
        # offering rows that have been renamed or deleted.
        refresh_find_results! if @mode == Mode::Find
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
        @body_editor = BodyBlocks.editor_for(@notes, @body_note_id, row.try(&.item.body) || "")
        # Text and the offsets describing it, always out of the same row
        # of the same snapshot -- `#flush_body!` writes them together for
        # the same reason.
        @body_format = row.try(&.item.format)
        @rich_spans = RichText.parse(row.try(&.item.rich_spans) || "")
        refresh_dangling_links!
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
      # `bold` picks the second atlas (ticket #64). It is a parameter on
      # this pair rather than a field somewhere because that is the whole
      # point of the pair: the drawn glyphs and the measured width have
      # to come from an identical `(font, size, spacing)` triple, and a
      # *mode* somebody could forget to set back would be a fourth way
      # for those to drift apart. Passing the face as an argument makes
      # every call site state which one it means.
      private def draw_text(text : String, x : Int32, y : Int32, size : Int32, color : Raylib::Color,
                            bold : Bool = false) : Nil
        Raylib.draw_text_ex(bold ? @bold_font : @font, text,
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
      # genuinely is integral, and `bold` is here for the same reason it
      # is on the pair: whoever draws bold text must pen-walk it with the
      # bold face too, and a parameter is what makes each call site say
      # which it meant.
      private def draw_text_at(text : String, x : Float32, y : Int32, size : Int32, color : Raylib::Color,
                               bold : Bool = false) : Nil
        Raylib.draw_text_ex(bold ? @bold_font : @font, text,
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
      private def pen_advance(text : String, size : Int32, bold : Bool = false) : Float32
        if bold
          @bold_pen_cache.advance(@bold_font, text, size)
        else
          @pen_cache.advance(@font, text, size)
        end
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
      private def measure_text(text : String, size : Int32, bold : Bool = false) : Int32
        if bold
          @bold_measure_cache.measure(@bold_font, text, size)
        else
          @measure_cache.measure(@font, text, size)
        end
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
        actions = {
          "up"    => ->{ @tree.move_selection(-1); nil },
          "down"  => ->{ @tree.move_selection(1); nil },
          "left"  => ->{ @tree.move_left; nil },
          "right" => ->{ @tree.move_right; nil },

          # D3 tree editing. The `tail_autosaver.edited` calls live here
          # rather than at the binding sites, so a scripted run and a
          # real keypress leave exactly the same state behind, autosave
          # timers included.
          # `#announce_new_links!` (app_context_pane.cr) is ticket #42's
          # half: creating a note is what makes every `[[that title]]`
          # elsewhere resolve, and the footer says how many. Here rather
          # than inside `EditController` for the same reason the
          # autosaver tick is -- one path, scripted and real alike.
          # A new note opens in its own title field (ticket #24). Both
          # create actions end in `#begin_rename!` rather than leaving a
          # row called "New note" selected for the user to then go and
          # rename -- which was the complaint, and it is a real one: the
          # default title is never what anybody wanted, so the only
          # thing a create was ever a prelude to was a rename.
          #
          # `#begin_rename!` and not `@actions["rename"].call`: the
          # table is the dispatch for *input*, and one entry reaching
          # into it for another by string would make the table its own
          # caller. The shared method is the thing both of them mean.
          #
          # Safe when nothing was created. `create_child_of_selected`
          # returns nil exactly when there is no selected row, and
          # `#begin_rename!` asks for that same row and does nothing
          # without it, so the empty-tree case stays a no-op instead of
          # opening a field over a note that does not exist.
          "create-sibling" => ->{ announce_new_links!(@ctl.create_sibling_after_selected); @tail_autosaver.edited; begin_rename! },
          # myBase's `[Outline - New child item]`. No keyboard binding
          # yet -- the right-click menu
          # (`burl_ui/app_context_menu.cr`) is its first and only
          # trigger, which is precisely why it belongs in this table
          # anyway: a menu entry that called `EditController` directly
          # would be exactly the second path `build_actions` exists to
          # prevent, and would be unscriptable besides.
          # myBase's `[Outline - New child item]`, bound to Shift+Enter
          # since this item (mockup rev 2, frame 7). It was in this table
          # with no key at all before that, reachable only from the
          # right-click menu -- which is exactly why it was one line away
          # from having one.
          "create-child"   => ->{ announce_new_links!(@ctl.create_child_of_selected); @tail_autosaver.edited; begin_rename! },
          # Alt+Up / Alt+Down: reorder within the sibling list, leaving
          # the parent alone. Two entries rather than one taking a
          # direction, like `font-increase`/`font-decrease` above and for
          # the same reason -- every entry in this table is
          # zero-argument, so "up" and "down" are two verbs here even
          # though they are one method with a sign underneath.
          "reorder-up"     => ->{ @ctl.reorder_selected(-1); @tail_autosaver.edited },
          "reorder-down"   => ->{ @ctl.reorder_selected(1); @tail_autosaver.edited },
          "delete"         => ->{ @ctl.delete_selected; @tail_autosaver.edited },
          "indent"         => ->{ @ctl.indent_selected; @tail_autosaver.edited },
          "outdent"        => ->{ @ctl.outdent_selected; @tail_autosaver.edited },
          "undo"           => ->{ @ctl.undo; @tail_autosaver.edited },
          "redo"           => ->{ @ctl.redo; @tail_autosaver.edited },

          "rename" => ->{ begin_rename!; nil },

          # Ctrl+V, wherever the caret happens to be (ticket #16). One
          # entry rather than one per field, and a router rather than a
          # guard, for exactly the reason `#type_char` is one:
          # "paste" is a single gesture whose only variable is which
          # surface currently owns the caret, and a second table entry
          # per field would be a second place that has to remember what
          # mode it is in. `#paste_from_clipboard!` is that router.
          #
          # Zero-argument like everything else here, which it can be
          # because the text is not a parameter -- it comes from the
          # clipboard, which is process-wide state
          # (`RaylibWidgets::Clipboard`). That is what lets a render
          # scenario reach the real paste path at all: the `clipboard:`
          # script step plays the part of the *other* application, and
          # this action is then the same one a Ctrl+V dispatches.
          "paste" => ->{ paste_from_clipboard! },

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
          # D7 (ticket #1). Both in the table rather than called from
          # their key handlers for the reason the table exists: a render
          # scenario naming `"follow-link"` drives the same code a
          # Ctrl+Enter does, and neither is a path the other cannot
          # take.
          "follow-link" => ->{ follow_link_at_caret! },
          "nav-back"    => ->{ navigate_back! },

          # The shader-trust boundary's three verbs (ADR-0023 §5, ticket
          # #124). In the table rather than called from the strip's two
          # buttons directly, for the reason everything else here is: a
          # security decision reachable only through a mouse press is a
          # security decision no spec and no render scenario can drive,
          # and this is the last surface in the app that should be
          # exercised by a path no user takes.
          #
          # `"untrust-shaders"` had no button and no key when #124 landed
          # — it was here because a trust boundary whose only door opens
          # one way is not a boundary, and the entry cost a line. Ticket
          # #128 gave it, and `"reoffer-shaders"` beside it, the settings
          # panel's shader row (`app_settings.cr`); which is also why
          # `"trust-shaders"` still has exactly one surface, the strip.
          # See `app_shader_offer.cr`.
          "trust-shaders"        => ->{ trust_shaders! },
          "dismiss-shader-offer" => ->{ dismiss_shader_offer! },
          "reoffer-shaders"      => ->{ reoffer_shaders! },
          "untrust-shaders"      => ->{ revoke_shaders! },

          "escape" => ->{
            # `SpellMenu` alongside `EditBody`: this action is the global
            # "back to the tree", and leaving the editor is leaving the
            # editor whether or not a suggestion menu happens to be open
            # over it. The menu's *own* Escape is `#update_spell_menu`'s
            # and returns to the body instead (#115).
            flush_body! if @mode == Mode::EditBody || @mode == Mode::SpellMenu
            close_spell_menu if @mode == Mode::SpellMenu
            if @mode == Mode::Settings
              @settings_menu.close
              # Leaving the panel with the dropdown still flagged open
              # would reopen it that way next time -- the flag is the
              # control's whole memory (see `@wrap_dropdown_open`), and
              # nothing else clears it.
              @wrap_dropdown_open = false
            end
            close_file_browser! if @mode == Mode::FileBrowser
            # `Mode::Find` needs no cleanup branch of its own, and that
            # is a property of the mode rather than an omission: the
            # query is cleared on the way *in* (see `#open_find!` for
            # why), the results are recomputed from it, and the note the
            # last keystroke landed on is a real tree selection that the
            # tree should keep. Leaving with the found note selected is
            # the whole point of having found it.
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
            # ...and abandons an armed attachment removal, for the same
            # "exactly one way back from every state" reason: the
            # CONTEXT column's red `remove outline.md?` row is a state
            # the app can sit in, and Escape is what every other such
            # state leaves by. Unconditional rather than gated on there
            # being one, unlike `cancel_drag`'s caller in `#update_tree`
            # -- this is a two-field reset with no side effects, and
            # `Mode::Tree`'s Escape is already gated on the drag anyway.
            disarm_attachment!
            # ...and waves away the shader-trust offer (ticket #124),
            # which is the third state the app can *sit* in that no key
            # otherwise left. Same "exactly one way back from every
            # state" rule, and the reason it is not left to the strip's
            # own "Not now" button: an offer reachable only by mouse is
            # an offer somebody navigating by keyboard cannot get out
            # from under, and it is sitting on top of nothing they can
            # do about it.
            #
            # Unconditional, like `disarm_attachment!` above: it sets one
            # boolean, it can never grant anything, and Escape from a
            # mode that has its own cleanup is still Escape. The offer
            # comes back on the next open of the file — nothing here is
            # persisted (see `#dismiss_shader_offer!`).
            dismiss_shader_offer!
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
          "spellcheck-toggle"    => ->{ set_spellcheck!(!@settings.spellcheck) },
          # #115's menu entries. `MAX_SPELL_SUGGESTIONS` of them,
          # registered unconditionally, exactly as the recent-files list
          # registers `MAX_RECENT_PATHS` `open-recent:n` entries: the
          # *contents* vary per open, the length does not, and an action
          # table that grew and shrank would be a table nothing could
          # dispatch against by name.
          "spell-learn"          => ->{ learn_spell_word! },
          # Ctrl+A / Cmd+A in the body editor (ticket #99). Registered
          # unconditionally like every other entry; it is the *binding*
          # that is mode-gated, in `#update_edit_body`, exactly as the
          # clipboard verbs are.
          "select-all"           => ->{ @body_editor.select_all },
          "wrap-at-next"         => ->{ set_wrap_at_index!(@settings.wrap_at_index + 1) },
          # D5's attachment threshold, in the same stepping-verb shape as
          # the autosave interval above. Here for the same reason all of
          # these are: a render scenario cannot manufacture the click that
          # drives the spinner, so this is how the value path gets
          # photographed at all.
          "attachment-threshold-increase" => ->{
            set_attachment_link_threshold_mb!(@settings.attachment_link_threshold_mb + 1)
          },
          "attachment-threshold-decrease" => ->{
            set_attachment_link_threshold_mb!(@settings.attachment_link_threshold_mb - 1)
          },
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

          # Find-as-you-type (this item) -- see `app_find.cr` for the
          # panel itself. Ctrl-K opens it; every other entry below is
          # something the panel's own keys and clicks dispatch by name,
          # which is what makes a render scenario able to reach a typed
          # query, a different scope chip and a moved selection without
          # an interactive user.
          #
          # Deliberately *not* here: a `"find-type"` step. Typing goes
          # through `#type_char` (app_body.cr) like every other typed
          # character in the app, so `BURL_UI_SCRIPT`'s existing
          # `"type:"` already reaches the query field -- adding a second
          # typing primitive would be exactly the parallel path this
          # table exists to prevent.
          "find" => ->{ open_find! },
          # Stepping verbs rather than setters, like `wrap-at-next`
          # above and for the identical reason: every entry in this
          # table is zero-argument, and a `"find-scope"` that took a
          # value would need a second dispatch mechanism for one caller.
          "find-scope-next" => ->{ set_find_scope!(Find.next_scope(@find_scope)) },
          "find-up"         => ->{ move_find_selection(-1) },
          "find-down"       => ->{ move_find_selection(1) },
          "find-backspace"  => ->{ find_backspace! },
          # Enter: accept the highlighted result and go back to the tree.
          # The note is already selected and already shown -- moving the
          # highlight did that (see `#sync_find_selection!`) -- so all
          # this does is hand the keyboard back, which is why it is a
          # no-op on an empty list rather than an exit.
          "find-open" => ->{
            @mode = Mode::Tree unless @find_results.empty?
            nil
          },

          # The wikilink dropdown (ticket #41) -- see `app_link_picker.cr`
          # for the surface itself, and for why it is a sub-state of
          # `Mode::EditBody` rather than a mode.
          #
          # Deliberately *not* here: an entry that opens it. Nothing
          # opens this list; it appears because the caret is inside an
          # unclosed `[[`, which is a fact about the text and is decided
          # once, in `#sync_link_picker!`. A `"link-picker"` action would
          # be a second way into a state that has no trigger -- and a
          # scenario would then be able to photograph a dropdown with no
          # `[[` above it, which is a frame the app cannot produce.
          # `"type:see [[note"` is how a script gets here, through the
          # same `#type_char` a keyboard uses.
          "link-picker-up"      => ->{ move_link_picker_selection(-1) },
          "link-picker-down"    => ->{ move_link_picker_selection(1) },
          # Enter, and a click on a row. One entry for both, so the
          # create-on-miss path cannot be reached one way and not the
          # other.
          "link-picker-accept"  => ->{ accept_link_picker! },
          # Escape. Its own entry rather than a branch inside `"escape"`:
          # that action flushes the body and hands the keyboard back to
          # the tree, and dismissing a suggestion list should do neither
          # -- the caret stays exactly where it is, mid-sentence, with the
          # `[[` still typed.
          "link-picker-dismiss" => ->{ dismiss_link_picker! },

          # File menu (this session) -- see `app_file_menu.cr` for the
          # panel itself, and for why F10 opens it. Every entry in the
          # dropdown dispatches through this same table by name, exactly
          # as the settings panel's entries do, so "click File > Quit"
          # and the scripted `"quit"` step are the same code path rather
          # than two that have to be kept agreeing.
          "file-menu" => ->{ open_menu_with(file_menu_entries) },
          # "Open recent >" -- replaces the dropdown's contents with the
          # remembered databases (ticket #11). See `open_recent_menu!`
          # (`app_file_menu.cr`) for why that is the same panel rather
          # than a second one.
          "open-recent" => ->{ open_recent_menu! },
          # The five entries that lead to the file browser. Each closes
          # the dropdown and opens the one panel with a different purpose
          # (`app_file_menu.cr`'s `BrowsePurpose`); nothing else about
          # them differs, which is the point of there being one panel.
          "open-database" => ->{
            @file_menu.close
            open_file_browser!(BrowsePurpose::OpenDatabase)
            nil
          },
          # Starts over against a brand-new database that has never been
          # written to disk -- the same `Database.in_memory` `ui.cr`
          # opens with when burl is launched with no `.burl` argument,
          # reached from inside a running app instead of at startup. The
          # empty-state screen (`app_empty_state.cr`) is what that leaves
          # on screen.
          #
          # It exists here, and not only in `ui.cr`, for two reasons.
          # The first is that a first launch is otherwise the *only* way
          # to see this screen: someone who opened a real `.burl` could
          # never get back to "no database yet" without quitting.
          # The second is the rule `build_actions`' own comment states --
          # a state no named action can reach is a state no render
          # scenario can photograph, and `ui/spec/render/harness.sh`
          # hands every scenario a `.burl` path by construction, so the
          # startup path alone is unphotographable.
          #
          # Named `new-empty-database`, not `new-database`: Item A2 of
          # this batch adds a File > "New database..." entry that asks
          # for a path first, and these are two different verbs -- that
          # one should be built *on* this one (pick a path, then write
          # this database to it), not instead of it.
          "new-empty-database" => ->{
            @file_menu.close
            flush_body! if @mode == Mode::EditBody
            # Same ordering `#open_database!` documents: the replacement
            # is constructed before anything about the current database
            # is touched, so a failure leaves the user looking at the
            # file they had.
            fresh = Burl::Database.in_memory(App.untitled_path)
            @db.save if dirty_needs_save?
            @db.close
            reset_to!(Notes.new(fresh.db), fresh)
            nil
          },
          # "New database...": the menu's own way to reach the same
          # destination as `"new-empty-database"` above, but via a real
          # path the user picks instead of an in-memory placeholder --
          # see `BrowsePurpose::NewDatabase` (`app_file_menu.cr`) for
          # why these are two verbs, not one.
          "new-database" => ->{
            @file_menu.close
            open_file_browser!(BrowsePurpose::NewDatabase)
            nil
          },
          # "Save as...": give this session a file and keep working in
          # it. Distinct from `"save-copy"` directly below, which
          # snapshots and leaves the session where it was --
          # `BrowsePurpose::SaveAs` says why both exist.
          "save-as" => ->{
            @file_menu.close
            open_file_browser!(BrowsePurpose::SaveAs)
            nil
          },
          "save-copy" => ->{
            @file_menu.close
            open_file_browser!(BrowsePurpose::SaveCopy)
            nil
          },
          "export-sql" => ->{
            @file_menu.close
            open_file_browser!(BrowsePurpose::ExportSql)
            nil
          },
          "export-markdown" => ->{
            @file_menu.close
            open_file_browser!(BrowsePurpose::ExportMarkdown)
            nil
          },
          # D8 (ticket #6): the same browser again, writing a directory
          # of linked HTML pages instead of one of markdown files.
          "export-html" => ->{
            @file_menu.close
            open_file_browser!(BrowsePurpose::ExportHtml)
            nil
          },
          # D5's `+ add file` row in the CONTEXT column
          # (`app_attachments.cr`), which is the mockup's own affordance
          # for this and the only one it draws. A sixth
          # `BrowsePurpose`, not a second browser-opening mechanism --
          # see `BrowsePurpose::AttachFile`.
          #
          # Guarded on there being a note to attach *to*: the row is
          # only drawn when one is selected, but this entry is also
          # reachable from a script and from any future keybinding, and
          # `Attachments#add_file` takes a `note_id` that would
          # otherwise have to be invented.
          "add-attachment" => ->{
            open_file_browser!(BrowsePurpose::AttachFile) if @body_note_id
            nil
          },
          # "Save" / Ctrl+S. One entry, two callers, no second save path
          # -- see `#save_now!` for why this one does not go through
          # `#update`'s announce-then-write delay.
          "save" => ->{
            @file_menu.close
            save_now!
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

          # Format switching (ticket #2). One entry per format for the
          # same reason the four above are one per button: every entry
          # here is zero-argument, so "make this note todo.txt" and
          # "make this note plain" are two verbs, not one verb with a
          # parameter. The names are `App.format_action`'s, which is what
          # the right-click menu's entries build too, so the menu cannot
          # name an action this table doesn't have.
          #
          # No keyboard bindings: the context menu is this feature's
          # stated surface, and four more chords would need four free
          # keys and a decision about what they mean while the caret is
          # in the body. Being in this table is what makes adding one
          # later a one-line change -- and what makes the switch
          # scriptable, and therefore photographable, today.
          # The icon picker (ADR-0023 §4, ticket #123) -- the surface that
          # finally writes `notes.icon`. See `app_icon_picker.cr`.
          #
          # `"icon"` *does* open it, unlike the wikilink dropdown three
          # screens up which deliberately has no opening action: that
          # list has no trigger (it is a fact about the text under the
          # caret), where this one is opened by a deliberate act and is
          # otherwise unreachable. It is what the context menu's
          # `"Icon..."` entry dispatches, and it is how a render scenario
          # or a spec would reach the panel at all.
          "icon"                => ->{ open_icon_picker! },
          "icon-picker-up"      => ->{ move_icon_picker_selection(-1) },
          "icon-picker-down"    => ->{ move_icon_picker_selection(1) },
          # Enter, and a click on a row. One entry for both, so the write
          # cannot be reached one way and not the other -- the same rule
          # `"link-picker-accept"` follows for its create-on-miss path.
          "icon-picker-accept"  => ->{ accept_icon_picker! },
          # Escape, and a click away. Its own entry rather than a branch
          # inside `"escape"`: this mode has nothing to land, and folding
          # it in would grow that action a fifth mode's worth of
          # special-casing for no behaviour.
          "icon-picker-dismiss" => ->{ close_icon_picker! },

          "set-format-plain"    => ->{ set_selected_format!("plain") },
          "set-format-markdown" => ->{ set_selected_format!("markdown") },
          "set-format-todotxt"  => ->{ set_selected_format!("todotxt") },
          "set-format-richtext" => ->{ set_selected_format!("richtext") },

          # The file browser's own verbs. Keyboard (arrows/Enter in
          # `update_file_browser`), a double-click on a row, the panel's
          # two buttons, and a scripted step all go through these three
          # rather than each poking `FileBrowser` directly.
          "browse-up"   => ->{ @file_browser.try(&.move_selection(-1)); nil },
          "browse-down" => ->{ @file_browser.try(&.move_selection(1)); nil },
          "browse-open" => ->{ activate_browser_selection; nil },
          # ...and the verb the other four purposes confirm with: write
          # the new database/copy/export into the directory on screen.
          # Separate from `"browse-open"` because they are separate
          # gestures (Enter walks into a folder, Ctrl+Enter or the button
          # writes) -- and because being a named action is what lets a
          # render scenario reach the written state at all, the same
          # reason every other entry here is one.
          "browse-confirm" => ->{ confirm_browse_destination; nil },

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

        # "Open recent" (ticket #11), one entry per row the recent menu
        # can draw. `Settings::MAX_RECENT_PATHS` of them, registered up
        # front whether or not that many databases have been opened
        # yet -- the table is built once in `#initialize` and the list
        # grows while the app runs.
        #
        # ## Why these are named actions and `open-attachment:n` is not
        #
        # Both are "do the thing at index n" and the table holds only
        # zero-argument entries, so both faced the same choice.
        # `open-attachment:n` answered it by staying *out* of `@actions`
        # and living in `#run_script`, and it was right to: the CONTEXT
        # column's rows are hit-tested by pixel, so nothing but a script
        # ever names one, and n is bounded by however many files a note
        # happens to have.
        #
        # A menu entry cannot take that route. `PopupMenu::Entry` carries
        # an action *string* and `#update_file_menu` raises if `@actions`
        # has no such key -- the index has to be in the name for a click
        # to reach anything at all. What makes that affordable here and
        # not there is the bound: this list is capped at
        # `MAX_RECENT_PATHS` on both write and read, so "N named actions"
        # is a fixed, small, statically known set rather than one that
        # grows with the database. A script step reaches them for free,
        # which is what makes the whole feature photographable.
        Settings::MAX_RECENT_PATHS.times do |i|
          actions["open-recent:#{i}"] = ->{ open_recent!(i); nil }
        end

        # #115's suggestion entries, on exactly the pattern above and
        # bounded the same way -- `MAX_SPELL_SUGGESTIONS` names, whatever
        # hunspell happens to return for a given word.
        MAX_SPELL_SUGGESTIONS.times do |i|
          actions[App.spell_suggest_action(i)] = ->{ apply_spell_suggestion!(i); nil }
        end

        actions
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

      # Ctrl+Enter: follow the `[[...]]` the caret is inside.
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
        ref = Burl::WikiLinks.at(@body_editor.text, body_caret_offset)
        return unless ref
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
        # The CONTEXT column, checked first because it is the one arm
        # that is decided by x alone and is disjoint from the other
        # three. Before D5's interaction item there was no arm for it at
        # all and a press out here fell through to `#handle_tree_click`,
        # which happily resolved its y into a *tree* row -- so clicking a
        # backlink selected an unrelated note. See
        # `#handle_context_click` (app_attachments.cr).
        if px >= @context_pane_x
          handle_context_click(px, py)
          # While Find is up the outline column is the results list, not
          # the tree, so a press in that column is a chip or a result --
          # resolving it against `visible_rows` would select a note the
          # user cannot even see. Only the column: a click in the body pane
          # still means "put the caret here" and still leaves Find, which
          # is the same click-into-the-body path every other mode has.
        elsif @mode == Mode::Find && px < @tree_pane_width
          handle_find_click(px, py)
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
          unless follow_body_link_at?(px, py)
            # Safe to switch mode before positioning only because the body
            # pane's origin does not depend on the mode -- see
            # `App#rich_toolbar_reserved?` (app_rich_text.cr) for the bug
            # that established that, which this ordering would otherwise
            # reintroduce.
            @mode = Mode::EditBody
            position_body_cursor(px, py, extending: false)
            select_word_on_double_click!
          end
        else
          handle_tree_click(px, py)
        end
      end

      # Where a *right*-click goes, for every caller: the real mouse (via
      # `#handle_tree_mouse` and `#update_tree`) and `#run_script`'s
      # `"right-click:x:y"`. The mirror of `#handle_click` above, and it
      # exists for the same reason -- until D5 gave the CONTEXT column a
      # right-click gesture of its own there was only one thing a right
      # click could ever mean, and `"right-click:x:y"` called
      # `#open_context_menu_at` directly.
      #
      # Two arms, decided by x alone: the CONTEXT column arms (or
      # confirms) an attachment removal, and everything else opens the
      # tree's own context menu. The tree menu keeps its own `in_tree_pane`
      # guard at its call site rather than being re-guarded here, so the
      # divider, its gap and the body pane stay exactly as unresponsive
      # to a right-click as they were.
      def handle_right_click(px : Int32, py : Int32) : Nil
        if px >= @context_pane_x
          handle_context_right_click(px, py)
        elsif px >= @body_pane_x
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
        return if py < PANEL_Y || py >= content_h
        row_index = @tree_scroll.offset + (py - PANEL_Y) // ROW_HEIGHT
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
        return nil if py < PANEL_Y || py >= content_h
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
          handle_right_click(mx, my)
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
          #
          # The layout goes first, for one step further along the same
          # argument: a hit test has to resolve against the pane width,
          # row count and wrap column count the frame this step is
          # setting up will actually be drawn with, or a scripted click
          # lands where no real click could. See `#recompute_layout!`,
          # which is this problem written down.
          recompute_layout!
          sync_body_to_selection!
          # ...and the two lists `#update` refreshes right after that
          # sync, for exactly the same reason one step down: the CONTEXT
          # column's own geometry is a function of how many backlinks
          # there are, and its clicks and its `open-attachment:n` /
          # `remove-attachment:n` steps resolve against
          # `@attachments`. Without these, a script would hit-test a
          # column with no rows in it and index an array that is still
          # empty -- every attachment step would silently do nothing,
          # which is the quietest possible way for a harness to pass.
          refresh_backlinks
          refresh_links_out
          refresh_attachments
          # ...and the wikilink dropdown (ticket #41), for exactly the
          # reason the three above are here: a step *is* a frame's input,
          # and this is the one thing a real frame does between one
          # keystroke and the next that decides whether the list is up.
          # Without it `"type:see [[note"` would leave the picker closed
          # and the `"link-picker-down"` step after it would silently do
          # nothing -- which is the quietest possible way for a harness to
          # pass. Gated on the mode because that is what
          # `#update_after_layout` gates the real call on.
          sync_link_picker! if @mode == Mode::EditBody
          # ...and the rich-text spans, which is the last thing a real
          # frame does *after* a keystroke that a script step did not
          # (ticket #62).
          #
          # `#update_edit_body` re-maps `@rich_spans` across whatever the
          # frame's input did to the buffer, by comparing the text before
          # and after. A script step is that frame's input, so without
          # the same compare here a scripted `"type:"` into a richtext
          # note leaves every span at the offset it had before the
          # insertion -- the note draws with its colours on the wrong
          # words, and the harness photographs a state the running app
          # cannot be in. Which is the exact failure mode HANDOFF.md
          # warns scripted scenarios have: they are only evidence about
          # the real path where they take it.
          #
          # The dispatch moved into `#run_script_step` to make room for
          # this: it leaves through a dozen early exits, and inside the
          # loop those were `next`es that would have jumped straight past
          # any line written after them.
          #
          # Guarded on the note not having changed under us: `escape` and
          # a click-away both flush and hand the caret back to the tree,
          # and diffing the old note's text against the new note's would
          # shift the *new* note's spans by the difference between two
          # unrelated bodies. `#update_edit_body` cannot meet that case
          # (it is the branch that returns early); this can.
          #
          # Deliberately *not* `@body_autosaver.edited`, the other half
          # of the pair `#update_edit_body` runs these two as. That one
          # is about the footer's save state, which every scenario here
          # pins on purpose, and adding it would re-record two dozen
          # goldens to assert nothing this ticket is about.
          note_before = @body_note_id
          text_before = body_text
          run_script_step(step)
          sync_rich_spans!(text_before, body_text) if @body_note_id == note_before
        end
      end

      # One step of the list `#run_script` replays, dispatched.
      #
      # Its own method only so that the per-step bookkeeping above
      # reads as a sequence rather than as an `ensure` wrapped round
      # two hundred lines: every branch here leaves through a bare
      # `return`, and a bare `return` in the middle of a loop body
      # cannot be followed by anything.
      private def run_script_step(step : String) : Nil
        if step.starts_with?("click:")
          x_s, y_s = step[6..].split(':')
          handle_click(x_s.to_i, y_s.to_i)
          return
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
          return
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
          return
        end
        # "right-click:x:y" -- opens the tree context menu on the row
        # at (x,y), through the very same `open_context_menu_at` a real
        # right-click in `#handle_tree_mouse` calls. Same shape and same
        # reason as `"click:x:y"` above: a coordinate-taking gesture
        # can't be a zero-argument entry in `@actions`, but it still
        # gets exactly one implementation. What this step deliberately
        # does *not* do is fake a mouse event: it reaches the open
        # menu, not an entry inside it. Choosing an entry is still
        # `#update_context_menu` reading `MouseButton::Left.pressed?`
        # on a real frame -- the half a scripted run cannot manufacture
        # (which is what the live xdotool pass this landed with was
        # for). That half is no longer *unreachable* now the menu is a
        # `PopupMenu` whose rows are plain geometry, since a hit test
        # on plain geometry is something a step could drive; it simply
        # has no step yet.
        if step.starts_with?("right-click:")
          x_s, y_s = step[12..].split(':')
          handle_right_click(x_s.to_i, y_s.to_i)
          return
        end
        # "open-attachment:n" / "remove-attachment:n" -- the CONTEXT
        # column's ATTACHMENTS rows by index into `@attachments` (the
        # order `Attachments#list` returns, which is `ORDER BY
        # filename` across all three storage shapes, so `n` means the
        # same row on every run).
        #
        # Index-taking rather than zero-argument, which is what keeps
        # them out of `@actions` -- the same fact `"click:x:y"` and
        # `"add-cursor:x:y"` live with. They call the very methods a
        # mouse press calls (`app_attachments.cr`'s `#open_attachment`/
        # `#remove_attachment`), one layer below the hit test rather
        # than around it: `"click:x:y"` already exercises the hit test
        # itself through `#handle_click`, so between the two nothing on
        # the real path goes unscripted and nothing is reimplemented
        # for the harness. Adding the *bytes* half is the point of
        # having them at all -- `remove-attachment:0` is a mutation a
        # golden can photograph the result of, and `open-attachment:0`
        # is how the extract-and-launch path gets exercised at all
        # outside a live pass.
        if step.starts_with?("open-attachment:")
          open_attachment(step[16..].to_i)
          return
        end
        if step.starts_with?("remove-attachment:")
          remove_attachment(step[18..].to_i)
          return
        end
        # "attach:/path/to/file" -- the whole remainder is the path,
        # unsplit, since a path may legitimately contain a colon (it
        # may not contain a comma: the outer script splits on that, the
        # same limitation every step here has). Goes through
        # `#attach_file!`, which is exactly what confirming the file
        # browser calls, so a scenario reaches the real
        # `Attachments#add_file` with the real settings threshold
        # rather than a harness-only insert.
        if step.starts_with?("attach:")
          attach_file!(step[7..])
          return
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
          return
        end
        # "add-cursor:x:y" -- Ctrl+click, through the same
        # `#add_body_cursor` a real Ctrl+click in the body pane goes
        # through (see `#update_edit_body`). Same colon-separated
        # shape as "click:x:y", and for the same reason: the outer
        # script splits on comma.
        if step.starts_with?("add-cursor:")
          x_s, y_s = step[11..].split(':')
          add_body_cursor(x_s.to_i, y_s.to_i)
          return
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
          return
        end
        # "clipboard:some text" -- puts text on the clipboard, which is
        # the one thing a paste scenario needs and the one thing no
        # action in this table can be: the text is an argument, exactly
        # like `"type:"`'s is, so it cannot be a zero-argument entry
        # (the same fact `"click:x:y"` and `"attach:path"` live with).
        #
        # This step is deliberately *not* a back door into the paste
        # path -- it plays the part of the **other application**, the
        # one that did the copying, and the paste itself still goes
        # through `@actions["paste"]` like a real Ctrl+V. It writes
        # through `RaylibWidgets::Clipboard.write`, so under the render
        # harness (which runs against a real Xvfb) it goes out to
        # raylib/GLFW and comes back in through the same
        # `Raylib.get_clipboard_text` binding a real paste reads --
        # including the `Char*`-to-`UInt8*` cast that #8 records as its
        # own bug. Installing a fake provider here would be simpler and
        # would stop exercising precisely that.
        #
        # The cost, stated rather than hidden: on a machine with a real
        # `DISPLAY` (`nix run .#verify-render`) this replaces the
        # developer's system clipboard for the length of the run. `env
        # -u DISPLAY` avoids it, which is already the recipe for
        # recording goldens.
        #
        # A literal `\n` means a real newline. The script format is one
        # comma-separated line, so a multi-line clipboard is otherwise
        # inexpressible -- and a multi-line clipboard is the whole
        # point of the paste rule (`#clipboard_single_line`). Same
        # escape, and same reasoning, as `rules.cr`'s `body_text`.
        if step.starts_with?("clipboard:")
          RaylibWidgets::Clipboard.write(step[10..].gsub("\\n", "\n"))
          return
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
          return
        end
        unless action = @actions[step]?
          STDERR.puts "burl: unknown script action #{step.inspect}"
          STDERR.puts "  known actions: #{@actions.keys.sort.join(", ")}, or click:x:y / right-click:x:y / add-cursor:x:y / select:x1:y1:x2:y2 / drag:x1:y1:x2:y2 / drag-hover:x1:y1:x2:y2 / type:text / clipboard:text / wait:seconds / attach:path / open-attachment:n / remove-attachment:n"
          Raylib.close_window
          @db.close
          exit 2
        end
        action.call
      end

      # One frame's worth of input handling plus the layout recompute
      # every other method here depends on. Call once per frame, before
      # `#draw`.
      def update : Nil
        @frame += 1

        # Before any dispatch, so every `#key_repeated?` in this frame
        # gets the same answer regardless of which mode reads it first.
        tick_key_repeat!
        @splitter.update(Raylib.get_mouse_x, Raylib::MouseButton::Left.down?)
        # Recomputed every frame, first, so both this frame's input
        # handling and `#draw` use the same numbers -- see
        # `#recompute_layout!`.
        recompute_layout!
        update_after_layout
      end

      # Every layout number the rest of this class reads, recomputed
      # from the window and the divider.
      #
      # Its own method, and called from `#run_script` as well as from
      # `#update`, because a script step *is* a frame's input as far as
      # everything downstream is concerned -- and a hit test resolved
      # against numbers no frame ever had is a scripted gesture that
      # cannot reach what a real one reaches. That was live, not
      # theoretical: `@visible_rows` and `@body_wrap_columns` sat at
      # their declaration defaults (0 and 48) until the first `#update`,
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
        # Before `content_h` is read below, which is the first thing the
        # shader-trust strip's reserved 28 pixels come out of. The strip
        # is the one piece of chrome whose height can change because
        # *another process* wrote to the file (ticket #129), so it is
        # settled here, once, rather than asked live — a frame that
        # hit-tested against one height and drew at another would put a
        # tree row underneath it. See `#settle_shader_offer!`.
        settle_shader_offer!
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
        # The CONTEXT column takes its fixed width off the right edge
        # first, and the body pane gets what is left between the divider
        # and it (`app_context_pane.cr`). The gutter subtracted here is
        # `DIVIDER_GAP` again -- the same air the divider already leaves
        # on the body's *other* side, so the editor sits in the middle
        # with equal space either side rather than pressed against one
        # of its two neighbours.
        @context_pane_x = context_pane_left
        @context_pane_width = @window_w - @context_pane_x
        @body_pane_width = {@context_pane_x - DIVIDER_GAP - @body_pane_x, 1}.max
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
      end

      # The rest of one frame: the selection/body sync, the CONTEXT
      # column's three queries, the mode's own input handling, and the
      # two autosave clocks. Split from `#update` only so the layout
      # above it could become callable on its own (see
      # `#recompute_layout!`); nothing here is called from anywhere
      # else, and the pair is still exactly what "one frame" means.
      private def update_after_layout : Nil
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
        # The size itself is `#refresh_db_file_size`, which `#reset_to!`
        # calls too -- a database swap changes the answer and cannot wait
        # for this line to come round again.
        #
        # Deliberately on *this* side of the layout split (ticket #11
        # landed it here; ticket #17 made the split underneath it). It
        # is per-*frame* data, not layout, and `#recompute_layout!` runs
        # once per scripted step as well as once per frame -- putting a
        # `COUNT(*)` there would newly run one per script step, a change
        # neither ticket asked for. `#reset_to!`'s own direct call is
        # what keeps `db_on_disk?` honest between frames.
        refresh_db_file_size
        @note_count = @notes.count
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
        # save out for as long as the offer stayed up.
        unless update_shader_offer
          case @mode
          when Mode::Rename
            update_rename
          when Mode::EditBody
            # The wikilink dropdown (ticket #41) is a *sub-state* of this
            # mode rather than a mode of its own, and this is the one place
            # that decides which of the two owns a frame's input.
            # `#update_link_picker` handles the four keys the list owns and
            # then calls `#update_edit_body` itself, so typing never stops
            # reaching the buffer -- the caret has not gone anywhere, which
            # is exactly why the picker is not a mode. See
            # `app_link_picker.cr`.
            link_picker_open? ? update_link_picker : update_edit_body
          when Mode::Settings
            update_settings
          when Mode::ContextMenu
            update_context_menu
          when Mode::IconPicker
            update_icon_picker
          when Mode::SpellMenu
            update_spell_menu
          when Mode::FileMenu
            update_file_menu
          when Mode::FileBrowser
            update_file_browser
          when Mode::Find
            update_find
          else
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

        dt = Raylib.get_frame_time.to_f64
        flush_body! if @body_autosaver.tick(dt)
        # Announce, then write -- see the `saving?` getter for why the
        # write is deliberately not done on the frame that finds it due.
        # `db_on_disk?` gates the announcement rather than the write:
        # there is nothing to write for a never-written in-memory
        # database, and a `writing 0 B...` flashing over the top of the
        # `unsaved -- never written` the footer is otherwise showing
        # would be the app narrating a save that cannot happen. The tick
        # still runs (it is the left operand, and it is what keeps the
        # autosave clock honest); only the announcement is skipped, so
        # the database stays dirty -- which is exactly what it is.
        # The `elsif` matters: while an announced save is outstanding the
        # autosaver is still dirty and still reporting due on every tick,
        # and re-announcing it every frame would push the write out
        # forever.
        if saving?
          if @frame - @save_announced_frame >= SAVE_ANNOUNCE_FRAMES
            save_or_compact!
            @tail_autosaver.saved
            @saving = false
          end
        elsif @tail_autosaver.tick(dt) && db_on_disk?
          @saving = true
          @save_announced_frame = @frame
        end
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
        @mode = Mode::Rename
        @rename_text = row.item.title
        @rename_select_all = true
      end

      def rename_type_char(ch : Char) : Nil
        # The select-all state is spent by the first character, and
        # spending it means *replacing*, which is the entire point of
        # selecting on entry.
        if @rename_select_all
          @rename_text = ""
          @rename_select_all = false
        end
        return if @rename_text.size >= RENAME_MAX_CHARS
        @rename_text += ch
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
        when Mode::EditBody then @body_editor.paste
        when Mode::Find     then find_paste!
        when Mode::Rename   then rename_paste!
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
      def rename_paste! : Nil
        text = clipboard_single_line
        return if text.empty?
        # A paste over a fresh selection replaces it, exactly as the
        # first typed character does (`#rename_type_char`) -- pasting a
        # title copied from elsewhere is the same "rename-then-retype"
        # gesture, arriving through a different key.
        if @rename_select_all
          @rename_text = ""
          @rename_select_all = false
        end
        # The same `RENAME_MAX_CHARS` policy a held-down key runs into,
        # applied to what is left of the field rather than refused
        # outright: a paste that would overflow is truncated, which is
        # what every text field does, instead of dropping the whole
        # thing for being one character too long.
        room = RENAME_MAX_CHARS - @rename_text.size
        return if room <= 0
        @rename_text += text[0, room]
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
        now = Raylib.get_time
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
          @repeat_next_at = Raylib.get_time + KEY_REPEAT_DELAY_SECONDS
          return true
        end
        @repeat_fires && @repeat_key == key.to_i
      end

      private def update_rename : Nil
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          # An all-whitespace title is as unusable as an empty one and
          # arrives the same way (select-all, space, Enter), so both are
          # refused by the same guard -- refused as in "keep the old
          # title", not as in an error: there is nothing to tell the user
          # that the row still showing its name does not already say.
          title = @rename_text.strip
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
          return
        end

        if Raylib::KeyboardKey::Escape.pressed?
          @mode = Mode::Tree
          return
        end

        # Repeats (ticket #32): holding Backspace to clear a title is the
        # same gesture the ticket reports for the body editor, and a
        # rename field that needed one tap per character would be the
        # most conspicuous place left without it.
        if key_repeated?(Raylib::KeyboardKey::Backspace)
          # Backspace over a full selection clears it, the same as
          # everywhere else with a selection: it deletes what is
          # selected, which happens to be everything.
          if @rename_select_all
            @rename_text = ""
            @rename_select_all = false
          else
            @rename_text = @rename_text[0...-1] unless @rename_text.empty?
          end
        end

        # Any deliberate move of the caret drops the selection without
        # destroying anything -- this is the escape hatch for "I wanted
        # to edit the existing name, not replace it." Left/Home go to the
        # start conceptually and Right/End to the end, but with no caret
        # position to track (this field only ever appends) both simply
        # mean "keep the text, stop having it selected."
        if Raylib::KeyboardKey::Left.pressed? || Raylib::KeyboardKey::Right.pressed? ||
           Raylib::KeyboardKey::Home.pressed? || Raylib::KeyboardKey::End.pressed?
          @rename_select_all = false
        end

        # Same `GetCharPressed` drain, and the same Ctrl guard for the
        # same reason, as `#update_find` and `#update_edit_body`: a chord
        # is not text.
        if @accel_down.call
          # Ctrl+V (ticket #16), dispatched through the table like every
          # other binding here. Ctrl+C/Ctrl+X are deliberately *not*
          # bound -- see `#rename_paste!`/`App#paste_from_clipboard!` and
          # the note in HANDOFF: this field's only selection state is the
          # binary `@rename_select_all`, so "copy" would have to mean
          # "copy the whole field whether or not anything is selected",
          # which is a different verb from the Ctrl+C the body editor
          # has (where an empty selection copies nothing, on purpose).
          @actions["paste"].call if Raylib::KeyboardKey::V.pressed?
        else
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
        end
      end

      private def update_tree : Nil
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

        # The CONTEXT column, on the same "checked before
        # `#handle_tree_mouse` and returning past it" footing as the body
        # pane above, and for the identical reason: that method's press/
        # drag/release state machine only ever hit-tests the tree pane,
        # so a press out here would be silently dropped. Both buttons,
        # because this column is the one surface where they mean two
        # different things (open, and arm-then-remove) -- see
        # `app_attachments.cr`.
        if mx >= @context_pane_x
          handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
          handle_right_click(mx, my) if Raylib::MouseButton::Right.pressed?
          return if Raylib::MouseButton::Left.pressed? || Raylib::MouseButton::Right.pressed?
        end

        # Escape, in `Tree` mode, means abandon whatever gesture is
        # half-finished: the drag in progress (the `esc cancels` the
        # footer's status line promises), an armed attachment removal
        # (the CONTEXT column's red `remove ...?` row), or the
        # shader-trust offer (ticket #124, the one of the three that is
        # not a gesture but is still a state the app sits in and that
        # Escape is the only key for). Gated on one of them *being* in
        # progress so that Escape with nothing happening stays the no-op
        # it has always been here -- dispatching the action
        # unconditionally would still be harmless today, but it would
        # quietly make Tree mode a consumer of every side effect a future
        # `"escape"` entry grows.
        if Raylib::KeyboardKey::Escape.pressed? &&
           (@drag_item_id || @armed_attachment || shader_offer_visible?)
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

        if @accel_down.call
          if Raylib::KeyboardKey::Z.pressed?
            @shift_down.call ? @actions["redo"].call : @actions["undo"].call
          elsif Raylib::KeyboardKey::Y.pressed?
            @actions["redo"].call
          elsif Raylib::KeyboardKey::E.pressed?
            @actions["edit-body"].call
          elsif Raylib::KeyboardKey::Comma.pressed?
            @actions["settings"].call
          elsif Raylib::KeyboardKey::I.pressed?
            # Ctrl-I: the icon picker (ADR-0023 §4, ticket #123). Beside
            # Ctrl-E and Ctrl-, for the reason Ctrl-K is -- it is the same
            # kind of binding, "go to that surface", and one `if` chain
            # is what keeps the keyboard model readable in one place.
            #
            # A chord rather than the tree's context menu, which is where
            # this verb actually belongs and where the mockups would put
            # it: three render goldens photograph that menu open at zero
            # allowed differing pixels, so a fifth row moves all three.
            # `app_context_menu.cr` has the full argument and the ticket.
            # This binding is not a workaround for that -- a per-note verb
            # deserves a chord regardless, the same way "rename" has F2
            # as well as its menu entry -- but it is why the chord is
            # currently the only way in.
            @actions["icon"].call
          elsif Raylib::KeyboardKey::K.pressed?
            # Ctrl-K: find-as-you-type (mockup rev 2, frame 4). Beside
            # Ctrl-E and Ctrl-, because it is the same kind of binding --
            # "go to that surface" -- and because keeping every chord in
            # one `if` chain is what makes the keyboard model readable in
            # one place.
            @actions["find"].call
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
          if Raylib::KeyboardKey::Enter.pressed?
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
