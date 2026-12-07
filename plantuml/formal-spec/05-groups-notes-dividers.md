# 05. Groups, notes, dividers, delays, gaps, references

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08
16:11:48 UTC]` (the line `oracle.sh version` printed), binary
`/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml`.

**Three versions are in play, and they are not the same program.**

- `CONFORMANCE.md`'s Oracle row is **1.2026.8**. None of its rows were
  re-measured under that binary for this document.
- The binary every transcript below ran under is **1.2026.3** (except T27,
  re-recorded on 1.2026.8 on 2026-10-15 for plan 318's version switch), which is
  *older* than the source commit.
- The source at `87fe16c0` renders every sequence diagram with the teoz
  engine: the puma branch is commented out
  (`SequenceDiagram.java:311-314 @ 87fe16c0`). 1.2026.3 still defaults
  to the older engine unless `!pragma teoz true` is set, and **the two
  engines disagree on unclosed groups and on `par2`** (T2, T3, T18, T20).
  Where they disagree, this document cites both and says which one the
  spec adopts.

**What each backend draws, measured under 1.2026.3.** `CONFORMANCE.md`
says the ASCII backend cannot draw notes, dividers, delays or `ref`
frames. Under 1.2026.3 that is false. `utxt` draws notes (T40), dividers
(T68), delays with their labels (T74), `ref` frames (T29) and group
frames (T1). What `utxt` cannot show:

- the note shapes: `hnote` and `rnote` both come out as a plain box, and
  only `svg` separates hexagon, rectangle and folded corner (T43);
- overlapping notes: `utxt` prints the last one over the first, while
  `svg` shows both at the same row (T67, T60);
- the `&` parallel group: `utxt` drops the second group's frame, and
  `svg` draws it (T27);
- the gap sizes: `utxt` rows do not measure pixels, and `svg` y
  positions do (T80-T82);
- the later pages: `utxt -pipe` prints every page with a rule between
  them. `svg -pipe` prints page 1 only, and `-pipeimageindex N`
  prints page N+1 (T86).

`svg` has a gap of its own. It drew **no text for a delay label**
(T74: `five minutes later` is in the `utxt` and absent from the `svg`)
and **no text for a `newpage` title** (T86). Both are recorded as
measured. Neither is explained.

## Grammar

Notation: `ws` is `[%s]`, which `Pattern2` expands to `\s` or U+00A0
(`Pattern2.java:57 @ 87fe16c0`). `ws*` is zero or more of them. `name`
is `[%pLN_.@]+`, a Unicode letter or digit, `_`, `.` or `@`
(`Pattern2.java:56`). `qname` is `name | quote [^quote]+ quote`, where
`quote` is `"`, U+201C or U+201D (`Pattern2.java:59`). `colour` is
`#\w+[-\\|/]?\w+` (`ColorParser.java:43 @ 87fe16c0`), so it needs at
least two word characters.

**R0. Every rule is case-insensitive.** Every pattern is compiled with
`Pattern.CASE_INSENSITIVE` (`Pattern2.java:114 @ 87fe16c0`). Measured:
`ALT`, `ELSE`, `End` (T10), `NOTE LEFT OF`, `Note Over` (T62) and
`NewPage` (T91) are all accepted.

**R1. A line is matched after its surrounding whitespace is removed.**
Indented group lines draw the same frame as unindented ones (T16).
Every rule is anchored at both ends (`RegexLeaf.java:50-51 @ 87fe16c0`:
`^` and `$`).

**R2. Commands are tried in registration order.**
The order is `SequenceDiagramFactory.java:116-145 @ 87fe16c0`:

1. the one-line participant note, then the one-line over-two note,
   then the one-line `across` note;
2. then `box`, `end box` and grouping;
3. then the one-line arrow note;
4. then the four multi-line note forms;
5. then `newpage`, `ignore newpage`, `autonewpage`, the divider, the gap
   and the two `ref` forms;
6. then `autonumber`, and the delay near the end.

The order matters in two places. `end box` is claimed before grouping
can read it as `end` + comment. A multi-line note or ref consumes its
own closer, so an `end note` that closes a note never reaches grouping.

### Groups

```
group-line  = [ "&" ws* ] keyword colours [ ws+ comment ]     ; CommandGrouping.java:70-80
keyword     = "opt" | "alt" | "loop" | "par" | "par2" | "break"
            | "critical" | "else" | "end" | "also" | "group"
            | "partition"                                     ; :73
colours     = [ colour1 ] [ ws+ "#" \w+ ]                      ; :74
colour1     = "#" \w+    -- only directly after the keyword, and never
                            after else / also / end (negative lookbehind)
comment     = .*?        -- the rest of the line               ; :78
```

- **G1. The keyword must be followed by whitespace, a colour or the end
  of the line.** `loop1000` matches nothing and is a syntax error (T11).
  The comment is behind `ws+` (`:77`) and the regex is anchored (`:79`).
- **G2. `par2` is a keyword of its own.** The alternation lists `par`
  first. `par2 P2` still matches `par2`, because `par` followed by `2`
  cannot reach `$` and the regex backtracks (T1, T2).
- **G3. Two colours are available.** The first colour is written with no
  space after the keyword (`alt#gold`). It is the header background
  (`CommandGrouping.java:119-123`). The second colour follows whitespace
  (`alt #pink`, `alt#gold #lightblue`). It is the body background
  (`:125-127`). **Neither colour is part of the label** (T9).
- **G4. `end` takes a comment like any other keyword.** So `end`,
  `end group`, `end alt`, `end note` and `end whatever words` are all
  one rule, the END of `GroupingType` (T12, T94).
  `GroupingType.getType` classifies only on the keyword
  (`GroupingType.java:43-67 @ 87fe16c0`).
- **G5. `else` and `also` are the same rule, the ELSE**
  (`GroupingType.java:58-60`, T4). `and` is not a keyword: `and`
  followed by a message is a syntax error on the `and` line (T25).
- **G6. `partition` opens a group, of type START_PARTITION**
  (`GroupingType.java:55-56`, T26). Only its style query differs from
  the other groups (`Grouping.java:62-70 @ 87fe16c0`).
- **G7. A leading `&` marks the group parallel** (`CommandGrouping.java:72`,
  `:157`, `GroupingStart.java:108-110`). See the group fold, step 7.
- **G8. Only `group` has a second label.** The comment of a `group` is
  split by `^(.*\[\[.*\]\].*?|.*?)\[(.*)\]$`
  (`CommandGrouping.java:82-83`, applied at `:146-155`). The part
  before the last `[...]` becomes the header, and the bracket's content
  becomes the label. On any other keyword the brackets stay in the label
  (T6: `alt label [bracket on alt]` draws `label [bracket on alt]`).
- **G9. A bare `group` is labelled `group`** (`CommandGrouping.java:147-148`,
  T7). No other keyword supplies a default label.

### References

```
ref-line    = "ref" [ colour ] ws+ "over" ws+ parts ws* [ url ] ws* ":" ws* text
                                          ; CommandReferenceOverSeveral.java:71-86
ref-block   = "ref" [ colour ] ws+ "over" ws+ parts ws* [ url ] ws* [ "#" \w+ ]
              line*
              ref-end                     ; CommandReferenceMultilinesOverSeveral.java:67-84
ref-end     = "end" [ ws ] [ "ref" ]      ; :84 -- so `end`, `end ref`, `endref`
parts       = qname { ws* "," ws* qname }
```

- **G10. `over` is mandatory.** `ref A, B : x` is a syntax error (T37).
- **G11. The colour of a `ref` is glued to the keyword**
  (`ref#pink over`, `:75`), as the grammar above shows (T32).
- **G12. A multi-line ref closes on a bare `end` as well as on `end ref`
  and `endref`** (T34, T39). A ref block with no closer is a syntax
  error on its opening line (T38).
- **G13. The one-line form's text may be empty** (`:85` is `(.*)`).
  `ref over A :` draws an empty frame (T36).

### Notes

Four note commands. Each has a one-line form ending in `: text` and a
multi-line form ending in a closer. `style` is `note | hnote | rnote`.
`stereo` is an optional `<<...>>` wrapped in `ws*`
(`StereotypePattern.java:53-58 @ 87fe16c0`).

```
note-on     = [ "&" ws* ] [ "/" ] ws* style stereo
              ( "right" | "left" | "over" ) ws+ [ "of" ws ] qname
              stereo [ colour ] ws* [ url ] ws* ":" ws* text
                                        ; FactorySequenceNoteCommand.java:101-119
note-on-ml  = the same, with "of" ws+, and no ":" text  ; :84-99
note-over2  = [ "&" ws* ] [ "/" ] ws* style stereo "over" ws+ qname ws* "," ws* qname
              stereo [ colour ] ws* [ url ] ws* ":" ws* text
                                        ; FactorySequenceNoteOverSeveralCommand.java:102-124
note-across = [ "/" ] ws* style stereo ( "across" | "accross" ) stereo [ colour ]
              ws* [ url ] ws* ":" ws* text
                                        ; FactorySequenceNoteAcrossCommand.java:96-111
note-arrow  = ws* style stereo ( "right" | "left" | "bottom" | "top" ) stereo
              [ colour ] ws* [ url ] ws* ":" ws* text
                                        ; FactorySequenceNoteOnArrowCommand.java:98-112
note-end    = "end" [ ws ] ( "note" | "hnote" | "rnote" )
                                        ; FactorySequenceNoteCommand.java:125
                                          (the arrow form: "end" [ws] "note", :185)
```

- **G14. A one-line note takes exactly one whitespace character after
  `of`.** The one-line pattern is `of[%s]` (`:110`). The multi-line
  pattern is `of[%s]+` (`:93`). `note left of  A : x` with two spaces
  matches no sequence rule. The oracle then **reclassifies the whole
  diagram as a class diagram and exits 0** (T52,
  `data-diagram-type="CLASS"`).
- **G15. `of` is optional.** `note left A : x` is `note left of A : x`
  (T92).
- **G16. `over` with two participants is its own rule, with exactly two
  names.** `note over A, B, C` is a syntax error (T49), and so is
  `note over : x` with none (T93). The space after the comma is
  optional, and names may be quoted (T64).
- **G17. The participant of a note must be a `qname`.** `[` and `]` are
  not names, so `note left of [` is a syntax error (T54).
- **G18. `accross` matches the rule and is then rejected with
  `Use 'across' instead of 'accross'`**, exit 200
  (`FactorySequenceNoteAcrossCommand.java:227-229`, T51).
- **G19. Any closer closes any note.** `note-end` accepts `note`,
  `hnote` or `rnote` whatever the opener was (T53: an `hnote` closed by
  `end note`, and `endnote` with no space). At most one whitespace
  character may separate `end` from the keyword (`[%s]?`). `end  note`
  with two spaces is not a closer, so the note runs unclosed and the
  diagram is a syntax error on the note's opening line (T98). A note
  with no closer is a syntax error on its opening line (T63).
- **G20. The space before `:` is optional** (T66). Leading `/` and
  `&` come before the style keyword (T56).
- **G25. Nothing separates the keyword from its position word but
  optional whitespace.** `style stereo` is `[hr]?note` followed by
  `ws*` around an optional `<<...>>`, so `noteleft of A : n`,
  `noteover A : n`, `hnoteleft of A : n`, the arrow note `noteleft : n`,
  `noteacross : n` and every block form are notes (T106, T107). The
  whitespace *after* the position word is still `ws+`: `noteleftof A`
  is a syntax error. A line that begins `note` and matches no note form
  is not a note at all: `notebook -> A : x` is a message (T108).
- **G26. Every colour slot of a note, a group line and a `ref` is looked
  up, and an unknown name or malformed hex fails the line** with
  `No such color`, exit 200: a note's colour in every form (T109), both
  colour slots of a group opener and the one of `else` and `end`
  (T110), and the colour glued to `ref` (T111). A name is looked up
  case-insensitively, hex is 3, 6 or 8 digits, and a gradient's two
  halves are each looked up: the table is area 02's. A block note's
  error is reported on its closer.

### Dividers, delays, gaps

```
divider     = "==" ws* label ws* "=="         ; CommandDivider.java:61-68, label = (.*) greedy
delay       = ( "..." | "…" ) [ label ( "..." | "…" ) ]
                                              ; CommandDelay.java:62-66, label = (.*) greedy
gap         = "||" [ digit+ ] "|"+            ; CommandHSpace.java:61-66
```

- **G21. A divider is anything between a leading and a trailing `==`,
  greedily.** Measured on T69:
  - `====` is a divider with an empty label.
  - `== a == b ==` is labelled `a == b`.
  - `===x===` is labelled `=x=`, because the extra `=` belong to the
    label.

  An opening `==` with no closing `==` is a syntax error (T70), and so
  is a single `=` (T71). The spaces are optional: `==tight==` (T68).
- **G22. A delay is three dots, optionally followed by a label that
  itself ends in three dots.** The first `...` is literal. The label
  `(.*)` is greedy and must end in `...` or `…`. Measured:
  - `......` is a delay with an empty label (T78).
  - `...a...b...` is labelled `a...b` (T79).
  - `....` and `...unterminated` match no sequence rule. Each
    **reclassifies the diagram as a description diagram, exit 0**
    (T76, T77).

  The Unicode ellipsis `…` stands for `...` on either side (T75).
- **G23. A gap is `||`, optional digits, then one or more `|`.** So
  `|||`, `||||||`, `||45||` and `||45|` are all gaps (T81, T82).
  Measured on T83 and T84:
  - `||` alone matches nothing. The oracle tries a state diagram, which
    fails, exit 200.
  - `|| 45 ||` is a syntax error.

### Pages

```
newpage       = [ "@" ] "newpage" [ ( ws* ":" ws* | ws+ ) title ]   ; CommandNewpage.java:65-74
title         = .* [%pLN_.] .*        -- must contain a letter, digit, _ or .
ignore-np     = "ignore" ws* "newpage"                              ; CommandIgnoreNewpage.java:60-65
autonewpage   = "autonewpage" ws+ digit+                            ; CommandAutoNewpage.java:60-65
```

- **G24. `newpage`, `@newpage` and `NewPage` are the same command**
  (T85, T90, T91). `newpage Title` and `newpage : Title` both give a
  title (T86).

## Semantics

### Groups

- **S1. A START line appends one group-start event.** It is a
  `GroupStart` in burl and a `GroupingStart` in Java. Its fields are
  the lowercased keyword as the kind (`CommandGrouping.java:143`), the
  comment as the label, and a parent: the innermost group open at that
  point (`SequenceDiagram.java:421-428 @ 87fe16c0`).
- **S2. An ELSE line appends a branch separator to the innermost open
  group.** It is a `GroupElse` in burl and a `GroupingLeaf` of type ELSE
  in Java. It is legal in any group, not only `alt` (T14: `loop ...
  else on failure`). The oracle draws a branch rule across the frame,
  with the label in brackets (T4).
