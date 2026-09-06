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
        # #338: the conflict mark in the body's left gutter, which is
        # inside the body pane and is not text. Opens the resolver for
        # that line without moving the caret.
        ClickBodyGutter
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
                            on_gutter : Bool = false) : Gesture
        return Gesture::ToolbarButton if left_pressed && on_toolbar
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
        return Gesture::RightClickInBody if right_pressed && in_body_pane
        # The panes, not their x-bands (#217).
        if right_pressed && (panes.tree.contains?(x, y) || panes.context.contains?(x, y))
          return Gesture::LeaveAndRightClick
        end
        if left_pressed && !in_body_pane
          return Gesture::ClickContextControls if in_context_controls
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
      def self.body_caret(left_pressed : Bool, left_down : Bool,
                          shift : Bool, accel : Bool,
                          in_body_pane : Bool,
                          word_selected : Bool) : Caret
        # A press is not a drag on its own frame -- raylib reports the
        # button as both `pressed?` and `down?` for the frame it goes
        # down, and the two arms mean different things.
        dragging = left_down && !left_pressed
        return Caret::Ignore unless (left_pressed || dragging) && in_body_pane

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
    end
  end
end
