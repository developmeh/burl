# 07. Skinparam and style

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08
16:11:48 UTC]` (T0). `CONFORMANCE.md` measured 1.2026.8; nothing here
was re-run against that binary, except T120, re-recorded on 1.2026.8 on
2026-10-15 for plan 318's version switch.

**Read this first: the two sources describe different layout engines.**
At `87fe16c` the puma engine is gone. `getSequenceDiagramPngMaker`
returns `SequenceDiagramFileMakerTeoz` unconditionally, with the
`if (modeTeoz())` test commented out
(`SequenceDiagram.java:311-312 @ 87fe16c`), and
`sequencediagram/puma/` holds only push-strategy helpers. The 1.2026.3
oracle still draws with puma unless `!pragma teoz true` is given: its
default SVG carries classed groups (`participant-head`, `message`), and
the teoz SVG (T115) carries none and has a different canvas (110x130
against 115x138 for the same source, T93 and T115). So:

- **Grammar** is read from the Java and confirmed on the oracle. The
  command regexes are shared by both engines.
- **Geometry** is read from the oracle, and for 1.2026.3 that means
  puma. Where the Java names the reader of a parameter (`Rose.java`,
  `SkinParam.java`, `FromSkinparamToStyle.java`), that code is shared
  by both engines and is cited. Where only puma read it, the Java at
  `87fe16c` has no reader left, and the sentence says so.
- A geometry claim about teoz is made only where a teoz transcript
  backs it (T115-T123, T125).

"Geometric" below means **moves or resizes something**: an x, a y, a
width, a height, or the canvas. "Cosmetic" means only colour, stroke
width, dash pattern, corner radius, text decoration or jitter changes,
and every coordinate the probe reads stays put. By that test a font
size is geometric: text metrics size the boxes. burl draws in its own
theme and ignores fonts and colours by design (`CONFORMANCE.md`, scope
table, last row). The table still records which ones move things,
because a renderer that ignores one needs to know it is ignoring
geometry and not just paint.

The probe instrument: every SVG was reduced by `geo.pl` in the probe
directory to one line per classed group (`participant-head#part1`,
`message#msg1`, ...), listing the `x`/`y`/`width`/`height` of each
`rect`, `line`, `polygon` and `text` and the stroke width `sw`. The
transparent hit-area rects (`fill-opacity="0.00000"`) are dropped. The
teoz output has no classed groups, so its transcripts give the canvas
and a box count instead.

## Grammar

All command regexes compile case-insensitively: `Pattern2.compileInternal`
passes `Pattern.CASE_INSENSITIVE` (`regex/Pattern2.java:114 @ 87fe16c`).
Confirmed: `SKINPARAM SEQUENCEMESSAGEALIGN RIGHT` acts exactly like the
lower-case line (T13 against T12). In the rules below, `WS+` is
`RegexLeaf.spaceOneOrMore()`, `WS*` is `spaceZeroOrMore()`, and a
command matches the whole trimmed line.

The sequence factory registers the common commands first
(`CommonCommands.addCommonCommands1`, `SequenceDiagramFactory.java:100 @
87fe16c`). Those include `!pragma`, the three skinparam commands, `skin`,
the three `<style>` commands, `scale` and the class/state `hide`
commands (`CommonCommands.java:52-122 @ 87fe16c`). Next come
`CommandHideUnlinked` (`SequenceDiagramFactory.java:101`), then
`CommandFootbox` (`:151`), and last `CommandFootboxOld` (`:153`).

### G1. The single-line skinparam

```
skinparam-line ::= ("skinparam" | "skinparamlocked") WS+ name WS+ value
name           ::= [\w.]* ( "<<" [^<>]* ">>" )? [\w.]*
value          ::= [^{}]*
```

Read from `CommandSkinParam.java:63-68 @ 87fe16c`:
`(skinparam|skinparamlocked)`, `spaceOneOrMore`,
`([\w.]*(?:\<\<[^<>]*\>\>)?[\w.]*)`, `spaceOneOrMore`, `([^{}]*)`.

- The value is everything after the second run of whitespace. It may
  hold spaces. It may not hold `{` or `}` (T90: exit 200).
- A value is required: `skinparam maxMessageSize` with nothing after it
  is refused (T89: exit 200). The oracle names line 3, the line
  *after* the skinparam, and not the skinparam line itself (see Open
  questions).
- `skinparamlocked` is captured in `TYPE` and never read.
  `executeArg` calls `diagram.setParam(name, value)` whatever it is
  (`CommandSkinParam.java:109 @ 87fe16c`). Measured the same as
  `skinparam` (T19 = T12).
- A stereotype may sit inside the name:
  `participantBackgroundColor<<X>>` is accepted (T124).

### G2. The block skinparam and its flattening

```
skinparam-block ::= "skinparam" ( WS+ name )? WS* "{" NEWLINE
                    { block-line NEWLINE }
                    "}"
block-line      ::= name WS+ "{"          (* opens a nested block *)
                  | name WS+ value        (* one parameter *)
                  | "}"                   (* closes the innermost block *)
                  | comment-line
comment-line    ::= WS* ( "'" .* | "/'" .* "'/" WS* )
```

- The opening line is
  `^skinparam[%s]*(?:[%s]+([\w.]*(?:\<\<.*\>\>)?[\w.]*))?[%s]*\{$`
  (`CommandSkinParamMultilines.java:56 @ 87fe16c`). **The name is
  optional**, so `skinparam {` opens a nameless block (T17, T18).
- Each inner line must match `SkinLoader.p1`:
  `^([\w.]*(?:\<\<.*\>\>)?[\w.]*)[%s]+(?:(\{)|(.*))$|^\}?$`
  (`SkinLoader.java:51 @ 87fe16c`). A comment line also passes
  (`COMMENT_SINGLE_LINE`, `CommandSkinParamMultilines.java:52`). Only
  the `'` form was measured (T17). The `/' ... '/` form is UNMEASURED.
- The block ends when the brace depth returns to zero. Depth rises on a
  trimmed line ending `{` and falls on one ending `}`
  (`CommandMultilinesBracket.java:78-95 @ 87fe16c`). Before that the
  command is `OK_PARTIAL`. An unclosed block is refused (T92: exit 200,
  line 2).
- **Flattening.** `SkinLoader` keeps a stack of names. A nested `x {`
  pushes `x` and `}` pops. A parameter line sets the key
  *concatenation of the stack* + *its own name*
  (`SkinLoader.java:68-74, 98-102 @ 87fe16c`). No separator is
  inserted. So `skinparam sequence { MessageAlign right }` sets
  `sequenceMessageAlign` (T16), and a nameless block holding
  `sequence { MessageAlign right }` sets the same key (T17).
- The block must span lines. `skinparam sequence { MessageAlign right }`
  on one line is refused (T91: exit 200). The single-line form's value
  forbids braces (G1), and the block form's opening line must end at
  the `{`.
- Blocks folded by the Jaws preprocessor into one line are unfolded by
  `CommandSkinParamJaws` and delegated block by block
  (`CommandSkinParamJaws.java @ 87fe16c`, `executeArg`). UNMEASURED:
  no probe produced a Jaws-folded line.

### G3. Key normalisation

The key is not compared as written. `SkinParam.setParam` stores the
value under every key `cleanForKey` returns
(`SkinParam.java:225-231 @ 87fe16c`), and `getValue` looks up the same
way (`SkinParam.java:324-338`). `cleanForKeySlow`
(`SkinParam.java:283-301`) does five things:

1. lower-cases and trims;
2. deletes every `_` and `.` (`patternCleanUnderscoreDot`, `:277`);
3. rewrites `sequenceparticipant` to `participant` and `sequenceactor`
   to `actor` (`patternCleanSequence`, `:278`);
4. rewrites `(activity|class|component|object|sequence|state|usecase)arrow`
   to `arrow` (`patternCleanArrow`, `:279-280`);
5. rewrites a trailing `align` to `alignment` (`patternCleanAlign`,
   `:281`).

A `<<stereo>>` part is split off and re-attached as a suffix (`:291-298`).

Consequences, all measured:

- `sequenceMessageAlign`, `SequenceMessageAlignment` and
  `sequence_message_align` are one key (T12, T14, T15).
- `sequenceArrowThickness`, `ArrowThickness` and the block
  `sequence { ArrowThickness }` are one key (T29, T30, T31).
- `ParticipantPadding` and `sequenceParticipantPadding` are one key,
  `participantpadding`. Only the first spelling draws the warning banner
  (T22 against T24), because the warning compares the raw name
  (`CommandSkinParam.java:102 @ 87fe16c`; `:95-96 @ 149874a`). Only the
  one-line command warns: a block's `ParticipantPadding` line, even with
  no prefix (`skinparam { ParticipantPadding 40 }`), draws no banner
  (T138, 1.2026.8).
- Keys are case-insensitive (T13).
- An unknown key is stored and read by nobody. It is accepted silently
  (T80: exit 0, geometry identical to T1).

### G4. `<style>`

```
style-block  ::= "<style>" NEWLINE { css-line NEWLINE } ( "</style>" | "<style>" )
style-inline ::= "<style>" [-#.\w\s;:{}]+ "</style>"
style-import ::= "<style" WS* \w+ WS* "=" WS* quote? path quote? ">"
```

- The block opens on `^<style>$` (`CommandStyleMultilinesCSS.java:69-70
  @ 87fe16c`). It closes on `^[%s]*\</?style\>[%s]*$`
  (`CommandStyleMultilinesCSS.java:60`), so **a second `<style>` closes
  it as well as `</style>` does** (T84: the Alice head is 70.79x59.07 with text inset 20, the same as in T83, against 44.79x33.07 in T93).
- **It is accepted in a sequence diagram, and it changes geometry.**
  `sequenceDiagram { participant { Padding 20 } }` widens every
  participant box by 26 and lifts its height by 26 (T82). Top-level
  `participant { Padding 20 }` does exactly the same (T83). The body is
  parsed by `StyleLoader.parseStyleText` and merged into the current
  style (`CommandStyleMultilinesCSS.java`, `executeNow @ 87fe16c`).
- A `MaximumWidth` in `arrow { }` wraps message labels, as
  `maxMessageSize` does (T5 = T2).
- C4's two blocks, `referenceHeader { fontcolor white }` and
  `sequenceDiagram { delay { FontColor #444444 } }`, each colour one text
  and move nothing (T143).
- An unterminated block is refused (T87: exit 200, line 2). A property
  with no value crashes the style parser (T88: exit 200, a
  `NullPointerException` in `StyleParser.parse`).
- The one-line form is in the grammar
  (`CommandStyleSingleLineCSS.java:66-69 @ 87fe16c`). **The text-art
  oracle refuses both probes of it** (T85 with spaces, T86 without: exit
  200, line 2). *Re-recorded 2026-11-17 from 1.2026.10, plan 1355 S12a:*
  the picture oracle draws both (1.2026.8 too), so the refusal is
  1.2026.3's alone.
- `<style file=...>` (`CommandStyleImport.java @ 87fe16c`) reads a file
  or a URL. UNMEASURED, and out of scope for burl on the same grounds
  as `!include`.
- **Read since 2026-11-18 (plan 1354 S12c), measured on 1.2026.10.** A
  sequence diagram reads every block into one sheet with the shared
  reader (`PlantUML::StyleSheet`, plan 1355 S12a). The picture draws
  `participant { Padding P }`: P around a participant's name on every
  side, where the default is 7 (Alice's box 44.786 by 33.068 becomes
  70.786 by 59.068 at P = 20; an actor does not change). It draws no
  banner, unlike `skinparam ParticipantPadding`, which only warns. It
  draws `arrow { LineColor C }` as ArrowColor C, beaten by an arrow's
  own `-[#c]->`, and `arrow { MaximumWidth W }` as maxMessageSize W. A
  block reaches only what is written after it: one after the messages
  changes nothing. So a block after the first element that draws is
  refused, as is any other property a block gives an element or the
  page, and a block beside the skinparam for the same thing (the later
  of ArrowColor and the style wins, while MaximumWidth beats
  maxMessageSize in either order). Text art follows 1.2026.3: a
  multi-line block draws as if it were not there, and a one-line block
  is refused (T85, T86). Examples: `render_style_spec.cr`; fixtures
  `render/oracle/style-*`, recorded from 1.2026.10.

### G5. Footbox

```
footbox     ::= ( "hide" | "show" )? WS* "footbox"
footbox-old ::= "footbox" WS* ( "on" | "off" )? WS*
```

- `CommandFootbox`: `(hide|show)?`, `spaceZeroOrMore`, `footbox`
  (`CommandFootbox.java:57-60 @ 87fe16c`). The space is optional, so
  `hidefootbox` hides (T99).
- `CommandFootboxOld`: `footbox`, `spaceZeroOrMore`, `(on|off)?`
  (`CommandFootboxOld.java:62-65`). `footbox off` hides (T96), and
  `footbox on` shows again (T97).
- **A bare `footbox` line crashes the 1.2026.3 oracle.** It throws a
  `NullPointerException` at `CommandFootbox.java:62` of *that* build.
  The sequence factory then gives up, and the diagram is reclassified
  and drawn as a class diagram (T98: `data-diagram-type CLASS`). At
  `87fe16c`, `CommandFootbox.executeArg` compares
  `"show".equalsIgnoreCase(TYPE)`, which is null-safe, so a bare
  `footbox` would *hide* the footbox there
  (`CommandFootbox.java:81-82 @ 87fe16c`). The two sources disagree;
  the oracle is older.

### G6. `hide` and `show`

```
unlinked ::= ( "hide" | "show" ) WS+ "@"? "unlinked"
```

- `CommandHideUnlinked.java:61-64 @ 87fe16c`. `@unlinked` is the same
  (T105).
- The class-diagram hide commands are common commands, so a sequence
  diagram accepts them as well:
  - `CommandHideShowByGender`: `(hide|show) WS+ <gender>* (empty WS+)?
    (members?|attributes?|fields?|methods?|circles?|circled?|stereotypes?)`
    (`classdiagram/command/CommandHideShowByGender.java:75-86 @
    87fe16c`). For a sequence diagram it calls
    `diagram.hideOrShow(portion)`
    (`CommandHideShowByGender.java:166-169`,
    `SequenceDiagram.java:605`).
  - `CommandHideShowByVisibility`
    (`classdiagram/command/CommandHideShowByVisibility.java:70-76`).
  - `CommandHideEmptyDescription`: `(hide|show) WS+ empty WS+ description`
    (`statediagram/command/CommandHideEmptyDescription.java:63-68`).
- **Anything else after `hide`/`show` is not sequence syntax.** `hide foo`
  and `show foo` make the sequence factory fail, and the oracle draws
  the source as a *class* diagram, exit 0 (T113, T114). This is the
  reclassification `CONFORMANCE.md` already records for unknown lines.

### G7. Pragma

```
pragma ::= "!pragma" WS+ name ( WS+ value )?
name   ::= [A-Za-z_][A-Za-z_0-9]*
```

- `CommandPragma.java:65-72 @ 87fe16c`. The name is lower-cased and
  stored with `Pragma.define` (`CommandPragma.java`, `executeArg`).
- A `PragmaKey` is matched on letters only, ignoring case, `_` and
  digits (`PragmaKey.simplify`/`lazyFrom`, `skin/PragmaKey.java:85-100 @
  87fe16c`). So `sequence_message_span` is
  `PragmaKey.SEQUENCE_MESSAGE_SPAN`.
- `TEOZ` has the default value `"true"` (`PragmaKey.java:64`), so
  `!pragma teoz` with no value turns teoz on (T117 = T115).
- An unknown pragma is accepted and changes nothing (T118 = T93).

### G8. `scale` and `skin`

```
scale ::= "scale" WS+ number ( WS* "/" WS* number )?
        | (the width/height/max variants)
skin  ::= "skin" WS+ [\w.]+
```

- `CommandScale.java:62-71 @ 87fe16c`. A zero scale or divisor is refused
  with `Scale cannot be zero` (`CommandScale.java`, `executeArg`; T73:
  exit 200). The variants (`scale 300 width` and others) are separate
  commands (`CommonCommands.java:95-100`, T72).
- `CommandSkin.java:64-67 @ 87fe16c` loads a named skin. `skin rose` is
  accepted and changes geometry (T81).

## Semantics

### The parser's element

Each skinparam line, and each parameter line of a block, produces one
`Skinparam` element carrying `key` and `value`. For a block, the key is
the flattened key of G2. This is the parser's shape
(`src/plantuml/skinparam.cr`, `Skinparam`). What the oracle stores under the key
is the **normalised** key of G3. A renderer that looks a key up must
normalise it the same way, or `ArrowThickness` and
`sequenceArrowThickness` will be two different settings to it:
`Skinparam.normalize` is that function, and `Skinparam#normalized_key`
applies it. `#key` and `Diagram#skinparams` keep the spelling as
written.

A later value for a key replaces an earlier one. `setParam` is a
`params.put` (`SkinParam.java:227 @ 87fe16c`). UNMEASURED on the oracle
as an ordering probe.

A skinparam applies to the whole diagram wherever it appears.
`hide footbox` on the last line hides the footbox as well as on the
first (T102). `hide unlinked` on the last line removes the unlinked
participant (T107). A skinparam placed after a message was not probed:
UNMEASURED.

### Parameter table

Every parameter the probes exercised, on the 1.2026.3 oracle (puma)
unless the row says teoz. "Baseline" is T1 unless the row names
another. Coordinates are SVG user units.

