# Handoff — 2026-08-10

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code. `master` is at the
fix-real-input merge, pushed, working tree clean.

## What burl is

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html)
— a tree/outline knowledge base where every node is both folder and note,
with rich attachments, cross-links, and export. Native desktop UI (raylib,
no webview), one language (Crystal), one portable `.burl` file per database.

## Where things stand

**Real X11 input testing is possible now, and it immediately found two
showstopper bugs no prior session could have caught.** `nix shell
nixpkgs#xdotool` (and `nixpkgs#xtrace`, an X11 protocol decoder) work with
no sudo needed on this host, superseding the earlier "no xdotool, no
python-xlib" finding -- that earlier finding was about the plain package
managers, nobody had tried nix itself. This matters because
`BURL_UI_SCRIPT` dispatches straight into `App#build_actions`/`#run_script`,
never touching raylib's actual keyboard/mouse pipeline, so every render
scenario -- 21 of them, all passing -- was structurally blind to bugs that
only exist in that pipeline. Both bugs below are exactly that shape, and
both are now fixed and merged. See "Verified facts" for the exact incantations.

**Storage and process model are settled and shipped.** ADR-0011 (SQLite +
lean-tail ZIP polyglot) through ADR-0013 (GL vendor-path fix + headless
render verification) are all written, accepted, and on `master`. `Burl::Database`
opens/creates/saves a real `.burl` file; `Burl::Notes` is the full traversal +
CRUD surface (create/rename/move/delete/restore, search, backlinks, tags —
`backend/src/burl/notes.cr`); `Burl::UI::EditController`
(`ui/src/burl_ui/edit_controller.cr`) wraps mutations with the multi-level
undo/redo docs/design/0003-ui-patterns.md calls non-negotiable. Autosave is a
two-tier debounce (`Burl::UI::Autosaver`): a short one flushes edited note
bodies to SQLite (cheap, WAL-protected instantly), a longer one drives the
full `Database#save` lean-tail rebuild (measured — see
`backend/db/save_perf_bench.cr` — at 3.6ms/1.1ms for a realistic 500-note/
40MB `.burl`, not a bottleneck at any plausible scale).

**The UI has a real mouse now, and it's been genuinely run and used, not
just built.** `packages.burl-ui` opens on a real display with hardware GL
(Intel Iris Xe here), resizes, and responds to both keyboard and mouse:
click-to-select/expand in the tree, a draggable pane divider, wheel
scrolling on both panes, click/drag text selection in the body editor,
**drag-to-reparent** — press a row, move past a small pixel threshold to
start a real drag, release to drop — and (this session) an adjustable font
size via Ctrl+,. `checks.burl-ui-render` (ADR-0013) renders 21 scenarios
headlessly under llvmpipe with no GPU and no display and diffs them
pixel-exact against committed goldens. `nix run .#verify-render` does the
same against whatever real display is available.

**Settings/fonts** landed this session: `Burl::UI::Settings`
(`ui/src/burl_ui/settings.cr`) is a small mutable class holding
`font_size`, JSON-serialized to an XDG-style config file (`XDG_CONFIG_HOME`
or `~/.config`, joined with `burl/settings.json`) — deliberately outside
the `.burl` file, since font size isn't document data. `BURL_UI_SETTINGS`
overrides the path, the same testability pattern `BURL_UI_SCREENSHOT`/
`MANIFEST`/`SCRIPT` already use. Ctrl+, opens a small panel built on
`RaylibWidgets::PopupMenu` — decrease/increase/close, all reachable as
named actions (`"settings"`/`"font-increase"`/`"font-decrease"`) through
the same `@actions` table keyboard bindings and `BURL_UI_SCRIPT` dispatch
through, so nothing about the panel is a scripted-only back door. Also
closed the last flat font-metric guess HANDOFF used to call out:
`body_wrap_columns` now measures a representative sample string with
`Raylib.measure_text` at the real font size instead of assuming
`pane_width / 10`.

**Drag-to-reparent** (mockup #3) landed this session:
`RaylibWidgets::TreeView#drop_target` (`raylib-widgets/src/raylib-
widgets/tree_view.cr`) is the pure geometry — given a flattened-row
insertion gap and a desired depth read from the pointer's x position, it
excludes the dragged item's own subtree from candidacy first (so a row can
never become its own parent) and returns the actual parent/prev-sibling/
next-sibling/depth/insertion-line-row, fully covered by plain-value specs,
no GPU needed. `App#handle_tree_mouse` (`ui/src/burl_ui/app.cr`) is the
mouse-down/drag/up state machine on top of it; release commits through
`EditController#move_selected_to` — the same reparent path keyboard indent/
outdent already used. Two new `BURL_UI_SCRIPT` primitives back the render
scenarios: `"drag:x1:y1:x2:y2"` (commits, for checking the result) and
`"drag-hover:x1:y1:x2:y2"` (leaves the drag in progress — the only way to
render the live insertion-line/outline visual, since every other scripted
mutation captures the frame *after* it lands). See the "hardware vs.
llvmpipe" verified fact below before re-recording goldens for anything
that draws thin lines/outlines the way this does.

