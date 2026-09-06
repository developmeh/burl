# 0039. A parser refuses rather than guesses, and never discards a line

## Status

**Proposed — 2026-09-05.** Nothing to build: this states a rule three
of burl's parsers already follow, each having arrived at it separately.
It is written down so the fourth does not have to rediscover it, and so
the three can be held to it.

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
