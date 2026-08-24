# 0028. Clay lays out every surface, and the goldens are re-recorded on purpose

## Status

Accepted — 2026-08-23.

Follows the house format of the ADRs either side of it rather than the
MADR frontmatter form the global template offers, so the set stays
readable as one document.

Overrides the recommendation in
[#193](https://todo.sr.ht/~ninjapanzer/burl/193). Amends
[0018](0018-remove-nuklear-two-toolkits-not-three.md) rather than
superseding it — "two toolkits, not three" still holds, and §*Clay is
not a third toolkit* below is why.

## Context

Three documents lead here and they do not agree, which is the reason
this one exists.

[#190](https://todo.sr.ht/~ninjapanzer/burl/190) asked for a spike:
is Clay reachable from Crystal, what does one real surface laid out
through it cost in pixels, and is a non-Clay fix cheaper for the actual
bug. The bug is that pane geometry is computed in two places and then
**re-asserted by hand in eight hit-test sites**, with nothing tying
where a thing is drawn to where a click on it is caught. That is not
hypothetical: the comment above `app.cr:1638` records the frame where
they drifted, and a right-click in the CONTEXT column resolved its y
into a *tree* row, so clicking a backlink selected an unrelated note.

The spike ran. The binding exists — <https://git.sr.ht/~ninjapanzer/clay-cr>,
221 specs, no display and no GPU — and burl's settings panel laid out
through it matched `app_settings.cr`'s hand arithmetic on **all seven
controls and the form block, zero delta on every coordinate**, measured
against a clean baseline where `nix run .#verify-render` passed every
scenario at `0 pixel(s) differ`.

[#193](https://todo.sr.ht/~ninjapanzer/burl/193) then recommended
**against** adopting Clay, on three grounds, none of which this ADR
disputes:

1. The panel that scored 0 is the panel that did not need a layout
   engine. Its geometry is `x + row * 26 + 2`.
2. The 0 stands on a coincidence. burl centres a control with
   `(ROW_H - CONTROL_H) // 2` — integer floor — and Clay centres with
   float division. Those agree only when the difference is even. It is
   26 − 22 = 4, and nobody chose that. Verified by mutation: change
   `CONTROL_H` to 21 and all seven controls shift half a pixel.
3. **172 golden renders at `MAX_DIFF_PIXELS=0`.** A flexbox engine's
   rounding will not coincidentally reproduce hand-written integer pixel
   math, so "port the existing layout to Clay" is really "re-record
   every golden that draws a pane" — which is the assertion that the
   default palette and the body rendering have not moved.

All three are true. This ADR reaches the opposite decision from the same
facts.

## Decision

**Clay becomes burl's layout engine on every surface, and the 172
goldens are re-recorded deliberately, in stages, as the price.**

### Why the same facts support the other answer

#193 weighed the cost correctly and the benefit against the wrong
alternative. Its proposal — a small value type holding `tree`,
`divider`, `body` and `context` as rectangles — **is a layout engine
with exactly one layout hardcoded into it.** It fixes the eight
hit-tests and leaves every other surface still computing its own
geometry by hand: the settings panel, the CONTEXT column, the rich-text
toolbar, the body blocks. That is the same bug class one pane deeper,
and the next surface pays the whole cost again.

Three things the engine buys that the rectangle type cannot:

- **Text measurement inside the layout pass.** This is the one that
  turns a preference into a correctness argument. `App#recompute_layout!`
  wraps the body on `@body_pane_width / avg_char_px` (`app.cr:2011`) —
  an *average* glyph width handed to a proportional font — and then
  passes a **column count** to `TextEditor#wrapped_lines`. Wide-glyph
  text therefore wraps well short of the pane's right edge, which is the
  fat right gutter people report, and because the column count is a step
  function of pane width, dragging the splitter one pixel re-wraps every
  paragraph at once. The comment above that line already concedes it:
  *"Still an average, not a real line-wrap layout pass — the font is
  proportional, so no single column count is exactly right for every
  line."* Clay's `Clay_SetMeasureTextFunction` measures the real string
  through the same DejaVu TTF `Fonts.load` bakes. The hand-written
  layout cannot reach this fix without becoming a layout engine.
  ([#209](https://todo.sr.ht/~ninjapanzer/burl/209) does it directly and
  does *not* wait for Clay, precisely because it is correct on its own
  terms.)
- **One layout, not one-plus-N.** After this, a new surface costs no
  goldens, because the engine is already what placed them.
- **The eight hit-tests get an owner that is also the drawer.** #193's
  fix and this one both rewrite the eight sites. Doing it through Clay
  means the thing they ask is the same thing that emitted the render
  commands, rather than a second structure kept in agreement with it.

### Why the golden cost is payable rather than merely paid

The 172-golden re-record destroys, all at once, the assertion those
goldens exist to make. That is the real objection and it is not
answered by wanting the engine more. It is answered procedurally, and
these are conditions of the epic closing, not aspirations:

1. **Re-record in stages, never in one sweep.** Each child ticket
   re-records only the goldens its own surface touches and states the
   count and the reason in its commit message. A golden that moves for a
   surface the ticket did not touch is a bug, not a rounding difference.
2. **Every re-record is looked at before it is committed.**
   [#201](https://todo.sr.ht/~ninjapanzer/burl/201) already says golden
   review is one PNG at a time at this scale; that ticket becomes
   load-bearing here rather than a nice-to-have.
3. **The known rounding delta is expected, not discovered.** #193
   measured it — integer floor versus float centring, agreeing only on
   an even gap — so every centred control is a candidate for half-pixel
   drift and the child tickets should expect it.
4. **The panes are the control case.** Pane geometry is pure box math
   with no centring and no text measurement.
   [#211](https://todo.sr.ht/~ninjapanzer/burl/211) therefore expects
   **zero** golden movement, and a golden that moves there is reported
   rather than re-recorded — either a Clay rounding case worth knowing
   before the rest of the epic depends on it, or an existing bug it
   found.

### Clay is not a third toolkit

[0018](0018-remove-nuklear-two-toolkits-not-three.md) removed Nuklear
and set a bar for the next C toolkit. Clay is judged against that bar
here rather than assumed past it, and **0018's own survey line about
Clay was too coarse.** It reads:

> Surveyed and rejected against that bar, all verified against the
> pinned nixpkgs: **microui**, **clay** and **cimgui** have no nixpkgs
> attribute, so each is the same from-scratch derivation plus
> hand-written binding Nuklear already is[.]

That is factually right and applies the bar's first criterion as though
it were an `and`. It is an `or`, and 0018 wrote it that way itself:

> **Packaged in nixpkgs, or renders through burl's own renderer.** A
> command-list library that emits draw commands burl executes (microui,
> clay) cannot mismatch the app's font or palette by construction.

Clay is named in that sentence as an example of the clause that
*passes*. Taking all three criteria in turn:

- **Renders through burl's own renderer.** Clay does not draw at all.
  It emits a `Clay_RenderCommandArray` — rectangles, text, borders,
  images, scissor regions, custom elements — and the caller renders
  them. So it sits *under* `raylib-widgets` rather than beside it: no
  second renderer, no second font pipeline, no second look. **Passes.**
- **Drivable by `BURL_UI_SCRIPT`.** Clay detects no input whatsoever;
  it is a layout function. There is no `nk_contextual_begin` equivalent
  to be blind to. **Passes, vacuously, which is the strongest form.**
- **Leaves the state machine headless.** clay-cr's 221 specs run with no
  display and no GPU, and keeping them that way is a decision driver in
  its own ADR-0001 rather than an accident of being early. **Passes.**

So the toolkit count stays two. The unpackaged-in-nixpkgs cost is real
and is paid the way `cmark-gfm` and `crystal-sqlite3` already pay it
([#207](https://todo.sr.ht/~ninjapanzer/burl/207)) — with the one new
wrinkle that Clay is header-only, so nothing prebuilds it and the
sandbox compiles `libclay.a` itself.

## Consequences

**Good.**

- The eight re-asserted pane boundaries disappear, and the bug class
  that already cost one wrong-note-selected bug goes with them.
- Body text can wrap on measured pixels instead of an averaged guess.
- Every surface built after this one costs no goldens.
- The layout becomes headlessly testable in the same terms
  `raylib-widgets` already is — Clay needs no display to compute a
  rectangle.

**Bad, and accepted.**

- **172 goldens are re-recorded, and the palette/body-rendering
  assertion they carry is re-established rather than preserved.** The
  staging rules above are the whole mitigation. There is no technical
  one.
- **A 4,393-line C dependency**, vendored and built from source, pinned
  to **v0.14**. `main` is 665 lines ahead and exports functions v0.14
  does not, so a version bump is a re-read of clay-cr's ADR-0001, not a
  string edit.
- **The binding depends on six functions whose names say they may
  move.** `Clay__OpenElement`, `Clay__ConfigureOpenElementPtr`,
  `Clay__CloseElement`, `Clay__OpenTextElement`,
  `Clay__StoreTextElementConfig`, `Clay__HashString` all carry Clay's
  double-underscore "implementation detail" convention, and are
  `CLAY_DLL_EXPORT`ed anyway because bindings are what they are for.
- **v0.14 performs no open/close balance check.** An element left open
  is a silently wrong frame or a segfault inside
  `Clay__SizeContainersAlongAxis` — there is no error to catch, because
  the error type for it did not exist until after this tag. clay-cr
  closes in an `ensure` for that reason, and that is load-bearing rather
  than tidy.
- **Clay never copies text** (`clay.h:2004`), so any string handed to a
  text element must stay reachable until `Clay_EndLayout` returns.
- **#193 stays worth reading.** It is not wrong, it is outvoted. Anyone
  who later regrets this decision should start there, not here.

## Notes

[0027](0027-the-resolver-becomes-an-editable-three-way-diff.md) — the
conflict resolver as an editable three-way diff — was authored in a
concurrent session and this one took 0028 to avoid colliding with it.
The numbering is the only accident; **the two decisions do relate.**
0027's merge view is three resizable panes with splitters and per-pane
scrolling, which is the genuinely-dynamic layout #190 named as the case
Clay is unambiguously right for, and its author is holding
implementation until this adoption lands so it can be built on clay-cr
rather than hand-composed from `Splitter` and `Scrollbar`. That makes
0027 the first surface to be *born* under this decision rather than
migrated to it — the case where the engine costs no goldens at all,
which is the argument in §*Why the same facts support the other answer*
arriving sooner than expected.
