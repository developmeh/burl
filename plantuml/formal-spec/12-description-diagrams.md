# 12. Description diagrams: the subset C4_Context writes

Source: PlantUML `1.2026.8 / 149874a`, run as `plantuml-1.2026.8.jar`
(sha256 `5e1ecfa8…c462`) in file mode with `-tsvg`, under the nix
oracle's `openjdk-21.0.12+8` and `fonts.conf`, with `GRAPHVIZ_DOT` set to
the flake lock's Graphviz 15.1.0 through a logging shim, offline
(`unshare -rn`), through `~/.claude/burl-heavyslot.sh`. The Java is read
at `149874a` of plantuml/plantuml (tag `v1.2026.8`). Measured 2026-11-08
by lane-c4ctx for plan 1277's slice 3, against master `b647bc6d`.

**Scope.** PlantUML draws C4's Context, Container, Component, Dynamic and
Deployment views as description diagrams, laid out by Graphviz `dot`
(plan 1277, NOTEs 1279 and 1280). This area specifies the smallest of
them: `Person`, `System`, `Container`, their `_Ext` kinds, `Rel` in
C4's directions and kinds with or without a technology, `Lay_*`, the
four boundaries, `LAYOUT_LEFT_RIGHT` and `LAYOUT_TOP_DOWN`, `hide
stereotype`, the legend C4 writes, a title, the `database` and `queue` shapes, and the `person` outline, under `!include <C4/C4_Context>` or
`<C4/C4_Container>`, or `<C4/C4_Component>` (`Component`, `ComponentDb`, `ComponentQueue` and their `_Ext` kinds) (plan 1277 slices 3 and 4), or `<C4/C4_Dynamic>`,
whose numbering is the preprocessor's alone (T24). It covers how a source reaches the
description grammar, what that grammar reads, the `.dot` text 1.2026.8
hands to dot, how dot's answer becomes the page, and what is drawn.
Everything else in a description diagram is refused by name (S11).

## Grammar

```
G1  description   = a block whose sequence parse first refuses, at its
                    dispatch's catch-all, a line beginning `rectangle` ;
```
`PSystemBuilder.java:133-141, 258-286 @ 149874a`: factories are
tried in order, and the first to return a diagram that is not an error
wins (01 G7). The sequence factory has no command for `rectangle`: its
participant kinds are `participant|actor|create|boundary|control|entity|
queue|database|collections` (`sequencediagram/command/CommandParticipant.java:80-86`),
and `grep -rni rectangle` over `sequencediagram/command/` finds nothing.
The class factory matches the line (`CommandCreateElementFull2`) and then
errors, "Use 'allowmixing'" (`:196-198`). The activity factory has no
matching command. So the description factory draws it.

burl keys the hand-over on `rectangle` and not on the catch-all alone.
The catch-all also refuses lines 1.2026.8's sequence factory reads and
burl does not: `@pause` is one (T8). A source whose first catch-all is a
layout direction C4's `LAYOUT_*` writes (`left to right direction`, `top
to bottom direction`) is handed over too, when a `rectangle` catch-all
follows it, so its refusal names the direction (S11).

A source whose first refusal is a `database` or `queue` line in C4's form
(`database "…" <<container>> as db`) is handed over too. Neither parser
reads that as a sequence participant, since both want a stereotype after
`as`, and the sequence parser refuses it as "not a declaration the
reference implementation accepts". A plain `database DB` or `database
"The DB" as db` is a sequence participant and stays with the sequence
parser (T18).

A source whose first refusal is the catch-all on a `person` line in C4's
form (`person "== Admin" <<person>> as a`, what `Person` writes under
`SHOW_PERSON_OUTLINE`) is handed over too (S20). `person` is no sequence
keyword, and 1.2026.8 draws every source with a `person` line as a
description diagram, even `person Bob` beside `Alice -> Bob : hi`
(h1 to h3, 2026-11-08). burl hands over C4's form only, so any other
`person` line keeps the sequence refusal it had.

```
G2  element       = keyword , ws+ , '"' , label , '"' , ws+ ,
    keyword       = "rectangle" | "database" | "queue" | "person" | "actor" ;
                    "<<" , stereotype , ">>" , ws+ , "as" , ws+ , alias ;
    stereotype    = "person" | "system" | "external_person" | "external_system"
                  | "container" | "external_container" ;
```
`descdiagram/command/CommandCreateElementFull.java:81-110`. The form is
what C4's `Person`, `System`, `Person_Ext` and `System_Ext` expand to
(`stdlib/c4/c4_context.puml:170-180, 196-199`). `Container` and `Container_Ext`
write `<<container>>` and `<<external_container>>` (`stdlib/c4/c4_container.puml:40-43`),
with their technology as a line `//<size:12>[techn]</size>//` after the name (T12). The label holds `\n` as
two characters, written by the expansion.

