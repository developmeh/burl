# 02. Participants

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08
16:11:48 UTC]` (the nix store binary
`/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml`).

**The two sources are not the same release.** The Java is from
2026-09-25; the binary was built 2026-05-08. `CONFORMANCE.md` was measured
against a third, 1.2026.8 (2026-09-05). Where a Java citation and a
transcript agree, the rule held across that span. Where only one of them
is cited, the sentence says which.

Java paths below are relative to
`src/main/java/net/sourceforge/plantuml/`. Probe files are named `tNN`;
each transcript quotes its whole source. burl's own parse of the same
sources was read with a throwaway driver over `PlantUML.parse` (prints
`d.participants` in drawn order and every element); where this document
says "burl gives", that driver printed it.

## Grammar

Notation: `ws1` is `[%s]+` and `ws0` is `[%s]*`, where `%s` expands to
`\s` plus U+00A0 NO-BREAK SPACE (`regex/Pattern2.java:57 @ 87fe16c0`;
`regex/RegexLeaf.java:72-86 @ 87fe16c0`). Every command regex is compiled
with `Pattern.CASE_INSENSITIVE` and nothing else
(`regex/Pattern2.java:114 @ 87fe16c0`). So keywords are case-insensitive
for ASCII letters only (no `UNICODE_CASE`). Every command is anchored at
both ends (`RegexLeaf.start()` ... `RegexLeaf.end()`).

### Lexical classes

```
code-char    = \p{L} | \p{N} | "_" | "." | "@" ;
code         = code-char , { code-char } ;              (* greedy *)
quote        = '"' | U+201C | U+201D | U+E000-block invisible quote ;
quoted       = quote , not-quote , { not-quote } , quote ;   (* non-empty *)
```

- `code` is `([%pLN_.@]+)`, and `%pLN` expands to `\p{L}\p{N}`
  (`regex/Pattern2.java:54-56 @ 87fe16c0`). **This is the whole
  alphabet of an unquoted participant id.** No `-`, no `$`, no `#`, no
  `\`, no space, no `:`, no `<`, no `>`.
- `quoted` is `[%g]([^%g]+)[%g]`, where `%g` is `"`, U+201C, U+201D and
  `Jaws.BLOCK_E1_INVISIBLE_QUOTE` (`regex/Pattern2.java:59 @ 87fe16c0`).
  The opening and closing quote need not be the same character. The
  content excludes every quote character and must be non-empty.

### Declaration keywords

```
kind        = "participant" | "actor" | "boundary" | "control"
            | "entity" | "queue" | "database" | "collections" ;
type-prefix = kind
            | "create"                       (* bare: kind participant, and a CREATE event *)
            | "create" , %s , kind ;         (* exactly ONE %s character *)
```

Read off `getRegexType()`: `TYPE` is
`(participant|actor|create|boundary|control|entity|queue|database|collections)`
and `CREATE` is
`create[%s](participant|actor|boundary|control|entity|queue|database|collections)`
(`sequencediagram/command/CommandParticipant.java:80-86 @ 87fe16c0`).
Those are the eight kinds of `ParticipantType`
(`sequencediagram/ParticipantType.java:44-51 @ 87fe16c0`), which are the
eight members of burl's `ParticipantKind`. **There is no ninth kind.**
`create` is a ninth *keyword*, and it is a prefix, not a kind.

`create <kind>` allows one separator character, not `ws1`: `[%s]`, not
`[%s]+`. `create  actor X` (two spaces) is UNMEASURED; by the regex it
does not match `CREATE`, and it cannot match `TYPE` either, so it is a
syntax error.

### The five single-line declaration forms

All four `CommandParticipantA*` share one tail:

```
tail   = stereo-slot , [ order ] , ws0 , [ url ] , ws0 , [ colour ] ;
stereo-slot = ws0 , [ "<<" , any-char , { any-char } , ">>" ] , ws0 ;  (* <<.+?>>, lazy *)
order  = "order" , ws1 , [ "-" ] , digit , { digit } ;          (* 1 to 7 digits *)
url    = "[[" ... "]]" ;                                          (* UrlBuilder *)
colour = COLORS_REGEXP ;                                          (* see below *)
```

and differ only in how they name the participant:

```
decl-A   = type-prefix , ws1 , [ quoted(FULL) , ws1 , "as" , ws1 ] , code(CODE) , tail ;
decl-A2  = type-prefix , ws1 , code(CODE) , ws1 , "as" , ws1 , quoted(FULL) , tail ;
decl-A3  = type-prefix , ws1 , code(FULL) , ws1 , "as" , ws1 , code(CODE) , tail ;
decl-A4  = type-prefix , ws1 , quoted(CODE) , tail ;
```

| form | regex | citation |
|---|---|---|
| A | `TYPE ws1 ( [%g]([^%g]+)[%g] ws1 as ws1 )? ([%pLN_.@]+) STEREO ORDER ws0 URL? ws0 COLOR` | `sequencediagram/command/CommandParticipantA.java:59-77 @ 87fe16c0` |
| A2 | `TYPE ws1 ([%pLN_.@]+) ws1 as ws1 [%g]([^%g]+)[%g] STEREO ORDER ws0 URL? ws0 COLOR` | `sequencediagram/command/CommandParticipantA2.java:58-73 @ 87fe16c0` |
| A3 | `TYPE ws1 ([%pLN_.@]+) ws1 as ws1 ([%pLN_.@]+) STEREO ORDER ws0 URL? ws0 COLOR` | `sequencediagram/command/CommandParticipantA3.java:58-73 @ 87fe16c0` |
| A4 | `TYPE ws1 [%g]([^%g]+)[%g] STEREO ORDER ws0 URL? ws0 COLOR` | `sequencediagram/command/CommandParticipantA4.java:58-69 @ 87fe16c0` |

Consequences read straight off the table:

- **`CODE` is the id and `FULL` is the display.** In A and A2 the id is
  the unquoted half. In A3 both halves are unquoted and **the id is the
  one after `as`** (`CommandParticipantA3.java:62,66 @ 87fe16c0`). In A4
  the quoted string is the id itself. So "the id is the unquoted half" is
  exactly right for A and A2, and A3 is its tie-break: when both are
  unquoted, the right-hand one is the id. Transcripts 3, 4, 5, 7.
- No form quotes both halves. `participant "Foo" as "Bar"` matches none
  and is a syntax error. Transcript 6.
