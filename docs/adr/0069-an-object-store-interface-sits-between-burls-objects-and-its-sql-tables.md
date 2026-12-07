# 0069. An object-store interface sits between burl's objects and its SQL tables

## Status

**Proposed** (2026-12-06, burl-history; plan 2184, step three, todo 2244). Step one is the measurement in note 2207 (STORE-MEASURE, read on `fa7aba286`). Step two is the method sketch in that same note. The first code built on it is STORE-1 and STORE-1b, merged in batch s8 (`ca8e16fd5`). Every method and line cited below was read on master `cddad2b78`. This record is for whoever moves fork, sync or the write log (plan 2165) onto the interface. It decides the interface's object, root and format methods.

**Amended 2026-12-06** (RECORDS-1, todo 2280): Paul decided the record question, R1. See *Records: decided R1*. The status stays Proposed.

**Accepted 2026-12-07: R1 per Paul; all eleven record kinds through the verbs (s11, 6a01ac419).**

## Context and Problem Statement

Every time the notebook format changes, an older reader breaks: an older burl, the phone, or an outside tool that opens a newer file. STALEUI is the case Paul saw. Part of this is unavoidable, because a newer file can hold something an older burl cannot show. Most of it is not. A reader breaks because it names SQL tables and columns directly, and a format bump renames, splits or adds them.

STORE-MEASURE counted 314 direct table touches across sync, fork, the phone and burl-mcp, in 24 files (note 2207, attachment `store-measure-fa7aba286.tsv`). Two kinds of touch break on a format bump:

1. **The file drain read another file's tables.** `Import` ATTACHed the incoming copy as `theirs` and ran 37 statements against its schema, plus 6 more in helpers. STORE-1 and STORE-1b removed all of them. The drain now opens the copy as a notebook of its own and reads its objects through the methods below. See *First user*.
2. **Identity rows are copied table by table.** `IDENTITY_TABLES` lists them at `sync_exchange.cr:88` and `fork_fresh.cr:41`. The copies read `pragma_table_info` at run time, so a new column travels with them, but a renamed or split table does not.

Paul ruled on 2184 (2026-12-05) that the interface comes first and the write log is its first user. His three steps were: measure, sketch the methods, write the ADR. This is the third.

## Decision Drivers

- A reader outside the core code (sync, fork, the phone, burl-mcp, the drain) asks for objects and roots, never for tables.
- Nothing about the notebook format changes: no new object tag, and no schema bump.
- The methods are the ones already in use. Diff sync was built on a seam: `sync_exchange.cr`'s header says it does not run SQL on `object_edges` itself, and it reads and writes through `Merkle#edges_of` and `Merkle#ingest!`. The interface names that seam. It does not replace it.
- The write log (2165) needs a second place for writes to go when SQLite refuses them, without its own copy of each caller.

## Considered Options

- **A. Name the seam that exists, and move callers onto it one area at a time.** The object and root methods are `Merkle`'s public methods, listed below. Each area moves in its own slice with a differential spec, as the drain did.
- **B. A new `Store` class first, wrapping `Merkle`, `Notes` and every record table, with all callers moved in one change.** Rejected: one refactor across sync, fork, the phone and burl-mcp, too large to verify against a baseline in one slice. It would also have had to settle the record methods, which were not decided when this was written.
- **C. No interface; version every reader against `user_version` instead.** Rejected: this is how it works today, and STALEUI shows the result. Every bump still breaks every reader that names a changed table.

## Decision Outcome

Chosen: **A**.

### Objects

Content-addressed, and never changed in place. This is git's object database.

