# 0057. A notebook's keys are file settings, read under your own, and accepted once per change

## Status

**Accepted — 2026-11-18**, by burl-coordinator: its product calls are Paul's answers on the key bindings review, and burl-support broke it twice before acceptance. One form is still open with Paul: how the arrival prompt shows a key the notebook removes (frame KB9b). This record requires removals to be listed whichever way he answers, so his answer changes a frame and not this record. Drafted by burl-keys (lane-keys) for the key
bindings plan, against master `e7b9311b`, and revised the same day after
burl-support's break pass, which found that a drain carries no settings
today. Paul's answers on the key bindings review decide what a person
sees. This record decides how burl stores the keys, how they move
between copies, and in what order they apply.

This record is for whoever builds the key bindings plan's theme layer,
and for whoever later changes file settings, drains or trust prompts,
because after it all three carry key rows.

## Context and Problem Statement

Paul asked for a view of every shortcut, each one rebindable, and for
keys that a theme carries. On the key bindings review he ruled four
things that shape storage:

- a changed key belongs to one of two layers: *"yours, then the theme's,
  then the default"*;
- a theme's keys live *"In the .burl, travelling with the notebook,
  asked about on arrival"*;
- *"Only the keys travel; colours and scrollbar fields stay per
  machine"*;
- the arrival prompt is approved as drawn: it names the keys, says that
  keys you set yourself still come first, and offers *Use these keys* or
  *Not now*.

So a key that somebody sets for a notebook goes wherever the notebook
goes. On another machine it does nothing until that person accepts it,
and even then it never overrides a key that person set themselves.

burl already does each half of this somewhere else:

- **A pinned setting travels.** A font size pinned for a notebook is a
  row in the `file_settings` table, hashed into the merkle root, merged
  key by key when one copy drains into another (ADR-0040). But its order
  puts the file first: the pin, then your setting, then the default.
- **A notebook's shaders wait to be trusted.** They run only after the
  person trusts that notebook, recorded on their machine as the file and
  a digest of the shaders, and asked again only when the shaders change
  (ADR-0023 §5).
- **A decoration theme is something else that shares the word.** It is
  shader bindings and their sources, dissolved into a notebook on import
  (ADR-0024 §5). Nothing below uses it.

burl has no keymap yet. Keys are read in about forty separate methods, so
nothing can apply a notebook's key until the key bindings plan's second
slice routes every key through one table. This record assumes that table:
a key is a mode, a chord and an action.

The question this record answers: where does a notebook's key live, how
does it reach another copy, in what order does it apply against your
keys and the default, and where is accepting it recorded?

## Decision Drivers

- **Paul's four rulings above.**
- **Everyone else is offline** (the Product guidance): an operation that
  reaches another person is a record inside the `.burl` that travels with
  any copy, fork or drain and converges without the copies' clocks
  agreeing.
- **An older build loses nothing.** A build that knows nothing about keys
  must open, edit and drain a notebook that has them and hand them on
  unchanged.
- **A prompt asks only when there is something new to decide.** Asking on
  every edit trains people to click through. That is the shader trust
  store's argument, and it holds for keys.
- **No schema version unless one is needed.** v34 is already gated on
  another change, and this does not join it.

## Considered Options

1. **Rows in `file_settings`, under a `key:` prefix.**
2. A new `key_bindings` table, as a new field of the merkle root.
3. A note: the keys as a body the person can see and edit in the tree.
4. A bundle like the decoration theme: exported, dissolved on import, and
   kept outside the merkle tree.

## Decision Outcome

Option 1. Each section below is one part of it.

### 1. A notebook's key is one `file_settings` row

The row's key is `key:<mode>:<chord>`, and its value is an action's name:

    key:tree:ctrl+l      next-action
    key:tree:ctrl+]      (empty)

An empty value means the chord does nothing in that mode, which is how a
notebook takes a default key away. The mode and the action are spelled
exactly as the keymap table spells them. A chord is written in one
normal form, modifiers in the order `ctrl`, `alt`, `shift`, then the key,
all lower case, so one chord can only ever be one row.

**It travels with the file, and with nothing new.** Every
`file_settings` row is hashed into the root by key and value, and the
root already carries the settings field, so a copy, a fork and a revert
all carry key rows today. A drain does not yet (§3). A build that does
not know the `key:` prefix keeps the rows and ignores them, as ADR-0040
§3 promises for any key it has no reader for. Measured against the code,
that promise holds for this prefix:

