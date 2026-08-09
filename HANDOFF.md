# Handoff — end of 2026-08-08/09 (sixth session): GL FIX MERGED, MOUSE INPUT LANDED, raylib-widgets EXTRACTED

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code.

This session, in order: merged the `raylib-gl` worktree (ADR-0013 GL fix +
render harness) to `master` and pushed it; ran `packages.burl-ui`
interactively on a real display for the first time; on the strength of what
that surfaced (no mouse, no resize, a real CPU bug), planned the mouse/
chrome work; then — asked to actually build it — extracted `TreeView`/
`TextEditor` plus three new widgets (`Splitter`, `Scrollbar`, `PopupMenu`)
into a standalone zero-dependency shard, `raylib-widgets/`, and wired
mouse input (resizable window, draggable pane divider, click-to-select/
expand, wheel scrolling, click/drag text selection) into `ui.cr` on top of
it. See "Mouse input and raylib-widgets" below for the real state; the
"planned, not started" section that used to be here is superseded by it.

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
bindings dispatch through the same `actions` table
(`Burl::UI::App#build_actions`, `ui/src/burl_ui/app.cr` since the
`ui.cr` split below) — every tree-mode binding, D3's editing operations
and D4's `edit-body` included. Add a key binding there and it is
scriptable; add it anywhere else and the harness tests a path no user
takes. New widgets should expose their behaviour the same way.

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

## Mouse input and raylib-widgets — Phase 1/2 of the plan, actually built

The plan two sections up got followed through, not just written: Phase 1
(mouse + resizable window + pane drag + a CPU-fix attempt) and Phase 2
(body-editor click/drag-select) are done, real, and specced. Phase 3
(settings/fonts) and the rest of Phase 4 (toolbar wired up, context menu
*wired in* — the widget itself exists) are not — see "Next" below for the
honest line between done and not.

**`raylib-widgets/` is a new top-level shard**, not a `ui/`-internal
module: `TreeView` and `TextEditor` moved out of `ui/src/burl_ui/` (they
had zero burl-specific code in them already — this session just made that
official) and three new widgets joined them, all with the same "pure
Crystal, zero dependencies including on raylib-cr itself, caller does all
drawing" discipline `TreeView`/`TextEditor` already had:

- **`Splitter`** — a draggable-divider state machine (press-near/drag/
  release), used for the tree/body pane divider.
- **`Scrollbar`** — offset-over-total/visible with `ensure_visible`
  (auto-scroll, replaces the hand-rolled `scroll_offset` arithmetic both
  panes used to inline separately) and thumb-drag geometry math. Wiring
  this up caught a real latent bug: the body pane was drawing *every*
  wrapped line unconditionally before this session, harmless with the
  demo seed's short bodies, a real problem the moment one grew past the
  window. Now virtualised the same way the tree pane always was.
- **`PopupMenu`** — a hand-built floating action menu (raygui has no
  context-menu or menu-bar widget at all, confirmed by reading
  `raygui.cr`). Built and specced (`raylib-widgets/spec/popup_menu_spec.cr`)
  but **not yet wired into `ui.cr`** — no right-click context menu, no top
  menu exist in the running app yet, only the reusable primitive they'll
  both use.

`TreeView` is now `TreeView(T)`, generic over anything with `id`,
`parent_id`, `sort_key` (duck-typed, checked at instantiation) instead of
hardcoded to `Burl::Note` — `ui/` instantiates `TreeView(Burl::Note)`.
Two renames came with the move, applied everywhere: `Row#note` →
`Row#item`, `#select_note`/`#replace_notes` → `#select_item`/
`#replace_items`. `TextEditor` also gained `#move_to(pos, extending)` —
mouse clicks need to jump the cursor to an arbitrary position, which none
of the existing relative `move_*` methods provided.

