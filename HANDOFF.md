# Handoff — end of 2026-08-08 (fourth session): A-TRACK DONE THROUGH D2

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code.

## What burl is

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html)
— a tree/outline knowledge base where every node is both folder and note,
with rich attachments, cross-links, and export. Native desktop UI
(raylib, no webview), one language (Crystal), one portable file per database.

## Where things stand

Storage is settled ([ADR-0011](docs/adr/0011-sqlite-lean-tail-polyglot.md):
SQLite + lean-tail ZIP polyglot) and the process boundary is settled
([ADR-0012](docs/adr/0012-single-process-data-library.md): one process,
`backend/` is a Crystal library `ui/` links in-process, not a service). Both
are no longer just decided on paper — this session made them real code and
ran it:

- `backend/` opens, creates, and saves an actual `.burl` file
  (`Burl::Database`), and its traversal/search interface
  ([ADR-0006](docs/adr/0006-graph-traversal.md)) is real Crystal
  (`Burl::Notes`), not just reference SQL.
- `ui/` links `backend/` as a local `path:` shard dependency, opens/seeds a
  demo `.burl`, and renders it through a hand-built, tested, virtualised
  outline-tree widget (`Burl::UI::TreeView`) — raygui has no tree widget,
  which design 0001 §6 flagged as the UI track's real risk.
- Both package cleanly under nix (`packages.burl-backend`,
  `packages.burl-ui`) and both have specs wired into `nix flake check`
  (`checks.burl-ui-spec` alongside the existing `checks.pglite-embed-spec`).

**Everything above was run, not just written**, with one explicit exception
— see "What couldn't be verified this session" below.

## The A-track, done

Previous session's plan, in order, all six items:

1. **`crystal-sqlite3` wired into `backend/flake-module.nix`** — vendored
   via the same `fetchFromGitHub` pattern `pglite-embed/flake-module.nix`
   uses, pinned to the exact commits `shards install` itself resolved
   (`backend/shard.lock` records the same versions: `crystal-db` 0.14.0,
   `crystal-sqlite3` 0.23.0). The `postgresql` package is gone from the
   backend devShell/package.
2. **ADR-0012 written**: one process, `backend/` is a library. `ui/shard.yml`
   depends on it via `path: ../backend`.
