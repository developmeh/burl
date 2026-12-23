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
#   - The keyboard, which has no mode-gated router in front of it at all.
#
# This list used to carry a fifth entry, and **#510 is what that entry
# cost**, so it is worth leaving the corrected version here rather than
# quietly deleting it. It read:
#
#   `Mode::Tree`'s press routing [...] A press that arrives in Tree mode
#   goes straight to `#handle_click`, which is script-reachable.
#
# The premise is false and was false when it was written. A press in
# Tree mode goes straight to `#handle_click` **only if it lands in a
# pane**: `#update_tree` had exactly three arms, the body pane, the
# CONTEXT column and `#handle_tree_mouse`, which hit-tests the tree pane
# alone. The search drawer is in none of the three -- it sits below
# `content_h`, where no pane reaches -- so a press in the strip reached
# no router at all, and every gesture the drawer has was inert in
# `Mode::Tree`. That is #510, and it is the fifth bug in the gap this
# file's opening paragraph names.
#
# It is also the exact shape this repo's reading rule warns about: a
# comment justifying a decision by a fact about what exists. "A press
# goes straight to `#handle_click`" was a claim about the arms that
# existed in `#update_tree` on the day it was written, and it stopped
# being true when a surface was added outside every pane. The half of
# the sentence that is still correct is "which is script-reachable" --
# a property of the code, checkable forever.

private alias Gesture = Burl::UI::PressRoute::Gesture
private alias Caret = Burl::UI::PressRoute::Caret
private alias TreePress = Burl::UI::PressRoute::TreePress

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

# The search drawer's strip, and a point on the completion box that
# floats above it.
#
# `IN_DRAWER` is below `content_h` (700) and inside the band the left
# button's click-away routes nowhere: `PANES.tree.w` is 320 and
# `PANES.context.x` is 1090, and 500 is between them. That is not a
# convenient coordinate, it is the defect -- the strip spans the whole
# window width, so part of it lands in the x-band `#body_gesture`'s
# `Leave` arm was written to mean "the divider, its gaps and the
# footer".
#
# `ON_PICKER` is over the *tree* pane, which is where the completion box
# actually is: it grows upward out of the filter field and is clamped to
# the window. Measured on the real binary at 800x450 with the offer open
# on an empty filter, the box is `98,250 160x144` while the strip starts
# at y 348 -- four of its six rows above the strip entirely. Both points
# arrive here as the one `on_search_surface` boolean, exactly as
# `on_toolbar` and `on_gutter` do; what these examples assert is the
# order the arms are asked in, not where the rectangle's edges are.
#
# Its x is 200 rather than something nearer the left edge on purpose:
# 200 is inside `PANES.tree` and outside `NARROW_PANES.tree` (120), so
# the same point answers the ordering question from both sides of a
# dragged divider. The first version of this used `tree.x + 40`, which
# is inside *both* tree panes -- so the narrow-pane example asserted the
# same arrangement as the wide one and passed for the wrong reason. It
# failed on its own precondition, which is the only reason that was
# visible.
private IN_DRAWER = {500, 720}
private ON_PICKER = {PANES.tree.x + 200, 250}

private def gesture(x : Int32, y : Int32,
                    left_pressed = false, right_pressed = false,
                    in_body_pane = false, on_toolbar = false,
                    in_context_controls = false, on_gutter = false,
                    on_search_surface = false, on_footer_target = false,
                    on_recipe_run = false) : Gesture
  Burl::UI::PressRoute.body_gesture(x, y,
    left_pressed: left_pressed, right_pressed: right_pressed, panes: PANES,
    in_body_pane: in_body_pane, on_toolbar: on_toolbar,
    in_context_controls: in_context_controls, on_gutter: on_gutter,
    on_search_surface: on_search_surface, on_footer_target: on_footer_target,
    on_recipe_run: on_recipe_run)
end

# The same window with the tree pane dragged narrow.
#
# `ON_PICKER`'s x is inside `PANES.tree` and outside this one, which is
# what makes the ordering examples below a claim about the *order the
# arms are asked in* rather than about one arrangement. The completion
# box does not move when the divider does -- it is placed from the
# filter field's x, which is `TEXT_X` plus two fixed columns -- so a
# drag that narrows the tree slides the divider out from under a box
# that stays put, and a point that was over the tree pane ends up over
# the body. If the drawer's arm only won where the picker happened to
# be inside the tree, this pane row is where that would show.
private NARROW_PANES = Burl::UI::Layout.pane_row(
  window_w: 1280, content_h: 700,
  tree_pane_width: 120, divider_gap: 20, context_pane_w: 170,
)

