require "./spec_helper"
require "../src/burl_ui/press_route"

# Which arm a mouse press lands in while the caret is in the body pane
# (#235) -- the layer `BURL_UI_SCRIPT` structurally cannot reach.
#
# The whole reason this file exists is that a green scenario suite has
# now been wrong about this exact region four times. #115, #210, #231 and
# #217 were all bugs in `App#update_edit_body`'s mouse handling, all four
# were found by a person with a mouse and xdotool, and all four were
# green in the render scenarios from the day they were introduced to the
# day they were fixed. That is not a gap in the scenarios' coverage of
# what they test; it is a property of where they enter. A `click:x:y`
# step calls `App#handle_click` directly, in whatever mode the app is
# in. The real mouse is read by `#update_tree` in `Mode::Tree` and by
# `#update_edit_body` in `Mode::EditBody`, and *those* two methods decide
# whether a press ever reaches `#handle_click` at all. Every one of the
# four bugs lived in that decision.
#
# So the test to keep applying to anything added here is not "does it
# pass" but **would it have caught #231** -- would it go red if the
# routing went back to what it was. Three of the groups below were
# checked that way rather than reasoned about: the pre-#231, pre-#232 and
# pre-#217 conditions were each reintroduced in `press_route.cr` and the
# named examples watched to fail. An example that has never failed for
# the reason it exists is a guess.
#
# What is deliberately **not** asserted here, so that nobody reads this
# file as more than it is:
#
#   - `App#handle_click` and `#handle_right_click`'s own arm selection.
#     Those are the routers this table hands off to, and a scripted step
#     already exercises them in every mode -- which is exactly why #99's
#     double-click scenarios passed while the gesture did not work. A
#     second model of them here would cover nothing and drift.
#   - The geometry predicates `App` supplies: `#in_body_pane?`,
#     `#rich_toolbar_button_at`, `#in_reflow_controls?` and its two
#     siblings. They arrive as booleans, so what is asserted is the order
#     the arms are asked in, not where their edges are.
#   - Where the caret actually lands, and which word gets selected.
#     `PlaceAndSelectWord` says the word check is asked; `raylib-widgets`'
#     own specs say what it answers.
#   - `Mode::Tree`'s press routing, and the keyboard. A press that
#     arrives in Tree mode goes straight to `#handle_click`, which is
#     script-reachable; the keyboard has no mode-gated router in front of
#     it at all.

private alias Gesture = Burl::UI::PressRoute::Gesture
private alias Caret = Burl::UI::PressRoute::Caret

# A real pane row rather than four rectangles invented here.
#
# `Layout.pane_row` is the same call `App#apply_pane_row!` makes, with
# `App::DIVIDER_GAP` (20) and the CONTEXT column's default width
# (`Settings::DEFAULT_CONTEXT_PANE_W`, 170) spelled out -- they are
# private to classes this file does not require. A 1280x720 window
# has `content_h == 720 - FOOTER_H == 700`, so every y at or past 700
# below is the footer, which is the surface #217 was about.
private PANES = Burl::UI::Layout.pane_row(
  window_w: 1280, content_h: 700,
  tree_pane_width: 320, divider_gap: 20, context_pane_w: 170,
)

# Somewhere unambiguous inside each pane, and one y in the footer.
private IN_TREE    = {PANES.tree.x + 40, 200}
private ON_DIVIDER = {PANES.divider.x + 4, 200}
private IN_BODY    = {PANES.body.x + 40, 300}
private IN_CONTEXT = {PANES.context.x + 40, 200}
private FOOTER_Y   = 710

private def gesture(x : Int32, y : Int32,
                    left_pressed = false, right_pressed = false,
                    in_body_pane = false, on_toolbar = false,
                    in_context_controls = false, on_gutter = false) : Gesture
  Burl::UI::PressRoute.body_gesture(x, y,
    left_pressed: left_pressed, right_pressed: right_pressed, panes: PANES,
    in_body_pane: in_body_pane, on_toolbar: on_toolbar,
    in_context_controls: in_context_controls, on_gutter: on_gutter)
end

# `left_down` defaults to `left_pressed` because that is what raylib
# reports: the frame a button goes down it answers yes to both, and a
# hold is the frames after it, where only `down?` is still true. The
# examples that want a hold say `left_pressed: false, left_down: true`.
private def caret(left_pressed = false, left_down = left_pressed,
                  shift = false, accel = false,
                  in_body_pane = true, word_selected = false,
                  toolbar_press = false) : Caret
  Burl::UI::PressRoute.body_caret(left_pressed: left_pressed, left_down: left_down,
    shift: shift, accel: accel, in_body_pane: in_body_pane,
    word_selected: word_selected, toolbar_press: toolbar_press)
end

