# 13. State diagrams: plain states and transitions

Source: PlantUML `1.2026.8 / 149874a`, run as `plantuml-1.2026.8.jar`
(sha256 `5e1ecfa8…c462`) in file mode with `-tsvg`, under the nix oracle's
`openjdk-21.0.12+8` and `fonts.conf`, with `GRAPHVIZ_DOT` set to the
flake lock's Graphviz 15.1.0 through a logging shim, offline
(`unshare -rn`), through `~/.claude/burl-heavyslot.sh`. The Java is read
at `149874a` of plantuml/plantuml (tag `v1.2026.8`). Measured 2026-11-17
by lane-pumlstate for plan 1355's slice S1, against master `94aa5612`.
The census and layout reading behind it are plan 1355's NOTE 1368.

**Scope.** States, the start and end `[*]`, and transitions written `-->`,
`->`, `--->` or `<--`, with or without a plain label. Everything else a
state diagram may hold is refused by name (S2); plan 1355 slices it.

**Two instruments, one trap.** With no `dot` to run, 1.2026.8 does not
fail: it lays a state or description page out with Smetana and exits 0
(T7). Every oracle run for this area has `GRAPHVIZ_DOT` set and a control
showing a `!pragma layout smetana` twin draws differently.

## Grammar

```
G1  state      = a block whose sequence parse refuses, at its dispatch's
                 catch-all, a line holding `[*]` or `[H]`/`[H*]`, or a
                 line beginning `state` ;
G2  declare    = "state" ( NAME | '"' LABEL '"' "as" NAME
                         | NAME "as" '"' LABEL '"' | '"' LABEL '"' ) ;
G3  transition = END ( "-"+ ">" | "<" "-"+ ) END [ ":" LABEL ] ;
    END        = NAME | "[*]" ;   NAME = letters, digits and "_"
```

**G1.** Factories are tried in the order sequence, class, legacy activity,
description, state, and the first that accepts every line wins
(`PSystemBuilder.java:133-140 @ 149874a`). Measured against the jar's own
`data-diagram-type` over pop25013 (25,013 sources), the jar repository's
366 `@startuml` blocks and the 45 plantuml.com/state-diagram examples,
G1 takes 89 of the 90 STATE sources and no CLASS, DESCRIPTION or SEQUENCE
source. The 90th is a lone `|||`. A reading of the Java said the class
factory takes `state X` with `X --> Y`; the jar draws that as STATE
(measured), and `state X` beside `class Z` as an error page. The
description hand-over (12 G1) is tried first. Examples: `the hand-off to
the state subset`.

**G2.** `state "alias2"` names the state by its label (w34). A state
declared after a transition names it is still created first (T1).

**G3.** `B <-- A` is A's transition to B, laid out `LEFT`: an inverted
edge of length 1, whatever its dashes (w42's dot input; s1-reverse,
s1-reverse-long). `->` is length 1, `minlen=0`; `-->` length 2; `--->`
length 3. `[*]` on the left is the start, on the right the end.

## The .dot text

**T1. Entity order.** The factory reads every line three times
(`StateDiagramFactory`, read at 149874a): `state` lines create states on
the first pass, transitions on the second. So the declared states come
first, then the others in the order transitions first name them, the left
end before the right. Ids follow that order from 6; each transition takes
4, in Svek's link order (12 S23). s1-declared-late.

**T2. Shapes.** A state is `shape=rect,style=rounded`, the start and end
`shape=circle`, 20 and 22 wide (`SvekNode`; captured). The header, the
`minlen=0` edges first, the inverted edges' start nodes ahead of the rest
and the fixed-size label table are the description bridge's (12 T2,
T13-T15). Every edge writes `arrowtail=none,arrowhead=none`:
`LinkType.getSpecificDecorationSvek` returns that at once under
`LinkStrategy.SIMPLEST` (`LinkType.java:165-166 @ 149874a`), before the
`arrowsize` a reading had reported. None of the corpus's captures holds an
`arrowsize`. Example: `a state diagram's .dot text` (11 fixtures).

**T3. A state's size.** Its name at SansSerif 14, plus 20 each way, at
least 50 by 50 (`EntityImageState`: MARGIN 5, MARGIN_LINE 5). `State1` is
41.552 wide, so its box is 61.552 by 50.

