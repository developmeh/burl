# Headless render verification

How burl's UI is checked without a human looking at it. The decision and
its history are [ADR-0013](../../../docs/adr/0013-gl-vendor-path-and-headless-render-verification.md);
this is the working reference.

```
scenarios.tsv     name <TAB> script [<TAB> frames [<TAB> WxH]] — what to render
expect/*.rules    per-scenario expectations — what should be on screen
golden/*.png      committed reference frames — what it looked like
harness.sh        renders, checks rules, compares goldens
rules.cr          the rule checker (no raylib, no GPU, no display)
census.sh         the three files above agree, before anything renders
```

```
nix flake check                   # checks.burl-ui-render — hermetic, Linux
nix run .#verify-render           # same harness, outside the sandbox; darwin's only path
nix run .#update-render-golden    # re-record goldens, then review them
```

**All three rasterise through the same software GL.** On Linux each one
starts its own Xvfb with llvmpipe (`LIBGL_ALWAYS_SOFTWARE=1`) regardless
of whether the machine has a display; on darwin there is no Xvfb and
`verify-render` uses the real window server, which is the only way that
platform gets covered at all.

That is not incidental. Until #74 the two `nix run` entry points used the
host's GL whenever `DISPLAY` was set, and only the hermetic check used
llvmpipe. On an Intel Xe desktop that made 256 pixels of *every* frame
differ from the goldens, and inked `{381, 429}` — the divider line's
bottom endpoint, one pixel further right — which failed the
"nothing is drawn outside the declared regions" rule on all 91
scenarios at once. The false alarm was the mild half: `update-render-golden`
on that machine would have recorded 91 subtly different PNGs and said
nothing. Exact-pixel goldens are only honest if every entry point agrees
on the rasteriser.

`BURL_RENDER_HOST_GL=1 nix run .#verify-render` renders through this
machine's `DISPLAY` and driver instead. That answers a real question —
"does burl look the same here as it does in CI?" — but it is a question
about the driver, so a difference it reports is not automatically a burl
regression. `update-render-golden` has no equivalent flag on purpose.

## Why three layers

Each catches what the others structurally cannot.

| Layer | Source of truth | Catches | Survives font/mesa drift |
|---|---|---|---|
| Manifest expectations | `expect/*.rules` vs the manifest | wrong content, depth, marker, selection, mode | yes |
| Region rules | manifest rectangles vs pixels | invisible, clipped, overdrawn, blank, tofu, undeclared panes | yes |
| Goldens | committed PNG vs frame | anything nobody wrote a rule for | no |

Every line of `scenarios.tsv` that is neither blank nor a comment is one
scenario, from tree navigation and editing to the body editor, the mouse,
drag-to-reparent and the floating panels. The render census counts them
on every run of `just render`, `just goldens` and
`checks.burl-render-census`, as `N render scenario(s) surveyed`, and the
same count is one command away:

```
grep -cvE '^\s*#|^\s*$' scenarios.tsv
```

The middle layer is the one worth explaining, because it is the reason
this isn't just golden images.

**The manifest records intent, not display.** `ui.cr` writes, for the
captured frame, every row's text, depth, marker, selection state and the
exact rectangles it drew into. That is a scene graph a vision model would
otherwise have to *infer* from pixels — and since we own the renderer, we
emit it as ground truth instead. Geometry comes from raylib's own
`MeasureText`, not a second guess at the layout, so the manifest can
never disagree with the pixels about where something is.

But a manifest alone will happily report `drew "Welcome" at (10,10)` when
the screen shows nothing there — text in the background colour, a row
clipped by its panel, something drawn over it afterwards, a font that
failed to rasterise. Those are display failures, and no structural check
can see them.

**Region rules bridge the two**: they take each rectangle the manifest
declares and assert properties of the pixels inside it. That catches the
display failures *and* survives rasterisation drift, because it asserts
properties rather than exact contents — a mesa bump that shifts
anti-aliasing invalidates every golden but does not change "row 2's band
is SKYBLUE" or "nothing is drawn outside the panel".

Goldens stay as the backstop for regressions nobody anticipated. When
both fail, the rules are what you read.

## Adding a scenario

1. Add a line to `scenarios.tsv`: a name, a tab, and a comma-separated
   action script (`-` for none). Actions come from the `actions` table in
   `ui/src/ui.cr` — **the same table the keyboard bindings dispatch
   through**, so a scenario exercises the real path. Adding a binding
   there is what makes it scriptable. Two optional columns follow: the
   frame count, and the window size as `WIDTHxHEIGHT` (#191, #256 — three
   scenarios use `500x300`, `ui.cr`'s minimum, because 800x450 is a
   window with room to spare in it and two floating panels grew past
   their height budget with this suite reporting `ok` throughout).
