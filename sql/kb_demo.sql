-- myBase-style knowledge base on PostgreSQL 19, using SQL/PGQ for traversal.
-- Ordinary relational tables; the property graph is a queryable lens over them.

DROP PROPERTY GRAPH IF EXISTS kb;
DROP TABLE IF EXISTS links, notes CASCADE;

CREATE TABLE notes (
    id        bigint PRIMARY KEY,
    title     text NOT NULL,
    body      text,
    folder    text,
    created   date
);

CREATE TABLE links (
    src   bigint NOT NULL REFERENCES notes(id),
    dst   bigint NOT NULL REFERENCES notes(id),
    kind  text   NOT NULL DEFAULT 'ref',
    PRIMARY KEY (src, dst, kind)
);

CREATE INDEX ON links (src);
CREATE INDEX ON links (dst);

INSERT INTO notes (id, title, body, folder, created) VALUES
 (1,'Embedded databases','Survey of options for a desktop KB','research','2026-07-01'),
 (2,'PGlite','Postgres compiled to WASM, single-connection','research','2026-07-02'),
 (3,'SQL/PGQ','Property graph queries, new in PG19','research','2026-07-03'),
 (4,'CozoDB','Embedded Datalog engine in Rust','research','2026-07-04'),
 (5,'Datalevin','Datalog on the JVM, Datomic-flavored','research','2026-07-05'),
 (6,'myBase','Proprietary KB app being replaced','product','2026-07-06'),
 (7,'App architecture','Tauri shell + embedded Postgres','design','2026-07-10'),
 (8,'Full-text search','tsvector, GIN index, ranking','design','2026-07-11'),
 (9,'Attachment storage','Blobs on disk, metadata in DB','design','2026-07-12'),
 (10,'Backup strategy','pg_dump on a timer, plus WAL archive','design','2026-07-13'),
 (11,'Orphaned idea','Note nothing links to','inbox','2026-07-20');

INSERT INTO links (src, dst, kind) VALUES
 (1,2,'ref'), (1,4,'ref'), (1,5,'ref'),
 (2,3,'ref'), (2,7,'ref'),
 (3,7,'ref'),
 (6,1,'ref'), (6,7,'ref'),
 (7,8,'ref'), (7,9,'ref'), (7,10,'ref'),
 (8,3,'ref'),
 (9,10,'ref'),
 (4,5,'compares');

CREATE PROPERTY GRAPH kb
  VERTEX TABLES (
    notes KEY (id)
      LABEL note PROPERTIES (id, title, folder)
  )
  EDGE TABLES (
    links KEY (src, dst, kind)
      SOURCE KEY (src) REFERENCES notes (id)
      DESTINATION KEY (dst) REFERENCES notes (id)
      LABEL links_to PROPERTIES (kind)
  );

\echo ''
\echo '=== 1. Backlinks: what points AT "App architecture"? ==='
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->(b IS note)
  WHERE b.title = 'App architecture'
  COLUMNS (a.title AS source_note)
) ORDER BY source_note;

\echo ''
\echo '=== 2. Two hops out, spelled explicitly (PG19 has no {1,2} quantifier) ==='
SELECT DISTINCT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[IS links_to]->(m IS note)-[IS links_to]->(b IS note)
  WHERE a.title = 'Embedded databases'
  COLUMNS (m.title AS via, b.title AS reachable)
) ORDER BY via, reachable;

\echo ''
\echo '=== 3. Orphans: notes with no inbound link ==='
SELECT n.title, n.folder
FROM notes n
WHERE n.id NOT IN (
  SELECT dst FROM GRAPH_TABLE (kb
    MATCH (a IS note)-[IS links_to]->(b IS note)
    COLUMNS (b.id AS dst)
  )
) ORDER BY n.title;

\echo ''
\echo '=== 4. Typed edges: which notes are compared to which? ==='
SELECT * FROM GRAPH_TABLE (kb
  MATCH (a IS note)-[e IS links_to]->(b IS note)
  WHERE e.kind = 'compares'
  COLUMNS (a.title AS left_note, b.title AS right_note)
);

\echo ''
\echo '=== 5. Graph traversal + full-text search in one query ==='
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
\echo 'See kb_supported.sql for the full matrix of what PG19 SQL/PGQ supports.'