- every reader that acts on a row asks for it by its exact name
  (`guidance_enable`, `changes_enable`, `guidance_from_home`);
- two readers take every row. One hands them to the settings chain as
  pins, and the chain reads only the four keys it can pin. The other is
  the render manifest, which lists every pin for the tests, so key rows
  will appear there, where a test can assert them;
- the "This file" section of Settings draws only pinnable keys, so a key
  row never appears there.

**What changes in `FileSettings`.** It refuses to write any key outside
its list of portable keys today. That list is checked as exactly the
pinnable keys plus the non-settings keys, so that every portable key is
classified on purpose. Key rows become a third class, named the same
way: a key is portable when it is on either list *or* is a `key:` row
whose mode is known and whose chord parses. In a mode where typing
enters text (the body editor and every field), a chord must also hold
Ctrl or Alt, or be a function key. Otherwise a notebook row binding a
plain letter, or Shift and a letter, to an action would turn typing into
that action. Your own layer obeys the same rule. A malformed `key:` row
written by somebody else is kept, as any unknown row is, and ignored.

Writing a theme's keys writes many rows, and each `set!` republishes
the root. `FileSettings` gains a `set_many!` that writes a set of rows
and republishes once.

**No schema version.** No table, column or root tag changes, so no
version number moves and no migration runs. Key rows ship in the first
release after v34 that carries the theme layer.

### 2. The order: yours, then the notebook's, then the default

For each mode and chord, the first of these that has an answer wins:

1. **your layer**, stored per machine with your other settings;
2. **the notebook's row**, if you have accepted the notebook's keys (§4);
3. **the default**, from the keymap table.

One more rule, per action. When your layer binds an action to any chord
in a mode, the notebook's rows for that action in that mode are ignored.
Without it, a notebook could hand a second key to an action you
deliberately moved, and half undo your change.

**This is the reverse of a pin, on purpose.** A pin is a statement about
the file: "this notebook reads at 14", so the file wins. A key is about
the person's hands and keyboard, which is why Paul put your keys first,
and the notebook only fills the gaps you have left.

### 3. Copies, forks and drains: a drain carries keys only once ADR-0040 §6 is built

**Today a drain carries no setting at all.** ADR-0040 §6 describes a
per-key merge of `file_settings` during a drain, but it was never built.
The drain's record of the other copy has no settings field, nothing in
the drain writes the table, and the eight examples that would specify
the merge are pending. A spec beside the fork drains already says so:
*"Drains do not move file settings today, so this holds by absence."*
Measured once, so this rests on a run as well as a read: a copy pinned
a font size of 23 and edited a note. Drained home, the note edit
arrived, and home's font size stayed unpinned.

So, until that merge exists:

- **A copy and a fork** carry the notebook's key rows with the file.
- **A revert** restores them, as ADR-0040 §7 restores every setting.
- **A drain** leaves the receiving copy's key rows exactly as they were.
  Keys set in one copy reach another only as a whole file.

Paul ruled that a notebook's keys travel with it, and the Product
guidance's desync rule says that means a drain too. So this plan depends
on ADR-0040 §6 being built. It is a slice of its own: it carries every
setting, not only keys, and its pending examples are its acceptance
criteria. It comes before the theme layer.

**Once it is built**, a drain merges key rows as ADR-0040 §6 merges every
setting: key by key against the common base, and where both sides
changed a row differently, the later `updated_at` wins, then the greater
`device`. Nothing is queued and nothing is asked. For keys that means:

- two copies that gave one action different chords keep both rows, so
  the action has two keys and both work;
- two copies that gave one chord different actions keep the later one.

**Per-key merging can strand an action**, and the key layer repairs it
after every merge. In the base the notebook binds an action X to chord
c2. Copy A moves X to c4: `c2` empty, `c4` X. Copy B, separately, gives
c4 to action Z. Merging per key, with B later, leaves `c2` empty and
`c4` Z, so X has no key, which neither copy meant. After a merge, the
key layer repairs every action that had a notebook key in the base or on
either side and now has none:

1. it drops all of that action's notebook rows;
2. it drops the notebook's row on the action's default chord too, when
   that row is empty or names an action that has another key. In the
   example, `c2` is still empty after the merge, so dropping only X's
   rows would send X back to a default the notebook has unbound;
3. when that row names an action that has no other key, the default
   wins: the row is dropped and that action is repaired the same way.

Each step only removes rows, so the repair always ends. It needs only
the three versions of the rows, never a clock, so every copy that
merges the same versions repairs them the same way.

**Readings (burl-droid, coordinator-accepted, 2026-11-20).** Building
the repair (key bindings plan, slice 4, `FileSettings::Strands`) found
four places where the steps above can be read more than one way. This
is how they are read, and each one has its own example in
`backend/spec/file_settings_spec.cr`:

1. **An action is a mode and an action.** "Stranded" is decided per
   mode. A pair is stranded when a well-formed `key:<mode>:<chord>` row
   named it in the base or on either side, and no row names it after
   the merge. A row is well formed when its mode is known, its chord
   parses and is allowed in that mode, and the build's table has the
   action in that mode. A row that is not well formed is never touched.
   Everywhere-mode shadowing does not decide whether an action is
   stranded.
2. **"Its default chord" means each of its own chords.** The table can
   give an action more than one chord in a mode, so steps 2 and 3 run
   once for each own chord of the pair.
3. **"Names an action that has another key"** (step 2) counts any key
   that action has once this row is gone: another row in the same mode
   naming it, or one of its own chords with no row on that chord.
4. **Step 1 deletes nothing.** A stranded action has no row naming it,
   by the definition above, so there are none of its rows for step 1 to
   drop. The step is empty, and the text above is a little off to list
   it. It is kept here so that the numbering of steps 2 and 3 holds.

### 4. Accepting a notebook's keys: the shader store's shape, in a store of its own

Each machine keeps `key_trust.json` beside `shader_trust.json`. It maps
a file to a digest and a decision:

- **the file** is its real path, as the shader store keys it, so a sync
  tool that replaces the file keeps the record;
- **the digest** covers every `key:` row, sorted, each pair
  length-prefixed, so that editing notes never moves it and changing any
  key always does;
- **the decision** is *accepted* or *not now*.

**Acceptance is checked whenever the keys change, not only on opening.**
The key reader compares the current digest with the accepted one every
time it rebuilds the keymap, which it does after any write to the
notebook's key rows, a drain included. Until they match, the notebook's
rows are not applied, and the prompt appears. So keys that arrive while
the notebook is open never apply under an acceptance given for other
keys.

The prompt appears when a notebook has key rows and this machine holds
no decision for that file and digest. *Use these keys* records accepted.
*Not now* records the refusal for that digest, changes nothing, and is
not asked again until the keys change. Settings, Key bindings can accept
a set that was refused.

**The prompt lists every change, removals included.** An empty row takes
a default key away, even one you never touched, because your layer only
wins on chords you set. So the list names each removal as one ("removes
Ctrl+S, Save"), not only each new key. Otherwise accepting a theme could
take Save away without saying so. The approved frame (KB9) draws only
added keys, so the removal line needs a frame of its own before the
theme layer is built.

A change you make to the notebook's keys yourself writes the new digest
as accepted in the same step, so you are never asked about keys you
just set.

**A store of its own, not the shader one**, because accepting keys must
never trust shaders, and trusting shaders must never accept keys. The
two decisions are kept apart for the same reason that binding a
decoration grants no trust in ADR-0024. A key compiles and runs no code,
but it does run actions, delete, archive and quit among them. That is
why a notebook's keys wait to be accepted, and why the prompt lists
them. A later change must not skip acceptance for keys that look
harmless.

### 5. The name the prompt shows

Only the keys travel, so the other machine has no theme to name. The
arrival prompt as approved says *"Its theme, Custom (from burl), changes
2 keys"*. The name is one more row, `keys_label`, holding the label of
the theme the keys were set under, written when the first key row is.
It is text only: nothing reads colours or fields from it. A notebook
whose row is absent shows *"This notebook changes 2 keys"*.

`keys_label` is classified with the non-settings keys, so that
`FileSettings` will write it and the gate stays exhaustive. It is
outside the digest, which covers `key:` rows only, so renaming the label
never asks again.

### Not decided here

- The view's group labels and the order of the dialog groups (the view's
  build).
