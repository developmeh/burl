# 0022. Spellcheck is a layer over the buffer, not a token kind

## Status

**Accepted — 2026-08-19.** Filed as five landable units and all five are
built: #113 (the checker and its nix wiring), #117 (the settings
toggle), #114 (the squiggle), #115 (suggestions and the body context
menu) and #116 (the personal dictionary in the `.burl`), which landed
last and is recorded in §3 below.

What the built part changed in this document is recorded inline where it
happened, rather than rewritten around it — see §1 on affixes being per
entry, which is the one place the argument as first written was wrong.

#116 left two questions open behind it and both are now answered, in §3:
**#252** built the screen that takes a word back out, and **#253** — the
words being outside the Merkle hash — is closed won't-fix, with the
reasoning in [0016](0016-sync-stable-ids-and-content-blocks.md)'s
2026-08-25 addendum. #251 (whether a learned word should take affixes)
is answered in §3: it takes a regular noun's -s and -'s, and nothing
else.

## Context

burl is a place people write prose. It has had no spellcheck, and the
three questions that decide what adding one costs were all open:
what knows whether a word is a word, where a misspelling appears, and
where the words a person adds are kept.

Two pieces of existing structure constrain the answer more than they
first appear to.

**The editor's tokens are non-overlapping.** `SyntaxHighlighter.tokenize`
returns `[start_col, end_col)` runs in ascending order, and
`body_tokens.cr` says so out loud: "Tokens returned are non-overlapping,
in ascending column order, and cover only the *interesting* spans". A
misspelling does not respect that. `## Teh heading` is a `:heading` token
*and* a misspelled word in the same three columns, and `[[Recieve]]` is a
`:link` token that is also wrong. So a `:misspelled` token kind cannot be
added to that stream without either breaking the non-overlap invariant
every consumer relies on or silently losing every misspelling that lands
inside a heading, a link, a bold run or a list marker — which is most of
them.

**The tokenise is already the expensive thing.** Ticket #34 put
`BodyMemo` in front of it precisely because tokenising an unchanged
buffer sixty times a second was the frame cost. Anything that walks every
word of every line has to arrive behind the same cache, not beside it.

## Decision

**Spellcheck is a second, independent layer over the same buffer**:
its own function, its own memo, its own draw pass, overlapping the token
stream freely and changing nothing about it.

### 1. hunspell, from nixpkgs, baked in at compile time

`libhunspell` plus `hunspellDicts.en_US`, wired exactly the way
`dejavu_fonts` already is: the dictionary's store path is baked into the
binary as a compile-time `env()` macro, so nix's reference scanner puts
the dictionary in `burl-ui`'s runtime closure and it cannot be
garbage-collected away from an installed copy.

This is a fourth C dependency beside raylib, sqlite and cmark-gfm, and
that is the whole cost of it. What it buys is the part a word list cannot
fake: hunspell's `.aff` file encodes affix and compounding rules, so it
knows `recompiling` and `note's` without anyone writing morphology by
hand, and `Hunspell_suggest` is a real suggester rather than an edit
distance. `Hunspell_add` takes a word at runtime, which is what a
personal dictionary needs.

Measured against the exact dictionary this flake pins, because two things
that sound like general rules are not:

- **Affixes are per entry.** `burl` is in the dictionary and `burl's` is
  not — its entry, `burl/DS`, carries no possessive flag. `note's`
  passes only because the word list spells it as an entry of its own.
  "hunspell handles possessives" is the wrong model to reason from;
  "each entry declares which endings it takes" is the right one.
