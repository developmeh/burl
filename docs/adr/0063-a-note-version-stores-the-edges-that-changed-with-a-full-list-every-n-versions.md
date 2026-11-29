# 0063. A note version stores the edges that changed, with a full list every 128 versions

## Status

**Accepted -- 2026-11-28 (burl-coordinator).** This record decides how a notebook stores the ordered child list of each object version, so that one edit stores what changed rather than the whole list again. It is for whoever builds plan 247's slice C (DELTAEDGES) and for burl-coordinator accepting it. Code facts were read at master `5ad378efa`; numbers were measured with stock `sqlite3` and Python's `sqlite3` module on a read-only `.backup` copy of this repository's `burl.burl` taken 2026-11-28 at 09:54 local time, deleted afterwards. The SQL and scripts are in [`0063-delta-edges-sql/`](0063-delta-edges-sql/).

Paul has ruled three things. Storage is a chain with a full list every **N = 128** versions. It ships in **format v38**, in v1.80.0, beside the sync tables of plan 247's slice B (the sync that sends only what the other side lacks). And every machine keeps its whole history: the checkpoints a write names and the history rows kept beside them, thinned by age. Nothing in this record needs a further product decision. One engineering question stays open, whether integer keys come with it, and the record leaves them out.

## Context and Problem Statement

A notebook stores every version of every note as a content-addressed **object**. An object has a body and an ordered **child list**. For a note, the list is the hash of each of its lines, in order, followed by the hash of each child note. For the notebook's root, it is the top-level notes. Each entry is one row of the `object_edges` table, an **edge**.

Appending one line to the coordinator's todo note (note 1357, 3,517 lines and one child note, under *Handoffs* under *Work*) stores the note's whole list again: 3,518 edge rows for the note, and a full list for each of its three ancestors, because each ancestor's hash covers its children's hashes. The newest version of note 1357 shares all but two of its 3,518 entries with the version before it, and both versions are stored in full.

The rows are how the store keeps versions, not a bug in the write path. A note's hash is SHA-256 over its body and every child hash in order (`Merkle::Blob.of`, `backend/src/burl/merkle.cr:645`; `Merkle.preimage`, `:824`), so every edit makes a new note object, and `Merkle#touch!` (`:2588`) makes a new object for every ancestor. `#store` and `#store_edges` (`:3481`, `:3504`) write each new object's whole child list as `object_edges` rows. Every write names a checkpoint (`#publish_root!`, `:2780`, calling `#checkpoint!`, `:2837`), and checkpoints thin only after an hour (`Merkle::CHECKPOINT_THIN_AFTER_SECONDS`, `:3044`) and stay dense for 48 hours before the daily tier.

On the copy, `object_edges` holds 10,833,270 rows. Rebuilt and packed the way a compaction packs it, that is **793.2 MB of a 1.17 GB file**. The live tree alone reaches about 1,900 lists; everything else is history.

Paul, 2026-11-27: *"clearly we don't need a complete snapshot on each write"* and *"it should only hold the diff of what changed"*.

## Decision Drivers

