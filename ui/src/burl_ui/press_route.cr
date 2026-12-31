require "./layout"

module Burl
  module UI
    # Where a mouse press lands while the caret is in the body pane
    # (#235) -- the decision `App#update_edit_body` used to make inline,
    # in among the raylib polls that make it unreachable from a spec.
    #
    # This module exists because of a specific, repeated failure, and it
    # is worth naming it rather than describing the module as "testable
    # routing". `BURL_UI_SCRIPT`'s steps dispatch into `#handle_click`,
    # `#handle_right_click` and `App#build_actions` directly, in whatever
    # mode the app happens to be in. The real mouse does not: it is read
    # by `#update_tree` in `Mode::Tree` and by `#update_edit_body` in
    # `Mode::EditBody`, and *those* two methods decide whether a press
    # ever reaches a router at all. Four bugs have now lived in exactly
    # that gap -- #115, #210, #231 and #217 -- and every one of them was
    # green in the scripted scenarios throughout, because a scripted step
    # enters through a door the mouse cannot use. The suite was not
    # wrong; it was answering a different question.
    #
    # So the seam is drawn *at the mode-gated decision* and nowhere else:
    #
    #   - Above it, `App` still polls raylib. Nothing here reads a mouse.
    #   - Below it, the arms name the routers they hand off to
    #     (`LeaveAndClick` is `#handle_click`, `RightClickInBody` is
    #     `#handle_right_click`). Those routers are deliberately **not**
    #     modelled here, because a scripted step already reaches them --
    #     `click:x:y` has exercised `#handle_click`'s arm selection since
    #     #99. Restating that decision in a second place would add a
    #     second thing to keep in step and cover nothing new.
    #
    # The result is a table over plain data: (position, buttons,
    # modifiers, panes, a handful of geometry predicates) in, one arm
    # out. `press_route_spec.cr` asserts the arms; `app_body.cr` does
    # what the arm says and decides nothing else.
    #
    # What this module is not: it is not a claim that the gestures are
    # correct end-to-end. It says which arm a press lands in. Whether
    # `#position_body_cursor` puts the caret on the right character, or
    # `#select_word_on_double_click!` picks the right word, is somebody
    # else's spec and in `raylib-widgets` mostly already is. What #231
    # got wrong was the arm, and the arm is what is written down here.
    module PressRoute
      # What the press means before the editor's keyboard handling runs
      # -- the first of `#update_edit_body`'s two mouse blocks, every arm
      # of which ends the frame's mouse handling with a `return`.
      #
      # `Ignore` is the fall-through: the press (if there is one) is for
      # the caret, and `.body_caret` below is asked next. It is the only
      # arm that does not return.
      enum Gesture
        Ignore
        # The rich-text toolbar strip, which sits inside the body pane's
        # x range but above its text -- so it has to be answered before
        # anything that asks `in_body_pane?`.
        ToolbarButton
        # A recipe's RUN bar or panel (BARHIT), drawn over the foot of the
        # body pane, or a button the recipe draws in its text, a lint row's
        # fix or an Example line's run (BARHIT-SIBLINGS). Answered by
        # `#handle_click` with the editor kept open,
        # as `ClickContextControls` is: a button runs, and the rest of the
        # panel takes the press so it never reaches the text behind it.
        ClickRecipeRun
        # #338: the conflict mark in the body's left gutter, which is
        # inside the body pane and is not text. Opens the resolver for
        # that line without moving the caret.
        ClickBodyGutter
        # Plan 185 S2d: a card's `+ add remark` row, which hangs under a
        # line inside the body pane and is not text. Opens that card's
        # editor without moving the caret -- the gutter's argument, one
        # region over.
        ClickRemarkAdd
        # #115/#210: a right-click in the body offers spelling
        # suggestions, and the caret stays where it is.
        RightClickInBody
        # #210's other half: a right-click on a tree row or in the
        # CONTEXT column leaves the editor first, then routes.
        LeaveAndRightClick
        # #158/#160/#178: the CONTEXT column's REFLOW, EXTENSION and
        # TODO controls act on the buffer *being edited*, so this one
        # click-away exception routes without leaving `EditBody`.
        ClickContextControls
        # Click-away that also means something where it landed.
        LeaveAndClick
        # Click-away that does not: the divider, its gaps, the footer.
        Leave
        # Plan 369 slice 2: a press on one of the footer's targets. Leaves
        # the editor, then acts on the target -- asked before the leave,
        # against the footer as drawn, never replayed at its x after it.
        LeaveAndPressFooter
      end

      # What a press or a held button does to the caret -- the second of
      # the two mouse blocks, and the one #231 and #232 were both wrong
      # in.
      enum Caret
        Ignore
        # Ctrl/Cmd+click adds a cursor. The *hold* after it is `Ignore`,
        # which is load-bearing: a real click keeps the button down for
        # several frames, and letting those fall through to `DragExtend`
        # collapses every cursor back onto one in the same gesture.
        #
        # #98 is that same sentence about a press on the *toolbar*, and
        # `toolbar_press` below is its swallow. Three arms here now exist
        # only because a real press is several frames long.
        AddCursor
        # Shift+click (#232): extend the existing selection to the
        # pointer, keeping its anchor. Above the plain arm on purpose --
        # Shift+double-click must not also word-select, since the two
        # gestures want opposite things from the same press.
        ExtendToPointer
        # The plain press: put the caret here, then ask whether this
        # press completes a double-click on the same word (#231).
        PlaceAndSelectWord
        # The frames after a plain press, with the button still down.
        DragExtend
      end

      # The first block's arm.
      #
      # `panes` is asked directly rather than handed in as booleans,
      # because #217's bug *was* the geometry: the right-click gate read
      # `x < tree_pane_width || x >= context_pane_x`, which is true of
      # every pixel in the footer as well, and the two lines that leave
      # the editor run inside that gate and before any routing -- so a
      # right-click on the save-state text flushed the note to disk and
      # threw the user out of the editor to reach a router that then
      # declined the click. Passing the rectangles means a spec can put
      # a press on the footer and read the answer.
      #
      # `in_body_pane` stays a plain `Bool` and is `App#in_body_pane?`'s
      # answer, not `panes.body.contains?`: that predicate has a
      # different top edge (`TEXT_TOP`, above which the toolbar lives)
      # and additionally refuses when no note is open. It is geometry
      # this module does not own, and copying it here would be the
      # second-copy bug one level down.
      #
      # `on_toolbar` and `in_context_controls` are the same shape --
      # `App`'s own hit tests, reduced to the yes/no this table consults.
      # Their *geometry* is therefore not covered by any spec over this
      # module; what is covered is that the arms are asked in the right
      # order, which is where the bugs were.
      def self.body_gesture(x : Int32, y : Int32,
                            left_pressed : Bool, right_pressed : Bool,
                            panes : Layout::Panes,
                            in_body_pane : Bool,
                            on_toolbar : Bool,
                            in_context_controls : Bool,
                            on_gutter : Bool = false,
                            on_search_surface : Bool = false,
                            on_remark_add : Bool = false,
                            on_footer_target : Bool = false,
                            on_recipe_run : Bool = false,
                            on_pane_chrome : Bool = false) : Gesture
        return Gesture::ToolbarButton if left_pressed && on_toolbar
        # The RUN bar covers the text, the gutter and any card under it, so
        # it is asked before each of them. The toolbar is drawn over it and
        # stays first.
        return Gesture::ClickRecipeRun if left_pressed && on_recipe_run
        # #338's conflict mark, and it is second for the reason the
        # toolbar is first: it is inside the body pane's rectangle, so
        # `in_body_pane` says yes to it, and everything below would
        # answer a press there as a press on text. It cannot collide
        # with the toolbar (that strip is above the first line, this
        # column is to the left of every line), so the order between the
        # two is arbitrary and this just picks one.
        #
        # **This arm is why #338 needed a live pass.** The mark's click
        # was written into `App#handle_click`, which is where a scripted
        # `click:x:y` lands and where every mouse press in `Mode::Tree`
        # lands -- so a render scenario would have photographed it
        # working. In `Mode::EditBody` a press inside the body pane
        # never reaches that method at all; it is routed here, and
        # without this line it fell through to the caret block and put
        # the cursor at column 0 of the marked line. Four bugs already
        # lived in this exact region for the identical reason (#115,
        # #210, #231, #217); this is the fifth, found the same way.
        return Gesture::ClickBodyGutter if left_pressed && on_gutter
        # The same shape as the gutter, and for the same reason: the row
        # is inside the body pane, so below this a press on it would be a
        # caret press on whatever buffer line sits behind the card.
        return Gesture::ClickRemarkAdd if left_pressed && on_remark_add
        return Gesture::RightClickInBody if right_pressed && in_body_pane
        # The panes, not their x-bands (#217) -- and the search drawer
        # beside them since #510, because it is a surface with its own
        # right-click and it is in neither pane. A chip's exclusion
        # (#499, #507) is the drawer's only gesture for that button, and
        # without this it was dead for as long as a note was open for
        # editing.
        if right_pressed && (on_search_surface ||
           panes.tree.contains?(x, y) || panes.context.contains?(x, y))
          return Gesture::LeaveAndRightClick
        end
        if left_pressed && !in_body_pane
          return Gesture::ClickContextControls if in_context_controls
          # The footer's targets (plan 369 slice 2, burl-support's F1). Leaving
          # the editor re-lays the footer out and they move, so the click-away
          # below, replayed at this x after the leave, hit-tested a layout that
          # was never drawn: swallowed between the panes, and past CONTEXT's x
          # whatever had moved under it. `on_footer_target` is the footer as
          # drawn this frame, asked before the leave.
          return Gesture::LeaveAndPressFooter if on_footer_target
          # A control outside the panes that stays where it is when the
          # editor closes: the path row, the pairing strip. Wherever it
          # stands, it is left and then pressed.
          return Gesture::LeaveAndClick if on_pane_chrome
          # The drawer, before the x-band below and **because of it**
          # (#510). The band below routes a click-away that lands on
          # something and the `Leave` under it one that lands on nothing,
          # and the comment on that arm enumerates "nothing" as the
          # divider, its two gaps and the footer. That enumeration was
          # written before the strip existed (#496, #507): the strip
          # spans the whole width, below all of them, so part of it falls
          # in the band that routes nowhere. Measured at 800x450, the
          # `Find` field is `376..645` and the dead band is
          # `panes.tree.w`..`panes.context.x`, i.e. 380..580 -- so
          # clicking the field while editing a body left the editor and
          # did not focus the field, and the same for whatever else the
          # strip draws in those two hundred pixels.
          return Gesture::LeaveAndClick if on_search_surface
          # The left button keeps its x-only test on purpose, and that is
          # not #217 left half-fixed: the click-away here is
          # unconditional -- a press anywhere outside the body pane
          # leaves the editor, footer included -- so there is no gate to
          # tighten, only a routing call that is already narrower than
          # the exit. `panes.tree.w` is `App#tree_pane_width` and
          # `panes.context.x` is `App#context_pane_x`; both are reads of
          # this same row, so asking the row is one fact instead of two.
          return Gesture::LeaveAndClick if x < panes.tree.w || x >= panes.context.x
          return Gesture::Leave
        end
        Gesture::Ignore
      end

      # The second block's arm.
      #
      # `word_selected` is the `@body_word_selected` latch *after* the
      # clear a press performs, which is the order `App` calls these in.
      # It only decides the hold frames: every arm a press can reach is
      # settled above it.
      #
      # `toolbar_press` is `@body_toolbar_press`, the same shape one
      # gesture over: it is true for the frames a press that landed on
      # the rich-text toolbar is still held down for. `#body_gesture`
      # answers that press's *first* frame above and returns, so without
      # this the remaining frames arrive here as an ordinary hold, and
      # `in_body_pane` says yes to the toolbar strip -- it sits inside
      # the pane's x range and, from `TEXT_TOP` down, inside its y range
      # too. So the drag path moved the selection's active end to
      # wherever the pointer was, and the style the *next* button
      # applied landed on a different run than the first one did. That
      # is #98, and nothing on screen showed it: the band stays drawn
      # and stays the right width.
      #
      # How much it costs depends on where the pointer ends up, which is
      # worth knowing because it is why the ticket's own table reads as
      # a one-character slip rather than as a disaster.
      # `App#body_position_at` answers nil above the first text row, so
      # a pointer that never moves at all, over a body scrolled to its
      # top, is the harmless case -- and it is the only case a perfectly
      # still harness can produce. A pointer that drifts a few pixels is
      # not harmless, and it drifts for a hand, and between two
      # `xdotool` invocations (HANDOFF says so in as many words).
      # Measured on the real binary before this line existed: a press on
      # **B** whose pointer moved into the text before the release
      # collapsed the selection outright, and the **I** that followed
      # applied nothing at all -- `[1,14) bold` with `italic:false`,
      # where the same gesture now stores both.
      #
      # It is a latch and not `on_toolbar`, deliberately. Asking where
      # the pointer *is now* would also swallow a press that began in
      # the text and swept up onto the strip, freezing a selection
      # mid-gesture; asking where the press *began* leaves that drag
      # alone, which is the edge the ticket names.
      def self.body_caret(left_pressed : Bool, left_down : Bool,
                          shift : Bool, accel : Bool,
                          in_body_pane : Bool,
                          word_selected : Bool,
                          toolbar_press : Bool = false) : Caret
        # A press is not a drag on its own frame -- raylib reports the
        # button as both `pressed?` and `down?` for the frame it goes
        # down, and the two arms mean different things.
        dragging = left_down && !left_pressed
        return Caret::Ignore unless (left_pressed || dragging) && in_body_pane
        # Above the modifiers rather than beside `word_selected` below,
        # because it has to hold for every one of them: Ctrl's hold is
        # already `Ignore`, but Shift's is a plain `DragExtend`, so a
        # toolbar click with Shift held would still have dragged.
        return Caret::Ignore if toolbar_press

        if accel
          # Ctrl swallows the hold as well as taking the press.
          left_pressed ? Caret::AddCursor : Caret::Ignore
        elsif left_pressed && shift
          Caret::ExtendToPointer
        elsif left_pressed
          Caret::PlaceAndSelectWord
        elsif word_selected
          # The hold after a successful word-select, swallowed so the
          # frames before the finger leaves the button cannot drag the
          # fresh selection back down to a point.
          Caret::Ignore
        else
          Caret::DragExtend
        end
      end

      # Does this frame's wheel scroll the body pane?
      #
      # One function for what used to be two lines in two files
      # (`#update_tree` and `#update_edit_body`), which is #217's actual
      # complaint: `Mode::Tree`'s copy was fixed to ask the pane
      # rectangle in #211 and the editor's copy was left reading
      # `x >= body_pane_x` -- a half-open x-band with no far edge and no
      # y bound at all, so a wheel over the CONTEXT column's backlink
      # list, or over the footer, scrolled the note underneath it.
      #
      # `BURL_UI_SCRIPT` has no wheel step at all, so neither copy was
      # ever reachable from a scenario in any mode.
      def self.wheel_scrolls_body?(x : Int32, y : Int32, wheel : Float32,
                                   panes : Layout::Panes, body_open : Bool) : Bool
        wheel != 0 && body_open && panes.body.contains?(x, y)
      end

      # A left press while a remark has the keyboard (plan 185 S2d,
      # frame C3): its box, its two buttons, or anywhere else. Outside
      # hands the keyboard back to the body and keeps the draft -- and
      # it is the arm this exists for, since every pixel that is not the
      # editor is outside, the body's own text included.
      enum RemarkPress
        InEditor
        Add
        Cancel
        Outside
      end

      # The buttons before the box: they sit on the box's last row, which
      # the box's rectangle (`App#remark_editor_rect`) includes. A nil box
      # is a card scrolled off or not drawn yet, so every press is outside.
      def self.remark_press(x : Int32, y : Int32,
                            box : {Int32, Int32, Int32, Int32}?,
                            add : {Int32, Int32, Int32, Int32}?,
                            cancel : {Int32, Int32, Int32, Int32}?) : RemarkPress
        return RemarkPress::Add if add && inside?(add, x, y)
        return RemarkPress::Cancel if cancel && inside?(cancel, x, y)
        return RemarkPress::InEditor if box && inside?(box, x, y)
        RemarkPress::Outside
      end

      private def self.inside?(rect : {Int32, Int32, Int32, Int32}, x : Int32, y : Int32) : Bool
        rx, ry, rw, rh = rect
        x >= rx && x < rx + rw && y >= ry && y < ry + rh
      end

      # Which of `#update_tree`'s mouse arms this frame's press lands in
      # (#510) -- the other half of the seam this module was built for,
      # and the half that was never built.
      #
      # The module comment above names `#update_tree` and
      # `#update_edit_body` as the two methods that decide whether a
      # press reaches a router at all, and names four bugs that lived in
      # that decision. Only the editor's half was modelled. **#510 is the
      # fifth bug in the gap, on the side that was left open**: the
      # search drawer had no arm in `#update_tree` at all, so in
      # `Mode::Tree` every gesture the strip has was inert -- both
      # toggles, the four kinds, `lines`, `Save as view...`, the
      # transient `x`, both fields, each group's `+ filter`, its
      # `any`/`all`, its chips' `x`es and its own, `+ group`, and both
      # chips' right-click exclusions. One defect with eighteen faces,
      # and every render scenario green throughout, for the reason this
      # module exists: `click:x:y` calls `#handle_click` directly and
      # never enters the method the defect lives in.
      enum TreePress
        # The search drawer: the strip, or the completion box floating
        # above it. `App#handle_click` / `App#handle_right_click`.
        ClickDrawer
        # A left press on a footer target that was drawn this frame:
        # #457's marked-line count or plan 409 slice 4's `changes`
        # chip. `App#handle_click`, which asks both first.
        ClickFooter
        # A left press in the body pane. `App#handle_click`.
        ClickBody
        # A right press in the body pane while the Updates view is up: the
        # view's row menu (plan 369 slice 5, "Convert to task"). `App#handle_right_click`.
        # Before this arm the press reached `#handle_tree_mouse`, which hit-tests
        # the tree pane alone, so only a scripted `right-click:` could open the
        # menu (plan 285, REVIEW 1698).
        RightUpdates
        # Either button in the CONTEXT column. Both, because it is the
        # one column where they mean two different things -- open, and
        # arm-then-remove.
        ClickContext
        # Everything else, **and every frame with no press in it**.
        #
        # `App#handle_tree_mouse` is not a click router; it is a
        # press/drag/release machine, and the other two thirds of it
        # answer `Left.down?` for a drag already in flight and
        # `Left.released?` for its end. Both of those are frames with no
        # press. So this arm has to be reachable without one, and an
        # `Ignore` arm that skipped the call would abandon a drag
        # between the press that began it and the release that commits
        # it.
        TreeMouse
      end

      # **The drawer is asked first, and that is not politeness.**
      #
      # The strip is below `content_h` and disjoint from every pane, so
      # on its own its order would not matter. The *completion box* is
      # not: it grows upward out of the filter field and is clamped to
      # the window, which puts it over the tree pane. Measured at
      # 800x450 with the offer open on an empty filter, the box is
      # `98,250 160x144` and the tree pane is `0,0 380x300`. Ask the
      # tree machine first and a press on a completion row is a tree
      # click on whatever row happens to be under it.
      #
      # That is the ordering `App#handle_search_click` already makes one
      # layer in, where the picker is asked before the strip's own
      # guard. This arm is that decision's outer half rather than a
      # second copy: `on_search_surface` arrives as one boolean, and
      # which row a press picked stays `App`'s question.
      #
      # **`#handle_matrix_mouse` is deliberately excluded rather than
      # forgotten.** Like `#handle_tree_mouse` it owns a
      # press/drag/release cycle, and it additionally replays a
      # zero-distance drag as a click on release -- a decision that
      # depends on what happened on earlier frames, which is not
      # something a pure function of this frame can make.
      # `#update_tree` gives it first refusal before asking this.
      #
      # `panes` is asked directly and `in_body_pane` arrives as a
      # `Bool`, both for the reasons `.body_gesture` gives above.
      def self.tree_press(x : Int32, y : Int32,
                          left_pressed : Bool, right_pressed : Bool,
                          panes : Layout::Panes,
                          in_body_pane : Bool,
                          on_search_surface : Bool,
                          on_footer_target : Bool = false,
                          updates_shown : Bool = false) : TreePress
        pressed = left_pressed || right_pressed
        return TreePress::ClickDrawer if pressed && on_search_surface
        # The footer is below `content_h` and in no pane, so before this arm
        # a press on one of its targets reached `#handle_tree_mouse`, which
        # hit-tests the tree pane alone, and was dropped: a scripted
        # `click:` reached `#handle_click` and passed, and a real pointer
        # did nothing (#457's count; measured on the real display,
        # `realdisplay/marked-count-gesture.sh`).
        # Disjoint from the drawer's strip, so its place after it is order
        # only. `on_footer_target` is false on any frame that drew no target.
        return TreePress::ClickFooter if left_pressed && on_footer_target
        return TreePress::ClickBody if left_pressed && in_body_pane
        return TreePress::RightUpdates if right_pressed && updates_shown && in_body_pane
        return TreePress::ClickContext if pressed && panes.context.contains?(x, y)
        TreePress::TreeMouse
      end
    end
  end
end
