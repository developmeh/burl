# Handoff — 2026-08-08

## What happened this session

Started as "create a sr.ht repo for the pg19 research." Turned into: that
research becomes the seed of a bigger project, a personal FOSS successor to
myBase. Repo renamed `pg19` → **burl** (sr.ht: `~ninjapanzer/burl`, public),
restructured into a monorepo, and the backend/UI stack got picked and
scaffolded.

Decisions, in order, are recorded as ADRs — read these before changing the
shape of the project:

- [`docs/adr/0001`](docs/adr/0001-monorepo-nix-flake-parts.md) — monorepo,
  one root flake, flake-parts, one `flake-module.nix` per component.
- [`docs/adr/0002`](docs/adr/0002-crystal-for-backend-and-ui.md) — Crystal
  for both backend and UI (started as Rust backend + Rust-GUI UI, converged
  to all-Crystal once raylib's Crystal binding removed the GUI blocker).
- [`docs/adr/0003`](docs/adr/0003-ui-crystal-raylib.md) — UI is
  Crystal + `raylib-cr` + `raygui`, after Tauri, egui/iced, and raw Vulkan
  were each considered and set aside. Also documents two nix/raylib
  integration bugs found and fixed this session (host-toolchain leakage in
  the `ui` devShell, and avoiding `raylib-cr`'s non-nix install script).
- [`docs/adr/0004`](docs/adr/0004-postgres-as-the-storage-engine.md),
  [`0005`](docs/adr/0005-embedding-postgres.md),
  [`0006`](docs/adr/0006-graph-traversal.md) — storage engine, the
  embedded-server model, and recursive-CTE graph traversal.
- [`docs/adr/0007`](docs/adr/0007-pin-pg19-source-via-nix.md) — `db/`'s
  PostgreSQL source is now fetched via `nix build .#pg19-src`, pinned to an
  exact commit, not cloned by `setup.sh` itself.
- [`docs/adr/0008`](docs/adr/0008-ship-on-postgresql-18.md) — burl ships on
  **PostgreSQL 18** (nixpkgs' `postgresql`, in nixpkgs already, no beta
  churn), not 19. `db/` is unaffected — it stays exactly as it is, as
  research and an option, not the shipping path. Triggered by exactly the
  condition [0006](docs/adr/0006-graph-traversal.md) predicted: the native
  `libpglite` driver didn't materialize quickly, and nothing burl needs is
  19-specific.
- [`docs/adr/0009`](docs/adr/0009-wasm-embedded-postgres.md) — **Proposed**,
  not yet accepted. A second look at genuinely embedded Postgres, this time
  via ElectricSQL's real, shipped WASM build hosted in-process through
  `wasmer-crystal`, instead of trying to fix the native (non-WASM) build's
  epoll bug. Real instantiation of the real 10 MB `pglite.wasm` is verified;
  running an actual query is not. Doesn't replace ADR-0005/0008 yet.

## Current state

Verified working this session:

- `nix flake check` passes; `nix flake show` lists `devShells.{db,backend,ui,default}`
  and `packages.burl-backend` for `x86_64-linux`.
- `nix build .#burl-backend` builds and runs (`backend/src/backend.cr` is a
  one-line stub).
- `nix develop .#ui` → `shards install` → `crystal build src/ui.cr` compiles
  and links cleanly against nixpkgs' `raylib`.
- `nix develop .#backend` and the packaged `burl-backend` both have
  PostgreSQL 18 on `PATH` (nixpkgs' `postgresql`, wrapped in via
  `makeWrapper` for the package) — `backend.cr` doesn't shell out to it yet,
  but the wiring is verified.
- **The note/link/attachment schema exists and is tested, not just
  written.** `backend/db/schema.sql` (DDL) + `backend/db/queries.sql`
  (the ADR-0006 traversal interface, worked examples) + rationale in
  [`docs/design/0002-schema.md`](docs/design/0002-schema.md), which resolves
  the two open questions [0001](docs/design/0001-ui-overview.md) left
  pending. Applied to a real scratch PostgreSQL 18 cluster and exercised end
  to end: tree subtree/ancestor/cycle-check queries, `ref`/`tag`/`symlink`
  links (backlinks, tag membership, symlink-as-virtual-child), self-link
  rejection, the `updated_at` trigger, weighted full-text search, regex
  search, and attachments — both `embedded` (large object via `lo_import`/
  `lo_get`, with `lo_manage()` confirmed to actually delete the large object
  when its row is deleted, not just the row) and `shortcut`. Every behavior
  checked against real output, not assumed from the DDL reading correctly.
- **`pglite-embed/` — real WASM instantiation of PGlite, reproducibly, via
  nix.** `pglite-embed/src/pglite_embed.cr` loads the real, pinned
  `pglite.wasm` (10.1 MB, ElectricSQL's actual shipped artifact, fetched by
  content hash — no `emsdk`), auto-generates type-correct stubs for all 135
  of its imports by enumerating them programmatically (not hand-transcribed),
  and successfully instantiates it via `wasmer-crystal`. `nix build
  .#pglite-embed-spike` reproduces this from a clean build, not just a local
  run — also had to solve Crystal shard vendoring under nix to get there
  (`fetchFromGitHub` pinned to the exact commit, copied into `lib/` by hand,
  since `shards install` needs network access a nix sandbox denies). See
  [ADR-0009](docs/adr/0009-wasm-embedded-postgres.md) for what this does and
  doesn't prove — instantiation, not execution.

Not verified / not done:

- The `ui` binary was never actually **run** — no display in this
  environment. Compiling/linking is confirmed, opening a window isn't.
- No `packages.burl-ui` — packaging the `raylib-cr` shard dependency
  reproducibly is still unsolved, though `pglite-embed/flake-module.nix` now
  has a working pattern for exactly this problem (`fetchFromGitHub` pinned
  to the commit `shards install` resolves to outside the sandbox, vendored
  into `lib/<name>/` in `buildPhase`) — just not applied to `ui/` yet. Still
  no *established* nixpkgs convention (no `cargoLock`/`buildGoModule`
  equivalent), so each shard dependency needs this done by hand.
- Backend web framework unpicked (Kemal / Lucky / Amber / raw
  `HTTP::Server`).
- **`--native` mode (the real `libpglite` question) was pushed on this
  session and got further than before, but isn't solved.** Found and fixed
  two build bugs that were blocking it outright (`pglitec.c` missing
  `<stdlib.h>`; that fix's `-include` flags leaking into `./configure`'s own
  CFLAGS and silently disabling `--export-dynamic`, which broke `initdb`
  itself via `dict_snowball.so` failing to load — see
  `db/REBASE-NOTES.md`). With those fixed, `initdb` and server startup both
  succeed, and a real `psql` connection was traced end to end with
  `strace -f`: the postmaster forks a backend correctly, the backend's first
  non-blocking read of the client socket legitimately races the client's
  write (normal), it re-arms `epoll` for `EPOLLIN` — and then never wakes up
  for the data that arrives, only for the client eventually disconnecting.
  Confirmed genuinely server-side, not a client artifact: reproduced with a
  completely independent, unpatched `psql` (nixpkgs' postgresql 18.4), with
  a stock-client-vs-stock-server control test to validate the methodology —
  and reproduces identically with no `strace` attached at all, ruling out
  tracer-timing effects too. Root cause of the epoll-never-wakes behavior is
  still unfound. This isn't blocking anything now that burl ships on 18
  ([0008](docs/adr/0008-ship-on-postgresql-18.md)) — `db/` stays research.
  Full syscall trace in `db/REBASE-NOTES.md`.
- Nothing yet reads `backend/db/schema.sql` at runtime — no migration
  tool wired up, `backend.cr` doesn't `initdb`/apply it/connect. The schema
  is designed and tested standalone; hooking it into the actual backend
  process is still ahead. (`db/sql/kb_demo.sql`/`kb_supported.sql` are the
  *prior* session's SQL/PGQ-era exploratory schema, now superseded by
  `backend/db/schema.sql` — left in place since `db/` is research, not
  rewritten.)

## Suggested next steps

1. Pick the backend web framework (blocks writing real `backend/` code that
   actually connects to Postgres, applies `schema.sql`, and serves the
   traversal queries in `queries.sql` — Kemal / Lucky / Amber / raw
   `HTTP::Server`, or the in-process-library question
   [0001](docs/design/0001-ui-overview.md) §7 still flags, which needs its
   own ADR).
2. Pick a Crystal Postgres client (ADR-0005 named `crystal-pg`; confirm
   that's still the pick) and wire `backend.cr` to actually `initdb`/start/
   apply `schema.sql` per ADR-0005's app-managed-server model.
3. Apply `pglite-embed/`'s shard-vendoring pattern to `ui/flake-module.nix`
   so `packages.burl-ui` actually builds (currently devShell-only).
4. Actually run `ui/src/ui.cr` on a machine with a display to confirm the
   raylib window opens.
5. `db/`'s native-`libpglite` epoll hang is fully isolated (server-side,
   not client, not `strace`) but still unsolved — optional follow-up, not
   on burl's critical path anymore. `db/REBASE-NOTES.md` has the full trace
   for whoever picks it up.
6. If continuing `pglite-embed/`: real relocation globals (not zero),
   real syscall implementations behind the stubs, real `invoke_*`
   trampolines, then attempt the actual `pgl_startPGlite` /
   `PostgresMainLoopOnce` driving sequence. ADR-0009 has the concrete list.
