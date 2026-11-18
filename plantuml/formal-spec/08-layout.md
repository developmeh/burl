# 08. Layout

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08
16:11:48 UTC]` (`oracle.sh version`, the JVM build its nix wrapper
names, `openjdk-21.0.12+2`), cross-checked against `PlantUML version
1.2026.8 / 149874a [2026-09-05 15:59:17 UTC]` -- the release
`CONFORMANCE.md` names -- run as `plantuml-1.2026.8.jar` on the same
JVM, so both see the same fonts.

**Which oracle, and which engine.** This area is the one where the
choice matters most, because the two binaries do not run the same
layout engine by default. 1.2026.3 draws a plain diagram with the
classic `graphic`/`puma` engine and switches to `teoz` only under
`!pragma teoz true`; 1.2026.8 and the checked-out Java always use
`teoz` (§8.0, T1). So **every teoz transcript below was taken under
1.2026.3 with `!pragma teoz true` as the second line**, and each one
(except T14's sixteen single-head probes) was re-run under 1.2026.8 and
compared (T1 shows 1.2026.8 without the
pragma gives exactly the sorted geometry of 1.2026.3 with it). Where the two
teoz builds disagree -- six places, all named -- the transcript shows
both, and the spec follows 1.2026.8, because it is the `CONFORMANCE.md`
oracle and it is the nearer of the two to the cited Java.

**Citations.** `File.java:line` is a file under
`src/main/java/net/sourceforge/plantuml/` at `87fe16c0`;
`plantuml.skin:line` is `src/main/resources/skin/plantuml.skin` at the
same commit. The classic engine no longer exists at `87fe16c0`; its one
citation is to `SequenceDiagram.java` at the 1.2026.3 tag's commit
`208af3a`, read with `curl` from `raw.githubusercontent.com`. `Tn` is a
transcript below; `§8.n` a section of *Semantics*; `An` an algorithm.

**Reading the SVG.** Every transcript is `oracle.sh svg` reduced by a
20-line Perl filter (the *Reducer* at the end of the transcripts) to one
primitive per line, coordinates rounded to three places: `rect x y w
h`, `line x1,y1 -> x2,y2` (`dashed` if it has a dash array), `polygon`
points, `path d`, `ellipse`, and `text x y len fs "string"` where `len`
is the oracle's own measured `textLength` and `fs` the font size.
Invisible hit-box rectangles (fill-opacity 0) are dropped. **`len` is
the text-measure function this whole area is parameterised by**: the
oracle measured the string in its font and wrote the width down, so a
transcript carries its own measurements.

**The unit.** The oracle's numbers are pixels of an SVG canvas. burl
draws with raylib in its own font (`README.md` paragraph 2), so the
spec is written as a *model*: columns, rows, boxes and orderings, with
the arithmetic between them written in terms of a text-measure function
`measure(text, font) -> (width, lines × lineHeight(font))` and a table
of constants (§8.15). The oracle's constants are recorded as the
evidence; burl picks its own values for them.

## Grammar

Layout has almost no grammar of its own. It consumes the element stream
`src/plantuml.cr` produces (`Message`, `Note`, `GroupStart`/`GroupElse`/
`GroupEnd`, `Divider`, `Spacer`, `Lifeline`, `Return`, `Skinparam`,
`ParticipantDecl`) plus `Diagram#footbox?`, and every construct is
owned by the area that defines it:

| construct | grammar owned by | what layout reads from it |
|---|---|---|
| participant declarations, `order`, `box` | 02 | column order (`Diagram#participants`), kind, display name, box |
| messages, `[`/`]` edges, `++ -- ** !!` | 03 | endpoints, label, direction, activation flags |
| `activate`/`deactivate`/`destroy`/`create`/`return` | 04 | the activation fold (A8) |
| notes, groups, `==`, `...`, `\|\|\|`, `\|\|N\|\|`, `newpage`, `ref` | 05 | tile kind, label, span |
| `autonumber` | 06 | the number prefixed to a label, which widens it (T57) |
| `skinparam`, `hide footbox`, `!pragma teoz` | 07 | the parameters of §8.15 |

The one grammar rule read here, because it fixes a default the layout
uses: a gap is

```
gap = "||" , [ digit , { digit } ] , "|" , { "|" } ;     (* whole line *)
```

from `sequencediagram/command/CommandHSpace.java:62-65`
(`\|\|` `(\d+)?` `\|+`); with no digits the gap is 25 pixels
(`SequenceDiagram.java:278-279`, `new HSpace(25)`; T45).

## Semantics

### 8.0 Two engines, and which one burl models

PlantUML has two sequence layout engines: the classic one (`graphic`
and `puma` packages) and `teoz` (`sequencediagram/package-info.java:7-11`,
"Can be activated using `!pragma teoz true`").

1. **At `87fe16c0` there is only teoz.** The file maker is chosen by
   `return new SequenceDiagramFileMakerTeoz(...)` with the `if
   (modeTeoz())` guard commented out and the classic
   `SequenceDiagramFileMakerPuma2` return commented out
   (`SequenceDiagram.java:311-314`); that class is no longer in the
   tree. The text backend is teoz too (`SequenceDiagram.java:328-335`).
2. **At 1.2026.3 the default was classic.** The same method read `if
   (modeTeoz()) return new SequenceDiagramFileMakerTeoz(...); return new
   SequenceDiagramFileMakerPuma2(...)` (`SequenceDiagram.java:295-298 @
   208af3a`), and `modeTeoz()` is `GlobalConfig.FORCE_TEOZ ||
   getPragma().isTrue(PragmaKey.TEOZ)` (`SequenceDiagram.java:317-319`).
   The oracle agrees: 1.2026.3 with no pragma and with `!pragma teoz
   false` draw the same picture, and `!pragma teoz true` draws a
   different one (T1).
3. **1.2026.8 is teoz with or without the pragma** (T1: its no-pragma
   geometry equals 1.2026.3's `teoz true` geometry exactly). The switch
   happened between the two releases.
4. **What `!pragma teoz true` changes, in 1.2026.3:** the whole layout.
   Measured differences on the same sources (T1, T62): the canvas margin
   is 10 instead of 5 on the left and top (the teoz default margins are
   5 all round, `SequenceDiagram.java:628-632`, plus a 5-pixel translate
   in the teoz maker, `SequenceDiagramFileMakerTeoz.java:138`); the first
   message's arrow sits 2 pixels higher relative to the heads; group
   frames are 10 pixels taller and start 16 rather than 21 pixels left of
   the first lifeline; `note over A, B` is 5 pixels narrower (46 against
   51); a created participant's lifeline starts at its head's top
   (hidden behind the head) rather than below it. Row pitches (31.706 for a one-line message, 14
   for an unlabeled one) are the same in both.
5. **Recommendation: burl models teoz.** It is the only engine in the
   current source and the default of the `CONFORMANCE.md` oracle, so it
   is what every future PlantUML user sees; and its layout is two small,
   explicit mechanisms -- a one-dimensional system of `x ≥ y + c`
   constraints solved once, and a vertical chain of tiles (§8.1) --
   which is a model a renderer can implement, rather than the classic
   engine's frontier-and-stairs bookkeeping. The rest of this document
   is teoz.

### 8.1 The model: two axes, solved separately

**Horizontal.** Every x the layout needs is a *real variable* on one
line with an origin (`SequenceDiagramFileMakerTeoz.java:88-97`,
`RealUtils.createOrigin()`). Variables are created with `addFixed(c)`
(exactly `c` right of another), `addAtLeast(c)` (at least `c` right of
another) and constrained with `ensureBiggerThan(other.addFixed(c))`;
the line is then compiled once (`SequenceDiagramFileMakerTeoz.java:116`)
to the **least** assignment satisfying every constraint. Every
constraint the layout registers points left to right in column order
(each one pushes a later column, or a later point of the same column,
past an earlier one), so:

**A1 (solve x).** Put each column's variables in column order. Visit the
columns left to right; set each variable to the largest of its fixed
offset from its predecessor and every `c + value(u)` over constraints
`v ≥ u + c` whose `u` is already set. One pass suffices when every `u`
precedes its `v`, which holds for every constraint in §8.2-§8.13.

**Vertical.** Every element becomes a *tile* with a preferred height;
tiles stack top to bottom, each starting where the previous one ended
(`TileBuilder.java:64-75`: "the next tile's gauge is built on this
one's"; `YGauge.java:132-145`). A tile that draws an arrow also has a
*contact* offset: the arrow's y relative to the tile's top. The only
exception to plain stacking is a `&` parallel element, which shares the
previous tile's contact line (§8.14).

**A2 (solve y).** `y := 8` (`PlayingSpace.java:58`, `startingY = 8`).
For each element in stream order, skipping those that produce no tile
(§8.2 lists the zero-height ones): `tile.top := y`; `y := tile.top +
height(tile)` with `height` from §8.3-§8.12. After the last element the
*body height* is `y + 10` (`PlayingSpace.java:157-164`, `+ 10`). A group
is itself a tile whose height is computed from its children (§8.9).

**Body coordinates.** Both axes are solved in body coordinates: x = 0 is
the left edge of the first column's head (the x origin), y = 0 is the
bottom of the head row. §8.13 maps them to the canvas.

### 8.2 Columns

**Order.** Columns are `Diagram#participants` in order: one column per
participant, first mention or declaration order with the `order` rule of
`CONFORMANCE.md` (area 02). A display name is not an id, so `"Long Name"
-> Bob` after `participant "Long Name" as L` makes a second column
(T61). A participant `create`d mid-flow still has its column where its
first mention puts it (T48).

**Head width and height, by kind** (A3). `measure` the display name in
the participant font (14 pt in the oracle; `plantuml.skin:10`). Let `tw`
and `th` be its width and height (`th = lines × lineHeight`).

| kind | head width | head height | name placed | citation |
|---|---|---|---|---|
| participant | `tw + 14` | `th + 14 + 1` | inside the box, padding 7 | `ComponentRoseParticipant.java:128-137`, `plantuml.skin:197-201` (`Padding 7`) |
| collections | `tw + 14 + 4` | `th + 14 + 1 + 4` | inside the front box; a second box 4 up-right | `ComponentRoseParticipant.java:121-126` |
| queue | `tw + 20` | `th + 10` | inside the cylinder | `ComponentRoseQueue.java:82-91`; T14 |
| actor | `max(G_w, tw + 6)` | `G_h + th` | under the glyph (above it in the footbox) | `ComponentRoseActor.java:60-61, 88-98` |
| boundary, control, entity, database | `max(G_w, tw + 6)` | `G_h + th` | under the glyph | `ComponentRoseBoundary.java:60-61, 89-99` and the same lines in the other three |

`G_w × G_h` is the glyph's own size. Measured (T14, name `X`, `tw =
8.204`, `th = 19.068`): actor 27 × 60, boundary 49 × 32, control 32 ×
32, entity 32 × 32, database 36 × 46. These are PlantUML's drawings,
and the renderer draws them as PlantUML does (plan 318 slice 6, under
"Match PlantUML"; 2026-10-05: every kind's head and footbox agree with
1.2026.8 to three decimals, the footbox in 1.2026.8's order, the name
above the glyph, per ruling I and T13). The `+ 1` on a box's
height is real layout (the head's preferred height is one pixel more
than the rectangle drawn, so the lifeline starts 1 below the box: T2,
head rect 10..43.068, lifeline from 44.068).

**Positions** (A4). For column `i` with head width `w_i`, in body x:

- `B_i` -- left edge of the head (a variable);
- `C_i = B_i + w_i / 2` -- the lifeline (`LivingSpace.java:228-233`);
- `D_i = B_i + w_i` -- right edge of the head (`LivingSpace.java:240-246`);
- `C2_i = C_i + 5 × maxDepth_i`, where `maxDepth_i` is the deepest
  activation the participant reaches anywhere in the diagram
  (`LivingSpace.java:235-238`, `LiveBoxes.java:347-372`: bar width 10
  over 2, times the maximum level) -- the right edge of its innermost
  possible bar, used by self-messages (§8.5).

`B_0 = 0`. **Spacing:** `B_{i+1} ≥ D_i + 10` (`LivingSpaces.java:61-71`,
`point2.ensureBiggerThan(point1.addFixed(10))`, on `getPosE`/`getPosA`,
which at that moment equal `D` and `B`; see §8.8 for why). T7: heads at
10..32.946, 42.946..66.046, 76.046..98.894 -- gaps of exactly 10.

**Head row.** The head row is as tall as the tallest head (`headH =
max over columns of head height`, `LivingSpaces.java:148-155`), and
every head is drawn **bottom-aligned** in it (`LivingSpaces.java:125-146`,
`y = headHeight - dimHead.getHeight()`). T12: a two-line name makes a
52.136-tall box at y 10 and the one-line `B` is drawn at y 29.068, so
both end at 62.136.

**Head colour.** A participant's own colour (`participant A #red`, `actor
B #00F`, any kind, the colour abutting the name or not; 02 Colour) is
the fill of its head and its footbox wherever its kind's skinparam fill
would go: the box, both of a collection's boxes, the queue's and the
database's outer path, every glyph's filled part. It beats
`participantBackgroundColor` and the `<<S>>`-keyed key alike
(`Participant.getUsedStyles` merges the kind's style with the
stereotype's, then `eventuallyOverride(getColors())`, at `149874a`), maps
under `monochrome` as any colour does, and changes no geometry: every
probe has the canvas, heads and lifelines of its uncoloured form. A
re-declaration's colour is ignored (02 D3), and a bar stays its own
colour. A gradient and the other forms quirk 42 names stay refused.
Measured 2026-10-16 on 1.2026.8 (T178).

### 8.3 Message rows

A message between two different columns is one tile (`CommunicationTile`).
Let `L = (lw, lh)` be `measure(label)` in the message font (13 pt,
`plantuml.skin:316-320`), with `lh = 0` and `lw = 0` for no label; the
label is the numbered label when `autonumber` is on, number included
(T57: `1 x` is wider than `x` by the number's width). The number is
bold for a `<b>…</b>` format and regular for a format with no creole
(T180).

**A5 (message tile).**

- **height** `= lh + 14`: label padding 1 above and 1 below
  (`AbstractComponentRoseArrow.java:62`, `topRightBottomLeft(1, 7, 1,
  7)`), 4 for the arrowhead's half-height (`arrowDeltaY = 4`,
  `AbstractComponentRoseArrow.java:55`), and 4 above and below the whole
  (`getPaddingY() = 4`, `AbstractComponentRoseArrow.java:97-99`):
  `ComponentRoseArrow.java:342-344`. Measured: 14 with no label (T6,
  arrows 14 apart), 31.706 with one line (T5), each further line +17.706
  (T4).
- **contact** (arrow y from the tile's top) `= lh + 2 + 4 = lh + 6`
  (`ComponentRoseArrow.java:330-335`). T2: tile top 52.068, arrow 58.068;
  T3: arrow 75.774 = 52.068 + 17.706 + 6.
- **label box** from `top + 5` to `top + 5 + lh`, i.e. directly above
  the arrow with 1 pixel between (the label is drawn at `yText = 0`
  inside the 4-pixel padding, `ComponentRoseArrow.java:144-150`, plus its
  own top padding 1).
- **width** `W = lw + 14 + 10`: label padding 7 each side
  (`AbstractTextualComponent.java:106-108`) plus `arrowDeltaX = 10`
  (`AbstractComponentRoseArrow.java:54`, `ComponentRoseArrow.java:346-349`).
- **x constraint.** With `s` the source column, `t` the target, and
  `left`/`right` the one further left/right (`CommunicationTile.java:124-131`,
  decided on the provisional positions, which are already in column
  order):
  - left to right: `C_t - (5 if t is active at this message) ≥ C_s + W`;
  - right to left: `C_s - (5 if s is active) ≥ C_t + 5 × depth_t + W`
  (`CommunicationTile.java:403-428`). Only the two endpoints are
  constrained; a column in between is not moved (T9: `A -> C` with a
  long label pushes `C` and leaves `B` 10 from `A`).
  - a `create` message ends at the created head's near edge instead of
    its lifeline: `B_t` left to right, `D_t` right to left
    (`CommunicationTile.java:430-442`).
  T8: `A -> B : <190.463-wide label>` puts the lifelines 214.463 apart
  = 190.463 + 24. T10: the same from right to left, the same distance.
- **arrow x.** The drawn arrow spans from its source end to its target
  end, each end at a lifeline or at the outer edge of that
  participant's innermost bar (§8.7). The arrowhead's tip stops 2 pixels
  short of the target end and the line 6 short (length `width - 1`, less
  half of `arrowDeltaX` for a filled head, `ComponentRoseArrow.java:96-133`;
  T3: lifeline at 54.496, tip at 52.496, line end 48.496). A `x` end is
  shortened by `2 × spaceCrossX = 12` more (`ComponentRoseArrow.java:79,
  134-140`); an `o` end by the circle, 8 across (`:80, 103-124`).
- **create.** The tile is `max(lh + 14, headHeight(target))` tall
  (`CommunicationTile.java:393-401`), and §8.11 draws the head in it.

**A5a (heads, half heads and decorations; quirks 12 and 13).** Paul's
ruling of 2026-10-12 on the quirk ballot: *"Draw them as PlantUML
1.2026.8 does"*. Everything here was read at `149874a` (v1.2026.8) and
measured on the 1.2026.8 jar (T151). None of it moves a column or a row:
A5's W and height do not depend on the heads
(`ComponentRoseArrow.java:341-349`), and every probe in T151 has the
canvas and lifelines of the plain `->`.

- **Which end is which.** `CommandArrow` builds an `ArrowConfiguration`
  whose `dressing1` is the *sender's* end and `dressing2` the
  receiver's (`CommandArrow.java:316-389`). For an arrow written right
  to left it swaps the participants and the `o`/async flags, but reads
  the half (`\`, `/`) off the written glyphs (`:361-365`); 03 S3 has the
  rules, and `Arrow` already holds the result end for end. The tile
  then reverses the configuration when the sender is right of the
  receiver (`CommunicationTile.java:153-160`). So **when drawn,
  `dressing1` is the canvas-left end and `dressing2` the canvas-right
  end.** Each end has a head (`NONE`, `NORMAL`, `ASYNC`, `CROSSX`), a
  part (`FULL`, `TOP_PART`, `BOTTOM_PART`), and a decoration (`NONE`,
  `CIRCLE`).
- **Between two columns** (`ComponentRoseArrow.drawInternalU`,
  `:84-180`). Let `x0` be the arrow's left end and `W` the distance to
  its right end (A5's ends, bars included). The shaft starts at
  `start = 0` with length `len = W - 1`, and the two ends are drawn at
  `pos1 = 1` and `pos2 = W - 2`, all from `x0`. Then, in this order
  (`:103-140`):
  - a circle at the right end takes 4 off `len` if that end has no head,
    else 5.5 (`diamCircle / 2 + thinCircle`);
  - a circle at the left end moves `start` right and takes the same off
    `len`: 4 with no head, 5.5 with a `NORMAL` or `ASYNC` head, and
    nothing with a `CROSSX` head (no branch for it);
  - a `NORMAL` `FULL` head takes 5 (`arrowDeltaX / 2`) off its end;
  - a `CROSSX` takes 12 (`2 × spaceCrossX`) off its end.
  A half head (`NORMAL`, half) and an async head take nothing, so their
  shaft runs to `pos2 + 1` (T151 c09: shaft 21.473..56.628, tip 55.628).
- **What is drawn at an end** (`drawDressing1`, `drawDressing2`,
  `:199-311`). At the right end, from `pos2`, pointing right; the left
  end is the mirror, from `pos1`:
  - `CIRCLE`: an ellipse of radius 4, stroke 1.5, **filled `#000`**
    (`getBackgroundColor()` of the arrow style), centred at `pos2 + 1.5`
    (left: `pos1 - 1.5`) and **0.75 above the arrow's y**. The head is
    then drawn 5.5 further in (`:243`; left `:206`, not for a `CROSSX`).
  - `NORMAL`, `FULL`: the usual 4-point head, `(-10, -4) (0, 0) (-10, 4)
    (-6, 0)`, filled. `TOP_PART`: `(-10, -4) (0, 0) (-10, 0)`.
    `BOTTOM_PART`: `(-10, 0) (0, 0) (-10, 4)`. Three points each, filled
    (`getPolygonNormal`, `:272-290`; `getPolygonReverse`, `:292-311`).
  - `ASYNC`: stroked lines, width 1, from the tip to `(-10, -4)` unless
    `BOTTOM_PART`, and to `(-10, 4)` unless `TOP_PART`. A half async head
    is one barb (`:246-253`).
  - `CROSSX`: two lines of stroke 2, `(-16, -5)` to `(-6, 5)` and
    `(-16, 5)` to `(-6, -5)` (left: `(6, ∓5)` to `(16, ±5)`), so the
    cross is centred 11 in from `pos2` (`:255-260`).
  The circle comes first in the SVG, then the head, then the shaft.
- **The label** moves 10 right whenever the left end has any head,
  `CROSSX` included: `getArrowDirection()` is `BOTH_DIRECTION` unless
  exactly one end has no head (`ArrowConfiguration.java:184-194`,
  `ComponentRoseArrow.java:173-178`). So `x->` and `x-` put the label
  where `<->` does (T151 c04: 38.473, against 28.473 for `->x`).
- **Self-messages** (`ComponentRoseSelfArrow.drawRightSide`, `:91-174`,
  and `drawLeftSide` for an arrow written right to left, `:176-273`). The
  ends are the loop's two legs: `dressing1` the outgoing leg, `dressing2`
  the return leg, and the part is the configuration's one part
  (`ArrowConfiguration.getPart`, `:221-226`): the receiver's end's, a
  cross included, since an `x` replaces the head and keeps the part
  `withPart` gave it. So `A /->x A` draws its outgoing head as a top
  half (T152). The loop's shape and width
  do not change. Its legs are shortened and the heads placed by the
  arithmetic in those lines, which is not the mirror of the
  between-columns rule. A circle is centred 0.5 left of the lifeline on
  either leg, whichever side the loop is drawn (T151 s02; s14 and s15
  measured the same at 71.05 against a lifeline at 71.55). A cross is
  drawn 6 to 16 out from the lifeline, on the leg whose end the `x`
  names (the sender's end is the outgoing leg), and that leg starts 12
  further out (T151 s13: `x<-` crosses the return leg). The shard ports
  these lines one for one rather than restating them as rules.
  **At a bar** (T156) the tile sets the area's `deltaX1` to
  `(levelIgnore - levelConsidere) * 5`, its level to `levelIgnore` and
  its live delta to 5, and moves a left-to-right loop's origin right by
  `5 * levelIgnore`, and by `5 * (levelConsidere - levelIgnore)` more when
  that is positive (`CommunicationTileSelf.java:129-157`). The two draw
  methods then start their legs from those deltas (`:92-93` on the
  right; `:177-193` on the left), and a leftward cross sits
  `spaceCrossX + (level > 0 ? 5 * level : spaceCrossX)` in
  (`:214-219`). The plain arrow at a bar was already drawn equal to
  1.2026.8, so the shard recovers the area from the loop its bar hooks
  place: the origin is the far leg less 42, the outgoing leg starts
  `start - loop` from it and the return leg ends `1 + ret - loop` from
  it, on either side, with the level the depth before the message's own
  activations. The draw methods' arithmetic then runs unchanged.
- **Edge messages** (`CommunicationExoTile.drawU`,
  `CommunicationExoTile.java:128-153`) draw through
  `ComponentRoseArrow` as above, after taking `diamCircle / 2 + 2 = 6`
  off the area at the edge for a circle at the edge's end (T151 e02,
  e05); a circle beside the participant takes nothing extra (e01).

**A5b (a message's own colour, and the arrow a return reuses).**
Measured on the 1.2026.8 jar, 2026-10-15 (T153, T154); read at `149874a`.

- **What the colour is.** Each token in `-[...]->` that is not `dashed`,
  `dotted`, `bold` or `hidden` is looked up as a colour and set with
  `withColor`, so of several the last wins (`CommandArrow.java:482-499`).
  `bold` changes nothing (`:492`).
- **What it paints.** `AbstractMessage.java:69-70` overrides the message
  style's `LineColor` with it: every stroke of the arrow (the shaft or the
  self-loop's legs, a head's stroke and fill, the async barbs, the cross,
  the circle's ring) takes the colour, on every tile kind. The circle's
  fill stays `#000`, and the label keeps its font colour. `#transparent`
  is `stroke:none` with an unfilled head.
- **Against the skin.** The message's colour beats `skinparam ArrowColor`
  and `<style> arrow { LineColor }`, which still paint the messages
  without one. `monochrome` maps it like any other colour.
- **A return** reuses the arrow it answers: the answered message's whole
  `ArrowConfiguration` (ends, decorations, colour), dotted, with the
  participants swapped; `return #c` overrides only the colour
  (`CommandReturn.java:109-135`). The answered message is the activating
  one, or the last message when none is.

**A5c (a hidden message).** `-[hidden]->` sets `ArrowBody.HIDDEN`
(`CommandArrow.java:495-496`), and every arrow component returns before
drawing anything when it is hidden (`ComponentRoseArrow.java:86-87`,
`ComponentRoseSelfArrow.java:71-73`): no shaft, head, decoration or
label. Its tile is laid out as any other (T155): it keeps its row, its
label still sizes the columns, a bar it opens is drawn, its create and
destroy are drawn, and it takes an autonumber. A return answering it is
drawn and visible: `withBody(DOTTED)` replaces the hidden body
(`CommandReturn.java:120`, A5b). `hidden`, `dashed` and `dotted` each set
the body, so in a bracket the last of them wins
(`CommandArrow.java:490-496`): `-[hidden,dashed]>` and
`-[dashed,hidden,dotted]>` are drawn dotted with their label,
`-[dashed,hidden]>` is hidden, and `bold` changes nothing either way
(burl-ff's probes o1-o11 on the jar, 2026-10-16).

**A5d (a slanted arrow).** An `(N)` written beside a head (`->(N)`,
`->>(N)`, `(N)<-`, `(N)<<-`; the grammar allows it nowhere else) slants
the arrow by N pixels, both ends' N added (`CommandArrow.getInclination`,
`withInclination`). Which end drops depends on the heads at the picture's
two ends, whichever way the arrow is written (`ArrowConfiguration.getInclination1/2`
at 149874a, read against `B (10)<- A`, which draws as `A ->(10) B`):
- the **left** end drops by `inc1 = N` when the right end has no head (or
  a cross), else 0;
- the **right** end drops by `inc2 = N` when the left end has no head, a
  cross or a filled head, else 0.

`ComponentRoseArrow` then draws, with `x0` the arrow's left contact, `W`
its width (the right contact less `x0`, plus 1), `y` the arrow's y, and
`start`, `len` the level shaft's start and length after the heads take
their room:
- with `inc1 = inc2 = 0`, the level arrow, as A5a;
- else if `inc1 ≠ 0`, the shaft from `(x0 + start + len, y)` to
  `(x0, y + inc1)`;
- else the shaft from `(x0 + start, y)` to `(x0 + W − 2, y + inc2)`, the
  right head's tip.

Each end's head is its level shape moved down by its end's inc and rotated
about its tip, the left by `atan2(−inc1, W)` and the right by
`atan2(inc2, W)`: a filled head's polygon, and an async head's two
strokes. The tile is `inc1 + inc2` taller (`getPreferredHeight`), and the
label keeps its place. Both lifelines step their bars at
`y + inc2` (`CommunicationTile.onGaugeResolved` reads `getStartPoint`), so
a bar the arrow opens starts at the dropped right end. A return reuses
the slant with the rest of the arrow (`CommandReturn`, A5b). A
self-message's tile never reads the inclination: it is drawn level, at
its usual height. Measured in T176.

A decoration or half head at either end is drawn by the same rule (T179,
measured 2026-10-16). Each end's dressing is moved down by its end's drop
(`drawDressing1/2` at `UTranslate(pos, posArrow + inc)`), so a circle and
a cross sit at that end's dropped y, and neither turns. The cross is two
fixed strokes, and the circle needs no turning. A filled head's polygon,
a half head's included, and an async head's strokes turn about the tip as
before. The heads still decide the drops: `(10)<-o` and `(10)<-x` drop
both ends' dressings by 10, so the right circle or cross sits 10 below the
shaft's level right end, and the tile is 20 taller. `x->(10)`, `o->(10)`
and `/->(10)` drop only the right end; `//->(10)` drops neither. An `_`
changes nothing: `getDressing` strips it, and `-_>(10)` draws as `->(10)`.
The grammar takes a decoration only at the end away from the `(N)`. One
beside it (`->x(10)`, `->o(10)`, `-\(10)`, `(10)x<-`) is a syntax error
in 1.2026.8, and the shard's parser refuses it too. An edge message takes
no `(N)` in either grammar.

**A5e (a multicast message).** `A -> B & C : m` draws the message to B
as A5 does, and one more arrow to each `& X` receiver, in the order they
are written (`CommunicationTile.drawMulticast`, called from `drawU` before
the message's own arrow, at 149874a). Each extra arrow is the message's
own arrow with no label: the same heads, decorations, colour, line style,
thickness and slant, turned round when the receiver is left of the sender
so that its head points at the receiver. It runs from the sender's
lifeline to the receiver's, and neither end moves to a bar's edge
(`getPosC`, with no level added), so an arrow from an activated sender
starts 5 left of the message's own. The k-th extra arrow is 2k below the
message's arrow (`dy` starts at 2 and grows by 2), whether the label is
above or below the arrow. The sender is the one A5 reads off the arrow,
so in `A <- B & C` the extra arrow runs from B to C. `++`, `--`, `**` and
`!!` act on the first receiver only. The extra arrows add nothing to the
layout, because `addConstraints` reads no receiver: no column moves, no
row grows, and a group's frame keeps its size, so an extra arrow can
overlap the next row or run out of the bottom of a group's frame (T184).

The ink of the extra arrows can still make the body taller. The body's
height is the larger of where the last tile ends and the lowest point
anything was drawn at, plus 10 (`PlayingSpace.getPreferredHeight`, through
a `LimitFinder` whose box starts at 0); A2's `y + 10` is the first of the
two. Among a message's shapes only an extra arrow reaches below its own
tile (a ref's note can too, A13f). A level arrow's tile
ends 8 below its arrow, and the k-th extra arrow's filled head reaches
2k + 4 below it, so the third such head is the first to pass the tile's
end (a cross, reaching 2k + 5, passes it at the second). The body grows
when such a multicast is drawn last, or when nothing drawn after it
reaches as low. The lowest point is the one
`LimitFinder` reads from each shape. A line counts its lower end as drawn:
a cross's strokes, and an async head's strokes after they are turned
(T184 m27). A circle counts 3 below its centre (its box's top, plus its
height 8, less 1), which is always above the head beside it, so the shard
does not count it. A filled head counts its
lowest point *before* it is turned, because `UPolygon.rotate` keeps the
bounds the polygon had: under a slant, the head counts as its level shape
at the dropped tip (T184 m21). A hidden arrow draws nothing, so it adds no
ink.

Three shapes are kept apart. A self-message with a multicast, `A -> A &
B`, is drawn by the self-message's tile, which never reads the receivers.
B gets its column, and no arrow reaches it (T184 m14). A multicast back to
its own sender, `A -> B & A`, draws an arrow of width 0. A5a's arithmetic
gives that as a head whose tip is 2 left of the lifeline and a shaft from
the lifeline 6 to the left (T184 m15). Under `hide unlinked`, a receiver
that no other event names has no column, and 1.2026.8 throws a
NullPointerException in `drawMulticast` (`LivingSpaces.get` returns null).
The shard refuses that case by name. It draws a receiver that another
event links (T184 m22), and a self-message's unlinked receiver, which
the self-message's tile never looks up (m28).

### 8.4 Where a label goes

**A6 (label x).** Let `x1 < x2` be the arrow's two ends and `lw` the
label's measured width (padding excluded). The label's left edge is
(`ComponentRoseArrow.java:164-179`):

| alignment | label left edge |
|---|---|
| left (the default) | `x1 + 7`, plus 10 more if the arrow points left |
| center | `(x1 + x2 - lw) / 2` -- centred on the arrow |
| right | `x2 - 7 - lw`, minus 10 more if the arrow points right |

`skinparam sequenceMessageAlign` picks the row: `left`, `center`,
`right`, or `direction` (left for a left-to-right arrow, right for
right-to-left, center for both-ways) or `reversedirection` (the mirror)
(`Rose.java:299-333`). T53: default `x` at `C_A + 7`, `y` (right to
left) at `C_A + 17`; `center` puts `x` at 51.033 = (21.473 + 87.47 - 6.877) / 2, the
arrow's midpoint less half the label;
`right` puts it at `C_C - 6.877 - 17`; `direction` gives left for `x`,
right for `y`. The label never leaves the span between the two ends:
the width constraint of A5 is what guarantees the room.

**A7 (wrapping, `maxMessageSize N`).** `N` is a width in **pixels**, not
characters. The label is broken greedily at spaces: words are added to
the current line while the line's measured width stays `≤ N`; the next
word starts a new line; a single word wider than `N` is kept whole on
its own line, never split (T52: at `N = 60`, `a much much longer label
here` becomes `a much` / `much` / `longer` / `label` / `here`, the
widest line 45.136, and the columns end up 45.136 + 24 apart; at `N =
10` one word per line; `averyveryverylongsingleword` at `N = 60` stays
one 180.089-wide line). The wrapped label is then an ordinary
multi-line label for A5 (`lh` = lines × 17.706, `lw` = the widest
line). The style's own `MaximumWidth`, when set, wins over the skinparam
(`Rose.java:289-292`). A `\n` in a label always breaks, wrapping or not
(T4).

**Below the arrow.** `skinparam responseMessageBelowArrow true` moves the
label below the arrow -- **only for an arrow written right-to-left**
(`A <-- B`, `isReverseDefine()`), not for `B --> A`, which points the
same way (`ComponentRoseArrow.java:195-197`). The arrow is then at `top +
4` and the label box starts 1 below it; the tile height is unchanged
(`ComponentRoseArrow.java:144-150, 330-335`). T54: `A <-- B : y` has its
arrow at 87.774 and `y`'s baseline at 102.671; `B --> A : y` under the
same skinparam is drawn exactly as without it.

### 8.5 Self-messages

A message from a column to itself is a `CommunicationTileSelf`.

**A8 (self tile).** With `L = (lw, lh)` the label:

- **height** `= lh + 2 + 4 + 13 + 8 = lh + 27`: the label, the
  4-pixel head allowance, a 13-pixel loop (`getArrowOnlyHeight() = 13`),
  and the 4 + 4 padding (`ComponentRoseSelfArrow.java:316-323`). T25:
  27 unlabeled; T21: 44.706 with one line.
- **shape** (left to right, the default): an outgoing horizontal leg at
  `top + lh + 6` from the lifeline (or the bar edge, §8.7) to `x1 + 42`
  (`xRight = arrowWidth - 3 = 42`, `ComponentRoseSelfArrow.java:59-60,
  124-126`), a vertical leg 13 down, and the return leg back to 1 right of
  the start, with the arrowhead on it pointing at the lifeline. T21:
  legs at 75.774 and 88.774, x from 21.473 to 63.473 = 21.473 + 42.
- **label** above the outgoing leg, left edge at start + 7 (T21:
  28.473).
- **at a bar** (left to right; T17, T20, T67, T70): with `d` the depth
  at the message, its own activations counted, the outgoing leg starts
  at `C + 5 d_before` (the innermost bar's right edge before the
  message), and the rest of the loop is drawn off `R = C + 5 d`: far leg
  at `R + 42`, return leg and tip at `R + 1`, label at `R + 7`. A
  self-message that closes `c` bars opened before it (a `deactivate`
  after it, `--` on it, or a self-`return`) ends its return leg and tip
  at `C + 5 (d - c)`, with no `+ 1` (T71, T91, T92, T94, T95; two bars
  at once at depth 2 and 3, T189); T66, which
  closes only the bar it opened, follows the plain rule. A `deactivate` with
  nothing active closes nothing (T102). A destroy on a
  self-message (`!!`, depth 0) is centred on the lifeline at the return
  leg (T93).
- **right to left at a bar** (T96-T101, T185): the loop's outgoing leg and
  its return tip are placed by `ComponentRoseSelfArrow.drawLeftSide`
  (`:176-230`) from two things: L, the bars open before the message, and
  whether the message opens a bar, closes one or neither. How many bars it
  opens or closes does not change them. T185's table gives each end. With
  no bar opened or closed, both sit by the innermost bar's **left** edge,
  `C` at depth 0 and `C + 5 (k - 2)` at depth `k`: the outgoing leg 1 left
  of it and the tip 2 left of it. The far leg and the label sit 5 further
  left than T23's whenever the participant is active before the message
  (T99). The previous column's `C2` holds this one off (T97), and the
  loop's 5 extra reach grows the canvas (T99).
- **width** `W = max(lw + 14, 50)` (`arrowWidth + 5`,
  `ComponentRoseSelfArrow.java:325-327`).
- **x constraint** (left to right): the next column's `C_{i+1} ≥ C2_i +
  W` (`CommunicationTileSelf.java:166-183, 272-277`). T21: `B` 50 right
  of `A`; T22: 204.463 = 190.463 + 14. On the last column nothing is
  pushed and the canvas grows instead (T24).
- **right to left** (`B <- B`): the loop is drawn on the left, the
  label with it, and the constraint pushes this column: `C_i ≥
  C2_{i-1} + W` (`CommunicationTileSelf.java:170-176`; T23: `B` moves to
  50 right of `A`, loop from 29.473 to 70.473).

### 8.6 Found and lost messages

`[-> A`, `[<- A`, `A ->]`, `A <-]` are `CommunicationExoTile`s: one end
is a participant, the other a diagram edge. Height and contact are A5's.

- **Left edge (`[`).** The arrow spans from the diagram's left border to
  `C_A`, and it reserves its own width to the left of the target:
  `C_A ≥ 0 + W` with `W = lw + 24` (`CommunicationExoTile.java:173-181`).
  So a found message pushes *the whole diagram* right, not a
  neighbour (T51: `[-> A : in` puts `C_A` 35.388 = 11.388 + 24 right of
  the border; a 190.463 label, 214.463).
- **Right edge (`]`).** No constraint; the arrow's far end is `C_A + W`
  (`CommunicationExoTile.java:206-218`), which extends the diagram's
  right border if it passes the last head (T51: `B ->] : out`).
- The drawn line runs to the border itself (`getBorder1()`/`getBorder2()`,
  `CommunicationExoTile.java:220-232`): the diagram's own left or right
  extent, whatever set it.
- **A short message (`?`).** `?-> A`, `A ->?`, `?<- A` and `A <-?` are the
  same four types with the short flag (03 D18), and the flag changes
  only where the edge end is drawn: at `C_A - W` or `C_A + W`, the width
  the constraint reserves, not the border
  (`isFromLeftBorderMessage` and `isFromRightBorderMessage` add `&&
  !isShortArrow()` to the border test, `CommunicationExoTile.java:255-261`).
  The constraint, `getMinX`/`getMaxX` and the note position are the
  border form's. The label is aligned between the arrow's own two ends,
  as between two lifelines (A6; textDeltaX is 0), so a circle at the edge
  end moves the label in with that end, and at a bar, where only the
  participant end shifts, the label moves with it under every alignment
  (unlike T119 and T120). Measured 2026-10-16 on 1.2026.8 (T175).
- **At a bar.** The participant end takes §8.7's shift and the edge end
  stays where it is. A found message's constraint on `C_A` does not
  move, and neither does a left edge's label, which stays aligned off
  the lifeline (T119, T120). A right edge's label moves with the
  shifted end (T121). `++`, `--` and a `return` answering a found
  message are drawn as on any message, the return back to the edge
  (T122). A create or a destroy on one is refused by name: both
  versions draw what this does not explain (probes g6-g9, g13). All of
  this is measured 2026-10-11, and both versions agree.

### 8.7 Activation

**The fold** (A9). An `activate X`, `deactivate X` or `destroy X` line is
*attached* to the last message if that message involves `X`
(`SequenceDiagram.java:367-409`: "the life event must not be attached to
that message: it stays a standalone event" when it does not); `++` and
`--` are the same thing written on the message. An `activate` before
any message raises the participant's *initial* level
(`SequenceDiagram.java:378-382`). Then, per participant, the **depth at
an event** is the number of activations minus deactivations of that
participant in the stream before it, never below 0, where a message
also counts the activations attached to itself (`LiveBoxes.java:110-141,
143-210`).

**A10 (bars).** For each participant, walk its *steps*: every message
involving it contributes a step at its arrow y
(`CommunicationTile.java:185-198`); a standalone life event contributes
a step at its tile's top (`LifeEventTile.java:64-72`). A bar of depth
`d` opens at the step where the depth becomes `d` and closes at the
first later step where it drops below `d`, or at the end of the body if
it never does (`LiveBoxes.java:276-337, 398-420`).

- **x:** width 10 (`ComponentRoseActiveLine.java:113-116`), centred at
  `C + 5 × (d - 1)` (`LiveBoxes.java:398-401`, `LiveBoxesDrawer.java:149`).
  T20: three bars at x 81.379, 86.379, 91.379 around `C = 86.379`.
- **y:** a bar opened by a message starts at that message's arrow and
  one closed by a message (`--`, a `deactivate` attached to it, or
  `return`) ends at that message's arrow (T15: 75.774 to 107.48; T18:
  `return` ends it at its own arrow). A bar opened by a free `activate`
  starts at the top of the next tile (T19: 52.068). **When the bar would
  close where it opens, or above it** (measured 2026-10-05, T64-T67, T50; 1.2026.3
  and 1.2026.8 agree), three things happen, by what closes it:
  - a `deactivate` attached to the message that opened it (`A -> B ++`
    then `deactivate B`, or `activate B` then `deactivate B` after one
    message) draws the bar **13 tall**, from the arrow to the message
    tile's bottom + 5 (T64, T65; `LiveBoxes.java:79-87` moves the close
    off the open's step, and on an ordinary message the two readings,
    arrow + 13 and tile bottom + 5, coincide, since the arrow is always 8
    above the bottom); and under 1.2026.8 at least to the `deactivate` line's own
    tile when other tiles come between (T104: 26 tall past one free-destroy
    row). With notes written against the message, the tile is the
    message's whole row, the notes' included: 1.2026.8 ends the bar 5
    below the row, not below the arrow's own tile (T169: 19 tall under a
    one-line note, measured 2026-10-16);
  - a `destroy` attached to that message draws **neither the bar nor the
    cross** (T50), and under 1.2026.8 still cuts the lifeline at the tile
    bottom (§8.11);
  - on a self-message the activation steps at the loop's **return leg**,
    13 below its first leg (T17, T67), and a `deactivate` attached to the
    same self-message lands on the first leg, above the open: the bar is
    still drawn **13 tall** from the return leg, to the self tile's bottom
    + 5 (T66: 120.48 to 133.48). *Corrected 2026-10-05:* this bullet said
    no bar is drawn, which T66's own geometry contradicts; the scenario
    that seemed to confirm it read the first leg, where the bar is not.
  - a `destroy` attached to a self-message closes a bar opened before it
    at the loop's **return leg**, not its first leg as a `deactivate`
    does (`CommunicationTileSelf.java:120-125` at 1.2026.8: p2 for
    destroy, p1 for deactivate), and counts as a close for the return
    leg's depth, which lands on C at depth 1 (T109: the bar 44.706 tall,
    to 120.48; the return leg ending at 74.632 = C).
  - `--++` on a self-message closes a bar opened before it, then opens
    one (T188, 1.2026.8). The loop is the loop the same message draws
    with `--` alone: the opened bar is not counted, so with `L` bars open
    before it the far leg sits off `C + 5 L` and the return leg ends at
    `C + 5 (L - 1)`, on the lifeline at depth 1; with no bar open it is
    the plain loop, ending at `C + 1`. Right to left it is the
    right-to-left rule with the same count. The bar it closes ends at
    the **return leg**, as a `destroy`'s does. The bar it opens starts at
    the **foot of the message's row**: the self tile's foot, 8 below the
    return leg, or lower when a note written against the message reaches
    further. It then runs on as any bar does, and a `deactivate` attached
    to the same message closes it 5 tall, on its own step (T64's rule).
    Both ends follow from the Java: `CommunicationTileSelf
    .onGaugeResolved` steps the message at the end point because it tests
    `isActivate` first, and `LiveBoxes.getStairs` keeps that step for the
    deactivate but gives the activate its own `LifeEventTile`'s step,
    because a deactivate came first on the same message. That tile comes
    after the message's tile, a note's included, and the self tile's foot
    is `arrowDeltaY` 4 plus `paddingY` 4 below the end point (`ComponentRoseSelfArrow.getPreferredHeight`,
    `getEndPoint`). `LiveBoxes.getLevelAt` counts the deactivate and stops
    at the activate, which gives the loop its `--` levels.
- **A crowded close** (T170, 1.2026.8, measured 2026-10-16): a bar closed
  by a `deactivate` line in a run of consecutive life-event lines that
  carries another `activate` or `deactivate` of the same participant ends
  **5 below the close**, as a close at its own step does. This holds for a
  detached close (at its own tile) and for one anchored to the opening
  message past other tiles (at least to its own tile, + 5). Two
  `deactivate`s in a row end both the bars they close at one y; one bar and
  a second `deactivate` that closes nothing end it 5 lower too. Another
  participant's events in the run count for nothing. A message breaks the
  run, and so does a line that raises a detached `destroy`, which draws its
  own free-destroy row (an anchored one draws none and does not). An
  anchored close at a later message's arrow, and a `destroy` of the
  participant itself in the run, are unmeasured.
- **A bar reopened at once** (T170): when the other event is a detached
  `activate` that follows the closing detached `deactivate`, with nothing
  but life-event lines between, the closed bar ends 5 below the close (a
  crowded close) and the reopening draws **no bar**. That holds when the
  reopening is closed by a `deactivate` line, a `--` on a message or a
  return, or is left open, with nothing meeting it first. A message between
  the participant and another meets it; a self-message of the participant
  does not (`A -> A : y`, `A -> A ++` left open). A return meets it when the
  message it answers directly is the participant's, a self `++` included,
  and not when that message is others' (`B -> C ++` / `return r`) or its
  answer is no message (a return of a return). When something meets it
  first (left open after `A -> B : y`, or nested by `C -> A ++` / `return`
  or `A -> A ++ : s` / `return r`), 1.2026.8 draws the reopening, 18 or 31
  tall; that is unmeasured as a rule and **refused by name** ("a bar reopened straight
  after its deactivate, then met by a message before a deactivate closes
  it"). A message, a note, a divider or a detached `destroy` between the two
  draws both bars as usual.
  The pair after a message that involves the participant is an error in
  1.2026.8 ("Activate/Deactivate already done on A"), and one after `...`
  too ("You cannot Activate/Deactivate just after a ...").
- A delay (§8.10) cuts a bar into pieces with open ends
  (`LiveBoxesDrawer.java:105-121`; T60). Each piece is drawn in its own
  untitled group as a white-stroked rect with black left and right edges,
  and a black top or bottom only where the bar really starts or ends; two
  delays leave a middle piece open at both ends (both versions, probed
  2026-10-05). A bar that starts at a delay starts after it, as an ordinary
  closed bar, and two delays in a row leave no empty piece between them
  (burl-ff's D1, D2).
- **A command past a gap or a ref** (T186, 1.2026.8, measured 2026-11-06).
  An `activate` or `deactivate` line after a `|||` or `||N||` gap or a
  `ref`, with no message between, is still attached to the message before
  them (A9). But it steps at its own tile's top, as a standalone event
  does, and the message's depth does not count it. The message's
  look-ahead for the events attached to it stops at any event that is not
  a note, a message or a life event (`LiveBoxes.java:130-140`). The gap
  or ref records no step, so `getStairs` meets the event with no position
  and steps it at its own y (`:293-294`, `:308`). So an
  `activate` there leaves the arrow at the lifeline and opens the bar
  after the gap (g01: the arrow at 75.774, the bar from 108.774). A
  `deactivate` there runs a bar open across the message on to the line
  (g03: 64.706 tall after `|||`, against 31.706 at the message), and one
  that closes the bar the message opened gives the same picture as
  before (g05: 33). It does not matter whether the ref covers the
  participant (r01, r02), or whether a note comes after the gap (n01). A
  `destroy` there is T143's rule. After `...` every command is an error
  in both versions (04 T30). A group start, an `else` or a `newpage`
  between stops the look-ahead too, and the command is drawn the same way
  (T196); a `destroy` past one of them is refused by name.

**Return** (T18, T83-T87; measured 2026-10-05, 1.2026.3 and 1.2026.8 alike).
A `return` is drawn exactly as a dotted message from the receiver of the
message it answers back to that message's sender: its own row (an
unlabelled one is 14 tall, T83), its label, and arrow ends at bars by the
table below (T85 is T16's `-->` replies to the digit; T86 runs right to
left). It closes the answered bar at its arrow when one is active, and
draws the same arrow when none is (T84). A return answering a return goes
back the other way (T87). Refused by name in burl: a self-return (it closes
its bar on a loop whose return leg comes back to the lifeline, probe r5,
not drawn yet) and `& return`. `return #colour` was refused too until
2026-10-15; it is drawn now, with the arrow the return reuses (A5b, T154).

**Arrow ends at bars** (`CommunicationTile.java:340-368`). With `d_s`,
`d_t` the depths at the message:

| arrow | source end | target end |
|---|---|---|
| left to right | `C_s + 5 d_s` (right edge of the source's innermost bar) | `C_t + 5 (d_t - 2)` if `d_t > 0` (left edge of the target's innermost bar), else `C_t` |
| right to left | `C_s - 5` if `d_s = 1`; `C_s + 5 (d_s - 2)` if `d_s ≥ 2` (left edge of the innermost bar) | `C_t + 5 d_t` (right edge) |

T16: `B -> C ++` starts at 65.691 = `C_B` + 5, ends at `C_C` − 5 +
tip inset; T20: from depth 3 the reply starts at the depth-3 bar's left edge,
`C + 5` = 91.379 (the line itself is drawn from 90.379: a message line
is one pixel longer at its source end than its area, `ComponentRoseArrow.java:96-101`).

**Width.** A column's activation affects the x constraints only through
A5's `- 5` / `+ 5 d` terms and through `C2` (§8.2): T15 moves `B` from
54.496 to 57.35 because its bar is up at message `x`.

### 8.8 Notes

**A11 (note box).** `measure(text)` in the note font (13 pt,
`plantuml.skin:322-326`). The **preferred** size is (width × height):

| shape | width | height | citation |
|---|---|---|---|
| `note` (folded corner) | `tw + 6 + 15 + 2 × 5` (`tw + 15 + 15 + 10` when the text is centred) | `th + 5 + 5 + 2 × 5` | `ComponentRoseNote.java:65-71, 83-91`, `Rose.java:65-66` |
| `hnote` (hexagon) | `tw + 12 + 12 + 10` | `th + 4 + 4 + 10` | `ComponentRoseNoteHexagonal.java:58, 66-83` |
| `rnote` (rectangle) | `tw + 4 + 4 + 10` | `th + 4 + 4 + 10` | `ComponentRoseNoteBox.java:58, 66-83` |

The shape drawn is the preferred box inset 5 on every side (the outer
padding) -- the tile's extent is the preferred box, the ink is 5 inside
it. T26: `n` (8.034 wide, one line) is a 39.034 × 37.706 tile drawn as
29 × 27 (the oracle truncates the drawn size to integers,
`ComponentRoseNote.java:107-109`; burl need not).

**A12 (note x)** (`NoteTile.java:187-205`), `w` the preferred width:

| placement | tile left edge |
|---|---|
| `left of X` | `C_X - w` (the ink ends 5 left of the lifeline) |
| `right of X` | `C_X + 5 × depth_X` (the ink starts 5 right of the lifeline, or of its innermost bar) |
| `over X` | `C_X - w / 2` (centred on the lifeline) |
| `over X, Y` | `(C_X + C_Y) / 2 - w' / 2`, with `w' = max(w, D_Y - B_X)` |

So `note over X, Y` is centred between the two lifelines and at least as
wide as the two heads' outer edges (`NoteTile.java:172-185`): T27 `over
A, B` runs from `B_A` to `D_B` (ink 5 inside each), `over A, C` from
`B_A` to `D_C`. A note with no participant (`note across`, and a `note
over` of nobody) spans the first to the last column
(`TileBuilder.java:138-147`). T34: `right of B` with `B` active starts
at `C_B + 5` (ink at `C_B + 10`).

**A12a (an `activate` after a note right of X)** (T187). `A -> B : x`,
then `note right of B : n`, then `activate B` draws the note 5 further
right than it would be without the `activate`. A note carries no life
event, so the `activate` attaches to the message before the note
(`SequenceDiagram.activate`, `:363-409 @ 149874a`), and its bar opens at
that message, above the note. `depth_X` for a note right of X therefore
counts, beside the bars open at the note, each `activate X` that follows
it and is attached to a message (`LiveBoxes.getLevelAtInternal`, the
`Note` branch, `:183-203`). The walk that finds them starts after the
note and:

- passes other notes, and lines that make no event: a declaration, a
  `skinparam`, `autonumber`, `autoactivate`;
- steps over another participant's life events, a `deactivate X` and a
  `destroy X` (the note's level ignores a later deactivate, so neither
  subtracts), and an `activate X` attached to no message (raised before
  any, or after one that does not involve X);
- stops at anything else: a message, a divider, a gap, a group line, a
  ref.

It holds at any depth, 0 included, and on every participant kind (probes
a00-a09, f01-f08, g01-g08). A note left of X or over X does not move,
because neither reads `depth_X` (c01-c04). An `activate X` after a gap
`|||` still counts when the note sits between the gap and the command,
since the command still attaches to the message above the gap (probe
na1: the note at 67.628, against 62.628 without the `activate`). Its
transcript is in T186, since the gap is A10's rule.

A `/` row is different. To 1.2026.8 it is one `Notes` event and not a
`Note`, so a note in it never walks, and the row stops the message's own
look-ahead for its life events (`nextLife`, `:130-140`). A command
attached to the message before a `/` row and written after it then
moves the arrow or the bar in some shapes, and not in others (probes
m01-m10 and q01-q25, and burl-support's s01-s04 and p10-p12, measured
2026-11-07):

- an `activate` always moves it (m01, m03, s01, s04, p10);
- a `deactivate` moves it when it closes a bar and its message carries
  no `activate` of the same participant (m02, q01, q04, q06, q23);
- a `deactivate` whose message carries such an `activate`, as a `++` or
  as an `activate` line before the row, is drawn alike by the shard and
  1.2026.8 (s02, p12, q03, q20), and so is one that closes no bar (q24).

The shapes that move are refused, "a lifeline command after a / note
row", at the command's line. A `destroy` there draws no cross, as T183
says, and at an open bar ends it at the destroy line (T199).

**Where the bar of an `activate` after a note starts** (T190). The note
also ends the message's run in `getStairs` (`:276-334`: a `Note` sets
`lastMessage` to null). So the `activate` line steps at its own tile,
the note's bottom, and not at the message. The message's own step still
counts the line, because `nextLife` passes notes. `drawOneLevel`
(`:388-412`) opens a level only at a step whose indent equals that
level. So:

- when the message activates the participant before the note too (a
  `++`, or an `activate` line before the note), the bar the later line
  opens starts at the line's own tile, below the note. Its end is
  unchanged. It is 10 tall when nothing follows and it runs to the foot
  of the body (pop25013's g52), and it is only its piece after a delay
  when a `...` follows (p31; d272). This holds for a note left, right or
  over, `note across`, an hnote or an rnote, two notes, a self-message,
  several such lines (each at its own level, all from the one tile), a
  reply, a `deactivate` after it, and a `|||` gap after it, where T186's
  walk takes over (p01-p04, p07-p11, p13-p18, p22, p24, p27);
- when nothing activates the participant before the note, the message's
  step opens the top level itself. One `activate` after the note keeps
  its bar at the message, as A12a above says. Two or more after it make
  the jar draw that top level from the message down to the note's bottom
  as well, a piece that belongs to no bar the fold builds (p05, p06, p20;
  pop25013's g484). That shape is refused as "a level the jar draws from
  the message to a note's bottom when two activates follow the note".

A note on the message itself (`note right : n` with no participant) is
part of the message to 1.2026.8 and changes nothing (p12). With a `/`
row in place of the note and two activations on the message, the shape
is still refused, as "an activate after a / note row on a message that
already activates it": the jar draws a lone `/ note` like a plain note
(p30), but whether it reads it as a `Notes` row is not measured. The
shard reads the step off the same walk as T186's closes
(`ActivationGeometry.stair_hold`).

**A13 (note y).** A standalone note is a tile of its preferred height
(T26: 37.706). `note left`, `note right` with no participant, written
right after a message, attach to that message (`TileBuilder.java:102-121`):
`left` goes left of the message's leftmost end, `right` right of its
rightmost end; the row is `max(message height, note height)` tall, the
note's top at the row's top (ink 5 below it) and the arrow where A5 puts
it (T33, T35: a three-line note makes the row 73.118).
Measured 2026-10-05, alike under 1.2026.3 and 1.2026.8: `left` ends the
note's box at the leftmost end's lifeline and `right` starts it at the
rightmost's, whichever way the arrow points; both may follow one
message, drawn after it in the order written; a note may overhang the
last column and grow the canvas; and with nothing before it the note is
not drawn. In a group, a message with a note on it is one tile to
1.2026.8 (`CommunicationTileNoteRight`/`Left`): a note on its right
pushes the next column (T41), one on its left pushes the group's own
columns.

**Which event a note attaches to** (T166). The note goes to the last
event that can carry one (`SequenceDiagram.getLastEventWithNote`,
`:154-159 @ 149874a`, and `FactorySequenceNoteOnArrowCommand.java:211`):
any message, a self-message and an edge message included, a `ref`, or a
group's end. A lifeline command, a divider, a delay, a gap and another
note carry none, so a note written past them attaches to the message
before and draws exactly as if written under it (T166: the same SVG).
- **On a self-message** (`CommunicationTileSelfNoteLeft`/`Right`,
  `TileBuilder.java:104-112`): a left note ends at the loop's `getMinX`
  and a right one starts at its `getMaxX` (`CommunicationTileSelf.java:
  263-277`). Left to right those are the lifeline and `posC2` plus the
  loop's width; right to left, the lifeline less the loop's width (less 5
  when a bar is open) and `posC2`. The row is the taller of the loop and
  the note, the note at the row's top. An `hnote` or `rnote` there is a
  folded note, sized and outlined as `note` (both tiles ask for
  `ComponentType.NOTE`, `:102`; T198), in its own kind's paints: the
  tile passes the note's style along (`getUsedStyles()`), so
  `hnoteBackgroundColor`, `hnoteBorderStyle` and the rest reach the
  folded outline and its text. A second note on one self-message
  makes 1.2026.8 fail (the builder casts the wrapped tile to the bare
  self tile, so the shard refuses it as the oracle does), and so does a
  note beside one after a note above or below it (`ClassCastException`:
  `CommunicationTileNoteTop` or `Bottom` cannot be cast to
  `CommunicationTileSelf`; all 14 such sources of census 1226).
  **Re-measured on 1.2026.10 (a00eddaf), 2026-11-18, plan 1354 G2 and
  G3:** upstream be41235d draws both, each note wrapping the tile before
  it; the shard draws them (`spec/fixtures/render/oracle/selfnotes-*`,
  `selfstack-*`).
- **On an edge message** the side written is overridden: a message to or
  from the left edge takes its note on the right, one at the right edge
  on the left (`MessageExo.overrideNotePosition`, `:62-69`), placed from
  the participant alone (`TileBuilder.java:122-135`).
- **Past a lifeline command or another note** (A13f, T174): an
  `activate`, a `deactivate` and a standalone note (`note over`,
  `hnote over`) carry no note either, so a note past them attaches to the
  message before too (a01-a12, o01-o04). The bar a later `deactivate`
  closes under such a row runs to the row's bottom + 5 (barnote's rule,
  A10; with a note below the message the row is the stacked one, b01-b04:
  60.706 where master drew 55.706).
- **On a `ref`** (A13f, T174; `ReferenceTile`, `:70-87`, `:138-150`,
  `:163-180 @ 149874a`): the ref keeps one note a side, the last written,
  and draws an earlier one on that side not at all (r04, r12); each at
  the ref's top, a left one ending at the ref's `getMinX` (its leftmost
  head's left) and a right one starting at its `getMaxX`; the row is the
  ref's own height (`getPreferredHeight`, `:154-157`), a taller note
  hanging below it (r07); the notes grow
  `getMinX`/`getMaxX` and so the canvas and a group's frame (r08, r14).
  The body does not stop at the row under a hanging note: it ends 10
  below a folded note's or an hnote's outline and 9 below an rnote's
  rectangle, or 10 below the last row when that is lower (r07:
  lifelines to 178.774, the note's bottom 168.774, where the row alone
  ends them at 142.824; four-line rnote, rectangle to 166.774 and
  lifelines to 175.774). A later row still starts under the ref (h04:
  the next arrow at 156.53), and in a group the frame stops at the ref
  and the note runs past it (h05). Measured 2026-11-06 by
  lane-puml-notepast on the jar, every style left and right over two to
  five lines. The body is extended by A5e's rule: it ends 10 below the
  larger of the last row's end and the lowest point drawn
  (`PlayingSpace.getPreferredHeight`, through a `LimitFinder`). An rnote
  is a rectangle, and `LimitFinder.drawRectangle` counts its far corner
  at its height less 1, so it ends 9 below; a folded note's and an
  hnote's outlines count their points as drawn. A `newpage` cuts at its own top, where the
  next page starts: 1.2026.8 draws again on the next page each of the
  note's text lines whose baseline is past the cut (h07; support's p02,
  only the last line), and a folded outline crossing the cut with every
  line above it carries nothing (p01, drawn). Refused, "a note on a ref
  running past a newpage", when a text line is past the cut, or an
  hnote's or rnote's outline (its clipping unmeasured); one inside its
  page is drawn (h09).
  A `top` or `bottom` note on a ref is dropped with a warning 1.2026.8
  draws as a banner, "This position is ignored: TOP" (`Reference.addNote`,
  r05, r06): refused, "a note above or below a ref".
- **Still refused by name**, each measured to differ or unmeasured: a
  note after a group's `end` ("a note against a group's end": 1.2026.8's
  `GroupingTile.drawNotes` draws it beside the frame's top, with frame
  clearances of its own, e01-e03), after a `&` row ("a note against a &
  row"), after a destroy attached to nothing ("a note after a destroy
  attached to nothing"); an `hnote` or `rnote` beside a self-message under
  `RoundCorner` (drawn folded, so its outline bends as a note's does:
  "skinparam RoundCorner with a note"), or under its own kind's
  `hnoteRoundCorner` or `rnoteRoundCorner` other than 0, which bends it
  the same way ("skinparam hnoteRoundCorner 10 with a note beside a
  self-message"); a right note on a self-message in a
  group (the frame 8 wide of 1.2026.8); a note on a self-message in a
  diagram with a box (the margins it grows, unmeasured); a second note on
  an edge message (1.2026.8 keeps the canvas, the shard grows it: 237
  wide where the oracle has 96, probe d3).

**A note above or below a message** (A13b, T168). `note top` and `note
bottom` against a message or a self-message wrap its tile in
`CommunicationTileNoteTop`/`Bottom` (`TileBuilder.java:117-120 @
149874a`; `CommunicationTileNoteBottomTopAbstract.java`). Measured on the
jar, 2026-10-16, over 65 probes (t00-t26, u01-u20, x00-x17):
- **The row** is the message, `spacey` 10, and the note, stacked
  (`getPreferredHeight`, `:88-92`): the note under the message for
  `bottom`, over it for `top`, the message then drawn the note's height
  plus 10 lower (t01: a 31.706 message and a 37.706 note make a row
  79.412 tall; t02 draws the arrow at 123.48 where it had 75.774).
- **The note** starts at the message tile's `getMinX`
  (`getNotePosition`, `:105-108`): its leftmost lifeline, whichever way
  the arrow points (t03), and a self-message's loop's left edge (t07,
  t20). It is the folded `NOTE` whatever is written
  (`getComponent`, `:94-99`; an hnote or rnote draws the fold, t17, t24).
  It grows the canvas (`getMaxX`: the message's or the note's right,
  t05) and the frame of a group around it (t14), and pushes no column
  (`addConstraints` is the message's).
- **The connector** (`drawU`, `drawLine`, `:96-103`): a line, `UStroke(2,
  2, 1)` in the diagram's `LineColor` (#181818; `ArrowColor`,
  `sequenceLifeLineBorderColor` and `monochrome` leave it, u01-u03),
  from the middle of the message's `getMinX`..`getMaxX` at its contact
  (`getContactPointRelative`; a self-message's is 2.5 below the plain
  arrow's, `ComponentRoseSelfArrow.getYPoint` `:310-314`) to the note's
  middle, `paddingY` 5 into a note below and 10 short of the bottom of a
  note above. 1.2026.8 writes it twice, the same, once after the boxes
  and the group bodies before the first lifeline, and once after the
  note (t01, t14, t25).
- **On an edge message** the position is overridden like any other
  (`MessageExo.overrideNotePosition`): drawn beside the participant, away
  from the edge (t12).
- **Still refused by name**: an hnote or rnote
  (the shard sizes their own padding, unmeasured); one above a creating
  message (A13e; one below draws); one on a `&` row (t18, already refused as a parallel member
  after a row); a note above a message any lifeline event attaches to,
  `!!` included: 1.2026.8 leaves what the row anchors (a bar's start,
  the cross) at the unmoved arrow while the arrow moves down (u09: the
  bar from 75.774, the arrow at 123.48; x10: the cross at 75.774).

**A note on a message whose `!!` destroys a participant** (A13c, T168)
is drawn as on any other message, and the `!!` cuts the lifeline at the
bottom of the row the note makes: `top + max(message, note)` beside it
(x01: 89.774 for a 37.706 note on a 31.706 message, which is the 6 lower
that kept it refused; x16: 125.186 under a three-line note; a
self-message's 44.706 is taller than one note, x11), and the stacked
row's bottom under one (x07: 131.48; x13, a self-message, 144.48).

**A note on a message that creates its target** (A13e, T173). Measured
on the jar, 2026-10-16, over 21 probes (c00-c20):
- **Right of it** the note starts at the right end's `getPosD`, the
  right of its head box (`CommunicationTileNoteRight.getNotePosition`,
  `:96-101 @ 149874a`: `isCreate()` reads `getPosD`, no bar delta),
  whichever end was created: the created head's right (c01, a wide name
  c06, an actor c14), or the sender's when the created participant is on
  the left (c03: A's head right, 122.735, and the note's box from
  127.735). Bars on either end do not move it (c05, c16).
- **Below it** (A13b) the message's points are its sender's lifeline and
  the created head's near edge (`CommunicationTile.getPoint2`: `getPosB`
  rightward, `getPosD` leftward), and its row is the head's height: the
  note under a rightward create starts at the sender's lifeline (c10:
  26.473, the connector from the middle of 21.473..79.195), under a
  leftward one at the created head's right (c12: 58.54).
- **Left of it** it was already drawn (c04, cn5).
- **Above it** stays refused, "a note above a message that creates its
  target": the created head moves down with the arrow while the row's
  `onGaugeResolved` starts the created lifeline at its unmoved top (c11).

**Several notes on one message, one of them above or below it** (A13d,
T171). Each note wraps the tile before it, in the order written
(`TileBuilder.java:102-121 @ 149874a`), so the row is the wrappers
composed, measured over 52 probes on the jar, 2026-10-16 (s01-s52: every
pair of a top or bottom note with any note, after a plain message either
way and a self-message either way, three notes, wide side notes):
- A **top or bottom** note starts at the `getMinX` of the tile it wraps,
  which a left note inside it has moved to that note's left edge (s05:
  the top note at the left note's x), and its connector runs from the
  middle of that tile's `getMinX`..`getMaxX`. A top note moves everything
  it wraps down by its height plus 10: the arrow, the notes, and their
  connectors (s02: the bottom note's connector moves with the arrow).
- A **side** note wrapping a stacked tile stands at the row's top, beside
  everything (s09: a left note level with the top note above the arrow),
  and makes `getMinX` (left) or `getMaxX` (right) its own edge.
- **The contact** every wrapper passes outward is the one it was given,
  unmoved by a top note inside it (`getContactPointRelative` returns the
  inner tile's): so a connector outside a top note leaves from where the
  arrow was before the top note moved it (s01: `note top` then `note
  bottom` draws the bottom connector from 75.774, the arrow at 123.48;
  t10).
- **A self-message** takes a side note only as its first wrapper
  (`CommunicationTileSelfNoteLeft` casts the tile it wraps to the bare
  self tile): a note beside it after one above or below it makes
  1.2026.8 fail (exit 200, s33-s36, s45-s48), and the shard refuses it so,
  "a note beside a self-message with a note above or below it". A side
  note first and then a top or bottom one draws (s29). **Re-measured on
  1.2026.10 (a00eddaf), 2026-11-18, plan 1354 G3:** upstream be41235d
  lets a side note wrap any tile, so it draws: a right note starts at the
  top or bottom wrapper's `getMaxX`, the larger of the loop's and the
  loop's `getMinX` plus that note's width, and a left note ends at
  `getMinX`; both sit at the row's top. An earlier note on the same side
  stays drawn and in the canvas (`selfstack-rtr-wide`), where on an edge
  message the later one supersedes it. The refusal is gone.
- **Two notes on one side** of a message: the later wrapper makes its own
  note's edge the row's `getMinX` (left) or `getMaxX` (right), not the
  wider of the two, so an earlier, wider note on that side reaches
  neither the canvas nor a group's frame. On the left that is all
  (probes rr3-rr8, 2026-10-16: the canvas and the columns as 1.2026.8;
  on master the earlier note pushed both, 202 wide where 1.2026.8 has
  109 for rr4). On the right 1.2026.8's canvas still reaches the earlier
  note's ink (rr1: 146, where the composed edge gives 142 and the ink ends
  at 145.47), by a rule measured on that one probe, so "a second note right
  of a message, an earlier one reaching further right" is refused by name
  (burl-ff's u11e 420). Both were drawn wrong on master, with or without a
  note above or below.
- **In a group** the frame takes the wrappers' composed `getMinX` and
  `getMaxX`, but the next column is pushed only by the outermost wrapper,
  and only when it is a side note on that side: `stableMaxX` and
  `stableMinX` (`GroupingTile.java:538-588 @ 149874a`) whitelist
  `CommunicationTileNoteRight`/`Left` and the self-message's, not
  `CommunicationTileNoteTop`/`Bottom`. So `note top` then `note right`
  pushes the next column past the right note (probe g01; burl-ff's 178),
  and `note right` then `note left` pushes nothing on the right (g06:
  master pushed C to 448.513 where 1.2026.8 has 283.548, relayed from
  burl-ff). A top or bottom wrapper outermost on a rightward self-message
  keeps `Tile`'s `getDrawnMaxX`, which is `getMaxX`, so the frame reaches
  the loop's reserved right, 8 past its drawn one (g12, g14, g15, g17;
  leftward the two agree, g16). Probes g01-g17, 2026-10-16: 16 equal to
  1.2026.8, g05 refused (a right note on a self-message in a group).

**Wide notes do not push columns** (T28, T29). A note wider than the
room beside its lifeline overlaps the neighbouring column and grows the
canvas on its own side; the columns keep their A4 spacing. The Java
explains it: a note does record its overflow as a margin on its
participant (`NoteTile.java:236-250`, `ensureMarginBefore`/`After`), but
the column spacing constraint of §8.2 was registered *before* the tiles'
constraints (`SequenceDiagramFileMakerTeoz.java:112-115`) with the
margins' values at that moment baked in (`LivingSpace.java:293-299`,
`addFixed(-marginBefore)`; the comment at `:301-340` says so in as many
words), so the margin reaches only box frames (§8.12). T28: `note right
of A : <178.906-wide>` covers `B`'s lifeline, `B` stays 33.023 from `A`;
`note left of B` hangs left past `A` and the canvas's left edge moves.
The classic engine behaves the same on these probes (T62, `n06c` and
`n07c`). **This is a
place burl should consider differing** (see *Where burl differs*).

### 8.9 Groups

A group (`alt`, `opt`, `loop`, `par`, `break`, `critical`, `group`) is
one tile containing its children's tiles (`GroupingTile`).

**A14 (header).** The header is a tab: the keyword (or, for `group`, the
first label) in bold 13 pt (`plantuml.skin:123-129`), padded `(1, 30, 1,
15)` (`ComponentRoseGroupingHeader.java:76`), followed by the bracketed
second label `[label]` in bold 11 pt (`plantuml.skin:116-121`). For `alt
ok` the tab reads `alt` and the second label `[ok]`; `group a b` has
tab `a b` and no second label; `group a [b]` has tab `a` and `[b]`.

- tab width `= kw + 15 + 30`, tab height `hh = kh + 2` (T36: `alt`,
  16.559 wide, gives a tab 61.559 × 19.706, its lower-right corner cut
  10 × 10);
- header width `= tab width + (15 + sw if a second label, else 0)`
  (`ComponentRoseGroupingHeader.java:108-118`, `commentMargin = 0`);
  the second label starts 15 right of the tab.
- **`kw` is `group`'s first label as written**, with the whitespace
  between it and its `[`, though the tab draws it trimmed. Measured
  2026-10-05 under 1.2026.3: `group foo[bar]`, `group foo [bar]` and
  `group foo  [bar]` draw `foo` alike and tabs 66.421, 69.801 and 73.181
  wide, one 3.38 space apiece. `group [bar]`, with no first label, draws
  a tab 2 tall whose cut corner runs above it; the shard refuses it.

**A15 (frame).** Constants (`GroupingTile.java:83-92`): `MARGINX = 16`,
`EXTERNAL_MARGINX1 = 3`, `EXTERNAL_MARGINX2 = 9`, `EXTERNAL_MARGINY = 4`,
`MARGINY_MAGIC = 20`.

- **x extent:** `frame.left = min over children of (child.minX - 16)`,
  `frame.right = max(max over children of (child.maxX + 16), else
  labels' right ends, frame.left + header width + 16)`
  (`GroupingTile.java:188-225`). A message child's extent is its two
  ends; a self-message's the drawn loop; a note's its box; a nested
  group's its frame plus `3` on the left and `9` on the right
  (`GroupingTile.java:984-990`). T36: `A -> B` inside `alt ok` gives a
  frame from `C_A - 16` to `frame.left + 97.701 + 16`; T38: a group over
  `B`, `C` only starts at `C_B - 16`; T40: a 176.901-wide label makes the
  frame 176.901 + 45 + 16 wide whatever the messages are.
  A divider is a child too, spanning from the first head's left (x 0)
  to its own width `tw' + 38` (§8.10), so a group holding one starts at
  `-16`. An empty group's frame starts at x 0: as if its children were
  `{16, 16}`. Both from burl-ff's G1c and G1d, 2026-10-05, alike under
  1.2026.3 and 1.2026.8: `loop c1` / `end` puts the frame at the first
  head's left (13) and A at 24.473; `group c1` / `B -> A : r` /
  `== phase ==` puts the frame 16 left of A's head and A at 40.473.
  Both are @oracle scenarios in 08's feature file.
- **A create's target end** (T167): a message that creates its target,
  `**` or a `create` line before it, frames the target's whole bar
  stack at the creating row, from `C - 5` to `C + 5d` at depth `d >= 1`,
  and counts bars opened before the group too. That is unlike any other
  message, whose end counts only the bars the group itself opens (G4).
  So a leftward create into a column holding bars starts the frame
  `C - 21`, 5 further left than at no bar, at every depth; a rightward
  one ends it at `C + 5d + 16`, 5 further right per bar. Bars opened
  after the group, or closed before it, add nothing. The rightward half
  is read off `CommunicationTile.getMaxX` at `149874a`: the left end
  plus the arrow's preferred width, `max(rightPoint, leftPoint + width)`,
  and the measured widths are `73.824 + 5d`. The leftward half is
  measured only: `getMinX` names the head's right edge, `getPosD`, and
  which term carries the bars there is not traced.
  **The columns beside it clear that stack too.** In 1.2026.8 a create
  is also a life event: `GroupingTile.stableMaxX` and `stableMinX`
  count a `LifeEventTile` at its drawn edge, and never a plain message
  (read at `149874a`). So the column after the group's rightmost one
  starts 25 past the created column's stack, `C + 5d + 25`, and the
  created column starts 25 past the column before the group's leftmost,
  less its stack's left edge. Each nesting level adds 25, as
  `ensureClearsFrameOf` recurses with `25 + 16 + 9`. A plain message
  gets neither push in a nested group. Measured (T167, and burl-ff's
  groupcreate pass, 152 sources): the next column at `X + 36.424 + 5d`
  in one group, `+ 25` a level deeper; `n0`'s created column at
  `C_A + 50` two levels deep, where master drew it at `C_A + 32.575`
  with the outer frame over A's lifeline.
- **A message with a note, in a group** (T172): the bar a message opens
  pushes the next column as it does for a bare message, whatever note
  the message carries. In 1.2026.8 the activation is its own life event.
  `stableMaxX` counts it, and never counts the `CommunicationTileNoteLeft`
  the message and a left note make. So `A -> B ++ : open` / `note left : n`
  in a group puts C at the bar's right edge + 25, as without the note:
  5 further right than the shard drew it, and 23 at two groups deep. A
  note on the right was already drawn right, through the note's own
  edge (`CommunicationTileNoteRight` is in `stableMaxX`).
- **nesting:** an inner frame sits `16 + 3 = 19` inside its parent on
  the left and `16 + 9 = 25` on the right when it is the widest child
  (T39: outer left 13, inner 32; inner right 173.529, outer 198.529).
- **y:** the group tile's top is `y`; the frame is drawn from `y + 4`;
  the first child tile starts at `y + 4 + hh + 10`
  (`GroupingTile.java:154-158`); the frame's height is `hh + body + 10`
  and the tile's `hh + body + 20 + 8`, where `body` is the children's
  stacked height (`GroupingTile.java:349-365`). T36: previous tile ends
  83.774, frame 87.774..149.186 (61.412 = 19.706 + 31.706 + 10), next
  tile at 163.186.
- **the canvas, not the columns.** A frame hanging left of the first
  column moves the canvas's left edge (T36: `C_A` = 29 instead of
  21.473, so that `C_A - 16 - 3` is the left border).
- **the columns around the frame (1.2026.8).** 1.2026.8's
  `GroupingTile` (read at the v1.2026.8 tag,
  `ensureFollowingParticipantClearsFrame`,
  `ensurePrecedingParticipantClearsFrame`, `ensureClearsTitleOf`) keeps
  the columns outside a group clear of it with separate constraints,
  not with the frame as drawn. With `m = 16 + 9 = 25` at the top level:
  - **the column after the group** (the one right of the rightmost
    touched column) starts at least `m` right of the rightmost touched
    lifeline; `m` right of every note's, ref's and divider's right edge
    in the group; and right of the header, measured from the leftmost
    touched lifeline: `C_first + header + 16 - 32 - overhang + m`, i.e.
    header + 9 at the top level. `overhang` is the reach of a note
    anchored on that lifeline: a `note left of` its width, a `note over`
    one column half of it, anything else 0. Messages count only through
    the lifeline; else labels not at all (g11).
  - **the group's own columns**: every note's and ref's left edge stays
    `m` right of the lifeline before the leftmost touched one, and that
    lifeline itself 25 right of it. A divider does not count on this
    side.
  - **a nested group** repeats both lists with `m` 25 larger, its header
    from its own leftmost touched lifeline. An empty one touches
    nothing and pushes nothing.
  - **the next column's margin is baked in.** Every push on the next
    column is on its `posA`, the head's left less its `marginBefore`,
    and `LivingSpace.getPosA` bakes the margin's value in when the
    constraint is made. A note on that column grows the margin by how
    far it reaches left of the head (`NoteTile.ensureOwnBoxClearsNote`)
    when its own constraints are added: tiles in order, a group's
    children before the group's clearance. So such a note counts only
    if it comes before the group's last tile (g41j against g41k: 9.393,
    the rnote's 20.817 less C's half head). A note over two columns
    is left out: its overflow is read off positions before the solve,
    unmeasured.
  A column is touched by a message's ends, a note's or a ref's
  participants (a `note across` touches all), at any depth.
  **Under 1.2026.3 none of this exists**: the frame may overlap the
  next column (T41) and nothing moves. The spec follows 1.2026.8.
  Measured under 1.2026.8: T41; g4 and g10 (2026-10-05, the header and a
  child binding); g41a-g41k below (burl-ff's G1a-G1h, 2026-10-05); and
  106 probes, compared clean on every shape to three decimals.
  *Corrected 2026-10-05, twice.* First written as offsets from the
  touched columns' centres, which holds for messages only: it put a
  nested group's next column 18.07 short (g41a) and a group holding
  `note left of A` 46.47 too far (g41b). Then written as "9 right of
  the frame as drawn", which put C 3.328 short when a divider pulls the
  frame left of a `critical` header, and missed that a note's box moves
  the group's own columns (g41c-g41h). **The 2026-10-05 line "the
  leftmost-lifeline arm cannot bind, so it is not written" was wrong**:
  for messages alone it cannot, since two head centres are never under
  27 apart, but a note's or a ref's box binds it (g41c, g41d).
  - **An else label does not push.** It widens the frame (A16) but not
    the next column: a 176.219 label over `A -> B` makes a 183.219
    frame, and `C` stays at 110.983 under it (2026-10-05, 1.2026.8).
  - **A note over two columns, or across**, reaches `min(x, B_1)` to
    `max(x + w, D_2)` (`NoteTile.java:279-296`), for the frame and the
    canvas, where `x .. x + w` is its box when the text is wider than
    the heads, and its drawn outline (the box less 5 each side) when the
    box is stretched to them. Alike under both versions: `note over A, L
    : x`, L's head 120.68 wide, puts the frame 16 left of the outline,
    19.433 left of A's head (an @oracle scenario in 08's feature file).
- **unclosed group:** closed at the end of the diagram (T42).

**A16 (else).** An `else` is a tile inside its group: a dashed line
across the whole frame at the tile's top, and its bracketed label
(`[label]`, 11 pt, padded `(1, 5, 1, 5)`) below it at `frame.left + 5`
(`ComponentRoseGroupingElse.java:65-66`). Height `= lh + 2 + 4`
(`ComponentRoseGroupingElse.java:116-121`, the teoz branch; `ElseTile.java:135-145`),
where `lh` is the label's: a bare `else` has no text and is `2 + 4`
(g41i, burl-ff's G1g, 2026-10-05: 14.982 shorter than a labelled one).
T37 under 1.2026.8: the line at 150.186 right under the previous
message's tile (149.186), the next message's arrow at 193.874 = 149.186
+ 20.982 + 23.706. **1.2026.3 differs:** the line is 10 lower and the
tile 12 taller (T37). The spec follows 1.2026.8. The label's baseline is
the line + 2 + its ascent (T37: 163.945), and its right end, as A15's
frame reads it, is `frame.left + 5 + width + 2`. Measured 2026-10-05
under 1.2026.8: `[a very very long else label here]`, 176.219 wide,
makes a frame 183.219 wide, not the 186.219 the padding would give.

### 8.10 Dividers, delays, gaps, pages

| element | tile height | x extent | citation, transcript |
|---|---|---|---|
| `== text ==` divider | `lh + 8 + 20` (13 pt bold, padding 4) | the whole diagram, border to border; its own width `tw + 8 + 30` can widen the diagram (the oracle measures the label as `CommandDivider`'s greedy group keeps it, trailing spaces included and drawn trimmed: T43's `== ... ==` keeps one, 60.773 + 3.38 = 64.153 wide; `==tight==` keeps none and is the text alone, T142) | `CommandDivider.java:56-62, 84`, `DividerTile.java:86-119`, `ComponentRoseDivider.java:67, 88-99, 129-136`, `plantuml.skin:179-187`; T43 |
| `...` delay | `lh + 8 + 20` with the 11 pt label, `28` bare | label centred between the first and last lifelines (its x extent is `middle(first, last) ± w / 2`, `w` the label's width and none bare, `DelayTile.getMinX`/`getMaxX`: a long label grows the canvas, and a group's frame takes the extent in, 16 outside it; measured 2026-10-05, alike under 1.2026.3 and 1.2026.8: a 186.757 label between two lifelines starts at the canvas margin (x 10, canvas 207), and a bare one in a `loop` over four columns frames at their middle - 16. Every lifeline breaks over the tile, dotted between two titled pieces, T44. *D1, 2026-10-05:* `w` is the label as written, spaces and all, and the label is drawn without the spaces at either end, from where it would have started (`... 5 minutes later ...` reserves 83.6214 and draws 77.9014, 2.86 in); U+00A0 is kept; a label of spaces alone is drawn untrimmed, as U+00A0; `......` is bare; a tab is refused, since `...\ttab\t...` draws at the middle exactly. Text art keeps the spaces, so the parser does too) | `DelayTile.java:76-131`, `ComponentRoseDelayText.java:54, 73-80`; T44 |
| `\|\|\|` gap | 25 | none | `HSpaceTile.java:73-75`, `SequenceDiagram.java:278-279`; T45 |
| `\|\|N\|\|` gap | N | none | T45 |
| `newpage` | `1 + 2 × 10` | none | `NewpageTile.java:52, 103-105`; T46 |
| `ref over` | the frame + 5; the frame is `hh + n × lh(12) + 8`, `hh = lh(13) + 2`, starting at the tile's top | from the first named head's left + 2 to the last one's right - 2, at least `ref` bold 13 + 45 and the widest line + 8 wide; over two columns or more the last is pushed to fit, over one the frame overhangs and widens the canvas (its extent ± 2). The tab is drawn at integer size (63 × 19), `ref` at its left + 13; each line is centred, the first baseline at the top + trunc(hh) + 4 + ascent(12); a `\n` breaks | T59; nine diagrams measured 2026-10-05, 1.2026.3 and 1.2026.8 alike (`spec/render_refs_spec.cr`) |

- A **divider** draws a double line at mid-height across the diagram
  and its text in a box centred on the diagram (T43: box 22..62.153 on
  a 10..74.153 line).
- A **delay** breaks every lifeline for its height: the segment is drawn
  in the delay-line style (dotted in the oracle) instead of the lifeline
  style (`MutingLine.java:73-92`; T44: each lifeline in three pieces,
  the middle one 83.774..111.774). An activation bar crossing it is
  split (§8.7, T60). An `activate`/`deactivate` directly after a delay
  is an oracle error (`SequenceDiagram.java:368-369`).
- A **gap** draws nothing.
- **`newpage`** ends a page: the page's body stops `21` below the
  newpage tile's top and the next page starts there
  (`PlayingSpaceWithParticipants.java:96-110`); each page repeats the
  heads (and footboxes). Under 1.2026.8 the first page shows a dashed
  line at the break (T46); 1.2026.3's teoz drew page one with the full
  diagram's height. *2026-10-04:* the parser reads `newpage` (Paul,
  "Read it now"), as a `Newpage` element. *2026-10-05, plan 318 slice 5:*
  the renderer draws the pages, as 1.2026.8 does (ruling I): page i spans
  the body from the previous newpage tile's top to this one's top + 21
  (the whole body for the last), so the tile and its dashed line
  (`stroke-width:0.5`, dashed 2,2, at its top + 10, border to border)
  appear on both pages; heads and footboxes repeat on every page, every
  column on every page; lifelines are clipped 1 past a page's end
  (`PlayingSpaceWithParticipants`, `UClip`), so they reach 1 below that
  page's footbox. A titled `newpage` draws its text as the next page's
  title (C6, T162, T181); one inside a group is refused by name.

### 8.11 Create and destroy

**Create** (`create X` then a message to `X`, or `A -> X **`). `X` has
no head in the head row (`LivingSpace.java:192-196`: the head is skipped
for a created participant) but keeps its column. The creating message's
row is `max(lh + 14, headHeight(X))` tall (§8.3); `X`'s head is drawn at
the row's top, at the arrow's target end -- left edge on the arrow's end
for a left-to-right arrow (`CommunicationTile.java:364-366`), right edge
for right-to-left (`:351-352`); the arrow ends at `B_X` (or `D_X`); `X`'s
lifeline starts at the row's top (`LivingSpace.java:151-176`,
`goCreate(y)` with the tile's top). T48: head at y 83.774 (the row's
top), arrow at 107.48 ending 6 short of `B_X`, lifeline from 83.774, the
row 34.068 tall, the next arrow at 141.548.
A `++` on the creating message (`create C` then `A -> C ++`) opens C's
bar at the creating arrow, centred on C's lifeline, and draws C's head
**centred on the bar's left edge, 5 left of the lifeline**; the arrow
still stops 2 short of the head's left edge, and the footbox stays
centred on the lifeline (T68, measured 2026-10-05; 1.2026.8 the same).
Created from its right (`create C` declared first, then `A -> C ++`), the
head is drawn on the bar's right edge, 5 right of the lifeline, toward
the creator (T118, both versions).
With more than one bar the head goes on moving with the arrow's end,
because 1.2026.8 draws it there. `CommunicationTile.drawU`
(CommunicationTile.java:341-366 at 149874a, read off the jar's line
table) adds `level × 5` to both ends, then calls `drawHead` at the target
end. At depth d > 0, a rightward create's head is `5(d − 2)` right of
its column's place: 5 left at one bar, unmoved at two, 5 right at three,
10 at four. A leftward create's is `5d` right (T157). A bar opened by
`++` on a message sent to the participant before it is created starts at
the creating row, at the head's top, not at its own message (T158).

**Destroy** (`destroy X` after a message involving `X`, or `A -> X !!`).
A cross 18 × 18 (`crossSize = 9`, `ComponentRoseDestroy.java:57, 68-75`)
centred on `X`'s lifeline at the **arrow y** of the message it is
attached to (`LiveBoxes.java:212-234, 390-396`; T49: centre 75.774, the
arrow's y). Under 1.2026.8 `X`'s lifeline stops at the bottom of that
message's tile (`LivingSpace.java:151-165`, `goDestroy(y)`; T49: 83.774); strictly, at the
`destroy` line's own place in the tile stream, which is that bottom unless
another tile comes between (T103: another participant's free destroy row,
18 lower);
**1.2026.3 drew it to the footbox.** Both still draw `X`'s footbox.
1.2026.8 draws the cross only when nothing but notes and other lifeline
commands comes between the message and the `destroy` line
(`LiveBoxes.isNextEventADestroy`, `LiveBoxes.java:212-234`). After a `|||`
gap (T143), a ref, or a `/ note` merged into the note before it (T183), it
draws none; Java holds the merged notes as one `Notes` event, not a `Note`.
If `X` still has a bar open at the `destroy` line, the destroy steps at
its own place, as any event past a gap or a ref does (A10): the innermost
bar ends where the lifeline is cut, and an outer bar runs on to the body's
foot (T199).
`!!` is a destroy attached to its own message: the cross is on that
message's arrow, and the arrow itself is an ordinary one (T49 `e04`:
line end 6 short of the lifeline, columns `lw + 24` apart). A `destroy X` with no message to
attach to is a tile 18 tall with the cross in it
(`LifeEventTile.java:112-138`): under 1.2026.8 the cross is centred on the
lifeline 9 below the tile's top at any depth, the innermost bar closes and
the lifeline stops at that top, and an outer bar runs on (T88-T90);
1.2026.3 draws nothing. burl follows 1.2026.8 (Paul, 2026-10-05). A `destroy` of an active participant
closes its innermost bar at the destroy's message, the cross centred on
that bar: on the lifeline at depth 1 (T69), 5 right of it at depth 2
(T72). An outer bar, and any bar still open, runs to the body's bottom,
past 1.2026.8's cut (T72, T73). Two destroys of one participant
on one message draw one cross (T75); on two messages, 1.2026.8 draws a
cross at each and cuts the lifeline at the first (T77). A bar T50 drops with its cross still
counts toward §8.2's maxDepth (T78). The count is never clamped: a `deactivate` with
nothing active takes it below 0, so a bar a later `++` opens is drawn but
adds nothing to the reach (both versions; burl-ff's fuzz m5: Ffff stays 50
right of Ab). After such a `deactivate` that stands alone (attached to no
message), a standalone `activate`'s bar starts at the next message involving
the participant, and there is none if none comes first (1.2026.8; Paul,
2026-10-05; T76, T105, T106); a self-message of the participant is not that
message (T117). An `activate` before any message after a `deactivate` before
any message starts the same way, in both versions (T116), and an `activate`
and `deactivate` before any message draw a 10 by 5 bar (T115); after one attached to a message both versions
open it at the `activate` line (T107). What lies between the loose
`deactivate` and the `activate` decides: only life-event lines, and the
loose start holds (T133); a message, return, note, divider or gap, and the
`activate` is an ordinary one, opening at its own line (T131); a group edge
is refused by name. When the start message, or a self-message of the
participant before it, opens a bar of its own, only that bar is drawn
(T132); a second `activate` line before the start is refused by name
(burl-ff's R1 review, 2026-10-05; measured 2026-10-11). Two or more
activations of one participant on one message nest, and the canvas reaches
the outer bar (T129); with a note before the later `activate` line, refused
by name. An activation attached to the later message of an `&` pair counts
at the earlier one too, whose arrow ends on the bar it opens (T130).
A bar opened on a message inside a group
widens the frame to that bar's right edge (burl-ff's D3, G1). Inside a group,
a lifeline command makes its participant one of the group's, framed to the
bars the group opens on it (T125); a self-message at a bar is framed where
its loop is drawn, 5 d further out (T126), from the bar a self `++` in the
group opens (T127), and, leftward, to its bar's right edge (T128). A bar opened
after a destroy is drawn, and every destroy counts the reach down whether or
not a bar was open (T74: reach 0; T108: reach 5; `LiveBoxes.getMaxValue`).
A `deactivate` and a `destroy` on one message are drawn as 1.2026.8 draws
them (ruling I; 1.2026.3 draws no cross): no cross when the message also
opens a bar for the participant (T110, as T50); otherwise, with k = d - c
bars left open (d the depth at the message, c its deactivates and
destroys), one cross on the lifeline when k = 0 (T111) and one on each
level closed, at C + 5 (L - 1) for L from k + 1 to d, when k > 0 (T112,
and T72 with one destroy). A self-message steps its bars and cross at the
return leg when it activates, else the first leg when it deactivates,
else the return leg (T109, T113). A `destroy` before any message closing a
bar an `activate` before any message opened draws its free-destroy row and
no bar (T114).
Refused by name, because the oracles draw what no rule here explains: a
`deactivate` and a `destroy` on a message that also opens a bar for the
participant while another of its bars is open (1.2026.8 ends the open bar
13 below the arrow, with the one the message opened and closed; one probe),
and a create in a diagram with `newpage` (1.2026.8 clips the created head
to each page, T124). Across pages, bars are clipped to each page (T123)
and a cross is drawn on the page it falls on (T124). **`A -> B ++` followed directly by
`destroy B` draws neither the bar nor the cross**, in both versions
(T50), and the shard matches it: Paul, 2026-10-04, "Match PlantUML, as
a rule". Under 1.2026.8 B's lifeline is still cut at the tile bottom
(T50's diff: 83.774).

### 8.12 Boxes

`box "title" ... end box` encloses a run of adjacent columns
(`Doll`): a frame from `B_first - 4` to `D_last + 4` horizontally
(`Doll.java:204-208`, on `posA`/`posE`, which include the margins of
§8.8 here because the box reads them live), and from the top of the
canvas to below the footboxes vertically; a title strip on top that
moves the head row down by its height (T56: heads at y 32.706 instead of
10). If the title is wider than the box, the first and last columns get
equal margins so that the box is `title + 10` wide (`Doll.java:227-234`).
A box's first column starts at least `10 + BoxPadding` after the
previous column's head (`Doll.java:252-253`), and consecutive boxes are
`20 + 2 × BoxPadding` apart (`Doll.java:267-269`); T56: `BoxPadding 30`
moves the second box's lifeline by 90. A message crossing a box boundary
is laid out exactly as any other (T56 `u03`). 1.2026.8 makes the canvas
9 wider than 1.2026.3 for two boxes (T56): its `Doll.getMaxX` reaches
`posE + 10` past a box's last column, which widens the canvas when that
box is last (`box "two"` around the last column: 141 against 132; a box
followed by a plain column: equal). The renderer follows 1.2026.8 here
(ruling I; plan 318 slice 5, 2026-10-05). Measured the same day, a
title wider than its columns grows their margins by half of
`title + 6 + 10` less the columns' head widths summed with no gaps
(1.2026.8 reads them before solving), the title is bold 13 pt, and a
nested box's frame starts below its ancestors' titles. 1.2026.8 also
keeps a box clear of a self-loop or a left note on its first column
(its issue #2791), which 1.2026.3 does not; the renderer draws
1.2026.3's picture there (Paul, 2026-10-05, through a question prompt:
box clearance follows 1.2026.3; recorded on plan 318). That picture
includes its canvas: where 1.2026.8 would grow a box's first or last
margin for a note or a self-loop (by more than its title already
does; `ensureMarginBefore`/`After` keep the larger), the box's reach
is 1.2026.3's, the larger of 10 past its last head and the frame's
own right edge with no canvas margin past it. Measured 2026-10-05:
`note left of B : a long note` on a last `box "b"` is 142 wide in
1.2026.3 and 176 in 1.2026.8; on `box "a medium title here"`, 190
against 235. A note or a loop inside the title's margin grows nothing,
and the T56 reach stands (206, where 1.2026.3 draws 190).

**Superseded 2026-10-11** (Paul, relayed by the coordinator: pictures
follow 1.2026.8 only, text art 1.2026.3). The paragraph above records
what the renderer drew under the 2026-10-05 ruling, and is kept as the
record. The renderer now draws 1.2026.8's clearance (issue #2791), on
both sides of every box, as follows (v1.2026.8 / `149874a`):

- **What grows.** A self-loop grows its column's `marginAfter` by how
  far the loop reaches right of `posD`, or for a reverse loop
  (`A <- A`) its `marginBefore` by how far it reaches left of `posB`
  (`CommunicationTileSelf.java:209-222`). A standalone note grows
  `livingSpace1`'s `marginBefore` by how far `getMinX` is left of its
  `posB`, and the right anchor's `marginAfter` by how far `getMaxX` is
  right of its `posD` (`NoteTile.java:204-218`). The right anchor is
  `livingSpace2` for a note over two columns, else `livingSpace1`. Each
  takes the larger of that and the margin already there
  (`LivingSpace.java:281-291`), so a title's margin can absorb it. A
  note written against a message clears nothing
  (`CommunicationTileNoteLeft` has no such call), and nor does a note
  merged into a `/` row (`NotesTile.addConstraints` registers none).
- **Who reads it.** Every column grows, in a box or not. Only a box
  reads the result, and live (`Doll.getPosALive`/`getPosELive`): the
  frame widens, and so do the box's constraints against its
  neighbours. The column gap (`LivingSpaces.java:65-67`) and the box's
  canvas reach (`Dolls.getMinX`/`getMaxX`) are captured before any
  tile registers (`SequenceDiagramFileMakerTeoz.java:112-115`), so they
  see the title margins only. The canvas then reaches past a cleared
  frame only as far as the loop or the note itself does.
- **When it is read.** At constraint registration, before the solve,
  when every column sits packed against the previous one's `posD`
  (`addAtLeast(0)`, `SequenceDiagramFileMakerTeoz.java:90-96`, which
  seeds the new `Real` at the old one's current value,
  `RealImpl.java:56-60`). On one column the overflow is a fixed
  offset, so packing does not matter. Over two it does:
  `getUsedWidth` (`NoteTile.java:140`) and the middle of the two
  `posC`s are read at the packed positions, and `livingSpace1` is the
  first column *written*. So `note over B, A` grows B's `marginBefore`
  and A's `marginAfter`.

Measured 2026-10-11, the shard against the 1.2026.8 jar:
- `box` / `C` / `end box` / `C -> C : s`: frame 69.424 wide, canvas 92
  (1.2026.3: 30.848, 92).
- With `participant D` after the box: canvas 136 (1.2026.3: 104). This
  is T150.
- `box` over A and B: frame 151.048 with `B -> B : self loop label`,
  186.365 with `note right of B : a right note here`, and 176.848 from
  x 16 with `note left of A : a left note here`.
- Paul's #2791 example (`box "s"` / A / `end box` / B /
  `A -> A : self loop label`): canvas 184 (1.2026.3: 152).

**A group frame before a box column** (added 2026-10-15, plan 318,
lane-puml-boxclear; burl-3a's source). A group pushes the column after
its rightmost touched one on that column's `posA`, which is the head's
left less the column's `marginBefore`, baked in when the constraint is
made (`GroupTile#margin_before`). A box title wider than its heads has
already grown that margin (by half of `title + 6 + 10` less the heads,
above) before any tile registers, so the push always carries it. The
head lands that margin further right than it would with no box, and the
box's left edge (`posA - 4`) clears the frame by 5. 1.2026.3 does not
clear at all. Read at v1.2026.8 / `149874a` (2026-10-15):
`GroupingTile.ensureFollowingParticipantClearsFrame`
(`GroupingTile.java:413-446`) pushes `next.getPosA()` past the
rightmost touched lifeline plus `MARGINX + EXTERNAL_MARGINX2`, and past
the frame's own extent (`ensureClearsFrameOf`). `LivingSpace.getPosA`
is `getPosB().addFixed(-marginBefore)` (`LivingSpace.java:293-294`),
which takes the margin's value at that moment as a constant.
`Doll.addInternalConstraints` (`Doll.java:225-235`) grows a box's first
column by `ensureMarginBefore((title + 10 - (posD - posB)) / 2)`, with
`title` the title's preferred width, its text + 6.
`Dolls.addConstraints` runs it for every box (`Dolls.java:102-111`)
before any tile registers (`SequenceDiagramFileMakerTeoz.java:112-115`),
so every group push carries it. Measured on the 1.2026.8 jar (the
frame's right edge is 82.401 throughout):
- `group g` / `A -> B : m` / `end` / `box X` / `participant C` /
  `end box` / `C -> A : c`: C's posA 91.401 (the frame + 9), its head
  91.989 (X's margin, 0.588 = (8.024 + 16 - 22.848) / 2), the box at
  87.401, C's lifeline 103.413, canvas 136. 1.2026.3: box 82.705, head
  87.293, canvas 131. Until 2026-10-15 the shard drew the head at the
  frame + 9 (box 86.813, canvas 135).
- The same under `box "a long box title text"` (title 124.725): head
  150.34, posA + 58.939, the box still at 87.401, canvas 253. The shard
  drew no clearance at all (box 82.705, canvas 248).
- The controls: two participants in the box, or one named `LongerName`,
  outweigh `X`, so the margin is 0 and the box is at 87.401 either way;
  the box before the group (box at 16, canvas 148); no box (canvas 125).
  The fixtures are `spec/fixtures/render/oracle/group-*.svg`, the picture oracle's own
  SVG.

The same push bakes a reverse self-message's margin. For every
self-message, box or not, `CommunicationTileSelf.addConstraints` calls
`ensureOwnBoxClearsLoop` (`CommunicationTileSelf.java:176, 182`). For a
reverse one (`C <- C`), that grows its column's `marginBefore` by how
far the loop reaches left of `posB` (`:209-222`). A loop registered
before the group's push is in the margin the push bakes in; one after is
not. Measured on the 1.2026.8 jar (2026-10-15), with `participant A` /
`participant B` / `participant C` and the group `group g` /
`A -> B : m` / `end`:
- `C <- C : a reverse loop label` before the group: C's lifeline at
  224.806, canvas 247 (boxed: 224.806, canvas 257). Until 2026-10-15 the
  shard drew 198.56 and 220.11 (canvas 220 and 253).
- The same loop after the group: 198.56, and 220.11 boxed; it moves
  nothing.
- A `note left of C` before the group: 246.304, already drawn alike.
- The loop with no group: 187.901, and 209.451 boxed. Nothing reads the
  margin, and the shard drew it alike before.

**1.2026.10 pushes the lifeline, not `posA`** (added 2026-11-17, plan
1354 slice M2). The two paragraphs above record 1.2026.8. Upstream
be731fa9 (#2788), in 1.2026.9 and 1.2026.10, has
`ensureFollowingParticipantClearsFrame` push `next.getPosC()`, the next
column's lifeline, by the same amounts, through `ensureClearsFrameOf`
and `ensureClearsTitleOf` (`GroupingTile.java` @ a00eddaf). The left
side already measured to a lifeline. So no `marginBefore` enters the
push: a reverse self-message before the group no longer moves the
column after it. Measured on the 1.2026.10 jar, the same sources as
above:
- No box: C's lifeline 98.129, canvas 120 (1.2026.8: 102.825, 125).
- `box X`: 98.717, canvas 131 (103.413, 136).
- `box "a long box title text"`: 157.068, canvas 248 (161.764, 253).
- `C <- C : a reverse loop label` before the group: 198.56, canvas 220,
  the same as with the loop after the group (1.2026.8: 224.806, 247).
  Boxed: 220.11, canvas 253 (224.806, 257).

Re-recorded from 1.2026.10 for the same change, each re-run on the
1.2026.10 jar and pasted from that run (git holds the 1.2026.8 text):
- Transcripts in this file: T196 x1, y1 and y7; T188 t188j and t188k;
  T184 m16. Each one's 1.2026.8 run was first reproduced byte for byte,
  through the Reducer plus T151's fields, and only numbers change.
- Scenarios in `features/08-layout.feature`: *The column after a group
  is pushed clear of the frame* (C's lifeline is 9 right of the frame,
  and its head now starts inside it), *The oracle clears a box column
  after a group by its title's margin*, *The oracle clears a box column
  after a group under a long box title*, *A bar opened in a group
  pushes the next column by its depth* (now two stacked bars, since one
  no longer binds), and *A bar on a message's left end in nested groups
  does not push the next column*.
- The column geometry in `spec/render_groups_spec.cr`.

**A box's stereotype and its inline colour** (RND-3a, plan 318 note 549;
T177) move no coordinate. The stereotype is never drawn; with its keys it
colours the frame and the title (07, *A box's stereotype*), and an inline
`#colour` fills the frame over them. An unquoted title takes everything
up to `#` (`CommandBoxStart`'s NAME2): `box Title <<st>>` draws the title
`Title «st»` and applies no stereotype (refused, as the `«»` conversion of
a title's `<<…>>`), and `box Title #lightblue` keeps the blank before `#`
in the title's width.

### 8.13 Footbox and canvas

**Footbox.** Unless `hide footbox`, every column's head is drawn a
second time directly below the body, using the *tail* component (an
actor's name above its glyph) (`PlayingSpaceWithParticipants.java:83-84,
223-225`, `LivingSpaces.java:135-141`). `hide footbox` removes them and
their height (T47: 104 instead of 138 = 34.068 less). A created
participant has a footbox; a destroyed one keeps its footbox (T48, T49).

**A17 (canvas).** With body x solved and `minX = min(0, every tile's
left extent)`, `maxX = max(every D_i, every C2_i, every tile's right
extent)` (`PlayingSpace.java:78-107`), and the body height `H` of A2:

- canvas width `= (maxX - minX) + 10 + 10`, canvas height `= 10 + headH +
  H + (headH unless hide footbox) + 10`
  (`SequenceDiagramFileMakerTeoz.java:156-164`: `+ 10`; plus the 5-pixel
  margin each side from `SequenceDiagram.java:628-632`);
- a body point `(x, y)` is drawn at `(x - minX + 10, y + headH + 10)`
  (translate 5 plus margin 5, `SequenceDiagramFileMakerTeoz.java:138-142`);
  heads at canvas y 10, footboxes at `10 + headH + H`, and every
  lifeline from `10 + headH` to `10 + headH + H` (T2: 44.068 to 76.068
  for `H = 32`).

Checked on `p02` (T1): `minX = 0`, `maxX = D_B = 96.422`, width 96.422
+ 20 = 116.422, drawn 117; `H` = 8 + 31.706 + 10 = 49.706, height 10 +
34.068 + 49.706 + 34.068 + 10 = 137.842, drawn 138.

### 8.14 Parallel messages (`&`)

A message written `& A -> C : y` directly after another is laid out in
the same row: both arrows on one contact line, the row as tall as the
taller member above and below that line (`YGauge.java:147-174`,
`CommunicationTile.java:113-116`; T58: both arrows at 75.774). Two
parallel tiles that do not share a participant are pushed apart in x
(`PlayingSpace.java:173-270`). This is area 03/05's grammar; the parser
does not read `&` today, so this is recorded for the renderer's later
use.

A note written `& note ...` joins the same row, its contact half its
height, and is never pushed in x (T79). `/ note ...` is not `&`: it
merges with the note just before it, from one top, the two pushed clear
of each other, and after anything else is an ordinary note (T81;
*2026-10-05:* this line said `/` joined the row as `&` does, which T81
found wrong). A member over two columns that is pushed moves both of
its columns by the same amount (T193). A `&` member after a `/` row
lines up on half the row's height, as after one note (T195).

*1.2026.10* (measured 2026-11-17 on `a00eddaf`, plan 1354 M4,
burl-pumlm4; upstream 2c679666, read at `a00eddaf`). The paragraph above
holds for 1.2026.8; 1.2026.10 differs in three ways.

- A `&` note whose participant and position (`over` one, `over`
  several, `left of`, `right of`) an earlier note in the same run already
  took is stacked below everything before it in the run, and the next
  `&` member still lines up on the run's contact line. Only a note
  passes the run's footprints on, so a message between two such notes
  forgets them, and the second note overlaps the first as before. A
  `note across` opening a run counts as `over` several from the first
  column, so `note across` / `& note over A, C` stacks when A is the
  first column (`TileBuilder` gives it the first living space).
- In a top-level run, a note is pushed like a message
  (`PlayingSpace.ensureDisjoint`). Each member is anchored at one
  participant: a message at its sender, a note at its first participant,
  a `/` row at its first note's. The member anchored further left stays,
  and the other's left edge is pushed to its right edge. That right edge
  is read live for a note on one participant. For a message, a note over
  several or a `/` row it is a `RealMax`, read once, where the push
  falls in the solver's first pass, and kept even when a later push
  moves the column it was read from. A message's left end is fixed by
  column order. A pushed note over several moves both its columns by half
  (`RealMiddle2`) and also pushes its first participant's head. A
  pushed `/` row pushes each of its notes. A run inside a group is not
  pushed. Where the push moves the note's own column the jar loops, and
  the shard refuses it (M9).
- A `/` note over, left of or right of one participant adds the warning
  "The leading '/' note-merge syntax is deprecated; use '&' to place
  notes on the same row instead.", merged or not, once however many there
  are, in source order among the other command warnings. A `/` note over
  several participants is read by another command and does not warn.

Of R1's 294 pop25013 sources with a `&` or `/` note that moved, 260 are
EQ against 1.2026.10 and 34 (38 pages) are refused by M9, where the jar
loops; no other pop25013 or desc-regression verdict moved.
The fixtures are `spec/fixtures/render/oracle/amp-*`. Transcripts
re-recorded from 1.2026.10, plan 1354 M4, rewritten in place: T183's m1,
T186's s3, s3r, h02 and h09, and T195's a01, a05, a04, a06 and a11, each
for the `/` warning's banner. T193's five were re-run and are unchanged.
`render_spec.cr`'s T199 row for a merged note was re-run. No feature
scenario changed.

A group written `& alt ...` joins it too, at the top of the member
before it, and of two members the one further right is pushed clear of
the other (1.2026.8 only, T80).

### 8.15 The constants

Pixel values are the oracle's (1.2026.3 teoz and 1.2026.8 agree unless
the row says otherwise). "burl parameter" is the name the renderer
should expose; *measure* means the value comes from burl's text
measure, not from a constant.

| constant | value in the oracle | where in the Java | what burl should parameterise it by |
|---|---|---|---|
| canvas margin, each side | 10 (5 margin + 5 translate) | `SequenceDiagram.java:628-632`, `SequenceDiagramFileMakerTeoz.java:138, 163` | `canvas_margin` |
| body top margin (first tile top) | 8 | `PlayingSpace.java:58` | `body_top` |
| body bottom margin | 10 | `PlayingSpace.java:161` | `body_bottom` |
| column gap | 10 | `LivingSpaces.java:67` | `column_gap` |
| head padding (participant, collections) | 7 each side | `plantuml.skin:200` | `head_padding` |
| head extra height | 1 | `ComponentRoseParticipant.java:130` | none (0 is fine) |
| collections stack offset | 4 | `ComponentRoseParticipant.java:121-126` | `collections_offset` |
| glyph-kind name padding | 3 each side | `ComponentRoseActor.java:60` (and siblings) | `glyph_name_padding` |
| glyph sizes (actor, boundary, control, entity, database) | 27×60, 49×32, 32×32, 32×32, 36×46 | measured, T14 | burl's own glyph sizes |
| queue extra width / height | 20 / 10 | measured, T14 | burl's queue glyph |
| participant name font | 14 pt; line height 19.068 | `plantuml.skin:10`; measured | *measure* |
| message label font | 13 pt; line height 17.706 | `plantuml.skin:316-320`; measured T4 | *measure* |
| message label padding | 7 left/right, 1 top/bottom | `AbstractComponentRoseArrow.java:62` | `label_padding_x`, `label_padding_y` |
| arrow head length (`arrowDeltaX`) | 10 | `AbstractComponentRoseArrow.java:54` | `arrow_head_length` |
| arrow head half-height (`arrowDeltaY`) | 4 | `AbstractComponentRoseArrow.java:55` | `arrow_head_half` |
| message vertical padding | 4 above, 4 below | `AbstractComponentRoseArrow.java:97-99` | `message_padding_y` |
| unlabeled message row | 14 | derived, `ComponentRoseArrow.java:342-344`; T6 | derived |
| arrow tip / line inset at the target | 2 / 6 | `ComponentRoseArrow.java:96-133`; T3 | `arrow_inset` |
| `x` end allowance | 12 | `ComponentRoseArrow.java:79, 134-140` | `cross_end_allowance` |
| `o` end circle | 8 | `ComponentRoseArrow.java:80` | `circle_end_diameter` |
| self-loop reach / height / min width | 42 / 13 / 50 | `ComponentRoseSelfArrow.java:59-60, 321-327` | `self_loop_width`, `self_loop_height`, `self_min_width` |
| activation bar width | 10 | `ComponentRoseActiveLine.java:113-116` | `bar_width` |
| nesting offset per level | 5 | `CommunicationTile.java:183` (`LIVE_DELTA_SIZE`) | `bar_nesting` (= `bar_width / 2` in the oracle) |
| same-y deactivate bump | 5 | `LiveBoxes.java:81-82` | `bar_min_length` |
| destroy cross | 18 × 18 | `ComponentRoseDestroy.java:57` | `destroy_size` |
| note font | 13 pt | `plantuml.skin:322-326` | *measure* |
| note text padding (left-aligned) | 6 left, 15 right, 5 top, 5 bottom | `ComponentRoseNote.java:67-70` | `note_padding` |
| note outer padding | 5 each side | `Rose.java:65-66` | `note_margin` |
| hexagon / rectangle note padding | 12 / 4 left-right, 4 top-bottom | `ComponentRoseNoteHexagonal.java:58`, `ComponentRoseNoteBox.java:58` | `hnote_padding`, `rnote_padding` |
| note corner fold | 10 | measured, T26 (`path` 34..44) | `note_fold` |
| group frame padding around children | 16 | `GroupingTile.java:90` (`MARGINX`) | `frame_padding_x` |
| group outer margin left / right / vertical | 3 / 9 / 4 | `GroupingTile.java:83-89` | `frame_margin_left`, `frame_margin_right`, `frame_margin_y` |
| group header-to-body and body-to-bottom | 10 + 10 | `GroupingTile.java:92, 157, 351` (`MARGINY_MAGIC = 20`) | `frame_padding_y` |
| group tab padding | 15 left, 30 right, 1 top/bottom | `ComponentRoseGroupingHeader.java:76` | `tab_padding` |
| group header width beyond the tab | +16 | `GroupingTile.java:224` | `frame_title_margin` |
| group label fonts | 13 pt bold tab, 11 pt bold second label | `plantuml.skin:116-129` | *measure* |
| else label padding / extra height | 5 left-right, 1 top-bottom / +4 | `ComponentRoseGroupingElse.java:65, 116-121` | `else_padding` |
| divider padding / extra height / extra width | 4 / +20 / +30 | `ComponentRoseDivider.java:67, 129-136` | `divider_*` |
| delay padding / extra height | 4 top-bottom / +20 | `ComponentRoseDelayText.java:54, 73-75` | `delay_height` |
| default gap | 25 | `SequenceDiagram.java:278-279` | `gap_default` |
| newpage height | 1 + 2 × 10 | `NewpageTile.java:52, 103-105` | needed since 2026-10-04: burl reads `newpage` (slice 5) |
| box frame overhang | 4 | `Doll.java:206-207` | `box_overhang` |
| box separation | 10 + pad before, 20 + 2 pad between | `Doll.java:253, 269` | `box_gap`, `box_padding` |
| group clearance for the next column (1.2026.8) | 16 + 9 | `GroupingTile.java:425, 433` | `frame_padding_x + frame_margin_right` |

Recovered: **44 constants**. Seven are measured only (glyph sizes, queue
extras, line heights, the note fold); the rest are read off the Java and
confirmed by a transcript.

### 8.16 The chrome: title, caption, header, footer

Measured on the 1.2026.8 jar (`149874a`) on 2026-10-16: burl-44's 27
probes (plan 318 note 533, kept on plantuml.burl note 37,
`chrome-title-2026-10-16.tar.gz`), and lane-puml-chrome's 30 more (T159
to T165). The Java was read at `149874a`: `core/DiagramChromeFactory.java`,
`svek/DecorateEntityImage.java`, `skin/plantuml.skin`.

**C1. The layers, inside out** (`DiagramChromeFactory.create`,
`:123-136`): the warnings banner, the mainframe, the legend, then the
**title** above, the **caption** below, and the **header** on top and
the **footer** at the very bottom. So a title sits above a banner and a
legend on top (T163, T159), and a caption sits between the diagram (or
a legend below it) and the footer.

**C2. The block the chrome wraps.** Take the canvas A17 gives, with the
banner and the legend around it, `W` by `H`. The chrome wraps the
inner block `R = (W - 10) × (H - 10)`: the image margin, 5 on every side
(`SequenceDiagram.getDefaultMargins`, `:629-633`, under teoz), is
outside every layer. Each layer is as wide as the wider of the block it
wraps and its own text block, and as tall as the two together
(`DecorateEntityImage` `addTop`, `addBottom`, `addTopAndBottom`,
`:41-92`). The wrapped block is centred across it, at
`(width - inner) / 2`. The text block is placed at 0, at `(width - b) / 2`
or at `width - b`, by its alignment (C4). The canvas is the outermost
layer plus 10, drawn by A17's pixels rule (`floor + 1`), and every layer
is drawn 5 in from the top left.

**C3. Each block** (`plantuml.skin`, `document`; n lines, `t` the widest
line's width, line heights as everywhere else at that size):

| element | font | colour | block width | block height | first baseline below the block's top | a line's x in the block |
|---|---|---|---|---|---|---|
| title | 14, bold | `#000` | `t + 21` | `19.068 n + 21` | 10 + ascent | `10 + (t - w) / 2` |
| caption | 14 | `#000` | `t + 3` | `19.068 n + 3` | 1 + ascent | `1 + (t - w) / 2` |
| header | 10 | `#888` | `t + 1` | `13.62 n + 1` | ascent | `t - w` |
| footer | 10 | `#888` | `t + 1` | `13.62 n + 1` | ascent | `(t - w) / 2` |

The title's 10 and 21 are its style's Margin 5 and Padding 5 a side,
plus `TextBlockBordered`'s 1 (`klimt/shape/TextBlockBordered.java:95-98`);
the caption's are Margin 1 and Padding 0, plus the 1. The header and
footer are ribbons with neither (`Display.createRibbon`), plus the 1.
Each later line is one line height lower. Checked on all four together
(T159, `a1`): 137.842 + 14.62 + 40.068 + 22.068 + 14.62 = 229.218,
canvas 230.

The colour column is the default. `defaultFontColor` and each element's
own `<element>FontColor` (`titleFontColor`, `captionFontColor`,
`headerFontColor`, `footerFontColor`) colour it wherever they are
written, the last of the two written winning, and `monochrome` greys the
result. A colour that reads as no paint (`transparent`, `none`,
`background`) writes nothing and keeps the block's room (07 T141).

Under `skinparam padding N` (07 T139), every block is 2N wider and taller
and its text N further in, as the legend's is (T163: the title's
baseline 34.966 at N = 5, the header's 20.69).

**C4. Alignment.** The title and the caption are centred. The header's
block is right-aligned and the footer's centred, unless the line says
`left`, `center` or `right header` / `footer` (01 G21, G22, S24), which moves the
block. **The lines inside a block keep the element's own alignment**,
whatever the word: a `left header` block's lines are right-aligned
inside it, and a `left footer` block's centred (T160: `H1` at 38.33,
`H2 longer` at 5, so the narrower line is flush right).

**C5. Text.** A one-line form's `\n` splits it into lines, in all four
(T161), and a block's lines are its own. 01's reading applies
first: quotes dropped and the ends trimmed (`title "Quoted title"`,
`title    Spaced title   `). The text is escaped as any SVG text
(`a &amp; b &lt; c`). Creole in any of the four is refused by name
until formal-spec 11's runs are drawn (CR-1+2): 1.2026.8 reads it,
`title **Bold** and //italic//` drawing bold and bold-italic runs (T165).
An empty line inside a block is refused by name: 1.2026.8 draws it as a
text of one no-break space, U+00A0, a line tall (T165).

**C6. Pages.** On a diagram with `newpage`, every page draws the header,
the footer and the caption. The first page draws the title. A page after
a `newpage` with text draws that text as its title, in the title's
style; a page after a bare `newpage` draws no title (T162). Each page's
chrome wraps that page's own canvas, so a page title wider than the
diagram widens only its page. The text is the one the parser reads (G16), quotes
kept, and is refused by name for creole or an empty line, as a title is
(C5). That refusal is the whole diagram's, from page 1, in pipe and file
mode alike, as a title's is: no page before the title's is drawn. Pipe
mode prints page 1 alone (T181). The shard draws a newpage's
title as 1.2026.8 does (Paul, 2026-10-16, REVIEW 706: *"Lift it: draw a
newpage's title as 1.2026.8 does"*), which lifts Q59's refusal.

**C7. What does not reach the chrome**, each measured against the same
probe without it (T164): `defaultFontSize` (the header stays 10 and the
title 14), `defaultTextAlignment` (the title and caption stay centred),
`hide footbox` (the caption and footer follow the diagram's bottom, as
always), and `skinparam backgroundColor`. Also `RoundCorner` (the chrome
has no border) and `participantFontColor` (07 T141).

**C8. Refused by name, and why.**
- **A mainframe**, with or without chrome: the shard draws none
  (1.2026.8 puts the title outside it, 40.068 above).
- **The chrome's own font skinparams but the colours** (`titleFontSize`,
  `titleFontStyle`, `titleFontName`, `captionFontSize`,
  `headerFontSize`, `footerFontSize` and their kin), as unknown
  skinparams. Each needs its own rule: `titleFontStyle italic`
  *replaces* the title's bold (note 533, `s3`). The four
  `<element>FontColor` keys are drawn (C3).
- **Creole and empty lines** (C5).
- **Text art** still refuses all four: its oracle is 1.2026.3's classic
  engine (`Txt::Classic`).

**C9. The SVG.** Each layer is one group, `<g class="title">` (and
`caption`, `header`, `footer`), carrying the line it was written on as
`data-source-line`, counted from 0. The header and the title are written
before the diagram, and the caption and the footer after it (and after a
legend below it).

## Oracle transcripts

Every transcript: the source, run with `PLANTUML=<the 1.2026.3 path in
the task> plantuml/oracle.sh svg < file.puml`, exit 0 unless stated,
then the reduced geometry; then the same source run under the 1.2026.8
jar and compared as a sorted set of primitives with `len` dropped
(1.2026.8 omits `textLength` on participant names and draws a group's
background as a second `rect`, neither of which is geometry). Participant
name texts (`fs=14`) and the 33.068-tall head and footbox rectangles are
left out except where the transcript is about heads (`names`). Probe
files live in the session scratchpad under `oracle/08/`, named as in
each block.

### T1. Engine selection: no pragma, `!pragma teoz true`, `!pragma teoz false`

```
$ oracle.sh svg < p01.puml   # 1.2026.3, exit 0
@startuml
Alice -> Bob : hello
@enduml
--- geometry
SVG 112 x 130
line 27,39.068 -> 27,90.774 dashed
line 81.242,39.068 -> 81.242,90.774 dashed
rect x=5 y=5 w=44.786 h=33.068
text x=12 y=26.966 len=30.786 fs=14 "Alice"
rect x=5 y=89.774 w=44.786 h=33.068
text x=12 y=111.74 len=30.786 fs=14 "Alice"
rect x=61.242 y=5 w=40.18 h=33.068
text x=68.242 y=26.966 len=26.18 fs=14 "Bob"
rect x=61.242 y=89.774 w=40.18 h=33.068
text x=68.242 y=111.74 len=26.18 fs=14 "Bob"
polygon 69.332,68.774,79.332,72.774,69.332,76.774,73.332,72.774
line 27.393,72.774 -> 75.332,72.774
text x=34.393 y=66.965 len=29.939 fs=13 "hello"
```

```
$ oracle.sh svg < p02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
Alice -> Bob : hello
@enduml
--- geometry
SVG 117 x 138
line 32.393,44.068 -> 32.393,93.774 dashed
line 86.332,44.068 -> 86.332,93.774 dashed
rect x=10 y=10 w=44.786 h=33.068
text x=17 y=31.966 len=30.786 fs=14 "Alice"
rect x=66.242 y=10 w=40.18 h=33.068
text x=73.242 y=31.966 len=26.18 fs=14 "Bob"
rect x=10 y=93.774 w=44.786 h=33.068
text x=17 y=115.74 len=30.786 fs=14 "Alice"
rect x=66.242 y=93.774 w=40.18 h=33.068
text x=73.242 y=115.74 len=26.18 fs=14 "Bob"
polygon 74.332,71.774,84.332,75.774,74.332,79.774,78.332,75.774
line 32.393,75.774 -> 80.332,75.774
text x=39.393 y=69.965 len=29.939 fs=13 "hello"
```

```
$ oracle.sh svg < p03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz false
Alice -> Bob : hello
@enduml
--- geometry
SVG 112 x 130
line 27,39.068 -> 27,90.774 dashed
line 81.242,39.068 -> 81.242,90.774 dashed
rect x=5 y=5 w=44.786 h=33.068
text x=12 y=26.966 len=30.786 fs=14 "Alice"
rect x=5 y=89.774 w=44.786 h=33.068
text x=12 y=111.74 len=30.786 fs=14 "Alice"
rect x=61.242 y=5 w=40.18 h=33.068
text x=68.242 y=26.966 len=26.18 fs=14 "Bob"
rect x=61.242 y=89.774 w=40.18 h=33.068
text x=68.242 y=111.74 len=26.18 fs=14 "Bob"
polygon 69.332,68.774,79.332,72.774,69.332,76.774,73.332,72.774
line 27.393,72.774 -> 75.332,72.774
text x=34.393 y=66.965 len=29.939 fs=13 "hello"
```

Under 1.2026.8, `p01.puml` -- no pragma -- gives exactly the sorted geometry of `p02` above (1.2026.3 with `teoz true`); under 1.2026.3, `p03` (`teoz false`) gives exactly `p01`'s. So 1.2026.3 defaults to classic and 1.2026.8 to teoz.

### T2. An unlabeled message row

```
$ oracle.sh svg < m00.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B
@enduml
--- geometry
SVG 77 x 121
line 21.473,44.068 -> 21.473,76.068 dashed
line 54.496,44.068 -> 54.496,76.068 dashed
polygon 42.496,54.068,52.496,58.068,42.496,62.068,46.496,58.068
line 21.473,58.068 -> 48.496,58.068
--- 1.2026.8: same geometry
```

### T3. A one-line label

```
$ oracle.sh svg < m01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
@enduml
--- geometry
SVG 77 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 54.496,44.068 -> 54.496,93.774 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T4. Two- and three-line labels: each line adds one line height

```
$ oracle.sh svg < m02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x\ny
@enduml
--- geometry
SVG 77 x 156
line 21.473,44.068 -> 21.473,111.48 dashed
line 54.496,44.068 -> 54.496,111.48 dashed
polygon 42.496,89.48,52.496,93.48,42.496,97.48,46.496,93.48
line 21.473,93.48 -> 48.496,93.48
text x=28.473 y=69.965 len=6.877 fs=13 "x"
text x=28.473 y=87.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < m03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x\ny\nz
@enduml
--- geometry
SVG 77 x 174
line 21.473,44.068 -> 21.473,129.186 dashed
line 54.496,44.068 -> 54.496,129.186 dashed
polygon 42.496,107.186,52.496,111.186,42.496,115.186,46.496,111.186
line 21.473,111.186 -> 48.496,111.186
text x=28.473 y=69.965 len=6.877 fs=13 "x"
text x=28.473 y=87.671 len=6.63 fs=13 "y"
text x=28.473 y=105.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

### T5. Consecutive labelled messages: the row pitch

```
$ oracle.sh svg < m04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
A -> B : x
@enduml
--- geometry
SVG 77 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48
line 21.473,107.48 -> 48.496,107.48
text x=28.473 y=101.671 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < m05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
A -> B : x
A -> B : x
@enduml
--- geometry
SVG 77 x 202
line 21.473,44.068 -> 21.473,157.186 dashed
line 54.496,44.068 -> 54.496,157.186 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48
line 21.473,107.48 -> 48.496,107.48
text x=28.473 y=101.671 len=6.877 fs=13 "x"
polygon 42.496,135.186,52.496,139.186,42.496,143.186,46.496,139.186
line 21.473,139.186 -> 48.496,139.186
text x=28.473 y=133.377 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T6. Consecutive unlabeled messages: the row pitch

```
$ oracle.sh svg < m06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B
A -> B
@enduml
--- geometry
SVG 77 x 135
line 21.473,44.068 -> 21.473,90.068 dashed
line 54.496,44.068 -> 54.496,90.068 dashed
polygon 42.496,54.068,52.496,58.068,42.496,62.068,46.496,58.068
line 21.473,58.068 -> 48.496,58.068
polygon 42.496,68.068,52.496,72.068,42.496,76.068,46.496,72.068
line 21.473,72.068 -> 48.496,72.068
--- 1.2026.8: same geometry
```

### T7. Three declared participants, no messages: the 10-pixel gap

```
$ oracle.sh svg < c01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
@enduml
--- geometry
SVG 109 x 107
line 21.473,44.068 -> 21.473,62.068 dashed
line 54.496,44.068 -> 54.496,62.068 dashed
line 87.47,44.068 -> 87.47,62.068 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=76.046 y=10 w=22.848 h=33.068
text x=83.046 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=62.068 w=22.946 h=33.068
text x=17 y=84.034 len=8.946 fs=14 "A"
rect x=42.946 y=62.068 w=23.1 h=33.068
text x=49.946 y=84.034 len=9.1 fs=14 "B"
rect x=76.046 y=62.068 w=22.848 h=33.068
text x=83.046 y=84.034 len=8.848 fs=14 "C"
--- 1.2026.8: same geometry
```

### T8. A label wider than the gap pushes the target column right

```
$ oracle.sh svg < c02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : a much much longer label here
@enduml
--- geometry
SVG 258 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 235.936,44.068 -> 235.936,93.774 dashed
polygon 223.936,71.774,233.936,75.774,223.936,79.774,227.936,75.774
line 21.473,75.774 -> 229.936,75.774
text x=28.473 y=69.965 len=190.463 fs=13 "a much much longer label here"
--- 1.2026.8: same geometry
```

### T9. A message that skips a column pushes only its own target

```
$ oracle.sh svg < c05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> C : a much much longer label here
@enduml
--- geometry
SVG 258 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 54.496,44.068 -> 54.496,93.774 dashed
line 235.936,44.068 -> 235.936,93.774 dashed
polygon 223.936,71.774,233.936,75.774,223.936,79.774,227.936,75.774
line 21.473,75.774 -> 229.936,75.774
text x=28.473 y=69.965 len=190.463 fs=13 "a much much longer label here"
--- 1.2026.8: same geometry
```

### T10. A right-to-left message: same constraint, label after the arrowhead

```
$ oracle.sh svg < c06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
B -> A : a much much longer label here
@enduml
--- geometry
SVG 258 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 235.936,44.068 -> 235.936,93.774 dashed
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774
line 26.473,75.774 -> 234.936,75.774
text x=38.473 y=69.965 len=190.463 fs=13 "a much much longer label here"
--- 1.2026.8: same geometry
```

### T11. A long display name widens its own column

```
$ oracle.sh svg < c03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant "A very long participant name" as A
participant B
A -> B : x
@enduml
--- geometry
SVG 257 x 138
line 111.843,44.068 -> 111.843,93.774 dashed
line 235.235,44.068 -> 235.235,93.774 dashed
rect x=10 y=10 w=203.685 h=33.068
text x=17 y=31.966 len=189.685 fs=14 "A very long participant name"
rect x=223.685 y=10 w=23.1 h=33.068
text x=230.685 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=93.774 w=203.685 h=33.068
text x=17 y=115.74 len=189.685 fs=14 "A very long participant name"
rect x=223.685 y=93.774 w=23.1 h=33.068
text x=230.685 y=115.74 len=9.1 fs=14 "B"
polygon 223.235,71.774,233.235,75.774,223.235,79.774,227.235,75.774
line 111.843,75.774 -> 229.235,75.774
text x=118.843 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T12. A two-line name: heads are bottom-aligned, the row takes the tallest

```
$ oracle.sh svg < c07.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant "two\nlines" as A
participant B
A -> B : x
@enduml
--- geometry
SVG 98 x 176
line 32.239,63.136 -> 32.239,112.842 dashed
line 76.028,63.136 -> 76.028,112.842 dashed
rect x=10 y=10 w=44.478 h=52.136
text x=19.975 y=31.966 len=24.528 fs=14 "two"
text x=17 y=51.034 len=30.478 fs=14 "lines"
rect x=64.478 y=29.068 w=23.1 h=33.068
text x=71.478 y=51.034 len=9.1 fs=14 "B"
rect x=10 y=112.842 w=44.478 h=52.136
text x=19.975 y=134.808 len=24.528 fs=14 "two"
text x=17 y=153.876 len=30.478 fs=14 "lines"
rect x=64.478 y=112.842 w=23.1 h=33.068
text x=71.478 y=134.808 len=9.1 fs=14 "B"
polygon 64.028,90.842,74.028,94.842,64.028,98.842,68.028,94.842
line 32.239,94.842 -> 70.028,94.842
text x=39.239 y=89.033 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T13. Every kind side by side

```
$ oracle.sh svg < c04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant P
actor Ac
boundary Bo
control Co
entity En
database Da
collections Cl
queue Qu
@enduml
--- geometry
SVG 359 x 197
line 21.235,89.068 -> 21.235,107.068 dashed
line 55.97,89.068 -> 55.97,107.068 dashed
line 103.97,89.068 -> 103.97,107.068 dashed
line 154.47,89.068 -> 154.47,107.068 dashed
line 196.47,89.068 -> 196.47,107.068 dashed
line 240.47,89.068 -> 240.47,107.068 dashed
line 283.7,89.068 -> 283.7,107.068 dashed
line 328.723,89.068 -> 328.723,107.068 dashed
rect x=10 y=55 w=22.47 h=33.068
text x=17 y=76.966 len=8.47 fs=14 "P"
text x=45.137 y=84.966 len=15.666 fs=14 "Ac"
ellipse cx=55.97 cy=18.5 rx=8 ry=8
path M55.97,26.5 L55.97,53.5 M42.97,34.5 L68.97,34.5 M55.97,53.5 L42.97,68.5 M55.97,53.5 L68.97,68.5
text x=92.185 y=84.966 len=17.57 fs=14 "Bo"
path M83.47,42 L83.47,66 M83.47,54 L100.47,54
ellipse cx=112.47 cy=54 rx=12 ry=12
text x=142.811 y=84.966 len=17.318 fs=14 "Co"
ellipse cx=154.47 cy=54 rx=12 ry=12
polygon 150.47,42,156.47,37,154.47,42,156.47,47,150.47,42
text x=185.252 y=84.966 len=16.436 fs=14 "En"
ellipse cx=196.47 cy=54 rx=12 ry=12
line 184.47,68 -> 208.47,68
text x=228.433 y=84.966 len=18.074 fs=14 "Da"
path M222.47,34 C222.47,24 240.47,24 240.47,24 C240.47,24 258.47,24 258.47,34 L258.47,60 C258.47,70 240.47,70 240.47,70 C240.47,70 222.47,70 222.47,60 L222.47,34
path M222.47,34 C222.47,44 240.47,44 240.47,44 C240.47,44 258.47,44 258.47,34
rect x=272.47 y=51 w=26.46 h=33.068
rect x=268.47 y=55 w=26.46 h=33.068
text x=275.47 y=76.966 len=12.46 fs=14 "Cl"
path M313.93,60 L343.516,60 C348.516,60 348.516,74.534 348.516,74.534 C348.516,74.534 348.516,89.068 343.516,89.068 L313.93,89.068 C308.93,89.068 308.93,74.534 308.93,74.534 C308.93,74.534 308.93,60 313.93,60
path M343.516,60 C338.516,60 338.516,74.534 338.516,74.534 C338.516,89.068 343.516,89.068 343.516,89.068
text x=313.93 y=79.966 len=19.586 fs=14 "Qu"
rect x=10 y=107.068 w=22.47 h=33.068
text x=17 y=129.034 len=8.47 fs=14 "P"
text x=45.137 y=182.034 len=15.666 fs=14 "Ac"
ellipse cx=55.97 cy=115.568 rx=8 ry=8
path M55.97,123.568 L55.97,150.568 M42.97,131.568 L68.97,131.568 M55.97,150.568 L42.97,165.568 M55.97,150.568 L68.97,165.568
text x=92.185 y=154.034 len=17.57 fs=14 "Bo"
path M83.47,111.068 L83.47,135.068 M83.47,123.068 L100.47,123.068
ellipse cx=112.47 cy=123.068 rx=12 ry=12
text x=142.811 y=154.034 len=17.318 fs=14 "Co"
ellipse cx=154.47 cy=123.068 rx=12 ry=12
polygon 150.47,111.068,156.47,106.068,154.47,111.068,156.47,116.068,150.47,111.068
text x=185.252 y=154.034 len=16.436 fs=14 "En"
ellipse cx=196.47 cy=123.068 rx=12 ry=12
line 184.47,137.068 -> 208.47,137.068
text x=228.433 y=168.034 len=18.074 fs=14 "Da"
path M222.47,117.068 C222.47,107.068 240.47,107.068 240.47,107.068 C240.47,107.068 258.47,107.068 258.47,117.068 L258.47,143.068 C258.47,153.068 240.47,153.068 240.47,153.068 C240.47,153.068 222.47,153.068 222.47,143.068 L222.47,117.068
path M222.47,117.068 C222.47,127.068 240.47,127.068 240.47,127.068 C240.47,127.068 258.47,127.068 258.47,117.068
rect x=272.47 y=107.068 w=26.46 h=33.068
rect x=268.47 y=111.068 w=26.46 h=33.068
text x=275.47 y=133.034 len=12.46 fs=14 "Cl"
path M313.93,107.068 L343.516,107.068 C348.516,107.068 348.516,121.602 348.516,121.602 C348.516,121.602 348.516,136.136 343.516,136.136 L313.93,136.136 C308.93,136.136 308.93,121.602 308.93,121.602 C308.93,121.602 308.93,107.068 313.93,107.068
path M343.516,107.068 C338.516,107.068 338.516,121.602 338.516,121.602 C338.516,136.136 343.516,136.136 343.516,136.136
text x=313.93 y=127.034 len=19.586 fs=14 "Qu"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< ellipse cx=112.47 cy=123.068 rx=12 ry=12
> ellipse cx=112.47 cy=142.136 rx=12 ry=12
< ellipse cx=154.47 cy=123.068 rx=12 ry=12
> ellipse cx=154.47 cy=142.136 rx=12 ry=12
< ellipse cx=196.47 cy=123.068 rx=12 ry=12
> ellipse cx=196.47 cy=142.136 rx=12 ry=12
< ellipse cx=55.97 cy=115.568 rx=8 ry=8
> ellipse cx=55.97 cy=134.636 rx=8 ry=8
< line 184.47,137.068 -> 208.47,137.068
> line 184.47,156.136 -> 208.47,156.136
< path M222.47,117.068 C222.47,107.068 240.47,107.068 240.47,107.068 C240.47,107.068 258.47,107.068 258.47,117.068 L258.47,143.068 C258.47,153.068 240.47,153.068 240.47,153.068 C240.47,153.068 222.47,153.068 222.47,143.068 L222.47,117.068
< path M222.47,117.068 C222.47,127.068 240.47,127.068 240.47,127.068 C240.47,127.068 258.47,127.068 258.47,117.068
> path M222.47,136.136 C222.47,126.136 240.47,126.136 240.47,126.136 C240.47,126.136 258.47,126.136 258.47,136.136 L258.47,162.136 C258.47,172.136 240.47,172.136 240.47,172.136 C240.47,172.136 222.47,172.136 222.47,162.136 L222.47,136.136
> path M222.47,136.136 C222.47,146.136 240.47,146.136 240.47,146.136 C240.47,146.136 258.47,146.136 258.47,136.136
< path M55.97,123.568 L55.97,150.568 M42.97,131.568 L68.97,131.568 M55.97,150.568 L42.97,165.568 M55.97,150.568 L68.97,165.568
> path M55.97,142.636 L55.97,169.636 M42.97,150.636 L68.97,150.636 M55.97,169.636 L42.97,184.636 M55.97,169.636 L68.97,184.636
```

### T14. Each kind alone, short name and long name

```
$ oracle.sh svg < h_participant_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant X
@enduml
--- geometry
SVG 43 x 107
line 21.102,44.068 -> 21.102,62.068 dashed
text x=17 y=31.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_participant_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant "A long name here" as X
@enduml
--- geometry
SVG 151 x 107
line 75.464,44.068 -> 75.464,62.068 dashed
text x=17 y=31.966 len=116.927 fs=14 "A long name here"
```

```
$ oracle.sh svg < h_actor_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
actor X
@enduml
--- geometry
SVG 48 x 197
line 23.5,89.068 -> 23.5,107.068 dashed
text x=16.398 y=84.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_actor_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
actor "A long name here" as X
@enduml
--- geometry
SVG 143 x 197
line 71.464,89.068 -> 71.464,107.068 dashed
text x=10 y=84.966 len=116.927 fs=14 "A long name here"
```

```
$ oracle.sh svg < h_boundary_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
boundary X
@enduml
--- geometry
SVG 70 x 141
line 34.5,61.068 -> 34.5,79.068 dashed
text x=27.398 y=56.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_boundary_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
boundary "A long name here" as X
@enduml
--- geometry
SVG 143 x 141
line 71.464,61.068 -> 71.464,79.068 dashed
text x=10 y=56.966 len=116.927 fs=14 "A long name here"
```

```
$ oracle.sh svg < h_control_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
control X
@enduml
--- geometry
SVG 53 x 141
line 26,61.068 -> 26,79.068 dashed
text x=18.898 y=56.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_control_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
control "A long name here" as X
@enduml
--- geometry
SVG 143 x 141
line 71.464,61.068 -> 71.464,79.068 dashed
text x=10 y=56.966 len=116.927 fs=14 "A long name here"
```

```
$ oracle.sh svg < h_entity_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
entity X
@enduml
--- geometry
SVG 53 x 141
line 26,61.068 -> 26,79.068 dashed
text x=18.898 y=56.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_entity_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
entity "A long name here" as X
@enduml
--- geometry
SVG 143 x 141
line 71.464,61.068 -> 71.464,79.068 dashed
text x=10 y=56.966 len=116.927 fs=14 "A long name here"
```

```
$ oracle.sh svg < h_database_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
database X
@enduml
--- geometry
SVG 57 x 169
line 28,75.068 -> 28,93.068 dashed
text x=20.898 y=70.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_database_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
database "A long name here" as X
@enduml
--- geometry
SVG 143 x 169
line 71.464,75.068 -> 71.464,93.068 dashed
text x=10 y=70.966 len=116.927 fs=14 "A long name here"
```

```
$ oracle.sh svg < h_collections_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
collections X
@enduml
--- geometry
SVG 47 x 115
line 23.102,48.068 -> 23.102,66.068 dashed
text x=17 y=35.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_collections_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
collections "A long name here" as X
@enduml
--- geometry
SVG 155 x 115
line 77.464,48.068 -> 77.464,66.068 dashed
text x=17 y=35.966 len=116.927 fs=14 "A long name here"
```

```
$ oracle.sh svg < h_queue_s.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
queue X
@enduml
--- geometry
SVG 49 x 97
line 24.102,39.068 -> 24.102,57.068 dashed
text x=15 y=29.966 len=8.204 fs=14 "X"
```

```
$ oracle.sh svg < h_queue_l.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
queue "A long name here" as X
@enduml
--- geometry
SVG 157 x 97
line 78.464,39.068 -> 78.464,57.068 dashed
text x=15 y=29.966 len=116.927 fs=14 "A long name here"
```

### T15. `activate`/`deactivate`: the bar starts at one arrow and ends at another

```
$ oracle.sh svg < a01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
activate B
B -> A : y
deactivate B
@enduml
--- geometry
SVG 79 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 57.35,44.068 -> 57.35,125.48 dashed
rect x=52.35 y=75.774 w=10 h=31.706
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 51.35,107.48
text x=38.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T16. `++`/`--` nested across three participants

```
$ oracle.sh svg < a02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> C ++ : y
C --> B -- : z
B --> A -- : w
@enduml
--- geometry
SVG 123 x 233
line 21.473,44.068 -> 21.473,188.892 dashed
line 60.691,44.068 -> 60.691,188.892 dashed
rect x=55.691 y=75.774 w=10 h=95.118
line 100.801,44.068 -> 100.801,188.892 dashed
rect x=95.801 y=107.48 w=10 h=31.706
polygon 43.691,71.774,53.691,75.774,43.691,79.774,47.691,75.774
line 21.473,75.774 -> 49.691,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 83.801,103.48,93.801,107.48,83.801,111.48,87.801,107.48
line 65.691,107.48 -> 89.801,107.48
text x=72.691 y=101.671 len=6.63 fs=13 "y"
polygon 76.691,135.186,66.691,139.186,76.691,143.186,72.691,139.186
line 70.691,139.186 -> 94.801,139.186 dashed
text x=82.691 y=133.377 len=6.11 fs=13 "z"
polygon 32.473,166.892,22.473,170.892,32.473,174.892,28.473,170.892
line 26.473,170.892 -> 54.691,170.892 dashed
text x=38.473 y=165.083 len=10.218 fs=13 "w"
--- 1.2026.8: same geometry
```

### T17. A self-message with `++` nests a second bar 5 pixels right

```
$ oracle.sh svg < a03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B ++ : self
B -> A : y
deactivate B
deactivate B
@enduml
--- geometry
SVG 128 x 215
line 21.473,44.068 -> 21.473,170.186 dashed
line 57.35,44.068 -> 57.35,170.186 dashed
rect x=52.35 y=75.774 w=10 h=76.412
rect x=57.35 y=120.48 w=10 h=31.706
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 62.35,107.48 -> 109.35,107.48
line 109.35,107.48 -> 109.35,120.48
line 68.35,120.48 -> 109.35,120.48
polygon 78.35,116.48,68.35,120.48,78.35,124.48,74.35,120.48
text x=74.35 y=101.671 len=21.385 fs=13 "self"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
line 26.473,152.186 -> 56.35,152.186
text x=38.473 y=146.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T18. `return` closes the bar at its own arrow

**The reply to a leftward self-message loops on the left** (2026-10-14, probes r0-r9; burl-ff's ng g145, g216). `A <- A ++ : left` / `return r` draws the reply's loop on the left in both versions, as the call's loop is drawn. Before 2026-10-14 the shard drew every reply left to right, so a self-reply looped on the right: a silent wrong picture on master. `spec/fixtures/render/oracle/return-left.svg` holds 1.2026.8's picture.

```
$ oracle.sh svg < a04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
return y
@enduml
--- geometry
SVG 79 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 57.35,44.068 -> 57.35,125.48 dashed
rect x=52.35 y=75.774 w=10 h=31.706
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 51.35,107.48 dashed
text x=38.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T19. `activate` before the first message: the bar starts at the tile top

```
$ oracle.sh svg < a05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
activate A
A -> B : x
deactivate A
@enduml
--- geometry
SVG 77 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
rect x=16.473 y=52.068 w=10 h=23.706
line 54.496,44.068 -> 54.496,93.774 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 26.473,75.774 -> 48.496,75.774
text x=33.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T20. Three levels on one participant

```
$ oracle.sh svg < a06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B ++ : n2
B -> B ++ : n3
B -> A : back
B -> A : back2
@enduml
--- geometry
SVG 162 x 291
line 21.473,44.068 -> 21.473,246.598 dashed
line 86.379,44.068 -> 86.379,246.598 dashed
rect x=81.379 y=75.774 w=10 h=170.824
rect x=86.379 y=120.48 w=10 h=126.118
rect x=91.379 y=165.186 w=10 h=81.412
polygon 69.379,71.774,79.379,75.774,69.379,79.774,73.379,75.774
line 21.473,75.774 -> 75.379,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 91.379,107.48 -> 138.379,107.48
line 138.379,107.48 -> 138.379,120.48
line 97.379,120.48 -> 138.379,120.48
polygon 107.379,116.48,97.379,120.48,107.379,124.48,103.379,120.48
text x=103.379 y=101.671 len=15.47 fs=13 "n2"
line 96.379,152.186 -> 143.379,152.186
line 143.379,152.186 -> 143.379,165.186
line 102.379,165.186 -> 143.379,165.186
polygon 112.379,161.186,102.379,165.186,112.379,169.186,108.379,165.186
text x=108.379 y=146.377 len=15.47 fs=13 "n3"
polygon 32.473,192.892,22.473,196.892,32.473,200.892,28.473,196.892
line 26.473,196.892 -> 90.379,196.892
text x=38.473 y=191.083 len=28.47 fs=13 "back"
polygon 32.473,224.598,22.473,228.598,32.473,232.598,28.473,228.598
line 26.473,228.598 -> 90.379,228.598
text x=38.473 y=222.789 len=35.906 fs=13 "back2"
--- 1.2026.8: same geometry
```

### T21. A self-message: the loop, and the push on the next column

```
$ oracle.sh svg < s01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> A : x
A -> B
@enduml
--- geometry
SVG 94 x 165
line 21.473,44.068 -> 21.473,120.774 dashed
line 71.473,44.068 -> 71.473,120.774 dashed
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 59.473,98.774,69.473,102.774,59.473,106.774,63.473,102.774
line 21.473,102.774 -> 65.473,102.774
--- 1.2026.8: same geometry
```

### T22. A self-message label wider than 50

```
$ oracle.sh svg < s02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> A : a much much longer label here
A -> B
@enduml
--- geometry
SVG 248 x 165
line 21.473,44.068 -> 21.473,120.774 dashed
line 225.936,44.068 -> 225.936,120.774 dashed
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=190.463 fs=13 "a much much longer label here"
polygon 213.936,98.774,223.936,102.774,213.936,106.774,217.936,102.774
line 21.473,102.774 -> 219.936,102.774
--- 1.2026.8: same geometry
```

### T23. A right-to-left self-message `B <- B` loops on the left

```
$ oracle.sh svg < s03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B
B <- B : x
@enduml
--- geometry
SVG 94 x 165
line 21.473,44.068 -> 21.473,120.774 dashed
line 71.473,44.068 -> 71.473,120.774 dashed
polygon 59.473,54.068,69.473,58.068,59.473,62.068,63.473,58.068
line 21.473,58.068 -> 65.473,58.068
line 29.473,89.774 -> 70.473,89.774
line 29.473,89.774 -> 29.473,102.774
line 29.473,102.774 -> 69.473,102.774
polygon 59.473,98.774,69.473,102.774,59.473,106.774,63.473,102.774
text x=28.473 y=83.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T24. A self-message on the last column widens the diagram

```
$ oracle.sh svg < s04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B
B -> B : x
@enduml
--- geometry
SVG 115 x 165
line 21.473,44.068 -> 21.473,120.774 dashed
line 54.496,44.068 -> 54.496,120.774 dashed
polygon 42.496,54.068,52.496,58.068,42.496,62.068,46.496,58.068
line 21.473,58.068 -> 48.496,58.068
line 54.496,89.774 -> 96.496,89.774
line 96.496,89.774 -> 96.496,102.774
line 55.496,102.774 -> 96.496,102.774
polygon 65.496,98.774,55.496,102.774,65.496,106.774,61.496,102.774
text x=61.496 y=83.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T25. An unlabeled self-message: the row height 27

```
$ oracle.sh svg < s05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> A
A -> B
@enduml
--- geometry
SVG 94 x 148
line 21.473,44.068 -> 21.473,103.068 dashed
line 71.473,44.068 -> 71.473,103.068 dashed
line 21.473,58.068 -> 63.473,58.068
line 63.473,58.068 -> 63.473,71.068
line 22.473,71.068 -> 63.473,71.068
polygon 32.473,67.068,22.473,71.068,32.473,75.068,28.473,71.068
polygon 59.473,81.068,69.473,85.068,59.473,89.068,63.473,85.068
line 21.473,85.068 -> 65.473,85.068
--- 1.2026.8: same geometry
```

### T26. `note left of`, `note right of`, `note over` one participant

```
$ oracle.sh svg < n01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note left of A : n
@enduml
--- geometry
SVG 104 x 176
line 49.034,44.068 -> 49.034,131.48 dashed
line 82.057,44.068 -> 82.057,131.48 dashed
polygon 70.057,71.774,80.057,75.774,70.057,79.774,74.057,75.774
line 49.034,75.774 -> 76.057,75.774
text x=56.034 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774
path M34,88.774 L34,98.774 L44,98.774 L34,88.774
text x=21 y=107.671 len=8.034 fs=13 "n"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < n02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note right of A : n
@enduml
--- geometry
SVG 77 x 176
line 21.473,44.068 -> 21.473,131.48 dashed
line 54.496,44.068 -> 54.496,131.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
path M26.473,88.774 L26.473,115.774 L55.473,115.774 L55.473,98.774 L45.473,88.774 L26.473,88.774
path M45.473,88.774 L45.473,98.774 L55.473,98.774 L45.473,88.774
text x=32.473 y=107.671 len=8.034 fs=13 "n"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < n03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note over A : n
@enduml
--- geometry
SVG 85 x 176
line 29.517,44.068 -> 29.517,131.48 dashed
line 62.54,44.068 -> 62.54,131.48 dashed
polygon 50.54,71.774,60.54,75.774,50.54,79.774,54.54,75.774
line 29.517,75.774 -> 56.54,75.774
text x=36.517 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774
path M34,88.774 L34,98.774 L44,98.774 L34,88.774
text x=21 y=107.671 len=8.034 fs=13 "n"
--- 1.2026.8: same geometry
```

### T27. `note over A, B` and `note over A, C`

```
$ oracle.sh svg < n04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note over A, B : n
@enduml
--- geometry
SVG 77 x 176
line 21.473,44.068 -> 21.473,131.48 dashed
line 54.496,44.068 -> 54.496,131.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
path M14.961,88.774 L14.961,115.774 L60.962,115.774 L60.962,98.774 L50.962,88.774 L14.961,88.774
path M50.962,88.774 L50.962,98.774 L60.962,98.774 L50.962,88.774
text x=29.468 y=107.671 len=8.034 fs=13 "n"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< path M14.961,88.774 L14.961,115.774 L60.962,115.774 L60.962,98.774 L50.962,88.774 L14.961,88.774
> path M14.962,88.774 L14.962,115.774 L60.962,115.774 L60.962,98.774 L50.962,88.774 L14.962,88.774
< text x=29.468 y=107.671 fs=13 "n"
> text x=29.467 y=107.671 fs=13 "n"
```

```
$ oracle.sh svg < n05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
note over A, C : n
@enduml
--- geometry
SVG 109 x 144
line 21.473,44.068 -> 21.473,99.774 dashed
line 54.496,44.068 -> 54.496,99.774 dashed
line 87.47,44.068 -> 87.47,99.774 dashed
path M15.024,57.068 L15.024,84.068 L93.025,84.068 L93.025,67.068 L83.025,57.068 L15.024,57.068
path M83.025,57.068 L83.025,67.068 L93.025,67.068 L83.025,57.068
text x=45.954 y=75.965 len=8.034 fs=13 "n"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< path M15.024,57.068 L15.024,84.068 L93.025,84.068 L93.025,67.068 L83.025,57.068 L15.024,57.068
> path M15.025,57.068 L15.025,84.068 L93.025,84.068 L93.025,67.068 L83.025,57.068 L15.025,57.068
```

### T28. A wide note does not push the next column

```
$ oracle.sh svg < n06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note right of A : a much much wider note text
@enduml
--- geometry
SVG 242 x 176
line 21.473,44.068 -> 21.473,131.48 dashed
line 54.496,44.068 -> 54.496,131.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
path M26.473,88.774 L26.473,115.774 L225.473,115.774 L225.473,98.774 L215.473,88.774 L26.473,88.774
path M215.473,88.774 L215.473,98.774 L225.473,98.774 L215.473,88.774
text x=32.473 y=107.671 len=178.906 fs=13 "a much much wider note text"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < n07.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note left of B : a much much wider note text
@enduml
--- geometry
SVG 242 x 176
line 186.883,44.068 -> 186.883,131.48 dashed
line 219.906,44.068 -> 219.906,131.48 dashed
polygon 207.906,71.774,217.906,75.774,207.906,79.774,211.906,75.774
line 186.883,75.774 -> 213.906,75.774
text x=193.883 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,115.774 L214,115.774 L214,98.774 L204,88.774 L15,88.774
path M204,88.774 L204,98.774 L214,98.774 L204,88.774
text x=21 y=107.671 len=178.906 fs=13 "a much much wider note text"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < n17.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note right of A : a much much wider note text
B -> C : x
@enduml
--- geometry
SVG 242 x 208
line 21.473,44.068 -> 21.473,163.186 dashed
line 54.496,44.068 -> 54.496,163.186 dashed
line 87.47,44.068 -> 87.47,163.186 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
path M26.473,88.774 L26.473,115.774 L225.473,115.774 L225.473,98.774 L215.473,88.774 L26.473,88.774
path M215.473,88.774 L215.473,98.774 L225.473,98.774 L215.473,88.774
text x=32.473 y=107.671 len=178.906 fs=13 "a much much wider note text"
polygon 75.47,141.186,85.47,145.186,75.47,149.186,79.47,145.186
line 54.496,145.186 -> 81.47,145.186
text x=61.496 y=139.377 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T29. A wide note in the middle of the diagram hangs off the left edge

```
$ oracle.sh svg < n14.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant "Alice the long" as A
A -> B : x
note left of B : a much much wider note text
@enduml
--- geometry
SVG 242 x 176
line 146.85,44.068 -> 146.85,131.48 dashed
line 219.906,44.068 -> 219.906,131.48 dashed
polygon 207.906,71.774,217.906,75.774,207.906,79.774,211.906,75.774
line 146.85,75.774 -> 213.906,75.774
text x=153.85 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,115.774 L214,115.774 L214,98.774 L204,88.774 L15,88.774
path M204,88.774 L204,98.774 L214,98.774 L204,88.774
text x=21 y=107.671 len=178.906 fs=13 "a much much wider note text"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < n15.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant Z
A -> B : x
note left of B : a much much wider note text
@enduml
--- geometry
SVG 242 x 176
line 154.406,44.068 -> 154.406,131.48 dashed
line 186.883,44.068 -> 186.883,131.48 dashed
line 219.906,44.068 -> 219.906,131.48 dashed
polygon 207.906,71.774,217.906,75.774,207.906,79.774,211.906,75.774
line 186.883,75.774 -> 213.906,75.774
text x=193.883 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,115.774 L214,115.774 L214,98.774 L204,88.774 L15,88.774
path M204,88.774 L204,98.774 L214,98.774 L204,88.774
text x=21 y=107.671 len=178.906 fs=13 "a much much wider note text"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < n16.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note left of B : a much much wider note text
B -> C : x
@enduml
--- geometry
SVG 275 x 208
line 186.883,44.068 -> 186.883,163.186 dashed
line 219.906,44.068 -> 219.906,163.186 dashed
line 252.88,44.068 -> 252.88,163.186 dashed
polygon 207.906,71.774,217.906,75.774,207.906,79.774,211.906,75.774
line 186.883,75.774 -> 213.906,75.774
text x=193.883 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,115.774 L214,115.774 L214,98.774 L204,88.774 L15,88.774
path M204,88.774 L204,98.774 L214,98.774 L204,88.774
text x=21 y=107.671 len=178.906 fs=13 "a much much wider note text"
polygon 240.88,141.186,250.88,145.186,240.88,149.186,244.88,145.186
line 219.906,145.186 -> 246.88,145.186
text x=226.906 y=139.377 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T30. A wide `note over A, B`

```
$ oracle.sh svg < n08.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note over A, B : a much much much much much wider note text
@enduml
--- geometry
SVG 344 x 176
line 155.206,44.068 -> 155.206,131.48 dashed
line 188.229,44.068 -> 188.229,131.48 dashed
polygon 176.229,71.774,186.229,75.774,176.229,79.774,180.229,75.774
line 155.206,75.774 -> 182.229,75.774
text x=162.206 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,115.774 L328,115.774 L328,98.774 L318,88.774 L15,88.774
path M318,88.774 L318,98.774 L328,98.774 L318,88.774
text x=21 y=107.671 len=292.435 fs=13 "a much much much much much wider note text"
--- 1.2026.8: same geometry
```

### T31. A two-line note

```
$ oracle.sh svg < n09.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note over A : n\nsecond line
@enduml
--- geometry
SVG 121 x 194
line 60.074,44.068 -> 60.074,149.186 dashed
line 93.097,44.068 -> 93.097,149.186 dashed
polygon 81.097,71.774,91.097,75.774,81.097,79.774,85.097,75.774
line 60.074,75.774 -> 87.097,75.774
text x=67.073 y=69.965 len=6.877 fs=13 "x"
path M15,88.774 L15,133.774 L105,133.774 L105,98.774 L95,88.774 L15,88.774
path M95,88.774 L95,98.774 L105,98.774 L95,88.774
text x=21 y=107.671 len=8.034 fs=13 "n"
text x=21 y=125.377 len=69.147 fs=13 "second line"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 60.074,75.774 -> 87.097,75.774
< line 93.097,44.068 -> 93.097,149.186 dashed
> line 60.074,75.774 -> 87.096,75.774
> line 93.096,44.068 -> 93.096,149.186 dashed
< polygon 81.097,71.774,91.097,75.774,81.097,79.774,85.097,75.774
< rect x=48.6 y=10 w=22.946 h=33.068
< rect x=48.6 y=149.186 w=22.946 h=33.068
< rect x=81.546 y=10 w=23.1 h=33.068
< rect x=81.546 y=149.186 w=23.1 h=33.068
> polygon 81.096,71.774,91.096,75.774,81.096,79.774,85.096,75.774
> rect x=48.601 y=10 w=22.946 h=33.068
> rect x=48.601 y=149.186 w=22.946 h=33.068
> rect x=81.547 y=10 w=23.1 h=33.068
> rect x=81.547 y=149.186 w=23.1 h=33.068
< text x=55.6 y=171.152 fs=14 "A"
< text x=55.6 y=31.966 fs=14 "A"
```

### T32. `hnote` and `rnote`

```
$ oracle.sh svg < n10.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
hnote over A : n
rnote over A : n
@enduml
--- geometry
SVG 86 x 210
line 31.017,44.068 -> 31.017,165.186 dashed
line 64.04,44.068 -> 64.04,165.186 dashed
polygon 52.04,71.774,62.04,75.774,52.04,79.774,56.04,75.774
line 31.017,75.774 -> 58.04,75.774
text x=38.017 y=69.965 len=6.877 fs=13 "x"
polygon 25,88.774,37,88.774,47,100.774,37,113.774,25,113.774,15,100.774,25,88.774
text x=27 y=106.671 len=8.034 fs=13 "n"
rect x=23 y=124.48 w=16 h=25
text x=27 y=142.377 len=8.034 fs=13 "n"
--- 1.2026.8: same geometry
```

### T33. `note left` / `note right` attached to the previous message

```
$ oracle.sh svg < n11.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note left : n
@enduml
--- geometry
SVG 104 x 144
line 49.034,44.068 -> 49.034,99.774 dashed
line 82.057,44.068 -> 82.057,99.774 dashed
polygon 70.057,71.774,80.057,75.774,70.057,79.774,74.057,75.774
line 49.034,75.774 -> 76.057,75.774
text x=56.034 y=69.965 len=6.877 fs=13 "x"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068
path M34,57.068 L34,67.068 L44,67.068 L34,57.068
text x=21 y=75.965 len=8.034 fs=13 "n"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < n12.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
note right : n
@enduml
--- geometry
SVG 104 x 144
line 21.473,44.068 -> 21.473,99.774 dashed
line 54.496,44.068 -> 54.496,99.774 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
path M59.496,57.068 L59.496,84.068 L88.496,84.068 L88.496,67.068 L78.496,57.068 L59.496,57.068
path M78.496,57.068 L78.496,67.068 L88.496,67.068 L78.496,57.068
text x=65.496 y=75.965 len=8.034 fs=13 "n"
--- 1.2026.8: same geometry
```

### T34. `note right of` an activated participant clears its bar

```
$ oracle.sh svg < n13.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
note right of B : n
@enduml
--- geometry
SVG 112 x 176
line 21.473,44.068 -> 21.473,131.48 dashed
line 57.35,44.068 -> 57.35,131.48 dashed
rect x=52.35 y=75.774 w=10 h=55.706
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
path M67.35,88.774 L67.35,115.774 L96.35,115.774 L96.35,98.774 L86.35,88.774 L67.35,88.774
path M86.35,88.774 L86.35,98.774 L96.35,98.774 L86.35,88.774
text x=73.35 y=107.671 len=8.034 fs=13 "n"
--- 1.2026.8: same geometry
```

### T35. A note on a message taller than the message sets the row height

```
$ oracle.sh svg < q06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
A -> B : y
note left : n\ntwo\nthree
@enduml
--- geometry
SVG 129 x 211
line 73.76,44.068 -> 73.76,166.892 dashed
line 106.783,44.068 -> 106.783,166.892 dashed
polygon 94.783,71.774,104.783,75.774,94.783,79.774,98.783,75.774
line 73.76,75.774 -> 100.783,75.774
text x=80.76 y=69.965 len=6.877 fs=13 "x"
polygon 94.783,103.48,104.783,107.48,94.783,111.48,98.783,107.48
line 73.76,107.48 -> 100.783,107.48
text x=80.76 y=101.671 len=6.63 fs=13 "y"
path M15,88.774 L15,151.774 L68,151.774 L68,98.774 L58,88.774 L15,88.774
path M58,88.774 L58,98.774 L68,98.774 L58,88.774
text x=21 y=107.671 len=8.034 fs=13 "n"
text x=21 y=125.377 len=22.776 fs=13 "two"
text x=21 y=143.083 len=32.76 fs=13 "three"
--- 1.2026.8: same geometry
```

### T36. An `alt` frame

```
$ oracle.sh svg < g01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
alt ok
A -> B : y
end
@enduml
--- geometry
SVG 146 x 218
line 29,44.068 -> 29,173.186 dashed
line 62.023,44.068 -> 62.023,173.186 dashed
polygon 50.023,71.774,60.023,75.774,50.023,79.774,54.023,75.774
line 29,75.774 -> 56.023,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L74.559,87.774 L74.559,97.48 L64.559,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=113.701 h=61.412
text x=28 y=102.671 len=16.559 fs=13 "alt"
text x=89.559 y=101.533 len=21.142 fs=11 "[ok]"
polygon 50.023,137.186,60.023,141.186,50.023,145.186,54.023,141.186
line 29,141.186 -> 56.023,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=87.774 w=113.701 h=61.412
```

### T37. `else`: the two versions disagree

```
$ oracle.sh svg < g02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
alt ok
A -> B : y
else bad
A -> B : z
end
@enduml
--- geometry
SVG 146 x 282
line 29,44.068 -> 29,237.874 dashed
line 62.023,44.068 -> 62.023,237.874 dashed
polygon 50.023,71.774,60.023,75.774,50.023,79.774,54.023,75.774
line 29,75.774 -> 56.023,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L74.559,87.774 L74.559,97.48 L64.559,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=113.701 h=126.1
text x=28 y=102.671 len=16.559 fs=13 "alt"
text x=89.559 y=101.533 len=21.142 fs=11 "[ok]"
line 13,160.186 -> 126.701,160.186 dashed
text x=18 y=173.945 len=28.658 fs=11 "[bad]"
polygon 50.023,137.186,60.023,141.186,50.023,145.186,54.023,141.186
line 29,141.186 -> 56.023,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
polygon 50.023,201.874,60.023,205.874,50.023,209.874,54.023,205.874
line 29,205.874 -> 56.023,205.874
text x=36 y=200.065 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 146 x 282
< line 13,160.186 -> 126.701,160.186 dashed
> SVG 146 x 270
> line 13,150.186 -> 126.701,150.186 dashed
< line 29,205.874 -> 56.023,205.874
< line 29,44.068 -> 29,237.874 dashed
> line 29,193.874 -> 56.023,193.874
> line 29,44.068 -> 29,225.874 dashed
< line 62.023,44.068 -> 62.023,237.874 dashed
> line 62.023,44.068 -> 62.023,225.874 dashed
< polygon 50.023,201.874,60.023,205.874,50.023,209.874,54.023,205.874
> polygon 50.023,189.874,60.023,193.874,50.023,197.874,54.023,193.874
< rect x=13 y=87.774 w=113.701 h=126.1
> rect x=13 y=87.774 w=113.701 h=114.1
> rect x=13 y=87.774 w=113.701 h=114.1
< rect x=17.527 y=237.874 w=22.946 h=33.068
```

### T38. A group over the middle columns only; the header can set the width

```
$ oracle.sh svg < g04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
opt o
B -> C : y
end
@enduml
--- geometry
SVG 171 x 186
line 21.473,44.068 -> 21.473,141.48 dashed
line 54.496,44.068 -> 54.496,141.48 dashed
line 87.47,44.068 -> 87.47,141.48 dashed
path M38.496,56.068 L105.268,56.068 L105.268,65.774 L95.268,75.774 L38.496,75.774 L38.496,56.068
rect x=38.496 y=56.068 w=112.696 h=61.412
text x=53.496 y=70.965 len=21.772 fs=13 "opt"
text x=120.268 y=69.827 len=14.924 fs=11 "[o]"
polygon 75.47,105.48,85.47,109.48,75.47,113.48,79.47,109.48
line 54.496,109.48 -> 81.47,109.48
text x=61.496 y=103.671 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=38.496 y=56.068 w=112.696 h=61.412
```

### T39. Nested groups

```
$ oracle.sh svg < g05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
alt ok
loop inner
A -> B : y
end
end
@enduml
--- geometry
SVG 218 x 265
line 48,44.068 -> 48,220.892 dashed
line 81.023,44.068 -> 81.023,220.892 dashed
polygon 69.023,71.774,79.023,75.774,69.023,79.774,73.023,75.774
line 48,75.774 -> 75.023,75.774
text x=55 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L74.559,87.774 L74.559,97.48 L64.559,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=185.529 h=109.118
text x=28 y=102.671 len=16.559 fs=13 "alt"
text x=89.559 y=101.533 len=21.142 fs=11 "[ok]"
path M32,121.48 L105.704,121.48 L105.704,131.186 L95.704,141.186 L32,141.186 L32,121.48
rect x=32 y=121.48 w=141.529 h=61.412
text x=47 y=136.377 len=28.704 fs=13 "loop"
text x=120.704 y=135.239 len=36.825 fs=11 "[inner]"
polygon 69.023,170.892,79.023,174.892,69.023,178.892,73.023,174.892
line 48,174.892 -> 75.023,174.892
text x=55 y=169.083 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=87.774 w=185.529 h=109.118
> rect x=32 y=121.48 w=141.529 h=61.412
```

### T40. A long group label and a bracketed second label

```
$ oracle.sh svg < g06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
group a very long group label text
A -> B : y
end
@enduml
--- geometry
SVG 270 x 218
line 29,44.068 -> 29,173.186 dashed
line 62.023,44.068 -> 62.023,173.186 dashed
polygon 50.023,71.774,60.023,75.774,50.023,79.774,54.023,75.774
line 29,75.774 -> 56.023,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L234.901,87.774 L234.901,97.48 L224.901,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=237.901 h=61.412
text x=28 y=102.671 len=176.901 fs=13 "a very long group label text"
polygon 50.023,137.186,60.023,141.186,50.023,145.186,54.023,141.186
line 29,141.186 -> 56.023,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=87.774 w=237.901 h=61.412
```

```
$ oracle.sh svg < g07.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
group label [second label]
A -> B : y
end
@enduml
--- geometry
SVG 220 x 218
line 29,44.068 -> 29,173.186 dashed
line 62.023,44.068 -> 62.023,173.186 dashed
polygon 50.023,71.774,60.023,75.774,50.023,79.774,54.023,75.774
line 29,75.774 -> 56.023,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L92.739,87.774 L92.739,97.48 L82.739,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=187.093 h=61.412
text x=28 y=102.671 len=31.359 fs=13 "label"
text x=107.739 y=101.533 len=76.353 fs=11 "[second label]"
polygon 50.023,137.186,60.023,141.186,50.023,145.186,54.023,141.186
line 29,141.186 -> 56.023,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=87.774 w=187.093 h=61.412
```

### T41. The column after a group: 1.2026.3 lets the frame overlap it, 1.2026.8 clears it

```
$ oracle.sh svg < g08.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : x
opt o
A -> B : y
end
@enduml
--- geometry
SVG 145 x 218
line 29,44.068 -> 29,173.186 dashed
line 62.023,44.068 -> 62.023,173.186 dashed
line 94.997,44.068 -> 94.997,173.186 dashed
polygon 50.023,71.774,60.023,75.774,50.023,79.774,54.023,75.774
line 29,75.774 -> 56.023,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L79.772,87.774 L79.772,97.48 L69.772,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=112.696 h=61.412
text x=28 y=102.671 len=21.772 fs=13 "opt"
text x=94.772 y=101.533 len=14.924 fs=11 "[o]"
polygon 50.023,137.186,60.023,141.186,50.023,145.186,54.023,141.186
line 29,141.186 -> 56.023,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 145 x 218
> SVG 168 x 218
> line 146.12,44.068 -> 146.12,173.186 dashed
< line 94.997,44.068 -> 94.997,173.186 dashed
> rect x=13 y=87.774 w=112.696 h=61.412
> rect x=134.696 y=10 w=22.848 h=33.068
> rect x=134.696 y=173.186 w=22.848 h=33.068
< rect x=83.573 y=10 w=22.848 h=33.068
< rect x=83.573 y=173.186 w=22.848 h=33.068
> text x=141.696 y=195.152 fs=14 "C"
> text x=141.696 y=31.966 fs=14 "C"
< text x=90.573 y=195.152 fs=14 "C"
< text x=90.573 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g09.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : x
opt a much longer option label here
A -> B : y
end
@enduml
--- geometry
SVG 313 x 218
line 29,44.068 -> 29,173.186 dashed
line 62.023,44.068 -> 62.023,173.186 dashed
line 94.997,44.068 -> 94.997,173.186 dashed
polygon 50.023,71.774,60.023,75.774,50.023,79.774,54.023,75.774
line 29,75.774 -> 56.023,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L79.772,87.774 L79.772,97.48 L69.772,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=280.315 h=61.412
text x=28 y=102.671 len=21.772 fs=13 "opt"
text x=94.772 y=101.533 len=182.544 fs=11 "[a much longer option label here]"
polygon 50.023,137.186,60.023,141.186,50.023,145.186,54.023,141.186
line 29,141.186 -> 56.023,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 313 x 218
> SVG 336 x 218
> line 313.74,44.068 -> 313.74,173.186 dashed
< line 94.997,44.068 -> 94.997,173.186 dashed
< rect x=13 y=87.774 w=280.315 h=61.412
> rect x=13 y=87.774 w=280.316 h=61.412
> rect x=13 y=87.774 w=280.316 h=61.412
> rect x=302.316 y=10 w=22.848 h=33.068
> rect x=302.316 y=173.186 w=22.848 h=33.068
< rect x=83.573 y=10 w=22.848 h=33.068
< rect x=83.573 y=173.186 w=22.848 h=33.068
> text x=309.316 y=195.152 fs=14 "C"
> text x=309.316 y=31.966 fs=14 "C"
< text x=90.573 y=195.152 fs=14 "C"
< text x=90.573 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g10.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
opt o
A -> B : y
end
B -> C : z
@enduml
--- geometry
SVG 145 x 218
line 29,44.068 -> 29,173.186 dashed
line 62.023,44.068 -> 62.023,173.186 dashed
line 94.997,44.068 -> 94.997,173.186 dashed
path M13,56.068 L79.772,56.068 L79.772,65.774 L69.772,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=112.696 h=61.412
text x=28 y=70.965 len=21.772 fs=13 "opt"
text x=94.772 y=69.827 len=14.924 fs=11 "[o]"
polygon 50.023,105.48,60.023,109.48,50.023,113.48,54.023,109.48
line 29,109.48 -> 56.023,109.48
text x=36 y=103.671 len=6.63 fs=13 "y"
polygon 82.997,151.186,92.997,155.186,82.997,159.186,86.997,155.186
line 62.023,155.186 -> 88.997,155.186
text x=69.023 y=149.377 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 145 x 218
> SVG 168 x 218
> line 146.12,44.068 -> 146.12,173.186 dashed
< line 62.023,155.186 -> 88.997,155.186
> line 62.023,155.186 -> 140.12,155.186
< line 94.997,44.068 -> 94.997,173.186 dashed
> polygon 134.12,151.186,144.12,155.186,134.12,159.186,138.12,155.186
< polygon 82.997,151.186,92.997,155.186,82.997,159.186,86.997,155.186
> rect x=13 y=56.068 w=112.696 h=61.412
> rect x=134.696 y=10 w=22.848 h=33.068
> rect x=134.696 y=173.186 w=22.848 h=33.068
< rect x=83.573 y=10 w=22.848 h=33.068
< rect x=83.573 y=173.186 w=22.848 h=33.068
> text x=141.696 y=195.152 fs=14 "C"
> text x=141.696 y=31.966 fs=14 "C"
< text x=90.573 y=195.152 fs=14 "C"
```

The push is measured from the frame as drawn, so whatever widens the
frame moves the column: a nested frame by its own extent (g41a: C at
195.381, 9 right of the outer frame), and a note by its box (g41b: a
`note left of A` inside the group puts B 9 right of the frame, at
158.439). 1.2026.3 moves neither. Measured 2026-10-05 on the
1.2026.8 jar (149874a, sha256 5e1ecfa8...), from burl-ff's G1 finding.

```
$ oracle.sh svg < g41a.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop c1
opt c2
A -> B : m
end
end
@enduml
--- geometry
SVG 194 x 234
-- A
line 48,44.068 -> 48,189.186 dashed
-- B
line 84.155,44.068 -> 84.155,189.186 dashed
-- C
line 117.129,44.068 -> 117.129,189.186 dashed
rect x=36.527 y=10 w=22.946 h=33.068
text x=43.527 y=31.966 len=8.946 fs=14 "A"
rect x=72.605 y=10 w=23.1 h=33.068
text x=79.605 y=31.966 len=9.1 fs=14 "B"
rect x=105.705 y=10 w=22.848 h=33.068
text x=112.705 y=31.966 len=8.848 fs=14 "C"
rect x=36.527 y=189.186 w=22.946 h=33.068
text x=43.527 y=211.152 len=8.946 fs=14 "A"
rect x=72.605 y=189.186 w=23.1 h=33.068
text x=79.605 y=211.152 len=9.1 fs=14 "B"
rect x=105.705 y=189.186 w=22.848 h=33.068
text x=112.705 y=211.152 len=8.848 fs=14 "C"
path M13,56.068 L86.704,56.068 L86.704,65.774 L76.704,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=161.957 h=109.118
text x=28 y=70.965 len=28.704 fs=13 "loop"
text x=101.704 y=69.827 len=20.185 fs=11 "[c1]"
path M32,89.774 L98.772,89.774 L98.772,99.48 L88.772,109.48 L32,109.48 L32,89.774
rect x=32 y=89.774 w=117.957 h=61.412
text x=47 y=104.671 len=21.772 fs=13 "opt"
text x=113.772 y=103.533 len=20.185 fs=11 "[c2]"
polygon 72.155,139.186,82.155,143.186,72.155,147.186,76.155,143.186
line 48,143.186 -> 78.155,143.186
text x=55 y=137.377 len=12.155 fs=13 "m"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 194 x 234
> SVG 217 x 234
< line 117.129,44.068 -> 117.129,189.186 dashed
> line 195.381,44.068 -> 195.381,189.186 dashed
< rect x=105.705 y=10 w=22.848 h=33.068
< rect x=105.705 y=189.186 w=22.848 h=33.068
> rect x=13 y=56.068 w=161.957 h=109.118
> rect x=183.957 y=10 w=22.848 h=33.068
> rect x=183.957 y=189.186 w=22.848 h=33.068
> rect x=32 y=89.774 w=117.957 h=61.412
< text x=112.705 y=211.152 fs=14 "C"
< text x=112.705 y=31.966 fs=14 "C"
> text x=190.957 y=211.152 fs=14 "C"
> text x=190.957 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g41b.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop c1
note left of A : n1
end
@enduml
--- geometry
SVG 163 x 192
-- A
line 75.47,44.068 -> 75.47,147.48 dashed
-- B
line 108.493,44.068 -> 108.493,147.48 dashed
-- C
line 141.467,44.068 -> 141.467,147.48 dashed
rect x=63.997 y=10 w=22.946 h=33.068
text x=70.997 y=31.966 len=8.946 fs=14 "A"
rect x=96.943 y=10 w=23.1 h=33.068
text x=103.943 y=31.966 len=9.1 fs=14 "B"
rect x=130.043 y=10 w=22.848 h=33.068
text x=137.043 y=31.966 len=8.848 fs=14 "C"
rect x=63.997 y=147.48 w=22.946 h=33.068
text x=70.997 y=169.446 len=8.946 fs=14 "A"
rect x=96.943 y=147.48 w=23.1 h=33.068
text x=103.943 y=169.446 len=9.1 fs=14 "B"
rect x=130.043 y=147.48 w=22.848 h=33.068
text x=137.043 y=169.446 len=8.848 fs=14 "C"
path M13,56.068 L86.704,56.068 L86.704,65.774 L76.704,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=124.889 h=67.412
text x=28 y=70.965 len=28.704 fs=13 "loop"
text x=101.704 y=69.827 len=20.185 fs=11 "[c1]"
path M34,90.774 L34,117.774 L70,117.774 L70,100.774 L60,90.774 L34,90.774
path M60,90.774 L60,100.774 L70,100.774 L60,90.774
text x=40 y=109.671 len=15.47 fs=13 "n1"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 163 x 192
> SVG 213 x 192
< line 108.493,44.068 -> 108.493,147.48 dashed
< line 141.467,44.068 -> 141.467,147.48 dashed
> line 158.439,44.068 -> 158.439,147.48 dashed
> line 191.413,44.068 -> 191.413,147.48 dashed
> rect x=13 y=56.068 w=124.889 h=67.412
< rect x=130.043 y=10 w=22.848 h=33.068
< rect x=130.043 y=147.48 w=22.848 h=33.068
> rect x=146.889 y=10 w=23.1 h=33.068
> rect x=146.889 y=147.48 w=23.1 h=33.068
> rect x=179.989 y=10 w=22.848 h=33.068
> rect x=179.989 y=147.48 w=22.848 h=33.068
< rect x=96.943 y=10 w=23.1 h=33.068
< rect x=96.943 y=147.48 w=23.1 h=33.068
< text x=103.943 y=169.446 fs=14 "B"
< text x=103.943 y=31.966 fs=14 "B"
< text x=137.043 y=169.446 fs=14 "C"
< text x=137.043 y=31.966 fs=14 "C"
> text x=153.889 y=169.446 fs=14 "B"
> text x=153.889 y=31.966 fs=14 "B"
> text x=186.989 y=169.446 fs=14 "C"
> text x=186.989 y=31.966 fs=14 "C"
```

burl-ff's G1e and G1f (2026-10-05) are the rest of 1.2026.8's
`GroupingTile` clearance (v1.2026.8 tag,
`ensureFollowingParticipantClearsFrame`,
`ensurePrecedingParticipantClearsFrame`), and 1.2026.3 moves nothing
in any of them. The group's own columns move too: a note's box (g41c,
B to 58.023 so the frame starts 9 right of A's lifeline; g41d, C to
100.313). For a note over two columns and for a ref, the header is
measured from the leftmost touched lifeline, not the box (g41e,
g41f). A nested group's header is measured 25 further out, and an
empty nested group, touching nothing, pushes nothing (g41g, g41h).
Same jar.

```
$ oracle.sh svg < g41c.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop x
note over B, C : bc
end
@enduml
--- geometry
SVG 165 x 192
-- A
line 21.473,44.068 -> 21.473,147.48 dashed
-- B
line 54.496,44.068 -> 54.496,147.48 dashed
-- C
line 87.47,44.068 -> 87.47,147.48 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=76.046 y=10 w=22.848 h=33.068
text x=83.046 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=147.48 w=22.946 h=33.068
text x=17 y=169.446 len=8.946 fs=14 "A"
rect x=42.946 y=147.48 w=23.1 h=33.068
text x=49.946 y=169.446 len=9.1 fs=14 "B"
rect x=76.046 y=147.48 w=22.848 h=33.068
text x=83.046 y=169.446 len=8.848 fs=14 "C"
path M26.946,56.068 L100.65,56.068 L100.65,65.774 L90.65,75.774 L26.946,75.774 L26.946,56.068
rect x=26.946 y=56.068 w=118.792 h=67.412
text x=41.946 y=70.965 len=28.704 fs=13 "loop"
text x=115.65 y=69.827 len=14.088 fs=11 "[x]"
path M48.009,90.774 L48.009,117.774 L93.009,117.774 L93.009,100.774 L83.009,90.774 L48.009,90.774
path M83.009,90.774 L83.009,100.774 L93.009,100.774 L83.009,90.774
text x=59.365 y=109.671 len=14.235 fs=13 "bc"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 165 x 192
> SVG 169 x 192
< line 54.496,44.068 -> 54.496,147.48 dashed
> line 58.023,44.068 -> 58.023,147.48 dashed
< line 87.47,44.068 -> 87.47,147.48 dashed
> line 90.997,44.068 -> 90.997,147.48 dashed
< path M26.946,56.068 L100.65,56.068 L100.65,65.774 L90.65,75.774 L26.946,75.774 L26.946,56.068
> path M30.473,56.068 L104.177,56.068 L104.177,65.774 L94.177,75.774 L30.473,75.774 L30.473,56.068
< path M48.009,90.774 L48.009,117.774 L93.009,117.774 L93.009,100.774 L83.009,90.774 L48.009,90.774
> path M51.536,90.774 L51.536,117.774 L96.536,117.774 L96.536,100.774 L86.536,90.774 L51.536,90.774
< path M83.009,90.774 L83.009,100.774 L93.009,100.774 L83.009,90.774
> path M86.536,90.774 L86.536,100.774 L96.536,100.774 L86.536,90.774
< rect x=26.946 y=56.068 w=118.792 h=67.412
> rect x=30.473 y=56.068 w=118.792 h=67.412
> rect x=30.473 y=56.068 w=118.792 h=67.412
< rect x=42.946 y=10 w=23.1 h=33.068
< rect x=42.946 y=147.48 w=23.1 h=33.068
> rect x=46.473 y=10 w=23.1 h=33.068
> rect x=46.473 y=147.48 w=23.1 h=33.068
< rect x=76.046 y=10 w=22.848 h=33.068
< rect x=76.046 y=147.48 w=22.848 h=33.068
> rect x=79.573 y=10 w=22.848 h=33.068
> rect x=79.573 y=147.48 w=22.848 h=33.068
< text x=115.65 y=69.827 fs=11 "[x]"
> text x=119.177 y=69.827 fs=11 "[x]"
< text x=41.946 y=70.965 fs=13 "loop"
> text x=45.473 y=70.965 fs=13 "loop"
< text x=49.946 y=169.446 fs=14 "B"
< text x=49.946 y=31.966 fs=14 "B"
> text x=53.473 y=169.446 fs=14 "B"
> text x=53.473 y=31.966 fs=14 "B"
< text x=59.365 y=109.671 fs=13 "bc"
> text x=62.892 y=109.671 fs=13 "bc"
< text x=83.046 y=169.446 fs=14 "C"
< text x=83.046 y=31.966 fs=14 "C"
> text x=86.573 y=169.446 fs=14 "C"
> text x=86.573 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g41d.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop x
rnote over C : rect
end
@enduml
--- geometry
SVG 189 x 190
-- A
line 21.473,44.068 -> 21.473,145.48 dashed
-- B
line 54.496,44.068 -> 54.496,145.48 dashed
-- C
line 87.47,44.068 -> 87.47,145.48 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=76.046 y=10 w=22.848 h=33.068
text x=83.046 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=145.48 w=22.946 h=33.068
text x=17 y=167.446 len=8.946 fs=14 "A"
rect x=42.946 y=145.48 w=23.1 h=33.068
text x=49.946 y=167.446 len=9.1 fs=14 "B"
rect x=76.046 y=145.48 w=22.848 h=33.068
text x=83.046 y=167.446 len=8.848 fs=14 "C"
path M50.653,56.068 L124.357,56.068 L124.357,65.774 L114.357,75.774 L50.653,75.774 L50.653,56.068
rect x=50.653 y=56.068 w=118.792 h=65.412
text x=65.653 y=70.965 len=28.704 fs=13 "loop"
text x=139.357 y=69.827 len=14.088 fs=11 "[x]"
rect x=71.653 y=90.774 w=31 h=25
text x=75.653 y=108.671 len=23.634 fs=13 "rect"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 189 x 190
> SVG 202 x 190
> line 100.313,44.068 -> 100.313,145.48 dashed
< line 87.47,44.068 -> 87.47,145.48 dashed
< path M50.653,56.068 L124.357,56.068 L124.357,65.774 L114.357,75.774 L50.653,75.774 L50.653,56.068
> path M63.496,56.068 L137.2,56.068 L137.2,65.774 L127.2,75.774 L63.496,75.774 L63.496,56.068
< rect x=50.653 y=56.068 w=118.792 h=65.412
> rect x=63.496 y=56.068 w=118.792 h=65.412
> rect x=63.496 y=56.068 w=118.792 h=65.412
< rect x=71.653 y=90.774 w=31 h=25
< rect x=76.046 y=10 w=22.848 h=33.068
< rect x=76.046 y=145.48 w=22.848 h=33.068
> rect x=84.496 y=90.774 w=31 h=25
> rect x=88.889 y=10 w=22.848 h=33.068
> rect x=88.889 y=145.48 w=22.848 h=33.068
< text x=139.357 y=69.827 fs=11 "[x]"
> text x=152.2 y=69.827 fs=11 "[x]"
< text x=65.653 y=70.965 fs=13 "loop"
< text x=75.653 y=108.671 fs=13 "rect"
> text x=78.496 y=70.965 fs=13 "loop"
< text x=83.046 y=167.446 fs=14 "C"
< text x=83.046 y=31.966 fs=14 "C"
> text x=88.496 y=108.671 fs=13 "rect"
> text x=95.889 y=167.446 fs=14 "C"
> text x=95.889 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g41e.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop x
note over A, B : two cols
end
@enduml
--- geometry
SVG 151 x 192
-- A
line 52.91,44.068 -> 52.91,147.48 dashed
-- B
line 85.933,44.068 -> 85.933,147.48 dashed
-- C
line 118.906,44.068 -> 118.906,147.48 dashed
rect x=41.437 y=10 w=22.946 h=33.068
text x=48.437 y=31.966 len=8.946 fs=14 "A"
rect x=74.382 y=10 w=23.1 h=33.068
text x=81.382 y=31.966 len=9.1 fs=14 "B"
rect x=107.483 y=10 w=22.848 h=33.068
text x=114.483 y=31.966 len=8.848 fs=14 "C"
rect x=41.437 y=147.48 w=22.946 h=33.068
text x=48.437 y=169.446 len=8.946 fs=14 "A"
rect x=74.382 y=147.48 w=23.1 h=33.068
text x=81.382 y=169.446 len=9.1 fs=14 "B"
rect x=107.483 y=147.48 w=22.848 h=33.068
text x=114.483 y=169.446 len=8.848 fs=14 "C"
path M13,56.068 L86.704,56.068 L86.704,65.774 L76.704,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=118.792 h=67.412
text x=28 y=70.965 len=28.704 fs=13 "loop"
text x=101.704 y=69.827 len=14.088 fs=11 "[x]"
path M34,90.774 L34,117.774 L104,117.774 L104,100.774 L94,90.774 L34,90.774
path M94,90.774 L94,100.774 L104,100.774 L94,90.774
text x=40 y=109.671 len=49.842 fs=13 "two cols"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 151 x 192
> SVG 198 x 192
< line 118.906,44.068 -> 118.906,147.48 dashed
> line 176.126,44.068 -> 176.126,147.48 dashed
< rect x=107.483 y=10 w=22.848 h=33.068
< rect x=107.483 y=147.48 w=22.848 h=33.068
> rect x=13 y=56.068 w=118.792 h=67.412
> rect x=164.702 y=10 w=22.848 h=33.068
> rect x=164.702 y=147.48 w=22.848 h=33.068
< rect x=74.382 y=10 w=23.1 h=33.068
< rect x=74.382 y=147.48 w=23.1 h=33.068
> rect x=74.383 y=10 w=23.1 h=33.068
> rect x=74.383 y=147.48 w=23.1 h=33.068
< text x=114.483 y=169.446 fs=14 "C"
< text x=114.483 y=31.966 fs=14 "C"
> text x=171.702 y=169.446 fs=14 "C"
> text x=171.702 y=31.966 fs=14 "C"
< text x=81.382 y=169.446 fs=14 "B"
< text x=81.382 y=31.966 fs=14 "B"
> text x=81.383 y=169.446 fs=14 "B"
> text x=81.383 y=31.966 fs=14 "B"
```

```
$ oracle.sh svg < g41f.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop x
ref over A, B : sub
end
@enduml
--- geometry
SVG 151 x 203
-- A
line 40.473,44.068 -> 40.473,158.824 dashed
-- B
line 84.842,44.068 -> 84.842,158.824 dashed
-- C
line 117.816,44.068 -> 117.816,158.824 dashed
rect x=29 y=10 w=22.946 h=33.068
text x=36 y=31.966 len=8.946 fs=14 "A"
rect x=73.292 y=10 w=23.1 h=33.068
text x=80.292 y=31.966 len=9.1 fs=14 "B"
rect x=106.392 y=10 w=22.848 h=33.068
text x=113.392 y=31.966 len=8.848 fs=14 "C"
rect x=29 y=158.824 w=22.946 h=33.068
text x=36 y=180.79 len=8.946 fs=14 "A"
rect x=73.292 y=158.824 w=23.1 h=33.068
text x=80.292 y=180.79 len=9.1 fs=14 "B"
rect x=106.392 y=158.824 w=22.848 h=33.068
text x=113.392 y=180.79 len=8.848 fs=14 "C"
path M13,56.068 L86.704,56.068 L86.704,65.774 L76.704,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=118.792 h=78.756
text x=28 y=70.965 len=28.704 fs=13 "loop"
text x=101.704 y=69.827 len=14.088 fs=11 "[x]"
rect x=31 y=85.774 w=63.392 h=44.05
path M31,85.774 L94,85.774 L94,94.774 L84,104.774 L31,104.774 L31,85.774
text x=44 y=101.671 len=18.392 fs=13 "ref"
text x=52.424 y=121.602 len=20.544 fs=12 "sub"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 151 x 203
> SVG 186 x 203
< line 117.816,44.068 -> 117.816,158.824 dashed
> line 163.689,44.068 -> 163.689,158.824 dashed
< rect x=106.392 y=10 w=22.848 h=33.068
< rect x=106.392 y=158.824 w=22.848 h=33.068
> rect x=13 y=56.068 w=118.792 h=78.756
> rect x=152.265 y=10 w=22.848 h=33.068
> rect x=152.265 y=158.824 w=22.848 h=33.068
< text x=113.392 y=180.79 fs=14 "C"
< text x=113.392 y=31.966 fs=14 "C"
> text x=159.265 y=180.79 fs=14 "C"
> text x=159.265 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g41g.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop c1
opt
A -> B : hi
end
end
@enduml
--- geometry
SVG 159 x 234
-- A
line 48,44.068 -> 48,189.186 dashed
-- B
line 83.388,44.068 -> 83.388,189.186 dashed
-- C
line 116.362,44.068 -> 116.362,189.186 dashed
rect x=36.527 y=10 w=22.946 h=33.068
text x=43.527 y=31.966 len=8.946 fs=14 "A"
rect x=71.838 y=10 w=23.1 h=33.068
text x=78.838 y=31.966 len=9.1 fs=14 "B"
rect x=104.938 y=10 w=22.848 h=33.068
text x=111.938 y=31.966 len=8.848 fs=14 "C"
rect x=36.527 y=189.186 w=22.946 h=33.068
text x=43.527 y=211.152 len=8.946 fs=14 "A"
rect x=71.838 y=189.186 w=23.1 h=33.068
text x=78.838 y=211.152 len=9.1 fs=14 "B"
rect x=104.938 y=189.186 w=22.848 h=33.068
text x=111.938 y=211.152 len=8.848 fs=14 "C"
path M13,56.068 L86.704,56.068 L86.704,65.774 L76.704,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=126.772 h=109.118
text x=28 y=70.965 len=28.704 fs=13 "loop"
text x=101.704 y=69.827 len=20.185 fs=11 "[c1]"
path M32,89.774 L98.772,89.774 L98.772,99.48 L88.772,109.48 L32,109.48 L32,89.774
rect x=32 y=89.774 w=82.772 h=61.412
text x=47 y=104.671 len=21.772 fs=13 "opt"
polygon 71.388,139.186,81.388,143.186,71.388,147.186,75.388,143.186
line 48,143.186 -> 77.388,143.186
text x=55 y=137.377 len=11.388 fs=13 "hi"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 159 x 234
> SVG 199 x 234
< line 116.362,44.068 -> 116.362,189.186 dashed
> line 177.313,44.068 -> 177.313,189.186 dashed
< rect x=104.938 y=10 w=22.848 h=33.068
< rect x=104.938 y=189.186 w=22.848 h=33.068
> rect x=13 y=56.068 w=126.772 h=109.118
> rect x=165.889 y=10 w=22.848 h=33.068
> rect x=165.889 y=189.186 w=22.848 h=33.068
> rect x=32 y=89.774 w=82.772 h=61.412
< text x=111.938 y=211.152 fs=14 "C"
< text x=111.938 y=31.966 fs=14 "C"
> text x=172.889 y=211.152 fs=14 "C"
> text x=172.889 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g41h.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
loop c1
opt x
end
A -> B : hi
end
@enduml
--- geometry
SVG 188 x 234
-- A
line 43.473,44.068 -> 43.473,189.186 dashed
-- B
line 78.861,44.068 -> 78.861,189.186 dashed
-- C
line 111.835,44.068 -> 111.835,189.186 dashed
rect x=32 y=10 w=22.946 h=33.068
text x=39 y=31.966 len=8.946 fs=14 "A"
rect x=67.311 y=10 w=23.1 h=33.068
text x=74.311 y=31.966 len=9.1 fs=14 "B"
rect x=100.411 y=10 w=22.848 h=33.068
text x=107.411 y=31.966 len=8.848 fs=14 "C"
rect x=32 y=189.186 w=22.946 h=33.068
text x=39 y=211.152 len=8.946 fs=14 "A"
rect x=67.311 y=189.186 w=23.1 h=33.068
text x=74.311 y=211.152 len=9.1 fs=14 "B"
rect x=100.411 y=189.186 w=22.848 h=33.068
text x=107.411 y=211.152 len=8.848 fs=14 "C"
path M13,56.068 L86.704,56.068 L86.704,65.774 L76.704,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=155.86 h=109.118
text x=28 y=70.965 len=28.704 fs=13 "loop"
text x=101.704 y=69.827 len=20.185 fs=11 "[c1]"
path M32,89.774 L98.772,89.774 L98.772,99.48 L88.772,109.48 L32,109.48 L32,89.774
rect x=32 y=89.774 w=111.86 h=29.706
text x=47 y=104.671 len=21.772 fs=13 "opt"
text x=113.772 y=103.533 len=14.088 fs=11 "[x]"
polygon 66.861,153.186,76.861,157.186,66.861,161.186,70.861,157.186
line 43.473,157.186 -> 72.861,157.186
text x=50.473 y=151.377 len=11.388 fs=13 "hi"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 188 x 234
> SVG 195 x 234
< line 111.835,44.068 -> 111.835,189.186 dashed
> line 172.786,44.068 -> 172.786,189.186 dashed
< rect x=100.411 y=10 w=22.848 h=33.068
< rect x=100.411 y=189.186 w=22.848 h=33.068
> rect x=13 y=56.068 w=155.86 h=109.118
> rect x=161.362 y=10 w=22.848 h=33.068
> rect x=161.362 y=189.186 w=22.848 h=33.068
> rect x=32 y=89.774 w=111.86 h=29.706
< text x=107.411 y=211.152 fs=14 "C"
< text x=107.411 y=31.966 fs=14 "C"
> text x=168.362 y=211.152 fs=14 "C"
> text x=168.362 y=31.966 fs=14 "C"
```

burl-ff's G1g and G1h (2026-10-05), same jar. A bare `else` has no
text, so its tile is 2 + 4 under 1.2026.8 (g41i: the lifelines end at
115.774; 1.2026.3, whose else is 12 taller, at 127.774). And a note
reaching left of the next column's head counts against a group's push
only if it comes before the group's last tile: `rnote over C` before
a nested `loop` puts C at 151.521 (g41j), and after it the loop pushes
from C's head alone (g41k, where the outer group touches C and pushes
nothing). 1.2026.3 moves none of these columns.

That note rule is 1.2026.8's and is gone in 1.2026.10 (added
2026-11-17, plan 1354 slice M2). It worked through the `marginBefore`
baked into the push, and 1.2026.10 pushes the lifeline (*1.2026.10
pushes the lifeline, not `posA`*, §8.12): g41j's shape draws C at
130.704, and `spec/render_groups_spec.cr` holds both shapes at
1.2026.10's numbers.

```
$ oracle.sh svg < g41i.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
alt x
else
end
@enduml
--- geometry
SVG 139 x 172
-- A
line 24.473,44.068 -> 24.473,127.774 dashed
-- B
line 57.496,44.068 -> 57.496,127.774 dashed
-- C
line 90.47,44.068 -> 90.47,127.774 dashed
rect x=13 y=10 w=22.946 h=33.068
text x=20 y=31.966 len=8.946 fs=14 "A"
rect x=45.946 y=10 w=23.1 h=33.068
text x=52.946 y=31.966 len=9.1 fs=14 "B"
rect x=79.046 y=10 w=22.848 h=33.068
text x=86.046 y=31.966 len=8.848 fs=14 "C"
rect x=13 y=127.774 w=22.946 h=33.068
text x=20 y=149.74 len=8.946 fs=14 "A"
rect x=45.946 y=127.774 w=23.1 h=33.068
text x=52.946 y=149.74 len=9.1 fs=14 "B"
rect x=79.046 y=127.774 w=22.848 h=33.068
text x=86.046 y=149.74 len=8.848 fs=14 "C"
path M13,56.068 L74.559,56.068 L74.559,65.774 L64.559,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=106.647 h=47.706
text x=28 y=70.965 len=16.559 fs=13 "alt"
text x=89.559 y=69.827 len=14.088 fs=11 "[x]"
line 13,96.774 -> 119.647,96.774 dashed
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> SVG 139 x 160
< SVG 139 x 172
> line 13,86.774 -> 119.647,86.774 dashed
< line 13,96.774 -> 119.647,96.774 dashed
> line 24.473,44.068 -> 24.473,115.774 dashed
< line 24.473,44.068 -> 24.473,127.774 dashed
> line 57.496,44.068 -> 57.496,115.774 dashed
< line 57.496,44.068 -> 57.496,127.774 dashed
> line 90.47,44.068 -> 90.47,115.774 dashed
< line 90.47,44.068 -> 90.47,127.774 dashed
> rect x=13 y=115.774 w=22.946 h=33.068
< rect x=13 y=127.774 w=22.946 h=33.068
> rect x=13 y=56.068 w=106.647 h=35.706
> rect x=13 y=56.068 w=106.647 h=35.706
< rect x=13 y=56.068 w=106.647 h=47.706
> rect x=45.946 y=115.774 w=23.1 h=33.068
< rect x=45.946 y=127.774 w=23.1 h=33.068
> rect x=79.046 y=115.774 w=22.848 h=33.068
< rect x=79.046 y=127.774 w=22.848 h=33.068
> text x=20 y=137.74 fs=14 "A"
< text x=20 y=149.74 fs=14 "A"
> text x=52.946 y=137.74 fs=14 "B"
< text x=52.946 y=149.74 fs=14 "B"
> text x=86.046 y=137.74 fs=14 "C"
< text x=86.046 y=149.74 fs=14 "C"
```

```
$ oracle.sh svg < g41j.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
alt c1
rnote over C : rect
loop
B -> A : m
end
end
@enduml
--- geometry
SVG 173 x 269
-- A
line 48,44.068 -> 48,224.892 dashed
-- B
line 84.155,44.068 -> 84.155,224.892 dashed
-- C
line 117.129,44.068 -> 117.129,224.892 dashed
rect x=36.527 y=10 w=22.946 h=33.068
text x=43.527 y=31.966 len=8.946 fs=14 "A"
rect x=72.605 y=10 w=23.1 h=33.068
text x=79.605 y=31.966 len=9.1 fs=14 "B"
rect x=105.705 y=10 w=22.848 h=33.068
text x=112.705 y=31.966 len=8.848 fs=14 "C"
rect x=36.527 y=224.892 w=22.946 h=33.068
text x=43.527 y=246.858 len=8.946 fs=14 "A"
rect x=72.605 y=224.892 w=23.1 h=33.068
text x=79.605 y=246.858 len=9.1 fs=14 "B"
rect x=105.705 y=224.892 w=22.848 h=33.068
text x=112.705 y=246.858 len=8.848 fs=14 "C"
path M13,56.068 L74.559,56.068 L74.559,65.774 L64.559,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=140.946 h=144.824
text x=28 y=70.965 len=16.559 fs=13 "alt"
text x=89.559 y=69.827 len=20.185 fs=11 "[c1]"
rect x=101.312 y=90.774 w=31 h=25
text x=105.312 y=108.671 len=23.634 fs=13 "rect"
path M32,125.48 L105.704,125.48 L105.704,135.186 L95.704,145.186 L32,145.186 L32,125.48
rect x=32 y=125.48 w=89.704 h=61.412
text x=47 y=140.377 len=28.704 fs=13 "loop"
polygon 59,174.892,49,178.892,59,182.892,55,178.892
line 53,178.892 -> 83.155,178.892
text x=65 y=173.083 len=12.155 fs=13 "m"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 173 x 269
> SVG 208 x 269
< line 117.129,44.068 -> 117.129,224.892 dashed
> line 151.521,44.068 -> 151.521,224.892 dashed
< rect x=101.312 y=90.774 w=31 h=25
< rect x=105.705 y=10 w=22.848 h=33.068
< rect x=105.705 y=224.892 w=22.848 h=33.068
< rect x=13 y=56.068 w=140.946 h=144.824
> rect x=13 y=56.068 w=175.338 h=144.824
> rect x=13 y=56.068 w=175.338 h=144.824
> rect x=135.704 y=90.774 w=31 h=25
> rect x=140.097 y=10 w=22.848 h=33.068
> rect x=140.097 y=224.892 w=22.848 h=33.068
> rect x=32 y=125.48 w=89.704 h=61.412
< text x=105.312 y=108.671 fs=13 "rect"
< text x=112.705 y=246.858 fs=14 "C"
< text x=112.705 y=31.966 fs=14 "C"
> text x=139.704 y=108.671 fs=13 "rect"
> text x=147.097 y=246.858 fs=14 "C"
> text x=147.097 y=31.966 fs=14 "C"
```

```
$ oracle.sh svg < g41k.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
alt c1
loop
note right of B : n2
end
rnote over C : rect
end
@enduml
--- geometry
SVG 173 x 275
-- A
line 21.473,44.068 -> 21.473,230.892 dashed
-- B
line 54.496,44.068 -> 54.496,230.892 dashed
-- C
line 87.47,44.068 -> 87.47,230.892 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=76.046 y=10 w=22.848 h=33.068
text x=83.046 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=230.892 w=22.946 h=33.068
text x=17 y=252.858 len=8.946 fs=14 "A"
rect x=42.946 y=230.892 w=23.1 h=33.068
text x=49.946 y=252.858 len=9.1 fs=14 "B"
rect x=76.046 y=230.892 w=22.848 h=33.068
text x=83.046 y=252.858 len=8.848 fs=14 "C"
path M19.496,56.068 L81.055,56.068 L81.055,65.774 L71.055,75.774 L19.496,75.774 L19.496,56.068
rect x=19.496 y=56.068 w=133.704 h=150.824
text x=34.496 y=70.965 len=16.559 fs=13 "alt"
text x=96.055 y=69.827 len=20.185 fs=11 "[c1]"
path M38.496,89.774 L112.2,89.774 L112.2,99.48 L102.2,109.48 L38.496,109.48 L38.496,89.774
rect x=38.496 y=89.774 w=89.704 h=67.412
text x=53.496 y=104.671 len=28.704 fs=13 "loop"
path M59.496,124.48 L59.496,151.48 L95.496,151.48 L95.496,134.48 L85.496,124.48 L59.496,124.48
path M85.496,124.48 L85.496,134.48 L95.496,134.48 L85.496,124.48
text x=65.496 y=143.377 len=15.47 fs=13 "n2"
rect x=71.653 y=176.186 w=31 h=25
text x=75.653 y=194.083 len=23.634 fs=13 "rect"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 173 x 275
> SVG 222 x 275
> line 165.601,44.068 -> 165.601,230.892 dashed
< line 54.496,44.068 -> 54.496,230.892 dashed
> line 71.473,44.068 -> 71.473,230.892 dashed
< line 87.47,44.068 -> 87.47,230.892 dashed
> path M102.473,124.48 L102.473,134.48 L112.473,134.48 L102.473,124.48
< path M19.496,56.068 L81.055,56.068 L81.055,65.774 L71.055,75.774 L19.496,75.774 L19.496,56.068
> path M36.473,56.068 L98.032,56.068 L98.032,65.774 L88.032,75.774 L36.473,75.774 L36.473,56.068
< path M38.496,89.774 L112.2,89.774 L112.2,99.48 L102.2,109.48 L38.496,109.48 L38.496,89.774
> path M55.473,89.774 L129.177,89.774 L129.177,99.48 L119.177,109.48 L55.473,109.48 L55.473,89.774
< path M59.496,124.48 L59.496,151.48 L95.496,151.48 L95.496,134.48 L85.496,124.48 L59.496,124.48
> path M76.473,124.48 L76.473,151.48 L112.473,151.48 L112.473,134.48 L102.473,124.48 L76.473,124.48
< path M85.496,124.48 L85.496,134.48 L95.496,134.48 L85.496,124.48
> rect x=149.784 y=176.186 w=31 h=25
> rect x=154.177 y=10 w=22.848 h=33.068
> rect x=154.177 y=230.892 w=22.848 h=33.068
< rect x=19.496 y=56.068 w=133.704 h=150.824
> rect x=36.473 y=56.068 w=165.945 h=150.824
> rect x=36.473 y=56.068 w=165.945 h=150.824
< rect x=38.496 y=89.774 w=89.704 h=67.412
< rect x=42.946 y=10 w=23.1 h=33.068
< rect x=42.946 y=230.892 w=23.1 h=33.068
> rect x=55.473 y=89.774 w=89.704 h=67.412
> rect x=55.473 y=89.774 w=89.704 h=67.412
> rect x=59.923 y=10 w=23.1 h=33.068
> rect x=59.923 y=230.892 w=23.1 h=33.068
< rect x=71.653 y=176.186 w=31 h=25
< rect x=76.046 y=10 w=22.848 h=33.068
< rect x=76.046 y=230.892 w=22.848 h=33.068
> text x=113.032 y=69.827 fs=11 "[c1]"
> text x=153.784 y=194.083 fs=13 "rect"
> text x=161.177 y=252.858 fs=14 "C"
> text x=161.177 y=31.966 fs=14 "C"
< text x=34.496 y=70.965 fs=13 "alt"
< text x=49.946 y=252.858 fs=14 "B"
< text x=49.946 y=31.966 fs=14 "B"
> text x=51.473 y=70.965 fs=13 "alt"
< text x=53.496 y=104.671 fs=13 "loop"
< text x=65.496 y=143.377 fs=13 "n2"
> text x=66.923 y=252.858 fs=14 "B"
> text x=66.923 y=31.966 fs=14 "B"
> text x=70.473 y=104.671 fs=13 "loop"
< text x=75.653 y=194.083 fs=13 "rect"
> text x=82.473 y=143.377 fs=13 "n2"
< text x=83.046 y=252.858 fs=14 "C"
< text x=83.046 y=31.966 fs=14 "C"
< text x=96.055 y=69.827 fs=11 "[c1]"
```

### T42. An unclosed group is closed at the end of the diagram

```
$ oracle.sh svg < u01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
alt open
A -> B : y
@enduml
--- geometry
SVG 161 x 218
line 29,44.068 -> 29,173.186 dashed
line 62.023,44.068 -> 62.023,173.186 dashed
polygon 50.023,71.774,60.023,75.774,50.023,79.774,54.023,75.774
line 29,75.774 -> 56.023,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L74.559,87.774 L74.559,97.48 L64.559,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=128.281 h=61.412
text x=28 y=102.671 len=16.559 fs=13 "alt"
text x=89.559 y=101.533 len=35.722 fs=11 "[open]"
polygon 50.023,137.186,60.023,141.186,50.023,145.186,54.023,141.186
line 29,141.186 -> 56.023,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=87.774 w=128.281 h=61.412
```

### T43. A divider, short and long

```
$ oracle.sh svg < d01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
== sep ==
A -> B : y
@enduml
--- geometry
SVG 85 x 216
line 21.473,44.068 -> 21.473,171.186 dashed
line 54.496,44.068 -> 54.496,171.186 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
rect x=10 y=105.627 w=64.153 h=3
line 10,105.627 -> 74.153,105.627
line 10,108.627 -> 74.153,108.627
rect x=22 y=93.774 w=40.153 h=25.706
text x=28 y=111.671 len=22.773 fs=13 "sep"
polygon 42.496,149.186,52.496,153.186,42.496,157.186,46.496,153.186
line 21.473,153.186 -> 48.496,153.186
text x=28.473 y=147.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < d06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
== a very very long divider text here ==
A -> B : y
@enduml
--- geometry
SVG 274 x 216
line 21.473,44.068 -> 21.473,171.186 dashed
line 54.496,44.068 -> 54.496,171.186 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
rect x=10 y=105.627 w=253.111 h=3
line 10,105.627 -> 263.111,105.627
line 10,108.627 -> 263.111,108.627
rect x=22 y=93.774 w=229.111 h=25.706
text x=28 y=111.671 len=211.731 fs=13 "a very very long divider text here"
polygon 42.496,149.186,52.496,153.186,42.496,157.186,46.496,153.186
line 21.473,153.186 -> 48.496,153.186
text x=28.473 y=147.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T44. A delay, bare and labelled

```
$ oracle.sh svg < d02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
...
A -> B : y
@enduml
--- geometry
SVG 77 x 198
line 21.473,44.068 -> 21.473,83.774 dashed
line 21.473,83.774 -> 21.473,111.774 dashed
line 21.473,111.774 -> 21.473,153.48 dashed
line 54.496,44.068 -> 54.496,83.774 dashed
line 54.496,83.774 -> 54.496,111.774 dashed
line 54.496,111.774 -> 54.496,153.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 42.496,131.48,52.496,135.48,42.496,139.48,46.496,135.48
line 21.473,135.48 -> 48.496,135.48
text x=28.473 y=129.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < d03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
...later...
A -> B : y
@enduml
--- geometry
SVG 77 x 213
line 21.473,44.068 -> 21.473,83.774 dashed
line 21.473,83.774 -> 21.473,126.756 dashed
line 21.473,126.756 -> 21.473,168.462 dashed
line 54.496,44.068 -> 54.496,83.774 dashed
line 54.496,83.774 -> 54.496,126.756 dashed
line 54.496,126.756 -> 54.496,168.462 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
text x=26.121 y=109.533 len=23.727 fs=11 "later"
polygon 42.496,146.462,52.496,150.462,42.496,154.462,46.496,150.462
line 21.473,150.462 -> 48.496,150.462
text x=28.473 y=144.653 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T45. A gap, default and explicit

```
$ oracle.sh svg < d04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
|||
A -> B : y
@enduml
--- geometry
SVG 77 x 195
line 21.473,44.068 -> 21.473,150.48 dashed
line 54.496,44.068 -> 54.496,150.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 42.496,128.48,52.496,132.48,42.496,136.48,46.496,132.48
line 21.473,132.48 -> 48.496,132.48
text x=28.473 y=126.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < d05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
||45||
A -> B : y
@enduml
--- geometry
SVG 77 x 215
line 21.473,44.068 -> 21.473,170.48 dashed
line 54.496,44.068 -> 54.496,170.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 42.496,148.48,52.496,152.48,42.496,156.48,46.496,152.48
line 21.473,152.48 -> 48.496,152.48
text x=28.473 y=146.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T46. `newpage`

```
$ oracle.sh svg < d07.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
newpage
A -> B : y
@enduml
--- geometry
SVG 77 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 77 x 170
< line 21.473,44.068 -> 21.473,125.48 dashed
> SVG 77 x 149
> line 10,93.774 -> 66.046,93.774 dashed
> line 21.473,44.068 -> 21.473,105.774 dashed
< line 54.496,44.068 -> 54.496,125.48 dashed
> line 54.496,44.068 -> 54.496,105.774 dashed
< rect x=10 y=125.48 w=22.946 h=33.068
> rect x=10 y=104.774 w=22.946 h=33.068
< rect x=42.946 y=125.48 w=23.1 h=33.068
< text x=17 y=147.446 fs=14 "A"
> rect x=42.946 y=104.774 w=23.1 h=33.068
> text x=17 y=126.74 fs=14 "A"
< text x=49.946 y=147.446 fs=14 "B"
> text x=49.946 y=126.74 fs=14 "B"
```

### T47. `hide footbox`

```
$ oracle.sh svg < d08.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
hide footbox
@enduml
--- geometry
SVG 77 x 104
line 21.473,44.068 -> 21.473,93.774 dashed
line 54.496,44.068 -> 54.496,93.774 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T48. `create` and `**`: the head is drawn in the message row

```
$ oracle.sh svg < e01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
create C
A -> C : new
A -> C : y
@enduml
--- geometry
SVG 109 x 204
line 21.473,44.068 -> 21.473,159.548 dashed
line 54.496,44.068 -> 54.496,159.548 dashed
line 87.47,83.774 -> 87.47,159.548 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 64.046,103.48,74.046,107.48,64.046,111.48,68.046,107.48
line 21.473,107.48 -> 70.046,107.48
text x=28.473 y=101.671 len=25.584 fs=13 "new"
polygon 75.47,137.548,85.47,141.548,75.47,145.548,79.47,141.548
line 21.473,141.548 -> 81.47,141.548
text x=28.473 y=135.739 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < e05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
A -> C ** : new
@enduml
--- geometry
SVG 109 x 172
line 21.473,44.068 -> 21.473,127.842 dashed
line 54.496,44.068 -> 54.496,127.842 dashed
line 87.47,83.774 -> 87.47,127.842 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 64.046,103.48,74.046,107.48,64.046,111.48,68.046,107.48
line 21.473,107.48 -> 70.046,107.48
text x=28.473 y=101.671 len=25.584 fs=13 "new"
--- 1.2026.8: same geometry
```

### T49. `destroy` and `!!`: the cross sits on an arrow

```
$ oracle.sh svg < e02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
destroy B
@enduml
--- geometry
SVG 77 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 54.496,44.068 -> 54.496,93.774 dashed
line 45.496,66.774 -> 63.496,84.774
line 45.496,84.774 -> 63.496,66.774
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 54.496,44.068 -> 54.496,93.774 dashed
> line 54.496,44.068 -> 54.496,83.774 dashed
```

```
$ oracle.sh svg < e03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
B -> A : y
destroy B
A -> A : z
@enduml
--- geometry
SVG 94 x 215
line 21.473,44.068 -> 21.473,170.186 dashed
line 71.473,44.068 -> 71.473,170.186 dashed
line 62.473,98.48 -> 80.473,116.48
line 62.473,116.48 -> 80.473,98.48
polygon 59.473,71.774,69.473,75.774,59.473,79.774,63.473,75.774
line 21.473,75.774 -> 65.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 70.473,107.48
text x=38.473 y=101.671 len=6.63 fs=13 "y"
line 21.473,139.186 -> 63.473,139.186
line 63.473,139.186 -> 63.473,152.186
line 22.473,152.186 -> 63.473,152.186
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
text x=28.473 y=133.377 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 71.473,44.068 -> 71.473,170.186 dashed
> line 71.473,44.068 -> 71.473,115.48 dashed
```

```
$ oracle.sh svg < e04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
A -> B !! : bye
@enduml
--- geometry
SVG 89 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 67.43,44.068 -> 67.43,125.48 dashed
line 58.43,98.48 -> 76.43,116.48
line 58.43,116.48 -> 76.43,98.48
polygon 55.43,71.774,65.43,75.774,55.43,79.774,59.43,75.774
line 21.473,75.774 -> 61.43,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 55.43,103.48,65.43,107.48,55.43,111.48,59.43,107.48
line 21.473,107.48 -> 61.43,107.48
text x=28.473 y=101.671 len=21.957 fs=13 "bye"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 67.43,44.068 -> 67.43,125.48 dashed
> line 67.43,44.068 -> 67.43,115.48 dashed
```

### T50. `destroy` right after `++` draws neither bar nor cross

```
$ oracle.sh svg < q04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
destroy B
@enduml
--- geometry
SVG 79 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 57.35,44.068 -> 57.35,93.774 dashed
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 57.35,44.068 -> 57.35,93.774 dashed
> line 57.35,44.068 -> 57.35,83.774 dashed
```

### T51. Found and lost messages

```
$ oracle.sh svg < x01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
[-> A : in
@enduml
--- geometry
SVG 100 x 138
line 45.388,44.068 -> 45.388,93.774 dashed
line 78.411,44.068 -> 78.411,93.774 dashed
polygon 33.388,71.774,43.388,75.774,33.388,79.774,37.388,75.774
line 10,75.774 -> 39.388,75.774
text x=17 y=69.965 len=11.388 fs=13 "in"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < x02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->] : out
@enduml
--- geometry
SVG 77 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 54.496,44.068 -> 54.496,93.774 dashed
polygon 54.065,71.774,64.065,75.774,54.065,79.774,58.065,75.774
line 21.473,75.774 -> 60.065,75.774
text x=28.473 y=69.965 len=20.592 fs=13 "out"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < x03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
B ->] : out
[-> A : in
@enduml
--- geometry
SVG 134 x 170
line 45.388,44.068 -> 45.388,125.48 dashed
line 78.411,44.068 -> 78.411,125.48 dashed
polygon 111.003,71.774,121.003,75.774,111.003,79.774,115.003,75.774
line 78.411,75.774 -> 117.003,75.774
text x=85.411 y=69.965 len=20.592 fs=13 "out"
polygon 33.388,103.48,43.388,107.48,33.388,111.48,37.388,107.48
line 10,107.48 -> 39.388,107.48
text x=17 y=101.671 len=11.388 fs=13 "in"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < x04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
[<- A : back
A <-] : back2
@enduml
--- geometry
SVG 133 x 170
line 62.47,44.068 -> 62.47,125.48 dashed
line 95.493,44.068 -> 95.493,125.48 dashed
polygon 21,71.774,11,75.774,21,79.774,17,75.774
line 15,75.774 -> 61.47,75.774
text x=27 y=69.965 len=28.47 fs=13 "back"
polygon 73.47,103.48,63.47,107.48,73.47,111.48,69.47,107.48
line 67.47,107.48 -> 121.376,107.48
text x=79.47 y=101.671 len=35.906 fs=13 "back2"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < x05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
[-> A : a much much longer label here
@enduml
--- geometry
SVG 280 x 138
line 224.463,44.068 -> 224.463,93.774 dashed
line 257.486,44.068 -> 257.486,93.774 dashed
polygon 212.463,71.774,222.463,75.774,212.463,79.774,216.463,75.774
line 10,75.774 -> 218.463,75.774
text x=17 y=69.965 len=190.463 fs=13 "a much much longer label here"
--- 1.2026.8: same geometry
```

### T52. `maxMessageSize`: wrapping is by pixels, at word boundaries

```
$ oracle.sh svg < k01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam maxMessageSize 60
A -> B : a much much longer label here
@enduml
--- geometry
SVG 113 x 209
line 21.473,44.068 -> 21.473,164.598 dashed
line 90.609,44.068 -> 90.609,164.598 dashed
polygon 78.609,142.598,88.609,146.598,78.609,150.598,82.609,146.598
line 21.473,146.598 -> 84.609,146.598
text x=28.473 y=69.965 len=7.293 fs=13 "a"
text x=35.766 y=69.965 len=3.38 fs=13 "&#160;"
text x=39.146 y=69.965 len=34.463 fs=13 "much"
text x=28.473 y=87.671 len=34.463 fs=13 "much"
text x=28.473 y=105.377 len=39.949 fs=13 "longer"
text x=28.473 y=123.083 len=29.328 fs=13 "label"
text x=28.473 y=140.789 len=28.067 fs=13 "here"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< text x=35.766 y=69.965 fs=13 "&#160;"
> text x=35.766 y=69.965 fs=13 " "
```

```
$ oracle.sh svg < k02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam maxMessageSize 10
A -> B : a much much longer label here
@enduml
--- geometry
SVG 107 x 227
line 21.473,44.068 -> 21.473,182.304 dashed
line 85.422,44.068 -> 85.422,182.304 dashed
polygon 73.422,160.304,83.422,164.304,73.422,168.304,77.422,164.304
line 21.473,164.304 -> 79.422,164.304
text x=28.473 y=69.965 len=7.293 fs=13 "a"
text x=28.473 y=87.671 len=34.463 fs=13 "much"
text x=28.473 y=105.377 len=34.463 fs=13 "much"
text x=28.473 y=123.083 len=39.949 fs=13 "longer"
text x=28.473 y=140.789 len=29.328 fs=13 "label"
text x=28.473 y=158.495 len=28.067 fs=13 "here"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < k03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam maxMessageSize 60
A -> B : averyveryverylongsingleword
@enduml
--- geometry
SVG 248 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 225.562,44.068 -> 225.562,93.774 dashed
polygon 213.562,71.774,223.562,75.774,213.562,79.774,217.562,75.774
line 21.473,75.774 -> 219.562,75.774
text x=28.473 y=69.965 len=180.089 fs=13 "averyveryverylongsingleword"
--- 1.2026.8: same geometry
```

### T53. `sequenceMessageAlign`: left (default), center, right, direction

```
$ oracle.sh svg < k12.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> C : x
C -> A : y
@enduml
--- geometry
SVG 109 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
line 87.47,44.068 -> 87.47,125.48 dashed
polygon 75.47,71.774,85.47,75.774,75.47,79.774,79.47,75.774
line 21.473,75.774 -> 81.47,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 86.47,107.48
text x=38.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < k04.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam sequenceMessageAlign center
participant A
participant B
participant C
A -> C : x
C -> A : y
@enduml
--- geometry
SVG 109 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
line 87.47,44.068 -> 87.47,125.48 dashed
polygon 75.47,71.774,85.47,75.774,75.47,79.774,79.47,75.774
line 21.473,75.774 -> 81.47,75.774
text x=51.033 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 86.47,107.48
text x=51.156 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < k05.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam sequenceMessageAlign right
participant A
participant B
participant C
A -> C : x
C -> A : y
@enduml
--- geometry
SVG 109 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
line 87.47,44.068 -> 87.47,125.48 dashed
polygon 75.47,71.774,85.47,75.774,75.47,79.774,79.47,75.774
line 21.473,75.774 -> 81.47,75.774
text x=63.593 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 86.47,107.48
text x=73.84 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < k06.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam sequenceMessageAlign direction
participant A
participant B
participant C
A -> C : x
C -> A : y
@enduml
--- geometry
SVG 109 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
line 87.47,44.068 -> 87.47,125.48 dashed
polygon 75.47,71.774,85.47,75.774,75.47,79.774,79.47,75.774
line 21.473,75.774 -> 81.47,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 86.47,107.48
text x=73.84 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T54. `responseMessageBelowArrow`: only for an arrow written right-to-left

```
$ oracle.sh svg < k07.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam responseMessageBelowArrow true
A -> B : x
B --> A : y
B -> A : z
@enduml
--- geometry
SVG 77 x 202
line 21.473,44.068 -> 21.473,157.186 dashed
line 54.496,44.068 -> 54.496,157.186 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 53.496,107.48 dashed
text x=38.473 y=101.671 len=6.63 fs=13 "y"
polygon 32.473,135.186,22.473,139.186,32.473,143.186,28.473,139.186
line 26.473,139.186 -> 53.496,139.186
text x=38.473 y=133.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < k13.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam responseMessageBelowArrow true
A -> B : x
A <-- B : y
@enduml
--- geometry
SVG 77 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,83.774,22.473,87.774,32.473,91.774,28.473,87.774
line 26.473,87.774 -> 53.496,87.774 dashed
text x=38.473 y=102.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

```
$ oracle.sh svg < k14.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
A <-- B : y
@enduml
--- geometry
SVG 77 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 54.496,44.068 -> 54.496,125.48 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 53.496,107.48 dashed
text x=38.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T55. `skinparam ParticipantPadding` is ignored with a warning banner

```
$ oracle.sh svg < k08.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam ParticipantPadding 30
A -> B : x
@enduml
--- geometry
SVG 392 x 160
rect x=8 y=8 w=371.231 h=16.641
text x=15 y=18.641 len=361.231 fs=10 "Please&#160;use&#160;CSS&#160;style&#160;instead&#160;of&#160;skinparam&#160;ParticipantPadding"
line 21.473,65.709 -> 21.473,115.415 dashed
line 54.496,65.709 -> 54.496,115.415 dashed
polygon 42.496,93.415,52.496,97.415,42.496,101.415,46.496,97.415
line 21.473,97.415 -> 48.496,97.415
text x=28.473 y=91.606 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< rect x=8 y=8 w=371.231 h=16.641
< text x=15 y=18.641 fs=10 "Please&#160;use&#160;CSS&#160;style&#160;instead&#160;of&#160;skinparam&#160;ParticipantPadding"
< text x=17 y=137.381 fs=14 "A"
> rect x=8 y=8 w=371.23 h=16.641
> text x=15 y=18.641 fs=10 "Please use CSS style instead of skinparam ParticipantPadding"
> text x=17 y=137.38 fs=14 "A"
< text x=49.946 y=137.381 fs=14 "B"
> text x=49.946 y=137.38 fs=14 "B"
```

### T56. `box`, with and without `BoxPadding`

```
$ oracle.sh svg < k10.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
box "one"
participant A
end box
box "two"
participant B
end box
A -> B : x
@enduml
--- geometry
SVG 132 x 171
rect x=16 y=11 w=48.45 h=145.548
text x=28 y=24.897 len=24.45 fs=13 "one"
rect x=76.45 y=11 w=47.995 h=145.548
text x=88.45 y=24.897 len=23.995 fs=13 "two"
line 40.225,66.774 -> 40.225,116.48 dashed
line 100.447,66.774 -> 100.447,116.48 dashed
rect x=28.752 y=32.706 w=22.946 h=33.068
text x=35.752 y=54.672 len=8.946 fs=14 "A"
rect x=88.897 y=32.706 w=23.1 h=33.068
text x=95.897 y=54.672 len=9.1 fs=14 "B"
rect x=28.752 y=116.48 w=22.946 h=33.068
text x=35.752 y=138.446 len=8.946 fs=14 "A"
rect x=88.897 y=116.48 w=23.1 h=33.068
text x=95.897 y=138.446 len=9.1 fs=14 "B"
polygon 88.447,94.48,98.447,98.48,88.447,102.48,92.447,98.48
line 40.225,98.48 -> 94.447,98.48
text x=47.225 y=92.671 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 132 x 171
> SVG 141 x 171
```

```
$ oracle.sh svg < k09.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
skinparam BoxPadding 30
box "one"
participant A
end box
box "two"
participant B
end box
A -> B : x
@enduml
--- geometry
SVG 222 x 171
rect x=46 y=11 w=48.45 h=145.548
text x=58 y=24.897 len=24.45 fs=13 "one"
rect x=166.45 y=11 w=47.995 h=145.548
text x=178.45 y=24.897 len=23.995 fs=13 "two"
line 70.225,66.774 -> 70.225,116.48 dashed
line 190.447,66.774 -> 190.447,116.48 dashed
rect x=58.752 y=32.706 w=22.946 h=33.068
text x=65.752 y=54.672 len=8.946 fs=14 "A"
rect x=178.897 y=32.706 w=23.1 h=33.068
text x=185.897 y=54.672 len=9.1 fs=14 "B"
rect x=58.752 y=116.48 w=22.946 h=33.068
text x=65.752 y=138.446 len=8.946 fs=14 "A"
rect x=178.897 y=116.48 w=23.1 h=33.068
text x=185.897 y=138.446 len=9.1 fs=14 "B"
polygon 178.447,94.48,188.447,98.48,178.447,102.48,182.447,98.48
line 70.225,98.48 -> 184.447,98.48
text x=77.225 y=92.671 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 222 x 171
> SVG 231 x 171
```

```
$ oracle.sh svg < u03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
box "one"
participant A
participant B
end box
participant C
A -> C : x
@enduml
--- geometry
SVG 129 x 171
rect x=16 y=11 w=64.046 h=145.548
text x=35.798 y=24.897 len=24.45 fs=13 "one"
line 31.473,66.774 -> 31.473,116.48 dashed
line 64.496,66.774 -> 64.496,116.48 dashed
line 107.47,66.774 -> 107.47,116.48 dashed
rect x=20 y=32.706 w=22.946 h=33.068
text x=27 y=54.672 len=8.946 fs=14 "A"
rect x=52.946 y=32.706 w=23.1 h=33.068
text x=59.946 y=54.672 len=9.1 fs=14 "B"
rect x=96.046 y=32.706 w=22.848 h=33.068
text x=103.046 y=54.672 len=8.848 fs=14 "C"
rect x=20 y=116.48 w=22.946 h=33.068
text x=27 y=138.446 len=8.946 fs=14 "A"
rect x=52.946 y=116.48 w=23.1 h=33.068
text x=59.946 y=138.446 len=9.1 fs=14 "B"
rect x=96.046 y=116.48 w=22.848 h=33.068
text x=103.046 y=138.446 len=8.848 fs=14 "C"
polygon 95.47,94.48,105.47,98.48,95.47,102.48,99.47,98.48
line 31.473,98.48 -> 101.47,98.48
text x=38.473 y=92.671 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T57. `autonumber` widens the label by the number

```
$ oracle.sh svg < k11.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
autonumber
A -> B : x
A -> B : y
@enduml
--- geometry
SVG 86 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 64.192,44.068 -> 64.192,125.48 dashed
polygon 52.192,71.774,62.192,75.774,52.192,79.774,56.192,75.774
line 21.473,75.774 -> 58.192,75.774
text x=28.473 y=69.965 len=7.842 fs=13 "1"
text x=40.315 y=69.965 len=6.877 fs=13 "x"
polygon 52.192,103.48,62.192,107.48,52.192,111.48,56.192,107.48
line 21.473,107.48 -> 58.192,107.48
text x=28.473 y=101.671 len=7.842 fs=13 "2"
text x=40.315 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T58. A `&` parallel message shares the row

```
$ oracle.sh svg < q01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : x
& A -> C : y
@enduml
--- geometry
SVG 109 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 54.496,44.068 -> 54.496,93.774 dashed
line 87.47,44.068 -> 87.47,93.774 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 75.47,71.774,85.47,75.774,75.47,79.774,79.47,75.774
line 21.473,75.774 -> 81.47,75.774
text x=28.473 y=69.965 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T59. `ref over`

```
$ oracle.sh svg < q02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant A
participant B
ref over A, B : see other
A -> B : x
@enduml
--- geometry
SVG 88 x 187
line 21.473,44.068 -> 21.473,142.824 dashed
line 65.842,44.068 -> 65.842,142.824 dashed
rect x=12 y=52.068 w=63.392 h=44.05
path M12,52.068 L75,52.068 L75,61.068 L65,71.068 L12,71.068 L12,52.068
text x=25 y=67.965 len=18.392 fs=13 "ref"
text x=17.128 y=87.896 len=53.136 fs=12 "see other"
polygon 53.842,120.824,63.842,124.824,53.842,128.824,57.842,124.824
line 21.473,124.824 -> 59.842,124.824
text x=28.473 y=119.015 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

### T60. A delay splits an activation bar

```
$ oracle.sh svg < q03.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
...
B -> A -- : y
@enduml
--- geometry
SVG 79 x 198
line 21.473,44.068 -> 21.473,83.774 dashed
line 21.473,83.774 -> 21.473,111.774 dashed
line 21.473,111.774 -> 21.473,153.48 dashed
line 57.35,44.068 -> 57.35,83.774 dashed
line 57.35,83.774 -> 57.35,111.774 dashed
line 57.35,111.774 -> 57.35,153.48 dashed
rect x=52.35 y=75.774 w=10 h=8
line 52.35,75.774 -> 52.35,83.774
line 62.35,75.774 -> 62.35,83.774
line 52.35,75.774 -> 62.35,75.774
rect x=52.35 y=111.774 w=10 h=23.706
line 52.35,111.774 -> 52.35,135.48
line 62.35,111.774 -> 62.35,135.48
line 52.35,135.48 -> 62.35,135.48
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,131.48,22.473,135.48,32.473,139.48,28.473,135.48
line 26.473,135.48 -> 51.35,135.48
text x=38.473 y=129.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

### T61. A display name is not an id: a second column

```
$ oracle.sh svg < u02.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
participant "Long Name" as L
"Long Name" -> Bob : x
@enduml
--- geometry
SVG 261 x 138
line 55.094,44.068 -> 55.094,93.774 dashed
line 155.281,44.068 -> 155.281,93.774 dashed
line 230.465,44.068 -> 230.465,93.774 dashed
rect x=10 y=10 w=90.188 h=33.068
text x=17 y=31.966 len=76.188 fs=14 "Long Name"
rect x=110.188 y=10 w=90.188 h=33.068
text x=117.188 y=31.966 len=76.188 fs=14 "Long Name"
rect x=210.375 y=10 w=40.18 h=33.068
text x=217.375 y=31.966 len=26.18 fs=14 "Bob"
rect x=10 y=93.774 w=90.188 h=33.068
text x=17 y=115.74 len=76.188 fs=14 "Long Name"
rect x=110.188 y=93.774 w=90.188 h=33.068
text x=117.188 y=115.74 len=76.188 fs=14 "Long Name"
rect x=210.375 y=93.774 w=40.18 h=33.068
text x=217.375 y=115.74 len=26.18 fs=14 "Bob"
polygon 218.465,71.774,228.465,75.774,218.465,79.774,222.465,75.774
line 155.281,75.774 -> 224.465,75.774
text x=162.281 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 155.281,44.068 -> 155.281,93.774 dashed
< line 155.281,75.774 -> 224.465,75.774
> line 155.282,44.068 -> 155.282,93.774 dashed
> line 155.282,75.774 -> 224.465,75.774
< text x=162.281 y=69.965 fs=13 "x"
> text x=162.282 y=69.965 fs=13 "x"
```

### T62. The classic engine (1.2026.3, no pragma) on nine of the probes above

```
$ oracle.sh svg < cl_m01.puml   # 1.2026.3, exit 0
@startuml
A -> B : x
@enduml
--- geometry
SVG 72 x 130
line 16,39.068 -> 16,90.774 dashed
line 48.946,39.068 -> 48.946,90.774 dashed
polygon 37.496,68.774,47.496,72.774,37.496,76.774,41.496,72.774
line 16.473,72.774 -> 43.496,72.774
text x=23.473 y=66.965 len=6.877 fs=13 "x"
```

```
$ oracle.sh svg < cl_m06.puml   # 1.2026.3, exit 0
@startuml
A -> B
A -> B
@enduml
--- geometry
SVG 72 x 127
line 16,39.068 -> 16,87.068 dashed
line 48.946,39.068 -> 48.946,87.068 dashed
polygon 37.496,51.068,47.496,55.068,37.496,59.068,41.496,55.068
line 16.473,55.068 -> 43.496,55.068
polygon 37.496,65.068,47.496,69.068,37.496,73.068,41.496,69.068
line 16.473,69.068 -> 43.496,69.068
```

```
$ oracle.sh svg < cl_c01.puml   # 1.2026.3, exit 0
@startuml
participant A
participant B
participant C
@enduml
--- geometry
SVG 104 x 99
line 16,39.068 -> 16,59.068 dashed
line 48.946,39.068 -> 48.946,59.068 dashed
line 82.046,39.068 -> 82.046,59.068 dashed
```

```
$ oracle.sh svg < cl_a01.puml   # 1.2026.3, exit 0
@startuml
A -> B : x
activate B
B -> A : y
deactivate B
@enduml
--- geometry
SVG 74 x 162
rect x=47.103 y=72.774 w=10 h=31.706
line 16,39.068 -> 16,122.48 dashed
line 51.553,39.068 -> 51.553,122.48 dashed
rect x=47.103 y=72.774 w=10 h=31.706
polygon 35.103,68.774,45.103,72.774,35.103,76.774,39.103,72.774
line 16.473,72.774 -> 41.103,72.774
text x=23.473 y=66.965 len=6.877 fs=13 "x"
polygon 27.473,100.48,17.473,104.48,27.473,108.48,23.473,104.48
line 21.473,104.48 -> 51.103,104.48
text x=33.473 y=98.671 len=6.63 fs=13 "y"
```

```
$ oracle.sh svg < cl_g01.puml   # 1.2026.3, exit 0
@startuml
A -> B : x
alt ok
A -> B : y
end
@enduml
--- geometry
SVG 128 x 196
rect x=10 y=87.774 w=102.701 h=51.412
line 31,39.068 -> 31,156.186 dashed
line 63.946,39.068 -> 63.946,156.186 dashed
polygon 52.496,68.774,62.496,72.774,52.496,76.774,56.496,72.774
line 31.473,72.774 -> 58.496,72.774
text x=38.473 y=66.965 len=6.877 fs=13 "x"
path M10,87.774 L71.559,87.774 L71.559,97.48 L61.559,107.48 L10,107.48 L10,87.774
rect x=10 y=87.774 w=102.701 h=51.412
text x=25 y=102.671 len=16.559 fs=13 "alt"
text x=86.559 y=101.533 len=21.142 fs=11 "[ok]"
polygon 52.496,127.186,62.496,131.186,52.496,135.186,56.496,131.186
line 31.473,131.186 -> 58.496,131.186
text x=38.473 y=125.377 len=6.63 fs=13 "y"
```

```
$ oracle.sh svg < cl_n04.puml   # 1.2026.3, exit 0
@startuml
A -> B : x
note over A, B : n
@enduml
--- geometry
SVG 72 x 168
line 16,39.068 -> 16,128.48 dashed
line 48.946,39.068 -> 48.946,128.48 dashed
polygon 37.496,68.774,47.496,72.774,37.496,76.774,41.496,72.774
line 16.473,72.774 -> 43.496,72.774
text x=23.473 y=66.965 len=6.877 fs=13 "x"
path M7,85.774 L7,112.774 L58,112.774 L58,95.774 L48,85.774 L7,85.774
path M48,85.774 L48,95.774 L58,95.774 L48,85.774
text x=24.006 y=104.671 len=8.034 fs=13 "n"
```

```
$ oracle.sh svg < cl_e01.puml   # 1.2026.3, exit 0
@startuml
A -> B : x
create C
A -> C : new
A -> C : y
@enduml
--- geometry
SVG 104 x 206
line 16,39.068 -> 16,166.548 dashed
line 48.946,39.068 -> 48.946,166.548 dashed
line 82.046,112.808 -> 82.046,166.548 dashed
polygon 37.496,68.774,47.496,72.774,37.496,76.774,41.496,72.774
line 16.473,72.774 -> 43.496,72.774
text x=23.473 y=66.965 len=6.877 fs=13 "x"
polygon 59.046,100.48,69.046,104.48,59.046,108.48,63.046,104.48
line 16.473,104.48 -> 65.046,104.48
text x=23.473 y=98.671 len=25.584 fs=13 "new"
polygon 70.47,144.548,80.47,148.548,70.47,152.548,74.47,148.548
line 16.473,148.548 -> 76.47,148.548
text x=23.473 y=142.739 len=6.63 fs=13 "y"
```

```
$ oracle.sh svg < n06c.puml   # 1.2026.3, exit 0
@startuml
A -> B : x
note right of A : a much much wider note text
@enduml
--- geometry
SVG 231 x 168
line 16,39.068 -> 16,128.48 dashed
line 48.946,39.068 -> 48.946,128.48 dashed
polygon 37.496,68.774,47.496,72.774,37.496,76.774,41.496,72.774
line 16.473,72.774 -> 43.496,72.774
text x=23.473 y=66.965 len=6.877 fs=13 "x"
path M21,85.774 L21,112.774 L220,112.774 L220,95.774 L210,85.774 L21,85.774
path M210,85.774 L210,95.774 L220,95.774 L210,85.774
text x=27 y=104.671 len=178.906 fs=13 "a much much wider note text"
```

```
$ oracle.sh svg < n07c.puml   # 1.2026.3, exit 0
@startuml
A -> B : x
note left of B : a much much wider note text
@enduml
--- geometry
SVG 232 x 168
line 176,39.068 -> 176,128.48 dashed
line 208.946,39.068 -> 208.946,128.48 dashed
polygon 197.496,68.774,207.496,72.774,197.496,76.774,201.496,72.774
line 176.473,72.774 -> 203.496,72.774
text x=183.473 y=66.965 len=6.877 fs=13 "x"
path M5,85.774 L5,112.774 L204,112.774 L204,95.774 L194,85.774 L5,85.774
path M194,85.774 L194,95.774 L204,95.774 L194,85.774
text x=11 y=104.671 len=178.906 fs=13 "a much much wider note text"
```

### T63. An unbalanced `deactivate`

```
$ oracle.sh svg < v01.puml   # 1.2026.3, exit 0
@startuml
!pragma teoz true
A -> B : x
deactivate B
@enduml
--- geometry
SVG 77 x 138
line 21.473,44.068 -> 21.473,93.774 dashed
line 54.496,44.068 -> 54.496,93.774 dashed
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

Attached to a message that involves `B`, a `deactivate` of a
never-activated `B` is accepted and draws nothing: the depth clamps at 0
(`LiveBoxes.java:123-124`). Before any message it is an error:

```
$ oracle.sh check < v02.puml   # 1.2026.3 and 1.2026.8 alike
@startuml
!pragma teoz true
deactivate B
A -> B : x
@enduml
--- stderr, last line
You cannot deactivate here (Assumed diagram type: sequence)
--- exit status 200 (oracle.sh's own `echo exit` never runs: the script is `set -e`)
```

The message is `SequenceDiagram.java:383-386`.

### Reducer

The filter every transcript went through (`geom.pl`):

```perl
#!/usr/bin/env perl
# Print the geometry of an oracle SVG, one primitive per line, in document order.
use strict; use warnings;
local $/; my $s = <STDIN>;
$s =~ s/<\?plantuml-src.*?\?>//s;
my ($w,$h) = $s =~ /viewBox="0 0 (\S+) (\S+)"/; print "SVG $w x $h\n";
sub r { my $v=shift; return $v unless defined $v && $v =~ /^-?[\d.]+$/; my $x = sprintf("%.3f",$v); $x =~ s/\.?0+$//; $x }
while ($s =~ /<(rect|line|polygon|polyline|path|ellipse|text|title)\b([^>]*?)\/?>(?:([^<]*)<\/\1>)?/g) {
  my ($t,$a,$body)=($1,$2,$3); my %a; while ($a =~ /([\w:-]+)="([^"]*)"/g) { $a{$1}=$2 }
  next if $t eq 'rect' && ($a{'fill-opacity'}//'') =~ /^0/ ; # invisible lifeline hit boxes
  my $dash = (($a{style}//'') =~ /dasharray/) ? ' dashed' : '';
  if ($t eq 'rect') { printf "rect x=%s y=%s w=%s h=%s%s\n", map(r($a{$_}), qw(x y width height)), $dash }
  elsif ($t eq 'line') { printf "line %s,%s -> %s,%s%s\n", map(r($a{$_}), qw(x1 y1 x2 y2)), $dash }
  elsif ($t eq 'polygon' || $t eq 'polyline') { my $p=$a{points}; $p =~ s/(-?\d+\.\d+)/r($1)/ge; print "$t $p\n" }
  elsif ($t eq 'path') { my $d=$a{d}; $d =~ s/(-?\d+\.\d+)/r($1)/ge; print "path $d$dash\n" }
  elsif ($t eq 'ellipse') { printf "ellipse cx=%s cy=%s rx=%s ry=%s\n", map(r($a{$_}), qw(cx cy rx ry)) }
  elsif ($t eq 'text') { printf "text x=%s y=%s len=%s fs=%s \"%s\"\n", r($a{x}), r($a{y}), r($a{textLength}//""), $a{"font-size"}//"", $body//"" }
  elsif ($t eq 'title') { print "-- $body\n" }
}
```

**T64-T71 went through a variant of this reducer**, which drops the `-- <title>` lines and appends `w=2 #A80036` to a destroy cross's strokes (T69); their geometry is otherwise the same. T72 on went through the reducer above (burl-3a, 2026-10-05).

T64-T69 were measured 2026-10-04 by burl-3a for plan 318 slice 3, run directly on the nix 1.2026.3 binary (`/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml -tsvg -pipe`) and on PlantUML 1.2026.8 / `149874a` (`java -jar plantuml-1.2026.8.jar -tsvg -pipe` under the same JDK, `/nix/store/i4y48fdcc99kzw28f9mm4102ji1kx9mx-openjdk-21.0.12+2`), not through `oracle.sh`, and reduced to the geometry lines above. 1.2026.8 omits `textLength` on single-word texts, so text lengths are compared out of the 1.2026.8 diff.

### T64. A bar opened and closed on one message is 13 tall

```
$ plantuml -tsvg -pipe < p1a-pp-deact-same.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
deactivate B
A -> B : z
@enduml
--- geometry
SVG 79 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 57.35,44.068 -> 57.35,125.48 dashed
rect x=52.35 y=75.774 w=10 h=13
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=45.8 y=125.48 w=23.1 h=33.068
text x=52.8 y=147.446 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 45.35,103.48,55.35,107.48,45.35,111.48,49.35,107.48
line 21.473,107.48 -> 51.35,107.48
text x=28.473 y=101.671 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

The `++` and the `deactivate` both attach to message 1, so the bar opens and closes at one y. It is drawn from the arrow (75.774) to 13 below it (88.774), which is the message tile's bottom (83.774) plus 5, not the 5 that A10's same-y rule reads as. On an ordinary message the two readings coincide, since the arrow is always 8 above the tile's bottom.

### T65. `activate` and `deactivate` on the same message: the same 13-tall bar

```
$ plantuml -tsvg -pipe < p1b-act-deact-same.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
activate B
deactivate B
A -> B : z
@enduml
--- geometry
SVG 79 x 170
line 21.473,44.068 -> 21.473,125.48 dashed
line 57.35,44.068 -> 57.35,125.48 dashed
rect x=52.35 y=75.774 w=10 h=13
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=45.8 y=125.48 w=23.1 h=33.068
text x=52.8 y=147.446 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 45.35,103.48,55.35,107.48,45.35,111.48,49.35,107.48
line 21.473,107.48 -> 51.35,107.48
text x=28.473 y=101.671 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

Lines rather than `++`, attached to message 1: identical to T64.

### T66. `++` on a self-message, then `deactivate` on it: a 13-tall bar at the return leg

```
$ plantuml -tsvg -pipe < p1c-self-pp-deact.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
B -> B ++ : s
deactivate B
A -> B : z
@enduml
--- geometry
SVG 120 x 215
line 21.473,44.068 -> 21.473,170.186 dashed
line 54.496,44.068 -> 54.496,170.186 dashed
rect x=49.496 y=120.48 w=10 h=13
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=42.946 y=170.186 w=23.1 h=33.068
text x=49.946 y=192.152 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 54.496,107.48 -> 101.496,107.48
line 101.496,107.48 -> 101.496,120.48
line 60.496,120.48 -> 101.496,120.48
polygon 70.496,116.48,60.496,120.48,70.496,124.48,66.496,120.48
text x=66.496 y=101.671 len=6.227 fs=13 "s"
polygon 42.496,148.186,52.496,152.186,42.496,156.186,46.496,152.186
line 21.473,152.186 -> 48.496,152.186
text x=28.473 y=146.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

A self-message's activation opens at its return leg (120.48, as T17 drew), below its first leg (107.48), which is where the attached `deactivate` lands. The close is above the open, and the bar is drawn 13 tall from the open (`rect x=49.496 y=120.48 w=10 h=13`, to the self tile's bottom + 5), on both versions: the close moves off the open's step, as in T64. The loop is T70's rule with d = 1, its own `++` counted and the `deactivate` not: return leg at 60.496 = C + 6, label at 66.496. *Corrected 2026-10-05:* this note first said no bar is drawn. Compare T64, where the two are equal and the bar is drawn 13 tall, and T50, where a `destroy` at the same y draws neither bar nor cross.

### T67. `activate` attached to a self-message opens the bar at the return leg

```
$ plantuml -tsvg -pipe < p1d-self-then-act.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
B -> B : s
activate B
A -> B : z
deactivate B
@enduml
--- geometry
SVG 122 x 215
line 21.473,44.068 -> 21.473,170.186 dashed
line 56.583,44.068 -> 56.583,170.186 dashed
rect x=51.583 y=120.48 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.033 y=10 w=23.1 h=33.068
text x=52.033 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=45.033 y=170.186 w=23.1 h=33.068
text x=52.033 y=192.152 len=9.1 fs=14 "B"
polygon 44.583,71.774,54.583,75.774,44.583,79.774,48.583,75.774
line 21.473,75.774 -> 50.583,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 56.583,107.48 -> 103.583,107.48
line 103.583,107.48 -> 103.583,120.48
line 62.583,120.48 -> 103.583,120.48
polygon 72.583,116.48,62.583,120.48,72.583,124.48,68.583,120.48
text x=68.583 y=101.671 len=6.227 fs=13 "s"
polygon 39.583,148.186,49.583,152.186,39.583,156.186,43.583,152.186
line 21.473,152.186 -> 45.583,152.186
text x=28.473 y=146.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

The bar starts at the loop's return leg (120.48), 13 below its first leg (107.48), and ends at message 3's arrow (152.186). The same rule as T17's self `++`.

### T68. `++` on the creating message: the head moves 5 left, the bar opens at the arrow

```
$ plantuml -tsvg -pipe < p2-create-pp.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
create C
A -> C ++ : new
C -> A : back
@enduml
--- geometry
SVG 109 x 204
line 21.473,44.068 -> 21.473,159.548 dashed
line 54.496,44.068 -> 54.496,159.548 dashed
line 87.481,83.774 -> 87.481,159.548 dashed
rect x=82.481 y=107.48 w=10 h=52.068
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=159.548 w=22.946 h=33.068
text x=17 y=181.514 len=8.946 fs=14 "A"
rect x=42.946 y=159.548 w=23.1 h=33.068
text x=49.946 y=181.514 len=9.1 fs=14 "B"
rect x=76.057 y=159.548 w=22.848 h=33.068
text x=83.057 y=181.514 len=8.848 fs=14 "C"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
rect x=71.057 y=83.774 w=22.848 h=33.068
text x=78.057 y=105.74 len=8.848 fs=14 "C"
polygon 59.057,103.48,69.057,107.48,59.057,111.48,63.057,107.48
line 21.473,107.48 -> 65.057,107.48
text x=28.473 y=101.671 len=25.584 fs=13 "new"
polygon 32.473,137.548,22.473,141.548,32.473,145.548,28.473,141.548
line 26.473,141.548 -> 81.481,141.548
text x=38.473 y=135.739 len=28.47 fs=13 "back"
--- 1.2026.8: same geometry
```

C's lifeline is at 87.481, and its bar is centred on it from the creating arrow (107.48) to the bottom. The arrow's tip (69.057) stops 2 short of the head's left edge (71.057), as §8.11 says for any create. What `++` changes is the head: it is drawn centred at 82.481, which is the bar's left edge, C − 5, not the lifeline. Its footbox stays centred on the lifeline (76.057..98.905).

### T69. `destroy` of an active participant ends its bar at the destroy's message, under the cross

```
$ plantuml -tsvg -pipe < p3.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> A : y
destroy B
A -> A : z is longer
@enduml
--- geometry
SVG 120 x 215
line 21.473,44.068 -> 21.473,170.186 dashed
line 97.873,44.068 -> 97.873,170.186 dashed
rect x=92.873 y=75.774 w=10 h=31.706
line 88.873,98.48 -> 106.873,116.48 w=2 #A80036
line 88.873,116.48 -> 106.873,98.48 w=2 #A80036
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=86.323 y=10 w=23.1 h=33.068
text x=93.323 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=86.323 y=170.186 w=23.1 h=33.068
text x=93.323 y=192.152 len=9.1 fs=14 "B"
polygon 80.873,71.774,90.873,75.774,80.873,79.774,84.873,75.774
line 21.473,75.774 -> 86.873,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 91.873,107.48
text x=38.473 y=101.671 len=6.63 fs=13 "y"
line 21.473,139.186 -> 63.473,139.186
line 63.473,139.186 -> 63.473,152.186
line 22.473,152.186 -> 63.473,152.186
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
text x=28.473 y=133.377 len=62.4 fs=13 "z is longer"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 97.873,44.068 -> 97.873,170.186 dashed
> line 97.873,44.068 -> 97.873,115.48 dashed
```

The bar runs from message 1's arrow (75.774) to message 2's (107.48), the message the `destroy` attaches to, and the cross is centred on the lifeline at that y (88.873..106.873 by 98.48..116.48). Under 1.2026.8 B's lifeline stops at message 2's tile bottom (115.48), as §8.11 says; 1.2026.3 runs it to the footbox (170.186). The self-message's label is long on purpose: with a short one the lifelines land exactly 50 apart (A at 21.473, B at 71.473, the self-loop's 50-wide minimum setting the gap), and a bar a multiple of 5 from both could belong to either. `OracleGeometry` now attributes a bar to the lifeline whose group it follows in the SVG, so the two cases read the same; this source, which puts B at 97.873, 76.4 from A, predates that.


### T70. A plain self-message at a bar: the loop starts on the bar, and the reach pushes the next column

```
$ plantuml -tsvg -pipe < p-self-plain-at-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B : s
B -> A : y
A -> C : w
@enduml
--- geometry
SVG 134 x 246
line 21.473,44.068 -> 21.473,201.892 dashed
line 57.35,44.068 -> 57.35,201.892 dashed
rect x=52.35 y=75.774 w=10 h=126.118
line 112.35,44.068 -> 112.35,201.892 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=100.926 y=10 w=22.848 h=33.068
text x=107.926 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=201.892 w=22.946 h=33.068
text x=17 y=223.858 len=8.946 fs=14 "A"
rect x=45.8 y=201.892 w=23.1 h=33.068
text x=52.8 y=223.858 len=9.1 fs=14 "B"
rect x=100.926 y=201.892 w=22.848 h=33.068
text x=107.926 y=223.858 len=8.848 fs=14 "C"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 62.35,107.48 -> 104.35,107.48
line 104.35,107.48 -> 104.35,120.48
line 63.35,120.48 -> 104.35,120.48
polygon 73.35,116.48,63.35,120.48,73.35,124.48,69.35,120.48
text x=69.35 y=101.671 len=6.227 fs=13 "s"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
line 26.473,152.186 -> 51.35,152.186
text x=38.473 y=146.377 len=6.63 fs=13 "y"
polygon 100.35,179.892,110.35,183.892,100.35,187.892,104.35,183.892
line 21.473,183.892 -> 106.35,183.892
text x=28.473 y=178.083 len=10.218 fs=13 "w"
--- 1.2026.8: same geometry
```

B's lifeline is at 57.35 and B is at depth 1 at the self-message. The outgoing leg starts on the bar's right edge (62.35 = C + 5), the far leg is 42 beyond it (104.35), the return leg and the head's tip are 1 right of the bar (63.35), and the label is 7 right of it (69.35). That is T21's loop drawn from C + 5 d instead of C, as in T17, T20 and T67. C's lifeline is at 112.35 = 62.35 + 50: the loop's 50-wide reach is measured from C2 = C + 5 maxDepth (§8.2, §8.5), not from the lifeline.

### T71. A `deactivate` attached to a plain self-message: the return leg comes back to the lifeline

```
$ plantuml -tsvg -pipe < p-self-closes-old.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B : s
deactivate B
A -> B : z
@enduml
--- geometry
SVG 123 x 215
line 21.473,44.068 -> 21.473,170.186 dashed
line 57.35,44.068 -> 57.35,170.186 dashed
rect x=52.35 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=45.8 y=170.186 w=23.1 h=33.068
text x=52.8 y=192.152 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 62.35,107.48 -> 104.35,107.48
line 104.35,107.48 -> 104.35,120.48
line 57.35,120.48 -> 104.35,120.48
polygon 67.35,116.48,57.35,120.48,67.35,124.48,63.35,120.48
text x=69.35 y=101.671 len=6.227 fs=13 "s"
polygon 45.35,148.186,55.35,152.186,45.35,156.186,49.35,152.186
line 21.473,152.186 -> 51.35,152.186
text x=28.473 y=146.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

The bar closes at the self-message's first leg (107.48), as A10 says. The loop starts on the bar (62.35 = C + 5), its far leg is at 104.35 and its label at 69.35, but its return leg and tip are at 57.35, which is C itself: not C + 6, as T70's rule gives, nor C + 1, as T21's does. A self-message closing c bars opened before it ends its return leg at C + 5 (d - c) (§8.5; T91, T92, T94, T95 confirm it at depth 2 and for `--` and `return`), and burl draws it so since slice 3b.

### T72. A destroy at depth 2 closes the inner bar, and the cross is centred on it

```
$ plantuml -tsvg -pipe < t72-destroy-depth2.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : a
A -> B ++ : b
A -> B !! : d
@enduml
--- geometry
SVG 81 x 202
-- A
line 21.473,44.068 -> 21.473,157.186 dashed
-- B
line 58.468,44.068 -> 58.468,157.186 dashed
-- 
rect x=53.468 y=75.774 w=10 h=81.412
-- 
rect x=58.468 y=107.48 w=10 h=31.706
line 54.468,130.186 -> 72.468,148.186
line 54.468,148.186 -> 72.468,130.186
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=46.918 y=10 w=23.1 h=33.068
text x=53.918 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=157.186 w=22.946 h=33.068
text x=17 y=179.152 len=8.946 fs=14 "A"
rect x=46.918 y=157.186 w=23.1 h=33.068
text x=53.918 y=179.152 len=9.1 fs=14 "B"
polygon 41.468,71.774,51.468,75.774,41.468,79.774,45.468,75.774
line 21.473,75.774 -> 47.468,75.774
text x=28.473 y=69.965 len=7.293 fs=13 "a"
polygon 46.468,103.48,56.468,107.48,46.468,111.48,50.468,107.48
line 21.473,107.48 -> 52.468,107.48
text x=28.473 y=101.671 len=7.995 fs=13 "b"
polygon 46.468,135.186,56.468,139.186,46.468,143.186,50.468,139.186
line 21.473,139.186 -> 52.468,139.186
text x=28.473 y=133.377 len=7.995 fs=13 "d"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 58.468,44.068 -> 58.468,157.186 dashed
> line 58.468,44.068 -> 58.468,147.186 dashed
```

B is at depth 2 at message 3. The `!!` closes the inner bar at its arrow (107.48 to 139.186) and the cross is centred on that bar, 5 right of the lifeline (63.468 = 58.468 + 5). The outer bar does not close: it runs to the body's bottom (157.186), past 1.2026.8's cut of the lifeline (147.186). Found by burl-ff's fuzz of slice 3, 2026-10-05.

### T73. A bar still open at a destroy runs to the bottom of the body

```
$ plantuml -tsvg -pipe < t73-open-bar-past-cut.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
C -> C ++ : s
A -> C : y
activate C
destroy C
@enduml
--- geometry
SVG 103 x 183
-- C
line 21.424,44.068 -> 21.424,138.48 dashed
-- 
rect x=16.424 y=88.774 w=10 h=49.706
-- A
line 81.424,44.068 -> 81.424,138.48 dashed
rect x=10 y=10 w=22.848 h=33.068
text x=17 y=31.966 len=8.848 fs=14 "C"
rect x=69.951 y=10 w=22.946 h=33.068
text x=76.951 y=31.966 len=8.946 fs=14 "A"
rect x=10 y=138.48 w=22.848 h=33.068
text x=17 y=160.446 len=8.848 fs=14 "C"
rect x=69.951 y=138.48 w=22.946 h=33.068
text x=76.951 y=160.446 len=8.946 fs=14 "A"
line 21.424,75.774 -> 68.424,75.774
line 68.424,75.774 -> 68.424,88.774
line 27.424,88.774 -> 68.424,88.774
polygon 37.424,84.774,27.424,88.774,37.424,92.774,33.424,88.774
text x=33.424 y=69.965 len=6.227 fs=13 "s"
polygon 42.424,116.48,32.424,120.48,42.424,124.48,38.424,120.48
line 36.424,120.48 -> 80.424,120.48
text x=48.424 y=114.671 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 21.424,44.068 -> 21.424,138.48 dashed
> line 21.424,44.068 -> 21.424,128.48 dashed
```

C's self `++` bar (level 1, from the return leg at 88.774) is still open when `activate C` and `destroy C` attach to message 2: the destroy closes the level-2 bar it opened on that message (drawn as T50 draws it, not at all), and the level-1 bar runs on to 138.48, the body's bottom, in both versions, though 1.2026.8 cuts C's lifeline at 128.48.

### T74. A bar opened after a destroy is drawn, and adds nothing to the reach

**The shard refuses this by name: "an activation after a destroy".** Paul ruled it out of scope permanently on 2026-10-12 (quirk 56, CONFORMANCE.md row 56), after this row was written. The measurement below stands as a record of what the oracles draw.

```
$ plantuml -tsvg -pipe < t74-selfpp-after-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> D : y
destroy D
D --> D ++
@enduml
--- geometry
SVG 116 x 165
-- A
line 21.473,44.068 -> 21.473,120.774 dashed
-- D
line 55.056,44.068 -> 55.056,120.774 dashed
-- 
rect x=50.056 y=102.774 w=10 h=18
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=24.22 h=33.068
text x=49.946 y=31.966 len=10.22 fs=14 "D"
rect x=10 y=120.774 w=22.946 h=33.068
text x=17 y=142.74 len=8.946 fs=14 "A"
rect x=42.946 y=120.774 w=24.22 h=33.068
text x=49.946 y=142.74 len=10.22 fs=14 "D"
polygon 43.056,71.774,53.056,75.774,43.056,79.774,47.056,75.774
line 21.473,75.774 -> 49.056,75.774
text x=28.473 y=69.965 len=6.63 fs=13 "y"
line 55.056,89.774 -> 102.056,89.774 dashed
line 102.056,89.774 -> 102.056,102.774 dashed
line 61.056,102.774 -> 102.056,102.774 dashed
polygon 71.056,98.774,61.056,102.774,71.056,106.774,67.056,102.774
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 55.056,44.068 -> 55.056,120.774 dashed
> line 46.056,66.774 -> 64.056,84.774
> line 46.056,84.774 -> 64.056,66.774
> line 55.056,44.068 -> 55.056,83.774 dashed
```

D's self `++` after its destroy opens a bar at the return leg (102.774), drawn 18 tall to the body's bottom. The canvas is 116 = 55.056 + 50 + 10: the loop's reach is measured from C, not C2 = C + 5, as it would be without the destroy (129 for `A -> D : y` / `D --> D ++`). 1.2026.3 draws no cross here at all; 1.2026.8 draws it at message 1's arrow, as T49. The destroy, with no bar open, still counts D's depth down to -1, so the self `++` brings it back only to 0 (`LiveBoxes.getMaxValue`); T108 is the same rule giving reach 5.

### T75. A second destroy of the same participant draws nothing

```
$ plantuml -tsvg -pipe < t75-double-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : y
destroy B
destroy B
@enduml
--- geometry
SVG 77 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed
-- B
line 54.496,44.068 -> 54.496,93.774 dashed
line 45.496,66.774 -> 63.496,84.774
line 45.496,84.774 -> 63.496,66.774
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len=8.946 fs=14 "A"
rect x=42.946 y=93.774 w=23.1 h=33.068
text x=49.946 y=115.74 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 54.496,44.068 -> 54.496,93.774 dashed
> line 54.496,44.068 -> 54.496,83.774 dashed
```

Both `destroy B` lines attach to message 1, and one cross is drawn.

### T76. An activation after a deactivate with nothing active: the versions differ

```
$ plantuml -tsvg -pipe < t76-activate-after-unmatched.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> A : s
deactivate C
activate C
A -> A : t
@enduml
--- geometry
SVG 93 x 196
-- A
line 21.473,44.068 -> 21.473,151.48 dashed
-- C
line 71.473,44.068 -> 71.473,151.48 dashed
-- 
rect x=66.473 y=101.774 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=60.049 y=10 w=22.848 h=33.068
text x=67.049 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=151.48 w=22.946 h=33.068
text x=17 y=173.446 len=8.946 fs=14 "A"
rect x=60.049 y=151.48 w=22.848 h=33.068
text x=67.049 y=173.446 len=8.848 fs=14 "C"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=6.227 fs=13 "s"
line 21.473,120.48 -> 63.473,120.48
line 63.473,120.48 -> 63.473,133.48
line 22.473,133.48 -> 63.473,133.48
polygon 32.473,129.48,22.473,133.48,32.473,137.48,28.473,133.48
text x=28.473 y=114.671 len=4.693 fs=13 "t"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< -- 
< rect x=66.473 y=101.774 w=10 h=49.706
```

`deactivate C` with nothing active draws nothing (T63). The `activate C` after it opens a bar in 1.2026.3 (101.774, at the next tile's top) and none in 1.2026.8. burl draws 1.2026.8's picture (Paul, 2026-10-05, "Follow 1.2026.8"; the rule is T105-T106 and T131-T133; this paragraph said "burl refuses" until 2026-10-11). A self `++` bar after one adds nothing to its column's reach in either (burl-ff's fuzz: `Ab --> Ffff --` / `Ab --> Ab ++` puts Ffff at 75.778, not 80.778).

### T77. Destroys on two messages: two crosses in 1.2026.8, one in 1.2026.3

```
$ plantuml -tsvg -pipe < t77-destroy-twice.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
destroy B
A -> B : y
destroy B
@enduml
--- geometry
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed
-- B
line 54.496,44.068 -> 54.496,125.48 dashed
line 45.496,66.774 -> 63.496,84.774
line 45.496,84.774 -> 63.496,66.774
line 45.496,98.48 -> 63.496,116.48
line 45.496,116.48 -> 63.496,98.48
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48
line 21.473,107.48 -> 48.496,107.48
text x=28.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 54.496,44.068 -> 54.496,125.48 dashed
> line 54.496,44.068 -> 54.496,83.774 dashed
```

The first `destroy B` attaches to message 1, the second to message 2. 1.2026.8 draws a cross at each arrow (75.774 and 107.48) and cuts B's lifeline at the first (83.774); 1.2026.3 draws only the second cross and runs the lifeline to the footbox. burl follows 1.2026.8, as for T49 and T50 (ruling I), so a cross per message a destroy attaches to, and the cut at the first.

### T78. A bar dropped with its destroy still counts toward the reach

```
$ plantuml -tsvg -pipe < t78-t50-bar-counts.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
B -> B : s
A -> B ++ : y
destroy B
@enduml
--- geometry
SVG 123 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 57.103,44.068 -> 57.103,170.186 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=45.553 y=170.186 w=23.1 h=33.068
text x=52.553 y=192.152 len=9.1 fs=14 "B"
polygon 45.103,71.774,55.103,75.774,45.103,79.774,49.103,75.774
line 21.473,75.774 -> 51.103,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 57.103,107.48 -> 99.103,107.48
line 99.103,107.48 -> 99.103,120.48
line 58.103,120.48 -> 99.103,120.48
polygon 68.103,116.48,58.103,120.48,68.103,124.48,64.103,120.48
text x=64.103 y=101.671 len=6.227 fs=13 "s"
polygon 40.103,148.186,50.103,152.186,40.103,156.186,44.103,152.186
line 21.473,152.186 -> 46.103,152.186
text x=28.473 y=146.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 57.103,44.068 -> 57.103,170.186 dashed
> line 57.103,44.068 -> 57.103,160.186 dashed
```

B's bar opened by `A -> B ++ : y` and closed by the `destroy B` on the same message is not drawn, and neither is its cross (T50), but it still counts toward B's maxDepth: the canvas is 123 = 57.103 + 5 + 50 + 10, the self-loop's reach measured from C2 = C + 5, not 118.

### T79. A `&` or `/` note joins the row before it

Measured 2026-10-05 by lane-puml-render4, under 1.2026.3 / 208af3a and
the 1.2026.8 jar, 20 probes (`participant A` to `D` declared, a
reducer's geometry compared at 2 decimals): the versions agree on every
one. Each probe's lines, and what both versions draw:

| probe | lines | drawn |
|---|---|---|
| n1, n4 | `A -> B : m`, `note over A : a`, `& note over C : b` (n4: `/ note`) | both notes in one row after the message, outlines at 88.774; `/` as `&` |
| n3 | `A -> B : m`, `& note over C : n` | the note's outline at 61.921 (27 tall), the arrow at 75.774 |
| n10 | `note over A : a`, `& note over B : b\ntaller` | `a`'s outline at 65.921, `b`'s at 57.068: 8.853 = lh/2 lower |
| n2 | a three-line note, `& note over C : b` | `b`'s outline at 106.48, centred on the taller note's contact |
| n5, n6 | `note over A : <long>`, `& note over B : <long>`; `note right of A`, `& note left of C` | overlapping, neither pushed |
| n7, n12 | `A -> B : m`, `& note over A : shared` / `& note right of B : r` | the note at 61.921, as n3 |
| n8 | `& note over A : first` with nothing before | an ordinary note |
| n9, n13 | three notes `&`-joined; `note over A`, `note over B`, `& note over C` | one row; `c` joins `b`'s row, not `a`'s |
| n11 | `note over A, B : ab`, `& note over C, D : cd` | one row |
| a1, a2 | a note, then `& C -> D : m` (a1 a two-line note, a2 a two-line label) | the arrow on the larger contact (a2: 93.48) |
| b1, b2, b3 | `hnote`, `rnote` | a hexagon's outline at 62.921 in n3's row; a two-line `rnote` pushes the arrow to 78.774 |
| c1 | `A -> B : m`, `note right of B : att`, `& note over D : par` | `par` in `att`'s row |
| d5 | `A -> B : m`, `& C -> D : k`, `& note over A : n` | one row of three |

So a note in a `&` row is a member like a message (§8.14): its contact
is half its tile's height, whatever its shape (a folded note's is
`(n·lh + 20) / 2`, its outline 5 below the tile's top). The x push of
`PlayingSpace.java:163-293` (1.2026.8) skips any pair whose member has
no participant to anchor it (`findAnchorLivingSpace` returns null for a
note), so notes are never pushed. A `&` note after a divider, a delay, a
ref or a group (d1-d4) differs between the versions, and is refused.

### T80. A `&` group: chained on the member before it, and pushed clear in x (1.2026.8)

Measured 2026-10-05 by lane-puml-render4. The versions differ for every
`&` group (1.2026.3 has no push and wraps the row in a `TileParallel`),
so this is 1.2026.8's geometry, under ruling I. Read from
v1.2026.8's `PlayingSpace.java:163-293`, `GroupingTile.java:140-230,
984-990`, `YGauge.java:118-150` and `RealMin.java`, then probed (the
jar, `participant A` to `D` declared; frames, columns and canvas read
off its SVG):

| probe | lines | 1.2026.8 |
|---|---|---|
| g1 | `alt x` / `A -> B : m` / `end`, `& alt y` / `C -> D : n` / `end` | frames at x 13 (106.647 wide) and 131.647: 12 = 9 + 3 apart; C at 147.647 (98.129 unpushed); both frames at y 56.068 |
| g10 | g1 with the two groups swapped | the same picture: the member further right is pushed, whichever came first |
| g8 | g1 with a 244.135-wide first frame | the second at 269.135 |
| g2, g14, g17 | `A -> B : m`, `& alt y` / `C -> D : n` / `end` (g17: a four-line label) | the frame at the row's top + 4; the arrow at its own contact; the row as tall as the taller (g14: `after` at 155.186) |
| g16 | g1 with a second message in the second group | the row as tall as the taller group (`after` at 186.892) |
| g13 | `A -> B : m`, `& group g` / `end` | an empty group: not pushed, at the row's top |
| g20 | `A -> B : m\nm2\nm3`, `& C -> D : k`, `& alt y` / `E -> F : n` / `end` | the frame at y 91.48: the top of `k`'s tile, 35.412 below the row's, + 4 |
| g3, g15 | `alt y` / `C -> D : n` / `end`, `& A -> B : m` | the row ends with the message (126.48), so g15's next message is drawn at 107.48, inside the frame's height |
| g5, g7 | `& alt` over columns another member uses (`A -> B` then `B -> C`) | the push moves the shared column, and the earlier frame keeps the width it had before it (RealMax caches its first read): g7's frame ends at 177.908 and its column is at 186.908 |
| g12, g18 | two members anchored on the same column | not pushed: the frames overlap |
| g6 | `& alt` inside a group | not pushed (the push is the top level's only) |
| g9 | `note over A : a`, `& alt y` / ... | not pushed (a note has no anchor) |
| g11 | `& alt y` with nothing before | an ordinary group |

So, in a `&` row: a group starts at the top of the member before it
(`firstY = currentY.getMin()`), the row as tall as its tallest member.
Of two members, the one whose anchor column (a message's first
participant, a group's first child's) is further right is pushed until
its `getMinX` reaches the other's `getMaxX`: a group's frame less 3 and
plus 9 (`EXTERNAL_MARGINX1`, `EXTERNAL_MARGINX2`), a message's two
ends. burl draws g1, g2, g8, g10, g13, g14, g16, g17 and g20 as
1.2026.8 does, to three decimals, and refuses the rest by name: a
member after a group (g3, g15: the next row overlaps the group), members
sharing a column (g5, g7, g12, g18), a `&` group inside a group (g6),
and a group after a note (g9).

### T81. A `/` note merges with the note before it; `/` is not `&` (burl-ff's N1-N3)

Measured 2026-10-05 by lane-puml-render4 against burl-ff's 389 note
sources and both versions, after burl-ff's probe of `c0659598`. Read
from `SequenceDiagram.addNote` (both versions): `/` (`tryMerge`) merges
the note with the event just before it **only if that is a note** (or
notes), into one `Notes` event drawn by `NotesTile`; after anything
else, a `/` note is an ordinary note on its own row. `&` is
`goParallel`, a different flag (T79).

| case | 1.2026.3 and 1.2026.8 |
|---|---|
| `C -> D : a longer label`, `/ note left of D : a wider note` | the note on its own row (y 88.8), not the message's (N1) |
| `note over A : a`, `/ note over C : b\ntaller` | both outlines from one top; the tile as tall as the taller |
| `note over D : a much wider over note`, `/ note over B, C : two` | D's note pushed until it starts where the `B, C` note ends (`NotesTile.addConstraints`: of two members, the one whose first participant is further right) (N2) |
| a note over two columns in a `/` row | its preferred width, centred between them (43, not the 46 it stretches to alone: burl-ff's note-331) |
| `A -> B : m`, `& note over C : a`, `/ note over D : b` | `a` leaves the `&` row: the `Notes` it merges into is never parallel |
| `/` members whose first participants are one column (`/ note over A, B : two`, `/ note over A`, ...) | 1.2026.3 stops with "Infinite Loop?" (its push has no equal-centre skip; 1.2026.8's has): **refused** (N3, coordinator's call) |

burl draws the first five as both versions do and refuses by name: `/`
members on one column (all 57 of burl-ff's crashing sources), a member
over two columns right of another (its push moves both columns,
`RealMiddle2`), a `/` across, a note with both `&` and `/`, and a `&`
member after `/` notes (a contact of half the height drew 22 of them
wrong). Of the 389: 285 drawn, equal to both versions; 47 refused; none
equal to neither (203 at `c0659598`).

**Correction to T79 (2026-10-05):** T79 said "`&` and `/` notes draw
identically (n1 = n4)" and drew `/` as `&`. That holds only for its
probe, a `/` note after a note of the same height. It is wrong after a
message (N1) and wherever the heights or columns differ.

### T82. A self-message in a group; a `&` row read before it settles (burl-ff's G1, G2)

Measured 2026-10-05 by lane-puml-render4 against burl-ff's 302 group
sources and 1.2026.8 (ruling I; the versions differ on every one).

**G1.** A self-message in a group counts by what it draws
(`getDrawnMinX`/`getDrawnMaxX` and `stableMinX`/`stableMaxX`,
`GroupingTile.java` at v1.2026.8): from its lifeline to the further of
the loop's far leg (42) and the label's end (7 + its width). That edge
sizes the frame, and the next column (25 out) and the previous one (25
in) clear it, as a note's does. `loop 2` / `A -> A : wider label text`
/ `end`: the frame 132.951 wide from x 13, B at 166.501; `loop 2` / `B
<- B : wider label text` / `end`: the loop's left edge 25 right of A. It
predates `&` (`b6ed81f6`), and `&` rows inherited it.

**G2.** 1.2026.8 reads a `&` row's left member's `getMaxX` once, when
the push is first applied, and that `RealMax` caches the value. Its
solver applies every force once per pass in the order it was added
(boxes, spacing, the tiles with a group's children first, the `&`
pushes last), so if the member's columns have not reached their final
place by then, the cached width is short: `opt` / `A -> B : m` / `D ->
B` / `end` / `& loop 2` / `F -> E` draws the opt frame 131.53 wide
(134.66 alone) and pushes by that. burl replays that first pass
(`XSolver#first_read`) and refuses a row whose left group would be read
short, or whose left message would be read short where its push binds.
The replay is not Java's: its push moves the right member's first
column by the shortfall, not each child to an absolute bound, so it
can overshoot, and so burl refuses on any difference.

Of the 302: 215 drawn, equal to 1.2026.8; 87 refused; none equal to
neither (202 at `c0659598`). The cost is 22 that matched 1.2026.8 at
`c0659598` and are now refused, for want of an exact replay.
### T83. An unlabelled return is an unlabelled message's row

```
$ plantuml -tsvg -pipe < r3-nolabel.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
return
A -> B : z
@enduml
--- geometry
SVG 79 x 184
-- A
line 21.473,44.068 -> 21.473,139.48 dashed
-- B
line 57.35,44.068 -> 57.35,139.48 dashed
-- 
rect x=52.35 y=75.774 w=10 h=14
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=139.48 w=22.946 h=33.068
text x=17 y=161.446 len=8.946 fs=14 "A"
rect x=45.8 y=139.48 w=23.1 h=33.068
text x=52.8 y=161.446 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,85.774,22.473,89.774,32.473,93.774,28.473,89.774
line 26.473,89.774 -> 51.35,89.774 dashed
polygon 45.35,117.48,55.35,121.48,45.35,125.48,49.35,121.48
line 21.473,121.48 -> 51.35,121.48
text x=28.473 y=115.671 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

The `return` closes B's bar at its own arrow (89.774), 14 below message 1's (75.774): the row of an unlabelled message, A5's lh + 14 with lh 0. Message 2 is 31.706 further down.

### T84. A return with no bar to close

```
$ plantuml -tsvg -pipe < r4-nobar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
return y
@enduml
--- geometry
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed
-- B
line 54.496,44.068 -> 54.496,125.48 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 53.496,107.48 dashed
text x=38.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

Nothing is active, so the return answers the previous message (04's RETURN with an empty stack) and closes nothing. Its dotted arrow is drawn anyway, back from B to A, in a row of its own: the canvas is 170 tall, not the 138 of `A -> B : x` alone.

### T85. Nested returns close the inner bar first

```
$ plantuml -tsvg -pipe < r2-nested.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> C ++ : y
return z
return w
@enduml
--- geometry
SVG 123 x 233
-- A
line 21.473,44.068 -> 21.473,188.892 dashed
-- B
line 60.691,44.068 -> 60.691,188.892 dashed
-- 
rect x=55.691 y=75.774 w=10 h=95.118
-- C
line 100.801,44.068 -> 100.801,188.892 dashed
-- 
rect x=95.801 y=107.48 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=49.141 y=10 w=23.1 h=33.068
text x=56.141 y=31.966 len=9.1 fs=14 "B"
rect x=89.377 y=10 w=22.848 h=33.068
text x=96.377 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=188.892 w=22.946 h=33.068
text x=17 y=210.858 len=8.946 fs=14 "A"
rect x=49.141 y=188.892 w=23.1 h=33.068
text x=56.141 y=210.858 len=9.1 fs=14 "B"
rect x=89.377 y=188.892 w=22.848 h=33.068
text x=96.377 y=210.858 len=8.848 fs=14 "C"
polygon 43.691,71.774,53.691,75.774,43.691,79.774,47.691,75.774
line 21.473,75.774 -> 49.691,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 83.801,103.48,93.801,107.48,83.801,111.48,87.801,107.48
line 65.691,107.48 -> 89.801,107.48
text x=72.691 y=101.671 len=6.63 fs=13 "y"
polygon 76.691,135.186,66.691,139.186,76.691,143.186,72.691,139.186
line 70.691,139.186 -> 94.801,139.186 dashed
text x=82.691 y=133.377 len=6.11 fs=13 "z"
polygon 32.473,166.892,22.473,170.892,32.473,174.892,28.473,170.892
line 26.473,170.892 -> 54.691,170.892 dashed
text x=38.473 y=165.083 len=10.218 fs=13 "w"
--- 1.2026.8: same geometry
```

`return z` answers `B -> C ++` and is drawn as `C --> B`; `return w` answers `A -> B ++` and is drawn as `B --> A`. Every coordinate is T16's, whose replies are written `C --> B -- : z` and `B --> A -- : w`.

### T86. A return to a caller on the left of the returner's column

```
$ plantuml -tsvg -pipe < r1-leftcaller.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
B -> A ++ : x
return y
@enduml
--- geometry
SVG 79 x 170
-- B
line 21.55,44.068 -> 21.55,125.48 dashed
-- A
line 57.427,44.068 -> 57.427,125.48 dashed
-- 
rect x=52.427 y=75.774 w=10 h=31.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len=9.1 fs=14 "B"
rect x=45.954 y=10 w=22.946 h=33.068
text x=52.954 y=31.966 len=8.946 fs=14 "A"
rect x=10 y=125.48 w=23.1 h=33.068
text x=17 y=147.446 len=9.1 fs=14 "B"
rect x=45.954 y=125.48 w=22.946 h=33.068
text x=52.954 y=147.446 len=8.946 fs=14 "A"
polygon 40.427,71.774,50.427,75.774,40.427,79.774,44.427,75.774
line 21.55,75.774 -> 46.427,75.774
text x=28.55 y=69.965 len=6.877 fs=13 "x"
polygon 32.55,103.48,22.55,107.48,32.55,111.48,28.55,107.48
line 26.55,107.48 -> 51.427,107.48 dashed
text x=38.55 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

`B -> A ++` puts B first and A second. `return y` is drawn as `A --> B`, right to left: from A's bar's left edge (52.427 = C_A - 5), one pixel longer at that end (51.427), to the tip at 22.55, as any leftward message ends.

### T87. A return answering a return goes back the other way

```
$ plantuml -tsvg -pipe < r10-return-of-return.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
return y
return z
@enduml
--- geometry
SVG 77 x 202
-- A
line 21.473,44.068 -> 21.473,157.186 dashed
-- B
line 54.496,44.068 -> 54.496,157.186 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=157.186 w=22.946 h=33.068
text x=17 y=179.152 len=8.946 fs=14 "A"
rect x=42.946 y=157.186 w=23.1 h=33.068
text x=49.946 y=179.152 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 53.496,107.48 dashed
text x=38.473 y=101.671 len=6.63 fs=13 "y"
polygon 42.496,135.186,52.496,139.186,42.496,143.186,46.496,139.186
line 21.473,139.186 -> 48.496,139.186 dashed
text x=28.473 y=133.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

The first `return` answers `A -> B : x` (nothing is active) and is drawn B to A. The second answers that return and is drawn A to B, 21.473 to the tip at 52.496.

### T88. A destroy with no message to attach to: an 18-tall row in 1.2026.8, nothing in 1.2026.3

```
$ plantuml -tsvg -pipe < d2a-free-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
A -> A : y
destroy B
@enduml
--- geometry
SVG 94 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- B
line 71.473,44.068 -> 71.473,138.48 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len=8.946 fs=14 "A"
rect x=59.923 y=138.48 w=23.1 h=33.068
text x=66.923 y=160.446 len=9.1 fs=14 "B"
polygon 59.473,71.774,69.473,75.774,59.473,79.774,63.473,75.774
line 21.473,75.774 -> 65.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 21.473,107.48 -> 63.473,107.48
line 63.473,107.48 -> 63.473,120.48
line 22.473,120.48 -> 63.473,120.48
polygon 32.473,116.48,22.473,120.48,32.473,124.48,28.473,120.48
text x=28.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 94 x 183
> SVG 94 x 201
< line 21.473,44.068 -> 21.473,138.48 dashed
> line 21.473,44.068 -> 21.473,156.48 dashed
> line 62.473,128.48 -> 80.473,146.48
> line 62.473,146.48 -> 80.473,128.48
< line 71.473,44.068 -> 71.473,138.48 dashed
> line 71.473,44.068 -> 71.473,128.48 dashed
< rect x=10 y=138.48 w=22.946 h=33.068
> rect x=10 y=156.48 w=22.946 h=33.068
< rect x=59.923 y=138.48 w=23.1 h=33.068
< text x=17 y=160.446 fs=14 "A"
> rect x=59.923 y=156.48 w=23.1 h=33.068
> text x=17 y=178.446 fs=14 "A"
< text x=66.923 y=160.446 fs=14 "B"
> text x=66.923 y=178.446 fs=14 "B"
```

`destroy B` follows `A -> A : y`, which does not involve B, so it attaches to nothing. 1.2026.8 draws it as a row 18 tall (128.48 to 146.48): the cross centred on B's lifeline 9 below the row's top, and B's lifeline stopped at that top. Everything after moves down 18. 1.2026.3 draws nothing for it. Paul ruled on 2026-10-05, through a question prompt, that burl follows 1.2026.8.

### T89. A free destroy of an active participant closes its bar at the row

```
$ plantuml -tsvg -pipe < fd1-free-destroy-active.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
A -> A : y
destroy B
@enduml
--- geometry
SVG 94 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- B
line 71.473,44.068 -> 71.473,138.48 dashed
-- 
rect x=66.473 y=75.774 w=10 h=52.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len=8.946 fs=14 "A"
rect x=59.923 y=138.48 w=23.1 h=33.068
text x=66.923 y=160.446 len=9.1 fs=14 "B"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 21.473,107.48 -> 63.473,107.48
line 63.473,107.48 -> 63.473,120.48
line 22.473,120.48 -> 63.473,120.48
polygon 32.473,116.48,22.473,120.48,32.473,124.48,28.473,120.48
text x=28.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 94 x 183
> SVG 94 x 201
< line 21.473,44.068 -> 21.473,138.48 dashed
> line 21.473,44.068 -> 21.473,156.48 dashed
> line 62.473,128.48 -> 80.473,146.48
> line 62.473,146.48 -> 80.473,128.48
< line 71.473,44.068 -> 71.473,138.48 dashed
> line 71.473,44.068 -> 71.473,128.48 dashed
< rect x=10 y=138.48 w=22.946 h=33.068
> rect x=10 y=156.48 w=22.946 h=33.068
< rect x=59.923 y=138.48 w=23.1 h=33.068
> rect x=59.923 y=156.48 w=23.1 h=33.068
< text x=17 y=160.446 fs=14 "A"
> text x=17 y=178.446 fs=14 "A"
< text x=66.923 y=160.446 fs=14 "B"
> text x=66.923 y=178.446 fs=14 "B"
```

B's bar runs from message 1's arrow to the free destroy's row top (128.48) in 1.2026.8, where the lifeline also stops; the cross is on the lifeline, as at depth 1 anywhere.

### T90. A free destroy at depth 2 keeps its cross on the lifeline

```
$ plantuml -tsvg -pipe < fd3-free-destroy-depth2.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
A -> B ++ : w
A -> A : y
destroy B
@enduml
--- geometry
SVG 94 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 71.473,44.068 -> 71.473,170.186 dashed
-- 
rect x=66.473 y=75.774 w=10 h=94.412
-- 
rect x=71.473 y=107.48 w=10 h=52.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len=9.1 fs=14 "B"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 59.473,103.48,69.473,107.48,59.473,111.48,63.473,107.48
line 21.473,107.48 -> 65.473,107.48
text x=28.473 y=101.671 len=10.218 fs=13 "w"
line 21.473,139.186 -> 63.473,139.186
line 63.473,139.186 -> 63.473,152.186
line 22.473,152.186 -> 63.473,152.186
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
text x=28.473 y=133.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 94 x 215
> SVG 94 x 233
< line 21.473,44.068 -> 21.473,170.186 dashed
> line 21.473,44.068 -> 21.473,188.186 dashed
> line 62.473,160.186 -> 80.473,178.186
> line 62.473,178.186 -> 80.473,160.186
< line 71.473,44.068 -> 71.473,170.186 dashed
> line 71.473,44.068 -> 71.473,160.186 dashed
< rect x=10 y=170.186 w=22.946 h=33.068
> rect x=10 y=188.186 w=22.946 h=33.068
< rect x=59.923 y=170.186 w=23.1 h=33.068
< rect x=66.473 y=75.774 w=10 h=94.412
> rect x=59.923 y=188.186 w=23.1 h=33.068
> rect x=66.473 y=75.774 w=10 h=112.412
< text x=17 y=192.152 fs=14 "A"
> text x=17 y=210.152 fs=14 "A"
< text x=66.923 y=192.152 fs=14 "B"
> text x=66.923 y=210.152 fs=14 "B"
```

In 1.2026.8 the inner bar closes at the row's top (160.186), the outer runs to the body's bottom (188.186) as T72's does, but the cross stays centred on the lifeline (71.473), not on the inner bar as an attached destroy's is (T72).

### T91. `--` on a self-message closes an older bar, as T71's deactivate does

```
$ plantuml -tsvg -pipe < s6a-self-inline-dd.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B -- : s
A -> B : z
@enduml
--- geometry
SVG 123 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 57.35,44.068 -> 57.35,170.186 dashed
-- 
rect x=52.35 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=45.8 y=170.186 w=23.1 h=33.068
text x=52.8 y=192.152 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 62.35,107.48 -> 104.35,107.48
line 104.35,107.48 -> 104.35,120.48
line 57.35,120.48 -> 104.35,120.48
polygon 67.35,116.48,57.35,120.48,67.35,124.48,63.35,120.48
text x=69.35 y=101.671 len=6.227 fs=13 "s"
polygon 45.35,148.186,55.35,152.186,45.35,156.186,49.35,152.186
line 21.473,152.186 -> 51.35,152.186
text x=28.473 y=146.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

Geometry identical to T71: the loop starts on the bar (62.35 = C + 5), its far leg is at C + 47, its return leg and tip come back to C (57.35), and the bar closes at the first leg (107.48).

### T92. Closing at depth 2: the return leg lands at the depth after the close

```
$ plantuml -tsvg -pipe < r9-self-deact-2to1.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B ++ : s1
B -> B : s2
deactivate B
B -> A : y
@enduml
--- geometry
SVG 128 x 259
-- A
line 21.473,44.068 -> 21.473,214.892 dashed
-- B
line 57.35,44.068 -> 57.35,214.892 dashed
-- 
rect x=52.35 y=75.774 w=10 h=139.118
-- 
rect x=57.35 y=120.48 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=214.892 w=22.946 h=33.068
text x=17 y=236.858 len=8.946 fs=14 "A"
rect x=45.8 y=214.892 w=23.1 h=33.068
text x=52.8 y=236.858 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 62.35,107.48 -> 109.35,107.48
line 109.35,107.48 -> 109.35,120.48
line 68.35,120.48 -> 109.35,120.48
polygon 78.35,116.48,68.35,120.48,78.35,124.48,74.35,120.48
text x=74.35 y=101.671 len=13.663 fs=13 "s1"
line 67.35,152.186 -> 109.35,152.186
line 109.35,152.186 -> 109.35,165.186
line 62.35,165.186 -> 109.35,165.186
polygon 72.35,161.186,62.35,165.186,72.35,169.186,68.35,165.186
text x=74.35 y=146.377 len=13.663 fs=13 "s2"
polygon 32.473,192.892,22.473,196.892,32.473,200.892,28.473,196.892
line 26.473,196.892 -> 51.35,196.892
text x=38.473 y=191.083 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

`s2` is at depth 2 and closes the inner bar. Its loop starts at C + 10 (67.35), its far leg is at C + 52 and its label at C + 17, as T17's rule gives with d = 2, but its return leg and tip are at C + 5 (62.35): C + 5 (d - c) with one bar closed, not C + 5 d + 1. The inner bar ends at the first leg (152.186).

### T93. `!!` on a self-message: the cross on the return leg

```
$ plantuml -tsvg -pipe < s6b-self-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
B -> B !! : s
@enduml
--- geometry
SVG 115 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- B
line 54.496,44.068 -> 54.496,138.48 dashed
line 45.496,111.48 -> 63.496,129.48
line 45.496,129.48 -> 63.496,111.48
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len=8.946 fs=14 "A"
rect x=42.946 y=138.48 w=23.1 h=33.068
text x=49.946 y=160.446 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 54.496,107.48 -> 96.496,107.48
line 96.496,107.48 -> 96.496,120.48
line 55.496,120.48 -> 96.496,120.48
polygon 65.496,116.48,55.496,120.48,65.496,124.48,61.496,120.48
text x=61.496 y=101.671 len=6.227 fs=13 "s"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 54.496,44.068 -> 54.496,138.48 dashed
> line 54.496,44.068 -> 54.496,128.48 dashed
```

At depth 0 the loop is T21's. The cross is centred on B's lifeline at the return leg (120.48, 111.48 to 129.48), and under 1.2026.8 B's lifeline stops at the self-message tile's bottom (128.48), as T49's at a message's.

### T94. A self-return closes its bar on the loop

```
$ plantuml -tsvg -pipe < r5-self.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> A ++ : s
return r
@enduml
--- geometry
SVG 87 x 196
-- A
line 21.473,44.068 -> 21.473,151.48 dashed
-- 
rect x=16.473 y=88.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=10 y=151.48 w=22.946 h=33.068
text x=17 y=173.446 len=8.946 fs=14 "A"
line 21.473,75.774 -> 68.473,75.774
line 68.473,75.774 -> 68.473,88.774
line 27.473,88.774 -> 68.473,88.774
polygon 37.473,84.774,27.473,88.774,37.473,92.774,33.473,88.774
text x=33.473 y=69.965 len=6.227 fs=13 "s"
line 26.473,120.48 -> 68.473,120.48 dashed
line 68.473,120.48 -> 68.473,133.48 dashed
line 21.473,133.48 -> 68.473,133.48 dashed
polygon 31.473,129.48,21.473,133.48,31.473,137.48,27.473,133.48
text x=33.473 y=114.671 len=5.369 fs=13 "r"
--- 1.2026.8: same geometry
```

`return r` answers `A -> A ++`, so it is a dotted self-loop from A back to A: it starts on the bar (26.473 = C + 5), its far leg is at C + 47 and its label at C + 12, and its return leg and tip come back to C (21.473), the closing rule with d = 1 and one bar closed.

### T95. A self-return at depth 2

```
$ plantuml -tsvg -pipe < r8-self-return-2to1.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B ++ : s
B -> B : t
return r
B -> A : y
@enduml
--- geometry
SVG 128 x 304
-- A
line 21.473,44.068 -> 21.473,259.598 dashed
-- B
line 57.35,44.068 -> 57.35,259.598 dashed
-- 
rect x=52.35 y=75.774 w=10 h=183.824
-- 
rect x=57.35 y=120.48 w=10 h=76.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=259.598 w=22.946 h=33.068
text x=17 y=281.564 len=8.946 fs=14 "A"
rect x=45.8 y=259.598 w=23.1 h=33.068
text x=52.8 y=281.564 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 62.35,107.48 -> 109.35,107.48
line 109.35,107.48 -> 109.35,120.48
line 68.35,120.48 -> 109.35,120.48
polygon 78.35,116.48,68.35,120.48,78.35,124.48,74.35,120.48
text x=74.35 y=101.671 len=6.227 fs=13 "s"
line 67.35,152.186 -> 109.35,152.186
line 109.35,152.186 -> 109.35,165.186
line 68.35,165.186 -> 109.35,165.186
polygon 78.35,161.186,68.35,165.186,78.35,169.186,74.35,165.186
text x=74.35 y=146.377 len=4.693 fs=13 "t"
line 67.35,196.892 -> 109.35,196.892 dashed
line 109.35,196.892 -> 109.35,209.892 dashed
line 62.35,209.892 -> 109.35,209.892 dashed
polygon 72.35,205.892,62.35,209.892,72.35,213.892,68.35,209.892
text x=74.35 y=191.083 len=5.369 fs=13 "r"
polygon 32.473,237.598,22.473,241.598,32.473,245.598,28.473,241.598
line 26.473,241.598 -> 51.35,241.598
text x=38.473 y=235.789 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

The return answers `B -> B ++ : s`: start C + 10 (67.35), far leg C + 52, label C + 17, return leg C + 5 (62.35). `t`, the plain self-message before it at depth 2, keeps T17's C + 11.

### T96. A leftward self-message at a bar

```
$ plantuml -tsvg -pipe < l3a-left-self-at-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B <- B : s
B -> A : y
@enduml
--- geometry
SVG 94 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 71.473,44.068 -> 71.473,170.186 dashed
-- 
rect x=66.473 y=75.774 w=10 h=94.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len=9.1 fs=14 "B"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 24.473,107.48 -> 65.473,107.48
line 24.473,107.48 -> 24.473,120.48
line 24.473,120.48 -> 64.473,120.48
polygon 54.473,116.48,64.473,120.48,54.473,124.48,58.473,120.48
text x=23.473 y=101.671 len=6.227 fs=13 "s"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
line 26.473,152.186 -> 65.473,152.186
text x=38.473 y=146.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

B is at depth 1 (C = 71.473). The loop starts 1 left of the bar's left edge (65.473 = C - 6), its far leg is at C - 47 and its label at C - 48, 5 further left than without the bar, and its return leg and tip end 2 left of the bar's left edge (64.473 = C - 7). B is held off A by W = 50 alone: A has no bars.

### T97. A leftward self-message beside a column with bars

```
$ plantuml -tsvg -pipe < l3b-left-self-beside.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> A : y
C <- C : s
@enduml
--- geometry
SVG 134 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 57.35,44.068 -> 57.35,170.186 dashed
-- 
rect x=52.35 y=75.774 w=10 h=94.412
-- C
line 112.35,44.068 -> 112.35,170.186 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=100.926 y=10 w=22.848 h=33.068
text x=107.926 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=45.8 y=170.186 w=23.1 h=33.068
text x=52.8 y=192.152 len=9.1 fs=14 "B"
rect x=100.926 y=170.186 w=22.848 h=33.068
text x=107.926 y=192.152 len=8.848 fs=14 "C"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48
line 26.473,107.48 -> 51.35,107.48
text x=38.473 y=101.671 len=6.63 fs=13 "y"
line 70.35,139.186 -> 111.35,139.186
line 70.35,139.186 -> 70.35,152.186
line 70.35,152.186 -> 110.35,152.186
polygon 100.35,148.186,110.35,152.186,100.35,156.186,104.35,152.186
text x=69.35 y=133.377 len=6.227 fs=13 "s"
--- 1.2026.8: same geometry
```

C has no bars, so its loop is T23's. C is held off B by B's C2 + W: 112.35 = 62.35 + 50, 55 from B's lifeline.

### T98. A leftward self-message that opens a bar

```
$ plantuml -tsvg -pipe < l3c-left-self-pp.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
B <- B ++ : s
B -> A : y
@enduml
--- geometry
SVG 94 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 71.473,44.068 -> 71.473,170.186 dashed
-- 
rect x=66.473 y=120.48 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len=9.1 fs=14 "B"
polygon 59.473,71.774,69.473,75.774,59.473,79.774,63.473,75.774
line 21.473,75.774 -> 65.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 29.473,107.48 -> 70.473,107.48
line 29.473,107.48 -> 29.473,120.48
line 29.473,120.48 -> 64.473,120.48
polygon 54.473,116.48,64.473,120.48,54.473,124.48,58.473,120.48
text x=28.473 y=101.671 len=6.227 fs=13 "s"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
line 26.473,152.186 -> 65.473,152.186
text x=38.473 y=146.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

`B <- B ++`: B is at depth 0 before the message, so the start (70.473 = C - 1), far leg (C - 42) and label (C - 43) are T23's; the new bar opens at the return leg (120.48), and the return leg and tip end 2 left of its left edge (64.473 = C - 7).

### T99. A leftward self-message at depth 2 on the first column

```
$ plantuml -tsvg -pipe < ld1-left-depth2-first.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant B
A -> B ++ : x
A -> B ++ : y
B <- B : s
@enduml
--- geometry
SVG 128 x 215
-- B
line 65,44.068 -> 65,170.186 dashed
-- 
rect x=60 y=75.774 w=10 h=94.412
-- 
rect x=65 y=107.48 w=10 h=62.706
-- A
line 105.63,44.068 -> 105.63,170.186 dashed
rect x=53.45 y=10 w=23.1 h=33.068
text x=60.45 y=31.966 len=9.1 fs=14 "B"
rect x=94.157 y=10 w=22.946 h=33.068
text x=101.157 y=31.966 len=8.946 fs=14 "A"
rect x=53.45 y=170.186 w=23.1 h=33.068
text x=60.45 y=192.152 len=9.1 fs=14 "B"
rect x=94.157 y=170.186 w=22.946 h=33.068
text x=101.157 y=192.152 len=8.946 fs=14 "A"
polygon 81,71.774,71,75.774,81,79.774,77,75.774
line 75,75.774 -> 104.63,75.774
text x=87 y=69.965 len=6.877 fs=13 "x"
polygon 86,103.48,76,107.48,86,111.48,82,107.48
line 80,107.48 -> 104.63,107.48
text x=92 y=101.671 len=6.63 fs=13 "y"
line 18,139.186 -> 64,139.186
line 18,139.186 -> 18,152.186
line 18,152.186 -> 63,152.186
polygon 53,148.186,63,152.186,53,156.186,57,152.186
text x=17 y=133.377 len=6.227 fs=13 "s"
--- 1.2026.8: same geometry
```

B is at depth 2 (C = 65). The innermost bar spans C..C + 10, so its left edge is C: the loop starts at C - 1 (64) and its tip is at C - 2 (63), as with no bar at all, while the far leg (C - 47) and label (C - 48) are 5 further left than T23's, as at depth 1. The loop reaches C - 55: B is pushed to 65 = 10 + 55, and the canvas is 128 wide.

### T100. A leftward self-message closing a bar

```
$ plantuml -tsvg -pipe < l3d-left-self-deact.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B <- B : s
deactivate B
A -> B : z
@enduml
--- geometry
SVG 94 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 71.473,44.068 -> 71.473,170.186 dashed
-- 
rect x=66.473 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len=9.1 fs=14 "B"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 24.473,107.48 -> 65.473,107.48
line 24.473,107.48 -> 24.473,120.48
line 24.473,120.48 -> 69.473,120.48
polygon 59.473,116.48,69.473,120.48,59.473,124.48,63.473,120.48
text x=23.473 y=101.671 len=6.227 fs=13 "s"
polygon 59.473,148.186,69.473,152.186,59.473,156.186,63.473,152.186
line 21.473,152.186 -> 65.473,152.186
text x=28.473 y=146.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

`deactivate B` after `B <- B : s` closes B's bar at the first leg (107.48). The start (C - 6), far leg (C - 47) and label (C - 48) are T96's; the return leg and tip end 2 left of the lifeline (69.473 = C - 2), there being no bar after the close. `B <- B -- : s` draws the same.

### T101. `!!` on a leftward self-message

```
$ plantuml -tsvg -pipe < ld2-left-self-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
B <- B !! : s
@enduml
--- geometry
SVG 94 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- B
line 71.473,44.068 -> 71.473,138.48 dashed
line 62.473,111.48 -> 80.473,129.48
line 62.473,129.48 -> 80.473,111.48
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len=8.946 fs=14 "A"
rect x=59.923 y=138.48 w=23.1 h=33.068
text x=66.923 y=160.446 len=9.1 fs=14 "B"
polygon 59.473,71.774,69.473,75.774,59.473,79.774,63.473,75.774
line 21.473,75.774 -> 65.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 29.473,107.48 -> 70.473,107.48
line 29.473,107.48 -> 29.473,120.48
line 29.473,120.48 -> 69.473,120.48
polygon 59.473,116.48,69.473,120.48,59.473,124.48,63.473,120.48
text x=28.473 y=101.671 len=6.227 fs=13 "s"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 71.473,44.068 -> 71.473,138.48 dashed
> line 71.473,44.068 -> 71.473,128.48 dashed
```

At depth 0 the loop is T23's and the cross is centred on B's lifeline at the return leg (120.48), as T93's; under 1.2026.8 the lifeline stops at the tile's bottom (128.48).

### T102. A self-message with an unmatched `deactivate` after it is a plain loop

```
$ plantuml -tsvg -pipe < t98-self-unmatched.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
B -> B : m
deactivate B
A -> B : z
@enduml
--- geometry
SVG 115 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 54.496,44.068 -> 54.496,170.186 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=42.946 y=170.186 w=23.1 h=33.068
text x=49.946 y=192.152 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 54.496,107.48 -> 96.496,107.48
line 96.496,107.48 -> 96.496,120.48
line 55.496,120.48 -> 96.496,120.48
polygon 65.496,116.48,55.496,120.48,65.496,124.48,61.496,120.48
text x=61.496 y=101.671 len=12.155 fs=13 "m"
polygon 42.496,148.186,52.496,152.186,42.496,156.186,46.496,152.186
line 21.473,152.186 -> 48.496,152.186
text x=28.473 y=146.377 len=6.11 fs=13 "z"
--- 1.2026.8: same geometry
```

Nothing is active when `deactivate B` attaches to `B -> B : m`, so it closes nothing (T63) and the loop is T21's: C to C + 42, the return leg and tip at C + 1. Found by burl-3a's run of burl-ff's fuzz over slice 3b, 2026-10-05.

### T103. A destroy line cuts at its own tile, below another participant's free destroy row

```
$ plantuml -tsvg -pipe < t99-cut-after-row.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B : x
A -> C : z
destroy B
destroy C
@enduml
--- geometry
SVG 109 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed
-- B
line 54.496,44.068 -> 54.496,125.48 dashed
-- C
line 87.47,44.068 -> 87.47,125.48 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=76.046 y=10 w=22.848 h=33.068
text x=83.046 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len=9.1 fs=14 "B"
rect x=76.046 y=125.48 w=22.848 h=33.068
text x=83.046 y=147.446 len=8.848 fs=14 "C"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 75.47,103.48,85.47,107.48,75.47,111.48,79.47,107.48
line 21.473,107.48 -> 81.47,107.48
text x=28.473 y=101.671 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 109 x 170
> SVG 109 x 188
< line 21.473,44.068 -> 21.473,125.48 dashed
> line 21.473,44.068 -> 21.473,143.48 dashed
< line 54.496,44.068 -> 54.496,125.48 dashed
< line 87.47,44.068 -> 87.47,125.48 dashed
> line 45.496,115.48 -> 63.496,133.48
> line 45.496,133.48 -> 63.496,115.48
> line 54.496,44.068 -> 54.496,115.48 dashed
> line 78.47,116.48 -> 96.47,98.48
> line 78.47,98.48 -> 96.47,116.48
> line 87.47,44.068 -> 87.47,133.48 dashed
< rect x=10 y=125.48 w=22.946 h=33.068
> rect x=10 y=143.48 w=22.946 h=33.068
< rect x=42.946 y=125.48 w=23.1 h=33.068
> rect x=42.946 y=143.48 w=23.1 h=33.068
< rect x=76.046 y=125.48 w=22.848 h=33.068
< text x=17 y=147.446 fs=14 "A"
> rect x=76.046 y=143.48 w=22.848 h=33.068
> text x=17 y=165.446 fs=14 "A"
< text x=49.946 y=147.446 fs=14 "B"
> text x=49.946 y=165.446 fs=14 "B"
< text x=83.046 y=147.446 fs=14 "C"
> text x=83.046 y=165.446 fs=14 "C"
```

`destroy B` attaches to nothing (the last message, `A -> C`, does not involve B), so it is a free destroy row (T88), and B's lifeline stops at its top (115.48). `destroy C` attaches to `A -> C : z`, whose cross it draws at that arrow (107.48), but C's lifeline stops at the `destroy C` line's own place in the tile stream, below B's row (133.48), not at message 2's tile bottom (115.48). With nothing between the message and the destroy the two are the same, as in T49, T50, T69 and T77. Found by burl-ff's fuzz run over slice 3b, 2026-10-05.

### T104. A bar closed where it opens runs to at least its deactivate line's tile

```
$ plantuml -tsvg -pipe < t100a.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant C
A -> B ++ : x
destroy C
deactivate B
A -> B : z
@enduml
--- geometry
SVG 112 x 170
-- C
line 21.424,44.068 -> 21.424,125.48 dashed
-- A
line 54.321,44.068 -> 54.321,125.48 dashed
-- B
line 90.198,44.068 -> 90.198,125.48 dashed
-- 
rect x=85.198 y=75.774 w=10 h=13
rect x=10 y=10 w=22.848 h=33.068
text x=17 y=31.966 len=8.848 fs=14 "C"
rect x=42.848 y=10 w=22.946 h=33.068
text x=49.848 y=31.966 len=8.946 fs=14 "A"
rect x=78.648 y=10 w=23.1 h=33.068
text x=85.648 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=125.48 w=22.848 h=33.068
text x=17 y=147.446 len=8.848 fs=14 "C"
rect x=42.848 y=125.48 w=22.946 h=33.068
text x=49.848 y=147.446 len=8.946 fs=14 "A"
rect x=78.648 y=125.48 w=23.1 h=33.068
text x=85.648 y=147.446 len=9.1 fs=14 "B"
polygon 73.198,71.774,83.198,75.774,73.198,79.774,77.198,75.774
line 54.321,75.774 -> 79.198,75.774
text x=61.321 y=69.965 len=6.877 fs=13 "x"
polygon 78.198,103.48,88.198,107.48,78.198,111.48,82.198,107.48
line 54.321,107.48 -> 84.198,107.48
text x=61.321 y=101.671 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 112 x 170
< line 21.424,44.068 -> 21.424,125.48 dashed
< line 54.321,107.48 -> 84.198,107.48
< line 54.321,44.068 -> 54.321,125.48 dashed
> SVG 112 x 188
> line 12.424,101.774 -> 30.424,83.774
> line 12.424,83.774 -> 30.424,101.774
> line 21.424,44.068 -> 21.424,83.774 dashed
> line 54.321,125.48 -> 84.198,125.48
> line 54.321,44.068 -> 54.321,143.48 dashed
< line 90.198,44.068 -> 90.198,125.48 dashed
> line 90.198,44.068 -> 90.198,143.48 dashed
< polygon 78.198,103.48,88.198,107.48,78.198,111.48,82.198,107.48
> polygon 78.198,121.48,88.198,125.48,78.198,129.48,82.198,125.48
< rect x=10 y=125.48 w=22.848 h=33.068
> rect x=10 y=143.48 w=22.848 h=33.068
< rect x=42.848 y=125.48 w=22.946 h=33.068
> rect x=42.848 y=143.48 w=22.946 h=33.068
< rect x=78.648 y=125.48 w=23.1 h=33.068
< rect x=85.198 y=75.774 w=10 h=13
< text x=17 y=147.446 fs=14 "C"
> rect x=78.648 y=143.48 w=23.1 h=33.068
> rect x=85.198 y=75.774 w=10 h=26
> text x=17 y=165.446 fs=14 "C"
< text x=49.848 y=147.446 fs=14 "A"
> text x=49.848 y=165.446 fs=14 "A"
< text x=61.321 y=101.671 fs=13 "z"
> text x=61.321 y=119.671 fs=13 "z"
< text x=85.648 y=147.446 fs=14 "B"
> text x=85.648 y=165.446 fs=14 "B"
```

```
$ plantuml -tsvg -pipe < t100b.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant Carl
participant Dan
Ffff -> Ffff ++
destroy Carl
destroy Dan
deactivate Ffff
@enduml
--- geometry
SVG 194 x 134
-- Carl
line 30.048,44.068 -> 30.048,89.068 dashed
-- Dan
line 80.459,44.068 -> 80.459,89.068 dashed
-- Ffff
line 128.679,44.068 -> 128.679,89.068 dashed
-- 
rect x=123.679 y=71.068 w=10 h=13
rect x=10 y=10 w=40.096 h=33.068
text x=17 y=31.966 len=26.096 fs=14 "Carl"
rect x=60.096 y=10 w=40.726 h=33.068
text x=67.096 y=31.966 len=26.726 fs=14 "Dan"
rect x=110.822 y=10 w=35.714 h=33.068
text x=117.822 y=31.966 len=21.714 fs=14 "Ffff"
rect x=10 y=89.068 w=40.096 h=33.068
text x=17 y=111.034 len=26.096 fs=14 "Carl"
rect x=60.096 y=89.068 w=40.726 h=33.068
text x=67.096 y=111.034 len=26.726 fs=14 "Dan"
rect x=110.822 y=89.068 w=35.714 h=33.068
text x=117.822 y=111.034 len=21.714 fs=14 "Ffff"
line 128.679,58.068 -> 175.679,58.068
line 175.679,58.068 -> 175.679,71.068
line 134.679,71.068 -> 175.679,71.068
polygon 144.679,67.068,134.679,71.068,144.679,75.068,140.679,71.068
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 194 x 134
< line 128.679,44.068 -> 128.679,89.068 dashed
> SVG 194 x 170
> line 128.679,44.068 -> 128.679,125.068 dashed
< line 30.048,44.068 -> 30.048,89.068 dashed
< line 80.459,44.068 -> 80.459,89.068 dashed
> line 21.048,79.068 -> 39.048,97.068
> line 21.048,97.068 -> 39.048,79.068
> line 30.048,44.068 -> 30.048,79.068 dashed
> line 71.459,115.068 -> 89.459,97.068
> line 71.459,97.068 -> 89.459,115.068
> line 80.459,44.068 -> 80.459,97.068 dashed
< rect x=10 y=89.068 w=40.096 h=33.068
> rect x=10 y=125.068 w=40.096 h=33.068
< rect x=110.822 y=89.068 w=35.714 h=33.068
< rect x=123.679 y=71.068 w=10 h=13
> rect x=110.822 y=125.068 w=35.714 h=33.068
> rect x=123.679 y=71.068 w=10 h=44
< rect x=60.096 y=89.068 w=40.726 h=33.068
< text x=117.822 y=111.034 fs=14 "Ffff"
> rect x=60.096 y=125.068 w=40.726 h=33.068
> text x=117.822 y=147.034 fs=14 "Ffff"
< text x=17 y=111.034 fs=14 "Carl"
> text x=17 y=147.034 fs=14 "Carl"
< text x=67.096 y=111.034 fs=14 "Dan"
> text x=67.096 y=147.034 fs=14 "Dan"
```

In 1.2026.8 a bar whose `deactivate` attaches to the message that opened it is 13 tall when the deactivate follows directly (T64, T66), and runs to the `deactivate` line's own tile when other tiles come between: past C's free-destroy row, B's bar is 26 tall (75.774 to 101.774, the message tile's bottom + 18); past Carl's and Dan's rows, Ffff's bar on the self-message is 44 tall (8 + 36). A bar closed at a later message still ends at that message's arrow, rows or not (A10). Found by burl-ff's fuzz over 3b (r3f/674), 2026-10-05.

### T105. A standalone activate after a loose unmatched deactivate starts at the next message involving it

```
$ plantuml -tsvg -pipe < ub-after.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> A : s
deactivate C
activate C
A -> C : z
@enduml
--- geometry
SVG 93 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- C
line 71.473,44.068 -> 71.473,138.48 dashed
-- 
rect x=66.473 y=101.774 w=10 h=36.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=60.049 y=10 w=22.848 h=33.068
text x=67.049 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len=8.946 fs=14 "A"
rect x=60.049 y=138.48 w=22.848 h=33.068
text x=67.049 y=160.446 len=8.848 fs=14 "C"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=6.227 fs=13 "s"
polygon 54.473,116.48,64.473,120.48,54.473,124.48,58.473,120.48
line 21.473,120.48 -> 60.473,120.48
text x=28.473 y=114.671 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< rect x=66.473 y=101.774 w=10 h=36.706
> rect x=66.473 y=120.48 w=10 h=18
```

`deactivate C` follows `A -> A : s`, which does not involve C, so it stands alone, and C has nothing active. 1.2026.3 opens the standalone `activate C`'s bar at its own line (101.774); 1.2026.8 opens it at the next message involving C, z's arrow (120.48), 18 tall, z's tip ending on its left edge. Paul ruled on 2026-10-05, through a question prompt, that burl follows 1.2026.8.

### T106. ... and draws no bar when no message involving it follows

```
$ plantuml -tsvg -pipe < ua-never.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> A : s
deactivate C
activate C
A -> A : t
@enduml
--- geometry
SVG 93 x 196
-- A
line 21.473,44.068 -> 21.473,151.48 dashed
-- C
line 71.473,44.068 -> 71.473,151.48 dashed
-- 
rect x=66.473 y=101.774 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=60.049 y=10 w=22.848 h=33.068
text x=67.049 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=151.48 w=22.946 h=33.068
text x=17 y=173.446 len=8.946 fs=14 "A"
rect x=60.049 y=151.48 w=22.848 h=33.068
text x=67.049 y=173.446 len=8.848 fs=14 "C"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=6.227 fs=13 "s"
line 21.473,120.48 -> 63.473,120.48
line 63.473,120.48 -> 63.473,133.48
line 22.473,133.48 -> 63.473,133.48
polygon 32.473,129.48,22.473,133.48,32.473,137.48,28.473,133.48
text x=28.473 y=114.671 len=4.693 fs=13 "t"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< -- 
< rect x=66.473 y=101.774 w=10 h=49.706
```

No message after the `activate C` involves C, so 1.2026.8 draws no bar (T76's shape). The same holds when C was in a message before (probe u-c), when C is declared (u-f), and when the bar closes before the next message involving C comes (u-h).

### T107. An unmatched deactivate attached to a message changes nothing

```
$ plantuml -tsvg -pipe < ud-before-attached.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> C : x
deactivate C
A -> A : s
activate C
A -> A : t
@enduml
--- geometry
SVG 93 x 228
-- A
line 21.473,44.068 -> 21.473,183.186 dashed
-- C
line 71.473,44.068 -> 71.473,183.186 dashed
-- 
rect x=66.473 y=128.48 w=10 h=54.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=60.049 y=10 w=22.848 h=33.068
text x=67.049 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=183.186 w=22.946 h=33.068
text x=17 y=205.152 len=8.946 fs=14 "A"
rect x=60.049 y=183.186 w=22.848 h=33.068
text x=67.049 y=205.152 len=8.848 fs=14 "C"
polygon 59.473,71.774,69.473,75.774,59.473,79.774,63.473,75.774
line 21.473,75.774 -> 65.473,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 21.473,107.48 -> 63.473,107.48
line 63.473,107.48 -> 63.473,120.48
line 22.473,120.48 -> 63.473,120.48
polygon 32.473,116.48,22.473,120.48,32.473,124.48,28.473,120.48
text x=28.473 y=101.671 len=6.227 fs=13 "s"
line 21.473,152.186 -> 63.473,152.186
line 63.473,152.186 -> 63.473,165.186
line 22.473,165.186 -> 63.473,165.186
polygon 32.473,161.186,22.473,165.186,32.473,169.186,28.473,165.186
text x=28.473 y=146.377 len=4.693 fs=13 "t"
--- 1.2026.8: same geometry
```

`deactivate C` attaches to `A -> C : x`, so it does not stand alone; both versions open the later standalone `activate C`'s bar at its own line (128.48). What decides T105 and T106 is whether the unmatched deactivate stood alone.

### T108. A bar opened after a destroy, past a second activation, adds to the reach

**The shard refuses this by name: "an activation after a destroy".** Paul ruled it out of scope permanently on 2026-10-12 (quirk 56, CONFORMANCE.md row 56), after this row was written. The measurement below stands as a record of what the oracles draw.

```
$ plantuml -tsvg -pipe < t108-pp-after-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
D -> C !! : m76
D -> C ++ : m17
C --> C ++
@enduml
--- geometry
SVG 144 x 197
-- D
line 22.11,44.068 -> 22.11,152.48 dashed
-- C
line 78.137,44.068 -> 78.137,152.48 dashed
-- 
rect x=73.137 y=107.48 w=10 h=45
-- 
rect x=78.137 y=134.48 w=10 h=18
rect x=10 y=10 w=24.22 h=33.068
text x=17 y=31.966 len=10.22 fs=14 "D"
rect x=66.713 y=10 w=22.848 h=33.068
text x=73.713 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=152.48 w=24.22 h=33.068
text x=17 y=174.446 len=10.22 fs=14 "D"
rect x=66.713 y=152.48 w=22.848 h=33.068
text x=73.713 y=174.446 len=8.848 fs=14 "C"
polygon 66.137,71.774,76.137,75.774,66.137,79.774,70.137,75.774
line 22.11,75.774 -> 72.137,75.774
text x=29.11 y=69.965 len=27.027 fs=13 "m76"
polygon 61.137,103.48,71.137,107.48,61.137,111.48,65.137,107.48
line 22.11,107.48 -> 67.137,107.48
text x=29.11 y=101.671 len=27.027 fs=13 "m17"
line 83.137,121.48 -> 130.137,121.48 dashed
line 130.137,121.48 -> 130.137,134.48 dashed
line 89.137,134.48 -> 130.137,134.48 dashed
polygon 99.137,130.48,89.137,134.48,99.137,138.48,95.137,134.48
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 78.137,44.068 -> 78.137,152.48 dashed
> line 69.137,66.774 -> 87.137,84.774
> line 69.137,84.774 -> 87.137,66.774
> line 78.137,44.068 -> 78.137,83.774 dashed
```

C's destroy on message 1 counts its depth down from 0 to -1, message 2's `++` brings it back to 0, and the self `++` to 1, so the reach is 5: the canvas is 144 = 78.137 + 5 + 50 + 10, truncated and one added, not 149 as it would be if a destroy with no bar to close counted nothing. With T74 (one activation after the destroy, reach 0) this is `LiveBoxes.getMaxValue` (`LiveBoxes.java:347-363` at 1.2026.8, the same at 1.2026.3): every destroy counts down, open bar or not. The bars (107.48 and 134.48, each to the body's bottom) and the loop are the same in both versions; 1.2026.8 adds the cross at message 1's arrow and cuts the lifeline under it (T49, ruling I).
### T109. A destroy on a self-message at a bar closes the bar at the return leg

```
$ plantuml -tsvg -pipe < t109-self-destroy-at-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B : s
destroy B
A -> B : after
@enduml
--- geometry
SVG 140 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 74.632,44.068 -> 74.632,170.186 dashed
-- 
rect x=69.632 y=75.774 w=10 h=44.706
line 65.632,111.48 -> 83.632,129.48
line 65.632,129.48 -> 83.632,111.48
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=63.082 y=10 w=23.1 h=33.068
text x=70.082 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=63.082 y=170.186 w=23.1 h=33.068
text x=70.082 y=192.152 len=9.1 fs=14 "B"
polygon 57.632,71.774,67.632,75.774,57.632,79.774,61.632,75.774
line 21.473,75.774 -> 63.632,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
line 79.632,107.48 -> 121.632,107.48
line 121.632,107.48 -> 121.632,120.48
line 74.632,120.48 -> 121.632,120.48
polygon 84.632,116.48,74.632,120.48,84.632,124.48,80.632,120.48
text x=86.632 y=101.671 len=6.227 fs=13 "s"
polygon 62.632,148.186,72.632,152.186,62.632,156.186,66.632,152.186
line 21.473,152.186 -> 68.632,152.186
text x=28.473 y=146.377 len=29.159 fs=13 "after"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 74.632,44.068 -> 74.632,170.186 dashed
> line 74.632,44.068 -> 74.632,128.48 dashed
```

`destroy B` attaches to `B -> B : s` at depth 1. B's bar ends at the loop's return leg (120.48, 44.706 tall), where a `deactivate` in its place ends it at the first leg (107.48, 31.706 tall; same source with `deactivate B`, both versions). The loop starts on the bar (79.632 = C + 5) and its return leg and tip come back to C (74.632), the destroy counting as the close. The cross is centred on the lifeline at the return leg, as T93. The two versions differ only in 1.2026.8's lifeline cut at the self tile's bottom (128.48; T93, ruling I).

### T110. A deactivate and a destroy on the message that opened the bar draw no cross

```
$ plantuml -tsvg -pipe < t110-pp-deactivate-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
deactivate B
destroy B
A -> C : z
@enduml
--- geometry
SVG 112 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed
-- B
line 57.35,44.068 -> 57.35,125.48 dashed
-- 
rect x=52.35 y=75.774 w=10 h=13
-- C
line 90.324,44.068 -> 90.324,125.48 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=78.9 y=10 w=22.848 h=33.068
text x=85.9 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=45.8 y=125.48 w=23.1 h=33.068
text x=52.8 y=147.446 len=9.1 fs=14 "B"
rect x=78.9 y=125.48 w=22.848 h=33.068
text x=85.9 y=147.446 len=8.848 fs=14 "C"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 78.324,103.48,88.324,107.48,78.324,111.48,82.324,107.48
line 21.473,107.48 -> 84.324,107.48
text x=28.473 y=101.671 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 57.35,44.068 -> 57.35,125.48 dashed
> line 57.35,44.068 -> 57.35,83.774 dashed
```
`++` opens B's bar on message 1, the attached `deactivate` closes it there (13 tall, T64), and the `destroy` on the same message draws no cross in either version, as with T50, where the destroy closes the bar itself. The rule is that no cross is drawn on a message that opens a bar for the participant. 1.2026.8 still cuts the lifeline at the tile bottom (83.774; ruling I).

### T111. A deactivate and a destroy at depth 2 close both bars and put the cross on the lifeline

```
$ plantuml -tsvg -pipe < t111-depth2-deactivate-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
A -> B ++ : x2
A -> B : y
deactivate B
destroy B
A -> C : z
@enduml
--- geometry
SVG 120 x 233
-- A
line 21.473,44.068 -> 21.473,188.892 dashed
-- B
line 64.786,44.068 -> 64.786,188.892 dashed
-- 
rect x=59.786 y=75.774 w=10 h=63.412
-- 
rect x=64.786 y=107.48 w=10 h=31.706
-- C
line 97.76,44.068 -> 97.76,188.892 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=53.236 y=10 w=23.1 h=33.068
text x=60.236 y=31.966 len=9.1 fs=14 "B"
rect x=86.336 y=10 w=22.848 h=33.068
text x=93.336 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=188.892 w=22.946 h=33.068
text x=17 y=210.858 len=8.946 fs=14 "A"
rect x=53.236 y=188.892 w=23.1 h=33.068
text x=60.236 y=210.858 len=9.1 fs=14 "B"
rect x=86.336 y=188.892 w=22.848 h=33.068
text x=93.336 y=210.858 len=8.848 fs=14 "C"
polygon 47.786,71.774,57.786,75.774,47.786,79.774,51.786,75.774
line 21.473,75.774 -> 53.786,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 52.786,103.48,62.786,107.48,52.786,111.48,56.786,107.48
line 21.473,107.48 -> 58.786,107.48
text x=28.473 y=101.671 len=14.313 fs=13 "x2"
polygon 52.786,135.186,62.786,139.186,52.786,143.186,56.786,139.186
line 21.473,139.186 -> 58.786,139.186
text x=28.473 y=133.377 len=6.63 fs=13 "y"
polygon 85.76,166.892,95.76,170.892,85.76,174.892,89.76,170.892
line 21.473,170.892 -> 91.76,170.892
text x=28.473 y=165.083 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 64.786,44.068 -> 64.786,188.892 dashed
> line 55.786,130.186 -> 73.786,148.186
> line 55.786,148.186 -> 73.786,130.186
> line 64.786,44.068 -> 64.786,147.186 dashed
```
`deactivate B` and `destroy B` both attach to message 3, closing both of B's bars at its arrow (139.186: the outer 63.412 tall from 75.774, the inner 31.706 from 107.48). 1.2026.3 draws no cross. 1.2026.8 draws one on the lifeline (64.786), not at C + 5 as T72's single destroy at depth 2 puts it. With d the depth at the message and c the deactivates and destroys attached, k = d - c bars stay open; here k = 0, and the cross is drawn at indent 0 (`LiveBoxes.drawDestroys`).

### T112. ... and at depth 3, 1.2026.8 draws a cross on each level closed

```
$ plantuml -tsvg -pipe < t112-depth3-deactivate-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : w
A -> B ++ : x
A -> B ++ : x3
A -> B : y
deactivate B
destroy B
A -> C : z
@enduml
--- geometry
SVG 120 x 265
-- A
line 21.473,44.068 -> 21.473,220.598 dashed
-- B
line 64.786,44.068 -> 64.786,220.598 dashed
-- 
rect x=59.786 y=75.774 w=10 h=144.824
-- 
rect x=64.786 y=107.48 w=10 h=63.412
-- 
rect x=69.786 y=139.186 w=10 h=31.706
-- C
line 97.76,44.068 -> 97.76,220.598 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=53.236 y=10 w=23.1 h=33.068
text x=60.236 y=31.966 len=9.1 fs=14 "B"
rect x=86.336 y=10 w=22.848 h=33.068
text x=93.336 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=220.598 w=22.946 h=33.068
text x=17 y=242.564 len=8.946 fs=14 "A"
rect x=53.236 y=220.598 w=23.1 h=33.068
text x=60.236 y=242.564 len=9.1 fs=14 "B"
rect x=86.336 y=220.598 w=22.848 h=33.068
text x=93.336 y=242.564 len=8.848 fs=14 "C"
polygon 47.786,71.774,57.786,75.774,47.786,79.774,51.786,75.774
line 21.473,75.774 -> 53.786,75.774
text x=28.473 y=69.965 len=10.218 fs=13 "w"
polygon 52.786,103.48,62.786,107.48,52.786,111.48,56.786,107.48
line 21.473,107.48 -> 58.786,107.48
text x=28.473 y=101.671 len=6.877 fs=13 "x"
polygon 57.786,135.186,67.786,139.186,57.786,143.186,61.786,139.186
line 21.473,139.186 -> 63.786,139.186
text x=28.473 y=133.377 len=14.313 fs=13 "x3"
polygon 57.786,166.892,67.786,170.892,57.786,174.892,61.786,170.892
line 21.473,170.892 -> 63.786,170.892
text x=28.473 y=165.083 len=6.63 fs=13 "y"
polygon 85.76,198.598,95.76,202.598,85.76,206.598,89.76,202.598
line 21.473,202.598 -> 91.76,202.598
text x=28.473 y=196.789 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 64.786,44.068 -> 64.786,220.598 dashed
> line 60.786,161.892 -> 78.786,179.892
> line 60.786,179.892 -> 78.786,161.892
> line 64.786,44.068 -> 64.786,178.892 dashed
> line 65.786,161.892 -> 83.786,179.892
> line 65.786,179.892 -> 83.786,161.892
```
At depth 3, two closes leave k = 1 bar open. 1.2026.8 draws a cross on each level closed there, at C + 5 (L - 1) for L = 2 and 3 (69.786 and 74.786), because `LiveBoxes.drawOneLevel` draws the cross whenever a level closes on a destroy step with indent above 0. T72 is the same rule with one level (C + 5). 1.2026.3 draws none. The shard follows 1.2026.8 (ruling I, the destroy family).

### T113. A deactivate and a destroy on a self-message put the cross at its first leg

```
$ plantuml -tsvg -pipe < t113-self-deactivate-destroy.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : w
B -> B : s
deactivate B
destroy B
@enduml
--- geometry
SVG 126 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- B
line 60.691,44.068 -> 60.691,138.48 dashed
-- 
rect x=55.691 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=49.141 y=10 w=23.1 h=33.068
text x=56.141 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len=8.946 fs=14 "A"
rect x=49.141 y=138.48 w=23.1 h=33.068
text x=56.141 y=160.446 len=9.1 fs=14 "B"
polygon 43.691,71.774,53.691,75.774,43.691,79.774,47.691,75.774
line 21.473,75.774 -> 49.691,75.774
text x=28.473 y=69.965 len=10.218 fs=13 "w"
line 65.691,107.48 -> 107.691,107.48
line 107.691,107.48 -> 107.691,120.48
line 60.691,120.48 -> 107.691,120.48
polygon 70.691,116.48,60.691,120.48,70.691,124.48,66.691,120.48
text x=72.691 y=101.671 len=6.227 fs=13 "s"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> line 51.691,116.48 -> 69.691,98.48
> line 51.691,98.48 -> 69.691,116.48
< line 60.691,44.068 -> 60.691,138.48 dashed
> line 60.691,44.068 -> 60.691,128.48 dashed
```
A self-message steps its bars, and its cross, at one leg chosen by what is attached (`CommunicationTileSelf.java:120-125`): the return leg when it activates, else the first leg when it deactivates, else the return leg when it destroys. Here it deactivates, so the bar ends at the first leg (107.48) and 1.2026.8's cross is centred there (98.48 to 116.48), not on the return leg as T109's destroy alone puts it. 1.2026.3 draws no cross.

### T114. A destroy before any message closes the bar the activate before it opened, and draws no bar

```
$ plantuml -tsvg -pipe < t114-destroy-before-any-message.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
destroy B
A -> B : x
@enduml
--- geometry
SVG 77 x 156
-- A
line 21.473,44.068 -> 21.473,111.774 dashed
-- B
line 54.496,44.068 -> 54.496,111.774 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=111.774 w=22.946 h=33.068
text x=17 y=133.74 len=8.946 fs=14 "A"
rect x=42.946 y=111.774 w=23.1 h=33.068
text x=49.946 y=133.74 len=9.1 fs=14 "B"
line 45.496,52.068 -> 63.496,70.068
line 45.496,70.068 -> 63.496,52.068
polygon 42.496,89.774,52.496,93.774,42.496,97.774,46.496,93.774
line 21.473,93.774 -> 48.496,93.774
text x=28.473 y=87.965 len=6.877 fs=13 "x"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< line 54.496,44.068 -> 54.496,111.774 dashed
> line 54.496,44.068 -> 54.496,52.068 dashed
```

`activate B` and `destroy B` both come before any message. B gets the free-destroy row (18 tall from 52.068, the cross centred 9 below its top, §8.11), and no bar in either version: the bar opens and closes at one step, as T50's does. 1.2026.8 also cuts the lifeline at the row's top (52.068; ruling I). With a second `activate B` before the destroy the outer bar stays open and runs to the body's bottom (probe i6e, equal to 1.2026.8).

### T115. An activate and a deactivate before any message draw a 5-pixel bar

```
$ plantuml -tsvg -pipe < t115-pair-before-any-message.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
deactivate B
A -> B : x
@enduml
--- geometry
SVG 77 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed
-- B
line 54.496,44.068 -> 54.496,93.774 dashed
-- 
rect x=49.496 y=52.068 w=10 h=5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len=8.946 fs=14 "A"
rect x=42.946 y=93.774 w=23.1 h=33.068
text x=49.946 y=115.74 len=9.1 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
--- 1.2026.8: same geometry
```

Both lines come before any message, so both step at the first tile's top (52.068). The deactivate's step is pushed 5 below a step its bar already holds (`LiveBoxes.addStep`), and the bar is drawn 10 by 5, in both versions: the picture Paul ruled for an empty pair on 2026-10-05 ("Follow 1.2026.8"), which 1.2026.3 draws here too.

### T116. ... and an activate after them starts its bar at the next message involving the participant

```
$ plantuml -tsvg -pipe < t116-restart-before-any-message.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
activate B
deactivate B
activate B
A -> C : x
A -> B : y
@enduml
--- geometry
SVG 112 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed
-- B
line 57.103,44.068 -> 57.103,125.48 dashed
-- 
rect x=52.103 y=52.068 w=10 h=5
-- 
rect x=52.103 y=107.48 w=10 h=18
-- C
line 90.077,44.068 -> 90.077,125.48 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len=9.1 fs=14 "B"
rect x=78.653 y=10 w=22.848 h=33.068
text x=85.653 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=45.553 y=125.48 w=23.1 h=33.068
text x=52.553 y=147.446 len=9.1 fs=14 "B"
rect x=78.653 y=125.48 w=22.848 h=33.068
text x=85.653 y=147.446 len=8.848 fs=14 "C"
polygon 78.077,71.774,88.077,75.774,78.077,79.774,82.077,75.774
line 21.473,75.774 -> 84.077,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 40.103,103.48,50.103,107.48,40.103,111.48,44.103,107.48
line 21.473,107.48 -> 46.103,107.48
text x=28.473 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

The second `activate B`, also before any message, does not open at the first tile's top. Its bar starts at the next message involving B (`A -> B : y`, 107.48), passing `A -> C : x`, in both versions. This is the start T105 gives a standalone activate after a loose deactivate. With no message involving B after it there is no bar (probe i7i), and with a life event on that message, as with T105's measured shape, the shard refuses it by name (probe i7k: `A -> B ++` draws one bar, not two).

### T117. A loose or restarted bar starts past a self-message of its participant

**Refused by name with this (2026-10-14, probes k1-k4; burl-ff's ng g345, g453): "a self-message opening a bar closed before a loose bar starts".** In `deactivate A` / `activate A` / `A -> A ++ : r` / `deactivate A`, the loose bar would start past the loop, but a command closes the loop's own bar first. 1.2026.8 then draws a 10 by 5 bar after the loop, which no rule here explains. It is drawn without the closing command (k2), with a plain self-message (k3), and with no loose `deactivate` (k4).

```
$ plantuml -tsvg -pipe < t117-loose-start-past-self.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : q
deactivate B
activate B
B -> B : s
A -> B : y
@enduml
--- geometry
SVG 132 x 228
-- A
line 21.473,44.068 -> 21.473,183.186 dashed
-- B
line 71.473,44.068 -> 71.473,183.186 dashed
-- 
rect x=66.473 y=101.774 w=10 h=81.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=183.186 w=22.946 h=33.068
text x=17 y=205.152 len=8.946 fs=14 "A"
rect x=59.923 y=183.186 w=23.1 h=33.068
text x=66.923 y=205.152 len=9.1 fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=7.995 fs=13 "q"
line 76.473,120.48 -> 118.473,120.48
line 118.473,120.48 -> 118.473,133.48
line 77.473,133.48 -> 118.473,133.48
polygon 87.473,129.48,77.473,133.48,87.473,137.48,83.473,133.48
text x=83.473 y=114.671 len=6.227 fs=13 "s"
polygon 54.473,161.186,64.473,165.186,54.473,169.186,58.473,165.186
line 21.473,165.186 -> 60.473,165.186
text x=28.473 y=159.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< rect x=66.473 y=101.774 w=10 h=81.412
> rect x=66.473 y=165.186 w=10 h=18
```

T105's shape with a self-message of B before the next message involving B. 1.2026.8 starts the bar at `A -> B : y` (165.186), not at the self-message, though it draws the loop off the bar's edge (76.473 = C + 5) as if B were active there. 1.2026.3 opens it at the `activate` line's tile (101.774), the version Paul's ruling does not follow. A self `++` in between draws, in both versions, what this rule does not explain, and is refused by name (probes lj3, lj5). Before 2026-10-11 the shard started this bar at the self-message's return leg (133.48), which matches neither version.

### T118. A leftward create activated on its own message draws its head 5 pixels right

```
$ plantuml -tsvg -pipe < t118-leftward-create-pp.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
create C
A -> C ++ : new
C -> A : back
@enduml
--- geometry
SVG 109 x 172
-- C
line 21.424,52.068 -> 21.424,127.842 dashed
-- 
rect x=16.424 y=75.774 w=10 h=52.068
-- A
line 87.432,44.068 -> 87.432,127.842 dashed
rect x=75.959 y=10 w=22.946 h=33.068
text x=82.959 y=31.966 len=8.946 fs=14 "A"
rect x=10 y=127.842 w=22.848 h=33.068
text x=17 y=149.808 len=8.848 fs=14 "C"
rect x=75.959 y=127.842 w=22.946 h=33.068
text x=82.959 y=149.808 len=8.946 fs=14 "A"
rect x=15 y=52.068 w=22.848 h=33.068
text x=22 y=74.034 len=8.848 fs=14 "C"
polygon 48.848,71.774,38.848,75.774,48.848,79.774,44.848,75.774
line 42.848,75.774 -> 86.432,75.774
text x=54.848 y=69.965 len=25.584 fs=13 "new"
polygon 75.432,105.842,85.432,109.842,75.432,113.842,79.432,109.842
line 26.424,109.842 -> 81.432,109.842
text x=33.424 y=104.033 len=28.47 fs=13 "back"
--- 1.2026.8: same geometry
```

T68 mirrored: C, created by `A -> C ++` from its right, has its head drawn 5 right of its lifeline (15, centred on 26.424 = C + 5, the bar's right edge), toward its creator, where T68's rightward create draws it 5 left. The arrow ends on the head's near edge and the gap needs no new term: A - C = 66.008, as the GAP and END hooks already give. Both versions agree.

### T119. A found message at a bar ends on the bar's edge, its label aligned off the lifeline

```
$ plantuml -tsvg -pipe < t119-found-at-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
[-> B : in
B -> A : y
@enduml
--- geometry
SVG 79 x 202
-- A
line 21.473,44.068 -> 21.473,157.186 dashed
-- B
line 57.35,44.068 -> 57.35,157.186 dashed
-- 
rect x=52.35 y=75.774 w=10 h=81.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=157.186 w=22.946 h=33.068
text x=17 y=179.152 len=8.946 fs=14 "A"
rect x=45.8 y=157.186 w=23.1 h=33.068
text x=52.8 y=179.152 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 40.35,103.48,50.35,107.48,40.35,111.48,44.35,107.48
line 10,107.48 -> 46.35,107.48
text x=28.962 y=101.671 len=11.388 fs=13 "in"
polygon 32.473,135.186,22.473,139.186,32.473,143.186,28.473,139.186
line 26.473,139.186 -> 51.35,139.186
text x=38.473 y=133.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

`[-> B : in` at depth 1 ends on the bar's left edge (§8.7: C + 5 (d - 2) = 52.35, the tip 2 short at 50.35, 7 left of the lifeline). Its label is aligned as at depth 0: C - W off the lifeline (57.35 - 35.388 + 7 = 28.962), not off the bar edge, which would put it 5 left. Both versions agree.

### T120. A lost message to the left edge from a bar starts on the bar's edge, its label aligned off the lifeline

```
$ plantuml -tsvg -pipe < t120-lost-left-at-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : a much longer label to push B far right
B ->[ : out
@enduml
--- geometry
SVG 308 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed
-- B
line 286.423,44.068 -> 286.423,125.48 dashed
-- 
rect x=281.423 y=75.774 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=274.873 y=10 w=23.1 h=33.068
text x=281.873 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len=8.946 fs=14 "A"
rect x=274.873 y=125.48 w=23.1 h=33.068
text x=281.873 y=147.446 len=9.1 fs=14 "B"
polygon 269.423,71.774,279.423,75.774,269.423,79.774,273.423,75.774
line 21.473,75.774 -> 275.423,75.774
text x=28.473 y=69.965 len=235.95 fs=13 "a much longer label to push B far right"
polygon 21,103.48,11,107.48,21,111.48,17,107.48
line 15,107.48 -> 280.423,107.48
text x=258.831 y=101.671 len=20.592 fs=13 "out"
--- 1.2026.8: same geometry
```

`B ->[ : out` at depth 1 starts 1 left of the bar's left edge (280.423, 6 left of the lifeline), as any leftward message from a bar does. Its label sits where depth 0 puts it relative to the lifeline (258.831 = 286.423 - 27.592), so it moves only as far as the column does. Both versions agree.

### T121. A lost message to the right edge from a bar starts on the bar's edge, and its label moves with it

```
$ plantuml -tsvg -pipe < t121-lost-right-at-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B ->] : out
B -> A : y
@enduml
--- geometry
SVG 112 x 202
-- A
line 21.473,44.068 -> 21.473,157.186 dashed
-- B
line 57.35,44.068 -> 57.35,157.186 dashed
-- 
rect x=52.35 y=75.774 w=10 h=81.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=157.186 w=22.946 h=33.068
text x=17 y=179.152 len=8.946 fs=14 "A"
rect x=45.8 y=157.186 w=23.1 h=33.068
text x=52.8 y=179.152 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
polygon 89.942,103.48,99.942,107.48,89.942,111.48,93.942,107.48
line 62.35,107.48 -> 95.942,107.48
text x=69.35 y=101.671 len=20.592 fs=13 "out"
polygon 32.473,135.186,22.473,139.186,32.473,143.186,28.473,139.186
line 26.473,139.186 -> 51.35,139.186
text x=38.473 y=133.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

`B ->] : out` at depth 1 starts on the bar's right edge (62.35 = C + 5), and its label moves with that end (69.35 = C + 5 + 7), unlike a left edge's. Both versions agree.

### T122. A return answering a found message goes back to the edge

```
$ plantuml -tsvg -pipe < t122-return-to-found.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
[-> B ++ : x
return y
@enduml
--- geometry
SVG 63 x 170
-- B
line 40.877,44.068 -> 40.877,125.48 dashed
-- 
rect x=35.877 y=75.774 w=10 h=31.706
rect x=29.327 y=10 w=23.1 h=33.068
text x=36.327 y=31.966 len=9.1 fs=14 "B"
rect x=29.327 y=125.48 w=23.1 h=33.068
text x=36.327 y=147.446 len=9.1 fs=14 "B"
polygon 23.877,71.774,33.877,75.774,23.877,79.774,27.877,75.774
line 10,75.774 -> 29.877,75.774
text x=17 y=69.965 len=6.877 fs=13 "x"
polygon 21,103.48,11,107.48,21,111.48,17,107.48
line 15,107.48 -> 34.877,107.48 dashed
text x=27.247 y=101.671 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

`return y` answers `[-> B ++ : x`. It is drawn dashed from 1 left of the bar's left edge (34.877) back to the left border (the tip at 11), and B's bar closes at it (31.706 tall). Both versions agree.

### T123. A bar across a `newpage` is clipped to each page

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out t123-bars-across-newpage.puml   # 1.2026.8 / 149874a, file mode, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
newpage
A -> B : y
B -> A -- : z
@enduml
--- t123-bars-across-newpage.svg (page 1)
SVG 79 x 149
-- A
line 21.473,44.068 -> 21.473,105.774 dashed
-- B
line 57.35,44.068 -> 57.35,105.774 dashed
-- 
rect x=52.35 y=75.774 w=10 h=30
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 fs=14 "B"
rect x=10 y=104.774 w=22.946 h=33.068
text x=17 y=126.74 fs=14 "A"
rect x=45.8 y=104.774 w=23.1 h=33.068
text x=52.8 y=126.74 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 fs=13 "x"
line 10,93.774 -> 68.9,93.774 dashed
--- t123-bars-across-newpage_001.svg (page 2)
SVG 79 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- B
line 57.35,44.068 -> 57.35,138.48 dashed
-- 
rect x=52.35 y=44.068 w=10 h=76.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 fs=14 "A"
rect x=45.8 y=138.48 w=23.1 h=33.068
text x=52.8 y=160.446 fs=14 "B"
line 10,54.068 -> 68.9,54.068 dashed
polygon 40.35,84.774,50.35,88.774,40.35,92.774,44.35,88.774
line 21.473,88.774 -> 46.35,88.774
text x=28.473 y=82.965 fs=13 "y"
polygon 32.473,116.48,22.473,120.48,32.473,124.48,28.473,120.48
line 26.473,120.48 -> 51.35,120.48
text x=38.473 y=114.671 fs=13 "z"
```

1.2026.3 does not paginate (T46), so this is 1.2026.8 alone, ruling I's. The bar is laid out once, over the whole body, and each page shows it clipped to that page: from the page's lifeline top to 1 past its end (`UClip`, T46). Page 1 draws it from message 1's arrow to 105.774, 30 tall. Page 2 draws it from that page's top (44.068) to message 3's arrow (120.48), 76.412 tall. A clipped bar is a shorter rect. A delay piece, drawn edge by edge, loses the edge the page clips (probe n12).

### T124. A destroy cross is drawn only on the page it falls on

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out t124-cross-across-newpage.puml   # 1.2026.8 / 149874a, file mode, exit 0
@startuml
!pragma teoz true
A -> B : x
newpage
A -> B : y
destroy B
@enduml
--- t124-cross-across-newpage.svg (page 1)
SVG 77 x 149
-- A
line 21.473,44.068 -> 21.473,105.774 dashed
-- B
line 54.496,44.068 -> 54.496,105.774 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 fs=14 "B"
rect x=10 y=104.774 w=22.946 h=33.068
text x=17 y=126.74 fs=14 "A"
rect x=42.946 y=104.774 w=23.1 h=33.068
text x=49.946 y=126.74 fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 fs=13 "x"
line 10,93.774 -> 66.046,93.774 dashed
--- t124-cross-across-newpage_001.svg (page 2)
SVG 77 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed
-- B
line 54.496,44.068 -> 54.496,96.774 dashed
line 45.496,79.774 -> 63.496,97.774
line 45.496,97.774 -> 63.496,79.774
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 fs=14 "A"
rect x=42.946 y=106.774 w=23.1 h=33.068
text x=49.946 y=128.74 fs=14 "B"
line 10,54.068 -> 66.046,54.068 dashed
polygon 42.496,84.774,52.496,88.774,42.496,92.774,46.496,88.774
line 21.473,88.774 -> 48.496,88.774
text x=28.473 y=82.965 fs=13 "y"
```

The cross, at message 2's arrow on page 2, is drawn there and not on page 1, which the clip would otherwise reach. A page shows a cross whose centre lies within its clip (probes n5, n6, n13). Created heads are not like this. 1.2026.8 draws a created head at its creation y and clips it, so the page before the create shows a 1-pixel sliver of it and the pages after show no head at all (probes n7, n8). The shard refuses a create in a diagram with `newpage` by name.

### T125. A lifeline command in a group makes its participant one of the group's

```
$ plantuml -tsvg -pipe < t125-activate-in-group.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant Bob
group g
A -> A : m1
activate Bob
end
@enduml
--- geometry
SVG 120 x 199
-- A
line 29,44.068 -> 29,154.48 dashed
-- Bob
line 79,44.068 -> 79,154.48 dashed
-- 
rect x=74 y=130.48 w=10 h=24
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len=8.946 fs=14 "A"
rect x=58.91 y=10 w=40.18 h=33.068
text x=65.91 y=31.966 len=26.18 fs=14 "Bob"
rect x=17.527 y=154.48 w=22.946 h=33.068
text x=24.527 y=176.446 len=8.946 fs=14 "A"
rect x=58.91 y=154.48 w=40.18 h=33.068
text x=65.91 y=176.446 len=26.18 fs=14 "Bob"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=87 h=74.412
text x=28 y=70.965 len=8.401 fs=13 "g"
line 29,109.48 -> 71,109.48
line 71,109.48 -> 71,122.48
line 30,122.48 -> 71,122.48
polygon 40,118.48,30,122.48,40,126.48,36,122.48
text x=36 y=103.671 len=19.591 fs=13 "m1"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=56.068 w=87 h=74.412
```

`activate Bob` inside the group, with no message of Bob's in it, still makes Bob one of the group's columns. The frame reaches Bob's bar (74..84) + 16 = 100, 21 right of Bob's lifeline, and Bob is not pushed past the frame (79, 50 right of A). Both versions agree, 1.2026.8 drawing the frame twice. Before 2026-10-11 the shard refused this. With the refusal lifted but no membership, it put Bob 37.09 further right.

### T126. A self-message at a bar opened before the group is framed where its loop is drawn

```
$ plantuml -tsvg -pipe < t126-self-at-bar-in-group.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
group g
B -> B : s
end
@enduml
--- geometry
SVG 148 x 231
-- A
line 21.473,44.068 -> 21.473,186.186 dashed
-- B
line 57.35,44.068 -> 57.35,186.186 dashed
-- 
rect x=52.35 y=75.774 w=10 h=110.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=186.186 w=22.946 h=33.068
text x=17 y=208.152 len=8.946 fs=14 "A"
rect x=45.8 y=186.186 w=23.1 h=33.068
text x=52.8 y=208.152 len=9.1 fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len=6.877 fs=13 "x"
path M41.35,87.774 L94.751,87.774 L94.751,97.48 L84.751,107.48 L41.35,107.48 L41.35,87.774
rect x=41.35 y=87.774 w=87 h=74.412
text x=56.35 y=102.671 len=8.401 fs=13 "g"
line 62.35,141.186 -> 104.35,141.186
line 104.35,141.186 -> 104.35,154.186
line 63.35,154.186 -> 104.35,154.186
polygon 73.35,150.186,63.35,154.186,73.35,158.186,69.35,154.186
text x=69.35 y=135.377 len=6.227 fs=13 "s"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 148 x 231
> SVG 140 x 231
< rect x=41.35 y=87.774 w=87 h=74.412
> rect x=41.35 y=87.774 w=79 h=74.412
> rect x=41.35 y=87.774 w=79 h=74.412
```

The loop of `B -> B : s` at depth 1 is drawn 5 right of a plain loop (T70), and 1.2026.8's frame follows the drawn loop: 63 right of B's lifeline, 5 more than a plain loop's frame. The bar was opened before the group, which for a message would not count (G4). For a self-message the loop's own drawn extent counts. 1.2026.3 frames it 8 wider still; the shard follows 1.2026.8, as slice 4 does for groups.

### T127. A self `++` in a group on the first column frames from the bar it opens

```
$ plantuml -tsvg -pipe < t127-self-pp-first-column-in-group.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
loop 2
Bob -> Bob ++ : s
end
@enduml
--- geometry
SVG 152 x 199
-- Bob
line 34,44.068 -> 34,154.48 dashed
-- 
rect x=29 y=122.48 w=10 h=32
rect x=13.91 y=10 w=40.18 h=33.068
text x=20.91 y=31.966 len=26.18 fs=14 "Bob"
rect x=13.91 y=154.48 w=40.18 h=33.068
text x=20.91 y=176.446 len=26.18 fs=14 "Bob"
path M13,56.068 L86.704,56.068 L86.704,65.774 L76.704,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=119.265 h=74.412
text x=28 y=70.965 len=28.704 fs=13 "loop"
text x=101.704 y=69.827 len=14.561 fs=11 "[2]"
line 34,109.48 -> 81,109.48
line 81,109.48 -> 81,122.48
line 40,122.48 -> 81,122.48
polygon 50,118.48,40,122.48,50,126.48,46,122.48
text x=46 y=103.671 len=6.227 fs=13 "s"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=56.068 w=119.265 h=74.412
```

The group opens Bob's bar, so the frame starts 16 left of the bar's left edge (29 - 16 = 13, 21 left of the lifeline), as a message's bar opened in a group does (D3, G1). Both versions agree.

### T128. A leftward self-message at a bar frames to the bar's right edge

```
$ plantuml -tsvg -pipe < t128-leftward-self-at-bar-in-group.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
group g
B <- B : s
end
@enduml
--- geometry
SVG 125 x 231
-- A
line 34,44.068 -> 34,186.186 dashed
-- B
line 84,44.068 -> 84,186.186 dashed
-- 
rect x=79 y=75.774 w=10 h=110.412
rect x=22.527 y=10 w=22.946 h=33.068
text x=29.527 y=31.966 len=8.946 fs=14 "A"
rect x=72.45 y=10 w=23.1 h=33.068
text x=79.45 y=31.966 len=9.1 fs=14 "B"
rect x=22.527 y=186.186 w=22.946 h=33.068
text x=29.527 y=208.152 len=8.946 fs=14 "A"
rect x=72.45 y=186.186 w=23.1 h=33.068
text x=79.45 y=208.152 len=9.1 fs=14 "B"
polygon 67,71.774,77,75.774,67,79.774,71,75.774
line 34,75.774 -> 73,75.774
text x=41 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=92 h=74.412
text x=28 y=102.671 len=8.401 fs=13 "g"
line 37,141.186 -> 78,141.186
line 37,141.186 -> 37,154.186
line 37,154.186 -> 77,154.186
polygon 67,150.186,77,154.186,67,158.186,71,154.186
text x=36 y=135.377 len=6.227 fs=13 "s"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 125 x 231
< line 34,44.068 -> 34,186.186 dashed
< line 34,75.774 -> 73,75.774
< line 37,141.186 -> 37,154.186
< line 37,141.186 -> 78,141.186
< line 37,154.186 -> 77,154.186
< line 84,44.068 -> 84,186.186 dashed
< path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774
< polygon 67,150.186,77,154.186,67,158.186,71,154.186
< polygon 67,71.774,77,75.774,67,79.774,71,75.774
< rect x=13 y=87.774 w=92 h=74.412
< rect x=22.527 y=10 w=22.946 h=33.068
< rect x=22.527 y=186.186 w=22.946 h=33.068
< rect x=72.45 y=10 w=23.1 h=33.068
< rect x=72.45 y=186.186 w=23.1 h=33.068
< rect x=79 y=75.774 w=10 h=110.412
< text x=28 y=102.671 fs=13 "g"
< text x=29.527 y=208.152 fs=14 "A"
< text x=29.527 y=31.966 fs=14 "A"
< text x=36 y=135.377 fs=13 "s"
< text x=41 y=69.965 fs=13 "x"
< text x=79.45 y=208.152 fs=14 "B"
< text x=79.45 y=31.966 fs=14 "B"
> SVG 134 x 231
> line 21.473,44.068 -> 21.473,186.186 dashed
> line 21.473,75.774 -> 82.473,75.774
> line 46.473,141.186 -> 46.473,154.186
> line 46.473,141.186 -> 87.473,141.186
> line 46.473,154.186 -> 86.473,154.186
> line 93.473,44.068 -> 93.473,186.186 dashed
> path M30.473,87.774 L83.874,87.774 L83.874,97.48 L73.874,107.48 L30.473,107.48 L30.473,87.774
> polygon 76.473,150.186,86.473,154.186,76.473,158.186,80.473,154.186
> polygon 76.473,71.774,86.473,75.774,76.473,79.774,80.473,75.774
> rect x=10 y=10 w=22.946 h=33.068
> rect x=10 y=186.186 w=22.946 h=33.068
> rect x=30.473 y=87.774 w=84 h=74.412
> rect x=30.473 y=87.774 w=84 h=74.412
> rect x=81.923 y=10 w=23.1 h=33.068
> rect x=81.923 y=186.186 w=23.1 h=33.068
> rect x=88.473 y=75.774 w=10 h=110.412
> text x=17 y=208.152 fs=14 "A"
> text x=17 y=31.966 fs=14 "A"
> text x=28.473 y=69.965 fs=13 "x"
> text x=45.473 y=102.671 fs=13 "g"
> text x=45.473 y=135.377 fs=13 "s"
> text x=88.923 y=208.152 fs=14 "B"
> text x=88.923 y=31.966 fs=14 "B"
```

`B <- B : s` at depth 1, with the bar opened before the group. 1.2026.8's frame reaches the bar's right edge + 16 (98.473 + 16, 21 right of B's lifeline), although the loop is drawn to the left. 1.2026.3 lays the whole diagram out differently; the shard follows 1.2026.8.

### T129. Three activations on one message nest, and the bars reach the canvas

```
$ plantuml -tsvg -pipe < t129-three-activations-on-one-message.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
Bob -> C ++ : m3
activate C
activate C
@enduml
--- geometry
SVG 104 x 138
-- Bob
line 30.09,44.068 -> 30.09,93.774 dashed
-- C
line 78.681,44.068 -> 78.681,93.774 dashed
-- 
rect x=73.681 y=75.774 w=10 h=18
-- 
rect x=78.681 y=75.774 w=10 h=18
-- 
rect x=83.681 y=75.774 w=10 h=18
rect x=10 y=10 w=40.18 h=33.068
text x=17 y=31.966 len=26.18 fs=14 "Bob"
rect x=67.257 y=10 w=22.848 h=33.068
text x=74.257 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=93.774 w=40.18 h=33.068
text x=17 y=115.74 len=26.18 fs=14 "Bob"
rect x=67.257 y=93.774 w=22.848 h=33.068
text x=74.257 y=115.74 len=8.848 fs=14 "C"
polygon 71.681,71.774,81.681,75.774,71.681,79.774,75.681,75.774
line 30.09,75.774 -> 77.681,75.774
text x=37.09 y=69.965 len=19.591 fs=13 "m3"
--- 1.2026.8: same geometry
```

`++` and two `activate C` lines attached to one message open three nested bars at its arrow (73.681, 78.681, 83.681). The canvas reaches the outer bar's right edge: 93.681 + 10, so 104 (`LiveBoxes.getMaxPosition`, C + 5 maxDepth), past C's head (90.105 + 10, so 101). Both versions agree. With a note between the message and a later `activate` line, 1.2026.8 opens that bar elsewhere (probes m7, d272, d348), which no rule here explains, and the shard refuses it by name.

### T130. An activation on the later message of an `&` pair counts at the earlier one

```
$ plantuml -tsvg -pipe < t130-activate-on-parallel-pair.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
A -> Bob : p
& Bob -> C : q
activate Bob
@enduml
--- geometry
SVG 126 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed
-- Bob
line 63.036,44.068 -> 63.036,93.774 dashed
-- 
rect x=58.036 y=75.774 w=10 h=18
-- C
line 104.55,44.068 -> 104.55,93.774 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=40.18 h=33.068
text x=49.946 y=31.966 len=26.18 fs=14 "Bob"
rect x=93.126 y=10 w=22.848 h=33.068
text x=100.126 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len=8.946 fs=14 "A"
rect x=42.946 y=93.774 w=40.18 h=33.068
text x=49.946 y=115.74 len=26.18 fs=14 "Bob"
rect x=93.126 y=93.774 w=22.848 h=33.068
text x=100.126 y=115.74 len=8.848 fs=14 "C"
polygon 46.036,71.774,56.036,75.774,46.036,79.774,50.036,75.774
line 21.473,75.774 -> 52.036,75.774
text x=28.473 y=69.965 len=7.995 fs=13 "p"
polygon 92.55,71.774,102.55,75.774,92.55,79.774,96.55,75.774
line 68.036,75.774 -> 98.55,75.774
text x=75.036 y=69.965 len=7.995 fs=13 "q"
--- 1.2026.8: same geometry
```

`activate Bob` attaches to `& Bob -> C : q`, the last message. 1.2026.8 and 1.2026.3 both count it at `A -> Bob : p` as well, since `LiveBoxes.getLevelAt` counts a life event of a message parallel with the one it measures. So p's arrow ends on the new bar's left edge (tip 56.036, 7 left of Bob's lifeline), not on the lifeline. q starts on the bar's right edge (68.036), as any message at a bar does.

### T131. A message between a loose deactivate and an activate makes the activate an ordinary one

```
$ plantuml -tsvg -pipe < t131-loose-with-message-between.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> A : q
deactivate B
A -> C ++ : z
activate B
A -> B : y
@enduml
--- geometry
SVG 126 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 71.473,44.068 -> 71.473,170.186 dashed
-- 
rect x=66.473 y=128.48 w=10 h=41.706
-- C
line 104.447,44.068 -> 104.447,170.186 dashed
-- 
rect x=99.447 y=120.48 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len=9.1 fs=14 "B"
rect x=93.023 y=170.186 w=22.848 h=33.068
text x=100.023 y=192.152 len=8.848 fs=14 "C"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=7.995 fs=13 "q"
polygon 87.447,116.48,97.447,120.48,87.447,124.48,91.447,120.48
line 21.473,120.48 -> 93.447,120.48
text x=28.473 y=114.671 len=6.11 fs=13 "z"
polygon 54.473,148.186,64.473,152.186,54.473,156.186,58.473,152.186
line 21.473,152.186 -> 60.473,152.186
text x=28.473 y=146.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

`A -> C ++ : z` lies between the loose `deactivate B` and `activate B`, so `activate B` opens B's bar at its own line (128.48, 8 below z's arrow), as any standalone `activate` does, and not at `A -> B : y` as T105's rule would. Both versions agree. A plain message, a return, a note, a divider or a gap between does the same (probes v6, v7, v9, v11). Only life-event lines between keep the loose start (T133). A group edge between is not measured, and the shard refuses it by name. An `activate` straight after a delay is refused by both oracles.

### T132. A loose bar whose start message opens its own bar is passed over

```
$ plantuml -tsvg -pipe < t132-loose-start-with-pp.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : q
deactivate B
activate B
A -> B ++ : y
B -> A : w
@enduml
--- geometry
SVG 94 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- B
line 71.473,44.068 -> 71.473,170.186 dashed
-- 
rect x=66.473 y=101.774 w=10 h=68.412
-- 
rect x=71.473 y=120.48 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len=9.1 fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=7.995 fs=13 "q"
polygon 59.473,116.48,69.473,120.48,59.473,124.48,63.473,120.48
line 21.473,120.48 -> 65.473,120.48
text x=28.473 y=114.671 len=6.63 fs=13 "y"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186
line 26.473,152.186 -> 70.473,152.186
text x=38.473 y=146.377 len=10.218 fs=13 "w"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< -- 
< rect x=66.473 y=101.774 w=10 h=68.412
```

The loose bar would start at `A -> B ++ : y`, but that message opens a bar of its own, and 1.2026.8 draws only that one, at level 2 (71.473, centred 5 right of B). The loose bar's level is never drawn. A self `++` of B before the start does the same (probes lj3, lj5), and so does a restarted bar (T116's shape with `A -> B ++`, probe i7k). 1.2026.3 instead draws the loose bar from the `activate` line. A second `activate` line before the start draws one bar at another level (probe v2), which no rule here explains, so the shard refuses it by name.

### T133. Life-event lines between keep the loose start

```
$ plantuml -tsvg -pipe < t133-loose-with-other-activate-between.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> A : q
deactivate B
activate C
activate B
A -> B : y
@enduml
--- geometry
SVG 126 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed
-- B
line 71.473,44.068 -> 71.473,138.48 dashed
-- 
rect x=66.473 y=101.774 w=10 h=36.706
-- C
line 104.447,44.068 -> 104.447,138.48 dashed
-- 
rect x=99.447 y=96.774 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len=9.1 fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len=8.946 fs=14 "A"
rect x=59.923 y=138.48 w=23.1 h=33.068
text x=66.923 y=160.446 len=9.1 fs=14 "B"
rect x=93.023 y=138.48 w=22.848 h=33.068
text x=100.023 y=160.446 len=8.848 fs=14 "C"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774
text x=28.473 y=69.965 len=7.995 fs=13 "q"
polygon 54.473,116.48,64.473,120.48,54.473,124.48,58.473,120.48
line 21.473,120.48 -> 60.473,120.48
text x=28.473 y=114.671 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< rect x=66.473 y=101.774 w=10 h=36.706
> rect x=66.473 y=120.48 w=10 h=18
```

`activate C` between the loose `deactivate B` and `activate B` is a life-event line, not a tile, so B's bar still starts at the next message involving B (`A -> B : y`, 120.48, 18 tall), under 1.2026.8 and Paul's ruling. 1.2026.3 opens it at the line (101.774).

### T134. A bar opened in a group on top of one already open frames at its own depth

```
$ plantuml -tsvg -pipe < t134-nested-bar-in-group.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
group g
A -> B ++ : y
end
@enduml
--- geometry
SVG 110 x 218
-- A
line 29,44.068 -> 29,173.186 dashed
-- B
line 64.877,44.068 -> 64.877,173.186 dashed
-- 
rect x=59.877 y=75.774 w=10 h=97.412
-- 
rect x=64.877 y=141.186 w=10 h=32
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len=8.946 fs=14 "A"
rect x=53.327 y=10 w=23.1 h=33.068
text x=60.327 y=31.966 len=9.1 fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len=8.946 fs=14 "A"
rect x=53.327 y=173.186 w=23.1 h=33.068
text x=60.327 y=195.152 len=9.1 fs=14 "B"
polygon 47.877,71.774,57.877,75.774,47.877,79.774,51.877,75.774
line 29,75.774 -> 53.877,75.774
text x=36 y=69.965 len=6.877 fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774
rect x=13 y=87.774 w=77.877 h=61.412
text x=28 y=102.671 len=8.401 fs=13 "g"
polygon 52.877,137.186,62.877,141.186,52.877,145.186,56.877,141.186
line 29,141.186 -> 58.877,141.186
text x=36 y=135.377 len=6.63 fs=13 "y"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
> rect x=13 y=87.774 w=77.877 h=61.412
```

B's first bar was open when the group started (G4: that alone widens nothing). The group's `A -> B ++ : y` opens a second bar on top of it, at C + 5 (64.877..74.877). The frame reaches that bar's right edge + 16 (90.877, 26 right of the lifeline), the depth 2 the bar is drawn at, not only the 1 level the group added. Both versions agree; burl-ff's d363 and d689 are this shape.

### T135. A bar opened in a group pushes the next column by its depth

```
$ plantuml -tsvg -pipe < t135-bar-in-group-pushes-next.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
group g
A -> B ++ : y
end
B -> C : z
@enduml
--- geometry
SVG 120 x 218
-- A
line 29,44.068 -> 29,173.186 dashed
-- B
line 64.63,44.068 -> 64.63,173.186 dashed
-- 
rect x=59.63 y=109.48 w=10 h=63.706
-- C
line 97.604,44.068 -> 97.604,173.186 dashed
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len=8.946 fs=14 "A"
rect x=53.08 y=10 w=23.1 h=33.068
text x=60.08 y=31.966 len=9.1 fs=14 "B"
rect x=86.18 y=10 w=22.848 h=33.068
text x=93.18 y=31.966 len=8.848 fs=14 "C"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len=8.946 fs=14 "A"
rect x=53.08 y=173.186 w=23.1 h=33.068
text x=60.08 y=195.152 len=9.1 fs=14 "B"
rect x=86.18 y=173.186 w=22.848 h=33.068
text x=93.18 y=195.152 len=8.848 fs=14 "C"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068
rect x=13 y=56.068 w=72.63 h=61.412
text x=28 y=70.965 len=8.401 fs=13 "g"
polygon 47.63,105.48,57.63,109.48,47.63,113.48,51.63,109.48
line 29,109.48 -> 53.63,109.48
text x=36 y=103.671 len=6.63 fs=13 "y"
polygon 85.604,151.186,95.604,155.186,85.604,159.186,89.604,155.186
line 69.63,155.186 -> 91.604,155.186
text x=76.63 y=149.377 len=6.11 fs=13 "z"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 120 x 218
> SVG 128 x 218
> line 106.054,44.068 -> 106.054,173.186 dashed
< line 69.63,155.186 -> 91.604,155.186
< line 97.604,44.068 -> 97.604,173.186 dashed
> line 69.63,155.186 -> 100.054,155.186
< polygon 85.604,151.186,95.604,155.186,85.604,159.186,89.604,155.186
> polygon 94.054,151.186,104.054,155.186,94.054,159.186,98.054,155.186
> rect x=13 y=56.068 w=72.63 h=61.412
< rect x=86.18 y=10 w=22.848 h=33.068
< rect x=86.18 y=173.186 w=22.848 h=33.068
> rect x=94.63 y=10 w=22.848 h=33.068
> rect x=94.63 y=173.186 w=22.848 h=33.068
> text x=101.63 y=195.152 fs=14 "C"
> text x=101.63 y=31.966 fs=14 "C"
< text x=93.18 y=195.152 fs=14 "C"
< text x=93.18 y=31.966 fs=14 "C"
```

The group's `A -> B ++` opens a bar on B, and 1.2026.8 starts the next column 25 right of that bar's edge, not of B's lifeline: C's head at 94.63 = 64.63 + 5 + 25 (measured; the Java was not read for this). 1.2026.3 puts it at 86.18. **Before 2026-10-11 the shard drew C at 91.401, matching neither version**: a silent wrong picture on master in any group whose message opens a bar on its rightmost column. The shard follows 1.2026.8 for groups (ruling I, slice 4).

### T136. A self-message in a group frames to the bars its participant opens anywhere

```
$ plantuml -tsvg -pipe < t136-self-in-group-later-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant C
alt c
C --> C : a long self label
end
A -> C ++ : m2
@enduml
--- geometry
SVG 220 x 231
-- A
line 21.473,44.068 -> 21.473,186.186 dashed
-- C
line 70.064,44.068 -> 70.064,186.186 dashed
-- 
rect x=65.064 y=168.186 w=10 h=18
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=58.64 y=10 w=22.848 h=33.068
text x=65.64 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=186.186 w=22.946 h=33.068
text x=17 y=208.152 len=8.946 fs=14 "A"
rect x=58.64 y=186.186 w=22.848 h=33.068
text x=65.64 y=208.152 len=8.848 fs=14 "C"
path M54.064,56.068 L115.623,56.068 L115.623,65.774 L105.623,75.774 L54.064,75.774 L54.064,56.068
rect x=54.064 y=56.068 w=146.394 h=74.412
text x=69.064 y=70.965 len=16.559 fs=13 "alt"
text x=130.623 y=69.827 len=13.549 fs=11 "[c]"
line 70.064,109.48 -> 112.064,109.48 dashed
line 112.064,109.48 -> 112.064,122.48 dashed
line 71.064,122.48 -> 112.064,122.48 dashed
polygon 81.064,118.48,71.064,122.48,81.064,126.48,77.064,122.48
text x=77.064 y=103.671 len=95.394 fs=13 "a long self label"
polygon 53.064,164.186,63.064,168.186,53.064,172.186,57.064,168.186
line 21.473,168.186 -> 59.064,168.186
text x=28.473 y=162.377 len=19.591 fs=13 "m2"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 220 x 231
> SVG 213 x 231
< rect x=54.064 y=56.068 w=146.394 h=74.412
> rect x=54.064 y=56.068 w=139.394 h=74.412
> rect x=54.064 y=56.068 w=139.394 h=74.412
```

C has no bar while the group draws its loop, but `A -> C ++` after the group opens one, and 1.2026.8 frames the loop as if from that bar: the frame reaches 193.458, C + 5 + the loop's label end (123.394 right of C), where it would reach 118.394 with no bar anywhere. Read off source at the v1.2026.8 tag: `CommunicationTileSelf.getDrawnMaxX` is `posC2` plus the loop's drawn width, and `posC2` is C + `LiveBoxes.getMaxPosition`, which is 5 times the participant's maxDepth over the whole diagram. A leftward loop's frame reaches `posC2` too (probes l1-l4). 1.2026.3 lays the frame out differently, and the shard follows 1.2026.8 for groups (ruling I, slice 4). **Before 2026-10-11 the shard framed at the depth at the loop**: a silent wrong picture on master (burl-ff's delay d592, `g3`).

### T137. A bar closed on a message that opens one ends with it

```
$ plantuml -tsvg -pipe < t137-outer-bar-closed-with-own.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
Bob -> C ++ : m4
Bob -> C ++ : m7
deactivate C
deactivate C
@enduml
--- geometry
SVG 101 x 170
-- Bob
line 30.09,44.068 -> 30.09,125.48 dashed
-- C
line 78.681,44.068 -> 78.681,125.48 dashed
-- 
rect x=73.681 y=75.774 w=10 h=44.706
-- 
rect x=78.681 y=107.48 w=10 h=13
rect x=10 y=10 w=40.18 h=33.068
text x=17 y=31.966 len=26.18 fs=14 "Bob"
rect x=67.257 y=10 w=22.848 h=33.068
text x=74.257 y=31.966 len=8.848 fs=14 "C"
rect x=10 y=125.48 w=40.18 h=33.068
text x=17 y=147.446 len=26.18 fs=14 "Bob"
rect x=67.257 y=125.48 w=22.848 h=33.068
text x=74.257 y=147.446 len=8.848 fs=14 "C"
polygon 61.681,71.774,71.681,75.774,61.681,79.774,65.681,75.774
line 30.09,75.774 -> 67.681,75.774
text x=37.09 y=69.965 len=19.591 fs=13 "m4"
polygon 66.681,103.48,76.681,107.48,66.681,111.48,70.681,107.48
line 30.09,107.48 -> 72.681,107.48
text x=37.09 y=101.671 len=19.591 fs=13 "m7"
--- 1.2026.8: same geometry
```

The second `Bob -> C ++` opens C's inner bar, and both `deactivate C` lines attach to it: the first closes the inner bar (13 tall, the usual close at the step it opened), the second the outer one. Both versions end the outer bar where the inner one ends, 120.48, not at the arrow (107.48). The same holds when the message is a self-message, whose return leg is then drawn as with one `deactivate` (probes k1, k11, k13). **Before 2026-10-11 the shard ended the outer bar at the arrow and drew the loop's return leg one level out**: a silent wrong picture on master (burl-ff's delay d376).

### T138. A lifeline command in a nested group clears the lifeline before it

```
$ plantuml -tsvg -pipe < t138-lifeline-command-nested-group.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant Bob
group g
group h
activate Bob
end
end
@enduml
--- geometry
SVG 156 x 202
-- A
line 21.473,44.068 -> 21.473,157.48 dashed
-- Bob
line 63.036,44.068 -> 63.036,157.48 dashed
-- 
rect x=58.036 y=119.48 w=10 h=38
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=42.946 y=10 w=40.18 h=33.068
text x=49.946 y=31.966 len=26.18 fs=14 "Bob"
rect x=10 y=157.48 w=22.946 h=33.068
text x=17 y=179.446 len=8.946 fs=14 "A"
rect x=42.946 y=157.48 w=40.18 h=33.068
text x=49.946 y=179.446 len=26.18 fs=14 "Bob"
path M23.036,56.068 L76.437,56.068 L76.437,65.774 L66.437,75.774 L23.036,75.774 L23.036,56.068
rect x=23.036 y=56.068 w=113.44 h=77.412
text x=38.036 y=70.965 len=8.401 fs=13 "g"
path M42.036,89.774 L95.476,89.774 L95.476,99.48 L85.476,109.48 L42.036,109.48 L42.036,89.774
rect x=42.036 y=89.774 w=69.44 h=29.706
text x=57.036 y=104.671 len=8.44 fs=13 "h"
--- 1.2026.8 differs (sorted; < 1.2026.3, > 1.2026.8)
< SVG 156 x 202
> SVG 169 x 202
< line 63.036,44.068 -> 63.036,157.48 dashed
< path M23.036,56.068 L76.437,56.068 L76.437,65.774 L66.437,75.774 L23.036,75.774 L23.036,56.068
< path M42.036,89.774 L95.476,89.774 L95.476,99.48 L85.476,109.48 L42.036,109.48 L42.036,89.774
> line 76.473,44.068 -> 76.473,157.48 dashed
> path M36.473,56.068 L89.874,56.068 L89.874,65.774 L79.874,75.774 L36.473,75.774 L36.473,56.068
> path M55.473,89.774 L108.913,89.774 L108.913,99.48 L98.913,109.48 L55.473,109.48 L55.473,89.774
< rect x=23.036 y=56.068 w=113.44 h=77.412
< rect x=42.036 y=89.774 w=69.44 h=29.706
< rect x=42.946 y=10 w=40.18 h=33.068
< rect x=42.946 y=157.48 w=40.18 h=33.068
< rect x=58.036 y=119.48 w=10 h=38
> rect x=36.473 y=56.068 w=113.44 h=77.412
> rect x=36.473 y=56.068 w=113.44 h=77.412
> rect x=55.473 y=89.774 w=69.44 h=29.706
> rect x=55.473 y=89.774 w=69.44 h=29.706
> rect x=56.383 y=10 w=40.18 h=33.068
> rect x=56.383 y=157.48 w=40.18 h=33.068
> rect x=71.473 y=119.48 w=10 h=38
< text x=38.036 y=70.965 fs=13 "g"
< text x=49.946 y=179.446 fs=14 "Bob"
< text x=49.946 y=31.966 fs=14 "Bob"
< text x=57.036 y=104.671 fs=13 "h"
> text x=51.473 y=70.965 fs=13 "g"
> text x=63.383 y=179.446 fs=14 "Bob"
> text x=63.383 y=31.966 fs=14 "Bob"
> text x=70.473 y=104.671 fs=13 "h"
```

1.2026.8 keeps Bob's bar 50 right of A's lifeline, 25 per nesting level, as a self-message's loop or a note in the group would (Bob 55 right of A, where 1.2026.3 and the shard before 2026-10-11 put it 41.563 right). Inside one group the default spacing already clears it, so only nesting shows it. The shard follows 1.2026.8 for groups (ruling I).

A lifeline command after a group start or an `else`, which the fold anchors on the message before the group, is drawn by both versions at its own place in the group (probes ga1, ga2, ga5, ga9, gd2, gd4). It was refused by name until 2026-11-07, and is now drawn as past a gap (T196). A `destroy` there is still refused: "a destroy after a group start or else, on the message before it".

### T139. A self `++--` is a self `++` then a `deactivate`

```
$ plantuml -tsvg -pipe < t139-self-plusminus-at-bar.puml   # 1.2026.3, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
activate A
A -> A ++-- : s
A -> B : y
@enduml
--- geometry
SVG 104 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed
-- 
rect x=16.473 y=75.774 w=10 h=94.412
-- 
rect x=21.473 y=120.48 w=10 h=13
-- B
line 81.473,44.068 -> 81.473,170.186 dashed
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len=8.946 fs=14 "A"
rect x=69.923 y=10 w=23.1 h=33.068
text x=76.923 y=31.966 len=9.1 fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len=8.946 fs=14 "A"
rect x=69.923 y=170.186 w=23.1 h=33.068
text x=76.923 y=192.152 len=9.1 fs=14 "B"
polygon 69.473,71.774,79.473,75.774,69.473,79.774,73.473,75.774
line 26.473,75.774 -> 75.473,75.774
text x=33.473 y=69.965 len=6.877 fs=13 "x"
line 26.473,107.48 -> 73.473,107.48
line 73.473,107.48 -> 73.473,120.48
line 32.473,120.48 -> 73.473,120.48
polygon 42.473,116.48,32.473,120.48,42.473,124.48,38.473,120.48
text x=38.473 y=101.671 len=6.227 fs=13 "s"
polygon 69.473,148.186,79.473,152.186,69.473,156.186,73.473,152.186
line 26.473,152.186 -> 75.473,152.186
text x=33.473 y=146.377 len=6.63 fs=13 "y"
--- 1.2026.8: same geometry
```

At a bar opened by `activate A`, `A -> A ++-- : s` opens a second bar at the return leg and closes it at once: 13 tall from 120.48 at C, with the outer bar left open. Both versions draw it exactly as `A -> A ++ : s` then `deactivate A` (the 13-tall same-step close, T66). The same holds at depth 0, at depth 2, leftward, dashed, after a delay, and twice in a row (probes s0-s19). It holds in a group and a loop as well, where 1.2026.3 lays the frame out differently and the shard follows 1.2026.8. It also holds over all 25 of burl-ff's delay diagrams that carry a self `++--`, 1.2026.8 drawing the two spellings byte-for-byte alike. `spec/self_plusminus_spec.cr` holds the shard to the same equivalence. The reverse order, `--++`, is not this: 1.2026.8 draws its loop unshifted and starts its bar 8 below the return leg (s18), as T188 sets out.

**A leftward self-message opening two bars, or opening or closing a bar three deep** (2026-10-14, probes c4, c5, d1-d5; burl-ff's u6f f452 and its A1, ng g297, g405 and five more; drawn since 2026-11-06, T185):
- Opening a third bar: `activate Bob` / `A -> Bob : x` / `activate Bob` / `Bob <- Bob ++ : m5` ends the loop's outgoing leg at 59 in 1.2026.8, 6 left of the lifeline at 65, however many bars are open before it. The depth after the message would put it 5 further right for each bar past two. x's own arrow is drawn alike in both.
- **Closing one:** `activate B` / `B -> B ++ : in1` / `activate B` / `B <- B : left` / `deactivate B`. The loop's return tip is at 58 in 1.2026.8, 7 left of the lifeline at 65, whenever two or more bars are open before it.
- **Opening two bars at once, at any depth** (burl-ff's A2, b6 x1-x3, bb b266): `A <- A : left` / `activate A` / `activate A` ends the loop at 53 in 1.2026.8, where one activation does.
- All three are `drawLeftSide`'s branches (T185), and the shard draws them as the jar does. Closing two bars at once stays refused, as "a self-message at an activation bar, a create or a destroy", in both directions.

### T140. A page draws the lifeline pieces of every page, clipped

```
$ plantuml -tsvg -o out t140-delay-before-newpage.puml   # 1.2026.8 jar, file mode, exit 0; page 2 (t140_001.svg)
@startuml
!pragma teoz true
A -> B : x
...
newpage
A -> B : y
@enduml
--- page 2, each column's lifeline elements in document order
<g><title>A</title></g>
<line x1="21.473" y1="44.068" x2="21.473" y2="44.068" style="...stroke-dasharray:1,4;"/>
<g><title>A</title><rect x="17.973" y="44.068" width="8" height="62.706" .../><line x1="21.473" y1="44.068" x2="21.473" y2="106.774" style="...stroke-dasharray:5,5;"/></g>
<g><title>B</title></g>
<line x1="54.496" y1="44.068" x2="54.496" y2="44.068" style="...stroke-dasharray:1,4;"/>
<g><title>B</title><rect x="50.996" y="44.068" width="8" height="62.706" .../><line x1="54.496" y1="44.068" x2="54.496" y2="106.774" style="...stroke-dasharray:5,5;"/></g>
```

Read off source at the v1.2026.8 tag. `PlayingSpaceWithParticipants.drawU` draws every lifeline with the diagram's full height on every page, under a `UClip` from the page's start (the newpage tile's top) to 1 past its end. `MutingLine.drawLine` cuts a lifeline's alive span, from its create to its destroy, at each delay lying wholly inside it. `UClip` then trims each piece:
- **A rect** whose clipped height is 0 or less is dropped (`DriverRectangleSvg`). A solid piece wholly on another page still opens its titled group, which comes out empty.
- **A vertical line with both ends outside** is dropped if both clamp to one point. With one end inside, an end on the clip's edge included, the line is clamped, so it can be zero-length (`UClip.getClippedLine`).

So here A's piece above the delay leaves an empty group. The delay, which ends on page 2's first row, leaves a zero-length dotted line there. A destroyed lifeline whose destroy is the last row before the `newpage` leaves its group holding a zero-length line (probe z6). None of it shows, but each one is an element of the oracle's page.

The shard draws the same, recorded in `spec/fixtures/pages/` and held by `spec/pages_spec.cr`. **Before 2026-10-11 it drew only the pieces on the page.** 129 pages of a 240-diagram multi-page fuzz go from differing to equal 1.2026.8's element list, and none the other way.

**An activation bar's pieces are drawn the same way** (T144): `LiveBoxesDrawer` draws every bar on every page, clipped, so a bar piece on another page leaves an empty untitled group. When this row was first written (2026-10-11, before T144) the shard dropped such a piece, and that was the only difference on 40 of the fuzz's still-differing pages without groups. Another 34 differed then only in how an empty title is written: the shard writes `<title/>` and 1.2026.8 writes `<title></title>`.

### T141. A plain message in nested groups pushes the next column only through its lifeline

Both versions draw the scenario's `B -> B` / `loop` / `C -> B` / `group` / `D -> B` / `end` / `end` / `A -> D` with A 53.159 right of D (207 wide). A message in a group that opens no bar counts toward the next column only through its lifelines, at the top level (T41). Inside a nested group it does not push 25 a level. A message that opens a bar does push 25 past the bar, a level at a time: `group` / `group` / `A -> B ++` / `end` / `end` / `B -> C` puts C's head 50 past B's bar edge (nb1). A bar on the left end alone does not push either: `group` / `group` / `B -> A ++` puts C 55.502 right of B under 1.2026.8 (burl-ff's npz n181, reduced). **The shard pushed a plain message too between 2026-10-11's line-17 commit and its fix**, drawing D's column 8 to the right (burl-ff's act_min607 and act_min735, 2026-10-11).

### T142. A divider is sized with the trailing spaces it keeps

`== sect ==` boxes "sect" plus one space (43.497), and each further space before the closing `==` widens the box by a space (46.877, 50.257, 53.637 for two, three, four). Leading spaces count for nothing. The text is drawn trimmed, at the same x. Both versions agree (probes v0-v6, 2026-10-11). **Before 2026-10-11 the shard trimmed the spaces before sizing** (burl-ff's u8f `== sect  ==`, with or without any activation).

**The space counted is the label's own, not one added** (corrected 2026-10-15, plan 318, lane-puml-divider; corpus c0494). Every v0-v6 probe had a space before the closing `==`, which is why "plus one space" fit them. The rule in the source (v1.2026.8 / `149874a`): `CommandDivider`'s regex is `==`, spaces, a greedy `(.*)`, spaces, `==` (`CommandDivider.java:56-62`). The greedy group keeps every trailing space and the leading spaces go to the first spaces. The label goes to the divider as written (`Display.getWithNewlines`, `:84`). `ComponentRoseDivider` sizes its box as `getTextWidth + 6` from that label (`ComponentRoseDivider.java:88-99`) and draws the text trimmed. So the box is the text plus its trailing spaces, and a label with none is the text alone. Measured on the 1.2026.8 jar, 1.2026.3 alike, the box's width (`A -> B : m1` / the divider / `A -> B : m3`):
- `==tight==` 44.8 and `== tight==` 44.8: the text, 30.8, + 14.
- `==tight ==` 48.18, one space more (3.38).
- `== spaced ==` 62.9: `spaced` (45.52) + one space + 14.
- `==  two  ==` 44.755: `two` (23.995) + two spaces + 14.
- `==a b==` 33.481, at x 26.567: `a b` (19.481) + 14.
- `==   lead==` 41.599 at x 22.507, as `==lead==`: the leading spaces go to the first `spaces`, and a box narrower than the diagram is centred. `==   lead   ==` 51.739, three spaces more.
Until this, the shard sized every divider with at least one space, so `==tight==`, `== tight==`, `==a b==`, `==lead==` and `==   lead==` were 3.38 too wide (48.18, 48.18, 36.86, 44.979, 44.979).

**A tab after the label is refused by name** (2026-10-16, plan 318, lane-puml-dividertab; burl-ff's break pass on lane-puml-divider). 1.2026.8 expands a tab before the closing `==` to its next tab stop and sizes the box with it: `== sect<TAB>==` is 75.04 wide, and `== sect <TAB>==` 102.08. The shard counted only spaces (`kept_spaces`) and `text_trim` dropped the tab, so it drew both 74.117 wide. The tab stops are not measured, so `a tab after a divider's label` is refused at its line. A tab inside the label is refused already (the width tables have no U+0009), and a leading tab goes to the regex's first spaces and is drawn right. 61 pages of burl-ff's set (seed 4949, plantuml.burl note 38) drew wrong this way, and no page that drew right has a trailing tab.

**A control character after the label widens the box, and is not drawn** (2026-11-07, plan 318, BUG SVGDIVTRIM; found by lane-puml-txtdivws's 260 probes). `CommandDivider`'s group keeps every character before the closing `==`, and 1.2026.8 sizes the box with all of them while drawing the text without them (measured off its SVG, not read in its source). No face in its composite maps VT, FF or U+0001 to U+001F (read off each face's `cmap`), so each one is measured as Noto Sans's glyph 0 (600 units), emboldened by size / 32: 8.206 at 13 pt bold. Under `A -> B : m` / the divider / `A -> B : n`, 1.2026.8 draws:
- `==d==` 22.401 wide, and `==d<VT>==` 30.608. FF, U+0001, U+0008, U+000E, U+001B and U+001C to U+001F give 30.608 too.
- `==d<VT><VT>==` 38.814, two glyph 0s.
- `== d<VT> ==` and `== d <VT>==` 33.988: a space counts its own 3.38 wherever it falls after the text. `==<FF>d<FF>==` 30.608: a leading control goes to the first `spaces`.
- `== d<VT> <VT> ==` 45.574, two glyph 0s and two spaces.
- `==d<NUL>==` 22.401: Noto Sans maps U+0000 to an advance of 0, which bold does not widen.
- `==d<CR>==`: 1.2026.8 refuses the diagram, and the shard draws it 22.401 wide (plan 318 backlog).
The text drawn is `d` in every case. Until this, the shard counted only the spaces after the last character that was not one (`kept_spaces`), so it drew all of these 22.401 wide and `== d<VT> ==` 25.781. A control inside the label is still refused by the width tables, which have no glyph for it.

### T143. A destroy after a gap

`A -> B : x` / `|||` / `destroy B`: 1.2026.8 draws no cross at `x`, though the fold attaches the destroy to it (x1, x3, x5, x7; 1.2026.3 lays this out otherwise). At a bar, 1.2026.8 runs the bar on to the destroy, 33 tall in x8, x9 and x10, where T50 drops it. This was refused by name, "a destroy after a ||| gap, at an activation bar", until T199 placed that end at the destroy line. **Before 2026-10-11 the shard drew the cross**, a silent wrong picture on master.

The other lifeline commands after a gap, measured 2026-10-14 against 1.2026.8 (probes e1-e4, f1-f7, h1-h7; burl-ff's u8f f294 and np508). The fold attaches each one to the message before the gap, and 1.2026.8 places some of them at their own place after it:
- **An `activate` after a `|||` or `||N||` gap or a `ref`:** 1.2026.8 opens the bar after them. `A -> Bob : m5` / `||45||` / `activate Bob` ends m5's arrow on the lifeline (64.064, not 59.064) and starts the bar 53 lower. Both versions agree, and master drew it at m5, a silent wrong picture.
- **A `deactivate` after them, of a bar open across the message before:** 1.2026.8 runs the bar on to the `deactivate`. `A -> C : m10` / `activate C` / `C -> A : m11` / `|||` / `deactivate C` draws a bar 64.706 tall, where master drew 31.706.
- **Drawn as before:** a `deactivate` of a bar that the message itself opened (`A -> Bob ++ : m5` / `|||` / `deactivate Bob`), a `deactivate` with nothing open, and a divider or a note between.

The first two are drawn as 1.2026.8 draws them, by A10's rule for a command past a gap or a ref, and T186 holds the transcripts. Across a group start, an `else` or a `newpage` the same commands are drawn by the same rule (T196).

**A `destroy` after a note, on a message that opens the destroyed participant's bar** (2026-10-14, probes n1-n5; burl-ff's ng g28). `A -> B ++ : m` / `note over A : n` / `destroy B`: 1.2026.8 keeps the bar, 45.706 tall, where the shard drops it as T50 does. This was already wrong on master. It is drawn with no note, with a message between, with no bar, and with a `deactivate`. Refused by name: "a destroy after a note, on a message that opens its bar".

### T144. A page clips each bar primitive

On a page of a `newpage` diagram, 1.2026.8 draws every bar of the whole diagram, and its `UClip` trims each primitive (`LiveBoxesDrawer`, `UClip`, read at the v1.2026.8 tag and 1.2026.3's klimt):
- a rect clipped to 0 or less is dropped;
- a horizontal edge with both ends outside is dropped;
- a vertical edge is clamped.

So `A -> B : m0` / `activate B` / `newpage` / `...` / `A -> B : m1` draws, on page 1, the piece the page-2 delay cuts: a rect 29 tall with its left, right and top edges and no bottom. Before 2026-10-11 it was a plain rect 30 tall (np123, np216, np513, f254 of burl-ff's sets, each equal to 1.2026.8 now).

**Refused by name with these, each measured to draw wrong on master with no activation at all, or under one:**
- "a ref first on a page after a newpage": the ref leaves a 1-px sliver of its frame on the page before, because 1.2026.8 draws every tile on every page. Drawn since lane-puml-pageclip (T191);
- "a note on a message whose !! destroys a participant": the lifeline cut is 6 lower, and the note is placed otherwise (dn1, dn2). Drawn since lane-puml-notepos (A13c, T168): the 6 is the note's row;
- "a destroy before any message, with something between it and its activate": 1.2026.8 draws the bar to the destroy (f252, f489);
- "a standalone activate straight after a destroy attached to nothing" (f199).

### T145. A right note on a message clears the bars on its right end

`A -> B ++ : x` / `A -> B ++ : y` / `A -> B : m` / `note right : arr`: both versions start the note 15 right of B, the lifeline + 5 for each bar open on B at `m` + the usual 5. A bar the message itself opens counts too (an10); bars on the message's left end do not (an6); a left note does not move (an8, an9). Probes an1-an10, 2026-10-11. **Before 2026-10-11 the shard put the note off the lifeline whatever the bars**, a silent wrong picture on master (burl-ff's hunt 338).

**Refused by name with it, each measured against 1.2026.8 on 2026-10-11:**
- "a note right of a message that creates its target": both versions put the note 10 right of the created head's box (cn1-cn4; u6f/u10p f157). Drawn since lane-puml-notecreate (A13e, T173);
- "an activate after a note on a message of a parallel pair" (hunt 338, an4; the pair and the note alone draw right, an11);
- "a deactivate before any message, with something between it and its activate": 1.2026.8 runs the bar through the note (hunt 196);
- "a lifeline command after a newpage, on the message before it" (hunt 1238). Drawn since lane-puml-groupedge (T196), as past a gap; a `destroy` there stays refused as "a destroy after a newpage, on the message before it".

### T150. A box widens to clear its column's self-loop, and pushes the next column

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < box-self-next.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
box
participant C
end box
participant D
C -> C : s
@enduml
--- geometry
SVG 136 x 166
rect x=16 y=11 w=69.424 h=140.842
-- C
line 31.424,49.068 -> 31.424,111.774 dashed
-- D
line 113.534,49.068 -> 113.534,111.774 dashed
rect x=20 y=15 w=22.848 h=33.068
text x=27 y=36.966 len= fs=14 "C"
rect x=101.424 y=15 w=24.22 h=33.068
text x=108.424 y=36.966 len= fs=14 "D"
rect x=20 y=111.774 w=22.848 h=33.068
text x=27 y=133.74 len= fs=14 "C"
rect x=101.424 y=111.774 w=24.22 h=33.068
text x=108.424 y=133.74 len= fs=14 "D"
line 31.424,80.774 -> 73.424,80.774
line 73.424,80.774 -> 73.424,93.774
line 32.424,93.774 -> 73.424,93.774
polygon 42.424,89.774,32.424,93.774,42.424,97.774,38.424,93.774
text x=38.424 y=74.965 len= fs=13 "s"
--- 1.2026.3 (208af3a): the frame 30.848 wide, D's column 32.11 further left (lifeline 81.424, head 69.314), SVG 104 x 166; every other line the same, text lengths aside
```

Issue #2791 (§8.12): the loop reaches 38.576 right of C's head (C's `posD` 42.848, the loop's right 81.424), which grows C's `marginAfter`. The frame runs to `posE + 4` = 85.424, and D's `posA` is at least 20 past `posE` (`Doll.java:267-269`). The canvas reaches only to D's head, plus the margin. Measured 2026-10-11 by burl-fb; the 1.2026.8 jar is sha256 `5e1ecfa8…c462`, run under the flake oracle's JDK and fonts.conf. 1.2026.8 omits `textLength` on these single-word texts.

### T151. Arrow heads, half heads and decorations, as 1.2026.8 draws them (quirks 12, 13)

A5a's evidence. 91 probes, measured 2026-10-15 by burl-3a on the 1.2026.8 jar (sha256 `5e1ecfa8…c462`, `149874a`), run directly under the flake oracle's JDK: 42 between two columns (every head, half head, async and decoration form 03 S3 parses, written either way and both ways), 21 self-messages, 24 edge messages and 4 with bars. Every one exits 0, and within each family every probe has the canvas and lifelines of its plain-headed form: no head or decoration moves a column or a row. The reducer is 08's, plus two fields the decorations need: ` w=` a stroke width other than 1, and ` fill=` on ellipses and polygons. Ten of the probes, chosen so every rule in A5a is shown at least once:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A ->o B : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
ellipse cx=57.128 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 40.128,71.774,50.128,75.774,40.128,79.774,44.128,75.774 fill=#181818
line 21.473,75.774 -> 46.128,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c04.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A x-> B : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
line 28.473,70.774 -> 38.473,80.774 w=2
line 28.473,80.774 -> 38.473,70.774 w=2
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 33.473,75.774 -> 51.628,75.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c09.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -\ B : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,75.774 fill=#181818
line 21.473,75.774 -> 56.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c11.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -\\ B : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
line 55.628,75.774 -> 45.628,71.774
line 21.473,75.774 -> 56.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c33.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A /-\ B : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
polygon 45.628,71.774,55.628,75.774,45.628,75.774 fill=#181818
line 26.473,75.774 -> 56.628,75.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c22.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A x<- B : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
line 28.473,70.774 -> 38.473,80.774 w=2
line 28.473,80.774 -> 38.473,70.774 w=2
line 33.473,75.774 -> 56.628,75.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A ->o A : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 115 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
ellipse cx=54.073 cy=88.024 rx=4 ry=4 w=1.5 fill=#000
line 54.573,75.774 -> 96.573,75.774
line 96.573,75.774 -> 96.573,88.774
line 61.073,88.774 -> 96.573,88.774
polygon 71.073,84.774,61.073,88.774,71.073,92.774,67.073,88.774 fill=#181818
text x=61.573 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s13.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A x<- A : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 94 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 71.55,44.068 -> 71.55,106.774 dashed w=0.5
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=60.077 y=10 w=22.946 h=33.068
text x=67.077 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=60.077 y=106.774 w=22.946 h=33.068
text x=67.077 y=128.74 len= fs=14 "A"
line 29.55,75.774 -> 70.55,75.774
line 29.55,75.774 -> 29.55,88.774
line 29.55,88.774 -> 58.55,88.774
line 55.55,83.774 -> 65.55,93.774 w=2
line 55.55,93.774 -> 65.55,83.774 w=2
text x=28.55 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
[->o A : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 101 x 138
-- A
line 46.155,44.068 -> 46.155,93.774 dashed w=0.5
-- B
line 79.178,44.068 -> 79.178,93.774 dashed w=0.5
rect x=34.682 y=10 w=22.946 h=33.068
text x=41.682 y=31.966 len= fs=14 "A"
rect x=67.628 y=10 w=23.1 h=33.068
text x=74.628 y=31.966 len= fs=14 "B"
rect x=34.682 y=93.774 w=22.946 h=33.068
text x=41.682 y=115.74 len= fs=14 "A"
rect x=67.628 y=93.774 w=23.1 h=33.068
text x=74.628 y=115.74 len= fs=14 "B"
ellipse cx=45.655 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 28.655,71.774,38.655,75.774,28.655,79.774,32.655,75.774 fill=#181818
line 10,75.774 -> 34.655,75.774
text x=17 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->o] : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 77 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=42.946 y=93.774 w=23.1 h=33.068
text x=49.946 y=115.74 len= fs=14 "B"
ellipse cx=59.546 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 42.546,71.774,52.546,75.774,42.546,79.774,46.546,75.774 fill=#181818
line 21.473,75.774 -> 48.546,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

What they show, against A5a: c02 a right circle 0.75 above the arrow, centred 0.5 left of B's lifeline, filled `#000`, and the head 5.5 further in; c04 a left cross 6 to 16 in from A and the label 10 right (both ends have a head); c09 a filled half head of three points, the shaft running to `pos2 + 1`; c11 an async half head, one barb; c33 (`/-\`) a full head on the left and the half only on the right (03 S3's "a half applies to one head only"); c22 (`x<-`) a cross at A, the sender being B, and no head at all; s02 the self-loop's circle, and s13 a leftward loop's cross on the return leg, the leg `x<-` names; e01 and e05 a circle beside a participant and beside the edge.

**Before lane-puml-arrows the shard refused every one of these** in SVG, PDF and PNG: "an arrow head other than ->", "an arrow decoration", or "a both-ways arrow" (`MessageTile.check`). Text art drew them all from slice 11b.

### T152. A self-loop's other head is halved by the part a cross keeps (quirks 12, 13; burl-ff's G2 cross, 2026-10-15)

`withPart` puts the half on the receiver's end, and an `x` on that end then replaces its head with `CROSSX` but leaves the part (`CommandArrow.java:361-386`, `ArrowConfiguration.withHead2` keeps the dressing's part). A message between two columns never reads a cross's part, so `A /->x B` draws a full head at A (r062, equal). A self-loop reads the configuration's ONE part (`ArrowConfiguration.getPart`, `:221-226`: the receiver's whenever it has a head, a cross included) and draws its other head by it. `A /->x A` draws the outgoing end's head as the TOP half, `A <-//x A` as the bottom, and `A o<<-\\x A` as one async barb. Measured 2026-10-15 on the 1.2026.8 jar (`149874a`), reduced as T151. burl-ff's break pass found 73 of its 6,924-source G2 cross (seed 3180) drawn wrong here by lane-puml-arrows at 971e8d41, which mapped a cross to a full part. burl-3a's 276-form matrix put 52 wrong; every one is a self-loop, with the half glyph on either end.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r061.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A /->x A : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 115 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
line 54.573,75.774 -> 96.573,75.774
line 96.573,75.774 -> 96.573,88.774
line 67.573,88.774 -> 96.573,88.774
polygon 63.573,71.774,53.573,75.774,63.573,75.774 fill=#181818
line 60.573,83.774 -> 70.573,93.774 w=2
line 60.573,93.774 -> 70.573,83.774 w=2
text x=61.573 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r029.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A <-//x A : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 115 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
line 54.573,75.774 -> 96.573,75.774
line 96.573,75.774 -> 96.573,88.774
line 67.573,88.774 -> 96.573,88.774
polygon 63.573,75.774,53.573,75.774,63.573,79.774 fill=#181818
line 60.573,83.774 -> 70.573,93.774 w=2
line 60.573,93.774 -> 70.573,83.774 w=2
text x=61.573 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r167.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A o<<-\\x A : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 115 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
ellipse cx=54.073 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
line 61.073,75.774 -> 96.573,75.774
line 96.573,75.774 -> 96.573,88.774
line 67.573,88.774 -> 96.573,88.774
line 61.073,75.774 -> 71.073,79.774
line 60.573,83.774 -> 70.573,93.774 w=2
line 60.573,93.774 -> 70.573,83.774 w=2
text x=61.573 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r062.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A /->x B : m
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
line 39.628,70.774 -> 49.628,80.774 w=2
line 39.628,80.774 -> 49.628,70.774 w=2
line 26.473,75.774 -> 44.628,75.774
text x=38.473 y=69.965 len= fs=13 "m"
```

### T153. A message's own colour, `-[#c]->`, as 1.2026.8 draws it

A5b's evidence: 134 probes measured 2026-10-15 by burl-3a on the 1.2026.8 jar (`149874a`), all exit 0. They cross eight colour forms (`#red`, `#FF0000`, `#0F0`, `#blue,dashed`, `dotted,#DarkGreen`, `#red,#blue`, `bold,#red`, `#transparent`) with five ends (`>`, `>>`, `\`, `>o`, `>x`) on a message between columns, a self-message and both edges, plus both-ways forms and the interplays below. The reducer is T151's, which also prints a stroke colour other than `#181818` (` s=`). Shown here: the circle and cross ends, a self-message and the edges, the last of two colours winning, `#transparent`, `skinparam ArrowColor`, `<style>`, and `monochrome`.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a010.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[#red]->o B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
ellipse cx=57.128 cy=75.024 rx=4 ry=4 w=1.5 s=#F00 fill=#000
polygon 40.128,71.774,50.128,75.774,40.128,79.774,44.128,75.774 s=#F00 fill=#F00
line 21.473,75.774 -> 46.128,75.774 dashed s=#F00
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a013.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[#red]->x B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
line 39.628,70.774 -> 49.628,80.774 w=2 s=#F00
line 39.628,80.774 -> 49.628,70.774 w=2 s=#F00
line 21.473,75.774 -> 44.628,75.774 dashed s=#F00
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a011.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A -[#red]>o A : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 115 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
ellipse cx=54.073 cy=88.024 rx=4 ry=4 w=1.5 s=#F00 fill=#000
line 54.573,75.774 -> 96.573,75.774 s=#F00
line 96.573,75.774 -> 96.573,88.774 s=#F00
line 61.073,88.774 -> 96.573,88.774 s=#F00
polygon 71.073,84.774,61.073,88.774,71.073,92.774,67.073,88.774 s=#F00 fill=#F00
text x=61.573 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a012.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
[-[#red]>o A : e
A -[#red]>o] : f
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 170
-- A
line 41.332,44.068 -> 41.332,125.48 dashed w=0.5
rect x=29.859 y=10 w=22.946 h=33.068
text x=36.859 y=31.966 len= fs=14 "A"
rect x=29.859 y=125.48 w=22.946 h=33.068
text x=36.859 y=147.446 len= fs=14 "A"
ellipse cx=40.832 cy=75.024 rx=4 ry=4 w=1.5 s=#F00 fill=#000
polygon 23.832,71.774,33.832,75.774,23.832,79.774,27.832,75.774 s=#F00 fill=#F00
line 10,75.774 -> 29.832,75.774 s=#F00
text x=17 y=69.965 len= fs=13 "e"
ellipse cx=63.304 cy=106.73 rx=4 ry=4 w=1.5 s=#F00 fill=#000
polygon 46.304,103.48,56.304,107.48,46.304,111.48,50.304,107.48 s=#F00 fill=#F00
line 41.332,107.48 -> 52.304,107.48 s=#F00
text x=48.332 y=101.671 len= fs=13 "f"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a076.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[#red,#blue]-> B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 s=#00F fill=#00F
line 21.473,75.774 -> 51.628,75.774 dashed s=#00F
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a106.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[#transparent]-> B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 s=none fill=none
line 21.473,75.774 -> 51.628,75.774 s=none
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a129.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
skinparam ArrowColor blue
A -[#red]-> B : m
A -> B : plain
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 98 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 75.503,44.068 -> 75.503,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=63.953 y=10 w=23.1 h=33.068
text x=70.953 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=63.953 y=125.48 w=23.1 h=33.068
text x=70.953 y=147.446 len= fs=14 "B"
polygon 63.503,71.774,73.503,75.774,63.503,79.774,67.503,75.774 s=#F00 fill=#F00
line 21.473,75.774 -> 69.503,75.774 dashed s=#F00
text x=28.473 y=69.965 len= fs=13 "m"
polygon 63.503,103.48,73.503,107.48,63.503,111.48,67.503,107.48 s=#00F fill=#00F
line 21.473,107.48 -> 69.503,107.48 s=#00F
text x=28.473 y=101.671 len=30.03 fs=13 "plain"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a133.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
<style>
arrow { LineColor green }
</style>
A -[#red]-> B : m
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=46.078 y=125.48 w=23.1 h=33.068
text x=53.078 y=147.446 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 s=#F00 fill=#F00
line 21.473,75.774 -> 51.628,75.774 dashed s=#F00
text x=28.473 y=69.965 len= fs=13 "m"
polygon 45.628,103.48,55.628,107.48,45.628,111.48,49.628,107.48 s=#008000 fill=#008000
line 21.473,107.48 -> 51.628,107.48 s=#008000
text x=28.473 y=101.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a130.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
skinparam monochrome true
A -[#red]->o B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
ellipse cx=57.128 cy=75.024 rx=4 ry=4 w=1.5 s=#4C4C4C fill=#000
polygon 40.128,71.774,50.128,75.774,40.128,79.774,44.128,75.774 s=#4C4C4C fill=#4C4C4C
line 21.473,75.774 -> 46.128,75.774 dashed s=#4C4C4C
text x=28.473 y=69.965 len= fs=13 "m"
```

What they show, against A5b: the colour paints every stroke of the arrow (the shaft, the head's stroke and fill, the async barbs, the cross, the circle's ring), and nothing else. The circle stays filled `#000`, and the label stays `#000` (a010, a013). It does so on a self-message's three legs and on both edges (a011, a012). Of two colours the last wins (a076, `#00F`). `#transparent` draws `stroke:none` and an unfilled head (a106). The message's colour beats `skinparam ArrowColor` and `<style> arrow { LineColor }`, which still paint the uncoloured message beside it (a129, a133). `monochrome true` maps it as any other colour (a130, `#F00` -> `#4C4C4C`). `bold` changes nothing (probes a091, a092).

### T154. A return reuses the arrow it answers: its ends, decorations and colour

`CommandReturn.executeArg` (`CommandReturn.java:120-135 @ 149874a`) takes the answered message's whole `ArrowConfiguration`, makes it dotted, sets a colour only for `return #c`, and swaps the participants. The answered message is the activating one, or, when none is activating, the last message (`:109-117`). So the return to A of `A ->x B ++` has a cross at A, and the return of a red message is red. Nested returns each take their own message's colour (r03). Measured 2026-10-15 on the jar. Until 2026-10-15 lane-puml-arrows drew such a return plain on master (be9ae61e, a wrong picture); lane-puml-returnfix refused it by name, and lane-puml-arrowcolour draws it.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[#red]> B ++ : m
return r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,125.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=51.078 y=125.48 w=23.1 h=33.068
text x=58.078 y=147.446 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 s=#F00 fill=#F00
line 21.473,75.774 -> 51.628,75.774 s=#F00
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 s=#F00 fill=#F00
line 26.473,107.48 -> 56.628,107.48 dashed s=#F00
text x=38.473 y=101.671 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[#red]> B ++ : m
A -[#blue]> B ++ : n
return r1
return r2
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 233
-- A
line 21.473,44.068 -> 21.473,188.892 dashed w=0.5
-- B
line 63.278,44.068 -> 63.278,188.892 dashed w=0.5
-- 
rect x=58.278 y=75.774 w=10 h=95.118
-- 
rect x=63.278 y=107.48 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.728 y=10 w=23.1 h=33.068
text x=58.728 y=31.966 len= fs=14 "B"
rect x=10 y=188.892 w=22.946 h=33.068
text x=17 y=210.858 len= fs=14 "A"
rect x=51.728 y=188.892 w=23.1 h=33.068
text x=58.728 y=210.858 len= fs=14 "B"
polygon 46.278,71.774,56.278,75.774,46.278,79.774,50.278,75.774 s=#F00 fill=#F00
line 21.473,75.774 -> 52.278,75.774 s=#F00
text x=28.473 y=69.965 len= fs=13 "m"
polygon 51.278,103.48,61.278,107.48,51.278,111.48,55.278,107.48 s=#00F fill=#00F
line 21.473,107.48 -> 57.278,107.48 s=#00F
text x=28.473 y=101.671 len= fs=13 "n"
polygon 32.473,135.186,22.473,139.186,32.473,143.186,28.473,139.186 s=#00F fill=#00F
line 26.473,139.186 -> 62.278,139.186 dashed s=#00F
text x=38.473 y=133.377 len=12.805 fs=13 "r1"
polygon 32.473,166.892,22.473,170.892,32.473,174.892,28.473,170.892 s=#F00 fill=#F00
line 26.473,170.892 -> 57.278,170.892 dashed s=#F00
text x=38.473 y=165.083 len=12.805 fs=13 "r2"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r08.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A ->x B ++ : m
return r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,125.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=51.078 y=125.48 w=23.1 h=33.068
text x=58.078 y=147.446 len= fs=14 "B"
line 39.628,70.774 -> 49.628,80.774 w=2
line 39.628,80.774 -> 49.628,70.774 w=2
line 21.473,75.774 -> 44.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
line 28.473,102.48 -> 38.473,112.48 w=2
line 28.473,112.48 -> 38.473,102.48 w=2
line 33.473,107.48 -> 56.628,107.48 dashed
text x=38.473 y=101.671 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r11.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
[->o A ++ : in
return out
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 170
-- A
line 54.592,44.068 -> 54.592,125.48 dashed w=0.5
-- 
rect x=49.592 y=75.774 w=10 h=31.706
rect x=43.119 y=10 w=22.946 h=33.068
text x=50.119 y=31.966 len= fs=14 "A"
rect x=43.119 y=125.48 w=22.946 h=33.068
text x=50.119 y=147.446 len= fs=14 "A"
ellipse cx=49.092 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 32.092,71.774,42.092,75.774,32.092,79.774,36.092,75.774 fill=#181818
line 10,75.774 -> 38.092,75.774
text x=26.204 y=69.965 len=11.388 fs=13 "in"
ellipse cx=15.5 cy=106.73 rx=4 ry=4 w=1.5 fill=#000
polygon 32.5,103.48,22.5,107.48,32.5,111.48,28.5,107.48 fill=#181818
line 26.5,107.48 -> 48.592,107.48 dashed
text x=33 y=101.671 len=20.592 fs=13 "out"
```

### T155. A hidden message, `-[hidden]->`, keeps its place and draws nothing (1.2026.8)

A5c's evidence: 18 probes measured 2026-10-15 by burl-3a on the 1.2026.8 jar (`149874a`), all exit 0. They put `-[hidden]->` between columns, on a self-message either way, on both edges, with and without a label, opening a bar, creating and destroying, under a note, in a group, under autonumber, in a `&` pair, answered by a `return`, with heads and a colour, across a `newpage`, and under `responseMessageBelowArrow`. The reducer is T153's. Shown: the plain case, a self-message, both edges, a bar, autonumber, a return, and heads with a colour.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[hidden]> B : hidden label
A -> B : visible
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 143 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 120.925,44.068 -> 120.925,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=109.375 y=10 w=23.1 h=33.068
text x=116.375 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=109.375 y=125.48 w=23.1 h=33.068
text x=116.375 y=147.446 len= fs=14 "B"
polygon 108.925,103.48,118.925,107.48,108.925,111.48,112.925,107.48 fill=#181818
line 21.473,107.48 -> 114.925,107.48
text x=28.473 y=101.671 len=38.22 fs=13 "visible"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h04.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A -[hidden]> A : self hidden
A -> B : v
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 147 x 183
-- B
line 21.55,44.068 -> 21.55,138.48 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,138.48 dashed w=0.5
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=138.48 w=23.1 h=33.068
text x=17 y=160.446 len= fs=14 "B"
rect x=43.1 y=138.48 w=22.946 h=33.068
text x=50.1 y=160.446 len= fs=14 "A"
polygon 32.55,116.48,22.55,120.48,32.55,124.48,28.55,120.48 fill=#181818
line 26.55,120.48 -> 53.573,120.48
text x=38.55 y=114.671 len= fs=13 "v"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
[-[hidden]> A : in
A -[hidden]>] : out
A -> A : v
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 106 x 215
-- A
line 45.388,44.068 -> 45.388,170.186 dashed w=0.5
rect x=33.915 y=10 w=22.946 h=33.068
text x=40.915 y=31.966 len= fs=14 "A"
rect x=33.915 y=170.186 w=22.946 h=33.068
text x=40.915 y=192.152 len= fs=14 "A"
line 45.388,139.186 -> 87.388,139.186
line 87.388,139.186 -> 87.388,152.186
line 46.388,152.186 -> 87.388,152.186
polygon 56.388,148.186,46.388,152.186,56.388,156.186,52.388,152.186 fill=#181818
text x=52.388 y=133.377 len= fs=13 "v"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h06.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[hidden]> B ++ : open
A -> B : v
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 104 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 81.699,44.068 -> 81.699,125.48 dashed w=0.5
-- 
rect x=76.699 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=70.149 y=10 w=23.1 h=33.068
text x=77.149 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=70.149 y=125.48 w=23.1 h=33.068
text x=77.149 y=147.446 len= fs=14 "B"
polygon 64.699,103.48,74.699,107.48,64.699,111.48,68.699,107.48 fill=#181818
line 21.473,107.48 -> 70.699,107.48
text x=28.473 y=101.671 len= fs=13 "v"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h11.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
autonumber
A -[hidden]> B : m
A -> B : v
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 92 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 69.47,44.068 -> 69.47,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=57.92 y=10 w=23.1 h=33.068
text x=64.92 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=57.92 y=125.48 w=23.1 h=33.068
text x=64.92 y=147.446 len= fs=14 "B"
polygon 57.47,103.48,67.47,107.48,57.47,111.48,61.47,107.48 fill=#181818
line 21.473,107.48 -> 63.47,107.48
text x=28.473 y=101.671 len= fs=13 "2"
text x=40.315 y=101.671 len= fs=13 "v"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h13.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[hidden]> B ++ : m
return r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,125.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=51.078 y=125.48 w=23.1 h=33.068
text x=58.078 y=147.446 len= fs=14 "B"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 fill=#181818
line 26.473,107.48 -> 56.628,107.48 dashed
text x=38.473 y=101.671 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h14.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -[hidden]->x B : m
A -[#red,hidden]>o B : n
A -> B : v
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 202
-- A
line 21.473,44.068 -> 21.473,157.186 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,157.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=157.186 w=22.946 h=33.068
text x=17 y=179.152 len= fs=14 "A"
rect x=46.078 y=157.186 w=23.1 h=33.068
text x=53.078 y=179.152 len= fs=14 "B"
polygon 45.628,135.186,55.628,139.186,45.628,143.186,49.628,139.186 fill=#181818
line 21.473,139.186 -> 51.628,139.186
text x=28.473 y=133.377 len= fs=13 "v"
```

What they show, against A5c: no line, polygon, ellipse or text of the hidden message is drawn, but its row is kept (h01: the visible message on the second row, 107.48), and its label still sizes the columns (h01, labelled: 143 wide, B at 120.925; h02, the same without the label: 106 wide). A self-message's and an edge message's space is kept the same way (h04, h05). A bar the hidden message opens is drawn (h06), it takes an autonumber (h11: the next message is numbered 2), and its create and destroy are drawn (h07, h08). A return answering it is drawn, dotted and visible, with its ends (h13): `withBody(DOTTED)` replaces the hidden body. Heads and a colour change nothing (h14).

### T156. A decorated self-message at an activation bar (1.2026.8)

A5a's self-message rule at a bar. 144 probes measured 2026-10-16 by burl-3a on the 1.2026.8 jar (`149874a`), all exit 0: sixteen ends (nine written left to right, seven right to left) in eight bar contexts each (one and two bars open, the message's own `++`, `++` on an open bar, `--` at depths one and two, a bar closed after it, and two loops on one bar), plus the plain `->` and `<-` in the same eight. With the area recovered from the plain loop (A5a), every one equals the jar. Shown: a cross at depths one and two, with `++` and with `--`, a half head, a leftward cross, and a leftward circle at depth two and after a close.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b001.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
activate A
A ->x A : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 120 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
-- 
rect x=49.573 y=52.068 w=10 h=54.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
line 59.573,75.774 -> 101.573,75.774
line 101.573,75.774 -> 101.573,88.774
line 72.573,88.774 -> 101.573,88.774
line 65.573,83.774 -> 75.573,93.774 w=2
line 65.573,93.774 -> 75.573,83.774 w=2
text x=66.573 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b002.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
activate A
activate A
A ->x A : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 125 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
-- 
rect x=49.573 y=52.068 w=10 h=54.706
-- 
rect x=54.573 y=52.068 w=10 h=54.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
line 64.573,75.774 -> 106.573,75.774
line 106.573,75.774 -> 106.573,88.774
line 77.573,88.774 -> 106.573,88.774
line 70.573,83.774 -> 80.573,93.774 w=2
line 70.573,93.774 -> 80.573,83.774 w=2
text x=71.573 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b003.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A ->x A ++ : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 120 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
-- 
rect x=49.573 y=88.774 w=10 h=18
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
line 54.573,75.774 -> 101.573,75.774
line 101.573,75.774 -> 101.573,88.774
line 72.573,88.774 -> 101.573,88.774
line 65.573,83.774 -> 75.573,93.774 w=2
line 65.573,93.774 -> 75.573,83.774 w=2
text x=66.573 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b005.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
activate A
A ->x A -- : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 120 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
-- 
rect x=49.573 y=52.068 w=10 h=23.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
line 59.573,75.774 -> 101.573,75.774
line 101.573,75.774 -> 101.573,88.774
line 66.573,88.774 -> 101.573,88.774
line 65.573,83.774 -> 75.573,93.774 w=2
line 65.573,93.774 -> 75.573,83.774 w=2
text x=66.573 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b033.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
activate A
A -\ A : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 120 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 54.573,44.068 -> 54.573,106.774 dashed w=0.5
-- 
rect x=49.573 y=52.068 w=10 h=54.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=43.1 y=10 w=22.946 h=33.068
text x=50.1 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=43.1 y=106.774 w=22.946 h=33.068
text x=50.1 y=128.74 len= fs=14 "A"
line 59.573,75.774 -> 101.573,75.774
line 101.573,75.774 -> 101.573,88.774
line 60.573,88.774 -> 101.573,88.774
polygon 69.573,84.774,59.573,88.774,69.573,88.774 fill=#181818
text x=66.573 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b073.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
activate A
A <-x A : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 71.55,44.068 -> 71.55,106.774 dashed w=0.5
-- 
rect x=66.55 y=52.068 w=10 h=54.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=60.077 y=10 w=22.946 h=33.068
text x=67.077 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=60.077 y=106.774 w=22.946 h=33.068
text x=67.077 y=128.74 len= fs=14 "A"
line 24.55,75.774 -> 54.55,75.774
line 24.55,75.774 -> 24.55,88.774
line 24.55,88.774 -> 64.55,88.774
line 51.55,70.774 -> 61.55,80.774 w=2
line 51.55,80.774 -> 61.55,70.774 w=2
polygon 54.55,84.774,64.55,88.774,54.55,92.774,58.55,88.774 fill=#181818
text x=23.55 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b098.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
activate A
activate A
A o<- A : s
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 151
-- B
line 21.55,44.068 -> 21.55,106.774 dashed w=0.5
-- A
line 71.55,44.068 -> 71.55,106.774 dashed w=0.5
-- 
rect x=66.55 y=52.068 w=10 h=54.706
-- 
rect x=71.55 y=52.068 w=10 h=54.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=60.077 y=10 w=22.946 h=33.068
text x=67.077 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=23.1 h=33.068
text x=17 y=128.74 len= fs=14 "B"
rect x=60.077 y=106.774 w=22.946 h=33.068
text x=67.077 y=128.74 len= fs=14 "A"
ellipse cx=71.05 cy=88.024 rx=4 ry=4 w=1.5 fill=#000
line 24.55,75.774 -> 70.55,75.774
line 24.55,75.774 -> 24.55,88.774
line 24.55,88.774 -> 64.05,88.774
polygon 54.05,84.774,64.05,88.774,54.05,92.774,58.05,88.774 fill=#181818
text x=23.55 y=69.965 len= fs=13 "s"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b104.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant B
A o<- A ++ : s
A o<- A : t
deactivate A
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 196
-- B
line 21.55,44.068 -> 21.55,151.48 dashed w=0.5
-- A
line 71.55,44.068 -> 71.55,151.48 dashed w=0.5
-- 
rect x=66.55 y=88.774 w=10 h=31.706
rect x=10 y=10 w=23.1 h=33.068
text x=17 y=31.966 len= fs=14 "B"
rect x=60.077 y=10 w=22.946 h=33.068
text x=67.077 y=31.966 len= fs=14 "A"
rect x=10 y=151.48 w=23.1 h=33.068
text x=17 y=173.446 len= fs=14 "B"
rect x=60.077 y=151.48 w=22.946 h=33.068
text x=67.077 y=173.446 len= fs=14 "A"
ellipse cx=66.05 cy=88.024 rx=4 ry=4 w=1.5 fill=#000
line 29.55,75.774 -> 70.55,75.774
line 29.55,75.774 -> 29.55,88.774
line 29.55,88.774 -> 59.05,88.774
polygon 49.05,84.774,59.05,88.774,49.05,92.774,53.05,88.774 fill=#181818
text x=28.55 y=69.965 len= fs=13 "s"
ellipse cx=71.05 cy=132.73 rx=4 ry=4 w=1.5 fill=#000
line 24.55,120.48 -> 65.55,120.48
line 24.55,120.48 -> 24.55,133.48
line 24.55,133.48 -> 64.05,133.48
polygon 54.05,129.48,64.05,133.48,54.05,137.48,58.05,133.48 fill=#181818
text x=23.55 y=114.671 len= fs=13 "t"
```

### T157. A create on a participant already holding 0-4 bars, both directions

1.2026.8 / 149874a, `-tsvg -pipe`, exit 0 for each (lane-puml-createbars,
2026-10-15). Rightward: `participant C`, `participant A`, `activate A`
repeated d times, then `C -> A ** : x`. Leftward: the same, with A
declared first. The created head's rect x is read off each:

| d | rightward A head x | arrow tip | leftward A head x | arrow tip |
|---|---|---|---|---|
| 0 | 52.301 | 50.301 | 10 | 33.946 |
| 1 | 52.301 | 50.301 | 15 | 38.946 |
| 2 | 57.301 | 55.301 | 20 | 43.946 |
| 3 | 62.301 | 60.301 | 25 | 48.946 |
| 4 | 67.301 | 65.301 | 30 | 53.946 |

So the head's left edge stays 2 right of the tip rightward, and its right
edge 1 left of the tip leftward, at every depth. Until this row the shard
moved the head by 5 at every depth d ≥ 1 (left rightward, right
leftward) and by nothing at d = 0. So it was right at d ≤ 1, and 5, 10
and 15 short at d = 2-4 (burl-3a's f2a, burl-ff's r_06505 at d = 2: x 15
where 1.2026.8 has 20). The same holds for `create A` then `C -> A : x`, for an actor head,
after `activate` ×3 / `deactivate` (d = 2), and for bars opened by `++`.
Full geometry (rects, texts, lines, polygons, paths) now equals 1.2026.8
on all 15 probes. The note-on-create variant is refused by name. *Corrected
2026-10-16 (lane-puml-chrome):* this row first said the both-ways-arrow
variant is refused by name too. It was written at createbars' first
base, before lane-puml-arrows drew both-ways arrows, and was not
re-measured when createbars was rebased onto it. On master: `C <-> A ** : x` over 0-3 bars, both
directions, is drawn and equals 1.2026.8 on all 8 probes (master
`716c95d6`).

### T158. Bars opened by `++` before the create start at the creating row

```
@startuml
participant C
participant A
C -> A ++ : a
C -> A ++ : b
C -> A ** : x
@enduml
```

1.2026.8 draws both of A's bars from y 115.48, the head's top on the
creating row: rect 63.774,115.48 and 68.774,115.48, each 10 × 44.068. The
shard drew them from their own `++` rows (75.774, 107.48), down to the
same bottom. The same holds leftward with three bars (`rlpp3`, all three
from 147.186).

### T159. The chrome ring: title, caption, header and footer, alone and together (1.2026.8)

C1-C3 and C9. `t0` is the same diagram with no chrome. Each probe is the one-message diagram `A -> B : msg` with what its source shows. lane-puml-chrome, 2026-10-16.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t0.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  
  A -> B : msg
  @enduml
  -> canvas 94px x 138px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title Short
  A -> B : msg
  @enduml
  -> canvas 94px x 178px
  head0 x=10 y=50.068 w=22.946 h=33.068
  x=27.284   y=29.966    14 B  tl=37.831    fill=#000     "Short"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title
  Line one
  Line two longer
  end title
  A -> B : msg
  @enduml
  -> canvas 140px x 197px
  head0 x=32.807 y=69.136 w=22.946 h=33.068
  x=39.398   y=29.966    14 B  tl=59.216    fill=#000     "Line one"
  x=15       y=49.034    14 B  tl=108.013   fill=#000     "Line two longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  caption Cap
  A -> B : msg
  @enduml
  -> canvas 94px x 160px
  head0 x=10 y=10 w=22.946 h=33.068
  x=33.544   y=148.808   14    tl=25.312    fill=#000     "Cap"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  caption
  C1
  C2 longer
  end caption
  A -> B : msg
  @enduml
  -> canvas 94px x 179px
  head0 x=10 y=10 w=22.946 h=33.068
  x=37.772   y=148.808   14    tl=16.856    fill=#000     "C1"
  x=14.441   y=167.876   14    tl=63.518    fill=#000     "C2 longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  header Head
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=24.62 w=22.946 h=33.068
  x=62.59    y=15.69     10    tl=24.81     fill=#888     "Head"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < f1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  footer Foot
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=10 w=22.946 h=33.068
  x=35.75    y=143.532   10    tl=20.9      fill=#888     "Foot"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  header H
  footer F
  caption C
  A -> B : msg
  @enduml
  -> canvas 94px x 230px
  head0 x=10 y=64.688 w=22.946 h=33.068
  x=79.99    y=15.69     10    tl=-         fill=#888     "H"
  x=42.089   y=44.586    14 B  tl=-         fill=#000     "T"
  x=41.776   y=203.496   14    tl=-         fill=#000     "C"
  x=43.605   y=220.288   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  legend
  L
  endlegend
  A -> B : msg
  @enduml
  -> canvas 94px x 232px
  head0 x=10 y=50.068 w=22.946 h=33.068
  x=42.089   y=29.966    14 B  tl=-         fill=#000     "T"
  x=42.532   y=204.876   14    tl=-         fill=#000     "L"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  legend top
  L
  endlegend
  A -> B : msg
  @enduml
  -> canvas 94px x 232px
  head0 x=10 y=104.136 w=22.946 h=33.068
  x=42.089   y=29.966    14 B  tl=-         fill=#000     "T"
  x=42.532   y=77.034    14    tl=-         fill=#000     "L"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p17.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  caption C
  legend
  L
  endlegend
  A -> B : msg
  @enduml
  -> canvas 94px x 255px
  head0 x=10 y=50.068 w=22.946 h=33.068
  x=42.089   y=29.966    14 B  tl=-         fill=#000     "T"
  x=42.532   y=204.876   14    tl=-         fill=#000     "L"
  x=41.776   y=242.944   14    tl=-         fill=#000     "C"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  box "bx"
  participant A
  end box
  A -> B : msg
  @enduml
  -> canvas 108px x 211px
  head0 x=24.369 y=72.774 w=22.946 h=33.068
  x=49.274   y=29.966    14 B  tl=-         fill=#000     "T"
```

### T160. Where each block goes, and its lines inside it (1.2026.8)

C4. The written word moves the block; the lines inside keep the element's own alignment (header right, footer centre).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  left header Left
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=24.62 w=22.946 h=33.068
  x=5        y=15.69     10    tl=17.93     fill=#888     "Left"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  center header Center
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=24.62 w=22.946 h=33.068
  x=30.44    y=15.69     10    tl=31.52     fill=#888     "Center"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  right header Right
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=24.62 w=22.946 h=33.068
  x=62.66    y=15.69     10    tl=24.74     fill=#888     "Right"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h5.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  header
  H1
  H2 longer
  endheader
  A -> B : msg
  @enduml
  -> canvas 94px x 167px
  head0 x=10 y=38.24 w=22.946 h=33.068
  x=74.27    y=15.69     10    tl=13.13     fill=#888     "H1"
  x=40.94    y=29.31     10    tl=46.46     fill=#888     "H2 longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < f2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  left footer Left
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=10 w=22.946 h=33.068
  x=5        y=143.532   10    tl=17.93     fill=#888     "Left"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < f3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  right footer Right
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=10 w=22.946 h=33.068
  x=62.66    y=143.532   10    tl=24.74     fill=#888     "Right"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < f4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  center footer Center
  A -> B : msg
  @enduml
  -> canvas 94px x 153px
  head0 x=10 y=10 w=22.946 h=33.068
  x=30.44    y=143.532   10    tl=31.52     fill=#888     "Center"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < f5.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  footer
  F1
  F2 longer
  end footer
  A -> B : msg
  @enduml
  -> canvas 94px x 167px
  head0 x=10 y=10 w=22.946 h=33.068
  x=40.745   y=143.532   10    tl=10.91     fill=#888     "F1"
  x=24.08    y=157.152   10    tl=44.24     fill=#888     "F2 longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  left header
  H1
  H2 longer
  endheader
  A -> B : msg
  @enduml
  -> canvas 94px x 167px
  head0 x=10 y=38.24 w=22.946 h=33.068
  x=38.33    y=15.69     10    tl=13.13     fill=#888     "H1"
  x=5        y=29.31     10    tl=46.46     fill=#888     "H2 longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  left footer
  F1
  F2 longer
  end footer
  A -> B : msg
  @enduml
  -> canvas 94px x 167px
  head0 x=10 y=10 w=22.946 h=33.068
  x=21.665   y=143.532   10    tl=10.91     fill=#888     "F1"
  x=5        y=157.152   10    tl=44.24     fill=#888     "F2 longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p12.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  right footer
  F1
  F2 longer
  end footer
  A -> B : msg
  @enduml
  -> canvas 94px x 167px
  head0 x=10 y=10 w=22.946 h=33.068
  x=59.825   y=143.532   10    tl=10.91     fill=#888     "F1"
  x=43.16    y=157.152   10    tl=44.24     fill=#888     "F2 longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p13.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  center header
  H1
  H2 longer
  end header
  A -> B : msg
  @enduml
  -> canvas 94px x 167px
  head0 x=10 y=38.24 w=22.946 h=33.068
  x=56.3     y=15.69     10    tl=13.13     fill=#888     "H1"
  x=22.97    y=29.31     10    tl=46.46     fill=#888     "H2 longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p06.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  right header Right
  left footer Left
  participant A
  participant B
  participant C
  participant D
  A -> D : a much wider message label here
  @enduml
  -> canvas 273px x 168px
  head0 x=10 y=24.62 w=22.946 h=33.068
  x=241.723  y=15.69     10    tl=24.74     fill=#888     "Right"
  x=83.046   y=46.586    14    tl=-         fill=#000     "C"
  x=83.046   y=130.36    14    tl=-         fill=#000     "C"
  x=5        y=158.152   10    tl=17.93     fill=#888     "Left"
```

### T161. Text wider than the diagram, and `\n` (1.2026.8)

C2 and C5: a wide block widens the canvas and centres the diagram under it; `\n` splits a one-line form.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title A title that is much wider than the diagram below it
  A -> B : msg
  @enduml
  -> canvas 387px x 178px
  head0 x=156.491 y=50.068 w=22.946 h=33.068
  x=15       y=29.966    14 B  tl=355.382   fill=#000     "A title that is much wider than the diagram below it"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h6.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  header A header that is much wider than the diagram below it
  A -> B : msg
  @enduml
  -> canvas 268px x 153px
  head0 x=96.825 y=24.62 w=22.946 h=33.068
  x=5        y=15.69     10    tl=256.05    fill=#888     "A header that is much wider than the diagram below it"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  caption A caption that is much wider than the diagram below it
  A -> B : msg
  @enduml
  -> canvas 374px x 160px
  head0 x=150.175 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < f6.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  footer A footer that is much wider than the diagram below it
  A -> B : msg
  @enduml
  -> canvas 263px x 153px
  head0 x=94.61 y=10 w=22.946 h=33.068
  x=5        y=143.532   10    tl=251.62    fill=#888     "A footer that is much wider than the diagram below it"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t5.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title One\nTwo
  A -> B : msg
  @enduml
  -> canvas 94px x 197px
  head0 x=10 y=69.136 w=22.946 h=33.068
  x=31.803   y=29.966    14 B  tl=28.794    fill=#000     "One"
  x=31.915   y=49.034    14 B  tl=28.57     fill=#000     "Two"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p14.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  header One\nTwo longer
  footer
  F1
  F2 longer
  end footer
  caption
  C1
  C2 longer
  end caption
  A -> B : msg
  @enduml
  -> canvas 94px x 236px
  head0 x=10 y=38.24 w=22.946 h=33.068
  x=67.77    y=15.69     10    tl=19.63     fill=#888     "One"
  x=34.6     y=29.31     10    tl=52.8      fill=#888     "Two longer"
  x=37.772   y=177.048   14    tl=16.856    fill=#000     "C1"
  x=14.441   y=196.116   14    tl=63.518    fill=#000     "C2 longer"
  x=40.745   y=212.908   10    tl=10.91     fill=#888     "F1"
  x=24.08    y=226.528   10    tl=44.24     fill=#888     "F2 longer"
```

### T162. Pages: header, footer and caption on each, the title on the first, a newpage text as its page's title (1.2026.8)

C6, file mode (`-tsvg -o out`), which writes one SVG per page.

```
$ java -jar plantuml-1.2026.8.jar -tsvg  n1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  header H
  footer F
  A -> B : one
  newpage
  A -> B : two
  @enduml
  -> canvas 91px x 219px
  head0 x=10 y=64.688 w=22.946 h=33.068
  x=76.844   y=15.69     10    tl=-         fill=#888     "H"
  x=40.516   y=44.586    14 B  tl=-         fill=#000     "T"
  x=42.032   y=209.22    10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) n1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  header H
  footer F
  A -> B : one
  newpage
  A -> B : two
  @enduml
  -> canvas 91px x 181px
  head0 x=10 y=24.62 w=22.946 h=33.068
  x=76.844   y=15.69     10    tl=-         fill=#888     "H"
  x=42.032   y=171.152   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg  n2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  caption C
  A -> B : one
  newpage
  A -> B : two
  @enduml
  -> canvas 91px x 171px
  head0 x=10 y=10 w=22.946 h=33.068
  x=40.203   y=159.808   14    tl=-         fill=#000     "C"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) n2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  caption C
  A -> B : one
  newpage
  A -> B : two
  @enduml
  -> canvas 91px x 173px
  head0 x=10 y=10 w=22.946 h=33.068
  x=40.203   y=161.808   14    tl=-         fill=#000     "C"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg  n3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  header H
  footer F
  caption C
  A -> B : one
  newpage
  A -> B : two
  B -> A : three
  @enduml
  -> canvas 100px x 241px
  head0 x=10 y=64.688 w=22.946 h=33.068
  x=86.373   y=15.69     10    tl=-         fill=#888     "H"
  x=45.281   y=44.586    14 B  tl=-         fill=#000     "T"
  x=44.968   y=214.496   14    tl=-         fill=#000     "C"
  x=46.796   y=231.288   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) n3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  header H
  footer F
  caption C
  A -> B : one
  newpage
  A -> B : two
  B -> A : three
  @enduml
  -> canvas 100px x 234px
  head0 x=10 y=24.62 w=22.946 h=33.068
  x=86.373   y=15.69     10    tl=-         fill=#888     "H"
  x=44.968   y=208.134   14    tl=-         fill=#000     "C"
  x=46.796   y=224.926   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg  n4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  footer F
  A -> B : one
  B -> A : longer page one
  newpage
  A -> B : two
  @enduml
  -> canvas 168px x 196px
  head0 x=10 y=10 w=22.946 h=33.068
  x=80.694   y=186.238   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) n4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  footer F
  A -> B : one
  B -> A : longer page one
  newpage
  A -> B : two
  @enduml
  -> canvas 168px x 166px
  head0 x=10 y=10 w=22.946 h=33.068
  x=80.694   y=156.532   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg  n5.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  A -> B : one
  newpage second page title
  A -> B : two
  @enduml
  -> canvas 91px x 189px
  head0 x=10 y=50.068 w=22.946 h=33.068
  x=40.516   y=29.966    14 B  tl=-         fill=#000     "T"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) n5.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  A -> B : one
  newpage second page title
  A -> B : two
  @enduml
  -> canvas 151px x 191px
  head0 x=39.92 y=50.068 w=22.946 h=33.068
  x=15       y=29.966    14 B  tl=119.094   fill=#000     "second page title"
```

### T163. Under `skinparam padding` and the warnings banner (1.2026.8)

C1 and C3: the title above the banner; every block 2N larger, its text N in.

On 1.2026.10 `skinparam padding` draws no banner (07 T138; noted 2026-11-17, plan 1354 M5a), so these four draw without it. The fixtures `oracle/chrome-a4`, `-p04`, `-p05` and `-p19`, recorded from 1.2026.10 by plan 1354 M1, are 114x218, 114x218, 114x200 and 114x282. The listings below stay the 1.2026.8 record.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  skinparam padding 5
  A -> B : msg
  @enduml
  -> canvas 326px x 240px
  head0 x=10 y=81.709 w=32.946 h=43.068
  x=157.892  y=34.966    14 B  tl=-         fill=#000     "T"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  skinparam padding 5
  header H
  footer F
  A -> B : msg
  @enduml
  -> canvas 326px x 239px
  head0 x=10 y=56.261 w=32.946 h=43.068
  x=306.595  y=20.69     10    tl=-         fill=#888     "H"
  x=159.407  y=224.792   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  skinparam padding 5
  caption C
  A -> B : msg
  @enduml
  -> canvas 326px x 222px
  head0 x=10 y=31.641 w=32.946 h=43.068
  x=157.578  y=205.448   14    tl=-         fill=#000     "C"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p19.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  skinparam padding 5
  legend
  L
  endlegend
  A -> B : msg
  @enduml
  -> canvas 326px x 304px
  head0 x=10 y=81.709 w=32.946 h=43.068
  x=157.892  y=34.966    14 B  tl=-         fill=#000     "T"
  x=158.334  y=271.516   14    tl=-         fill=#000     "L"
```

### T164. What does not reach the chrome (1.2026.8)

C7, each against its probe without the key (`t1`, `h1`, `c1`, `f1` in T159).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p15.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  skinparam defaultFontSize 12
  title T
  header H
  A -> B : msg
  @enduml
  -> canvas 91px x 186px
  head0 x=10 y=64.688 w=21.668 h=30.344
  x=76.672   y=15.69     10    tl=-         fill=#888     "H"
  x=40.43    y=44.586    14 B  tl=-         fill=#000     "T"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p21.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  skinparam defaultTextAlignment left
  title T
  caption Cap longer
  A -> B : msg
  @enduml
  -> canvas 94px x 200px
  head0 x=10 y=50.068 w=22.946 h=33.068
  x=42.089   y=29.966    14 B  tl=-         fill=#000     "T"
  x=10.213   y=188.876   14    tl=71.974    fill=#000     "Cap longer"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p23.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  hide footbox
  caption C
  footer F
  A -> B : msg
  @enduml
  -> canvas 94px x 141px
  head0 x=10 y=10 w=22.946 h=33.068
  x=41.776   y=114.74    14    tl=-         fill=#000     "C"
  x=43.605   y=131.532   10    tl=-         fill=#888     "F"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p24.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  skinparam backgroundColor #EEEEEE
  title T
  A -> B : msg
  @enduml
  -> canvas 94px x 178px
  head0 x=10 y=50.068 w=22.946 h=33.068
  x=42.089   y=29.966    14 B  tl=-         fill=#000     "T"
```

### T165. Read by 01, refused here, and the forms 1.2026.8 draws that the shard refuses (1.2026.8)

C5 and C8. `p08`, `p09` and `p16` are drawn; `t4` (creole), `p22` (an empty line), `m1` (a mainframe) and `s1` (`titleFontSize`) are refused by name.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p08.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title "Quoted title"
  A -> B : msg
  @enduml
  -> canvas 115px x 178px
  head0 x=20.448 y=50.068 w=22.946 h=33.068
  x=15       y=29.966    14 B  tl=83.296    fill=#000     "Quoted title"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p09.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title    Spaced title   
  A -> B : msg
  @enduml
  -> canvas 113px x 178px
  head0 x=19.328 y=50.068 w=22.946 h=33.068
  x=15       y=29.966    14 B  tl=81.056    fill=#000     "Spaced title"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p16.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title a & b < c > d
  A -> B : msg
  @enduml
  -> canvas 114px x 178px
  head0 x=20.28 y=50.068 w=22.946 h=33.068
  x=15       y=29.966    14 B  tl=82.96     fill=#000     "a &amp; b &lt; c > d"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title **Bold** and //italic//
  A -> B : msg
  @enduml
  -> canvas 130px x 178px
  head0 x=27.97 y=50.068 w=22.946 h=33.068
  x=15       y=29.966    14 B  tl=31.542    fill=#000     "Bold"
  x=50.182   y=29.966    14 B  tl=26.428    fill=#000     "and"
  x=80.25    y=29.966    14 BI tl=33.089    fill=#000     "italic"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p22.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title
  Line one
  
  Line three
  end title
  A -> B : msg
  @enduml
  -> canvas 102px x 217px
  head0 x=13.977 y=88.204 w=22.946 h=33.068
  x=20.568   y=29.966    14 B  tl=59.216    fill=#000     "Line one"
  x=48.357   y=49.034    14 B  tl=-         fill=#000     " "
  x=15       y=68.102    14 B  tl=70.353    fill=#000     "Line three"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  mainframe Frame
  title T
  A -> B : msg
  @enduml
  -> canvas 120px x 242px
  head0 x=20 y=90.136 w=22.946 h=33.068
  x=55.089   y=29.966    14 B  tl=-         fill=#000     "T"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  skinparam titleFontSize 20
  title T
  A -> B : msg
  @enduml
  -> canvas 94px x 187px
  head0 x=10 y=58.24 w=22.946 h=33.068

### T166. A note against the last event that carries one: a self-message, an edge message, and past a lifeline command, divider, delay or gap (1.2026.8)

A13's attachment rule, measured 2026-10-16 by burl-3a on the 1.2026.8 jar (`149874a`): 44 probes of where a `note left`/`note right` lands (on a self-message either way, on an edge message to or from either edge, and after `activate`, a divider, `...`, `|||`, `||45||`, another note, a group's `end`, a `ref` and a `&` row), 10 more after `deactivate`, `destroy`, `create`, `||45||` and an activate-divider pair, and 38 wider ones. For each note written past a lifeline command, divider, delay or gap, the jar's SVG is the same as with the note moved up under its message. Shown: a note left and right of a rightward self-message, left of a leftward one, left of one at a bar, on a message from and to an edge (whatever side is written), and after `activate`, a divider and `destroy`. The shard draws each of them but n015, which it refuses (a note past an `activate`; see A13's still-refused list).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n001.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : self
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 151
-- A
line 49.034,44.068 -> 49.034,106.774 dashed w=0.5
-- B
line 99.034,44.068 -> 99.034,106.774 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=87.484 y=10 w=23.1 h=33.068
text x=94.484 y=31.966 len= fs=14 "B"
rect x=37.561 y=106.774 w=22.946 h=33.068
text x=44.561 y=128.74 len= fs=14 "A"
rect x=87.484 y=106.774 w=23.1 h=33.068
text x=94.484 y=128.74 len= fs=14 "B"
line 49.034,75.774 -> 91.034,75.774
line 91.034,75.774 -> 91.034,88.774
line 50.034,88.774 -> 91.034,88.774
polygon 60.034,84.774,50.034,88.774,60.034,92.774,56.034,88.774 fill=#181818
text x=56.034 y=69.965 len=21.385 fs=13 "self"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n023.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : self
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,106.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=59.923 y=106.774 w=23.1 h=33.068
text x=66.923 y=128.74 len= fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len=21.385 fs=13 "self"
path M76.473,57.068 L76.473,84.068 L105.473,84.068 L105.473,67.068 L95.473,57.068 L76.473,57.068 w=0.5
path M95.473,57.068 L95.473,67.068 L105.473,67.068 L95.473,57.068 w=0.5
text x=82.473 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n002.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B <- B : left self
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 130 x 151
-- A
line 49.034,44.068 -> 49.034,106.774 dashed w=0.5
-- B
line 107.65,44.068 -> 107.65,106.774 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=96.1 y=10 w=23.1 h=33.068
text x=103.1 y=31.966 len= fs=14 "B"
rect x=37.561 y=106.774 w=22.946 h=33.068
text x=44.561 y=128.74 len= fs=14 "A"
rect x=96.1 y=106.774 w=23.1 h=33.068
text x=103.1 y=128.74 len= fs=14 "B"
line 65.65,75.774 -> 106.65,75.774
line 65.65,75.774 -> 65.65,88.774
line 65.65,88.774 -> 105.65,88.774
polygon 95.65,84.774,105.65,88.774,95.65,92.774,99.65,88.774 fill=#181818
text x=56.034 y=69.965 len=44.616 fs=13 "left self"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n014.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate A
A -> A : self
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 151
-- A
line 49.034,44.068 -> 49.034,106.774 dashed w=0.5
-- 
rect x=44.034 y=52.068 w=10 h=54.706
-- B
line 104.034,44.068 -> 104.034,106.774 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=92.484 y=10 w=23.1 h=33.068
text x=99.484 y=31.966 len= fs=14 "B"
rect x=37.561 y=106.774 w=22.946 h=33.068
text x=44.561 y=128.74 len= fs=14 "A"
rect x=92.484 y=106.774 w=23.1 h=33.068
text x=99.484 y=128.74 len= fs=14 "B"
line 54.034,75.774 -> 96.034,75.774
line 96.034,75.774 -> 96.034,88.774
line 55.034,88.774 -> 96.034,88.774
polygon 65.034,84.774,55.034,88.774,65.034,92.774,61.034,88.774 fill=#181818
text x=61.034 y=69.965 len=21.385 fs=13 "self"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n003.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
[-> A : in
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 100 x 144
-- A
line 45.388,44.068 -> 45.388,99.774 dashed w=0.5
-- B
line 78.411,44.068 -> 78.411,99.774 dashed w=0.5
rect x=33.915 y=10 w=22.946 h=33.068
text x=40.915 y=31.966 len= fs=14 "A"
rect x=66.861 y=10 w=23.1 h=33.068
text x=73.861 y=31.966 len= fs=14 "B"
rect x=33.915 y=99.774 w=22.946 h=33.068
text x=40.915 y=121.74 len= fs=14 "A"
rect x=66.861 y=99.774 w=23.1 h=33.068
text x=73.861 y=121.74 len= fs=14 "B"
polygon 33.388,71.774,43.388,75.774,33.388,79.774,37.388,75.774 fill=#181818
line 10,75.774 -> 39.388,75.774
text x=17 y=69.965 len=11.388 fs=13 "in"
path M50.388,57.068 L50.388,84.068 L79.388,84.068 L79.388,67.068 L69.388,57.068 L50.388,57.068 w=0.5
path M69.388,57.068 L69.388,67.068 L79.388,67.068 L69.388,57.068 w=0.5
text x=56.388 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n026.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->] : out
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 104 x 144
-- A
line 49.034,44.068 -> 49.034,99.774 dashed w=0.5
-- B
line 82.057,44.068 -> 82.057,99.774 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=70.507 y=10 w=23.1 h=33.068
text x=77.507 y=31.966 len= fs=14 "B"
rect x=37.561 y=99.774 w=22.946 h=33.068
text x=44.561 y=121.74 len= fs=14 "A"
rect x=70.507 y=99.774 w=23.1 h=33.068
text x=77.507 y=121.74 len= fs=14 "B"
polygon 81.626,71.774,91.626,75.774,81.626,79.774,85.626,75.774 fill=#181818
line 49.034,75.774 -> 87.626,75.774
text x=56.034 y=69.965 len=20.592 fs=13 "out"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n015.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : m
activate B
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 112 x 144
-- A
line 49.034,44.068 -> 49.034,99.774 dashed w=0.5
-- B
line 90.189,44.068 -> 90.189,99.774 dashed w=0.5
-- 
rect x=85.189 y=75.774 w=10 h=24
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=78.639 y=10 w=23.1 h=33.068
text x=85.639 y=31.966 len= fs=14 "B"
rect x=37.561 y=99.774 w=22.946 h=33.068
text x=44.561 y=121.74 len= fs=14 "A"
rect x=78.639 y=99.774 w=23.1 h=33.068
text x=85.639 y=121.74 len= fs=14 "B"
polygon 73.189,71.774,83.189,75.774,73.189,79.774,77.189,75.774 fill=#181818
line 49.034,75.774 -> 79.189,75.774
text x=56.034 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n017.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : m
== d ==
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 107 x 190
-- A
line 49.034,44.068 -> 49.034,145.48 dashed w=0.5
-- B
line 85.189,44.068 -> 85.189,145.48 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=73.639 y=10 w=23.1 h=33.068
text x=80.639 y=31.966 len= fs=14 "B"
rect x=37.561 y=145.48 w=22.946 h=33.068
text x=44.561 y=167.446 len= fs=14 "A"
rect x=73.639 y=145.48 w=23.1 h=33.068
text x=80.639 y=167.446 len= fs=14 "B"
polygon 73.189,71.774,83.189,75.774,73.189,79.774,77.189,75.774 fill=#181818
line 49.034,75.774 -> 79.189,75.774
text x=56.034 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
rect x=10 y=111.627 w=86.739 h=3
line 10,111.627 -> 96.739,111.627 s=#000
line 10,114.627 -> 96.739,114.627 s=#000
rect x=40.479 y=99.774 w=25.781 h=25.706
text x=46.479 y=117.671 len= fs=13 "d"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> B : m
destroy B
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 107 x 144
-- A
line 49.034,44.068 -> 49.034,99.774 dashed w=0.5
-- B
line 85.189,44.068 -> 85.189,89.774 dashed w=0.5
line 76.189,66.774 -> 94.189,84.774 w=2 s=#A80036
line 76.189,84.774 -> 94.189,66.774 w=2 s=#A80036
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=73.639 y=10 w=23.1 h=33.068
text x=80.639 y=31.966 len= fs=14 "B"
rect x=37.561 y=99.774 w=22.946 h=33.068
text x=44.561 y=121.74 len= fs=14 "A"
rect x=73.639 y=99.774 w=23.1 h=33.068
text x=80.639 y=121.74 len= fs=14 "B"
polygon 73.189,71.774,83.189,75.774,73.189,79.774,77.189,75.774 fill=#181818
line 49.034,75.774 -> 79.189,75.774
text x=56.034 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

### T167. A create inside a group frames the created column's bars (1.2026.8)

A15's create bullet. Measured 2026-10-16 by burl-p8 (lane-puml-groupcreate) on the 1.2026.8 jar (`149874a`), all exit 0: a `**` create inside `group g` on a column holding 0-3 bars, leftward (`l`, X left of its creator C) and rightward (`r`); the `create X` line form (`rk2`); and the controls where nothing differs on master `1372d65c` (bars opened after the group, `ra2`/`la2`; a bar closed before it, `rc1`/`lc1`; a plain message to a barred column, `rm2`/`lm2`; a message left of the create in the group, `lm1`-`lm3`). Nested groups: `n2`, `q1`, `q2`, `q3` and `q5` were already right on master; `n0`, `n1` and `q4` (leftward, nested, a column before X) differ on master and are drawn right by the clearance term. burl-ff's groupcreate pass (plantuml.burl note 38, 152 sources: one, two and three groups deep, both forms, 0-4 bars, `++` bars, `alt`, with a message before or after) found the rightward clearance: 70 that differ on master are equal now, and the 66 already equal stay equal; the 16 `closedin` sources stay refused as on master ("a deactivate before any message, with something between it and its activate"). Each shows the group frame body rect, the vertical lines and X's bars (1.2026.8 draws the frame rect twice; one is shown). burl-ff found it (`cb/g`, plantuml.burl note 38).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < l0.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant X
  participant C
  group g
  C -> X ** : make
  end
  -> canvas 158 188
  frame rect 38.048,56.068,100.824,63.774
  line 122.872,44.068,122.872,143.842
  line 54.048,85.774,54.048,143.842
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < l1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant X
  participant C
  activate X
  group g
  C -> X ** : make
  end
  -> canvas 163 188
  frame rect 33.048,56.068,110.824,63.774
  bar rect 49.048,85.774,10.000,58.068
  line 127.872,44.068,127.872,143.842
  line 54.048,85.774,54.048,143.842
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < l2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant X
  participant C
  activate X
  activate X
  group g
  C -> X ** : make
  end
  -> canvas 168 188
  frame rect 33.048,56.068,115.824,63.774
  bar rect 49.048,85.774,10.000,58.068
  bar rect 54.048,85.774,10.000,58.068
  line 132.872,44.068,132.872,143.842
  line 54.048,85.774,54.048,143.842
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < l3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant X
  participant C
  activate X
  activate X
  activate X
  group g
  C -> X ** : make
  end
  -> canvas 173 188
  frame rect 33.048,56.068,120.824,63.774
  bar rect 49.048,85.774,10.000,58.068
  bar rect 54.048,85.774,10.000,58.068
  bar rect 59.048,85.774,10.000,58.068
  line 137.872,44.068,137.872,143.842
  line 54.048,85.774,54.048,143.842
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r0.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant C
  participant X
  group g
  C -> X ** : make
  end
  -> canvas 159 188
  frame rect 38.370,56.068,100.824,63.774
  line 123.194,85.774,123.194,143.842
  line 54.370,44.068,54.370,143.842
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant C
  participant X
  activate X
  group g
  C -> X ** : make
  end
  -> canvas 169 188
  frame rect 38.370,56.068,110.824,63.774
  bar rect 123.194,85.774,10.000,58.068
  line 128.194,85.774,128.194,143.842
  line 54.370,44.068,54.370,143.842
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant C
  participant X
  activate X
  activate X
  group g
  C -> X ** : make
  end
  -> canvas 174 188
  frame rect 38.370,56.068,115.824,63.774
  bar rect 123.194,85.774,10.000,58.068
  bar rect 128.194,85.774,10.000,58.068
  line 128.194,85.774,128.194,143.842
  line 54.370,44.068,54.370,143.842
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  participant A
  participant C
  participant X
  activate X
  activate X
  activate X
  group g
  C -> X ** : make
  end
  -> canvas 179 188
  frame rect 38.370,56.068,120.824,63.774
  bar rect 123.194,85.774,10.000,58.068
  bar rect 128.194,85.774,10.000,58.068
  bar rect 133.194,85.774,10.000,58.068
  line 128.194,85.774,128.194,143.842
  line 54.370,44.068,54.370,143.842
```

### T168. A note above or below a message, and a note on a message whose `!!` destroys a participant (1.2026.8)

A13b and A13c, measured 2026-10-16 by burl-3a on the 1.2026.8 jar (`149874a`): 65 probes of `note top`/`note bottom` and of notes on a `!!` message (t00-t26, t00 the bare message: both directions, wide, self-messages either way, at a bar, two notes, an edge message, multi-line, in a group, a create, past a divider, an inline colour, hnote and rnote, a `&` row, a box; u01-u20: skinparams, nested groups, `alt`/`else`, a two-line label, bars, `newpage`, `autonumber`; x00-x17: `!!` with a note on each side, above, below, on self-messages and under a bar). Shown: a note below and above a message, below a leftward one, a wide one, below a self-message and below a message that opens a bar; a note left of, and below, a `!!` message, and below a self-message's `!!`. The dashed connector appears twice in each, as 1.2026.8 writes it.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note bottom : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 186
line 46.661,75.774 -> 40.99,98.774 dashed
-- A
line 21.473,44.068 -> 21.473,141.48 dashed w=0.5
-- B
line 71.85,44.068 -> 71.85,141.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=60.3 y=10 w=23.1 h=33.068
text x=67.3 y=31.966 len= fs=14 "B"
rect x=10 y=141.48 w=22.946 h=33.068
text x=17 y=163.446 len= fs=14 "A"
rect x=60.3 y=141.48 w=23.1 h=33.068
text x=67.3 y=163.446 len= fs=14 "B"
polygon 59.85,71.774,69.85,75.774,59.85,79.774,63.85,75.774 fill=#181818
line 21.473,75.774 -> 65.85,75.774
text x=28.473 y=69.965 len=26.377 fs=13 "msg"
path M26.473,98.774 L26.473,125.774 L55.473,125.774 L55.473,108.774 L45.473,98.774 L26.473,98.774 w=0.5
path M45.473,98.774 L45.473,108.774 L55.473,108.774 L45.473,98.774 w=0.5
text x=32.473 y=117.671 len= fs=13 "n"
line 46.661,75.774 -> 40.99,98.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note top : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 186
line 46.661,123.48 -> 40.99,79.774 dashed
-- A
line 21.473,44.068 -> 21.473,141.48 dashed w=0.5
-- B
line 71.85,44.068 -> 71.85,141.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=60.3 y=10 w=23.1 h=33.068
text x=67.3 y=31.966 len= fs=14 "B"
rect x=10 y=141.48 w=22.946 h=33.068
text x=17 y=163.446 len= fs=14 "A"
rect x=60.3 y=141.48 w=23.1 h=33.068
text x=67.3 y=163.446 len= fs=14 "B"
polygon 59.85,119.48,69.85,123.48,59.85,127.48,63.85,123.48 fill=#181818
line 21.473,123.48 -> 65.85,123.48
text x=28.473 y=117.671 len=26.377 fs=13 "msg"
path M26.473,57.068 L26.473,84.068 L55.473,84.068 L55.473,67.068 L45.473,57.068 L26.473,57.068 w=0.5
path M45.473,57.068 L45.473,67.068 L55.473,67.068 L45.473,57.068 w=0.5
text x=32.473 y=75.965 len= fs=13 "n"
line 46.661,123.48 -> 40.99,79.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B -> A : msg
note bottom : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 186
line 46.661,75.774 -> 40.99,98.774 dashed
-- A
line 21.473,44.068 -> 21.473,141.48 dashed w=0.5
-- B
line 71.85,44.068 -> 71.85,141.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=60.3 y=10 w=23.1 h=33.068
text x=67.3 y=31.966 len= fs=14 "B"
rect x=10 y=141.48 w=22.946 h=33.068
text x=17 y=163.446 len= fs=14 "A"
rect x=60.3 y=141.48 w=23.1 h=33.068
text x=67.3 y=163.446 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
line 26.473,75.774 -> 70.85,75.774
text x=38.473 y=69.965 len=26.377 fs=13 "msg"
path M26.473,98.774 L26.473,125.774 L55.473,125.774 L55.473,108.774 L45.473,98.774 L26.473,98.774 w=0.5
path M45.473,98.774 L45.473,108.774 L55.473,108.774 L45.473,98.774 w=0.5
text x=32.473 y=117.671 len= fs=13 "n"
line 46.661,75.774 -> 40.99,98.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : m
note bottom : a much wider note than the arrow
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 271 x 186
line 39.55,75.774 -> 141.201,98.774 dashed
-- A
line 21.473,44.068 -> 21.473,141.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,141.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=141.48 w=22.946 h=33.068
text x=17 y=163.446 len= fs=14 "A"
rect x=46.078 y=141.48 w=23.1 h=33.068
text x=53.078 y=163.446 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
path M26.473,98.774 L26.473,125.774 L255.473,125.774 L255.473,108.774 L245.473,98.774 L26.473,98.774 w=0.5
path M245.473,98.774 L245.473,108.774 L255.473,108.774 L245.473,98.774 w=0.5
text x=32.473 y=117.671 len=208.455 fs=13 "a much wider note than the arrow"
line 39.55,75.774 -> 141.201,98.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t07.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : self
note bottom : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 199
line 46.473,78.274 -> 40.99,111.774 dashed
-- A
line 21.473,44.068 -> 21.473,154.48 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,154.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=10 y=154.48 w=22.946 h=33.068
text x=17 y=176.446 len= fs=14 "A"
rect x=59.923 y=154.48 w=23.1 h=33.068
text x=66.923 y=176.446 len= fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len=21.385 fs=13 "self"
path M26.473,111.774 L26.473,138.774 L55.473,138.774 L55.473,121.774 L45.473,111.774 L26.473,111.774 w=0.5
path M45.473,111.774 L45.473,121.774 L55.473,121.774 L45.473,111.774 w=0.5
text x=32.473 y=130.671 len= fs=13 "n"
line 46.473,78.274 -> 40.99,111.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t09.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : m
note bottom : n
B -> A -- : r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 218
line 42.05,75.774 -> 40.99,98.774 dashed
-- A
line 21.473,44.068 -> 21.473,173.186 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,173.186 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=79.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=173.186 w=22.946 h=33.068
text x=17 y=195.152 len= fs=14 "A"
rect x=51.078 y=173.186 w=23.1 h=33.068
text x=58.078 y=195.152 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
path M26.473,98.774 L26.473,125.774 L55.473,125.774 L55.473,108.774 L45.473,98.774 L26.473,98.774 w=0.5
path M45.473,98.774 L45.473,108.774 L55.473,108.774 L45.473,98.774 w=0.5
text x=32.473 y=117.671 len= fs=13 "n"
line 42.05,75.774 -> 40.99,98.774 dashed
polygon 32.473,151.186,22.473,155.186,32.473,159.186,28.473,155.186 fill=#181818
line 26.473,155.186 -> 56.628,155.186
text x=38.473 y=149.377 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < x01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B !! : m
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 107 x 144
-- A
line 49.034,44.068 -> 49.034,99.774 dashed w=0.5
-- B
line 85.189,44.068 -> 85.189,89.774 dashed w=0.5
line 76.189,66.774 -> 94.189,84.774 w=2 s=#A80036
line 76.189,84.774 -> 94.189,66.774 w=2 s=#A80036
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=73.639 y=10 w=23.1 h=33.068
text x=80.639 y=31.966 len= fs=14 "B"
rect x=37.561 y=99.774 w=22.946 h=33.068
text x=44.561 y=121.74 len= fs=14 "A"
rect x=73.639 y=99.774 w=23.1 h=33.068
text x=80.639 y=121.74 len= fs=14 "B"
polygon 73.189,71.774,83.189,75.774,73.189,79.774,77.189,75.774 fill=#181818
line 49.034,75.774 -> 79.189,75.774
text x=56.034 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < x07.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B !! : m
note bottom : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 186
line 39.55,75.774 -> 40.99,98.774 dashed
-- A
line 21.473,44.068 -> 21.473,141.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,131.48 dashed w=0.5
line 48.628,66.774 -> 66.628,84.774 w=2 s=#A80036
line 48.628,84.774 -> 66.628,66.774 w=2 s=#A80036
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=141.48 w=22.946 h=33.068
text x=17 y=163.446 len= fs=14 "A"
rect x=46.078 y=141.48 w=23.1 h=33.068
text x=53.078 y=163.446 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
path M26.473,98.774 L26.473,125.774 L55.473,125.774 L55.473,108.774 L45.473,98.774 L26.473,98.774 w=0.5
path M45.473,98.774 L45.473,108.774 L55.473,108.774 L45.473,98.774 w=0.5
text x=32.473 y=117.671 len= fs=13 "n"
line 39.55,75.774 -> 40.99,98.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < x13.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A !! : s
note bottom : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 199
line 46.473,78.274 -> 40.99,111.774 dashed
-- A
line 21.473,44.068 -> 21.473,144.48 dashed w=0.5
line 12.473,79.774 -> 30.473,97.774 w=2 s=#A80036
line 12.473,97.774 -> 30.473,79.774 w=2 s=#A80036
-- B
line 71.473,44.068 -> 71.473,154.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=10 y=154.48 w=22.946 h=33.068
text x=17 y=176.446 len= fs=14 "A"
rect x=59.923 y=154.48 w=23.1 h=33.068
text x=66.923 y=176.446 len= fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len= fs=13 "s"
path M26.473,111.774 L26.473,138.774 L55.473,138.774 L55.473,121.774 L45.473,111.774 L26.473,111.774 w=0.5
path M45.473,111.774 L45.473,121.774 L55.473,121.774 L45.473,111.774 w=0.5
text x=32.473 y=130.671 len= fs=13 "n"
line 46.473,78.274 -> 40.99,111.774 dashed
```

### T169. A bar closed after a note on the message that opened it (1.2026.8)

```
@startuml
A -> B ++ : m
note left : n
deactivate B
@enduml
```

1.2026.8 draws B's bar from the arrow, 75.774, **19 tall**
(`rect 85.189,75.774 w=10 h=19`): to the bottom of the message's row, the
note's included, + 5 (A10). The note is 57.068 to 84.068. Without the note
the bar is 13 tall (T64); with no `deactivate` it runs to the body's bottom
(24); closed at a later message it ends at that arrow (37.706). Before
2026-10-16 the shard drew it 14 tall: its close read the arrow's own tile
and the `deactivate` line's tile top. The same holds for `note right`
(57.628, 19), a two-line note (36.706), a three-line one (54.412), a note
each side (80.509, 19), and a second bar nested under it
(`B -> C ++ : n` / `note left : x` / `deactivate C` / `deactivate B`:
C's bar 94.662,107.48, 19). Probes k01m and k06m (burl-3a's notefar sweep),
kl2, kl3, kb2, kn2, with c0, knd and k01x as controls (lane-puml-barnote).

### T170. A bar reopened straight after its `deactivate` (1.2026.8)

```
@startuml
participant A
participant B
activate A
B -> B : x
deactivate A
activate A
A -> A -- : m3
@enduml
```

1.2026.8 draws one bar, `rect 16.473,52.068 w=10 h=49.706`: to 5 below the
`deactivate`'s step (96.774), and none for the reopening (A10). Before
2026-10-16 the shard drew the first 44.706 tall and a second
16.473,96.774, 23.706 to `A -> A --`'s first leg. The same one bar is drawn
when the reopening is left open, closed by a `deactivate` after
`B -> A : y`, after `B -> B : z` then `A -> A --`, after `A -> A : m3`,
or by `A -> B -- : m3`; with `activate B` between, B's own bar is drawn
(71.473,88.774, 62.706) and A's is the same one bar. With `B -> B : z`, a
`note over B : n` or a `== d ==` between the two, both bars are drawn
(the second from 141.48, 134.48 and 142.48, each 23.706). burl-3a's
u6f/u10p f369 with its note removed (d1) is this shape: one bar,
16.473,52.068, 83.774. Probes r2, r2b-r2k (lane-puml-barnote).

The same 5 lands on any crowded close (A10). With `A -> B ++ : open` /
`note over B : n`, one `deactivate B` ends the bar at its own tile
(76.699,75.774, 45.706). A second `deactivate B`, which closes nothing,
ends it at 50.706. Under an outer `activate B`, both bars end at 126.48
(74.412 and 50.706), with a third `deactivate` or not. With `activate C`
between the two `deactivate B`s, B's bar is 50.706 and C's is drawn. With
no note, `activate B` twice, `A -> C : x` and two `deactivate B`s end both
bars at 36.706 (31.706 on master), and one bar with two `deactivate B`s
does the same. One `deactivate` (31.706), a message between the two
(63.412 and 31.706), and `deactivate B` then `activate C` or
`deactivate C` (B's bar unchanged) are the controls. Probes: burl-ff's
barnote pass (n_pp_o_deact2, nest_pp_o, nest_act_o, nest_rev_o,
nest_self_o, n_act_o_deact2, n_rev_o_deact2, n_self_o_deact2), and t1-t8
(lane-puml-barnote).

burl-ff's re-check over 432 sources 1.2026.8 draws, 2026-10-16, bounds the
reopening. With `B -> B : x` / `deactivate A` / `destroy C` / `activate A`,
the destroy is detached and draws its own row, so 1.2026.8 draws the first
bar 44.706 (no + 5) and the reopening's bar from 114.774. That is 5 tall
closed by `deactivate A`, and 10 tall left open. After `B -> C : x` the
destroy is anchored and draws no row, and one bar of 36.706 is drawn. When
`A -> B : y` follows the reopening, 1.2026.8 draws it 18 tall
(16.473,120.48): refused by name, with `C -> A ++` / `return`.

**Refused by name with it:**
- "a bar reopened straight after its deactivate, then met by a message
  before a deactivate closes it": 1.2026.8 draws the reopening 18 tall, as
  no rule here places it (136 of burl-ff's 432; wrong on master too).

### T171. Several notes on one message, one of them above or below it (1.2026.8)

A13d, measured 2026-10-16 by burl-3a on the 1.2026.8 jar (`149874a`): 52 probes s01-s52, each pair of a `note top` or `note bottom` with a note in any position, on `A -> B`, `B -> A`, `A -> A` and `A <- A`, three notes, and wide side notes; the eight with a side note after a top or bottom one on a self-message exit 200. Shown: top then bottom (the outer connector from the unmoved contact), bottom then top, left then top, top then left, bottom then right, left then top on a self-message, and top then two lefts. Each connector appears twice, as 1.2026.8 writes it.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note top : ntop
note bottom : second bottom
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 155 x 234
line 46.661,123.48 -> 51.267,79.774 dashed
line 51.267,75.774 -> 83.143,146.48 dashed
-- A
line 21.473,44.068 -> 21.473,189.186 dashed w=0.5
-- B
line 71.85,44.068 -> 71.85,189.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=60.3 y=10 w=23.1 h=33.068
text x=67.3 y=31.966 len= fs=14 "B"
rect x=10 y=189.186 w=22.946 h=33.068
text x=17 y=211.152 len= fs=14 "A"
rect x=60.3 y=189.186 w=23.1 h=33.068
text x=67.3 y=211.152 len= fs=14 "B"
polygon 59.85,119.48,69.85,123.48,59.85,127.48,63.85,123.48 fill=#181818
line 21.473,123.48 -> 65.85,123.48
text x=28.473 y=117.671 len=26.377 fs=13 "msg"
path M26.473,57.068 L26.473,84.068 L75.473,84.068 L75.473,67.068 L65.473,57.068 L26.473,57.068 w=0.5
path M65.473,57.068 L65.473,67.068 L75.473,67.068 L65.473,57.068 w=0.5
text x=32.473 y=75.965 len=28.587 fs=13 "ntop"
line 46.661,123.48 -> 51.267,79.774 dashed
path M26.473,146.48 L26.473,173.48 L139.473,173.48 L139.473,156.48 L129.473,146.48 L26.473,146.48 w=0.5
path M129.473,146.48 L129.473,156.48 L139.473,156.48 L129.473,146.48 w=0.5
text x=32.473 y=165.377 len=92.339 fs=13 "second bottom"
line 51.267,75.774 -> 83.143,146.48 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note bottom : nbottom
note top : second top
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 131 x 234
line 46.661,123.48 -> 63.623,146.48 dashed
line 63.623,123.48 -> 70.786,79.774 dashed
-- A
line 21.473,44.068 -> 21.473,189.186 dashed w=0.5
-- B
line 71.85,44.068 -> 71.85,189.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=60.3 y=10 w=23.1 h=33.068
text x=67.3 y=31.966 len= fs=14 "B"
rect x=10 y=189.186 w=22.946 h=33.068
text x=17 y=211.152 len= fs=14 "A"
rect x=60.3 y=189.186 w=23.1 h=33.068
text x=67.3 y=211.152 len= fs=14 "B"
polygon 59.85,119.48,69.85,123.48,59.85,127.48,63.85,123.48 fill=#181818
line 21.473,123.48 -> 65.85,123.48
text x=28.473 y=117.671 len=26.377 fs=13 "msg"
path M26.473,146.48 L26.473,173.48 L100.473,173.48 L100.473,156.48 L90.473,146.48 L26.473,146.48 w=0.5
path M90.473,146.48 L90.473,156.48 L100.473,156.48 L90.473,146.48 w=0.5
text x=32.473 y=165.377 len=53.3 fs=13 "nbottom"
line 46.661,123.48 -> 63.623,146.48 dashed
path M26.473,57.068 L26.473,84.068 L114.473,84.068 L114.473,67.068 L104.473,57.068 L26.473,57.068 w=0.5
path M104.473,57.068 L104.473,67.068 L114.473,67.068 L104.473,57.068 w=0.5
text x=32.473 y=75.965 len=67.626 fs=13 "second top"
line 63.623,123.48 -> 70.786,79.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note left : nleft
note top : second top
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 141 x 192
line 64.631,123.48 -> 59.313,79.774 dashed
-- A
line 68.885,44.068 -> 68.885,147.48 dashed w=0.5
-- B
line 119.262,44.068 -> 119.262,147.48 dashed w=0.5
rect x=57.412 y=10 w=22.946 h=33.068
text x=64.412 y=31.966 len= fs=14 "A"
rect x=107.712 y=10 w=23.1 h=33.068
text x=114.712 y=31.966 len= fs=14 "B"
rect x=57.412 y=147.48 w=22.946 h=33.068
text x=64.412 y=169.446 len= fs=14 "A"
rect x=107.712 y=147.48 w=23.1 h=33.068
text x=114.712 y=169.446 len= fs=14 "B"
polygon 107.262,119.48,117.262,123.48,107.262,127.48,111.262,123.48 fill=#181818
line 68.885,123.48 -> 113.262,123.48
text x=75.885 y=117.671 len=26.377 fs=13 "msg"
path M15,104.774 L15,131.774 L63,131.774 L63,114.774 L53,104.774 L15,104.774 w=0.5
path M53,104.774 L53,114.774 L63,114.774 L53,104.774 w=0.5
text x=21 y=123.671 len=27.885 fs=13 "nleft"
path M15,57.068 L15,84.068 L103,84.068 L103,67.068 L93,57.068 L15,57.068 w=0.5
path M93,57.068 L93,67.068 L103,67.068 L93,57.068 w=0.5
text x=21 y=75.965 len=67.626 fs=13 "second top"
line 64.631,123.48 -> 59.313,79.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s09.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note top : ntop
note left : second left
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 180 x 186
line 133.113,123.48 -> 137.718,79.774 dashed
-- A
line 107.924,44.068 -> 107.924,141.48 dashed w=0.5
-- B
line 158.301,44.068 -> 158.301,141.48 dashed w=0.5
rect x=96.451 y=10 w=22.946 h=33.068
text x=103.451 y=31.966 len= fs=14 "A"
rect x=146.751 y=10 w=23.1 h=33.068
text x=153.751 y=31.966 len= fs=14 "B"
rect x=96.451 y=141.48 w=22.946 h=33.068
text x=103.451 y=163.446 len= fs=14 "A"
rect x=146.751 y=141.48 w=23.1 h=33.068
text x=153.751 y=163.446 len= fs=14 "B"
polygon 146.301,119.48,156.301,123.48,146.301,127.48,150.301,123.48 fill=#181818
line 107.924,123.48 -> 152.301,123.48
text x=114.924 y=117.671 len=26.377 fs=13 "msg"
path M112.924,57.068 L112.924,84.068 L161.924,84.068 L161.924,67.068 L151.924,57.068 L112.924,57.068 w=0.5
path M151.924,57.068 L151.924,67.068 L161.924,67.068 L151.924,57.068 w=0.5
text x=118.924 y=75.965 len=28.587 fs=13 "ntop"
line 133.113,123.48 -> 137.718,79.774 dashed
path M15,57.068 L15,84.068 L102,84.068 L102,67.068 L92,57.068 L15,57.068 w=0.5
path M92,57.068 L92,67.068 L102,67.068 L92,57.068 w=0.5
text x=21 y=75.965 len=66.924 fs=13 "second left"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s12.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note bottom : nbottom
note right : second right
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 190 x 186
line 46.661,75.774 -> 63.623,98.774 dashed
-- A
line 21.473,44.068 -> 21.473,141.48 dashed w=0.5
-- B
line 71.85,44.068 -> 71.85,141.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=60.3 y=10 w=23.1 h=33.068
text x=67.3 y=31.966 len= fs=14 "B"
rect x=10 y=141.48 w=22.946 h=33.068
text x=17 y=163.446 len= fs=14 "A"
rect x=60.3 y=141.48 w=23.1 h=33.068
text x=67.3 y=163.446 len= fs=14 "B"
polygon 59.85,71.774,69.85,75.774,59.85,79.774,63.85,75.774 fill=#181818
line 21.473,75.774 -> 65.85,75.774
text x=28.473 y=69.965 len=26.377 fs=13 "msg"
path M26.473,98.774 L26.473,125.774 L100.473,125.774 L100.473,108.774 L90.473,98.774 L26.473,98.774 w=0.5
path M90.473,98.774 L90.473,108.774 L100.473,108.774 L90.473,98.774 w=0.5
text x=32.473 y=117.671 len=53.3 fs=13 "nbottom"
line 46.661,75.774 -> 63.623,98.774 dashed
path M76.85,57.068 L76.85,84.068 L173.85,84.068 L173.85,67.068 L163.85,57.068 L76.85,57.068 w=0.5
path M163.85,57.068 L163.85,67.068 L173.85,67.068 L163.85,57.068 w=0.5
text x=82.85 y=75.965 len=76.518 fs=13 "second right"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s29.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : self
note left : nleft
note top : second top
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 141 x 199
line 64.443,125.98 -> 59.313,79.774 dashed
-- A
line 68.885,44.068 -> 68.885,154.48 dashed w=0.5
-- B
line 118.885,44.068 -> 118.885,154.48 dashed w=0.5
rect x=57.412 y=10 w=22.946 h=33.068
text x=64.412 y=31.966 len= fs=14 "A"
rect x=107.335 y=10 w=23.1 h=33.068
text x=114.335 y=31.966 len= fs=14 "B"
rect x=57.412 y=154.48 w=22.946 h=33.068
text x=64.412 y=176.446 len= fs=14 "A"
rect x=107.335 y=154.48 w=23.1 h=33.068
text x=114.335 y=176.446 len= fs=14 "B"
line 68.885,123.48 -> 110.885,123.48
line 110.885,123.48 -> 110.885,136.48
line 69.885,136.48 -> 110.885,136.48
polygon 79.885,132.48,69.885,136.48,79.885,140.48,75.885,136.48 fill=#181818
text x=75.885 y=117.671 len=21.385 fs=13 "self"
path M15,104.774 L15,131.774 L63,131.774 L63,114.774 L53,104.774 L15,104.774 w=0.5
path M53,104.774 L53,114.774 L63,114.774 L53,104.774 w=0.5
text x=21 y=123.671 len=27.885 fs=13 "nleft"
path M15,57.068 L15,84.068 L103,84.068 L103,67.068 L93,57.068 L15,57.068 w=0.5
path M93,57.068 L93,67.068 L103,67.068 L93,57.068 w=0.5
text x=21 y=75.965 len=67.626 fs=13 "second top"
line 64.443,125.98 -> 59.313,79.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s49.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : msg
note top : t
note left : l
note left : l2
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 124 x 186
line 76.979,123.48 -> 69.637,79.774 dashed
-- A
line 51.79,44.068 -> 51.79,141.48 dashed w=0.5
-- B
line 102.167,44.068 -> 102.167,141.48 dashed w=0.5
rect x=40.317 y=10 w=22.946 h=33.068
text x=47.317 y=31.966 len= fs=14 "A"
rect x=90.617 y=10 w=23.1 h=33.068
text x=97.617 y=31.966 len= fs=14 "B"
rect x=40.317 y=141.48 w=22.946 h=33.068
text x=47.317 y=163.446 len= fs=14 "A"
rect x=90.617 y=141.48 w=23.1 h=33.068
text x=97.617 y=163.446 len= fs=14 "B"
polygon 90.167,119.48,100.167,123.48,90.167,127.48,94.167,123.48 fill=#181818
line 51.79,123.48 -> 96.167,123.48
text x=58.79 y=117.671 len=26.377 fs=13 "msg"
path M56.79,57.068 L56.79,84.068 L81.79,84.068 L81.79,67.068 L71.79,57.068 L56.79,57.068 w=0.5
path M71.79,57.068 L71.79,67.068 L81.79,67.068 L71.79,57.068 w=0.5
text x=62.79 y=75.965 len= fs=13 "t"
line 76.979,123.48 -> 69.637,79.774 dashed
path M22.436,57.068 L22.436,84.068 L46.436,84.068 L46.436,67.068 L36.436,57.068 L22.436,57.068 w=0.5
path M36.436,57.068 L36.436,67.068 L46.436,67.068 L36.436,57.068 w=0.5
text x=28.436 y=75.965 len= fs=13 "l"
path M15,57.068 L15,84.068 L46,84.068 L46,67.068 L36,57.068 L15,57.068 w=0.5
path M36,57.068 L36,67.068 L46,67.068 L36,57.068 w=0.5
text x=21 y=75.965 len=10.79 fs=13 "l2"
```

### T172. A note on a bar-opening message inside a group: the next column clears the bar (1.2026.8)

A15's note bullet. Measured 2026-10-16 by burl-p8 (lane-puml-groupnote) on the 1.2026.8 jar (`149874a`), all exit 0, among `participant A`, `B`, `C`. Each shows the canvas and C's lifeline, the column the bar pushes. `pl`, `plm`, `plw` and `pl2` differ on master `a120c9ff` and are drawn right now. `pr`, `po`, `ml` and `np` (a note right or over, a plain message, no note) and `pll` (the bar on the sender) were already right. burl-ff found it (barnote pass, plantuml.burl note 38: grp_pp_l, grp_pp_lml, grp2_pp_l, grp2_pp_lml). Where the bar is closed by a later `deactivate`, its height under the note is the separate 318 backlog item k01m.
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < pl.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  A -> B ++ : open
  note left : n
  end
  deactivate B
  -> canvas 192 192
  C lifeline x: 169.684
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < plm.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  A -> B ++ : open
  note left
  line one
  line two longer
  end note
  end
  deactivate B
  -> canvas 275 210
  C lifeline x: 253.209
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < plw.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  A -> B ++ : open
  note left : a much wider note text
  end
  deactivate B
  -> canvas 325 192
  C lifeline x: 302.713
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < pl2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  group h
  A -> B ++ : open
  note left : n
  end
  end
  deactivate B
  -> canvas 236 240
  C lifeline x: 213.684
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < pr.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  A -> B ++ : open
  note right : n
  end
  deactivate B
  -> canvas 192 192
  C lifeline x: 169.684
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < po.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  A -> B ++ : open
  note over B : n
  end
  deactivate B
  -> canvas 167 224
  C lifeline x: 145.167
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < ml.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  A -> B : open
  note left : n
  end
  -> canvas 182 192
  C lifeline x: 159.684
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < np.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  A -> B ++ : open
  end
  deactivate B
  -> canvas 153 186
  C lifeline x: 130.650
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < pll.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  group g
  B -> A ++ : open
  note left : n
  end
  deactivate A
  -> canvas 187 192
  C lifeline x: 164.684
```

### T173. A note on a message that creates its target (1.2026.8)

A13e, measured 2026-10-16 by burl-3a on the 1.2026.8 jar (`149874a`): 21 probes c00-c20 (`**` and `create X` then a message, rightward and leftward, a wide name, an actor, bars on either end, in a group, two notes, a note below and above, an hnote). Shown: a right note on a rightward create, on a leftward one (the sender's head box), with a bar the message opens, with a wide name; a note below a rightward and a leftward create; and a right note on an actor's create.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
A -> New ** : make
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 172 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- New
line 100.965,52.068 -> 100.965,99.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=79.195 y=99.774 w=43.54 h=33.068
text x=86.195 y=121.74 len=29.54 fs=14 "New"
rect x=79.195 y=52.068 w=43.54 h=33.068
text x=86.195 y=74.034 len=29.54 fs=14 "New"
polygon 67.195,71.774,77.195,75.774,67.195,79.774,71.195,75.774 fill=#181818
line 21.473,75.774 -> 73.195,75.774
text x=28.473 y=69.965 len=33.722 fs=13 "make"
path M127.735,57.068 L127.735,84.068 L156.735,84.068 L156.735,67.068 L146.735,57.068 L127.735,57.068 w=0.5
path M146.735,57.068 L146.735,67.068 L156.735,67.068 L146.735,57.068 w=0.5
text x=133.735 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
create New
A -> New : make
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 172 x 144
-- New
line 31.77,52.068 -> 31.77,99.774 dashed w=0.5
-- A
line 111.262,44.068 -> 111.262,99.774 dashed w=0.5
rect x=99.789 y=10 w=22.946 h=33.068
text x=106.789 y=31.966 len= fs=14 "A"
rect x=10 y=99.774 w=43.54 h=33.068
text x=17 y=121.74 len=29.54 fs=14 "New"
rect x=99.789 y=99.774 w=22.946 h=33.068
text x=106.789 y=121.74 len= fs=14 "A"
rect x=10 y=52.068 w=43.54 h=33.068
text x=17 y=74.034 len=29.54 fs=14 "New"
polygon 64.54,71.774,54.54,75.774,64.54,79.774,60.54,75.774 fill=#181818
line 58.54,75.774 -> 110.262,75.774
text x=70.54 y=69.965 len=33.722 fs=13 "make"
path M127.735,57.068 L127.735,84.068 L156.735,84.068 L156.735,67.068 L146.735,57.068 L127.735,57.068 w=0.5
path M146.735,57.068 L146.735,67.068 L156.735,67.068 L146.735,57.068 w=0.5
text x=133.735 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
create New
A -> New ++ : make
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 177 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- New
line 105.965,52.068 -> 105.965,99.774 dashed w=0.5
-- 
rect x=100.965 y=75.774 w=10 h=24
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=84.195 y=99.774 w=43.54 h=33.068
text x=91.195 y=121.74 len=29.54 fs=14 "New"
rect x=79.195 y=52.068 w=43.54 h=33.068
text x=86.195 y=74.034 len=29.54 fs=14 "New"
polygon 67.195,71.774,77.195,75.774,67.195,79.774,71.195,75.774 fill=#181818
line 21.473,75.774 -> 73.195,75.774
text x=28.473 y=69.965 len=33.722 fs=13 "make"
path M132.735,57.068 L132.735,84.068 L161.735,84.068 L161.735,67.068 L151.735,57.068 L132.735,57.068 w=0.5
path M151.735,57.068 L151.735,67.068 L161.735,67.068 L151.735,57.068 w=0.5
text x=138.735 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c06.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
A -> "A Long Created Name" as V ** : make
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 287 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- A Long Created Name
line 158.372,52.068 -> 158.372,99.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=79.195 y=99.774 w=158.353 h=33.068
text x=86.195 y=121.74 len=144.353 fs=14 "A Long Created Name"
rect x=79.195 y=52.068 w=158.353 h=33.068
text x=86.195 y=74.034 len=144.353 fs=14 "A Long Created Name"
polygon 67.195,71.774,77.195,75.774,67.195,79.774,71.195,75.774 fill=#181818
line 21.473,75.774 -> 73.195,75.774
text x=28.473 y=69.965 len=33.722 fs=13 "make"
path M242.548,57.068 L242.548,84.068 L271.548,84.068 L271.548,67.068 L261.548,57.068 L242.548,57.068 w=0.5
path M261.548,57.068 L261.548,67.068 L271.548,67.068 L261.548,57.068 w=0.5
text x=248.548 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c10.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
A -> New ** : make
note bottom : b
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 133 x 188
line 50.334,75.774 -> 40.97,101.136 dashed
-- A
line 21.473,44.068 -> 21.473,143.842 dashed w=0.5
-- New
line 100.965,52.068 -> 100.965,143.842 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=143.842 w=22.946 h=33.068
text x=17 y=165.808 len= fs=14 "A"
rect x=79.195 y=143.842 w=43.54 h=33.068
text x=86.195 y=165.808 len=29.54 fs=14 "New"
rect x=79.195 y=52.068 w=43.54 h=33.068
text x=86.195 y=74.034 len=29.54 fs=14 "New"
polygon 67.195,71.774,77.195,75.774,67.195,79.774,71.195,75.774 fill=#181818
line 21.473,75.774 -> 73.195,75.774
text x=28.473 y=69.965 len=33.722 fs=13 "make"
path M26.473,101.136 L26.473,128.136 L54.473,128.136 L54.473,111.136 L44.473,101.136 L26.473,101.136 w=0.5
path M44.473,101.136 L44.473,111.136 L54.473,111.136 L44.473,101.136 w=0.5
text x=32.473 y=120.033 len= fs=13 "b"
line 50.334,75.774 -> 40.97,101.136 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c12.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
create New
A -> New : make
note bottom : b
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 133 x 188
line 82.401,75.774 -> 73.037,101.136 dashed
-- New
line 31.77,52.068 -> 31.77,143.842 dashed w=0.5
-- A
line 111.262,44.068 -> 111.262,143.842 dashed w=0.5
rect x=99.789 y=10 w=22.946 h=33.068
text x=106.789 y=31.966 len= fs=14 "A"
rect x=10 y=143.842 w=43.54 h=33.068
text x=17 y=165.808 len=29.54 fs=14 "New"
rect x=99.789 y=143.842 w=22.946 h=33.068
text x=106.789 y=165.808 len= fs=14 "A"
rect x=10 y=52.068 w=43.54 h=33.068
text x=17 y=74.034 len=29.54 fs=14 "New"
polygon 64.54,71.774,54.54,75.774,64.54,79.774,60.54,75.774 fill=#181818
line 58.54,75.774 -> 110.262,75.774
text x=70.54 y=69.965 len=33.722 fs=13 "make"
path M58.54,101.136 L58.54,128.136 L86.54,128.136 L86.54,111.136 L76.54,101.136 L58.54,101.136 w=0.5
path M76.54,101.136 L76.54,111.136 L86.54,111.136 L76.54,101.136 w=0.5
text x=64.54 y=120.033 len= fs=13 "b"
line 82.401,75.774 -> 73.037,101.136 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c14.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
create actor New
A -> New : make
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 164 x 276
-- A
line 21.473,89.068 -> 21.473,186.136 dashed w=0.5
-- New
line 96.965,97.068 -> 96.965,186.136 dashed w=0.5
rect x=10 y=55 w=22.946 h=33.068
text x=17 y=76.966 len= fs=14 "A"
rect x=10 y=186.136 w=22.946 h=33.068
text x=17 y=208.102 len= fs=14 "A"
text x=79.195 y=201.102 len=29.54 fs=14 "New"
ellipse cx=96.965 cy=213.704 rx=8 ry=8 w=0.5 fill=#E2E2F0
path M96.965,221.704 L96.965,248.704 M83.965,229.704 L109.965,229.704 M96.965,248.704 L83.965,263.704 M96.965,248.704 L109.965,263.704 w=0.5
text x=79.195 y=172.034 len=29.54 fs=14 "New"
ellipse cx=96.965 cy=105.568 rx=8 ry=8 w=0.5 fill=#E2E2F0
path M96.965,113.568 L96.965,140.568 M83.965,121.568 L109.965,121.568 M96.965,140.568 L83.965,155.568 M96.965,140.568 L109.965,155.568 w=0.5
polygon 67.195,116.774,77.195,120.774,67.195,124.774,71.195,120.774 fill=#181818
line 21.473,120.774 -> 73.195,120.774
text x=28.473 y=114.965 len=33.722 fs=13 "make"
path M119.735,102.068 L119.735,129.068 L148.735,129.068 L148.735,112.068 L138.735,102.068 L119.735,102.068 w=0.5
path M138.735,102.068 L138.735,112.068 L148.735,112.068 L138.735,102.068 w=0.5
text x=125.735 y=120.965 len= fs=13 "n"
```

### T174. A note past a lifeline command or another note, and a note on a ref (1.2026.8)

A13f, measured 2026-10-16 by burl-3a on the 1.2026.8 jar (`149874a`): 39 probes (a01-a12 past `activate`/`deactivate`, b01-b04 a bar closed under a note below, o01-o04 past a standalone note, r01-r14 on a ref, e01-e03 on a group's end, p01-p02 on a `&` row). Shown: a note past `activate`, past `activate` with the bar closed later, past a `deactivate`, below a `++` message whose bar `deactivate` closes, past `note over`, two notes either side of one, notes on a ref left and right, two right notes on a ref (the first not drawn), and a note each side of a ref over two columns.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
activate B
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 145 x 144
-- A
line 49.034,44.068 -> 49.034,99.774 dashed w=0.5
-- B
line 90.189,44.068 -> 90.189,99.774 dashed w=0.5
-- 
rect x=85.189 y=75.774 w=10 h=24
-- C
line 123.163,44.068 -> 123.163,99.774 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=78.639 y=10 w=23.1 h=33.068
text x=85.639 y=31.966 len= fs=14 "B"
rect x=111.739 y=10 w=22.848 h=33.068
text x=118.739 y=31.966 len= fs=14 "C"
rect x=37.561 y=99.774 w=22.946 h=33.068
text x=44.561 y=121.74 len= fs=14 "A"
rect x=78.639 y=99.774 w=23.1 h=33.068
text x=85.639 y=121.74 len= fs=14 "B"
rect x=111.739 y=99.774 w=22.848 h=33.068
text x=118.739 y=121.74 len= fs=14 "C"
polygon 73.189,71.774,83.189,75.774,73.189,79.774,77.189,75.774 fill=#181818
line 49.034,75.774 -> 79.189,75.774
text x=56.034 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
activate B
note left : n
B -> C : x
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 145 x 176
-- A
line 49.034,44.068 -> 49.034,131.48 dashed w=0.5
-- B
line 90.189,44.068 -> 90.189,131.48 dashed w=0.5
-- 
rect x=85.189 y=75.774 w=10 h=37.706
-- C
line 123.163,44.068 -> 123.163,131.48 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=78.639 y=10 w=23.1 h=33.068
text x=85.639 y=31.966 len= fs=14 "B"
rect x=111.739 y=10 w=22.848 h=33.068
text x=118.739 y=31.966 len= fs=14 "C"
rect x=37.561 y=131.48 w=22.946 h=33.068
text x=44.561 y=153.446 len= fs=14 "A"
rect x=78.639 y=131.48 w=23.1 h=33.068
text x=85.639 y=153.446 len= fs=14 "B"
rect x=111.739 y=131.48 w=22.848 h=33.068
text x=118.739 y=153.446 len= fs=14 "C"
polygon 73.189,71.774,83.189,75.774,73.189,79.774,77.189,75.774 fill=#181818
line 49.034,75.774 -> 79.189,75.774
text x=56.034 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
polygon 111.163,109.48,121.163,113.48,111.163,117.48,115.163,113.48 fill=#181818
line 95.189,113.48 -> 117.163,113.48
text x=102.189 y=107.671 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a07.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
B -> C : x
deactivate B
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 145 x 176
-- A
line 21.473,44.068 -> 21.473,131.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,131.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=31.706
-- C
line 95.602,44.068 -> 95.602,131.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=131.48 w=22.946 h=33.068
text x=17 y=153.446 len= fs=14 "A"
rect x=51.078 y=131.48 w=23.1 h=33.068
text x=58.078 y=153.446 len= fs=14 "B"
rect x=84.178 y=131.48 w=22.848 h=33.068
text x=91.178 y=153.446 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 83.602,103.48,93.602,107.48,83.602,111.48,87.602,107.48 fill=#181818
line 67.628,107.48 -> 89.602,107.48
text x=74.628 y=101.671 len= fs=13 "x"
path M100.602,88.774 L100.602,115.774 L129.602,115.774 L129.602,98.774 L119.602,88.774 L100.602,88.774 w=0.5
path M119.602,88.774 L119.602,98.774 L129.602,98.774 L119.602,88.774 w=0.5
text x=106.602 y=107.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note bottom : n
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 186
line 42.05,75.774 -> 40.99,98.774 dashed
-- A
line 21.473,44.068 -> 21.473,141.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,141.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=60.706
-- C
line 95.602,44.068 -> 95.602,141.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=141.48 w=22.946 h=33.068
text x=17 y=163.446 len= fs=14 "A"
rect x=51.078 y=141.48 w=23.1 h=33.068
text x=58.078 y=163.446 len= fs=14 "B"
rect x=84.178 y=141.48 w=22.848 h=33.068
text x=91.178 y=163.446 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
path M26.473,98.774 L26.473,125.774 L55.473,125.774 L55.473,108.774 L45.473,98.774 L26.473,98.774 w=0.5
path M45.473,98.774 L45.473,108.774 L55.473,108.774 L45.473,98.774 w=0.5
text x=32.473 y=117.671 len= fs=13 "n"
line 42.05,75.774 -> 40.99,98.774 dashed
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < o01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
note over C : o
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 148 x 182
-- A
line 49.034,44.068 -> 49.034,137.48 dashed w=0.5
-- B
line 85.189,44.068 -> 85.189,137.48 dashed w=0.5
-- C
line 118.163,44.068 -> 118.163,137.48 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=73.639 y=10 w=23.1 h=33.068
text x=80.639 y=31.966 len= fs=14 "B"
rect x=106.739 y=10 w=22.848 h=33.068
text x=113.739 y=31.966 len= fs=14 "C"
rect x=37.561 y=137.48 w=22.946 h=33.068
text x=44.561 y=159.446 len= fs=14 "A"
rect x=73.639 y=137.48 w=23.1 h=33.068
text x=80.639 y=159.446 len= fs=14 "B"
rect x=106.739 y=137.48 w=22.848 h=33.068
text x=113.739 y=159.446 len= fs=14 "C"
polygon 73.189,71.774,83.189,75.774,73.189,79.774,77.189,75.774 fill=#181818
line 49.034,75.774 -> 79.189,75.774
text x=56.034 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
path M103.73,94.774 L103.73,121.774 L131.73,121.774 L131.73,104.774 L121.73,94.774 L103.73,94.774 w=0.5
path M121.73,94.774 L121.73,104.774 L131.73,104.774 L121.73,94.774 w=0.5
text x=109.73 y=113.671 len= fs=13 "o"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < o03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
note left : a
note over C : o
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 147 x 182
-- A
line 48.293,44.068 -> 48.293,137.48 dashed w=0.5
-- B
line 84.448,44.068 -> 84.448,137.48 dashed w=0.5
-- C
line 117.422,44.068 -> 117.422,137.48 dashed w=0.5
rect x=36.82 y=10 w=22.946 h=33.068
text x=43.82 y=31.966 len= fs=14 "A"
rect x=72.898 y=10 w=23.1 h=33.068
text x=79.898 y=31.966 len= fs=14 "B"
rect x=105.998 y=10 w=22.848 h=33.068
text x=112.998 y=31.966 len= fs=14 "C"
rect x=36.82 y=137.48 w=22.946 h=33.068
text x=43.82 y=159.446 len= fs=14 "A"
rect x=72.898 y=137.48 w=23.1 h=33.068
text x=79.898 y=159.446 len= fs=14 "B"
rect x=105.998 y=137.48 w=22.848 h=33.068
text x=112.998 y=159.446 len= fs=14 "C"
polygon 72.448,71.774,82.448,75.774,72.448,79.774,76.448,75.774 fill=#181818
line 48.293,75.774 -> 78.448,75.774
text x=55.293 y=69.965 len= fs=13 "m"
path M15,57.068 L15,84.068 L43,84.068 L43,67.068 L33,57.068 L15,57.068 w=0.5
path M33,57.068 L33,67.068 L43,67.068 L33,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "a"
path M89.448,57.068 L89.448,84.068 L118.448,84.068 L118.448,67.068 L108.448,57.068 L89.448,57.068 w=0.5
path M108.448,57.068 L108.448,67.068 L118.448,67.068 L108.448,57.068 w=0.5
text x=95.448 y=75.965 len= fs=13 "n"
path M102.989,94.774 L102.989,121.774 L130.989,121.774 L130.989,104.774 L120.989,94.774 L102.989,94.774 w=0.5
path M120.989,94.774 L120.989,104.774 L130.989,104.774 L120.989,94.774 w=0.5
text x=108.989 y=113.671 len= fs=13 "o"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over A, B : r
note left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 160 x 187
-- A
line 60.507,44.068 -> 60.507,142.824 dashed w=0.5
-- B
line 104.876,44.068 -> 104.876,142.824 dashed w=0.5
-- C
line 137.85,44.068 -> 137.85,142.824 dashed w=0.5
rect x=49.034 y=10 w=22.946 h=33.068
text x=56.034 y=31.966 len= fs=14 "A"
rect x=93.326 y=10 w=23.1 h=33.068
text x=100.326 y=31.966 len= fs=14 "B"
rect x=126.426 y=10 w=22.848 h=33.068
text x=133.426 y=31.966 len= fs=14 "C"
rect x=49.034 y=142.824 w=22.946 h=33.068
text x=56.034 y=164.79 len= fs=14 "A"
rect x=93.326 y=142.824 w=23.1 h=33.068
text x=100.326 y=164.79 len= fs=14 "B"
rect x=126.426 y=142.824 w=22.848 h=33.068
text x=133.426 y=164.79 len= fs=14 "C"
polygon 92.876,71.774,102.876,75.774,92.876,79.774,96.876,75.774 fill=#181818
line 60.507,75.774 -> 98.876,75.774
text x=67.507 y=69.965 len= fs=13 "m"
rect x=51.034 y=83.774 w=63.392 h=44.05
path M51.034,83.774 L114.034,83.774 L114.034,92.774 L104.034,102.774 L51.034,102.774 L51.034,83.774 w=2 s=#000
text x=64.034 y=99.671 len=18.392 fs=13 "ref"
text x=80.252 y=119.602 len= fs=12 "r"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over B : r
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 163 x 187
-- A
line 21.473,44.068 -> 21.473,142.824 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,142.824 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,142.824 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=142.824 w=22.946 h=33.068
text x=17 y=164.79 len= fs=14 "A"
rect x=46.078 y=142.824 w=23.1 h=33.068
text x=53.078 y=164.79 len= fs=14 "B"
rect x=79.178 y=142.824 w=22.848 h=33.068
text x=86.178 y=164.79 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=48.078 y=83.774 w=63.392 h=44.05
path M48.078,83.774 L111.078,83.774 L111.078,92.774 L101.078,102.774 L48.078,102.774 L48.078,83.774 w=2 s=#000
text x=61.078 y=99.671 len=18.392 fs=13 "ref"
text x=77.296 y=119.602 len= fs=12 "r"
path M118.47,88.774 L118.47,115.774 L147.47,115.774 L147.47,98.774 L137.47,88.774 L118.47,88.774 w=0.5
path M137.47,88.774 L137.47,98.774 L147.47,98.774 L137.47,88.774 w=0.5
text x=124.47 y=107.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r04.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over A, B : r
note right : one
note right : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 142 x 187
-- A
line 21.473,44.068 -> 21.473,142.824 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,142.824 dashed w=0.5
-- C
line 98.816,44.068 -> 98.816,142.824 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=142.824 w=22.946 h=33.068
text x=17 y=164.79 len= fs=14 "A"
rect x=54.292 y=142.824 w=23.1 h=33.068
text x=61.292 y=164.79 len= fs=14 "B"
rect x=87.392 y=142.824 w=22.848 h=33.068
text x=94.392 y=164.79 len= fs=14 "C"
polygon 53.842,71.774,63.842,75.774,53.842,79.774,57.842,75.774 fill=#181818
line 21.473,75.774 -> 59.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
path M82.392,88.774 L82.392,115.774 L125.392,115.774 L125.392,98.774 L115.392,88.774 L82.392,88.774 w=0.5
path M115.392,88.774 L115.392,98.774 L125.392,98.774 L115.392,88.774 w=0.5
text x=88.392 y=107.671 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r11.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over B, C : r
note left : a
note right : b
A -> C : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 165 x 219
-- A
line 23.688,44.068 -> 23.688,174.53 dashed w=0.5
-- B
line 59.843,44.068 -> 59.843,174.53 dashed w=0.5
-- C
line 104.261,44.068 -> 104.261,174.53 dashed w=0.5
rect x=12.215 y=10 w=22.946 h=33.068
text x=19.215 y=31.966 len= fs=14 "A"
rect x=48.293 y=10 w=23.1 h=33.068
text x=55.293 y=31.966 len= fs=14 "B"
rect x=92.837 y=10 w=22.848 h=33.068
text x=99.837 y=31.966 len= fs=14 "C"
rect x=12.215 y=174.53 w=22.946 h=33.068
text x=19.215 y=196.496 len= fs=14 "A"
rect x=48.293 y=174.53 w=23.1 h=33.068
text x=55.293 y=196.496 len= fs=14 "B"
rect x=92.837 y=174.53 w=22.848 h=33.068
text x=99.837 y=196.496 len= fs=14 "C"
polygon 47.843,71.774,57.843,75.774,47.843,79.774,51.843,75.774 fill=#181818
line 23.688,75.774 -> 53.843,75.774
text x=30.688 y=69.965 len= fs=13 "m"
rect x=50.293 y=83.774 w=63.392 h=44.05
path M50.293,83.774 L113.293,83.774 L113.293,92.774 L103.293,102.774 L50.293,102.774 L50.293,83.774 w=2 s=#000
text x=63.293 y=99.671 len=18.392 fs=13 "ref"
text x=79.511 y=119.602 len= fs=12 "r"
path M15,88.774 L15,115.774 L43,115.774 L43,98.774 L33,88.774 L15,88.774 w=0.5
path M33,88.774 L33,98.774 L43,98.774 L33,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "a"
path M120.685,88.774 L120.685,115.774 L148.685,115.774 L148.685,98.774 L138.685,88.774 L120.685,88.774 w=0.5
path M138.685,88.774 L138.685,98.774 L148.685,98.774 L138.685,88.774 w=0.5
text x=126.685 y=107.671 len= fs=13 "b"
polygon 92.261,152.53,102.261,156.53,92.261,160.53,96.261,156.53 fill=#181818
line 23.688,156.53 -> 98.261,156.53
text x=30.688 y=150.721 len= fs=13 "z"
```

### T175. A short message, `?` for the edge, ends W from the lifeline (1.2026.8)

§8.6's short-message bullet. Measured 2026-10-16 by burl-p8 (lane-puml-shortmsg) on the 1.2026.8 jar (sha256 `5e1ecfa8…c462`, `149874a`) through `~/.claude/burl-heavyslot.sh`: 37 probes, every one exit 0. On master `cf9bdd78` the shard refuses 36 as "a short message" and the bracket control s26 as an edge message in a group ("an end that is not a participant"). Now 35 are drawn as 1.2026.8 draws them, and s19, the short message in a group, falls through to s26's refusal. The reducer is T151's. Eleven of the probes, so that every rule is shown once: the four forms (s01-s04), a short arrow beside the border one it replaces (s23), bars (s16, and s36 under the right alignment, where the label follows the shifted end; s37, under center, is not shown), a circle at the stub's end, under the default and the right alignment (s11, s25), labels long enough to cross a lifeline (s29), and a note against each side (s27).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
?-> B : in
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 77 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=42.946 y=93.774 w=23.1 h=33.068
text x=49.946 y=115.74 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 19.108,75.774 -> 48.496,75.774
text x=26.108 y=69.965 len=11.388 fs=13 "in"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
A ->? : out
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 77 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=42.946 y=93.774 w=23.1 h=33.068
text x=49.946 y=115.74 len= fs=14 "B"
polygon 54.065,71.774,64.065,75.774,54.065,79.774,58.065,75.774 fill=#181818
line 21.473,75.774 -> 60.065,75.774
text x=28.473 y=69.965 len=20.592 fs=13 "out"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
?<- B : back
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 85 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 62.47,44.068 -> 62.47,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=50.92 y=10 w=23.1 h=33.068
text x=57.92 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=50.92 y=93.774 w=23.1 h=33.068
text x=57.92 y=115.74 len= fs=14 "B"
polygon 21,71.774,11,75.774,21,79.774,17,75.774 fill=#181818
line 15,75.774 -> 61.47,75.774
text x=27 y=69.965 len=28.47 fs=13 "back"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
A <-? : ret
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 77 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=42.946 y=93.774 w=23.1 h=33.068
text x=49.946 y=115.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
line 26.473,75.774 -> 61.867,75.774
text x=38.473 y=69.965 len=17.394 fs=13 "ret"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s23.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
[-> B : in
?-> B : in
B ->] : out
B ->? : out
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 110 x 233
-- A
line 21.473,44.068 -> 21.473,188.892 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,188.892 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=188.892 w=22.946 h=33.068
text x=17 y=210.858 len= fs=14 "A"
rect x=42.946 y=188.892 w=23.1 h=33.068
text x=49.946 y=210.858 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 10,75.774 -> 48.496,75.774
text x=26.108 y=69.965 len=11.388 fs=13 "in"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48 fill=#181818
line 19.108,107.48 -> 48.496,107.48
text x=26.108 y=101.671 len=11.388 fs=13 "in"
polygon 87.088,135.186,97.088,139.186,87.088,143.186,91.088,139.186 fill=#181818
line 54.496,139.186 -> 93.088,139.186
text x=61.496 y=133.377 len=20.592 fs=13 "out"
polygon 87.088,166.892,97.088,170.892,87.088,174.892,91.088,170.892 fill=#181818
line 54.496,170.892 -> 93.088,170.892
text x=61.496 y=165.083 len=20.592 fs=13 "out"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s16.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
activate B
?-> B : in
B ->? : out
?<- B : l
B <-? : r
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 110 x 233
-- A
line 21.473,44.068 -> 21.473,188.892 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,188.892 dashed w=0.5
-- 
rect x=49.496 y=52.068 w=10 h=136.824
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=188.892 w=22.946 h=33.068
text x=17 y=210.858 len= fs=14 "A"
rect x=42.946 y=188.892 w=23.1 h=33.068
text x=49.946 y=210.858 len= fs=14 "B"
polygon 37.496,71.774,47.496,75.774,37.496,79.774,41.496,75.774 fill=#181818
line 19.108,75.774 -> 43.496,75.774
text x=26.108 y=69.965 len=11.388 fs=13 "in"
polygon 87.088,103.48,97.088,107.48,87.088,111.48,91.088,107.48 fill=#181818
line 59.496,107.48 -> 93.088,107.48
text x=66.496 y=101.671 len=20.592 fs=13 "out"
polygon 38.142,135.186,28.142,139.186,38.142,143.186,34.142,139.186 fill=#181818
line 32.142,139.186 -> 48.496,139.186
text x=44.142 y=133.377 len= fs=13 "l"
polygon 70.496,166.892,60.496,170.892,70.496,174.892,66.496,170.892 fill=#181818
line 64.496,170.892 -> 82.865,170.892
text x=76.496 y=165.083 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
?o-> B : circ
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 77 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 55.203,44.068 -> 55.203,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=43.653 y=10 w=23.1 h=33.068
text x=50.653 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=43.653 y=93.774 w=23.1 h=33.068
text x=50.653 y=115.74 len= fs=14 "B"
ellipse cx=15.5 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 43.203,71.774,53.203,75.774,43.203,79.774,47.203,75.774 fill=#181818
line 20,75.774 -> 49.203,75.774
text x=23 y=69.965 len=21.203 fs=13 "circ"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s25.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
skinparam sequenceMessageAlign right
participant A
participant B
?o-> B : circ
A ->o? : circ
B <-o? : c3
?o<- B : c4
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 103 x 233
-- A
line 21.473,44.068 -> 21.473,188.892 dashed w=0.5
-- B
line 55.203,44.068 -> 55.203,188.892 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=43.653 y=10 w=23.1 h=33.068
text x=50.653 y=31.966 len= fs=14 "B"
rect x=10 y=188.892 w=22.946 h=33.068
text x=17 y=210.858 len= fs=14 "A"
rect x=43.653 y=188.892 w=23.1 h=33.068
text x=50.653 y=210.858 len= fs=14 "B"
ellipse cx=15.5 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 43.203,71.774,53.203,75.774,43.203,79.774,47.203,75.774 fill=#181818
line 20,75.774 -> 49.203,75.774
text x=17 y=69.965 len=21.203 fs=13 "circ"
ellipse cx=60.176 cy=106.73 rx=4 ry=4 w=1.5 fill=#000
polygon 43.176,103.48,53.176,107.48,43.176,111.48,47.176,107.48 fill=#181818
line 21.473,107.48 -> 49.176,107.48
text x=22.473 y=101.671 len=21.203 fs=13 "circ"
polygon 66.203,135.186,56.203,139.186,66.203,143.186,62.203,139.186 fill=#181818
ellipse cx=86.379 cy=138.436 rx=4 ry=4 w=1.5 fill=#000
line 60.203,139.186 -> 81.879,139.186
text x=66.203 y=133.377 len=13.676 fs=13 "c3"
ellipse cx=23.027 cy=170.142 rx=4 ry=4 w=1.5 fill=#000
polygon 40.027,166.892,30.027,170.892,40.027,174.892,36.027,170.892 fill=#181818
line 34.027,170.892 -> 54.203,170.892
text x=34.527 y=165.083 len=13.676 fs=13 "c4"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s29.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
participant C
?-> B : a label long enough to pass A
B ->? : a label long enough to pass C
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 429 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 214.05,44.068 -> 214.05,125.48 dashed w=0.5
-- C
line 247.024,44.068 -> 247.024,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=202.5 y=10 w=23.1 h=33.068
text x=209.5 y=31.966 len= fs=14 "B"
rect x=235.6 y=10 w=22.848 h=33.068
text x=242.6 y=31.966 len= fs=14 "C"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=202.5 y=125.48 w=23.1 h=33.068
text x=209.5 y=147.446 len= fs=14 "B"
rect x=235.6 y=125.48 w=22.848 h=33.068
text x=242.6 y=147.446 len= fs=14 "C"
polygon 202.05,71.774,212.05,75.774,202.05,79.774,206.05,75.774 fill=#181818
line 10,75.774 -> 208.05,75.774
text x=17 y=69.965 len=180.05 fs=13 "a label long enough to pass A"
polygon 406.009,103.48,416.009,107.48,406.009,111.48,410.009,107.48 fill=#181818
line 214.05,107.48 -> 412.009,107.48
text x=221.05 y=101.671 len=179.959 fs=13 "a label long enough to pass C"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s27.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A
participant B
?-> B : in
note left : nl
B ->? : out
note right : nr
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 110 x 182
-- A
line 21.473,44.068 -> 21.473,137.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,137.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=137.48 w=22.946 h=33.068
text x=17 y=159.446 len= fs=14 "A"
rect x=42.946 y=137.48 w=23.1 h=33.068
text x=49.946 y=159.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 19.108,75.774 -> 48.496,75.774
text x=26.108 y=69.965 len=11.388 fs=13 "in"
path M59.496,57.068 L59.496,84.068 L91.496,84.068 L91.496,67.068 L81.496,57.068 L59.496,57.068 w=0.5
path M81.496,57.068 L81.496,67.068 L91.496,67.068 L81.496,57.068 w=0.5
text x=65.496 y=75.965 len=11.388 fs=13 "nl"
polygon 87.088,109.48,97.088,113.48,87.088,117.48,91.088,113.48 fill=#181818
line 54.496,113.48 -> 93.088,113.48
text x=61.496 y=107.671 len=20.592 fs=13 "out"
path M15.093,94.774 L15.093,121.774 L49.093,121.774 L49.093,104.774 L39.093,94.774 L15.093,94.774 w=0.5
path M39.093,94.774 L39.093,104.774 L49.093,104.774 L39.093,94.774 w=0.5
text x=21.093 y=113.671 len=13.403 fs=13 "nr"
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s36.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
skinparam sequenceMessageAlign right
participant A
participant B
activate B
?-> B : in
?<- B : l
B ->? : out
B <-? : r
@enduml
--- geometry (08 Reducer + stroke width and fill)
SVG 110 x 233
-- A
line 21.473,44.068 -> 21.473,188.892 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,188.892 dashed w=0.5
-- 
rect x=49.496 y=52.068 w=10 h=136.824
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=188.892 w=22.946 h=33.068
text x=17 y=210.858 len= fs=14 "A"
rect x=42.946 y=188.892 w=23.1 h=33.068
text x=49.946 y=210.858 len= fs=14 "B"
polygon 37.496,71.774,47.496,75.774,37.496,79.774,41.496,75.774 fill=#181818
line 19.108,75.774 -> 43.496,75.774
text x=21.108 y=69.965 len=11.388 fs=13 "in"
polygon 38.142,103.48,28.142,107.48,38.142,111.48,34.142,107.48 fill=#181818
line 32.142,107.48 -> 48.496,107.48
text x=39.142 y=101.671 len= fs=13 "l"
polygon 87.088,135.186,97.088,139.186,87.088,143.186,91.088,139.186 fill=#181818
line 59.496,139.186 -> 93.088,139.186
text x=61.496 y=133.377 len=20.592 fs=13 "out"
polygon 70.496,166.892,60.496,170.892,70.496,174.892,66.496,170.892 fill=#181818
line 64.496,170.892 -> 82.865,170.892
text x=71.496 y=165.083 len= fs=13 "r"
```

### T176. A slanted arrow, `->(N)` (1.2026.8)

Probes s01-s24 on the 1.2026.8 jar (`149874a`), 2026-10-16
(lane-puml-slanted), each `participant A` / `participant B` and the body
shown. A's lifeline is at 21.473 and B's at 57.628 (the arrow's contacts 21.473
and 56.628); a level `A -> B : m` (s01) is the shaft
21.473 to 51.628 at 75.774, the head's tip at 55.628, the canvas 80 × 138.

- `A ->(10) B : m` (s02): the shaft 21.473,75.774 to 55.628,85.774; the
  head `47.056,79.253 55.628,85.774 44.924,86.963 49.845,84.174`, s01's
  rotated about its tip by atan2(10, 36.155); the label in place
  (28.473, 69.965); the canvas 80 × 148. `->(20)` (s03): to 95.774, the
  canvas 158.
- `A ->>(10) B` (s04): the same shaft, the two strokes from 55.628,85.774
  to 47.056,79.253 and 44.924,86.963.
- `A (10)<- B` and `B ->(10) A` (s05, s06), identical: the shaft
  56.628,75.774 to 21.473,85.774, the head
  `31.045,79.253 22.473,85.774 33.177,86.963 28.256,84.174`; the canvas
  158: inc1 and inc2 are both 10, and only the left end is drawn dropped.
  `A (10)<<- B` (s16): the strokes from 22.473,85.774, the canvas 148
  (inc2 is 0 behind an async head).
- `B (10)<- A` and `B (10)<<- A` (s19, s20) draw as `A ->(10) B` and
  `A ->>(10) B`: the ends are the picture's.
- `A <->(10) B`, `A (10)<-> B` and `A (5)<->(5) B` (s07-s09), identical:
  the left head level at 22.473,75.774, the shaft 26.473,75.774 to
  55.628,85.774, the right head as s02's; the canvas 148.
  `A <<->>(10) B` (s17): drawn level, the canvas 138.
- `A ->(10) B` with no label (s10): the shaft 21.473,58.068 to
  52.496,68.068, the head rotated by atan2(10, 33.023).
- The row is inc1 + inc2 taller: after `A ->(10) B : m` the next arrow is
  at 117.48 (s11), after `B ->(10) A : m` at 127.48 (s24), against 107.48
  after a level one (s18, where `A ->(10) B : n` is the second row:
  107.48 to 117.48). `A -->(10) B` (s12) is the same, dashed 2,2.
- Bars: `A ->(10) B ++ : m` (s13) opens B's bar at 85.774, the dropped
  end. With A's and B's bars open (s22) the shaft runs from 26.473, A's
  bar, and the head is rotated by atan2(10, 31.155), the contacts' gap
  plus 1. Answered by `return r` (s15), the return is slanted too: dotted,
  56.628,117.48 to 21.473,127.48, and B's bar closes at 127.48.
- `A ->(10) A : m` (s14) is drawn exactly as `A -> A : m` (s21): level,
  the canvas 94 × 151.
- Refused by 1.2026.8's own grammar: `B <-(10) A` (s23), and
  `A ->(10)x B` (corpus 03-0578).

Shown, through 08's reducer with T151's fields:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s04.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->>(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
line 55.628,85.774 -> 47.056,79.253
line 55.628,85.774 -> 44.924,86.963
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<- B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 158
-- A
line 21.473,44.068 -> 21.473,113.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,113.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=113.774 w=22.946 h=33.068
text x=17 y=135.74 len= fs=14 "A"
rect x=46.078 y=113.774 w=23.1 h=33.068
text x=53.078 y=135.74 len= fs=14 "B"
polygon 31.045,79.253,22.473,85.774,33.177,86.963,28.256,84.174 fill=#181818
line 56.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s16.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<<- B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
line 22.473,85.774 -> 31.045,79.253
line 22.473,85.774 -> 33.177,86.963
line 56.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s19.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B (10)<- A : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s07.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A <->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 26.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s17.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A <<->>(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
line 22.473,75.774 -> 32.473,71.774
line 22.473,75.774 -> 32.473,79.774
line 55.628,75.774 -> 45.628,71.774
line 55.628,75.774 -> 45.628,79.774
line 21.473,75.774 -> 56.628,75.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s10.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->(10) B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 131
-- A
line 21.473,44.068 -> 21.473,86.068 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,86.068 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=86.068 w=22.946 h=33.068
text x=17 y=108.034 len= fs=14 "A"
rect x=42.946 y=86.068 w=23.1 h=33.068
text x=49.946 y=108.034 len= fs=14 "B"
polygon 44.084,61.341,52.496,68.068,41.766,68.998,46.753,66.329 fill=#181818
line 21.473,58.068 -> 52.496,68.068
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s11.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->(10) B : m
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 180
-- A
line 21.473,44.068 -> 21.473,135.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,135.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=135.48 w=22.946 h=33.068
text x=17 y=157.446 len= fs=14 "A"
rect x=46.078 y=135.48 w=23.1 h=33.068
text x=53.078 y=157.446 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 45.628,113.48,55.628,117.48,45.628,121.48,49.628,117.48 fill=#181818
line 21.473,117.48 -> 51.628,117.48
text x=28.473 y=111.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s24.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B ->(10) A : m
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 190
-- A
line 21.473,44.068 -> 21.473,145.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,145.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=145.48 w=22.946 h=33.068
text x=17 y=167.446 len= fs=14 "A"
rect x=46.078 y=145.48 w=23.1 h=33.068
text x=53.078 y=167.446 len= fs=14 "B"
polygon 31.045,79.253,22.473,85.774,33.177,86.963,28.256,84.174 fill=#181818
line 56.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
polygon 45.628,123.48,55.628,127.48,45.628,131.48,49.628,127.48 fill=#181818
line 21.473,127.48 -> 51.628,127.48
text x=28.473 y=121.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s12.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774 dashed
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s13.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->(10) B ++ : m
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 180
-- A
line 21.473,44.068 -> 21.473,135.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,135.48 dashed w=0.5
-- 
rect x=57.628 y=85.774 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=135.48 w=22.946 h=33.068
text x=17 y=157.446 len= fs=14 "A"
rect x=51.078 y=135.48 w=23.1 h=33.068
text x=58.078 y=157.446 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 45.628,113.48,55.628,117.48,45.628,121.48,49.628,117.48 fill=#181818
line 21.473,117.48 -> 51.628,117.48
text x=28.473 y=111.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s15.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->(10) B ++ : m
return r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 200
-- A
line 21.473,44.068 -> 21.473,155.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,155.48 dashed w=0.5
-- 
rect x=57.628 y=85.774 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=155.48 w=22.946 h=33.068
text x=17 y=177.446 len= fs=14 "A"
rect x=51.078 y=155.48 w=23.1 h=33.068
text x=58.078 y=177.446 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 31.045,120.959,22.473,127.48,33.177,128.669,28.256,125.88 fill=#181818
line 56.628,117.48 -> 21.473,127.48 dashed
text x=38.473 y=111.671 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s22.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate A
activate B
A ->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=51.706
-- B
line 62.628,44.068 -> 62.628,103.774 dashed w=0.5
-- 
rect x=57.628 y=52.068 w=10 h=51.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=51.078 y=103.774 w=23.1 h=33.068
text x=58.078 y=125.74 len= fs=14 "B"
polygon 47.329,78.909,55.628,85.774,44.884,86.526,49.915,83.94 fill=#181818
line 26.473,75.774 -> 55.628,85.774
text x=33.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s14.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->(10) A : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,106.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=59.923 y=106.774 w=23.1 h=33.068
text x=66.923 y=128.74 len= fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len= fs=13 "m"
```

### T177. A box's stereotype and its inline colour (1.2026.8)

Burl-44, 2026-10-16, the 1.2026.8 jar at `149874a` (plantuml.burl note
37, `rnd3-boxstereo-2026-10-16.tar.gz`). `s01` is byte for byte `box
"Box"` less the embedded source. `s05`/`s07`: the key written last wins,
whichever stereotype the box line names first. `s24`: properties merge.
`s08`: the inline colour beats the stereotype. `c4a`: C4's own box. `n2`: a
label with `_`.

Re-recorded from 1.2026.10, plan 1354 M8 (2026-11-17): every transcript
below was re-run on the 1.2026.10 jar at `a00edda`, and only `s05` changed,
from `#F00` to `#0F0`. On 1.2026.8 the first stereotype in the box line
won, so `s05` drew `<<a>>`'s red.

`s01`, source:

```
box "Box" <<st>>
participant A
end box
A -> B : m
```

```
   box  x=16 y=11 w=48.411 h=145.548 fill=#DDD stroke:#181818;stroke-width:0.5;
   text x=28 y=24.897 13 fill=#000 "Box"
```

`s05`, source:

```
skinparam sequencebox<<a>>BackgroundColor #FF0000
skinparam sequencebox<<b>>BackgroundColor #00FF00
box "Box" <<a>><<b>>
participant A
end box
A -> B : m
```

```
   box  x=16 y=11 w=48.411 h=145.548 fill=#0F0 stroke:#181818;stroke-width:0.5;
   text x=28 y=24.897 13 fill=#000 "Box"
```

`s07`, source:

```
skinparam sequencebox<<a>>BackgroundColor #FF0000
skinparam sequencebox<<b>>BackgroundColor #00FF00
box "Box" <<b>><<a>>
participant A
end box
A -> B : m
```

```
   box  x=16 y=11 w=48.411 h=145.548 fill=#0F0 stroke:#181818;stroke-width:0.5;
   text x=28 y=24.897 13 fill=#000 "Box"
```

`s24`, source:

```
skinparam sequencebox<<a>>BackgroundColor #FF0000
skinparam sequencebox<<b>>BorderColor #00FF00
box "Box" <<a>><<b>>
participant A
end box
A -> B : m
```

```
   box  x=16 y=11 w=48.411 h=145.548 fill=#F00 stroke:#0F0;stroke-width:0.5;
   text x=28 y=24.897 13 fill=#000 "Box"
```

`s08`, source:

```
skinparam sequencebox<<st>>BackgroundColor #FF0000
box "Box" <<st>> #lightblue
participant A
end box
A -> B : m
```

```
   box  x=16 y=11 w=48.411 h=145.548 fill=#ADD8E6 stroke:#181818;stroke-width:0.5;
   text x=28 y=24.897 13 fill=#000 "Box"
```

`c4a`, source:

```
skinparam sequencebox<<boundary>> {
    FontColor #444444
    BackgroundColor transparent
    BorderColor #444444
    BorderStyle dashed
}
skinparam sequencebox<<container_boundary>> {
    FontColor #444444
    BackgroundColor transparent
    BorderColor #444444
    BorderStyle dashed
}
box "API Application\n<size:12>[container]</size>" <<container_boundary>><<boundary>>
participant A
end box
A -> B : m
```

```
   box  x=16 y=11 w=122.131 h=161.892 fill=none stroke:#444;stroke-width:0.5;
   text x=28 y=24.897 13 fill=#444 "API Application"
   text x=28 y=41.534 12 fill=#444 "[container]"
```

`n2`, source:

```
skinparam sequencebox<<container_boundary>>BackgroundColor #FF0000
box "Box" <<container_boundary>>
participant A
end box
A -> B : m
```

```
   box  x=16 y=11 w=48.411 h=145.548 fill=#F00 stroke:#181818;stroke-width:0.5;
   text x=28 y=24.897 13 fill=#000 "Box"
```

### T178. A participant's own colour fills its head and footbox (1.2026.8)

§8.2's head-colour paragraph. Measured 2026-10-16 by burl-p8 (lane-puml-partcolour) on the 1.2026.8 jar (sha256 `5e1ecfa8…c462`, `149874a`) through `~/.claude/burl-heavyslot.sh`: 25 probes, every one exit 0. Master `b46b1d3f` refuses 23 as "a participant's colour", c19 for `skinparam handwritten` and c25 for `<style>`, and those two stay refused. Of the 23, all but c22 now match 1.2026.8: geometry within 0.0015 by 08's comparer, every fill, and every text once both SVGs' character references are decoded (1.2026.8 writes `«` raw and the shard writes `&#171;`). c22, a gradient, stays refused by quirk 42, now as "a participant's colour #red-blue". The listing is every filled shape: its kind, its fill as `#rrggbb`, and its first point (`x,y` of a rect or ellipse centre, a path's `M`, a polygon's first pair). Twelve of the probes, so that every rule is shown once: a box and a named and a hex colour (c09), the glyph kinds (c03, c04, c15), the drawn kinds (c05), the colour over `participantBackgroundColor` and over its `<<S>>` key (c06, c12), `monochrome` both ways (c10, c23), a created head (c14), a re-declaration (c16), and a bar, which keeps its own colour (c20).
```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c09.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A#red
participant B #00f
A -> B : m
@enduml
--- fills (kind, fill, first point)
rect #ff0000 10,10
rect #0000ff 46.078,10
rect #ff0000 10,93.774
rect #0000ff 46.078,93.774
polygon #181818 45.628,71.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
actor A #lightblue
participant B
A -> B : m
@enduml
--- fills (kind, fill, first point)
ellipse #add8e6 23.5,18.5
path none 23.5,26.5
rect #e2e2f0 48.105,55
ellipse #add8e6 23.5,166.342
path none 23.5,174.342
rect #e2e2f0 48.105,138.774
polygon #181818 47.655,116.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
boundary A #red
control B #red
entity C #red
A -> B : m
B -> C : n
@enduml
--- fills (kind, fill, first point)
path none 14,14
ellipse #ff0000 43,26
ellipse #ff0000 85,26
polygon #181818 81,14
ellipse #ff0000 127,26
path none 14,165.548
ellipse #ff0000 43,177.548
ellipse #ff0000 85,177.548
polygon #181818 81,165.548
ellipse #ff0000 127,177.548
polygon #181818 73,88.774
polygon #181818 115,120.48
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c15.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
actor A #red
skinparam actorStyle awesome
actor B #red
A -> B : m
@enduml
--- fills (kind, fill, first point)
ellipse #ff0000 37.5,26.5
path #ff0000 37.5,46.5
ellipse #ff0000 102.5,26.5
path #ff0000 102.5,46.5
ellipse #ff0000 37.5,175.342
path #ff0000 37.5,195.342
ellipse #ff0000 102.5,175.342
path #ff0000 102.5,195.342
polygon #181818 90.5,117.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
database A #red
collections B #red
queue C #red
A -> B : m
B -> C : n
@enduml
--- fills (kind, fill, first point)
path #ff0000 10,20
path none 10,20
rect #ff0000 60,37
rect #ff0000 56,41
path #ff0000 98.1,46
path none 116.948,46
path #ff0000 10,185.548
path none 10,185.548
rect #ff0000 60,156.48
rect #ff0000 56,160.48
path #ff0000 98.1,156.48
path none 116.948,156.48
polygon #181818 57.55,102.774
polygon #181818 95.524,134.48
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c06.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
skinparam participantBackgroundColor yellow
participant A #red
participant B
A -> B : m
@enduml
--- fills (kind, fill, first point)
rect #ff0000 10,10
rect #ffff00 46.078,10
rect #ff0000 10,93.774
rect #ffff00 46.078,93.774
polygon #181818 45.628,71.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c12.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
skinparam participantBackgroundColor<<S>> yellow
participant A <<S>> #red
participant B <<S>>
A -> B : m
@enduml
--- fills (kind, fill, first point)
rect #ff0000 10,10
rect #ffff00 54.426,10
rect #ff0000 10,112.842
rect #ffff00 54.426,112.842
polygon #181818 59.639,90.842
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
skinparam monochrome true
participant A #red
A -> A : m
@enduml
--- fills (kind, fill, first point)
rect #4c4c4c 10,10
rect #4c4c4c 10,106.774
polygon #181818 32.473,84.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c23.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
skinparam monochrome reverse
participant A #red
actor B #00ff00
A -> B : m
@enduml
--- fills (kind, fill, first point)
rect #b3b3b3 10,55
ellipse #6a6a6a 57.628,18.5
path none 57.628,26.5
rect #b3b3b3 10,138.774
ellipse #6a6a6a 57.628,166.342
path none 57.628,174.342
polygon #e7e7e7 45.628,116.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c14.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A #red
create participant B #00ff00
A -> B : new
@enduml
--- fills (kind, fill, first point)
rect #ff0000 10,10
rect #ff0000 10,96.136
rect #00ff00 71.057,96.136
rect #00ff00 71.057,52.068
polygon #181818 59.057,71.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c16.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A #red
participant A
A -> A : m
@enduml
--- fills (kind, fill, first point)
rect #ff0000 10,10
rect #ff0000 10,106.774
polygon #181818 32.473,84.774
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c20.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
participant A #red
activate A
A -> A : m
@enduml
--- fills (kind, fill, first point)
rect #ffffff 16.473,52.068
rect #ff0000 10,10
rect #ff0000 10,106.774
polygon #181818 37.473,84.774
```

### T179. A slanted arrow with a decoration or half head at its far end (1.2026.8)

Probes d01-d18 on the 1.2026.8 jar (`149874a`), 2026-10-16
(lane-puml-slantdeco), each `participant A` / `participant B` and the body
shown, all exit 0. The 286 sources of burl-3a's 25,013 population that
lane-puml-slanted refused as "a slanted arrow with a circle, a cross, a
half head or an underscore" are all of this kind, and the jar draws every
one (A5d).

- `A x->(10) B` (d01) and `A o->(10) B` (d02): the left cross or circle
  level, the right head turned as in T176, the canvas 148.
- `A (10)<-o B` (d03): the left head turned and dropped to 85.774; the
  right circle dropped too, cy 85.024 (its level cy, 75.024, + 10), while
  the shaft's right end stays at 52.628,75.774; the canvas 158.
  `A (10)<-x B` (d04): the cross's two strokes, unturned, about 44.628,85.774,
  the shaft from 44.628,75.774.
- `A /->(10) B` and `A \->(10) B` (d05, d06), parsed as a filled left
  head and a half right head (03 S3): the left head level at 22.473,75.774,
  the right half head dropped to 85.774 and turned (three points,
  `47.056,79.253 55.628,85.774 45.99,83.108` for d05), the canvas 148.
  `A //->(10) B` (d08): an async left head and a half right one, so
  neither end drops: drawn level, the canvas 138.
- `A x->>(10) B` (d10): an async head at the far end still drops. The
  left cross stays level, and the async right head's two strokes drop to
  55.628,85.774 and turn, ending at 47.056,79.253 and 44.924,86.963; the
  canvas 148.
- `A -_>(10) B` (d07) draws as `A ->(10) B` (T176 s02).
- `A (10)<-/ B` and `A (10)<-\ B` (d12, d13) draw primitive for primitive
  as d06 and d05, although the `(10)` is written beside the left head: the
  left filled head stays level at 22.473,75.774, the right half head drops
  to 85.774 and turns, and the shaft runs from 26.473,75.774 to
  55.628,85.774; the canvas 148.
- `A X->(10) B` and `A (10)<-O B` (d14, d15) draw as their lowercase forms.
- With a label off (d17), a bar and a next row (d18): as T176.
- `!!` on a slanted arrow cuts the destroyed lifeline at its tile's bottom, both
  drops included (probes k01-k05): `A -> B !!` cuts B at 83.774, `A ->(10) B !!` at
  93.774, `A (10)<- B !!` and `B ->(10) A !!` cut A at 103.774 (20 lower: both
  drops are 10), and `A x->(10) B !!` at 93.774. Before lane-puml-slantdeco the
  shard cut at the tile's level height, 5 short on 7 of the population's 286.

Shown, through 08's reducer with T151's fields:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A x->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
line 28.473,70.774 -> 38.473,80.774 w=2
line 28.473,80.774 -> 38.473,70.774 w=2
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 33.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A o->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
ellipse cx=20.973 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 25.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<-o B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 158
-- A
line 21.473,44.068 -> 21.473,113.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,113.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=113.774 w=22.946 h=33.068
text x=17 y=135.74 len= fs=14 "A"
rect x=46.078 y=113.774 w=23.1 h=33.068
text x=53.078 y=135.74 len= fs=14 "B"
polygon 31.045,79.253,22.473,85.774,33.177,86.963,28.256,84.174 fill=#181818
ellipse cx=57.128 cy=85.024 rx=4 ry=4 w=1.5 fill=#000
line 52.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d04.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<-x B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 158
-- A
line 21.473,44.068 -> 21.473,113.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,113.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=113.774 w=22.946 h=33.068
text x=17 y=135.74 len= fs=14 "A"
rect x=46.078 y=113.774 w=23.1 h=33.068
text x=53.078 y=135.74 len= fs=14 "B"
polygon 31.045,79.253,22.473,85.774,33.177,86.963,28.256,84.174 fill=#181818
line 39.628,80.774 -> 49.628,90.774 w=2
line 39.628,90.774 -> 49.628,80.774 w=2
line 44.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A /->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
polygon 47.056,79.253,55.628,85.774,45.99,83.108 fill=#181818
line 26.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d06.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A \->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
polygon 45.99,83.108,55.628,85.774,44.924,86.963 fill=#181818
line 26.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d07.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -_>(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d08.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A //->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
line 22.473,75.774 -> 32.473,71.774
line 22.473,75.774 -> 32.473,79.774
polygon 45.628,71.774,55.628,75.774,45.628,75.774 fill=#181818
line 21.473,75.774 -> 56.628,75.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d09.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A o->>(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
ellipse cx=20.973 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
line 55.628,85.774 -> 47.056,79.253
line 55.628,85.774 -> 44.924,86.963
line 25.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d10.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A x->>(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
line 28.473,70.774 -> 38.473,80.774 w=2
line 28.473,80.774 -> 38.473,70.774 w=2
line 55.628,85.774 -> 47.056,79.253
line 55.628,85.774 -> 44.924,86.963
line 33.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d11.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<<-o B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
line 22.473,85.774 -> 31.045,79.253
line 22.473,85.774 -> 33.177,86.963
ellipse cx=57.128 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
line 52.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d12.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<-/ B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
polygon 45.99,83.108,55.628,85.774,44.924,86.963 fill=#181818
line 26.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d13.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<-\ B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
polygon 47.056,79.253,55.628,85.774,45.99,83.108 fill=#181818
line 26.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d14.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A X->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
line 28.473,70.774 -> 38.473,80.774 w=2
line 28.473,80.774 -> 38.473,70.774 w=2
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 33.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d15.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<-O B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 158
-- A
line 21.473,44.068 -> 21.473,113.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,113.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=113.774 w=22.946 h=33.068
text x=17 y=135.74 len= fs=14 "A"
rect x=46.078 y=113.774 w=23.1 h=33.068
text x=53.078 y=135.74 len= fs=14 "B"
polygon 31.045,79.253,22.473,85.774,33.177,86.963,28.256,84.174 fill=#181818
ellipse cx=57.128 cy=85.024 rx=4 ry=4 w=1.5 fill=#000
line 52.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d16.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A o<->(10) B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
ellipse cx=20.973 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 37.973,71.774,27.973,75.774,37.973,79.774,33.973,75.774 fill=#181818
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 31.973,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d17.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A x->(10) B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 131
-- A
line 21.473,44.068 -> 21.473,86.068 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,86.068 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=86.068 w=22.946 h=33.068
text x=17 y=108.034 len= fs=14 "A"
rect x=42.946 y=86.068 w=23.1 h=33.068
text x=49.946 y=108.034 len= fs=14 "B"
line 28.473,53.068 -> 38.473,63.068 w=2
line 28.473,63.068 -> 38.473,53.068 w=2
polygon 44.084,61.341,52.496,68.068,41.766,68.998,46.753,66.329 fill=#181818
line 33.473,58.068 -> 52.496,68.068
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d18.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<-o B ++ : m
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 190
-- A
line 21.473,44.068 -> 21.473,145.48 dashed w=0.5
-- 
rect x=16.473 y=85.774 w=10 h=59.706
-- B
line 62.628,44.068 -> 62.628,145.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=145.48 w=22.946 h=33.068
text x=17 y=167.446 len= fs=14 "A"
rect x=51.078 y=145.48 w=23.1 h=33.068
text x=58.078 y=167.446 len= fs=14 "B"
polygon 36.045,79.253,27.473,85.774,38.177,86.963,33.256,84.174 fill=#181818
ellipse cx=62.128 cy=85.024 rx=4 ry=4 w=1.5 fill=#000
line 57.628,75.774 -> 26.473,85.774
text x=43.473 y=69.965 len= fs=13 "m"
polygon 50.628,123.48,60.628,127.48,50.628,131.48,54.628,127.48 fill=#181818
line 26.473,127.48 -> 56.628,127.48
text x=33.473 y=121.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A ->(10) B !! : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
line 48.628,76.774 -> 66.628,94.774 w=2 s=#a80036
line 48.628,94.774 -> 66.628,76.774 w=2 s=#a80036
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A (10)<- B !! : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 158
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
line 12.473,76.774 -> 30.473,94.774 w=2 s=#a80036
line 12.473,94.774 -> 30.473,76.774 w=2 s=#a80036
-- B
line 57.628,44.068 -> 57.628,113.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=113.774 w=22.946 h=33.068
text x=17 y=135.74 len= fs=14 "A"
rect x=46.078 y=113.774 w=23.1 h=33.068
text x=53.078 y=135.74 len= fs=14 "B"
polygon 31.045,79.253,22.473,85.774,33.177,86.963,28.256,84.174 fill=#181818
line 56.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B !! : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,83.774 dashed w=0.5
line 48.628,66.774 -> 66.628,84.774 w=2 s=#a80036
line 48.628,84.774 -> 66.628,66.774 w=2 s=#a80036
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k04.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B ->(10) A !! : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 158
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
line 12.473,76.774 -> 30.473,94.774 w=2 s=#a80036
line 12.473,94.774 -> 30.473,76.774 w=2 s=#a80036
-- B
line 57.628,44.068 -> 57.628,113.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=113.774 w=22.946 h=33.068
text x=17 y=135.74 len= fs=14 "A"
rect x=46.078 y=113.774 w=23.1 h=33.068
text x=53.078 y=135.74 len= fs=14 "B"
polygon 31.045,79.253,22.473,85.774,33.177,86.963,28.256,84.174 fill=#181818
line 56.628,75.774 -> 21.473,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k05.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A x->(10) B !! : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
line 48.628,76.774 -> 66.628,94.774 w=2 s=#a80036
line 48.628,94.774 -> 66.628,76.774 w=2 s=#a80036
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
line 28.473,70.774 -> 38.473,80.774 w=2
line 28.473,80.774 -> 38.473,70.774 w=2
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 33.473,75.774 -> 55.628,85.774
text x=38.473 y=69.965 len= fs=13 "m"
```

### T180. A plain autonumber format draws its number in the label's regular weight (1.2026.8)

p23's transcript is re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17): its `skinparam padding 5` draws no banner on 1.2026.10, so every text sits 21.641 higher and the canvas is 121x168. The other probes are the 1.2026.8 record.

§8.3's numbered label. Measured 2026-11-06 by lane-puml-plainnum on the 1.2026.8 jar (sha256 `5e1ecfa8…c462`, `149874a`) through `~/.claude/burl-heavyslot.sh`: 28 probes (p01-p28), every one exit 0. Paul ruled plain formats in scope and quirk 21 kept to creole (REVIEW 707: *"(a) Plain formats in scope, Q21 stays creole"*).

- **A format with no creole tags** (`0`, `000`, `(0)`, `[0]`, `Step 0`, `Msg 0:`, `0.0`, `#,##0`) draws the number as one text, in the label's own font and size, at regular weight. The label's lines start 4 after the number's whole width, its blanks included: `"0 "` puts `m` a space further right (p26). The number follows `arrowFontSize` (p19), is centred on a two-line label (p20), and is padded by `skinparam padding` like a bold one (p23). `#,##0` groups under en-US (p12, 06's D15).
- **Start, step, stop, resume and inc** change which number is drawn, not how (p09, p10, p27; p11 is `inc A`). A `resume` with a new format draws that format from then on (p27).
- **A format that is exactly `<b>…</b>`** (the default `<b>0</b>`, `<b>[000]</b>`, and every dotted number) draws the number bold, as before (p13, p14).
- **Every other creole format is quirk 21, refused permanently**, as "an autonumber format with creole other than bold digits". That includes an unclosed `<b>[000]` (p15), which 1.2026.8 draws as it draws `<b>[000]</b>`, `Step <b>0</b>` (p16), `<b>0</b>:` (p17) and `<font color=red>0` (p18).

The listing is the SVG's size, then every text as its x, y, size, weight (400 or 700) and characters, with `&#160;` and U+00A0 read as a space (1.2026.8 writes U+00A0 raw). The shard must draw the same within 0.0015, text for text. Shown: every plain probe, and the two bold ones as the control.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 91 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=64.514 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=64.514 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "000"
A -> B : m
A -> B : n
@enduml
--- texts (x, y, size, weight, characters)
SVG 106 x 170
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=79.386 y=31.966 fs=14 w=400 "B"
text x=17.000 y=147.446 fs=14 w=400 "A"
text x=79.386 y=147.446 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "001"
text x=54.781 y=69.965 fs=13 w=400 "m"
text x=28.473 y=101.671 fs=13 w=400 "002"
text x=54.781 y=101.671 fs=13 w=400 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "(0)"
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 99 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=72.314 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=72.314 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "(1)"
text x=47.709 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "Step 0"
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 122 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=95.051 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=95.051 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "Step 1"
text x=70.446 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p06.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "Msg 0:"
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 124 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=97.391 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=97.391 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "Msg 1:"
text x=72.786 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p07.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0.0"
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 102 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=75.434 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=75.434 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1.0"
text x=50.829 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p08.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber 1 1 "[000]"
A -> B : x
@enduml
--- texts (x, y, size, weight, characters)
SVG 109 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=82.662 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=82.662 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "[001]"
text x=63.335 y=69.965 fs=13 w=400 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p09.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber 10 5 "0"
A -> B : m
A -> B : n
@enduml
--- texts (x, y, size, weight, characters)
SVG 99 x 170
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=71.950 y=31.966 fs=14 w=400 "B"
text x=17.000 y=147.446 fs=14 w=400 "A"
text x=71.950 y=147.446 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "10"
text x=47.345 y=69.965 fs=13 w=400 "m"
text x=28.473 y=101.671 fs=13 w=400 "15"
text x=47.345 y=101.671 fs=13 w=400 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
A -> B : m
autonumber stop
A -> B : n
autonumber resume
A -> B : o
@enduml
--- texts (x, y, size, weight, characters)
SVG 91 x 202
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=64.514 y=31.966 fs=14 w=400 "B"
text x=17.000 y=179.152 fs=14 w=400 "A"
text x=64.514 y=179.152 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 "m"
text x=28.473 y=101.671 fs=13 w=400 "n"
text x=28.473 y=133.377 fs=13 w=400 "2"
text x=39.909 y=133.377 fs=13 w=400 "o"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
A -> B : m
autonumber inc A
A -> B : n
@enduml
--- texts (x, y, size, weight, characters)
SVG 91 x 170
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=64.514 y=31.966 fs=14 w=400 "B"
text x=17.000 y=147.446 fs=14 w=400 "A"
text x=64.514 y=147.446 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 "m"
text x=28.473 y=101.671 fs=13 w=400 "3"
text x=39.909 y=101.671 fs=13 w=400 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p12.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber 1000 1000 "#,##0"
A -> B : m
A -> B : n
@enduml
--- texts (x, y, size, weight, characters)
SVG 117 x 170
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=90.306 y=31.966 fs=14 w=400 "B"
text x=17.000 y=147.446 fs=14 w=400 "A"
text x=90.306 y=147.446 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1,000"
text x=65.701 y=69.965 fs=13 w=400 "m"
text x=28.473 y=101.671 fs=13 w=400 "2,000"
text x=65.701 y=101.671 fs=13 w=400 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p19.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
skinparam arrowFontSize 20
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 102 x 148
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=75.063 y=31.966 fs=14 w=400 "B"
text x=17.000 y=125.274 fs=14 w=400 "A"
text x=75.063 y=125.274 fs=14 w=400 "B"
text x=28.473 y=77.448 fs=20 w=400 "1"
text x=43.913 y=77.448 fs=20 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p20.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
A -> B : m\nsecond line
@enduml
--- texts (x, y, size, weight, characters)
SVG 148 x 156
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=121.506 y=31.966 fs=14 w=400 "B"
text x=17.000 y=133.446 fs=14 w=400 "A"
text x=121.506 y=133.446 fs=14 w=400 "B"
text x=28.473 y=78.818 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 "m"
text x=39.909 y=87.671 fs=13 w=400 "second line"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p21.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
A -> A : self
B <- A : back
@enduml
--- texts (x, y, size, weight, characters)
SVG 107 x 183
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=80.829 y=31.966 fs=14 w=400 "B"
text x=17.000 y=160.446 fs=14 w=400 "A"
text x=80.829 y=160.446 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 "self"
text x=28.473 y=114.671 fs=13 w=400 "2"
text x=39.909 y=114.671 fs=13 w=400 "back"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p22.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
A -> B
@enduml
--- texts (x, y, size, weight, characters)
SVG 82 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=55.739 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=55.739 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 " "
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < p23.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17)
@startuml
!pragma teoz true
autonumber "0"
skinparam padding 5
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 121 x 168
text x=22.000 y=36.966 fs=14 w=400 "A"
text x=89.514 y=36.966 fs=14 w=400 "B"
text x=22.000 y=140.740 fs=14 w=400 "A"
text x=89.514 y=140.740 fs=14 w=400 "B"
text x=38.473 y=84.965 fs=13 w=400 "1"
text x=59.909 y=84.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p26.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0 "
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 94 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=67.894 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=67.894 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=43.289 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p27.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
A -> B : m
autonumber stop
A -> B : n
autonumber resume 5 "[0]"
A -> B : o
@enduml
--- texts (x, y, size, weight, characters)
SVG 95 x 202
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=68.778 y=31.966 fs=14 w=400 "B"
text x=17.000 y=179.152 fs=14 w=400 "A"
text x=68.778 y=179.152 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 "m"
text x=28.473 y=101.671 fs=13 w=400 "n"
text x=28.473 y=133.377 fs=13 w=400 "[2]"
text x=48.463 y=133.377 fs=13 w=400 "o"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p28.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "0"
skinparam monochrome true
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 91 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=64.514 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=64.514 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=400 "1"
text x=39.909 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p13.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "<b>0</b>"
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 92 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=64.920 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=64.920 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=700 "1"
text x=40.315 y=69.965 fs=13 w=400 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p14.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
autonumber "<b>[000]</b>"
A -> B : m
@enduml
--- texts (x, y, size, weight, characters)
SVG 117 x 138
text x=17.000 y=31.966 fs=14 w=400 "A"
text x=89.971 y=31.966 fs=14 w=400 "B"
text x=17.000 y=115.740 fs=14 w=400 "A"
text x=89.971 y=115.740 fs=14 w=400 "B"
text x=28.473 y=69.965 fs=13 w=700 "[001]"
text x=65.366 y=69.965 fs=13 w=400 "m"
```

### T181. A newpage text as its page's title: alone, on several pages, with the other chrome, and its text (1.2026.8)

C6, measured 2026-11-06 for Q59 (lane-puml-newpagetitle) on the 1.2026.8 jar
(sha256 `5e1ecfa8...c462`), file mode (`-tsvg -o out`, one SVG per page).
Each block lists the canvas, the first head and every text in a `title`,
`header`, `footer` or `caption` group (its class first). What the probes
show, beyond T162:

- A newpage title needs no document title (p1), and each page takes the
  text of the `newpage` that opens it, a bare one giving none (p2, page 3).
- The text is the title's block in every respect: bold 14, centered, x =
  15 when it is the widest layer, `\n` splitting it (p7), creole drawn
  as runs (p6, which the shard refuses by name as C5 does a title).
- It is the text as the parser reads it (G16): after `newpage`'s `:` (p5), and **with
  its quotes** (p10: `"Quoted"` is drawn quoted, where `title "..."`
  drops them, T161). Text with no letter, digit, `_` or `.` is no title
  (p4, G16). Its own spaces are trimmed (p16), and an empty line in it is
  drawn as a line of U+00A0, as in a title (p17).
- The shard checks a newpage title's text as it checks a title's (C5), so
  the quotes p10 keeps, and p11's `<`, are refused by name, as they are
  in a `title`; p6's creole and p17's empty line likewise. Each refuses
  the whole diagram, its page 1 included, in both modes, as a refused
  `title` does.
- It widens only its page (p3, 290 wide against page 1's 91), and on a
  page as wide as the diagram it is centered over it (p15). The header,
  footer and caption sit round it as round a title (p3, p9), and a legend
  repeats on every page (p13).
- Pipe mode (`-tsvg -pipe`) prints page 1 alone, byte-identical to file
  mode's page 1 apart from the `plantuml-src` line, on all 17 probes. So
  a newpage title never reaches pipe output.
- 1.2026.3's text art (`-tutxt`, pipe and file mode) draws one page with
  the document title only and drops every newpage title, as the shard's
  text art already does (`spec/txt/newpage_draws_a_rule.puml`).

```
$ java -jar plantuml-1.2026.8.jar -tsvg p1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage second page title
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 151px x 191px
  head0 x=39.92 y=50.068 w=22.946 h=33.068
  title   x=15        y=29.966     14 B  tl=119.094   fill=#000     'second page title'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  A -> B : one
  newpage Two
  A -> B : two
  newpage
  A -> B : three
  newpage Four
  A -> B : four
  @enduml
  -> canvas 100px x 189px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=45.281    y=29.966     14 B  tl=-         fill=#000     'T'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 100px x 202px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=35.106    y=29.966     14 B  tl=28.57     fill=#000     'Two'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 3 of) p2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 100px x 162px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 4 of) p2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 100px x 191px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=33.432    y=29.966     14 B  tl=31.92     fill=#000     'Four'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  header H
  footer F
  caption C
  A -> B : one
  newpage a much longer second page title here
  A -> B : two
  @enduml
  -> canvas 91px x 241px
  head0 x=10 y=64.688 w=22.946 h=33.068
  header  x=76.844    y=15.69      10    tl=-         fill=#888     'H'
  title   x=40.516    y=44.586     14 B  tl=-         fill=#000     'T'
  caption x=40.203    y=214.496    14    tl=-         fill=#000     'C'
  footer  x=42.032    y=231.288    10    tl=-         fill=#888     'F'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 290px x 243px
  head0 x=109.589 y=64.688 w=22.946 h=33.068
  header  x=276.022   y=15.69      10    tl=-         fill=#888     'H'
  title   x=15        y=44.586     14 B  tl=258.432   fill=#000     'a much longer second page title here'
  caption x=139.792   y=216.496    14    tl=-         fill=#000     'C'
  footer  x=141.621   y=233.288    10    tl=-         fill=#888     'F'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage    
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p4.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 151px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p5.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage : colon title
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p5.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 101px x 191px
  head0 x=14.956 y=50.068 w=22.946 h=33.068
  title   x=15        y=29.966     14 B  tl=69.167    fill=#000     'colon title'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p6.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage **bold** title
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p6.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 94px x 191px
  head0 x=11.427 y=50.068 w=22.946 h=33.068
  title   x=15        y=29.966     14 B  tl=31.052    fill=#000     'bold'
  title   x=49.692    y=29.966     14 B  tl=27.415    fill=#000     'title'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p7.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage first\nsecond
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p7.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 210px
  head0 x=10 y=69.136 w=22.946 h=33.068
  title   x=30.548    y=29.966     14 B  tl=28.157    fill=#000     'first'
  title   x=19.788    y=49.034     14 B  tl=49.679    fill=#000     'second'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p8.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage x
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p8.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 191px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=40.705    y=29.966     14 B  tl=-         fill=#000     'x'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p9.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  left header L
  right footer R
  A -> B : one
  newpage Page Two
  A -> B : two
  @enduml
  -> canvas 91px x 179px
  head0 x=10 y=24.62 w=22.946 h=33.068
  header  x=5         y=15.69      10    tl=-         fill=#888     'L'
  footer  x=78.034    y=169.152    10    tl=-         fill=#888     'R'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p9.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 98px x 221px
  head0 x=13.768 y=64.688 w=22.946 h=33.068
  header  x=5         y=15.69      10    tl=-         fill=#888     'L'
  title   x=15        y=44.586     14 B  tl=66.79     fill=#000     'Page Two'
  footer  x=85.57     y=211.22     10    tl=-         fill=#888     'R'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title T
  A -> B : one
  newpage "Quoted"
  A -> B : two
  @enduml
  -> canvas 91px x 189px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=40.516    y=29.966     14 B  tl=-         fill=#000     'T'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 96px x 191px
  head0 x=12.643 y=50.068 w=22.946 h=33.068
  title   x=15        y=29.966     14 B  tl=64.54     fill=#000     '"Quoted"'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage a & b < c
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 191px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=15.533    y=29.966     14 B  tl=58.187    fill=#000     'a & b < c'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p12.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  title
  multi
  end title
  A -> B : one
  newpage Two
  A -> B : two
  @enduml
  -> canvas 91px x 189px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=26.523    y=29.966     14 B  tl=36.207    fill=#000     'multi'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p12.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 191px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=30.342    y=29.966     14 B  tl=28.57     fill=#000     'Two'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p13.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  legend
  L
  end legend
  A -> B : one
  newpage Two
  A -> B : two
  @enduml
  -> canvas 91px x 203px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p13.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 245px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=30.342    y=29.966     14 B  tl=28.57     fill=#000     'Two'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p14.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  @newpage Two
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p14.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 191px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=30.342    y=29.966     14 B  tl=28.57     fill=#000     'Two'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p15.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage Two
  A -> B : a much longer message than the title
  newpage W
  @enduml
  -> canvas 296px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p15.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 296px x 202px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=132.769   y=29.966     14 B  tl=28.57     fill=#000     'Two'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 3 of) p15.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 296px x 160px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=140.325   y=29.966     14 B  tl=-         fill=#000     'W'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p16.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage    Two   
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p16.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 191px
  head0 x=10 y=50.068 w=22.946 h=33.068
  title   x=30.342    y=29.966     14 B  tl=28.57     fill=#000     'Two'
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg p17.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  @startuml
  A -> B : one
  newpage a\n\nb
  A -> B : two
  @enduml
  -> canvas 91px x 149px
  head0 x=10 y=10 w=22.946 h=33.068
```
```
$ java -jar plantuml-1.2026.8.jar -tsvg (page 2 of) p17.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
  -> canvas 91px x 230px
  head0 x=10 y=88.204 w=22.946 h=33.068
  title   x=40.481    y=29.966     14 B  tl=-         fill=#000     'a'
  title   x=42.807    y=49.034     14 B  tl=-         fill=#000     '\xa0'
  title   x=40.103    y=68.102     14 B  tl=-         fill=#000     'b'
```

### T183. A destroy after a ref, or after a merged note, draws no cross (1.2026.8)

Probes r1, r2, m1, c1-c4, b1-b3, a divider, and burl-support's r02 and r03 on the 1.2026.8 jar (`149874a`), 2026-11-06 (lane-puml-destroyref), each `participant A` / `participant B` and the body shown, all exit 0. They reduce pop25013's `af4e67b4/u8f/src/f466.puml`, where a `destroy` between two `ref`s drew a cross the jar does not. The fault needs neither the `newpage` that source has nor the second ref.

Re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17): m1 was re-run on the 1.2026.10 jar (`a00eddaf`) and its transcript below rewritten in place. Its `/` note is over one participant, so 1.2026.10 draws its deprecation warning (upstream 2c679666) in a banner above the diagram, and the cross is still not drawn. The other probes have no `/` note and are as recorded from 1.2026.8.

1.2026.8 draws a destroy's cross from the bar history (`LiveBoxes.drawDestroys`), at a step whose message `isNextEventADestroy` (`LiveBoxes.java:212-234`). That walk starts after the message, steps over every `Note` and every `LifeEvent`, and returns false at the first other event. A `destroy` after a ref or a gap is still attached to the message, because `SequenceDiagram.activate` (`SequenceDiagram.java:378-405`) moves its anchor only at a message, a divider or a group `end`. So nothing draws the cross: `LifeEventTile` draws one only for a destroy with no message (`LifeEventTile.java:124-126`).

- `A -> B : x` / `ref over B` / `destroy B` (r1) and the same with `ref over A` (r2): no cross. B's lifeline stops at 132.824, the destroy line's place.
- `A -> B : x` / `note over A : a` / `/ note over B : b` / `destroy B` (m1): no cross. `/` merges the second note into the first (`SequenceDiagram.addNote`, `tryMerge`), and the merged `Notes` is not a `Note`.
- The cross is drawn after two notes (c1), after a note and an `&` note beside it (c2), after a lone `/ note` with no note before it to merge with (c3), and after another participant's `activate` (c4).
- At a bar the jar draws no cross and runs the bar on past the message: 80.756 tall from y 52.068 after an `activate B` before the message (b1), 57.05 from y 75.774 after `A -> B ++ : x` (b2), and 69.412 from 52.068 with the merged note (b3). This was read as the foot of the body and refused by name, "a destroy after a ref or a merged note, at an activation bar". T199 measured the end: it is the destroy line, where B's lifeline is cut (b1: 132.824, against the foot's 142.824), and the shard now draws it.
- The bar that counts is the one still open at the `destroy` line. A `deactivate` between the message and the ref closes it there, and the jar draws the bar as usual with no cross (burl-support's break pass, 2026-11-07): `A -> B ++ : m` / `deactivate B` / `ref over A, B : r` / `destroy B` (r03) draws the 13-tall bar at 75.774, and `activate B` / `A -> B : m` / `deactivate B` / the ref / `destroy B` (r02) draws the initial bar 23.706 tall from 52.068.
- A divider between moves the destroy's anchor, and the jar draws it as a free destroy in its own row, the cross at 129.48-147.48 (`Divider.dealWith` is false); a group `end` does the same, read off `GroupingLeaf` and not probed. A group start or a `newpage` between is already refused by name ("a lifeline command after a group start or else, on the message before it", "... after a newpage, ..."). A delay between is refused by the jar ("You cannot Activate/Deactivate just after a ...").
- **Before 2026-11-06 the shard drew the cross** at the message's arrow, a silent wrong picture on master. Over burl-3a's 25,013-source population this was the one REF->DIFF when lane-puml-newpagetitle lifted the newpage-title refusal.

Shown through 08's reducer, plus, on lines, polygons and paths, ` w=` a stroke width other than 1 and ` s=` a stroke colour other than #181818, and ` fill=` on polygons:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r1.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
ref over B
r
end ref
destroy B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 187
-- A
line 21.473,44.068 -> 21.473,142.824 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,132.824 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=142.824 w=22.946 h=33.068
text x=17 y=164.79 len= fs=14 "A"
rect x=42.946 y=142.824 w=23.1 h=33.068
text x=49.946 y=164.79 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=44.946 y=83.774 w=63.392 h=44.05
path M44.946,83.774 L107.946,83.774 L107.946,92.774 L97.946,102.774 L44.946,102.774 L44.946,83.774 w=2 s=#000
text x=57.946 y=99.671 len=18.392 fs=13 "ref"
text x=74.164 y=119.602 len= fs=12 "r"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < m1.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
note over A : a
/ note over B : b
destroy B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 198
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 29.146,65.709 -> 29.146,153.121 dashed w=0.5
-- B
line 67.791,65.709 -> 67.791,143.121 dashed w=0.5
rect x=17.674 y=31.641 w=22.946 h=33.068
text x=24.674 y=53.607 len= fs=14 "A"
rect x=56.241 y=31.641 w=23.1 h=33.068
text x=63.241 y=53.607 len= fs=14 "B"
rect x=17.674 y=153.121 w=22.946 h=33.068
text x=24.674 y=175.087 len= fs=14 "A"
rect x=56.241 y=153.121 w=23.1 h=33.068
text x=63.241 y=175.087 len= fs=14 "B"
polygon 55.791,93.415,65.791,97.415,55.791,101.415,59.791,97.415 fill=#181818
line 29.146,97.415 -> 61.791,97.415
text x=36.146 y=91.606 len= fs=13 "x"
path M15,110.415 L15,137.415 L43,137.415 L43,120.415 L33,110.415 L15,110.415 w=0.5
path M33,110.415 L33,120.415 L43,120.415 L33,110.415 w=0.5
text x=21 y=129.312 len= fs=13 "a"
path M53.293,110.415 L53.293,137.415 L81.293,137.415 L81.293,120.415 L71.293,110.415 L53.293,110.415 w=0.5
path M71.293,110.415 L71.293,120.415 L81.293,120.415 L71.293,110.415 w=0.5
text x=59.293 y=129.312 len= fs=13 "b"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b1.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
A -> B : x
ref over A, B : r
destroy B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 187
-- A
line 21.473,44.068 -> 21.473,142.824 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,132.824 dashed w=0.5
-- 
rect x=60.842 y=52.068 w=10 h=80.756
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=10 y=142.824 w=22.946 h=33.068
text x=17 y=164.79 len= fs=14 "A"
rect x=54.292 y=142.824 w=23.1 h=33.068
text x=61.292 y=164.79 len= fs=14 "B"
polygon 48.842,71.774,58.842,75.774,48.842,79.774,52.842,75.774 fill=#181818
line 21.473,75.774 -> 54.842,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
```


### T184. A multicast message, `A -> B & C`: one more arrow for each extra receiver (1.2026.8)

Probes m01-m18 and m20-m30 on the 1.2026.8 jar (`149874a`), 2026-11-06 and -07
(lane-puml-multicast), each run in pipe mode through
`~/.claude/burl-heavyslot.sh`, all exit 0. A multicast is the first thing
the shard refused in 84 of burl-3a's 25,013 population sources and 4 of
the corpus, all of the form `A -> B & C : label` (A5e). Fifteen more
probes, each compared as a sorted set of primitives with the same source
with the receivers declared and no `&`, drew the control's picture plus
one arrow for each extra receiver: the same canvas, columns, rows and
group and box frames.

- `A -> B & C : m` (m01): the extra arrow to C at 77.774, 2 below the
  message's arrow at 75.774, from A's lifeline, with no label. With
  `& D` (m02) the next is at 79.774.
- Receivers on both sides of the sender, `B -> C & A` (m03): the arrow to
  A is turned round and runs from 26.473 to B's lifeline at 53.496. In
  `A <- B & C` (m04) the sender is B, so the extra arrow runs from B to C.
- An activated sender (m05) starts its extra arrow on its lifeline at
  21.473, where the message's own starts at the bar's edge, 26.473. An
  activated receiver (m06) gets the arrow's tip 2 short of its lifeline,
  as if it had no bar.
- `A -> B & C ++` (m07) opens B's bar only.
- Every kind of end is the message's own: a slant (m08, 77.774 to 87.774),
  a cross (m09), a circle (m10), an async head (m11), a colour (m12), and
  `[hidden]`, which draws neither arrow (m13).
- `A -> A & B` (m14) draws the self-message and B's column, and no arrow
  to B. `A -> B & A` (m15) draws a 0-wide arrow at A: its head's tip at
  19.473 and its shaft from 21.473 to 15.473.
- Inside `alt` (m16) the frame keeps its size: the extra arrow ends at
  C's lifeline, outside it.
- Seven extra receivers drawn last (m17): the last head's lowest point is
  93.774, and the lifelines end 10 below it, at 103.774, where m01's end
  at 93.774; the canvas is 148, not 138. Nine, followed by a message
  (m18): the last head reaches 97.774, into the next row, which starts at
  93.774, and nothing grows. Hidden (m20), nothing is drawn and nothing
  grows. Slanted (m21), the lowest head counts 4 below its dropped tip,
  95.774, though its turned points reach only 95.028, and the lifelines
  end at 105.774. Async half heads (m25) reach only their arrow's y,
  89.774, so the lifelines end at 99.774. Two extra crosses (m26) pass the
  tile's end by 1, since a cross reaches 5 below its arrow: the lifelines
  end at 94.774 and the canvas is 139. An async head under a slant (m27)
  is two strokes, counted as they are drawn, turned: the lowest stroke end
  is 95.028, and the lifelines end at 105.028. A bar on the last receiver
  changes neither (m29, a filled head, 105.774; m30, an async head under
  two bars, 105.028), since an extra arrow ends on the lifeline whatever
  bars it holds.
- No legal arrow has a circle as its lowest point: `-o`, `o-` and `o-o`
  are syntax errors on the jar ("Illegal sequence arrow", exit 200), and
  a circle with a head beside it reaches 2.25 below its arrow, where the
  head reaches 4. So a circle never sets the body's end, and the shard
  does not count one (A5e).
- Under `hide unlinked` (m22), a receiver an earlier message links draws
  as any other. One no other event names crashes the jar (A5e). A
  self-message's receiver that no other event names (m28) is dropped with
  its column, and the jar draws the self-message without crashing.
- With `responseMessageBelowArrow` (m23) the extra arrow is still 2 below
  the message's arrow, at 58.068.
- A receiver written twice (m24) gets two arrows, 2 apart.

Shown, through 08's reducer with T151's fields:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m01.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 21.473,77.774 -> 84.602,77.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m02.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
A -> B & C & D : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 147 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
rect x=112.026 y=93.774 w=24.22 h=33.068
text x=119.026 y=115.74 len= fs=14 "D"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 21.473,77.774 -> 84.602,77.774
polygon 112.136,75.774,122.136,79.774,112.136,83.774,116.136,79.774 fill=#181818
line 21.473,79.774 -> 118.136,79.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m03.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
B -> C & A : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,93.774 dashed w=0.5
-- C
line 90.651,44.068 -> 90.651,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=79.227 y=10 w=22.848 h=33.068
text x=86.227 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=42.946 y=93.774 w=23.1 h=33.068
text x=49.946 y=115.74 len= fs=14 "B"
rect x=79.227 y=93.774 w=22.848 h=33.068
text x=86.227 y=115.74 len= fs=14 "C"
polygon 32.473,73.774,22.473,77.774,32.473,81.774,28.473,77.774 fill=#181818
line 26.473,77.774 -> 53.496,77.774
polygon 78.651,71.774,88.651,75.774,78.651,79.774,82.651,75.774 fill=#181818
line 54.496,75.774 -> 84.651,75.774
text x=61.496 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m04.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A <- B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 57.628,77.774 -> 84.602,77.774
polygon 32.473,71.774,22.473,75.774,32.473,79.774,28.473,75.774 fill=#181818
line 26.473,75.774 -> 56.628,75.774
text x=38.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m05.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
activate A
A -> B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=41.706
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 21.473,77.774 -> 84.602,77.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 26.473,75.774 -> 51.628,75.774
text x=33.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m06.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
activate C
A -> B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
-- 
rect x=85.602 y=52.068 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 21.473,77.774 -> 84.602,77.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m07.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B & C ++ : m
B -> A : r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,125.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=49.706
-- C
line 95.602,44.068 -> 95.602,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=51.078 y=125.48 w=23.1 h=33.068
text x=58.078 y=147.446 len= fs=14 "B"
rect x=84.178 y=125.48 w=22.848 h=33.068
text x=91.178 y=147.446 len= fs=14 "C"
polygon 83.602,73.774,93.602,77.774,83.602,81.774,87.602,77.774 fill=#181818
line 21.473,77.774 -> 89.602,77.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 fill=#181818
line 26.473,107.48 -> 56.628,107.48
text x=38.473 y=101.671 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m08.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A ->(10) B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
rect x=79.178 y=103.774 w=22.848 h=33.068
text x=86.178 y=125.74 len= fs=14 "C"
polygon 79.278,82.383,88.602,87.774,78.132,90.301,82.664,86.915 fill=#181818
line 21.473,77.774 -> 88.602,87.774
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m09.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A ->x B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
line 72.602,72.774 -> 82.602,82.774 w=2
line 72.602,82.774 -> 82.602,72.774 w=2
line 21.473,77.774 -> 77.602,77.774
line 39.628,70.774 -> 49.628,80.774 w=2
line 39.628,80.774 -> 49.628,70.774 w=2
line 21.473,75.774 -> 44.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m10.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A ->o B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
ellipse cx=90.102 cy=77.024 rx=4 ry=4 w=1.5 fill=#000
polygon 73.102,73.774,83.102,77.774,73.102,81.774,77.102,77.774 fill=#181818
line 21.473,77.774 -> 79.102,77.774
ellipse cx=57.128 cy=75.024 rx=4 ry=4 w=1.5 fill=#000
polygon 40.128,71.774,50.128,75.774,40.128,79.774,44.128,75.774 fill=#181818
line 21.473,75.774 -> 46.128,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m11.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A ->> B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
line 88.602,77.774 -> 78.602,73.774
line 88.602,77.774 -> 78.602,81.774
line 21.473,77.774 -> 89.602,77.774
line 55.628,75.774 -> 45.628,71.774
line 55.628,75.774 -> 45.628,79.774
line 21.473,75.774 -> 56.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m12.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -[#red]> B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 s=#F00 fill=#F00
line 21.473,77.774 -> 84.602,77.774 s=#F00
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 s=#F00 fill=#F00
line 21.473,75.774 -> 51.628,75.774 s=#F00
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m13.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -[hidden]> B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m14.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A & B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,106.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=59.923 y=106.774 w=23.1 h=33.068
text x=66.923 y=128.74 len= fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m15.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B & A : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
polygon 9.473,73.774,19.473,77.774,9.473,81.774,13.473,77.774 fill=#181818
line 21.473,77.774 -> 15.473,77.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < m16.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M2 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
alt x
A -> B & C : m
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 151 x 186
rect x=13 y=56.068 w=106.647 h=61.412
-- A
line 29,44.068 -> 29,141.48 dashed w=0.5
-- B
line 65.155,44.068 -> 65.155,141.48 dashed w=0.5
-- C
line 128.647,44.068 -> 128.647,141.48 dashed w=0.5
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.605 y=10 w=23.1 h=33.068
text x=60.605 y=31.966 len= fs=14 "B"
rect x=117.223 y=10 w=22.848 h=33.068
text x=124.223 y=31.966 len= fs=14 "C"
rect x=17.527 y=141.48 w=22.946 h=33.068
text x=24.527 y=163.446 len= fs=14 "A"
rect x=53.605 y=141.48 w=23.1 h=33.068
text x=60.605 y=163.446 len= fs=14 "B"
rect x=117.223 y=141.48 w=22.848 h=33.068
text x=124.223 y=163.446 len= fs=14 "C"
path M13,56.068 L74.559,56.068 L74.559,65.774 L64.559,75.774 L13,75.774 L13,56.068 w=1.5 s=#000
rect x=13 y=56.068 w=106.647 h=61.412
text x=28 y=70.965 len=16.559 fs=13 "alt"
text x=89.559 y=69.827 len=14.088 fs=11 "[x]"
polygon 116.647,107.48,126.647,111.48,116.647,115.48,120.647,111.48 fill=#181818
line 29,111.48 -> 122.647,111.48
polygon 53.155,105.48,63.155,109.48,53.155,113.48,57.155,109.48 fill=#181818
line 29,109.48 -> 59.155,109.48
text x=36 y=103.671 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m17.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
participant F
participant G
participant H
participant I
A -> B & C & D & E & F & G & H & I : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 307 x 148
-- A
line 21.473,44.068 -> 21.473,103.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,103.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,103.774 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,103.774 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,103.774 dashed w=0.5
-- F
line 188.663,44.068 -> 188.663,103.774 dashed w=0.5
-- G
line 221.392,44.068 -> 221.392,103.774 dashed w=0.5
-- H
line 255.675,44.068 -> 255.675,103.774 dashed w=0.5
-- I
line 287.235,44.068 -> 287.235,103.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=178.03 y=10 w=21.266 h=33.068
text x=185.03 y=31.966 len= fs=14 "F"
rect x=209.296 y=10 w=24.192 h=33.068
text x=216.296 y=31.966 len= fs=14 "G"
rect x=243.488 y=10 w=24.374 h=33.068
text x=250.488 y=31.966 len= fs=14 "H"
rect x=277.862 y=10 w=18.746 h=33.068
text x=284.862 y=31.966 len= fs=14 "I"
rect x=10 y=103.774 w=22.946 h=33.068
text x=17 y=125.74 len= fs=14 "A"
rect x=46.078 y=103.774 w=23.1 h=33.068
text x=53.078 y=125.74 len= fs=14 "B"
rect x=79.178 y=103.774 w=22.848 h=33.068
text x=86.178 y=125.74 len= fs=14 "C"
rect x=112.026 y=103.774 w=24.22 h=33.068
text x=119.026 y=125.74 len= fs=14 "D"
rect x=146.246 y=103.774 w=21.784 h=33.068
text x=153.246 y=125.74 len= fs=14 "E"
rect x=178.03 y=103.774 w=21.266 h=33.068
text x=185.03 y=125.74 len= fs=14 "F"
rect x=209.296 y=103.774 w=24.192 h=33.068
text x=216.296 y=125.74 len= fs=14 "G"
rect x=243.488 y=103.774 w=24.374 h=33.068
text x=250.488 y=125.74 len= fs=14 "H"
rect x=277.862 y=103.774 w=18.746 h=33.068
text x=284.862 y=125.74 len= fs=14 "I"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 21.473,77.774 -> 84.602,77.774
polygon 112.136,75.774,122.136,79.774,112.136,83.774,116.136,79.774 fill=#181818
line 21.473,79.774 -> 118.136,79.774
polygon 145.138,77.774,155.138,81.774,145.138,85.774,149.138,81.774 fill=#181818
line 21.473,81.774 -> 151.138,81.774
polygon 176.663,79.774,186.663,83.774,176.663,87.774,180.663,83.774 fill=#181818
line 21.473,83.774 -> 182.663,83.774
polygon 209.392,81.774,219.392,85.774,209.392,89.774,213.392,85.774 fill=#181818
line 21.473,85.774 -> 215.392,85.774
polygon 243.675,83.774,253.675,87.774,243.675,91.774,247.675,87.774 fill=#181818
line 21.473,87.774 -> 249.675,87.774
polygon 275.235,85.774,285.235,89.774,275.235,93.774,279.235,89.774 fill=#181818
line 21.473,89.774 -> 281.235,89.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m18.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
participant F
participant G
participant H
participant I
participant J
participant K
A -> B & C & D & E & F & G & H & I & J & K : m
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 368 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,125.48 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,125.48 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,125.48 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,125.48 dashed w=0.5
-- F
line 188.663,44.068 -> 188.663,125.48 dashed w=0.5
-- G
line 221.392,44.068 -> 221.392,125.48 dashed w=0.5
-- H
line 255.675,44.068 -> 255.675,125.48 dashed w=0.5
-- I
line 287.235,44.068 -> 287.235,125.48 dashed w=0.5
-- J
line 315.519,44.068 -> 315.519,125.48 dashed w=0.5
-- K
line 345.763,44.068 -> 345.763,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=178.03 y=10 w=21.266 h=33.068
text x=185.03 y=31.966 len= fs=14 "F"
rect x=209.296 y=10 w=24.192 h=33.068
text x=216.296 y=31.966 len= fs=14 "G"
rect x=243.488 y=10 w=24.374 h=33.068
text x=250.488 y=31.966 len= fs=14 "H"
rect x=277.862 y=10 w=18.746 h=33.068
text x=284.862 y=31.966 len= fs=14 "I"
rect x=306.608 y=10 w=17.822 h=33.068
text x=313.608 y=31.966 len= fs=14 "J"
rect x=334.43 y=10 w=22.666 h=33.068
text x=341.43 y=31.966 len= fs=14 "K"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=46.078 y=125.48 w=23.1 h=33.068
text x=53.078 y=147.446 len= fs=14 "B"
rect x=79.178 y=125.48 w=22.848 h=33.068
text x=86.178 y=147.446 len= fs=14 "C"
rect x=112.026 y=125.48 w=24.22 h=33.068
text x=119.026 y=147.446 len= fs=14 "D"
rect x=146.246 y=125.48 w=21.784 h=33.068
text x=153.246 y=147.446 len= fs=14 "E"
rect x=178.03 y=125.48 w=21.266 h=33.068
text x=185.03 y=147.446 len= fs=14 "F"
rect x=209.296 y=125.48 w=24.192 h=33.068
text x=216.296 y=147.446 len= fs=14 "G"
rect x=243.488 y=125.48 w=24.374 h=33.068
text x=250.488 y=147.446 len= fs=14 "H"
rect x=277.862 y=125.48 w=18.746 h=33.068
text x=284.862 y=147.446 len= fs=14 "I"
rect x=306.608 y=125.48 w=17.822 h=33.068
text x=313.608 y=147.446 len= fs=14 "J"
rect x=334.43 y=125.48 w=22.666 h=33.068
text x=341.43 y=147.446 len= fs=14 "K"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 21.473,77.774 -> 84.602,77.774
polygon 112.136,75.774,122.136,79.774,112.136,83.774,116.136,79.774 fill=#181818
line 21.473,79.774 -> 118.136,79.774
polygon 145.138,77.774,155.138,81.774,145.138,85.774,149.138,81.774 fill=#181818
line 21.473,81.774 -> 151.138,81.774
polygon 176.663,79.774,186.663,83.774,176.663,87.774,180.663,83.774 fill=#181818
line 21.473,83.774 -> 182.663,83.774
polygon 209.392,81.774,219.392,85.774,209.392,89.774,213.392,85.774 fill=#181818
line 21.473,85.774 -> 215.392,85.774
polygon 243.675,83.774,253.675,87.774,243.675,91.774,247.675,87.774 fill=#181818
line 21.473,87.774 -> 249.675,87.774
polygon 275.235,85.774,285.235,89.774,275.235,93.774,279.235,89.774 fill=#181818
line 21.473,89.774 -> 281.235,89.774
polygon 303.519,87.774,313.519,91.774,303.519,95.774,307.519,91.774 fill=#181818
line 21.473,91.774 -> 309.519,91.774
polygon 333.763,89.774,343.763,93.774,333.763,97.774,337.763,93.774 fill=#181818
line 21.473,93.774 -> 339.763,93.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 45.628,103.48,55.628,107.48,45.628,111.48,49.628,107.48 fill=#181818
line 21.473,107.48 -> 51.628,107.48
text x=28.473 y=101.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m20.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
A -[hidden]> B & C & D & E : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 179 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,93.774 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
rect x=112.026 y=93.774 w=24.22 h=33.068
text x=119.026 y=115.74 len= fs=14 "D"
rect x=146.246 y=93.774 w=21.784 h=33.068
text x=153.246 y=115.74 len= fs=14 "E"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m21.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
A ->(10) B & C & D & E : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 179 x 150
-- A
line 21.473,44.068 -> 21.473,105.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,105.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,105.774 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,105.774 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,105.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=10 y=105.774 w=22.946 h=33.068
text x=17 y=127.74 len= fs=14 "A"
rect x=46.078 y=105.774 w=23.1 h=33.068
text x=53.078 y=127.74 len= fs=14 "B"
rect x=79.178 y=105.774 w=22.848 h=33.068
text x=86.178 y=127.74 len= fs=14 "C"
rect x=112.026 y=105.774 w=24.22 h=33.068
text x=119.026 y=127.74 len= fs=14 "D"
rect x=146.246 y=105.774 w=21.784 h=33.068
text x=153.246 y=127.74 len= fs=14 "E"
polygon 79.278,82.383,88.602,87.774,78.132,90.301,82.664,86.915 fill=#181818
line 21.473,77.774 -> 88.602,87.774
polygon 112.571,84.823,122.136,89.774,111.795,92.786,116.164,89.192 fill=#181818
line 21.473,79.774 -> 122.136,89.774
polygon 145.459,87.05,155.138,91.774,144.871,95.028,149.154,91.333 fill=#181818
line 21.473,81.774 -> 155.138,91.774
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m22.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
hide unlinked
participant A
participant B
participant C
participant D
A -> C : first
A -> B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,125.48 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=46.078 y=125.48 w=23.1 h=33.068
text x=53.078 y=147.446 len= fs=14 "B"
rect x=79.178 y=125.48 w=22.848 h=33.068
text x=86.178 y=147.446 len= fs=14 "C"
polygon 78.602,71.774,88.602,75.774,78.602,79.774,82.602,75.774 fill=#181818
line 21.473,75.774 -> 84.602,75.774
text x=28.473 y=69.965 len=24.115 fs=13 "first"
polygon 78.602,105.48,88.602,109.48,78.602,113.48,82.602,109.48 fill=#181818
line 21.473,109.48 -> 84.602,109.48
polygon 45.628,103.48,55.628,107.48,45.628,111.48,49.628,107.48 fill=#181818
line 21.473,107.48 -> 51.628,107.48
text x=28.473 y=101.671 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m23.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
skinparam responseMessageBelowArrow true
participant A
participant B
participant C
A <- B & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
polygon 78.602,54.068,88.602,58.068,78.602,62.068,82.602,58.068 fill=#181818
line 57.628,58.068 -> 84.602,58.068
polygon 32.473,52.068,22.473,56.068,32.473,60.068,28.473,56.068 fill=#181818
line 26.473,56.068 -> 56.628,56.068
text x=38.473 y=70.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m24.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B & C & C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 138
-- A
line 21.473,44.068 -> 21.473,93.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,93.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,93.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=93.774 w=22.946 h=33.068
text x=17 y=115.74 len= fs=14 "A"
rect x=46.078 y=93.774 w=23.1 h=33.068
text x=53.078 y=115.74 len= fs=14 "B"
rect x=79.178 y=93.774 w=22.848 h=33.068
text x=86.178 y=115.74 len= fs=14 "C"
polygon 78.602,73.774,88.602,77.774,78.602,81.774,82.602,77.774 fill=#181818
line 21.473,77.774 -> 84.602,77.774
polygon 78.602,75.774,88.602,79.774,78.602,83.774,82.602,79.774 fill=#181818
line 21.473,79.774 -> 84.602,79.774
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m25.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
participant F
participant G
participant H
participant I
A -\\ B & C & D & E & F & G & H & I : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 307 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,99.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,99.774 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,99.774 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,99.774 dashed w=0.5
-- F
line 188.663,44.068 -> 188.663,99.774 dashed w=0.5
-- G
line 221.392,44.068 -> 221.392,99.774 dashed w=0.5
-- H
line 255.675,44.068 -> 255.675,99.774 dashed w=0.5
-- I
line 287.235,44.068 -> 287.235,99.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=178.03 y=10 w=21.266 h=33.068
text x=185.03 y=31.966 len= fs=14 "F"
rect x=209.296 y=10 w=24.192 h=33.068
text x=216.296 y=31.966 len= fs=14 "G"
rect x=243.488 y=10 w=24.374 h=33.068
text x=250.488 y=31.966 len= fs=14 "H"
rect x=277.862 y=10 w=18.746 h=33.068
text x=284.862 y=31.966 len= fs=14 "I"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=46.078 y=99.774 w=23.1 h=33.068
text x=53.078 y=121.74 len= fs=14 "B"
rect x=79.178 y=99.774 w=22.848 h=33.068
text x=86.178 y=121.74 len= fs=14 "C"
rect x=112.026 y=99.774 w=24.22 h=33.068
text x=119.026 y=121.74 len= fs=14 "D"
rect x=146.246 y=99.774 w=21.784 h=33.068
text x=153.246 y=121.74 len= fs=14 "E"
rect x=178.03 y=99.774 w=21.266 h=33.068
text x=185.03 y=121.74 len= fs=14 "F"
rect x=209.296 y=99.774 w=24.192 h=33.068
text x=216.296 y=121.74 len= fs=14 "G"
rect x=243.488 y=99.774 w=24.374 h=33.068
text x=250.488 y=121.74 len= fs=14 "H"
rect x=277.862 y=99.774 w=18.746 h=33.068
text x=284.862 y=121.74 len= fs=14 "I"
line 88.602,77.774 -> 78.602,73.774
line 21.473,77.774 -> 89.602,77.774
line 122.136,79.774 -> 112.136,75.774
line 21.473,79.774 -> 123.136,79.774
line 155.138,81.774 -> 145.138,77.774
line 21.473,81.774 -> 156.138,81.774
line 186.663,83.774 -> 176.663,79.774
line 21.473,83.774 -> 187.663,83.774
line 219.392,85.774 -> 209.392,81.774
line 21.473,85.774 -> 220.392,85.774
line 253.675,87.774 -> 243.675,83.774
line 21.473,87.774 -> 254.675,87.774
line 285.235,89.774 -> 275.235,85.774
line 21.473,89.774 -> 286.235,89.774
line 55.628,75.774 -> 45.628,71.774
line 21.473,75.774 -> 56.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m26.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
A ->x B & C & D : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 147 x 139
-- A
line 21.473,44.068 -> 21.473,94.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,94.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,94.774 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,94.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=10 y=94.774 w=22.946 h=33.068
text x=17 y=116.74 len= fs=14 "A"
rect x=46.078 y=94.774 w=23.1 h=33.068
text x=53.078 y=116.74 len= fs=14 "B"
rect x=79.178 y=94.774 w=22.848 h=33.068
text x=86.178 y=116.74 len= fs=14 "C"
rect x=112.026 y=94.774 w=24.22 h=33.068
text x=119.026 y=116.74 len= fs=14 "D"
line 72.602,72.774 -> 82.602,82.774 w=2
line 72.602,82.774 -> 82.602,72.774 w=2
line 21.473,77.774 -> 77.602,77.774
line 106.136,74.774 -> 116.136,84.774 w=2
line 106.136,84.774 -> 116.136,74.774 w=2
line 21.473,79.774 -> 111.136,79.774
line 39.628,70.774 -> 49.628,80.774 w=2
line 39.628,80.774 -> 49.628,70.774 w=2
line 21.473,75.774 -> 44.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m27.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
A ->>(10) B & C & D & E : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 179 x 150
-- A
line 21.473,44.068 -> 21.473,105.028 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,105.028 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,105.028 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,105.028 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,105.028 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=10 y=105.028 w=22.946 h=33.068
text x=17 y=126.994 len= fs=14 "A"
rect x=46.078 y=105.028 w=23.1 h=33.068
text x=53.078 y=126.994 len= fs=14 "B"
rect x=79.178 y=105.028 w=22.848 h=33.068
text x=86.178 y=126.994 len= fs=14 "C"
rect x=112.026 y=105.028 w=24.22 h=33.068
text x=119.026 y=126.994 len= fs=14 "D"
rect x=146.246 y=105.028 w=21.784 h=33.068
text x=153.246 y=126.994 len= fs=14 "E"
line 88.602,87.774 -> 79.278,82.383
line 88.602,87.774 -> 78.132,90.301
line 21.473,77.774 -> 88.602,87.774
line 122.136,89.774 -> 112.571,84.823
line 122.136,89.774 -> 111.795,92.786
line 21.473,79.774 -> 122.136,89.774
line 155.138,91.774 -> 145.459,87.05
line 155.138,91.774 -> 144.871,95.028
line 21.473,81.774 -> 155.138,91.774
line 55.628,85.774 -> 47.056,79.253
line 55.628,85.774 -> 44.924,86.963
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m28.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
hide unlinked
participant A
participant B
A -> A & B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 82 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m29.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
activate E
A ->(10) B & C & D & E : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 179 x 150
-- A
line 21.473,44.068 -> 21.473,105.774 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,105.774 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,105.774 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,105.774 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,105.774 dashed w=0.5
-- 
rect x=152.138 y=52.068 w=10 h=53.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=10 y=105.774 w=22.946 h=33.068
text x=17 y=127.74 len= fs=14 "A"
rect x=46.078 y=105.774 w=23.1 h=33.068
text x=53.078 y=127.74 len= fs=14 "B"
rect x=79.178 y=105.774 w=22.848 h=33.068
text x=86.178 y=127.74 len= fs=14 "C"
rect x=112.026 y=105.774 w=24.22 h=33.068
text x=119.026 y=127.74 len= fs=14 "D"
rect x=146.246 y=105.774 w=21.784 h=33.068
text x=153.246 y=127.74 len= fs=14 "E"
polygon 79.278,82.383,88.602,87.774,78.132,90.301,82.664,86.915 fill=#181818
line 21.473,77.774 -> 88.602,87.774
polygon 112.571,84.823,122.136,89.774,111.795,92.786,116.164,89.192 fill=#181818
line 21.473,79.774 -> 122.136,89.774
polygon 145.459,87.05,155.138,91.774,144.871,95.028,149.154,91.333 fill=#181818
line 21.473,81.774 -> 155.138,91.774
polygon 47.056,79.253,55.628,85.774,44.924,86.963,49.845,84.174 fill=#181818
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m30.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
participant E
activate E
activate E
A ->>(10) B & C & D & E : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 179 x 150
-- A
line 21.473,44.068 -> 21.473,105.028 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,105.028 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,105.028 dashed w=0.5
-- D
line 124.136,44.068 -> 124.136,105.028 dashed w=0.5
-- E
line 157.138,44.068 -> 157.138,105.028 dashed w=0.5
-- 
rect x=152.138 y=52.068 w=10 h=52.96
-- 
rect x=157.138 y=52.068 w=10 h=52.96
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=112.026 y=10 w=24.22 h=33.068
text x=119.026 y=31.966 len= fs=14 "D"
rect x=146.246 y=10 w=21.784 h=33.068
text x=153.246 y=31.966 len= fs=14 "E"
rect x=10 y=105.028 w=22.946 h=33.068
text x=17 y=126.994 len= fs=14 "A"
rect x=46.078 y=105.028 w=23.1 h=33.068
text x=53.078 y=126.994 len= fs=14 "B"
rect x=79.178 y=105.028 w=22.848 h=33.068
text x=86.178 y=126.994 len= fs=14 "C"
rect x=112.026 y=105.028 w=24.22 h=33.068
text x=119.026 y=126.994 len= fs=14 "D"
rect x=146.246 y=105.028 w=21.784 h=33.068
text x=153.246 y=126.994 len= fs=14 "E"
line 88.602,87.774 -> 79.278,82.383
line 88.602,87.774 -> 78.132,90.301
line 21.473,77.774 -> 88.602,87.774
line 122.136,89.774 -> 112.571,84.823
line 122.136,89.774 -> 111.795,92.786
line 21.473,79.774 -> 122.136,89.774
line 155.138,91.774 -> 145.459,87.05
line 155.138,91.774 -> 144.871,95.028
line 21.473,81.774 -> 155.138,91.774
line 55.628,85.774 -> 47.056,79.253
line 55.628,85.774 -> 44.924,86.963
line 21.473,75.774 -> 55.628,85.774
text x=28.473 y=69.965 len= fs=13 "m"
```

### T185. A leftward self-message that opens or closes a bar two or more deep (1.2026.8)

Probes on the 1.2026.8 jar (`149874a`), 2026-11-06 (lane-puml-leftself), all
exit 0, each `A -> Bob : x`, L `activate Bob` lines, the self-message, and
`Bob -> A : z`. Before this, master refused these as "a leftward
self-message opening two bars, or opening or closing a bar three deep": 144
first refusals in burl-3a's 25,013-source population, none in the corpus.

`ComponentRoseSelfArrow.drawLeftSide` (`:176-230` at `149874a`) places a
leftward loop's two horizontal legs from two inputs that
`CommunicationTileSelf.drawU` (`:129-157`) hands it: the sign of the area's
`deltaX1`, which is `levelIgnore - levelConsidere`, and `level`, which is
`levelIgnore`, the bars open before the message. The message opens a bar
(`++`, or an `activate` after it) when `deltaX1 < 0`. It closes one (`--`, a
`deactivate` after it) when `deltaX1 > 0`. How many bars it opens or closes
does not enter. With C the lifeline, L the bars open before the message,
and the far leg 5 further left whenever L > 0 (T99):

| The message | Top leg ends at | Return tip at |
|---|---|---|
| opens a bar | `C - 1` at L = 0, `C - 6` at L >= 1 | `C - 7 + 5 L` |
| closes a bar | `C - 6` at L = 1, `C - 11 + 5 L` at L >= 2 | `C - 2` at L = 1, `C - 7` at L >= 2 |
| neither | `C - 1` at L = 0, `C - 6` at L = 1, `C - 11 + 5 L` at L >= 2 | `C - 2` at L = 0, `C - 7` at L = 1, `C - 12 + 5 L` at L >= 2 |

The bars themselves are drawn as any nested bars are (T129). Up to two bars
before the message, the table agrees with the rule in A5 (T96-T101), which
reads the edge from the depth after the message. Past that, the two differ:
opening a third bar, the top leg stays at `C - 6` where the depth rule puts
it 5 further right for each bar past two, and a loop that opens two bars at
once ends its tip at `C - 7 + 5 L`, as one bar does. Closing at L >= 2, the
tip stays at `C - 7`.

Measured over L = 0 to 4 with `++`, `--`, one to three `activate` lines,
`++` with an `activate`, one `deactivate` and a `return` (45 probes), and at
L = 2 and 3 with a note left, right or over, in a group and in an `alt`, on
the first column with a short and a wide label, with a three-line label,
dotted, with `<<-`, `o<-` and `x<-`, under autonumber, three loops in a row,
with no label, with `!!`, and a self `return` (44 probes). The shard draws
every one as the jar does, except the forms it refuses by other names:
closing two bars at once, a `&` on the self-message, and a note that is not
against the tile before it.

Shown, through 08's reducer with T151's fields: opening a third bar (ls01),
opening two bars at depth 0 (ls02), closing at L = 3 (ls03), and opening two
bars at L = 4 (ls04).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < ls01.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> Bob : x
activate Bob
activate Bob
Bob <- Bob ++ : y
Bob -> A : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- Bob
line 71.473,44.068 -> 71.473,170.186 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=94.412
-- 
rect x=71.473 y=75.774 w=10 h=94.412
-- 
rect x=76.473 y=120.48 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.383 y=10 w=40.18 h=33.068
text x=58.383 y=31.966 len=26.18 fs=14 "Bob"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=51.383 y=170.186 w=40.18 h=33.068
text x=58.383 y=192.152 len=26.18 fs=14 "Bob"
polygon 59.473,71.774,69.473,75.774,59.473,79.774,63.473,75.774 fill=#181818
line 21.473,75.774 -> 65.473,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 24.473,107.48 -> 65.473,107.48
line 24.473,107.48 -> 24.473,120.48
line 24.473,120.48 -> 74.473,120.48
polygon 64.473,116.48,74.473,120.48,64.473,124.48,68.473,120.48 fill=#181818
text x=23.473 y=101.671 len= fs=13 "y"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186 fill=#181818
line 26.473,152.186 -> 75.473,152.186
text x=38.473 y=146.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < ls02.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> Bob : x
Bob <- Bob : y
activate Bob
activate Bob
Bob -> A : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- Bob
line 71.473,44.068 -> 71.473,170.186 dashed w=0.5
-- 
rect x=66.473 y=120.48 w=10 h=49.706
-- 
rect x=71.473 y=120.48 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.383 y=10 w=40.18 h=33.068
text x=58.383 y=31.966 len=26.18 fs=14 "Bob"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=51.383 y=170.186 w=40.18 h=33.068
text x=58.383 y=192.152 len=26.18 fs=14 "Bob"
polygon 59.473,71.774,69.473,75.774,59.473,79.774,63.473,75.774 fill=#181818
line 21.473,75.774 -> 65.473,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 29.473,107.48 -> 70.473,107.48
line 29.473,107.48 -> 29.473,120.48
line 29.473,120.48 -> 64.473,120.48
polygon 54.473,116.48,64.473,120.48,54.473,124.48,58.473,120.48 fill=#181818
text x=28.473 y=101.671 len= fs=13 "y"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186 fill=#181818
line 26.473,152.186 -> 70.473,152.186
text x=38.473 y=146.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < ls03.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> Bob : x
activate Bob
activate Bob
activate Bob
Bob <- Bob : y
deactivate Bob
Bob -> A : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- Bob
line 71.473,44.068 -> 71.473,170.186 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=94.412
-- 
rect x=71.473 y=75.774 w=10 h=94.412
-- 
rect x=76.473 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.383 y=10 w=40.18 h=33.068
text x=58.383 y=31.966 len=26.18 fs=14 "Bob"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=51.383 y=170.186 w=40.18 h=33.068
text x=58.383 y=192.152 len=26.18 fs=14 "Bob"
polygon 64.473,71.774,74.473,75.774,64.473,79.774,68.473,75.774 fill=#181818
line 21.473,75.774 -> 70.473,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 24.473,107.48 -> 75.473,107.48
line 24.473,107.48 -> 24.473,120.48
line 24.473,120.48 -> 64.473,120.48
polygon 54.473,116.48,64.473,120.48,54.473,124.48,58.473,120.48 fill=#181818
text x=23.473 y=101.671 len= fs=13 "y"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186 fill=#181818
line 26.473,152.186 -> 70.473,152.186
text x=38.473 y=146.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < ls04.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> Bob : x
activate Bob
activate Bob
activate Bob
activate Bob
Bob <- Bob ++ : y
activate Bob
Bob -> A : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 112 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- Bob
line 71.473,44.068 -> 71.473,170.186 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=94.412
-- 
rect x=71.473 y=75.774 w=10 h=94.412
-- 
rect x=76.473 y=75.774 w=10 h=94.412
-- 
rect x=81.473 y=75.774 w=10 h=94.412
-- 
rect x=86.473 y=120.48 w=10 h=49.706
-- 
rect x=91.473 y=120.48 w=10 h=49.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.383 y=10 w=40.18 h=33.068
text x=58.383 y=31.966 len=26.18 fs=14 "Bob"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=51.383 y=170.186 w=40.18 h=33.068
text x=58.383 y=192.152 len=26.18 fs=14 "Bob"
polygon 69.473,71.774,79.473,75.774,69.473,79.774,73.473,75.774 fill=#181818
line 21.473,75.774 -> 75.473,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 24.473,107.48 -> 65.473,107.48
line 24.473,107.48 -> 24.473,120.48
line 24.473,120.48 -> 84.473,120.48
polygon 74.473,116.48,84.473,120.48,74.473,124.48,78.473,120.48 fill=#181818
text x=23.473 y=101.671 len= fs=13 "y"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186 fill=#181818
line 26.473,152.186 -> 90.473,152.186
text x=38.473 y=146.377 len= fs=13 "z"
```

### T186. A lifeline command after a gap or a ref steps at its own place (1.2026.8)

A10's *command past a gap or a ref*, measured 2026-11-06 by lane-puml-lifecmd on the 1.2026.8 jar (`149874a`, sha256 `5e1ecfa8...c462`), with `-tsvg -pipe` through `~/.claude/burl-heavyslot.sh` and the oracle's font set. The probes cover an `activate` after `|||` (g01), after `||45||` (g02), of the sender (g06), and twice (g07). They cover a `deactivate` of a bar open across the message after `|||` (g03) and after `||45||` (g04), and of the bar the message opened (g05, drawn the same before this rule). A note after the gap is n01. An `activate` after a ref over its participant is r01, and after a ref over the other one r02. A `deactivate` after a ref is r03 and r04. A `/` note row between the gap and an `activate` changes nothing (s3, with a ref in place of the gap s3r): the look-ahead has already stopped at the gap. A note right of B between the gap and an `activate B` is na1: the note clears the bar that activate opens, by A12a (T187), and the bar starts under the note. Every bar starts or ends at the top of the command's own tile, which is the bottom of the gap or the ref, or of the note in n01 and na1. The same probes without the pragma, in file mode, draw the same bars, and with `...` or `... text ...` in the gap's place each one is an error ("Error line 4"; 04 T30).

Re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17): s3, s3r, h02 and h09 were re-run on the 1.2026.10 jar (`a00eddaf`) and their transcripts below rewritten in place. Each has a `/` note over one participant, so 1.2026.10 draws its deprecation warning (upstream 2c679666) in a banner above the diagram. The others have no `/` note and are as recorded from 1.2026.8.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
|||
activate B
B -> A : r
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 227
-- A
line 21.473,44.068 -> 21.473,182.186 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,182.186 dashed w=0.5
-- 
rect x=52.628 y=108.774 w=10 h=23.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=182.186 w=22.946 h=33.068
text x=17 y=204.152 len= fs=14 "A"
rect x=46.078 y=182.186 w=23.1 h=33.068
text x=53.078 y=204.152 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,128.48,22.473,132.48,32.473,136.48,28.473,132.48 fill=#181818
line 26.473,132.48 -> 51.628,132.48
text x=38.473 y=126.671 len= fs=13 "r"
polygon 45.628,160.186,55.628,164.186,45.628,168.186,49.628,164.186 fill=#181818
line 21.473,164.186 -> 51.628,164.186
text x=28.473 y=158.377 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
||45||
activate B
B -> A : r
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 247
-- A
line 21.473,44.068 -> 21.473,202.186 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,202.186 dashed w=0.5
-- 
rect x=52.628 y=128.774 w=10 h=23.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=202.186 w=22.946 h=33.068
text x=17 y=224.152 len= fs=14 "A"
rect x=46.078 y=202.186 w=23.1 h=33.068
text x=53.078 y=224.152 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,148.48,22.473,152.48,32.473,156.48,28.473,152.48 fill=#181818
line 26.473,152.48 -> 51.628,152.48
text x=38.473 y=146.671 len= fs=13 "r"
polygon 45.628,180.186,55.628,184.186,45.628,188.186,49.628,184.186 fill=#181818
line 21.473,184.186 -> 51.628,184.186
text x=28.473 y=178.377 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B ++ : m
B -> A : r
|||
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 227
-- A
line 21.473,44.068 -> 21.473,182.186 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,182.186 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=64.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=182.186 w=22.946 h=33.068
text x=17 y=204.152 len= fs=14 "A"
rect x=51.078 y=182.186 w=23.1 h=33.068
text x=58.078 y=204.152 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 fill=#181818
line 26.473,107.48 -> 56.628,107.48
text x=38.473 y=101.671 len= fs=13 "r"
polygon 50.628,160.186,60.628,164.186,50.628,168.186,54.628,164.186 fill=#181818
line 21.473,164.186 -> 56.628,164.186
text x=28.473 y=158.377 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B ++ : m
B -> A : r
||45||
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 247
-- A
line 21.473,44.068 -> 21.473,202.186 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,202.186 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=84.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=202.186 w=22.946 h=33.068
text x=17 y=224.152 len= fs=14 "A"
rect x=51.078 y=202.186 w=23.1 h=33.068
text x=58.078 y=224.152 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 fill=#181818
line 26.473,107.48 -> 56.628,107.48
text x=38.473 y=101.671 len= fs=13 "r"
polygon 50.628,180.186,60.628,184.186,50.628,188.186,54.628,184.186 fill=#181818
line 21.473,184.186 -> 56.628,184.186
text x=28.473 y=178.377 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B ++ : m
|||
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 85 x 195
-- A
line 21.473,44.068 -> 21.473,150.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,150.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=33
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=150.48 w=22.946 h=33.068
text x=17 y=172.446 len= fs=14 "A"
rect x=51.078 y=150.48 w=23.1 h=33.068
text x=58.078 y=172.446 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 50.628,128.48,60.628,132.48,50.628,136.48,54.628,132.48 fill=#181818
line 21.473,132.48 -> 56.628,132.48
text x=28.473 y=126.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g06.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
|||
activate A
A -> B : n
deactivate A
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 195
-- A
line 21.473,44.068 -> 21.473,150.48 dashed w=0.5
-- 
rect x=16.473 y=108.774 w=10 h=23.706
-- B
line 57.628,44.068 -> 57.628,150.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=150.48 w=22.946 h=33.068
text x=17 y=172.446 len= fs=14 "A"
rect x=46.078 y=150.48 w=23.1 h=33.068
text x=53.078 y=172.446 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 45.628,128.48,55.628,132.48,45.628,136.48,49.628,132.48 fill=#181818
line 26.473,132.48 -> 51.628,132.48
text x=33.473 y=126.671 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g07.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
|||
activate B
activate B
B -> A : r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 80 x 195
-- A
line 21.473,44.068 -> 21.473,150.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,150.48 dashed w=0.5
-- 
rect x=52.628 y=108.774 w=10 h=41.706
-- 
rect x=57.628 y=108.774 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=150.48 w=22.946 h=33.068
text x=17 y=172.446 len= fs=14 "A"
rect x=46.078 y=150.48 w=23.1 h=33.068
text x=53.078 y=172.446 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,128.48,22.473,132.48,32.473,136.48,28.473,132.48 fill=#181818
line 26.473,132.48 -> 56.628,132.48
text x=38.473 y=126.671 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
|||
note over A : n
activate B
B -> A : r
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 264
-- A
line 29.517,44.068 -> 29.517,219.892 dashed w=0.5
-- B
line 65.672,44.068 -> 65.672,219.892 dashed w=0.5
-- 
rect x=60.672 y=146.48 w=10 h=23.706
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=54.122 y=10 w=23.1 h=33.068
text x=61.122 y=31.966 len= fs=14 "B"
rect x=18.044 y=219.892 w=22.946 h=33.068
text x=25.044 y=241.858 len= fs=14 "A"
rect x=54.122 y=219.892 w=23.1 h=33.068
text x=61.122 y=241.858 len= fs=14 "B"
polygon 53.672,71.774,63.672,75.774,53.672,79.774,57.672,75.774 fill=#181818
line 29.517,75.774 -> 59.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,113.774 L15,140.774 L44,140.774 L44,123.774 L34,113.774 L15,113.774 w=0.5
path M34,113.774 L34,123.774 L44,123.774 L34,113.774 w=0.5
text x=21 y=132.671 len= fs=13 "n"
polygon 40.517,166.186,30.517,170.186,40.517,174.186,36.517,170.186 fill=#181818
line 34.517,170.186 -> 59.672,170.186
text x=46.517 y=164.377 len= fs=13 "r"
polygon 53.672,197.892,63.672,201.892,53.672,205.892,57.672,201.892 fill=#181818
line 29.517,201.892 -> 59.672,201.892
text x=36.517 y=196.083 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
ref over B : r
activate B
B -> A : r
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 124 x 251
-- A
line 21.473,44.068 -> 21.473,206.236 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,206.236 dashed w=0.5
-- 
rect x=52.628 y=132.824 w=10 h=23.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=206.236 w=22.946 h=33.068
text x=17 y=228.202 len= fs=14 "A"
rect x=46.078 y=206.236 w=23.1 h=33.068
text x=53.078 y=228.202 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=48.078 y=83.774 w=63.392 h=44.05
path M48.078,83.774 L111.078,83.774 L111.078,92.774 L101.078,102.774 L48.078,102.774 L48.078,83.774 w=2 s=#000
text x=61.078 y=99.671 len=18.392 fs=13 "ref"
text x=77.296 y=119.602 len= fs=12 "r"
polygon 32.473,152.53,22.473,156.53,32.473,160.53,28.473,156.53 fill=#181818
line 26.473,156.53 -> 51.628,156.53
text x=38.473 y=150.721 len= fs=13 "r"
polygon 45.628,184.236,55.628,188.236,45.628,192.236,49.628,188.236 fill=#181818
line 21.473,188.236 -> 51.628,188.236
text x=28.473 y=182.427 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
ref over A : r
activate B
B -> A : r
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 251
-- A
line 21.473,44.068 -> 21.473,206.236 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,206.236 dashed w=0.5
-- 
rect x=52.628 y=132.824 w=10 h=23.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=206.236 w=22.946 h=33.068
text x=17 y=228.202 len= fs=14 "A"
rect x=46.078 y=206.236 w=23.1 h=33.068
text x=53.078 y=228.202 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 32.473,152.53,22.473,156.53,32.473,160.53,28.473,156.53 fill=#181818
line 26.473,156.53 -> 51.628,156.53
text x=38.473 y=150.721 len= fs=13 "r"
polygon 45.628,184.236,55.628,188.236,45.628,192.236,49.628,188.236 fill=#181818
line 21.473,188.236 -> 51.628,188.236
text x=28.473 y=182.427 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B ++ : m
B -> A : r
ref over A, B : r
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 251
-- A
line 21.473,44.068 -> 21.473,206.236 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,206.236 dashed w=0.5
-- 
rect x=60.842 y=75.774 w=10 h=88.756
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=10 y=206.236 w=22.946 h=33.068
text x=17 y=228.202 len= fs=14 "A"
rect x=54.292 y=206.236 w=23.1 h=33.068
text x=61.292 y=228.202 len= fs=14 "B"
polygon 48.842,71.774,58.842,75.774,48.842,79.774,52.842,75.774 fill=#181818
line 21.473,75.774 -> 54.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 fill=#181818
line 26.473,107.48 -> 59.842,107.48
text x=38.473 y=101.671 len= fs=13 "r"
rect x=12 y=115.48 w=63.392 h=44.05
path M12,115.48 L75,115.48 L75,124.48 L65,134.48 L12,134.48 L12,115.48 w=2 s=#000
text x=25 y=131.377 len=18.392 fs=13 "ref"
text x=41.218 y=151.308 len= fs=12 "r"
polygon 53.842,184.236,63.842,188.236,53.842,192.236,57.842,188.236 fill=#181818
line 21.473,188.236 -> 59.842,188.236
text x=28.473 y=182.427 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < r04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B ++ : m
ref over A : r
deactivate B
A -> B : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,174.53 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=57.05
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=51.078 y=174.53 w=23.1 h=33.068
text x=58.078 y=196.496 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 50.628,152.53,60.628,156.53,50.628,160.53,54.628,156.53 fill=#181818
line 21.473,156.53 -> 56.628,156.53
text x=28.473 y=150.721 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < s3.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
A -> B : m
|||
note over A : n
/ note over B : k
activate B
B -> A : r
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 254
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 29.517,65.709 -> 29.517,209.827 dashed w=0.5
-- B
line 68.005,65.709 -> 68.005,209.827 dashed w=0.5
-- 
rect x=63.005 y=168.121 w=10 h=23.706
rect x=18.044 y=31.641 w=22.946 h=33.068
text x=25.044 y=53.607 len= fs=14 "A"
rect x=56.455 y=31.641 w=23.1 h=33.068
text x=63.455 y=53.607 len= fs=14 "B"
rect x=18.044 y=209.827 w=22.946 h=33.068
text x=25.044 y=231.793 len= fs=14 "A"
rect x=56.455 y=209.827 w=23.1 h=33.068
text x=63.455 y=231.793 len= fs=14 "B"
polygon 56.005,93.415,66.005,97.415,56.005,101.415,60.005,97.415 fill=#181818
line 29.517,97.415 -> 62.005,97.415
text x=36.517 y=91.606 len= fs=13 "m"
path M15,135.415 L15,162.415 L44,162.415 L44,145.415 L34,135.415 L15,135.415 w=0.5
path M34,135.415 L34,145.415 L44,145.415 L34,135.415 w=0.5
text x=21 y=154.312 len= fs=13 "n"
path M54.034,135.415 L54.034,162.415 L81.034,162.415 L81.034,145.415 L71.034,135.415 L54.034,135.415 w=0.5
path M71.034,135.415 L71.034,145.415 L81.034,145.415 L71.034,135.415 w=0.5
text x=60.034 y=154.312 len= fs=13 "k"
polygon 40.517,187.827,30.517,191.827,40.517,195.827,36.517,191.827 fill=#181818
line 34.517,191.827 -> 62.005,191.827
text x=46.517 y=186.018 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < s3r.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
A -> B : m
ref over A : r
note over A : n
/ note over B : k
activate B
B -> A : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 278
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 29.517,65.709 -> 29.517,233.877 dashed w=0.5
-- B
line 68.005,65.709 -> 68.005,233.877 dashed w=0.5
-- 
rect x=63.005 y=192.171 w=10 h=41.706
rect x=18.044 y=31.641 w=22.946 h=33.068
text x=25.044 y=53.607 len= fs=14 "A"
rect x=56.455 y=31.641 w=23.1 h=33.068
text x=63.455 y=53.607 len= fs=14 "B"
rect x=18.044 y=233.877 w=22.946 h=33.068
text x=25.044 y=255.843 len= fs=14 "A"
rect x=56.455 y=233.877 w=23.1 h=33.068
text x=63.455 y=255.843 len= fs=14 "B"
polygon 56.005,93.415,66.005,97.415,56.005,101.415,60.005,97.415 fill=#181818
line 29.517,97.415 -> 62.005,97.415
text x=36.517 y=91.606 len= fs=13 "m"
rect x=20.044 y=105.415 w=63.392 h=44.05
path M20.044,105.415 L83.044,105.415 L83.044,114.415 L73.044,124.415 L20.044,124.415 L20.044,105.415 w=2 s=#000
text x=33.044 y=121.312 len=18.392 fs=13 "ref"
text x=49.262 y=141.243 len= fs=12 "r"
path M15,159.465 L15,186.465 L44,186.465 L44,169.465 L34,159.465 L15,159.465 w=0.5
path M34,159.465 L34,169.465 L44,169.465 L34,159.465 w=0.5
text x=21 y=178.362 len= fs=13 "n"
path M54.034,159.465 L54.034,186.465 L81.034,186.465 L81.034,169.465 L71.034,159.465 L54.034,159.465 w=0.5
path M71.034,159.465 L71.034,169.465 L81.034,169.465 L71.034,159.465 w=0.5
text x=60.034 y=178.362 len= fs=13 "k"
polygon 40.517,211.877,30.517,215.877,40.517,219.877,36.517,215.877 fill=#181818
line 34.517,215.877 -> 62.005,215.877
text x=46.517 y=210.068 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < na1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
A -> B : m
|||
note right of B : n
activate B
B -> A : r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 112 x 233
-- A
line 21.473,44.068 -> 21.473,188.186 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,188.186 dashed w=0.5
-- 
rect x=52.628 y=146.48 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=10 y=188.186 w=22.946 h=33.068
text x=17 y=210.152 len= fs=14 "A"
rect x=46.078 y=188.186 w=23.1 h=33.068
text x=53.078 y=210.152 len= fs=14 "B"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
path M67.628,113.774 L67.628,140.774 L96.628,140.774 L96.628,123.774 L86.628,113.774 L67.628,113.774 w=0.5
path M86.628,113.774 L86.628,123.774 L96.628,123.774 L86.628,113.774 w=0.5
text x=73.628 y=132.671 len= fs=13 "n"
polygon 32.473,166.186,22.473,170.186,32.473,174.186,28.473,170.186 fill=#181818
line 26.473,170.186 -> 51.628,170.186
text x=38.473 y=164.377 len= fs=13 "r"
```

A second command after the same gap or ref does not always step at its own place. `LiveBoxes.getStairs` (`:276-334`) starts again from a null position after the gap. The participant's first life event past it steps at its own tile and records neither an activate nor a deactivate. A later one, attached to the same message, moves the step only when it turns the other way from one recorded since the message. So a `deactivate` with no `activate` recorded before it keeps the step before it. It does not land 5 lower, as a close crowded at its own step does. An `activate` then a `deactivate` of the same participant after a gap or a ref therefore draw no bar: p01 after `|||`, p02 after `||30||`, p03 after a ref over both, then on A, and p04 after a ref over A, then on B. A note on the message between them changes nothing (p05), and nor does a ref over both, then the pair on B (e08). The probes are burl-support's, measured 2026-11-07. A second `activate` first is recorded, so both closes land 5 lower and draw two bars 5 tall (p06). Two closes in a row both end at the first one's step, which is itself 5 lower (h01). The pair draws no bar either when the message is a `return` (h03, on A) or when another participant's commands come between (h04). A `/` note row between only clears the position, and the close steps at its own place (h02). An `activate` recorded before the gap makes the close turn, so it lands 5 lower (h05). A divider between anchors the close to the divider, not the message, so it steps at its own place (h06). A note over another participant before the gap also forgets the message, so the close steps at its own place, 5 lower (h07). A `/` row between two of the commands only clears the position, so a pair after it draws no bar (h09). After a plain note there the pair's close lands 5 lower (h10). The h probes are lane-puml-lifecmd's, measured the same day.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
|||
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 195
-- A
line 21.473,44.068 -> 21.473,150.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,150.48 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,150.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=150.48 w=22.946 h=33.068
text x=17 y=172.446 len= fs=14 "A"
rect x=46.078 y=150.48 w=23.1 h=33.068
text x=53.078 y=172.446 len= fs=14 "B"
rect x=79.178 y=150.48 w=22.848 h=33.068
text x=86.178 y=172.446 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 78.602,128.48,88.602,132.48,78.602,136.48,82.602,132.48 fill=#181818
line 21.473,132.48 -> 84.602,132.48
text x=28.473 y=126.671 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
||30||
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 200
-- A
line 21.473,44.068 -> 21.473,155.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,155.48 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,155.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=155.48 w=22.946 h=33.068
text x=17 y=177.446 len= fs=14 "A"
rect x=46.078 y=155.48 w=23.1 h=33.068
text x=53.078 y=177.446 len= fs=14 "B"
rect x=79.178 y=155.48 w=22.848 h=33.068
text x=86.178 y=177.446 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 78.602,133.48,88.602,137.48,78.602,141.48,82.602,137.48 fill=#181818
line 21.473,137.48 -> 84.602,137.48
text x=28.473 y=131.671 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over A, B : r
activate A
deactivate A
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,174.53 dashed w=0.5
-- C
line 98.816,44.068 -> 98.816,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=54.292 y=174.53 w=23.1 h=33.068
text x=61.292 y=196.496 len= fs=14 "B"
rect x=87.392 y=174.53 w=22.848 h=33.068
text x=94.392 y=196.496 len= fs=14 "C"
polygon 53.842,71.774,63.842,75.774,53.842,79.774,57.842,75.774 fill=#181818
line 21.473,75.774 -> 59.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 86.816,152.53,96.816,156.53,86.816,160.53,90.816,156.53 fill=#181818
line 21.473,156.53 -> 92.816,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over A : r
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,174.53 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=46.078 y=174.53 w=23.1 h=33.068
text x=53.078 y=196.496 len= fs=14 "B"
rect x=79.178 y=174.53 w=22.848 h=33.068
text x=86.178 y=196.496 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 78.602,152.53,88.602,156.53,78.602,160.53,82.602,156.53 fill=#181818
line 21.473,156.53 -> 84.602,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over A, B : r
activate B
note right : n
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 127 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,174.53 dashed w=0.5
-- C
line 98.816,44.068 -> 98.816,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=54.292 y=174.53 w=23.1 h=33.068
text x=61.292 y=196.496 len= fs=14 "B"
rect x=87.392 y=174.53 w=22.848 h=33.068
text x=94.392 y=196.496 len= fs=14 "C"
polygon 53.842,71.774,63.842,75.774,53.842,79.774,57.842,75.774 fill=#181818
line 21.473,75.774 -> 59.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
path M82.392,88.774 L82.392,115.774 L111.392,115.774 L111.392,98.774 L101.392,88.774 L82.392,88.774 w=0.5
path M101.392,88.774 L101.392,98.774 L111.392,98.774 L101.392,88.774 w=0.5
text x=88.392 y=107.671 len= fs=13 "n"
polygon 86.816,152.53,96.816,156.53,86.816,160.53,90.816,156.53 fill=#181818
line 21.473,156.53 -> 92.816,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p06.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over A, B : r
activate B
activate B
deactivate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,174.53 dashed w=0.5
-- 
rect x=60.842 y=132.824 w=10 h=5
-- 
rect x=65.842 y=132.824 w=10 h=5
-- C
line 98.816,44.068 -> 98.816,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=54.292 y=174.53 w=23.1 h=33.068
text x=61.292 y=196.496 len= fs=14 "B"
rect x=87.392 y=174.53 w=22.848 h=33.068
text x=94.392 y=196.496 len= fs=14 "C"
polygon 53.842,71.774,63.842,75.774,53.842,79.774,57.842,75.774 fill=#181818
line 21.473,75.774 -> 59.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 86.816,152.53,96.816,156.53,86.816,160.53,90.816,156.53 fill=#181818
line 21.473,156.53 -> 92.816,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e08.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
ref over A, B : r
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,174.53 dashed w=0.5
-- C
line 98.816,44.068 -> 98.816,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=54.292 y=174.53 w=23.1 h=33.068
text x=61.292 y=196.496 len= fs=14 "B"
rect x=87.392 y=174.53 w=22.848 h=33.068
text x=94.392 y=196.496 len= fs=14 "C"
polygon 53.842,71.774,63.842,75.774,53.842,79.774,57.842,75.774 fill=#181818
line 21.473,75.774 -> 59.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 86.816,152.53,96.816,156.53,86.816,160.53,90.816,156.53 fill=#181818
line 21.473,156.53 -> 92.816,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
B -> B ++ : s
|||
deactivate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 145 x 240
-- A
line 21.473,44.068 -> 21.473,195.186 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,195.186 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=82.706
-- 
rect x=62.628 y=120.48 w=10 h=38
-- C
line 122.628,44.068 -> 122.628,195.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=111.204 y=10 w=22.848 h=33.068
text x=118.204 y=31.966 len= fs=14 "C"
rect x=10 y=195.186 w=22.946 h=33.068
text x=17 y=217.152 len= fs=14 "A"
rect x=51.078 y=195.186 w=23.1 h=33.068
text x=58.078 y=217.152 len= fs=14 "B"
rect x=111.204 y=195.186 w=22.848 h=33.068
text x=118.204 y=217.152 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
line 67.628,107.48 -> 114.628,107.48
line 114.628,107.48 -> 114.628,120.48
line 73.628,120.48 -> 114.628,120.48
polygon 83.628,116.48,73.628,120.48,83.628,124.48,79.628,120.48 fill=#181818
text x=79.628 y=101.671 len= fs=13 "s"
polygon 110.628,173.186,120.628,177.186,110.628,181.186,114.628,177.186 fill=#181818
line 21.473,177.186 -> 116.628,177.186
text x=28.473 y=171.377 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < h02.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
|||
activate B
note left of A : n
/ note right of C : k
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 254
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 49.034,65.709 -> 49.034,209.827 dashed w=0.5
-- B
line 85.189,65.709 -> 85.189,209.827 dashed w=0.5
-- 
rect x=80.189 y=130.415 w=10 h=37.706
-- C
line 118.163,65.709 -> 118.163,209.827 dashed w=0.5
rect x=37.561 y=31.641 w=22.946 h=33.068
text x=44.561 y=53.607 len= fs=14 "A"
rect x=73.639 y=31.641 w=23.1 h=33.068
text x=80.639 y=53.607 len= fs=14 "B"
rect x=106.739 y=31.641 w=22.848 h=33.068
text x=113.739 y=53.607 len= fs=14 "C"
rect x=37.561 y=209.827 w=22.946 h=33.068
text x=44.561 y=231.793 len= fs=14 "A"
rect x=73.639 y=209.827 w=23.1 h=33.068
text x=80.639 y=231.793 len= fs=14 "B"
rect x=106.739 y=209.827 w=22.848 h=33.068
text x=113.739 y=231.793 len= fs=14 "C"
polygon 73.189,93.415,83.189,97.415,73.189,101.415,77.189,97.415 fill=#181818
line 49.034,97.415 -> 79.189,97.415
text x=56.034 y=91.606 len= fs=13 "m"
path M15,135.415 L15,162.415 L44,162.415 L44,145.415 L34,135.415 L15,135.415 w=0.5
path M34,135.415 L34,145.415 L44,145.415 L34,135.415 w=0.5
text x=21 y=154.312 len= fs=13 "n"
path M123.163,135.415 L123.163,162.415 L150.163,162.415 L150.163,145.415 L140.163,135.415 L123.163,135.415 w=0.5
path M140.163,135.415 L140.163,145.415 L150.163,145.415 L140.163,135.415 w=0.5
text x=129.163 y=154.312 len= fs=13 "k"
polygon 106.163,187.827,116.163,191.827,106.163,195.827,110.163,191.827 fill=#181818
line 49.034,191.827 -> 112.163,191.827
text x=56.034 y=186.018 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
return r
|||
activate A
deactivate A
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 227
-- A
line 21.473,44.068 -> 21.473,182.186 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,182.186 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=31.706
-- C
line 95.602,44.068 -> 95.602,182.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=182.186 w=22.946 h=33.068
text x=17 y=204.152 len= fs=14 "A"
rect x=51.078 y=182.186 w=23.1 h=33.068
text x=58.078 y=204.152 len= fs=14 "B"
rect x=84.178 y=182.186 w=22.848 h=33.068
text x=91.178 y=204.152 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 fill=#181818
line 26.473,107.48 -> 56.628,107.48 dashed
text x=38.473 y=101.671 len= fs=13 "r"
polygon 83.602,160.186,93.602,164.186,83.602,168.186,87.602,164.186 fill=#181818
line 21.473,164.186 -> 89.602,164.186
text x=28.473 y=158.377 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
|||
activate B
activate C
deactivate B
deactivate C
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 195
-- A
line 21.473,44.068 -> 21.473,150.48 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,150.48 dashed w=0.5
-- C
line 90.602,44.068 -> 90.602,150.48 dashed w=0.5
-- 
rect x=85.602 y=108.774 w=10 h=5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=150.48 w=22.946 h=33.068
text x=17 y=172.446 len= fs=14 "A"
rect x=46.078 y=150.48 w=23.1 h=33.068
text x=53.078 y=172.446 len= fs=14 "B"
rect x=79.178 y=150.48 w=22.848 h=33.068
text x=86.178 y=172.446 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 78.602,128.48,88.602,132.48,78.602,136.48,82.602,132.48 fill=#181818
line 21.473,132.48 -> 84.602,132.48
text x=28.473 y=126.671 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
activate B
|||
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 195
-- A
line 21.473,44.068 -> 21.473,150.48 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,150.48 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=74.706
-- 
rect x=62.628 y=108.774 w=10 h=5
-- C
line 95.602,44.068 -> 95.602,150.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=150.48 w=22.946 h=33.068
text x=17 y=172.446 len= fs=14 "A"
rect x=51.078 y=150.48 w=23.1 h=33.068
text x=58.078 y=172.446 len= fs=14 "B"
rect x=84.178 y=150.48 w=22.848 h=33.068
text x=91.178 y=172.446 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 83.602,128.48,93.602,132.48,83.602,136.48,87.602,132.48 fill=#181818
line 21.473,132.48 -> 89.602,132.48
text x=28.473 y=126.671 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h06.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
|||
activate B
== d ==
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 113 x 241
-- A
line 21.473,44.068 -> 21.473,196.186 dashed w=0.5
-- B
line 57.628,44.068 -> 57.628,196.186 dashed w=0.5
-- 
rect x=52.628 y=108.774 w=10 h=45.706
-- C
line 90.602,44.068 -> 90.602,196.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=46.078 y=10 w=23.1 h=33.068
text x=53.078 y=31.966 len= fs=14 "B"
rect x=79.178 y=10 w=22.848 h=33.068
text x=86.178 y=31.966 len= fs=14 "C"
rect x=10 y=196.186 w=22.946 h=33.068
text x=17 y=218.152 len= fs=14 "A"
rect x=46.078 y=196.186 w=23.1 h=33.068
text x=53.078 y=218.152 len= fs=14 "B"
rect x=79.178 y=196.186 w=22.848 h=33.068
text x=86.178 y=218.152 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=10 y=130.627 w=92.026 h=3
line 10,130.627 -> 102.026,130.627 s=#000
line 10,133.627 -> 102.026,133.627 s=#000
rect x=43.122 y=118.774 w=25.781 h=25.706
text x=49.122 y=136.671 len= fs=13 "d"
polygon 78.602,174.186,88.602,178.186,78.602,182.186,82.602,178.186 fill=#181818
line 21.473,178.186 -> 84.602,178.186
text x=28.473 y=172.377 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h07.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
note over A : n
|||
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 233
-- A
line 29.517,44.068 -> 29.517,188.186 dashed w=0.5
-- B
line 65.672,44.068 -> 65.672,188.186 dashed w=0.5
-- 
rect x=60.672 y=146.48 w=10 h=5
-- C
line 98.646,44.068 -> 98.646,188.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=54.122 y=10 w=23.1 h=33.068
text x=61.122 y=31.966 len= fs=14 "B"
rect x=87.222 y=10 w=22.848 h=33.068
text x=94.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=188.186 w=22.946 h=33.068
text x=25.044 y=210.152 len= fs=14 "A"
rect x=54.122 y=188.186 w=23.1 h=33.068
text x=61.122 y=210.152 len= fs=14 "B"
rect x=87.222 y=188.186 w=22.848 h=33.068
text x=94.222 y=210.152 len= fs=14 "C"
polygon 53.672,71.774,63.672,75.774,53.672,79.774,57.672,75.774 fill=#181818
line 29.517,75.774 -> 59.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 86.646,166.186,96.646,170.186,86.646,174.186,90.646,170.186 fill=#181818
line 29.517,170.186 -> 92.646,170.186
text x=36.517 y=164.377 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < h09.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
|||
activate B
note over A : a
/ note over C : c
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 254
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 29.146,65.709 -> 29.146,209.827 dashed w=0.5
-- B
line 65.302,65.709 -> 65.302,209.827 dashed w=0.5
-- 
rect x=60.302 y=130.415 w=10 h=79.412
-- C
line 98.275,65.709 -> 98.275,209.827 dashed w=0.5
rect x=17.674 y=31.641 w=22.946 h=33.068
text x=24.674 y=53.607 len= fs=14 "A"
rect x=53.752 y=31.641 w=23.1 h=33.068
text x=60.752 y=53.607 len= fs=14 "B"
rect x=86.851 y=31.641 w=22.848 h=33.068
text x=93.851 y=53.607 len= fs=14 "C"
rect x=17.674 y=209.827 w=22.946 h=33.068
text x=24.674 y=231.793 len= fs=14 "A"
rect x=53.752 y=209.827 w=23.1 h=33.068
text x=60.752 y=231.793 len= fs=14 "B"
rect x=86.851 y=209.827 w=22.848 h=33.068
text x=93.851 y=231.793 len= fs=14 "C"
polygon 53.302,93.415,63.302,97.415,53.302,101.415,57.302,97.415 fill=#181818
line 29.146,97.415 -> 59.302,97.415
text x=36.146 y=91.606 len= fs=13 "m"
path M15,135.415 L15,162.415 L43,162.415 L43,145.415 L33,135.415 L15,135.415 w=0.5
path M33,135.415 L33,145.415 L43,145.415 L33,135.415 w=0.5
text x=21 y=154.312 len= fs=13 "a"
path M84.655,135.415 L84.655,162.415 L111.655,162.415 L111.655,145.415 L101.655,135.415 L84.655,135.415 w=0.5
path M101.655,135.415 L101.655,145.415 L111.655,145.415 L101.655,135.415 w=0.5
text x=90.655 y=154.312 len= fs=13 "c"
polygon 86.275,187.827,96.275,191.827,86.275,195.827,90.275,191.827 fill=#181818
line 29.146,191.827 -> 92.275,191.827
text x=36.146 y=186.018 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < h10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : m
|||
activate B
note over A : a
activate B
deactivate B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 120 x 233
-- A
line 29.146,44.068 -> 29.146,188.186 dashed w=0.5
-- B
line 65.302,44.068 -> 65.302,188.186 dashed w=0.5
-- 
rect x=60.302 y=108.774 w=10 h=79.412
-- 
rect x=65.302 y=146.48 w=10 h=5
-- C
line 98.275,44.068 -> 98.275,188.186 dashed w=0.5
rect x=17.674 y=10 w=22.946 h=33.068
text x=24.674 y=31.966 len= fs=14 "A"
rect x=53.752 y=10 w=23.1 h=33.068
text x=60.752 y=31.966 len= fs=14 "B"
rect x=86.851 y=10 w=22.848 h=33.068
text x=93.851 y=31.966 len= fs=14 "C"
rect x=17.674 y=188.186 w=22.946 h=33.068
text x=24.674 y=210.152 len= fs=14 "A"
rect x=53.752 y=188.186 w=23.1 h=33.068
text x=60.752 y=210.152 len= fs=14 "B"
rect x=86.851 y=188.186 w=22.848 h=33.068
text x=93.851 y=210.152 len= fs=14 "C"
polygon 53.302,71.774,63.302,75.774,53.302,79.774,57.302,75.774 fill=#181818
line 29.146,75.774 -> 59.302,75.774
text x=36.146 y=69.965 len= fs=13 "m"
path M15,113.774 L15,140.774 L43,140.774 L43,123.774 L33,113.774 L15,113.774 w=0.5
path M33,113.774 L33,123.774 L43,123.774 L33,113.774 w=0.5
text x=21 y=132.671 len= fs=13 "a"
polygon 86.275,166.186,96.275,170.186,86.275,174.186,90.275,170.186 fill=#181818
line 29.146,170.186 -> 92.275,170.186
text x=36.146 y=164.377 len=18.694 fs=13 "tail"
```

A `destroy` of the same participant straight after a detached `deactivate` lands the close 5 lower, as a close crowded at its own step does. After `A -> B ++ : m` and a ref over A and B, `deactivate B` then `destroy B` draws B's bar 62.05 tall, against 57.05 without the destroy (burl-support's d11, measured 2026-11-07). It holds with the ref over A alone (y01), with another participant's `activate` between (y02), and with the bar opened by `activate B` before the message (y03). A message between leaves the close where it was, and the destroy draws its cross (y04), and so does another participant's `destroy` in its place (y05). The same holds after a `|||` gap on the jar (38 against 33 tall), and the shard draws it so since T199 lifted the refusal of a destroy after a gap at a bar (r01). The destroy draws no cross after a ref (T183). The close lands 5 lower too when the message before the commands does not involve the participant, so that the fold leaves the destroy on no message and it draws its own free-destroy row: after `A -> C : n` (z22), after it and a ref (z23), and after `A -> A : x` (z24). So it does with a second participant's bar closing beside, after a ref in every order of `deactivate B`, `deactivate C` and `destroy B` (burl-support's z10, z12 and z13), and with no ref (z20, and z21 with C's close anchored to its message). Without the destroy the two closes are drawn right (z11).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
ref over A, B : r
deactivate B
destroy B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,132.824 dashed w=0.5
-- 
rect x=60.842 y=75.774 w=10 h=62.05
-- C
line 98.816,44.068 -> 98.816,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=54.292 y=174.53 w=23.1 h=33.068
text x=61.292 y=196.496 len= fs=14 "B"
rect x=87.392 y=174.53 w=22.848 h=33.068
text x=94.392 y=196.496 len= fs=14 "C"
polygon 48.842,71.774,58.842,75.774,48.842,79.774,52.842,75.774 fill=#181818
line 21.473,75.774 -> 54.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 86.816,152.53,96.816,156.53,86.816,160.53,90.816,156.53 fill=#181818
line 21.473,156.53 -> 92.816,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < y01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
ref over A : r
deactivate B
destroy B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,132.824 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=62.05
-- C
line 95.602,44.068 -> 95.602,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=51.078 y=174.53 w=23.1 h=33.068
text x=58.078 y=196.496 len= fs=14 "B"
rect x=84.178 y=174.53 w=22.848 h=33.068
text x=91.178 y=196.496 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 83.602,152.53,93.602,156.53,83.602,160.53,87.602,156.53 fill=#181818
line 21.473,156.53 -> 89.602,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < y02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
ref over A, B : r
deactivate B
activate C
destroy B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,132.824 dashed w=0.5
-- 
rect x=60.842 y=75.774 w=10 h=62.05
-- C
line 98.816,44.068 -> 98.816,174.53 dashed w=0.5
-- 
rect x=93.816 y=132.824 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=54.292 y=174.53 w=23.1 h=33.068
text x=61.292 y=196.496 len= fs=14 "B"
rect x=87.392 y=174.53 w=22.848 h=33.068
text x=94.392 y=196.496 len= fs=14 "C"
polygon 48.842,71.774,58.842,75.774,48.842,79.774,52.842,75.774 fill=#181818
line 21.473,75.774 -> 54.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 81.816,152.53,91.816,156.53,81.816,160.53,85.816,156.53 fill=#181818
line 21.473,156.53 -> 87.816,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < y03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
activate B
A -> B : m
ref over A, B : r
deactivate B
destroy B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,132.824 dashed w=0.5
-- 
rect x=60.842 y=52.068 w=10 h=85.756
-- C
line 98.816,44.068 -> 98.816,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=54.292 y=174.53 w=23.1 h=33.068
text x=61.292 y=196.496 len= fs=14 "B"
rect x=87.392 y=174.53 w=22.848 h=33.068
text x=94.392 y=196.496 len= fs=14 "C"
polygon 48.842,71.774,58.842,75.774,48.842,79.774,52.842,75.774 fill=#181818
line 21.473,75.774 -> 54.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 86.816,152.53,96.816,156.53,86.816,160.53,90.816,156.53 fill=#181818
line 21.473,156.53 -> 92.816,156.53
text x=28.473 y=150.721 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < y04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
ref over A, B : r
deactivate B
A -> C : x
destroy B
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 269
-- A
line 21.473,44.068 -> 21.473,224.236 dashed w=0.5
-- B
line 65.842,44.068 -> 65.842,164.53 dashed w=0.5
-- 
rect x=60.842 y=75.774 w=10 h=57.05
-- C
line 98.816,44.068 -> 98.816,224.236 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.292 y=10 w=23.1 h=33.068
text x=61.292 y=31.966 len= fs=14 "B"
rect x=87.392 y=10 w=22.848 h=33.068
text x=94.392 y=31.966 len= fs=14 "C"
rect x=10 y=224.236 w=22.946 h=33.068
text x=17 y=246.202 len= fs=14 "A"
rect x=54.292 y=224.236 w=23.1 h=33.068
text x=61.292 y=246.202 len= fs=14 "B"
rect x=87.392 y=224.236 w=22.848 h=33.068
text x=94.392 y=246.202 len= fs=14 "C"
polygon 48.842,71.774,58.842,75.774,48.842,79.774,52.842,75.774 fill=#181818
line 21.473,75.774 -> 54.842,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=41.218 y=119.602 len= fs=12 "r"
polygon 86.816,152.53,96.816,156.53,86.816,160.53,90.816,156.53 fill=#181818
line 21.473,156.53 -> 92.816,156.53
text x=28.473 y=150.721 len= fs=13 "x"
line 56.842,164.53 -> 74.842,182.53 w=2 s=#A80036
line 56.842,182.53 -> 74.842,164.53 w=2 s=#A80036
polygon 86.816,202.236,96.816,206.236,86.816,210.236,90.816,206.236 fill=#181818
line 21.473,206.236 -> 92.816,206.236
text x=28.473 y=200.427 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < y05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C : c
ref over A, B, C : r
deactivate B
destroy C
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 251
-- A
line 21.473,44.068 -> 21.473,206.236 dashed w=0.5
-- B
line 62.628,44.068 -> 62.628,206.236 dashed w=0.5
-- 
rect x=57.628 y=75.774 w=10 h=88.756
-- C
line 95.602,44.068 -> 95.602,164.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=206.236 w=22.946 h=33.068
text x=17 y=228.202 len= fs=14 "A"
rect x=51.078 y=206.236 w=23.1 h=33.068
text x=58.078 y=228.202 len= fs=14 "B"
rect x=84.178 y=206.236 w=22.848 h=33.068
text x=91.178 y=228.202 len= fs=14 "C"
polygon 45.628,71.774,55.628,75.774,45.628,79.774,49.628,75.774 fill=#181818
line 21.473,75.774 -> 51.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 83.602,103.48,93.602,107.48,83.602,111.48,87.602,107.48 fill=#181818
line 21.473,107.48 -> 89.602,107.48
text x=28.473 y=101.671 len= fs=13 "c"
rect x=12 y=115.48 w=93.026 h=44.05
path M12,115.48 L75,115.48 L75,124.48 L65,134.48 L12,134.48 L12,115.48 w=2 s=#000
text x=25 y=131.377 len=18.392 fs=13 "ref"
text x=56.035 y=151.308 len= fs=12 "r"
polygon 83.602,184.236,93.602,188.236,83.602,192.236,87.602,188.236 fill=#181818
line 21.473,188.236 -> 89.602,188.236
text x=28.473 y=182.427 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C ++ : n
ref over A, B, C : r
deactivate B
deactivate C
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 264
-- A
line 21.473,44.068 -> 21.473,219.236 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,219.236 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=88.756
-- C
line 104.447,44.068 -> 104.447,219.236 dashed w=0.5
-- 
rect x=99.447 y=107.48 w=10 h=57.05
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=219.236 w=22.946 h=33.068
text x=17 y=241.202 len= fs=14 "A"
rect x=59.923 y=219.236 w=23.1 h=33.068
text x=66.923 y=241.202 len= fs=14 "B"
rect x=93.023 y=219.236 w=22.848 h=33.068
text x=100.023 y=241.202 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 87.447,103.48,97.447,107.48,87.447,111.48,91.447,107.48 fill=#181818
line 21.473,107.48 -> 93.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
rect x=12 y=115.48 w=101.871 h=44.05
path M12,115.48 L75,115.48 L75,124.48 L65,134.48 L12,134.48 L12,115.48 w=2 s=#000
text x=25 y=131.377 len=18.392 fs=13 "ref"
text x=60.457 y=151.308 len= fs=12 "r"
line 21.473,188.236 -> 63.473,188.236
line 63.473,188.236 -> 63.473,201.236
line 22.473,201.236 -> 63.473,201.236
polygon 32.473,197.236,22.473,201.236,32.473,205.236,28.473,201.236 fill=#181818
text x=28.473 y=182.427 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C ++ : n
ref over A, B, C : r
deactivate B
deactivate C
destroy B
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 282
-- A
line 21.473,44.068 -> 21.473,237.236 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,164.53 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=93.756
-- C
line 104.447,44.068 -> 104.447,237.236 dashed w=0.5
-- 
rect x=99.447 y=107.48 w=10 h=57.05
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=237.236 w=22.946 h=33.068
text x=17 y=259.202 len= fs=14 "A"
rect x=59.923 y=237.236 w=23.1 h=33.068
text x=66.923 y=259.202 len= fs=14 "B"
rect x=93.023 y=237.236 w=22.848 h=33.068
text x=100.023 y=259.202 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 87.447,103.48,97.447,107.48,87.447,111.48,91.447,107.48 fill=#181818
line 21.473,107.48 -> 93.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
rect x=12 y=115.48 w=101.871 h=44.05
path M12,115.48 L75,115.48 L75,124.48 L65,134.48 L12,134.48 L12,115.48 w=2 s=#000
text x=25 y=131.377 len=18.392 fs=13 "ref"
text x=60.457 y=151.308 len= fs=12 "r"
line 62.473,164.53 -> 80.473,182.53 w=2 s=#A80036
line 62.473,182.53 -> 80.473,164.53 w=2 s=#A80036
line 21.473,206.236 -> 63.473,206.236
line 63.473,206.236 -> 63.473,219.236
line 22.473,219.236 -> 63.473,219.236
polygon 32.473,215.236,22.473,219.236,32.473,223.236,28.473,219.236 fill=#181818
text x=28.473 y=200.427 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z12.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C ++ : n
ref over A, B, C : r
deactivate C
deactivate B
destroy B
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 282
-- A
line 21.473,44.068 -> 21.473,237.236 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,164.53 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=93.756
-- C
line 104.447,44.068 -> 104.447,237.236 dashed w=0.5
-- 
rect x=99.447 y=107.48 w=10 h=57.05
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=237.236 w=22.946 h=33.068
text x=17 y=259.202 len= fs=14 "A"
rect x=59.923 y=237.236 w=23.1 h=33.068
text x=66.923 y=259.202 len= fs=14 "B"
rect x=93.023 y=237.236 w=22.848 h=33.068
text x=100.023 y=259.202 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 87.447,103.48,97.447,107.48,87.447,111.48,91.447,107.48 fill=#181818
line 21.473,107.48 -> 93.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
rect x=12 y=115.48 w=101.871 h=44.05
path M12,115.48 L75,115.48 L75,124.48 L65,134.48 L12,134.48 L12,115.48 w=2 s=#000
text x=25 y=131.377 len=18.392 fs=13 "ref"
text x=60.457 y=151.308 len= fs=12 "r"
line 62.473,164.53 -> 80.473,182.53 w=2 s=#A80036
line 62.473,182.53 -> 80.473,164.53 w=2 s=#A80036
line 21.473,206.236 -> 63.473,206.236
line 63.473,206.236 -> 63.473,219.236
line 22.473,219.236 -> 63.473,219.236
polygon 32.473,215.236,22.473,219.236,32.473,223.236,28.473,219.236 fill=#181818
text x=28.473 y=200.427 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z13.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C ++ : n
ref over A, B, C : r
deactivate B
destroy B
deactivate C
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 282
-- A
line 21.473,44.068 -> 21.473,237.236 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,164.53 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=93.756
-- C
line 104.447,44.068 -> 104.447,237.236 dashed w=0.5
-- 
rect x=99.447 y=107.48 w=10 h=75.05
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=237.236 w=22.946 h=33.068
text x=17 y=259.202 len= fs=14 "A"
rect x=59.923 y=237.236 w=23.1 h=33.068
text x=66.923 y=259.202 len= fs=14 "B"
rect x=93.023 y=237.236 w=22.848 h=33.068
text x=100.023 y=259.202 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 87.447,103.48,97.447,107.48,87.447,111.48,91.447,107.48 fill=#181818
line 21.473,107.48 -> 93.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
rect x=12 y=115.48 w=101.871 h=44.05
path M12,115.48 L75,115.48 L75,124.48 L65,134.48 L12,134.48 L12,115.48 w=2 s=#000
text x=25 y=131.377 len=18.392 fs=13 "ref"
text x=60.457 y=151.308 len= fs=12 "r"
line 62.473,164.53 -> 80.473,182.53 w=2 s=#A80036
line 62.473,182.53 -> 80.473,164.53 w=2 s=#A80036
line 21.473,206.236 -> 63.473,206.236
line 63.473,206.236 -> 63.473,219.236
line 22.473,219.236 -> 63.473,219.236
polygon 32.473,215.236,22.473,219.236,32.473,223.236,28.473,219.236 fill=#181818
text x=28.473 y=200.427 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z20.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C ++ : n
A -> A : x
deactivate B
deactivate C
destroy B
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 277
-- A
line 21.473,44.068 -> 21.473,232.892 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,160.186 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=89.412
-- C
line 104.447,44.068 -> 104.447,232.892 dashed w=0.5
-- 
rect x=99.447 y=107.48 w=10 h=52.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=232.892 w=22.946 h=33.068
text x=17 y=254.858 len= fs=14 "A"
rect x=59.923 y=232.892 w=23.1 h=33.068
text x=66.923 y=254.858 len= fs=14 "B"
rect x=93.023 y=232.892 w=22.848 h=33.068
text x=100.023 y=254.858 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 87.447,103.48,97.447,107.48,87.447,111.48,91.447,107.48 fill=#181818
line 21.473,107.48 -> 93.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
line 21.473,139.186 -> 63.473,139.186
line 63.473,139.186 -> 63.473,152.186
line 22.473,152.186 -> 63.473,152.186
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186 fill=#181818
text x=28.473 y=133.377 len= fs=13 "x"
line 62.473,160.186 -> 80.473,178.186 w=2 s=#A80036
line 62.473,178.186 -> 80.473,160.186 w=2 s=#A80036
line 21.473,201.892 -> 63.473,201.892
line 63.473,201.892 -> 63.473,214.892
line 22.473,214.892 -> 63.473,214.892
polygon 32.473,210.892,22.473,214.892,32.473,218.892,28.473,214.892 fill=#181818
text x=28.473 y=196.083 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z21.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C ++ : n
deactivate C
deactivate B
destroy B
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 233
-- A
line 21.473,44.068 -> 21.473,188.186 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,115.48 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=44.706
-- C
line 104.447,44.068 -> 104.447,188.186 dashed w=0.5
-- 
rect x=99.447 y=107.48 w=10 h=13
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=188.186 w=22.946 h=33.068
text x=17 y=210.152 len= fs=14 "A"
rect x=59.923 y=188.186 w=23.1 h=33.068
text x=66.923 y=210.152 len= fs=14 "B"
rect x=93.023 y=188.186 w=22.848 h=33.068
text x=100.023 y=210.152 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 87.447,103.48,97.447,107.48,87.447,111.48,91.447,107.48 fill=#181818
line 21.473,107.48 -> 93.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
line 62.473,115.48 -> 80.473,133.48 w=2 s=#A80036
line 62.473,133.48 -> 80.473,115.48 w=2 s=#A80036
line 21.473,157.186 -> 63.473,157.186
line 63.473,157.186 -> 63.473,170.186
line 22.473,170.186 -> 63.473,170.186
polygon 32.473,166.186,22.473,170.186,32.473,174.186,28.473,170.186 fill=#181818
text x=28.473 y=151.377 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z22.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C : n
deactivate B
destroy B
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 233
-- A
line 21.473,44.068 -> 21.473,188.186 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,115.48 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=44.706
-- C
line 104.447,44.068 -> 104.447,188.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=188.186 w=22.946 h=33.068
text x=17 y=210.152 len= fs=14 "A"
rect x=59.923 y=188.186 w=23.1 h=33.068
text x=66.923 y=210.152 len= fs=14 "B"
rect x=93.023 y=188.186 w=22.848 h=33.068
text x=100.023 y=210.152 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 92.447,103.48,102.447,107.48,92.447,111.48,96.447,107.48 fill=#181818
line 21.473,107.48 -> 98.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
line 62.473,115.48 -> 80.473,133.48 w=2 s=#A80036
line 62.473,133.48 -> 80.473,115.48 w=2 s=#A80036
line 21.473,157.186 -> 63.473,157.186
line 63.473,157.186 -> 63.473,170.186
line 22.473,170.186 -> 63.473,170.186
polygon 32.473,166.186,22.473,170.186,32.473,174.186,28.473,170.186 fill=#181818
text x=28.473 y=151.377 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z23.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> C : n
ref over A, B, C : r
deactivate B
destroy B
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 282
-- A
line 21.473,44.068 -> 21.473,237.236 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,164.53 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=93.756
-- C
line 104.447,44.068 -> 104.447,237.236 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=237.236 w=22.946 h=33.068
text x=17 y=259.202 len= fs=14 "A"
rect x=59.923 y=237.236 w=23.1 h=33.068
text x=66.923 y=259.202 len= fs=14 "B"
rect x=93.023 y=237.236 w=22.848 h=33.068
text x=100.023 y=259.202 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
polygon 92.447,103.48,102.447,107.48,92.447,111.48,96.447,107.48 fill=#181818
line 21.473,107.48 -> 98.447,107.48
text x=28.473 y=101.671 len= fs=13 "n"
rect x=12 y=115.48 w=101.871 h=44.05
path M12,115.48 L75,115.48 L75,124.48 L65,134.48 L12,134.48 L12,115.48 w=2 s=#000
text x=25 y=131.377 len=18.392 fs=13 "ref"
text x=60.457 y=151.308 len= fs=12 "r"
line 62.473,164.53 -> 80.473,182.53 w=2 s=#A80036
line 62.473,182.53 -> 80.473,164.53 w=2 s=#A80036
line 21.473,206.236 -> 63.473,206.236
line 63.473,206.236 -> 63.473,219.236
line 22.473,219.236 -> 63.473,219.236
polygon 32.473,215.236,22.473,219.236,32.473,223.236,28.473,219.236 fill=#181818
text x=28.473 y=200.427 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z24.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
A -> A : x
deactivate B
destroy B
A -> A : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 246
-- A
line 21.473,44.068 -> 21.473,201.186 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,128.48 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=57.706
-- C
line 104.447,44.068 -> 104.447,201.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=201.186 w=22.946 h=33.068
text x=17 y=223.152 len= fs=14 "A"
rect x=59.923 y=201.186 w=23.1 h=33.068
text x=66.923 y=223.152 len= fs=14 "B"
rect x=93.023 y=201.186 w=22.848 h=33.068
text x=100.023 y=223.152 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "m"
line 21.473,107.48 -> 63.473,107.48
line 63.473,107.48 -> 63.473,120.48
line 22.473,120.48 -> 63.473,120.48
polygon 32.473,116.48,22.473,120.48,32.473,124.48,28.473,120.48 fill=#181818
text x=28.473 y=101.671 len= fs=13 "x"
line 62.473,128.48 -> 80.473,146.48 w=2 s=#A80036
line 62.473,146.48 -> 80.473,128.48 w=2 s=#A80036
line 21.473,170.186 -> 63.473,170.186
line 63.473,170.186 -> 63.473,183.186
line 22.473,183.186 -> 63.473,183.186
polygon 32.473,179.186,22.473,183.186,32.473,187.186,28.473,183.186 fill=#181818
text x=28.473 y=164.377 len=18.694 fs=13 "tail"
```

### T187. A note right of X straight before an `activate X` (1.2026.8)

A12a, measured 2026-11-07 by lane-puml-noteact on the 1.2026.8 jar (`149874a`, sha256 `5e1ecfa8…c462`): 115 probes. They cover a note right of X before an `activate X` at bar depth 0, 1 and 2, on a self-message and between two columns (a00-a10), every participant kind (f01-f08, g01-g08), a `deactivate` or `destroy` in place of the `activate` (b01-b04), a note left, over or as an hnote or rnote (c01-c06), several notes (d01-d07), what may sit between the note and the command (e01-e25, e04b, e04c), and the shape in a box or a group (h01-h03). Also the `/` rows (m01-m11, and q01-q25 for a `deactivate` after one) and lane-puml-lifecmd's notes after a gap (na0-na2, s3, s3r). Shown here: depth 0 between two columns, depth 1 and depth 2 on a self-message (the note 5 further right per `activate`), a `deactivate` (no move), a note left (no move), two notes (the second still counts the `activate` past the first), another participant's `activate` between (stepped over), and a divider between (the walk stops there, so the note does not move).

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a00.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
note right of B : a note
activate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 142 x 176
-- A
line 21.473,44.068 -> 21.473,131.48 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,131.48 dashed w=0.5
-- 
rect x=52.35 y=75.774 w=10 h=55.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=131.48 w=22.946 h=33.068
text x=17 y=153.446 len= fs=14 "A"
rect x=45.8 y=131.48 w=23.1 h=33.068
text x=52.8 y=153.446 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M67.35,88.774 L67.35,115.774 L126.35,115.774 L126.35,98.774 L116.35,88.774 L67.35,88.774 w=0.5
path M116.35,88.774 L116.35,98.774 L126.35,98.774 L116.35,88.774 w=0.5
text x=73.35 y=107.671 len=38.597 fs=13 "a note"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a04.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
activate A
A -> A : x
note right of A : a note
activate A
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 112 x 189
-- A
line 21.473,44.068 -> 21.473,144.48 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=92.412
-- 
rect x=21.473 y=88.774 w=10 h=55.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=144.48 w=22.946 h=33.068
text x=17 y=166.446 len= fs=14 "A"
line 26.473,75.774 -> 73.473,75.774
line 73.473,75.774 -> 73.473,88.774
line 32.473,88.774 -> 73.473,88.774
polygon 42.473,84.774,32.473,88.774,42.473,92.774,38.473,88.774 fill=#181818
text x=38.473 y=69.965 len= fs=13 "x"
path M36.473,101.774 L36.473,128.774 L95.473,128.774 L95.473,111.774 L85.473,101.774 L36.473,101.774 w=0.5
path M85.473,101.774 L85.473,111.774 L95.473,111.774 L85.473,101.774 w=0.5
text x=42.473 y=120.671 len=38.597 fs=13 "a note"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < a05.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
activate A
activate A
A -> A : x
note right of A : a note
activate A
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 117 x 189
-- A
line 21.473,44.068 -> 21.473,144.48 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=92.412
-- 
rect x=21.473 y=52.068 w=10 h=92.412
-- 
rect x=26.473 y=88.774 w=10 h=55.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=144.48 w=22.946 h=33.068
text x=17 y=166.446 len= fs=14 "A"
line 31.473,75.774 -> 78.473,75.774
line 78.473,75.774 -> 78.473,88.774
line 37.473,88.774 -> 78.473,88.774
polygon 47.473,84.774,37.473,88.774,47.473,92.774,43.473,88.774 fill=#181818
text x=43.473 y=69.965 len= fs=13 "x"
path M41.473,101.774 L41.473,128.774 L100.473,128.774 L100.473,111.774 L90.473,101.774 L41.473,101.774 w=0.5
path M90.473,101.774 L90.473,111.774 L100.473,111.774 L90.473,101.774 w=0.5
text x=47.473 y=120.671 len=38.597 fs=13 "a note"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b01.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
A -> B : x
note right of B : a note
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 142 x 176
-- A
line 21.473,44.068 -> 21.473,131.48 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,131.48 dashed w=0.5
-- 
rect x=52.35 y=52.068 w=10 h=23.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=131.48 w=22.946 h=33.068
text x=17 y=153.446 len= fs=14 "A"
rect x=45.8 y=131.48 w=23.1 h=33.068
text x=52.8 y=153.446 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M67.35,88.774 L67.35,115.774 L126.35,115.774 L126.35,98.774 L116.35,88.774 L67.35,88.774 w=0.5
path M116.35,88.774 L116.35,98.774 L126.35,98.774 L116.35,88.774 w=0.5
text x=73.35 y=107.671 len=38.597 fs=13 "a note"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < c02.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
A -> B : x
note left of B : a note
activate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 176
-- A
line 43.72,44.068 -> 43.72,131.48 dashed w=0.5
-- B
line 79.597,44.068 -> 79.597,131.48 dashed w=0.5
-- 
rect x=74.597 y=52.068 w=10 h=79.412
-- 
rect x=79.597 y=75.774 w=10 h=55.706
rect x=32.247 y=10 w=22.946 h=33.068
text x=39.247 y=31.966 len= fs=14 "A"
rect x=68.047 y=10 w=23.1 h=33.068
text x=75.047 y=31.966 len= fs=14 "B"
rect x=32.247 y=131.48 w=22.946 h=33.068
text x=39.247 y=153.446 len= fs=14 "A"
rect x=68.047 y=131.48 w=23.1 h=33.068
text x=75.047 y=153.446 len= fs=14 "B"
polygon 67.597,71.774,77.597,75.774,67.597,79.774,71.597,75.774 fill=#181818
line 43.72,75.774 -> 73.597,75.774
text x=50.72 y=69.965 len= fs=13 "x"
path M15,88.774 L15,115.774 L74,115.774 L74,98.774 L64,88.774 L15,88.774 w=0.5
path M64,88.774 L64,98.774 L74,98.774 L64,88.774 w=0.5
text x=21 y=107.671 len=38.597 fs=13 "a note"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < d03.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
A -> B : x
note right of B : one
note right of B : two
activate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 132 x 214
-- A
line 21.473,44.068 -> 21.473,169.186 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,169.186 dashed w=0.5
-- 
rect x=52.35 y=52.068 w=10 h=117.118
-- 
rect x=57.35 y=75.774 w=10 h=93.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=169.186 w=22.946 h=33.068
text x=17 y=191.152 len= fs=14 "A"
rect x=45.8 y=169.186 w=23.1 h=33.068
text x=52.8 y=191.152 len= fs=14 "B"
polygon 45.35,71.774,55.35,75.774,45.35,79.774,49.35,75.774 fill=#181818
line 21.473,75.774 -> 51.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M72.35,88.774 L72.35,115.774 L116.35,115.774 L116.35,98.774 L106.35,88.774 L72.35,88.774 w=0.5
path M106.35,88.774 L106.35,98.774 L116.35,98.774 L106.35,88.774 w=0.5
text x=78.35 y=107.671 len=23.231 fs=13 "one"
path M72.35,126.48 L72.35,153.48 L115.35,153.48 L115.35,136.48 L105.35,126.48 L72.35,126.48 w=0.5
path M105.35,126.48 L105.35,136.48 L115.35,136.48 L105.35,126.48 w=0.5
text x=78.35 y=145.377 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e01.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate A
activate B
A -> B : x
note right of B : a note
activate A
activate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 147 x 176
-- A
line 21.473,44.068 -> 21.473,131.48 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=79.412
-- 
rect x=21.473 y=75.774 w=10 h=55.706
-- B
line 57.35,44.068 -> 57.35,131.48 dashed w=0.5
-- 
rect x=52.35 y=52.068 w=10 h=79.412
-- 
rect x=57.35 y=75.774 w=10 h=55.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=131.48 w=22.946 h=33.068
text x=17 y=153.446 len= fs=14 "A"
rect x=45.8 y=131.48 w=23.1 h=33.068
text x=52.8 y=153.446 len= fs=14 "B"
polygon 45.35,71.774,55.35,75.774,45.35,79.774,49.35,75.774 fill=#181818
line 31.473,75.774 -> 51.35,75.774
text x=38.473 y=69.965 len= fs=13 "x"
path M72.35,88.774 L72.35,115.774 L131.35,115.774 L131.35,98.774 L121.35,88.774 L72.35,88.774 w=0.5
path M121.35,88.774 L121.35,98.774 L131.35,98.774 L121.35,88.774 w=0.5
text x=78.35 y=107.671 len=38.597 fs=13 "a note"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e09.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
A -> B : x
note right of B : a note
== d ==
activate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 142 x 222
-- A
line 21.473,44.068 -> 21.473,177.186 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,177.186 dashed w=0.5
-- 
rect x=52.35 y=52.068 w=10 h=125.118
-- 
rect x=57.35 y=167.186 w=10 h=10
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=177.186 w=22.946 h=33.068
text x=17 y=199.152 len= fs=14 "A"
rect x=45.8 y=177.186 w=23.1 h=33.068
text x=52.8 y=199.152 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M67.35,88.774 L67.35,115.774 L126.35,115.774 L126.35,98.774 L116.35,88.774 L67.35,88.774 w=0.5
path M116.35,88.774 L116.35,98.774 L126.35,98.774 L116.35,88.774 w=0.5
text x=73.35 y=107.671 len=38.597 fs=13 "a note"
rect x=10 y=143.333 w=121.947 h=3
line 10,143.333 -> 131.947,143.333 s=#000000
line 10,146.333 -> 131.947,146.333 s=#000000
rect x=58.083 y=131.48 w=25.781 h=25.706
text x=64.083 y=149.377 len= fs=13 "d"
```

### T188. `--++` on a self-message: the loop of a `--`, the closed bar ending at the return leg, the new bar 8 below it (1.2026.8)

Probes t188a-t188k on the 1.2026.8 jar (`149874a`), 2026-11-07 (lane-puml-selfbar2; t188j and t188k are burl-support's g0l and g2l), all exit 0. They reduce the 73 sources of burl-3a's 25,013-source population that the shard refused as "a self-message at an activation bar, a create or a destroy" for `--++` alone: 23 from burl-ff's `a11f` set (`A -> A ++ : s` / `A -> A --++ : t` / `A -> A -- : u`), one from `fd5bc083/act`, and 49 from the G2 generator's seed 3180.

- With one bar open (t188a), the loop is the one `A -> A -- : t` draws: outgoing leg on the bar (26.473 = C + 5), far leg at 68.473, return leg and tip on the lifeline (21.473 = C). The bar it closes ends at the return leg, 133.48, 44.706 tall from 88.774. The bar it opens starts at 141.48, 8 below, and stays open to the foot of the body (41.706 tall, to 183.186).
- With no bar open (t188b), the loop is the plain one (far leg at C + 42 = 63.473, tip at C + 1 = 22.473) and the new bar starts at 96.774, 8 below the return leg at 88.774.
- At depth 2 (t188c), the far leg sits off C + 10 and the tip lands at C + 5 (26.473 on a lifeline at 21.473), the inner bar ends at the return leg (178.186) and the new one starts at 186.186 at the same level.
- The bar may be opened by another participant's message (t188d: `A -> B ++ : x` / `B -> B --++ : t` / `B -> A : r`): the tip lands on B's lifeline at 57.35, the bar ends at the return leg (120.48), and the new bar starts at 128.48.
- Right to left (t188e at depth 1, t188f at depth 0), the loop follows the right-to-left rule with the bar closed and the opened one not counted: the tip ends 2 left of the lifeline (58 on a lifeline at 60 in t188f, 63 on one at 65 in t188e). The bars follow the same two rules: 141.48 for the new bar in t188e, 8 below the return leg at 133.48; 96.774 in t188f.
- A note written against the message makes the row taller when it reaches below the self tile's foot, and the new bar starts at the row's foot (t188g, unlabelled so the note is the taller: the return leg at 71.068, the note's outline down to 84.068, the bar from 89.774). With the label `t`, the note ends above the foot and the bar starts 8 below the return leg, as in t188b. 8 of the 23 population sources with a note are the taller kind (pop25013's `g2-seed3180/r_05542` and seven siblings).
- A `deactivate` attached to the message closes the bar it opened 5 tall, from its start (t188h: 96.774 to 101.774), as T64's close on its open's step does (pop25013's `g2-seed3180/r_05873` and three siblings). A second `--++` is not that: it closes the bar the first opened at its own return leg, as any `--++` does (t188i: 141.48 to 178.186, the next bar from 186.186).
- A group frames a leftward `--++` by the bars the group leaves open on it, and the `--++` leaves as many as it found: the bar it opens replaces the one it closes. Inside `group g`, after `A -> B ++ : open` (t188j), the frame ends 16 past the one bar's right edge (110.226 = 94.226 + 16, with B's lifeline at 89.226, C at 130.65 and the canvas 153). Two bars deeper (t188k) it ends 16 past the third bar's edge (120.226 = 104.226 + 16), not past a fourth.

Shown through 08's reducer, plus, on lines, polygons and paths, ` w=` a stroke width other than 1 and ` s=` a stroke colour other than #181818, and ` fill=` on polygons:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188a.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> A ++ : s
A -> A --++ : t
A -> B : u
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 99 x 228
-- A
line 21.473,44.068 -> 21.473,183.186 dashed w=0.5
-- 
rect x=16.473 y=88.774 w=10 h=44.706
-- 
rect x=16.473 y=141.48 w=10 h=41.706
-- B
line 76.473,44.068 -> 76.473,183.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=64.923 y=10 w=23.1 h=33.068
text x=71.923 y=31.966 len= fs=14 "B"
rect x=10 y=183.186 w=22.946 h=33.068
text x=17 y=205.152 len= fs=14 "A"
rect x=64.923 y=183.186 w=23.1 h=33.068
text x=71.923 y=205.152 len= fs=14 "B"
line 21.473,75.774 -> 68.473,75.774
line 68.473,75.774 -> 68.473,88.774
line 27.473,88.774 -> 68.473,88.774
polygon 37.473,84.774,27.473,88.774,37.473,92.774,33.473,88.774 fill=#181818
text x=33.473 y=69.965 len= fs=13 "s"
line 26.473,120.48 -> 68.473,120.48
line 68.473,120.48 -> 68.473,133.48
line 21.473,133.48 -> 68.473,133.48
polygon 31.473,129.48,21.473,133.48,31.473,137.48,27.473,133.48 fill=#181818
text x=33.473 y=114.671 len= fs=13 "t"
polygon 64.473,161.186,74.473,165.186,64.473,169.186,68.473,165.186 fill=#181818
line 26.473,165.186 -> 70.473,165.186
text x=33.473 y=159.377 len= fs=13 "u"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188b.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
A -> A --++ : t
A -> B : u
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 94 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed w=0.5
-- 
rect x=16.473 y=96.774 w=10 h=41.706
-- B
line 71.473,44.068 -> 71.473,138.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len= fs=14 "A"
rect x=59.923 y=138.48 w=23.1 h=33.068
text x=66.923 y=160.446 len= fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len= fs=13 "t"
polygon 59.473,116.48,69.473,120.48,59.473,124.48,63.473,120.48 fill=#181818
line 26.473,120.48 -> 65.473,120.48
text x=33.473 y=114.671 len= fs=13 "u"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188c.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> A ++ : s
A -> A ++ : s2
A -> A --++ : t
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 92 x 241
-- A
line 21.473,44.068 -> 21.473,196.186 dashed w=0.5
-- 
rect x=16.473 y=88.774 w=10 h=107.412
-- 
rect x=21.473 y=133.48 w=10 h=44.706
-- 
rect x=21.473 y=186.186 w=10 h=10
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=196.186 w=22.946 h=33.068
text x=17 y=218.152 len= fs=14 "A"
line 21.473,75.774 -> 68.473,75.774
line 68.473,75.774 -> 68.473,88.774
line 27.473,88.774 -> 68.473,88.774
polygon 37.473,84.774,27.473,88.774,37.473,92.774,33.473,88.774 fill=#181818
text x=33.473 y=69.965 len= fs=13 "s"
line 26.473,120.48 -> 73.473,120.48
line 73.473,120.48 -> 73.473,133.48
line 32.473,133.48 -> 73.473,133.48
polygon 42.473,129.48,32.473,133.48,42.473,137.48,38.473,133.48 fill=#181818
text x=38.473 y=114.671 len=13.663 fs=13 "s2"
line 31.473,165.186 -> 73.473,165.186
line 73.473,165.186 -> 73.473,178.186
line 26.473,178.186 -> 73.473,178.186
polygon 36.473,174.186,26.473,178.186,36.473,182.186,32.473,178.186 fill=#181818
text x=38.473 y=159.377 len= fs=13 "t"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188d.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> B ++ : x
B -> B --++ : t
B -> A : r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 123 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,170.186 dashed w=0.5
-- 
rect x=52.35 y=75.774 w=10 h=44.706
-- 
rect x=52.35 y=128.48 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=45.8 y=170.186 w=23.1 h=33.068
text x=52.8 y=192.152 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 62.35,107.48 -> 104.35,107.48
line 104.35,107.48 -> 104.35,120.48
line 57.35,120.48 -> 104.35,120.48
polygon 67.35,116.48,57.35,120.48,67.35,124.48,63.35,120.48 fill=#181818
text x=69.35 y=101.671 len= fs=13 "t"
polygon 32.473,148.186,22.473,152.186,32.473,156.186,28.473,152.186 fill=#181818
line 26.473,152.186 -> 51.35,152.186
text x=38.473 y=146.377 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188e.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
A <- A ++ : s
A <- A --++ : t
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 87 x 196
-- A
line 65,44.068 -> 65,151.48 dashed w=0.5
-- 
rect x=60 y=88.774 w=10 h=44.706
-- 
rect x=60 y=141.48 w=10 h=10
rect x=53.527 y=10 w=22.946 h=33.068
text x=60.527 y=31.966 len= fs=14 "A"
rect x=53.527 y=151.48 w=22.946 h=33.068
text x=60.527 y=173.446 len= fs=14 "A"
line 23,75.774 -> 64,75.774
line 23,75.774 -> 23,88.774
line 23,88.774 -> 58,88.774
polygon 48,84.774,58,88.774,48,92.774,52,88.774 fill=#181818
text x=22 y=69.965 len= fs=13 "s"
line 18,120.48 -> 59,120.48
line 18,120.48 -> 18,133.48
line 18,133.48 -> 63,133.48
polygon 53,129.48,63,133.48,53,137.48,57,133.48 fill=#181818
text x=17 y=114.671 len= fs=13 "t"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188f.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
A <- A --++ : t
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 82 x 151
-- A
line 60,44.068 -> 60,106.774 dashed w=0.5
-- 
rect x=55 y=96.774 w=10 h=10
rect x=48.527 y=10 w=22.946 h=33.068
text x=55.527 y=31.966 len= fs=14 "A"
rect x=48.527 y=106.774 w=22.946 h=33.068
text x=55.527 y=128.74 len= fs=14 "A"
line 18,75.774 -> 59,75.774
line 18,75.774 -> 18,88.774
line 18,88.774 -> 58,88.774
polygon 48,84.774,58,88.774,48,92.774,52,88.774 fill=#181818
text x=17 y=69.965 len= fs=13 "t"
```





```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188g.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
A -> A --++
note right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- 
rect x=16.473 y=89.774 w=10 h=10
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
line 21.473,58.068 -> 63.473,58.068
line 63.473,58.068 -> 63.473,71.068
line 22.473,71.068 -> 63.473,71.068
polygon 32.473,67.068,22.473,71.068,32.473,75.068,28.473,71.068 fill=#181818
path M76.473,57.068 L76.473,84.068 L105.473,84.068 L105.473,67.068 L95.473,57.068 L76.473,57.068 w=0.5
path M95.473,57.068 L95.473,67.068 L105.473,67.068 L95.473,57.068 w=0.5
text x=82.473 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188h.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
activate A
A -> A --++ : t
deactivate A
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 87 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=36.706
-- 
rect x=16.473 y=96.774 w=10 h=5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
line 26.473,75.774 -> 68.473,75.774
line 68.473,75.774 -> 68.473,88.774
line 21.473,88.774 -> 68.473,88.774
polygon 31.473,84.774,21.473,88.774,31.473,92.774,27.473,88.774 fill=#181818
text x=33.473 y=69.965 len= fs=13 "t"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t188i.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
A -> A ++ : s
A -> A --++ : t
A -> A --++ : u
A -> A : v
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 87 x 285
-- A
line 21.473,44.068 -> 21.473,240.892 dashed w=0.5
-- 
rect x=16.473 y=88.774 w=10 h=44.706
-- 
rect x=16.473 y=141.48 w=10 h=36.706
-- 
rect x=16.473 y=186.186 w=10 h=54.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=240.892 w=22.946 h=33.068
text x=17 y=262.858 len= fs=14 "A"
line 21.473,75.774 -> 68.473,75.774
line 68.473,75.774 -> 68.473,88.774
line 27.473,88.774 -> 68.473,88.774
polygon 37.473,84.774,27.473,88.774,37.473,92.774,33.473,88.774 fill=#181818
text x=33.473 y=69.965 len= fs=13 "s"
line 26.473,120.48 -> 68.473,120.48
line 68.473,120.48 -> 68.473,133.48
line 21.473,133.48 -> 68.473,133.48
polygon 31.473,129.48,21.473,133.48,31.473,137.48,27.473,133.48 fill=#181818
text x=33.473 y=114.671 len= fs=13 "t"
line 26.473,165.186 -> 68.473,165.186
line 68.473,165.186 -> 68.473,178.186
line 21.473,178.186 -> 68.473,178.186
polygon 31.473,174.186,21.473,178.186,31.473,182.186,27.473,178.186 fill=#181818
text x=33.473 y=159.377 len= fs=13 "u"
line 26.473,209.892 -> 68.473,209.892
line 68.473,209.892 -> 68.473,222.892
line 27.473,222.892 -> 68.473,222.892
polygon 37.473,218.892,27.473,222.892,37.473,226.892,33.473,222.892 fill=#181818
text x=33.473 y=204.083 len= fs=13 "v"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < t188j.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M2 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
group g
A -> B ++ : open
B <- B --++ : sw
B --> A -- : close
end

A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 144 x 294
rect x=13 y=56.068 w=97.226 h=137.824
-- A
line 29,44.068 -> 29,249.598 dashed w=0.5
-- B
line 89.226,44.068 -> 89.226,249.598 dashed w=0.5
-- 
rect x=84.226 y=109.48 w=10 h=44.706
-- 
rect x=84.226 y=162.186 w=10 h=23.706
-- C
line 122.2,44.068 -> 122.2,249.598 dashed w=0.5
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=77.676 y=10 w=23.1 h=33.068
text x=84.676 y=31.966 len= fs=14 "B"
rect x=110.776 y=10 w=22.848 h=33.068
text x=117.776 y=31.966 len= fs=14 "C"
rect x=17.527 y=249.598 w=22.946 h=33.068
text x=24.527 y=271.564 len= fs=14 "A"
rect x=77.676 y=249.598 w=23.1 h=33.068
text x=84.676 y=271.564 len= fs=14 "B"
rect x=110.776 y=249.598 w=22.848 h=33.068
text x=117.776 y=271.564 len= fs=14 "C"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068 w=1.5 s=#000
rect x=13 y=56.068 w=97.226 h=137.824
text x=28 y=70.965 len= fs=13 "g"
polygon 72.226,105.48,82.226,109.48,72.226,113.48,76.226,109.48 fill=#181818
line 29,109.48 -> 78.226,109.48
text x=36 y=103.671 len=31.226 fs=13 "open"
line 42.226,141.186 -> 83.226,141.186
line 42.226,141.186 -> 42.226,154.186
line 42.226,154.186 -> 87.226,154.186
polygon 77.226,150.186,87.226,154.186,77.226,158.186,81.226,154.186 fill=#181818
text x=41.226 y=135.377 len=16.445 fs=13 "sw"
polygon 40,181.892,30,185.892,40,189.892,36,185.892 fill=#181818
line 34,185.892 -> 83.226,185.892 dashed
text x=46 y=180.083 len=31.018 fs=13 "close"
polygon 110.2,227.598,120.2,231.598,110.2,235.598,114.2,231.598 fill=#181818
line 29,231.598 -> 116.2,231.598
text x=36 y=225.789 len=18.694 fs=13 "tail"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < t188k.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M2 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : o1
A -> B ++ : o2
group g
A -> B ++ : open
B <- B --++ : sw
B --> A -- : close
end
B --> A -- : r1
B --> A -- : r2
A -> C : tail
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 151 x 421
rect x=13 y=119.48 w=107.226 h=137.824
-- A
line 29,44.068 -> 29,376.422 dashed w=0.5
-- B
line 89.226,44.068 -> 89.226,376.422 dashed w=0.5
-- 
rect x=84.226 y=75.774 w=10 h=250.942
-- 
rect x=89.226 y=107.48 w=10 h=187.53
-- 
rect x=94.226 y=172.892 w=10 h=44.706
-- 
rect x=94.226 y=225.598 w=10 h=23.706
-- C
line 129.226,44.068 -> 129.226,376.422 dashed w=0.5
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=77.676 y=10 w=23.1 h=33.068
text x=84.676 y=31.966 len= fs=14 "B"
rect x=117.802 y=10 w=22.848 h=33.068
text x=124.802 y=31.966 len= fs=14 "C"
rect x=17.527 y=376.422 w=22.946 h=33.068
text x=24.527 y=398.388 len= fs=14 "A"
rect x=77.676 y=376.422 w=23.1 h=33.068
text x=84.676 y=398.388 len= fs=14 "B"
rect x=117.802 y=376.422 w=22.848 h=33.068
text x=124.802 y=398.388 len= fs=14 "C"
polygon 72.226,71.774,82.226,75.774,72.226,79.774,76.226,75.774 fill=#181818
line 29,75.774 -> 78.226,75.774
text x=36 y=69.965 len=15.301 fs=13 "o1"
polygon 77.226,103.48,87.226,107.48,77.226,111.48,81.226,107.48 fill=#181818
line 29,107.48 -> 83.226,107.48
text x=36 y=101.671 len=15.301 fs=13 "o2"
path M13,119.48 L66.401,119.48 L66.401,129.186 L56.401,139.186 L13,139.186 L13,119.48 w=1.5 s=#000
rect x=13 y=119.48 w=107.226 h=137.824
text x=28 y=134.377 len= fs=13 "g"
polygon 82.226,168.892,92.226,172.892,82.226,176.892,86.226,172.892 fill=#181818
line 29,172.892 -> 88.226,172.892
text x=36 y=167.083 len=31.226 fs=13 "open"
line 42.226,204.598 -> 93.226,204.598
line 42.226,204.598 -> 42.226,217.598
line 42.226,217.598 -> 82.226,217.598
polygon 72.226,213.598,82.226,217.598,72.226,221.598,76.226,217.598 fill=#181818
text x=41.226 y=198.789 len=16.445 fs=13 "sw"
polygon 40,245.304,30,249.304,40,253.304,36,249.304 fill=#181818
line 34,249.304 -> 93.226,249.304 dashed
text x=46 y=243.495 len=31.018 fs=13 "close"
polygon 40,291.01,30,295.01,40,299.01,36,295.01 fill=#181818
line 34,295.01 -> 88.226,295.01 dashed
text x=46 y=289.201 len=12.805 fs=13 "r1"
polygon 40,322.716,30,326.716,40,330.716,36,326.716 fill=#181818
line 34,326.716 -> 83.226,326.716 dashed
text x=46 y=320.907 len=12.805 fs=13 "r2"
polygon 117.226,354.422,127.226,358.422,117.226,362.422,121.226,358.422 fill=#181818
line 29,358.422 -> 123.226,358.422
text x=36 y=352.613 len=18.694 fs=13 "tail"
```

### T189. A self-message closing two bars at once (1.2026.8)

Probes t189a-t189h on the 1.2026.8 jar (`149874a`), 2026-11-07 (lane-puml-selfbar2; t189d, t189e, t189g and t189h are burl-support's r2b, r4a, f01 and l3a), all exit 0. They reduce the 12 sources of burl-3a's 25,013-source population that the shard refused as "a self-message at an activation bar, a create or a destroy" because the message closed two bars at once, all from burl-3a's `lb2` set: 3 left to right and 9 right to left.

Left to right, the loop is §8.5's rule for a self-message closing `c` bars: the outgoing leg on the innermost bar before the message, the far leg off `C + 5 d`, and the return leg and tip at `C + 5 (d - c)`. That is the lifeline in t189a (`activate A` twice, `A -> A : right`, two `deactivate A` attached) and in t189c (`A -> A -- : right` plus one `deactivate A`), C + 5 three deep (t189b), and the lifeline again with four closed at depth 4 (t189e). The bars it closes end at its first leg, as a `deactivate`'s step does (`CommunicationTileSelf.java:122-123`). With `++` on the message as well (t189d: `B -> B ++ : open` and three `deactivate B`), it opens a bar too, and the loop and the bars follow the rule for a message that opens one (T66): the loop as if the bars it closes were still open (tip at C + 16), and every bar ending 13 below the return leg (133.48).

Right to left, the loop is `ComponentRoseSelfArrow.drawLeftSide`'s closing branch, which T185 sets out. It depends on the bars open before the message, not on how many it closes: two deep (t189f, pop25013's `lb2` q110), two bars opened by `++` from two senders (t189g), and three deep (t189h).

The shard drew every left-to-right probe, and pop25013's three such sources, as the jar does as soon as the refusal was gone. The right-to-left ones followed once T185's port was in.

Shown through 08's reducer, plus, on lines, polygons and paths, ` w=` a stroke width other than 1 and ` s=` a stroke colour other than #181818, and ` fill=` on polygons:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189a.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate A
activate A
A -> A : right
deactivate A
deactivate A
A -> B : after
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 104 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=23.706
-- 
rect x=21.473 y=52.068 w=10 h=23.706
-- B
line 81.473,44.068 -> 81.473,138.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=69.923 y=10 w=23.1 h=33.068
text x=76.923 y=31.966 len= fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len= fs=14 "A"
rect x=69.923 y=138.48 w=23.1 h=33.068
text x=76.923 y=160.446 len= fs=14 "B"
line 31.473,75.774 -> 73.473,75.774
line 73.473,75.774 -> 73.473,88.774
line 21.473,88.774 -> 73.473,88.774
polygon 31.473,84.774,21.473,88.774,31.473,92.774,27.473,88.774 fill=#181818
text x=38.473 y=69.965 len=29.445 fs=13 "right"
polygon 69.473,116.48,79.473,120.48,69.473,124.48,73.473,120.48 fill=#181818
line 21.473,120.48 -> 75.473,120.48
text x=28.473 y=114.671 len=29.159 fs=13 "after"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189b.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate A
activate A
activate A
A -> A : right
deactivate A
deactivate A
A -> B : after
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 109 x 183
-- A
line 21.473,44.068 -> 21.473,138.48 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=86.412
-- 
rect x=21.473 y=52.068 w=10 h=23.706
-- 
rect x=26.473 y=52.068 w=10 h=23.706
-- B
line 86.473,44.068 -> 86.473,138.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=74.923 y=10 w=23.1 h=33.068
text x=81.923 y=31.966 len= fs=14 "B"
rect x=10 y=138.48 w=22.946 h=33.068
text x=17 y=160.446 len= fs=14 "A"
rect x=74.923 y=138.48 w=23.1 h=33.068
text x=81.923 y=160.446 len= fs=14 "B"
line 36.473,75.774 -> 78.473,75.774
line 78.473,75.774 -> 78.473,88.774
line 26.473,88.774 -> 78.473,88.774
polygon 36.473,84.774,26.473,88.774,36.473,92.774,32.473,88.774 fill=#181818
text x=43.473 y=69.965 len=29.445 fs=13 "right"
polygon 74.473,116.48,84.473,120.48,74.473,124.48,78.473,120.48 fill=#181818
line 26.473,120.48 -> 80.473,120.48
text x=33.473 y=114.671 len=29.159 fs=13 "after"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189c.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
activate A
activate A
A -> A -- : right
deactivate A
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 92 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- 
rect x=16.473 y=52.068 w=10 h=23.706
-- 
rect x=21.473 y=52.068 w=10 h=23.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
line 31.473,75.774 -> 73.473,75.774
line 73.473,75.774 -> 73.473,88.774
line 21.473,88.774 -> 73.473,88.774
polygon 31.473,84.774,21.473,88.774,31.473,92.774,27.473,88.774 fill=#181818
text x=38.473 y=69.965 len=29.445 fs=13 "right"
```



```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189d.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : go
activate B
activate B

B -> B ++ : open
deactivate B
deactivate B
deactivate B
A -> C : t
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 153 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- B
line 66.333,44.068 -> 66.333,170.186 dashed w=0.5
-- 
rect x=61.333 y=75.774 w=10 h=57.706
-- 
rect x=66.333 y=75.774 w=10 h=57.706
-- 
rect x=71.333 y=120.48 w=10 h=13
-- C
line 131.333,44.068 -> 131.333,170.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.783 y=10 w=23.1 h=33.068
text x=61.783 y=31.966 len= fs=14 "B"
rect x=119.909 y=10 w=22.848 h=33.068
text x=126.909 y=31.966 len= fs=14 "C"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=54.783 y=170.186 w=23.1 h=33.068
text x=61.783 y=192.152 len= fs=14 "B"
rect x=119.909 y=170.186 w=22.848 h=33.068
text x=126.909 y=192.152 len= fs=14 "C"
polygon 54.333,71.774,64.333,75.774,54.333,79.774,58.333,75.774 fill=#181818
line 21.473,75.774 -> 60.333,75.774
text x=28.473 y=69.965 len=15.86 fs=13 "go"
line 76.333,107.48 -> 123.333,107.48
line 123.333,107.48 -> 123.333,120.48
line 82.333,120.48 -> 123.333,120.48
polygon 92.333,116.48,82.333,120.48,92.333,124.48,88.333,120.48 fill=#181818
text x=88.333 y=101.671 len=31.226 fs=13 "open"
polygon 119.333,148.186,129.333,152.186,119.333,156.186,123.333,152.186 fill=#181818
line 21.473,152.186 -> 125.333,152.186
text x=28.473 y=146.377 len= fs=13 "t"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189e.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : go
activate B
activate B
activate B
activate B

B -> B : self
deactivate B
deactivate B
deactivate B
deactivate B
A -> C : t
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 158 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- B
line 66.333,44.068 -> 66.333,170.186 dashed w=0.5
-- 
rect x=61.333 y=75.774 w=10 h=31.706
-- 
rect x=66.333 y=75.774 w=10 h=31.706
-- 
rect x=71.333 y=75.774 w=10 h=31.706
-- 
rect x=76.333 y=75.774 w=10 h=31.706
-- C
line 136.333,44.068 -> 136.333,170.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=54.783 y=10 w=23.1 h=33.068
text x=61.783 y=31.966 len= fs=14 "B"
rect x=124.909 y=10 w=22.848 h=33.068
text x=131.909 y=31.966 len= fs=14 "C"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=54.783 y=170.186 w=23.1 h=33.068
text x=61.783 y=192.152 len= fs=14 "B"
rect x=124.909 y=170.186 w=22.848 h=33.068
text x=131.909 y=192.152 len= fs=14 "C"
polygon 64.333,71.774,74.333,75.774,64.333,79.774,68.333,75.774 fill=#181818
line 21.473,75.774 -> 70.333,75.774
text x=28.473 y=69.965 len=15.86 fs=13 "go"
line 86.333,107.48 -> 128.333,107.48
line 128.333,107.48 -> 128.333,120.48
line 66.333,120.48 -> 128.333,120.48
polygon 76.333,116.48,66.333,120.48,76.333,124.48,72.333,120.48 fill=#181818
text x=93.333 y=101.671 len=21.385 fs=13 "self"
polygon 124.333,148.186,134.333,152.186,124.333,156.186,128.333,152.186 fill=#181818
line 21.473,152.186 -> 130.333,152.186
text x=28.473 y=146.377 len= fs=13 "t"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189f.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate A
activate A
A <- A : left
deactivate A
deactivate A
A -> B : after
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 140 x 183
-- A
line 65,44.068 -> 65,138.48 dashed w=0.5
-- 
rect x=60 y=52.068 w=10 h=23.706
-- 
rect x=65 y=52.068 w=10 h=23.706
-- B
line 118.159,44.068 -> 118.159,138.48 dashed w=0.5
rect x=53.527 y=10 w=22.946 h=33.068
text x=60.527 y=31.966 len= fs=14 "A"
rect x=106.609 y=10 w=23.1 h=33.068
text x=113.609 y=31.966 len= fs=14 "B"
rect x=53.527 y=138.48 w=22.946 h=33.068
text x=60.527 y=160.446 len= fs=14 "A"
rect x=106.609 y=138.48 w=23.1 h=33.068
text x=113.609 y=160.446 len= fs=14 "B"
line 18,75.774 -> 64,75.774
line 18,75.774 -> 18,88.774
line 18,88.774 -> 58,88.774
polygon 48,84.774,58,88.774,48,92.774,52,88.774 fill=#181818
text x=17 y=69.965 len=19.851 fs=13 "left"
polygon 106.159,116.48,116.159,120.48,106.159,124.48,110.159,120.48 fill=#181818
line 65,120.48 -> 112.159,120.48
text x=72 y=114.671 len=29.159 fs=13 "after"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189g.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : a
C -> B ++ : c
B <- B : self
deactivate B
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 134 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,170.186 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=63.412
-- 
rect x=71.473 y=107.48 w=10 h=31.706
-- C
line 111.713,44.068 -> 111.713,170.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=100.289 y=10 w=22.848 h=33.068
text x=107.289 y=31.966 len= fs=14 "C"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len= fs=14 "B"
rect x=100.289 y=170.186 w=22.848 h=33.068
text x=107.289 y=192.152 len= fs=14 "C"
polygon 54.473,71.774,64.473,75.774,54.473,79.774,58.473,75.774 fill=#181818
line 21.473,75.774 -> 60.473,75.774
text x=28.473 y=69.965 len= fs=13 "a"
polygon 92.473,103.48,82.473,107.48,92.473,111.48,88.473,107.48 fill=#181818
line 86.473,107.48 -> 110.713,107.48
text x=98.473 y=101.671 len= fs=13 "c"
line 24.473,139.186 -> 70.473,139.186
line 24.473,139.186 -> 24.473,152.186
line 24.473,152.186 -> 64.473,152.186
polygon 54.473,148.186,64.473,152.186,54.473,156.186,58.473,152.186 fill=#181818
text x=23.473 y=133.377 len=21.385 fs=13 "self"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t189h.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B : go
activate B
activate B
activate B

B <- B : self
deactivate B
deactivate B
deactivate B
A -> C : t
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 215
-- A
line 21.473,44.068 -> 21.473,170.186 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,170.186 dashed w=0.5
-- 
rect x=66.473 y=75.774 w=10 h=31.706
-- 
rect x=71.473 y=75.774 w=10 h=31.706
-- 
rect x=76.473 y=75.774 w=10 h=31.706
-- C
line 104.447,44.068 -> 104.447,170.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=93.023 y=10 w=22.848 h=33.068
text x=100.023 y=31.966 len= fs=14 "C"
rect x=10 y=170.186 w=22.946 h=33.068
text x=17 y=192.152 len= fs=14 "A"
rect x=59.923 y=170.186 w=23.1 h=33.068
text x=66.923 y=192.152 len= fs=14 "B"
rect x=93.023 y=170.186 w=22.848 h=33.068
text x=100.023 y=192.152 len= fs=14 "C"
polygon 64.473,71.774,74.473,75.774,64.473,79.774,68.473,75.774 fill=#181818
line 21.473,75.774 -> 70.473,75.774
text x=28.473 y=69.965 len=15.86 fs=13 "go"
line 24.473,107.48 -> 75.473,107.48
line 24.473,107.48 -> 24.473,120.48
line 24.473,120.48 -> 64.473,120.48
polygon 54.473,116.48,64.473,120.48,54.473,124.48,58.473,120.48 fill=#181818
text x=23.473 y=101.671 len=21.385 fs=13 "self"
polygon 92.447,148.186,102.447,152.186,92.447,156.186,96.447,152.186 fill=#181818
line 21.473,152.186 -> 98.447,152.186
text x=28.473 y=146.377 len= fs=13 "t"
```

### T190. The bar of an `activate` after a note, on a message that already activates the participant (1.2026.8)

A12a's last paragraph, measured 2026-11-07 by lane-puml-noteactivate on the 1.2026.8 jar (`149874a`, sha256 `5e1ecfa8…c462`), through `burl-heavyslot.sh`: 31 probes (p01-p31) and the 30 pop25013 sources the shard refused first as "an activate after a note on a message that already activates it". The probes are a note left, right or over, `note across`, an hnote or an rnote, two notes, a self-message, one, two or three `activate` lines after the note, with and without a `++` or an `activate` line before it, a reply, a `deactivate` after it, a `|||` gap and a `...` delay after it, and a note on the message. p25 and p26 (a `deactivate` of the bar the message opened, with an `activate` after it on the same message) are errors in the jar ("Activate/Deactivate already done"). 26 of the 30 population sources draw as the jar does. The other four (g203, g210, g483, g484) are the shape A12a refuses by name. Shown here: a note left (p01), a note right with a reply (p02), a return (p03), a `deactivate` after another message (p04), a self-message (p11), two lines after the note (p13), an `activate` line before the note (p14), a `deactivate` straight after (p15), an rnote with a colour and a `--` (p18), a `|||` gap after (p24), and a `|||` gap and then a `deactivate` (p27), where T186's walk closes the bar. In each one the later bar starts at y 121.48, or 119.48 under the rnote and 134.48 on the self-message: the note's bottom.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p01.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note left of B : n
activate B
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 208
line 21.473,44.068 -> 21.473,163.186 dashed w=0.5
line 62.628,44.068 -> 62.628,163.186 dashed w=0.5
rect x=57.628 y=75.774 w=10 h=87.412
rect x=62.628 y=121.48 w=10 h=41.706
line 95.602,44.068 -> 95.602,163.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=163.186 w=22.946 h=33.068
text x=17 y=185.152 len= fs=14 "A"
rect x=51.078 y=163.186 w=23.1 h=33.068
text x=58.078 y=185.152 len= fs=14 "B"
rect x=84.178 y=163.186 w=22.848 h=33.068
text x=91.178 y=185.152 len= fs=14 "C"
polygon 50.628,71.774,60.628,75.774,50.628,79.774,54.628,75.774 fill=#181818
line 21.473,75.774 -> 56.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
path M28.594,88.774 L28.594,115.774 L57.594,115.774 L57.594,98.774 L47.594,88.774 L28.594,88.774 w=0.5
path M47.594,88.774 L47.594,98.774 L57.594,98.774 L47.594,88.774 w=0.5
text x=34.594 y=107.671 len= fs=13 "n"
polygon 50.628,141.186,60.628,145.186,50.628,149.186,54.628,145.186 fill=#181818
line 21.473,145.186 -> 56.628,145.186
text x=28.473 y=139.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p02.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note right of B : n
activate B
B -> A : r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 122 x 208
line 21.473,44.068 -> 21.473,163.186 dashed w=0.5
line 62.628,44.068 -> 62.628,163.186 dashed w=0.5
rect x=57.628 y=75.774 w=10 h=87.412
rect x=62.628 y=121.48 w=10 h=41.706
line 95.602,44.068 -> 95.602,163.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=163.186 w=22.946 h=33.068
text x=17 y=185.152 len= fs=14 "A"
rect x=51.078 y=163.186 w=23.1 h=33.068
text x=58.078 y=185.152 len= fs=14 "B"
rect x=84.178 y=163.186 w=22.848 h=33.068
text x=91.178 y=185.152 len= fs=14 "C"
polygon 50.628,71.774,60.628,75.774,50.628,79.774,54.628,75.774 fill=#181818
line 21.473,75.774 -> 56.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
path M77.628,88.774 L77.628,115.774 L106.628,115.774 L106.628,98.774 L96.628,88.774 L77.628,88.774 w=0.5
path M96.628,88.774 L96.628,98.774 L106.628,98.774 L96.628,88.774 w=0.5
text x=83.628 y=107.671 len= fs=13 "n"
polygon 32.473,141.186,22.473,145.186,32.473,149.186,28.473,145.186 fill=#181818
line 26.473,145.186 -> 61.628,145.186
text x=38.473 y=139.377 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p03.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note over A : n
activate B
return r
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 208
line 29.517,44.068 -> 29.517,163.186 dashed w=0.5
line 70.672,44.068 -> 70.672,163.186 dashed w=0.5
rect x=65.672 y=75.774 w=10 h=87.412
rect x=70.672 y=121.48 w=10 h=23.706
line 103.646,44.068 -> 103.646,163.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=59.122 y=10 w=23.1 h=33.068
text x=66.122 y=31.966 len= fs=14 "B"
rect x=92.222 y=10 w=22.848 h=33.068
text x=99.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=163.186 w=22.946 h=33.068
text x=25.044 y=185.152 len= fs=14 "A"
rect x=59.122 y=163.186 w=23.1 h=33.068
text x=66.122 y=185.152 len= fs=14 "B"
rect x=92.222 y=163.186 w=22.848 h=33.068
text x=99.222 y=185.152 len= fs=14 "C"
polygon 58.672,71.774,68.672,75.774,58.672,79.774,62.672,75.774 fill=#181818
line 29.517,75.774 -> 64.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 40.517,141.186,30.517,145.186,40.517,149.186,36.517,145.186 fill=#181818
line 34.517,145.186 -> 69.672,145.186 dashed
text x=46.517 y=139.377 len= fs=13 "r"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p04.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note over A : n
activate B
A -> C : z
deactivate B
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 208
line 29.517,44.068 -> 29.517,163.186 dashed w=0.5
line 70.672,44.068 -> 70.672,163.186 dashed w=0.5
rect x=65.672 y=75.774 w=10 h=82.412
rect x=70.672 y=121.48 w=10 h=36.706
line 103.646,44.068 -> 103.646,163.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=59.122 y=10 w=23.1 h=33.068
text x=66.122 y=31.966 len= fs=14 "B"
rect x=92.222 y=10 w=22.848 h=33.068
text x=99.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=163.186 w=22.946 h=33.068
text x=25.044 y=185.152 len= fs=14 "A"
rect x=59.122 y=163.186 w=23.1 h=33.068
text x=66.122 y=185.152 len= fs=14 "B"
rect x=92.222 y=163.186 w=22.848 h=33.068
text x=99.222 y=185.152 len= fs=14 "C"
polygon 58.672,71.774,68.672,75.774,58.672,79.774,62.672,75.774 fill=#181818
line 29.517,75.774 -> 64.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 91.646,141.186,101.646,145.186,91.646,149.186,95.646,145.186 fill=#181818
line 29.517,145.186 -> 97.646,145.186
text x=36.517 y=139.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p11.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> A ++ : m
note left of A : n
activate A
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 164 x 221
line 49.034,44.068 -> 49.034,176.186 dashed w=0.5
rect x=44.034 y=88.774 w=10 h=87.412
rect x=49.034 y=134.48 w=10 h=41.706
line 109.034,44.068 -> 109.034,176.186 dashed w=0.5
line 142.008,44.068 -> 142.008,176.186 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=97.484 y=10 w=23.1 h=33.068
text x=104.484 y=31.966 len= fs=14 "B"
rect x=130.584 y=10 w=22.848 h=33.068
text x=137.584 y=31.966 len= fs=14 "C"
rect x=37.561 y=176.186 w=22.946 h=33.068
text x=44.561 y=198.152 len= fs=14 "A"
rect x=97.484 y=176.186 w=23.1 h=33.068
text x=104.484 y=198.152 len= fs=14 "B"
rect x=130.584 y=176.186 w=22.848 h=33.068
text x=137.584 y=198.152 len= fs=14 "C"
line 49.034,75.774 -> 101.034,75.774
line 101.034,75.774 -> 101.034,88.774
line 60.034,88.774 -> 101.034,88.774
polygon 70.034,84.774,60.034,88.774,70.034,92.774,66.034,88.774 fill=#181818
text x=66.034 y=69.965 len= fs=13 "m"
path M15,101.774 L15,128.774 L44,128.774 L44,111.774 L34,101.774 L15,101.774 w=0.5
path M34,101.774 L34,111.774 L44,111.774 L34,101.774 w=0.5
text x=21 y=120.671 len= fs=13 "n"
polygon 97.034,154.186,107.034,158.186,97.034,162.186,101.034,158.186 fill=#181818
line 59.034,158.186 -> 103.034,158.186
text x=66.034 y=152.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p13.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note over A : n
activate B
activate B
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 208
line 29.517,44.068 -> 29.517,163.186 dashed w=0.5
line 70.672,44.068 -> 70.672,163.186 dashed w=0.5
rect x=65.672 y=75.774 w=10 h=87.412
rect x=70.672 y=121.48 w=10 h=41.706
rect x=75.672 y=121.48 w=10 h=41.706
line 103.646,44.068 -> 103.646,163.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=59.122 y=10 w=23.1 h=33.068
text x=66.122 y=31.966 len= fs=14 "B"
rect x=92.222 y=10 w=22.848 h=33.068
text x=99.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=163.186 w=22.946 h=33.068
text x=25.044 y=185.152 len= fs=14 "A"
rect x=59.122 y=163.186 w=23.1 h=33.068
text x=66.122 y=185.152 len= fs=14 "B"
rect x=92.222 y=163.186 w=22.848 h=33.068
text x=99.222 y=185.152 len= fs=14 "C"
polygon 63.672,71.774,73.672,75.774,63.672,79.774,67.672,75.774 fill=#181818
line 29.517,75.774 -> 69.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 63.672,141.186,73.672,145.186,63.672,149.186,67.672,145.186 fill=#181818
line 29.517,145.186 -> 69.672,145.186
text x=36.517 y=139.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p14.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
activate B
note over A : n
activate B
activate B
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 208
line 29.517,44.068 -> 29.517,163.186 dashed w=0.5
line 70.672,44.068 -> 70.672,163.186 dashed w=0.5
rect x=65.672 y=75.774 w=10 h=87.412
rect x=70.672 y=75.774 w=10 h=87.412
rect x=75.672 y=121.48 w=10 h=41.706
rect x=80.672 y=121.48 w=10 h=41.706
line 103.646,44.068 -> 103.646,163.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=59.122 y=10 w=23.1 h=33.068
text x=66.122 y=31.966 len= fs=14 "B"
rect x=92.222 y=10 w=22.848 h=33.068
text x=99.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=163.186 w=22.946 h=33.068
text x=25.044 y=185.152 len= fs=14 "A"
rect x=59.122 y=163.186 w=23.1 h=33.068
text x=66.122 y=185.152 len= fs=14 "B"
rect x=92.222 y=163.186 w=22.848 h=33.068
text x=99.222 y=185.152 len= fs=14 "C"
polygon 68.672,71.774,78.672,75.774,68.672,79.774,72.672,75.774 fill=#181818
line 29.517,75.774 -> 74.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 68.672,141.186,78.672,145.186,68.672,149.186,72.672,145.186 fill=#181818
line 29.517,145.186 -> 74.672,145.186
text x=36.517 y=139.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p15.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note over A : n
activate B
deactivate B
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 208
line 29.517,44.068 -> 29.517,163.186 dashed w=0.5
line 70.672,44.068 -> 70.672,163.186 dashed w=0.5
rect x=65.672 y=75.774 w=10 h=87.412
rect x=70.672 y=121.48 w=10 h=5
line 103.646,44.068 -> 103.646,163.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=59.122 y=10 w=23.1 h=33.068
text x=66.122 y=31.966 len= fs=14 "B"
rect x=92.222 y=10 w=22.848 h=33.068
text x=99.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=163.186 w=22.946 h=33.068
text x=25.044 y=185.152 len= fs=14 "A"
rect x=59.122 y=163.186 w=23.1 h=33.068
text x=66.122 y=185.152 len= fs=14 "B"
rect x=92.222 y=163.186 w=22.848 h=33.068
text x=99.222 y=185.152 len= fs=14 "C"
polygon 58.672,71.774,68.672,75.774,58.672,79.774,62.672,75.774 fill=#181818
line 29.517,75.774 -> 64.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 53.672,141.186,63.672,145.186,53.672,149.186,57.672,145.186 fill=#181818
line 29.517,145.186 -> 59.672,145.186
text x=36.517 y=139.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p18.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
rnote over B : n
activate B #red
A -> B -- : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 118 x 206
line 21.473,44.068 -> 21.473,161.186 dashed w=0.5
line 62.628,44.068 -> 62.628,161.186 dashed w=0.5
rect x=57.628 y=75.774 w=10 h=85.412
rect x=62.628 y=119.48 w=10 h=41.706
line 95.602,44.068 -> 95.602,161.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=51.078 y=10 w=23.1 h=33.068
text x=58.078 y=31.966 len= fs=14 "B"
rect x=84.178 y=10 w=22.848 h=33.068
text x=91.178 y=31.966 len= fs=14 "C"
rect x=10 y=161.186 w=22.946 h=33.068
text x=17 y=183.152 len= fs=14 "A"
rect x=51.078 y=161.186 w=23.1 h=33.068
text x=58.078 y=183.152 len= fs=14 "B"
rect x=84.178 y=161.186 w=22.848 h=33.068
text x=91.178 y=183.152 len= fs=14 "C"
polygon 50.628,71.774,60.628,75.774,50.628,79.774,54.628,75.774 fill=#181818
line 21.473,75.774 -> 56.628,75.774
text x=28.473 y=69.965 len= fs=13 "m"
rect x=54.611 y=88.774 w=16 h=25
text x=58.611 y=106.671 len= fs=13 "n"
polygon 50.628,139.186,60.628,143.186,50.628,147.186,54.628,143.186 fill=#181818
line 21.473,143.186 -> 56.628,143.186
text x=28.473 y=137.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p24.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note over A : n
activate B
|||
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 233
line 29.517,44.068 -> 29.517,188.186 dashed w=0.5
line 70.672,44.068 -> 70.672,188.186 dashed w=0.5
rect x=65.672 y=75.774 w=10 h=112.412
rect x=70.672 y=121.48 w=10 h=66.706
line 103.646,44.068 -> 103.646,188.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=59.122 y=10 w=23.1 h=33.068
text x=66.122 y=31.966 len= fs=14 "B"
rect x=92.222 y=10 w=22.848 h=33.068
text x=99.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=188.186 w=22.946 h=33.068
text x=25.044 y=210.152 len= fs=14 "A"
rect x=59.122 y=188.186 w=23.1 h=33.068
text x=66.122 y=210.152 len= fs=14 "B"
rect x=92.222 y=188.186 w=22.848 h=33.068
text x=99.222 y=210.152 len= fs=14 "C"
polygon 58.672,71.774,68.672,75.774,58.672,79.774,62.672,75.774 fill=#181818
line 29.517,75.774 -> 64.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 58.672,166.186,68.672,170.186,58.672,174.186,62.672,170.186 fill=#181818
line 29.517,170.186 -> 64.672,170.186
text x=36.517 y=164.377 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < p27.puml   # 1.2026.8 / 149874a, through burl-heavyslot.sh, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
A -> B ++ : m
note over A : n
activate B
|||
deactivate B
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 126 x 233
line 29.517,44.068 -> 29.517,188.186 dashed w=0.5
line 70.672,44.068 -> 70.672,188.186 dashed w=0.5
rect x=65.672 y=75.774 w=10 h=112.412
rect x=70.672 y=121.48 w=10 h=25
line 103.646,44.068 -> 103.646,188.186 dashed w=0.5
rect x=18.044 y=10 w=22.946 h=33.068
text x=25.044 y=31.966 len= fs=14 "A"
rect x=59.122 y=10 w=23.1 h=33.068
text x=66.122 y=31.966 len= fs=14 "B"
rect x=92.222 y=10 w=22.848 h=33.068
text x=99.222 y=31.966 len= fs=14 "C"
rect x=18.044 y=188.186 w=22.946 h=33.068
text x=25.044 y=210.152 len= fs=14 "A"
rect x=59.122 y=188.186 w=23.1 h=33.068
text x=66.122 y=210.152 len= fs=14 "B"
rect x=92.222 y=188.186 w=22.848 h=33.068
text x=99.222 y=210.152 len= fs=14 "C"
polygon 58.672,71.774,68.672,75.774,58.672,79.774,62.672,75.774 fill=#181818
line 29.517,75.774 -> 64.672,75.774
text x=36.517 y=69.965 len= fs=13 "m"
path M15,88.774 L15,115.774 L44,115.774 L44,98.774 L34,88.774 L15,88.774 w=0.5
path M34,88.774 L34,98.774 L44,98.774 L34,88.774 w=0.5
text x=21 y=107.671 len= fs=13 "n"
polygon 53.672,166.186,63.672,170.186,53.672,174.186,57.672,170.186 fill=#181818
line 29.517,170.186 -> 59.672,170.186
text x=36.517 y=164.377 len= fs=13 "z"
```

### T191. Every tile is drawn on every page, under the page's clip (1.2026.8)

Probes c1-c9, r1-r5 and t1-t9 on the 1.2026.8 jar (`149874a`), 2026-11-07 (lane-puml-pageclip), all exit 0, judged by svg-judge against the shard. They reduce the 58 sources of the 25,013-source population that the shard refused first as "a create in a diagram with newpage" (39: burl-ff's `u8f` 27, `hunt` 12) or "a ref first on a page after a newpage" (19: `u8f` 12, burl-3a's `act` 7).

1.2026.8 lays out the whole diagram once, then draws every tile on every page. The body is translated to the page and clipped by one `UClip` from the page's start to 1 past its end (`PlayingSpaceWithParticipants.drawU`, PlayingSpaceWithParticipants.java:214 at `149874a`; T46). A created head is drawn by its message's tile (CommunicationTile.java:352), so it is under the same clip; every other head and every footbox is not. What the clip leaves of each primitive is its SVG driver's rule (`klimt/drawing/svg/Driver*Svg`, read at `149874a`):
- a rect is cut in y and dropped when 0 tall or less (`DriverRectangleSvg`; T144);
- a line is kept, clamped or dropped by `UClip.getClippedLine` (T144);
- a text is dropped unless its x and baseline are inside (`DriverTextSvg`);
- a polygon is dropped unless every point is inside (`DriverPolygonSvg`);
- a path or an ellipse is dropped unless its bounding box is inside (`DriverPathSvg`, `DriverEllipseSvg`). A path's box holds every point of every segment, and only an arc's end point (`UPath`).

So a tile wholly on another page leaves nothing, and a tile that starts at a page's end leaves its rect's top pixel at the foot of that page:
- **A ref first on a page** leaves a 1-px rect of its frame on the page before, and nothing of its tab or text (r1: `rect x=12 y=104.774 w=63.392 h=1`; the same with a ref of several lines, r4, and on both earlier pages of a three-page diagram, r5). Its own page is drawn as before.
- **A created head first on a page** leaves a 1-px rect of its box on the page before and drops its name (c2: `rect x=76.046 y=104.774 w=22.848 h=1`), and its stereotype too (c8). An actor's figure, an ellipse and paths, leaves nothing (c9). On a page after its own the head is not drawn, and the created lifeline runs from the page's top (c1, page 2).

Every other tile first on a page leaves nothing on the page before, because its first primitive starts below the clip's extra pixel. That was measured for a note, an hnote, a `note across`, a divider, a delay, a `|||` gap, a group, an `alt` / `else` and a self-message (t1-t9, all equal to the shard before and after this rule). T144's bars are the same rule applied to `LiveBoxesDrawer`'s primitives. A note on a ref hanging past a `newpage` would ride it too (text kept on each page by its baseline), but lane-puml-notepast measured its outline "clipped at the cut" on the first page, which the path rule as read does not explain, so it stays refused (§8.10, plan 318's Backlog).

The shard draws every top-level tile that meets the page's span and its pixel of clip, and passes each primitive it draws, and each created head, through these rules (`Pages.prim`). It draws a created head before the body, where 1.2026.8 draws it with its tile. That order is the shard's on a one-page diagram as well; svgcmp sorts primitives and does not see it.

The primitives after page 1's rule of c2, `A -> B : x` / `newpage` / `create C` / `A -> C : new` / `A -> C : y`, attributes other than geometry dropped:

```
$ java -jar plantuml-1.2026.8.jar -tsvg c2.puml   # 1.2026.8 / 149874a, file mode, exit 0; page 1 (c2.svg)
<line x1="10" y1="93.774" x2="98.894" y2="93.774"/>
<rect x="76.046" y="104.774" width="22.848" height="1"/>
```

The same for r1, `A -> B : x` / `newpage` / `ref over A, B : r` / `A -> B : y`:

```
$ java -jar plantuml-1.2026.8.jar -tsvg r1.puml   # 1.2026.8 / 149874a, file mode, exit 0; page 1 (r1.svg)
<line x1="10" y1="93.774" x2="77.392" y2="93.774"/>
<rect x="12" y="104.774" width="63.392" height="1"/>
```

### T192. A create or a destroy on a found or lost message (1.2026.8)

Probes t192a-t192m on the 1.2026.8 jar (`149874a`), 2026-11-07 (lane-puml-foundcreate), all exit 0. They reduce the 71 sources of burl-3a's 25,013-source population that the shard refused as "a found or lost message that creates or destroys". All 71 come from burl-ff's G2 cross (`g2-seed3180`): a found (`[`), lost (`]`) or short (`?`) message carrying `**` or `!!`, with every head, decoration, colour and `hidden` style G2 crosses.

A found or lost message takes a pending create and moves no head. The participant's head stays at the top, and the picture is the same as with no create written: `[-> B ** : x` (t192a), `B ->] ** : x` (t192b), `?-> B ** : x` (t192c), and `create B` then `[-> B : x` (t192d). In t192d the create is spent on the found message, so the later `A -> B : y` creates nothing either. Java attaches the create event to the `MessageExo` (`SequenceDiagram.addMessage`, `pendingCreate`), but only `CommunicationTile` calls `goCreate` (`CommunicationTile.java:94`). `CommunicationExoTile` never does.

A destroy on one ends the participant's lifeline 8 below the arrow, as on any message, and draws no cross: `[-> B !!` (t192e), `B ->] !!` (t192f), a `destroy B` line straight after a found message (t192g), and `?-> B !!` (t192j). The cross is drawn by `LiveBoxes.drawDestroyIfNeeded` on a step that `isNextEventADestroy` marks, and that answers false for any event that is not a `Message` (`LiveBoxes.java:218`). A `MessageExo` is not a `Message`. The destroy's `LifeEventTile` still calls `goDestroy`, which cuts the lifeline. With a bar open, the bar ends at the arrow (t192h). With two open, the destroy closes the inner one at the arrow, and the outer one runs on to the bottom of the body, past the cut lifeline (t192i: 157.186, the lifeline ending at 147.186).

The created participant still changes one thing, on a message at the left edge only (`[` or a `?` on the left). 1.2026.8 draws a `note left` or a `note right` on such a message right of the participant (`MessageExo.overrideNotePosition`, `:62-69`), and that note starts at the right edge of the participant's head, as on a creating message, whatever bars are open (t192k with `note right`, t192m with `note left`: 71.046, against 59.496 without `**`). `CommunicationTileNoteRight.getNotePosition` asks `message.isCreate()`, which is true for the `MessageExo` (`:122`). On a message at the right edge, either note is drawn left of the participant by `CommunicationTileNoteLeft`, which asks nothing about a create, so it does not move (t192l: the note ends at 49.462, 5 left of the lifeline, with or without `**`).

The shard draws all 71 sources as the jar does (svg-judge, 0 right→wrong). It also draws the 64 probes behind these transcripts, all but two. One of those two the jar refuses as well: `[-> B ** ++` is not in the jar's grammar. The other is a found message in a group, which the shard refuses before this rule is reached.

Shown through 08's reducer, plus, on lines, polygons and paths, ` w=` a stroke width other than 1 and ` s=` a stroke colour other than #181818, and ` fill=` on polygons:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192a.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
[-> B ** : x
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 10,75.774 -> 48.496,75.774
text x=30.619 y=69.965 len= fs=13 "x"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48 fill=#181818
line 21.473,107.48 -> 48.496,107.48
text x=28.473 y=101.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192b.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : y
B ->] ** : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 96 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "y"
polygon 73.373,103.48,83.373,107.48,73.373,111.48,77.373,107.48 fill=#181818
line 54.496,107.48 -> 79.373,107.48
text x=61.496 y=101.671 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192c.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
?-> B ** : x
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 23.619,75.774 -> 48.496,75.774
text x=30.619 y=69.965 len= fs=13 "x"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48 fill=#181818
line 21.473,107.48 -> 48.496,107.48
text x=28.473 y=101.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192d.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
create B
[-> B : x
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 10,75.774 -> 48.496,75.774
text x=30.619 y=69.965 len= fs=13 "x"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48 fill=#181818
line 21.473,107.48 -> 48.496,107.48
text x=28.473 y=101.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192e.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : y
[-> B !! : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,115.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "y"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48 fill=#181818
line 10,107.48 -> 48.496,107.48
text x=30.619 y=101.671 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192f.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : y
B ->] !! : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 96 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,115.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "y"
polygon 73.373,103.48,83.373,107.48,73.373,111.48,77.373,107.48 fill=#181818
line 54.496,107.48 -> 79.373,107.48
text x=61.496 y=101.671 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192g.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : y
[-> B : x
destroy B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,115.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "y"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48 fill=#181818
line 10,107.48 -> 48.496,107.48
text x=30.619 y=101.671 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192h.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : y
[-> B !! : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 57.103,44.068 -> 57.103,115.48 dashed w=0.5
-- 
rect x=52.103 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=45.553 y=125.48 w=23.1 h=33.068
text x=52.553 y=147.446 len= fs=14 "B"
polygon 40.103,71.774,50.103,75.774,40.103,79.774,44.103,75.774 fill=#181818
line 21.473,75.774 -> 46.103,75.774
text x=28.473 y=69.965 len= fs=13 "y"
polygon 40.103,103.48,50.103,107.48,40.103,111.48,44.103,107.48 fill=#181818
line 10,107.48 -> 46.103,107.48
text x=33.226 y=101.671 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192i.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : y
A -> B ++ : z
[-> B !! : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 202
-- A
line 21.473,44.068 -> 21.473,157.186 dashed w=0.5
-- B
line 57.103,44.068 -> 57.103,147.186 dashed w=0.5
-- 
rect x=52.103 y=75.774 w=10 h=81.412
-- 
rect x=57.103 y=107.48 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len= fs=14 "B"
rect x=10 y=157.186 w=22.946 h=33.068
text x=17 y=179.152 len= fs=14 "A"
rect x=45.553 y=157.186 w=23.1 h=33.068
text x=52.553 y=179.152 len= fs=14 "B"
polygon 40.103,71.774,50.103,75.774,40.103,79.774,44.103,75.774 fill=#181818
line 21.473,75.774 -> 46.103,75.774
text x=28.473 y=69.965 len= fs=13 "y"
polygon 45.103,103.48,55.103,107.48,45.103,111.48,49.103,107.48 fill=#181818
line 21.473,107.48 -> 51.103,107.48
text x=28.473 y=101.671 len= fs=13 "z"
polygon 45.103,135.186,55.103,139.186,45.103,143.186,49.103,139.186 fill=#181818
line 10,139.186 -> 51.103,139.186
text x=33.226 y=133.377 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192j.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : y
?-> B !! : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,115.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=42.946 y=125.48 w=23.1 h=33.068
text x=49.946 y=147.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "y"
polygon 42.496,103.48,52.496,107.48,42.496,111.48,46.496,107.48 fill=#181818
line 23.619,107.48 -> 48.496,107.48
text x=30.619 y=101.671 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192k.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
[-> B ** : m
note right: n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 116 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,99.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=42.946 y=99.774 w=23.1 h=33.068
text x=49.946 y=121.74 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 10,75.774 -> 48.496,75.774
text x=25.341 y=69.965 len= fs=13 "m"
path M71.046,57.068 L71.046,84.068 L100.046,84.068 L100.046,67.068 L90.046,57.068 L71.046,57.068 w=0.5
path M90.046,57.068 L90.046,67.068 L100.046,67.068 L90.046,57.068 w=0.5
text x=77.046 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192l.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B ->] ** : m
note right: n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 101 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,99.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=42.946 y=99.774 w=23.1 h=33.068
text x=49.946 y=121.74 len= fs=14 "B"
polygon 78.651,71.774,88.651,75.774,78.651,79.774,82.651,75.774 fill=#181818
line 54.496,75.774 -> 84.651,75.774
text x=61.496 y=69.965 len= fs=13 "m"
path M20.462,57.068 L20.462,84.068 L49.462,84.068 L49.462,67.068 L39.462,57.068 L20.462,57.068 w=0.5
path M39.462,57.068 L39.462,67.068 L49.462,67.068 L39.462,57.068 w=0.5
text x=26.462 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t192m.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
[-> B ** : m
note left: n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 116 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,99.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=42.946 y=99.774 w=23.1 h=33.068
text x=49.946 y=121.74 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 10,75.774 -> 48.496,75.774
text x=25.341 y=69.965 len= fs=13 "m"
path M71.046,57.068 L71.046,84.068 L100.046,84.068 L100.046,67.068 L90.046,57.068 L71.046,57.068 w=0.5
path M90.046,57.068 L90.046,67.068 L100.046,67.068 L90.046,57.068 w=0.5
text x=77.046 y=75.965 len= fs=13 "n"
```

### T193. A `/` note over two columns, right of the note it merges with (1.2026.8)

Probes on the 1.2026.8 jar (`149874a`, through the flake's `plantuml-oracle-picture`), 2026-11-07 (lane-puml-slashnotes). They reduce the 20 sources of burl-ff's `amp2` set in the 25,013-source population that the shard refused as "a / note over two columns, right of the note it merges with".

Re-run on 1.2026.10, plan 1354 M4 (2026-11-17): b01, b11, b05, q07 and n377 draw the same geometry on the 1.2026.10 jar (`a00eddaf`) as recorded below. Their `/` notes are over two participants, for which 1.2026.10 adds no warning, so the transcripts stay as recorded from 1.2026.8.

In a `/` row, of two members the one whose first participant is further right is pushed until its box starts where the other's ends (T81). When that member is a note over two columns, its x is the middle of the two lifelines less half its width (`NotesTile.getX`, `OVER_SEVERAL`), and `RealUtils.middle` makes that middle a `RealMiddle2`. Pushing a `RealMiddle2` moves **both** of its columns by half the shortfall, and the solver applies it again on each pass until the middle is met. So both columns end up moved by the whole shortfall, even where one of them had room to spare. That is not the least placement that meets the push:

- b01: the note over B and C is pushed by the wider note over A. B and C move by the same amount, and C stays at its spacing from B.
- b11: `B -> C : a label of some length` already holds C 159.5 right of B (209.18 and 368.679 without the `/` note). The pair still moves together, B to 289.453 and C to 448.952, 80.273 each, though nothing but the pair pushes C.
- b05: the note written `over C, B` draws as `over B, C` does.
- q07: the note on the left is over A and C, so the push also moves its right end. The left note gains half of what the pair gains each pass, and the push still settles.
- n377 (amp2's `note-377`): `C -> A : a longer label` is in the row before the pair, and its push lands on D, the pair's right column. Where the pair ends up depends on how far that push has got when the pair is applied: moving the pair after the rest had settled put B 10.48 short. The shard therefore replays 1.2026.8's own iteration whenever a row has such a pair: every push in the order it was registered, each pass, until nothing moves (`XSolver#replay`).

When every column of the note on the left lies inside the pair's span, moving the pair moves that note just as far, so the push can never be met. 1.2026.8 stops with "Infinite Loop?" (probes q01 `note over B` / `/ note over D, A`; q02 `/ note over C, A`; q04, q01 after `A -> B` with a label longer than either note; q06 `note over B, C` / `/ note over D, A`). That is quirk 40's loop with a two-column member, so the shard refuses it by name as the crash: "a / note over two columns, right of a note within its span (1.2026.8 stops: Infinite Loop?)". No population source has it.

Still refused by name, by the old wording, and not measured further:

- A three-member row with another member anchored inside the pair's span (b06, m03, m04, amp2's `note-112`): "a / note over two columns, right of one note, with another on a column it spans". The shard drew m03 19.49 short and m04 1.49 short of the jar.
- A pair in a group: a `/` row in a group is drawn 19 left of the jar's already, with no pair (T195).
- A pair in a diagram with any group, wherever it is: "a / note pair in a diagram with a group (the pair's replay against group pushes is unmeasured)". With a pair that pushes nothing, T80's `alt y` / `C -> D` / `end` / `& alt x` / `A -> B` / `end` put C and D 11.5 to 11.9 right (burl-support-2's y04, z04), and a group written after the pair, left of it, moved C and D 0.343 (zg01, zg04, zg05, zg10, zg12, zg13; z12). Only y04 and z04 need the pair: the same diagrams with a one-column `/` note draw EQ. In zg01 the pair's push never binds. The 0.343 belongs with a master bug: a one-column `/` row written before a group, its right note on the column the group pushes, already draws wrong with no pair (v3, v7, and z12 with a one-column note).

Of the 20 sources, 15 draw EQ by svg-judge. Four (`note-54`, `note-60`, `note-170`, `note-371`) now stop at `/` notes on the same column, quirk 40, and `note-112` at the three-member row above. Shown through 08's reducer, plus, on lines, polygons and paths, ` w=` a stroke width other than 1 and ` s=` a stroke colour other than #181818, and ` fill=` on polygons:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b01.puml   # 1.2026.8 / 149874a, through plantuml-oracle-picture, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note over A : a much wider note than this
/ note over B, C : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 312 x 144
-- A
line 111.105,44.068 -> 111.105,99.774 dashed w=0.5
-- B
line 222.611,44.068 -> 222.611,99.774 dashed w=0.5
-- C
line 255.585,44.068 -> 255.585,99.774 dashed w=0.5
-- D
line 289.119,44.068 -> 289.119,99.774 dashed w=0.5
rect x=99.632 y=10 w=22.946 h=33.068
text x=106.632 y=31.966 len= fs=14 "A"
rect x=211.061 y=10 w=23.1 h=33.068
text x=218.061 y=31.966 len= fs=14 "B"
rect x=244.161 y=10 w=22.848 h=33.068
text x=251.161 y=31.966 len= fs=14 "C"
rect x=277.009 y=10 w=24.22 h=33.068
text x=284.009 y=31.966 len= fs=14 "D"
rect x=99.632 y=99.774 w=22.946 h=33.068
text x=106.632 y=121.74 len= fs=14 "A"
rect x=211.061 y=99.774 w=23.1 h=33.068
text x=218.061 y=121.74 len= fs=14 "B"
rect x=244.161 y=99.774 w=22.848 h=33.068
text x=251.161 y=121.74 len= fs=14 "C"
rect x=277.009 y=99.774 w=24.22 h=33.068
text x=284.009 y=121.74 len= fs=14 "D"
path M15,57.068 L15,84.068 L207,84.068 L207,67.068 L197,57.068 L15,57.068 w=0.5
path M197,57.068 L197,67.068 L207,67.068 L197,57.068 w=0.5
text x=21 y=75.965 len=171.21 fs=13 "a much wider note than this"
path M217.21,57.068 L217.21,84.068 L260.21,84.068 L260.21,67.068 L250.21,57.068 L217.21,57.068 w=0.5
path M250.21,57.068 L250.21,67.068 L260.21,67.068 L250.21,57.068 w=0.5
text x=223.21 y=75.965 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b11.puml   # 1.2026.8 / 149874a, through plantuml-oracle-picture, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
B -> C : a label of some length
note over A : a very very much wider note than that one is now
/ note over B, C : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 505 x 176
-- A
line 176.157,44.068 -> 176.157,131.48 dashed w=0.5
-- B
line 289.453,44.068 -> 289.453,131.48 dashed w=0.5
-- C
line 448.952,44.068 -> 448.952,131.48 dashed w=0.5
-- D
line 482.486,44.068 -> 482.486,131.48 dashed w=0.5
rect x=164.684 y=10 w=22.946 h=33.068
text x=171.684 y=31.966 len= fs=14 "A"
rect x=277.903 y=10 w=23.1 h=33.068
text x=284.903 y=31.966 len= fs=14 "B"
rect x=437.528 y=10 w=22.848 h=33.068
text x=444.528 y=31.966 len= fs=14 "C"
rect x=470.376 y=10 w=24.22 h=33.068
text x=477.376 y=31.966 len= fs=14 "D"
rect x=164.684 y=131.48 w=22.946 h=33.068
text x=171.684 y=153.446 len= fs=14 "A"
rect x=277.903 y=131.48 w=23.1 h=33.068
text x=284.903 y=153.446 len= fs=14 "B"
rect x=437.528 y=131.48 w=22.848 h=33.068
text x=444.528 y=153.446 len= fs=14 "C"
rect x=470.376 y=131.48 w=24.22 h=33.068
text x=477.376 y=153.446 len= fs=14 "D"
polygon 436.952,71.774,446.952,75.774,436.952,79.774,440.952,75.774 fill=#181818
line 289.453,75.774 -> 442.952,75.774
text x=296.453 y=69.965 len=135.499 fs=13 "a label of some length"
path M15,88.774 L15,115.774 L337,115.774 L337,98.774 L327,88.774 L15,88.774 w=0.5
path M327,88.774 L327,98.774 L337,98.774 L327,88.774 w=0.5
text x=21 y=107.671 len=301.314 fs=13 "a very very much wider note than that one is now"
path M347.314,88.774 L347.314,115.774 L390.314,115.774 L390.314,98.774 L380.314,88.774 L347.314,88.774 w=0.5
path M380.314,88.774 L380.314,98.774 L390.314,98.774 L380.314,88.774 w=0.5
text x=353.314 y=107.671 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < b05.puml   # 1.2026.8 / 149874a, through plantuml-oracle-picture, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note over A : a much wider note than this
/ note over C, B : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 312 x 144
-- A
line 111.105,44.068 -> 111.105,99.774 dashed w=0.5
-- B
line 222.611,44.068 -> 222.611,99.774 dashed w=0.5
-- C
line 255.585,44.068 -> 255.585,99.774 dashed w=0.5
-- D
line 289.119,44.068 -> 289.119,99.774 dashed w=0.5
rect x=99.632 y=10 w=22.946 h=33.068
text x=106.632 y=31.966 len= fs=14 "A"
rect x=211.061 y=10 w=23.1 h=33.068
text x=218.061 y=31.966 len= fs=14 "B"
rect x=244.161 y=10 w=22.848 h=33.068
text x=251.161 y=31.966 len= fs=14 "C"
rect x=277.009 y=10 w=24.22 h=33.068
text x=284.009 y=31.966 len= fs=14 "D"
rect x=99.632 y=99.774 w=22.946 h=33.068
text x=106.632 y=121.74 len= fs=14 "A"
rect x=211.061 y=99.774 w=23.1 h=33.068
text x=218.061 y=121.74 len= fs=14 "B"
rect x=244.161 y=99.774 w=22.848 h=33.068
text x=251.161 y=121.74 len= fs=14 "C"
rect x=277.009 y=99.774 w=24.22 h=33.068
text x=284.009 y=121.74 len= fs=14 "D"
path M15,57.068 L15,84.068 L207,84.068 L207,67.068 L197,57.068 L15,57.068 w=0.5
path M197,57.068 L197,67.068 L207,67.068 L197,57.068 w=0.5
text x=21 y=75.965 len=171.21 fs=13 "a much wider note than this"
path M217.21,57.068 L217.21,84.068 L260.21,84.068 L260.21,67.068 L250.21,57.068 L217.21,57.068 w=0.5
path M250.21,57.068 L250.21,67.068 L260.21,67.068 L250.21,57.068 w=0.5
text x=223.21 y=75.965 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < q07.puml   # 1.2026.8 / 149874a, through plantuml-oracle-picture, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note over A, C : wide wide wide wide
/ note over B, D : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 288 x 144
-- A
line 21.473,44.068 -> 21.473,99.774 dashed w=0.5
-- B
line 198.451,44.068 -> 198.451,99.774 dashed w=0.5
-- C
line 231.425,44.068 -> 231.425,99.774 dashed w=0.5
-- D
line 264.959,44.068 -> 264.959,99.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=186.901 y=10 w=23.1 h=33.068
text x=193.901 y=31.966 len= fs=14 "B"
rect x=220.001 y=10 w=22.848 h=33.068
text x=227.001 y=31.966 len= fs=14 "C"
rect x=252.849 y=10 w=24.22 h=33.068
text x=259.849 y=31.966 len= fs=14 "D"
rect x=10 y=99.774 w=22.946 h=33.068
text x=17 y=121.74 len= fs=14 "A"
rect x=186.901 y=99.774 w=23.1 h=33.068
text x=193.901 y=121.74 len= fs=14 "B"
rect x=220.001 y=99.774 w=22.848 h=33.068
text x=227.001 y=121.74 len= fs=14 "C"
rect x=252.849 y=99.774 w=24.22 h=33.068
text x=259.849 y=121.74 len= fs=14 "D"
path M53.081,57.068 L53.081,84.068 L199.081,84.068 L199.081,67.068 L189.081,57.068 L53.081,57.068 w=0.5
path M189.081,57.068 L189.081,67.068 L199.081,67.068 L189.081,57.068 w=0.5
text x=59.081 y=75.965 len=125.736 fs=13 "wide wide wide wide"
path M209.817,57.068 L209.817,84.068 L252.817,84.068 L252.817,67.068 L242.817,57.068 L209.817,57.068 w=0.5
path M242.817,57.068 L242.817,67.068 L252.817,67.068 L242.817,57.068 w=0.5
text x=215.817 y=75.965 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n377.puml   # 1.2026.8 / 149874a, through plantuml-oracle-picture, exit 0
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
C -> A : a longer label
& rnote over A : a much wider over note
/ note over B, D : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 266 x 176
-- A
line 91.319,44.068 -> 91.319,131.48 dashed w=0.5
-- B
line 156.088,44.068 -> 156.088,131.48 dashed w=0.5
-- C
line 198.649,44.068 -> 198.649,131.48 dashed w=0.5
-- D
line 242.964,44.068 -> 242.964,131.48 dashed w=0.5
rect x=79.846 y=10 w=22.946 h=33.068
text x=86.846 y=31.966 len= fs=14 "A"
rect x=144.538 y=10 w=23.1 h=33.068
text x=151.538 y=31.966 len= fs=14 "B"
rect x=187.225 y=10 w=22.848 h=33.068
text x=194.225 y=31.966 len= fs=14 "C"
rect x=230.854 y=10 w=24.22 h=33.068
text x=237.854 y=31.966 len= fs=14 "D"
rect x=79.846 y=131.48 w=22.946 h=33.068
text x=86.846 y=153.446 len= fs=14 "A"
rect x=144.538 y=131.48 w=23.1 h=33.068
text x=151.538 y=153.446 len= fs=14 "B"
rect x=187.225 y=131.48 w=22.848 h=33.068
text x=194.225 y=153.446 len= fs=14 "C"
rect x=230.854 y=131.48 w=24.22 h=33.068
text x=237.854 y=153.446 len= fs=14 "D"
polygon 102.319,71.774,92.319,75.774,102.319,79.774,98.319,75.774 fill=#181818
line 96.319,75.774 -> 197.649,75.774
text x=108.319 y=69.965 len=83.33 fs=13 "a longer label"
rect x=15 y=88.774 w=152 h=25
text x=19 y=106.671 len=144.638 fs=13 "a much wider over note"
path M177.638,88.774 L177.638,115.774 L220.638,115.774 L220.638,98.774 L210.638,88.774 L177.638,88.774 w=0.5
path M210.638,88.774 L210.638,98.774 L220.638,98.774 L210.638,88.774 w=0.5
text x=183.638 y=107.671 len=22.776 fs=13 "two"
```

### T195. A `&` member after a `/` row (1.2026.8)

Probes on the 1.2026.8 jar (`149874a`, through the flake's `plantuml-oracle-picture`), 2026-11-07 (lane-puml-slashnotes). They reduce the 22 sources of burl-ff's `amp2` set in the 25,013-source population that the shard refused as "a parallel message or note after / notes".

Re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17): a01, a05, a04, a06 and a11 were re-run on the 1.2026.10 jar (`a00eddaf`) and their transcripts below rewritten in place. Each has a `/` note over one participant, so 1.2026.10 draws its deprecation warning (upstream 2c679666) in a banner above the diagram.

1.2026.8 builds a `/` row's `NotesTile` gauge `createWithContact`, its contact at half the row's height, as for a single note (T79). A `&` message or note after the row joins it, and lines up on that contact as it would after one note:

- a01: `& A -> B : m` after two one-line notes;
- a05: after a row whose first note is three lines tall, the arrow at half the row's height;
- a04: an `& rnote` over two columns, on the row's contact;
- a06: two `&` messages after the row;
- a11: after a `note left of` and a `note right of` row.

A `&` member after a `/` row in a group stays refused: the shard draws a `/` row in a group with its columns 19 left of the jar's, `&` or not (probes g01, g02, both DIFF on master `bef195f7`). A `&` group after a `/` row stays refused as well.

All 22 sources draw EQ by svg-judge.

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < a01.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note over A : a
/ note over C : c
& A -> B : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 171
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 29.146,65.709 -> 29.146,126.268 dashed w=0.5
-- B
line 65.302,65.709 -> 65.302,126.268 dashed w=0.5
-- C
line 98.275,65.709 -> 98.275,126.268 dashed w=0.5
-- D
line 131.809,65.709 -> 131.809,126.268 dashed w=0.5
rect x=17.674 y=31.641 w=22.946 h=33.068
text x=24.674 y=53.607 len= fs=14 "A"
rect x=53.752 y=31.641 w=23.1 h=33.068
text x=60.752 y=53.607 len= fs=14 "B"
rect x=86.851 y=31.641 w=22.848 h=33.068
text x=93.851 y=53.607 len= fs=14 "C"
rect x=119.699 y=31.641 w=24.22 h=33.068
text x=126.699 y=53.607 len= fs=14 "D"
rect x=17.674 y=126.268 w=22.946 h=33.068
text x=24.674 y=148.234 len= fs=14 "A"
rect x=53.752 y=126.268 w=23.1 h=33.068
text x=60.752 y=148.234 len= fs=14 "B"
rect x=86.851 y=126.268 w=22.848 h=33.068
text x=93.851 y=148.234 len= fs=14 "C"
rect x=119.699 y=126.268 w=24.22 h=33.068
text x=126.699 y=148.234 len= fs=14 "D"
path M15,83.562 L15,110.562 L43,110.562 L43,93.562 L33,83.562 L15,83.562 w=0.5
path M33,83.562 L33,93.562 L43,93.562 L33,83.562 w=0.5
text x=21 y=102.459 len= fs=13 "a"
path M84.655,83.562 L84.655,110.562 L111.655,110.562 L111.655,93.562 L101.655,83.562 L84.655,83.562 w=0.5
path M101.655,83.562 L101.655,93.562 L111.655,93.562 L101.655,83.562 w=0.5
text x=90.655 y=102.459 len= fs=13 "c"
polygon 53.302,93.415,63.302,97.415,53.302,101.415,57.302,97.415 fill=#181818
line 29.146,97.415 -> 59.302,97.415
text x=36.146 y=91.606 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < a05.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note over A
three
line
note
end note
/ note over C : c
& B -> D : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 201
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 41.88,65.709 -> 41.88,156.827 dashed w=0.5
-- B
line 126.497,65.709 -> 126.497,156.827 dashed w=0.5
-- C
line 159.471,65.709 -> 159.471,156.827 dashed w=0.5
-- D
line 193.005,65.709 -> 193.005,156.827 dashed w=0.5
rect x=30.407 y=31.641 w=22.946 h=33.068
text x=37.407 y=53.607 len= fs=14 "A"
rect x=114.947 y=31.641 w=23.1 h=33.068
text x=121.947 y=53.607 len= fs=14 "B"
rect x=148.047 y=31.641 w=22.848 h=33.068
text x=155.047 y=53.607 len= fs=14 "C"
rect x=180.895 y=31.641 w=24.22 h=33.068
text x=187.895 y=53.607 len= fs=14 "D"
rect x=30.407 y=156.827 w=22.946 h=33.068
text x=37.407 y=178.793 len= fs=14 "A"
rect x=114.947 y=156.827 w=23.1 h=33.068
text x=121.947 y=178.793 len= fs=14 "B"
rect x=148.047 y=156.827 w=22.848 h=33.068
text x=155.047 y=178.793 len= fs=14 "C"
rect x=180.895 y=156.827 w=24.22 h=33.068
text x=187.895 y=178.793 len= fs=14 "D"
path M15,78.709 L15,141.709 L68,141.709 L68,88.709 L58,78.709 L15,78.709 w=0.5
path M58,78.709 L58,88.709 L68,88.709 L58,78.709 w=0.5
text x=21 y=97.606 len=32.76 fs=13 "three"
text x=21 y=115.312 len=22.074 fs=13 "line"
text x=21 y=133.018 len=27.924 fs=13 "note"
path M145.851,78.709 L145.851,105.709 L172.851,105.709 L172.851,88.709 L162.851,78.709 L145.851,78.709 w=0.5
path M162.851,78.709 L162.851,88.709 L172.851,88.709 L162.851,78.709 w=0.5
text x=151.851 y=97.606 len= fs=13 "c"
polygon 181.005,106.268,191.005,110.268,181.005,114.268,185.005,110.268 fill=#181818
line 126.497,110.268 -> 187.005,110.268
text x=133.497 y=104.459 len= fs=13 "m"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < a04.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note over A : a
/ note over C : c
& rnote over B, D : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 166
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 29.146,65.709 -> 29.146,121.415 dashed w=0.5
-- B
line 125.313,65.709 -> 125.313,121.415 dashed w=0.5
-- C
line 158.287,65.709 -> 158.287,121.415 dashed w=0.5
-- D
line 191.821,65.709 -> 191.821,121.415 dashed w=0.5
rect x=17.674 y=31.641 w=22.946 h=33.068
text x=24.674 y=53.607 len= fs=14 "A"
rect x=113.763 y=31.641 w=23.1 h=33.068
text x=120.763 y=53.607 len= fs=14 "B"
rect x=146.863 y=31.641 w=22.848 h=33.068
text x=153.863 y=53.607 len= fs=14 "C"
rect x=179.711 y=31.641 w=24.22 h=33.068
text x=186.711 y=53.607 len= fs=14 "D"
rect x=17.674 y=121.415 w=22.946 h=33.068
text x=24.674 y=143.38 len= fs=14 "A"
rect x=113.763 y=121.415 w=23.1 h=33.068
text x=120.763 y=143.38 len= fs=14 "B"
rect x=146.863 y=121.415 w=22.848 h=33.068
text x=153.863 y=143.38 len= fs=14 "C"
rect x=179.711 y=121.415 w=24.22 h=33.068
text x=186.711 y=143.38 len= fs=14 "D"
path M15,78.709 L15,105.709 L43,105.709 L43,88.709 L33,78.709 L15,78.709 w=0.5
path M33,78.709 L33,88.709 L43,88.709 L33,78.709 w=0.5
text x=21 y=97.606 len= fs=13 "a"
path M144.667,78.709 L144.667,105.709 L171.667,105.709 L171.667,88.709 L161.667,78.709 L144.667,78.709 w=0.5
path M161.667,78.709 L161.667,88.709 L171.667,88.709 L161.667,78.709 w=0.5
text x=150.667 y=97.606 len= fs=13 "c"
rect x=118.483 y=79.709 w=80 h=25
text x=147.179 y=97.606 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < a06.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note over A : a
/ note over C : c
& A -> B : m
& C -> D : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 171
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 29.146,65.709 -> 29.146,126.268 dashed w=0.5
-- B
line 65.302,65.709 -> 65.302,126.268 dashed w=0.5
-- C
line 113.763,65.709 -> 113.763,126.268 dashed w=0.5
-- D
line 147.297,65.709 -> 147.297,126.268 dashed w=0.5
rect x=17.674 y=31.641 w=22.946 h=33.068
text x=24.674 y=53.607 len= fs=14 "A"
rect x=53.752 y=31.641 w=23.1 h=33.068
text x=60.752 y=53.607 len= fs=14 "B"
rect x=102.339 y=31.641 w=22.848 h=33.068
text x=109.339 y=53.607 len= fs=14 "C"
rect x=135.187 y=31.641 w=24.22 h=33.068
text x=142.187 y=53.607 len= fs=14 "D"
rect x=17.674 y=126.268 w=22.946 h=33.068
text x=24.674 y=148.234 len= fs=14 "A"
rect x=53.752 y=126.268 w=23.1 h=33.068
text x=60.752 y=148.234 len= fs=14 "B"
rect x=102.339 y=126.268 w=22.848 h=33.068
text x=109.339 y=148.234 len= fs=14 "C"
rect x=135.187 y=126.268 w=24.22 h=33.068
text x=142.187 y=148.234 len= fs=14 "D"
path M15,83.562 L15,110.562 L43,110.562 L43,93.562 L33,83.562 L15,83.562 w=0.5
path M33,83.562 L33,93.562 L43,93.562 L33,83.562 w=0.5
text x=21 y=102.459 len= fs=13 "a"
path M100.143,83.562 L100.143,110.562 L127.143,110.562 L127.143,93.562 L117.143,83.562 L100.143,83.562 w=0.5
path M117.143,83.562 L117.143,93.562 L127.143,93.562 L117.143,83.562 w=0.5
text x=106.143 y=102.459 len= fs=13 "c"
polygon 53.302,93.415,63.302,97.415,53.302,101.415,57.302,97.415 fill=#181818
line 29.146,97.415 -> 59.302,97.415
text x=36.146 y=91.606 len= fs=13 "m"
polygon 135.297,93.415,145.297,97.415,135.297,101.415,139.297,97.415 fill=#181818
line 113.763,97.415 -> 141.297,97.415
text x=120.763 y=91.606 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < a11.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M4 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant B
participant C
participant D
note left of B : l
/ note right of C : r
& B -> C : m
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 608 x 171
rect x=8 y=8 w=587.969 h=16.641
text x=15 y=18.641 len=577.969 fs=10 "The leading '/' note-merge syntax is deprecated; use '&amp;' to place notes on the same row instead."
-- A
line 21.473,65.709 -> 21.473,126.268 dashed w=0.5
-- B
line 54.496,65.709 -> 54.496,126.268 dashed w=0.5
-- C
line 90.651,65.709 -> 90.651,126.268 dashed w=0.5
-- D
line 124.185,65.709 -> 124.185,126.268 dashed w=0.5
rect x=10 y=31.641 w=22.946 h=33.068
text x=17 y=53.607 len= fs=14 "A"
rect x=42.946 y=31.641 w=23.1 h=33.068
text x=49.946 y=53.607 len= fs=14 "B"
rect x=79.227 y=31.641 w=22.848 h=33.068
text x=86.227 y=53.607 len= fs=14 "C"
rect x=112.075 y=31.641 w=24.22 h=33.068
text x=119.075 y=53.607 len= fs=14 "D"
rect x=10 y=126.268 w=22.946 h=33.068
text x=17 y=148.234 len= fs=14 "A"
rect x=42.946 y=126.268 w=23.1 h=33.068
text x=49.946 y=148.234 len= fs=14 "B"
rect x=79.227 y=126.268 w=22.848 h=33.068
text x=86.227 y=148.234 len= fs=14 "C"
rect x=112.075 y=126.268 w=24.22 h=33.068
text x=119.075 y=148.234 len= fs=14 "D"
path M25.142,83.562 L25.142,110.562 L49.142,110.562 L49.142,93.562 L39.142,83.562 L25.142,83.562 w=0.5
path M39.142,83.562 L39.142,93.562 L49.142,93.562 L39.142,83.562 w=0.5
text x=31.142 y=102.459 len= fs=13 "l"
path M95.651,83.562 L95.651,110.562 L121.651,110.562 L121.651,93.562 L111.651,83.562 L95.651,83.562 w=0.5
path M111.651,83.562 L111.651,93.562 L121.651,93.562 L111.651,83.562 w=0.5
text x=101.651 y=102.459 len= fs=13 "r"
polygon 78.651,93.415,88.651,97.415,78.651,101.415,82.651,97.415 fill=#181818
line 54.496,97.415 -> 84.651,97.415
text x=61.496 y=91.606 len= fs=13 "m"
```

### T197. An empty divider or ref, and Unicode whitespace in their labels (1.2026.8)

t197f's and t197l's transcripts are re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17): their `skinparam padding 5` draws no banner on 1.2026.10, so everything sits 21.641 higher. The other probes are the 1.2026.8 record.

Probes t197a-t197m on the 1.2026.8 jar (`149874a`), 2026-11-07 (lane-puml-emptyitems), all exit 0, run through `plantuml/oracle.sh svg`. They reduce the 19 sources of burl-3a's 25,013-source population that the shard refused as "an empty divider" or "an empty ref". Four are `====`. The other 15 are burl-ff's `ws` set: a divider or a one-line ref whose label is a single Unicode space.

A label is empty when nothing is left once it is trimmed the Java way: spaces, tabs and the other characters up to U+0020, and U+00A0 at the front. The shard's parser already trims this way (`text_trim`). What it got wrong was the test for empty afterwards, which used Crystal's `strip`. That strip also removes U+2003, U+3000, U+2007, U+202F and U+1680, and the jar draws all of those as glyphs. So `== <U+2003> ==` draws a box around the em space (t197e), and `ref over A : <U+3000>` draws one text line. U+1680 has no glyph in the measure, so a label holding it stays refused under the glyph rule ("Noto Sans has no glyph for U+1680"), whatever this rule says. A U+0085, U+2028 or U+2029 at the end of a one-line ref is dropped, by the jar and by the shard's parser alike, so `ref over A : <U+0085>` is empty. The same character inside a divider (`== <U+0085> ==`) is a syntax error in the jar, and the shard refuses it as one.

An empty divider (`== ==` t197a, `====` t197b, `==<TAB>==` t197c, `== <U+00A0><U+00A0> ==` t197d; also `==  ==` and `== <VT> ==`) draws only the band and its two rules, with no box and no text. Its tile is 28 tall, which is the box's 8 plus the tile's 20 with no line height. `skinparam padding 5` leaves it 28 (t197f), and so does `defaultFontSize 20`. Its own width is 38, the 8 + 30 of a labelled divider with no text and no padding, so it widens a one-participant diagram to 59 (t197g). It is 38 at padding 5 too. `==` and `===` are not dividers: the jar reports a syntax error on each, and the shard refuses them as not sequence-diagram syntax.

An empty ref draws its frame, its tab and the word `ref`, and no text: `ref over A :` (t197h, and the same with a space, a tab or a VT after the colon), `ref over A : <U+00A0>` (t197i), and a block holding nothing or a single blank or whitespace line (t197j). The frame is the header plus 8, which is 27.706 tall, and as wide as the tab. The text block takes no padding either: at padding 5 the frame is 37.706, the header's 29.706 plus 8 (t197l). A block of two whitespace lines is not empty. It draws two blank lines (t197k, 60.394), as a block of two empty lines does. A block line of U+00A0 or U+0085 alone is a line, and is drawn as one (t197m). A bare `ref over A`, with no colon and no `end ref`, is a syntax error in the jar, and the shard refuses it as one.

The shard draws all 13 probes as the jar does, and 13 of the 19 sources (svgcmp EQ). The 2 sources that hold U+1680 stay refused under the glyph rule. The 4 `====` sources now draw their empty divider and stop at a later refusal: `===x===` on line 7, "creole strike-through or a heading in a divider".

Shown through 08's reducer, plus, on lines, polygons and paths, ` w=` a stroke width other than 1 and ` s=` a stroke colour other than #181818, and ` fill=` on polygons:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197a.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
== ==
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 198
-- A
line 21.473,44.068 -> 21.473,153.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,153.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=153.48 w=22.946 h=33.068
text x=17 y=175.446 len= fs=14 "A"
rect x=42.946 y=153.48 w=23.1 h=33.068
text x=49.946 y=175.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=10 y=96.774 w=56.046 h=3
line 10,96.774 -> 66.046,96.774 s=#000
line 10,99.774 -> 66.046,99.774 s=#000
polygon 42.496,131.48,52.496,135.48,42.496,139.48,46.496,135.48 fill=#181818
line 21.473,135.48 -> 48.496,135.48
text x=28.473 y=129.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197b.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
====
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 198
-- A
line 21.473,44.068 -> 21.473,153.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,153.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=153.48 w=22.946 h=33.068
text x=17 y=175.446 len= fs=14 "A"
rect x=42.946 y=153.48 w=23.1 h=33.068
text x=49.946 y=175.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=10 y=96.774 w=56.046 h=3
line 10,96.774 -> 66.046,96.774 s=#000
line 10,99.774 -> 66.046,99.774 s=#000
polygon 42.496,131.48,52.496,135.48,42.496,139.48,46.496,135.48 fill=#181818
line 21.473,135.48 -> 48.496,135.48
text x=28.473 y=129.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197c.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
==	==
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 198
-- A
line 21.473,44.068 -> 21.473,153.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,153.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=153.48 w=22.946 h=33.068
text x=17 y=175.446 len= fs=14 "A"
rect x=42.946 y=153.48 w=23.1 h=33.068
text x=49.946 y=175.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=10 y=96.774 w=56.046 h=3
line 10,96.774 -> 66.046,96.774 s=#000
line 10,99.774 -> 66.046,99.774 s=#000
polygon 42.496,131.48,52.496,135.48,42.496,139.48,46.496,135.48 fill=#181818
line 21.473,135.48 -> 48.496,135.48
text x=28.473 y=129.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197d.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
==    ==
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 198
-- A
line 21.473,44.068 -> 21.473,153.48 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,153.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=153.48 w=22.946 h=33.068
text x=17 y=175.446 len= fs=14 "A"
rect x=42.946 y=153.48 w=23.1 h=33.068
text x=49.946 y=175.446 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=10 y=96.774 w=56.046 h=3
line 10,96.774 -> 66.046,96.774 s=#000
line 10,99.774 -> 66.046,99.774 s=#000
polygon 42.496,131.48,52.496,135.48,42.496,139.48,46.496,135.48 fill=#181818
line 21.473,135.48 -> 48.496,135.48
text x=28.473 y=129.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197e.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
==   ==
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 77 x 216
-- A
line 21.473,44.068 -> 21.473,171.186 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,171.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=171.186 w=22.946 h=33.068
text x=17 y=193.152 len= fs=14 "A"
rect x=42.946 y=171.186 w=23.1 h=33.068
text x=49.946 y=193.152 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=10 y=105.627 w=56.046 h=3
line 10,105.627 -> 66.046,105.627 s=#000
line 10,108.627 -> 66.046,108.627 s=#000
rect x=22.833 y=93.774 w=30.38 h=25.706
text x=28.833 y=111.671 len= fs=13 " "
polygon 42.496,149.186,52.496,153.186,42.496,157.186,46.496,153.186 fill=#181818
line 21.473,153.186 -> 48.496,153.186
text x=28.473 y=147.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < t197f.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17)
@startuml
!pragma teoz true
skinparam padding 5
participant A
participant B
A -> B : x
== ==
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 97 x 238
-- A
line 26.473,54.068 -> 26.473,183.48 dashed w=0.5
-- B
line 69.496,54.068 -> 69.496,183.48 dashed w=0.5
rect x=10 y=10 w=32.946 h=43.068
text x=22 y=36.966 len= fs=14 "A"
rect x=52.946 y=10 w=33.1 h=43.068
text x=64.946 y=36.966 len= fs=14 "B"
rect x=10 y=183.48 w=32.946 h=43.068
text x=22 y=210.446 len= fs=14 "A"
rect x=52.946 y=183.48 w=33.1 h=43.068
text x=64.946 y=210.446 len= fs=14 "B"
polygon 57.496,91.774,67.496,95.774,57.496,99.774,61.496,95.774 fill=#181818
line 26.473,95.774 -> 63.496,95.774
text x=38.473 y=84.965 len= fs=13 "x"
rect x=10 y=116.774 w=76.046 h=3
line 10,116.774 -> 86.046,116.774 s=#000
line 10,119.774 -> 86.046,119.774 s=#000
polygon 57.496,161.48,67.496,165.48,57.496,169.48,61.496,165.48 fill=#181818
line 26.473,165.48 -> 63.496,165.48
text x=38.473 y=154.671 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197g.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
== ==
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 59 x 135
-- A
line 21.473,44.068 -> 21.473,90.068 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=10 y=90.068 w=22.946 h=33.068
text x=17 y=112.034 len= fs=14 "A"
rect x=10 y=65.068 w=38 h=3
line 10,65.068 -> 48,65.068 s=#000
line 10,68.068 -> 48,68.068 s=#000
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197h.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
ref over A :
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 203
-- A
line 21.473,44.068 -> 21.473,158.186 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,158.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=158.186 w=22.946 h=33.068
text x=17 y=180.152 len= fs=14 "A"
rect x=42.946 y=158.186 w=23.1 h=33.068
text x=49.946 y=180.152 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=12 y=83.774 w=63.392 h=27.706
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
polygon 42.496,136.186,52.496,140.186,42.496,144.186,46.496,140.186 fill=#181818
line 21.473,140.186 -> 48.496,140.186
text x=28.473 y=134.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197i.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
ref over A :  
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 203
-- A
line 21.473,44.068 -> 21.473,158.186 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,158.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=158.186 w=22.946 h=33.068
text x=17 y=180.152 len= fs=14 "A"
rect x=42.946 y=158.186 w=23.1 h=33.068
text x=49.946 y=180.152 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=12 y=83.774 w=63.392 h=27.706
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
polygon 42.496,136.186,52.496,140.186,42.496,144.186,46.496,140.186 fill=#181818
line 21.473,140.186 -> 48.496,140.186
text x=28.473 y=134.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197j.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
ref over A
  
end ref
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 203
-- A
line 21.473,44.068 -> 21.473,158.186 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,158.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=158.186 w=22.946 h=33.068
text x=17 y=180.152 len= fs=14 "A"
rect x=42.946 y=158.186 w=23.1 h=33.068
text x=49.946 y=180.152 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=12 y=83.774 w=63.392 h=27.706
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
polygon 42.496,136.186,52.496,140.186,42.496,144.186,46.496,140.186 fill=#181818
line 21.473,140.186 -> 48.496,140.186
text x=28.473 y=134.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197k.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
ref over A
  
	
end ref
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 235
-- A
line 21.473,44.068 -> 21.473,190.874 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,190.874 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=190.874 w=22.946 h=33.068
text x=17 y=212.84 len= fs=14 "A"
rect x=42.946 y=190.874 w=23.1 h=33.068
text x=49.946 y=212.84 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=12 y=83.774 w=63.392 h=60.394
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=42.136 y=119.602 len= fs=12 " "
text x=42.136 y=135.946 len= fs=12 " "
polygon 42.496,168.874,52.496,172.874,42.496,176.874,46.496,172.874 fill=#181818
line 21.473,172.874 -> 48.496,172.874
text x=28.473 y=167.065 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < t197l.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17)
@startuml
!pragma teoz true
skinparam padding 5
participant A
participant B
A -> B : x
ref over A :
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 98 x 253
-- A
line 26.473,54.068 -> 26.473,198.186 dashed w=0.5
-- B
line 69.496,54.068 -> 69.496,198.186 dashed w=0.5
rect x=10 y=10 w=32.946 h=43.068
text x=22 y=36.966 len= fs=14 "A"
rect x=52.946 y=10 w=33.1 h=43.068
text x=64.946 y=36.966 len= fs=14 "B"
rect x=10 y=198.186 w=32.946 h=43.068
text x=22 y=225.152 len= fs=14 "A"
rect x=52.946 y=198.186 w=33.1 h=43.068
text x=64.946 y=225.152 len= fs=14 "B"
polygon 57.496,91.774,67.496,95.774,57.496,99.774,61.496,95.774 fill=#181818
line 26.473,95.774 -> 63.496,95.774
text x=38.473 y=84.965 len= fs=13 "x"
rect x=12 y=103.774 w=73.392 h=37.706
path M12,103.774 L85,103.774 L85,122.774 L75,132.774 L12,132.774 L12,103.774 w=2 s=#000
text x=30 y=124.671 len=18.392 fs=13 "ref"
polygon 57.496,176.186,67.496,180.186,57.496,184.186,61.496,180.186 fill=#181818
line 26.473,180.186 -> 63.496,180.186
text x=38.473 y=169.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t197m.puml   # 1.2026.8 / 149874a, through plantuml/oracle.sh svg, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
ref over A
 
end ref
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 88 x 219
-- A
line 21.473,44.068 -> 21.473,174.53 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,174.53 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=174.53 w=22.946 h=33.068
text x=17 y=196.496 len= fs=14 "A"
rect x=42.946 y=174.53 w=23.1 h=33.068
text x=49.946 y=196.496 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
rect x=12 y=83.774 w=63.392 h=44.05
path M12,83.774 L75,83.774 L75,92.774 L65,102.774 L12,102.774 L12,83.774 w=2 s=#000
text x=25 y=99.671 len=18.392 fs=13 "ref"
text x=42.136 y=119.602 len= fs=12 " "
polygon 42.496,152.53,52.496,156.53,42.496,160.53,46.496,156.53 fill=#181818
line 21.473,156.53 -> 48.496,156.53
text x=28.473 y=150.721 len= fs=13 "y"
```

### T196. A lifeline command after a group start, an else or a newpage steps at its own place (1.2026.8)

A10's *command past a gap or a ref*, for the other edges the message's look-ahead stops at. Measured 2026-11-07 by lane-puml-groupedge on the 1.2026.8 jar (`149874a`, sha256 `5e1ecfa8...c462`), with `-tsvg` through `~/.claude/burl-heavyslot.sh` and the oracle's font set. In `LiveBoxes` (`:103-139, :276-334 @ 149874a`), only a message or a life event has a step. So `getStairs` sets the position to null at a group start, an `else` or a `newpage`, as it does at a gap. And `nextLife` stops the message's look-ahead at anything that is not a life event, a note or a message. The fold attaches an `activate` or `deactivate` after a group start, an `else` or a `newpage` to the message before it, and it is drawn as past a gap: the message's level does not count it, and it steps at its own tile, below the group's header, the `else` line or the page cut.

The probes cover an `activate` after a group start (g01, g02 with the bar running past `end`), of the sender (g12), twice (g09), and in a nested group (g10). A `deactivate` after a group start closes a bar the message opened (g03) or one open before it (g04), at its own tile. After an `else`: an `activate` is g05 and a `deactivate` is g06. A message between the command and its close is g07 and g11, where the close is attached to that message and ends at its arrow. An empty pair draws no bar (g08), as T186's p01 does. Commands after a group's `end` (e01-e04) were drawn this way already, since the fold attaches nothing across an `end`; they are the control. On a newpage (n01-n04, hunt 1238) the command steps at its own tile on page 2, and page 1 carries the piece T144's clip leaves: a rect 1 tall at the page's bottom.

A `destroy` there is not drawn as a command: 1.2026.8 draws no cross, cuts the lifeline at the destroy's own tile and runs any bar on to it (d01-d05, T143's shape past a gap). T199 places that end past a gap or a ref, but not yet past a group edge or a newpage, so here it stays refused by name: "a destroy after a group start or else, on the message before it" and "a destroy after a newpage, on the message before it". An `activate` after that destroy is an error in 1.2026.8 itself (d06, exit 200; quirk 56).

A group now frames a lifeline command as 1.2026.8 does (k1, k2, k3, m7, x1, y1, y7, z1, s1, w1, w2). Each `activate` or `deactivate` line in a group is its own tile, and a `++` on a message is another. That tile reaches from 5 left of the lifeline, at any level above 0, to 5 right of it per level, counting the level just after the line, bars opened before the group included (`LifeEventTile.getMinX` and `getMaxX`, `:143-158 @ 149874a`, read by a blind reader and then measured). The frame clears that reach by 16, and the next column clears it by 25 (`GroupingTile.java:211-214`, `:538-553`, `:617-618`). Master read the level one line later, so a `++` on the next message counted, and less the bars open at the group's start. And it pushed the next column only for messages and notes. So `group g` / `activate A` / `C -> A ++ : m2` / `end` (k1, no message before it) framed A 5 too close, and `A --> Bob ++ : m6` / `group g` / `A -> A : z` / `activate Bob` / `end` (y7) put C 5 too far left. pop25013's d205 and d340, which this rule unlocks, have both shapes. k1, k2, x1 and y7 have no group-edge command and drew wrong on master; k3, m7, y1, z1 and s1 are the group-edge forms.

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
activate B
A -> B : y
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 105 x 218
rect x=13 y=87.774 w=72.63 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.63,44.068 -> 64.63,173.186 dashed w=0.5
-- 
rect x=59.63 y=117.48 w=10 h=55.706
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.08 y=10 w=23.1 h=33.068
text x=60.08 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.08 y=173.186 w=23.1 h=33.068
text x=60.08 y=195.152 len= fs=14 "B"
polygon 52.63,71.774,62.63,75.774,52.63,79.774,56.63,75.774 fill=#181818
line 29,75.774 -> 58.63,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=72.63 h=61.412
text x=28 y=102.671 len= fs=13 "g"
polygon 47.63,137.186,57.63,141.186,47.63,145.186,51.63,141.186 fill=#181818
line 29,141.186 -> 53.63,141.186
text x=36 y=135.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
activate B
end
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 125 x 218
rect x=36.103 y=87.774 w=69.401 h=29.706
-- A
line 21.473,44.068 -> 21.473,173.186 dashed w=0.5
-- B
line 57.103,44.068 -> 57.103,173.186 dashed w=0.5
-- 
rect x=52.103 y=117.48 w=10 h=55.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len= fs=14 "B"
rect x=10 y=173.186 w=22.946 h=33.068
text x=17 y=195.152 len= fs=14 "A"
rect x=45.553 y=173.186 w=23.1 h=33.068
text x=52.553 y=195.152 len= fs=14 "B"
polygon 45.103,71.774,55.103,75.774,45.103,79.774,49.103,75.774 fill=#181818
line 21.473,75.774 -> 51.103,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M36.103,87.774 L89.504,87.774 L89.504,97.48 L79.504,107.48 L36.103,107.48 L36.103,87.774 w=1.5 s=#000
rect x=36.103 y=87.774 w=69.401 h=29.706
text x=51.103 y=102.671 len= fs=13 "g"
polygon 40.103,151.186,50.103,155.186,40.103,159.186,44.103,155.186 fill=#181818
line 21.473,155.186 -> 46.103,155.186
text x=28.473 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
group g
deactivate B
end
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 130 x 218
rect x=41.35 y=87.774 w=69.401 h=29.706
-- A
line 21.473,44.068 -> 21.473,173.186 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,173.186 dashed w=0.5
-- 
rect x=52.35 y=75.774 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=173.186 w=22.946 h=33.068
text x=17 y=195.152 len= fs=14 "A"
rect x=45.8 y=173.186 w=23.1 h=33.068
text x=52.8 y=195.152 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M41.35,87.774 L94.751,87.774 L94.751,97.48 L84.751,107.48 L41.35,107.48 L41.35,87.774 w=1.5 s=#000
rect x=41.35 y=87.774 w=69.401 h=29.706
text x=56.35 y=102.671 len= fs=13 "g"
polygon 45.35,151.186,55.35,155.186,45.35,159.186,49.35,155.186 fill=#181818
line 21.473,155.186 -> 51.35,155.186
text x=28.473 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
activate B
A -> B : x
group g
deactivate B
end
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 130 x 218
rect x=41.35 y=87.774 w=69.401 h=29.706
-- A
line 21.473,44.068 -> 21.473,173.186 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,173.186 dashed w=0.5
-- 
rect x=52.35 y=52.068 w=10 h=65.412
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=173.186 w=22.946 h=33.068
text x=17 y=195.152 len= fs=14 "A"
rect x=45.8 y=173.186 w=23.1 h=33.068
text x=52.8 y=195.152 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M41.35,87.774 L94.751,87.774 L94.751,97.48 L84.751,107.48 L41.35,107.48 L41.35,87.774 w=1.5 s=#000
rect x=41.35 y=87.774 w=69.401 h=29.706
text x=56.35 y=102.671 len= fs=13 "g"
polygon 45.35,151.186,55.35,155.186,45.35,159.186,49.35,155.186 fill=#181818
line 21.473,155.186 -> 51.35,155.186
text x=28.473 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g05.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
A -> B : y
else e
activate B
A -> B : z
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 105 x 270
rect x=13 y=87.774 w=72.11 h=114.1
-- A
line 29,44.068 -> 29,225.874 dashed w=0.5
-- B
line 64.11,44.068 -> 64.11,225.874 dashed w=0.5
-- 
rect x=59.11 y=170.168 w=10 h=55.706
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=52.56 y=10 w=23.1 h=33.068
text x=59.56 y=31.966 len= fs=14 "B"
rect x=17.527 y=225.874 w=22.946 h=33.068
text x=24.527 y=247.84 len= fs=14 "A"
rect x=52.56 y=225.874 w=23.1 h=33.068
text x=59.56 y=247.84 len= fs=14 "B"
polygon 52.11,71.774,62.11,75.774,52.11,79.774,56.11,75.774 fill=#181818
line 29,75.774 -> 58.11,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=72.11 h=114.1
text x=28 y=102.671 len= fs=13 "g"
polygon 52.11,137.186,62.11,141.186,52.11,145.186,56.11,141.186 fill=#181818
line 29,141.186 -> 58.11,141.186
text x=36 y=135.377 len= fs=13 "y"
line 13,150.186 -> 85.11,150.186 dashed s=#000
text x=18 y=163.945 len=14.473 fs=11 "[e]"
polygon 47.11,189.874,57.11,193.874,47.11,197.874,51.11,193.874 fill=#181818
line 29,193.874 -> 53.11,193.874
text x=36 y=188.065 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g06.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
group g
A -> B : y
else e
deactivate B
A -> B : z
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 270
rect x=13 y=87.774 w=69.401 h=114.1
-- A
line 29,44.068 -> 29,225.874 dashed w=0.5
-- B
line 64.877,44.068 -> 64.877,225.874 dashed w=0.5
-- 
rect x=59.877 y=75.774 w=10 h=94.394
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.327 y=10 w=23.1 h=33.068
text x=60.327 y=31.966 len= fs=14 "B"
rect x=17.527 y=225.874 w=22.946 h=33.068
text x=24.527 y=247.84 len= fs=14 "A"
rect x=53.327 y=225.874 w=23.1 h=33.068
text x=60.327 y=247.84 len= fs=14 "B"
polygon 47.877,71.774,57.877,75.774,47.877,79.774,51.877,75.774 fill=#181818
line 29,75.774 -> 53.877,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=69.401 h=114.1
text x=28 y=102.671 len= fs=13 "g"
polygon 47.877,137.186,57.877,141.186,47.877,145.186,51.877,141.186 fill=#181818
line 29,141.186 -> 53.877,141.186
text x=36 y=135.377 len= fs=13 "y"
line 13,150.186 -> 82.401,150.186 dashed s=#000
text x=18 y=163.945 len=14.473 fs=11 "[e]"
polygon 52.877,189.874,62.877,193.874,52.877,197.874,56.877,193.874 fill=#181818
line 29,193.874 -> 58.877,193.874
text x=36 y=188.065 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g07.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
group g
activate B
A -> B : y
deactivate B
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 110 x 218
rect x=13 y=87.774 w=77.877 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.877,44.068 -> 64.877,173.186 dashed w=0.5
-- 
rect x=59.877 y=75.774 w=10 h=97.412
-- 
rect x=64.877 y=117.48 w=10 h=23.706
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.327 y=10 w=23.1 h=33.068
text x=60.327 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.327 y=173.186 w=23.1 h=33.068
text x=60.327 y=195.152 len= fs=14 "B"
polygon 47.877,71.774,57.877,75.774,47.877,79.774,51.877,75.774 fill=#181818
line 29,75.774 -> 53.877,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=77.877 h=61.412
text x=28 y=102.671 len= fs=13 "g"
polygon 52.877,137.186,62.877,141.186,52.877,145.186,56.877,141.186 fill=#181818
line 29,141.186 -> 58.877,141.186
text x=36 y=135.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g08.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
activate B
deactivate B
end
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 122 x 218
rect x=33.496 y=87.774 w=69.401 h=29.706
-- A
line 21.473,44.068 -> 21.473,173.186 dashed w=0.5
-- B
line 54.496,44.068 -> 54.496,173.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=42.946 y=10 w=23.1 h=33.068
text x=49.946 y=31.966 len= fs=14 "B"
rect x=10 y=173.186 w=22.946 h=33.068
text x=17 y=195.152 len= fs=14 "A"
rect x=42.946 y=173.186 w=23.1 h=33.068
text x=49.946 y=195.152 len= fs=14 "B"
polygon 42.496,71.774,52.496,75.774,42.496,79.774,46.496,75.774 fill=#181818
line 21.473,75.774 -> 48.496,75.774
text x=28.473 y=69.965 len= fs=13 "x"
path M33.496,87.774 L86.897,87.774 L86.897,97.48 L76.897,107.48 L33.496,107.48 L33.496,87.774 w=1.5 s=#000
rect x=33.496 y=87.774 w=69.401 h=29.706
text x=48.496 y=102.671 len= fs=13 "g"
polygon 42.496,151.186,52.496,155.186,42.496,159.186,46.496,155.186 fill=#181818
line 21.473,155.186 -> 48.496,155.186
text x=28.473 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g09.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
activate B
activate B
A -> B : y
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 110 x 218
rect x=13 y=87.774 w=77.63 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.63,44.068 -> 64.63,173.186 dashed w=0.5
-- 
rect x=59.63 y=117.48 w=10 h=55.706
-- 
rect x=64.63 y=117.48 w=10 h=55.706
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.08 y=10 w=23.1 h=33.068
text x=60.08 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.08 y=173.186 w=23.1 h=33.068
text x=60.08 y=195.152 len= fs=14 "B"
polygon 52.63,71.774,62.63,75.774,52.63,79.774,56.63,75.774 fill=#181818
line 29,75.774 -> 58.63,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=77.63 h=61.412
text x=28 y=102.671 len= fs=13 "g"
polygon 52.63,137.186,62.63,141.186,52.63,145.186,56.63,141.186 fill=#181818
line 29,141.186 -> 58.63,141.186
text x=36 y=135.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g10.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
group h
activate B
A -> B : y
end
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 149 x 265
rect x=13 y=87.774 w=116.63 h=109.118
rect x=32 y=121.48 w=72.63 h=61.412
-- A
line 48,44.068 -> 48,220.892 dashed w=0.5
-- B
line 83.63,44.068 -> 83.63,220.892 dashed w=0.5
-- 
rect x=78.63 y=151.186 w=10 h=69.706
rect x=36.527 y=10 w=22.946 h=33.068
text x=43.527 y=31.966 len= fs=14 "A"
rect x=72.08 y=10 w=23.1 h=33.068
text x=79.08 y=31.966 len= fs=14 "B"
rect x=36.527 y=220.892 w=22.946 h=33.068
text x=43.527 y=242.858 len= fs=14 "A"
rect x=72.08 y=220.892 w=23.1 h=33.068
text x=79.08 y=242.858 len= fs=14 "B"
polygon 71.63,71.774,81.63,75.774,71.63,79.774,75.63,75.774 fill=#181818
line 48,75.774 -> 77.63,75.774
text x=55 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=116.63 h=109.118
text x=28 y=102.671 len= fs=13 "g"
path M32,121.48 L85.44,121.48 L85.44,131.186 L75.44,141.186 L32,141.186 L32,121.48 w=1.5 s=#000
rect x=32 y=121.48 w=72.63 h=61.412
text x=47 y=136.377 len= fs=13 "h"
polygon 66.63,170.892,76.63,174.892,66.63,178.892,70.63,174.892 fill=#181818
line 48,174.892 -> 72.63,174.892
text x=55 y=169.083 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g11.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
loop l
activate B
A -> B : y
deactivate B
deactivate B
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 148 x 218
rect x=13 y=87.774 w=115.811 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.877,44.068 -> 64.877,173.186 dashed w=0.5
-- 
rect x=59.877 y=75.774 w=10 h=65.412
-- 
rect x=64.877 y=117.48 w=10 h=23.706
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.327 y=10 w=23.1 h=33.068
text x=60.327 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.327 y=173.186 w=23.1 h=33.068
text x=60.327 y=195.152 len= fs=14 "B"
polygon 47.877,71.774,57.877,75.774,47.877,79.774,51.877,75.774 fill=#181818
line 29,75.774 -> 53.877,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L86.704,87.774 L86.704,97.48 L76.704,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=115.811 h=61.412
text x=28 y=102.671 len=28.704 fs=13 "loop"
text x=101.704 y=101.533 len=11.107 fs=11 "[l]"
polygon 52.877,137.186,62.877,141.186,52.877,145.186,56.877,141.186 fill=#181818
line 29,141.186 -> 58.877,141.186
text x=36 y=135.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < g12.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
activate A
A -> B : y
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 103 x 218
rect x=13 y=87.774 w=70.023 h=61.412
-- A
line 34,44.068 -> 34,173.186 dashed w=0.5
-- 
rect x=29 y=117.48 w=10 h=55.706
-- B
line 67.023,44.068 -> 67.023,173.186 dashed w=0.5
rect x=22.527 y=10 w=22.946 h=33.068
text x=29.527 y=31.966 len= fs=14 "A"
rect x=55.473 y=10 w=23.1 h=33.068
text x=62.473 y=31.966 len= fs=14 "B"
rect x=22.527 y=173.186 w=22.946 h=33.068
text x=29.527 y=195.152 len= fs=14 "A"
rect x=55.473 y=173.186 w=23.1 h=33.068
text x=62.473 y=195.152 len= fs=14 "B"
polygon 55.023,71.774,65.023,75.774,55.023,79.774,59.023,75.774 fill=#181818
line 34,75.774 -> 61.023,75.774
text x=41 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=70.023 h=61.412
text x=28 y=102.671 len= fs=13 "g"
polygon 55.023,137.186,65.023,141.186,55.023,145.186,59.023,141.186 fill=#181818
line 39,141.186 -> 61.023,141.186
text x=46 y=135.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
group g
A -> B : x
end
activate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 218
rect x=13 y=56.068 w=69.401 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.63,44.068 -> 64.63,173.186 dashed w=0.5
-- 
rect x=59.63 y=131.48 w=10 h=41.706
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.08 y=10 w=23.1 h=33.068
text x=60.08 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.08 y=173.186 w=23.1 h=33.068
text x=60.08 y=195.152 len= fs=14 "B"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068 w=1.5 s=#000
rect x=13 y=56.068 w=69.401 h=61.412
text x=28 y=70.965 len= fs=13 "g"
polygon 52.63,105.48,62.63,109.48,52.63,113.48,56.63,109.48 fill=#181818
line 29,109.48 -> 58.63,109.48
text x=36 y=103.671 len= fs=13 "x"
polygon 47.63,151.186,57.63,155.186,47.63,159.186,51.63,155.186 fill=#181818
line 29,155.186 -> 53.63,155.186
text x=36 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
group g
A -> B ++ : x
end
deactivate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 105 x 218
rect x=13 y=56.068 w=72.877 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.877,44.068 -> 64.877,173.186 dashed w=0.5
-- 
rect x=59.877 y=109.48 w=10 h=22
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.327 y=10 w=23.1 h=33.068
text x=60.327 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.327 y=173.186 w=23.1 h=33.068
text x=60.327 y=195.152 len= fs=14 "B"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068 w=1.5 s=#000
rect x=13 y=56.068 w=72.877 h=61.412
text x=28 y=70.965 len= fs=13 "g"
polygon 47.877,105.48,57.877,109.48,47.877,113.48,51.877,109.48 fill=#181818
line 29,109.48 -> 53.877,109.48
text x=36 y=103.671 len= fs=13 "x"
polygon 52.877,151.186,62.877,155.186,52.877,159.186,56.877,155.186 fill=#181818
line 29,155.186 -> 58.877,155.186
text x=36 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
group g
A -> B : x
end
activate B
A -> B : y
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 218
rect x=13 y=56.068 w=69.401 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.63,44.068 -> 64.63,173.186 dashed w=0.5
-- 
rect x=59.63 y=131.48 w=10 h=23.706
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.08 y=10 w=23.1 h=33.068
text x=60.08 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.08 y=173.186 w=23.1 h=33.068
text x=60.08 y=195.152 len= fs=14 "B"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068 w=1.5 s=#000
rect x=13 y=56.068 w=69.401 h=61.412
text x=28 y=70.965 len= fs=13 "g"
polygon 52.63,105.48,62.63,109.48,52.63,113.48,56.63,109.48 fill=#181818
line 29,109.48 -> 58.63,109.48
text x=36 y=103.671 len= fs=13 "x"
polygon 47.63,151.186,57.63,155.186,47.63,159.186,51.63,155.186 fill=#181818
line 29,155.186 -> 53.63,155.186
text x=36 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < e04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
group g
end
activate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 102 x 218
rect x=13 y=87.774 w=69.401 h=29.706
-- A
line 24.473,44.068 -> 24.473,173.186 dashed w=0.5
-- B
line 60.103,44.068 -> 60.103,173.186 dashed w=0.5
-- 
rect x=55.103 y=131.48 w=10 h=41.706
rect x=13 y=10 w=22.946 h=33.068
text x=20 y=31.966 len= fs=14 "A"
rect x=48.553 y=10 w=23.1 h=33.068
text x=55.553 y=31.966 len= fs=14 "B"
rect x=13 y=173.186 w=22.946 h=33.068
text x=20 y=195.152 len= fs=14 "A"
rect x=48.553 y=173.186 w=23.1 h=33.068
text x=55.553 y=195.152 len= fs=14 "B"
polygon 48.103,71.774,58.103,75.774,48.103,79.774,52.103,75.774 fill=#181818
line 24.473,75.774 -> 54.103,75.774
text x=31.473 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=69.401 h=29.706
text x=28 y=102.671 len= fs=13 "g"
polygon 43.103,151.186,53.103,155.186,43.103,159.186,47.103,155.186 fill=#181818
line 24.473,155.186 -> 49.103,155.186
text x=31.473 y=149.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant C
group g
activate A
C -> A ++ : m2
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 123 x 186
rect x=13 y=56.068 w=90.591 h=61.412
-- A
line 34,44.068 -> 34,141.48 dashed w=0.5
-- 
rect x=29 y=85.774 w=10 h=55.706
-- 
rect x=34 y=109.48 w=10 h=32
-- C
line 87.591,44.068 -> 87.591,141.48 dashed w=0.5
rect x=22.527 y=10 w=22.946 h=33.068
text x=29.527 y=31.966 len= fs=14 "A"
rect x=76.167 y=10 w=22.848 h=33.068
text x=83.167 y=31.966 len= fs=14 "C"
rect x=22.527 y=141.48 w=22.946 h=33.068
text x=29.527 y=163.446 len= fs=14 "A"
rect x=76.167 y=141.48 w=22.848 h=33.068
text x=83.167 y=163.446 len= fs=14 "C"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068 w=1.5 s=#000
rect x=13 y=56.068 w=90.591 h=61.412
text x=28 y=70.965 len= fs=13 "g"
polygon 55,105.48,45,109.48,55,113.48,51,109.48 fill=#181818
line 49,109.48 -> 86.591,109.48
text x=61 y=103.671 len=19.591 fs=13 "m2"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant C
C -> C : m1
group g
activate A
C -> A ++ : m2
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 148 x 231
rect x=13 y=100.774 w=90.591 h=61.412
-- A
line 34,44.068 -> 34,186.186 dashed w=0.5
-- 
rect x=29 y=130.48 w=10 h=55.706
-- 
rect x=34 y=154.186 w=10 h=32
-- C
line 87.591,44.068 -> 87.591,186.186 dashed w=0.5
rect x=22.527 y=10 w=22.946 h=33.068
text x=29.527 y=31.966 len= fs=14 "A"
rect x=76.167 y=10 w=22.848 h=33.068
text x=83.167 y=31.966 len= fs=14 "C"
rect x=22.527 y=186.186 w=22.946 h=33.068
text x=29.527 y=208.152 len= fs=14 "A"
rect x=76.167 y=186.186 w=22.848 h=33.068
text x=83.167 y=208.152 len= fs=14 "C"
line 87.591,75.774 -> 129.591,75.774
line 129.591,75.774 -> 129.591,88.774
line 88.591,88.774 -> 129.591,88.774
polygon 98.591,84.774,88.591,88.774,98.591,92.774,94.591,88.774 fill=#181818
text x=94.591 y=69.965 len=19.591 fs=13 "m1"
path M13,100.774 L66.401,100.774 L66.401,110.48 L56.401,120.48 L13,120.48 L13,100.774 w=1.5 s=#000
rect x=13 y=100.774 w=90.591 h=61.412
text x=28 y=115.671 len= fs=13 "g"
polygon 55,150.186,45,154.186,55,158.186,51,154.186 fill=#181818
line 49,154.186 -> 86.591,154.186
text x=61 y=148.377 len=19.591 fs=13 "m2"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < k3.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant C
C -> A : m1
|||
group g
activate A
C -> A ++ : m2
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 123 x 243
rect x=13 y=112.774 w=90.591 h=61.412
-- A
line 34,44.068 -> 34,198.186 dashed w=0.5
-- 
rect x=29 y=142.48 w=10 h=55.706
-- 
rect x=34 y=166.186 w=10 h=32
-- C
line 87.591,44.068 -> 87.591,198.186 dashed w=0.5
rect x=22.527 y=10 w=22.946 h=33.068
text x=29.527 y=31.966 len= fs=14 "A"
rect x=76.167 y=10 w=22.848 h=33.068
text x=83.167 y=31.966 len= fs=14 "C"
rect x=22.527 y=198.186 w=22.946 h=33.068
text x=29.527 y=220.152 len= fs=14 "A"
rect x=76.167 y=198.186 w=22.848 h=33.068
text x=83.167 y=220.152 len= fs=14 "C"
polygon 45,71.774,35,75.774,45,79.774,41,75.774 fill=#181818
line 39,75.774 -> 86.591,75.774
text x=51 y=69.965 len=19.591 fs=13 "m1"
path M13,112.774 L66.401,112.774 L66.401,122.48 L56.401,132.48 L13,132.48 L13,112.774 w=1.5 s=#000
rect x=13 y=112.774 w=90.591 h=61.412
text x=28 y=127.671 len= fs=13 "g"
polygon 55,162.186,45,166.186,55,170.186,51,166.186 fill=#181818
line 49,166.186 -> 86.591,166.186
text x=61 y=160.377 len=19.591 fs=13 "m2"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < m7.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant C
C -> A : m1
group g
activate A
C -> A ++ : m2
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 123 x 218
rect x=13 y=87.774 w=90.591 h=61.412
-- A
line 34,44.068 -> 34,173.186 dashed w=0.5
-- 
rect x=29 y=117.48 w=10 h=55.706
-- 
rect x=34 y=141.186 w=10 h=32
-- C
line 87.591,44.068 -> 87.591,173.186 dashed w=0.5
rect x=22.527 y=10 w=22.946 h=33.068
text x=29.527 y=31.966 len= fs=14 "A"
rect x=76.167 y=10 w=22.848 h=33.068
text x=83.167 y=31.966 len= fs=14 "C"
rect x=22.527 y=173.186 w=22.946 h=33.068
text x=29.527 y=195.152 len= fs=14 "A"
rect x=76.167 y=173.186 w=22.848 h=33.068
text x=83.167 y=195.152 len= fs=14 "C"
polygon 45,71.774,35,75.774,45,79.774,41,75.774 fill=#181818
line 39,75.774 -> 86.591,75.774
text x=51 y=69.965 len=19.591 fs=13 "m1"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=90.591 h=61.412
text x=28 y=102.671 len= fs=13 "g"
polygon 55,137.186,45,141.186,55,145.186,51,141.186 fill=#181818
line 49,141.186 -> 86.591,141.186
text x=61 y=135.377 len=19.591 fs=13 "m2"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < x1.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M2 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant Bob
participant C
group g
A --> Bob ++ : m6
group g
A -> A : z
activate Bob
A --> A ++-- : m5
...later...
end
end
...later...
C -> Bob : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 190 x 441
rect x=13 y=56.068 w=150.363 h=241.512
rect x=32 y=121.48 w=106.363 h=162.1
-- A
line 53,44.068 -> 53,240.598 dashed w=0.5
line 53,240.598 -> 53,283.58 dashed w=0.5
-- A
line 53,283.58 -> 53,311.58 dashed w=0.5
line 53,311.58 -> 53,354.562 dashed w=0.5
-- A
line 53,354.562 -> 53,396.268 dashed w=0.5
-- 
rect x=48 y=232.598 w=10 h=13
-- Bob
line 108,44.068 -> 108,240.598 dashed w=0.5
line 108,240.598 -> 108,283.58 dashed w=0.5
-- Bob
line 108,283.58 -> 108,311.58 dashed w=0.5
line 108,311.58 -> 108,354.562 dashed w=0.5
-- Bob
line 108,354.562 -> 108,396.268 dashed w=0.5
-- 
rect x=103 y=109.48 w=10 h=131.118
line 103,109.48 -> 103,240.598
line 113,109.48 -> 113,240.598
line 103,109.48 -> 113,109.48
-- 
rect x=103 y=283.58 w=10 h=28
line 103,283.58 -> 103,311.58
line 113,283.58 -> 113,311.58
-- 
rect x=103 y=354.562 w=10 h=41.706
line 103,354.562 -> 103,396.268
line 113,354.562 -> 113,396.268
line 103,396.268 -> 113,396.268
-- 
rect x=108 y=195.892 w=10 h=44.706
line 108,195.892 -> 108,240.598
line 118,195.892 -> 118,240.598
line 108,195.892 -> 118,195.892
-- 
rect x=108 y=283.58 w=10 h=28
line 108,283.58 -> 108,311.58
line 118,283.58 -> 118,311.58
-- 
rect x=108 y=354.562 w=10 h=41.706
line 108,354.562 -> 108,396.268
line 118,354.562 -> 118,396.268
line 108,396.268 -> 118,396.268
-- C
line 168,44.068 -> 168,240.598 dashed w=0.5
line 168,240.598 -> 168,283.58 dashed w=0.5
-- C
line 168,283.58 -> 168,311.58 dashed w=0.5
line 168,311.58 -> 168,354.562 dashed w=0.5
-- C
line 168,354.562 -> 168,396.268 dashed w=0.5
rect x=41.527 y=10 w=22.946 h=33.068
text x=48.527 y=31.966 len= fs=14 "A"
rect x=87.91 y=10 w=40.18 h=33.068
text x=94.91 y=31.966 len=26.18 fs=14 "Bob"
rect x=156.576 y=10 w=22.848 h=33.068
text x=163.576 y=31.966 len= fs=14 "C"
rect x=41.527 y=396.268 w=22.946 h=33.068
text x=48.527 y=418.234 len= fs=14 "A"
rect x=87.91 y=396.268 w=40.18 h=33.068
text x=94.91 y=418.234 len=26.18 fs=14 "Bob"
rect x=156.576 y=396.268 w=22.848 h=33.068
text x=163.576 y=418.234 len= fs=14 "C"
path M13,56.068 L66.401,56.068 L66.401,65.774 L56.401,75.774 L13,75.774 L13,56.068 w=1.5 s=#000
rect x=13 y=56.068 w=150.363 h=241.512
text x=28 y=70.965 len= fs=13 "g"
polygon 91,105.48,101,109.48,91,113.48,95,109.48 fill=#181818
line 53,109.48 -> 97,109.48 dashed
text x=60 y=103.671 len=19.591 fs=13 "m6"
path M32,121.48 L85.401,121.48 L85.401,131.186 L75.401,141.186 L32,141.186 L32,121.48 w=1.5 s=#000
rect x=32 y=121.48 w=106.363 h=162.1
text x=47 y=136.377 len= fs=13 "g"
line 53,174.892 -> 95,174.892
line 95,174.892 -> 95,187.892
line 54,187.892 -> 95,187.892
polygon 64,183.892,54,187.892,64,191.892,60,187.892 fill=#181818
text x=60 y=169.083 len= fs=13 "z"
line 53,219.598 -> 100,219.598 dashed
line 100,219.598 -> 100,232.598 dashed
line 59,232.598 -> 100,232.598 dashed
polygon 69,228.598,59,232.598,69,236.598,65,232.598 fill=#181818
text x=65 y=213.789 len=19.591 fs=13 "m5"
text x=98.637 y=266.357 len=23.727 fs=11 "later"
text x=98.637 y=337.339 len=23.727 fs=11 "later"
polygon 129,374.268,119,378.268,129,382.268,125,378.268 fill=#181818
line 123,378.268 -> 167,378.268
text x=135 y=372.459 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < y1.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M2 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant Bob
participant C
A --> Bob ++ : m6
group g
activate Bob
A -> A : s
end
C -> Bob : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 142 x 262
rect x=13 y=87.774 w=92 h=74.412
-- A
line 29,44.068 -> 29,217.892 dashed w=0.5
-- Bob
line 79,44.068 -> 79,217.892 dashed w=0.5
-- 
rect x=74 y=75.774 w=10 h=142.118
-- 
rect x=79 y=117.48 w=10 h=100.412
-- C
line 120.514,44.068 -> 120.514,217.892 dashed w=0.5
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=58.91 y=10 w=40.18 h=33.068
text x=65.91 y=31.966 len=26.18 fs=14 "Bob"
rect x=109.09 y=10 w=22.848 h=33.068
text x=116.09 y=31.966 len= fs=14 "C"
rect x=17.527 y=217.892 w=22.946 h=33.068
text x=24.527 y=239.858 len= fs=14 "A"
rect x=58.91 y=217.892 w=40.18 h=33.068
text x=65.91 y=239.858 len=26.18 fs=14 "Bob"
rect x=109.09 y=217.892 w=22.848 h=33.068
text x=116.09 y=239.858 len= fs=14 "C"
polygon 62,71.774,72,75.774,62,79.774,66,75.774 fill=#181818
line 29,75.774 -> 68,75.774 dashed
text x=36 y=69.965 len=19.591 fs=13 "m6"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=92 h=74.412
text x=28 y=102.671 len= fs=13 "g"
line 29,141.186 -> 71,141.186
line 71,141.186 -> 71,154.186
line 30,154.186 -> 71,154.186
polygon 40,150.186,30,154.186,40,158.186,36,154.186 fill=#181818
text x=36 y=135.377 len= fs=13 "s"
polygon 100,195.892,90,199.892,100,203.892,96,199.892 fill=#181818
line 94,199.892 -> 119.514,199.892
text x=106 y=194.083 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < y7.puml   # 1.2026.10 / a00eddaf, through heavyslot, exit 0; re-recorded from 1.2026.10, plan 1354 M2 (2026-11-17)
@startuml
!pragma teoz true
participant A
participant Bob
participant C
A --> Bob ++ : m6
group g
A -> A : z
activate Bob
end
C -> Bob : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 142 x 262
rect x=13 y=87.774 w=92 h=74.412
-- A
line 29,44.068 -> 29,217.892 dashed w=0.5
-- Bob
line 79,44.068 -> 79,217.892 dashed w=0.5
-- 
rect x=74 y=75.774 w=10 h=142.118
-- 
rect x=79 y=162.186 w=10 h=55.706
-- C
line 120.514,44.068 -> 120.514,217.892 dashed w=0.5
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=58.91 y=10 w=40.18 h=33.068
text x=65.91 y=31.966 len=26.18 fs=14 "Bob"
rect x=109.09 y=10 w=22.848 h=33.068
text x=116.09 y=31.966 len= fs=14 "C"
rect x=17.527 y=217.892 w=22.946 h=33.068
text x=24.527 y=239.858 len= fs=14 "A"
rect x=58.91 y=217.892 w=40.18 h=33.068
text x=65.91 y=239.858 len=26.18 fs=14 "Bob"
rect x=109.09 y=217.892 w=22.848 h=33.068
text x=116.09 y=239.858 len= fs=14 "C"
polygon 62,71.774,72,75.774,62,79.774,66,75.774 fill=#181818
line 29,75.774 -> 68,75.774 dashed
text x=36 y=69.965 len=19.591 fs=13 "m6"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=92 h=74.412
text x=28 y=102.671 len= fs=13 "g"
line 29,141.186 -> 71,141.186
line 71,141.186 -> 71,154.186
line 30,154.186 -> 71,154.186
polygon 40,150.186,30,154.186,40,158.186,36,154.186 fill=#181818
text x=36 y=135.377 len= fs=13 "z"
polygon 100,195.892,90,199.892,100,203.892,96,199.892 fill=#181818
line 94,199.892 -> 119.514,199.892
text x=106 y=194.083 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < z1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant Bob
participant C
A --> Bob ++ : m6
group g
activate Bob
C -> C : s
end
C -> Bob : x
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 189 x 262
rect x=49.064 y=87.774 w=120.514 h=74.412
-- A
line 21.473,44.068 -> 21.473,217.892 dashed w=0.5
-- Bob
line 70.064,44.068 -> 70.064,217.892 dashed w=0.5
-- 
rect x=65.064 y=75.774 w=10 h=142.118
-- 
rect x=70.064 y=117.48 w=10 h=100.412
-- C
line 111.578,44.068 -> 111.578,217.892 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=49.974 y=10 w=40.18 h=33.068
text x=56.974 y=31.966 len=26.18 fs=14 "Bob"
rect x=100.154 y=10 w=22.848 h=33.068
text x=107.154 y=31.966 len= fs=14 "C"
rect x=10 y=217.892 w=22.946 h=33.068
text x=17 y=239.858 len= fs=14 "A"
rect x=49.974 y=217.892 w=40.18 h=33.068
text x=56.974 y=239.858 len=26.18 fs=14 "Bob"
rect x=100.154 y=217.892 w=22.848 h=33.068
text x=107.154 y=239.858 len= fs=14 "C"
polygon 53.064,71.774,63.064,75.774,53.064,79.774,57.064,75.774 fill=#181818
line 21.473,75.774 -> 59.064,75.774 dashed
text x=28.473 y=69.965 len=19.591 fs=13 "m6"
path M49.064,87.774 L102.465,87.774 L102.465,97.48 L92.465,107.48 L49.064,107.48 L49.064,87.774 w=1.5 s=#000
rect x=49.064 y=87.774 w=120.514 h=74.412
text x=64.064 y=102.671 len= fs=13 "g"
line 111.578,141.186 -> 153.578,141.186
line 153.578,141.186 -> 153.578,154.186
line 112.578,154.186 -> 153.578,154.186
polygon 122.578,150.186,112.578,154.186,122.578,158.186,118.578,154.186 fill=#181818
text x=118.578 y=135.377 len= fs=13 "s"
polygon 91.064,195.892,81.064,199.892,91.064,203.892,87.064,199.892 fill=#181818
line 85.064,199.892 -> 110.578,199.892
text x=97.064 y=194.083 len= fs=13 "x"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < s1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant Bob
A --> Bob ++ : m6
alt x
A -> Bob : y
else z
activate Bob
A --> A ++-- : m5
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 139 x 283
rect x=13 y=87.774 w=106.647 h=127.1
-- A
line 34,44.068 -> 34,238.874 dashed w=0.5
-- 
rect x=29 y=206.874 w=10 h=13
-- Bob
line 89,44.068 -> 89,238.874 dashed w=0.5
-- 
rect x=84 y=75.774 w=10 h=163.1
-- 
rect x=89 y=170.168 w=10 h=68.706
rect x=22.527 y=10 w=22.946 h=33.068
text x=29.527 y=31.966 len= fs=14 "A"
rect x=68.91 y=10 w=40.18 h=33.068
text x=75.91 y=31.966 len=26.18 fs=14 "Bob"
rect x=22.527 y=238.874 w=22.946 h=33.068
text x=29.527 y=260.84 len= fs=14 "A"
rect x=68.91 y=238.874 w=40.18 h=33.068
text x=75.91 y=260.84 len=26.18 fs=14 "Bob"
polygon 72,71.774,82,75.774,72,79.774,76,75.774 fill=#181818
line 34,75.774 -> 78,75.774 dashed
text x=41 y=69.965 len=19.591 fs=13 "m6"
path M13,87.774 L74.559,87.774 L74.559,97.48 L64.559,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=106.647 h=127.1
text x=28 y=102.671 len=16.559 fs=13 "alt"
text x=89.559 y=101.533 len=14.088 fs=11 "[x]"
polygon 72,137.186,82,141.186,72,145.186,76,141.186 fill=#181818
line 34,141.186 -> 78,141.186
text x=41 y=135.377 len= fs=13 "y"
line 13,150.186 -> 119.647,150.186 dashed s=#000
text x=18 y=163.945 len=13.439 fs=11 "[z]"
line 34,193.874 -> 81,193.874 dashed
line 81,193.874 -> 81,206.874 dashed
line 40,206.874 -> 81,206.874 dashed
polygon 50,202.874,40,206.874,50,210.874,46,206.874 fill=#181818
text x=46 y=188.065 len=19.591 fs=13 "m5"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < w1.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
group g
deactivate B
A -> B ++ : y
end
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 105 x 218
rect x=13 y=87.774 w=72.877 h=61.412
-- A
line 29,44.068 -> 29,173.186 dashed w=0.5
-- B
line 64.877,44.068 -> 64.877,173.186 dashed w=0.5
-- 
rect x=59.877 y=75.774 w=10 h=41.706
-- 
rect x=59.877 y=141.186 w=10 h=32
rect x=17.527 y=10 w=22.946 h=33.068
text x=24.527 y=31.966 len= fs=14 "A"
rect x=53.327 y=10 w=23.1 h=33.068
text x=60.327 y=31.966 len= fs=14 "B"
rect x=17.527 y=173.186 w=22.946 h=33.068
text x=24.527 y=195.152 len= fs=14 "A"
rect x=53.327 y=173.186 w=23.1 h=33.068
text x=60.327 y=195.152 len= fs=14 "B"
polygon 47.877,71.774,57.877,75.774,47.877,79.774,51.877,75.774 fill=#181818
line 29,75.774 -> 53.877,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=72.877 h=61.412
text x=28 y=102.671 len= fs=13 "g"
polygon 47.877,137.186,57.877,141.186,47.877,145.186,51.877,141.186 fill=#181818
line 29,141.186 -> 53.877,141.186
text x=36 y=135.377 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < w2.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0
@startuml
!pragma teoz true
participant B
participant A
B -> A ++ : x
group g
deactivate A
B -> A ++ : y
end
A -> B : z
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 105 x 249
rect x=13 y=87.774 w=72.877 h=61.412
-- B
line 29,44.068 -> 29,204.892 dashed w=0.5
-- A
line 64.877,44.068 -> 64.877,204.892 dashed w=0.5
-- 
rect x=59.877 y=75.774 w=10 h=41.706
-- 
rect x=59.877 y=141.186 w=10 h=63.706
rect x=17.45 y=10 w=23.1 h=33.068
text x=24.45 y=31.966 len= fs=14 "B"
rect x=53.404 y=10 w=22.946 h=33.068
text x=60.404 y=31.966 len= fs=14 "A"
rect x=17.45 y=204.892 w=23.1 h=33.068
text x=24.45 y=226.858 len= fs=14 "B"
rect x=53.404 y=204.892 w=22.946 h=33.068
text x=60.404 y=226.858 len= fs=14 "A"
polygon 47.877,71.774,57.877,75.774,47.877,79.774,51.877,75.774 fill=#181818
line 29,75.774 -> 53.877,75.774
text x=36 y=69.965 len= fs=13 "x"
path M13,87.774 L66.401,87.774 L66.401,97.48 L56.401,107.48 L13,107.48 L13,87.774 w=1.5 s=#000
rect x=13 y=87.774 w=72.877 h=61.412
text x=28 y=102.671 len= fs=13 "g"
polygon 47.877,137.186,57.877,141.186,47.877,145.186,51.877,141.186 fill=#181818
line 29,141.186 -> 53.877,141.186
text x=36 y=135.377 len= fs=13 "y"
polygon 40,182.892,30,186.892,40,190.892,36,186.892 fill=#181818
line 34,186.892 -> 58.877,186.892
text x=46 y=181.083 len= fs=13 "z"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 1 of 2 (n01.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B --++ : x
newpage
activate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 149
-- A
line 21.473,44.068 -> 21.473,105.774 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,105.774 dashed w=0.5
-- 
rect x=52.35 y=75.774 w=10 h=30
-- 
rect x=57.35 y=104.774 w=10 h=1
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=104.774 w=22.946 h=33.068
text x=17 y=126.74 len= fs=14 "A"
rect x=45.8 y=104.774 w=23.1 h=33.068
text x=52.8 y=126.74 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 10,93.774 -> 68.9,93.774 dashed w=0.5
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n01.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 2 of 2 (n01_001.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B --++ : x
newpage
activate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,106.774 dashed w=0.5
-- 
rect x=52.35 y=44.068 w=10 h=62.706
-- 
rect x=57.35 y=65.068 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=45.8 y=106.774 w=23.1 h=33.068
text x=52.8 y=128.74 len= fs=14 "B"
line 10,54.068 -> 68.9,54.068 dashed w=0.5
polygon 45.35,84.774,55.35,88.774,45.35,92.774,49.35,88.774 fill=#181818
line 21.473,88.774 -> 51.35,88.774
text x=28.473 y=82.965 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 1 of 2 (n02.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
newpage
activate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 149
-- A
line 21.473,44.068 -> 21.473,105.774 dashed w=0.5
-- B
line 57.103,44.068 -> 57.103,105.774 dashed w=0.5
-- 
rect x=52.103 y=104.774 w=10 h=1
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len= fs=14 "B"
rect x=10 y=104.774 w=22.946 h=33.068
text x=17 y=126.74 len= fs=14 "A"
rect x=45.553 y=104.774 w=23.1 h=33.068
text x=52.553 y=126.74 len= fs=14 "B"
polygon 45.103,71.774,55.103,75.774,45.103,79.774,49.103,75.774 fill=#181818
line 21.473,75.774 -> 51.103,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 10,93.774 -> 68.653,93.774 dashed w=0.5
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n02.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 2 of 2 (n02_001.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
newpage
activate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 57.103,44.068 -> 57.103,106.774 dashed w=0.5
-- 
rect x=52.103 y=65.068 w=10 h=41.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=45.553 y=106.774 w=23.1 h=33.068
text x=52.553 y=128.74 len= fs=14 "B"
line 10,54.068 -> 68.653,54.068 dashed w=0.5
polygon 40.103,84.774,50.103,88.774,40.103,92.774,44.103,88.774 fill=#181818
line 21.473,88.774 -> 46.103,88.774
text x=28.473 y=82.965 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 1 of 2 (n03.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
newpage
deactivate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 149
-- A
line 21.473,44.068 -> 21.473,105.774 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,105.774 dashed w=0.5
-- 
rect x=52.35 y=75.774 w=10 h=29
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=104.774 w=22.946 h=33.068
text x=17 y=126.74 len= fs=14 "A"
rect x=45.8 y=104.774 w=23.1 h=33.068
text x=52.8 y=126.74 len= fs=14 "B"
polygon 40.35,71.774,50.35,75.774,40.35,79.774,44.35,75.774 fill=#181818
line 21.473,75.774 -> 46.35,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 10,93.774 -> 68.9,93.774 dashed w=0.5
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n03.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 2 of 2 (n03_001.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : x
newpage
deactivate B
A -> B : y
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 57.35,44.068 -> 57.35,106.774 dashed w=0.5
-- 
rect x=52.35 y=44.068 w=10 h=21
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.8 y=10 w=23.1 h=33.068
text x=52.8 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=45.8 y=106.774 w=23.1 h=33.068
text x=52.8 y=128.74 len= fs=14 "B"
line 10,54.068 -> 68.9,54.068 dashed w=0.5
polygon 45.35,84.774,55.35,88.774,45.35,92.774,49.35,88.774 fill=#181818
line 21.473,88.774 -> 51.35,88.774
text x=28.473 y=82.965 len= fs=13 "y"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 1 of 2 (n04.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
newpage
activate B
A -> B : y
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 149
-- A
line 21.473,44.068 -> 21.473,105.774 dashed w=0.5
-- B
line 57.103,44.068 -> 57.103,105.774 dashed w=0.5
-- 
rect x=52.103 y=104.774 w=10 h=1
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len= fs=14 "B"
rect x=10 y=104.774 w=22.946 h=33.068
text x=17 y=126.74 len= fs=14 "A"
rect x=45.553 y=104.774 w=23.1 h=33.068
text x=52.553 y=126.74 len= fs=14 "B"
polygon 45.103,71.774,55.103,75.774,45.103,79.774,49.103,75.774 fill=#181818
line 21.473,75.774 -> 51.103,75.774
text x=28.473 y=69.965 len= fs=13 "x"
line 10,93.774 -> 68.653,93.774 dashed w=0.5
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -o out n04.puml   # 1.2026.8 / 149874a, through heavyslot, exit 0, page 2 of 2 (n04_001.svg)
@startuml
!pragma teoz true
participant A
participant B
A -> B : x
newpage
activate B
A -> B : y
deactivate B
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 79 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 57.103,44.068 -> 57.103,106.774 dashed w=0.5
-- 
rect x=52.103 y=65.068 w=10 h=23.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=45.553 y=10 w=23.1 h=33.068
text x=52.553 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=45.553 y=106.774 w=23.1 h=33.068
text x=52.553 y=128.74 len= fs=14 "B"
line 10,54.068 -> 68.653,54.068 dashed w=0.5
polygon 40.103,84.774,50.103,88.774,40.103,92.774,44.103,88.774 fill=#181818
line 21.473,88.774 -> 46.103,88.774
text x=28.473 y=82.965 len= fs=13 "y"
```

### T198. An hnote or an rnote beside a self-message draws as a folded note (1.2026.8)

Measured 2026-11-07 on the 1.2026.8 jar (`149874a`) by lane-puml-selfnote: the 8 sources of the 25,013-source population that the shard refused as "an hnote or rnote against a self-message" (burl-3a's n005, n006, n009, n010, n027, n028, n031 and n032), and 14 probe shapes, each written as `note`, `hnote` and `rnote`: a rightward and a leftward self-message, a note on each side, with and without a label, a two-line note, a block, an inline colour, at a bar, in a group, wide, bold, under `noteBackgroundColor`, under `MinClassWidth` 50 and 100, and under `defaultTextAlignment center`. All exit 0, and in every one the hnote's and the rnote's SVG is the `note`'s byte for byte, once `plantuml-src` is dropped: no hexagon, no rectangle, the fold drawn and the folded note's padding. `CommunicationTileSelfNoteLeft` and `CommunicationTileSelfNoteRight` ask for `ComponentType.NOTE` (`:102`) whatever is written, where a note beside any other message reads its own style (`CommunicationTileNoteLeft.java:106`, `NoteTile.getNoteComponentType`). So n005 is n001 of T166, n027 is n023, and n010 and n032 are the folded notes on a leftward loop. Under `MinClassWidth 100` the hnote's box is 121 wide, 100 + 21, as only a folded note's is (t198a).

The shape is the folded one, and the paints are still the written kind's. The tile hands the note's own style to the component (`noteOnMessage.getUsedStyles()`, `:102`; the hnote's signature, `NoteStyle.java:66-71`), so a skinparam keyed to the kind reaches the folded outline and its text. Measured by burl-support-3 on the jar, 2026-11-07 (d01-d12): `hnoteBackgroundColor #FF0000` fills both paths red; `rnoteBackgroundColor` does the same for an rnote; `hnoteBorderColor #0000FF` strokes them blue; `hnoteFontColor #FF00FF` colours the text; `hnoteBorderStyle dashed` dashes them 7,7 and `rnoteBorderStyle dotted` 1,1; `hnoteBorderThickness 3` strokes them 3 wide; and with both `noteBackgroundColor #00FF00` and `hnoteBackgroundColor #FF0000` the hnote is red. An `hnote…` key leaves a `note` beside a self-message as it was (c2).

Under `skinparam RoundCorner` the jar bends that folded outline into arcs, as for any note (rc-hnote), which the shard does not draw, so it stays refused, "skinparam RoundCorner with a note". So do `rnoteRoundCorner 10` and `hnoteRoundCorner 10` on their own kind (d06, e01), which are refused naming the key and its value; at 0 the note is the plain one (c1). An hnote or rnote above or below a self-message is not this rule: it is still refused with any message's ("an hnote or rnote above or below a message").

Shown through T192's reducer:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n005.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : self
hnote left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 151
-- A
line 49.034,44.068 -> 49.034,106.774 dashed w=0.5
-- B
line 99.034,44.068 -> 99.034,106.774 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=87.484 y=10 w=23.1 h=33.068
text x=94.484 y=31.966 len= fs=14 "B"
rect x=37.561 y=106.774 w=22.946 h=33.068
text x=44.561 y=128.74 len= fs=14 "A"
rect x=87.484 y=106.774 w=23.1 h=33.068
text x=94.484 y=128.74 len= fs=14 "B"
line 49.034,75.774 -> 91.034,75.774
line 91.034,75.774 -> 91.034,88.774
line 50.034,88.774 -> 91.034,88.774
polygon 60.034,84.774,50.034,88.774,60.034,92.774,56.034,88.774 fill=#181818
text x=56.034 y=69.965 len=21.385 fs=13 "self"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n010.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B <- B : left self
rnote left : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 130 x 151
-- A
line 49.034,44.068 -> 49.034,106.774 dashed w=0.5
-- B
line 107.65,44.068 -> 107.65,106.774 dashed w=0.5
rect x=37.561 y=10 w=22.946 h=33.068
text x=44.561 y=31.966 len= fs=14 "A"
rect x=96.1 y=10 w=23.1 h=33.068
text x=103.1 y=31.966 len= fs=14 "B"
rect x=37.561 y=106.774 w=22.946 h=33.068
text x=44.561 y=128.74 len= fs=14 "A"
rect x=96.1 y=106.774 w=23.1 h=33.068
text x=103.1 y=128.74 len= fs=14 "B"
line 65.65,75.774 -> 106.65,75.774
line 65.65,75.774 -> 65.65,88.774
line 65.65,88.774 -> 105.65,88.774
polygon 95.65,84.774,105.65,88.774,95.65,92.774,99.65,88.774 fill=#181818
text x=56.034 y=69.965 len=44.616 fs=13 "left self"
path M15,57.068 L15,84.068 L44,84.068 L44,67.068 L34,57.068 L15,57.068 w=0.5
path M34,57.068 L34,67.068 L44,67.068 L34,57.068 w=0.5
text x=21 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n027.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
A -> A : self
hnote right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 121 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 71.473,44.068 -> 71.473,106.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=59.923 y=10 w=23.1 h=33.068
text x=66.923 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=59.923 y=106.774 w=23.1 h=33.068
text x=66.923 y=128.74 len= fs=14 "B"
line 21.473,75.774 -> 63.473,75.774
line 63.473,75.774 -> 63.473,88.774
line 22.473,88.774 -> 63.473,88.774
polygon 32.473,84.774,22.473,88.774,32.473,92.774,28.473,88.774 fill=#181818
text x=28.473 y=69.965 len=21.385 fs=13 "self"
path M76.473,57.068 L76.473,84.068 L105.473,84.068 L105.473,67.068 L95.473,57.068 L76.473,57.068 w=0.5
path M95.473,57.068 L95.473,67.068 L105.473,67.068 L95.473,57.068 w=0.5
text x=82.473 y=75.965 len= fs=13 "n"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < n032.puml   # 1.2026.8 / 149874a, run directly, exit 0
@startuml
!pragma teoz true
participant A
participant B
B <- B : left self
rnote right : n
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 130 x 151
-- A
line 21.473,44.068 -> 21.473,106.774 dashed w=0.5
-- B
line 80.089,44.068 -> 80.089,106.774 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=68.539 y=10 w=23.1 h=33.068
text x=75.539 y=31.966 len= fs=14 "B"
rect x=10 y=106.774 w=22.946 h=33.068
text x=17 y=128.74 len= fs=14 "A"
rect x=68.539 y=106.774 w=23.1 h=33.068
text x=75.539 y=128.74 len= fs=14 "B"
line 38.089,75.774 -> 79.089,75.774
line 38.089,75.774 -> 38.089,88.774
line 38.089,88.774 -> 78.089,88.774
polygon 68.089,84.774,78.089,88.774,68.089,92.774,72.089,88.774 fill=#181818
text x=28.473 y=69.965 len=44.616 fs=13 "left self"
path M85.089,57.068 L85.089,84.068 L114.089,84.068 L114.089,67.068 L104.089,57.068 L85.089,57.068 w=0.5
path M104.089,57.068 L104.089,67.068 L114.089,67.068 L104.089,57.068 w=0.5
text x=91.089 y=75.965 len= fs=13 "n"
```

Re-recorded from 1.2026.10, plan 1354 M3 (2026-11-17, burl-pumlm3): t198a was re-run on the 1.2026.10 jar (`a00eddaf`) through the flake's `plantuml-oracle-picture-1-2026-10` and reduced by this transcript's reducer, which reproduces the 1.2026.8 lines byte for byte from a 1.2026.8 run. Only the four participant names move: under `MinClassWidth 100`, 1.2026.10 centres each one in its head (`A` from x 17 to 62.527, `B` from 141 to 186.45; upstream 54cbdd6e). The hnote is unchanged.

```
$ java -jar plantuml-1.2026.10.jar -tsvg -pipe < t198a.puml   # 1.2026.10 / a00eddaf, through the flake's plantuml-oracle-picture-1-2026-10, exit 0
@startuml
!pragma teoz true
skinparam MinClassWidth 100
participant A
participant B
A -> A : self
hnote right : x\nlonger line
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 259 x 162
-- A
line 67,44.068 -> 67,117.48 dashed w=0.5
-- B
line 191,44.068 -> 191,117.48 dashed w=0.5
rect x=10 y=10 w=114 h=33.068
text x=62.527 y=31.966 len= fs=14 "A"
rect x=134 y=10 w=114 h=33.068
text x=186.45 y=31.966 len= fs=14 "B"
rect x=10 y=117.48 w=114 h=33.068
text x=62.527 y=139.446 len= fs=14 "A"
rect x=134 y=117.48 w=114 h=33.068
text x=186.45 y=139.446 len= fs=14 "B"
line 67,75.774 -> 109,75.774
line 109,75.774 -> 109,88.774
line 68,88.774 -> 109,88.774
polygon 78,84.774,68,88.774,78,92.774,74,88.774 fill=#181818
text x=74 y=69.965 len=21.385 fs=13 "self"
path M122,57.068 L122,102.068 L243,102.068 L243,67.068 L233,57.068 L122,57.068 w=0.5
path M233,57.068 L233,67.068 L243,67.068 L233,57.068 w=0.5
text x=128 y=75.965 len= fs=13 "x"
text x=128 y=93.671 len=65.403 fs=13 "longer line"
```

### T199. A bar open at a hidden destroy ends at the destroy line (1.2026.8)

Probes p01-p14, q01-q13 and r01-r03 on the 1.2026.8 jar (`149874a`, through the flake's `plantuml-oracle-picture`), 2026-11-07 (lane-puml-destroybar), each `participant A` / `participant B` and the body shown, all exit 0. They lift the two refusals T143 and T183 left at a bar: "a destroy after a ||| gap, at an activation bar" and "a destroy after a ref or a merged note, at an activation bar".

T183 read b1-b3 as a bar running on to the foot of the body. It does not: it ends at the destroy line's own place, the y where the destroyed participant's lifeline is cut (§8.11, `goDestroy`). In b1 the bar ends at 132.824, where B's lifeline stops, while A's lifeline and the footboxes start at 142.824. The two coincide only when nothing below reaches further. This is `getStairs`' rule for an event past a gap or a ref (A10, T186): the walk's position is null there, so the destroy steps at its own tile, and with no cross (`isNextEventADestroy`, T183) nothing else marks it.

Measured, each bar as y and height, no cross in any:

| Body | B's bar(s) | B's lifeline cut |
|---|---|---|
| `activate B` / `A -> B : x` / `ref over A, B : r` / `destroy B` / `A -> A : after` (p01) | 52.068, 80.756 | 132.824; A's runs to 187.53 |
| `A -> B ++ : x` / `\|\|\|` / `destroy B` (p02; T143's x8) | 75.774, 33 | 108.774 |
| `A -> B ++ : x` / `\|\|45\|\|` / `destroy B` (p03) | 75.774, 53 | 128.774 |
| `activate B` / `A -> B ++ : x` / `ref over A, B : r` / `destroy B` (p04) | 52.068, 90.756 (outer); 75.774, 57.05 (inner) | 132.824; the foot 142.824 |
| `A -> B ++ : x` / two `ref over A` / `destroy B` / `A -> A : y` (p10) | 75.774, 106.1 | 181.874 |
| `activate B` / `A -> B ++ : x` / `\|\|\|` / `destroy B` / `A -> A : y` (p12) | 52.068, 111.412 (outer); 75.774, 33 (inner) | 108.774; the foot 163.48 |
| `B -> B ++ : x` / `\|\|\|` / `destroy B` (p09) | 88.774, 33, from the return leg | 121.774 |
| `A -> B ++ : m` / `\|\|\|` / `deactivate B` / `destroy B` (r01) | 75.774, 38 | |

With two bars open only the innermost ends at the destroy line, and the outer runs on to the body's foot, as any bar left open does. The same holds with a message after (p05), a `return` after (p06), another participant's `activate` (p13) or `destroy` (p14) after, a coloured bar (q06), three bars deep (q04), a second `destroy B` (q12), and after a gap then a `deactivate`, with an initial bar or a ref (r02, r03). Every one draws EQ by svgcmp against the jar, and so do b1-b3 (q01-q03). The controls drew EQ before and still do: a `deactivate` before or after the ref (q07, q08), and a destroy with nothing between (q09, q10).

A `deactivate` of the same participant in the destroy's run of life-event lines ends both bars 5 below the cut, as a close crowded at its own step does (A10, T186): `A -> B ++ : m` / `A -> B ++ : m2` / `ref over A : r` / `deactivate B` / `destroy B` draws 75.774, 93.756 and 107.48, 62.05 (burl-support's dc2; c2a, c3 and c3d the same): both end at 169.53, and B's lifeline is cut at 164.53. Another participant's `deactivate` (c2o), or a message or a gap between the two lines (c2x, c2y), leaves the destroy's bar at the cut.

Refused by name: a destroy hidden this way on a self-message of the destroyed participant that does not open the bar (`activate B` / `B -> B : s` / a gap, a ref or a merged note / `destroy B`; burl-support's mself, mself2, mself3, aself, aself2): "a self-message by the destroyed participant before a hidden destroy". 1.2026.8 keeps the loop's return leg on the open bar, while the shard's leg depth counts the destroy and brings the leg back to the lifeline (mself: the jar's leg at the bar edge's 68.54, the shard's at the lifeline's 62.54). burl-support reads this as the jar's look-ahead never reaching the destroy; no Java read has checked that. The same holds on a `return` that answers such a loop, when a bar is still open below it (s2, q1, q3). The bar counts as open at the message, less any `deactivate` attached to it: a `deactivate` after the gap still leaves it open there and is refused (s8, d1), and one attached to the loop closes it and is drawn (d7, d4). It is drawn too when the loop opens the bar itself (`B -> B ++ : s`: self_gap, self_ref, d3), with no bar (d2, q4), and on a `return` to another participant (q5).

Refused by name too: another participant's destroy in the destroy's run of life-event lines, when that run also holds a `deactivate` ("another participant's destroy in a hidden destroy's run, with a deactivate"; burl-support's r10, r11, o3, o4). In r11 (`A -> B ++` twice, a ref, `deactivate B`, `destroy C`, `destroy B`) 1.2026.8 ends both of B's bars at 164.53, the top of C's free-destroy row, 18 above B's cut at 182.53. In r10 B's outer bar runs on to the foot (255.942). No rule here places those ends. The name also refuses o1 and o2, which the jar draws as the shard would. Without the `deactivate` it is drawn (o6, o7, o11, o12), and so is another participant's `activate` there (o9).

Still refused, under other names: a merged note or a note between, on a message whose `++` opens the bar (p07, p08: "a destroy after a note, on a message that opens its bar", T143's n1), and a group start, an else or a newpage between ("a destroy after a group start or else, on the message before it" and "a destroy after a newpage, on the message before it", T196). There 1.2026.8 does the same thing, the destroy stepping at its own tile (T196 d01-d05), and it stays on plan 318's Backlog.

### T200. An ArrowColor written between messages colours the arrows after it (1.2026.8)

Probes on the 1.2026.8 jar (sha256 `5e1ecfa8…c462`, `149874a`), 2026-11-07 (lane-puml-c4rel), all exit 0. Each was run as `java -jar plantuml.jar -tsvg -pipe` under the lock's JRE (openjdk-21.0.12+8), the oracle's fonts and `C.UTF-8`, through `~/.claude/burl-heavyslot.sh`. They answer two questions. The first is plan 318's Backlog line *C4's `Rel` writes a late `arrowColor`*, which was the first refusal of 9 of pop25013's 11 C4 sources. The second is burl-3a's `act/n55/hunt__338`, which writes `skinparam sequence { ArrowColor red }` between messages.

**Each arrow takes the last `ArrowColor` written before its own line.** An arrow before the key keeps the colour written before it (`#181818` by default). A message, a return, a self-message, a found or lost message, a parallel (`&`) member, and an arrow inside a group all take the colour written before their own line. Each end's mark takes the same colour: a head's fill and stroke, a cross's two strokes (width 2) and a circle's stroke (width 1.5, its fill staying `#000`). Every spelling reaches the same setting: `arrowColor`, `sequenceArrowColor`, `skinparam sequence { ArrowColor }` and `skinparam arrow { Color }`. An inline `-[#c]->` beats it, for that message alone (t200-p7). Writing the key again changes the arrows after the second write, and writing `#181818` goes back to the default (arrowcolour-rewritten, -late-back-to-default). Under `monochrome reverse` each colour is reversed as written. `transparent` strokes the arrows after it `none`. `ArrowStyle` and `ArrowThickness` written before every message stay whole-diagram. The message's label, its activation bar and the lifelines keep their own colours. A key in a local `!include` counts at its place in the expanded text. With `A -> B : one`, then `!include inc.puml` (which writes `skinparam arrowColor red`), then `A -> B : two`, the arrows are `#181818` and `#F00`. With an include that writes red, then `A -> B : inside`, then blue, the three arrows are `#181818`, `#F00` and `#00F` (file mode, `-tsvg -o`).

**The mechanism, read at `149874a` (not traced) by a blind Sonnet subagent, which was given only the repros and their colours.** `SkinParam.setParam` (`SkinParam.java:227-234`) converts the key to a style and calls `muteStyle` (:164-167). `StyleBuilder.muteStyle` (`StyleBuilder.java:86-104`) returns a new builder and leaves the old one unchanged. `CommandArrow.java:401`, `CommandReturn.java:129` and `CommandExoArrowAny.java:136` each hand the new message `getCurrentStyleBuilder()`, which is the builder as of that line. The message keeps it in a final field (`AbstractMessage.java:88,94`). The colour is read from that field (`AbstractMessage.getUsedStyles` :67-73, then `AbstractComponent.java:101-107`), and an inline colour overrides `LineColor` there. `SkinParam.cleanForKeySlow` (:285-302) rewrites `sequencearrow` to `arrow`, so every spelling above is the one key `arrowcolor`.

**What the shard does.** `Paints#arrow` reads `ArrowColor` as written before the arrow's own element (`Skin#colour(before:)`), and `SkinPosition.honours("arrowcolor")`, so a late one is drawn rather than refused. A late `ArrowThickness`, `ArrowStyle` or `ArrowFontColor` stays refused by notefill's rule, and so does a stereotype-qualified `arrow<<x>>Color`, by its own name. The C4 sources weren't refused for a late key. A `skinparam x { }` block's lines were numbered by their place in the expansion: C4's `skinparam arrow {` read as line 63 of the 6-line c4-min. A message from the source's line 5 then came first, so the key read as late. Block lines are now numbered by the source line that made them, as every other expanded line already was, so C4's block counts as its `!include`'s line 2. svg-judge reads every probe below and arrowcolour-* EQ on the shard, and REF before this change.

Shown through 08's reducer, plus, on lines, polygons, paths and ellipses, ` w=` a stroke width other than 1 and ` s=` a stroke colour other than #181818, and ` fill=` on polygons and ellipses:

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t200-p2.puml   # 1.2026.8 / 149874a, exit 0
@startuml
A -> B : one
skinparam arrowColor red
A -> B : two
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 91 x 170
-- A
line 21.473,44.068 -> 21.473,125.48 dashed w=0.5
-- B
line 68.704,44.068 -> 68.704,125.48 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=57.154 y=10 w=23.1 h=33.068
text x=64.154 y=31.966 len= fs=14 "B"
rect x=10 y=125.48 w=22.946 h=33.068
text x=17 y=147.446 len= fs=14 "A"
rect x=57.154 y=125.48 w=23.1 h=33.068
text x=64.154 y=147.446 len= fs=14 "B"
polygon 56.704,71.774,66.704,75.774,56.704,79.774,60.704,75.774 fill=#181818
line 21.473,75.774 -> 62.704,75.774
text x=28.473 y=69.965 len=23.231 fs=13 "one"
polygon 56.704,103.48,66.704,107.48,56.704,111.48,60.704,107.48 s=#F00 fill=#F00
line 21.473,107.48 -> 62.704,107.48 s=#F00
text x=28.473 y=101.671 len=22.776 fs=13 "two"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t200-p6.puml   # 1.2026.8 / 149874a, exit 0
@startuml
A -> B ++ : one
skinparam sequenceArrowColor red
return r
A ->x B : lost
A ->o B
A <-> B : both
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 96 x 247
-- A
line 21.473,44.068 -> 21.473,202.892 dashed w=0.5
-- B
line 74.06,44.068 -> 74.06,202.892 dashed w=0.5
-- 
rect x=69.06 y=75.774 w=10 h=31.706
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=62.51 y=10 w=23.1 h=33.068
text x=69.51 y=31.966 len= fs=14 "B"
rect x=10 y=202.892 w=22.946 h=33.068
text x=17 y=224.858 len= fs=14 "A"
rect x=62.51 y=202.892 w=23.1 h=33.068
text x=69.51 y=224.858 len= fs=14 "B"
polygon 57.06,71.774,67.06,75.774,57.06,79.774,61.06,75.774 fill=#181818
line 21.473,75.774 -> 63.06,75.774
text x=28.473 y=69.965 len=23.231 fs=13 "one"
polygon 32.473,103.48,22.473,107.48,32.473,111.48,28.473,107.48 s=#F00 fill=#F00
line 26.473,107.48 -> 68.06,107.48 dashed s=#F00
text x=38.473 y=101.671 len= fs=13 "r"
line 56.06,134.186 -> 66.06,144.186 w=2 s=#F00
line 56.06,144.186 -> 66.06,134.186 w=2 s=#F00
line 21.473,139.186 -> 61.06,139.186 s=#F00
text x=28.473 y=133.377 len=22.139 fs=13 "lost"
ellipse cx=73.56 cy=152.436 rx=4 ry=4 w=1.5 s=#F00 fill=#000
polygon 56.56,149.186,66.56,153.186,56.56,157.186,60.56,153.186 s=#F00 fill=#F00
line 21.473,153.186 -> 62.56,153.186 s=#F00
polygon 32.473,180.892,22.473,184.892,32.473,188.892,28.473,184.892 s=#F00 fill=#F00
polygon 62.06,180.892,72.06,184.892,62.06,188.892,66.06,184.892 s=#F00 fill=#F00
line 26.473,184.892 -> 68.06,184.892 s=#F00
text x=38.473 y=179.083 len=28.587 fs=13 "both"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t200-p7.puml   # 1.2026.8 / 149874a, exit 0
@startuml
A -> B : one
skinparam arrowColor red
A -[#green]> B : two
A -> B : three
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 100 x 202
-- A
line 21.473,44.068 -> 21.473,157.186 dashed w=0.5
-- B
line 78.233,44.068 -> 78.233,157.186 dashed w=0.5
rect x=10 y=10 w=22.946 h=33.068
text x=17 y=31.966 len= fs=14 "A"
rect x=66.683 y=10 w=23.1 h=33.068
text x=73.683 y=31.966 len= fs=14 "B"
rect x=10 y=157.186 w=22.946 h=33.068
text x=17 y=179.152 len= fs=14 "A"
rect x=66.683 y=157.186 w=23.1 h=33.068
text x=73.683 y=179.152 len= fs=14 "B"
polygon 66.233,71.774,76.233,75.774,66.233,79.774,70.233,75.774 fill=#181818
line 21.473,75.774 -> 72.233,75.774
text x=28.473 y=69.965 len=23.231 fs=13 "one"
polygon 66.233,103.48,76.233,107.48,66.233,111.48,70.233,107.48 s=#008000 fill=#008000
line 21.473,107.48 -> 72.233,107.48 s=#008000
text x=28.473 y=101.671 len=22.776 fs=13 "two"
polygon 66.233,135.186,76.233,139.186,66.233,143.186,70.233,139.186 s=#F00 fill=#F00
line 21.473,139.186 -> 72.233,139.186 s=#F00
text x=28.473 y=133.377 len=32.76 fs=13 "three"
```

```
$ java -jar plantuml-1.2026.8.jar -tsvg -pipe < t200-r1.puml   # 1.2026.8 / 149874a, exit 0
@startuml
skinparam arrowColor red
skinparam arrowThickness 2
A ->o B : circle
A ->x B : cross
A -> A : self
A ->x A : selfx
[o-> A : found
A ->] : lost
A -> B ++ : call
return r
A ->> B : async
A --> B : dotted
skinparam arrowColor blue
A -> B : last
@enduml
--- geometry (08 Reducer + stroke width, fill, and a stroke colour other than #181818)
SVG 157 x 481
-- A
line 70.4,44.068 -> 70.4,436.834 dashed w=0.5
-- B
line 134.973,44.068 -> 134.973,436.834 dashed w=0.5
-- 
rect x=129.973 y=292.01 w=10 h=31.706
rect x=58.927 y=10 w=22.946 h=33.068
text x=65.927 y=31.966 len= fs=14 "A"
rect x=123.423 y=10 w=23.1 h=33.068
text x=130.423 y=31.966 len= fs=14 "B"
rect x=58.927 y=436.834 w=22.946 h=33.068
text x=65.927 y=458.8 len= fs=14 "A"
rect x=123.423 y=436.834 w=23.1 h=33.068
text x=130.423 y=458.8 len= fs=14 "B"
ellipse cx=134.473 cy=75.024 rx=4 ry=4 w=1.5 s=#F00 fill=#000
polygon 117.473,71.774,127.473,75.774,117.473,79.774,121.473,75.774 s=#F00 fill=#F00
line 70.4,75.774 -> 123.473,75.774 w=2 s=#F00
text x=77.4 y=69.965 len=31.889 fs=13 "circle"
line 116.973,102.48 -> 126.973,112.48 w=2 s=#F00
line 116.973,112.48 -> 126.973,102.48 w=2 s=#F00
line 70.4,107.48 -> 121.973,107.48 w=2 s=#F00
text x=77.4 y=101.671 len=31.928 fs=13 "cross"
line 70.4,139.186 -> 112.4,139.186 w=2 s=#F00
line 112.4,139.186 -> 112.4,152.186 w=2 s=#F00
line 71.4,152.186 -> 112.4,152.186 w=2 s=#F00
polygon 81.4,148.186,71.4,152.186,81.4,156.186,77.4,152.186 s=#F00 fill=#F00
text x=77.4 y=133.377 len=21.385 fs=13 "self"
line 70.4,183.892 -> 112.4,183.892 w=2 s=#F00
line 112.4,183.892 -> 112.4,196.892 w=2 s=#F00
line 83.4,196.892 -> 112.4,196.892 w=2 s=#F00
line 76.4,191.892 -> 86.4,201.892 w=2 s=#F00
line 76.4,201.892 -> 86.4,191.892 w=2 s=#F00
text x=77.4 y=178.083 len=28.262 fs=13 "selfx"
ellipse cx=15.5 cy=227.848 rx=4 ry=4 w=1.5 s=#F00 fill=#000
polygon 58.4,224.598,68.4,228.598,58.4,232.598,62.4,228.598 s=#F00 fill=#F00
line 20,228.598 -> 64.4,228.598 w=2 s=#F00
text x=23 y=222.789 len=36.4 fs=13 "found"
polygon 134.523,256.304,144.523,260.304,134.523,264.304,138.523,260.304 s=#F00 fill=#F00
line 70.4,260.304 -> 140.523,260.304 w=2 s=#F00
text x=77.4 y=254.495 len=22.139 fs=13 "lost"
polygon 117.973,288.01,127.973,292.01,117.973,296.01,121.973,292.01 s=#F00 fill=#F00
line 70.4,292.01 -> 123.973,292.01 w=2 s=#F00
text x=77.4 y=286.201 len=20.241 fs=13 "call"
polygon 81.4,319.716,71.4,323.716,81.4,327.716,77.4,323.716 s=#F00 fill=#F00
line 75.4,323.716 -> 128.973,323.716 dashed w=2 s=#F00
text x=87.4 y=317.907 len= fs=13 "r"
line 132.973,355.422 -> 122.973,351.422 w=2 s=#F00
line 132.973,355.422 -> 122.973,359.422 w=2 s=#F00
line 70.4,355.422 -> 133.973,355.422 w=2 s=#F00
text x=77.4 y=349.613 len=34.424 fs=13 "async"
polygon 122.973,383.128,132.973,387.128,122.973,391.128,126.973,387.128 s=#F00 fill=#F00
line 70.4,387.128 -> 128.973,387.128 dashed w=2 s=#F00
text x=77.4 y=381.319 len=40.573 fs=13 "dotted"
polygon 122.973,414.834,132.973,418.834,122.973,422.834,126.973,418.834 s=#00F fill=#00F
line 70.4,418.834 -> 128.973,418.834 w=2 s=#00F
text x=77.4 y=413.025 len=21.567 fs=13 "last"
```

## Where burl differs

`CONFORMANCE.md`'s table has one row that touches layout; it is copied
first, then extended.

| The question | The oracle | burl | Why |
|---|---|---|---|
| Colour, anywhere | Drawn | **Drawn as the oracle draws it**: its default theme, and colour skinparams once a slice draws them; until then a colour is refused by name, never ignored (2026-10-04, plan 318: Paul's rulings H and "Match PlantUML, as a rule"; was "read, recorded, ignored") | The shard is a standalone replacement for the Java (plan 193, 2026-10-04); burl's own theme is the later burl phase |
| Which engine | 1.2026.3: classic unless `!pragma teoz true`; 1.2026.8 and `87fe16c0`: teoz always (§8.0, T1) | teoz, always | The engine of current PlantUML; a declarative model (§8.0 point 5) |
| `!pragma teoz true` | Selects teoz (1.2026.3), no-op (1.2026.8) | **Recorded as a `Pragma` (07, "pragma teoz is recorded as a no-op"); the renderer lays it out as the engine it always is, and refuses any other pragma by name** (2026-10-04, plan 318 slice 1; was "refused as `Unsupported`") | Agrees with the oracle's picture: teoz either way |
| Pixel constants and fonts | 13/14/11 pt SansSerif, the values of §8.15 | **The oracle's**: §8.15's constants, and text measured from width tables generated from the oracle's own Noto Sans and Hack, exact at the oracle's four decimals on the strings recorded in `spec/render_metrics_spec.cr`; in general a width or a position agrees to three decimals and can differ in the fourth (`lines here`: 59.748 against 59.7481; 853 lines over 175 random diagrams; cause not found, 2026-10-05) (2026-10-04, plan 318 decision E and "Match PlantUML"; was "burl's font measure and its own constants") | The shard reproduces the Java's picture; `src/plantuml/render/metrics.cr` |
| Glyph sizes for actor, boundary, control, entity, database, queue | PlantUML's drawings (§8.2) | **PlantUML's glyphs, drawn as the oracle draws them** (2026-10-05, plan 318 slice 6; was "burl's glyphs, whose sizes enter A3") | "Match PlantUML" |
| Drawn note size | Truncated to integers (`ComponentRoseNote.java:107-109`) | **Truncated too** (the tile stays exact) | *Turned to the oracle 2026-10-05, plan 318 slice 4:* the coordinator's call within Paul's ruling G, since it is what the oracle draws (T26: 29 by 27). Until then burl drew the exact size, reasoning that truncation is an artefact of the drawing code, not layout |
| A note wider than the room beside its lifeline | Overlaps the neighbouring column; the canvas grows on that side (§8.8, T28, T29) | **Overlaps, as the oracle does** | *Turned to the oracle 2026-10-05, plan 318 slice 4:* Paul ruled "Overlap, like PlantUML", then "Match PlantUML, as a rule". The `@differs` scenario `A wide note pushes the next column clear of itself` is retired. Until then this row PROPOSED that the overflow join the column spacing, `B_{i+1} ≥ D_i + marginAfter_i + 10 + marginBefore_{i+1}`, because a note over another lifeline is unreadable and the oracle's own code records the margin and loses it to an ordering accident (`LivingSpace.java:301-340`) |
| `A -> B ++` then directly `destroy B` | Draws neither the bar nor the cross (T50) | The same: neither | **Matches the oracle since 2026-10-04** (Paul: "Match PlantUML, as a rule"; plan 318 slice 3). This row used to draw the cross, as a destroy the source asked for |
| The column after a group | 1.2026.3: the frame may overlap it; 1.2026.8: pushed 9 clear (T41) | 1.2026.8 | Follows the `CONFORMANCE.md` oracle |
| `else` row height | 1.2026.3: 12 taller than 1.2026.8 (T37) | 1.2026.8 | Same |
| A destroyed participant's lifeline | 1.2026.3: to the footbox; 1.2026.8: stops at the destroy (T49) | 1.2026.8 | Same |
| `newpage`, `ref over`, `note across`, `&` | Laid out (§8.10, T46, T59, §8.8, T58) | Refused by the parser when this was written (`Unsupported`); the layout here is recorded for when they are admitted. *2026-10-04:* `newpage` is admitted (a `Newpage` element), so its pages are slice 5's to draw. *2026-10-04, lane-puml-ref:* `ref over` is admitted too (a `Ref` element, Paul: "Read and draw it", 05 D11); `note across` (`NotePosition::Across`, 05 D15) and `&` on groups and notes (05 D3, D18) were already parsed when this row was last edited, so this row was stale for them. All four are laid out as the oracle lays them out, under Paul's "Match PlantUML, as a rule": `ref`, `note across` and `&` in plan 318's slice 4, `newpage` in slice 5 | A refused construct is named, never drawn wrong (`CONFORMANCE.md`, *What it refuses*) |
| `&` on a message | Laid out (T58) | **Drawn as the oracle draws it**: every member's arrow on the largest member contact, the row that contact plus the largest part below; members whose column spans overlap, and a self or edge member, refused by name until their x rule is measured (2026-10-05, plan 318 slice 2; was "refused by the parser") | "Match PlantUML" |
| `skinparam ParticipantPadding` | Ignored by teoz, with a warning banner drawn on the canvas (T55) | **Drawn, banner and all**, as 1.2026.8 draws it (Paul, 2026-10-15: "Draw the banner, matching 1.2026.8"; plan 318, lane-puml-pre; 07 T138). Was refused by name until the banner was drawn (2026-10-05, slice 2), and before that "Ignored, no banner". `padding` draws the same banner and is drawn at 0 only; its geometry is backlog | "Match PlantUML": the banner is part of the oracle's picture, and drawing without it would be a different picture, not a refusal |

### `CONFORMANCE.md`'s nine layout rows

The "not yet" rows `CONFORMANCE.md` calls layout questions, and where
this document answers each:

| `CONFORMANCE.md` row | answered by |
|---|---|
| A participant's display name is not an addressable id | §8.2: a second column (T61) |
| A message may cross a `box` boundary | §8.12: laid out as any other message (T56 `u03`) |
| `create X` before a message draws the participant at that point | §8.11: head at the creating row's top, lifeline from there (T48) |
| Activation nests, and an unbalanced `deactivate` is an error | §8.7 A9/A10 (T16-T20); unbalanced: accepted and clamped when attached to a message, exit 200 before any message (T63) |
| `note over X, Y` spans the columns between X and Y | §8.8 A12: from `B_X` to `D_Y` at least, centred between the lifelines (T27) |
| An unclosed group is not an error to the oracle | §8.9: closed at the end of the diagram (T42) |
| Groups nest | §8.9 A15: 19 inside on the left, 25 on the right (T39) |
| The number a given message actually gets | Area 06; the only layout consequence is a wider label (T57) |
| What each layout skinparam does to geometry | §8.4 (`maxMessageSize` T52, `sequenceMessageAlign` T53, `responseMessageBelowArrow` T54), §8.12 (`BoxPadding` T56), T55 (`ParticipantPadding`: nothing); the rest of `Skinparam::LAYOUT` is an open question |

## Open questions

1. **The cited Java is newer than both oracles.** `87fe16c0` is from
   2026-09-25; 1.2026.8 from 2026-09-05. The teoz code between them is
   under heavy refactoring (the `YGauge` chain, the frame-clearance
   constraints of `GroupingTile.java:374-666` citing issues #2788-#2883).
   Every place the two releases disagree was checked against the Java
   and the Java sides with 1.2026.8; but a behaviour added after
   1.2026.8 would be in the Java and in no transcript. *Settles it:* a
   build of `87fe16c0` (`gradle jar`) run over the probe directory.
2. **The six 1.2026.3-vs-1.2026.8 divergences** (T13's footbox glyph
   y, T37 else, T41 group clearance, T46 newpage, T49/T50 destroyed
   lifeline, T56 box canvas width) were each seen on one or two
   probes. The rule for each is read off the 1.2026.8 output and the
   Java, not off a varied series. *Settles it:* a series per divergence
   varying one quantity, under 1.2026.8.
3. **The rest of `Skinparam::LAYOUT`** -- `wrapWidth`,
   `sequenceBoxPadding`, `lifelineStrategy`, `sequenceReferenceAlign`,
   `defaultFontSize`, `defaultFontName`, `padding`, `style`,
   `sequenceArrowThickness`, `sequenceParticipant` -- is UNMEASURED
   here. `defaultFontSize` and `defaultFontName` act only through the
   text measure; the others need a probe each.
4. **Note wrapping.** A note's text wraps at its style's `MaximumWidth`
   (`ComponentRoseNote.java:67`, `style.wrapWidth()`); whether
   `maxMessageSize` or `wrapWidth` reaches it is UNMEASURED.
5. **Arrow decorations' widths** (`x` 12, `o` 8, §8.3) are read from the
   Java only; no transcript varies them.
6. **The classic engine** is characterised only by T1 and T62, nine
   probes. If burl ever needs to match a 1.2026.3-era picture, the
   classic model is not written down here.
7. **`!pragma teoz true` in burl.** The parser refuses it, which makes
   every diagram that was written for teoz under an older PlantUML
   unrenderable in burl, although burl draws exactly that engine. Area
   07 should decide whether `teoz true` is accepted as a no-op.
8. **`&` parallel layout in x** (`PlayingSpace.java:173-270`) was read
   and not measured beyond T58, because the parser does not read `&`.
9. **Which font `lineHeight` means.** The oracle's line heights (17.706
   at 13 pt, 19.068 at 14, 14.982 at 11) are the JVM's SansSerif ascent
   plus descent on this host. burl's measure will differ; every formula
   here takes `lh` as an input, so nothing depends on these values, but
   an `@oracle` scenario's pixel numbers do.