- **S3. An END line appends a closer and closes the innermost open
  group** (`SequenceDiagram.java:441-443`). It is a `GroupEnd` in burl
  and a `GroupingLeaf` of type END in Java.
- **S4. An ELSE or END with no open group is an error.** The message is
  `Cannot create group`, with exit 200 on that line
  (`SequenceDiagram.java:415-416`, `CommandGrouping.java:161-162`).
  Measured four ways: a stray `end` (T21), a stray `else` (T22), an
  `else` after the group closed (T23), and a stray `end ref` (T24).
- **S5. The header is the keyword and the label is the comment.**
  `utxt` uppercases the header (`ALT`, T1). `svg` does not (`alt`,
  T89). For `group`, the header is the text before `[...]` or, with no
  bracket, the comment itself, and the label is the bracket's content:
  - `group G1` draws header `G1` and no label (T1);
  - `group My Title [second label]` draws header `MY TITLE` and label
    `second label` (T5);
  - `group [only bracket]` draws an empty header (T6).
- **S6. A group label is free text.** `loop 1000 times` is the label
  `1000 times`, not a count (T8).
- **S7. An empty group is drawn** as a header with no body (T17).
- **S8. A divider inside a group is still drawn across the whole
  diagram,** through the frame. A delay inside a group stays inside it
  (T15).
- **S9. A diagram with no participants is refused.**
  `SequenceDiagram.isIncomplete` is true when the participant list is
  empty (`SequenceDiagram.java:590-593`). Measured: a diagram holding
  only a divider is a syntax error (T72). A diagram holding only
  `opt`/`end` is reclassified as a class diagram and then fails, exit
  200 (T28).

### The group fold

The fold turns the flat element stream into a tree of groups. Here it
is as an algorithm over burl's elements (`GroupStart`, `GroupElse`,
`GroupEnd` and every other element), with the Java that does the same
work and the transcripts that measured it.

1. **Start with an empty stack of open groups, and walk the elements in
   source order.** Every element counts: messages, notes, dividers,
   delays, gaps, refs, lifeline events. Java keeps the stack as
   `openGroupings`, innermost at index 0
   (`SequenceDiagram.java:411 @ 87fe16c0`).
2. **On a `GroupStart`:**
   - its parent is the group on top of the stack, or none;
   - its depth is 0 at top level, or the parent's depth + 1
     (`GroupingStart.java:79-84`);
   - push it (`SequenceDiagram.java:436-440`);
   - its first branch opens.
3. **On a `GroupElse`:**
   - with the stack empty, the diagram is rejected (S4);
   - otherwise it closes the current branch of the top group and opens
     the next (`GroupingLeaf.java:53-59`: the leaf is added to its
     start's children);
   - the stack is unchanged.
4. **On a `GroupEnd`:**
   - with the stack empty, the diagram is rejected (S4);
   - otherwise it closes the top group, which is popped
     (`SequenceDiagram.java:441-443`).
   - The `GroupEnd` also becomes the anchor for a following arrow note
     (`:443`, `GroupingLeaf.java:123-130`; T59).
5. **Any other element** is enclosed by every group on the stack at
   that moment. It belongs to the current branch of the top group. A
   group therefore encloses exactly the elements strictly between its
   `GroupStart` and its `GroupEnd`, nested groups whole (T13). Because a
   stack does the pairing, two groups are either disjoint or one is
   nested in the other. **They cannot overlap.**
6. **At `@enduml`, groups still on the stack are not an error** (exit 0,
   T18). What is drawn differs by engine:
   - 1.2026.3's default engine draws no frame for an unclosed group but
     keeps its vertical and horizontal space (T18, T19; the closed inner
     `loop` of T19 is drawn, the unclosed outer `alt` is not).
   - teoz draws the unclosed group to the end of the diagram (T20). Its
     `GroupingTile` consumes events until an END *or the end of the
     stream* (`teoz/GroupingTile.java:160-172 @ 87fe16c0`).

   The source at `87fe16c0` has only teoz. **This spec adopts teoz's
   behaviour:** at the end, close every open group, innermost first,
   each enclosing everything after its start.
7. **Two parallel forms change where a group starts, not what it
   encloses.**
   - A `&` group starts at the same y as the previous tile
     (`teoz/GroupingTile.java:140-154`; T27 `svg`: both frames at
     y=56.07).
   - A `par2` group's branches run side by side
     (`GroupingStart.java:104-114`, `GroupingLeaf.java:101-105`). The
     default engine draws no frame for `par2` and puts its two messages
     at the same y (T2). teoz crashes on it with a
     `NullPointerException` (T3).

The fold never consults participants. How wide a frame is, is a layout
question (area 08). Measured: a nested frame is narrower than its parent
and inset from it (T13).

### References

- **S10. A `ref` line appends one reference event over its participants**
  (`CommandReferenceOverSeveral.java:127-146`). Each name is created if
  it does not exist (`getOrCreateParticipant`, `:133`; T33).
- **S11. Repeated participants collapse** (`Reference.java:116-122`).
- **S12. The frame spans every column from the leftmost named
  participant to the rightmost, including the columns between**
  (T35: `ref over A, D` covers B and C; `ref over B, B, C` covers B to
  C).
- **S13. The multi-line form's text is its body lines, with a shared
  indentation removed** (`CommandReferenceMultilinesOverSeveral.java:145-147`,
  `removeEmptyColumns`; T30).
- **S14. A ref is an anchor for a following arrow note**
  (`Reference implements EventWithNote`, `Reference.java:55`; T97).

### Notes

- **S15. Each placement maps to one position.** Java's positions are
  `NotePosition` LEFT, RIGHT, OVER, OVER_SEVERAL, BOTTOM and TOP
  (`NotePosition.java:40-41`). burl's `NotePosition` maps them as
  follows:

  | Source | Java | burl |
  |---|---|---|
  | `note left of X`, `note left X` | LEFT, participant X | `LeftOf` (burl gets `left X` wrong, see D23) |
  | `note right of X` | RIGHT, participant X | `RightOf` |
  | `note over X` | OVER, participant X | `Over`, one participant |
  | `note over X, Y` | OVER_SEVERAL, X and Y (`Note.java:94-96`) | `Over`, two participants |
  | `note across` | OVER_SEVERAL with no participants (`FactorySequenceNoteAcrossCommand.java:233`) | none |
  | `note left :` / `note right :` | LEFT or RIGHT, attached to an event | `Left` / `Right`, no participant |
  | `note top :` / `note bottom :` | TOP or BOTTOM, attached to an event | none |
- **S16. A participant note is an event of its own and takes its own
  row** (`SequenceDiagram.java:226-241`: `events.add`; T40). The note is
  drawn beside, or over, the named column.
- **S17. A participant note creates a participant it names**
  (`getOrCreateParticipant`, `FactorySequenceNoteCommand.java:242-243`).
  The new column goes at the end, as for a first mention by a message
  (T48). A note may come before any message (T47).
- **S18. `note over X, Y` spans every column from the leftmost of the
  two to the rightmost, whatever order they are written in.** In T41
  (`svg`), `note over A, C` is drawn from x=5 to x=100, and
  `note over C, A` from x=10 to x=93. The lifelines are at x=19, 51.9
  and 85, so both notes cover B.
- **S19. `note across` spans every column** (T50).
- **S20. An arrow note attaches to the most recent message, `return`,
  reference, `else` or group end**, which Java calls the last
  `EventWithNote` (`SequenceDiagram.java:154-159`). Its implementers
  are `AbstractMessage` (a `return` is built as one), `Reference` and
  `GroupingLeaf`, which is an `else` as well as an `end`
  (`GroupingLeaf.java:48 @ 87fe16c0`). The search skips every other
  event, not only notes and dividers: T95 attaches a note written after
  `== divider ==` to the message before it. Measured targets:
  - found and lost messages (T55);
  - a `ref` (T97);
  - a group's end, drawn right of the frame (T59);
  - a `return`, drawn on the return's row (T101; amended 2026-10-04,
    this rule said "message, reference or group end" before);
  - an `else`: accepted, exit 0, and **not drawn** under either engine
    (T102). burl refuses such a note by name (D32).
- **S21. An arrow note with nothing to attach to is dropped silently,
  exit 0** (`FactorySequenceNoteOnArrowCommand.java:229-231`; T46).
- **S22. Several arrow notes on one message are all kept.** They are
  drawn at the message's row, overlapping (T67 `svg`: `first on m1` and
  `second on m1` both at y=72.96).
- **S23. `note top` and `note bottom` are accepted.** 1.2026.3 draws
  them as left notes (`Note.java:58-62`,
  `temporaryProtectedUntilTeozIsStandard`; T60 `svg`: both at y=72.96,
  both left of A).
- **S24. After an `end`, only `left` and `right` arrow notes are
  supported.** Any other position gets a warning
  (`GroupingLeaf.java:123-130`).
- **S25. The shape follows the keyword** (`NoteStyle.java:47-55`):

  | Keyword | `NoteStyle` | burl `NoteShape` | `svg` outline (T43) |
  |---|---|---|---|
  | `note` | NORMAL | `Folded` | a path with a folded corner |
  | `hnote` | HEXAGONAL | `Hexagon` | a 7-point hexagon polygon |
  | `rnote` | BOX | `Rectangle` | a plain `<rect>` |
- **S26. A leading `/` merges the note into the previous note's row**
  (`SequenceDiagram.java:226-241`, `Notes.java:47-54`; T56). It is
  deprecated in favour of `&` (`FactorySequenceNoteCommand.java:280-282`).
- **S27. A note with no text is dropped only if it has no lines.**
  Java adds a note only when its display has at least one line
  (`FactorySequenceNoteCommand.java:247`):
  - a one-line note with empty text has one empty line, and draws an
    empty note (T58);
  - a block note with no body lines draws nothing (T96).
- **S28. `\n` in a one-line note's text breaks the line**
  (`Display.getWithNewlines`, `FactorySequenceNoteCommand.java:183`;
  T65). A block note's lines are joined as lines (`:158-160`; T42).
  Only the indentation the lines share is removed (`removeEmptyColumns`).
  In T99, a body indented by four spaces and by two draws `  four` and
  `two`: the extra two spaces of the first line are kept.
- **S29. A note's colour is its background** (`ColorType.BACK`,
  `FactorySequenceNoteCommand.java:121-123`; T44). A stereotype is read
  and styles the note. It is not part of the participant's name (T57).

### Dividers, delays, gaps

- **S30. A divider appends one divider event, drawn across every
  lifeline with its label boxed in the middle**
  (`SequenceDiagram.java:269-276`; T68). It resets the anchor for a
  bare `activate` (`Divider.java:73-89`). `\n` in its label breaks the
  line (T73, `svg` shows `first` and `second` on two rows). `utxt`
  shows only the first row.
- **S31. A delay appends one delay event** (`SequenceDiagram.java:288-292`).
  The lifelines are drawn dotted through it, and its label is centred
  (T74 `utxt`). The delay adds vertical space: in T74 `svg`, m1 to m2
  across `...` is 59.706, against the 31.706 baseline of T80.
