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
- `db/` has no nix package, only a devShell with its build deps
  (`setup.sh` still clones/patches/builds Postgres itself, outside the nix
  store — see `db/README.md`).
- Backend web framework unpicked (Kemal / Lucky / Amber / raw
  `HTTP::Server`).
- **The actual point of the project — the improved DB schema/design for
  notes+links+attachments — hasn't started.** Everything above is
  scaffolding. `db/sql/kb_demo.sql` and `db/sql/kb_supported.sql` are the
  prior session's exploratory schema/queries, not a real design.

## Suggested next steps

1. Pick the backend web framework (blocks writing real `backend/` code).
2. Design the actual node/link/attachment schema against the SQL/PGQ
   findings in `db/REBASE-NOTES.md` — recursive CTEs for variable-length
   traversal, not `GRAPH_TABLE` quantifiers (PG19 doesn't support them).
3. Resolve Crystal shard vendoring for nix (`packages.burl-ui`,
   `packages.burl-backend` once it has deps) — worth a short research spike
   before it blocks a real build.
4. Actually run `ui/src/ui.cr` on a machine with a display to confirm the
   raylib window opens.
