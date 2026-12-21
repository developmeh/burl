require "./app"

module Burl
  module UI
    # Actions that move around the tree and edit text: the cursor, the
    # tree's structure, undo, rename, the clipboard, the text field's and
    # the body's word and line motions. One of `#build_actions`' tables;
    # see `app_actions.cr` for how they are merged.
    class App
      private def editing_actions : Hash(String, Proc(Nil))
        verb_table({
          "up"    => -> { @tree.move_selection(-1); nil },
          "down"  => -> { @tree.move_selection(1); nil },
          "left"  => -> { @tree.move_left; nil },
          "right" => -> { @tree.move_right; nil },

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
          "create-sibling" => -> { refusing("create a note") { announce_new_links!(@ctl.create_sibling_after_selected); @tail_autosaver.edited; begin_rename! }; nil },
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
          "create-child" => -> { refusing("create a note") { announce_new_links!(@ctl.create_child_of_selected); @tail_autosaver.edited; begin_rename! }; nil },
          # Alt+Up / Alt+Down: reorder within the sibling list, leaving
          # the parent alone. Two entries rather than one taking a
          # direction, like `font-increase`/`font-decrease` (`app_actions_settings.cr`) and for
          # the same reason -- every entry in this table is
          # zero-argument, so "up" and "down" are two verbs here even
          # though they are one method with a sign underneath.
          "reorder-up"   => -> { refusing("move the note") { @tail_autosaver.edited if @ctl.reorder_selected(-1) }; nil },
          "reorder-down" => -> { refusing("move the note") { @tail_autosaver.edited if @ctl.reorder_selected(1) }; nil },
          "delete"       => -> { delete_selected_guarded!; nil },
          # Enter on a delete question (app_delete_guard.cr). Nothing unless
          # one is up, so it is never a way round the question.
          "delete-confirm" => -> { confirm_delete!; nil },
          # The Deleted section's two menu rows (app_delete_guard.cr).
          "restore-deleted" => -> { restore_selected!; nil },
          "empty-deleted"   => -> { empty_deleted_guarded!; nil },
          # #538's archive gesture. **One entry for both halves**, not an
          # `arm`/`confirm` pair -- `"dictionary-forget"` (`app_actions_pickers.cr`) makes the
          # same choice and states the reason at length: a separate
          # `"archive-arm"` would be a second way to reach the archive
          # without having drawn the question, and a scenario could then
          # photograph a note going into the Archive with no confirm ever
          # having appeared.
          #
          # It sits one row from `"delete"` in the context menu, and the
          # arm is **not** because archiving destroys more than deleting
          # does -- a claim this comment used to make and which was
          # false. `Merkle#squash_note!` is a strict subset of
          # `Merkle#gc!`, which `Database#compact!` runs unasked, so an
          # archive's undo restores what a delete's undo restores.
          #
          # The arm is for what archiving does that nothing else does:
          # it **reparents** the note into `Archive` and makes it
          # **read-only**, in one click, from a menu row one away from
          # `Delete`.
          #
          # It is **not** because Archive is harder to undo. This
          # comment said so -- "`Delete`'s recovery is Ctrl+Z and
          # `Archive`'s is a different gesture somewhere else" -- and
          # that is false: `#archive_selected` pushes an `Edit` whose
          # undo moves the note back and clears the flag, and
          # `on_archive_undone` is wired at both construction sites for
          # exactly that. **Ctrl+Z is Archive's recovery too, and it is
          # the same key.** Drag-out is the inverse in a later session;
          # Ctrl+Z is the inverse in this one, exactly as for `Delete`.
          #
          # That is the SECOND false ground this arm has had, and both
          # failed the same way: a true sentence (drag-out is an
          # inverse, and it is elsewhere) used as though it were the
          # only one. The ground that survives is the plain one above,
          # and it needs no comparison with `Delete` at all.
          # So the arm is refused for rows that cannot be archived
          # rather than only the
          # confirm.
          "archive" => -> { archive_selected!; @tail_autosaver.edited },
          "indent"  => -> { refusing("move the note") { @tail_autosaver.edited if @ctl.indent_selected }; nil },
          "outdent" => -> { refusing("move the note") { @tail_autosaver.edited if @ctl.outdent_selected }; nil },
          # #507: both of these can restore or remove a **view**, a note
          # `Notes#all` deliberately never hands the tree -- so a
          # restored one is a row that exists in the file and is drawn
          # nowhere, with no gesture in the app that recovers it. Found
          # by pressing Ctrl+Z after a view's `x`, not by reading.
          #
          # There is **no `seed_smart_views!` here**, and that is the
          # fix rather than an omission. It was here for one commit,
          # which fixed undo and redo and would have left the third face
          # of the same defect waiting: the class is "a verb changed the
          # set of notes", not "a verb was undo". It fires from
          # `EditController#refresh` now, the one place every verb in
          # that class funnels through, and `edit_controller_spec.cr`
          # counts it per verb so a verb added without it is a failing
          # example.
          # Plan 285 backlog (lane-undorefuse): a save is armed only when the
          # undo or redo ran something, and one that found nothing says so.
          "undo" => -> { clear_status!; refusing("undo") { not_while_written("Not undone") { undo_last_answer! || @ctl.undo ? @tail_autosaver.edited : say_status!(@ctl.history_dropped? ? Footer::NOTHING_TO_UNDO_DROPPED : Footer::NOTHING_TO_UNDO) } }; nil },
          "redo" => -> { clear_status!; refusing("redo") { not_while_written("Not redone") { redo_last_answer! || @ctl.redo ? @tail_autosaver.edited : say_status!(Footer::NOTHING_TO_REDO) } }; nil },

          "rename" => -> { begin_rename!; nil },
          # The other half of a rename, and the half that had no entry
          # here until a scenario needed one. Enter in the rename field
          # dispatches `#commit_rename!` directly (`#update_rename`),
          # exactly as the keyboard's other in-mode keys do; this is the
          # same verb named, so a script can finish a rename the way a
          # person does rather than by a path only the harness takes.
          #
          # `"escape"` remains the *abandon* half and is unchanged --
          # two different outcomes, two entries, rather than one entry
          # with a flag.
          "rename-commit" => -> { commit_rename! },
          # #507's saved-view query field. Actions rather than two calls
          # inside `#update_view_query_keys`, on `"rename-commit"`'s
          # precedent above and for `#handle_click`'s stated reason: the
          # real Enter and a scripted `view-query-commit` have to land in
          # the same place, or the render scenarios verify a path the
          # keyboard does not take.
          "view-query-commit" => -> { blur_view_query!(commit: true) },
          "view-query-cancel" => -> { blur_view_query!(commit: false) },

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
          "paste" => -> { paste_from_clipboard! },
          # Ctrl+C and Ctrl+X, the same routers for the same reason
          # (#188). Both were direct `TextEditor` calls in
          # `#update_edit_body` while `"select-all"` and `"paste"` next
          # to them went through this table -- so of the four clipboard
          # gestures, two were nameable by a scenario and two were not,
          # for no reason anybody had written down.
          "copy" => -> { copy_to_clipboard! },
          "cut"  => -> { cut_to_clipboard! },

          # --- the hand-built fields' caret (#188) ----------------------
          #
          # Eleven entries, and eleven rather than eleven-times-three
          # because every one of them acts on `#focused_field` -- the
          # find query, the rename row's title, or the theme editor's
          # hex, whichever mode is up. `app_text_field.cr` argues that
          # router; the short version is that a caret motion is one verb
          # whose only variable is which surface owns the caret, which
          # is exactly what `"paste"` above already says about a paste.
          #
          # They are in this table at all because the *chords* cannot
          # be: `BURL_UI_SCRIPT` never touches raylib's keyboard, so a
          # scenario can only ever reach a caret through a named verb.
          # These are those names.
          "field-left"  => -> { field_move &.move_left },
          "field-right" => -> { field_move &.move_right },
          "field-home"  => -> { field_move &.move_home },
          "field-end"   => -> { field_move &.move_end },
          # The extending halves. Two entries per direction rather than
          # one taking a flag, like `reorder-up`/`reorder-down` and for
          # the identical reason: every entry here is zero-argument, so
          # "move" and "select" are two verbs even though they are one
          # method with a boolean underneath.
          "field-select-left"  => -> { field_move &.move_left(extending: true) },
          "field-select-right" => -> { field_move &.move_right(extending: true) },
          "field-select-home"  => -> { field_move &.move_home(extending: true) },
          "field-select-end"   => -> { field_move &.move_end(extending: true) },
          "field-select-all"   => -> { field_move &.select_all },
          # The two deletions, and they are `#field_edit` rather than
          # `#field_move` because the query field's search has to re-run
          # under them -- see that method for why that is said once
          # there instead of once per verb here.
          "field-backspace" => -> { field_edit &.delete_backward },
          "field-delete"    => -> { field_edit &.delete_forward },

          # --- word-wise movement (#258) --------------------------------
          #
          # Not `field-*`, and the missing prefix is the whole point:
          # these four route on the *mode* the way `"copy"` and
          # `"paste"` above do, so one name reaches the body editor, the
          # merge editor's resolution pane, a focused table cell or
          # whichever hand-built field has the keyboard.
          # `App#move_word!` (app_text_field.cr) is that router and
          # argues the shape.
          #
          # Named at all for the same reason the eleven `field-*`
          # entries above are: `BURL_UI_SCRIPT` cannot manufacture a
          # Ctrl+Left, so a motion reachable only from a chord is a
          # motion no scenario can photograph. The chords themselves
          # were driven by hand against the real binary, which is the
          # only thing that ever could have checked them.
          "word-left"         => -> { move_word!(left: true, extending: false) },
          "word-right"        => -> { move_word!(left: false, extending: false) },
          "select-word-left"  => -> { move_word!(left: true, extending: true) },
          "select-word-right" => -> { move_word!(left: false, extending: true) },
          # Ctrl+A / Cmd+A (ticket #99). Registered unconditionally like
          # every other entry; it is the *binding* that is mode-gated,
          # exactly as the clipboard verbs are.
          #
          # A router since #188 rather than a call straight into the
          # body editor, on the same "one gesture, one entry" rule
          # `"paste"` below states at length: select-all is one verb
          # whose only variable is which surface owns the caret, and a
          # second entry per field would be a second place that has to
          # remember what mode it is in.
          "select-all" => -> { select_all_in_focus! },
          # #187's Tab and Shift+Tab in the body, named for what they do
          # to *text*. The ticket is explicit about why they are not
          # `"indent"`/`"outdent"`: those two are already in this table,
          # bound to the very same keys in `Mode::Tree`, and they
          # reparent a *note* in the outline. Mode-scoping means there
          # is no runtime conflict and never was -- but two different
          # things called "indent" one table apart is how a later reader
          # picks the wrong one, and a scenario naming `indent` would
          # look like it was about text.
          #
          # Registered unconditionally like every other entry; it is the
          # *binding* that is mode-gated, in `#update_edit_body`.
          "indent-lines"  => -> { indent_body_lines! },
          "outdent-lines" => -> { outdent_body_lines! },
          # Enter in an editor, named for the same reason as the two
          # above: a scenario cannot press a key (BUG GUIDECARET).
          "newline" => -> { insert_newline! },

          # Not a keybinding — a harness convenience, so a scenario can
          # reach a deep tree without spelling out a long path of arrow
          # presses. Still goes through the same public expand API the
          # right-arrow does.
          "expand-all" => -> {
            loop do
              collapsed = @tree.visible_rows.select { |r| r.has_children && !r.expanded }
              break if collapsed.empty?
              collapsed.each { |r| @tree.expand(r.item.id) }
            end
            nil
          },
        })
      end

      # The editors' own keys (plan 1501 slice 2c1). Each acts on whichever
      # editor has the keys -- the body, the guidance box or a remark
      # (`#input_editor`) -- and does nothing outside an editor, so one name
      # is one key in the bindings view, as `"paste"` is. A scenario can
      # name them, and a bindings view can list them. Their own table, not
      # `#editing_actions`, so neither grows past the shape gate's limit.
      private def editor_key_actions : Hash(String, Proc(Nil))
        verb_table({
          "editor-left"            => -> { editor_move!(:left, false) },
          "editor-extend-left"     => -> { editor_move!(:left, true) },
          "editor-right"           => -> { editor_move!(:right, false) },
          "editor-extend-right"    => -> { editor_move!(:right, true) },
          "editor-up"              => -> { editor_move!(:up, false) },
          "editor-extend-up"       => -> { editor_move!(:up, true) },
          "editor-down"            => -> { editor_move!(:down, false) },
          "editor-extend-down"     => -> { editor_move!(:down, true) },
          "editor-home"            => -> { editor_move!(:home, false) },
          "editor-extend-home"     => -> { editor_move!(:home, true) },
          "editor-end"             => -> { editor_move!(:end, false) },
          "editor-extend-end"      => -> { editor_move!(:end, true) },
          "editor-delete-backward" => -> { editor_delete!(backward: true) },
          "editor-delete-forward"  => -> { editor_delete!(backward: false) },
          "editor-undo"            => -> { editor_undo!(redo: false) },
          "editor-redo"            => -> { editor_undo!(redo: true) },
          "editor-select-next"     => -> { editor_select_next! },
          "editor-escape"          => -> { editor_escape! },
          "remark-commit"          => -> { commit_remark!; nil },
        })
      end
    end
  end
end
