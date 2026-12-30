require "./app"
require "./app_verbs"
require "./app_script_decorations"
require "./script_steps"

module Burl
  module UI
    # `#run_script` and `#run_script_step`: the `BURL_UI_SCRIPT` replay
    # that lets a render scenario reach a specific view with no
    # interactive user (ADR-0013). Reopens `App` on the pattern
    # `app_context_menu.cr`, `app_markdown.cr` and `app_draw.cr` set --
    # a step is dispatched against live `App` state, and most steps are
    # a lookup in `#build_actions`' table (now `app_actions.cr`) rather
    # than anything this file implements.
    #
    # That lookup is the property worth not losing sight of while
    # reading these two files apart: **a scripted step can only do what
    # a keypress can**, because both resolve the same name in the same
    # table. The exceptions are the steps that take arguments and so
    # cannot be zero-argument table entries -- `click:x:y`, `pointer:x:y`,
    # `right-click:x:y`, `add-cursor:x:y`, `select:`, `drag:`,
    # `drag-hover:`, `tree-press:`, `tree-move:`, `tree-release:`,
    # `split-drag:`, `context-split-drag:`, `divider-gesture:`, `type:`,
    # `clipboard:`, `wait:`, `attach:`, `remove-attachment:`,
    # `recipe-complete-click:` -- each of which calls the same handler a
    # real mouse or keyboard would reach. A comma inside a step is written
    # `\,` (`ScriptSteps`).
    #
    # **This is file organisation, not encapsulation.** Crystal's
    # reopened classes share private methods per *type*, not per file
    # (`app_body.cr` makes the same note about `#body_hidden_runs`), so
    # `#run_script_step` is exactly as private and exactly as reachable
    # as it was inside `app.cr`. What moving it bought is a smaller
    # `app.cr` and fewer three-way conflicts in the second-hottest merge
    # region in the repo, since every ticket that adds an action tends
    # to add the scripted step alongside it. Nothing became isolated.
    #
    # Move-only (ticket #167): all 133 render scenarios reported
    # `0 pixel(s) differ` afterwards, with no golden re-recorded.
    class App
      # The `alt-down` / `alt-up` steps' state, read by `@alt_down`
      # (`app.cr`). Written in this file only, initializer included.
      @alt_held_by_script = false

      # The script's steps, each unescaped. A comma inside one is written
      # `\,` (plan 1591 slice 4: a C4 fence pasted by `clipboard:` needs its
      # macros' commas). The cutting is `ScriptSteps`', shared with the run.
      # (Merge of batch-s6: plan 430 backlog (b) and plan 1591 slice 4
      # each added this escape; one splitter is kept.)
      def self.script_steps(script : String) : Array(String)
        ScriptSteps.split(script).map { |step| ScriptSteps.unescape(step) }
      end

      # Replays a comma-separated action list before the first frame is
      # drawn, which is how a render scenario reaches a specific view
      # without an interactive user. Safe to call before the window even
      # opens: these mutate widget state only, and `#draw` is a pure
      # function of that state. `"click:x:y"` steps call
      # `handle_tree_click` directly rather than going through `actions`
      # -- everything else here is zero-argument by design, and a click
      # fundamentally isn't. Colon, not comma, between x and y -- the
      # outer script itself splits on comma, so a step containing one
      # would silently fragment into two garbage steps instead of one
      # click. Found by running it: the first attempt used "click:x,y"
      # and the harness caught it immediately as an IndexError, not a
      # comment that would have caught it first.
      def run_script(script : String) : Nil
        # Under the frame's scope, as `#update` is (plan 285,
        # lane-busywrites): a scripted step is a key, and runs before any
        # frame does.
        Burl::WriteTransaction.with_busy_timeout(0) { run_script_steps(script) }
      end

      private def run_script_steps(script : String) : Nil
        ScriptSteps.split(script).each_with_index do |step, index|
          step = ScriptSteps.unescape(step.strip)
          next if step.empty?
          # D1: the frame's Decorate invariant, which `#update` asserts last,
          # asserted here for the step before -- or a scripted exit by link
          # followed by `decorate` re-enters still frozen.
          release_decorate_unless_decorating!
          # ...and the notices history sees what the step before it said,
          # as the frame that step stands in for would have
          # (`app_notices.cr`).
          observe_notices!
          # A step stands in for a frame (below), so the frame's apply
          # point (ADR-0051 D3, `ui.cr`) comes between steps too: an export
          # chosen by one step has landed before the next opens its file.
          # Not before the first, so a caller driving one step at a time
          # (export_off_frame_spec) still sees its job running.
          @jobs.drain if index > 0
          # One step stands in for one frame's input, so the body/
          # selection sync `#update` runs before dispatching a frame's
          # input has to run before dispatching a step's too -- otherwise
          # a scripted "down, then edit-body" would open the body of the
          # row that *was* selected. `run_script` runs before the first
          # `#update` (see `ui.cr`), so there is no earlier sync to lean
          # on here.
          #
          # The layout goes first, for one step further along the same
          # argument: a hit test has to resolve against the pane width,
          # row count and wrap column count the frame this step is
          # setting up will actually be drawn with, or a scripted click
          # lands where no real click could. See `#recompute_layout!`,
          # which is this problem written down.
          recompute_layout!
          sync_body_to_selection!
          # ...and the two lists `#update` refreshes right after that
          # sync, for exactly the same reason one step down: the CONTEXT
          # column's own geometry is a function of how many backlinks
          # there are, and its clicks and its `open-attachment:n` /
          # `remove-attachment:n` steps resolve against
          # `@attachments`. Without these, a script would hit-test a
          # column with no rows in it and index an array that is still
          # empty -- every attachment step would silently do nothing,
          # which is the quietest possible way for a harness to pass.
          refresh_backlinks
          refresh_links_out
          refresh_attachments
          # ...and #327's scrollbar, one step further along the identical
          # argument, in the identical position it holds in `#update`.
          # The column's `total` is a function of the three lists above,
          # so before this call the bar has never been sized: `total` is
          # 0, `max_offset` is 0, and `#handle_context_wheel` correctly
          # refuses a wheel over a column it has been told cannot scroll.
          # A `context-wheel:` step therefore did *nothing at all*
          # without this line -- and did it silently, which is the
          # quietest possible way for a harness to pass and is the exact
          # failure the two paragraphs above were written about. Two
          # scenarios differing by seven notches recorded byte-identical
          # goldens before this was found.
          update_context_scroll!
          # ...and the wikilink dropdown (ticket #41), for exactly the
          # reason the three above are here: a step *is* a frame's input,
          # and this is the one thing a real frame does between one
          # keystroke and the next that decides whether the list is up.
          # Without it `"type:see [[note"` would leave the picker closed
          # and the `"link-picker-down"` step after it would silently do
          # nothing -- which is the quietest possible way for a harness to
          # pass. Gated on the mode because that is what
          # `#update_after_layout` gates the real call on.
          # A recipe run's panel follows the selection between steps as it does
          # between frames: a step that leaves a note leaves its run paused
          # with the panel closed (plan 430 slice 3, item 12).
          recipe_runs_follow_selection!
          sync_recipe_complete! if @mode == Mode::EditBody
          sync_link_picker! if @mode == Mode::EditBody
          # ...and an open merge, kept when the step moved the caret out of
          # it, as the frame's own tick does (app_take_both.cr).
          tick_line_merge!
          # ...and the rich-text spans, which is the last thing a real
          # frame does *after* a keystroke that a script step did not
          # (ticket #62).
          #
          # `#update_edit_body` re-maps `@rich_spans` across whatever the
          # frame's input did to the buffer, by comparing the text before
          # and after. A script step is that frame's input, so without
          # the same compare here a scripted `"type:"` into a richtext
          # note leaves every span at the offset it had before the
          # insertion -- the note draws with its colours on the wrong
          # words, and the harness photographs a state the running app
          # cannot be in. Which is the exact failure mode HANDOFF.md
          # warns scripted scenarios have: they are only evidence about
          # the real path where they take it.
          #
          # The dispatch moved into `#run_script_step` to make room for
          # this: it leaves through a dozen early exits, and inside the
          # loop those were `next`es that would have jumped straight past
          # any line written after them.
          #
          # Guarded on the note not having changed under us: `escape` and
          # a click-away both flush and hand the caret back to the tree,
          # and diffing the old note's text against the new note's would
          # shift the *new* note's spans by the difference between two
          # unrelated bodies. `#update_edit_body` cannot meet that case
          # (it is the branch that returns early); this can.
          #
          # And `@body_autosaver.edited`, the other half of the pair
          # `#update_edit_body` runs these two as. It used to be left out
          # on purpose (#62: "the footer's save state, which every scenario
          # pins", and a re-record of the goldens that show it). That made
          # a scripted edit one the app could never produce: typed text,
          # footer "saved", and no autosave ever, where a real key starts the
          # countdown (Open, 2026-09-26, lane-573). The countdown is
          # deterministic here -- `#tick` runs once a frame on the pinned
          # `BURL_UI_FRAME_TIME` -- so the only cost was the re-record.
          # Gated the way the real path is: only a step that starts AND
          # ends in `Mode::EditBody`, on the same note, and changed the
          # text. Both ends, because `#update_edit_body` answers Escape
          # (and hands off anything that leaves the editor) before its
          # compare: a real Escape flushes the body and marks nothing.
          # Gated on the start alone, a scripted `escape` whose flush
          # rewrote the text -- a todotxt save stamps it -- re-marked the
          # body dirty just after saving it, in 33 scenarios, a footer the
          # app cannot show.
          note_before = @body_note_id
          mode_before = @mode
          text_before = body_text
          run_script_step(step)
          # `consume_pending: true`, on the same grounds as the guard
          # above: this compare is standing in for `#update_edit_body`'s
          # for a scripted run, and a queued style that the real keyboard
          # consumes and a scripted `"type:"` does not would be a feature
          # that works in the app and not in any scenario asserting it --
          # which is the shape CLAUDE.md records `BURL_UI_SCRIPT` being
          # structurally blind to (#102).
          sync_rich_spans!(text_before, body_text, consume_pending: true) if @body_note_id == note_before
          if mode_before == Mode::EditBody && @mode == Mode::EditBody &&
             @body_note_id == note_before && body_text != text_before
            @body_autosaver.edited
            # The view follows the edit, as `#follow_body_edit!` makes it
            # after a real key: a scripted `cut` or `paste` is that key.
            @body_scroll.follow!
          end
          # And the other half of `#update_edit_body`'s pair, for the
          # same reason: a step that moved the caret without typing --
          # `down`, a `click:`, a `select:` -- must discard a queued
          # style here too, or a scenario could assert a pending bold
          # surviving a gesture that cancels it in the real app.
          rich_discard_pending_if_caret_moved
        end
      end

      # The steps that seed a state the UI cannot yet produce, rather
      # than make a gesture -- `#run_script_step` argues each one where
      # it dispatches here. True when `step` was one of them.
      #
      # "remote-line:<line id>:<text>" rewrites one line of ANY note, and
      # "remote-line:<line id>" deletes it -- another process writing
      # between a card's layout and the click on it (plan note 188), on
      # `"remote-write:"`'s standing, since every in-app write re-reads
      # the cards. See `#script_remote_line!`.
      private def run_state_step(step : String) : Bool
        if step.starts_with?("rich-image:")
          rich_insert_image!(step[11..])
        elsif step.starts_with?("remote-write:")
          row_s, _, text = step[13..].partition(':')
          script_remote_write!(row_s.to_i, text.gsub("\\n", "\n"))
        elsif step.starts_with?("remote-age:")
          # Plan 369 slice 3: every note made N days old, or N minutes with
          # an "m", so a window tab has notes outside it -- see
          # `#script_remote_age!`.
          arg = step[11..]
          script_remote_age!(arg.ends_with?('m') ? arg.rchop.to_i.minutes : arg.to_i.days)
        elsif step.starts_with?("remote-create:")
          # Plan 369 slice 2, REVIEW 1135 item 4: an agent creates a note,
          # a note created since you looked -- see `#script_remote_create!`.
          title, _, body = step[14..].partition(':')
          script_remote_create!(title, body.gsub("\\n", "\n"))
        elsif step.starts_with?("remote-move:")
          # #376: an agent moves line `from` to stand before line `before`
          # in the selected note -- see `#script_remote_move!`.
          from_s, _, before_s = step[12..].partition(':')
          script_remote_move!(from_s.to_i, before_s.to_i)
        elsif step.starts_with?("remote-line:")
          id, colon, text = step[12..].partition(':')
          script_remote_line!(id, colon.empty? ? nil : text)
        elsif step.starts_with?("annotate:")
          # Plan 185 S2a: a remark on line `row`, through the real
          # `Notes#annotate` -- see `#script_annotate!`.
          row_s, _, text = step[9..].partition(':')
          script_annotate!(row_s.to_i, text)
        elsif step.starts_with?("annotate-as:")
          # SLICE CARDNAME: the same, written under `author` (no colon in
          # it), as burl-mcp writes an agent's remark -- a 32-hex author
          # is the control: a person's device id, shown as time alone.
          row_s, _, rest = step[12..].partition(':')
          author, _, text = rest.partition(':')
          script_annotate!(row_s.to_i, text, author)
        elsif step.starts_with?("remark-toggle:")
          # Opens or closes line `row`'s remark card, as a click on its
          # mark does -- see `#script_remark_toggle!`.
          script_remark_toggle!(step[14..].to_i)
        elsif step.starts_with?("remark-begin:")
          # S2d: start a remark on line `row`, as a click on its card's
          # `+ add remark` does (lane-ann2d's `#begin_remark!`).
          begin_remark_at_row!(step[13..].to_i)
        elsif step.starts_with?("remark-plus:")
          # S2d: the gutter's faint "+" on line `row` (frame C5).
          start_first_remark!(step[12..].to_i)
        elsif step.starts_with?("remote-shader-delete:")
          # Plan 186 slice 9 (burl-ff's D2): a shader deleted while the
          # bind panel is open -- see `#script_remote_shader_delete!`.
          script_remote_shader_delete!(step[21..])
        elsif step.starts_with?("remote-delete:")
          # F3: an outside write deletes line `row` -- see `#script_remote_delete!`.
          script_remote_delete!(step[14..].to_i)
        elsif step.starts_with?("remote-insert") || step.starts_with?("remote-set:") ||
              step.starts_with?("remote-remove:")
          # Plan 409 slice 4: an agent's edit to line `row` by identity --
          # see `#script_remote_lines!` (app_seen.cr).
          op, _, rest = step[7..].partition(':')
          row_s, _, text = rest.partition(':')
          script_remote_lines!(op, row_s.to_i, text)
        elsif step.starts_with?("attribute-all:")
          # Plan 411, ID1-NAMES: the rows the script's writes recorded,
          # rewritten as another writer's -- see `#script_attribute_all!`
          # (app_author_card.cr).
          script_attribute_all!(step[14..])
        elsif step == "remark-commit"
          # What Ctrl+Enter and [add] call.
          commit_remark!
        elsif step == "remark-cancel"
          # What Esc and [cancel] call.
          cancel_remark!
        elsif table_drag_step?(step)
          # Plan 1009's row and column drags, as a pointer cannot be scripted
          # (app_table_drag.cr, app_table_column_drag.cr).
          return run_table_drag_step(step)
        elsif step.starts_with?("board-card-") || step.starts_with?("board-column-") || step.starts_with?("board-name-") ||
              step.starts_with?("board-scroll-")
          # Plan 1009's board drags, for the same reason (app_board_drag.cr).
          return run_board_step(step)
        elsif step.starts_with?("question-hover:")
          # Pins the pointer on question N's heading row, so its "mark
          # stale" or "reopen" link is drawn (plan 1303). Lays the note out
          # first, as the table steps do: steps replay before the first frame,
          # and a link is clicked against the layout that drew it.
          structured_body_lines
          pin_question_hover!(step.lchop("question-hover:").to_i?)
        elsif step.starts_with?("line-hover:")
          # Pins the source editor's line hover, since a script cannot
          # move the pointer -- see `#script_line_hover!`.
          script_line_hover!(step[11..].to_i)
        else
          # The Serve panel's list: `disc:`, `disc-click:`, `disc-hover:`
          # and `pull-pin-fetching:` (app_discovery_fixtures.cr); and the
          # Link a machine picker's `link-machine:<row>` and the `attribute-alias:`
          # step (both in app_identity_link.cr).
          return run_link_step(step) || run_disc_step(step)
        end
        true
      end

      # The two click-and-drag selection steps, split out of
      # `#run_script_step` only to keep that method's branch count under
      # ameba's ceiling (#476 added the second). Says whether `step` was
      # one of them.
      #
      # "select:x1:y1:x2:y2" -- a click-and-drag selection in the
      # body pane, which is two calls to the very same
      # `#position_body_cursor` a real press and the frames of hold
      # that follow it make (see `#update_edit_body`: a drag is
      # nothing more than "move with extending: true"). Not a new
      # capability, and not a call into `TextEditor`'s selection
      # internals -- there was simply no way to reach a *selected
      # range* from a script before, which left the one thing the
      # rich-text toolbar acts on unscriptable.
      #
      # "read-select:x1:y1:x2:y2" -- its twin for the reading view
      # (#476): the press a real drag starts with, then one frame of
      # hold at the far end and the release, through the same methods
      # the mouse goes through. A press that finds no body text is a
      # no-op, as it is for the mouse.
      private def run_select_step(step : String) : Bool
        reading = step.starts_with?("read-select:")
        return false unless reading || step.starts_with?("select:")
        x1_s, y1_s, x2_s, y2_s = step.partition(':')[2].split(':')
        if !reading
          position_body_cursor(x1_s.to_i, y1_s.to_i, extending: false)
          position_body_cursor(x2_s.to_i, y2_s.to_i, extending: true)
        elsif read_press!(x1_s.to_i, y1_s.to_i)
          read_drag!(x2_s.to_i, y2_s.to_i, held: true)
          read_drag!(x2_s.to_i, y2_s.to_i, held: false)
        end
        true
      end

      # One step of the list `#run_script` replays, dispatched.
      #
      # Its own method only so that the per-step bookkeeping above
      # reads as a sequence rather than as an `ensure` wrapped round
      # two hundred lines: every branch here leaves through a bare
      # `return`, and a bare `return` in the middle of a loop body
      # cannot be followed by anything.
      # The two link-arrival steps (#520): true when `step` was one.
      #
      # And, by the same door, plan note 284 slice 4's second notebook and
      # another program's lock on it (`app_script_other.cr`) -- folded in
      # here rather than given its own line in `#run_script_step`, whose
      # cyclomatic budget it would take one over, on this method's own
      # precedent.
      private def run_link_arrival_step?(step : String) : Bool
        if step.starts_with?("cold-import-link:")
          arrive_cold_import_link!(step["cold-import-link:".size..])
        elsif step.starts_with?("unheld-note-link:")
          arrive_unheld_note_link!(step["unheld-note-link:".size..])
        elsif step.starts_with?("link-found:")
          pin_link_found!(step["link-found:".size..])
        elsif step.starts_with?("missing-note-link:")
          arrive_missing_note_link!(step["missing-note-link:".size..])
        else
          return run_other_notebook_step?(step)
        end
        true
      end

      # The three wheel steps that need nothing from the steps around
      # them (#327, #525, #571): true when `step` was one. Split out of
      # `#run_script_step` for its cyclomatic budget when `help-wheel:`
      # arrived, on `#run_link_arrival_step?`'s precedent; the steps and
      # their comments are unchanged.
      private def run_wheel_step?(step : String) : Bool
        # "context-wheel:x:y:notches" -- #327's wheel over the CONTEXT
        # column, turned `notches` times at (x, y). The sign convention
        # and the negation are `matrix-wheel:`'s in `#run_script_step`, restated here
        # only by copying it: positive scrolls the column's contents up,
        # which is what a reader means by "scroll down".
        #
        # Through `#handle_context_wheel`, the same method a real wheel
        # reaches, so a step cannot scroll a column the pointer could not
        # -- over the tree, over the body, or over a column with nothing
        # below the fold, this moves nothing exactly as a real wheel
        # moves nothing.
        #
        # **What this cannot see is which of the two call sites exists.**
        # `#run_script` replays its steps before the first frame and
        # never touches `Raylib.get_mouse_wheel_move`, so it reaches the
        # handler without going through either `#update_tree`'s wheel
        # block or `#update_edit_body`'s. Those two are the half of #211
        # and #217 that keeps getting fixed once; a scenario proves the
        # column scrolls, and only xdotool on a real display proves it
        # scrolls in both modes.
        # "guidance-wheel:x:y:notches" -- #525's wheel over the guidance
        # box, and it carries `context-wheel:`'s own caveat verbatim
        # because it is the same one: this calls the handler directly
        # and never asks `Raylib.get_mouse_wheel_move`, so it proves the
        # box scrolls and proves nothing about WHICH of the three real
        # call sites exist. Only xdotool on a real display can answer
        # that, and the three are `app.cr`'s tree block,
        # `app_body.cr`'s edit-body block, and
        # `app_guidance.cr`'s own `#update_edit_guidance`.
        # "tree-wheel:notches" -- the tree's wheel, three rows a notch,
        # positive scrolling down, through `#scroll_tree!` as a real wheel
        # over the tree does. Open 365 needs it mid-drag: the carried
        # copy must stay on the pointer however the tree scrolls under
        # it. Refuses when nothing scrolled, on `guidance-wheel:`'s
        # argument below.
        # "updates-wheel:x:y:notches" -- plan 369 slice 3's view, a row a
        # notch, positive down, through `#handle_updates_wheel`, the method
        # the real wheel reaches. Refuses when nothing scrolled.
        if step.starts_with?("updates-wheel:")
          x_s, y_s, n_s = step[14..].split(':')
          raise "updates-wheel: declined at (#{x_s}, #{y_s})" unless handle_updates_wheel(x_s.to_i, y_s.to_i, -n_s.to_f32)
          return true
        end
        if step.starts_with?("tree-wheel:")
          notches = step[11..].to_i
          # Sized here as `#draw_tree_column` sizes it, because a script
          # runs before the first frame and the bar has never been drawn:
          # total 0, so every scroll clamps to nothing -- #327's shape,
          # which `#run_script` answers for the CONTEXT column with
          # `update_context_scroll!`. Found by the refusal below firing.
          @tree_scroll.update(@tree.visible_rows.size, @visible_rows)
          unless scroll_tree!(notches * 3)
            raise "tree-wheel:#{notches} scrolled nothing -- the tree cannot scroll in this scenario"
          end
          return true
        end
        if step.starts_with?("guidance-wheel:")
          x_s, y_s, n_s = step[15..].split(':')
          # **Refuses rather than returning quietly.** `#327` is the
          # precedent and it cost two scenarios recording
          # byte-identical goldens several notches apart: a wheel step
          # whose handler declines does nothing, SILENTLY, and the
          # harness passes. `context-wheel:` had that shape until plan
          # 283 gave it this refusal.
          #
          # This one raises, so a scenario that scrolls nothing is a
          # red run with a sentence in it rather than a golden of an
          # unscrolled box. The handler returns false for a pointer
          # outside the box and for a box that cannot scroll, and both
          # of those are authoring mistakes in a scenario whose whole
          # subject is scrolling.
          unless handle_guidance_wheel(x_s.to_i, y_s.to_i, -n_s.to_f32)
            bx, by, bw, _ = guidance_header_bounds
            raise "guidance-wheel: declined at (#{x_s}, #{y_s}) -- " \
                  "shown=#{guidance_section_shown?} shown_note=#{@guidance_shown_note} " \
                  "box=#{bx},#{by},#{bw},#{guidance_section_h} " \
                  "max_offset=#{@guidance_scroll.max_offset} " \
                  "total=#{@guidance_scroll.total} visible=#{@guidance_scroll.visible}"
          end
          return true
        end
        if step.starts_with?("context-wheel:")
          # Refuses when the handler declines, on `guidance-wheel:`'s
          # argument above (plan 283, slice 4): a wheel over no column,
          # or over a column with nothing below the fold, did nothing in
          # silence, and a golden of the unscrolled column passed.
          #
          # A scenario whose subject IS the decline says so with a fourth
          # argument, `context-wheel:x:y:notches:declines` (#327's
          # `context-scroll-nothing-to-scroll`), and then it is the
          # opposite step that refuses: a wheel there that scrolls.
          parts = step[14..].split(':')
          x_s, y_s, n_s = parts[0], parts[1], parts[2]
          expect = parts[3]? || ""
          declines = expect == "declines"
          raise "context-wheel: unknown fourth argument #{expect.inspect} (only \"declines\")" unless declines || expect.empty?
          # `:declines` asserts the decline it names, not any decline: the
          # handler also declines a wheel outside the column or of zero
          # notches, and a scenario aimed at a column that has moved would
          # otherwise pass as "nothing to scroll" (burl-ff on 7d0feeda).
          if declines
            in_column = @panes.context.contains?(x_s.to_i, y_s.to_i)
            if !in_column || context_scrolls? || n_s.to_f32 == 0
              raise "context-wheel: declines expects the wheel inside the column with nothing to scroll -- " \
                    "in_column=#{in_column} scrolls=#{context_scrolls?} notches=#{n_s} at (#{x_s}, #{y_s})"
            end
          end
          scrolled = handle_context_wheel(x_s.to_i, y_s.to_i, -n_s.to_f32)
          if scrolled == declines
            raise "context-wheel: #{scrolled ? "scrolled" : "declined"} at (#{x_s}, #{y_s}) " \
                  "where the step expects it to #{declines ? "decline" : "scroll"} -- " \
                  "scrolls=#{context_scrolls?} in_column=#{@panes.context.contains?(x_s.to_i, y_s.to_i)} " \
                  "offset=#{@context_scroll.offset}"
          end
          return true
        end
        # "help-wheel:notches" -- the wheel over burl-ui(1)'s panel
        # (#352), turned `notches` times; positive scrolls down, with the
        # negation `matrix-wheel:` argues for. No coordinates, because the
        # panel scrolls wherever the pointer is.
        #
        # Added for #571 slice 1, which moves the panel into the
        # composition kit: no scenario had ever drawn the panel at an
        # offset above 0, so nothing could see the move get the scrolled
        # draw wrong. Through `HelpPanel#update`, the method a real wheel
        # reaches, handed an `Input` carrying only the wheel: the kit's
        # input is a value, so a step builds one rather than stubbing
        # raylib. (Before the move it went through `#scroll_help`, the
        # same three lines split out of `#update_help`.)
        #
        # It raises when the offset does not move, on `guidance-wheel:`'s
        # argument: a wheel step that declines silently records a golden
        # of an unscrolled panel. And it carries this file's caveat:
        # `#run_script` never asks `Raylib.get_mouse_wheel_move`.
        if step.starts_with?("help-wheel:")
          before = @help_panel.scroll_offset
          wheel = RaylibCompose::Input.new(escape_pressed: false, left_pressed: false,
            wheel: -step[11..].to_f32, mouse_x: 0, mouse_y: 0)
          @help_panel.update(wheel, @help_panel.placement(kit_viewport))
          if @help_panel.scroll_offset == before
            raise "help-wheel: declined -- mode=#{@mode} offset=#{before} lines=#{HelpText::LINES.size}"
          end
          return true
        end
        false
      end

      # The `tree-*` pointer steps (`#run_script_step` describes the press,
      # hold and release; `tree-hover:` is below), apart from it so that
      # method stays under the complexity ceiling.
      # Returns whether `step` was one of them.
      private def run_tree_press_step?(step : String) : Bool
        if step.starts_with?("tree-press:")
          x_s, y_s = step[11..].split(':')
          tree_press!(x_s.to_i, y_s.to_i, @elapsed)
        elsif step.starts_with?("tree-move:")
          x_s, y_s, after_s = step[10..].split(':')
          tree_press_held!(x_s.to_i, y_s.to_i, @elapsed + after_s.to_f)
        elsif step.starts_with?("tree-release:")
          tree_press_released!(@elapsed + step[13..].to_f)
        elsif step.starts_with?("tree-bar-press:")
          # "tree-bar-press:x:y" -- a click at (x, y) through the nav tree bar's
          # own road and then the row road, in the order the real mouse takes
          # them (`#update_tree_scroll_drag`, then `#tree_press!`), released.
          # Needs the bar drawn first, so a scenario puts a `frame:` before it.
          x_s, y_s = step[15..].split(':')
          x, y = x_s.to_i, y_s.to_i
          @tree_bar.update(@tree_scroll, x, y, true, true)
          tree_press!(x, y, @elapsed)
          @tree_bar.update(@tree_scroll, x, y, false, false)
          tree_press_released!(@elapsed)
        elsif step.starts_with?("tree-hover:")
          # "tree-hover:x:y" -- the pointer resting at (x, y) for every frame
          # after, for the tree tooltip (BUG TOOLTIP). `wait:` is how long.
          x_s, y_s = step[11..].split(':')
          pin_tree_pointer!(x_s.to_i, y_s.to_i)
        elsif step.starts_with?("read-scroll:")
          # "read-scroll:N" -- the note pane scrolled to row N, as a wheel
          # would leave it (SCROLLLAG). Needs the pane drawn first, so a
          # scenario puts a `frame:` before it.
          @body_scroll.scroll_to(step[12..].to_i)
        elsif step.starts_with?("to-accept-scroll:")
          # "to-accept-scroll:N" -- the To accept page scrolled N lines
          # down, or to its end when it has fewer, as a wheel would
          # leave it (REVIEW 3101).
          script_accept_page_scroll!(step[17..].to_i)
        else
          return false
        end
        true
      end

      # The steps that are test hooks rather than gestures: true when
      # `step` was one. Apart from `#run_script_step` for its cyclomatic
      # budget, on `#run_wheel_step?`'s precedent.
      private def run_hook_step?(step : String) : Bool
        # Plan 430, slice 0: a verb with its arguments (`app_verbs.cr`).
        return true if run_verb_step?(step)
        return true if run_filter_step?(step)
        return true if run_settings_step?(step)
        return true if run_decoration_step?(step)
        return true if run_history_step?(step)
        if step.starts_with?(HELD_UPGRADE_FAILS_STEP)
          arm_held_upgrade_fault!(step[HELD_UPGRADE_FAILS_STEP.size..])
          return true
        end
        case step
        when .starts_with?("recipe-count-pause:")
          # RL8, frame rl8-07: the next preview's compile stops after
          # counting this many items, and "recipe-count-paused" waits for it,
          # so the counting row is the same on every run. Test hooks.
          recipe_count_pause!(step["recipe-count-pause:".size..].to_i)
        when "recipe-count-paused"
          recipe_count_paused!
        when .starts_with?("recipe-run-part:")
          count, _, typed = step.partition(':')[2].partition(':')
          recipe_run_part!(count.to_i, typed.presence)
        when .starts_with?("recipe-due-part:")
          recipe_due_part!(step.partition(':')[2].to_i)
        when "recipe-run-shown"
          # Note 2897, unit 4: run, stopped at the frame that says so.
          recipe_run_shown!
        when .starts_with?("external-sql:")
          # RL8, frame rl8-14: a write by another process between two steps,
          # on `ExternalWrite`'s own separate connection, so the selection
          # and the open recipe's run state stay as they are. A test hook.
          ExternalWrite.write!(@db.path, step["external-sql:".size..])
        when "alt-down", "alt-up"
          # Alt held, or let go: the key a script cannot press, read by
          # `@alt_down`. A step, not an action, so no keymap row binds it
          # -- the File menu's chord column shows while it is down.
          @alt_held_by_script = step == "alt-down"
        when "guidance-write-fails"
          # Test hook for note 203's failure state: the next guidance
          # write raises what a busy file raises. A step, not an action,
          # so no person can arm it -- see `GuidanceWriteFault`.
          arm_guidance_write_fault!
        when .starts_with?("serve-fork:")
          # Plan 280, ORPHANFORKS: `serve-fork:<title>[:drained]`, a fork of
          # the note as a serve makes one for a phone -- see
          # `#script_serve_fork!`. A hook, because it writes at home.
          title, _, state = step[11..].partition(':')
          script_serve_fork!(title, state == "drained")
        when .starts_with?("save-fails:")
          # "save-fails:<kind>" -- plan SAVEKEEPS: every autosave and
          # Ctrl+S raises that failure until "save-works". See
          # `App#arm_save_fault!`.
          arm_save_fault!(step[11..])
        when "kept-open"
          kept_open!
        when "kept-not-now"
          kept_not_now!
        when .starts_with?("kept-copy:")
          # "kept-copy:<text>" -- plan SAVEKEEPS slice 4: a copy marked for
          # the open note, as an earlier window's failed save leaves it.
          script_kept_copy!(step[10..])
        when "save-works"
          arm_save_fault!(nil)
        when .starts_with?("action-fails:")
          # "action-fails:<verb>" -- plan 285, rescue per action: the next
          # dispatch of <verb> raises an error no rescue arm lists, after
          # the verb has run. A step, not an action, so no person can arm
          # it -- see `App::ActionFault`.
          arm_action_fault!(step[13..])
        when "keep-open-edits"
          # #579: what quitting keeps, without quitting -- the method
          # `#shutdown!` runs first on every way out (Ctrl+Q, File >
          # Quit, the window's X), so a scenario can photograph what it
          # wrote. A step, not an action: nobody keeps edits except by
          # leaving.
          keep_open_edits!
        when "recovered-dir-blocked"
          # Plan 285, NEWERQUITLOSS-R2: the recovered folder cannot be made,
          # as on a full disk, so the next keep's write fails. A file stands
          # where the folder's parent should be, in the harness's working
          # directory. A step, not an action: no person can arm it.
          File.write("recovered-blocker", "not a folder")
          ENV[Recovered::DIR_ENV] = File.join(Dir.current, "recovered-blocker", "recovered")
        when .starts_with?("hand-edited-image-scale:")
          # "hand-edited-image-scale:N" -- #467: a `settings.json` edited
          # by hand to N, which `.load` keeps off the grid when N is in
          # range (it clamps only). That is the only way a scale gets
          # off the grid, and the harness gives every scenario a fresh
          # settings file. A step, not an action: a person does this
          # with an editor.
          @settings.image_scale_percent = step[24..].to_i
        else
          return run_job_step?(step)
        end
        true
      end

      # One scripted `right-click:x:y`, taking the route a real right press
      # takes (plan 285, REVIEW 1698). In `Mode::Tree` that is
      # `#tree_press_route`: only the drawer, the CONTEXT column and the tree
      # pane answer a right press, and `#handle_tree_mouse` drops the rest. In
      # `Mode::EditBody` it is `PressRoute.body_gesture`, which leaves the
      # editor first for a press on the tree or the CONTEXT column and drops a
      # press on a dead strip. Other modes read the pointer in their own
      # `#update_*` and are not routed here yet (the plan's backlog).
      private def scripted_right_click(px : Int32, py : Int32) : Nil
        case @mode
        when Mode::EditBody
          case edit_body_press(px, py, false, true).gesture
          when .right_click_in_body?
            handle_right_click(px, py)
          when .leave_and_right_click?
            leave_body_editor_then { handle_right_click(px, py) }
          end
        when Mode::Tree
          route = tree_press_route(px, py, false, true)
          return if route.tree_mouse? && !@panes.tree.contains?(px, py)
          handle_right_click(px, py)
        else
          handle_right_click(px, py)
        end
      end

      # The steps that are a pointer at a window coordinate, in their own
      # method so `#run_script_step` stays under ameba's complexity bound.
      private def run_pointer_step?(step : String) : Bool
        # Plan 1009's totals, pointed at as a pointer cannot be scripted
        # (app_table_totals.cr).
        return true if run_table_total_step?(step)
        if step.starts_with?("key-bindings-press:")
          # "key-bindings-press:accel+k" -- a press for the key bindings
          # view's waiting key (plan 1501 slice 3-3, KB4 to KB6), in
          # `Keys::ChordText`'s form: the one key a scenario cannot otherwise
          # press, as `type:` is the one text it cannot.
          kb_scripted_press(step.lchop("key-bindings-press:"))
        elsif step.starts_with?("click:")
          x_s, y_s = step[6..].split(':')
          # Decorate mode (plan 186 slice 9): a scripted click picks, or
          # answers the bind panel, exactly as a real press does through
          # `#update_decorate`; it never reaches `#handle_click`'s arms.
          scripted_click(x_s.to_i, y_s.to_i)
        elsif step.starts_with?("recipe-complete-click:")
          # "recipe-complete-click:x:y" -- a press on the recipe completer's
          # list, which `click:` does not reach: the list is hit-tested
          # against the box as last drawn (plan 430 backlog (k)), so this
          # goes after `frame:<n>`, and a press on no row raises.
          x_s, y_s = step.lchop("recipe-complete-click:").split(':')
          recipe_scripted_click!(x_s.to_i, y_s.to_i)
        elsif step.starts_with?("guidance-press:")
          # "guidance-press:x:y" -- a press while the guidance box is
          # being edited, through `#guidance_editor_press?` as a real
          # press is (plan 285, GUIDEHIDESTRAND); `click:` skips that.
          # Refuses outside the editor, and a press inside the box, which
          # is the editor's own and would do nothing here in silence.
          x_s, y_s = step[15..].split(':')
          raise "guidance-press: the mode is #{@mode}, not EditGuidance" unless @mode == Mode::EditGuidance
          raise "guidance-press: (#{x_s}, #{y_s}) is inside the box, the editor's own" unless guidance_editor_press?(x_s.to_i, y_s.to_i)
        elsif step.starts_with?("decorate-pointer:")
          # "decorate-pointer:x:y" -- Decorate mode's pointer at (x, y) for
          # every frame after (plan 186 slice 9): a script cannot move the
          # mouse, and the hover, the climb and the pick all read this.
          x_s, y_s = step[17..].split(':')
          script_decorate_pointer!(x_s.to_i, y_s.to_i)
        elsif step.starts_with?("identity-bang-hover:")
          # "identity-bang-hover:this" or ":others" -- the pointer rests on that red !
          # for every frame after (REVIEW 1692): a script cannot move the mouse.
          @identity_bang_forced = step[20..] == "others" ? :others : :this
        elsif step.starts_with?("mouse-at:")
          # "mouse-at:x:y" -- raylib's own pointer at (x, y) for every frame
          # after, "mouse-at:off" back to none (plan 285 HARNESSPOINTER).
          mouse_at_step!(step[9..])
        elsif step.starts_with?("pointer:")
          # "pointer:x:y" -- the body pane's hover at (x, y) for every frame
          # after, the coordinate twin of `body-link-hover:N` for things that
          # are not links (an embed card's header title, plan 188 slice 3).
          x_s, y_s = step[8..].split(':')
          pin_body_pointer!(x_s.to_i, y_s.to_i)
        elsif step.starts_with?("divider-gesture:")
          # "divider-gesture:x1:y1:x2:y2" -- a press at (x1, y1), a move to
          # (x2, y2) while held, and a release there, each offered to the
          # dividers as one frame of the live pointer
          # (`#drive_splitters_at!`). `split-drag:` and `context-split-drag:`
          # say which divider to take hold of; this one lets the dividers
          # decide whether the press is theirs, which is the question for
          # a press somewhere else, such as on a tree row (plan 285,
          # CONTEXTGRAB). Only the dividers see it: no row is selected and
          # nothing is dragged.
          x1, y1, x2, y2 = step[16..].split(':').map(&.to_i)
          drive_splitters_at!(x1, y1, true, true)
          drive_splitters_at!(x2, y2, false, true)
          drive_splitters_at!(x2, y2, false, false)
          recompute_layout!
        else
          # Plan 185's removal steps, asked here so `#run_script_step`
          # stays under ameba's bound.
          return run_remark_remove_step?(step)
        end
        true
      end

      # "hold:<job>" / "release:<job>" (plan 196 S3, ADR-0051 D3): a job
      # called <job> keeps its result parked instead of applied, so the
      # frame shows the state the window is in while that job is still
      # running, on the same frame every run. Same family as `wait:`.
      # `release:` applies whatever was parked. Test hooks too, so reached
      # from `#run_hook_step?`, which keeps `#run_script_step` inside its
      # cyclomatic budget.
      private def run_job_step?(step : String) : Bool
        if step.starts_with?("hold:")
          @jobs.hold(step[5..])
        elsif step.starts_with?("release:")
          @jobs.release(step[8..])
        else
          return false
        end
        true
      end

      # The two attach steps. "attach:/path" is the file browser's outcome
      # (`#attach_file!`, the real settings threshold). "attach-large:/path"
      # stores the file as a large (tier-2) file whatever its size, as a
      # 64 MiB fixture cannot be: only a large file has one shared name, so
      # only it reaches ADR-0056's rename recognition and the same-file
      # conflict row it queues.
      private def run_attach_step?(step : String) : Bool
        if step.starts_with?("attach-large:")
          attach_large!(step[13..])
        elsif step.starts_with?("attach:")
          # And the offer that confirm opens for an SVG (plan 418 slice 1b).
          attach_file!(step[7..]).try { |svg| offer_svg_pictures!(svg, step[7..]) }
        elsif step.starts_with?("shortcut-origin:")
          # D2: every shortcut, as a drain from that machine leaves it --
          # see `#script_shortcut_origin!` (app_attachments.cr).
          script_shortcut_origin!(step[16..])
        else
          return run_updates_step?(step)
        end
        true
      end

      private def run_script_step(step : String) : Nil
        return if run_hook_step?(step)
        return if run_pointer_step?(step)
        # "drag:x1:y1:x2:y2" -- picks up whatever's at (x1,y1) and drops
        # it at (x2,y2), computed the same way a real mouse-down/move/up
        # would (`tree_item_at` + `TreeView#drop_target` +
        # `commit_drag`), just without needing intermediate frames the
        # way a real drag's threshold detection does -- there's no
        # partial-drag state to script here, only the outcome.
        if step.starts_with?("drag:")
          x1, y1, x2, y2 = step[5..].split(':').map(&.to_i)
          if item_id = tree_item_at(x1, y1)
            scripted_drag_lifts!(x1, y1, item_id)
            @tree.select_item(item_id)
            # `#aim_drag!`, as a real drag aims: outside the tree pane there
            # is no target (#582), and `#commit_drag` then moves nothing.
            aim_drag!(item_id, x2, y2)
            commit_drag(@drag_target)
            @drag_target = nil
          end
          return
        end
        # "drag-hover:x1:y1:x2:y2" -- same pickup/target math as "drag:"
        # but leaves the drag in progress (`@drag_item_id`/`@drag_target`
        # set, nothing committed) for the captured frame instead of
        # releasing it -- the only way to render the actual
        # insertion-line/dashed-row/highlighted-parent visual, since
        # every other scripted mutation captures the frame *after* it
        # lands, not mid-gesture.
        #
        # It lifts and aims as `drag:` does (plan 285 backlog, CLICKROUTE's
        # remainder): a pickup a real press would not lift is refused, and
        # the target is `#aim_drag!`'s, so a held frame over the body pane
        # shows no target, as a real held drag there has none (#582).
        if step.starts_with?("drag-hover:")
          x1, y1, x2, y2 = step[11..].split(':').map(&.to_i)
          if item_id = tree_item_at(x1, y1)
            scripted_drag_lifts!(x1, y1, item_id, "drag-hover") # rule:draghoverlifts
            @drag_item_id = item_id
            @tree.select_item(item_id)
            # The raised copy's grab point and pointer (Open 365).
            carry_from!(x1, y1, x2, y2)
            aim_drag!(item_id, x2, y2) # rule:draghoveraims
          end
          return
        end
        # "tree-press:x:y", "tree-move:x:y:after", "tree-release:after"
        # -- Open 365's press and hold, through the three methods the
        # real mouse calls (`App#handle_tree_mouse`), so a scenario can
        # reach the lift, the early move and the drag only the way a
        # hand can. `after` is seconds since the press: a script runs
        # before the first frame, so `@elapsed` stands still and the
        # hold has to be stated rather than waited out. A `tree-move:`
        # is one frame with the button down; a hold is a `tree-move:`
        # that has not moved.
        return if run_tree_press_step?(step)
        # "matrix-drag:x1:y1:x2:y2" -- #325's quadrant drag, on
        # `"drag:"`'s exact terms one pane over: pick the task up at the
        # first point, resolve the quadrant under the second, commit.
        #
        # Both halves go through the same two methods a real gesture
        # does (`#matrix_task_at`, `#matrix_quadrant_at`), so a scenario
        # cannot reach a drop the mouse could not -- notably a release
        # over the gap between the two bands, which resolves to no
        # quadrant here exactly as it does there, and writes nothing.
        #
        # **What this cannot see is raylib's polling**, and the same
        # sentence is true of `"drag:"`: `#run_script` replays its steps
        # before the first frame exists, so a press the frame loop drops
        # is structurally invisible to it. That is why this feature
        # landed with an xdotool pass against the real binary as well.
        #
        # Both steps take `#handle_matrix_mouse`'s guards first
        # (`#scripted_matrix_drag_lifts!`, plan 285 backlog, CLICKROUTE's
        # remainder), so neither can show a drag a real press would not make.
        if step.starts_with?("matrix-drag-hover:")
          x1, y1, x2, y2 = step[18..].split(':').map(&.to_i)
          scripted_matrix_drag_lifts!(x1, y1, x2, y2, "matrix-drag-hover")
          if task = matrix_task_at(x1, y1)
            @matrix_drag_task = task
            @matrix_drag_target = matrix_quadrant_at(x2, y2)
          end
          return
        end
        # "matrix-drag:x1:y1:x2:y2" -- the same pickup and target, then
        # released. `matrix-drag-hover:` above is tested first because
        # its prefix contains this one's.
        if step.starts_with?("matrix-drag:")
          x1, y1, x2, y2 = step[12..].split(':').map(&.to_i)
          scripted_matrix_drag_lifts!(x1, y1, x2, y2, "matrix-drag")
          if task = matrix_task_at(x1, y1)
            if target = matrix_quadrant_at(x2, y2)
              assign_matrix_task!(task, target)
            end
          end
          return
        end
        # "matrix-wheel:x:y:notches" -- #332's wheel, turned `notches`
        # times at (x, y). Positive scrolls down, which is the sign a
        # reader means by "scroll down" and the opposite of raylib's --
        # `Raylib.get_mouse_wheel_move` reports +1 for a push *away*
        # from you, which every consumer in this codebase immediately
        # negates. A scenario should not have to know that, so the
        # negation is here and `matrix-wheel:...:1` moves the cell's
        # contents up by `MATRIX_WHEEL_ROWS`.
        #
        # Through `#handle_matrix_wheel` -- the same method a real wheel
        # reaches, resolving the quadrant with the same
        # `#matrix_scroll_quadrant_at` -- so a step cannot scroll a cell
        # the pointer could not, and a step over the gutter, a rule or a
        # header scrolls nothing here exactly as it does there.
        #
        # **What this cannot see is raylib's polling**, the sentence
        # every gesture step in this file carries: `#run_script` replays
        # its steps before the first frame exists, so it never touches
        # `Raylib.get_mouse_wheel_move` at all. A wheel over a specific
        # quadrant is the same class of gesture as #325's drag and
        # landed with the same xdotool pass against the real binary.
        if step.starts_with?("matrix-wheel:")
          x_s, y_s, n_s = step[13..].split(':')
          handle_matrix_wheel(x_s.to_i, y_s.to_i, -n_s.to_f32)
          return
        end
        # "calendar-wheel:x:y:notches" -- #374's wheel, turned `notches`
        # times at (x, y). The sign convention and the negation are
        # `matrix-wheel:`'s directly above, copied rather than shared
        # because the two steps mean different things by a notch:
        # positive over the *agenda* scrolls its contents up, and
        # positive over the *grid* pages to the next month.
        #
        # That is the whole reason this step exists rather than reusing
        # the matrix's: one gesture with two meanings resolved by where
        # the pointer is, so a scenario has to be able to put it in both
        # bands. Through `#handle_calendar_wheel`, the same method a
        # real wheel reaches, so a step cannot page a calendar the
        # pointer could not.
        #
        # **What this cannot see is raylib's polling**, the sentence
        # every gesture step in this file carries: `#run_script` replays
        # its steps before the first frame exists and never touches
        # `Raylib.get_mouse_wheel_move`.
        if step.starts_with?("calendar-wheel:")
          x_s, y_s, n_s = step[15..].split(':')
          handle_calendar_wheel(x_s.to_i, y_s.to_i, -n_s.to_f32)
          return
        end
        return if run_wheel_or_remote_step?(step)
        # "split-drag:x" -- moves the tree/body divider to x, the way a
        # real mouse moves it: press on the divider where it is drawn,
        # move to x while held, release. Three calls to
        # `#drive_tree_divider!`, the method `App#update` calls once per
        # frame with the live pointer, because a real drag is three frames
        # of exactly these arguments -- notably *not* `@splitter.position =`,
        # which does not exist and should not: a step that could put the
        # divider outside its limits would photograph a layout no user
        # can reach, and the clamp is the whole subject of ticket #174.
        # Pressing at the drawn edge rather than at `@splitter.position`
        # matters once the window has clamped the tree: the two differ
        # then, and only the drawn one is under a person's pointer
        # (plan 285, TREEOVERFLOW).
        #
        # Argument-taking, so it cannot be a zero-argument entry in
        # `@actions` -- the same fact `"click:x:y"` and `"type:"` live
        # with. `recompute_layout!` afterwards because every number a
        # later step hit-tests against is a function of the divider, and
        # `#run_script` only recomputes on the way *into* a step: without
        # this, `"split-drag:200,click:100:200"` would resolve its click
        # against the 380px layout the drag just replaced.
        if step.starts_with?("split-drag:")
          x = step[11..].to_i
          drive_tree_divider!(@tree_pane_width, true, true)
          drive_tree_divider!(x, false, true)
          drive_tree_divider!(x, false, false)
          recompute_layout!
          return
        end
        # "context-split-drag:w" -- the same gesture on the CONTEXT
        # column's divider (#451): press on its edge as drawn, move while
        # held, release, through `#drive_context_divider!` as a pointer
        # would be. `split-drag:` directly above covers why this is three
        # frames and not an assignment, and why `recompute_layout!` has
        # to follow.
        #
        # A **width**, not an x, so a scenario that wants a 300px column
        # says `context-split-drag:300` and never has to know how wide
        # the window it is being photographed in happens to be, which is
        # what keeps such a scenario readable beside the `800x450` and
        # `500x300` ones in `scenarios.tsv`. The width is turned into the
        # x that would leave it, and the drag clamps that to what this
        # window can afford, so a scenario cannot photograph a column no
        # real drag could have produced (plan 285, CONTEXTGRAB).
        if step.starts_with?("context-split-drag:")
          x = @window_w - step[19..].to_i
          drive_context_divider!(@window_w - effective_context_pane_w, true, true)
          drive_context_divider!(x, false, true)
          drive_context_divider!(x, false, false)
          recompute_layout!
          return
        end
        # "right-click:x:y" -- opens the tree context menu on the row
        # at (x,y), through the very same `open_context_menu_at` a real
        # right-click in `#handle_tree_mouse` calls. Same shape and same
        # reason as `"click:x:y"` above: a coordinate-taking gesture
        # can't be a zero-argument entry in `@actions`, but it still
        # gets exactly one implementation. What this step deliberately
        # does *not* do is fake a mouse event: it reaches the open
        # menu, not an entry inside it. Choosing an entry is still
        # `#update_context_menu` reading `MouseButton::Left.pressed?`
        # on a real frame -- the half a scripted run cannot manufacture
        # (which is what the live xdotool pass this landed with was
        # for). That half is no longer *unreachable* now the menu is a
        # `PopupMenu` whose rows are plain geometry, since a hit test
        # on plain geometry is something a step could drive; it simply
        # has no step yet.
        if step.starts_with?("right-click:")
          x_s, y_s = step[12..].split(':')
          scripted_right_click(x_s.to_i, y_s.to_i)
          return
        end
        # "remove-attachment:n" -- the CONTEXT
        # column's ATTACHMENTS rows by index into `@attachments` (the
        # order `Attachments#list` returns, which is `ORDER BY
        # filename` across all three storage shapes, so `n` means the
        # same row on every run).
        #
        # `remove-attachment:n` is index-taking rather than
        # zero-argument, which is what keeps it out of `@actions` -- the
        # same fact `"click:x:y"` and `"add-cursor:x:y"` live with. It
        # calls the very method a mouse press calls
        # (`app_attachments.cr`'s `#remove_attachment`), one layer below
        # the hit test rather than around it: `"click:x:y"` already
        # exercises the hit test itself through `#handle_click`, so
        # between the two nothing on the real path goes unscripted and
        # nothing is reimplemented for the harness. Adding the *bytes*
        # half is the point of having it at all -- it is a mutation a
        # golden can photograph the result of.
        #
        # **`open-attachment:n` is no longer one of these** (#87). It
        # became a registered `@actions` family the moment an inline
        # image had to carry it as a *name* -- a thumbnail's click and a
        # scripted step now resolve the same string in the same table,
        # which is the property this file's own header is written
        # around, and which the special case here quietly did not have.
        # `MAX_ATTACHMENT_OPENS` (app_images.cr) is the bound, on
        # `todo-toggle:`'s pattern.
        if step.starts_with?("remove-attachment:")
          remove_attachment(step[18..].to_i)
          return
        end
        # "attach:/path/to/file" -- the whole remainder is the path,
        # unsplit, since a path may legitimately contain a colon (it
        # may not contain a comma: the outer script splits on that, the
        # same limitation every step here has). Goes through
        # `#attach_file!`, which is exactly what confirming the file
        # browser calls, so a scenario reaches the real
        # `Attachments#add_file` with the real settings threshold
        # rather than a harness-only insert. Both attach steps are in
        # `#run_attach_step?`, for ameba's complexity limit.
        return if run_attach_step?(step)
        # "drop:/path/to/file" (ticket #269) -- the whole remainder is the
        # path, unsplit, on "attach:"'s precedent exactly. Goes through
        # `#drop_file!`, which is what a real OS drop lands in via
        # `#handle_dropped_files!`, so a scenario reaches the real
        # attach-plus-tag gesture with the real settings threshold rather
        # than a harness-only insert. The two are deliberately separate
        # steps and not one: `attach:` is the file browser's outcome (no
        # tag), `drop:` is the window's (tag at the caret), and a scenario
        # that can name only the one it means is the property this file's
        # dispatch table exists to keep.
        if step.starts_with?("drop:")
          drop_file!(step[5..])
          return
        end
        # "cold-import-link:burl://import/..." (#520 S3) -- what `ui.cr`
        # does with an import link when no running burl took it: the
        # picker, or the same-machine refusal in the footer. The same
        # method `ui.cr` calls, so a scenario photographs the real
        # outcome rather than a harness-only copy of it. The link may
        # contain colons and slashes; the whole remainder is the URL.
        #
        # "unheld-note-link:burl://note/..." (#520 N2) is its sibling: a note
        # link no running burl and no recent notebook holds -- the empty
        # window, saying so in its footer. One branch for both, so the
        # dispatch below stays under ameba's complexity limit.
        return if run_link_arrival_step?(step)
        # "remote-write:row:text" (#338) -- ADR-0015's *second* writer,
        # in this process, against the note the body pane has open.
        #
        # It is the one state in this file a script genuinely could not
        # reach, and the reason is structural rather than an oversight:
        # a concurrent-write conflict needs two writers holding one file
        # and a render scenario is one process with one database handle.
        # Every other way of producing a marked line is worse. Inserting
        # a `write_conflicts` row by hand would photograph a shape the
        # merge might have stopped producing -- exactly #205's failure,
        # a check that reports `ok` forever -- and it is the *merge's*
        # decision, not the row, that #338 changed.
        #
        # So this reaches the real path: `Notes#merge_body`, the same
        # method `burl_note_set_body` calls, with `Blocks::Side::Theirs`
        # and a base that is genuinely stale. The staleness is where the
        # honesty is. `@body_base` is the block list the open buffer was
        # built from, so snapshotting it *before* the flush and handing
        # it over afterwards is precisely an assistant that read the note,
        # thought about it, and wrote back while somebody was typing --
        # which is the sequence the ticket was filed off.
        #
        # The flush in the middle is not a convenience either. The
        # collision branch only fires when both sides have moved since
        # base, so the person's edit has to be *in* `blocks` before the
        # remote write arrives; a scenario that typed and did not save
        # would take the ordinary "only the buffer moved" arm and queue
        # nothing.
        # `"rich-image:src"` -- put an image span at the caret in a
        # richtext body, with `src` as its source (#91).
        #
        # **This seeds a span. It is not a gesture, and it must not be
        # mistaken for one.** #91 names two real affordances -- drag an
        # image in, and repoint an existing one at a different
        # attachment or path -- and neither exists yet. When drag-in
        # lands it needs **its own scenario exercising the real drop**;
        # this verb does not cover it and must not be cited as covering
        # it. Two scenarios testing two different things is fine; one
        # standing in for the other is the shape this project has
        # already written down, where a scripted dispatch stood in for a
        # gesture nobody had tested.
        #
        # It exists on `"remote-write:"`'s standing, one branch below:
        # **the corpus needs a state the UI cannot yet produce.** The
        # subject of the scenarios that use it is the DRAW -- what a
        # richtext image looks like when its source resolves and when it
        # does not -- and how the note came to have the span is not what
        # they assert.
        #
        # The alternative was seeding the fixture, and the cost that
        # ruled it out is recurring rather than one-time: an image in the
        # shared demo note puts a marker into **24** frames that have no
        # interest in images -- measured off the manifests, not guessed --
        # and every later change to the anchor, the failure label or the
        # scale re-records all 24 again, each re-record a chance for a
        # real mover to hide among them.
        #
        # All three -- `rich-image:`, `remote-write:` and `remote-line:` --
        # are dispatched by `#run_state_step`, which keeps this method
        # under ameba's complexity bound.
        return if run_state_step(step)
        # "select:x1:y1:x2:y2" and "read-select:x1:y1:x2:y2" -- see
        # `#run_select_step`.
        return if run_select_step(step)
        # "add-cursor:x:y" -- Ctrl+click, routed as a real one is
        # (`#scripted_add_cursor`). Same colon-separated shape as
        # "click:x:y", and for the same reason: the outer script splits
        # on comma.
        if step.starts_with?("add-cursor:")
          x_s, y_s = step[11..].split(':')
          scripted_add_cursor(x_s.to_i, y_s.to_i)
          return
        end
        # "type:hello" -- one `#type_char` per character, which is
        # literally the body of the real `GetCharPressed` drain loop
        # in `#update_edit_body`. It used to call
        # `TextEditor#insert_char` here directly; that was the same
        # thing only for as long as there could be one cursor, and a
        # scripted "type" that fed a single hardcoded cursor while
        # the real keyboard fed every one of them would be a harness
        # verifying a path no user takes. `#type_char` is the no-op
        # outside EditBody mode now, so this step behaves like a real
        # keypress in Tree/Rename too (nothing listens for chars).
        if step.starts_with?("type:")
          step[5..].each_char { |c| type_char(c) }
          return
        end
        # "clipboard:some text" -- puts text on the clipboard, which is
        # the one thing a paste scenario needs and the one thing no
        # action in this table can be: the text is an argument, exactly
        # like `"type:"`'s is, so it cannot be a zero-argument entry
        # (the same fact `"click:x:y"` and `"attach:path"` live with).
        #
        # This step is deliberately *not* a back door into the paste
        # path -- it plays the part of the **other application**, the
        # one that did the copying, and the paste itself still goes
        # through `@actions["paste"]` like a real Ctrl+V. It writes
        # through `RaylibWidgets::Clipboard.write`, so under the render
        # harness (which runs against a real Xvfb) it goes out to
        # raylib/GLFW and comes back in through the same
        # `Raylib.get_clipboard_text` binding a real paste reads --
        # including the `Char*`-to-`UInt8*` cast that #8 records as its
        # own bug. Installing a fake provider here would be simpler and
        # would stop exercising precisely that.
        #
        # The cost, stated rather than hidden: on a machine with a real
        # `DISPLAY` (`nix run .#verify-render`) this replaces the
        # developer's system clipboard for the length of the run. `env
        # -u DISPLAY` avoids it, which is already the recipe for
        # recording goldens.
        #
        # A literal `\n` means a real newline. The script format is one
        # comma-separated line, so a multi-line clipboard is otherwise
        # inexpressible -- and a multi-line clipboard is the whole
        # point of the paste rule (`#clipboard_single_line`). Same
        # escape, and same reasoning, as `rules.cr`'s `body_text`.
        if step.starts_with?("clipboard:")
          RaylibWidgets::Clipboard.write(step[10..].gsub("\\n", "\n"))
          return
        end
        # "follow-link:burl://note/<id>#L3" -- follow a burl address
        # (#458) as though it had been clicked in a body.
        #
        # A parameterised step rather than an entry in `@actions`,
        # because every action in that table is zero-argument and this
        # one is entirely about its argument -- the same reason
        # `clipboard:` and `right-click:` are steps.
        #
        # It enters through `App#follow_burl_link!`, which is the method
        # the click path calls, so a scenario exercises the resolution
        # and the caret move rather than a parallel copy of them. What
        # it deliberately does *not* exercise is the hit test that finds
        # the link in body text: `#follow_external_link_at?` needs a
        # pixel, and a scenario aiming at one would be #464's bug. The
        # colouring and the hit test are covered by the frame that draws
        # a `burl://` run instead.
        if step.starts_with?("follow-link:")
          follow_burl_link!(step[12..])
          return
        end
        # "wait:5" -- advances the autosave clocks by that many
        # seconds of *synthetic* time, without acting on the result.
        # The next `#update` ticks them again with a real frame's `dt`,
        # finds the save due, and announces it exactly as if the user
        # had stopped typing for five seconds.
        #
        # Synthetic rather than a real sleep because that is precisely
        # what `Autosaver` was built for (see its own comment: explicit
        # elapsed-time ticks, no clock of its own), and because a
        # scenario that slept five seconds per capture would add
        # minutes to every render run. Same family as
        # `"drag-hover:"` above: a primitive whose only purpose is
        # reaching a state the app really passes through but that
        # nothing else can hold still long enough to photograph.
        if step.starts_with?("wait:")
          seconds = step[5..].to_f
          @body_autosaver.tick(seconds)
          @tail_autosaver.tick(seconds)
          # ...and the open note's dwell (plan 409 slice 4), so a scenario
          # can stay on a note long enough for its leave to count.
          @seen_dwell.tick(seconds)
          # ...and plan 369's Updates view, whose day and week roll (F3).
          script_updates_wait!(seconds)
          # ...and the tree tooltip's wait, for a `tree-hover:` pointer.
          wait_tree_tooltip(seconds)
          # ...and the nav tree bar's hold, so a scenario can let it run out.
          wait_tree_bar(seconds)
          # ...and the author card's, for a `pointer:` one.
          wait_author_card(seconds)
          # ...and a bad date's box (note 2910).
          wait_bad_date(seconds)
          # ...and a recipe step card's (RL8 unit 7).
          wait_recipe_hover(seconds)
          # ...and the pass that reads a recipe's names (slice NAMES).
          wait_recipe_names(seconds)
          return
        end
        unless action = @actions[step]?
          STDERR.puts "burl: unknown script action #{step.inspect}"
          STDERR.puts "  known actions: #{known_action_names.join(", ")}, or click:x:y / pointer:x:y / right-click:x:y / add-cursor:x:y / select:x1:y1:x2:y2 / drag:x1:y1:x2:y2 / drag-hover:x1:y1:x2:y2 / tree-press:x:y / tree-bar-press:x:y / tree-move:x:y:after / tree-release:after / tree-hover:x:y / tree-wheel:notches / read-scroll:row / to-accept-scroll:lines / split-drag:x / context-split-drag:width / divider-gesture:x1:y1:x2:y2 / type:text / clipboard:text / wait:seconds / hold:job / release:job / attach:path / remove-attachment:n / remote-write:row:text / remote-line:id[:text] / annotate:row:text / line-hover:row / remark-toggle:row / remark-begin:row / remark-plus:row / remark-commit / remark-cancel / remote-delete:row / attribute-all:client:author:host[:copy[:theirs]] / shortcut-origin:machine"
          Raylib.close_window
          @db.close
          exit 2
        end
        action.call
      end

      # `@actions`' keys for the "you meant one of these" line, with
      # each indexed family collapsed to one `name:0..N` entry.
      #
      # Four families are registered by index now -- `open-recent`,
      # `spell-suggest`, `theme-slot` and #176's `todo-toggle` -- and
      # the last of them alone is 512 names. Listed one per name they
      # bury the forty entries somebody scanning this line is actually
      # looking for, which turns the one diagnostic a mistyped scenario
      # gets into something nobody reads. The range says strictly more
      # than the names did anyway: it is the *bound*, which is the half
      # of an indexed action a caller can get wrong.
      private def known_action_names : Array(String)
        families = Hash(String, Int32).new
        plain = [] of String
        @actions.each_key do |name|
          if (colon = name.rindex(':')) && (index = name[(colon + 1)..].to_i?)
            stem = name[0...colon]
            families[stem] = {families[stem]? || 0, index}.max
          else
            plain << name
          end
        end
        (plain + families.map { |stem, max| "#{stem}:0..#{max}" }).sort
      end
    end
  end
end

require "./app_script_routes"
require "./app_script_opening"
