# 0011. SQLite + lean-tail ZIP polyglot as storage engine and file format

## Status

Accepted — 2026-08-08. Supersedes [0004](0004-postgres-as-the-storage-engine.md)
(engine choice), [0009](0009-wasm-embedded-postgres.md) (WASM-hosted
in-process Postgres — demoted to research, kept for the evidence) and
[0010](0010-single-portable-file.md) (tar-of-datadir format — the polyglot
replaces it). Reaffirms [0006](0006-graph-traversal.md): recursive CTEs
transfer to SQLite verbatim in spirit.

## Context

[0009](0009-wasm-embedded-postgres.md) was accepted on what it made
possible — genuinely in-process Postgres, and therefore
[0010](0010-single-portable-file.md)'s one-database-one-file property — not
on what had been proven. The unproven part was execution, and this session
finished proving it, in both directions.

**What got finished.** B4a, the Emscripten dynamic linker 0009 originally
scoped out, is done: `dict_snowball.so` and `plpgsql.so` both load, with a
real resolution chain (main-module export → host `invoke_*` implementation
→ syscall handlers → fail), a shared GOT across side modules with mutable
placeholder back-fill (including the self-referential
`GOT.func.plpgsql_parser_setup` case), and `setTempRet0`/`getTempRet0`.
Four real C-heap leaks in the wasmer-crystal call paths were found and fixed
(~55 MB/s → ~5 MB/s process growth), along with a stale-stdin bug in
`initdb.cr` that had been silently truncating `--single`'s input.

**What that completion revealed.** With B4a done and the stdin bug fixed,
`initdb`'s `--single` setup-SQL phase ran *legitimately* for the first
time — and did not finish. 10+ minutes at 100% CPU, in both `-O0` and `-O2`
builds, for SQL that native Postgres or browser-hosted PGlite complete in
seconds. The `-O2` result is the decisive one: it ruled out Crystal codegen
as the cause. What's left is the wasmer host-call boundary itself — every
syscall and every `PG_TRY`/`PG_CATCH` crosses the C API — and queries at
runtime would inherit exactly that cost. This is structural, not a bug to
fix. Full chronology in `HANDOFF.md`'s "WASM session log" (2026-08-08,
second session).

**The reframe.** With Postgres's one candidate embedding path closed on
performance, "Postgres, embedded somehow" stopped being the question, and
"which engine is actually built to be embedded" became the question myBase
itself already answered: myBase did not embed MySQL/InnoDB — it used
Wjjsoft's own proprietary SSG storage library. The engines that embed
cleanly are the ones designed as libraries from the start; Postgres has no
such seam, WASM or otherwise.

**Engines surveyed:**

- **SQLite** — genuinely embedded (a linked C library, not a hosted VM),
  zero engineering risk, mature Crystal bindings (`crystal-sqlite3`, same
  `crystal-db` API family as `crystal-pg` — [0006](0006-graph-traversal.md)'s
  C1/C2 interface shape survives the swap). `WITH RECURSIVE` covers
  everything [0006](0006-graph-traversal.md) needs; the official `closure`
  extension is the documented escape hatch if traversal ever gets slow.
  FTS5 replaces `tsvector`/GIN. WAL mode gives continuous durability instead
  of [0010](0010-single-portable-file.md)'s whole-file-save story — this
  *fixes* myBase's documented "large databases slow to save" weakness
  instead of inheriting it.
- **libSQL** — viable, smaller ecosystem than stock SQLite.
- **Firebird Embedded** — respectable if attachments over 2 GB were
  mandatory as native blobs; chunking (below) makes that moot.
- **KùzuDB / CozoDB** — young, real paradigm risk for a project meant to
  outlive its author's enthusiasm (same reasoning [0004](0004-postgres-as-the-storage-engine.md)
  used against Cozo the first time).
- **DuckDB** — columnar; wrong workload for row-at-a-time note CRUD.
- **SurrealDB** — BSL-licensed, fails the FOSS bar.
- **KV stores** — the build-your-own-query-engine trap; rejected on the same
  ecosystem-risk grounds as the embedded Datalog engines in
  [0004](0004-postgres-as-the-storage-engine.md).

SQLite is the only option that is simultaneously zero-risk, genuinely
embedded, and keeps the `crystal-db` interface shape 0006 already assumed.

## Decision

**Storage engine: SQLite**, statically linked in-process via
`crystal-sqlite3`. **File format: a SQLite-first ZIP polyglot with a "lean
tail"**, as the `.burl` format.

### Engine details

- `WITH RECURSIVE` for all tree and graph traversal
  ([0006](0006-graph-traversal.md) unchanged in spirit; SQL, not Datalog).
  SQLite's `closure` virtual table (`ext/misc/closure.c`) is the documented
  escape hatch if traversal performance ever demands it — not adopted
  up front.
