require "./app"

module Burl
  module UI
    # `#build_actions` and nothing else: the named-action table every
    # input path in burl resolves through. Reopens `App` on the pattern
    # `app_context_menu.cr`, `app_markdown.cr` and `app_draw.cr` set,
    # for the same reason they do -- every entry closes over `App`
    # instance state (`@tree`, `@mode`, `@body_editor`, the autosavers),
    # so a separate type would have to be handed all of it.
    #
    # **This is file organisation, not encapsulation, and the
    # distinction is worth stating plainly.** Crystal's reopened classes
    # share private methods per *type*, not per file (`app_body.cr`
    # makes the same note about `#body_hidden_runs`), so nothing here
    # became more isolated by moving: anything in `App` could call
    # `#build_actions` before and can still call it now, and every entry
    # in the table still reaches straight into the rest of the class.
    # What is actually bought is two things, both modest:
    #
    #   - **Fewer three-way conflicts.** This table is the region every
    #     ticket edits, because the architecture requires it -- adding a
    #     keypress, a menu item or a scripted step means adding an entry
    #     here. Six agents worked this repo in one session and five of
    #     them touched `app.cr`; most of those collisions were in these
    #     six hundred lines. That benefit is certain.
    #   - **A smaller `app.cr` to read.** Softer, and honestly so: a
    #     change to an action often needs the surrounding class anyway,
    #     and now needs two files open instead of one.
    #
    # Nothing else changed when this moved. Ticket #167 was move-only,
    # and its acceptance test was that all 133 render scenarios report
    # `0 pixel(s) differ` with no golden re-recorded.
    class App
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
          "create-sibling" => -> { announce_new_links!(@ctl.create_sibling_after_selected); @tail_autosaver.edited; begin_rename! },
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
          "create-child" => -> { announce_new_links!(@ctl.create_child_of_selected); @tail_autosaver.edited; begin_rename! },
          # Alt+Up / Alt+Down: reorder within the sibling list, leaving
          # the parent alone. Two entries rather than one taking a
          # direction, like `font-increase`/`font-decrease` above and for
          # the same reason -- every entry in this table is
          # zero-argument, so "up" and "down" are two verbs here even
          # though they are one method with a sign underneath.
          "reorder-up"   => -> { @ctl.reorder_selected(-1); @tail_autosaver.edited },
          "reorder-down" => -> { @ctl.reorder_selected(1); @tail_autosaver.edited },
          "delete"       => -> { @ctl.delete_selected; @tail_autosaver.edited },
          # #538's archive gesture. **One entry for both halves**, not an
          # `arm`/`confirm` pair -- `"dictionary-forget"` below makes the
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
          "indent"  => -> { @ctl.indent_selected; @tail_autosaver.edited },
          "outdent" => -> { @ctl.outdent_selected; @tail_autosaver.edited },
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
          "undo" => -> { @ctl.undo; @tail_autosaver.edited },
          "redo" => -> { @ctl.redo; @tail_autosaver.edited },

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
          "edit-body" => -> {
            sync_body_to_selection!
            if @tree.selected_row
              @mode = Mode::EditBody
              # #476: at the reading caret if there is one, else where the
              # last Escape out of the editor left it (Paul, Q-L).
              read_resume_in_editor!
            end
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
          "follow-link" => -> { follow_link_at_caret! },
          "nav-back"    => -> { navigate_back! },

          "escape" => -> {
            # #476: a reading caret with the keys is the innermost layer in
            # `Tree`, so Escape gives the keys back to the tree first and
            # does nothing else.
            if @mode == Mode::Tree && read_focus?
              read_blur!
              return
            end
            # #285: the pairs editor is a layer of its own inside
            # `EditBody`, and Escape unwinds one layer at a time -- the
            # key's own branch in `#update_edit_body` says the same of
            # extra carets. Closing it and staying in the editor is the
            # whole answer; the note is not left.
            if @mode == Mode::EditBody && todo_pairs_panel_open?
              close_todo_pairs_panel!
              return
            end
            # `SpellMenu` alongside `EditBody`: this action is the global
            # "back to the tree", and leaving the editor is leaving the
            # editor whether or not a suggestion menu happens to be open
            # over it. The menu's *own* Escape is `#update_spell_menu`'s
            # and returns to the body instead (#115).
            #
            # The menu closes *first* here, where it used to close
            # second (#289). `#close_spell_menu` puts the mode back to
            # `EditBody` -- it is the menu's own "back to the buffer" --
            # so closing it before leaving folds the two arms into one
            # condition, and it has to be that way round: leaving first
            # would have the close undo the leave. What the order buys
            # is that `#leave_body_editor!` becomes the single way out
            # of the editor for every gesture, which is what lets the
            # creation stamp (#289) live inside it rather than at each
            # of its callers.
            close_spell_menu if @mode == Mode::SpellMenu
            leave_body_editor! if @mode == Mode::EditBody
            if @mode == Mode::Settings
              @settings_menu.close
              # Leaving the panel with the dropdown still flagged open
              # would reopen it that way next time -- the flag is the
              # control's whole memory (see `@wrap_dropdown_open`), and
              # nothing else clears it. Both dropdowns, since #164:
              # either one left flagged is the same bug.
              @wrap_dropdown_open = false
              @theme_dropdown_open = false
            end
            close_file_browser! if @mode == Mode::FileBrowser
            # #434. The preview holds a report and the path it is about,
            # and neither means anything once the panel is gone -- a
            # report without its path cannot be applied and a path
            # without its report has nothing to show. Cancelling a
            # preview writes nothing, which is the whole point of there
            # being one.
            close_merge_preview! if @mode == Mode::MergePreview
            # `Mode::ThemeEditor` needs no cleanup arm either, and for
            # the reason `Mode::Find` does not: everything it holds is
            # reloaded on the way *in* (`#open_theme_editor!` reloads
            # the hex field from the selected slot), the colours are
            # already persisted and already live, and there is nothing
            # in the panel that is only true while it is open. #166.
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
            # ...and #325's quadrant drag, which is the same gesture in
            # the other pane and gets the same one line for the same
            # reason: a drag that could only ever be committed has one
            # way out of a state it can sit in, and that is not "exactly
            # one way back from every state".
            cancel_matrix_drag
            # ...and abandons an armed attachment removal, for the same
            # "exactly one way back from every state" reason: the
            # CONTEXT column's red `remove outline.md?` row is a state
            # the app can sit in, and Escape is what every other such
            # state leaves by. Unconditional rather than gated on there
            # being one, unlike `cancel_drag`'s caller in `#update_tree`
            # -- this is a two-field reset with no side effects, and
            # `Mode::Tree`'s Escape is already gated on the drag anyway.
            disarm_attachment!
            # ...and an armed archive (#538), which is the third member
            # of exactly the same family and gets the same one line for
            # the same reason: `Archive "Foo"?` is a question the tree
            # can sit in, and Escape is what every other such state
            # leaves by. Unconditional like the two above -- one field,
            # no side effects.
            #
            # This one is the most important of the three to have here,
            # and that is worth saying rather than leaving to the
            # pattern: the other two arm a removal of a word or an
            # attachment handle, and this one arms a step that reparents
            # a note and makes it read-only. Somebody who armed it by accident and
            # reached for the key every other state answers to has to
            # find it answered here.
            disarm_archive!
            # ...and an armed word removal (#252), which is the same
            # state one panel over and gets the same one line here for
            # the same reason: `forget teh?` is a question the app can
            # sit in, and Escape is what every other such state leaves
            # by. Unconditional like `#disarm_attachment!` above -- it is
            # a one-field reset with no side effects -- and it is the
            # *only* thing `Mode::Dictionary` needs on the way out, since
            # the word list and the selection are both rebuilt on the way
            # in (`#open_dictionary!`).
            disarm_dictionary!
            # Escape *in* the task list hides the reference; Escape out of
            # an overlay opened over it goes back to it (#495). The pane
            # and the keyboard move together, which `#update`'s first
            # line also guarantees.
            # Escape closes the drawer **whenever it is drawn**, and throws
            # its transient away with it (#507 AC 1 and AC 12). This line
            # used to read `close_search! if @mode == Mode::Search`, and
            # that condition was Paul's stuck strip: click the search's
            # row under SEARCHES and `#show_reference!` hands the keys to
            # the pane (`Tasks`); Escape there hides the reference and
            # leaves the mode in `Tree`, where the strip is still up and
            # nothing routes Escape to it any more -- "the search overlay
            # doesn't go away but is not responsive and I cannot clear
            # it". Reproduced as `search-escape-from-pane` before this
            # line changed. His rule is wider than that path and is the
            # one adopted: Escape closes what is *visible*, not what the
            # mode happens to be, so the test is the window's own fact
            # (`@search_open`) and `#update_tree` dispatches here on it.
            #
            # The strip closes; **the query, the chips and the transient
            # stay** (Paul, 2026-09-11). One build of this lane had Escape
            # discard them too, reading W7's "throws the whole thing
            # away" as an instruction about the keys -- it was a sentence
            # about persistence, and it reversed the argument
            # `#open_search!` makes for keeping the query across a close.
            # Two gestures, two meanings: Escape closes, the strip's `x`
            # discards (`#discard_search!`), and neither is overloaded.
            close_search! if @search_open
            hide_reference! if @mode == Mode::Tasks
            @mode = @shown ? Mode::Tasks : Mode::Tree
            nil
          },

          # Settings/fonts (this session) -- a small floating panel built
          # on `RaylibWidgets::PopupMenu`, the same widget a future
          # right-click context menu will use. `refresh_settings_menu`
          # rebuilds the entries so the "Font size: N" label reflects the
          # new value immediately rather than on next open.
          "settings" => -> {
            @mode = Mode::Settings
            refresh_settings_menu
            nil
          },
          # burl-ui(1) (#352), reset to the top every time it opens
          # rather than remembering where a previous visit scrolled to --
          # nothing here is a place scroll position should survive a
          # close the way, say, the tree's own scroll does, because
          # reopening the panel is not resuming a task in it.
          "help" => -> {
            @mode = Mode::Help
            @help_scroll = RaylibWidgets::Scrollbar.new
            nil
          },
          # #394's serve panel. Opening it never starts the server on its
          # own -- `@serve_error` is cleared here rather than left to show
          # a refusal from a session that closed and reopened the panel,
          # on `open_file_browser!`'s own "cleared on the way in" rule for
          # `@browse_error`, and `@serve_host` is deliberately left alone:
          # a session that is already serving reopens the panel *onto*
          # that state rather than resetting it, which is what "closing
          # the panel does not stop the server" (`Mode::Serve`'s own
          # comment) has to mean from this side too.
          "serve" => -> {
            @mode = Mode::Serve
            @serve_error = nil
            nil
          },
          # The three zero-argument steps a script needs to reach every
          # state of the panel without a pixel coordinate -- the same
          # reason `"font-increase"`/`"spellcheck-toggle"` exist beside
          # the controls a mouse can already reach. `#draw_serve_panel`'s
          # checkbox and buttons call these same methods, not a second
          # copy of what they do (`app_serve.cr`).
          "serve-lan-toggle"     => -> { toggle_serve_lan! },
          "serve-receive-toggle" => -> { toggle_serve_receive! },
          "serve-start"          => -> { start_serving! },
          "serve-stop"           => -> { stop_serving! },
          # The two things a click on the panel's own text does, named
          # so a scenario can reach them without a pixel coordinate --
          # `build_actions`' standing rule, and the same reason
          # `"serve-lan-toggle"` exists beside a checkbox a mouse can
          # already reach.
          "serve-copy-code" => -> { copy_serve_code! },
          "serve-open-url"  => -> { open_serve_url! },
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
          "font-increase" => -> { set_font_size!(@settings.font_size + 1) },
          "font-decrease" => -> { set_font_size!(@settings.font_size - 1) },
          # ADR-0040's "This file" section (#49): pin the current
          # effective value for the open file, or unpin it. Zero-argument
          # for the reason above -- the value is what the row shows --
          # and named per key because a scenario cannot manufacture the
          # button click any more than it can a spinner's.
          "pin-font-size"              => -> { pin_for_file!("font_size") },
          "unpin-font-size"            => -> { unpin_for_file!("font_size") },
          "pin-wrap-at"                => -> { pin_for_file!("wrap_at") },
          "unpin-wrap-at"              => -> { unpin_for_file!("wrap_at") },
          "pin-tab-size"               => -> { pin_for_file!("tab_size") },
          "unpin-tab-size"             => -> { unpin_for_file!("tab_size") },
          "pin-theme"                  => -> { pin_for_file!("theme") },
          "unpin-theme"                => -> { unpin_for_file!("theme") },
          "autosave-interval-increase" => -> {
            set_autosave_interval!(@settings.autosave_interval_seconds + 1)
          },
          "autosave-interval-decrease" => -> {
            set_autosave_interval!(@settings.autosave_interval_seconds - 1)
          },
          "save-on-close-toggle" => -> { set_save_on_close!(!@settings.save_on_close) },
          "spellcheck-toggle"    => -> { set_spellcheck!(!@settings.spellcheck) },
          # #115's menu entries. `MAX_SPELL_SUGGESTIONS` of them,
          # registered unconditionally, exactly as the recent-files list
          # registers `MAX_RECENT_PATHS` `open-recent:n` entries: the
          # *contents* vary per open, the length does not, and an action
          # table that grew and shrank would be a table nothing could
          # dispatch against by name.
          "spell-learn" => -> { learn_spell_word! },
          # The shader-trust boundary's four verbs (ADR-0023 section 5,
          # ticket #124). In the table rather than called from the
          # strip's two buttons directly, for the reason everything else
          # here is: a security decision reachable only through a mouse
          # press is a security decision no spec and no render scenario
          # can drive, and this is the last surface in the app that
          # should be exercised by a path no user takes.
          #
          # `"untrust-shaders"` had no button and no key when #124 landed
          # -- it was here because a trust boundary whose only door opens
          # one way is not a boundary, and the entry cost a line. Ticket
          # #128 gave it, and `"reoffer-shaders"` beside it, the settings
          # panel's shader row (`app_settings.cr`); which is also why
          # `"trust-shaders"` still has exactly one surface, the strip.
          # See `app_shader_offer.cr`.
          "trust-shaders"        => -> { trust_shaders! },
          "dismiss-shader-offer" => -> { dismiss_shader_offer! },
          "reoffer-shaders"      => -> { reoffer_shaders! },
          "untrust-shaders"      => -> { revoke_shaders! },
          # #525's three. Registered unconditionally like every other
          # entry; what is gated is which surface offers them.
          #
          # `accept-guidance` has exactly ONE surface -- the strip -- and
          # that is the point rather than an omission. Paul ruled that
          # expanding the section is how you read it and agreeing is a
          # separate act, and an agreement reachable from two places is
          # one somebody performs without meaning to. It is deliberately
          # NOT bound to a key either: `Enter` on a selected note would
          # accept instructions a model then follows.
          "accept-guidance"        => -> { accept_guidance! },
          "dismiss-guidance-offer" => -> { dismiss_guidance_offer! },
          # #525's `enable` pin, from the settings panel's past-prefs
          # band. The CLI verb stays -- this adds a surface rather than
          # moving one -- and both write the same `FileSettings` row
          # through `#set!`, so the pin goes through the allowlist and
          # moves the merkle root the way every other pin does. That is
          # what makes a disagreement about it drain as an ordinary
          # file-setting conflict, resolved by hand.
          "enable-guidance"  => -> { set_guidance_enabled!(true) },
          "disable-guidance" => -> { set_guidance_enabled!(false) },
          # #525: the box is shown and hidden from the CONTEXT column
          # and from nowhere else (rule 1 of the approved frames). The
          # box header's own toggle was removed with this: one box, one
          # show/hide.
          "toggle-guidance-box" => -> { toggle_guidance_box! },
          # What the strip's first press does. Its own verb rather than
          # the toggle, because it must only ever SHOW: a person
          # pressing "Show to accept" on a visible box would otherwise
          # HIDE it, and their next press -- the one they think is
          # accept -- would be the first one again.
          "show-guidance-box" => -> { show_guidance_box! },
          # #525: entering the guidance editor. Its own verb rather than
          # a second meaning for `edit-body`, because they write to
          # different tables -- and a person who meant one and got the
          # other would put a rule in a note or a note in a rule.
          "edit-guidance" => -> { enter_guidance_editor! },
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
          "wrap-at-next"  => -> { set_wrap_at_index!(@settings.wrap_at_index + 1) },
          # #164's scheme picker, in the same stepping-verb shape and
          # here for the same reason every other settings verb is: a
          # render scenario cannot manufacture the click that drives a
          # `GuiDropdownBox`, so this is how a theme gets photographed
          # at all. It is also the only way a *golden* can pick a
          # scheme, which is what keeps the default's 133 frames
          # untouched -- a theme costs one deliberate frame, not 133
          # re-recorded ones.
          "theme-next" => -> { set_theme_index!(@settings.theme_index + 1) },
          # Ticket #158's two verbs and the number the second of them
          # uses (`app_reflow.cr`). Here rather than only on the CONTEXT
          # column's buttons because *this table is the dispatch*: the
          # buttons resolve an action name like everything else, so a
          # scripted step and a click reach the identical code and an
          # input path with no entry here would be invisible to the
          # render harness by construction.
          #
          # The column is a *separate* number from `wrap-at-next` above
          # it, and that adjacency is the whole hazard: `wrap_at` moves
          # where the pane draws its soft wrap and touches nothing, while
          # `reflow-fill` rewrites the buffer. `Settings#fill_columns`
          # keeps them apart and `reflow.cr`'s header says why the fill
          # column does not even default from the view one.
          #
          # Stepping verbs, zero-argument like every other entry -- a
          # `"reflow-columns"` that took a value would need a second
          # dispatch mechanism for exactly one caller, the same call
          # `wrap-at-next` and `find-scope-next` already made.
          "reflow-unwrap"           => -> { reflow_body!(nil) },
          "reflow-fill"             => -> { reflow_body!(@settings.fill_columns_clamped) },
          "reflow-columns-increase" => -> { set_fill_columns!(@settings.fill_columns_clamped + 1) },
          "reflow-columns-decrease" => -> { set_fill_columns!(@settings.fill_columns_clamped - 1) },
          # D5's attachment threshold, in the same stepping-verb shape as
          # the autosave interval above. Here for the same reason all of
          # these are: a render scenario cannot manufacture the click that
          # drives the spinner, so this is how the value path gets
          # photographed at all.
          "attachment-threshold-increase" => -> {
            set_attachment_link_threshold_mb!(@settings.attachment_link_threshold_mb + 1)
          },
          "attachment-threshold-decrease" => -> {
            set_attachment_link_threshold_mb!(@settings.attachment_link_threshold_mb - 1)
          },
          # #187's tab width, in the same stepping-verb shape and here
          # for the same reason: a render scenario cannot manufacture
          # the click that drives the spinner, so this is how the value
          # path gets photographed at all.
          "tab-size-increase" => -> { set_tab_size!(@settings.tab_size_clamped + 1) },
          "tab-size-decrease" => -> { set_tab_size!(@settings.tab_size_clamped - 1) },
          # #324's two frame gates, given a panel row by #330 and the
          # same stepping-verb shape as everything above them.
          #
          # These are also the answer to the third of the four sites
          # #330 had to make agree about a scrolled panel -- and the
          # answer is that this one does not read the offset at all.
          # An action addresses a setting **by name**; only the mouse
          # addresses one by coordinate. So a row that has scrolled off
          # screen is still reachable from here, exactly as it always
          # was, and no amount of scrolling can make one of these write
          # a different preference than the one it names.
          "composite-frames-toggle" => -> { set_composite_frames!(!@settings.composite_frames) },
          "idle-fps-increase"       => -> { set_idle_fps!(@settings.idle_fps + 1) },
          "idle-fps-decrease"       => -> { set_idle_fps!(@settings.idle_fps - 1) },
          # The scroll itself (#330). Here rather than only on the wheel
          # and the bar for the reason every setting verb above is here:
          # a render scenario cannot manufacture a drag, so this is how
          # a *scrolled* panel gets photographed at all -- and it is how
          # the keyboard reaches a row the window is too short to show.
          #
          # Through `#scroll_settings!` rather than the ivar, so all
          # three inputs meet the same clamp: an action that stepped the
          # raw offset would be a fourth opinion about where the end of
          # the form is.
          "settings-scroll-down" => -> { scroll_settings!(1) },
          "settings-scroll-up"   => -> { scroll_settings!(-1) },
          # #261's thumbnail scale, in the same stepping-verb shape as
          # every setting above it, and here for the same reason they
          # are: a render scenario cannot manufacture the click that
          # drives a spinner.
          #
          # These two were the *only* surface until the panel row landed
          # -- `#set_image_scale_percent!` (app_settings.cr) records why
          # it waited on #256 and what closed it -- and they now meet
          # `SETTINGS_ROW_IMAGE_SCALE` at the same committing method the
          # other rows meet theirs at, which is what the entry was
          # written to cost nothing either way.
          #
          # `Settings::IMAGE_SCALE_STEP_PERCENT` rather than the 1 the
          # verbs above step by, because the range is ninety-one values
          # wide -- see that constant.
          "image-scale-increase" => -> {
            set_image_scale_percent!(@settings.image_scale_percent_clamped +
                                     Settings::IMAGE_SCALE_STEP_PERCENT)
          },
          "image-scale-decrease" => -> {
            set_image_scale_percent!(@settings.image_scale_percent_clamped -
                                     Settings::IMAGE_SCALE_STEP_PERCENT)
          },
          # Not a preference -- the dropdown's open/closed state, which
          # is the one thing about these three rows a click can change
          # without changing a value. In the table because a render
          # scenario has no other way to photograph an *open* dropdown:
          # scripted steps run before the first frame, so raygui never
          # sees the mouse press that would open it.
          "wrap-dropdown-toggle" => -> {
            @wrap_dropdown_open = !@wrap_dropdown_open if @mode == Mode::Settings
            nil
          },
          "theme-dropdown-toggle" => -> {
            @theme_dropdown_open = !@theme_dropdown_open if @mode == Mode::Settings
            nil
          },

          # --- #178's TODO section (`app_todo_context.cr`) ----------------
          #
          # The CONTEXT column's first *per-line* controls: they act on
          # the task the caret is on, which is why every one of them is a
          # no-op outside `Mode::EditBody` on a todo.txt note -- the
          # gate is `#todo_section_visible?`, asked inside each verb
          # rather than restated here, so a scripted step and a click
          # cannot disagree about when the section is live.
          #
          # A stepping verb beside the dropdown, zero-argument like every
          # other entry in this table and for the identical reason
          # `wrap-at-next` gives: a `"todo-priority"` that took a value
          # would need a second dispatch mechanism for one caller. It is
          # also the *only* way a render scenario reaches that value at
          # all -- `GuiDropdownBox` reads the real mouse inside the draw,
          # and scripted steps run before the first frame.
          "todo-priority-next" => -> { set_todo_priority_index!(todo_priority_index + 1) },
          # Not a value -- the open/closed state, which is the one thing
          # about that row a click can change without changing the task.
          # Here for exactly the reason `"wrap-dropdown-toggle"` above
          # is: a render scenario has no other way to photograph an
          # *open* dropdown.
          "todo-priority-dropdown-toggle" => -> { toggle_todo_priority_dropdown! },
          # --- #183's tag set editor --------------------------------------
          #
          # PROJECT and CONTEXT lost their dropdowns, and their `-next`
          # verbs went with them: a dropdown picks one option out of a
          # list, a task's tags are a *set*, and stepping an index
          # through `+family` -> `+burl` was precisely the one-of-many
          # gesture this ticket exists to end. A panel replaces the pair,
          # and these two open it.
          "todo-project-tags-toggle" => -> { toggle_todo_tag_panel!(TodoTagKind::Project) },
          "todo-context-tags-toggle" => -> { toggle_todo_tag_panel!(TodoTagKind::Context) },
          # Acting on a chip *by name* rather than by pixel. The panel is
          # burl's own hit test, so a scenario can and does reach a chip
          # with `click:x:y` (`tasks-chip-clicked` does exactly that for
          # #180's filter chips) -- but a click is a coordinate that
          # moves whenever a font or a column width does, and "add the
          # first tag this note offers" is the assertion, not "click
          # 88,321". There is deliberately no verb *per tag*: this
          # table's own `open-recent:n` comment says a named-index action
          # is affordable for a set that is fixed, small and statically
          # known, and a tag vocabulary that grows as people type is none
          # of the three.
          "todo-project-tag-add"    => -> { toggle_todo_first_tag!(TodoTagKind::Project, remove: false) },
          "todo-project-tag-remove" => -> { toggle_todo_first_tag!(TodoTagKind::Project, remove: true) },
          "todo-context-tag-add"    => -> { toggle_todo_first_tag!(TodoTagKind::Context, remove: false) },
          "todo-context-tag-remove" => -> { toggle_todo_first_tag!(TodoTagKind::Context, remove: true) },
          # The DUE row and #177's picker. `DatePicker` binds no keys
          # itself, on purpose -- "which physical key reaches which of
          # them is the owner's table" -- and this is that table. The
          # movement verbs are the widget's own suggested binding by
          # name; **no keyboard shortcut is attached to them**, because
          # the body editor owns every arrow, Delete and Backspace while
          # this section is on screen, and a second claimant on those
          # keys would be a mode the user cannot see they are in. So
          # interactively the calendar is a mouse control, and these
          # exist so that it is also a scriptable one.
          "todo-due-toggle"     => -> { toggle_todo_due_picker! },
          "todo-due-clear"      => -> { clear_todo_due! },
          "todo-due-today"      => -> { select_todo_due_today! },
          "todo-due-select"     => -> { select_todo_due_focused! },
          "todo-due-day-next"   => -> { move_todo_due_focus(1) },
          "todo-due-day-prev"   => -> { move_todo_due_focus(-1) },
          "todo-due-week-next"  => -> { move_todo_due_focus(7) },
          "todo-due-week-prev"  => -> { move_todo_due_focus(-7) },
          "todo-due-month-next" => -> { move_todo_due_month(1) },
          "todo-due-month-prev" => -> { move_todo_due_month(-1) },
          # --- #285's pairs editor ----------------------------------------
          #
          # The PAIRS row's panel: open/closed, the commit of what the
          # field holds, and the first chip's removal by name -- the
          # same three shapes the tag panel has, for the same reasons.
          # Typing into the field is `type:`, which reaches it through
          # `#type_char` like the find query and the hex field, and
          # editing it is the `field-*` verbs above, because the field
          # is `#focused_field`'s answer while the panel is open. Enter
          # is bound to the commit and Escape to closing, both in
          # `#update_edit_body`; neither chord is reachable from here,
          # which is why the verbs exist.
          "todo-pairs-toggle" => -> { toggle_todo_pairs_panel! },
          "todo-pairs-commit" => -> { commit_todo_pair! },
          "todo-pairs-remove" => -> { remove_todo_first_pair! },

          # #325's four quadrants, in the same panel and on the same
          # terms. One name per value rather than a `-next` stepper,
          # which is ADR-0018's own test for when a named-index action is
          # affordable -- "fixed, small, statically known" -- met by a
          # set that cannot grow: there is no way to type a fifth
          # quadrant. So a scenario asks for DELEGATE by name and cannot
          # be reading a different chip from the one it meant.
          #
          # `todo-ike-remove` beside them takes the task out of the
          # matrix. It is not the same verb as `todo-pairs-remove` above:
          # that one removes *whichever* pair is first on the line, and a
          # scenario asserting an unassignment should not have to know
          # what else the line carries.
          "todo-ike-do"       => -> { set_todo_ike_named!(Burl::Ike::DO) },
          "todo-ike-schedule" => -> { set_todo_ike_named!(Burl::Ike::SCHEDULE) },
          "todo-ike-delegate" => -> { set_todo_ike_named!(Burl::Ike::DELEGATE) },
          "todo-ike-drop"     => -> { set_todo_ike_named!(Burl::Ike::DROP) },
          "todo-ike-remove"   => -> { remove_todo_ike! },

          # --- #166's theme editor ---------------------------------------
          #
          # The door, from the settings panel's "Edit theme..." row and
          # from a scripted step. Everything below it is a verb the
          # panel's own controls also reach, which is the same "no back
          # door" rule the settings rows follow one level down at their
          # `set_*!` methods.
          "theme-editor" => -> { open_theme_editor! },
          # Moving the selection around the swatch grid, in the grid's
          # own geometry: left/right along a row, up/down between the
          # ramp (`base00`-`base07`) and the accents (`base08`-`base0F`,
          # plus `burl00` since #173). Wrapping at both ends, like every
          # other stepping verb in this table -- `theme-next` above wraps
          # through `Settings#set_theme_index!` for the same reason, and
          # a keyboard that stops dead at the last slot would make it
          # reachable only by mouse.
          "theme-slot-next" => -> { select_theme_slot!((@theme_slot + 1) % Theme::SLOT_COUNT) },
          "theme-slot-prev" => -> { select_theme_slot!((@theme_slot + Theme::SLOT_COUNT - 1) % Theme::SLOT_COUNT) },
          # Up and down are still the same call, and that is still the
          # grid rather than a copy-paste: it has exactly two rows, so
          # "the other row" is the only place either key can go. Two
          # names anyway, because the *keys* are two and a scenario
          # naming `theme-slot-down` should not have to know that this
          # particular grid makes them agree.
          #
          # What #173 changed is that "the other row" stopped being
          # `+8 % 16`. The rows are uneven now -- eight and nine -- so
          # the arithmetic lives in `App.theme_swatch_other_row` beside
          # the geometry it is about, which is where the drawing and the
          # hit test already read it from.
          "theme-slot-up"    => -> { select_theme_slot!(App.theme_swatch_other_row(@theme_slot)) },
          "theme-slot-down"  => -> { select_theme_slot!(App.theme_swatch_other_row(@theme_slot)) },
          "theme-slot-reset" => -> { reset_theme_slot! },
          "theme-reset-all"  => -> { reset_theme! },

          # Find-as-you-type (this item) -- see `app_find.cr` for the
          # panel itself. Ctrl/Cmd+F opens it (#150), as does the File
          # menu's "Find" row (#151); every other entry below is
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
          "find" => -> { open_find! },
          # Stepping verbs rather than setters, like `wrap-at-next`
          # above and for the identical reason: every entry in this
          # table is zero-argument, and a `"find-scope"` that took a
          # value would need a second dispatch mechanism for one caller.
          "find-scope-next" => -> { set_find_scope!(Find.next_scope(@find_scope)) },
          "find-up"         => -> { move_find_selection(-1) },
          "find-down"       => -> { move_find_selection(1) },
          # No `"find-backspace"`. It was here until #188 and is now
          # `"field-backspace"` above, which does the same thing to
          # whichever field has the keyboard -- a second name for one
          # verb is the parallel path this table exists to prevent, and
          # the query field was only ever the first of three to want it.
          # Enter: accept the highlighted result and go back to the tree.
          # The note is already selected and already shown -- moving the
          # highlight did that (see `#sync_find_selection!`) -- so all
          # this does is hand the keyboard back, which is why it is a
          # no-op on an empty list rather than an exit.
          "find-open" => -> {
            @mode = Mode::Tree unless @find_results.empty?
            nil
          },

          # --- #180's top-level task list -------------------------------
          #
          # The door (Ctrl/Cmd+T, and the File menu's "Tasks" row), then
          # one verb per thing the panel's own keys and clicks can do --
          # which is what makes a render scenario able to reach a filtered
          # list and a moved selection with no interactive user, the same
          # reason every other surface's verbs are here.
          "tasks" => -> { open_tasks! },
          # Stepping verbs, and here they are *forced* rather than
          # merely conventional. Every entry in this table is
          # zero-argument, so a per-tag action would have to be a name
          # like `open-recent:3` -- and the comment at the foot of this
          # method says exactly when that is affordable: when the set is
          # fixed, small and statically known. A tag vocabulary is none
          # of those; it is whatever people have typed, and it changes
          # while the app runs. So the keyboard cycles, the mouse clicks
          # a chip (or a tag inside a task row), and both land on the one
          # `#set_tasks_filter!` -- see `app_tasks.cr`.
          #
          # Two directions rather than one taking a sign, like
          # `reorder-up`/`reorder-down` and for the same reason: Tab and
          # Shift+Tab are two keys, and a vocabulary long enough to need
          # a chip row that wraps is long enough that walking backwards
          # has to be possible.
          "tasks-filter-next" => -> { step_tasks_filter!(1) },
          "tasks-filter-prev" => -> { step_tasks_filter!(-1) },
          "tasks-up"          => -> { move_tasks_selection(-1) },
          "tasks-down"        => -> { move_tasks_selection(1) },
          # Enter: go to where this task lives, with the caret on its
          # line. Not "complete it" -- this list is read-only by
          # decision, and #176 makes a task completable in the note that
          # owns the text. This is the way *to* that place, which is what
          # a read-only aggregate is for.
          "tasks-open" => -> { open_selected_task! },

          # The search drawer (#496, #499). `search` toggles the strip and
          # its keys; the rest are the drawer's controls, one named action
          # each because the kinds, the match modes and `lines` are closed
          # sets. Scope chips are the open set and have no action per chip:
          # they arrive by pointing (`search-in-note`), by typing, and
          # leave by Backspace (`search-scope-drop`) or a right-click.
          "search"            => -> { toggle_search! },
          "search-submit"     => -> { submit_search! },
          "search-focus-next" => -> { search_focus_next! },
          "search-match-next" => -> { set_search_query!(SearchDrawer.step_match(@search_query)) },
          # AC 4's other toggle. `search-match-next` keeps its name
          # rather than becoming `search-regex-*`: it still steps the
          # match mode, three scenarios already drive it, and renaming
          # it would churn them to say the same thing.
          "search-case-next" => -> { set_search_query!(SearchDrawer.toggle_case(@search_query)) },
          # #538: the one gesture in the app that opts archived notes
          # into a search. Until this existed the backend could group and
          # label them and no person could ask it to -- the capability
          # had no user.
          #
          # Named `-toggle` rather than `-next` because the field is a
          # `Bool` with no cycle to step through; `wrap-dropdown-toggle`
          # and `todo-pairs-toggle` are the precedent. An action rather
          # than only a click, so a scenario drives the real verb instead
          # of asserting arithmetic about where a chip happened to wrap.
          "search-archived-toggle" => -> { set_search_query!(SearchDrawer.toggle_archived(@search_query)) },
          # #507 AC 3's two group verbs, as actions rather than only as
          # clicks: a scripted `click:x:y` can reach a chip, but the
          # row a group occupies moves as chips wrap, so a scenario
          # that clicked coordinates would be asserting arithmetic
          # rather than the gesture.
          #
          # `+ group` leaves the new group current, so the next
          # `search-filter` adds to the row just made -- which is both
          # the gesture a person makes and what lets a scenario spell
          # two groups without computing a y.
          "search-group-add" => -> {
            groups = @search_query.groups.size
            set_search_query!(@search_query.with_group)
            @search_filter_group = groups
            nil
          },
          "search-group-join" => -> {
            set_search_query!(SearchDrawer.toggle_join(@search_query, search_filter_group))
          },
          "search-lines-next" => -> { set_search_query!(SearchDrawer.step_lines(@search_query)) },
          "search-in-note"    => -> { search_in_selected! },
          "search-scope-drop" => -> { set_search_query!(SearchDrawer.without_last_place(@search_query)) },
          "search-keep"       => -> { keep_search! },
          "search-discard"    => -> { discard_search! },
          # The filters row (#507 AC 2): `+ filter` opens the field and
          # its completion; the four keys the field owns; the last chip
          # dropped, the way `search-scope-drop` drops a scope.
          "search-filter"        => -> { open_search_filter! },
          "search-filter-accept" => -> { accept_search_filter! },
          "search-filter-cancel" => -> { close_search_filter! },
          "search-filter-up"     => -> { move_search_picker_selection(-1) },
          "search-filter-down"   => -> { move_search_picker_selection(1) },
          "search-tag-drop"      => -> { drop_last_search_tag! },

          # --- #296's reading-view filter -------------------------------
          #
          # The CONTEXT column's own toggle, and the *only* entry in this
          # table whose whole effect is on what is drawn: it writes
          # nothing, saves nothing, and touches neither the buffer nor
          # `settings.json`. See `App#toggle_completed_tasks!`.
          #
          # Its name is deliberately outside the `tasks-*` block just
          # above rather than a `tasks-hide-done` beside them: those
          # belong to #180's panel in the outline column, `tasks-filter-
          # next` there already means a *tag* filter, and one prefix over
          # two surfaces is a name collision waiting for whoever greps
          # for one and finds the other.
          TASKS_FILTER_ACTION => -> { toggle_completed_tasks! },

          # --- #325's Eisenhower matrix ----------------------------------
          #
          # One verb, beside the filter above it because it is the same
          # kind of thing -- a lens over the selected note's tasks, drawn
          # as a row of the TASKS section rather than as a surface of its
          # own. What it changes is which producer draws the body, and
          # `app_matrix.cr` argues why a view is not a format.
          #
          # It is the one entry in this table that writes a `notes`
          # column and rewrites no text, which is worth noticing rather
          # than passing over: the choice is persisted per note
          # (`notes.view`), deliberately, because a view is stickier than
          # a filter and #296's session state would forget it by lunch.
          MATRIX_VIEW_ACTION => -> { toggle_matrix_view! },
          # The view-menu button beside it (#403, #441): opens the same
          # List/Matrix/Calendar menu the tree's right-click `View:`
          # section already offers, from a control that is on screen
          # rather than a gesture nobody who has not read the source has
          # a reason to try.
          VIEW_MENU_ACTION => -> { open_view_menu_at },

          # --- #252's personal dictionary panel --------------------------
          #
          # The door (the File menu's `Dictionary (n)` row), the two
          # arrows, and the one verb that removes a word -- which is what
          # makes every state of this panel reachable by a render
          # scenario with no interactive user, the same reason every
          # other surface's verbs are here.
          "dictionary"      => -> { open_dictionary! },
          "dictionary-up"   => -> { move_dictionary_selection(-1) },
          "dictionary-down" => -> { move_dictionary_selection(1) },
          # **One entry for both halves of the gesture**, not an
          # `arm`/`confirm` pair. Delete on an unarmed row asks the
          # question and Delete on the armed one answers it, so the two
          # presses a person makes are the two dispatches a script makes
          # -- `dictionary,dictionary-forget` is the frame with the
          # question up and one more step is the frame after it. A
          # separate `"dictionary-arm"` would be a second way to reach
          # the removal without ever having drawn the question, which is
          # the state this gesture exists to make impossible.
          "dictionary-forget" => -> { forget_dictionary_word! },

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
          "link-picker-up"   => -> { move_link_picker_selection(-1) },
          "link-picker-down" => -> { move_link_picker_selection(1) },
          # Enter, and a click on a row. One entry for both, so the
          # create-on-miss path cannot be reached one way and not the
          # other.
          "link-picker-accept" => -> { accept_link_picker! },
          # Escape. Its own entry rather than a branch inside `"escape"`:
          # that action flushes the body and hands the keyboard back to
          # the tree, and dismissing a suggestion list should do neither
          # -- the caret stays exactly where it is, mid-sentence, with the
          # `[[` still typed.
          "link-picker-dismiss" => -> { dismiss_link_picker! },

          # File menu (this session) -- see `app_file_menu.cr` for the
          # panel itself, and for why F10 opens it. Every entry in the
          # dropdown dispatches through this same table by name, exactly
          # as the settings panel's entries do, so "click File > Quit"
          # and the scripted `"quit"` step are the same code path rather
          # than two that have to be kept agreeing.
          "file-menu" => -> { open_menu_with(file_menu_entries) },
          # "Open recent >" -- replaces the dropdown's contents with the
          # remembered databases (ticket #11). See `open_recent_menu!`
          # (`app_file_menu.cr`) for why that is the same panel rather
          # than a second one.
          "open-recent" => -> { open_recent_menu! },
          # "More >" -- the rows that did not fit above the footer
          # (#191), on exactly the row above's terms: the same panel with
          # other rows in it, dispatched by name like every other entry.
          # Registered unconditionally even though the row that reaches
          # it is only drawn when a window is too short to hold the whole
          # menu, because `#update_file_menu` *raises* on an entry naming
          # an action this table does not have -- an entry whose action
          # exists only at some window sizes would be a crash at the
          # others.
          "file-menu-more" => -> { open_menu_overflow! },
          # The five entries that lead to the file browser. Each closes
          # the dropdown and opens the one panel with a different purpose
          # (`app_file_menu.cr`'s `BrowsePurpose`); nothing else about
          # them differs, which is the point of there being one panel.
          "open-database" => -> {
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
          "new-empty-database" => -> {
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
          "new-database" => -> {
            @file_menu.close
            open_file_browser!(BrowsePurpose::NewDatabase)
            nil
          },
          # "Save as...": give this session a file and keep working in
          # it. `"save-copy"` used to sit directly below, snapshotting
          # and leaving the session where it was; #196 folded it in here,
          # because the only thing separating them was which file you
          # edited next, and the menu was a row over budget (#191).
          "save-as" => -> {
            @file_menu.close
            open_file_browser!(BrowsePurpose::SaveAs)
            nil
          },
          # The other end of "Save as..." (#149): that one writes a copy
          # to work on elsewhere, this one drains such a copy back in.
          # They sit next to each other in the menu for that reason and
          # not merely because both mention a file -- a copy burl wrote
          # is stamped with a lineage and a fork point (`stamp_fork!`),
          # and this is the only thing that reads that stamp.
          "import-copy" => -> {
            @file_menu.close
            open_file_browser!(BrowsePurpose::ImportCopy)
            nil
          },
          # "Resolve conflicts (n)" (#230). `#open_conflicts!` has been
          # here since #149 with exactly one caller -- `#import_copy!`, on
          # the frame a conflicted drain landed -- so a queue that was not
          # answered right then survived into the next session with
          # nothing in the UI able to open it. This is the entry that
          # method's own comment was written waiting for, which is why the
          # empty case needed no new code: it already closes straight back
          # to the tree.
          #
          # `@file_menu.close` like every row above it, even though
          # `#update_file_menu` closes before dispatching -- `BURL_UI_SCRIPT`
          # reaches this table directly, and would otherwise leave a menu
          # still marked open underneath the resolver.
          # #434's one new verb: apply what the preview showed. Named
          # rather than inline for the reason every other panel control
          # here is -- the Apply button calls this action, not a second
          # copy of what it does, so a `BURL_UI_SCRIPT` scenario can
          # reach the applied state without a pixel coordinate and the
          # render harness can screenshot each step.
          #
          # Cancelling has no verb of its own: `"escape"` already closes
          # every other overlay and now clears this one, which is the
          # "exactly one way back from every state" rule the whole mode
          # table follows.
          "merge-preview-apply" => -> { apply_merge_preview!; nil },
          # #434's Pull flow. Four verbs because the panel has three
          # stages and a field router, and every one of them is named
          # for `build_actions`' own rule: a control reachable only by a
          # direct call is a control no render scenario can reach.
          "pull-focus-next"   => -> { @pull_focus = @pull_focus == "url" ? "code" : "url"; nil },
          "pull-check"        => -> { pull_check!; nil },
          "pull-fetch"        => -> { pull_fetch!; nil },
          "resolve-conflicts" => -> {
            @file_menu.close
            open_conflicts!
            nil
          },
          # The resolver's four verbs (#149). Named actions rather than
          # inline key handling for the reason every other panel here has
          # them: `BURL_UI_SCRIPT` drives this table directly, so a
          # scenario can queue a drain and answer its conflicts without a
          # window manager -- and the render harness can screenshot each
          # step.
          #
          # Wrapping, like the theme editor's slots and for the same
          # argument: a queue of two that stops dead at the second is a
          # queue you have to walk backwards out of.
          "conflict-next" => -> {
            @conflict_index = (@conflict_index + 1) % {conflict_count, 1}.max
            nil
          },
          "conflict-prev" => -> {
            @conflict_index = (@conflict_index + {conflict_count, 1}.max - 1) % {conflict_count, 1}.max
            nil
          },
          "conflict-keep-mine" => -> {
            resolve_current!(Burl::Conflicts::Resolution::Mine)
            nil
          },
          "conflict-take-theirs" => -> {
            resolve_current!(Burl::Conflicts::Resolution::Theirs)
            nil
          },
          # ADR-0027 (#215): the third outcome, alongside the two above
          # rather than instead of them -- "allow me to editorialize the
          # merge," not "replace the fast path." Opens the three-way diff
          # on whatever `current_conflict` is right now; a no-op on a
          # note-scalar row or an empty queue, both of which
          # `#open_merge_editor!` checks itself so this entry does not
          # have to duplicate the guard the button/key already made.
          "conflict-edit" => -> {
            open_merge_editor!
            nil
          },
          # The Resolution pane's own two verbs. Named rather than folded
          # into `"escape"`/`"conflict-*"`, because `BURL_UI_SCRIPT` needs
          # to reach "commit this edit" and "commit is a resolution, not
          # a mode change" is exactly the distinction `"escape"`'s single
          # meaning (leave, discard nothing in particular) cannot make.
          "merge-confirm" => -> {
            merge_editor_confirm!
            nil
          },
          # Back to the conflict queue with nothing written -- the
          # editor's own Escape and its Cancel button both call this by
          # name (see `update_merge_editor`), so a script can back out of
          # an edit the same way a person does.
          "merge-cancel" => -> {
            merge_editor_cancel!
            nil
          },
          "export-sql" => -> {
            @file_menu.close
            open_file_browser!(BrowsePurpose::ExportSql)
            nil
          },
          "export-markdown" => -> {
            @file_menu.close
            open_file_browser!(BrowsePurpose::ExportMarkdown)
            nil
          },
          # D8 (ticket #6): the same browser again, writing a directory
          # of linked HTML pages instead of one of markdown files.
          "export-html" => -> {
            @file_menu.close
            open_file_browser!(BrowsePurpose::ExportHtml)
            nil
          },
          # #336, ADR-0037: the same browser again, writing a `.burl`
          # that keeps every attachment's handle and leaves its bytes.
          # `Database#publish_stripped_snapshot_to` and `burl-backend
          # snapshot --without-attachments=true` have existed since #333
          # with nothing in `ui/` able to reach either.
          #
          # Identical in shape to the three rows above it, which is the
          # point: the difference between this export and those is
          # entirely in what the panel says and what the footer says
          # afterwards, and none of it belongs in the dispatch table.
          "export-stripped" => -> {
            @file_menu.close
            open_file_browser!(BrowsePurpose::ExportStripped)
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
          "add-attachment" => -> {
            open_file_browser!(BrowsePurpose::AttachFile) if @body_note_id
            nil
          },
          # "Save" / Ctrl+S. One entry, two callers, no second save path
          # -- see `#save_now!` for why this one does not go through
          # `#update`'s announce-then-write delay.
          "save" => -> {
            @file_menu.close
            save_now!
          },
          # Sets a flag the frame loop reads; it does *not* call
          # `Raylib.close_window` (see `quit_requested?`). The actual
          # flush/save/close is `#shutdown!`, which runs once after the
          # loop for every way of leaving it -- so quitting from the menu
          # and closing the window with the title bar's X save exactly the
          # same amount.
          "quit" => -> {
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
          # **Presses, not applications** (#101, #102). These four used to
          # pass `true` and nothing else, which is complaint 3 of
          # ADR-0020 -- no action could turn a style off -- and the
          # reason `grep -rn 'bold: false' ui/src` returned nothing while
          # `RichText.apply` had handled an explicit `false` all along.
          # Each now asks what the text already says and sends the
          # opposite, and each queues at the caret when there is no
          # selection instead of doing nothing.
          "rich-bold"       => -> { rich_press_bold },
          "rich-italic"     => -> { rich_press_italic },
          "rich-color-red"  => -> { rich_press_color(RICH_RED) },
          "rich-color-blue" => -> { rich_press_color(RICH_BLUE) },

          # Ticket #154: the selected note's `burl-mcp` reference onto
          # the system clipboard. Right-click menu only, like the four
          # format entries below and for the same reason -- a chord for
          # it would need a free key and a decision about what it means
          # while the caret is in the body, and neither has been asked
          # for. Being in this table is what makes that a one-line
          # change later, and what makes the entry scriptable today:
          # `context-menu-copy-reference` in scenarios.tsv drives this
          # name and then pastes the result back to prove what it wrote.
          "copy-note-ref" => -> { copy_selected_note_ref! },

          # #481's other branch, and the row that opens the branch.
          #
          # `copy-note-ref` keeps its name and its behaviour rather than
          # becoming `copy-note-ref-info`: it is what
          # `context-menu-copy-reference` drives, it is what the row did
          # before there was a submenu, and renaming it would have
          # rewritten a scenario to prove the same thing about the same
          # code. The submenu's `as info` row dispatches this exact
          # name.
          #
          # `copy-ref-submenu` is in this table for the reason the
          # comment above gives about `copy-note-ref` -- being here is
          # what makes it scriptable -- and it is the one entry whose
          # effect is to leave a menu *open*. That is why
          # `#update_context_menu` intercepts it before its
          # unconditional close rather than letting it arrive here on
          # the click path; a scenario reaches it through this name, a
          # person reaches it through the row, and both end in
          # `#open_copy_ref_submenu!`.
          "copy-note-ref-link" => -> { copy_selected_note_link! },
          "copy-ref-submenu"   => -> { open_copy_ref_submenu! },

          # #457. The footer's marked-line count is a click target now,
          # and this is where the gesture resolves: `#handle_click`
          # dispatches this *name* rather than calling the method, so a
          # scenario reaches the same code without aiming at a
          # rectangle whose x depends on how wide the filename is. That
          # is #464's bug in the one place it would have been easiest to
          # write.
          "goto-next-marked-line" => -> { goto_next_marked_line! },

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
          "set-format-plain"    => -> { set_selected_format!("plain") },
          "set-format-markdown" => -> { set_selected_format!("markdown") },
          "set-format-todotxt"  => -> { set_selected_format!("todotxt") },
          "set-format-richtext" => -> { set_selected_format!("richtext") },
          "set-format-code"     => -> { set_selected_format!("code") },

          # --- #374's views, beside the formats above them ---------------
          #
          # `App.view_action`'s names, which is what the right-click
          # menu's `View:` entries build too, so the menu cannot name an
          # action this table does not have. Zero-argument like the
          # formats, and for the same reason: "draw this note as a
          # calendar" and "draw it as a list" are two verbs.
          #
          # Through `#set_note_view!` rather than `#set_selected_view!`
          # directly, which is the "no back door" rule doing real work
          # here: the menu offers this section only over a todotxt note,
          # so a named action must not be able to put a `view` on a
          # markdown one. #325's `toggle-matrix-view` needs no such
          # wrapper because its own gate is the button's visibility, and
          # it is already `#matrix_view_visible?`.
          #
          # No keyboard bindings, on `#set_selected_format!`'s argument:
          # the menu is this feature's stated surface, and three more
          # chords would need three free keys and a decision about what
          # they mean while the caret is in the body.
          App.view_action(nil)           => -> { set_note_view!(nil) },
          App.view_action(MATRIX_VIEW)   => -> { set_note_view!(MATRIX_VIEW) },
          App.view_action(CALENDAR_VIEW) => -> { set_note_view!(CALENDAR_VIEW) },

          # --- #494's per-section row bounds ----------------------------
          #
          # `App.section_rows_action`'s names, which is what the section
          # header's menu builds its entries from -- so the menu cannot
          # name an action this table does not have. Zero-argument like
          # the views above them, and the section they act on is
          # `@pending_section_rows_id` rather than a parameter, which is
          # the tree menu's own shape: its entries say `Delete`, not
          # `delete note 7`.
          #
          # That is also the "no back door" rule doing real work.
          # Dispatched from anywhere other than the open menu -- a script
          # step, a future chord -- the pending id is nil and
          # `#set_section_rows!` does nothing, so a named action cannot
          # reach a section nobody pointed at.
          #
          # No keyboard bindings, on `#set_selected_format!`'s argument:
          # the header menu and the settings panel are this feature's two
          # stated surfaces, and §14 Q5 asked for exactly those two.
          App.section_rows_action(5)   => -> { set_section_rows!(5) },
          App.section_rows_action(10)  => -> { set_section_rows!(10) },
          App.section_rows_action(20)  => -> { set_section_rows!(20) },
          App.section_rows_action(nil) => -> { set_section_rows!(nil) },

          # The icon picker (ADR-0023 §4, ticket #123) -- the surface that
          # finally writes `notes.icon`. See `app_icon_picker.cr`.
          #
          # `"icon"` *does* open it, unlike the wikilink dropdown which
          # deliberately has no opening action: that list has no trigger
          # (it is a fact about the text under the caret), where this one
          # is opened by a deliberate act and is otherwise unreachable. It
          # is what the context menu's `"Icon..."` entry dispatches, and
          # it is how a render scenario or a spec would reach the panel at
          # all.
          "icon"             => -> { open_icon_picker! },
          "icon-picker-up"   => -> { move_icon_picker_selection(-1) },
          "icon-picker-down" => -> { move_icon_picker_selection(1) },
          # Enter, and a click on a row. One entry for both, so the write
          # cannot be reached one way and not the other -- the same rule
          # `"link-picker-accept"` follows for its create-on-miss path.
          "icon-picker-accept" => -> { accept_icon_picker! },
          # Escape, and a click away. Its own entry rather than a branch
          # inside `"escape"`: this mode has nothing to land, and folding
          # it in would grow that action another mode's worth of
          # special-casing for no behaviour.
          "icon-picker-dismiss" => -> { close_icon_picker! },

          # Ticket #160's EXTENSION control (`app_code.cr`), one entry per
          # offered profile plus the one that clears it.
          #
          # The keys go through `App.extension_action` rather than being
          # spelled out, which is the same discipline
          # `App.format_action` imposes one line up and for the same
          # reason: the buttons are built by calling it too, so the name
          # a click produces and the name this table answers to cannot
          # drift apart. Spelling them here would make that a thing to
          # keep in step by hand.
          #
          # In this table at all for the reason every other surface's
          # verbs are: an input path with no entry here is invisible to
          # the render harness by construction, and being here is what
          # lets a scenario reach a code note's extension with no mouse.
          #
          # No keyboard bindings, on `#set_selected_format!`'s own
          # argument: the CONTEXT control is this feature's stated
          # surface, and six more chords would need six free keys and a
          # decision about what they mean while the caret is in the body.
          App.extension_action(".cr")  => -> { set_selected_extension!(".cr") },
          App.extension_action(".py")  => -> { set_selected_extension!(".py") },
          App.extension_action(".sql") => -> { set_selected_extension!(".sql") },
          App.extension_action(".nix") => -> { set_selected_extension!(".nix") },
          App.extension_action(".sh")  => -> { set_selected_extension!(".sh") },
          EXTENSION_NONE_ACTION        => -> { set_selected_extension!(nil) },

          # The file browser's own verbs. Keyboard (arrows/Enter in
          # `update_file_browser`), a double-click on a row, the panel's
          # two buttons, and a scripted step all go through these three
          # rather than each poking `FileBrowser` directly.
          "browse-up"   => -> { @file_browser.try(&.move_selection(-1)); nil },
          "browse-down" => -> { @file_browser.try(&.move_selection(1)); nil },
          "browse-open" => -> { activate_browser_selection; nil },
          # ...and the verb the other four purposes confirm with: write
          # the new database/copy/export into the directory on screen.
          # Separate from `"browse-open"` because they are separate
          # gestures (Enter walks into a folder, Ctrl+Enter or the button
          # writes) -- and because being a named action is what lets a
          # render scenario reach the written state at all, the same
          # reason every other entry here is one.
          "browse-confirm" => -> { confirm_browse_destination; nil },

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
        }

        # "Open recent" (ticket #11), one entry per row the recent menu
        # can draw. `Settings::MAX_RECENT_PATHS` of them, registered up
        # front whether or not that many databases have been opened
        # yet -- the table is built once in `#initialize` and the list
        # grows while the app runs.
        #
        # ## Why these are named actions, and why `open-attachment:n`
        # ## became one too (#87)
        #
        # Both are "do the thing at index n" and the table holds only
        # zero-argument entries, so both faced the same choice.
        # `open-attachment:n` used to answer it by staying *out* of
        # `@actions` and living in `#run_script`, on the grounds that the
        # CONTEXT column's rows are hit-tested by pixel, so nothing but a
        # script ever named one.
        #
        # That premise expired the day an inline image had to be
        # clickable. A thumbnail is drawn from a note body, and a span
        # says what it does when clicked by carrying an action *name*
        # (`StyledSpan#action`) -- so something in the UI now names this,
        # and the argument above stops applying. It is registered below
        # like every other indexed family, and the special case in
        # `app_script.cr` is gone: an index-taking step and an indexed
        # family of names are the same thing written twice, and the
        # second copy was the one nothing but a script could reach.
        #
        # The bound moved with it. `MAX_ATTACHMENT_OPENS` (app_images.cr)
        # is a number somebody chose, exactly as `MAX_TODO_TOGGLES` is,
        # which is the cost of taking this route rather than the other
        # one -- and it is the cost the paragraph below was already
        # weighing for the recent list.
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
          actions["open-recent:#{i}"] = -> { open_recent!(i); nil }
        end

        # #115's suggestion entries, on exactly the pattern above and
        # bounded the same way -- `MAX_SPELL_SUGGESTIONS` names, whatever
        # hunspell happens to return for a given word.
        MAX_SPELL_SUGGESTIONS.times do |i|
          actions[App.spell_suggest_action(i)] = -> { apply_spell_suggestion!(i); nil }
        end

        # #166's swatches, on the same pattern and bounded by the format
        # itself rather than by a `MAX_*` somebody chose. This used to
        # read "base16 has sixteen slots, and the day it has seventeen
        # it is a different format" -- which was right, and #173 is that
        # day: burl's format is base16's sixteen plus `burl00`, and the
        # bound is `Theme::SLOT_COUNT` rather than a literal precisely
        # so that the next such day is a one-line change in `theme.cr`
        # and not a hunt.
        #
        # A clicked swatch resolves its name here
        # (`app_theme_editor.cr#update_theme_editor`), so a scripted
        # `theme-slot:13` and a mouse press on the fourteenth swatch are
        # the identical code path -- which is what lets a golden
        # photograph a slot being selected at all.
        Theme::SLOT_COUNT.times do |i|
          actions[App.theme_slot_action(i)] = -> { select_theme_slot!(i); nil }
        end

        # #176's checkboxes, on the same pattern as the three above and
        # bounded the same way -- see `App::MAX_TODO_TOGGLES`
        # (app_todotxt.cr) for the bound, which is the one here that had
        # to be *chosen* rather than read off a format or a `MAX_*`
        # somebody had already chosen. A clicked box resolves its name
        # here, so a scripted `todo-toggle:1` and a mouse press on the
        # second task's `[ ]` are the identical code path, which is what
        # lets a golden photograph a task being ticked at all.
        MAX_TODO_TOGGLES.times do |i|
          actions[App.todo_toggle_action(i)] = -> { toggle_todo!(i); nil }
        end
        # The search drawer's four kind toggles (#496): a closed set, so
        # one named action each, minted from the same label the chip
        # draws (`SearchDrawer.kind_label`) so a scenario names what it
        # sees.
        Search::Query::ALL_KINDS.each do |kind|
          actions[App.search_kind_action(kind)] = -> {
            set_search_query!(SearchDrawer.toggle_kind(@search_query, kind))
            nil
          }
        end

        # #213's table cells, on exactly the pattern above and bounded
        # the same way -- see `App::MAX_TABLE_CELLS` (app_table_cell.cr)
        # for the bound, and for why a cell's name is one number rather
        # than the `(table, row, column)` triple it stands for. A
        # clicked cell resolves its name here, so a scripted
        # `table-cell:2` and a mouse press on the third cell of the
        # body's first table are the identical code path -- which is
        # what lets a golden photograph a caret in a table at all.
        MAX_TABLE_CELLS.times do |i|
          actions[App.table_cell_action(i)] = -> { focus_table_cell!(i); nil }
        end

        # #87's inline images, on the same pattern a third time -- see
        # `App::MAX_ATTACHMENT_OPENS` (app_images.cr) for the bound and
        # why it is smaller than the two above. A thumbnail carries this
        # name, so a click on a picture in a note body and the
        # `open-attachment:0` a render scenario has scripted since D5
        # are one code path resolving one string in this table.
        #
        # That step used to be a special case in `app_script.cr`
        # alongside `remove-attachment:n`, for the honest reason that it
        # takes an index. It stopped needing to be one the moment
        # something in the UI had to *name* it: an index-taking step and
        # an indexed family of names are the same thing written twice,
        # and #176 and #213 had already chosen the family.
        MAX_ATTACHMENT_OPENS.times do |i|
          actions[App.attachment_open_action(i)] = -> { open_attachment(i); nil }
        end

        # The four verbs a focused cell answers, as names and not only
        # as keys. Tab, Shift-Tab, Enter and Escape reach these from
        # `#update_table_cell_keys`, and a render scenario needs them
        # for the reason `#commit_rename!` was given one: a script can
        # focus a cell and type into it (`type:` reaches
        # `#table_cell_type_char` through `#type_char`) and would
        # otherwise have no way to finish, leaving the write half of
        # this feature unphotographable.
        #
        # `"escape"` is deliberately *not* overloaded to mean cancel.
        # That action already carries five modes' worth of cleanup, and
        # a sixth arm firing only in `Tree` and only when a cell happens
        # to be focused would put a table's business inside the one
        # action every mode leaves by.
        # #338's gutter, on the same indexed-family pattern a fifth
        # time. Three families rather than one because they answer three
        # different questions and a script needs all three:
        #
        #   * `body-conflict:N` opens the resolver on the Nth marked
        #     line, in the order the marks were drawn down the pane. A
        #     clicked mark resolves this same name, so a scripted step
        #     and a real mouse press are one code path -- the rule every
        #     family above keeps.
        #   * `line-conflict-take:N` answers the open line with version
        #     N, `0` being mine. `MAX_LINE_CONFLICT_TAKES` is one more
        #     than the versions a panel lists, because mine is not one
        #     of them.
        #   * `body-conflict-hover:N` puts the hover on a mark without a
        #     pointer, which is the only way a render scenario can
        #     photograph the hover at all -- `BURL_UI_SCRIPT` dispatches
        #     into this table and never touches raylib's mouse pipeline.
        #     It photographs the hover; it cannot test that hovering
        #     works, and the commit that added it says what driving a
        #     real pointer found instead.
        MAX_BODY_CONFLICT_MARKS.times do |i|
          actions[App.body_conflict_action(i)] = -> {
            marked_block(i).try { |block| open_line_conflict!(block) }
            nil
          }
          actions[App.body_conflict_hover_action(i)] = -> {
            # Both, and the pin is the one that survives: the script runs
            # before the first frame and `#update_body_conflict_hover`
            # would clear the plain field on that frame. See the pin's
            # own comment for how that failed silently.
            @body_conflict_hover = marked_block(i)
            @body_conflict_hover_pinned = marked_block(i)
            nil
          }
          # #514's sibling, generated over the same range and for the
          # same reason: a scenario cannot hover, and the hand a link
          # puts up is the one piece of state that leaves no mark on a
          # frame at all.
          #
          # One assignment where the conflict pin above needs two,
          # because this pin holds an *index* and is resolved against
          # `@drawn_body_links` at update time -- nothing has been drawn
          # while the script runs. It supplies a pointer position and
          # buys no exemption: `#update_body_link_cursor`'s `blocked`
          # test, and so `#modal_overlay_bounds`, still decides whether
          # the hand comes up.
          actions[App.body_link_hover_action(i)] = -> {
            @body_link_hover_pinned = i
            nil
          }
        end
        MAX_LINE_CONFLICT_TAKES.times do |i|
          actions[App.line_conflict_take_action(i)] = -> { resolve_line_conflict!(i); nil }
        end

        actions["table-cell-commit"] = -> { commit_table_cell!; nil }
        actions["table-cell-cancel"] = -> { cancel_table_cell!; nil }
        actions["table-cell-next"] = -> { step_table_cell!(1); nil }
        actions["table-cell-prev"] = -> { step_table_cell!(-1); nil }

        actions
      end
    end
  end
end
