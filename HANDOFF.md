# Handoff — 2026-08-10

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code. All 8 items of the
parallel-subagent batch (see "Where things stand") are merged, pushed, and
`nix flake check` green — `master` is at the Item 8 merge, working tree
clean.

## What burl is

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html)
— a tree/outline knowledge base where every node is both folder and note,
with rich attachments, cross-links, and export. Native desktop UI (raylib,
no webview), one language (Crystal), one portable `.burl` file per database.

## Where things stand

**A large batch landed this session via parallel Opus subagents, each in
its own git worktree, sequenced in dependency waves and merged back one at
a time with real verification at each merge** -- not just "the diffs
applied," a full `crystal spec` + `nix build .#burl-ui` + `nix flake check`
+ (for anything input-facing) a live `xdotool` pass after every single
merge, in this same session, by the orchestrating context, not trusted from
subagent self-reports alone. That discipline caught two real bugs that
*only* existed at the intersection of two otherwise-correct, independently-
verified worktrees -- see "Bugs only visible once separate worktrees met"
below. The plan this batch came from is still at
`~/.claude/plans/hazy-spinning-octopus.md` if the reasoning behind any of
it needs re-reading.

**Real X11 input testing is possible now, and it immediately found two
showstopper bugs no prior session could have caught** (`ibus`/XIM eating
every keystroke; Escape quitting the whole app -- both fixed, see "Verified
facts"). `nix shell nixpkgs#xdotool` (and `nixpkgs#xtrace`, an X11 protocol
decoder) work with no sudo needed on this host, superseding the earlier "no
xdotool, no python-xlib" finding -- that earlier finding was about the
plain package managers, nobody had tried nix itself. This matters because
`BURL_UI_SCRIPT` dispatches straight into `App#build_actions`/`#run_script`,
never touching raylib's actual keyboard/mouse pipeline, so every render
scenario was structurally blind to bugs that only exist in that pipeline.
Every item below that touches real input was verified live, not just
scripted -- and where it mattered, that live pass is what found the bug.

**The editor stopped being a mode you had to know about.** Selecting a note
shows its body immediately (`App#sync_body_to_selection!`, `app.cr`) --
`Mode::Tree` renders the body pane read-only, `Mode::EditBody` gives it the
caret, and that split (not "hidden vs shown") is the whole design. Clicking
into the body pane starts editing it (`App#handle_click`); clicking away or
changing the tree selection saves immediately, not just on the 1.5s
debounce. Fixed a real latent data-loss bug along the way: `Note` is an
immutable struct and `TreeView` holds a snapshot of them, so writing a body
to SQLite used to leave the tree's in-memory copy stale -- harmless while
the body was a hidden mode nobody re-entered often, live the moment
selection-driven reloading existed. `flush_body!` now re-snapshots
(`@tree.replace_items(@notes.all)`) every time.

**Text is a real antialiased TTF now** (`Burl::UI::Fonts`,
`ui/src/burl_ui/fonts.cr`) -- DejaVu Sans Regular from `pkgs.dejavu_fonts`,
referenced as a nixpkgs store path (never vendored as bytes, matching every
other native dependency here), baked into `packages.burl-ui`'s build via a
compile-time `{{ env("BURL_UI_FONT_PATH") }}` macro with a matching runtime
override for testability. Loaded once at `Settings::MAX_FONT_SIZE` (not a
bigger round number -- raylib generates no mipmaps for a font atlas, so
loading bigger and scaling down made small sizes visibly mangled; loading
at exactly the max means nothing in the app ever *magnifies* out of the
atlas) with bilinear filtering, and every draw/measure call goes through
two new private wrappers, `App#draw_text`/`#measure_text`
(`app.cr`/`app_draw.cr`), specifically so font/size/spacing can never drift
between what's drawn and what's measured again -- the exact shape of bug
that once misaligned the cursor. `TEXT_SPACING` is `0.0`, not a "nicer-
looking" nonzero value, because `DrawTextEx`/`MeasureTextEx` apply spacing
differently (`advance+spacing` per glyph vs. `sum+  (n-1)*spacing` total),
so any nonzero value makes the drawn caret and the measured width disagree
by exactly one `spacing`.

