# How an import combines two copies

The rules burl follows when a copy of a notebook, edited apart from the
original, is merged back into it: what the original ends up holding, what
the preview shows before anything is written, and which spec checks each
rule. It is for anyone changing the merge engine or judging whether a
merge did the right thing. The rules are the ones burl follows now: a
commit that changes one changes this page too.

Every row names the spec example that checks it. A row marked
**untested** has no spec checking it. A rule that has been decided but
that burl does not follow yet is listed under its section as *ruled, not
built*.

## A merge, by example

Home holds a folder *Folder* under *Grand*, with *Child1* and *Child2*
inside it, and publishes a copy. Home then deletes *Folder*, while
someone working in the copy edits *Child1*. When the copy comes home,
*Folder* comes back under *Grand* with both children, *Child1* carrying
the copy's edit. The preview lists all three as `created` before
anything is written.

These words carry every rule below.

- *Home* is the notebook doing the import.
- *The copy* is the file coming home: a Save As copy, a fork, a `cp` of
  either, or a file fetched by a pull.
- A *fork* is a copy of one note and what lies under it, rather than of
  the whole notebook. The note it was made from is the *forked note*.
  Notes outside it that the forked note links to travel in a folder of
  the fork named *Linked from home*.
- A copy written by Save As or by a fork is *stamped*: it records which
  notebook it came from and the state it was made at.
- *The base* is the last state both files agreed on, and each side's
  changes are measured from it.
- Applying a copy is a *drain*. After a drain, home records the copy's
  state as *consumed*, so the next drain of that copy starts from there.
  Home holds those states, and the trees a queued conflict needs, as
  *pins*, which keep them from being compacted away.
- The *preview* runs the same drain on a throwaway mirror of home, so it
  can say what will change without writing home.
- *The Archive* is a section of the tree for notes that are kept but no
  longer edited. A note inside it is read-only.

## Who drains

Every drain goes through `Database#import_from!` and then
`Import.apply!`, and every preview through `Import.report`. No caller
passes an option, so the base, the refusals, fork handling, the
already-consumed check, link sync and pins are the same for every
caller. What differs is what each caller shows and how it refuses.

| Caller | Previews first? | Applies? | Conflicts | A refusal shows as |
|---|---|---|---|---|
| burl-ui, *File > Import from a copy* | always | the Apply button | queued; the resolver opens | the browser's hint line (preview), the footer (apply) |
| burl-ui, the Serve panel's *Pull*, and `burl://import` links | always | the Apply button | queued | `could not use copy.burl: <reason>` under the panel; the window stays open |
| `burl-backend merge` | never | yes | queued, exit 2 | one stderr line, exit 1 |
| `burl-backend report` and `pull` | preview only | no | -- | one stderr line, exit 1 |
| `serve`'s `POST /receive`, opted in with `--receive=true` | never | yes | queued; the count is returned; not resolvable remotely | 409, `the drain was refused: <reason>`, for a refused drain and for any failure comparing the trees |
| MCP `burl_merge_report` | preview only | never: no MCP tool may drain | -- | a tool error |

Checked by: `pull_refused_copy_spec` (ui) for the Pull;
`drain_store_refusals_spec` for `merge`, `report` and `/receive`;
`unreadable_note_actions_spec` for MCP and the CLI.

Only burl-ui shows the fork summary; `burl-backend report` and
`burl_merge_report` leave it out. The base is shown as name, kind and
time by the CLI and MCP, by kind only in burl-ui, and not at all by
`merge` and `/receive`. `serve` writes the consumed record into its
spool file and deletes the file, so the sender's own file never records
that it was drained. Home does.

## Refused before anything is written

A refusal leaves home's file, its WAL and the copy unchanged. The
preview refuses exactly what the drain refuses (`import_report_spec`,
"refuses exactly what the drain refuses").

