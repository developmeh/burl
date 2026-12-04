# 0066. A deleted note carries its own field, and only deleted notes change tag

## Status

**Accepted** (2026-12-03, burl-coordinator; plan 285 DELETEGUARD, slice F1). This record decides how the file marks a note as deleted and how that mark travels: schema v39, and four new note tags. It is for whoever next adds a field to a note's hash, and for whoever cuts the release that carries it. Code facts were read on lane-history at `4befe812d`. The plan and the measurements are in note 2110 under plan 285. The design behind it is note 2081.

It amends [ADR-0052](0052-annotations-are-a-per-note-object-keyed-by-line.md)'s two-tag rule, which [ADR-0056](0056-a-large-files-name-is-hashed-in-new-note-tags-only-for-notes-that-hold-one.md) already extended once, and it extends 0052's delete guard.

Paul has ruled the product side in REVIEW 2082 Q1: a deleted note is marked by a field of its own, carried by sync, and burl 1.80.2 and the phone open the notebook read-only until they are updated. burl-coordinator ruled the serialization (option B of note 2110, refined to B1 below) and the release order, on 2026-12-03.

## Context and Problem Statement

Slice D1 marked a deleted note by reusing `archived` and telling Deleted from Archive by position: a note under the Deleted section, found by its well-known `stable_id`, was deleted. Position does not travel as a state. Each burl derived it, so an older burl's drain could leave deleted notes editable on its side, and Archive and Deleted shared one flag. A Restore after a restart un-archived every archived note in the subtree, because the file never recorded which notes had been archived first (`deleted.cr:112`).

`archived` is inside a note's hash. That is why it travels by drain and sync. The same has to be true of `deleted`. Three questions follow:

1. Which serialization carries the new field?
2. What does a burl that predates it do with a file that has it, both on open and on sync?
3. What happens to notes already deleted in D1's shape?

## Decision Drivers

