# 0056. A large file's name is hashed, in new note tags only for the notes that hold one

## Status

**Accepted — 2026-11-18**, by Paul's answers on plan 430, recorded by
burl-tables. Written against master `928532e8` and built as NH-1 against
`dae12bab`. His answers:
- **D1-A:** *"(a) Yes, in the pending v34: hash its name, one migration
  rebuilds the tree, every copy takes the release; S1-2 then ships"*.
- **D1-B:** *"(a) Accept it"*. A large-file note's history from before
  the upgrade cannot be reverted to.
- **N1:** *"(iii) Treat it as a rename, settled once: the drain asks
  which name the file keeps, then renames it everywhere, so both copies
  agree"*.

burl-coordinator approved the design, which follows ADR-0052's pattern,
and split it in two:
- **NH-1** is this record's mechanism, and v34's release gate.
- **NH-2** is N1's question in the resolver, frames first.

**One claim here was corrected by measurement.** This record first said
a drain could never carry a large file's rename, even with the name
hashed. `drain_namehash_spec`, written first and run on hash-only code,
shows otherwise. A file one note holds arrives renamed: the drain deletes
the old row, the orphaned `files` row is collected, and the add stores
one under theirs' name. A file two notes share does not arrive renamed,
because its row is never orphaned. Decision 6 is for that case.

## Context and Problem Statement

A large (tier-2) attachment keeps its filename in `files.name_hint`
(`backend/db/schema.sql`). A note's hash covers its attachments through
`Merkle#attached_of` (`merkle.cr:1775`), and for a large file that means
its content hash, role and mime only (`LinkedEntry`, `merkle.cr:466`).
**Its name is in no hash.** A small file's is (`FileEntry`, `:456`), and
so is a shortcut's.

A drain looks at a note's attachments only when the base and theirs
differ in `attached` (`import.cr:3332`). So a large file's rename never
drains. This was measured on 2026-11-18 by `drain_attachment_rename_spec`:
a rename in a copy, drained home, leaves home with the old name. A small
file and a shortcut, the controls, arrive renamed. The same blindness
gives a drain no true base name, so `Import.base_attachments` borrows
one from whichever side it finds first (`import_attachments.cr:127`).