private def tree_press(x : Int32, y : Int32,
                       left_pressed = false, right_pressed = false,
                       in_body_pane = false, on_search_surface = false,
                       panes = PANES, on_footer_target = false) : TreePress
  Burl::UI::PressRoute.tree_press(x, y,
    left_pressed: left_pressed, right_pressed: right_pressed, panes: panes,
    in_body_pane: in_body_pane, on_search_surface: on_search_surface,
    on_footer_target: on_footer_target)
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

# The search drawer's own examples, split in two because the strip is
# reached from two modes by two different tables (#510).
#
# Both halves failed before the fix and neither could have been written
# as a scenario: `BURL_UI_SCRIPT`'s `click:x:y` calls `App#handle_click`
# directly, so it enters *past* the two methods these tables model and
# sees the drawer working in every mode, broken or not.
describe "the search drawer in Mode::Tree (#510)" do
  # The defect itself. `#update_tree` had three arms -- the body pane,
  # the CONTEXT column, and `#handle_tree_mouse`, which hit-tests the
  # tree pane alone -- and the strip is in none of them, so a press in it
  # reached no router at all and every gesture the drawer has was inert.
  it "routes a left press on the strip to the drawer" do
    tree_press(*IN_DRAWER, left_pressed: true,
      on_search_surface: true).should eq TreePress::ClickDrawer
  end

  # The right button is the half Paul did not report and that goes dead
  # with it: a chip's include/exclude (#499, #507) is the drawer's only
  # gesture for that button.
  it "routes a right press on the strip to the drawer" do
    tree_press(*IN_DRAWER, right_pressed: true,
      on_search_surface: true).should eq TreePress::ClickDrawer
  end

  # The strip is drawn whenever `@search_open`, and that outlives
  # `Mode::Search` on purpose. With it closed the same pixel is nobody's.
  it "leaves the same pixel to the tree machine when the strip is closed" do
    tree_press(*IN_DRAWER, left_pressed: true,
      on_search_surface: false).should eq TreePress::TreeMouse
  end

  it "does not consume a frame with no button pressed" do
    tree_press(*IN_DRAWER, on_search_surface: true).should eq TreePress::TreeMouse
  end

  # ...and that arm is load-bearing rather than tidy. `#handle_tree_mouse`
  # is a press/drag/release machine, and its `Left.down?` and
  # `Left.released?` halves run on frames with no press in them. An
  # `Ignore` arm that skipped the call would abandon a drag between the
  # press that began it and the release that commits it.
  it "hands every pressless frame to the tree machine, wherever the pointer is" do
    tree_press(*IN_BODY, in_body_pane: true).should eq TreePress::TreeMouse
    tree_press(*IN_CONTEXT).should eq TreePress::TreeMouse
  end

  # The three arms that were already there, so that adding a fourth in
  # front of them is a claim with a failure mode rather than an
  # assumption.
  it "still routes a left press in the body pane" do
    tree_press(*IN_BODY, left_pressed: true,
      in_body_pane: true).should eq TreePress::ClickBody
  end

  it "still leaves a right press in the body pane to the tree machine" do
    tree_press(*IN_BODY, right_pressed: true,
      in_body_pane: true).should eq TreePress::TreeMouse
  end

  it "still routes both buttons in the CONTEXT column" do
    tree_press(*IN_CONTEXT, left_pressed: true).should eq TreePress::ClickContext
    tree_press(*IN_CONTEXT, right_pressed: true).should eq TreePress::ClickContext
  end

  it "still hands a press on a tree row to the tree machine" do
    tree_press(*IN_TREE, left_pressed: true).should eq TreePress::TreeMouse
  end
end

