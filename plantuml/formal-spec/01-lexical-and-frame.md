# 01. Lexical structure and the frame

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]`.

**The oracle is older than the source.** 1.2026.3 was built in May; the
Java was read at September's HEAD; `CONFORMANCE.md` measured 1.2026.8.
Every place those three were seen to disagree is named where it occurs
and collected under *Open questions*.

Citations name files under `src/main/java/net/sourceforge/plantuml/`
at `87fe16c0`. Some of them (`regex/`, `text/`, `utils/`,
`core/`, `preproc2/`, `eggs/`) are outside the scratch
checkout's sparse set and were read with `git show 87fe16c0:<path>`;
the line numbers are the file's own.

How the transcripts were taken, once, so that each one need not repeat it:

- `ORACLE` is `PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml plantuml/oracle.sh`.
- **pipe mode** is `$ORACLE utxt < tNN.puml` or `$ORACLE svg < tNN.puml`
  -- `plantuml -pipe`. It is what `oracle.sh` drives, and it has its own
  framing rules (G4), which differ from file mode's.
- **file mode** is `$PLANTUML -tutxt -o <dir> tNN.puml` (or `-tsvg`),
  the binary called directly on a file. It is the other half of the
  framing question and is used only where the two modes differ.
- **syntax mode** is `$PLANTUML -syntax -pipe < tNN.puml`, which prints
  the diagram type the oracle settled on (`Pipe.java:171-183`).
- **svg-text** means the svg output reduced to the contents of its
  `<text>` elements, in document order, one per line.
- utxt output has trailing whitespace stripped. Error banners are
  quoted by the lines that carry the verdict, with `[...]` for the rest.
- Every probe file is `scratchpad/oracle/01/tNN.puml`, so a transcript
  can be re-run by its name. What burl's parser does with the same
  file was read with `scratchpad/oracle/01/burlparse.cr`, which prints
  `PlantUML.parse`'s `Diagram` fields and element list; its lines are
  quoted as **burl:** under *Where burl differs*.

## Grammar

Notation: `ws` is `[ \t ]` -- PlantUML's `%s` is `\s` plus the
non-breaking space (`regex/Pattern2.java:57`). `any` is any character
but a newline. `eol` is the end of the line after trailing `ws` has been
trimmed. Quoted terminals are matched **case-insensitively** unless the
rule says otherwise, because every pattern is compiled with
`Pattern.CASE_INSENSITIVE` (`regex/Pattern2.java:114`) -- which, being
Java's flag without `UNICODE_CASE`, folds ASCII only.

Processing happens in five layers, and the order matters because a
later layer never sees what an earlier one removed:

1. **Block framing** splits the input into diagrams (G1-G5).
2. **Line joining** merges a line ending in one `\` with the next (G12).
3. **The preprocessor** removes comments (G8-G11), then runs `!`
   directives (out of scope; `09-errors-and-refusal.md`).
4. **Type dispatch** picks a diagram factory (G6-G7).
5. **Commands**: each (trimmed) body line is matched against the
   factory's command list, first match wins (G13-G24).

### The frame

```
G1  source        = { stray-line } , { block , { stray-line } } ;
    block         = start-directive , { body-line } , end-directive ;