| Method | Today | Notes |
|---|---|---|
| `get(hash)` | `Merkle#object` (`merkle.cr:1417`), `Merkle#stored` (`merkle_stored.cr:50`) | `stored` returns the `Stored` record: hash, kind, size, body, edges and copies |
| `has?(hash)` | `Merkle#holds?` (`merkle_stored.cr:40`) | |
| `kind(hash)` | `Merkle#object_kind` (`merkle.cr:1531`), `Merkle#kind_of` (`merkle_stored.cr:45`) | the first takes a hex string, the second raw bytes |
| `children(hash)` | `Merkle#edges_of` (`merkle.cr:1437`), `Merkle#resolved` (`merkle_stored.cr:90`) | delta edge lists (ADR-0063) stay hidden behind both |
| `closure(root)` | `Merkle#closure` (`merkle_stored.cr:26`) | |
| `each` | `Merkle#each_stored` (`merkle_stored.cr:64`) | |
| `put!(...)` | `Merkle#ingest!` (`merkle.cr:1474`), `Merkle#adopt!` and `#adopt_edges!` (`merkle_stored.cr:97`, `:104`) | `ingest!` checks the hash and refuses a child it does not hold; `adopt!` takes objects another store has already validated |

`Merkle#note_object?` (`merkle.cr:2253`) is a typed read built on `get`, and it stays above the interface.

### Roots

Named pointers to a tree, like git's refs (ADR-0026).

| Method | Today |
|---|---|
| `live` | `Merkle#root_hash` (`merkle.cr:2647`) |
| `root(name)` | `Merkle#root_hash_named` (`merkle.cr:2657`) |
| `roots(kind)` | `Merkle#roots` (`merkle.cr:3397`), `Merkle#named_rows` (`merkle_stored.cr:116`) |
| `move_live!` | `Merkle#touch!` (`merkle.cr:2694`), `Merkle#rebuild!` (`merkle.cr:3970`) |
| `pin!(name, hash, reason)` | `Merkle#pin!` (`merkle.cr:2977`) |
| `unpin!(name)` | `Merkle#unpin!` (`merkle.cr:2992`) |
| `collect!` | `Merkle#gc!` (`merkle.cr:4539`) |

### Format

- `core_version` and `can_read?(file)`. A reader checks whether it can read the file's objects and roots, not whether it knows the whole schema. Today the only number is `Migrate::CURRENT_VERSION` (`migrate.cr:324`, 39), read from `PRAGMA user_version`. There is no core version yet.
- The core version moves only when objects or roots change shape. A schema bump that changes only record tables leaves it alone.

This ADR does not decide where the core version is stored, or exactly what the core contains (see *Out of scope*).

### Which callers use the interface

The callers are the drain, fork, sync, the phone and burl-mcp. For objects and roots they call only the methods above. The code behind the interface may keep using SQL: `merkle.cr`, `merkle_stored.cr`, `migrate.cr`, `notes.cr`, `blocks.cr`, `attachments.cr` and `seen.cr`. STORE-MEASURE counted 816 touches in those files. Those files are the interface's implementation, not its callers.

`Notes` stays the layer above the interface. burl-mcp and the phone already go through `Notes` and `Blocks`, so they change least. Moving `Notes` itself onto the interface is a separate slice.

### First user: the file drain (STORE-1, STORE-1b)

The drain no longer ATTACHes the copy. `Import.prepare_file` (`import_file.cr:51`) lets `.source_checks!` migrate the scratch copy. Then it opens the copy read-only, as a notebook of its own, with `Database.open_reader(scratch, read_only: true)` (`import_file.cr:62`). Next it checks the copy's objects with `Import.validate_file_objects!` (`import_file.cr:306`) and stores them with `Import.adopt_file!` (`import_file.cr:440`). Both use only the object and root methods above, across two `Merkle`s. The drain that does the same work from a peer's objects, `ImportObjects`, was already built this way.

STORE-1 kept the old drain alive next to the new one and found no differences on 9 real copies (note 2235). STORE-1b deleted the old drain and held the new one to a baseline recorded while both ran (note 2240).

What the drain still reads by table name is the copy's **records**: claims (`Import.file_claims`, `import_file.cr:219`), attachment rows (`TheirsStore`, `import_attachments.cr:387`), and what the copy has recorded skipping. Those statements now run on the copy's own connection, after it has been migrated, rather than through ATTACH. They are among the callers the record methods replace, kind by kind (see *Records: decided R1*).

