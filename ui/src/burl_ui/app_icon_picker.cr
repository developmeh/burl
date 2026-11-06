require "./app"
require "./icon"
require "./icon_picker"

module Burl
  module UI
    # The icon picker (ADR-0023 §4, ticket #123) — **the writer
    # `notes.icon` has never had.**
    #
    # `icon.cr` decides what a stored icon string *means*; `icon_picker.cr`
    # decides what the list offers; what is here is the App's own state,
    # the panel's geometry, its input, its drawing and its manifest
    # support — the same "one surface's own state, drawing and manifest
    # support in its own reopened-class file" split `app_shader_offer.cr`,
    # `app_link_picker.cr` and `app_footer.cr` already follow.
    #
    # ## It is a `Mode`, unlike the link picker
    #
    # `app_link_picker.cr` argues at length for *not* being a mode, and
    # every step of that argument fails here. Its list is a fact about the
    # text under a caret that has not gone anywhere, so typing has to keep
    # reaching the buffer while it is up. This one is opened deliberately,
    # acts on the selected note rather than on a caret, and while it is up
    # there is nothing else the keyboard should be doing. So it is an
    # ordinary mode overlay in the tree pane, built like
    # `app_context_menu.cr` and `app_settings.cr`: a `Mode` value, an arm
    # in `#update`'s dispatch, an arm in `#modal_overlay_bounds`, and a
    # `draw_*` gated on the mode.
    #
    # ## Why the goldens do not move
    #
    # Because a modal that is not open draws nothing, and nothing opens
    # this one but a deliberate act. `#draw_icon_picker` is called under
    # `if @mode == Mode::IconPicker` exactly as the other three tree-pane
    # overlays are, and no render scenario dispatches `"icon"`. It also
    # changes not one pixel of a row that *has* an icon, because it paints
    # no icons at all — see `Icon.glyph`'s comment for why painting the
    # slot is #122's ticket and not this one.
    #
    # Three of them did move later, and not for anything in this file:
    # ticket #130 gave the picker its `Icon...` row in the tree's context
    # menu, and the three goldens that photograph *that menu* open grew
    # 22px of it. The picker's own frame is still in no golden.
    #
    # That leaves `notes.icon` as state the app writes, hashes and syncs
    # but does not yet draw in the tree, which is an odd-looking place to
    # stop and is the right one: #120 built the slot, #121 is building the
    # compile cache, #122 paints. Landing the writer before the painter is
    # what lets #122 be about painting rather than about also inventing a
    # namespace.
    class App
      # The panel's fixed box in the tree pane. Fixed rather than
      # anchored at the pointer, unlike the context menu it is opened
      # from: it is a list whose length depends on how many shaders the
      # file carries, and a list that opened at the click would jump
      # around the column between two invocations that offered the same
      # choices. `SETTINGS_PANEL_*` makes the same call for the same
      # reason.
      ICON_PICKER_X =  12
      ICON_PICKER_Y =  12
      ICON_PICKER_W = 300

      # The most rows on screen at once, before scrolling.
      #
      # Comfortably more than "None" plus the eight built-ins, and that
      # margin is the point rather than generosity: at exactly nine, a
      # file carrying shaders showed a full-looking list of built-ins
      # with its shaders below the fold and **nothing on screen saying
      # so** — which is the one thing this panel exists to offer. Found
      # by driving the real binary rather than in a spec, because it is a
      # fact about a rectangle and a row count and every spec here passed
      # through it.
      #
      # A cap rather than "however many there are" because the panel is
      # an overlay on the tree and a file with fifty shaders would
      # otherwise cover the whole column. Past the cap the list scrolls,
      # and the selection is what drags it (see `#draw_icon_picker`'s
      # `each_visible_list_row`).
      ICON_PICKER_MAX_VISIBLE_ROWS = 14

      ICON_PICKER_PAD = 6
      # The preview column: wide enough for one glyph of the document
      # font plus air. The glyphs are single ASCII characters
      # (`Icon::BUILTINS`), so this does not have to be measured.
      ICON_PICKER_PREVIEW_W = 18

      private def icon_picker_border_color : Raylib::Color
        Chrome.border
      end

      # Same greyed chrome the link picker's tree paths use, and for the
      # same job: a right-aligned annotation that must not compete with
      # the row's own label.
      private def icon_picker_detail_color : Raylib::Color
        Chrome.hint
      end

      # How the current icon is marked. The identical `[x]`/`[ ]` pair
      # `app_context_menu.cr` uses for `Format:`, and deliberately so --
      # it is the same kind of statement (this is the value that is live)
      # and this app has exactly one way to spell it. ASCII, because a
      # U+2713 is not in `Fonts::CODEPOINTS` and would draw as `?`.
      ICON_PICKER_ON  = "[x] "
      ICON_PICKER_OFF = "[ ] "

      # The title bar's text, and the two lines under the list.
      ICON_PICKER_TITLE = "Icon"

      # --- state -------------------------------------------------------
      #
      # Declared here with defaults rather than in `App#initialize`, the
      # same shape `app_context_menu.cr` and `app_link_picker.cr` use and
      # legal for their reason: each has a default, so Crystal is not
      # being asked to initialize them indirectly.

      # The rows as `#open_icon_picker!` built them.
      #
      # Held rather than rebuilt per frame, unlike
      # `#context_menu_entries` which is rebuilt at every open and then
      # thrown away. The difference is that this list is *addressed by
      # index* — by the selection, by a click, and by `"icon-pick:n"` —
      # so rebuilding it mid-frame against a database another writer
      # (ADR-0015's `burl-mcp`) had just changed would silently move
      # every index. It is rebuilt at each open, which is the same
      # freshness the menu gets and the only moment an index means
      # nothing yet.
      @icon_picker_entries : Array(IconPicker::Entry) = [] of IconPicker::Entry
      @icon_picker_selected : Int32 = 0
      @icon_picker_scroll : RaylibWidgets::Scrollbar = RaylibWidgets::Scrollbar.new
      # The note the picker was opened against.
      #
      # Captured rather than re-read from `@tree.selected_row` on accept,
      # which is the bug this field exists to prevent: the picker is a
      # modal over the tree, but `"icon-pick:n"` is in `@actions` and a
      # scripted step can therefore move the selection between the open
      # and the pick. Writing the icon to whatever happens to be selected
      # at that moment would put it on a note nobody chose, and the
      # `[x]` the user was looking at came from *this* note's column.
      @icon_picker_note_id : Int64? = nil

      # --- where the picker meets #121's compile cache -------------------

      # A shader's compile state, by name, for the picker to show beside
      # it (ADR-0023 §2).
      #
      # It is a method on `App` rather than a parameter threaded through
      # `IconPicker.build`'s caller because the answer is per-process
      # state — one compiled program per distinct source, keyed by
      # content hash, for the life of the run — and `App` is what owns
      # per-process rendering state.
      #
      # **The two nils below are different and the order matters.**
      # `#icon_shader_failure` answers nil for *both* "compiled fine" and
      # "nothing ever tried", so it cannot separate them on its own; the
      # presence of a compiled program is what does. Get this backwards
      # and an untrusted file — which compiles nothing at all, by #124's
      # design — reports every shader as freshly verified.
      #
      # `shader_icons_enabled?` is deliberately *not* consulted here.
      # Whether a file's shaders may run is #124's question and belongs
      # to the offer strip; whether a particular one compiles is this
      # one, and folding them together would make an untrusted file's
      # every shader indistinguishable from a broken one.
      def shader_status(name : String) : IconPicker::Status
        if override = ICON_PICKER_STATUS_OVERRIDE[name]?
          return override
        end
        # The override wins, because it is how the failure badges stay
        # reachable on a machine whose driver compiles everything this
        # file contains -- see `ICON_PICKER_STATUS_OVERRIDE` above.
        #
        # Below it, the two halves of #121's answer. `icon_shader_failure`
        # returns nil for both "compiled fine" and "nothing ever tried",
        # which are the two states this surface must not confuse: a
        # shader in an untrusted file has not failed, it has not been
        # attempted, and a badge saying otherwise would accuse the author
        # of a bug that is really a permission. So the presence of a
        # *program* is what separates them, and `Unknown` remains the
        # answer for anything that was never compiled.
        if failure = icon_shader_failure(name)
          IconPicker::Status.for_failure(failure)
        elsif icon_shader(name)
          IconPicker::Status::Ok
        else
          IconPicker::Status::Unknown
        end
      end

      # A test hook for the failure display, on the exact precedent
      # `ShaderInventory::ENV_VAR` sets and for its stated reason:
      # without it, the compile-failure half of this surface is
      # **unreachable in a running burl** until #121 lands, and a display
      # nobody can put on screen is a display nobody has looked at.
      # `BURL_UI_SCRIPT` does not help — it dispatches straight into
      # `#build_actions` and never touches raylib's real input pipeline,
      # which is where a picker lives.
      #
      # `BURL_UI_SHADER_STATUS=diamond=compile,ring=link`. Values are
      # `compile`, `link` and `ok`; anything else is ignored rather than
      # fatal, since this is a diagnostic aid and a typo in one must not
      # stop burl opening a file.
      #
      # Split on `,` and then on the **last** `=`, so a shader whose name
      # contains an `=` is still addressable. One whose name contains a
      # `,` is not, and that is a limit of the hook rather than of the
      # data — `shaders.name` is unconstrained TEXT and stays so.
      #
      # A constant rather than a per-call `ENV[]` read: this is consulted
      # once per shader per open, and the environment cannot change
      # under a running process in any way that should be honoured
      # mid-session.
      ICON_PICKER_STATUS_ENV = "BURL_UI_SHADER_STATUS"

      ICON_PICKER_STATUS_OVERRIDE = begin
        table = {} of String => IconPicker::Status
        (ENV[ICON_PICKER_STATUS_ENV]? || "").split(',', remove_empty: true).each do |pair|
          name, sep, word = pair.rpartition('=')
          next if sep.empty?
          status = case word.strip
                   when "compile" then IconPicker::Status::CompileFailed
                   when "link"    then IconPicker::Status::LinkFailed
                   when "ok"      then IconPicker::Status::Ok
                   end
          table[name] = status if status
        end
        table
      end

      # --- opening and closing -------------------------------------------

      # "Icon..." in the tree's context menu, and the `"icon"` action.
      #
      # No-op with nothing selected, for the reason every other per-note
      # verb is: there is no note for the list to be about, and a panel
      # whose every row is a no-op is worse than no panel.
      #
      # The list is built here rather than per frame — see
      # `@icon_picker_entries` — and the selection starts on whatever the
      # note already wears rather than at the top. That is the whole
      # difference between a picker and a menu: opening it should show
      # you where you are, and Escape from it should be indistinguishable
      # from never having opened it.
      def open_icon_picker! : Nil
        return unless row = @tree.selected_row
        note = row.item
        @icon_picker_note_id = note.id
        @icon_picker_entries = IconPicker.build(@db, note.icon) { |name| shader_status(name) }
        @icon_picker_selected = {@icon_picker_entries.index(&.current) || 0, 0}.max
        @icon_picker_scroll = RaylibWidgets::Scrollbar.new
        @mode = Mode::IconPicker
      end

      # Leaves without writing anything. Not folded into the global
      # `"escape"` action's body, and not needing to be: that action ends
      # in `@mode = Mode::Tree` and this mode has nothing to land — no
      # buffer, no partial write, no widget holding a hit region. The
      # entries are dropped so a stale list cannot answer a hit test for
      # rows nothing is drawing, the same tidy-up
      # `#draw_shader_offer` does to its button array.
      def close_icon_picker! : Nil
        @icon_picker_entries = [] of IconPicker::Entry
        @icon_picker_note_id = nil
        @mode = Mode::Tree
      end

      # --- the write -----------------------------------------------------

      # Accept the highlighted row: **write `notes.icon`.**
      #
      # The sequence is `#set_selected_format!`'s, deliberately step for
      # step, because both are "change one column of the selected note
      # and get the tree to agree again":
      #
      #   1. A no-op on the value the note already has. Not politeness:
      #      an unconditional `UPDATE` fires `notes_set_updated_at`,
      #      moves `updated_at`, and — since `icon` is inside the content
      #      hash — re-hashes the note and surfaces on the next sync as
      #      an edit nobody made. Clicking the row that already has the
      #      `[x]` must cost nothing, and this is what makes that true.
      #   2. Flush any unsaved body edit first, gated on `dirty?` rather
      #      than on the mode. Nothing here touches `body`, but a flush
      #      that happens later would land inside the same
      #      `updated_at` window and make one edit look like two.
      #   3. Write, re-snapshot the tree (`Note` is an immutable struct
      #      and the tree holds copies, so the row this method was handed
      #      still says the old icon — and the next open of this picker
      #      reads its `[x]` from exactly that row), and tell the tail
      #      autosaver the file on disk now disagrees with SQLite.
      #
      # **And it dirties the note, which is the point rather than the
      # cost.** `icon` has been inside `Merkle.serialize_note`'s field
      # list since `burl-note-v2` and nothing could ever move it; this is
      # the call that starts it moving. Changing an icon marks the note
      # updated, syncs as a change and appears in `merkle_diff`. That is
      # correct: excluding it would make two notebooks that look
      # different compare equal, which is precisely what "it is only
      # chrome" would have argued for.
      def accept_icon_picker! : Nil
        entry = @icon_picker_entries[@icon_picker_selected]?
        id = @icon_picker_note_id
        # Both closed *before* the write, so a failing write cannot leave
        # the modal up over a half-applied change — and so that this
        # method has exactly one exit.
        close_icon_picker!
        return unless entry && id
        return unless note = @notes.find(id)

        # Step 0, and new with #133: a library row copies burl's own
        # GLSL into this file before any note can wear it, because
        # ADR-0023 §1 gives a shader exactly one home and it is the
        # `.burl`. Nothing else in the list writes to a second table.
        #
        # A failed install abandons the whole accept rather than
        # continuing to the icon. Writing `shader:diamond` over a file
        # that does not have a diamond is the picker's own
        # `Kind::Unresolved` state, which is a thing to describe honestly
        # when it happens and not a thing to put somebody in on purpose.
        installed = false
        if source = entry.install
          return unless install_shader!(entry.value, source)
          installed = true
        end

        # Step 1. `String?` on both sides, so "already has no icon"
        # compares equal too. No longer an early `return`, because the
        # install above may have been the only thing this accept had to
        # do: a note already wearing `shader:diamond` in a file that had
        # lost the diamond is exactly that row.
        moved = note.icon != entry.value
        if moved
          begin
            flush_body! if id == @body_note_id && @body_autosaver.dirty?
            @notes.set_icon(id, entry.value)
          rescue ex : Burl::WriteRefused | Burl::Database::CheckpointBusy
            # Plan 285, note 400: a held lock refused the flush or the
            # icon, after step 0 may have installed. What stays is a
            # library shader no note wears yet, which is where
            # `installed && !moved` already leaves a file, and accepting
            # again finds it installed. Carried to the tail like any
            # install; the footer counts `waiting N s`. And it says so, as
            # every person's write does (plan 285, lane-busy2: probe P1
            # found it refused at once with the footer empty).
            note_write_refused!(ex)
            refuse_write!("change the icon", cause: ex)
            @tail_autosaver.edited if installed
            return
          end
          retract_refusal!("change the icon")
          @tree.replace_items(@notes.all)
        end
        return unless installed || moved
        @tail_autosaver.edited
        return unless installed
        # There is new executable content in this file, so #124's digest
        # has moved and the yes it was recorded against has expired: the
        # offer strip comes back and asks about the code the user just
        # added. That is the trust model working rather than a wrinkle
        # in it.
        #
        # Done here rather than left to `#detect_external_change!`,
        # which is ticket #129's near end: `PRAGMA data_version` is
        # deliberately unchanged for commits made on the connection that
        # made them, so our own write is the one write that loop is not
        # guaranteed to see. Without this line the shader the user just
        # installed stays invisible until the file is closed and
        # reopened, which is the exact bug #129 is about.
        refresh_shader_trust_if_changed!
      end

      # Copies burl's own GLSL into the open file under the name `value`
      # spells, answering whether it landed (ticket #133).
      #
      # `Shaders#create` raises on the primary key if the name is taken,
      # which `IconPicker.build` has already made unreachable — a
      # library row is offered only where the file has nothing under that
      # name. It is rescued anyway, and not out of habit: ADR-0015 is
      # explicitly about `burl-mcp` and this app writing the same file,
      # so between the open of this picker and this click an assistant
      # may have created that very shader. Taking the process down over
      # a lost race for an icon would cost somebody their unsaved notes.
      private def install_shader!(value : String?, source : String) : Bool
        return false unless name = Icon.shader_name(value)
        Burl::Shaders.new(@db.db).create(name, source)
        true
      rescue ex : Exception
        STDERR.puts "burl: could not install a shader into #{@db.path} (#{ex.message}); " \
                    "the note keeps the icon it had"
        false
      end

      # Arrow-key movement, through the same clamp every other list in
      # this app uses (`#stepped_selection` — Down at the bottom stays
      # put rather than wrapping).
      #
      # `@icon_picker_scroll.follow!` is not called here: the scroll is
      # settled in `#draw_icon_picker` through `#each_visible_list_row`,
      # which takes the selection as its `keep` argument. That is ticket
      # #75's arrangement and the reason it is not done twice.
      def move_icon_picker_selection(delta : Int32) : Nil
        @icon_picker_selected = stepped_selection(
          @icon_picker_selected, delta, @icon_picker_entries.size)
      end

      # --- input ----------------------------------------------------------

      # One frame of the open picker: Escape, then Enter, then the
      # arrows, then this frame's press. The same order and the same
      # early-`return` discipline `#update_link_picker` keeps — each key
      # belongs to exactly one surface, and falling through would hand
      # the tree a keypress it should never see while a modal is up.
      #
      # `#key_repeated?` rather than `.pressed?` for the arrows (ticket
      # #32): holding Down on a list that moves one row and stops reads
      # as the app having ignored the key.
      private def update_icon_picker : Nil
        if Raylib::KeyboardKey::Escape.pressed?
          @actions["icon-picker-dismiss"].call
          return
        end
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["icon-picker-accept"].call
          return
        end
        # Down before Up, matching `#update_link_picker`.
        if key_repeated?(Raylib::KeyboardKey::Down)
          @actions["icon-picker-down"].call
          return
        end
        if key_repeated?(Raylib::KeyboardKey::Up)
          @actions["icon-picker-up"].call
          return
        end

        wheel = Raylib.get_mouse_wheel_move
        if wheel != 0 && icon_picker_hit?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          @icon_picker_scroll.scroll(-(wheel * 3).to_i)
          return
        end

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        if index = icon_picker_row_at(mx, my)
          @icon_picker_selected = index
          @actions["icon-picker-accept"].call
          return
        end
        # A press inside the panel that hit no row (the title bar, the
        # padding) does nothing and stays swallowed — the same "leaving a
        # menu is its own gesture" rule `#update_context_menu` states,
        # and the reason a click-away is routed to dismiss rather than
        # on to the tree: a click that also reselected a row would make
        # dismissing this destructive by accident.
        return if icon_picker_hit?(mx, my)
        @actions["icon-picker-dismiss"].call
      end

      # --- geometry --------------------------------------------------------

      # How many rows the panel shows at once, and therefore how tall it
      # is: its own list length, capped, and capped again by the room
      # actually available above the footer.
      #
      # **The window clamp is not belt-and-braces.** An earlier version
      # capped the *height* against `content_h` while still drawing a
      # fixed row count, so a short window drew rows past the panel's own
      # bottom edge and into the footer — ink outside the region
      # `app_manifest.cr` declares, which fails every render scenario at
      # once. One number decides both, here, which is the same
      # one-definition rule `#shader_offer_h` follows so that "the strip
      # is up" and "the layout is a strip shorter" cannot get out of
      # step.
      #
      # At least one row, always: a window too short for even that is
      # already unusable, and returning zero would make
      # `#icon_picker_row_at` divide a range that cannot contain
      # anything.
      private def icon_picker_visible_rows : Int32
        room = (content_h - ICON_PICKER_Y - 2 * ICON_PICKER_PAD) // icon_picker_row_h - 1
        {@icon_picker_entries.size, ICON_PICKER_MAX_VISIBLE_ROWS, {room, 1}.max}.min
      end

      # The panel's own row height. The document font's, not chrome's,
      # because the preview column shows a glyph at `@settings.font_size`
      # — the whole point of the preview is to show the built-in at the
      # size the tree would draw it.
      private def icon_picker_row_h : Int32
        ROW_HEIGHT
      end

      # `{x, y, w, h}` — the title strip plus the visible rows. Clamped
      # into the tree pane and above the footer, which is what keeps its
      # pixels inside the "tree" region `app_manifest.cr` declares: ink
      # outside a declared region fails every render scenario at once.
      # No region of its own is needed for exactly that reason, the same
      # as the context menu, the File menu and the settings panel.
      def icon_picker_bounds : Tuple(Int32, Int32, Int32, Int32)
        # The title strip, then the rows, then the padding. No second
        # clamp against `content_h` — `#icon_picker_visible_rows` has
        # already made this fit, and clamping here as well is what let
        # the two disagree in the first place.
        h = (1 + icon_picker_visible_rows) * icon_picker_row_h + 2 * ICON_PICKER_PAD
        w = {ICON_PICKER_W, {@tree_pane_width - 2 * ICON_PICKER_X, 1}.max}.min
        {ICON_PICKER_X, ICON_PICKER_Y, w, h}
      end

      # Where the first row's text baseline sits — below the title strip.
      private def icon_picker_rows_top : Int32
        _, y, _, _ = icon_picker_bounds
        y + ICON_PICKER_PAD + icon_picker_row_h
      end

      # Anywhere in the panel.
      def icon_picker_hit?(px : Int32, py : Int32) : Bool
        return false unless @mode == Mode::IconPicker
        x, y, w, h = icon_picker_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # The entry index under the pointer, or nil — including nil for a
      # press in the title strip and for one past the last row, so a
      # caller never has to check both. Same contract as
      # `#link_picker_row_at`, and computed the same way: from the
      # scroll offset and the row height, against the geometry that was
      # last drawn.
      def icon_picker_row_at(px : Int32, py : Int32) : Int32?
        return nil unless icon_picker_hit?(px, py)
        top = icon_picker_rows_top
        return nil if py < top
        index = @icon_picker_scroll.offset + (py - top) // icon_picker_row_h
        return nil unless index < @icon_picker_scroll.offset + icon_picker_visible_rows
        @icon_picker_entries[index]? ? index : nil
      end

      # --- drawing -----------------------------------------------------------

      # Drawn with the other tree-pane overlays, gated on the mode by its
      # caller (`app_draw.cr`) exactly as they are — nothing here is owed
      # a per-frame teardown that would force an unconditional draw
      # (ADR-0018), which is what keeps the goldens still.
      def draw_icon_picker : Nil
        return if @icon_picker_entries.empty?
        x, y, w, h = icon_picker_bounds

        # Filled, then outlined. `Palette.background` rather than white so it
        # stays the app's own paper colour, the same as the link picker's
        # box and the settings panel's.
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, icon_picker_border_color)

        # The title strip: what this panel is, and which note it is about.
        # The note's title rather than "the selected note", because the
        # tree's own highlight is underneath the panel and may well be
        # scrolled off — and because `@icon_picker_note_id` is captured at
        # open, so "the selected note" and "the note this will write to"
        # are two different things a scripted run can pull apart.
        title = ICON_PICKER_TITLE
        # The total, but only when the list is longer than the panel --
        # otherwise it is a number restating what the user can count.
        # This panel draws no scrollbar (the link picker's list does not
        # either), so without it a file whose shaders are below the fold
        # shows a full-looking list of built-ins and nothing at all
        # saying there is more. That was a real hole found by driving the
        # binary, and `ICON_PICKER_MAX_VISIBLE_ROWS` only narrowed it.
        if @icon_picker_entries.size > icon_picker_visible_rows
          title = "#{title} (#{@icon_picker_entries.size})"
        end
        if id = @icon_picker_note_id
          if note = @tree.items.find { |n| n.id == id }
            # The note last, so the truncation below eats the title
            # rather than the count -- the note is also named by the
            # selection band underneath, and the count is not named
            # anywhere else.
            title = "#{title}: #{note.title}"
          end
        end
        title = Footer.truncate(title, w - 2 * ICON_PICKER_PAD) do |candidate|
          measure_text(candidate, MENU_FONT_SIZE)
        end
        draw_text(title, x + ICON_PICKER_PAD, y + ICON_PICKER_PAD,
          MENU_FONT_SIZE, Chrome.text)
        strip_y = y + ICON_PICKER_PAD + icon_picker_row_h - 2
        draw_hrule(x + 1, strip_y, w - 2, icon_picker_border_color)

        font_size = @settings.font_size
        each_visible_list_row(@icon_picker_entries, @icon_picker_scroll,
          icon_picker_rows_top, icon_picker_visible_rows, @icon_picker_selected) do |entry, i, row_y|
          if i == @icon_picker_selected
            Raylib.draw_rectangle(x + 1, row_y - 2, w - 2, icon_picker_row_h, HIGHLIGHT)
          end
          mark = entry.current ? ICON_PICKER_ON : ICON_PICKER_OFF
          text_x = x + ICON_PICKER_PAD
          draw_text(mark, text_x, row_y, font_size, Chrome.ink)
          text_x += measure_text(mark, font_size)

          # The preview column, always reserved even when there is
          # nothing to preview: a column that collapsed for the shader
          # rows would leave two sets of labels at two different x's in
          # one list.
          if preview = entry.preview
            draw_text(preview, text_x, row_y, font_size, Chrome.ink)
          end
          text_x += ICON_PICKER_PREVIEW_W

          # Truncated against whatever the detail leaves, so a long
          # shader name shortens rather than running underneath its own
          # compile failure.
          detail_w = entry.detail.empty? ? 0 : measure_text(entry.detail, MENU_FONT_SIZE) + ICON_PICKER_PAD
          label = Footer.truncate(entry.label, {x + w - ICON_PICKER_PAD - detail_w - text_x, 0}.max) do |candidate|
            measure_text(candidate, font_size)
          end
          draw_text(label, text_x, row_y, font_size, Chrome.ink)

          next if entry.detail.empty?
          draw_text(entry.detail,
            x + w - ICON_PICKER_PAD - measure_text(entry.detail, MENU_FONT_SIZE),
            row_y + (font_size - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, icon_picker_detail_color)
        end
      end
    end
  end
end
