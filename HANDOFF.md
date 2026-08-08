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

## Current architecture (the state now, not the history of how we got here)

| Axis | Decision | ADR |
|------|----------|-----|
| Repo layout | Monorepo, one root nix flake, flake-parts, one `flake-module.nix` per component | [0001](docs/adr/0001-monorepo-nix-flake-parts.md) |
| Backend + UI language | Crystal, both | [0002](docs/adr/0002-crystal-for-backend-and-ui.md) |
| UI toolkit | `raylib-cr` + `raygui`, native desktop, no webview | [0003](docs/adr/0003-ui-crystal-raylib.md) |
| DB engine | PostgreSQL (not SQLite, not Datalog) | [0004](docs/adr/0004-postgres-as-the-storage-engine.md) |
| DB embedding | **App-managed server** (bundle Postgres, private postmaster on a Unix socket) — this is the current shipping path | [0005](docs/adr/0005-embedding-postgres.md) |
| DB version | **PostgreSQL 18** (nixpkgs' `postgresql`, latest stable) — not the 19 beta `db/` researches | [0008](docs/adr/0008-ship-on-postgresql-18.md) |
| Graph traversal | Recursive CTEs, not `GRAPH_TABLE`/SQL-PGQ | [0006](docs/adr/0006-graph-traversal.md) |
| DB embedding, take 2 | **Proposed, not decided** — WASM-hosted PGlite spike, real instantiation verified, execution not yet attempted | [0009](docs/adr/0009-wasm-embedded-postgres.md) |

Full index with status: [`docs/adr/README.md`](docs/adr/README.md). Design
docs that elaborate (not just decide): [`0001-ui-overview.md`](docs/design/0001-ui-overview.md)
(what to build, in what order) and [`0002-schema.md`](docs/design/0002-schema.md)
(the note/link/attachment schema's rationale).

**`db/` is a separate research track**, not the shipping path: PG19 rebase
of PGlite's patchset, SQL/PGQ findings, and a native-`libpglite` epoll-bug
investigation. Kept because it's real, cheap-to-maintain work, not because
burl depends on it. Don't confuse it with `pglite-embed/`, which is a
*different* PGlite integration attempt (WASM-hosted, not native).

## What's real vs what's a stub

**Built and verified this session** (each of these was actually run, not
just written — see the commit history / `db/REBASE-NOTES.md` for the
verification detail):

- The flake: `nix flake check` passes; every component's devShell and
  package builds.
- `backend/db/schema.sql` + `queries.sql` — the real note/link/attachment
  schema, applied to a scratch PostgreSQL 18 cluster and exercised
  end to end (tree traversal, cycle detection, all three link kinds,
  full-text search, both attachment kinds including large-object cleanup).
  **Nothing in `backend.cr` reads this yet.**
- `pglite-embed/` — real, pinned `pglite.wasm` (ElectricSQL's actual
  shipped artifact) instantiates via `wasmer-crystal`, reproducibly via
  `nix build .#pglite-embed-spike`. Instantiation only — no query has been
  run.
- `ui/src/ui.cr` compiles and links against nixpkgs' `raylib` — never
  actually run (no display in this environment). Opening a window is
  unverified.
- `nix develop .#backend` and `packages.burl-backend` both have PostgreSQL
  18 on `PATH` — `backend.cr` doesn't shell out to it yet.

**Still stubs / not started:**

- `backend/src/backend.cr` is a one-line placeholder. No web framework
  picked (Kemal / Lucky / Amber / raw `HTTP::Server`), no Postgres client
  picked (ADR-0005 named `crystal-pg`, unconfirmed), no code that
  `initdb`s/applies `schema.sql`/connects/serves anything.
- `packages.burl-ui` doesn't build — `raylib-cr`'s shard dependency isn't
  vendored for nix yet. `pglite-embed/` solved this exact problem
  (`fetchFromGitHub` pinned to the commit `shards` resolves to, vendored
  into `lib/` by hand, since `shards install` needs network access a nix
  build sandbox denies) — the pattern just hasn't been copied to `ui/` yet.
- `pglite-embed/` doesn't run Postgres, only instantiates the WASM module.
  Real relocation globals, real syscalls behind the 60-ish stubs, real
  `invoke_*` trampolines, and the actual `pgl_startPGlite`/
  `PostgresMainLoopOnce` driving sequence are all unwritten. ADR-0009 has
  the concrete list.
- `db/`'s native-`libpglite` hangs on real client connections — root
  cause fully isolated to an unfixed epoll-wakeup bug (not client, not
  `strace`), not resolved. Not on burl's critical path; optional.

## Immediate next steps, roughly in order

1. **Decide the backend/UI process boundary** — separate service with an
   API, or the data layer linked into the UI as a Crystal library
   ([0001 §7](docs/design/0001-ui-overview.md)). This blocks the web
   framework choice and needs its own ADR.
2. **Make `backend.cr` real**: pick the Postgres client, `initdb`/start a
   private postmaster per ADR-0005, apply `schema.sql`, expose the
   `queries.sql` traversal interface.
3. **Unblock `packages.burl-ui`**: copy `pglite-embed/`'s shard-vendoring
   pattern into `ui/flake-module.nix`.
4. **Run the UI for real** on a machine with a display — the outline tree
   is flagged in [0001 §6](docs/design/0001-ui-overview.md) as the real
   risk to spike before anything else UI-side is promised.
5. **If continuing `pglite-embed/`**: it's genuinely optional, not blocking
   the app-managed-server path already working. Only pick this up if
   embedding (vs. a managed server process) actually matters enough to
   justify the remaining work in ADR-0009.

## Gotchas worth knowing before you hit them again

- **`mkShellNoCC` silently leaks to the host toolchain.** Found and fixed
  three times this session (`ui/`, `backend/`, and it would've recurred in
  `pglite-embed/` if not applied preemptively): a devShell with no compiler
  falls through to the *host's* `/usr/bin/cc`/`ld`, which mismatches glibc
  versions against anything that links a nix-built `.so`. Every devShell
  that links a C library now uses `pkgs.mkShell`, not `mkShellNoCC`. If you
  add a new one that links against something, use `mkShell`.
- **Crystal shard vendoring under nix has no established convention.**
  `shards install` needs network access, which a nix build sandbox denies.
  Working pattern (not an official nixpkgs idiom, just what worked):
  `pkgs.fetchFromGitHub` pinned to the exact commit `shards install`
  resolves to outside the sandbox, copied into `lib/<name>/` by hand in
  `buildPhase`. See `pglite-embed/flake-module.nix`.
- **Nix flakes only see git-tracked files.** `git add` before `nix build`/
  `nix flake check` will pick up new files — a recurring surprise when
  scaffolding.
- **`db/` vs `pglite-embed/`**: both touch PGlite, for different reasons.
  `db/` is 19-specific research (SQL/PGQ, native-mode rebase). `pglite-embed/`
  is version-agnostic (whatever Postgres version ElectricSQL's published
  WASM build tracks) and is about the *embedding mechanism*, not the SQL
  features. Don't conflate them.
