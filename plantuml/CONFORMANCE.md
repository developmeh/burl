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
and it runs under `just check plantuml` as `plantumlChecks.plantuml-conformance`.
Renaming an example without touching this table fails; deleting one
fails; adding a row for an example that does not exist yet fails.

**And a row that claims something with nothing behind it fails too.**
That is one gate stricter than the todotxt table, deliberately: over
there, a row with prose in the last column was a summary of a published
format, and the reader could go and check. Here the last column is the
only evidence there is. A rule is either asserted by a named example or
its last cell says `not yet` -- there is no third state, and
`conformance-check.sh` enforces it.

A named example is a spec `it`, or (since 2026-10-04, plan 193) a
Gherkin scenario: the feature file's path under `features/`, a colon,
a space and the scenario's exact title, all in one pair of backticks.
The check refuses a scenario that does not exist or that is tagged
neither @parser nor @renderer, and `spec/conformance_citations_spec.cr`
runs every cited scenario and fails if it is pending, so a row cannot
lean on a scenario that asserts nothing.

## The oracle

| | |
|---|---|
| Oracle | PlantUML **1.2026.8**, commit `149874a`, built 2026-09-05 15:58:49 UTC |
| Binary | `native-plantuml-linux-amd64-1.2026.8.zip` -- the official GraalVM native image, no JVM |
| How | run by hand at generation time; every verdict below was read off it, then written down |
| Check | a build dependency of one check, since 2026-09-26 (plan 193, decision D). `plantumlChecks.plantuml-oracle` re-runs the `@oracle` scenarios through `oracle.sh` against two builds the flake pins (plan 318, the version switch, 2026-10-15; Paul, 2026-10-11: "1.2026.8 for pictures", decision K for text art). Pictures (`as svg`) run against the build `picture-oracle.pin` names: **1.2026.10** build `a00edda` since plan 1354 (Paul, 2026-11-17, on REVIEW 1405: "Move to 1.2026.10"), the release jar fetched by hash (`packages.plantuml-oracle-picture`). Until then they ran against **1.2026.8** build `149874a`, and the examples on plan 1354's expected-DIFF list (`spec/oracle_expected_diff.tsv`) still run against it as well. Text art, file mode and `-syntax` run against **1.2026.3** build `208af3a`, the nixpkgs binary (`packages.plantuml-oracle`), and so do the scenarios marked `as classic svg`: 1.2026.3's classic-engine SVG, which is parse evidence and not the target picture. It does not re-run this table, whose verdicts were read off the 1.2026.8 native image. No other check depends on it |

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
  **Not reproduced under 1.2026.3**: there `utxt` draws all four
  (`formal-spec/05-groups-notes-dividers.md`, T29, T40, T68, T74), so
  the limit is 1.2026.8's, or the machine's it was first seen on.
  It was not re-measured under 1.2026.8.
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
| The preprocessor beyond the subset C4-PlantUML uses (`formal-spec/09-errors-and-refusal.md` S12): `!define`, `!theme`, `!assert`, a local `!include`, any standard library but C4, the builtins C4 does not call | Names the form and refuses the diagram. Inside the subset (variables, `!if`, functions and procedures, `!while`, `!foreach`, `!include <C4/...>` and 17 builtins) the source is expanded first, as 1.2026.8's `--preproc` expands it, only when it uses the preprocessor at all |
| Sprites (`sprite $x`, `<$x>`) | Not recognised; refused as an unknown line |
| Creole | In a message label, a participant's name, a box title and a note, the subset C4 writes is drawn as 1.2026.8 draws it: `**bold**`, `//italic//`, `<b>`, `<i>`, `<size:N>`, `\n` lines of mixed sizes, a lone `[` or `]`, and in a name, a box title and a note `=` headings; a `participant c1 [` ... `]` display; a box title bold throughout, its blanks kept in its width (`formal-spec/11-creole.md`, S1-S12). Beyond that subset, in a message label and a note: an OpenIconic icon `<&name>` (S13), an underline `<u>`, and a `~` drawn as written (before a letter, a digit, a blank, another `~` or a bar, or last); and in a note a whole line `--title--`, a rule with a title (S14). Everything else, and creole in any other element, is refused by name |
| Themes (`!theme`) | Refused as a preprocessor directive |
| `!pragma` | Not the preprocessor: the reference implementation hands it to the diagram, and burl records it as a `Pragma` element. `!pragma teoz` is a no-op, because burl has one engine and draws teoz; a pragma the oracle rejects is refused |
| Class, component, state, deployment, activity, mindmap, JSON, ... | `@startmindmap` and friends are refused by name. Three families have their own subsets, each with its own spec: description diagrams (C4, `formal-spec/12`), state diagrams (`formal-spec/13`) and class diagrams (`formal-spec/14`, plan 2216). A source the sequence grammar rejects is handed to one of them as `formal-spec/14` G1 says, within the permanent refusals below |
| Colour, font and every cosmetic `skinparam` | Read and recorded; changes no geometry, because burl draws in its own theme |

## The rules

### The frame

| The rule | This shard | Asserted by |
|---|---|---|
| A diagram is bracketed by `@startuml` and `@enduml` | Both optional: a bare body parses, which is what a markdown fence holds. `\` may stand for `@` in either. A diagram with no participants is refused, as the oracle never draws one (`formal-spec/01-lexical-and-frame.md`, D3, D4) | `parses a bare body with no @startuml frame at all` |
| `@startuml <name>` names the diagram | Read into `#name` | `reads the name a @startuml line carries` |
| An unclosed `@startuml` is not a diagram | `#complete?` is false, and `#renderable?` with it | `is incomplete when @startuml is never closed` |
| `@start<anything else>` is a different diagram type | Refused by name; none of them are in scope | `refuses a diagram type that is not a sequence diagram` |
| Text before `@startuml` or after `@enduml` is ignored (added 2026-10-12) | Ignored, as the oracle ignores it (Paul, 2026-10-12, quirk 6: "reproduce"; until then refused, formal-spec/09 D5) | `D1/T10: ignores a line before @startuml, as the oracle does`, `D1/T11: ignores a line after @enduml, as the oracle does` |
| A second `@startuml` before `@enduml` restarts the block (added 2026-10-12) | The lines before it are discarded, decided on the raw lines as the oracle decides it (Paul, 2026-10-12, quirk 7: "reproduce"; formal-spec/01 S3, T9) | `D19/T9: a @startuml inside an open diagram restarts it, discarding the lines before` |
| Several diagrams may share one file | Refused: one fence is one picture | `refuses a second @startuml in one source` |
| `'` starts a line comment; `/'` ... `'/` is a block comment | Both dropped before anything else looks at the line. A block comment ends only at a line whose text *ends* in `'/`; an inline `/' ... '/` is removed only at the start or the end of a line, and is text in the middle (`formal-spec/01-lexical-and-frame.md`, G9-G11) | `drops a ' line comment and a /' block '/ comment` |
| A trailing `'` on a content line is **not** a comment | Left in the label, as the oracle leaves it | `drops a ' line comment and a /' block '/ comment` |
| `!exit` stops a diagram's reading at its line (added 2026-12-06) | Read by 01 S27 (plan 318 SEQEXIT; `BlockUmlBuilder`, `StartUtils.isExit`): a line that is `!exit` once Java's whitespace is trimmed pauses the frame loop (`Parser#exit_pause`) until the end directive; `@unpause` resumes and an `@append` line is read. A source whose only preprocessor lines are `!exit`s is read unexpanded. An `!exit` beside other preprocessor lines or inside a block comment is refused by name, as are `!EXIT` and `!exit now` | render_seqexit_spec.cr, S27 (8 oracle fixtures, c0086 and c0891 among them, and 5 refusals): `draws #{name} as the oracle does`, `reads nothing after it, not even a line that is no syntax`, `trims Java's whitespace around it, but not a no-break space`, `resumes at @unpause, which is not read, and reads an @append line's rest`, `leaves the next diagram unpaused` |

### Participants

