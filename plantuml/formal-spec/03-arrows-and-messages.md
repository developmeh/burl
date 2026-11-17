# 03. Arrows and messages

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]`
(what `oracle.sh version` printed with
`PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml`).

**Which oracle.** Every transcript here ran under 1.2026.3. `CONFORMANCE.md`
measured 1.2026.8. Where a row of that file is re-measured below, the
version difference is part of the citation; no row was found to
disagree between the two versions, but nothing here proves 1.2026.8
behaves like 1.2026.3 on the forms `CONFORMANCE.md` never probed.

**Citations.** `File.java:line @ 87fe16c0` names a line of the Java
sources at that commit; paths are under
`src/main/java/net/sourceforge/plantuml/`. `Tn` names transcript *n* in
[Oracle transcripts](#oracle-transcripts). The probe files are
`scratchpad/oracle/03/NNN.puml` (NNN = n, zero-padded) with their
`.utxt`, `.svg` and `.svgsum` outputs beside them.

**The names.** This document uses `src/plantuml.cr`'s vocabulary:
`Message` (`from`, `to`, `label`, `activates?`, `deactivates?`,
`creates?`, `destroys?`), `Arrow` (`style`, `left_head`, `right_head`,
`direction`, `color`, `left_circle?`, `right_circle?`, `hidden?`,
`inclination`), `LineStyle` (`Solid`, `Dotted`), `Direction`
(`LeftToRight`, `RightToLeft`, `Bidirectional`) and `Head` (`None`,
`Open`, `Thin`, `HalfTop`, `HalfBottom`, `ThinHalfTop`, `ThinHalfBottom`,
`Cross`, `Circle`); S3 ends with how the Java model maps onto them. Where the
Java model has a concept burl has no name for, the Java name is used
and marked: `ArrowHead.{NORMAL,ASYNC,CROSSX,NONE}`,
`ArrowPart.{FULL,TOP_PART,BOTTOM_PART}`,
`ArrowDecoration.{NONE,CIRCLE}`, `ArrowBody.{NORMAL,DOTTED,HIDDEN}`,
`MessageExoType.{FROM_LEFT,TO_LEFT,FROM_RIGHT,TO_RIGHT}`.

## Grammar

EBNF. `"x"` is a literal, `[ a ]` is optional, `a*` / `a+` repeat,
`|` separates alternatives tried in the order written. Every rule is
followed by the Java it was read from. Regex rules are matched against
the whole line (`RegexLeaf.start()` / `RegexLeaf.end()`,
`regex/RegexLeaf.java:88-94 @ 87fe16c0`), so every rule below is
anchored at both ends.

### G0. Lexical classes

```
ws      = " " | TAB | ... any \s | U+00A0 ;           (* %s *)
quote   = '"' | U+201C | U+201D | Jaws invisible quote ;   (* %g *)
code    = ( letter | digit | "_" | "." | "@" )+ ;      (* [%pLN_.@]+ *)
anchorname = ( letter | digit | "_" )+ ;               (* [%pLN_]+ *)
word    = ( letter | digit | "_" )+ ;                  (* \w+ *)
```

- `%s` becomes `\s `, `%g` becomes `"“”` plus the
  invisible quote, and `%pLN` becomes `\p{L}\p{N}`
  (`regex/Pattern2.java:54-59 @ 87fe16c0`).
- **Every pattern is compiled `CASE_INSENSITIVE`**
  (`regex/Pattern2.java:114 @ 87fe16c0`). So `X` and `O` are
  terminators as well as `x` and `o` (T41), and `as` may be `AS`.
- `letter` and `digit` are Unicode (`\p{L}`, `\p{N}`). A `code` may not
  contain `-`, `$`, `#`, `+`, `*`, `!`, `<`, `>`, `\`, `/`, `[`, `]`,
  `:` or whitespace; this is why an unquoted name cannot carry a hyphen
  (area 02) and why `A$ -> B` is not a sequence message (T109).

### G1. The message line (`CommandArrow`)

```
message   = [ parallel ] [ anchor ] endpoint [ partanchor ] ws*
            arrow ws*
            endpoint multicast [ partanchor ] ws*
            [ activation ] ws* [ lifecolor ] [ stereotype ] [ url ] ws*
            [ label ] ;
parallel  = "&" ws* ;
anchor    = "{" anchorname "}" ws+ ;
partanchor = anchor ;
endpoint  = code
          | quote notquote+ quote
          | quote notquote+ quote ws* "as" ws+ code
          | code ws+ "as" ws* quote notquote+ quote ;