- **S32. A gap appends vertical space.** It is 25 pixels without a
  number (`SequenceDiagram.java:278-280`) and N pixels with one
  (`:282-284`). Measured against a baseline of 31.706 between two
  messages (T80):
  - `|||` gives 56.706, which is +25 (T81);
  - `||45||` gives 76.706, which is +45 (T81);
  - `||45|` gives +45 and `||||||` gives +25 (T82).

  A gap inside a group stays inside the frame. Under 1.2026.3's default
  engine the frame keeps the width of its messages (T100 `utxt`). The
  teoz source excludes a gap from the group's bounding box on purpose
  (`teoz/GroupingTile.java:195-200 @ 87fe16c0`, issue #2789).

### Pages

- **S33. `newpage` splits the diagram into pages**
  (`SequenceDiagram.java:243-250`). Every page repeats the participant
  heads (T86: pages 0, 1 and 2 each have A and B, and hold m1, m2 and m3
  respectively). The title is recorded in `titles` (`:247`). 1.2026.3
  drew no text for it in `svg` (T86).
- **S34. A group left open across a `newpage` continues on the next
  page** (T89 `utxt`: the `alt` frame runs through the page rule).
- **S35. `ignore newpage` turns every later `newpage` into a no-op**
  (`SequenceDiagram.java:243-245`, `:255-257`; T87).
- **S36. `autonewpage N` is parsed and does nothing.**
  `setAutonewpage` has an empty body (`SequenceDiagram.java:265-267`),
  and `CommandAutoNewpage.java:70-72` says so. Measured: one page, three
  messages (T88).

## Oracle transcripts

Every transcript ran under `PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml`, which `oracle.sh version` reports as `PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]`. The probe files are in the session scratchpad, under `oracle/05/`, and each source is quoted whole below.

Two normalising filters were applied to the output, and they are named here so that nobody reads a filtered line as raw:

- **`utxt`**: trailing whitespace is removed, and so is the binary's version-nag banner ("This version of PlantUML is N days old", the Welcome text, the dedication advert). A run of more than two identical rows is shown once, followed by `[... k more identical rows elided ...]`.
- **`svg`**: only the `<text>` elements are shown, as `x y content`. Where the outlines matter (T27, T41, T43), the `<rect>`, `<path>` and `<polygon>` elements are shown too. Lifeline hit-boxes, participant boxes, arrowheads and `style` attributes are dropped.

### T1. Every START keyword, one message each

```
@startuml
alt A1
A -> B : m1
end
opt O1
A -> B : m2
end
loop L1
A -> B : m3
end
par P1
A -> B : m4
end
par2 P2
A -> B : m5
end
break B1
A -> B : m6
end
critical C1
A -> B : m7
end
group G1
A -> B : m8
end
@enduml
```

`oracle.sh utxt < g01.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  A1            │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ OPT  │  O1            │          ║
          ╟──────┘   │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔═══════╤══╪════════════╪══════════╗
          ║ LOOP  │  L1           │          ║
          ╟───────┘  │            │          ║
          ║          │    m3      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ PAR  │  P1            │          ║
          ╟──────┘   │            │          ║
          ║          │    m4      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
[... 4 more identical rows elided ...]
                     │    m5      │
                     │───────────>│
                     │            │
[... 2 more identical rows elided ...]
          ╔════════╤═╪════════════╪══════════╗
          ║ BREAK  │ │B1          │          ║
          ╟────────┘ │            │          ║
          ║          │    m6      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔══════════╪╤═══════════╪══════════╗
          ║ CRITICAL  │  C1       │          ║
          ╟───────────┘           │          ║
          ║          │    m7      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔═════╤════╪════════════╪══════════╗
          ║ G1  │    │            │          ║
          ╟─────┘    │    m8      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T2. par2 in the default engine: no frame, branches drawn in parallel

```
@startuml
par2 P2
A -> B : m5
else
A -> C : m6
end
@enduml
```

`oracle.sh utxt < g21.puml` -- exit 0

```
                    ┌─┐          ┌─┐          ┌─┐
                    │A│          │B│          │C│
                    └┬┘          └┬┘          └┬┘
                     │            │            │
[... 3 more identical rows elided ...]
                     │    m5     m6            │
                     │────────────────────────>│
                     │            │            │
                    ┌┴┐          ┌┴┐          ┌┴┐
                    │A│          │B│          │C│
                    └─┘          └─┘          └─┘
```

`oracle.sh svg < g21.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=27 y=26.9659 "A"
text x=27 y=145.4459 "A"
text x=70.514 y=26.9659 "B"
text x=70.514 y=145.4459 "B"
text x=103.614 y=26.9659 "C"
text x=103.614 y=145.4459 "C"
text x=38.473 y=93.6709 "m5"
text x=38.473 y=93.6709 "m6"
```

### T3. par2 under teoz: the renderer crashes

```
@startuml
!pragma teoz true
par2 P2
A -> B : m5
else
A -> C : m6
end
@enduml
```

`oracle.sh svg < g22.puml` -- exit 0; first lines of the drawn error text:

```
text x=5 y=17.8281 "An error has occurred : java.lang.NullPointerException: Cannot invoke "net.sourceforge.plantuml.real.Real.addFixed(double)" because "this.min" is null"
text x=5 y=34.1722 "Would that it were so simple"
text x=5 y=50.5163 "&#160;"
text x=5 y=66.8604 "PlantUML (1.2026.3) has crashed."
```

### T4. else with and without a label, and also

```
@startuml
alt first
A -> B : m1
else second
A -> B : m2
else
A -> B : m3
also fourth
A -> B : m4
end
@enduml
```

`oracle.sh utxt < g02.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  first         │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╠══════════╪════════════╪══════════╣
          ║ [second] │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╠══════════╪════════════╪══════════╣
          ║          │            │          ║
          ║          │    m3      │          ║
          ║          │───────────>│          ║
          ╠══════════╪════════════╪══════════╣
          ║ [fourth] │            │          ║
          ║          │    m4      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T5. group Title [second label]

```
@startuml
group My Title [second label]
A -> B : m1
end
@enduml
```

`oracle.sh utxt < g03.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════════╪═╤══════════╪══════════╗
          ║ MY TITLE   │  second label       ║
          ╟────────────┘          │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T6. A trailing [bracket] is split off only on group

```
@startuml
group [only bracket]
A -> B : m1
end
alt label [bracket on alt]
A -> B : m2
end
@enduml
```

`oracle.sh utxt < g20.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔═══╤══════╪════════════╪══════════╗
          ║   │  only bracket     │          ║
          ╟───┘      │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  label [bracket on alt]   ║
          ╟──────┘   │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T7. group and loop with no label

```
@startuml
group
A -> B : m1
end
loop
A -> B : m2
end
@enduml
```

`oracle.sh utxt < g15.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔════════╤═╪════════════╪══════════╗
          ║ GROUP  │ │            │          ║
          ╟────────┘ │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔═══════╤══╪════════════╪══════════╗
          ║ LOOP  │  │            │          ║
          ╟───────┘  │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T8. A group label is free text

```
@startuml
loop 1000 times
A -> B : m1
end
@enduml
```

`oracle.sh utxt < g19.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔═══════╤══╪════════════╪══════════╗
          ║ LOOP  │  1000 times   │          ║
          ╟───────┘  │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T9. Colours after the keyword are not part of the label

```
@startuml
alt #pink coloured
A -> B : m1
end
alt#gold #lightblue two colours
A -> B : m2
end
@enduml
```

`oracle.sh utxt < g12.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  coloured      │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  two colours   │          ║
          ╟──────┘   │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T10. Keywords are case-insensitive

```
@startuml
ALT upper
A -> B : m1
ELSE Other
A -> B : m2
End
@enduml
```

`oracle.sh utxt < g13.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  upper         │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╠══════════╪════════════╪══════════╣
          ║ [Other]  │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T11. The keyword must be followed by a space or the end of line

```
@startuml
loop1000
A -> B : m1
end
@enduml
```

`oracle.sh utxt < g14.puml` -- exit 200

```
      [From string (line 2) ]

     @startuml
     ^^^
      Syntax Error? (Assumed diagram type: sequence)
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```

### T12. end followed by any words is still end

```
@startuml
alt one
A -> B : m1
end group
loop two
A -> B : m2
end alt
opt three
A -> B : m3
end whatever words
@enduml
```

`oracle.sh utxt < g04.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  one           │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔═══════╤══╪════════════╪══════════╗
          ║ LOOP  │  two          │          ║
          ╟───────┘  │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ OPT  │  three         │          ║
          ╟──────┘   │            │          ║
          ║          │    m3      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T13. Groups nest, and else belongs to the innermost open group

```
@startuml
alt outer
A -> B : m1
loop inner
B -> C : m2
end
A -> B : m3
else other
opt deep
C -> A : m4
end
end
@enduml
```

`oracle.sh utxt < g05.puml` -- exit 0

```
                              ┌─┐          ┌─┐          ┌─┐
                              │A│          │B│          │C│
                              └┬┘          └┬┘          └┬┘
                               │            │            │
          ╔══════╤═════════════╪════════════╪════════════╪════════════════════╗
          ║ ALT  │  outer      │            │            │                    ║
          ╟──────┘             │            │            │                    ║
          ║                    │    m1      │            │                    ║
          ║                    │───────────>│            │                    ║
          ║                    │            │            │                    ║
          ║                    │            │            │                    ║
          ║                    │ ╔═══════╤══╪════════════╪══════════╗         ║
          ║                    │ ║ LOOP  │  inner        │          ║         ║
          ║                    │ ╟───────┘  │            │          ║         ║
          ║                    │ ║          │    m2      │          ║         ║
          ║                    │ ║          │───────────>│          ║         ║
          ║                    │ ╚══════════╪════════════╪══════════╝         ║
          ║                    │            │            │                    ║
          ║                    │    m3      │            │                    ║
          ║                    │───────────>│            │                    ║
          ╠════════════════════╪════════════╪════════════╪════════════════════╣
          ║ [other]            │            │            │                    ║
          ║                    │            │            │                    ║
          ║         ╔══════╤═══╪════════════╪════════════╪══════════╗         ║
          ║         ║ OPT  │  deep          │            │          ║         ║
          ║         ╟──────┘   │            │            │          ║         ║
          ║         ║          │           m4            │          ║         ║
          ║         ║          │<────────────────────────│          ║         ║
          ║         ╚══════════╪════════════╪════════════╪══════════╝         ║
          ╚════════════════════╪════════════╪════════════╪════════════════════╝
                              ┌┴┐          ┌┴┐          ┌┴┐
                              │A│          │B│          │C│
                              └─┘          └─┘          └─┘
```

### T14. else is legal in any group, not only alt

```
@startuml
loop every item
A -> B : m1
else on failure
A -> B : m2
end
@enduml
```

`oracle.sh utxt < g23.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔═══════╤══╪════════════╪══════════╗
          ║ LOOP  │  every item   │          ║
          ╟───────┘  │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╠══════════╪════════════╪══════════╣
          ║ [on failure]          │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T15. A divider and a delay inside a group

```
@startuml
alt x
A -> B : m1
== inside ==
...
A -> B : m2
end
@enduml
```

`oracle.sh utxt < g24.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  x│            │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ║          │            │          ║
          ║          │            │          ║
          ║          │ ╔════════╗ │          ║
═════════════════════╪═╣ inside ╠═╪═════════════════════
          ║          │ ╚════════╝ │          ║
          ║          │            │          ║
          ║          .            .          ║
[... 3 more identical rows elided ...]
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T16. Leading indentation is ignored

```
@startuml
    alt indented
        A -> B : m1
    end
@enduml
```

`oracle.sh utxt < g25.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  indented      │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T17. An empty group is drawn

```
@startuml
A -> B : m1
alt empty
end
A -> B : m2
@enduml
```

`oracle.sh utxt < g17.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │            │
      │        ╔═══╪══╤═══╗
      │        ║ ALT  │  empty
      │        ╚══════════╝
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T18. Unclosed groups at @enduml, default engine

```
@startuml
alt never closed
A -> B : m1
loop also open
B -> A : m2
@enduml
```

`oracle.sh utxt < g06.puml` -- exit 0

```
                              ┌─┐          ┌─┐
                              │A│          │B│
                              └┬┘          └┬┘
                               │            │
[... 3 more identical rows elided ...]
                               │    m1      │
                               │───────────>│
                               │            │
[... 4 more identical rows elided ...]
                               │    m2      │
                               │<───────────│
                              ┌┴┐          ┌┴┐
                              │A│          │B│
                              └─┘          └─┘
```

`oracle.sh svg < g06.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=37 y=26.9659 "A"
text x=37 y=196.8579 "A"
text x=80.514 y=26.9659 "B"
text x=80.514 y=196.8579 "B"
text x=48.473 y=93.6709 "m1"
text x=58.473 y=152.083 "m2"
```

### T19. An unclosed outer group around a closed inner one

```
@startuml
alt outer
A -> B : m1
loop inner
A -> B : m2
end
@enduml
```

`oracle.sh utxt < g27.puml` -- exit 0

```
                              ┌─┐          ┌─┐
                              │A│          │B│
                              └┬┘          └┬┘
                               │            │
[... 3 more identical rows elided ...]
                               │    m1      │
                               │───────────>│
                               │            │
                               │            │
                    ╔═══════╤══╪════════════╪══════════╗
                    ║ LOOP  │  inner        │          ║
                    ╟───────┘  │            │          ║
                    ║          │    m2      │          ║
                    ║          │───────────>│          ║
                    ╚══════════╪════════════╪══════════╝
                              ┌┴┐          ┌┴┐
                              │A│          │B│
                              └─┘          └─┘
```

### T20. An unclosed group under teoz

```
@startuml
!pragma teoz true
alt never closed
A -> B : m1
@enduml
```

`oracle.sh svg < g26.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=24.527 y=31.9659 "A"
text x=68.041 y=31.9659 "B"
text x=24.527 y=163.4459 "A"
text x=68.041 y=163.4459 "B"
text x=28 y=70.9649 "alt"
text x=89.5588 y=69.8268 "[never closed]"
text x=36 y=103.6709 "m1"
```

### T21. A stray end

```
@startuml
A -> B : m1
end
A -> B : m2
@enduml
```

`oracle.sh utxt < g07.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1

     end
      Cannot create group (Assumed diagram type: sequence)
ERROR
2
Cannot create group (Assumed diagram type: sequence)
```

### T22. A stray else

```
@startuml
A -> B : m1
else stray
A -> B : m2
@enduml
```

`oracle.sh utxt < g08.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1
     ^^^^^
     else stray
      Cannot create group (Assumed diagram type: sequence)
ERROR
2
Cannot create group (Assumed diagram type: sequence)
```

### T23. else after the group has closed

```
@startuml
alt x
A -> B : m1
end
else stray
A -> B : m2
@enduml
```

`oracle.sh utxt < g16.puml` -- exit 200

```
      [From string (line 5) ]

     @startuml
     alt x
     A -> B : m1

     end
     ^^^^^
     else stray
      Cannot create group (Assumed diagram type: sequence)
ERROR
4
Cannot create group (Assumed diagram type: sequence)
```

### T24. A stray end ref is a grouping end

```
@startuml
A -> B : m1
end ref
@enduml
```

`oracle.sh utxt < g18.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml

     A -> B : m1
     ^^
     end ref
      Cannot create group (Assumed diagram type: sequence)
ERROR
2
Cannot create group (Assumed diagram type: sequence)
```

### T25. and is not a separator

```
@startuml
par
A -> B : m1
and
A -> C : m2
end
@enduml
```

`oracle.sh utxt < g09.puml` -- exit 200

```
      [From string (line 4) ]

     @startuml
     par
     A -> B : m1

      Syntax Error? (Assumed diagram type: sequence)
ERROR
3
Syntax Error? (Assumed diagram type: sequence)
```

### T26. partition is a grouping keyword

```
@startuml
partition Part1
A -> B : m1
end
@enduml
```

`oracle.sh utxt < g10.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════════╪═╤══════════╪══════════╗
          ║ PARTITION  │  Part1   │          ║
          ╟────────────┘          │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T27. & opens a parallel group (teoz)

```
@startuml
!pragma teoz true
group g1
A -> B : m1
end
& group g2
C -> D : m2
end
@enduml
```

`oracle.sh utxt < g11.puml` -- exit 0

```
                    ┌─┐          ┌─┐          ┌─┐          ┌─┐
                    │A│          │B│          │C│          │D│
                    └┬┘          └┬┘          └┬┘          └┬┘
                     │            │            │            │
          ╔═════╤════╪════════════╪══════════╗ │            │
          ║ G1  │    │            │          ║ │            │
          ╟─────┘    │    m1      │          ║ │            │
          ║          │───────────>│          ║ │            │
          ╚══════════╪════════════╪══════════╝ │            │
                     │            │            │            │
[... 3 more identical rows elided ...]
                     │            │            │    m2      │
                     │            │            │───────────>│
                     │            │            │            │
                    ┌┴┐          ┌┴┐          ┌┴┐          ┌┴┐
                    │A│          │B│          │C│          │D│
                    └─┘          └─┘          └─┘          └─┘
```

`oracle.sh svg < g11.puml` -- exit 0, data-diagram-type="SEQUENCE"; text and outline elements, extracted by grep (lifeline boxes, heads and style attributes dropped). Re-recorded 2026-10-15 on the picture oracle, 1.2026.8 / 149874a (plan 318, the version switch), which prints 3 decimals and short hex:

```
text x=24.527 y=31.966 "A"
text x=68.041 y=31.966 "B"
text x=113.82 y=31.966 "C"
text x=156.725 y=31.966 "D"
text x=24.527 y=163.446 "A"
text x=68.041 y=163.446 "B"
text x=113.82 y=163.446 "C"
text x=156.725 y=163.446 "D"
text x=28 y=70.965 "g1"
text x=36 y=103.671 "m1"
text x=117.244 y=70.965 "g2"
text x=125.244 y=103.671 "m2"
<path d="M13,56.068 L74.244,56.068 L74.244,65.774 L64.244,75.774 L13,75.774 L13,56.068" fill="#EEE"/>
<rect x="13" y="56.068" width="77.244" height="61.412" fill="none"/>
<path d="M102.244,56.068 L163.487,56.068 L163.487,65.774 L153.487,75.774 L102.244,75.774 L102.244,56.068" fill="#EEE"/>
<rect x="102.244" y="56.068" width="77.244" height="61.412" fill="none"/>
```

The two versions differ here, and only in x right of the first group. 1.2026.8 starts g2's frame at 102.244, 12 past g1's right edge (90.244), and C's head 12.679 further right than 1.2026.3 did (113.82 against 101.141). 1.2026.3 started g2's frame at 89.565, 0.679 inside g1's right edge, so the two frames overlapped. The y values agree to 3 decimals. 1.2026.8 also draws each frame rect twice: once ahead of the lifelines, and once after its tab, which is where 1.2026.3 drew its only one.

### T28. A diagram with groups and no participants

```
@startuml
opt
end
@enduml
```

`oracle.sh utxt < g28.puml` -- exit 200

```
      [From string (line 2) ]

     @startuml

      Syntax Error? (Assumed diagram type: class)
ERROR
1
Syntax Error? (Assumed diagram type: class)
```

### T29. ref over A, B : text

```
@startuml
A -> B : m1
ref over A, B : see other
A -> B : m2
@enduml
```

`oracle.sh utxt < r01.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
╔═════╪╤═══════════╪═════╗
║ REF  │           │     ║
╟──────┘           │     ║
║ see other        │     ║
╚═════╪════════════╪═════╝
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T30. ref over A, B ... end ref

```
@startuml
A -> B : m1
ref over A, B
  line one
  line two
end ref
A -> B : m2
@enduml
```

`oracle.sh utxt < r02.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
╔═════╪╤═══════════╪═════╗
║ REF  │           │     ║
╟──────┘           │     ║
║ line one         │     ║
║ line two         │     ║
╚═════╪════════════╪═════╝
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T31. ref over a single participant

```
@startuml
A -> B : m1
ref over B : only B
@enduml
```

`oracle.sh utxt < r03.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │      ╔═════╪╤════╗
      │      ║ REF  │    ║
      │      ╟──────┘    ║
      │      ║ only B    ║
     ┌┴┐     ╚═══════════╝
     │A│          │B│
     └─┘          └─┘
```

### T32. ref#colour over

```
@startuml
A -> B : m1
ref#pink over A, B : tinted
@enduml
```

`oracle.sh utxt < r04.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
╔═════╪╤═══════════╪═════╗
║ REF  │           │     ║
╟──────┘           │     ║
║ tinted           │     ║
╚════════════════════════╝
     │A│          │B│
     └─┘          └─┘
```

### T33. ref over creates a participant it names

```
@startuml
A -> B : m1
ref over A, C : C is new
@enduml
```

`oracle.sh utxt < r05.puml` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │    m1      │            │
      │───────────>│            │
      │            │            │
╔═════╪╤═══════════╪════════════╪═════╗
║ REF  │           │            │     ║
╟──────┘           │            │     ║
║ C is new         │            │     ║
╚═════════════════════════════════════╝
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

### T34. A bare end closes a multi-line ref

```
@startuml
A -> B : m1
ref over A, B
  bare end closes it
end
A -> B : m2
@enduml
```

`oracle.sh utxt < r06.puml` -- exit 0

```
     ┌─┐                ┌─┐
     │A│                │B│
     └┬┘                └┬┘
      │       m1         │
      │─────────────────>│
      │                  │
╔═════╪╤═════════════════╪═════╗
║ REF  │                 │     ║
╟──────┘                 │     ║
║ bare end closes it     │     ║
╚═════╪══════════════════╪═════╝
      │       m2         │
      │─────────────────>│
     ┌┴┐                ┌┴┐
     │A│                │B│
     └─┘                └─┘
```

### T35. ref spans every column between its extremes; duplicates collapse

```
@startuml
participant A
participant B
participant C
participant D
ref over A, D : spans all four
ref over B, B, C : duplicate
@enduml
```

`oracle.sh utxt < r07.puml` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│          │D│
     └┬┘          └┬┘          └┬┘          └┬┘
╔═════╪╤═══════════╪════════════╪════════════╪═════╗
║ REF  │           │            │            │     ║
╟──────┘           │            │            │     ║
║ spans all four   │            │            │     ║
╚═════╪════════════╪════════════╪════════════╪═════╝
      │      ╔═════╪╤═══════════╪═════╗      │
      │      ║ REF  │           │     ║      │
      │      ╟──────┘           │     ║      │
      │      ║ duplicate        │     ║      │
     ┌┴┐     ╚════════════════════════╝     ┌┴┐
     │A│          │B│          │C│          │D│
     └─┘          └─┘          └─┘          └─┘
```

### T36. ref with empty text

```
@startuml
A -> B : m1
ref over A :
@enduml
```

`oracle.sh utxt < r08.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
╔═════╪╤════╗      │
║ REF  │    ║      │
╟──────┘    ║      │
║     │     ║      │
╚═══════════╝     ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T37. ref without over

```
@startuml
A -> B : m1
ref A, B : no over
@enduml
```

`oracle.sh utxt < r09.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml

     A -> B : m1
     ^^^^^^^^^^^^^
     ref A, B : no over
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T38. An unclosed multi-line ref

```
@startuml
A -> B : m1
ref over A, B
  never closed
@enduml
```

`oracle.sh utxt < r10.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1
     ^^^^^^^^
     ref over A, B
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T39. endref without a space closes a ref

```
@startuml
A -> B : m1
ref over A, B
  text
endref
@enduml
```

`oracle.sh utxt < r11.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
╔═════╪╤═══════════╪═════╗
║ REF  │           │     ║
╟──────┘           │     ║
║ text│            │     ║
╚════════════════════════╝
     │A│          │B│
     └─┘          └─┘
```

### T40. note left of, right of, over

```
@startuml
A -> B : m1
note left of A : on the left
note right of B : on the right
note over A : over A
@enduml
```

`oracle.sh utxt < n01.puml` -- exit 0

```
                ┌─┐          ┌─┐
                │A│          │B│
                └┬┘          └┬┘
                 │    m1      │
                 │───────────>│
                 │            │
  ╔═════════════╗│            │
  ║on the left ░║│            │
  ╚═════════════╝│            │
                 │            │ ╔══════════════╗
                 │            │ ║on the right ░║
                 │            │ ╚══════════════╝
             ╔═══╧════╗       │
             ║over A ░║       │
             ╚════════╝      ┌┴┐
                │A│          │B│
                └─┘          └─┘
```

### T41. note over A, C spans B; reversed order spans the same columns

```
@startuml
participant A
participant B
participant C
A -> C : m1
note over A, C : spans A to C
note over C, A : reversed
@enduml
```

`oracle.sh utxt < n02.puml` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │           m1            │
      │────────────────────────>│
      │            │            │
    ╔═╧════════════╧════════════╧═╗
    ║spans A to C                ░║
    ╚═╤════════════╤════════════╤═╝
    ╔═╧════════════╧════════════╧═╗
    ║reversed                    ░║
    ╚═════════════════════════════╝
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

`oracle.sh svg < n02.puml` -- exit 0, data-diagram-type="SEQUENCE"; text and outline elements, extracted by grep (lifeline boxes, heads and style attributes dropped):

```
text x=15 y=26.9659 "A"
text x=15 y=187.1519 "A"
text x=47.946 y=26.9659 "B"
text x=47.946 y=187.1519 "B"
text x=81.0459 y=26.9659 "C"
text x=81.0459 y=187.1519 "C"
text x=26.473 y=66.9649 "m1"
text x=11 y=104.6709 "spans A to C"
text x=20.6669 y=142.377 "reversed"
<path d="M5,85.7739 L5,112.7739 L100,112.7739 L100,95.7739 L90,85.7739 L5,85.7739" fill="#FEFFDD"/>
<path d="M90,85.7739 L90,95.7739 L100,95.7739 L90,85.7739" fill="#FEFFDD"/>
<path d="M10,123.4799 L10,150.4799 L93,150.4799 L93,133.4799 L83,123.4799 L10,123.4799" fill="#FEFFDD"/>
<path d="M83,123.4799 L83,133.4799 L93,133.4799 L83,123.4799" fill="#FEFFDD"/>
```

### T42. A multi-line note

```
@startuml
A -> B : m1
note right of B
  line one
  line two
end note
@enduml
```

`oracle.sh utxt < n03.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │            │ ╔══════════╗
      │            │ ║line one ░║
      │            │ ║line two  ║
     ┌┴┐          ┌┴┐╚══════════╝
     │A│          │B│
     └─┘          └─┘
```

### T43. hnote and rnote

```
@startuml
A -> B : m1
hnote over A : hexagon
rnote over B : rectangle
@enduml
```

`oracle.sh utxt < n04.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
  ┌─────────┐      │
  │hexagon  │      │
  └─────────┘      │
      │      ┌───────────┐
      │      │rectangle  │
     ┌┴┐     └───────────┘
     │A│          │B│
     └─┘          └─┘
```

`oracle.sh svg < n04.puml` -- exit 0, data-diagram-type="SEQUENCE"; text and outline elements, extracted by grep (lifeline boxes, heads and style attributes dropped):

```
text x=39 y=26.9659 "A"
text x=39 y=183.1519 "A"
text x=82.514 y=26.9659 "B"
text x=82.514 y=183.1519 "B"
text x=50.473 y=66.9649 "m1"
text x=17 y=103.6709 "hexagon"
text x=58 y=139.377 "rectangle"
<polygon fill="#FEFFDD" points="15,85.7739,72,85.7739,82,97.7739,72,110.7739,15,110.7739,5,97.7739,15,85.7739"/>
<rect fill="#FEFFDD" height="25" width="65" x="54" y="121.4799"/>
```

### T44. A note colour

```
@startuml
A -> B : m1
note left of A #pink : coloured
note over B #99FF99 : hex coloured
@enduml
```

`oracle.sh utxt < n05.puml` -- exit 0

```
             ┌─┐          ┌─┐
             │A│          │B│
             └┬┘          └┬┘
              │    m1      │
              │───────────>│
              │            │
  ╔══════════╗│            │
  ║coloured ░║│            │
  ╚══════════╝│            │
              │     ╔══════╧═══════╗
              │     ║hex coloured ░║
             ┌┴┐    ╚══════════════╝
             │A│          │B│
             └─┘          └─┘
```

### T45. note left / note right with no participant attach to the previous message

```
@startuml
A -> B : m1
note left : left of arrow
B -> A : m2
note right : right of arrow
@enduml
```

`oracle.sh utxt < n06.puml` -- exit 0

```
                  ┌─┐          ┌─┐
                  │A│          │B│
                  └┬┘          └┬┘
  ╔═══════════════╗│    m1      │
  ║left of arrow ░║│───────────>│
  ╚═══════════════╝│            │
                   │    m2      │ ╔════════════════╗
                   │<───────────│ ║right of arrow ░║
                  ┌┴┐          ┌┴┐╚════════════════╝
                  │A│          │B│
                  └─┘          └─┘
```

### T46. note left with nothing before it

```
@startuml
note left : nothing to attach to
A -> B : m1
@enduml
```

`oracle.sh utxt < n07.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T47. A note before any message

```
@startuml
note over A : before any message
A -> B : m1
@enduml
```

`oracle.sh utxt < n08.puml` -- exit 0

```
           ┌─┐          ┌─┐
           │A│          │B│
           └┬┘          └┬┘
  ╔═════════╧══════════╗ │
  ║before any message ░║ │
  ╚═════════╤══════════╝ │
            │    m1      │
            │───────────>│
           ┌┴┐          ┌┴┐
           │A│          │B│
           └─┘          └─┘
```

### T48. A note names a participant that does not exist

```
@startuml
A -> B : m1
note left of X : X is new
@enduml
```

`oracle.sh utxt < n09.puml` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │X│
     └┬┘          └┬┘          └┬┘
      │    m1      │            │
      │───────────>│            │
      │            │            │
      │            ╔══════════╗ │
      │            ║X is new ░║ │
     ┌┴┐          ┌╚══════════╝┌┴┐
     │A│          │B│          │X│
     └─┘          └─┘          └─┘
```

### T49. note over three participants

```
@startuml
A -> B : m1
note over A, B, C : three
@enduml
```

`oracle.sh utxt < n10.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml

     A -> B : m1
     ^^^^^^^^^^^^^^^^^^^^
     note over A, B, C : three
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T50. note across

```
@startuml
A -> B : m1
B -> C : m2
note across : across everything
@enduml
```

`oracle.sh utxt < n11.puml` -- exit 0

```
     ┌─┐          ┌─┐          ┌─┐
     │A│          │B│          │C│
     └┬┘          └┬┘          └┬┘
      │    m1      │            │
      │───────────>│            │
      │            │            │
      │            │    m2      │
      │            │───────────>│
      │            │            │
    ╔═╧════════════╧════════════╧═╗
    ║across everything           ░║
    ╚═════════════════════════════╝
     │A│          │B│          │C│
     └─┘          └─┘          └─┘
```

### T51. note accross

```
@startuml
A -> B : m1
note accross : misspelt
@enduml
```

`oracle.sh utxt < n12.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml

     A -> B : m1
     ^^^^^^^^^^^^^^^^^^
     note accross : misspelt
      Use 'across' instead of 'accross' (Assumed diagram type: sequence)
ERROR
2
Use 'across' instead of 'accross' (Assumed diagram type: sequence)
```

### T52. Two spaces after of in a one-line note

```
@startuml
A -> B : m1
note left of  A : two spaces after of
@enduml
```

`oracle.sh utxt < n13.puml` -- exit 0

```
┌───────────────────┐  ┌─┐   ┌─┐
│two spaces after of│  │A│   │B│
├───────────────────┤--├─┤---├─┤
└───────────────────┘  └─┘   └─┘
```

`oracle.sh svg < n13.puml` -- exit 0, data-diagram-type="CLASS"; `<text>` elements, extracted by grep (x, y, content):

```
text x=206.89 y=28.432 "A"
text x=303.81 y=28.432 "B"
text x=12 y=36.047 "two spaces after of"
text x=237.32 y=23.897 "m1"
```

`$PLANTUML -syntax -pipe < n13.puml` (directly; the features README calls this "syntax-checked by the oracle") -- exit 0

```
CLASS
(3 entities)
```

### T53. endnote, and a closer of a different shape

```
@startuml
A -> B : m1
note over A
  closed without a space
endnote
hnote over B
  hexagon closed by end note
end note
rnote over A
  rectangle closed by end rnote
end rnote
@enduml
```

`oracle.sh utxt < n14.puml` -- exit 0

```
                ┌─┐          ┌─┐
                │A│          │B│
                └┬┘          └┬┘
                 │    m1      │
                 │───────────>│
                 │            │
     ╔═══════════╧════════════╗
     ║closed without a space ░║
     ╚═══════════╤════════════╝
                ┌────────────────────────────┐
                │hexagon closed by end note  │
                └────────────────────────────┘
  ┌───────────────────────────────┐
  │rectangle closed by end rnote  │
  └───────────────────────────────┘
                │A│          │B│
                └─┘          └─┘
```

### T54. A note on the [ edge

```
@startuml
[-> A : m1
note left of [ : on the edge
@enduml
```

`oracle.sh utxt < n15.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml

     [-> A : m1
     ^^^^^^^^^^^^^^^^^^^^^^^
     note left of [ : on the edge
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T55. Notes on found and lost messages

```
@startuml
[-> A : found
note left : on a found message
A ->] : lost
note right : on a lost message
@enduml
```

`oracle.sh utxt < n16.puml` -- exit 0

```
                      ┌─┐
                      │A│
                      └┬┘
         found         │  ╔════════════════════╗
 ──────────────────────>  ║on a found message ░║
                       │  ╚════════════════════╝
  ╔═══════════════════╗│             lost
  ║on a lost message ░║│ ────────────────────────────>
  ╚═══════════════════╝┴┐
                      │A│
                      └─┘
```

### T56. / merges a note onto the previous note's row

```
@startuml
A -> B : m1
note left of A : first
/ note right of B : merged
@enduml
```

`oracle.sh utxt < n17.puml` -- exit 0

```
          ┌─┐          ┌─┐
          │A│          │B│
          └┬┘          └┬┘
           │    m1      │
           │───────────>│
           │            │
  ╔═══════╗│            │ ╔════════╗
  ║first ░║│            │ ║merged ░║
  ╚═══════╝┴┐          ┌┴┐╚════════╝
          │A│          │B│
          └─┘          └─┘
```

### T57. A note stereotype

```
@startuml
A -> B : m1
note over A <<warn>> : stereotyped
@enduml
```

`oracle.sh utxt < n18.puml` -- exit 0

```
       ┌─┐          ┌─┐
       │A│          │B│
       └┬┘          └┬┘
        │    m1      │
        │───────────>│
        │            │
  ╔═════╧═══════╗    │
  ║stereotyped ░║    │
  ╚═════════════╝   ┌┴┐
       │A│          │B│
       └─┘          └─┘
```

### T58. An empty one-line note

```
@startuml
A -> B : m1
note over A :
A -> B : m2
@enduml
```

`oracle.sh utxt < n19.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
    ╔═╧═╗          │
    ║  ░║          │
    ╚═╤═╝          │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T59. Notes after end attach to the group's end

```
@startuml
alt x
A -> B : m1
end
note left : on the end of a group
note over A : after the group
@enduml
```

`oracle.sh utxt < n20.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗  ╔═══════════════════════╗
          ║ ALT  │  x│            │          ║  ║on the end of a group ░║
          ╟──────┘   │            │          ║  ╚═══════════════════════╝
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
            ╔════════╧════════╗   │
            ║after the group ░║   │
            ╚═════════════════╝  ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T60. note top / note bottom on a message

```
@startuml
A -> B : m1
note top : top of arrow
note bottom : bottom of arrow
@enduml
```

`oracle.sh utxt < n21.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
  ╔═════════════════╗│    m1      │
  ║bottom of arrow ░║│───────────>│
  ╚═════════════════╝┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

`oracle.sh svg < n21.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=127 y=26.9659 "A"
text x=127 y=117.7399 "A"
text x=170.514 y=26.9659 "B"
text x=170.514 y=117.7399 "B"
text x=138.473 y=72.9649 "m1"
text x=35 y=72.9649 "top of arrow"
text x=11 y=72.9649 "bottom of arrow"
```

### T61. A multi-line note on the previous message

```
@startuml
A -> B : m1
note left
  multi-line on arrow
end note
@enduml
```

`oracle.sh utxt < n22.puml` -- exit 0

```
                        ┌─┐          ┌─┐
                        │A│          │B│
                        └┬┘          └┬┘
  ╔═════════════════════╗│    m1      │
  ║multi-line on arrow ░║│───────────>│
  ╚═════════════════════╝┴┐          ┌┴┐
                        │A│          │B│
                        └─┘          └─┘
```

### T62. note keywords are case-insensitive

```
@startuml
A -> B : m1
NOTE LEFT OF A : upper case
Note Over B : mixed
@enduml
```

`oracle.sh utxt < n23.puml` -- exit 0

```
               ┌─┐          ┌─┐
               │A│          │B│
               └┬┘          └┬┘
                │    m1      │
                │───────────>│
                │            │
  ╔════════════╗│            │
  ║upper case ░║│            │
  ╚════════════╝│            │
                │        ╔═══╧═══╗
                │        ║mixed ░║
               ┌┴┐       ╚═══════╝
               │A│          │B│
               └─┘          └─┘
```

### T63. An unclosed multi-line note

```
@startuml
A -> B : m1
note left of A
  never closed
@enduml
```

`oracle.sh utxt < n24.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1

     ^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T64. note over A,B with no space; quoted names

```
@startuml
A -> B : m1
note over A,B : no space after comma
note over "A" , B : quoted
@enduml
```

`oracle.sh utxt < n25.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
  ╔═══╧════════════╧═════╗
  ║no space after comma ░║
  ╚═══╤════════════╤═════╝
    ╔═╧════════════╧═╗
    ║quoted         ░║
    ╚════════════════╝
     │A│          │B│
     └─┘          └─┘
```

### T65. \n in a one-line note

```
@startuml
A -> B : m1
note right of A : first\nsecond
@enduml
```

`oracle.sh utxt < n26.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │ ╔════════╗ │
      │ ║first  ░║ │
      │ ║second  ║ │
     ┌┴┐╚════════╝┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T66. No space before the colon

```
@startuml
A -> B : m1
note left of A: no space before colon
@enduml
```

`oracle.sh utxt < n27.puml` -- exit 0

```
                          ┌─┐          ┌─┐
                          │A│          │B│
                          └┬┘          └┬┘
                           │    m1      │
                           │───────────>│
                           │            │
  ╔═══════════════════════╗│            │
  ║no space before colon ░║│            │
  ╚═══════════════════════╝┴┐          ┌┴┐
                          │A│          │B│
                          └─┘          └─┘
```

### T67. Several notes on one message

```
@startuml
A -> B : m1
note left : first on m1
note left : second on m1
note right : third on m1
@enduml
```

`oracle.sh utxt < n28.puml` -- exit 0

```
                 ┌─┐          ┌─┐
                 │A│          │B│
                 └┬┘          └┬┘
  ╔══════════════╗│    m1      │ ╔═════════════╗
  ║second on m1 ░║│───────────>│ ║third on m1 ░║
  ╚══════════════╝┴┐          ┌┴┐╚═════════════╝
                 │A│          │B│
                 └─┘          └─┘
```

`oracle.sh svg < n28.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=112 y=26.9659 "A"
text x=112 y=117.7399 "A"
text x=155.514 y=26.9659 "B"
text x=155.514 y=117.7399 "B"
text x=123.473 y=75.9649 "m1"
text x=30 y=72.9649 "first on m1"
text x=11 y=72.9649 "second on m1"
text x=171 y=72.9649 "third on m1"
```

### T68. == text == and ==text==

```
@startuml
A -> B : m1
== spaced ==
A -> B : m2
==tight==
A -> B : m3
@enduml
```

`oracle.sh utxt < d01.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │            │
      │ ╔════════╗ │
══════╪═╣ spaced ╠═╪══════
      │ ╚════════╝ │
      │            │
      │    m2      │
      │───────────>│
      │            │
      │            │
      │  ╔══════╗  │
══════╪══╣ tight╠══╪══════
      │  ╚══════╝  │
      │            │
      │    m3      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

`oracle.sh svg < d01.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=12 y=26.9659 "A"
text x=12 y=266.5639 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=266.5639 "B"
text x=23.473 y=66.9649 "m1"
text x=18 y=108.6709 "spaced"
text x=23.473 y=144.377 "m2"
text x=27.0496 y=186.083 "tight"
text x=23.473 y=221.789 "m3"
```

### T69. Empty, embedded == and extra = in a divider

```
@startuml
A -> B : m1
====
A -> B : m2
== a == b ==
A -> B : m3
===x===
@enduml
```

`oracle.sh utxt < d02.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │            │
      │    ╔═╗     │
══════╪════╣ ╠═════╪══════
      │    ╚═╝     │
      │            │
      │    m2      │
      │───────────>│
      │            │
      │            │
      │ ╔════════╗ │
══════╪═╣ a == b ╠═╪══════
      │ ╚════════╝ │
      │            │
      │    m3      │
      │───────────>│
      │            │
      │            │
      │   ╔════╗   │
══════╪═══╣ =x=╠═══╪══════
      │   ╚════╝   │
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T70. An unbalanced divider

```
@startuml
A -> B : m1
== unbalanced
A -> B : m2
@enduml
```

`oracle.sh utxt < d03.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1
     ^^^^^^^^
     == unbalanced
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T71. A single = is not a divider

```
@startuml
A -> B : m1
= single =
@enduml
```

`oracle.sh utxt < d04.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml

     A -> B : m1
     ^^^^^
     = single =
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T72. A diagram holding only a divider

```
@startuml
== only a divider ==
@enduml
```

`oracle.sh utxt < d05.puml` -- exit 200

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```

### T73. \n in a divider

```
@startuml
A -> B : m1
== first\nsecond ==
A -> B : m2
@enduml
```

`oracle.sh utxt < d06.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │            │
      │ ╔══════╗   │
══════╪═╣ first╠═══╪══════
      │ ╚══════╝   │
      │            │
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

`oracle.sh svg < d06.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=12 y=26.9659 "A"
text x=12 y=206.8579 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=206.8579 "B"
text x=23.473 y=66.9649 "m1"
text x=18 y=108.6709 "first"
text x=18 y=126.377 "second"
text x=23.473 y=162.083 "m2"
```

### T74. ... and ...text...

```
@startuml
A -> B : m1
...
A -> B : m2
...five minutes later...
A -> B : m3
@enduml
```

`oracle.sh utxt < e01.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      .            .
[... 3 more identical rows elided ...]
      │    m2      │
      │───────────>│
      │            │
      .            .
    five minutes later
      .            .
[... 2 more identical rows elided ...]
      .    m3      .
      .───────────>.
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

`oracle.sh svg < e01.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=18.7047 y=26.9659 "A"
text x=18.7047 y=246.1338 "A"
text x=62.2187 y=26.9659 "B"
text x=62.2187 y=246.1338 "B"
text x=30.1777 y=66.9649 "m1"
text x=30.1777 y=126.6709 "m2"
text x=30.1777 y=201.3589 "m3"
```

### T75. The Unicode ellipsis

```
@startuml
A -> B : m1
…
A -> B : m2
…unicode label…
A -> B : m3
@enduml
```

`oracle.sh utxt < e02.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      .            .
[... 3 more identical rows elided ...]
      │    m2      │
      │───────────>│
      │            │
      .            .
      unicode label.
      .            .
[... 2 more identical rows elided ...]
      .    m3      .
      .───────────>.
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T76. Four dots

```
@startuml
A -> B : m1
....
A -> B : m2
@enduml
```

`oracle.sh utxt < e03.puml` -- exit 0

```
┌─┐  ┌─┐   ┌──┐   ┌─┐
│A│  │B│   │..│   │.│
├─┤  ├─┤   ├──┤---├─┤
└─┘  └─┘   └──┘   └─┘
```

`oracle.sh svg < e03.puml` -- exit 0, data-diagram-type="DESCRIPTION"; `<text>` elements, extracted by grep (x, y, content):

```
text x=9.527 y=61.2749 "A"
text x=83.45 y=61.2749 "B"
text x=192.124 y=61.2749 "."
text x=41.5 y=22.206 "m1"
text x=41.5 y=47.206 "m2"
```

`$PLANTUML -syntax -pipe < e03.puml` (directly; the features README calls this "syntax-checked by the oracle") -- exit 0

```
DESCRIPTION
(4 entities)
```

### T77. An unterminated ...text

```
@startuml
A -> B : m1
...unterminated
A -> B : m2
@enduml
```

`oracle.sh utxt < e04.puml` -- exit 0

```
┌─┐  ┌─┐   ┌──┐   ┌────────────┐
│A│  │B│   │..│   │unterminated│
├─┤  ├─┤   ├──┤---├────────────┤
└─┘  └─┘   └──┘   └────────────┘
```

`oracle.sh svg < e04.puml` -- exit 0, data-diagram-type="DESCRIPTION"; `<text>` elements, extracted by grep (x, y, content):

```
text x=9.527 y=61.2749 "A"
text x=83.45 y=61.2749 "B"
text x=148.5982 y=61.2749 "unterminated"
text x=41.5 y=22.206 "m1"
text x=41.5 y=47.206 "m2"
```

### T78. Six dots, and a label with spaces

```
@startuml
A -> B : m1
......
A -> B : m2
... spaced label ...
A -> B : m3
@enduml
```

`oracle.sh utxt < e05.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      .            .
[... 4 more identical rows elided ...]
      │    m2      │
      │───────────>│
      │            │
      .            .
       spaced label
      .            .
[... 2 more identical rows elided ...]
      .    m3      .
      .───────────>.
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T79. ... inside a delay label

```
@startuml
A -> B : m1
...a...b...
A -> B : m2
@enduml
```

`oracle.sh utxt < e06.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      .            .
      .   a...b    .
      .            .
[... 2 more identical rows elided ...]
      .    m2      .
      .───────────>.
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T80. Baseline: two messages, no gap

```
@startuml
A -> B : m1
A -> B : m2
@enduml
```

`oracle.sh svg < h05.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=12 y=26.9659 "A"
text x=12 y=143.4459 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=143.4459 "B"
text x=23.473 y=66.9649 "m1"
text x=23.473 y=98.6709 "m2"
```

### T81. ||| and ||45||

```
@startuml
A -> B : m1
|||
A -> B : m2
||45||
A -> B : m3
@enduml
```

`oracle.sh utxt < h01.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
[... 25 more identical rows elided ...]
      │    m2      │
      │───────────>│
      │            │
[... 45 more identical rows elided ...]
      │    m3      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

`oracle.sh svg < h01.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=12 y=26.9659 "A"
text x=12 y=245.1519 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=245.1519 "B"
text x=23.473 y=66.9649 "m1"
text x=23.473 y=123.6709 "m2"
text x=23.473 y=200.377 "m3"
```

### T82. ||45| and ||||||

```
@startuml
A -> B : m1
||45|
A -> B : m2
||||||
A -> B : m3
@enduml
```

`oracle.sh utxt < h02.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
[... 45 more identical rows elided ...]
      │    m2      │
      │───────────>│
      │            │
[... 25 more identical rows elided ...]
      │    m3      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

`oracle.sh svg < h02.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=12 y=26.9659 "A"
text x=12 y=245.1519 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=245.1519 "B"
text x=23.473 y=66.9649 "m1"
text x=23.473 y=143.6709 "m2"
text x=23.473 y=200.377 "m3"
```

### T83. Two pipes

```
@startuml
A -> B : m1
||
A -> B : m2
@enduml
```

`oracle.sh utxt < h03.puml` -- exit 200

```
      [From string (line 4) ]

     @startuml
     A -> B : m1
     ||

     ^^^^^^
      The state A cannot be used here. (Assumed diagram type: state)
ERROR
3
The state A cannot be used here. (Assumed diagram type: state)
```

### T84. Spaces inside ||N||

```
@startuml
A -> B : m1
|| 45 ||
A -> B : m2
@enduml
```

`oracle.sh utxt < h04.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1
     ^^^
     || 45 ||
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T85. newpage

```
@startuml
A -> B : m1
newpage
A -> B : m2
@enduml
```

`oracle.sh utxt < p01.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
══════╪════════════╪══════
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T86. newpage with a title, both spellings

```
@startuml
A -> B : m1
newpage Second page
A -> B : m2
newpage : Third page
A -> B : m3
@enduml
```

`oracle.sh utxt < p02.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
══════╪════════════╪══════
      │            │
      │    m2      │
      │───────────>│
      │            │
══════╪════════════╪══════
      │            │
      │    m3      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

`$PLANTUML -tsvg -pipe -pipeimageindex 0 < p02.puml` (directly, oracle.sh has no page selector) -- exit 0; `<text>` elements:

```
text x=12 y=26.9659 "A"
text x=12 y=112.7399 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=112.7399 "B"
text x=23.473 y=66.9649 "m1"
```

`$PLANTUML -tsvg -pipe -pipeimageindex 1 < p02.puml` (directly, oracle.sh has no page selector) -- exit 0; `<text>` elements:

```
text x=12 y=26.9659 "A"
text x=12 y=114.7399 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=114.7399 "B"
text x=23.473 y=68.9649 "m2"
```

`$PLANTUML -tsvg -pipe -pipeimageindex 2 < p02.puml` (directly, oracle.sh has no page selector) -- exit 0; `<text>` elements:

```
text x=12 y=26.9659 "A"
text x=12 y=113.7399 "A"
text x=55.514 y=26.9659 "B"
text x=55.514 y=113.7399 "B"
text x=23.473 y=68.9649 "m3"
```

### T87. ignore newpage

```
@startuml
A -> B : m1
ignore newpage
newpage
A -> B : m2
@enduml
```

`oracle.sh utxt < p03.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T88. autonewpage N is parsed and does nothing

```
@startuml
autonewpage 1
A -> B : m1
A -> B : m2
A -> B : m3
@enduml
```

`oracle.sh utxt < p04.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │    m2      │
      │───────────>│
      │            │
      │    m3      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T89. newpage inside an open group

```
@startuml
alt spans a page
A -> B : m1
newpage
A -> B : m2
end
@enduml
```

`oracle.sh utxt < p05.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  spans a page  │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ║          │            │          ║
═════════════════════╪════════════╪═════════════════════
          ║          │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

`oracle.sh svg < p05.puml` -- exit 0, data-diagram-type="SEQUENCE"; `<text>` elements, extracted by grep (x, y, content):

```
text x=27 y=26.9659 "A"
text x=27 y=139.4459 "A"
text x=70.514 y=26.9659 "B"
text x=70.514 y=139.4459 "B"
text x=25 y=70.9649 "alt"
text x=86.5588 y=69.8268 "[spans a page]"
text x=38.473 y=93.6709 "m1"
```

### T90. @newpage

```
@startuml
A -> B : m1
@newpage
A -> B : m2
@enduml
```

`oracle.sh utxt < p06.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
══════╪════════════╪══════
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T91. NewPage in mixed case

```
@startuml
A -> B : m1
NewPage
A -> B : m2
@enduml
```

`oracle.sh utxt < p07.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
══════╪════════════╪══════
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T92. note left A without of

```
@startuml
A -> B : m1
note left A : no of
@enduml
```

`oracle.sh utxt < n29.puml` -- exit 0

```
          ┌─┐          ┌─┐
          │A│          │B│
          └┬┘          └┬┘
           │    m1      │
           │───────────>│
           │            │
  ╔═══════╗│            │
  ║no of ░║│            │
  ╚═══════╝┴┐          ┌┴┐
          │A│          │B│
          └─┘          └─┘
```

### T93. note over with no participant

```
@startuml
A -> B : m1
note over : no participant
@enduml
```

`oracle.sh utxt < n30.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1
     ^^^^^^^^^^^^^^^^^^^^^
     note over : no participant
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T94. end note closes an open group

```
@startuml
alt open
A -> B : m1
end note
A -> B : m2
@enduml
```

`oracle.sh utxt < g29.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  open          │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                     │            │
                     │    m2      │
                     │───────────>│
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T95. An arrow note looks back past a divider

```
@startuml
A -> B : m1
== divider ==
note right : after a divider
@enduml
```

`oracle.sh utxt < n31.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │ ╔═════════════════╗
      │───────────>│ ║after a divider ░║
      │            │ ╚═════════════════╝
      │            │
      │          ╔═╧═══════╗
══════╪══════════╣ divider ╠══════════════════
      │          ╚═╤═══════╝
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T96. A block note with no body lines

```
@startuml
A -> B : m1
note over A
end note
A -> B : m2
@enduml
```

`oracle.sh utxt < n32.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T97. An arrow note attaches to a ref

```
@startuml
A -> B : m1
ref over A, B : a ref
note right : on the ref
@enduml
```

`oracle.sh utxt < n33.puml` -- exit 0

```
     ┌─┐                    ┌─┐
     │A│                    │B│
     └┬┘                    └┬┘
      │         m1           │
      │─────────────────────>│
      │                      │
╔═════╪╤═════════════════════╪═════╗  ╔════════════╗
║ REF  │                     │     ║  ║on the ref ░║
╟──────┘                     │     ║  ╚════════════╝
║ a ref                      │     ║
╚══════════════════════════════════╝
     │A│                    │B│
     └─┘                    └─┘
```

**The engines differ on this note** (measured 2026-10-05 by
lane-puml-ref on the 1.2026.3 binary, `-tsvg -pipe`, on the source
above): the default engine's `svg` draws the ref and **drops the note**
(no `on the ref` text), while `utxt` (above) and teoz (`!pragma teoz
true`: `on the ref` at y 107.67, between the ref's texts at 99.67 and
119.60) draw it on the ref's row. The shard follows teoz (Decision A).

### T98. Two spaces between end and note

```
@startuml
A -> B : m1
note over A
  body
end  note
A -> B : m2
@enduml
```

`oracle.sh utxt < n34.puml` -- exit 200

```
      [From string (line 3) ]

     @startuml
     A -> B : m1
     ^^^^^^
     note over A
      Syntax Error? (Assumed diagram type: sequence)
ERROR
2
Syntax Error? (Assumed diagram type: sequence)
```

### T99. Unequal indentation in a block note

```
@startuml
A -> B : m1
note over A
    four
  two
end note
@enduml
```

`oracle.sh utxt < n35.puml` -- exit 0

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
  ╔═══╧════╗       │
  ║  four ░║       │
  ║two     ║       │
  ╚════════╝      ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T100. A gap inside a group

```
@startuml
A -> B : m1
alt x
A -> B : m2
|||
end
@enduml
```

`oracle.sh utxt < g30.puml` -- exit 0

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │    m1      │
                     │───────────>│
                     │            │
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  x│            │          ║
          ╟──────┘   │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ║          │            │          ║
[... 24 more identical rows elided ...]
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```


### T101. An arrow note after `return` attaches to the return

Measured 2026-10-04 by lane-puml-fold05, from burl-ff's probe sources,
with the binary run directly (`$PLANTUML -tsvg -pipe`, `$PLANTUML` the
1.2026.3 path above) rather than through `oracle.sh`. teoz first:

```
@startuml
!pragma teoz true
participant A
participant B
A -> B ++ : m1
return r1
note right : NOTEONRET
@enduml
```

exit 0; `<text>` elements other than the heads (content, x, y), and the
horizontal `<line>`s (the arrows):

```
m1        x=28.473 y=69.9649
r1        x=38.473 y=101.6709
NOTEONRET x=86.064 y=107.6709
arrow x1=21.473 x2=59.064 y=75.7739    (m1)
arrow x1=26.473 x2=64.064 y=107.4799   (r1, the return)
```

The default engine, the same source without the pragma:

```
m1        x=23.473 y=66.9649
r1        x=33.473 y=101.6709
NOTEONRET x=76 y=104.6709
arrow x1=16.473 x2=49.064 y=72.7739    (m1)
arrow x1=21.473 x2=59.064 y=107.4799   (r1)
```

The note is on the return's row under both engines (107.67 against
107.48; 104.67 against 107.48), not on m1's (75.77; 72.77). The
absence control, a note after a gap and no return, stays on m1's row:

```
@startuml
!pragma teoz true
participant A
participant B
A -> B : m1
|||
note right : NOTEAFTERGAP
@enduml
```

```
m1           x=28.473 y=69.9649
NOTEAFTERGAP x=76.064 y=75.9649
arrow x1=21.473 x2=59.064 y=75.7739    (m1)
```

### T102. An arrow note after `else` is accepted and not drawn

Measured as T101. The default engine, `-tutxt -pipe`, exit 0:

```
@startuml

participant A
participant B
alt x
A -> B : m1
else y
note right : NOTEONELSE
A -> B : m2
end
@enduml
```

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗
          ║ ALT  │  x│            │          ║
          ╟──────┘   │            │          ║
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╠══════════╪════════════╪══════════╣
          ║ [y]      │            │          ║
          ║          │    m2      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

`NOTEONELSE` is in no `<text>` element of either engine's `svg` (teoz:
`alt`, `[x]`, `[y]`, `m1`, `m2` and the heads; default engine the same),
and both exit 0. The positive control, the same note after `end`, is
drawn (T59):

```
@startuml
participant A
participant B
alt x
A -> B : m1
end
note right : NOTEONEND
@enduml
```

```
                    ┌─┐          ┌─┐
                    │A│          │B│
                    └┬┘          └┬┘
                     │            │
          ╔══════╤═══╪════════════╪══════════╗  ╔═══════════╗
          ║ ALT  │  x│            │          ║  ║NOTEONEND ░║
          ╟──────┘   │            │          ║  ╚═══════════╝
          ║          │    m1      │          ║
          ║          │───────────>│          ║
          ╚══════════╪════════════╪══════════╝
                    ┌┴┐          ┌┴┐
                    │A│          │B│
                    └─┘          └─┘
```

### T103. A `ref` is not an event a `deactivate` can attach to

Measured 2026-10-04 by lane-puml-ref with the 1.2026.3 binary run
directly (`$PLANTUML -tutxt -pipe`), not through `oracle.sh`. A
`deactivate` with only a `ref` before it is the same error as one with
nothing before it: `Reference` is not an `EventWithDeactivate`
(`Reference.java:55`).

```
@startuml
participant A
ref over A : r
deactivate A
@enduml
```

exit 200; the last lines of stdout:

```
ERROR
3
You cannot deactivate here (Assumed diagram type: sequence)
```

The control, with no `ref`: also exit 200, with the same message on its own line 2.

```
@startuml
participant A
deactivate A
A -> A : x
@enduml
```

### T104. A `ref` does not end "just after a ..."

Measured as T103. An `activate` after a delay is an error, and a `ref`
between the two does not clear it: only a message does (the activation
fold's `arrive`).

```
@startuml
A -> B : m1
...
ref over A : r
activate A
A -> B : m2
@enduml
```

exit 200; the last lines of stdout:

```
ERROR
4
You cannot Activate/Deactivate just after a ... (Assumed diagram type: sequence)
```

### T105. A `ref` takes no number

Measured as T103. The two messages around a `ref` are numbered 1 and 2.

```
@startuml
autonumber
A -> B : m1
ref over A, B : r
A -> B : m2
@enduml
```

exit 0; the two labels:

```
𝟏 m1
𝟐 m2
```

### T106. The note keyword glued to its position word is a note

Measured 2026-10-05 by lane-puml-h23 with the 1.2026.3 / 208af3a binary
run directly (`$PLANTUML -tutxt -pipe`, and `-syntax -pipe` for the
second column), not through `oracle.sh`. Every source is the frame
below with the line in the first column as its line 4; a three-line
source is always `Syntax Error?`, so the frame has four.

```
@startuml
participant A
A -> A : m
<line 4>
@enduml
```

| line 4 | exit | `-syntax` |
|---|---|---|
| `noteleft of A : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteright of A : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteover A : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `hnoteleft of A : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `rnoteleft of A : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `NOTELEFT of A : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `/noteleft of A : n` | 0 | `SEQUENCE` / `(1 participants)` |

`noteleft of A : n`, stdout, trailing blanks stripped:

```
      ┌─┐
      │A│
      └┬┘
       │────┐
       │    │ m
       │<───┘
       │
  ╔═══╗│
  ║n ░║│
  ╚═══╝┴┐
      │A│
      └─┘
```

The note is drawn left of A, as `note left of A : n` draws it. The
grammar allows it: `style` is followed by `stereo`, which is `ws*`
around an optional `<<...>>` (G25), so nothing separates `note` from
`left` but optional whitespace.

### T107. Glued arrow notes, `noteacross`, `noteover` two, and the block forms

Measured as T106, same frame; a multi-line entry is lines 4 onward,
`⏎` marking a line break. The last row's frame declares `participant B`
as its line 3 in place of `A -> A : m`.

| line 4 on | exit | `-syntax` |
|---|---|---|
| `noteleft : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteright : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteacross : n` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteleft of A ⏎ n ⏎ end note` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteleft ⏎ n ⏎ end note` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteacross ⏎ n ⏎ endnote` | 0 | `SEQUENCE` / `(1 participants)` |
| `hnoteover A ⏎ n ⏎ endhnote` | 0 | `SEQUENCE` / `(1 participants)` |
| `noteover A, B : n` | 0 | `SEQUENCE` / `(2 participants)` |

`noteleft : n`, stdout, trailing blanks stripped: the note sits against
the self-message, as an arrow note does (T45).

```
      ┌─┐
      │A│
      └┬┘
  ╔═══╗│────┐
  ║n ░║│    │ m
  ╚═══╝│<───┘
      ┌┴┐
      │A│
      └─┘
```

### T108. What gluing does not allow

Measured as T106, same frame. The whitespace after the position word is
still required (`noteleftof`), the keyword is still `note` (`notes`),
and a line beginning `note...` that no note form matches is not a note:
`notebook -> A` is a message from a participant named `notebook`.

| line 4 | exit | `-syntax` |
|---|---|---|
| `noteleftof A : n` | 200 | `ERROR` / `3` / `Syntax Error? (Assumed diagram type: sequence)` |
| `notes left of A : n` | 200 | `ERROR` / `3` / `Syntax Error? (Assumed diagram type: sequence)` |
| `notebook -> A : x` | 0 | `SEQUENCE` / `(2 participants)` |

### T109. A note's colour must be one the oracle knows, in every note form

Measured as T106, same frame (the over-two row with `participant B` as
line 3). `ERROR` / `N` is the error's position counted from
`@startuml` as 0, so `3` is line 4 and `5` is line 6 (09, S3).

| line 4 on | exit | `-syntax` |
|---|---|---|
| `note left of A #yllow : y` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `note left of A #12345Z : y` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `note left of A #red-yllow : y` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `note over A #yllow : y` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `note over A, B #yllow : y` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `note across #yllow : y` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `note left #yllow : y` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `note left of A #yllow ⏎ y ⏎ end note` | 200 | `ERROR` / `5` / `No such color (Assumed diagram type: sequence)` |
| `note left of A #yellow : y` | 0 | `SEQUENCE` / `(1 participants)` |
| `note left of A #YELLOW : y` | 0 | `SEQUENCE` / `(1 participants)` |
| `note left of A #123456 : y` | 0 | `SEQUENCE` / `(1 participants)` |

The block note's error is reported on its closer, line 6: the block
command reads its colour when the block is complete. `note left of A
#yllow : y`, stdout, the last lines:

```
     ^^^^^^^^^^^^^^^^^^^^
      No such color (Assumed diagram type: sequence)
```

### T110. A group line's colours must be ones the oracle knows

Measured as T106, with this frame; the group is lines 4 onward:

```
@startuml
participant A
participant B
<lines 4 on>
@enduml
```

| lines 4 on | exit | `-syntax` |
|---|---|---|
| `alt #yllow x ⏎ A -> B : m ⏎ end` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `alt#yllow x ⏎ A -> B : m ⏎ end` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `alt #12345Z x ⏎ A -> B : m ⏎ end` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `alt x ⏎ A -> B : m ⏎ else #yllow y ⏎ A -> B : m ⏎ end` | 200 | `ERROR` / `5` / `No such color (Assumed diagram type: sequence)` |
| `alt x ⏎ A -> B : m ⏎ end #yllow` | 200 | `ERROR` / `5` / `No such color (Assumed diagram type: sequence)` |
| `alt #yellow x ⏎ A -> B : m ⏎ end` | 0 | `SEQUENCE` / `(2 participants)` |
| `alt #red #yllow x ⏎ A -> B : m ⏎ end` | 0 | `SEQUENCE` / `(2 participants)` |
| `alt #yllow-red x ⏎ A -> B : m ⏎ end` | 0 | `SEQUENCE` / `(2 participants)` |

Only the two colour slots of the grammar are checked (G1:
`[#colour1] [ws #colour2]`). In `alt #red #yllow x` the second `#` token
is the start of the comment, so `#yllow x` is the label and nothing
looks it up. `#yllow-red` is not a `\#\w+` slot followed by whitespace,
so it is the comment too.

### T111. A `ref`'s colour must be one the oracle knows

Measured as T110, same frame.

| lines 4 on | exit | `-syntax` |
|---|---|---|
| `ref#yllow over A : r ⏎ A -> B : m` | 200 | `ERROR` / `3` / `No such color (Assumed diagram type: sequence)` |
| `ref#pink over A : r ⏎ A -> B : m` | 0 | `SEQUENCE` / `(2 participants)` |

### T112. An empty one-line note and a block with one blank line are drawn as an empty box; a block with no body lines is not drawn

Measured 2026-10-05 by lane-puml-h23 with the 1.2026.3 / 208af3a binary
run directly (`$PLANTUML -tutxt -pipe`), not through `oracle.sh`. All
three give burl's parser the text `""`, so the text alone cannot say
which is drawn; `Note#body_lines` (1, 1, 0) does.

An empty one-line note (as T58), exit 0:

```
@startuml
A -> B : m1
note over A :
A -> B : m2
@enduml
```

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
    ╔═╧═╗          │
    ║  ░║          │
    ╚═╤═╝          │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

A block note whose body is one blank line, exit 0: the same picture.

```
@startuml
A -> B : m1
note over A

end note
A -> B : m2
@enduml
```

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
    ╔═╧═╗          │
    ║  ░║          │
    ╚═╤═╝          │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

A block note with no body lines (T96, re-run), exit 0: no note.

```
@startuml
A -> B : m1
note over A
end note
A -> B : m2
@enduml
```

```
     ┌─┐          ┌─┐
     │A│          │B│
     └┬┘          └┬┘
      │    m1      │
      │───────────>│
      │            │
      │    m2      │
      │───────────>│
     ┌┴┐          ┌┴┐
     │A│          │B│
     └─┘          └─┘
```

### T113. A block's colour is checked on its closer, and a note's only when it has a body

Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 / 208af3a
binary run directly (`$PLANTUML -syntax`), this frame, the block from
line 3:

```
@startuml
A -> B : m
<lines 3 on>
A -> B : n
@enduml
```

| lines 3 on | `-syntax` |
|---|---|
| `note over A #nosuchcolour ⏎ text ⏎ more ⏎ end note` | `ERROR` / `5` / `No such color (Assumed diagram type: sequence)` |
| `hnote over A #nosuchcolour ⏎ text ⏎ endhnote` | `ERROR` / `4` / `No such color (Assumed diagram type: sequence)` |
| `rnote over A #nosuchcolour ⏎ text ⏎ endrnote` | `ERROR` / `4` / `No such color (Assumed diagram type: sequence)` |
| `note left #nosuchcolour ⏎ text ⏎ end note` | `ERROR` / `4` / `No such color (Assumed diagram type: sequence)` |
| `note over A #nosuchcolour ⏎ end note` | `SEQUENCE` / `(2 participants)` |
| `note over A #nosuchcolour : text` | `ERROR` / `2` / `No such color (Assumed diagram type: sequence)` |
| `ref#nosuchcolour over A ⏎ text ⏎ end ref` | `ERROR` / `4` / `... NoSuchColorException (Assumed diagram type: sequence)` |
| `ref#nosuchcolour over A ⏎ x ⏎ end` | `ERROR` / `4` / the same |
| `ref#nosuchcolour over A ⏎ end ref` | `ERROR` / `3` / the same |
| `ref#nosuchcolour over A : t` | `ERROR` / `2` / `No such color (Assumed diagram type: sequence)` |

Every block reports its colour on its closer's line, the position
counted from `@startuml` as 0 (09, S3): the block command reads its
colour when it executes the whole block. A note block with no body
lines is never made into a note (T96, T112), so its colour is never
looked up and the diagram is accepted. A block `ref` is made even when
empty, and its colour is looked up through `HColorSet.getColor`
directly, which throws: the oracle prints the Java stack trace on
stderr ("You should send a mail to plantuml@gmail.com with this log")
and reports the exception on the closer's line, exit 200.

### T114. A link on a note is accepted on every form, and drawn as an `<a>` around the note

Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 / 208af3a
binary run directly, this frame, line 3 varied:

```
@startuml
A -> B : m
<line 3 on>
@enduml
```

| line 3 on | `-syntax` | the svg |
|---|---|---|
| `note over A [[http://x.example/p]] : text` | `SEQUENCE` / `(2 participants)` | the note inside `<a href="http://x.example/p" ...>` |
| `note over A [[http://x.example/p label]] : text` | the same | the same `href`, and `title` the URL; the label is not drawn |
| `note over A [[http://x.example/p]] ⏎ text ⏎ end note` | the same | the same |
| `note over A #pink [[http://x.example/p]] : text` | the same | the same |
| `note left [[http://x.example/p]] : text` | the same | the same, the `<a>` written twice |
| `hnote over A [[http://x.example/p]] : text` | the same | the same |
| `note across [[http://x.example/p]] : text` | the same | the same |
| `note over A <<s>> [[http://x.example/p]] : text` | the same | the same |
| `note over A : see [[http://x.example/p]]` | the same | a link in the text, drawn as its URL |

The `-tutxt` picture of each linked note is byte-identical to the same
note without its link: text art draws no link.

### T115. Whitespace after `of` in a participant note, one-line and block

Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 / 208af3a
binary run directly (`-syntax`), each line after `A -> B : m1` (`⇥`
for a tab):

| line | `-syntax` |
|---|---|
| `note left of  A : x`, `note right of  A : x` | `CLASS (3 entities)` (T52) |
| `hnote left of  A : x`, `& note left of  A : x` | `ERROR 2` |
| `note left of  A`, `body`, `end note` (a block) | `SEQUENCE (2 participants)` |
| `note left of⇥A : x`, `note left  of A : x`, `note over  A : x`, `note left of A  : x` | `SEQUENCE (2 participants)` |

`FactorySequenceNoteCommand.java:84` (the block's opener) takes
`of[%s]+`, and `:101` (the one-line form) `of[%s]`: one character. With
two, `(?:of[%s])?` cannot take them, `of` is read as the participant,
and `A` is left over, so no sequence command matches the line. A plain
`note` line is then a class diagram's; `hnote` and `& note` are
nobody's. burl's parser afterwards agrees on all nine, and on burl-ff's
50 U+000B and two-space keyword sources.

## Where burl differs

### CONFORMANCE.md's rows for this area, re-read against 1.2026.3

Copied from `CONFORMANCE.md` (Notes; Grouping; Dividers, delays and
gaps; the `ref` row of *What it refuses*). The last column is new. It
records what this document measured against each row. Every row was
measured against `src/plantuml.cr` (at `ddb01d03`) by feeding the
probe files to `PlantUML.parse`.

| The rule (CONFORMANCE.md) | This shard | Asserted by | Re-measured here |
|---|---|---|---|
| Six placements: `left`, `right`, `left of X`, `right of X`, `over X`, `over X, Y` | `NotePosition`, with the named participants | `reads every note placement` | Holds (T40, T41, T45). The oracle has more: `top`, `bottom`, `across` (D15, D22). `left X` without `of` is the oracle's `left of X` (D23). |
| A note with no `:` runs until `end note` | Lines joined with newlines | `reads a multi-line note terminated by end note` | Holds (T42). The row does not cover a `:` followed by nothing: the oracle reads that as a one-line empty note, and burl as a block (D20). |
| `hnote` is a hexagon and `rnote` is a rectangle | `NoteShape` | `reads hnote and rnote as note shapes` | Holds (T43 `svg`). `utxt` cannot tell them apart. |
| A note may carry a background colour before its `:` | Read, recorded, not acted on | `reads a note's background colour without acting on it` | Holds (T44). A stereotype in the same slot is not read (D19). |
| A note may name a participant that does not exist yet | It is created, like any first mention | `reads every note placement` | Holds (T48). The new column goes at the right. |
| `note over X, Y` spans the columns *between* X and Y as well | The span is a renderer question; this records the two named ends | not yet | Holds, in either order (T41 `svg`). |
| Seven opening keywords: `alt`, `opt`, `loop`, `par`, `break`, `critical`, `group` | `GroupKind` (plus `par2`) | `reads every group-opening keyword` | **Nine.** `par2` and `partition` are keywords too (`GroupingType.java:43-56`; T1, T26). `partition` is D2. |
| `else` separates branches, and may repeat | `GroupElse`, with its optional label | `reads every group-opening keyword` | Holds (T4, T14). `also` is the same rule (D1). |
| **`and` is not a keyword.** `par ... and ... end` is a syntax error | Refused by name, saying to use `else` | `refuses and as a par separator, because the reference implementation does` | Holds under 1.2026.3 (T25). |
| Every group closes with `end` | `GroupEnd` | `reads every group-opening keyword` | Holds. A stray `end` is an error (D7). |
| `end group`, `end note`, `end box`, `end title` are all accepted | The qualified forms close the same way | `accepts end group as well as a bare end` | **Overstated for burl.** The oracle accepts `end` followed by any words as END (T12, T94). burl accepts only `end` followed by a group keyword or `ref`, so `end note` closing a group is unsupported in burl (D6). `end box` belongs to `CommandBoxEnd`, which is registered ahead of grouping (`SequenceDiagramFactory.java:124-126`), so it is not a group closer. `end title` is area 01's. |
| `group Label [second]` draws a second label on the frame | `#secondary_label` | `reads a group's bracketed second label` | Holds for `group` (T5). On any other keyword the oracle keeps the bracket in the label, while burl still splits it off (D5). |
| A group's label is free text | `loop 1000 times` is one label, not a count | `reads every group-opening keyword` | Holds (T8). A colour after the keyword is not label text (D4). |
| An unclosed group is not an error to the oracle | Nothing checks the balance here either | not yet | Holds: exit 0 (T18). What gets drawn depends on the engine (D8). |
| Groups nest | The elements are a flat stream with open/close markers; nesting is the renderer's to rebuild | not yet | Holds (T13). The rebuild is *The group fold* above. |
| `== text ==` is a divider across every lifeline | `Divider` | `reads a == divider and its text` | Holds (T68), including inside a group (T15). Extra `=` belong to the text (D26). |
| `...` is a delay, and `...text...` a labelled one | `Spacer::Kind::Delay` | `reads ... as a delay, with or without text` | Holds (T74). `…` is a delay too (D27). |
| `\|\|\|` is vertical space, and `\|\|42\|\|` is 42 pixels of it | `Spacer::Kind::Gap` | `reads both vertical-gap forms, bare and with a pixel count` | Holds: +25 and +N px (T81). `\|\|N\|` and `\|\|\|\|+` are gaps too (D28). |
| A construct that is in the grammar and not implemented is distinguished from one that is out of scope | `Unsupported::Reason` has both | `names a skin as not implemented rather than dropping it` | Held for `ref` (D11) until 2026-10-04, when `ref` became read; the example now names `skin`. `newpage` and its kin are in the grammar and get the out-of-scope reason (D29). |
| (Oracle note) The ASCII backend cannot *draw* notes, dividers, delays or `ref` frames | -- | -- | **False under 1.2026.3.** `utxt` draws all four (T40, T68, T74, T29). |

### Departures, extended

"Deliberate" means burl chooses to differ, with the reason given.
"Defect" means the parser disagrees with the oracle and nothing argues
for it. "Renderer" means the parser is right and the difference is the
renderer's to honour. The *burl today* column is burl as this
document measured it, at `ddb01d03`; the *Kind* column opens with the
row's status since then: **FIXED** (and by which lane; no commit is cited, as a lane branch is squashed when it merges), **DELIBERATE**, or
**DEFECT, open** / **OPEN** with the reason it was left. Each fix is
asserted by an example in `../spec/groups_notes_spec.cr` naming its
row. Scenario names are from `../features/05-groups-notes-dividers.feature`,
as they read after the fix.

| # | Construct | Oracle (1.2026.3) | burl today | Kind | Scenario |
|---|---|---|---|---|---|
| D1 | `also` | Same as `else` (T4) | `Unsupported`, out of scope | **FIXED** (lane 05). Was a defect. `also` is `GroupElse` | `also is else` |
| D2 | `partition Label ... end` | A group (T26) | `Unsupported` | **FIXED** (lane 05). Was a defect. `GroupKind::Partition` | `partition opens a group` |
| D3 | `& group` (parallel group, teoz) | Starts level with the previous group (T27) | `Unsupported "&"` | **FIXED** (lane 05). Was deliberate for now; small, so done. `GroupStart#parallel?`. The default engine accepts `&` too (exit 0, probed without the pragma), so the pragma was not the gate | -- |
| D4 | `alt #pink label`, `alt#gold #blue label` | Colours taken out; label `label` (T9) | Label `#pink label`; the colour is not recorded | **FIXED** (lane 05). Was a defect. The glued colour is `GroupStart#color` (header), the spaced one `#body_color`, and an `else`'s is `GroupElse#color`; none is in the label. A colour glued to `else`, `also` or `end` is refused, as the rule excludes it | `a colour after the keyword is not part of the label` |
| D5 | `alt label [x]` | Label `label [x]`; only `group` splits a bracket (T6) | `label` = `label`, `secondary_label` = `x` | **FIXED** (lane 05). Was a defect. Only `group` splits, by `CommandGrouping.java:82-83`'s pattern | `a trailing bracket on alt stays in the label` |
| D6 | `end <any words>`, and `end note` closing a group | END (T12, T94) | `Unsupported "end"` unless the word is a group keyword or `ref` | **FIXED** (lane 05). Was a defect. `end` followed by any words is `GroupEnd` | `end followed by arbitrary words closes a group`, `end note closes an open group` |
| D7 | `end`, `else` or `end ref` with no group open | Exit 200, `Cannot create group` (T21-T24) | `GroupEnd` / `GroupElse`; renderable | **FIXED** (lane 05). A stray `else`, `also`, `end` or `end ref`, and an `else` after its group closed (T23), are refused OutOfScope with the oracle's `Cannot create group`. Area 09's scenario asserting the old reading is rewritten with it | `burl refuses a stray end`, `burl refuses a stray else` |
| D8 | Unclosed group at `@enduml` | Exit 0. Default engine: no frame, space kept (T18, T19). teoz: frame to the end (T20) | Renderable; the parser does not check | **DELIBERATE (renderer).** The parser is right; the spec adopts teoz for the fold | `a group left open at the end encloses everything after its start` |
| D9 | `par2` | No frame, branches side by side (T2); teoz crashes (T3) | An ordinary `GroupStart` of kind `Par2` | **DELIBERATE (renderer)**, unsettled (open question 2). The parser records `Par2` | -- |
| D10 | A diagram with no participants (only a divider, or only a group) | Exit 200 (T72, T28) | Renderable, with no participants (before `c415a877`) | FIXED by lane 01 (`c415a877`, its D4): refused, `Unsupported` "empty diagram" | `burl refuses a diagram holding only a divider as empty` |
| D11 | `ref over ...` | Drawn (T29-T36) | A `Ref` element: its participants (each once, created if new), its text, its glued colour and link | **FIXED** (lane-puml-ref, 2026-10-04): Paul ruled "Read and draw it". Until then this row was **DELIBERATE**, refusing both forms as NotImplemented because "a reference frame points at a diagram burl has no way to resolve"; the oracle resolves nothing either, and only draws a labelled frame. The forms the oracle rejects stay OutOfScope (D12, D13). The frame itself is drawn by plan 318's slice 4 | `a one-line ref is read over the participants it names`, `a block ref loses only the indentation its lines share` |
| D12 | A multi-line `ref` closed by a bare `end` | Closed (T34) | `skip_to_end` waits for `end ref`, runs to end of input, swallows `@enduml`; later messages lost, diagram incomplete | **FIXED** (lane 05). Was a defect. The block now closes on `end`, `end ref` or `endref` (`"end" [ws] ["ref"]`), and one with no closer is refused on its opening line as out of scope, with the lines after it read as usual (T38) | `burl closes a multi-line ref on a bare end and keeps what follows` |
| D13 | `ref A, B : x` (no `over`) | Syntax error (T37) | `Unsupported "ref"`, **NotImplemented** | **FIXED** (lane 05). Was a defect in the reason. Now `OutOfScope`, naming the missing `over` | -- |
| D14 | `note over A, B, C` | Syntax error (T49) | A `Note` over three participants | **FIXED** (lane 05). Was a defect. Refused as `Unsupported "note"`, OutOfScope; `C` is not created | `burl refuses note over three participants` |
| D15 | `note across : x` | Across every column (T50) | `Unsupported "note"` | **FIXED** (lane 05). Was a gap. `NotePosition::Across`, no participants, one-line and block; `accross` is refused OutOfScope with the oracle's own message (T51) | `note across is a note` |
| D16 | `note left of  A` (two spaces) | Not sequence syntax; reclassified as CLASS, exit 0 (T52); `hnote` or `& note` a syntax error (T115) | A `LeftOf` note on A | **FIXED** (lane-puml-parse2, 2026-10-05), on Paul's ruling of open question 4 that day: "Refuse by name". The one-line form takes exactly one whitespace character after `of`, as the oracle's `of[%s]` does; more is refused as `Unsupported "note"`, OutOfScope, with its own detail. A block's opener keeps `of[%s]+` (T115). Until then this row said: "OPEN, left as is. Undecided (open question 4): the oracle does not reject the line, it draws a class diagram, which burl cannot follow", and burl read the line as a note on A | `burl refuses two spaces after of in a one-line note`, `burl reads two spaces after of in a block note's opener` |
| D17 | `note left of [` | Syntax error (T54) | A `LeftOf` note naming `[` | **FIXED** (lane 05). Was a defect. A note's participant must be a `qname`; refused OutOfScope | `burl refuses a note on the diagram's edge` |
| D18 | `/ note ...` (merge onto the previous row) | Accepted, deprecated (T56) | `Unsupported "/"` | **FIXED** (lane 05). Was a gap. A leading `/` or `&` is read as `Note#merged?` | `a leading slash merges a note onto the previous note's row` |
| D19 | `note over A <<warn>> : x` | The stereotype styles the note; participants stay A and B (T57) | Creates a participant `A <<warn>>` | **FIXED** (lane 05). Was a defect. The stereotype, in either slot, is `Note#stereotype`, read and not acted on | `a note stereotype is not part of the participant name` |
| D20 | `note over A :` (a colon and no text) | A one-line empty note; the diagram continues (T58) | Taken as a block note. It swallows every later line, `@enduml` included, so the diagram is incomplete | **FIXED** (lane 05). Was the worst defect here. A `:` makes the note one-line whatever follows it; the text is `""` | `a one-line note with empty text is a note, and the diagram continues` |
| D21 | A block note with no body lines; an arrow note with nothing before it | Not drawn (T96, T46) | A `Note` with text `""`; a `Left` note with no anchor | **DELIBERATE (renderer).** The parser records the note; not drawing it is the renderer's to honour. Since 2026-10-05 (lane-puml-h23) the model says which: `Note#body_lines` is 0 for a block with no body lines and `Note#drawn?` is false, while an empty one-line note and a block with one blank line, both drawn as an empty box, have 1 (T112) | `burl keeps a block note with no body lines as an empty note`, `an arrow note with nothing before it attaches to nothing`, `an empty one-line note has one body line`, `a block note with one blank line has one body line`, `a block note with no body lines has none` |
| D22 | `note top :`, `note bottom :` | Accepted; drawn as left notes by 1.2026.3 (T60) | `Unsupported "note"` | **FIXED** (lane 05). Was a gap. `NotePosition::Top` / `::Bottom`, arrow notes with no participant | `note top is an arrow note` |
| D23 | `note left A : x` (no `of`) | `left of A` (T92) | `NotePosition::Left` (an arrow note) that also names A | **FIXED** (lane 05). Was a defect. `LeftOf` / `RightOf` with the participant, one-line and block | not yet (no step names `Left` with a participant) |
| D24 | `note over : x` | Syntax error (T93) | An `Over` note with no participant | **FIXED** (lane 05). Was a defect. Refused as `Unsupported "note"`, OutOfScope | `burl refuses note over with no participant` |
| D25 | `\n` in a one-line note or a divider | A line break (T65, T73) | Kept as the two characters `\n` | **DELIBERATE (renderer).** burl records the source text of a note or divider, `\n` included, and the break is the renderer's to make: area 03 keeps a label's `\n` the same way, so the two stay one rule | -- |
| D26 | `===x===` | Text `=x=` (T69) | Text `x` | **FIXED** (lane 05). Was a defect. The label is greedy between the outer `==`, then trimmed | `burl keeps extra equals signs in a divider's text` |
| D27 | `…` and `…text…` | Delays (T75) | `Unsupported` | **FIXED** (lane 05). Was a gap. `…` stands for `...` on either side | `burl reads the Unicode ellipsis as a delay` |
| D28 | `\|\|45\|`, `\|\|\|\|\|\|` | Gaps of 45 and 25 (T82) | `Unsupported` | **FIXED** (lane 05). Was a defect. `\|\|` digits then one or more `\|`. A count past Int32 is refused OutOfScope, where the oracle fails with a NumberFormatException (area 09, T85) | `burl reads a gap closed by a single pipe` |
| D29 | `newpage [title]`, `@newpage`, `ignore newpage`, `autonewpage N` | Accepted (T85-T91) | `Unsupported`, **OutOfScope**, "not a line of the sequence grammar" | **FIXED** (lane 01, `frame.cr` `frame_line`, its D9; tried before this area's dispatch). All four are `Unsupported`, **NotImplemented**, as `newpage`, `ignore newpage` or `autonewpage`. Not parsed as a page element: areas 01, 06 and 08 assert a diagram with `newpage` is refused, and nothing draws pages. *2026-10-04, lane-puml-06b, on Paul's ruling "Read it now":* `newpage [title]` and `@newpage` are a `Newpage` element and the diagram is renderable; `ignore newpage` and `autonewpage` stay refused. Drawing the pages is slice 5's. *2026-12-06, plan 318 SEQPAGE:* `ignore newpage` and `autonewpage` are read and drawn as 01 S19 says | `burl reads newpage as a page break between messages`, `burl reads autonewpage as a setting that draws nothing` |
| D30 | `end  note` (two spaces) | Not a closer; the note is unclosed and the diagram is a syntax error (T98) | Closes the note (`end\s*[hr]?note`) | **FIXED** (lane 05). Was a defect. The closer is `end [ws] (note\|hnote\|rnote)` with at most one whitespace character; a note with no closer is refused OutOfScope on its opening line, and the lines after it are read as usual (T63) | `end with two spaces before note does not close a note` |
| D31 | A block note with unequal indentation | Only the shared indentation is removed; `  four` keeps two spaces (T99) | Each line is stripped: `four` | **FIXED** (lane 05). Was a defect. Only the shared indentation is removed; blank lines are kept and do not count | `a block note keeps the indentation its lines do not share` |
| D32 | An arrow note (`left`, `right`, `top`, `bottom`) whose anchor is an `else` | Accepted, exit 0, the note silently not drawn, both engines (T102) | -- (new row, 2026-10-04: before this the note was kept, and the group fold attached it to the else) | **DELIBERATE.** Paul, 2026-10-04: "Refuse it by name". The shard's rule that no line is ever discarded wins over following the oracle into a silent drop. Refused as `Unsupported "note"`, OutOfScope, "a note after `else` is not drawn by PlantUML". The anchor is the group fold's (S20): the `else` is the last anchor before the note, looking back past notes, dividers, spacers and lifeline events | `burl refuses an arrow note after else, which the oracle drops` |
| D33 | `noteleft of A : n`, `noteleft : n`, `noteacross : n` and the other glued forms (G25) | Notes, exit 0 (T106, T107) | `Unsupported "noteleft"`, OutOfScope, "not a line of the sequence grammar": dispatch required a word boundary after `note` | **FIXED** (lane-puml-h23, 2026-10-05). Was a defect, found by the support seat. A line beginning `[hr]?note` with no word boundary is read as a note when one of the note forms matches it, and is left to the rest of dispatch otherwise, so `notebook -> A` stays a message (T108) | `a note glued to its position word is read as a note`, `glued note, hnote and rnote forms are notes`, `a glued arrow note is placed against the message`, `glued across and over-two notes are notes`, `a glued block note is a note`, `the position word still needs a space after it`, `a line beginning note that no note form matches is not a note` |
| D34 | An unknown colour name or malformed hex on a note, a group line or a `ref` (G26) | Exit 200, `No such color` (T109-T111) | Accepted, the colour recorded verbatim | **FIXED** (lane-puml-h23, 2026-10-05). Was a defect. Each slot goes through `Parser#no_such_colour?`, which uses area 02's colour table and refuses the line as `Unsupported "<the colour>"`, OutOfScope, as a participant's colour is refused. A refused group opener still counts as open, so its `end` is read and the one refusal stands alone, as the oracle's one error does. A refused block note takes its body with it, and is refused on its closer's line, as the oracle reports it; a note block with no body lines is not checked, and a block `ref` is refused on its closer too (T109, T113; was refused on its opening line until lane-puml-parse2, 2026-10-05) | `a note with a colour the oracle does not know is refused`, `a note with malformed hex is refused`, `an arrow note and a note over two check their colour`, `a block note with a bad colour is refused with its body`, `a note colour the oracle knows is kept, in any case or as hex`, `a group opener with a colour the oracle does not know is refused alone`, `a colour glued to a group keyword is checked`, `else and end check their colour`, `only the group's two colour slots are checked`, `a ref with a colour the oracle does not know is refused` |
| D35 | A `[[link]]` on a note, after its position and colour | Accepted on every note form; the svg wraps the note in an `<a href>`, text art draws no link (T114) | `Note#url`, the link verbatim, as a message's and a ref's | **FIXED** (lane-puml-parse2, 2026-10-05). Was refused `NotImplemented` ("a link on a note") until then, a refusal of something the oracle accepts. The svg renderer refuses "a note's link" by name until it draws the `<a>` | `a link on a note is recorded, on every note form` |

## Open questions

1. **Which engine is the reference for drawing?** The binary defaults to
   the old engine. The source at `87fe16c0` is teoz-only
   (`SequenceDiagram.java:311-314`). They disagree on unclosed groups
   (D8) and `par2` (D9). This document adopts teoz for the fold.
   *Settles it:* re-run T2, T18, T19 and T20 under a binary built from
   `87fe16c0` or later. If they match T20, the question closes.
2. **What does `par2` mean for burl?** 1.2026.3 draws its branches as
   parallel with no frame, and teoz crashes on it. *Settles it:* the
   same newer binary, plus a decision on whether burl draws `par2` as
   `par` or refuses it.
3. **Why does 1.2026.3's `svg` omit delay labels and `newpage` titles**
   (T74, T86) when `utxt` draws the delay label? It could be font
   configuration in this environment or a real renderer behaviour.
   *Settles it:* the same probes on a machine with fontconfig, and under
   1.2026.8.
4. **Settled 2026-10-05: refuse by name** (Paul, on plan 193; recorded in
   CONFORMANCE.md, *What it refuses*). D14, D17, D24 and D30 already
   were; D16 is refused since lane-puml-parse2's item 10. The question
   was: **Should burl refuse the lenient cases the oracle rejects?** These
   are D14, D16 (two spaces after `of`), D17, D24 and D30. burl's rule
   is to refuse what the oracle rejects (`CONFORMANCE.md`, *What it
   refuses*). D16 is odd, because the oracle does not reject it: it
   silently draws a class diagram. *Settles it:* a decision, recorded in
   CONFORMANCE.md.
5. **Does a gap inside a teoz group keep the frame's width?** Under the
   default engine it does (T100). The teoz source says it does
   deliberately (`GroupingTile.java:195-200`). The binary was not run
   under teoz for this. *Settles it:* T100 with `!pragma teoz true`, in
   `svg`.
6. **Is a `ref`'s body indentation handled like a note's?** Both call
   `removeEmptyColumns`. Only the note was probed with unequal
   indentation (T99). *Settles it:* T99's body inside `ref over A` ...
   `end ref`.
