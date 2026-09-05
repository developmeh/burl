# PlantUML sequence-diagram conformance

Every rule of the sequence-diagram dialect this shard reads, what it
does about it, and the spec example that proves it.

**There is nothing to conform *to*.** PlantUML has no normative grammar,
no conformance suite and no document to implement against -- only twenty
years of Java whose behaviour *is* the definition, written
overwhelmingly by one person (`arnaudroques`, 2050 commits; the next
human, 290). So the rows below are not readings of a specification. They
are **measurements of an implementation**, taken by hand against the
binary named in the Oracle row, and they are exactly as durable as that
statement makes them sound.

Read the **Asserted by** column as the point of the document. A
conformance claim nothing runs is a claim about the day it was written
-- `todotxt/CONFORMANCE.md`'s sentence, and it is more true here, not
less, because the thing being claimed about moves. `conformance-check.sh`
refuses if a row names an example `spec/plantuml_spec.cr` does not have,
and it runs inside `nix flake check` as `checks.plantuml-conformance`.
Renaming an example without touching this table fails; deleting one
fails; adding a row for an example that does not exist yet fails.

**And a row that claims something with nothing behind it fails too.**
That is one gate stricter than the todotxt table, deliberately: over
there, a row with prose in the last column was a summary of a published
format, and the reader could go and check. Here the last column is the
only evidence there is. A rule is either asserted by a named example or
its last cell says `not yet` -- there is no third state, and
`conformance-check.sh` enforces it.

## The oracle

| | |
|---|---|
| Oracle | PlantUML **1.2026.8**, commit `149874a`, built 2026-09-05 15:58:49 UTC |
| Binary | `native-plantuml-linux-amd64-1.2026.8.zip` -- the official GraalVM native image, no JVM |
| How | run by hand at generation time; every verdict below was read off it, then written down |
| Not | a build dependency. Nothing in `nix flake check` downloads it |

The version matters more than it usually would, because it is the whole
citation. When a row says "the reference implementation rejects this",
the reference implementation it means is that one. **The oracle is what
will drift**, and the row that stops being true will not announce
itself: re-run the probes against a newer binary rather than trusting
this file's age.

Two notes on driving it, which cost an hour to find:

- `-tutxt` (ASCII art) is the backend that works without a system font
  configuration. `-tsvg` and `--check-syntax` both initialise AWT and
  die with `Fontconfig head is null` on a machine with no `/etc/fonts`,
  which looks exactly like a parse failure and is not one.
- The ASCII backend cannot *draw* notes, dividers, delays or `ref`
  frames -- it throws `UnsupportedOperationException` from
  `AsciiBlock`. That is a renderer limit and **not** a syntax verdict;
  reading it as one would have marked five correct constructs invalid.
  A parse failure is exit 200 with a `Syntax Error?` banner.

## Scope

**Sequence diagrams only.** It is the one PlantUML family whose layout
is self-contained: deterministic column assignment and vertical flow, no
Graphviz. Running the oracle with no `dot` on `PATH` prints the
boundary in its own words -- `Error: only sequence diagrams will be
generated`.

Out of scope, stated here rather than discovered:

| Out of scope | What this shard does |
|---|---|
| The preprocessor: `!include`, `!define`, `!if`, `!procedure` | Names the directive and refuses the diagram |
| Sprites (`sprite $x`, `<$x>`) | Not recognised; refused as an unknown line |
| Creole beyond what a label happens to contain | Labels are kept verbatim, unparsed |
| Themes (`!theme`), `!pragma` | Refused as preprocessor directives |
| Class, component, state, deployment, activity, mindmap, JSON, ... | `@startmindmap` and friends are refused by name |
| Colour, font and every cosmetic `skinparam` | Read and recorded; changes no geometry, because burl draws in its own theme |

## The rules

### The frame