| parameter | geometric or cosmetic | what it changes | default | transcript |
|---|---|---|---|---|
| `maxMessageSize N` | **geometric** | Wraps a message label to width N at word breaks. `hello world` becomes two lines; the row grows by 17.7 (reply arrow y 104.48 -> 122.19); Bob's column moves in from x 99.42 to 66.10 because the label no longer holds it apart. `utxt` ignores it. Read by `SkinParam.maxMessageSize` (`SkinParam.java:970-976`) and handed to the arrow by `Rose.createComponentArrow` (`Rose.java:289-292`). A label holding creole is wrapped by the same rule, its runs cut into words and spaces: 11 S16, T16 | no wrap | T2 |
| `wrapMessageWidth N` | **geometric** | Same as `maxMessageSize`. It is read first and wins when both are set (`SkinParam.java:971-973`) | unset | T4 |
| `wrapWidth N` | **geometric** | Same wrap, through the style: `FromSkinparamToStyle` maps it to `element.MaximumWidth` (`FromSkinparamToStyle.java:253`), and `Rose.java:289-292` prefers a style width over `maxMessageSize` | unset | T3 |
| `sequenceMessageAlign V` (also `...Alignment`, `sequence_message_align`, block `sequence { MessageAlign }`) | **geometric** | x of the label along its arrow. `left`: the label starts near the arrow's left end. `right`: near the right end. `center`: centred. `direction`: the arrow's source end on L-to-R and the right end on R-to-L. `reverseDirection`: the mirror of `direction`. `first`: the source end, with a reverse-defined arrow (`A <-- C`) counting from the side it was written. Mapped to `arrow.HorizontalAlignment` (`FromSkinparamToStyle.java:123`) and resolved in `Rose.java:300-336` | `left` (`plantuml.skin:12`, root `HorizontalAlignment left`) | T6-T18 |
| `responseMessageBelowArrow true` | **geometric** | For a reverse-defined arrow only (`A <-- B`, `ComponentRoseArrow.java:196`), the label goes *below* the line. The arrow rises from y 104.48 to 84.77, and the label moves from 98.67 to 99.67 | false | T20, T21 |
| `ParticipantPadding N` | **neither: ignored** | No participant moves (Alice x 5, Bob x 99.42 in both). The only effect is a warning banner above the diagram. 1.2026.10 draws it in six lines that carry N, "'skinparam ParticipantPadding' is ignored: use a style instead" then the `<style>` block, once per distinct N (re-recorded 2026-11-17, plan 1354 M5a; T138). 1.2026.3 and 1.2026.8 drew one line, "Please use CSS style instead of skinparam ParticipantPadding", at every N (1.2026.3: canvas 150x162 -> 387x184, everything 21.64 lower; T22). The effective replacement is `<style> participant { Padding N } </style>` | -- | T22; teoz T123; T138 |
| `sequenceParticipantPadding N` / `sequence { ParticipantPadding N }` | **neither: ignored** | Nothing moves, and no banner. It is the same normalised key as `ParticipantPadding`, but the warning tests the raw name. So does `skinparam { ParticipantPadding N }`, a block with no name: only the one-line command warns (T138) | -- | T23, T24, T25, T138 |
| `BoxPadding N` | **geometric** | Adds N outside each `box` on both sides. Everything shifts right by N (Alice x 5 -> 35, the box rect x 1 -> 31); the box keeps its width (102.97); the canvas grows by 2N (169 -> 229). Read as `PaddingParam.BOX` -> key `boxPadding` (`PaddingParam.java`, `Doll.java:268-274`) | 0 | T26, T27 |
| `sequenceBoxPadding N` | **neither: ignored** | Nothing moves. The key normalises to `sequenceboxpadding`, which nobody reads | -- | T28 |
| `sequenceArrowThickness N` / `ArrowThickness N` | cosmetic (stroke) | The arrow line's stroke width goes 1 -> 4. The arrowhead polygon keeps stroke 1, and no coordinate moves. Normalises to `arrowthickness` -> `arrow.LineThickness` (`FromSkinparamToStyle.java:153`) | 1 (`plantuml.skin:15`) | T29, T30, T31 |
| `lifelineStrategy solid` / `nosolid` | **neither: no effect** | Geometry is identical, and the lifeline keeps `stroke-dasharray:5,5`. At `87fe16c` the only mention is commented out (`FromSkinparamToStyle.java:252, 314-316`) | -- | T32, T33, T34 |
| `style strictuml` | **geometric** | Removes the footbox (canvas height 162 -> 123 in 1.2026.3-classic; 170 -> 136 in 1.2026.8, the target picture; no `participant-tail`). This overrides a later `show footbox` (`SequenceDiagram.java:480-482`). Arrowheads become open: 3-point polygons instead of 4 (`niceArrow = !strictUmlStyle`, `Rose.java:296, 339`). It also loads `strictuml.skin`, which sets `Shadowing 0.0` (`SkinParam.java:233-249`). `utxt` drops the footbox too | off | T35, T36, T126, T127 |
| `sequenceReferenceAlign V` | **neither: no effect** | The `ref` body text stays at x 78.59 (centred) for `left` and for `right`. No reader at `87fe16c`: `AlignmentParam.sequenceReferenceAlignment` is defined (`AlignmentParam.java:44`) and referenced nowhere else in the checked-out tree | center (`plantuml.skin`, `reference { HorizontalAlignment center }`) | T37, T38, T39 |
| `Shadowing true` | **geometric** (small) | Adds a drop-shadow filter and 3 units of room for it: canvas 150x162 -> 153x168, lifeline x 27 -> 28, lifeline top y 39.07 -> 42.07. The heads stay at x 5. At 1.2026.8 the value is a depth: `false` and `no` are 0, and `true` and `yes` are 3, in any case (`FromSkinparamToStyle.java:305-310, 386-394 @ 149874a`). Any other value keeps only its digits and dots, which are then parsed (`ValueImpl.java:156-172`), so `off2` is 2, `0abc` is 0, `-1` is 1 and `0e5` is 5. A depth of 0 is the plain SVG, byte for byte (`no`, `No`, `0abc`, `.0`, `0.`; `noteShadowing no` too). A value with no digit, such as `off`, `on` or `banana`, is NaN. `asDoubleDefaultTo` tests `s == Double.NaN`, which is never true (`:174-179`), so the NaN reaches the head of every participant created after the key, and `XDimension2D` throws IllegalArgumentException: the crash page, exit 200. All 13 pop25013 sources that write `off` crash this way. Dots that do not parse (`.`, `1.2.3`) throw NumberFormatException. Written after every participant, `off` draws the plain SVG (measured 2026-11-07, plan 318 lane-puml-shadowing). **Re-measured on 1.2026.10 (a00eddaf), 2026-11-17, plan 1354 G1:** upstream 96380842 makes `asDoubleDefaultTo` test `Double.isNaN` and `Style.getShadowing` default to 0, so a value that leaves no number (`off`, `OFF`, `on`, `none`, `.`, `1.2.3`, `noteShadowing off`) draws byte for byte as `false`, and `1` still draws the filter (`spec/fixtures/render/oracle/shadow-*`). The shard draws them; the 13 pop25013 `off` sources draw as 1.2026.10 does. **Written late, 2026-11-17 (plan 1354, G1's backlog line):** a depth-0 key after the participants or after a message draws the plain SVG too, and the shard draws it when every `Shadowing` line in the diagram is depth 0. A late `1` is positional on 1.2026.10 (7 shadowed elements against 15 for an early one), and so is `1` early with `off` late (8), so both stay refused (`shadow-late-*`) | false (`plantuml.skin:18`, `Shadowing: 0.0`) | T40, T41 |
| `Padding N` | **geometric** | Pads every textual component by N on every side. The Alice head goes from 44.79x33.07 to 84.79x73.07, and its text inset from 7 to 27; each message label sits 27 from its arrow's start. 1.2026.10 draws no banner for it: its warning is commented out at `a00eddaf` (upstream 32a0d927), so no spelling of `padding` warns and `padding 0` is the plain picture (re-recorded 2026-11-17, plan 1354 M5a; T138). 1.2026.3 and 1.2026.8 drew a one-line banner, "Please use CSS style instead of skinparam padding" (1.2026.3: +21.64 down, 321x344 overall; T42), live at `149874a` (`:98-99`) and commented out at `87fe16c` (`CommandSkinParam.java:107`); a block's `Padding N` (`skinparam { Padding N }`) moves the same and drew no banner, and `padding 0` drew only the banner. At 1.2026.8 every creole text block is padded N on every side (`Display.getCreole`; T139) | 0 (`SkinParam.java:1145-1167`) | T42, T138, T139 |
| `RoundCorner N` | cosmetic (shape) | Only the participant `rx` changes, 2.5 -> 10. Mapped to `root.RoundCorner` (`FromSkinparamToStyle.java:167`) | participant 5 (`plantuml.skin:194`) | T43 |
| `sequenceParticipantBorderThickness N` / block form | cosmetic (stroke) | The participant rect's stroke goes 0.5 -> 4, with no coordinate moved. Normalises to `participantborderthickness` -> `participant.LineThickness` (`addMagic`, `FromSkinparamToStyle.java:81, 277`) | 0.5 | T44, T45 |
| `defaultFontSize N` | **geometric** (text metrics) | All text goes to N; boxes and rows grow (Alice head 44.79x33.07 -> 66.78x46.69; canvas 150x162 -> 228x219). `FromSkinparamToStyle.java:94` | 14 (`plantuml.skin:10`) | T46 |
| `defaultFontName F` | **geometric** (text metrics) | The Alice head goes 44.79 -> 56.14 wide and 33.07 -> 30.30 tall with `Courier` (`FromSkinparamToStyle.java:159`) | SansSerif | T47 |
| `ArrowFontSize N`, `participantFontSize N`, `titleFontSize N` (every `<x>FontSize`/`<x>FontName`) | **geometric** (text metrics) | Canvas 110x130 -> 110x140 (arrow), 135x147 (participant), 110x170 -> 110x192 (title). Generated per element by `addConFont`/`addMagic` (`FromSkinparamToStyle.java:284-287, 428-433`) | 14 / 13 for arrows | T48, T49, T50, T52 |
| `sequenceTitleFontSize N` | **neither: no effect** | The title stays font-size 14 and the canvas stays 110x170. No such key is converted or read | -- | T50, T51 |
| `sameClassWidth true` | **neither: no effect** in a sequence diagram | Participants keep their own widths. `SkinParam.sameClassWidth` (`:1015`) has no caller under `sequencediagram/` or `skin/` | false | T53, T54 |
| `MinClassWidth N` | **geometric** | Every participant box is at least N+14 wide (114 for N=100: N plus the participant padding of 7 each side). Columns spread (canvas 150 -> 254). Mapped to `MinimumWidth` (`FromSkinparamToStyle.java:244`) and read by `Rose.getMinClassWidth` (`Rose.java:139-151, 276`) | 0 | T55 |
| `SequenceMessagePadding N` | **geometric** | Draws a box around each label, padded by N (label rect 88.12x37.71 for `hello world`), and each row grows by 20. `SkinParam.sequenceDiagramPadder` (`:1214-1228`), used by `AbstractComponentRoseArrow.java:74` | 0 | T56 |
| `SequenceMessageMargin N` | **geometric** | Draws a label box with a margin of N. Rows grow by 20, as in T56 | 0 | T57 |
| `defaultTextAlignment center` | **geometric** | Centres each label along its arrow and each line within a multi-line label (`hi` x 34.39 -> 71.74), and each line of a box title within the widest (1.2026.8, T140). Mapped to `root.HorizontalAlignment` (`FromSkinparamToStyle.java:158`) | left | T58, T59, T140 |
| `actorStyle awesome` / `hollow` | **geometric** | Changes the actor figure: canvas 102x220 -> 121x222 (awesome) and 102x166 (hollow). `SkinParam.actorStyle` (`:1230`) | stickman | T60, T61, T62 |
| `skinparam handwritten true` | cosmetic (jitter) | Rects become polygons and lines become paths; the text x positions are unchanged. Also draws the banner "Please use '!option handwritten true' to enable handwritten" (+21.64 down, width 387). `CommandSkinParam.java:99-100` at `87fe16c` words it differently | false | T63 |
| `!option handwritten true` | cosmetic (jitter) | The same jittered shapes, with no banner and the canvas unchanged | false | T64 |
| `monochrome true` / `reverse` | cosmetic | Colours only. With `true`, fill `#E2E2F0` becomes `#E3E3E3`. With `reverse`, the palette goes dark: fills `#1C1C1C` and `#FFFFFF`, strokes `#E7E7E7`. Every coordinate is identical | false | T65, T66 |
| `dpi N` | **geometric** (whole image) | Scales every coordinate by N/96: 192 gives 150x162 -> 300x324 in 1.2026.3-classic (155x170 -> 310x340 in 1.2026.8, the target picture), font 14 -> 28; 48 gives 110x130 -> 55x65. `SkinParam.getDpi`, default 96 (`SkinParam.java:648-654`) | 96 | T67, T68 |
| `scale` (a command, not a skinparam) | **geometric** (whole image) | `scale 2` = `dpi 192` exactly (T69 = T67). `0.5` gives 55x65, `3/2` gives 165x195, `300 width` gives 300x354. `scale 0` is refused | 1 | T69-T73 |
| `maxAsciiMessageLength N` | **geometric** (`utxt`); unexplained in svg | In `utxt` the columns stop making room for labels: the gap between the Alice and Bob boxes shrinks from 10 characters to 2, and `hello world` runs past both lifelines. In svg the canvas loses 8 (150 -> 142) and every x shifts left by 4 (head x 5 -> 1), which no Java reader explains (see Open questions) | -1 (`SkinParam.java:1099-1101`) | T74 |
| `footbox hide` (as a skinparam) | **geometric** | Hides the footbox, as `hide footbox` does. `isShowFootbox` reads `getValue("footbox")` (`SequenceDiagram.java:484-490`) | shown | T100 |
| colours: `sequenceLifeLineBorderColor`, `ArrowColor`, `sequenceGroupBodyBackgroundColor`, `participantBackgroundColor<<X>>`, every `...Color` | cosmetic | Fills and strokes only; geometry identical to the baseline | theme | T75, T77, T79, T124 |
| `sequenceParticipant underline` | cosmetic | Adds `text-decoration="underline"` to participant names; geometry identical. `SkinParam.forceSequenceParticipantUnderlined` (`:990`) | off | T76 |
| unknown key (`fooBarBaz`) | **neither** | Accepted and stored, and changes nothing | -- | T80 |
| `skin rose` (a command) | **geometric** | Loads another skin: stroke 1.5, no rounded corners, rows +4 (canvas 150x162 -> 154x170) | `plantuml.skin` | T81 |

Counted: **38 rows: 22 geometric, 8 cosmetic, and 8 with no effect**
("neither"). The multi-parameter rows count once each. The teoz rows
follow.

### Under teoz (`!pragma teoz true`)

- teoz draws the same source differently: canvas 110x130 -> 115x138,
  and the first head sits at x 10, y 10 instead of x 5, y 5 (T93 against T115). At `87fe16c`, `getDefaultMargins` is `same(5)` under teoz and `topRightBottomLeft(5, 5, 5, 0)` otherwise (`SequenceDiagram.java:629-632`). That accounts for a right margin but not for the extra 5 on the left; where the rest comes from is UNMEASURED
- teoz honours `hide footbox`: 4 boxes -> 2, and height 138 -> 104
  (T121 against T115).
- teoz honours `maxMessageSize`: the label splits into `hello` /
  `world`, the canvas goes 155x138 -> 122x156, and Bob's text moves from
  x 111.42 to 78.10 (T122 against T125).
- `!pragma sequence_message_span true` is read only by teoz
  (`AbstractCommunicationTile.java:52-54 @ 87fe16c`). It narrows the
  measured diagram from 296x170 to 245x170. The Bob->Carol line
  shortens from x2 255.50 to 133.25 (T120 against T119).
- `ParticipantPadding` draws the same banner under teoz (T123).
- Measured 2026-10-11 on 1.2026.3 and 1.2026.8, which agree (plan 318,
  lane-puml-geom6):
  - `maxAsciiMessageLength` changes nothing under teoz: the SVG is byte
    for byte the same for 3, 0, -1, 1000 and `abc`, on
    `tools/cosmetic-diff`'s two corpora and on an actor diagram. T74's
    shift of 4 is the classic engine's.
  - `actorStyle awesome` draws a 16-radius head over a filled shoulder
    path and measures 55 by 61 (the stick figure 27 by 60); `hollow` a
    4.5-radius head over a filled figure outline whose diagonals are
    3√2, 26 by 33. Each is drawn 1 smaller than it measures, centred on
    the lifeline, with the name under it, and takes the actor's fill,
    stroke and dash on both its shapes. `stickman`, or any other value,
    is the stick figure; the value is read in any case, and the last
    one written wins.
  - `MinClassWidth N` makes a folded note's text block at least N wide
    (`note over A : n` at 50 draws 50 + 21); an hnote and an rnote keep
    theirs. Nothing else of a note changes, and the columns follow from
    the note's width (132 cases: every shape and position, `&`,
    `across`, groups, N from 30 to 200).
  - `wrapWidth N` wraps a note's text as a message's label: greedily,
    a word joining its line while the line stays at most N wide, a wider
    word alone and unbroken, each `\n` line wrapped on its own, each
    word its own text with a no-break space's text between. Every shape
    and position (30 cases at 60, 120 and 200).
  - `skinparam Padding N` draws its banner, "Please use CSS style
    instead of skinparam padding", on both versions, even at `Padding 0`
    (canvas 205x298 -> 326x319). 1.2026.10 draws none (re-recorded
    2026-11-17, plan 1354 M5a; T138).
