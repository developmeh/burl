# docs/design/sequences

PlantUML sequence diagrams: **who talks to whom, in what order, and what
each side is allowed to believe.** Source only — there is no export
committed beside them and no pipeline that renders them, which is a
decision and is argued below.

| file | shows | status |
|------|-------|--------|
| `concurrent-line-writing-observed.puml` | the owner typing while an assistant writes through burl-mcp: append, a whole-body write to a different line, and one to the same line -- three rounds, three outcomes, and the conflict count going to the wrong party | **OBSERVED** |
| `event-bus-in-process-proposed.puml` | ADR-0035 inside one process: publishers report facts, the repaint policy reacts, several activities compact into one draw, `FLOOR_SECONDS` stays | **PROPOSED** |
| `announce-mcp-to-ui-proposed.puml` | ADR-0036 between burl-mcp and burl-ui: derived discovery, an advisory announcement, the staleness drop, and the poll surviving underneath | **PROPOSED** |
| `announce-ui-peers-proposed.puml` | ADR-0036 with several burl-ui peers on one `.burl`: every UI listens and announces, the socket directory keyed by listener, stale entries cleaned by whoever fails to connect | **PROPOSED** |

## Observed and proposed are not the same kind of document

Three of these draw designs that **do not exist**. ADR-0035 and
ADR-0036 were both written on 2026-09-05 and both say *Proposed —
nothing is built*, and a reader who finds an undated sequence diagram
of a message bus will reasonably believe there is one. So each of those
three carries the word PROPOSED in its filename, its `title`, its
`header`, and a comment at the top naming the ADR and what part of the
picture is real today.

The first one is the opposite and is marked the opposite way: it is a
record of a live run against note 53 in the repo's own `burl.burl`, and
its hashes, its `conflicts` counts and its outcomes were read off that
run rather than reasoned about. Where it draws something that did *not*
happen — a write with no `base`, ticket
[#338](https://todo.sr.ht/~ninjapanzer/burl/338)'s proposed gutter —
the section header says NOT RUN.

## Why here, and why nothing renders them

`docs/diagrams/` is the other convention and was the obvious home. It
is not the right one: that directory is `.drawio` sources paired with
exported `.svg`, with `manifest.tsv` hashing **both sides of every
pair** so an edited source with a forgotten export fails a build
([#228](https://todo.sr.ht/~ninjapanzer/burl/228)). Its own README says
so, `just diagrams` iterates `*.drawio`, and `manifest.sh` builds its
pair list the same way. A `.puml` dropped in there is a file that
directory's two entry points both walk straight past — the manifest
would not hash it, `just diagrams` would not export it, and
`checks.burl-diagrams-manifest` would report green over a file nothing
had looked at. That is not drift, it is a hole shaped exactly like the
one #228 exists to close.

`docs/design/c4/` is the convention these actually belong to: four
`.puml` files, PlantUML source, no pipeline. These are sequence
diagrams rather than C4 models, so they are a sibling directory rather
than four more files in that one, but the format and the
source-only-ness are the same choice already made there.

**Nothing renders them, on purpose.** A committed SVG is a second
artefact that can disagree with its source, which is why #228 had to be
written; a source with no export cannot drift from anything. Nothing in
the tree embeds these — the README's reintegration section embeds the
`docs/diagrams/` SVGs and this directory is not part of that — so an
export would exist only to be kept in sync. And three of the four draw
a design that is expected to change as it is built, where doubling the
cost of every edit buys nothing.

The cost of the alternative was measured rather than guessed:
`nixpkgs#plantuml` closes over **930.6 MiB** (`nix path-info -S`), a
JRE and graphviz, for four text files that no build reads. Adding it to
`nix flake check` would put that on every check run in every worktree.

That is a decision, not a prohibition. If these ever get embedded in a
README the calculus changes, and the answer then is the `docs/diagrams/`
one — export, hash both sides, fail on drift — not a rendered file
committed on trust.

## Rendering one by hand

They render with stock PlantUML and use no `!include`, so no stdlib
fetch and no network:

    nix shell nixpkgs#plantuml -c plantuml -tsvg -o /tmp/seq docs/design/sequences/*.puml

`plantuml -checkonly` parses without writing anything, which is the
cheap thing to run after an edit. Both were run against all four before
they were committed. Read the exit status off the command itself and
never off a pipe — the same rule as everything in the root `justfile`,
and the reason is [#233](https://todo.sr.ht/~ninjapanzer/burl/233).