- Whether an MCP tool reads or writes key rows. None reads or writes
  `file_settings` today.
- The keymap table's own spelling of each mode and action. This record
  takes them as given, so the table's first build fixes them, and
  renaming one later means rewriting the rows that use it.

## Consequences

- **Good.** No schema change, no migration and no new root tag. Older
  builds keep and pass on the rows. Keys and pins will merge by one rule.
- **Good.** The prompt asks once per new set of keys, per notebook, per
  machine, and never on an edit.
- **Bad.** Two orders now read `file_settings` rows, the pin's (file
  first) and the key's (you first). A reader that applies the wrong one
  is a real risk, so the key reader is the only code that reads `key:`
  rows, and a spec asserts that the settings chain never sees one.
- **Bad.** Where two copies change one chord at the same time, the later
  write wins and the other is dropped without a word, as a pin's would
  be under ADR-0040 §6.
- **Bad.** A revert rewrites every settings row as written by the
  reverting device, now. Once drains carry settings, a reverted copy's
  whole key layer therefore wins every later-write tie-break against the
  other copy's genuinely later edits, so a revert in one copy quietly
  brings old keys back in every copy it drains into. The same is true of
  pins, but a theme's tens of key rows make it far more visible.
- **Bad.** Until ADR-0040 §6 is built, keys reach another copy only as a
  whole file (§3). The theme layer waits for it.
- **Neutral.** A notebook can never remove a key you set. That is
  Paul's order, not a limit.

## Amendment — 2026-11-18

Since this record was accepted, a drain has started carrying settings.
This amendment corrects three things in the record above and changes
two of its rules. Where the two disagree, this amendment governs: the
second and third steps of §3's fix, and the spelling of a chord in §1.
Everything else stands as written.

Three names used below:

- **The key bindings plan** is the work this record serves: a view of
  every key, keys a person can change, and keys a notebook carries.
- **The theme layer** is the part of that plan that writes a notebook's
  key rows and reads them under your own, in the order §2 gives.
- **The bindings view** is that plan's list of every key, where a person
  sees each key and what it does, and changes one.

### A drain now carries settings

§3 says a drain carries no setting, and the Consequences say the theme
layer waits for that. A drain now merges every `file_settings` row key
by key against the common base, as ADR-0040 §6 describes: where both
copies changed one row, the later `updated_at` wins, then the greater
`device`. Key rows are `file_settings` rows, so a notebook's keys now
reach another copy by drain as well as by copy, fork and revert.

Three cases matter for key rows:

1. A row that one copy deleted, and the other left as it was in the
   base, ends deleted.
2. A row that one copy deleted, and the other changed, keeps the change.
3. An empty value and a missing row are different values. An empty
   value unbinds the chord; a missing row leaves the build's own key in
   place (defined below). So "unbind this chord" and "put the default
   back" merge as two different changes.

### Fixing a stranded action needs the build's own keys

§3's example: the base binds action X to chord c2. Copy A moves X to c4.
Copy B gives c4 to action Z. After the per-key merge, c2 is empty and c4
names Z, so X has no notebook key. §3 calls X *stranded* and fixes it in
three steps, each of which deletes rows.

Each action also has a key it gets with no notebook row at all. This
record calls that its *own key*; §3 calls it the action's default
chord, and the two names mean the same thing. Say X's own key is c1.
§3's second step deletes the notebook's row on c1 so that X gets c1
back.

Which chord is X's own key depends on the build that runs the drain.
None of the three versions of the rows records it. So fixing a stranded
action reads four things:

- the base;
- the rows of the copy the drain writes into;
- the rows of the copy being drained in;
- the build's own key table.

It still reads no clock.

**A row a person changed is kept.** Suppose that, while copy A strands
X, the person on copy B gives c1 to action Y on purpose. As §3 wrote
it, the fix would delete B's row on c1, and the person's choice would
vanish with no word. Now the fix never deletes a row on a stranded
action's own key that either copy changed since the base. That covers
a row added since the base, and a row whose value changed. The
exception applies whichever of §3's second and third steps would delete
the row. X then ends with no key at all, and the bindings view lists it
as unbound, where a person can bind it. Paul ruled the same way for a
file attached under two names in two copies: the drain asks which name
it keeps, rather than dropping one silently.

Three consequences follow.

