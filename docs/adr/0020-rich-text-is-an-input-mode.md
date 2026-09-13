# 0020. Rich text is an input mode, not only an operation on a selection

## Status

**Proposed — 2026-08-16.** One of the five units is built. Filed as #98
(the bug underneath), #99 (Ctrl+A and double-click), #100 (a `Button`
widget), #101 (clearing a colour) and #102 (the sticky modes
themselves) — those are the landable units, and this is the argument
they share. The composed editor widget is **not** filed, on purpose:
§4 defers it, and an open ticket would claim it is pending.

**#99 shipped on 2026-08-19; the other four have not** (recorded
2026-09-06, #351). Ctrl+A and double-click-to-select-a-word are both in
the body editor — `select-all` in `app_actions.cr`, the word select in
`press_route.cr`, which also had to learn that Shift+double-click must
*not* word-select. It is the unit §4 calls wiring rather than an
algorithm, and it landed alone precisely because it needed none of the
rest of this argument: it improves the editor burl already has, whether
or not rich text ever becomes a mode.

The decision therefore stays **Proposed** rather than partly accepted.
What this ADR is named for turns on #100 and #102, and neither has
started; #98, the bug that motivated the whole of it, is still open.

This section read "Nothing here is built" for two and a half weeks
after #99 closed, which is exactly the failure `docs/adr/README.md`
records against 0023 and 0024 — `checks.burl-adr-status` asks whether
the table and the file agree, not whether either is true, and it was
green throughout.

## Context

The rich-text item shipped as one verb: select some text, press a
toolbar button, the run takes that style. `App#rich_apply_to_selection`
says so out loud and refuses to do anything else —

> A no-op with no selection rather than styling the whole note or the
> word under the caret: pressing B with nothing selected is far more
> often a misfire than a request, and a v1 with no way to clear
> formatting should not have an easy way to apply it to everything by
> accident.

That was a defensible v1 and it is now the thing in the way. Four
complaints arrived together and they are one complaint:

1. **You cannot start a bold run.** Every other editor lets you press
   B and then type. Here bold can only be applied to text that already
   exists, so writing a bold word means typing it, selecting it, and
   styling it — three gestures for one intention.
2. **The buttons never say anything.** They are four flat rectangles
   with no pressed, hover or active state, so nothing tells you the
   caret is sitting in bold text, and nothing acknowledges a press.
3. **You cannot turn a style off.** No action passes anything but
   `true`.
4. **You cannot select with the keyboard or a double-click.** There is
   no Ctrl+A anywhere in the body editor, and double-click selects
   nothing.

Two facts found while investigating, both of which change what the work
is:

- **`RichText.apply` already clears bold and italic.** Its own comment
  says attributes "can be *set* but not cleared, because `nil` already
  means don't touch" and that "un-bolding needs a second verb". The
  comment is wrong about two of the three: `bold.nil? ? s.bold : bold`
  passes an explicit `false` straight through. Only **colour** genuinely
  cannot be cleared, because `color.nil?` is the "leave it alone"
  sentinel and there is no separate way to spell "no colour". So
  toggling off is a one-word change for B and I, and a real design
  question only for the swatches.
- **`TextEditor#select_word_at_primary` already exists**, private, used
  only by Ctrl+D. Double-click-to-select-a-word is wiring, not an
  algorithm.

### And one confirmed bug underneath all of it

`select a word → press B → press I` does **not** style the same
characters twice. Measured against the real binary with real X11 input
on a private Xvfb:

| | bold applied to | italic applied to |
|---|---|---|
| scripted `select:…,rich-bold,rich-italic` | 0–18 | 0–18 |
| real drag, then click **B**, then click **I** | 0–17 | **1**–17 |

The selection's active end moves by one character between the two
presses. The mechanism is in `#update_edit_body`: the toolbar guard is

```crystal
if Raylib::MouseButton::Left.pressed? && (button = rich_toolbar_button_at(mx, my))
```

`pressed?` is true for exactly **one** frame, while a real click holds
the button down for several. On every later frame of that same press the
guard is false, so control reaches the drag path — where `dragging =
Left.down? && !clicking` is true and `in_body_pane?` says yes to the
toolbar strip (it is inside the pane's x range, as that code's own
comment notes) — and `position_body_cursor(mx, my, extending: true)`
drags the selection's active end toward the button.

This is the *same defect*, in the same method, that the Ctrl+click
branch twelve lines below already documents having been caught for:

> The Ctrl branch has to swallow the *hold* as well as the press, not
> just the press: a real click keeps the button down for several frames,
> every one of which would otherwise fall through to the drag path
> below. […] the scripted `"add-cursor:"` step cannot see it, because a
> script step is a single frame and this bug needs the second one.

Both halves of that apply here unchanged, including the last sentence —
which is why the scripted row of the table above looks perfectly
healthy. It is filed as **#98**.

## Decision

