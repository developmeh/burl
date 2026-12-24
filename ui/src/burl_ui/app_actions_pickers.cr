require "./app"

module Burl
  module UI
    # Actions behind the dictionary, link, icon and file pickers, and the
    # ones that act on the selected note as a whole: its format, view,
    # extension and section rows, rich-text presses, copying its
    # reference. Two of `#build_actions`' tables; see `app_actions.cr`
    # for how they are merged.
    class App
      private def picker_actions : Hash(String, Proc(Nil))
        verb_table({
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

          # The recipe completer (plan 430 slice 2, app_recipe_complete.cr),
          # scriptable like the picker so its states can be photographed.
          "recipe-complete-up"      => -> { move_recipe_selection(-1) },
          "recipe-complete-down"    => -> { move_recipe_selection(1) },
          "recipe-complete-accept"  => -> { accept_recipe_complete! },
          "recipe-complete-tab"     => -> { tab_recipe_complete! },
          "recipe-complete-dismiss" => -> { dismiss_recipe_complete! },
          "recipe-complete-open"    => -> { reopen_recipe_complete! },
          "recipe-name-card"        => -> { toggle_recipe_name_card! },

          # A recipe's RUN bar and panel (plan 430 slice 3, app_recipe_run.cr),
          # scriptable so every run state can be photographed.
          "recipe-preview"   => -> { recipe_preview! },
          "recipe-step"      => -> { recipe_step! },
          "recipe-step-into" => -> { recipe_step_into! },
          "recipe-step-out"  => -> { recipe_step_out! },
          # show all and hide on a set step's rows (RL4, frame rl4-03).
          "recipe-rows-toggle" => -> { recipe_rows_toggle! },
          # open or close, and show all, on the preview's first list call
          # (RL8, frames rl8-05 and rl8-06).
          "recipe-list-toggle" => -> { recipe_list_toggle! },
          "recipe-list-all"    => -> { recipe_list_all! },
          # A verb note's bar and its VALUES fields (plan 430 slice 4b,
          # app_recipe_verb_preview.cr), and its CLAUSES list
          # (app_recipe_verb_clauses.cr), stepped to the next clause.
          "recipe-verb-preview"      => -> { recipe_verb_preview! },
          "recipe-verb-clause-next"  => -> { recipe_verb_clause_next! },
          "recipe-verb-value-next"   => -> { recipe_verb_value_next! },
          "recipe-verb-value-commit" => -> { recipe_verb_value_commit! },
          "recipe-verb-value-cancel" => -> { blur_recipe_verb_value!(keep: false) },
          "recipe-verb-pick-down"    => -> { recipe_verb_pick_move!(1) },
          "recipe-verb-pick-up"      => -> { recipe_verb_pick_move!(-1) },
          "recipe-run"               => -> { recipe_run! },
          "recipe-continue"          => -> { recipe_continue! },
          "recipe-stop"              => -> do
            recipe_stop!
            recipe_trigger_stop!
          end,
          "recipe-close"          => -> { recipe_close! },
          "recipe-undo-run"       => -> { recipe_undo_run! },
          "recipe-fix"            => -> { recipe_fix_all! },
          "recipe-accept"         => -> { recipe_accept! },
          "recipe-accept-confirm" => -> { recipe_accept_confirm! },
          "recipe-go-on"          => -> { recipe_trigger_go_on! },
          "recipe-schedule"       => -> { recipe_schedule! },
          # A recipe's examples (plan 430 RL7, app_recipe_examples.cr).
          "recipe-examples"     => -> { recipe_examples! },
          "recipe-example-down" => -> { recipe_example_select!(1) },
          "recipe-example-up"   => -> { recipe_example_select!(-1) },
          "recipe-example-run"  => -> { recipe_example_at_caret! },
          "recipe-example-open" => -> { recipe_example_open!(0) },
          # PgUp and PgDn over the open accept panel (F3); nothing otherwise.
          "recipe-accept-page-up"   => -> { recipe_accept_page!(-1) },
          "recipe-accept-page-down" => -> { recipe_accept_page!(1) },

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
        })
      end

      private def note_actions : Hash(String, Proc(Nil))
        verb_table({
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
          # what makes it scriptable -- and it is one of the three entries
          # whose effect is to leave a menu *open*. That is why
          # `#update_context_menu` intercepts it before its
          # unconditional close rather than letting it arrive here on
          # the click path; a scenario reaches it through this name, a
          # person reaches it through the row, and both end in
          # `#open_context_submenu!`.
          "copy-note-ref-link" => -> { copy_selected_note_link! },
          # Plan 188 slice 4's third row, `as embed`, and nav-mode
          # Ctrl+Shift+C: both dispatch this name.
          "copy-note-ref-embed" => -> { copy_caret_line_ref! },
          "copy-ref-submenu"    => -> { open_context_submenu!(CONTEXT_MENU_COPY_REF_ACTION) },
          # Down, Up, Return, Right and Left in whichever mouse-opened menu
          # is up (`app_popup_keys.cr`), named so a scenario can press them.
          "popup-down"  => -> { popup_move_highlight!(1) },
          "popup-up"    => -> { popup_move_highlight!(-1) },
          "popup-enter" => -> { popup_enter! },
          "popup-right" => -> { popup_right! },
          "popup-left"  => -> { popup_left! },
          # `Format: <current> >` and `View: <current> >` (2026-09-24),
          # in this table for `copy-ref-submenu`'s reason and landing in
          # the same opener.
          "format-submenu" => -> { open_context_submenu!(CONTEXT_MENU_FORMAT_ACTION) },
          "view-submenu"   => -> { open_context_submenu!(CONTEXT_MENU_VIEW_ACTION) },

          # Plan 2052 S7: the footer's conflicts chip opens the Conflicts
          # view. A name in this table, so a scenario reaches it without
          # aiming at a rectangle whose x depends on the footer's text
          # (#464).
          "open-conflicts" => -> { open_conflicts_view! },

          # Plan 411, SYNCBUTTON: the footer's Sync, named for the same reason.
          "sync" => -> { sync_now! },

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
          "set-format-recipe"   => -> { set_selected_format!("recipe") },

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
        })
      end
    end
  end
end