Found and fixed by that work, not by reading the code:
`EditController#move_selected_to` never reselected the moved item by id
after a reorder, unlike `indent_selected`/`outdent_selected`.
`TreeView#replace_items` clamps `@selected` by *index*, not identity, so an
arbitrary drag that changed the dragged item's row index left the wrong
row highlighted afterward — caught by looking at the `drag-promoted-to-
root` golden image and noticing the wrong row was blue. Fixed and locked
in with a regression spec (`ui/spec/edit_controller_spec.cr`).

**`raylib-widgets/` is a new top-level shard**, pulled out of `ui/` because
`TreeView` and `TextEditor` turned out to have zero burl-specific code in
them. It now holds five widgets, all pure Crystal with **zero dependencies,
including on raylib-cr itself** — every widget is a state machine over
plain values; the caller (`ui.cr`/`app.cr`) does all drawing and owns all
raylib calls. This is what makes every widget testable with bare
`crystal spec`, no nix, no GPU, no display:

- `TreeView(T)` — generic over anything with `id`/`parent_id`/`sort_key`
  (duck-typed, checked at instantiation); `ui/` instantiates
  `TreeView(Burl::Note)`. Virtualised row flattening, expand/collapse,
  selection.
- `TextEditor` — cursor/selection/word-wrap/undo/clipboard over plain
  lines. `#position_at`/`#move_to` map a screen row/col to a logical
  position and jump the cursor there — what mouse clicks need.
- `Splitter` — press-near/drag/release state machine for a pane divider.
- `Scrollbar` — offset-over-total/visible, `#ensure_visible` (auto-scroll),
  thumb-drag geometry.
- `PopupMenu` — a hand-built floating action menu, since raygui has no
  context-menu or menu-bar widget at all (confirmed by reading its source).
  **Built and specced but not wired into `ui.cr` yet** — no right-click
  menu, no top menu exist in the running app.

**`ui.cr` was split** once mouse input pushed it to 714 lines mixing app
setup, the keyboard/mouse action table, drawing, and render-harness JSON
manifest generation. Checked before splitting, not assumed: Crystal does
not share top-level local variables across `require`d files, only
`def`s/classes/constants — so the ~15 loose locals `ui.cr` held (`mode`,
`tree`, `body_editor`, `splitter`, the autosavers, ...) needed a real class,
not a file shuffle. Current shape:

- `ui.cr` (155 lines) — thin entrypoint: env vars, window setup, the frame
  loop's `begin_drawing`/`end_drawing` bracket around `app.update`/`app.draw`.
- `ui/src/burl_ui/app.cr` — `Burl::UI::App`: all the state, the
  `build_actions` table (keyboard bindings and `BURL_UI_SCRIPT` steps
  dispatch through the same table — "no back door" for testability),
  `#update` (per-mode input handling).