- FTS5 virtual table + sync triggers replace `tsvector`/GIN.
- WAL mode (`PRAGMA journal_mode = WAL`) gives continuous crash safety,
  replacing [0010](0010-single-portable-file.md)'s whole-file-save-is-the-
  only-durability-story problem.
- `PRAGMA foreign_keys = ON` per connection — off by default in SQLite,
  easy to forget.

### Attachment model — two tiers, both blobs in the DB

Attachments stay inside the database (no attachments-on-the-filesystem
compromise of the single-file property), split by size:

- **≤ threshold (e.g. 64 MB): true `sqlar` layout.** One whole-file
  zlib-**deflate** blob per attachment, in a table/view matching the stock
  SQLite CLI's expected shape (`name, mode, mtime, sz, data`), so
  `sqlite3 file.burl --archive --extract` recovers them with *zero burl
  code*. Deflate is deliberate, not zstd: stock-CLI compatibility is the
  point of this tier.
- **> threshold: chunked.** `files(id, content_hash, name_hint, mime,
  size_raw, size_stored, codec)` + `file_chunks(file_id, seq, data)`
  (deflate per chunk) + `note_files(note_id, file_id, role)`. This removes
  SQLite's ~1–2 GB per-blob ceiling, and adds content-hash dedup, streaming
  I/O, and random access as a side effect. A chunked file can't be
  surfaced through the `sqlar` view — stock SQL has no blob-concat/inflate —
  so the lean-tail README (below) documents a short recovery snippet;
  Python stdlib (`sqlite3` + `zlib`) suffices, which still counts as
  "tools everyone already has."
- GC of orphaned files is a trigger on `note_files`, the SQLite-side port of
  the `lo_manage`-equivalent trigger already written once for Postgres in
  `backend/db/schema.sql`.

### File format — `.burl` is `[SQLite database][ZIP archive]`

SQLite parses a file from the front (its header records the database's true
size, so a trailing ZIP is invisible to it); ZIP parses from the back (EOCD
scan — leading bytes are ignored, which is also how self-extracting EXEs
work). Verified empirically this session with stock `sqlite3`/`zip`/`unzip`:

- Reading both ways works: `sqlite3` queries the file, `unzip` extracts the
  tail.
- Small in-place writes leave the ZIP tail intact.
- **Any write that grows the database file corrupts the tail** — SQLite
  appends pages over it. Database data itself stays intact; only the ZIP
  trailer is destroyed.

**The iron rule this sets: the ZIP tail is a derived artifact, regenerated
on save/close**, never assumed valid mid-session. Regeneration is
checkpoint WAL → truncate the file at the database's true end → append a
fresh ZIP. At rest (closed, saved) the tail is always valid; mid-session it
may be stale, which is fine because nothing reads it until the next save.

**Lean tail contents**: a plain-text README ("this is a SQLite file, here
is how to get everything out, with exact commands") plus every note
exported as markdown, mirroring the tree. This is small and fast to
regenerate regardless of attachment volume, because attachments are *not*
in the lean tail — they're recovered via the `sqlar` view (small
attachments) or the documented Python snippet (chunked ones), both of which
go through the SQLite half of the file, not the ZIP half. A "portable
snapshot" export — full tail, markdown *and* every attachment inlined,
roughly 2× the database size — is an explicit user action, not the default
save path.

**Recovery ladder** (the requirement driving all of this — myBase-style
"recoverable when the app itself is long gone"):

1. Any file manager / `unzip` → README + every note as markdown.
2. Any SQLite tool → everything, attachments included.
3. Any programming language → SQLite bindings exist essentially everywhere;
   format frozen in the sense the Library of Congress means it (SQLite's
   own stated archival-format goal is 2050).

## Consequences

- `backend/db/schema.sql` and `backend/db/queries.sql` are rewritten for
  SQLite (this session) — `IDENTITY` → `INTEGER PRIMARY KEY`, `tsvector`
  → FTS5, `$1` → `?`, `~*` → `LIKE`/documented alternative, large objects
  → the two-tier blob model above.
- The backend/UI process-boundary question ([0005](0005-embedding-postgres.md),
  still open per `docs/adr/README.md`) tilts further toward "in-process
  library, not a server" — SQLite is a linked C library, so there is no
  process to manage at all, not even the in-WASM one 0009 hosted.
- `pglite-embed/` stays in the tree as a research artifact — see its
  Progress sections and `HANDOFF.md`'s WASM session log for the evidence —
  demoted out of the critical path alongside `db/`. Its specs
  (`checks.pglite-embed-spec`) keep passing and cost nothing to keep green.
  `src/tar.cr` / `src/burl_file.cr` (the tar-of-datadir writer from 0010)
  are dead as a *format* now but harmless as code.