**Every program that drains reads the same key table.** Three programs
run a drain:

- burl-ui;
- the `burl` command line;
- the serve host, which receives a notebook sent from another machine.

The key table lives in burl-ui's code today, and the command line and
the serve host do not load that code. If only burl-ui fixed stranded
actions, a drain from the command line would leave them stranded. The
same three versions would then make two different notebooks, depending
on which program drained them. So the key table moves to backend code
that all three programs load. That move is its own step of the key
bindings plan (slice 2m), before the theme layer. The theme layer then
adds the table as an argument to `FileSettings.after_merge`, the step
the drain runs after its per-key merge. That step is the one place the
fix runs. The drain's preview, which shows what a drain would change
before it runs, goes through the same step, so the preview and the
drain fix stranded actions the same way.

**Copies fix strands alike only when their builds have the same own
keys.** Suppose a later release changes X's own key from c1 to c5. A
copy on that release deletes the notebook's row on c5, where an older
copy deletes the row on c1. A person with the notebook on both machines
then finds a chord doing one thing on one machine and another on the
other, as a chord already can between two releases with different own
keys. Each fix only deletes rows, and a deletion reaches the other copy
by the first of the three cases above. Once the copies have drained both
ways, each holds both deletions, and their rows agree again. The keys
still differ where the two releases' own keys differ.

**Nothing warns the person when the keys differ.** This record adds no
warning; the bindings view on each machine lists the rows that machine
holds.

### A chord is spelled with accel, never ctrl

§1 writes chords with `ctrl`. The key table writes `accel`, which is
Ctrl on Linux and Cmd on macOS, because a person on a Mac presses Cmd
where a person on Linux presses Ctrl. A row written `ctrl+l` would name
a different chord on each machine. So a chord is written in one form:
the modifiers `accel`, `alt` and `shift`, in that order and each at most
once, then the key, all lower case, joined by `+`.

- A key that types a character is written as that character: `l`, `7`,
  `]`, `,`, `=`, `-`.
- Any other key is written as its name, in lower case: `enter`, `tab`,
  `escape`, `up`, `home`, `f2`, `kpenter`.
- Shift is always written as a modifier, never as the character it would
  type: `shift+]`, not `}`.

§1's example rows therefore read `key:tree:accel+l` with the value
`next-action`, and `key:tree:accel+]` with no value. §1's rule for a
mode where typing enters text reads the same way: a chord there must
hold `accel` or `alt`, or be a function key. On a Mac, Control counts as
`accel` as well as Cmd, so Control+L and Cmd+L are one chord and cannot
be bound apart.

A chord in any other form is not converted to this one. `ctrl+l`,
`shift+accel+l` and `Accel+L` are not chords: converting `ctrl` to
`accel` would let `ctrl+l` and `accel+l` be two rows for one chord,
which the per-key merge would keep as two keys. What happens to such a
row depends on how it arrives:

- burl's own writer refuses to store it, as `FileSettings` refuses any
  row outside its portable keys (§1);
- a row that is already in a file, or arrives by drain, is kept, carried
  by every drain, and ignored, as §1 treats any malformed row.

No build has written a key row, because `FileSettings` refuses every
`key:` row until the theme layer admits them. So no notebook holds a
key row in another form. The chord-text parser, `Keys::ChordText`,
writes and reads this form, and its spec holds the rows it does not
read.

## References

- **The key bindings plan.** Note 1501 in the project's own notebook.
- **The key bindings review.** Note 1520; Paul's answers, 2026-11-18;
  frames KB0-KB9.
- **The slice 0 inventory.** `slice0-shortcut-inventory.md`, attached to
  note 1501; read off source at `396a7161`.
- **ADR-0040.** `docs/adr/0040-a-pinned-setting-is-document-data-and-a-field-of-the-root.md`;
  §3 the table and unknown keys, §4 the pin's order, §6 the drain, §7
  revert.
- **ADR-0023.** `docs/adr/0023-icons-are-shaders-the-burl-carries.md`;
  §5 trust is per file and explicit.
- **ADR-0024.** `docs/adr/0024-decoration-binds-a-shader-to-a-named-region.md`;
  §5 the decoration theme; §10 ruling (h), binding grants no trust.
- **The shader trust store.** `ui/src/burl_ui/shader_trust.cr`,
  `ShaderTrust.file_key` and `ShaderTrust.digest`.
