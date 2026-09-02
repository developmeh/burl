# todo.txt conformance

Every rule in [the format][spec], what this shard does about it, and the
spec example that proves it. Written for ticket [#281][281], which found
four places where "kind of implements todo.txt" was doing real damage.

Read the **Asserted by** column as the point of the document. A
conformance claim nothing runs is a claim about the day it was written,
and this file is checked: `todotxt/conformance-check.sh` refuses if a row
here names an example `spec/todotxt_spec.cr` does not have, and it runs
inside `nix flake check` as `checks.todotxt-conformance`. Renaming an
example without touching this table fails; deleting one fails; adding a
row for an example that does not exist yet fails.

[spec]: https://github.com/todotxt/todo.txt
[281]: https://todo.sr.ht/~ninjapanzer/burl/281

## The rules

### Incomplete tasks

| # | The rule | This shard | Asserted by |
|---|---|---|---|
| 1 | "If priority exists, it ALWAYS appears first" — an uppercase A–Z in parentheses, followed by a space | Read into `#priority`, written back into the leading slot (`Placement::Leading`) | `parses a priority, and only an uppercase one` |
| 1 | `(a)` is not a priority | Left in `text` as four characters of prose, never lifted into the field | `parses a priority, and only an uppercase one` |
| 2 | "A task's creation date may optionally appear directly after priority and a space", `YYYY-MM-DD` | Read into `#creation_date`; the date-shaped token only, positionally | `keeps the priority that precedes a creation date` |
| 2 | With no priority, the creation date comes first | Read into `#creation_date`, not `#completion_date` | `reads an open line's single date as the creation date` |
| 3 | "Contexts and Projects may appear anywhere in the line after priority/prepended date" | `#projects` / `#contexts`, an index into `text` rather than a partition of it | `collects multiple projects and contexts, keeping them in the text` |
| 3 | A `+` or `@` inside a word is not a tag | Word-start anchored, so `a@b.com` and `C++` are prose | `does not mistake an infix + or @ for a tag` |

### Complete tasks

| # | The rule | This shard | Asserted by |
|---|---|---|---|
| 1 | "A completed task starts with a lowercase x character" followed by a space | `#done`; `xylophone` and a bare `x` are ordinary tasks, and `X` is not a marker | `only treats a leading 'x' followed by whitespace as the done marker` |
| 2 | "The date of completion appears directly after the x, separated by a space" | `#completed` writes it there, whatever the priority placement | `puts the completion date directly after the marker, not after the priority` |
| 2 | A creation date follows the completion date | Both read positionally, first then second | `parses a done line, keeping the completion and creation dates` |
| 2 | A third leading date is task text | Parsing stops at two | `stops at two dates, leaving a third in the text` |

### Additional file format definitions

| The rule | This shard | Asserted by |
|---|---|---|
| `key:value`, with key and value non-empty | `#pairs`, one value per key, in first-appearance order | `reads every pair on the line, in first-appearance order` |
| Neither half contains whitespace or a colon; exactly one colon separates them | `KEY_VALUE`'s `[^\s:]+` halves and its `(?=\s\|\z)` lookahead — `due:a:b` is not a pair | `requires exactly one colon, as the format does` |
| A pair needs a word boundary before it | `overdue:soon` is a pair with key `overdue`, never a `due` of `soon` | `does not read a pair out of the middle of a word` |
| Unknown keys are a tool's own business | Read, reported, never rewritten — `t:`, `rec:`, `id:` survive any edit | `leaves every other key/value pair where the file put it` |
| A repeated key — **the spec is silent**, so this is a choice, not conformance | First value wins on read; `#with_pair` leaves the key single on write. The line keeps both tokens | `reports one value per key, the first, as the tag index reports one project` |
| `due:` is the key this library gives semantics to | `#due`, `#pairs["due"]?` and `#with_due` all agree, off one lexer | `reads the one key/value pair with a field of its own` |
| A value beginning `//` is a pair like any other — **this library does not report it**; see "Where this library deviates on purpose" | `https://example.com` is a URL in somebody's sentence, not metadata. `Reading.strict` reads the letter | `does not read a URI's authority as a pair` |

## Beyond the specification

The format says a completed task's priority is optional and then says
nothing about where it goes, so tools disagree and files contain all
three spellings. Reading accepts every one of them; writing emits one,
chosen by the caller. That asymmetry is the library's central rule and
is why `Placement` is an enum rather than a flag.

| Spelling | Who writes it | `Placement` | Asserted by |
|---|---|---|---|
| `x 2026-08-22 (A) …` | topydo, simpletask; this shard by default | `AfterDates` | `writes todo.sh's spelling when a caller asks for it` |
| `x 2026-08-22 pri:A …` | `todo.sh`, the reference implementation | `KeyValue` | `reads todo.sh's completed priority as a priority` |
| `x (A) 2026-08-22 …` | seen in the wild; never written | read only | `accepts a completed line's priority before the completion date too` |

`x (A) 2026-08-22 …` is the one the format actually rules out — a reader
looking for a date directly after the `x` does not find one. It is read
because files contain it and never written, which is the whole shape of
the split: **round-tripping must preserve even non-conforming input
verbatim, but a transition must emit conforming output.**

| Also read, deliberately | Why | Asserted by |
|---|---|---|
| `2026-13-45` in a date slot | A date-shaped token that is not a day; rejecting it would move it into `text` and change what the line *says*. `.parse_date` is the one place with an opinion | `is nil for a value that is shaped like a date but is not one` |
| `due:tomorrow` | In files people keep. `#due` is a `String?` for exactly this | `takes the value verbatim rather than requiring a date` |
| Tabs, doubled spaces, indents, trailing space | Not canonical in the wild and not meaningful; captured in `Layout`, never normalised | `preserves the whitespace a file happened to have` |
| `x` with no completion date | The format wants one; a file that omits it still has to survive a read | `still round-trips a non-conforming done line somebody else wrote` |

## Where the spec contradicts itself

Two of the format's rules are stated twice on the same page and the two
statements disagree. `README.md` is prose; `description.svg`, linked
from it, is a diagram. **This library follows the prose, both times.**

| The question | `description.svg` says | The prose says | This library |
|---|---|---|---|
| Is a creation date required on a done line? | "Optional -- Creation Date (must be specified if completion date is)" | "This is a complete task: `x 2011-03-03 Call Mom`", and "With the completed date (required), if you've used the prepended date (optional)…" | Optional. `#completed` adds nothing a line did not have |
| Where does a done line's priority go? | Immediately after the `x` | Rule 2: the completion date goes "directly after the x", priority after the dates | After the dates. `x (A) …` is read and never written (above) |

The evidence for taking the prose as definitive, rather than it merely
being the half we prefer:

- **The reference implementation agrees with the prose.**
  `todo.txt-cli`, run on a task with no creation date, writes
  `x 2022-10-30 test issue 70` -- a completion date and no creation
  date, which the diagram forbids. Transcript in
  <https://github.com/todotxt/todo.txt/issues/70#issuecomment-1296405954>.
- **The diagram contradicts the README's own worked example.**
  `x 2011-03-03 Call Mom` is given under Rule 1 as *the* example of a
  valid completed task, and has no creation date.
- The prose marks the completion date "(required)" and the creation
  date "(optional)" in the same sentence, which is the only place
  either word is applied to either field.

What this is **not** is a resolved question. todotxt/todo.txt#70 --
"Ambiguity in the current todo.txt 'spec'" -- has been open since
January 2022, every comment on it is from an outside contributor, and
no maintainer has ruled. One commenter posted the diagram as evidence
that the completion date was optional and then corrected themselves
("my comment about the svg showing optional is wrong!"); another, a
year later: "The description image underlines that creation date must
be specified if completion date is, but then the very examples in this
issue have a completion date with no creation date... sigh."

So the row above is a **choice this library makes**, recorded because
somebody reading `description.svg` will otherwise conclude burl has a
bug -- which is exactly what happened, in
<https://todo.sr.ht/~ninjapanzer/burl/287>, and cost a nearly-landed
change to `#completed` that broke the complete-then-reopen round trip
over the whole corpus before the specs caught it.

## Where this library deviates on purpose

**Not the same claim as the section above.** There the spec says two
things and this library picks one. Here the spec says one thing, it is
unambiguous, and this library does something else -- which is a
deviation and has to be written down as one, with the reason and the way
back. There is exactly one, from [#302][302].

| The rule | This shard | Asserted by |
|---|---|---|
| A `key:value` value beginning `//` is a value like any other: `https://example.com` is the pair `https` = `//example.com`, both halves non-empty and colon-free with one colon between | **Not reported as a pair.** A value opening `//` is a URI authority, and nobody writing a URL inside a task means it as metadata | `does not read a URI's authority as a pair` |
| The rule is the `//`, not the scheme | `mailto:paul@example.com` and `tel:+15551234` stay pairs: no authority, so nothing to mistake. There is no scheme list, so nothing has to be told that `ftp` and `file` exist | `keeps a scheme with no authority as an ordinary pair` |
| The way back | `Todotxt::Reading.strict`, passed to `.parse_line` / `.parse`. Every reported deviation disappears and the letter of the format applies | `reads a URI as a pair when a caller asks for the format's letter` |
| The writers agree with the reader | `#with_pair` and `#with_due` refuse a `//` value under the default reading, and `#with_pair(key, nil)` leaves a URI in the sentence -- a writer must not put a token on a line its own reader ignores, in either direction | `refuses to write a value its own reading would not read back` |

### Why deviating is safe here

`parse_line(s).to_line == s` is untouched. The URL lives in `text`,
`#to_line` writes `text` verbatim, and no byte moves in either
direction: a tool that disagrees with this rule opens the identical
file and reads the identical line. Only what this library *reports* as
a pair changes, and only for a token shape no tool uses as metadata.

That is the whole difference from escaping or quoting the token, which
was considered alongside this and dropped. Quoting would have made the
same bytes mean different things in burl and in `todo.sh`,
undetectably. This cannot.

For the same reason the opt-out is an argument at a call site and never
a setting beside the file: a configuration that travelled with a
`.txt` would make a line mean one thing on the machine that wrote it
and another on the machine that read it, which is the failure the
paragraph above is claiming this design avoids.

### The false positive

`3://4` is dropped, and it is a URL to nobody. It is recorded rather
than hidden because it is a **deviation, not a derivation**: the rule is
"a value beginning `//`" and `3` is a key by the format's grammar, so
the token goes. RFC 3986 would not call `3` a scheme -- a scheme must
begin with a letter -- so the loss is scheme-shaped by accident rather
than by the rule. Reading it as a pair costs `Reading.strict`, and the
case is asserted rather than merely admitted, in
`reads a URI as a pair when a caller asks for the format's letter`.

[302]: https://todo.sr.ht/~ninjapanzer/burl/302

## Not in scope

Deliberate, so that an absence is not read as an oversight:

- **`done.txt` archiving, `todo.cfg`, and the `todo.sh` command set.**
  This is a parser for one line and a writer for one line. What a file
  is, where it lives and when a task moves out of it are an
  application's decisions.
- **Recurrence.** `rec:1w` is read as a pair like any other and nothing
  computes the next occurrence. It is a convention several tools spell
  differently, not part of the format.
- **Sorting and filtering.** `#priority`, `#due`, `#projects` and
  `#contexts` are what a caller sorts on; the ordering itself belongs to
  whoever is displaying the list.
- **Normalising a file.** There is no pretty-printer and there will not
  be one. The contract is `parse_line(s).to_line == s`, and a library
  that reformats somebody's file because it touched an unrelated line of
  it is worse than one that cannot edit the file at all.

## Re-checking

    cd todotxt && crystal spec  # 95 examples, no display, no link step
    ./conformance-check.sh      # every row above names a real example
    ./doc-examples-check.sh     # every `# =>` in a doc comment is real

All three run inside `nix flake check` as `checks.todotxt-spec`,
`checks.todotxt-conformance` and `checks.todotxt-doc-examples`.

The property underneath all of it is the corpus in
`spec/todotxt_spec.cr` — ninety-odd lines that are mostly *other
people's* todo.txt, including the format README's own counter-examples
and `todo.sh` output, each asserted to survive `parse_line` → `to_line`
byte-identically. It is deliberately not hand-picked to pass.
