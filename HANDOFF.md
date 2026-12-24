<!--
This file is the standing-facts half of the old handoff document. It is
NOT a log. Everything here was measured once and stays true; read it
before re-deriving anything about this host, nix, raylib, SQLite or
Crystal.

The session-log half (entries from 2026-08-22 to 2026-08-30, including
the v1.23.0 font-charset release) was archived at
[docs/handoff/2026-08-30-font-charset-fix.md](docs/handoff/2026-08-30-font-charset-fix.md)
when the handoff was retired on 2026-08-30 — the log had become a
document no session could read in one pass, and the only part future
sessions need open is this one. Where this file disagrees with an ADR or
the code, trust the ADR and the code.

One further entry is archived beside it:
[docs/handoff/2026-08-24-shader-branch-merge.md](docs/handoff/2026-08-24-shader-branch-merge.md),
written on `adr-0023-shaders-local` and never on master, which is why
the retirement above did not sweep it up.

Entries are newest-first, in this file and in every archive, and since
#203 that is checked rather than remembered: `docs/handoff/order-check.sh`
runs inside `nix flake check` as `checks.burl-handoff-order` and fails
on an entry whose date does not descend, or whose heading carries no
date at all. A rebase moves code and not prose, which is exactly how the
order broke the one time anybody caught it.
-->

# Standing facts

Not a log. These were measured once and stay true; the session entries
in the archive above are what changed. Everything here outlived the
entries it was written in.
## Verified facts to carry forward (don't re-derive)

- **`checks.burl-discovery-netns` needs the host kernel's `wireguard`
  module** (BUG NETNSP2P, plan 411, 2026-10-29). Arm 8c of
  `backend/spec/discovery/netns-serve.sh` makes a WireGuard link, because
  the build sandbox has no `/dev/net/tun` for a tun device. Without the
  module, arm 8c refuses and fails the check, naming it; `modprobe
  wireguard` fixes it. On this host (kernel 6.12.93, `CONFIG_WIREGUARD=m`,
  `kernel.modules_disabled` 0) the module does not need loading by hand:
  creating a link from an unprivileged user namespace autoloads its
  module, measured with `nlmon` from a namespace on the host and with
  `ifb` from a namespace inside a nix build, each absent from
  `/sys/module` before and present after. Not measured: a kernel with
  `modules_disabled` set, or one where wireguard is not built at all.

- **A concurrent-write conflict is now a mark in the body's gutter, and
  the whole cycle was driven live rather than asserted** (#338,
  2026-09-05). Two real processes on one `.burl`, on a real display, with
  a real pointer: burl-ui open on note 1, somebody types into the line
  and it autosaves, `burl-mcp` writes back with the base hash it read
  before that, and the merge queues the assistant's version into
  `write_conflicts` instead of writing it into the note. The MCP response
  carries `conflicts: 1` **and `awaiting_resolution: true`**, which is
  #338's answer to "does the writer learn a human owes a decision" — a
  well-behaved client stops there rather than writing again.

  What the person sees, verified through raylib's real mouse pipeline
  and not through `BURL_UI_SCRIPT`: a mark appears in a gutter that is
  zero pixels wide until a note has one, the footer says `1 marked
  line`, hovering shows both versions without entering anything, and
  clicking opens a three-way anchored *under that line* rather than a
  modal over the note. Taking a version writes it into the block and
  retires every row on the line; the row keeps `resolution='theirs'` and
  a `resolved_at` rather than being deleted, so the file records what
  happened.

  **The table is load-bearing and that was accepted rather than
  overlooked.** `Conflicts` stores hashes because a drain's three sides
  are already in the object store, and an unresolved `merge_conflicts`
  row keeps them there by being a GC root in its own right (#361 — this
  paragraph used to say `Import` "pinned all three sides", which was
  true of base and theirs and never of mine). Nothing of the sort
  applies to a live-write conflict: the write that lost was never
  applied and there is no object to name. So
  `write_conflicts.theirs_text` is the only copy of that text in this
  database. It is not lost from the world — the writer that sent it got
  `conflicts: 1` back and still holds its own copy — but losing the
  table loses it from here, which is a thing to know rather than to
  discover. The consolation is that a `TEXT` column has no #361 to
  have: `compact!` cannot collect it.
- **ADR-0023's shader feature is in the tree and switched off**
  (2026-09-03). Roughly 3,600 lines across eleven files — the `shaders`
  table, the compile cache, the uniform contract and the diamond, the
  icon picker, the per-file trust boundary, the bench — all of it built
  and none of it reachable. Grepping for `shader` will find a working
  feature; running burl will not.

  **The switch is `ui/src/burl_ui/shader_feature.cr`, it is one
  constant, and it names the three seams that read it.** Do not conclude
  from a call site that the feature is live: `ShaderInventory.by_name`
  answers "nothing" *above* the `BURL_UI_SHADER_SOURCES` branch, so the
  stand-in that exists to make the trust offer reachable no longer
  reaches it either. No sources means no digest, and a nil digest is
  what both `App#shader_icons_enabled?` and `App#shader_offer_wanted?`
  refuse on, so nothing runs and nothing is asked.

  Two things it leaves behind that are *not* dormant, because they are
  not the shader feature: the tree's left gutter (#132/#134, which is
  what gave the slot a cell) and the `shaders` table itself, which
  `#to_v13` creates in every `.burl` this build opens. That table costs
  **three 4096-byte pages, 12 KB, measured** — a root page, its
  `sqlite_autoindex`, and a second `sqlite_schema` page the trigger's
  DDL pushes it onto — and is why the render fixtures' footer reads
  262.1 KB rather than 250.1.