### Second user: the write log (plan 2165)

The write log is a second backend for the write methods (`put!`, `move_live!`, and the record writes once they exist). When SQLite refuses a write, the same call appends an entry to the log instead of writing the tables. A burl that can write replays the log by calling the same methods again, and any clash goes to the write-conflict path, as 2165 rules. Each entry has the shape of a `note_log` row (ADR-0067). This ADR decides only that the log goes behind these methods. The log's own format belongs in its own ADR.

## Records: decided R1

Records are the rows outside the hashed tree:
- `published_copies`, `sync_peers` and `sync_peer_roots`, and `file_settings`;
- the identity tables (`IDENTITY_TABLES`);
- the four attachment layouts: `sqlar`, `note_files` with `files` and `file_chunks`, and `shortcuts`;
- `annotations`, `write_conflicts` and `merge_conflicts`, `imports`, and `note_log`.

These were the choices for how callers reach them:

- **R1. Typed methods per kind.** Each record kind gets its own methods, for example `copies.each`, `peers.put!` and `attachments.each`. Each kind keeps its own refusal rules next to its methods, as it does today next to its SQL.
  - Good: each kind's reads and writes are checked by the compiler.
  - Good: refusal rules stay close to the data they protect.
  - Bad: the interface grows by one set of methods per kind, about ten sets.
  - Bad: the write log needs one entry kind per record kind.
- **R2. Generic methods.** One method set covers every kind: `each(kind, where)`, `put!(kind, row)` and `drop!(kind, key)`. A row is a map of column to value, and each kind declares its key.
  - Good: the interface is small.
  - Good: the write log has one entry shape for every record write.
  - Good: identity copies, which already go column by column through `pragma_table_info`, fit it as they are.
  - Bad: a kind's refusal rules move out of the method and into a per-kind check that the generic method looks up.
  - Bad: the compiler no longer checks rows.
- **R3. No record methods.** Record tables stay as SQL in the modules that own them (`Attachments`, `FileSettings`, the identity code, and so on). Only objects, roots and the format check go through the interface.
  - Good: nothing more to build.
  - Bad: a reader that reads another file's records still names that file's tables. The drain does this today on the copy's own connection.
  - Bad: the write log would have to replay record writes some other way, or not log them.
- **R4. Defer.** Move fork and sync onto the object and root methods first, then decide from how many record touches are left.
  - Good: the decision is made with more measurement behind it.
  - Bad: the slices in the meantime either leave their record SQL in place or invent methods that may have to be redone.

### Decision: R1

Chosen: **R1, typed methods per kind**. Paul answered REVIEW 2257 on 2026-12-06 by ticking: *"Methods of their own for each kind (copies, peers, attachments, ...): about ten sets. Cost: the most code, and the write log needs one entry type per kind. Gain: the compiler checks every row, and each kind's refusal rules stay beside it."* He ticked it over the recommended option, R2.

Each kind's methods live on the module that already owns its table, next to its refusal rules. The kinds move one at a time, each in its own slice with a recorded baseline and a guard spec, as the object and root moves did.

**The write log takes one entry type per record kind.** When SQLite refuses a record write, the log entry names the kind and carries that kind's typed arguments. Replay calls the same method again. This is the cost Paul accepted with R1. The log's own format still belongs in its own ADR.

### Kinds, and the order they move

Counted on master `cd743bef6`: the statements naming each kind's tables in the interface's callers (the drain, fork, sync, the phone and burl-mcp).

| Order | Kind | Tables | Statements |
|---|---|---|---|
| 1 | settings, with history | `file_settings`; `note_log` | 7; 1 |
| 2 | drains | `imports` | 10 |
| 3 | conflicts | `merge_conflicts`, `write_conflicts` | 12 |
| 4 | shortcuts | `shortcuts` | 12 |
| 5 | remarks | `annotations` | 12 |
| 6 | peers | `sync_peers`, `sync_peer_roots` | 13 |
| 7 | identity | `IDENTITY_TABLES` | about 13 |
| 8 | decoration | `shaders`, `bindings` | 7 |
| 9 | copies | `published_copies` | 29 |
| 10 | attachments | `sqlar`, `note_files`, `files`, `file_chunks` | 50 |
| 11 | notes layer | `notes`, `blocks` and the rows beside them | 111 |