| The rule | This shard | Asserted by |
|---|---|---|
| A diagram is bracketed by `@startuml` and `@enduml` | Both optional: a bare body parses, which is what a markdown fence holds | `parses a bare body with no @startuml frame at all` |
| `@startuml <name>` names the diagram | Read into `#name` | `reads the name a @startuml line carries` |
| An unclosed `@startuml` is not a diagram | `#complete?` is false, and `#renderable?` with it | `is incomplete when @startuml is never closed` |
| `@start<anything else>` is a different diagram type | Refused by name; none of them are in scope | `refuses a diagram type that is not a sequence diagram` |
| Several diagrams may share one file | Refused: one fence is one picture | `refuses a second @startuml in one source` |
| `'` starts a line comment; `/'` ... `'/` is a block comment | Both dropped before anything else looks at the line | `drops a ' line comment and a /' block '/ comment` |
| A trailing `'` on a content line is **not** a comment | Left in the label, as the oracle leaves it | `drops a ' line comment and a /' block '/ comment` |

### Participants

| The rule | This shard | Asserted by |
|---|---|---|
| A name a message mentions becomes a participant | Created on first mention, `#declared?` false | `creates a participant for every name a message mentions` |
| Eight declaration keywords: `participant`, `actor`, `boundary`, `control`, `entity`, `database`, `collections`, `queue` | All eight, into `ParticipantKind` | `reads every participant kind keyword` |
| `X as Y` gives a participant a display name and an id | **The id is always the unquoted half**, on whichever side it is written | `takes the id from the unquoted half of an alias, whichever side it is on` |
| Quoting both halves of `as` leaves no id | Refused. The oracle rejects it, and this is the case that proves the rule above is one rule and not two orderings | `refuses a declaration that quotes both halves of as, as the reference implementation does` |
| A declaration may carry `<<stereotype>>` and a trailing `#colour` | Both read; the colour is recorded and not acted on | `reads an alias, a stereotype and a colour off one declaration` |
| `order N` customises column position | **Every participant without an `order` is drawn first, in first-mention order; the ordered ones follow, ascending.** See below | `puts every unordered participant before every ordered one, whatever the source order` |
| Ordered participants sort among themselves | Ascending by the number | `sorts the ordered participants among themselves, ascending` |
| A low `order` does not reach the left edge | It cannot: it is in the second group | `does not let a low order number jump ahead of an unordered participant` |
| `box "Label" ... end box` groups adjacent columns | Recorded on each participant as `#box`; it does not reorder anything | `records the box a participant was declared inside` |
| A participant's display name is **not** an addressable id | `participant "Long Name" as L` then `"Long Name" -> Bob` makes a *second* column, in the oracle. This shard agrees by construction: lookup is by id | not yet -- asserted only indirectly, by the id rule above |

#### `order` is not a sort key, and this took six probes

The obvious reading of `order 10` is "put this participant tenth", or at
least "sort everything by this number". Neither is what happens. The
measured rule is that `order` moves a participant **out of the natural
sequence entirely**, into a group that always follows every participant
that has no `order` at all.

| Source | Oracle draws | Refutes |
|---|---|---|
| `participant Big order 99` then `Zed -> Amy` | `Zed Amy Big` | "declaration order wins" |
| `Zed -> Amy` then `participant Later order 1` | `Zed Amy Later` | "the number is a global sort key" |
| `Zed -> Amy` then `participant Zero order 0` | `Zed Amy Zero` | "0 means first" |
| `Third order 30`, `First order 10`, then `Zed -> Amy`, `First -> Third` | `Zed Amy First Third` | "declared participants come first" |
| `Last 30`, `Middle 20`, `First 10` | `First Middle Last` | -- confirms the within-group sort |
| `Zed -> Amy` then `participant Zed order 99` | `Amy Zed` | -- an implicit participant can be *given* an order later, and moves |

The fifth row is why an "implicit index" model looked right for a while
and is wrong: under it, `Later order 1` in row two would tie with `Zed`
and draw second. It draws third.

### The hyphen rule

This is the single most confusing thing in the dialect, and it is worth
its own section because the failure mode is not an error message.

| The rule | This shard | Asserted by |
|---|---|---|
| **An unquoted participant name may not contain `-`** | Refused, naming the hyphen and saying to quote it | `refuses an unquoted participant name containing a hyphen` |
| Quoting it makes it legal everywhere | Parses; the id is the name with its hyphen | `accepts the same name once it is quoted` |
| A hyphen is fine in a label, a title, a group label, a note or a divider | All of them; only *names* are constrained | `allows a hyphen anywhere that is not a name` |

