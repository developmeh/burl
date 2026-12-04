# 0067. A per-machine note log, outside the hash, holds a note's history

## Status

**Accepted** (2026-12-04, burl-coordinator; plan 285 DELETEGUARD, slice F2 NOTELOG). The coordinator also ruled the two costs below: logged versions surviving an Archive squash, and a copy keeping the log's versions as garbage rather than collecting them. This record decides where burl keeps a note's history of moves, renames, deletes and restores, and the history view's saves after them, and what a copy of the file does with it. It is for whoever builds HV1 and HV2 on the table, and for whoever next copies a notebook. Code facts were read on lane-history at `c39ec3fc4` (F1 on master `fddce9ec5`). The design behind it is note 2081 §4. Paul's answers on REVIEW 2058 (HISTORYVIEW) set what the history has to show.

It adds one table under schema v39 ([ADR-0066](0066-a-deleted-note-carries-its-own-field-and-only-deleted-notes-change-tag.md)), and one source of roots to garbage collection ([ADR-0026](0026-merkle-roots-are-named-roots-with-lifecycles.md)).

## Context and Problem Statement

Three features want one history of a note:

- **Restore** from Deleted puts a note back where it was. It reads the old place from the `delete <stable_id>` history point the delete named (`Deleted.old_place`). History points are pruned after 200 points or 90 days, so a note kept in Deleted longer goes back to the top of the tree.
- **HISTORYVIEW** (REVIEW 2058) lists a note's changes one entry per save. A parent's list includes its children's, so a deleted child is found under its parent.
- **Rollback** sets a note back to an entry and keeps the later ones.

Undo is not one of them. It is the in-session stack it is today, and it reads none of this.

The history is per machine (Paul, REVIEW 2058: no fork log yet). It must not travel by drain or sync, so it cannot be inside the hash.

## Decision Drivers

