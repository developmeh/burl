-- What SQL/PGQ can and cannot do in PostgreSQL 19.
-- Run against the schema created by kb_demo.sql.
--
-- Statements marked WORKS return rows. Statements marked ERRORS fail, in one
-- of two ways:
--
--   {1,2} and {3}  parse fine, then fail at analysis with
--                  "element pattern quantifier is not supported"
--                  (src/backend/parser/parse_graphtable.c:243) — a deliberate
--                  ereport, not a beta gap: Postgres's own regression test
--                  src/test/regress/expected/graph_table.out asserts it.
--
--   ->+ and ->*    are not accepted by the grammar at all; they fail earlier,
--                  with a plain syntax error.

\set ON_ERROR_STOP off

\echo '################ WORKS: single hop (backlinks) ################'
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->(b IS note)
  WHERE b.title = 'App architecture'
  COLUMNS (a.title AS links_here)
) ORDER BY links_here;

\echo ''
\echo '################ WORKS: explicit fixed-length chain ################'
SELECT DISTINCT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->(m IS note)-[IS links_to]->(b IS note)
  WHERE a.title = 'myBase'
  COLUMNS (m.title AS via, b.title AS dest)
) ORDER BY via, dest;

\echo ''
\echo '################ WORKS: any-direction edge ################'
SELECT DISTINCT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]-(b IS note)
  WHERE a.title = 'SQL/PGQ'
  COLUMNS (b.title AS neighbour)
) ORDER BY neighbour;

\echo ''
\echo '################ WORKS: filter on edge property ################'
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[e IS links_to]->(b IS note)
  WHERE e.kind = 'compares'
  COLUMNS (a.title AS left_note, b.title AS right_note)
);

\echo ''
\echo '################ WORKS: GRAPH_TABLE joined to ordinary SQL ################'
SELECT g.title, n.folder
FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->(b IS note)
  WHERE a.title = 'App architecture'
  COLUMNS (b.id AS id, b.title AS title)
) g
JOIN notes n ON n.id = g.id
WHERE to_tsvector('english', n.body) @@ to_tsquery('english', 'index | disk')
ORDER BY g.title;

\echo ''
\echo '################ ERRORS: bounded quantifier {1,2} ################'
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->{1,2}(b IS note)
  WHERE a.title = 'Embedded databases'
  COLUMNS (b.title)
);

\echo ''
\echo '################ ERRORS: exact quantifier {3} ################'
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->{3}(b IS note)
  WHERE a.title = 'myBase'
  COLUMNS (b.title)
);

\echo ''
\echo '################ ERRORS: one-or-more (->+) ################'
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->+(b IS note)
  WHERE a.title = 'myBase'
  COLUMNS (b.title)
);

\echo ''
\echo '################ ERRORS: zero-or-more (->*) ################'
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->*(b IS note)
  WHERE a.title = 'myBase'
  COLUMNS (b.title)
);

\echo ''
\echo '######## THE FALLBACK: recursive CTE for true N-hop closure ########'
\echo '######## This is what a knowledge base actually needs, and    ########'
\echo '######## SQL/PGQ in PG19 cannot yet express it.               ########'
WITH RECURSIVE reach(id, depth) AS (
  SELECT id, 0 FROM notes WHERE title = 'myBase'
  UNION
  SELECT l.dst, r.depth + 1
  FROM reach r JOIN links l ON l.src = r.id
  WHERE r.depth < 5
)
SELECT n.title, min(r.depth) AS hops
FROM reach r JOIN notes n ON n.id = r.id
WHERE r.depth > 0
GROUP BY n.title
ORDER BY hops, n.title;

\echo ''
\echo '######## Plan for a 2-hop graph query: ordinary joins ########'
EXPLAIN (COSTS OFF)
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->(m IS note)-[IS links_to]->(b IS note)
  WHERE a.title = 'myBase'
  COLUMNS (b.title)
);
