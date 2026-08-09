# Handoff — end of 2026-08-08 (sixth session): GL FIX MERGED, APP RUN LIVE, MOUSE/CHROME PLANNED

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code.

This session: merged the `raylib-gl` worktree (ADR-0013 GL fix + render
harness) to `master` and pushed it, then — for the first time — actually
ran `packages.burl-ui` interactively on a real display and used it. That's
what the two new sections below ("actually run interactively" and "mouse,
resizing, settings, and UI chrome") are about; everything above them is
unchanged from the fifth session's handoff.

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

## What the render harness now verifies (and what it doesn't)

> **The "no GPU in this sandbox" diagnosis every previous session
> recorded was wrong.** See
> [ADR-0013](docs/adr/0013-gl-vendor-path-and-headless-render-verification.md).
> The DRI devices carry a POSIX ACL granting this user `rw` — `getfacl`
> shows it, `ls -l` does not — and the host's own `glxinfo` reports a
> hardware-accelerated Intel Xe context on the same display. Only
> *nix-built* binaries saw no framebuffer configs, because nixpkgs'
> libglvnd looks for a GLX vendor library solely in NixOS's
> `/run/opengl-driver/lib`, so mesa was never loaded at all. Fixed in
> `ui/gl.nix`.

The D3/D4 raylib glue is no longer unverified. `checks.burl-ui-render`
renders 14 scenarios under llvmpipe with no GPU and no display, and
asserts on both structure and pixels — including the specific things the
previous handoff listed as unjudgeable:

- **The two-pane layout renders**, divider included, and the tree pane
  and body pane have been looked at.
- **`GuiTextBox` rename works on screen** — F2 swaps the row for
  raygui's text box, which paints its own focused background over the
  selection band.
- **The wrapped-body draw loop and cursor rectangle render** — Ctrl-E
  from two different selections, and Escape back to the tree, are all
  scenarios.

Still genuinely open, and *now* observable rather than guesswork:

- `BODY_WRAP_COLUMNS = 48` remains a placeholder, not a measurement, and
  so does the `cursor_col * 10` pixel math next to it. The body pane has
  only been seen with short single-line bodies from the demo seed; a
  scenario with a body long enough to wrap would be the way to find out
  what those constants actually do. `Raylib.measure_text` is right there
  and is what the manifest already uses for row geometry.
- **raygui's rename box draws its text far smaller than the tree rows**
  (its default font, against `draw_text`'s 18px) — visible in
  `ui/spec/render/golden/renaming.png`. Not a crash, a polish issue, and
  exactly the kind of thing that was invisible before.
- Whether Ctrl-E / Escape / Tab / Shift-Tab / F2 *feel* right as a
  keyboard model is still a human judgement no harness makes.

**Next session, if a display with real GPU access is available: actually
run `packages.burl-ui` (or the devShell binary) and look at it.** This is
the second session in a row this has been true; the UI logic underneath
is now fairly deep (tree + undo + text editing + autosave) and all of it
is still visually unverified. This should be the top priority the moment
a display is available, not deferred again.

> **Done.** This is what the following session did, and it needed no
> display and no GPU in the end: `nix flake check` now includes
> `checks.burl-ui-render`, and `nix run .#verify-render` does the same
> against a real display on any platform. The tree view draws its seeded
> notes at correct depths, with expand markers on parents only and the
> selection highlight on the current row.
>
> There is now a **render test harness** to build D3/D4 against, not just
> a smoke test — see "Rendering work has a harness now" below.

## Rendering work has a harness now

D3/D4 are the most visual work in the project, and they no longer have to
be verified by eye — 14 scenarios cover tree navigation, create / delete /
indent / undo / rename, and the body editor pane opened from two
selections and closed again.
[ADR-0013](docs/adr/0013-gl-vendor-path-and-headless-render-verification.md)
is the full story; the working shape is:

```
ui/spec/render/scenarios.tsv   name <TAB> comma-separated action script
ui/spec/render/expect/*.rules  what should be on screen (asserted structurally)
ui/spec/render/golden/*.png    committed reference images
ui/spec/render/harness.sh      render, check rules, compare goldens
ui/spec/render/rules.cr        the rule checker — no raylib, no GPU
ui/spec/render/README.md       the design, and how to add a scenario
```

Three layers, because none subsumes the others: expectations catch wrong
*content*, region rules catch content that is right but not visible
(background-coloured text, clipping, overdraw, tofu), goldens catch
whatever nobody wrote a rule for. The first two survive a font or mesa
bump; goldens don't, which is what they're for.

```
nix flake check                    # includes checks.burl-ui-render (Linux, hermetic)
nix run .#verify-render            # any platform, real display, auto-Xvfb if none
nix run .#update-render-golden     # re-record, then review before committing
```

**The rule that makes it worth anything**: scenario actions and keyboard
bindings dispatch through the same `actions` table in `ui/src/ui.cr` —
every tree-mode binding, D3's editing operations and D4's `edit-body`
included. Add a key binding there and it is scriptable; add it anywhere
else and the harness tests a path no user takes. New widgets should
expose their behaviour the same way.

The manifest also declares the **regions** the frame may draw into
(`tree`, `divider`, and `body` when the editor is open), and a rule
fails on ink outside their union. A new pane that forgets to declare
itself therefore fails — deliberately, since regions are a claim about
the layout and the pixels are what audit it.

Two things to know before trusting a green run:

- Goldens are exact-pixel by default (`MAX_DIFF_PIXELS=0`), which is only
  reasonable because hardware and llvmpipe renders came out byte
  identical. A nixpkgs mesa or font bump is the likely cause of a future
  mass failure; `FUZZ`/`MAX_DIFF_PIXELS` exist for that, and the diff PNGs
  the harness writes are how to tell drift from a real regression.
- A golden nobody looked at asserts only that the renderer agrees with
  itself. Review the image when you record it.

## The app was actually run interactively this session, for the first time

Not just the headless render harness — a real window, on the real display
(`DISPLAY=:0.0`, an active X11 session with hardware Intel Iris Xe
acceleration, not Xvfb/llvmpipe), built via `nix build .#burl-ui` and
launched by hand. This is the first time anyone has actually looked at and
used the tree/undo/body-editor UI D2-D4 built.

That surfaced two things a golden-image harness can't:

- **The app is unusable past a keyboard demo.** No mouse at all (click
  does nothing anywhere), fixed 800×450 window with no resize, nothing
  adjustable (font size included), no scrollbars, no toolbar, no menus.
  Functionally complete per the keyboard model in `docs/design/
  0001-ui-overview.md` SS5; nothing else.
- **A real CPU bug**: the process pins ~100% of one core continuously —
  confirmed by sampling `ps -o %cpu` twice, a second apart, both ~99.9% —
  despite `Raylib.set_target_fps(60)`. On this 8-core machine that's the
  "13%" a system monitor reports, which is what surfaced it. Not
  root-caused yet; likely `EndDrawing`'s buffer swap isn't actually
  getting a vsync signal from this X11/Mesa setup, so raylib's internal
  frame-pacing has nothing to block on and spins instead of sleeping.
  Whoever picks this up next should check that *first*, empirically, not
  assume it and patch around it — matching how ADR-0013's own GPU
  misdiagnosis went wrong.

## Next: mouse, resizing, settings, and UI chrome — planned, not started

A full plan exists for this (mouse input, resizable window, draggable
pane divider, drag-to-reparent, a settings system with font size as its
first setting, real scrollbars, a toolbar, a hand-built right-click
context menu and minimal top menu) but **no code has been written for any
of it** — the user asked for a plan, not implementation, this session.
Read it before starting: it sequences the work into four independently
shippable phases, grounds every claim in the actual raylib-cr/raygui API
surface (checked, not assumed — e.g. raygui has no context-menu or
menu-bar widget, confirmed by reading `raygui.cr`), names the exact
existing methods each phase reuses rather than rebuilds
(`TextEditor#position_at`, `EditController#move_selected_to`,
`Notes#search`, the `actions` table in `ui.cr`), and includes an explicit
gap-to-`docs/design/mockups.html` accounting of what's deliberately *not*
covered (the context column, find-as-you-type, markdown syntax
highlighting, a file picker) so scope doesn't quietly creep.

The plan file itself is session-local
(`~/.claude/plans/abstract-waddling-manatee.md`, not in this repo) — the
summary above plus this paragraph is what survives a `/clear`. If that
file is gone, the shape to reconstruct is: **Phase 1** mouse + resizable
window + pane drag + the CPU fix (foundation everything else needs);
**Phase 2** body-editor click/drag-select (reuses `TextEditor#position_at`);
**Phase 3** settings system, XDG-style app-level config (not inside
`.burl` — font size isn't document data), which is also what finally
turns `BODY_WRAP_COLUMNS` from a placeholder into a real
`Raylib.measure_text` measurement; **Phase 4** one reusable hand-built
popup-menu primitive powering both the right-click context menu and a
minimal top menu, plus a toolbar wired into the existing `actions` table.
Each phase gets its own `ui/spec/render/scenarios.tsv` entries via a small
extension to `BURL_UI_SCRIPT` (`"click:x,y"`, `"drag:x1,y1:x2,y2"`) so
mouse-driven behaviour stays test-covered through the same dispatch table
keyboard bindings already use, not a back door.

## Next (carried forward)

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
  line into heredoc content instead of code (hit once in `Notes#restore`,
  caught by a syntax error, not silently). A literal `\` meant for the
  *SQL* (e.g. `ESCAPE '\'`) needs `\\` in Crystal source, or it silently
  becomes something else — that one bit `Burl::Notes#search_like`.
- **A nix-built binary reporting "no GPU" on non-NixOS Linux is probably
  lying** (ADR-0013). nixpkgs' libglvnd only looks in
  `/run/opengl-driver/lib` for the GLX vendor library it dlopens, so on
  Ubuntu it finds nothing, never loads mesa, and raylib fails with
  `GLX: No GLXFBConfigs returned` — which reads as a missing GPU and is
  not one. Every session before this one recorded that misreading as
  fact. Before believing it, run the *host's* `glxinfo` on the same
  display; the two disagreeing is the signature. The fix is `ui/gl.nix`
  on `LD_LIBRARY_PATH`, which `packages.burl-ui`'s wrapper and the
  devShells already apply. The same trap awaits anything else here that
  wants GL, Vulkan or VA-API from nixpkgs.
  - Corollary: a bare `crystal build` binary run straight from the shell
    still fails this way. Use the wrapped `packages.burl-ui`, or be
    inside `nix develop`.
  - Xvfb needs a *second*, different variable — `LIBGL_DRIVERS_PATH`, for
    its own GLX module to find `swrast_dri.so` — plus `+iglx`. Without
    it Xvfb starts fine and silently doesn't advertise GLX at all, and
    the client says `GLX extension not found`, which looks like a client
    bug and isn't one.
- **UI work here can be visually verified now** — `nix run .#verify-render`
  (any platform, real display or auto-Xvfb) or `checks.burl-ui-render`
  (Linux, hermetic, no GPU). Hardware and llvmpipe renders of the same
  state came out byte-identical, so software rendering is a faithful
  proxy, not an approximation.
- **A Crystal local assigned both inside a block and at method level is
  method-scoped, and a closure over it reads a different cell than the
  direct assignment writes.** In `rules.cr` a `ratio` used in the per-row
  loop and again for the divider made every row's check read `0.0` while
  the interpolated failure message printed the true value — a rule
  failing while reporting numbers that prove it should pass. Same family
  as the `Proc(Nil)` segfault above: give closured locals distinct names.
- The WASM/wasmer gotcha list (errno numbering, table lifetimes, invoke
  semantics, etc.) lives in `docs/adr/0009-wasm-embedded-postgres.md` and
  in `git log -p HANDOFF.md` for the sessions before the SQLite pivot. Only
  relevant if `pglite-embed/` research resumes.