**T4. A label's size.** One line at 13, 1 of margin each side; dot gets
the size truncated ("next step": 56.563 + 2, so `WIDTH="58"`; 17.706 + 2,
`HEIGHT="19"`). A label wide enough to raise `nodesep` on a one-dash
transition, or tall enough to raise `ranksep`, is refused as the
description subset refuses it (12, G3's separation refusals).

## The page

**T5. Placement.** Dot's answer is flipped and shifted so the drawing's
least corner is at 6, 6, and the page is the extent plus 15, plus 5 and 1,
as a description page's (12 S9, S16). Extents: a state's rect from 1 above
and left to 1 short of its far corner, **and the line under its name by
its ends, the far one at x + w** (a page whose rightmost thing is a state
is 1 wider than the rect alone gives: log_basic, state_01, c0878); a
circle from its corner to 1 short; a path by its points; a head 10 wider
each way; a label's text to 1 past its end.

**T6. What is drawn.** A state: a rect of radius 12.5, `#F1F1F1`, border
`#181818` 0.5; a full-width line 5 + the name's height + 5 down; the name
centred, its baseline 5 + ascent down. The start: a circle of radius 10
filled `#222`. The end: a circle of radius 11, unfilled, round one of 6
filled, both stroked `#222` 1. A transition: dot's path, cut 5 at its head
(its last control point and its end moved back along the end tangent),
stroked `#181818` 1; its head the polygon tip, wing, notch, wing, tip, the
wings 9 back and 4 either side, the notch 5 back. On an inverted edge the
head is at the path's start, and the path is drawn as dot runs it, its
start and first control point cut instead (w42). A label at 13, `#000`,
at its table's corner plus the margin.

**T7. No dot is not an error.** 1.2026.8 with no `dot` reachable and no
`GRAPHVIZ_DOT` draws w41 as a STATE page, exit 0, byte for byte its
`!pragma layout smetana` page (apart from `data-source-line`), and unlike
its dot page. Measured 2026-11-17; it made `box-oracle-cmp`, `judge.sh`
and `box-judge` compare Smetana layouts for dot-laid kinds until each
was given the pinned dot.

## Refusals

**S1. What S1 draws.** The 10 corpus sources plan 1355 names draw EQ
under svg-judge against 1.2026.8 with dot (w41, w42, scxml state1, svg/id
state_01, the three `!log` samples and pop25013's three).

**S2. Everything else, by name.** "… in a state diagram": a composite
state, a stereotype `<<x>>` on a state, a colour or a line style on a
state, a state's description (either form), a state name with a dot,
`hide …` whole, `skinparam`, `!pragma layout X`, a transition written with
a direction, a style or another head, a transition from a state to
itself, from `[*]` to `[*]`, into the start or out of the end, a note,
concurrent regions, the end of a composite state, and creole or an escape
in a name or a label (`\`, `~`, `"`, `**`, `//`, `__`, `--`, `==`, `^^`,
`<`, `>`, `[[`, `]]`, a leading `|`, a tab). A lone `[`, `]`, `+`, `=`,
`|` or `_` is not refused here; `|` and `_` are refused by the creole
reader at the page. Examples: `what the state subset refuses by name`.

## S2: a state's description lines

Measured 2026-11-17 by lane-pumlstate for plan 1355's S2, against master
`3abd83ac`, with the same oracle and `GRAPHVIZ_DOT`. burl-coordinator's
ruling (2026-11-17) took monospace `""…""` out to its own slice, S2M.

**G4.** `X : text` and `state X … : text` add a description line to X.
`X : text` creates X on the first pass, as a `state` line does
(`CommandAddField`; w01 numbers State1 `sh0006`, ahead of the `[*]` its
first transition names). `hide empty description`, exactly, is read; any
other `hide` or `show` line is refused whole.

**T8. A state with a body.** Its name and its lines merged top to bottom,
plus 20 each way, at least 50 by 50 (`name.mergeTB(fields)`; w01: 136.037 +
20 by 19.068 + 2 × 19.068 + 20). Each `X : text` is split at `\n`; a blank
line is as tall as a line of text. The lines sit left, 5 in, the first
baseline 5 under the name's line plus its ascent; each next line one line
lower. The line under the name is drawn as in T6.

**T9. A blank line** is written as a no-break space, `<text>&#160;</text>`,
with no `textLength` (state_monoline 02).

**T10. `hide empty description`.** A state with no body is
`EntityImageStateEmptyDescription`: its name plus 10 each way, at least 50
by 40, the name centred both ways, and no line, so no line in its extent
(w02's State2: 51.552 by 40). A state with a body is drawn as in T8.

**T11. Creole in a body.** `**bold**` is drawn bold; a line continued with
a trailing `\` joins the next source line (the shared frame's joining);
leading blanks move the line's text right by their width (state_monoline
03's `  printf(…)` at x + 5 + 7.28). A lone `"` is plain: only a `""` pair
is creole, and that is S2M.

**S3. Refused in a body, by name.** Monospace `""…""` (S2M), an escape
other than `\n` (a tab `\t`, `\l`, `\r`), an empty description line, and
what the shared creole reader refuses (`DiagramChecks::CREOLE` less a lone
`"`: a lone `|`, `_`, `#`, `^`, `~`, `<`, `>`, `*`, `[`, `]` among them).
Examples: `what the state subset refuses by name`; pages s2-*.
*Superseded 2026-11-17 by S2M below:* monospace is drawn, in a body, a
transition's label and a note; the rest of S3 stands.

## S2M: monospace creole

Measured 2026-11-17 by lane-pumls2m for plan 1355's S2M, on PlantUML
1.2026.10 (a00eddaf) with the lock's Graphviz 15.1.0, against master
`298f8dd9`. The run itself is the shared creole reader's (11 S24).

**T11a. A monospace run in a state's text.** A description line, a
transition's label and a note read `""…""` as 11 S24 says, and draw the
run in `monospace`. A line is as tall as its runs: a line of monospace
alone is 16.297 at 14 points in a body (w34's alias1, 19.068 + 16.297 + 20
= 55.365 tall) and 15.133 at 13 in a label, whose dot table is that much
shorter (s2m-label-lines). In w34's alias2 line the run is on 56.834 and
the trailing plain `"` on 56.034, the line's bottom on 60.136. A `""`
split by `\n` is two unclosed pairs, drawn as written (s2m-open-break).
Fixtures: s2m-*, with their `.dot`.

A transition's label draws a lone `"` (S9), inside a run or out of one:
`""a"b""`, `""x""y"`, `""a"""` and `say "hi" ""now""` draw EQ
(s2m-label-quote, s2m-label-quote-after, s2m-label-quote-closing,
s2m-label-plain-quotes). A run is unwrapped before a lone `"` is looked
for, so the `"` that `""a"""` leaves after its run is lone too. A label on
a start's transition draws a run as well (s2m-start-label).

**S3a. Refused, by name.** A `"` left inside a run in a note, as any `"`
there is ("creole or an escape in a note"); a `""` that does not close
a run in a transition's label (`: ""`, `: a""b`, unmeasured), as
"creole or an escape in a transition's label". A state's name keeps its
own refusal.

## S3: composites laid out by their own dot run

Measured 2026-11-17 by lane-pumlstate for plan 1355's S3, against master
`e7ec96e8`, with the same oracle and `GRAPHVIZ_DOT`; the jar gate (1.2026.8
against 1.2026.9 on scxml state2, svg/id state_02 and state_04, with a
smetana twin) read EQ 4 of 4.

**G5.** `state X {` in any of G2's forms opens a composite; the lines to its
`}` (or `end state`) are declared in it. A state a transition first names
inside the block is created in it, and `[*]` inside it is that composite's
own start or end. An unclosed composite and a `}` with none open are
refused by name; so is a composite written with a stereotype or a colour,
by what it carries.

**T12. One run per composite.** Before any dot text, 1.2026.8 takes each
composite whose transitions all have both ends among its own children
(`Entity.isAutarkic`; `CucaDiagramSimplifierState`, read at 149874a), lays
it out in its own dot run, deepest first, and hands it to its parent's run
as one rounded node. An inner run writes no `nodesep` or `ranksep`, and
numbers its ids from 6 again. Example: `a state diagram's .dot text`,
every run in the jar's order (s3-nested: three).

**T13. The frame** (`InnerStateAutonom`, `RoundedContainer`): the widest of
the name and the inner drawing, plus 20; the name's height, the inner
drawing's, plus 20 (svg/id state_02: 66 by 65 inside, 86 by 104.068). The
inner drawing is a run's extent plus 15 once its least corner is at 6, 6,
as the page's is, and is drawn at 5 in, 5 under the line. Drawn: the
name's band filled `#F1F1F1` with rounded top corners, the outline
unfilled, the line under the name, the name centred.

**T14.** A composite with nothing in it is a plain state (s3-empty). A label
inside a composite is not checked against the separations, since an inner
run writes none.

**S4. Refused, by name.** A transition with its ends in different
composites, or between a composite and its own child, makes 1.2026.8 lay
the composite out as a dot cluster: "a composite state laid out as a
cluster", until S4. A description on a composite is refused. A lone `_` in
a state's text is no longer refused (only `__` underlines): scxml state2's
`count_val := 0` and plan 1355's `Data_1` draw EQ.

## S4: composites laid out as dot clusters

Measured 2026-11-17 by lane-pumlstate for plan 1355's S4, against master
`ec2bfefb`, with the same oracle and `GRAPHVIZ_DOT`; the jar gate on svg/id
state_03 and state_05, w04, w05 and w37 with a smetana twin read EQ 6 of 6.

**G6. Dotted names.** `state A.X`, `state A.Y.Z` declare the last name in
the composites before it, creating each that is new. 1.2026.8 creates the
leaf first, then any new composite on its path, innermost first (svg/id
state_05's ids). A name already in another composite is refused by name.

**T15. Entity numbers.** One counter over entities and transitions in
creation order: the first pass numbers what it declares; the second
numbers each transition's new ends, left then right, then the transition.
The number names a cluster's point, `zaent0002` (state_05: x 1, A 2, foo 3,
y 4, z 5, B 6, the start 7, the end 10).

**T16. Which composites are clusters.** A composite that some transition
crosses, with exactly one end inside it, is a dot cluster in the run of its
nearest ancestor with a run of its own, or the page's; every other filled
composite keeps its own run (T12). A run's ids are C4's: each cluster takes
4, then its members, then its nested clusters, depth first; then the run's
other entities (12 T13). A cluster's title table is its name's width (or
its description's, if wider) by its name's height plus the description's
and 5, less 5, truncated.

**T17. A transition ending on a cluster.** Dot gets the cluster's point,
`zaent<number> [shape=point,width=.01,label=""]`, inside `a` and `i`
wrapper subgraphs round the p0/p1 pair. The path dot returns is clipped
where it enters or leaves the cluster's frame (`DotPath.simulateCompound`):
the piece crossing the frame is halved 8 times, de Casteljau at one half,
keeping each half whose end is outside. A frame contains a point on its
least sides and not its greatest. The head and its 5 cut then apply as
T6. A `<--` transition to or from a cluster is refused by name.

**T18. A cluster's drawing** (`Cluster.drawUState`): dot's frame, the
name's band filled with rounded top corners down to the name's line, the
outline unfilled at radius 12.5, the line under the name, and the name
centred across the frame at its title table's height (svg/id state_03:
117 by 120, the line 24.068 down). A description adds a band filled and
stroked `#F1F1F1` 1 wide, its lines' height plus 5, a second line under
it, and its lines at 5 in from 2.5 under the first line (w37). The frame's
extent is a rect's and its lines'.

**S5.** A description on a composite with its own run is refused by name.

**G6, measured further** (burl-support's break pass on aa0a28f3). A dotted
path's head that already exists stays where it is, wherever the line is
written: `state A {` / `state A.X` / `}` draws as `state A { state X }`. A
dotted path through a name already declared as a plain state, `state A.B`
then `state A.B.C`, fails in 1.2026.8 (`Entity.checkGroup`,
UnsupportedOperationException, exit 200), and is refused by name: "a plain
state B made a composite state by a dotted name". A name a transition
first names, or the reverse order `state A.B.C` then `state A.B`, draws.

**G6, narrowed** (burl-support's re-pass on 19e550e4, eleven probes). An
existing head is used only where the line can see it: a child of the
composite the line is written in, or a state at the top level. Anywhere
else 1.2026.8 makes a second state of that name in the current composite
(`state O { state A { … } }` then `state A.Y` draws two A's). One name
cannot hold two states here, so that is refused, "a state A in two
composite states". The rule is inferred from the measurements, not read
in the Java.

## S5: arrow forms

Measured 2026-11-17 by lane-pumlstate for plan 1355's S5, against master
`b14fc0f0`, with the same oracle and `GRAPHVIZ_DOT`; the jar gate on w18,
w19 and w20 with a smetana twin read EQ 4 of 4, and the five s5 fixtures
are byte-identical under 1.2026.9 (minus plantuml-src, the version and
the transition timestamps).

**G7. An arrow** is `x?`, dashes, an optional direction (`up`, `down`,
`left`, `right`, or `u`, `d`, `l`, `r`), an optional `[style]`, an
optional second direction place, more dashes, `>`, and an optional `o`;
or `<` and dashes. One direction at most. A style is a comma list of
`#colour`, `dashed`, `dotted`, `bold` and `hidden`; anything else
(`node` among them) is refused by name. A hidden transition takes no
label and no head style.

**T19. Dot.** A direction is the description subset's (12 T15): `up` and
`left` invert the edge, `left` and `right` have length 1, otherwise the
length is the dashes. Styles and heads change nothing in the `.dot` text;
a hidden transition is an ordinary edge, routed and never drawn, its path
still counted in the extent (w18, w19, w20's captures).

**T20. Paint** (w19): the colour on the path, the head's fill and its
stroke; `bold` 2 wide on both; `dashed` 7,7 and `dotted` 1,3 on the path
only.

**T21. Heads** (`ExtremityCircleCross`, `ExtremityArrowAndCircle`, read at
149874a; w20 against dot's own paths). The arrow's tip is on dot's end and
the path is pulled back 5 (T6). `x` draws a white circle of radius 7,
stroked 1.5, centred on the source end, with two lines 1 wide from 45
degrees round it to the opposite point, and pulls that end and its first
control point 8 forward. `o` draws the arrow with its tip 5 short of dot's
end and a white ring of radius 5, stroked 1.5, centred on the end, and
pulls the path back 8. 1.2026.8 writes, per transition: the path, the
circle-cross, the arrowhead, the ring. A styled transition with an `x` or
`o` head is refused, unmeasured.

**T22. Labels** take a lone `>` and `<U+XXXX>` (as one character), both
measured as drawn (w20's `->`, `<U+0020>->o`).

**T20, T21, measured further** (burl-support's break pass on 3060c3c4).
The last colour written wins, and so does the last of `dashed` and
`dotted` (`-[#red,#blue]->` draws blue). A decoration at a dot path's
start (a forward edge's circle-cross, an inverted edge's arrowhead) moves
it as `DotPath.moveStartPoint` does: a pull at least as long as the first
of several curves' chord drops that curve and moves the next one's start
to where the first's would have gone, and its first control point by the
same remainder. An end never drops a curve (`moveEndPoint`). A surrogate
code point, `<U+D800>` to `<U+DFFF>`, is refused by name in a name, a label
or a description.

## S6: pseudo-states, self-transitions, labels

Measured 2026-11-17 by lane-pumlstate for plan 1355's S6, against master
`0ec6bbdc`, with the same oracle and `GRAPHVIZ_DOT`. The jar gate on w07,
w08, w11-w14 and nonreg group2783 composite_with_usymbol, with a smetana
twin of w08, read EQ 8 of 8 against 1.2026.9 and against 1.2026.10. The five
s6 fixtures are byte-identical under both (minus plantuml-src, the version
and the transition timestamps).

**G8. Stereotypes.** `state X <<s>>`, in any of `state`'s forms, makes X a
pseudo-state by `s` lower-cased (`Stereogroup.getLeafType`, read at
149874a): `choice`; `fork` and `join`; `start`; `end`; `history`;
`history*`. `<<sdlreceive>>`, as written, makes a frame
(`GeneralImageBuilder`). Any other stereotype is refused by name, and so
is any of these on a state declared before, a description line on one,
and an `<<sdlreceive>>` under `hide empty description` (all unmeasured). On
a composite, `<<choice>>` changes nothing and is not drawn (group2783);
other stereotypes there are refused, unmeasured.

**G9. History.** `[H]` and `[H*]` at a transition's end are the history and
deep history of the composite the line is in, or the top level's, one of
each per composite (`getHistorical`, `getDeepHistory`); `X[H]` and `X[H*]`
are X's, written at the top level with X a composite by then. Inside a
composite 1.2026.8 resolves `X` there and, inside X itself, makes a second X
(probe t19, measured): refused by name. A history is numbered where its
transition first names it, as any end is.

**T23. Shapes** (w14's capture; drawn as `EntityImageBranch`,
`EntityImageSynchroBar`, `EntityImagePseudoState`, `EntityImageState2` with
`USymbolFrame`). None draws its label (w13: `s1 as "Start 1"` is a start).

| kind | dot | size | drawn |
|---|---|---|---|
| choice | `shape=diamond` | 24 by 24 | polygon from the top, F1F1F1, stroke #181818 0.5 |
| fork, join | `shape=rect` | 80 by 8 | rect filled #555, `stroke:none` |
| start, end | `shape=circle` | 20, 22 | as `[*]` |
| history | `shape=circle` | 22 | circle F1F1F1, stroke 0.5; `H` or `H*` at 14, centred as an empty state's name |
| sdlreceive | `shape=rect` (not rounded) | label + 12 + 40 by 19.068 + 30 | rounded rect 12.5; frame tab at a third of the width, 12 down, cut 7; label 21 in, 20 down |

A choice's diamond reads back from dot as a rect's polygon does. Extents
(`LimitFinder`): the diamond 10 wider each way; the bar as a rect; a
history's circle and its text, whose box reaches 1.136 above the circle
(w13: the composite 1 taller).

**T24. Self-transitions** (w07; `SvekEdge`, read). A transition from a state
to itself is an ordinary dot edge, its label's margin 6 where others' is 1
(`addVisibilityModifier`): the table 10 wider and taller, the text 6 in.
Every label counts in the extent by its whole margined block
(`TextBlockMarged` draws a `UEmpty`), which only a self-transition's
reaches past its text. A transition from a cluster to itself is drawn moved
right by the frame's width less the path's start's distance from its left
(`isAutoLinkOfAGroup`): `LimitFinder` takes that with both in dot's place,
and the page draws it with the frame already shifted, so `dx` further (w07:
56.44; probe t11, its page 7 narrower than the drawn label reaches).

**T25. Labels** take `\n` (each line centred in the block, as a description
link label's; an empty line refused) and a `<` followed by a space, `=` or a
digit (w11's `[Id <= 10]`).

**T24, T25, measured further** (burl-support's break pass on eb2653e2, 73
probes). A path counts in the extent as drawn, its ends pulled by their
decorations, not as dot gave it: an unlabelled loop on a round node pulls
a control point past dot's (`H --> H`, 3 taller). A cluster's
self-transition is moved by its start as the circle-cross has pulled it
(`S x--> S`: 5.365 less). A `<` or `>` at either end of a label's second or
later line is refused: 1.2026.8 draws `< ` there as a triangle.

## S7: notes

Measured 2026-11-17 by lane-pumlstate for plan 1355's S7, against master
`325290cb`, with the same oracle and `GRAPHVIZ_DOT`. The jar gate on w21-w25
and scxml state5, with a smetana twin of w21, read EQ 7 of 7 against
1.2026.10. The five s7 fixtures are byte-identical under 1.2026.10 (minus
plantuml-src, the version and the transition timestamps).

**G10. Notes.** `note left|right|top|bottom of X : text` and the same
opening a block to `end note`; `note "text" as N` and `note as N` … `end
note`; `note on link : text` and its block. A block's lines lose their
shared indent and keep their tails (`BlocLines.removeEmptyColumns`; w24's
trailing space is measured). A note on a state is made in the third pass
(`ParserPass.THREE`), after every transition: it takes its name's number
(`GMN` and the counter), its own and its link's (w21, w22). A floating note
is numbered where it is written. A note on a link belongs to the last
transition written so far (`getLastLink`, the second pass). Refused by name:
a note's position other than `of X`, on an unknown state (an error page on
the jar), on a note, on a composite laid out as a cluster, a transition to
or from a note, creole or an empty line in a note, a positioned note on a
link, a note on a labelled transition, and a second note on one.

**T26. A note on a state** (`EntityImageNote`, `Opale`, read at 149874a). Its
node is a plain rect, the text plus 6 and 15 across and 5 above and below,
at 13 pt. Its link is dashed, from the note for left and top, to it for
right and bottom, length 1 for left and right, 2 for top and bottom; dot
routes it and it is never drawn. The note's outline points along it
instead: the path is read from its end nearer the note's centre, the side
is the one that end is nearest (left, right, up, down on a tie), and the
outline is `Opale`'s for that side with a corner of 0, each corner written
as an arc of radius 0 to itself; the pointer's base 8 wide, clamped as
`Opale` clamps it, its tip on the path's far end. Fill #FEFFDD, stroke
#181818 0.5, the fold stroked alike; text 6 in, 5 down. The extent is the
outline's least and greatest point.

**T27. A floating note** draws `getPolygonNormal` with no arcs, its fold
stroked 1 (`drawNormal` draws it with the note's stroke unset).

**T28. A note on a link** (`EntityImageNoteLink`, the sequence diagram's
note component) is the transition's label, merged with the empty label and
not margined: 5 of padding each way around the note, so dot's table is the
note plus 10 (w24: 208 by 37). Its outline is at the table's corner plus 5,
its width and height truncated (`ComponentRoseNote`: 198 by 27 for 198.6 by
27.7), the fold stroked 0.5 as the outline is. No `UEmpty` counts in the
extent: the outline does (w24: the page 310, not 315).

**T26, measured further** (burl-support's break pass on a578114f). A note's
link is its pointer only when dot routes it as one curve
(`SvekEdge.isOpalisable`: at most one Bézier). Two notes on one side of a
state route the second's link round the first: that link is drawn, dashed
7,7, 1 wide, with no head, and counts in the extent, and its note draws the
plain outline with its fold stroked 1. A tab in a note is refused by its
own name.

## S8: concurrent regions

Measured 2026-11-17 by lane-pumlstate for plan 1355's S8, against master
`bc6c0bee` and the 1.2026.10 oracle, with `GRAPHVIZ_DOT`. The jar gate on w09
and w10, with a smetana twin of w09, read EQ 3 of 3 between 1.2026.8 and
1.2026.10.

**G11. Regions.** A line of two or more `-` or `|` in a composite
(`CommandConcurrentState`, every pass) closes the region open there, if any,
and opens a new one (`StateDiagram.concurrentState`: a `CONC` group, named
from a second counter). What the composite holds before its first separator
is its own first part. A `}` in a region closes the region and the
composite (`endGroup`). The composite takes the separator's direction.
Refused by name, unmeasured: a separator outside a composite, `-` and `|`
in one composite, nothing before the first separator, an empty region, a
transition across regions, a note in a region, regions in a composite laid
out as a cluster, and regions in a page with any cluster (the jar numbers
more entities for regions than this subset accounts for, so a cluster's
point name would be unknown).

**T29. Layout** (`GroupMakerState.getImage`, `ConcurrentStates`, read at
149874a; w09, w10). The composite's own part and each region are laid out
by a dot run of their own, as an autarkic composite's inside is: no
separations, ids from 6. The regions, deeper, run first, then the
composite's own part (w09's capture), then the run that holds the
composite as one node. The parts are placed with no gap, stacked for `-`
and side by side for `|`: as wide as the widest and as tall as all
together, or the other way about. That is the composite's inside, framed as
S3 frames one.

**T30. Separators.** After each part but the last, a line in the border
colour, 1.5 wide, dashed 8 on and 10 off, from the parts' origin: across for
`-`, the parts' width plus 8; down for `|`, their height plus 8. A `|`
composite's separators end 3 below its frame, and count in the extent there
(w10: the page 4 taller than the frame alone gives).

## S9: entry and exit points, pins and expansion nodes

Measured 2026-11-17 by lane-pumlstate for plan 1355's S9, against master
`f17fb527` and the 1.2026.10 oracle, with `GRAPHVIZ_DOT`. The jar gate on
w15-w17 and scxml state3 and state4, with a smetana twin of w15, read EQ 6
of 6 between 1.2026.8 and 1.2026.10. Read at a00edda (1.2026.10).

**G12. Ports.** A state stereotyped `<<entryPoint>>`, `<<exitPoint>>`,
`<<inputPin>>`, `<<outputPin>>`, `<<expansionInput>>` or
`<<expansionOutput>>`, in any case (`EntityPosition.fromStereotype`), is a
port of the composite it is declared in. A composite with a port is laid
out as a cluster, crossed or not (scxml state4). A lone `"` in a
transition's label is drawn as written (scxml state3's `"!"`); `""` is
still refused. Refused by name, unmeasured: a port outside a composite or
in a concurrent region, a description line on a port, a note on a port, a
transition to or from the composite itself (`setProjectionCluster`), and a
transition between two ports of one composite
(`hasTwoEntryPointsSameContainer`).

**T31. The cluster** (`ClusterDotString`, w15's and scxml state3's
captures). No protection clusters. After the cluster's style, its inputs
(entry points, input pins, expansion inputs) as `{rank=source;…}` and their
nodes, then its outputs as `{rank=sink;…}` and theirs, each followed by an
empty line; then a nested cluster `ee` labelled with the title table, which
holds the other members and nested clusters. When no member of its own is
written there, a placeholder point `za` plus the composite's entity number
closes it.

**T32. The port's node** (`SvekNode`, `EntityPosition.getDimension`). A
pin is a plain rect 12 by 12, an expansion node 48 by 12. An entry or exit
point is a rect 12 by 12, unless its label at 14 is wider than 40 (as an
integer): then a plaintext table whose middle cell, the port `P`, is 12 by
12, between two rows as wide as the label less 40, at least 10. A
transition to or from an entry or exit point names `:P`, table or not.

**T33. The frame** (`Cluster.manageEntryExitPoint`, `FrontierCalculator`).
The union of the cluster's normal members and nested frames, stretched to
each port's centre. A side no port centre lies on goes back to the frame it
had. A side is pushed out 18 when a port on a side across it lies within 18
of it, except a top or bottom push where a port sits in that corner. Then
at least the title's width plus 10 wide, centred, not left of the frame it
had. The title is centred, 5 under the top. Each drawing of the cluster
redraws the frame from the one the last left, a parent before its children:
the extent is measured after one pass and the page drawn after a second.

**T34. The symbol** (`EntityImageStateBorder`, `EntityPosition.drawSymbol`).
Stroked 1.5 in the border colour, filled with the state's fill: a circle 12
across for an entry point; for an exit point the circle and a cross of two
lines 5.5 from the point 6.5 in, at 45 and 135 degrees; a square 12 for a
pin; a strip of 4 cells of 12 for an expansion node. The label at 14,
centred on the symbol, above it when the node's top is above the frame's
centre, else 12 below the node's top. The extent counts the label as a
text, to its width past its start (scxml state3: the page's right edge).

## S10: inline colours and border style

Measured 2026-11-17 by lane-pumlstate for plan 1355's S10, against master
`37343b31` and the 1.2026.10 oracle, with `GRAPHVIZ_DOT`. The jar gate on
w26 and w31-w33, with a smetana twin of w31, read EQ 5 of 5 between
1.2026.8 and 1.2026.10.

**G13. Colours.** After a `state` line's name and stereotype, before its
`: text` (`CommandCreateState`, `ColorParser`): `#back;key:value;…` or a
bare `#colour`, then the legacy `##[dotted|dashed|bold]colour`. The colours
are read as `Colors` reads them: lower-cased, `#` dropped, split at `;`. A
bare token is the background, which may be a gradient of two colours
joined by `-`, `|`, `/` or `\`. `back:`, `line:` and `text:` name a colour
by their key. The border style is the first of `line.dashed`,
`line.dotted` and `line.bold` written anywhere. The legacy form sets the
border colour and style after. Each declaration sets a state's colours
afresh, so one with none clears them. Refused by name, unmeasured: a
colour on a pseudo-state, `header:` and `shadowing:`, an unknown or
transparent colour, a gradient in `line:` or `text:`, and a coloured
state under `hide empty description`, and a composite whose spec begins
with a `key:` pair (an error in 1.2026.10, "No such color").

**T35. A state** (w33, w31). The box is filled with the background. The
box and the line under the name are stroked in the border colour: 2 wide
for bold, 1 wide dashed 7 on 7 off for dashed, 1 wide 1 on 3 off for
dotted, else 0.5. The name is drawn in the text colour; the description
keeps the default ink.

**T36. A composite** (`RoundedContainer`; w26, w31). In its own run or as
a cluster, the name's band is filled with the background, and the body
under it too, only when a background is given (the default body is
transparent). The outline and the line under the name take the border.
The name keeps the default ink whatever `text:` says. A coloured body is a
path, and counts in the extent to its far edge, 1 past the outline (w26:
two such, the page 2 taller).

**T37. Gradients** (`SvgGraphics.createSvgGradient`). A gradient fill is
`url(#id)`, its `linearGradient` written in the page's `<defs>`: across
for `|`, down for `-`, bottom-left to top-right for `\`, top-left to
bottom-right for `/`. Stops are the two colours, shortened to three
digits where they can be. The id is `g`, the block's seed in base 36, and
a number, one per distinct pair and direction, in the order first drawn.
The seed (`UmlSource.seed`) hashes the block's lines as the preprocessor
hands them on (comments, `!` directives and a BOM gone, variables
substituted; tabs, blank lines and trailing spaces kept), from its last `@start` line before its first `@end` line
through that one: 1125899906842597, then per line 31 times it plus the
line's `String.hashCode`, then 31 times that plus 10, in 64-bit
arithmetic. A gradient band or body is also stroked in its gradient, 1
wide.

## S12a: `<style>`, the reader and the plain state forms

Measured 2026-11-17 by lane-pumls12 for plan 1355's S12a, on PlantUML
1.2026.10 (a00eddaf) with the lock's Graphviz 15.1.0, against master
`079efb6a`. The reader is the shared `PlantUML::StyleSheet`; its grammar
and its matching are `RawStyleParser`, `RawSelector`, `StyleIndex` and
`Specificity`, read at a00eddaf (plan 1355's note 1456).

**G14. A `<style>` block** runs from a line that is `<style>` alone to the
next line that is `<style>` or `</style>` (s12-closed-by-style), its lines
trimmed and a line starting with `'` dropped. A one-line `<style>…</style>`
is a block when its text is letters, digits, `_`, blanks and
`-#.;:{}` only (s12-two-blocks); any other `<style` line is refused by
name. Every block of a diagram is one sheet, its declarations numbered in
order across blocks.

**T38. Matching.** A nested selector path is the set of its names and its
stereotypes; it matches an element whose query holds them all, in any
order. Between two matching declarations the one naming more stereotypes
wins, then the later one, however many names either lists
(s12-order-later, s12-order-earlier, s12-order-repeated). An unknown
selector matches nothing; so does `stateBody`, a name no query asks
(s12-statebody). A choice asks activityDiagram's diamond query: `diamond
{…}` and `activityDiagram { diamond {…} }` paint it, `stateDiagram {
diamond {…} }` does not (s12-diamond, s12-diamond-activity,
s12-diamond-statediagram; `state_style_spec.cr` pins all three).

**T39. What is drawn.** On a plain state, BackgroundColor fills the box,
LineColor and LineThickness stroke the box and the line under the name,
and FontColor inks the name and the description (s12-state-paint). On a
transition, LineColor and LineThickness stroke the path and the head,
LineColor fills the head, and FontColor inks the label (s12-arrow-paint).
On a choice, BackgroundColor fills it and LineColor and LineThickness
stroke it (s12-choice-paint, s12-w30). None moves anything: the `.dot`
text is unchanged.

**S12. Refused, by name.** Any other property a `<style>` gives an element
on the page, the page's own query included (`stateDiagram {
BackgroundColor … }` paints the page, every state and the start and end
circles); a property on a state's name or description other than
FontColor; a `<style>` beside a composite state, concurrent regions, a
port, an `<<sdlreceive>>` state, an inline transition style or an x or o
head, a note's pointer or a note on a transition; `depth(n)`, `*`,
`@media` and a stereotype selector (S12b reads stereotypes); a
transparent colour; and a sheet the jar's parser rejects (a property
outside any block, a non-number for LineThickness and the other numeric
properties).

## S11: skinparams, scale, node labels and stereotypes

Measured 2026-11-17 by lane-pumlstate for plan 1355's S11, against the
1.2026.10 oracle with `GRAPHVIZ_DOT`, on master `42480299`, then rebased
onto `2a340bc0` (after S12a and S13). The jar gate on w03, w06, w27, w28,
w43-w45 and state_monoline 01, with a smetana twin of w27, read EQ 9 of 9
between 1.2026.8 and 1.2026.10.

**G15. Skinparams.** A `skinparam` line or block is read by the shared
reader. A state page draws `tabSize`, `ranksep`,
`stateDiagramEdgeLabelStyle`, `backgroundColor`, and in `state` (block or
prefix) `BackgroundColor` (also per `<<stereotype>>`), `BorderColor`,
`FontColor`, `FontSize`, `FontStyle` (bold or plain), `FontName` (Impact
or Sansserif only), `StartColor`, `EndColor` and the `Attribute…` keys.
Any other key is refused by name. A stereotype on a plain state is read
and not drawn; `<<junction>>` and `<<SDLReceive>>` stay refused. A `\n`
breaks a plain state's name; on any other kind it is refused. Refused by
name, unmeasured: `-[node]->` with no label, two node-style labels alike
on one pair of states, `ranksep` beside a composite in its own run, and a
`state` skin beside a cluster, a pseudo-state, a port, a note or `hide
empty description`. Beside S12a and S13, also unmeasured and refused:
a `<style>` beside any skinparam or beside a label drawn as a node,
`scale` or `backgroundColor` beside a mainframe, and a `state` skin
beside a frame or a mainframe. A label drawn as a node beside a json
entity or a frame (S13b) draws as anywhere else, measured in S12b
(s12b-node-json, s12b-node-json-up, s12b-node-frame,
s12b-node-frame-nested).

**T40. Scale** (`OutputScale`, as a sequence page). The whole page is
multiplied by the factor. A `width` or `height` scale divides by the page
before its last pixel (w03: 350 over 605.33, the canvas 606).

**T41. Tabs.** In a state's description a tab, written `\t` or as itself,
sends what follows to the next stop, every 8 spaces of the line's font
from the line's start, each run its own text. `tabSize` moves nothing (1,
2, 4 and unset draw alike).

**T42. Names broken by `\n`** (w06). The lines are left-aligned in a block
centred on the box, one line height apart; the line under the name drops
by the block's height.

**T43. Node labels** (`CommandLinkStateCommon`; w43-w45). Under
`stateDiagramEdgeLabelStyle node`, or `-[node]->` on one transition, a
labelled transition's label becomes a node created after both ends, and
the transition two: source to label with no decoration, then label to
target with its own head. Both have length 2 (`minlen=1`) whatever the
direction, are inverted together for an up or left transition (and
`B <-- A`), and carry its colour and line style; a right transition's are
plain down links, so a sideways one lays out vertically (s11-node-right,
s11-node-left, s11-node-back). The node is the label's lines at 13,
centred, 4 in each way, in a rect with no fill and no stroke, corners
2.5. `ranksep` replaces the page run's separation outright
(`DotStringFactory`), so a label no longer raises it.

**T44. The `state` skin** (w27, w28). `BackgroundColor`, a stereotype's
before it, fills plain states and composites in their own run; a
composite's body is filled too. `BorderColor` strokes their outlines and
name lines, not transitions. `FontColor`, `FontSize` and bold apply to
names and descriptions alike. Each state's inline colours (S10) win over
the skin. 1.2026.10 ignores `StartColor`, `EndColor` and every
`Attribute…` key: the start and end stay `#222`, and descriptions take
the state's font. `FontName` falls back to Noto Sans for both names
accepted, so it moves no width, and is written as the `font-family` of
names and descriptions as given (`Impact`, `Sansserif`); transition labels
keep `sans-serif` (s11-fontname-impact, s11-fontname-sansserif; S11 wrote
`sans-serif` until a judge on the current svgcmp caught it, 2026-11-18).
`backgroundColor` colours the page, with a rect of it under everything,
unstroked.

## S12b: stereotype selectors and composites in `<style>`

Measured 2026-11-18 by lane-pumlstate for plan 1355's S12b, against the
1.2026.10 oracle with `GRAPHVIZ_DOT`. The jar gate on w29, w38, the three
styled group2783 sources and a smetana twin of w29 read EQ 6 of 6 between
1.2026.8 and 1.2026.10.

**G16. Stereotypes.** A stereotype on a composite state is read and,
like a plain state's, never drawn (s12b-hide-stereotype). `<<choice>>`
makes no pseudo-state of a composite (S6); a pseudo-state's or a port's
stereotype on a composite stays refused. `hide stereotype` moves nothing,
since no state draws its stereotype (group2783's hide_stereotype and
reported_case draw alike). A stereotype selector, `.x { state {…} }`, is
read, and a state asks the sheet with its own stereotype.

**T45. A plain state's paint** is asked per state, with its stereotype:
its BackgroundColor, LineColor, LineThickness and FontColor, as in T39
(s12b-stereo-plain). A rule naming more stereotypes wins over a plain one
(s12b-specificity).

**T46. A composite's paint** (w38, group2783; own run or cluster):
BackgroundColor fills the name's band and the body, two paths, as an
inline colour does (S10); LineColor strokes the outline and the name's
line; FontColor inks the title, which an inline `text:` does not
(s12b-stereo-composite, s12b-cluster-title, s12b-inner-only,
s12b-base-composite). A `body { BackgroundColor transparent }` leaves the
body unfilled and out of the extent (s12b-group2783,
s12b-cluster-desc-body).

**S12b. Refused, by name.** A body in any other colour than its band's,
or a transparent body on a plain state; LineThickness on a composite; a
`<style>` and an inline colour on one state; `skinparam
stateBackgroundColor<<s>>` on a stereotyped composite; and everything S12
refuses but a stereotype selector and a composite's paint. w29 stays
refused, as "a `<style>` BackGroundColor on the page": its page colour,
its start and end circles filled by it, `FontName Impact` written on
every text and arrow FontSize are on the Backlog.