- Measured 2026-11-17 on 1.2026.10 (`a00eddaf`; plan 1354 M3,
  burl-pumlm3): `MinClassWidth N` centres a participant's or
  collections' name block in the N its box is widened to, in the head
  and the footbox, where 1.2026.3 to 1.2026.9 left it at the 7 padding
  (upstream 54cbdd6e). `participant A` at N = 100 draws `A` at x 62.527,
  not 17. A stereotype and a name of several lines move as one block,
  each line still centred in it. An actor is not widened and does not
  move, and a name wider than N does not move. `defaultTextAlignment
  left` keeps the block at the padding, and `center` is the same as
  unset. The classic engine centres too (T55's probe, below T55). The
  257 pop25013 sources this changes are EQ against 1.2026.10. The
  fixtures are `spec/fixtures/render/oracle/mcw-*` and the 19
  `o3/minclass-*` note fixtures, which the move re-recorded from
  1.2026.10 (M1) and M3 took off the expected-DIFF list.
  Transcripts re-recorded from 1.2026.10, plan 1354 M3: 08's t198a
  (T198), rewritten in place. 07's T55 keeps its 1.2026.3 lines, which
  an @oracle scenario reads as 1.2026.3 parse evidence, and is re-run
  in a dated paragraph below it. No feature scenario changed.

### `hide` / `show`

- `hide footbox` removes the participant boxes repeated at the bottom:
  110x130 -> 110x91, and the `participant-tail` count goes 2 -> 0 (T94
  against T93). `show footbox` after it restores them (T95).
  Keyword case does not matter (T101). The last line wins, and position
  in the source does not matter (T102). In `utxt` the lifelines run out
  and no boxes are drawn (T94).
- `hide unlinked` removes every participant that takes part in no
  message or other event: 3 heads -> 2, canvas 159 -> 110 wide (T104
  against T103). `SequenceDiagram.removeHiddenParticipants`
  (`SequenceDiagram.java:526, 597`). `show unlinked` after it restores
  the participant (T106). It applies from the end of the source
  (T107).
- `hide stereotype` removes the stereotype line from the participant
  head: canvas 113x168 -> 110x130 (T109 against T108). This is
  **geometric**.
- `hide circle` is accepted and changes nothing here (T110).
  `hide empty description` and `hide members` are accepted and change
  nothing (T111, T112).
- A qualified hide -- a name, a `<<stereotype>>` or `empty` before the portion -- is accepted, and the qualifier is ignored: `hide <<S>> stereotype` hides every stereotype, not only `<<S>>`, and `hide Alice members` changes nothing (T135-T137).
- Anything else reclassifies the diagram (G6, T113, T114).

### Pragmas that change sequence layout

- `teoz`: switches the engine (T115-T117). `false` keeps puma (T116 =
  T93).
- `sequence_message_span`: teoz only (T120).
- No other `PragmaKey` is read under `sequencediagram/` at `87fe16c`.
  The only readers of `getPragma().isTrue` there are `TEOZ`
  (`SequenceDiagram.java:318`) and `SEQUENCE_MESSAGE_SPAN`
  (`AbstractCommunicationTile.java:53`). The other uses of `getPragma()`
  there pass the pragma into `Display.getWithNewlines`. What that does
  with it is UNMEASURED.

### `handwritten`, `monochrome`, `dpi`, `scale`: the classification asked for

- `handwritten`: **cosmetic.** It jitters shapes, and no text position
  moves (T63, T64). The skinparam spelling adds a banner, which is
  chrome and not layout.
- `monochrome`: **cosmetic.** Every coordinate is identical (T65, T66).
- `dpi`: **geometric, uniformly.** It multiplies the whole image by
  dpi/96 (T67, T68). It changes no *relative* layout. A renderer that
  lays out in its own units can treat it as an output scale.
- `scale`: **geometric, uniformly**, and the same as `dpi` (T69 = T67).

Under teoz, measured 2026-10-11 on 1.2026.3 and 1.2026.8, which agree
(plan 318, lane-puml-geom6; the shard draws both, `OutputScale`):

- Every coordinate, length, stroke width, dash, font size and
  `textLength` is multiplied by the factor; the miter limit (10) and
  `font-weight` are not.
- The canvas: the unscaled whole-pixel canvas times the factor, written
  exactly in the `width` and `height` attributes and truncated in
  `style` and `viewBox` (205 at 0.5: `width="102.5px"`, `viewBox="0 0
  102 …"`).
- `scale N` and `scale N/M` are the factor (`2.` and `.5` read as
  numbers). `scale W width` is W over the page's *unrounded* width
  (204.11 for a canvas drawn 205), `scale H height` likewise, `scale
  W*H` and `scale WxH` the smaller of the two, and `scale max …` that
  but never above 1.
- The last `scale` wins, and the last `dpi`. `dpi N` multiplies the
  scale by N/96, after a width or height is fitted (`dpi 192` with
  `scale 300 width` draws 602.6 wide). A `dpi` that is not a positive
  whole number (`0`, `-5`, `150.5`, `96.0`, `abc`) is 96.
- Each page has its own factor: under `scale 200 height`, 1.2026.8's two
  pages of heights 149 and 215 are each drawn 200 high.
- The PNG (1.2026.3) is the *unrounded* page times the factor,
  truncated, not the scaled SVG canvas less one: ×4 gives an 816x1189
  PNG beside an 820x1192 SVG.

### Under teoz: the cosmetic rows, key by key

Measured 2026-10-11 on 1.2026.3 / 208af3a under `!pragma teoz true`, for
plan 318 slice 8. `tools/cosmetic-diff/run.sh` sets each key alone on a
diagram drawing every element (`corpus1.body`; `corpus2.body` adds what
the first cannot show: visible stereotypes, a URL, an `else`, a delay
with text) and compares the oracle's SVG with the plain one, coordinate
by coordinate and paint by paint. 135 keys, and the four chrome colour
keys measured on 1.2026.8 (T141); each is in exactly one class below.

**Cosmetic, drawn: 106** (102 measured on 1.2026.3, and the four chrome colour keys on 1.2026.8, T141). No coordinate moves. What each paints:

| keys | paints |
|---|---|
| `<kind>BackgroundColor`, `<kind>BorderColor`, `<kind>FontColor`, `<kind>BorderStyle`, for each of participant, actor, boundary, control, collections, database, entity, queue (32) | the head's and footbox's fill (a glyph's filled shape), its stroke (every stroke of a glyph; control's arrowhead fill too), the name, and `dashed` 7,7 / `dotted` 1,1 |
| `<kind>BorderThickness` for the same kinds less actor (7) | the stroke width; control's arrowhead keeps 1 |
| `participantRoundCorner`, `collectionsRoundCorner` (2) | rx = N/2 |
| `note…`, `hnote…`, `rnote…`: BackgroundColor, BorderColor, FontColor, BorderThickness; `hnote…`/`rnote…` BorderStyle; `rnoteRoundCorner` (15) | a `note…` key reaches all three shapes, the note's fold too; an `hnote…`/`rnote…` key its own |
| `arrowColor`, `sequenceArrowColor`, `arrowFontColor`, `arrowThickness`, `arrowStyle` (5) | shaft, head fill and stroke (`arrowColor` from its line onward: each arrow takes the last one written before it, 08 T200), self-loop legs; label; shaft and legs width (the head keeps 1); `dashed` 7,7 on every shaft, the dotted reply's 2,2 included, and not on self-loop legs |
| `SequenceLifeLineBorderColor`, `SequenceLifeLineBackgroundColor` (2) | the dashed lifeline, the delay's dotted lifeline, the destroy cross; the bar's fill (a delay-cut piece is stroked in its fill) |
| `sequenceDelayBorderColor`, `sequenceDelayFontColor` (2) | the dotted lifeline; the delay's text |
| `SequenceGroupBorderColor`, `…BackgroundColor`, `…BodyBackgroundColor`, `sequenceGroupBorderThickness`, `SequenceGroupFontColor`, `…HeaderFontColor` (6) | frame, tab and else line; the tab's fill; a body rect filled and stroked in the colour, drawn before the lifelines (an element added, none moved); the frame only (the tab keeps 1.5); the `[label]` and else text; the tab's name |
| `sequenceDivider…` BackgroundColor, BorderColor, BorderThickness, FontColor (4) | both rects; the two rules and the box; N on the box and N/2 on the rules |
| `SequenceReference…` BorderColor, BackgroundColor, HeaderBackgroundColor, FontColor (4) | frame and tab; the frame's fill (`none` by default); the tab's fill; both texts |
| `SequenceBox…` BackgroundColor, BorderColor, FontColor (3) | the box's fill, its stroke and its title; `sequencebox<<st>>…` the same for a box with that stereotype (RND-3a, below) |
| `legend…` BackgroundColor, BorderColor, FontColor, BorderThickness, BorderRoundCorner (5) | the legend; rx = N/2 |
| `BackgroundColor` (1) | the SVG's `background:`; any colour but white also draws a canvas-sized rect first (an element added); `transparent` drops `background:` |
| `defaultFontColor` (1) | every text, the chrome's included (T141) |
| `titleFontColor`, `captionFontColor`, `headerFontColor`, `footerFontColor` (4; measured on 1.2026.8 and drawn since 2026-11-07, T141) | that chrome line's text; the last written of it and `defaultFontColor` wins |
| `roundCorner` (1) | rx = N/2 on every rect it reaches (participant, collections, box, legend, divider, rnote, group and ref frames); **arcs into the note outline and fold and the group and ref tabs**, so it is drawn only where none of those is |
| `monochrome true`, `monochrome reverse` (2) | every colour written, a user's too, to the YIQ grey `(299r + 587g + 114b) / 1000`, or 255 less it; reverse's background is black |
| `sequenceParticipant underline` (1) | `text-decoration="underline"` on every head and footbox name, and the lifeline's title gains `<u>` |
| `<kind>StereotypeFontColor` for the eight kinds, `sequenceStereotypeFontColor` (9; drawn since stereotyped heads are, plan 318 lane-puml-stereo, 2026-10-11) | a visible stereotype's `«…»` lines, never the name; the last written of these and the name's own keys wins (`participantFontColor` written after `participantStereotypeFontColor` colours both lines), a qualified key beating either; never underlined |

The last key written that reaches a role wins, wherever in the tree it
sits (`defaultFontColor` after `participantFontColor` colours the names
too); a `<<stereotype>>`-qualified key wins outright. Measured both
orders for five pairs and one order for two (`render_colour_spec.cr`, `skin.cr`).

**Cosmetic, but only on what the shard refuses: 3.** `participantClickableBackgroundColor`
and `…BorderColor` paint a participant with a URL, and `hyperlinkColor`
a link's text (`#0000FF` by default) in a label, on both versions. Each
stays refused by name until its element is drawn. (The nine stereotype
font keys were here until stereotyped heads were drawn, 2026-10-11;
`hyperlinkColor` was counted under "no change" until a diagram with a
link was measured, 2026-10-11.)

**No change, with the element drawn: 24, all accepted and ignored**
under "Match PlantUML" (`Skin::IGNORED`; `noteShadowing` with
`Shadowing`, off only). `<kind>RoundCorner` for actor, boundary,
control, database, entity, queue and hnote (7); `<kind>DiagonalCorner`
for those and rnote and note (9); `hnoteStereotypeFontColor`,
`rnoteStereotypeFontColor`; `noteBorderStyle`, `noteRoundCorner`,
`noteShadowing false`; `arrowHeadColor`,
`sequenceLifeLineBorderThickness` and `sequenceNewpageSeparatorColor`.
Each was measured again on a diagram drawing every element it could
reach, byte for byte the plain SVG on 1.2026.3 and 1.2026.8: seven by
burl-ff and plan 318 lane-puml-stereo, the other 17 by lane-puml-geom6
(2026-10-11, every glyph kind, a note of each shape, a stereotyped
rnote and a `newpage`, both pages; `noteShadowing true`, the control,
draws `Shadowing true`'s 3 units of room). Two of them have nothing to
reach: **neither version draws a note's stereotype**, in any of six note
forms, and the note is placed exactly as without it (so
`rnoteStereotypeFontColor` colours nothing; a `<<S>>`-qualified note key,
`noteBackgroundColor<<S>>`, does colour such a note, fill, border and
text, on both); and 1.2026.8's page separator stays `#181818` under
`sequenceNewpageSeparatorColor` and every other colour key measured, and
turns `#E7E7E7` only under `monochrome reverse`.

**A box's stereotype** (plan 318 RND-3a, note 549; measured 2026-10-16
on 1.2026.8, `oracle/boxst-*`, T177 in 08). `box "Box" <<st>>` draws exactly
what `box "Box"` draws: the stereotype is never drawn and moves nothing.
It selects the box's colours (`Doll.getUsedStyles`):
- `sequencebox<<st>>BackgroundColor`, `BorderColor` and `FontColor`
  fill the frame, stroke it and colour the title, flat or in a block;
- of a box's several stereotypes (C4 writes two, `<<x_boundary>><<boundary>>`)
  **the key written last wins** a property both set, whichever the box
  line names first, and the properties merge across them. A key naming
  two stereotypes, `sequencebox<<a&b>>`, applies only to a box carrying
  both and beats one naming one, in either order (`oracle/boxst-lw*`).
  Re-recorded from 1.2026.10, plan 1354 M8 (2026-11-17): on 1.2026.8 the
  first stereotype written in the box line won, in either skinparam
  order;
- a qualified key beats `sequenceBox…` in either order, an inline
  `#colour` beats both for the fill (and goes through `monochrome`), and
  `participant<<st>>` and `sequencebox<<st>>` keys never reach each other;
- a label matches case-insensitively, blanks trimmed, with its `_` and `.`
  dropped as the key's are (`<<container_boundary>>`; the same holds for a
  participant's stereotype, which the shard missed until RND-3a); a
  spotted label `<<(C,#…) st>>` matches nothing.

**No change, on a box: 11, accepted and ignored.** `sequencebox<<st>>`
`BorderStyle`, `StereotypeFontColor`, `StereotypeFontSize`,
`BorderThickness`, `RoundCorner`, `FontSize` and `FontStyle`, and
unqualified `sequenceBoxBorderStyle`, `BorderThickness`, `RoundCorner` and
`FontSize`: each set alone at a contrasting value, on a box with one
stereotype and with two, byte for byte the plain box (and `BorderStyle`
dashed, dotted and bold in RND-1, note 512). Unqualified
`sequenceBoxStereotypeFontColor` and `sequenceBoxFontStyle` are not
measured and stay refused.

**C4's rectangle, person and package keys: 137, accepted** (plan 318
RND-1, note 512; `Skin::C4_IGNORED` and `Skin::PACKAGE_FILL`,
`render/skin_c4.cr`). C4_Sequence's expansion writes 189 distinct keys;
these 137 are its 80 `rectangle…` (79 stereotype-qualified and
`rectangleStereotypeFontSize`), 49 `person…` and 8 `package…` keys.
136 of them draw nothing in a sequence diagram: set alone at a
contrasting value (burl-p8, 2026-10-15; again by burl-44, 2026-10-16, on
a diagram with C4's stereotyped participant, actor, database and queue,
two stereotyped boxes, a wrapped label, a note and a legend; again by
burl-support, 2026-11-06, on 11 diagrams with groups as well), the SVG is
byte for byte the plain one's, where a participant's and a box
stereotype's fill and a participant's font size, the controls, all move;
and all 137 at C4's own values draw the same (`oracle/c4ign-all`,
`oracle/c4ign-base`). In note 512's words, **no effect found in sequence
diagrams: the element kinds they style (rectangle, person, package)
don't occur there, and box stereotypes aren't drawn**. They are not
proven inert. The list names keys, not families: a rectangle, person or
package key C4 does not write stays refused. Of RND-1's other 52, 12
`sequencebox<<st>>` keys are ignored with box stereotypes (RND-3a), 36
are box colours, and 4 `…StereotypeFontSize` keys move geometry, which
the shard draws (T144).

**`packageBackgroundColor` fills a group's frame.** Java converts it to
the group style's `BackGroundColor` (`FromSkinparamToStyle.java:127`),
so set before the body it fills every `group`, `alt` and `loop` frame,
stereotyped or not, teoz or not: `#FF0000` draws `fill="#F00"` under each
frame (burl-support, 2026-11-06). Set after the body it draws nothing.
C4 writes `transparent`, which draws nothing in either place: on 23
diagrams, 14 of them with a group, `transparent`, `Transparent`,
`TRANSPARENT` and `#transparent`, under `packageBackgroundColor`,
`package_background_color` and a `skinparam package { }` block, before
and after the body, each gave the plain SVG byte for byte, where
`#FF0000` before the body filled all 14 (`oracle/c4pkg-transparent`,
`oracle/c4pkg-base`). Java reads the word as `HColorSet.parseColor` does:
one leading `#` dropped, case ignored. **Accepted as `transparent`; any
other value is refused by name**, wherever it is written, until the group
fill is drawn: a quoted `"transparent"`, `background` (which Java also
reads as no colour) and a malformed value (filled white) included.

**Geometric: 4.** `actorBorderThickness` grows the actor glyph (+7 down
at 4); `noteTextAlignment right` moves note text; `noteFontStyle bold`
and `sequenceStereotypeFontSize` change text metrics. Refused, except
`sequenceStereotypeFontSize`, which the shard draws with each kind's
`StereotypeFontSize` (T144).

**Shape: 2.** `participantDiagonalCorner` and `collectionsDiagonalCorner`
redraw the rect as a path. Refused.

Value forms (`skinparam ArrowColor V`): a name in any case, with or
without `#`, and `#RGB`/`#RRGGBB` with or without `#`, are written as
six uppercase hex digits; `transparent`, `background` and `none` as
`none`. `#80FF0000` draws nothing, `#FF000080` strokes with alpha and
fills without, `red-blue` and `#red/blue` draw a gradient head on a red
shaft, `red;line.dashed` also dashes, `text:blue` colours nothing,
`"red"` draws white, and `automatic` writes no SVG at all.

`<style>` colour selectors work on the oracle (`arrow { LineColor red }`
strokes the arrow, `participant { BackgroundColor blue }` fills the
heads), but the parser refuses `<style>` whole (G4). The exceptions are
C4's two blocks, read as they are spelt (`StyleBlock`, T143).

## Oracle transcripts

Every probe lives in the probe directory `oracle/07/` of the session scratchpad and was run as
`PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml plantuml/oracle.sh svg < <probe>.puml`.
The geometry block under each is `geo.pl`'s summary of that SVG (see the top of this document). `utxt` output is quoted where a claim is about it.

### T0. Version

```
$ oracle.sh version
PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]
```

### T1. Baseline: two participants, a call and a dotted reply

Probe `p00-base.puml`:

```
@startuml

participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
participant-lifeline#part1: line(x1=27,x2=27,y1=39.0679,y2=122.4799,sw=0.5)
participant-lifeline#part2: line(x1=119.423,x2=119.423,y1=39.0679,y2=122.4799,sw=0.5)
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-tail#part1: rect(x=5,y=121.4799,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=143.4459,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=26.9659,font-size=14 'Bob')
participant-tail#part2: rect(x=99.423,y=121.4799,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=143.4459,font-size=14 'Bob')
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=44.3929,y=98.6709,font-size=13 'ok')
```

### T2. `maxMessageSize 40` wraps a message label

Probe `p01-maxmsg.puml`:

```
@startuml
skinparam maxMessageSize 40
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 117x180; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=74.194,86.4799,84.194,90.4799,74.194,94.4799,78.194,90.4799) line(x1=27.3929,x2=80.194,y1=90.4799,y2=90.4799,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello') text(x=34.3929,y=84.6709,font-size=13 'world')
message#msg2: polygon(sw=1 pts=38.3929,118.186,28.3929,122.186,38.3929,126.186,34.3929,122.186) line(x1=32.3929,x2=85.194,y1=122.186,y2=122.186,sw=1) text(x=44.3929,y=116.377,font-size=13 'ok')
```

`oracle.sh utxt` exit 0:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │ hello world   │
        │──────────────>│
        │               │
        │      ok       │
        │<─ ─ ─ ─ ─ ─ ─ │
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T3. `wrapWidth 40` wraps a message label exactly as `maxMessageSize` does

Probe `p02-wrapwidth.puml`:

```
@startuml
skinparam wrapWidth 40
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 117x180; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=74.194,86.4799,84.194,90.4799,74.194,94.4799,78.194,90.4799) line(x1=27.3929,x2=80.194,y1=90.4799,y2=90.4799,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello') text(x=34.3929,y=84.6709,font-size=13 'world')
message#msg2: polygon(sw=1 pts=38.3929,118.186,28.3929,122.186,38.3929,126.186,34.3929,122.186) line(x1=32.3929,x2=85.194,y1=122.186,y2=122.186,sw=1) text(x=44.3929,y=116.377,font-size=13 'ok')
```

### T4. `wrapMessageWidth 40` is a third spelling of the same wrap

Probe `p48-wrapmsgwidth.puml`:

```
@startuml
skinparam wrapMessageWidth 40
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 117x180; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=74.194,86.4799,84.194,90.4799,74.194,94.4799,78.194,90.4799) line(x1=27.3929,x2=80.194,y1=90.4799,y2=90.4799,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello') text(x=34.3929,y=84.6709,font-size=13 'world')
message#msg2: polygon(sw=1 pts=38.3929,118.186,28.3929,122.186,38.3929,126.186,34.3929,122.186) line(x1=32.3929,x2=85.194,y1=122.186,y2=122.186,sw=1) text(x=44.3929,y=116.377,font-size=13 'ok')
```

### T5. A `<style>` `arrow { MaximumWidth 40 }` wraps the same label the same way

Probe `p41-style-maxw.puml`:

```
@startuml
<style>
sequenceDiagram {
  arrow {
    MaximumWidth 40
  }
}
</style>
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 117x180; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=74.194,86.4799,84.194,90.4799,74.194,94.4799,78.194,90.4799) line(x1=27.3929,x2=80.194,y1=90.4799,y2=90.4799,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello') text(x=34.3929,y=84.6709,font-size=13 'world')
message#msg2: polygon(sw=1 pts=38.3929,118.186,28.3929,122.186,38.3929,126.186,34.3929,122.186) line(x1=32.3929,x2=85.194,y1=122.186,y2=122.186,sw=1) text(x=44.3929,y=116.377,font-size=13 'ok')
```

### T6. Alignment baseline: three participants, L-to-R, R-to-L, and a reverse-defined R-to-L

Probe `q00-align-base.puml`:

```
@startuml
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
Carol -> Alice : yo
Alice <-- Carol : back
@enduml
```

`oracle.sh svg` exit 0; canvas 169x194; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=133.2487,y1=104.4799,y2=104.4799,sw=1) text(x=44.3929,y=98.6709,font-size=13 'yo')
message#msg3: polygon(sw=1 pts=38.3929,132.186,28.3929,136.186,38.3929,140.186,34.3929,136.186) line(x1=32.3929,x2=133.2487,y1=136.186,y2=136.186,sw=1) text(x=44.3929,y=130.377,font-size=13 'back')
```

### T7. `sequenceMessageAlign right`

Probe `q03-align-right.puml`:

```
@startuml
skinparam sequenceMessageAlign right
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
Carol -> Alice : yo
Alice <-- Carol : back
@enduml
```

`oracle.sh svg` exit 0; canvas 169x194; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=105.8607,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=133.2487,y1=104.4799,y2=104.4799,sw=1) text(x=112.7537,y=98.6709,font-size=13 'yo')
message#msg3: polygon(sw=1 pts=38.3929,132.186,28.3929,136.186,38.3929,140.186,34.3929,136.186) line(x1=32.3929,x2=133.2487,y1=136.186,y2=136.186,sw=1) text(x=98.7787,y=130.377,font-size=13 'back')
```

### T8. `sequenceMessageAlign center`

Probe `q04-align-center.puml`:

```
@startuml
skinparam sequenceMessageAlign center
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
Carol -> Alice : yo
Alice <-- Carol : back
@enduml
```

`oracle.sh svg` exit 0; canvas 169x194; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=75.1268,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=133.2487,y1=104.4799,y2=104.4799,sw=1) text(x=73.5733,y=98.6709,font-size=13 'yo')
message#msg3: polygon(sw=1 pts=38.3929,132.186,28.3929,136.186,38.3929,140.186,34.3929,136.186) line(x1=32.3929,x2=133.2487,y1=136.186,y2=136.186,sw=1) text(x=66.5858,y=130.377,font-size=13 'back')
```

### T9. `sequenceMessageAlign direction`

Probe `q01-align-direction.puml`:

```
@startuml
skinparam sequenceMessageAlign direction
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
Carol -> Alice : yo
Alice <-- Carol : back
@enduml
```

`oracle.sh svg` exit 0; canvas 169x194; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=133.2487,y1=104.4799,y2=104.4799,sw=1) text(x=112.7537,y=98.6709,font-size=13 'yo')
message#msg3: polygon(sw=1 pts=38.3929,132.186,28.3929,136.186,38.3929,140.186,34.3929,136.186) line(x1=32.3929,x2=133.2487,y1=136.186,y2=136.186,sw=1) text(x=98.7787,y=130.377,font-size=13 'back')
```

### T10. `sequenceMessageAlign reverseDirection`

Probe `q02-align-revdir.puml`:

```
@startuml
skinparam sequenceMessageAlign reverseDirection
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
Carol -> Alice : yo
Alice <-- Carol : back
@enduml
```

