# 0046. The composition kit's spec is a Crystal protocol first, and data later if at all

## Status

**Accepted — 2026-09-25.** Paul ruled all three of #571's ADRs as
proposed on 2026-09-25, recorded by the coordinator on #571's comments.
This one reads there as *"a Crystal protocol first, with a data layer
later, designed off the working protocol"*. It flips in the first commit
of slice 1 of the plan (burl note 191, *PLAN -- the UI-composition kit*).

**Corrected on 2026-09-25**, before any engine, after the support seat
read it against `2a773a15`; no option's cost, buys or fails moved. It
said 12 `case @mode` sites in 6 files (11 in 5), 13 action groups (14
in total), that `Overlay::Budget` "is used by 3 files" (two consumers
and the file defining `#overlay_budget`), and that #152 and `ThinLines`
"both came in at 0 of 500 moved frames at fuzz 0" (only `ThinLines`'
merge records that, over `regions` only).

It was proposed on 2026-09-25 and written for #571 (the UI-composition kit
shard) as the first of the three ADRs its acceptance criteria require
before any engine is written. It was measured against master `c43f5ab2`.
The two others are ADR-0047 (when composition happens) and ADR-0048
(whether modal overlays are inside the spec).

## Context

Paul ruled D4 on 2026-09-07 (note 82 §10 in `burl.burl`): *extract the
UI-composition shard now*. The kit is outlined in
`docs/design/0004-bounded-contexts.md` ("The separate project: composing
UIs faster") and in `docs/design/c4/ui-composition-outline.puml`, whose
`UI spec` container is labelled *"data, not code"*. That label was
written as an outline, before anything was measured. #571's acceptance
criteria require the kit to express burl's three panes, its footer and
its overlays, and require burl-ui to render through it *"with every
render golden byte-identical across the move"*.

What a spec would have to carry, measured in `ui/src/burl_ui/` at
`c43f5ab2`:

- **Geometry that is computed, not declared.** `App#layout_regions`
  (`app_regions.cr:117`) emits the pane rectangles from state: the tree
  width is draggable, `content_h` shrinks when the search drawer opens,
  and panels are `bounds - 1, + 2`. There are 36 `emit.call` sites in
  that file, plus 28 `record_region`/`record_thin_outline`/`record_hrule`/
  `record_vrule` calls in draw code (31 at `2a773a15`). Each of those is an integer
  expression the goldens were recorded from.
- **Conventions that exist only as arithmetic.** A vertical rule fills
  the column at `x - 1` (`thin_lines.cr:43`). A ring is four filled
  rectangles in a fixed order (`thin_lines.cr:23`). Those are #329's and
  #324's answers to a rasteriser ambiguity, and both are pinned by
  `ui/spec/thin_lines_spec.cr`.
- **Placement policies.** `Overlay::Budget` (`overlay.cr:89`) places
  the file menu and settings (`top_for`, `rows`, `fits?`). It has two
  consumers, `app_file_menu.cr` and `app_settings.cr`, which reach it
  through `#overlay_budget` (`app_footer.cr:135`). Every other panel
  places itself by hand (#265).
- **Mode-dependent structure.** There are 25 `App::Mode` members, and
  there are **11** `case @mode` sites in 5 files: `app.cr:5068` and
  `:5403`, `app_draw.cr:1349`, `app_body.cr:1742`, `app_footer.cr:488`,
  and six in `app_text_field.cr`. #571's body says 13 at `3d8d754a`;
  `git grep "case @mode" -- ui/src` gives 13 hits, and two of them are
  comments (`app.cr:5876`, `app_file_menu.cr:785`).
- **Verbs.** `App#build_actions` (`app_actions.cr:55`) merges 14
  groups in total (`editing_actions` through `export_actions`, then
  `tracing_actions` after a comment) into one table of named zero-argument procs, about 220 of
  them by a `"name" => ->` count. 0004 calls it "the composition seam
  already exists, it is just hand-populated".
- **Colour by role.** 11 chrome roles (`chrome.cr:51`) read the live
  scheme. ADR-0024 §10 binds decorations to named regions.

## Options

1. **A data spec**: a declarative tree (JSON or similar) that an engine
   interprets.
   - *Cost:* an interpreter and a schema. Every burl-specific drawer (the
     tree rows, the body editor, the CONTEXT sections) stays code
     referenced by name, so the data layer describes mostly *where named
     code goes*. The computed geometry above needs expressions (a clamp,
     `content_h - x`, `bounds - 1`), so the format grows a small
     expression language.
   - *Buys:* a diffable file an assistant can write, which is the second
     objective in 0004. It also allows runtime composition (ADR-0047).
   - *Fails:* byte-identity. Every rectangle the goldens were recorded
     from has to be re-derived by the interpreter to the pixel, including
     the rounding and the `x - 1` convention. A single off-by-one moves
     frames, and there are two sources of geometry until the last pane
     moves.
2. **A Crystal protocol, or a DSL over one**: `Surface` (a name, a rect,
   roles, one paint seam) and `Panel` (draw, update, regions, budget) as
   Crystal modules. burl's panes and panels include them. The "spec" is
   Crystal code.
   - *Cost:* it is not diffable data, and a change needs a compile.
   - *Buys:* geometry moves as the *same expressions*, cut from `App`
     and pasted into protocol methods, so byte-identity holds by
     construction. This repo has done it that way twice: #152 moved four
     widgets into `raylib-widgets`, and `ThinLines` (merged `6f512514`)
     moved one copy of the thin-line arithmetic. `ThinLines`' merge
     records 0 of 500 frames differing from the goldens and all 500
     manifests' `regions` identical to master's (it compared `regions`,
     not `overlay`); `diff-pixels.sh` at fuzz 0 re-confirmed 0 of 506 on
     `lane-571-adrs`. #152's merge (`dfb2ecbd`) carries no identity
     line, and the corpus had 146 scenarios then. The migration also
     goes file by file.
   - *Fails:* 0004's "composing UIs dynamically as features are
     requested" is not served by a protocol alone.
3. **Protocol first, and a data layer later, designed off the working
   protocol**. The data layer is built only once burl's own shape is
   expressed in the protocol.
   - *Cost:* possibly two layers, eventually.
   - *Buys:* option 2's byte-identity now, and a data format designed
     from a shape that already runs rather than guessed.
   - *Fails:* the data layer may never be built, and 0004's assistant
     objective waits on it.

## Decision

**Option 3: a Crystal protocol first.** The single reason is that
#571's acceptance criterion is byte-identical goldens. A protocol can
carry the existing integer expressions verbatim, while a data spec has
to re-derive every one of them.

The outline's *"data, not code"* is kept as the destination and dropped
as the first step. `ui-composition-outline.puml` should say so when the
kit's first slice lands.

## How it keeps every golden byte-identical

Each surface or panel moves by cutting its geometry and draw calls out of
`App` into the protocol unchanged: the same expressions, in the same draw
order. That is the ThinLines discipline, with call sites unchanged and
one copy of the arithmetic. It is measured with `ui/spec/render/diff-pixels.sh` at fuzz 0 (the harness's own counter; bare `magick -metric AE` is not a pixel count on these frames)
against the committed goldens, never with the harness line, which gates
at `FUZZ=1%` (`ui/spec/render/harness.sh:58`). The manifest
(`app_manifest.cr:44`) must emit the same regions and overlay per frame.
Comparing every manifest's `regions` and `overlay` before and after is
the second instrument, as used on `a8b68c5a`.

## What this does not decide

- The format, or the existence, of the later data layer.
- The shard's name, and whether `raylib-widgets` becomes its widget
  vocabulary or stays beside it.
- When composition happens (ADR-0047), and overlays (ADR-0048).
- Whether the action table's verbs get typed arguments. Today they are
  zero-argument by rule, and this ADR keeps that.

## Consequences

- The kit's first slice is a protocol and one consumer, not a format.
- An assistant writing UI (0004's second objective) is deferred to the
  data layer, and that deferral is accepted rather than solved.

## Decided in slice 1

Slice 1 (the help panel through the kit, plan note 191) forced three
things this ADR left open. Paul named the shard; the other two were the
lane's calls, as the brief asked. Recorded here so the next slice
starts from them rather than rediscovering them.

- **The shard is `raylib-compose`** (Paul, 2026-09-25, via the
  coordinator). It is a path shard at `raylib-compose/` in this repo,
  with module `RaylibCompose` and `require "raylib-compose"`. The name
  makes raylib the honest first renderer rather than a leak. The rule
  "no raylib type outside the renderer adapter" still holds: the
  adapter is `src/raylib-compose/raylib_adapter.cr`, and the root file
  does not require it. `nix/arch/layering-check.sh` rule 4 enforces
  this, and the adapter is the rule's own presence control.
- **The kit has no colour type. A panel paints with a `Role`.**
  `RaylibCompose::Role` is an enum (`Background`, `Text`, `Border`), and
  the adapter resolves it through a proc the consumer supplies. burl's
  resolver is `App#kit_colour`, which reads the same `Palette` and
  `Chrome` calls the panel made before the move.
  - *Why not a colour type:* a kit colour type would be a third
    spelling of the scheme beside `Palette` and `Chrome`. A panel has
    nothing to say about colour except its role. A role is also what
    ADR-0024's decorations bind to.
  - *Cost:* a role is added to the enum when a panel first needs it, and
    the consumer's resolver `case` fails to compile until it says what
    that role is (ADR-0047).
- **`raylib-widgets` is not the kit's widget vocabulary, and the kit
  does not depend on it.** A panel owns whatever widget state it needs:
  `HelpPanel` holds a `RaylibWidgets::Scrollbar`, and that lives in
  burl's code, not the kit's.
  - *Why:* the protocol needs no widget to say where a panel goes, what
    it draws or what it declares.
  - *Cost:* the outline's "raylib-widgets: the kit's widget vocabulary"
    is not built. It is revisited when a kit-level surface itself needs
    a widget, which slice 1 did not.

It also settled two smaller things:

- **Input is a value.** A panel's `#update` takes a
  `RaylibCompose::Input`, which `RaylibInput.poll` fills from raylib. A
  panel's update is therefore a function of its input. `help_panel_spec`
  drives it headless, and the `help-wheel:` script step builds an
  `Input` rather than stubbing raylib.
- **A panel cannot close itself.** `#update` returns `Outcome::Dismiss`,
  and burl answers it with the `"escape"` verb every modal leaves by.
  Whether a panel is open is the host's state, and the kit does not
  hold it.

`ThinLines` moved into the kit, because the adapter draws a panel's
outline and cannot reach back into burl for the arithmetic. burl reaches
it through an alias, so there is still one copy. Its spec moved with
it. `thin_lines.cr` and `ui/spec/thin_lines_spec.cr` in the Context
above now live under `raylib-compose/`.

## Decided in slice 2

Slice 2 (the footer through the kit) added the `Surface` half of #571's
"Surface protocol (a name, a rect, roles, one paint seam)", and changed
two slice-1 choices.

- **A surface is handed its rectangle; a panel places itself.** The
  footer's rectangle depends on the host's whole layout (`#footer_y`,
  the window width), so the host computes it every frame (ADR-0047)
  and hands the same rectangle to the draw and to the region. A
  floating panel keeps its own placement, as ADR-0048 rules.
- **The canvas's host is an interface, not five procs.**
  `RaylibCanvas::Host` (`kit_font`, `kit_text_spacing`, `kit_colour`,
  `kit_record`, `kit_measure`) replaced slice 1's constructor procs once
  the footer needed measurement. The reason is burl's own argument for
  its Clay target: the seam must never become a second text pipeline,
  and a proc parameter makes a raw raylib closure the shortest thing to
  pass. burl answers each question with the method its own drawing
  already calls (`#measure_text`, `#face_font`, `#record_region`).
- **The canvas grew `hrule`, `record`, `measure` and `button`.** `record`
  alone is for a band around ink drawn by other calls. `button` is an
  immediate-mode control, so drawing it and asking whether it fired are
  one call. The adapter calls `Raygui`, so rule 4's arm A now covers
  `Raygui` and `Rlgl` as well as `Raylib`.
- **Five roles were added, by meaning:** `Rule`, `Label`, `Hint`, `Ink`,
  `Highlight`. `Label` (`Chrome.text`) is not `Text` (`Palette.text`):
  they are different colours, and a panel's body and chrome's own
  captions mean different things.
- **A surface may ask its host rather than be handed a snapshot.** The
  footer's trigger runs a verb mid-draw, so the chips read after it see
  its effect. `FooterSurface::Host` is asked in the order the old draw
  computed each value, and a spec pins that order.

## Decided in slice 6

**2026-09-26, lane-571.** The action table is a kit type,
`RaylibCompose::ActionTable`: named, zero-argument verbs (this ADR's
rule, kept), with the consumer's call sites unchanged (`table["x"].call`,
`table["x"]?`). The call sites stay the same shape; two things differ
from the Hash it replaces:

- **A name registered twice is refused** (`DuplicateAction`) instead of
  the later silently replacing the earlier. burl has no duplicate today,
  which building its `App` proves. A literal colliding with a minted
  family (`open-recent:0`) is caught at startup, where the Hash had kept
  whichever came second.
  - **Corrected 2026-09-26** (the support seat): `@actions` is fed by
    **16** tables, not 14. `build_actions` merges 14, and `App#initialize`
    chains `import_pick_actions` and `read_actions`.
  - Every one of the 16 is a Hash literal, so a verb one table names
    twice had collapsed before `DuplicateAction` could see it. The table
    catches a name two tables share; a name one table repeats is refused
    at compile time by burl's `verb_table` macro, which wraps each
    literal.
- **Every dispatch passes one observer.** Each verb is wrapped once at
  registration, and the wrapper reads the observer at dispatch, so the
  observer may be set before or after (burl sets it before any table is
  merged). So a key, a menu entry and a script that name the same
  verb are seen to reach the same entry. burl exposes it as
  `BURL_UI_ACTION_LOG` (one name per line, unset by default), which is
  how the real display shows the key and the menu routes, because a
  spec cannot press a key.

Not decided here: whether the key bindings themselves become a table,
since today each binding names its verb at the key's own poll; or
whether a verb ever takes arguments.