**Nuklear is vendored and has two real consumers.** `ui/src/burl_ui/
nuklear.cr` hand-writes Crystal FFI bindings (`@[Link("raylibnuklear")]`)
against a from-scratch-compiled `libraylibnuklear.a`
(`ui/flake-module.nix`'s `nuklear-lib`, the same "compile the one
translation unit a header-only C library needs" shape `raygui-lib` already
used) -- there is no nixpkgs package for Nuklear and no existing Crystal
binding shard, both confirmed, not assumed. Right-click a tree row for a
context menu (New sibling/child, Rename, Delete --
`ui/src/burl_ui/app_context_menu.cr`); F10 for a File menu (Open database…
/ Settings / Quit -- `ui/src/burl_ui/app_file_menu.cr`), whose "Open
database" leads to a real directory browser (`ui/src/burl_ui/
file_browser.cr`, pure/headless logic) that can swap `App`'s live database
out from under it (`App#open_database!`/`#reset_to!`). Both overlays
coexist with everything else here by drawing last and consuming input
first each frame -- the "consumed" boolean HANDOFF used to flag as an open
question for a future context menu, now resolved and real.

**Notes have a `format`** (`plain`/`markdown`/`todotxt`/`richtext`, default
`markdown` -- `backend/db/schema.sql`, `Note#format`). Markdown is real
`cr-cmark-gfm` (Crystal bindings to GitHub's own `cmark-gfm` C library,
`ui/src/burl_ui/markdown.cr`); todo.txt is a small hand-rolled parser
(`ui/src/burl_ui/todotxt.cr` -- no library exists for it, a deliberate,
justified exception to "prefer bindings," not a lapse). Viewing (not
editing) a markdown or todo.txt note draws a modest structural rendering
instead of raw source -- headings/lists/emphasis/code spans for markdown,
checkboxes/priority/projects/contexts for todo.txt -- one font face, so
"bold" is a colour, not a weight, a stated v1 limit written up as a dated
addendum in `docs/design/0001-ui-overview.md` acknowledging the deliberate,
narrow reversal of that doc's own earlier "defer rich text" call. Editing
is always over raw source through the unmodified `TextEditor` -- there is
exactly one editable representation of a note, never a second thing the
user can put a caret into.

**`TextEditor` has multi-cursor editing and markdown syntax highlighting.**
`raylib-widgets/src/raylib-widgets/text_editor.cr`'s `@cursor`/`@anchor`
became `@cursors : Array(CursorState)` (index 0 primary; every pre-existing
single-cursor caller needed zero changes). Ctrl+D
(`select_next_occurrence`) and Ctrl+click (`add_cursor_at`) both work.
Applying one edit at every cursor correctly needs *two* things, not one --
bottom-up processing order alone keeps unprocessed cursors safe, but
already-processed ones still have to be shifted by each later edit
(`EditSpan` + `#shift_pos`); disabling just the shift-correction half fails
8 of the ~30 new specs, which is the actual proof both halves are load-
bearing. `raylib-widgets/src/raylib-widgets/syntax_highlighter.cr` is a
separate, zero-dependency, per-line tokenizer (headings/emphasis/code/
fenced blocks) colouring the *raw source* while editing -- deliberately
independent of `cr-cmark-gfm`, and a different, complementary thing from
the structural view above, not a duplicate of it.

