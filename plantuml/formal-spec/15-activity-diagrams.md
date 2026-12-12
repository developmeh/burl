# 15. Activity diagrams (new syntax): a straight line of actions, if, loops, switch, fork, an action's stereogroup, the condition skinparams, partition, notes, and detach and kill

Source: PlantUML `1.2026.10 / a00eddaf`, the picture oracle `picture-oracle.pin` names, run in file mode with `-tsvg` under the nix oracle's wrapper, offline (`unshare -rn`), through `~/.claude/burl-heavyslot.sh`. The Java is read at `a00eddaf` of plantuml/plantuml. Measured 2026-12-05 by burl-puml for plan 2220's first slice, N1+N2, against master `6f9e72f30`. The corpus and census are plan 2220's `activityplan-census-2026-12-05.tar.gz` (plantuml.burl note 34).

**Scope.** The new activity syntax that `ActivityDiagramFactory3` reads:
- `:action;` boxes, on one line or several, with creole;
- the list forms `- action` and `* action`;
- `start`, `stop` and `end`;
- `link #colour` before an action;
- `if`, `elseif`, `else` and `endif`;
- `->label;` before an instruction;
- `while` … `endwhile`, `repeat` … `repeat while`, and `backward:` in either (plan 2220 N3, added 2026-12-05).
- `switch` … `case` … `endswitch` (plan 2220 N4, added 2026-12-06).
- the deprecated colour prefix `#c:` before an action, `if`, `elseif`, `while`, `repeat` or `switch`, read and drawn as 1.2026.10 does: uncoloured, under a warning banner (plan 2220 N5, added 2026-12-06).
- `fork` … `fork again` … `end fork` or `end merge`, with an `{label}` on `end fork` (plan 2220 N6, added 2026-12-06).
- an action's stereogroup: `:X; <<#c>>`, `<<FontColor:c;BackGroundColor:c;>>` and the box styles `<<input>>`, `<<output>>`, `<<procedure>>`, `<<load>>`, `<<save>>`, `<<continuous>>` and `<<task>>` (plan 2220 N7, added 2026-12-06).
- `skinparam conditionStyle` and `skinparam ConditionEndStyle` (plan 2220 N8, added 2026-12-06).
- `partition` … `}` (plan 2220 N9, added 2026-12-06).
- a note on an action or on a repeat's `backward` action (plan 2220 N10a, added 2026-12-06).
- block creole in a note (separators and bullets) and a note before a partition's first instruction (plan 2220 N10b, added 2026-12-06).
- `detach` and `kill` after an action (plan 2220 N8 detach/kill, added 2026-12-12).

Everything else an activity diagram may hold is refused by name (S9); plan 2220 slices it. The old syntax (`(*) -->`) is plan 2220's slice O.

**One engine, no Graphviz.** The jar lays a new-syntax diagram out with its own engine, ftile. No source in the corpus ran dot (plan 2220). gtile is compiled off (`activitydiagram3/gtile/Gtile.java:47`).

## Grammar

```
G1  activity = a block whose first line the sequence parse refuses is
               refused at its dispatch's catch-all and is new-syntax
               activity (a line G2 reads, or one S9 names), with no
               participant and no message before that line ;
G2  line     = [ PREFIX ] ":" TEXT ";" [ GROUP ]     (one line, or ":" … ";" over several)
             | ( "-" | "*" ) " " TEXT      (an action, the list forms)
             | "start" | "stop" | "end"
             | "link" " " COLOUR
             | [ PREFIX ":" ] "if" "(" COND ")" [ "is" | "equals" "(" TEST ")" ] "then" [ "(" LABEL ")" ] [ STEREO ]
             | [ PREFIX ":" ] [ "(" LABEL ")" ] "elseif" "(" COND ")" [ "is" "(" TEST ")" ] "then" [ "(" LABEL ")" ] [ STEREO ]
             | "else" [ "(" LABEL ")" ]
             | "endif"
             | [ PREFIX ":" ] "switch" "(" COND ")" [ STEREO ]
             | "case" "(" LABEL ")"
             | "endswitch"
             | [ PREFIX ":" ] "while" "(" COND ")" …   (S11)
             | [ PREFIX ":" ] "repeat" [ ":" TEXT ";" ] (S12)
             | "fork" [ ";" ] | "fork" "again" [ ";" ]
             | ( "end" "fork" | "fork" "end" | "end" "merge" ) [ "{" TEXT "}" ] [ ";" ]   (S15)
             | "skinparam" ( "conditionStyle" | "ConditionEndStyle" ) VALUE   (S17; any other skinparam is S9's)
             | "partition" [ COLOUR ] NAME [ COLOUR ] [ STEREO ] [ "{" ] | "}"   (S18)
             | [ "floating" ] "note" [ "left" | "right" ] ( ":" TEXT | NEWLINE TEXT… NEWLINE "end" "note" )   (S19)
             | ( "detach" | "kill" ) [ ";" ]   (S22) ;
PREFIX       = "#" WORD [ "-" | "\\" | "|" | "/" ] WORD   (`ColorParser.COLOR_REGEXP`: two word characters at least)
GROUP        = "<<" ( "#" COLOUR | PROPS | STYLE ) ">>"   (S16; `Stereogroup`)
```