- **xdotool against the real binary has a ceiling as well as a floor**
  (2026-08-25, #188). The floor was already written down: a bare
  `xdotool click` or `key` is faster than raylib's per-frame poll and is
  missed entirely, so events are held. The ceiling is burl's own key
  repeat — **0.35s delay, then 0.04s interval** — and a hold that runs
  past it repeats the key. One "press" of Delete removed **four**
  characters, silently, and it reads as a caret bug rather than a
  harness one.

  The trap is not the `sleep` value. It is **shelling out through `nix
  shell nixpkgs#xdotool` per call**, whose startup stretches a nominal
  0.3s hold past 0.35s. Resolve the binary once — take the shell around
  the whole pass, or capture the store path — and hold **0.25s**.

- **`DISPLAY=:0` on this host can go deaf mid-session** (2026-08-25,
  #188). Window focused and active per `xdotool`, `import -window`
  returning stale content, `import -window root` at the window's
  geometry returning solid black, no ibus, screensaver disabled. A
  private Xvfb worked first try. Do not spend a session debugging `:0` —
  the private Xvfb is strictly better here anyway, because `xdotool
  search --pid` on `:0` can match a *different* burl-ui, including the
  one with somebody's real notes in it.

- **`App#shutdown!` before `Raylib.close_window` is a constraint again**
  (2026-08-25, ADR-0029). `ui.cr`'s comment had downgraded that ordering
  to "a habit rather than a constraint" when the last thing needing it
  went away. #87 put a texture on the GPU — the first time burl has ever
  held a GPU resource it must give back — and `UnloadTexture` after
  `close_window` is unsafe, the same trap `app_context_menu.cr`
  documented for `UnloadNuklear` before ADR-0018. A `finalize` is not an
  answer: it runs when the collector feels like it, which is exactly the
  guarantee nobody can make about the window.

- `crystal spec` outside nix is **`raylib-widgets/` only** as of D8
  (2026-08-14). That shard has no dependencies, so it still iterates in
  milliseconds. `backend/` and `ui/` both depend on the `cmark` shard now
  (the HTML exporter and the structural view), and its `postinstall`
  git-clones and cmake-builds cmark-gfm — `cmake` is not on this host, a
  nix sandbox could not run it either, and the binding's
  `@[Link(ldflags: ".../ext/libcmark-gfm*.a")]` wants archives that are
  therefore never built. A checkout's `crystal spec` fails at
  `require "cmark"`. Run them under nix (`nix flake check` covers all
  three suites now — `checks.burl-backend-spec` was added with D8 for
  exactly this reason), or hand-vendor once:
  `shards install --skip-postinstall`, then copy `libcmark-gfm.a` and
  `libcmark-gfm-extensions.a` from `nixpkgs#cmark-gfm` into
  `lib/cmark/ext/`. `ui/` has needed that second recipe for a while and
  nothing said so.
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
- Inside a `Burl::UI::App` method, call a class method as
  `Burl::UI::App.foo` or `self.class.foo`, never as bare `App.foo`.
  `ui/spec/composition_spec.cr` subclasses App at top level
  (`class CvShaderApp < Burl::UI::App`). When Crystal builds App's methods
  for that subclass, it looks a bare `App` up from the top level, and
  burl-ui-spec fails to compile with `undefined constant App` at the App
  method, not at the spec. Only methods the subclass reaches fail, which is
  why other bare `App.` calls compile. (Measured 2026-12-08, UNDOCLEAR.)
- Hardware and llvmpipe raylib renders are byte-identical on this setup
  **for filled shapes and text** — exact-pixel golden comparison in
  `checks.burl-ui-render` is a real assertion there, not a fuzzy
  approximation. **Not true for thin 1px primitives** (`draw_line`,
  `draw_rectangle_lines`): the drag-to-reparent visual's insertion line and
  outline boxes rasterised ~122 pixels differently between the two,
  caught by `nix flake check` failing after a golden recorded with a real
  `DISPLAY` set (hardware GL, via `nix run .#update-render-golden`) was
  compared hermetically (llvmpipe, no `DISPLAY`). The existing divider
  line already worked around the same class of issue by asserting a
  2px-wide region rather than an exact line position, not by relying on
  pixel-identical goldens.

  **The instruction that used to close this bullet — record such goldens
  with `env -u DISPLAY nix run .#update-render-golden` "so the recording
  renderer matches" — is retired, and stripping `DISPLAY` no longer
  chooses a renderer at all** (#204). `e79b224` ("Pin software GL in all
  three render entry points", 2026-08-16) took the Xvfb out of `if [ -z
  "$DISPLAY" ]`, so `update-render-golden` exports
  `LIBGL_ALWAYS_SOFTWARE=1` and starts its own `-displayfd` Xvfb
  whatever `DISPLAY` says. `softwareGlPreamble` in `ui/flake-module.nix`
  gives that app no way to ask for anything else, on purpose — a golden
  nobody can reproduce is not a reference — and the one remaining door
  to host GL is `BURL_RENDER_HOST_GL=1`, which `verify-render` alone
  offers. So the *measurement* above still stands and the recipe under
  it does not: record with `just goldens`, and the recording renderer
  already matches `checks.burl-ui-render`'s.

  Stripping the environment around an Xvfb is still right for a
  different reason, so do not read this as "the strip was pointless":
  `DISPLAY` **together with** a host GL stack on `LD_LIBRARY_PATH` is
  the combination that fails, neither variable alone does, and that is
  why every justfile recipe strips unconditionally rather than testing
  for one of them.
- **The renderer was never the only axis that primitive was unstable
  on — the *framebuffer* is the other one (#326).** raylib 6.0 draws
  `DrawRectangleLines` as four `RL_LINES` segments on pixel centres
  (`rshapes.c`; its own four-`DrawRectangle` implementation is
  commented out above it, annotated "it has issues"), and OpenGL's
  endpoint rule resolves the shared corner by which way each edge runs
  in *device* space. Mesa gives a window's framebuffer and an
  off-screen FBO opposite y orientations, so #324's compositor — which
  draws the frame into an FBO — moved exactly one corner pixel on
  eleven of the 245 scenarios. Nothing about the frame had changed.
  Those eleven goldens had a **gap at the top-right corner of a panel
  border** and now do not; `App#draw_thin_outline`
  (`ui/src/burl_ui/app_draw.cr`) owns every 1px outline in the UI, so
  the answer no longer depends on where it is drawn. Bare
  `Raylib.draw_rectangle_lines` should not come back — and since #349
  it cannot come back quietly. `checks.burl-gl-primitives` runs
  `ui/gl-primitive-check.sh` over `ui/src` and `raylib-widgets/src` on
  every `nix flake check`, refusing any `Raylib.draw_*` from the line
  and filled-triangle families outside a counted allowlist. The
  allowlist holds exactly one entry — the file browser's parent-mark
  triangle — so a second such primitive anywhere fails, with the rule
  printed. Three tickets (#324, #326, #329) each rediscovered the same
  sentence because nothing read the tree for it; that is now the check's
  job rather than the next reader's.
- **A `RenderTexture2D` presented with `DrawTexturePro` must have
  blending *off* (#326).** `BLEND_ALPHA` is raylib's default and
  `glBlendFunc` applies `GL_ONE_MINUS_SRC_ALPHA` to the alpha channel
  as well as the colour ones, so every anti-aliased glyph edge drawn
  into a render texture ends at alpha < 1 even though the texture was
  cleared opaque. Presenting that with blending on mixes in whatever
  the framebuffer held, which on a double-buffered context is the frame
  from *two* frames ago. Measured before the fix: `footer-writing`
  (frame 2, the first present into that buffer) 5297 pixels past the
  harness's 1% fuzz and up to 24/255 apart; the `theme-editor-*` pair
  (frame 4, one more present, a quarter of the error) 13,449 pixels
  each at one LSB, under the fuzz and invisible. **That is why three
  golden failures with one cause looked like three unrelated bugs.**
- **There is no composite texture since plan 1509 NOTARGET (2026-12-11),
  so the flip residue below is gone from real windows.** Every frame is
  drawn straight into the back buffer, the path `BURL_UI_COMPOSITE=0`
  always took. The goldens were re-recorded on that path: 166 scenarios
  moved by at most 2/255 (this residue), and 62 caught an animation at
  another phase, because a photographed frame is now drawn fresh at its
  own time (`Composite::Reason::Shot`). Plan 1509 has the table and the
  classifier. The two entries below describe the texture path, which no
  longer exists; they are kept because the residue's cause is the
  answer if a flipped render target ever comes back.
- **Compositing on and off are not byte-identical, and the goldens hold
  for both anyway (#326, remeasured in #329).** 241 of the 255
  scenarios match to the byte; the other 14 differ by exactly 1/255,
  and **zero** of those pixels reach the harness's 1% fuzz. So
  `BURL_UI_COMPOSITE=0` remains a green configuration against goldens
  recorded with it on — 255/255 each way, run rather than assumed. Do
  not "fix" this by having the harness force compositing off: **137 of
  the scenarios reuse half their frames**, so that would throw away the
  only automated coverage `Composite`'s reuse path has.
- **That residue is *interpolation*, not rasterisation, and
  `Raylib.draw_line` was never in it (#329).** The entry above used to
  say "19 … on anti-aliased text and on the theme editor's diagonal
  swatch strike-through", and #329 was filed on the second half of that
  sentence: retire the last nine `draw_line` calls and the two paths
  agree. The nine are retired — and rendering all 255 scenarios both
  ways before and after returns **the same 14 scenarios, the same
  pixels, the same bounding boxes**. Where they actually are:
  - `theme-editor-*` (8 scenarios): a 14×51 box at (301,192), which is
    `Raygui.color_picker`'s hue bar. A vertex-colour gradient, and the
    band's middle row is 127 down one path and 128 down the other.
  - `todo-tag-*` (6 scenarios): glyph edges in the tag panel, one LSB
    apart — 68 against 67 inside a letter at (697,386).

  Both are floating-point interpolation evaluated under a flipped
  projection — vertex colours in the first case, texture coordinates in
  the second — and no filled primitive can reach either. The swatch
  strike-through is **not** among them: it is byte-identical down both
  paths, and was before #329 touched it. The lesson is the cheap one:
  the ticket named a plausible cause from a symptom that fit, and the
  three minutes of rendering that would have checked it were spent on
  the fix instead.
- **`nix shell nixpkgs#xdotool -c xdotool ...` and `nix shell
  nixpkgs#xtrace -c xtrace ...` both work with no sudo needed on this
  host.** This superseded an earlier, narrower finding ("no xdotool, no
  python-xlib") that was really only about the plain OS package managers —
  nix itself was never tried before this session. This is what made real
  interactive verification of every input-facing item possible at all,
  and it's what found the ibus/XIM and Escape-quits-the-app bugs below.
- **`packages.burl-ui`'s wrapper forces `LC_ALL=C`.** Whenever the
  desktop's `XMODIFIERS` points at a running `ibus` (a very common Linux
  setup) and the process locale is UTF-8-capable, GLFW opens an XIM
  connection for Unicode composition and every keystroke gets forwarded
  to ibus's XIM server and never comes back — the window has real X input
  focus, the X server genuinely delivers the `KeyPress` event (confirmed
  with `xtrace`), and the app still never sees it. `LC_ALL=C` keeps
  `XSupportsLocale()` false so GLFW never opens XIM at all. The narrower
  `LC_CTYPE=C` does **not** work — Crystal's own runtime resolves the
  process locale before GLFW's own check runs, undoing a category-scoped
  override; only the full `LC_ALL` holds. Same fix is on `devShells.ui`.
- **`Raylib.set_exit_key(Raylib::KeyboardKey::Null)` is required in
  `ui.cr`.** raylib defaults the exit key to Escape, and nothing here had
  ever called `SetExitKey` to change it — every Escape press was arming a
  real window close *underneath* whatever `App#build_actions`'
  `"escape"` entry did. `BURL_UI_SCRIPT`'s `"escape"` step calls the
  action directly and never touches raylib's key callback, so no render
  scenario could have caught this; only a real keypress could, and did.
- **`xdotool key`/`xdotool click` send press+release close enough together
  (~12ms) to land inside a single 60fps frame, and raylib's
  `IsKeyPressed`/edge-triggered polling silently drops the whole gesture
  when that happens** — it reads as "this key/click does nothing" with no
  error. Every worktree agent this session hit this independently before
  finding the fix: `xdotool keydown X; sleep ~0.15; xdotool keyup X` (and
  the mouse equivalent, `mousedown`/sleep/`mouseup`) instead of the atomic
  `key`/`click` forms. Typed *characters* (`GetCharPressed`, used for text
  entry) are queued and unaffected — only discrete key-press/button-press
  detection is at risk, which is why "typing works but shortcuts don't"
  is the specific symptom to recognize.
- **Mouse position drifts between separate `xdotool` invocations on this
  setup** (real cursor movement between commands, possibly a real user or
  another process on the same shared display — see below). Pin position
  with `xdotool mousemove --sync --window <id> x y` immediately before
  *both* `mousedown` and `mouseup`, not just once at the start of a drag.
- **This machine's `DISPLAY=:0` is a real, shared, interactively-used
  desktop, and multiple `burl-ui` windows from concurrent worktree agents
  end up on it at once.** `xdotool search --name burl` is ambiguous the
  moment more than one is running — several agents this session
  accidentally drove *each other's* windows for a few keystrokes before
  noticing (no persisted damage in any reported case, but it cost real
  time to diagnose). Prefer `xdotool search --pid <your own launched
  process's pid>`, or launch a private `Xvfb` (see `ui/flake-module.nix`'s
  `softwareGlPreamble` for the exact `LIBGL_DRIVERS_PATH`/`+iglx` recipe)
  when running any future multi-agent session that does live input testing.
- **A Crystal object reachable only through local variables that stop
  being read partway through a long-running loop can be garbage-collected
  mid-use, not just mid-function.** `cr-cmark-gfm`'s `Cmark::Node`s are
  owned by their document, which frees the whole tree once collectable;
  a markdown-rendering method that used the document for its *last* time
  early on (to get the root, walk from there) made the whole tree
  collectable for the rest of the walk — and running inside `#draw` at
  60fps allocated hard enough to actually trigger that GC within seconds,
  segfaulting on real hardware while simply arrowing onto a markdown note.
  Invisible to the render harness (four frames, then exit); found only by
  driving the real binary and pinned down with a several-thousand-frame
  soak run via `BURL_UI_SCREENSHOT_FRAMES`. Fix: read the object again
  *after* the walk to keep it (and everything under it) live across the
  whole method, the standard keepalive shape for exactly this class of
  GC/FFI interaction.
- **`Raylib.measure_text_ex`/`draw_text_ex` round to whole pixels, so
  measuring a string in pieces and summing is not the same width as
  measuring it once, whole.** A word-wrap pass that emits one span per
  word for layout purposes has to *coalesce* adjacent same-styled spans
  back into one string before the final measure/draw, or plain prose
  renders up to a pixel off from the exact same text drawn by a single
  `draw_text` call — eleven committed goldens disagreed the first time
  this was tried without coalescing. Same family as the original cursor-
  misalignment bug: a string's width is not the sum of its pieces' widths
  once rounding is involved.
- **SQLite's `:memory:` database is per-*connection*, not per-process** —
  two connections opened against `:memory:` are two unrelated, empty
  databases. A pooled `DB.open("sqlite3::memory:...")` will silently open
  a second connection the moment two operations overlap, unless the pool
  is pinned to exactly one (`initial_pool_size=1&max_pool_size=1
  &max_idle_pool_size=1`) — `Burl::Database.in_memory` does this and a
  spec (`backend/spec/database_spec.cr`) exercises 100 overlapping
  checkouts to prove it holds under real pressure, not just once.
- **`VACUUM INTO :path` writes a fresh copy of a live SQLite database from
  a read transaction on the current connection**, sees committed WAL
  content with no checkpoint required first, and touches nothing about
  the connection, its pool, or `@path` — the right primitive for "save a
  copy elsewhere while staying open on the original," confirmed by
  copying without checkpointing and reading the copy's rows back
  (`Database#save_copy_to`). Its own output size is exactly
  `page_count * page_size` with no trailing slack, so a lean tail appends
  straight onto it the same way `#save`'s does.
- **The `sqlite3` shell's own `.dump` is not cleanly replayable into a
  plain connection** for a schema using FTS5 — confirmed by running it,
  not assumed. It requires `SQLITE_DBCONFIG_DEFENSIVE` disabled, writes
  `notes_fts` back by inserting into `sqlite_schema` under
  `PRAGMA writable_schema=ON`, and dumps FTS5's private shadow tables
  (`_data`/`_idx`/`_docsize`/`_config`) as raw blobs. A real export
  (`backend/src/burl/sql_export.cr`) instead emits the ordinary
  `CREATE VIRTUAL TABLE` and one documented `INSERT INTO
  notes_fts(notes_fts) VALUES('rebuild')` after the data, skipping shadow
  tables entirely — FTS5's own supported reindex path for an
  external-content index whose content table was just repopulated.
- **raylib-cr's `Raylib.get_clipboard_text` is declared as `Char*`, and
  Crystal's `Char` is a 4-byte codepoint, not C's byte.** Reading the
  returned UTF-8 C string needs `ptr.as(UInt8*)` before `String.new`;
  passing it straight would walk four bytes per character. The
  neighbouring `set_clipboard_text` binding gets this right
  (`LibC::Char*`, which is byte-sized, and Crystal converts a `String`
  to it automatically). Check the declared type before trusting any
  other `Char*`-returning binding in that shard — `get_monitor_name` has
  the same shape.
- **raylib-cr's `Raygui.disable` calls `GuiEnable`.** The pinned
  binding (efaf862, `src/raylib-cr/raygui.cr:412-413`) declares
  `fun disable = GuiEnable`, so a control drawn under it keeps its live
  colours and keeps reading the mouse. The todo panel's PRIORITY
  dropdown looked live on a line-less section for this reason (measured
  2026-10-16: base 201, border 131, ink 104 either way). Use
  `Raygui.set_state(Raygui::State::Disabled.value)` and set the
  control's `*_COLOR_DISABLED` styles, because raygui's default
  disabled colours are a blue-grey burl uses nowhere else.
  `checks.burl-raygui-state` refuses `Raygui.disable` and
  `Raygui.enable`. Read a binding's `fun` line before trusting a name.
- **Cross-process clipboard testing works with a private Xvfb and
  `xclip`, and needs no shared display**: `Xvfb :99 -screen 0
  1280x1024x24 +extension GLX +iglx` with `LIBGL_DRIVERS_PATH` pointed
  at nixpkgs mesa's `lib/dri` (same recipe as `softwareGlPreamble`),
  then `printf ... | xclip -selection clipboard` before launching, and
  `xclip -o -selection clipboard` after. `xclip` stays running as the
  selection owner, so it is a genuinely separate process — an in-process
  buffer cannot pass the test. Under Xvfb there is no window manager, so
  use `xdotool windowfocus --sync <wid>` (XSetInputFocus) rather than
  `windowactivate`, which needs a WM to honour it. This is strictly
  better than driving `:0` for anything clipboard-related: it neither
  fights the user's desktop nor overwrites their real clipboard.
- **`Fonts.load` bakes `Fonts::CODEPOINTS`** — ASCII printable plus the
  punctuation ranges (dashes, curly quotes, bullets, arrows) — passed to
  `LoadFontEx` explicitly. Before 2026-08-30 it was a null codepoint list,
  i.e. raylib's default 95 ASCII glyphs, and any Unicode symbol (a real
  bullet •, a real checkbox ☐/☑) drew the atlas's tofu glyph. Emoji is
  still absent from the list on purpose: DejaVu covers almost none of it,
  and the MCP server's instructions ask assistants for plain ASCII
  instead. Labels drawn by burl itself remain ASCII by style, not by
  necessity.

- **Almost every attachment is tier 1, and tier 1 has no content hash**
  (2026-09-05, #333). The schema has three attachment shapes and it is
  easy to reason confidently about the wrong one. `sqlar` (tier 1) is a
  single row holding `filename`, `mime_type`, `sz` **and** `data`
  together, with no hash in it; `files` + `file_chunks` + `note_files`
  (tier 2) is the content-addressed, deduped one. `Attachments#add`
  sends everything at or under 64 MiB to tier 1, and `Settings`' link
  threshold is *capped* at 64, so anything larger is linked rather than
  embedded -- `App#attach_file!` says it outright: "this flow can only
  ever produce tier 1 or a shortcut". **The desktop app cannot produce a
  tier-2 attachment at all.**

  Measured on the author's live `burl.burl`: **2 rows in `sqlar`
  totalling 75,690 bytes, 0 rows in `files`, 0 in `file_chunks`.** #333
  was filed describing a stripped export as "copy every table except
  `file_chunks`", which is right for tier 2 and would have stripped
  *nothing* from that file while reporting success. One query would have
  said so, and the ticket's own confidence is what nearly kept it from
  being run.

  The same asymmetry is the whole of what remains in
  [#60](https://todo.sr.ht/~ninjapanzer/burl/60), read against the
  schema as it stands. `files.content_hash` settles attachment identity
  for tier 2 and #60 says so in its own words; `sqlar` has none and #60
  says that too -- "content hash is the obvious answer for `files` ...
  but `sqlar` needs its own". The comment does not predate the schema,
  and there is no half of it already closed. What #333 leaves it is
  `Burl::Strip`'s promotion, which mints a tier-1 identity by hashing
  the *original* bytes -- the same SHA-256 `#add_chunked` computes, so a
  tier-1 and a tier-2 copy of one file agree on their name.

  **The same asymmetry is what re-hydration's host side costs**
  (2026-09-05, #337, ADR-0038). A client asks `GET /file/<sha256>`, and
  the host answers for tier 2 with one `UNIQUE` index lookup and for
  tier 1 only by inflating and hashing every `sqlar` row -- because
  there is no hash there to look one up by. Since tier 1 is where
  everything actually is, that is the ordinary path and not the edge
  case. It costs a pass over the archive per *miss*, so
  `Burl::Serve::Blobs` keeps the index in the process for the life of
  the serve session and rescans by `sqlar.name` on a miss. **Storing the
  hash is not available**: a column is a migration in every `.burl`
  anybody has, and writing one lazily would make an authenticated read a
  durable write on somebody else's database, which ADR-0034 §3 forbids
  and is the strongest thing burl's network surface says about itself.
  **Superseded 2026-12-05 (PULLATTACH, note 2202):** v20 (ADR-0042)
  added `sqlar.content_hash` after all, and the in-process index was
  wrong about a replaced attachment: same name, new bytes, never
  re-hashed, so the new hash missed until the host restarted. Both
  tiers are now one index lookup and nothing is kept (ADR-0038's
  amendment).

- **A re-hydrated attachment is verified against the handle the file
  already holds, and the check lives in the write** (2026-09-05, #337).
  `Attachments#fill!` refuses on length and then on SHA-256 **before**
  `BEGIN IMMEDIATE`, so a wrong answer never opens a transaction and the
  row stays exactly as absent as it was. `Serve::Client.blob?`
  deliberately verifies nothing, so that nobody can mistake it for
  sufficient.

  **Host authentication cannot cover this, and it is easy to think it
  does.** ADR-0034 §10's pinned fingerprint answers *which machine*; it
  says nothing about *which bytes*, and §10 is explicit that it does not
  survive a live relay. `rehydrate_spec.cr` builds exactly that
  adversary -- a real `HostKey`, an honest `/host`, a proof that
  verifies, and a `/file` answering with somebody else's 20,000 bytes --
  and it is refused with `file_chunks` still empty.

  An honest burl host **cannot** trip the digest arm, which is worth
  knowing before trying to reproduce it by hand: a content-addressed
  lookup answers with bytes it hashed itself, so corrupting a blob on
  the host makes it 404 rather than answer wrongly. The arm reachable
  from a real binary is the length one -- tamper `files.size_raw` in the
  light copy and `rehydrate` refuses with one line on stderr, exit 1,
  zero `file_chunks`. Measured that way, 2026-09-05.

- **The matrix draws no scrollbar beside a cell, and that is a decision
  rather than an omission** (2026-09-04, #332). Each of the four
  quadrants scrolls independently now, and the only thing on screen
  saying a cell has more in it is the count beside its name -- `DO 7`
  with four tasks showing. `#matrix_header_text` was written for exactly
  that and says so, and #332's ticket names the counts as the answer.
  `RaylibWidgets::Scrollbar` has `#thumb` and
  `#offset_for_thumb_position` ready, so drawing four thumbs is a small
  change and a real question -- four more rectangles inside a 98px
  column, plus a thumb drag with a hit test of its own. Deliberately out
  of scope, and **not a ticket** on CLAUDE.md's rule: an open one would
  claim it was owed.

- **`#run_script`'s prelude is a copy of `#update`'s, and a gesture step
  that needs state the prelude does not build silently does nothing**
  (2026-09-05, #327). `run_script` replays steps *before the first
  frame*, so it re-does by hand what a real frame would have done first:
  `recompute_layout!`, `sync_body_to_selection!`, the three CONTEXT
  refreshes, the link picker, the rich spans — and, since #327, the
  CONTEXT scrollbar's `#update`. That last one is the lesson rather than
  the line: before it, `#handle_context_wheel` was asking a `Scrollbar`
  whose `total` was still 0, correctly concluded the column could not
  scroll, and refused every `context-wheel:` step. **Two scenarios whose
  wheel steps differed by seven notches recorded byte-identical
  goldens**, and both of them passed. The failure has no error, no log
  line and no visible symptom except two files that happen to match — so
  when a new gesture step "does nothing", suspect this list before
  suspecting the handler.

- **The CONTEXT column's right 6 pixels are empty by construction, and
  that is now load-bearing** (2026-09-05, #327). Every element in that
  column bounds itself at `@window_w - CONTEXT_PAD`: `#draw_context_row`'s
  truncation, `#todo_label_w`, `#todo_control_bounds`, the three floating
  TODO panels, and the REFLOW / EXTENSION / filter / matrix buttons,
  which are placed from the left at fixed widths. #327's scrollbar is 4px
  of thumb plus 1px of margin inside that pad, so **no row narrows and no
  control moves when it appears** — which is why wiring a scrollbar into
  this column moved **zero** of the 265 committed goldens. A wider track,
  or one with a gutter of its own, would have re-truncated every row in
  the column the moment a note grew a scrollbar. Checked against the
  recorded pixels, not only the source: text ends at x=494 and the track
  starts at x=495.

- **A wheel repaints under default compositing, measured rather than
  reasoned** (2026-09-04, #332). `Composite#mouse_active?` already
  returns true for a non-zero `get_mouse_wheel_move_v`, so the gate #326
  turned on by default does not eat a scroll. That was checked with a
  real wheel rather than read off the source, because a scroll that does
  not repaint is precisely the failure this default makes possible. On a
  private Xvfb, with the pointer *parked* before the capture so the pair
  differs by the wheel and not by pointer motion: two notches over DO
  moved 7803 and then 7669 pixels, while a notch over the gutter, over a
  header, and over a cell with nothing to scroll each moved 0.

  The trap that cost that run its first attempt: **`xdotool mousemove`
  takes root coordinates and a scenario's coordinates are window ones.**
  With no window manager, raylib's 800x450 window is centred on the
  1280x1024 root -- at +240+287 here -- so every documented scenario
  coordinate lands in the black margin, and the run reports "0 pixels
  differ" five times in a row, which reads exactly like the feature not
  working. Ask `xdotool getwindowgeometry --shell` and add the origin.

## Gotchas that survive

- **`checks.claude-mod` runs the claude from the `claude-code-nix` flake
  input, which is pinned to the rev `/etc/nixos` installs** (2026-10-29:
  `1ce054c0`, Claude Code 2.1.312). Bump the two together. A red
  `claude-mod` check right after a bump is the mod API moving, not a
  burl regression: the API is early access and changes between Claude
  Code releases.
- **`fuser` is not installed on this machine** (re-checked 2026-10-15:
  `command -v fuser` finds nothing). A probe that uses it prints
  `command not found`, which reads exactly like a negative result. Match
  the file's inode in `/proc/locks` instead.
- **`grep` is a shell function in a Claude Code shell** (re-checked
  2026-10-15: `type grep` says "grep is a function"). It routes to a
  different regex engine. Simple patterns agree with the real grep;
  bracket, anchor and alternation patterns can disagree, and they fail
  toward no match. Use `command grep` in anything whose result you will
  report. Scripts run as `bash foo.sh` get the real grep.
- **`TMPDIR=` on the command line does nothing for a `nix build`.** The
  daemon socket is present, so builds run in the daemon's environment.
  Moving build temp to tmpfs means configuring the daemon.
- **Two bare `crystal spec` runs at once share one binary path**
  (`~/.cache/crystal/crystal-run-spec.tmp`). The loser prints "you've
  found a bug in the Crystal compiler" and runs zero examples. Give every
  bare `crystal spec` its own `CRYSTAL_CACHE_DIR`. (Measured 2026-09-26.)
- **`burl_note_append` puts one blank line between the old text and the
  new**, so a file mirrored into a note in chunks gains a line at every
  seam unless each chunk is cut at a blank line. Compare `line_count`
  with `wc -l` to check.
- **A hyphen in an unquoted PlantUML participant name changes the
  diagram's *type*** (#339). Every sequence arrow contains at least one
  `-`, so `Foo-Bar -> Baz` is indistinguishable from `Foo` linked to
  `Bar`, and the reference implementation does not report a bad line --
  it reclassifies the whole block into a Graphviz family and dies with a
  Java stack trace about `dot`. `participant Foo-Bar` is a plain syntax
  error; declaring it *quoted* still does not make the bare form
  addressable. An earlier attempt at #339 recorded this as "the
  hyphenated-name case produced nothing", which is what it looks like
  from outside. `plantuml/CONFORMANCE.md` has the three transcripts.
- **Driving the PlantUML oracle needs `-tutxt`, not `-tsvg`.** The SVG
  and `--check-syntax` paths initialise AWT and die with `Fontconfig
  head is null` on a machine with no `/etc/fonts` — which looks exactly
  like a parse failure and is not one. The ASCII backend also cannot
  *draw* notes, dividers, delays or `ref` frames and throws
  `UnsupportedOperationException` from `AsciiBlock` for them; reading
  that as a syntax verdict marks five correct constructs invalid. A real
  parse failure is exit 200 with a `Syntax Error?` banner.
- **`BURL_UI_SCRIPT` replays before the first frame is drawn** (#338), so
  anything a scripted action reads out of *last frame's* drawing is empty
  when it runs, and reads back nil in silence. Two bugs in one feature
  came from this and neither said anything: an action that set a hover
  flag had it cleared by the per-frame hit test that runs after the
  script, and an action indexed by "the Nth thing drawn" resolved every
  index to nil because nothing had been drawn. Both photographed the
  state the scenario was trying to leave, and both were found by *running*
  the scenario rather than by reading it. A scripted action must read the
  model, and a scripted display state needs a pin the per-frame update
  respects.
- **A "collision" in a spec may not collide.** `Blocks#merge_buffer` tries
  `Diff3.merge` first and only queues a conflict when that fails, so two
  edits touching *different parts* of one line compose and queue nothing
  — which is correct, and which reads as the conflict queue being broken
  when a spec was counting on a row. `("mine two", "theirs two")` against
  a base of `"mine one"` is one such pair: one side changed the first
  word and the other the second. Three specs in
  `backend/spec/write_conflicts_spec.cr` were written that way and all
  three failed as "expected 2, got 1" or "no unresolved write conflict".
  The shape that always collides is a common prefix with each side adding
  something different after it.
- **Adding a table to `schema.sql` re-records every render golden.** The
  footer prints the open file's size in every frame, so two pages of
  empty B-tree move all 270 images and a dozen `footer_file` rules with
  them. This has now happened three times (#116, ADR-0023, #338) and
  `ui/spec/render/expect/collapsed.rules` keeps the running record, each
  entry with the page count *measured* on a fresh `sqlite3` database
  built from schema.sql rather than inferred from the footer it is about
  to assert.
- **A column can do the same, because one page of the stored schema is
  nearly full.** burl strips the comments from `schema.sql` before it
  stores it, and keeps everything else, the spaces that align the columns
  included. The page that holds `guidance_acceptance`, `recipe_acceptance`,
  `guidance_blocks` and `write_conflicts` had 13 bytes free at format 45,
  so the two `signature` columns of format 46 made a new file one page
  larger. The page was won back by taking the alignment out of those four
  tables, and it has 18 bytes free now. Any addition near them grows the
  file again. Measure before a render, on a scratch file:
  `sed -E 's/[ \t]*--.*$//' backend/db/schema.sql | sqlite3 x.db`, then
  `PRAGMA page_count` and `SELECT pageno, unused FROM dbstat WHERE
  name='sqlite_schema'`, against the same for master. `database_spec.cr`
  holds the difference to the commented schema, and fails first.
- **Nix flakes only see git-tracked files.** `git add` before any
  `nix build`/`nix flake check` — including *after* `nix run
  .#update-render-golden`, which writes new goldens straight into the
  working tree.
- **The recorder refuses a golden its `.rules` already reject, and it
  exits 1 while doing so** (#204). `.rules` still go first — that half
  was always right — but the reason is not that the refusal is silent.
  `harness.sh` increments `failed` on that branch and returns nonzero,
  and has since the file was written. This document used to say the
  refusal happened "while still exiting 0", which sent sessions looking
  for a missing exit code that was never missing. What actually exits 0
  is `nix run .#update-render-golden | tail`, reporting `tail`'s status
  — the same symptom from the other trap in the same list, which is why
  the two shared one sighting for weeks and fixing either alone would
  have changed nothing observable. Read nix's status off a file, never
  off a pipe; `just goldens` pipes nothing and reprints the refusals
  under everything else.
- **A golden re-recorded in a worktree and never staged fails as "rules
  green, pixels red", and that pairing is the signature** (2026-09-06,
  #343). `3bc1cb3` changed three drawing files -- `app_attachments.cr`,
  `app_context_pane.cr`, `footer.cr` -- rewrote
  `ui/spec/render/expect/stripped-image-absent.rules` to assert the new
  label, and said so in its own message: "It is the only rule and the
  only golden that moved: 273/273, one golden rewritten, 0 skipped."
  `git show --stat 3bc1cb3` lists **five files and no PNG**; the
  golden's previous write was `09ebc7b` (#335). So master failed `just
  check` at `stripped-image-absent: 131 pixel(s) differ from golden
  (allowed 0)` **with that scenario's 44 rules passing** -- the rules
  assert the *text*, which had moved, and only the pixels disagreed.
  Re-recorded in `4bad61d`.

  Two things make it worth carrying rather than one bad commit. The
  worktree that produced #343 still held the re-recorded PNG as an
  unstaged modification, and it was byte-identical -- sha256
  `d65e8b02...` -- to the recording a different session made two days
  later. That worktree has since been removed, so it is history rather
  than something to go and look at, but it says the render is
  **deterministic across sessions on this host**, and therefore that
  re-recording is never the risky half of the recovery. And it survived
  a merge: #337 and #342/#343 were each green alone, both based on
  `aa7bca2`, and neither branch's own check could see it because each
  had the PNG sitting in its own working tree. Only a check on master
  after the merge could, which is the concrete case for running one.

  The pairing is the diagnostic, because the two halves have different
  owners. Rules red is a claim about the label and needs somebody to
  decide whether the label is right. Rules green with pixels red is
  nobody's decision: the source of truth for the text moved and the
  source of truth for the frame did not, and the whole fix is `just
  goldens` followed by `git add`.
- **Nix's closing `error: build of A, B, C failed` lists derivations it
  *cancelled* beside the one that failed** (2026-09-06). One `just
  check` run on master closed by naming `burl-ui-render`,
  `burl-backend-spec` and `burl-coverage`. Only the render check had
  failed: the log held exactly one `error: Cannot build`, and the other
  two were still inside `buildPhase` when nix aborted the run and killed
  them. Reproduced from scratch to be sure it is nix rather than this
  flake -- three trivial derivations, one exiting 1 after three seconds
  and two sleeping ninety, built together on nix 2.31.5. The run returns
  in three seconds, prints one `error: Cannot build` for the one that
  failed, and closes with all three names. Nothing in that line
  distinguishes a cancellation from a failure.

  **Count the `Cannot build` lines in the log, not the names on the last
  line** -- and anchor the count, `grep -c '^error: Cannot build'`,
  because a build log that itself contains the phrase inflates it: the
  probe above scored 2 on an unanchored grep for one real failure.

  The consequence to write down is not the miscount. A cancelled
  derivation produced nothing and is not cached, so a re-run genuinely
  re-runs it, and the second run usually shows the same single failure
  with the other two green -- which reads as two of three problems
  having fixed themselves. Two sessions read one such run and reached
  different conclusions from it.
- **`git tag -a` strips every line beginning with `#`; `git commit -F`
  and `-m` do not** (2026-09-06, #348). `tag -a` defaults to
  `--cleanup=strip`. `-F` and `-m` on *commit* select
  `--cleanup=whitespace`, which strips nothing, and only an
  interactively edited message defaults to `strip`. Measured on git
  2.55.0 with one message down all three paths, a `#348 ...` paragraph
  opening and a whole-line `# comment` in it: `git tag -a -F` loses
  both, `git tag -a -F --cleanup=verbatim` keeps both, `git commit -F`
  and `git commit -m` keep both. It is line-by-line, so a multi-line
  paragraph loses only its opener and the rest survives as prose --
  which is why nothing ever looked broken.

  This project's release notes open paragraphs with a ticket number, so
  git has been eating them since v1.26.0. `git tag -l
  --format='%(contents)' v1.26.0` shows one paragraph that now reads, in
  full, "eight reads; the two writes were left."

  **The damage is larger than #348 counted.** The justfile's `release`
  comment records 22 openings across six tags -- v1.26.0 (8), v1.27.0
  (9), v1.29.0 (2), v1.31.0 (1), v1.32.0 (1), v1.34.0 (1). Re-counting
  every tag reproduces exactly those six numbers and finds **four more
  in v1.36.0**, cut at 19:50 on 2026-09-05, six hours before the fix
  landed: 26 across seven. Even that is a lower bound, because an
  opening whose loss left a capital letter behind is indistinguishable
  from an intact paragraph. v1.37.0 is clean, and so is everything from
  v1.24.0 and v1.25.0, whose notes opened paragraphs with `ui:` and
  `mcp:` rather than a number.

  `just release` writes tags with `--cleanup=verbatim` now. The damaged
  tags were deliberately left alone: repairing one is a forced tag push
  over published history and stays the owner's call.

  **The read-back check that flag needed was written byte-exact first,
  and was wrong.** `git tag -l --format='%(contents)'` appends a newline
  on top of the one the tag object already ends with -- 106 bytes in,
  107 bytes out, measured against the tag object itself -- so an exact
  compare fails on every tag ever written and reports it as "git changed
  the message". An alarm that always fires is an alarm nobody reads, and
  this one would have fired in exactly the voice of the bug it was added
  to catch. It compares with trailing blank lines stripped from both
  sides now, and nothing else relaxed.
- **A consistency check between two hand-written copies of one claim
  cannot catch a claim that was wrong in both** (2026-09-06, #351).
  `checks.burl-adr-status` (`docs/adr/status-check.sh`) asserts that
  each ADR's own `## Status` section agrees with the Status column in
  `docs/adr/README.md`. ADR-0020's read "**Proposed -- 2026-08-16.**
  Nothing here is built" and the table's row read "**Proposed** --
  nothing built (#98-#102)", while #99 -- Ctrl+A and
  double-click-to-select-a-word -- had shipped on 2026-08-19 and was in
  the body editor the whole time. The check was green for two and a half
  weeks and was right to be: the two statements agreed. Corrected in
  `e75fa98`.

  **This is the second sighting and the script's own header records the
  first**: 0023 and 0024 both opened "Nothing is built" on 2026-09-03
  with eleven units of the first already in the tree. A check of this
  shape catches *drift* -- one copy edited, the other not -- and is
  structurally blind to a shared error, which is the failure two copies
  are most likely to have when both were written in one sitting by one
  person.

  Catching it needs a comparison against something that is not a third
  sentence: the code (does the thing the Status denies exist?) or the
  tracker (is the ticket it names closed?). Neither is available to a
  status column here, because what a Status claims is a judgement about
  whether a decision held rather than something readable off a tree --
  which is why the honest form is the one already in place. The check
  says *consistent*, never *true*, and its header says so at length
  rather than leaving a reader to infer the guarantee from a green run.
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
- **A closure made inside a block can read the wrong variable when two
  captured locals share a name, so give closured locals distinct names.**
  Two shapes produce it: a name first assigned inside the block and
  assigned again later in the method, and a block parameter named like an
  enclosing local. A proc, captured block or `spawn` made inside that block
  then reads and writes the method's variable, or in the parameter shape
  the enclosing local, instead of the block's own. Measured outcomes: a
  silent wrong value (garbage, 0, or that other variable's real value),
  lost writes, a segfault with `String` locals, and a compiler `BUG:` abort
  when the two types differ. Every release tried has it, up to 1.22.2;
  1.21.0 and 1.21.1 were both measured. It bit `ui/spec/render/rules.cr`
  once. A compiler build patched to print each wrong binding found no site
  in burl's tree at `893bea61`. The cause is a name overwrite in the
  compiler's `setup_closure_vars`. A patch for it passes Crystal's closure,
  block and proc specs. The bug is reported upstream as
  crystal-lang/crystal#17779, and Paul's fix is crystal-lang/crystal#17780;
  both were open on 2026-10-31. Note 601, *Crystal closure misread*, has the
  patch and the measurements.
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
  in `git log -p docs/handoff/2026-08-30-font-charset-fix.md` for the
  sessions before the SQLite pivot.
  Only relevant if `pglite-embed/` research resumes.

## Platform reach, measured rather than assumed

Prompted by #94 (a platform seam). Both cross-compile targets **work**,
re-measured 2026-09-01 on Crystal 1.19.1 — `crystal build
--cross-compile --target aarch64-linux-android` succeeds and emits an
Android-specific link line (`/system/lib64/libdl.so`), as does
`aarch64-apple-darwin`. So the compiler is not the obstacle for either,
which is the opposite of what was assumed before checking. It first read
this way on 1.18.2, and that number went stale where it stood: **nothing
here pins a Crystal version.** Every derivation asks for `pkgs.crystal`,
so the compiler is whatever `nixos-unstable` had when `flake.lock` was
last updated — re-measure rather than trusting a version written down.

What actually stands in the way:

- **macOS** — **nothing in the code now; what is left is a Mac run of
  two open paths** (corrected 2026-10-16; on 2026-09-07 this bullet
  still said two things, three weeks after the first was fixed). It used
  to read "`xdg-open` is hardcoded with no fallback
  (`app_attachments.cr:568`)". That was written in `5de416d` on
  2026-08-16; `ui/src/burl_ui/platform.cr` was created in `811f994` on
  **2026-08-22**, six days later, and nothing came back for the prose.

  The launcher is seamed and already darwin-aware:
  `platform.cr:56` is `{% if flag?(:darwin) %} "open" {% else %}
  "xdg-open" {% end %}`, and the only `Process.new` for either is
  `platform.cr:120`. Every other `xdg-open` in `ui/src` is a comment —
  checked, not assumed — so the seam holds rather than leaking. The old
  line number is now a comment about #160's EXTENSION buttons.

  **The config dir is now platform-aware too** (re-checked 2026-10-16):
  `backend/src/burl/paths.cr` picks `~/Library/Application Support`,
  `~/Library/Caches` and `~/Library/Logs` on darwin at compile time,
  and the `XDG_*` variables still win when set. The clipboard goes
  through GLFW, and the desktop-entry work is `isLinux`-gated so a
  darwin build skips it. Render verification does not work on macOS
  (goldens are pinned to llvmpipe since #74), and that is accepted.

  **What has been run on a Mac**, by Paul: the app bundle
  (`nix run .#install-macos-app`) builds and opens, and clicking a
  `burl://` link opens it (2026-10-06). Double-clicking a `.burl` in
  Finder and dropping one on the Dock (`application:openFiles:` in
  `ui/src/burl_ui/mac_open.cr`) have not been tried, and the darwin
  config paths have not been observed on a Mac either, only read from
  the source. So #94's seam is built for both halves; what is left is a
  Mac run of the Finder and Dock paths.

  **Why this is worth the paragraph rather than a silent fix**: an agent
  was told to reuse the hardcoded call *because this document said there
  was one*, and nearly wrote a second `xdg-open` into another file —
  which is precisely what `platform.cr:10`'s own comment exists to
  prevent. Prose about code is a cache with no invalidation. Grep the
  tree before quoting a standing fact, including this one.
- **Android** — not a seam problem. raylib there is NativeActivity with
  Java glue and APK packaging, and burl's UI is keyboard-and-mouse
  shaped: a tree pane, F10 menus, right-click menus, a multi-cursor
  editor. A different application, not a port.

**Sharing the data needs none of this.** A `.burl` is a SQLite database
(ADR-0011), plus HTML/Markdown/SQL export — which is what
one-database-one-file was for.

`meta.platforms = lib.platforms.linux` stays until somebody has actually
run it somewhere else. #94's stated policy: burl claims a platform when
it has been run there, not when it compiles for it.