**A `"richtext"` note has its own styling model, held beside the body, not
inside it.** `notes.rich_spans` (`backend/db/schema.sql`) is a nullable
JSON column of `{from, to, bold, italic, color}` runs over `body`'s plain
text — deliberately not inline markers, so `notes_fts` keeps indexing words
and a plain-text export keeps working, with formatting silently dropped on
export as an accepted v1 gap. `ui/src/burl_ui/rich_text.cr` is the pure,
raylib-free core (`RichText.parse`/`serialize`/`shift`/`apply`/`normalize`/
`slice`/`runs`/`diff`, ~70 specs) that owns every rule; `App` never touches
a span offset directly. The one genuinely hard part — keeping spans in step
with live edits — has no help from `TextEditor`, whose edit descriptor is
private and multi-cursor-only, so `RichText.diff` recovers
`(edit_start, removed_len, inserted_len)` by comparing the buffer
before/after each edit (`App#sync_rich_spans!`, hung off the same
before/after compare the autosaver already made, so "the text changed" and
"the spans were re-mapped" can never drift apart — undo/redo included).
Multi-cursor edits to a richtext note are a known, stated v1 gap: two
disjoint edits collapse to one covering region and formatting inside it is
lost, not corrupted. A small hand-rolled toolbar (B/I/two colour swatches,
`ui/src/burl_ui/app_rich_text.cr`) appears only while editing a richtext
note, dispatched through `@actions` like everything else; both the editing
view and the read-only structural view colour spans, because with no
markers in the text an unstyled editing view would make the toolbar look
broken. Found only by clicking into the running app, not by any scenario:
reserving the toolbar's row *only while drawn* moved the body pane 22px at
the instant a click entered edit mode, and a held mouse button re-resolves
the pointer every following frame — so the click landed right and the very
next frame dragged the caret one line above it. Fixed by never moving the
layout; the row is reserved for any richtext note in either mode, and only
the strip's *contents* toggle with edit mode.

**`raylib-widgets/` is a top-level shard**, pulled out of `ui/` because
`TreeView`/`TextEditor`/`Splitter`/`Scrollbar`/`PopupMenu`/
`SyntaxHighlighter` all turned out to have zero burl-specific code in them
-- pure state machines over plain values, zero dependencies including on
raylib-cr itself, testable with bare `crystal spec`, no nix, no GPU, no
display. `PopupMenu` now has two live consumers (Settings, the File menu);
`TreeView`/`TextEditor` back the whole tree and body pane. A full migration
of these widgets onto Nuklear was explicitly scoped OUT of this session's
work -- Nuklear is used only for the two *new* overlays above.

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