| The copy, or home | Result | Checked by |
|---|---|---|
| The copy is home itself, by path or file key | refused | `import_report_spec`, "refuses this database as its own source" |
| The copy's write-ahead log (WAL) is not empty, so it may still be open elsewhere | refused: `... is not at rest (its WAL is not empty) -- close it and retry` | **untested** |
| The copy's schema has structure this build does not know | refused | `import_spec`, "refuses a source whose schema holds structure this build does not know" |
| An identity table in the copy was made under other DDL than this build's, such as a weaker CHECK or missing columns | refused, naming the table: `the source's identity table <table> is not the one notebook format 32 defines, so nothing was drained` | `identity_schema_spec`, "refuses a source whose attribution_writes has ..." (three shapes); a copy migrated from v31 still drains: "drains a copy whose identity tables were made by migrating it from v31" |
| The copy is too old to migrate | refused before any object is parsed | `import_spec`, "refuses a copy published before migration 21, before parsing any object" |
| The two files name no tree in common, or only the empty tree | refused, in two sentences | `import_spec`, "refuses a file that was never published from this database, without writing" and "refuses two strangers that share only the empty tree, without writing" |
| The copy's objects are damaged: a wrong hash, size, edge or kind, or a missing child | refused: `the source's object store is damaged, so nothing was drained -- ...` | `import_validation_spec` (each damage has an example) |
| The copy's tree names one note twice | refused, naming the note: `its tree names note "Alpha" (<sid>) twice` | `twice_named_note_spec` |
| A remark differs between the files in a field burl never changes | refused | `annotations_travel_spec`, "refuses a drain whose copy changed an immutable field, and leaves home untouched" |
| The copy's guidance or remarks table is present but unreadable | refused | `guidance_spec`, "refuses a drain whose copy's guidance_blocks is present but unreadable"; `annotations_travel_spec`, "refuses a drain whose copy's annotations table is present but unreadable" |
| The tree comparison cannot finish | refused and rolled back | `drain_store_refusals_spec`, "stops the comparison with NoProgress" |
| A note anywhere in home's live tree is stored in a form this burl cannot read | refused, naming the note: `note N "T" is stored in a form this burl cannot read (<reason>)` | `unreadable_note_actions_spec`, "is refused naming the note, though the drain never touches it, and writes nothing" |