- `ui/src/burl_ui/app_draw.cr` — reopens `App`, adds `#draw`.
- `ui/src/burl_ui/app_manifest.cr` — reopens `App`, adds `#write_manifest`
  (ADR-0013's `BURL_UI_MANIFEST` JSON support).

If more work pushes `app.cr` past a few hundred lines again, split further
the same way — e.g. a future `app_context_menu.cr` reopening `App`.

## Two real bugs found by actually using the app, both fixed and merged

Both were invisible to `checks.burl-ui-render`'s 16 scenarios at the time —
worth remembering that "the harness is green" and "a human looked at it"
are different claims, and both bugs live exactly in that gap:

1. **CPU pin — ~100% of one core continuously**, `set_target_fps(60)`
   notwithstanding. Root-caused with real tools, not guessed: `strace -c`
   (launched fresh under strace — `ptrace_scope` blocks *attaching* to a
   running process but not launching one *under* a tracer, worth
   remembering) showed zero `nanosleep` calls; `gdb` stack samples landed
   in `EndDrawing → WaitTime → glfwGetTime` every time; disassembling
   nixpkgs' `libraylib.so` confirmed `WaitTime` compiles to a pure spin
   because nixpkgs builds raylib with `-DINCLUDE_EVERYTHING=TRUE`, which
   enables `SUPPORT_BUSY_WAIT_LOOP`. `Raylib::ConfigFlags::VSyncHint` was
   tried first and measured to do nothing (vsync was never the issue).
   Real fix: a raylib overlay in `flake.nix` forcing
   `-DSUPPORT_BUSY_WAIT_LOOP:BOOL=FALSE`. Verified independently twice —
   0.0–6.7% of one core after, against ~100% before.
2. **Body editor cursor visually misaligned with the real text.** Cursor
   position (rendering, and mapping a click back to a character) used a
   flat "10 pixels per character" guess in `app_draw.cr`/`app.cr`; raylib's
   default font is proportional, so it drifted a full character or more
   within one short line. Fixed both directions with `Raylib.measure_text`
   against the real line text instead. A new `BURL_UI_SCRIPT` primitive,
   `"type:text"` (calls `TextEditor#insert_char` per character), made this
   reproducible without real X11 input, which isn't available in this
   sandbox (no sudo for `xdotool`, no pip for `python-xlib`) — added
   specifically because nothing had exercised typed text end-to-end
   before. New scenario `typed-text` locks in the fix.

Both landed via the same pattern: found/fixed on a separate git worktree,
rebased onto the latest `master`, verified independently (rebuild, run the
checks, measure the actual claim myself) before a fast-forward merge — same
discipline `raylib-gl` (the GL/render-harness work) used earlier. Worktrees
are cleaned up after merging; don't expect to find them still around.

## Next

In rough priority order:

1. **D5 — attachments panel.** The natural next backend+UI item per
   docs/design/0001-ui-overview.md SS6. `backend/db/save_perf_bench.cr`
   already pokes the `sqlar`/`files`/`file_chunks`/`note_files` tables
   directly with raw SQL because no Crystal API for them exists yet —
   that's D5's actual scope (a `Burl::Attachments`-shaped class, then the
   UI panel).
2. **Wire `PopupMenu` into `ui.cr` for the tree** — right-click context
   menu (row actions: rename/delete/indent/outdent/new-child/new-sibling)
   and a minimal top menu. `PopupMenu` now has a live consumer (the
   settings panel, `App#update_settings`/`#draw_settings_menu` in
   `app.cr`/`app_draw.cr`) to copy the shape from: entries dispatch
   through `@actions` by string, the panel draws itself from
   `menu_bounds`/`bounds_for`, click-away closes via `index_at` returning
   nil. This is also where a click-routing question needs an answer: no
   event-propagation system exists anywhere here (every widget is a flat,
   independent state machine `app.cr` routes to by hand), so "did the
   menu consume this click, or does it fall through to the tree
   underneath" needs a simple "consumed" boolean checked in z-order — not
   a general bubbling/capture system nothing else here needs.
3. Smaller open items: soft-wrap-aware Home/End in `TextEditor` (currently
   logical-line only, documented as a simplification, not a bug); a real
   OS clipboard (`TextEditor#copy`/`cut`/`paste` use an in-process buffer
   today — wiring `SetClipboardText`/`GetClipboardText` is `ui.cr`'s job,
   not `TextEditor`'s); links-aware undo (`EditController#delete_selected`'s
   undo restores deleted notes but not `links` rows referencing them —
   natural to close once D6/links exists).

D6–D8 (search, links/backlinks, markdown rendering/export) follow after D5.

## Verified facts to carry forward (don't re-derive)

- `crystal spec` and full `shards install` work **outside nix** on this
  host — `pkg-config sqlite3` and a system Crystal/shards toolchain are
  present, so specs in any of `backend/`, `ui/`, `raylib-widgets/` iterate
  in well under a second without `nix build`. Only `raylib`/`raygui`
  linking needs the nix devShell or a system install.
- A Crystal shard's `require "shard-name/sub/path"` needs its `src/`
  subdirectory to **literally match the shard name, hyphen included**, not
  the underscored form Crystal identifiers use — `raylib-cr` itself
  follows this (`src/raylib-cr/raygui.cr`); `raylib-widgets` didn't
  originally and its requires silently failed to resolve until the
  directory was renamed. A flat `src/<file>.cr` with no subdirectory
  (`burl-backend`'s shape) is the other valid pattern; an underscored
  subdirectory is not.
- `ptrace_scope` blocks *attaching* `strace`/`gdb` to an already-running
  process, but not launching a process *under* either from the start.
  Don't conclude "no profiling possible here" from the attach form failing.
- `Array#insert` in Crystal takes exactly one object, no variadic form.
  `Array#delete_at` *does* accept a `Range`, unlike `#insert`.
- Crystal's `0` is truthy (only `nil`/`false` are falsy) — `return unless
  idx`-style guards throughout this codebase rely on that to not bail out
  on a legitimate id/index of `0`.
- Hardware and llvmpipe raylib renders are byte-identical on this setup
  **for filled shapes and text** — exact-pixel golden comparison in
  `checks.burl-ui-render` is a real assertion there, not a fuzzy
  approximation. **Not true for thin 1px primitives** (`draw_line`,
  `draw_rectangle_lines`): the drag-to-reparent visual's insertion line and
  outline boxes rasterised ~122 pixels differently between the two,
  caught by `nix flake check` failing after a golden recorded with a real
  `DISPLAY` set (hardware GL, via `nix run .#update-render-golden`) was
  compared hermetically (llvmpipe, no `DISPLAY`). Fix: record goldens for
  any scenario using thin-line drawing with `env -u DISPLAY nix run
  .#update-render-golden` so the recording renderer matches
  `checks.burl-ui-render`'s — the existing divider line already worked
  around the same class of issue by asserting a 2px-wide region rather
  than an exact line position, not by relying on pixel-identical goldens.

## Gotchas that survive

- **Nix flakes only see git-tracked files.** `git add` before any
  `nix build`/`nix flake check` — including *after* `nix run
  .#update-render-golden`, which writes new goldens straight into the
  working tree.
- **`mkShellNoCC` leaks to the host toolchain** — every devShell here uses
  `pkgs.mkShell`; keep it that way for new components.
- **A single-header C library (like raygui) needs its own compiled
  artifact under nix.** nixpkgs shipping the header does not mean there's
  anything to link against — raygui is header-only upstream too. See
  `ui/flake-module.nix`'s `raygui-lib` derivation (compiles
  `RAYGUI_IMPLEMENTATION` into a real `.a`) before adding a second such
  dependency and hitting the same surprise. Related: Crystal only emits a
  library's `@[Link(...)]` linker requirement once code actually *calls*
  into that binding — `packages.burl-ui` linked fine without `libraygui`
  existing until the first `Raygui.*` call was added.
- **`RETURNING` can report a different SQLite type than a plain `SELECT`
  of the same column**, for `REAL`-affinity columns holding whole-number
  values, specifically through crystal-sqlite3's `sqlite3_column_type()`
  path. `CAST(... AS REAL)` in the `RETURNING` list is the fix, not a
  Crystal-side workaround — see `backend/src/burl/notes.cr`.
- **A `Proc(T)`-typed field/parameter can silently accept a literal that
  doesn't return `T`, and segfault instead of failing to compile or
  raising.** End proc literals passed where `Proc(Nil)` is expected with
  an explicit trailing `nil` if the last expression isn't already
  `Nil`-typed by its own method signature.
- **A Crystal local assigned both inside a block and at method level is
  method-scoped, and a closure over it reads a different cell than the
  direct assignment writes** — same family as the `Proc(Nil)` bug above;
  give closured locals distinct names. Bit `ui/spec/render/rules.cr` once.
- **SQLite specifics**: `PRAGMA foreign_keys = ON` and `PRAGMA
  journal_mode = WAL` are set via URI query params on every
  `Burl::Database` connect, not a one-time setup — SQLite doesn't persist
  `foreign_keys` in the file. The `sqlar` table's `-A`/`.archive`
  compatibility requires it to be a real table, not a view.
- **Crystal heredocs process backslash escapes like double-quoted
  strings** (a literal `\` meant for SQL, e.g. `ESCAPE '\'`, needs `\\` in
  Crystal source), **and a heredoc argument's enclosing call must close on
  the same source line the heredoc starts on** — splitting the argument
  list across lines before the heredoc body begins silently turns the next
  line into heredoc content instead of code.
- **A nix-built binary reporting "no GPU" on non-NixOS Linux is probably
  lying** (ADR-0013). nixpkgs' libglvnd only searches
  `/run/opengl-driver/lib` (a NixOS-only path) for the GLX vendor library
  it dlopens, so on any other distro it finds nothing, never loads mesa,
  and raylib fails with `GLX: No GLXFBConfigs returned` — indistinguishable
  from an actually-missing GPU unless you check. Before believing it, run
  the *host's* `glxinfo` on the same display; the two disagreeing is the
  signature. Fix is `ui/gl.nix` on `LD_LIBRARY_PATH`, applied by
  `packages.burl-ui`'s wrapper and the devShells already. Same trap awaits
  anything else here wanting GL/Vulkan/VA-API from nixpkgs.
  - A bare `crystal build` binary run straight from the shell still fails
    this way — use the wrapped `packages.burl-ui`, or `nix develop`.
  - Xvfb needs a *second*, different variable — `LIBGL_DRIVERS_PATH`, for
    its own GLX module to find `swrast_dri.so` — plus `+iglx`. Without it,
    Xvfb starts fine and silently doesn't advertise GLX at all, and the
    client fails with "GLX extension not found," which reads like a
    client bug and isn't one.
- The WASM/wasmer gotcha list (errno numbering, table lifetimes, invoke
  semantics, etc.) lives in `docs/adr/0009-wasm-embedded-postgres.md` and
  in `git log -p HANDOFF.md` for the sessions before the SQLite pivot.
  Only relevant if `pglite-embed/` research resumes.