**Current file map**, since it's grown a lot across sessions —
`ui/src/ui.cr` stays a thin entrypoint (env vars, window setup, the frame
loop's own `begin_drawing`/`end_drawing` bracket); everything else is
`Burl::UI::App` (`ui/src/burl_ui/app.cr`) and the files that reopen it,
split apart specifically because Crystal does not share top-level local
variables across `require`d files, only `def`s/classes/constants, checked
early on rather than assumed:

- `app.cr` — state (every ivar declaration lives here, in `initialize` —
  Crystal rejects indirect initialization), the `build_actions`/`@actions`
  table every keyboard binding and `BURL_UI_SCRIPT` step dispatches
  through, `#update`'s mode dispatch, and the tree's own input handling.
- `app_draw.cr` — `#draw`'s top-level composition: the tree rows and
  their `DrawnRow` ground truth, overlay dispatch/occlusion bookkeeping,
  the shared `PopupMenu` drawing.
- `app_body.cr` — the body editor: `#update_edit_body`, the pixel <->
  character caret/click math, `#draw_body_pane`.
- `app_structured_view.cr` — the read-only markdown/todo.txt structural
  rendering (`StyledLine` layout, word wrap, `#draw_structured`).
- `app_settings.cr` — the settings panel: layout constants, the `set_*!`
  committing methods, `#update_settings`, the raygui form drawing.
- `app_footer.cr` — the footer bar: `#content_h`/`#footer_y` (the
  geometry every pane stops at), the three text zones' per-frame
  decisions, `#draw_footer`. (Its raylib-free string logic is
  `footer.cr`.)
- `app_manifest.cr` — `#write_manifest` (ADR-0013's `BURL_UI_MANIFEST`).
- `app_context_menu.cr` / `app_file_menu.cr` — the two Nuklear overlays.
- `app_rich_text.cr` — the rich-text toolbar and span <-> editor
  plumbing.
- `settings.cr`, `fonts.cr`, `autosaver.cr`, `edit_controller.cr`,
  `markdown.cr`, `todotxt.cr`, `file_browser.cr`, `footer.cr`,
  `rich_text.cr`, `nuklear.cr` — each a self-contained concern `app.cr`
  composes rather than owns directly.

`raylib-widgets/` (a top-level shard, pulled out of `ui/` because none of
this turned out to be burl-specific) holds `TreeView`, `TextEditor`,
`Splitter`, `Scrollbar`, `PopupMenu`, and — new this session —
`SyntaxHighlighter`. All pure Crystal, **zero dependencies including on
raylib-cr itself**, testable with bare `crystal spec`, no nix, no GPU, no
display. `PopupMenu` now has two live consumers (Settings, the File menu).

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

## Bugs only visible once separate worktrees met

The parallel-subagent batch (see "Where things stand") produced several
worktrees that each passed their own full verification — specs, hermetic
render check, live `xdotool` pass — in isolation, and two of them still
disagreed the moment they actually landed next to each other. Neither
agent could plausibly have caught either bug; both were only ever visible
to the merge step, which is exactly why that step ran a full re-verify
every time rather than trusting a green worktree at face value:

1. **Two files reopening the same class silently shared one instance
   variable.** `app_context_menu.cr` (the right-click menu) and
   `app_file_menu.cr` (the File menu/database browser) each independently
   declared their own "was a Nuklear frame built this pass, pending draw"
   flag, and both happened to name it `@nk_frame_built`. Crystal shares
   instance variables across every file that reopens a class regardless of
   which one declares them — so this was one field, not two, and whichever
   overlay's draw method ran first each frame consumed the flag the other
   had just set. The file browser's Nuklear frame got built and then
   silently never drawn, and the next frame's `nk_begin` on the same
   still-open window tripped Nuklear's own `NK_ASSERT(win->seq !=
   ctx->seq)` re-entrancy check. Caught by the render harness itself: the
   `open-database-browser` scenario, recorded and passing in its own
   worktree, rendered a blank view once merged next to the context menu.
   Root-caused by replaying the exact `BURL_UI_SCRIPT` sequence outside
   the harness and reading stderr (`NUKLEAR: Initialized GUI` printed
   twice, then three repeated assertion failures). Fixed by renaming one
   copy to `@open_database_nk_frame_built` — **worth remembering for any
   future file that reopens `App`: an ivar name is class-wide, not file-
   scoped, and Crystal enforces nothing here.**
2. **A mode-gated `case` didn't know about modes added after it was
   written.** The markdown/todo.txt structural-view branch in
   `app_draw.cr#draw_body_pane` checked `@mode == Mode::Tree` — correct
   when written, since `Tree` was every non-editing mode that existed yet.
   The context menu, File menu, and "Open database" browser all landed
   afterward, none of which put a caret in the body, and none of which
   the `== Mode::Tree` check knew to include. Caught the same way: the
   `context-menu-open` scenario (right-click selects a row, same as
   always) started showing raw todo.txt source behind the menu instead of
   checkboxes, once the todo.txt fixture note and the context menu
   existed in the same tree. Fixed by testing `!= Mode::EditBody` instead
   — "not actively editing" was the real condition all along; `==
   Mode::Tree` just couldn't know that yet. **Worth remembering: a
   condition enumerating "every mode where X" is a trap the moment modes
   are added elsewhere — prefer excluding the one or two modes where X
   definitely doesn't apply, so new modes default to correct.**

Both fixes are small (one rename, one operator), and both are proof the
per-merge re-verification is pulling real weight, not ceremony — a
plausible-looking merge with all the individual pieces "already tested"
would have shipped either one silently.

## Next

In rough priority order:

1. **D5 — attachments panel.** Still the natural next backend+UI item per
   docs/design/0001-ui-overview.md §6, and still untouched this session.
   `backend/db/save_perf_bench.cr` already pokes the
   `sqlar`/`files`/`file_chunks`/`note_files` tables directly with raw SQL
   because no Crystal API for them exists yet — that's D5's actual scope
   (a `Burl::Attachments`-shaped class, then the UI panel).
2. **A real menu-bar row.** The File menu opens on F10 only right now —
   `ui/src/burl_ui/app_file_menu.cr`'s own comment explains why (a visible
   "File" label would shift `PANEL_Y`, which every golden/`click:x:y`
   scenario/hit-test measures from, and that's a real layout change that
   belongs on its own rather than smuggled in under a file menu while
   three other things landed against the same coordinates in parallel).
   The dropdown itself is already position-independent
   (`PopupMenu#open_at`), so this is "add a second caller for the
   `"file-menu"` action from a clickable label," not a rewrite.
