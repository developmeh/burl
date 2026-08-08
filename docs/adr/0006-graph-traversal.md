# 0006. Graph traversal: recursive CTEs, not SQL/PGQ

## Status

Accepted — 2026-08-08

## Context

Burl's notes form a graph: myBase had explicit item-to-item links
(`[Outline - Link info item]`, with a "Related items" pane) and symbolic
links, and burl intends to do more with that structure — backlinks,
neighbourhoods, orphan detection, "how is this note connected to that one."
These are graph queries, and the plan was to express them with **SQL/PGQ**,
the property-graph feature new in PostgreSQL 19. Targeting 19 specifically
was largely motivated by it.

SQL/PGQ was tested directly against PostgreSQL 19 Beta 2, with a
notes-and-links schema and a property graph over it
([`db/sql/kb_demo.sql`](../../db/sql/kb_demo.sql),
[`db/sql/kb_supported.sql`](../../db/sql/kb_supported.sql)).

**Variable-length paths are not supported.** No quantifier form works:

    -- parses, then fails at analysis:
    ERROR:  element pattern quantifier is not supported     -- {1,2} and {3}

    -- not accepted by the grammar at all:
    ERROR:  syntax error at or near "+"                     -- ->+ and ->*

The first is a hard `ereport` at `src/backend/parser/parse_graphtable.c:243`,
and Postgres's own regression suite asserts that error — so it is
deliberately unimplemented in this release, not a beta gap that will close
before GA. Also unsupported: multiple path patterns in one `GRAPH_TABLE`,
adjacent vertex patterns, and non-local element variable references.

What does work: single-hop patterns, explicitly chained fixed-length paths
(`(a)->(m)->(b)`), any-direction edges, filtering on edge properties, and
mixing `GRAPH_TABLE` freely with ordinary SQL — joins, full-text search,
aggregates. Plans compile to ordinary nested-loop joins over the underlying
tables.

## Decision

Traversal is implemented with **recursive CTEs**. `GRAPH_TABLE` is not used
in shipping code.

A `{1,3}` neighbourhood query — the single most important traversal for a
knowledge base — cannot be written in PG19's SQL/PGQ at all, and that is the
query burl lives on. Adopting SQL/PGQ for the shallow cases while writing
recursive CTEs for everything else would mean two idioms for one concept,
which is worse than one slightly verbose idiom.

Traversal queries are kept behind a **narrow internal interface** (something
like `Notes.reachable(from:, depth:)`, `Notes.backlinks(id)`) rather than
inlined at call sites, so the implementation can be swapped without touching
callers.

## Revisit when

PostgreSQL implements element pattern quantifiers — likely 20 or later. At
that point the interface above should be re-implemented over `GRAPH_TABLE`
and benchmarked against the CTEs before switching. Track
`parse_graphtable.c` for the removal of that `ereport`.

## Consequences

- Traversal SQL is more verbose, and depth limits must be explicit (`WHERE
  depth < n`) — no accidental unbounded walks, which is arguably a feature.
- `links(src)` and `links(dst)` both need indexes; recursive CTEs join
  through them once per level.
- Cycles must be handled explicitly. `UNION` (not `UNION ALL`) over visited
  node ids is the cheap defence; a knowledge base graph will absolutely
  contain cycles.
- No `pg_stat` visibility into "graph" operations specifically — they are
  just joins, and profile as joins.
- This weakens the case for PostgreSQL 19 *specifically*. Nothing else burl
  uses requires 19 over 18, so if the PG19 packaging work in
  [0005](0005-embedding-postgres.md) proves painful while 19 is still beta,
  **shipping on 18 and upgrading later is a legitimate fallback** — the
  schema and queries would be unchanged.