```
File mode, `BlockUmlBuilder.java:101-136 @ 87fe16c0`. A line that is
not inside a block is dropped. A block that never reaches an
end-directive is dropped (`:127-136` only adds a block on an end). A
start-directive inside an open block **restarts** it, discarding what
was collected (`:102-105`, `current = new ArrayList<>()`).

```
G2  start-directive = { ws } , ( "@" | "\" ) , "start" , type-word , [ ( ws | "{" ) , rest ] ;
```
`utils/StartUtils.java:51-63 @ 87fe16c0` (`isStartDirective`). **`start`
is case-sensitive** here: `s.regionMatches(i + 1, "start", 0, 5)` with
no ignore-case flag, so `@STARTUML` is not a start-directive. `\` is
accepted in place of `@`. Leading whitespace is skipped.

```
G3  end-directive   = { ws } , ( "@" | "\" ) , "end" , any* ;
```
`utils/StartUtils.java:95-121 @ 87fe16c0` (`isEndDirective` via
`startsWithDirectiveKeyword(s, 0, "end")`). **Any** `@end...` closes the
open block: the type word is not compared with the start's. `end` is
case-sensitive, as `start` is.

```
G4  pipe-diagram  = [ junk ] , "@start" , [A-Za-z]* , any* , { line } , ( "@end" , type , any* | EOF )
                  | unmarked-body ;            (first diagram only)
```
Pipe mode, `Pipe.java:202-247 @ 87fe16c0` (`readSingleDiagram`), run
once per diagram (`:93`). A line that `startsWith("@start")` -- **column
0, case-sensitive** (`:216`) -- opens a diagram and discards anything
read before it (`:217`). The expected end is `@end` plus the start's
letters (`:219-223`) and is matched with `startsWith` (`:225`). Input
with no start mark at all is wrapped in `@startuml`/`@enduml`, **for
the first diagram only** (`:239`). A diagram whose end never comes has
the expected end appended (`:241`). The wrapped text then goes through
G1 again (`SourceStringReader`), so both sets of rules apply in pipe
mode, and only G1's in file mode.

```
G5  diagram-name  = ? the text of patternFilename's group 1 ? ;
    patternFilename = ^[@\\]start[^%s{}%g]+[%s{][%s%g]*([^%g]*?)[%s}%g]*$
```
`utils/StartUtils.java:45-46 @ 87fe16c0`. The name is what follows the
type word after a space or `{`, with surrounding quotes and `}`
stripped. It names the output file in file mode and nothing else.

### Type dispatch

```
G6  type-word     = "uml" | "mindmap" | "salt" | "json" | ... ;   (case-insensitive)
```
`core/DiagramType.java:69-92, 94-218 @ 87fe16c0`. The first line of the
block is read again, here with `check()`, which lower-cases ASCII
(`:220-232`) -- so `DiagramType` would accept `@STARTUML` even though G2
did not. `uml` maps to ten candidate types, `SEQUENCE` first
(`:197-201`); an unknown word maps to `UNKNOWN` (`:215-216`).

```
G7  dispatch      = first factory, in PSystemBuilder order, whose type is a
                    candidate and whose createSystem returns a diagram
                    that is neither an error nor "unsupported" ;
```
`PSystemBuilder.java:132-141, 257-285 @ 87fe16c0`. The order for `uml`
is Welcome, Colors, **Sequence**, Class, Activity, Description, State,
... . A sequence factory run returns `null` -- "try the next factory"
-- when the finished diagram has **no participants**
(`sequencediagram/SequenceDiagram.java:591-593`, via
`command/PSystemCommandFactory.java:197-198`), and an error when any
line matches no command (`PSystemCommandFactory.java:205-210`). The
Welcome factory wins whenever the preprocessed block is exactly two
lines (`eggs/PSystemWelcomeFactory.java:52-53`); it is registered
before the sequence factory. A block of any other length whose lines
are all directives, blanks or `'` comments is an "Empty description"
error (`PSystemCommandFactory.java:153-157`, `core/UmlSource.java:255-269`).

### Comments

```
G8  line-comment         = { ws } , "'" , any* ;
```
`text/TLineType.java:75-76 @ 87fe16c0` (`PATTERN_COMMENT_SIMPLE1`),
consumed by `tim/iterator/CodeIteratorShortComment.java:59-62`. Only a
`'` that is the **first** non-blank character starts a comment; a `'`
later on a line is text.

```
G9  one-line-block       = { ws } , "/'" , any* , "'/" , { ws } , eol ;
```
`text/TLineType.java:78-80` (`PATTERN_COMMENT_SIMPLE2`), also
`COMMENT_SIMPLE`: the whole line is dropped. `any*` is greedy.

```
G10 block-comment        = open-line , { inner-line } , close-line ;
    open-line            = { ws } , "/'" , ? no "'/" anywhere on the line ? , any* ;
    close-line           = any* , "'/" , eol ;      (after trimming)
```
`text/TLineType.java:82-83, 160` (`COMMENT_LONG_START` requires
`s.contains("'/") == false`), consumed by
`tim/iterator/CodeIteratorLongComment.java:58-71`: every line is
dropped until one whose **trimmed text ends with** `'/`, which is
dropped too. A `'/` that is not at the end of its line does not close
the comment. With no close-line, the comment runs to the end of the
block -- **through the end-directive** (T33, T35).

```
G11 inner-comment        = lead-inline | tail-inline ;
    lead-inline          = { ws } , "/'" , any*? , "'/" , kept-text ;   (text after the FIRST '/ is kept)
    tail-inline          = kept-text , "/'" , any* , "'/" , { ws } ;     (text before the LAST /' is kept)
```
`text/StringLocated.java:209-236 @ 87fe16c0` (`removeInnerComment`),
applied to every surviving line by
`tim/iterator/CodeIteratorInnerComment.java:51`. A `/' ... '/` in the
middle of a line is **not** removed (except the special `/'''word'''/`
form, `:225-235`).

The comment layers run in this order: long, short, inner
(`tim/TContext.java:329-331`).

### Line joining

```
G12 joined-line          = { line-body , "\" , newline } , line-body ;
    ? a line joins the next iff it ends in exactly one "\" -- "\\" does not join ?
```
`StringUtils.java:462-463 @ 87fe16c0` (`endsWithBackslash`: ends with
`\` and not with `\\`), applied by
`preproc2/ReadFilterMergeLines.java:69-79` (installed by
`preproc2/Preprocessor.java:53`) and again, for `SEQUENCE` candidates,
by `core/UmlSource.java:140-156` (via `PSystemBuilder.java:238-240`).
The `\` is removed and nothing is inserted: the next line is appended
as-is. **`'` comment lines between the two halves are skipped** while
looking for the continuation (`ReadFilterMergeLines.java:70-71` reads
it through `ReadFilterQuoteComment`). Joining happens before commands
see the line, so it works anywhere in a line, arrows included (T37).
Ditaa is exempt (`:59-61`); it is out of scope.

### Lines, blanks, case

```
G13 blank-line           = { ws } , eol ;
```
`command/CommandNope.java:59-63 @ 87fe16c0`: matched and ignored.
It is the first common command (`command/CommonCommands.java:60`).

```
G14 body-line            = { ws } , command-text , { ws } ;
```
Single-line commands match the **trimmed** line
(`command/SingleLineCommand2.java:71-74`, `myTrim`); multi-line ones
trim the first and last line before matching
(`command/CommandMultilines.java:65, 72`).

G15 (case): every keyword in G16-G24 is case-insensitive
(`regex/Pattern2.java:114`); G2 and G3 are the two exceptions, because
they are not regexes.

### newpage

```
G16 newpage              = [ "@" ] , "newpage" , [ ( { ws } , ":" , { ws } | ws+ ) , page-title ] ;
    page-title           = any* , letter-digit-or-"_." , any* ;
```
`sequencediagram/command/CommandNewpage.java:65-74 @ 87fe16c0`.

```
G17 ignore-newpage       = "ignore" , { ws } , "newpage" ;
```
`sequencediagram/command/CommandIgnoreNewpage.java:60-65`.

```
G18 autonewpage          = "autonewpage" , ws+ , digit+ ;
```
`sequencediagram/command/CommandAutoNewpage.java:60-65`.

### Title, header, footer, caption, legend

The shared shape of the one-line forms, where `[%g]` is `"`, `“` or `”`
(`regex/Pattern2.java:59`):

```
    sep                  = { ws } , ":" , { ws } | ws+ ;
    text                 = quote , any* , quote             (quotes dropped; tried first)
                         | any* , letter-digit-or-"_." , any* ;
```

```
G19 title-line           = "title" , sep , text ;
```
`command/CommandTitle.java:64-72 @ 87fe16c0`.

```
G20 title-block          = "title" , eol , { line } , "end" , [ ws ] , "title" , eol ;
```
`command/CommandMultilinesTitle.java:58-59` -- `^title$` and
`^end[%s]?title$`: **at most one** space between `end` and `title`.
An empty body is an execution error, "No title defined" (`:88`).

```
G21 header-line          = [ align ] , { ws } , "header" , sep , text ;
    footer-line          = [ align ] , { ws } , "footer" , sep , text ;
    align                = "left" | "right" | "center" ;
```
`command/CommandHeader.java:65-79`, `command/CommandFooter.java:65-77`.
`{ ws }` is zero-or-more, so `leftheader x` matches too.

```
G22 header-block         = [ align ] , { ws } , "header" , eol , { line } , "end" , [ ws ] , "header" , eol ;
    footer-block         = [ align ] , { ws } , "footer" , eol , { line } , "end" , [ ws ] , "footer" , eol ;
```
`command/CommandMultilinesHeader.java:59-60`,
`command/CommandMultilinesFooter.java:59-60`. Empty body: "Empty
header" / "Empty footer" (`:111` in each).

```
G23 caption-line         = "caption" , sep , text ;
    caption-block        = "caption" , eol , { line } , "end" , [ ws ] , "caption" , eol ;
```
`command/CommandCaption.java:64-72`,
`command/CommandMultilinesCaption.java:58-59`. Empty body: "No caption
defined" (`:88`).

```
G24 legend-line          = "legend" , sep , text ;
    legend-block         = "legend" , [ ws+ , ( "top" | "bottom" ) ] , [ ws+ , align ] , eol ,
                           { line } , "end" , [ ws ] , "legend" , eol ;
```
`command/CommandLegend.java:64-72`,
`command/CommandMultilinesLegend.java:62, 70-82`. Empty body: "No
legend defined" (`:136`).

The title commands are registered **before every sequence command**
(`command/CommonCommands.java:52-53, 109-124`, called first by
`sequencediagram/SequenceDiagramFactory.java:100`), so a line that
matches G19 is a title even when it also looks like a message (T21).

### Pausing (framing, UNMEASURED except `!exit`)

```
G25 pause = "@pause" ... ; unpause = "@unpause" ... ; exit = "!exit" ; append = "@append" | "@a" ;
```
`BlockUmlBuilder.java:106-126`, `utils/StartUtils.java:123-162`.
Lines after `@pause` or `!exit` are not collected, except `@append`
lines, until `@unpause`. Only `!exit` was measured (T76), and with it, by plan 318
SEQEXIT (S27), `@unpause` and `@append` after an `!exit`.

## Semantics

**S1. One block is one diagram.** In file mode each G1 block becomes
one output file; lines outside blocks are ignored; an unclosed block
produces nothing, and a file with no block is "No diagram found", exit
100 (`BlockUmlBuilder.java:127-136`; T3, T6, T8).

**S2. Pipe mode is more forgiving.** An unmarked body is wrapped
(T2), an unclosed diagram is closed (T5), and several diagrams are
drawn one after another on stdout (T7) (`Pipe.java:93, 239, 241`).
burl's `PlantUML.parse` takes a markdown fence's contents, which is
the pipe situation; `CONFORMANCE.md`'s frame rows mix the two modes
(see *Where burl differs*).

**S3. A second start restarts the block.** `@startuml` inside an open
block discards everything collected so far (`BlockUmlBuilder.java:102-105`;
T9).

**S4. Any `@end...` closes.** `@endmindmap` closes a `@startuml`
block, and lines after it are outside the block
(`utils/StartUtils.java:119-121`; T12).

**S5. `@start` and `@end` are case-sensitive; every keyword after them
is not.** `@STARTUML` is a body line and a syntax error (T13);
`TITLE`, `END TITLE`, `NEWPAGE`, `HEADER`, `LEGEND` all work (T47, T54,
T60, T75) (`StartUtils.java:62`, `Pattern2.java:114`).

**S6. `\startuml` is a start-directive** (`StartUtils.java:59`; T15).

**S7. The name after `@startuml` names the output file**
(`StartUtils.java:45-46`; T4). It does not appear in the picture. For
a parser it is `Diagram#name`.

**S8. The type word dispatches.** `uml` tries the sequence factory
first; other known words go to their own factory (T16); an unknown
word is refused, exit 200, "Diagram not supported by this release"
(T17) (`DiagramType.java:94-218`).

**S9. A `@startuml` body is a sequence diagram only if every line is a
sequence command and at least one participant results.** Otherwise
dispatch moves on: `class Foo` is a class diagram (T18, T19), and so is
a body with a title and no participants (T18, T20). Zero participants
is not an error, it is *not a sequence diagram*
(`SequenceDiagram.java:591-593`, `PSystemCommandFactory.java:197-198`).

**S10. An empty frame is the welcome screen.** Exactly two lines after
preprocessing -- `@startuml`/`@enduml`, or the same with a comment
between -- draws "Welcome to PlantUML!", **exit 0** (T22, T24). One
blank line between them is "Empty description", exit 200 (T23), and
so is a block reduced to its start line alone (T33)
(`PSystemWelcomeFactory.java:52-53`, `PSystemCommandFactory.java:153-157`,
`core/UmlSource.java:255-269`).

**S11. A line comment is a whole line.** `'` as the first non-blank
character drops the line, indented or not (T25). A `'` anywhere else is
label text (T26, T27) (`TLineType.java:75-76`).

**S12. A block comment ends only at a line ending in `'/`.** Its lines,
open and close included, are dropped (T28, T34). A one-line `/' ... '/`
is dropped whole (T29). A close marker followed by more text does not
close: the comment runs on and swallows the end-directive (T33)
(`CodeIteratorLongComment.java:62`).

**S13. An inline block comment is removed only at the edges of a line.**
Leading `/' x '/ rest` keeps `rest` (T30); trailing `rest /' x '/`
keeps `rest` (T31); `a /' x '/ b` is left alone and drawn verbatim
(T32) (`StringLocated.java:209-229`).

**S14. An unclosed block comment eats the rest of the block**, end
directive included. What is left decides the outcome: two lines is the
welcome screen, exit 0 (T35); one is "Empty description", exit 200
(T33).

**S15. One trailing `\` joins the next line** with the backslash
removed and nothing inserted (T36 draws `one two` from `one \` +
`two`). It works inside a message, before the target (T37). `\\` at
the end does not join (T38), and nor does a `\` with a space or tab
after it: the line is read as written, and the next line is a command
of its own (`a\ ` then `b` is a syntax error at `b`, 1.2026.8,
2026-10-16; the shard trimmed first and drew `ab` until
lane-puml-creolegap). The join runs before the preprocessor, so a
builtin call split across it is one call (09 T159). A `'` comment line between the halves is
skipped (T39) (`StringUtils.java:462-463`, `ReadFilterMergeLines.java:69-79`).

**S16. Blank lines, indentation, trailing whitespace and tabs change
nothing** (T40, T41; `CommandNope.java`, `SingleLineCommand2.java:71-74`).
A non-breaking space counts as whitespace in a separator (T42).

**S17. `newpage` splits the diagram into pages.** Every page draws the
whole participant set. In file mode each page is its own file
(`t34.svg`, `t34_001.svg`); pipe mode emits **only page 1** under svg,
and the utxt backend draws all pages in one picture with a `═══` rule
where the break is (T43) (`SequenceDiagram.java:243-250`,
`Pipe.java:121`).

**S18. `newpage` takes an optional page title** (G16). The Java stores
it (`SequenceDiagram.java:247`); 1.2026.3 did **not** draw it on page 2
(T44). See *Open questions*.

**S19. `@newpage` is `newpage`** (G16's `@?`; T46). **`ignore newpage`
turns every later `newpage` into a no-op** (`SequenceDiagram.java:244-245`;
T45). **`autonewpage N` parses and does nothing**
(`SequenceDiagram.java:265-267`; T48). Both are drawn so since plan 318 SEQPAGE (2026-12-06), measured on 1.2026.10 on the corpus's c0047, c0048, c0510, c0511 and c0512, one page each (`SequenceDiagram.newpage` returns at once under `ignoreNewpage`, and `setAutonewpage` has its body commented out at a00eddaf). `ignore newpage` and `autonewpage N` are each a `PageSetting` element, which draws nothing. A `newpage` after `ignore newpage`, a title and all, is an `IgnoredNewpage` element: no page break, no separator, no title. A `newpage` before it still breaks the page.

**S20. `title` sets the diagram title**, drawn centred above the
diagram. It is the only one of the five that the utxt backend draws
(T49). The separator may be spaces or a colon (T50); a quoted text
loses its quotes (T51); `\n` in the text breaks the line (T62)
(`CommandTitle.java:64-72, 85-87`).

**S21. The one-line text must contain a letter, digit, `_` or `.`.**
`title ---` matches no command: syntax error, exit 200 (T58). `title
...` is accepted (T77).

**S22. A block title runs to `end title` or `endtitle`**, any case
(T52, T53, T54). Two spaces between `end` and `title` are not a
terminator: the block never closes and the diagram is a syntax error
(T55). An unclosed block is a syntax error on the `title` line (T56).
An empty block is "No title defined", exit 200 (T57). Blank lines
inside are kept as blank lines (T65); comment lines inside are removed,
because the preprocessor ran first (T64); leading whitespace is not
drawn (T63).

**S23. The last title wins** (T59), and a title may come anywhere in
the body (T61).

**S24. `header` and `footer` take an optional `left`, `right` or
`center`**, one-line and block (T66, T68), and a colon separator
(T67). An empty header block is "Empty header", exit 200 (T70).

**S25. `caption` is drawn under the diagram**, above the footer (T49,
T68). Empty block: "No caption defined", exit 200 (T69).

**S26. `legend` has a one-line form and a block form.** The one-line
form draws a legend (T74). The block form takes `top`/`bottom` and
`left`/`right`/`center` (T72, T73) and closes with `end legend` or
`endlegend` (T71, T72). **Only the block form takes a position.** In the
one-line form every word after `legend` is text, position words
included (T83). A position word not written is drawn as **bottom** and
**center** (T82). **The last legend wins, whole**: its text and its own
position words, nothing kept from an earlier one, whatever the two
forms (T81). An empty block is an error, "No legend defined" (09, T90).
burl records the text and the written words, nil for each word not
written (Paul, 2026-10-04: "Record the words"), and draws nothing yet:
`Diagram#legend`, `#legend_vertical`, `#legend_horizontal`. A legend
written as a one-column creole table, as C4's `LAYOUT_WITH_LEGEND`
writes it, is 11 S18 and T18.

**S27. `!exit` ends the diagram.** Lines after it are not read (T76;
`BlockUmlBuilder.java:110-113`).

Drawn so since plan 318 SEQEXIT ( measured 2026-12-06 on 1.2026.10, corpus c0086 and c0891 and
probes x1-x14; `BlockUmlBuilder`'s loop and `StartUtils.isExit` at
a00eddaf). The jar frames each block from the preprocessor's output. A
line that is `!exit` once its whitespace is trimmed at both ends
(`Character.isWhitespace`), lowercase, pauses the block: the lines after
it are not read, up to the end directive, which still closes it.
`A -> B : one`, `!exit`, `C -> D : two` draws `A`, `B` and `one`, and a
line after the `!exit` that is no syntax at all draws nothing and
refuses nothing. While paused, an `@unpause` line resumes the reading
(the `@unpause` itself is not read), and a line matching
`^\W*[@\\](append|a)\b` is read as what follows that word, trimmed
(`@append E -> F : three` draws `three`). `!EXIT` and `!exit now` are not
`!exit`: the oracle answers both with a syntax error, and the shard
refuses them by name as before. Still refused by name, as unmeasured or
as what the jar does not draw as a sequence diagram: an `!exit` inside a
block comment (the jar draws its welcome screen), and an `!exit` before
any participant (the welcome screen; the shard's empty-diagram refusal,
D4). The preprocessor runs on the whole source first, as before, so a
directive outside its subset after an `!exit` still refuses the diagram,
where the jar reads past it. `@pause` is not this row's.

## Oracle transcripts

All under `1.2026.3 / 208af3a`. Unless a transcript says otherwise the
command is `$ORACLE utxt < tNN.puml`, pipe mode.

**The baseline output.** Transcript T1's output is referred to below as
*the T1 picture*; a transcript that says "the T1 picture" produced
output byte-identical to it (checked with `cmp`, not by eye).

### The frame

**T1** (t01) -- framed baseline. Exit 0.
```
@startuml
Alice -> Bob : hi
@enduml
```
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

**T2** (t02) -- bare body, pipe mode. Exit 0, the T1 picture.
```
Alice -> Bob : hi
```

**T3** (t02) -- bare body, file mode: `$PLANTUML -tutxt -o out-t02 t02.puml`.
Exit **100**; no file written.
```
Warning: no image in t02.puml
No diagram found
```

**T4** (t03) -- a name. Pipe mode: exit 0, the T1 picture. File mode
(`-tutxt -o out-t03 t03.puml`): exit 0, the one file written is
`my-diagram.utxt`.
```
@startuml my-diagram
Alice -> Bob : hi
@enduml
```

**T5** (t04) -- never closed, pipe mode. Exit 0, the T1 picture.
```
@startuml
Alice -> Bob : hi
```

**T6** (t04) -- never closed, file mode. Exit **100**, `Warning: no
image in t04.puml` / `No diagram found`.

**T7** (t07) -- two diagrams, pipe mode. Exit 0; both drawn, one after
the other.
```
@startuml
Alice -> Bob : one
@enduml
@startuml
Carol -> Dave : two
@enduml
```
```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │     one       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
     ┌─────┐          ┌────┐
     │Carol│          │Dave│
     └──┬──┘          └──┬─┘
        │      two       │
        │───────────────>│
     ┌──┴──┐          ┌──┴─┐
     │Carol│          │Dave│
     └─────┘          └────┘
```

**T8** (t07) -- two diagrams, file mode. Exit 0; two files,
`t07.utxt` and `t07_001.utxt`.

**T9** (t08) -- a second `@startuml` before any `@enduml`. Exit 0;
only the second part is drawn.
```
@startuml
Alice -> Bob : one
@startuml
Carol -> Dave : two
@enduml
```
```
     ┌─────┐          ┌────┐
     │Carol│          │Dave│
     └──┬──┘          └──┬─┘
        │      two       │
        │───────────────>│
     ┌──┴──┐          ┌──┴─┐
     │Carol│          │Dave│
     └─────┘          └────┘
```

**T10** (t09) -- a line before `@startuml`. Exit 0, the T1 picture:
`Zed` and `Yan` are not drawn.
```
Zed -> Yan : before
@startuml
Alice -> Bob : hi
@enduml
```

**T11** (t10) -- a line after `@enduml`. Exit 0, the T1 picture.
```
@startuml
Alice -> Bob : hi
@enduml
Zed -> Yan : after
```

**T12** (t11) -- `@endmindmap` closes `@startuml`. Exit 0, the T1
picture: `Carol -> Dave` is not drawn.
```
@startuml
Alice -> Bob : hi
@endmindmap
Carol -> Dave : after
```

**T13** (t12) -- upper-case directives. Exit **200**.
```
@STARTUML
Alice -> Bob : hi
@ENDUML
```
```
[...]
      [From string (line 2) ]
     @startuml
     ^^^^
     @STARTUML
      Syntax Error? (Assumed diagram type: sequence)
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
```
Line 2 is `@STARTUML` because pipe mode wrapped the unmarked input in
a `@startuml` of its own (`Pipe.java:239`).

**T14** (t13) -- indented directives. Exit 0, the T1 picture.
```
   @startuml
Alice -> Bob : hi
   @enduml
```

**T15** (t66) -- backslash directives. Exit 0, the T1 picture.
```
\startuml
Alice -> Bob : hi
\enduml
```

### Type dispatch

**T16** (t05) -- another type word. Exit 0; a mindmap (the utxt line
that carries text is `root [...] child`).
```
@startmindmap
* root
** child
@endmindmap
```

**T17** (t06) -- an unknown type word. Exit **200**.
```
@startfoo
Alice -> Bob : hi
@endfoo
```
```
     Diagram not supported by this release of PlantUML
     Sorry, but the following directive [...] @startfoo [...] is not recognized.
[...]
```

**T18** -- syntax mode, four files: `$PLANTUML -syntax -pipe < tNN.puml`.
All exit 0.

| file | source body | first two output lines |
|---|---|---|
| t01 | `Alice -> Bob : hi` | `SEQUENCE` / `(2 participants)` |
| t65 | `class Foo` | `CLASS` / `(1 entities)` |
| t67 | `title Only` | `CLASS` / `(0 entities)` |
| t64 | `Title -> Bob : hi` | `CLASS` / `(2 entities)` |

(each body framed by `@startuml`/`@enduml`)

**T19** (t65) -- a class diagram in `@startuml`, drawn with no `dot` on
`PATH` (`which dot`: not found). Exit 0.
```
┌───┐
│Foo│
├───┤
└───┘
```

**T20** (t67) -- a title and nothing else. Exit 0, **empty** utxt
output.
```
@startuml
title Only
@enduml
```

**T21** (t64) -- a "participant" named `Title`. Exit 0; a class
diagram, not a sequence diagram. The svg-text is `Title`, `Bob`, `hi`
with no lifelines.
```
@startuml
Title -> Bob : hi
@enduml
```
```
┌─────┐  ┌───┐
│Title│  │Bob│
├─────┤--├───┤
└─────┘  └───┘
```

**T22** (t31) -- an empty frame. Exit **0**, the welcome screen.
```
@startuml
@enduml
```
```
     Welcome to PlantUML!
     You can start with a simple UML Diagram like:
     Bob->Alice: Hello
[...]
```

**T23** (t32) -- one blank line in the frame. Exit **200**.
```
@startuml

@enduml
```
```
[...]
     Welcome to PlantUML!
[...]
      [From string (line 2) ]
     @startuml
      Empty description (Assumed diagram type: sequence)
ERROR
1
Empty description (Assumed diagram type: sequence)
```

**T24** (t33) -- only a comment in the frame. Exit 0, the welcome
screen, as T22.
```
@startuml
' only a comment
@enduml
```

### Comments

**T25** (t14) -- line comments, one indented. Exit 0, the T1 picture.
```
@startuml
' a line comment
    ' an indented comment
Alice -> Bob : hi
@enduml
```

**T26** (t15) -- `'` inside a label. Exit 0; the label is drawn as
`don't ' stop`.
```
@startuml
Alice -> Bob : don't ' stop
@enduml
```
```
        │ don't ' stop  │
```

**T27** (t23) -- a trailing `'` is text; a leading one is a comment.
Exit 0; one message, labelled `one ' two`; `Carol` and `Dave` are not
drawn.
```
@startuml
Alice -> Bob : one ' two
' Carol -> Dave : x
@enduml
```
```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │  one ' two    │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

**T28** (t16) -- a multi-line block comment. Exit 0; one message,
`shown`.
```
@startuml
/' a block
Alice -> Bob : hidden
comment '/
Alice -> Bob : shown
@enduml
```
```
        │    shown      │
```

**T29** (t17) -- a one-line block comment. Exit 0, the T1 picture.
```
@startuml
/' one line block '/
Alice -> Bob : hi
@enduml
```

**T30** (t18) -- a leading inline block comment. Exit 0, the T1
picture: the message after it is kept.
```
@startuml
/' lead '/ Alice -> Bob : hi
@enduml
```

**T31** (t19) -- a trailing inline block comment. Exit 0, the T1
picture: the label is `hi`, the comment gone.
```
@startuml
Alice -> Bob : hi /' tail '/
@enduml
```

**T32** (t20) -- a mid-line block comment is text. Exit 0.
```
@startuml
Alice -> Bob : a /' mid '/ b
@enduml
```
```
        │a /' mid '/ b  │
```

**T33** (t21) -- a close marker with text after it does not close.
Exit **200**.
```
@startuml
/' open
'/ Carol -> Dave : after close
Alice -> Bob : hi
@enduml
```
```
[...]
      [From string (line 1) ]
     ^^^^
      Empty description (Assumed diagram type: sequence)
ERROR
0
Empty description (Assumed diagram type: sequence)
```

**T34** (t22) -- a close marker at the end of a line with text before
it closes. Exit 0, the T1 picture.
```
@startuml
/' open
close '/
Alice -> Bob : hi
@enduml
```

**T35** (t24) -- a block comment never closed. Exit **0**, the welcome
screen (as T22): the comment ate `Carol -> Dave` and `@enduml`, leaving
two lines.
```
@startuml
Alice -> Bob : hi
/' never closed
Carol -> Dave : x
@enduml
```

### Line joining

**T36** (t25) -- a trailing `\` in a label. Exit 0; label `one two`.
```
@startuml
Alice -> Bob : one \
two
@enduml
```
```
        │   one two     │
```

**T37** (t26) -- a trailing `\` after the arrow. Exit 0, the T1
picture.
```
@startuml
Alice -> \
Bob : hi
@enduml
```

**T38** (t27) -- an even run of trailing backslashes does not join.
Exit 0; two messages. (The source line ends in four backslashes; the
label draws two, which is label escaping, `03-arrows-and-messages.md`.)
```
@startuml
Alice -> Bob : ends in two \\\\
Carol -> Dave : next
@enduml
```
```
     ┌─────┐          ┌───┐          ┌─────┐          ┌────┐
     │Alice│          │Bob│          │Carol│          │Dave│
     └──┬──┘          └─┬─┘          └──┬──┘          └──┬─┘
        │ends in two \\ │               │                │
        │──────────────>│               │                │
        │               │               │                │
        │               │               │     next       │
        │               │               │───────────────>│
     ┌──┴──┐          ┌─┴─┐          ┌──┴──┐          ┌──┴─┐
     │Alice│          │Bob│          │Carol│          │Dave│
     └─────┘          └───┘          └─────┘          └────┘
```

**T39** (t28) -- a comment line between the halves is skipped. Exit 0;
label `one two`.
```
@startuml
Alice -> Bob : one \
' a comment between
two
@enduml
```
```
        │   one two     │
```

### Whitespace

**T40** (t29) -- blank and whitespace-only lines. Exit 0, the T1
picture.
```
@startuml


Alice -> Bob : hi

   
@enduml
```
(the sixth line is three spaces)

**T41** (t30) -- leading spaces, leading tabs, trailing spaces, a
trailing tab. Exit 0; two messages, `hi` and `back`.
```
@startuml
    Alice -> Bob : hi   
		Bob -> Alice : back	
@enduml
```
```
        │      hi       │
        │──────────────>│
        │               │
        │     back      │
        │<──────────────│
```

**T42** (t72) -- a non-breaking space (U+00A0) as the title separator.
`$ORACLE svg`, svg-text. Exit 0; first text `NbspTitle`.
```
@startuml
title NbspTitle
Alice -> Bob : hi
@enduml
```
(the byte between `title` and `NbspTitle` is `C2 A0`)

### newpage

**T43** (t34) -- `newpage`. Exit 0. utxt draws one picture with a
rule:
```
@startuml
Alice -> Bob : page one
newpage
Carol -> Dave : page two
@enduml
```
```
     ┌─────┐          ┌───┐          ┌─────┐          ┌────┐
     │Alice│          │Bob│          │Carol│          │Dave│
     └──┬──┘          └─┬─┘          └──┬──┘          └──┬─┘
        │   page one    │               │                │
        │──────────────>│               │                │
        │               │               │                │
════════╪═══════════════╪═══════════════╪════════════════╪════════
        │               │               │                │
        │               │               │   page two     │
        │               │               │───────────────>│
     ┌──┴──┐          ┌─┴─┐          ┌──┴──┐          ┌──┴─┐
     │Alice│          │Bob│          │Carol│          │Dave│
     └─────┘          └───┘          └─────┘          └────┘
```
`$ORACLE svg`: exit 0, one `<svg` document; svg-text `Alice Alice Bob
Bob Carol Carol Dave Dave page one` -- page 1 only, with all four
participants. File mode `-tsvg`: exit 0, two files; `t34.svg` has
`... page one`, `t34_001.svg` has `Alice Alice Bob Bob Carol Carol Dave
Dave page two`. File mode `-tutxt`: two files, each holding the same
two-page picture as above.

**T44** (t35) -- `newpage` with a page title. utxt: exit 0, as T43's
shape with the rule, and no title text. File mode `-tsvg`: exit 0;
`t35.svg` svg-text `Alice|Alice|Bob|Bob|page one|`, `t35_001.svg`
`Alice|Alice|Bob|Bob|page two|` -- **`Second Page` appears nowhere.**
```
@startuml
Alice -> Bob : page one
newpage Second Page
Alice -> Bob : page two
@enduml
```

**T45** (t36) -- `ignore newpage` first. Exit 0; no rule, both
messages in one page.
```
@startuml
ignore newpage
Alice -> Bob : one
newpage
Alice -> Bob : two
@enduml
```
```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │     one       │
        │──────────────>│
        │               │
        │     two       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

**T46** (t37) -- `@newpage`. Exit 0; a `═══` rule between `one` and
`two`, as T43.
```
@startuml
Alice -> Bob : one
@newpage
Alice -> Bob : two
@enduml
```

**T47** (t38) -- `NEWPAGE`. Exit 0; the same picture as T46.
```
@startuml
Alice -> Bob : one
NEWPAGE
Alice -> Bob : two
@enduml
```

**T48** (t70) -- `autonewpage 1`. Exit 0; no rule -- the T45 picture.
```
@startuml
autonewpage 1
Alice -> Bob : one
Alice -> Bob : two
@enduml
```

### Title, header, footer, caption, legend

**T49** (t00) -- all five, one line each. utxt: exit 0, only the title
is drawn:
```
@startuml
title Hello
header Head
footer Foot
caption Cap
legend Leg
Alice -> Bob : hi
@enduml
```
```
             Hello

     ┌─────┐          ┌───┐
     │Alice│          │Bob│
[...]
```
`$ORACLE svg`, svg-text with the y coordinate: exit 0.
```
Head    y=15.69
Hello   y=44.5859
Alice   y=81.6538
Alice   y=166.4278
Bob     y=81.6538
Bob     y=166.4278
hi      y=121.6528
Leg     y=211.4957
Cap     y=249.5636
Foot    y=266.3556
```
Top to bottom: header, title, diagram, legend, caption, footer.

Every transcript from here to T77 is `$ORACLE svg`, reduced to
svg-text; "then the diagram" means the texts `Alice Alice Bob Bob hi`
followed, as in T49.

**T50** (t40) -- `title:`. Exit 0; first text `Colon Title`.
```
@startuml
title: Colon Title
Alice -> Bob : hi
@enduml
```

**T51** (t41) -- a quoted title. Exit 0; first text `Quoted Title`,
no quotes.
```
@startuml
title "Quoted Title"
Alice -> Bob : hi
@enduml
```

**T52** (t42) -- a block title. Exit 0; `First line`, `Second line`,
then the diagram.
```
@startuml
title
  First line
  Second line
end title
Alice -> Bob : hi
@enduml
```

**T53** (t43) -- `endtitle`. Exit 0; `One`, then the diagram.
```
@startuml
title
One
endtitle
Alice -> Bob : hi
@enduml
```

**T54** (t51) -- `END TITLE`. Exit 0; `One`, then the diagram.
```
@startuml
title
One
END TITLE
Alice -> Bob : hi
@enduml
```

**T55** (t44) -- two spaces in `end  title`. Exit **200**.
```
@startuml
title
One
end  title
Alice -> Bob : hi
@enduml
```
```
[From string (line 2) ]
@startuml
title
Syntax Error? (Assumed diagram type: sequence)
```

**T56** (t45) -- a title block never closed. Exit **200**; the same
banner as T55, line 2.
```
@startuml
title
One
Alice -> Bob : hi
@enduml
```

**T57** (t46) -- an empty title block. Exit **200**.
```
@startuml
title
end title
Alice -> Bob : hi
@enduml
```
```
[From string (line 3) ]
@startuml
title
end title
No title defined (Assumed diagram type: sequence)
```

**T58** (t47) -- a title with no letter or digit. Exit **200**.
```
@startuml
title ---
Alice -> Bob : hi
@enduml
```
```
[From string (line 2) ]
@startuml
title ---
Syntax Error? (Assumed diagram type: sequence)
```

**T59** (t48) -- two titles. Exit 0; first text `Second`; `First`
appears nowhere.
```
@startuml
title First
title Second
Alice -> Bob : hi
@enduml
```

**T60** (t49) -- `TITLE`. Exit 0; first text `Upper`.
```
@startuml
TITLE Upper
Alice -> Bob : hi
@enduml
```

**T61** (t50) -- a title after the messages. Exit 0; first text
`Late` (drawn at the top, y=29.9659).
```
@startuml
Alice -> Bob : hi
title Late
@enduml
```

**T62** (t52) -- `\n` in a title. Exit 0; `A` at y=29.9659, `B` at
y=49.0339: two lines.
```
@startuml
title A \n B
Alice -> Bob : hi
@enduml
```

**T63** (t53) -- uneven indentation in a block title. Exit 0; `a`,
`b`, with no `&#160;` text before either.
```
@startuml
title
  a
    b
end title
Alice -> Bob : hi
@enduml
```

**T64** (t68) -- a comment line inside a title block. Exit 0; `One`,
then the diagram; `hidden` appears nowhere.
```
@startuml
title
' hidden
One
end title
Alice -> Bob : hi
@enduml
```

**T65** (t69) -- a blank line inside a title block. Exit 0; `One`,
`&#160;`, `Two`, then the diagram.
```
@startuml
title
One

Two
end title
Alice -> Bob : hi
@enduml
```

**T66** (t54) -- aligned header and footer. Exit 0; `Left Head` at
x=0, the diagram, `Right Foot`.
```
@startuml
left header Left Head
right footer Right Foot
Alice -> Bob : hi
@enduml
```

**T67** (t55) -- colon forms. Exit 0; `Colon Head`, the diagram,
`Colon Cap`, `Colon Foot`.
```
@startuml
header: Colon Head
footer: Colon Foot
caption: Colon Cap
Alice -> Bob : hi
@enduml
```

**T68** (t56) -- block header (aligned, `endheader`), footer, caption.
Exit 0; `H1`, `H2`, the diagram, `C1`, `C2`, `F1`.
```
@startuml
center header
H1
H2
endheader
footer
F1
end footer
caption
C1
C2
end caption
Alice -> Bob : hi
@enduml
```

**T69** (t61) -- an empty caption block. Exit **200**, `[From string
(line 3) ]`, `No caption defined (Assumed diagram type: sequence)`.
```
@startuml
caption
end caption
Alice -> Bob : hi
@enduml
```

**T70** (t62) -- an empty header block. Exit **200**, `[From string
(line 3) ]`, `Empty header (Assumed diagram type: sequence)`.
```
@startuml
header
end header
Alice -> Bob : hi
@enduml
```

**T71** (t57) -- a legend block. Exit 0; the diagram, then `L1`, `L2`.
```
@startuml
legend
L1
L2
end legend
Alice -> Bob : hi
@enduml
```

**T72** (t58) -- `legend right` ... `endlegend`. Exit 0; the diagram,
then `L1` at x=71.6218 (T71's `L1` is at x=44.3109).
```
@startuml
legend right
L1
endlegend
Alice -> Bob : hi
@enduml
```

**T73** (t59) -- `legend top left`. Exit 0; `L1` first (y=36.9659),
then the diagram.
```
@startuml
legend top left
L1
end legend
Alice -> Bob : hi
@enduml
```

**T74** (t60) -- a one-line legend. Exit 0; the diagram, then `Single
Line Legend`.
```
@startuml
legend Single Line Legend
Alice -> Bob : hi
@enduml
```

**T75** (t63) -- keywords in upper and mixed case. Exit 0; `Up`, the
diagram, `Leg`, `Cap`, `Mixed`.
```
@startuml
HEADER Up
Footer Mixed
CAPTION Cap
LEGEND
Leg
END LEGEND
Alice -> Bob : hi
@enduml
```

**T76** (t71) -- `!exit`. utxt, exit 0; one message, `one`; `Carol`
and `Dave` are not drawn.
```
@startuml
Alice -> Bob : one
!exit
Carol -> Dave : two
@enduml
```

**T77** (t73) -- a title of dots. Exit 0; first text `...`.
```
@startuml
title ...
Alice -> Bob : hi
@enduml
```

**T78** (p1) -- an unclosed block comment after two body lines. Exit
**0**; the lines before the comment are drawn, `Eve` and `Fay` are not.
The frame was closed by G1 before the comment layer ate `@enduml`. With
two body lines before the comment it is drawn; with one (T35) it was
the welcome screen, and with none (T33) "Empty description".
```
@startuml
Alice -> Bob : hi
Carol -> Dave : x
/' never closed
Eve -> Fay : y
@enduml
```
```
     ┌─────┐          ┌───┐          ┌─────┐          ┌────┐
     │Alice│          │Bob│          │Carol│          │Dave│
     └──┬──┘          └─┬─┘          └──┬──┘          └──┬─┘
        │      hi       │               │                │
        │──────────────>│               │                │
        │               │               │                │
        │               │               │       x        │
        │               │               │───────────────>│
     ┌──┴──┐          ┌─┴─┐          ┌──┴──┐          ┌──┴─┐
     │Alice│          │Bob│          │Carol│          │Dave│
     └─────┘          └───┘          └─────┘          └────┘
```
The same body with no frame (p2) draws the same picture, exit 0.

**T79** (p4) -- a trailing `\` on the line before `@enduml`. Exit
**100**, `No valid @start/@end found, please check the version`: the
line joined `@enduml` onto itself, so joining runs before framing.
```
@startuml
Alice -> Bob : hi \
@enduml
```

**T80** (p3) -- `legend right` with no `end legend`. Exit **200**,
`[From string (line 3) ]`, `Syntax Error?` on `L1`: the block form
failed, and `legend right` was then read as a one-line legend whose
text is `right`.
```
@startuml
legend right
L1
Alice -> Bob : hi
@enduml
```

T78-T80 were taken after the rest, by the fixer lane, as
`scratchpad/fix/01/p1.puml`, `p4.puml`, `p3.puml`; `p5.puml`
(`participant A` alone) drew one participant, exit 0.

Transcripts T81-T83 were measured 2026-10-04 by lane-puml-gaps-66 with
the 1.2026.3 binary run directly (`$PLANTUML -tsvg -pipe`, `$PLANTUML`
the nix store path named at the top of this document), not through
`oracle.sh`, and reduced to svg-text as above. In every probe the
diagram's own texts are identical (`Alice` x=12, `Bob` x=66.7859, `hi`
x=34.3929; heads at y=26.9659 unless a legend is on top) and the
canvas is `viewBox="0 0 110 184"`; only the legend's text is listed.

**T81** (g1-g3) -- two legends in one diagram. Exit 0 each; **the last
one wins, whole**: its text and its own position, nothing merged from
the first. One-line after one-line:
```
@startuml
legend First
legend Second
Alice -> Bob : hi
@enduml
```

```
Second x=27.966 y=156.8078
```

A block `top left` then a block `bottom right`: only `L2`, at the right (as T72) and the bottom:

```
@startuml
legend top left
L1
end legend
legend bottom right
L2
end legend
Alice -> Bob : hi
@enduml
```

```
L2 x=71.6218 y=156.8078
```

A block then a one-line legend: only the one-line one:

```
@startuml
legend
BlockLeg
end legend
legend LineLeg
Alice -> Bob : hi
@enduml
```

```
LineLeg x=26.314 y=156.8078
```

**T82** (g4-g10) -- the position a legend takes when it does not say.
Exit 0 each. A block with no position words, `bottom` alone, `center`
alone, `bottom center` and the one-line form all draw `L1` at the same
point, x=44.3109 y=156.8078: **the default is bottom, center**. For
contrast, `bottom left` puts it at x=17 and `top` (alone, so centred)
above the diagram at y=36.9659, pushing the heads down to y=81.0339;
`right` is T72's x=71.6218.

| probe | first line(s) | `L1` |
|---|---|---|
| g4 | `legend` | x=44.3109 y=156.8078 |
| g5 | `legend bottom` | x=44.3109 y=156.8078 |
| g6 | `legend center` | x=44.3109 y=156.8078 |
| g7 | `legend bottom center` | x=44.3109 y=156.8078 |
| g8 | `legend L1` | x=44.3109 y=156.8078 |
| g9 | `legend bottom left` | x=17 y=156.8078 |
| g10 | `legend top` | x=44.3109 y=36.9659 |

The sources are T71's with the opening line changed (`legend` ->
`legend bottom`, ...); g8 is T74's shape, `legend L1`.

**T83** (g11-g13) -- the one-line form takes no position. Exit 0 each.
The words after `legend` are the text, position words included; a
colon is a separator only directly after the keyword:

| probe | line | legend text drawn |
|---|---|---|
| g11 | `legend right Foo` | right Foo |
| g12 | `legend top : Foo` | top : Foo |
| g13 | `legend: Foo` | Foo |


**T84** -- one U+FEFF at the front of a line is dropped before it is
read. Measured 2026-10-05 by lane-puml-parse2 with the 1.2026.3 /
208af3a binary run directly, `!pragma teoz true` omitted; `⟨BOM⟩` is
U+FEFF, written into the source as its UTF-8 bytes:

| probe | `-syntax` | drawn |
|---|---|---|
| `⟨BOM⟩participant A` then `A -> B : m` | `SEQUENCE` / `(2 participants)` | as without it |
| `⟨BOM⟩A -> B : m` | the same | the same |
| `A -> B : m` then `⟨BOM⟩== d ==` | the same | the divider `d` |
| `⟨BOM⟩@startuml`, and `⟨BOM⟩@enduml` | the same | as without it |
| `A -> B : ⟨BOM⟩m` | the same | the label `&#65279;m`: inside a line it is kept |
| a block note's lines `⟨BOM⟩x y` and `⟨BOM⟩⟨BOM⟩two` | the same | `x y` and `&#65279;two`: one goes |
| `⟨BOM⟩⟨BOM⟩A -> B : m` | `ERROR` / `1` / `Syntax Error?` | the error page |
| ` ⟨BOM⟩A -> B : m` (a space first) | `ERROR` / `1` / `Syntax Error?` | the error page |

## Where burl differs

`CONFORMANCE.md`'s rows for this area first, then this document's
additions. **burl:** lines are `burlparse.cr`'s output on the same
probe file, against `src/plantuml.cr` at `c43f5ab2`.

### Copied from CONFORMANCE.md, reconciled

| Rule (CONFORMANCE.md) | burl | Oracle 1.2026.3 | Verdict |
|---|---|---|---|
| `@startuml`/`@enduml` both optional | a bare body parses | pipe: wrapped and drawn (T2); file: no diagram, exit 100 (T3) | **agrees with pipe mode.** Deliberate: a fence holds a bare body |
| `@startuml <name>` names the diagram | `#name` | names the output file only (T4) | agrees; extended: the name is not drawn |
| An unclosed `@startuml` is not a diagram | `#complete?` false | pipe: **drawn** (T5); file: no diagram (T6) | **agrees with file mode, not pipe mode.** CONFORMANCE's row is right about file mode and silent about pipe mode |
| `@start<other>` is another type | refused by name | drawn by its own factory (T16), or exit 200 if unknown (T17) | agrees (out of scope) |
| Several diagrams in one file | refused | pipe draws each (T7); file writes one file each (T8) | deliberate departure, as CONFORMANCE says: one fence is one picture |
| `'` and `/' ... '/` comments dropped | dropped | dropped (T25, T28, T29) | agrees for whole-line comments; disagreed for inline and ill-closed ones, D5-D7 below: **FIXED** (`71ea4af6`), and CONFORMANCE's row rewritten to say so |
| A trailing `'` is not a comment | kept | kept (T26, T27) | agrees |
| `title`/`header`/`footer`/`caption` take the rest of the line | four fields | yes, **after a `:` or spaces separator, with quotes stripped** (T50, T51, T67) | disagreed, D10-D11: **FIXED** (`71ea4af6`), CONFORMANCE's row rewritten |
| Any of them may open a block closed by `end title` etc. | yes | yes (T52-T54, T68) | agrees, except D12-D14: D12 and D14 **FIXED** (`71ea4af6`), D13 open; CONFORMANCE's row rewritten |
| `legend` ... `end legend` | refused by name, block skipped | drawn (T71) | deliberate (not implemented): burl does not draw a legend. D17 **FIXED** (`71ea4af6`); CONFORMANCE's row now names the one-line form. **Read since 2026-10-04** (Paul: "Record the words"): `Diagram#legend` and its two position words, nil when not written (S26; T81-T83); drawing it is the renderer's |
| Case of a keyword | case-insensitive | case-insensitive (T47, T54, T60, T75) -- **but `@startuml`/`@enduml` are case-sensitive** (T13) | agrees; burl also refuses `@STARTUML` (**burl:** `Unsupported construct="@STARTUML"`, not renderable), matching the oracle's rejection |
| A rejected line reclassifies the diagram | one `Unsupported` element | T18/T19/T21: reclassified to `CLASS` **and drawn** with no `dot` on `PATH` | deliberate departure: burl reads sequence diagrams only, and refuses a line of another type by name. CONFORMANCE says the reclassified diagram then dies on `dot`; under 1.2026.3 it did not (open question Q3) |

### New findings

Every row below is a place `src/plantuml.cr` did something the oracle
does not, at `c43f5ab2`. **None of them was recorded as deliberate**; each
needs either a parser change or a reason written here. The *Status*
column says which it got, after the fixer lane (`71ea4af6`, then `c415a877` on the coordinator's rulings): FIXED, with
the commit; DELIBERATE, with the reason; DEFECT, open, with why. In the
feature file a fixed row's scenario is `@parser`, a deliberate one's is
`@differs` under a `# deliberate:` comment, and an open one's is
`@defect` under a `# DEFECT:` comment. Its assertions are in
`spec/frame_spec.cr`, one example per row.

| # | Question | Oracle | burl (measured at `c43f5ab2`) | Status |
|---|---|---|---|---|
| D1 | Lines before `@startuml` or after `@enduml` | ignored (T10, T11) | parsed as body. **burl:** t09 gives participants `["Zed", "Yan", "Alice", "Bob"]`; t10 gives `["Alice", "Bob", "Zed", "Yan"]`; both renderable | **FIXED in part** (`71ea4af6`): no longer read into the diagram. **DELIBERATE** for the rest: each such line is refused by its first word, `OutOfScope`, "outside the @startuml ... @enduml frame", because no line is silently discarded (`09-errors-and-refusal.md` D5, R1). Ignoring them as the oracle does is that document's Q8 |
| D2 | `@endmindmap` (any `@end...`) inside `@startuml` | closes; the rest is outside (T12) | closes (`@closed = true`) and **keeps parsing**: t11 gives messages `Alice->Bob`, `Carol->Dave`, renderable | **FIXED in part** (`71ea4af6`): any `@end` closes and nothing after it is read in. **DELIBERATE**: the line after it is refused, as D1 |
| D3 | `\startuml` / `\enduml` | directives (T15) | not recognised: **burl:** `Unsupported construct="\\startuml"`, `"\\enduml"` | **FIXED** (`c415a877`), ruled by the coordinator: `\startuml` and `\enduml` are directives; 09's N11 scenario was flipped with it |
| D4 | A frame with no participants: empty, blank, comment-only, title-only | not a sequence diagram -- welcome screen exit 0 (T22, T24), "Empty description" exit 200 (T23), or `CLASS` (T18, T20, T21) | **renderable**, zero participants (t31, t32, t33, t67, t64). `Title -> Bob : hi` gives `title="-> Bob : hi"`, participants `[]`, renderable | **FIXED** (`c415a877`), ruled the oracle's way (09's Q7): one `Unsupported` "empty diagram", `OutOfScope`, on the `@startuml` line (line 1 of a bare body), so it is not renderable. 05's D10, 09's N7 scenarios and ten `plantuml_spec.cr` fixtures were brought along; see that commit. Reconciled with lanes 02, 03 and 07 after the merges: the refusal fires only when nothing else was refused, so a lone refused line (a hyphenated id, an unknown colour or arrow, an unterminated `<style>`) is one refusal, not two -- the refused line already explains why there are no participants |
| D5 | `/' c '/ Alice -> Bob : hi` | message kept (T30) | **the line is dropped silently**: t18 gives zero elements and `renderable=true`. This breaks the parser's own "no line is ever discarded" rule | **FIXED** (`71ea4af6`) |
| D6 | `Alice -> Bob : hi /' tail '/` | label `hi` (T31) | label `"hi /' tail '/"` | **FIXED** (`71ea4af6`) |
| D7 | A block comment whose `'/` is not at the end of its line | does not close; eats the rest, exit 200 (T33) | closes at any line *containing* `'/`, drops that line, parses on: t21 gives one message, renderable | **FIXED** (`71ea4af6`) |
| D8 | Trailing `\` joins lines | joined (T36, T37, T39) | not joined: t25 gives label `"one \\"` and `Unsupported construct="two"`; t26 gives two `Unsupported` lines | **FIXED** (`71ea4af6`); it joins into `@enduml` too (T79) |
| D9 | `newpage`, `@newpage`, `ignore newpage`, `autonewpage N` | in the sequence grammar (G16-G18; T43-T48) | refused with **`Reason::OutOfScope`, "not a line of the sequence grammar"** -- the wrong reason: they are in the grammar and not implemented, which is `NotImplemented` | **FIXED** (`71ea4af6`): `NotImplemented`, constructs `newpage` (also for `@newpage`), `ignore newpage`, `autonewpage`. *2026-10-04, lane-puml-06b, on Paul's ruling "Read it now":* `newpage`, `@newpage` and a titled `newpage` are read as a `Newpage` element, title kept; `ignore newpage` and `autonewpage` stay refused, `NotImplemented`. *2026-12-06, plan 318 SEQPAGE:* both are read and drawn as S19 says, `PageSetting` and `IgnoredNewpage` elements |
| D10 | `title: X`, `header: X`, `footer: X`, `caption: X` | text is `X` (T50, T67) | text keeps the colon: `title=": Colon Title"`, `header=": Colon Head"`, etc. | **FIXED** (`71ea4af6`) |
| D11 | `title "X"` | text is `X` (T51) | `title="\"Quoted Title\""` | **FIXED** (`71ea4af6`) |
| D12 | `end  title` (two spaces) | not a terminator; exit 200 (T55) | accepted (`\Aend\s*title\z`): `title="One"`, renderable | **FIXED** (`71ea4af6`): the block does not close, and is refused on its `title` line (`OutOfScope`, "a title block with no end title") |
| D13 | An empty `title`/`header`/`caption` block | exit 200 (T57, T70, T69) | empty string, renderable: `title=""`, `header=""`, `caption=""` | **FIXED** (`c415a877`): refused on the opening line, `OutOfScope`, construct the keyword, the field left nil. 09's N6 scenario was flipped with it |
| D14 | A one-line text with no letter, digit, `_` or `.` (`title ---`) | exit 200 (T58) | `title="---"`, renderable | **FIXED** (`71ea4af6`): refused, `OutOfScope`, construct `title` |
| D15 | A comment line inside a title block | removed (T64) | kept: `title="' hidden\nOne"` (the block is read raw, past the comment filter) | **FIXED** (`71ea4af6`) |
| D16 | `left`/`right`/`center` before `header`/`footer` | accepted, one-line and block (T66, T68) | refused as `Unsupported construct="left"`, `"right"`, `"center"`; for the block form each body line and `endheader` become `Unsupported` too (t56: four elements) | **FIXED** (`71ea4af6`): read, and not recorded -- cosmetic |
| D17 | One-line `legend X` | drawn (T74) | treated as a block opener: everything to end of source is skipped looking for `end legend`, so t60 is **incomplete** with one element | **FIXED** (`71ea4af6`): refused by name, `NotImplemented`, and the rest parses. The block form is tried first, as T72 and T80 show. Since 2026-10-04 the one-line form is read as `Diagram#legend`, with no position (T83) |
| D18 | An unclosed `title` block | exit 200 (T56) | not renderable, but `#title` swallows the rest: `title="One\nAlice -> Bob : hi\n@enduml"`, `complete=false`. Same outcome, recorded because the title text is wrong | **FIXED** (`71ea4af6`): the `title` line is refused and the lines after it are read; `complete` is true |
| D19 | A second `@startuml` before `@enduml` | the first part is discarded (T9) | refused, as for two diagrams -- consistent with the deliberate row above | **DELIBERATE**: one fence is one picture, and a restart that discards the lines before it would break "no line is ever discarded" |
| D20 | An unclosed block comment with two or more body lines before it | the frame is closed and what precedes the comment is drawn, exit 0 (T78) | the comment eats `@enduml`, so `complete=false` and nothing is drawn | **FIXED** (`c415a877`): the frame counts as closed when an end directive followed the comment, so what precedes it is drawn; with one body line or none it is D4's refusal (T35, T33). A frame with no end directive at all stays incomplete |
| D21 | A U+FEFF at the front of a line (`⟨BOM⟩participant A`) | one is dropped before the line is read; two, or one after a space, is a syntax error (T84) | refused: the line did not match | **FIXED** (lane-puml-parse2, 2026-10-05): `Parser#parse` drops one U+FEFF from the front of every line, block bodies and the frame directives included |

**Reproduced, 2026-10-12** (Paul, on the quirk ballot: quirks 6 and 7, "reproduce both"; burl-44, lane-puml-hyphen). D1, D2's line after the `@end` and D19 now do what the oracle does, and the DELIBERATE rulings in those three rows are superseded: a line before the first `@startuml` or after the block's `@end...` is ignored (T10-T12), and a `@startuml` inside an open block restarts it, discarding every line before it (S3, T9). The restart is decided on the raw lines, before the comment layer, as `BlockUmlBuilder.java:102-105` decides it. So a `@startuml` inside a `/' ... '/` comment restarts too: measured on 1.2026.3 and 1.2026.8, `@startuml` / `A -> B : one` / `/'` / `@startuml` / `'/` / `C -> D : two` / `@enduml` draws C and D only, as do three starts in a row (the last wins). A `@startuml` after the block has closed is still a second diagram and is still refused (pipe and file mode are open with Paul, quirk 5). The rows above keep what was believed until then.

Not differences, recorded because they are easy to get wrong:

- `\n` inside a title is kept verbatim by the parser (**burl:**
  `title="A \\n B"`); the oracle breaks the line there (T62). Splitting
  is the renderer's job, as for message labels.
- `!exit` is refused by name as a preprocessor directive (**burl:**
  `Unsupported construct="!exit"`), which is the out-of-scope rule for
  `!` lines; the oracle stops reading there (T76).
- An unclosed block comment: with one body line or none before it the
  oracle draws no diagram (T35, T33), and burl refuses it as an empty
  diagram. With two or more the oracle draws them (T78), and since D20
  was fixed so does burl. (This bullet used to claim agreement for every
  unclosed comment, off T35 alone.) With no frame at all both draw what
  precedes the comment (T78's p2).
- A trailing `\` before `@enduml` joins it (T79): the oracle finds no
  diagram, exit 100, and burl, which joins the same way since D8, has
  an unclosed frame, not renderable.
- A non-breaking-space separator: both read `NbspTitle` (T42).

## Open questions

- **Q1. Is a `newpage` page title ever drawn?** The Java stores it
  (`SequenceDiagram.java:247`) and 1.2026.3 did not draw it on either
  page (T44). Settle by reading the page renderer (`teoz`/`graphic`,
  `08-layout.md`'s area) and re-running T44 under 1.2026.8 or a HEAD
  build.
- **Q2. Which framing is burl's reference: pipe or file?** The two
  modes disagree on bare bodies, unclosed blocks and multiple diagrams
  (T2-T8). burl follows pipe mode for bare bodies and file mode for
  unclosed blocks. Settle by a decision written into
  `CONFORMANCE.md`'s frame section: a markdown fence is closest to
  pipe mode, which would make an unclosed `@startuml` drawable.
  **Answered 2026-10-12:** the CLI matches each mode (Paul, 2026-10-12,
  quirk 5; measured that day against 1.2026.3 and 1.2026.8, file mode
  exits 100 for a bare body, an unclosed block, an empty file and a
  junk line, pipe mode 0, 0, 50 and 200, and both write the same files,
  which `cli.cr`'s `blocks` and `wrapped` already did). The library
  (`PlantUML.parse`) keeps an unclosed block not-complete, the reversible
  default for burl integration (coordinator, 2026-10-12): a live editor
  needs to know a fence was cut off.
- **Q3. Does a reclassified diagram need `dot`?** CONFORMANCE (1.2026.8)
  says the oracle dies on `dot`; under 1.2026.3 with no `dot` on `PATH`
  the class diagrams of T19 and T21 drew in utxt, exit 0. Settle by
  running t64 and t65 under 1.2026.8 on the same host.
- **Q4. svg on this host.** CONFORMANCE says `-tsvg` fails with
  `Fontconfig head is null` where there is no `/etc/fonts`; here it
  worked. Settle by recording the host's font setup beside the oracle
  row; it decides which transcripts can be re-run where.
- **Q5. `@pause`, `@unpause`, `@append`** (G25): UNMEASURED. Settle
  with one probe each; they are framing and belong here.
- **Q6. Relative indentation in block text.** `removeEmptyColumns`
  (`CommandMultilinesTitle.java:81`) suggests common indentation is
  removed and relative indentation kept; T63 shows no leading
  whitespace drawn for either line, which does not tell the two apart.
  UNMEASURED; settle by measuring the text x-offset of an indented
  line against an unindented one of the same width.
- **Q7. Where does `CommandMainframe` fit?** It is registered with the
  title commands (`CommonCommands.java:111`) and was not probed here.
  UNMEASURED; it probably belongs with this area's title family.
- **Q8. What does burl do with an empty diagram (D4), and with the
  lines an unclosed block comment leaves (D20)?** RULED (coordinator,
  with `09-errors-and-refusal.md` Q7): the oracle's way -- refused, and
  D20 follows T78, T35 and T33. Done in `c415a877`.
- **Q9. Ignore the text outside the frame (D1, D2), or refuse it?**
  `09-errors-and-refusal.md` Q8. burl refuses it today, by its first
  word; the oracle ignores it.
