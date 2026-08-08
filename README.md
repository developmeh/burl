# burl

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html) — a
tree/outline-structured personal knowledge base with rich resources (images,
RTF, arbitrary files) attached to nodes, portable storage, and export of the
tree to formatted PDF/HTML. The goal this time is to get the DB design right.

Monorepo, one nix flake, four components:

| Path | What it is | Stack |
|------|-----------|-------|
| [`db/`](db/README.md) | PostgreSQL 19 / SQL-PGQ / native-`libpglite` research — kept as an option, not the shipping path | C (Postgres fork) |
| `backend/` | Service talking to Postgres | Crystal |
| `ui/` | Native desktop UI | Crystal + [raylib](https://www.raylib.com/) |
| `pglite-embed/` | Spike: genuinely embedded Postgres via PGlite's WASM build | Crystal + [wasmer](https://wasmer.io/) |

`backend/` and `ui/` are currently stubs — see [`HANDOFF.md`](HANDOFF.md) for
where things stand and what's next. Burl currently ships on **PostgreSQL 18**
(nixpkgs' `postgresql`, an app-managed server —
[0008](docs/adr/0008-ship-on-postgresql-18.md)/[0005](docs/adr/0005-embedding-postgres.md)),
with `pglite-embed/` spiking a genuinely embedded alternative
([0009](docs/adr/0009-wasm-embedded-postgres.md), still Proposed — real WASM
instantiation is verified, running an actual query isn't yet). `db/` is a
separate, further-along research track — a verified rebase of PGlite's
Postgres fork onto 19, its SQL/PGQ findings, and a native-`libpglite`
investigation — kept around as an option, not wired into the shipping build.

## Why decisions were made the way they were

[`docs/adr/`](docs/adr/) holds the architecture decision records — the
monorepo/flake-parts layout, why both backend and UI ended up in Crystal, why
the UI is raylib rather than web-based or Rust-native, why the storage engine
is PostgreSQL rather than an embedded Datalog engine, how Postgres gets
embedded (or might, via WASM), why graph traversal uses recursive CTEs
instead of SQL/PGQ, and why burl ships on PostgreSQL 18 rather than the 19
beta `db/` is built against.

[`docs/design/`](docs/design/) holds longer design documents that elaborate on
those decisions — [the UI overview](docs/design/0001-ui-overview.md), which
documents the original myBase interface and translates it into what burl
should build, [UI patterns](docs/design/0003-ui-patterns.md), grounding that
in IA/interaction-design literature with a companion
[HTML mockup](docs/design/mockups.html) drawn only in what raygui can
actually render, and [the schema](docs/design/0002-schema.md).

## Quick start

    nix develop                 # everything: db build deps + crystal + shards + raylib + wasmer
    nix develop .#db            # just the PG19/PGlite build toolchain
    nix develop .#backend       # just crystal + shards + postgresql
    nix develop .#ui            # crystal + shards + raylib, linker pointed at nixpkgs raylib
    nix develop .#pglite-embed  # crystal + shards + wasmer + wabt

    nix build .#burl-backend         # builds the (currently stub) backend binary
    nix run .#pglite-embed-spike     # instantiates the real pglite.wasm — see ADR-0009

    cd db && ./setup.sh --demo   # PG19 + SQL/PGQ demo — see db/README.md