- No form lets a `code` contain a space, `-`, `$` or `\`.
  Transcripts 8, 10, 67, 76-79.
- The tail's slots are **ordered**: stereotype, then `order`, then URL,
  then colour. Any other sequence fails. Transcripts 18, 19.
- `stereo-slot` begins with `ws0`, and `order` needs no leading space of
  its own. So a space is **not** required between the code and the
  stereotype (transcript 15), and a greedy code backtracks to let
  `order` match: `participant Aorder 1` is id `A`, order 1. Transcript 34.
- `order` takes an optional minus and at most seven digits
  (`CommandParticipant.java:71-78 @ 87fe16c0`, `(-?\d{1,7})`).
  Transcripts 29, 33.
- The whole tail is optional; `participant Foo` is form A with `FULL`
  absent.

### Colour

```
COLOR_REGEXP  = "#" , \w+ , [ "-" | "\" | "|" | "/" ] , \w+ ;
COLORS_REGEXP = PART2 | COLOR_REGEXP ;
```

`ColorParser.exp1()` is `simpleColor(null).regex`, an optional
`(COLORS_REGEXP)?` (`klimt/color/ColorParser.java:43-46,70-76,89-91 @
87fe16c0`). `PART2` admits the `#line:red;back:blue` family. **The regex
admits it; the command then rejects it**: `CommandParticipant` hands the
raw string to `HColorSet.getColor` as a single colour
(`sequencediagram/command/CommandParticipant.java:183-185 @ 87fe16c0`),
which raises `No such color` for anything that is not one colour or a
two-colour gradient. Transcripts 16a-16f.

`COLOR_REGEXP` needs at least two word characters after `#`
(`\w+` then `\w+`), so `#F` does not match and is a syntax error.
Transcript 16d.

There is no `##` form on a participant. `participant Foo ##red` is a
syntax error (transcript 17). A `##` line colour exists on other
commands; it is not part of this area.

### The multi-line form

```
decl-multi = "participant" , ws1 , code , stereo-slot , [ order ] , ws0 ,
             [ url ] , ws0 , [ colour ] , ws0 , "[" , EOL ,
             { body-line } ,
             closing-line ;
closing-line = { char - ( "[" | "]" ) } , "]" ;      (* ^([^\[\]]*)\]$ *)
```

`sequencediagram/command/CommandParticipantMultilines.java:71-93 @
87fe16c0`. Only `participant` opens it (`FIRST_TOKENS`, line 71, and the
`TYPE` leaf, line 81). The closing pattern is line 73. Lines are trimmed
both ends and a leading quote is removed (`REMOVE_STARTING_QUOTE`,
`Trim.BOTH`, line 76).

### `box` and `end box`

```
box-start = "box" , [ ws1 , quoted(NAME1) | ws1 , bare-label(NAME2) ] ,
            stereo-slot , [ COLORS_REGEXP ] ;
bare-label = ( char - "#" ) , { char - "#" } ;       (* [^#]+ , greedy *)
box-end   = "end" , ws0 , "box" ;
```

`sequencediagram/command/CommandBoxStart.java:70-83 @ 87fe16c0` and
`sequencediagram/command/CommandBoxEnd.java:60-65 @ 87fe16c0`. So
`box`, `box "Label"`, `box Label words`, `box #red`, `box "L" <<S>> #red`
are all box starts, and `end box`, `endbox`, `END  BOX` are all box ends.
The colour on a box goes through `Colors`, not a single `getColor`
(`CommandBoxStart.java:131 @ 87fe16c0`); a two-colour gradient is
measured (transcript 46), `#back:` forms are UNMEASURED.

### `hide unlinked`

```
hide-unlinked = ( "hide" | "show" ) , ws1 , [ "@" ] , "unlinked" ;
```

`sequencediagram/command/CommandHideUnlinked.java:60-65 @ 87fe16c0`.

### Precedence among commands

The first command in the factory's list whose regex matches the whole
line wins (`command/PSystemCommandFactory.java:322-338 @ 87fe16c0`). The
list order that matters here
(`sequencediagram/SequenceDiagramFactory.java:99-125 @ 87fe16c0`):

1. `CommandHideUnlinked` (101)
2. `CommandActivate` (103): `(activate|deactivate|destroy|create) ws1
   ([%pLN_.@]+|[%g][^%g]+[%g]) ws0 (#\w+)? ( ws1 (#\w+) )?`
   (`sequencediagram/command/CommandActivate.java:73-83 @ 87fe16c0`)
3. `CommandParticipantA`, `A2`, `A3`, `A4`, `CommandParticipantMultilines`
   (106-110)
4. `CommandArrow` (111), and later `CommandBoxStart` / `CommandBoxEnd`
   (124-125)

**So `create X` is two commands, depending on what follows `X`.**
`create Carl` and `create Carl #red` match `CommandActivate` first and
are lifeline events. `create actor Carl`, `create "Long" as C`,
`create Carl <<S>>` and `create participant Carl order 5` do not match
`CommandActivate` and fall through to a `CommandParticipantA*`
declaration with `create`. The two paths treat an existing participant
differently (Semantics, *create*).

## Semantics

### The participant record

A parsed participant carries: a code (burl `Participant#id`), a display
(`#name`, possibly several lines), a type (`#kind`), an integer order
(`#order`), an optional stereotype, an optional back colour, an optional
URL, and the box it belongs to (`#box`). Read off
`sequencediagram/Participant.java:98-114 @ 87fe16c0` and
`CommandParticipant.java:170-192 @ 87fe16c0`.

The code must be non-empty and so must the display
(`Participant.java:108-112 @ 87fe16c0`). A declaration with no `FULL`
displays its code (`sequencediagram/SequenceDiagram.java:166-169 @
87fe16c0`).

**Ids are compared case-sensitively.** Lookup is `String.equals`
(`SequenceDiagram.java:137-143 @ 87fe16c0`). `Foo` and `foo` are two
columns. Transcript 80.

### The eight kinds

Each kind draws a different head and foot glyph: a box for
`participant`, a stick figure for `actor`, and six further shapes.
Transcript 1. The keyword is case-insensitive (transcript 2). What each
glyph looks like is area 08.

### Display and addressing

The display is what is drawn. **Only the code is addressable.** A later
line that names the display creates a new participant whose code is that
string. `participant "Long Name" as L` then `"Long Name" -> Bob` draws
three columns, two of them labelled `Long Name` (transcript 39). The same
holds for A3's left half: after `participant Foo as Bar`, `Foo -> X`
makes a new column (transcripts 5, 41).

Quoting a code does not change it. A message endpoint `"Bar"` addresses
the participant whose code is `Bar` (transcript 40), because
`CommandArrow`'s quoted endpoint form `PART1LONG` uses the unquoted
content as the code (`sequencediagram/command/CommandArrow.java:104-107,
173-175 @ 87fe16c0`).

A display is split into lines at a literal `\n`
(`Display.getWithNewlines`, called at `CommandParticipant.java:153 @
87fe16c0`; `klimt/creole/Display.java:263 @ 87fe16c0`). Transcript 70.
A `\n` written in an unquoted code is not a code character and makes the
line a syntax error (transcript 71).

### Implicit creation on first mention

A participant that is mentioned before it is declared is created by
`getOrCreateParticipant`: kind `participant`, display equal to the code,
order 0, and the box that is open at that moment
(`SequenceDiagram.java:122-135 @ 87fe16c0`). Messages (both ends and
multicast targets), `activate`/`deactivate`/`destroy`/`create`, `++`/`--`
shorthands, `ref over` and `url` all create this way
(`CommandArrow.java:156,182,186`, `CommandActivate.java:120`,
`CommandActivate2.java:102`, `CommandReferenceOverSeveral.java:133`,
`CommandReferenceMultilinesOverSeveral.java:142`, `CommandUrl.java:102`,
`CommandExoArrowAny.java:76`, all `@ 87fe16c0`). A message may also
declare an alias inline, `"Long" as L -> Bob` (transcript 42); that form
belongs to area 03.

### Re-declaration moves, and changes nothing else

**A declaration of a code that already exists does not update it.** It
removes the participant from the list and re-inserts it, with its
original order, as if it were new, and puts it in the box open now
(`putParticipantInLast`, `SequenceDiagram.java:548-555 @ 87fe16c0`,
called at `CommandParticipant.java:146-149 @ 87fe16c0` and
`CommandParticipantMultilines.java:142-145 @ 87fe16c0`). Everything
else on the line is ignored: kind, display, stereotype, colour, URL,
`order`, and `create`.

- `Zed -> Amy` then `participant Zed` draws `Amy Zed` (transcript 35).
- `Zed -> Amy` then `participant Zed order -5` draws `Amy Zed`, not
  `Zed Amy`: the `-5` was ignored (transcript 36).
- `Bob -> Alice` then `actor Bob` keeps Bob a `participant` box and
  moves it right (transcript 37).
- `participant "Foo" as L2` then `participant L2` keeps the display
  `Foo` (transcript 38).
- `Out -> A`, then `participant A` inside `box "Late"`, puts A in the
  box (transcript 51).

### Column order

**The drawn order is a stable sort, by `order`, of the participants in
the order they were last inserted. A participant with no `order` has
order 0.** Read off `addWithOrder`, which inserts a new participant
before the first existing one whose order is *strictly greater*, and
appends otherwise (`SequenceDiagram.java:182-190 @ 87fe16c0`). That
keeps the list sorted and keeps equal orders in insertion order.
"Inserted" means first mention, first declaration, or any
re-declaration (previous section). Order defaults to 0 for a
declaration (`CommandParticipant.java:171 @ 87fe16c0`,
`CommandParticipantMultilines.java:154 @ 87fe16c0`) and for an implicit
participant (`SequenceDiagram.java:129 @ 87fe16c0`).

That one rule accounts for every measurement:

| Source | Oracle 1.2026.3 draws | transcript |
|---|---|---|
| `participant Big order 99` / `Zed -> Amy` | `Zed Amy Big` | 23 |
| `Zed -> Amy` / `participant Later order 1` | `Zed Amy Later` | 24 |
| `Zed -> Amy` / `participant Zero order 0` | `Zed Amy Zero` | 25 |
| `Third order 30` / `First order 10` / `Zed -> Amy` / `First -> Third` | `Zed Amy First Third` | 26 |
| `Last order 30` / `Middle order 20` / `First order 10` / `First -> Last` | `First Middle Last` | 27 |
| `Zed -> Amy` / `participant Zed order 99` | `Amy Zed` | 28 |
| `Zed -> Amy` / `participant Neg order -1` | **`Neg Zed Amy`** | 29 |
| `participant Zero order 0` / `Zed -> Amy` | **`Zero Zed Amy`** | 30 |
| `A order 5` / `B order 5` / `C order 1` / `A -> B` | `C A B` | 31 |
| `Zed -> Amy` / `participant Zed` | **`Amy Zed`** | 35 |
| `Zed -> Amy` / `participant Zed order -5` | **`Amy Zed`** | 36 |

**The six `CONFORMANCE.md` probes still hold on 1.2026.3** (rows 23-28,
the same pictures 1.2026.8 drew). **The rule `CONFORMANCE.md` drew from
them does not.** "Every participant without an `order` is drawn first;
the ordered ones follow, ascending" is the stable sort restricted to
orders of 1 and above. It gives the wrong answer for `order 0` (row 30:
a zero-ordered participant is an unordered one, and keeps its place),
for a negative order (row 29: it moves *left* of every unordered one),
and for a re-declaration (rows 35-36). Row 28's picture is right and
`CONFORMANCE.md`'s explanation of it is not: Zed moves right because
re-declaring moves it, and the 99 is ignored. Row 36 separates the two
explanations: under "an implicit participant can be given an order
later", `order -5` would move Zed to the left edge. It stays right.

`order` is case-insensitive like every keyword (transcript 32). Eight
digits is a syntax error; seven parse (transcript 33).

### Stereotypes

`<<...>>` sets the participant's stereotype, built by
`Stereotype.build` (`CommandParticipant.java:174-182 @ 87fe16c0`). The
oracle draws it above the name (transcript 13). The capture is lazy
`<<.+?>>` but backtracks, so `<<A>> <<B>>` is one capture holding both
(`stereo/StereotypePattern.java:66-68 @ 87fe16c0`); the oracle draws
`<<A>><<B>>` (transcript 14).

A stereotype that starts `(X,colour)` draws a circled character X: the
spot. The pattern is `<< ws0 ( \S [ ws0 , ws0 (#hex6|\w+) ws0 ] ) [,]?
label >>` (`stereo/StereotypeDecoration.java:59-74 @ 87fe16c0`).
`<< (C,#ADD1B2) Svc >>` draws the spot `C` and the label `<< Svc >>`
(transcript 13). A `$sprite` spot form exists (lines 76-92) and is
UNMEASURED here.

### Colour

A participant's colour is its background. It must be one named or hex
colour, or a two-colour gradient joined by `-`, `|` or `/`
(transcripts 16a, 16b, 16e). A colour may abut the code with no space:
`participant Foo#red` is `Foo`, red (transcript 16c). An unknown colour
name, and any `#back:`/`#line:` form, is an **execution error**, `No
such color`, exit 200 (transcripts 16a, 16b, 16f). A colour on the
multi-line form is parsed and ignored
(`CommandParticipantMultilines.java:117-121 @ 87fe16c0`, the author's
own comment; transcript 67).

### URL

`[[...]]` after the order slot attaches a link (`CommandParticipant.java:
187-192 @ 87fe16c0`). It draws nothing in utxt (transcript 20).

### `box`

A box is a `ParticipantEnglober`. `box` opens one, `end box` closes it,
and every participant *created or re-declared* while it is open belongs
to it (`SequenceDiagram.java:132,174,554 @ 87fe16c0`, the
`participantEnglobers2.put(..., participantEnglober)` calls).

- **Implicitly created participants join the open box** (transcript 52,
  and transcript 57: `B`, first mentioned inside the box, is in it; `A`,
  declared before it, is not).
- **A box never reorders anything.** It records membership; the frame
  is drawn around whatever columns the order rule put there
  (transcript 53).
- **The label is optional.** A quoted label, a bare label (everything up
  to the first `#`), or none. With none, the title is the empty string
  (`CommandBoxStart.java:132 @ 87fe16c0`) and the oracle draws a frame
  with no label (transcripts 44, 46). A bare label is drawn as written
  (transcript 45).
- **A colour is optional**; the default fill is `#DDDDDD` (transcripts
  43-46).
- **Boxes nest.** A `box` inside a box makes a child englober
  (`SequenceDiagram.java:502-508 @ 87fe16c0`); `end box` returns to the
  parent (510-515). The check that once refused nesting is commented out
  (`CommandBoxStart.java:118-119 @ 87fe16c0`). The classic renderer draws
  a nested box as **three sibling frames**, Outer / Inner / Outer, not as
  one frame inside another (transcript 47); `!pragma teoz true` draws true
  nesting (transcript 48). Which one burl should draw is a renderer
  decision (Open questions).
- **An unclosed box is not an error.** It runs to the end of the diagram
  (transcript 50).
- **`end box` with no open box is an execution error**, `Missing
  starting box`, exit 200 (`CommandBoxEnd.java:78-79 @ 87fe16c0`;
  transcript 49).
- Two boxes with the same label are two boxes (transcript 54).
- `box` and `end box` are case-insensitive, and `end` and `box` may be
  joined or separated by any whitespace (transcript 55).
- A box may carry a stereotype (transcript 56); what it changes is area
  07.

### `create`

Both paths end in a `CREATE` life event on the participant, which draws
its head at the next message that reaches it rather than at the top
(transcripts 58-62). The paths differ when the participant exists:

- `create Bob` (the `CommandActivate` path) on an existing Bob still
  records the `CREATE` event, and Bob's head moves down to that message
  (transcript 63).
- `create Bob <<S>>` (the declaration path) on an existing Bob is a
  re-declaration: Bob moves last and **nothing is created**
  (`CommandParticipant.java:146-149 @ 87fe16c0`; transcript 64).

`create <kind> X` gives X that kind (transcript 59). `create` alone gives
kind `participant` (`CommandParticipant.java:163-165 @ 87fe16c0`). Where
the created participant's head is drawn is area 04.

### Multi-line names with `[` ... `]`

`participant Foo [` opens a block. The lines up to the closing `]` are
the display, one line each, with the first and last lines of the block
removed (`CommandParticipantMultilines.java:147-149 @ 87fe16c0`). So
**any text before the closing `]` on its own line is dropped**
(transcript 66). The body lines are drawn literally in utxt, `=Title`
and `----` included (transcript 65); whether a graphical backend
styles them is UNMEASURED. `order` and stereotype work (transcript 68);
colour is ignored (transcript 67).

`actor Foo [` is not this form. The sequence grammar has no command
for it, **and the oracle does not report an error: it reclassifies the
whole source as a class diagram and exits 0** (transcript 69).

### `hide unlinked`

`hide unlinked` sets a flag; at the end of parsing, every participant no
event deals with is removed (`SequenceDiagram.java:526-546,596-598 @
87fe16c0`). The flag's position in the source does not matter
(transcript 73). A participant that only `activate`/`deactivate`
touches counts as linked (transcript 74). `show unlinked` clears the
flag, and the last of the two wins (transcript 75). `@unlinked` is the
same as `unlinked` (transcript 73).

### The hyphen rule

**An unquoted id cannot contain `-`, because `-` is not a
`code-char`.** No sequence command has a participant slot that admits
it, so `Foo-Bar` anywhere a participant is named fails every command
and is a syntax error. The arrow grammar's endpoints are the same
`code` (`CommandArrow.java:103-107,129-133 @ 87fe16c0`). Measured on
1.2026.3:

| Written | Oracle 1.2026.3 | transcript |
|---|---|---|
| `Foo-Bar -> Baz : x` | `Syntax Error? (Assumed diagram type: sequence)` on line 2, exit 200 | 76 |
| `participant Foo-Bar` | the same, on line 2, exit 200 | 77 |
| `participant "Foo-Bar"` then `Foo-Bar -> Baz` | the same, on line 3, exit 200 | 78 |
| `Alice -> Bob` then `participant Foo-Bar` | the same, on line 3, exit 200 | 79 |

The last two `CONFORMANCE.md` hyphen rows (1.2026.8) still hold. **The
first does not**: on 1.2026.3, `Foo-Bar -> Baz` is an ordinary sequence
syntax error, not a reclassification into a Graphviz family ending in an
`IllegalStateException`. No `dot` was on `PATH` for either measurement.
Which releases reclassify is an open question. Reclassification itself
is real on 1.2026.3: `actor Foo [` gets it (transcript 69).

### The "Welcome to PlantUML!" text is part of an error image

**It is not a placeholder diagram and it does not mean exit 0.** On
1.2026.3, every error image for a source of **fewer than five lines**
starts with the Welcome text (`error/PSystemError.java:217-219 @
87fe16c0`, `getTotalLineCountLessThan5()`, which is
`core/UmlSource.java:243-245 @ 87fe16c0`). `participant Foo-Bar` wrapped
in `@startuml`/`@enduml` is three lines. So its error image is Welcome
text, then the version, then `[From string (line 2)]` and the error, and
the process exits **200** (transcript 77). Transcripts 13 and 16f are
errors in sources of five or more lines, and they show no Welcome text.

Two things turn that 200 into what looks like success (transcript 82):

- **A pipe.** `oracle.sh utxt < f | head` reports `$?` = 0. That is
  `head`'s exit status; `PIPESTATUS[0]` is 200.
- **`oracle.sh check`.** It runs under `set -euo pipefail`, so a failing
  `run` exits the script with 200 *before* `echo "exit $?"` runs. A
  failure prints nothing on stdout. Only a success prints its
  `exit 0` line. Read the script's own exit status, not its output.

A source of exactly two lines, `@startuml` and `@enduml`, *is* the
Welcome diagram (`eggs/PSystemWelcomeFactory.java:52-53 @ 87fe16c0`),
and that one exits 0 (transcript 80). A source with one blank body line
is `Empty description`, exit 200 (transcript 81).

**Error text also depends on the clock.** At minutes 1, 8, 13, 55 and
15 of each hour, `PSystemError` adds a further message to the image
(`error/PSystemError.java:221-226 @ 87fe16c0`), and the banner says how
many days old the binary is. Compare error transcripts by exit code and
stderr, never by stdout.

**Reading an error.** stderr is three lines: `ERROR`, a number, and the
message. **The number is the 0-based index of the failing line, counting
`@startuml` as 0.** That is the 1-based line number minus one. The stdout
banner `[From string (line N)]` gives the 1-based line. The caret line in
the utxt snippet is not a reliable pointer (transcripts 6 and 78 put it
in different places relative to the failing line). **In this document
and its feature file, "line n" means the 1-based line, `@startuml` being
line 1**, which is also how burl numbers `Element#line_number`.

## Oracle transcripts

Every transcript was run under 1.2026.3 as

```
PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml \
  plantuml/oracle.sh utxt < tNN.puml        # exit read from $?, not through a pipe
```

or with `svg` instead of `utxt` where marked **svg**. For an svg
transcript, "box" lines were read off the `<rect>` without `rx` that
precedes a box label; "head" lines off `<g class="participant
participant-head" data-qualified-name=...>` and its first `<rect>`. **A participant `create` makes has no `participant-head` group**: its head is drawn in the body, at its creating message's row, as plain `<text>`, and only its `participant-lifeline` and `participant-tail` groups carry its name (transcript 88). Under `!pragma teoz true` no head carries the class at all (transcript 90). So which columns are drawn is read off the `participant-lifeline` groups, never off the head groups. **A
box encloses a head when the head's x lies in [box x, box x + width].**
Each svg was checked to carry `<?plantuml 1.2026.3?>`: an earlier run
that forgot to export `PLANTUML` silently used nixpkgs' default
`plantuml`, a different version with different SVG markup, and was
discarded.

"Row" is the utxt line holding the head names, with the box-drawing
characters removed. For errors, "stderr" is its second and third lines.

**1** (t01). The eight kinds.
```
@startuml
participant P1
actor A1
boundary B1
control C1
entity E1
database D1
collections K1
queue Q1
P1 -> Q1
@enduml
```
Exit 0. The heads, as Lines 5-7:
```
     ┌──┐             │           +--{   )        ┌──┐           ┌──┐         |        |       ┌──┐           ┌──┐
     │P1│            ┌┴┐          |   `-'         │C1│           │E1│         '-.____.-'       │K1│           │Q1│
     └─┬┘            A1             B1            └──┘           └──┘            D1            └──┘           └──┘
```
Left to right: P1 A1 B1 C1 E1 D1 K1 Q1. The utxt backend draws
`control`, `entity`, `collections` and `queue` the same as `participant`;
only the actor, boundary and database glyphs differ in ASCII.

**2** (t02). Keywords are case-insensitive.
```
@startuml
PARTICIPANT Foo
Actor Bar
Foo -> Bar
@enduml
```
Exit 0. Foo is a box and Bar a stick figure (`║"│` over `Bar`).

**3** (t03). Form A.
```
@startuml
participant "Long Name" as L
L -> Bob
@enduml
```
Exit 0. Row: `Long Name Bob`. Two columns: `L` addresses the declared one.

**4** (t04). Form A2.
```
@startuml
participant L as "Long Name"
L -> Bob
@enduml
```
Exit 0. Row: `Long Name Bob`.

**5** (t05). Form A3: the id is the right half.
```
@startuml
participant Foo as Bar
Bar -> X
Foo -> X
@enduml
```
Exit 0. Row: `Foo X Foo`. Column 1 is code `Bar`, drawn `Foo`; column 3
is a new participant, code `Foo`.

**6** (t06). Both halves quoted.
```
@startuml
participant "Foo" as "Bar"
Foo -> X
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.
stdout begins `Welcome to PlantUML!` (a three-line body: see
Semantics), banner `[From string (line 2) ]`, and the caret line is
under `@startuml`.

**7** (t07). Form A4: a quoted string alone is the id.
```
@startuml
participant "Foo Bar"
"Foo Bar" -> X
@enduml
```
Exit 0. Row: `Foo Bar X`. One `Foo Bar` column.

**8** (t08). A space in an unquoted id.
```
@startuml
participant Foo Bar
Foo -> X
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.

**9** (t09). `.`, `@`, `_`, digits and Unicode letters are code characters.
```
@startuml
participant a.b@c_d9
participant Ünï
a.b@c_d9 -> Ünï
@enduml
```
Exit 0. Row: `a.b@c_d9 Ünï`.

**10** (t10). `$` is not.
```
@startuml
participant Foo$Bar
Foo -> X
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.

**11** (t11). Typographic quotes quote.
```
@startuml
participant “Foo Bar”
"Foo Bar" -> X
@enduml
```
Exit 0. Row: `Foo Bar X`. The curly-quoted declaration and the
straight-quoted message name the same participant.

**12** (t69). An empty quoted id.
```
@startuml
participant "" 
A -> B
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.

**13** (t12). Stereotypes and a spot.
```
@startuml
participant Foo <<Service>>
participant Bar << (C,#ADD1B2) Svc >>
Foo -> Bar
@enduml
```
Exit 0. Lines 1-3:
```
     ┌───────────┐          ┌───────────┐
     │<<Service>>│          │C << Svc >>│
     │Foo        │          │Bar        │
```

**14** (t77). Two stereotypes are one capture.
```
@startuml
participant Foo <<A>> <<B>>
Foo -> X
@enduml
```
Exit 0. Head: `│<<A>><<B>>│` over `│Foo       │`.

**15** (t83). No space needed before a stereotype.
```
@startuml
participant Foo<<S>>
Foo -> X
@enduml
```
Exit 0. Head: `│<<S>>│` over `│Foo  │`, then X.

**16a** (t13). Colours: simple, gradient, then a `#line:` form.
```
@startuml
participant Foo #red
participant Bar #red-blue
participant Baz #line:red
participant Qux #back:blue;line:green
Foo -> Qux
@enduml
```
Exit 200. stderr `3` / `No such color (Assumed diagram type: sequence)`:
line 4, `#line:red`. Lines 2 and 3 were accepted. Seven lines, so no
Welcome text: stdout begins `PlantUML version 1.2026.3`.

**16b** (t38, t39). `#line:` and `#back:...;line:` alone.
```
@startuml
participant Foo #line:red
Foo -> X
@enduml
```
```
@startuml
participant Foo #back:blue;line:green
Foo -> X
@enduml
```
Both exit 200. stderr `1` / `No such color (Assumed diagram type: sequence)`.

**16c** (t41). A colour may abut the code.
```
@startuml
participant Foo#red
Foo -> X
@enduml
```
Exit 0. Row: `Foo X`.

**16d** (t42). One character after `#` is not a colour.
```
@startuml
participant Foo #F
Foo -> X
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.

**16e** (t40, t100). Gradient separators; hex; colour on another kind.
```
@startuml
participant Foo #red|blue
participant Bar #red/blue
participant Baz #red\\blue
Foo -> Baz
@enduml
```
Exit 200. stderr `3` / `Syntax Error? (Assumed diagram type: sequence)`:
line 4, where the file holds **two** backslashes (`od -c` confirms).
Lines 2 and 3 were accepted. A single backslash is UNMEASURED.
```
@startuml
participant Foo #red
actor Bar #FF0000
Foo -> Bar
@enduml
```
Exit 0.

**16f** (t43). An unknown colour name.
```
@startuml
participant Foo #ADD1B2
participant Bar #nosuchcolour
Foo -> Bar
@enduml
```
Exit 200. stderr `2` / `No such color (Assumed diagram type: sequence)`.
Five lines, no Welcome text.

**17** (t14). No `##` form.
```
@startuml
participant Foo ##red
Foo -> X
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.

**18** (t15, t16). Colour after `order`, not before.
```
@startuml
participant Foo #red order 1
Foo -> X
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.
```
@startuml
participant Foo order 1 #red
X -> Foo
@enduml
```
Exit 0. Row: `X Foo`.

**19** (t17, t18). Stereotype before `order`, not after.
```
@startuml
participant Foo order 10 <<S>>
Foo -> X
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.
```
@startuml
participant Foo <<S>> order 10
Foo -> X
@enduml
```
Exit 0. Row 3: `X Foo`, with `<<S>>` over Foo.

**20** (t65). A URL.
```
@startuml
participant Foo [[http://example.com]]
Foo -> X
@enduml
```
Exit 0. Row: `Foo X`.

**21** (t68). Every slot at once.
```
@startuml
participant "Long" as L order 5 #red
participant Other
L -> Other
@enduml
```
Exit 0. Row: `Other Long`.

**22** (t82). Tabs are whitespace.
```
@startuml
participant<TAB>Foo<TAB> as <TAB>"Bar"
Foo -> X
@enduml
```
(`<TAB>` is a literal U+0009.) Exit 0. Row: `Bar X`.

**23** (t26). `CONFORMANCE.md` order probe 1.
```
@startuml
participant Big order 99
Zed -> Amy
@enduml
```
Exit 0. Row: `Zed Amy Big`.

**24** (t27). Probe 2.
```
@startuml
Zed -> Amy
participant Later order 1
@enduml
```
Exit 0. Row: `Zed Amy Later`.

**25** (t28). Probe 3.
```
@startuml
Zed -> Amy
participant Zero order 0
@enduml
```
Exit 0. Row: `Zed Amy Zero`.

**26** (t29). Probe 4.
```
@startuml
participant Third order 30
participant First order 10
Zed -> Amy
First -> Third
@enduml
```
Exit 0. Row: `Zed Amy First Third`.

**27** (t30). Probe 5.
```
@startuml
participant Last order 30
participant Middle order 20
participant First order 10
First -> Last
@enduml
```
Exit 0. Row: `First Middle Last`.

**28** (t31). Probe 6.
```
@startuml
Zed -> Amy
participant Zed order 99
@enduml
```
Exit 0. Row: `Amy Zed`.

**29** (t19). A negative order goes left of every unordered participant.
```
@startuml
Zed -> Amy
participant Neg order -1
@enduml
```
Exit 0. Row: `Neg Zed Amy`.

**30** (t20). `order 0` is the same as no order.
```
@startuml
participant Zero order 0
Zed -> Amy
@enduml
```
Exit 0. Row: `Zero Zed Amy`.

**31** (t75). Ties keep declaration order.
```
@startuml
participant A order 5
participant B order 5
participant C order 1
A -> B
@enduml
```
Exit 0. Row: `C A B`.

**32** (t76). `ORDER` in capitals.
```
@startuml
participant A ORDER 5
Zed -> Amy
@enduml
```
Exit 0. Row: `Zed Amy A`.

**33** (t24, t93). Seven digits at most.
```
@startuml
participant Big order 12345678
Zed -> Amy
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.
```
@startuml
participant Big order 1234567
Zed -> Amy
@enduml
```
Exit 0. Row: `Zed Amy Big`.

**34** (t25). `order` needs no space before it.
```
@startuml
participant Aorder 1
Zed -> Amy
@enduml
```
Exit 0. Row: `Zed Amy A`. The code is `A` with order 1, not `Aorder`.

**35** (t21). Re-declaring moves a participant to the end of its order group.
```
@startuml
Zed -> Amy
participant Zed
@enduml
```
Exit 0. Row: `Amy Zed`.

**36** (t23). ...and ignores a new `order`.
```
@startuml
Zed -> Amy
participant Zed order -5
@enduml
```
Exit 0. Row: `Amy Zed`.

**37** (t22). ...and ignores a new kind.
```
@startuml
Bob -> Alice
actor Bob
@enduml
```
Exit 0. Whole output:
```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │               │
        │<──────────────│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```
Bob is drawn as a box (`│Bob│`), not an actor.

**38** (t70). ...and ignores a new display.
```
@startuml
participant "Foo" as L2
participant L2
L2 -> X
@enduml
```
Exit 0. Row: `Foo X`.

**39** (t64). A display name is not an id.
```
@startuml
participant "Long Name" as L
"Long Name" -> Bob
@enduml
```
Exit 0. Row: `Long Name Long Name Bob`. The message starts at column 2.

**40** (t80). A quoted id is the id.
```
@startuml
participant "Foo" as Bar
"Bar" -> X
@enduml
```
Exit 0. Row: `Foo X`. One column for Bar.

**41** (t67). A3's display half is not addressable.
```
@startuml
participant Foo as Bar
Foo -> X
@enduml
```
Exit 0. Row: `Foo Foo X`.

**42** (t66). An alias declared inline in a message.
```
@startuml
"Long" as L -> Bob
L -> Bob
@enduml
```
Exit 0. Row: `Long Bob`; two messages, one Long column.

**43** (t44) **svg**. A labelled, coloured box.
```
@startuml
participant Out
box "Internal" #LightBlue
participant A
participant B
end box
Out -> A
A -> B
@enduml
```
Exit 0. `box fill="#ADD8E6" x="49.6399" width="64.0459" label="Internal"`;
heads Out x=5, A x=53.6399, B x=86.5859. The box encloses A and B.

**44** (t45) **svg**. An unlabelled box.
```
@startuml
box
participant A
end box
A -> B
@enduml
```
Exit 0. `box fill="#DDDDDD" x="1" width="30.946"`, no label text; heads A
x=5, B x=37.946. The box encloses A only.

**45** (t46) **svg**. A bare label, a colour name, and `endbox`.
```
@startuml
box Plain Label #red
participant A
endbox
A -> B
@enduml
```
Exit 0. `box fill="#FF0000" x="1" width="79.5086" label="Plain Label"`;
heads A x=29.2813, B x=86.5086. Encloses A only, so `endbox` closed it.

**46** (t95) **svg**. A colour with no label; a gradient.
```
@startuml
box #red
participant A
end box
box "Grad" #red-blue
participant B
end box
A -> B
@enduml
```
Exit 0. `<rect fill="#FF0000" ... width="30.946" x="1"/>` with no label,
then `fill="url(#...)" x="33.946" width="37.746" label="Grad"`; heads A
x=5, B x=41.269.

**47** (t47) **svg**. Nested boxes, classic renderer.
```
@startuml
box "Outer"
participant A
box "Inner"
participant B
end box
participant C
end box
A -> B
B -> C
@enduml
```
Exit 0. Three frames: `Outer` x=1 w=43.6123, `Inner` x=46.6123
w=41.2073, `Outer` x=89.8196 w=43.6123. Heads A x=11.3332, B x=55.6659,
C x=100.2017. C is in Outer (after `end box` closed Inner), drawn as a
second Outer frame.

**48** (t71) **svg**. The same under teoz.
```
@startuml
!pragma teoz true
box "Outer"
participant A
box "Inner"
participant B
end box
participant C
end box
A -> B
B -> C
@enduml
```
Exit 0. Frames `Outer` x=16 w=135.0012 and `Inner` x=48.946 w=59.2073;
head labels A x=27, B x=73.9996, C x=131.1532 (teoz SVG has no
`data-qualified-name`; x read off the name `<text>`). Inner sits inside
Outer and holds B only.

**49** (t48). `end box` with no box.
```
@startuml
end box
A -> B
@enduml
```
Exit 200. stderr `1` / `Missing starting box (Assumed diagram type: sequence)`.

**50** (t49) **svg**. An unclosed box.
```
@startuml
box "Open"
participant A
A -> B
@enduml
```
Exit 0. `box ... x="1" width="64.0459" label="Open"`; heads A x=5, B
x=37.946. Both in the box.

**51** (t50) **svg**. Re-declaring inside a box moves the participant into it.
```
@startuml
Out -> A
box "Late"
participant A
end box
A -> B
@enduml
```
Exit 0. `box ... x="49.6399" width="33.755" label="Late"`; heads Out x=5,
A x=55.0444, B x=89.3949. A only.

**52** (t51) **svg**. Implicit creation joins the open box.
```
@startuml
box "Implicit"
A -> B
end box
B -> C
@enduml
```
Exit 0. `box ... x="1" width="64.0459" label="Implicit"`; heads A x=5, B
x=37.946, C x=71.0459. A and B.

**53** (t52) **svg**. A box does not reorder.
```
@startuml
participant Z
box "Mid"
participant A
end box
participant Y
Z -> A
A -> Y
@enduml
```
Exit 0. Row: `Z A Y`. `box ... x="33.008" width="30.946" label="Mid"`,
A x=37.008 only.

**54** (t96) **svg**. Same label, two boxes.
```
@startuml
box "Same"
participant A
end box
participant M
box "Same"
participant B
end box
A -> B
@enduml
```
Exit 0. Frames `Same` x=1 w=41.542 and `Same` x=81.24 w=41.542; heads A
x=10.298, M x=48.542, B x=90.461.

**55** (t98, t99) **svg**. Case and spacing of the box keywords.
```
@startuml
box "Case"
participant A
END  BOX
A -> B
@enduml
```
```
@startuml
Box "Case"
participant A
end box
A -> B
@enduml
```
Both exit 0 with `box ... x="1" width="36.693" label="Case"` around A
(x=7.8735) only; B x=43.693.

**56** (t72) **svg**. A box with a stereotype.
```
@startuml
box "Styled" <<Tier>> #red
participant A
end box
A -> B
@enduml
```
Exit 0. `box fill="#FF0000" x="1" width="45.5785" label="Styled"`; A
x=12.3163 inside, B x=52.5785 outside.

**57** (t101) **svg**. Declared before the box, mentioned inside it.
```
@startuml
participant A
box "Late"
A -> B
end box
@enduml
```
Exit 0. `box ... x="33.946" width="33.755" label="Late"`; heads A x=5
(outside), B x=39.2735 (inside).

**58** (t53). `create` through `CommandActivate`.
```
@startuml
Alice -> Bob : hi
create Carl
Alice -> Carl : new
@enduml
```
Exit 0. Whole output:
```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi       │
        │──────────────>│
        │               │
        │           new │            ┌────┐
        │──────────────────────────> │Carl│
     ┌──┴──┐          ┌─┴─┐          └──┬─┘
     │Alice│          │Bob│
     └─────┘          └───┘
```
Carl's head is drawn at message 2, not in the top row.

**59** (t54). `create actor`.
```
@startuml
Alice -> Bob : hi
create actor Carl
Alice -> Carl : new
@enduml
```
Exit 0. Carl is drawn as a stick figure (`║"│`, `┌┼┐`, `Carl`) beside
message 2.

**60** (t55). `create` with an alias.
```
@startuml
Alice -> Bob : hi
create "Long Carl" as C
Alice -> C : new
@enduml
```
Exit 0. `│Long Carl│` is drawn beside message 2.

**61** (t56). `create participant` with an order.
```
@startuml
Alice -> Bob : hi
create participant Carl order 5
Alice -> Carl : new
@enduml
```
Exit 0. Row: `Alice Bob`; Carl drawn beside message 2.

**62** (t85). `create` with a stereotype takes the declaration path.
```
@startuml
Alice -> Bob
create Carl <<S>>
Alice -> Carl
@enduml
```
Exit 0. Lines 7-9:
```
        │               │            ┌─────┐
        │──────────────────────────> │<<S>>│
        │               │            │Carl │
```

**63** (t57). `create` of an existing participant, activate path.
```
@startuml
Alice -> Bob : hi
create Bob
Alice -> Bob : again
@enduml
```
Exit 0. Whole output:
```
     ┌─────┐
     │Alice│
     └──┬──┘
        │      hi
        │──────────────>
        │
        │   again     ┌───┐
        │───────────> │Bob│
     ┌──┴──┐          └─┬─┘
     │Alice│
     └─────┘
```
Bob's head moved down to message 2.

**64** (t104). `create` of an existing participant, declaration path.
```
@startuml
Alice -> Bob
create Bob <<S>>
Alice -> Bob
@enduml
```
Exit 0. Row: `Alice Bob`, both heads in the top row, no `<<S>>`. Nothing
was created.

**65** (t58). The multi-line form.
```
@startuml
participant Foo [
  =Title
  ----
  second line
]
Foo -> X
@enduml
```
Exit 0. Lines 1-4:
```
     ┌───────────┐
     │=Title     │
     │----       │          ┌─┐
     │second line│          │X│
```

**66** (t102). Text before the closing `]` is dropped.
```
@startuml
participant Foo [
first
last]
Foo -> X
@enduml
```
Exit 0. Row: `first X`. `last` is not drawn.

**67** (t103) **svg**. Colour on the multi-line form is ignored.
```
@startuml
participant Foo #red [
body
]
Foo -> X
@enduml
```
Exit 0. Foo's head `<rect fill="#E2E2F0" ...>`, the default fill.

**68** (t105). `order` on the multi-line form.
```
@startuml
participant Foo order 3 [
body
]
participant Early order 1
Foo -> X
@enduml
```
Exit 0. Row: `X Early body`.

**69** (t59) **svg**. `actor Foo [` is reclassified.
```
@startuml
actor Foo [
  body
]
Foo -> X
@enduml
```
utxt: exit 0, stderr empty, and the output is not a sequence diagram:
```
┌────┐  ┌─┐
│body│  │X│
├────┤--├─┤
└────┘  └─┘
```
svg: exit 0, root element carries `data-diagram-type="CLASS"`.
`$PLANTUML -syntax -pipe < t59.puml` prints `CLASS` / `(2 entities)`,
exit 0; the same command on t03 prints `SEQUENCE` / `(2 participants)`.

**70** (t60). `\n` in a quoted display.
```
@startuml
participant "Line1\nLine2" as L
L -> X
@enduml
```
Exit 0. Head lines `│Line1│` then `│Line2│`.

**71** (t61). `\n` in an unquoted id.
```
@startuml
participant L as "Top\nBottom"
participant Plain\nName
L -> X
@enduml
```
Exit 200. stderr `2` / `Syntax Error? (Assumed diagram type: sequence)`:
line 3. Line 2 was accepted.

**72** (t62). `hide unlinked`.
```
@startuml
participant A
participant B
participant C
A -> B
hide unlinked
@enduml
```
Exit 0. Row: `A B`.

**73** (t63). `hide @unlinked`, before the declarations.
```
@startuml
hide @unlinked
participant A
participant B
participant C
C -> B
@enduml
```
Exit 0. Row: `B C`.

**74** (t89) **svg**. `activate` links a participant.
```
@startuml
participant A
participant B
participant C
participant D
A -> B
activate C
deactivate C
hide unlinked
@enduml
```
Exit 0. Heads A, B, C; no D.

**75** (t90) **svg**. `show unlinked` undoes it.
```
@startuml
participant A
participant B
participant C
hide unlinked
show unlinked
A -> B
@enduml
```
Exit 0. Heads A, B, C.

**76** (t32). Hyphen in a message endpoint.
```
@startuml
Foo-Bar -> Baz : x
@enduml
```
Exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: sequence)`.
stdout starts with the Welcome text. No stack trace, no Graphviz.

**77** (t33). Hyphen in a declaration.
```
@startuml
participant Foo-Bar
@enduml
```
Exit 200. stderr `ERROR` / `1` / `Syntax Error? (Assumed diagram type:
sequence)`. stdout, blank lines removed and trailing spaces trimmed:
```
     Welcome to PlantUML!
     You can start with a simple UML Diagram like:
     Bob->Alice: Hello
     Or
     class Example
     You will find more information about PlantUML syntax on  ...  https://plantuml.com
     (Details by typing  ...  license  ...  keyword)
     PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]
     This version of PlantUML is 250 days old, so you should
     consider upgrading from https://plantuml.com/download
      [From string (line 2) ]
     @startuml
     ^^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```
(`...` marks runs of spaces the utxt backend pads with.)

**78** (t34). Declaring it quoted does not make the bare form legal.
```
@startuml
participant "Foo-Bar"
Foo-Bar -> Baz
@enduml
```
Exit 200. stderr `2` / `Syntax Error? (Assumed diagram type: sequence)`.
The snippet shows `participant "Foo-Bar"`, then the caret line, then
`Foo-Bar -> Baz`.

**79** (t37). The hyphen after a valid line.
```
@startuml
Alice -> Bob
participant Foo-Bar
@enduml
```
Exit 200. stderr `2` / `Syntax Error? (Assumed diagram type: sequence)`.

**80** (t106, t36). Ids are case-sensitive; the two-line source.
```
@startuml
participant Foo
foo -> X
@enduml
```
Exit 0. Row: `Foo foo X`.
```
@startuml
@enduml
```
Exit 0. stdout is the Welcome text, and stderr is empty.

**81** (t35). One blank body line.
```
@startuml

@enduml
```
Exit 200. stderr `1` / `Empty description (Assumed diagram type: sequence)`.

**82** (t33 again). How a 200 is made to look like success.
```
$ oracle.sh check < t33.puml ; echo "rc=$?"
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
rc=200                                   # nothing on stdout: no "exit 200" line
$ oracle.sh check < t03.puml ; echo "rc=$?"
exit 0
rc=0
$ oracle.sh utxt < t33.puml | head -3 ; echo "pipe-rc=$? pipestatus=${PIPESTATUS[*]}"
     Welcome to PlantUML!  ...
pipe-rc=0 pipestatus=200 0
```

All run on 2026-10-04 by lane-puml-gaps-3a on `/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml` (1.2026.3 / 208af3a), directly, each exit code read off the command with no pipeline after it. The baseline for 84, 85 and 87 is 07's T103: three heads, canvas 159x130. 83's baseline is its own source without `hide unlinked`, which draws the same three heads at the same 159x168 (the note adds the height). 86's `ref` likewise changes the canvas by itself, so its verdict is read off the heads, not the width.

**83** A participant only a note names is linked.

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
note over Idle : n
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 159x168; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob Idle 

**84** A participant only `destroy` names, after a message it is not in, is linked.

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
destroy Idle
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 159x130; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob Idle 

**85** A participant only `deactivate` names, after a message it is not in, is linked.

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
deactivate Idle
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 159x130; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob Idle 

**86** A participant only a `ref` names is linked. (Recorded while burl refused `ref`; since 2026-10-04 burl reads it, and the unlinked fold links every participant a `ref` names, asserted by `a participant only a ref names is linked`.)

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
ref over Idle : r
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 178x179; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob Idle 

**87** Being inside a `box` does not link a participant.

```
@startuml
hide unlinked
box "B"
participant Idle
end box
participant Alice
participant Bob
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 110x130; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

**88** A participant `create` names is linked by the message that creates it.

```
@startuml
hide unlinked
participant Alice
participant Bob
Alice -> Bob : hi
create Late
Bob -> Late : new
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 182x174; data-diagram-type SEQUENCE.

Lifelines drawn (`participant-lifeline` groups): Alice Bob Late. Head groups (`participant-head`): Alice Bob only -- Late, the created participant, has none: its head is drawn in the body at the creating message's row, `<text>` `Late` at y=102.74, and its tail at y=155.81. So Late is drawn and kept. An earlier version of this line read "Heads drawn: Alice Bob" off the head groups alone, which says the opposite (burl-ff, 2026-10-04).

**89** `show unlinked` then `hide unlinked`: the last wins.

```
@startuml
show unlinked
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 110x130; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

**90** `hide unlinked` under `!pragma teoz true`.

```
@startuml
!pragma teoz true
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 115x138; data-diagram-type SEQUENCE.

Teoz heads carry no participant-head class; the drawn texts are Alice x2, Bob x2, hi -- the teoz baseline (the same source without `hide unlinked`) draws Idle x2 as well, canvas 164x138.

**91** Transcript 84 under `!pragma teoz true`: canvas equals the teoz baseline, so Idle is kept.

```
@startuml
!pragma teoz true
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
destroy Idle
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 164x138; data-diagram-type SEQUENCE.




**92** A participant only a multicast `&` names is **not** linked: Idle is dropped. Without `hide unlinked` the same source draws all three heads at 159x130.

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob & Idle : hi
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 110x130; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 

**93** A participant only a found message `[->` reaches is linked.

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
[-> Idle : found
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 159x162; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob Idle 

**94** A `note left` with no participant names nobody: it links no one, and Idle is dropped.

```
@startuml
hide unlinked
participant Alice
participant Bob
participant Idle
Alice -> Bob : hi
note left : n
@enduml
```

`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; canvas 121x136; data-diagram-type SEQUENCE.

Heads drawn: Alice Bob 



Transcripts 95-102 were measured 2026-10-05 by lane-puml-h1 (burl-3a), after the support seat (burl-ff) found the case on master `2b304802`, on `/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml` (1.2026.3 / 208af3a), each exit code read off the command with no pipeline after it.

**95** `hide unlinked` that hides the only participant is an error.
```
@startuml
participant A
hide unlinked
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: class)`: the ERROR line counts from 0, so line 2 of the source, the `participant` line. The svg is PlantUML's error image.

**96** The same with `hide unlinked` before the declaration.
```
@startuml
hide unlinked
participant A
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 200. stderr `2` / `Syntax Error? (Assumed diagram type: class)`: the ERROR line counts from 0, so line 3 of the source, the `participant` line. The svg is PlantUML's error image.

**97** Two declared participants, both unlinked: the same error.
```
@startuml
participant A
participant B
hide unlinked
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 200. stderr `1` / `Syntax Error? (Assumed diagram type: class)`: the ERROR line counts from 0, so line 2 of the source, the `participant` line. The svg is PlantUML's error image.

**98** Control: the declaration alone draws.
```
@startuml
participant A
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; data-diagram-type SEQUENCE; drawn texts: A A 

**99** Control: a self-message links the participant, and it draws.
```
@startuml
participant A
hide unlinked
A -> A : s
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; data-diagram-type SEQUENCE; drawn texts: A A s 

**100** Control: a note over it links it, and it draws.
```
@startuml
participant A
hide unlinked
note over A : n
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; data-diagram-type SEQUENCE; drawn texts: A A n 

**101** Control: `activate` links it, and it draws.
```
@startuml
participant A
hide unlinked
activate A
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; data-diagram-type SEQUENCE; drawn texts: A A 

**102** Control: `show unlinked` after the hide, and it draws.
```
@startuml
participant A
hide unlinked
show unlinked
@enduml
```
`plantuml -tsvg -pipe`, run directly on the nix binary (not through oracle.sh) -- exit 0; data-diagram-type SEQUENCE; drawn texts: A A 


## Where burl differs

`CONFORMANCE.md`'s rows for this area, re-measured on 1.2026.3:

**The burl column is burl before e4bc4ed1 (lane 02); the last column says
where each row stands now.**

| `CONFORMANCE.md` rule | Oracle 1.2026.3 | burl | Status |
|---|---|---|---|
| A name a message mentions becomes a participant | agrees (T3, T52) | agrees | holds |
| Eight declaration keywords | agrees (T1, T2); `create` is a ninth *prefix* | eight | holds; the `create` prefix is D11, fixed by lane 04 |
| The id is always the unquoted half | agrees (T3, T4); both unquoted gives the right half (T5) | same, by the same rule (`name, id = first, second`) | holds, and extended to A3 |
| Quoting both halves leaves no id | exit 200 (T6) | refused | holds |
| `<<stereotype>>` and trailing `#colour` | agrees (T13, T16c); the slots are ordered (T18, T19) | read in any order | D5 FIXED (e4bc4ed1) |
| `order N`: unordered first, then ordered ascending | the six pictures hold (T23-28); **the rule does not** (T29, T30, T35, T36) | implements the rule | D2, D3 FIXED (e4bc4ed1): `Diagram#participants` is the stable sort |
| `box "Label" ... end box` | agrees for the simple case (T43) | records `#box` | holds; D10a-d FIXED (e4bc4ed1) |
| A display name is not an addressable id | agrees (T39) | agrees by construction | holds |
| An unquoted name may not contain `-` | agrees (T76-79) | refused **only on a message line**; `participant Foo-Bar` is accepted as `Foo` | D1 FIXED (e4bc4ed1): refused on a declaration and on either side of an arrow, naming the hyphenated id |
| Quoting it makes it legal | agrees; the bare form stays illegal (T78) | agrees | holds |
| `Foo-Bar -> Baz` reclassifies into Graphviz | **not on 1.2026.3**: plain sequence syntax error (T76) | refused | version-dependent (Open question 1) |

New rows. "Deliberate" means it follows an existing burl decision;
"defect" means nobody chose it.

| # | Question | Oracle 1.2026.3 | burl | Kind |
|---|---|---|---|---|
| D1 | `participant Foo-Bar` | exit 200 (T77, T79) | `DECL` stops `BARE_NAME` at the `-` and takes `-Bar` as an unread tail: one participant `Foo`, renderable. The same diagram renders wrong instead of failing | FIXED (e4bc4ed1): refused, naming `Foo-Bar` |
| D2 | `order 0`; negative orders | `order 0` equals no order (T30); `-1` goes first (T29) | `order 0` joins the ordered group; `\border\s+(\d+)` cannot read `-1`, so it is `nil` | FIXED (e4bc4ed1) |
| D3 | Re-declaring an existing id | moves it last and ignores kind, display, order, stereotype, colour (T35-38) | replaces the record in place: keeps position, takes the new kind, display and order (`Zed Amy` for T35; Bob an `Actor` for T37; name `L2` for T38) | FIXED (e4bc4ed1); `ParticipantDecl#redeclaration?` marks the line |
| D4 | More than 7 order digits | exit 200 (T33) | accepted | FIXED (e4bc4ed1) |
| D5 | Tail slots out of sequence | exit 200 (T18, T19) | accepted. `order` and `<<...>>` are found anywhere in the tail; the colour only at its end, so `#red order 1` reads order 1 and no colour | FIXED (e4bc4ed1) |
| D6 | Colour validation | `##red`, `#F`, `#line:red`, `#back:...`, unknown names are all exit 200 (T16a-f, T17) | all accepted and recorded. `#red-blue` records no colour. `Foo#red` becomes **id `Foo#red`** (T16c), because `#` is a `BARE_NAME` character | FIXED (e4bc4ed1): colours are checked against `HColorSet`'s names and hex, and `Foo#red` is id `Foo`. Not acting on a colour stays deliberate |
| D7 | Characters in an unquoted id | only `\p{L}\p{N}_.@` (T9, T10) | `BARE_NAME` admits `$`, `#`, `+`, `*`, `;`, and more, and anything after the first space is an unread tail: `participant Foo Bar` gives `Foo`, and `participant Plain\nName` gives `Plain` (T8, T71 accepted) | FIXED (e4bc4ed1): the id is `code`, and a line with an unread tail is refused |
| D8 | Typographic quotes | quote (T11) | not quotes: `“Foo` is an id | FIXED (e4bc4ed1) |
| D9 | `participant Aorder 1` | id `A`, order 1 (T34) | id `Aorder` | FIXED (e4bc4ed1) |
| D10a | Unlabelled box, `box #red` | a box with no label (T44, T46) | `box` gives `#box` nil, the same as no box. `box #red` gives the label `#red` | FIXED (e4bc4ed1): `Box#label` is `""`, and `box #red` is a colour |
| D10b | Nested boxes | C is in Outer (T47, T48) | one `@box` slot: the inner `end box` sets it to nil, so C is in no box | FIXED (e4bc4ed1): parent links. `Participant#enclosure` is the innermost `Box`, `Box#parent` the next one out |
| D10c | `endbox` | closes the box (T45) | `Unsupported`, "not a line of the sequence grammar"; renderable false | FIXED (e4bc4ed1) |
| D10d | `end box` with no box | exit 200, `Missing starting box` (T49) | accepted silently | FIXED (e4bc4ed1): refused, "Missing starting box" |
| D10e | `box` / `end box` produce elements | n/a | produce **no element**: the line is folded into parser state | OPEN, deferred: element renumbering across areas 07 and 08 is a shard-wide change. A box line still makes no element |
| D11 | `create <kind> X`, `create "L" as X`, `create X <<S>>`, `create participant X order N` | declarations with a CREATE event (T59-62) | `Lifeline::Create` whose target is the rest of the line: participants with ids `actor Carl`, `"Long Carl" as C`, `Carl <<S>>`, `participant Carl order 5`, plus the real one from the next message | FIXED by lane 04 in `lifelines.cr` (`create_declaration`, branch lane-puml-04-lifelines), through area 02's `participant_decl` |
| D12 | `create X <<S>>` on an existing X | a re-declaration: nothing is created (T64) | `Lifeline::Create` for `Bob <<S>>` | FIXED by lane 04 in `lifelines.cr`: on an existing participant it is a re-declaration (D3's rule) and creates nothing |
| D13 | Multi-line `participant Foo [` ... `]` | a multi-line display (T65-68) | not implemented: every body line and the `]` become `Unsupported` "not a line of the sequence grammar" (the reason is wrong: the lines are sequence grammar) | FIXED (e4bc4ed1): one `ParticipantDecl`, the display the body lines joined with a newline; an unclosed block is refused on its opening line |
| D14 | `actor Foo [` ... `]` | reclassified as a CLASS diagram, exit 0 (T69) | refused line by line | DELIBERATE: the `CONFORMANCE.md` rule that burl keeps a sequence diagram a sequence diagram. The opening line is refused as a declaration and each body line on its own |
| D15 | `\n` in a display | two lines (T70) | the name keeps the two characters `\` `n` | DELIBERATE: a renderer obligation, not a parse difference. The renderer must split the drawn name at the two characters |
| D16 | `hide unlinked`, `hide @unlinked`, `show unlinked` | implemented (T72-75) | `Unsupported` `NotImplemented` | FIXED (2026-10-04, lane-puml-gaps-3a; Paul: "Implement all now"): read into `Diagram#hides`, and `UnlinkedFold.columns` drops every participant no event names. Which events name one was measured for this: transcripts 83-94 |
| D17 | Inline alias in a message, `"Long" as L -> Bob` | accepted (T42) | `Unsupported` | FIXED by lane 03 (46dbbdb2): `"Long" as L` and `L as "Long"` endpoints introduce `L` drawn as `Long` (03, D21) |
| D18 | `participant ""` | exit 200 (T12) | a participant with id `""` | FIXED (e4bc4ed1) |

## Open questions

1. **Which releases reclassify `Foo-Bar -> Baz`?** 1.2026.8 did
   (`CONFORMANCE.md`), 1.2026.3 does not (T76). To settle: run T76 under
   1.2026.8 with no `dot` on `PATH` and read stdout, stderr and the SVG's
   `data-diagram-type`, then bisect the releases in between. Until then,
   burl's refusal is right for both.
2. **Nested box rendering.** The classic renderer splits the outer box
   around the inner (T47); teoz nests them (T48). burl has to pick one,
   and its model has to hold a chain of boxes first (D10b, now fixed: the
   `Box#parent` chain holds both pictures). To settle: a burl design
   decision; the transcripts give both pictures.
3. **`CONFORMANCE.md`'s order rule should be replaced** by the stable
   sort in *Column order*, and its row 6 explanation corrected. **Settled
   in e4bc4ed1**: `Diagram#participants` is the stable sort, and
   `CONFORMANCE.md`'s `order` rows say so.
4. **Single-backslash gradient** `#red\blue` (T16e measured only two
   backslashes). To settle: one probe.
5. **`create  actor X` with two spaces.** The `CREATE` regex allows one
   `[%s]`; by reading it is a syntax error. To settle: one probe.
6. **Box colours in the `#back:`/`#line:` family**, which go through
   `Colors` rather than one `getColor` (`CommandBoxStart.java:131`).
   To settle: one probe.
7. **Whether graphical backends style `=Title` and `----` in a
   multi-line display** as creole headings and rules (T65 is utxt only).
   To settle: the svg of T65.
8. **Whether a bare box label keeps its trailing space** (`[^#]+` takes
   `Plain Label ` with the space). The SVG `textLength` of T45 could
   answer it against a quoted `"Plain Label"`.
9. **`$sprite` spots** in a stereotype (`StereotypeDecoration.java:76-92`).
   Unmeasured; they need a sprite, which burl refuses anyway.
10. **The Java is five months newer than the binary.** Every rule above
    that cites only Java would need a binary built from `87fe16c0` to be
    certain. Where a transcript agrees with the Java citation, the rule
    held across that span.
11. **`@differs` for defects.** `features/README.md` defines `@differs`
    as a *deliberate* departure whose scenario asserts burl's behaviour.
    Most rows above are defects. `02-participants.feature` therefore pairs
    each defect with an `@oracle` scenario for the correct behaviour, and
    tags the burl-side scenario `@differs` with a `# DEFECT` comment, so
    that fixing the parser means flipping one scenario. Whether defects
    deserve a separate tag is for the owner of that README to decide.
