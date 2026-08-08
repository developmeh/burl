# Handoff — end of 2026-08-08 session

Written for context recovery, not as a chronological log — read this first,
then follow the links for detail. If something here disagrees with an ADR
or the code, trust the ADR/code; this file summarizes, it isn't the source
of truth.

## What burl is

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html)
— a tree/outline knowledge base where every node is both folder and note,
with rich attachments, cross-links, and export. This rewrite's actual point
is "get the DB design right," which is why so much of this session is DB
work, not UI work.

Three properties define it, and everything below serves them: **native
desktop UI** (raylib, no webview, no browser engine), **one language**
(Crystal, backend and UI), and **one portable file** (the whole database in
a single file you can carry, like myBase's `.nyf`).

## Current architecture (the state now, not the history of how we got here)

| Axis | Decision | ADR |
|------|----------|-----|
| Repo layout | Monorepo, one root nix flake, flake-parts, one `flake-module.nix` per component | [0001](docs/adr/0001-monorepo-nix-flake-parts.md) |
| Backend + UI language | Crystal, both | [0002](docs/adr/0002-crystal-for-backend-and-ui.md) |
| UI toolkit | `raylib-cr` + `raygui`, native desktop, **no webview** | [0003](docs/adr/0003-ui-crystal-raylib.md) |
| DB engine | PostgreSQL (not SQLite, not Datalog) | [0004](docs/adr/0004-postgres-as-the-storage-engine.md) |
| **DB embedding** | **WASM-hosted PGlite, in-process via `wasmer-crystal`** — ElectricSQL's published `pglite.wasm`, pinned by content hash | [0009](docs/adr/0009-wasm-embedded-postgres.md) |
| **Storage** | **One database = one file** (gzipped tar of the PGlite data directory) | [0010](docs/adr/0010-single-portable-file.md) |
| Graph traversal | Recursive CTEs, not `GRAPH_TABLE`/SQL-PGQ | [0006](docs/adr/0006-graph-traversal.md) |
| ~~App-managed Postgres server~~ | Superseded by 0009/0010 — **kept as the documented fallback** | [0005](docs/adr/0005-embedding-postgres.md), [0008](docs/adr/0008-ship-on-postgresql-18.md) |

Full index and the shape of the whole storage argument:
[`docs/adr/README.md`](docs/adr/README.md). Design docs that elaborate (not
just decide): [`0001-ui-overview.md`](docs/design/0001-ui-overview.md) (what
to build, in what order), [`0002-schema.md`](docs/design/0002-schema.md) (the
note/link/attachment schema's rationale), and
[`0003-ui-patterns.md`](docs/design/0003-ui-patterns.md) +
[`mockups.html`](docs/design/mockups.html) (interaction patterns and
raygui-constrained mockups).

**Read this before touching storage:** ADR-0009 is accepted on the strength
of what it makes possible, not what has been proven. Only *instantiation* of
the WASM module is verified. Execution has never been attempted. It is now
simultaneously the critical path and the highest-risk item in the project.
If it stalls, [0005](docs/adr/0005-embedding-postgres.md)'s server model is a
known-good retreat that costs the single-file property and nothing else.

**`db/` is a separate research track**, not the shipping path: PG19 rebase
of PGlite's patchset, SQL/PGQ findings, and a native-`libpglite` epoll-bug
investigation. Kept because it's real, cheap-to-maintain work. Don't confuse
it with `pglite-embed/`, which is a *different* PGlite integration
(WASM-hosted, not native) and is now on the critical path.

## What's real vs what's a stub

**Built and verified this session** (each of these was actually run, not
just written):

- The flake: `nix flake check` passes, and every package that currently
  exists builds (`burl-backend`, `pglite-embed-spike`, and every devShell).
  Note `packages.burl-ui` is not among them — it isn't defined yet.
- `backend/db/schema.sql` + `queries.sql` — the real note/link/attachment
  schema, applied to a scratch PostgreSQL cluster and exercised end to end
  (tree traversal, cycle detection, all three link kinds, full-text search,
  both attachment kinds including large-object cleanup).
  **Nothing in `backend.cr` reads this yet**, and it has not been run
  against PGlite — see C0.
- `pglite-embed/` — real, pinned `pglite.wasm` (ElectricSQL's actual
  shipped artifact) instantiates via `wasmer-crystal`, reproducibly via
  `nix build .#pglite-embed-spike`. **Instantiation only — no query has been
  run.**
- `ui/src/ui.cr` compiles and links against nixpkgs' `raylib` — never
  actually run (no display in this environment). Opening a window is
  unverified.

**Still stubs / not started:**

- `backend/src/backend.cr` is a one-line placeholder.
- `pglite-embed/` doesn't run Postgres. Relocation globals are stubbed at
  zero (wrong), the ~60 syscalls return zero, the 56 `invoke_*` trampolines
  are unwritten, and the `pgl_startPGlite`/`PostgresMainLoopOnce` driving
  sequence is unimplemented. ADR-0009 has the concrete list.
- `packages.burl-ui` doesn't exist — `raylib-cr`'s shard dependency isn't
  vendored for nix yet. `pglite-embed/` already solved this exact problem;
  the pattern just hasn't been copied to `ui/`.
- `db/`'s native-`libpglite` hangs on real client connections — root cause
  isolated to an unfixed epoll-wakeup bug, not resolved. Optional.
- **There are no tests and no CI anywhere in the repo.**

---

# Work breakdown

Organised by track, with blockers named. Tracks A–D are the path to
something a person can actually use; E–G are what it takes to give it to
someone else; H is optional research.

## A. Open decisions

- **A1. Backend/UI process boundary.** Separate service with an API, or the
  data layer linked into the UI as a Crystal library
  ([design 0001 §7](docs/design/0001-ui-overview.md)). ADR-0009 weighs
  heavily toward a library — the database is now an in-process WASM module,
  so putting an HTTP server between the UI and a function call in the same
  address space would be inventing a network boundary that no longer exists.
  *Blocks: A2, C-track shape.* **Deliverable: ADR 0011.**
- **A2. Web framework** — only if A1 says separate process. If A1 says
  in-process, close it as not applicable and record that in A1's ADR.
- **A3. Attachment size ceiling.** [ADR-0010](docs/adr/0010-single-portable-file.md)
  keeps the entire database resident in memory, attachments included. Either
  burl accepts a practical ceiling, or large files live outside the archive
  and the single-file property weakens for exactly the users who need it
  most. myBase supported files over 2 GB. **Settle before D5.**

## B. Make PGlite actually execute — the critical path

*This was optional research an hour ago and is now the thing everything else
waits on. ADR-0009's "consequences / next steps" is the authoritative list;
this is the same work with dependencies made explicit.*

- **B1. Real relocation globals.** `__memory_base = 0`, `__table_base = 1`,
  `GOT.mem.__heap_base` from the `dylink.0` section's declared
  `mem_size`/`mem_p2align`, `__stack_pointer` per Emscripten's stack
  placement — confirmed against the module's real values, not guessed.
  Nothing runs until these are right.
- **B2. The virtual filesystem** behind the file-I/O syscalls. **This is
  also the file format** ([ADR-0010](docs/adr/0010-single-portable-file.md)):
  back `open`/`read`/`write`/`stat`/`mkdir` with an in-memory tree that
  serialises to and from a gzipped tar. Doing these as one piece of work
  rather than two is the single biggest leverage point in the project right
  now.
- **B3. The remaining syscalls** — time, memory, and the socket calls that
  the single-connection path still touches. Mostly direct forwards to Linux,
  per ADR-0009; `mmap_js`/`munmap_js` map onto WASM linear-memory growth.
- **B4. Generate the 56 `invoke_*` trampolines** properly (indirect call
  through the WASM table), rather than stubbing.
- **B5. Drive it**: `pgl_set_rw_cbs` to register Crystal callbacks, then
  `pgl_startPGlite` + `PostgresMainLoopOnce` per `README-PGLITE-DEV.md`'s
  documented sequence. **First milestone: `initdb` completes.**
- **B6. First query end to end**, then `schema.sql` applied inside PGlite.
- **B7. Wire-protocol handling.** PGlite's driver speaks the Postgres wire
  protocol over callbacks rather than sockets, so burl needs to encode and
  decode messages itself — `crystal-pg` assumes a socket and will not drop
  in unchanged. Decide early whether to borrow its protocol layer or write
  one; this is easy to discover late and expensive to retrofit.

## C. Backend and data layer

- **C0. Validate the schema against PGlite, not just Postgres.** `schema.sql`
  uses `CREATE EXTENSION lo` and `lo_manage` for attachment cleanup, and
  large objects for attachment storage. **PGlite's extension set and large
  object support need confirming** — if `lo` is unavailable, the attachment
  design in [design 0002](docs/design/0002-schema.md) needs revisiting, and
  it is better to know that before B6 than after. *Do this by inspection now;
  it does not need B to be finished.*
- **C1. Make `backend.cr` real**: open a `.burl` file (or create one), apply
  the schema, expose queries. Shape depends on A1.
- **C2. The traversal interface** — `Notes.reachable(from:, depth:)`,
  `Notes.backlinks(id)` — over `queries.sql`, per
  [ADR-0006](docs/adr/0006-graph-traversal.md)'s "narrow internal interface"
  requirement.
- **C3. Attachment I/O**, gated on A3 and C0.

## D. UI — the build order from [design 0001 §6](docs/design/0001-ui-overview.md)

- **D0. Run a raylib window at all**, on a machine with a display. Nothing
  UI-side has ever been executed. *Independent of B — can proceed in
  parallel, and should.*
- **D1. `packages.burl-ui`** — copy `pglite-embed/`'s shard-vendoring
  pattern into `ui/flake-module.nix`, and pin `raylib-cr` while you're there
  (see gotchas).
- **D2. Outline tree, read-only.** Virtualised, keyboard-navigable. Flagged
  in design 0001 §6 as *the* real risk — raygui has no tree widget. Spike
  this before promising anything else UI-side. Can run against fixture data
  while B is in flight.
- **D3. Tree editing** — create, rename, move, delete, drag-to-reparent,
  with multi-level undo covering structure changes.
- **D4. Text editor pane.** Second-largest widget risk after the tree:
  raygui has no editor, so cursor movement, selection, word wrap, undo,
  clipboard, and hit-testing over wrapped lines are hand-built.
- **D5. Attachments panel** (gated on A3), **D6. Search**, **D7. Links and
  backlinks** over C2, **D8. Markdown rendering, then export.**
- **D9. Icon strategy** — the mockups use emoji placeholders; raylib needs a
  texture atlas, not a font.

## E. Data lifecycle — what makes it trustworthy

- **E1. Autosave.** Not optional under [ADR-0010](docs/adr/0010-single-portable-file.md):
  with an in-memory database and explicit save, unsaved work dies with the
  process. Autosave *is* the durability story now, where the WAL used to be.
- **E2. Save/load performance at realistic sizes.** Whole-file save was
  myBase's known weakness — reviewers reported large databases slow to open
  and save. Measure early with real attachments; flush-on-change (PGlite's
  IndexedDB approach) is the mitigation if it bites.
- **E3. Schema migrations.** `schema.sql` says "applied directly for now —
  no migration tool wired up yet." Settle the approach before the schema
  reaches anyone's real data.
- **E4. Plain-SQL export as the archival format.** ElectricSQL warn a datadir
  dump "may not be compatible with other Postgres versions." A `pglite.wasm`
  upgrade that moves the Postgres major version can strand existing `.burl`
  files, so a `pg_dump`-shaped export is the escape hatch — plus version
  metadata inside the archive so a mismatch is caught on open rather than
  discovered as corruption.
- **E5. Crash and corruption behaviour** — what the user sees, and what
  recovery is offered.

## F. Quality — currently absent entirely

- **F1. Test strategy and first specs.** No `spec/` exists. Priorities: the
  schema/query exercise from this session, automated; the VFS from B2 (a
  filesystem with a serialisation format is exactly what property tests are
  for); and round-tripping a `.burl` file.
- **F2. CI.** The repo is on sr.ht; builds.sr.ht can run `nix flake check`
  plus specs on every push. Without it, "verified this session" decays
  silently.
- **F3. Cross-platform verification.** The flake declares four systems; only
  `x86_64-linux` has ever been built. Verify the others or narrow the
  declaration. Note ADR-0009 adds a `libwasmer` dependency to this question.

## G. Shipping

- **G1. Distribution artifact.** Materially *simpler* under 0009 than under
  0005: no 40–60 MB of per-platform Postgres binaries, no `initdb` at
  install time. Instead: the Crystal binary, raylib, `libwasmer`, and one
  10 MB `pglite.wasm` — the same artifact on every platform.
- **G2. First-run experience** — the empty-state mockup
  ([mockups.html](docs/design/mockups.html) frame 4). Under 0010 this is
  simpler again: there is no cluster to start, just a file to create.
- **G3. Licensing check.** MIT for burl; PostgreSQL (BSD-like), raylib
  (zlib), PGlite and wasmer all need confirming once and recording.
- **G4. `.nyf` import.** [Design 0001 §7](docs/design/0001-ui-overview.md)
  calls it "the difference between a project and a replacement." Under 0010
  it has a natural shape: one file in, one file out. Clean-room format work
  only — do not decompile.

## H. Optional research

- **H1. `db/` native `libpglite`** — the epoll-wakeup root cause is still
  open. Off the critical path; ADR-0009 routes around it rather than
  through it.
- **H2. `haileys/pglite`** — the Rust rewrite using thread-local storage for
  genuine multi-connection in-process embedding. ADR-0009 set it aside as an
  unknown-payoff spike. Worth remembering if B stalls, since it attacks the
  same problem from a different angle.

---

## The shortest path to something usable

Two tracks that can run in parallel, and should:

**Storage:** B1 → B2 → B5 (`initdb` completes) → B6 (schema applied) — with
C0 done first, by inspection, because it is cheap and can invalidate part of
the schema.

**UI:** D0 → D1 → D2 → D3 → D4, against fixture data until storage lands.

They meet at C1. E1 (autosave) joins the critical path the moment real notes
exist, and E3 (migrations) gets harder every day after that.

**B5 is the milestone that de-risks the project.** Until `initdb` completes
inside the WASM instance, ADR-0009 is a bet rather than an architecture. If
it becomes clear it won't get there, reinstating
[0005](docs/adr/0005-embedding-postgres.md)'s server model is the retreat —
and it is much cheaper to take that decision at B5 than after the UI has
been built on top of assumptions B never delivered.

## Gotchas worth knowing before you hit them again

- **`mkShellNoCC` silently leaks to the host toolchain.** A devShell with no
  compiler falls through to the *host's* `/usr/bin/cc`/`ld`, which
  mismatches glibc versions against anything that links a nix-built `.so`.
  Every devShell now uses `pkgs.mkShell`. If you add a component, use
  `mkShell`.
- **Crystal shard vendoring under nix has no established convention.**
  `shards install` needs network access, which a nix build sandbox denies.
  Working pattern: `pkgs.fetchFromGitHub` pinned to the exact commit
  `shards install` resolves to outside the sandbox, copied into
  `lib/<name>/` by hand in `buildPhase`. See `pglite-embed/flake-module.nix`.
- **Nix flakes only see git-tracked files.** `git add` before `nix build` /
  `nix flake check`.
- **`raylib-cr` is not version-pinned.** `ui/shard.yml` says
  `github: sol-vin/raylib-cr` with no version or commit, and no
  `shard.lock` is committed. It currently resolves to a release declaring
  `raylib_version: 6.0`, matching nixpkgs' raylib — but the flake pins
  nixpkgs and nothing pins the shard, so they can drift. A raylib
  binding/library mismatch fails as struct-layout corruption at runtime, not
  as a build error, which compile-only verification cannot catch. Fix in D1.
- **`dumpDataDir()` is not a WASM export.** It is a JavaScript-layer API in
  ElectricSQL's distribution. Hosting the module from Crystal means Crystal
  *is* the filesystem, so burl implements dump/load itself (B2). Don't go
  looking for an export that doesn't exist.
- **`db/` vs `pglite-embed/`**: both touch PGlite, for different reasons.
  `db/` is 19-specific research (SQL/PGQ, native-mode rebase).
  `pglite-embed/` is about the *embedding mechanism* and tracks whatever
  Postgres version ElectricSQL's published WASM build uses. Don't conflate
  them.