`oracle.sh svg` exit 0; canvas 169x194; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=105.8607,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=133.2487,y1=104.4799,y2=104.4799,sw=1) text(x=44.3929,y=98.6709,font-size=13 'yo')
message#msg3: polygon(sw=1 pts=38.3929,132.186,28.3929,136.186,38.3929,140.186,34.3929,136.186) line(x1=32.3929,x2=133.2487,y1=136.186,y2=136.186,sw=1) text(x=44.3929,y=130.377,font-size=13 'back')
```

### T11. `sequenceMessageAlign first`

Probe `q05-align-first.puml`:

```
@startuml
skinparam sequenceMessageAlign first
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
Carol -> Alice : yo
Alice <-- Carol : back
@enduml
```

`oracle.sh svg` exit 0; canvas 169x194; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=133.2487,y1=104.4799,y2=104.4799,sw=1) text(x=112.7537,y=98.6709,font-size=13 'yo')
message#msg3: polygon(sw=1 pts=38.3929,132.186,28.3929,136.186,38.3929,140.186,34.3929,136.186) line(x1=32.3929,x2=133.2487,y1=136.186,y2=136.186,sw=1) text(x=44.3929,y=130.377,font-size=13 'back')
```

### T12. `sequenceMessageAlign right` on the two-participant baseline

Probe `p05-align-right.puml`:

```
@startuml
skinparam sequenceMessageAlign right
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=97.706,y=98.6709,font-size=13 'ok')
```

### T13. Keyword, key and value in upper case

Probe `p31-align-upper.puml`:

```
@startuml
SKINPARAM SEQUENCEMESSAGEALIGN RIGHT
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=97.706,y=98.6709,font-size=13 'ok')
```

### T14. The key spelled `SequenceMessageAlignment`

Probe `p32-align-full.puml`:

```
@startuml
skinparam SequenceMessageAlignment right
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=97.706,y=98.6709,font-size=13 'ok')
```

### T15. The key spelled `sequence_message_align`

Probe `p33-align-underscore.puml`:

```
@startuml
skinparam sequence_message_align right
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=97.706,y=98.6709,font-size=13 'ok')
```

### T16. `skinparam sequence { MessageAlign right }` as a block

Probe `p34-block.puml`:

```
@startuml
skinparam sequence {
  MessageAlign right
}
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=97.706,y=98.6709,font-size=13 'ok')
```

### T17. A nameless block holding a nested `sequence {` block and a comment line

Probe `p35-nested.puml`:

```
@startuml
skinparam {
  sequence {
    ' a comment
    MessageAlign right
  }
}
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=97.706,y=98.6709,font-size=13 'ok')
```

### T18. A nameless `skinparam {` block holding a full key

Probe `r37-skinparam-noname.puml`:

```
@startuml
skinparam {
  sequenceMessageAlign right
}
Bob --> Alice : ok
Alice -> Bob : hello world
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=105.21,68.7739,115.21,72.7739,105.21,76.7739,109.21,72.7739) line(x1=25.09,x2=111.21,y1=72.7739,y2=72.7739,sw=1) text(x=85.403,y=66.9649,font-size=13 'ok')
message#msg2: polygon(sw=1 pts=36.09,100.4799,26.09,104.4799,36.09,108.4799,32.09,104.4799) line(x1=30.09,x2=116.21,y1=104.4799,y2=104.4799,sw=1) text(x=42.09,y=98.6709,font-size=13 'hello world')
```

### T19. `skinparamlocked` behaves as `skinparam`

Probe `p36-locked.puml`:

```
@startuml
skinparamlocked sequenceMessageAlign right
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=97.706,y=98.6709,font-size=13 'ok')
```

### T20. `responseMessageBelowArrow` baseline: a reverse-defined reply

Probe `q06-respbelow-base.puml`:

```
@startuml
Alice -> Bob : ask
Alice <-- Bob : answer
@enduml
```

`oracle.sh svg` exit 0; canvas 126x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=83.866,68.7739,93.866,72.7739,83.866,76.7739,87.866,72.7739) line(x1=27.3929,x2=89.866,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'ask')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=94.866,y1=104.4799,y2=104.4799,sw=1) text(x=44.3929,y=98.6709,font-size=13 'answer')
```

### T21. `responseMessageBelowArrow true`

Probe `q07-respbelow.puml`:

```
@startuml
skinparam responseMessageBelowArrow true
Alice -> Bob : ask
Alice <-- Bob : answer
@enduml
```

`oracle.sh svg` exit 0; canvas 126x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=83.866,68.7739,93.866,72.7739,83.866,76.7739,87.866,72.7739) line(x1=27.3929,x2=89.866,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'ask')
message#msg2: polygon(sw=1 pts=38.3929,80.7739,28.3929,84.7739,38.3929,88.7739,34.3929,84.7739) line(x1=32.3929,x2=94.866,y1=84.7739,y2=84.7739,sw=1) text(x=44.3929,y=99.6709,font-size=13 'answer')
```

### T22. `ParticipantPadding 40`: columns do not move; a warning banner is drawn

Probe `p09-partpad.puml`:

```
@startuml
skinparam ParticipantPadding 40
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 387x184; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=26.6406,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=48.6066,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=26.6406,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=48.6066,font-size=14 'Bob')
message#msg1: polygon(sw=1 pts=107.513,90.4146,117.513,94.4146,107.513,98.4146,111.513,94.4146) line(x1=27.3929,x2=113.513,y1=94.4146,y2=94.4146,sw=1) text(x=34.3929,y=88.6056,font-size=13 'hello world')
```

Warning banner drawn above the diagram: "Please use CSS style instead of skinparam ParticipantPadding".

### T23. Baseline for T24

Probe `q14b-base.puml`:

```
@startuml
Alice -> Bob : hello world
@enduml
```

`oracle.sh svg` exit 0; canvas 150x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=26.9659,font-size=14 'Bob')
```

### T24. `sequenceParticipantPadding 40`: nothing moves and no banner

Probe `q14-seqpartpad.puml`:

```
@startuml
skinparam sequenceParticipantPadding 40
Alice -> Bob : hello world
@enduml
```

`oracle.sh svg` exit 0; canvas 150x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=26.9659,font-size=14 'Bob')
```

### T25. `sequence { ParticipantPadding 40 }`: nothing moves and no banner

Probe `p38-partpad-block.puml`:

```
@startuml
skinparam sequence {
  ParticipantPadding 40
}
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=26.9659,font-size=14 'Bob')
```

### T26. Box baseline

Probe `q11-box-base.puml`:

```
@startuml
box "B1"
participant Alice
participant Bob
end box
participant Carol
Alice -> Carol : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 169x157; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=27.706,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=49.672,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=27.706,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=49.672,font-size=14 'Bob')
participant-head#part3: rect(x=109.9658,y=27.706,width=48.5659,height=33.0679,rx=2.5,sw=0.5) text(x=116.9658,y=49.672,font-size=14 'Carol')
message#msg1: polygon(sw=1 pts=122.2487,91.4799,132.2487,95.4799,122.2487,99.4799,126.2487,95.4799) line(x1=27.3929,x2=128.2487,y1=95.4799,y2=95.4799,sw=1) text(x=34.3929,y=89.6709,font-size=13 'hi')
```

### T27. `BoxPadding 30`

Probe `q12-boxpad.puml`:

```
@startuml
skinparam BoxPadding 30
box "B1"
participant Alice
participant Bob
end box
participant Carol
Alice -> Carol : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 229x157; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=35,y=27.706,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=42,y=49.672,font-size=14 'Alice')
participant-head#part2: rect(x=89.7859,y=27.706,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=96.7859,y=49.672,font-size=14 'Bob')
participant-head#part3: rect(x=169.9658,y=27.706,width=48.5659,height=33.0679,rx=2.5,sw=0.5) text(x=176.9658,y=49.672,font-size=14 'Carol')
message#msg1: polygon(sw=1 pts=182.2487,91.4799,192.2487,95.4799,182.2487,99.4799,186.2487,95.4799) line(x1=57.3929,x2=188.2487,y1=95.4799,y2=95.4799,sw=1) text(x=64.3929,y=89.6709,font-size=13 'hi')
```

### T28. `sequenceBoxPadding 30`

Probe `q13-seqboxpad.puml`:

```
@startuml
skinparam sequenceBoxPadding 30
box "B1"
participant Alice
participant Bob
end box
participant Carol
Alice -> Carol : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 169x157; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=27.706,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=49.672,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=27.706,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=49.672,font-size=14 'Bob')
participant-head#part3: rect(x=109.9658,y=27.706,width=48.5659,height=33.0679,rx=2.5,sw=0.5) text(x=116.9658,y=49.672,font-size=14 'Carol')
```

### T29. `sequenceArrowThickness 4`

Probe `p10-arrowthick.puml`:

```
@startuml
skinparam sequenceArrowThickness 4
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=4) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=4) text(x=44.3929,y=98.6709,font-size=13 'ok')
```

### T30. `ArrowThickness 4`

Probe `s02-arrowthick-flat.puml`:

```
@startuml
skinparam ArrowThickness 4
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=4) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=4) text(x=44.3929,y=98.6709,font-size=13 'ok')
```

### T31. `sequence { ArrowThickness 4 }`

Probe `p46-arrowthick-block.puml`:

```
@startuml
skinparam sequence {
  ArrowThickness 4
}
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=4) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=4) text(x=44.3929,y=98.6709,font-size=13 'ok')
```

### T32. Lifeline baseline with an activation

Probe `q15-life-base.puml`:

```
@startuml
Alice -> Bob : go
activate Bob
Bob --> Alice : done
deactivate Bob
@enduml
```

`oracle.sh svg` exit 0; canvas 118x162; data-diagram-type SEQUENCE.

```
participant-lifeline#part1: line(x1=27,x2=27,y1=39.0679,y2=122.4799,sw=0.5)
participant-lifeline#part2: line(x1=87.529,x2=87.529,y1=39.0679,y2=122.4799,sw=0.5)
```

### T33. `lifelineStrategy solid`

Probe `q16-life-solid.puml`:

```
@startuml
skinparam lifelineStrategy solid
Alice -> Bob : go
activate Bob
Bob --> Alice : done
deactivate Bob
@enduml
```

`oracle.sh svg` exit 0; canvas 118x162; data-diagram-type SEQUENCE.

```
participant-lifeline#part1: line(x1=27,x2=27,y1=39.0679,y2=122.4799,sw=0.5)
participant-lifeline#part2: line(x1=87.529,x2=87.529,y1=39.0679,y2=122.4799,sw=0.5)
```

### T34. `lifelineStrategy nosolid`

Probe `q17-life-nosolid.puml`:

```
@startuml
skinparam lifelineStrategy nosolid
Alice -> Bob : go
activate Bob
Bob --> Alice : done
deactivate Bob
@enduml
```

`oracle.sh svg` exit 0; canvas 118x162; data-diagram-type SEQUENCE.

```
participant-lifeline#part1: line(x1=27,x2=27,y1=39.0679,y2=122.4799,sw=0.5)
participant-lifeline#part2: line(x1=87.529,x2=87.529,y1=39.0679,y2=122.4799,sw=0.5)
```

### T35. `style strictuml`

Probe `p12-strict.puml`:

```
@startuml
skinparam style strictuml
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x123; data-diagram-type SEQUENCE. These are 1.2026.3-classic numbers (no teoz pragma), parse evidence and not the target picture: 1.2026.8 draws this 155x136 (measured 2026-10-15, plan 318's version switch).

```
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=44.3929,y=98.6709,font-size=13 'ok')
```

`oracle.sh utxt` exit 0:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │ hello world   │
        │──────────────>│
        │               │
        │      ok       │
        │<─ ─ ─ ─ ─ ─ ─ │
        │               │
        │               │
```

### T36. `style strictuml` then `show footbox`

Probe `q28-strict-show.puml`:

```
@startuml
skinparam style strictuml
show footbox
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x91; data-diagram-type SEQUENCE.

### T37. Reference baseline

Probe `q08-ref-base.puml`:

```
@startuml
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
ref over Alice, Carol : x
@enduml
```

`oracle.sh svg` exit 0; canvas 169x179; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi') rect(x=2,y=80.7739,width=159.5316,height=44.0501,sw=1.5) path(sw=2) text(x=15,y=96.6709,font-size=13 'ref') text(x=78.5918,y=116.602,font-size=12 'x')
```

Re-recorded whole 2026-10-04 by lane-puml-07b, run directly on `/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml -tsvg -pipe` (1.2026.3 / `208af3a`), not through `oracle.sh`, and reduced as T38 was (the reduction reproduces T38's line byte for byte). The line was cut off after the message's text; the first three shapes are unchanged, and the rest is the `ref` frame (44.0501 tall), its tab and its two texts. The canvas (169x179) is unchanged.

### T38. `sequenceReferenceAlign right`

Probe `q09-ref-right.puml`:

```
@startuml
skinparam sequenceReferenceAlign right
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
ref over Alice, Carol : x
@enduml
```

`oracle.sh svg` exit 0; canvas 169x179; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi') rect(x=2,y=80.7739,width=159.5316,height=44.0501,sw=1.5) path(sw=2) text(x=15,y=96.6709,font-size=13 'ref') text(x=78.5918,y=116.602,font-size=12 'x')
```

Re-recorded whole 2026-10-04 by lane-puml-oracle-geom on 1.2026.3 / `208af3a`. The line was cut off at `height`. The first three shapes are unchanged. The rest is the `ref` frame (44.0501 tall), its tab and its two texts. The SVG draws these after the message's `</g>` and before the next group, and the reduction reads that far, as 03's does. The canvas (169x179) is unchanged.

### T39. `sequenceReferenceAlign left`

Probe `q10-ref-left.puml`:

```
@startuml
skinparam sequenceReferenceAlign left
participant Alice
participant Bob
participant Carol
Alice -> Carol : hi
ref over Alice, Carol : x
@enduml
```

`oracle.sh svg` exit 0; canvas 169x179; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=122.2487,68.7739,132.2487,72.7739,122.2487,76.7739,126.2487,72.7739) line(x1=27.3929,x2=128.2487,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi') rect(x=2,y=80.7739,width=159.5316,height=44.0501,sw=1.5) path(sw=2) text(x=15,y=96.6709,font-size=13 'ref') text(x=78.5918,y=116.602,font-size=12 'x')
```

Re-recorded whole 2026-10-04 by lane-puml-07b, as T37 was. The line was cut off at the same place. **T37, T38 and T39 now read identically**: on 1.2026.3, `sequenceReferenceAlign` `right` and `left` move neither the frame nor the `x` (x=78.5918 in all three).

### T40. `Shadowing true`

Probe `p13-shadow.puml`:

```
@startuml
skinparam Shadowing true
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 153x168; data-diagram-type SEQUENCE.

```
participant-lifeline#part1: line(x1=28,x2=28,y1=42.0679,y2=125.4799,sw=0.5)
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
```

### T41. `Shadowing false`

Probe `r26-shadow-false.puml`:

```
@startuml
skinparam Shadowing false
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
```

### T42. `Padding 20`

Probe `p14-padding.puml`:

```
@startuml
skinparam Padding 20
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 321x344; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=26.6406,width=84.7859,height=73.0679,rx=2.5,sw=0.5) text(x=32,y=68.6066,font-size=14 'Alice')
participant-head#part2: rect(x=139.423,y=26.6406,width=80.1799,height=73.0679,rx=2.5,sw=0.5) text(x=166.423,y=68.6066,font-size=14 'Bob')
message#msg1: polygon(sw=1 pts=167.513,170.4146,177.513,174.4146,167.513,178.4146,171.513,174.4146) line(x1=47.3929,x2=173.513,y1=174.4146,y2=174.4146,sw=1) text(x=74.3929,y=148.6056,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=58.3929,242.1206,48.3929,246.1206,58.3929,250.1206,54.3929,246.1206) line(x1=52.3929,x2=178.513,y1=246.1206,y2=246.1206,sw=1) text(x=84.3929,y=220.3116,font-size=13 'ok')
```

Warning banner drawn above the diagram: "Please use CSS style instead of skinparam padding".

### T43. `RoundCorner 20`

Probe `p15-round.puml`:

```
@startuml
skinparam RoundCorner 20
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=10,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=40.1799,height=33.0679,rx=10,sw=0.5) text(x=106.423,y=26.9659,font-size=14 'Bob')
```

### T44. `sequenceParticipantBorderThickness 4`

Probe `p16-partborder.puml`:

```
@startuml
skinparam sequenceParticipantBorderThickness 4
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=4) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=40.1799,height=33.0679,rx=2.5,sw=4) text(x=106.423,y=26.9659,font-size=14 'Bob')
```

### T45. `sequence { ParticipantBorderThickness 4 }`

Probe `r34-seqpart-block.puml`:

```
@startuml
skinparam sequence {
  ParticipantBorderThickness 4
}
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=4) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=4) text(x=66.7859,y=26.9659,font-size=14 'Bob')
```

### T46. `defaultFontSize 24`

Probe `p17-fontsize.puml`:

```
@startuml
skinparam defaultFontSize 24
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 228x219; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=66.7759,height=46.6879,rx=2.5,sw=0.5) text(x=12,y=37.6559,font-size=24 'Alice')
participant-head#part2: rect(x=158.7076,y=5,width=58.8799,height=46.6879,rx=2.5,sw=0.5) text(x=165.7076,y=37.6559,font-size=24 'Bob')
message#msg1: polygon(sw=1 pts=176.1476,97.3758,186.1476,101.3758,176.1476,105.3758,180.1476,101.3758) line(x1=38.3879,x2=182.1476,y1=101.3758,y2=101.3758,sw=1) text(x=45.3879,y=92.3438,font-size=24 'hello world')
message#msg2: polygon(sw=1 pts=49.3879,144.0637,39.3879,148.0637,49.3879,152.0637,45.3879,148.0637) line(x1=43.3879,x2=187.1476,y1=148.0637,y2=148.0637,sw=1) text(x=55.3879,y=139.0317,font-size=24 'ok')
```

### T47. `defaultFontName Courier`

Probe `p28-fontname.puml`:

```
@startuml
skinparam defaultFontName Courier
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 173x151; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=56.1436,height=30.2969,rx=2.5,sw=0.5) text(x=12,y=24.9951,font-size=14 'Alice')
participant-head#part2: rect(x=123.522,y=5,width=39.2861,height=30.2969,rx=2.5,sw=0.5) text(x=130.522,y=24.9951,font-size=14 'Bob')
```

### T48. `ArrowFontSize 20`

Probe `r21-arrowfontsize.puml`:

```
@startuml
skinparam ArrowFontSize 20
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x140; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=67.8758,78.3079,77.8758,82.3079,67.8758,86.3079,71.8758,82.3079) line(x1=27.3929,x2=73.8758,y1=82.3079,y2=82.3079,sw=1) text(x=34.3929,y=74.4479,font-size=20 'hi')
```

### T49. `participantFontSize 20`

Probe `r22-partfontsize.puml`:

```
@startuml
skinparam participantFontSize 20
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 135x147; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=57.9799,height=41.24,rx=2.5,sw=0.5) text(x=12,y=33.38,font-size=20 'Alice')
participant-head#part2: rect(x=72.9799,y=5,width=51.4,height=41.24,rx=2.5,sw=0.5) text(x=79.9799,y=33.38,font-size=20 'Bob')
```

### T50. Title baseline

Probe `r32b-title-base.puml`:

```
@startuml
title T
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x170; data-diagram-type SEQUENCE.

### T51. `sequenceTitleFontSize 30`: no effect

Probe `r32-titlefont.puml`:

```
@startuml
skinparam sequenceTitleFontSize 30
title T
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x170; data-diagram-type SEQUENCE.

### T52. `titleFontSize 30`: the title grows

Probe `s01-titlefontsize.puml`:

```
@startuml
skinparam titleFontSize 30
title T
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x192; data-diagram-type SEQUENCE.

### T53. sameClassWidth baseline

Probe `r33b-sameclass-long-base.puml`:

```
@startuml
participant "A very long name" as A
participant B
A -> B : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 177x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=128.6315,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'A very long name')
participant-head#part2: rect(x=143.6315,y=5,width=23.1,height=33.0679,rx=2.5,sw=0.5) text(x=150.6315,y=26.9659,font-size=14 'B')
```

### T54. `sameClassWidth true`: no effect

Probe `r33-sameclass-long.puml`:

```
@startuml
skinparam sameClassWidth true
participant "A very long name" as A
participant B
A -> B : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 177x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=128.6315,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'A very long name')
participant-head#part2: rect(x=143.6315,y=5,width=23.1,height=33.0679,rx=2.5,sw=0.5) text(x=150.6315,y=26.9659,font-size=14 'B')
```

### T55. `MinClassWidth 100`

Probe `p24-minclass.puml`:

```
@startuml
skinparam MinClassWidth 100
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 254x162; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=114,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=129,y=5,width=114,height=33.0679,rx=2.5,sw=0.5) text(x=136,y=26.9659,font-size=14 'Bob')
```

Re-run on 1.2026.10, plan 1354 M3 (2026-11-17, burl-pumlm3). The same probe on the 1.2026.10 jar (`a00eddaf`, the flake's `plantuml-oracle-picture-1-2026-10`) exits 0. Each name is now centred in its 100-wide room: `Alice` at x 51.607 and `Bob` at 177.91, in boxes at 10 and 134 that are still 114 wide (upstream 54cbdd6e). The 1.2026.3 lines above are kept as they were recorded. They were reduced by `geo.pl`, which is not in this document, and the frame has moved since 1.2026.3 for other reasons (a 259 by 170 page, boxes 5 further in), so a 1.2026.10 line in that form could not be compared with them. The shard draws this probe as 1.2026.10 does: every line of 08's reducer, to 3 decimals, measured the same day. The examples that pin the rule are in `render_min_class_width_spec.cr`.

### T56. `SequenceMessagePadding 10`

Probe `p23-msgpad.puml`:

```
@startuml
skinparam SequenceMessagePadding 10
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 170x202; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=127.513,88.7739,137.513,92.7739,127.513,96.7739,131.513,92.7739) line(x1=27.3929,x2=133.513,y1=92.7739,y2=92.7739,sw=1) rect(x=34.3929,y=53.0679,width=88.1201,height=37.706,sw=1) text(x=44.3929,y=76.9649,font-
message#msg2: polygon(sw=1 pts=38.3929,140.4799,28.3929,144.4799,38.3929,148.4799,34.3929,144.4799) line(x1=32.3929,x2=138.513,y1=144.4799,y2=144.4799,sw=1) rect(x=44.3929,y=104.7739,width=34.807,height=37.706,sw=1) text(x=54.3929,y=128.670
```

### T57. `SequenceMessageMargin 10`

Probe `p42-msgmargin.puml`:

```
@startuml
skinparam SequenceMessageMargin 10
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 170x202; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=127.513,88.7739,137.513,92.7739,127.513,96.7739,131.513,92.7739) line(x1=27.3929,x2=133.513,y1=92.7739,y2=92.7739,sw=1) rect(x=44.3929,y=63.0679,width=68.1201,height=17.706,sw=1) text(x=44.3929,y=76.9649,font-
message#msg2: polygon(sw=1 pts=38.3929,140.4799,28.3929,144.4799,38.3929,148.4799,34.3929,144.4799) line(x1=32.3929,x2=138.513,y1=144.4799,y2=144.4799,sw=1) rect(x=54.3929,y=114.7739,width=14.807,height=17.706,sw=1) text(x=54.3929,y=128.670
```

### T58. defaultTextAlignment baseline

Probe `r23b-deftextalign-base.puml`:

```
@startuml
Alice -> Bob : hi
Alice -> Bob : a longer line\nx
@enduml
```

`oracle.sh svg` exit 0; canvas 158x180; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=115.469,68.7739,125.469,72.7739,115.469,76.7739,119.469,72.7739) line(x1=27.3929,x2=121.469,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=115.469,118.186,125.469,122.186,115.469,126.186,119.469,122.186) line(x1=27.3929,x2=121.469,y1=122.186,y2=122.186,sw=1) text(x=34.3929,y=98.6709,font-size=13 'a longer line') text(x=34.3929,y=116.377,font-size
```

### T59. `defaultTextAlignment center`

Probe `r23-deftextalign.puml`:

```
@startuml
skinparam defaultTextAlignment center
Alice -> Bob : hi
Alice -> Bob : a longer line\nx
@enduml
```

`oracle.sh svg` exit 0; canvas 158x180; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=115.469,68.7739,125.469,72.7739,115.469,76.7739,119.469,72.7739) line(x1=27.3929,x2=121.469,y1=72.7739,y2=72.7739,sw=1) text(x=71.737,y=66.9649,font-size=13 'hi')
message#msg2: polygon(sw=1 pts=115.469,118.186,125.469,122.186,115.469,126.186,119.469,122.186) line(x1=27.3929,x2=121.469,y1=122.186,y2=122.186,sw=1) text(x=39.3929,y=98.6709,font-size=13 'a longer line') text(x=73.9925,y=116.377,font-size
```

### T60. Actor baseline

Probe `q18-actor-base.puml`:

```
@startuml
actor Alice
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 102x220; data-diagram-type SEQUENCE.

### T61. `actorStyle awesome`

Probe `q19-actor-awesome.puml`:

```
@startuml
skinparam actorStyle awesome
actor Alice
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 121x222; data-diagram-type SEQUENCE.

### T62. `actorStyle hollow`

Probe `q20-actor-hollow.puml`:

```
@startuml
skinparam actorStyle hollow
actor Alice
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 102x166; data-diagram-type SEQUENCE.

### T63. `skinparam handwritten true`

Probe `p19-handwritten.puml`:

```
@startuml
skinparam handwritten true
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 387x184; data-diagram-type SEQUENCE.

```
participant-head#part1: polygon(sw=0.5) text(x=12,y=48.6066,font-size=14 'Alice')
message#msg1: polygon(sw=1) path(sw=1) text(x=34.3929,y=88.6056,font-size=13 'hello world')
```

Warning banner drawn above the diagram: "Please use '!option handwritten true' to enable handwritten".

### T64. `!option handwritten true`

Probe `r25-handwritten-option.puml`:

```
@startuml
!option handwritten true
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: polygon(sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
message#msg1: polygon(sw=1) path(sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi')
```

### T65. `monochrome true`

Probe `p20-mono.puml`:

```
@startuml
skinparam monochrome true
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

```
participant-lifeline#part1: line(x1=27,x2=27,y1=39.0679,y2=122.4799,sw=0.5)
participant-lifeline#part2: line(x1=119.423,x2=119.423,y1=39.0679,y2=122.4799,sw=0.5)
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-tail#part1: rect(x=5,y=121.4799,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=143.4459,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=26.9659,font-size=14 'Bob')
participant-tail#part2: rect(x=99.423,y=121.4799,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=106.423,y=143.4459,font-size=14 'Bob')
message#msg1: polygon(sw=1 pts=107.513,68.7739,117.513,72.7739,107.513,76.7739,111.513,72.7739) line(x1=27.3929,x2=113.513,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hello world')
message#msg2: polygon(sw=1 pts=38.3929,100.4799,28.3929,104.4799,38.3929,108.4799,34.3929,104.4799) line(x1=32.3929,x2=118.513,y1=104.4799,y2=104.4799,sw=1) text(x=44.3929,y=98.6709,font-size=13 'ok')
```

### T66. `monochrome reverse`

Probe `r10-mono-reverse.puml`:

```
@startuml
skinparam monochrome reverse
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
```

### T67. `dpi 192`

Probe `p21-dpi.puml`:

```
@startuml
skinparam dpi 192
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 300x324; data-diagram-type SEQUENCE. These are 1.2026.3-classic numbers (no teoz pragma), parse evidence and not the target picture: 1.2026.8 draws this 310x340 (measured 2026-10-15, plan 318's version switch).

```
participant-head#part1: rect(x=10,y=10,width=89.5717,height=66.1358,rx=5,sw=1) text(x=24,y=53.9319,font-size=28 'Alice')
```

### T68. `dpi 48`

Probe `r24-dpi-50.puml`:

```
@startuml
skinparam dpi 48
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 55x65; data-diagram-type SEQUENCE.

### T69. `scale 2`

Probe `p22-scale.puml`:

```
@startuml
scale 2
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 300x324; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=10,y=10,width=89.5717,height=66.1358,rx=5,sw=1) text(x=24,y=53.9319,font-size=28 'Alice')
```

### T70. `scale 0.5`

Probe `r06-scale-half.puml`:

```
@startuml
scale 0.5
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 55x65; data-diagram-type SEQUENCE.

### T71. `scale 3/2`

Probe `r09-scale-frac.puml`:

```
@startuml
scale 3/2
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 165x195; data-diagram-type SEQUENCE.

### T72. `scale 300 width`

Probe `r08-scale-width.puml`:

```
@startuml
scale 300 width
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 300x354; data-diagram-type SEQUENCE.

### T73. `scale 0` is refused

Probe `r07-scale-zero.puml`:

```
@startuml
scale 0
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 200; canvas 567x418; data-diagram-type (none: error image).

`oracle.sh utxt` names the failing line: `From string (line 2)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
1
Scale cannot be zero (Assumed diagram type: sequence)
```

### T74. `maxAsciiMessageLength 3`

Probe `p45-maxascii.puml`:

```
@startuml
skinparam maxAsciiMessageLength 3
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 142x162; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=1,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=8,y=26.9659,font-size=14 'Alice')
```

`oracle.sh utxt` exit 0:

```
 ┌─────┐  ┌───┐
 │Alice│  │Bob│
 └──┬──┘  └─┬─┘
   hello world
    │──────>│
    │       │
    │  ok   │
    │<─ ─ ─ │
 ┌──┴──┐  ┌─┴─┐
 │Alice│  │Bob│
 └─────┘  └───┘
```

### T75. `sequenceLifeLineBorderColor red`: geometry unchanged

Probe `p25-lifecolor.puml`:

```
@startuml
skinparam sequenceLifeLineBorderColor red
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

### T76. `sequenceParticipant underline`: geometry unchanged

Probe `r28-underline.puml`:

```
@startuml
skinparam sequenceParticipant underline
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
```

### T77. `ArrowColor red`: geometry unchanged

Probe `r20-arrowcolor.puml`:

```
@startuml
skinparam ArrowColor red
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
message#msg1: polygon(sw=1 pts=67.8758,68.7739,77.8758,72.7739,67.8758,76.7739,71.8758,72.7739) line(x1=27.3929,x2=73.8758,y1=72.7739,y2=72.7739,sw=1) text(x=34.3929,y=66.9649,font-size=13 'hi')
```

### T78. Group baseline

Probe `r27b-group-base.puml`:

```
@startuml
group g
Alice -> Bob : hi
end
@enduml
```

`oracle.sh svg` exit 0; canvas 140x164; data-diagram-type SEQUENCE.

### T79. `sequenceGroupBodyBackgroundColor`: geometry unchanged

Probe `r27-group-body.puml`:

```
@startuml
skinparam sequenceGroupBodyBackgroundColor #FFEEEE
group g
Alice -> Bob : hi
end
@enduml
```

`oracle.sh svg` exit 0; canvas 140x164; data-diagram-type SEQUENCE.

### T80. An unknown key is accepted silently

Probe `p37-unknown.puml`:

```
@startuml
skinparam fooBarBaz 12
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 150x162; data-diagram-type SEQUENCE.

### T81. `skin rose`

Probe `p44-skinrose.puml`:

```
@startuml
skin rose
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 154x170; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,sw=1.5) text(x=12,y=26.9659,font-size=14 'Alice')
```

### T82. A `<style>` block: `sequenceDiagram { participant { Padding 20 } }`

Probe `p39-style-pad.puml`:

```
@startuml
<style>
sequenceDiagram {
  participant {
    Padding 20
  }
}
</style>
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 176x214; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=70.7859,height=59.0679,rx=2.5,sw=0.5) text(x=25,y=39.9659,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=66.1799,height=59.0679,rx=2.5,sw=0.5) text(x=119.423,y=39.9659,font-size=14 'Bob')
```

### T83. A `<style>` block: `participant { Padding 20 }`

Probe `p47-partpad-style.puml`:

```
@startuml
<style>
participant {
  Padding 20
}
</style>
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 176x214; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=70.7859,height=59.0679,rx=2.5,sw=0.5) text(x=25,y=39.9659,font-size=14 'Alice')
participant-head#part2: rect(x=99.423,y=5,width=66.1799,height=59.0679,rx=2.5,sw=0.5) text(x=119.423,y=39.9659,font-size=14 'Bob')
```

### T84. A `<style>` block closed by a second `<style>`

Probe `r16-style-ml-closeopen.puml`:

```
@startuml
<style>
participant {
  Padding 20
}
<style>
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 162x182; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=70.7859,height=59.0679,rx=2.5,sw=0.5) text(x=25,y=39.9659,font-size=14 'Alice')
```

### T85. A one-line `<style>...</style>` with spaces is refused by the text-art oracle

Probe `p40-style-oneline.puml`:

```
@startuml
<style>participant { Padding 20 }</style>
participant Alice
participant Bob
Alice -> Bob : hello world
Bob --> Alice : ok
@enduml
```

`oracle.sh svg` exit 0; canvas 181x222; data-diagram-type SEQUENCE.

*Re-recorded 2026-11-17 from 1.2026.10, plan 1355 S12a.* The line above is
the picture oracle's; 1.2026.3 drew an error image here. The failing-line
note and the stderr below are the text-art oracle's, which still refuses it.

`oracle.sh utxt` names the failing line: `From string (line 2)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```

### T86. A one-line `<style>...</style>` without spaces is refused by it too

Probe `r17-style-oneline-nospace.puml`:

```
@startuml
<style>participant{Padding 20}</style>
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 167x190; data-diagram-type SEQUENCE.

*Re-recorded 2026-11-17 from 1.2026.10, plan 1355 S12a,* as T85: the picture
oracle draws it, and the text-art oracle still refuses it.

`oracle.sh utxt` names the failing line: `From string (line 2)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```

### T87. An unterminated `<style>` block is refused

Probe `r18-style-unterminated.puml`:

```
@startuml
<style>
participant {
  Padding 20
}
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 200; canvas 389x184; data-diagram-type (none: error image).

`oracle.sh utxt` names the failing line: `From string (line 2)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```

### T88. A property with no value inside `<style>` crashes the parser

Probe `r19-style-bad.puml`:

```
@startuml
<style>
participant {
  Padding
</style>
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 200; canvas 2103x241; data-diagram-type (none: error image).

`oracle.sh utxt` names the failing line: `From string (line 5)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
Error java.lang.NullPointerException: Cannot invoke "net.sourceforge.plantuml.style.parser.StyleToken.getType()" because the return value of "net.sourceforge.plantuml.utils.Peeker.peek(int)" is null
java.lang.NullPointerException: Cannot invoke "net.sourceforge.plantuml.style.parser.StyleToken.getType()" because the return value of "net.sourceforge.plantuml.utils.Peeker.peek(int)" is null
	at net.sourceforge.plantuml.style.parser.StyleParser.parse(StyleParser.java:106)
```

### T89. `skinparam key` with no value is refused

Probe `r11-novalue.puml`:

```
@startuml
skinparam maxMessageSize
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 200; canvas 567x418; data-diagram-type (none: error image).

`oracle.sh utxt` names the failing line: `From string (line 3)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T90. A value containing braces is refused

Probe `r12-brace-value.puml`:

```
@startuml
skinparam foo {bar}
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 200; canvas 567x418; data-diagram-type (none: error image).

`oracle.sh utxt` names the failing line: `From string (line 3)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T91. A one-line block `skinparam sequence { ... }` is refused

Probe `r13-block-oneline.puml`:

```
@startuml
skinparam sequence { MessageAlign right }
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 200; canvas 567x418; data-diagram-type (none: error image).

`oracle.sh utxt` names the failing line: `From string (line 3)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T92. An unterminated block is refused

Probe `r14-block-unterminated.puml`:

```
@startuml
skinparam sequence {
  MessageAlign right
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 200; canvas 389x184; data-diagram-type (none: error image).

`oracle.sh utxt` names the failing line: `From string (line 2)` (1-based, counting `@startuml` as line 1).

stderr (first lines):

```
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```

### T93. Footbox baseline

Probe `r00-base.puml`:

```
@startuml
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-tail#part1: rect(x=5,y=89.7739,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=111.7399,font-size=14 'Alice')
participant-tail#part2: rect(x=59.7859,y=89.7739,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=111.7399,font-size=14 'Bob')
```

`oracle.sh utxt` exit 0:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T94. `hide footbox`

Probe `q21-hide-footbox.puml`:

```
@startuml
hide footbox
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x91; data-diagram-type SEQUENCE.

`oracle.sh utxt` exit 0:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi       │
        │──────────────>│
        │               │
        │               │
```

### T95. `hide footbox` then `show footbox`

Probe `q22-show-footbox.puml`:

```
@startuml
hide footbox
show footbox
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-tail#part1: rect(x=5,y=89.7739,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=111.7399,font-size=14 'Alice')
participant-tail#part2: rect(x=59.7859,y=89.7739,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=111.7399,font-size=14 'Bob')
```

### T96. `footbox off`

Probe `q23-footbox-off.puml`:

```
@startuml
footbox off
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x91; data-diagram-type SEQUENCE.

### T97. `hide footbox` then `footbox on`

Probe `q24-footbox-on.puml`:

```
@startuml
hide footbox
footbox on
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-tail#part1: rect(x=5,y=89.7739,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=111.7399,font-size=14 'Alice')
participant-tail#part2: rect(x=59.7859,y=89.7739,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=111.7399,font-size=14 'Bob')
```

### T98. A bare `footbox` line

Probe `q25-footbox-bare.puml`:

```
@startuml
footbox
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 190x70; data-diagram-type CLASS.

stderr (first lines):

```
Error java.lang.NullPointerException: Cannot invoke "String.equalsIgnoreCase(String)" because the return value of "net.sourceforge.plantuml.regex.RegexResult.get(String, int)" is null
java.lang.NullPointerException: Cannot invoke "String.equalsIgnoreCase(String)" because the return value of "net.sourceforge.plantuml.regex.RegexResult.get(String, int)" is null
	at net.sourceforge.plantuml.sequencediagram.command.CommandFootbox.executeArg(CommandFootbox.java:62)
```

### T99. `hidefootbox` with no space

Probe `q26-hidefootbox.puml`:

```
@startuml
hidefootbox
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x91; data-diagram-type SEQUENCE.

### T100. `skinparam footbox hide`

Probe `q27-skin-footbox.puml`:

```
@startuml
skinparam footbox hide
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x91; data-diagram-type SEQUENCE.

### T101. `HIDE FOOTBOX`

Probe `q29-HIDE-FOOTBOX.puml`:

```
@startuml
HIDE FOOTBOX
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x91; data-diagram-type SEQUENCE.

### T102. `hide footbox` as the last line

Probe `q30-footbox-at-end.puml`:

```
@startuml
Alice -> Bob : hi
hide footbox
@enduml
```

`oracle.sh svg` exit 0; canvas 110x91; data-diagram-type SEQUENCE.

### T103. hide unlinked baseline: a declared participant nobody talks to

Probe `q31-unlinked-base.puml`:

```
@startuml
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 159x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=26.9659,font-size=14 'Bob')
participant-head#part3: rect(x=109.9658,y=5,width=38.8639,height=33.0679,rx=2.5,sw=0.5) text(x=116.9658,y=26.9659,font-size=14 'Idle')
```

### T104. `hide unlinked`

Probe `q32-hide-unlinked.puml`:

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=26.9659,font-size=14 'Bob')
```

`oracle.sh utxt` exit 0:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T105. `hide @unlinked`

Probe `q33-hide-atunlinked.puml`:

```
@startuml
hide @unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=26.9659,font-size=14 'Bob')
```

### T106. `hide unlinked` then `show unlinked`

Probe `q34-show-unlinked.puml`:

```
@startuml
hide unlinked
show unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 159x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=26.9659,font-size=14 'Bob')
participant-head#part3: rect(x=109.9658,y=5,width=38.8639,height=33.0679,rx=2.5,sw=0.5) text(x=116.9658,y=26.9659,font-size=14 'Idle')
```

### T107. `hide unlinked` as the last line

Probe `q35-hide-unlinked-late.puml`:

```
@startuml
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
hide unlinked
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=26.9659,font-size=14 'Bob')
```

### T108. Stereotype baseline

Probe `q36-stereo-base.puml`:

```
@startuml
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 113x168; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=47.3059,height=52.1358,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 '&#171;Svc&#187;') text(x=13.26,y=46.0339,font-size=14 'Alice')
```

### T109. `hide stereotype`

Probe `q37-hide-stereotype.puml`:

```
@startuml
hide stereotype
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
```

### T110. `hide circle`

Probe `q38-hide-circle.puml`:

```
@startuml
hide circle
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 113x168; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=47.3059,height=52.1358,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 '&#171;Svc&#187;') text(x=13.26,y=46.0339,font-size=14 'Alice')
```

### T111. `hide empty description`

Probe `q40-hide-empty-desc.puml`:

```
@startuml
hide empty description
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