# **Why the drawer is asked first, asserted on three points rather than
# one.**
#
# The strip alone would not need an order: it is below `content_h` and
# disjoint from every pane. The *completion box* is the reason, because
# it grows upward out of the filter field and lands over the panes.
#
# One point cannot establish this. "Drawer before tree" is only
# answerable where the two overlap, and the overlap moves -- with the
# drawer's row, and with the tree width, which is draggable. So the
# examples carry a point inside both, a point inside the tree and
# outside the box, and the same box point under a narrower tree where
# the box has come off the tree pane entirely.
describe "the completion box's place in the order (#510)" do
  it "gives the drawer a press where the box lies over the tree pane" do
    PANES.tree.contains?(*ON_PICKER).should be_true
    tree_press(*ON_PICKER, left_pressed: true,
      on_search_surface: true).should eq TreePress::ClickDrawer
  end

  # The control, and the example that makes the one above mean
  # something: the same pane, the same y, with no box under the pointer.
  # Without this the assertion above is satisfied by a table that always
  # answers `ClickDrawer`.
  it "gives the tree machine a press in the same pane with no box there" do
    tree_press(*ON_PICKER, left_pressed: true,
      on_search_surface: false).should eq TreePress::TreeMouse
  end

  # And the same box point once the divider has been dragged out from
  # under it. The answer must not depend on which pane the box happens
  # to be over, which is exactly what asking the tree machine first
  # would have made it depend on.
  it "gives the drawer the same press when the tree has been dragged narrow" do
    NARROW_PANES.tree.contains?(*ON_PICKER).should be_false
    tree_press(*ON_PICKER, left_pressed: true, on_search_surface: true,
      panes: NARROW_PANES).should eq TreePress::ClickDrawer
  end

  # **The two examples that make this describe block about ordering at
  # all**, and they are here because the four above did not.
  #
  # Moving the drawer's arm from first to last was run as a mutation and
  # every example above stayed green. They had to: none of them puts the
  # pointer anywhere a *later* arm would also claim, so the drawer won
  # on its own whatever its position. That is the "a spec that only
  # names rows the drawer already wins cannot tell `drawer first` from
  # `drawer wherever it happens to win`" trap, met in this file rather
  # than argued about.
  #
  # The collision is real geometry, not a contrivance. The completion
  # box is placed from the filter field's x -- `TEXT_X` plus the label
  # and join columns, about 98 -- and does not move when the divider
  # does. Drag the tree narrow enough and the box sits over the *body
  # pane*, where `ClickBody` would otherwise take the press and put a
  # caret in the note behind the offer.
  it "outranks the body pane where the box floats across the divider" do
    NARROW_PANES.body.contains?(*ON_PICKER).should be_true
    tree_press(*ON_PICKER, left_pressed: true, in_body_pane: true,
      on_search_surface: true, panes: NARROW_PANES).should eq TreePress::ClickDrawer
  end

  # The CONTEXT column's side of the same ordering, and it is **live**.
  #
  # This comment first said the opposite -- that the box is anchored
  # near the left edge, the column is at the far right, and no window
  # burl allows brings them together -- and labelled the example a
  # claim about the table rather than about the app. That was wrong,
  # and wrong in the direction that matters: an example mislabelled as
  # unreachable is one nobody will think to give a positive control.
  #
  # The box is placed from the *open group's* `+ filter` button, and
  # `SearchDrawer.wrap` puts that button after the group's chips on the
  # same row whenever it fits, so it walks right as chips are added and
  # the box walks with it. Rendered rather than argued: four tag chips
  # in one group, default 800x450, no divider drag, and the manifest
  # says `drawer.picker` is `538,226 160x144` while `context` starts at
  # 579. A hundred and nineteen pixels of overlap.
  # `search-picker-over-context` is that frame, kept as this example's
  # positive control -- the spec says the table prefers the drawer, and
  # the scenario says the geometry happens.
  #
  # **Which kind of claim an example makes is still worth labelling**,
  # and this block now holds one of each: the body-pane example and this
  # one are claims about burl, and the non-claim below is a statement
  # about what cannot arise. The labelling practice survives; this
  # instance of it was false, and it took a second reader to say so.
  it "outranks the CONTEXT column, which four chips in one group reach" do
    tree_press(*IN_CONTEXT, left_pressed: true,
      on_search_surface: true).should eq TreePress::ClickDrawer
  end

  # **`ClickBody` against `ClickContext` is deliberately a non-claim.**
  #
  # `Layout.pane_row` builds the tree, the divider and the body inside
  # `window_w - context_pane_w`, and gives the CONTEXT column the box
  # that is left. Dragging the divider redistributes the tree/body split
  # *inside* that left box and never moves its boundary with the column,
  # so the two are disjoint at every divider position and no press can
  # satisfy both arms. Their relative order in the table is therefore
  # untested on purpose rather than by omission -- there is no
  # arrangement in which it could decide anything.
