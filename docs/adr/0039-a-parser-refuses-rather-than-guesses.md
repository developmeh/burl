# 0039. A parser refuses rather than guesses, and never discards a line

## Status

**Accepted — 2026-09-12.** Paul, on #530: a saved view was silently
discarding any clause this build did not know how to write, and the fix
turned on whether this rule was decided or merely proposed. It is
decided, and the cost was taken knowingly — for the grammar that failed,
compliance is a structural change to its parse result and to every
caller of it.

Three things follow from accepting rather than proposing. The element
model below is compliance rather than one option among two. The four
grammars named here are **auditable** against it rather than assumed to
follow it — that audit has now been run once and is recorded under "The
fifth grammar". And a fifth or sixth grammar inherits the rule instead
of meeting it by luck.

It was proposed on 2026-09-05, stating a rule three of burl's parsers
had already arrived at separately, written down so the fourth would not
have to rediscover it and so the three could be held to it. The fourth
was never the problem. A fifth arrived, promised the property in a
comment, and did not implement it.

## Context

burl reads four grammars — todo.txt, markdown, PlantUML sequence
diagrams, and the block model under every note body. Each is a
*subset*: none implements the whole of what its format allows, and none
ever will.

A subset has two possible failure modes when it meets input it does not
understand, and they are not equally bad.

It can **guess**, and render something. The result is plausible, wrong,
and silent — the reader has no way to know the tool did not understand,
because a diagram appeared, a task parsed, a line drew.

It can **refuse**, naming what it did not understand, and render the
rest.

The second is strictly better and the project has learned it three
times, at cost, in three unrelated places:

**#321.** `code_language` answered "which lexer" for one format and
left every other body on the markdown walk, so `todotxt`, `plain` and
`richtext` buffers were tokenised by markdown's grammar. A todo.txt
task indented four spaces became a markdown indented code block, ran
through the generic-English keyword set, and drew "Ask", "which" and
"in" as syntax highlighting. Nothing failed. It just quietly lied about
what the text was. `body_tokens.cr` now states the rule outright: *a
buffer that is not markdown is not walked as markdown.*

**todo.txt.** `todotxt.cr` makes the round trip a documented property
rather than an aspiration — `Todotxt.parse_line(s).to_line == s`, for
any `s`, including lines the library does not model. `#to_line` is
explicitly *not* a pretty-printer. A line it does not understand
survives it byte for byte.