describe Burl::UI::PressRoute do
  # --- #338 ----------------------------------------------------------

  describe "the body's conflict-mark gutter (#338)" do
    # The bug this arm closes was found with xdotool against the running
    # binary and could not have been found any other way, which is this
    # module's whole reason for existing said once more. The mark's
    # click was wired into `App#handle_click` -- where a scripted
    # `click:x:y` lands, and where every press in `Mode::Tree` lands --
    # so a render scenario would have photographed it working. A press
    # inside the body pane while the editor has the caret never reaches
    # that method at all: it arrives here, and fell straight through to
    # the caret block.
    it "answers a press on the mark before the caret sees it" do
      gesture(*IN_BODY, left_pressed: true, in_body_pane: true, on_gutter: true)
        .should eq(Gesture::ClickBodyGutter)
    end

    # A press one column right of the gutter is text, and text is the
    # caret's. `Ignore` is this table saying "not mine" -- the caret
    # block below is what answers it.
    it "leaves a press on the text alone" do
      gesture(*IN_BODY, left_pressed: true, in_body_pane: true)
        .should eq(Gesture::Ignore)
    end

    # The right button keeps meaning what it meant. A gutter has no
    # context menu, and stealing the right-click would take the
    # spellchecker (#115) away from the line beside it.
    it "does not take a right-click" do
      gesture(*IN_BODY, right_pressed: true, in_body_pane: true, on_gutter: true)
        .should eq(Gesture::RightClickInBody)
    end

    # The toolbar is asked first. The two cannot overlap in practice --
    # that strip is above the first line, this column is left of every
    # line -- so this pins the order rather than a behaviour anybody
    # can reach, which is what every other ordering example here does.
    it "does not outrank the rich-text toolbar" do
      gesture(*IN_BODY, left_pressed: true, in_body_pane: true,
        on_toolbar: true, on_gutter: true).should eq(Gesture::ToolbarButton)
    end
  end

  # --- #231 ----------------------------------------------------------

  describe "the second press of a double-click in the body (#231)" do
    # The bug, stated as routing: a real double-click's *first* press
    # arrives in `Mode::Tree`, goes through `App#handle_click`, and sets
    # `@mode = Mode::EditBody` on its way past. The second press
    # therefore arrives in a different mode, is answered by
    # `#update_edit_body`, and until #231 that path called
    # `#position_body_cursor` and nothing else -- so the press that was
    # supposed to complete the gesture could not reach the code that
    # pairs it with the first. There was no timing to tune. The gesture
    # had never worked with a real mouse, and three readings of the code
    # concluded it did.
    it "places the caret and asks the word check, not just the caret" do
      caret(left_pressed: true).should eq(Caret::PlaceAndSelectWord)
    end

    # The other half of the same fix, and the half that is not
    # mechanical. A real click holds the button down for several frames
    # after the press; every one of them lands on the drag arm at the
    # pointer's own position, which would collapse the word that was
    # just selected back to a point before the finger left the button.
    it "swallows the frames the button is still down for after a word-select" do
      caret(left_down: true, word_selected: true).should eq(Caret::Ignore)
    end

    it "still drags when the press did not select a word" do
      caret(left_down: true).should eq(Caret::DragExtend)
    end

    # The property #231 violated, said once over the whole modifier
    # matrix rather than as three separate examples: of the four things a
    # press in the body can be, exactly one is the plain one, and the
    # plain one asks the word check. Each of the other three is a
    # deliberate exception with a ticket behind it.
    it "asks the word check for the plain press and for no other press" do
      caret(left_pressed: true).should eq(Caret::PlaceAndSelectWord)
      caret(left_pressed: true, shift: true).should eq(Caret::ExtendToPointer)
      caret(left_pressed: true, accel: true).should eq(Caret::AddCursor)
      caret(left_pressed: true, shift: true, accel: true).should eq(Caret::AddCursor)
    end
  end

  # --- #232 ----------------------------------------------------------

  describe "Shift+click in the body (#232)" do
    # Before #232 the plain arm asked `extending: dragging`, which is
    # false on the press frame -- so holding Shift and clicking landed a
    # bare caret and discarded whatever was selected.
    it "extends the selection rather than landing a bare caret" do
      caret(left_pressed: true, shift: true).should eq(Caret::ExtendToPointer)
    end

    # Shift and double-click want opposite things from the same second
    # press -- one preserves a selection and reaches out from it, the
    # other replaces it with a word -- so the Shift arm sits above the
    # plain one and the word check is not asked while Shift is held.
    it "does not word-select, so Shift+double-click is an extend" do
      caret(left_pressed: true, shift: true).should_not eq(Caret::PlaceAndSelectWord)
    end

    it "loses to Ctrl, which is asked first" do
      caret(left_pressed: true, shift: true, accel: true).should eq(Caret::AddCursor)
    end

    # Shift is not consulted on the hold: a sweep is already an extend.
    it "leaves the hold that follows it an ordinary drag" do
      caret(left_down: true, shift: true).should eq(Caret::DragExtend)
    end
  end

  describe "Ctrl+click in the body" do
    it "adds a cursor on the press" do
      caret(left_pressed: true, accel: true).should eq(Caret::AddCursor)
    end

    # The same trap as #231's latch, arrived at from the other direction:
    # letting the hold through to the drag arm collapses every cursor
    # onto one and deletes the caret the press just added, inside the
    # same gesture.
    it "swallows the hold, so the added cursor survives the gesture" do
      caret(left_down: true, accel: true).should eq(Caret::Ignore)
    end
  end

  describe "a frame the caret has no business in" do
    it "ignores a frame with no button down at all" do
      caret.should eq(Caret::Ignore)
    end

    # A drag whose pointer has left the pane. The press that started it
    # was in the pane; these frames are not, and the caret does not
    # follow the mouse out.
    it "ignores a hold that has wandered out of the body pane" do
      caret(left_down: true, in_body_pane: false).should eq(Caret::Ignore)
    end
  end

  # --- #217 ----------------------------------------------------------

  describe "the right-click that leaves the editor (#217)" do
    # The gate used to be `x < tree_pane_width || x >= context_pane_x`,
    # which is true of every pixel in the footer as well -- and the two
    # lines it guards (`flush_body!`, `@mode = Mode::Tree`) run *before*
    # any routing. So a right-click on the footer's save-state text
    # flushed the note to disk and threw the user out of the editor to
    # reach a router that then declined the click. What the gesture did
    # was nothing; the damage was entirely in getting there, which is why
    # it went unnoticed for as long as it did.
    it "declines the footer at the tree pane's x" do
      gesture(IN_TREE[0], FOOTER_Y, right_pressed: true).should eq(Gesture::Ignore)
    end

    it "declines the footer under the CONTEXT column's x" do
      gesture(IN_CONTEXT[0], FOOTER_Y, right_pressed: true).should eq(Gesture::Ignore)
    end

    it "still leaves the editor for a real tree row" do
      gesture(*IN_TREE, right_pressed: true).should eq(Gesture::LeaveAndRightClick)
    end

    it "still leaves the editor for the CONTEXT column" do
      gesture(*IN_CONTEXT, right_pressed: true).should eq(Gesture::LeaveAndRightClick)
    end

    # #115/#210: in the body the caret stays where it is and the
    # spellcheck menu opens over it.
    it "keeps the caret for a right-click in the body" do
      gesture(*IN_BODY, right_pressed: true, in_body_pane: true)
        .should eq(Gesture::RightClickInBody)
    end

    it "declines the divider, which belongs to the splitter" do
      gesture(*ON_DIVIDER, right_pressed: true).should eq(Gesture::Ignore)
    end
  end

  describe "the left button's click-away" do
    it "leaves the editor and routes a press on a tree row" do
      gesture(*IN_TREE, left_pressed: true).should eq(Gesture::LeaveAndClick)
    end

    it "leaves the editor and routes a press in the CONTEXT column" do
      gesture(*IN_CONTEXT, left_pressed: true).should eq(Gesture::LeaveAndClick)
    end

    it "leaves the editor and swallows a press on the divider" do
      gesture(*ON_DIVIDER, left_pressed: true).should eq(Gesture::Leave)
    end

    # Asserted because it is a decision and not an oversight, and #217
    # says so explicitly: the left button's exit is unconditional -- a
    # press anywhere outside the body pane gives the caret back -- so
    # there is no gate to tighten, only a routing call already narrower
    # than the exit. The right button's identical-looking test *was* a
    # gate, which is the asymmetry above.
    it "leaves the editor for the footer too, unlike the right button" do
      gesture(IN_TREE[0], FOOTER_Y, left_pressed: true).should eq(Gesture::LeaveAndClick)
    end

    # #158/#160/#178. These three sections act on the buffer being
    # edited, so leaving `EditBody` first would take their subject away
    # and their geometry with it, and the press would land on a section
    # that no longer exists. It would do so only for a real mouse: a
    # scripted `click:x:y` reaches `#handle_click` with the mode still
    # `EditBody` and works perfectly.
    it "does not leave the editor for the CONTEXT column's own controls" do
      gesture(*IN_CONTEXT, left_pressed: true, in_context_controls: true)
        .should eq(Gesture::ClickContextControls)
    end
  end

  describe "the rich-text toolbar" do
    # The strip sits inside the body pane's x range and mostly inside its
    # y range too, so `in_body_pane?` says yes to it -- without the
    # toolbar being asked first the press would fall through to the caret
    # block and put the cursor somewhere the user was not pointing.
    it "wins over the body pane it sits inside" do
      gesture(*IN_BODY, left_pressed: true, in_body_pane: true, on_toolbar: true)
        .should eq(Gesture::ToolbarButton)
    end

    it "is a left-button gesture only" do
      gesture(*IN_BODY, right_pressed: true, in_body_pane: true, on_toolbar: true)
        .should eq(Gesture::RightClickInBody)
    end
  end

  # --- #98 -----------------------------------------------------------

  describe "the frames a toolbar button is still held down for (#98)" do
    # The bug, and it is `Caret::AddCursor`'s twin one gesture over.
    # `#body_gesture` answers a press on the strip and `App` returns --
    # but that is one frame, because `pressed?` is edge-triggered, and a
    # real click keeps the button down for several. Every later frame
    # arrived here as an ordinary hold, `in_body_pane` said yes (the
    # strip is inside the pane's x range and, from `TEXT_TOP` down, its
    # y range), and `DragExtend` moved the selection's active end to
    # wherever the pointer had got to -- so the style the next button
    # applied landed on a different run than the first one did.
    #
    # Measured against the real binary rather than reasoned about,
    # because nothing on screen shows it: the selection band is still
    # drawn and still the right width. Select text, press **B** with a
    # pointer that moves a few pixels before it lifts -- a hand, or two
    # `xdotool` calls -- then click **I**, and the note comes back with
    # `[1,14) bold` and `italic:false`: the second style went nowhere,
    # because the first press had already collapsed the selection.
    it "swallows the hold instead of dragging the selection onto the button" do
      caret(left_down: true, toolbar_press: true).should eq(Caret::Ignore)
    end

    # Above the modifiers, not beside `word_selected`. Ctrl's hold is
    # already `Ignore` and would have hidden this, but Shift's is a plain
    # `DragExtend` -- so a toolbar click with Shift held would still have
    # dragged if the check had gone in with the other latch.
    it "swallows it with Shift or Ctrl held too" do
      caret(left_down: true, shift: true, toolbar_press: true).should eq(Caret::Ignore)
      caret(left_down: true, accel: true, toolbar_press: true).should eq(Caret::Ignore)
    end

    # The edge the ticket names, and the reason this is a latch on where
    # the press *began* rather than a hit test on where the pointer is.
    # A sweep that starts in the text and wanders up onto the strip is
    # still a drag; swallowing it would freeze the selection mid-gesture,
    # which is a second bug traded for the first.
    it "leaves a drag that began in the text alone" do
      caret(left_down: true).should eq(Caret::DragExtend)
    end

    # What is *not* asserted here, said out loud because it is the half
    # that could still rot: `App` owns the latch's lifetime -- set in the
    # `ToolbarButton` arm, cleared on the next press and on the release
    # -- and nothing in this module can see whether that clear happens.
    # A latch left set would read as a caret that has quietly stopped
    # responding to a drag, and only the real binary can catch it. That
    # is the same division this file's header draws for the geometry
    # predicates.
  end

  describe "a frame with no mouse press in it" do
    it "routes nowhere" do
      gesture(*IN_BODY, in_body_pane: true).should eq(Gesture::Ignore)
      gesture(*IN_TREE).should eq(Gesture::Ignore)
    end
  end

  # --- the wheel (#211/#217) -----------------------------------------

  describe ".wheel_scrolls_body?" do
    it "scrolls the note under the pointer" do
      Burl::UI::PressRoute.wheel_scrolls_body?(*IN_BODY, 1.0_f32, PANES, true).should be_true
    end

    # The editor's copy of this line read `x >= body_pane_x` until #217:
    # a half-open x-band with no far edge and no y bound at all, so a
    # wheel over the backlink list -- or over the footer -- scrolled the
    # note underneath it while the list under the pointer stayed put.
    it "declines the CONTEXT column, which is past the pane's right edge" do
      Burl::UI::PressRoute.wheel_scrolls_body?(*IN_CONTEXT, 1.0_f32, PANES, true).should be_false
    end

    it "declines the footer, which is below the pane's bottom edge" do
      Burl::UI::PressRoute.wheel_scrolls_body?(IN_BODY[0], FOOTER_Y, 1.0_f32, PANES, true)
        .should be_false
    end

    it "declines the tree pane" do
      Burl::UI::PressRoute.wheel_scrolls_body?(*IN_TREE, 1.0_f32, PANES, true).should be_false
    end

    it "declines when no note is open" do
      Burl::UI::PressRoute.wheel_scrolls_body?(*IN_BODY, 1.0_f32, PANES, false).should be_false
    end

    it "declines a frame the wheel did not move in" do
      Burl::UI::PressRoute.wheel_scrolls_body?(*IN_BODY, 0.0_f32, PANES, true).should be_false
    end
  end
end