- **The portable-key gate.** `backend/src/burl/file_settings.cr:62-100`
  (`PORTABLE_KEYS`, the pinnable and non-settings classes) and `:177-180`
  (`set!` refuses others); read at `d96567e4`.
- **Every row hashed.** `backend/src/burl/merkle.cr:3560`; serialised as
  netstrings by `serialize_settings`, `merkle.cr:933`.
- **The drain carries no settings.** `Import::Source`,
  `backend/src/burl/import.cr:523`, has no settings field; the drain
  reads `file_settings` only at `import.cr:1640` (the fork plan's pins)
  and `import.cr:3421`; `backend/spec/file_settings_spec.cr:251-258`,
  eight pending examples for ADR-0040 §6; `backend/spec/fork_import_spec.cr:50-54`.
- **Revert rewrites every row.** `backend/src/burl/checkout.cr:478-482`,
  `restore_settings`.
- **The break pass.** burl-support, 2026-11-18, read at `e7b9311b`; a
  second read of the revision the same day.
- **The drain measurement.** A throwaway spec run by burl-keys,
  2026-11-18, at lane-keys `d96567e4` (`e7b9311b` plus NEXTACTION, which
  touches no backend file): the copy's `font_size` was `"23"` before the
  drain, home's body read `"edited in the copy"` after it, and home's
  `font_size` was `nil` before and after.
- **Readers by exact key.** `guidance.cr:562`, `seen.cr:100`, `seen.cr:130`,
  `seen.cr:184`, `read_only.cr:169`, `import.cr:3421`; the one reader of
  every row: `app_settings.cr:579` (to the settings chain, whose effective
  values read four named keys, `settings.cr:820-843`) and
  `app_manifest_context.cr:376` (the render manifest). The "This file"
  rows are a fixed list, `app_settings.cr:1673-1680`.
- **The Product guidance's desync rule.** Note 174, "Everyone else is
  offline".
- **The drain-settings merge.** `2b3b57c9`, key bindings plan slice 3b,
  ADR-0040 §6; `FileSettings.merge` and `FileSettings.merge_key`,
  `backend/src/burl/file_settings.cr`, read at `6164318a`.
- **The merge's after-merge step.** `FileSettings.after_merge`,
  `backend/src/burl/file_settings.cr:287`; its one call,
  `backend/src/burl/import.cr:3853`, `Pass#merge_settings`; read at
  `6164318a`.
- **Three callers run a drain.** `Database#import_from!`,
  `backend/src/burl/database.cr`; called at `backend/src/burl/cli.cr:645`
  (the command line), `backend/src/burl/serve/host.cr:776` (the serve
  host) and `ui/src/burl_ui/app_merge_preview.cr:135` (burl-ui); read at
  `6164318a`.
- **The key table.** `Burl::Keys::Keymap.default`,
  `backend/src/burl/keymap.cr` and `backend/src/burl/keymap_dialogs.cr`,
  moved there from `ui/src/burl_ui/` by the key bindings plan's slice
  2m; the UI reads it as `Burl::UI::Keys`.
- **The chord-text parser.** `Burl::Keys::ChordText`,
  `backend/src/burl/keymap_text.cr`; `ui/spec/keymap_text_spec.cr`.
- **The rulings on the key bindings plan.** Note 1501, 2026-11-18,
  burl-coordinator: the key table moves; the build dependence is
  stated; the chord form spells `accel`; the second step keeps a row a
  person changed; no warning is added.
- **Paul's ruling on a file under two names.** Note 430, the recipes
  plan, question N1, stable id `01a1ef2943d779288bda76e613acc125`; Paul
  chose option (iii): "Treat it as a rename, settled once: the drain asks
  which name the file keeps, then renames it everywhere, so both copies
  agree ... and the name is no longer dropped silently"; read with
  `burl_question_answers`, 2026-11-18.
- **The pending fix's specs.** `backend/spec/file_settings_spec.cr`,
  "fixing a stranded action (ADR-0057 §3, amended)": four pending
  examples, the theme layer's acceptance criteria.
- **The drain's preview.** `Import.report` → `Import.report_on` →
  `plan` → `Pass#apply!`, `backend/src/burl/import.cr:1003` and `:1118`;
  read at `6164318a`.