**Mouse input actually wired into `ui.cr`**: resizable window
(`Raylib::ConfigFlags::WindowResizable`, panes reflow from
`get_screen_width/height` every frame instead of fixed constants), the
divider drags (`Splitter`), tree rows are click-to-select and click-the-
marker-to-toggle-expand (`handle_tree_click`, called identically by real
mouse input and a `BURL_UI_SCRIPT` `"click:x:y"` step — same "no back
door" rule the `actions` table already followed, now extended to mouse),
mouse wheel scrolls both panes, and the body pane supports click-to-
position-cursor and click-drag-to-select. Two new render scenarios prove
the click path actually works end to end (`click-selects-second-root`,
`click-toggles-expand` in `ui/spec/render/scenarios.tsv`) — both goldens
were visually reviewed, not just diffed against themselves.

**The CPU bug was not fixed by this — `VSyncHint`** was added on the
theory that a missing vsync signal was why `EndDrawing` had nothing to
block on, but the same live-process measurement (`ps -o %cpu`, sampled
repeatedly, ~101% of one core) came back identical after adding it. Left
in anyway — still correct practice, does no harm. **It was properly
root-caused and fixed later the same day** — see "The CPU bug, actually
fixed" further down; don't re-diagnose it, it's done.

**Two bugs the render harness caught by actually running the new
scenarios**, not by reading the code:

- `"click:100,35"` (comma inside the coordinate pair) silently
  fragmented into two garbage steps, because the outer `BURL_UI_SCRIPT`
  parser also splits on comma. Fixed by using a colon inside the pair:
  `"click:100:35"`.
- A `Proc(Nil)`-typed closure holding a stray no-op branch
  (`body_editor.move_right(true) if false`) was dead code left over from
  an intermediate draft — cleaned up once `TextEditor#move_to` made it
  unnecessary, not shipped.

`nix flake check` is green: `checks.burl-ui-spec` (21 examples, down from
the old count now that `TreeView`/`TextEditor` specs live in
`checks.raylib-widgets-spec` instead — 69 examples there), and
`checks.burl-ui-render` (16 scenarios now, up from 14).

## `ui.cr` split, 714 lines → 155

Grew to 714 lines this session (mouse input, resize, the render-harness
manifest support all landed in one file) mixing app setup, the actions/
scripting table, per-mode input, drawing, and JSON manifest generation.
Checked before splitting, not assumed: Crystal does not share top-level
local variables across `require`d files, only `def`s/classes/constants
(confirmed with a two-file repro) — so the ~15 loose locals `ui.cr` held
(`mode`, `tree`, `body_editor`, `splitter`, the autosavers, ...) needed
somewhere to actually live, not just a mechanical file shuffle.

`Burl::UI::App` (`ui/src/burl_ui/app.cr`) now owns that state, with
`app_draw.cr` and `app_manifest.cr` reopening the same class for
`#draw` and `#write_manifest` respectively — split by concern, not by
arbitrary line count. `ui.cr` itself is down to a thin entrypoint: env
vars, window setup, the frame loop's `begin_drawing`/`end_drawing`
bracket around `app.update`/`app.draw`, nothing else.

Verified as a pure refactor, not assumed: all 16 render-harness scenarios
came back byte-identical (0 pixels differ) against the pre-split
goldens, `crystal spec` stayed 21/21, and the actual compiled binary was
smoke-tested live on the real display (full GL/shader/font init, no
crash). If more mouse/chrome work (context menu, drag-to-reparent,
settings) pushes `app.cr` past a few hundred lines again, the same
reopened-class pattern is the way to keep splitting it — e.g. a future
`app_context_menu.cr`.

## The body editor's cursor was visually broken — found by the user actually using it, not by any harness

After the split above, the user asked to just run the app and reported
"the text editor doesn't work." None of the 16 render scenarios caught
it because none of them ever typed anything — `body-open`/
`body-open-nested`/`body-closed-again` open the editor and stop, so the
cursor never left column 0, which is exactly the one position a wrong
per-character pixel width still gets right by accident.

Root cause: `cursor_x` (in what's now `app_draw.cr`) computed the
cursor's screen position as `body_pane_x + cursor_col * 10` — a flat
10-pixels-per-character guess. raylib's default font is proportional
(an 'i' is not as wide as a 'w'), so that guess drifts out of alignment
with the real glyphs `Raylib.draw_text` actually renders. The same wrong
assumption was used in reverse for click-to-position (`(mx - body_pane_x)
// 10`), so mouse clicks landed on the wrong character too. Both existed
before this session (`BODY_WRAP_COLUMNS`'s placeholder-ness was already
flagged) but nothing had actually typed multiple characters into a live
window and looked at the result until now — a mistake worth not
repeating: "the manifest/render harness passes" and "a human looked at
it" are not the same claim, and this bug is exactly the gap between them.

Fixed properly, not patched around: both directions now use
`Raylib.measure_text` against the real line text — `cursor_x` measures
the actual prefix before the cursor, and a new `App#visual_column_for_pixel`
(linear scan, `Raylib.measure_text` per candidate column — fine at
editor-buffer-line scale) does the inverse for clicks. Verified with a
new `BURL_UI_SCRIPT` primitive added specifically to make this
reproducible without real X11 input: `"type:text"` calls
`TextEditor#insert_char` per character, the same call a real keystroke
makes. A new scenario, `typed-text` (`edit-body,type:hello world`),
locks in the fix — reviewed by eye, cursor lands exactly between "world"
and "Start", not two characters into it. All 17 scenarios (16 + this
one) still pass, `crystal spec` still 21/21.

**Still open**: `body_wrap_columns` (word-wrap width, not cursor
position) is still the same `pane_width / 10` approximation — this fix
only corrected pixel-exact positioning *within* a wrapped line, not
*where* a line wraps in the first place. A long body could still wrap at
a visually wrong column. Same underlying fix (measure real text instead
of assuming a flat char width) would apply, just to `TreeView`/
`TextEditor`'s wrap-width parameter instead of a draw-time pixel — left
for the settings/font-metrics work in "Next" below, since it's the same
"real font metrics" project either way.

## The CPU bug, actually fixed

Found properly this time, in a parallel worktree
(`/home/paulscoder/repos/pg19-cpu-debug`, branch `cpu-debug`), rebased
onto this session's work and merged after independent verification —
same integration pattern as the `raylib-gl` merge earlier this session:
check the rebase is clean, run the checks, measure the claim myself, only
then fast-forward.

Root cause, measured rather than guessed: nixpkgs builds `raylib` with
`-DINCLUDE_EVERYTHING=TRUE`, which switches on `SUPPORT_BUSY_WAIT_LOOP`
— `WaitTime` compiles to a pure `while (GetTime() < target) {}` spin,
no sleep at all, so `EndDrawing`'s frame pacer burned the entire ~16ms
frame budget on `clock_gettime` every frame regardless of `VSyncHint`.
Evidence trail: `strace -c` over 6s showed zero `nanosleep` calls
(0.29s in syscalls total, ~5.5s of userspace spin); `gdb` `SIGINT` stack
samples landed in `EndDrawing → WaitTime → glfwGetTime` 3/3 times;
disassembling nixpkgs' `libraylib.so` showed `WaitTime` as two
`GetTime` calls and a `ret`, no `nanosleep`.

**Worth remembering**: `ptrace_scope` blocks *attaching* to an already-
running process (`strace -p <pid>` fails with "Operation not
permitted", confirmed independently this session too), but does not
block launching a process *under* `strace`/`gdb` from the start
(`strace -c <command>`, `gdb --args <command>`) — that's a child-tracing
relationship the same restriction doesn't cover. Don't conclude
"profiling is impossible here" from the attach form failing; try the
launch form before giving up.

Fix: a raylib overlay in `flake.nix` (`_module.args.pkgs`, applied to
the shared `pkgs` so every module and devShell links the same fixed
build) appends `-DSUPPORT_BUSY_WAIT_LOOP:BOOL=FALSE`, restoring
raylib's own default pacer (`SUPPORT_PARTIALBUSY_WAIT_LOOP`: `nanosleep`
~95% of the wait, spin only the last ~5% for precision). `VSyncHint`
stays set — still correct to request, does no harm, just was never the
actual fix.

Verified twice, not once: the original fix's own measurement (`top -b`
sampling, 2.5–6.7% of one core, down from ~100%) and an independent
re-measurement before merging (`ps -o %cpu`, 4 samples over ~4s, all
0.0%, against a live process on the real display) agree. `nix flake
check` green post-merge, all 17 render scenarios included.

## Next (carried forward)

- **D5–D8** (attachments panel, search, links/backlinks over `Notes`,
  markdown rendering/export) are the remaining build-order items from
  docs/design/0001-ui-overview.md SS6. D5 (attachments) is the natural
  next one — `save_perf_bench.cr` already exercises the `sqlar`/
  `files`/`file_chunks`/`note_files` tables directly with raw SQL because
  no Crystal API for them exists yet; that's D5's actual scope.
- **Drag-to-reparent** (mockup #3, "the operation users perform
  constantly") — still not wired up. `EditController#move_selected_to`
  and `Notes#sort_key_between` already exist and are exactly what it
  needs; what's missing is the mouse-down/drag/up state machine in
  `ui.cr` and the insertion-line visual. Natural next mouse item.
- **`PopupMenu` isn't wired into `ui.cr` yet** — the widget and its specs
  exist (`raylib-widgets/spec/popup_menu_spec.cr`), but there's no
  right-click context menu and no top menu in the running app. Wiring it
  in is also where the "what happens when a click could hit the menu or
  the tree underneath it" question (raised mid-session — no event
  propagation system exists anywhere here, every widget is a flat
  independent state machine `ui.cr` routes to by hand) actually needs an
  answer: a simple "did this consume the click" boolean checked in
  z-order, not a general bubbling/capture system nobody else needs.
- **Settings/fonts (plan Phase 3) — not started.** Recommended shape from
  the plan still stands: an XDG-style app-level config file (not inside
  `.burl` — font size isn't document data), a small `Settings` struct,
  and a settings panel reusing the `PopupMenu` floating-panel mechanism
  once it exists. This is also what would finally turn
  `body_wrap_columns` (in `app.cr` — recomputed from the body pane's
  pixel width each frame, no longer the flat `48` constant it used to
  be, but still a `pane_width / 10` guess for *where lines wrap*, not a
  real `Raylib.measure_text` measurement) into an actual font metric.
  Note this is a narrower gap than it used to be: cursor positioning
  *within* a line was fixed for real this session (see "The body
  editor's cursor was visually broken" above) — only wrap-column
  placement still uses the approximation.
- ~~The CPU bug~~ — **done**, see "The CPU bug, actually fixed" above.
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
  files invisible to the sandboxed build until staged) — twice, the
  second time for the render harness's own goldens specifically:
  `nix run .#update-render-golden` writes PNGs to the working tree, and
  `git add` has to happen *again* after that before `nix flake check`
  can see them, not just once at the start of a session.
- **A Crystal shard's `require "shard-name/sub/path"` needs its `src/`
  subdirectory to literally match the shard name, hyphen included** —
  not the underscored form Crystal identifiers use. `raylib-cr` itself
  already showed this (`src/raylib-cr/raygui.cr`, not
  `src/raylib_cr/raygui.cr`) but it wasn't connected to a rule until
  `raylib-widgets/src/raylib_widgets/` (underscored, wrong) failed to
  resolve `require "raylib-widgets/tree_view"` while `burl-backend`'s
  flat `src/burl.cr` (no subdirectory at all) resolves
  `require "burl-backend/burl"` fine — both patterns are valid, the
  underscored-subdirectory one is not. Renaming the directory (not the
  require) fixed it.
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
