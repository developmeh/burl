# Architecture decision records

| ADR | Title | Status |
|-----|-------|--------|
| [0001](0001-monorepo-nix-flake-parts.md) | Monorepo layout with a flake-parts nix flake | Accepted |
| [0002](0002-crystal-for-backend-and-ui.md) | Crystal for both backend and UI | Accepted |
| [0003](0003-ui-crystal-raylib.md) | Native desktop UI: Crystal + raylib-cr | Accepted |
| [0004](0004-postgres-as-the-storage-engine.md) | PostgreSQL as the storage engine | Superseded by 0011 |
| [0005](0005-embedding-postgres.md) | Embedding Postgres: an app-managed server | Superseded by 0009/0010/0011 — kept as historical record |
| [0006](0006-graph-traversal.md) | Graph traversal: recursive CTEs, not SQL/PGQ | Accepted — reaffirmed for SQLite by 0011 |
| [0007](0007-pin-pg19-source-via-nix.md) | Pin the PG19 source via nix `fetchgit`, not a git submodule | Accepted (`db/` research track) |
| [0008](0008-ship-on-postgresql-18.md) | Ship on PostgreSQL 18 (latest stable), not 19 | Superseded by 0009 (and 0009 in turn by 0011) |
| [0009](0009-wasm-embedded-postgres.md) | WASM-hosted PGlite for genuinely embedded Postgres | Superseded by 0011 — kept as research record |
| [0010](0010-single-portable-file.md) | One database is one portable file | Superseded by 0011 — goal carried forward, mechanism changed |
| [0011](0011-sqlite-lean-tail-polyglot.md) | SQLite + lean-tail ZIP polyglot as storage engine and file format | **Accepted** |

Design documents that elaborate on these decisions live in
[`../design/`](../design/); the note/link/attachment schema itself is
[`0002`](../design/0002-schema.md).

## Where the storage decision landed

0004 → 0005 → 0008 → 0009 → 0010 → 0011 is one argument, not six. Postgres
was chosen (0004); Postgres has no in-process mode, so a bundled server was
the plan (0005); the version pin moved from 19 to 18 when 19 bought nothing
(0008); then hosting ElectricSQL's WASM build turned out to make in-process
Postgres real after all (0009), which in turn made one-database-one-file
possible (0010) — the myBase property burl exists to reproduce. Then, the
same day, finishing 0009's execution work (not abandoning it — B4a's dynamic
linker got built, and Postgres genuinely ran) surfaced the actual verdict:
the wasmer host-call boundary makes Postgres's own setup SQL take 10+
minutes where native Postgres or browser PGlite take seconds, confirmed
structural (not Crystal codegen) by an `-O2` build. That is what moved
storage to SQLite (0011) — a real engine survey, not a change of heart, and
one that kept 0010's *goal* (one portable file) while changing the
mechanism (a SQLite database with a derived ZIP tail, not a datadir
snapshot) and 0006's traversal approach (recursive CTEs) unchanged in
spirit.

0005 and 0009 are kept as historical/research record, not as a live
fallback — 0011 is where the project actually landed. Their
[Progress](0009-wasm-embedded-postgres.md#progress) sections and
`HANDOFF.md`'s WASM session log are the detailed evidence trail: B4a
(the Emscripten dynamic linker) finished, `dict_snowball.so` and
`plpgsql.so` both load, four real C-heap leaks got fixed along the way, and
none of that work is wasted even though the ADR it served isn't the
shipping decision — `pglite-embed/` stays in the tree, specs green,
demoted out of the critical path alongside `db/`.

## Decisions still unrecorded

- **Backend/UI process boundary** — separate service with an API, or the
  data layer linked into the UI as a Crystal library. With 0011 the database
  is a linked C library (SQLite), which weighs even more heavily toward a
  library than 0009's in-process WASM Postgres did. Blocks the web
  framework question; see `HANDOFF.md` track A.
- **Crystal shard vendoring under nix** — still no *established* nixpkgs
  convention, but `pglite-embed/flake-module.nix` has a working pattern
  (`fetchFromGitHub` pinned to the exact commit `shards` resolves to, copied
  into `lib/<name>/` by hand in `buildPhase`) that neither `packages.burl-ui`
  (raylib-cr) nor the still-unwired `crystal-sqlite3` (0011) has adopted yet.
