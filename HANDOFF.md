# Handoff — end of 2026-08-08 (fifth session): D3/D4 DONE, AUTOSAVE DECIDED, ADR-0011 PERF CLOSED

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code.

## What burl is

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html)
— a tree/outline knowledge base where every node is both folder and note,
with rich attachments, cross-links, and export. Native desktop UI
(raylib, no webview), one language (Crystal), one portable file per database.

## Where things stand

Every item the previous handoff listed as open — D3, D4, the ADR-0011 perf
measurement, and the autosave policy — is done this session, with real code
and passing specs, not just written up:

- **D3 (tree editing)**: `Burl::Notes` gained a full CRUD surface
  (`create`, `restore`, `rename`, `set_body`, `move`, `delete`, plus
  `find`/`children`/`next_sort_key`/`sort_key_between` helpers) and
  `Burl::UI::EditController` (`ui/src/burl_ui/edit_controller.cr`) wraps it
  with the multi-level undo/redo docs/design/0003-ui-patterns.md calls
  "non-negotiable" — create child/sibling, rename, Tab/Shift-Tab
  indent/outdent, delete-with-subtree-undo, all headlessly specced
  (`backend/spec/notes_spec.cr`, `ui/spec/edit_controller_spec.cr`) and
  wired into `ui.cr`'s keyboard loop.