Why it happens: **every sequence arrow contains at least one `-`**, so a
bare `Foo-Bar` is indistinguishable from a participant `Foo` joined to a
participant `Bar` by a one-dash link. The lexer cannot tell, and does not
try.

What the oracle *does* is the part nobody predicts, and it has three
different shapes for what looks like one mistake:

| Written | Oracle |
|---|---|
| `Foo-Bar -> Baz : x` | **Stops being a sequence diagram.** Reclassified into a Graphviz family (`CucaDiagram`/`GraphvizSolverB` in the stack trace) and, with no `dot` installed, dies with an `IllegalStateException` and no diagram at all |
| `participant Foo-Bar` | `Syntax Error? (Assumed diagram type: sequence)`, exit 200 |
| `participant "Foo-Bar"` then `Foo-Bar -> Baz` | Syntax error. Declaring it quoted does **not** make the bare form addressable |

The first row is the trap. A single hyphen in a name does not produce a
sequence diagram with one bad line -- it produces *a different kind of
diagram*, whose failure is a Java stack trace about Graphviz. This is
what an earlier attempt at this ticket saw as "the hyphenated-name case
produced nothing"; the output was empty because the sequence renderer
was never reached.

### Arrows

| The rule | This shard | Asserted by |
|---|---|---|
| One dash is a solid line, two are dotted | `LineStyle` | `reads a single dash as solid and a doubled dash as dotted` |
| The dashes are counted **across** a `[...]` decoration | So `-[#red]>` is solid and `-[bold]->` is dotted, which is invisible until counted. Verified both ways against the oracle's own output | `counts the dashes across a bracketed decoration, so -[bold]-> is dotted` |
| `<` on the left and `>` on the right set direction; both set bidirectional | `Direction` | `reads direction off < and > and off the half-head slashes` |
| `\` and `/` are half arrowheads and **also** set direction | `-\` points right, `\-` points left | `reads direction off < and > and off the half-head slashes` |
| `x` and `o` decorate an end without pointing anywhere | `x->` still travels left-to-right, with a cross at the source | `treats x and o as decorations rather than as a direction` |
| An end can be two glyphs deep: `->x`, `->o` | The terminator wins over the arrowhead, because that is the glyph drawn | `treats x and o as decorations rather than as a direction` |
| `>>` is the thin async arrowhead | `Head::Thin` | `reads a doubled head as the thin async arrowhead` |
| `[...]` carries a colour or a line style | Kept verbatim in `#color`, uninterpreted | `counts the dashes across a bracketed decoration, so -[bold]-> is dotted` |
| A lexeme with no dash is not a sequence arrow | `Arrow.parse` is nil for `..>` -- that is class-diagram syntax | `is nil for a lexeme with no dash in it at all` |

### Messages

| The rule | This shard | Asserted by |
|---|---|---|
| Whitespace around the arrow is optional | `A->B: x` parses | `needs no space around the arrow` |
| The label is everything after the **first** colon | Including further colons and further arrows | `takes everything after the first colon as the label, arrows included` |
| The label is optional, and may be empty | Both give `#label` of nil | `accepts a message with no label and one with an empty label` |
| A message may name the same participant twice | One column; `#self_message?` | `reads a self-message as one participant on both ends` |
| `[` and `]` are the diagram's edges, for found and lost messages | Endpoints, never participants | `reads [ and ] as the diagram's edges rather than as participants` |
| `++` and `--` after the target activate and deactivate | Read off the message, label unaffected | `reads the ++ and -- activation shorthands off the end of a message` |
| `**` creates and `!!` destroys, in the same slot | Read into `#creates?` / `#destroys?` | not yet -- read but unasserted; no oracle transcript for the pair |
| A message may cross a `box` boundary | Nothing special: boxes do not constrain messages | not yet |

### Lifelines

