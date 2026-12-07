# plantuml

A parser for the **sequence-diagram** dialect of PlantUML, in Crystal,
with no dependencies and no display.

```crystal
require "plantuml"

diagram = PlantUML.parse(<<-PUML)
  @startuml
  actor Owner
  participant "burl-mcp" as MCP
  database ".burl" as DB

  Owner -> MCP : burl_note_set_body
  MCP -> DB ++ : merge and commit
  return diverged: true, conflicts: 0
  note over MCP, DB : the write lands first
  @enduml
  PUML

diagram.participants.map(&.id)  # => ["Owner", "MCP", "DB"]
diagram.messages.size           # => 3
diagram.renderable?             # => true
```

burl uses it to draw sequence diagrams in markdown notes natively --
raylib primitives in burl's own font and theme -- rather than shelling
out to a binary and importing a texture. That renderer is a separate
piece of work; this is the grammar it stands on.

## There is no specification, and that is the whole design

PlantUML is defined by its implementation. No normative grammar, no
conformance suite, no document to implement against -- twenty years of
Java, written overwhelmingly by one person. So this shard is not an
implementation *of* something. It is a **measurement**, and
[`CONFORMANCE.md`](CONFORMANCE.md) is the record: every rule, what this
shard does about it, the spec example that proves it, and the exact
version of the oracle it was measured against.

Two consequences shape the code:

- **No line is ever discarded.** Every line of a diagram becomes an
  element, and one this shard does not understand becomes an
  `Unsupported` element naming the construct. A subset renderer that
  silently drops what it cannot draw produces a picture that is wrong in
  a way nobody can see; the defence is that dropping is not expressible.
  `Diagram#renderable?` is false whenever anything is unsupported.
- **Cosmetics are read and not acted on.** Colours, fonts and the
  cosmetic `skinparam`s are recorded as information about the source,
  not as instructions -- burl draws in its own theme.

## What is in scope

Participants and their eight kinds, aliases and ordering, arrow forms,
activation, notes, grouping, dividers, `autonumber`, titles, and the
`skinparam` subset that changes layout. Sequence diagrams are the one
PlantUML family whose layout is self-contained -- deterministic column
assignment and vertical flow, no Graphviz.

Out of scope, and refused by name rather than mis-drawn: the
preprocessor (`!include`, `!define`, `!if`), sprites, themes, `!pragma`,
creole beyond what a label happens to contain, and every non-sequence
diagram type.

## The one rule that surprises everybody

**An unquoted participant name may not contain a hyphen.** Every
sequence arrow contains at least one `-`, so `Foo-Bar` is
indistinguishable from `Foo` linked to `Bar`. Quote it and it is fine.

What the reference implementation does about it is worse than an error:
`Foo-Bar -> Baz` stops being a sequence diagram at all and is
reclassified into a Graphviz family, so what you get back is a Java
stack trace about `dot`. This shard refuses the line and says so.
`CONFORMANCE.md` has the transcripts.

## Running the checks

```
cd plantuml && crystal spec        # no nix shell needed; zero dependencies
./conformance-check.sh             # CONFORMANCE.md's citations
./doc-examples-check.sh            # the examples in the doc comments
./corpus-check.sh                  # ../docs/design/sequences/*.puml
```

All four run under `just check plantuml` as `plantumlChecks.plantuml-spec`,
`plantumlChecks.plantuml-conformance`, `plantumlChecks.plantuml-doc-examples`
and `plantumlChecks.plantuml-corpus`, and `features/check.sh` as
`plantumlChecks.plantuml-features`. `just check` runs them too, whenever a
change touches what they read.

**The oracle is not one of them.** The official native PlantUML image is
50 MB and is a *generation-time* tool: it is run by hand, its verdicts
are written into `CONFORMANCE.md` and into the spec suite, and nothing
in `nix flake check` downloads it. What guards against drift is the
Oracle row naming the version, which `conformance-check.sh` refuses to
run without.

## Where the source lives

The parser is **one source file per spec area**, so that work on one
area of [`formal-spec/`](formal-spec/README.md) touches one file.
`src/plantuml.cr` holds the module doc comment, the requires and
`PlantUML.parse`; `src/plantuml/types.cr` the shared enums, `Element`
and `Diagram`; `src/plantuml/parser.cr` the `Parser` skeleton (its
state, the line loop and `dispatch`), which every area file reopens with
its own private defs. The areas: `frame.cr` (01, headings and the
multi-line skip -- the frame loop and comment stripping are inside
`Parser#parse`), `participants.cr` (02), `arrows.cr` (03),
`lifelines.cr` (04), `groups_notes.cr` (05), `autonumber.cr` (06),
`skinparam.cr` (07) and `unsupported.cr` (09). Area 08, layout, has no
parser code. `doc-examples-check.sh` walks every `src/**/*.cr`.

## The formal spec and the features

`CONFORMANCE.md` records what this parser does about each rule it met.
[`formal-spec/`](formal-spec/README.md) is the next step, started
2026-09-25: **a specification written from the implementation**, one
document per area (lexical and frame, participants, arrows and
messages, lifelines and activation, groups and notes, autonumber,
skinparam, layout, errors), every grammar rule citing the Java regex it
was read from at a named commit and every behavioural claim citing a
numbered oracle transcript. [`features/`](features/README.md) holds one
Gherkin feature per area, written against a fixed step vocabulary, with
five tags saying what each scenario is runnable against. The parser
scenarios run inside `crystal spec` (`spec/features_spec.cr`), the rest
are reported pending, and `features/check.sh` (`plantumlChecks.plantuml-features`)
keeps all of them to that shape. `oracle.sh` is the instrument behind both.

The two directories were written by nine agents in one evening against
PlantUML 1.2026.3 (the nix-provided binary) and the Java at `87fe16c0`;
those two are different programs -- the binary still lays out with the
older engine by default, the source has only teoz -- and every document
says which of the two each claim comes from.

Since 2026-10-15 there are two oracle binaries (plan 318, the version
switch). Pictures target **1.2026.10** (Paul, REVIEW 1405, 2026-11-17; **1.2026.8**
from 2026-10-11 until then): `oracle.sh svg`
runs `packages.plantuml-oracle-picture`, which draws teoz whether or not
the pragma is given. Text art stays on **1.2026.3** (decision K):
`oracle.sh utxt`, `file`, `syntax` and `check` run
`packages.plantuml-oracle`. `oracle.sh svg-classic` is 1.2026.3's own SVG,
kept for the transcripts that read its classic engine as parse evidence.

## Version

This shard's version lives in its own `shard.yml` and is independent of
burl's `VERSION`, for the reason `todotxt/` gives: a library's version
is a statement about its API, and burl's release cadence is not a fact
about PlantUML parsing. Here it has a second thing to say -- the dialect
moves under it, so a bump can mean "the oracle moved" as easily as "the
API moved". The Oracle row is what tells those apart.