### T112. `hide members`

Probe `q41-hide-members.puml`:

```
@startuml
hide members
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

### T113. `hide foo` reclassifies the diagram

Probe `q39-hide-foo.puml`:

```
@startuml
hide foo
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 190x70; data-diagram-type CLASS.

`oracle.sh utxt` exit 0:

```
┌─────┐  ┌───┐
│Alice│  │Bob│
├─────┤--├───┤
└─────┘  └───┘
```

### T114. `show foo` reclassifies the diagram

Probe `q42-show-foo.puml`:

```
@startuml
show foo
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 190x70; data-diagram-type CLASS.

### T115. `!pragma teoz true`

Probe `r01-teoz-true.puml`:

```
@startuml
!pragma teoz true
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 115x138; data-diagram-type SEQUENCE.

Unclassed (teoz) output: 4 participant boxes (fill #E2E2F0).

### T116. `!pragma teoz false`

Probe `r02-teoz-false.puml`:

```
@startuml
!pragma teoz false
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=26.9659,font-size=14 'Bob')
```

### T117. `!pragma teoz` with no value

Probe `r04-pragma-novalue.puml`:

```
@startuml
!pragma teoz
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 115x138; data-diagram-type SEQUENCE.

Unclassed (teoz) output: 4 participant boxes (fill #E2E2F0).

### T118. An unknown pragma is accepted

Probe `r03-pragma-unknown.puml`:

```
@startuml
!pragma fooBar baz
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x130; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=33.0679,rx=2.5,sw=0.5) text(x=12,y=26.9659,font-size=14 'Alice')
participant-head#part2: rect(x=59.7859,y=5,width=40.1799,height=33.0679,rx=2.5,sw=0.5) text(x=66.7859,y=26.9659,font-size=14 'Bob')
```

### T119. teoz baseline for sequence_message_span

Probe `r05b-msgspan-base.puml`:

```
@startuml
!pragma teoz true
Alice -> Bob : hi
Bob -> Carol : a much longer label here
@enduml
```

`oracle.sh svg` exit 0; canvas 296x170; data-diagram-type SEQUENCE.

Unclassed (teoz) output: 6 participant boxes (fill #E2E2F0).

### T120. `!pragma sequence_message_span true` under teoz

Probe `r05-msgspan.puml`:

```
@startuml
!pragma teoz true
!pragma sequence_message_span true
Alice -> Bob : hi
Bob -> Carol : a much longer label here
@enduml
```

`oracle.sh svg` exit 0; canvas 272x170; data-diagram-type SEQUENCE.

Unclassed (teoz) output: 6 participant boxes (fill #E2E2F0).

Re-recorded 2026-10-15 on the picture oracle, 1.2026.8 / 149874a (plan
318, the version switch). The two versions differ here. 1.2026.3 drew
it 245 wide. Without the pragma, both draw it 296 wide, so the pragma
still narrows the diagram on 1.2026.8, by 24 rather than 51.

### T121. teoz honours `hide footbox`

Probe `r31-teoz-footbox.puml`:

```
@startuml
!pragma teoz true
hide footbox
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 115x104; data-diagram-type SEQUENCE.