| The rule | This shard | Asserted by |
|---|---|---|
| `activate` / `deactivate` / `destroy` name a participant | `Lifeline::Action` | `reads activate, deactivate and destroy, with an optional colour` |
| `activate X #colour` tints the activation bar | Read, recorded, not acted on | `reads activate, deactivate and destroy, with an optional colour` |
| `return` is a dotted reply that also deactivates | Its own element, not a message -- it names no participants and a renderer has to resolve it against the activation stack | `reads return as its own element rather than as a message` |
| `create X` before a message draws the participant at that point | Parsed as a `Lifeline::Action::Create`; the *vertical* placement it implies is a renderer question | not yet |
| Activation nests, and an unbalanced `deactivate` is an error | Nothing checks the balance | not yet |

### Notes

| The rule | This shard | Asserted by |
|---|---|---|
| Six placements: `left`, `right`, `left of X`, `right of X`, `over X`, `over X, Y` | `NotePosition`, with the named participants | `reads every note placement` |
| A note with no `:` runs until `end note` | Lines joined with newlines | `reads a multi-line note terminated by end note` |
| `hnote` is a hexagon and `rnote` is a rectangle | `NoteShape` | `reads hnote and rnote as note shapes` |
| A note may carry a background colour before its `:` | Read, recorded, not acted on | `reads a note's background colour without acting on it` |
| A note may name a participant that does not exist yet | It is created, like any first mention | `reads every note placement` |
| `note over X, Y` spans the columns *between* X and Y as well | The span is a renderer question; this records the two named ends | not yet |

### Grouping

| The rule | This shard | Asserted by |
|---|---|---|
| Seven opening keywords: `alt`, `opt`, `loop`, `par`, `break`, `critical`, `group` | `GroupKind` (plus `par2`) | `reads every group-opening keyword` |
| `else` separates branches, and may repeat | `GroupElse`, with its optional label | `reads every group-opening keyword` |
| **`and` is not a keyword.** `par ... and ... end` is a syntax error | Refused by name, saying to use `else` | `refuses and as a par separator, because the reference implementation does` |
| Every group closes with `end` | `GroupEnd` | `reads every group-opening keyword` |
| `end group`, `end note`, `end box`, `end title` are all accepted | The qualified forms close the same way | `accepts end group as well as a bare end` |
| `group Label [second]` draws a second label on the frame | `#secondary_label` | `reads a group's bracketed second label` |
| A group's label is free text | `loop 1000 times` is one label, not a count | `reads every group-opening keyword` |
| An unclosed group is not an error to the oracle | Nothing checks the balance here either | not yet |
| Groups nest | The elements are a flat stream with open/close markers; nesting is the renderer's to rebuild | not yet |

`and` deserves the emphasis it gets. Mermaid separates `par` branches
with `and`, so it is the first thing a hand reaches for, and PlantUML's
answer is not "unknown keyword on line 4" -- it is a syntax error that
takes the whole diagram down.

### Dividers, delays and gaps

| The rule | This shard | Asserted by |
|---|---|---|
| `== text ==` is a divider across every lifeline | `Divider` | `reads a == divider and its text` |
| `...` is a delay, and `...text...` a labelled one | `Spacer::Kind::Delay` | `reads ... as a delay, with or without text` |
| `\|\|\|` is vertical space, and `\|\|42\|\|` is 42 pixels of it | `Spacer::Kind::Gap` | `reads both vertical-gap forms, bare and with a pixel count` |

### Autonumber

| The rule | This shard | Asserted by |
|---|---|---|
| `autonumber` numbers every following message | `Autonumber::Action::Start` | `reads a bare autonumber, a start, and a start with an increment` |
| `autonumber N` starts at N; `autonumber N M` steps by M | Both read | `reads a bare autonumber, a start, and a start with an increment` |
| `autonumber stop` and `autonumber resume` | Both read | `reads autonumber stop and resume` |
| A quoted format string styles the number | Kept verbatim; the `<b>` and `[000]` mini-language is not parsed | `keeps an autonumber format string verbatim rather than interpreting it` |
| `autonumber resume M` changes the increment on resume | Not read | not yet |
| The number a given message actually gets | Not computed. It is a fold over the element stream, and belongs with the renderer | not yet |

### Titles and captions

| The rule | This shard | Asserted by |
|---|---|---|
| `title`, `header`, `footer`, `caption` take the rest of the line | Four fields on the diagram | `reads title, header, footer and caption` |
| Any of them may open a block closed by `end title` etc. | Lines joined with newlines | `reads a multi-line title terminated by end title` |
| `legend` ... `end legend` | Refused by name, block skipped | not yet |