| The rule | This shard | Asserted by |
|---|---|---|
| A name a message mentions becomes a participant | Created on first mention, `#declared?` false | `creates a participant for every name a message mentions` |
| Eight declaration keywords: `participant`, `actor`, `boundary`, `control`, `entity`, `database`, `collections`, `queue` | All eight, into `ParticipantKind` | `reads every participant kind keyword` |
| `X as Y` gives a participant a display name and an id | **The id is always the unquoted half**, on whichever side it is written | `takes the id from the unquoted half of an alias, whichever side it is on` |
| Quoting both halves of `as` leaves no id | Refused. The oracle rejects it, and this is the case that proves the rule above is one rule and not two orderings | `refuses a declaration that quotes both halves of as, as the reference implementation does` |
| A declaration may carry `<<stereotype>>`, `order N`, `[[url]]` and `#colour`, **in that order** | All read; a line with them out of order, or with any other trailing text, is refused. The colour must be one the oracle knows (a name, 3/6/8-digit hex, or a two-colour gradient) and is then recorded and not acted on | `reads an alias, a stereotype and a colour off one declaration` |
| `order N` customises column position | **A stable sort by `order`, a participant with no `order` counting as 0**, over the participants in the order they were last inserted. See below | `puts every unordered participant before every ordered one, whatever the source order` |
| Ordered participants sort among themselves | Ascending by the number; equal numbers keep insertion order | `sorts the ordered participants among themselves, ascending` |
| A positive `order` does not reach the left edge; `order 0` is no order; a negative `order` does | Positive orders sort after every unordered participant, `order 0` keeps its place, `order -1` draws first (`formal-spec/02-participants.md`, T29, T30, D2) | `does not let a low order number jump ahead of an unordered participant`, `treats order 0 as no order, so it keeps its place (T30)`, `draws a negative order before every participant without one (T29)` |
| Re-declaring a participant moves it and changes nothing else | Moved to the end of its order group and into the box open now; kind, display, order, stereotype and colour on the line are ignored (`02-participants.md`, D3) | `features/02-participants.feature: Re-declaring a participant inside a box moves it into the box`, `moves a re-declared participant to the end of its order group (T35)`, `ignores the order a re-declaration gives (T36)`, `ignores the kind a re-declaration gives (T37)`, `ignores the display, stereotype and colour a re-declaration gives (T38)` |
| `box "Label" ... end box` groups adjacent columns | Recorded on each participant: `#enclosure` is the innermost `Box`, `#box` its label (`""` for an unlabelled box), and boxes nest through `Box#parent`. It does not reorder anything | `records the box a participant was declared inside` |
| A box's `<<stereotype>>` and inline `#colour` colour it as 1.2026.8 does | The stereotype is never drawn; `sequencebox<<st>>` Background/Border/FontColor fill, stroke and title it, the key written last winning a property whichever stereotype the box line names first, a key naming two with `&` before one naming one (1.2026.10, plan 1354 M8), over `sequenceBox…`; the inline colour fills it over both; the keys that draw nothing on a box are ignored (`07-skinparam-and-style.md`, *A box's stereotype*; `08-layout.md` §8.12, T177; plan 318 RND-3a) | `has the 50 box fixtures it was measured on`, and beside it one example per fixture (boxst-*.puml; geometry, text styles and paint compared); `ignores the box keys 1.2026.8 draws nothing for, and only those` |
| A participant's display name is **not** an addressable id | `participant "Long Name" as L` then `"Long Name" -> Bob` makes a *second* column, in the oracle. This shard agrees by construction: lookup is by id | `features/02-participants.feature: A display name is not an id, and naming it makes a new participant` |
| A `----` or `====` line in a multi-line `participant` name is a separator row (added 2026-12-06) | Drawn by 11 S26 (plan 318 SEQCREOLE): a row 10 tall and at least 10 wide, its line (two for `====`, 2 apart) across the whole box in the head's border colour, 1 wide (`Heads::Line.separator`, `Heads::HeadRule`). A titled or dotted rule, other lengths, another kind's name and a name of that line alone stay refused | render_seqcreole_spec.cr, S26 (7 oracle fixtures, c0157 among them, and 5 refusals): `draws #{name} as the oracle does`, `draws a separator row 10 tall with its line at the middle, across the whole box` |
| A multi-line participant's lifeline is titled with its first line (added 2026-12-06) | Written by 11 S30 (plan 318 PARTTITLE; the jar's `Display.toTooltipText` is `get(0)`): `"a\nb"` is titled `a`, an empty first line an empty title, underline and stereotypes as before (`Page.title`). Until then the shard joined every line | render_seqcreole_spec.cr, S30 (8 oracle fixtures, and the S26 fixtures' titles): `titles #{name} as the oracle does`, `titles a\\nb by its first line, a` |

#### `order` is a stable sort, and it took two rounds of probes

The obvious reading of `order 10` is "put this participant tenth". It is
not that. The rule, read off the oracle's `addWithOrder` and re-measured
on 1.2026.3 (`formal-spec/02-participants.md`, *Column order*), is **a
stable sort by `order` of the participants in the order they were last
inserted, where no `order` counts as 0**. Inserted means first mention,
first declaration, or any re-declaration -- and a re-declaration ignores
the `order` it gives.

| Source | Oracle draws | What it shows |
|---|---|---|
| `participant Big order 99` then `Zed -> Amy` | `Zed Amy Big` | 99 sorts after two 0s |
| `Zed -> Amy` then `participant Later order 1` | `Zed Amy Later` | 1 sorts after two 0s |
| `Zed -> Amy` then `participant Zero order 0` | `Zed Amy Zero` | three 0s, in insertion order |
| `Third order 30`, `First order 10`, then `Zed -> Amy`, `First -> Third` | `Zed Amy First Third` | the 0s first, then 10, 30 |
| `Last 30`, `Middle 20`, `First 10` | `First Middle Last` | ascending |
| `Zed -> Amy` then `participant Zed order 99` | `Amy Zed` | the re-declaration moves Zed last among the 0s; the 99 is ignored |
| `Zed -> Amy` then `participant Neg order -1` | `Neg Zed Amy` | a negative order goes first |
| `participant Zero order 0` then `Zed -> Amy` | `Zero Zed Amy` | `order 0` is no order |

The first six rows were this document's original probes, and the rule it
drew from them -- "every unordered participant first, then the ordered
ones ascending" -- is the stable sort restricted to orders of 1 and
above. The last two rows, and `Zed -> Amy` then `participant Zed order
-5` drawing `Amy Zed`, are what it got wrong.

### The hyphen rule

This is the single most confusing thing in the dialect, and it is worth
its own section because the failure mode is not an error message.

| The rule | This shard | Asserted by |
|---|---|---|
| **An unquoted participant name may not contain `-`** | Refused wherever a participant is named -- a declaration, or either side of an arrow -- naming the hyphenated name and saying to quote it | `refuses an unquoted participant name containing a hyphen` |
| Quoting it makes it legal everywhere | Parses; the id is the name with its hyphen | `accepts the same name once it is quoted` |
| A hyphen is fine in a label, a title, a group label, a note or a divider | All of them; only *names* are constrained | `allows a hyphen anywhere that is not a name` |
| **Except where the line is itself an arrow.** The oracle tries a message before a group, a note, a delay and most other commands, so a keyword followed by an arrow -- ` x-`, ` o-`, ` -` or `->` straight after it -- is a message from the keyword (added 2026-10-11, formal-spec/03, G8a) | `alt x-y` is a message from `alt` to `y`, and its `end` is refused, as the oracle refuses it; `...d-e...` is a headless arrow and refused; `alt a-b` stays a group (T167) | `G8a: a line the message grammar matches is a message, whatever keyword starts it (T167)`, `G8a: alt x-y opens no group, so its end is refused, as the oracle refuses it (T167)`, `G8a: a delay that is a headless arrow is no sequence diagram (T167, D8)`, `G8a: a line the arrow does not match keeps its command (T167)` |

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

Refusing it is permanent, by Paul's ruling of 2026-10-12 (quirk 1, *Refused
permanently*).

### Arrows

