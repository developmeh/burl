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

## Current state

Verified working this session:

- `nix flake check` passes; `nix flake show` lists `devShells.{db,backend,ui,default}`
  and `packages.burl-backend` for `x86_64-linux`.
- `nix build .#burl-backend` builds and runs (`backend/src/backend.cr` is a
  one-line stub).
- `nix develop .#ui` → `shards install` → `crystal build src/ui.cr` compiles
  and links cleanly against nixpkgs' `raylib`.

Not verified / not done:

- The `ui` binary was never actually **run** — no display in this
  environment. Compiling/linking is confirmed, opening a window isn't.
- No `packages.burl-ui` — packaging the `raylib-cr` shard dependency
  reproducibly (vs. the devShell's approach of just pointing the linker at
  nixpkgs' raylib) is unsolved. Same open question applies to `backend/`
  the moment it gains a real shard dependency: there's no established
  nixpkgs convention for Crystal shard vendoring (no `cargoLock`/
  `buildGoModule`-equivalent), so this needs its own research pass.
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
- **The actual point of the project — the improved DB schema/design for
  notes+links+attachments — hasn't started.** Everything above is
  scaffolding. `db/sql/kb_demo.sql` and `db/sql/kb_supported.sql` are the
  prior session's exploratory schema/queries, not a real design.

## Suggested next steps

1. Pick the backend web framework (blocks writing real `backend/` code);
   wire nixpkgs' `postgresql` (18) into whichever `flake-module.nix` ends up
   owning the app-managed server, per
   [0008](docs/adr/0008-ship-on-postgresql-18.md) — not yet done, only
   decided.
2. Design the actual node/link/attachment schema — recursive CTEs for
   variable-length traversal (`GRAPH_TABLE` isn't used regardless of
   version; see [0006](docs/adr/0006-graph-traversal.md)).
3. Resolve Crystal shard vendoring for nix (`packages.burl-ui`,
   `packages.burl-backend` once it has deps) — worth a short research spike
   before it blocks a real build.
4. Actually run `ui/src/ui.cr` on a machine with a display to confirm the
   raylib window opens.
5. `db/`'s native-`libpglite` epoll hang is fully isolated (server-side,
   not client, not `strace`) but still unsolved — optional follow-up, not
   on burl's critical path anymore. `db/REBASE-NOTES.md` has the full trace
   for whoever picks it up.