### skinparam

| The rule | This shard | Asserted by |
|---|---|---|
| `skinparam key value` sets one parameter | Recorded in `#skinparams`, in source order | `separates the layout-affecting skinparams from the cosmetic ones` |
| Only some of them change layout | `Skinparam#layout?` against a short explicit list; everything else is read and changes no geometry | `separates the layout-affecting skinparams from the cosmetic ones` |
| `skinparam name { ... }` sets several with a shared prefix | Flattened to `namekey` -- which is what PlantUML's own flat form spells | `flattens a skinparam block into prefixed keys` |
| `hide footbox` removes the repeated participant boxes at the bottom | `#footbox?` | `reads the hide footbox directive` |
| `hide`/`show` of anything else | Refused by name | not yet |
| What each layout skinparam *does* to geometry | Nothing here. The list says which ones a renderer must not ignore; it does not say what they mean | not yet |

### What it refuses, and how

The rule ticket #339 asks for: a note using something unsupported must
**say so, naming the construct**, rather than rendering silently wrong.

| The rule | This shard | Asserted by |
|---|---|---|
| A preprocessor directive is named, not run | `!include`, `!define`, `!theme`, ... | `names the preprocessor directive it will not run` |
| A construct that is in the grammar and not implemented is distinguished from one that is out of scope | `Unsupported::Reason` has both | `names a ref frame as not implemented rather than dropping it` |
| An unsupported line keeps its number and its text | So a reader can be pointed at the line, not just told a feature is missing | `keeps an unsupported line's number and source so a reader can be pointed at it` |
| A diagram holding anything unsupported must not be drawn | `#renderable?` is false | `is not renderable when anything in it is unsupported` |
| **No line is ever discarded** | An unrecognised line becomes an element like any other. This is the structural rule the whole parser is built around: dropping is not expressible | `turns an unrecognised line into an element rather than discarding it` |

## Where this shard deliberately differs from the oracle

| The question | The oracle | This shard | Why |
|---|---|---|---|
| A line the sequence grammar rejects | Reclassifies the whole diagram into a Graphviz family, then fails on `dot` | Keeps it a sequence diagram with one `Unsupported` element | The reclassification is an artefact of one binary dispatching on content. Reporting "line 4 is not sequence syntax" is the same information without the stack trace |
| Colour, anywhere | Drawn | Read, recorded, ignored | burl draws in its own theme; a `#99FF99` in somebody's note is information about the source, not an instruction |
| Case of a keyword | `Participant` and `participant` both work | Both, via case-insensitive matching | Matching, not a difference -- recorded because it is easy to lose |

## What is not here at all

Named rather than left to be discovered, and none of these is a bug:

- **Layout.** No column x-positions, no message y-positions, no text
  metrics. This shard turns text into a stream of elements; where they
  go is the renderer's question and #339 explicitly is not that ticket.
- **The autonumber fold**, the activation stack, and group nesting --
  three folds over the element stream that a renderer needs and a parser
  does not.
- **Round-tripping.** Unlike `todotxt`, this shard does not promise to
  write a diagram back out byte-for-byte. Nothing in burl edits a
  `.puml`; it renders one.
- **Error recovery beyond the line.** An unsupported line is reported
  and the rest of the diagram still parses, which is more than the
  oracle does -- but there is no attempt to guess what was meant.

## Counting the rows

At the first landing: **67 rules asserted by a named example, 13 marked
`not yet`.** `conformance-check.sh` prints both numbers on every run, so
the ratio is a thing you can watch move rather than a thing this
paragraph claims -- and if this paragraph and the check disagree, the
check is right.

The thirteen are worth reading as a list rather than as a shortfall.
Nine of them are *layout* questions wearing grammar clothes -- what
`note over A, B` spans, where a `create` puts a lifeline's head, which
number a message gets, what `maxMessageSize` does to a wrap. Those do
not belong in a parser and were never going to be answered here. The
remaining four are real gaps: `**` and `!!`, `autonumber resume M`,
`legend`, and `hide` of anything but the footbox.