end

# **The strip while the caret is in the body**, which is the same defect
# at a different address and was found looking for this one.
#
# `#body_gesture`'s left-button click-away splits on x: outside the two
# panes' own x range it is `LeaveAndClick`, and between them it is
# `Leave` -- "the divider, its two gaps, and the footer", says the arm's
# comment. That enumeration was written before the strip existed (#496,
# #507). The strip spans the whole width below all of them, so part of
# it fell in the band that routes nowhere: measured at 800x450, the
# `Find` field is 376..645 and the dead band is 380..580, so clicking
# the field while editing a note left the editor and did not focus the
# field.
describe "the search drawer in Mode::EditBody (#510)" do
  it "leaves the editor and routes a press on the strip" do
    gesture(*IN_DRAWER, left_pressed: true,
      on_search_surface: true).should eq Gesture::LeaveAndClick
  end

  # The control for the example above, and the one that keeps the fix
  # from being read as "widen the band": the identical x and y, with no
  # strip there, is still the click-away that routes nowhere.
  it "still swallows a press in that band when the strip is closed" do
    gesture(*IN_DRAWER, left_pressed: true,
      on_search_surface: false).should eq Gesture::Leave
  end

  # **Not an independent example, and worth saying so rather than
  # letting the count flatter the file.** `on_search_surface` was folded
  # into #217's own right-button condition rather than given a line of
  # its own, so reintroducing the pre-#217 x-band reddens this example
  # too. It fails for a related reason, not an unrelated one -- but a
  # mutation of #217 that turns three examples red is covering two
  # claims, not three.
  it "leaves the editor and routes a right press on the strip" do
    gesture(*IN_DRAWER, right_pressed: true,
      on_search_surface: true).should eq Gesture::LeaveAndRightClick
  end

  # #217's ruling survives the new arm: a right-click on the footer is
  # not a right-click on a pane, and the strip is not the footer.
  it "still declines a right press on the footer" do
    gesture(500, FOOTER_Y, right_pressed: true,
      on_search_surface: false).should eq Gesture::Ignore
  end

  # The body pane keeps its own press. The strip cannot overlap it --
  # the panes stop at `content_h` -- but the arm above is asked before
  # the pane arms, so "the drawer never steals a press from the buffer"
  # is a claim worth having rather than a geometry to trust.
  it "never takes a press the body pane owns" do
    gesture(*IN_BODY, left_pressed: true, in_body_pane: true,
      on_search_surface: true).should eq Gesture::Ignore
    gesture(*IN_BODY, right_pressed: true, in_body_pane: true,
      on_search_surface: true).should eq Gesture::RightClickInBody
  end

  # The toolbar and the conflict gutter are asked before everything,
  # including this. Both sit inside the body pane, so neither can
  # collide with the strip in practice -- and both are asserted here
  # anyway, because the ordering is what this table is.
  it "loses to the rich-text toolbar and to the conflict gutter" do
    gesture(*IN_BODY, left_pressed: true, on_toolbar: true,
      on_search_surface: true).should eq Gesture::ToolbarButton
    gesture(*IN_BODY, left_pressed: true, on_gutter: true,
      on_search_surface: true).should eq Gesture::ClickBodyGutter
  end
end

# #457's marked-line count, measured on the real display: the footer is
# below `content_h` and in no pane, so a press on the count reached
# `#handle_tree_mouse`, which hit-tests the tree pane alone, and was
# dropped -- while a scripted `click:` went straight to `#handle_click`
# and passed. `on_footer_target` arrives as one boolean, false on a frame
# that drew no target, as `on_search_surface` does.
private ON_FOOTER = {1100, 790}