A copy already drained at its exact current state is not refused. The
drain does nothing and says `import successful, no changes`
(`import_spec`, "reports nothing to do for a copy consumed at this exact
root").

## The base

A stamped copy, one written by Save As or by a fork, drains from the
point it was made on its first drain. On every later drain it drains
from where the last drain stopped (`import_spec`, "records the lineage in
both files, the copy marked as the copy", and "drains again from the
consumed root when the copy kept living"). That point is the copy's own
drained state, never the merged result (`import_spec`, "keeps one record
across repeated drains, and one per source across two").

A stamp is a claim, and home checks it against the file presenting it.
A copy of a copy, or a `cp` beside a stamped copy, cannot stand where
home recorded the lineage. Such a file drops the stamp and drains as
unstamped bytes do (`import_spec`, "a copy of a copy claims both
lineages, and both claims are true", and "224: a grandchild drains as a
discovery, and the child's own drain is unharmed").

Unstamped bytes, from `cp`, a sync folder or a pull, drain from the
newest tree both files name, by home's clock (`import_spec`, "drains
bytes copied outside burl, by discovering a root both files name", and
"430: a restamped import pin does not outrank the newer shared root").

A `cp` copy can drain from an older base than it needs. burl keeps fewer
of its old trees as they age, so after about 48 hours of heavy editing
the newest tree both files still name can be well behind the point the
copy was made. A drain from that older base queues conflicts a newer
base would not. This is a known limit and is staying as it is.

## Notes

Notes are matched by their stable id. Each note has the fields `parent`,
`sort_key`, `title`, `format`, `extension`, `icon`, `rich_spans` and
`archived`. Its body, guidance and remarks merge line by line (the next
three sections). A move and a reorder are both field changes, and count
as edits below, with one exception: against a deletion they count for
nothing, and the deletion wins.

| The copy did | Home did | Home ends up with | Preview | Checked by |
|---|---|---|---|---|
| created a note | -- | the note with every field from the copy, under its parent, or under the nearest ancestor that still exists | `created` | `import_spec`, "creates a peer-added note with every SCALAR_FIELDS value intact" |
| changed fields | nothing to the note | the copy's fields | `moved`, `renamed`, `retitled` or `restyled` | `import_spec`, "tier 1: theirs-only changes apply untouched, mine-only stay" |
| nothing | changed fields | home's | -- | the same example |
| changed field X | changed field Y | both changes | a row for each | `import_spec`, "move-vs-body: different hashed fields auto-merge with no conflict" |
| changed field X to a | changed X to b | home's value; a conflict queued naming X | `conflict: X` | `import_spec`, "queues an extension both sides changed differently" |
| moved N under M | moved M under N | home's arrangement; a cycle conflict queued | conflict | `import_spec`, "tree cycle: queues a note-scalar row whose three hashes are note objects" |
| reordered N among its siblings | reordered N differently | home's order; a `sort_key` conflict queued | `conflict: sort_key` | **untested**. Lines do the opposite; see the next section |
| deleted N | nothing to N or to anything under it | N and everything under it deleted | `deleted` | `resurrect_subtree_spec`, "deletes the folder when home changed nothing under it" |
| deleted N | changed a field of N other than where it sits | N stays | no row for the deletion; `nothing would change` if that was all | `import_spec`, "tree delete-vs-edit: mine edited what theirs deleted, so it survives"; `delete_over_move_spec`, "keeps a note home moved and also edited" |
| deleted N | only moved N, or only reordered it among its siblings | N deleted | `deleted` | `delete_over_move_spec`, "deletes a note home only moved" and "...only reordered among its siblings" |
| only moved or reordered N | deleted N | N stays deleted | -- | `delete_over_move_spec`, "leaves deleted a note the copy only moved" and "...only reordered among its siblings" |
| deleted folder F | changed F or a note under it, other than by a move or reorder | everything under F kept | one `kept` row for F | `resurrect_subtree_spec`, below |
| changed N or a note under it, other than by a move or reorder | deleted N | N and everything under it back | `created` for each | `resurrect_subtree_spec`, below |
| moved N under a note home does not have | -- | N and its children kept | `moved` | `merkle_orphan_spec`, "keeps its children at home when the copy did the move, through import_from!" |
| renamed N | -- | the copy's title, and home's links to N's old title bound to N, as a rename made at home binds them | `renamed`, then `relinked` for each home note the rebind rewrote | `drain_rename_links_spec`, "binds a link home wrote after the copy, exactly as a local rename does" and "names each relinked note in the preview, after the rename, and the drain counts it too" |
| gave a title of only control characters | -- | the title folded as `Notes.fold_title` folds it | `renamed` | **untested** |

The two folder rows bring a folder back whole. When home deleted N and the
copy changed N or anything under it, N and every note under it come back
where the copy has them, in their order, with the copy's fields and
lines. In the other direction, when the copy deleted folder F and home
changed F or anything under it, nothing under F is deleted, and the
preview shows one row for F instead of a `deleted` row per note:
`kept  F -- the copy deleted it; something under it changed here`.
Adding a note inside a folder counts as changing it. Either way, a note
the changing side deleted itself stays deleted, and the absence control
holds: a folder with no change under it is deleted with everything in it.
A move or reorder under the folder is not a change to it here, so it
neither keeps nor brings back the folder (`delete_over_move_spec`,
"deletes the folder with everything under it when home only reordered a
note in it", "...when home only moved the folder", and "leaves the folder
deleted when the copy only reordered a note in it").

**A deletion wins over a move or reorder.** When one side deleted N and
the other only moved it or reordered it among its siblings, N is deleted,
both ways round. Only a change to what N says keeps it: its text, title,
guidance, remarks, format, icon or archive flag (Paul: *"Deletion
wins"*). Lines work the same way. A fork follows the same test, so a
carried or linked note home only moved is deleted when the fork deletes
it (`fork_linked_spec`, "deletes a carried note home only moved, when the
fork deletes it" and "deletes a linked note home only moved, when the
fork deletes it").

`resurrect_subtree_spec` checks both directions: "brings the whole folder
back when the copy renamed the folder", "...edited one child", "...added
a note inside it", "brings back everything under the note home deleted,
however deep the edit", "leaves deleted a note the copy deleted itself",
"deletes nothing under the folder when home edited one child",
"...renamed the folder", "...added a note inside it", and "leaves deleted
a note home deleted itself". The single-note case is also
`import_spec`'s "tree delete-vs-edit: theirs edited what mine deleted, so
it comes back".

For a fork there is one more reason to keep a folder the fork deleted:
home has notes under it that the fork never carried. The preview then
reads `the fork deleted it`, or `has notes under it the fork never saw`
when that is the only reason (`fork_import_spec`, "says why it keeps a
forked note with a home note under it the fork never saw").

One exception to the deletion rule: when home cannot identify a fork's
*Linked from home* folder, every linked note looks as if home moved it out
of that folder, though the fork put it there, so the fork's deletion of a
linked note does not reach home (`fork_linked_spec`, "leaves linked notes
alone and says so").

Links are re-synced for every note inside the drain's own transaction,
after the titles land, so a link always resolves against the titles home
ends up with (`reintegration_refusal_spec`, "leaves every note's links
matching its body once the lock frees").

A rename rebinds links. When the copy renamed N and home took the copy's
title, every note home had before the drain that links N's old title is
bound to N, as a rename made at home would leave it: the link's text
stays, `::<stable id>` is added, and the note's other links are bound too
(`drain_rename_links_spec`). Each link is bound to the note its title
named before the drain, so when the copy swapped two titles, or gave N a
title home already had, every link stays on the note it meant. Only a line
the drain left as home had it is bound: a line the copy wrote, in a note
home had or one the copy made, arrives as the copy wrote it. An archived
note keeps its text, as it does for a local rename. When
both sides renamed N, home's title is kept and nothing is bound; taking
the copy's title in the resolver renames N, and binds then.

The preview names each home note the rebind rewrites, one `relinked` row
per note after the `renamed` row (Paul, REVIEW 1074), and counts it
among the note changes, as the drain does. A note whose only link to N
the copy wrote is not relinked, and is not named.

## Lines of a body

Lines are matched by their stable id too.

| The copy did | Home did | Home ends up with | Preview | Checked by |
|---|---|---|---|---|
| edited line L | nothing to L | the copy's text and formatting | `merged` | `import_spec`, "tier 1: theirs-only changes apply untouched, mine-only stay" |
| edited one part of L | edited another part of L | both edits, merged three ways | `merged` | `import_spec`, "tier 2: non-overlapping regions of one block merge by diff3 — the todo.txt case" |
| edited L | edited the same part of L | home's text; a conflict queued | `conflict` | `import_spec`, "tier 3: overlapping edits queue with mine kept, all three hashes resolvable" |
| edited L, and either side's L has formatting | edited L | home's text; a conflict queued, with no attempt to merge the text | `conflict` | `import_spec`, "carve-out: rich spans on either side queue without attempting diff3" |
| edited a smart view's clause | edited the same clause | a conflict, never a merged clause | `conflict` | `smart_view_import_spec`, "queues a clause changed on both sides, keeps mine live, and never composes it" |
| deleted L | nothing to L | L gone | `removed` | `import_spec`, "block delete-vs-edit, both directions" |
| deleted L | edited L | L stays | -- | the same example |
| deleted L | only reordered L | L gone | `removed` | `delete_over_move_spec`, "removes a line the copy deleted and home only reordered" |
| edited L | deleted L | L comes back | `added` | the same example |
| edited L, with either side writing the body whole (`Notes#set_body`, as MCP `burl_note_set_body` with a bare `body` does) | edited L | both versions of L, nothing queued: the whole-body write gave its L a new id, so the merge sees that side delete L and add a line. An identical edit is kept twice too, and a table row twice. Paul ruled it on plan 280 (BOTHLINES): keep both, since pairing the two lines by place is the guess ADR-0016 rules out, and wrong where a whole-body write shifted lines | `added`, and nothing yet says both versions were kept: naming them is ruled, not built | `both_lines_spec`, every cell of the matrix (K1-K5, T1, T2, each write path on each side) |
| reordered the lines | did not reorder | the copy's order | `moved` | `import_spec`, "357: theirs reordered while mine only edited text, so theirs' order lands" |
| reordered the lines | reordered them differently | home's order, nothing queued, and the drain says it declined | `declined` | `import_spec`, "357: both sides reordered, so mine's order stands and the drain says so" |
| reordered L | deleted L | L stays deleted | `removed` | `import_spec`, "357: a block deleted at home and reordered on the copy still stays deleted" |
| added a line | added a line at the same position | both lines; the second is re-keyed after its twin, never refused | -- | `import_spec`, "357: mine's own new line survives theirs' reorder, and no ordinal collides" |
| moved a table's columns, writing every line of the table in a new order of the same names | added a row to that table, or changed one, in the old order | the row in the copy's order, each cell under its own name, with any cell only home changed kept, asking nothing | `merged` | `table_remap_spec`, "puts a row home added into the copy's new column order (probe C3)" and "keeps a cell home edited inside the moved column under its own name, asking nothing (probe C2)" |
| added a row to a table, or changed one | moved that table's columns | the copy's row in home's order, each cell under its own name | `added` or `merged` | `table_remap_spec`, "puts a row the copy added into home's new column order (C3 the other way)" and "keeps a cell the copy edited under its own name when home moved the column (C2 the other way)" |
| changed cell C of a table's row, with the columns moved on either side | changed C too | home's row in the moved order; a conflict queued with base, home and the copy all in that order, so taking the copy's writes it | `conflict` | `table_remap_spec`, "asks about a cell both copies changed, every side in the new order, when the copy moved the column" and the same "when home moved the column" |
| moved a table's columns | added or renamed a column of that table, or the other way round | one table in the moved order, each added column where its copy put it, every row's cells under their names, and an empty cell where a row lacks a column | `merged` | `table_remap_spec`, "merges a column home added with the copy's move, every row under its names (G2)", "merges a column the copy added with home's move, every row under its names (G3)" and "keeps a column home renamed in place under its new name through the copy's move (G4)" |
| moved a table's columns | moved them differently | home's column order, the copy's rows put into it, nothing queued, and the drain says it declined | `declined` | `table_remap_spec`, "keeps home's column order when the copies moved the columns differently, puts the copy's rows into it, and says so (G1)" |
| removed or renamed a column of a table, or added a column of a name the other copy added, while the other copy moved the columns | wrote rows of that table | home's table as home wrote it, with the copy's added and changed rows after it as plain lines: a blank line, "From the other copy -- these rows could not be matched to the table's columns:", the copy's header, and each row as the copy wrote it; a copy whose header differs is reported as declined, and a second drain adds no line | `declined` | `table_remap_spec`, the four examples ending "(1087 A)" |

Notes and lines answer a reorder on both sides differently. Two
different note orders queue a conflict; two different line orders keep
home's and say so.

A table counts as moved when a copy's header names base's columns in
another order. The table is found by its header line's stable id, at the
top level of the body only. A column is known by its name, or, on a copy
that renamed it without moving or adding anything, by its place; a name
base does not have is a column that copy added. Every line of the table,
on base and on both copies, is laid out in one column order, each cell
moved with the spacing around it, so the line tiers above compare cell
with cell. Where identity cannot say which cell goes where, because a column was
removed on either copy, or renamed by the copy that moved or added one,
or the same new name was added on both, and a copy moved the columns,
home's table stands and the copy's added and changed rows are kept
as plain lines under it (Paul, question 1087, answer A). Where no copy
moved the columns, or two columns share a name, the table merges as
lines do, so a row can land in the old order under a moved header,
asking nothing; and so for a line
with formatting, with a cell count that differs from its header's, with
no closing pipe where a column is added, or outside that copy's table.
A line with no closing pipe asks rather than misplacing, since both
copies changed it. Each such case is pinned in `table_remap_spec` by an example whose
name ends "(residual)".

*Ruled, not built:*
- **The preview names the lines kept twice.** When either side wrote the
  body whole, a line both copies changed is kept in both versions, and
  today the preview lists the second only as `added` (`both_lines_spec`
  pins it). Paul's ruling on plan 280 (BOTHLINES) asks that the preview
  name those lines, which is a new row and waits for its frames.

## Guidance

Guidance lines merge exactly as body lines do (`guidance_spec`, "merges
both sides' guidance edits line by line"). Three rules sit on top:

- A fork's copy of home's guidance never drains back, even when an older
  burl let the fork edit it (`fork_import_spec`, "never drains the fork's
  copy of home's guidance back, even edited").
- Changed guidance arrives with a new hash, so this machine does not trust
  it until someone accepts it here. Acceptance is per machine and keyed by
  the hash. **Untested**.
- The preview never mentions a guidance change. A copy that changed only
  guidance previews as `nothing would change`, and the drain then applies
  it. **Untested**.

## Remarks

A remark has no conflict. Both sides' remarks are kept, matched by id;
a remark's anchor merges three ways; and whether it is removed is decided
by which side acted on it more (`annotations_travel_spec`, "keeps both
sides' remarks: a union by id" and "takes theirs' anchor when only
theirs moved it"; `annotations_removal_spec`, "keeps the higher counter
on either side: more acts wins"). A difference in any other field
refuses the drain, as the refusals table says.

The preview never mentions a remark: a copy that only added one previews
as empty. **Untested**.

*Ruled, not built:* the preview names every guidance change, every
remark and every note a drain makes read-only, and `import_report_spec`'s
"predicts the drain that follows it, change for change" covers all three.

## Identity rows

The identity tables hold who wrote each line, each machine's and agent's
public key, alias certificates, cross-signatures and signed roots. Each
row is a statement nobody edits, so a drain has nothing to merge: it adds
the copy's rows that home lacks, and a row both files hold stays one row.
A row is the same row only when every column but its timestamp matches,
so two rows can share a name, such as one fingerprint with two public
keys. Nothing is verified on arrival; whatever reads the rows keeps the
ones that verify.

| The copy holds | Home ends up with | Checked by |
|---|---|---|
| rows home lacks, and rows home also holds | home's rows plus the copy's new ones, each once; a second drain adds nothing | `identity_schema_spec`, "drains the copy's rows into home by union, and leaves senders alone" |
| a cross-signature naming a machine as the same person | the row stored, and `senders` unchanged: no machine becomes trusted | the same example |
| a key, certificate, cross-signature or signed root under a name home already holds with different contents | both rows | `identity_schema_spec`, "lands a true key and cross-signature beside junk rows home already holds under the same names" |
| an author for a line home attributed to someone else at the same text | both authors | `identity_schema_spec`, "keeps both authors when two machines give one line the same text" |
| new rows and no change to any note | the rows, though the drain reports nothing to do | `identity_schema_spec`, "lands identity rows from a copy whose tree has not moved" |
| rows, in a drain that is refused | none of them | `identity_schema_spec`, "adopts no row from a drain it refuses" |
| new rows and no change to any note, drained into a home this build cannot write | the drain refused, and none of them | `identity_schema_spec`, "refuses a copy whose tree has not moved, carrying rows home lacks, on a home it cannot write" |
| rows, in a drain later reverted | the rows still there; the revert undoes the notes only | `identity_schema_spec`, "keeps a reverted drain's identity rows" |

A fork carries every key, certificate and cross-signature, and only the
attributions of the lines it carries. It carries no signed root, because
home's roots are not the fork's tree (`identity_schema_spec`, "forks
every key, certificate and cross-signature, the carried lines'
attributions, and no root signature").

The preview counts notes, not identity rows. It never mentions them, and
for a copy whose tree has not moved it says there is nothing to do, though
the drain then adds the copy's new rows. **Untested**.

## What does not travel

- **Attachments** are hashed into the note but their bytes are not
  carried. The preview says there is something to do, and the drain
  carries no bytes and queues nothing. Paul hopes drains will carry
  attachments; that design gets an ADR first.
- **File settings**, such as pins and `fork_of`, never drain. Two of the
  copy's pins are read to plan a fork (`fork_import_spec`, which checks
  `fork_of` never reaches home).
- **Which view a note opens in** is outside the note's hash, so it never
  travels, and a note a drain creates opens in the default view.
  **Untested**.
- **Seen rows** travel with a copy and are never merged. **Untested**.
- Two copies holding the same formatting in different JSON forms may queue
  a conflict about nothing. **Untested**.

## The Archive

Every note inside the Archive is flagged archived, and no archived note
sits outside it. A person keeps that by construction, and a drain keeps
it for the notes it touches. After the drain, every note the drain
created, re-parented, or lifted out of a deleted parent takes the flag
its place gives it, and so does everything under it
(`Pass#settle_archive`). Answering a conflict on `parent` with the
copy's side, *Theirs*, does the same for the note it moved. *Inside* is
one test everywhere: the parent is the Archive section or is archived,
the same test that refuses a person's move into the Archive. The Archive
section itself is never settled.

| Shape | Home ends up with | Checked by |
|---|---|---|
| The copy archived a note | the note moved into the Archive and flagged | `archive_drain_spec`, "carries the archived flag home, not only the reparent" |
| The copy archived folder F; home left it alone | F and everything under it archived; the preview names only F, as `moved` | `archive_cascade_spec`, "carries the whole subtree's flag home when a copy that archived it is drained" |
| Home added a note under F; the copy archived F | the new note archived | `archive_cascade_drain_spec`, "flags a note home added under a folder the copy archived" |
| Home moved C out of F; the copy archived F | C where home put it, live; the copy's archive of C is dropped | `archive_cascade_drain_spec`, "clears the flag on a note home moved out of a folder the copy archived" |
| The copy added or moved a note under a folder home archived | the note archived | `archive_cascade_drain_spec`, "flags a note the copy added under a folder home archived" and "flags a note the copy moved under a folder home archived" |
| The copy filed a note under an archived note outside the Archive section | the note archived, matching what refuses a person's move there | `archive_cascade_drain_spec`, "flags a note the copy filed under an archived note outside the Archive, where a person's move is refused" |
| A fork deleted a carried note B, and home's note C under B, which the fork carried only as a linked note, lifts into an archived folder | C archived | `archive_cascade_drain_spec`, "flags a fork's linked note that climbs into an archived folder when the fork deletes its parent" |
| Home added a note under one the copy deleted, inside a folder an older burl archived without flagging what was under it | both stay where they were, untouched, and the live one stays live | `archive_cascade_drain_spec`, "keeps a note home added under, with its parent, inside a folder archived before #564" and "leaves an untouched archived folder's live child alone" |
| Home deleted a folder inside an archived folder; the copy edited under it | the folder comes back whole, archived by its place | `resurrect_subtree_spec`, "flags a folder it brings back inside a folder home archived" |
| The copy created a note flagged archived, outside the Archive | the note arrives live: its place wins | `import_spec`, "creates a peer-added note with every SCALAR_FIELDS value intact" |
| A Theirs pick on `parent` puts N under a folder home archived since, or takes N out of the Archive | archived, or live | `archive_cascade_drain_spec`, "flags a note a Theirs pick puts under a folder home archived since" and "clears the flag on a note a Theirs pick takes out of the Archive" |
| The fork archived the forked note | the archive does not reach home; the note keeps home's live place | **untested** |

Two shapes still break the invariant:

- **The copy edited a note home archived.** The edit is applied inside the
  read-only note. *Ruled, not built:* queue it for a person instead
  (`archive_drain_spec`, pending, "queues an edit to an archived note
  instead of applying it").
- **A Theirs pick on `archived` alone** sets the flag where the note
  stands, without moving it into the Archive. **Untested**.

## Forks

A fork drains by the copy rules, with these additions:

- The forked note's own place belongs to home. Neither side's move or
  reorder of it reaches the merge (`fork_import_spec`, "keeps the forked
  note where home has it when the fork moves it under a note of its own").
- The fork's *Linked from home* folder never comes home, even renamed,
  and a note made inside it lands under the forked note (`fork_linked_spec`,
  "lands a note made inside the folder under the forked note, and never
  brings the folder home", "never brings the folder home when the fork
  renames it").
- A linked note the fork deleted is deleted at home, unless home edited it
  since (`fork_linked_spec`, "deletes a linked note at home when the fork
  deletes it", "keeps a linked note home edited meanwhile, as a copy's
  drain would").
- If the *Linked from home* folder cannot be found, linked notes follow
  the copy rules and the preview says so (`fork_linked_spec`).

## After the drain

One transaction records the import, applies the changes, binds home's
links to the notes the copy renamed, rebuilds the tree, writes the pins,
records home's consumed state, re-syncs every note's links, and commits. Then, if the copy is stamped and writable, the
consumed state is written into the copy too; that write is best effort
(`import_spec`, "still consumes on the home side when the source is
read-only"). The record of an import outlives `burl-backend forget`
(`forget_drained_spec`, "keeps each drain's record, still naming the copy
it came from").

A conflict never blocks a drain. A second drain queues more conflicts
under its own import (`import_spec`, "queues a second conflict on the
same block under the second import").

## Answering a conflict

`Conflicts.resolve!` claims the row, writes the text and retires its pins
in one transaction, so two answers cannot both land (`resolve_race_spec`).

- **Mine** writes nothing.
- **Theirs** on a line writes its text and formatting together. A
  guidance row writes guidance.
- **Theirs** on note fields is refused if it would make a cycle, if it
  takes formatting the bodies do not share, or if it takes a title of only
  control characters. `parent` and `sort_key` move together; a conflict
  on `sort_key` alone keeps home's parent (`conflicts_spec`).
- **Edited** applies to lines only and clears their formatting. It is
  refused on a note-field row and on a smart view clause.

## Questions this answers

- What happens when one side deleted something the other side changed?
  (Notes, Lines, the Archive.)
- Why did the preview say nothing would change, and the drain change
  something? (Guidance, Remarks.)
- Which tree does a drain diff against? (The base.)
- Why was a copy refused, and was anything written? (Refused before
  anything is written.)
- Which caller can apply, and which only previews? (Who drains.)

## References

- **The import spec in burl.burl.** Note 1023, *SPEC -- how an import
  combines two copies*, under plan 280; the review of its inconsistencies
  is note 1024, with Paul's answers of 2026-10-31.
- **The merge-request design.** ADR-0054 (accepted, not built), *An import
  is a merge request*; REVIEW note 1035. It holds an arriving drain as a
  proposal: clean changes apply on arrival, and contested ones wait unless
  the sender's policy decides them.
- **Deletion wins over a move or reorder.** BUG DELETEOVERMOVE, plan 280;
  Paul, 2026-10-31, final answer on REVIEW note 1024.
- **Stable ids and the three-tier merge.** [ADR-0016](../adr/0016-sync-stable-ids-and-content-blocks.md).
- **Rename rebinds links.** BUG DRAINRENAMELINKS, plan 280; Paul,
  2026-10-31.
- **The preview names everything.** BUG PREVIEWGAPS, plan 280.
- **Whole folder comes back.** BUG RESURRECTSUBTREE, plan 280, merged in
  `fbb29aae`; Paul, 2026-10-31.
- **The Archive invariant.** #564, A2 and CASCADEDRAIN, plan 280, merged
  in `40f2015e` and `8b31a732`; Drain A is #538.
- **Forks.** Plan 412, slices F1 and F2.
- **Attachments in drains.** #588; ADR-0042.
- **Checkpoint thinning.** Plan 280; Paul, 2026-10-16: *"Page only,
  honest caveat"*.
- **Seen rows.** ADR-0053.
- **Refusals for a store burl cannot compare, and for a Pull.**
  lane-pullrescue, merged in `87b7fafa`.
- **A tree that names a note twice.** lane-twicenamed, merged in `2233524d`.
- **A note home cannot read.** lane-unreadactions, merged in `0bb3d6fe`.
