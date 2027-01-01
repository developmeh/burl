require "./app"

module Burl
  module UI
    # Actions behind find, the tasks list and the search drawer. One of
    # `#build_actions`' tables; see `app_actions.cr` for how they are
    # merged.
    @[Part("window")]
    class App
      private def find_actions : Hash(String, Proc(Nil))
        verb_table({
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
          # (`app_actions_settings.cr`) and for the identical reason: every entry in this
          # table is zero-argument, and a `"find-scope"` that took a
          # value would need a second dispatch mechanism for one caller.
          "find-scope-next" => -> { set_find_scope!(Find.next_scope(@find_scope)) },
          "find-up"         => -> { move_find_selection(-1) },
          "find-down"       => -> { move_find_selection(1) },

          # Collapse all (DESK-TREENAV, plan 285; Paul, REVIEW 1677 item 4):
          # folds every row but the open note's ancestors, so a deep tree
          # can be closed in one step with the note still in view. Beside
          # the find verbs because it is the other half of finding your
          # place in a tree. Left and Right (`app_actions_editing.cr`) move
          # one row; this moves the whole tree.
          "tree-collapse-all" => -> { @tree.collapse_all_but_path; nil },

          # Ctrl+F in the open note (plan 410 slice 2, app_note_find.cr).
          "note-find"            => -> { open_note_find! },
          "note-find-next"       => -> { step_note_find!(1) },
          "note-find-prev"       => -> { step_note_find!(-1) },
          "note-find-close"      => -> { close_note_find! },
          "note-find-everywhere" => -> { note_find_everywhere! },
          "note-find-case"       => -> { toggle_note_find_case! },
          # The docked sticker panel (plan 1857 STAMPS S1b, app_stamp_panel.cr).
          "stamp-cancel" => -> { close_stamp_panel! },
          "stamp-place"  => -> { stamp_enter! },
          "stamp-left"   => -> { stamp_panel.try &.move!(-1, 0); nil },
          "stamp-right"  => -> { stamp_panel.try &.move!(1, 0); nil },
          "stamp-up"     => -> { stamp_panel.try &.move!(0, -1); nil },
          "stamp-down"   => -> { stamp_panel.try &.move!(0, 1); nil },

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
        })
      end

      private def search_actions : Hash(String, Proc(Nil))
        verb_table({
          # The search drawer (#496, #499). `search` toggles the strip and
          # its keys; the rest are the drawer's controls, one named action
          # each because the kinds, the match modes and `lines` are closed
          # sets. Scope chips are the open set and have no action per chip:
          # they arrive by pointing (`search-in-note`), by typing, and
          # leave by Backspace (`search-scope-drop`) or a right-click.
          "search"            => -> { toggle_search! },
          "search-submit"     => -> { submit_search! },
          "search-focus-next" => -> { search_focus_next! },
          # Backspace in an empty `in:` or filter field (plan 1501 slice 2c2).
          "search-drop-last"  => -> { search_drop_last! },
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
        })
      end
    end
  end
end