The small kinds go first, so the pattern is settled on a few statements before it meets the large ones. History is folded into settings because it has one caller statement.

Identity and decoration wait for burl-trust's v40 format and SHADER-TRUST to land. v40 rebuilds an identity table (`line_attributions`) and adds columns local to the file. SHADER-TRUST changes how shaders and guidance are trusted. Both change those tables now, and methods written over today's columns would be rewritten when they land. Both landed with v40 (`f9421887f`), and identity then moved in RECORDS-10.

`Fork.held` (`fork.cr`) still reads records by table name. It moves only once every kind it reads has methods, so it is never half moved.

### First kind: settings, with history (RECORDS-1)

`FileSettings` gained `value_on`, `holds_on?`, `put_on!` and `restore_on!`. These are for a caller that holds a connection and no `Merkle`, and that writes raw rows before a rebuild or a republish. `NoteLog` gained `clear!`, `kept_at`, `last_seq` and `mark_rollback!`.

Twelve settings statements moved onto them: the seven above, plus `guidance.cr`, `read_only.cr` and `import.cr`'s guidance check. Four history statements moved: `fork.cr`'s, and `Notes#roll_back!`'s three. `spec/settings_by_verbs_spec.cr` holds each round trip to a baseline recorded before the move. Its guard names neither table in the eight files that named one.