2. Write `expect/<name>.rules` (see the DSL below). **Not optional**, and
   not a style rule: `rules.cr` reads an expectations file only
   `if File.exists?`, so a scenario without one is checked against the
   invariants and nothing else and reports `ok` forever. `census.sh`
   refuses that — from `just render`, `just goldens` and
   `checks.burl-render-census` — and it refuses a file with nothing but
   comments in it too, which is the same gap one file later. There is
   deliberately no way to mark a scenario as needing none; ticket #205
   walked the seventeen that had none, expecting to find some, and found
   that every single one of them was simply unfinished.
3. `nix run .#update-render-golden`, then **look at the image** before
   committing it. A golden nobody reviewed asserts only that the renderer
   agrees with itself.
4. **Verify it in a separate run**: `just goldens` (or `just box-goldens
   NAME`), then `just render` (or `just box-render NAME`) afterwards, as
   its own run. Recording and verifying in one pass can never fail: the
   golden matches what was just written. Only a second run shows a frame
   that draws something the harness does not hold still, such as a wall
   clock, a random secret or a minted key. Each of those has had to be
   pinned: `BURL_UI_CLOCK` and `BURL_UI_TODAY` for drawn times,
   `BURL_DEVICE_ID`, `BURL_STABLE_ID_SEED`, and a fixture host key
   (`harness.sh` lists them). And it pins only what is **drawn**: whether
   a time is shown at all still comes from the app, and with the
   variable unset a real run draws the real value, which a spec should
   show (#449: a merge preview's fork-point stamp differed by 5 pixels
   from a golden recorded seconds earlier).

### Re-checking rules without rendering

Editing a `.rules` file does not need a render. `rules.cr` requires
only `json`, so it builds on its own, and it judges one scenario
against a manifest and a frame already on disk:

```
crystal build ui/spec/render/rules.cr -o rr
magick OUT/NAME.png /tmp/NAME.ppm                # the harness judges a PPM
./rr OUT/NAME.json /tmp/NAME.ppm ui/spec/render/expect/NAME.rules
```

`OUT` is any directory a render left its `NAME.json` and `NAME.png` in,
such as `just box-render --out DIR NAME`'s. `nix run .#verify-render`
is **not** this loop: it re-renders every scenario, and the harness has
no skip-if-present path.

## The expectations DSL

Line-based, `#` comments, one rule per line. Values run to end of line,
so titles need no quoting.

```
rows 6                      # how many rows were drawn
selected 2                  # which row index is selected
row 2 title Examples        # the note title
row 2 text v Examples       # the full drawn string, markers and indent included
row 2 depth 1               # nesting depth
row 2 marker v              # "v" expanded, ">" collapsed, "none" for a leaf
row 2 rendered_as occluded  # how the row was drawn (see below)
region tree 0 0 200 430     # one declared region, by name and rectangle
hint Double-click, Enter or Open to choose, Esc to cancel
setting font_size 20        # one row of the settings panel, as a value
settings_scroll 1 9 10      # which form rows the panel had on screen
body_lines 2                # how many wrapped lines the body pane drew
body_drawn [x] Call Mom     # the text the read-only view laid out, `\n` per line
body_image_size a.png 88 176 # the size an inline image was drawn at
drag_target line 2 parent 1 # which rows the held drop visual describes
drag_target none            # ...or that no reparent drag is in progress
```

`drag_target` takes **row indices, never coordinates**, and either half
may be `none` on its own — `drag_target line 6 parent none` is a drop at
root, which outlines no parent. It names the rows the tree's insertion
line and outlined parent describe while a drag is held.

The pixels are deliberately not sayable here. Where each half was
actually drawn is in the manifest, and a **built-in** invariant compares
it against that row's own band — two independently recorded numbers
agreeing, which is exactly the comparison #507 broke and #508 restored.
A rule pinning `line_y 83` would be a third copy of the placement
arithmetic, spread across every expectations file that asserts a drag,
and the next change to the band's height would expire all of them at
once.