### 1. A pending style at the caret, and the buttons show it

A toolbar button with **no selection** sets a *pending* style rather than
doing nothing. The next characters typed take it; moving the caret
discards it. With a selection the behaviour is unchanged — apply to the
selection — so the gesture that works today keeps working.

The buttons become toggles, and what they report is the **effective**
style:

- a selection whose runs all agree → that style;
- a selection whose runs disagree → indeterminate, drawn as neither on
  nor off (a mixed selection is not "off", and saying "off" would make
  one press wipe styling the user cannot see);
- no selection → the pending style if one is set, otherwise the style of
  the character the caret is in.

Pressing a lit button clears; pressing an unlit or indeterminate one
sets. `RichText.apply(…, bold: false)` is already the clearing half for
B and I.

**Rejected: applying to the word under the caret.** It is cheaper —
`select_word_at_primary` is right there — but it answers a different
question. It still gives no way to *begin* a styled run before the text
exists, which is the actual complaint, and it silently restyles
characters the user never indicated.

### 2. Colour gets an explicit "none", separately

`apply`'s `color` parameter cannot express clearing, and overloading
`nil` would take away "leave the colour alone" — which every B and I
press depends on. A separate verb, or a sentinel distinct from `nil`, is
required. Filed apart (**#101**) because it is the one part of this that
changes `rich_text.cr`'s stored model rather than the UI over it, and
`ui/spec/rich_text_spec.cr` is where it has to be settled.

### 3. The pending-style state is raylib-free and specced

The pending style, and "what is the effective style of this selection",
live in a module that does not import raylib and is tested with
`crystal spec` and no window — beside `BodyDisplay` and `BodySelection`,
which exist for exactly this reason and say so:

> Raylib-free and `App`-free […] the off-by-one risk here is the whole
> risk of the feature. It is asserted directly in
> `ui/spec/body_display_spec.cr` rather than only through a photograph
> of a window.

Every part of this decision is an off-by-one risk of that kind: which
characters a pending style covers when typing starts, and whether a
selection's runs "agree". A golden can only say the picture changed.

### 4. `Button` becomes a real widget; the *editor* does not, yet

**A `Button` moves into `raylib-widgets/`** owning hover, pressed,
disabled and **toggled** state, plus its own hit test. It qualifies on
the terms the shard already sets: it depends on nothing burl knows, the
rich toolbar is not its only plausible caller (the file browser's
Open/Cancel and the settings panel both hand-roll the same rectangle),
and `raylib-widgets` runs `crystal spec` in milliseconds outside nix, so
its state machine is testable where the toolbar's inline
`draw_rectangle` is not. Filed as **#100**.

**A composed rich-text editor widget is deferred, deliberately.** It is
the obvious next step and it is premature: burl's rich text is entangled
with things `raylib-widgets` must not learn — `rich_spans` persistence
and its `#sync_rich_spans!` rebasing, `BodyDisplay`'s hidden-id column
mapping, `WikiLinks`, and the `#flush_body!` dirty protocol. Extracting
a widget now would either drag all of that across the boundary or
produce a widget burl cannot use.

`docs/design/0004-bounded-contexts.md`'s rule is the one to apply: a
boundary stays documented until a second consumer exists. There is one
consumer. What #99/#100/#102 produce — a `Button`, a pending-style
module with no raylib in it, and the selection primitives — is precisely
the set of pieces such a widget would be *made of*, so doing them first
is not a detour around it. Revisit when something other than burl's body
pane wants one.

## Consequences

- **#98 must land before or with the sticky modes.** A pending style is
  read off the caret, and a caret that gets nudged by the very click
  that sets the style would make the feature look broken in exactly the
  way it is meant to fix. It is also a bug on its own terms today.
- **Every richtext golden moves**, twice: once when the buttons gain
  states, once if #95 lands real bold weight. Worth sequencing so they
  are re-recorded once.

  Recorded 2026-09-13: **both have now happened and the sequencing did
  not.** #100 landed in August and spent the first re-record; #95 and
  #96 together spend the second, and they also move every *markdown*
  golden drawing `*emphasis*`, which this forecast did not anticipate.
  The saving is gone rather than still collectable — so this is history
  now, and not an instruction to defer a re-record while waiting for a
  partner that has already landed.
- **The "misfire" argument is answered rather than overruled.** Pressing
  B by accident with no selection used to be unrecoverable-ish because
  nothing could clear it; with toggles it costs one more press, which is
  what makes the original refusal safe to lift.
- **Multi-cursor stays coarse.** `rich_apply_to_selection` uses the
  primary cursor only and `RichText.apply` takes one range; a pending
  style would be one style for all carets. `rich_text.cr` already
  records multi-cursor as this feature's known-coarse corner and this
  does not improve it.
- Ctrl+A and double-click (**#99**) are editor-wide, not richtext-only:
  they land in `TextEditor` and every format gets them.
