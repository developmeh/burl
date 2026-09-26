# 0047. The kit's composition is fixed at compile time, and its geometry is computed every frame

## Status

**Accepted — 2026-09-25.** Paul ruled all three of #571's ADRs as
proposed on 2026-09-25, recorded by the coordinator on #571's comments.
This one reads there as *"the set is fixed at compile time, with
exhaustive dispatch, and geometry is computed every frame"*. It flips in
the first commit of slice 1 of the plan (burl note 191, *PLAN -- the
UI-composition kit*).

**Corrected on 2026-09-25**, after the support seat read it against
`2a773a15`; no option's cost, buys or fails moved. It said 12 `case
@mode` sites; there are 11 (ADR-0046 has the list).

It was proposed on 2026-09-25 and written for #571 as the second of its
three ADRs, and measured against master `c43f5ab2`. It depends on
ADR-0046: a Crystal protocol first.

## Context

0004 left open *"whether composition is compile-time (macro-generated app
shell) or runtime (interpreted spec, which is what 'dynamic as I request
features' leans toward)"*. Two separate questions hide in that sentence:
**what the set of surfaces is**, and **when their geometry is worked
out**. burl answers them differently today, measured at `c43f5ab2`:

- **The set is fixed at compile time and dispatched exhaustively.**
  `App#update` (`app.cr:5068`) and `App#modal_overlay`
  (`app_draw.cr:1348-1349`) are `case @mode ... in` over all 25
  `App::Mode` members, with no `else`. `ui/region-drawn-check.sh` relies
  on that exhaustiveness for its blind spot: a panel added to neither its
  list nor `#modal_overlay` *"is invisible here ... what covers it is
  the compiler: `#modal_overlay`'s `case @mode` is exhaustive with no
  `else`"*. #73 is what a missing arm cost before that: `ContextMenu` had
  no overlay arm, and a scenario was written around the gap.
- **The geometry is computed every frame, from state.**
  `App#draw` (`app_draw.cr:315`) starts from `clear_drawn_regions` and
  records every rectangle as it draws. `#layout_regions`
  (`app_regions.cr:117`) derives the panes from `@tree_pane_width`,
  `content_h` and `@window_w`, which change with a drag, the drawer and
  a resize. Nothing is cached across frames except the `@drawn_*`
  records the manifest reads.
- **Crystal does not type-check methods nothing calls.** That is a known
  trap here: `crystal build --no-codegen` passes a mis-typed method that
  nothing calls. Whatever the kit generates at compile time is
  therefore only checked where it is instantiated, and the render corpus
  (506 scenarios) is what reaches it.

## Options

1. **Compile time: a fixed set, exhaustive dispatch, geometry every
   frame.** Surfaces and panels are Crystal types, registered where
   they are written. Dispatch is an exhaustive `case` or an enum, as
   today. Geometry is recomputed each frame.
   - *Cost:* adding a surface needs a compile, and macros, if used, add
     compile time to a build this repo already rations.
   - *Buys:* the exhaustiveness the harness leans on, the same draw order
     and allocation profile as today, and byte-identity by moving code
     unchanged (ADR-0046).
   - *Fails:* 0004's dynamic objective, an assistant adding a pane at
     runtime.
2. **Runtime, rebuilt every frame**: a surface tree built from a spec at
   the top of each frame, then laid out and drawn.
   - *Cost:* an allocation per surface per frame, in a loop that
     `idle_fps` and #366's activity bus already budget. The draw order
     is also encoded in data, so it can drift from the code that used to
     guarantee it.
   - *Buys:* dynamic composition.
   - *Fails:* exhaustiveness. A missing overlay becomes a runtime
     silence, #73's class of bug, and region-drawn-check's blind spot
     loses the compiler that covers it.
3. **Runtime, retained: a tree rebuilt only when the spec or the layout
   changes.**
   - *Cost:* invalidation. Every layout input (drag, drawer, resize,
     mode) has to invalidate correctly, and a missed invalidation is a
     stale frame. #477's texture pinning and the MCP's stale-page reads
     are this repo's record with retained state.
   - *Buys:* dynamic composition without a per-frame cost.
   - *Fails:* the same exhaustiveness loss as option 2, plus stale-frame
     bugs the goldens only see if a scenario exercises the invalidation.

## Decision

**Option 1: the set is fixed at compile time, and the geometry is
computed every frame.** The single reason is that exhaustive dispatch
over `App::Mode` is the invariant the render checks rely on for their
own blind spot. A runtime set would remove it before anything replaces
it.

Dynamic composition is not ruled out. It becomes a question for the data
layer ADR-0046 defers, and that layer would feed a registry the compiler
still checks, rather than replacing it.

## How it keeps every golden byte-identical

Per-frame computation from the same state is what burl does now, so a
surface keeps its expressions and its place in `App#draw`'s order
(panes, then in-body overlays under the body scissor, then the floating
panels in the order `app_draw.cr` draws them, then the drawer, the offer
strips and the footer). Instrument: `diff-pixels.sh` at fuzz 0 against the goldens, plus
per-frame manifest equality, as in ADR-0046.

## What this does not decide

- Whether macros generate any of the shell, or plain modules and a
  registry do. It is an implementation choice under option 1.
- Whether the 11 `case @mode` sites collapse into one dispatcher
  (#502's in-tree half). This ADR requires only that whatever replaces
  them stays exhaustive.
- The data layer, if any (ADR-0046).