| The rule | This shard | Asserted by |
|---|---|---|
| One dash is a solid line, two are dotted | `LineStyle` | `reads a single dash as solid and a doubled dash as dotted` |
| The dashes are counted **across** a `[...]` decoration | So `-[#red]>` is solid and `-[bold]->` is dotted, which is invisible until counted. Verified both ways against the oracle's own output | `counts the dashes across a bracketed decoration, so -[bold]-> is dotted` |
| `<` on the left and `>` on the right set direction; both set bidirectional | `Direction` | `reads direction off < and > and off the half-head slashes` |
| `\` and `/` are half arrowheads and **also** set direction | `-\` points right, `\-` points left | `reads direction off < and > and off the half-head slashes` |
| `x` and `o` decorate an end without pointing anywhere | `x->` still travels left-to-right, with a cross at the source | `treats x and o as decorations rather than as a direction` |
| An end can be two glyphs deep: `->x`, `->o` | `x` replaces the head (`Head::Cross`); `o` adds a circle and **keeps** the head (`->o` is `Head::Open` with `#right_circle?`) -- "the terminator wins" holds for `x` only (formal-spec/03, D1, T23) | `treats x and o as decorations rather than as a direction` |
| `>>` is the thin async arrowhead | `Head::Thin` | `reads a doubled head as the thin async arrowhead` |
| Every head, half head, async head, cross and circle is drawn as 1.2026.8 draws it (added 2026-10-15) | Drawn in SVG, PDF and PNG by 08 A5a, ported from `ComponentRoseArrow`, `ComponentRoseSelfArrow` and `CommunicationExoTile` at 149874a (Paul, 2026-10-12, quirks 12 and 13: "draw them as PlantUML 1.2026.8 does"). A circle is filled black and sits 0.75 above the arrow; any head at the arrow's left end, a cross included, moves the label 10 right. Until then refused ("an arrow head other than ->", "an arrow decoration", "a both-ways arrow"). A decorated self-message at an activation bar is drawn too, with the area recovered from the plain loop at the bar (08 A5a, T156; refused until 2026-10-16) | `fills a circle black and draws it 0.75 above the arrow, with a 1.5 stroke (T151 c02)`, `moves the label 10 right when the arrow's left end has any head, a cross included (T151 c04)`, `ports the self-loop's own arithmetic: a cross on the leg its x names (T151 s13)`, `moves an edge message's label in with a circle at its edge end (T151 e02)`, `draws a decorated self-message at an activation bar (b03; T156, render_selfbar_spec)` |
| A message's bracket, `-[#c,dashed]->`, is drawn as 1.2026.8 draws it, and a return reuses the arrow it answers (added 2026-10-15) | Drawn by 08 A5b (T153, T154; `CommandArrow.java:482-499`, `AbstractMessage.java:69-70`, `CommandReturn.java:109-135` at 149874a). The last colour token wins and paints every stroke and the head's fill; the circle keeps its black fill and the label its colour; it beats `ArrowColor` and `<style>`; monochrome maps it; `#transparent` is no stroke; `dotted` and `dashed` are the line style and `bold` changes nothing. A return takes its answered message's ends and colour, `return #c` its own colour. Until then every bracket was refused as "an arrow colour", the style-only ones included (a misnaming). `[hidden]` is drawn as nothing, by the row below | `paints every stroke and the head's fill, but keeps the circle's fill black and the label's colour (a010)`, `takes the last of two colours (a076)`, `beats skinparam ArrowColor, which still paints the uncoloured message (a129)`, `maps the colour through monochrome (a130: #F00 -> #4C4C4C)`, `draws [bold] exactly as no bracket: bold is a no-op on 1.2026.8 (s16, s17)`, `gives a return its message's ends: a cross at the caller (r08)`, `no longer refuses [hidden] as a colour: it is drawn as nothing (s18, s19; render_hidden_spec)` |
| A hidden message, `-[hidden]->`, keeps its place and draws nothing (added 2026-10-16) | Drawn by 08 A5c (T155; `CommandArrow.java:495-496`, `ComponentRoseArrow.java:86-87`, `ComponentRoseSelfArrow.java:71-73` at 149874a): laid out as any message, its label sizing the columns, a bar it opens drawn, an autonumber taken; nothing of it drawn, label included. A return answering it is drawn and visible (`withBody(DOTTED)`). Until then refused as "a hidden arrow", and before 2026-10-15 as "an arrow colour" | `draws nothing of the hidden message, its label included, and keeps its row (h01)`, `sizes the columns by its label though it is not drawn (h01 against h02)`, `takes an autonumber: the next message is 2 (h11)`, `draws a bar it opens (h06)`, `draws a return answering it, dotted and visible (h13)` |
| `[...]` carries a colour or a line style | Kept verbatim in `#color`; `dashed`/`dotted` also make `#style` dotted and `hidden` sets `#hidden?`, and a keyword that is not a colour (`plain`, `thickness=N`) is refused, as the oracle does (formal-spec/03, D9, D10) | `counts the dashes across a bracketed decoration, so -[bold]-> is dotted` |
| A lexeme with no dash is not a sequence arrow | `Arrow.parse` is nil for `..>` -- that is class-diagram syntax | `is nil for a lexeme with no dash in it at all` |

### Messages

| The rule | This shard | Asserted by |
|---|---|---|
| Whitespace around the arrow is optional | `A->B: x` parses | `needs no space around the arrow` |
| The label is everything after the **first** colon | Including further colons and further arrows | `takes everything after the first colon as the label, arrows included` |
| The label is optional, and may be empty | Both give `#label` of nil | `accepts a message with no label and one with an empty label` |
| A message may name the same participant twice | One column; `#self_message?` | `reads a self-message as one participant on both ends` |
| `[` and `]` are the diagram's edges, for found and lost messages | Endpoints, never participants | `reads [ and ] as the diagram's edges rather than as participants` |
| `++` and `--` are written after the target; `++` activates the **receiver** and `--` deactivates the **sender**, not the target (04, T26; 03, S4, T68, T151) | Read off the message into `#activates?` / `#deactivates?`, label unaffected; the flags carry no side, because the side is fixed by the token | `reads the ++ and -- activation shorthands off the end of a message` |
| `**` creates and `!!` destroys, in the same slot | Read into `#creates?` / `#destroys?` | `D16: the activation is one token of six spellings, and its order is kept (T73, T74, T75, T142-T144)` |
| A message may cross a `box` boundary | Nothing special: boxes do not constrain messages | not yet |
| A multicast, `A -> B & C`, draws one more arrow for each extra receiver, as 1.2026.8 draws it (added 2026-11-06) | Drawn in SVG, PDF and PNG by 08 A5e (T184; `CommunicationTile.drawMulticast` at 149874a): the message's arrow again with no label, from lifeline to lifeline, the k-th 2k below the message's. It moves no column and grows no row, but the body ends 10 below the lowest extra arrow when that is lower than the last tile (`PlayingSpace.getPreferredHeight`). A self-message draws no arrow to its receivers. Under `hide unlinked`, a receiver no other event names is refused by name, because 1.2026.8 crashes there. Until then every multicast was refused as "a multicast message" | `draws one label-less arrow per extra receiver, the k-th 2k below the message's, before it (T184 m02)`, `starts the extra arrow on an activated sender's lifeline, not its bar's edge (T184 m05)`, `draws a self-message's receivers no arrow: B's lifeline is the only line at x 71.473 (T184 m14)`, `lengthens the body to the lowest extra head plus 10 when the multicast is drawn last (T184 m17's rule, three extra receivers)`, `refuses a multicast to a receiver hide unlinked drops: 1.2026.8 crashes on it (A5e)` |
| A create or a destroy on a found or lost message is drawn as 1.2026.8 draws it (added 2026-11-07) | Drawn in SVG, PDF and PNG (08 T192; `CommunicationExoTile` and `LiveBoxes.isNextEventADestroy` at 149874a). The create moves no head: the participant is drawn as if no create were written, and a `create X` line before the message is spent on it. On a message at the left edge (`[` or a `?` on the left), 1.2026.8 draws a `note left` or a `note right` right of the participant, and that note starts at the right edge of the head, as on a creating message. On a message at the right edge the note is drawn on the left and does not move. The destroy ends the lifeline 8 below the arrow and draws no cross. Until then refused as "a found or lost message that creates or destroys" | `reads T192's transcripts out of 08`, `moves no head for a create on a found message, and starts a right note at the head's right edge (t192a, t192k)`, `draws no cross for a destroy on a found or lost message, and still cuts the lifeline (t192e)`, `still draws the cross for the same destroy on a message between two participants (control)` |
| A `\\` in a message's label is one `\` (added 2026-12-06) | Drawn by 11 S28 (plan 318 SEQCREOLE) in a message's, a return's and a self-message's label, and a `\\` keeps a `\n` after it from breaking the line (`Creole.label_lines`, `Creole.pieces(backslashes: true)`). A `\\` before `t`, `l`, `r` or `~`, an unpaired `\`, one under a wrap width, and one beside a monospace run or a `<U+…>` stay refused by name; a line holding a link is read by the link's rules, as before | render_seqcreole_spec.cr, S28 (15 fixtures, c0035 among them, and 5 refusals): `draws #{name} as the oracle does`, `draws a\\\\nb as a\\nb on one line` |

### Lifelines

| The rule | This shard | Asserted by |
|---|---|---|
| `activate` / `deactivate` / `destroy` name a participant | `Lifeline::Action` | `reads activate, deactivate and destroy, with an optional colour` |
| `activate X #colour` tints the activation bar | Read, recorded, not acted on. The colour must be one the oracle knows, or the line is refused naming it, as the oracle refuses it (04 T61) | `reads activate, deactivate and destroy, with an optional colour`, `features/04-lifelines-and-activation.feature: activate with a colour the oracle does not know is refused` |
| `return` is a dotted reply that also deactivates | Its own element, not a message -- it names no participants and a renderer has to resolve it against the activation stack | `reads return as its own element rather than as a message` |
| `return --` and `return ++` name a participant `return` (added 2026-10-11) | `NAME --` is tried before `return`, as `CommandActivate2` is before `CommandReturn` (formal-spec/03, T168) | `T168: return -- deactivates a participant named return, as CommandActivate2 comes first` |
| `create X` before a message makes that message the creating one | Parsed as a `Lifeline::Action::Create`; the activation fold (`PlantUML::ActivationFold`) names the message that creates the participant (04, T18) | `features/04-lifelines-and-activation.feature: create before a message makes that message the creating one` |
| The created participant's head is drawn in that message's row | Nothing yet: this is the layout's (08, §8.11), slice 5's to draw | not yet |
| Activation nests | The activation fold's depth (04, *The depth fold*; T2, T42, T43) | `features/04-lifelines-and-activation.feature: a second activate of an active participant nests`, `features/04-lifelines-and-activation.feature: three nested self-activations reach depth three`, `features/04-lifelines-and-activation.feature: two activates before any message nest` |
| An unbalanced `deactivate` is an error only before the first message or group `end`; after one it is accepted, and draws no bar (04, T8, T4, T60) | Refused as `Unsupported`, with the oracle's message, by the parser's pass over the activation fold's refusals, as are the rest of 04's *What is refused*. After a `==` divider burl accepts it where 1.2026.3 refuses: see *Where this shard deliberately differs* | `refuses deactivate and destroy before any message of a participant never activated (T8)`, `accepts deactivate of an inactive participant after a message (T4)`, `accepts deactivate of a participant never activated straight after a group end (T60)`, `features/04-lifelines-and-activation.feature: deactivate of an inactive participant after a message is accepted` |

### Notes

| The rule | This shard | Asserted by |
|---|---|---|
| Six placements: `left`, `right`, `left of X`, `right of X`, `over X`, `over X, Y` | `NotePosition`, with the named participants | `reads every note placement` |
| A note with no `:` runs until `end note` | Lines joined with newlines | `reads a multi-line note terminated by end note` |
| `hnote` is a hexagon and `rnote` is a rectangle | `NoteShape` | `reads hnote and rnote as note shapes` |
| An `hnote` or `rnote` beside a self-message is a folded note, as 1.2026.8 draws it (added 2026-11-07) | Drawn in SVG, PDF and PNG as `note` (`NoteTile#shape`; 08 A13, T198): `CommunicationTileSelfNoteLeft`/`Right` ask for `ComponentType.NOTE` whatever is written (`:102` at 149874a), and on the jar each such hnote and rnote is the `note`'s SVG byte for byte. It keeps its own kind's paints, as the tile passes the note's style along (`getUsedStyles()`): `hnoteBackgroundColor`, `hnoteBorderColor`, `hnoteFontColor`, `hnoteBorderStyle`, `hnoteBorderThickness` and their `rnote` twins reach the folded outline and text (`Draw.note`'s `kind`). Under `RoundCorner` it is refused as a note is ("skinparam RoundCorner with a note"), and under its own kind's `hnoteRoundCorner` or `rnoteRoundCorner` other than 0 too, naming the key. A note beside a self-message after a note above or below it stays refused by name, because 1.2026.8 crashes there (`ClassCastException`: `CommunicationTileNoteTop` or `Bottom` cannot be cast to `CommunicationTileSelf`). Until then refused as "an hnote or rnote against a self-message" | `reads T198's transcripts out of 08`, `still refuses RoundCorner with a folded note beside a self-message, at the note`, `draws hnoteRoundCorner 0 on an hnote beside a self-message as the plain note (c1)` |
| A note may carry a background colour before its `:` | Read, and drawn: it fills the note over `noteBackgroundColor` on every shape (`NoteTile.colour`, plan 318 lane-puml-stereo, 2026-10-11); a gradient or an alpha is refused by name. The colour must be one the oracle knows, or the line is refused naming it, as the oracle refuses it (05 T109) | `reads a note's background colour without acting on it`, `features/05-groups-notes-dividers.feature: a note with a colour the oracle does not know is refused` |
| A note may name a participant that does not exist yet | It is created, like any first mention | `reads every note placement` |
| `note over X, Y` spans the columns *between* X and Y as well | The note fold resolves the span from the two named ends, in either order (05, *The group fold*; T41) | `features/05-groups-notes-dividers.feature: note over two participants spans the columns between them`, `features/05-groups-notes-dividers.feature: note over two participants written in reverse spans the same columns` |
| Three more placements: `top`, `bottom` (arrow notes, drawn as left notes by 1.2026.3) and `across` (every column); `accross` is rejected by name | `NotePosition::Top`, `::Bottom`, `::Across`, with no participant; `accross` refused, quoting the oracle | `reads note across, one-line and as a block, and refuses accross by the oracle's message (D15, T50, T51)`, `reads note top and note bottom as arrow notes (D22, T60)` |
| A `:` makes a note one-line, even with no text after it | `note over A :` is a note with text `""`; only a line with no `:` opens a block | `reads a colon with no text as a one-line empty note and keeps the rest (D20, T58)` |
| A block note loses only the indentation its lines share | The rest is kept, so `  four` over `two` stays indented | `removes only the indentation a block note's lines share (D31, T99)` |

### References

Read since Paul's ruling of 2026-10-04, "Read and draw it"; refused by
name as not implemented until then (area 05, D11).

