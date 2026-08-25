# 0027. The conflict resolver becomes an editable three-way diff

## Status

Accepted — 2026-08-24. Proposed 2026-08-23 and shipped as built:
`Conflicts::Resolution::Edited` (`backend/src/burl/conflicts.cr:62`),
`Diff3.compose_partial` (`backend/src/burl/diff3.cr:274`),
`RaylibWidgets::ThreeWayMerge`, `Mode::MergeEditor` and the
`conflict-edit`/`merge-confirm`/`merge-cancel` actions all exist and
are reachable from the UI, and `merge-editor-open` is a committed
render golden rather than a screenshot somebody took once.

The line said `Proposed` for a day past that, which is not a
bookkeeping detail: every other landed ADR in this directory says
Accepted with a date, so a reader ranking these by status concludes the
editable resolver is a proposal that never happened — while the README
links this file as the authority for a feature the app ships.
Corrected under [#227](https://todo.sr.ht/~ninjapanzer/burl/227).

## Context

The reintegration engine (#149) already does more than the current
resolver shows. `Diff3.merge(base, mine, theirs)` splices non-overlapping
word-level edits within one block automatically — verified live today,
not assumed: two different todo items edited on each side merged with
zero conflicts, two different lines of a code note merged with zero
conflicts, and two edits to the *same word* in the *same* line correctly
queued exactly one conflict, with `base_hash`/`mine_hash`/`theirs_hash`
recorded. What reaches a person when it cannot auto-merge is coarser
than what the engine computed: `Conflicts::Pending` carries whole-block
`base_text`/`mine_text`/`theirs_text`, and `Conflicts::Resolution` has
exactly two members, `Mine` and `Theirs` — deliberately. The module's
own comment gives the reasoning: "keep both" is a guess at an ordering
the person is better placed to make, "the body editor is right there."

That reasoning is half true today. The body editor genuinely is right
there — but resolving a conflict does not land you in it.
`resolve_current!` picks a side and advances to the next queued
conflict; editing the outcome means separately finding the note
afterward and reconstructing what you saw from memory, informed by
nothing.

This ADR is about closing that gap with an inline three-way diff/merge
view, built before any code, on a survey of what already exists rather
than a guess:

- **`Diff3.hunks(base_chars, side_chars)` already exists, is public,
  and is unit-tested** (`diff3_spec.cr`) — exactly the per-character
  provenance data a diff view needs, with a comment explaining why it
  is not private: "the spec pins the hunk shapes themselves." It is
  simply never surfaced past `Diff3.merge`, which computes both sides'
  hunks, tries to compose them, and returns `nil` — discarding both
  hunk arrays — the instant it finds one overlap.
- **`Conflicts::Pending` already carries all three sides as full text**
  (`base_text`, `mine_text`, `theirs_text`). Because of this, computing
  hunks for a diff view needs **no schema change and no new backend
  storage** — `Diff3.hunks` can be called directly against text a
  `Pending` row already has.
- **raylib-widgets already has the individual pieces a multi-pane
  editor needs**, each independently solid and already proven: an
  editable buffer model with word-wrap, multi-cursor, selection and
  undo/redo (`TextEditor`); a draggable one-axis divider
  (`Splitter`); a generic scroll model already used for exactly the
  "content taller than the panel" problem this needs
  (`Scrollbar`, already backing the tree, the body pane, the file
  browser). **Nothing composes them into side-by-side panes today** —
  the current conflict panel (`app_conflicts.cr`) is truncate-and-stack
  (`.lines.first(3)` then ellipsis-truncate, no wrap, no scroll), not a
  laid-out view, and was never trying to be one.
- **Colored, per-span text is an established, proven pattern** — not
  new mechanism. Both syntax highlighting and rich-text spans already
  draw `{from, to, kind}` runs across wrapped lines, non-overlapping,
  gaps filled, one `draw_text` call per run
  (`ui/src/burl_ui/app_body.cr`'s `#token_runs`). A diff view coloring
  spans by provenance (unchanged / changed-by-mine / changed-by-theirs
  / conflicting) is a third instance of the same shape.
- **The 500×300 window minimum is real and already tight**, and the
  codebase has exactly one strategy that has held up against unbounded
  content at that floor: `Scrollbar`, as the file browser uses it. The
  two panels that tried "just budget pixels tightly" instead — the
  conflict resolver itself, and the context pane's backlinks list —
  both carry comments admitting the shortfall (`app_context_pane.cr`:
  "no scrollbar in this column yet... simply stops at the footer's top
  edge"). A three-pane view is inherently wider than one editor; this
  design assumes it needs both horizontal splitting and per-pane
  vertical scrolling from the start, because nothing in this codebase
  has shown "budget tighter" working at this floor for unbounded
  content.
- **Every mode's keyboard handling goes through one named-action
  table** (`App#build_actions`) that the headless render-scenario
  harness (`BURL_UI_SCRIPT`) drives directly — stated repeatedly and
  without qualification as a hard constraint, not a style preference.
  A new mode that bypasses it is invisible to that entire test surface
  by construction.
- **Resolving with arbitrary text is a small extension of an existing
  primitive, not new machinery.** `Conflicts.resolve!`'s `Theirs`
  branch already does exactly this: `Blocks#set_text(block_stable_id,
  theirs_text)`, writing a caller-supplied string straight to the
  block's known stable id. An `Edited` resolution is the same call with
  the person's typed text instead of `theirs_text`.

## Decision

**A new `raylib-widgets` model — no raylib dependency, matching every
other widget in that shard — composing the pieces above into three
resizable panes: Mine, Theirs, Resolution.** Not Base/Mine/Theirs: base
is what the diff is computed *against*, not what a person wants to look
at, and giving it a whole pane spends a third of very little width on
the side least relevant to deciding anything.

- **Mine and Theirs are read-only `TextEditor` instances**, one each,
  colored by provenance against base using the same `{from, to, kind}`
  run pattern syntax highlighting and rich text already use. Read-only
  buys wrapping, scrolling and select-to-copy for free from a model
  that already does all three; nothing new is needed to make a buffer
  read-only beyond not routing edit actions to it.
- **Resolution is a fully editable `TextEditor`**, pre-seeded with a
  best-effort merge: hunks where only one side changed apply
  automatically (exactly what `Diff3.merge` already computes and
  currently discards on any overlap), and a genuinely conflicting hunk
  is left as mine's text — today's existing default — but *highlighted*,
  so the person sees exactly which span is unresolved instead of having
  to notice its absence. They edit that span directly; the rest of the
  buffer is ordinary text they can also touch if the auto-merge guessed
  wrong.
- **Two `Splitter`s** divide the three panes; **one `Scrollbar` per
  pane** (not synchronized scroll position — the panes are different
  lengths in general once a hunk is added or removed, and forcing them
  to move together would either fight the person's own scrolling or lie
  about alignment that no longer holds).
- **Hunk computation happens where the data already is, client-side,
  with no schema change**: `Diff3.hunks(base_chars, mine_chars)` and
  `Diff3.hunks(base_chars, theirs_chars)` against the text a `Pending`
  row already carries. The one piece of genuinely new logic is
  *aligning* those two hunk lists into agreement/overlap
  classification — what `Diff3`'s private `#compose` almost does today,
  except it bails to `nil` on the first overlap instead of reporting
  where every overlap is. This alignment function belongs in
  `backend/src/burl/diff3.cr` as a new public method (`Diff3::Hunk` is
  already a `Burl` type; the widget must not depend on it, so
  `burl_ui`'s glue code — not the widget — calls this and converts the
  result into whatever generic span shape the widget's model takes).
- **A new `Mode::MergeEditor`**, `app_merge_editor.cr` reopening `App`
  (the established shape: `app_conflicts.cr`, `app_reflow.cr`,
  `app_code.cr`, `app_rich_text.cr` are all one-feature-one-file
  precedent), with its own `update_merge_editor`/`draw_merge_editor`
  and new named actions (`"merge-accept-mine-hunk"`,
  `"merge-accept-theirs-hunk"`, `"merge-confirm"`, `"merge-cancel"`, …)
  added to `build_actions` — through the table, not around it, so
  `BURL_UI_SCRIPT` can drive it.
- **`Conflicts::Resolution` gains a third member, `Edited`**, and
  `resolve!` gains a way to carry the text: the `Theirs` branch's
  `Blocks#set_text(block_stable_id, text)` call is exactly right for
  `Edited` too, with the Resolution pane's buffer instead of
  `theirs_text`. `to_column` is a wire value forensics and other tools
  already read; `"edited"` joins `"mine"`/`"theirs"` as a third stable
  string, not a redefinition of the existing two.
- **Note-scalar conflicts stay outside this view.** They have no block
  to diff — differing title/icon/format/parent fields are rendered as
  `field: value` lines, not text a three-way diff has anything to say
  about — and keep the existing Mine/Theirs choice.
- **Reintegration stays read-only over MCP.** `Resolution::Edited` is a
  UI-driven verb only; nothing about this ADR argues for or should
  drift into exposing conflict resolution to an assistant.
  `mcp_spec.cr` already asserts no tool name matches
  `resolve|import|drain` (ADR-0015), and that assertion is what should
  keep stopping this, not an assumption nobody re-checks.

### This overturns a stated position, not an oversight

`Conflicts::Resolution` having exactly two members was a decision, made
in `conflicts.cr` before this ADR existed, with a stated reason: "keep
both" is a guess at an ordering the person is better placed to make.
Adding `Edited` is this ADR choosing to overturn that, not extend
around it, and it deserves saying plainly rather than being implied by
a diff. The distinction that makes it the right call anyway is in
*who* authors the ordering: the rejected shape was the **engine**
guessing (concatenate, interleave, mine-then-theirs, with no basis to
prefer one); `Edited` is a **person**, looking at both sides and the
safe auto-merge, typing the answer themselves. The two-member enum was
right about engines. It was never an argument about people, because
the resolver at the time gave a person nothing to look at while
deciding.

## Consequences

- The resolver stops being "pick blind, then go hunt for what you
  picked" and becomes "see what each side did, see what merged safely
  on its own, fix only what didn't."
- No backend schema change and no new storage: hunk data is derived,
  not persisted, computed from text `merge_conflicts` already holds.
  The only backend surface addition is the hunk-alignment method and
  the `Edited` resolution path.
- `raylib-widgets` gains its first genuinely multi-pane composition,
  built from pieces (`TextEditor`, `Splitter`, `Scrollbar`) that were
  each already proven independently — this is assembly, not new
  primitive design, which is what keeps the estimate believable.
- The window-size problem does not go away — three panes in 500px of
  width is genuinely tight — but the design does not pretend "budget
  tighter" will work where it has already failed twice in this
  codebase; per-pane scrolling is load-bearing from the start, not a
  retrofit.
- `Diff3::Hunk`'s existing "not `private` on purpose, the spec pins the
  exact shapes" comment turns out to have been right for a reason
  nobody needed yet — this ADR is the reason.
- Note-scalar conflicts remain a strictly smaller surface than block
  conflicts, permanently — there is no three-way text to diff for a
  changed icon, and no version of this feature should try to invent
  one.

## Alternatives considered

- **Engine-authored "keep both."** Rejected already, in `conflicts.cr`,
  before this ADR existed, for a reason this ADR does not revisit: an
  automatic ordering (concatenate, interleave, mine-then-theirs) is a
  guess the engine has no basis for. This ADR is not that — the
  auto-merge here only ever applies hunks where the two sides *agree*
  there is exactly one change; a genuine overlap is never resolved by
  guessing, only highlighted for a person to decide.
- **Base/Mine/Theirs, three read-only panes, resolve by picking one
  side per hunk with no free-text editing.** Closer to what many
  three-way merge tools do, and cheaper to build (no editable
  `TextEditor` pane, no arbitrary-text write path). Rejected because
  it does not answer what was actually asked: "allow me to
  editorialize the merge," not "let me pick a side per hunk." A
  hunk-picker is a plausible fast path to add *later* inside the
  Resolution pane (a keybinding that replaces a highlighted span with
  mine's or theirs' version of just that hunk) without changing this
  design's shape — noted as likely future work, not built first.
- **Store hunks in `merge_conflicts` at queue time instead of deriving
  them at view time.** Rejected: a block goes on being edited after a
  conflict queues (the engine's whole design keeps mine live in place),
  so hunks computed at queue time would drift from what `mine_text`
  actually is by the time someone opens the view — the same staleness
  argument `conflicts.cr` already makes for why the table stores hashes
  and not text. Deriving hunks fresh, from the same hashes-resolved-to-
  text `Pending` already does, keeps one staleness argument instead of
  two.

## More information

- Tickets: [#149](https://todo.sr.ht/~ninjapanzer/burl/149)
  (reintegration, whose engine this sits on top of).
- `backend/src/burl/diff3.cr`, `backend/src/burl/conflicts.cr`,
  `ui/src/burl_ui/app_conflicts.cr` are the code this amends.
- `raylib-widgets/src/raylib-widgets/text_editor.cr`, `splitter.cr`,
  `scrollbar.cr` are the pieces this composes; none of them change
  shape, only get assembled.
- Not scoped here, deliberately: a hunk-level accept-mine/accept-theirs
  shortcut inside the Resolution pane (noted above as likely, sensible
  future work once the base view exists); syntax-highlighting the
  Resolution pane's own text on top of diff coloring (both are
  `{from,to,kind}` runs today, and stacking two run sources on one
  buffer is a real question this ADR does not answer); anything about
  note-scalar conflicts beyond "unchanged."
