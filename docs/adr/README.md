# Architecture decision records

| ADR | Title | Status |
|-----|-------|--------|
| [0001](0001-monorepo-nix-flake-parts.md) | Monorepo layout with a flake-parts nix flake | Accepted |
| [0002](0002-crystal-for-backend-and-ui.md) | Crystal for both backend and UI | Accepted |
| [0003](0003-ui-crystal-raylib.md) | Native desktop UI: Crystal + raylib-cr | Accepted |
| [0004](0004-postgres-as-the-storage-engine.md) | PostgreSQL as the storage engine | Accepted |
| [0005](0005-embedding-postgres.md) | Embedding Postgres: an app-managed server | Accepted |
| [0006](0006-graph-traversal.md) | Graph traversal: recursive CTEs, not SQL/PGQ | Accepted |
| [0007](0007-pin-pg19-source-via-nix.md) | Pin the PG19 source via nix `fetchgit`, not a git submodule | Accepted |
| [0008](0008-ship-on-postgresql-18.md) | Ship on PostgreSQL 18 (latest stable), not 19 | Accepted |

Design documents that elaborate on these decisions live in
[`../design/`](../design/).

## Decisions still unrecorded

- **Backend/UI process boundary** — separate service with an API, or the
  data layer linked into the UI as a Crystal library. Blocks the web
  framework choice; see `HANDOFF.md`.
- **Crystal shard vendoring under nix** — no established nixpkgs convention,
  and it blocks `packages.burl-ui` and any `backend/` package with real
  dependencies.
- **Note/link/attachment schema** — the actual point of the project.
