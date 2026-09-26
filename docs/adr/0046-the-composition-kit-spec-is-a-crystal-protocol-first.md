# 0046. The composition kit's spec is a Crystal protocol first, and data later if at all

## Status

**Proposed — 2026-09-25.** It was written for #571 (the UI-composition kit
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
  `record_vrule` calls in draw code. Each of those is an integer
  expression the goldens were recorded from.
- **Conventions that exist only as arithmetic.** A vertical rule fills
  the column at `x - 1` (`thin_lines.cr:43`). A ring is four filled
  rectangles in a fixed order (`thin_lines.cr:23`). Those are #329's and
  #324's answers to a rasteriser ambiguity, and both are pinned by
  `ui/spec/thin_lines_spec.cr`.
- **Placement policies.** `Overlay::Budget` (`overlay.cr:89`) places
  the file menu and settings (`top_for`, `rows`, `fits?`). It is used
  by 3 files. Every other panel places itself by hand (#265).
- **Mode-dependent structure.** There are 25 `App::Mode` members, and
  there are **12** `case @mode` sites in 6 files: `app.cr:5068` and
  `:5403`, `app_draw.cr:1349`, `app_body.cr:1742`, `app_footer.cr:488`,
  and six in `app_text_field.cr`. #571's body says 13 at `3d8d754a`;
  two of the grep hits are comments.
- **Verbs.** `App#build_actions` (`app_actions.cr:55`) merges 13
  groups (`editing_actions` through `export_actions`) into one table of named zero-argument procs, about 220 of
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
     moved one copy of the thin-line arithmetic. Both came in at 0 of
     500 moved frames at fuzz 0 (an exact identity test; `diff-pixels.sh` at fuzz 0 re-confirmed 0 of 506 on `lane-571-adrs`). The migration also goes file by
     file.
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