Two features wait on this. S1-1's rename rewrites the links that name the
file, and those links do drain, so a large file a link names is held and
refused for now (option B, `Verbs::AttachmentRename`). S1-2 (*"Rename it
everywhere"*) renames only large files, and is held behind D1-A.

## Decision

**1. Only a note holding a large file changes tag** (ADR-0052's pattern).
- A note with no `note_files` row serialises exactly as now, under
  `burl-note-v7`, or `-v8` if annotated, byte for byte. It does not
  rehash, and its history is untouched.
- A note with one or more large files serialises under `burl-note-v9`,
  or `-v10` if annotated. These are v7 and v8 with one change: each
  linked entry also writes its `files.name_hint`.
- `LinkedEntry` gains `name : String?`, nil when parsed from a v7 or v8
  object.

**2. All four tags are current.** v7 and v8 are not superseded, so
`drop_superseded_objects!` (`migrate.cr` ~1155) drops nothing it did not
drop before. Every pre-upgrade object stays readable: history, pins, and
the base of every outstanding published copy.

**3. The rehash is guarded on data, not on a version.** A tag change
carries no `user_version` bump (`migrate.cr` ~1104). Today
`live_tree_current?` (`migrate.cr:1312`) asks only whether live note
objects carry a current tag, and under this design a large-file note
still in v7 would pass. It gains a second, symmetric question (burl-support's
review): is any live note object in the wrong pair of tags? That is v7 or
v8 for a note with a `note_files` row, or v9 or v10 for a note with none.
If so, `rebuild_tree` runs. Annotation is decided when the note is
serialised, so the predicate does not need it. It catches:
- the first open of a pre-upgrade file;
- a large file attached by an older build, which can still write a file
  whose live tree holds no v9 note;
- any path that changes `note_files` without rehashing the note: a
  drain's `remove_attachment`, `conflicts.cr:603`'s delete by name, and
  the `note_files` garbage-collection triggers.

**3a. Every writer of `files.name_hint` rehashes every note holding the
file.** With the name hashed, that is an invariant. At `928532e8` there is
one such writer, `attachment_names.cr:29` (the rename, which S1-2 makes
touch every sharer). The other three are inserts of a new row
(`attachments.cr:417`, `import_attachments.cr:431`, `strip.cr:291`). A spec
asserts that a shared rename changes every holder's hash.

**3b. The trigger an older build obeys covers the new tags.**
`OBJECTS_KEEP_ANNOTATED` (`migrate.cr:4139`, and `schema.sql`) refuses to
delete a `burl-note-v8` object unless deletion is explicitly allowed. It
is ADR-0052's guard against an older build's `drop_superseded_objects!`,
and it lives in the file, so old builds obey it. Its `WHEN` reads a fixed
16 bytes (`'12:burl-note-v8,'`). It gains v9 (16 bytes) and v10
(`'13:burl-note-v10,'`, 17 bytes). Without that, a file whose v9 or v10
objects survive only in history, with no live v9 note, would pass an
older build's `live_tree_from_the_future?`. That build would then sweep
them, and every root and pin above them. It is changed in `schema.sql`,
and a file holding the older guard has it replaced on open, whatever its
version: `Migrate.to_v27` compares the stored trigger with the constant.
So it needs no version step and no place in v34. It must still ship in
the same release as v34, which an older build refuses up front.

The trigger's message changes too. Today it says *"this file holds
annotations written by a NEWER burl than this one"*, which is wrong for a
large-file note. It becomes "this file holds history written by a NEWER
burl than this one; upgrade burl to open it". When the trigger fires, an
older build's open fails with that sentence and changes nothing
(`annotations_guard_spec`, "aborts 1.59.0's drop"), so no drain is ever
reached.

That is also why burl-support's H1 needs no code of its own. H1 is a
newer-tagged base held in home's *history* while its live tree is current,
met by an older build's drain. It was measured on 2026-11-18 by editing
the store by hand: the drain raised a raw `Merkle::FromTheFuture`, and the
preview's mirror open dropped the history and refused with "the fork pin
… is missing here". But no real file reaches that state:
- where the trigger covers the tag, the open fails first;
- where it does not, the open drops that history (T1), and the "fork pin
  missing" refusal is T1's later symptom.

Decision 3b closes both.

**4. A drain uses the base's own name when it has one, and never guesses
a side when it has none.** `base_attachments` names a chunked base entry
from `e.name`. A base written before the upgrade has no name. Then, if
mine and theirs agree on the name, that is the base name. If they
differ, the entry queues as an attachment conflict, "always ask",
instead of borrowing mine. Borrowing would revert a rename made on
either side since the upgrade (burl-support's review: one local rename
is enough). That repairs D1b both going forward and across the upgrade.

**6. A drain recognises a large file renamed on one side**
(`Import#rename_large_files`, run per note before the filename match).
It pairs a large file by digest when mine and theirs name it differently:
- **The base names it as mine does,** so theirs renamed it: `name_hint`
  is set, which renames it for every note holding it. That happens only
  when every home note holding the file is one theirs also holds under the
  new name, since theirs rewrote the links only in its own holders, and no
  holder already has another attachment by that name, in any tier.
  Otherwise the pair is queued like the next case (burl-support's NH1 and
  NH2: a home-only holder's link would break, or a note would hold two
  attachments of one name).
  One race is accepted (burl-support, read off source): a link to the old
  name that home ADDED since the base, in a holder theirs renamed
  everywhere, survives the body merge as written and names a file no
  longer called that. Closing it needs each holder's base body in the
  pre-check. It is on plan 430's backlog for NH-2, whose resolver can ask
  instead.
- **The base names it as theirs does,** so mine renamed it: mine stands.
- **Otherwise mine stands and the pair is queued** as an attachment
  conflict. That covers both sides renaming it differently, a base with
  no name, and the same bytes attached under two names in two copies
  (N1). NH-2 turns that row into "which name does this file keep?".
- **Until NH-2, "take theirs" on such a row is refused** with a sentence
  saying so. The existing take-theirs would re-attach the same bytes
  under mine's own name, which is no answer. "Keep yours" works, and
  keeps the shared file.

**5. Lift option B's hold.** `AttachmentRename#refuse_large_with_links!`
goes, and `drain_attachment_rename_spec`'s large-file example flips to
"arrives renamed". S1-2 ships after this.

## Every reader of the note tags (re-enumerated at `928532e8`)

ADR-0052 found that missing one reader is destructive (A1: an older build
deleted v8 history on a bare open). Each one below gets a spec, and a
mutant shown red where the reader can fail silently.

- `merkle.cr`:
  - the tag constants and `NOTE_TAGS` (`:334`, `:359`, `:371`) and `.note_tags` (`:378`, a 2-tuple today);
  - `.serialize_note`'s tag choice (`:706`);
  - `.parse_note`'s accept list and `has_annotations` (`:1104`, `:1107`);
  - `.other_note_tag?` (`:1432`);
  - `.tag_prefix` for `"note"` (`:1484`) and `.tag_prefixes`;
  - `ALL_TAGS` (`:1500`), which feeds `tag_from_the_future?` (`:1540`);
  - `.accepted_tags` (`:1636`);
  - the tag list at `:1852`;
  - the note-tag test at `:2167`;
  - `#restated` (`:2430`).
- `migrate.cr`:
  - `current_tag_prefixes` (`:1218`, a 9-tuple that becomes 11);
  - `SUPERSEDED_PREDICATE` (`:1245`). A `CASE` yields one value per kind,
    so four note tags need a third and a fourth `CASE` in its `NOT IN`
    list (each `ELSE ''`), or a restructure to
    `kind = 'note' AND prefix IN (?,?,?,?)`. The mutant to show red: drop
    v10 from the bind list, and v10 objects are deleted on open.
  - `note, note8 = Merkle.tag_prefixes("note")` at `:1219` and `:1326`
    destructures exactly two. With four prefixes the extras are not
    bound, and the new build's own next open would drop every v9 and v10
    object. They become four names, or iterate the array (burl-support).
  - `live_tree_current?` (`:1312`), with decision 3.
  - **`OBJECTS_KEEP_ANNOTATED`** (`:4139`, and `schema.sql`): the trigger
    of decision 3b, a fixed-width tag read stored in the file. burl-tables'
    first grep missed it; burl-support's review found it.
- `merkle.cr:1686` `note_prefixes` maps over `tag_prefixes("note")`, so it
  is correct once the array grows.
- `import.cr:607`: the kind-to-tag map.
- `import_attachments.cr:127`: `base_attachments`, decision 4.

burl-support also searched, finding nothing more:
- `"burl-note-v` and `burl-note-v[0-9]` across backend, ui, scripts, nix and tools;
- every `tag_prefixes(` caller;
- `NOTE_TAG`, `ANNOTATED_NOTE_TAG` and `note_prefix` outside merkle and migrate;
- the UI, the CLI, `play`, `strip` and `html_export`.

`Seen`, the history readers and `squash_note!` hold no tag literal and
no `tag_prefixes` call, but were not read line by line.

## Consequences

- **An older build fails loud.**
  - It opens a file holding a v9 or v10 live note read-only, and prints "written by a NEWER burl than this one ... upgrade burl" (`live_tree_from_the_future?`).
  - Its drain of such a copy refuses with `Merkle::FromTheFuture`, giving the same advice (`Merkle.refuse_tag`), when it parses a large-file note.
  - A v34 copy also carries `recipe_acceptance`, which an older build refuses up front as schema it does not recognise.
  - A file whose v9 or v10 objects survive only in history (no live v9 note) passes an older build's open. Their history is then kept only by decision 3b's trigger, which the file carries. **So "same release as v34" is a hard condition**: if ADR-0056 shipped without the trigger widened, or v34 without ADR-0056's trigger change, an older build could drop that history.
  - `burl-mcp` takes the same open path.
  - **Measured 2026-11-18** at `928532e8`, on a copy whose one large-file note was moved a note tag ahead (`burl-note-v9`, as a v33 build will see a v34 copy):
    - `Import.report`, `import_from!` and serve's `/receive` (HTTP 409) all refuse;
    - home is unchanged;
    - the scratch open prints "this file was written by a NEWER burl than this one. Opening it read-only".
  - **The refusal's wording misleads.** It opens "the source's object store is damaged, so nothing was drained -- … is not a burl-note-v7 object (tag \"burl-note-v9\") -- this file was written by a NEWER burl". The import wraps `Merkle::FromTheFuture` as damage, and "damaged" comes first. This record adds: `Import` refuses `FromTheFuture` with its own sentence ("the source was written by a newer burl; nothing was drained; upgrade burl"), with a spec.
  - **Measured, the hole decision 3b closes:** with the newer note in the copy's *history* only, not its live tree, this build's open of the drain's scratch copy printed "dropping 1 object(s) written in a superseded tag" and deleted it, and the drain went ahead. On a scratch copy that is harmless. On a bare open of a real file it is history loss, which is what the trigger stops for v9 and v10.
  - None of this is a silent re-sync.
- **A copy published before the upgrade still drains.**
  - Its base is v7 or v8 and readable.
  - Base against theirs differs for every large-file note (no names against names), so their attachments are planned.
  - When mine and theirs agree on a name, that is the base name, and nothing changes. When they differ, the entry queues as a conflict (decision 4), so a rename on either side is never reverted silently.
  - So a large file renamed at home with S1-2 queues one conflict on the first drain from a copy published before the upgrade (burl-support, read off source). Mine is kept, and the row says choosing the name comes later. That is the transition, not a bug: from a copy published after the upgrade, the base has the old name, and the drain keeps home's rename with nothing queued.
- **Pre-upgrade history of a large-file note cannot be reverted to.**
  - A whole-tree revert rebuilds and compares with the saved root. `#restated` takes attachments from the old object, which has no names, and the rebuild has them, so the revert rolls back.
  - This was read off source, not measured.
  - No surface reaches it today: `Database#revert_to!` has no caller in the app or the MCP.
  - Measured on 2026-11-18: 21 of Paul's 22 notebooks hold no large file. `burl-light.burl`, an old light copy, has 3 such notes, reached by up to 337 of its 345 saved roots.
  - Paul's answer to D1-B decides whether this is accepted or repaired. A possible repair is unmeasured: restate a missing name from the file's current `name_hint`, since a revert never touches attachment rows. Its catch (burl-support): after a rename, it restates the new name into a version from before the rename.
- **No `user_version` change, and no version step for the trigger.** A
  build replaces a stale guard on open, so the coordinator asked whether
  that cuts both ways: whether a build without NH-1 narrows the guard
  back. It does not:
  - **The compare-and-replace is new in NH-1.** Before it, `to_v27`
    created the guard only when absent (`unless trigger?`), so an older
    build leaves a widened guard as it is. (`widen_object_kinds`
    recreates the guard with its own constant, but only while it
    rebuilds an `objects` table from before that step, which a current
    file never needs.)
  - **Measured 2026-11-18,** with a file made by NH-1's build and opened
    by master `ddd6c02e`'s migrate, the build without NH-1:
    - A live `-v9` note opens read-only (`live_tree_from_the_future?`),
      writes refuse with `NewerFileRefused`, and the widened guard is
      still there.
    - `-v9` objects in history only (the large file detached, a
      checkpoint keeping the old version) make master's open try to
      drop them. The widened guard aborts that, the open fails with
      "this file holds history written by a NEWER burl than this one;
      upgrade burl to open it", and the `-v9` object is still in the
      file. Master prints its "dropping … went with them" lines before
      the aborted delete, so its log names a loss that did not happen.
  - ~~Read off source, not measured: a v33 build refuses a v34 file whole
    as schema it does not recognise (`recipe_acceptance`).~~
    **Corrected 2026-11-18, measured by burl-release** with the installed
    1.73.0 (a v33 build) on copies of a v34 file. **That claim was wrong:
    it does not refuse the file whole.**
    - It READS the file: `stats` exits 0.
    - It refuses WRITES: "this file's schema includes 1 object this build
      does not recognise (table recipe_acceptance)", exit 1, and the
      file is unchanged.
    - It refuses `report` and `merge`, and home is left unchanged.
    - burl-ui 1.73.0 lets you type, refuses the save, and keeps the text
      in `~/.local/state/burl/recovered`. That part is relayed from
      v1.73.0's release notes, not re-measured here.
    The conclusion below still holds: nothing that build does writes to a
    v34 file, so it cannot lose a large-file note's history. But it reads
    the file rather than refusing it.
  - So a release from master between v34 and NH-1 would not lose a
    large-file note's history. It would still ship a large-file rename
    that does not drain for a shared file. The release coupling stands
    for that reason, not for safety.

## Open: one name for many notes (N1, burl-support's review)

A large file's name belongs to its bytes, not to a note:
- `store_file` (`attachments.cr:399`) and `import_file`
  (`import_attachments.cr` ~424) reuse a `files` row by content hash and
  keep its `name_hint`. Inside one file that is consistent.
- Across copies it is not. Home holds bytes H as `x.pdf` on note R. A
  copy attaches the same H as `y.pdf` to note S. A drain brings S home
  onto home's row, named `x.pdf`, so home's S hashes with `x.pdf` and the
  copy's with `y.pdf`, and every later drain sees S differ.

**Measured 2026-11-18 at `928532e8`:** the first drain reports "1
attachment" and brings S's file home named `x.pdf`. The copy's `y.pdf` is
dropped silently, with no conflict. A second drain, after an unrelated
edit in the copy, reports 0 attachments, so nothing repeats: its base is
the copy as last drained.

With the name hashed, home's S and the copy's S then hash differently,
and nothing makes them agree. Paul would see nothing new. The silent drop
on the first drain is today's behaviour.

Asked as N1 on plan 430, three answers:
- **(iii)** Treat a different name for the same bytes as a rename, settled
  once: the drain asks, then renames everywhere, so the copies agree.
  This is recommended: it keeps *"Rename it everywhere"*, and the name is
  no longer dropped silently.
- **(i)** Leave it as today.
- **(ii)** Name a large file per note (`note_files.name`), which reopens
  Paul's S1-2 answer.

Not decided here.

**Amended 2026-12-12 (#418-b, plan 280): decided as (ii)'s storage.**
On 2026-12-08 Paul answered REVIEW 2402, which set (ii) against his
November (iii): *"Ship #418-b as built: each note keeps its own name
(recommended)"*. That answer is the later one, and it stands. Format v44
adds `note_files.filename` (the column is `filename`, not the `name`
written above), filled from `files.name_hint`, so every note object
hashes as it did before. `LinkedEntry#name` now reads that column. In
the case above, the drain brings S home as `y.pdf`, R keeps `x.pdf`,
nothing is dropped and nothing asks; `drain_namehash_spec` pins it. It
does not reopen S1-2: a rename still renames every note that shows the
same bytes under the same name, and a note that attached them under
another name keeps its own. (iii)'s question, built as NH-2, still
settles one note whose name for the file differs between the two sides.

## Specs required before merge

- **Migration:** a v33-era file with one large-file note and one plain note. Opened by this build, only the large-file note's hash changes. The plain note's object is byte-identical, and the plain note's revert still works.
- **Drain:**
  - a migrated copy and a migrated home: no spurious change;
  - a pre-upgrade copy into a migrated home: drains, with nothing renamed that neither side renamed;
  - a large-file rename now arrives (the flipped example);
  - the D1b case: a rename here plus an unrelated add there does not undo the rename;
  - across the upgrade: a pre-upgrade base, mine renamed after the upgrade and theirs not, gives a conflict, not mine reverted;
  - the N1 shape (same bytes, two names, two copies), as N1 is decided.
- **Hashing:** a shared rename changes every holder's hash (decision 3a).
- **Rebuild:** decision 3's predicate in both directions (v7 with a large file, v9 without one).
- **Old build:**
  - a crafted copy holding a `burl-note-v11` large-file note refuses with `FromTheFuture`, as an older build will treat a v9 note;
  - the trigger refuses to delete a v9 or v10 object, and refuses on a 17-byte `-v10` tag;
  - serve's `/receive` refuses too.
- **Every reader above:** a spec, and mutants red for:
  - `SUPERSEDED_PREDICATE`, with v10 dropped from its binds;
  - the two destructuring sites;
  - `live_tree_current?`;
  - `.other_note_tag?`;
  - the trigger's v10 arm;
  - `base_attachments`.