- **D4 (body editor)**: `Burl::UI::TextEditor`
  (`ui/src/burl_ui/text_editor.cr`) is a from-scratch cursor/selection/
  word-wrap/undo/clipboard text buffer — the hand-built widget
  docs/design/0001-ui-overview.md SS4 flagged as the second-largest risk
  after the tree, since raygui has no multi-line editor at all. 28 specs
  (`ui/spec/text_editor_spec.cr`) cover movement (including wrapped-line-
  aware vertical movement with a sticky desired column), selection,
  editing, typing-coalesced undo/redo, word-wrap segment tiling, hit-
  testing, and cut/copy/paste. Wired into `ui.cr` as a second pane
  (Ctrl-E to enter, Escape to leave, per design 0003's "exactly one way
  back from every state").
- **Autosave, decided**: two-tier debounce (`Burl::UI::Autosaver`,
  `ui/src/burl_ui/autosaver.cr`) — a short one flushes `TextEditor`'s
  buffer into `Notes#set_body` (cheap, WAL-protected the instant it
  runs), a longer one drives `Database#save` (the O(every note) lean-tail
  rebuild). Documented in
  [ADR-0011](docs/adr/0011-sqlite-lean-tail-polyglot.md)'s Consequences.
- **ADR-0011 perf, measured**: `backend/db/save_perf_bench.cr` seeds a
  realistic `.burl` (500 notes, ~40 MB of tier-1/tier-2 attachments) and
  times `save` — 3.6 ms after a bulk load, 1.1 ms steady-state; 20.1 ms /
  10.5 ms at 10x that. Not a bottleneck at any plausible single-user
  scale. Full numbers in the ADR's Progress section.

**Everything above was run, not just written**: `backend/spec` (12
examples) and `ui/spec` (57 examples, up from 8) both green locally and
under `nix flake check`; `packages.burl-ui` and `packages.burl-backend`
both still build under nix; `save_perf_bench.cr` was actually executed
(twice, at two scales) for the numbers above. One exception carries over
from last session unchanged — see below.

## A real nix packaging gap found and fixed this session

D3's inline-rename needed raygui's `GuiTextBox`, which is `ui.cr`'s first
actual call into a `Raygui.*` function — D0-D2 never called one. That
surfaced a latent bug: Crystal only emits a `@[Link("raygui")]` linker
requirement once code actually calls into that binding, so
`packages.burl-ui` had never actually needed `libraygui` to exist before.
It doesn't, not as a nixpkgs derivation anyway — nixpkgs' own `raygui`
package (confirmed by inspecting its derivation) ships only `raygui.h` and
a pkg-config file, matching upstream raysan5/raygui, which is never built
as a shared library either; it's a single-header library, compiled into
whatever links against it. Fixed in `ui/flake-module.nix`: a `raygui-lib`
derivation compiles the one translation unit any single-header-C-library
consumer needs (`raygui.h` with `RAYGUI_IMPLEMENTATION` defined) into a
real `libraygui.a`, added to both `packages.burl-ui` and `devShells.ui`
via `LIBRARY_PATH`. Verified by actually linking `packages.burl-ui` and
running `checks.burl-ui-spec` under nix, not assumed.

### Two more findings from running things, both worth not rediscovering

- **`RETURNING` and `REAL` affinity don't mix the way you'd expect,
  specifically through crystal-sqlite3.** A `REAL`-affinity column
  storing a whole-number value (e.g. `sort_key = 1.0`) reads back as
  `Float64` from an ordinary `SELECT` after the row is committed
  (verified directly against the driver), but reads back as `Int64` —
  raising `DB::ColumnTypeMismatchError` — from a `RETURNING` clause in
  the *same* statement as the `INSERT`. SQLite's own `sqlite3_column_type()`
  is documented to reflect the physical/internal representation rather
  than the SQL-level logical type, and its "store an integral `REAL` as
  an integer for space" optimization is apparently visible there even
  though the SQL-level `typeof()` (a different code path) always says
  `real`. Fixed with an explicit `CAST(sort_key AS REAL)` in every
  `RETURNING` clause in `backend/src/burl/notes.cr` — found by running
  `Notes#create`, not by reading it.
- **A `Proc(Nil)`-typed field can silently hold a proc that doesn't
  actually return `Nil`, and calling it segfaults instead of raising.**
  `Burl::UI::EditController`'s undo `Edit` record types both `do_it` and
  `undo_it` as `Proc(Nil)`; a literal like `->{ @notes.restore(note) }`
  (returns `Note`, a struct) type-checks fine there — Crystal target-types
  proc literals from the expected parameter type — but produced a real
  ABI mismatch at the call site, crashing with `Invalid memory access
  (signal 11)` on `redo`, not a compile error. Fixed by ending every such
  proc literal with an explicit trailing `nil`. Found by running the
  `EditController` specs, not by reading them — `crystal spec` at 18/19
  passing and then a raw segfault is not a subtle failure mode to notice
  once it happens, but nothing about the source read as wrong beforehand.

## What still couldn't be verified this session

**Still no GPU access in this sandbox** — unchanged from every previous
session, see the gotcha list below. `packages.burl-ui` compiles and links
(now including the real raygui static lib, not just raylib), and all the
logic that can be tested without a display is (`TreeView`, `EditController`,
`TextEditor`, `Autosaver` — 57 `ui/spec` examples). What is **not**
verified: whether the D3/D4 raylib glue in `ui.cr` — key handling per mode,
`GuiTextBox` for rename, the wrapped-body-text draw loop, the cursor
rectangle position — actually looks and behaves correctly on screen. In
particular:

- The `BODY_WRAP_COLUMNS = 48` constant in `ui.cr` is a placeholder, not a
  measurement — nothing in this file has measured an actual glyph width
  against `draw_text`'s default font, so the pixel math for where text and
  the cursor actually land on screen is unverified guesswork past "it
  compiles."
- Whether Ctrl-E / Escape / Tab / Shift-Tab / F2 actually feel right as a
  keyboard model, whether the two-pane layout is legible, whether
  `GuiTextBox`'s own internal cursor/selection behavior (it's raygui's,
  not `TextEditor`'s, while renaming) is sane — none of this can be judged
  without seeing it.

**Next session, if a display with real GPU access is available: actually
run `packages.burl-ui` (or the devShell binary) and look at it.** This is
the second session in a row this has been true; the UI logic underneath
is now fairly deep (tree + undo + text editing + autosave) and all of it
is still visually unverified. This should be the top priority the moment
a display is available, not deferred again.

## Next

- **D5–D8** (attachments panel, search, links/backlinks over `Notes`,
  markdown rendering/export) are the remaining build-order items from
  docs/design/0001-ui-overview.md SS6. D5 (attachments) is the natural
  next one — `save_perf_bench.cr` already exercises the `sqlar`/
  `files`/`file_chunks`/`note_files` tables directly with raw SQL because
  no Crystal API for them exists yet; that's D5's actual scope.
- **Font metrics for the body editor.** `BODY_WRAP_COLUMNS` needs to
  become a real pixel-width measurement once there's a display to
  measure against (`Raylib.measure_text` against whatever font the app
  actually uses) — see "What still couldn't be verified" above.
- **Soft-wrap-aware Home/End** in `TextEditor` — currently logical-line
  only, a documented simplification in `text_editor.cr`, not a bug.
- **Real OS clipboard.** `TextEditor#copy`/`cut`/`paste` use an
  in-process buffer; wiring raylib's `SetClipboardText`/`GetClipboardText`
  is `ui.cr`'s job, not `TextEditor`'s (same reasoning as `wrap_width` —
  see that class's own comment).
- Links-aware undo: `EditController#delete_selected`'s undo restores
  deleted notes but not `links` rows that referenced them — a documented
  gap on `Notes#delete`, natural to close once D6 (links/backlinks) exists.

## Verified facts to carry forward (don't re-derive)

- `crystal spec` and full `shards install` both work **outside nix** on
  this host — `pkg-config sqlite3` and a system Crystal/shards toolchain
  are present, so backend/ui specs iterate in ~200ms without going
  through `nix build` at all. Only `raylib`/`raygui` actually require the
  nix devShell (or system install) — nothing else in this repo does.
  Discovered and used heavily this session; worth remembering before
  reaching for `nix flake check` on every iteration.
- `Array#insert` in Crystal takes exactly one object, no variadic form —
  `TextEditor#insert_text`'s multi-line paste path inserts each new line
  one at a time at increasing indices, not via a (nonexistent)
  `insert(index, *objects)`.
- `Array#delete_at` *does* accept a `Range`, unlike `#insert` — used in
  `TextEditor#delete_selection` to remove whole lines spanned by a
  multi-line selection in one call.
- Crystal's `0` is truthy (only `nil`/`false` are falsy) — `return unless
  idx` guards throughout `text_editor.cr`/`edit_controller.cr` rely on
  this to not bail out on a legitimate index/id of `0`.
- All the facts the previous handoff carried forward (SQLite trigger
  semantics, `shards`' flat vendoring, `raylib-cr` linking directly
  against nixpkgs' `raylib`, the WASM/PGlite research being closed and
  written up in ADR-0009) still hold; not re-derived or re-listed here.

## Gotchas that survive

- **Nix flakes only see git-tracked files.** `git add` before any
  `nix build`/`nix flake check`. Bit again this session (new spec/source
  files invisible to the sandboxed build until staged).
- **`mkShellNoCC` leaks to the host toolchain** — every devShell uses
  `pkgs.mkShell`; keep it that way for new components.
- **A single-header C library (raygui) needs its own compiled artifact
  under nix** — nixpkgs shipping `raygui.h` does not mean there is
  anything to link against; see "A real nix packaging gap" above before
  adding a second such dependency and hitting the same surprise.
- **`RETURNING` can report a different SQLite type than a plain `SELECT`
  of the same column** for `REAL`-affinity columns holding whole-number
  values, specifically through crystal-sqlite3's `sqlite3_column_type()`
  path — `CAST(... AS REAL)` in the `RETURNING` list, not a Crystal-side
  workaround, is the fix (see above).
- **A `Proc(T)`-typed field/parameter can accept a literal that doesn't
  return `T` and segfault instead of failing to compile or raising** —
  end proc literals passed where `Proc(Nil)` is expected with an explicit
  trailing `nil` if the last expression isn't already `Nil`-typed by its
  own method signature.
- **SQLite specifics**: `PRAGMA foreign_keys = ON` and
  `PRAGMA journal_mode = WAL` are set via URI query params on every
  `Burl::Database` connect, not a one-time setup — SQLite doesn't persist
  `foreign_keys` in the file. The `sqlar` table's `-A`/`.archive`
  compatibility requires it to be a real table, not a view — don't
  refactor it into one without re-checking that constraint.
- **Crystal heredocs process backslash escapes like double-quoted
  strings**, and **a heredoc argument's enclosing call must close on the
  same source line the heredoc starts on** — splitting the argument list
  across lines before the heredoc body begins silently turns the next
  line into heredoc content instead of code (hit once this session in
  `Notes#restore`, caught by a syntax error, not silently).
- **No GPU in this sandbox** (`/dev/dri` owned by `video`/`render`,
  sandboxed user isn't a member). Any UI work here compiles, links, and
  passes headless specs, but cannot be visually verified — say so
  explicitly rather than claiming a screenshot-equivalent confidence
  level. Two sessions running now; see "Next session" above.
- The WASM/wasmer gotcha list (errno numbering, table lifetimes, invoke
  semantics, etc.) lives in `docs/adr/0009-wasm-embedded-postgres.md` and
  in `git log -p HANDOFF.md` for the sessions before the SQLite pivot. Only
  relevant if `pglite-embed/` research resumes.
