# 0018. Remove Nuklear: two toolkits, not three

## Status

Accepted — 2026-08-15.

Follows the house format of the ADRs either side of it rather than the
MADR frontmatter form the global template offers, so the set stays
readable as one document.

## Context

`ui/` has three UI toolkits. Two were decided:
[0003](0003-ui-crystal-raylib.md) chose raylib-cr, and raygui came with it
as the stock-control layer. The third, Nuklear, arrived on 2026-08-10 for
two modal overlays — the tree's right-click context menu
(`ui/src/burl_ui/app_context_menu.cr`) and the file browser panel
(`ui/src/burl_ui/app_file_menu.cr`) — and **no ADR was written at the
time.** This one is partly that debt, settled in the same breath as
reversing it.

HANDOFF records the boundary that justified keeping it:

> a full `raylib-widgets` → Nuklear migration remains explicitly out of
> scope. `TreeView`/`TextEditor`/`Splitter`/`Scrollbar`/`PopupMenu` all
> stay as they are; Nuklear backs the context menu and the file browser
> only. Every Nuklear surface is still a modal overlay and every
> `raylib-widgets` one is still the persistent tree/body/chrome, so the
> boundary remains natural — revisit only if that stops being true.

That boundary held architecturally and never held **visually**, which is
the revisit.

### What prompted it

The right-click menu looks wrong next to the rest of the app, and it is
not a bug. Three separate causes, all structural:

- `app_context_menu.cr:426` calls `init_nuklear(MENU_FONT_SIZE)`, which
  measures and rasterises through raylib's built-in ~10px bitmap font.
  Everything else draws in the DejaVu TTF `Fonts.load` bakes. The file
  browser — the *other* Nuklear surface — already worked around this with
  `init_nuklear_ex(@font, size)` (`app_file_menu.cr:639`), whose comment
  says the bitmap font "sits very visibly next to the app's real TTF."
- Nuklear's default chrome is dark grey against burl's `RAYWHITE`, and
  **no `nk_style_*` function is bound at all** — matching the palette
  means new FFI plus a theme maintained in parallel with burl's own.
- Even fully themed it stays a second renderer with its own text
  pipeline. The mismatch is the dependency, not a setting.

Swapping to `init_nuklear_ex` is a two-line fix that addresses the first
cause only. It was considered and is not enough.

### The evidence that settled the direction

Nuklear was not displacing hand-drawn UI. It was adding a second look to
it. Four panels have been built since it landed, and **not one reached for
it** (dates from `git log --diff-filter=A`):

| panel | added | built on |
|-----|-----|-----|
| `nuklear.cr` | 2026-08-10 | — |
| `app_find.cr` | 2026-08-11 | `Scrollbar` + `each_visible_list_row` |
| `app_attachments.cr` | 2026-08-11 | hand-drawn |
| `app_context_pane.cr` | 2026-08-11 | hand-drawn |
| `app_link_picker.cr` | 2026-08-15 | `Scrollbar`, hand-drawn |

A dependency that two surfaces use and every subsequent surface declines
is not carrying its own weight.

### What it costs to keep

- **A 238-line hand-written FFI binding** (`ui/src/burl_ui/nuklear.cr`)
  with a live ABI hazard: `raylib-nuklear.h` defines
  `NK_INCLUDE_STANDARD_BOOL` before including `nuklear.h`, making
  `nk_bool` a 1-byte C `bool` rather than a 4-byte `int`. Every `Bool`
  return in that file is correct only because of that macro.
- **A from-scratch nix derivation and two pinned GitHub fetches.**
  nixpkgs has no `nuklear` attribute (confirmed, not assumed), so
  `ui/flake-module.nix` fetches `nuklear` and `raylib-nuklear` and
  compiles `libraylibnuklear.a` itself. raygui, by contrast, is
  `pkgs.raygui`.
- **A second input path**, hand-sequenced against burl's polling.
  `UpdateNuklear` drains raylib's typed-character queue via
  `GetCharPressed`; called unconditionally it silently eats every
  keystroke the body editor is waiting for. Caught by reading the header,
  not by a failing test.
- **Frame-lifecycle bookkeeping in two files.** `nk_begin` asserts
  (`NK_ASSERT(win->seq != ctx->seq)`) if a window is built twice without
  an intervening `nk_clear`, so both overlays carry a "was a frame built
  this pass, still owed a draw" boolean. HANDOFF records this crashing for
  real once.

## Decision

**Remove Nuklear. Consolidate on two toolkits: raygui for stock form
controls, `raylib-widgets` for anything with burl-specific behaviour.**

In three landable steps, each a bail-out point:

1. [#70](https://todo.sr.ht/~ninjapanzer/burl/70) — the context menu onto
   `PopupMenu`, which needs `PopupMenu` to grow non-clickable rows for the
   `Format:` header (the gap already written up at
   `app_file_menu.cr:171-177`).
2. [#71](https://todo.sr.ht/~ninjapanzer/burl/71) — the file browser onto
   raygui (`GuiListView`/`GuiScrollPanel`/`GuiButton`) or the
   `Scrollbar` + `each_visible_list_row` shape `app_find.cr` already uses.
3. [#72](https://todo.sr.ht/~ninjapanzer/burl/72) — delete `nuklear.cr`,
   the `nuklear-lib` derivation, both pins, and the `App` teardown.

[#12](https://todo.sr.ht/~ninjapanzer/burl/12) asked for the same
three-toolkits-is-two-too-many consolidation pointed the other way
(raygui → Nuklear) and is closed won't-fix. Either direction ends at two;
this one ends at two toolkits that are both already in the build.

### The bar a future C toolkit has to clear

Stated so the next candidate is judged rather than adopted:

- **Packaged in nixpkgs, or renders through burl's own renderer.** A
  command-list library that emits draw commands burl executes (microui,
  clay) cannot mismatch the app's font or palette by construction. A
  library that owns its own drawing can, and will.
- **Drivable by `BURL_UI_SCRIPT`.** Any widget that detects its own input
  is a second input path scripted scenarios are structurally blind to —
  the reason `nk_contextual_begin` was rejected for the context menu in
  the first place (`app_context_menu.cr:22-33`), and the reason the
  packaged `nativefiledialog-extended` is rejected for the file browser
  despite being exactly the right shape otherwise.
- **Leaves the state machine headless.** `raylib-widgets` specs in
  milliseconds outside nix with no GPU and no display because its widgets
  are pure state over plain values. A toolkit that owns the frame takes
  that away.

Surveyed and rejected against that bar, all verified against the pinned
nixpkgs: **microui**, **clay** and **cimgui** have no nixpkgs attribute,
so each is the same from-scratch derivation plus hand-written binding
Nuklear already is; **imgui** is packaged (`imgui-1.91.4`) but is C++,
which Crystal cannot bind without cimgui, which is not packaged;
**nativefiledialog-extended** is packaged (`1.2.1`) and fails the
scriptability bar above, besides dragging GTK/portal in and blocking the
loop.

**Amended 2026-08-23 — this survey line was too coarse about Clay.**
[0028](0028-clay-lays-out-every-surface-and-the-goldens-are-re-recorded.md)
adopts Clay as burl's layout engine, and the sentence above is the
reason that reads like a reversal when it is not. It groups clay with
microui and cimgui under "no nixpkgs attribute" and treats the bar's
first criterion as an `and`. It is an `or` — and the clause Clay passes
on is the one written two paragraphs above, which names clay itself as
its example: *a command-list library that emits draw commands burl
executes cannot mismatch the app's font or palette by construction.*
Clay also passes the other two vacuously, which is the strongest form:
it detects no input at all, so there is no second input path for
`BURL_UI_SCRIPT` to be blind to, and it needs no display to compute a
rectangle. **Two toolkits, not three, still holds** — Clay brings no
renderer, so it is not a third one. What it costs instead is a
from-scratch derivation, which is the packaging half this line was right
about ([#207](https://todo.sr.ht/~ninjapanzer/burl/207)).

## Consequences

**Good.**

- One renderer and one font pipeline. The visual mismatch that prompted
  this cannot recur by construction.
- [#5](https://todo.sr.ht/~ninjapanzer/burl/5) (a theme system) drops from
  two palettes to one — a theme no longer has to make two toolkits agree
  on a colour, and it is unblocked from #12 as a result.
- The build loses a derivation and two unpackaged GitHub fetches.
- One input path. `UpdateNuklear`'s keystroke drain and the
  build-exactly-once frame asserts stop being hazards anyone has to
  remember.
- Every ported surface becomes headlessly testable the way the four
  panels built since Nuklear already are.

**Bad, and accepted.**

- burl owns more widget code. The file browser genuinely used Nuklear's
  scroll group and selectable rows, and #71 rebuilds both.
- Real porting cost plus re-recorded golden renders on both surfaces, for
  a payoff that is mostly cosmetic and structural rather than functional.
- No IME or accessibility support arrives from anywhere. Worth naming —
  though Nuklear supplied none either, since it reads the same raylib
  polling burl does, so this is not a regression.

**Reversible.** The pins stay in git history and the binding is a single
file. If a future surface genuinely needs a full immediate-mode toolkit,
re-adding one is mechanical — and the bar above says what it must clear.

### Confirmation

After #72: `nix build .#burl-ui` links with no `-lraylibnuklear`,
`nix flake check` is green across all three suites and the golden renders,
and the built binary no longer prints `NUKLEAR: Initialized GUI` to stderr
— which is how HANDOFF confirmed it was live to begin with.

## More information

- [0003](0003-ui-crystal-raylib.md) — the raylib-cr decision this narrows.
- [0013](0013-gl-vendor-path-and-headless-render-verification.md) — the
  golden-render verification both ports have to keep passing.
- `docs/design/0004-bounded-contexts.md` and `docs/design/c4/containers.puml`
  both name Nuklear and need updating with #72.