3. **Format-switching UI.** `notes.format` (plain/markdown/todotxt/
   richtext) and `Notes#set_format` exist; nothing user-facing lets
   someone actually change a note's format yet. A natural context-menu or
   settings-panel addition — and, for richtext specifically, the only way
   to reach one today is `demo_seed.cr`'s fixture or a direct
   `Notes#create(format: "richtext")`/`set_format` call.
4. **Rich-text polish.** The toolbar (`ui/src/burl_ui/app_rich_text.cr`) is
   deliberately minimal (bold/italic/two colour swatches, no way to clear a
   style once set, no body-selection highlight drawn so it's not obvious
   what you're about to bold) and multi-cursor edits to a richtext note lose
   formatting in the edited region rather than corrupting it — all stated
   v1 gaps, not oversights. A real colour picker, a "clear formatting"
   verb, drawing `TextEditor`'s selection ranges (pre-existing gap, not
   richtext-specific), and closing the multi-cursor gap are the natural
   follow-ups.
5. **A full `raylib-widgets` → Nuklear migration** was explicitly scoped
   OUT of this session (`TreeView`/`TextEditor`/`Splitter`/`Scrollbar`/
   `PopupMenu` all stayed as they were; Nuklear only backs the two new
   overlays). Worth revisiting as its own initiative if the two systems
   coexisting starts to feel like real friction rather than a clean
   split — right now every Nuklear surface is a modal overlay and every
   `raylib-widgets` one is the persistent tree/body, so the boundary is
   still natural.
6. Smaller open items: soft-wrap-aware Home/End in `TextEditor` (currently
   logical-line only, documented as a simplification, not a bug); a real
   OS clipboard (`TextEditor#copy`/`cut`/`paste` use an in-process buffer
   today — wiring `SetClipboardText`/`GetClipboardText` is `ui.cr`'s job,
   not `TextEditor`'s); links-aware undo (`EditController#delete_selected`'s
   undo restores deleted notes but not `links` rows referencing them —
   natural to close once D6/links exists); "New database" (only "Open" was
   built, deliberately, per `app_file_menu.cr`'s own scope note).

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
- **`Fonts.load` rasterises only ~95 glyphs (raylib's default ASCII set)**
  — `LoadFontEx` is called with a null codepoint list. Any UI text using a
  Unicode symbol (a real bullet •, a real checkbox ☐/☑, etc.) falls back to
  the atlas's tofu glyph. Confirmed by actually rendering one and looking,
  not assumed — checkboxes/bullets in the markdown/todo.txt structural
  view use plain ASCII (`"[x] "`, `"- "`) for exactly this reason.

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
