# 0022. Spellcheck is a layer over the buffer, not a token kind

## Status

**Accepted — 2026-08-19.** Filed as five landable units, of which four
are built: #113 (the checker and its nix wiring), #117 (the settings
toggle), #114 (the squiggle) and #115 (suggestions and the body context
menu). Still open: #116 (the personal dictionary in the `.burl`) —
`Checker#learn` is wired to the menu's "Add to dictionary" and lives
only as long as the session does.

What the built part changed in this document is recorded inline where it
happened, rather than rewritten around it — see §1 on affixes being per
entry, which is the one place the argument as first written was wrong.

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
  not — that entry does not carry the possessive flag, while `note`'s
  does. "hunspell handles possessives" is the wrong model to reason from;
  "each entry declares which endings it takes" is the right one.
- **`Hunspell_add` copies no affix flags.** After adding `zzzqqq`, both
  `zzzqqq` and `Zzzqqq` pass (hunspell's own capitalisation rule) while
  `zzzqqqs` and `zzzqqq's` do not. #116 will have to decide whether a
  learned word should take endings, which is `Hunspell_add_with_affix`
  and an example word to copy from.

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
