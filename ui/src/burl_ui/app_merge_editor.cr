require "./app"

module Burl
  module UI
    # ADR-0027 (#215): the editable three-way diff a `Conflicts` row's new
    # "Edit..." button opens on the one conflict on screen -- what
    # `app_conflicts.cr`'s own module comment calls "the body editor is
    # right there" made literal, for the person who wants to see both
    # sides and the safe auto-merge before typing the answer rather than
    # picking Mine or Theirs blind.
    #
    # One-feature-one-file, the same shape `app_conflicts.cr`,
    # `app_reflow.cr`, `app_code.cr` and `app_rich_text.cr` already are:
    # this file owns `Mode::MergeEditor`'s state, its `update_merge_editor`/
    # `draw_merge_editor` pair, and the glue between `Burl::Diff3` (a
    # backend type) and `RaylibWidgets::ThreeWayMerge` (which must not
    # depend on it -- see that class's own comment for why). That glue is
    # deliberately *here* and not in the widget: converting a
    # `Burl::Diff3::Hunk`'s base-relative offsets into the widget's
    # generic `Span` shape is burl_ui's job by design, stated in
    # ADR-0027 itself.
    #
    # ## The gap this file used to fill, and no longer does
    #
    # Nothing in burl had ever walked a `ClayCR::RenderCommands` sequence
    # into raylib calls before this mode, so this file grew the
    # translator: a private `#draw_clay_commands`, generic over command
    # type and not aware it was drawing a diff view, written here because
    # this was the first surface that needed one.
    #
    # #216 filed that placement as the problem *while it was being
    # written*, and it has since moved to `clay_render.cr` --
    # `Burl::UI::ClayRender`, an executor with a real scissor **stack**
    # (raylib's `begin_scissor_mode` does not nest, so the 1:1 mapping
    # this file shipped was correct only because its three panes are
    # siblings), a `Target` interface `App` includes, a loud failure on
    # any command kind it has no translation for, and headless specs in
    # `ui/spec/clay_render_spec.cr`. `#draw_merge_editor` below now ends
    # in a single `ClayRender.execute` call, which is the whole of what a
    # surface has to write, and this file is a view again.
    #
    # ## The contract this file was written against, and now stands on
    #
    # This file was authored before its own dependencies existed. #215's
    # other half -- `Burl::Diff3.compose_partial` and
    # `Burl::Conflicts::Resolution::Edited` -- was landing on a parallel
    # branch, so the two call sites that name them
    # (`#open_merge_editor!`, `#merge_editor_confirm!`) did not compile
    # here until it merged, deliberately, the same pattern #149's
    # parallel agent wave used.
    #
    # **Both landed** -- `backend/src/burl/diff3.cr:274` and
    # `backend/src/burl/conflicts.cr:62` -- and this file has compiled
    # and shipped since. The paragraph that used to sit here still said
    # it "will not compile until that branch merges", describing a state
    # that can no longer occur, which is what #227 was filed about
    # alongside ADR-0027's Status line. The two call sites carried the
    # same claim and are corrected with it.
    #
    # The history is kept rather than deleted because it is the reason
    # this file reads the way it does -- written against an interface
    # before there was an implementation to check it against, which is
    # also why `#resolution_offsets` below says out loud that it has
    # never been diffed against `compose_partial`'s own bookkeeping.
    class App
      # The live editor, non-nil only while `Mode::MergeEditor` is open --
      # same "snapshot rather than a query per frame" reasoning
      # `app_conflicts.cr`'s `@conflicts` comment gives, one level further
      # in: this is *the* state for the one conflict currently being
      # edited, rebuilt fresh every time `#open_merge_editor!` runs.
      @merge_editor : RaylibWidgets::ThreeWayMerge?
      # Read-only, and it is what lets `merge_editor_input_spec.cr` reach
      # the pane at all (#455). Every other panel in this class already
      # exposes its state this way -- `getter mode`, `#current_conflict`,
      # `#conflict_count` -- so this is that pattern rather than a hole
      # opened for a test: nothing here can *mutate* the editor, and the
      # verbs that can are still private.
      getter merge_editor
      # The conflict `@merge_editor` was opened on -- kept alongside it
      # (rather than re-reading `current_conflict`) so a title or a
      # scalar/block distinction drawn this frame cannot disagree with
      # what the editor itself was seeded from, even though nothing in
      # `app_conflicts.cr`'s queue can move out from under an open
      # `Mode::MergeEditor` today (`resolve_current!` is the only thing
      # that reorders `@conflicts`, and this mode never calls it directly
      # -- only `#merge_editor_confirm!` does, once, on the way out).
      @merge_conflict : Burl::Conflicts::Pending?

      MERGE_MARGIN      = 16
      MERGE_PAD         = 10
      MERGE_TITLE_H     = 26
      MERGE_BUTTON_H    = 28
      MERGE_BUTTON_GAP  =  8
      MERGE_DIVIDER_W   =  6
      MERGE_BORDER      = Raylib::DARKGRAY
      MERGE_DIVIDER_BG  = Raylib::Color.new(r: 160, g: 160, b: 160, a: 255)
      MERGE_PANE_BG     = Raylib::Color.new(r: 250, g: 250, b: 250, a: 255)
      MERGE_CHANGED_FG  = Raylib::Color.new(r: 150, g: 110, b: 20, a: 255)
      MERGE_CONFLICT_FG = Raylib::Color.new(r: 196, g: 60, b: 60, a: 255)

      # Opens the editor on `current_conflict` (`app_conflicts.cr`) --
      # the row on screen in `Mode::Conflicts` right now. A no-op with
      # the queue empty or the row a note-scalar conflict: ADR-0027 is
      # explicit that scalar rows (differing title/icon/format/parent)
      # have no block to diff and stay on the plain Mine/Theirs choice,
      # so there is nothing here for this mode to open.
      def open_merge_editor! : Nil
        conflict = current_conflict || return
        return if conflict.scalar?
        # #567, and it refuses to **open** rather than failing on
        # Confirm. A row whose incoming side this build cannot read has
        # no theirs text to diff against, so every pane below would be
        # built over a placeholder -- and the Resolution pane is a text
        # box a person types into and commits. Failing at Confirm would
        # mean they had already written the reply.
        #
        # Beside `scalar?` rather than folded into it: both mean "this
        # mode has nothing to open", and they mean it for unrelated
        # reasons -- a scalar row has no block, this row has no
        # readable side.
        return if conflict.unreadable?

        base_chars = (conflict.base_text || "").chars
        mine_text = conflict.mine_text || ""
        theirs_text = conflict.theirs_text || ""
        mine_chars = mine_text.chars
        theirs_chars = theirs_text.chars

        # `nil` here means "too large to diff" (`Diff3::MAX_CHARS`/
        # `MAX_TABLE_CELLS`) -- vanishingly unlikely for one block
        # (blocks are lines, #40), but `Diff3.hunks` is honest about it
        # rather than raising, so this is too. The panes still open and
        # are still fully readable; they simply carry no provenance
        # colour on whichever side degraded, and the Resolution pane
        # falls back to mine's plain text with nothing highlighted --
        # the same "no worse than today's Mine/Theirs" floor the ADR's
        # own auto-merge promises.
        mine_hunks = Burl::Diff3.hunks(base_chars, mine_chars)
        theirs_hunks = Burl::Diff3.hunks(base_chars, theirs_chars)

        mine_spans = mine_hunks ? own_side_spans(mine_hunks) : [] of RaylibWidgets::ThreeWayMerge::Span
        theirs_spans = theirs_hunks ? own_side_spans(theirs_hunks) : [] of RaylibWidgets::ThreeWayMerge::Span

        resolution_text = mine_text
        resolution_spans = [] of RaylibWidgets::ThreeWayMerge::Span
        if mine_hunks && theirs_hunks
          # `Burl::Diff3.compose_partial` was #215's other half, landing
          # on a parallel branch while this file was written against it;
          # it landed (`backend/src/burl/diff3.cr:274`). See this file's
          # header comment.
          merged_text, _overlaps = Burl::Diff3.compose_partial(base_chars, mine_hunks, theirs_hunks)
          resolution_text = merged_text
          # `_overlaps` (the `Array(Overlap)` `compose_partial` returns)
          # is deliberately unused here: it names *which* hunk pairs
          # collided in **base** coordinates, and this view needs
          # **merged-text** coordinates to colour anything. `#resolution_offsets`
          # below recomputes that positioning itself, over `mine_hunks`/
          # `theirs_hunks` alone -- see its own comment for the ordering
          # rule it relies on `compose_partial` sharing.
          resolution_spans = resolution_offsets(mine_hunks, theirs_hunks)
        end

        _px, _py, panes_w, _panes_h = merge_editor_panes_rect
        @merge_conflict = conflict
        @merge_editor = RaylibWidgets::ThreeWayMerge.new(
          mine_text, theirs_text, resolution_text,
          mine_spans, theirs_spans, resolution_spans,
          total_width: panes_w)
        # Drain and discard the character queue on the way in, exactly
        # as `#open_find!` does and for its reason -- which became a
        # live bug the moment this pane started reading that queue
        # (#455). raylib holds typed characters until someone reads
        # them, and `Mode::Conflicts` never does (`grep -c
        # get_char_pressed app_conflicts.cr` is 0), so a letter pressed
        # over the queue -- where letters do nothing -- would still be
        # sitting there and would land in the Resolution pane on its
        # first frame. Before this ticket nothing here read the queue,
        # so nothing leaked; wiring the read is what makes this
        # necessary.
        while Raylib.get_char_pressed != 0
        end
        @mode = Mode::MergeEditor
      end

      # Confirm: writes the Resolution buffer's *current* text (not the
      # seed -- whatever the person actually left in the editor) as
      # `Resolution::Edited`, then returns to the queue exactly the way
      # `resolve_current!` already does for `Mine`/`Theirs`: closes to
      # `Mode::Tree` if that was the last row, otherwise stays on the
      # queue at the same index.
      #
      # `Burl::Conflicts::Resolution::Edited` was #215's other half and
      # has landed (`backend/src/burl/conflicts.cr:62`). See this file's
      # header comment.
      def merge_editor_confirm! : Nil
        editor = @merge_editor
        return unless editor
        resolve_current!(Burl::Conflicts::Resolution::Edited, editor.resolution.text)
        @merge_editor = nil
        @merge_conflict = nil
        # `resolve_current!` already lands on `Mode::Tree` when the queue
        # just emptied (see its own comment); this only has to cover the
        # other case, going back to the queue rather than leaving this
        # mode's stale value in place.
        @mode = Mode::Conflicts unless @conflicts.empty?
      end

      # Cancel: back to the queue, nothing written. The row this was
      # opened on is untouched -- still queued, still answerable with any
      # of the three outcomes -- which is the whole point of a Cancel
      # that is reachable at all.
      def merge_editor_cancel! : Nil
        @merge_editor = nil
        @merge_conflict = nil
        @mode = Mode::Conflicts
      end

      # Nearly the whole window, unlike `conflict_panel_bounds`'
      # deliberately small fixed box -- ADR-0027 is explicit that three
      # panes plus two dividers need both axes of the 500x300 floor this
      # app has to run at, and "budget pixels tighter" is the strategy
      # the ADR names as already having failed twice elsewhere in this
      # codebase (the resolver's own truncate-and-stack, and the context
      # pane's backlinks list). `{..., 1}.max` guards against a window
      # narrower than the margins alone, the same defensiveness every
      # other panel-bounds method here has.
      def merge_editor_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {@window_w - 2 * MERGE_MARGIN, 1}.max
        h = {content_h - 2 * MERGE_MARGIN, 1}.max
        {MERGE_MARGIN, MERGE_MARGIN, w, h}
      end

      # The panel's interior, title strip and button strip carved off --
      # what the three panes and their dividers actually get.
      def merge_editor_panes_rect : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = merge_editor_panel_bounds
        top = y + MERGE_TITLE_H + MERGE_PAD
        bottom = y + h - MERGE_PAD - MERGE_BUTTON_H - MERGE_PAD
        {x + MERGE_PAD, top, w - 2 * MERGE_PAD, {bottom - top, 1}.max}
      end

      # Button `index` (0 = Confirm, 1 = Cancel), sharing the panel's
      # bottom strip the way `app_conflicts.cr`'s pair and the file
      # browser's do.
      def merge_editor_button_bounds(index : Int32) : Raylib::Rectangle
        x, y, w, h = merge_editor_panel_bounds
        inner = w - 2 * MERGE_PAD
        bw = (inner - MERGE_BUTTON_GAP) // 2
        Raylib::Rectangle.new(
          x: (x + MERGE_PAD + index * (bw + MERGE_BUTTON_GAP)).to_f32,
          y: (y + h - MERGE_PAD - MERGE_BUTTON_H).to_f32,
          width: bw.to_f32, height: MERGE_BUTTON_H.to_f32)
      end

      private def update_merge_editor : Nil
        editor = @merge_editor
        unless editor
          # Reached with no editor only if something else changed
          # `@mode` without going through `#open_merge_editor!`/
          # `#merge_editor_cancel!` -- defensive, not expected, and the
          # honest recovery is the same the two verbs above leave things
          # in: back to the queue.
          @mode = Mode::Conflicts
          return
        end

        if Raylib::KeyboardKey::Escape.pressed?
          @actions["merge-cancel"].call
          return
        end

        px, py, pw, ph = merge_editor_panes_rect
        left_w, mid_w, _right_w = editor.pane_widths(pw, MERGE_DIVIDER_W)
        left_x = px + left_w
        right_x = left_x + MERGE_DIVIDER_W + mid_w

        # The two dividers, driven directly the way `Splitter`'s own
        # class comment expects every consumer to -- local coordinates
        # (`mx - px`), since `ThreeWayMerge` never reads a window
        # position of its own. Both are fed the same raw mouse x every
        # frame; only the one actually near its own divider (or already
        # mid-drag) does anything, `Splitter#update`'s own contract.
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        mouse_down = Raylib::MouseButton::Left.down?
        editor.left_splitter.update(mx - px, mouse_down)
        editor.right_splitter.update(mx - px, mouse_down)

        # Mouse wheel, routed to whichever pane the pointer is over --
        # the same `-(wheel * 3).to_i` convention every other scrollable
        # panel in this app already uses (`app_body.cr`, `app_find.cr`,
        # the tree). Each pane's own `Scrollbar` arbitrates this against
        # `#follow` on its own, exactly the "the mouse looks, the arrows
        # choose" rule `Scrollbar#follow`'s comment describes -- Mine and
        # Theirs never call `follow` (nothing selects a position in a
        # read-only pane), so a wheel there is simply the whole story for
        # those two.
        wheel = Raylib.get_mouse_wheel_move
        if wheel != 0 && my >= py && my < py + ph && mx >= px && mx < px + pw
          delta = -(wheel * 3).to_i
          if mx < left_x
            editor.mine_scroll.scroll(delta)
          elsif mx < right_x
            editor.theirs_scroll.scroll(delta)
          else
            editor.resolution_scroll.scroll(delta)
          end
        end

        merge_editor_keys(editor, pw)
      end

      # The Resolution pane's keyboard, lifted out of
      # `#update_merge_editor` (#455). **Extracted rather than
      # suppressed:** adding the character drain and the accel guard took
      # that method to 31 against `Metrics/CyclomaticComplexity`'s 30,
      # and it had been sitting at the ceiling before this ticket touched
      # it -- so the honest reading is that it was overdue, not that the
      # drain is too big. An exclusion would have bought one point and
      # handed the next person the same decision with less room.
      #
      # It reads better split, which is the argument that matters more
      # than the number: what stays above is the pane's *geometry* -- the
      # two dividers and the wheel, both of which need the panes rect --
      # and what is here is text input, which needs only the resolution
      # buffer and the width it wraps at.
      private def merge_editor_keys(editor : RaylibWidgets::ThreeWayMerge,
                                    pw : Int32) : Nil
        # The Resolution pane's own keyboard. Deliberately *not* routed
        # through `@actions` -- `update_edit_body` (`app_body.cr`) sets
        # this precedent already: motion and deletion are continuous
        # per-frame state, not discrete named gestures, and
        # `BURL_UI_SCRIPT` never simulates a raw arrow key. What it *does*
        # simulate -- typed characters, paste, opening/confirming/
        # cancelling this mode -- all go through named entries
        # (`#type_char`'s `Mode::MergeEditor` arm in `app_body.cr`,
        # `#paste_from_clipboard!`'s in `app.cr`, and `"conflict-edit"`/
        # `"merge-confirm"`/`"merge-cancel"` in `app_actions.cr`).
        res = editor.resolution
        _res_left_w, _res_mid_w, res_w = editor.pane_widths(pw, MERGE_DIVIDER_W)
        wrap_cols = merge_wrap_columns(res_w)
        extending = @shift_down.call
        # Ctrl+Left/Right are word-wise (#258), checked before the plain
        # motion exactly as `#update_edit_body` checks them: without the
        # guard the chord would move a word *and* a character, which
        # reads as a caret overshooting by one. Through `@actions` for
        # the two that have names -- `App#move_word!`'s
        # `Mode::MergeEditor` arm lands right back on this same `res`,
        # so the behaviour is identical and the *operation* becomes
        # something a scenario can name, which is the one half of this
        # pane's keyboard no chord can be.
        word_wise = @accel_down.call
        if key_repeated?(Raylib::KeyboardKey::Left)
          if word_wise
            @actions[extending ? "select-word-left" : "word-left"].call
          else
            res.move_left(extending)
          end
        end
        if key_repeated?(Raylib::KeyboardKey::Right)
          if word_wise
            @actions[extending ? "select-word-right" : "word-right"].call
          else
            res.move_right(extending)
          end
        end
        res.move_up(wrap_cols, extending) if key_repeated?(Raylib::KeyboardKey::Up)
        res.move_down(wrap_cols, extending) if key_repeated?(Raylib::KeyboardKey::Down)
        res.move_home(wrap_cols, extending) if Raylib::KeyboardKey::Home.pressed?
        res.move_end(wrap_cols, extending) if Raylib::KeyboardKey::End.pressed?
        # Ctrl+Enter is reserved elsewhere in this app for "follow", which
        # has no meaning here -- so unlike `update_edit_body` this needs
        # no `!@accel_down.call` guard; every Enter in this pane is a
        # plain newline.
        res.insert_newline if Raylib::KeyboardKey::Enter.pressed?
        if key_repeated?(Raylib::KeyboardKey::Backspace)
          res.delete_backward
        end
        res.delete_forward if key_repeated?(Raylib::KeyboardKey::Delete)

        # The chords, and then the characters (#455). Everything above
        # this point shipped with #215 and works; **nothing typed did**,
        # because no `get_char_pressed` drain ran in this mode -- so
        # `Resolution::Edited` could only ever carry the `Diff3` seed the
        # pane was opened with, which made it a third label on the same
        # content rather than a third option.
        #
        # `#type_char`'s `Mode::MergeEditor` arm (app_body.cr) and
        # `#paste_from_clipboard!`'s (app.cr) were both already written
        # and both already correct. This is the third time that shape has
        # been found here -- #443's `Mode::Serve` paste arm and #434b's
        # fields were the others -- and it is why the drain below is
        # written beside the chords rather than in a helper: the two
        # halves have to be visibly in the same place, because what goes
        # wrong is one of them existing without the other.
        #
        # `if @accel_down.call ... else ... end` is `#update_edit_body`'s
        # exact shape, and the guard is that file's sentence: **a chord
        # is not text.** Without it a Ctrl+V types a `v`.
        #
        # Enter, Backspace and Delete stay *outside* the branch,
        # deliberately and unchanged. The comment above Enter argues that
        # every Enter in this pane is a plain newline; folding the three
        # into the `else` would quietly reverse that and would also make
        # Ctrl+Backspace do nothing, neither of which this ticket asks
        # for.
        if @accel_down.call
          if Raylib::KeyboardKey::Z.pressed?
            extending ? res.redo : res.undo
          elsif Raylib::KeyboardKey::Y.pressed?
            # The other redo, matching `#update_edit_body`'s pair rather
            # than leaving this pane with one of the two.
            res.redo
          elsif Raylib::KeyboardKey::A.pressed?
            # Through the action table, all four of these, for the reason
            # `#update_edit_body` gives beside its own copies: a scripted
            # step cannot manufacture a keypress, so the table is the
            # only way a scenario can name the gesture, and there is
            # exactly one name for a future menu entry or keybinding to
            # bind. `RaylibWidgets::TextEditor` already had `#select_all`,
            # `#copy`, `#cut` and `#paste` -- the widget was never the
            # thing missing, it simply was not asked.
            @actions["select-all"].call
          elsif Raylib::KeyboardKey::C.pressed?
            @actions["copy"].call
          elsif Raylib::KeyboardKey::X.pressed?
            @actions["cut"].call
          elsif Raylib::KeyboardKey::V.pressed?
            @actions["paste"].call
          end
        else
          # raylib queues typed characters separately from key-press
          # events precisely so a caller can drain more than one per
          # frame; `GetCharPressed` returns 0 once the queue is empty.
          # Same loop as `#update_edit_body`, `#update_find` and
          # `#update_rename`.
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
        end
      end

      private def draw_merge_editor : Nil
        editor = @merge_editor
        conflict = @merge_conflict
        return unless editor && conflict

        x, y, w, h = merge_editor_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, MERGE_BORDER)

        title = "Editing merge conflict -- #{conflict.note_title || "(untitled)"}"
        draw_text(Footer.truncate(title, w - 2 * MERGE_PAD) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + MERGE_PAD, y + 5, MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + MERGE_TITLE_H, w - 2, MERGE_BORDER)

        px, py, pw, ph = merge_editor_panes_rect
        left_w, mid_w, right_w = editor.pane_widths(pw, MERGE_DIVIDER_W)
        row_h = merge_row_height
        wrap_left = merge_wrap_columns(left_w)
        wrap_mid = merge_wrap_columns(mid_w)
        wrap_right = merge_wrap_columns(right_w)
        visible_rows = {ph // row_h, 1}.max

        # `Scrollbar#update` before anything reads offset/max_offset this
        # frame -- the same convention `app_draw.cr#draw_tree_column`
        # follows for `@tree_scroll`.
        editor.update_scroll!(
          mine_lines: editor.mine.wrapped_lines(wrap_left).size,
          theirs_lines: editor.theirs.wrapped_lines(wrap_mid).size,
          resolution_lines: editor.resolution.wrapped_lines(wrap_right).size,
          mine_visible: visible_rows, theirs_visible: visible_rows, resolution_visible: visible_rows)

        # Keeps the caret on screen as the person types or navigates --
        # Mine/Theirs have no caret and so never call `#follow`, which is
        # exactly right: nothing selects a position in a read-only pane,
        # and the wheel (handled in `#update_merge_editor`) is the whole
        # story for those two.
        res_wrapped = editor.resolution.wrapped_lines(wrap_right)
        if idx = editor.resolution.visual_index_of(editor.resolution.cursor, res_wrapped)
          editor.resolution_scroll.follow(idx)
        end

        ClayCR::Context.open(width: pw, height: ph) do |context|
          context.measure_text do |slice, config|
            measured = measure_text(slice.to_s, config.font_size.to_i)
            LibClay::Dimensions.new(width: measured.to_f32, height: config.font_size.to_f32)
          end

          commands = ClayCR::RenderCommands.new(context.layout do
            ClayCR.element(id: "MergeEditor", width: pw, height: ph, direction: :left_to_right) do
              merge_pane_element("MergeMine", left_w, ph, editor.mine, editor.mine_scroll,
                editor.mine_row_runs, wrap_left, row_h)
              merge_divider_element("MergeLeftDivider", ph)
              merge_pane_element("MergeTheirs", mid_w, ph, editor.theirs, editor.theirs_scroll,
                editor.theirs_row_runs, wrap_mid, row_h)
              merge_divider_element("MergeRightDivider", ph)
              merge_pane_element("MergeResolution", right_w, ph, editor.resolution, editor.resolution_scroll,
                editor.resolution_row_runs, wrap_right, row_h)
            end
          end)

          # `self` is the `ClayRender::Target` -- `App` includes it in
          # `app.cr`, next to the `#draw_text`/`#measure_text` pair the
          # text arm delegates to. Nothing about this call is
          # merge-editor-shaped, which is the point of #216: the next
          # surface that renders through Clay writes this same line.
          ClayRender.execute(commands, px, py, self)
        end

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)
        @actions["merge-confirm"].call if Raygui.button(merge_editor_button_bounds(0), "Confirm") != 0
        @actions["merge-cancel"].call if Raygui.button(merge_editor_button_bounds(1), "Cancel") != 0
      end

      # One pane: a vertically-clipped column of wrapped-line rows, each
      # row one Clay element per coloured run. `clip.child_offset` is
      # `scroll`'s own offset converted to pixels
      # (`ThreeWayMerge#*_child_offset_px`, computed by the widget from
      # `row_h` this file supplies) -- the confirmed-working pattern this
      # ticket's spike verified: `ClipStartCommand`/`ClipEndCommand`
      # bracket the children, `child_offset` shifts them 1:1, the clip
      # rect stays bound to the *declared* element size, not the
      # content's.
      #
      # All wrapped lines are declared as children, not only the visible
      # slice -- Clay does not cull past a clip box on its own (this
      # ticket's briefing is explicit about that), so
      # `Burl::UI::ClayRender`'s `ClipStartCommand`/`ClipEndCommand`
      # handling is what actually keeps an off-screen row from painting,
      # the same way it would for any other clipped pane.
      private def merge_pane_element(id : String, width : Int32, height : Int32,
                                     editor_field : RaylibWidgets::TextEditor,
                                     scroll : RaylibWidgets::Scrollbar,
                                     row_runs : Array(Array({Int32, Int32, Symbol})),
                                     wrap_cols : RaylibWidgets::TextEditor::WrapSpec, row_h : Int32) : Nil
        ClayCR.element(id: id, width: width, height: height, direction: :top_to_bottom,
          background: clay_color(MERGE_PANE_BG),
          clip: LibClay::ClipElementConfig.new(vertical: true, horizontal: false,
            child_offset: LibClay::Vector2.new(x: 0.0_f32, y: (-scroll.offset * row_h).to_f32))) do
          editor_field.wrapped_lines(wrap_cols).each_with_index do |wl, i|
            ClayCR.element(id: ClayCR.id("#{id}Row", i), width: width, height: row_h,
              direction: :left_to_right) do
              runs = merge_segment_runs(row_runs[wl.logical_row]? || [] of {Int32, Int32, Symbol}, wl)
              runs.each do |(from, to, kind)|
                next if to <= from
                ClayCR.text(wl.text[from, to - from], font_size: @settings.font_size,
                  color: merge_span_color(kind))
              end
            end
          end
        end
      end

      private def merge_divider_element(id : String, height : Int32) : Nil
        ClayCR.element(id: id, width: MERGE_DIVIDER_W, height: height, background: clay_color(MERGE_DIVIDER_BG))
      end

      private def merge_span_color(kind : Symbol) : LibClay::Color
        case kind
        when :conflict then clay_color(MERGE_CONFLICT_FG)
        when :changed  then clay_color(MERGE_CHANGED_FG)
        else                clay_color(Palette.text)
        end
      end

      # One logical row's `{from, to, kind}` runs (`ThreeWayMerge#mine_row_runs`
      # and its two siblings), clipped to one wrapped *segment* of that
      # row -- the exact algorithm `app_body.cr`'s `#token_runs` already
      # runs to clip `#body_line_tokens`' per-row tokens to a soft-wrapped
      # segment, copied here rather than shared because the two operate
      # on different token shapes (a `SyntaxHighlighter::Token` there, a
      # bare tuple here) and neither file depends on the other.
      private def merge_segment_runs(row_runs : Array({Int32, Int32, Symbol}),
                                     wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Symbol})
        runs = [] of {Int32, Int32, Symbol}
        seg_start = wl.start_col
        seg_end = seg_start + wl.text.size
        at = seg_start
        row_runs.each do |(rfrom, rto, kind)|
          next if rto <= seg_start || rfrom >= seg_end
          from = {rfrom, seg_start}.max
          to = {rto, seg_end}.min
          runs << {at - seg_start, from - seg_start, :unchanged} if from > at
          runs << {from - seg_start, to - seg_start, kind}
          at = to
        end
        runs << {at - seg_start, seg_end - seg_start, :unchanged} if at < seg_end
        runs
      end

      # A real pixel-measured wrap, the same shape #209 moved the body
      # pane onto and for the same reason: an average-glyph-width divide
      # is measurably wrong for a proportional font (a row of wide
      # glyphs reaches the column count while its pixels are still short
      # of the pane edge) and is a step function of pane width, so
      # dragging a splitter either changes nothing or re-wraps every row
      # at once. Both bugs apply here exactly as they did to the body
      # pane -- these panes are splitter-resizable too.
      #
      # Simpler than `App#body_measure_with`: this pane's text carries no
      # bold ranges or markdown tokens (diff coloring only), so the
      # measure proc is `#measure_text` directly rather than a
      # token-aware closure. `@settings.font_size` alone is the cache
      # key because it is the only thing outside the segment itself that
      # `#measure_text` reads here.
      private def merge_wrap_columns(pane_width_px : Int32) : RaylibWidgets::TextEditor::WrapWidth
        RaylibWidgets::TextEditor::WrapWidth.pixels(pane_width_px, @settings.font_size,
          ->(wl : RaylibWidgets::TextEditor::WrappedLine) { measure_text(wl.text, @settings.font_size) })
      end

      private def merge_row_height : Int32
        @settings.font_size + 4
      end

      private def clay_color(c : Raylib::Color) : LibClay::Color
        ClayCR.color(c.r, c.g, c.b, c.a)
      end

      # Converts one side's `Diff3::Hunk` list (already in *base*-offset
      # coordinates) into `ThreeWayMerge::Span`s in **that side's own**
      # text's offset space -- what the Mine/Theirs panes colour by.
      #
      # `Diff3.hunks` walks left to right and never overlaps within one
      # side, so a hunk's own-side start is simply its base `start` plus
      # however much every earlier hunk on this side has already made the
      # two texts diverge in length (`delta`). No base/own alignment
      # trickier than that is needed here, because there is only one
      # side's hunks in play -- `#resolution_offsets` below is the one
      # that has to reconcile two.
      private def own_side_spans(hunks : Array(Burl::Diff3::Hunk)) : Array(RaylibWidgets::ThreeWayMerge::Span)
        spans = [] of RaylibWidgets::ThreeWayMerge::Span
        delta = 0
        hunks.each do |h|
          start = h.start + delta
          spans << RaylibWidgets::ThreeWayMerge::Span.new(start, start + h.text.size, :changed)
          delta += h.text.size - (h.stop - h.start)
        end
        spans
      end

      # Where each surviving hunk landed in `Diff3.compose_partial`'s
      # **merged** text -- what the Resolution pane colours by, `:changed`
      # for a hunk one side alone applied and `:conflict` for one that
      # collided.
      #
      # `compose_partial` hands back the merged string and the *base*-
      # offset `Overlap` pairs it could not apply cleanly -- not merged-
      # text offsets, which is what a renderer actually needs to
      # highlight anything. Rather than trust a second, independent
      # positioning scheme to agree with the one the real implementation
      # used, this re-derives the same interleave over `mine_hunks`/
      # `theirs_hunks` (which this file already computed via `Diff3.hunks`)
      # using the one ordering rule ADR-0027 pins down for both:
      # ascending base position, mine's hunk kept at any collision. Two
      # hunks (or more, on one side) that fall inside the base range one
      # larger hunk on the other side already claimed are skipped as a
      # group, via the `while` below -- the one case a naive pairwise
      # walk gets wrong.
      #
      # **Still unchecked against the real implementation.** This used to
      # say "worth a second look once `compose_partial` actually exists";
      # it exists (`backend/src/burl/diff3.cr:274`) and the comparison
      # has not been made, which is a different sentence and the true
      # one. If `compose_partial`'s own bookkeeping ever disagrees with
      # this walk about which hunks a multi-way collision swallows, the
      # consequence is a `:conflict` colour on the wrong one of two
      # overlapping candidates -- a wrong highlight, never wrong text,
      # since the merged string is `compose_partial`'s and this only
      # positions colour over it.
      private def resolution_offsets(mine_hunks : Array(Burl::Diff3::Hunk),
                                     theirs_hunks : Array(Burl::Diff3::Hunk)) : Array(RaylibWidgets::ThreeWayMerge::Span)
        spans = [] of RaylibWidgets::ThreeWayMerge::Span
        base_pos = 0
        out_pos = 0
        i = 0
        j = 0
        while i < mine_hunks.size || j < theirs_hunks.size
          m = mine_hunks[i]?
          t = theirs_hunks[j]?
          if m && t
            if m == t
              out_pos += m.start - base_pos
              spans << RaylibWidgets::ThreeWayMerge::Span.new(out_pos, out_pos + m.text.size, :changed)
              out_pos += m.text.size
              base_pos = m.stop
              i += 1
              j += 1
              next
            end
            overlapping = m.stop > t.start && t.stop > m.start
            zero_width_both = m.start == t.start && m.start == m.stop && t.start == t.stop
            if overlapping || zero_width_both
              out_pos += m.start - base_pos
              spans << RaylibWidgets::ThreeWayMerge::Span.new(out_pos, out_pos + m.text.size, :conflict)
              out_pos += m.text.size
              base_pos = m.stop
              i += 1
              j += 1
              # A wholesale mine hunk can swallow more than one small
              # theirs hunk inside its base range -- theirs' own hunks
              # never overlap each other, but several can each
              # individually overlap one larger mine hunk. Every one of
              # them lost to mine's hunk the same way the first one did;
              # skip forward past any more `theirs_hunks[j]` still inside
              # the base range mine's hunk just consumed, rather than let
              # the next iteration compute a negative unchanged-prefix
              # length against a `base_pos` that has already moved past
              # it.
              while (nt = theirs_hunks[j]?) && nt.start < base_pos
                j += 1
              end
              next
            end
          end
          take_mine = (m && t) ? ({m.start, m.stop} <= {t.start, t.stop}) : !m.nil?
          current = (take_mine ? m : t).not_nil!
          out_pos += current.start - base_pos
          spans << RaylibWidgets::ThreeWayMerge::Span.new(out_pos, out_pos + current.text.size, :changed)
          out_pos += current.text.size
          base_pos = current.stop
          take_mine ? (i += 1) : (j += 1)
        end
        spans
      end
    end
  end
end