So this rule's job is to make that invariant *answerable*: it says the
drop visual was drawn at all and found the rows the gesture meant.
Without it a scenario can stop being about a drag, keep matching its
golden, and leave the invariant passing over nothing. It is currently
answerable on exactly two frames — `drag-hover-reparent` with no saved
view, and `views-band-drag-hover` with one — and the variable that
differs between them is the band, which is what #508 was about.

`setting` names any row of the settings panel — `font_size`,
`autosave_interval_seconds`, `save_on_close`, `wrap_at`,
`attachment_link_threshold_mb`, `tab_size`, `image_scale_percent`,
`spellcheck`, `composite_frames`, `idle_fps` — plus `show_note_ids`,
which has no panel row and is toggled from the File menu — compared as
text, so
`setting save_on_close false` and `setting wrap_at 60` are one rule.
`image_scale_percent` (#261) is the one of those with no row in the
panel yet, which makes it the only way to say what scale a frame was
drawn at; `body_image_size` below is the other half of that pair, and
says what came out. `composite_frames` (#324/#326) is the sharpest case
of the same thing from the other direction: it changes how the frame was
produced and not what it holds, so the picture is identical either way
and only this can say which path drew it.

`settings_scroll <offset> <visible> <total>` says which form rows the
panel had on screen (#330), and takes all three every time. Only in
`Mode::Settings`; anywhere else the manifest omits the field and the
rule fails rather than passing vacuously. It is the one thing that can
tell a panel showing rows 1..9 from one showing 0..8 — the same nine
controls in the same nine places — so a scroll offset that had stopped
moving, or a form that had lost its last row, is visible here and
nowhere else.
It exists because a changed preference moves exactly one control:
`settings-autosave-interval` and `settings-attachment-threshold` each
differ from `settings-open` by **87 pixels in an 8x12 box**, one digit
in a spinner, which is a difference a font or raygui bump re-records
without anybody reading the number. The theme is deliberately not one
of these — `theme` above reports the *live* palette, which is the
stronger claim.

`body_drawn` is the *what did it say* question, and it became a
different question from `body_text` with ticket #309. `body_text`
reports the buffer, which is the file; this reports what the read-only
structural view laid out, one laid-out row per `\n`, markers included.
Until #309 those were the same characters for every markdown frame here
— an adopted checkbox line now keeps its `x` and both dates in the file
and draws neither, so the pair of rules together is what says "the
rendering changed and the note did not". Empty for the editing view and
the plain path, which lay out no structural rendering at all.

`body_lines` is the *where did it wrap* question, where the invariant
below only asks whether the pane drew anything at all. It is the only
assertion available for a wrap setting doing its job away from the
panel, and for a display projection that shortens text: hiding a bound
link's 34-character id takes `bound-link-id-hidden`'s body from three
laid-out lines to two.

`body_image_size <name> <w> <h>` is how big an inline image came out
(#262). `body_images` says a picture reached the framebuffer and
`body_lines` says how many rows it took; neither can say what size it
was drawn at. A width bound measured against a fixed inset rather than
against the line's own indent is a picture a handful of pixels too
wide — which no reviewer has ever spotted in a golden, and which this
one line fails on.

`hint` is the file browser's hint line as the panel holds it, *before*
wrapping — which message is up, not whether it fits. Whether it fits is
an invariant (below) and needs no rule.

`rendered_as` is the odd one out: it asserts nothing about the note, only
about how the frame treated the row — `text`, `text_box` (being renamed),
`drag_outline`, or `occluded` (a modal panel is over it). Worth stating
only for `occluded`, and then only when the covering is the *point* of
the scenario: occlusion switches the ink and selection-colour invariants
below **off** for that row, so a scenario that quietly stopped being
occluded would lose assertions rather than fail one.

## Invariants (automatic, every scenario)

Never restate these in an expectations file:

- frame matches the manifest's declared window size
- every row has visible ink in its text rectangle — against that row's
  *own* background, so the selected row is checked against the highlight
  colour rather than the panel colour
- no row is a solid block (ink ratio < 0.9) — catches a fill drawn where
  a label belongs, and tofu from a missing font. Skipped for a row being
  renamed, which is a raygui text box and legitimately paints a filled
  background
- every row lies inside the tree panel — the one rule a covered row is
  still held to, since geometry is the app's claim either way. All the
  pixel rules above and the selection-colour rule below are skipped for a
  row a modal panel covers (`App#modal_overlay_bounds`): the ink in that
  band is the panel's, and asserting otherwise asserts that a modal panel
  is see-through
- rows are drawn top to bottom in index order
- at least one row was drawn, and exactly one row is selected, and its
  band is actually painted the highlight colour (for a row being renamed,
  that it is at least not the page background — the exact shade is
  raygui's theme, not ours). All three step aside for a frame with no
  rows that is *entitled* to have none: the empty-database screen, and
  the two modes that replace the outline column's contents (`Find`, and
  `Tasks` since #180), where an empty list is a state the feature is
  expected to sit in — an unasked query, a file with no todo.txt notes, a
  filter that matches nothing. What stands in for them there is stricter
  rather than weaker: an ink-ratio check over the whole column, so "the
  column is silently blank" still fails
- the pane divider is actually drawn
- in `EditBody` mode: a body region is declared, it contains real ink,
  and the editor reports at least one wrapped line
- on any frame with the file browser open: the hint lines it drew,
  rejoined, are the untruncated hint — and there is ink where it drew
  them (#200). A hint is the one string in this app whose whole job is
  to be read, and `#browse_hint_lines` wraps it and then truncates, so a
  refusal that outgrew the panel draws a frame that is valid in every
  other respect and says the opposite of what it knows. Deliberately an
  invariant and not a rule to opt into: the regression that motivated it
  went through the frames nobody had written an expectation for, and a
  rule that has to be remembered fails the same way on the next panel
  somebody adds. There is nothing to waive either — unlike a filename in
  a narrow list, which is *meant* to clip, a hint that does not fit lies
- on any frame where the conflict resolver refused a resolution: the
  refusal lines it drew, rejoined, are the untruncated reason (#378).
  The rule above, one panel over — "the next panel somebody adds" turned
  out to be this one. Sharper here in one way: the sentence lives in
  `backend/src/burl/conflicts.cr`, three files and a shard away from the
  panel that has to fit it, so the edit that breaks it is an edit nobody
  would think to re-render for
- **nothing is drawn outside the declared regions**, reported with
  coordinates
- **the frame's floating panel fits above the footer** (#191, #256).
  Read from the manifest's `overlay` field — the one panel a frame has
  up, at the rectangle it claims, with none of the border slack the
  region of the same name carries. Its own invariant rather than a case
  of the rule above, because that one reads the regions' *union*: a
  panel hanging past the footer lands on the footer's own region, which
  is legal every time, and that is exactly how the File menu (286px into
  280) and the settings panel (312 into 280) both stayed invisible here
  for months. `file-menu-small-window` and `settings-small-window` are
  what put a panel in front of it at a size where the answer can be no

## Regions

The manifest declares which rectangles the frame was allowed to draw
into. `tree`, `divider`, `footer` and `context` unconditionally, `body`
whenever a note is selected, and one per floating overlay that is up:
`empty_state`, and a panel as `panel.<mode>` (`panel.file_browser`,
`panel.settings`, `panel.theme_editor` ...) together with `panel`, the same
rectangle under the name that means every panel. The
last invariant tests against their union rather than one panel.

This is deliberate pressure on future work: **a new pane that forgets to
declare itself fails the rule.** Regions are a claim about the layout,
and the pixels are what audits the claim.

**The pressure only works while the claims stay tight.** The invariant
reads the union, so it is satisfied just as well by an honest rectangle
as by a generous one drawn around whatever was going wrong — which is
what the `region <name> <x> <y> <w> <h>` rule is for (ticket #174). It
puts a region's numbers in an expectation file, so widening one shows up
as an edit somebody has to justify rather than as silence. Use it where a
region is the subject of the scenario; the invariant covers the rest.

#174 is also the worked example of how this fails. The settings panel was
placed at x=40 w=300 with a written argument that 340 is left of the
divider's 380, so it was inside `tree` and needed no region — true of the
*default* divider, and the divider is draggable to 200. At the minimum
the panel hung 141px past the pane, over the divider and over the
`DIVIDER_GAP` strip below, and the invariant that would have said so was
never asked because no scenario moved the splitter. Both panels declare
themselves now, and `settings-narrow-tree`,
`settings-narrow-tree-dropdown-open` and `theme-editor-narrow-tree` are
the frames that ask. `split-drag:x` is the step that moves the divider,
through `Splitter#update` and therefore through the widget's own clamp.

The divider region is 2px wide for a 1px line, because
`draw_line(380, …)` measurably rasterises at x=379 here and which side of
a coordinate a thin line lands on is a GL detail rather than something
raylib pins down. The rule still fails outright if the divider vanishes.

The `DIVIDER_GAP` on either side of the body pane (x 381..399 and the
matching strip before the CONTEXT column, at the default split) is
declared by no region at all. That is the model working, not a hole in
it: the gaps are air, nothing is supposed to draw there, and the "outside
the declared regions" rule is exactly what keeps them empty. They are
also where the first stray pixel lands, which is why #74 reads as a
region-model failure when it is a rasteriser difference — a line endpoint
sliding one pixel right is out of bounds precisely because the bounds are
tight.

### The names are a public namespace now (ticket #140)

Region names used to be test vocabulary, changeable in one commit.
ADR-0024 makes them the thing a **decoration** binds a shader to, so
renaming one now breaks every notebook decorated against it. The list
this build promises is `Regions::PROMISED` in
`ui/src/burl_ui/regions.cr`, which is also where the reasoning lives —
including why three obvious-looking candidates (`tree.scrollbar`,
`body.scrollbar`, `divider.grab`) were left off it. Two of them, the
scrollbars, were added in the edits that drew them; `divider.grab` is
still off, being a hit test and not a drawing.

Two consequences for anyone writing rules here:

- **A name can repeat within one frame.** `body.caret` is one name and N
  rectangles, because Ctrl+click drops another caret. `m.regions.find {
  |r| r.name == … }` returns the first and is right for the panes;
  anything keyed to a caret wants all of them.
- **Sub-regions do not widen the union.** Every promoted name sits
  inside a pane that was already declared — a caret inside `body`, a
  zone inside `footer` — so the "nothing drawn outside" rule is exactly
  as tight as it was. `divider.grab` was dropped partly because it
  would have reached into the `DIVIDER_GAP` described above, and air is
  supposed to stay air.

## Notes

- `rules.cr` deliberately shares nothing with the UI — no raylib, no
  raylib-cr vendoring, no GPU. It inspects a frame from the outside, and
  building it that way is what stops it acquiring a dependency on the
  code it judges. It reads PPM because Crystal's stdlib has no PNG
  decoder and the harness already has ImageMagick to convert.
- **Do not reuse a local variable name between a `check` block and
  anything at method level in `rules.cr`.** Crystal makes a local
  method-scoped if it is assigned anywhere at method level, and a block
  closing over it then reads a different cell than the assignment
  writes. A `ratio` used both inside the per-row loop and later for the
  divider silently made every row read `0.0` while the interpolated
  failure message printed the true value — a rule that fails while
  reporting numbers proving it should pass. Hence `row_ratio`,
  `body_ratio`, `divider_ratio`.
- Goldens are exact by default (`MAX_DIFF_PIXELS=0`), which is
  reasonable because every entry point pins the same software
  rasteriser — not, as ADR-0013 originally recorded, because hardware
  and llvmpipe agree. They did on the one GPU that was tried; #74 found
  an Intel Xe that differs in 256 pixels per frame at 39 dB PSNR, which
  is drift by every measure except the one that matters here. `FUZZ` and
  `MAX_DIFF_PIXELS` remain for a nixpkgs mesa or font bump; on failure
  the harness prints the diff bounding box and PSNR, and a frame-spanning
  box at high PSNR means drift, not a regression — **with two
  qualifications #547 added, because that sentence was written on
  margin-preserving drift and is silent on the other kind.** A change
  that touches every pixel (a background, a palette, a theme) is also
  frame-spanning, so the box no longer separates it from drift; the
  count and the PSNR do. And until #547 such a change did not print a
  frame-spanning box at all: `%@` trims a uniform surround, and the
  changed pixels can be the surround, in which case it reported the
  bounding box of the pixels that did NOT change. Measured on a golden
  with every pixel shifted 4%: 359933 of 360000 changed and the line
  printed `179x248+431+8`, the box of the 67 that did not. The boxes
  now come off `diff-pixels.sh --bbox`, which reads the same mask the
  count is read from.
- `update-render-golden` refuses to record a frame the rules already
  reject, so a broken render cannot be blessed as the reference.
- Every golden is stored recompressed, through `golden-compress.sh`
  (`oxipng -o 4 --strip safe`): the same pixels in about half the
  bytes, and a re-recording no longer adds the weak bytes to history.
  Recording does it for you, and `checks.burl-golden-compressed` fails
  on any PNG under `ui/spec` that oxipng would still shrink, fixtures
  excepted. A golden you edited by hand: `bash
  ui/spec/render/golden-compress.sh compress <file>`.
- The harness has been verified to fail, not only to pass — see
  ADR-0013's Consequences for the three cases it was tested against.
