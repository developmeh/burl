require "./app"

module Burl
  module UI
    # Actions behind the todo.txt task editor: priority, project and
    # context tags, due dates, key:value pairs and the ike quadrants. One
    # of `#build_actions`' tables; see `app_actions.cr` for how they are
    # merged.
    @[Part("window")]
    class App
      private def todo_actions : Hash(String, Proc(Nil))
        verb_table({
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
          # Here for exactly the reason `"wrap-dropdown-toggle"`
          # (`app_actions_modes.cr`) is: a render scenario has no other way to photograph an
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
        })
      end
    end
  end
end
