# 0040. A pinned setting is document data, and it is a field of the forest root

## Status

**§6 built 2026-11-18** (plan 1501 slice 3b): a drain now merges file
settings. See *As built* under §6, which adds a rule for one side
deleting a key the other changed, the copy-local keys, a single repair
point for a layer above, and the report's count.

**Proposed — 2026-09-08.** Ticket
[#49](https://todo.sr.ht/~ninjapanzer/burl/49), slice 1. The two
decisions here that were Paul's to make were made on 2026-09-08 and are
recorded as his: §1 (a pin differs from a view) he ratified as drafted;
§9's default (record the font's *name*, embed only on an explicit
per-file opt-in) he chose from the two offered. Nothing is built yet.
The table shapes in §3 and §9 were reviewed before this was written and
are what `#to_v18` will create; the migration itself is gated
separately and is not implied by this document existing.

## Context

A `.burl` is one portable file
([0010](0010-single-portable-file.md)). #49 asks that it carry its own
presentation — font, size, wrap width — so that opening it elsewhere
looks the way it did here, and that the font *files* and the expected
sync relationships travel with it while credentials do not.

`ui/src/burl_ui/settings.cr` opens by saying the opposite:
preferences are "deliberately outside the `.burl` file (font size isn't
document data, and a setting should follow the person, not travel with
whichever database they happen to have open)". #49 is explicit that
this reasoning is not wrong, only that it answers a different question.
"18pt is comfortable for my eyes" follows the person. "This notebook is
code, render it mono at 14" is a fact about the notebook. Both are
true, of different settings, and sometimes of the same key — so the
answer is a precedence chain with per-key opt-in (§4), not a move.

Two earlier decisions constrain the shape, and this document has to
answer both rather than route around them.

**Where a database-level fact goes in the tree.**
[0016](0016-sync-stable-ids-and-content-blocks.md)'s 2026-08-25
addendum states the rule — *the tree is over notes, and everything in
it hangs off one* — and declined to build the second-child-kind
mechanism the dictionary would have needed, on four reasons of which
the structural one is that *the hash is half the mechanism and the
drain is the other half*: `Import.apply!` is note-shaped end to end.
Its 2026-09-08 amendment records that the population of candidates is
no longer one, that #49 inherits neither a yes nor a no, and that
reason 1 has to be argued on its own merits. §5 and §6 are that
argument.