Unclassed (teoz) output: 2 participant boxes (fill #E2E2F0).

### T122. teoz honours `maxMessageSize`

Probe `r30-teoz-maxmsg.puml`:

```
@startuml
!pragma teoz true
skinparam maxMessageSize 40
Alice -> Bob : hello world
@enduml
```

`oracle.sh svg` exit 0; canvas 122x156; data-diagram-type SEQUENCE.

Unclassed (teoz) output: 4 participant boxes (fill #E2E2F0).

### T123. teoz draws the ParticipantPadding banner too

Probe `r29-teoz-partpad.puml`:

```
@startuml
!pragma teoz true
skinparam ParticipantPadding 40
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0 on the 1.2026.10 jar; canvas 404x218; data-diagram-type SEQUENCE. Re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17); 1.2026.8 drew 392x160.

Warning banner drawn above the diagram, six lines: "'skinparam ParticipantPadding' is ignored: use a style instead" / "<style>" / "participant {" / "  Padding 40" / "}" / "</style>" (T138).

Unclassed (teoz) output: 4 participant boxes (fill #E2E2F0).

### T124. A stereotype-qualified key `participantBackgroundColor<<X>>`

Probe `r15-stereo.puml`:

```
@startuml
skinparam participantBackgroundColor<<X>> red
participant Alice <<X>>
Alice -> Bob : hi
@enduml
```

`oracle.sh svg` exit 0; canvas 110x168; data-diagram-type SEQUENCE.

```
participant-head#part1: rect(x=5,y=5,width=44.7859,height=52.1358,rx=2.5,sw=0.5) text(x=17.026,y=26.9659,font-size=14 '&#171;X&#187;') text(x=12,y=46.0339,font-size=14 'Alice')
```

### T125. teoz baseline for T122

Probe `r30b-teoz-maxmsg-base.puml`:

```
@startuml
!pragma teoz true
Alice -> Bob : hello world
@enduml
```

`oracle.sh svg` exit 0; canvas 155x138; data-diagram-type SEQUENCE.

Unclassed (teoz) output: 4 participant boxes (fill #E2E2F0).

### T126. Self-message baseline

Probe `r36b-self-base.puml`:

```
@startuml
Alice -> Alice : self
@enduml
```

`oracle.sh svg` exit 0; canvas 83x143; data-diagram-type SEQUENCE.

### T127. `style strictuml` with a self-message

Probe `r36-strict-self.puml`:

```
@startuml
skinparam style strictuml
Alice -> Alice : self
@enduml
```

`oracle.sh svg` exit 0; canvas 83x104; data-diagram-type SEQUENCE.


T128-T134 were run on 2026-10-04 by lane-puml-gaps-3a on `/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml` (1.2026.3 / 208af3a), directly and not through `oracle.sh`, each exit code read off the command with no pipeline after it. The participant `Bob` in each is the implicit one the message creates.

### T128. `show stereotype` alone changes nothing (T108's 113x168).

```
@startuml
show stereotype
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 113x168; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

### T129. `hide stereotype` then `show stereotype`: the last wins, the stereotype is drawn.

```
@startuml
hide stereotype
show stereotype
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 113x168; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

### T130. `show stereotype` then `hide stereotype`: hidden (T109's 110x130).

```
@startuml
show stereotype
hide stereotype
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 110x130; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

### T131. `hide stereotype` as the last line.

```
@startuml
participant Alice <<Svc>>
Alice -> Bob : hi
hide stereotype
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 110x130; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

### T132. `show circle` is accepted and changes nothing.

```
@startuml
show circle
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 113x168; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

### T133. `show members` is accepted and changes nothing.

```
@startuml
show members
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 113x168; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

### T134. `show empty description` is accepted and changes nothing.

```
@startuml
show empty description
participant Alice <<Svc>>
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 113x168; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 


T135-T137 were run on 2026-10-04 by lane-puml-07b, directly on `/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml -tsvg -pipe` (1.2026.3 / `208af3a`), not through `oracle.sh`, each exit code read off the command. Every source is the base below with one hide line (two where marked) inserted after `@startuml`. Each exits 0 with data-diagram-type SEQUENCE. The base draws `«S»` over Alice and `«T»` over Bob, in head and footbox: 4 stereotype texts, canvas 110x168. Hiding the stereotypes gives 110x130 with none (T109's figures).

```
@startuml
participant Alice <<S>>
participant Bob <<T>>
Alice -> Bob : hi
@enduml
```

### T135. A qualified `members`, `circle` or `empty ...` hide is accepted and changes nothing

| inserted | exit | canvas | stereotype texts |
|---|---|---|---|
| `hide Alice members` | 0 | 110x168 | 4 (all) |
| `show Alice members` | 0 | 110x168 | 4 (all) |
| `hide empty members` | 0 | 110x168 | 4 (all) |
| `show empty members` | 0 | 110x168 | 4 (all) |
| `hide Alice circle` | 0 | 110x168 | 4 (all) |
| `hide "Long Name" members` | 0 | 110x168 | 4 (all) |
| `hide Alice <<S>> members` | 0 | 110x168 | 4 (all) |
| `hide empty methods` | 0 | 110x168 | 4 (all) |

### T136. A qualified `stereotype` hide hides every stereotype: the qualifier does not narrow it

`hide <<S>> stereotype` hides Bob's `«T»` as well as Alice's `«S»`; `hide Zed stereotype` names nobody in the diagram and hides both.

| inserted | exit | canvas | stereotype texts |
|---|---|---|---|
| `hide <<S>> stereotype` | 0 | 110x130 | 0 |
| `hide Alice stereotype` | 0 | 110x130 | 0 |
| `hide empty stereotype` | 0 | 110x130 | 0 |
| `hide Zed stereotype` | 0 | 110x130 | 0 |
| `hide Alice Bob stereotype` | 0 | 110x130 | 0 |

### T137. A qualified `show stereotype` shows every stereotype again, and alone changes nothing

| inserted | exit | canvas | stereotype texts |
|---|---|---|---|
| `show <<S>> stereotype` | 0 | 110x168 | 4 (all) |
| `hide stereotype` then `show <<S>> stereotype` | 0 | 110x168 | 4 (all) |
| `hide stereotype` then `show Alice stereotype` | 0 | 110x168 | 4 (all) |

So in a sequence diagram the qualifier of `CommandHideShowByGender` -- names, `<<stereotypes>>`, `empty` -- is ignored, and only the portion word decides: `stereotype(s)` hides or shows every stereotype, and the rest change nothing.

### T138. The warnings banner, and which spellings of `ParticipantPadding` and `padding` raise it

Re-recorded from 1.2026.10, plan 1354 M5a (2026-11-17): every row below re-run on the 1.2026.10 jar (`a00eddaf`) through `oracle.sh svg` under heavyslot, every probe exit 0, its source the base with the inserted lines below; git holds the 1.2026.8 record (measured 2026-10-15, plan 318, lane-puml-pre). Java @ a00eddaf: `CommandSkinParam` adds a warning only when the one-line command's NAME `equalsIgnoreCase` `ParticipantPadding` (`skinparamlocked` too: it is the same command), as six lines carrying the value: `'skinparam ParticipantPadding' is ignored: use a style instead` / `<style>` / `participant {` / `  Padding N` / `}` / `</style>`. Its `padding` warning is commented out (upstream 32a0d927). `CommandSkinParamMultilines` adds none. `DiagramChromeFactory.addWarnings` draws them (`WarningBannerBlock`), inside the legend, title and frame chrome; `Pragma` keeps them in a `LinkedHashSet`, and a `Warning` is equal to another only when every line is, so two values warn twice.

Re-recorded from 1.2026.10 for the same change, each re-run on the jar and pasted from that run: in 08-layout.md, T180 p23 and T197 t197f and t197l (each one's 1.2026.8 run reproduced byte for byte first), with a dated note under T163 and the three headings; in this file, T123 (re-run: 404x218, six lines), the rows for `ParticipantPadding N` and `Padding N` and the 1.2026.3-against-1.2026.8 note on `Padding N`. T22 is left as it is: its scenario holds it to 1.2026.3's classic SVG, as parse evidence.

Base: `participant Alice` / `participant Bob` / `Alice -> Bob : hello world` / `Bob --> Alice : ok`, plain 155x170, Alice's head at 10,10, 44.786x33.068.

| inserted | canvas | banner | geometry |
|---|---|---|---|
| none, or `!pragma teoz true` | 155x170 | none | -- |
| `skinparam ParticipantPadding N`, N = 0, 40, 200; `participantpadding 40`; `participantPadding 40`; after the messages; written twice with one value; under teoz | 404x250 | one: six lines | none: everything 79.844 lower |
| `skinparam ParticipantPadding 40` then `7` | 404x330 | two: twelve lines | none: everything 159.688 lower |
| `skinparam sequenceParticipantPadding 40`, `sequence_participant_padding 40`, `skinparam sequence { ParticipantPadding 40 }`, `skinparam { ParticipantPadding 40 }` | 155x170 | none | none |
| `skinparam padding 0` | 155x170 | none | none |
| `skinparam padding N`, `Padding N` | 175x210 at 5, 315x490 at 40 | none | heads 2N wider and taller (Alice 54.786x43.068 at 5), rows 2N taller, labels N in |
| `skinparam { Padding 40 }` | 315x490 | none | as `padding 40` |
| `skinparam sequencePadding 40`, `sequence.Padding 40`, `skinparam sequence { Padding 40 }`, `skinparam participant { Padding 40 }` | 155x170 | none | none |
| `<style> participant { Padding 40 } </style>` (control) | 247x302 | none | Alice's head 110.786x99.068 |

On the two-page glyphs base of `oracle/skinparam-noop-glyphs` (every glyph kind, a note of each shape, a self-message, a `newpage`), the six banner-free spellings at 40 draw the plain SVG on both pages (`oracle/partpad-glyphs-*.svg`). The bare one-line key draws the banner on both pages (413x536 against 413x457; page 2 413x321 against 413x241).

The banner, on `A -> B : hello` (plain 97x138), read off the fixtures `oracle/banner-*.svg`:

```
skinparam ParticipantPadding 40           canvas 404x218
rect x=8 y=8 w=383.271 h=74.844 rx=2.5 fill=#FFC stroke=#FD8 3
text x=15 y=18.641 fs=10 monospace textLength=373.271 "'skinparam ParticipantPadding' is ignored: use a style instead"
five more lines 11.641 apart; "  Padding 40" drawn as "Padding 40" at x=27.041
heads at y 89.844 (plain 10); x unchanged

+ skinparam padding 0, either order       canvas 404x218: the same banner, padding adds nothing
skinparam padding 0 alone                 canvas 97x138: no banner
ParticipantPadding 4 then 9               canvas 404x298: two six-line warnings, 10 apart
ParticipantPadding 4 twice                canvas 404x218: one

six participants, A -> F long label       canvas 451x218
rect w=430.412: the diagram (440.412 wide, margins out) is the wider

+ legend (bottom)                         canvas 404x272
+ legend top                              banner rect at y 62.068 below the legend

scale 2                                   canvas 808x436: everything doubled
monochrome true                           fill #F9F9F9 stroke #DDD; reverse: #060606, #222, text #FFF
```

So: the block is the widest line (10-pt monospace, leading spaces included) + 20 wide, and its lines + 10 tall, with 10 more between two warnings; the rect is 3 in, as wide as the block or the diagram, whichever is wider, less 10, and 5 shorter than the block; each line is 10 in, drawn without its leading spaces and moved right by their width, its baseline 2 + the lines so far down; the diagram is drawn the block's height lower at the same x; a legend is placed around the two. The SVG writes a monospace text's spaces as NBSP; a label's stay spaces. `skinparam handwritten` warns too, drawn handwritten (measured on 1.2026.8 only; the shard refuses the key).

### T139. 1.2026.8: `skinparam padding N` pads every text block by N

Measured 2026-10-15 (plan 318, lane-puml-padding) on the 1.2026.8 jar (`149874a`), with the oracle's fonts.conf. The probes use the block form `skinparam {` / `Padding N` / `}`, which pads and draws no banner (T138). N = 0, 5 and 40 on every construct, and 0.5, 1.0, 2.5 and 7.25 on six of them; every probe exits 0 as a SEQUENCE diagram.

Java: `SkinParam.getPadding()` (`SkinParam.java:1147-1150`) reads `padding` as a number, 0 if it is not one (`getAsDouble`, `:1158-1164`), and is read by nobody in the sequence renderer but `Display.getCreole` (`Display.java:692-700`), which wraps every creole text in `new SheetBlock1(sheet, maxMessageSize, padding, …)`. So every text drawn through creole is a block 2N wider and 2N taller than its text, the text N in from the block's left and top. A display that is one empty line is a `TextBlockEmpty` (`AbstractTextualComponent.java:86-87`), not creole, and is not padded. The banner (T138) is a `UText`, and is not padded either.

Every consequence measured, N = 5 unless said:

| construct | at N | |
|---|---|---|
| a head, every kind (participant, actor, boundary, control, entity, database, collections, queue), stereotyped or not | 2N wider and 2N taller; the name N further in and down; a glyph kind's name centred as before | `A` 22.946 x 33.068 -> 32.946 x 43.068 |
| a message label, one line or several | its row 2N taller, the text N further right and down; lines 17.706 apart as before (padded once, not per line) | `hello` +10 right of its lifeline's +5 |
| a numbered label | the number and the text padded as two blocks (`createMessageNumber`): the number N in, the text 3N further right | `1` at +12, `x` at +33.842 (+18.842 at 0) |
| an unlabelled message, `A -> B :` | not moved | the arrow 14 below the lifeline's top at 0 and 5 |
| a note of every shape, attached or not | 2N wider and taller, the text N in | `note left : nl` 32 x 27 -> 42 x 37 |
| `note over A :`, a block of one blank line | not padded (one empty line) | same box at 0 and 5 |
| a ref | the keyword's tab and the text's block each 2N larger: the tab 2N wider and taller, the frame 4N taller, `ref` and the text N in | 63.392 x 44.05 -> 73.392 x 64.05 |
| a group | the tab 2N wider and taller and its keyword N in; the `[comment]` N in, and its room below the tab grows with it, so the body starts 4N − 0.018 lower; an `else` label's row 2N taller, the label N in | `group g [lbl]`: 19.982 at N = 5 |
| a divider | the box 2N wider and taller, the text N in, centred as before | 36.552 x 25.706 -> 46.552 x 35.706 |
| a delay, with a label or bare | the row 2N taller; a label N lower, centred as before | 42.982 -> 52.982; `...` 10 taller |
| a gap, `\|\|\|` or `\|\|45\|\|` | not moved | |
| a box title | 2N taller: the heads under it 2N lower, the title N lower, centred; a box with no title, no block | |
| a legend | 2N wider and taller, the text N in | 25.344 x 29.068 -> 35.344 x 39.068 |

N = 0 (`padding 0`, `00`) is the plain picture. A fractional N pads by that fraction (0.5, 2.5, 7.25 measured; a note's outline is truncated to whole units as it always is). The one-line `skinparam padding N` draws the same and its banner (T138), on every page. Not measured: padding beside `MinClassWidth`, `SequenceMessagePadding` or `SequenceMessageMargin`, each of which also sizes a text's box, and a negative or non-numeric value; the shard refuses those by name. Fixtures: `spec/fixtures/render/oracle/padding-*.svg`.

### T140. 1.2026.8: `defaultTextAlignment` aligns each line of a box title

Measured 2026-11-06 (plan 318 BOXTITLECENTRE, lane-puml-boxtitle) on the 1.2026.8 jar (`149874a`), with the oracle's fonts.conf. Every probe exits 0 as a SEQUENCE diagram.

Java, at `149874a`: `defaultTextAlignment` sets the root style's `HorizontalAlignment` (`FromSkinparamToStyle.java:155`). The `box` style sets none of its own (`plantuml.skin:172-177`), so a box title inherits the root's, which is left by default (`plantuml.skin:12`). `ComponentRoseEnglober` builds the title as one text block with that alignment (`AbstractComponent.java:133`, `AbstractTextualComponent.java:81-91`) and draws the block centred over the frame (`ComponentRoseEnglober.java:69`). So the block always sits centred, and each line is aligned within it. The block is as wide as the widest line.

Probe `box "Wide first line\nnarrow"` / `participant A` / `end box` / `A -> B : m`, teoz, under each value:

| `defaultTextAlignment` | `Wide first line` x | `narrow` x |
|---|---|---|
| none, `left` | 28 | 28 |
| `center`, `Center`, `CENTER` | 28 | 49.208 |
| `right`, `RIGHT` | 28 | 70.416 |
| `centre`, `middle` | 28 | 28 |

Under `center`, each line sits at the block's left plus (the widest line's width − its own) / 2, measured at the line's own size:
- `box "API Application\n<size:12>[container]</size>"` draws `[container]` at 44.187, which is 28 + (98.131 − 65.757) / 2.
- A narrower first line is the one that moves: `box "Back end\n<size:12>[container]</size>"` draws `Back end` at 31.624 and `[container]` at 28.
- With three lines, `a\nmuch wider middle line\nbc` draws them at 106.204, 34.629 and 102.53.
- A one-line title is its own widest line and does not move.
- Stereotypes on the box (`<<container_boundary>><<boundary>>`) change nothing here.

C4_Sequence sets `center` and writes every boundary's title in two lines. Participant names, displays and stereotypes are centred whatever the key, by both.

The shard:
- draws `center` (`Creole.stacked`'s `centre`, from `BoxFrame#drawn`);
- refuses `right` by name, as it refuses `defaultTextAlignment right` everywhere;
- refuses `centre` and `middle`, which 1.2026.8 reads as left.

Fixtures: `spec/fixtures/render/oracle/box-title-*.svg`.

### T141. 1.2026.8: `defaultFontColor` and `<element>FontColor` colour the chrome wherever they are written

Measured 2026-11-07 (plan 318, lane-puml-chromecolor) on the 1.2026.8 jar (`149874a`), with the oracle's fonts.conf, file mode. Every probe exits 0 as a SEQUENCE diagram. Each probe is one chrome line (`title T`, `header H`, `footer F` or `caption C`), `participant A` and `A -> B : m`, with the skinparams placed as the table says. `D` is `skinparam defaultFontColor #FF0000` and `K` is the element's own key at `#00AA00`: `titleFontColor`, `headerFontColor`, `footerFontColor` or `captionFontColor`.

Java, at `149874a`: `DiagramChromeFactory` draws each chrome line with the style `root.document.<element>` (`DiagramChromeFactory.java:368`, `:388`, `:414`, `:425`). `FromSkinparamToStyle` sends `defaultFontColor` to `root`'s `FontColor` (`:157`) and each `<element>FontColor` to `document.<element>`'s (`addConFont`, `:87-89`, `:170`). The chrome is built after the whole diagram is read, so it sees every key, wherever it was written. `defaultFontSize` goes to `element` (`:91`), which is not in the chrome's signature, so it never reaches the chrome.

The colour each chrome line draws in, the same for all four elements:

| skinparams, in source order | chrome |
|---|---|
| none | `#000` for the title and caption, `#888` for the header and footer |
| `D`, then the chrome line | `#F00` |
| the chrome line, then `D`, then the participants | `#F00` |
| the chrome line and the participants, then `D` | `#F00` (the participants stay `#000`) |
| `K`, then the chrome line | `#0A0` |
| the chrome line and the participants, then `K` | `#0A0` |
| `D`, `K` | `#0A0` |
| `K`, `D` | `#F00` |
| the chrome line, `D`, `K` | `#0A0` |
| the chrome line, `K`, `D` | `#F00` |
| `K`, the chrome line and the participants, then `D` | `#F00` |
| `D`, the chrome line and the participants, then `K` | `#0A0` |
| `skinparam defaultFontColor red` | `#F00` |
| `monochrome true` | unchanged: `#000`, and `#888` is already grey |
| `monochrome true` with `D`, in either order | `#4C4C4C` |
| `monochrome true`, `K` | `#636363` |
| `monochrome reverse` | `#FFF` for the title and caption, `#777` for the header and footer |
| `monochrome reverse` with `D` | `#B3B3B3` |
| `participantFontColor #0000FF` | unchanged (the participants are `#00F`) |
| `defaultFontSize 20`, first or last | unchanged, and the size stays 14 (title, caption) or 10 (header, footer) |
| `RoundCorner 20` | unchanged (the chrome has no border) |
| `defaultFontName Hack` | unchanged colour; the chrome is drawn in Hack (refused by ruling J1) |
| `K` as `transparent`, `none` or `background` | no `<text>` and no `<g class="…">` for that line; the canvas is the same size as with the line coloured |
| `D`, then `K` as `transparent` | nothing written |
| `K` as `transparent`, then `D` | `#F00` |
| `monochrome true`, `K` as `transparent` | nothing written |
| `D` as `transparent`, `none` or `background` | nothing written for the chrome, nor for any other text in the diagram; the canvas is unchanged |

So between `D` and `K`, the last one written wins, and either one reaches the chrome from any line. A two-line `title` / `end title` block takes `D` on both lines. A newpage's title (08 C6) takes `D` and `titleFontColor` as the first page's title does, including when the key is written after the `newpage`. A colour that reads as no paint (`Colour.parse`'s `transparent`, `none` and `background`) removes the line from the SVG and keeps its room, on a two-line block and a newpage's title too (burl-support F1, probe a19).

The shard draws each chrome line in the `Skin` role `{<element>, FONT}`, which `defaultFontColor` reaches as a root key (`skin.cr`, `ROOT`). The four `<element>FontColor` keys are drawn. The other chrome font keys (`<element>FontSize`, `FontStyle`, `FontName`) stay refused (08 C8). For the chrome, `skin_position.tsv` classes the four keys `global`. It classes `defaultFontColor` `partial`, which is global for the chrome. A `D` written after a participant or a message is still refused, because it would colour them only from its line onward. A `D` written after the chrome line alone draws. A chrome line with no paint is laid out and not written (`Draw.chrome`). Any other text whose colour is no paint, by `D` or by its own element's font key, is laid out and not written either (`Draw.text`), as 1.2026.8 does: every other byte of its page, the viewBox included, is the coloured page's. An OpenIconic icon in such a run is the exception: 1.2026.8 still writes its path, at the same points, with `fill="none"` (plan 318, lane-puml-nofill; fixtures `spec/fixtures/render/oracle/nofill-*.svg`). Probes and verdicts: plantuml.burl note 55 (under note 34), lane-puml-chromecolor. Fixtures: `spec/fixtures/render/oracle/chrome-col-*.svg`.

### T142. 1.2026.8: C4's sprite declarations draw nothing

Measured 2026-11-07 (plan 318, note 1191 B1, lane-puml-c4small) on the 1.2026.8 jar (`149874a`), with the oracle's fonts.conf, locale and `user.home`, as judge.sh pins them.

Java, at `149874a`: `CommandSpriteStdlib` reads `sprite $NAME #lib#name` and stores the sprite on the diagram (`system.addSprite`). Nothing is drawn until a text names it as `<$NAME>`.

Every C4 expansion declares the same four:

```
sprite $person #c4#c4_context:person
sprite $person2 #c4#c4_context:person2
sprite $robot #c4#c4_context:robot
sprite $robot2 #c4#c4_context:robot2
```

| probe | SVG against the same page without the lines |
|---|---|
| the four, on a page with a title, a box, a stereotyped actor, autonumber, an activation, notes, an `alt`, an hnote, an rnote, a divider, `\|\|\|`, `...`, a return and a legend, teoz and classic | the same |
| `sprite $foo #c4#c4_context:person` (another alias) | the same |
| one declaration between two messages | the same |
| `sprite $p #c4#c4_context:nosuch` | the same |
| the four, then `participant "<$person>" as P` | a 52x52 `<image>` in the head |

"The same" means byte for byte, less the embedded source and each `data-source-line`, which count lines.

The shard:
- reads the four as `SpriteDecl` (`skinparam.cr`) and draws nothing for them;
- refuses any other `sprite` line, `nosuch` included, as not sequence-diagram syntax;
- refuses a use, `<$person>`, where it is written, as creole or an escape.

Fixtures: `spec/fixtures/render/oracle/sprite-decl-*.svg`, with `c4-decl-base`.

2026-11-07, lane-puml-c4sprite: a use in a participant's name is drawn
now, as 11 S15 says (transcript 11 T15). Elsewhere it is refused, each
place by its own name.

### T143. 1.2026.8: C4's two `<style>` blocks each colour one text

Measured 2026-11-07 (note 1191 C, lane-puml-c4small), as T142.

The blocks, as C4 writes them:

```
<style>
referenceHeader {
  fontcolor white
}
</style>
<style>
sequenceDiagram {
  delay {
    FontColor #444444
  }
}
</style>
```

| probe | what changes |
|---|---|
| both, on T142's page (a bare `...`, no ref), teoz and classic | nothing |
| `referenceHeader`, with `ref over A, B : r` | the `ref` header text, `#000` to `#FFF` |
| `delay`, with `ref over A, B : r` | nothing |
| `delay`, with `...5 minutes later...` | the delay's text, `#000` to `#444` |
| `referenceHeader`, with `...5 minutes later...` | nothing |

No geometry moves in any of them.

The shard:
- reads the two blocks as `StyleBlock` (`skinparam.cr`) when each line, trimmed, is exactly C4's and the block closes on `</style>`;
- draws nothing for a block where its text is missing;
- refuses `referenceHeader` with a ref, and `delay` with a delay that has text, by name, until the colours are drawn;
- still refuses every other `<style>` block whole (G4), C4's spelt with another case or value included.

Fixtures: `spec/fixtures/render/oracle/style-c4*.svg`, with `c4-decl-base`, `style-c4-ref-base` and `style-c4-delay-base`.

### T144. 1.2026.8: a head's stereotype font size

Measured 2026-11-07 (note 1191 A, lane-puml-c4small), as T142.

Java, at `149874a`: `FromSkinparamToStyle.addMagic` (`FromSkinparamToStyle.java:270-284`) maps each participant kind's `<kind>StereotypeFontSize` to `FontSize` on the style {`stereotype`, kind}, and `sequenceStereotypeFontSize` to every kind's.

Base: `participant P <<container>>`, `actor A <<person>>`, `database D <<container>>`, `queue Q <<component>>`, `participant N`, three messages. Canvas 416x330, every stereotype at 14.

| skinparams, in order | canvas | P's `«container»` |
|---|---|---|
| `participantStereotypeFontSize 12` | 406x330 | 12 |
| `sequenceStereotypeFontSize 12` | 375x324 | 12, and all four at 12 |
| the four kinds' keys at 12 | 375x324 | the same SVG as the line above |
| `sequenceStereotypeFontSize 20` | 538x346 | 20 |
| `sequenceStereotypeFontSize 20`, then `participantStereotypeFontSize 12` | 497x346 | 12 |
| `participantStereotypeFontSize 12`, then `sequenceStereotypeFontSize 20` | 538x346 | 20 |
| `skinparam participant { StereotypeFontSize 12 }`, then `sequenceStereotypeFontSize 20` | 538x346 | 20 |
| `sequenceStereotypeFontSize 20`, then the same block | 497x346 | 12 |
| `hide stereotype` and the four kinds' keys | 203x292 | the same SVG as `hide stereotype` alone |
| `participantStereotypeFontSize 12.5` | 991x542 | 125 |

On `participant P <<container>>` and `actor A <<person>>`:

| skinparams, in order | P's stereotype | P's name |
|---|---|---|
| `participantFontSize 20`, then `participantStereotypeFontSize 12` | 12 | 20 |
| `participantStereotypeFontSize 12`, then `participantFontSize 20` | 20 | 20 |
| `defaultFontSize 20`, then `participantStereotypeFontSize 12` | 12 | 20 |
| `participantStereotypeFontSize 12`, then `defaultFontSize 20` | 20 | 20 |
| `participantStereotypeFontSize 0`, `-3`, `x` | 0, 3, 14 | 14 |
| `participantStereotypeFontSize<<container>> 9` | 9 | 14 |

`sequenceStereotypeFontSize 20` sizes a boundary's, a control's, an entity's and a collections' stereotype too, and each of those kinds' own keys moves its head. It changes nothing on a box's stereotype, or on a head with none.

**A key reaches only the heads declared after it** (burl-support's o09 and o10, then the pairs below, 2026-11-07):
- `participant X <<st>>`, `participant Y`, `X -> Y : m`, then `participantStereotypeFontSize 22`: «st» at 14, canvas 90x176, as with no key.
- `participant X <<st>>`, then the key at 22, then `participant Y <<s2>>`: X's at 14, Y's at 22.
- For each ordered pair of the four keys, one at 24 before `participant X <<sx>>` and the other at 9 between it and `participant Y <<sy>>`: X's stereotype is 24 and Y's is 9, all 12 pairs.
- `create participant X <<st>>` counts from its own line: the key before it sizes X, the key after it does not.
- A re-declaration, `participant X <<st>>` again after the key, keeps X's first position: 14.
- `<kind>FontSize` and `defaultFontSize` reach the name the same way: written between X and Y, they size Y's name and leave X's at 14.

So a stereotype line is drawn at the last of `<kind>StereotypeFontSize`, `sequenceStereotypeFontSize`, `<kind>FontSize` and `defaultFontSize` written before its head was declared, and at 14 with none. The two stereotype keys leave the name's size alone.

The shard:
- draws that rule (`FontSizes.stereotype_size`, `render/heads.cr`), counting elements rather than source lines, since every line an `!include` makes carries the include's line. Because it does, a stereotype key written after a head is drawn, not refused (`SkinPosition.honours`);
- sizes the name from the last `<kind>FontSize` or `defaultFontSize` in the whole diagram (`FontSizes.size`), so it refuses one written after a head by name (`SkinPosition`, row `positional` in `render/skin_position.tsv`);
- refuses any value that is not a whole number above 0, by name, as for the other font sizes;
- refuses a stereotype-qualified key by name.

Fixtures: `spec/fixtures/render/oracle/stereo-size-*.svg`.

### T145. 1.2026.8: C4's per-tag rectangle and person keys draw nothing

Measured 2026-11-08 (plan 318, c4-c-tags, lane-puml-c4tags), as T142.

C4's `AddElementTag("v1", $bgColor="#d73027", $fontColor="#ffffff")` writes one block per kind it styles, each with the same three keys:

```
skinparam rectangle<<v1>> {
    StereotypeFontColor #ffffff
    FontColor #ffffff
    BackgroundColor #d73027
}
```

It writes them for `rectangle`, `database`, `queue`, `person`, `actor`, `participant` and `sequencebox`. The last five already have meanings here: `participant<<v1>>`, `actor<<v1>>`, `database<<v1>>` and `queue<<v1>>` style a head tagged `<<v1>>` (measured 2026-10-11, `render/skin.cr`'s header), and a box's are `BOX_STEREO_IGNORED`'s. The keys under `rectangle<<v1>>` and `person<<v1>>` style nothing:

| probe | SVG against the same page without the lines |
|---|---|
| each of `BackgroundColor`, `FontColor`, `StereotypeFontColor` and `BorderColor`, alone at `#ff0000`, under `rectangle<<v1>>` and under `person<<v1>>`, over `participant u <<v1>>` and one message | the same, 8 of 8 |
| the same 8, over an actor, database, queue, participant, collections, entity, boundary and control each tagged `<<v1>>`, a `<<v1>>` box and a note | the same, 8 of 8 |
| both blocks, all four keys at contrasting colours, before the heads | the same |
| the eight keys written one per line after the heads, `rectangle<<V1>>` and `Rectangle<<v1>>` among them | the same |
| `skinparam participant<<v1>>BackgroundColor #ff0000` (a control) | the participant's fill moves |
| `skinparam actor<<v1>>BackgroundColor #ff0000` (a control) | the actor's fill moves |

"The same" means byte for byte, less the embedded source and each `data-source-line`.

The shard ignores the four keys under `rectangle<<S>>` and `person<<S>>`, for any stereotype S (`Skin::C4_TAG_IGNORED`). Every other key under a tagged rectangle or person stays refused by name, as do the untagged keys `C4_IGNORED` does not list.

Fixtures: `spec/fixtures/render/oracle/tag-ignore-*.svg`.

### T146. 1.2026.8: a message's stereotype, and the `arrow<<S>>Color` that styles it

Measured 2026-11-08 (plan 318, c4-c-tags, lane-puml-c4tags), as T142.

C4's `AddRelTag("async", $textColor="green", $lineStyle=DashedLine())` writes

```
skinparam arrow<<async>> {
    Color ;text:green;line.dashed
}
```

and `Rel(u, s, "Uses", $tags="async")` writes `u -> s <<async>> : **Uses**`.

**The stereotype draws nothing of its own.** `u -> s <<async>> : hi` and `u -> s <<a>><<b>> : hi` are byte for byte `u -> s : hi`, and `u -> s <<async>>` is `u -> s` (the two plain pages differ, as a control). `s<<async>>`, with no space, draws the same arrow and label (read off the page, not compared byte for byte). On a message to the diagram's edge (`u ->] <<a>>`, `[-> u <<a>>`) it is a syntax error.

**The key styles only messages written with its tag, from its line onward.** Base: `participant u`, `participant s`, then the lines shown.

| lines | the tagged arrow's shaft | its head | its label |
|---|---|---|---|
| `arrow<<async>>Color #ff0000`, `u -> s <<async>> : hi`, `s -> u : back` | `#F00` | `#F00` | `#000`; `back` all default |
| `arrow<<async>>Color ;text:green` | `#181818` | `#181818` | `#008000` |
| `arrow<<async>>Color ;line.dashed` | dash `7,7` | solid | `#000` |
| `arrow<<a>>Color ;line.dotted` | dash `1,3` | solid | `#000` |
| `arrow<<a>>Color #00f;line.bold` | width 2 | width 1 | `#000` |
| `arrow<<a>>Color red;text:blue;line.dotted` | `#F00`, `1,3` | `#F00` | `#00F` |
| `arrow<<sync>>Color #ff0000` | default | default | default |
| `u -> s <<async>> : hi`, the key, `s -> u <<async>> : back` | `hi`'s default, `back`'s `#F00` | the same | |
| `arrow<<ASYNC>>Color #f00` | `#F00` | `#F00` | |

**Each part is read on its own**, the last key written for it winning: `#f00` then `;text:green` draws both; `;line.bold` then `;line.dashed` draws width 2 dashed, and `;line.dotted` then `;line.bold` width 2 at `1,3`; `;line.dashed` then `;line.dotted` draws `1,3`; `#f00;text:blue` then `#0f0` draws `#0F0` with `#00F` text. With no colour part the arrow keeps the unqualified `ArrowColor`: `#F00` under `arrowColor #f00`, and C4's `#666666` in C4. A tag's text beats `ArrowFontColor`, which still colours an untagged message.

**On `<<a>><<b>>`, each part comes from the key written last of those that set it, whichever label the message names first.** `<<b>>` blue then `<<a>>` red: `<<a>><<b>>` and `<<b>><<a>>` are both red. `<<a>>` `#f00;text:#0f0` then `<<b>>` `#00f`: both blue with green text. `<<a>>` red and `<<b>>` `;text:green`: red with green text, in either order of the keys. A key `arrow<<a&b>>Color` names both labels: it colours `<<a>><<b>>` and not `<<a>>`, and beats `arrow<<a>>Color` written after it.

Re-recorded from 1.2026.10, plan 1354 M8 (2026-11-17): the paragraph above was re-run on the 1.2026.10 jar at `a00edda`. On 1.2026.8 each part came from the first label that set it (`<<a>>` red and `<<b>>` blue: `<<a>><<b>>` red, `<<b>><<a>>` blue), and an `&` key coloured nothing.

**Against the arrow's own style:**
- `-[#00f]->` beats the tag's colour; the tag's dash and text still apply.
- The tag's dash beats `-->`'s 2,2, `-[dotted]->`'s, and `ArrowStyle`'s (`dotted` under `;line.dashed` is `7,7`; `dashed` under `;line.dotted` is `1,3`). With no dash part, `ArrowStyle dashed` stays `7,7`, and `-[dotted]->` 2,2.
- `line.bold` is width 2 under `arrowThickness 3` and `0.5`; without it the shaft keeps `arrowThickness` (3, dashed).
- A self-message's three legs take the colour and `line.bold`'s width 2, and never the tag's dash: solid on `->`, 2,2 on `-->`.
- `->>`'s two barbs take the colour and width 2. `->x`'s two cross strokes take the colour and stay 2 wide. `<->` takes it at both heads.
- The label's runs all take `text:`: the autonumber `1`, bold runs, and each word under `maxMessageSize`. A `<color:blue>` run stays blue (the shard refuses creole colour in a label, as before).
- Multicast `u -> s & t <<a>>`: both arrows. A parallel `& s -> t <<a>>`, a slanted `->(10)`, and one with `++`: styled. A `return` from a tagged message: untagged.
- Teoz draws all of it the same. Under `monochrome true`, `#f00` is `#4C4C4C` and green text `#4B4B4B`.

**Read as nothing:** `TEXT:green;LINE.DASHED` (only the colour drew), `line.wavy`, `back:yellow`. `#f00 ; text:green ; line.dashed`, with spaces, drew a white `#FFF` arrow.

The shard:
- draws a stereotype with no key as the message without it;
- reads `arrow<<S>>Color` as `[#c][;text:C][;line.dashed|line.dotted|line.bold]`, each part on its own, from the keys written before the message whose labels the message carries, the key naming the most labels first and then the newest (`ArrowTag`, `Skin.applying`), and draws it as above (`Paints#tagged_arrow`, `Paints#arrow_font`);
- refuses by name any other part, a part in capitals, a space anywhere in the value, and every other key under `arrow<<S>>` (`FontColor`, `Thickness`, ...);
- refuses a tag on an arrow with a circle end, on a half head (`-\`, `-/`, `-\\`), and `line.bold` on an arrow with a cross end: not measured.

Fixtures: `spec/fixtures/render/oracle/arrow-tag-*.svg`.


## Where burl differs

### From `CONFORMANCE.md` (skinparam section, copied at `3c46edd5`; `CONFORMANCE.md` now carries the rows as `7e970ed0` left them)

| The rule | This shard | Asserted by |
|---|---|---|
| `skinparam key value` sets one parameter | Recorded in `#skinparams`, in source order | `separates the layout-affecting skinparams from the cosmetic ones` |
| Only some of them change layout | `Skinparam#layout?` against a short explicit list; everything else is read and changes no geometry | `separates the layout-affecting skinparams from the cosmetic ones` |
| `skinparam name { ... }` sets several with a shared prefix | Flattened to `namekey` -- which is what PlantUML's own flat form spells | `flattens a skinparam block into prefixed keys` |
| `hide footbox` removes the repeated participant boxes at the bottom | `#footbox?` | `reads the hide footbox directive` |
| `hide`/`show` of anything else | Refused by name | not yet |
| What each layout skinparam *does* to geometry | Nothing in the parser: the list says which ones a renderer must not ignore. The renderer (plan 318 slice 6) draws each of the 22 geometric rows as the oracle does, or refuses it by name | `draws or refuses by name each of 07's 22 geometric rows` |

The last row is what this document answers. The *Parameter table* in
Semantics is the meaning.

### Measured against the parser before the fixes

The parser was measured with a scratch driver that calls
`PlantUML.parse` on the same probe files and prints each element. It
was built from a copy of `src/` in the probe directory; the tree was
not touched. Its output (B-numbers) is quoted where it is used below.
**This is the parser at `3c46edd5`, before `7e970ed0`**: the Status
columns of the next two tables say what each row is now.

| # | Probe | burl parser output |
|---|---|---|
| B1 | `p34-block` | `Skinparam sequenceMessageAlign="right" layout=true` |
| B2 | `p35-nested` | `renderable=false`; `Unsupported` on lines 2, 3, 5, 6, 7 (`skinparam {`, `sequence {`, `MessageAlign right`, `}`, `}`) |
| B3 | `r37-skinparam-noname` | `Unsupported line=2 "skinparam {"`, `Unsupported line=3 "sequenceMessageAlign right"`, ... |
| B4 | `p38-partpad-block` | `Skinparam sequenceParticipantPadding="40" layout=false` |
| B5 | `p09-partpad` | `Skinparam ParticipantPadding="40" layout=true` |
| B6 | `q14-seqpartpad` | `Skinparam sequenceParticipantPadding="40" layout=false` |
| B7 | `p32-align-full` | `Skinparam SequenceMessageAlignment="right" layout=false` |
| B8 | `p33-align-underscore` | `Skinparam sequence_message_align="right" layout=false` |
| B9 | `s02-arrowthick-flat` | `Skinparam ArrowThickness="4" layout=false` |
| B10 | `p10-arrowthick` | `Skinparam sequenceArrowThickness="4" layout=true` |
| B11 | `p48-wrapmsgwidth` | `Skinparam wrapMessageWidth="40" layout=false` |
| B12 | `p24-minclass` | `Skinparam MinClassWidth="100" layout=false` |
| B13 | `p23-msgpad` | `Skinparam SequenceMessagePadding="10" layout=false` |
| B14 | `p21-dpi` | `Skinparam dpi="192" layout=false` |
| B15 | `q27-skin-footbox` | `footbox=true`; `Skinparam footbox="hide" layout=false` |
| B16 | `p12-strict` | `footbox=true`; `Skinparam style="strictuml" layout=true` |
| B17 | `r13-block-oneline` | `renderable=true`; `Skinparam sequence="{ MessageAlign right }" layout=false` |
| B18 | `p36-locked` | `Unsupported line=2 "skinparamlocked sequenceMessageAlign right"` |
| B19 | `q23-footbox-off` / `q26-hidefootbox` | `Unsupported line=2 "footbox off"` / `"hidefootbox"`, `footbox=true` |
| B20 | `q32-hide-unlinked` / `q37-hide-stereotype` | `Unsupported line=2 "hide unlinked"` / `"hide stereotype"` |
| B21 | `p39-style-pad` | `renderable=false`; lines 2, 3, 5, 6, 7 and 8 are `Unsupported`, and line 4, `participant {` inside the style block, **becomes a `ParticipantDecl`** |
| B22 | `p30-teoz` | `Unsupported line=2 "!pragma teoz true"` |
| B23 | `p22-scale` | `Unsupported line=2 "scale 2"` |
| B24 | `r11-novalue` | `Unsupported line=2 "skinparam maxMessageSize"` |
| B25 | `p31-align-upper` | `Skinparam SEQUENCEMESSAGEALIGN="RIGHT" layout=true` |
| B26 | `p17-fontsize`, `p14-padding` | `layout=true` for `defaultFontSize` and `Padding` |
| B27 | `q12-boxpad` | `Skinparam BoxPadding="30" layout=true` |
| B28 | `p37-unknown` | `Skinparam fooBarBaz="12" layout=false` |

### The `layout?` list against the oracle

Before the fix, `Skinparam::LAYOUT` held `sequencemessagealign
maxmessagesize wrapwidth participantpadding boxpadding
sequenceboxpadding responsemessagebelowarrow lifelinestrategy
sequencereferencealign defaultfontsize defaultfontname padding style
sequencearrowthickness sequenceparticipant` and compared `key.downcase`
with no other normalisation. Now `Skinparam.layout?` normalises the key
with G3's rules and looks it up in a list rebuilt from the *Parameter
table*: its 22 geometric rows in (the two commands, `scale` and `skin`,
are not skinparams; `scale` is its own `Scale` element, always
geometric), its 8 cosmetic and 8 no-effect rows out, and every
`<element>FontSize`/`FontName` in except `sequenceTitleFontSize` (and,
read off the Java rather than measured, `sequenceTitleFontName`), whose
key no converter reads. "Parser says" is the parser before the fix.

| # | Key | Parser says | Oracle does | Evidence | Status |
|---|---|---|---|---|---|
| D1 | `participantpadding` | layout | nothing moves; only a warning banner | T22, B5 | FIXED (`7e970ed0`) |
| D2 | `sequenceboxpadding` | layout | nothing | T28 | FIXED (`7e970ed0`) |
| D3 | `lifelinestrategy` | layout | nothing | T33, T34 | FIXED (`7e970ed0`) |
| D4 | `sequencereferencealign` | layout | nothing | T38, T39 | FIXED (`7e970ed0`) |
| D5 | `sequenceparticipant` | layout | `underline` only: text decoration, no geometry | T76 | FIXED (`7e970ed0`) |
| D6 | `sequencearrowthickness` | layout | stroke width only; no coordinate moves | T29, B10 | FIXED (`7e970ed0`) |
| D7 | `wrapmessagewidth` | not layout | wraps labels, and wins over `maxMessageSize` | T4, B11 | FIXED (`7e970ed0`) |
| D8 | `minclasswidth` | not layout | widens participant boxes | T55, B12 | FIXED (`7e970ed0`) |
| D9 | `sequencemessagepadding`, `sequencemessagemargin` | not layout | add label boxes and row height | T56, T57, B13 | FIXED (`7e970ed0`) |
| D10 | `shadowing` | not layout | +3 units of room | T40 | FIXED (`7e970ed0`) |
| D11 | `dpi` | not layout | scales the whole image | T67, B14 | FIXED (`7e970ed0`) |
| D12 | `footbox` | not layout, and `#footbox?` stays true | hides the footbox | T100, B15 | FIXED (`7e970ed0`): layout, and `#footbox?` follows it |
| D13 | `actorstyle` | not layout | resizes actor figures | T61, T62 | FIXED (`7e970ed0`) |
| D14 | `defaulttextalignment` | not layout | moves every label | T59 | FIXED (`7e970ed0`) |
| D15 | every `<element>FontSize` / `<element>FontName` other than the two defaults | not layout | text metrics move boxes | T48, T49, T52 | FIXED (`7e970ed0`) |
| D16 | `maxasciimessagelength` | not layout | changes `utxt` column spacing | T74 | FIXED (`7e970ed0`) |
| D17 | spellings the oracle normalises: `SequenceMessageAlignment`, `sequence_message_align`, `ArrowThickness`, `sequenceParticipantPadding` | not layout | identical to the listed spelling | T14, T15, T30, T24; B7, B8, B9, B6 | FIXED (`7e970ed0`): `Skinparam.normalize` is `cleanForKeySlow`, and `layout?` uses it |
| D18 | `style` | layout for **any** value | only `strictuml` does anything (`SkinParam.java:233`) | T35 | FIXED (`7e970ed0`) |

D17 was the structural one: **`layout?` needed `cleanForKey`'s five
rules (G3) before the list lookup**, or the same parameter was layout
in one spelling and cosmetic in another. D18 is `style`, the one key
whose *value* decides. Each row's example is in
`spec/skinparam_spec.cr`, and its scenario in the feature file is
`@parser` now.

### Other departures

"This shard" is the parser before `7e970ed0`.

| The question | The oracle | This shard | Why / status |
|---|---|---|---|
| Nameless and nested blocks (`skinparam {`, `sequence {` inside) | Accepted and flattened (T17, T18) | Every line `Unsupported` (B2, B3) | FIXED (`7e970ed0`): read the way `SkinLoader` reads them, a stack of prefixes concatenated with no separator |
| A one-line block `skinparam sequence { X y }` | Refused, exit 200 (T91) | Accepted as key `sequence`, value `{ X y }` (B17) | FIXED (`7e970ed0`): refused, `Unsupported` `skinparam`; so is a brace in a value (T90) |
| An unterminated block | Refused, exit 200 (T92) | The block reader ran to the end of the source, **swallowing `@enduml`** (so `#complete?` went false) and reading every later line as a parameter | FIXED (`7e970ed0`): one `Unsupported` holding the lines it claimed, stopping at the frame's `@end`. A line `SkinLoader` cannot read, which was silently dropped, is refused; so is a parameter on a block's closing line, which the oracle drops (probed: `MessageAlign right }` leaves the label left-aligned) |
| `skinparamlocked` | The same as `skinparam` (T19) | `Unsupported` (B18) | FIXED (`7e970ed0`) |
| `style strictuml` | Hides the footbox and overrides `show footbox` (T35, T36) | `#footbox?` stays true (B16) | FIXED (`7e970ed0`): `#footbox?` follows `SequenceDiagram.isShowFootbox` -- strictuml first, then a `skinparam footbox` value, then the commands. Probed: `skinparam footbox hide` beats a later `show footbox`, `skinparam footbox foo` beats `hide footbox` (shown), and strictuml is case-insensitive |
| `skinparam footbox hide` | Hides the footbox (T100) | `#footbox?` stays true (B15) | FIXED (`7e970ed0`) |
| `footbox off`, `footbox on`, `hidefootbox` | Accepted (T96, T97, T99) | `Unsupported` (B19) | FIXED (`7e970ed0`), with `showfootbox` (probed: shows) |
| A bare `footbox` | A crash, then reclassified as a class diagram, in 1.2026.3 (T98). It would hide the footbox at `87fe16c` (G5) | Not recognised: `Unsupported` | DELIBERATE: the two oracle versions disagree, so burl refuses it by name (`OutOfScope`) rather than pick one |
| `hide unlinked`, `hide stereotype`, and the other accepted hides | Accepted, and they change geometry (T104, T109) | Refused by name as not implemented (B20) | FIXED (2026-10-04, lane-puml-gaps-3a; Paul: "Implement all now"). The bare forms are read: `unlinked` and `stereotype` into `Diagram#hides`, the last `hide`/`show` winning (T106, T129-T131), and `unlinked` applied by `UnlinkedFold`. `circle`, `members` and their kin, and `empty description`, are accepted with no effect (T110-T112, T132-T134). Until 2026-10-04 this row was DELIBERATE, per #339: refuse rather than draw wrong. That rule now rests on the renderer honouring `Diagram#hides` (plan 193, slice 5) |
| A qualified hide: `hide Alice members`, `hide <<S>> stereotype`, `hide empty members` | Accepted; the qualifier is ignored and the portion decides: a qualified `stereotype` hides or shows every stereotype, the rest change nothing (T135-T137) | Read by its last word, as the bare form | FIXED (2026-10-04, lane-puml-07b). Until then DELIBERATE: no transcript measured a qualified form, so burl refused it by name, `NotImplemented` |
| `hide foo` | Reclassified as a class diagram (T113) | Refused by name | DELIBERATE; the same reasoning as `CONFORMANCE.md`'s reclassification row. The reason is now `OutOfScope` (it is not sequence syntax), where it was `NotImplemented` |
| `<style>` blocks | Accepted, and they change geometry (T82, T83) | Mostly `Unsupported`, one element per line, but a `participant {` line inside the block is read as a participant declaration (B21) | FIXED (`7e970ed0`): one `Unsupported` `<style>`, `NotImplemented`, holding the whole block, closed by `</style>` or a second `<style>` (T84); none of its lines is read as anything else. A one-line `<style>` (T85, T86), an unterminated block (T87) and `<style file=...>` are `OutOfScope`. The style language is not read. C4's two blocks are recorded as a `StyleBlock` instead (T143). *Since 2026-11-18 (plan 1354 S12c):* a sequence diagram reads every block into a style sheet; the picture draws a participant's Padding and an arrow's LineColor and MaximumWidth, refusing the rest by name, and text art refuses only a one-line block |
| `!pragma teoz` and other pragmas | Accepted; teoz changes the layout (T115); an unknown pragma changes nothing (T118) | Refused as a preprocessor directive (B22) | FIXED (this commit, on the ruling that area 07 owns `!pragma`): `preprocessor` (area 09) hands a `!pragma` line to `pragma` in `skinparam.cr`, which records a `Pragma` element. `teoz`, with any value or none, is a no-op: burl has one layout engine, modelled on teoz (`08-layout.md`), so neither value changes what it draws, and the diagram stays renderable. `sequence_message_span` is `#layout?` (T120); every other pragma is recorded and read by nobody, as on the oracle (T118). Refused (`OutOfScope`, naming `!pragma`) where the oracle refuses: a malformed name (09 T128), any `graphviz_dot` (09 T97, T98), and `layout` or `svgsize` with no value (probed: exit 200 for both, the value is dereferenced). 07's scenario is `@parser` again, and 09's "A pragma is refused by name" is rewritten to "A pragma is recorded rather than refused" |
| `scale` | Scales the image (T69) | `Unsupported` (B23) | FIXED (`7e970ed0`): a `Scale` element, geometric and uniform (`scale 2` = `dpi 192`), which does not make the diagram unrenderable; every `scale` form of G8 (probed: `2 height`, `200*100`, `max 300 height`, `max 200x100` all exit 0). `scale 0` and a zero divisor are refused (T73), and so is a malformed number (probed: `1.2.3`, exit 200); since the pragma commit the reason is `NotImplemented`, per 09's N9: `scale` is sequence syntax, and the error is about its argument |
| `skin name` | Loads another skin, which moves geometry (T81); an unknown skin is rejected, exit 200 (09 T96) | `Unsupported` `skin`, `OutOfScope`, "not a line of the sequence grammar" | FIXED (this commit): refused by name as `NotImplemented`, per 09's N9: it is sequence syntax, and burl draws in its own theme |
| `skinparam key` with no value | Refused, exit 200 (T89) | `Unsupported` (B24) | Agree; the refusal now names `skinparam` and says why |
| A comment inside a block | `'` and single-line `/' '/` accepted (G2) | Skips `'` lines only (`skinparam_block`) | FIXED (`7e970ed0`) as far as it was measured: `'` and `/' ... '/` (single- or multi-line) are skipped. Probed: a single-line `/' c '/` inside a nameless block is accepted and the parameter after it applies: the label moves right exactly as without the comment, x 34.39 -> 51.49 (Open question 8) |

## Open questions

1. **Which engine does the 1.2026.8 oracle use by default?** 1.2026.3 is
   puma unless teoz is asked for (T93, T115). At `87fe16c` it is teoz
   always (`SequenceDiagram.java:311-312`). If 1.2026.8 is teoz, every
   puma number here is historical. *Settles it:* run T93 through the
   1.2026.8 binary and look for classed `participant-head` groups.
2. **Why are both one-line `<style>...</style>` probes refused** (T85,
   T86), when `CommandStyleSingleLineCSS`'s regex admits them? *Settles
   it:* run the same line under `-v` or a debugger, or bisect the body
   down to `<style>x</style>`. *Narrowed 2026-11-17 (plan 1355 S12a):* only
   1.2026.3 refuses them; 1.2026.8 and 1.2026.10 draw both.
3. **Why does `skinparam key`, with no value, report line 3 and not
   line 2?** The same holds for a brace value and a one-line block (T89,
   T90, T91). Some multi-line command seems to claim the skinparam line
   and fail on the next one. *Settles it:* the same probe with a blank
   line or a comment as line 3, to see whether the reported line
   follows.
4. **What does `maxAsciiMessageLength` do to SVG?** It shifts all x by -4
   and narrows the canvas by 8 (T74), and no reader under `skin/` or
   `sequencediagram/` explains it. *Settles it:* grep the full Java tree,
   not the sparse checkout, for `maxAsciiMessageLength()` callers, and
   probe with N = 3, 30 and 300.
5. **Is `ParticipantPadding` ignored at 1.2026.8, or does it act?**
   *Settled 2026-10-15 (T138):* ignored at every N, as at 1.2026.3; the
   one-line bare key draws the banner, and nothing else moves.
6. **`lifelineStrategy`, `sequenceReferenceAlign`,
   `sequenceBoxPadding`, `sameClassWidth`** were measured as no-ops on
   1.2026.3 puma. Under teoz they were not probed. *Settles it:* the
   T32-T39 and T53-T54 sources with `!pragma teoz true`.
7. **Does a later skinparam override an earlier one**, and does a
   skinparam after the first message still apply to it? The Java says
   the last `put` wins and values are read at layout time, but no probe
   ordered two values or placed one late. *Settles it:*
   `maxMessageSize 40` then `maxMessageSize 400`, and each order around a
   message.
8. **The `/' ... '/` comment inside a skinparam block.** SETTLED for the
   single-line form: a nameless block holding `/' c '/` and then
   `sequenceMessageAlign right`, over `Alice -> Bob : hi`, is accepted and
   the parameter applies (label x 34.39 -> 51.49, the same as the block
   without the comment; probe `fix/07/a5` against `c3`). A
   comment spanning several lines inside a block is still UNMEASURED.
9. **Why do teoz heads sit at x 10 when `getDefaultMargins` says 5?**
   (T115). *Settles it:* read `SequenceDiagramFileMakerTeoz` for a
   second margin.
10. **What a `<style>` block can reach.** Only `Padding` and
    `MaximumWidth` were probed. The style grammar (selectors, nesting,
    `--var`, stereotypes) is a language of its own and is not specified
    here. *Settles it:* a separate area, if burl ever reads `<style>`.
