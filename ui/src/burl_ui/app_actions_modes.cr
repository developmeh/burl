require "./app"

module Burl
  module UI
    # Actions that switch which surface is up: entering and leaving body
    # editing, Escape, following a link, find, the settings, help and
    # serve panels, and the settings panel's two dropdowns. One of
    # `#build_actions`' tables; see `app_actions.cr` for how they are
    # merged.
    #
    # **The filing rule for this file is "switches a surface"**, and it
    # is measured rather than taste: `checks.burl-seams` counts, per
    # instance variable, the files that write it, and `@mode` and the two
    # dropdown flags are each written from here and from somewhere else.
    # An entry that assigns one of them directly goes in this file, even
    # when its feature has a table of its own -- `find-open` sits here
    # and not beside `find`, the dropdown toggles here and not beside the
    # settings rows they open -- because filing it by feature adds a
    # writer file to a shared ivar, and the ratchet reads that as new
    # coupling. It is the split of #build_actions (2026-09-23) keeping
    # the seam count where it was.
    class App
      private def mode_actions : Hash(String, Proc(Nil))
        verb_table({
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
          "edit-body" => -> { enter_body_editor!; nil },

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
            # Decorate mode's two steps first (plan 186 slice 9): Esc closes
            # the bind panel, then leaves the mode, and does nothing else.
            #
            # Plan 369 slice 3's beside it: from the tree, with no reading
            # caret and the drawer shut, Esc closes the Updates view, or goes
            # back to it from a note a row opened (U11), and does nothing
            # else. Never from a panel over it: Esc there closes the panel,
            # and the bell's popup is one. The guards are in the method.
            return if outer_escape! || updates_escape! || recipe_run_escape! || tree_filter_escape! || identity_revoke_escape! || identity_trust_escape! || history_escape! || proposal_escape!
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
            # ...and so is an open merge (TAKEBOTH): Escape puts the line
            # back and stays in the editor, as the key does (`#editor_escape!`).
            if @mode == Mode::EditBody && line_merge
              put_back_line_merge!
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
            # Note 400: a leave refused under a held lock keeps the editor
            # open, so the mode reset at the bottom must not run for it.
            return if @mode == Mode::EditBody && !leave_body_editor!
            # The guidance box leaves the way the real Escape key leaves it
            # (`#update_edit_guidance`), which WRITES the text. Without
            # this arm the named action fell through to the mode reset
            # below and threw the edit away -- so every scenario that
            # typed into the box and pressed `escape` was asserting a
            # discard the person at the keyboard never gets. Found by
            # `guidance-markdown-kept` reading back the seed (ADR-0045).
            if @mode == Mode::EditGuidance
              leave_guidance_editor!
              # Note 203: a write that failed does not leave, and the reset
              # below must not leave for it either -- the real key returns
              # here too (`#update_edit_guidance`), so the text stays in the
              # box with the line saying why. Falling through closed the
              # editor and discarded what was typed.
              return if @mode == Mode::EditGuidance && guidance_write_failed
            end
            if @mode == Mode::Settings
              @settings_menu.close
              # Leaving the panel with the dropdown still flagged open
              # would reopen it that way next time -- the flag is the
              # control's whole memory (see `@wrap_dropdown_open`), and
              # nothing else clears it. Both dropdowns, since #164:
              # either one left flagged is the same bug.
              close_settings_dropdowns!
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
            # ...and plan 1009's table row drag, for the same reason: both
            # body-pane drags, in one call (app_table_drag.cr).
            cancel_body_drags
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
            # find it answered here. The delete guard's question is the
            # same state on the same row, and goes with it.
            disarm_tree_questions!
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
          "animation-stop-dropdown-toggle" => -> { toggle_animation_stop_dropdown!; nil },
          # No `"find-backspace"`. It was here until #188 and is now
          # `"field-backspace"` (`app_actions_editing.cr`), which does the same thing to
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
            # A `:n` hit (plan 410, frame F11): the caret goes to the start
            # of that line, in the view the note is shown in.
            if line = @find_results.hits[@find_selected]?.try(&.line)
              jump_to_line!(line)
            end
            nil
          },
        })
      end

      # The `edit-body` action: the caret to the body pane, at the reading
      # caret if there is one, else where the last Escape out of the editor
      # left it (#476, Paul, Q-L). A method so "Take both" on the reading
      # view's card enters the editor the same way (app_take_both.cr)
      # without reading the action table, which a lambda built before it
      # cannot.
      def enter_body_editor! : Nil
        sync_body_to_selection!
        return unless @tree.selected_row
        @mode = Mode::EditBody
        read_resume_in_editor!
      end

      # Plan 186 slice 9b: the panels Decorate mode freezes, set up as the
      # "settings" and "serve" actions below set them up, with no mode.
      # Settings' two dropdowns are closed as well: a frozen draw holds
      # `Raygui.lock` for its whole length, and a drawer that finds a
      # dropdown open locks and unlocks raygui itself, releasing the lock
      # part-way through.
      def prepare_frozen_settings! : Nil
        count_held_forks!
        refresh_settings_menu
        close_settings_dropdowns!
      end

      # Counted as the "serve" action counts, so the frozen panel says
      # what this file's copy would carry rather than nothing, and given
      # the list the opened panel draws (`#open_frozen_discovery!`).
      def prepare_frozen_serve! : Nil
        @serve_error = nil
        reset_serve_scroll!
        count_serve_carries!
        open_frozen_discovery!
      end

      private def panel_actions : Hash(String, Proc(Nil))
        verb_table({
          # Settings/fonts (this session) -- a small floating panel built
          # on `RaylibWidgets::PopupMenu`, the same widget a future
          # right-click context menu will use. `refresh_settings_menu`
          # rebuilds the entries so the "Font size: N" label reflects the
          # new value immediately rather than on next open.
          "settings" => -> {
            @mode = Mode::Settings
            count_held_forks!
            refresh_identity_agent!
            refresh_settings_menu
            nil
          },
          # Plan 369 slice 2: the footer bell's popup (`app_bell.cr`). Closed by
          # "escape", as every panel is. Nothing to open before the bell has
          # counted anything. It opens on the default tab (BELLTABS:
          # Changes, or Questions with tracking off); a press on the bell's
          # second number asks for Questions after (`#open_bell_on!`).
          # A press on the footer's line about a recipe (app_recipe_working.cr).
          "open-running-recipe" => -> { open_footer_recipe!; nil },
          "open-bell"           => -> {
            (reset_bell_tab!; forget_cleared!; @mode = Mode::Bell) if bell_counted?
            nil
          },
          # burl-ui(1) (#352), reset to the top every time it opens
          # rather than remembering where a previous visit scrolled to --
          # nothing here is a place scroll position should survive a
          # close the way, say, the tree's own scroll does, because
          # reopening the panel is not resuming a task in it.
          "help" => -> {
            @mode = Mode::Help
            @help_panel = HelpPanel.new(MENU_FONT_SIZE)
            nil
          },
          # The history of notices, built from the log each time so it reads
          # what was said up to now (`app_notices.cr`).
          "notices" => -> {
            open_notices!
            @mode = Mode::Notices
            nil
          },
          # The tree filter box's own keys, as actions so a scenario can
          # press them: Backspace is the box's while it is open, Enter
          # closes it onto the selected note (`app_tree_filter.cr`). Esc is
          # the `escape` action.
          "tree-filter-backspace" => -> {
            tree_filter_backspace!
            nil
          },
          "tree-filter-commit" => -> {
            tree_filter_commit!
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
            forget_get! # before the press that asks for one
            @get_list = nil
            remember_note_view! # N3: the view the Serve panel covers
            @mode = Mode::Serve
            @serve_error = nil
            count_serve_carries!
            reset_serve_scroll!
            open_discovery!
            show_sync_cause!
            fill_last_synced!
            nil
          },
          # "Look again" under the list's header, named so a scenario and
          # the button reach the listing through one method.
          "disc-look-again" => -> { disc_look_again! },
          # Get notebook (`app_get_any.cr`).
          "empty-get"        => -> { empty_get! },
          "get-list"         => -> { get_list_panel! },
          "get-type-address" => -> { get_type_address! },
          "get-from-address" => -> { get_from_address! },
          "get-second"       => -> { get_second! },
          "get-cancel"       => -> { get_cancel! },
          "get-pair"         => -> { get_pair! },
          "get-pair-not-now" => -> { get_pair_not_now! },
          # The three zero-argument steps a script needs to reach every
          # state of the panel without a pixel coordinate -- the same
          # reason `"font-increase"`/`"spellcheck-toggle"` exist beside
          # the controls a mouse can already reach. `#draw_serve_panel`'s
          # checkbox and buttons call these same methods, not a second
          # copy of what they do (`app_serve.cr`).
          "serve-lan-toggle"     => -> { toggle_serve_lan! },
          "serve-receive-toggle" => -> { toggle_serve_receive! },
          "serve-start"          => -> { start_serving!; restart_discovery! },
          "serve-stop"           => -> { stop_serving!; count_serve_carries!; reveal_serve_focus!; restart_discovery! },
          "serve-show-code"      => -> { show_serve_code! },
          "serve-hide-code"      => -> { hide_serve_code! },
          # "Sign this computer's key", under the running panel's words
          # line (`app_serve_sign.cr`).
          "serve-sign-key" => -> { sign_key! },
          # The two things a click on the panel's own text does, named
          # so a scenario can reach them without a pixel coordinate --
          # `build_actions`' standing rule, and the same reason
          # `"serve-lan-toggle"` exists beside a checkbox a mouse can
          # already reach.
          "serve-copy-code" => -> { copy_serve_code! },
          "serve-open-url"  => -> { open_serve_url! },
          # A line of the panel's middle a step, as one notch of the wheel
          # (plan 285, 500x300): through `#scroll_serve!`, so a script and
          # the wheel share one clamp.
          "serve-scroll-down" => -> { scroll_serve!(SERVE_LINE_H) },
          "serve-scroll-up"   => -> { scroll_serve!(-SERVE_LINE_H) },
        })
      end

      # `"key-bindings"` (plan 1501 slice 3-2): the view opens from Settings.
      # The mode is written here, with the other modes' writes, so the view's
      # own file (app_key_bindings.cr) holds only its state (`checks.burl-seams`).
      private def open_key_bindings! : Nil
        kb_start!
        @mode = Mode::KeyBindings
      end
    end
  end
end