**What a merge should do with presentation state.** `notes.view`
(#325, `#to_v14`) sits deliberately outside the content hash, and
`schema.sql` says why: *two files whose only difference is that one of
them is looking at the matrix have not disagreed about anything a merge
could resolve, and every answer to that non-conflict is somebody else's
screen changing under them.* #49 proposes the opposite for a pinned
font. 0016's amendment flags that both cannot be right about
presentation state and that whoever builds #49 owes an argument for why
a font differs from a view. Paul answered the question — it differs —
without the argument; §1 is the argument, and it was ratified.

The cost of the answer is what makes it worth writing down. If a
pinned font were a view, last-writer-wins would be off the table (it is
exactly "somebody else's screen changing under them"), and a settings
conflict would need a queue row, a conflict kind, a resolver pane and a
`Pending` shape — five surfaces, four of which are shaped for note text
and refuse anything else (`merge_conflicts.note_stable_id` is
`TEXT NOT NULL`; `Import.assert_conflict_kinds!` hardcodes `note` and
`block`, a guard #361 added on purpose). Because it is not a view,
per-key last-writer-wins is available, and #49 collapses to one
obstacle: the first non-note object under the root.

## Decision

### 1. A pin is an authored statement about the file; a view is state of the session

A **view** is a reading position: which rendering of unchanged text
this reader has open right now. It is per note, it is set by
navigating, it changes many times in a session, and its value on
another machine describes what *that* reader was doing. Reconciling it
across two files moves a reader, not a document.

A **pin** is an authored statement about the file: set once,
deliberately, for this file, with the explicit claim that the file look
this way wherever it opens. That claim is #49's headline. A view carries
no such claim — nobody expects the matrix to open on another machine
because they had it open here.

The test that separates them: **a pin is opt-in and survives the
session; a view is state *of* the session.** Nothing lands in
`file_settings` unless somebody sets it for this file (§4). A view is
written by the act of looking.

The consequence is owned rather than dodged. Yes, last-writer-wins on a
pin changes somebody's screen — to what the file's other author
deliberately set for the file, which is what they would have seen had
they opened the other copy. That is the same class of change as a
title arriving through a drain. `view`'s argument was that there is
*nothing to resolve*; two pins are two deliberate statements about one
document, there is something to resolve, and last-writer-wins is the
cheapest honest resolution.

**The boundary clause, which is what stops the exception spreading.**
Anything the app *observes* rather than is *told* stays outside the
file, on `view`'s own reasoning: `context_pane_width` (the app writes
down where the splitter was dragged), `recent_paths` (a list of other
files, and a leak of local paths), `idle_fps` and `composite_frames`
(properties of this machine's GPU and power budget). A key qualifies
for pinning only when a person states it *for the file*; a key the app
records about the person's behaviour never does.

### 2. Three kinds of state, three homes — and the secret one has no home in the file

| kind | examples | home |
|---|---|---|
| portable, document data | font family and size, wrap width, tab size, default note format | `file_settings`, hashed (§3, §5) |
| portable, bulky | the font files | `file_fonts` (§9), referenced from `file_settings`, blob outside the object store |
| local only | credentials, tokens, OAuth refresh, private keys, this device's identity (#48) | `Burl::Paths.config_dir` — `device_id`, `serve_host_key`, `known_hosts`, `settings.json` |

#49 says the split should be *hard to get wrong* — "separate tables,
not one bag with an `is_secret` flag someone forgets to set". The
strongest reading of that, and the one taken: **the secret side has no
table in the `.burl` at all, so it cannot be forgotten into it.** There
is no column to leave unset and no row that can be written to the
wrong place, because the file has nowhere for a token to go. #94's
`Burl::Paths` already owns the per-user directory those files live in,
and the precedence chain crosses between the two homes (§4) without
either learning the other's shape.

### 3. `file_settings`: what is hashed, and what is evidence

    CREATE TABLE file_settings (
        key        TEXT PRIMARY KEY,
        value      TEXT NOT NULL,
        updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
        device     TEXT NOT NULL
    ) STRICT;

`value` is the JSON scalar `settings.json` would hold for the same key,
as text — a decimal string for a number, `window` for the wrap default,
a theme id — so a value read out of the file and a value read out of
the per-user file are the same shape and the chain in §4 compares like
with like.

**Only `key` and `value` are in the hash.** `updated_at` and `device`
are last-writer-wins evidence, outside it, on the same terms
`notes.updated_at` sits outside `Merkle.serialize_note`: two files
whose pins agree have equal settings objects however and whenever each
side arrived at them. The two columns are read only in the one case
the base cannot settle (§6).

**No `CHECK` on `key`, and no closed set.** `notes.view`'s reasoning
applies whole: a key this build has no reader for must not stop this
build opening the file. The set of keys a build will *write* is
`Burl::FileSettings::PORTABLE_KEYS`, in code; a key outside it is
preserved through every drain and ignored by every reader, and the
first build that knows it reads it.

### 4. The precedence chain, per key, opt-in

    file setting (if the file has a row for this key)
      > settings.json (if the per-user file has this key)
        > built-in default

A key lands in `file_settings` only when somebody sets it *for this
file*. Until then every key resolves exactly as it does today, so the
behaviour `settings.cr` argued for survives for every key nobody
pinned, and a person who never pins anything sees no change at all.
Unpinning is a `DELETE`, and the file falls back one step.

Slice 1 pins `font_size`, `wrap_at`, `tab_size` and `theme`. `theme` is
pinnable by *shipped* id only, and `Burl::FileSettings#set!` **refuses**
`custom` rather than storing it: that name is a seventeen-colour palette
that lives in `settings.json`, and pinning the name without the colours
would pin nothing on the next machine -- a key that half-works is worse
than one that is absent. The palette travelling is a later slice, not a
restriction.

The pins are edited in a **"This file" section** under the person's own
rows in the settings panel -- Paul's choice, 2026-09-08, over a toggle
beside each row, because it keeps *follows me* and *travels with the
file* visibly apart. Each line is a state and one action (`Font size:
follows you · [pin 14]`, `Font size: pinned · [unpin]`); pin writes the
current effective value, so "pin what?" is answered by the number in the
button rather than by a value editor. **The section decides which layer
a row writes to; the row always edits the value you can see**: while a
key is pinned the row above shows the pin and editing it writes the
file, because editing what you see and having nothing change is the one
trap the design must not have. The section is the only place pin state
changes.

A known cost, recorded rather than compensated for: the panel is a
fixed-row list sized by its row count, so five more rows put the section
below the fold at the default window (16 rows against room for 14), and
a section below the fold announces itself to nobody. "Four *follows you*
lines tell a person the feature exists" was an argument for the
section, and it is halved. Bottom rather than top because something is
below the fold either way and the person's own rows are the common
case; a second discoverability mechanism is scope nobody asked for.

### 5. The settings object is a field of the root, not a child

`burl-tree-v1` is a tag, a child count and note hashes. `burl-tree-v2`
is a tag, an *optional settings hash*, a child count and note hashes:

    burl-tree-v2 , <settings hash or empty> , <n> , <note hash> ...

The settings object is `burl-settings-v1`: the tag, then every
`(key, value)` pair in key order as netstrings. A file with no pins has
no settings object and an empty field, so a file that never pins
anything hashes to something a `burl-tree-v1` reader would recognise
as the same forest with one more field in front.

**A field, not a member of the children list, and the reason is what
it saves.** `Merkle.parse_root` and `Merkle#root_children` keep
returning note hashes only, so three consumers that walk the root's
children as notes need no edit at all: `Merkle::Diff.between_roots`
(which hands every root child to `#note_object`, and would raise on a
settings object), `Checkout.apply!` (which upserts every root child as
a note), and `Migrate.live_tree_current?` (which joins the root's
edges on `kind = 'note'`). 0016's addendum sketched "the root's
children become the notes *and* one dictionary object" and listed
`Merkle::Diff` learning a non-note child as a cost; putting the hash in
its own field removes that cost rather than paying it. The hash still
goes into the root blob's `children`, which is what `object_edges` and
`Merkle::REACHABLE_CTE` are built from, so GC reaches it exactly as it
reaches a note.

`objects.kind` gains `'settings'`. That column is a `CHECK` in a
`STRICT` table, so widening it is a table rebuild, and `#to_v5` already
did precisely this to admit `'block'`: the probe reads the stored DDL
(`objects_allow_block?`), and `widen_object_kinds` is the rebuild.
`#to_v18` copies both. `Merkle.expected_tag` gets a fourth arm, which is
#387's one place. `#tag_mismatches` gets the fourth tag and one
distinction it did not have to draw before: every fork pin, checkpoint
and history root recorded before this bump is a `burl-tree-v1` object,
and the parser still reads it. Counting it beside a defect would print
the size of a file's history under the name of one; hiding it would
hide the next #387, which was found because a count showed something
unreadable. So `tag_mismatches` keeps reporting everything not written
in the current tag, and `TagMismatch#status` splits the count in two:
*unreadable* (no reader of that kind accepts the tag; the defect number,
expected to be 0) and *stale* (accepted under an older tag; a
rehash-pending number, large after any bump and decaying). `burl stats`
prints both. `Merkle.accepted_tags` is the list the split is decided
against.

### 6. The drain: per-key three-way, last-writer-wins where the base cannot decide, spliced before the rebuild

A drain diffs the base root's settings hash against theirs' and mine's,
descends only if they differ (the same saving the note diff makes), and
merges **per key** against the pinned fork base:

| base | mine | theirs | result |
|---|---|---|---|
| any | unchanged | changed | theirs |
| any | changed | unchanged | mine |
| present | absent | unchanged | stays absent — mine unpinned it |
| present | unchanged | absent | absent — theirs unpinned it |
| any | changed | changed, same value | that value |
| any | changed | changed, different | **the later `updated_at`; equal, the greater `device`** |

Deletion needs no tombstone, for the reason 0016's addendum gives for
words: with a common ancestor, "present in base, absent on one side" is
a delete. Only the last row consults `updated_at`/`device`, which is
why they can sit outside the hash. Nothing is queued, nothing reaches
`merge_conflicts`, nothing is asked of the resolver.

**Where it splices, and why the ordering question turned out not to
apply.** The previous lane recorded as its first open question whether
`Import.apply!`'s transaction could carry a non-note step without
disturbing the ordering 0016 §6 requires — titles settled before the
link graph is rebuilt — because `Notes#publishing` and
`Blocks#touch_or_defer!` enforce that ordering on the interactive write
path. Measured: **the drain uses neither.** `import.cr` contains no
call to either; `Import::Planner#apply!` writes `notes`, `blocks` and
`merge_conflicts` rows with plain SQL inside one `BEGIN IMMEDIATE`,
`Merkle#rebuild!` rehashes the whole tree at the end of it, and the
link pass (`notes.sync_links!` over every note) runs *after* `COMMIT`.
§6's ordering is satisfied by that post-commit pass and is not
something a step inside the transaction can disturb. So the settings
merge is one more thing the Planner does — after the note writes,
before `rebuild!`, so the merged root names the merged pins — and it
is in the Planner rather than beside it because `Import.report_on`
runs the identical `plan` + `apply!` on a mirror: a settings merge
outside the Planner would be a second differ, which is the one thing
that module exists to prevent. `Import.report` gains a count so a drain
can say what it would carry.

The one edit outside the Planner is in `Import.read_source`: theirs'
`file_settings` rows, read from the attached scratch beside theirs'
notes and blocks, as one more field of `Source`. That method is under
#388 and the field is added on top of #388's shape, not before it.

#### As built (plan 1501 slice 3b, 2026-11-18)

§6 was not built when this record was written, so until slice 3b a
drain carried no setting at all. ADR-0057 §3 measured that: a copy
pinned a font size and edited a note, and only the note arrived. It is
built now as described above (`FileSettings.merge`, called from the
Pass's `apply!`, so the dry run and the drain agree), with four
additions.

**1. A row the table above leaves out: one side deleted the key and the
other changed it.** The change stays. A drain keeps a note that one side
deleted and the other edited, and a pin follows the same rule. It could
not use the last row anyway: a deletion leaves no row, so it has no
`updated_at` to compare.

**2. Copy-local keys are never merged** (`FileSettings::COPY_LOCAL_KEYS`:
`fork_of`, `guidance_from_home`; burl-coordinator, 2026-11-18). Only
`Fork.write!` sets them, and they say what a fork *is*, not how the
notebook should look. The drain reads them off theirs' tree to shape a
fork's import (`Import.fork_shape`). A drain leaves both exactly as the
receiving file has them.

The direction that needs this was measured, and it is not the one first
argued. When home drains a fork, the base is the tree home pinned when
it wrote the fork, which already holds both keys. Merging per key, home
then reads "theirs unchanged, mine absent" and correctly takes nothing.
**When the fork drains home**, the same base meets a home holding
neither key, which reads as "theirs unpinned". Without the exclusion the
fork lost both keys: the drain carried 2 and left the fork with no key
at all. With `guidance_from_home` gone, its copy of home's guidance
became editable (`FromHomeRefused` no longer raised).
`fork_import_spec` holds the fork-drains-home case. A spec reads every
key `fork.cr` sets and requires each to be in the list, so the next
marker a fork writes is classified before it can drain.

**3. One call point for a layer above** (`FileSettings.after_merge`),
inside the drain's transaction and its dry run alike. It passes the
merge through unchanged today. ADR-0057 §3's strand repair for notebook
keys goes there with the key bindings plan's slice 4, which adds the
built-in default keymap as a parameter. The repair must not be a hook
that a program registers. A drain runs from the window's merge preview,
the CLI and the serve host, and the MCP server's merge report runs the
same Pass as a dry run. A hook registered by the UI would repair in the
first and not in the others, so two copies merging the same rows would
diverge, and the report would disagree with the drain. (Corrected
2026-11-18: this first said "a CLI or MCP drain"; no MCP tool drains,
measured by burl-keys2 at `6164318a`.)

**4. The count.** `Import::Report#settings_count` and
`Result#settings_carried` count the keys whose value or presence the
drain changes at home. The CLI prints `N file setting(s)` under its
counts, and the MCP report gains `settings_count`. `Report#empty?` is
false when only settings would change. The window's import preview does
not draw the count yet: that is a frame of its own (plan 285). Until it
lands, a drain whose only change is a setting shows zero counts in that
panel and still applies the setting.

**What a person notices**, key by key, now that every portable key
travels:
- `font_size`, `wrap_at`, `tab_size`, `theme`: a pin set in one copy
  shows up in the other after a drain, which is the point of #49.
- `guidance_enable`: turning guidance off in one copy turns it off in
  the other. Paul chose per-file on purpose (#525).
  Not from a fork since 2026-12-22: see below.
- `changes_enable`: "what changed since you looked", switched on in one
  copy, switches on in the other. ADR-0053 §3 already expected that. The
  per-device `note_seen` rows still never merge.
- A key this build does not read, such as ADR-0057's
  `key:<mode>:<chord>`, merges like any other (§3).

**Addition, 2026-12-22: a fork never moves home's `guidance_enable`**
(`FileSettings::HOME_KEPT_KEYS`; burl-coordinator, note 2912). A copy
made for a phone now carries home's switch when home has guidance turned
off, so that the copy does not put in force what home turned off. Merged
like other keys, somebody turning guidance on or off in that copy would
move home's switch at the next drain, and a home that receives from
phones has nobody there to ask. A fork's guidance is home's and cannot be
edited in the fork, so its switch is home's too: a drain from a fork
keeps the switch as the receiving file has it, whichever side changed it.

This is one key in one direction. A Save As copy still carries the switch
both ways, as Paul chose, and a fork that drains home takes home's switch.
Whether that should wait for a person at home was asked on 2026-12-22, and
the answer, as burl-coordinator passed it on, was: "No, it goes off by
itself, as today".

Home tells a fork from a Save As copy by the tree it pinned when it wrote
the fork (`Import.original_tree`), so removing `fork_of` from the copy
changes nothing. A fork made by another copy of the notebook has no such
record here at its first drain. Then `fork_of` is read from the file and
from the base it brings, and somebody who rewrites both can make it read
as a Save As copy.

### 7. Revert restores settings

`Checkout.revert!` materialises a retained root's notes and blocks and
then names that root live. With a settings field in the root, a revert
that left `file_settings` untouched would produce a live root whose
settings hash disagrees with the table. Measured, it is worse than a
lie: `revert!` asserts that the rebuilt root *is* the target, so a
checkout that left the pins alone would rebuild a root carrying today's
pins and **refuse** whenever a pin had moved since the root was
recorded. So a checkout writes the target root's pins into the table as part of the
same verb, with `updated_at` set to now and `device` to this one: the
person reverting is the writer. It is cheap, and the alternative fails.
`Checkout.restore_settings` is that write, called at the end of
`Checkout.apply!` before `revert!` rebuilds.

The same equality is #479, and this bump is what makes it fire: a root
recorded before `burl-tree-v2` is a v1 object no rebuild can reproduce,
so until #479 compares by content, reverting to any pre-v18 root
refuses. #479 lands before this does.

### 8. `#to_v18`, and the claim it has to correct

The step creates `file_settings`, widens `objects.kind`, and **deletes
the live root**. The third is not optional, and 0016's addendum says
the opposite: *"`Migrate`'s tag-guarded rehash already fires on
exactly that [a `ROOT_TAG` bump] and needs no `user_version` bump."*
Measured at `migrate.cr:723`: `live_tree_current?` joins the live
root's edges to `objects` on `kind = 'note'` and tests the first note's
body against `Merkle.tag_prefix("note")`. **It never reads the root's
own tag.** A root-tag bump alone rehashes nothing on any existing
file, and every one of them would carry a `burl-tree-v1` root under a
binary whose diff and drain read `burl-tree-v2`. 0025's rule 4 is the
answer: a step that invalidates the tree says so by dropping the
`'live'` row, and the guard's "no live root" branch — which already
means *rebuild* — does the rest.

The probe itself is not widened here. That the method is named
`live_tree_current?` and answers a narrower question is #439's finding
from another angle, and the root-tag probe folds into that ticket's
scope rather than being fixed twice.

### 9. Fonts: the name by default, the file on request, and a table neither attachment tier can be

**Decided by Paul, 2026-09-08.** The default records the font's *name*.
Embedding the file is an explicit per-file opt-in, with the licence
sentence shown at the point of embedding — embedding a font in a file
that gets copied is redistribution, and plenty of licences forbid it —
and the row records that the opt-in happened. A missing font degrades
to the app default, never to a refusal to render.

Neither attachment tier can hold a font: `sqlar` is
`note_id ... NOT NULL` under `CHECK (name = 'notes/' || note_id || ...)`,
so a font would be owned by a note and die with it, and `files` rows
are reachable only through `note_files`, whose `note_files_gc_delete`
drops them the moment nothing references them. So a table of its own,
kept sqlar-shaped so [0011](0011-sqlite-lean-tail-polyglot.md)'s
recovery ladder holds and `sqlite3 -A` extracts it:

    CREATE TABLE file_fonts (
        name        TEXT PRIMARY KEY,          -- 'fonts/' || sha256 || '/' || filename
        sha256      TEXT NOT NULL,
        filename    TEXT NOT NULL,
        mime_type   TEXT,
        mode        INTEGER NOT NULL DEFAULT 33188,
        mtime       INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER)),
        sz          INTEGER NOT NULL,
        data        BLOB NOT NULL,
        embedded_at TEXT NOT NULL,
        CHECK (sz <= 67108864),
        CHECK (name = 'fonts/' || sha256 || '/' || filename)
    ) STRICT;

Content-addressed, so no note owns it and nothing collects it. The
blob is **not** in `objects`: a settings value names the `sha256`, the
hash travels in the settings object, and the drain copies the row from
theirs when the merged pins name a digest home lacks.

This is slice 2, and the reason is a fact worth stating so the next
reader does not scope it as a one-liner: **there is no font-family
setting anywhere today.** `Fonts.load` takes one path from
`BURL_UI_FONT_PATH`, compiled in or from the environment. "Portable
font family" means building the per-user setting first, and then
letting it be pinned.

### 10. The peer set waits for a peer

#49's "expected peer set" is a third database-level fact by the same
test, and it is deferred to #39. Nothing in the code has a peer
concept: `published_copies` records a lineage, not a peer, and #39's
transport is unbuilt. A table with no reader is the shape 0016's
amendment names as the one that goes stale fastest — accurate on the
day, fiction three weeks later — and it is not created here.

## Consequences

- **The population is two, built.** The forest root has a non-note
  field, `objects` has a fourth kind, and the drain has its first
  non-note path — bounded to one merge function, because §1 keeps it
  out of the conflict queue and the resolver. The dictionary (#253,
  won't-fix) could follow the same shape for one more field and one
  more object kind; this document does not reopen that decision, only
  removes its structural objection.
- **Every existing `.burl` rehashes once**, on the open that lands
  `#to_v18`. Cheap locally; once #39 has peers, a tag bump is
  coordinated across them, which is 0016's standing warning and the
  reason this bump carries the settings field now rather than reserving
  it.
- **Slice 1 closes nothing.** It lands with `References:`, since a
  ticket should outlive a branch that does a third of it.
- **Portability is not sync.** #49's headline — open it elsewhere and
  it looks the same — is delivered by 0010's whole-file copy with no
  hashing involved, the moment a pin is in the file. Everything in §5–§8
  exists for two already-diverged copies reconciling a pin, and most of
  the ticket's cost lives there.
- **`Merkle#consistent?` and the goldens.** The invariant now covers
  the settings table, so a write path that pins without ending in
  `update_root!` fails `merkle_spec`'s invariant the way an unhashed
  note write does. That is the obligation `Dictionary` deliberately
  does not carry, carried.

## Alternatives considered

- **A second child kind in the root's children list**, as 0016's
  addendum sketched. Rejected in §5: three consumers walk the children
  as notes and would each need a branch, for no gain over a field.
- **One `settings` table with an `is_secret` column.** Rejected by the
  ticket and by §2: a flag someone forgets to set is a token on a
  flash drive.
- **Settings stay in `settings.json`, keyed by file path.** Delivers
  nothing on another machine, which is the whole ask, and keys a
  document property on a filesystem layout.
- **Last-writer-wins by timestamp without the tree.** Two files whose
  notes match but whose pins differ would have equal roots, so a drain
  would answer `nothing_to_do` and the pins would disagree forever —
  #49's own prediction. Deletion would also need tombstone rows the
  base makes unnecessary.
- **A settings conflict queued to the resolver.** Available only if a
  pin were a view (see Context); five surfaces, all note-shaped, for a
  disagreement between two scalar values.
- **The pins on their own screen**, reached from the settings popup
  rather than as a section of the panel. Leaves the fifteen settings
  goldens still, at the price of a second mode with its own goldens and
  a place a person has to know to look; it is what Paul did not choose
  when he chose a section.
- **A pin toggle beside each row.** The value and the pin as one
  decision in one place, which was this document's recommendation; Paul
  chose the section for the clearer separation, and the "row edits the
  layer the section chose" rule above is what keeps that choice from
  costing a control that visibly does nothing.

## More information

- [#49](https://todo.sr.ht/~ninjapanzer/burl/49) portable per-file
  settings; [#48](https://todo.sr.ht/~ninjapanzer/burl/48) draws the
  same portable/local line for identity;
  [#94](https://todo.sr.ht/~ninjapanzer/burl/94) `Burl::Paths`;
  [#325](https://todo.sr.ht/~ninjapanzer/burl/325) `notes.view`;
  [#387](https://todo.sr.ht/~ninjapanzer/burl/387) one place for
  kind-to-tag; [#388](https://todo.sr.ht/~ninjapanzer/burl/388) and
  [#439](https://todo.sr.ht/~ninjapanzer/burl/439), the two methods
  this shares a file with; [#479](https://todo.sr.ht/~ninjapanzer/burl/479)
  `revert!`; [#39](https://todo.sr.ht/~ninjapanzer/burl/39) sync.
- [0016](0016-sync-stable-ids-and-content-blocks.md) — the rule, the
  count, and the amendment this answers;
  [0025](0025-migration-steps-are-guarded-by-the-schema.md) — rule 4,
  which §8 relies on;
  [0033](0033-a-view-is-a-rendering-and-ike-is-the-quadrant.md) — what
  a view is.
