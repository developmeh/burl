# The formal specification of the PlantUML sequence-diagram dialect

PlantUML has no specification. Its behaviour is defined by one Java
implementation, and `CONFORMANCE.md` next door records what this shard's
parser does about each rule it met. This directory is the next step:
**a specification written from the implementation**, one document per
area, precise enough that a parser and a renderer can be built against
it and a Gherkin feature (`../features/`) can be written from it.

Two sources of truth, and every sentence here names which one it came
from:

1. **The Java sources**, at a named commit of
   <https://github.com/plantuml/plantuml>. The grammar of every command
   is a regular expression in a `Command*` class under
   `src/main/java/net/sourceforge/plantuml/sequencediagram/command/`,
   and the layout is the `teoz` and `graphic` packages beside it. A
   grammar rule cites `File.java:line @ <commit>`.
2. **The oracle**, the released binary named in `CONFORMANCE.md`'s
   Oracle row, driven by `../oracle.sh`. A behavioural claim ("the
   oracle draws X", "the oracle rejects Y with exit 200") cites a
   transcript: the exact source that was run and what came back,
   under the version `oracle.sh version` printed.

**A claim with neither citation is not in this spec.** Where the two
disagree, say so and cite both; where neither was checked, the sentence
says `UNMEASURED` and a feature scenario for it is tagged `@unmeasured`.

## One document per area

| file | covers |
|---|---|
| `01-lexical-and-frame.md` | `@startuml`/`@enduml`, comments, line joining, case, whitespace, the diagram-type dispatch, `newpage`, title/header/footer/caption/legend |
| `02-participants.md` | the eight kinds, declarations, aliases and ids, quoting, stereotypes, colours, `order`, `box`, `create`, the hyphen rule, multi-line names |
| `03-arrows-and-messages.md` | the arrow lexeme (styles, heads, half-heads, `x`/`o`, `[...]` decorations, direction), labels, `[`/`]` edges, `++ -- ** !!`, self-messages, `\n` in labels |
| `04-lifelines-and-activation.md` | `activate`/`deactivate`/`destroy`/`return`, nesting, colours, `autoactivate`, the activation stack as a fold, `create` placement |
| `05-groups-notes-dividers.md` | `alt`/`opt`/`loop`/`par`/`break`/`critical`/`group`, `else`, `end`, nesting, `ref over`, every note form, `==`, `...`, `|||`, `newpage` |
| `06-autonumber.md` | every `autonumber` form, the format mini-language, `stop`/`resume`/`inc`, and the numbering fold with transcripts |
| `07-skinparam-and-style.md` | which skinparams change layout and what each does; `hide`/`show`; `!pragma teoz`; `skinparam style strictuml`; what is cosmetic |
| `08-layout.md` | the layout model: column assignment, x-spacing, y-flow, activation geometry, note and group extents, footbox, text wrapping under `maxMessageSize` |
| `09-errors-and-refusal.md` | what the oracle rejects (exit 200), what it reclassifies, what it silently accepts, and the refusal rules burl keeps that the oracle does not |
| `10-text-drawing.md` | inside one text run, in the PDF and PNG: Java2D's shape-or-not gate, HarfBuzz with kern and liga off, composition, `ccmp`, `mark`/`mkmk`, bold and italic, and the PDF's departure (ruling M) |
| `11-creole.md` | the creole markup inside a text, in the subset C4 uses: bold, italic, `<size>`, `\n`, `==` headings; how each run is emitted and measured, line by line, in labels, notes, participant names, multi-line displays and box titles |
| `12-description-diagrams.md` | the description diagrams C4_Context writes (`Person`, `System`, their `_Ext` kinds, `Rel`): the hand-over from the sequence parser, the `.dot` text, the pinned `dot` and how its answer becomes the page |
| `13-state-diagrams.md` | state diagrams, plain states and transitions (plan 1355 S1): the hand-over from the sequence parser, entity order, the `.dot` text, the state box, `[*]`, the notched head, and the jar's silent Smetana fallback with no `dot` |
| `14-class-diagrams.md` | class diagrams, plan 2216's C1+C2: the hand-over from the sequence parser, the class box and its spot's letter, a page of one class drawn without dot, links, their decorations, styles and label glyphs |
| `15-activity-diagrams.md` | new-syntax activity diagrams (plan 2220 N1-N10b): the hand-over, which the jar tries last; the ftile engine with no Graphviz: boxes, start/stop/end, arrows 35 apart, the x and y compression and the page, `if` in its down, linked and `elseif` forms, how connections join, arrow labels, `while` and `repeat`, `switch`, the colour prefix and its warnings banner, `fork`, an action's stereogroup and box styles, conditionStyle and ConditionEndStyle, `partition`, notes and their block creole |

## The template every document follows

```
# NN. Area

Source: <commit sha> of plantuml/plantuml, <date>; oracle <version line>.

## Grammar
  EBNF-style rules, each followed by the Java regex it was read from,
  cited File.java:line. Say what is case-insensitive, where whitespace
  is optional, what is greedy.

## Semantics
  What each construct means for a parser (the element it produces) and
  for a renderer (what it changes on the picture). One claim per
  paragraph, each with its citation.

## Oracle transcripts
  Numbered. For each: the exact source, the command (`oracle.sh utxt`
  etc.), the exit code, and the output or the part of it that matters.
  A feature scenario cites a transcript by its number.

## Where burl differs
  Deliberate departures, with the reason. Copy CONFORMANCE.md's table
  for this area and extend it.

## Open questions
  Things this area could not settle, each with what would settle it.
```

## Rules for writing

- **Measure, never recall.** Read the regex off the Java file at the
  named commit; run the probe and paste what came back. A sentence you
  are sure of and did not check is the one that will be wrong.
- **Say which oracle.** The binary in `oracle.sh` may be newer than
  `CONFORMANCE.md`'s row; a transcript names the version it ran under.
- **Quote the source you ran**, whole, in a fenced block, so the reader
  can re-run it.
- **A refusal is a measurement too.** "Exit 200, `Syntax Error?` on line
  3" is a result and gets a transcript.
- **Keep the parser's names.** Where `src/plantuml/` already has a type
  for a thing (`ParticipantKind`, `Arrow`, `GroupKind`, ...), use it, so
  the spec and the code share a vocabulary.
- **Short sentences, one claim each.** This is a specification, not an
  essay.