**PlantUML (#339).** Every line becomes exactly one element, and a line
the shard does not understand becomes an `Unsupported` carrying its
original number and text. `Diagram#renderable?` is false while any
exists. The subset can therefore never draw a diagram that is missing a
construct without saying so.

Three parsers, three authors, one rule, never stated.

## Decision

**A parser in this project refuses rather than guesses, and never
discards a line.**

Concretely, for anything that reads a grammar here:

- **Every input line maps to exactly one output element**, including
  the ones the parser does not understand. There is no path that drops
  a line.
- **An unrecognised line keeps its position and its bytes**, so the
  original is always reconstructable and the reader can be shown what
  was not understood.
- **The parser can be asked whether it understood everything**, and
  callers that render are expected to ask. `renderable?` is the shape;
  a count of unsupported elements is the same answer.
- **A format is never processed by another format's grammar** because
  no specific handler matched. The fallback is *plain*, not *markdown*
  — #321's whole lesson.

## Consequences

The visible cost is that burl will sometimes say "this line is not
understood" where another tool would have drawn something. That is the
point rather than a regression: the alternative is being wrong quietly,
and a person cannot correct what they cannot see.

The cost that is easier to miss: **a subset now has to know what it
does not cover.** That is exactly what a conformance table is —
#339's has 67 rules asserted and 13 marked not-yet, and the not-yet
rows are what let the parser refuse *by name* rather than generically.
A parser that cannot enumerate its gaps can only refuse everything or
guess.

This also gives the render side something to draw. A gap the parser
can name is a gap the UI can mark — which is the same shape as #338's
write-conflict gutter, where the honest answer was a mark in the
margin rather than silently picking a version.

## The fifth grammar, and how to tell a hard one from an easy one

Added 2026-09-12, on accepting. Everything above was written from three
parsers that already complied. **This section is what the fourth and
fifth taught, and it is the part that tells you whether you are about to
have a problem.**

### The audit, run for the first time

Accepting the rule made the four named grammars checkable rather than
assumed. Checked against the code, not against this document:

| grammar | verdict | what says so |
|---|---|---|
| todo.txt | complies | `Todotxt.parse_line(s).to_line == s`, asserted in the shard's own spec, with idempotence beside it |
| PlantUML | complies | `Unsupported < Element`, *"every line becomes exactly one of these"*, `renderable?` and `unsupported`, reasons asserted |
| block model | complies | `Blocks.join(Blocks.split(body)) == body` for every body, asserted over a table of the awkward cases |
| markdown | complies **with the clause it can satisfy, and was never tested by the other** | #321's fallback — only a `markdown` buffer reaches cmark — and a tiling the spec asserts covers every column of every line |

**The markdown row is not a fourth tick and should not be counted as
one.** `body_tokens.cr` is a display tokeniser with no write path, so it
cannot lose anything on the way back because there is no way back. It
satisfies the no-other-grammar rule and the every-line rule. The
preservation half has never applied to it, and a reader counting four
compliant grammars should not discover that later.

### The fifth: a clause grammar this ADR never enumerated

`Burl::SmartView` reads a saved view's body — one filter clause per
line. It is not among the four above and did not exist when they were
counted. Its author wrote, in the file, that a body carrying a clause
kind from a newer build *"still opens here and loses nothing on the way
back"* — this rule's property, named — and the code did the opposite.

`.rewrite` regenerated the body from the query, so the output could only
ever contain lines this build knows how to spell. A **no-op** write was
enough: parse a body, hand the same query straight back, and the
unrecognised line was gone. No conflict, no refusal, nothing reported.
Reachable in shipped code by typing a line into a view and clicking a
tag (#530).

So the rule correctly predicted its own next instance, in a grammar it
did not list, in a document still Proposed, where the new author knew
the property well enough to promise it.

**#531 closed it, and the shape test is what said how.** `SmartView.parse`
answers a sequence with one element per body line — a clause, an
unknown key, a value it could not read, or a line that is not a clause
at all — so the parse result is now the same shape as the input and
writing is carrying again. `.rewrite` builds its output from that
sequence, and the note's blocks are reduced to an id pool: hand it an
empty one and an unrecognised line still comes back, at its position,
byte for byte. Before #531 that line survived only because `.rewrite`
happened to be given the blocks and re-parsed them, which is a property
of one call site rather than of the grammar.

The reporting half exists now too — both populations, told apart — and
**it has no caller.** Paul has decided an unsupported clause gets a mark
in the margin; it is unscheduled rather than undecided. Until it lands,
`Parsed#gaps` is reachable from specs alone, which is a deletion
candidate's profile and is not one.

### The shape test

**Ask of a new grammar: is the parse result the same shape as the
input?**

- **Same shape** — a todo.txt line parses to a line, a block splits to a
  line, a PlantUML line becomes one element in a list of elements. Then
  writing is **carrying**, and carrying a line you did not understand is
  free. You keep it and write it back out.
- **Different shape** — a view body parses to a `Query`. Then writing is
  **regeneration**, and regeneration can only emit what the writer knows
  how to spell. An unrecognised line has nowhere to live between the
  two.

That is why the answer above is an element model and not a
keep-a-list-of-refusals rule. A side-list satisfies *reported* and
cannot satisfy *kept*, because nothing maps a side-list back into a
body. The element model makes the parse result the same shape as the
input, which is the property the three easy grammars have for free.

### And why the rule did not protect the case that needed it

**The four examples this ADR was written from are all easy cases, and
the rule was derived from three of them.** A rule generalised only from
parsers where the property falls out for nothing is a rule nobody had to
*implement* — so it reads as obviously true, attracts no scrutiny, and
says nothing about what obeying it would cost anywhere else.

The fifth instance is the first that had to pay, and it is the one that
broke. Apply the shape test before writing the parser, not after: it is
answerable in a sentence, and it tells you whether this rule is free or
is a design constraint on your parse result.

## Alternatives considered

**Guess, and be right most of the time.** Every format here has a
common case that is easy and a tail that is not, and a tool that
handles the common case silently is genuinely more pleasant until the
day it is wrong. #321 is what that day looks like: months of bodies
highlighted as code, nobody reporting it, because highlighted text does
not look broken.

**Refuse the whole document on the first unknown line.** Simpler to
implement and honest, but it makes a subset useless — one unsupported
construct and nothing renders. The per-line rule keeps the parser
useful while it is incomplete, which is the state every parser here is
in permanently.

**Leave it as three local conventions.** What has been happening. It
works, and it cost three separate discoveries; the fourth parser will
pay again. The rule is cheap to state and free to follow once stated.
