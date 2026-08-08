# 0008. Ship on PostgreSQL 18 (latest stable), not 19

## Status

Accepted — 2026-08-08. Superseded the version pin in
[0005](0005-embedding-postgres.md) ("Bundle a stock PostgreSQL 19 server").

**Superseded — 2026-08-08 by [0009](0009-wasm-embedded-postgres.md).** Burl
no longer bundles a Postgres server of any version; it hosts ElectricSQL's
published `pglite.wasm`, so the Postgres major version is whatever that
artifact tracks (currently 17.x via `@electric-sql/pglite@0.5.4`) and is
pinned by content hash rather than chosen. The reasoning below — that 19
bought burl nothing and cost packaging pain — is what made abandoning the
19 pin easy, and still holds. This ADR remains live if the server model is
ever reinstated per 0005.

## Context

[0005](0005-embedding-postgres.md) picked "bundle a stock PostgreSQL 19
server," and [0006](0006-graph-traversal.md) already flagged the exact
condition under which that should be revisited: *"if the PG19 packaging
work... proves painful while 19 is still beta, shipping on 18 and
upgrading later is a legitimate fallback — the schema and queries would be
unchanged."*

Two things converged on that condition today:

- **PostgreSQL 19 is still beta** (Beta 2 as of this session), and isn't in
  nixpkgs — packaging it means an overlay or a source build, indefinitely,
  until it reaches GA on nixpkgs' own schedule.
- **The one 19-specific feature burl might have used, doesn't help.**
  [0006](0006-graph-traversal.md) already found SQL/PGQ can't do
  variable-length traversal, so burl was never going to use it regardless of
  version. And native `libpglite` — the other place 19 mattered, since
  `db/`'s research was pinned to 19 — was pushed on hard this session
  (`db/REBASE-NOTES.md`): two real build bugs fixed, `initdb` and startup
  now work, and the "client connections hang" claim was narrowed to an exact
  syscall (a forked backend's `epoll_wait` never wakes for incoming client
  data, confirmed with an independent unpatched client and a control test to
  rule out tooling artifacts). But the actual root cause is still open, and
  nothing about it is 19-specific work anyway — a native driver would need
  writing regardless of which Postgres major version it targets.

So there is no remaining reason to carry the packaging cost and the beta
churn of 19 for burl's shipping database. Nothing in the schema or query
layer depends on a 19-only feature.

## Decision

Burl bundles and ships **PostgreSQL 18**, nixpkgs' `postgresql` package
(currently 18.4) — the latest stable major release, functionally Postgres's
"LTS" even though the project doesn't use that term (each major release gets
~5 years of support).

`db/` — the PG19 rebase, the SQL/PGQ findings, and the native-`libpglite`
investigation — is kept as-is, unchanged, explicitly as research and an
option, not touched by this decision. If PG19 reaches GA and a native
`libpglite` driver ever gets built (browser/WASM target, or someone finishes
the epoll investigation), revisit then. Nothing about today's pivot makes
that work less valid; it just isn't on burl's critical path.

## Consequences

- `db/flake-module.nix`'s `pg19-src` stays exactly as it is — it serves
  `db/`'s research, which is unaffected.
- Whatever wires Postgres into `backend/`'s flake module should use
  nixpkgs' `postgresql` directly — no overlay, no source build, no version
  pin to chase against a moving beta target.
- [0005](0005-embedding-postgres.md)'s "Postgres 19 is not in nixpkgs yet"
  consequence is now moot for the shipping path; that ADR's body is left
  as the historical record rather than edited, per ADR convention.
- If burl ever wants a browser/WASM build, `db/`'s PG19-based PGlite work is
  the starting point for that, separately from whatever major version the
  desktop build ships.