**G1. The hand-off.** The jar tries factories in the order sequence, class, legacy activity, description, state, then the new activity factory, and the first that accepts every line wins (`PSystemBuilder.java:131-136 @ a00eddaf`). So the new syntax is tried last. A source is handed over when the first line the shard's sequence parser refuses was refused at its catch-all and is new-syntax activity (a line G2 reads, or one S9 names: `while (`, `fork`, `|lane|`, `#colour:` and the like), unless a participant or a message comes before that line. It is the first refused line, not any: a class body's `- private` member has the list form's shape, and a class diagram's first refusal is its `class` or `hide` line (the control, 2026-12-05: class-diagram-27 and the jar's HideShow004_Test, which an earlier rule took). A sequence diagram with one stray activity line therefore stays a sequence diagram and is refused by name: Paul's quirk 2 ruling of 2026-10-12 (CONFORMANCE.md, *Refused permanently*), as the class port does.

## The page

**S1. The box.** `:text;` draws a rect with `rx="12.5" ry="12.5"` (RoundCorner 25), fill `#F1F1F1`, stroke `#181818` 0.5 (`skin/plantuml.skin:366-371`, `FtileBox.java:170-176`). It is as wide as its widest line plus 20, and as tall as its lines plus 20. Its text is creole at 12, in `#000`, starting 10 in from the box's left and top, each line at the left (measured: web-beta-01, g01-g08).

**S2. Start, stop and end.** All three are centred on the flow's line.
- `start` is a filled `#222` circle of radius 10, stroked `#222` 1 (`CircleStart.java:52`).
- `stop` is a circle of radius 11, unfilled and stroked `#222` 1, with a filled one of radius 6 inside (`FtileCircleStop.java:55`).
- `end` is a circle of radius 10, stroked `#222` 1.5, with an X of two lines, stroked 2.5, from the centre ± 6.187 (`FtileCircleEndCross.java:61, 110`; web-beta-06).

**S3. Between two tiles.** The jar adds 35 below the upper tile (`FtileFactoryDelegatorAssembly.java:58`). Then it joins the upper tile's out point to the lower tile's in point with a `<line>` and a `<polygon>` arrowhead. The arrowhead's points, about its tip, are (−4, −10), (0, 0), (4, −10) and (0, −6) (`ArrowsRegular.java:43-61`), filled and stroked `#181818` 1. `link #c` before an action draws that one arrow in `#c` (web-beta-44).

**S4. Compression.** After layout the jar compresses the drawing, first in x and then in y, and recentres it (`ActivityDiagram3.java:203-213`).
- For each axis it records the interval every drawn shape covers (`SlotFinder`). It counts rects, ellipses, paths, polygons and text. It never counts a `<line>`, and skips a polygon whose own compression mode is that axis (a horizontal worm's arrowhead is ON_X, `Worm.java:160, 168`).
- The gaps between the covered intervals are each shrunk by 5 at both ends, and a gap of 10 or less is dropped (`SlotSet.smaller(5.0)`).
- What is left of each gap is removed (`CompressionTransform`).
- A rect keeps its corners at the transformed coordinates. A line's two ends are transformed. Every other shape keeps its shape and moves to its transformed position (`UGraphicCompressOnXorY`).
- So two boxes 35 apart, joined by an arrow whose 10-high head sits on the lower box, leave a gap of 25. It is shrunk to 15 and removed, and the boxes end 20 apart (web-beta-01, web-beta-02).

**S5. The page.** The extent is every drawn shape as `LimitFinder` counts it (`klimt/drawable/LimitFinder.java:151-222`):
- a rect from (x − 1, y − 1) to (x + w − 1, y + h − 1);
- an ellipse from (x, y) to (x + w − 1, y + h − 1);
- a polygon's bounds, widened by 10 left and right (`HACK_X_FOR_POLYGON`), so an arrowhead counts as 28 wide;
- a line's two ends;
- a text from its baseline less its height plus 1.5, as wide as it is measured.

The drawing moves so the extent's corner is at (15, 15), which is the jar's 5 (`Recentred.java:58`) plus the document margin of 10. Each side of the page is `(int)(extent + 36)`. That is the extent enlarged by 15 (`Recentred.java:63`), the margin of 10 on each side, and 1. Measured: g01-g10, and web-beta-01 to -06 and -44.

**S6. The order.** The page draws every tile's shapes first, in the order the tiles were assembled, then every connection. A tile's inner connections come before the connection that joins it to the next tile (web-beta-05, web-beta-07).

## if

**S7. `if` with one or two branches.** The condition is drawn in a hexagon, read at a00eddaf and measured on web-beta-07, -08, -09 and -63 and the jar's `*if*_stereo` sources (`FtileDiamondInside`, `Hexagon`).
- The text is creole at 11, and the hexagon is the text's size, at least 24 by 24, plus 24 wide. Its points are (12, 0), (W − 12, 0), (W, H/2), (W − 12, H), (12, H), (0, H/2), (12, 0).
- The text is centred in it.
- A branch label is creole at 11. West labels end at the left vertex, east labels start at the right vertex, and both have their bottoms at mid-height. A south label starts 4 right of the middle, just under the hexagon.
- `then (yes)` is the first branch's label, and `else (no)` the other's. `is (v)` and `equals (v)` make `v` the label, and the word itself is never drawn (`CommandIf4`).
- `<<#c>>` after `then` fills the hexagon and the merge diamond with `#c`.

The jar picks one of two forms (`ConditionalBuilder.create`). Call a branch **E** when it is empty or a lone `stop` or `end`.
- **Down**, when exactly one branch is E (`FtileIfDown`).
  - The other branch, at least 30 wide and 10 more each side, goes straight down under the hexagon, its label to the south.
  - The E branch's label goes east. Its connection runs from the hexagon's right vertex out to 12 past it, or past the down branch's right edge if that is further. It then runs down to the merge diamond's right vertex, with a head at its end pointing left and one more halfway down the descent.
  - The tile is the hexagon, the branch and the diamond, plus 36, plus the larger of 12 and the south label's height. It is 12 wider than they are. The branch is centred in the space between the hexagon and the diamond.
  - When the E branch is a lone stop, the stop stands to the right of the hexagon, an arrow points right into it, and there is no diamond.
  - An invisible 5 by 12 reserves room just above the end of the connection round the side. It counts for the compression and the page.
- **With links**, otherwise (`FtileIfWithLinks`).
  - Both branches, each at least 30 wide and 10 more each side, sit side by side 10 under the hexagon. The space between their lines is at least the hexagon's width plus 20.
  - Each branch is joined from the hexagon's left or right vertex: across, then down into it. Its way out runs down, then across into the 24 by 24 merge diamond's left or right vertex, with a head pointing in. An empty branch gets no head on the way in, and a down head on its first descent.
  - The tile is 16 taller than the hexagon, the branches and the diamond, or 10 taller when only one branch has a way out. Then there is no diamond, and that branch's path runs down and across to the middle with no head.
  - Room is added beside the hexagon for a west or east label wider than the space there.

**S8. `if` with an `elseif`** (`FtileIfLongHorizontal`; web-beta-10, the jar's `elseif_*stereo`).
- Each branch's hexagon sits over its branch, at least 30 wide. Each hexagon is as tall as its own label below it, and is moved down to line up with the tallest, with 20 more under it.
- Any label written before an `elseif` goes west of its hexagon and widens its column. The else's label goes east of the last hexagon.
- The columns sit 25 down and 20 apart. The else's branch comes last, centred in the height.
- The tile is as tall as the tallest column, or the else's branch plus half the hexagons' height, plus the larger of 100 and the tallest hexagon.
- The connections are drawn in this order:
  - each hexagon down into its branch, then that branch down to the bottom;
  - each hexagon's right vertex to the next one's left vertex, with a right head;
  - the way in, from the middle of the top, across and down into the first hexagon;
  - the last hexagon's right vertex, across and down into the else's branch;
  - the else's branch down to the bottom, then across to the middle when no `then` branch has a way out;
  - a line across the bottom, from the middle to the furthest way out, with no head.
- There is no merge diamond.

**How connections join** (`UGraphicForSnake`, `Snake.merge`, `Worm`). Every connection is held until the shapes are drawn.
- A new connection joins the first held one that it meets end to start, either way round, unless either side never merges. The bottom line of S8 never merges (`MergeStrategy.max` takes the more restrictive).
- A joined path keeps the later connection's head, and drops zero-length and same-direction joints.
- When drawn, a path loses its end head where a mergeable path that is not purely horizontal starts.
- A path is drawn one `<line>` per segment, then its head.

## Loops (plan 2220 N3)

Measured on 1.2026.10 on web-beta-16, -17, -20, -21, -22 and -65 and the jar's `repeat_stereo` and `while_stereo`, and read at a00eddaf. Neither loop wraps its body: no margin and no 30 minimum.

**S10. `->label;`.** It labels the arrow into the next instruction (`CommandArrow3`, `FtileFactoryDelegatorAssembly`).
- The gap grows from 35 by the label's height.
- The label is creole at 11, 4 right of the arrow and centred on it vertically (`Snake.getTextBlockPosition`).
- A labelled connection never merges into another.
- The tile widens to the label's right edge when it runs past.

**S11. `while (c) is (in) <<#c>>` … `endwhile (out)`** (`FtileWhile`).
- The hexagon has `in` below it, right of its middle (its north label), and `out` west of it. `<<#c>>` fills the hexagon.
- The body hangs under it, centred between the hexagon and the bottom, and the tile is 48 taller than the two.
- The tile is 36 wider. Its line is 24 right of the pair's.
- The way back runs down 12 below the body, across to the tile's right edge, up, and left into the hexagon's east vertex. It has a head at its end and one halfway up the rise. An invisible 5 by 12 sits under the body's way out when the back path has a label.
- The way out leaves the hexagon's west vertex, runs left to 12 from the tile's left, then down to the bottom. That path never takes a FULL merge. A second path runs across the bottom to the tile's line, with no head.
- A `stop` or `end` written straight after `endwhile` is drawn left of the loop, the way out leads down into it, and the loop has no way out (`OutSpecial`; web-beta-20).
- `backward:x;` adds a box at the tile's right edge, centred in the height. The tile widens by it. The way back runs up into the box, then out of its top, up and across into the hexagon.

**S12. `repeat :R; <<#c>>` … `repeat while (c) is (yes) not (no)`** (`FtileRepeat`).
- The loop starts at a 24 by 24 diamond, or at the action `repeat :R;` names. `<<#c>>` fills that and the end hexagon.
- The body sits between the start and the hexagon of `c`. `yes` is east of the hexagon and `no` south of it.
- The tile is 24 wider than the widest of the three and 96 taller than all three.
- The way back runs from the hexagon's east vertex to 12 inside the tile's right edge, up to the start's middle, and left into the start's east side. It has a head pointing left at its end and one halfway up.
- `repeatwhile (c)` is the same line. `backward:x;` puts its box at the right edge, and the way back runs through it.

## switch (plan 2220 N4)

Measured on 1.2026.10 on web-beta-12, the jar's `switch_stereo` and two probes (a case that stops; four cases under a wide condition), and read at a00eddaf.

**S13. `switch (c) <<#c>>` … `case (label)` … `endswitch`** (`FtileFactoryDelegatorSwitch.createWithLinks`, `FtileSwitchWithManyLinks`).
- The condition's hexagon is S7's, with no side labels. The end hexagon is 24 by 24 and empty. `<<#c>>` fills both.
- Each case is its body, with its label's height above it and as wide as the label reaches right of its way in (`FtileDecorateInLabel`). The cases stand 20 apart. They are 100 taller than the tallest.
- Below the hexagon is the tallest case label (at least 10) plus 10, and half the hexagon more when the hexagon is wider than the cases between the first and the last. Then the first and last cases stand out under its ends (`BIG_DIAMOND`); otherwise hexagon, cases and end hexagon stack, centred (`SMALL_DIAMOND`). 10 more sits below the cases.
- The first and last cases are reached from the hexagon's west and east vertices, across and down. A middle case is reached straight down if it is more than 10 clear of the hexagon, otherwise from its bottom, jogging a third of the way down. Each case's label sits beside its arrow, at the arrow's left: below the hexagon for the first and last, halfway down less 5 for the others.
- The first and last cases that go on join the end hexagon at its west or east vertex, or its top when under it. A middle case goes straight down when clear of the hexagon, otherwise jogs halfway. A case that stops joins nothing, and when none goes on there is no end hexagon.
- A label is measured with its blanks (`case ( condition A )`), and the compression and the page count them, though the SVG writes the text trimmed.
- A switch of one case (`FtileSwitchWithOneLink`), an instruction before the first case, and a switch with no case are refused.

## The colour prefix (plan 2220 N5)

Measured on 1.2026.10 on the 18 sources of the 144 refused first on it that need nothing else (the jar's `activity-color-prefix`, `activity-deprecated-color` and `warnings` tests), and on two probes: probe-c1 (a diagram wider than its banner) and probe-c2 (three prefixed lines, one repeated). Read at a00eddaf.

**S14. `#c:` before an instruction is read, its colour is ignored, and the jar's warning is drawn** (`ColorParser.exp4`, `CommandActivity3`, `CommandActivityLong3`, `CommandIf2`, `CommandIf4`, `CommandElseIf2`, `CommandElseIf3`, `CommandWhile3`, `CommandRepeat3`, `CommandSwitch`).
- The colour comes right before the `:` of an action, and right before the keyword, after its own `:`, for `if`, `elseif`, `while`, `repeat` and `switch`. No blank in either place. Each instruction draws exactly as it does without the prefix: no fill, no border colour.
- Each such line adds one warning, in the jar's words, with `c` written as the source writes it:
  - an action `#c:X;`: `This syntax is deprecated and the color is ignored: write ':X; <<c>>' instead of 'c:X;'`, where X is the text between `:` and `;` as written;
  - `#c:repeat`: `This syntax is deprecated and the color is ignored: write 'repeat <<c>>' instead of 'c:repeat'`, and with `repeat :R;` the same with `repeat :R;` for `repeat`;
  - an action over several lines: `This syntax is deprecated, you must add <<c>> at the end of the line, after the ';'`;
  - `if`, `elseif`, `while` and `switch`: `This syntax is deprecated, you must add <<c>> at the end of the line`.
- The warnings are kept in the order their lines come, the preprocessor's first, and one equal to an earlier one is dropped (`Diagram#warnings`; probe-c2's repeated `#red:X;` warns once).
- The page draws them in 07 T138's banner, at the top. The diagram's block is its extent + 25 across (with no banner the page is that + 11, so `(int)(span + 36)` as S5 has it). The banner block is as wide as the wider of that block and the banner + 10, its top left 5 in. The diagram moves down by the banner's height, at the same x. The page is `(int)` of the block across + 11 and of the extent + 36 + the banner's height down. Measured: activity_color 600 by 93 against 63 by 72 with no prefix; probe-c1's rect stretches to the diagram, span + 5.
- An instruction with a blank between the colour and its `:` or keyword, a stereotype before the `:` (`deprecated_color_ignored`), and a prefix before any other keyword are refused by name, as S9 names them.

## fork (plan 2220 N6)

Measured on 1.2026.10 on the 8 sources of the 144 that fork alone kept from drawing (web-beta-24 to -30 and the jar's `color_before_fork`), and read at a00eddaf.

**S15. `fork` … `fork again` … `end fork {label}` or `end merge`** (`FtileFactoryDelegatorCreateParallel`, `AbstractParallelFtilesBuilder`, `ParallelBuilderFork`, `ParallelBuilderMerge`, `FtileForkInner`, `FtileBlackBlock`).
- Each branch is its body, 14 wider on each side, centred in a height of the tallest body + 40. The branches stand side by side with no gap between them, and the whole is centred under the fork.
- A bar sits on top: a rect 6 high and as wide as the branches, `#555` filled and stroked, rounded 5 (`rx="2.5"`). It joins the bar above it and the branches below with no gap. The X compression counts only 2 at each of its ends (`ignoreForCompressionOnX`, `URectangle.drawWhenCompressed`), so the empty 12 between its end and the nearest box shrinks to 10: the jar's 181.161-wide bar on web-beta-24, 4 under the branches' 185.161.
- From the bar's bottom an arrow runs straight down into each branch's way in, at that branch's left.
- `end fork` puts the same bar below. From each branch that goes on, an arrow runs from its way out straight down to the bar's top. A branch that ends (`end`, `stop`) draws none. `{label}` is drawn as written, braces and all, at 11, 5 right of the bar and centred on its top. It widens the bar's tile by its width + 5, to the right.
- `end merge` puts the 24 by 24 diamond below instead of a bar. Each branch that goes on runs down to the diamond's middle height, then across into its left or right vertex, or straight down into its top when it starts above the diamond.
- An arrow label (`->label;`) first in a branch, or last before `fork again` or `end fork`, is not measured and is refused by name.
- `fork again` outside a fork, `end fork` with no fork, and a fork with no `end` are refused by name, as S9 names them.

## An action's stereogroup (plan 2220 N7)

Measured on 1.2026.10 on the 5 sources of the 144 the stereogroup alone kept from drawing (web-beta-13, web-beta-60, the jar's stereotype_color_before_switch, deprecated_color_ignored and stereogroup inline-semicolon-property-list), and read at a00eddaf.

**S16. `:X; <<...>>`** (`Stereogroup`, `BoxStyle`, `FtileBox`).
- `<<#c>>` fills the box with `c`. Nothing else changes.
- `<<FontColor:f;BackGroundColor:b;>>`, a property list, fills the box with `b` and draws its text in `f`. The border turns `#000` (the inline style's own LineColor), not the default `#181818`.
- A box style changes the box's outline, not its text. The text stays 10 in from the shape's left and top, and the shape is the text + 20 wide and + 20 tall:
  - `input`: a polygon notched on the right, `(0,0) (w+10,0) (w,h/2) (w+10,h) (0,h)`;
  - `output`: a polygon pointed on the right, `(0,0) (w,0) (w+10,h/2) (w,h) (0,h)`;
  - `procedure`: a square-cornered rect with a vertical line 5 in from each side;
  - `load`: `(0,0) (w-10,0) (w,h) (10,h)`;
  - `save`: `(10,0) (w,0) (w-10,h) (0,h)`;
  - `continuous`: an open path, `M5,0 L0,h/2 L5,h M w-5,0 L w,h/2 L w-5,h`;
  - `task`: a square-cornered rect.
- `input` and `output` widen the tile by 10 (`shield`), to the right only. The way in and out stays at the middle of the shape without it.
- Every other stereogroup on an action (`##c`, `###c`, any other key, two stereogroups, a style not listed) is refused by name. The refusal that said "an SDL shape" for every action ending in `>` now says "an action ending in an SDL mark" (`|`, `<`, `>`, `/`, `]` or `}`), and a stereogroup is read before it is checked, so `:X; <<#c>>` is not one. Only a one-line action is checked: a longer one runs to its `;` whatever its lines end in (`CommandActivityLong3`), so `{{` … `}}` and `<font:…>` inside one are refused for what they are.

## conditionStyle and ConditionEndStyle (plan 2220 N8)

Measured on 1.2026.10 on the 8 sources of the 144 these two keys alone kept from drawing (web-beta-64, -66, -67, -68 for conditionStyle; -69 to -72 for ConditionEndStyle), and read at a00eddaf.

**S17. `skinparam conditionStyle V` and `skinparam ConditionEndStyle V`** (`ConditionStyle.fromString`, `ConditionEndStyle.fromString`, `SkinParam.getConditionStyle`, `FtileRepeat.create`, `ConditionalBuilder.getShape2`, `FtileIfWithLinks`). The key is matched in any case; the last one written wins.
- conditionStyle `inside`, or any value the jar does not know, is the default, INSIDE_HEXAGON: today's drawing. `InsideDiamond`, and `foo1` (which the jar maps to the same style by name), is INSIDE_DIAMOND. `diamond` is EMPTY_DIAMOND.
- On a `repeat`'s condition:
  - EMPTY_DIAMOND: the 24 by 24 diamond, with the condition east of it, in the arrow's font. Inside its 12 each side, the tile is at least as wide as the condition + 24 (`max(left + right, condition + 24) + 24`; web-beta-66's way back stands 1.11 further out for it). `is` and `not` labels are not drawn.
  - INSIDE_DIAMOND: a four-point diamond, the condition's size + 24 each way (24 by 24 with none), with the condition centred in it, in the arrow's font, `is` east and `not` south.
- A conditionStyle other than the default on a diagram that also has an `if`, a `while` or a `switch` is refused by name: the jar changes those too, and only the repeat is measured.
- ConditionEndStyle `diamond`, or any value the jar does not know, is the default: today's drawing. `hline` puts, in place of an `if`'s end diamond, an empty tile 0 wide and 12 high. When both branches go on, each runs straight down, head and all, to the if's bottom, and a line with no head joins their x's there. When one ends, the other joins the way out as the default does.
- Any other skinparam stays refused by name (S9).

## partition (plan 2220 N9)

Measured on 1.2026.10 on the 3 sources of the 144 partition alone kept from drawing (web-beta-50, -51 and the jar's warnings `partition_no_bracket`), and read at a00eddaf.

**S18. `partition #c "N" <<s>> {` … `}`** (`CommandPartition3`, `FtileGroup`, `USymbolFrame.asBig`).
- The name may be quoted, and the quotes are dropped. A colour may come before or after it, and fills the frame; with none the frame is not filled. A stereotype is read and draws nothing.
- The body is drawn 10 in from each side, and wider by what it draws past its own width + 5 when it does (`getInnerDimension`, a LimitFinder pass). The frame is the body's width + 20, or the title + 20 if wider. Its height is the body's + `max(25, title + 20)` above + 20 below, and the body starts below that title band.
- The frame is a square-cornered rect stroked `#000` at 1.5. The compression counts only 2 at each of its ends, across and down (`ignoreForCompressionOnX` and `OnY`).
- The title is drawn at 14 in `#000`, 3 in and 1 down. A tab outlines it: from (title + 10, 0) down to the title's height + 3 less 10, a 10 corner in, and left to the frame's side. The tab is not counted across.
- When the frame is at least 25 wider than the title, the title is drawn as `SpecialText`: neither the compression nor the page counts it. Otherwise it is counted as any text is.
- Without `{`, the partition still opens. Its warning is `Missing '{': write 'partition [c] N [c] [<<s>>] {' and close it with '}'`, with each part as written, in the banner (S14).
- `}` closes the innermost open partition. A `}` with none open, and a partition with no `}`, are refused by name, and so are `package`, `rectangle`, `card` and `group`, whose frames differ.

## A note on an action (plan 2220 N10a)

Measured on 1.2026.10 on web-beta-37 and -73, the 2 sources of the 144 a plain note alone kept from drawing, and read at a00eddaf.

**S19. `note left|right: text`, and `note left|right` … `end note`** (`CommandNote3`, `CommandNoteLong3`, `InstructionList.addNote`, `InstructionRepeat.addNote`, `FtileWithNoteOpale`, `Opale`).
- A note goes to the last instruction of the innermost open body; in a `repeat` with a `backward:`, to that backward action. A side not given is left.
- Here only an action and a backward action take one. A note on anything else, a second note on the same action, and a note in an empty body (a partition's first line is its header) are refused by name.
- The note is an Opale: its text, creole at 13 in `#000`, 6 in from the left, 15 from the right and 5 from top and bottom. It is filled `#FEFFDD` and stroked `#181818` at 0.5, with a 10 corner folded down at its top right.
- It stands 20 from its tile, left or right, the two centred on each other's height. The tile is as wide as both + 20 and as tall as the taller. A link runs from the note's near side to the tile's side: the outline leaves the side 4 above its middle and returns 4 below. A `floating note` has none.
- The outline is one path, with zero-radius arcs at the corners as the jar writes them, and the fold another.
- Block creole in a note is S20's, and a note before a partition's first instruction S21's.

## Block creole in a note, and a partition's note (plan 2220 N10b)

Measured on 1.2026.10 on web-beta-36 and -38 and four probes (probe-n1: a bullet; -n2: a `""mono""` run; -n3: `----` and `====`; -n4: two bullets and a plain line), and read at a00eddaf.

**S20. A note's block creole** (`CreoleHorizontalLine`, `UHorizontalLine`, `Bullet`, `SheetBlock2`'s stencil). It is the shared piece `Render::BlockCreole`, specced on its own, and used here by activity notes. Sequence notes still refuse it (backlog).
- A line of `-` (four or more) is a separator row, 10 high, its line 5 down. A line of `=` is the same with a second line 2 below the first. The line runs the note's whole outline, from its left to its right (the stencil's `-marginX1` to its width less it). It adds 10 to the text's width at most, never more.
- A line starting `* ` is a bullet row, as tall as a text row: a filled 5 by 5 circle in the text's colour, its centre 5.5 in from the text's left and 7.5 above the row's bottom, and the line's text 12 in.
- Other lines are text rows, as S19's. A `""mono""` run is drawn 0.743 lower at 13, and does not make its row taller.
- A line of `.` or `_`, a `**` bullet, a `#` numbered item and a table row are refused by name.

**S21. A note before a partition's first instruction** (`InstructionGroup.addNote`, `FtileWithNotes`): it goes on the partition's whole body, not on an action. The note is an unlinked Opale, 10 clear on every side, left or right of the body. Both are centred on each other's height, the whole as wide as the body and its notes together.

## detach and kill (plan 2220 N8 detach/kill)

Measured on 1.2026.10 on web-beta-57 and -58, the 2 sources of the 144 that `detach` and `kill` alone kept from drawing, and on 23 probes, and read at a00eddaf. The probes are probe-k01 to -k23: after an action (k01), with a `;` (k02) and in capitals (k23), before more actions (k03), before an arrow label (k04) and before a `stop` (k05), in a fork's branches and an end merge's (k06 to k08), in an if's branches (k09 to k14) and an elseif's (k15), in a while, a repeat, a switch case and a partition (k16 to k19), with a note written before it and after it (k20, k21), and written twice (k22).

**S22. `detach` or `kill`** (`CommandKill3`, `InstructionList.kill`, `InstructionSimple.kill`, `FtileKilled`, `FtileFactoryDelegatorAssembly`, `InstructionList.isOnlySingleStopOrSpot`, `FtileIfNude.calculateDimensionFtile`).
- The two words are one command, in any case, with or without a `;`. They draw alike: web-beta-57 and -58 differ only in the word and are the same drawing. The command itself draws nothing, no cross and no mark.
- It ends the flow at the last instruction of the innermost open body. That instruction's tile, with its note if it has one, is drawn as it was, and has no way out. Written twice, it ends the same flow once.
- What follows in the same body is stacked 35 below (S3) with no arrow between the two, so after compression they end 10 apart. An arrow label written there is not drawn and takes no room (probe-k04).
- Everything that already handles a flow that ends handles this one the same way. A fork branch draws no arrow to the bottom bar or to the merge diamond (S15). A loop's body, a switch case and a partition's body do as they do for a body ending in `stop`.
- In an `if`, a branch that is one ended action and nothing else is a lone stop (S7's **E**): it stands beside the hexagon with an arrow into it, and there is no diamond (probe-k09, web-beta-57).
- A linked `if` whose two branches both end has no way out (`FtileIfNude`), so what follows it is stacked unjoined too (probe-k12, -k13). Before this slice the shard gave such an `if` a way out, and drew an arrow the jar does not below an `if` whose branches both end in `stop`. That case is now S9's "an action after a stop or an end".
- Here only an action is ended. After an `if`, a loop, a `switch`, a `fork` or a `partition` the jar ends flows inside the block (the last instruction of an if's first branch and of its else, a fork's last branch, a loop as a whole). That is not measured, and is refused by name: "a detach after an if", "a kill after a fork".
- After a `start`, a `stop` or an `end`, and first in a body, the jar gives an error ("kill cannot be used here"). The shard refuses these by name too: "a detach after a start", "a kill with nothing before it". A `detach` or `kill` with more on its line is a syntax error in the jar, and is refused as S9 names the word.

## Refused

**S9. Everything else, by name.** "… in an activity diagram": `break`, `split`, a note S19 to S21 do not draw (a note on anything but an action or a partition's body), groups (`package`, `rectangle`, `card`, `group`), swimlanes, an action ending in an SDL mark (S16), a `detach` or `kill` S22 does not draw (after anything but an action), connectors, `goto` and `label`, styled arrows, a colour prefix S14 does not read and a stereotype before an action's `:`, skinparams, `<style>`, sprites, a title, legend, header, footer or caption, any `!pragma` (`useVerticalIf` builds another layout), formulas and an embedded `{{ }}` diagram. Each waits for its slice of plan 2220. Text art, PNG and PDF are refused too: an activity diagram is drawn as SVG only.
