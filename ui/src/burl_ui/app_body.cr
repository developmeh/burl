require "raylib-cr"
require "./app"
require "./body_memo"
require "./body_tokens"

module Burl
  module UI
    # The body editor: `#update_edit_body` (every keystroke, click, drag
    # and shortcut while the body has the caret), the pixel <-> character
    # arithmetic that positions carets and resolves clicks, and
    # `#draw_body_pane` -- the editing view's caret/token rendering and
    # the dispatch into the read-only structural views. Split out of
    # `app.cr`/`app_draw.cr` on the pattern `app_rich_text.cr` set:
    # update and draw here are two halves of one pane, and keeping them
    # apart by *kind* meant reading two thousand lines of unrelated code
    # to touch either.
    #
    # What deliberately stays behind, and where:
    #   - `app.cr` keeps the ivars (`@body_editor`, `@body_note_id`,
    #     `@body_format`, `@body_scroll`, ...) in `initialize` --
    #     Crystal rejects indirect initialization -- plus
    #     `#sync_body_to_selection!` and `#flush_body!`: those are the
    #     selection/persistence lifecycle (called from `#update`,
    #     `#run_script`, `#open_database!` and `#shutdown!`), not the
    #     editor's own input handling.
    #   - `app.cr` keeps `#handle_click`, the one router deciding whether
    #     a click is a body click or a tree click, and the `"edit-body"`
    #     action in `build_actions` (the table stays whole -- the "no
    #     back door" dispatch point).
    #   - `app_structured_view.cr` holds the markdown/todo.txt layout
    #     passes `#draw_body_pane` dispatches to; `app_rich_text.cr`
    #     holds richtext's (`#richtext_lines`, `#rich_segment_runs`, the
    #     toolbar). This file only decides *which* of those runs.
    class App
      # What each `RaylibWidgets::SyntaxHighlighter` token kind is drawn
      # in. The mapping lives *here*, on the raylib side, and not in the
      # highlighter: that module is part of a shard whose whole premise
      # is zero dependencies (raylib-cr included), so it deals in
      # `Symbol` kinds and column ranges and has never heard of
      # `Raylib::Color`. `:plain` keeps the body pane's original
      # `DARKGRAY` exactly, so a note with no markdown in it renders
      # pixel-identically to before this existed -- which is what lets
      # every pre-existing golden stand unchanged.
      # A `Hash`, not a `NamedTuple`: the kind arrives as a runtime
      # `Symbol` off a token, and a named tuple can only be indexed by a
      # literal known at compile time.
      TOKEN_COLORS = {
        :heading  => Raylib::DARKBLUE,
        :emphasis => Raylib::DARKPURPLE,
        :code     => Raylib::MAROON,
        :link     => Raylib::BLUE,
        :plain    => Raylib::DARKGRAY,
      }

      # --- ticket #17: clicking a `[[link]]` ---------------------------
      #
      # **The rule: a click follows a link in the read-only body, and
      # places the caret in the editable one.** In `Mode::EditBody` a
      # left click means exactly what it has always meant (put the
      # caret here; Ctrl+click adds a second one), and Ctrl+Enter is
      # how the caret follows a link. In every mode where the body pane
      # has no caret, a click that lands on a link follows it, and a
      # click anywhere else in the pane still enters the editor as
      # before.
      #
      # It is the same condition `#draw_body_pane` already branches on
      # -- `@mode != Mode::EditBody` -- and that is the argument for it
      # over inventing a third modifier. There is one condition, not
      # two: the frame that draws a body you cannot type into is
      # exactly the frame where blue text is a button, and the frame
      # that draws a caret is exactly the frame where it is text you
      # are editing. A user never has to know which rule applies,
      # because it is the same fact the caret already tells them. A
      # modifier (Ctrl+click, Alt+click) would have been a second thing
      # to know *and* would have collided with multi-cursor's Ctrl.
      #
      # Both renderers obey it, which is the other half of the ticket:
      # the structural view hit-tests the spans it laid out
      # (`#structured_link_at`, app_structured_view.cr) and the source
      # view hit-tests through the caret arithmetic it already had
      # (`#source_link_at`) -- and `#body_link_at` picks between them
      # on the very same dispatch `#draw_body_pane` uses to pick a
      # renderer, so the view you are looking at is always the view
      # being hit-tested.
      #
      # A **dangling** link is deliberately *not* consumed: it falls
      # through to the ordinary click, which enters the editor with the
      # caret in the typo. Navigating is impossible (there is nothing
      # to navigate to) and swallowing the click would leave a piece of
      # blue text that answers a click with nothing at all -- where
      # what the user almost certainly wants, having clicked a link
      # that goes nowhere, is to fix it. The pointer says so before the
      # click: `#update_body_link_cursor` shows the hand over a link
      # that resolves and leaves the arrow over one that does not.

      # One `[[link]]` as it was actually drawn: what it points at, and
      # the rectangle its glyphs went into.
      #
      # The same record-what-you-drew contract `DrawnAttachment`
      # (app_attachments.cr) and `DrawnRow` (app_draw.cr) keep, for the
      # same purpose -- `app_manifest.cr` reports it, so a render
      # scenario can assert that the pixel it clicked is a pixel burl
      # says it drew a link on. Like both of those, it is *not* what
      # the hit test reads: a script replays its steps before the first
      # frame, so a hit test against a previous draw's record would
      # have nothing to read (see `#place_structured`).
      record DrawnLink, target : String, x : Int32, y : Int32, w : Int32, h : Int32

      # Every link the body pane drew this frame, in draw order, from
      # whichever of the two renderers ran. Declared here with a default
      # rather than in `app.cr`'s `initialize` -- Crystal accepts that
      # from any file reopening the class (`@armed_attachment` in
      # `app_attachments.cr` is the standing precedent) and this belongs
      # beside the pane that fills it.
      @drawn_body_links = [] of DrawnLink

      # Whether the pointer is currently showing the "this is a link"
      # hand, so that `Raylib.set_mouse_cursor` is called on the frames
      # the answer *changes* rather than sixty times a second.
      @body_link_cursor = false

      # --- the frame budget (tickets #33, #34) ------------------------
      #
      # Three memos over the body buffer, all keyed on its *content*
      # (see `BodyMemo` for why not a revision counter). Declared here
      # with defaults rather than in `app.cr`'s `initialize`, on the
      # same standing precedent `@drawn_body_links` above sets.
      #
      # Nothing anywhere invalidates these. That is deliberate and it is
      # the property to preserve: every one of them re-derives its own
      # validity from the buffer and from the key beside its
      # computation, so a new way to change a note body -- a block-level
      # edit, a sync merge, a second writer's reload -- is correct here
      # without knowing this file exists.
      #
      # `@body_text_memo` is the one that looks least like a cache and
      # pays for itself first: `TextEditor#text` is `@lines.join('\n')`,
      # and `#update_edit_body` alone asked for it twice per frame to
      # decide whether an edit happened. On a 60 KB note that is two
      # whole-buffer allocations per frame at idle, which is a large
      # part of the 30.4% of cycles ticket #33 measured inside `libgc`.

      # The joined body buffer. `K` is `Nil`: it depends on nothing but
      # the characters.
      @body_text_memo = BodyMemo(String, Nil).new

      # `#body_line_tokens`' whole-buffer tokenise (ticket #34). Also
      # keyless -- `SyntaxHighlighter` and `Burl::WikiLinks` are pure
      # functions of the line text, with no font, colour or pane width
      # anywhere in them.
      @body_tokens_memo = BodyMemo(Array(Array(RaylibWidgets::SyntaxHighlighter::Token)), Nil).new

      # `#structured_body_lines`' laid-out read-only view (ticket #33).
      #
      # The key is everything that pass reads *other than* the buffer,
      # and each field is there because dropping it renders a stale
      # frame rather than a slow one:
      #
      #   - `@body_format` picks the renderer outright.
      #   - `@body_note_id` because two notes can hold byte-identical
      #     bodies (two empty ones, most obviously) and only the spans
      #     below would otherwise tell them apart.
      #   - `@settings.font_size` sizes headings and every measurement.
      #   - `@body_pane_width` is the word wrap's `max_width`, so a
      #     splitter drag or a window resize relays every line.
      #   - `@rich_spans` is the whole of a richtext note's colouring,
      #     and it is remapped by `RichText.shift` on edits that leave
      #     the buffer's *lines* alone (a toolbar press changes no
      #     characters at all).
      #
      # Compared with `==` rather than by identity: `RichText.apply`/
      # `.shift` hand back fresh arrays, so identity would miss on every
      # keystroke in a richtext note for no reason, and the arrays are
      # a handful of runs.
      alias StructuredKey = {String?, Int64?, Int32, Int32, Array(RichText::Span)}
      @body_structured_memo = BodyMemo(Array(StyledLine)?, StructuredKey).new

      # Is (`px`, `py`) over the body pane *and* is there a body there to
      # click into? Both halves matter: with nothing selected there is no
      # body pane at all, and a click in that empty space must not put
      # the caret into an editor bound to no note.
      private def in_body_pane?(px : Int32, py : Int32) : Bool
        # `py < footer_y` for the same reason the other two halves are
        # here: the footer runs the full width of the window, so without
        # it a click on the save-state text would put the caret in the
        # body's last line. The right-hand bound is the same fact
        # rotated: the CONTEXT column now owns the pixels past
        # `@body_pane_width`, and without it a click on a backlink would
        # put the caret at the end of whichever body line it was level
        # with -- the pane used to run to the window's edge, so an upper
        # bound cost nothing to leave out and now costs a wrong caret.
        !@body_note_id.nil? && px >= @body_pane_x && px < @body_pane_x + @body_pane_width &&
          py >= TEXT_TOP && py < footer_y
      end

      # The `[[target]]` text under the pixel (`px`, `py`), or nil --
      # the whole of ticket #17's hit test, both renderers (see the
      # rule at the top of this file).
      #
      # `#structured_body_lines` is the same dispatch `#draw_body_pane`
      # makes, called from the one method that owns it, so "which
      # renderer is on screen" and "which renderer is being hit-tested"
      # cannot become two answers. Its nil is the plain path's yes: a
      # `plain` note, or a structural result with nothing drawable in
      # it, falls through to raw source in both places.
      private def body_link_at(px : Int32, py : Int32) : String?
        return nil unless in_body_pane?(px, py)
        if lines = structured_body_lines
          structured_link_at(lines, px, py)
        else
          source_link_at(px, py)
        end
      end

      # The source view's half: pixel -> character offset -> link,
      # reusing the caret arithmetic a click into the editor already
      # goes through (`#body_position_at`) and the offset conversion
      # `follow_link_at_caret!` already goes through
      # (`#body_offset_of`). Nothing here is new geometry, which is the
      # point -- the blue run was drawn from `Burl::WikiLinks` and is
      # now hit-tested against `Burl::WikiLinks`, so the coloured text
      # and the clickable text are the same characters by construction.
      #
      # `.on`, not `.at`: see `WikiLinks::Ref#covers?` for why a click
      # is asked a half-open question and a caret an inclusive one.
      private def source_link_at(px : Int32, py : Int32) : String?
        return nil unless pos = body_position_at(px, py)
        Burl::WikiLinks.on(body_text, body_offset_of(pos)).try(&.target)
      end

      # The body buffer as one string, joined at most once per change
      # rather than once per caller per frame.
      #
      # `TextEditor#text` is `@lines.join('\n')` and this file used to
      # call it four times a frame between `#update_edit_body`'s
      # before/after compare, the structural dispatch and this hit test
      # -- four whole-buffer allocations per frame, at idle, on a note
      # that had not changed. Everything in here that wants the buffer
      # goes through this now; `@body_editor.text` is still the truth
      # and this is still it, one `String` later.
      private def body_text : String
        @body_text_memo.get(@body_editor, nil) { |lines| lines.join('\n') }
      end

      # Follows the link under (`px`, `py`), and says whether it did.
      #
      # `false` for "nothing here to follow" *and* for a dangling link,
      # which is what makes the caller fall through to the ordinary
      # click in both cases -- see the rule at the top of this file for
      # why a dangling link is not swallowed.
      #
      # `#navigate_to!` and nothing else: it is what reveals the
      # target's ancestors, flushes the body being left, and pushes the
      # Alt+Left history. A second navigation path here would be a
      # second set of those to forget.
      private def follow_body_link_at?(px : Int32, py : Int32) : Bool
        # The editor owns the caret, so it owns the click -- the whole
        # of the gesture rule, in one line, in the one place both
        # renderers and both callers pass through.
        return false if @mode == Mode::EditBody
        return false unless target = body_link_at(px, py)
        return false unless id = @notes.resolve_title(target)
        navigate_to!(id)
        true
      end

      # The pointer's own answer to "is this blue text a button?".
      #
      # Called once per frame from `#update`. A hand over a link that
      # resolves, the ordinary arrow over everything else *including a
      # dangling one* -- which is what makes the two kinds of blue text
      # tell themselves apart before the click rather than after it,
      # and is the only discoverability this feature has that costs no
      # pixels (a golden cannot photograph a cursor; the X server draws
      # it).
      #
      # `@dangling_links`, not a `#resolve_title` query: that list is
      # already exactly "targets in this body that resolve to nothing",
      # recomputed on selection change and body flush precisely so that
      # nothing has to hit the database per frame (see
      # `#refresh_dangling_links!`). Case-insensitively, because
      # resolution is.
      #
      # It does cost a second layout pass on the frames the pointer is
      # inside the body pane -- the same pass `#draw_body_pane` already
      # runs sixty times a second on the same note-sized body -- and
      # that is deliberate rather than unnoticed: measured on this
      # machine's software-GL Xvfb, parking the pointer on a link cost
      # 38% of one core against 37% with it over the tree. A cache
      # would have to be invalidated by every edit, undo, format
      # switch, resize and font-size change, which is the "the one call
      # site nobody remembered" trade this file's neighbours already
      # refuse in the same words.
      private def update_body_link_cursor : Nil
        # Asked before the hit test, not after, so the frames that
        # cannot want a hand do not pay for the layout pass either: the
        # editor owns the click while it has the caret, and an overlay
        # owns the input while it is up, so in neither case may the
        # pointer promise a follow that will not happen. Stated as the
        # two surfaces that float over this pane rather than as a list
        # of modes that don't, so a mode added later defaults to the
        # honest answer -- it only has to declare its bounds (or be
        # Nuklear's) to be excluded.
        blocked = @mode == Mode::EditBody || @mode == Mode::ContextMenu || !modal_overlay_bounds.nil?
        target = blocked ? nil : body_link_at(Raylib.get_mouse_x, Raylib.get_mouse_y)
        wanted = (hovered = target) ? !dangling_link?(hovered) : false
        return if wanted == @body_link_cursor
        @body_link_cursor = wanted
        Raylib.set_mouse_cursor((wanted ? Raylib::MouseCursor::PointingHand : Raylib::MouseCursor::Default).value)
      end

      # Does `target` name nothing, as of the last time the dangling
      # list was recomputed? Only the cursor asks: the follow path
      # resolves for real (`Notes#resolve_title`), because a list
      # refreshed on selection change and flush can be a moment behind
      # a note created since, and being a moment behind is fine for a
      # pointer shape and not for a navigation.
      private def dangling_link?(target : String) : Bool
        @dangling_links.any? { |d| d.compare(target, case_insensitive: true).zero? }
      end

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

      # One typed character arriving somewhere -- the single place that
      # decision is made, for the real per-frame `GetCharPressed` drains
      # (`#update_edit_body`, `#update_find`) and for `#run_script`'s
      # `"type:"` alike.
      #
      # It used to be two: the script step called
      # `TextEditor#insert_char` itself, which was harmlessly identical
      # right up until "insert at the cursor" stopped being one
      # unambiguous thing. A scripted typing test that quietly only
      # ever fed one hardcoded cursor would assert nothing at all about
      # the multi-cursor path it looks like it is covering -- the exact
      # "no back door" failure `build_actions`' own comment is about,
      # arrived at from the other direction.
      #
      # Find-as-you-type made this a real *router* rather than a guarded
      # single destination, and that is why it earns being one method:
      # `"type:hello"` now reaches the query field for the same reason a
      # keyboard does, with no second script primitive and no second
      # place that has to remember what mode it is in. `Mode::Rename`
      # joined it once the rename row stopped being a raygui text box
      # (double-click rename needed the title to arrive *selected*,
      # which raygui's box cannot express) -- all three destinations are
      # now hand-drawn buffers this method owns the routing for, which is
      # what let ticket #16 give the same treatment to Ctrl+V. Modes with
      # nothing listening for characters still fall through to nothing.
      def type_char(ch : Char) : Nil
        case @mode
        when Mode::EditBody then @body_editor.insert_char(ch)
        when Mode::Find     then find_type_char(ch)
        when Mode::Rename   then rename_type_char(ch)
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
          # ...and the CONTEXT column, which is the other side the body
          # pane now has a neighbour on. Same reasoning as the tree
          # pane's: a click there means something (open an attachment,
          # press `+ add file`), so swallowing it would make reaching it
          # from the editor take two clicks, which is precisely the
          # "hidden mode" feel this click-away exists to remove. Still
          # excluded: the divider and its two gaps, which belong to
          # `Splitter`.
          handle_click(mx, my) if mx < @tree_pane_width || mx >= @context_pane_x
          return
        end

        text_before = body_text
        extending = @shift_down.call
        # Alt+Left is "go back through followed links" everywhere, not
        # only in the tree (D7, ticket #1) -- following a link from the
        # editor and then wanting back is the *common* case, and a
        # binding that only worked in the mode you were not in would be
        # the worse half of implementing it. Alt is checked here rather
        # than in the arrow line below so the two cannot both fire.
        if @alt_down.call && Raylib::KeyboardKey::Left.pressed?
          @actions["nav-back"].call
        elsif key_repeated?(Raylib::KeyboardKey::Left)
          @body_editor.move_left(extending)
        end
        @body_editor.move_right(extending) if key_repeated?(Raylib::KeyboardKey::Right)
        @body_editor.move_up(@body_wrap_columns, extending) if key_repeated?(Raylib::KeyboardKey::Up)
        @body_editor.move_down(@body_wrap_columns, extending) if key_repeated?(Raylib::KeyboardKey::Down)
        # Home/End are wrap-aware (ticket #9) and so take the same
        # `@body_wrap_columns` the vertical pair above does: in a
        # wrapped body the visual row is the row the user sees the
        # caret on, and the logical line's ends are somewhere else
        # entirely.
        @body_editor.move_home(@body_wrap_columns, extending) if Raylib::KeyboardKey::Home.pressed?
        @body_editor.move_end(@body_wrap_columns, extending) if Raylib::KeyboardKey::End.pressed?
        # `!@ctrl_down.call`, because Ctrl+Enter is D7's follow-the-link
        # binding down in the Ctrl chain below: without this guard it
        # would split the line *and* jump, leaving a stray newline in a
        # note the user has just navigated away from.
        @body_editor.insert_newline if Raylib::KeyboardKey::Enter.pressed? && !@ctrl_down.call
        # The four motions above and these two deletions all repeat while
        # held (`App#key_repeated?`, ticket #32) -- "I have to press
        # backspace repeatedly instead of holding it" is the report that
        # opened it. Enter deliberately does not: a held Enter inserting
        # twenty-five blank lines a second is nobody's gesture, and
        # unlike a motion it is destructive to the note.
        @body_editor.delete_backward if key_repeated?(Raylib::KeyboardKey::Backspace)
        @body_editor.delete_forward if key_repeated?(Raylib::KeyboardKey::Delete)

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
            # Through the table, like the other two fields' Ctrl+V
            # (ticket #16): `#paste_from_clipboard!` routes on the mode
            # and lands right back on `TextEditor#paste` for this one,
            # so the behaviour is identical and there is now exactly one
            # `"paste"` a scenario or a future keybinding can name.
            @actions["paste"].call
          elsif Raylib::KeyboardKey::Enter.pressed?
            # D7's follow-the-link (ticket #1). Bound in the editor and
            # not in tree mode, deliberately: this follows the link the
            # *caret* is inside, and a mode with no caret would have to
            # invent one (the first link in the note? the last?) to
            # answer the same keystroke. From the tree, the CONTEXT
            # column's LINKS OUT rows are the mouse-shaped way to the
            # same place.
            @actions["follow-link"].call
          elsif Raylib::KeyboardKey::D.pressed?
            # Sublime's Ctrl+D: select the word under the caret, then
            # add a caret at each further occurrence, one per press.
            @body_editor.select_next_occurrence
          elsif Raylib::KeyboardKey::S.pressed?
            # The one binding from `#update_tree`'s Ctrl block that also
            # belongs here, and the only one: Ctrl+O/Ctrl+N/Ctrl+Q all
            # abandon the note being typed into, which is not something
            # a chord pressed mid-sentence should do without asking,
            # while "save now" is exactly what someone mid-sentence
            # means by it. Same `"save"` action the menu entry and the
            # tree's own Ctrl+S dispatch -- `App#save_now!` flushes the
            # editor buffer before writing, so the keystroke saves the
            # sentence it was pressed in.
            @actions["save"].call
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
        # Through the memo as well, which makes the compare below cost a
        # join only on the frames an edit actually landed: an idle frame
        # hits, gets back the very `String` `text_before` is holding, and
        # `!=` answers on identity. A frame that typed misses once, and
        # that one join is the same one this line always did.
        text_after = body_text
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

        # Ticket #41's one hook, last so it sees the caret this frame
        # left behind: is it inside an unclosed `[[`? Everything that
        # follows from the answer -- opening, refreshing, closing the
        # dropdown -- is `app_link_picker.cr`'s, and deliberately reads
        # the caret rather than being told what was typed, so a click, an
        # arrow key and an undo reach it exactly like a keystroke does.
        sync_link_picker!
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

      # --- drawing ----------------------------------------------------

      private def draw_body_pane : Nil
        @body_lines = 0
        # Cleared here rather than in `#draw`, beside the other
        # drawn-record lists: this pane is the only thing that fills it,
        # and an early `return` below (no note selected) has to leave
        # the previous frame's links behind no more than a drawn frame
        # does.
        @drawn_body_links.clear
        # Drawn whenever a note is selected, in `Tree` mode as much as in
        # `EditBody` -- the body is a view of the selection, and gating it
        # on the edit mode is what made it a pane nobody could find. The
        # only thing the mode still decides down here is the caret.
        #
        # `app_manifest.cr`'s "body" region is gated on this same
        # `@body_note_id`, and the two have to move together: the render
        # harness fails any frame with ink outside a declared region, so
        # drawing here without declaring there breaks every scenario at
        # once.
        return unless @body_note_id

        # Item 3b: *viewing* a "markdown" or "todotxt" note draws a
        # modest structural rendering of it instead of its raw source.
        # Editing one never does -- `Mode::EditBody` falls straight
        # through to the wrapped-source path below, unchanged, and so do
        # "plain" and "richtext" in either mode. That split is the whole
        # design: there is exactly one editable representation of a note
        # (its source, through `TextEditor`), and this is a read-only
        # view drawn *from* that same buffer, never a second thing the
        # user can put a caret into. See the reversal note dated
        # 2026-08-10 in docs/design/0001-ui-overview.md for why a
        # deliberately narrow version of this is worth doing at all.
        #
        # `!= Mode::EditBody`, not `== Mode::Tree`: the body pane keeps
        # showing behind every later-landing overlay too (the right-click
        # menu, Settings, the File menu, the "Open database" browser) --
        # none of those put a caret in the body, so "not actively
        # editing" is the real condition, and `== Mode::Tree` alone missed
        # every mode added after this was written. Caught by
        # `context-menu-open`'s own golden: right-clicking a todo.txt
        # note's row selected it, and the body pane fell back to raw
        # source underneath the menu instead of showing the checkboxes.
        #
        # An empty structural result (an empty body, or one that parses
        # to nothing drawable) falls through rather than drawing zero
        # lines: the render harness asserts every declared body region
        # reports at least one wrapped line, and the plain path already
        # renders an empty body correctly.
        # `@body_format`, not `@tree.selected_row.try(&.item.format)`:
        # both name the same note for the whole of every drawn frame,
        # but only one of them is *by construction* the format of the
        # note `@body_editor` is holding (see `App#sync_body_to_selection!`,
        # where the two genuinely differ for the length of a flush).
        # Deriving it from the selection was one more place that had to
        # be kept agreeing with the buffer, which is precisely the shape
        # of bug this pane already produced once.
        if structured = structured_body_lines
          draw_structured(structured)
          return
        end

        wrapped = @body_editor.wrapped_lines(@body_wrap_columns)
        @body_lines = wrapped.size
        # One visual row per caret. The *primary* (index 0) is what the
        # viewport follows: with several carets there is no single
        # "the" cursor to keep on screen, and scrolling to whichever
        # one happens to be last in the list would yank the view around
        # every time Ctrl+D found a match further down.
        caret_rows = @body_editor.cursors.map { |c| @body_editor.visual_index_of(c.cursor, wrapped) || 0 }
        # A richtext note's colours come from its spans, not from
        # markdown tokens, so the whole tokenizer pass is skipped rather
        # than run and discarded -- and, more to the point, a stray `*`
        # in a richtext body is a literal asterisk, not emphasis.
        rich = @body_format == "richtext"
        line_tokens = rich ? [] of Array(RaylibWidgets::SyntaxHighlighter::Token) : body_line_tokens
        # The body pane drew every wrapped line unconditionally before
        # this session -- harmless with the demo seed's short bodies, a
        # real bug the moment a body actually grew past the window. Now
        # virtualised the same way the tree pane always was.
        @body_scroll.update(wrapped.size, body_visible_rows)
        @body_scroll.ensure_visible(caret_rows[0])
        wrapped.each_with_index do |wl, i|
          next if i < @body_scroll.offset || i >= @body_scroll.offset + body_visible_rows
          y = (i - @body_scroll.offset) * ROW_HEIGHT + body_text_top
          if @mode == Mode::EditBody
            # One caret per cursor, each measured against the actual
            # glyphs raylib is about to draw on the next line -- same
            # font, same size, same spacing, because both go through
            # `App#draw_text`/`#measure_text` -- not a flat px-per-char
            # guess. The UI font is proportional, and a flat divisor
            # drifted the cursor a full character or more out of
            # alignment with real text within a single short line.
            # Found by actually typing into the editor and looking at
            # the result, not by reading the math (see
            # `App#visual_column_for_pixel`, which does the same
            # measurement in the other direction for clicks). A second
            # caret computed any other way would drift against the
            # first, which is the same bug with an extra witness.
            @body_editor.cursors.each_with_index do |state, ci|
              next unless caret_rows[ci] == i
              caret_col = (state.cursor.col - wl.start_col).clamp(0, wl.text.size)
              caret_x = @body_pane_x + measure_text(wl.text[0, caret_col], @settings.font_size)
              Raylib.draw_rectangle(caret_x, y - 2, 2, ROW_HEIGHT, Raylib::BLACK)
            end
          end
          # One `draw_text` per coloured run rather than one per line --
          # markdown tokens for most notes, rich-text spans for a
          # richtext one. Both branches produce the same
          # `{from, to, colour}` shape so the placement arithmetic below
          # is written once: whatever decided the colour, a run is
          # positioned by measuring the segment's own prefix, the
          # identical call the caret above uses, so a coloured run and
          # the caret can never disagree about where a column is.
          #
          # The kind rides along as a fourth element rather than being
          # thrown away with the colour lookup (ticket #17): a `:link`
          # run is the one the pane has to *record* as well as draw,
          # and recovering "was that blue a wikilink" from a
          # `Raylib::Color` afterwards would be guessing -- rich-text
          # spans can be any colour a swatch produces, this one
          # included. Rich runs carry no kind, which is the truth: a
          # richtext body's colours come from `rich_spans`, and D7
          # colours no links in it.
          runs = if rich
                   rich_segment_runs(wl).map { |(from, to, color)| {from, to, color, nil.as(Symbol?)} }
                 else
                   token_runs(wl, line_tokens[wl.logical_row]).map do |(from, to, kind)|
                     {from, to, TOKEN_COLORS[kind]? || TOKEN_COLORS[:plain], kind.as(Symbol?)}
                   end
                 end
          runs.each do |(from, to, color, kind)|
            run_x = @body_pane_x + measure_text(wl.text[0, from], @settings.font_size)
            run_text = wl.text[from...to]
            draw_text(run_text, run_x, y, @settings.font_size, color)
            next unless kind == :link
            # Which link, asked of the one scanner rather than parsed
            # back out of the drawn text -- a soft wrap can cut
            # `[[Getting started]]` in half, and half a link parses to
            # nothing. `wl.start_col + from` is the run's column in the
            # *logical* line, which is the coordinate system
            # `#with_link_tokens` tokenized in, so the two agree by
            # construction.
            ref = Burl::WikiLinks.on(@body_editor.line(wl.logical_row), wl.start_col + from)
            next unless ref
            @drawn_body_links << DrawnLink.new(
              target: ref.target, x: run_x, y: y,
              w: measure_text(run_text, @settings.font_size), h: ROW_HEIGHT)
          end
        end

        draw_rich_toolbar if rich_toolbar_visible?
      end

      # The structural lines this frame would draw, or nil for "the
      # plain path is what is on screen".
      #
      # Lifted out of `#draw_body_pane` verbatim when a click had to
      # know which renderer it was clicking into (ticket #17). It is
      # the *decision*, not the layout: both callers get the same
      # answer to "structural or raw source", so the hit test can never
      # be resolving against a view that is not the one drawn -- the
      # `== Mode::Tree` bug this pane already produced once, in the
      # shape it would take next.
      #
      # **Memoised (ticket #33).** This method used to carry a comment
      # saying it was "cheap enough to ask twice a frame at worst", and
      # that the alternative -- caching it on an ivar -- "would be one
      # more thing that has to be invalidated whenever the buffer
      # changes". The first half stopped being true well before a note
      # gets large: measured at 89.2% of one core on a headless display
      # with a single 60 KB markdown note selected and *nothing moving*,
      # against 34.7% for the same idle frame with the demo seed, with
      # the frame pacer's idle time gone entirely. The whole buffer went
      # through `cmark_parse_inlines` sixty times a second so that
      # `#place_structured` could virtualise it down to twenty rows.
      #
      # The second half is answered rather than ignored: there is no
      # invalidation obligation here, because `BodyMemo` decides its own
      # validity from the buffer's line objects and from the key beside
      # this computation. Nothing has to remember to call anything. See
      # `@body_structured_memo`'s declaration at the top of this file
      # for why each key field is in it, and `body_memo.cr` for why the
      # key is content rather than a revision counter.
      #
      # The two callers -- the draw and ticket #17's hit test -- now get
      # back the *same array object* within a frame instead of two runs
      # of the same layout, which makes "the view you are looking at is
      # the view being hit-tested" true by identity rather than by
      # determinism.
      private def structured_body_lines : Array(StyledLine)?
        return nil if @mode == Mode::EditBody
        return nil unless @body_note_id
        key = {@body_format, @body_note_id, @settings.font_size, @body_pane_width, @rich_spans}
        @body_structured_memo.get(@body_editor, key) do
          # `body_text`, not `@body_editor.text`: the three renderers
          # want the joined buffer and the memo next door already has
          # it. Deliberately *not* the `lines` the block is handed --
          # `#richtext_lines` splits on `'\n'` again and `RichText`'s
          # offsets count the newline the split consumed, so the
          # joined string is the coordinate system the spans live in.
          text = body_text
          lines = case @body_format
                  when "markdown" then markdown_lines(text)
                  when "todotxt"  then todotxt_lines(text)
                  when "richtext" then richtext_lines(text)
                  else                 nil
                  end
          # Cached as nil, not left uncached: "this note has no
          # structural rendering" is an answer worth keeping, and an
          # empty body is exactly the case that would otherwise ask
          # cmark to parse `""` sixty times a second forever.
          (lines.nil? || lines.empty?) ? nil : lines
        end
      end

      # Tokens for every *logical* body line, in order -- memoised
      # (ticket #34), computed by `BodyTokens.for_lines`.
      #
      # The tokenising itself moved to `body_tokens.cr` unchanged, along
      # with the comment explaining why it covers the *whole* buffer and
      # must keep doing so. What is here is the part that is about this
      # pane: the buffer it reads and the fact that a frame which
      # changed nothing pays nothing.
      #
      # Ticket #34's own evidence for it being real work rather than
      # noise was PCRE2 -- 3.3% of cycles with the demo file, 9.0% with
      # the sljit JIT on a 60 KB note, with `_pcre2_valid_utf_8`
      # re-validating the same subject strings as UTF-8 on every match.
      # That is per-call overhead which disappears entirely when the
      # call does not happen, which is the only optimisation available
      # for it short of rewriting the highlighter.
      private def body_line_tokens : Array(Array(RaylibWidgets::SyntaxHighlighter::Token))
        @body_tokens_memo.get(@body_editor, nil) { |lines| BodyTokens.for_lines(lines) }
      end

      # `{from, to, kind}` runs covering one wrapped segment completely,
      # in segment-local columns, with the gaps between tokens filled in
      # as `:plain`. Complete coverage is the point: the draw loop walks
      # these instead of the segment text, so a gap would be text that
      # silently never got drawn.
      private def token_runs(wl : RaylibWidgets::TextEditor::WrappedLine,
                             tokens : Array(RaylibWidgets::SyntaxHighlighter::Token)) : Array({Int32, Int32, Symbol})
        runs = [] of {Int32, Int32, Symbol}
        seg_start = wl.start_col
        seg_end = seg_start + wl.text.size
        at = seg_start
        tokens.each do |token|
          # Tokens are line-wide; clip them to this segment, since a
          # soft wrap can cut one in half.
          next if token.end_col <= seg_start || token.start_col >= seg_end
          from = {token.start_col, seg_start}.max
          to = {token.end_col, seg_end}.min
          runs << {at - seg_start, from - seg_start, :plain} if from > at
          runs << {from - seg_start, to - seg_start, token.kind}
          at = to
        end
        runs << {at - seg_start, seg_end - seg_start, :plain} if at < seg_end
        runs
      end
    end
  end
end