- **`Hunspell_add` copies no affix flags.** After adding `zzzqqq`, both
  `zzzqqq` and `Zzzqqq` pass (hunspell's own capitalisation rule) while
  `zzzqqqs` and `zzzqqq's` do not. A learned word takes endings only
  through `Hunspell_add_with_affix` and an example word to copy them
  from, which §3 settles.

The C API is nine functions (`Hunspell_create`, `_spell`, `_suggest`,
`_free_list`, `_add`, `_destroy` are all this needs), which makes the
Crystal binding small enough to be uninteresting — the same bet
`markdown.cr` makes on cmark-gfm, in the same place, for the same reason.

### 2. The checker is raylib-free and specced, like every parse half

`markdown.cr` and `todotxt.cr` are the standing precedent: the part that
decides *what the text means* is a module of plain functions with no
raylib in it and a spec file beside it, and only the part that knows what
a pixel is lives in the renderer. Spellcheck splits the same way, and the
half worth specifying hardest is not "is `teh` misspelled" — hunspell
answers that — but **which spans of a line are even prose**. A fenced
code block, an inline `code span`, a URL, a `[[wikilink]]`'s target and a
todo.txt `+project` tag are all text that must not be checked, and
getting that wrong produces a screen of red squiggles under correct
input, which is worse than no spellcheck at all.

### 3. The personal dictionary lives in the `.burl`

A table in the database, migrated in like every other schema change.
[0010](0010-single-portable-file.md) says a `.burl` is one portable file
you can mail to somebody; the words that make *your* notes spell-clean
are part of that file's meaning, not a property of the machine you last
opened it on. Putting them in `settings.json` would also inherit the
macOS config-dir gap (HANDOFF.md: burl uses XDG where macOS wants
`~/Library`), which is a bug the dictionary should not have to wait on.

#### What #116 built, and the four things it had to decide

`dictionary` is one table (`word TEXT PRIMARY KEY COLLATE NOCASE`,
`created_at`) at schema **12** — the ticket said 6 and had been wrong for
five versions by the time it was read, which is a fair advertisement for
[0025](0025-migration-steps-are-guarded-by-the-schema.md): the step is
guarded by asking whether the table is there and does not care what the
header integer says. `Burl::Dictionary` owns the rows and has never heard
of hunspell; `App#reopen_speller!` is the only place a `Checker` is
made, so "which words does this checker know" has one answer.

- **Adding.** The menu entry #115 already built. It now writes the row as
  well as telling the open handle, and marks the file dirty only when a
  row actually appeared.
- **Removing.** Not built by #116, and not an omission a follow-up
  commit could close: the menu opens on a *misspelled* word, and a word
  in the dictionary is by construction never misspelled again, so the
  opposite verb has nowhere in the editor to live. It needed a screen
  that lists the words, and
  [#252](https://todo.sr.ht/~ninjapanzer/burl/252) built one —
  `Mode::Dictionary` (`ui/src/burl_ui/app_dictionary.cr`), the outline
  column's fourth occupant beside Find and the task list, reached from a
  File-menu row that is present only when the file has words in it.
  Delete asks, Delete again removes, and the CONTEXT column's
  arm-then-confirm gesture is borrowed whole rather than reinvented.

  Two smaller shapes were weighed and rejected there, both worth naming
  because both look cheaper. Opening the *body's* menu on a known word
  and offering "Remove" would have cost three lines and `#knows?`, and
  can only reach a word that still occurs in a note — fix the sentence
  and the word is unreachable, which is this bullet's own gap moved one
  step along. A `burl-backend dictionary forget` verb fits ADR-0012's
  CLI and asks somebody to leave the app to undo something the app did,
  with no frame a render scenario could look at.

  `DELETE FROM dictionary` in stock `sqlite3` still works, and ADR-0011's
  recovery ladder does not stop applying because an affordance arrived.
- **Case.** One row per word, and `Checker#learn` adds the word *and* its
  lowercasing. hunspell's capitalisation rule runs one way only —
  measured: `zzzqqq` learned admits `Zzzqqq` and `ZZZQQQ`, while `Zzzqqq`
  learned leaves `zzzqqq` a misspelling — so without the second add, a
  proper noun learned at the start of a sentence squiggles in the middle
  of one. Lossless here because §2's word rule never offers an acronym or
  a camel-case identifier, so every word that can arrive is lowercase
  with at most an initial capital.
- **Sync.** The words are **not** in the Merkle hash and therefore do not
  travel. They belong to the database rather than to any note, so there
  is no field of `burl-note-v3` for them; a published copy forks with
  whatever words it was copied with, and additions on either side do not
  survive a drain.

  #116 filed that as [#253](https://todo.sr.ht/~ninjapanzer/burl/253),
  reading it as the third such gap after `icon` and attachments (#60).
  **It is not the same gap, and #253 is closed won't-fix** —
  [0016](0016-sync-stable-ids-and-content-blocks.md)'s 2026-08-25
  addendum is the decision. The short version: those two are a note's
  field or are keyed on a note, so they join the tree by being named and
  bumping a tag, while this is the only database-level authored table in
  the schema and would need a new object kind under the forest root. A
  hash is also only half the mechanism — `Import.apply!` is note-shaped
  end to end — and of the two open gaps this is the one that costs a
  squiggle where #60's costs a file. The addendum also corrects #253's
  stated blocker, which was tombstones and is not one.

A learned word takes a regular noun's endings: `Checker#learn` adds it
with `Hunspell_add_with_affix`, copying the flags of `desk`
(`Spell::MODEL_WORD`), so `burl` learned also passes `burls` and
`burl's`. Paul ruled a fixed noun model on 2026-10-30, accepting that a
learned verb or adjective gets noun endings and an irregular plural is
still flagged. `desk` was measured rather than taken from the ruling's
example: in the pinned dictionary `desk/SM` expands to exactly `desk
desks desk's`, while `book/SBJGMD` also gives `booked`, `booking` and
`bookable`. The table keeps the word alone and every open replays it,
so no row needed migrating and forgetting a word drops its endings with
the handle
([#251](https://todo.sr.ht/~ninjapanzer/burl/251)).

### Rejected: a plain word list in Crystal

No new C dependency and trivially testable, which is genuinely
attractive. It fails on morphology: an English word list that does not
know affixes flags `recompiling`, `burl's` and every plural it did not
enumerate. Suggestions would be edit distance over a `Set`, which ranks
by typo shape rather than by what people actually mistype. The cost of
the C dependency is one line of nix; the cost of hand-written morphology
is unbounded.

### Rejected: SQLite's `spellfix1`

burl already links SQLite, which makes this look free, and it is not:
`spellfix1` is not in the default build, so it still means compiling C —
and what it provides is edit-distance suggestion over a word list, not
affix handling. The same work for a worse dictionary.

### Rejected: a `:misspelled` token kind

The non-overlap argument above. Also a layering violation:
`raylib-widgets` has zero dependencies by design, and a spellchecking
tokenizer inside it would either link hunspell there or reimplement the
word-boundary rule a second time — the exact drift `body_tokens.cr`
already refuses for `[[wikilinks]]`.

## Consequences

- **A fourth C library in the closure.** `nix develop` and both
  `flake-module.nix` linker paths grow a `hunspell` entry, and a plain
  `crystal build` outside nix needs it on `LIBRARY_PATH` like it already
  needs sqlite and cmark-gfm.
- **Checking is per-visible-word, behind a memo, or it is a frame cost.**
  The buffer-wide tokenise is memoised because it had to be; this arrives
  behind the same cache and must not be re-derived per frame.
- **The prose/not-prose rule is the part that will be wrong first**, and
  it is the part with a spec. Every false squiggle is a bug report about
  spellcheck being noisy, and the fix is nearly always here rather than
  in hunspell.
- **English only, to start.** `hunspellDicts` has ~100 languages and the
  binding takes a path, so this is a settings question rather than an
  architectural one — but a second dictionary is a second store path in
  the closure, and "which languages ship" is a packaging decision nobody
  has made yet.
- **The rendered views are out of scope.** The markdown/todotxt
  structural views (`app_markdown.cr`, `app_todotxt.cr`) draw a read-only
  rendering, and a squiggle there marks text you cannot put a caret in.
  Deliberately not filed as a ticket, per the convention that an open
  ticket claims something is pending.
