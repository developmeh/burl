# Design: bounded contexts, and the libraries they might one day become

Status: draft — 2026-08-15. Updated 2026-09-26 for #571: the
UI-composition kit is built, as `raylib-compose/`; see
[What was built](#what-was-built-571-measured-at-44b34494).
Companion to [`0001-ui-overview.md`](0001-ui-overview.md),
[`0002-schema.md`](0002-schema.md) and [`0003-ui-patterns.md`](0003-ui-patterns.md).
Diagrams are C4-PlantUML under [`c4/`](c4/); render with
`nix run nixpkgs#plantuml -- -tsvg docs/design/c4/*.puml` (verified, all
four compile with stock plantuml's bundled C4 stdlib).

**This document draws boundaries; it does not move code** — with the one
exception it named itself, `file_browser.cr`, which ticket #152 moved
into `raylib-widgets` on 2026-08-23 along with three others measured the
same way (see the inventory below). Nothing else here proposes an
extraction. The point is that when a second consumer for one of these
contexts appears, the seam should already be known, verified, and cheap
to cut — the way `raylib-widgets` was pulled out only after it was
obvious it contained no burl-specific code at all. Until a second
consumer exists, a boundary documented is worth more than a shard
published; a *correction* to an existing boundary is the different case,
and is what #152 was.

**Overridden for the UI-composition kit, by Paul on 2026-09-07 (D4,
`burl.burl` note 82 §10):** *"extract the UI-composition shard now"*.
The sentence above still governs every other context in this document,
and for this one it no longer does: the kit is extracted with burl as its
only consumer. The risk the rule protected against is accepted rather
than removed. Note 82 records it as *"An extraction with one consumer has
no external pressure to keep its interface honest"*, which is why the
kit's first three decisions were written before its engine: ADR-0046
(the spec language), ADR-0047 (when composition happens) and ADR-0048
(modal overlays). #571 holds the work, and plan note 191 in `burl.burl`
(*PLAN -- the UI-composition kit*) ordered it into seven slices. Six have
landed; this document is the seventh. The shard is `raylib-compose/`,
and [What was built](#what-was-built-571-measured-at-44b34494) says what
is in it.

## Diagrams

- [`c4/context.puml`](c4/context.puml) — burl among its neighbours,
  including the future UI-composition project as an external system.
- [`c4/containers.puml`](c4/containers.puml) — the three shards, two
  binaries, one file.
- [`c4/backend-components.puml`](c4/backend-components.puml) — the five
  contexts inside `burl-backend`, and the one seam that crosses into `ui/`.
- [`c4/ui-composition-outline.puml`](c4/ui-composition-outline.puml) — the
  UI-composition kit as built (`raylib-compose/`), and the data layer it
  was outlined around, which remains the destination (§ below).

## The inventory, verified against `require` lines, not the docs

Every claim of purity below was checked by reading each file's `require`
statements this session (2026-08-15), not inherited from comments.

**Already extracted — the exemplar.** `raylib-widgets/` is a
zero-dependency shard (not even raylib-cr): widget *logic* over plain
records, callers own drawing, testable with bare `crystal spec`. Its
shard.yml description states the contract; every candidate below is
measured against it.

**Pure today — extraction would be mechanical, so don't do it yet:**

| module | lines | requires | what it is |
|---|---|---|---|
| `backend/…/wiki_links.cr` | 324 | *(none)* | the one implementation of the `[[link]]` rule |
| `backend/…/sort_key.cr` | 243 | digest/sha256 | fractional index; order converges by it |
| `backend/…/zip_writer.cr` | 94 | digest/crc32 | minimal ZIP writer for the polyglot tail |
| `backend/…/device_id.cr` | 88 | uuid | UUIDv7 identity |
| `backend/…/todotxt.cr` | 336 | *(none)* | todo.txt parser **and** byte-lossless writer |
| `backend/…/mcp/protocol.cr` + `server.cr` | 342 | json | generic newline-framed JSON-RPC MCP server |
| `ui/…/rich_text.cr` | 340 | json | span model; raylib-free by declared intent |
| `ui/…/autosaver.cr` | 117 | *(none)* | debounce logic; caller supplies the clock |
| `ui/…/markdown.cr` | 349 | cmark | the finalizer-free plain-tree cmark wrapper |

The MCP trio is the one with genuine outside value: `protocol.cr` and
`server.cr` know nothing about burl (`tools.cr`, 688 lines, is the burl
adapter and would stay). There is no Crystal MCP server shard ecosystem to
speak of; the framing discipline this repo paid for in blood (see
HANDOFF's 51-lines-where-there-should-be-2 story) is exactly what such a
shard would encode structurally.

**`file_browser.cr` was the different case, and it has moved.** This
document said it: "if it moves anywhere it moves *into
`raylib-widgets`*, whose contract it already honours — that is a
boundary correction, not a new library." Ticket #152 (2026-08-23) did
exactly that, and re-measuring the rest of `ui/src/burl_ui/` at the same
time found three more that clear the same bar — `context_memo.cr`, plus
`body_memo.cr` and `body_selection.cr`, which this document's own survey
passed over because it measured "requires nothing" rather than "requires
nothing outside the destination". A module whose only dependency is a
`raylib-widgets` type is *more* obviously at home there, not less. All
four now live in `raylib-widgets/src/raylib-widgets/`, and the shard's
bare-`crystal spec` suite went 387 → 425 examples while every one of the
146 golden renders stayed byte-identical — which is what "boundary
correction" is supposed to look like.

The ticket also records what was deliberately *not* moved, so that
question does not get re-opened: `autosaver.cr`, `todotxt.cr`,
`markdown.cr` and `rich_text.cr` are pure but not widget-shaped (moving
them invents a library); `spell.cr` reads raylib-free and is disqualified
by the hand-written libhunspell binding it carries, which would end the
zero-dependency property that is the whole of the shard's contract.

`todotxt.cr` is the one row that has already moved (#175, 2026-08-23),
and it moved for a reason none of the above names: **reach, not shape.**
It was `ui/…/todotxt.cr` and is now `backend/…/todotxt.cr`, because the
readers that need it — a cross-note task reader and `burl-mcp`'s task
tools — live in `backend/` and cannot require their way up into `ui/`,
while `ui/` was already depending on `burl-backend` and so paid nothing.
The first of those two arrived with #179 and is `backend/…/tasks.cr`,
which is **not** a row in the table above and never will be: it holds a
`DB::Database` and its whole job is a query. The pure half of it —
`Tasks.of_body`, one body in, addressed tasks out — is a class method
precisely so the impure half is the only part that needs one.
That is not the rich-text answer two sections down and should not be
confused with it: `RichText`/`RichSpans` want a *shared* zero-dep shard
because they are a duplication to delete, and there is only ever one
todo.txt parser. Nor does it reopen #152's carve-out — this module is
still not widget-shaped, and `raylib-widgets` is still not where it
belongs.

**Contexts with a seam still to cut before any reuse is possible:**

- **The container vs. the domain.** `database.cr` (848 lines) is two
  contexts in one file. The byte-level half — open/save/`compact!`/
  `publish_copy_to`, the flock, `wal_autocheckpoint=0`, `ZipWriter` — is
  the "ship your app as one SQLite+ZIP polyglot file" idea of
  ADR-0011/0014/0017, and nothing about it is note-shaped. But the file
  also `require`s `notes`, `merkle` and `migrate`, and carries the
  exporters. If the container is ever reused, the cut is: container keeps
  bytes, pages, tail, locking, publication; domain keeps schema,
  migration, repositories, exports. Not worth doing speculatively — the
  natural moment is when ADR-0016 part 7's transport work touches the
  publication path anyway.
- **The rich-text rule lives in two places on purpose.** `RichText`
  (`ui/`) owns the format; `RichSpans` (`backend/`) deliberately shadows
  its insertion boundary rule because backend cannot depend on the
  renderer, and only `rich_spans_spec.cr` holds the two in step. This is
  the *only* rule in the repo enforced by spec rather than by structure.
  A zero-dep shard both sides depend on would delete the duplication —
  and is the first extraction actually worth making, because it fixes a
  documented hazard rather than tidying. Trigger: the next time either
  side's boundary rule has to change.
- **The sync substrate is not a library yet.** `merkle.cr` is coupled to
  the schema, `merkle_roots`' pinning API has no consumer, and the merge
  resolver (ADR-0016 part 6) is unbuilt. Hardening this boundary before
  the resolver exists would freeze judgements nothing has validated.

## The separate project: composing UIs faster

### What was built (#571, measured at 44b34494)

The kit exists. It is **`raylib-compose/`**, a path shard in this repo
(the name is Paul's, 2026-09-25), and burl-ui depends on it
(`ui/shard.yml:34`, measured). Every claim below names the file it was
read from at master `44b34494`, and says *measured* when a command
produced it.

**Its three ADRs** were written before its engine, as #571 required,
and Paul accepted all three as proposed on 2026-09-25:

- [ADR-0046](../adr/0046-the-composition-kit-spec-is-a-crystal-protocol-first.md)
  -- the spec is a **Crystal protocol first**, and a data layer later,
  designed off the working protocol.
- [ADR-0047](../adr/0047-the-kits-composition-is-fixed-at-compile-time.md)
  -- the set of surfaces is **fixed at compile time** with exhaustive
  dispatch, and geometry is computed every frame.
- [ADR-0048](../adr/0048-modal-overlays-are-inside-the-kits-spec.md)
  -- **modal overlays are inside the spec**, each carrying its own
  placement, moved as the rectangle it had.

Each carries dated "Decided in slice N" sections for what building it
settled.

**What is in the shard** (`raylib-compose/src/raylib-compose/`, 11 files
and 555 lines by `wc -l`, measured):

- `panel.cr` -- `Panel`: a floating panel whose one declaration yields
  its name (which is its region name and its overlay label), placement,
  regions, draw and update. `region?` lets a panel be an overlay label
  only.
- `surface.cr` -- `Surface`: a pane or strip, handed its rectangle by
  the host every frame.
- `canvas.cr` -- `Canvas`, the one paint seam: `fill`, `outline`,
  `hrule`, `text`, `measure`, `record`, `button`. Where there is ink,
  drawing and recording a region are one call.
- `role.cr` -- `Role`, eight colour roles a surface paints with instead
  of a colour.
- `geometry.cr`, `input.cr`, `placement.cr` -- `Rect` and `Viewport`,
  one frame's `Input` as a value, and `Placement::Centred`.
- `thin_lines.cr` -- the 1px line arithmetic, moved out of burl so that
  the adapter and burl share one copy (`Burl::UI::ThinLines` is an alias
  of it).
- `action_table.cr` -- `ActionTable`, the named zero-argument verb
  table. It refuses a duplicate name, names an unknown verb, and passes
  every dispatch through one observer.
- `raylib_adapter.cr` -- `RaylibCanvas` and `RaylibInput`, **the only
  file that names a raylib type**. `raylib-compose.cr` does not require
  it. This is enforced as rule 4 of `nix/arch/layering-check.sh`, whose
  standing check needs the adapter itself to match: 0 violations over
  the shard's 555 lines (measured).
- `raylib-widgets` is **not** a dependency of the kit, and not its widget
  vocabulary (ADR-0046, "Decided in slice 1"). A panel owns the widget
  state it needs. The outline below said the opposite, and the build
  decided otherwise.

**burl as its first consumer** (`ui/src/burl_ui/`, all measured by
reading the files named):

- **Drawn through the canvas**: the help panel (`help_panel.cr`) and the
  footer (`footer_surface.cr`), both raylib-free. These are the only two
  burl files that call the canvas's drawing methods (grep, measured).
- **Declared through the kit, with drawing still burl's own**:
  - `host_panel.cr` -- 16 `HostPanel` ids: 11 covering panels and the
    5 popup menus, the menus declaring no region.
  - `host_surface.cr` -- 8 `HostSurface` ids: the two offer strips, the
    link picker and conflict hover card, the tree, body and context
    panes, and the divider.
  - Their name, regions, overlay label and placement come from the
    declaration, and their draw and update call the `App` method that
    did it before. ADR-0048 "Decided in slice 3" records why that counts
    as inside the spec.
- **One registry of modes**: `App#mode_answer` (`app_kit.cr`) is the only
  map from each of the 25 `App::Mode` members to what it opens -- a kit
  panel, or a `HostMode` (`host_mode.cr`, 8 modes that only update). It
  is `in` with no `else`: deleting one arm fails the build with "case is
  not exhaustive" (measured, #571 slice 5). The overlay, the regions,
  the draw and the update all read it. `KitLayer` reproduces today's
  z-order at five positions and decides nothing more.
- **The action table**: `@actions` is an `ActionTable`. With
  `BURL_UI_ACTION_LOG` set, a script step, the Ctrl+F key and the File
  menu's Find row each log the same verb, `find` (measured on a real
  display, #571 slice 6).
- `App#draw` is a sequence of kit calls, except the search drawer (below).

**What held it to "nothing on screen changes"**: every slice was measured
at 0 differing pixels in all 507 render scenarios, at fuzz 0, against the
goldens and against its base. Every frame's manifest `regions` and
`overlay` were also compared. `ui/region-drawn-check.sh`'s rule 5 now
finds covering panels from the frames rather than a hand list, and
refuses a corpus where it finds none, or a promised panel it never saw.
The kit's own specs are 25 examples (`raylib-compose/spec/`, 5 files,
measured by `crystal spec`). burl's kit specs are
`help_panel_spec`, `footer_surface_spec`, `host_panel_spec`,
`host_surface_spec`, `kit_declarations_spec` (the registry, over a real
windowless `App`), `kit_colours_spec` and `action_table_app_spec`.

**What is not built, and where it is tracked** -- *Open* is note 61 in
`burl.burl`:

- **The data layer.** The outline's *"data, not code"* stays the
  destination, as ADR-0046 rules. So does an assistant composing UI at
  runtime (the second objective below), which waits on it.
- **Moving each host-drawn panel's drawing into the canvas** -- #571's
  third acceptance criterion, "burl-ui renders through the kit", in
  full. It is one change per panel, each at 0 px, with the per-panel
  counts on its *Open* line ("#571 AC 3 remainder (slice 3 option B)").
- **B5, the input registry** -- the nine `case @mode ... else` sites that
  answer text focus, the clipboard, typing and the footer chip. They
  are not panel arms, so slice 5's registry does not hold them. Their
  *Open* line is "#571 B5 -- a per-mode input registry"; enumerate the
  input paths first. `git grep "case @mode"` finds 10 code sites: the
  registry, and those nine (measured).
- **The search drawer**, the one direct draw call left in `App#draw`,
  named by no slice. Its *Open* line is "#571 the search drawer is the
  one direct draw call left in App#draw".
- **Key bindings as a table.** Each key still names its verb at its own
  raylib poll (ADR-0046, "Decided in slice 6").

### The outline as written (2026-08-15, kept as the record)

What follows is the outline this section held before the kit existed.
It is kept unedited because the record of what was believed is the
point. Where it and the section above disagree, the section above is
what was built: raylib-widgets is not the kit's vocabulary, and the spec
is a Crystal protocol, not data.


Two side objectives sit behind this survey: making new UIs faster to
develop, and composing UIs dynamically as features are requested — an
assistant turning "add a tag picker" into working panes rather than a
hand-written diff. **That is its own project context, not a burl
subsystem**, and this section plus
[`c4/ui-composition-outline.puml`](c4/ui-composition-outline.puml) is its
outline until it earns a repo.

What makes it plausible is that burl already runs on the three patterns
the kit would generalise, and none of them was designed for this — they
were designed for testability, which turns out to be the same property:

1. **Widgets are logic-only and callers own drawing** — the
   `raylib-widgets` contract. A composition engine can instantiate and
   drive them headlessly; a renderer adapter is the only layer allowed to
   name a raylib type.
2. **Every behaviour is a named zero-argument verb in one table**
   (`App#build_actions`). Keys, menus, right-click entries and scripted
   scenarios all dispatch through it; the comments in that method already
   state the rule as law ("a menu entry that called `EditController`
   directly would be exactly the second path this table exists to
   prevent"). A table of named verbs is precisely the surface an
   assistant can wire a new UI element to without touching app internals
   — the composition seam already exists, it is just hand-populated.
3. **Verification is scripted dispatch plus golden renders plus a real
   xdotool pass for anything input-facing.** A kit that generates UIs
   needs exactly this harness, and burl has already paid for the hard
   lessons in it (the `BURL_UI_SCRIPT` blindness to the real input
   pipeline, the five xdotool traps).

The missing piece — the actual project — is the **spec**: a declarative,
diffable description of panes, widgets and action bindings that an
assistant writes and an engine instantiates. Burl's app shell
(`app*.cr`, ~15 files) is the hand-written version of what that engine
would generate, which makes burl the first consumer and the testbed, and
also the measure of failure: if the kit cannot express burl's own three
panes, footer and overlays, it is not done.

Deliberately unresolved here, to be decided in that project's own ADRs:
what the spec language is (data format vs. Crystal DSL), whether
composition is compile-time (macro-generated app shell) or runtime
(interpreted spec, which is what "dynamic as I request features" leans
toward), and whether the modal overlays (context menu, file browser,
settings) are inside the spec or remain escape hatches. ADR-0018 removed
the third toolkit those two overlays used to be drawn by, so the question
is now about burl's own drawing rather than about a library's.
