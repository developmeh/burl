# 04. Lifelines and activation

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]`.

**Two commits, on purpose.** The oracle binary in `oracle.sh` is built
from `208af3a` (its own version line says so), which is four and a half
months older than the named commit. Where the two behave differently,
this document reads the older sources too, at
`raw.githubusercontent.com/plantuml/plantuml/208af3a76665320b7d7e328400dac006180fb182/...`.
A citation ending `@ 87fe16c` is the named commit; one ending `@ 208af3a` is the
oracle's own source. Every transcript ran under 1.2026.3. `CONFORMANCE.md`
measured 1.2026.8. Neither the 1.2026.8 binary nor a build of `87fe16c`
was run for this document.

**Which renderer.** At `208af3a` a sequence diagram is drawn by the
*Puma* layout (`graphic/`) unless `!pragma teoz true` is given, and
`-tutxt` goes through `SequenceDiagramTxtMaker`
(`SequenceDiagram.java:289,295-298 @ 208af3a`). At `87fe16c` Puma's
layout is gone and Teoz draws everything
(`SequenceDiagram.java:311-312 @ 87fe16c`). So every transcript below
without `!pragma teoz true` is a Puma picture, and the geometry the
named commit would draw is Teoz's. T18z, T22z, T32z and T33z are the
same sources under Teoz, as a cross-check.

**How to read the transcripts.** `svg` outputs are summarised by
`scratchpad/oracle/04/geom.pl`: `box P x= y1= y2= fill=` is an activation
bar (a 10-wide `<rect>` under a `<title>P</title>`), `line y=` is a
message arrow's shaft, `diag` is any non-horizontal line (a self-message's
right side, or one stroke of a destroy X at `w=2`), `head` is a
participant box and `lifeline` the dashed line. In every `box` line of
T1 to T56 and of T32z, T33z and T37z, `y2` is the rect's y +
height printed `%.4g`, four significant digits, while every other
number is the SVG's own: T10's 72.7739 + 158.5301 = 231.304 is printed
231.3, and T9's 49.0679 + 23.706 = 72.7739 is printed 72.77. T57, T58,
T59, T35z and T58z were reduced later and print `y2` at full precision
(T57: 81.7739; T58z: 154.4799). The classic engine draws each bar twice
under the same title, and a bar is listed once. (Stated 2026-10-04 by
lane-puml-oracle-geom, measured on T10 against 1.2026.3: the three `box`
lines are exactly the SVG's three distinct bars, `y2` so printed;
scoped after burl-ff found the later full-precision ones.) A failing run prints the
oracle's last three lines. There the number under `ERROR` counts lines
from 0, so `ERROR 2` means the third line of the source.

## Grammar

Case-insensitive throughout. Every command pattern is compiled with
`Pattern.CASE_INSENSITIVE` (`regex/Pattern2.java:114 @ 87fe16c`). T40
checks `ACTIVATE`, `Deactivate` and `DEACTIVATE`. `ws0` is `[%s]*` and `ws1` is
`[%s]+` (`regex/RegexLeaf.java:72-86 @ 87fe16c`). Each rule matches a
whole line: it is anchored at both ends.

```
(* G1 *) lifeline_cmd  = ("activate" | "deactivate" | "destroy" | "create"),
                         ws1, who, ws0, [colour], [ws1, colour] ;
(* G2 *) who           = name_char, {name_char}
                       | '"', not_quote, {not_quote}, '"' ;
         name_char     = letter | digit | "_" | "." | "@" ;       (* %pLN_.@ -- no hyphen *)
