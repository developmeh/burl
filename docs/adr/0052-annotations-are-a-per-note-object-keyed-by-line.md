# 0052. Annotations are a per-note merkle object keyed by line, retired and followed by triggers on `blocks`

## Status

**Accepted — 2026-10-05.** The coordinator ruled every proposal below as
recommended (decisions 3-7) and **replaced decision 2's tag bump with two
note tags**. **The delete guard (A1, at the foot) awaits Paul's ruling
against a return to the single bump; the lane does not merge before it.**
See *Rulings, 2026-10-05* at the foot, which wins where the
text above it disagrees. The decisions are kept as proposed, because what
was believed is part of the record.

As proposed: written by lane-ann1 for plan 185 (*annotations*), slice 1,
which covers storage, the API, travel and the MCP read. Measured against
master `b00b6594`. Paul has ruled the carrier, the payload, the author,
retire-on-delete, follow-on-re-mint and read-only MCP, and this ADR
restates those rulings without reopening them. The coordinator ruled the
hash membership. Decisions 3-6 were undecided proposals, and each carries
its options.

## Context

Measured at `b00b6594` unless it says *recalled*.

**Already ruled (plan 185, "Ruled by Paul, 2026-10-04" and "Answered by
Paul in burl, 2026-10-05"):**

- The carrier is a per-note side-car object keyed by line `stable_id`,
  following guidance's pattern. `rich_spans` is out.
- The payload is `text`, `author`, `at` and a snapshot of the line's text.
  The snapshot is taken once, when the remark is written, and never
  updated. There is no `re` and no state.
- `author` is `DeviceId.current` alone.
- A deleted line **retires** the annotation: `retired_at` is set and the
  row is never deleted.
- A line that is re-minted is **followed**, the way
  `WriteConflicts.retarget!` follows it.
- `at` and the snapshot are inside the object hash, and `retired_at` is
  outside it (coordinator, from the reasoning at `merkle.cr:602-604`).
- The MCP reads annotations and does not write them. Slice 5 waits on the
  trust plan.

**Guidance is the precedent, and it is a note-tag bump.** A note's
guidance is an object of its own kind (`GUIDANCE_TAG = "burl-guidance-v1"`,
`merkle.cr:314`). The note names it with a `+`/`-` marker in its body
(`merkle.cr:635-645`) and with edge 0 (`#recompute_now!`,
`merkle.cr:2143-2166`). A note without guidance writes `-` and no edge
(`merkle.cr:2860-2866`). Adding that marker moved `NOTE_TAG` to
`burl-note-v7` (`merkle.cr:310`). `Merkle::Diff` lists `guidance` as a
field (`merkle_diff.cr:45`, `:230`). `Import` carries it for a note that
only theirs changed and merges it for a note both sides changed
(`import.cr:2177-2188`, `:2264-2287`). Its rows are rewritten at
`import.cr:2720-2730`. `Checkout.apply!` restores them
(`checkout.cr:376-396`). `Migrate.to_v23` creates the table and widens
`objects.kind` with `widen_object_kinds` (`migrate.cr:3337-3355`).
`grep -rln guidance_blocks backend/src ui/src` finds exactly guidance.cr,
import.cr, migrate.cr, checkout.cr, conflicts.cr, merkle.cr and
ui/src/burl_ui/app.cr. That list is the map of the files this ADR has to
touch.

**A tag bump has a known cost.** History roots in the old tag cannot be
reverted to (`merkle.cr:1785-1830`, measured for v5→v6 and v6→v7, with
`play.cr:100` as the one surface that reaches it). A drain between a
pre-bump and a post-bump copy refuses as "from the future"
(`merkle.cr:1225-1249`). v7 accepted both costs. This ADR accepts them a
second time and states that here.

**Re-minting is one statement, in one place.** `UPDATE blocks SET ...
stable_id` occurs only at `blocks.cr:684`, inside `Blocks#replace_all`.
That is where `WriteConflicts.retarget!` is called (`:686`).

**Line deletion is not one place.** `DELETE FROM blocks` appears in
`Blocks#append_paragraph` (twice), `Blocks#delete`, `Blocks#replace_all`,
`Blocks#reconcile_on`, `Blocks#restore_all`, `Import#write_blocks` and
`Checkout.apply!`. Notes' `ON DELETE CASCADE` deletes blocks too.
`WriteConflicts.sweep!` is called from only three sites:
`Blocks#replace_all` (`blocks.cr:695`), `Blocks#reconcile_on` (`:932`) and
`Notes#delete` (`notes.cr:1605`). `WriteConflicts.revive!` is called from
one site, `notes.cr:678`. Copying that call pattern would copy its gaps.

**The table already carries its guarantees in triggers.** The three
`blocks_materialise_*` triggers (`schema.sql:442-485`) keep `notes.body`
right "about the table, not about the API" (`schema.sql:450-456`). That
includes writes from stock `sqlite3`.

**The MCP read envelope is #511's.** `write_hit_lines`
(`mcp/tools/reads.cr:312-366`) answers `{count, offset, truncated,
requested, lines: [...]}`. Each row carries `note_id`, `note_title`,
`line`, `text`, `heading` and `heading_level`. The heading comes from
`MarkdownHeadings.enclosing`, and it is `null`, never omitted, for a line
before the first heading or in a note that is not markdown.

**The schema is at 26** (`schema.sql:1791`, `migrate.cr:249`).
`Blocks.new_stable_id` is `UUID.v7.hexstring` (`blocks.cr:189`).

## Decision

### 1. Storage: one table, keyed by note *stable id* with no foreign key

```sql
CREATE TABLE annotations (
    id             INTEGER PRIMARY KEY,
    stable_id      TEXT NOT NULL UNIQUE,
    note_stable_id TEXT NOT NULL,
    line_stable_id TEXT NOT NULL,
    author         TEXT NOT NULL,
    at             TEXT NOT NULL,
    line_text      TEXT NOT NULL,
    text           TEXT NOT NULL,
    retired_at     TEXT
) STRICT;
CREATE INDEX annotations_note_idx ON annotations (note_stable_id);
CREATE INDEX annotations_line_idx ON annotations (line_stable_id);
```

`line_text` is the snapshot. Each annotation has its own `stable_id`, so
two annotations on one line are two rows that can both land (decision E).

### 2. Travel: `burl-note-v8`, an `annotations` object, and `annotation` members

- `NOTE_TAG` moves to `burl-note-v8`. A second `+`/`-` marker follows
  guidance's marker. A note with annotations names the annotations object
  in the edge after the guidance edge, if there is one, and before the
  blocks. A note without annotations writes `-` and has no edge, the same
  rule `merkle.cr:2860-2866` gives for guidance.
- `ANNOTATIONS_TAG = "burl-annotations-v1"`: a count, with the members as
  edges, in `(at, stable_id)` order. That order is deterministic, and it is
  the flat time order Paul ruled for replies. The object carries no note
  id, for the reason `serialize_guidance` gives.
- `ANNOTATION_TAG = "burl-annotation-v1"`: `stable_id`, `line_stable_id`,
  `author`, `at`, `line_text`, `text`. Every field is a `net`. The object
  has no edges. **`retired_at` is not in it.**
- `objects.kind` is widened with `'annotations'` and `'annotation'`.
  `Merkle::Diff` lists `annotations` as a field. `Merkle#compute`, the
  rebuild, `#recompute_now!`, `Checkout.apply!` and `Import` read and write
  the annotations the same way they handle guidance.
- Migration 27 creates the table, its indexes and the triggers in
  decision 3, and widens the CHECK. The rehash at the end of `Migrate.run`
  then fires off the new tag, as it did for v22 and v23.

### 3. Retirement and following are triggers on `blocks` *(proposed)*

```sql
-- follow: the only stable_id UPDATE is the re-mint at blocks.cr:684
AFTER UPDATE OF stable_id ON blocks
  UPDATE annotations SET line_stable_id = NEW.stable_id
  WHERE line_stable_id = OLD.stable_id AND retired_at IS NULL;
-- retire
AFTER DELETE ON blocks
  UPDATE annotations SET retired_at = <now>
  WHERE line_stable_id = OLD.stable_id AND retired_at IS NULL;
-- revive: a line back under its own id (undo, restore_all, a reconcile's re-insert)
AFTER INSERT ON blocks
  UPDATE annotations SET retired_at = NULL
  WHERE line_stable_id = NEW.stable_id AND retired_at IS NOT NULL;
```

A retired row does not follow, for the reason `retarget!` gives at
`write_conflicts.cr:263-266`. Writing an annotation row sets `retired_at`
when its line does not exist at that moment, which covers a drained row
whose line did not arrive. A row that already exists keeps its local
`retired_at`.

- **Triggers (recommended).** Cost: three triggers, each an indexed
  `UPDATE` per changed block row, plus DDL bytes, which the goldens
  re-record for anyway. Buys: every one of the nine delete sites above,
  the note cascade, `Import`, `Checkout`, undo, and raw `sqlite3`, all
  with no caller able to forget. Fails: loudly, in the spec that deletes a
  line through each path.
- **Calls beside `WriteConflicts.retarget!/sweep!/revive!`.** Cost: about
  four call sites. Buys: the code reads alike. Fails: silently, on the six
  delete sites that do not sweep today.

**Pick: triggers**, because the delete sites are many and the re-mint is
one statement, which is the case `blocks_materialise_*` already argued.

### 4. Keyed by `note_stable_id`, with no FK *(proposed)*

`guidance_blocks` has `note_id ... ON DELETE CASCADE`. Here that cascade
would **delete** annotations when a note is deleted, and undoing the
delete would bring the note back without them. That breaks ruling D.
Without the FK, a note delete cascades its blocks, the retire trigger
retires the annotations, and `restore_all` revives them. The cost is that
a note deleted for good leaves retired rows with no note. They are
invisible to a per-note read and harmless otherwise.

### 5. The snapshot is taken by the backend, inside `annotate`'s transaction *(proposed)*

`Notes#annotate(note_id, line_stable_id, text, author = DeviceId.current)`
reads `blocks.text` for that line under the write lock. It refuses with
`ArgumentError` if the line is not in that note, and it stores the text
it read. `author` is a parameter so that specs can name one. No MCP path
passes one in, because there is no write tool.

- **The backend reads the stored line (recommended).** Buys: the snapshot
  is always the text the anchor named when the remark was written. Fails:
  if the UI has an unflushed edit on that line, the snapshot is the
  pre-edit text. Slice 2 must flush before annotating, and that is
  slice 2's problem.
- **The caller passes the text.** Buys: the snapshot matches what is on
  screen. Fails: silently, because the snapshot can then disagree with the
  line the id named.

### 6. The conflict shape: **no conflict kind in slice 1** *(proposed; decision E is undecided)*

No slice of plan 185 has an edit verb. Slice 1 adds annotations, slice 2
adds them from the gutter, and slice 5 adds them over the MCP. So `text`,
`author`, `at` and `line_text` are immutable, and the only field that can
legitimately differ between two copies is `line_stable_id`, through
following. A drain merges per annotation `stable_id`:

- **Union.** An annotation present on either side lands. Nothing is ever
  dropped, including one that a revert removed on one side. This is
  ruling D's "never deleted".
- **Anchor.** A three-way merge on `line_stable_id`. If one side moved it,
  that side wins. If both sides moved it to different lines, the anchor
  whose line exists in the merged body wins. Mine wins if both exist, and
  mine if neither does, in which case the trigger retires it. No row is
  queued. This is the silent misplacement Paul accepted with *follow*.
- **Any immutable field differs: refuse the drain**, naming the
  annotation. No burl writer can produce that state. Only a hand-edited
  file can. The drain is one transaction, so home is left untouched.

Options:

- **No conflict kind (recommended).** Cost: none now. Buys: no dead
  resolver. Fails: loudly, as a refused drain on a tampered file.
- **Build E's scalar conflict on `text` now.** Cost: widening the
  `merge_conflicts.block_set` CHECK (a table rebuild), a
  `Conflicts.resolve!` arm, and merge-report output, all for a state no
  writer reaches. Buys: readiness for an edit verb that has not been
  asked for. Fails: as untested code, since nothing can fire it.
- **Keep mine silently on an immutable-field mismatch.** Cost: none.
  Fails: silently.

If an edit verb is ever ruled, E's scalar conflict on `text` is the shape,
and its first step is the `block_set` widening.

### 7. The MCP read: `burl_annotation_list` *(the id scope is proposed)*

Arguments: `id` (a note, optional; omitted means the whole file),
`include_retired` (default true, because retired annotations are the ones
the snapshot exists for), `offset` and `limit`. The answer is #511's
envelope: `{count, offset, truncated, annotations: [...]}`, in reading
order (note, then line ordinal, then `at`), with retired annotations last.
Each row carries:

`stable_id, note_id, note_title, line_stable_id, line, line_text,
line_snapshot, heading, heading_level, text, author, at, retired_at`

`line`, `line_text` and `heading` are the line *now*, and they are
**`null`, not omitted**, when the annotation is retired. `line_snapshot`
is always present. The tool is a pure read. Retirement was settled by the
trigger at write time, so the read writes nothing.

- **`id` optional (recommended).** Buys: one call answers "where did Paul
  leave remarks?", which is the feedback channel the 2026-09-13 ruling
  asked for. Cost: a whole-file query.
- **`id` required.** This matches `#annotations(note)` exactly. An agent
  then has to know which note to ask about.

## Consequences

- Every note rehashes once, on the migration to 27. History roots written
  in `burl-note-v7` cannot be reverted to under this build, and a drain
  between a v7 copy and a v8 copy refuses. These are v7's costs, a second
  time.
- A new table, two indexes and three triggers change the fresh-file page
  count. **Every render golden re-records**, because the footer paints the
  file size. That is recorded last, after lane-md3 lands.
- `retired_at` does not travel. A receiver computes its own retirement
  from its own blocks, so two copies never conflict over when each one
  noticed a line had gone.
- Rows for a note deleted for good linger, retired. Nothing in slice 1
  shows them.
- **Not decided here:** the UI (slices 2-4), the dismissed state for
  orphans (slice 3), an edit verb, and any MCP write (slice 5).

## Rulings, 2026-10-05 (coordinator)

**Decisions 3-7 are accepted as recommended.**

- **3 (triggers).** Each path gets a spec: a deleted line retires, a
  re-minted line follows, and an undo revives. At least one of those
  paths must be one that does not call `sweep!` (`Import#write_blocks` or
  `Checkout.apply!`), and the trigger's mutant must be shown red.
- **4 (no FK).** Rows left behind by a note deleted for good go on plan
  185's backlog as a compaction sweep. That sweep is not built here.
- **5** and **7** are accepted as written.
- **6 (no conflict kind).** Accepted: union by id, the three-way anchor
  merge, and refusal on a differing immutable field. **Decision E's
  scalar conflict on `text` stays the shape for the day an edit verb is
  ruled**, and the first step of that work is widening
  `merge_conflicts.block_set`.

**Decision 2 is replaced: two note tags, and no bump for an unannotated
note.** The bump above would have made every v7 history root
unrevertable and refused every drain between v7 and v8 copies, on Paul's
own notebooks, for notes that carry no annotation. Instead:

- **An unannotated note serialises exactly as `burl-note-v7` does, byte
  for byte.** It gets no new marker and no new edge, and nothing
  rehashes on the migration to 27.
- **An annotated note serialises as `burl-note-v8`**: the v7 fields
  unchanged, with the annotations object as the edge after the guidance
  edge, if there is one, and before the blocks. The tag says which shape
  the bytes are, so v8 needs no `+`/`-` marker: a v8 note always has
  exactly one annotations edge. `.parse_note` accepts exactly these two
  tags and still refuses every other one.
- **`Merkle.note_tags`** is the single place that lists both tags, and
  every reader that used to assume one note tag goes through it. At
  `b00b6594` those readers were `Migrate`'s `current_tag_prefixes` and
  `SUPERSEDED_PREDICATE` (where a missed v8 is destructive),
  `Merkle.note_prefix` (which `squash_note!` and `note_object_hashes`
  use, and which fails silently), `Merkle.other_note_tag?` (which
  `Guidance#object_for` uses; a missed v8 would make every unannotated
  note's guidance vanish), `Migrate.live_tree_current?`,
  `#tag_mismatches` and `.accepted_tags`, and `ALL_TAGS`. The list is
  re-enumerated on the tree that lands, and the commit carries the final
  list.
- **An old build fails safe.** A build that knows only v7 opens a file
  holding one or more v8 notes read-only, through #563's
  `live_tree_from_the_future?`. Its drain refuses with `FromTheFuture`
  only when it has to parse an annotated note.
- **Specs required:** v7 identity, hashing a real fixture (a `.backup` of
  `burl.burl`) on master's code and on this code and asserting the bytes
  are equal; the #563 path; all six readers; and mutants shown red for
  `drop_superseded_objects!`, `squash_note!` and `Guidance#object_for`.

The *Consequences* above that describe the bump (every note rehashing,
unrevertable v7 roots, refused v7/v8 drains) are **withdrawn** for
unannotated notes. For annotated notes they still hold.

## A1: an older build deleted v8 history on a bare open (measured 2026-10-05)

**The two-tag ruling above had a data-loss path**, found by burl-ff
reading the source and then measured. 1.59.0's `#563` future check
(`live_tree_from_the_future?`) reads only the live notes' tags and the
live root's tag. A file whose live tree is all v7 but whose history holds
v8 objects (a note annotated, checkpointed, then deleted; a revert to
before an annotation; a drained copy like that) looks current to it. Its
open-time `drop_superseded_objects!` then sweeps every v8 object and
annotation object, and everything that names them. That runs in
`Migrate.run`, *before* `SchemaKnowledge.remember!`, so the schema-27
write guard is not up yet.

Measured with the installed `burl-mcp` 1.59.0, sending `initialize` only,
against `.backup` copies of `burl.burl` that this build had annotated:

| fixture | before | after 1.59.0's bare open |
|---|---|---|
| A: annotated, saved, note deleted (v8 in history only) | 105926 objects, 804 checkpoints, 2 history | 105922 objects, 803 checkpoints, 1 history: **4 objects, a checkpoint and a history root gone**, file changed |
| B (control): annotated note still live | 105926 / 803 / 1 | unchanged, "READ-ONLY", byte-identical |
| A with the live root retagged `burl-tree-v4` (a candidate fix) | 105926 / 804 / 2 | **worse**: 5 objects, 3 checkpoints, a history root and the live root gone |

The root retag fails because, read off source, 1.59.0's `#to_v18` probe
drops a live root not in its `ROOT_TAG` before the future check runs.
Only a live v8 note trips that check, and whether one exists depends on
content. So nothing hashed can tell an older build "a v8 object exists
somewhere" without two copies of the same content hashing differently.

### The delete guard (built; Paul to rule, see plan 185)

`objects_keep_annotated` is a `BEFORE DELETE ON objects` trigger stored
in the file. It raises on deleting a `burl-note-v8` note or an annotation
object unless a row is present in `object_delete_allowed`. **An older
build runs triggers stored in the file**, so its drop aborts and its
migration rolls back. This build's two collectors, `Merkle#gc!` and
`#squash_note!`, insert the row and delete it again inside their own
transaction, so a crash can only leave the table empty, which is the
guarded state. `Migrate`'s own drop never sets it. `widen_object_kinds`
reinstalls the trigger whenever the guard table exists, because
rebuilding `objects` drops its triggers.

Measured on the final build, with the same 1.59.0 and fixtures:
- **A:** 1.59.0 exits 1 with "this file holds annotations written by a
  NEWER burl", and objects, roots and file bytes are unchanged. Its
  stderr still announces the drop it was about to make, because the
  announcement precedes the DELETE.
- **B:** read-only, unchanged.

**The cost:** a file whose v8 objects exist only in history cannot be
*opened* at all by an older build. It is not offered read-only, because
read-only is unreachable for the reasons above. A file with a live v8
note still opens read-only, and a file with no v8 anywhere is
unaffected.

**The alternative:** return to the single `burl-note-v8` bump for every
note. Older builds would then be read-only on every migrated file, and
the v7-history and v7/v8-drain costs return. The coordinator has put
this choice to Paul as a burl question at the foot of plan 185, with the
guard recommended. The guard is its own commit so that either answer is
a clean swap. **The lane does not merge before he answers.**

Specs: `annotations_guard_spec.cr` replays v1.59.0's drop SQL verbatim
(v7-only prefixes, five kinds). It covers: a positive control with no
guard (the history is lost); the guarded abort (every table unchanged);
`gc!`'s bypass (an unreachable v8 object is collected); an unreachable
v7 object deleting freely; and a real `sqlite3` process SIGKILLed while
holding the allow row, after which the reopened file is guarded. The
mutants were run by hand: neutering the trigger turns the abort and crash
examples red, and dropping the bypass insert turns `gc!` red.

**A2** (follow on a positional re-mint lands a remark on whatever line
now holds the index) is the cost Paul accepted with *follow*. It is
pinned by name in `annotations_spec.cr`.