- An edit stores rows in proportion to what it changed, not to the size of the note.
- Every object keeps the hash it has today, so merkle roots, base discovery, drains, forks and slice B's sync compare the same hashes.
- Reading any version stays bounded, and fast enough that nobody notices.
- Garbage collection keeps working without parsing an object body (ADR-0016's addendum, *The tables*).
- Files already stamped v38 by master builds open and convert.

## Considered Options

Every option keeps `Blob.of` and `Merkle.preimage` exactly as they are. Only how a list is **stored** differs, so the hash question is answered once, under *Hashes stay the same*, for all of them except E.

- **A. Chain deltas with a full list every N versions.** A version stores its full list when its depth reaches N, and otherwise the operations that turn the version it replaced into it.
- **B. Star deltas.** As A, but every delta is against the chain's last full list.
- **C. Content-defined chunked lists.** A list is cut into chunks wherever a child's hash says so; each chunk is stored once.
- **D. Integer keys only** (plan 247, lever 6). Today's full lists, with integer ids in place of 32-byte hashes.
- **E. A hash over a tree of chunks** (plan 247, D3(d)). The hash itself changes.
- **F. Reverse deltas.** The newest version is stored in full and the one it replaced is rewritten as a delta against it.
- **G. Leave storage as it is**, relying on compaction in burl-mcp and the one-hour checkpoint thinning.

### What a delta is

A delta writes the new list as operations against a base list: `COPY(base_seq, len)` for a run of children that sit consecutively in the base, and `ADD(child)` for a child the base does not hold. A child the base holds and the new list drops is simply not copied.

On the copy, 111,584 versions have a predecessor of the same note (or are a later root). Written against that predecessor they need 354,741 operations, 3.2 on average, against 10,833,270 rows stored today. The largest single delta is 657 operations. Each recent version of note 1357 is 4 operations: a `COPY` of the lines before the append, two `ADD`s, and a `COPY` of its child. With its base row that is 5 rows, against 3,518.

The encoding was replayed, not only counted. Every list read in the read-time measurement below was rebuilt from its delta rows and compared with the copy's stored list, element by element: no difference in 12,401 lists at each of N = 128 and N = 32, from every version of note 1357 to whole trees at old checkpoints.

A second copy was measured too: an earlier draft of this record, written on 2026-11-27, used a smaller copy of the same notebook, taken that day just after a compaction (383.7 MB, 2,109,525 edges). On it, every one of 8,019 deltas was replayed in SQL with no wrong position, and a deliberately shortened `COPY` made the same check report one. Every number below is from today's copy unless it names that one. The scripts are numbered as steps in the SQL folder, which says how to run each.

### The bytes each scheme stores

Each scheme was built as real tables from the copy's objects and edges, `VACUUM`ed, and weighed with `dbstat` (steps 1-4). "BLOB keys" is today's 32-byte hashes; "integer keys" is lever 6's ids.

| scheme, 2026-11-28 copy | rows stored | BLOB keys | integer keys | most lists read for one version | worst read / its list's length |
|---|---|---|---|---|---|
| today, packed (control) | 10,833,270 | 793.2 MB | | 1 | 1 |
| **A, chain, N = 128** | **696,374** | **44.0 MB** | **9.4 MB** | **128** | **176x** |
| A, chain, N = 32 | 931,242 | 61.3 MB | 12.7 MB | 32 | 50x |

The largest read of any single version is 5,312 rows under every scheme: it is a full list stored once. "Worst read / its list's length" belongs to a small list deep in its chain, which reads up to 176 times its own length at N = 128. Roots are such lists, about 3.3 entries each, which is one reason the chosen design stores roots in full (writer rule 1, below).

The table measures the plain chain: every version a delta except every 128th. The chosen design adds writer rules that store some versions in full, and on this copy they bring the rows from 696,374 to about 676,000, so about 42.7 MB with BLOB keys (ESTIMATED in proportion to the measured 44.0 MB).

The 2026-11-27 draft also measured B, C and D on its smaller copy: star deltas grow with N (39.0 MB at N = 32, 72.4 MB at N = 128, against 19.0 and 15.9 for chains), and chunks of about 16 store 33.6 MB and cost about 202 rows per append to note 1357, against about 45 for a chain at N = 128.

### Reads, measured

The rule Paul set for slice C is that reads are measured before anything is built, and that a read a person would notice comes back to him. A cold resolver was written over the scheme tables (step 8): for each list it reads the object's rows, follows the base row recursively, and replays the operations in order. It keeps no cache between calls. Today's control reads the same object's full list from the copy. Times are Python on the laptop with SQLite's page cache warm, so the absolute numbers are an upper bound for the Crystal resolver; the ratios are what to read.

| what was read | today, p50 / max | N = 128, p50 / max | N = 32, p50 / max |
|---|---|---|---|
| one random stored version (3,000) | 0.02 / 1.9 ms | 1.3 / 6.9 ms | 0.24 / 2.0 ms |
| every version of note 1357 (632) | 1.4 / 1.9 ms | 3.9 / 6.8 ms | 1.6 / 3.3 ms |
| one root version stored as a delta (3,000) | 0.006 / 0.01 ms | 0.88 / 4.0 ms | 0.26 / 1.2 ms |
| a whole tree at the newest checkpoint (1,887 lists) | 47 ms in all | 120 ms in all | 100 ms in all |
| a whole tree at the middle checkpoint (1,854 lists) | 48 ms in all | 119 ms in all | 94 ms in all |

The root row measures roots stored as deltas; writer rule 1 stores them in full, so under the chosen design a root reads as fast as today. A historical read at N = 128 is three to five times slower than at N = 32, which matches what the storage review inferred. A whole tree, which is what checkout and revert read, costs about 0.12 s against 0.05 s today, because most of a tree's lists belong to notes that have not changed in a long time and sit near their chain's full list. The single slowest list is 7 ms. Neither is something a person would notice in burl-ui, so N = 128 stands without a question back to Paul. Nothing on the editing path reads a stored list: a note's text comes from `blocks` (ADR-0016 §3), and `#recompute_now!` hashes from those rows (`merkle.cr:2719`).

### What a chain keeps alive

A delta's base is one of its edges, so the collector keeps every base back to the chain's full list even when no root reaches it any more. On the copy, with checkpoints retired and only the live, pin and history roots kept (where a compaction ends up), N = 128 keeps **8,539 older versions** alive: 6.4 MB of their bodies, 98,138 of their edge rows, and 3,816 lines that later versions removed (1.6 MB). N = 32 keeps 4,412 versions, 125,120 rows and 2,885 removed lines (step 7). A line deleted from a note therefore stays in the file until that note's chain writes its next full list, up to 127 versions later, even after a compaction. History already keeps such a line in the daily and monthly checkpoints, so this lengthens a retention the file already has rather than adding one.

Machine and load for every number: the laptop (Intel Core Ultra 7 155U, 14 threads, 30 GB), `sqlite3` 3.50.4, Python 3.13.12, load average 1.4 to 4.6 from the fleet's other sessions. Each scheme build took 45 to 53 s.

## Decision Outcome

Chosen: **option A, chain deltas, a full list every 128 versions**, stored in today's `object_edges` table plus one new table, with today's 32-byte keys. On today's copy it stores 44.0 MB where today stores 793.2 MB, and an append to note 1357 stores 5 rows where today stores 3,518.

### What is stored

`object_edges` keeps its schema and its meaning for every object written as a full list: the whole list, `seq` 0 upward. Every row a file already holds is therefore a valid full list, which is what makes the migration a single `CREATE TABLE`.

A delta object stores three kinds of row:

- its base, as an `object_edges` row at `seq = -1` whose `child_hash` is the base object's hash;
- each `ADD`, as an `object_edges` row at `seq` = the operation's index, `child_hash` = the added child;
- each `COPY`, as a row of a new table at the same operation index:

```sql
CREATE TABLE edge_copies (
    parent_hash BLOB NOT NULL REFERENCES objects(hash) ON DELETE CASCADE,
    seq         INTEGER NOT NULL,  -- the operation's index, shared with object_edges
    base_seq    INTEGER NOT NULL,  -- first position copied from the base's list
    len         INTEGER NOT NULL,  -- how many consecutive positions
    PRIMARY KEY (parent_hash, seq)
) STRICT, WITHOUT ROWID;
```

A row at `seq = -1` is what marks an object as a delta. A `COPY` names positions in its base's *logical* list, and the base is named by hash, so the operation means the same thing in any file that holds that hash, however that file stores the base.

### When the writer stores a full list

The writer already holds the new list it is hashing, and knows the version it replaces: `note_hashes` gives a note's previous hash. It reads that version's list through `#edges_of`, computes the operations, and stores a delta only when every one of these holds:

1. **The object is a note.** Roots, guidance and annotations objects are always full lists. Roots average 3.3 entries, and stored as deltas they took 113,294 rows against 93,174 as full lists, so this rule *saves* 20,120 rows on the copy. It also keeps the live root readable by raw walks; see *Every raw walk, by what it means*.
2. **The base is a note version with the same tag** (the first netstring of the body, `burl-note-v7` today). On the copy, 12 deltas cross a tag (between `-v7` and `-v8`, the pair ADR-0056 uses for notes with large files); they become full lists. The rule keeps a future rehash from leaving old-tag objects inside current chains.
3. **The base's depth is below 127.** A full list has depth 0, and a delta has its base's depth plus one, so no delta is deeper than 127 and at most 128 lists are read for any version. Depth is found by following `seq = -1` rows, at most 127 primary-key reads. No column holds it.
4. **The delta is smaller than the list.** A delta's rows, base row included, must be fewer than the list's entries.
5. **The delta's `object_edges` row count differs from the list's length.** A build without this change reads a delta's raw rows as if they were its list, and its parsers refuse a list of the wrong length. A delta with exactly as many rows as entries would slip past that check and be misread. Rule 4 already prevents it: a delta's rows in both tables, plus its base row, are fewer than its list's entries, so its `object_edges` rows alone are too, and no separate check is written. On the copy, 156 deltas of the plain chain had as many `object_edges` rows as entries; rule 4 stores every one of them in full.
6. **The write is not `Merkle#rebuild!`, and the file is not a fork being built.** A rebuild writes the whole live tree from rows (`merkle.cr:3814`), as migration does, and stores full lists, so a migration's tag change starts every chain afresh. That alone does not keep a fork file free of chains. `Fork.build` makes ordinary writes before its rebuild (`fork.cr:351-403`: the `fork_of` and `home_ids` settings, a linked-notes folder, `sync_links!`, `keep_times`), and a note written twice there would get a delta second version. `#store` skips an object it already holds, so if the rebuild's object has that hash, the delta survives. So `Fork.build` rewrites every delta in the fork file as its full list (`EdgeLists.flatten!`) just before the collection that keeps only the fork's tree. A fork is built in one go and has no history worth chaining, so this costs nothing. A flag on the writer was not used, because `Merkle` handles are made per connection and a flag would have to reach each one.

Rules 1, 4 and 5 lower the stored rows; rule 2 adds 12 full lists. Together they leave the copy at about 676,000 rows.

`#store` already writes edges only for an object the store does not hold (`merkle.cr:3491-3500`). That rule becomes load-bearing here, because one hash must never have two representations in one file.

**Received objects take their base from slice B.** Slice B stores what a sync receives only through `Merkle#ingest!(hash, kind, body, children, base : String? = nil)`, where `base` is the version its wire delta was taken against, and B sends each note's versions oldest first. When `base` is given, the object is a note, and the base is stored, `#ingest!` uses it as the storage base under the rules above; otherwise it stores a full list. Slice B writes `#ingest!` against today's storage and slice C changes only its insides.

### How a version is read

`Merkle#edges_of` (`merkle.cr:1388`) becomes the resolver. With no `seq = -1` row it returns the rows as today; with one, it resolves the base's list (recursively, at most 127 deep) and replays the operations in `seq` order. It returns exactly the list it returns today, at every call. Its seven callers (`merkle.cr:2093`, `:2149`, `:2181`, `:2211`, `:2275`, `:2290`, `:2295`) do not change, and nothing outside `merkle.cr` calls it.

**The resolver does not trust the rows it reads.** The depth bound is a rule for writers, but a drain reads a file someone else wrote, and through serve that can be a phone's upload, damaged or forged. A base cycle or a chain deeper than 127 would otherwise recurse without end. So the resolver raises the drain's damage error, before any digest check, when:
- it would follow a 128th `seq = -1` row (this also ends any cycle);
- the object or its base is not a note;
- a `COPY` names positions outside its base's list;
- the operation indices are not exactly 0 upward, or an index appears in both tables;
- an object has `edge_copies` rows and no `seq = -1` row.

The same resolver reads home and the source, so these checks cover `Import.source_object` and `Import.check_new_objects!` with no second copy of the rules.

### Hashes stay the same

The hash is taken over the full list in memory, by `Blob.of`, before anything is stored, and the resolver hands every caller the full list. So every object, root and checkpoint has the hash a file without deltas would give it, and base discovery, drains, forks and slice B compare the same hashes. `#consistent?` and `#stale_notes` (`merkle.cr:3800`, `:3788`) recompute the live tree from rows and compare, which catches a wrong delta on the live tree. A wrong delta in history would not be caught that way, so the build adds a check that every delta, replayed, digests to its own hash.

### Every raw walk, by what it means

After this change a raw `object_edges` row set is no longer an object's child list. It holds the object's base, its added children, and nothing of what it copied. The copied children are reached through the base, whose own rows reach them, down to a full list. So a recursive walk over raw rows still reaches **a superset** of the tree: every object it reached before, plus the older versions that serve as bases. A walk that asks *what is reachable* stays correct. A walk that asks *what is exactly this tree* does not. Every raw walk in `backend/src` at `5ad378efa`, by what it asks:

| walk | asks | with deltas | change |
|---|---|---|---|
| `REACHABLE_CTE`, `merkle.cr:3956-3973` | reachable from any root | keeps bases alive, which is required | none |
| the garbage memo's walk, `merkle.cr:4274` | reachable | as above | none |
| `#gc_mark!`, `#gc_sweep!`, `merkle.cr:4420`, `:4458` (in-degree among garbage, `:4440-4472`) | reachable; delete parents before children | a delta goes before its base, since the base is its child | none |
| `#garbage_bytes`'s row count, `merkle.cr:4238` | bytes a garbage object frees | counts `object_edges` rows only, not `edge_copies`: an under-count, which fires the gate late (the safe side, per `:3998-4006`) | none |
| `Fork.held`, `fork.cr:683-706` | what only one pin keeps | superset on both sides | none |
| the superseded-tag purge, `migrate.cr:1236-1246` | parents of a doomed object, by reverse walk | a delta whose base is doomed is doomed too, which is right | delete `edge_copies` beside `object_edges` at `:1281` |
| `#live_tree_current?`, `migrate.cr:1438-1450`, run on every open | exactly the live tree's notes, and their tags | **wrong without writer rules 1 and 2.** It follows only children of kind `note`. A root stored as a delta would reach its older root through its base row; the filter drops it, so the top-level notes the root copied are never visited and a stale tree could read as current. Rule 1 keeps roots as full lists. Note bases are walked (a superset), and rule 2 keeps their tag equal to the version's, so they add no stale tag | none, given rules 1 and 2; a spec pins both |
| FORKCLOSURE's `ADOPT_SCOPE_SQL`, `import.cr:3031-3040` | the source's live tree, which a drain adopts | superset: it also adopts the source's chain bases that home lacks, up to 127 older versions per changed note | accepted: it is the history Paul's item 3 keeps on every machine, and copying a delta needs its base |
| `MISSING_CHILDREN_SQL`, `import.cr:3054-3060` | an adopted row naming an object neither file holds | the base row is checked like any child | none |

The two places that read rows *by position* are not walks; they move to the resolver, under *The copiers*.

### The copiers

Five places read or copy edge rows between files. All of them become **object-granular**: a hash's rows, in both tables, are written all or nothing, and only when home holds none for it.

- **`Import.source_object`** (`import.cr:2990-2999`) reads an object's list from home or the source with its own SQL. It reads through the resolver instead.
- **`Import.check_new_objects!`** (`import.cr:3166-3180`) checks each new object's rows numbered from 0 and refuses `seq -1` as damage. It checks the resolved list instead, and checks that the replayed list digests to the object's hash.
- **`Import.refuse_edges_under_held_objects!`** (`import.cr:3137-3150`, called from `.validate_adoption!` at `:2947`) requires the source's rows for an object home holds to equal home's. Two files may now store one hash differently, so the comparison cannot stay. It goes, and two things take over what it guarded, both in `.adopt!` below: home never takes the source's rows for an object home holds, and every object the scope gained after the checks is digest-checked.
- **`Import.adopt!`** (`import.cr:3117-3135`) fills `temp.burl_adopt` again under the write lock, with `INSERT OR IGNORE`, so the scope keeps every hash the first fill found. Nothing removes a hash home stored in the seconds between the checks and the lock. Today that is harmless, because `ADOPT_OBJECTS_SQL` keeps home's row and the edge rows are identical. With deltas it corrupts. Say home's burl-ui stores X in full in that gap, while the source holds X as a delta. `ADOPT_EDGES_SQL` then adds the source's `seq = -1` row and its `edge_copies` beside home's full list, and home's X resolves as a broken delta. So, under the lock and before `ADOPT_OBJECTS_SQL`, `.adopt!` deletes from `temp.burl_adopt` every hash `main.objects` holds. The refill can also add hashes the first fill left out: home held them during the checks, so `.check_new_objects!` never saw them, and home's garbage collection removed them before the lock. Today `refuse_edges_under_held_objects!` compared their rows with home's. Now `.adopt!` resolves each one from the source and checks it digests to its own hash, still inside the lock, and the drain refuses as damaged if one does not. They are rare, because they need a collection to run during the drain, so the check costs nothing on a normal drain.
- **`ADOPT_EDGES_SQL`** (`import.cr:3048-3052`) gains the same statement for `edge_copies`. After the deletion above, both statements copy only for hashes home did not hold when the lock was taken.
- **`Fork.adopt!`** (`fork.cr:255-285`) and **`Fork.stamp_home!`** from **`Fork.tree_rows`** (`fork.cr:420-431`, `:620-638`) copy every edge row with `INSERT OR IGNORE`. With deltas that corrupts in the same way: if home stores X in full and the fork stores X as a delta, the fork's base row and operations insert beside home's rows. Both become object-granular, and copy `edge_copies` too. `stamp_home!` runs in one transaction, so it skips every parent that already has rows at home. `Fork.adopt!` copies in chunks of 1,000 rows, each its own transaction, with a `Fiber.yield` between them so burl-ui's frame can run (`fork.cr:240-250`, `:286-305`). A burl-ui write can land in any of those gaps, so the decision cannot be made once. Instead, a chunk never splits one parent's rows, and inside each chunk's transaction a parent is skipped when home already has rows for it in either table. A parent with no rows at home and its object row present is fine to copy: `#store` writes an object and its edges in one transaction, so home holding the object without rows means it took the object from this copy, and the rows that follow are the same object's.

An adopted delta's depth at home can exceed 127 when home stores its base deeper than the source did. Every copier ends by rewriting such a delta as a full list, through one shared helper.

**Snapshots** (`Database#publish_snapshot_to`, `database.cr:2668`, a `VACUUM INTO`) copy the whole file, deltas and bases together, and need nothing.

### Across builds

The format step is v38, which no release carries yet. `Migrate.run` decides each step by probing the schema, not by `user_version`, and what stops a build writing a file it does not understand is `SchemaKnowledge`: a file holding a table or column this build's `schema.sql` does not declare has every write refused (`write_transaction.cr:484`, `schema_knowledge.cr:41-60`). `edge_copies` is such a table for every build without this change.

| exchange | result |
|---|---|
| a v37 file (any release) opened or drained by this build | migrates to v38; every existing row is a full list, so it reads and merges exactly as before |
| a v38 file from a master build without this change | `#to_v38` creates `edge_copies` when absent, beside slice B's tables; the file reads and merges exactly as before |
| this build's file opened by v1.78 or v1.79 (v37) | read-only, as for any v38 file |
| this build's file opened by a master build without this change | read-only, because `edge_copies` is unknown to it |
| two files of this build that store one hash differently | merge exactly as two full-list files do: same hashes, same bases, and the copiers above are object-granular |

**What an older build reads before it refuses to write.** Its garbage collection stays correct, because base and added children are `object_edges` rows. Its reads of a delta are wrong: it takes the base row and the `ADD` rows for the list. Every parser refuses an object whose edge count differs from the counts its body declares (`.parse_note`, `merkle.cr:1125`; `.parse_root_object`, `:1280`; `.parse_guidance`, `:1249`; `.parse_annotations`, `:1204`), so such a read fails loudly as an unreadable version. Writer rule 5 removes the one way it could pass: a delta whose `object_edges` row count equals its list's length is stored as a full list.

**A v38 file's other tables also need converting.** The stickers table changed shape after master builds had stamped files v38 (`stamps` lost `block_stable_id`, `dx_cells` and `dy_rows` for `x` and `y`), and `#to_v38` creates `stamps` only when absent, so such a file keeps its old columns and every write is refused. A v38 converter must reshape what an earlier v38 build created, not only create what is missing. That repair belongs to the stickers work; `edge_copies` is new, so creating it when absent is enough.

**The migration** creates `edge_copies` in `#to_v38`, after slice B's tables, and declares it in `schema.sql` after `sync_peer_roots`. It creates the table only when no `object_edges` row has `seq = -1`. A file with such rows and no `edge_copies` has lost the table, and filling it in empty would turn every delta's copied children into silent gaps. So the migration refuses that file as damaged, naming the table. It rewrites no row.

**`burl-backend stats`** reports `object_edges` as a count of that table's rows (`stats.cr:92-98`, `:266`; printed by `cli.cr:1288`). The meaning stays rows, but after this change the figure no longer sums every list, and it leaves out `COPY` rows. So `stats` gains an `edge_copies` row count beside it, and its comment says that neither figure is a sum of list lengths. Existing history stays as full lists until it ages out through the checkpoint cascade and compaction, and new versions are written as deltas from the first write. Re-encoding existing history at migration was rejected: it would rewrite the whole store on open to buy what normal use buys within days.

### Integer keys stay out

Integer keys would shrink the remaining edges by about a factor of five: 44.0 MB to 9.4 MB on today's copy at N = 128, about 35 MB of a file that is mostly attachments and bodies. They cost the most of anything here: `objects` needs a stable `INTEGER PRIMARY KEY`, so the migration rebuilds it and every row that names it; ids are local to a file, so every copier translates through hashes; and a migrated file's rows stop being valid as they stand. They would hold the v1.80.0 tag, which already waits for this slice. This record leaves them out. Whether they come later is burl-coordinator's to schedule, as their own slice with their own format step.

### Build order

One slice, landed as one change, in this order: `edge_copies` in `schema.sql` and `#to_v38`; `#edges_of` as the resolver, with its refusals of damaged rows and the replay-digest check; the five copiers made object-granular, including `.adopt!`'s scope deletion and its digest check of objects the refill added; the migration's refusal of a lost `edge_copies`; and last, the writer that stores deltas, with its rules. The copiers must land with the writer, not after it. Once a file holds a delta, today's `Fork.adopt!` or `stamp_home!` would insert its rows beside home's full list for the same hash and corrupt it. A writer switch that stores only full lists lets everything before it be tested while every file stays readable by today's code.

### What the build is measured against

Each item is checked on a `.backup` copy of `burl.burl` or in a spec, and the handover quotes the number.

1. **An edit costs what it changes.** Appending one line to a note of about 3,500 lines, two levels down, stores at most 30 edge rows across the note and its ancestors when no chain is at a full list (on the copy, 5 rows for the note, plus each ancestor's delta and the root's full list of a few entries). The 128th version of a chain stores its full list.
2. **Every version reads back byte-identical.** On a migrated copy driven by at least 500 synthetic writes across several notes, every object reachable from any root reads through `#edges_of` exactly as on the same copy built without deltas, and digests to its own hash.
3. **Mixed files merge as full-list files do.** A drain from a file holding deltas into a file holding only full lists, and the reverse, give the same merged notebook, conflicts included, as the same drain between two full-list files. The same holds for `Fork.adopt!` and `stamp_home!` when home stores a hash as a full list and the fork as a delta, and the other way round. A delta adopted deeper than 127 is rewritten as a full list.
4. **Reads stay bounded.** No version reads through more than 128 lists. Measured in the built Crystal resolver on the copy, cold: a single list's worst read and a whole tree at the newest checkpoint, against this record's 7 ms and 0.12 s. If a single list takes over 50 ms or a whole tree over 1 s on the laptop, it goes back to Paul before merge.
5. **Older files open and convert.** A v37 file and a v38 file written by a master build without this change open, gain `edge_copies`, and read and merge as before.
6. **The writer rules hold.** A spec writes a root, a guidance object, a note across a tag change and a rebuild, and finds each stored as a full list. A mutant that lets a root be stored as a delta turns `#live_tree_current?`'s spec red. A fresh fork holds no `seq = -1` row and no `edge_copies` row. Amended in the build (2026-11-28): no path through `Fork.build` writes a note twice today. With `flatten!` removed, a 47-note fork (children, grandchildren, 20 linked notes, guidance, under three sets of choices) held 0 delta rows, and each note was stored once. So the fixture this item named does not exist, and the mutant that removes `flatten!` survives as an equivalent one. `flatten!` stays as the guard for the first build path that does write a note twice.
7. **A drain never mixes forms under one hash.** A spec stores X in full at home after `.validate_adoption!` and before `.adopt!` takes the lock, with the source holding X as a delta. Home's X still reads back as its full list and digests to its hash. A mutant without the scope deletion turns it red. A second spec removes a held object from home in the same gap, and gives the source a damaged delta for it. The drain refuses as damaged.
8. **The resolver refuses forged rows.** Drains from sources carrying a base cycle, a chain 129 lists deep, a delta whose base is a block, a `COPY` past its base's end, and `edge_copies` rows with no base row each refuse as damaged, within a second, before any merge.
9. **A fork adoption survives writes between its chunks.** A spec runs `Fork.adopt!` with a chunk size of 1, and stores at home, in the yield after the first chunk, a hash the fork holds in the other form. Home's copy reads back as its own form, and no parent has rows in both forms.
10. **A lost `edge_copies` is damage.** Opening a file that has `seq = -1` rows and no `edge_copies` table refuses with an error naming the table, and leaves the file as it was. `stats` prints `edge_copies` beside `object_edges`.
11. **The file shrinks.** On a copy, after a day of synthetic writes and a compaction, `object_edges` plus `edge_copies` is reported against the same run without deltas.

### Consequences

- An append stores rows in proportion to what it changed: 5 for note 1357's version between full lists, against 3,518.
- Edge storage on today's copy goes from 793.2 MB to 44.0 MB at N = 128, plus about 7 MB of rows and 8 MB of bodies kept alive as bases after a compaction.
- Hashes, roots, sync, drains, forks and snapshots are unchanged in every comparison.
- A historical read opens up to 128 lists: about 1.3 ms for a typical version and 0.12 s for a whole tree (Python, cold). The editing path reads none.
- A deleted line can stay in the file for up to 127 further versions of its note, even after a compaction.
- The import and fork copiers change and never store two forms under one hash, even when home writes during a drain or between a fork adoption's chunks. Raw walks are classified, and two of them rely on writer rules. The build adds a replay-digest check, and a resolver that refuses damaged or forged rows instead of trusting them.
- A note read's guidance cascade resolves every ancestor's list, so on the perf fixture a read of a long note under 17 delta-stored ancestors cost about 15 ms over master: read.large 60.4 ms against the gate's 60 in the v38 batch's re-check (2026-11-29). `Merkle#edges_of` therefore keeps each list it resolves from a delta, in one store per process, bounded at 131,072 entries in all, oldest dropped first. A list is kept only once it digests to its hash, so it is right in any file the process holds (`burl router` holds several); one that does not digest is read again each time, and a full list is never kept. The cost: rows damaged after a correct read of the same object stay hidden from that process until it restarts. Damage there at the first read still shows, and `EdgeLists.resolve`, which damage checks and attached files use, keeps nothing.

## Pros and cons of the options

**A, chain deltas.** Good: the fewest rows per write and the fewest bytes of every scheme with bounded reads; garbage collection unchanged. Bad: a read replays up to N lists; bases stay alive until their dependents go; copiers need a depth repair.

**B, star deltas.** Good: every read opens at most two lists. Bad: a delta grows with its distance from the full list, so storage rises with N (72.4 MB at N = 128 on the 2026-11-27 copy, against 15.9 MB for chains), and every write rewrites the drift since the full list. Rejected on bytes.

**C, chunked lists.** Good: no chains, no bases kept alive, and chunks dedupe across notes. Bad: an append rewrites the whole chunk list, about 134 to 202 rows for note 1357; it stores about twice A's bytes; and `REACHABLE_CTE` and the sweep gain a chunk level. Rejected on the per-write cost, which is what Paul asked to fix.

**D, integer keys only.** Good: a factor of five with no new read path. Bad: every write still stores every edge. Not chosen; see *Integer keys stay out*.

**E, a hash over chunks.** Good: storage and hashing share one structure. Bad: every object's hash changes, so every root, base and fork pin in every existing file changes, and old and new files would share no history. Rejected because the hashes must stay.

**F, reverse deltas.** Good: the newest version reads without a replay. Bad: each write still writes the whole new list and rewrites the old one, so the write cost stays proportional to the note. Rejected for the same reason as D.

**G, leave it.** Compaction and thinning return the space after the fact, and every write still stores its whole tree's lists and holds them for at least an hour. Rejected by Paul's ruling.

## What this does not decide

- How long a process keeps a resolved list beyond its entry budget; see *Consequences* for what it keeps and why.
- Whether a compaction step later rewrites, as full lists, reachable deltas whose bases only chains keep, to release the 8,539 kept versions.
- Integer keys, as above.

## References

- **plan 247.** burl.burl note 247, *PLAN -- notebook size: where a .burl's bytes go, and what compression would buy*; slice C (DELTAEDGES) under *Storage across machines, slices*, and the 2026-11-28 rulings under it; *DELTAEDGES measurements, 2026-11-27*; lever (6) in section 3.
- **Paul's rulings.** 2026-11-27, *"clearly we don't need a complete snapshot on each write"*, *"it should only hold the diff of what changed"*; storage review item 3 (every machine keeps its cascade) and item 4 (N = 128); 2026-11-28, *"Delta edges are in 38 as well no need for mid release veraions"*.
- **the copy.** `sqlite3 -readonly ~/repos/burl/burl.burl ".backup ..."`, 1,172,672,512 bytes, `user_version` 37, 10,833,270 edges, 299,208 objects, 1,207 checkpoints; 2026-11-28 09:54; deleted after measuring.
- **the 2026-11-27 copy.** 383,676,416 bytes, `user_version` 37, 2,109,525 edges; the draft's options B, C and D were measured on it.
- **the SQL and scripts.** [`0063-delta-edges-sql/`](0063-delta-edges-sql/), steps 0-10, with how to run them.
- **slice B.** burl.burl note 1930, *DESIGN -- SYNCDIFF: a sync moves only what the other side lacks, history included (plan 247, slice B)*, section *The storage seam with DELTAEDGES*; table slice `b8215e200` on `lane-syncdiff`.
- **FORKCLOSURE.** plan 247 slice A, merged in `5ad378efa`.
- **the stickers reshape.** `5abe533c5`; [ADR-0062](0062-a-stamp-is-a-row-anchored-to-a-block-and-travels-with-the-file.md).
- **ADR-0016.** [0016](0016-sync-stable-ids-and-content-blocks.md), §3, §5, its 2026-08-15 addendum and its 2026-09-14 amendment.
- **ADR-0025.** [0025](0025-migration-steps-are-guarded-by-the-schema.md) and its amendment: the schema, not the number, guards writes.
- **ADR-0026.** [0026](0026-merkle-roots-are-named-roots-with-lifecycles.md), *Pruning, and what `garbage_bytes` means*.
- **ADR-0056.** [0056](0056-a-large-files-name-is-hashed-in-new-note-tags-only-for-notes-that-hold-one.md), the `-v7`/`-v8` note tag pair for notes with large files.
