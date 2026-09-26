# 0051. What crosses a context boundary, and how scripted scenarios stay deterministic

## Status

**Accepted — 2026-09-25.** The coordinator ruled **A with D3**: messages
on a `Channel`, applied at one point per frame, with drain-before-draw
in harness mode and `hold:`/`release:` script steps. Paul left this one
to the coordinator as mechanics. Recorded on burl note 196.

As proposed, 2026-09-25: This is #569's third ADR. It was written by
lane-569 at Paul's request via the coordinator and measured against
master `2a773a15`. **No option below is ruled.** It assumes ADR-0049's
option B and ADR-0050's option B. Under other rulings the boundary
still exists, but the list of what crosses it changes.

## Context

Measured at `2a773a15` unless it says *recalled*.

**`App` is one class across 71 files.** There are 71 files matching
`ui/src/burl_ui/app*.cr`, and all 71 reopen `class App`. They name
**406** distinct `@ivar` spellings (`grep -oE '@[a-z_][a-z0-9_]*[?!]?'`
over all of them, `sort -u`). That counts names, not declarations, so it
is an upper-bound-ish census and not an audit. #569 puts "making App's
state thread-safe wholesale" out of scope.

**The one existing off-frame worker already writes `App` directly.**
The pull fetch (`app_pull.cr:231-253`) is a spawned fiber that assigns
`@pull_identity`, `@pull_fingerprint`, `@pull_verdict`, `@pull_bytes`,
`@pull_total`, `@pull_failed` and `@pull_done` from inside the fiber.
Its progress hook calls `Fiber.yield` so that the frame gets a turn
(`:57-80`). That is correct only while the fiber shares the frame's
thread. It is the shape a naive move to another context would copy.

**Scripted scenarios are deterministic today because nothing is
concurrent.**
- `BURL_UI_SCRIPT` is dispatched in full before the first frame
  (`ui/src/ui.cr:946-965`, `App#run_script`).
- `wait:N` advances the autosave clocks by synthetic time
  (`app_script.cr:675-693`) rather than sleeping.
- The harness pins `BURL_UI_FRAME_TIME` (`ui/spec/render/harness.sh:414`)
  and captures after `BURL_UI_SCREENSHOT_FRAMES` frames, default 4
  (`ui/src/ui.cr:525`).
- Every save, export and import a script triggers has finished before
  the next line runs.

The render suite has **506** scenarios (`ui/spec/render/scenarios.tsv`,
non-comment lines). **32** of them carry a step beginning `save`,
`compact`, `wait:`, `export-`, `import-`, `serve-start` or `pull`
(`grep -cE '(^|[\t,])(save|compact|wait:|export-|import-|serve-start|pull)'`).
Those are the ones whose frame would depend on thread timing if their
work moved. The pattern's prefixes are the population. It is a prose
match on step names, not a trace of which scenarios reach `Database#save`.

**The frame has one place where other work gets a turn.** That is the
`Fiber.yield` at `ui/src/ui.cr:1140`, pinned by
`ui/spec/app_trace_spec.cr:342-375`.

## Options: what crosses

**A. Messages only. A job goes out as an immutable request on a
`Channel`, and a result comes back as an immutable record. The frame
applies results at one point per frame, beside the existing yield.**
- *Cost:* a request and result type per operation that moves. The
  frame has to show a pending state for at least one frame. The pull
  fetch's ivar writes are rewritten into results if the pull moves.
- *Buys:* `App`'s ivars are only ever touched on the frame's thread, so
  the 406 need no audit. There is exactly one place state changes
  arrive, which is also the one place a harness can control. A
  `Channel` is already the thread-safe primitive the stdlib offers
  across contexts (`fiber/execution_context.cr:19-21`).
- *Fails:* a job holding a reference to something mutable (a `Note`, a
  `Tree`, a `Database`) defeats it silently. The request types must be
  value-like, and that is checkable only by review or by a `Clone`-style
  convention, since Crystal has no `Send`.

**B. Shared ivars behind `Mutex`/`Atomic`.**
- *Cost:* an owner and a lock for every ivar a worker touches, and a
  review of all 406 names to know which those are.
- *Buys:* the least code motion. The pull fetch moves as written.
- *Fails:* one missed ivar is a data race the compiler cannot see, and
  #569 names wholesale thread-safety as out of scope.

## Options: scripted determinism

**D1. Inline in harness mode.** When `BURL_UI_SCRIPT` or
`BURL_UI_SCREENSHOT` is set, jobs run on the calling fiber, as today.
- *Cost:* a branch at the dispatch point.
- *Buys:* all 506 goldens are byte-identical by construction.
- *Fails:* the render suite never runs the concurrent path, and a busy
  state can never be photographed. That is the state AC 2 says "the UI
  shows".

**D2. Drain before draw in harness mode.** Jobs run in their context as
in production. In harness mode the frame loop waits for every
outstanding job and applies its result before drawing the next frame.
- *Cost:* a wait in the frame loop, under the harness flag. A job that
  never finishes hangs the scenario, so the wait needs a deadline and a
  refusal.
- *Buys:* the real code path runs, and a result is applied on a known
  frame. The 32 scenarios should keep their goldens: this is
  *predicted, not measured*, and it is the plan's slice to measure.
- *Fails:* still no busy frame, because the drain removes it.

**D3. D2, plus a `hold:<job>` script step** that keeps a named job
pending until the scenario ends or a `release:<job>` step runs.
- *Cost:* two script primitives, and a gate in the job runner that
  exists only for scripts (the `drag-hover:` precedent,
  `app_script.cr:686-688`).
- *Buys:* a busy state is photographable deterministically, and AC 2's
  "shows it is busy" gets a golden.
- *Fails:* one more test-only seam in the runner, which a
  presence/absence pair of scenarios has to prove fires.

## Decision

**Ruled 2026-09-25 (the coordinator): A with D3.** The recommendation
below is kept as written.

*Recommended:* **A with D3**. The reason is that messages keep `App`'s
406 ivars single-threaded without auditing them, and D3 is the only
option under which the busy state AC 2 asks for can have a golden.

## Consequences, if A and D3 are taken

- The frame loop gains one call beside `ui.cr:1140`: apply the
  finished results. `app_trace_spec.cr`'s one-yield assertion stays
  true, and gains a sibling asserting the one apply point.
- The pull fetch is not moved by this ADR. If a slice moves it, its
  ivar writes become a result first.
- `burl-otel`'s `Queue` is the one boundary that is *not* message
  passing today. The frame pushes spans, and the exporter fiber drains
  them. If the exporter moves to the network context (the plan's DNS
  slice), `queue.cr:38-44`'s four methods take one `Mutex`, exactly as
  that comment already says.

## What this does not decide

- The request and result types, which each slice defines for the
  operation it moves.
- What the busy state looks like. That is Paul's, and a wireframe.
- Whether burl-mcp's stdout contract needs anything. AC 3 is asserted
  by `backend/spec/support/mcp_trace_stdout_probe.cr`'s subprocess
  probe, and nothing here moves burl-mcp's writes.