(* G3 *) colour        = "#", word_char, {word_char} ;            (* #\w+ *)
(* G4 *) shorthand_cmd = name_char, {name_char}, ws0, ("++" | "--"), ws0, [colour] ;
(* G5 *) bare_deact    = "deactivate", ws0 ;
(* G6 *) return_cmd    = ["&", ws0], ws0, "return", ws0, [colour, ws1], label ;
         label         = {any_char} ;                             (* (.*), may be empty *)
(* G7 *) autoact_cmd   = "autoactivate", ws1, ("on" | "off") ;
(* G8 *) msg_suffix    = ws0, [act], ws0, [colour] ;              (* after the second name *)
         act           = "++" | "**" | "!!" | "--" | "--++" | "++--" ;
(* G9 *) exo_suffix    = [("+" | "*" | "!" | "-"), {("+" | "*" | "!" | "-")}], ws0, [colour] ;
(* G10*) create_decl   = "create", ws1, kind, ... ;               (* the rest is 02's declaration *)
```

- **G1** is read off `CommandActivate.java:72-84 @ 87fe16c`: `TYPE (activate|deactivate|destroy|create)`,
  `spaceOneOrMore`, `WHO ([%pLN_.@]+|[%g][^%g]+[%g])`, `spaceZeroOrMore`,
  `BACK (#\w+)?`, then optionally `spaceOneOrMore` and `LINE (#\w+)`. The first colour is
  the bar's background and the second is its border. The space before the
  first colour is optional, so `activate B#red` is B with background red (T40).
- **G2**: a bare `who` cannot contain a hyphen. `activate B-C` is a syntax error (T53).
  A quoted `who` has its quotes stripped
  (`CommandActivate.java:120-121 @ 87fe16c`), so `activate "B"` names `B` (T40).
- **G4** is `CommandActivate2.java:66-74 @ 87fe16c`: `NAME ([%pLN_.@]+)`,
  `spaceZeroOrMore`, `TYPE (\+\+|--)`, `spaceZeroOrMore`, `COLOR (#\w+)?`. The name
  cannot be quoted.
- **G5** is `CommandDeactivateShort.java:62-67 @ 87fe16c`, a bare `deactivate`.
  It is registered after G1 (`SequenceDiagramFactory.java:103-104 @ 87fe16c`).
  G1 needs `spaceOneOrMore` and a `who`, so the two never compete.
- **G6** is `CommandReturn.java:71-83 @ 87fe16c`: `PARALLEL (&[%s]*)?`,
  `spaceZeroOrMore`, `return`, `spaceZeroOrMore`, optionally `COLOR (#\w+)` then
  `spaceOneOrMore`, then `MESSAGE (.*)`. A `#word` directly after `return` is
  the arrow's colour and is not part of the label (T36). The regex would also accept
  `returnfoo`. The command's first-token filter keeps such a line from
  reaching it (`CommandReturn.java:158-164 @ 87fe16c`).
- **G7** is `CommandAutoactivate.java:60-65 @ 87fe16c`.
- **G8** is the arrow's `ACTIVATION` group,
  `(?:(\+\+|\*\*|!!|--|--\+\+|\+\+--)?)`, then `spaceZeroOrMore` and
  `LIFECOLOR (?:(#\w+)?)` (`CommandArrow.java:137-139 @ 87fe16c`). It comes after the second
  participant and before the stereotype, the URL and `: label`. The group
  holds **one** token. The alternation tries `++` before `++--`, but the anchored end
  forces backtracking, so `++--` and `--++` are both read whole (T27). Two
  separate tokens (`++ ++`) do not match. That line is then not a sequence
  message at all: the oracle exits 0 with a *class* diagram (T45).
- **G9** is the found/lost message's looser group, `(?:([+*!-]+)?)`
  (`CommandExoArrowLeft.java:83`, `CommandExoArrowRight.java:85 @ 87fe16c`).
  Only its first character is acted on (`CommandExoArrowAny.java:160-173 @ 87fe16c`).
- **G10**: `create` also appears in the participant declaration's type
  alternation, as `create` alone or `create participant|actor|...`
  (`CommandParticipant.java:80-86 @ 87fe16c`). `CommandActivate` is registered first
  (`SequenceDiagramFactory.java:103,106 @ 87fe16c`), so `create X` with a bare or quoted
  name is G1. `create participant X`, and `create "Long" as X`, are declarations
  that also raise a CREATE (`CommandParticipant.java:194-195 @ 87fe16c`; T21).

In burl's parser (`src/plantuml/lifelines.cr`), G1, G4, G5, G6, G7 and the
`create` half of G10 are each a rule of `Parser#lifeline_line`, reached from
one line of `dispatch` by `LIFELINE_LINE`, the first-token test for all of
them. A line that passes that test and matches none of the rules is refused
as the oracle's syntax error. G8 is still the `act` group of
`Parser::MESSAGE` (area 03's), which allows any number of tokens, each
with its own colour (B10, B11). The refusals of *What is refused* are
`Parser#refuse_activation_errors`, a pass over the elements after the
parse (B12).

## Semantics

### What each construct produces, for a parser

- `activate|deactivate|destroy|create X` is one `Lifeline` element with
  `Lifeline::Action` `Activate|Deactivate|Destroy|Create`, target `X`, and
  the colour kept verbatim (`CommandActivate.java:117-131 @ 87fe16c`; T1, T17).
  `X` becomes a participant if it is new (`getOrCreateParticipant`,
  `CommandActivate.java:120 @ 87fe16c`; T40 creates `C` this way).
- `X++` and `X--` on a line of their own (G4) mean exactly `activate X` and
  `deactivate X` (`CommandActivate2.java:99-110 @ 87fe16c`; T15).
- A bare `deactivate` (G5) names no participant. It deactivates the receiver of the
  message on top of the return stack (`CommandDeactivateShort.java:79-90 @ 87fe16c`; T16).
  With the stack empty it is refused: `Nothing to deactivate.` (T54).
- `return [#colour] [label]` is a `Return` element, not a `Message`. It
  names no participant. Which two it joins is decided by the fold below.
- `autoactivate on|off` is a mode switch, and it produces no drawing
  (`CommandAutoactivate.java:80-84 @ 87fe16c`).
- The G8 suffix sets `Message#activates?` (`++`), `#deactivates?` (`--`),
  `#creates?` (`**`) and `#destroys?` (`!!`). `++--` and `--++` set both
  of the first two.

### Sender and receiver

The fold speaks of a message's **sender** and **receiver**, never of
"left" and "right". For an arrow whose head points left (`A <- B`), the sender is the
right-hand name (`CommandArrow.java:327-345 @ 87fe16c`: `reverseDefine`
swaps `PART1`/`PART2` into `p2`/`p1`). T47's `A <- D ++` activates `A`.
burl's `Message#from`/`#to` are the textual left and right names, and
`Arrow#direction` says which one is the sender. For a found or lost message
(`[->`, `->]`), sender and receiver are both the one named participant
(`MessageExo.java:90-97 @ 87fe16c`).

### What the message shorthands do

- `++` activates the **receiver**, with `#colour` as the bar's background
  (`CommandArrow.java:458-460 @ 87fe16c`; T3, T17).
- `--` deactivates the **sender** (`CommandArrow.java:461-463 @ 87fe16c`;
  T26: `B -> A --` closes B's bar). It does not deactivate the receiver. The
  `CONFORMANCE.md` row "`++` and `--` after the target activate and
  deactivate" is true of where the token is written, and not of whom it acts on.
- `!!` destroys the receiver (`CommandArrow.java:464-466 @ 87fe16c`; T23).
- `**` creates the receiver. The CREATE is raised *before* the message is
  added, so it becomes the pending create that this same message then
  satisfies (`CommandArrow.java:406-409 @ 87fe16c`; T20 draws the same as T18).
- `++--` activates the receiver, then deactivates the sender. `--++`
  deactivates the sender, then activates the receiver
  (`CommandArrow.java:468-477 @ 87fe16c`; T27).
- On a found or lost message, `+`, `-` and `!` all act on the one participant
  (`CommandExoArrowAny.java:160-173 @ 87fe16c`; T38).

### The activation fold

This is one pass over the element stream, in source order. It produces three
results: the life events attached to each message, the message every `return`
answers, and the refusals. The depth fold after it turns the life events
into bars. Steps are written against `87fe16c`. A step marked **[208af3a]**
says how the oracle that produced the transcripts differs.

**State**, all fresh at the start of the diagram:

- `S`: the return stack, a stack of *messages*, not of participants
  (`SequenceDiagram.java:352-359 @ 87fe16c`).
- `last`: the most recent *anchor*, or none. An anchor is a message
  (returns included), a group `end`, or a `==` divider
  (`SequenceDiagram.java:204,275,443 @ 87fe16c`). **[208af3a]** A divider is
  not an anchor (`SequenceDiagram.java:258 @ 208af3a` does not set it).
- `delay`: true from a `...` line until the next message
  (`SequenceDiagram.java:205,286-292 @ 87fe16c`).
- `pending`: a participant awaiting its creating message, or none
  (`SequenceDiagram.java:361,374-376 @ 87fe16c`).
- `auto`: false (`SequenceDiagram.java:561-568 @ 87fe16c`).
- `initial[p]`: activations of `p` raised before any anchor. The count starts at 0.

**LIFE(p, type, colour)** raises one life event. `type` is ACTIVATE,
DEACTIVATE, DESTROY or CREATE (`SequenceDiagram.java:367-409 @ 87fe16c`).

1. If `delay`, refuse with `You cannot Activate/Deactivate just after a ...` (T30).
2. Append the event to the stream. If `type` is CREATE, set `pending = p` and stop.
3. If `last` is none: for ACTIVATE, add 1 to `initial[p]` and stop (the bar starts at the
   top of the lifeline, T9, T43). For DEACTIVATE or DESTROY, refuse with `You cannot
   deactivate here` if `initial[p]` is 0 (T8). Otherwise stop. `initial[p]` is not decremented.
4. If `last` does not involve `p`, the event is **detached**. A message involves
   its sender and receiver (`Message.java:73-75`, `MessageExo.java:90-92`). A group
   `end` and a divider involve nobody (`GroupingLeaf.java:89-91`, `Divider.java:69-71 @ 87fe16c`).
   A detached event stays at its own place in the stream, touches no stack and
   attaches to nothing. Stop (`SequenceDiagram.java:392-393 @ 87fe16c`).
   **[208af3a]** This step does not exist (`SequenceDiagram.java:339-374 @ 208af3a`).
   The event goes on to steps 5 and 6 whoever `last` is. It pushes or pops `S`, and it
   attaches to a message that does not name `p` (T25, T33, T40), or to a group `end` (T32, T55).
5. If ACTIVATE and `last` is a message, push `last` on `S`. If DEACTIVATE and
   `S` is not empty, **pop `S`, whatever its top is** (T12: `deactivate B` pops the
   entry for `B -> C ++`). DESTROY never touches `S`
   (`SequenceDiagram.java:395-398 @ 87fe16c`).
6. If `last` is a message, attach the event to it (`SequenceDiagram.java:400-404 @ 87fe16c`):
   - On a self-message, an event for any other participant is dropped
     silently (`AbstractMessage.java:149-152 @ 87fe16c`).
   - An ACTIVATE of `p` on a message that already carries a DEACTIVATE or DESTROY of `p` is
     refused with `Activate/Deactivate already done on p`
     (`AbstractMessage.java:159-164 @ 87fe16c`; T29).
   - Two ACTIVATEs of `p` on one message are allowed and nest (T28).

**MESSAGE(m)**, for an arrow or found/lost message line
(`CommandArrow.java:406-452`, `SequenceDiagram.java:200-216 @ 87fe16c`):

1. If `m`'s shorthand starts with `**`, run LIFE(receiver, CREATE).
2. Append `m` to the stream. Set `last = m` and `delay = false`.
3. If `pending` is set, `m`'s receiver must be `pending` and its sender must not be.
   For a found or lost message, its one participant must be `pending`
   (`Message.java:78-80`, `MessageExo.java:95-97 @ 87fe16c`). Otherwise refuse with `After
   create command, you have to send a message to "X"` (T19). Mark `m` as
   creating `pending`, and clear `pending`.
4. If `m` has a shorthand, apply it as listed above.
5. Otherwise, if `auto` is on and `m`'s head is a normal or async head (not `x`, not
   `o`): a dotted `m` runs LIFE(sender, DEACTIVATE), and a solid `m` runs
   LIFE(receiver, ACTIVATE, lifecolour) (`CommandArrow.java:446-450 @ 87fe16c`;
   T13, T41). Any written shorthand switches this off for that message
   (T41: `A -> E --` does not activate E).

**RETURN(r)** (`CommandReturn.java:111-156 @ 87fe16c`):

1. If `S` is not empty, the answered message `a` is the **top** of `S`, read without
   popping it. Set `close = true`.
2. Otherwise, take the most recent anchor in the stream
   (`SequenceDiagram.java:147-152 @ 87fe16c`). Previous returns count (T34). If it is
   not an arrow message, refuse with `Nowhere to return to.` That covers nothing
   at all (T7), a group `end` (T49, T55), a divider [87fe16c] and a found
   or lost message (T50). Otherwise it is `a`, and set `close = false`. No bar
   closes (T5).
3. Emit a new message from `a`'s receiver to `a`'s sender. It has `a`'s arrow
   with a dotted body, the `#colour` if one was given (T36), and the label. If `a` is a found
   or lost message, the reply is its reverse, back to the diagram's edge (T38).
   The new message goes through MESSAGE steps 2 and 3 only, with no shorthand and
   no autoactivation (T14). With `&` it is parallel to the previous message: Teoz draws both replies on one row (T37z), and Puma draws them one row apart (T37). It takes a message number like any other message (`CommandReturn.java:135,138 @ 87fe16c`).
4. If `close`, run LIFE(`a`'s receiver, DEACTIVATE). `last` is now the
   reply, which involves that participant, so step 5 pops `S` and the event
   attaches to the reply. This is the bar the return closes (T3, T10).

**The remaining elements.** `...` sets `delay`. A group `end` sets
`last`, and so does a divider [87fe16c]. Notes, group starts, `else`,
`|||` and declarations change nothing. A note between a message and an `activate`
leaves the activation on that message (T51). G1 and G4 lines run
LIFE. G5 runs LIFE(top of `S`'s receiver, DEACTIVATE), or refuses (T54).
G7 sets `auto`. G10 declares and then runs LIFE(X, CREATE).

**Which message a `return` answers**, in one sentence: the message on top of `S`.
That is the most recent message that was activated and has not been popped since. Any
DEACTIVATE pops, whoever it names, so an unbalanced `deactivate` changes
the answer (T12). With `S` empty, the answer is the previous message, and the
return is its dotted reverse.

### The depth fold

The depth fold runs per participant `p` over the stream that the activation fold
produced (`LiveBoxes.java:110-141 @ 87fe16c`).

1. `level` starts at 0. An ACTIVATE of `p` adds 1. A DEACTIVATE or DESTROY of `p`
   sets `level = max(0, level - 1)`. Initial and detached events count like any others.
2. **The depth of `p` at message `n`** is `level` after every event before
   message `n`, plus the ACTIVATEs of `p` attached to `n`. The DEACTIVATEs and DESTROYs
   attached to `n` are not subtracted. That is the depth the arrow meets
   (`CommunicationTile.java:341-342 @ 87fe16c` uses `IGNORE_FUTURE_DEACTIVATE`,
   `LiveBoxes.java:164-178`). In T1, message 3 (`C --> B`) leaves C at depth 1,
   even though it closes C's bar.
3. **Bars.** Pair each ACTIVATE of `p` with the next unpaired DEACTIVATE or DESTROY
   of `p`, innermost first (`LifeLine.java:184-202 @ 87fe16c`, Puma;
   `LiveBoxes.java:398-420`, Teoz).
   - A bar starts at the message its ACTIVATE is attached to. An initial activation
     starts at the top of the lifeline. A detached one starts at its own place in the stream.
   - A bar ends at the message its closing event is attached to. A detached
     closing event ends it at its own place.
   - A bar never closed runs to the bottom of the lifeline (T2, T12).
   - A closing event at level 0 closes nothing and is not an error (T4).
4. **Geometry.** Each bar is 10 wide. The bar at nesting level `k` (1-based) is
   shifted right of the outermost one by `(k-1) × 5` (`LifeLine.java:165-177 @ 87fe16c`, Puma:
   `level × width/2`; `LiveBoxes.java:400`, Teoz; T42: x = 61.065, 66.065, 71.065).
   In Puma a bar begins at its message's `posYstartLevel`, plus 10 on a creating message,
   and ends at its message's `posYendLevel`
   (`DrawableSetInitializer.java:484-514 @ 208af3a`). If one message both
   activates one participant and deactivates another, the deactivation is drawn a row lower (T12, T16).
5. **[208af3a, Puma]** A life event attached to a group `end` has no message,
   so Puma starts its bar at y = 0, the top of the lifeline
   (`DrawableSetInitializer.java:488-497 @ 208af3a`; T32). Teoz in the same
   binary starts it after the `end` (T32z). This spec takes the Teoz reading.

### Activation and groups

Groups do not interact with the fold except through step 4's anchor. A
bar opened before `alt` stays open through `else` and `end`, and a
`return` inside a branch answers a message outside it (T31). An
`activate` or `deactivate` written straight after `end` is detached
[87fe16c]. At [208af3a] it attaches to the `end`, and a DEACTIVATE there
still pops `S`, so a later `return` finds nothing (T55).

### Self-messages

A self-message with `++` nests a second bar on its own column
(T11, T42). `return` from it is a dotted self-message, because the answered
message's sender and receiver are the same participant (T11). On a self-message, a lifeline command for a
*different* participant is dropped (fold step 6).

### `create`

`create X`, `create participant X` and `**` all mark the next message as X's
creating message. That message must be sent *to* X (MESSAGE step 3; T19).
X keeps its column in the participant order. Its head is drawn at the
creating message's row, not at the top, and the arrow ends at the head's
side. Its lifeline starts under the head (T18: C's head at y = 80.77, lifeline
from 112.81; the arrow at y = 104.48 ends at x = 107.29, the head's left edge
being 113.29). 1.2026.3 still draws a footbox for a created participant,
under both layouts (T18, T18z). `LivingSpace.java:194-196 @ 87fe16c` skips the
tail when `create` is set. See *Open questions*.

### `destroy`

`destroy X` and `!!` put a DESTROY of X on the anchor message. DESTROY
lowers X's level like a DEACTIVATE (T24, T44), and it never pops `S` (fold step 5).
It draws an X, 18 wide at stroke 2, centred on X's lifeline at that
message's row (T22: strokes from (57.47, 63.77) to (75.47, 81.77) around the
arrow at y = 72.77). 1.2026.3 does **not** end the lifeline at the X. The dashed line and
the footbox continue to the bottom under both layouts (T22, T22z; Puma's
`LifeLine.getDestroy()` returns 0, `LifeLine.java:271-273 @ 87fe16c`). At `87fe16c`,
Teoz cuts the line at every DESTROY (`LifeEventTile.java:65-72`,
`LivingSpace.java:151-165 @ 87fe16c`).

### What is refused

The oracle refuses each of these with exit 200. The message text is quoted from
the transcript:

| condition | message | transcript |
|---|---|---|
| `return` with no arrow message to fall back on | `Nowhere to return to.` | T7, T49, T50, T55 |
| `return` as the only line | `Syntax Error?` | T6 |
| `deactivate`/`destroy` before any anchor, never activated | `You cannot deactivate here` | T8 |
| bare `deactivate` with `S` empty | `Nothing to deactivate.` | T54 |
| any life event straight after `...` | `You cannot Activate/Deactivate just after a ...` | T30 |
| `activate X` after `deactivate X` on the same message | `Activate/Deactivate already done on X` | T29, T56 |
| `create X` then a message not to X | `After create command, you have to send a message to "X"` | T19 |
| a hyphen in a bare `who` | `Syntax Error?` | T53 |
| an unknown colour name or malformed hex in a colour slot of `activate`, `deactivate`, `destroy`, `create`, `X ++` or `return` | `No such color` | T61, T62 |

It **accepts** a `deactivate` of a participant at depth 0 once any anchor
exists (T4), a `return` with nothing open (T5), and more `return`s than
activations (T34). None of these is an error.

## Oracle transcripts

All under `PlantUML version 1.2026.3 / 208af3a`, run as
`PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml plantuml/oracle.sh <mode> < file.puml`.
The probe files are `scratchpad/oracle/04/tNN.puml`. `gen.sh` beside them
regenerates this section.

### T1. Nested `activate`/`deactivate`: each box opens at the message before the `activate` and closes at the message before the `deactivate`

```
@startuml
A -> B: call
activate B
B -> C: nested
activate C
C --> B: done
deactivate C
B --> A: back
deactivate B
@enduml
```

`oracle.sh utxt` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │  call     ┌┴┐           │
      │─────────> │ │           │
      │           │ │           │
      │           │ │  nested  ┌┴┐
      │           │ │ ────────>│ │
      │           │ │          └┬┘
      │           │ │   done    │
      │           │ │ <─ ─ ─ ─ ─│
      │           └┬┘           │
      │   back     │            │
      │<─ ─ ─ ─ ─ ─│            │
     ┌┴┐          ┌┴┐          ┌┴┐
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

`oracle.sh svg` -- exit 0

```
box B x=68.943 y1=72.7739 y2=167.9 fill=#FFFFFF
box C x=139.556 y1=104.4799 y2=136.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=62.943 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=78.943 x2=133.556 solid w=1
text y=98.6709 'nested'
line y=136.186 x1=83.943 x2=143.556 dotted w=1
text y=130.377 'done'
line y=167.892 x1=21.473 x2=72.943 dotted w=1
text y=162.083 'back'
```

### T2. Activations never closed run to the bottom of the diagram; a second `activate` of the same participant nests

```
@startuml
A -> B: one
activate B
B -> B: self
activate B
B -> C: two
activate C
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=58.704 y1=72.7739 y2=158.2 fill=#FFFFFF
box B x=63.704 y1=112.4799 y2=158.2 fill=#FFFFFF
box C x=128.704 y1=149.186 y2=158.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=52.704 solid w=1
text y=66.9649 'one'
line y=99.4799 x1=68.704 x2=115.704 solid w=1
diag (115.704,99.4799)-(115.704,112.4799) w=1
line y=112.4799 x1=74.704 x2=115.704 solid w=1
text y=93.6709 'self'
line y=149.186 x1=73.704 x2=122.704 solid w=1
text y=143.377 'two'
```

### T3. `++` on messages and `return` close the activations in reverse order

```
@startuml
A -> B ++ : call
B -> C ++ : nested
return inner
return outer
@enduml
```

`oracle.sh utxt` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │  call     ┌┴┐           │
      │─────────> │ │           │
      │           │ │           │
      │           │ │  nested  ┌┴┐
      │           │ │ ────────>│ │
      │           │ │          └┬┘
      │           │ │   inner   │
      │           │ │ <─ ─ ─ ─ ─│
      │           └┬┘           │
      │   outer    │            │
      │<─ ─ ─ ─ ─ ─│            │
     ┌┴┐          ┌┴┐          ┌┴┐
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

`oracle.sh svg` -- exit 0

```
box B x=73.766 y1=72.7739 y2=167.9 fill=#FFFFFF
box C x=144.3791 y1=104.4799 y2=136.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=67.766 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=83.766 x2=138.3791 solid w=1
text y=98.6709 'nested'
line y=136.186 x1=88.766 x2=148.3791 dotted w=1
text y=130.377 'inner'
line y=167.892 x1=21.473 x2=77.766 dotted w=1
text y=162.083 'outer'
```

### T4. `deactivate` of a participant that is not active, after a message, is accepted and draws nothing

```
@startuml
A -> B: hello
deactivate B
@enduml
```

`oracle.sh svg` -- exit 0

```
line y=72.7739 x1=16.473 x2=64.412 solid w=1
text y=66.9649 'hello'
```

### T5. `return` with nothing on the stack reverses the last message, dotted, and deactivates nothing

```
@startuml
A -> B: hello
return
@enduml
```

`oracle.sh svg` -- exit 0

```
line y=72.7739 x1=16.473 x2=64.412 solid w=1
text y=66.9649 'hello'
line y=86.7739 x1=21.473 x2=69.412 dotted w=1
```

### T6. `return` as the only body line

```
@startuml
return
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```

### T7. `return` with no message anywhere before it

```
@startuml
participant A
return
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
2
Nowhere to return to. (Assumed diagram type: sequence)
```

### T8. `deactivate` before any message, of a participant never activated

```
@startuml
participant A
deactivate A
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
2
You cannot deactivate here (Assumed diagram type: sequence)
```

### T9. `activate` before any message opens a box at the top of the lifeline

```
@startuml
activate A
A -> B: one
deactivate A
@enduml
```

`oracle.sh svg` -- exit 0

```
box A x=11.473 y1=49.0679 y2=72.77 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=62.704 solid w=1
text y=66.9649 'one'
```

### T10. Three-deep `++` chain answered by three `return`s

```
@startuml
A -> B ++ : one
B -> C ++ : two
C -> D ++ : three
return r3
return r2
return r1
@enduml
```

`oracle.sh utxt` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│          │D│
     └┬┘          └┬┘          └┬┘          └┬┘
      │   one     ┌┴┐           │            │
      │─────────> │ │           │            │
      │           │ │           │            │
      │           │ │   two    ┌┴┐           │
      │           │ │ ────────>│ │           │
      │           │ │          │ │           │
      │           │ │          │ │  three   ┌┴┐
      │           │ │          │ │ ────────>│ │
      │           │ │          │ │          └┬┘
      │           │ │          │ │    r3     │
      │           │ │          │ │ <─ ─ ─ ─ ─│
      │           │ │          └┬┘           │
      │           │ │    r2     │            │
      │           │ │ <─ ─ ─ ─ ─│            │
      │           └┬┘           │            │
      │    r1      │            │            │
      │<─ ─ ─ ─ ─ ─│            │            │
     ┌┴┐          ┌┴┐          ┌┴┐          ┌┴┐
     │A│          │B│          │C│          │D│
     └─┘          └─┘          └─┘          └─┘
```

`oracle.sh svg` -- exit 0

```
box B x=58.704 y1=72.7739 y2=231.3 fill=#FFFFFF
box C x=110.48 y1=104.4799 y2=199.6 fill=#FFFFFF
box D x=172.24 y1=136.186 y2=167.9 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=52.704 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=68.704 x2=104.48 solid w=1
text y=98.6709 'two'
line y=136.186 x1=120.48 x2=166.24 solid w=1
text y=130.377 'three'
line y=167.892 x1=125.48 x2=176.24 dotted w=1
text y=162.083 'r3'
line y=199.598 x1=73.704 x2=114.48 dotted w=1
text y=193.789 'r2'
line y=231.304 x1=21.473 x2=62.704 dotted w=1
text y=225.495 'r1'
```

### T11. A self-message with `++` nests on its own column, and `return` from it is a dotted self-message

```
@startuml
A -> B ++ : one
B -> B ++ : self
return r-self
return r-one
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=73.259 y1=72.7739 y2=193.9 fill=#FFFFFF
box B x=78.259 y1=112.4799 y2=155.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=67.259 solid w=1
text y=66.9649 'one'
line y=99.4799 x1=83.259 x2=130.259 solid w=1
diag (130.259,99.4799)-(130.259,112.4799) w=1
line y=112.4799 x1=89.259 x2=130.259 solid w=1
text y=93.6709 'self'
line y=154.186 x1=88.259 x2=130.259 dotted w=1
diag (130.259,154.186)-(130.259,167.186) w=1
line y=167.186 x1=83.259 x2=130.259 dotted w=1
text y=148.377 'r-self'
line y=193.892 x1=21.473 x2=77.259 dotted w=1
text y=188.083 'r-one'
```

### T12. `deactivate` pops the top of the return stack even when the top message is not the one that activated that participant

```
@startuml
A -> B ++ : one
B -> C ++ : two
deactivate B
return which
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=71.353 y1=72.7739 y2=134.5 fill=#FFFFFF
box C x=123.129 y1=104.4799 y2=175.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=65.353 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=81.353 x2=117.129 solid w=1
text y=98.6709 'two'
line y=166.186 x1=21.473 x2=75.353 dotted w=1
text y=160.377 'which'
```

### T13. `autoactivate on`: a solid arrow activates its receiver, a dotted one deactivates its sender

```
@startuml
autoactivate on
A -> B: call
B -> C: nested
C --> B: done
B --> A: back
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=68.943 y1=72.7739 y2=167.9 fill=#FFFFFF
box C x=139.556 y1=104.4799 y2=136.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=62.943 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=78.943 x2=133.556 solid w=1
text y=98.6709 'nested'
line y=136.186 x1=83.943 x2=143.556 dotted w=1
text y=130.377 'done'
line y=167.892 x1=21.473 x2=72.943 dotted w=1
text y=162.083 'back'
```

### T14. `autoactivate on` with `return`, then `autoactivate off`

```
@startuml
autoactivate on
A -> B: call
B -> C: nested
return inner
return outer
autoactivate off
A -> B: plain
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=73.766 y1=72.7739 y2=167.9 fill=#FFFFFF
box C x=144.3791 y1=104.4799 y2=136.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=67.766 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=83.766 x2=138.3791 solid w=1
text y=98.6709 'nested'
line y=136.186 x1=88.766 x2=148.3791 dotted w=1
text y=130.377 'inner'
line y=167.892 x1=21.473 x2=77.766 dotted w=1
text y=162.083 'outer'
line y=199.598 x1=16.473 x2=72.766 solid w=1
text y=193.789 'plain'
```

### T15. The standalone shorthand lines `B++` and `B--`

```
@startuml
A -> B: call
B++
B -> C: two
B--
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=55.714 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=49.714 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=60.714 x2=106.49 solid w=1
text y=98.6709 'two'
```

### T16. Bare `deactivate` deactivates the receiver of the message on top of the stack

```
@startuml
A -> B ++ : call
B -> C ++ : two
deactivate
deactivate
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=55.714 y1=72.7739 y2=134.5 fill=#FFFFFF
box C x=107.49 y1=104.4799 y2=134.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=49.714 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=65.714 x2=101.49 solid w=1
text y=98.6709 'two'
```

### T17. Activation colours: `activate X #back`, `++ #colour`, and `activate X #back #line`

```
@startuml
A -> B: one
activate B #FFBBBB
B -> C ++ #gold : two
B -> B: self
activate B #DarkSalmon #blue
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=58.704 y1=72.7739 y2=158.2 fill=#FFBBBB
box B x=63.704 y1=144.186 y2=158.2 fill=#E9967A
box C x=128.704 y1=104.4799 y2=158.2 fill=#FFD700
line y=72.7739 x1=16.473 x2=52.704 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=68.704 x2=122.704 solid w=1
text y=98.6709 'two'
line y=131.186 x1=68.704 x2=115.704 solid w=1
diag (115.704,131.186)-(115.704,144.186) w=1
line y=144.186 x1=74.704 x2=115.704 solid w=1
text y=125.377 'self'
```

### T18. `create C` before a message to C: C's head is drawn at that message's row

```
@startuml
A -> B: one
create C
B -> C: new
C -> A: hi
@enduml
```

`oracle.sh svg` -- exit 0

```
lifeline x=16 y1=39.0679 y2=166.5479
lifeline x=63.154 y1=39.0679 y2=166.5479
lifeline x=124.288 y1=112.8079 y2=166.5479
head x=5 y=5
head x=5 y=165.5479
head x=52.154 y=5
head x=52.154 y=165.5479
head x=113.288 y=165.5479
line y=72.7739 x1=16.473 x2=57.704 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=63.704 x2=107.288 solid w=1
text y=98.6709 'new'
head x=113.288 y=80.7739
line y=148.5479 x1=21.473 x2=123.712 solid w=1
text y=142.7389 'hi'
```

### T19. `create C` followed by a message that is not to C

```
@startuml
A -> B: one
create C
A -> B: not to C
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
3
After create command, you have to send a message to "C" (Assumed diagram type: sequence)
```

### T20. `**` on a message is the same as `create` before it

```
@startuml
A -> B: one
B -> C ** : new
C -> A: hi
@enduml
```

`oracle.sh svg` -- exit 0

```
lifeline x=16 y1=39.0679 y2=166.5479
lifeline x=63.154 y1=39.0679 y2=166.5479
lifeline x=124.288 y1=112.8079 y2=166.5479
head x=5 y=5
head x=5 y=165.5479
head x=52.154 y=5
head x=52.154 y=165.5479
head x=113.288 y=165.5479
line y=72.7739 x1=16.473 x2=57.704 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=63.704 x2=107.288 solid w=1
text y=98.6709 'new'
head x=113.288 y=80.7739
line y=148.5479 x1=21.473 x2=123.712 solid w=1
text y=142.7389 'hi'
```

### T21. `create participant C` (the declaration form) behaves the same

```
@startuml
A -> B: one
create participant C
B -> C: new
@enduml
```

`oracle.sh svg` -- exit 0

```
lifeline x=16 y1=39.0679 y2=134.8419
lifeline x=63.154 y1=39.0679 y2=134.8419
lifeline x=124.288 y1=112.8079 y2=134.8419
head x=5 y=5
head x=5 y=133.8419
head x=52.154 y=5
head x=52.154 y=133.8419
head x=113.288 y=133.8419
line y=72.7739 x1=16.473 x2=57.704 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=63.704 x2=107.288 solid w=1
text y=98.6709 'new'
head x=113.288 y=80.7739
```

### T22. `destroy B` after a message to B draws an X at that message; B's lifeline and footbox continue

```
@startuml
A -> B: one
destroy B
A -> A: after
@enduml
```

`oracle.sh utxt` -- exit 0

```
     ┌─┐          \─/
     │A│          │X│
     └┬┘          /┬\
      │    one     │
      │───────────>│
      │            │
      │────┐       │
      │    │ after │
      │<───┘       │
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

`oracle.sh svg` -- exit 0

```
lifeline x=16 y1=39.0679 y2=135.4799
lifeline x=65.923 y1=39.0679 y2=135.4799
head x=5 y=5
head x=5 y=134.4799
head x=54.923 y=5
head x=54.923 y=134.4799
line y=72.7739 x1=16.473 x2=60.473 solid w=1
text y=66.9649 'one'
diag (57.473,63.7739)-(75.473,81.7739) w=2
diag (57.473,81.7739)-(75.473,63.7739) w=2
line y=104.4799 x1=16.473 x2=58.473 solid w=1
diag (58.473,104.4799)-(58.473,117.4799) w=1
line y=117.4799 x1=17.473 x2=58.473 solid w=1
text y=98.6709 'after'
```

### T23. `!!` on a message is the same as `destroy` after it

```
@startuml
A -> B !! : kill
A -> A: after
@enduml
```

`oracle.sh svg` -- exit 0

```
lifeline x=16 y1=39.0679 y2=135.4799
lifeline x=65.923 y1=39.0679 y2=135.4799
head x=5 y=5
head x=5 y=134.4799
head x=54.923 y=5
head x=54.923 y=134.4799
line y=72.7739 x1=16.473 x2=60.473 solid w=1
text y=66.9649 'kill'
diag (57.473,63.7739)-(75.473,81.7739) w=2
diag (57.473,81.7739)-(75.473,63.7739) w=2
line y=104.4799 x1=16.473 x2=58.473 solid w=1
diag (58.473,104.4799)-(58.473,117.4799) w=1
line y=117.4799 x1=17.473 x2=58.473 solid w=1
text y=98.6709 'after'
```

### T24. `destroy` of an active participant closes its box, at the message the destroy attaches to

```
@startuml
A -> B ++ : one
B -> C: two
destroy B
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=58.704 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=52.704 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=63.704 x2=109.48 solid w=1
text y=98.6709 'two'
diag (54.704,95.4799)-(72.704,113.4799) w=2
diag (54.704,113.4799)-(72.704,95.4799) w=2
```

### T25. `destroy B` after a message B is not in (oracle 1.2026.3)

```
@startuml
A -> B: one
A -> A: unrelated
destroy B
@enduml
```

`oracle.sh svg` -- exit 0

```
line y=72.7739 x1=16.473 x2=83.909 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=16.473 x2=58.473 solid w=1
diag (58.473,104.4799)-(58.473,117.4799) w=1
line y=117.4799 x1=17.473 x2=58.473 solid w=1
text y=98.6709 'unrelated'
diag (80.909,108.4799)-(98.909,126.4799) w=2
diag (80.909,126.4799)-(98.909,108.4799) w=2
```

### T26. `--` on a message deactivates the *sender*, not the receiver

```
@startuml
A -> B ++ : call
B -> A -- : answer
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=84.946 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=78.946 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=21.473 x2=88.946 solid w=1
text y=98.6709 'answer'
```

### T27. The two-token shorthands `++--` and `--++`

```
@startuml
A -> B ++ : call
B -> C ++-- : pass on
C -> A --++ : jump
@enduml
```

`oracle.sh svg` -- exit 0

```
box A x=11.473 y1=166.186 y2=175.2 fill=#FFFFFF
box B x=55.714 y1=72.7739 y2=134.5 fill=#FFFFFF
box C x=131.735 y1=104.4799 y2=166.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=49.714 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=65.714 x2=125.735 solid w=1
text y=98.6709 'pass on'
line y=166.186 x1=26.473 x2=135.735 solid w=1
text y=160.377 'jump'
```

### T28. Two activations of the same participant on one message nest

```
@startuml
A -> B ++ : one
activate B
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=58.704 y1=72.7739 y2=81.77 fill=#FFFFFF
box B x=63.704 y1=72.7739 y2=81.77 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=57.704 solid w=1
text y=66.9649 'one'
```

### T29. `activate` after a `deactivate` of the same participant on the same message

```
@startuml
A -> B ++ : one
deactivate B
activate B
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
3
Activate/Deactivate already done on B (Assumed diagram type: sequence)
```

### T30. An activation change straight after `...`

```
@startuml
A -> B: one
...
activate B
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
3
You cannot Activate/Deactivate just after a ... (Assumed diagram type: sequence)
```

### T31. Activations run across `alt`/`else`/`end` unaffected

```
@startuml
A -> B ++ : call
alt ok
  B -> C ++ : inner
  return fine
else bad
  B -> C : other
end
return done
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=71.699 y1=72.7739 y2=250.3 fill=#FFFFFF
box C x=133.992 y1=131.186 y2=162.9 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=65.699 solid w=1
text y=66.9649 'call'
text y=102.6709 'alt'
text y=101.5328 '[ok]'
line y=131.186 x1=81.699 x2=127.992 solid w=1
text y=125.377 'inner'
line y=162.892 x1=86.699 x2=137.992 dotted w=1
text y=157.083 'fine'
line y=171.892 x1=55.149 x2=160.416 dotted w=1
text y=183.6509 '[bad]'
line y=211.5799 x1=81.699 x2=132.992 solid w=1
text y=205.7709 'other'
line y=250.2859 x1=21.473 x2=75.699 dotted w=1
text y=244.4769 'done'
```

### T32. `activate` straight after a group `end` is detached from any message

```
@startuml
A -> B : call
alt ok
  B -> C : inner
end
activate B
B -> A : later
deactivate B
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=68.514 y1=49.0679 y2=169.9 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=62.514 solid w=1
text y=66.9649 'call'
text y=102.6709 'alt'
text y=101.5328 '[ok]'
line y=131.186 x1=78.514 x2=123.637 solid w=1
text y=125.377 'inner'
line y=169.892 x1=21.473 x2=72.514 solid w=1
text y=164.083 'later'
```

### T32z. The same under `!pragma teoz true`

```
@startuml
!pragma teoz true
A -> B : call
alt ok
  B -> C : inner
end
activate B
B -> A : later
deactivate B
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=73.514 y1=163.186 y2=186.9 fill=#FFFFFF
line y=75.7739 x1=21.473 x2=72.514 solid w=1
text y=69.9649 'call'
text y=102.6709 'alt'
text y=101.5328 '[ok]'
line y=141.186 x1=78.514 x2=128.637 solid w=1
text y=135.377 'inner'
line y=186.892 x1=26.473 x2=72.514 solid w=1
text y=181.083 'later'
```

### T33. `deactivate B` after a message B is not in (oracle 1.2026.3)

```
@startuml
A -> B ++ : call
C -> D : unrelated
deactivate B
return which
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=55.714 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=49.714 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=93.688 x2=171.124 solid w=1
text y=98.6709 'unrelated'
line y=136.186 x1=98.688 x2=176.124 dotted w=1
text y=130.377 'which'
```

### T33z. The same under `!pragma teoz true`

```
@startuml
!pragma teoz true
A -> B ++ : call
C -> D : unrelated
deactivate B
return which
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=65.714 y1=75.7739 y2=115.5 fill=#FFFFFF
line y=75.7739 x1=21.473 x2=59.714 solid w=1
text y=69.9649 'call'
line y=107.4799 x1=103.688 x2=181.124 solid w=1
text y=101.6709 'unrelated'
line y=139.186 x1=108.688 x2=186.124 dotted w=1
text y=133.377 'which'
```

### T34. More `return`s than activations: the extra ones reverse the previous return

```
@startuml
A -> B ++ : call
return one
return two
return three
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=68.233 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=62.233 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=21.473 x2=72.233 dotted w=1
text y=98.6709 'one'
line y=136.186 x1=16.473 x2=67.233 dotted w=1
text y=130.377 'two'
line y=167.892 x1=21.473 x2=72.233 dotted w=1
text y=162.083 'three'
```

### T35. `deactivate` straight after a `==` divider (oracle 1.2026.3)

```
@startuml
A -> B ++ : call
== phase ==
deactivate B
A -> B : again
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=69.442 y1=72.7739 y2=102.8 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=63.442 solid w=1
text y=66.9649 'call'
line y=132.6269 x1=0 x2=90.992 solid w=1
line y=135.6269 x1=0 x2=90.992 solid w=1
text y=138.6709 'phase'
line y=180.186 x1=16.473 x2=68.442 solid w=1
text y=174.377 'again'
```

### T36. `return #colour label`: the colour is the arrow's, not part of the label

```
@startuml
A -> B ++ : call
return #red failed
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=74.273 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=68.273 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=21.473 x2=78.273 dotted w=1
text y=98.6709 'failed'
```

### T37. `& return`, the parallel form

```
@startuml
A -> B ++ : call
A -> C ++ : call2
return c-back
& return b-back
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=81.124 y1=72.7739 y2=167.9 fill=#FFFFFF
box C x=114.098 y1=104.4799 y2=136.2 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=75.124 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=16.473 x2=108.098 solid w=1
text y=98.6709 'call2'
line y=136.186 x1=21.473 x2=118.098 dotted w=1
text y=130.377 'c-back'
line y=167.892 x1=21.473 x2=85.124 dotted w=1
text y=162.083 'b-back'
```

### T37z. The same under `!pragma teoz true`: both replies share one row

```
@startuml
!pragma teoz true
A -> B ++ : call
A -> C ++ : call2
return c-back
& return b-back
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=86.124 y1=75.7739 y2=139.2 fill=#FFFFFF
box C x=119.098 y1=107.4799 y2=139.2 fill=#FFFFFF
line y=75.7739 x1=21.473 x2=80.124 solid w=1
text y=69.9649 'call'
line y=107.4799 x1=21.473 x2=113.098 solid w=1
text y=101.6709 'call2'
line y=139.186 x1=26.473 x2=118.098 dotted w=1
text y=133.377 'c-back'
line y=139.186 x1=26.473 x2=85.124 dotted w=1
text y=133.377 'b-back'
```

### T38. A found message `[->` with `++`, answered by `return`

```
@startuml
[-> A ++ : found
A -> B ++ : call
return inner
return outer
@enduml
```

`oracle.sh svg` -- exit 0

```
box A x=55.4 y1=72.7739 y2=167.9 fill=#FFFFFF
box B x=121.5231 y1=104.4799 y2=136.2 fill=#FFFFFF
line y=72.7739 x1=0 x2=49.4 solid w=1
text y=66.9649 'found'
line y=104.4799 x1=65.4 x2=115.5231 solid w=1
text y=98.6709 'call'
line y=136.186 x1=70.4 x2=125.5231 dotted w=1
text y=130.377 'inner'
line y=167.892 x1=5 x2=59.4 dotted w=1
text y=162.083 'outer'
```

### T40. Keywords are case-insensitive, a colour may touch the name, and `activate` of a new name creates the participant

```
@startuml
A -> B : one
ACTIVATE B#red
B -> A : two
DEACTIVATE "B"
activate C
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=63.249 y1=72.7739 y2=104.5 fill=#FF0000
box C x=96.223 y1=104.4799 y2=113.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=57.249 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=21.473 x2=67.249 solid w=1
text y=98.6709 'two'
```

### T41. `autoactivate` acts only on a normal or async head

```
@startuml
autoactivate on
A -> B : sync
B ->> C : async
C ->x D : lost
C -\ D : half
B -> B : self
A -> E -- : explicit
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=62.604 y1=72.7739 y2=253.3 fill=#FFFFFF
box B x=67.604 y1=207.598 y2=253.3 fill=#FFFFFF
box C x=132.604 y1=104.4799 y2=253.3 fill=#FFFFFF
box D x=184.757 y1=167.892 y2=253.3 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=56.604 solid w=1
text y=66.9649 'sync'
diag (130.604,104.4799)-(120.604,100.4799) w=1
diag (130.604,104.4799)-(120.604,108.4799) w=1
line y=104.4799 x1=72.604 x2=131.604 solid w=1
text y=98.6709 'async'
diag (171.757,131.186)-(181.757,141.186) w=2
diag (171.757,141.186)-(181.757,131.186) w=2
line y=136.186 x1=142.604 x2=176.757 solid w=1
text y=130.377 'lost'
line y=167.892 x1=142.604 x2=183.757 solid w=1
text y=162.083 'half'
line y=194.598 x1=72.604 x2=119.604 solid w=1
diag (119.604,194.598)-(119.604,207.598) w=1
line y=207.598 x1=78.604 x2=119.604 solid w=1
text y=188.789 'self'
line y=244.304 x1=16.473 x2=216.759 solid w=1
text y=238.495 'explicit'
```

### T42. Nesting depth becomes a right shift of half a box width per level

```
@startuml
A -> B ++ : one
B -> B ++ : two
B -> B ++ : three
B -> A : out
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=61.065 y1=72.7739 y2=202.9 fill=#FFFFFF
box B x=66.065 y1=112.4799 y2=202.9 fill=#FFFFFF
box B x=71.065 y1=157.186 y2=202.9 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=55.065 solid w=1
text y=66.9649 'one'
line y=99.4799 x1=71.065 x2=118.065 solid w=1
diag (118.065,99.4799)-(118.065,112.4799) w=1
line y=112.4799 x1=77.065 x2=118.065 solid w=1
text y=93.6709 'two'
line y=144.186 x1=76.065 x2=123.065 solid w=1
diag (123.065,144.186)-(123.065,157.186) w=1
line y=157.186 x1=82.065 x2=123.065 solid w=1
text y=138.377 'three'
line y=193.892 x1=21.473 x2=70.065 solid w=1
text y=188.083 'out'
```

### T43. Two `activate`s before any message nest from the top of the lifeline

```
@startuml
activate A #gold
activate A
A -> B : first
deactivate A
deactivate A
@enduml
```

`oracle.sh svg` -- exit 0

```
box A x=11.473 y1=49.0679 y2=72.77 fill=#FFD700
box A x=16.473 y1=49.0679 y2=72.77 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=68.588 solid w=1
text y=66.9649 'first'
```

### T44. `destroy` of an active participant after a message from it

```
@startuml
A -> B ++ : one
B -> A : two
destroy B
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=63.249 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=57.249 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=21.473 x2=67.249 solid w=1
text y=98.6709 'two'
diag (59.249,95.4799)-(77.249,113.4799) w=2
diag (59.249,113.4799)-(77.249,95.4799) w=2
```

### T45. Two `++` on one message

```
@startuml
A -> B ++ ++ : twice
@enduml
```

`oracle.sh utxt` -- exit 0

```
┌─┐  ┌───────────────┐
│A│  │B ++ ++ : twice│
├─┤--├───────────────┤
└─┘  └───────────────┘
```

### T47. `++` on a leftward arrow activates the receiver, which is the left-hand name; `**` then `!!` on one participant

```
@startuml
A -> B ++ #gold : one
A -> C ** : make
A -> C !! : kill
A <- D ++ : leftward
@enduml
```

`oracle.sh svg` -- exit 0

```
box A x=11.473 y1=180.2539 y2=189.3 fill=#FFFFFF
box B x=58.704 y1=72.7739 y2=189.3 fill=#FFD700
line y=72.7739 x1=16.473 x2=52.704 solid w=1
text y=66.9649 'one'
line y=104.4799 x1=16.473 x2=79.254 solid w=1
text y=98.6709 'make'
line y=148.5479 x1=16.473 x2=90.678 solid w=1
text y=142.7389 'kill'
diag (87.678,139.5479)-(105.678,157.5479) w=2
diag (87.678,157.5479)-(105.678,139.5479) w=2
line y=180.2539 x1=26.473 x2=129.2119 solid w=1
text y=174.4449 'leftward'
```

### T49. `return` whose last candidate is a group `end`

```
@startuml
alt x
  A -> B : in
end
return
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
4
Nowhere to return to. (Assumed diagram type: sequence)
```

### T50. `return` whose last candidate is a found message

```
@startuml
[-> A : found
return
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
2
Nowhere to return to. (Assumed diagram type: sequence)
```

### T51. A note between a message and `activate` does not change what the activation attaches to

```
@startuml
A -> B : one
note right: n
activate B
B -> A : two
deactivate B
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=63.249 y1=75.7739 y2=110.5 fill=#FFFFFF
line y=75.7739 x1=16.473 x2=57.249 solid w=1
text y=69.9649 'one'
line y=110.4799 x1=21.473 x2=67.249 solid w=1
text y=104.6709 'two'
```

### T52. Under `autoactivate`, a written dotted reply pops the stack, so a later `return` finds it empty

```
@startuml
autoactivate on
A -> B : call
B --> A : back
return extra
@enduml
```

`oracle.sh svg` -- exit 0

```
box B x=68.943 y1=72.7739 y2=104.5 fill=#FFFFFF
line y=72.7739 x1=16.473 x2=62.943 solid w=1
text y=66.9649 'call'
line y=104.4799 x1=21.473 x2=72.943 dotted w=1
text y=98.6709 'back'
line y=136.186 x1=16.473 x2=67.943 dotted w=1
text y=130.377 'extra'
```

### T53. A hyphen in an `activate` target

```
@startuml
A -> B : x
activate B-C
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T54. Bare `deactivate` with nothing on the stack

```
@startuml
A -> B : one
deactivate
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
2
Nothing to deactivate. (Assumed diagram type: sequence)
```

### T55. `deactivate B` straight after a group `end`, then `return` (oracle 1.2026.3)

```
@startuml
A -> B ++ : one
alt x
A -> C : two
end
deactivate B
return r
@enduml
```

`oracle.sh svg` -- exit 200

```
ERROR
6
Nowhere to return to. (Assumed diagram type: sequence)
```

### T56. `activate B` straight after a `return` that deactivated B

```
@startuml
A -> B ++ : call
return done
activate B
@enduml
```

`oracle.sh utxt` -- exit 200

```
ERROR
3
Activate/Deactivate already done on B (Assumed diagram type: sequence)
```

### T18z. Create under `!pragma teoz true`

```
@startuml
!pragma teoz true
A -> B: one
create C
B -> C: new
C -> A: hi
@enduml
```

`oracle.sh svg` -- exit 0

```
lifeline x=21.473 y1=44.0679 y2=159.5479
lifeline x=68.704 y1=44.0679 y2=159.5479
lifeline x=129.712 y1=83.7739 y2=159.5479
head x=10 y=10
head x=57.154 y=10
head x=10 y=159.5479
head x=57.154 y=159.5479
head x=118.288 y=159.5479
line y=75.7739 x1=21.473 x2=62.704 solid w=1
text y=69.9649 'one'
head x=118.288 y=83.7739
line y=107.4799 x1=68.704 x2=112.288 solid w=1
text y=101.6709 'new'
line y=141.5479 x1=26.473 x2=128.712 solid w=1
text y=135.7389 'hi'
```

### T22z. Destroy under `!pragma teoz true`

```
@startuml
!pragma teoz true
A -> B: one
destroy B
A -> A: after
@enduml
```

`oracle.sh svg` -- exit 0

```
lifeline x=21.473 y1=44.0679 y2=138.4799
lifeline x=71.473 y1=44.0679 y2=138.4799
diag (62.473,66.7739)-(80.473,84.7739) w=2
diag (62.473,84.7739)-(80.473,66.7739) w=2
head x=10 y=10
head x=59.923 y=10
head x=10 y=138.4799
head x=59.923 y=138.4799
line y=75.7739 x1=21.473 x2=65.473 solid w=1
text y=69.9649 'one'
line y=107.4799 x1=21.473 x2=63.473 solid w=1
diag (63.473,107.4799)-(63.473,120.4799) w=1
line y=120.4799 x1=22.473 x2=63.473 solid w=1
text y=101.6709 'after'
```

### T57. `--++` closes the sender before it opens the receiver, so a bare `deactivate` after it finds the receiver

Added 2026-10-04 by lane-puml-fold04, after burl-ff's fuzz probe found
burl's old refusal pass applied the two halves the other way round. Run
directly on the nix binary,
`/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml
-tutxt -pipe` and `-tsvg -pipe`, not through `oracle.sh`; each exit code
was read straight off the command, with no pipeline after it.

```
@startuml
A -> B --++ : m
deactivate
@enduml
```

utxt -- exit 0. svg -- exit 0: `box B x=47.628 y1=72.7739 y2=81.7739`,
so B's bar opens and closes at the message.

The same source with `++--` (open first, then close) -- utxt exit 200:

```
ERROR
2
Nothing to deactivate. (Assumed diagram type: sequence)
```

`++--` opens B's bar, pushing the message, and then closes A's, which
pops it (fold step 5 pops whatever is on top), so the bare `deactivate`
finds the stack empty. `--++` pops first, against an empty stack, and
then pushes. Two orders, two verdicts. This is the transcript behind
*What the message shorthands do*'s order rule (T27 draws the order, but
on two different participants, where no verdict depends on it).

### T58. `--++`, then a divider, a gap, `B--` and `return`

Run directly on the nix binary, as T57 was.

```
@startuml
A -> B --++ : m
== d ==
|||
B--
return ok
@enduml
```

utxt -- exit 0. svg -- exit 0: `box B x=55.28 y1=72.7739 y2=184.1859`,
the reply `line y=175.186 x1=21.473 x2=54.28 dashed`. The oracle
accepts it, and that verdict is what this transcript pins.

How the fold reads it at 87fe16c (derived from the fold steps, not
measured): `--++` pops the empty stack, then pushes message 1, so B's
ACTIVATE is attached to message 1. `B--` straight after the divider has
the divider as its anchor, which involves nobody, so the event is
detached (fold step 4). It touches no stack, and the depth fold pairs it
with B's ACTIVATE (depth step 3), **so it is the detached `B--` that
closes B's bar, at its own place in the stream**. `return` still finds
message 1 on top of the stack, so it answers message 1, and its reply's
DEACTIVATE of B meets level 0 and closes nothing (depth step 3, a
closing event at level 0). The other order, `++--`, would push and then
pop at message 1, leaving `return` an empty stack and the divider as
the last anchor: `Nowhere to return to.`

**Puma, the engine this transcript was read on, does not draw that
reading; Teoz in the same binary does.** The bar above runs to y=184.19,
the reply's row plus 9. Under `!pragma teoz true` the same source ends
B's bar at y=154.48, at the detached `B--`'s place and before the reply
(T58z). The `|||` gap is not the variable, and neither is the divider.
burl-ff's 17-variant matrix (2026-10-04, oracle 1.2026.3, run directly)
isolated `--++` under Puma: Puma does not close a bar that `--++` opened
when a later deactivate attaches to that same message. With `++` in
place of `--++`, the same source's bar ends at y=102.77, at message 1,
the [208af3a] reading (no divider anchor, so `B--` attaches to message
1). Without the divider and the gap (`A -> B --++ : m` / `B--` /
`A -> B : x`), the bar again runs to the last message plus 9, and with
`++` it ends at message 1. Teoz agrees with the fold on every variant,
and so does T35 under Teoz (T35z). This spec models Teoz (plan 193,
decision A), so the Puma behaviour is recorded here and not followed.

### T59. A `return` with nothing on the stack closes no bar, even one an initial `activate` opened

Run directly on the nix binary, as T57 was.

```
@startuml
activate B
A -> B : m
return
A -> B : later
@enduml
```

utxt -- exit 0. svg -- exit 0:

```
line y=72.7739 x1=26.55 x2=72.591 solid
line y=86.7739 x1=21.55 x2=67.591 dashed
line y=118.4799 x1=26.55 x2=72.591 solid
box B x=11.55 y1=49.0679 y2=127.4799
```

`activate B` before any message raises an initial activation and pushes
nothing (fold step 3), so `return` finds the stack empty, answers
message 1 and closes nothing (RETURN step 2). The bar runs from the top
of the lifeline past the reply (y=86.77) to `later` (y=118.48 + 9), its
end of diagram. **Without the fourth line the picture cannot tell the
two readings apart**: the same source minus `later` gives
`box B y1=49.0679 y2=95.7739`, which is the reply's row plus 9. That is
where a bar closed at the reply would end, and also where an unclosed
bar ends when the reply is the last message (T2: an unclosed bar ends at
the last message plus 9). The same source under `!pragma teoz true`
exits 0 too. Its bars are drawn differently, and they were not read here.


### T58z. T58 under `!pragma teoz true`

Run directly on the nix binary,
`/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml
-tsvg -pipe`, not through `oracle.sh`. burl-ff's matrix measured the
same numbers independently.

```
@startuml
!pragma teoz true
A -> B --++ : m
== d ==
|||
B--
return ok
@enduml
```

svg -- exit 0:

```
box B x=57.628 y1=75.7739 y2=154.4799
line y=75.7739 x1=21.473 x2=51.628 solid
line y=105.6269 x1=10 x2=74.178 solid
line y=108.6269 x1=10 x2=74.178 solid
line y=178.186 x1=26.473 x2=61.628 dashed
```

B's bar ends at y=154.48, after the divider (y=105.63-108.63) and the
gap, and before the reply (y=178.19): at the detached `B--`'s place, as
the fold's depth step 3 says. Compare T58's Puma picture, where it runs
past the reply.

### T35z. T35 under `!pragma teoz true`

Run directly on the nix binary, as T58z was.

```
@startuml
!pragma teoz true
A -> B ++ : call
== phase ==
deactivate B
A -> B : again
@enduml
```

svg -- exit 0:

```
box B x=74.442 y1=75.7739 y2=129.4799
line y=75.7739 x1=21.473 x2=68.442 solid
line y=105.6269 x1=10 x2=90.992 solid
line y=108.6269 x1=10 x2=90.992 solid
line y=153.186 x1=21.473 x2=73.442 solid
```

B's bar ends at y=129.48, below the divider and above `again`
(y=153.19): at the detached `deactivate`'s own place. Puma (T35) ends it
at message 1, above the divider, because at 208af3a a divider is no
anchor. This is the Teoz picture of the 87fe16c divider-anchor rule,
from the 1.2026.3 binary. It is not yet asserted by a scenario, and
plan 193's open T33/T55 probe of 87fe16c itself still decides it.

### T60. `deactivate` of a participant never activated: before anything, after a message, after `end`, after a divider (oracle 1.2026.3)

Probed by burl-ff (support seat) and re-run by lane-puml-flips on
2026-10-04, `oracle.sh utxt` on the 1.2026.3 binary. Each source is
`participant A` / `participant B`, then the line(s) shown, then
`deactivate A`:

| between the declarations and `deactivate A` | oracle | burl (`PlantUML.parse`) |
|---|---|---|
| `note over A : n` (nothing to anchor to) | exit 200, `You cannot deactivate here` | not renderable: `Unsupported "deactivate"` on line 5 |
| `A -> B : m` | exit 0 | renderable |
| `alt x` / `end` | exit 0 | renderable |
| `== d ==` | exit 200, `You cannot deactivate here` | renderable -- row B13 |

A message or a group `end` before it makes the `deactivate` acceptable
to both. A divider does so for burl, which follows `87fe16c`'s fold (a
divider is an anchor), and not for the 1.2026.3 binary (built from
`208af3a`, where it is not). Not measured against 1.2026.8.


### T61. An activation's colours must be ones the oracle knows

Measured 2026-10-05 by lane-puml-h23 with the 1.2026.3 / 208af3a binary
run directly (`$PLANTUML -tutxt -pipe`, and `-syntax -pipe` for the
last column), not through `oracle.sh`. Every source is this frame with
the line in the first column as its line 4 (four lines, because a
three-line source is always `Syntax Error?`):

```
@startuml
participant A
A -> A : m
<line 4>
@enduml
```

`ERROR` / `3` is the error's position counted from `@startuml` as 0:
line 4 (09, S3).

| line 4 | exit | `-syntax` |
|---|---|---|
| `activate A #yllow` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `activate A #12345Z` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `activate A #red #yllow` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `deactivate A #yllow` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `destroy A #yllow` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `A ++ #yllow` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `create C #yllow` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `activate A #yellow` | 0 | `SEQUENCE` / `(1 participants)` |
| `activate A #YELLOW` | 0 | `SEQUENCE` / `(1 participants)` |
| `activate A #123456` | 0 | `SEQUENCE` / `(1 participants)` |

Both colours of `activate A #back #line` are looked up: the border's
`#yllow` fails the line as the background's does. 09's T79 is the same
refusal with `#notacolour`.

### T62. A `return`'s colour must be one the oracle knows

Measured as T61, same frame.

| line 4 | exit | `-syntax` |
|---|---|---|
| `return #yllow r` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `return #red r` | 0 | `SEQUENCE` / `(1 participants)` |

### T63. An `activate` after a detached `deactivate` or `destroy`: 1.2026.3 refuses it, 1.2026.8 does not

Repros from burl-44 (text art, 2026-10-05), measured 2026-10-05 by
lane-puml-parse2 with both binaries run directly (`-syntax`): the nix
1.2026.3 / 208af3a and the 1.2026.8 / 149874a release jar. `ERROR` / `N`
counts from `@startuml` as 0 (09, S3).

```
r1: A -> B ++ : m ⏎ deactivate B ⏎ activate B
r2: A -> B : m ⏎ destroy B ⏎ activate B
r3: activate A ⏎ A -> A --++ : m
r4: X1 ->x X1 : z ⏎ Bo -> X1 : z ⏎ Bo ->x Bo ++-- ⏎ Bo ->x Dave : x ⏎ deactivate Cat ⏎ activate Cat ⏎ Cat --> Cat : ok
r5: A -> A : ok ⏎ A --> X1 !! ⏎ X1 --> X1 ++ : a longer label here ⏎ activate Cat ⏎ X1 --> Cat : do it ⏎ deactivate A ⏎ activate A
r6: Bo ->x Q : a longer label here ⏎ Bo <- Q --++ : z ⏎ activate X1 ⏎ destroy X1 ⏎ activate X1 ⏎ Q ->x Q !! : a longer label here ⏎ X1 <- Q ++ ⏎ X1 --> Q : a longer label here ⏎ note right : n
```

| | 1.2026.3 | 1.2026.8 |
|---|---|---|
| r1 | `ERROR` / `3` / `Activate/Deactivate already done on B` | the same |
| r2 | `ERROR` / `3` / `Activate/Deactivate already done on B` | the same |
| r3 | `SEQUENCE` / `(1 participants)` | the same |
| r4 | `ERROR` / `6` / `Activate/Deactivate already done on Cat` | `SEQUENCE` / `(4 participants)` |
| r5 | `ERROR` / `7` / `Activate/Deactivate already done on A` | `SEQUENCE` / `(3 participants)` |
| r6 | `ERROR` / `5` / `Activate/Deactivate already done on X1` | `SEQUENCE` / `(3 participants)` |

In r4-r6 the `deactivate` or `destroy` and the `activate` name a
participant the last message does not involve. At 208af3a the event
still attaches to that message (LIFE step 4 does not exist), so the
second one is "already done"; from 87fe16c, and in 1.2026.8, it is
detached and attaches to nothing, so nothing is done twice. r3's
`--++` is accepted by both: the `++` route never reaches the check.

## Where burl differs

The first table is `CONFORMANCE.md`'s *Lifelines* section, together with its two
rows on the activation shorthands from *Messages*, reconciled against the transcripts.

| `CONFORMANCE.md` row | This shard | Reconciled |
|---|---|---|
| `++` and `--` after the target activate and deactivate | Read off the message, label unaffected | The token is written after the target. `++` acts on the **receiver** and `--` on the **sender** (T26). The flags are right, and a renderer must not read `#deactivates?` as "the target". `CONFORMANCE.md`'s row now says so. |
| `**` creates and `!!` destroys, in the same slot | Read into `#creates?` / `#destroys?` | Confirmed: T20 draws the same as T18, and T23 the same as T22. |
| `activate` / `deactivate` / `destroy` name a participant | `Lifeline::Action` | Confirmed (T1), with the G1/G2 caveats below. |
| `activate X #colour` tints the activation bar | Read, recorded, not acted on | Confirmed (T17). A second colour is the bar's border, and burl misreads that form (row B4). |
| `return` is a dotted reply that also deactivates | Its own element, resolved against the stack by a renderer | Confirmed. It deactivates only when the stack is non-empty (T5), and which message it answers is fold step RETURN.1 (T3, T12). |
| `create X` before a message draws the participant at that point | `Lifeline::Action::Create` | Confirmed (T18): the head is at the creating message's row. The message must be *to* X (T19). |
| Activation nests, and an unbalanced `deactivate` is an error | Nothing checks the balance | **Half wrong.** Nesting is confirmed (T2, T28, T42). An unbalanced `deactivate` is an error only before the first message (T8). After one it is accepted and draws nothing (T4). Split into two rows in `CONFORMANCE.md`, and the parser now refuses the T8 case (B12). |

Where the parser disagreed with the oracle, and what became of each row.
None of B1 to B12 or B14 was a deliberate departure; B13 is, and says why. Rows B1 to B9, B12 and B14 were fixed
in the commit named in the status column; B10 and B11 are area 03's to
fix, because both live in `Parser::MESSAGE` and `Message`
(`src/plantuml/arrows.cr`).

| # | Source | The oracle | burl's parser, before | Transcript | Status |
|---|---|---|---|---|---|
| B1 | `autoactivate on` / `off` | A mode switch | `Unsupported "autoactivate"`, reason `OutOfScope`, "not a line of the sequence grammar". The diagram is not renderable | T13, T14 | FIXED (44fb5e9f): an `Autoactivate` element with `#on?`; any other `autoactivate` line is a syntax error |
| B2 | `B++` / `B--` on their own line | `activate B` / `deactivate B` | `Unsupported "B++"` (`OutOfScope`) | T15 | FIXED (44fb5e9f): a `Lifeline` Activate / Deactivate, with an optional `#colour` |
| B3 | bare `deactivate` | Deactivates the top of the stack's receiver | `Unsupported "deactivate"` (`OutOfScope`) | T16 | FIXED (44fb5e9f): a `BareDeactivate` element; with nothing on the stack it is refused (T54, B12) |
| B4 | `activate B #DarkSalmon #blue` | B, background DarkSalmon, border blue | Target `"B #DarkSalmon"` and colour `#blue`, which adds a phantom participant `B #DarkSalmon` | T17 | FIXED (44fb5e9f): target `B`, `#color` `#DarkSalmon`, `#line_color` `#blue` |
| B5 | `ACTIVATE B#red` | B, colour red (G1 needs no space before the colour) | Target `"B#red"` and no colour, which adds a phantom participant | T40 | FIXED (44fb5e9f) |
| B6 | `return #red failed` | Colour `#red`, label `failed` | `Return#label` is `"#red failed"` | T36 | FIXED (44fb5e9f): `Return#color` `#red`, label `failed`. `return #red` alone is the label `#red`, as the oracle draws it (G6 needs a space after the colour) |
| B7 | `& return b-back` | A parallel return | `Unsupported "&"` (`OutOfScope`) | T37 | FIXED (44fb5e9f): a `Return` with `#parallel?` |
| B8 | `create participant C` | Declares C and raises a CREATE | `Lifeline::Action::Create` with target `"participant C"`, which adds a phantom participant | T21 | FIXED (44fb5e9f): a `Lifeline` Create of `C` whose `#declaration` is the declared participant. The same fix is 02's D11 and D12: on a participant that already exists, the declaration path creates nothing and the line stays a `ParticipantDecl`. `create  actor C`, two spaces, is refused (probed: exit 200) |
| B9 | `activate B-C` | Syntax error (a hyphen is not a `name_char`) | `Lifeline` with target `"B-C"`, renderable | T53 | FIXED (44fb5e9f): `Unsupported "activate"`, `OutOfScope`, no participant |
| B10 | `A -> B ++ ++ : twice` | Not a sequence message; the oracle draws a class diagram | One `Message`, `#activates?` true, renderable | T45 | DEFECT (open): area 03's D16, in `Parser::MESSAGE`'s `act` group (`arrows.cr`). The scenario is `@defect` |
| B11 | `A -> B ++ #gold : x` | `#gold` colours B's bar | `Message` has no field for it, so the colour is dropped. This is consistent with CONFORMANCE's "Colour, anywhere" row | T17, T47 | DEFECT (open): the field belongs on `Message` (`arrows.cr`, area 03; its D15 is the same colour without an activation). `Message` also does not tell `++--` from `--++`, which the depth fold will need |
| B12 | The refusals in *What is refused* | Exit 200 | All parse as renderable. They are the renderer's to refuse, and the feature asserts them as `@renderer` | T7, T8, T19, T29, T30, T54, T56 | FIXED (44fb5e9f): the refused element becomes `Unsupported` (`OutOfScope`, the oracle's message in `#detail`), the pass stopping at the first. It follows `87fe16c`'s fold, so T55 is accepted where 1.2026.3 refuses it (*Open questions* 1). Two edges were probed rather than read: `**` straight after `...` is accepted, and `A -> A --++` is accepted, so the "already done" refusal is for lifeline commands only |
| B13 | `deactivate A` straight after `== d ==`, with no message before it | Exit 200, `You cannot deactivate here` (1.2026.3) | Renderable | T60 | DIFFERS, deliberately (recorded 2026-10-04, plan 193): burl follows the `87fe16c` sources, where a divider anchors the event; 1.2026.3 refuses with `You cannot deactivate here`; unmeasured against 1.2026.8. *Open questions* 1 settles it with T33 and T55. Asserted by `spec/lifelines_spec.cr`'s "follows 87fe16c, not the 1.2026.3 oracle, on a deactivate straight after a divider with no message before it (T60)" |
| B14 | `activate A #yllow`, `activate A #red #12345Z`, `deactivate`/`destroy A #yllow`, `A ++ #yllow`, `return #yllow r` | Exit 200, `No such color` (both colours of `activate` are looked up) | Renderable, the colour recorded verbatim | T61, T62 (09 T79) | FIXED (lane-puml-h23, 2026-10-05): each colour goes through `Parser#no_such_colour?`, area 02's colour table, and the line is refused as `Unsupported "<the colour>"`, OutOfScope. `create C #yllow` was already refused, by the participant declaration it is (02). 09's `@differs` scenario for T79 now asserts the refusal |
| B15 | An `activate` after a `deactivate` or `destroy` of a participant the last message does not involve (T63 r4-r6) | 1.2026.3: exit 200, `Activate/Deactivate already done on X`; 1.2026.8: drawn | Renderable | T63 | DIFFERS from 1.2026.3, deliberately (coordinator, 2026-10-05, under plan 193's decision C, "either for grammar"): the parse follows 1.2026.8 and `87fe16c`, where such an event is detached (LIFE step 4), as `ActivationFold` implements on purpose. The text art reproduces 1.2026.3's classic engine (plan 318, decision K), so it refuses r4-r6 by name itself, as its rule rather than an interim. Asserted by `spec/lifelines_spec.cr`'s "follows 1.2026.8, not 1.2026.3, on an activate after a detached deactivate or destroy (T63)" |

The old parser gave B1 to B3 and B7 the reason `OutOfScope` and the text
"not a line of the sequence grammar", which was the `else` branch of
`dispatch` speaking, and untrue of them: they are in the grammar, and are
now parsed.

One reading that disagrees with the Grammar above, found while fixing:
`returnfoo` is **accepted** by the 1.2026.3 oracle, as a return labelled
`foo` (G6 says the first-token filter keeps it out; that is true at
`87fe16c` at most). burl still refuses it, which is the safe direction.

## Open questions

1. **Which commit's fold does burl implement?** `87fe16c` detaches a
   life event whose anchor does not involve its participant (fold step 4). The
   1.2026.3 oracle does not. The answers diverge on T25, T33, T35, T40 and T55. This
   spec writes the fold as `87fe16c` and tags the diverging scenarios
   `@unmeasured`. *Settled by* running a binary built from `87fe16c`, or
   from any release after the `Divider.java` change for issue #2729, on
   T33 and T55.
2. **Does a destroyed participant keep its lifeline and footbox?** 1.2026.3
   keeps both under both layouts (T22, T22z). `87fe16c` Teoz cuts the line
   (`LivingSpace.java:151-165`). *Settled by* the same newer binary on T22.
3. **Does a created participant get a footbox?** 1.2026.3 draws one (T18,
   T18z). `LivingSpace.java:194-196 @ 87fe16c` and `LivingSpace.java:156 @ 208af3a` both
   return early for `create && BOTTOM`, yet T18z drew a tail anyway, so
   that line is not the whole story. *Settled by* finding the other tail
   path in `teoz/PlayingSpace` or by reading a newer binary's T18z.
4. **Where does a detached bar start in Puma?** At y = 0 (T32). This spec
   follows Teoz (T32z), because the named commit has no Puma. Worth a
   `08-layout.md` note, and nothing more to settle unless burl decides to
   match Puma pixel for pixel.
5. **`return` as the only line** gives `Syntax Error?` (T6) and not
   `Nowhere to return to.` (T7). The difference is `participant A`, which suggests
   an empty diagram is refused before the command's own error surfaces.
   This belongs in `09-errors-and-refusal.md`.
