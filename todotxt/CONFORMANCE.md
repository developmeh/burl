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

    cd todotxt && crystal spec  # 88 examples, no display, no link step
    ./conformance-check.sh      # every row above names a real example
    ./doc-examples-check.sh     # every `# =>` in a doc comment is real

All three run inside `nix flake check` as `checks.todotxt-spec`,
`checks.todotxt-conformance` and `checks.todotxt-doc-examples`.

The property underneath all of it is the corpus in
`spec/todotxt_spec.cr` — ninety-odd lines that are mostly *other
people's* todo.txt, including the format README's own counter-examples
and `todo.sh` output, each asserted to survive `parse_line` → `to_line`
byte-identically. It is deliberately not hand-picked to pass.