```
G3  link          = alias , ws+ , arrow , ws+ , alias , [ ws* , ":" , ws* , label ] ;
    arrow         = [ "<<" ] , "-" , [ "[hidden]" ] , [ "UP" | "DOWN" | "LEFT" | "RIGHT" ] , { "-" } , [ ">>" ] ;
```
What C4's `Rel` (`-->>`), `Rel_U/D/L/R` (`-UP->>` and so on),
`Rel_Back` (`<<--`), `BiRel` (`<<-->>`, and `<<-UP->>` for `BiRel_U`), the
`_Neighbor` kinds (`->>`, `<<-`, `<<->>`) and `Lay_*` (`-[hidden]RIGHT-`,
`Lay_Distance`'s `-[hidden]---`) write (`stdlib/c4/c4.puml:1772-1935`).
A hidden link has no head and no label, and every other link has a head
and a label; anything else is refused, named by its arrow
(`CommandLinkElement.java`, read at 149874a; S15).

```
G4  other         = skinparam line | skinparam block | C4 sprite line ;
```
Read as the sequence parser reads them (07): the same code.

```
G5  boundary      = "rectangle" , ws+ , '"' , label , '"' , ws+ , kinds , ws+ , "as" , ws+ , alias , ws* , "{" ;
    kinds         = "<<boundary>>" | "<<system_boundary>><<boundary>>"
                  | "<<container_boundary>><<boundary>>" | "<<enterprise_boundary>><<boundary>>" ;
    close         = "}" ;
```
What C4's `Boundary`, `System_Boundary`, `Container_Boundary` and
`Enterprise_Boundary` write (`-preproc`, c4-bound-*): `rectangle "== Sample\n<size:12>[system]</size>"
<<system_boundary>><<boundary>> as c1 {`, the members, then `}`. Every
element and boundary between the two is a member, so boundaries nest. A
boundary with no member, a `}` with none open, a boundary never closed,
and a link to a boundary are refused by name (S11).


```
G6  component     = "component" , ws+ , ( name | '"' , label , '"' | "[" , label , "]" ) , [ ws+ , "as" , ws+ , alias ]
                  | "[" , label , "]" , [ ws+ , "as" , ws+ , alias ] ;
    plain link    = end , ws* , arrow , ws* , end , [ ws* , ":" , ws* , label ] ;
    end           = alias | "[" , label , "]" ;
    arrow         = "-" | "--" | "->" | "-->" | "<--" | "<-" | "..>" ;
```
Plan 2290 P1a (burl-puml, 2026-12-06, measured on 1.2026.10 on
component-diagram-01, -17 and -23 and deployment-diagram-04 from
plantuml.com, and probes k01-k16). A plain component diagram writes
`component X`, `component "Long name" as L`, `component [Last\ncomponent]
as C4`, or the shorthand `[X]` and `[X] as A`, and links them with
`X -- Y`, `X --> Y`, `X ..> Y`, `X -> Y` and `[a] --> [b]`. A `[X]`
names a component whose alias is its label. **The hand-off (G1's
third):** a source whose sequence parse first refuses at its catch-all,
on a line that begins `component` or `[` and is no sequence message, is
handed over. A `[->`, `[o->` or `[x->` line is a sequence message from
the left edge, read before the catch-all, so it never reaches this
rule. `@pause`, the catch-all's other member, stays with sequence (T8).

```
G7  tagged        = component , { ws+ , "$" , tag } ;
    filter        = ( "remove" | "hide" | "restore" ) , ws+ , target ;
    target        = "$" , tag | name | "*" | "@unlinked" ;
```
Plan 2290 P1b (burl-puml, 2026-12-06, measured on 1.2026.10 on
component-diagram-02 and -24 to -30 and probes). A component may carry
`$tags` after its name (`component C1 $tag13 $tag1`); they draw nothing.
`remove`, `hide` and `restore` name a target: `$tag` (every element
carrying it), an element's name (its alias), `*` (every element) or
`@unlinked` (every element no link reaches). `$C1` is always a tag:
`remove $C1` does not remove a component named `$C1` (`component [$C1]`
in -02 stays drawn).

```
G8  node          = "node" , ws+ , ( name | '"' , label , '"' ) , [ ws+ , "as" , ws+ , alias ] ;
    plain arrow   += ".." | "~~" | "==" ;
```
Plan 2290 P2a (burl-puml, 2026-12-06, measured on 1.2026.10 on
deployment-diagram-07 and probes n1-n7). A plain diagram's elements may
be nodes as well as components, and its links may also be `..`, `~~`
or `==`. The hand-off takes a `node` line as it takes a `component`
one (G6).

```
G9  interface     = ( "()" | "interface" ) , ws+ , ( name | '"' , label , '"' , ws+ , "as" , ws+ , alias ) ;
    end           += "()" , ws* , name ;
```
Plan 2290 P2b (burl-puml, 2026-12-07, measured on 1.2026.10 on probes
i1-i8 with the jar's `.dot` through the shim; `EntityImageDescription`
and `USymbolInterface` read at a00eddaf). `() X`, `() "L" as a` and
`interface X` declare an interface. So does a link end written
`() X`, and so does any link end that names no element, in a link whose
other end is a component or a node (`A --> bar`). The hand-off (G1)
takes a source whose first catch-all is an interface line when another
catch-all is a plain element's line: a `component`, `node` or `file`
line, a `card` line (S46), a `database`, `storage`, `folder` or
`frame` leaf line (S49), a `cloud` leaf line (S50), a `[L]`, or a link
from a `[L]`
(since P2e: component-diagram-13 and -15, and probes h01 to h03, whose
only other lines are such links).
A source of interfaces alone is a CLASS diagram to the jar (i8), the
class path's (14 S28). A direction line first (`left to right
direction`, T15) hands over on the same terms as a rectangle after it
(h04).
A `package` line first hands over on the same terms as an interface line
(S46): a class diagram has packages too, and C4's c4m_code, CLASS to the
jar, opens with a direction and goes on with packages and no plain
element. So does a `database`, `storage`, `folder` or `frame` body's
opening line (S49).

```
G10 actor         = "actor" , ws+ , ( name | ':' , label , ':' | '"' , label , '"' ) , [ ws+ , "as" , ws+ , alias ]
                  | "actor" , ws+ , name , ws+ , "as" , ws+ , '"' , label , '"'
                  | ':' , label , ':' , [ ws+ , "as" , ws+ , alias ]
                  | '"' , label , '"' , ws+ , "as" , ws+ , alias ;
    usecase       = "usecase" , ws+ , ( name | '(' , label , ')' | '"' , label , '"' ) , [ ws+ , "as" , ws+ , alias ]
                  | "usecase" , ws+ , name , ws+ , "as" , ws+ , '"' , label , '"'
                  | '(' , label , ')' , [ ws+ , "as" , ws+ , ( alias | '(' , alias , ')' ) ]
                  | '"' , label , '"' , ws+ , "as" , ws+ , '(' , alias , ')' ;
    end           += ':' , label , ':' | '(' , label , ')' ;
    arrow         += "---" , { "-" } , [ ">" ] | "<---" , { "-" } | "<.." ;
    (* U1b *)
    actor         += name , { ws* , stereotype }- ;
    business      = "/" ;          (* straight after "actor", "usecase", or a closing ':' or ')' *)
    decoration    = { ws* , stereotype } , [ ws+ , element-color ] ;   (* after an actor or a use case *)
    element-color = '#' , color , { ';' , ( "line:" , color | "line.bold" | "line.dashed" | "line.dotted" | "text:" , color ) } ;
    skinparam     += "skinparam" , ws+ , "actorStyle" , ws+ , ( "awesome" | "hollow" ) ;   (* any case, trailing blanks *)
```
Plan 2290 U1a (burl-puml, 2026-12-08, measured on 1.2026.10 on the
census's use-case-diagram-01, -02, -03, -07, -10, -14, -15, -16, -17,
-19, -20, -25 and deployment-diagram-03, -06, and probes u01 to u12;
read at a00eddaf
in `CommandCreateElementFull`, `CommandLinkElement.getDummy` and
`DescriptionDiagram.makeDiagramReady`). An actor and a use case are
S51's and S52's. A `:L:` or `(L)` with no `as` is named `L`; with one,
the alias, written bare or in the brackets of its kind (u11). A
quoted label with `as` and no keyword is an actor (use-case-diagram-03).
A link end written `:L:` or `(L)` declares the actor or use case
named `L` when nothing does yet (u07, u08). After a keyword, a name
then `as` and a quoted label names the element by the name and labels
it by the quote (use-case-diagram-07: `usecase alias2 as
"description2"` is `alias2`, drawn `description2`). An arrow of three
dashes or more is as long as its dashes (use-case-diagram-10's `--->`,
minlen 2), and `<..` is `..` with its head at the near end
(use-case-diagram-15).

A link end that names nothing is decided when the source ends, as the
jar's `STILL_UNKNOWN`: an actor when the diagram holds a use case or an
actor, and an interface (G9) otherwise (u01, u02, u04). In such a
diagram, a link between two names that nothing declares is a plain link
too (u04: `Alice -> Bob` beside `(U)`).

A second declaration of a name of the same kind gives it a new label
(use-case-diagram-03: `"Use the application" as (Use)` after a link to
`(Use)`). One of another kind is an error to the jar (u05: `actor A`
then `usecase A`; u09: `actor b` after a link end `b`) and is refused by
name.

The hand-off (G1) takes a source whose first catch-all is a `:L:`
line, a `(L)` line, a `usecase` line, a keyword-less `"L" as a` line, a
link from or to a `:L:` or a `(L)`, or a direction line with one of
these after it. `actor` is a sequence participant, so an actor line
alone never hands over: actors and links between them alone stay
SEQUENCE (u10), and `actor A` before `A -> (B)` is DESCRIPTION at `(B)`
(u03). A business or decorated `:L:`, `(L)` or `usecase` line hands
over too.

```
G11 leaf          = kind , ws+ , ( name | '"' , label , '"' , ws+ , "as" , ws+ , alias ) ;
    body          = bodykind , ws+ , ( name | '"' , label , '"' ) , ws* , "{" ;
    kind          = bodykind | "agent" | "label" | "collections" | "boundary" | "control" | "entity" | "circle" ;
    bodykind      = "rectangle" | "artifact" | "stack" | "hexagon" | "process" | "action" | "queue" ;
```
Plan 2290 USYM (burl-smalls, 2026-12-08, measured on 1.2026.10 on 49
probes and the census's deployment-diagram-21). The leaf-keyword
symbols, drawn by `Render::USymbol`, which the class path's shaped
packages share: a leaf is S55's or S56's, a body S57's. `circle` is an
interface (G9) to the jar, drawn and laid out as one. A bare
`rectangle X` and `rectangle "L" as x` are plain; a `rectangle` or a
`queue` with a stereotype stays C4's (G2, G5), so the C4 corpus holds.

`queue`, `collections`, `boundary`, `control` and `entity` are sequence
participants: a source of them and links alone is a SEQUENCE diagram to
the jar and here (s-seqkw, drawn with lifelines). Only beside a line no
sequence diagram reads are they leaves. So the hand-off (G1) takes a
first catch-all that is a leaf line of the other nine kinds, or any
body's opening line (the sequence parse refuses `queue X {` as no
declaration, not at its catch-all, and that counts as for S49's bodies).

Refused by name: a leaf named by a quoted label alone, one with a
stereotype or a color, a name of more than one line, and a body of
`agent`, `label`, `collections`, `boundary`, `control`, `entity` or
`circle`, which the jar draws as its error page.

Plan 2290 U1b (burl-puml, 2026-12-08, measured on 1.2026.10 on the
census's use-case-diagram-04, -05, -13, -23, -24 and -26 and probes w01
to w12; read at a00eddaf in `ActorHollow`, `ActorStickMan`,
`USymbolUsecase` and `RotatedEllipse`). A business form is S53's or
S54's figure with its mark. A decoration's stereotypes are drawn as
S53 and S54 say, and its color as S53 says. A name followed by
stereotypes and nothing else declares an actor, use cases or none in
the diagram (w01; w02, beside a component only). `skinparam
actorStyle` sets the figure of every plain actor (S53).

Of the lines beginning `actor`, these hand over: `actor/` (w09, beside
actors only), and an actor whose color goes on past its first `#`
color (w05: `actor A #pink;line:red`). The sequence grammar has
neither. `actor B #red` and `actor A <<s>>` stay sequence participants
(w10), and so does a source of actors and `skinparam actorStyle` (w06).
A name followed by whole stereotypes to the line's end, a color allowed
after them, hands over (use-case-diagram-13's `User << Human >>`; x01,
x03). A name then `<<` and anything else stays the sequence parse's,
and the jar errors on it too (x02; pop25013's `A <<->(5)] : m`,
U1B-HANDOFF-TIGHTEN).

```
G12 note          = "note" , ws+ , side , ws+ , "of" , ws+ , target , ws* , ( ":" , text | newline , block ) ;
    floating      = "note" , ws+ , '"' , text , '"' , ws+ , "as" , ws+ , name
                  | "note" , ws+ , "as" , ws+ , name , newline , block ;
    block         = { line , newline } , "end" , ws* , "note" ;
    side          = "left" | "right" | "top" | "bottom" ;
    target        = name | "[" , label , "]" | "(" , label , ")" | ":" , label , ":"
                  | '"' , label , '"' | "()" , ws* , ( name | '"' , label , '"' ) ;
```
Plan 2290 DESC-NOTES (2026-12-12, measured on 1.2026.10 on the census's
component-diagram-05, -06 and -07 and use-case-diagram-12 and on some
190 probes; read at a00eddaf in `CommandFactoryNoteOnEntity`,
`CommandFactoryNote`, `EntityImageNote`, `Opale`, `Position` and
`GraphvizImageBuilder`). A note in a plain diagram: on an element
(S58, S59), or floating under a name that links use as any element's.
The keywords are read in any case, and `:` needs no space either side.
A target is the element's name as its declaration gives it: what the
brackets, parentheses, colons or quotes hold, or the name after `()`.
A one-line note's text is cut at each `\n`; a block's lines are each
trimmed, and it ends at `end note` or `endnote`.

The hand-off (G1) is as it was: a note line hands nothing over. A source
whose first line no sequence diagram reads is a note (a note written
first, or `note top of` under sequence participants alone) keeps the
sequence parse's refusal.

Refused by name: a note with no `of` (the jar puts it on the element
written last), a note on a link, on a body, on a port, on another note
or on a name nothing declared yet (the jar's error page); a tag, a
stereotype, a color or a `[[link]]` on a note, and one written with
`{ }`; a `\l` or `\r` in a note, any break written in a block's line, a
block whose lines are indented unequally or end in blanks, an empty
line, a note with no text and a block never closed; a floating note
named as another element is; an `<img>`, a sprite, an icon, a table, a
bullet and the creole `Render::Creole` refuses elsewhere; `hide`,
`remove` or `restore` beside a note; and a note beside a `frame` body,
whose members burl does not yet put where 1.2026.10 does, note or no
note (measured 2026-12-12: 0.602 lower). Beside C4's elements a note is
refused as it was, at its own line. Any other line that starts with
`note` is read as it was before notes were.

## Semantics

**S1. Entities and links.** Each element is an entity, in source order.
A link joins two declared entities, and two distinct ones.

**S2. Layout is dot's.** The `.dot` text (S3) goes to the pinned
`dot -Tsvg` on stdin, with no other argument, as 1.2026.8 runs it (NOTE
1279). burl compiles the path in (`BURL_PLANTUML_DOT`, the flake's own
`pkgs.graphviz`, which is the oracle wrapper's `GRAPHVIZ_DOT`) and never
looks `dot` up on PATH. dot writes warnings on stderr with exit 0 ("table
size too small for content"), so only stdout is read, and only after a
zero exit (S10).

**S3. The `.dot` text** (T2) is, byte for byte:

```
digraph unix {
nodesep=0.486111;
ranksep=0.833333;
remincross=true;
searchsize=500;
shNNNN [shape=rect,label="",width=W,height=H,color="#NNNNNN"];   one per entity
shAAAA->shBBBB[arrowtail=none,arrowhead=none,minlen=1,color="#XXXXXX",label=<<TABLE BGCOLOR="#YYYYYY" FIXEDSIZE="TRUE" WIDTH="w" HEIGHT="h"><TR><TD></TD></TR></TABLE>>];   one per link

}
```

with no newline after `}`. nodesep and ranksep are 35 and 60 px over 72,
and no label in this subset raises them (`DotStringFactory.java:88-129`).
The colors are ids from one counter (`#%06X`). In every capture here the
first entity is 6, each entity takes the next one (also its `sh` number),
and each link the next four after the entities, the second of them its
label's (NOTE 1280 reads the counter as starting at 2). `W` and `H` are the entity's size (S4, S5) in px over 72, `%6.6f`.
`w` and `h` are the label's margined size (S7), truncated.

**S4. An entity's size** is its text block plus 10 on every side
(`EntityImageDescription`, `USymbolRectangle.asSmall`, Margin 10). The
block is its lines stacked top first:

- the stereotype, one line `«stereotype»` in italic at the rectangle's
  `StereotypeFontSize`, counted 2 wider than its text (a margin of 1 each
  side; T5);
- then the label, split on its written `\n`s. An empty line is one blank
  at 14. A `<$sprite>` line is the sprite alone, 51.692 by 51.692 at 14
  (11 S15). Every other line is creole at 14, `==` a heading (16, bold;
  11 G6), cut into words and spaces and filled greedily to `wrapWidth`,
  each in its own size (T3).

The block's width is its widest line. Its height is the sum of each
line's ascent and descent, with no gap (11 S5). Each line is centered on
the box. Under `wrapWidth`, every word and every space is its own
`<text>`, a space drawn as U+00A0 (T3). So is each kana or CJK ideograph:
`Person(u, "用户", "使用系统")` writes `用`, `户`, `使`, `用`, `系`, `统`
each as a `<text>` (T9).

**S5. Text is measured in 16.16 fixed point.** Each Noto Sans glyph's
advance, `units × scale` with the scale of 10's text measure, is rounded
to the nearest multiple of 1/65536 px, regular, bold and italic alike
(the italic face's own advances), a tie going up (Java's `Math.round`,
not a tie to even). Until 2026-11-08 a regular run was rounded up. Every
regular capture was at 14 pt, where no ASCII glyph's advance has a
fraction in (0, 0.5) of a unit, so up and to the nearest agree there.
At 12 pt 57 ASCII glyphs differ: to the nearest matches all 14 widths of
`measure-regular12` (T4), and up matches 5. The rounded advances are summed
in single precision (`float`). The page's three decimals cannot see the
difference; the `.dot` text's sixth decimal of an inch can (T4, T13).

**S6. Paints.** A rectangle's fill, border and text colors are its
stereotype's `rectangle<<s>>` skinparams: `BackgroundColor`,
`BorderColor`, `FontColor`, `StereotypeFontColor`. The border is 0.5 wide.
With no `RoundCorner` written, its corners are 2.5 round (`rx="2.5"
ry="2.5"`); C4 writes `RoundCorner 0` for each kind it styles, which draws
them square (T10).
A link's path and head are `ArrowColor`, 1 wide, and its label is
`ArrowFontColor` at `ArrowFontSize`.

**S7. A link's label** is its creole, wrapped to `wrapWidth` like an
entity's line, each line centered in a block, with 1 of margin on every
side (`TextBlockMarged`). dot gets the margined size truncated:
`Uses` in bold 12 is 28.536 by 16.344, so `WIDTH="30" HEIGHT="18"` (T1).

**S8. Reading dot's answer back** (`SvgResult`, `DotStringFactory.java:355-457`).
An id is found in either case: the `.dot` text writes `#00000C`, and dot
15.1.0 writes it back as `#00000c`, so every id of 10 and up differs in
case (T11). The integer of `height="…pt"` is H. Every y is dot's plus H, and every x
is dot's. An entity is its polygon's minimum corner. A link is its path's
points, read as one move and cubic Béziers. Its label is its placeholder
polygon's minimum corner, plus 1 each way for the margin. The path's last
control point and its end are pulled back 8 along the end tangent. The
arrowhead's tip is the untrimmed end, and its back corners are 8 back and
3 either side, written tip, left, right, tip (`ARROW_TRIANGLE`).

**S9. The shift and the page.** Everything moves by one (dx, dy) that
puts the drawing's least corner at (6, 6) (`SvekResult.java:130-136`). The
drawing's extent is measured the way `LimitFinder` takes it. An entity
spans from 1 above and left of its corner to 1 short of its far one. A
path spans all its points, an arrowhead 10 wider each side
(`HACK_X_FOR_POLYGON`), and a label's text to 1 past its end. The page is
that extent's far corner, after the shift, plus 15, truncated. In this
subset that makes the top-left entity's corner (7, 7), and the page the
far entity's corner plus 14 (T1) or the widest label line's end plus 16
(T6). Where a label's extent comes from in the Java is unread; the +1 is
measured.

**S10. A layout dot gives up on is refused by name.** 1.2026.8 does not
check dot's exit status and parses dot's merged stderr as SVG, which fails;
it then draws its crash page and exits 200 (NOTE 1280). burl refuses with
dot's exit code, or the signal that killed it, and the first line of its
stderr (T7).

**S11. What is refused.** Any line G1-G4 does not read: by its first word,
"burl does not draw this yet: … in a description diagram". A line shaped
like a link is named by its arrow instead (`a link written -DOWN->>`,
`-[hidden]RIGHT-`), a rectangle with several stereotypes by them, and a
layout direction by its words. An element whose stereotype is not one of
G2's, a second element with an alias already used, a link to an
undeclared alias, and a link from an entity to itself are refused the same
way. In a label's line, the creole a sequence head's name refuses is
refused too: `--struck--`, a rule, and a heading anywhere but the line's
start. 1.2026.8 draws strike-through struck, with the box 16 to 18 wider
(burl-support's break pass on f0b60d2f, relayed, not re-measured here).
On the page:

- a diagram of one entity, which 1.2026.8 lays out without dot (NOTE 1279);
- a skinparam key C4_Context does not write, and any value of one it
  reads that this does not draw: a `defaultTextAlignment` other than
  `center`, a round or diagonal corner other than 0, a border or font
  style on a drawn rectangle, or a missing `wrapWidth`,
  `rectangle StereotypeFontSize` or `arrow FontSize`;
- a kana or CJK ideograph on a line wider than `wrapWidth`, where 1.2026.8
  may break between any two of them (`Neutron.isCjkOrJapanese`), which is
  unmeasured;
- text the measure cannot size, such as a tab, as a sequence page refuses
  it ("text the measure cannot size");
- text art.

**S12. Which text is markup.** A label's line is read as creole (11), and
what is left in a run once its markup is read is refused as markup by the
box title's rule (`DiagramChecks.box_title_creole?`, 11), not by the
wider `DiagramChecks.creole?` a sequence label uses. So `C#`, `a|b`,
`x^2`, `a > b`, `a < b`, `a\b`, `a_b_c`, `a~b`, a `#` or a `|` at a line's
start, `a*b` and a named entity (`&amp;`, `&lt;`, `&nbsp;`, `&#x263A;`)
are drawn as written, in an element's line and in a link's label (T12).
The rule's markup stays refused, "creole or an escape in a description
element" (or "in a link's label"): a decimal entity (`&#65;`), a
`[[link]]`, `~~x~~`, `<<x>>`, `\\`, and a technology written `[x] in
[y]`, which C4's `[techn]` line makes `[[x] in [y]]`. 1.2026.8 draws each
of those (2026-11-08). A line's strike-through, rule or misplaced heading
is checked before its runs are read, so it keeps its own name (S11).
So is a line that is only `--`, `__`, `..` or `==`: 1.2026.8 draws `--`
and `__` as a rule (T13).

User text can escape the separators C4 writes around it. A `[[` with no
`]]` after it opens a link that swallows the line breaks after it, so a
technology `[beta] Java` (`//<size:12>[[beta] Java]</size>//`, then
`\n\nDesc`) loses its description in 1.2026.8. A `~` before a line break,
or before the `**` C4 puts around a Rel's label, escapes it. burl refuses
each, "an unclosed [[ ahead of a line break" and "a ~ escaping a line
break or C4's **". At a label's end, after its last line break, neither
escapes anything, and `a [[b c` as a description and `[beta] HTTPS` as a
Rel's technology are drawn (T13).

**S13. A boundary is a dot cluster** (G5; T14). Read at 149874a by a blind
Sonnet read (`readA.md`) and confirmed on the captures, except where noted.

- **Color ids** go depth first (`GraphvizImageBuilder.java:226-263`): each
  boundary takes 4 (its stroke, its title table, and two for notes,
  `Cluster.java:162-165`), then its own entities, then its nested
  boundaries, each in source order. The top-level entities come after
  every boundary, and the links after them.
- **The `.dot` text** writes the top-level entities first, then each
  top-level boundary as `ClusterDotString` does, then the links:

  ```
  subgraph cluster6p0 {label="";subgraph cluster6 {style=solid;color="#000006";labeljust="c";label=<<TABLE BGCOLOR="#000007" FIXEDSIZE="TRUE" WIDTH="w" HEIGHT="h"><TR><TD></TD></TR></TABLE>>;
  subgraph cluster6p1 {label="";
  sh0010 [...];                        its entities, then its nested boundaries

  }}}
  ```
- **The title table** sizes the title block: one line per stereotype,
  italic at `rectangle<<…>> StereotypeFontSize` (6 in C4), then the
  label's lines, bold, each in its own size. Each label line is cut into
  words and spaces and filled greedily to `wrapWidth`, as S4 fills an
  element's: the title's style inherits the element's `MaximumWidth`
  (upstream 927f7531, `ClusterHeader.getTitleBlock`, read at a00eddaf).
  So every word and every space is its own `<text>`, a space one NBSP
  with no `textLength`, and a line wider than `wrapWidth` wraps. The
  stereotype lines do not wrap. A property table (S27) widens the
  block like any line. The transcripts this re-recorded from 1.2026.10
  (plan 1354 M11 and M12, 2026-11-17) are T14, T27, T28 and T29. The block
  is its widest line, `(int)`, by the sum of its lines' heights less 5,
  `(int)` (`ClusterDotString.java:124`). A run is at least 10 high (11
  S6), so each 6-point stereotype line counts 10: `== Sample` over
  `<size:12>[system]</size>` is 2 × 10 + 21.792 + 16.344 − 5, `HEIGHT="53"`.
- **The frame** is the first polygon in the cluster's color in dot's SVG
  (`DotStringFactory.java:414-423`), moved like everything else (S9), and
  its extent is an entity's. It is drawn fill none, 1 wide, in the
  boundary's `BorderColor`. C4's `BorderStyle dashed` is drawn
  `stroke-dasharray:7,7`. The blind read had `dashed` fail to parse and
  draw solid (`Style.java:317`); the jar draws it dashed. With no
  `RoundCorner` (a plain `Boundary`) its corners are 2.5, as an entity's.
- **The title** is drawn in `FontColor`, each line centered on the frame,
  its block 2 below the frame's top plus the stereotype lines, which are
  measured and, in C4's transparent color, not drawn.
- **Order:** every frame and title, in color-id order, then every entity,
  in color-id order, then the links.

**S14. Unlinked entities are arranged in a grid** (T16; burl-support's
break of the first boundary commit, 8764cfbd, 2026-11-08). In each group,
the top level and every boundary, the entities that no link touches, when
there are 3 or more, are ordered by id and fill rows of ⌈√n⌉. Each row is
a chain of invisible edges, `minlen=0`. Each row's first entity is joined
to the previous row's first by one more, `minlen=1`, ahead of the row's
chain. Each is written
`shA->shB[arrowtail=none,arrowhead=none,minlen=M,color="#NNNNNN",style=invis];`,
with no label. They take color ids after the links, 4 each, the top
level's first and then each boundary's in id order. The `minlen=0` ones are
written with the other length-1 edges, ahead of the nodes, and the
`minlen=1` ones after the links (S3, S13). dot routes them and draws
nothing for them, and neither does the page. Two unlinked entities in one
group get none (`c4-grid-u2`, `-n2`).

**S15. A link's arrow** (G3; T15). Read at 149874a by a blind Sonnet read
(`readB.md`) and confirmed on the captures, except where noted.

- **Length and minlen.** A link's length is its dashes, except that `LEFT`
  and `RIGHT` force it to 1, however many dashes. `minlen` is the length
  less 1, so `-->>`, `-DOWN->>`, `-UP->>`, `<<--` and `<<-->>` are 1, and
  `->>`, `<<-`, `-RIGHT->>`, `-LEFT->>` and `-[hidden]RIGHT-` are 0.
  `Lay_Distance(a, b, 2)`'s `-[hidden]---` is 3.
- **Inversion.** `UP` and `LEFT` swap the link's ends in the `.dot` text
  (`a -UP->> b` is `sh_b->sh_a`) and swap its heads with them, so each head
  stays on its entity.
- **Text order** (`DotStringFactory.java:184-193`), at the top level and in
  each boundary for its own members: first each node that starts an
  inverted link, latest link first, once per link, so a node that starts
  two is written twice (`c4-rel-up-shared-start`); then, at the top level,
  every edge of length 1; then the other nodes and the boundaries; then the
  other edges.
- **Hidden links** go to dot as ordinary edges with no label, and nothing
  of them is drawn; their path still counts toward the page's extent.
- **Heads.** `>>` and `<<` are both `ARROW_TRIANGLE`. A head at the dot
  path's end is drawn as in S8. A head at its start (`<<`, or `>>` on an
  inverted link) is the same rule on the reversed path: its tip on the
  start, and the start and the first control point moved 8 along the
  start's tangent (`c4-rel-up`, `c4-rel-back`, `c4-birel`). The start's
  head is drawn before the end's.
- **`left to right direction`** writes `rankdir=LR;` after the header; `top
  to bottom direction` writes nothing. Neither changes inversion, length or
  labels.

A hidden link on the same pair as another takes its place in S23's order
like any other (T26).

Refused by name: a label that could
raise `nodesep` (wider than 300 on a link of length 1) or `ranksep`
(taller than 500), which this does not compute; and a first path piece no
longer than its arrowhead, which Svek drops (`DotPath.moveStartPoint`).

**S16. `hide stereotype`, the legend and the title** (T17). Read at
149874a by a blind Sonnet read (`readC.md`) and confirmed on the captures.

- **`hide stereotype`** (C4's `HIDE_STEREOTYPE`, and what `LAYOUT_WITH_LEGEND`
  and `SHOW_LEGEND` write): no element measures or draws its stereotype
  line, and no boundary its stereotype lines. `System(s, "Sys")` is 46.108
  by 41.792 instead of 69.892 by 58.136, and the `.dot` sizes follow.
- **The page.** Svek's drawing is its extent's span plus 15, unrounded
  (`SvekResult.calculateDimension`). The legend wraps it, then the title
  (`DiagramChromeFactory`). The page adds 5 right and below
  (`CucaDiagram.getDefaultMargins`: 0, 5, 5, 0), and each side is
  `(int)(x + 1)` (`SvgGraphics.ensureVisible`).
- **The legend** is `legend right … endlegend`, whose lines are one-cell
  table rows, as C4 writes it, drawn by plan 318's legend table (11 S18).
  Its block is the rect (the table plus 5 each side, `document.legend`
  Padding 5), 1 for the border, and 12 round that (Margin 12). It goes
  below the drawing, or above for `top`, at the block's left, centre or
  right; the drawing is centred across the wider of the two. The rect is
  `#DDDDDD`, 1 wide, black, corners 7.5. A legend below the drawing is
  written after the links; one above it (`top`) right after the title,
  before every boundary and entity (`c4-legend-top`, `-top-title`).
- **The title**'s block is its text plus 21 (`document.title` Padding 5,
  Margin 5, and 1), bold 14, centred above everything, with no margin of
  the page's own; the rest moves down by it and is centred under it.
- **A boundary's title counts toward the extent** as a link's label does
  (S9): from 1.5 below its baseline up a line height, and to 1 past its
  end. With stereotypes hidden it starts 2 below the frame and reaches
  0.188 above the frame's own extent, so a boundary at the top moves the
  whole drawing down by 0.188 (`c4-hide-stereo-boundary-top`).

Refused by name: a legend that is not all table rows, a caption, a header
or a footer (unmeasured here), and `SHOW_FLOATING_LEGEND`, which writes a
`rectangle` with no stereotype.

**S17. `database` and `queue`** (G2; T18), what C4's `ContainerDb`,
`SystemDb`, `ContainerQueue`, `SystemQueue` and their `_Ext` kinds write:
the same stereotypes and labels as a rectangle, under another keyword.
Measured on the jar, 2026-11-08; the shapes' Java was not read.

- **Size.** The text block is laid out as a rectangle's (S4), and the
  margins round it differ: a database's are 10 left and right, 24 above
  and 5 below; a queue's 5 left, 15 right, 5 above and 5 below. Each line
  is centred on the block, not on the shape.
- **Paints.** The shape's own skinparams, as C4 writes them for each
  (`database<<container>> BackgroundColor`, and so on), read as a
  rectangle's are (S6).
- **Outline.** Two paths filling the box dot placed. A database: a body
  from 10 below the top down both sides, its caps bulging to the box's
  top and bottom edges through control points there, and a rim, the top
  cap's near edge, curving down to 20 below the top; the body filled, the
  rim not. A queue: a body whose straight edges stop 5 from each end and
  whose ends curve through the middle of each side, and a rim, the right
  end's near edge, 10 in from the right.
- **Extent.** A queue's outline is its own box; a database's is its box
  and 10 more right and below, measured on 9 pages (each 10 wider and
  taller than its box alone gives), the mechanism unread.

**S18. `Component`** (G6; T19), what `<C4/C4_Component>` writes: the same
line as `Container`'s, `rectangle "…" <<component>> as a` (`<<external_component>>`
for `Component_Ext`), with `database` or `queue` for `ComponentDb` and
`ComponentQueue`, so S4 to S7 and S17 apply unchanged. The colours are the
stdlib's skinparams for the stereotype, read as for `<<container>>` (S6):
fill `#85BBF0` and border `#78A8D8` for a component, `#CCCCCC` and
`#BFBFBF` for an external one; the stereotype line reads `«component»` or
`«external_component»`. Measured on the jar, 2026-11-08, on 10 sources, one of them
C4-PlantUML's core-page sample; the `.dot` text, the page and the draw
order are equal to each capture. A `$link` (`[[…]]` in the label) and a
diagram of one component with no link are refused by name, as for a
Container. A `$tags` stereotype on a component is drawn as S19 says, as
on a container (`c4-tag-component`, added by lane-c4dtags when it landed
after this section; it was refused when this was written).

**S19. `$tags`, `AddElementTag` and `AddRelTag`** (T20). Measured on the
jar, 2026-11-08; the Java was not read.

- **What C4 writes.** An element's `$tags="t1+t2"` stacks its stereotypes
  ahead of the kind, `rectangle "…" <<t1>><<t2>><<container>> as a`, and a
  `Rel`'s writes them after its far end, `a -->> b <<t1>><<t2>> : …`.
  `AddElementTag` writes one `skinparam rectangle<<t>> { … }` block per
  kind it styles, with `BackgroundColor`, `FontColor`,
  `StereotypeFontColor`, `BorderColor`, `RoundCorner` and `DiagonalCorner`
  (its `$shape`), `BorderStyle` and `BorderThickness`. `AddRelTag` writes
  `skinparam arrow<<t>> { Color c;text:C;line.dashed }` and `thickness N`.
- **An element draws one stereotype line per stereotype**, tags first in
  source order, then the kind: `«x»`, `«y»`, `«container»`. Each line is
  measured as S4's one line is, and the `.dot` sizes follow. A tag nothing
  styles still draws its line. `hide stereotype` hides all of them.
- **Each paint key is the last write qualified by any of the element's
  stereotypes**, else the unqualified one. Which tag `$tags` lists first
  does not matter: with x's tag written before y's, `<<x>><<y>>` and
  `<<y>><<x>>` both take y's fill, shape, `BorderThickness` and
  shadowing, and an `UpdateElementStyle("container")` written after a tag
  beats the tag. A key naming two stereotypes (below) beats one naming
  one, whenever it was written. Re-recorded from 1.2026.10, plan 1354 M8
  (2026-11-17): on 1.2026.8 the first stereotype with a key won, so
  `<<x>><<y>>` took x's fill. A tag that sets only the fill keeps
  the kind's border, which is LayoutOptions-06's `backend_api`: the fill
  `#335DA5` from `<<backendContainer>>` and the border `#3C7FC0` from
  `<<container>>`. Every stereotype line takes the one `StereotypeFontColor`.
- **An element's stereotype with a `&` in it, and more besides, matches
  no key**, on an element and on a link alike, and is still drawn
  (`«a&b»`). Tags `a&b`, `a&`, `&a` and `container&a` are styled by
  nothing. A `.` in a tag matches, as S6's labels do.
- **A key's `&` names several stereotypes.** `rectangle<<a&b>>` applies to
  an element carrying both `<<a>>` and `<<b>>`, and beats `rectangle<<a>>`
  even when that is written after it. The key is split as Java splits a
  string: `a&` names `a`, `&a` and `a & b` apply to nothing, and `a&a`
  counts as two (`FromSkinparamToStyle.addStyle`). C4's combined tag is
  this: README-18's `<<v1.0&v1.1>><<v1.0>><<v1.1>>` takes
  `AddElementTag("v1.0&v1.1")`'s border, and `container&a` styles a
  container tagged `a`. Measured on 1.2026.10, plan 1354 M8 (2026-11-17;
  probes f1, k1 to k5). On 1.2026.8 README-18 took `<<v1.0>>`'s border.
- **`<<&>>` alone is a wildcard.** `AddElementTag("&", $bgColor="#ff0000")`
  fills every rectangle red, untagged ones too, and `AddRelTag("&")`
  styles a link tagged `&`. An element tagged `y` takes `<<y>>`'s fill
  over the wildcard's, and an untagged one takes the wildcard's
  (burl-support's break pass on 5cc7b5de: n01, a6, a8). What else it
  matches is unmeasured, so a key qualified `<<&>>` and a tag `&` are
  refused by name. This entry corrects 5cc7b5de's version of this section, which
  read `&` alone as matching nothing and drew the default on those pages.
- **A tag is compared stripped.** `AddElementTag(" x")` writes
  `rectangle<< x>>` and `$tags=" x"` writes `<< x>>`. The line is drawn
  `«x»`, and the key's paints apply (n28, n29). The same is true of a
  link's tag.
- **A tag that contains the word `boundary`** (`myboundary`) is an
  ordinary tag. Only `<<boundary>>` and the `<<…_boundary>>` that
  `AddBoundaryTag` writes are refused on an element.
- **Corners and borders.** `RoundCorner N` draws corners of radius N / 2
  (`RoundedBoxShape`'s 25 is `rx="12.5"`; 5, 7, 10 and 40 measured).
  `DiagonalCorner N` draws an octagon path whose corners are cut N along
  both sides, from the top edge's left end clockwise (`EightSidedShape`'s
  18; 5, 7, 10 and 40 measured). The octagon's extent is its points, as a
  queue's is (S17), so its top is at 6 where a rectangle's is at 7. C4
  writes `DiagonalCorner` for the rectangle only: a database with
  `EightSidedShape` draws a database. `BorderStyle dashed` dashes the
  border 7,7, and `BorderThickness N` makes it N wide.
- **A link's tag** is `arrow<<t>>Color`, read as a sequence message's tag
  is (07 T146): each part from the key written last that sets it. The colour
  strokes the path and fills and strokes the head, `text:` colours the
  label, and `line.dashed` and `line.dotted` dash the path 7,7 and 1,3,
  never the head. A link's stereotype draws no text, hidden or not.
- **`line.bold` and `thickness` widen the head too.** `line.bold` makes the
  path and the head 2 wide, and `thickness N` both N. A sequence
  message's head stays 1 wide under `line.bold` (07 T146). The two
  diagrams draw a tagged arrow differently, and neither one is the
  other's bug; keep both.

Refused by name: a tag's `Shadowing` (it draws a filter), a boundary's tag
(`AddBoundaryTag`'s `<<t_boundary>>`, which draws its stereotype lines in
its colour and fills the frame), a `[[url]]` after an element's alias
(C4's `$link`), a round and a diagonal corner together, a `BorderStyle`
other than `dashed`, `line.bold` and a `thickness` on one link, a kind
written as a tag, an empty `<<>>` on a link, `<<&>>` (above), and a
stereotype's own `StereotypeFontSize` that differs from the
rectangle's. 1.2026.8 draws the stereotype lines at that size and grows
the box (burl-support's s1, s2); this measures every element at one
size, and drawing it is on plan 1277's Backlog. Also refused: a
qualified `FontColor` written after the `StereotypeFontColor` that would
colour an element's stereotype lines, in a different colour. 1.2026.8
draws the lines in that FontColor (burl-support-3's q01, q02, which
master drew wrong, and q06 with a tag). Written the other way round, or
unqualified, it does not, and both are drawn EQ (q04, `c4-tag-fontcolor-before`;
q05). C4 writes both keys in one block in one colour, which is not refused.
order are equal to each capture. A `$link` (`[[…]]` in the label), a
`$tags` stereotype and a diagram of one component are refused by name,
as for a Container.

**S28. A diagram with no link** (G7; T30). 1.2026.8 draws a description diagram
of two or more entities and no link. The `.dot` text it writes is the
unlinked grid of S14 and the nodes, so there is nothing new to lay out:
burl wrote that grid already, and refused the diagram only by a guard
("a description diagram with no link"). With the guard gone the page is
drawn as for any other. A diagram of one entity stays refused: the jar
runs no dot for it (NOTE 1279). Measured on the jar, 2026-11-08.

**S29. `%is_dark` of a colour written by name** (T31; plan 1277's G8). C4's
`$contrastLegend` and `$flatLegend` call `%is_dark($color)`, and a legend
colour may be a name (`orange`, `yellow`). The shard refused every name,
and now answers as 1.2026.8 does (measured on the jar's `-preproc`,
2026-11-08, 154 names in 4 spellings each):

- A name `Render::Colour::NAMES` holds, in any case and with or without
  a `#`, is dark exactly when the grey `(299 R + 587 G + 114 B) / 1000` of
  its hex is under 128: all 154 agree with the jar, in each of `name`,
  `NAME`, `#name` and the hex itself (48 are dark, 106 are not).
- `transparent`, `background` and `automatic` are 1.
- 8 hex digits are read as the shard already read them (`#80FF0000` is 0,
  `#FF000080` is 1).
- A gradient (`red-blue`, `#red/blue`) is 1 on the jar and is refused here
  by name, since which colour decides it is not measured.
- A value that is no colour (`notacolour`, `red;line.dashed`, `text:blue`,
  a name with a space, `#`, `#ff`, `#GGG`) makes the jar exit 200, and is
  refused here by name too.

**S30. A label's line breaks and its backslashes** (T32; plan 1277,
C4GAPS). The preprocessor hands a label over with its backslashes as
written, and 1.2026.10 cuts it into lines as `Display.getWithNewlines`
does. `\n`, `\l` and `\r` each end a line. `\\` is one `\`. Any other
`\` is kept with the character after it, and so is a `\` at the end.
So `x\\nmore` is the one line `x\nmore`, and `\\\\` is `\\`. This holds
in an element's description and its name, in a boundary's or a node's
title, and in a link's label and technology. Measured on the jar with
the pinned dot, 2026-12-05: `x\\nmore`, `x\\lmore` and `x\\rmore` as a
description draw one line each (`c4-esc-desc-n`, `-l`, `-r`); 4
backslashes at a line's end draw 2 (`-pair`), and 6 and 8 before an `n`
draw 3 and 4 (`-three`, `-four`); `x\\ymore` draws `x\ymore` (`-y`). An
escaped `\\l` is no break, so it aligns nothing under S26.

C4's macros join a name's lines with `\n== ` (and `\l== ` in a
`Node_L`), so a name or title written `x\\nmore` reaches the renderer as
`== x\\n== more`. That is one bold line, `x\n== more`, and the jar draws
it so (`c4-esc-label-n`, `c4-esc-boundary-n`, `c4-esc-node-l`). A link's
label goes through C4's own handling first: `Rel(a, b, "x\\\\nmore")`
draws `x\\` and `more` on two lines (`c4-esc-rel-four-n`), and the
shard's preprocessor hands the renderer the same break. Why C4 breaks
there is not read. Creole reads a `\t` that the cut leaves as a tab,
after any number of `\` (`x\\tmore` draws `x`, a gap, `more`;
`c4-esc-desc-tab`, `-pair-t`), and a `\~` loses a `\` by a rule not
read (`x\\\\~more` draws `x\\\~more`; `-tilde`, `-pair-tilde`). Both are
refused by name, as creole or an escape.

Before 2026-12-05 burl split at every `\n`, `\l` and `\r` it found,
`\\n` included, and refused a `\\` before n, l or r by name, so all six
`c4-esc-*` fixtures were refused. A `\\` before anything else, and a `\`
before a letter it does not read, were refused by name too, as creole or
an escape: on master `79b0d3993` all 19 sources of T32 were refused, and
none was drawn wrong (the base-against-lane control, 2026-12-05).

**S31. A `..title..` separator in an element** (T33; plan 1277,
C4GAPS). A line of an element's description that starts and ends `..`
and is 4 or more long is creole's separator. Its title is what lies
between, trimmed (`.. a ..` titles `a`, `.....` titles `.`), and is read
as creole without headings (`..<b>x</b>..` draws `x` bold). A title is
never wrapped, and is one `<text>`, spaces and all (`c4-sep-long`). The
jar cuts the element's body into sections at each separator, as a note's
body is cut at `--title--` (`BodyEnhanced2`). Measured on 1.2026.10 with
the pinned dot, 2026-12-05, on 21 pages:

- The lines above the first separator are stacked as before (S3-S5).
- A section starts where the line above it ends, at `top`. Its title,
  th high and tw wide, is centered on the box with its top 0.5 above
  `top`. Its rule is th / 2 below `top`, 1 wide, dotted `1,2`, in the
  element's border colour, and runs from the box's left + 1 to its
  right - 1, as two lines either side of the title.
- The section's lines start th below `top`. They are a block as wide as
  the widest, placed at the section's left, each line centered in it.
- A section is th / 2 + max(th, th / 2 + its lines' height + 4) high,
  and max(tw + 8, its lines' width + 6) wide. It is centered on the
  box, and the box is as wide as the widest line or section
  (`c4-sep-wide-after`: a line 137.983 wide below a rule makes a box
  163.983 wide; the same line above it, 157.983).
- Each section draws its lines, then the rule left of its title, the
  title, and the rule right of it.

Refused by name, as unmeasured or drawn otherwise: a separator with an
empty title (`....` draws its rule at the top of a section 8 high,
`c4-sep-untitled`); one in a database, which draws its title on a box of
its own (`c4-sep-db`), in a queue or an actor; one in an element with a
diagonal corner; and a sprite below one. A name, a boundary's title and
a link's label written `..x..` are drawn as text, in bold, by the jar
and here (`c4-sep-name`, `c4-sep-boundary-title`, `c4-sep-rel-label`): a
heading is one stripe, so its `..x..` is no separator.
Before 2026-12-05 every separator in an element was refused by name
(`c4-desc-dots`, `c4-desc-dots-wrapped`).

**S23. Link order** (`CucaDiagramFileMakerSvek.java:90-114`, `addLinkNew`;
T25). Read at 149874a by a blind Sonnet read and confirmed on the code
and the captures. Before any link takes a color id, Svek reorders them:
each link, in source order, joins the end of the run of links that starts
at the first one already placed between the same two entities, in either
direction and hidden or not (`Link.sameConnections`, `Link.java:462-470`);
a link with no such partner goes last. Its color id, its `.dot` line, its
draw and its place in S15's text order follow that order.

**S20. `person`** (G2; T21), what C4's `Person` and `Person_Ext` write
under `SHOW_PERSON_OUTLINE()`: `person "== Admin" <<person>> as a`, with
the stereotypes and labels a rectangle has, `$tags` included (S19). The
keyword is read for the kinds `person` and `external_person` only,
whatever tags precede them; another kind is refused by name.
Read at 149874a by a blind Sonnet read (`USymbolPerson.java:52-119`,
`LimitFinder.java:184-214`), every number checked against the jar.

- **Size.** The text block is laid out as a rectangle's (S4), with 10 on
  every side: that is the body, `bw` by `bh`. The head's diameter is
  `0.42 × sqrt(bw × bh)`. dot is given `bw` by `bh` plus the head.
- **Outline.** The head, a circle centred on the box's middle, its top on
  the box's top; then the body, a rectangle the head's diameter below
  the top, rounded by the head's radius. Both are filled and stroked with
  the paints of its stereotypes, looked up as S19 says for the `person`
  keys (`person<<person>> BackgroundColor` and so on). The text is drawn
  after them, as a rectangle's, starting 10 below the head. A dashed or
  thicker border on a person is unmeasured and refused by name.
- **Extent.** The body's is a rectangle's (S9). The head's runs from its
  corner to 1 short of its far one, so its top is the shape's top with no
  1 above it.
- **Stereotype size.** The stereotype line is measured at
  `rectangle StereotypeFontSize`. C4 writes `person`'s equal, at 12. A
  `person StereotypeFontSize` that differs is refused by name, and so is a
  qualified one, `person<<person>> StereotypeFontSize`, as S19 refuses it
  for every element (burl-support-3's k27, m03). 1.2026.8 draws the line
  at that size and grows the person.

**S25. C4_Deployment's nodes** (T27). C4's `Deployment_Node` and `Node`
write `rectangle "== <label>\n<size:12>[<type>]</size>\n\n<descr>"
<<node>> as x`, with `<<t>>` tags ahead of `<<node>>` (S19), and a `{` when
the node has a body. They were measured on the jar and checked against a
blind Sonnet read of 149874a (readD): `ClusterHeader`, `Cluster.drawU`
and `EntityImageDescription`.

- **A node with a body is a group**, as a boundary is (S13): the same
  cluster, color ids and `.dot` text, nested to any depth, inside a
  boundary or holding one. Its frame differs in four ways, all from C4's
  `rectangle<<node>>` skinparams. It is filled with its
  `BackgroundColor` (#FFFFFF, or a tag's), where a boundary's
  `transparent` draws `fill="none"`. A boundary given a colour
  (`UpdateBoundaryStyle($bgColor=…)`, b6) is filled too. Its border is
  `#A2A2A2`, solid and 1 wide, with square corners (`RoundCorner 0`). A
  tag's `$borderThickness` widens it (t-thick: 3).
  Its stereotype lines are drawn in `StereotypeFontColor`, each centered
  on the frame from 2 below its top, where a boundary's are measured and
  left undrawn. And `FontStyle normal` reaches it.
- **`FontStyle normal`** draws the stereotype lines upright, where they
  are otherwise italic, and the title's lines regular, where they are
  otherwise bold. A `==` heading stays bold at 16 (k1 to k3:
  `FontStyle italic` makes every line italic). On a node with no body it
  makes the stereotype line upright and changes nothing else: an
  element's label lines are regular anyway.
- **An empty line in a node's title** (the `\n\n` before its
  description) is one regular blank at 14, drawn. In a bold title it is
  unmeasured and refused.
- **A node with no body is an element** (S4) whose stereotype line is
  upright. Its `[type]` line is regular at 12, and so is the first width
  that tells S5's two roundings apart (`c4-dep-measure12`).
- **A tab in a node's name.** C4's core samples name a node
  `bigbank-api***\tx8`. Inside a `== ` heading, a `\t` advances a fixed
  8 spaces of the heading's bold 16, which is 33.28, wherever it falls:
  the wrap cuts it out as a word of its own and measures it alone
  (927f7531's `Fission`). A line that starts with one stays at 0. Each
  stretch between tabs is cut into words and single spaces, each its own
  `<text>`, as every title line is: `one two\tx8` draws `one`, a space
  and `two`, then `x8` at 111.724, and `a\tx8 y9` draws `x8`, a space at
  84.45 and `y9` (`c4-bound-tab-words`). `***` that closes no `**` is
  drawn as written. The rule is measured on 11 names (`c4-dep-tab`) and
  the two of `c4-bound-tab-words`. A tabbed heading wider than
  `wrapWidth` breaks at its tab on 1.2026.10, which burl does not draw:
  it is refused by name. A run of two spaces is refused, as on any title
  line. Any other markup beside a tab is refused, and so is a tab
  outside a heading.

Refused by name: a node's sprite, an empty node, a node written as a
`database` or a `queue`, and a link to a node with a body (as to a
boundary, S13).

**S26. `\l` and `\r`** (T28), what C4's `Node_L`, `Node_R` and their
`Deployment_Node_` forms write in place of `\n`. Each breaks a line as
`\n` does.

- **In a group's title**, the label's lines are a block as wide as the
  widest, centered on the frame. Every line is aligned to the block's
  left edge after a `\l`, or to its right edge after a `\r`, and the
  last of them in the label decides for every line, `\n` ones included.
  That is the blind read's `Display.getWithNewlines`, with one
  alignment a display (readD), and it matches n4, n5, n7 and both orders
  of c4-dep-mixed-breaks. The
  stereotype lines stay centered on the frame. A stereotype wider than
  an aligned block is unmeasured and refused.
- **In an element**, the lines stay centered, as with `\n` (b11, b13).
  readD predicted the root's left alignment here; the captures show
  centered.
- A `~` before a `\l` or a `\r` is refused, as one before a `\n` is
  (S12), and so is a `\l` or a `\r` in a link's label, which C4 never
  writes.
- **A doubled backslash before n, l or r** (`\\n`, `\\l`, `\\r`, as the
  preprocessor hands it over) is refused by name in an element's label, a
  title and a link's label. 1.2026.8 draws `\n` there as text, on one line;
  LINE_BREAK would break after the first `\` (burl-support-2's e01 to e15).
  C4's macros split one in a Rel's label or a technology themselves, so
  those still draw (c4-esc-rel-n, c4-esc-techn-n).

**S27. `AddProperty`'s table in a node's title** (T29). C4 appends a
node's properties to its label as creole table rows: `|= Property |=
Value |` (or `SetPropertyHeader`'s columns), then `| Java Version | 8 |`
for each `AddProperty` written since the last element. `WithoutPropertyHeader`
drops the header, and its rows read `| Location |= London |`. The rows
follow the label's lines, after `\n`, `\l` or `\r`. The jar draws them as a
message label's table (11 S23): a column as wide as its widest cell,
blanks included; a `=` cell bold, in any row; rows one line at 14
(19.068) high, starting 2 below the line above; the texts row by row,
then a rule at every row's edge and every column's, in the title's
color and 1 wide. The table is centered on the frame. After a `\l` or `\r`
it sits at the block's left or right edge, as the lines do. That is
measured where the lines are wider than the table (bigbankplc-details'
`dn` and `bb2`). A table wider than an aligned block is refused, as are
a table with no line above it, a line after it, one in a bold title, and
one in an element's label (README-22, TestProperty), where the jar's
cell sizes are unmeasured. Only a line that is a row, `|` at both ends,
is refused there: `|x` and `|=` as a description are text, and draw
(x15D, x69D).

*Superseded for an element's description by S31 (2026-12-05), which
draws it; still so for a line of a title or a link's label.* A line of a
description, a title or a link's label that starts and ends
`..` and is 4 or more long is refused by name: 1.2026.8 reads it as
creole's `..title..` separator and draws a rule (burl-support's qd-g08, 31
dots; `.....`, `...x...`, `....x....`). Before 2026-11-09 burl drew the
dots. `...`, `..x`, `...and more`, `....x`, `.....x` and `..x.` are text
and are drawn, as is a line with a `<size>` in front (25 dot lines
measured on the jar by burl-support; c4-desc-dots*).

**S21. `actor`** (G2; T22), what C4's `Person` and `Person_Ext` write
under `SHOW_PERSON_PORTRAIT()`: `actor "== Admin" <<person>> as a`, with
`skinparam actor { style awesome }`. The keyword is read for the kinds
`person` and `external_person` only, whatever tags precede them, and
another kind is refused by name. Read at 149874a by a blind Sonnet read
(`ActorAwesome.java:50-109`, `USymbolSimpleAbstract.java:59-79`), every
number checked against the jar.

- **The hand-over.** `actor` is a sequence participant kind, and
  `actor Bob <<person>>` and `actor "B" as b <<person>>` are sequence
  diagrams to the jar (a3, a4, 2026-11-08) and stay with the sequence
  parser. A stereotype ahead of `as` is no sequence declaration, and a
  source whose first refusal is such a line is handed over when its
  kind is C4's (G1). Another kind there stays refused by the sequence
  parser, though the jar draws it as a description (a1).
- **The figure.** It is 54 + 2t wide and 60 + 2t tall, where t is the
  border width, 0.5. The head is a circle of radius 16, centred on the
  box, its top t below the figure's top. The shoulders are one path 32 + t
  below the figure's top, from the collar's middle round the right
  shoulder, down, along a bottom rounded by 8, and back round the left.
  The shoulder is 16 and the collar 4. Both are filled and stroked with
  the paints of the stereotypes for the `actor` keys (S19). A dashed or
  thicker border, and a style other than `awesome`, are refused by name.
- **Size.** The stereotype lines, the figure, then the label's lines,
  stacked. The width is the widest of the three: a stereotype line is
  its text and 2, and a label line is its text. Every line is centred on
  that width. The label is wrapped as a rectangle's is (S4). A line's
  height is its ascent and descent added in float (FileFormat's
  `getStringBounds`; the commit before this section's, a7c4c1f6). The
  evidence is that this height is bit for bit Java's at sizes 12, 14 and
  16 (burl-support-3's pass on a7c4c1f6). One page shows it: the figure
  over one bold 16 line is 1.149889 inches to the jar, and 1.149890 summed
  in double (`-narrow`). Elsewhere it moved a sixth-decimal `.dot` size
  to the jar's twice. It also moved two fourth-decimal coordinates, where
  the old value and the new both print as the jar's three decimals, so
  those two are no evidence either way.
- **Order.** The head, the shoulders, the label's lines, then the
  stereotype lines.
- **Extent.** The head's, an ellipse's from its corner to 1 short of its
  far one. The shoulders' path, by every point. Each label line from its
  text's start to its end. Each stereotype line 1 wider on both sides,
  its text and room. Vertically, each line is counted as a link label's
  text is (S9). The text sits outside the figure, so it reaches the
  page's edges: a stereotype line at the left edge puts the page's 6 one
  before its text (`-stereo-left`).
- **Not drawn.** A C4 sprite in an actor's label, which the jar draws on
  no fill (C4's own Person with a sprite writes a rectangle under the
  portrait, `-sample`), and a `StereotypeFontSize` of the actor's that
  differs from the rectangle's.


**S32. A plain component is the jar's UML2 component** (G6; plan 2290
P1a, measured 2026-12-06 on 1.2026.10). Its name is in the 14 pt regular
face, one `<text>` per `\n` line, black, at the box's left + 15. The
first baseline is 34.966 below the box's top, and each further line
19.068 below the last. The box is the widest line + 40 wide and 30 +
19.068 per line high (49.068 for one line, 68.136 for two), filled
#F1F1F1, stroked #181818 at 0.5, with corners of 2.5. Its icon, in the
same paint, is a 15 x 10 rect at the box's right - 20 and top + 5, and
two 4 x 2 tabs at the box's right - 22, top + 7 and top + 11
(`USymbolComponent2`'s `drawComponent2` and `getMargin`, `Margin(15, 25,
20, 10)`, at a00eddaf: the text 15 in and 20 down, the box 40 wider and
30 taller than it). Each node
goes to dot as a fixed-size rect of the box's size, as C4's do (S2).
The page's margins and the entity's `<g class="entity">` wrapper are
C4's. Refused by name, unmeasured in P1a: a component with a stereotype
or a colour (`component A <<svc>>`, `component [Web Server] #Yellow`), a
diagram of one component (laid out without dot, as C4's one-element
diagram is), and every other element keyword (`node`, `file`, `stack`,
and so on), each named "<keyword> in a description diagram".

**S33. A plain link is drawn as C4's links are, with its own head**
(G6; P1a). dot places it: `--` and `-->` are length 2 (one rank apart),
`-` and `->` length 1 (the same rank, laid out side by side), as for
C4's `_Neighbor` kinds (S15). The path is dot's own, stroked #181818 at
1. `..>` is dashed 7,7. A `>` head is a filled #181818 polygon: its tip on the
path's end, its base corners 9 back and 4 either side, and a notch 5
back from the tip (k01: `31.55,115.66 35.55,106.66 31.55,110.66
27.55,106.66`). `<--` draws the same
head at the path's start. A label is 13 pt, at dot's label position, as
a C4 link's label is (S7). Refused by name, unmeasured in P1a: a link
with a colour or a style (`-[#red]->`), any other head (`--o`, `--*`,
`-->>` outside C4's form), and a link to a component never declared
except by `[x]`.

**S34. `remove`, `hide` and `restore`** (G7; plan 2290 P1b, measured
2026-12-06 on 1.2026.10, with the jar's `.dot` captured through the
shim). The filters are read at the end, over the whole diagram, in source
order: `remove *` then `restore $tag1` leaves only the elements tagged
`$tag1` (-30), and `remove C1` before a link `C1 -- C2` still drops C1
and the link (q7). A **removed** element is not in the diagram at all: no
dot node, and no link to or from it, so the rest is laid out as if it
were never written (-25, -28: two components and one become one node).
A **hidden** element is laid out as before, its node and its links in
dot, and nothing of it is drawn: not its box, not its links, though the
page keeps its room (-24 and -27 are 169 wide, as with it drawn). A
**restored** element is as if never removed; `restore` undoes `remove`
only, and a hidden element stays hidden (q5: `hide $t` then `restore C2`
draws only C3). `@unlinked` is read over every link in the diagram,
those written after the filter included (q1), and a link whose far end
another rule removes does not count (q9: `A -- B`, `remove B`, `remove
@unlinked` removes A too; the jar's `isAloneAndUnlinked`). A target that
matches nothing does nothing (q8), and `hide *` draws an empty page of
the full size (q6). Since P2b the rule is the class path's too,
`ElementFilter` (14 S31): over the removes and restores, then over the
hides, the last rule that applies decides. A
diagram left with one element after a `remove` is still laid out by dot
(-28 draws 77 x 70), unlike one with one element written. Refused by
name, unmeasured in P1b: a filter on a link, a `hide` or `remove` of a
stereotype (`<<s>>`), and every other `hide`/`show` form
(`hide stereotype` keeps its C4 meaning).

**S35. A component with a body is a composite** (G6 with `{`; plan 2290
P1c, measured 2026-12-06 on 1.2026.10 on component-diagram-21 and -22
and probes r1-r5, with the jar's `.dot` through the shim).
`component A { ... }` opens a composite, and the components declared
before its `}` are its members, nested to any depth. A composite with at
least one member is a dot cluster, written as C4's boundaries are
(`cluster<N>p0`, `cluster<N>`, `cluster<N>p1`), with a fixed-size title
table as its label. It is drawn as a frame on dot's cluster box, stroked
#181818 at 1 and unfilled, with corners of 2.5. Under the default
`componentStyle uml2` the frame carries the component icon in the same
stroke, unfilled (its 15 x 10 rect at the right - 20 and top + 5, and
the two 4 x 2 tabs at the right - 22, top + 7 and + 11), and the
composite's name is bold 14, centred on the frame, its baseline 27.966
below the frame's top. A name wider than the frame overhangs it, still
centred (r4: `LongTitle`, 64.963 wide, in a frame 80 wide). A composite
with no member (`component "A.1" {` then `}`) is not a cluster: it is a
plain component, laid out and drawn as one. A component written
`component X [` with lines and then `]` takes those lines as its label
(-21's `A.5`), and one whose brackets hold nothing is a box of the
margins alone, 40 x 30, with no text (-21's `A.6`).

**S36. `componentStyle rectangle` and `BackgroundColor transparent`**
(P1c, -22, r2). Under `skinparam componentStyle rectangle` a component
is its box alone, with no icon and margins of 10 on every side (the text
10 in and 10 + its ascent down; the box 20 wider and 20 taller than the
text, 20 x 20 when empty). A composite's frame has no icon, and its name's
baseline is 16.966 below the frame's top. An interface keeps its circle
(-15, h03: P2e). `componentStyle uml2` is the default and changes
nothing. `skinparam BackgroundColor transparent`
writes no background on the page. Every other skinparam stays refused
by name in a component diagram (`componentStyle uml1` draws another
shape, unmeasured); -19's stereotypes and its component and
interface skinparams are S44's.

**S37. A node is the jar's `USymbolNode`** (G8; P2a). Its text block
has a component's margins, 15, 25, 20 and 10, so the box is 40 wider
and 30 taller than its left-aligned name (14 pt, regular). It is drawn
as a polygon from (0, 10) to (10, 0), (w, 0), (w, h - 10), (w - 10, h)
and (0, h), then three lines: (w - 10, 10) to (w, 0), (0, 10) to
(w - 10, 10), and (w - 10, 10) to (w - 10, h). All are filled #F1F1F1
(the polygon) and stroked #181818 at 0.5 (`USymbolNode.drawNode`,
`getMargin`, at a00eddaf). The jar adds a `UEmpty(10, 10)` below the
box, which counts in the page's extent; the page's size is otherwise
taken as it is for a component. A node goes to dot as a fixed-size rect
of the box's size. Nodes and components mix freely in one diagram. A
node with a stereotype or a colour, and every other element keyword
but `file` (S45), stay refused by name; a node with a body is S45's.

**S38. `..`, `~~` and `==`** (G8; P2a). As `--` (length 2, no head), with
the path dashed 7,7 (`..`), dashed 1,3 (`~~`), or stroked at 2 (`==`).
A label is drawn as on any plain link. A link to an element never
declared declares it an interface, a circle, since P2b (G9, S39).

**S39. An interface is the jar's circle** (G9; P2b). It is the class
path's circle (14 S28), one drawing shared by both paths
(`Render::InterfaceCircle`): an 18 x 18 node, a circle of radius 8 about
its middle, filled #F1F1F1 and stroked #181818 at 0.5, and its name at
14 pt, centred on the node, its top 8 below the node. Its extent is the
circle to its centre ± 8, less 1 at the far side, and the name's text.
In dot the node is a fixed-size 18 x 18 rect, unless its name is
**shielded** (`EntityImageDescription.getShield`). It is shielded when
no other element is joined to it by two links and no visible link of
length 1 touches it. Then dot gets a plaintext table whose middle
cell, port `h`, is the 18 x 18 node, with margins of `(w - 18) / 2` left
and right (w the name's width, the margin at least 0.5) and the name's
height, 19.068, above and below. Its links name the port (`sh0007:h`).
i1 and i4 are shielded; i3 and i6, with a link of length 1, are not.
**S40.** The class path draws a shielded circle since C8b (14 S28, measured
on c8b-w01), and both paths draw the circle through the shared piece,
the class pages byte for byte as before. Refused by name, unmeasured: an
interface with a stereotype, a colour or a body, a double-decorated link
of length 1 to one, and the lollipop forms (`-(`, `)-`).

**S41. A plain link's style** (plan 2290 P2c, measured 2026-12-07 on
1.2026.10 on deployment-diagram-11 to -16, with the jar's `.dot` through
the shim). A plain link's arrow may carry a bracket after its first
dash, `-[...]->`, of comma-separated items: one colour `#c`, or several
`#a;#b;#c`; `bold`; `dashed`; `dotted`; `hidden`; `plain`; and
`thickness=N`. After its far end it may carry an inline style,
`#c;line.bold;text:c`, of `;`-separated items: `#c` or `line:c` (the
line's colour), `line.bold`, `line.dashed`, `line.dotted`, and `text:c`
(the label's colour). None of it reaches dot: the edge is written as an
unstyled one's. It is drawn so:
- **Colour** strokes the path and fills and strokes the head. Several
  colours draw the path once per colour, the k-th moved (2k, 2k), and
  the head once in the first (-13's `#blue;#yellow;#green`). A bracket
  colour leaves the label black; `text:c` colours the label.
- **Width:** `bold` is 2 and `thickness=N` is N, for the path and the
  head's stroke both (the head's points are unchanged). Unstyled is 1.
- **Dash:** `dashed` is 7,7 and `dotted` 1,3, on the path; the head is
  solid. `plain` is solid.
- **`hidden`**: laid out as any link, its edge and its label's table in
  dot, and nothing of it drawn, not even its `<g class="link">`. Its
  path and its label still reach the page's extent, as if drawn (probe h1:
  a long label on a hidden link widens the page to 542 from 132).
- Each colour's copy reaches the page's extent (probe h2, three colours).

Items combine (-15: `#green,dashed,thickness=4`). The colour copies are
drawn in order: the first colour's path, its head, then the rest. A plain
link's label is one text per line, not wrapped, as a plain component's
name is (S32). Refused by name, unmeasured: any other item, a colour
without `#` or naming none, an inline style on a link with a bracket, and
an inline style on a `..`, `~~` or `==` link.

**S42. The page's chrome** (PAGECHROME, burl-smalls, measured 2026-12-07 on
1.2026.10: pc-c4-header, pc-legend, pc-footer, pc-caption,
pc-c4-footer-version; the class page's too, 14 S4). A Svek page is wrapped
as `DiagramChromeFactory.create` wraps any diagram, the same jar code the
sequence page's chrome follows (08 T159-T165), so the shard shares it: the
legend first, then the title above, the caption below, and the header and
footer on top and at the bottom together (`Render::Chrome.canvas`), each
layer centring what it wraps, with the image margins taken off again (a
Svek page has only its own 5 right and below). A legend that is no table
sits where a table legend does (its style's margin 12 round the bordered
block), its lines set inside its rect as the sequence page sets them. The
header and title are drawn before the diagram and the caption and footer
after it (`DecorateEntityImage` draws its top block, the original, then its
bottom one). Under `skinparam defaultTextAlignment center` a header is
centred, not on the right, on every page (probed on sequence, description
and class pages); a header of more than one line there is refused by name,
its lines' alignment unmeasured. `%version()` answers `1.2026.10`, the
picture oracle's (C4's footer writes it; 09).

**S43. Ports on a composite component** (plan 2290 P1d, read at a00edda
with `javap` and measured 2026-12-07 on 1.2026.10: component-diagram-32
to -35, and probes q1 to q6, r1 to r3, m1 to m7 and u1 to u9). Inside a
composite's body (S35), `port X` and `portin X` declare an input port
and `portout X` an output port, each an element links may end on.
1.2026.10 lays them out as a state composite's entry and exit points
(plan 1355 S9), with three differences that `ClusterDotString.hasPort`
makes:
- **dot.** The cluster has no `p0`/`p1` protections. Its inputs are ranked
  `source` and its outputs `sink`, each rank's nodes written after it,
  then a blank line, then the rank chained, `a->b->c [arrowhead=none];`
  (one port: `a [arrowhead=none];`), and its last port linked to the
  title's point, `c->zaent<uid>;`, where `uid` is the composite's number
  among the elements and composites in source order. The `ee` cluster has
  `label=""`, its members and nested clusters, and then that point as a
  node carrying the title's table, `zaent<uid>
  [shape=rect,width=.01,height=.01,label=<table>];`. A port is a 12 x 12
  rect, or a padded table when its name is wider than 40 (as an entry
  point's, plan 1355 S9), and a link to it names its port, `sh0010:P`.
- **The frame** is `FrontierCalculator`'s, as a state composite's is: the
  union of its normal members and nested frames, stretched to each port's
  centre; a side no port lies on goes back to dot's; a side pushed out 18
  when a port on an edge across it lies within 18 of it, unless a port
  sits in that corner; at least the title's width plus 10 wide, centred,
  and not left of the frame it started from. It is computed once to
  measure the page and again to draw it, from the measured frame; when
  the two differ (a title wider than the ports' frame, u1 to u9) the page
  reaches past both frames, unmeasured. The title is centred on the new
  frame, its table's top 5 below the frame's top; the component icon
  keeps its place at the frame's top right.
- **A port** (`EntityImagePort`) is drawn among the entities, in source
  order, after every frame (r3, a port written after its members): its
  name, 14pt, centred on it, ending 12 above its top when its top is above
  the frame's centre, otherwise starting 12 below its top; then a 12 x 12
  rect at dot's node corner, filled `#F1F1F1`, stroked `#181818` 1.5 wide.

Refused by name, unmeasured: a port outside a composite component, a
link between two ports of one composite, a composite whose ports' frame
does not settle (its two passes differ), a port in a C4 boundary (a
node's body takes ports since S45), and a port with a stereotype, a
colour or a label of its own. A link to a composite with ports is
refused at the link, as any link to a
composite is (S35).

**S44. A plain component's stereotypes, and the component and interface
skinparams** (plan 2290 P1c2, measured 2026-12-07 on 1.2026.10:
component-diagram-19, and probes a01 to a05, b01 to b09, c01 to c09, d01
to d07 and e01 to e07).
- **Stereotypes.** A plain component may carry `<<s>>` after its name or
  alias, several in a row, `[x] <<s>>` too, spaces inside the brackets
  dropped (`<< Apache >>` is `«Apache»`). Each is one line `«s»` above
  the name, italic, in the component's font and size, counted 2 wider
  than its text, as S19's are (d01 to d04, d07). They reach dot only
  through the node's size. `hide stereotype` drops them (e05).
- **`skinparam component`**, as a block or as `componentX`, reaches
  plain components alone: a node keeps its paint (e02), and an
  interface its font (-19's `Data Access`). `FontSize N` sizes the name
  and the stereotype lines. `FontName Courier` writes
  `font-family="Courier"` on them, their spaces as NBSP as a monospace
  text's are, and is measured as Hack, upright and italic alike: the
  oracle's fontconfig resolves Courier to its monospace (`Web Server`
  at 14 is 84.287, ten of Hack's 8.429).
  `BackgroundColor` fills and `BorderColor` strokes the box and its icon,
  the width kept; `BackgroundColor<<s>>` and `BorderColor<<s>>` do so
  for a component carrying `s`, over the unqualified key (d05).
- **Arrows.** `ArrowColor`, in the component block or alone (e03),
  strokes every link's path and fills and strokes its head.
  `ArrowFontColor` colours every link's label. `ArrowFontName Impact`
  writes `font-family="Impact"` on the labels, measured as the default
  sans: the oracle has no Impact, and its widths are sans's (c05).
- **`skinparam interface`** `BackgroundColor` fills and `BorderColor`
  strokes every interface's circle (c08, c09).

Refused by name, unmeasured: any other font name, and a font name on a
key other than these two; any other key of these blocks, and any
other qualified key; a stereotype on a composite (d06), a node, an
interface or a port; a component two of whose stereotypes a qualified
key colours; and the component skinparams above when the diagram has a
composite component, whose frame they fill and whose title they set in
bold (e01).

**S45. A node with a body, its ports, and `file`** (plan 2290 P2d,
measured 2026-12-07 on 1.2026.10: deployment-diagram-45 to -48, and
probes f01 to f11).
- **`file X`** (`file "L" as f` too) is the jar's `USymbolFile`: its
  name, 14 pt, left-aligned as a component's (S32), with margins of 10
  on every side, goes to dot as a fixed-size rect of the box's size. It
  is drawn as a path from (0, 2.5) down to (0, h - 2.5), round a 2.5
  corner to (2.5, h), across to (w - 2.5, h), round to (w, h - 2.5), up
  to (w, 10), to (w - 10, 0), and back to (2.5, 0) round the first
  corner; then the fold, from (w - 10, 0) down to (w - 10, 7.5), round
  a 2.5 corner to (w - 7.5, 10) and across to (w, 10). Both are filled
  #F1F1F1 and stroked #181818 at 0.5.
- **`node X {`** with members is a dot cluster written as a composite
  component's is (S35), and ports in it as in one (S43): the composite
  rules hold for a node's body, with two differences. Its title table is
  the bold name's width plus 60 wide and 5 taller than a composite
  component's (`node`: 35.378 of text, 95 x 19). Its frame is drawn as
  a node is (S37), stroked at 1 and unfilled: the polygon and its three
  lines on dot's cluster box (or the ports' frame, S43); and its name,
  bold, its baseline 27.966 below the frame's top, as a uml2 composite
  component's (S35), centred 4 left of the frame's centre (26 of the
  table's 60 on its left).
- **A composite's title line is one text**, a node body's or a composite
  component's, not cut into words, as a plain component's name is not
  (S32; f07, f11).

Refused by name, unmeasured: a node body with no member, a `file` with
a body, a stereotype or a colour, a file named alias-first (`file f1 as
"File 1"`), and a node body under
`componentStyle rectangle` or the component skinparams (S36, S44).

**S46. `card` and `package`** (plan 2290 P3a, measured 2026-12-07 on
1.2026.10: deployment-diagram-49 and -51, and probes j01 to j08).
- **`card X`** (`card "L" as a` too) is the jar's `USymbolCard`: its
  name, 14 pt, left-aligned as a component's (S32), with margins of 10
  left and right and 3 above and below, goes to dot as a fixed-size rect
  of the box's size, and is drawn as a rect with corners of 2.5, filled
  #F1F1F1 and stroked #181818 at 0.5, then its name.
- **`package P {`** with members is a dot cluster written as a composite
  component's is (S35): its title table is its bold name's width, 14
  high. It is drawn as the jar's folder on dot's cluster box, a path
  stroked #000 at 1.5 and unfilled: from (2.5, 0) to the tab's end
  (t - 2.5, 0), where t is the name's width plus 6, round a corner of
  3.75 to (t, 2.5), down the tab's slope to (t + 7, h_t), where h_t is
  the name's line height plus 6, across to (w - 2.5, h_t), round a
  corner of 2.5 to (w, h_t + 2.5), down to (w, h - 2.5), and round the
  other three corners of 2.5 back to the start; then the line under the
  tab, from (0, h_t) to (t + 7, h_t), as stroked; then the name, bold,
  4 in, its baseline 2 below the top plus its ascent. Packages nest.

Refused by name, unmeasured: a package with no member, a package name
of more than one line, a card named by a quoted label alone (`card
"L"`), a port in a package, a card or package with a
stereotype or a color, and a package under `componentStyle rectangle`
or the component skinparams (S36, S44).

**S47. A link first from a name nothing declares** (plan 2290 P2f,
measured 2026-12-07 on 1.2026.10: component-diagram-04 and -10, and
probes h01, h02 and h09). A link whose ends are a `[L]` and a name
nothing declares (`DataAccess - [First Component]`, `Interface1 <--
[Component]`) makes that name an interface, as G9 says, whichever end
it is written at. `<-` is `<--` of length 1 (component-diagram-10). The hand-off (G1) takes a source whose first
catch-all is such a link, as it takes one from a `[L]`. A link between
two names nothing declares is not one (`A -> B` stays the sequence
path's).

**S48. Direction arrows on a plain link** (plan 2290 P2f, measured
2026-12-07 on 1.2026.10: component-diagram-11 and -12, and probes h03,
h04, h05, h07, h08 and h10 to h14).
```
    arrow        += [ "<" ] , body , dir , body , [ ">" ] ;
    body          = "-" , { "-" } | "." , { "." } ;
    dir           = "left" | "le" | "l" | "right" | "ri" | "r"
                  | "up" | "u" | "down" | "do" | "d" ;    (* any case *)
```
A plain link's arrow may name a direction between its dashes or dots,
one body each side, `<` and `>` heading the near or the far end as
without one: `-left->`, `-u->`, `.up.>`, `<-down-`, `-LEFT->`. Its
length is its dashes or dots on both sides, and the direction works as
C4's (S15): `left` and `right` force the length to 1 (minlen 0),
`up` and `left` swap the ends in the `.dot` text with their heads, so
`[A] -left-> x` is `sh_x->sh_A` with its head still on x; `-up-->` is
minlen 2. An interface touched by a link of length 1 has no shield
(S39). `left to right direction` turns the page as it turns any (T15);
the arrows' `.dot` text is unchanged (component-diagram-12). The jar
refuses any other word there (`-lef->`, h15), and so does the shard,
as an arrow it does not draw. Refused by name: an arrow headed at both
ends (`<-left->`), as without a direction (G6).

**S49. `database`, `storage`, `folder` and `frame`** (plan 2290 P4a,
measured 2026-12-07 on 1.2026.10: probes k01 to k13, read against
`USymbolDatabase`, `USymbolStorage`, `USymbolFolder` and `USymbolFrame`).
Each is a leaf, `x X` or `x "L" as a` as a card is (S46), and a body,
`x X {` or `x "L" {` with members, as a package is.
- **A leaf** goes to dot as a fixed-size rect of its box: its name,
  14 pt, left-aligned as a component's (S32), inside the shape's margins
  (left, right, top, bottom). It is filled #F1F1F1 and stroked #181818
  at 0.5, then its name is drawn at the left and top margins.
  - `database`: 10, 10, 24, 5. It is drawn as C4's cylinder (S17), and
    its extent reaches 10 past its box to the right and below.
  - `storage`: 10 all round. It is drawn as a rect with corners of 35.
  - `folder`: 10, 20, 13, 10, with a tab 40 by 15 above the name.
    The box is the larger of 70 and the name's width plus 30 wide. It is
    drawn as a package's outline (S46) with corners of 2.5, a tab 46 wide
    and 21 high, and the line under the tab, all at 0.5 and filled. The
    name's top is 15 below the top margin.
  - `frame`: 15, 25, 20, 10. It is drawn as a rect with corners of 2.5,
    then an open corner line from (w/3, 0) down to (w/3, 5), to
    (w/3 - 7, 12) and across to (0, 12).
- **A body** is a dot cluster written as a package's is (S46). Its
  title table is its bold name's width, and 14 high, or 29 for a
  `database` (`suppHeightBecauseOfShape`, 15). It is drawn on dot's
  cluster box, unfilled, then its name, bold.
  - `folder` is drawn exactly as a package is (S46).
  - `database`: the cylinder, stroked #181818 at 1. The name is
    centered, its top 22 below the box's top.
  - `storage`: a rect with corners of 35, stroked #181818 at 1. The name
    is centered, its top 7 below the box's top.
  - `frame`: a rect with corners of 2.5, stroked #181818 at 1, then the
    corner line from (t, 0) down to (t, h_t - 10), to (t - 10, h_t) and
    across to (0, h_t). t is the name's width plus 10 and h_t the name's
    line height plus 3. The name is 3 in, its top 1 below the box's.

  Bodies nest in each other and in packages.
- **A folder leaf's magnetic border** (`USymbolFolder.getMagneticBorder`,
  k12, k13) moves a link's end that dot put on the folder. Where p is the end
  relative to the folder's top-left, the tab is 46 wide (w_t) and 21
  high (h_t):
  - beside the tab (x >= w_t, 0 <= y <= h_t), or on the top past the
    tab's step (y <= 0, x >= w_t + 7), the end moves down by h_t;
  - on the top in the step (y <= 0, x >= w_t - 7), it moves down by
    h_t times (x - (w_t - 7)) / 14 (k13: an end 50.63 in moves 17.45).

  The end's control point moves with it (`DotPath.moveEndPoint`), so
  the head is drawn from the moved end. A link that starts on a folder
  moves the same way. If that move is as long as the link's whole first
  piece, the jar drops the piece (`moveStartPoint`); that case is
  unmeasured and refused.
- **The hand-off** (G9): a `storage`, `folder` or `frame` leaf line is a
  plain element's, as a `card` line is. The jar draws `folder f` alone as
  a DESCRIPTION diagram (t01 to t03). A body first is taken on the same
  terms as a package line, only when a plain element's line follows:
  with a class in it the jar draws a CLASS diagram (t05 to t07), with a
  `[L]` a DESCRIPTION one (t08 to t10). The sequence parse refuses a
  `database` body as no declaration, not at its catch-all, and that
  refusal counts too. `database d` alone is a sequence participant, to
  the jar (t04) and here.

Refused by name, unmeasured: a body with no member, a name of more than
one line, one named by a quoted label alone, a `storage`, `folder` or
`frame` with a stereotype or a color, a port in a body, and a body under
`componentStyle rectangle` or the component skinparams, as a package is
(S46). A `cloud` is S50's.

**S50. `cloud`** (plan 2290 P4b, measured 2026-12-07 on 1.2026.10:
probes c01 to c10 and t01 to t03, read against `USymbolCloud`,
`CoordinateChange` and `java.util.Random`). A cloud is a leaf, `cloud X`
or `cloud "L" as a`, and a body, `cloud X {`, `cloud "L" {` or `cloud {`
with members, on S49's terms but for these:
- **Its margins** are 15 all round. A leaf's box is its name and those.
- **Its outline** is drawn from one `java.util.Random`, seeded with
  `(long) w + 7919 * (long) h` from the box's width and height, and every
  number below comes from it in order (`nextDouble`, as JDK 21 computes
  it: 26 bits and 27 bits as one 53-bit fraction, from the 48-bit
  generator). A bubble is 11, or 1/16 of the longer side when that is
  larger. The bubbles run along a box 8 in from the cloud's. When the
  cloud is over 100 both ways, each corner is cut 7 back along both sides
  and the cut's end is a point of its own (c04). Each side is bowed out
  at its middle by 1 to 1 + min(12, 0.8 bubble). Each half of it then
  gets as many points as whole bubbles fit its length (two when none
  does), evenly spaced and each moved right and down by up to a fifth of
  a bubble. Consecutive points, the last back to the first, are joined
  by cubics whose control points sit at a fraction f of 0.25 to 0.35
  along and 1 - f along, each bowed out by 0.4 to 0.55 of the length.
- **Its extent** reaches every point of the outline, control points
  included (`UPath`'s bounds), and no further.
- **A leaf** is filled #F1F1F1 and stroked #181818 at 0.5, with its name
  at the margins. It has no magnetic border.
- **A body's** title table is as a storage's. It is drawn unfilled and
  stroked #181818 at 1, and its name, bold, is centered with its top 13
  below the box's.
- **An untitled body**, `cloud {` (c03, c10), is named `..1`, as the jar
  names it; a second is `..2` here, unmeasured. Its dot cluster has
  `label=""` and no title table, and no name is drawn. An untitled
  `database`, `storage`, `folder` or `frame` body is unmeasured and
  refused by name.
- **The hand-off** (G9): a `cloud` leaf line is a plain element's, and
  unlike `database` it is no sequence participant: `cloud c` before
  `c -> d` is a DESCRIPTION diagram (t03). A lone cloud is DESCRIPTION
  too, laid out without dot, and refused as a diagram of one element
  (c05). A body round a class, titled or not, is a CLASS diagram (t01,
  t02), as S49's are.

Refused by name, unmeasured, as S49 refuses them: a body with no member,
a name of more than one line, one named by a quoted label alone, a
cloud with a stereotype or a color, a port in a body, and a body under
`componentStyle rectangle`.

**S51. An actor as a stick man** (plan 2290 U1a, measured 2026-12-08
on 1.2026.10, read against `ActorStickMan` and `USymbolSimpleAbstract`
at a00eddaf). An actor in the default style, which is the stick man
(G10), is S21's actor with another figure:
- **The figure** is 27 wide and 60 tall: a 16 head over a 27 body,
  arms 13 out each way 8 below the neck, and legs from the body's foot
  13 out and 15 down, with T (0.5) of room round it and 1 below. Its
  box is the figure over its label's lines, as wide as the wider, with
  the figure centered in it and the lines left-aligned in a block
  centered under it (c04). The head is drawn T below the box's top, an
  ellipse filled #F1F1F1 and stroked #181818 at 0.5. The body, arms
  and legs are one path, unfilled, from 16 + T below the top, with each
  stroke its own move.
- **Its extent** is S21's: the head's ellipse from its corner to 1 short
  of its far one, every point of the path, and the label's lines, so the
  head's top lands on the page's margin (use-case-diagram-03: the box at
  5.5, the head at 6).
- **Its node** is a rect of the box's size, and it has no margins.

**S52. A use case** (plan 2290 U1a, measured 2026-12-08 on 1.2026.10,
read against `USymbolUsecase` (`EntityImageUseCase` is `@DeadCode`),
`TextBlockInEllipse`, `Footprint`, `ContainingEllipse` and
`SmallestEnclosingCircle` at a00eddaf). A use
case is an ellipse round its label's lines, which are centered:
- **The ellipse.** Take the label's block, the widest line by the
  lines' total height, and its ratio a, height over width, held to 0.2
  to 0.8. Each line gives four points, the corners of its own box, as
  wide as the line and one line high, from 1.5 under one line's height
  above its baseline. Divide each point's y by a, drop points already
  seen, and find the smallest circle round them all, in the jar's
  order (Welzl's recursion over the points as they came, with its
  three-point circle as `Circle.getCircle` writes it). The ellipse is
  2r + 6 wide and 2ra + 6 tall. Every use case in the census matches to
  the thousandth: usecase1 45.736 by 16.483, `Another usecase` 75.603
  by 17.521 (a held to 0.2), `Last\nusecase` 36.836 by 27.611.
- **The label** is placed by the circle's center, scaled back by a: the
  block's corner is at half the ellipse's size less that center, and
  2 higher.
- **It is drawn** filled #F1F1F1 and stroked #181818 at 0.5, with its
  label's lines over it.
- **Its node** is an `ellipse` of the ellipse's size, and it has no
  margins. Its extent is the ellipse's.

**S53. An actor's style, its business mark, its stereotypes and its
color** (plan 2290 U1b, measured 2026-12-08 on 1.2026.10, read against
`ActorHollow`, `ActorStickMan` and `USymbolActorBusiness` at a00eddaf).
- **`skinparam actorStyle awesome`** draws every plain actor as S21's
  figure, with S51's box and extent rules (use-case-diagram-04).
- **`skinparam actorStyle hollow`** draws it as one closed path, filled
  as the head is (use-case-diagram-05). The head is 9 across, and the
  body hangs 2 below it: 25 wide and 21 tall, arms 5 thick, the trunk 6
  thick, and legs 6 thick at 45 degrees (`ActorHollow`'s path, point for
  point). The figure is 25 + 2T wide and 32 + 2T tall. Its head and path
  start T below the box's top.
- **A business actor** (`actor/`, `:L:/`) is S51's stick man in any
  style (`USymbolActorBusiness` keeps `STICKMAN_BUSINESS`), with a chord
  across its head. The chord runs from the head's circle point at
  pi/4 + 21pi/64 to its point at pi/4 - 21pi/64, radius 8, stroked as the
  head is (use-case-diagram-24: (-1.944, 7.76) to (7.76, -1.944) from the
  head's center).
- **Its stereotypes** are S21's: italic lines centered above the figure,
  each with 1 of room each side, so the box is 2 wider than the widest
  (use-case-diagram-13's `User << Human >>` is 61.29 wide), and drawn
  after the label.
- **Its color.** `#c` fills the figure, `line:c` strokes it, and `text:c`
  colors the label. `line.bold` strokes at 2, `line.dashed` at 1 with
  dashes 7,7, and `line.dotted` at 1 with dashes 1,3. The stroke's width
  is the figure's T, so a bold stick man is 30 wide and 63 tall and its
  label 3 lower (use-case-diagram-26's `b`).
T is 0.5 in S51 because 0.5 is the default stroke.

**S54. A business use case, and a use case's stereotypes and color**
(plan 2290 U1b, measured 2026-12-08 on 1.2026.10, read against
`USymbolUsecase` and `RotatedEllipse` at a00eddaf).
- **A business use case** (`usecase/`, `(L)/`) widens its block by 7 each
  side (`TextBlockMarged`), which changes S52's fit three ways: the ratio
  a is taken over the wider block, the lines sit 7 further right, and the
  points begin with the wider block's corners (0, 0) and (w, h), which
  `Footprint` records for the `UEmpty` the margin draws. All four of
  use-case-diagram-23's ellipses match to the thousandth. The use case is
  crossed by a line drawn after the ellipse.
  The line's ends lie on the ellipse scaled by 0.99, at angles -t1 and
  -t2, where t1 is 20 degrees. t2 is the angle that `RotatedEllipse`
  rotated by pi/4 pairs with t1: with a = (w/2) cos(pi/4), b =
  (h/2) sin(pi/4), and z the x of t1's point on the rotated ellipse,
  t2 = -acos(2az / (a^2 + b^2) - cos t1). A point at angle t on an
  ellipse w by h is (w/2 + (w/2) cos t, h/2 + (h/2) sin t) from its box's
  corner (use-case-diagram-23: (147.919, 18.922) to (129.83, 37.01)).
- **Its stereotypes** are italic lines above the label, centered with it,
  inside the block the ellipse is fitted round. A stereotype line's box has
  1 of room each side (as S53's does): the room widens the block, so it
  counts in the ratio a and the centering, but S52's points are the
  text's own corners (use-case-diagram-13: `(Start) << One Shot >>` is
  97.036 by 54.294, and neither reading alone gives it).
- **Its color** is S53's, and leaves the fit unchanged
  (use-case-diagram-26's `c` and `d` are S52's size).

Refused by name, unmeasured: a business or decorated line in another
form (`actor/ A <<s>> as B`, a stereotype before `as`), a second
declaration with a business mark, stereotypes or a color, an element
color part other than S53's, two line styles, a line style on an
awesome actor, and `actorStyle` other than awesome or hollow.

**S55. The leaf-keyword boxes** (plan 2290 USYM, measured 2026-12-08 on
1.2026.10, read against `USymbolRectangle`, `USymbolArtifact`,
`USymbolStack`, `USymbolHexagon`, `USymbolProcess`, `USymbolAction`,
`USymbolQueue`, `USymbolCollections` and `USymbolLabel` at a00eddaf).
Each is a rect to dot of its text block and these margins (left, right,
top, bottom), filled #F1F1F1 and stroked #181818 at 0.5, its text as a
plain component's:
- **`rectangle` and `agent`**: 10 all round, a box with corners of 2.5.
- **`label`**: 10 all round, its text alone.
- **`collections`**: 8, 12, 8, 12: two boxes 4 short each way, the back
  one 4 right and down, its text centered in the front one.
- **`queue`**: 5, 15, 5, 5, C4's drum (S17).
- **`artifact`**: 10, 20, 13, 10: a box and a tab 12 by 14, 17 in from
  its right and 5 down, its corner folded 6.
- **`stack`**: 25, 25, 10, 10: a fill 15 in each side with no line, and
  an open-topped path over it, a 15 wing each side and corners of 2.5.
- **`process`**: 20, 20, 10, 10: a polygon with a point 10 out at the
  right's middle and one 10 in at the left's.
- **`action`**: 10, 20, 10, 10: the same, with a straight left side.
- **`hexagon`**: dot's `hexagon`, twice its text's width and 10 taller
  than its text, its outline dot's own polygon, read back.

Their extent (`LimitFinder`): a box's from 1 above and left of its
corner to 1 short of its far one, an artifact's 6 further right; a
queue's its box, a stack's 1 higher, its fill being a box; a process's,
an action's and a hexagon's their box and 10 more each side. A label's
text counts, as a link label's does.

**S56. The figures, and `circle`** (plan 2290 USYM, measured
2026-12-08 on 1.2026.10, `USymbolBoundary`, `USymbolControl`,
`USymbolEntityDomain` at a00eddaf). `boundary`, `control` and `entity`
are drawn as S51's actor is, a figure centered over its label's lines,
as wide as the wider: the figure 32 tall and 49 wide for a boundary, 32
for the others. A boundary is a bar 4 in, from 4 to 28 down, a line from
its middle 17 out, and a circle of radius 12 at 29 from the bar; a
control a circle of radius 12 at the middle under an arrowhead
(`-4,4 2,-1 0,4 2,9`, filled and stroked #181818 at 1); an entity the
circle over a line 24 long, 30 down. Circles are filled #F1F1F1 and
stroked #181818 at 0.5. The extent is the circle's, from its corner to 1
short of its far one, every point of the bar, arrowhead or line, and the
label's lines. `circle` is G9's interface.

**S57. Bodies** (plan 2290 USYM, measured 2026-12-08 on 1.2026.10). A
`rectangle`, `artifact`, `stack`, `hexagon`, `process`, `action` or
`queue` body is a dot cluster titled as S49's are (its table the
title's size), drawn on the cluster's box, unfilled and stroked #181818
at 1, with its bold name centered 2 below its top (a stack's 11 lower).
The outlines are S55's, but a hexagon's is a path in from each corner an
eighth of the box's width, not dot's. The extent is as a leaf's: a
rectangle's and an artifact's from 1 above and left, a stack's,
hexagon's and queue's their box (a stack's 1 higher), a process's and an
action's 10 past each side.

**S58. A note: its entity, its link and its size** (plan 2290
DESC-NOTES, measured 2026-12-12 on 1.2026.10; `EntityImageNote` and
`CommandFactoryNoteOnEntity` at a00eddaf). A note is an entity, declared
at its line: it takes its color id in source order among the elements,
in the body open at its line, and is a fixed-size `rect` to dot. With no
link it joins the unlinked grid (S14) as any element does.

`note <side> of X` adds a link too, in source order among the links,
with no head and no label, dashed 7,7 where it is drawn (S59): `left`
from the note to X and `right` from X to the note, each of length 1
(`minlen=0`); `top` from the note to X and `bottom` from X to the note,
each of length 2. Under a `left to right direction` written above it the
side turns as `Position.withRankdir` turns it: right is read as bottom,
left as top, bottom as right and top as left. A direction written below
the note does not turn it.

Its text is S32's lines at 13, left-aligned, with `**bold**`, `<b>`
and `//italic//`, in margins of 6 left, 15 right and 5 above and
below: `A top note` is 63.544 wide, so its note is 84.544 by 27.706.
It is filled #FEFFDD and stroked #181818 at 0.5, its text #000000.

**S59. A note's pointer, outline and extent** (plan 2290 DESC-NOTES,
measured 2026-12-12 on 1.2026.10; `Opale`, `EntityImageNote.drawU`,
`GraphvizImageBuilder.isOpalisable` and `SvekEdge.isOpalisable` at
a00eddaf). A note's link is drawn as its pointer, and not as a link,
when it is the note's only link that is not hidden, its other end is no
note, and dot routed it as one curve (4 points). Its head and its label
are then not drawn either (n06), though dot still lays the label out.
Any other link to a note is drawn as a link is (S33).

The pointer is read from the link's path, moved to the note's corner.
The path's end nearer the note's center is its base and the other its
tip. The side is the one the base is nearest, by its distance to each
side's line: left, then right, then up, then down on a tie.

With no pointer the outline is `M0,0 L0,h Lw,h Lw,10 Lw-10,0 L0,0`.
With one, each of the corners at 0,h, at w,h and at 0,0 is followed by
an arc of radius 0 to itself (`A0,0 0 0 0 x,y`, `Opale`'s round corner
of 0), and the side's line is cut by a triangle 8 wide to the tip: on
the left from 0,y to the tip to 0,y+8, y the base's y less 4 held to 0
to h-8; on the right from w,y+8 to the tip to w,y, y held to 10 to h-8;
on the top from x+8,0 to the tip to x,0, x the base's x less 4 held to 0
to w-10; on the bottom from x,h to the tip to x+8,h, x held to 0 to w.
The held value is taken low bound first, then high.

The fold is `Mw-10,0 Lw-10,10 Lw,10 Lw-10,0`, filled as the note and
stroked at 0.5 on a note with a pointer and at 1 on one without. The
extent is every point of the outline, the tip among them, and neither
the pointer's link nor its label counts (n15).

## Oracle transcripts

Each source below is in `spec/fixtures/description/` with the `.dot`
text 1.2026.8 wrote for it (`.dot`) and its SVG (`.svg`).

### T1. The minimal Context diagram (`c4-ctx-min`)

```
@startuml
!include <C4/C4_Context>
Person(user, "User", "A user of the system")
System(sys, "System", "The system")
Rel(user, sys, "Uses")
@enduml
```

Exit 0, `data-diagram-type="DESCRIPTION"`, 175 by 343. The expansion's
three body lines (`-preproc`):

```
rectangle "<$person>\n== User\n\nA user of the system" <<person>> as user
  rectangle "== System\n\nThe system" <<system>> as sys
user -->> sys : **Uses**
```

The `.dot` text:

```
sh0006 [shape=rect,label="",width=2.139187,height=2.055060,color="#000006"];
sh0007 [shape=rect,label="",width=1.313385,height=1.337111,color="#000007"];
sh0006->sh0007[arrowtail=none,arrowhead=none,minlen=1,color="#000008",label=<<TABLE BGCOLOR="#000009" FIXEDSIZE="TRUE" WIDTH="30" HEIGHT="18"><TR><TD></TD></TR></TABLE>>];
```

dot 15.1.0 answers `height="330pt"`, `user` at (0, −322.24), `sys` at
(29.73, −96.27), the path `M77.01,-174.05C77.01,-148.14 77.01,-119.7
77.01,-96.51` and the label at (77.01, −144.27). The jar draws:

```
<rect x="7" y="7" width="154.021" height="147.964" fill="#08427B" style="stroke:#073B6F;stroke-width:0.5;"/>
<text x="59.987" y="29.828" … font-size="12" … font-style="italic">«person»</text>
<image width="52" height="52" x="58.165" y="33.344" …/>
<text x="65.515" y="102.14" … font-size="16" … font-weight="700">User</text>
<text x="82.191" y="121.794" … font-size="14"> </text>   … the blank: one U+00A0
<text x="17" y="140.862" … font-size="14">A</text>   … each word and space of "A user of the system"
<rect x="36.73" y="232.97" width="94.564" height="96.272" fill="#1168BD" style="stroke:#3C7FC0;stroke-width:0.5;"/>
<path d="M84.01,155.19 C84.01,181.1 84.01,201.54 84.01,224.73" style="stroke:#666;stroke-width:1;" fill="none"/>
<polygon points="84.01,232.73,87.01,224.73,81.01,224.73,84.01,232.73" fill="#666" style="stroke:#666;stroke-width:1;…"/>
<text x="85.01" y="198.798" fill="#666" font-size="12" … font-weight="700">Uses</text>
```

So the shift is (7, −0.76), the path's last two points are 8 above dot's,
and the label's baseline is its placeholder's top, plus 1, plus the
12-point ascent 12.828.

### T2. The `.dot` text, byte for byte

The 17 page fixtures' `.dot` files are 1.2026.8's own stdin to dot. burl's
text equals each, byte for byte (`spec/description_spec.cr`).

### T3. Wrapping (`c4-ctx-wrap`)

`Person(customer, "Personal Banking Customer", "A customer of the bank,
with personal bank accounts.")` draws the heading as `Personal`, U+00A0,
`Banking` on one line and `Customer` on the next: 138.97 bold at 16, and
`Customer` would take it past 200. The description wraps after `with`
(189.069 wide). The label `Views account balances, and makes payments
using` wraps after `and` (169.657), into a table `WIDTH="171"
HEIGHT="34"`.

### T4. The 16.16 measure (`measure-*`)

`System(a, "A", "<text>")` with `<text>` as written, against `System(b,
"B")`. The first entity's `.dot` width, as the jar wrote it and as a sum
of each glyph's advance rounded each way:

| text | jar | exact | ceil | round | floor |
|---|---|---|---|---|---|
| sixteen `A`s, regular | 3.024101 | 3.024099 | **3.024101** | 3.024097 | 3.024097 |
| four `system`s, regular | 3.017879 | 3.017877 | **3.017879** | 3.017876 | 3.017875 |
| `the` six times, a bold heading | 2.749004 | 2.749005 | 2.749008 | **2.749004** | 2.749003 |
| twelve `A`s, a bold heading | 2.700670 | 2.700671 | 2.700674 | **2.700670** | 2.700670 |

Over 14 regular widths (c4-ctx1 to ctx3, p1 to p5, q1 to q6), ceil matched
all 14, exact 7, round 10. Over 3 bold ones, round matched all 3. Over the
4 boxes whose stereotype sets the width (12-pt italic `«person»`,
`«system»`, `«external_person»`, `«external_system»`), round matched all 4,
exact 2, ceil 1, floor 1. Twenty spaces between `i`s (`measure-spaces20`)
agree under every rounding. The "round" column is not each glyph rounded
to the nearest 1/65536, which gives ceil's figures at 14 pt (S5): the
fixtures hold under that rule. `measure-regular12` sets 14 Systems'
widths by a `<size:12>` description each (`Ubuntu 16.04 LTS`, runs of
`a`, `J`, `m`, digits and others). Rounded to the nearest, all 14 widths
are the jar's. Rounded up, 9 are not, for example `Ubuntu 16.04 LTS`
at 1.655456 against the jar's 1.655454.

### T5. The `_Ext` kinds, and the stereotype's margin (`c4-ctx-ext`, `c4-ctx-narrow`)

`Person_Ext(p, "Visitor")` writes `<<external_person>>` and fills
`#686868`, border `#8A8A8A`. Its widest line is the stereotype, 96.181,
and the box is 118.181 wide: 96.181 + 2 + 20. `System(a, "A")` is 69.892
wide around a 47.892 stereotype, and draws it at x 18 in a box at 7.

### T6. A label wider than the entities (`c4-ctx-label-wide`, `c4-ctx-label-wrap`)

`Rel(a, b, "a fairly long label here")` between two `System`s 69.892
wide: the label's last word ends at 175.923, and the page is 191 wide. The
entities alone would make it 90 (`c4-ctx-label-short`). Wrapped onto two
lines, the longer line ends at 227.763 and the page is 243.

### T7. dot gives up (`dot-abort-TestRelations.dot`)

C4-PlantUML's `percy/TestRelations` input, captured off the jar's stdin to
dot. dot 15.1.0 exits 134 with `dot: mincross.c:272: fixLabelOrder:
Assertion … failed.` The jar draws its crash page and exits 200 (NOTE
1279).

### T8. `@pause` stays with the sequence parser

`fd5bc083/act/corpus/01-lexical-and-frame-0152.puml` in pop25013 draws as
SEQUENCE in 1.2026.8, and burl refuses it at its catch-all on `@pause`.
Handing every catch-all to the description parser renamed that refusal,
and three like it; keyed on `rectangle` (G1), none moves.

### T9. CJK (`c4-ctx-cjk`)

`Person(u, "用户", "使用系统")`, `System(s, "系统")`, `Rel(u, s, "使用")`.
The jar writes each glyph as its own `<text>`: `用` at 28 and `户` at 44
in the 16-point bold heading, and `使`, `用`, `系`, `统` 14 apart in the
description. burl draws it EQ. Under a sequence label's `maxMessageSize`,
1.2026.8 splits CJK the same way and burl's sequence path draws it as one
run (`A -> B : 使用系统 ok`, svgcmp DIFF on master `b647bc6d`).

### T10. A rectangle with no RoundCorner (`rect-default-corner`)

Two `rectangle`s written by hand with C4's colors and no `RoundCorner`:
`<rect … rx="2.5" ry="2.5"/>` each.

### T11. Ids of 10 and up (`c4-ctx-three`, `c4-ctx-star`, `c4-ctx-five`)

`Person(u)`, `System(s)` and `System_Ext(m)` with `Rel(u, s)` and `Rel(s,
m)`: the second link's color is `#00000D` in the `.dot` text and
`#00000d` in dot's SVG. A hub with three links, and five entities with
six links, draw EQ too.

### T12. Container, and a technology (`c4-cont-*`, `c4-ctx-rel-techn-wrap`)

```
@startuml
!include <C4/C4_Container>
Person(user, "User", "A user")
Container(api, "API", "Crystal", "Serves the data")
Rel(user, api, "Uses", "HTTPS")
@enduml
```

Exit 0, `DESCRIPTION`, 142 by 375 (`c4-cont-min`). The expansion
(`-preproc`):

```
rectangle "<$person>\n== User\n\nA user" <<person>> as user
  rectangle "== API\n//<size:12>[Crystal]</size>//\n\nServes the data" <<container>> as api
user -->> api : **Uses**\n//<size:12>[HTTPS]</size>//
```

The technology is one more line of the label, italic at 12, so nothing
new reaches the `.dot` text: `api` is `width=1.685161,height=1.564113`,
and the label's table `WIDTH="42" HEIGHT="34"`, two lines. The jar draws
`«container»` at 36.568 and `[Crystal]` at 45.934, 309.924, in a box
at 7, 248.96, 121.332 by 112.616, fill `#438DD5`; `[HTTPS]` at 68.67,
215.132, italic, `#666`. An empty technology writes no line
(`c4-cont-techn-empty`), and a long one wraps under `wrapWidth` like
any other line (`c4-ctx-rel-techn-wrap`). `C#, ASP.NET Core 2.1 MVC`,
`a|b`, `a\b` and `x &amp; y` draw as written (S12; `c4-cont-csharp`,
`c4-cont-pipe`, `c4-cont-backslash`, `c4-cont-amp`). burl draws all
eight EQ, with the `.dot` text byte for byte.

### T13. An italic technology's measure, and text that escapes C4's separators (`c4-cont-italic-a40`, `-a48`, `c4-cont-close-bracket`, `c4-cont-desc-open-link`, `c4-cont-rel-techn-bracket`)

burl-support's break of the first Container commit (88db8c4e, 2026-11-08)
found four ways to read DIFF. An italic technology line wide enough to set
the box (`Container(c, "Api", "aaa…a", "Desc")`, 40 `a`s) was 8e-6 inch
short: the jar wrote `width=4.161142`, and burl `4.161134`. Italic `a` at
12 is exactly 446,696.5 units of 1/65536 px, a tie. Over 28 such widths
(`a`, `e` and `J`, 12 to 64 of each), each glyph rounded half up and summed
in `float` matches all 28. Ties to even, summed in `double`, matches 17.
Half up summed in `double` misses the `a`s from 40 up (S5).

The other three are user text that 1.2026.8 reads as markup across C4's own
separators (S12): a technology `[beta] Java` or `[x](y)` (t03, x49T), a
Rel label `~` (x40L), and a description `__` or `--` (x41D, x62D). Each is
refused by name. A technology `Java]`, a description `a [[b c` and a Rel
technology `[beta] HTTPS` draw EQ, `.dot` byte for byte.

### T14. Boundaries (`c4-bound-min`, `-two`, `-nested`, `-short`, `-long`, `-siblings`, `-deep`)

```
@startuml
!include <C4/C4_Container>
Person(u, "User")
System_Boundary(c1, "Sample") {
  Container(w, "Web", "C#")
}
Rel(u, w, "Uses")
@enduml
```

Exit 0, `DESCRIPTION`, 137 by 362 (`c4-bound-min`). The boundary takes
ids 6 to 9, `w` 10 and `u` 11, though `u` comes first in the source. The
`.dot` text writes `sh0011` first, then `cluster6p0` holding `cluster6`
(`WIDTH="58" HEIGHT="53"`) holding `cluster6p1` holding `sh0010`, then
the link. dot puts `cluster6` at (16, −183.48) to (132, −16) in a
365-point canvas. The jar draws `<rect x="7" y="180.83" width="116"
height="167.48" fill="none" style="stroke:#444;stroke-width:1;stroke-dasharray:7,7;"/>`,
the same (−9, −0.69) shift as `w`; `Sample` bold 16 at (35.644, 219.934),
that is (116 − 58.712) / 2 + 7 across and 2 + 20 + 17.104 down, and
`[system]` bold 12 at (39.584, 237.45).

A short title leaves the stereotype line to set the table's width
(`Enterprise_Boundary(e, "A")`: `WIDTH="70"`; `-short`). A title 608.457
wide wraps at `wrapWidth` 200 (`-long`): its table is `WIDTH="184"
HEIGHT="118"`, the frame 200 by 216.14, and the page 221 by 410. Each
word and space of it is its own `<text>`, `A` at (22.23, 219.924).
Re-recorded from 1.2026.10, plan 1354 M12 (2026-11-17).
A plain `Boundary` inside `System_Boundary` inside `Enterprise_Boundary`
nests three clusters, the inner one with 2.5 corners (`-nested`, `-deep`).
Two sibling boundaries with a top-level entity between them take their
ids in source order, and the entity takes its id after both
(`-siblings`). burl draws all seven EQ, `.dot` byte for byte, in the
jar's element order, with its dashes.

### T15. Directions, backs, neighbours and `Lay_*` (`c4-rel-*`, `c4-birel*`, `c4-lay-*`, `c4-layout-*`)

`System(a)`, `System(b)` and `Rel_U(a, b, "up")` (`c4-rel-up`). The jar
writes `sh0007` first, then `sh0006`, then
`sh0007->sh0006[…,minlen=1,…]`. dot answers a path from b, above, down to
a: `M34.95,-135.76 … 34.95,-58.47` in a 202-point canvas. The jar draws
`<path d="M41.95,73.51 C41.95,96.28 41.95,120.04 41.95,142.8"/>` and its
head `41.95,65.51,38.95,73.51,44.95,73.51,41.95,65.51`: the path's start,
moved by (7, −0.73), is the tip, and the start and its control point sit 8
below dot's. `BiRel` trims both ends and draws both heads, start first
(`c4-birel`). `Rel_R` writes `minlen=0` and puts the edge ahead of both
nodes; `Rel_L` writes `sh0007` first, then the edge, then `sh0006`.
`Lay_R(b, c)` writes `sh0007->sh0008[arrowtail=none,arrowhead=none,minlen=0,color="#00000D"];`,
with no label, ahead of the nodes, and the page draws nothing for it.
`LAYOUT_LEFT_RIGHT()` adds `rankdir=LR;` (`c4-layout-lr`, and with a
boundary, `-lr-boundary`). A `Lay_*` link counts as a link for S14's grid
(`c4-grid-z3-lay`). burl draws the 20 sources EQ, the `.dot` text equal to
each capture.

### T16. The unlinked grid (`c4-grid-*`)

`Person(u)`, `System(s)` and `Rel(u, s)`, then `Person(v)`, `Person(w)`,
`Person(x)` with no link (`c4-grid-t4`). The jar writes
`sh0007->sh0008[…,minlen=0,color="#00000F",style=invis];` first, ahead of
every node, then the nodes, the link (`#00000B`), and
`sh0007->sh0009[…,minlen=1,color="#000013",style=invis];`. With 5
unlinked containers in a boundary (`-u5`): `10->11`, `11->12` (minlen 0),
then `10->13` (minlen 1), then `13->14` (minlen 0), ids 21, 25, 29 and
33. Three boundaries of three each, one boundary partly linked (`-x2`),
and a top-level grid beside a boundary's (`-z1`, `-z2`) take their ids
in that order. Master and the first boundary commit wrote no grid, and
dot then placed these entities elsewhere: `-t4` was DIFF on master since
the first Context commit. burl draws all 16 sources EQ, the `.dot` text
equal to each capture.

### T17. `hide stereotype`, legends and titles (`c4-hide-stereo*`, `c4-legend-*`, `c4-title*`)

`LAYOUT_WITH_LEGEND()`, `Person(u, "User")`, `System(s, "Sys")`,
`Rel(u, s, "Uses")` (`c4-legend-layout`). The `.dot` sizes are the hidden
stereotype's: `sh0007` 0.640390 by 0.580445. The drawing alone would be
86.692 by 228.282. The legend's table is 127.764 by 137.476, its rect
137.764 by 147.476, its block 162.764 by 172.476. The page is 168 by
406: `(int)(162.764 + 5 + 1)` and `(int)(228.282 + 172.476 + 6)`. The
drawing moves right by (162.764 − 86.692) / 2 = 38.036 (`Person` at
45.036), and the table's first row is at (17, 247.282), 12 + 5 in and
228.282 + 12 + 5 + 2 down. `title A title` adds a 40.068-high block
above, 19.068 + 21, and moves everything down by it (`c4-title`, 274
against 234). A title wider than the drawing, and two lines of title,
centre it (`-wide`, `-two-lines`). A legend narrower than a wide drawing
sits at its right (`c4-legend-right-narrow`). burl draws the 13 sources EQ, the
`.dot` text equal to each capture.

### T18. Databases and queues (`c4-db*`, `c4-queue*`)

`Container(a, "API", "Go")`, `ContainerDb(db, "Database", "Postgres",
"Stores things")`, `Rel(a, db, "Reads")` (`c4-db`). The expansion is
`database "== Database\n//<size:12>[Postgres]</size>//\n\nStores things" <<container>> as db`.
`sh0007` is `width=1.479440,height=1.689113`: a block 86.52 by 92.616
and 20 and 29 more. The jar draws
`<path d="M6,169.48 C6,159.48 59.26,159.48 59.26,159.48 C59.26,159.48 112.52,159.48 112.52,169.48 L112.52,271.096 C112.52,281.096 59.26,281.096 59.26,281.096 C59.26,281.096 6,281.096 6,271.096 L6,169.48" … fill="#438DD5"/>`,
then the rim `M6,169.48 C6,179.48 59.26,179.48 59.26,179.48 C59.26,179.48 112.52,179.48 112.52,169.48`,
then `«container»` at 196.308, 24 + 12.828 below the top. A queue
(`c4-queue`) is `M12,159.48 L86.196,159.48 C91.196,159.48 91.196,210.788 91.196,210.788 …`
with its rim from 86.196 curving in to 81.196. `ContainerDb` declared
before any rectangle (`c4-db-first`) reaches the description parser by
G1's second hand-over. A database with skinparams of its own
(`skinparam database<<container>>`) takes them (`c4-db-skin`). burl
draws the 11 sources EQ, the `.dot` text
equal to each capture.

### T19. Components (`c4-comp-*`)

`Component(a, "A", "Java", "does a")`, `Component_Ext(b, "B", "Go")`,
`Rel(a, b, "Uses", "HTTP")` (`c4-comp-min`): `«component»` over the label
in `#85BBF0`, `«external_component»` in `#CCCCCC`. `ComponentDb`,
`ComponentQueue` and the `_Ext` forms draw the database and queue
outlines of T18 (`c4-comp-db`, `-queue`, `-db-queue-ext`); a
`Container_Boundary` holds them (`c4-comp-boundary`); `$baseShape` of
`database` draws as `ComponentDb` (`c4-comp-base-database`); `Rel_D`,
`Rel_R`, `Rel_Back`, `SHOW_LEGEND()` and a description-only element
the same as for Container (`c4-comp-rel-dirs`, `-legend`, `-descr`); and
C4-PlantUML's own `C4_Component-bigbankplc` draws (`c4-comp-bank`). burl
draws the 10 sources EQ, the `.dot` text equal to each capture.

### T20. Tags (`c4-tag-*`, `c4-reltag-*`)

`AddElementTag("t", $bgColor="#ff0000")`, `Container(a, "A", "j", "d",
$tags="t")`, `Container(b, "B")`, `Rel(a, b, "Uses")` (`c4-tag-bg`)
expands to `rectangle "== A
//<size:12>[j]</size>//

d" <<t>><<container>> as a`.
The jar draws the box `#F00` with the container's border `#3C7FC0`, then
`«t»` at x 41.382 and `«container»` at 18, both italic 12 `#FFF`. The
box is 128.96 high where an untagged one is 112.616: one 16.344 line more.
`c4-tag-two-ab` and `-two-ba` swap the order of two tags that both set
the fill, and the fill follows the first. `c4-tag-two-mix` has `<<x>>`
set the fill and `<<y>>` the font and a fill of its own, and draws
`<<x>>`'s fill with `<<y>>`'s font. `c4-tag-8` is
`M25,6 L73.196,6 L91.196,24 L91.196,116.96 L73.196,134.96 L25,134.96 L7,116.96 L7,24 L25,6`.
`c4-reltag-bold` draws its path and its head `stroke-width:2`.
`c4-reltag-two` (`<<x>>` red, `<<y>>` blue and dashed) draws red and
dashed. `c4-tag-amp`, `-amp2` and `c4-reltag-amp` draw `«a&b»` and none
of its paints. Of the 8 corpus sources whose first refusal was a tag,
LayoutOptions-06 and -07, TestLegendDetailsNone, -Normal and -Small, and
README-18 draw EQ. TestSystemPersonSupportType goes on to "no link", and
README-06 is refused by its `$link`. Of 50 probes, burl draws 48 EQ, each in the jar's draw order and with the
`.dot` text equal to each capture; the other two, a tag's `Shadowing` and a boundary's tag, are refused by name (S19).
burl-support's break pass on 5cc7b5de (233 probes) and burl-support-3's
FontColor probes found 4 wrong pages: `<<&>>` as a wildcard (n01, a6,
a8), and a tag with a space at either end (n28, n29). It also found one
over-refusal (`myboundary`), and two shapes that master drew wrong too,
a qualified `StereotypeFontSize` (s1, s2) and a late qualified
`FontColor` (q01, q02). After the fix: 209 of the 233 EQ, each in the
jar's order with its `.dot` equal to the capture, and 24 refused by
name; q04 and q05 EQ, and q01, q02 and q06 refused.
`c4-tag-space-lead`, `-space-trail`, `-boundaryish` and
`-fontcolor-before` are those cases' fixtures.
### T30. No link (`c4-nolink-*`)

Two to five `Component`s with no `Rel` (`c4-nolink-2` to `-5`); two in a
`Container_Boundary` (`-boundary`) and one in it beside a loose one
(`-boundary-loose`); with `SHOW_LEGEND()` (`-legend`); a `Component`, a
`ComponentDb` and a `ComponentQueue` (`-shapes`); two Persons with
predefined sprites, from C4-PlantUML's README and layout notes
(`-sprites`, `-sprites-legend`); and two or three Context entities
(`-ctx-2`, `-ctx-3`). burl draws the 12 sources EQ, the `.dot` text equal
to each capture. Of the corpus's 285 sources, 3 moved with the guard
gone (LayoutOptions-14, README-13 and TestPredefinedSprites), and all 3
were refused before and are EQ now, with the jar's draw order.

### T24. C4_Dynamic's numbering (`c4-dyn-min`, `c4-dyn-landscape`)

`!include <C4/C4_Dynamic>` reads the jar's `c4_dynamic.puml` (09 S12),
which redefines every `Rel` kind with an `$index` argument and adds the
`RelIndex` kinds. The number is text the preprocessor puts at the front
of the label, from `c4.puml`'s `Index()`, `LastIndex()`, `SetIndex()`,
`increment()` and `setIndex()` (`c4.puml:1686-1722`). Nothing about it
reaches the description grammar: `Rel(u, s, "Requests")` expands to `u
-->> s : **1: Requests**`, and `RelIndex(SetIndex(7), m, u, "Replies")`
to `m -->> u : **7: Replies**` (`c4-dyn-min`). An `$index` written as an
expression is joined as text, not computed: `$index=Index()-1`, with the
index at 4, writes `**4-1: …**` (C4-PlantUML's message-bus samples, and
`fixtures/preproc/c4-dyn-*`, where burl's expansion equals the jar's
`--preproc` byte for byte). C4_Dynamic's diagrams draw as DESCRIPTION; the
sequence-style numbered view is `C4_Sequence`, drawn as a sequence diagram
(09). `LAYOUT_LANDSCAPE()` writes `left to right direction` (`c4.puml:1556-1559`)
(`c4-dyn-landscape`). burl draws both EQ, the `.dot` text equal to each
capture.
### T31. `%is_dark` of a name (`spec/fixtures/preproc/17-is-dark-names`)

The fixture's source is five lines of `A -> B : %is_dark("orange")
%is_dark("Orange") %is_dark("#orange") %is_dark("ORANGE")` and the
colours of S29, its `.pre` the jar's `--preproc -pipe` output (`0 0 0 0`
for the first line, `0 1 1 0` for the last), byte for byte. Three c4core
corpus sources were refused at it. README-07 (`AddElementTag` with a name
colour, a legend) now draws EQ, the `.dot` text equal to the capture and
the draw order the jar's (`c4-isdark-corpus-readme-07`). TestLegend and
TestLegendHidden go on to a refusal by name at `skinparam rectangle<<x>>
Shadowing`.

### T25. Svek's link order (`c4-reo-*`, `c4-dyn-bus`, `c4-dyn-busold`)

`System(a)` to `System(f)`, then `Rel(a, b, "L1")`, `Rel(c, d, "L2")`,
`Rel(a, b, "L3")`, `Rel(e, f, "L4")`, `Rel(b, a, "L5")` (`c4-reo-walk`).
The jar writes the links `#00000C` a→b, `#000010` a→b, `#000014` b→a,
`#000018` c→d, `#00001C` e→f, and draws their labels L1, L3, L5, L2,
L4: the order the blind read predicted. C4-PlantUML's message-bus sample
(`c4-dyn-bus`) has `Rel(app, customer_service)` third in its source and
`Rel_U(customer_service, app)` sixth; the jar gives the second `#00001B`,
straight after the first's `#000017`, ahead of the link written between
them (`#00001F`). Scattered pairs, a reversed pair, an inverted link
first or second, `Rel_Back`, `BiRel`, `_Neighbor`, two interleaved
pairs, three links on one pair, a pair in a boundary, and a legend page
draw EQ too, each `.dot` equal to its capture and in the jar's draw
order.

### T26. A hidden link on a pair with another (`c4-hid-*`, `c4-ctx-bigbank-landscape`)

A hidden link on a pair with another (`c4-hid-*`) draws EQ in every
shape tried: a `Lay_*` next to the pair's `Rel` on either side, or
scattered from it; two hidden links on one pair, with or without a
visible one; with `BiRel`, `Rel_U`, `Rel_Neighbor`, or a `Lay_L`
reversed against the `Rel`; `Lay_Distance`; inside a boundary; on a
legend page. So do both copies of C4-PlantUML's
`C4_Context-bigbankplc-landscape` (`c4-ctx-bigbank-landscape`,
`-percy`), on its core-diagrams page, whose `Lay_*` shares a pair with a
`Rel`. burl refused all of these until 2026-11-08 (lane-c4dynamic,
plan 1277), as unmeasured.

### T21. The person outline (`c4-person-outline*`)

`SHOW_PERSON_OUTLINE()`, `Person(a, "Admin")`, `System(s, "Sys")`,
`Rel(a, s, "Uses")` (`c4-person-outline`). The text block is 51.54 by
38.136, so the body is 71.54 by 58.136 and the head
`0.42 × sqrt(71.54 × 58.136)` = 27.086. `sh0006` is `width=0.993613,height=1.183643`,
71.54 by 85.222. The jar draws
`<ellipse cx="42.77" cy="19.543" rx="13.543" ry="13.543" …>`, then
`<rect x="7" y="33.086" width="71.54" height="58.136" … rx="13.543" ry="13.543"/>`,
then `«person»` and `Admin`. The head's top is at 6, the drawing's
least corner. `Person_Ext` with a description (`-ext`) has a head of
44.8 (r 22.4). The probes also cover a wrapped description (`-wrap`), a
Person below a System (`-below`), left to right (`-lr`), the legend
(`-legend`), `hide stereotype` (`-hide`), a Container diagram whose first
line is the person (`-first`, G1's third hand-over) and two people of
different widths (`-tiny`). C4-PlantUML's own SHOW_PERSON_OUTLINE sample
(`-sample`) adds a boundary and a Person with a sprite, which C4 draws
as a rectangle. burl draws the 10 sources EQ, each `.dot` text equal to
its capture, and writes each page in the jar's order.

### T27. Nodes (`c4-dep-*`)

`Deployment_Node(dn, "Big Box", "Ubuntu 16.04 LTS"){ Container(api, …) }`,
`Container(web, …)`, `Rel(web, api, "calls")` (`c4-dep-min`) writes the
same cluster text as a boundary, with a title table 107 by 49. The jar
draws `<rect x="7" y="145.48" width="123" height="163.48" fill="#FFF"
style="stroke:#A2A2A2;stroke-width:1;"/>`, then `«node»` upright at 12
`#000`, `Big Box` bold 16, and `[Ubuntu 16.04 LTS]` regular 12.
`c4-dep-nested` nests three nodes, the outer one with a description
whose blank line is a `<text>` of one space at 14. `c4-dep-leaf` is a
node with no body: a rectangle 127.089 wide (its `[type]` line and 20),
fill `#FFF`, border 0.5, with the upright stereotype. `c4-dep-tagged`
draws `«fallback»` and `«node»` and the tag's fill `#C0C0C0`.
`c4-dep-measure12`'s 28 nodes each have a width set by one regular
line: 14 at 12 pt (the `[type]`) and the same 14 strings at 14 pt (the
description). To the nearest 1/65536 a glyph matches all 28. Up matches
the 14 at 14 pt and 4 of the 12-pt ones. `c4-dep-tab` puts `a`, `ab`,
`abc`, `abcd`, `abcdefg`, `abcdefgh`, `abcdefghi`, `bigbank-api***`, `W`,
`WWWWWWWW` and nothing ahead of `\tx8`, and draws `x8` 33.28 past the
end of each stretch, and at the line's start for the last. Re-recorded
from 1.2026.10, plan 1354 M12 (2026-11-17). Every page draws in the
jar's order (seq.py).

### T28. `\l` and `\r` (`c4-dep-left`, `-right`, `-lr`, `-leaf-left`, `-leaf-right`, `-mixed-breaks`)

`Deployment_Node_L(a, "Left Node", "Ubuntu 16.04 LTS", "A web server
residing in the web server farm."){…}` writes `== Left Node\l<size:12>[Ubuntu
16.04 LTS]</size>\l\lA web server residing in the web\nserver farm.`. The
wrap at 200 moves `web` down a line. In a frame 199 wide at x 7, the jar
draws every label line at x 14.912: the block, 183.176 wide (its widest
line, `A web server residing in the`), is centered on the frame.
`«node»` stays centered, at 85.98. `Deployment_Node_R` draws each line's
right end at 198.088, `server farm.` (from a `\n`) included.
Re-recorded from 1.2026.10, plan 1354 M12 (2026-11-17). A
`Node_L` with no body (`b11`) draws its lines centered, as `Node` does.
`c4-dep-lr` holds a `Node`, a `Node_L` and a `Node_R` with bodies.
`c4-dep-mixed-breaks` writes both in one label. `== Mixed alignment
node\lshort left\rshort right\nplain` draws every line right-aligned (each
ends at 193.164), and `== Other\rfirst right\lthen left` every line
left-aligned (at 73.34): the last one decides. Every
page draws in the jar's order (seq.py).

### T29. Properties (`c4-dep-props*`, `c4-dep-corpus-*`)

`AddProperty("Java Version", "8")`, `AddProperty("Xmx", "512M")`, then a
node (`c4-dep-props`): the jar draws a 132.96-wide table, centered on its
frame from y 284.96, the bottom of `[Tomcat]` plus 2. It has three rows
of 19.068, and its columns are 87.079 (` Java Version ` regular) and
45.881 (` Value ` bold). `Property` is at 42.159, the column's left plus
a space. Seven rules follow the six texts: four rows, then three
columns. `-props-right` aligns the table right, `-props-3col` has
`SetPropertyHeader`'s three columns, and `-props-center` has a header-less
row under a description. C4-PlantUML's two Deployment samples
(`c4-dep-corpus-bigbankplc`, `-details`) draw EQ, with the `.dot` byte
for byte and in the jar's order (seq.py). They are 392 and 565
primitives: texts, rects, paths, polygons, lines and ellipses, counted
the way that gives 1.2026.8's 306 and 387. Re-recorded from 1.2026.10,
plan 1354 M11 (2026-11-17). In `-details`, `dn`'s 214.256-wide
`Location` table is wider than its wrapped lines, and the lines and the
table share the table's left edge, 73.872.

### T22. The person portrait (`c4-person-portrait*`)

`SHOW_PERSON_PORTRAIT()`, `Person(a, "Admin")`, `System(s, "Sys")`,
`Rel(a, s, "Uses")` (`c4-person-portrait`). `sh0006` is
`width=0.763889,height=1.376891`, so the figure, 55 wide, sets the width,
and the height is 16.344 + 61 + 21.792 = 99.136. The jar draws
`<ellipse cx="41.95" cy="40.86" rx="16" ry="16" …>`, then the shoulders
`M41.95,60.86 C45.95,60.86 48.95,60.86 52.95,56.86 C60.95,56.86
68.95,64.86 68.95,72.86 L68.95,76.86 …`, then `Admin` and then
`«person»`. `«person»`'s top, 20.844 − 16.344 + 1.5, is the page's 6.
The probes also cover:
- `Person_Ext` with a description (`-ext`) and a wrapped one (`-wrap`);
- below a System (`-below`), left to right (`-lr`), the legend (`-legend`);
- `hide stereotype` (`-hide`, `-narrow`; the figure's 1.149889);
- a Container diagram whose first line is the actor (`-first`);
- two people of different widths (`-tiny`);
- a stereotype line at the page's right and left edges and a label at its
  right edge (`-stereo-right`, `-stereo-left`, `-label-right`);
- C4-PlantUML's own SHOW_PERSON_PORTRAIT sample (`-sample`).
burl draws the 14 sources EQ, each `.dot` equal to its capture, and
writes each page in the jar's order.

### T32. A label's escapes (`c4-esc-*`)

`Person(u, "User", "x\\nmore")`, `System(s, "S")`, `Rel(u, s, "uses")`
(`c4-esc-desc-n`). The jar draws `<text … textLength="56.504">x\nmore</text>`
at 17, 140.862: one line, its box 115.522 wide where a broken line's
would not be. Recorded 2026-12-05 on 1.2026.10 with the pinned dot, each
`.dot` through a logging shim on `GRAPHVIZ_DOT` (a control re-captured
`c4-desc-pipe`'s `.dot` and SVG byte for byte). The probes also cover:
- `\\l` and `\\r` in a description (`-desc-l`, `-desc-r`), and two
  escaped breaks in one line (`-desc-twice`);
- 4, 6 and 8 backslashes (`-desc-pair`, `-desc-three`, `-desc-four`),
  and a pair before a blank (`-desc-space`);
- `\\y`, which keeps its `\` (`-desc-y`), and a real break beside an
  escaped one (`-desc-mixed`);
- a name, a boundary's title and a `Node_L` title (`-label-n`,
  `-name-l`, `-boundary-n`, `-boundary-l`, `-node-l`);
- a link's label and technology (`-rel-pair`, `-techn-pair`, `-rel-y`,
  `-rel-four-n`).
burl draws the 19 sources EQ, each `.dot` equal to its capture. Four are
refused by name: `-desc-tab`, `-desc-pair-t`, `-desc-tilde` and
`-desc-pair-tilde` (S30).

### T33. Separators (`c4-desc-dots*`, `c4-sep-*`)

`System(s0, "N", "...............................")`, `System(s1, "N",
"x")`, `Rel(s0, s1, "r")` (`c4-desc-dots`). The title is 27 dots, 101.304
wide, so the box is 129.304 wide. The rule is drawn as
`<line x1="8" y1="83.738" x2="21" …>` and `<line x1="122.304" … x2="135.304" …>`,
`stroke-dasharray:1,2`, around the title at 21, 88.67. The section is
28.602 high, 1.5 times the title's 19.068, so the box is 105.806 high.
The probes also cover:
- a trimmed title, a bold one, one past `wrapWidth` and `.....`
  (`-trim`, `-bold`, `-long`, `-title-wrapwidth`, `-five-dots`);
- a rule between two lines, two rules, a rule with two lines, a blank
  line, a wrapped line, or a wide line below it, and a wide line above
  it (`-mid`, `-two`, `-two-lines`, `-blank`, `-wrap`, `-wide-after`,
  `-wide-before`);
- a Container, a person, and a rule in both elements (`-container`,
  `-person`, `-both`);
- `...x...` (`c4-desc-dots-wrapped`), and `..x.. y`, which is text
  (`-not-end`);
- `..x..` as a name, a boundary's title and a link's label (`-name`,
  `-boundary-title`, `-rel-label`).
burl draws the 21 sources EQ, each `.dot` equal to its capture. Four are
refused by name: `-untitled`, `-untitled-line`, `-db` and `-queue` (S31).

## Where burl differs

| what | 1.2026.8 | burl | why |
|---|---|---|---|
| dot exits non-zero | crash page, exit 200 | refusal naming dot's exit, exit 200 | the crash page carries a random quote and the JVM's facts (NOTE 1280) |
| `-tutxt` | not measured | refused by name | out of plan 1277's scope |
| the hand-over | every source the sequence factory rejects | only one refused at a `rectangle` line, or at a `database`, `queue`, `person` or `actor` line in C4's form (G1) | burl's sequence parser refuses some lines the jar's reads |

## Open questions

- **Where a label's +1 comes from.** The page's extent counts a label's
  text 1 past its end (S9). Reading `LimitFinder` and the edge label's
  `drawU` at 149874a would settle it.
- **Why Java rounds each advance to the nearest 1/65536** (S5). Reading
  how its FreeType scaler returns an advance would settle it.
- **Where 1.2026.8 breaks a line of CJK** under `wrapWidth` (S11).
  Reading `Neutron.isCjkOrJapanese` and the fill that uses it would settle
  it.
- **Every other C4 element:** plan 1277's slice 4. `$tags` is S19, nodes S25 to S27.
