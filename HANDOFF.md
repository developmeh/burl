# Handoff — end of 2026-08-08 (third session): SQLITE PORT DONE, A-TRACK NEXT

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code.

## What burl is

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html)
— a tree/outline knowledge base where every node is both folder and note,
with rich attachments, cross-links, and export. Native desktop UI
(raylib, no webview), one language (Crystal), one portable file per database.

## Where things stand

Storage is **settled**: SQLite, with a `.burl` file being a SQLite database
plus a derived ZIP "lean tail" — [ADR-0011](docs/adr/0011-sqlite-lean-tail-polyglot.md).
That ADR supersedes 0004 (engine choice), 0009 (WASM-embedded Postgres —
proved out, then hit a structural performance wall), and 0010 (tar-of-datadir
format — the polyglot replaces it, keeping the same one-file goal). It
reaffirms 0006 (recursive CTEs — unchanged in spirit under SQLite).

This session (the second session's "plan for the next session, in order")
is **done**, items 1–5:

1. **ADR-0011 written**, and 0004/0009/0010's Status headers + `docs/adr/README.md`
   updated to point at it, following the style 0005/0008 used when superseded.
2. **Schema ported**: `backend/db/schema.sql` and `backend/db/queries.sql`
   rewritten for SQLite — `INTEGER PRIMARY KEY`, `STRICT` tables, FTS5
   (external-content, sync triggers, `bm25()` ranking) replacing
   `tsvector`/GIN, two-tier attachment model (see below), named (`:foo`)
   parameters replacing `$1`/`$2`.
3. **Polyglot writer proven**: [`backend/db/polyglot_proof.py`](backend/db/polyglot_proof.py)
   builds a `.burl`, verifies stock `sqlite3` and `unzip` both read it,
   grows the db until the tail is provably clobbered, regenerates it per
   the iron rule (checkpoint WAL → truncate to true page-count size →
   append fresh ZIP), re-verifies. Run it, don't just trust this paragraph.
4. **`docs/design/0002-schema.md` rewritten** for SQLite, with a "Verified,
   not assumed" section documenting what running (not just reading) the
   schema actually found — see "Two findings" below.
5. **Root `README.md` updated** — was still describing PostgreSQL 18 as the
   shipping engine; now describes SQLite/0011 and the demoted research
   tracks correctly.

**Everything above was run, not just written** — every schema/query
statement, the attachment round-trips (both tiers), the GC trigger (both
direct and FK-cascade-triggered deletes), and the polyglot proof, all
executed against stock `sqlite3`/`unzip`/Python this session. Full detail
is in `docs/design/0002-schema.md`'s "Verified, not assumed" section and
ADR-0011's Progress log; don't re-derive it, read those.

### Two findings only running the schema turned up (don't rediscover these)

- **`sqlar` must be a real `TABLE`, not a `VIEW`.** The stock shell's
  `.archive`/`-A` extractor rejects a same-shaped view
  ("database does not contain an 'sqlar' table"). Extra columns beyond the
  canonical `(name, mode, mtime, sz, data)` are fine and ignored by the
  extractor — `schema.sql`'s `sqlar` table carries `note_id`/`filename`/
  `mime_type` directly, no separate `attachments` table underneath it.
- **`unixepoch()` needs SQLite 3.38+.** Python's *bundled* `sqlite3` — one
  of the "any language" recovery-ladder tools — was running 3.37.2 while
  this was being proved out. `schema.sql` uses `strftime('%s', 'now')`
  instead.

## The plan for the next session, in order

This is the old **A-track**, resuming "on the new footing" (SQLite is a
linked C library — even more obviously a library-not-a-server than 0009's
in-process WASM Postgres was):

1. **Wire `crystal-sqlite3` into `backend/flake-module.nix`**, using the
   vendoring pattern `pglite-embed/flake-module.nix` already worked out
   (`fetchFromGitHub` pinned to the commit `shards` resolves, copied into
   `lib/<name>/` in `buildPhase`) — noted as still-needed in
   `docs/adr/README.md`'s "Decisions still unrecorded". Swap the shell's
   `postgresql` package for nothing (SQLite needs no server package, just
   the shard) once that's wired.
2. **A1 — backend/UI process boundary.** Decide: separate service with an
   API, or the data layer linked into the UI as a Crystal library. SQLite
   being a linked C library weighs hard toward "library" — this is close to
   a formality now, but `docs/adr/README.md` still lists it as unrecorded.
   Write the ADR.
3. **C1 — `backend.cr` opens/creates a `.burl`.** Apply `schema.sql` on
   create; on open, set the per-connection pragmas
   (`foreign_keys = ON`, `journal_mode = WAL`) `docs/adr/0011-sqlite-lean-tail-polyglot.md`
   requires every opener to set (not persisted in the file itself).
4. **C2 — traversal interface.** `Notes.reachable(from:, depth:)`,
   `Notes.backlinks(id)`, etc., per [0006](docs/adr/0006-graph-traversal.md)
   — a thin Crystal wrapper over the queries already written and verified
   in `backend/db/queries.sql`. Should be closer to transcription than
   design at this point.
5. **Save/load wiring**: implement the polyglot open (read the SQLite
   header prefix; ignore the tail) and save (the `regenerate_tail`
   algorithm from `backend/db/polyglot_proof.py`, ported to Crystal) as
   real `backend.cr` code, not a Python proof. Exercise it against a
   database with real attachments in both tiers, at a size big enough to
   get a first read on save/load cost (ADR-0011's "still needs to be
   measured at realistic attachment volumes" open item).
6. **D0–D4, the UI track** — untouched by any of this session's or the
   previous session's work; starts whenever convenient relative to 1–5
   above, not blocked by them except insofar as the UI needs something to
   render.

## State of the working tree

Everything through item 5 of this session's own plan (the SQLite port) is
either committed already or about to be in the commit that follows this
handoff rewrite — check `git log` rather than trusting a stale "staged vs.
unstaged" table here, since by the time this file is read that commit will
already exist.

## Verified facts to carry forward (don't re-derive)

- The 68-spec `pglite-embed` suite still passes under `nix flake check`
  (`checks.pglite-embed-spec`) — untouched this session, kept green as a
  research artifact per ADR-0011's consequences.
- SQLite fires ordinary `AFTER` triggers on FK-cascade deletes (verified:
  deleting a `notes` row cascades to `note_files`, which still fires
  `note_files_gc_delete` and cleans up an orphaned `files` row). Don't
  confuse this with `recursive_triggers`, which only guards a trigger
  re-entering the *same* table it fired on.
- `sort_key` is `REAL` under SQLite (no arbitrary-precision `numeric`
  equivalent), so the "periodic renumber pass" mitigation
  `docs/design/0002-schema.md` already documented for Postgres has a
  shorter runway here — still not needed yet, worth remembering before it
  bites.
- The WASM/PGlite research (B4a dynamic linker, leak fixes, the
  performance verdict that drove the SQLite pivot) is fully written up in
  `docs/adr/0009-wasm-embedded-postgres.md`'s Progress section — that ADR
  is superseded, not deleted, and the evidence trail lives there, not here.
  Don't duplicate it into this file again.

## Gotchas that survive into the SQLite era

- **Nix flakes only see git-tracked files.** `git add` before any
  `nix build`/`nix flake check`.
- **`mkShellNoCC` leaks to the host toolchain** — every devShell uses
  `pkgs.mkShell`; keep it that way for new components (this will matter
  the moment `backend/flake-module.nix` grows a `crystal-sqlite3` shard
  dependency with its own linking needs).
- **Crystal shard vendoring under nix**: the working pattern is in
  `pglite-embed/flake-module.nix`. `crystal-sqlite3` needs exactly this
  treatment next session, as does the still-unpinned `raylib-cr` in
  `ui/shard.yml` (no version, no lock file; a raylib mismatch fails as
  struct corruption at runtime, not at build) — unrelated to this session's
  work but still open.
- **SQLite specifics to remember when writing `backend.cr`**:
  `PRAGMA foreign_keys = ON` per connection (off by default);
  `PRAGMA journal_mode = WAL`; the `sqlar` table's `-A`/`.archive`
  compatibility requires the real-table-not-view shape already in
  `schema.sql` — don't refactor it into a view later without re-checking
  that constraint.
- The WASM/wasmer gotcha list (errno numbering, table lifetimes, invoke
  semantics, etc.) lives in `docs/adr/0009-wasm-embedded-postgres.md` and
  in `git log -p HANDOFF.md` for the sessions before this one. Only
  relevant if `pglite-embed/` research resumes.
