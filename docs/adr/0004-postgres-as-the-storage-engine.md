# 0004. PostgreSQL as the storage engine

## Status

Accepted — 2026-08-08. The engine choice stood on its own logic that day.
Its framing that Postgres "cannot be embedded in-process" was superseded by
[0009](0009-wasm-embedded-postgres.md): burl hosted ElectricSQL's WASM
build in-process, so the consequence below about managing a server process
no longer applied to the shipping path.

**Superseded — 2026-08-08 (later the same day) by
[0011](0011-sqlite-lean-tail-polyglot.md).** 0009's in-process embedding
proved real, but running Postgres's own setup SQL through the wasmer
host-call boundary took 10+ minutes instead of seconds — a structural
performance wall, not a bug. Burl's storage engine is SQLite. This ADR is
kept as the record of why Postgres was chosen the first time, including
the honest caveat below (SQL/PGQ losing to recursive CTEs on the graph
axis) — that reasoning was already an argument *against* Postgres's one
remaining differentiator, and 0011 is what happened when the other one
(durability/ecosystem justifying the embedding cost) stopped being free.

## Context

Burl is a single-user desktop knowledge base: a tree of notes, arbitrary
attachments, links between notes, and full-text search over the lot. myBase
stored all of this in a single compressed `.nyf` file. Burl needs an
equivalent — one portable store, no server for the user to install — and the
stated goal for this rewrite is "get the DB design right," so the engine
choice is the foundational decision, not an implementation detail.

Three families of engine were considered.

**Embedded Datalog** — [CozoDB](https://github.com/cozodb/cozo) (Rust,
in-process like SQLite, Datalog queries, built-in graph algorithms including
PageRank and shortest-path, plus FTS and vector search) and
[Datalevin](https://github.com/datalevin/datalevin) (JVM, Datomic-flavoured
EAV, built-in FTS). Both are a strong fit on paper: the EAV/triple model
suits a *freeform* database where every note may carry different attributes
and no migration is ever needed, and both do variable-length graph traversal
natively — which is what a note-link graph actually wants.

**SQLite** — the obvious default for an embedded store. Mature, ubiquitous,
genuinely in-process, single file (closest to `.nyf`).

**PostgreSQL** — not embeddable in-process (the project has explicitly
declined to support it), so "embedded" means an app-managed server process;
see [0005](0005-embedding-postgres.md).

## Decision

PostgreSQL.

The deciding factors were durability and longevity rather than query power.
This is a store people are asked to trust with a decade of notes, and
Postgres's crash-safety, backup tooling (`pg_dump`, WAL archiving), and
operational track record are in a different class from any embedded Datalog
engine. Burl is also meant to be FOSS and outlive its author's enthusiasm:
"it's SQL" means contributors can read the queries on day one, where Datalog
filters that pool hard. Cozo's development pace has been uneven, and adopting
a niche embedded engine means accepting that you may end up maintaining your
own dependency.

On features, Postgres covers the whole surface in one engine — JSONB for
freeform per-note attributes (recovering most of what the EAV model offered),
mature full-text search with ranking, and real referential integrity for the
note/link/attachment relationships.

Rejected alternatives:

- **Cozo** — the strongest technical challenger, and better than Postgres 19
  on the one axis burl cares most about (see the caveat below). Rejected on
  ecosystem risk and contributor accessibility, not capability.
- **Datalevin** — good momentum (Roam Research uses it) but JVM-first, which
  conflicts with the all-Crystal application layer in
  [0002](0002-crystal-for-backend-and-ui.md) and adds a runtime to ship.
- **SQLite** — a reasonable choice that would have simplified
  [0005](0005-embedding-postgres.md) enormously. Rejected because its
  full-text and JSON facilities are weaker, and because "get the DB design
  right" was read as wanting real constraints and a real type system rather
  than the smallest possible engine. **This is the alternative most worth
  revisiting** if the embedding work in 0005 proves more painful than
  expected.

## An honest caveat

Part of the original case for Postgres 19 specifically was SQL/PGQ — native
property-graph queries, new in 19 — which promised to make note-graph
traversal declarative. Testing against 19 Beta 2 showed it does **not**
support variable-length paths, so multi-hop traversal still requires
recursive CTEs, exactly as in 18. See [0006](0006-graph-traversal.md) and
[`db/REBASE-NOTES.md`](../../db/REBASE-NOTES.md).

That removes the one axis on which Postgres was expected to catch up with the
Datalog engines, and it should be recorded plainly: the decision above was
made *knowing* Cozo does multi-hop traversal better today. Postgres was
chosen on durability, ecosystem, and contributor reach in spite of that, not
because the graph story was equal.

## Consequences

- Postgres cannot be embedded in-process, so burl must manage a server
  process. That is a substantial complication and gets its own ADR
  ([0005](0005-embedding-postgres.md)).
- The schema can use real foreign keys, `tsvector` + GIN for search, and
  JSONB for per-note freeform attributes.
- Traversal queries are recursive CTEs for now
  ([0006](0006-graph-traversal.md)).
- Postgres's license is BSD-like, so bundling it inside a FOSS application is
  unproblematic.
- Burl inherits a real backup story for free, which matters more than any
  query feature for a personal knowledge base.