3. **`Burl::Database.create`/`.open`/`#save`/`#close`**
   (`backend/src/burl/database.cr`) — `create` applies `schema.sql` via a
   raw `sqlite3_exec` call (crystal-db's prepared-statement API can't run
   schema.sql's multi-statement trigger bodies), `open` is an ordinary
   SQLite open (the polyglot format needs nothing special there), and both
   connect with `journal_mode=WAL`/`foreign_keys=1` as URI params, which
   crystal-sqlite3 applies per physical connection.
4. **`Burl::Notes`** (`backend/src/burl/notes.cr`) — all ten methods from
   `backend/db/queries.sql` (`subtree`, `ancestors`, `would_cycle?`,
   `reachable`, `backlinks`, `tagged_with`, `symlink_children`, `search`,
   `search_like`, `search_regexp`), transcribed and run against seeded data,
   not just compiled.
5. **`Burl::Database#save`** implements ADR-0011's polyglot write rule for
   real: checkpoint WAL, truncate to the page-count-derived true size,
   append a fresh ZIP tail. The ZIP itself is written by
   `backend/src/burl/zip_writer.cr`, a from-scratch minimal writer (STORED
   entries, `Digest::CRC32` from Crystal's stdlib) — Crystal's stdlib has no
   ZIP support, and this was proven byte-correct against the real `unzip`
   binary, including with arbitrary bytes prepended (the exact shape a
   `.burl` file has once the tail is appended after the database).
6. **UI track**: `packages.burl-ui` exists and builds; `raylib-cr` is
   pinned (was previously unpinned — a real risk `docs/adr/README.md`
   flagged: version drift against nixpkgs' raylib fails as struct
   corruption at runtime, not a build error); D0 (raylib window) and D2
   (read-only virtualised keyboard-navigable outline tree) both have real,
   run code. D1 (`packages.burl-ui`) is done. D3 (tree editing) and D4
   (text editor pane) are **not started** — see "Next" below.

### Two findings from running `Burl::Notes`, both worth not rediscovering

- **crystal-db binds named parameters positionally, by distinct-name
  first-occurrence order — not by name.** SQLite itself parses `:id` and
  gives repeats the same bind slot; crystal-db just does
  `args.each_with_index(1) { bind_arg(index, arg) }` against however many
  slots that leaves. So a query with `:id` used three times and `:depth`
  once needs exactly two args, `(id, depth)`, in the order those two names
  *first* appear — not one arg per occurrence. `backend/db/queries.sql`'s
  own header comment said something subtly wrong about this; corrected.
- **A Crystal heredoc reads `ESCAPE '\'` as an escaped quote.** `<<-SQL
  ... ESCAPE '\' ... SQL` silently becomes `ESCAPE ''` (empty) by the time
  SQLite sees it, which SQLite then rejects outright — caught by running
  `search_like`, not by reading the code. Fixed with `\\` in
  `backend/src/burl/notes.cr`.

Also: crystal-sqlite3 already registers a `regexp` scalar function (backed
by Crystal's own `Regex`) on every connection it opens — real regex search
(`Notes#search_regexp`) needed zero extra setup, contrary to what an
earlier draft of `queries.sql`'s comment claimed. Corrected there too.

## What couldn't be verified this session

**No GPU access in this sandbox.** `/dev/dri/card0` and `renderD128` exist
but are owned by the `video`/`render` groups, which the sandboxed user
isn't in — a host permission issue, not a code issue, and not something
this session changed (modifying group membership is a system-level change
out of scope for what was asked). Consequence: raylib's GLX init fails
(`GLX: No GLXFBConfigs returned`), which is expected and fine — but it
means **no actual window was ever visually verified rendering anything**,
including the tree view. What *was* verified:

- Compilation and linking, including the full chain through
  `crystal-sqlite3`/`crystal-db`/`backend`, both in the devShell and in the
  `packages.burl-ui` nix build.
- The demo-`.burl` seed path and `Burl::Notes`/`Burl::Database` integration
  run correctly right up to `Raylib.init_window` — confirmed by inspecting
  the seeded file with `sqlite3` after a run.
- `Burl::UI::TreeView` (the actual algorithmic risk — flattening, expand/
  collapse, selection movement) is fully covered by
  `ui/spec/tree_view_spec.cr`, which needs no GPU and runs under
  `nix flake check`. This is deliberately where the real risk was pushed —
  raylib rendering read-only text is not the hard part; a correct
  virtualised tree over arbitrary expand state is.
- **One real bug found and fixed anyway**: raylib doesn't raise or return
  an error when `InitWindow` fails — it leaves the window handle unset and
  every subsequent raylib call segfaults. `ui/src/ui.cr` now checks
  `Raylib.window_ready?` right after `init_window` and exits with a clear
  message instead. This will matter on any real machine that also can't
  get a GL context (some remote-desktop/CI setups), not just this sandbox.

**Next session, if a display with real GPU access is available: actually
run `packages.burl-ui` (or the devShell binary) and look at it.** Nothing
here should be assumed correct visually until that happens once.

## Next

D3 and D4 are genuinely large, not started, and shouldn't be attempted as
an afterthought — each is its own multi-session UI engineering effort:

- **D3 — tree editing.** Create, rename, move, delete, drag-to-reparent,
  with multi-level undo covering structure changes. `Burl::Notes.would_cycle?`
  and the schema's cascade/GC triggers are already there to build on;
  what's missing is the UI interaction layer and an undo stack.
- **D4 — text editor pane.** The second-largest widget risk after the tree
  (design 0001 §6): raygui has no text editor, so cursor movement,
  selection, word wrap, undo, clipboard, and hit-testing over wrapped lines
  are all hand-built, the same way D2's tree had to be.
- **D5–D8** (attachments panel, search, links/backlinks over `Notes`,
  markdown rendering/export) are further out still and gated on D3/D4
  landing first for a coherent editing experience.

Also still open, unrelated to the UI:

- **ADR-0011's "still needs to be measured at realistic attachment
  volumes"** — `Burl::Database#save`'s cost hasn't been measured against a
  `.burl` with real sqlar/chunked attachments at a realistic size, only
  against bulk *notes* (`backend/src/burl/database.cr`'s logic is proven
  correct, not yet profiled).
- **Autosave** — ADR-0010 called periodic autosave "not optional... it is
  the durability story" for the old tar-of-datadir format. WAL mode changes
  the calculus (crash safety is now continuous, not save-dependent — see
  ADR-0011's Consequences), but *when* to call `#save` for the lean-tail
  side of things (idle timeout? every N edits? on window blur?) is still
  undecided and is a D3-adjacent question once real editing exists.

## Verified facts to carry forward (don't re-derive)

- `nix flake check` is green: `checks.pglite-embed-spec` (68 examples,
  untouched this session) and `checks.burl-ui-spec` (8 examples, new this
  session).
- SQLite fires ordinary `AFTER` triggers on FK-cascade deletes — verified
  again this session at the Crystal-integration level (not just raw SQL):
  `Burl::Database` + `Burl::Notes` round-trip the same GC-trigger behavior
  `docs/design/0002-schema.md` documented at the schema level.
- `shards` always flattens transitive dependencies into the *root*
  project's `lib/`, never nested under the dependency that pulled them in
  — `ui/lib/db` and `ui/lib/sqlite3` sit next to `ui/lib/burl-backend`,
  not inside it, even though `backend/` is what actually depends on them.
  `ui/flake-module.nix`'s vendoring mirrors this exactly; get it wrong and
  the nix build fails with a confusing "can't find file 'sqlite3'" pointing
  at a `require` inside `lib/burl-backend/`, not at `ui/`'s own code.
- `raylib-cr` links fine against nixpkgs' `raylib` directly (no
  `install.sh`, no bundled static libs needed) — this was flagged
  unverified in an earlier session; it no longer is.
- The WASM/PGlite research (B4a dynamic linker, leak fixes, the
  performance verdict that drove the SQLite pivot) is fully written up in
  `docs/adr/0009-wasm-embedded-postgres.md`'s Progress section. Don't
  duplicate it into this file again.

## Gotchas that survive

- **Nix flakes only see git-tracked files.** `git add` before any
  `nix build`/`nix flake check`.
- **`mkShellNoCC` leaks to the host toolchain** — every devShell uses
  `pkgs.mkShell`; keep it that way for new components.
- **Crystal shard vendoring under nix**: the pattern (pin the commit
  `shards install` resolves to, `fetchFromGitHub`, copy into `lib/<name>/`
  in `buildPhase`) is now used in three places —
  `pglite-embed/flake-module.nix` (original), `backend/flake-module.nix`,
  `ui/flake-module.nix`. `ui/`'s is the trickiest because of the flattening
  behavior noted above; read it before copying the pattern a fourth time.
- **SQLite specifics**: `PRAGMA foreign_keys = ON` and
  `PRAGMA journal_mode = WAL` are set via URI query params on every
  `Burl::Database` connect, not a one-time setup — SQLite doesn't persist
  `foreign_keys` in the file. The `sqlar` table's `-A`/`.archive`
  compatibility requires it to be a real table, not a view — don't
  refactor it into one without re-checking that constraint.
- **Crystal heredocs process backslash escapes like double-quoted
  strings.** A literal `\` meant for the *SQL* (e.g. `ESCAPE '\'`) needs
  `\\` in Crystal source, or it silently becomes something else. Bit
  `Burl::Notes#search_like` once this session already; check any new
  heredoc SQL with a literal backslash for the same trap.
- **No GPU in this sandbox** (`/dev/dri` owned by `video`/`render`,
  sandboxed user isn't a member). Any UI work here compiles and runs up to
  `Raylib.init_window` but cannot be visually verified — say so explicitly
  rather than claiming a screenshot-equivalent confidence level.
- The WASM/wasmer gotcha list (errno numbering, table lifetimes, invoke
  semantics, etc.) lives in `docs/adr/0009-wasm-embedded-postgres.md` and
  in `git log -p HANDOFF.md` for the sessions before the SQLite pivot. Only
  relevant if `pglite-embed/` research resumes.
