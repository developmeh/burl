require "./app"
require "./app_action_rescue"
require "./app_save_failed"
require "./app_kept_open"
require "./app_action_input"
require "./app_delete_guard"
require "./app_next_action"
require "./app_key_input"
require "./app_inline_field"
require "./app_key_bindings"
# CARETBOUNCE (plan 285): the caret's screen row kept across a reload, and
# the BURL_UI_CARET_TRACE test hook. Here because ui.cr and app_draw.cr are
# at the 500-line bound (burl-shape).
require "./app_caret_anchor"
require "./app_caret_trace"
# Plan 285 N1: the caret's screen row kept across a re-layout with no reload.
require "./app_caret_relayout"

module Burl
  module UI
    # `#build_actions`: the named-action table every input path in burl
    # resolves through. Reopens `App` on the pattern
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
    #
    # The table itself has since been split the same way, and for the
    # same reason (2026-09-23): the entries live in one table per
    # surface in `app_actions_*.cr`, and `#build_actions` merges them.
    # No key is defined in two tables, so the merge order decides
    # nothing; it follows the order the entries used to have.
    # `ui/action-names-check.sh` follows these `actions.merge!` lines,
    # so a table has to be merged here before its keys count as defined.
    @[Part("window")]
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
      # Anything added to the keyboard model belongs in one of the tables
      # merged here, and a render scenario naming it belongs in
      # ui/spec/render/scenarios.tsv.
      #
      # **The 16 tables are Hash literals, and a Hash literal that names a
      # verb twice keeps the second, silently, before `ActionTable#merge!`
      # ever sees it** (the support seat, on #571 slice 6). So the
      # `ActionTable`'s refusal covers a name two tables share, not a
      # name one table repeats. `verb_table` covers the second: each
      # table's literal is wrapped in it, and it refuses a repeated key AT
      # COMPILE TIME, before the Hash exists. Keys are compared as
      # written, so the same verb spelled once as a string and once
      # through a constant (`FOO_ACTION`) is not caught here; `ActionTable`
      # would not see it either, since the literal has already collapsed
      # it.
      macro verb_table(literal)
        {% keys = literal.keys.map(&.stringify) %}
        {% for key in keys %}
          {% if keys.select { |k| k == key }.size > 1 %}
            {% raise "action table literal names #{key.id} twice: a Hash literal keeps the second silently, so the first could never be reached (#571)" %}
          {% end %}
        {% end %}
        {{ literal }}
      end

      # The empty table the verbs are registered into, with its observer
      # already set. #571 slice 6: every verb dispatched, one name per
      # line, goes to `BURL_UI_ACTION_LOG` when it is set -- the instrument
      # that shows a key, a menu entry and a script reaching the same verb,
      # since a key is read from raylib and no spec can press one. Set
      # before any table is merged (the support seat, on slice 6): the
      # kit reads the observer at dispatch, so after would work too, but
      # this order is true under either reading of how it works. Unset,
      # nothing is written.
      #
      # **The table has one observer, and it does both jobs.** Plan 369
      # also needs every dispatch: a question result's tint lasts until
      # the next key, and every key that does anything reaches an action,
      # scripted or bound. It used to set a second observer in
      # `App#initialize`, which silently replaced this one, and the action
      # log wrote nothing from 2026-11-05 (BUG ACTIONLOG, plan 285). The
      # kit now raises on a second `#observe`, so a third job goes here
      # too.
      #
      # The guard is the one rescue around every verb (plan 285, rescue
      # per action; `app_action_rescue.cr`).
      private def new_action_table : RaylibCompose::ActionTable
        table = RaylibCompose::ActionTable.new
        log = ENV["BURL_UI_ACTION_LOG"]?
        table.observe do |name|
          clear_asked_tint!
          log.try { |path| File.write(path, "#{name}\n", mode: "a") }
        end
        table.guard { |name, verb| dispatch_guarded(name, verb) }
        table
      end

      private def build_actions : RaylibCompose::ActionTable
        actions = new_action_table
        actions.merge!(editing_actions)
        actions.merge!(editor_key_actions)
        actions.merge!(inline_key_actions)
        actions.merge!(key_bindings_actions)
        actions.merge!(key_bindings_change_actions)
        actions.merge!(mode_actions)
        actions.merge!(panel_actions)
        actions.merge!(get_actions)
        actions.merge!(settings_actions)
        actions.merge!(layout_actions)
        actions.merge!(todo_actions)
        actions.merge!(find_actions)
        actions.merge!(search_actions)
        actions.merge!(note_actions)
        actions.merge!(picker_actions)
        actions.merge!(file_actions)
        actions.merge!(merge_actions)
        actions.merge!(proposal_actions)
        actions.merge!(proposal_sender_actions)
        actions.merge!(to_accept_page_actions)
        actions.merge!(export_actions)
        # #563 S6b's Tracing panel (`app_tracing.cr`). Merged **here**
        # rather than merely defined, because `ui/action-names-check.sh`
        # reads this method's own `actions.merge!` lines to work out
        # which tables define keys at all: a table nothing merges is a
        # table no dispatch can reach, and reading it as defined would
        # let exactly the typo that check exists for pass.
        actions.merge!(tracing_actions)
        # Plan 411 ID1-ROOT's identity walkthrough (`app_identity.cr`),
        # merged here on the line above's reason.
        actions.merge!(identity_actions)
        # Plan 186 slice 9 (`app_decorate.cr`): the `decorate` door and the
        # pick, climb and bind verbs a script drives before the flip.
        actions.merge!(decorate_actions)
        actions.merge!(shader_editor_actions)
        # Slice 9b (`app_decorate_panels.cr`): the "panels >" list.
        actions.merge!(decorate_panels_actions)
        # Plan 1009's boards (`app_board_name.cr`).
        actions.merge!(board_actions)
        actions.merge!(next_action_actions)
        actions.merge!(conflict_notice_actions)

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
        # The inks and the control colors follow the seventeen as
        # `theme-slot:17` to `:22` (`Theme::EDITOR_COUNT`, plan 1857 items 5c, 5b).
        Theme::EDITOR_COUNT.times do |i|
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
          actions[App.todo_run_action(i)] = -> { run_waiting_todo!(i); nil }
        end
        # An embed card's open box (plan note 188, "Tick through the
        # embed"), on the same pattern: a click and a scripted
        # `embed-tick:0` are one code path. Bounded by
        # `App::MAX_EMBED_TICKS` (app_embed.cr).
        MAX_EMBED_TICKS.times do |i|
          actions[App.embed_tick_action(i)] = -> { tick_embed!(i); nil }
        end
        # An embed card's header title (plan note 188, slice 3): a click and
        # a scripted `embed-follow:0` both follow to the card's source line.
        # Bounded by `App::MAX_EMBED_FOLLOWS` (app_embed.cr).
        MAX_EMBED_FOLLOWS.times do |i|
          actions[App.embed_follow_action(i)] = -> { follow_embed!(i); nil }
        end
        # A picture in an embed card (plan note 188, IMG-2 to IMG-5): a click
        # and a scripted `embed-image:0` both open the SOURCE note's
        # attachment. Bounded by `App::MAX_EMBED_IMAGES` (app_embed.cr).
        MAX_EMBED_IMAGES.times do |i|
          actions[App.embed_image_action(i)] = -> { open_embed_image!(i); nil }
        end
        # A citation's marker (plan note 188, slice 6): a click and a scripted
        # `cite:1` both scroll to that card in the foot. Numbered from 1, as
        # the markers are. Bounded by `App::MAX_CITATIONS` (app_citations.cr).
        (1..MAX_CITATIONS).each do |n|
          actions[App.citation_action(n)] = -> { scroll_to_citation!(n); nil }
        end
        # The search drawer's four kind toggles (#496): a closed set, so
        # one named action each, minted from the same label the chip
        # draws (`SearchDrawer.kind_label`) so a scenario names what it
        # sees.
        SearchDrawer::TOGGLE_KINDS.each do |kind|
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

        # Plan 1009's table controls, on the same pattern
        # (app_table_view.cr): a header cell's `^` and `v` by that cell's
        # ordinal, and each table's filter field and `[ + row ]` by the
        # table's index. `table-filter-leave` is the field's Enter and Esc.
        MAX_TABLE_CELLS.times do |i|
          actions[App.table_sort_action(i, TableView::Direction::Rising)] = -> { sort_table!(i, TableView::Direction::Rising); nil }
          actions[App.table_sort_action(i, TableView::Direction::Falling)] = -> { sort_table!(i, TableView::Direction::Falling); nil }
        end
        # Plan 1009's totals (app_table_totals.cr): a column's Σ or total by
        # its header cell's ordinal, and the line under a sum that left
        # cells out, which only the pointer reads.
        MAX_TABLE_CELLS.times do |i|
          actions[App.table_total_action(i)] = -> { cycle_table_total!(i); nil }
          actions[App.table_total_out_action(i)] = -> { nil }
          actions[App.table_remove_column_action(i)] = -> { remove_table_column!(i); nil }
        end
        MAX_TABLE_VIEWS.times do |i|
          actions[App.table_filter_action(i)] = -> { focus_table_filter!(i); nil }
          actions[App.table_add_row_action(i)] = -> { add_table_row!(i); nil }
          actions[App.table_add_column_action(i)] = -> { add_table_column!(i); nil }
        end
        actions["table-filter-leave"] = -> { leave_table_filter!; nil }

        # Plan 308's short-answer fields, on the table cells' pattern:
        # see `App::MAX_QUESTION_FIELDS` (app_question.cr).
        MAX_QUESTION_FIELDS.times do |i|
          actions[App.question_field_action(i)] = -> { focus_question_field!(i); nil }
        end
        actions["question-field-commit"] = -> { commit_question_field!; nil }
        # Plan 1303's "mark stale" and "reopen" links, on the same pattern:
        # see `App::MAX_QUESTION_LINKS` (app_question.cr).
        MAX_QUESTION_LINKS.times do |i|
          actions[App.question_stale_action(i)] = -> { mark_question_stale!(i, true); nil }
          actions[App.question_reopen_action(i)] = -> { mark_question_stale!(i, false); nil }
        end
        actions["question-field-cancel"] = -> { cancel_question_field!; nil }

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
        # time. Two families, because they answer two different questions:
        #
        #   * `body-conflict:N` unfolds the card of the Nth marked
        #     line, in the order the marks were drawn down the pane. A
        #     clicked mark resolves this same name, so a scripted step
        #     and a real mouse press are one code path -- the rule every
        #     family above keeps.
        #   * `line-conflict-take:N` answers the open line with version
        #     N, `0` being mine. `MAX_LINE_CONFLICT_TAKES` is one more
        #     than the versions a digit key reaches, because mine is not
        #     one of them.
        MAX_BODY_CONFLICT_MARKS.times do |i|
          actions[App.body_conflict_action(i)] = -> {
            marked_block(i).try { |block| open_line_conflict!(block) }
            nil
          }
          # #514: generated over the same range, because a scenario
          # cannot hover, and the hand a link
          # puts up is the one piece of state that leaves no mark on a
          # frame at all.
          #
          # The pin holds an *index* and is resolved against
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
        # Escape's action on an unfolded card (plan 2052 S2): folds it and
        # answers nothing. In the table so a scenario can fold a card the
        # way the key does.
        actions["direct-close-line-conflict"] = -> { close_line_conflict!; nil }
        # TAKEBOTH (app_take_both.cr): the card's "Take both", in the editor
        # or the reading view, and on a results card.
        actions["line-conflict-take-both"] = -> { take_both!; nil }
        actions["results-take-both"] = -> { script_results_take!(TAKE_BOTH_VERSION); nil }
        # Plan 2052 S6: a results hit's card unfolded, and answered, by name.
        MAX_BODY_CONFLICT_MARKS.times do |i|
          actions["results-conflict:#{i}"] = -> { script_results_conflict!(i); nil }
        end
        MAX_LINE_CONFLICT_TAKES.times do |i|
          actions["results-take:#{i}"] = -> { script_results_take!(i); nil }
        end
        MAX_BODY_CONFLICT_MARKS.times do |i|
          actions["results-question:#{i}"] = -> { script_results_question!(i); nil }
        end
        MAX_LINE_CONFLICT_TAKES.times do |i|
          actions["results-option:#{i}"] = -> { script_results_option!(i); nil }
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