| The rule | This shard | Asserted by |
|---|---|---|
| `ref over X[, Y...] : text`, and the block form closed by `end`, `end ref` or `endref`, are read (area 05, T29, T30, T34, T39) | `Ref`, with its participants, its text (a block's body lines with only their shared indentation removed) and the colour glued to `ref` | `features/05-groups-notes-dividers.feature: a one-line ref is read over the participants it names`, `features/05-groups-notes-dividers.feature: a block ref loses only the indentation its lines share`, `closes a multi-line ref on endref and on end ref (D12, T39, T30)` |
| A ref names each participant once, in the order first written, and creates any it names that do not exist (area 05, T33, T35) | `Ref#participants` deduplicated; each one created like a first mention | `features/05-groups-notes-dividers.feature: a ref names each participant once, in the order first written`, `features/05-groups-notes-dividers.feature: burl creates a participant a ref names` |
| `ref` without `over`, and a block with no closer, are syntax errors (area 05, T37, T38) | Refused as out of scope, on the opening line, and the lines after an unclosed block are read as usual | `refuses ref without over as out of scope, because the oracle rejects it (D13, T37)`, `refuses an unclosed multi-line ref on its opening line and keeps the rest (D12, T38)` |
| An arrow note written after a ref is drawn against it (area 05, S14, T97) | The group fold anchors it to the `Ref` | `features/05-groups-notes-dividers.feature: an arrow note after a ref attaches to the ref` |
| An empty ref is drawn as 1.2026.8 draws it (added 2026-11-07) | Drawn in SVG, PDF and PNG (08 T197). It is empty when its text is empty once trimmed the Java way: `ref over A :`, `: <U+00A0>`, or a block holding nothing or one blank or whitespace line. Its frame, tab and `ref` are drawn with no text line; the frame is the header + 8 tall, with no text padding, and as wide as its tab. A label of U+2003 or U+3000 is a glyph and is drawn as a line; one the measure has no glyph for, such as U+1680, stays refused under the glyph rule | `reads T197's transcripts out of 08`, `still refuses U+1680 under the glyph rule, in a divider and in a ref` |

### Grouping

| The rule | This shard | Asserted by |
|---|---|---|
| Seven opening keywords: `alt`, `opt`, `loop`, `par`, `break`, `critical`, `group` -- and two more, `par2` and `partition` (area 05, T1, T26) | `GroupKind`, which has all nine | `reads every group-opening keyword`, `reads partition as a group keyword (D2, T26)` |
| `else` separates branches, and may repeat | `GroupElse`, with its optional label | `reads every group-opening keyword` |
| **`and` is not a keyword.** `par ... and ... end` is a syntax error | Refused by name, saying to use `else` | `refuses and as a par separator, because the reference implementation does` |
| Every group closes with `end` | `GroupEnd` | `reads every group-opening keyword` |
| `end` followed by any words closes a group: `end group`, `end alt`, `end note`, `end whatever words` (area 05, T12, T94). `end box` is not one of them: it is the box's closer, claimed before grouping | One rule, `end` plus any comment | `accepts end group as well as a bare end`, `reads end followed by any words, end note included, as closing a group (D6, T12, T94)` |
| `group Label [second]` draws a second label on the frame -- on `group` only; any other keyword keeps the bracket in its label (area 05, T6) | `#secondary_label`, split off `group` only | `reads a group's bracketed second label`, `splits a trailing bracket off group only (D5, T6)` |
| A group's label is free text | `loop 1000 times` is one label, not a count | `reads every group-opening keyword` |
| An unclosed group is not an error to the oracle | Not an error here either: the diagram stays renderable, and the group fold records the group as not closed (05, T18, T20) | `features/05-groups-notes-dividers.feature: an unclosed group does not stop a diagram being renderable`, `features/05-groups-notes-dividers.feature: a group left open at the end is not closed` |
| Groups nest | The elements are a flat stream with open/close markers; the group fold rebuilds the nesting, the first `end` closing the innermost open group (05, T13) | `features/05-groups-notes-dividers.feature: a group opened inside another is nested in it`, `features/05-groups-notes-dividers.feature: the first end after a nested start closes the nested group`, `does not nest two sibling groups (fold step 2)` |
| A `[` or `]` in a group's bracketed label is text (added 2026-12-06) | Drawn by 11 S29 (plan 318 SEQCREOLE): `alt label [b]` draws `[label [b]]` (`GroupTile.unbracketed`). A label whose brackets make a `[[…]]` link, which the jar underlines, stay refused by name, and a bracket beside a monospace run stays refused as before; an else's label is unchanged | render_seqcreole_spec.cr, S29 (7 fixtures, c0428 among them, and 3 refusals): `draws #{name} as the oracle does`, `draws alt label [bracket] as [label [bracket]]`, `still refuses a label whose brackets make a link`, `still refuses a bracket beside a monospace run`, `leaves an else's label as it was` |

`and` deserves the emphasis it gets. Mermaid separates `par` branches
with `and`, so it is the first thing a hand reaches for, and PlantUML's
answer is not "unknown keyword on line 4" -- it is a syntax error that
takes the whole diagram down.

### Dividers, delays and gaps

| The rule | This shard | Asserted by |
|---|---|---|
| `== text ==` is a divider across every lifeline | `Divider` | `reads a == divider and its text` |
| An empty divider is drawn as 1.2026.8 draws it (added 2026-11-07) | Drawn in SVG, PDF and PNG (08 T197). `== ==`, `====`, `==<TAB>==` and `== <U+00A0> ==` are empty once trimmed the Java way. They draw the band and its two rules with no box and no text, in a tile 28 tall and 38 wide at any font size or padding. `==` and `===` are syntax errors. A label of U+2003 or U+3000 is a glyph and is drawn in its box; one the measure has no glyph for, such as U+1680, stays refused under the glyph rule | `reads T197's transcripts out of 08`, `keeps an empty divider 28 tall under defaultFontSize 20, and a labelled one grows (control)`, `keeps an empty divider's own width 38 under skinparam padding 5` |
| `...` is a delay, and `...text...` a labelled one | `Spacer::Kind::Delay` | `reads ... as a delay, with or without text` |
| `\|\|\|` is vertical space, and `\|\|42\|\|` is 42 pixels of it | `Spacer::Kind::Gap` | `reads both vertical-gap forms, bare and with a pixel count` |
| `newpage`, `@newpage` and `newpage title` are lines of the sequence grammar, and the numbering continues across them (01 T43-T47; 06 T22) | `Newpage`, with its title (Paul, 2026-10-04: "Read it now"); `ignore newpage` and `autonewpage N` are each a `PageSetting` that draws nothing, and a `newpage` after `ignore newpage` an `IgnoredNewpage`: no page, no separator, no title (01 S19, plan 318 SEQPAGE, 2026-12-06; 1.2026.10 draws c0047, c0048, c0510, c0511 and c0512 on one page) | `features/01-lexical-and-frame.feature: newpage is read as a page break and the diagram stays renderable`, `features/01-lexical-and-frame.feature: newpage keeps the title written after it`, `features/01-lexical-and-frame.feature: ignore newpage is read, and turns the later newpage off`, `features/01-lexical-and-frame.feature: autonewpage is read and does nothing`, `S19: reads ignore newpage and autonewpage as settings, and every newpage after ignore newpage as ignored`, `features/01-lexical-and-frame.feature: @newpage is read as a newpage`, `features/06-autonumber.feature: The numbering carries across newpage` |
| A `newpage` starts a new page in the drawing (08 §8.10, T46) | Nothing yet: drawing the pages is the renderer's, slice 5's AC | not yet |
| A divider whose label is a creole heading draws it (added 2026-12-06) | Drawn by 11 S27 (plan 318 SEQCREOLE): `===x===` draws `x=` bold at 17, `== ==h ==` `h` at 15, `=====` a lone `=` as written (`DividerTile#heading_line`). A strike-through, a lone `=` before a blank, a level-4 heading and creole inside a heading stay refused by name | render_seqcreole_spec.cr, S27 (9 fixtures, c0495 and c0496 among them, and 4 refusals): `draws #{name} as the oracle does`, `draws ===x=== as x= at 17, bold`, `still refuses a strike-through`, `still refuses a lone = before a blank, which the jar reads as an empty heading`, `still refuses a level-4 heading, bold italic`, `still refuses creole inside a heading` |

### Autonumber

| The rule | This shard | Asserted by |
|---|---|---|
| `autonumber` numbers every following message | `Autonumber::Action::Start` | `reads a bare autonumber, a start, and a start with an increment` |
| `autonumber N` starts at N; `autonumber N M` steps by M | Both read | `reads a bare autonumber, a start, and a start with an increment` |
| `autonumber stop` and `autonumber resume` | Both read | `reads autonumber stop and resume` |
| A quoted format string styles the number | Kept verbatim, and refused if it is not a pattern `java.text.DecimalFormat` compiles (06 D9); what the `<b>` and `[000]` mini-language draws is not computed | `keeps an autonumber format string verbatim rather than interpreting it` |
| `autonumber resume M` changes the increment on resume | Read: `Autonumber::Action::Resume` with `increment` = M (06 D1), and applied by the numbering fold (`PlantUML::AutonumberFold`, plan 193 slice 4): the value is kept, the step becomes M | `features/06-autonumber.feature: autonumber resume M keeps the value and changes the step to M`, `features/06-autonumber.feature: autonumber resume M "F" replaces both the step and the format` |
| The number a given message actually gets | `PlantUML::AutonumberFold.fold` (`src/plantuml/folds/autonumber.cr`, plan 193 slice 4): start, stop, resume, inc, the 32-bit wrap, a dotted number in bold whatever its format; a plain one formatted by a `DecimalFormat` subset, the rest refused by name; also asserted by the `@renderer` scenarios of `06-autonumber.feature` | `numbers each message and return by folding the autonumber commands over the element stream` |
| A plain format draws its number in the label's regular weight, and a `<b>…</b>` one bold (added 2026-11-06) | Drawn by 08 T180 (Paul, REVIEW 707: *"(a) Plain formats in scope, Q21 stays creole"*): a format with no creole tags draws the number as one regular text in the label's font and size, the lines 4 past its whole width, blanks included; exactly `<b>…</b>` draws it bold. Every other creole format is quirk 21, refused. Until then a plain format was refused as "an autonumber format other than bold digits" | `draws a plain number regular and a <b> one bold, the label 4 past it`, `reads every transcript T180 shows` |

### Titles and captions

| The rule | This shard | Asserted by |
|---|---|---|
| `title`, `header`, `footer`, `caption` take the rest of the line | Four fields on the diagram, the text after a `:` or spaces, with surrounding quotes dropped. An unquoted text needs a letter, digit, `_` or `.`, or the line is refused, as the oracle rejects it. `left`/`right`/`center` before `header` and `footer` is kept (`Diagram#heading_aligns`, the last header or footer winning whole) (`formal-spec/01-lexical-and-frame.md`, G19-G23, S24) | `reads title, header, footer and caption`, `keeps a header's and a footer's left, center or right, the last one winning whole` |
| Any of them may open a block closed by `end title` etc. | Lines joined with newlines, comment lines removed. At most one space between `end` and the keyword; a block that never closes, or holds nothing, is refused on its opening line, and the lines after an unclosed one are read (`formal-spec/01-lexical-and-frame.md`, G20, G22) | `reads a multi-line title terminated by end title` |
| The four are drawn as 1.2026.8 draws them, plain text only (`formal-spec/08-layout.md` §8.16, T159-T165) | `Chrome` (`src/plantuml/render/chrome.cr`): the title above, the caption below, the header and footer around both, outside the banner and the legend; the header, footer and caption on every page, the title on the first, and on each later page the text of the `newpage` that opens it, if any (T162, T181; Paul lifted quirk 59 on 2026-10-16). A block line indented unequally or ending in spaces is flagged by the parser (`Diagram#heading_padded`), since lines are read trimmed, and refused. Creole, an empty line, the chrome's font skinparams other than the colours, and a mainframe stay refused by name, in a newpage's title as in a title; text art refuses all four, and drops a newpage's title as 1.2026.3 does | `draws a title, a caption, a header and a footer together, as the oracle does`, `tells a titled diagram from the same diagram untitled`, `draws a newpage's text as its page's title, as the oracle does`, `tells a page with a newpage title from the same page untitled`, `draws a block whose lines share their indentation`, `flags a heading block whose lines are indented unequally or end in spaces` |
| `defaultFontColor` and `titleFontColor`, `captionFontColor`, `headerFontColor`, `footerFontColor` colour the chrome wherever they are written, the last of the two written winning (`formal-spec/07-skinparam-and-style.md` T141) | Each chrome line is drawn in the `Skin` role `{<element>, FONT}` (`src/plantuml/render/skin.cr`), defaulting to `#000000` for the title and caption and `#888888` for the header and footer, through `monochrome`. A line whose colour reads as no paint (`transparent`, `none`, `background`) keeps its room and is not written, and so is any other text with no paint (`Draw.text`). An OpenIconic icon in such a run is still drawn, with fill none, as 1.2026.8 draws it. The four keys are `global` in `skin_position.tsv`. The chrome's other font keys stay refused by name | `colours each chrome line with defaultFontColor, written before it or after it`, `colours each chrome line with the last written of defaultFontColor and its own FontColor key`, `tells a coloured chrome line from the same line uncoloured`, `writes nothing for a chrome line whose FontColor key is transparent, none or background`, `writes no text whose colour is transparent, none or background, and keeps its room`, `writes only the coloured title beside defaultFontColor transparent, in both orders`, `still draws an OpenIconic icon whose colour is no paint, with fill none`, `still refuses the chrome's other font keys by name` |
| `legend` ... `end legend`, and the one-line `legend text` | Both read (Paul, 2026-10-04: "Record the words"). `Diagram#legend` is the text, and `#legend_vertical` and `#legend_horizontal` are the position words the block opener wrote, nil for each word not written, which the reference implementation draws as bottom center. The one-line form takes no position: its words are its text. The last legend wins whole, position included. An empty block is refused, out of scope, as the oracle refuses it. Drawing it is the renderer's | `reads a legend's text and its opener's position words, nil when not written (T71-T74, T82)`, `keeps the last legend whole, its position with it (T81)`, `refuses an empty legend block as out of scope, as the oracle does (09 T90, M27)`, `features/01-lexical-and-frame.feature: A one-line legend's position words are its text` |

### skinparam

| The rule | This shard | Asserted by |
|---|---|---|
| `skinparam key value` sets one parameter; `skinparamlocked` is the same command | Recorded in `#skinparams` under the key as written, in source order. `Skinparam#normalized_key` is the key the reference implementation compares (`SkinParam.cleanForKeySlow`: case, `_` and `.`, `sequenceParticipant`, `<x>Arrow`, `Align`), so `ArrowThickness` and `sequenceArrowThickness` are one setting | `separates the layout-affecting skinparams from the cosmetic ones` |
| Only some of them change layout | `Skinparam#layout?` normalises the key, then checks it against the geometric rows of `formal-spec/07-skinparam-and-style.md`'s parameter table, each measured on the oracle; `style` counts only for `strictuml`. Everything else -- colours, strokes, and the keys the oracle ignores, `ParticipantPadding` among them -- is read and changes no geometry. A one-line bare `ParticipantPadding` or `padding` also raises a warning (`Diagram#warnings`), which the renderer draws as 1.2026.8's banner (07 T138) | `separates the layout-affecting skinparams from the cosmetic ones` |
| `skinparam name { ... }` sets several with a shared prefix | Flattened to `namekey` -- which is what PlantUML's own flat form spells. A nameless `skinparam {` and nested blocks flatten the same way; a one-line block, a brace in a value and an unterminated block are refused, as the oracle refuses them | `flattens a skinparam block into prefixed keys` |
| `hide footbox` removes the repeated participant boxes at the bottom | `#footbox?`, which also reads `show footbox`, `footbox on`/`off`, `hidefootbox`, `skinparam footbox` and `skinparam style strictuml`, in the reference implementation's order: strictuml hides it whatever follows | `reads the hide footbox directive` |
| `hide`/`show` of anything else | The bare forms a sequence diagram accepts are read: `unlinked` (or `@unlinked`) and `stereotype` into `Diagram#hides`, the last `hide`/`show` of each winning wherever it is written, and `unlinked` applied by `UnlinkedFold`, which draws no column for a participant no event names (a message's ends, a lifeline command's target, a note's participants; not a multicast receiver, not a `box`). `circle`, `members` and their kin, and `empty description`, are accepted and change nothing. A qualified form (`hide Alice members`, `hide <<S>> stereotype`) is read by its portion, the qualifier ignored, as the reference implementation does in a sequence diagram. Any other is out of scope, which the reference implementation answers by drawing a class diagram | `reads hide unlinked and hide stereotype into Diagram#hides, the last line winning (T104-T107, T109, T129-T131)`, `accepts hide circle, members and empty description as changing nothing (T110-T112, T132-T134)`, `reads a qualified hide by its last word, the qualifier ignored (T135-T137)`, `refuses an unknown hide as out of scope: the oracle reclassifies the diagram (T113)` |
| `<style> ... </style>` restyles the diagram | Read into the diagram's style sheet (plan 1354 S12c), none of its lines read as a declaration; the picture draws a participant's Padding and an arrow's LineColor and MaximumWidth and refuses the rest by name, and text art refuses a one-line block | `reads a style block into the diagram's sheet and never reads its lines as participants (T82; plan 1354 S12c)`, `reads a one-line style block, which only the text-art oracle rejects (T85, T86; plan 1354 S12c)` |
| `scale` scales the whole image | A `Scale` element, geometric and uniform, which leaves the diagram renderable; `scale 0` is refused | `records scale as a uniform, layout-affecting scale (T69-T72)`, `refuses a zero scale, as the oracle does (T73)` |
| `!pragma name [value]` sets a pragma | A `Pragma` element: `teoz`, with any value, is a no-op (burl draws that engine); `sequence_message_span` is layout; the rest are recorded and read by nobody, as on the oracle. `graphviz_dot`, a malformed name, and `layout`/`svgsize` with no value are refused, as the oracle refuses them | `records !pragma teoz, with any value or none, as a no-op the diagram can be drawn with (T115-T117)`, `records other pragmas like skinparams: sequence_message_span is layout, an unknown one is not (T118, T120)`, `refuses the pragmas the oracle rejects, naming !pragma (T97, T98, T128)` |
| What each layout skinparam *does* to geometry | Nothing in the parser: the list says which ones a renderer must not ignore, and `formal-spec/07-skinparam-and-style.md`'s parameter table says what they mean. The renderer (plan 318 slice 6) draws each of that table's 22 geometric rows as the oracle does, or refuses it by name | `draws or refuses by name each of 07's 22 geometric rows` |

### Description diagrams' labels (C4)

C4's description diagrams are `formal-spec/12-description-diagrams.md`,
and `spec/description_spec.cr` draws every fixture in
`spec/fixtures/description/` against the oracle's own `.dot` text and
SVG. These rows are the two label rules that page-for-page comparison
does not name on its own (plan 1277, C4GAPS, measured on 1.2026.10 with
the pinned Graphviz 15.1.0).

| The rule | This shard | Asserted by |
|---|---|---|
| A label is cut into lines at `\n`, `\l` and `\r`; `\\` is one `\`; any other `\` is kept with what follows it (12 S30) | Cut so, in an element, a boundary's or a node's title and a link's label: an escaped break is text on one line, and C4's own joining of a name's lines then draws as one bold line. A `\t` or a `\~` left by the cut is refused by name, as creole reads the first as a tab after any number of `\`, and drops a `\` before the second by a rule not read. Until 2026-12-05 every `\\` before n, l or r was refused | `draws a doubled backslash before n, l or r as text on one line (c4-esc-desc-n, c4-esc-desc-l, c4-esc-desc-r)`, `joins a name's lines into one bold line when the break is escaped (c4-esc-label-n, c4-esc-node-l)`, `draws each doubled backslash as one (c4-esc-desc-pair, c4-esc-desc-four, c4-esc-rel-pair)`, `refuses a tab or a backslash before a tilde that the cut leaves (c4-esc-desc-tab, c4-esc-desc-tilde)` |
| A description line that starts and ends `..`, 4 or more long, is creole's `..title..` separator (12 S31) | Drawn in a rectangle or a person: the body is cut into sections, each a dotted rule broken around its trimmed title, with the lines below it centered as a block. An empty title, a database, a queue, an actor, a diagonal corner and a sprite below a rule are refused by name. Until 2026-12-05 every separator was refused | `draws a dots-titled separator as a dotted rule broken around its title (c4-desc-dots, c4-desc-dots-wrapped)`, `stacks the lines below a separator as a section of its own (c4-sep-mid, c4-sep-wide-after, c4-sep-two)`, `draws a separator in a person in the person's border colour (c4-sep-person)`, `refuses an untitled separator, and one in a database or a queue (c4-sep-untitled, c4-sep-db, c4-sep-queue)` |
| Plain component diagrams: `component` and `[x]` elements and their links (added 2026-12-06) | Drawn by 12 G6, S32 and S33 (plan 2290 P1a): a source whose sequence parse first refuses at its catch-all on a `component` line, a `[x]` or a link from one is handed to the description path. Each component is the jar's UML2 component (`USymbolComponent2`: the text 15 in and 20 down, the box 40 wider and 30 taller, the 15 x 10 icon and its two tabs), unwrapped and left-aligned; links `-`, `--`, `->`, `-->`, `<--` and `..>`, with the jar's plain arrowhead and the path pulled back 5. A stereotype, a colour, a body, any skinparam, any other arrow, any other element keyword, a component beside C4 elements and a one-component diagram are refused by name | render_comp1a_spec.cr (17 fixtures with the jar's .dot, byte for byte: component-diagram-01 and -23, deployment-diagram-04, probes k01-k14; 7 refusals): `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `hands a component source to the description path, and leaves a sequence one alone`, `refuses #{name} by name` |
| A plain component's `$tags`, and `remove`, `hide` and `restore` (added 2026-12-06) | Drawn by 12 G7 and S34 (plan 2290 P1b): by `$tag`, name, `*` or `@unlinked`, read at the end over the whole diagram in source order. A removed element leaves dot with its links; a hidden one stays in dot and its page's room, undrawn with its links; `restore` undoes `remove` only. One element left by a `remove` is still laid out by dot. Filters beside C4 elements, a diagram whose every element is removed, and other `hide` forms are refused by name | render_comp1b_spec.cr (16 fixtures with the jar's .dot, byte for byte: component-diagram-02 and -24 to -30, probes q1-q8): `writes #{name}'s .dot as the jar did, byte for byte`, `keeps a hidden element in dot and draws none of it or its links`, `takes a removed element and its links out, wherever the remove is written`, `restores what remove took, and not what hide did` |
| Composite components and `componentStyle` (added 2026-12-06) | Drawn by 12 S35 and S36 (plan 2290 P1c): `component A { ... }` with members is a dot cluster, written as C4's boundaries are, drawn as an unfilled frame stroked at 1 with the icon under uml2 and its name bold and centred; an empty one is a plain component, last of its parent's and out of the unlinked grid; `component X [ ... ]` takes the lines as its label, and empty brackets draw a bare box. `componentStyle rectangle` drops the icons and takes margins of 10; `BackgroundColor transparent` writes no page background. Other skinparams, and interfaces (P1c2), are refused by name | render_comp1c_spec.cr (7 fixtures with the jar's .dot, byte for byte: component-diagram-21 and -22, probes r1-r5): `writes #{name}'s .dot as the jar did, byte for byte`, `makes an empty composite a plain component, last of its parent's and out of the grid`, `reads a bracketed body as the label, and empty brackets as no line`, `writes no page background under BackgroundColor transparent` |
| Nodes, and the `..`, `~~` and `==` links (added 2026-12-06) | Drawn by 12 G8, S37 and S38 (plan 2290 P2a): `node X` is handed over as `component X` is, and drawn as `USymbolNode` (a component's margins; the polygon cut 10 at two corners and its three lines), its extent the polygon widened 10 each side, as `LimitFinder` takes a polygon, and the `UEmpty(10, 10)` below. `..` is dashed 7,7, `~~` 1,3, and `==` is 2 wide. Nodes and components mix. A link to an undeclared element (the jar's interface, P2b), a node with a stereotype, a colour or a body, and other element keywords are refused by name | render_node2_spec.cr (7 fixtures with the jar's .dot, byte for byte: deployment-diagram-07, probes n1, n2, n4-n7): `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `refuses #{name} by name` |
| Interfaces: `() X`, `interface X`, a `() X` link end and an undeclared link end (added 2026-12-07) | Drawn by 12 G9, S39 and S40 (plan 2290 P2b) through `Render::InterfaceCircle`, the circle the class path draws too (14 S28): an 18 x 18 node, radius 8, the name 8 below, its extent the circle and the name to its own width. Its dot node is shielded as `EntityImageDescription.getShield` says (a plaintext table, the name's overhang either side and height above and below, port `h`), unless a double link or a visible link of length 1 touches it. A source of interfaces alone is the class path's. P1b's filter is now `ElementFilter`, the class path's rule (`` skips a link to an end another rule removes, q9). An interface with a stereotype stays refused | render_iface2_spec.cr (7 probes with the jar's .dot, byte for byte, three shielded): `writes #{name}'s .dot as the jar did, byte for byte`, `shields a circle with no link of length 1, and not one with`, `sizes the shield from the name: its overhang either side, at least 0.5, and its height`, `hands a source whose first line is an interface to the description path when a component follows`, `leaves a source of interfaces alone to the class path`; render_comp1b_spec.cr's q9, by the same `writes #{name}'s .dot as the jar did, byte for byte` |
| Plain link styles: `-[...]->` (colours, `bold`, `dashed`, `dotted`, `hidden`, `plain`, `thickness=N`) and an inline `#c;line.bold;text:c` after a link's far end (added 2026-12-07) | Drawn by 12 S41 (plan 2290 P2c). None of it reaches dot. A colour strokes the path and fills the head; several draw the path once each, the k-th moved (2k, 2k), the head in the first. `bold` and `thickness` widen path and head stroke; `dashed` and `dotted` dash only the path. `hidden` lays out and draws nothing, while its path and label still reach the extent. A plain link's label is one text per line, not wrapped. Other items, colours without `#`, an inline style with a bracket or on `..`, `~~` or `==` are refused by name | render_links2_spec.cr (deployment-diagram-11 to -16 and probes h1, h2, each with the jar's .dot byte for byte): `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `refuses #{name} by name`, `draws a plain link's label of several words as one text, coloured or not` |
| Ports on a composite component: `port`, `portin` and `portout` (added 2026-12-07) | Drawn by 12 S43 (plan 2290 P1d), as a state composite's entry and exit points are, without `p0`/`p1`: inputs ranked `source`, outputs `sink`, chained and tied to the title's `zaent` point; a link to a port names it, `sh0010:P`. The frame is `FrontierCalculator`'s (shared with state as `Description::Frontier`). Ports are drawn among the entities in source order, name then a 12 x 12 rect. A composite whose two frame passes differ, a port outside a composite component, a link between two ports of one composite, and a port with a stereotype, colour or label are refused by name | render_ports_spec.cr (component-diagram-32 to -35 and probes q1 to q6, r1 to r3, each with the jar's .dot byte for byte, and two of the unsettled probes u1 to u9 refused): `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `refuses #{name} by name` |
| A plain component's stereotypes, and the component and interface skinparams (added 2026-12-07) | Drawn by 12 S44 (plan 2290 P1c2). `<<s>>` after a plain component's name or alias, `[x] <<s>>` too, is one italic `«s»` line each above the name, in the component's font and size, counted 2 wider; the stereotype lines and the name's block are each centred. `skinparam component` `FontSize`, `FontName Courier` (measured as Hack, written `Courier` with its spaces as NBSP), `BackgroundColor`, `BorderColor` and their `<<s>>` forms paint plain components alone; `ArrowColor`, `ArrowFontColor` and `ArrowFontName Impact` (measured as the sans) every link; `skinparam interface` `BackgroundColor` and `BorderColor` the circle. Any other key or font name, a stereotype on a composite, a node, an interface or a port, a composite under the component skinparams, and a component two of whose stereotypes are coloured are refused by name | render_skin_spec.cr (component-diagram-19 and 24 probes, each with the jar's .dot byte for byte): `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `refuses #{name} by name` |
| A node with a body, ports on it, and `file` (added 2026-12-07) | Drawn by 12 S45 (plan 2290 P2d). `node N {` with members is a composite's dot cluster, its title table the bold name plus 60 wide and 5 taller, and takes ports as a composite component does (S43). Its frame is the node's polygon and three lines, unfilled and 1 wide, reaching the extent as a node does, with its name centred 4 left of the frame's middle. `file f` is a fixed-size rect to dot, margins 10, drawn as the jar's folded outline and fold, filled #F1F1F1. A composite's title line is one text. An empty node body, a file with a stereotype, colour or body, and a node body under `componentStyle rectangle` or the component skinparams are refused by name | render_nodebody_spec.cr (deployment-diagram-45 to -48 and probes f01 to f11, each with the jar's .dot byte for byte): `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `is handed to the description path, and drawn`, `refuses #{name} by name` |
| A source that opens with an interface or a direction, then plain elements (added 2026-12-07) | Handed to the description path by 12 G9 (plan 2290 P2e) when the sequence parse refuses at its catch-all a later plain element's line: a `component`, `node` or `file` line, a `[L]`, or a link from a `[L]`; before, only a `component` or `node` line after an interface, or a `rectangle` after a direction, moved it. An interface under `componentStyle rectangle` keeps its circle (S36). A file named alias-first (`file f1 as "File 1"`) is refused by that name | render_ifacefirst_spec.cr (component-diagram-13 and -15 and probes h01 to h04, each handed over through the CLI and drawn with the jar's .dot byte for byte): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does` |
| `card` and `package` (added 2026-12-07) | Drawn by 12 S46 (plan 2290 P3a). `card c` is a fixed-size rect to dot, margins 10, 10, 3 and 3, drawn as a rect with corners of 2.5. `package P {` with members is a composite's dot cluster (title table the bold name's width, 14 high), drawn as the jar's folder: a path stroked #000 at 1.5, its tab the name plus 6 wide with a 7 slope, the line under the tab, the name bold 4 in; the outline and the name reach the extent where they are drawn. Packages nest. The hand-off takes `card` lines, and a `package` line first only with a plain element's line after it (a class diagram has packages; C4's c4m_code stays off). A package with no member, a card named by a quoted label alone, a package name of several lines, a port in a package, a card or package with a stereotype or color, and a package under `componentStyle rectangle` or the component skinparams are refused by name | render_cardpkg_spec.cr (deployment-diagram-49 and -51 and probes j01 to j08, each handed over through the CLI and drawn with the jar's .dot byte for byte): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `stays off the description path, as C4's c4m_code does`, `refuses #{name} by name` |
| Links from a bare name, and direction arrows on plain links (added 2026-12-07) | Drawn by 12 S47 and S48 (plan 2290 P2f). A link between a `[x]` and a name nothing declares makes that name an interface at either end, and the hand-off takes a source whose first catch-all is such a link; a link between two bare names stays the sequence path's. `<-` is `<--` of length 1. A plain link's arrow may name a direction between its dashes or dots (`-left->`, `-l->`, `-le->`, `.up.>`, `<-down-`, any case): its length is its dashes or dots, `left` and `right` force it to 1, and `up` and `left` swap its ends in the `.dot` text with their heads, as C4's (S15). Any other word there, and a direction arrow headed at both ends, are refused | render_dirarrow_spec.cr (component-diagram-04, -10, -11 and -12, and probes h01 to h14 but h06, each handed over through the CLI and drawn with the jar's .dot byte for byte; h06, two bare names, stays refused): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `leaves a link between two bare names off the description path`, `refuses a direction word the jar does not take (h15)`, `refuses a direction arrow headed at both ends by name` |
| `database`, `storage`, `folder` and `frame` as leaves and bodies (added 2026-12-07) | Drawn by 12 S49 (plan 2290 P4a). Each leaf (`x X`, `x "L" as a`) is a fixed-size rect to dot in its jar symbol's margins, filled #F1F1F1 and stroked #181818 at 0.5: a database as C4's cylinder, a storage with corners of 35, a folder as a package's outline with a 46 by 21 tab (and a link ending on its top beside the tab moved down to the tab's line, as the jar's magnetic border moves it), a frame with its corner line. Each body (`x X {` with members) is a package's dot cluster, a database's title table 15 taller; a folder body is drawn as a package, the others unfilled at 1 with the name placed as the jar places it. A body first hands over as a package line does, so one round a class stays the class path's; a lone `database` stays a sequence participant. Refused by name: a body with no member, a name of more than one line, a name given by a quoted label alone, a stereotype or a color, a port in a body, and a body under `componentStyle rectangle` | render_shapes_spec.cr (probes k01 to k13, each handed over through the CLI and drawn with the jar's .dot byte for byte): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `leaves a body round a class on the class path (t05 to t07)`, `keeps a lone database a sequence participant (t04)`, `refuses a body with no member by name`, `refuses one named by a quoted label alone by name`, `refuses a name of more than one line by name`, `refuses one with a stereotype by name`, `refuses a port in a body by name`, `refuses a body under componentStyle rectangle by name` |
| `cloud` as a leaf and a body, titled or not (added 2026-12-07) | Drawn by 12 S50 (plan 2290 P4b). A leaf (`cloud X`, `cloud "L" as a`) is a fixed-size rect to dot in margins of 15, its outline the jar's: bubbles along a box 8 in, each side bowed out at its middle, jittered points joined by bowed cubics, every number drawn in order from a `java.util.Random` seeded with the box's width and 7919 times its height, so a given size draws the same cloud; over 100 both ways the corners are cut 7 back. A leaf is filled #F1F1F1 and stroked #181818 at 0.5; a body (`cloud X {`, `cloud "L" {`) is unfilled at 1 with its bold name centered 13 below its top; an untitled body (`cloud {`) is the jar's `..1`, a dot cluster with an empty label and no name drawn. The outline's extent is every point of it, control points included. `JavaRandom` is `java.util.Random`'s generator and `nextDouble`. A cloud line hands over as a plain element's, before a sequence arrow too; a body round a class stays the class path's; a lone cloud is a description diagram of one element. Refused by name: a cloud named by a quoted label alone, one with a stereotype or a color, a body with no member, and an untitled `database`, `storage`, `folder` or `frame` body | render_cloud_spec.cr (probes c01 to c10, c09 and c10 the census's deployment-diagram-22 and component-diagram-08, each handed over through the CLI and drawn with the jar's .dot byte for byte): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `draws c01's x1 outline from the jar's seed`, `leaves a body round a class on the class path, titled or not (t01, t02)`, `hands a cloud before a sequence arrow to the description path (t03)`, `hands a lone cloud to the description path, as the jar does (c05)`, `refuses one named by a quoted label alone by name`, `refuses one with a stereotype by name`, `refuses an untitled storage body by name`, `refuses a body with no member by name`; java_random_spec.cr (OpenJDK 21.0.12, the oracle's JDK): `gives seed #{seed}'s first eight nextDoubles as JDK 21 does`, `gives seed 42's first four nextInts as JDK 21 does, signed` |
| Actors as stick men and use cases, with links among them (added 2026-12-08) | Drawn by 12 G10, S51 and S52 (plan 2290 U1a). An actor is `actor X`, `actor :L: as a`, `:L:`, `:L: as a`, or a keyword-less `"L" as a`; a use case is `usecase X`, `usecase (L) as a`, `(L)`, `(L) as a` or `as (a)`, or `"L" as (a)`; a link end `:L:` or `(L)` declares one. An actor is the stick man, 27 by 60, over its label's lines, left-aligned in a centered block; its node is a rect and its extent puts the head's top on the margin. A use case is an ellipse fitted round its label as the jar fits it: the corners of each line's box, y divided by the block's ratio held to 0.2 to 0.8, inside the smallest circle (Welzl's recursion in the jar's order), stretched back and grown by 6; its node is a dot `ellipse`. A link end nothing declares is an actor where the diagram has an actor or a use case, an interface otherwise, and there a link between two undeclared names is plain too. A second declaration of the same kind relabels; a keyword's name may come first and its quoted label after `as`; `--->` is length 3, and `<..` is a dotted link headed at its near end. The hand-off takes a first catch-all that is an actor's or a use case's line, or a link with a `:L:` or `(L)` end; actors and links between them alone stay sequence. Refused by name: a second declaration of another kind, and a declaration after a link names it | render_usecase_spec.cr (c01 to c14 the census's deployment-diagram-03 and -06 and use-case-diagram-01, -02, -03, -10, -14, -16, -17, -19, -20, -07, -15 and -25; probes u01 to u04, u06 to u08, u11, u12; each handed over through the CLI and drawn with the jar's .dot byte for byte): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `leaves actors and links between them alone on the sequence path (u10)`, `refuses a second declaration of another kind by name (u05)`, `refuses a declaration after a link end named it by name (u09)`, `keeps a name nothing declares an interface where no actor or use case is`, `fits the jar's ellipses` |
| Actor styles, business actors and use cases, and their stereotypes and colors (added 2026-12-08) | Drawn by 12 G10, S53 and S54 (plan 2290 U1b). `skinparam actorStyle` awesome draws every plain actor as C4's figure and hollow as `ActorHollow`'s closed outline, 25 + 2T by 32 + 2T; a business actor (`actor/`, `:L:/`) is the stick man in any style with a chord across its head. A business use case (`usecase/`, `(L)/`) widens its block by 7 each side, which adds the wider block's corners to the fit's points and changes its ratio, and is crossed by `RotatedEllipse`'s line. Stereotypes after an actor or a use case are italic lines with 1 of room each side, above the figure or above the label inside the fitted block, where the room counts in the ratio and not in the points; a name followed by stereotypes alone is an actor. An inline color (`#back;line:c;text:c` and one of `line.bold`, `line.dashed`, `line.dotted`) paints the figure or the ellipse, and its stroke's width is the figure's T. The hand-off also takes `actor/`, an actor whose color goes past its first part, and a name with whole stereotypes to the line's end (a color allowed after them); a name then a broken `<<` stays the sequence parse's; `actor B #red`, `actor A <<s>>` and actors under `actorStyle` alone stay sequence. Refused by name: a business or decorated line in another form, a second declaration with a decoration, an element color part S53 did not measure, two line styles, a line style on an awesome actor, and `actorStyle` other than awesome or hollow | render_usecase_spec.cr (c15 to c20 the census's use-case-diagram-04, -05, -13, -23, -24 and -26; probes w01 to w05, w07 to w09, w11, w12, x01, x03; each handed over through the CLI and drawn with the jar's .dot byte for byte): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `refuses a business or decorated line it does not read by name`, `keeps a sequence participant with a color or a stereotype on the sequence path (w10)`, `leaves a name then a broken stereotype to the sequence parse (x02)`, `keeps actors under an actor style on the sequence path (w06)`, `takes an actor style in either form, and refuses another by name (12 S53)`, `refuses what S53 and S54 did not measure by name`, `fits the jar's ellipses` |
| The leaf-keyword symbols, leaves and bodies (added 2026-12-08) | Drawn by 12 G11, S55, S56 and S57 (plan 2290 USYM). `rectangle`, `agent`, `artifact`, `stack`, `hexagon`, `label`, `process`, `action`, `queue` and `collections` as a box or its text in each kind's margins, `boundary`, `control` and `entity` as a figure over their label as an actor is, and `circle` as an interface; `kind X` and `kind "L" as a`. A `rectangle`, `artifact`, `stack`, `hexagon`, `process`, `action` or `queue` body is a dot cluster drawn in its kind's outline, unfilled at 1, its bold name centered. A hexagon leaf is dot's `hexagon`, its outline dot's polygon. The geometry is `Render::USymbol`, shared with the class path's shaped packages. A `rectangle` or `queue` with a stereotype stays C4's. `queue`, `collections`, `boundary`, `control` and `entity` are sequence participants: with links alone they stay SEQUENCE, as to the jar; the hand-off takes the other kinds' leaf lines and any body. Refused by name: a leaf named by a quoted label alone, one with a stereotype or a color, a name of more than one line, and a body of `agent`, `label`, `collections`, `boundary`, `control`, `entity` or `circle`, which the jar draws as its error page | render_usym_spec.cr (l01 to l14 each kind as a leaf, t01 to t03 three with nothing above, b01 to b07 each body kind, n01 to n03 nested and wide bodies, c01 the census's deployment-diagram-21, s01 rectangles and an artifact alone; each handed over through the CLI and drawn with the jar's .dot byte for byte): `hands #{name} to the description path, which draws it`, `writes #{name}'s .dot as the jar did, byte for byte`, `draws #{name} as the oracle does`, `leaves the sequence participant kinds and links alone on the sequence path`, `hands a queue body to the description path, refused by the sequence parse as no declaration`, `keeps a rectangle with a stereotype C4's`, `reads a circle as an interface`, `refuses the forms it has not measured by name`, `refuses a body of a kind the jar errors on by name` |

### What it refuses, and how

The rule ticket #339 asks for: a note using something unsupported must
**say so, naming the construct**, rather than rendering silently wrong.

Every refusal is an `Unsupported` element carrying one of three
`Unsupported::Reason`s, and `Unsupported#message` is worded by the
reason, so only the first one promises anything:

| Reason | What it means | `#message` |
|---|---|---|
| `NotImplemented` | The oracle reads the line as sequence syntax, in some context; burl does not draw it yet. A gap in burl | `burl does not draw this yet: <construct>` |
| `OutOfScope` | Not sequence syntax: another diagram type, a second diagram, or a line the oracle rejects or reads as some other diagram type. A mistake in the note | `not sequence-diagram syntax: <construct>` |
| `Preprocessor` | A preprocessor form outside S12's subset, named by its directive (`!define`) or by what it does (`an !include of a local file where no files can be read (x.puml)`), on the source line it was reached from. Told apart by the enum, not by a detail string | `not in burl's preprocessor subset: <directive>` |

A detail, when the refusal has one, follows in parentheses. **Not yet
right:** a bare `deactivate`, `scale`, `skin`, `-> Bob` and `Alice ->`
are sequence syntax the oracle accepts in context and are still refused
as `OutOfScope`; the dispatch that picks their reason belongs to the
areas that own them (`formal-spec/09-errors-and-refusal.md`, N9).

| The rule | This shard | Asserted by |
|---|---|---|
| A preprocessor form outside the subset is named, not run | `!define`, `!theme`, a local `!include`, ..., reason `Preprocessor` | `names the preprocessor directive it will not run` |
| A construct that is in the grammar and not implemented is distinguished from one that is out of scope and from a preprocessor line | `Unsupported::Reason` has all three | `names a skin as not implemented rather than dropping it` |
| An unsupported line keeps its number and its text | So a reader can be pointed at the line, not just told a feature is missing | `keeps an unsupported line's number and source so a reader can be pointed at it` |
| A diagram holding anything unsupported must not be drawn | `#renderable?` is false | `is not renderable when anything in it is unsupported` |
| **No line is ever discarded** | An unrecognised line becomes an element like any other. This is the structural rule the whole parser is built around: dropping is not expressible. Two exceptions by Paul's ruling of 2026-10-12: text outside the frame, and the lines a second `@startuml` discards (quirks 6 and 7, above) | `turns an unrecognised line into an element rather than discarding it` |
| A line no command of the oracle's sequence grammar takes is refused, by name, even when the oracle reads it as another diagram type rather than as an error. **Settled 2026-10-05: Paul's ruling "Refuse by name"** on plan 193 (05's open question 4), for D14, D16, D17, D24 and D30 | `note over A, B, C`, `note left of [`, `note over : x` and `end  note` were already refused; `note left of  A : x` (two spaces after `of` in a one-line note, which the oracle draws as a class diagram) is refused since lane-puml-parse2's item 10 | `refuses note over three participants, as the oracle does (D14, T49)`, `refuses a note on the diagram's edge, as the oracle does (D17, T54)`, `refuses note over with no participant, as the oracle does (D24, T93)`, `does not close a note on end with two spaces before note, and refuses the unclosed note (D30, T98)`, `refuses more than one whitespace character after of in a one-line note, and reads it in a block (D16, T52, T115)` |

### Refused permanently (Paul, 2026-10-12)

Paul's quirk ballot of 2026-10-12 (quirk numbers from the coordinator's
inventory; plan 318 has the rulings) put these out of scope: each is
refused by name and stays refused, and no lane spends time on it. Where
PlantUML does something here, it is reclassifying the diagram, dropping
input, crashing, drawing a colour nobody meant, or doing what no rule
explains.

| Quirk | The rule | This shard | Asserted by |
|---|---|---|---|
| 1 | A hyphenated unquoted name reclassifies the diagram (*The hyphen rule*) | Refused by name | `refuses an unquoted participant name containing a hyphen` |
| 2 | A line the sequence grammar rejects redraws the source as a class, activity or state diagram | Refused by name, the diagram stays a sequence diagram. The class subset keeps this: a source with a message or a participant before its first class line is not handed to it (`formal-spec/14` G1) | `features/09-errors-and-refusal.feature: A class arrow is refused rather than reclassifying the diagram`, `leaves quirk 2 a refused sequence diagram: a message before a class line` |
| 3 | `note left of  A` (two blanks) reclassifies it as a class diagram | Refused by name | `refuses more than one whitespace character after of in a one-line note, and reads it in a block (D16, T52, T115)` |
| 4 | `autonumber -1` and an unknown `hide` reclassify | Refused by name; the class subset never takes a source with `autonumber -1` (`formal-spec/14` G1) | `refuses autonumber -1, whose line the oracle does not read as sequence syntax (T40)`, `leaves quirk 4 a refused sequence diagram: autonumber -1`, `refuses an unknown hide as out of scope: the oracle reclassifies the diagram (T113)` |
| 17 | `returnfoo` is a return labelled `foo` to 1.2026.3 | Refused as not a line of the grammar | `Q17: refuses returnfoo, which 1.2026.3 reads as a return labelled foo` |
| 18 | An arrow note after `else` is accepted and never drawn | Refused by name | `features/05-groups-notes-dividers.feature: burl refuses an arrow note after else, which the oracle drops` |
| 19 | `autonumber resume` or `inc` before any start crashes the oracle | Refused by name | `refuses an inc before any start, at the inc (T38)`, `refuses a resume before any start when a message follows it (T37)` |
| 21 | An autonumber format with creole other than bold digits | Refused by name | `Q21: refuses an autonumber format with creole other than bold digits`, `Q21: refuses an unclosed <b> autonumber format` |
| 22 | A bare `footbox` line crashes 1.2026.3, then draws a class diagram | Refused by name | `still refuses a bare footbox, which the 1.2026.3 oracle crashes on (T98)` |
| 23 | A skinparam written on a block's closing-brace line is silently dropped | Refused by name | `refuses a parameter written on a block's closing line, which the oracle silently drops` |
| 37 | A `&` row whose earlier member 1.2026.8 reads from a stale cache | Refused by name | `Q37: refuses a & row whose earlier member 1.2026.8 measures before its columns settle` |
| 38 | Overlapping `&` messages from two senders, which 1.2026.8's solver settles by an order no rule explains | Refused by name | `Q38: refuses parallel messages from different senders whose spans overlap` |
| 40 | `/` notes on one column (1.2026.3: "Infinite Loop?") | Refused by name | `Q40: refuses / notes on the same column` |
| 41 | Skinparams that throw the layout off: a non-integer font size, and an unlabelled message under `SequenceMessageMargin` (an IllegalArgumentException) | Refused by name. `maxAsciiMessageLength` is drawn per Paul 2026-10-12, pending lane-puml-geom6's review: that lane measured it a no-op under teoz and accepts it | `Q41: refuses a non-integer font size and an unlabelled message under SequenceMessageMargin` |
| 42 | Colour forms that draw no colour a person meant: alpha hex, gradients, `;` styles, `text:`, a quoted name, `automatic` | Refused by name. `;` styles and `text:` draw on class and description paths, where the jar draws the written colour (coordinator, 2026-12-07) | `refuses what draws no colour a person meant` |
| 56 | An activation after a destroy, whose reach no rule explains | Refused by name. A `deactivate` before any message and a `deactivate` on a destroy's message are drawn per Paul 2026-10-12, pending lane-puml-act's review | `Q56: refuses an activation after a destroy` |
| 63 | Text art: a group edge tied between members with different margins, decided by Java's HashSet order | Refused by name | `Q63: refuses in text art a group edge tied between members with different margins` |
| 64 | Text art: a note on an edge message inside a group, framed from a member cached before the columns moved | Refused by name | `Q64: refuses in text art a note on a message to or from the edge, in a group` |

### Activity diagrams (new syntax)

These are `formal-spec/15-activity-diagrams.md`. `spec/activity_spec.cr` draws every fixture in `spec/fixtures/activity/` against the oracle's own SVG (plan 2220, N1+N2, measured on 1.2026.10). PlantUML lays this syntax out with its own engine, ftile, and never calls Graphviz.

| The rule | This shard | Asserted by |
|---|---|---|
| Tiles stack 35 apart, then the drawing is compressed in x and then y. The empty space between shapes shrinks, lines never count, and each gap keeps 5 at each end (15 S3, S4) | Ported. Two boxes joined by an arrow end 20 apart | `draws a straight line of actions 20 apart, as the compression leaves them (beta-01, beta-02)` |
| The page is the extent `LimitFinder` counts, moved to (15, 15), plus 36 (15 S5) | Ported, with its quirks: a rect from x − 1, and every polygon 10 wider each side, so an arrowhead counts as 28 wide | `sizes the page from LimitFinder's extent, polygons widened by 10 (probe-g01, probe-g03, probe-g09)` |
| `if` is drawn down, with links, or as an `elseif` chain, depending on which branches are empty or a lone stop. Connections are held, joined end to start, and drawn last (15 S7, S8) | Ported | `draws if in its down, linked and elseif forms as the oracle does (beta-63, beta-07, beta-10)` |
| A sequence diagram with a stray activity line stays a sequence diagram (quirk 2, Paul 2026-10-12) | The hand-over never takes a source whose message or participant comes before its first activity line | `leaves a sequence diagram with a stray activity line to the sequence parser` |
| `while` and `repeat` loop back round their right side, a stop after `endwhile` is the loop's own way out, and `->label;` grows the gap below it (15 S10-S12) | Ported (plan 2220 N3) | `draws while and repeat with their way back round the right, and an arrow label (beta-20, beta-16, beta-17)` |
| `switch` puts its cases side by side under the condition's hexagon and joins them at a second, empty one; a case label counts its blanks (15 S13) | Ported (plan 2220 N4) | `draws switch with its cases side by side and their labels (beta-12, switch_stereo, probe-s6, probe-s7)` |
| A colour prefix `#c:` before an action, `if`, `elseif`, `while`, `repeat` or `switch` is read and ignored, as 1.2026.10 ignores it, and the jar's warning for each form is drawn in the warnings banner (15 S14) | Ported (plan 2220 N5) | `ignores a colour prefix and draws the jar's warning in the banner (activity_color, repeat_color, if_color, probe-c1, probe-c2)` |
| `fork` puts its branches side by side between two bars, `end merge` ends them at a diamond, and `end fork {label}` labels the bottom bar; a bar counts only its two ends for the X compression (15 S15) | Ported (plan 2220 N6) | `draws fork with its bars, end merge with its diamond, and an end fork label (beta-24, beta-25, beta-28, beta-30)` |
| An action's stereogroup: `<<#c>>` fills its box, a FontColor/BackGroundColor property list colours it (and blackens its border), and `input`, `output`, `procedure`, `load`, `save`, `continuous` and `task` change its outline; "an SDL shape" is now "an action ending in an SDL mark" (15 S16) | Ported (plan 2220 N7) | `draws an action's stereogroup: a fill, a property list and the seven box styles (beta-13, beta-60, inline-semicolon-property-list)` |
| `skinparam conditionStyle` (inside, diamond, InsideDiamond, and foo1 as InsideDiamond by the jar's own name) draws a repeat's condition, and `skinparam ConditionEndStyle hline` ends an if with a line; any other skinparam, and a conditionStyle beside an if, while or switch, is refused by name (15 S17) | Ported (plan 2220 N8) | `draws conditionStyle on a repeat and ConditionEndStyle on an if as the jar does (beta-64, beta-66, beta-67, beta-71, beta-72)`, `draws conditionStyle foo1 as InsideDiamond, as the jar does (beta-67, beta-68)` |
| `partition` draws its body in a frame with a tab round its title, filled by a colour before or after the name; without `{` it still opens and warns as the jar does; package, rectangle, card and group are refused by name (15 S18) | Ported (plan 2220 N9) | `draws partition in its frame, coloured, and without its {, with the jar's warning (beta-50, beta-51, partition_no_bracket)` |
| A note on an action or on a repeat's backward action draws as the jar's Opale, 20 beside its tile and linked to it unless it floats; block creole in a note, a partition's header note, and a note on anything else are refused by name (15 S19) | Ported (plan 2220 N10a) | `draws a note beside an action and beside a repeat's backward action, linked, as the jar does (beta-37, beta-73)` |
| A note's block creole (`----` and `====` separators across the note, `*` bullets) is drawn by the shared `Render::BlockCreole`, and a note before a partition's first instruction stands beside its whole body, unlinked; sequence notes still refuse block creole (15 S20, S21) | Ported (plan 2220 N10b) | `draws block creole in a note and a note beside a partition's body, as the jar does (beta-36, beta-38, probe-n1 to -n4)`, and render_block_creole_spec.cr's `sizes a separator row 10 by 10, a bullet row 12 wider than its text, and a text row as its text`, `draws row by row: a rule 5 down its row, a double rule's second 2 below, a bullet's dot before its text` and `names what it draws and what it refuses` |
| Everything plan 2220's later slices draw (15 S9) | Refused by name, and every `!pragma` too | `refuses what N1 to N6 do not draw by name (split, note, swimlane, pragma)` |

## Where this shard deliberately differs from the oracle

| The question | The oracle | This shard | Why |
|---|---|---|---|
| A line the sequence grammar rejects | Reclassifies the whole diagram into a Graphviz family, then fails on `dot` | Keeps it a sequence diagram with one `Unsupported` element | The reclassification is an artefact of one binary dispatching on content. Reporting "line 4 is not sequence syntax" is the same information without the stack trace. Permanent by Paul's ruling of 2026-10-12 (quirks 1-4, *Refused permanently*) |
| Colour, anywhere | Drawn | Read, recorded, ignored | burl draws in its own theme; a `#99FF99` in somebody's note is information about the source, not an instruction |
| Case of a keyword | `Participant` and `participant` both work | Both, via case-insensitive matching | Matching, not a difference -- recorded because it is easy to lose |
| `deactivate X` straight after a `==` divider, with no message before it | 1.2026.3 exits 200, `You cannot deactivate here` (04, T60); unmeasured against 1.2026.8 | Accepted: the diagram is renderable (`spec/lifelines_spec.cr`, "follows 87fe16c, not the 1.2026.3 oracle, on a deactivate straight after a divider with no message before it (T60)") | burl follows the `87fe16c` sources, where a divider anchors the event; the 1.2026.3 binary is built from `208af3a`, where it does not. 04's *Open questions* 1 settles which commit's fold is right, with T33 and T55 (04 row B13) |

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

`conformance-check.sh` prints both numbers on every run, so the ratio is
a thing you can watch move rather than a thing this paragraph claims --
and if this paragraph and the check disagree, the check is right. The
history, each count as the check printed it:

- **First landing:** 67 rules asserted by a named example, 13 marked
  `not yet`.
- **After plan 193's parser fixers (slice 3, 2026-09-26):** 75 rules by
  84 citations, 13 `not yet`. The thirteen were by then mostly *layout*
  questions wearing grammar clothes -- what `note over A, B` spans,
  where a `create` puts a lifeline's head, which number a message gets,
  how activations and groups nest -- that a parser was never going to
  answer.
- **After plan 193's folds (slice 4, 2026-10-04):** the activation,
  group and numbering folds answer most of them, and a row may now cite
  a Gherkin scenario as well as a spec `it`. On 2026-10-04 the check
  printed 85 rules asserted and 4 `not yet`. The citation total is not
  kept here, because it moves whenever a citation is added;
  `conformance-check.sh` prints it on every run.
- **After `newpage` was read (2026-10-04, Paul: "Read it now"):** two
  rows, one asserted (it is read, titled, numbered across) and one `not
  yet` (it starts a new page in the drawing). The check printed 86
  rules asserted and 5 `not yet`.
- **After `legend` was read (2026-10-04, Paul: "Record the words";
  lane-puml-legend):** its text and position words are recorded, and
  its row cites its examples. The check printed 87 rules
  asserted and 4 `not yet`.
- **After `ref` was read (2026-10-05, Paul: "Read and draw it";
  lane-puml-ref):** the References section's four rows -- both forms
  read, each participant once and created if new, the forms the oracle
  rejects refused, and an arrow note after a ref attached to it. The
  check printed 91 rules asserted and 4 `not yet`.

- **After Paul's quirk ballot (2026-10-12):** quirks 6 and 7 reproduced
  (two frame rows), and nineteen refusals marked permanent, or for quirk
  59 kept, each under a named example (*Refused permanently*). The
  check printed 116 rules asserted and 3 `not yet`.

The four left say what is still missing, and all four are layout,
which no fold reaches: where a created participant's head is drawn,
that a message may cross a `box` boundary, what each layout skinparam
does to geometry, and the pages a `newpage` starts. All four wait on
the shard's renderer.