- A field inside the hash, carried by sync (REVIEW 2082 Q1).
- Older burls open the notebook **read-only**, never refuse to open it, and never change it (REVIEW 2082 Q1; ADR-0025; #563). burl-mcp 1.80.2 is the one exception found: it rewrites the delete guard (Consequences).
- Nothing in the file's history is lost to the change. Restore reads a deleted note's old place from the history point the delete names (`delete <stable_id>`), and HISTORYVIEW is to be built on that history.
- Four note tags are current today: `burl-note-v7` (plain), `-v8` (annotated, ADR-0052), `-v9` (named large files, ADR-0056) and `-v10` (both). Every reader asks `Merkle.note_tags`.

## Considered Options

- **A. A full bump.** Every note is serialized in a new tag that carries `deleted`, as v6 did for `archived` (#538).
- **B. Only deleted notes change tag.** A note with `deleted` set is serialized in a deleted twin of its current tag, `-v11` to `-v14` mirroring `-v7` to `-v10`, and its body is otherwise the same bytes. Every other note keeps its bytes.
- **B1. B, and the Deleted section note is serialized in its twin too**, from the first delete on.
- **C. One new tag for deleted notes**, with explicit markers for annotations and named entries.

## Decision Outcome

Chosen: **B1**.

A rehashes every note, and every older object becomes superseded. `Migrate.drop_superseded_objects!` then removes them along with the checkpoints that name them: 94 `-v5` objects and a pinned checkpoint on #563's file. Restore of anything deleted before the bump loses its old parent. C keeps the history but adds a second way of saying "annotated", against ADR-0052's rule that the tag is the marker.

B keeps the history and the rule, but on its own it breaks the driver "never refuse to open". An older build's open sweeps every object in a tag it does not read, and it skips the sweep only when a **live** note, or the live root, is in a newer tag (`settle_object_store!`, `live_tree_from_the_future?`). A notebook whose deleted-tag objects survive only in history looks current to it. That happens after Empty Deleted, or after Delete for good. Measured with the installed 1.80.2 on a scratch copy that held one `-v11` note object in history only: the open dropped it, and the file changed. ADR-0052's delete guard would stop the drop, but only by making the open fail outright. That is not read-only.

B1 closes that gap with an object that is always live. The Deleted section is created by the first delete and never removed; `Deleted.empty!` keeps it. With the section in a deleted twin tag, every notebook that has ever had a delete holds a live `-v11`-family object. The same 1.80.2, on a copy with one live `-v11` note, said "this file was written by a NEWER burl than this one. Opening it read-only". The file's sha256, `user_version` 38 and its 7 objects were unchanged. A notebook with no delete ever made has no new tag anywhere, and opens read-only on the schema alone (below).

### 1. The field

`notes.deleted INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1))`, with the change trigger and a partial index, `notes_deleted_idx` (`WHERE deleted = 1`), so the bell's reads keep their covering indexes, as schema step **v39**. It is set on a deleted note and every note under it, and on the Deleted section itself. Archive and Deleted no longer share `archived`. A note that was archived and is deleted keeps `archived` untouched, and Restore clears `deleted` only.

### 2. The tags

`burl-note-v11`, `-v12`, `-v13` and `-v14` are the deleted twins of `-v7` to `-v10`. Each is its twin's body under another tag: the tag is the marker, as `-v8`'s is for annotations (ADR-0052), and no body field says "deleted". A note with `deleted = 0` serializes in its current tag, byte for byte. `Merkle.note_tags` lists all eight, and each reader already goes through it.

### 3. The delete guard

`objects_keep_annotated`, the trigger ADR-0052 stored in the file, also refuses to delete a `-v11` to `-v14` note object outside this build's collectors. With B1, an older build never reaches its sweep on a notebook that has a delete. The guard is the second line, for a file B1 has not covered, such as a copy edited by hand.

### 4. Notes deleted in D1's shape

`to_v39` converts them once: every note under the Deleted section, and the section itself, gets `deleted = 1`. Every note under the section gets `archived = 0`. Those notes rehash into the new tags; nothing outside Deleted changes bytes. It cannot recover a note that was archived before D1 deleted it, because D1 kept that only in the session's undo step. Such a note comes back un-archived on Restore, which is the loss D1's own Restore already has.

## Consequences

- **burl 1.80.2 and every earlier release since 1.56.0 open a v39 notebook read-only**, burl-ui, burl-mcp and the phone alike. With no delete ever made, the schema guard does it: `SchemaKnowledge` sees a column it does not declare. Once a note has been deleted, the live section in a new tag does it, before any sweep.
- **burl-mcp 1.80.2 changes a v39 notebook it opens, by narrowing the delete guard.** Measured 2026-12-04 on scratch copies (plan 285 F2, note 2132): its writes are refused, and the file still changes. `objects_keep_annotated` goes back to 1.80.2's own text, which lists `-v8` to `-v10` and not the deleted twins `-v11` to `-v14`. Nothing else changes: notes, objects and roots are as they were, and `user_version` stays 39. The cause is a migration step that runs at every `user_version` and replaced the guard whenever its text differed from the build's own, so a newer, wider guard read as stale. 1.80.2's burl-backend `open` leaves the file byte-identical; burl-ui and the phone open through the same `Migrate.run` as burl-mcp and are expected to do what it does. **No history is lost to it**: the guard is the second line. The first is B1's live-tree check, which stops 1.80.2's sweep of tags it cannot read on any notebook with a delete, and `SchemaKnowledge` refuses 1.80.2's compaction, and so its `gc!`, before it runs. The next v39 open puts the wide guard back, so a notebook switched between 1.80.2 burl-mcp and a v39 build has the guard rewritten on each switch. **From v1.81.0 on, the step never narrows a guard** (F1b, `Migrate.guard_replaceable?`): it replaces the stored guard only when the kinds and tags it lists are a subset of this build's, so a later release's wider guard is left byte-identical. 1.80.2 itself cannot be fixed; the release notes ask for every install and every agent session to move together.
- **The release order is fixed: the v39 install comes before any v39 burl-ui opens this repository's `burl.burl`.** The step cannot be undone, and the lanes' `burl-burl` MCP server is the installed `burl-mcp`. If burl-ui migrates the file first, every lane's notebook writes stop until `~/.nix-profile` is v39. The same one-way step went wrong on 2026-11-18, when a master `burl-mcp` took `burl.burl` from v33 to v34 (CLAUDE.md). burl-coordinator carries this onto the release checklist when F1 lands.
- **Drains to an older peer are refused from the first v39 open, not only once a note has been deleted.** Before any delete, the schema guard refuses them: the older build's `SchemaKnowledge` names `notes.deleted` and `notes_deleted_idx` and drains nothing. After a delete, the section's object is in a new tag and travels with the tree, and the older build refuses with "the source was written by a NEWER burl than this one, so nothing was drained" (`Import.check_new_objects!`). Either way it applies nothing. Drains from an older peer into a v39 notebook still apply. This is accepted because F1 ships on the desktop and the phone in the same release, and tags are held until it does (burl-coordinator, 2026-12-03).
- Every query that hides deleted notes must keep the Deleted section's own row, through `Deleted.section?`, because the section reads `deleted = 1`.
- A fifth note feature added the same way doubles the tags again, to sixteen. That cost is accepted here for the two precedents. The feature after this one should weigh C.
- **LAN sync between 1.80.2 and v39, measured on copies over loopback with the installed 1.80.2 and an F1 build, 2026-12-03.** The served notebook was v39 with a deleted note; the peer was a v38 copy of it. Each case recorded both files' sha256 before and after. No file was corrupted or half-applied in any of them.
  - D1, 1.80.2 `pull` from a v39 host: **1.80.2 crashes**, exit 1, with an unhandled `Burl::Merkle::Error` ("a received object declared note opens with "13:burl-note-v11,", which is not a note tag") and a backtrace. Both files were unchanged, and nothing was left at the destination. This is the crash F1 cannot fix in 1.80.2, and the reason for the release order above. From F1 on, `Merkle#ingest!` raises `FromTheFuture` for a tag from the future, and `pull` refuses in one line that says "written by a NEWER burl" (`ingest_from_the_future_spec.cr`). A future tag bump meets that sentence, not a crash.
  - D2, 1.80.2 `send` to a v39 host with nothing new: "nothing to do there", exit 0. The peer was unchanged. The host's sha256 moved; its notes did not change.
  - D2b, 1.80.2 `send` with a note made on the 1.80.2 side: the v39 host merged it, with 0 conflicts. The peer was unchanged.
  - D3, v39 `pull` from a 1.80.2 host: rebuilt and reported "no changes"; the host was unchanged.
  - D4, v39 `send` to a 1.80.2 host: refused with 409, exit 1, on the schema guard (`notes.deleted`, `notes_deleted_idx`). The 1.80.2 host's `/sync/up` had already refused the `-v11` objects ("written by a NEWER burl"). Both files were unchanged.
- **A 1.80.2 phone meeting a v39 home fails each sync with an error and does not crash.** This is read off the source at tag v1.80.2, not measured on a device. The phone's down path stores each received object through `Merkle#ingest!` inside `SyncExchange.apply!`'s write transaction, so the `-v11` object raises before anything is written, and the transaction rolls back. libburl's `answer` rescues every exception into an `error:<message>` string, and the app shows that message on the sync the person started. Nothing retries on its own, so there is no crash loop. Answers waiting on the phone are sent before the pull, so each sync sends them again; home drains them as a no-op. From F1 on, the same path raises `FromTheFuture`, and the message says "written by a NEWER burl" (`ingest_from_the_future_spec.cr`).
- Still to measure on a copy: burl-ui 1.80.2 opening a v39 notebook.