- Save is no longer the single point of durability — WAL mode means crash
  safety is continuous, unlike [0010](0010-single-portable-file.md)'s
  whole-file model. Regenerating the ZIP tail on every save is still
  required, and its cost at realistic attachment volumes is now measured
  (see Progress below) rather than open. A crash between saves no longer
  loses unsaved work the way 0010's model did — which is what let the UI
  track decouple "commit an edit to SQLite" (a debounced `Notes#set_body`,
  cheap, WAL-protected the instant it runs) from "regenerate the lean
  tail" (a *longer*-debounced `Database#save`, since it's O(every note)
  and no longer needed for raw crash safety, only for keeping the tail
  fresh and bounding WAL growth). Policy and rationale:
  `ui/src/burl_ui/autosaver.cr`.
- The version-lock risk [0010](0010-single-portable-file.md) flagged for
  PGlite's datadir-dump format (stranded files on a `pglite.wasm` major
  bump) does not carry over: SQLite's on-disk format has been
  stable and backward-compatible since 3.0, which is a large part of why it
  was chosen.
- `crystal-sqlite3` needs the same nix vendoring treatment
  `pglite-embed/flake-module.nix` already worked out (`fetchFromGitHub`
  pinned to the commit `shards` resolves, copied into `lib/` in
  `buildPhase`) — noted in `docs/adr/README.md`'s open items.

## Progress

### 2026-08-08 — schema ported and exercised, polyglot proven

`backend/db/schema.sql` and `backend/db/queries.sql` rewritten for SQLite
and run end-to-end with stock `sqlite3` (nix shell `nixpkgs#sqlite`): tree
traversal, the re-parent cycle check, all three `links.kind` values, FTS5
search (`MATCH` + `bm25()` ranking, plus the `LIKE` substring-search
variant), a tier-1 `sqlar` attachment round-trip (both stored and
deflate-compressed, extracted via the stock shell's `-A x`, not a burl
tool), a tier-2 chunked-attachment round-trip (recovered purely with the
documented Python `sqlite3`+`zlib` snippet), the `note_files` orphan-GC
trigger (both direct deletes and via `notes`' own `ON DELETE CASCADE`),
and `shortcuts` — all pass. Full account, including two findings only
running the schema turned up (`sqlar` must be a real table, not a view;
`unixepoch()` is too new for Python's bundled SQLite), is in
`docs/design/0002-schema.md`'s "Verified, not assumed" section.

The polyglot write rule (tail = derived, regenerate on close; database
growth clobbers an existing tail) is proven end to end by
[`backend/db/polyglot_proof.py`](../../backend/db/polyglot_proof.py),
using only stock `sqlite3` and `unzip` to verify the result: build, read
both ways, mutate until the db outgrows the tail, confirm the tail is in
fact clobbered, regenerate it, read both ways again. Run it, don't just
read it — last session's equivalent throwaway proof lived only in the
scratchpad and was gone by this session; this one is checked in.

Not yet done: wiring `crystal-sqlite3` into `backend/`'s flake module, and
`backend.cr` actually opening/creating a `.burl` (tracked as the A-track
in `HANDOFF.md`).

### 2026-08-08 — `save` measured at realistic attachment volumes

The "still needs to be measured" gap this ADR's Consequences flagged,
closed: [`backend/db/save_perf_bench.cr`](../../backend/db/save_perf_bench.cr)
seeds a real `.burl` (via `Burl::Database`/`Burl::Notes`, not raw SQL
standing in for them, except for the two attachment tables — tier 1
`sqlar` and tier 2 `files`/`file_chunks`/`note_files` — since no D5
attachments-panel code exists yet to seed them through) and times
`#save` in the two shapes that matter to
[`ui/src/burl_ui/autosaver.cr`](../../ui/src/burl_ui/autosaver.cr)'s
two-tier policy: right after a bulk load, and after one small
incremental edit (the steady-state "debounce fired" case).

At a realistic personal-knowledge-base size — 500 notes, 200 tier-1
attachments (~10 MB), 10 tier-2 attachments (~30 MB), ~38 MB total file
size — `save` took **3.6 ms** after the bulk load and **1.1 ms** in the
steady-state case. At 10x that (5,000 notes, ~140 MB total, run by
hand with the script's constants bumped, not the checked-in defaults):
**20.1 ms** and **10.5 ms**. Both scale with total data volume (the WAL
checkpoint has to flush every dirty page, attachment blobs included) far
more than with note count (the tail-rebuild's actual `O(notes)` walk),
but even the 10x-realistic case is imperceptible against the autosaver's
15-60s debounce — `save`'s cost was never actually the reason not to
call it on every keystroke; wasted WAL churn and unnecessary disk writes
were the real argument, and remain one.