describe "the footer's click targets in Mode::Tree (#457)" do
  it "routes a left press on a drawn target to the click handler" do
    tree_press(*ON_FOOTER, left_pressed: true,
      on_footer_target: true).should eq TreePress::ClickFooter
  end

  # The absence half: the same pixel with no target drawn is nobody's.
  it "leaves the same pixel to the tree machine when no target was drawn" do
    tree_press(*ON_FOOTER, left_pressed: true).should eq TreePress::TreeMouse
  end

  it "does not take a right press, which no footer target answers" do
    tree_press(*ON_FOOTER, right_pressed: true,
      on_footer_target: true).should eq TreePress::TreeMouse
  end

  it "does not consume a frame with no button pressed" do
    tree_press(*ON_FOOTER, on_footer_target: true).should eq TreePress::TreeMouse
  end
end

# Plan 369 slice 2 (burl-support's F1): a press on the footer bell while a
# note is being edited. Leaving the editor re-lays the footer out -- the
# save line shrinks, the changes chip comes back -- and the bell moves, so
# replaying the click at its x after the leave hit-tested a layout that
# was never drawn: between the panes it was swallowed (`Leave`), and past
# CONTEXT's x it landed on whatever moved under it. The bell is asked
# BEFORE the leave, against the footer as drawn, and opened after it.
describe "the footer bell in Mode::EditBody (plan 369 slice 2)" do
  it "opens the bell from between the panes, where a click-away routes nowhere" do
    gesture(500, FOOTER_Y, left_pressed: true, on_footer_target: true).should eq Gesture::LeaveAndPressFooter
  end

  it "opens the bell past CONTEXT's x too, rather than replaying the click there" do
    gesture(PANES.context.x + 10, FOOTER_Y, left_pressed: true,
      on_footer_target: true).should eq Gesture::LeaveAndPressFooter
  end

  # The controls: the same two points with no bell under them keep the
  # click-away they had.
  it "keeps the click-away where there is no bell" do
    gesture(500, FOOTER_Y, left_pressed: true).should eq Gesture::Leave
    gesture(PANES.context.x + 10, FOOTER_Y, left_pressed: true).should eq Gesture::LeaveAndClick
  end

  it "declines a right press on the bell, as on the rest of the footer" do
    gesture(500, FOOTER_Y, right_pressed: true, on_footer_target: true).should eq Gesture::Ignore
  end
end

# BARHIT (Paul, 2026-12-08, on v1.81.0): a recipe's RUN bar is drawn over the
# foot of the body pane, so `in_body_pane` says yes to it, and a press on a
# button while the recipe was being edited fell to the caret block: the caret
# went to the text behind the bar and the button never fired.
describe "the RUN bar in Mode::EditBody (BARHIT)" do
  it "answers a press on the bar before the caret sees it" do
    gesture(*IN_BODY, left_pressed: true, in_body_pane: true, on_recipe_run: true)
      .should eq Gesture::ClickRecipeRun
  end

  it "takes the press from a gutter mark or a card's row under the bar" do
    gesture(*IN_BODY, left_pressed: true, in_body_pane: true, on_gutter: true,
      on_recipe_run: true).should eq Gesture::ClickRecipeRun
  end

  it "leaves the toolbar, drawn over the bar, first" do
    gesture(*IN_BODY, left_pressed: true, in_body_pane: true, on_toolbar: true,
      on_recipe_run: true).should eq Gesture::ToolbarButton
  end

  it "keeps a right press on the text's spelling menu" do
    gesture(*IN_BODY, right_pressed: true, in_body_pane: true, on_recipe_run: true)
      .should eq Gesture::RightClickInBody
  end
end

describe "the Updates view's row menu in Mode::Tree (plan 285, REVIEW 1698)" do
  it "routes a right press in the body pane to the view while it is up" do
    Burl::UI::PressRoute.tree_press(*IN_BODY, left_pressed: false, right_pressed: true, panes: PANES,
      in_body_pane: true, on_search_surface: false, updates_shown: true).should eq TreePress::RightUpdates
  end

  it "leaves the same press to the tree machine with the view closed" do
    Burl::UI::PressRoute.tree_press(*IN_BODY, left_pressed: false, right_pressed: true, panes: PANES,
      in_body_pane: true, on_search_surface: false, updates_shown: false).should eq TreePress::TreeMouse
  end
end
