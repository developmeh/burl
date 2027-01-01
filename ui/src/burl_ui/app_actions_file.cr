require "./app"

module Burl
  module UI
    # Actions behind the File menu: opening, creating and saving
    # databases, importing a copy, the merge preview and pull, the
    # conflict resolver and merge editor, exports, and quit. Three of
    # `#build_actions`' tables; see `app_actions.cr` for how they are
    # merged.
    @[Part("window")]
    class App
      private def file_actions : Hash(String, Proc(Nil))
        verb_table({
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
          # "Save and export >", on "Open recent >"'s terms.
          "save-export-menu" => -> { open_menu_with(save_export_entries) },
          "composition-view" => -> { open_composition! },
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
          # Down, Up and Return while the menu is open (plan 285 backlog,
          # lane-menukeys). Named so a scenario can drive them:
          # `BURL_UI_SCRIPT` presses no keys.
          "file-menu-down"  => -> { @file_menu.move_highlight(1) },
          "file-menu-up"    => -> { @file_menu.move_highlight(-1) },
          "file-menu-enter" => -> { activate_file_menu_highlight! },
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
            new_empty_database!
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
          # The button under a stopped copy (plan 2542; `app_import_unsigned.cr`).
          "import-unsigned" => -> {
            import_unsigned!
            nil
          },
          # The context menu's *Fork...* (plan 412, F1), on the selected
          # note. With these two because a fork is the third kind of copy:
          # Save As writes all of it, Import takes one back, and this
          # writes one note and what was chosen with it.
          "fork" => -> {
            open_fork_dialog!
            nil
          },
        })
      end

      private def merge_actions : Hash(String, Proc(Nil))
        verb_table({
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
          # Export HTML's Links choice (#583, app_export_links.cr): Tab's
          # focus move and the two choices, named so a scenario reaches
          # each state without a key the script cannot press.
          "browse-focus-next"     => -> { browse_focus_next!; nil },
          "browse-links-relative" => -> { choose_export_links!(false); nil },
          "browse-links-absolute" => -> { choose_export_links!(true); nil },
          # Not while Pair asks for home's word: that field keeps the keyboard.
          "pull-focus-next" => -> { pull_focus_next! unless pair_checking; nil },
          "pull-check"      => -> { pull_check!; nil },
          "pull-fetch"      => -> { pull_fetch!; nil },
          # Send beside Pull (plan 412 F3-P2): the check, then the upload.
          "send-check"  => -> { send_check!; nil },
          "send-now"    => -> { send_now!; nil },
          "send-anyway" => -> { send_now!(anyway: true); nil },
          "send-cancel" => -> { cancel_send_anyway!; nil },
          # Pairing (plan 411, SLICE ID1-PAIR): on the asker, Pair and
          # Cancel; on home, Accept or Refuse the oldest waiting request.
          # Continue sends once home's word is typed (plan 2583 PF9).
          "pair-start"        => -> { pair_start!; nil },
          "pair-continue"     => -> { pair_continue!; nil },
          "pair-cancel"       => -> { pair_cancel!; nil },
          "pair-accept"       => -> { pair_accept_first!; nil },
          "pair-refuse"       => -> { pair_refuse_first!; nil },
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
        })
      end

      private def export_actions : Hash(String, Proc(Nil))
        verb_table({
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
          #
          # Refused at the click on a read-only note, before the browser
          # opens (Paul, in burl, 2026-10-06, plan 285 frame
          # add-file-ro-4: "Keep it, refuse at the click with the footer
          # message").
          "add-attachment" => -> {
            open_file_browser!(BrowsePurpose::AttachFile) if @body_note_id && !add_file_refused?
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
            file_menu_keys_to_tree!
            # Again while the close waits for the lock: close now (slice 4).
            queue_quit_again!
            @quit_requested = true
            nil
          },
        })
      end

      # The `new-empty-database` action. A method of its own, since the leave
      # box runs it again and the action table cannot name itself while built.
      private def new_empty_database! : Nil
        @file_menu.close
        # Not while the open notebook is away from its path, as
        # `#open_database!` refuses (BUG AWAYREADERS).
        unless refuse_while_away! || refuse_switch_while_replaced! || refuse_switch_losing_drafts! || # rule:switchkeep-untitled
               ask_before_new? { new_empty_database! }
          # Plan 285 (lane-busywrites): the outgoing save waits for the lock,
          # as `#open_database!` does.
          waiting_for_lock do
            flush_body! if @mode == Mode::EditBody
            # Same ordering `#open_database!` documents: the replacement
            # is constructed before anything about the current database
            # is touched, so a failure leaves the user looking at the
            # file they had.
            fresh = Burl::Database.in_memory(App.untitled_path)
            @db.save if dirty_needs_save?
            # #394, `#open_database!`'s reason: a running host reads this
            # `@db`, so it stops before the close (BUG DISCLOOSE).
            stop_serving!
            begin_notebook_swap!
            @db.close
            reset_to!(Notes.new(fresh.db), fresh)
          end
        end
      end

      # A quit the person said yes to in the leave box (app_recipe_leave.cr).
      private def request_quit! : Nil
        @quit_requested = true
      end

      # Takes a quit back (`#refuse_quit_once!`, plan 285, NEWERQUITLOSS-R2).
      # Here because `@quit_requested` is written only in this file
      # (`checks.burl-seams`); the window's X is `#withdraw_window_close!`.
      private def withdraw_quit_request! : Nil
        @quit_requested = false
      end
    end
  end
end
