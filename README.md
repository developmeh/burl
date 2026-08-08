# burl

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html) — a
tree/outline-structured personal knowledge base with rich resources (images,
RTF, arbitrary files) attached to nodes, portable storage, and export of the
tree to formatted PDF/HTML. The goal this time is to get the DB design right.

Monorepo, one nix flake, three components:

| Path | What it is | Stack |
|------|-----------|-------|
| [`db/`](db/README.md) | PostgreSQL 19 / SQL-PGQ research — the DB-design foundation | C (Postgres fork) |
| `backend/` | Service talking to Postgres | Crystal |
| `ui/` | Native desktop UI | Crystal + [raylib](https://www.raylib.com/) |

`backend/` and `ui/` are currently stubs — see [`HANDOFF.md`](HANDOFF.md) for
where things stand and what's next. `db/` is further along: a verified
rebase of PGlite's Postgres fork onto PG19, evaluating SQL/PGQ as the graph
query layer for a note/link schema.

## Why decisions were made the way they were

[`docs/adr/`](docs/adr/) holds the architecture decision records — the
monorepo/flake-parts layout, why both backend and UI ended up in Crystal, why
the UI is raylib rather than web-based or Rust-native, why the storage engine
is PostgreSQL rather than an embedded Datalog engine, how Postgres gets
embedded, and why graph traversal uses recursive CTEs instead of PG19's
SQL/PGQ.

[`docs/design/`](docs/design/) holds longer design documents that elaborate on
those decisions — starting with
[the UI overview](docs/design/0001-ui-overview.md), which documents the
original myBase interface and translates it into what burl should build.

## Quick start

    nix develop           # everything: db build deps + crystal + shards + raylib
    nix develop .#db      # just the PG19/PGlite build toolchain
    nix develop .#backend # just crystal + shards
    nix develop .#ui      # crystal + shards + raylib, linker pointed at nixpkgs raylib

    nix build .#burl-backend   # builds the (currently stub) backend binary

    cd db && ./setup.sh --demo   # PG19 + SQL/PGQ demo — see db/README.md

Note: `nix develop` (the default shell) does not currently carry the `ui`
shell's `LIBRARY_PATH` / `C_INCLUDE_PATH` — `inputsFrom` merges package lists
but not environment variables — so building the UI needs `nix develop .#ui`
until that is fixed.
