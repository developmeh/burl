# Architecture decision records

| ADR | Title | Status |
|-----|-------|--------|
| [0001](0001-monorepo-nix-flake-parts.md) | Monorepo layout with a flake-parts nix flake | Accepted |
| [0002](0002-crystal-for-backend-and-ui.md) | Crystal for both backend and UI | Accepted |
| [0003](0003-ui-crystal-raylib.md) | Native desktop UI: Crystal + raylib-cr | Accepted |
| [0004](0004-postgres-as-the-storage-engine.md) | PostgreSQL as the storage engine | Accepted — in-process framing superseded by 0009 |
| [0005](0005-embedding-postgres.md) | Embedding Postgres: an app-managed server | Superseded by 0009/0010 — kept as fallback |
| [0006](0006-graph-traversal.md) | Graph traversal: recursive CTEs, not SQL/PGQ | Accepted |
| [0007](0007-pin-pg19-source-via-nix.md) | Pin the PG19 source via nix `fetchgit`, not a git submodule | Accepted (`db/` research track) |
| [0008](0008-ship-on-postgresql-18.md) | Ship on PostgreSQL 18 (latest stable), not 19 | Superseded by 0009 |
| [0009](0009-wasm-embedded-postgres.md) | WASM-hosted PGlite for genuinely embedded Postgres | **Accepted** |
| [0010](0010-single-portable-file.md) | One database is one portable file | **Accepted** |

Design documents that elaborate on these decisions live in
[`../design/`](../design/); the note/link/attachment schema itself is
[`0002`](../design/0002-schema.md).

## Where the storage decision landed

0004 → 0005 → 0008 → 0009 → 0010 is one argument, not five. Postgres was
chosen (0004); Postgres has no in-process mode, so a bundled server was the
plan (0005); the version pin moved from 19 to 18 when 19 bought nothing
(0008); then hosting ElectricSQL's WASM build turned out to make in-process
Postgres real after all (0009), which in turn makes one-database-one-file
possible (0010) — the myBase property burl exists to reproduce.

0005 stays live as the fallback. 0009 was accepted on what it makes possible,
not on what had been proven; its
[Progress](0009-wasm-embedded-postgres.md#progress) section is the real
state. Postgres now executes in-process — `postgres --check` and
`postgres --boot`, the catalog bootstrap, both succeed — on a filesystem
Crystal owns, which is also 0010's file format and now round-trips.

`initdb` still does not finish. Postgres loads WASM **side modules** during
`initdb` itself, so a dynamic linker is required after all — 0009 explicitly
assumed one would not be. A loader now exists and loads `dict_snowball.so`;
what remains is one symbol-resolution rule for the next module it reaches.
The cost 0009 counted at zero is therefore real but bounded, and anyone
re-weighing 0009 against 0005's server model should count it, along with the
~320 MiB the runtime holds at rest.

## Decisions still unrecorded

- **Backend/UI process boundary** — separate service with an API, or the
  data layer linked into the UI as a Crystal library. With 0009 the database
  is in-process, which weighs heavily toward a library. Blocks the web
  framework question; see `HANDOFF.md` track A.
- **Attachment size ceiling** — 0010 keeps the whole database resident in
  memory, attachments included. Either burl accepts a practical ceiling or
  large files move outside the archive, compromising the single-file
  property. Settle before the attachment UI is built.
- **Crystal shard vendoring under nix** — still no *established* nixpkgs
  convention, but `pglite-embed/flake-module.nix` has a working pattern
  (`fetchFromGitHub` pinned to the exact commit `shards` resolves to, copied
  into `lib/<name>/` by hand in `buildPhase`) that `packages.burl-ui`
  (raylib-cr) hasn't adopted yet.
