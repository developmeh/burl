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

**Read this before touching storage:** ADR-0009 was accepted on the strength
of what it makes possible, not what had been proven. Its
[Progress section](docs/adr/0009-wasm-embedded-postgres.md#progress) is the
current state and beats the rest of the ADR where they disagree.

**Postgres now runs in-process.** `postgres --check` and then
`postgres --boot` — the real catalog bootstrap — both succeed, driven from
Crystal on a filesystem Crystal owns. `initdb` does not yet finish; it gets
as far as `postgres --single` running the setup SQL.

**ADR-0009 assumed no dynamic linker would be needed, and that assumption is
wrong.** Postgres `dlopen`s WASM side modules during `initdb` itself —
`dict_snowball` from `snowball_create.sql`, then `plpgsql.so` from
`CREATE EXTENSION plpgsql`. Neither is optional; both run for every database
that has ever been created. A loader now exists
(`pglite-embed/src/side_module.cr`) and **successfully loads
`dict_snowball.so`**, so this is no longer an unknown — but it is real work
that 0009 costed at zero, and anyone re-weighing 0009 against
[0005](docs/adr/0005-embedding-postgres.md)'s server model should weigh it
in.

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
  **Nothing in `backend.cr` reads this yet.** It has still never been run
  against PGlite, but C0 is closed: it no longer uses `CREATE EXTENSION`,
  because PGlite cannot load contrib (see below), and the large-object
  cleanup trigger is plpgsql rather than contrib `lo`'s `lo_manage()` —
  re-exercised against PostgreSQL 18.4 after the change.
- `pglite-embed/` — the pinned `pglite.wasm` and `initdb.wasm` instantiate
  via `wasmer-crystal`, complete Emscripten's startup, and **execute real
  Postgres**: `postgres -V`, `postgres --check` twice, and `postgres --boot`
  all succeed. Reproducible via `nix run .#pglite-embed-spike`. **No query
  has been run, and `initdb` does not finish** — see the dynamic-linker note
  above.
- The syscall layer behind them: the file, WASI, memory, time and process
  imports, implemented against the VFS; plus the `invoke_*` trampolines
  (B4) and pipes. Only sockets, `getaddrinfo` and `dlopen` remain
  unimplemented, and the spike prints exactly which of those anything
  reached.
- **The `.burl` file format is real** (`src/burl_file.cr`): gzipped tar of
  the data directory with a metadata member first. It round-trips, and GNU
  tar can list and extract it. ADR-0010 has the layout.
- **68 specs and a `nix flake check` check** (`checks.pglite-embed-spec`) —
  the repo's first automated tests. They cover the VFS, the tar writer, the
  `.burl` round-trip, the `pglite.data` mount against the real 6 MB image,
  and the C0 rule that the extension directory holds only plpgsql.
- `ui/src/ui.cr` compiles and links against nixpkgs' `raylib` — never
  actually run (no display in this environment). Opening a window is
  unverified.

**Still stubs / not started:**

- `backend/src/backend.cr` is a one-line placeholder.
- `initdb` does not complete — see B4a. One narrow gap in symbol resolution.
- No `pgl_set_rw_cbs` / `pgl_startPGlite` / `PostgresMainLoopOnce` driving,
  so no query has been run and the wire protocol (B7) is untouched.
- Sockets, `getaddrinfo` and `dlopen` are still stubs. Nothing has needed
  the sockets; `--single` talks over callbacks, not a socket.
- `packages.burl-ui` doesn't exist — `raylib-cr`'s shard dependency isn't
  vendored for nix yet. `pglite-embed/` already solved this exact problem;
  the pattern just hasn't been copied to `ui/`.
- `db/`'s native-`libpglite` hangs on real client connections — root cause
  isolated to an unfixed epoll-wakeup bug, not resolved. Optional.
- **There is no CI.** There are now specs (`pglite-embed/spec`, wired into
  `nix flake check`), but nothing runs them on push — F2 is still open, and
  `backend/` and `ui/` have no specs at all.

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

- ~~**B1. Real relocation globals.**~~ **Done.** `__memory_base = 1024` (not
  0 — the ADR's original guess was wrong), `__table_base = 1`,
  `__stack_pointer = GOT.mem.__heap_base = 11373728`, all derived from the
  `dylink.0` section by `pglite-embed/src/dylink.cr` rather than hard-coded,
  and asserted against PGlite's own loader constants. The indirect function
  table also had to grow to 7367 entries — see gotchas. Data relocations and
  the module's C constructors both run and the stack comes back balanced.
  Table in [ADR-0009's Progress section](docs/adr/0009-wasm-embedded-postgres.md#progress).
- ~~**B2. The virtual filesystem**~~ **Done.** `src/vfs.cr` — an in-memory
  POSIX-ish filesystem with files, directories, symlinks, pipes, devices and
  descriptors; `src/burl_file.cr` — the `.burl` format over it; specs for
  both. Doing them together was indeed the leverage point: one `VFS` serves
  both WASM modules, which is what makes the initdb↔postgres handoff work at
  all (PGlite's JS has to PROXYFS-mount one module's filesystem into the
  other to achieve the same thing).
- ~~**B3. The remaining syscalls**~~ **Done except sockets and dlopen.**
  `src/syscalls.cr`. `mmap`/`munmap` are a `malloc` from the module's own
  heap with the file's bytes copied in and back, which is what Emscripten
  does too.
- ~~**B4. The 56 `invoke_*` trampolines**~~ **Done**, generically rather than
  per-signature: an indirect call through the table, restoring the stack
  pointer and calling `setThrew` if it unwinds. Not optional — Postgres'
  `PG_TRY`/`PG_CATCH` is setjmp/longjmp, and a stub skips the call silently.
- **B4a. The side-module loader — written, and working for one real module.**
  `src/side_module.cr`. It allocates the side module's static data out of the
  main module's own `malloc`, grows the shared table for its functions, and
  resolves `env.*` against the main module's exports, `GOT.mem.<sym>` to the
  address of an exported global, and `GOT.func.<sym>` to a table slot it puts
  that function in. Then the module's own relocations and constructors.
  `dict_snowball.so` loads: 268,708 bytes of static data, 159 table slots.

  **What stops it, and it is narrow:** `plpgsql.so` imports `env.invoke_vi`.
  The main module *imports* the `invoke_*` trampolines rather than exporting
  them, so "resolve against the main module's exports" finds nothing. The fix
  is a resolution order rather than new machinery — main-module export, then
  burl's own `invoke_*` implementation (`Instance#invoke_indirect`, which
  already exists), then the syscall handlers, then fail. Expect one or two
  more names to surface the same way (`setThrew`, `_emscripten_throw_longjmp`
  are the likely ones).
- **B5. Drive it.** Mostly done and mostly not where it was expected to be.
  `initdb` is a separate WASM module that shells out to `postgres --boot`;
  `src/initdb.cr` bridges the two by replacing initdb's `system`/`popen`/
  `pclose` with host callbacks, exchanging data through two files in the
  shared VFS, and snapshotting/restoring postgres' linear memory around
  every run. `postgres --boot` succeeds. **Remaining: B4a, then
  `pgl_set_rw_cbs` + `pgl_startPGlite` + `PostgresMainLoopOnce` for actual
  queries.**
- **B6. First query end to end**, then `schema.sql` applied inside PGlite.
- **B7. Wire-protocol handling.** PGlite's driver speaks the Postgres wire
  protocol over callbacks rather than sockets, so burl needs to encode and
  decode messages itself — `crystal-pg` assumes a socket and will not drop
  in unchanged. Decide early whether to borrow its protocol layer or write
  one; this is easy to discover late and expensive to retrofit.

## C. Backend and data layer

- ~~**C0. Validate the schema against PGlite, not just Postgres.**~~
  **Done, by inspection of the pinned artifacts.** Large objects survive
  intact — they are core server functionality (`lo_creat`, `lo_unlink`,
  `loread`, `lowrite`, `pg_largeobject_metadata` are all in `pglite.data`),
  so [design 0002](docs/design/0002-schema.md)'s attachment design stands.
  Contrib does not: PGlite's base image ships exactly one extension,
  plpgsql, and every contrib module — `lo` included — is a separate bundle
  whose `.so` is a WASM *side module*, so using one means writing an
  Emscripten dynamic linker. `schema.sql` now has a plpgsql trigger doing
  `lo_manage()`'s job, re-exercised against PostgreSQL 18.4 (repoint,
  delete, cascade-from-note, already-unlinked, shortcut rows, no leaks).
  **The standing rule this sets: no `CREATE EXTENSION` anywhere in burl's
  schema.** Reach for `pg_trgm` or `uuid-ossp` later and this bites again.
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

- **F1. Test strategy and first specs.** Started: `pglite-embed/spec` has 68
  covering the VFS, tar, the `.burl` round-trip and the `pglite.data` mount,
  and `checks.pglite-embed-spec` runs them under `nix flake check`. Still
  missing: the schema/query exercise from this session, automated (it is
  still a hand-run psql script), and anything at all for `backend/` or
  `ui/`.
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

**Storage:** ~~C0~~, ~~B1~~, ~~B2~~, ~~B3~~, ~~B4~~ are done, B4a loads a
real side module, and B5 gets `postgres --boot` to succeed. **Start next by
finishing B4a's symbol resolution** — that is a short, well-understood edit,
and `initdb` completing is immediately behind it. Then B6 (schema applied)
and B7 (wire protocol), which is where queries start.

**UI:** D0 → D1 → D2 → D3 → D4, against fixture data until storage lands.

They meet at C1. E1 (autosave) joins the critical path the moment real notes
exist, and E3 (migrations) gets harder every day after that.

**B5 is the milestone that de-risks the project**, and it is close but not
reached. `postgres --boot` succeeding means the hard parts — memory layout,
syscalls, the two-module handoff — work. What remains is a side-module
loader, which is *known* work rather than an open question, but it is work
ADR-0009 explicitly assumed away.

The retreat is unchanged: reinstating
[0005](docs/adr/0005-embedding-postgres.md)'s server model. It is still much
cheaper to take that decision now than after the UI has been built on top of
it. What has changed is the information available to take it with — the cost
of continuing is now "write a side-module loader", not "find out whether any
of this works at all".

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
- **PGlite's `dist/index.js` is the missing documentation, and it is pinned.**
  `nix build .#pglite-js`. Emscripten's loader for the exact same
  `pglite.wasm`: the values the host has to supply that aren't in the module
  (`GLOBAL_BASE`, `STACK_SIZE`, initial memory and table sizes), the startup
  call order, and a JS implementation of every one of the ~60 syscalls.
  Grep it before guessing at semantics — that is how B1's numbers were
  confirmed rather than guessed, and the ADR's original `__memory_base = 0`
  guess was wrong.
- **The indirect function table needs `__table_base + table_size` entries**,
  not the `initial` the module declares. Its Elem segment is emitted at
  `__table_base`, so a table of exactly the declared size traps at
  instantiation. This stayed hidden while `__table_base` was stubbed at zero:
  one wrong relocation global concealing a second bug.
- **`wasm_tabletype_new` takes ownership of the element type you hand it.**
  Passing `some_existing_tabletype.value_type` (a borrowed pointer into the
  module's own type) makes the new table type free memory the module still
  owns. It surfaces as a bare `free(): invalid pointer` abort with no
  Crystal backtrace, nowhere near the actual cause. Construct a fresh
  `ValueType`. Worth assuming the same of any other `*_new` in the wasm C
  API that takes a non-`const` pointer.
- **`Wasmer::Function#call` cannot express a zero-argument call.** It is
  variadic over `Number` and requires at least one, and the `Native#run`
  fallback wants an `Array(Number)`, which Crystal refuses to construct
  (`can't use Number as generic type argument yet`). `pglite_embed.cr` adds a
  `call_void` that goes straight to `wasm_func_call`.
- **Emscripten's musl uses WASI errno numbering, not Linux's.** `ENOENT` is
  44, and 2 is `EACCES`. Returning Linux numbers makes every missing file
  report "permission denied" — a week-long filesystem-bug hunt waiting to
  happen. `PGlite::Errno` has the table, taken from the pinned `index.js`.
- **wasmer cannot put a host function in a WASM table**: "dynamic functions
  cannot be used in tables or as funcrefs", and every host function its C API
  can build is dynamic. Anything taking a C function pointer — such as
  `pgl_set_popen_fn` — needs the workaround in `src/trampoline.cr`: a
  generated WASM module whose exports forward to host imports.
- **Two lifetime traps in wasmer-crystal, both of which surface far away from
  their cause.** Host `Function` objects must be held for the instance's
  lifetime, because wasmer keeps only raw pointers — a collected one gives
  `Host function '32767' does not exist` at some unrelated later call.
  Functions fetched from `instance.exports` must be memoised, because the
  wrapper's finalizer deletes a pointer the instance owns, giving
  `free(): double free detected in tcache 2`. Both are handled in
  `src/instance.cr`; the pattern is "if wasmer has a raw pointer to it, keep
  the Crystal object".
- **A stubbed `invoke_*` fails silently.** It returns zero *without making
  the call*, so the symptom is a command that produced no output rather than
  an error. Postgres reaches them constantly — `PG_TRY`/`PG_CATCH` is
  setjmp/longjmp.
- **`nix build`/`nix run` of the spike used to need several GB.** The cause
  was `crystal build --release`: Crystal gives LLVM the whole program as a
  single module, and this one is now big enough that optimising it can wedge
  a machine. The `--release` flag is gone; use a plain `crystal build` in the
  devShell while iterating.
- **The spike holds ~320 MiB of WASM memory at rest**, before wasmer's
  compiled code: `pglite.wasm` declares 128 MiB of linear memory and
  `initdb.wasm` 64 MiB, and `Initdb` keeps a **full 128 MiB copy** of
  pglite's memory so each `postgres` run starts pristine. The snapshot is not
  optional — Postgres' process-global state does not reset, and PGlite's JS
  does the same thing — but it doubles the resident cost and it lands on the
  same axis as A3 (attachment ceiling) and E2 (save/load at size). Worth
  revisiting: snapshot only dirty pages, drop it once `initdb` is done (it is
  only needed during bootstrap), or lower the declared initial memory, which
  is an Emscripten default rather than a requirement.
- **`nix run .#pglite-embed-spike` prints which imports were reached but not
  implemented.** That list, not guesswork, is what says where to work next.
  `PGLITE_TRACE=1` turns on a full syscall log.
- **`dumpDataDir()` is not a WASM export.** It is a JavaScript-layer API in
  ElectricSQL's distribution. Hosting the module from Crystal means Crystal
  *is* the filesystem, so burl implements dump/load itself (B2). Don't go
  looking for an export that doesn't exist.
- **`db/` vs `pglite-embed/`**: both touch PGlite, for different reasons.
  `db/` is 19-specific research (SQL/PGQ, native-mode rebase).
  `pglite-embed/` is about the *embedding mechanism* and tracks whatever
  Postgres version ElectricSQL's published WASM build uses. Don't conflate
  them.