multicast = ( ws "&" ws code )* ;
activation = "++" | "**" | "!!" | "--" | "--++" | "++--" ;
lifecolor = "#" word ;
label     = ":" ws* any* ;
```

Read off `sequencediagram/command/CommandArrow.java:99-144 @ 87fe16c0`,
leaf by leaf:

| rule | regex | line |
|---|---|---|
| `parallel` | `(&[%s]*)?` | 101 |
| `anchor` | `(\{([%pLN_]+)\}[%s]+)?` (the `ANCHOR` constant) | 84, 102 |
| first `endpoint` | `PART1CODE` / `PART1LONG` / `PART1LONGCODE` / `PART1CODELONG` | 103-107 |
| `partanchor` | `ANCHOR` again | 108, 135 |
| `ws*` | `RegexLeaf.spaceZeroOrMore()` = `[%s]*` | 109, 128, 136, 138, 142 |
| `arrow` | `ARROW_DRESSING1`, body, `ARROW_DRESSING2` (G2) | 110-127 |
| second `endpoint` | `PART2*`, same four forms | 129-133 |
| `multicast` | `((?:\s&\s[%pLN_.@]+)*)` -- exactly one `\s` each side of `&` | 134 |
| `activation` | `(?:(\+\+\|\*\*\|!!\|--\|--\+\+\|\+\+--)?)` | 137 |
| `lifecolor` | `(?:(#\w+)?)` | 139 |
| `stereotype` | `StereotypePattern.optional("STEREOTYPE")` | 140 |
| `url` | `UrlBuilder.OPTIONAL` (`url/UrlBuilder.java:48-49`) | 141 |
| `label` | `(?::[%s]*(.*))?` | 143 |

Consequences that are easy to get wrong, each measured:

- **Whitespace is optional between every piece** except where a rule
  names `ws+` or a single `ws`: `A->B:text` is a message (T61, T145),
  and so are several spaces and a tab (T110).
- **`activation` is one token, not a list.** Only the six spellings
  above exist. `++ --` (two tokens, T75), `**++` (T142), `!!++` (T143)
  and `++!!` (T144) do not match `CommandArrow` at all; the diagram is
  then no longer a sequence diagram (the SVG is `ACTIVITY`).
- **`activation` needs no space before it**: `B++` is `B` then `++`
  (T76), because `code` cannot contain `+`.
- **`lifecolor` does not need an `activation`**: `A -> B #red : x`
  matches (T77). It needs no space after the activation either (T72).
- **Nothing may precede the arrow but an endpoint.** There is no
  activation slot on the source side; `A ++-> B` is a syntax error
  (T78).
- **The label starts at the first `:`**, because no piece before
  `label` can contain a colon; the rest of the line is label text,
  arrows and colons included (T62), and so is a `++` after the colon
  (T79). `ws*` after the colon is consumed (T64); trailing blanks do not
  reach the drawn label either (T155), which is line-level trimming in
  area 01 rather than this regex (`.*` would keep them).

### G2. The arrow lexeme

```
arrow     = [ dressing1 ] body [ dressing2 ] ;

dressing1 = ws xo                                        (* 1 *)
          | [ ws xo | "(" digit+ ")" ] "<" [ "<" ] [ "_" ]  (* 2 *)
          | [ ws xo ] "/" [ "/" ]                        (* 3 *)
          | [ ws xo ] "\" [ "\" ] ;                      (* 4 *)

body      = dash+ [ style ] dash*                        (* A *)
          | dash* [ style ] dash+ ;                      (* B *)
dash      = "-" ;
style     = "[" linestyle "]" ;

dressing2 = [ "_" ] ">" [ ">" ] [ xo ws | "(" digit+ ")" ]  (* 1 *)
          | "/" [ "/" ] [ xo ws ]                        (* 2 *)
          | "\" [ "\" ] [ xo ws ]                        (* 3 *)
          | xo ws ;                                      (* 4 *)

xo        = "x" | "o" ;          (* case-insensitive: X and O too *)
```

- `dressing1`: `CommandArrow.java:110-114 @ 87fe16c0`, the four leaves
  `[%s][ox]`, `(?:[%s][ox]|\(\d+\))?<<?_?`, `(?:[%s][ox])?//?`,
  `(?:[%s][ox])?\\\\?`.
- `body`: `CommandArrow.java:115-122 @ 87fe16c0`, `(-+)` style `(-*)`
  or `(-*)` style `(-+)`. **At least one dash, on either side of the
  bracket**: `A [#red]-> B` is legal (T53), `A -[#red]-[#blue]> B` is
  not, because there is only one `style` slot (T54).
- `style`: `CommandArrow.java:90-92 @ 87fe16c0`, `(?:\[(LINE_STYLE)\])?`.
- `dressing2`: `CommandArrow.java:123-127 @ 87fe16c0`, the four leaves
  `_?>>?(?:[ox][%s]|\(\d+\))?`, `//?(?:[ox][%s])?`,
  `\\\\?(?:[ox][%s])?`, `[ox][%s]`.

What that grammar says, and what it does not:

- **An `x` or `o` on the left must be preceded by one whitespace
  character, and one on the right must be followed by one.** The `ws`
  is part of the dressing. So `A x-> B` has a source cross, but in
  `Ax-> B` the `x` belongs to the name `Ax` (T40); `A ->x B` has a
  target cross, but in `A ->xB` the `x` belongs to the name `xB` and the
  head is an ordinary one (T39, T121).
- **Heads are at most two glyphs**, and the two glyphs of one head are
  the same character: `<`, `<<`, `/`, `//`, `\`, `\\` on the left;
  `>`, `>>`, `/`, `//`, `\`, `\\` on the right. `<<<` (T114), `>>>`
  (T115) and `\/` (T116) are syntax errors.
- **`>` is never a left head and `<` is never a right head** (T112,
  T113).
- **`x`/`o` sits outside the head**: `x<`, `o/`, `x\\` on the left;
  `>x`, `>>o`, `/o` on the right. A terminator alone (`dressing1` 1,
  `dressing2` 4) is a whole dressing.
- **`(N)` sits where a terminator would**, outside `<` or `>` only:
  `A ->(10) B` (T58), `A (10)<- B` (T118).
- **`_` may sit between `<` or `>` and the body** and is stripped before
  anything reads the dressing (`CommandArrow.java:197-202 @ 87fe16c0`,
  `getDressing`: `replace("_", "")` then lower-case). T57 draws exactly
  what T1 draws. What `_` was for is not in this source (Open question
  3).

### G3. The line style inside the brackets

```
linestyle = first ( "," rest )* ;
first     = "#" word | keyword ;
rest      = "#" word | keyword ;
keyword   = "dotted" | "dashed" | "plain" | "bold" | "hidden"
          | "norank" | "single" | "node" | "thickness=" digit+ ;
```

Read off `descdiagram/command/CommandLinkElement.java:74-81 @ 87fe16c0`
(`KEY1`, `KEY2`, `LINE_STYLE`); the sequence arrow uses `LINE_STYLE`,
not `LINE_STYLE_MULTIPLES`, so `;` is not a separator here
(`CommandArrow.java:91`). `[red]` without `#` does not match and is a
syntax error (T52); `[#red;#blue]` does not match `CommandArrow` and the
diagram is reclassified (T126).

**Matching the regex is not the same as being accepted.** The tokens
are then read by `CommandArrow.applyStyle`
(`CommandArrow.java:493-513 @ 87fe16c0`): `dashed` and `dotted` set
`ArrowBody.DOTTED`, `hidden` sets `ArrowBody.HIDDEN`, `bold` does
nothing, and **every other token is looked up as a colour**. `plain`,
`norank`, `single`, `node` and `thickness=N` are keywords to the regex
and not colours to the lookup, so they throw `NoSuchColorException`
and the line fails: `-[plain]>` (T50) and `-[thickness=3]>` (T51) turn
the diagram into a class diagram.

### G4. The legality predicate ("Illegal sequence arrow")

A line that matches G1 is still refused unless its dressings say which
way it points (`CommandArrow.java:313-325 @ 87fe16c0`):

```
d1 = dressing1 with "_" removed, lower-cased
d2 = dressing2 likewise
hasDressing1butx = d1 contains "<" or "\" or "/"
hasDressing2butx = d2 contains ">" or "\" or "/"
xIn1 = d1 contains "x";  xIn2 = d2 contains "x"

if hasDressing2butx or (xIn1 and xIn2)  -> forward     (reverseDefine = false)
elif hasDressing1butx                   -> reversed    (reverseDefine = true)
elif xIn1 or xIn2                       -> forward
else                                    -> error "Illegal sequence arrow"
```

So a message needs a head, a half head, or an `x`. **`o` alone is not
enough**: `A -o B` (T30) and `A o- B` (T31) are refused, as are `A - B`
(T32), `A -- B` (T33) and `A -[#red]- B` (T122).

**A refused arrow does not produce a sequence-diagram error.** The
oracle exits 0 with a *class* diagram of two boxes joined by a link
(T30-T33, T50, T51, T122; `data-diagram-type="CLASS"`). This is the same
reclassification `CONFORMANCE.md` records for `Foo-Bar -> Baz`, and it
is why the SVG diagram type is part of every transcript: an exit code
of 0 is not evidence that a message was read.

### G5. Edge messages, left form (`CommandExoArrowLeft`)

```
exoleft   = [ parallel ] [ anchor ] [ edge1 ]
            ( [ both ] dash+ [ style ] dash* headR     (* FROM side: dressing1 *)
            | headL dash* [ style ] dash+ )            (* TO side:   dressing2 *)
            [ xo ws+ ] ws* participant ws*
            [ exoact ] ws* [ lifecolor ] ws* [ url ] ws*
            [ ":" ws* any* ] ;
edge1     = ( "?" | "[" | "]" ) [ xo ] ;
both      = "<" [ "<" ] | "/" [ "/" ] | "\" [ "\" ] ;
headR     = ">" [ ">" ] | "/" [ "/" ] | "\" [ "\" ] ;
headL     = "<" [ "<" ] | "/" [ "/" ] | "\" [ "\" ] ;
participant = code | quote notquote+ quote ;
exoact    = ( "+" | "*" | "!" | "-" )+ ;
```

`sequencediagram/command/CommandExoArrowLeft.java:62-95 @ 87fe16c0`:
`PARALLEL` 64, `ANCHOR` 65, `ARROW_SUPPCIRCLE2` = `([?\[\]][ox]?)?` 66,
the two arrow shapes 67-78, `ARROW_SUPPCIRCLE1` = `([ox][%s]+)?` 79,
`PARTICIPANT` 81, `ACTIVATION` = `(?:([+*!-]+)?)` 83, `LIFECOLOR` 85,
URL 87, label 89-94.

- **`edge1` is optional.** `-> A : x` is a message from the left edge
  (T93).
- **`edge1` must touch the arrow**: `[ -> A` is a syntax error (T154).
- **No `x`-only or `o`-only arrow**: the arrow needs a head, and
  `[- A` is a syntax error (T101).
- **`exoact` is any run of the four characters**, not the six spellings
  of G1; only its first character is read (G9). `[-> A +-*!` is accepted
  (T100).
- A participant-side terminator (`[->o A`) needs whitespace after it.

### G6. Edge messages, right form (`CommandExoArrowRight`)

```
exoright  = [ parallel ] [ anchor ] participant ws* [ ws+ xo ]
            ( [ both ] dash+ [ style ] dash* headR
            | headL dash* [ style ] dash+ )
            [ edge2 ] ws* [ exoact ] ws* [ lifecolor ] ws* [ url ] ws*
            [ ":" ws* any* ] ;
edge2     = [ xo ] ( "?" | "]" | "[" ) ;
```

`sequencediagram/command/CommandExoArrowRight.java:64-97 @ 87fe16c0`:
`PARTICIPANT` 68, `ARROW_SUPPCIRCLE1` = `([%s]+[ox])?` 70, arrow 71-82,
`ARROW_SUPPCIRCLE2` = `([ox]?[?\]\[])?` 83, then as G5.

- **`edge2` is optional**: `A -> : x` is a message to the right edge
  (T94).
- **`edge2` must touch the head**: `A -> ] : x` (T153) and
  `A -\ ] : x` (T139) are syntax errors.
- **`edge2` is one glyph**: `A ->]] : x` is a syntax error (T138).

### G7. The anchor link (`CommandLinkAnchor`)

```
linkanchor = "{" anchorname "}" ws* "<->" ws* "{" anchorname "}" ws*
             [ ":" ws* any* ] ;
```

`sequencediagram/command/CommandLinkAnchor.java:61-68 @ 87fe16c0`. It is
not a message: it links two anchors set by G1's `anchor` and is drawn
by teoz as a duration. T104 shows it accepted under `!pragma teoz true` after two messages set the anchors; on its own it is a syntax error (T157).
The only arrow it admits is the literal `<->`.

`CommandUrl` (`sequencediagram/command/CommandUrl.java:66-76 @
87fe16c0`) is `url of X is [[...]]` on a *participant*; it does not
touch messages. A message's URL is G1's `url` slot (T106).

### G8. Which command wins

The sequence factory tries, in order, `CommandArrow`,
`CommandExoArrowLeft`, `CommandExoArrowRight` (among others), and
`CommandLinkAnchor` near the end
(`sequencediagram/SequenceDiagramFactory.java:111-114, 155 @ 87fe16c0`).
`CommandArrow` cannot match a line with `[`, `]` or `?` as an endpoint,
nor one with a missing endpoint, because both endpoints are mandatory
`code`s or quoted names; those lines fall through to the exo commands.

### G8a. The arrow comes before most other commands

Added 2026-10-11 by burl-44 (lane-puml-hyphen); G8 above is unchanged.
The factory hands a line to the first command that accepts it, and
`CommandArrow` is ahead of every sequence command but these
(`SequenceDiagramFactory.java:98-111 @ v1.2026.8`, `149874a`;
`CommonCommands.addCommonCommands1`): the headings (`title`,
`mainframe`, `caption`, `legend`, `footer`, `header`), `!pragma`,
`skinparam`, `skin`, `scale`, the class `hide`/`show` forms,
`hide unlinked`, `activate`/`deactivate`/`destroy`/`create X`
(`CommandActivate`), a bare `deactivate`, and the participant
declarations. Every other command (notes, `box`, the groups, `else`,
`end`, `return`, `newpage`, dividers, gaps, refs, `autonumber`,
delays) is tried only once G1 has failed.

So a line that starts with a keyword, and that G1 also matches, is a
message, with the keyword as its first participant. G1 needs the arrow's
body right after the first name and its blanks, or after a ` x`/` o`
dressing (G2's `[%s][ox]`). So **`alt x-y`, `alt o->y`, `alt -> y` and
`alt -y` are arrows, and `alt a-b`, `alt re-entrant` and `loop 1-2
times` are groups.** The same holds for a delay's text: `...d-e...`
is `...d` `-` `e...` (`.` is a name character), and `... x-y...` is
`...` ` x-` `y...`. A headless arrow there (`...d-e...`, `...5-10...`,
`alt -y`) is G4's illegal arrow: the sequence diagram fails, and the
oracle draws the source as another diagram type if one accepts it
(DESCRIPTION for `A -> B : m` / `...d-e...`) and refuses it otherwise.
T167 and T168 are the transcripts.

### G9. Label text

```
label text = ( "\n" | "\r" | "\l" | "\t" | "\\" | other )* ;
```

The label is turned into lines by `Display.getWithNewlines`
(`CommandArrow.java:353-360`; `klimt/creole/Display.java:263-315 @
87fe16c0`): `\n`, `\r` and `\l` end a line (the last two also set the
line's alignment to right and left), `\t` is a tab, `\\` is one
backslash, and any other `\c` is kept as both characters. Inside `[[`
... `]]` (a link) and `<math>`/`<latex>` none of this applies. T63 draws
`line1` and `line2` on two rows.

## Semantics

### S1. Endpoints and direction

- **A forward arrow is a message from the first endpoint to the second;
  a reversed arrow is a message from the second to the first.** When G4
  says "reversed", `p1` (sender) is `PART2` and `p2` (receiver) is
  `PART1` (`CommandArrow.java:333-341 @ 87fe16c0`), and the dressings
  are swapped with them. The SVG groups name the sender as
  `data-entity-1`: `A <- B` is a message from `B` to `A` (T4, T5, T10,
  T14, T15, T34, T35, T56, T119, T141).
- **Participants are still created in written order.** For a reversed
  arrow `PART1` is looked up first (`CommandArrow.java:336-337`, "Keep
  the order", issue 1819): `Zed <- Amy` draws `Zed` left of `Amy` (T141).
- **Bidirectional** is `hasDressing1butx and hasDressing2butx`
  (`CommandArrow.java:362-363`): the configuration starts with a head at
  both ends (`skin/ArrowConfiguration.java:94-98 @ 87fe16c0`). `<->`,
  `<<->>`, `/-\`, `\-/` are all bidirectional (T6, T11, T20, T21).
- **`x` on the source side makes the Java direction "both"** without
  making anything point backwards. `ArrowConfiguration.getArrowDirection`
  returns `BOTH_DIRECTION` whenever both ends have a non-`NONE` head
  (`skin/ArrowConfiguration.java:181-192`), and a `CROSSX` is a head. The
  drawing is a cross at the source and a filled head at the target
  (T24, T29, T95). A renderer should read ends, not
  `ArrowDirection`.
- **A self-message** is one with `p1 == p2`
  (`sequencediagram/Message.java:82-84 @ 87fe16c0`). It is drawn as a
  loop to the right of the lifeline (T65); written reversed (`A <- A`)
  the loop is drawn to the left (T66).

### S2. Line style (`LineStyle`)

- **Dotted is "more than one dash", counted across the bracket.**
  `getLength` adds the dashes before and after the style
  (`CommandArrow.java:481-491`) and `dotted = getLength(arg) > 1`
  (line 351). So `-->`, `--->`, `-[#red]->`, `-[bold]->` are dotted
  (T2, T3, T43, T44) and `-[#red]>`, `-[bold]>` are solid (T42, T45).
  This re-measures `CONFORMANCE.md`'s row under 1.2026.3.
- **`[dashed]` and `[dotted]` make the line dotted whatever the dash
  count** (`CommandArrow.java:501-505`): `-[dashed]>` (T46),
  `-[dotted]>` (T47), `-[#red,dashed]>` (T49). There is no separate
  "dashed" look; `ArrowBody.DASHED` exists
  (`skin/ArrowBody.java:39`) and nothing in `CommandArrow` sets it.
- **`[bold]` changes nothing** (`CommandArrow.java:503`; T44, T45,
  T125: stroke width 1 in every case).
- **`[hidden]` removes the message from the picture but not from the
  flow**: no message group is emitted and its row stays empty (T48).
- **`[#colour]` colours the line and head** (T42: `stroke:#FF0000`).
- **Edge messages** are dotted when the body contains `--`
  (`CommandExoArrowAny.java:74, 80 @ 87fe16c0`), which is the same rule
  for a body of dashes; `[-[#red]-> A` is dotted (T99).

### S3. Heads (`Head`)

The four Java head kinds are `NORMAL`, `CROSSX`, `ASYNC`, `NONE`
(`skin/ArrowHead.java:38-40`), each with a part `FULL`, `TOP_PART` or
`BOTTOM_PART` (`skin/ArrowPart.java:38-40`), plus an independent
decoration `NONE` or `CIRCLE` per end (`skin/ArrowDecoration.java:38-40`).
The SVG draws them as four different shapes (see the legend in the
transcripts): a filled 4-point polygon (`NORMAL`, `FULL`), a filled
3-point polygon (`NORMAL`, half), two stroked lines (`ASYNC`, `FULL`),
one stroked line (`ASYNC`, half), two thick crossed lines (`CROSSX`),
and a circle of radius 4 (`CIRCLE`).

- **`>` / `<`** is `NORMAL` (T1, T4).
- **Doubling a glyph makes it `ASYNC`**: `>>`, `<<`, `\\`, `//`
  (`CommandArrow.java:340-348, 367-370`). `->>` draws the open head
  (T8); `-\\` and `-//` draw **one open barb** (T16, T17), which burl
  has no `Head` for.
- **`\` and `/` choose the half, and the half depends on the end.**
  `dressing2` containing `\` or `dressing1` containing `/` gives
  `TOP_PART`; `dressing2` containing `/` or `dressing1` containing `\`
  gives `BOTTOM_PART` (`CommandArrow.java:372-376`). Drawn: `-\` top
  (T12), `-/` bottom (T13), `\-` bottom (T14), `/-` top (T15), `-\\`
  top (T16), `-//` bottom (T17), `\\-` bottom (T18), `//-` top (T19).
  Read as glyphs, the barb follows the stroke: `\` rises from its tip on
  the right end and falls from its tip on the left end.
- **A half applies to one head only.** `ArrowConfiguration.withPart`
  sets the part on `dressing2` if it has a head, else on `dressing1`
  (`skin/ArrowConfiguration.java:149-156`). So in `/-\` and `\-/` the
  left head stays a full filled head and only the right one is halved
  (T20, T21).
- **`x` replaces the head at its end with `CROSSX`**
  (`CommandArrow.java:384-398`): `->x` draws a cross and no head (T22),
  `x<-` draws a cross at `A` and no head (T35), `x->x` and `x<->x` cross
  both ends (T27, T38). `-x` alone is a message ending in a cross (T28).
- **`x` on the far side of a head does not remove that head**: `x->`
  and `x-` both draw a cross at the source *and* a filled head at the
  target (T24, T29). `x-` gets its target head from
  `withDirectionNormal`, which starts with a `NORMAL` head on
  `dressing2` (`skin/ArrowConfiguration.java:88-92`).
- **`o` is a decoration, not a head**: it adds a circle and leaves the
  head where it was (`CommandArrow.java:378-382`). `->o` draws a circle
  *and* a filled head (T23); `o->o`, `->>o`, `-->o`, `o<->o` likewise
  (T26, T117, T131, T36).
- **`(N)` slants the line** by N pixels
  (`CommandArrow.java:204-214, 404`): in T58 the line runs from y=55.07
  to y=65.07. Both ends' `(N)` are added: `A (5)<->(5) B` slants by 10 (T158).

**In burl's vocabulary** (`Arrow`, `Head`; the model the D1-D5 fixes
introduced). Every field names a *written* end: `left_head` is the
glyph at the end written first, whichever participant sends; S1's
reversal is in `direction` (and `Message#sender`). Read end for end, the
Java rules above come out as:

| Java at a written end | `Head` |
|---|---|
| `NONE` | `None`, or `Circle` when the end has a circle and nothing else (`o->` at the source) |
| `NORMAL`, `FULL` | `Open` |
| `ASYNC`, `FULL` | `Thin` |
| `NORMAL`, `TOP_PART` / `BOTTOM_PART` | `HalfTop` / `HalfBottom` |
| `ASYNC`, `TOP_PART` / `BOTTOM_PART` | `ThinHalfTop` / `ThinHalfBottom` |
| `CROSSX` (any part) | `Cross`, the end's part kept in `left_part` / `right_part` (a self-loop draws its other head by it; 08 T152, corrected 2026-10-15) |

and `ArrowDecoration.CIRCLE` is `left_circle?` / `right_circle?`,
independent of the head: `->o` is `right_head == Open` with
`right_circle?` (T23). `Circle` as a *head* survives only for the end
whose one glyph is the circle, so that "what is drawn at the tip" stays
one value where it can. The receiver's end is the one that takes the
half; for `CommandArrow` that makes `\` top at the right end and bottom
at the left, and `/->` a two-way arrow whose *right* head is the top
half (probed 2026-09-26 under 1.2026.3: `L:head< R:half-top`). For an
edge message (S7) the half follows the side the arrow is *drawn* on,
which differs from the written side for `]-> A` and `A ->[`: `]-\ A`
and `A -\[` are both bottom halves (same probe run). `(N)` is
`inclination`, recorded and not drawn; `[hidden]` is `hidden?`.

### S4. Activation and life events after the target

`manageActivations` (`CommandArrow.java:455-479 @ 87fe16c0`) reads the
first character, and for the four-character forms the third:

| spec | first char acts on | third char acts on |
|---|---|---|
| `++` | activate **target** | -- |
| `--` | deactivate **source** | -- |
| `!!` | destroy **target** | -- |
| `**` | (create **target**, done earlier at line 408-409) | -- |
| `--++` | deactivate source | activate target |
| `++--` | activate target | deactivate source |

- **`--` deactivates the sender, not the target.** In T68 `B -> A --`
  closes `B`'s bar; in T151 `A -> B --` leaves the active target `B`
  open to the end of the diagram. `CONFORMANCE.md`'s row ("`++` and `--`
  after the target activate and deactivate") is right about the syntax
  and silent about whose bar `--` closes.
- `**` creates the target at that message: its head box is drawn at the
  message's row (T69). `!!` draws the destroy cross on the target's
  lifeline at the message (T70: a cross beside the head); later
  messages to it are still drawn (T129).
- `++--` in T74 activates `B` and the `--` finds nothing to close on
  `A`; `B` stays active to the end.
- A `--` with nothing active is not an error (T128). `activate` can
  return a refusal string (`sequencediagram/SequenceDiagram.java:367-407`,
  e.g. "You cannot deactivate here" at 384), and `manageActivations`
  discards every return value and answers `ok` (`CommandArrow.java:455-479`).
- `lifecolor` tints the bar the activation opens (T150: the bar's
  `rect` has `fill="#00FF00"`; `CommandArrow.java:439-441`).
- **In burl** the spec is `Message#activation`, verbatim (so `--++` and
  `++--` stay distinct), read into `activates?`/`deactivates?`/
  `creates?`/`destroys?` by the first and third characters as above;
  the colour is `Message#life_color`, with or without an activation
  (T77), recorded and not drawn.
- Without an activation spec, `autoactivate on` activates or deactivates
  on its own (`CommandArrow.java:446-450`); that is area 04.
- **Edge messages act on their one participant** whatever the
  character: `+` activates, `-` deactivates, `!` destroys, `*` creates
  (`CommandExoArrowAny.java:103-106, 160-181`).

### S5. Labels

- The label is `MESSAGE`; absent or empty, the message is drawn with no
  text (`CommandArrow.java:353-356`; T59, T60). A parser cannot
  distinguish the two from the picture.
- `\n` breaks the label into lines (G9, T63).

### S6. Participants a message names

- **A name no declaration introduced becomes a participant** of type
  `PARTICIPANT` at its first mention
  (`sequencediagram/SequenceDiagram.java:126-135 @ 87fe16c0`), appended
  in mention order (T80: `Zed`, `Amy`, `Bob`). Lookup is by code only
  (lines 137-143).
- A quoted endpoint is a participant whose code is the text inside the
  quotes (T107); `"Long A" as LA` names the code `LA` (T108).
- A declaration after a message that mentioned the name is accepted
  (T156).
- `multicast` (`& C`) creates `C` as a column (T102); no arrow to `C` is
  drawn, under puma (T102) or in the ASCII picture under teoz (T159).
- **In burl**: `"Long" as C` and `C as "Long"` introduce `C` drawn as
  `Long`; the multicast receivers are `Message#multicast`, each a
  participant; `&` is `Message#parallel?`; `<<...>>` and `[[...]]` are
  `Message#stereotype` (verbatim) and `Message#url` (inside the
  brackets). The stereotype must precede the URL (probe p055) and
  may not be empty (p014); an edge message takes a URL and no
  stereotype (p056, p057).

### S7. Edge messages

The exo commands produce a `MessageExo` with one participant and a
`MessageExoType` (`sequencediagram/MessageExoType.java:38-53`):

| written | type | line (T) |
|---|---|---|
| `[-> A`, `-> A`, `?-> A`, `A <-[` | `FROM_LEFT` | T81, T93, T91, T90 |
| `[<- A`, `A ->[`, `?<- A` | `TO_LEFT` | T83, T89, T134 |
| `]-> A`, `A <-]`, `A <-?` | `FROM_RIGHT` | T85, T88, T135 |
| `]<- A`, `A ->]`, `A ->?`, `A ->` | `TO_RIGHT` | T86, T87, T92, T94 |

Read off `CommandExoArrowLeft.getMessageExoType`
(`CommandExoArrowLeft.java:180-201`) and
`CommandExoArrowRight.getMessageExoType`
(`CommandExoArrowRight.java:182-203`). **The edge glyph names a side,
not a direction**: `]-> A` comes *from* the right edge although its
arrow points right in the source (T85), and `A ->[` goes *to* the left
edge (T89).

- **`?` is a short arrow**: the same types, drawn a short distance
  from the lifeline instead of from the diagram edge
  (`CommandExoArrowAny.java:204-210`; compare T91's `─>│` with T93's
  `────>│`).
- `[<-> A` is bidirectional (`ARROW_BOTHDRESSING`,
  `CommandExoArrowAny.java:88-91`; T84).
- Decorations on the edge side and the participant side are mapped to
  the two ends by type (`CommandExoArrowAny.java:108-134`): `[o->`
  circles the edge end, `[x->` crosses it and keeps the head (T95);
  `[->x A` replaces the head with a cross, `[->o A` adds a circle (T96);
  `A o->]`, `A ->o]`, `A ->x]` (T97).
- A half head's part on an edge message follows `getArrowPart`
  (`CommandExoArrowAny.java:186-200`): `/` is bottom when the type's
  direction is +1 and top when -1, `\` the reverse (T98, T140).
- **In burl** an edge message is a `Message` whose `from` or `to` is
  `"["` or `"]"` -- the side, as written: `]-> A` has `from == "]"`.
  `?` and an omitted edge (`-> A`, `A ->`) take the side of the
  position they are written in (left form `"["`, right form `"]"`),
  and `?` sets `Message#short?`. Its activation is `Message#activation`,
  the whole run as written, with only the first character read into
  the flags.

## Oracle transcripts

Every transcript ran under **PlantUML 1.2026.3 / 208af3a**, as

```
PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml \
  plantuml/oracle.sh utxt < NNN.puml     # exit code, and the ASCII picture
PLANTUML=... plantuml/oracle.sh svg < NNN.puml   # data-diagram-type, and the heads
```

The utxt exit code is the one `oracle.sh` returned (the binary's own).
The SVG was read by `scratchpad/oracle/03/svgsum.pl`, which prints one
line per `<g class="message">` group using the legend of
[Every probed form](#every-probed-form); it reads only `data-entity-*`,
`<line>`, `<polygon>`, `<ellipse>` and `<text>`, so anything it prints
can be checked against the raw SVG beside the probe. "row" is the utxt
line(s) holding the arrow, trimmed. Where the whole utxt matters (edge
messages, activation bars, self-messages, reclassification), it is
quoted whole.

Three readings were taken off the raw SVG by hand rather than by the
summary: **T27 and T38** have their two crosses at x=28.47 and x=36.50,
the two ends of a line from 28.47 to 36.50 (the summary's first cut
lumped them on one side and was corrected); **T48** has exactly one
`<g class="message">` group (the visible message) although the utxt
keeps an empty row for the hidden one; **T58**'s message line runs from
(16.47, 55.07) to (47.50, 65.07); **T158**'s runs from (21.47, 72.77) to (47.50, 82.77); and **T150**'s activation bar is
`<rect fill="#00FF00" ... x="47.103" y="72.7739"/>`. The two half-barb
async heads were read the same way: T16 `-\\` barb to (37.50, 51.07)
above a line at y=55.07, T17 `-//` to y=59.07 below, T18 `\\-` below,
T19 `//-` above.

### Every probed form

This table is the heart of the area: every line probed, what the oracle
did with it, and what `PlantUML.parse` (`src/plantuml.cr` as it stands)
made of it. Each row is transcript `Tn`.

- **oracle**: `oracle.sh utxt` exit code, then the SVG's
  `data-diagram-type`. `SEQUENCE` is the only one that means the line
  was read as a message; `CLASS`, `ACTIVITY` and `DESCRIPTION` mean the
  sequence grammar refused a line and another diagram type took the
  whole source; `--` means no diagram (exit 200).
- **oracle drew**: one entry per SVG message group, `sender -> receiver`
  from `data-entity-1`/`data-entity-2`, then the line style and colour,
  then the glyphs at the left (`L:`) and right (`R:`) ends of the drawn
  line. Legend: `head>`/`head<` a filled full head (`ArrowHead.NORMAL`,
  `FULL`); `half-top`/`half-bottom` a filled half head, barb above or
  below the line; `open-head>` two stroked lines (`ASYNC`);
  `open-head>(half)` one stroked barb (`ASYNC` + a part); `cross` two
  thick crossed lines (`CROSSX`); `circle` an r=4 circle (`CIRCLE`). An
  edge message names its one participant twice. For a self-message the
  L/R reading is the loop's corner, not a head, and should be read off
  the utxt in the transcript instead. Nothing drawn under teoz (T104) is
  read by this summary.
- **burl**: `from->to`, `LineStyle`, `left_head`, `right_head`,
  `Direction`, then `c=` (`Arrow#color`) and `act=` (`+` activates,
  `-` deactivates, `*` creates, `!` destroys) when set. `Unsupported`
  is an `Unsupported` element for that line (the diagram is then not
  renderable).
- **verdict**: `agree`, `agree (both refuse)`, or the *Where burl
  differs* row(s) it belongs to.

| T | source (body lines) | oracle | oracle drew | burl | verdict |
|---|---|---|---|---|---|
| T1 | `A -> B` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T2 | `A --> B` | 0 SEQUENCE | A -> B dotted [R:head>] | A->B Dotted L=None R=Open LeftToRight | agree |
| T3 | `A ---> B` | 0 SEQUENCE | A -> B dotted [R:head>] | A->B Dotted L=None R=Open LeftToRight | agree |
| T4 | `A <- B` | 0 SEQUENCE | B -> A solid [L:head<] | A->B Solid L=Open R=None RightToLeft | D13 |
| T5 | `A <-- B` | 0 SEQUENCE | B -> A dotted [L:head<] | A->B Dotted L=Open R=None RightToLeft | D13 |
| T6 | `A <-> B` | 0 SEQUENCE | A -> B solid [L:head< R:head>] | A->B Solid L=Open R=Open Bidirectional | agree |
| T7 | `A <--> B` | 0 SEQUENCE | A -> B dotted [L:head< R:head>] | A->B Dotted L=Open R=Open Bidirectional | agree |
| T8 | `A ->> B` | 0 SEQUENCE | A -> B solid [R:open-head>] | A->B Solid L=None R=Thin LeftToRight | agree |
| T9 | `A -->> B` | 0 SEQUENCE | A -> B dotted [R:open-head>] | A->B Dotted L=None R=Thin LeftToRight | agree |
| T10 | `A <<- B` | 0 SEQUENCE | B -> A solid [L:open-head<] | A->B Solid L=Thin R=None RightToLeft | D13 |
| T11 | `A <<->> B` | 0 SEQUENCE | A -> B solid [L:open-head< R:open-head>] | A->B Solid L=Thin R=Thin Bidirectional | agree |
| T12 | `A -\ B` | 0 SEQUENCE | A -> B solid [R:half-top] | A->B Solid L=None R=HalfTop LeftToRight | agree |
| T13 | `A -/ B` | 0 SEQUENCE | A -> B solid [R:half-bottom] | A->B Solid L=None R=HalfBottom LeftToRight | agree |
| T14 | `A \- B` | 0 SEQUENCE | B -> A solid [L:half-bottom] | A->B Solid L=HalfTop R=None RightToLeft | D13 D2 |
| T15 | `A /- B` | 0 SEQUENCE | B -> A solid [L:half-top] | A->B Solid L=HalfBottom R=None RightToLeft | D13 D2 |
| T16 | `A -\\ B` | 0 SEQUENCE | A -> B solid [R:open-head>(half)] | A->B Solid L=None R=HalfTop LeftToRight | D4 |
| T17 | `A -// B` | 0 SEQUENCE | A -> B solid [R:open-head>(half)] | A->B Solid L=None R=HalfBottom LeftToRight | D4 |
| T18 | `A \\- B` | 0 SEQUENCE | B -> A solid [L:open-head<(half)] | A->B Solid L=HalfTop R=None RightToLeft | D13 D2 D4 |
| T19 | `A //- B` | 0 SEQUENCE | B -> A solid [L:open-head<(half)] | A->B Solid L=HalfBottom R=None RightToLeft | D13 D2 D4 |
| T20 | `A /-\ B` | 0 SEQUENCE | A -> B solid [L:head< R:half-top] | A->B Solid L=HalfBottom R=HalfTop Bidirectional | D3 |
| T21 | `A \-/ B` | 0 SEQUENCE | A -> B solid [L:head< R:half-bottom] | A->B Solid L=HalfTop R=HalfBottom Bidirectional | D3 |
| T22 | `A ->x B` | 0 SEQUENCE | A -> B solid [R:cross] | A->B Solid L=None R=Cross LeftToRight | agree |
| T23 | `A ->o B` | 0 SEQUENCE | A -> B solid [R:circle R:head>] | A->B Solid L=None R=Circle LeftToRight | D1 |
| T24 | `A x-> B` | 0 SEQUENCE | A -> B solid [L:cross R:head>] | A->B Solid L=Cross R=Open LeftToRight | agree |
| T25 | `A o-> B` | 0 SEQUENCE | A -> B solid [L:circle R:head>] | A->B Solid L=Circle R=Open LeftToRight | agree |
| T26 | `A o->o B` | 0 SEQUENCE | A -> B solid [L:circle R:circle R:head>] | A->B Solid L=Circle R=Circle LeftToRight | D1 |
| T27 | `A x->x B` | 0 SEQUENCE | A -> B solid [L:cross R:cross] | A->B Solid L=Cross R=Cross LeftToRight | agree |
| T28 | `A -x B` | 0 SEQUENCE | A -> B solid [R:cross] | A->B Solid L=None R=Cross LeftToRight | agree |
| T29 | `A x- B` | 0 SEQUENCE | A -> B solid [L:cross R:head>] | A->B Solid L=Cross R=None LeftToRight | D5 |
| T30 | `A -o B` | 0 CLASS |  | A->B Solid L=None R=Circle LeftToRight | D8 |
| T31 | `A o- B` | 0 CLASS |  | A->B Solid L=Circle R=None LeftToRight | D8 |
| T32 | `A - B` | 0 CLASS |  | A->B Solid L=None R=None LeftToRight | D8 |
| T33 | `A -- B` | 0 CLASS |  | A->B Dotted L=None R=None LeftToRight | D8 |
| T34 | `A <-x B` | 0 SEQUENCE | B -> A solid [L:head< R:cross] | A->B Solid L=Open R=Cross RightToLeft | D13 |
| T35 | `A x<- B` | 0 SEQUENCE | B -> A solid [L:cross] | A->B Solid L=Cross R=None RightToLeft | D13 |
| T36 | `A o<->o B` | 0 SEQUENCE | A -> B solid [L:circle L:head< R:circle R:head>] | A->B Solid L=Circle R=Circle Bidirectional | D1 |
| T37 | `A <->x B` | 0 SEQUENCE | A -> B solid [L:head< R:cross] | A->B Solid L=Open R=Cross Bidirectional | agree |
| T38 | `A x<->x B` | 0 SEQUENCE | A -> B solid [L:cross R:cross] | A->B Solid L=Cross R=Cross Bidirectional | agree |
| T39 | `A ->xB` | 0 SEQUENCE | A -> xB solid [R:head>] | A->B Solid L=None R=Cross LeftToRight | D6 |
| T40 | `Ax-> B` | 0 SEQUENCE | Ax -> B solid [R:head>] | Ax->B Solid L=None R=Open LeftToRight | agree |
| T41 | `A X-> B` | 0 SEQUENCE | A -> B solid [L:cross R:head>] | Unsupported | D7 |
| T42 | `A -[#red]> B` | 0 SEQUENCE | A -> B solid #FF0000 [R:head>] | A->B Solid L=None R=Open LeftToRight c=#red | agree |
| T43 | `A -[#red]-> B` | 0 SEQUENCE | A -> B dotted #FF0000 [R:head>] | A->B Dotted L=None R=Open LeftToRight c=#red | agree |
| T44 | `A -[bold]-> B` | 0 SEQUENCE | A -> B dotted [R:head>] | A->B Dotted L=None R=Open LeftToRight c=bold | agree |
| T45 | `A -[bold]> B` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight c=bold | agree |
| T46 | `A -[dashed]> B` | 0 SEQUENCE | A -> B dotted [R:head>] | A->B Solid L=None R=Open LeftToRight c=dashed | D9 |
| T47 | `A -[dotted]> B` | 0 SEQUENCE | A -> B dotted [R:head>] | A->B Solid L=None R=Open LeftToRight c=dotted | D9 |
| T48 | `A -[hidden]> B` `A -> B : visible` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight c=hidden ; A->B Solid L=None R=Open LeftToRight | D9 |
| T49 | `A -[#red,dashed]> B` | 0 SEQUENCE | A -> B dotted #FF0000 [R:head>] | A->B Solid L=None R=Open LeftToRight c=#red,dashed | D9 |
| T50 | `A -[plain]> B` | 0 CLASS |  | A->B Solid L=None R=Open LeftToRight c=plain | D10 |
| T51 | `A -[thickness=3]> B` | 0 CLASS |  | A->B Solid L=None R=Open LeftToRight c=thickness=3 | D10 |
| T52 | `A -[red]> B` | 200 -- |  | A->B Solid L=None R=Open LeftToRight c=red | D10 |
| T53 | `A [#red]-> B` | 0 SEQUENCE | A -> B solid #FF0000 [R:head>] | Unsupported | D11 |
| T54 | `A -[#red]-[#blue]> B` | 200 -- |  | Unsupported | agree (both refuse) |
| T55 | `A -[#red]->> B` | 0 SEQUENCE | A -> B dotted #FF0000 [R:open-head>] | A->B Dotted L=None R=Thin LeftToRight c=#red | agree |
| T56 | `A <-[#red]- B` | 0 SEQUENCE | B -> A dotted #FF0000 [L:head<] | A->B Dotted L=Open R=None RightToLeft c=#red | D13 |
| T57 | `A -_> B` | 0 SEQUENCE | A -> B solid [R:head>] | Unsupported | D12 |
| T58 | `A ->(10) B` | 0 SEQUENCE | A -> B (no horizontal line) | Unsupported | D12 |
| T59 | `A -> B :` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T60 | `A -> B` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T61 | `A->B:text` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T62 | `A -> B : a: b -> c` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T63 | `A -> B : line1\nline2` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | D24 |
| T64 | `A -> B :    padded` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T65 | `A -> A : self` | 0 SEQUENCE | A -> A solid [L:head< R:open-head<(half)] | A->A Solid L=None R=Open LeftToRight | agree |
| T66 | `A <- A : self left` | 0 SEQUENCE | A -> A solid [L:open-head<(half) R:head>] | A->A Solid L=Open R=None RightToLeft | D13 |
| T67 | `A -> B ++ : x` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=+ | agree |
| T68 | `A -> B ++ : x` `B -> A -- : y` | 0 SEQUENCE | A -> B solid [R:head>]; B -> A solid [L:head<] | A->B Solid L=None R=Open LeftToRight act=+ ; B->A Solid L=None R=Open LeftToRight act=- | D17 |
| T69 | `A -> B ** : x` | 0 SEQUENCE | A -> part2 solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=* | agree |
| T70 | `A -> B !! : x` | 0 SEQUENCE | A -> B solid [R:cross R:head>] | A->B Solid L=None R=Open LeftToRight act=! | agree |
| T71 | `A -> B ++ #red : x` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=+ | agree |
| T72 | `A -> B ++#red : x` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=+ | agree |
| T73 | `A -> B ++ : x` `B -> C --++ : y` | 0 SEQUENCE | A -> B solid [R:head>]; B -> C solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=+ ; B->C Solid L=None R=Open LeftToRight act=+- | agree |
| T74 | `A -> B ++-- : x` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=+- | D17 |
| T75 | `A -> B ++ -- : x` | 0 ACTIVITY |  | A->B Solid L=None R=Open LeftToRight act=+- | D16 |
| T76 | `A -> B++ : x` | 0 SEQUENCE | A -> B solid [R:head>] | A->B++ Solid L=None R=Open LeftToRight | D14 |
| T77 | `A -> B #red : x` | 0 SEQUENCE | A -> B solid [R:head>] | Unsupported | D15 |
| T78 | `A ++-> B : x` | 200 -- |  | Unsupported | agree |
| T79 | `A -> B : hi ++` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T80 | `Zed -> Amy : x` `Bob -> Zed : y` | 0 SEQUENCE | Zed -> Amy solid [R:head>]; Bob -> Zed solid [L:head<] | Zed->Amy Solid L=None R=Open LeftToRight ; Bob->Zed Solid L=None R=Open LeftToRight | agree |
| T81 | `[-> A : x` | 0 SEQUENCE | A -> A solid [R:head>] | [->A Solid L=None R=Open LeftToRight | agree |
| T82 | `[--> A : x` | 0 SEQUENCE | A -> A dotted [R:head>] | [->A Dotted L=None R=Open LeftToRight | agree |
| T83 | `[<- A : x` | 0 SEQUENCE | A -> A solid [L:head<] | [->A Solid L=Open R=None RightToLeft | agree |
| T84 | `[<-> A : x` | 0 SEQUENCE | A -> A solid [L:head< R:head>] | [->A Solid L=Open R=Open Bidirectional | agree |
| T85 | `]-> A : x` | 0 SEQUENCE | A -> A solid [L:head<] | ]->A Solid L=None R=Open LeftToRight | agree |
| T86 | `]<- A : x` | 0 SEQUENCE | A -> A solid [R:head>] | ]->A Solid L=Open R=None RightToLeft | agree |
| T87 | `A ->] : x` | 0 SEQUENCE | A -> A solid [R:head>] | A->] Solid L=None R=Open LeftToRight | agree |
| T88 | `A <-] : x` | 0 SEQUENCE | A -> A solid [L:head<] | A->] Solid L=Open R=None RightToLeft | agree |
| T89 | `A ->[ : x` | 0 SEQUENCE | A -> A solid [L:head<] | A->[ Solid L=None R=Open LeftToRight | agree |
| T90 | `A <-[ : x` | 0 SEQUENCE | A -> A solid [R:head>] | A->[ Solid L=Open R=None RightToLeft | agree |
| T91 | `?-> A : x` | 0 SEQUENCE | A -> A solid [R:head>] | ?->A Solid L=None R=Open LeftToRight | D18 |
| T92 | `A ->? : x` | 0 SEQUENCE | A -> A solid [R:head>] | A->? Solid L=None R=Open LeftToRight | D18 |
| T93 | `-> A : x` | 0 SEQUENCE | A -> A solid [R:head>] | Unsupported | D19 |
| T94 | `A -> : x` | 0 SEQUENCE | A -> A solid [R:head>] | Unsupported | D19 |
| T95 | `[o-> A : x` `[x-> A : y` | 0 SEQUENCE | A -> A solid [L:circle R:head>]; A -> A solid [L:cross R:head>] | [->A Solid L=Circle R=Open LeftToRight ; [->A Solid L=Cross R=Open LeftToRight | agree |
| T96 | `[->o A : x` `[->x A : y` | 0 SEQUENCE | A -> A solid [R:circle R:head>]; A -> A solid [R:cross] | [->A Solid L=None R=Circle LeftToRight ; [->A Solid L=None R=Cross LeftToRight | D1 |
| T97 | `A o->] : x` `A ->o] : y` `A ->x] : z` | 0 SEQUENCE | A -> A solid [L:circle R:head>]; A -> A solid [R:circle R:head>]; A -> A solid [R:cross] | A->] Solid L=Circle R=Open LeftToRight ; A->] Solid L=None R=Circle LeftToRight ; A->] Solid L=None R=Cross LeftToRight | D1 |
| T98 | `[->> A : x` `[-\ A : y` `[-/ A : z` | 0 SEQUENCE | A -> A solid [R:open-head>]; A -> A solid [R:half-top]; A -> A solid [R:half-bottom] | [->A Solid L=None R=Thin LeftToRight ; [->A Solid L=None R=HalfTop LeftToRight ; [->A Solid L=None R=HalfBottom LeftToRight | agree |
| T99 | `[-[#red]-> A : x` | 0 SEQUENCE | A -> A dotted #FF0000 [R:head>] | [->A Dotted L=None R=Open LeftToRight c=#red | agree |
| T100 | `[-> A ++ : x` `[-> A +-*! : y` | 0 SEQUENCE | A -> A solid [R:head>]; A -> A solid [R:head>] | [->A Solid L=None R=Open LeftToRight act=+ ; Unsupported | D20 |
| T101 | `[- A : x` | 200 -- |  | [->A Solid L=None R=None LeftToRight | D8 |
| T102 | `A -> B & C : x` | 0 SEQUENCE | A -> B solid [R:head>] | Unsupported | D21 |
| T103 | `A -> B : x` `& A -> C : y` | 0 SEQUENCE | A -> B solid [R:head>]; A -> C solid [R:head>] | A->B Solid L=None R=Open LeftToRight ; Unsupported | D21 |
| T104 | `!pragma teoz true` `{s} A -> B : x` `{e} B -> A : y` `{s} <-> {e} : dur` | 0 SEQUENCE |  | Unsupported ; Unsupported ; Unsupported ; {s}->{e} Solid L=Open R=Open Bidirectional | D21 D25 |
| T105 | `A -> B <<stereo>> : x` | 0 SEQUENCE | A -> B solid [R:head>] | Unsupported | D21 |
| T106 | `A -> B [[http://example.com]] : x` | 0 SEQUENCE | A -> B solid [R:head>] | Unsupported | D21 |
| T107 | `"Long A" -> "Long B" : x` | 0 SEQUENCE | Long A -> Long B solid [R:head>] | Long A->Long B Solid L=None R=Open LeftToRight | agree |
| T108 | `"Long A" as LA -> B : x` | 0 SEQUENCE | LA -> B solid [R:head>] | Unsupported | D21 |
| T109 | `A$ -> B : x` | 0 CLASS |  | A$->B Solid L=None R=Open LeftToRight | D23 |
| T110 | `A  ->	 B : x` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T111 | `A => B : x` | 0 CLASS |  | Unsupported | agree (both refuse) |
| T112 | `A >- B : x` | 200 -- |  | Unsupported | agree (both refuse) |
| T113 | `A -< B : x` | 200 -- |  | Unsupported | agree (both refuse) |
| T114 | `A <<<- B : x` | 200 -- |  | Unsupported | agree (both refuse) |
| T115 | `A ->>> B : x` | 200 -- |  | Unsupported | agree (both refuse) |
| T116 | `A -\/ B : x` | 200 -- |  | Unsupported | agree (both refuse) |
| T117 | `A ->>o B : x` | 0 SEQUENCE | A -> B solid [R:circle R:open-head>] | A->B Solid L=None R=Circle LeftToRight | D1 |
| T118 | `A (10)<- B : x` | 0 SEQUENCE | B -> A (no horizontal line) | Unsupported | D12 D13 |
| T119 | `A <<-- B : x` | 0 SEQUENCE | B -> A dotted [L:open-head<] | A->B Dotted L=Thin R=None RightToLeft | D13 |
| T120 | `A -[#red]x B : x` | 0 SEQUENCE | A -> B solid #FF0000 [R:cross] | A->B Solid L=None R=Cross LeftToRight c=#red | agree |
| T121 | `A->xB:y` | 0 SEQUENCE | A -> xB solid [R:head>] | A->B Solid L=None R=Cross LeftToRight | D6 |
| T122 | `A -[#red]- B : x` | 0 CLASS |  | A->B Dotted L=None R=None LeftToRight c=#red | D8 |
| T123 | `A x-[#red]-> B : x` | 0 SEQUENCE | A -> B dotted #FF0000 [L:cross R:head>] | A->B Dotted L=Cross R=Open LeftToRight c=#red | agree |
| T124 | `A -> B ** : x` `A -> B : again` | 0 SEQUENCE | A -> part2 solid [R:head>]; A -> part2 solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=* ; A->B Solid L=None R=Open LeftToRight | agree |
| T125 | `A -[#red,bold]> B : x` | 0 SEQUENCE | A -> B solid #FF0000 [R:head>] | A->B Solid L=None R=Open LeftToRight c=#red,bold | agree |
| T126 | `A -[#red;#blue]> B : x` | 0 DESCRIPTION |  | A->B Solid L=None R=Open LeftToRight c=#red;#blue | D10 |
| T127 | `A.b -> c@d : x` | 0 SEQUENCE | A.b -> c.d solid [R:head>] | A.b->c@d Solid L=None R=Open LeftToRight | agree |
| T128 | `A -> B -- : x` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=- | D17 |
| T129 | `A -> B : x` `A -> B !! : y` `A -> B : z` | 0 SEQUENCE | A -> B solid [R:head>]; A -> B solid [R:cross R:head>]; A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight ; A->B Solid L=None R=Open LeftToRight act=! ; A->B Solid L=None R=Open LeftToRight | agree |
| T130 | `A --\\ B : x` | 0 SEQUENCE | A -> B dotted [R:open-head>(half)] | A->B Dotted L=None R=HalfTop LeftToRight | D4 |
| T131 | `A -->o B : x` | 0 SEQUENCE | A -> B dotted [R:circle R:head>] | A->B Dotted L=None R=Circle LeftToRight | D1 |
| T132 | `[x<- A : x` | 0 SEQUENCE | A -> A solid [L:cross] | [->A Solid L=Cross R=None RightToLeft | agree |
| T133 | `A <-x] : x` | 0 SEQUENCE | A -> A solid [L:head< R:cross] | A->] Solid L=Open R=Cross RightToLeft | agree |
| T134 | `?<- A : x` | 0 SEQUENCE | A -> A solid [L:head<] | ?->A Solid L=Open R=None RightToLeft | D18 |
| T135 | `A <-? : x` | 0 SEQUENCE | A -> A solid [L:head<] | A->? Solid L=Open R=None RightToLeft | D18 |
| T136 | `[<-- A : x` | 0 SEQUENCE | A -> A dotted [L:head<] | [->A Dotted L=Open R=None RightToLeft | agree |
| T137 | `A -->] : x` | 0 SEQUENCE | A -> A dotted [R:head>] | A->] Dotted L=None R=Open LeftToRight | agree |
| T138 | `A ->]] : x` | 200 -- |  | Unsupported | agree (both refuse) |
| T139 | `A -\ ] : x` | 200 -- |  | A->] Solid L=None R=HalfTop LeftToRight | D22 |
| T140 | `A \-] : x` | 0 SEQUENCE | A -> A solid [L:half-bottom] | A->] Solid L=HalfTop R=None RightToLeft | D2 |
| T141 | `Zed <- Amy : x` | 0 SEQUENCE | Amy -> Zed solid [L:head<] | Zed->Amy Solid L=Open R=None RightToLeft | D13 |
| T142 | `A -> B **++ : x` | 0 ACTIVITY |  | A->B Solid L=None R=Open LeftToRight act=+* | D16 |
| T143 | `A -> B !!++ : x` | 0 ACTIVITY |  | A->B Solid L=None R=Open LeftToRight act=+! | D16 |
| T144 | `A -> B ++!! : x` | 0 ACTIVITY |  | A->B Solid L=None R=Open LeftToRight act=+! | D16 |
| T145 | `A->B` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T146 | `A -> A ++ : x` `A -> A -- : y` | 0 SEQUENCE | A -> A solid [L:head< R:open-head<(half)]; A -> A solid [L:head< R:open-head<(half)] | A->A Solid L=None R=Open LeftToRight act=+ ; A->A Solid L=None R=Open LeftToRight act=- | agree |
| T147 | `A -> B ++ : x` `B -> C ++ : y` `C --> B -- : r1` `B --> A -- : r2` | 0 SEQUENCE | A -> B solid [R:head>]; B -> C solid [R:head>]; C -> B dotted [L:head<]; B -> A dotted [L:head<] | A->B Solid L=None R=Open LeftToRight act=+ ; B->C Solid L=None R=Open LeftToRight act=+ ; C->B Dotted L=None R=Open LeftToRight act=- ; B->A Dotted L=None R=Open LeftToRight act=- | agree |
| T148 | `participant A` `A -> B : x` | 0 SEQUENCE | A -> B solid [R:head>] | ParticipantDecl ; A->B Solid L=None R=Open LeftToRight | agree |
| T149 | `A ---->> B : x` | 0 SEQUENCE | A -> B dotted [R:open-head>] | A->B Dotted L=None R=Thin LeftToRight | agree |
| T150 | `A -> B ++ #00FF00 : x` `B --> A -- : y` | 0 SEQUENCE | A -> B solid [R:head>]; B -> A dotted [L:head<] | A->B Solid L=None R=Open LeftToRight act=+ ; B->A Dotted L=None R=Open LeftToRight act=- | agree |
| T151 | `A -> B ++ : x` `A -> B -- : y` `A -> B : z` | 0 SEQUENCE | A -> B solid [R:head>]; A -> B solid [R:head>]; A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight act=+ ; A->B Solid L=None R=Open LeftToRight act=- ; A->B Solid L=None R=Open LeftToRight | D17 |
| T152 | `A -> B : x` `A -> B ++ : y` `A -> B : z` | 0 SEQUENCE | A -> B solid [R:head>]; A -> B solid [R:head>]; A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight ; A->B Solid L=None R=Open LeftToRight act=+ ; A->B Solid L=None R=Open LeftToRight | agree |
| T153 | `A -> ] : x` | 200 -- |  | A->] Solid L=None R=Open LeftToRight | D22 |
| T154 | `[ -> A : x` | 200 -- |  | [->A Solid L=None R=Open LeftToRight | D22 |
| T155 | `A -> B : trailing   ` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight | agree |
| T156 | `A -> "B" : x` `participant "B"` | 0 SEQUENCE | A -> B solid [R:head>] | A->B Solid L=None R=Open LeftToRight ; ParticipantDecl | agree |
| T157 | `{s} <-> {e} : dur` | 200 -- |  | {s}->{e} Solid L=Open R=Open Bidirectional | D25 |
| T158 | `A (5)<->(5) B : x` | 0 SEQUENCE | A -> B (no horizontal line) | Unsupported | D12 |
| T159 | `!pragma teoz true` `A -> B & C : x` | 0 SEQUENCE |  | Unsupported ; Unsupported | D21 |

### The transcripts

#### T1
```
@startuml
A -> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>]`

#### T2
```
@startuml
A --> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:head>]`

#### T3
```
@startuml
A ---> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:head>]`

#### T4
```
@startuml
A <- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A solid [L:head<]`

#### T5
```
@startuml
A <-- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<─ ─ ─ ─ ─ ─│` · `msg1 B -> A dotted [L:head<]`

#### T6
```
@startuml
A <-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:head< R:head>]`

#### T7
```
@startuml
A <--> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [L:head< R:head>]`

#### T8
```
@startuml
A ->> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:open-head>]`

#### T9
```
@startuml
A -->> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:open-head>]`

#### T10
```
@startuml
A <<- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A solid [L:open-head<]`

#### T11
```
@startuml
A <<->> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:open-head< R:open-head>]`

#### T12
```
@startuml
A -\ B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:half-top]`

#### T13
```
@startuml
A -/ B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:half-bottom]`

#### T14
```
@startuml
A \- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A solid [L:half-bottom]`

#### T15
```
@startuml
A /- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A solid [L:half-top]`

#### T16
```
@startuml
A -\\ B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:open-head>(half)]`

#### T17
```
@startuml
A -// B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:open-head>(half)]`

#### T18
```
@startuml
A \\- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A solid [L:open-head<(half)]`

#### T19
```
@startuml
A //- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A solid [L:open-head<(half)]`

#### T20
```
@startuml
A /-\ B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:head< R:half-top]`

#### T21
```
@startuml
A \-/ B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:head< R:half-bottom]`

#### T22
```
@startuml
A ->x B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:cross]`

#### T23
```
@startuml
A ->o B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:circle R:head>]`

#### T24
```
@startuml
A x-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:cross R:head>]`

#### T25
```
@startuml
A o-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [L:circle R:head>]`

#### T26
```
@startuml
A o->o B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [L:circle R:circle R:head>]`

#### T27
```
@startuml
A x->x B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:cross R:cross]`

#### T28
```
@startuml
A -x B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:cross]`

#### T29
```
@startuml
A x- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:cross R:head>]`

#### T30
```
@startuml
A -o B
@enduml
```
utxt **exit 0** · svg `CLASS`

```
┌─┐  ┌─┐
│A│  │B│
├─┤--├─┤
└─┘  └─┘
```

#### T31
```
@startuml
A o- B
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T32
```
@startuml
A - B
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T33
```
@startuml
A -- B
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T34
```
@startuml
A <-x B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 B -> A solid [L:head< R:cross]`

#### T35
```
@startuml
A x<- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A solid [L:cross]`

#### T36
```
@startuml
A o<->o B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:circle L:head< R:circle R:head>]`

#### T37
```
@startuml
A <->x B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:head< R:cross]`

#### T38
```
@startuml
A x<->x B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:cross R:cross]`

#### T39
```
@startuml
A ->xB
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│────────────>│` · `msg1 A -> xB solid [R:head>]`

#### T40
```
@startuml
Ax-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│────────────>│` · `msg1 Ax -> B solid [R:head>]`

#### T41
```
@startuml
A X-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<──────────>│` · `msg1 A -> B solid [L:cross R:head>]`

#### T42
```
@startuml
A -[#red]> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid #FF0000 [R:head>]`

#### T43
```
@startuml
A -[#red]-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted #FF0000 [R:head>]`

#### T44
```
@startuml
A -[bold]-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:head>]`

#### T45
```
@startuml
A -[bold]> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>]`

#### T46
```
@startuml
A -[dashed]> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:head>]`

#### T47
```
@startuml
A -[dotted]> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:head>]`

#### T48
```
@startuml
A -[hidden]> B
A -> B : visible
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "visible"`

#### T49
```
@startuml
A -[#red,dashed]> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted #FF0000 [R:head>]`

#### T50
```
@startuml
A -[plain]> B
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T51
```
@startuml
A -[thickness=3]> B
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T52
```
@startuml
A -[red]> B
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T53
```
@startuml
A [#red]-> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid #FF0000 [R:head>]`

#### T54
```
@startuml
A -[#red]-[#blue]> B
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T55
```
@startuml
A -[#red]->> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted #FF0000 [R:open-head>]`

#### T56
```
@startuml
A <-[#red]- B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<─ ─ ─ ─ ─ ─│` · `msg1 B -> A dotted #FF0000 [L:head<]`

#### T57
```
@startuml
A -_> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>]`

#### T58
```
@startuml
A ->(10) B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B (no horizontal line)`

#### T59
```
@startuml
A -> B :
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>]`

#### T60
```
@startuml
A -> B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>]`

#### T61
```
@startuml
A->B:text
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "text"`

#### T62
```
@startuml
A -> B : a: b -> c
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "a: b -&gt; c"`

#### T63
```
@startuml
A -> B : line1\nline2
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │   line1    │
      │   line2    │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

```
msg1 A -> B solid [R:head>] "line1|line2"
```

#### T64
```
@startuml
A -> B :    padded
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "padded"`

#### T65
```
@startuml
A -> A : self
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐
     │A│
     └┬┘
      │────┐
      │    │ self
      │<───┘
     ┌┴┐
     │A│
     └─┘
```

```
msg1 A -> A solid [L:head< R:open-head<(half)] "self"
```

#### T66
```
@startuml
A <- A : self left
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
               ┌─┐
               │A│
               └┬┘
 ────┐          │
     │ self left│
 <───┘          │
               ┌┴┐
               │A│
               └─┘
```

```
msg1 A -> A solid [L:open-head<(half) R:head>] "self left"
```

#### T67
```
@startuml
A -> B ++ : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│─────────> │ │` · `msg1 A -> B solid [R:head>] "x"`

#### T68
```
@startuml
A -> B ++ : x
B -> A -- : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    x      ┌┴┐
      │─────────> │ │
      │           └┬┘
      │     y      │
      │<───────────│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

```
msg1 A -> B solid [R:head>] "x"
msg2 B -> A solid [L:head<] "y"
```

#### T69
```
@startuml
A -> B ** : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐
     │A│
     └┬┘
      │    x      ┌─┐
      │─────────> │B│
     ┌┴┐          └┬┘
     │A│
     └─┘
```

```
msg1 A -> part2 solid [R:head>] "x|B"
```

#### T70
```
@startuml
A -> B !! : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:cross R:head>] "x"`

#### T71
```
@startuml
A -> B ++ #red : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│─────────> │ │` · `msg1 A -> B solid [R:head>] "x"`

#### T72
```
@startuml
A -> B ++#red : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│─────────> │ │` · `msg1 A -> B solid [R:head>] "x"`

#### T73
```
@startuml
A -> B ++ : x
B -> C --++ : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│─────────> │ │           │
│            │─────────> │ │
```

```
msg1 A -> B solid [R:head>] "x"
msg2 B -> C solid [R:head>] "y"
```

#### T74
```
@startuml
A -> B ++-- : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    x      ┌┴┐
      │─────────> │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
      │           │ │
     ┌┴┐          │ │
     │A│          │ │
     └─┘          │ │
                  └┬┘
```

```
msg1 A -> B solid [R:head>] "x"
```

#### T75
```
@startuml
A -> B ++ -- : x
@enduml
```
utxt **exit 0** · svg `ACTIVITY`

```
┌─┐  ┌───────────┐
│A│  │B ++ -- : x│
├─┤--├───────────┤
└─┘  └───────────┘
```

#### T76
```
@startuml
A -> B++ : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│─────────> │ │` · `msg1 A -> B solid [R:head>] "x"`

#### T77
```
@startuml
A -> B #red : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "x"`

#### T78
```
@startuml
A ++-> B : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T79
```
@startuml
A -> B : hi ++
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "hi ++"`

#### T80
```
@startuml
Zed -> Amy : x
Bob -> Zed : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│─────────────>│              │
│<────────────────────────────│
```

```
msg1 Zed -> Amy solid [R:head>] "x"
msg2 Bob -> Zed solid [L:head<] "y"
```

#### T81
```
@startuml
[-> A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `────>│` · `msg1 A -> A solid [R:head>] "x"`

#### T82
```
@startuml
[--> A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `─ ─>│` · `msg1 A -> A dotted [R:head>] "x"`

#### T83
```
@startuml
[<- A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `<────│` · `msg1 A -> A solid [L:head<] "x"`

#### T84
```
@startuml
[<-> A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `<───>│` · `msg1 A -> A solid [L:head< R:head>] "x"`

#### T85
```
@startuml
]-> A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<────` · `msg1 A -> A solid [L:head<] "x"`

#### T86
```
@startuml
]<- A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│────>` · `msg1 A -> A solid [R:head>] "x"`

#### T87
```
@startuml
A ->] : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│────>` · `msg1 A -> A solid [R:head>] "x"`

#### T88
```
@startuml
A <-] : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<────` · `msg1 A -> A solid [L:head<] "x"`

#### T89
```
@startuml
A ->[ : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `<────│` · `msg1 A -> A solid [L:head<] "x"`

#### T90
```
@startuml
A <-[ : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `────>│` · `msg1 A -> A solid [R:head>] "x"`

#### T91
```
@startuml
?-> A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐
     │A│
     └┬┘
    x │
    ─>│
     ┌┴┐
     │A│
     └─┘
```

```
msg1 A -> A solid [R:head>] "x"
```

#### T92
```
@startuml
A ->? : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐
     │A│
     └┬┘
      │x
      │─>
     ┌┴┐
     │A│
     └─┘
```

```
msg1 A -> A solid [R:head>] "x"
```

#### T93
```
@startuml
-> A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐
     │A│
     └┬┘
  x   │
 ────>│
     ┌┴┐
     │A│
     └─┘
```

```
msg1 A -> A solid [R:head>] "x"
```

#### T94
```
@startuml
A -> : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐
     │A│
     └┬┘
      │ x
      │────>
     ┌┴┐
     │A│
     └─┘
```

```
msg1 A -> A solid [R:head>] "x"
```

#### T95
```
@startuml
[o-> A : x
[x-> A : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
─>
<────────>
```

```
msg1 A -> A solid [L:circle R:head>] "x"
msg2 A -> A solid [L:cross R:head>] "y"
```

#### T96
```
@startuml
[->o A : x
[->x A : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
────>│
────>│
```

```
msg1 A -> A solid [R:circle R:head>] "x"
msg2 A -> A solid [R:cross] "y"
```

#### T97
```
@startuml
A o->] : x
A ->o] : y
A ->x] : z
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│─────────>
│─>
│─────────>
```

```
msg1 A -> A solid [L:circle R:head>] "x"
msg2 A -> A solid [R:circle R:head>] "y"
msg3 A -> A solid [R:cross] "z"
```

#### T98
```
@startuml
[->> A : x
[-\ A : y
[-/ A : z
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
────>│
────>│
────>│
```

```
msg1 A -> A solid [R:open-head>] "x"
msg2 A -> A solid [R:half-top] "y"
msg3 A -> A solid [R:half-bottom] "z"
```

#### T99
```
@startuml
[-[#red]-> A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `─ ─>│` · `msg1 A -> A dotted #FF0000 [R:head>] "x"`

#### T100
```
@startuml
[-> A ++ : x
[-> A +-*! : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
───>│ │
───>││ │
```

```
msg1 A -> A solid [R:head>] "x"
msg2 A -> A solid [R:head>] "y"
```

#### T101
```
@startuml
[- A : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T102
```
@startuml
A -> B & C : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │     x      │            │
      │───────────>│            │
     ┌┴┐          ┌┴┐          ┌┴┐
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

```
msg1 A -> B solid [R:head>] "x"
```

#### T103
```
@startuml
A -> B : x
& A -> C : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│───────────>│            │
│────────────────────────>│
```

```
msg1 A -> B solid [R:head>] "x"
msg2 A -> C solid [R:head>] "y"
```

#### T104
```
@startuml
!pragma teoz true
{s} A -> B : x
{e} B -> A : y
{s} <-> {e} : dur
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│───────────>│
│<───────────│
```

#### T105
```
@startuml
A -> B <<stereo>> : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "x"`

#### T106
```
@startuml
A -> B [[http://example.com]] : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "x"`

#### T107
```
@startuml
"Long A" -> "Long B" : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│─────────────────>│` · `msg1 Long A -> Long B solid [R:head>] "x"`

#### T108
```
@startuml
"Long A" as LA -> B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│──────────────>│` · `msg1 LA -> B solid [R:head>] "x"`

#### T109
```
@startuml
A$ -> B : x
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T110
```
@startuml
A  ->	 B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "x"`

#### T111
```
@startuml
A => B : x
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T112
```
@startuml
A >- B : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T113
```
@startuml
A -< B : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T114
```
@startuml
A <<<- B : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T115
```
@startuml
A ->>> B : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T116
```
@startuml
A -\/ B : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T117
```
@startuml
A ->>o B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:circle R:open-head>] "x"`

#### T118
```
@startuml
A (10)<- B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───────────│` · `msg1 B -> A (no horizontal line) "x"`

#### T119
```
@startuml
A <<-- B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<─ ─ ─ ─ ─ ─│` · `msg1 B -> A dotted [L:open-head<] "x"`

#### T120
```
@startuml
A -[#red]x B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid #FF0000 [R:cross] "x"`

#### T121
```
@startuml
A->xB:y
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│────────────>│` · `msg1 A -> xB solid [R:head>] "y"`

#### T122
```
@startuml
A -[#red]- B : x
@enduml
```
utxt **exit 0** · svg `CLASS`

#### T123
```
@startuml
A x-[#red]-> B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted #FF0000 [L:cross R:head>] "x"`

#### T124
```
@startuml
A -> B ** : x
A -> B : again
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│─────────> │B│
│───────────>│
```

```
msg1 A -> part2 solid [R:head>] "x|B"
msg2 A -> part2 solid [R:head>] "again"
```

#### T125
```
@startuml
A -[#red,bold]> B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid #FF0000 [R:head>] "x"`

#### T126
```
@startuml
A -[#red;#blue]> B : x
@enduml
```
utxt **exit 0** · svg `DESCRIPTION`

#### T127
```
@startuml
A.b -> c@d : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│─────────────>│` · `msg1 A.b -> c.d solid [R:head>] "x"`

#### T128
```
@startuml
A -> B -- : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "x"`

#### T129
```
@startuml
A -> B : x
A -> B !! : y
A -> B : z
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│───────────>X
│───────────>│
│───────────>│
```

```
msg1 A -> B solid [R:head>] "x"
msg2 A -> B solid [R:cross R:head>] "y"
msg3 A -> B solid [R:head>] "z"
```

#### T130
```
@startuml
A --\\ B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:open-head>(half)] "x"`

#### T131
```
@startuml
A -->o B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:circle R:head>] "x"`

#### T132
```
@startuml
[x<- A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `<────│` · `msg1 A -> A solid [L:cross] "x"`

#### T133
```
@startuml
A <-x] : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<───>` · `msg1 A -> A solid [L:head< R:cross] "x"`

#### T134
```
@startuml
?<- A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `<─│` · `msg1 A -> A solid [L:head<] "x"`

#### T135
```
@startuml
A <-? : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<─` · `msg1 A -> A solid [L:head<] "x"`

#### T136
```
@startuml
[<-- A : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `<─ ─ │` · `msg1 A -> A dotted [L:head<] "x"`

#### T137
```
@startuml
A -->] : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─>` · `msg1 A -> A dotted [R:head>] "x"`

#### T138
```
@startuml
A ->]] : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T139
```
@startuml
A -\ ] : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T140
```
@startuml
A \-] : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│<────` · `msg1 A -> A solid [L:half-bottom] "x"`

#### T141
```
@startuml
Zed <- Amy : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌───┐          ┌───┐
     │Zed│          │Amy│
     └─┬─┘          └─┬─┘
       │      x       │
       │<─────────────│
     ┌─┴─┐          ┌─┴─┐
     │Zed│          │Amy│
     └───┘          └───┘
```

```
msg1 Amy -> Zed solid [L:head<] "x"
```

#### T142
```
@startuml
A -> B **++ : x
@enduml
```
utxt **exit 0** · svg `ACTIVITY`

#### T143
```
@startuml
A -> B !!++ : x
@enduml
```
utxt **exit 0** · svg `ACTIVITY`

#### T144
```
@startuml
A -> B ++!! : x
@enduml
```
utxt **exit 0** · svg `ACTIVITY`

#### T145
```
@startuml
A->B
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>]`

#### T146
```
@startuml
A -> A ++ : x
A -> A -- : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│A│    ────┐
│     <───┘
│────┐
```

```
msg1 A -> A solid [L:head< R:open-head<(half)] "x"
msg2 A -> A solid [L:head< R:open-head<(half)] "y"
```

#### T147
```
@startuml
A -> B ++ : x
B -> C ++ : y
C --> B -- : r1
B --> A -- : r2
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │    x      ┌┴┐           │
      │─────────> │ │           │
      │           │ │           │
      │           │ │    y     ┌┴┐
      │           │ │ ────────>│ │
      │           │ │          └┬┘
      │           │ │    r1     │
      │           │ │ <─ ─ ─ ─ ─│
      │           └┬┘           │
      │    r2      │            │
      │<─ ─ ─ ─ ─ ─│            │
     ┌┴┐          ┌┴┐          ┌┴┐
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

```
msg1 A -> B solid [R:head>] "x"
msg2 B -> C solid [R:head>] "y"
msg3 C -> B dotted [L:head<] "r1"
msg4 B -> A dotted [L:head<] "r2"
```

#### T148
```
@startuml
participant A
A -> B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "x"`

#### T149
```
@startuml
A ---->> B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│ ─ ─ ─ ─ ─ >│` · `msg1 A -> B dotted [R:open-head>] "x"`

#### T150
```
@startuml
A -> B ++ #00FF00 : x
B --> A -- : y
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
│─────────> │ │
│<─ ─ ─ ─ ─ ─│
```

```
msg1 A -> B solid [R:head>] "x"
msg2 B -> A dotted [L:head<] "y"
```

#### T151
```
@startuml
A -> B ++ : x
A -> B -- : y
A -> B : z
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    x      ┌┴┐
      │─────────> │ │
      │           │ │
      │    y      │ │
      │─────────> │ │
      │           │ │
      │    z      │ │
      │─────────> │ │
     ┌┴┐          │ │
     │A│          │ │
     └─┘          │ │
                  └┬┘
```

```
msg1 A -> B solid [R:head>] "x"
msg2 A -> B solid [R:head>] "y"
msg3 A -> B solid [R:head>] "z"
```

#### T152
```
@startuml
A -> B : x
A -> B ++ : y
A -> B : z
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │     x      │
      │───────────>│
      │            │
      │    y      ┌┴┐
      │─────────> │ │
      │           │ │
      │    z      │ │
      │─────────> │ │
     ┌┴┐          │ │
     │A│          │ │
     └─┘          │ │
                  └┬┘
```

```
msg1 A -> B solid [R:head>] "x"
msg2 A -> B solid [R:head>] "y"
msg3 A -> B solid [R:head>] "z"
```

#### T153
```
@startuml
A -> ] : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T154
```
@startuml
[ -> A : x
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T155
```
@startuml
A -> B : trailing   
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "trailing"`

#### T156
```
@startuml
A -> "B" : x
participant "B"
@enduml
```
utxt **exit 0** · svg `SEQUENCE` · row `│───────────>│` · `msg1 A -> B solid [R:head>] "x"`

#### T157
```
@startuml
{s} <-> {e} : dur
@enduml
```
utxt **exit 200** (`Syntax Error?` at line 2) · svg `no diagram`

#### T158
```
@startuml
A (5)<->(5) B : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │     x      │
      │<──────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

```
msg1 A -> B (no horizontal line) "x"
```

#### T159
```
@startuml
!pragma teoz true
A -> B & C : x
@enduml
```
utxt **exit 0** · svg `SEQUENCE`

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │     x      │            │
      │───────────>│            │
     ┌┴┐          ┌┴┐          ┌┴┐
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

### T160. A bad colour in the bracket is refused in a sequence diagram; the "accepted" reading is a class diagram

Measured 2026-10-05 by lane-puml-h23 with the 1.2026.3 / 208af3a binary
run directly (`$PLANTUML -tutxt -pipe`, and `-syntax -pipe` for the
last column), not through `oracle.sh`. A support-seat probe reported
`A -[#yllow]> B : m` as accepted, exit 0. It is, but only where no line
before it fixes the diagram as a sequence diagram: there the oracle
falls back to a class diagram (09 T40, D26). With a `participant` line
first, the bracket's colour is looked up and an unknown one fails the
line.

```
@startuml
participant A
participant B
<line 4>
@enduml
```

| line 4 | exit | `-syntax` |
|---|---|---|
| `A -[#yllow]> B : m` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `A -[#12345Z]> B : m` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `A -[#yllow,dashed]> B : m` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `A -> B #yllow : m` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `A -[#yellow]> B : m` | 0 | `SEQUENCE` / `(2 participants)` |

The class-diagram case, whole:

```
@startuml
A -> B : x
A -[#yllow]> B : m
@enduml
```

exit 0; `-syntax` prints `CLASS` / `(2 entities)`, and the svg carries
`data-diagram-type="CLASS"`. So burl's refusal of an unknown bracket
colour (D26) stands: in a sequence diagram the oracle refuses it too.

### T161. Every character up to U+0020 is trimmed from both ends of a line, C0 controls included

Measured 2026-10-05 by lane-puml-h23 with the 1.2026.3 / 208af3a binary
run directly (`$PLANTUML -tutxt -pipe` for the picture and exit code,
`-syntax -pipe` for the diagram type), not through `oracle.sh`. The
sources carry raw control bytes, so this document writes each varying
line as its bytes (`od -An -tx1`, the final `0a` being the newline)
and never contains the bytes themselves. Frame, with the line as line
4 unless the row says otherwise:

```
@startuml
participant A
participant B
<line 4>
@enduml
```

| case | line 4 bytes | exit | what `-tutxt` draws |
|---|---|---|---|
| trailing controls | `41 20 2d 3e 20 42 20 3a 20 61 62 63 01 1f 0a` | 0 | label `abc` |
| trailing space, controls and a tab | `41 20 2d 3e 20 42 20 3a 20 61 62 63 20 01 09 1f 0a` | 0 | label `abc` |
| trailing space then a control | `41 20 2d 3e 20 42 20 3a 20 61 62 63 20 01 0a` | 0 | label `abc` |
| a label of controls only | `41 20 2d 3e 20 42 20 3a 20 01 1f 0a` | 0 | no label (the arrow, blank above it) |
| leading controls in the label | `41 20 2d 3e 20 42 20 3a 20 01 1f 61 62 63 0a` | 0 | label `^A^_abc` (the two bytes kept, `cat -v`) |
| an interior control | `41 20 2d 3e 20 42 20 3a 20 61 01 62 0a` | 0 | label `a^Ab` (kept) |
| a control leading the line | `01 41 20 2d 3e 20 42 20 3a 20 6d 0a` | 0 | the message `m` from A to B |
| a control after the target, no label | `41 20 2d 3e 20 42 01 0a` | 0 | the message A to B, no label |
| a trailing NBSP | `41 20 2d 3e 20 42 20 3a 20 61 62 63 c2 a0 0a` | 0 | label `abc` then U+00A0 (`c2 a0` kept) |

And on a declaration, as line 2 (line 4 `A -> B : m`): `participant A`
then `01 1f` (bytes `70 61 72 74 69 63 69 70 61 6e 74 20 41 01 1f 0a`),
exit 0, `-syntax` `SEQUENCE` / `(2 participants)`: A and B, the
controls gone. A note's text the same: `note left of A : n` then `01`
as line 5, exit 0.

So the trim is the line's, not the label's: a single-line command
matches its line with every character up to U+0020 removed from both
ends (`myTrim`, 01 G14), which is why a control at the end of a label
goes and one at its start (after `: `, inside the line) stays. The
trim is not Unicode's: a trailing U+00A0 is above U+0020 and is kept.
The svg of the leading-control case draws `abc` with the same
`textLength` as plain `abc` (21.528); the interior-control svg is an
`Invalid XML character (Unicode: 0x1)` error page, exit 0. Both are the
svg backend's, not the parse.

### T162. U+0085, U+2028 and U+2029 inside a message line are a syntax error; one ending the line is not

Measured as T161, same frame. Java's `.` does not match these three
characters, and `$` matches only before a single one of them that ends
the input (`java.util.regex.Pattern` without `DOTALL`), so a message
rule fails on a line that carries one anywhere but at its very end.

| case | line 4 bytes | exit | `-syntax` / what `-tutxt` draws |
|---|---|---|---|
| NEL inside the label | `41 20 2d 3e 20 42 20 3a 20 61 c2 85 62 0a` | 200 | `ERROR` / `3` / `Syntax Error? (Assumed diagram type: sequence)` |
| NEL inside a longer label | `41 20 2d 3e 20 42 20 3a 20 61 62 63 c2 85 64 65 66 0a` | 200 | the same |
| NEL leading the label | `41 20 2d 3e 20 42 20 3a 20 c2 85 61 62 63 0a` | 200 | the same |
| NEL before the colon | `41 20 2d 3e 20 42 c2 85 20 3a 20 61 62 63 0a` | 200 | the same |
| NEL inside an edge message's label | `5b 2d 3e 20 42 20 3a 20 61 c2 85 62 0a` | 200 | the same |
| LS (U+2028) inside the label | `41 20 2d 3e 20 42 20 3a 20 61 e2 80 a8 62 0a` | 200 | the same |
| PS (U+2029) inside the label | `41 20 2d 3e 20 42 20 3a 20 61 e2 80 a9 62 0a` | 200 | the same |
| a message, NEL, a second message | `41 20 2d 3e 20 42 20 3a 20 78 c2 85 42 20 2d 3e 20 41 20 3a 20 79 0a` | 200 | the same |
| two NELs ending the line | `41 20 2d 3e 20 42 20 3a 20 61 62 63 c2 85 c2 85 0a` | 200 | the same |
| one NEL ending the line | `41 20 2d 3e 20 42 20 3a 20 61 62 63 c2 85 0a` | 0 | `SEQUENCE`; label `abc` |
| one NEL, then a space | `41 20 2d 3e 20 42 20 3a 20 61 62 63 c2 85 20 0a` | 0 | `SEQUENCE`; label `abc` |
| one LS ending the line | `41 20 2d 3e 20 42 20 3a 20 61 62 63 e2 80 a8 0a` | 0 | `SEQUENCE`; label `abc` |

The NEL is not a line break: the row with a second message after it is
refused rather than read as two messages, and the error is on line 4
(position 3), not on a fifth line. The space after a final NEL is
trimmed first (T161), and then `$` matches before the NEL.

### T163. U+0085, U+2028 and U+2029 inside the other commands: the same, where the text is read with `.`

Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 / 208af3a
binary run directly (`$PLANTUML -syntax`), every row with each of the
three characters (written `⟨LB⟩`), in this frame:

```
@startuml
A -> B : m
<lines 3 on>
A -> B : n
@enduml
```

| lines 3 on | `-syntax` |
|---|---|
| `note over A : a⟨LB⟩b` | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `alt a⟨LB⟩b ⏎ A -> B : x ⏎ end` | `ERROR` / `2` / the same |
| `group a⟨LB⟩b [c] ⏎ A -> B : x ⏎ end` | `ERROR` / `2` / the same (`⟨LB⟩` U+0085 only) |
| `alt x ⏎ A -> B : y ⏎ else a⟨LB⟩b ⏎ A -> B : z ⏎ end` | `ERROR` / `4` / the same |
| `alt x ⏎ A -> B : y ⏎ end a⟨LB⟩b` | `ERROR` / `4` / the same (U+0085 only) |
| `== a⟨LB⟩b ==` | `ERROR` / `2` / the same |
| `...a⟨LB⟩b...` | `ERROR` / `2` / the same |
| `ref over A : a⟨LB⟩b` | `ERROR` / `2` / the same |
| `activate B ⏎ return a⟨LB⟩b` | `ERROR` / `3` / the same |
| `title a⟨LB⟩b` (and `header`, `footer`, `caption`, `legend`, U+0085 only) | `ERROR` / `2` / the same |
| `newpage a⟨LB⟩b` (U+0085 only) | `ERROR` / `2` / the same |
| `participant A⟨LB⟩B`, `activate A⟨LB⟩B`, `destroy A⟨LB⟩B`, `create A⟨LB⟩B`, `participant C order 1⟨LB⟩0`, `note over A a⟨LB⟩b` (a block opener), `\|\|4⟨LB⟩5\|\|` | `ERROR` on its line: no pattern matches, as burl already refused |
| `note over A : ab⟨LB⟩`, `alt ab⟨LB⟩ ...`, `== ab ==⟨LB⟩`, `title ab⟨LB⟩`, `activate A⟨LB⟩` | `SEQUENCE`: one ending the line is before `$` |
| `participant "a⟨LB⟩b" as C`, `participant C as "a⟨LB⟩b"`, `box "a⟨LB⟩b" ...`, `note over A ⏎ a⟨LB⟩b ⏎ end note`, `skinparam sequenceMessageAlign c⟨LB⟩enter`, `autonumber "<b>a⟨LB⟩b"`, `autonumber 1⟨LB⟩0` | `SEQUENCE`: a quoted name and a box title are read with `[^"]`, a block note's body line is not a command, and the skinparam and autonumber lines are read with patterns that take the character |

So the rule T162 found for a message holds for every command whose
text the oracle matches with `.`: one of the three characters inside
the command's line, after the T161 trim, fails the pattern, and the
line is a syntax error. 77 sources, compared with burl's parser after
the change: all agree but `hide f⟨LB⟩ootbox`, which the oracle reads
as a class diagram with or without the character (09 T40), and burl
refuses as an unknown hide.

### T164. A Unicode space at the end of a text is kept; at its front, U+00A0 goes from a command and U+2003 never does

Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 / 208af3a
binary run directly (`$PLANTUML -tsvg -pipe`), `!pragma teoz true`.
`⟨NB⟩` is U+00A0 and `⟨EM⟩` U+2003, written into the source as their
UTF-8 bytes; the drawn text is the svg's, `&#160;` and `&#8195;` there.

| text | `abc⟨NB⟩` drawn | `abc⟨EM⟩` drawn | `⟨NB⟩abc` drawn | `⟨EM⟩abc` drawn |
|---|---|---|---|---|
| `A -> B : …` | `abc&#160;` (24.908 wide; `abc` is 21.528) | `abc&#8195;` | `abc` | `&#8195;abc` |
| `note over A : …` | `abc&#160;` | `abc&#8195;` | `abc` | `&#8195;abc` |
| a block note's body line | `abc&#160;` | `abc&#8195;` | `&#160;abc` | `&#8195;abc` |
| `alt …`, `else …` | `[abc&#160;]` | `[abc&#8195;]` | `[abc]` | `[&#8195;abc]` |
| `group … [sec]` | `abc&#160;` | `abc&#8195;` | `abc` | `&#8195;abc` |
| `== … ==`, `==…==` | `abc&#160;` | `abc&#8195;` | `abc` | `&#8195;abc` |
| `...…...` | `abc&#160;` | `abc&#8195;` | `&#160;abc` | `&#8195;abc` |
| `ref over A : …` | `abc&#160;` | `abc&#8195;` | `abc` | `&#8195;abc` |
| a block ref's body line | `abc&#160;` | `abc&#8195;` | `&#160;abc` | `&#8195;abc` |
| `return …` | `abc&#160;` | `abc&#8195;` | `abc` | `&#8195;abc` |
| `title …` | `abc&#160;` | `abc&#8195;` | `abc` | `&#8195;abc` |
| `participant "…" as A` | `abc&#160;` | `abc&#8195;` | `&#160;abc` | `&#8195;abc` |

All exit 0. And three lines that are no longer what they were:

| line | `-syntax` |
|---|---|
| `== abc ==⟨NB⟩` (or `⟨EM⟩`) | `ERROR` / its line / `Syntax Error?`: not a divider |
| `note over A ⏎ abc ⏎ end note⟨NB⟩` (or `⟨EM⟩`) | `ERROR` / the opener's line: no closer, so the block never closes |
| `ref over A ⏎ abc ⏎ end ref⟨NB⟩` (or `⟨EM⟩`) | the same |

So the line's trim (`myTrim`, 01 G14; T161) takes only characters up to
U+0020 off a command's ends, and a text keeps what is left, except
that a pattern's `[%s]*` before the text takes Java's ASCII spaces and
U+00A0 off its front. A block's body line, a delay and a quoted name
have no such `[%s]*`, so a leading U+00A0 stays. U+2003 is in neither
class, and stays wherever it is.

### T165. A command's whitespace is Java's and U+00A0: not U+2003, and not a line break

Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 / 208af3a
binary run directly (`-syntax`), each line after `A -> B : m` (`⟨NB⟩`
U+00A0, `⟨EM⟩` U+2003, `⟨LB⟩` U+0085, U+2028 or U+2029):

| line | with `⟨NB⟩` | with `⟨EM⟩` |
|---|---|---|
| `activate A…` | `SEQUENCE` | `ERROR` on its line |
| `deactivate A…` (after `activate A` and a message) | `SEQUENCE` | `ERROR` |
| `destroy B…` | `SEQUENCE` | `ERROR` |
| `autonumber…` | `SEQUENCE` | `ERROR` |
| `participant C…` | `SEQUENCE` | `ERROR` |
| `alt…` (a group with no label) | `SEQUENCE` | `ERROR` |
| `skinparam sequenceMessageAlign center…` | `SEQUENCE` | `SEQUENCE` (the value takes it) |
| `create C…` | `ERROR` | `ERROR` |
| `\|\|45\|\|…` | `ERROR` | `ERROR` |

| line | `-syntax` |
|---|---|
| `participant ⟨LB⟩X`, `actor ⟨LB⟩X` (each of the three) | `ERROR` / `1` |
| `participant X⟨LB⟩` | `SEQUENCE`: one ending the line is before `$` |
| `participant X⟨LB⟩Y` | `ERROR` / `1` |

Java's `\s` is `[ \t\n\x0B\f\r]` and the grammar's `%s` adds U+00A0,
so a U+2003, or a line break where the pattern wants whitespace, ends
the match. Crystal's `\s` matched every Unicode space and the three
line breaks, and PCRE2's `\v` (in `participants.cr`'s `DECL_WS`) the
line breaks; burl took all of these until lane-puml-parse2. 58
non-text commands with `⟨NB⟩` or `⟨EM⟩` at the end, these 12 and T163's
77 compared against burl's parser afterwards: all agree.

### T166. U+000B alone between a command's words: tried only when the line has other whitespace

Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 / 208af3a
binary run directly (`-ttxt`; the SVG of a refused line crashes, exit
200, writing the raw U+000B into its error page), each line after
`participant A` and `participant B`, with `⟨VT⟩` for U+000B and every
space replaced by it:

| line | read as |
|---|---|
| `participant⟨VT⟩C`, `actor⟨VT⟩C`, `database⟨VT⟩C`, `participant⟨VT⟩"Long"⟨VT⟩as⟨VT⟩L`, `participant⟨VT⟩L⟨VT⟩as⟨VT⟩"Long"`, `participant⟨VT⟩"Long"` | Syntax Error |
| `activate⟨VT⟩A`, `deactivate⟨VT⟩A`, `destroy⟨VT⟩A`, `create⟨VT⟩C`, `autoactivate⟨VT⟩on` | Syntax Error |
| `autonumber⟨VT⟩stop`, `autonumber⟨VT⟩resume`, `autonumber⟨VT⟩inc⟨VT⟩A`, `autonewpage⟨VT⟩2` | Syntax Error |
| `hide⟨VT⟩unlinked`, `show⟨VT⟩unlinked`, `hide⟨VT⟩empty⟨VT⟩description`, `hide⟨VT⟩circle`, `hide⟨VT⟩members` | Syntax Error |
| `skinparam⟨VT⟩maxMessageSize⟨VT⟩50`, `skinparamlocked⟨VT⟩...`, `skin⟨VT⟩rose`, `scale⟨VT⟩2`, `scale⟨VT⟩max⟨VT⟩100⟨VT⟩width`, `!pragma⟨VT⟩teoz⟨VT⟩true` | Syntax Error |
| `note⟨VT⟩over⟨VT⟩A` (a block), `note⟨VT⟩right⟨VT⟩of⟨VT⟩A` (a block), `note⟨VT⟩over⟨VT⟩A,B:x`, `note⟨VT⟩left⟨VT⟩of⟨VT⟩A:n`, `ref⟨VT⟩over⟨VT⟩A:r` | Syntax Error |
| `participant⟨VT⟩A as B`, `skinparam⟨VT⟩maxMessageSize 50`, `activate⟨VT⟩A #red`, `note⟨VT⟩over⟨VT⟩A : n` (a space elsewhere on the line) | read |
| `alt⟨VT⟩a`, `box⟨VT⟩"b"`, `hide⟨VT⟩footbox`, `title⟨VT⟩T`, `return⟨VT⟩r`, `legend⟨VT⟩right`, `==⟨VT⟩d⟨VT⟩==`, `autonumber⟨VT⟩10` | read |
| `hide⟨VT⟩unlinked`, with a space on the *next* line | Syntax Error |

`[%s]` is `\s\u00A0` (`Pattern2.java:57`) and takes U+000B, but
`RegexConcat.match` (`RegexConcat.java:141-151`) first compares the
line's "fox signature" with the pattern's, and a direct `[%s]+` part of
the pattern's top level (`RegexLeaf.java:160-162`) wants one of space,
tab, CR, LF, FF or U+00A0 somewhere on the line (`FoxSignature.java:48-79`;
U+000B is not in the set). The commands with such a part were read from
the v1.2026.3 sources: the participant, activation, `autoactivate`,
`autonewpage`, `autonumber inc`/`resume`/`stop`, `hide unlinked`,
participant note, note over two, `ref over`, `skin`, `url` commands and
the common `skinparam`, `scale`, `minwidth`, `page`, `sprite`, `set`,
`!pragma`, `!assume` and class `hide`/`show` ones; a `[%s]+` nested in
an optional part (`box`, `alt`, `autonumber 10`) is not looked at. 39
lines here, burl-ff's 25 U+000B cases and 30 more (each of these
commands with a space and with U+000B) compared against burl's parser
afterwards: all agree but seven spaced lines burl refuses as not
implemented yet (`url`, `minwidth`, `page`, `set`, `!assume`,
`autonumber resume`, `create participant`).

### T167. A keyword line that is also an arrow is a message (G8a)

Measured 2026-10-11 by burl-44 (lane-puml-hyphen) on 1.2026.3 /
208af3a (the flake's) and the 1.2026.8 / 149874a jar, `-syntax` and
`-tsvg`. Every source is `participant A` / `participant B` / the body.
Both versions print the same for every row.

| body | `-syntax`, both versions | read as |
|---|---|---|
| `alt x-y`, `group x->y`, `end x-y`, `note x-y`, `ref x-y`, `box x-y`, `newpage x-y`, `return x-y`, `activate x-y`, `hide x-y`, `participant x-y`, `alt -> y : m` | `SEQUENCE` `(4 participants)` | a message from the keyword to `y` |
| `...d->e...`, `... x-y...` | `SEQUENCE` `(4 participants)` | a message, `...d` to `e...` and `...` to `y...` |
| `... -> ...` | `SEQUENCE` `(3 participants)` | a self-message of `...` |
| `alt x-y` / `A -> B : m` / `end` | `ERROR` `5` `Cannot create group` | the `end` has no group to close |
| `...d-e...`, `...5-10...` | `ERROR` `3` `Illegal sequence arrow` | a headless arrow (G4) |
| `title x-y`, `alt a-b`, `loop 1-2 times`, `... d - e...`, `... x - y ...`, `== x-y ==`, `note over A : x-y` (one source) | `SEQUENCE` `(2 participants)`; the svg draws the title, both groups `[a-b]` and `[1-2 times]`, the delay and the divider | each keeps its command: G1 does not match |
| `title x -> y` / `A -> B ++ : m` / `deactivate B` | `SEQUENCE` `(2 participants)` | the title takes the line first |

Without the two declarations, `A -> B : m` / `...d-e...` is drawn as a
DESCRIPTION diagram by both versions (`data-diagram-type`), which a
sequence-only reader refuses as it refuses 03 D8.

The rule beyond these rows was measured with two generated sweeps, each
line placed after `A -> B : m`, with the oracle's kind read off its svg
(refused or another diagram type, a new participant, a dotted delay
segment, a group's bold tab):
- 3,000 sources: 60 hyphen and dressing labels (`x-y`, `o-y`, `-y`,
  `a - b`, `x->y`, `x-y : m`, ...) after 13 group keywords, in 12 delay
  shapes and after 26 other commands;
- 1,500 random lines (seed 7): one of 59 leading words, one of 36 arrow
  fragments and one of 30 tails.

The two versions agreed on what every line is read as. They differ only
in whether 1.2026.3 draws a frame for `par2`, a leading `& alt` and an
unclosed `alt`, which is a drawing difference and not a reading one,
and in `x-y-z` falling back to CLASS on 1.2026.8 and to a syntax error
on 1.2026.3: not a sequence diagram either way. Before G8a, burl's parse
differed from 1.2026.8's on 1,086 of the 3,000 (407 of them drawn as the
wrong kind); after, on none, drawn or parsed. A third sweep, generated after
the rule was written (seed 99, 1,000 sources), went from 26 drawn as
the wrong kind and 159 parsed as one to none of either. 50 refusals name a
different line from the oracle's: a headless arrow after a group
keyword (`alt -y` ... `end`), where the sequence diagram fails at the
arrow and the oracle reports the error of its fallback diagram type, at
`end`.

### T168. `return --` deactivates a participant named `return`

Measured 2026-10-11 by burl-44 on both versions: `participant A` /
`participant B` / `A -> B ++ : m` / `return --` is `SEQUENCE` `(3
participants)`, the third being `return`. `CommandActivate2` (`NAME ++`
or `NAME --`) is ahead of `CommandReturn` and `CommandAutoactivate` in
the factory (`SequenceDiagramFactory.java:128-129`), and `return` is a
name. `return ++`, `autoactivate --` and `create ++` (each after
`A -> B : m`, `return ++` after `A -> B ++ : m`) are the same: `SEQUENCE`
`(3 participants)` on both versions.

### T169. `--`, `=` and `.` in a text: struck, headings and separators

Measured 2026-10-11 by burl-44 on both versions, `-tsvg`, reading each
text run's `font-weight` and `text-decoration` and the count of
`<line>`s. 12 elements: a message, a self-message, an edge message, a
return, `note over A :`, `ref over A :`, a participant's quoted name,
`group`'s label, `alt`'s label, an `else`'s, a divider's and a delay's,
under 123 hand labels in each element and 15 more delay texts, then
1,200 random ones (seed 41) built from
`-`, `=`, `.`, `x`, `s`, blanks and `\n`. On the random set, after the
rule below, every source burl draws matches 1.2026.8 but 85, and each of
those differs only in blanks: 67 are `&#160;` against a raw U+00A0 (the
same picture), and 18 keep a blank at either end of a participant's quoted
name or of one line of a text, which the oracle trims (a separate
defect, older than this rule). The text art (`-tutxt`, 1.2026.3)
prints all of them as written.

| written | drawn by the oracle | where |
|---|---|---|
| `--` then one or more characters then `--`, on one line (`--strike--`, `a --s-- b`, `-- --`, `-----`) | the text between, struck through (`text-decoration="line-through"`), or, for a message label that is that alone, a horizontal rule either side of it | every element |
| `--`, `--s`, `s--`, `-x-`, `--x- -`, `--s\n--` | as written | every element, but a note (below) |
| a line of two or more characters starting with `=` (`= h`, `==`, `=x`, `====`), leading blanks aside | a bold heading | message, self, edge, return, note, ref, participant, `group`, divider (which also takes a lone `=`); a delay only when its text itself starts with `=` (`...= h...` bold, `... = h...` as written); never `alt`'s or an `else`'s `[label]` |
| a line `----`, or `..` + a title with no `.` + `..` (`....`, `..x..`, `.. x ..`, `..=..`) | a rule, dotted for `..`, with the title in it | message, self, edge, return, note, ref, participant, `group`; a delay only when its text itself is one (`..........` is `....`) |
| a line `--`, `---`, `..`, or any line from `..` to `..` (`.....`, `..x.y..`) | a rule | a note only |
| `.....`, `......`, `...x...`, `..x.y..` | as written | every element but a note |
| `a == b`, `...`, `....x`, `a ..x.. b`, `..x`, `x..` | as written | every element |
| `=` alone | as written | every element but a divider |

burl draws none of these, and before this transcript drew each as
written: a silent wrong picture in SVG, PDF and PNG. It now refuses
them by name (`DiagramChecks.creole_marks?`).

## Where burl differs

### CONFORMANCE.md's rows for this area, reconciled

Every row of the *Arrows* and *Messages* tables, re-measured under
1.2026.3.

| CONFORMANCE.md row | Measured here | Holds? |
|---|---|---|
| One dash is solid, two are dotted | T1, T2; three are dotted too (T3) | yes |
| Dashes are counted across a `[...]` decoration | T42-T45; the rule is `getLength > 1` (`CommandArrow.java:351, 481-491`) | yes |
| `<` left and `>` right set direction; both set bidirectional | T4, T6; but for `A <- B` the oracle's *sender* is `B` (S1), which `Message#from` does not record | yes for `Direction`; see D13 |
| `\` and `/` are half heads and also set direction | T12-T15 | yes for direction; **no for which half** on the left end (D2) |
| `x` and `o` decorate an end without pointing anywhere | T24, T25; but `x` alone is a legal arrow and `o` alone is not (G4) | yes, refined |
| An end can be two glyphs deep, and the terminator wins over the head | true for `x` (T22); **false for `o`**, which keeps the head (T23) | **no** (D1) |
| `>>` is the thin async head | T8 | yes |
| `[...]` carries a colour or a line style, kept verbatim | kept verbatim, but `dashed`/`dotted` change `LineStyle` in the oracle (T46, T47) and several keywords are refused (T50-T52) | partly (D9, D10) |
| A lexeme with no dash is not a sequence arrow | G2 needs a dash (`CommandArrow.java:115-122`); `A => B` is reclassified (T111) | yes |
| Whitespace around the arrow is optional | T61, T110, T145; but not inside the `x`/`o` dressing (D6) or between an edge glyph and its arrow (D22) | yes, refined |
| The label is everything after the first colon | T62 | yes |
| The label is optional and may be empty | T59, T60 | yes |
| A message may name the same participant twice | T65, T66 | yes |
| `[` and `]` are the diagram's edges | T81-T90; plus `?` (D18) and an omitted endpoint (D19) | yes, incomplete |
| `++` and `--` after the target activate and deactivate | `++` activates the target; **`--` deactivates the source** (T68, T151) | syntax yes, semantics refined (D17) |
| `**` creates and `!!` destroys, in the same slot | T69, T70 now give the transcripts the row lacked | yes |
| A message may cross a `box` boundary | not probed here (area 02) | UNMEASURED here |

### Departures, new in this area

Each row names what the oracle does (with transcripts), what
`PlantUML.parse` did when the area was measured (the *burl* column is
that historical reading, kept so the row still says what was wrong),
whether it looks deliberate, and its **Status**: FIXED (the commit),
DELIBERATE (why), or DEFECT (open, and why it is not fixed). Each fixed
row has a crystal example in `spec/arrows_spec.cr` named for it and a
`@parser` scenario in the feature.

| # | Form | Oracle | burl (`Arrow.parse` / `Parser#message`) | Deliberate? | Status |
|---|---|---|---|---|---|
| D1 | `->o`, `o->o`, `->>o`, `-->o`, `o<->o`, `[->o A`, `A ->o]` | circle **and** head (T23, T26, T36, T96, T97, T117, T131) | `head_for` returns `Circle` for any end containing `o`, dropping the head | no: the "terminator wins" rule is right for `x` only | FIXED (e3e46cd5) |
| D2 | `\-`, `/-`, `\\-`, `//-`, `A \-]` | `\` on the left end is the **bottom** half, `/` the top (T14, T15, T18, T19, T140; `CommandArrow.java:372-376`) | `\` is always `HalfTop`, `/` always `HalfBottom` | no | FIXED (e3e46cd5) |
| D3 | `/-\`, `\-/` | only the right head is halved; the left is a full head (T20, T21; `ArrowConfiguration.java:149-156`) | two half heads | no | FIXED (e3e46cd5) |
| D4 | `-\\`, `-//`, `\\-`, `//-`, `--\\` | one open (async) barb (T16-T19, T130) | `HalfTop`/`HalfBottom`: the async-ness is lost; `Head` has no async half | no: a missing enum member | FIXED (e3e46cd5) |
| D5 | `A x- B` | cross at the source **and** a head at the target (T29) | `right_head` is `None` | no | FIXED (e3e46cd5) |
| D6 | `A ->xB`, `A->xB:y` | no whitespace after `x`, so the target is `xB` with a normal head (T39, T121) | target `B` with a `Cross` | no | FIXED (01f947ae) |
| D7 | `A X-> B` | uppercase `X` is a cross (case-insensitive patterns, T41) | `Unsupported` | no, but safe | FIXED (01f947ae) |
| D8 | `A -o B`, `A o- B`, `A - B`, `A -- B`, `A -[#red]- B`, `[- A` | refused: reclassified as a class diagram (T30-T33, T122) or a syntax error (T101) | a renderable `Message` with no heads | no: burl lacks G4 | FIXED (e3e46cd5) |
| D9 | `-[dashed]>`, `-[dotted]>`, `-[#red,dashed]>`, `-[hidden]>` | `dashed`/`dotted` make the line dotted (T46, T47, T49); `hidden` draws nothing (T48) | `Solid`; the keyword is kept in `#color` and never read | partly: "kept verbatim" was deliberate, but `LineStyle` is then wrong | FIXED (e3e46cd5) |
| D10 | `-[plain]>`, `-[thickness=3]>`, `-[red]>`, `-[#red;#blue]>` | refused: class diagram (T50, T51), syntax error (T52), description diagram (T126) | renderable, bracket text in `#color` | no | FIXED (e3e46cd5) |
| D11 | `A [#red]-> B` | legal: the bracket may precede the only dash (T53) | `Unsupported` (`PATTERN` requires `-+` before `[`) | no, but safe | FIXED (01f947ae) |
| D12 | `-_>`, `->(10)`, `(10)<-`, `(5)<->(5)` | legal (T57, T58, T118, T158) | `Unsupported` | no, but safe | FIXED (01f947ae) |
| D13 | `A <- B` and every reversed form | the message is **from `B` to `A`** (`data-entity-1` is `B`, T4 and 12 more; `CommandArrow.java:333-341`) | `from` `A`, `to` `B`, `Direction::RightToLeft` | arguably deliberate: burl records the lexeme as written and puts the reversal in `Direction`. A consumer asking "who sent it" must combine the two. Same for `]<- A` (burl: from `]`; oracle: `A` to the right edge, T86) | DELIBERATE: `from`/`to` are the endpoints as written and `direction` carries the reversal, so a line reads back as it was written; `Message#sender`/`#receiver` (c72312ae) give the oracle's sender for every form, edge messages included |
| D14 | `A -> B++` | activation of `B` (T76) | participant `B++`: `BARE_NAME` admits `+`, and the greedy name wins before `act` is tried | no: a real bug | FIXED (01f947ae) |
| D15 | `A -> B #red : x` | legal: `lifecolor` without an activation (T77) | `Unsupported` (`MESSAGE` only admits a colour after an activation) | no, but safe | FIXED (01f947ae) |
| D16 | `A -> B ++ --`, `**++`, `!!++`, `++!!` | not a sequence message: reclassified (T75, T142-T144) | accepted: `act` is a repeated group, so `activates?` and `deactivates?` (etc.) are both set | no | FIXED (01f947ae) |
| D17 | `--` in any spec | deactivates the **source** (T68, T151; `CommandArrow.java:461-462`); `++--` activates the target and deactivates the source (T74) | `deactivates?` is a flag with no side; `CONFORMANCE.md` describes it as acting on the target | the flag is fine; the documentation of it is wrong, and a renderer must not close the target's bar | LEFT for area 04: the flags are right as they are (side-less, read off the token); which bar `--` closes is the activation fold's, and `Message#activation` keeps the order of a two-part spec for it. CONFORMANCE.md's row now says `--` acts on the sender (c72312ae) |
| D18 | `?-> A`, `A ->?`, `?<- A`, `A <-?` | a short edge message (T91, T92, T134, T135) | a participant named `?` | no | FIXED (01f947ae) |
| D19 | `-> A`, `A ->` | an edge message with the edge implied (T93, T94) | `Unsupported` | no, but safe | FIXED (01f947ae) |
| D20 | `[-> A +-*!` | legal: edge activation is any run of `+*!-` (T100) | `Unsupported` | no, but safe | FIXED (01f947ae) |
| D21 | `& C` multicast, `&` parallel, `{a}` anchors, `<<stereo>>`, `[[url]]`, `"Long A" as LA ->` | legal (T102-T106, T108, T159) | `Unsupported` | deliberate enough: refusing is burl's rule for what it does not implement | FIXED (46dbbdb2) for `&`, multicast, `<<stereo>>`, `[[url]]` and `as`: `Message#parallel?`, `#multicast`, `#stereotype`, `#url`, the alias as the code. DEFECT (open) for `{a}` anchors: refused `NotImplemented` by name; an anchor means something only to the teoz anchor link (D25), so reading one alone would accept half a feature |
| D22 | `A -> ] : x`, `[ -> A : x`, `A -\ ] : x` | syntax errors: the edge glyph must touch the arrow (T139, T153, T154) | accepted: `MESSAGE` allows `[ \t]*` around the arrow before `ENDPOINT` | no | FIXED (01f947ae) |
| D23 | `A$ -> B` | not a sequence message: class diagram (T109) | participant `A$` (`BARE_NAME` is a negated class, much wider than G0's `code`) | no; area 02 owns the name rule | FIXED (01f947ae) |
| D24 | `\n` in a label | two lines (T63) | the label is kept verbatim, `line1\nline2` | deliberate (labels are unparsed); the renderer must apply G9 | DELIBERATE: labels are kept unparsed, verbatim; G9 is the renderer's |
| D25 | `{s} <-> {e} : dur` (the anchor link, G7) | an anchor link under teoz (T104); alone, with no anchors set, a syntax error (T157) | a bidirectional `Message` between two new participants `{s}` and `{e}` | no: a real bug, hidden in T104 by the `!pragma` refusal only because that makes the whole diagram unrenderable anyway | FIXED (01f947ae) |
| D26 | `A -[#zzz]> B`, `A -> B #zzz : x` | refused: an unknown colour name throws `NoSuchColorException`; class (probe p023) or activity diagram (p022) | accepted, the text recorded verbatim | no | FIXED (this commit): every `#` token of the bracket and the lifeline colour is checked against area 02's colour table (`valid_color?`), and an unknown one is refused by name (probes p022, p023, p059-p061). Re-measured 2026-10-05 (T160): in a sequence diagram the oracle refuses an unknown bracket colour with `No such color`, exit 200; the exit 0 a probe with no `participant` line sees is the class-diagram fallback |
| D27 | A C0 control at either end of a line: `A -> B : abc` then `01 1f`, `participant A` then `01 1f`, `01` then `A -> B : m` | trimmed with the line: every character up to U+0020 goes from both ends before a command matches (T161) | kept: the line was trimmed with Crystal's `strip`, which takes Unicode spaces but not controls, so the label kept them and `participant A` + controls was refused | no | FIXED (lane-puml-h23, 2026-10-05): the line a command sees is trimmed of every character up to U+0020 as well (`frame.cr`, `command_trim`). Leading and interior controls inside the label stay, as the oracle keeps them. Still differs: a trailing U+00A0 (and the other Unicode spaces) the oracle keeps and burl trims, as before |
| D28 | U+0085, U+2028 or U+2029 inside a message line | a syntax error, exit 200: Java's `.` does not match them, and `$` matches only before one that ends the line (T162) | accepted: PCRE's `.` matches them, so the label carried the character | no | FIXED (lane-puml-h23, 2026-10-05): a message or edge-message line carrying one anywhere but at its very end, after the T161 trim, is refused as `Unsupported "U+0085"` (or `"U+2028"`, `"U+2029"`), OutOfScope (`arrows.cr`, `java_line_break?`). One ending the line is dropped with the line's trim. Every other command whose text the oracle matches with `.` is checked the same way since lane-puml-parse2 (2026-10-05, T163): a note, group, else or `end` line, a divider, a delay, a one-line ref, a return, a one-line title, header, footer, caption or legend, and a newpage. Until then only message lines were, and "whether the other commands fail the same way is unmeasured" stood here |
| D29 | A U+00A0, U+2003 or other Unicode space at a text's end, or U+2003 at its front | kept and drawn; only characters up to U+0020 are trimmed off a command, and a pattern's `[%s]*` takes U+00A0 off a text's front (T164) | trimmed: Crystal's `strip` takes every Unicode space at both ends, and Crystal's `\s` is Unicode's (PCRE2 with UCP), so `== abc ==` then U+00A0 was still a divider and `end note` then U+00A0 still a closer | no | FIXED (lane-puml-parse2, 2026-10-05): `Parser#command_trim` takes only characters up to U+0020 (and a final U+0085, U+2028 or U+2029), `Parser#text_trim` gives a text the oracle's front and end, block body lines and closers are trimmed the same way, and the group, divider, return and heading patterns use `JAVA_WS` for the oracle's `[%s]`. **Fixed too, the same day** (T165): every `\s` and `\S` in the parser's patterns (60 sites outside comments) now spells Java's `\s` plus U+00A0, and `DECL_WS`'s `\v` (which PCRE2 reads as the line breaks) is `\x0B`. Until then this row said "**Still open:** the parser's other `\s` and `\S` (103 occurrences in nine files, comments included) match U+2003 and U+3000 where Java's do not, so `activate A`, `deactivate A`, `destroy B` or `autonumber` followed by U+2003 is accepted where the oracle refuses it, and `create C` followed by it is refused a line late" **Changed by 1.2026.10 (plan 1354 M6, 2026-11-17; read at a00eddaf, measured on the jar):** `StringUtils.trin` takes U+00A0 off both ends of a single-line command as well, so a U+00A0 at the end of the line goes (`A -> B : abc` then U+00A0 is labelled `abc`), a line that began with one is read as if it had not, and `end note` or `== abc ==` followed by U+00A0 closes or is a divider. A U+00A0 inside the line (`== abc` then U+00A0 then `==`, `group abc` then U+00A0 then `[s]`), a body line of a note, ref, title or legend block, and an inner comment followed by U+00A0 keep it, and U+2003 stays at either end. `Parser#command_trim`, `Parser.trimmable?`, `render_nbsp_spec.cr` |
| D30 | U+000B as the only whitespace on a line, between the words of a command with a bare `[%s]+` (`participant⟨VT⟩C`, `activate⟨VT⟩A`, `skinparam⟨VT⟩...`, `note⟨VT⟩over⟨VT⟩A:x`) | Syntax Error: the command is not tried (T166) | read: `JAVA_WS` takes U+000B, as `[%s]` does, without the oracle's prefilter | no | FIXED (lane-puml-parse2, 2026-10-05): `Parser#vt_only?` refuses those commands by name when U+000B is the line's only whitespace, before dispatch (burl-ff's item 9) |

## Open questions

1. **What does 1.2026.8 do with the forms `CONFORMANCE.md` never
   probed?** Every transcript here is 1.2026.3. Settled by re-running
   `scratchpad/oracle/03/run.sh probes.tsv` (and `probes2`-`5`) with
   `PLANTUML` pointed at 1.2026.8 and diffing the `.svgsum` files.
2. **Is the diagram type of a reclassified source stable?** `A - B`
   became `CLASS`, `++ --` became `ACTIVITY`, `[#red;#blue]` became
   `DESCRIPTION`. Which type wins depends on the order other factories
   are tried, which this area did not read. Settled by reading
   `PSystemBuilder` at the commit; for burl it only matters that each of
   these is *not a sequence message*, which is measured.
3. **What was `_` for?** It is accepted beside `<` and `>` and stripped
   before use (`CommandArrow.java:197-202`); T57 shows no effect. Git
   history of `CommandArrow.java` would say; nothing in this commit reads
   it.
4. **How does teoz draw what puma does not?** T104's and T159's teoz SVG
   was not summarised (its structure differs from puma's), multicast draws
   no arrow to `C` in either ASCII picture (T102, T159), and `(N)` inclination is documented in
   `ArrowConfiguration.getInclination1/2`
   (`skin/ArrowConfiguration.java:285-297`) with rules that differ per
   head kind. Settled by a teoz column in this table: re-run with
   `!pragma teoz true` prepended.
5. **Is `(N)` pixels, or pixels at some scale?** T58 and T158 show a
   10-pixel drop for N=10 and 5+5 at the default scale; `scale` and
   `skinparam dpi` were not tried. Settled by one probe each.
6. **Why is the utxt of `A x-> B` bidirectional?** The ASCII backend
   draws `<──>` for a cross at the source (T24, T29); the SVG shows a
   cross. This is the `BOTH_DIRECTION` reading of S1 leaking into a
   renderer that draws only `<` and `>`. Not a grammar question, but a
   warning to anyone reading utxt transcripts for heads: **the utxt
   backend cannot show a cross, a circle, a half head or an async head**,
   and every head claim in this area was read off the SVG.
7. **Where are trailing blanks trimmed?** T155 shows the label drawn
   without them; G1's `(.*)` would keep them. Area 01 (line reading)
   should cite the trim.
8. **Does `autoactivate on` close the sender's bar on a dotted reply?**
   `CommandArrow.java:446-450` says a dotted message with a `NORMAL` or
   `ASYNC` head and no activation spec deactivates `p1`. UNMEASURED
   here (area 04 owns `autoactivate`); the feature carries it as an
   `@unmeasured` scenario.
9. **Can an inclination and a terminator share an end?** G2's
   `dressing2` offers `[ox][%s]` *or* `\(\d+\)`, not both, so
   `A ->(10)x B` should be a syntax error. **Settled 2026-09-26**: exit
   200 under 1.2026.3 (probe `scratchpad/fix/03/p058.puml`), and burl
   refuses it too; the scenario is now `@oracle`, with a `@parser`
   sibling.