`merkle.cr` (hashing the settings object, and collecting the log's versions), `migrate.cr` and `seen.cr` keep their SQL. They are the interface's implementation, as listed under *Which callers use the interface*.

### Second kind: drains (RECORDS-2)

The `imports` table had no module of its own. `Drains` (`drains.cr`) is now that module: `start!`, `record_skips!`, `finish!`, `all`, `tree`, `source_of`, `undone_by`, `consumed_by_other?`, `latest_skips` and `unsettled_old`. Fourteen statements moved onto it, from `import.cr`, `import_attachments.cr`, `checkout.cr`, `attribution.cr`, `drain_audit.cr`, `guidance_repair.cr`, `conflicts_lane.cr` and `conflicts_cell_column.cr`. The table above counts 10, because only the first three files are callers. The others were moved too, so `Drains` is the table's only owner.

One statement stayed: `Attribution.line_author`'s join, which read a line's author together with its drain and its conflicts. It moved with the identity kind (RECORDS-10), and `spec/drains_by_verbs_spec.cr` now holds no exception.

### Third kind: conflicts (RECORDS-3)

The two queues already had owners: `Conflicts` holds a drain's `merge_conflicts`, and `WriteConflicts` holds `write_conflicts`. Each owner gained the methods its callers needed.
- `Conflicts`: `queue!`, `unresolved_for?`, `drop_for_import!` and `attachment_rows`.
- `WriteConflicts`: `carried_rows`, `carry_in!` and `replace_carried!`, which carry unanswered rows to a fork and onto a phone.

Ten statements moved onto them, from `fork.cr`, `sync_exchange.cr`, `import.cr`, `import_attachments.cr`, `checkout.cr` and `drains.cr`. `Drains.finish!` now takes `open`, which its caller asks of `Conflicts.unresolved_for?`, so a drain's record no longer reads the conflict queue itself.

`Fork.held` read the open conflicts' trees beside the object tables. Once that kind had methods, it moved, as this ADR said it would. It is now `Merkle#held_only_by`, and `fork.cr` names no object, root or conflict table. The move kept its behavior exactly, and so, unlike `REACHABLE_CTE`, it left out the versions the note log keeps (ADR-0067). Its "other roots" were written before the log existed. FORK-HELD-PARITY (plan 2184) then added the log's versions, so it now starts from what `REACHABLE_CTE` starts from, less the fork's own pin. Before that, a note edited since its fork made the old version count as freed, though compaction kept it. Held forks, `burl-backend forks` and the router's listing all overstated what Forget frees.

The identity kind's join in `Attribution.line_author` named `merge_conflicts` until that kind moved (RECORDS-10). `spec/conflicts_by_verbs_spec.cr` now holds no exception.

### Fourth kind: shortcuts (RECORDS-4)

A shortcut is an attachment that is a path on one machine. Its table already belonged to `Attachments`. The methods the other code needed are in `attachment_shortcuts.cr`: `shortcut_rows`, `shortcut_at`, `shortcut_named`, `shortcut_count`, `insert_shortcut!`, `drop_shortcut!` and `drop_all_shortcuts!`. Twelve statements moved onto them, from `import_attachments.cr`, `import_objects.cr`, `sync_tree.cr`, `checkout.cr` and `strip.cr`. One of them is a `DELETE` that `SyncTree.fill!` built from a list of table names.

Two statements stay. Both are in `import_attachments.cr`, and each reads every attachment layout in one UNION (`sqlar`, `note_files` with `files`, and `shortcuts`). They move with the attachments kind, and `spec/shortcuts_by_verbs_spec.cr` holds them until then.

### Fifth kind: remarks (RECORDS-5)

Remarks, the `annotations` table, already belonged to `Annotations`. Its new class methods serve the callers outside it:
- reads: `rows_of_note`, `rows_on`, `rows_after`, `rows_by`, `last_id`, `retired` and `note_id_of`;
- writes: `copy_in!` (a fork's verbatim copy), `retire!` and `drop_note!`.

All twelve statements moved, from `fork.cr`, `fork_fresh.cr`, `phone_engine.cr`, `sync_exchange.cr`, `import.cr`, `checkout.cr` and burl-mcp's `tools.cr`. None stay.

The baseline spec found a blind spot in `DrainCanon`. It drops every column it takes for a clock, so `retired_at` never reaches a digest, and neither does whether a remark is retired. `spec/remarks_by_verbs_spec.cr` therefore answers each remark's retired state, and whether it carries home's time, separately.

CANON-NULLS has since closed that blind spot for every fixture. `DrainCanon` now writes a clock column as `<time>` when it is set and `<null>` when it is not, and every by-verbs fixture was re-recorded on RECORDS-5's head.

### Sixth kind: peers (RECORDS-6)

What this file has recorded each sync peer holding lives in `sync_peers` and `sync_peer_roots`. The two tables had no module of their own. `SyncPeers` (`sync_peers.cr`) is now that module, with `record!`, `holds?`, `roots`, `forget!`, `forget_like!` and `forget_all!`. All thirteen statements in `sync_exchange.cr` and `sync_tree.cr` moved onto it, along with the `DELETE` that `SyncExchange.fill!` built from a list of table names. None stay.

`sync_peer_roots` cascades its deletes from `sync_peers`, so the explicit deletes of its rows change nothing while foreign keys are on. They stay, because they are right on a connection that has foreign keys off.

### Seventh kind: copies (RECORDS-7a, RECORDS-7b)

`published_copies` holds two kinds of row. Home keeps one for each copy it published (`is_copy = 0`), stamped consumed when a drain takes the copy in. A copy keeps one that makes it a copy (`is_copy = 1`). The table had no module of its own, and `Copies` (`copies.cr`) is now that module. Every method that touches a row names the side it means, as the drains already did after #219.

The kind moved in two commits, both on the same module:
- 7a covers where copies are made, forgotten and read back: `Database`, `Fork`, the phone, and a sync's claims. Eighteen statements moved.
- 7b covers the drains, a checkout and a desk's pull. Another eighteen moved.

None stay in the interface's callers. `Database.mark_as_copy` runs its statement on a raw SQLite handle, before the file is opened as a notebook, so `Copies` hands it the statement's text.

One statement outside those callers stays. burl-ui's `script_serve_fork!` is a step of the frame harness, not a caller. It sets a served fork's times so the Held Forks frames draw the same way on every run.

### Eighth kind: attachments (RECORDS-8a, 8b, 8c)

Attachments come in four layouts: `sqlar` for embedded files, `note_files` with `files` and `file_chunks` for chunked ones, and `shortcuts`. All four already belonged to `Attachments`, and shortcuts moved in RECORDS-4. `attachment_rows.cr` now holds the reads and writes that code outside `Attachments` makes, each statement moved as it was. The kind moved in three commits:
- 8a: the drains, in `import_attachments.cr` and `import_objects.cr`. This includes the two UNIONs over every layout that RECORDS-4 held, so `spec/shortcuts_by_verbs_spec.cr` now holds nothing.
- 8b: an attachment conflict's answer (`conflicts.cr`), a checkout and a strip.
- 8c: the sync, a phone's switch, a fork's digest, a picture's bytes and the server's blobs.

No attachment statement remains in the interface's callers.

burl-ui's `store_stamp_picture!` checks whether a note already holds a stamp's bytes before attaching them. RECORDS-8 left it in place, because burl-ui is not one of the callers this ADR names. RECORDS-9a moved it to `Attachments.embedded_on_note?`, because it is product code, and the coordinator ruled that product code belongs behind the methods.

### Ninth kind: the notes layer (RECORDS-9a to 9d)

The notes layer is the tables `notes`, `blocks`, `blocks_deferred`, `links` and `guidance_blocks`. A survey of `6b451947c` counted 164 statement lines on them outside the interface's implementation (`merkle*`, `migrate.cr`, `notes.cr`, `blocks*.cr`, `attachment*.cr` and `seen.cr`).

**(A) 100 lines are in this ADR's callers**, and they move. By statement they are 60 `SELECT`, 13 `INSERT`, 8 `UPDATE` and 10 `DELETE`. By table they are `notes` 69, `blocks` 19, `guidance_blocks` 18 and `blocks_deferred` 6, and 22 of them are plain id, stable-id or title lookups. Each moves onto a method of the table's owner: `Notes` and `Blocks` (`note_rows.cr`), or `Guidance` (`guidance_rows.cr`). Those files are kept apart from `notes.cr`, `blocks.cr` and `guidance.cr`, the files a person's own edits go through. The move is in four parts, split by caller:
- 9a: fork (`fork.cr`, `fork_fresh.cr`, `fork_held.cr`, `fork_carry.cr`).
- 9b: the drain (`import.cr`).
- 9c: a checkout and the drain's helpers (`conflicts*.cr`, `drain_audit.cr`, `guidance_repair.cr`).
- 9d: the sync, the phone and the server (`sync_*.cr`, `phone_*.cr`, `serve/host_phone.cr`), burl-mcp, `database.cr` and `cli.cr`.

**(B) 64 lines are in modules beside `Notes`**, and they stay. Those modules are `annotations.cr` (10), `write_conflicts.cr` (10), `guidance.cr` (9, as owner of `guidance_blocks` and in its own reads of `notes`), `read_only.cr` (5), `note_log.cr` (4), `conflict_answers.cr` (4), `bell.cr` (4), `archive.cr` (4), `stats.cr` (3), `note_history.cr` (3), `tasks.cr`, `updates.cr` and `remark_news.cr` (2 each), and `stamps.cr` and `recipe/vocabulary.cr` (1 each). They are not callers of the interface. They sit beside `Notes` in the layer above it. Moving them is the "When `Notes` moves onto the interface" decision under *Out of scope*, and these counts are the input to that decision.

Of (A), three lines stay. `Conflicts.pending` reads the conflict queue joined to the notes, lines and guidance lines each row names, in one statement. The queue belongs to `Conflicts`, so the join stays with it. `spec/notes_checkout_by_verbs_spec.cr` holds those three lines as its only exception.

Two of 9c's paths are guarded by burl's integrity checks, not by the digest alone. These are `Blocks.text_of`, which a conflict card reads as a cell's live row, and `Notes.update_from_tree!`, which a revert writes. A mutant of either is refused before any row is written: the cell answer finds the live row moved, and the revert's rebuilt tree does not hash to its target. Both mutants were caught that way. A change that got past those checks would still have to match the digest.

`DrainCanon` writes every clock as `<time>`, so a digest cannot tell which time landed in which column. 9d's switch therefore also answers whether each of the phone's notes carries home's times and view. A mutant that wrote `created_at` into `updated_at` passed the digest and failed that answer.

### Tenth kind: identity (RECORDS-10)

The identity rows are the eight tables a sync carries: `identity_keys`, `alias_certificates`, `cross_signatures`, `key_revocations`, `trust_records`, `guidance_writes`, `line_attributions` and `attribution_writes`. v40 added `trust_records` and `guidance_writes`, and rebuilt `line_attributions`.

Most of this kind was copied table by table, through SQL built from a table name, so it was more than the 13 statements the table above counts. `Identity::Rows` (`identity_rows.cr`) now owns that copy:
- `CARRIED` lists the tables a sync carries, and `COPIED_WHOLE` the tables a fork copies whole. They were `SyncExchange::IDENTITY_TABLES` and `Fork::Fresh::IDENTITY_TABLES`.
- `each` and `read` give a table's rows in the order they arrived, from this file or an attached one.
- `texts` gives a table's rows as a fresh fork's digest reads them.
- `for_fork` says what a fork carries: every row of `COPIED_WHOLE`, the attributions of the fork's lines and the writes they name, and the guidance writers of its notes. The copy (`Fork.copy_identity`) and the digest (`Fork::Fresh.identity`) both read it, so they cannot disagree.
- `union!`, `missing?` and `missing` were `Import.union_identity!`, `identity_missing?` and `identity_missing_rows`.

The other statements moved onto the modules that own their tables:
- `Identity::Link` gained `store_half!` and `store_revocation!`. The pairing server, the pairing client, and Link's own `sign_half!` and `revoke_key!` now write through them. It also gained `root_name_held` and `half_held?`, which a drain's preview asks.
- `Attribution` gained `writes_after`, `writes_from` and `last_write`, the phone's count of answers home has not confirmed.

`Attribution.line_author`'s join moved too, as the drains and conflicts sections said it would. It now reads only a line's attribution rows. For a write a drain made, it asks `Drains.origin_of` which copy the write came from, and `Conflicts.kept_theirs?` whether that line kept theirs. The guards in `spec/drains_by_verbs_spec.cr` and `spec/conflicts_by_verbs_spec.cr` no longer hold any exception.

`spec/identity_by_verbs_spec.cr` holds four round trips to a baseline recorded on `604cf7519` before the move: a fork, a drain, the phone's counts, and a pairing with a revocation, read on both sides. Its keys come from fixed seeds, so fingerprints are the same on every run. A signature covers ids minted on each run, so the record writes it as `<sig>`. The pairing rig mints its keys per run, so the record writes them by role.

Sixteen mutants, one per moved method or list, were all killed. Fourteen were killed by that baseline. Two were killed elsewhere:
- Emptying `texts` was killed by `spec/fork_fresh_spec.cr`. Home's digest and the copy's read the same method, so the baseline's matches-home answer cannot see a change to it.
- Dropping `attribution_writes` from `CARRIED` was killed by `spec/sync_by_verbs_spec.cr`, which digests what a sync carries.

Three things still name identity tables, and stay:
- `Import.refuse_foreign_identity!` reads a source file's schema and runs `PRAGMA quick_check` on each identity table before the file is opened. It checks another file's format; it reads no records.
- `SyncUp.validate_identity!` checks an upload's columns against `pragma_table_info`, for the same reason.
- `fork_carry.cr` and `fork_fresh.cr` passed `"shader_writes"` to `Identity::Rows` by name. It belongs to the decoration kind, and moved with it (RECORDS-11, `ShaderWrites.for_fork`).

### Eleventh kind: decoration (RECORDS-11)

Decoration is `shaders`, `bindings` and, since SHADER-TRUST, `shader_writes`. `Shaders` and `Bindings` already owned their tables for a person's edits. Each now also has the raw methods a fork copy and a drain need, which carry the rows' own times and record no writer:
- `Shaders.rows_on`, `insert_on!`, `set_source_on!` and `delete_on!`.
- `Bindings.rows_on`, `insert_on!`, `bind_on!` and `unbind_on!`.

`rows_on` was `DecorDrain.shaders_on` and `bindings_on`, which read the tables from the drain's own helper. A fork's copy of a binding (`insert_on!`) and a drain's bind (`bind_on!`, an upsert) stay two statements, because they were two. A fork's shader copy wrote `shaders` and a drain's wrote `main.shaders`. On the fork's connection those name the same table, so they are now one method, `Shaders.insert_on!`.

`ShaderWrites.for_fork` names the rows of `shader_writes` a fork carries, in the same shape as `Identity::Rows.for_fork`. `fork_carry.cr` and `fork_fresh.cr` no longer name the table.

Seven statements moved, from `fork_carry.cr` (2) and `import.cr` (5), as the table above counts. So did `decor_drain.cr`'s two reads and the two places a fork named `shader_writes`. `spec/decoration_by_verbs_spec.cr` holds two round trips to a baseline recorded on `b47362413` before the move. The first is a fork of a decorated home, with one shader signed. The second is that fork's drain home after the fork changed one shader's source, added a shader and bound a region to it, unbound a region, and removed a shader: one of each of the drain's five writes.

Nine mutants, one per moved method, were all killed by that baseline.

One statement stays: `ui/src/burl_ui/app_shader_trust_script.cr` writes a `shader_writes` row for a render scenario. It is the UI harness's, not a caller of the interface.


## Out of scope

- What the stable core contains, and whether it is stored in the `.burl` alongside today's tables or in tables of its own. STORE-MEASURE proposes objects, roots and the write log, under a `core_version`. That is a proposal, not a decision.
- When `Notes` moves onto the interface.
- The phone. It opens its own copy using the migrations compiled into `libburl`, so a newer file is refused when it is opened. An interface over the tables does not change that on its own. Only a core that holds still between formats would.
- How long the refactor takes. STORE-MEASURE counted touches, not effort.

## Consequences

- Good: the file drain, the code that had to know every older shape of another file, no longer names that file's tables for objects or roots. That part is merged and checked (STORE-1, STORE-1b).
- Good: no format change, and nothing new to build for the object and root methods. They are `Merkle`'s existing methods, now named as an interface.
- Good: the write log gets one place to sit, behind the write methods, instead of in each caller.
- Bad: until every record kind has its methods, a caller that moves still has SQL for the kinds not yet done. Fork alone had 71 touches, most of them row writes into a fresh `Database.create`.
- Bad (R1): the interface grows by about ten sets of methods, and the write log needs one entry type per record kind.
- Bad: two spellings of several methods exist side by side. `object_kind` and `kind_of` take a hex string and raw bytes respectively, and `edges_of` and `resolved` differ the same way. A later slice picks one form per method.
- Neutral: until a core version exists, `can_read?` is `user_version` under another name. The interface alone does not yet let an older reader open a newer file.

## References

- Plan 2184: burl://note/01a24651bb6375c9854f25ceed4e1cfc
- STORE-MEASURE (note 2207): burl://note/01a247fe0d1072838b83720423ef12b1
- STORE-1b measurement (note 2240): burl://note/01a24a26c2b8703886e6ad0af54e7010
- The write log design (note 2165): burl://note/01a24623e1317f308b051e42c8cf170f
- [ADR-0026](0026-merkle-roots-are-named-roots-with-lifecycles.md), merkle roots are named roots with lifecycles
- [ADR-0063](0063-a-note-version-stores-the-edges-that-changed-with-a-full-list-every-n-versions.md), delta edges
- [ADR-0067](0067-a-per-machine-note-log-outside-the-hash-holds-a-notes-history.md), the note log