- No format change: no new object tag, and no note, root or settings object changes its bytes.
- One schema for F2, HV1 and HV2. HV1 and HV2 add rows and readers, never columns.
- Older burls open the file read-only and never change it (ADR-0025, #563, REVIEW 2082 Q1).
- A copy of the file (Save As, a published snapshot, the SQL export) is a new notebook, and this machine's history is not part of it.
- Delete for good stays for good: the log must not keep a purged note's bytes alive past the history retention that applies today.

## Considered Options

- **A. A table, `note_log`, outside the hash, one row per change** (note 2081's proposal).
- **B. History points (`merkle_roots`) with richer reasons.** Rejected: a point is a whole tree, pruned as a whole, and a reason string is not queryable by note.
- **C. Log rows as objects inside the hash.** Rejected: a format change, and the history would travel, against REVIEW 2058.

## Decision Outcome

Chosen: **A**, under schema v39.

### The table

```sql
CREATE TABLE note_log (
    seq           INTEGER PRIMARY KEY,
    at            TEXT    NOT NULL,
    note          TEXT    NOT NULL,
    kind          TEXT    NOT NULL CHECK (kind IN
                    ('save', 'create', 'rename', 'move', 'delete', 'restore', 'purge', 'rollback')),
    version       BLOB,
    from_parent   TEXT,
    from_sort_key TEXT,
    by            TEXT
) STRICT;
CREATE INDEX note_log_note_idx ON note_log (note, seq);
```

- `seq` is the rowid. Retention removes the oldest rows first, so the newest `seq` is never freed and a number is not reused, and an entry's `seq` stays its identity. Not `AUTOINCREMENT`: its `sqlite_sequence` table would cost every notebook a page.
- `note` is the note's `stable_id`, so a row outlives the note's row in `notes`.
- `version` is the note object's hash after the change, or NULL when there is none (`purge`).
- `from_parent` (a `stable_id`, NULL for the top of the tree) and `from_sort_key` are where the note was before a `move` or a `delete`.
- `by` is NULL for the person at this machine (burl-ui, the phone, the CLI). burl-mcp writes `mcp`, and `mcp:<client name>` once the client's `initialize` names it. Only burl-mcp's own main sets it, so a spec that speaks the protocol leaves later specs' rows NULL.

All eight kinds are declared now. F2 writes five of them; HV1 writes `save` and `create`, HV2 `rollback`.

### Who writes

F2 writes a row when this machine's own writers change a note:

| Kind | Written by | `version` | `from_*` |
|---|---|---|---|
| `rename` | `Notes#rename` | after | |
| `move` | `Notes#move` | after | before |
| `delete` | `Deleted.trash!` | after (the deleted twin) | before |
| `restore` | `Deleted.restore!`, `Deleted.untrash!` | after | |
| `purge` | `Deleted.purge!`, `Deleted.empty!` | NULL | |

A change applied by a drain, a sync, a checkout or a fork is not logged: the log is what happened on this machine. `rename`, `move`, `delete` and `restore` rows are written in their change's own write window, after the change's `Merkle#touch!`, which rehashes synchronously, so the row names the hash the change left and the two commit together or not at all. `purge` rows are written after `Notes#delete` commits, in a window of their own: a crash between the two loses the rows, and never logs a purge that did not happen.

### Who reads

- **Restore** reads the newest `delete` row for the note. With none (a delete from before F2), it falls back to the history point, then to the top of the tree, as today.
- HV1 and HV2 read the rows for a note and for every note under it, plus `delete` rows whose `from_parent` is in it.

### Garbage collection

`note_log.version` is a root. `REACHABLE_CTE` gains `SELECT version FROM note_log WHERE version IS NOT NULL`, so `#gc!`, `#squash_note!` (the Archive's squash) and `Database#needs_compaction?` keep a logged version alive, as they keep a history point's tree.

`Deleted.purge!` and `.empty!` set `version` to NULL on every row of every note they remove, subtrees included. A purged note's bytes then live only as long as the `delete` history point does, which is today's retention for Delete for good.

How long the log keeps a version is HV1's question, with Paul (REVIEW 2058's retention). Until then F2's rows are rare (a rename, a move, a delete), and nothing prunes them.

### Copies start with an empty log

Every copy of the file is written by `Database#write_polyglot_copy`: Save As (`#save_copy_to`), a published copy and a published snapshot (`#publish_copy_to`, `#publish_snapshot_to`), and the stripped export (`#publish_stripped_snapshot_to`). The SQL export (`SqlExport.write`) dumps every table.

- `write_polyglot_copy` deletes every `note_log` row in the copy, after `VACUUM INTO` and before `Strip.apply!` and the lean tail, and collects nothing. The versions only the log kept are then unreachable objects in the copy, as every other unreachable object a copy is made with already is, and the copy's first compaction frees them.
- `SqlExport.write` writes `note_log`'s `CREATE` and no rows. It already writes every object row, unreachable ones included, so the log's versions stay in that dump as unreachable objects, and the first compaction of a replayed file frees them.
- `Import`'s dry-run mirror is deleted milliseconds after it is made, and is left alone.

Collecting in the copy was measured and rejected. On a read-only `.backup` of this repository's `burl.burl` (230,812 objects), migrated to v39, `burl-backend snapshot` (the same `write_polyglot_copy`) took **about 0.9 s** with an empty log (0.79 s, 1.04 s) and **about 15 s** (14.59 s, 15.49 s) with a `Merkle#gc!` and a `VACUUM` after 1,000 log rows pinning unreachable note versions. The copy came out 351.6 MB instead of 411.6 MB, and most of that 60 MB was ordinary garbage (21,931 objects collected, not 1,000), which every copy already carries today. The coordinator ruled for deleting the rows only.

### What an older burl does

A file with `note_log` holds a table that burl 1.80.2, and any v39 build before F2, does not declare. `SchemaKnowledge` (#108) refuses every write to it, so that build opens the file read-only, as it already does for v39's `notes.deleted`.

Garbage collection needs a separate argument, because `Merkle#gc!` does not ask `SchemaKnowledge` itself. Its one caller on a normal open is `Database#compact!`, which runs `#prune_history!` first, and that goes through `Merkle#transactional`, which is `WriteTransaction.open`. So on a file with `note_log`, an older build is refused before `#gc!` runs, and cannot sweep the versions the log keeps. The older build's open-time sweep (`Migrate.drop_superseded_objects!`) drops only objects in tags it cannot read, and a logged version is in a current tag.

Measured on scratch copies on 2026-12-04, on an F2 file holding a `note_log` row written through burl-mcp, with sha256 before and after:

- An F1-only v39 build (`3ecdcb74e`): burl-mcp's `burl_note_create` and `burl_note_rename` are both refused, naming `index note_log_note_idx` and `table note_log`, and the file is byte-identical. Its burl-backend `open` reads it.
- burl 1.80.2: both writes are refused, naming all four objects it does not declare. Its burl-backend `open` leaves the file byte-identical. Its burl-mcp changes the file by narrowing the delete guard, as it does to any v39 file with or without `note_log`. That is ADR-0066's exception, fixed forward by F1b, and not caused by this table.

### Consequences

- Good: Restore no longer depends on history retention for the old place.
- Good: HV1 and HV2 add rows and readers, and no schema change.
- Good: a copy carries none of this machine's history. The bytes the log pinned are garbage in the copy until its first compaction, like any other garbage it was copied with, and Save As costs what it did.
- Bad: every notebook, an empty one included, is 8 KB larger: two pages, `note_log`'s root (a rowid table, so no autoindex) and `note_log_note_idx`'s. Measured with `sqlite3` on `schema.sql` and with `burl-backend create`: 117 to 119 pages for the commented source, 111 to 113 for a created file, 118 to 120 schema objects. The coordinator kept this shape over a `WITHOUT ROWID` table keyed `(note, seq)`, which would save one page and scan the whole log for `MAX(seq)` on every insert once HV1 logs every save.
- Bad: until HV1 sets a retention, logged versions are kept indefinitely. With F2's writers alone, that is one note object per rename, move, delete or restore. A bound for HV1 to start from, read off the same 230,812-object copy: a note object averages 556 bytes and 58.5 edge rows of about 63 bytes, so a version pinned with a full edge list is about 4.2 KB, and 1,000 deletes pin at most about 4.2 MB. Most pin far less, because a delete already keeps the same object through its history point today, and a version stored as an edge delta (ADR-0063) carries a few rows rather than the whole list.
- Bad: a version logged before an Archive squash survives it.
- Neutral: a master build between F1 and F2 opens a file F2 has touched read-only. Only dev copies are affected; the live `burl.burl` is never opened by a master build.
- Neutral: a future format bump that drops superseded objects sets `version` to NULL on rows naming them, so a non-NULL `version` always names an object in the file.
