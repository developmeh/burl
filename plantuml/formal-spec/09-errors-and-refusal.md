# 09. Errors and refusal

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]`
(T1).

**Three different PlantUMLs are in play, and this area is where they
disagree most.** The oracle here is the nixpkgs build: the Java jar run
on OpenJDK 21 through a wrapper that sets `GRAPHVIZ_DOT` to graphviz
14.1.2, so **`dot` is available**. `CONFORMANCE.md` measured 1.2026.8, the
GraalVM native image, on a machine with **no `dot`**. The Java was read at
September's HEAD, newer than both. Every place the three were seen to
disagree is marked **[version]** where it occurs and collected under
*Open questions*.

Java citations name files under `src/main/java/net/sourceforge/plantuml/`
at `87fe16c0` as `File.java:line`. Files outside the scratch clone's
sparse set (`core/`, `error/`, `eggs/`, `cli/`, `utils/`, `text/`,
`preproc2/`, `syntax/`, `theme/`, `BlockUml*.java`) were read with
`git show 87fe16c0:<path>`; the line numbers are the file's own.
`src/plantuml.cr` citations are burl's parser at `c43f5ab2`.

How the transcripts were taken, once, so that each need not repeat it:

- Every probe is a file under `scratchpad/oracle/09/`, named in its
  transcript, and was run **four ways** by `09/run.sh`:
  **[A]** `plantuml -tutxt -pipe < f` (what `oracle.sh utxt` runs),
  **[B]** `plantuml -tutxt -o <dir> f` (the file argument),
  **[C]** `plantuml --check-syntax f`, and
  **[D]** `plantuml --check-syntax -pipe < f`. Each exit code was taken
  from the command itself, never from a pipeline (T2 says why).
- **syntax mode** is `plantuml -syntax < f`, which prints the diagram
  type the oracle settled on, or the error (`Pipe.java:171-183`). It is
  the instrument for *reclassification* (T3).
- utxt output is quoted with trailing whitespace stripped, and with the
  boilerplate the error image carries -- the Welcome text, the version
  banner, the "N days old" warning, the paid-feature adverts -- elided
  and counted. Runs of 40 or more blanks inside a line are shown `[...]`.
- What burl's parser does with the same file was read with
  `09/burlparse.cr` (it prints `renderable?`, `complete?`, the element
  count, the participants and every `Unsupported`); its output is
  `09/burl-verdicts.txt`, quoted as **burl:**.

**How the vocabulary's oracle steps read in this area.** "The oracle" is
`plantuml -tutxt -pipe`, i.e. `oracle.sh utxt`. "The oracle exits *n*" is
that command's own exit status. "The oracle reports a syntax error on
line *n*" means exit 200 with an `ERROR` report whose position, plus one,
is *n* -- for **any** `PSystemError`, whatever its message, because the
oracle has one error channel for all of them (S3). "The oracle's output"
is its stdout and stderr together.

## Grammar

This area has no command grammar of its own. It has the rules that
decide *whether* the commands of `03`-`08` ever run, and the shape of
the answer when they do not. Notation as in `01`: `ws` is `[ \t]`,
`eol` is end of line.

### G1. The block, in file mode

```
file        = { junk } { block { junk } }
block       = start-line { line } end-line
start-line  = { ws } ( "@" | "\" ) "start" 1*any
end-line    = { ws } ( "@" | "\" ) "end" { any }
```

- `StartUtils.java:51-63`: a start line is optional whitespace, `@` or
  `\`, the **case-sensitive** word `start`, and at least one more
  character. `@StartUML` is not a start line (T26).
- `StartUtils.java:119-121` with `:95-117`: an end line is `@end` or
  `\end` followed by **anything**. `@endfoo` closes a `@startuml` (T28).
  Also case-sensitive: `@EndUML` is not an end line.
- `BlockUmlBuilder.java:101-137`: lines before the first start line and
  between blocks are dropped (T25, T24). A second start line before an
  end line **restarts** the block, discarding what was collected
  (`:102-105`), so `@startuml` twice then one `@enduml` is one diagram
  (T30). A block is only emitted at an end line (`:127-136`): a start
  line never closed produces no block at all (T20, file mode: exit 100).
- `BlockUmlBuilder.java:110-113` with `StartUtils.java:131-150`: a line
  that is exactly `!exit` (after trimming) pauses collection until the
  end line, so every line after it is dropped (T110).

### G2. The block, in pipe mode

`-pipe` does not use G1 to find the diagram. `Pipe.java:202-247` reads
stdin itself:

```
pipe-input   = { diagram }
diagram      = framed | unframed          (* unframed only for the first *)
framed       = { blank } start { line } [ end ]
start        = "@start" { any }           (* line.startsWith, column 0, case-sensitive *)
end          = "@end" <type> { any }      (* the same <type> letters as the start *)
```

- `:216-224`: a line beginning `@start` (column 0) begins a diagram; the
  expected end is `@end` plus the letters after `@start`.
- `:238-239`: **the first diagram of the input may be unframed**: if no
  `@start` line is seen, the whole input is wrapped as
  `"@startuml\n" + input + "@enduml\n"` (T19). A framed diagram whose end
  never comes is closed by appending the expected end (`:240-241`; T20).
- `Pipe.java:93-112`: every diagram in the input is rendered, one after
  another, into the same stdout (T21, T22).
- `:210-211`: a line beginning `@@@format ` switches the output format.
- `:216-217`: text read before the start line is discarded ("discard
  any previous input"), so `hello` above `@startuml` is dropped (T25,
  exit 0). The string then goes through G1 as usual.

The consequence for line numbers: in pipe mode an unframed input is
reported one line later than it was written, because a `@startuml` was
added above it (S3).

### G3. Diagram-type dispatch

```
types(start-line) = UNKNOWN                         if the letters after "start" name nothing
                  | { SEQUENCE, STATE, CLASS, OBJECT, ACTIVITY,
                      DESCRIPTION, COMPOSITE, TIMING, HELP, SPRITES }   for "uml"
                  | { MINDMAP } | { GANTT } | ...   for the other names
```

- `DiagramType.java:69-92, 94-218`: the type set is read off the start
  line, **case-insensitively** for the type word (`:220-232`). `uml`
  maps to ten types at once (`:197-200`); every other known word to one;
  anything else to `UNKNOWN` (`:215-216`).
- `PSystemErrorUtils.java:58-59`: `UNKNOWN` is answered with
  `PSystemUnsupported` -- "Diagram not supported by this release of
  PlantUML" -- before any factory runs (T33).
- `PSystemErrorUtils.java:61-97`: a `@startuml` whose **second line**
  is a Graphviz header, `ditaa`, `salt` or `nwdiag {` is answered with a
  hint error instead ("This looks like a DOT diagram. Please use
  @startdot instead of @startuml."; T34).
- `PSystemBuilder.java:132-200`: otherwise the factories are tried in
  this fixed order, skipping those whose type is not in the set:
  `PSystemWelcomeFactory`, `PSystemColorsFactory`,
  **`SequenceDiagramFactory`**, `ClassDiagramFactory`,
  `ActivityDiagramFactory`, `DescriptionDiagramFactory`,
  `StateDiagramFactory`, `ActivityDiagramFactory3`, `BpmDiagramFactory`,
  then forty-odd more, most of them one-line "eggs" (`license`,
  `version`, `sudoku`, ...) that also claim type `SEQUENCE`
  (`PSystemSingleLineFactory.java:58-61`: "This is a hack for
  @startuml").
- `PSystemBuilder.java:257-273`: **the first factory that returns a
  diagram wins**, and the source becomes that kind of diagram. This is
  the whole mechanism of *reclassification* (S5).
- `PSystemBuilder.java:274-280`: a factory that throws is recorded as
  an error "Fatal crash error, you should send a mail to
  plantuml@gmail.com with: ..." and the loop goes on.
- `PSystemBuilder.java:282-285`: if no factory succeeded, their errors
  are merged into one (S4).

### G4. The sequence factory's verdict

```
sequence-verdict(source) =
    EMPTY-ERROR                          if source.isEmpty()            (* only start, end, comments, blanks *)
  | first-failure(lines)                 if some line fails
  | EMPTY-ERROR                          if source has exactly 2 lines
  | nothing                              if the diagram has no participants
  | diagram                              otherwise
first-failure(line) = SYNTAX-ERROR       if no command's pattern matches the line
                    | EXECUTION-ERROR(m) if the matched command returned error(m)
```

- `PSystemCommandFactory.java:153-158`: `source.isEmpty()`
  (`UmlSource.java:255-269`: every line is a start, an end, a `'`
  comment or blank) gives the error "Empty description" (T18).
- `PSystemCommandFactory.java:165-176, 203-229`: lines are taken in
  order; the **first** line that no command matches is "Syntax Error?"
  (`:205-210`), and the first command that returns an error is an
  execution error carrying that message (`:216-223`). Either **stops
  the factory** (`:173-174`): nothing after the first failing line is
  looked at (T51).
- `PSystemCommandFactory.java:322-338`: a line is offered to the
  commands in registration order (`sequencediagram/SequenceDiagramFactory.java:99-156`)
  and the first whose pattern matches takes it. A multi-line command
  that never finds its terminator does not match at all (`:329-337`,
  `:361-379`), so its first line is a syntax error (T89).
- `PSystemCommandFactory.java:196-198` with `sequencediagram/SequenceDiagram.java:590-593`:
  a sequence diagram that parsed cleanly but has **no participants**
  returns nothing -- neither a diagram nor an error -- and the next
  factory gets the source (T43, T44).
- `AbstractDiagram.java:173-176` with `ProtectedCommand.java:66-77`:
  every command runs inside a guard that turns a Java exception into an
  execution error "You should send a mail to plantuml@gmail.com with
  this log (V<version>) <exception>", printing the stack trace to
  stderr (T84, T85).

### G5. Preprocessor lines

The preprocessor runs on the block before G3, line by line
(`BlockUml.java:150-160`, `tim/TContext.java:325-340`). A line is
classified by `text/TLineType.java:151-260`, first match wins:

```
pp-line = comment-simple  | comment-long-start
        | "!define" ws ident "("                    (* LEGACY_DEFINE *)
        | "!definelong" ws ident                    (* LEGACY_DEFINELONG *)
        | "!define" ws ident                        (* AFFECTATION_DEFINE *)
        | "!" [ "local" | "global" ] [ "$" ] ident [ "?" ] "="   (* AFFECTATION *)
        | "!ifdef" | "!undef" | "!ifndef" | "!assert" | "!if"
        | "!" { "unquoted" ws | "final" ws } "function"  ws [ "$" ] ident
        | "!" { "unquoted" ws | "final" ws } "procedure" ws [ "$" ] ident
        | "!else" | "!elseif" | "!endif" | "!while" | "!endwhile"
        | "!foreach" | "!endfor"
        | "!end" ( "function" | "definelong" | "procedure" )
        | "!return" | "!theme"
        | "!include" [ "url" | "_many" | "_once" ]
        | "!includedef" | "!import" | "!startsub" | "!endsub"
        | "!includesub" | "!log" | "!dump_memory" | "!option"
        | PLAIN                                      (* everything else *)
```

- Each keyword alternative is `^ ws* keyword \b` (`TLineType.java:53-56`),
  so leading whitespace is allowed (T130) and the keyword must end at a
  word boundary. **Classification is case-insensitive and execution is
  not**: the patterns compile through `regex/Pattern2.java:114` with
  `CASE_INSENSITIVE`, so `!DEFINE` is classified as a define, and then
  the eater that runs it consumes the exact lowercase characters
  (`tim/Eater.java:252-256`) and fails with the message `a001` (T142).
- `TLineType.java:163-164`: a line with no `!` anywhere is `PLAIN`
  without further tests.
- A `!` line that matches none of the keywords is `PLAIN` and goes to
  the diagram like any other line (`TContext.java:424-426`). That is how
  `!pragma` and `!assume` reach their diagram commands
  (`CommandPragma.java:64-74`, `CommandAssumeTransparent.java:59-65`),
  and how an unknown `!nosuchdirective` becomes a sequence **syntax
  error** rather than a preprocessor error (T106).
- The full keyword list the Java itself publishes is
  `syntax/LanguageDescriptor.java:279-313` (35 entries); S9 goes through
  every one.

## Semantics

### S1. What a run can produce

Every block ends as exactly one of six outcomes. The first column is
the name the rest of this document uses.

| outcome | what it is | exit | how to tell | T |
|---|---|---|---|---|
| **diagram** | the sequence factory accepted every line | 0 | `-syntax` prints `SEQUENCE` | T3, T7 |
| **reclassified** | the sequence factory failed or gave up, and a later factory accepted the whole block (S5) | **0** | `-syntax` prints `CLASS`, `STATE`, `ACTIVITY`, ... | T3, T35-T45 |
| **welcome** | the block is `@startuml` + `@enduml` and nothing else, after preprocessing (S6) | **0** | `-syntax` prints `OTHER` / `(Empty)` | T3, T16, T17 |
| **error** | a `PSystemError`: every factory failed, or the preprocessor failed | 200 | an `ERROR` report (S3) | T8 and most others |
| **unsupported** | a start line naming no known type | 200 | "Diagram not supported by this release of PlantUML"; no `ERROR` report | T33 |
| **nothing** | no block was found at all | 100 or 50 | "No diagram found" / "No file found" | T6, T19, T31 |

Citations: `PSystemBuilder.java:251-285` (the loop and its three
exits), `PSystemWelcomeFactory.java:52-53`, `PSystemErrorUtils.java:58-59`
(unsupported), `BlockUmlBuilder.java:127-136` (a block exists only when
closed), `ExitStatus.java:102-113` (the codes).

**Only one of the six is a sequence diagram, and two of the others exit
0.** An exit code of 0 says "something was drawn", never "this was
read as a sequence diagram". A checker that wants the second must ask
`-syntax` (T3).

### S2. Exit codes

| exit | rule | citation | T |
|---|---|---|---|
| 0 | every block of the input became a diagram of *some* type, the welcome placeholder included | `ExitStatus.java:102-113` | T7, T16, T35 |
| 200 | at least one block is an **error** or **unsupported**; it wins over every other code, so one broken diagram among good ones still gives 200 | `ExitStatus.java:103-104`; `Pipe.java:176-177` | T8, T22, T33, T84 |
| 100 | file mode read the file and found no closed `@start`...`@end` block | `ExitStatus.java:109-110` | T19[B], T20[B], T26[B], T31[B] |
| 50 | nothing to read: the file does not exist, **or `-pipe` got an empty stdin** | `ExitStatus.java:106-107`; `Pipe.java:93` with `:236-237` | T6, T31[A] |

The flags, measured against each other on the same sources:

- **`-pipe` does not mask the exit code.** Every probe's [A] and [B] runs
  agree on 0 against 200 (T8, T46, T63, T102, ...); the only disagreements are the framing cases T19, T20, T26 and T31. What `-pipe` changes
  is *framing* (G2): an unframed or unclosed body is wrapped and drawn,
  exit 0, where the file argument says exit 100 (T19, T20).
- **A pipeline masks it.** `oracle.sh utxt < f | head` leaves `$?` as
  `head`'s 0 while the oracle exited 200, and the first thing on stdout
  is the Welcome text (T2). That is the whole of the report that
  `participant Foo-Bar` "printed the Welcome placeholder with exit 0":
  the oracle exits **200** on it in all four modes (T8).
- **`oracle.sh check` never prints `exit 200`.** It runs under
  `set -euo pipefail`, so a non-zero status from the oracle ends the
  script before its `echo "exit $?"`; the script exits 200 itself, with
  the oracle's stderr report on the terminal (T2). Its output on an
  error is therefore `ERROR` / position / message, not `exit 200`.
- **`-tutxt` on a file argument** gives the same code as `-pipe` on a
  framed source, reports the line 1-based and counted in the file, and
  writes the error *image* as text into `<name>.utxt` (every [B] run).
- **`--check-syntax`** (alias `--syntax-check`, and the deprecated
  `-checkonly`: `cli/CliFlag.java:139`) parses without writing an image
  and gives the same code as the file argument, but prints only
  `Some diagram description contains errors` -- **no line number**
  (every [C] run). `Run.java:347` is its only reader.
- **`--check-syntax -pipe` is not a syntax check.** `Pipe.java:104-111`
  never consults the flag, so it renders a PNG to stdout like `-pipe`
  alone and reports on stderr like `-pipe` alone (every [D] run).
- **`-syntax`** is the pipe-mode syntax check (`cli/CliFlag.java:229`;
  `cli/CliOptions.java:133` makes it imply `-pipe`). It prints the
  diagram type and description, or the `ERROR` report, **on stdout**
  (`Pipe.java:171-183`; T3).
- **`--no-error-image` is a no-op in pipe mode on this binary**: the
  error image is still written (T5). HEAD's `Pipe.java:86-91` says this
  was issue 2820 and has since been fixed **[version]**.

### S3. The shape of an error report

One error, three channels, and they do not say the same thing.

1. **Pipe stderr** (and `-syntax` stdout) is exactly three lines
   (`StdrptPipe0.java:49-58`): `ERROR`, then the **0-based position** of
   the error's line within the block *as the oracle numbered it*, then
   the message with its suffix. T8: `ERROR` / `1` / `Syntax Error?
   (Assumed diagram type: sequence)` for an error on the second line.
   An **unsupported** block prints nothing here (`:50`, which tests for
   `PSystemError` only; T33 [A]).
2. **File-mode stderr** is `Error line N in file: <path>` with N
   **1-based and counted in the file** (`StdrptPipe0.java:72`, `lineError + 1`),
   then, once at the end of the run, `Some diagram description contains
   errors` (`:63-65`). T22: the broken line is file line 5; pipe mode
   calls it position 1, counted inside the second diagram.
3. **The error image** (`PSystemError.java:126-146, 157-163`): a
   `[From string (line N) ]` header, the source lines up to and
   including the failing one (the first 5 and last 20 when there are more
   than 40: `:178-199`), and the message. It is drawn in the requested
   format; in SVG every line survives (T4, which shows `participant
   Foo-Bar`), but **the ASCII backend is lossy**: the failing line is
   sometimes drawn as a row of `^` with its text lost (T8, T9), and
   sometimes survives with a row of `^` drawn above it (T47).
   Read the text of an error from stderr or from SVG, never from utxt.

Rules common to all three:

- **The suffix.** Every message from a factory carries ` (Assumed
  diagram type: <type>)` (`ErrorUml.java:89-93`), where `<type>` is the
  factory that produced the winning error (S4). Preprocessor messages
  have none (`PSystemErrorPreprocessor.java:53-54` passes a null type;
  T102).
- **Which line.** The position is the *last line of the error's trace*
  (`PSystemError.java:98-104`). For a line that failed, that is the
  line. For a whole-source hint it is the end of the block: T34 reports
  position 4, the `@enduml`, for a `digraph` on line 2.
- **Only the first failure is reported.** The sequence factory stops at
  the first bad line (G4); T51 has two bad lines and reports only the
  first.
- **Pipe-mode positions shift under wrapping.** An unframed input gets a
  `@startuml` above it (G2), so its line 1 is reported as position 1,
  not 0 (T26: `@StartUML` on source line 1 is "position 1").
- **The image is not a function of the source.** Sources shorter than 5
  lines get the Welcome text prepended (`PSystemError.java:218-219`;
  T8). Depending on the **minute of the hour** the image also gets a
  Patreon, Liberapay or dedication advert (`:221-231`; the "Add your own
  dedication" block in T48 and T49, absent from the others), and every
  image carries a version line and, on this binary, "This version of
  PlantUML is 250 days old" (`:148-155`). A golden taken of an oracle
  error image will not reproduce.
- **A Java exception** inside a command is not a crash of the run: it
  becomes an ordinary error whose message is "You should send a mail to
  plantuml@gmail.com with this log (V1.2026.3) <exception>", **and** the
  full stack trace goes to stderr ahead of the report
  (`ProtectedCommand.java:66-77`; T84, T85). This is the only stack trace
  this area produced. `CONFORMANCE.md`'s `IllegalStateException` from
  `GraphvizSolverB` for `Foo-Bar -> Baz`, on 1.2026.8 with no `dot`, did
  not reproduce here (T9) **[version]**.

### S4. Which error is reported, when every factory failed

- Every factory that failed contributes a `PSystemError`
  (`PSystemBuilder.java:257-273`). They are merged by keeping the one
  with the **highest score**, and on a tie **the first one added**
  (`PSystemErrorUtils.java:140-147`, strict `<`).
- A score is `trace.size() * 10 + message score`
  (`PSystemError.java:382-385`): roughly, the factory that read furthest
  wins. The message score is 0 for everything in S7 except "No such
  color" (10: `CommandExecutionResult.java:77-79`) and the four
  second-line hints (100: `PSystemErrorUtils.java:66-95`).
- **The three-line mask.** `PSystemColorsFactory` is tried *before* the
  sequence factory (`PSystemBuilder.java:134-135`) and is a single-line
  factory: it looks only at sources that are exactly three lines long
  once `removeInitialNoise` has dropped blank lines, `skinparam ` lines
  and `!pragma ` lines after the start (`PSystemSingleLineFactory.java:73-76`,
  `UmlSource.java:78-105`), and it answers any body line it does not
  know with `Syntax Error?`, assumed type `sequence` (`:95-99`). Its score
  ties the sequence factory's for a failure on the same line, and it was
  added first. So **a three-line source never shows the sequence
  grammar's own message**: `return x` alone reports "Syntax Error?" (T65)
  where the same line followed by a message reports "Nowhere to return
  to." (T66); `end box` likewise (T77 against T76).
- **The mask also moves the line.** Because noise lines are dropped
  first, a four-line source whose first body line is a `!pragma` is three
  lines to the egg, which then reports the *next* line: T97 (`!pragma
  graphviz_dot jdot`) and T128 (`!pragma 123 abc`) both report a syntax
  error on line 3, the innocent `Alice -> Bob : hi`. With the pragma
  moved off the first body line the real message comes out: T98.
- Consequence for a conformance suite: **assert a message only on a
  source of four or more lines with no `!pragma`/`skinparam`/blank line
  directly after `@startuml`.** Every message scenario in the feature
  file does.

### S5. When a source stops being a sequence diagram

Five things take a `@startuml` source out of the sequence grammar. Only
the first two are visible as such; the other three look like success.

1. **The start line names another type** (G3): `@startmindmap` draws a
   mind map, exit 0 (T32); a word PlantUML does not know is
   **unsupported**, exit 200 (T33).
2. **The second line is a foreign header** -- Graphviz, `ditaa`, `salt`,
   `nwdiag {` -- and the source is answered with a hint error, exit 200
   (`PSystemErrorUtils.java:61-97`; T34).
3. **Reclassification.** The sequence factory rejects a line, a later
   factory accepts the whole block, and the source is drawn as that kind
   of diagram, **exit 0, no message** (`PSystemBuilder.java:263-272`).
   Measured, with what `-syntax` said (T3):

   | the line that did it | became | T |
   |---|---|---|
   | `Foo ..> Bar` | CLASS | T35 |
   | `class Foo` | CLASS | T36 |
   | `Foo : bar` | CLASS | T37 |
   | `hide nothingatall` | CLASS | T38 |
   | `Alice -[#nosuchcolour]> Bob : hi` | CLASS | T40 |
   | `Alice - Bob : x`, `Alice -- Bob : x` (no arrowhead) | CLASS | T41, T42 |
   | `[*] --> Idle` | STATE | T39 |
   | `Alice -> Foo-Bar : x` (hyphen on the target side) | ACTIVITY (the legacy one) | T12 |
   | `end` as the only body line | ACTIVITY (`activity3`) | T45 |

   Every earlier `Alice -> Bob : hi` in those sources is redrawn as
   whatever the new type makes of it -- two class boxes joined by `--` in
   T35. The picture is wrong and the exit code is 0.
4. **No participants.** A source the sequence grammar accepts but that
   names no participant -- only a `skinparam`, only a `title` -- is
   handed on by `isIncomplete` (`sequencediagram/SequenceDiagram.java:590-593`,
   `PSystemCommandFactory.java:196-198`) and becomes an **empty class
   diagram**, exit 0 (T43, T44).
5. **Nothing at all.** `@startuml` + `@enduml` is the welcome
   placeholder (S6).

**The hyphen, on this binary.** `CONFORMANCE.md`'s first hyphen row says
`Foo-Bar -> Baz : x` "stops being a sequence diagram" and dies in
Graphviz. On 1.2026.3 with `dot` present it does **not**: every
source-side form stays a sequence **error**, exit 200, "Syntax Error?"
on the line (T9, T10, T11, T14), as do `participant Foo-Bar` (T8, T15)
and the quoted-then-bare case (T13), matching `CONFORMANCE.md`'s other
two rows. The reclassification *does* happen with the hyphen on the
**target** side (T12), which `CONFORMANCE.md` does not list
**[version]**.

### S6. The welcome placeholder, exactly

- **Welcome, exit 0**, when the block that reaches the factories is two
  lines long (`PSystemWelcomeFactory.java:52-53`), i.e. `@startuml` and
  `@enduml` with nothing between them **after preprocessing**. Comments
  are removed by the preprocessor (`tim/TContext.java:329-331`), so a comment-only body is also
  welcome (T17). UNMEASURED: a body of `!define` lines only should be
  welcome by the same rule; no probe tried it. `-syntax` says `OTHER` / `(Empty)` (T3).
- **Not welcome** when the body holds only blank-looking lines: those
  survive preprocessing, the source is three or more lines, and
  `UmlSource.isEmpty` makes it the error "Empty description", exit 200
  (`PSystemCommandFactory.java:153-158`; T18).
- **Welcome text on an error**, exit **200**, whenever an error's source
  is under five lines (`PSystemError.java:218-219`): T8, T9, T46, and
  every short probe. This is the output that is easy to misread as the
  placeholder. The discriminator is the exit code, or the `ERROR` report
  on stderr, never the first line of stdout.

### S7. Every rejection message a sequence diagram can get

The messages the Java can attach to a `@startuml` source that the
sequence factory, or the machinery around it, rejects. "Seen" names the
transcript; `UNMEASURED` means no probe produced it, and says why.
Messages print with the S3 suffix.

**From the sequence commands** (`sequencediagram/`; the
`CommandExecutionResult.error` sites, grepped exhaustively):

| # | message | emitted at | trigger | seen |
|---|---|---|---|---|
| M1 | `After create command, you have to send a message to "<p>"` | `sequencediagram/SequenceDiagram.java:209-210` | `create P`, then a message not involving P | T75 |
| M2 | `Nowhere to return to.` | `sequencediagram/command/CommandReturn.java:119` | `return` with nothing activated and no message before it | T66 |
| M3 | *(the activate string, M12-M14)* | `sequencediagram/command/CommandReturn.java:151` | `return`'s implied deactivation failed | via M12-M14 |
| M4 | `Cannot create group` | `sequencediagram/command/CommandGrouping.java:162`, from `sequencediagram/SequenceDiagram.java:415-416` | `else` or `end` with no group open | T63, T64 |
| M5 | *(the activate string)* | `sequencediagram/command/CommandParticipant.java:197` | `create participant X` failed to activate | via M12-M14 |
| M6 | `Nothing to deactivate.` | `sequencediagram/command/CommandDeactivateShort.java:83` | a bare `deactivate` with nothing active | T73 |
| M7 | *(the activate string)* | `sequencediagram/command/CommandDeactivateShort.java:87` | | via M12-M14 |
| M8 | `Error in pattern : <format>` | `sequencediagram/command/CommandAutonumber.java:129` | an `autonumber` format `DecimalFormat` rejects | T82 |
| M9 | `Error in pattern : <format>` | `sequencediagram/command/CommandAutonumberResume.java:110` | the same, on `autonumber resume` | T83 |
| M10 | *(the activate string)* | `sequencediagram/command/CommandActivate2.java:109` | `++`/`--` on a message failed | via M12-M14 |
| M11 | *(the activate string)* | `sequencediagram/command/CommandActivate.java:130` | `activate`/`deactivate`/`destroy`/`create X` failed | via M12-M14 |
| M12 | `You cannot Activate/Deactivate just after a ...` | `sequencediagram/SequenceDiagram.java:368-369` | any life event right after a `...` delay | T74 |
| M13 | `You cannot deactivate here` | `sequencediagram/SequenceDiagram.java:383-384` | `deactivate X` before any message, X never activated | T69 |
| M14 | `Activate/Deactivate already done on <id>` | `sequencediagram/SequenceDiagram.java:408` | the last message refused the life event | UNMEASURED: `activate` twice (T71) and `destroy` twice (T72) are both accepted; no probe found the refusing case |
| M15 | `Illegal sequence arrow` | `sequencediagram/command/CommandArrow.java:325` | an arrow with no `<`, `>`, `\`, `/` or `x` in its dressing | UNMEASURED: the headless forms tried are reclassified to CLASS (T41, T42), which hides the sequence error if it is raised at all |
| M16 | `Cannot parse line <line>` | `sequencediagram/command/CommandReferenceMultilinesOverSeveral.java:132` | a multi-line `ref` whose first line its own regex then rejects | UNMEASURED |
| M17 | `Missing starting box` | `sequencediagram/command/CommandBoxEnd.java:79` | `end box` with no `box` open | T76 |
| M18 | `Box cannot be nested` | `sequencediagram/command/CommandBoxStart.java:119` | **commented out**: never emitted | -- |
| M19 | `Skin read error` | `sequencediagram/command/CommandSkin.java:84` | an `IOException` loading a skin | UNMEASURED: a missing skin gives M31 instead (T96) |

**From the commands every diagram shares**
(`command/CommonCommands.java:52-123`, all registered by
`sequencediagram/SequenceDiagramFactory.java:100`), and the command framework:

| # | message | emitted at | trigger | seen |
|---|---|---|---|---|
| M20 | `Syntax Error?` | `command/PSystemCommandFactory.java:205-210` | no command matches the line | T8, T46-T54, T61, T62 and more |
| M21 | `Empty description` | `command/PSystemAbstractFactory.java:52, 59-65`, via `PSystemCommandFactory.java:153-158, 191-194` | a body of blank lines only | T18 |
| M22 | `No such color` | `command/CommandExecutionResult.java:77-79`, via `SingleLineCommand2.java:178-179` and `CommandMultilines2.java:121-122` | a colour name the colour set does not know, where a command reads it | T79, T80 |
| M23 | `You should send a mail to plantuml@gmail.com with this log (V<version>) <exception>` | `command/ProtectedCommand.java:66-77`, wrapping every command at `core/AbstractDiagram.java:173-176` | a Java exception inside a command | T84, T85 |
| M24 | `Syntax error: <line>` | `command/SingleLineCommand2.java:166-167` | a command whose `isForbidden` is true | not reachable: no command under `sequencediagram/` overrides `isForbidden` |
| M25 | `Cannot parse line <line>` | `command/SingleLineCommand2.java:170-171` | `isValid` matched and the matcher then did not | UNMEASURED; an internal inconsistency |
| M26 | `PSystemError cannot be cast` | `command/SingleLineCommand2.java:173-174` | internal | UNMEASURED |
| M27 | `No legend defined` | `command/CommandMultilinesLegend.java:136` | `legend` ... `end legend` with nothing between | T90 |
| M28 | `No title defined` | `command/CommandMultilinesTitle.java:88` | `title` ... `end title` with nothing between | T91 |
| M29 | `No caption defined` | `command/CommandMultilinesCaption.java:88` | the same for `caption` | T92 |
| M30 | `Empty header` | `command/CommandMultilinesHeader.java:111` | the same for `header` | T93 |
| M31 | `Empty footer` | `command/CommandMultilinesFooter.java:111` | the same for `footer` | T94 |
| M32 | `Scale cannot be zero` | `command/CommandScale.java:100, 105` | `scale 0` | T95 |
| M33 | `Argument must be positive` | `command/CommandPage.java:95` | `page` with a non-positive argument | UNMEASURED |
| M34 | `This directive has been renamed to '!pragma layout smetana'. Please update your diagram.` | `command/CommandPragma.java:124-126` | `!pragma graphviz_dot jdot` | T98 (masked in T97, S4) |
| M35 | `This directive has been renamed to '!pragma layout <value>'. Please update your diagram.` | `command/CommandPragma.java:128-130` | `!pragma graphviz_dot <anything else>` | UNMEASURED; same branch shape as M34 |
| M36 | `Bad syntax for skinparam` | `command/CommandSkinParamMultilines.java:103` | a malformed `skinparam { }` block | UNMEASURED |
| M37 | `General failure: no style available.` | `command/CommandSkinParam.java:115`, `SkinLoader.java:110`, `CommandStyleMultilinesCSS.java:98`, `CommandStyleSingleLineCSS.java:96` | internal | UNMEASURED |
| M38 | `Error in style definition: <e>` | `command/CommandStyleImport.java:132`, `CommandStyleMultilinesCSS.java:95`, `CommandStyleSingleLineCSS.java:94` | a `<style>` block that does not parse | UNMEASURED |
| M39 | `Cannot read: <path>`, `Invalid URL to style definition: <e>` | `command/CommandStyleImport.java:124, 130, 134` | `<style>` import of a missing file or bad URL | UNMEASURED |
| M40 | `Cannot find style <name>` | `TitledDiagram.java:168` | `skin <name>` naming no known skin | T96 |
| M41 | sprite messages: `Cannot decode Base64 PNG sprite.`, `Unknown MD5 sprite reference: <md5>`, `Cannot read sprite <e>`, `No such internal sprite: <name>`, `Cannot read: <src>`, `No sprite defined.`, `Only 4, 8 or 16 graylevel are allowed.`, `Cannot decode sprite.` | `command/CommandSpriteBase64.java:94`, `CommandSpriteMd5.java:81, 88`, `CommandSpriteStdlib.java:83`, `CommandSpriteStdlibSvg.java:81`, `CommandSpriteFile.java:116-150`, `CommandFactorySprite.java:130, 206, 214` | a broken `sprite` definition | UNMEASURED: sprites are out of scope (`CONFORMANCE.md`) |
| M42 | `Use 'across' instead of 'accross'` | `command/note/sequence/FactorySequenceNoteAcrossCommand.java:228-229` | `note accross` | T78 |

**From dispatch** (before or around the factories):

| # | message | emitted at | trigger | seen |
|---|---|---|---|---|
| M43 | `This looks like a DOT diagram. Please use @startdot instead of @startuml.` | `error/PSystemErrorUtils.java:65-71` | the second line is a Graphviz header | T34 |
| M44 | `This looks like a DITAA diagram. Please use @startditaa instead of @startuml.` | `error/PSystemErrorUtils.java:73-79` | the second line is `ditaa` | UNMEASURED |
| M45 | `This looks like a salt diagram. Please use @startsalt instead of @startuml.` | `error/PSystemErrorUtils.java:81-87` | the second line is `salt` | UNMEASURED |
| M46 | `This looks like a network diagram. Please use @startnwdiag instead of @startuml.` | `error/PSystemErrorUtils.java:89-95` | the second line is `nwdiag {` | UNMEASURED |
| M47 | `Fatal crash error, you should send a mail to plantuml@gmail.com with: <throwable>` | `PSystemBuilder.java:274-280` | a factory threw outside a command | UNMEASURED |
| M48 | `Diagram not supported by this release of PlantUML` (the **unsupported** outcome, not an error) | `error/PSystemUnsupported.java:58-80` | `@start<unknown>` | T33 |

**From the preprocessor** (a `PSystemErrorPreprocessor`: no type
suffix, `BlockUml.java:190-193`), the ones a probe produced:

| # | message | emitted at | trigger | seen |
|---|---|---|---|---|
| P1 | `cannot include <what>` | `tim/TContext.java:663, 676, 683, 895` | `!include`, `!include_many`, `!includesub` of something missing | T102, T121, T136 |
| P2 | `Cannot load theme <name>` | `tim/EaterTheme.java:84, 89` | `!theme` of a theme that does not exist. HEAD's other path, `tim/TContext.java:737` "No such theme", was not the one taken | T104 |
| P3 | `Assertion error` | `tim/EaterAssert.java:58-60` | `!assert` of a false expression | T111 |
| P4 | `Cannot import` | `tim/TContext.java:628` | `!import` of a missing archive | T122 |
| P5 | `Cannot open URL` | `preproc2/PreprocessorUtils.java:159`, `tim/TContext.java:830` | `!includeurl` that cannot be fetched | T137 |
| P6 | `No if related to this endif`, `No if related to this else` | `tim/iterator/CodeIteratorIf.java:172, 180` | `!endif` / `!else` with no `!if` | T129, T140 |
| P7 | `Cannot use local variable here` | `tim/TMemoryGlobal.java:79` | `!local` outside a function | T134 |
| P8 | `a001` | `tim/Eater.java:252-256` | a directive in the wrong case (G5) | T142 |
| P9 | `Compile Error <ftype> <type>`, `Fatal parsing error`, `Function not found <f>` | `tim/TContext.java:451, 385, 553` | internal / an unknown function in a directive | UNMEASURED; an unknown function in a *label* is kept verbatim with no error (T133) |

### S8. What the sequence grammar rejects, and what it lets through

Every probe of this area, one row each: the line (in the context the
transcript gives it), the oracle's verdict on 1.2026.3 in pipe mode
(file mode where it differs), and what burl's parser does with the same
file. "burl refuses" means `renderable?` is false with an `Unsupported`
naming the construct shown; **bold** marks a row where burl and the
oracle disagree, and each such row is in *Where burl differs*.

**The frame**

| probe | oracle | T | burl |
|---|---|---|---|
| `@startuml` / `@enduml`, nothing between | exit 0, **welcome** | T16 | **renderable, zero elements** |
| a `'` comment only | exit 0, **welcome** | T17 | **renderable, zero elements** |
| blank and tab-only lines only | 200, `Empty description` | T18 | **renderable, zero elements** |
| no `@startuml` at all | pipe: 0, drawn; file: 100 | T19 | renderable (deliberate) |
| `@startuml` never closed | pipe: 0, drawn; file: 100 | T20 | `complete?` false |
| two diagrams in one source | 0, both drawn | T21 | refuses line 4, `a second @startuml in one source` (deliberate) |
| two diagrams, the second broken | 200; the first is still drawn | T22 | refuses the second `@startuml` and the bad line |
| `@enduml` twice | 0 | T23 | renderable |
| a line after `@enduml` | 0, the line ignored | T24 | **refuses it (`this`)** |
| a line before `@startuml` | 0, the line ignored | T25 | **refuses it (`hello`)** |
| `@StartUML` ... `@EndUML` | pipe: 200 on line 1; file: 100 | T26 | refuses both lines |
| `  @startuml` indented | 0 | T27 | renderable |
| `@startuml` ... `@endfoo` | 0 | T28 | renderable |
| `\startuml` ... `\enduml` | 0 | T29 | **refuses both lines** |
| `@startuml` twice, one `@enduml` | 0 | T30 | **refuses the second `@startuml`** |
| an empty input | pipe: 50; file: 100 | T31 | `complete?` false |

**Dispatch** (S5)

| probe | oracle | T | burl |
|---|---|---|---|
| `@startmindmap` | 0, a mind map | T32 | refuses `@startmindmap` and every body line |
| `@startfoo` | 200, **unsupported** | T33 | refuses `@startfoo` |
| `digraph G {` as the second line | 200, M43 | T34 | refuses `digraph` and `}`, **reads `a -> b` as a message** |
| `Foo ..> Bar` after a message | 0, **CLASS** | T35 | refuses `Foo` (deliberate) |
| `class Foo` after a message | 0, **CLASS** | T36 | refuses `class` (deliberate) |
| `Foo : bar` after a message | 0, **CLASS** | T37 | refuses `Foo` (deliberate) |
| `hide nothingatall` | 0, **CLASS** | T38 | refuses `hide nothingatall`, NotImplemented |
| `[*] --> Idle` after a message | 0, **STATE** | T39 | refuses `[*]` (deliberate) |
| `Alice -[#nosuchcolour]> Bob : hi` | 0, **CLASS** | T40 | **renderable: a message coloured `#nosuchcolour`** |
| `Alice - Bob : x` | 0, **CLASS** | T41 | **renderable: a solid message with no head** |
| `Alice -- Bob : x` | 0, **CLASS** | T42 | **renderable: a dotted message with no head** |
| only `skinparam ArrowColor red` | 0, an empty **CLASS** diagram | T43 | **renderable, no participants** |
| only `title Hello` | 0, an empty **CLASS** diagram | T44 | **renderable, no participants** |
| only `end` | 0, **ACTIVITY** (`activity3`) | T45 | **renderable: one `GroupEnd`** |

**Lines in the body**

| probe | oracle | T | burl |
|---|---|---|---|
| `Foo` | 200, `Syntax Error?` on it | T46 | refuses `Foo` |
| `Foo Bar` | 200, `Syntax Error?` | T47 | refuses `Foo` |
| `this is just some prose` | 200, `Syntax Error?` | T48 | refuses `this` |
| `- item` | 200, `Syntax Error?` | T49 | refuses `-` |
| a bad line between two good ones | 200 on the bad line; the next line is never read | T50 | refuses it; the next line is still parsed |
| two bad lines in a row | 200 on the **first** only | T51 | refuses **both** |
| a bad line after three good ones | 200 on it; no Welcome text (5+ lines) | T52 | refuses it |
| `Foo` as the only body line | 200, `Syntax Error?` | T53 | refuses `Foo` |
| a bad first body line | 200 on it | T54 | refuses it |
| unicode names and labels (`Ålice`, `日本`) | 0 | T55 | renderable, same ids |
| tabs as the only whitespace | 0 | T56 | renderable |
| CRLF line endings | 0 | T57 | renderable |
| a lone CR (U+000D) inside a line | a line break, as LF: 0 when what follows the CR is a line, 200 at the line it starts when not | T160 | the same: lines split on CR, LF and CRLF |
| a tab inside a quoted name | 0, the tab kept in the name | T58 | renderable, id `A\tB` |
| `Alice ->` with no target | 0, **a message to the right edge** | T59 | **refuses `Alice`, "not a line of the sequence grammar"** |
| `-> Bob : x` | 0, a message from the left edge | T60 | **refuses `->`, "not a line of the sequence grammar"** |
| `participant Foo-Bar` | 200, `Syntax Error?` | T8, T15 | **renderable: a participant `Foo`; `-Bar` is lost** |
| `Foo-Bar -> Baz : x` | 200, `Syntax Error?` (not reclassified, **[version]**) | T9 | refuses `Foo-Bar`, naming the hyphen |
| `Foo-Bar -> Baz`, `Foo-Bar --> Baz : x` | 200, `Syntax Error?` | T10, T11 | refuses `Foo-Bar`, naming the hyphen |
| `Alice -> Foo-Bar : x` | 0, **ACTIVITY** | T12 | refuses `Alice`, **"not a line of the sequence grammar" -- the hyphen is not named** |
| `participant "Foo-Bar"` then `Foo-Bar -> Baz` | 200 on the second line | T13 | refuses `Foo-Bar`, naming the hyphen |
| `par` ... `and` ... `end` | 200 on `and` | T61 | refuses `and` |
| `participant "Foo" as "Bar"` | 200 | T62 | refuses `participant` |
| `end` with no group | 200, M4 | T63 | **renderable** |
| `else` with no group | 200, M4 | T64 | **renderable** |
| `return x` first | 200, M2 (masked to `Syntax Error?` at 3 lines) | T65, T66 | **renderable** |
| `return` after a message, nothing active | 0 | T67 | renderable |
| `deactivate Bob`, never activated, after a message | 0 | T68 | renderable |
| `deactivate Bob` before any message | 200, M13 | T69 | **renderable** |
| `deactivate` twice, `activate` twice, `destroy` twice | 0 | T70-T72 | renderable |
| bare `deactivate`, nothing active | 200, M6 | T73 | refuses `deactivate` **as not in the grammar** |
| `activate Bob` right after `...` | 200, M12 | T74 | **renderable** |
| `create Carol`, then a message not to Carol | 200, M1 | T75 | **renderable** |
| `end box` with no box | 200, M17 | T76, T77 | **renderable; the line produces no element at all** |
| `note accross : x` | 200, M42 | T78 | refuses `note`, NotImplemented |
| `activate Bob #notacolour` | 200, M22 | T79 | **renderable** |
| `participant Alice #nosuchcolour` | 200, M22 | T80 | **renderable** |
| `autonumber abc` | 200, `Syntax Error?` | T81 | **renderable: an `Autonumber` start with no number** |
| `autonumber 1 1 "0.0.0"` | 200, M8 | T82 | **renderable** |
| `autonumber resume "0.0.0"` | 200, M9 | T83 | **renderable** |
| `autonumber 1 99999999999` | 200, M23 and a stack trace | T84 | **`PlantUML.parse` raises `ArgumentError`** |
| `\|\|99999999999\|\|` | 200, M23 and a stack trace | T85 | **renderable: a gap with no pixel count** |
| `participant Alice order abc` | 200, `Syntax Error?` | T86 | **renderable; `order abc` ignored** |
| `destroy Nobody`, never mentioned | 0 | T87 | renderable |
| `alt` never closed | 0 | T88 | renderable |
| a multi-line `note` never closed | 200 on the `note` line | T89 | not renderable **only because the note swallowed `@enduml`**: `complete?` false, no `Unsupported` |
| empty `legend` block | 200, M27 | T90 | refuses `legend`, OutOfScope, "an empty legend block" (NotImplemented until 2026-10-04, when burl began reading legends) |
| empty `title`, `caption`, `header`, `footer` block | 200, M28-M31 | T91-T94 | **renderable, the field set to the empty string** |
| `scale 0` | 200, M32 | T95 | refuses `scale` **as not in the grammar** |
| `skin nosuchskin` | 200, M40 | T96 | refuses `skin` **as not in the grammar** |
| `!pragma graphviz_dot jdot` | 200, M34 (masked in T97) | T97, T98 | refuses `!pragma` |
| a note, a divider, a delay, a gap, a `ref`, via `-tutxt` | 0, **all drawn** (**[version]**: `CONFORMANCE.md` saw 1.2026.8's ASCII backend throw on these) | T99, T100 | renderable, `ref` included since 2026-10-04 (read as a `Ref`, 05 D11); before that `ref` was refused, NotImplemented |
| `skinparam NoSuchThing 42` | 0 | T101 | renderable |

### S9. The preprocessor, directive by directive

Every `!` word the Java knows -- the 35 of
`syntax/LanguageDescriptor.java:279-313`, plus the forms `TLineType`
accepts that the list does not name -- with what `TLineType` calls it
(`text/TLineType.java`), where it runs, what it did on the oracle, and
what burl does. **burl refuses every one of them the same way**: a line
whose first character is `!` becomes `Unsupported`, reason `OutOfScope`,
detail "the preprocessor is out of scope", construct = the line's first
whitespace-delimited word (`src/plantuml.cr:699-701`). That was checked
on every probe below (`09/burl-verdicts.txt`), so the burl column gives
only the construct. **Since 26bd9083 the reason is `Preprocessor`,
with no detail** (`src/plantuml/unsupported.cr`, `Parser#preprocessor`),
and `spec/unsupported_spec.cr` asserts it, with the construct, on every
`!` line of T7-T142.

| directive | class (`TLineType.java`) | runs at | what it does | oracle | burl construct |
|---|---|---|---|---|---|
| `!include f` | INCLUDE `:128-131` | `TContext.java:799-896` | splices a file in | missing file: 200, P1 (T102) | `!include` |
| `!include <lib/x>` | INCLUDE | `TContext.java:799-896` | splices a stdlib file in | 0 (T127) | `!include` |
| `!include_many f` | INCLUDE `:130` | as `!include`, allowing repeats | | missing: 200, P1 (T136) | `!include_many` |
| `!include_once f` | INCLUDE `:130` | as `!include`, refusing repeats | | UNMEASURED | `!include_once` |
| `!includeurl u` | INCLUDE `:130` | `TContext.java:826-830` | fetches a URL | unreachable: 200, P5 (T137) | `!includeurl` |
| `!includedef f` | INCLUDE_DEF `:135` | `TContext.java:694-724` | includes definitions only | **missing file: 0, silently** (T123) | `!includedef` |
| `!includesub f!S` | INCLUDESUB `:143` | `TContext.java:644-692` | includes one `!startsub` section | missing: 200, P1 (T121) | `!includesub` |
| `!import f` | IMPORT `:137` | `TContext.java:606-629` | opens an archive for later includes | missing: 200, P4 (T122) | `!import` |
| `!theme t` | THEME `:126` | `TContext.java:732-764`, `EaterTheme.java` | loads a theme | missing: 200, P2 (T104); `plain`: 0 (T126) | `!theme` |
| `!define X v` | AFFECTATION_DEFINE `:66-68` | `TContext.java:439-441, 480-482` | defines a text macro | 0, `WHO` replaced by `Bob` (T103) | `!define` |
| `!define F(x) v` | LEGACY_DEFINE `:58-60` | `CodeIteratorLegacyDefine` | defines a parametrised macro | 0, the call expanded (T124) | `!define` |
| `!definelong X` ... `!enddefinelong` | LEGACY_DEFINELONG `:62-64`, END_FUNCTION `:119-122` | `CodeIteratorLegacyDefine` | a multi-line macro | 200, `Syntax Error?` on the bare use `TWO` (T125) | `!definelong`, `!enddefinelong` |
| `!undef X` | UNDEF `:87` | `TContext.java:421-423, 499-502` | forgets a macro | 0 (T115) | `!undef` |
| `!ifdef X` ... `!endif` | IFDEF `:85`, ENDIF `:109` | `CodeIteratorIf` | conditional on a definition | 0; the undefined branch dropped (T117) | `!ifdef`, `!endif` |
| `!ifndef X` | IFNDEF `:89` | `CodeIteratorIf` | the converse | UNMEASURED | `!ifndef` |
| `!if e` ... `!endif` | IF `:93` | `CodeIteratorIf` | conditional on an expression | **never closed: 0** (T107) | `!if` |
| `!elseif e` | ELSEIF `:107` | `CodeIteratorIf` | | UNMEASURED; not in `LanguageDescriptor` | `!elseif` |
| `!else` | ELSE `:105` | `CodeIteratorIf` | | alone: 200, P6 (T140) | `!else` |
| `!endif` | ENDIF `:109` | `CodeIteratorIf.java:172` | | alone: 200, P6 (T129) | `!endif` |
| `!while e` ... `!endwhile` | WHILE `:111`, ENDWHILE `:113` | `CodeIteratorWhile` | a loop | 0; two messages, `n 0` and `n 1` (T118) | `!while`, `!endwhile` |
| `!foreach $x in [...]` ... `!endfor` | FOREACH `:115`, ENDFOREACH `:117` | `CodeIteratorForeach` | a loop over a list | 0; one message per element (T131) | `!foreach`, `!endfor` |
| `!function $f()` ... `!return v` ... `!endfunction` | DECLARE_RETURN_FUNCTION `:95-98`, RETURN `:124`, END_FUNCTION | `CodeIteratorReturnFunction` | a function returning a value | 0 (T119) | `!function`, `!return`, `!endfunction` |
| `!endfunction` alone | END_FUNCTION | `TContext.java:442-444` | builds an error result **and discards it** | **0, silently** (T138) | `!endfunction` |
| `!procedure $p()` ... `!endprocedure` | DECLARE_PROCEDURE `:100-103` | `CodeIteratorProcedure` | a procedure emitting lines | 0, the call expanded (T108) | `!procedure`, `!endprocedure` |
| `!unquoted procedure P(x)` | DECLARE_PROCEDURE, modifier `:101` | as `!procedure` | arguments need no quotes | 0 (T135) | `!unquoted` |
| `!final function ...` | modifier `:96, :101` | as `!function` | not redefinable | UNMEASURED | `!final` |
| `!$x = v` | AFFECTATION `:70-73` | `CodeIteratorAffectation` | a variable | 0, `$who` replaced (T109) | `!$x` (the variable, not a keyword) |
| `!global $x = v` | AFFECTATION `:71` | as above | explicitly global | 0 (T139) | `!global` |
| `!local $x = v` | AFFECTATION `:71` | `TMemoryGlobal.java:79` | function-local | outside a function: 200, P7 (T134) | `!local` |
| `!assert e` | ASSERT `:91` | `TContext.java:415-417, 489-492` | fails the diagram if false | false: 200, P3 (T111) | `!assert` |
| `!log text` | LOG `:145` | `TContext.java:445-447, 631-634` | writes to the log | 0, nothing on stderr (T112) | `!log` |
| `!dump_memory` | DUMP_MEMORY `:147` | `TContext.java:412-414, 484-487` | dumps the variables | 0 (T113) | `!dump_memory` |
| `!option k v` | OPTION `:149` | `TContext.java:418-420, 494-497` | sets a preprocessor option | 0 (T114) | `!option` |
| `!startsub S` ... `!endsub` | STARTSUB `:139`, ENDSUB `:141` | `CodeIteratorSub` | names a section for `!includesub`; the lines stay | 0, the message drawn (T120) | `!startsub`, `!endsub` |
| `!exit` | PLAIN (no pattern); `StartUtils.java:131-150` | `BlockUmlBuilder.java:110-113` | **stops reading the block** | 0; the message after it is not drawn (T110) | `!exit` |
| `!pragma k v` | PLAIN | the diagram: `CommandPragma.java:64-74` | sets a pragma | `teoz true`: 0 (T105); `123 abc`: 200 (T128); `graphviz_dot jdot`: 200, M34 (T98) | `!pragma` |
| `!assume transparent dark` | PLAIN | the diagram: `CommandAssumeTransparent.java:59-65` | background hint | 0 (T116) | `!assume` |
| `!nosuchdirective` | PLAIN | the diagram | nothing matches it | 200, **`Syntax Error?`**, not a preprocessor error (T106) | `!nosuchdirective` |
| `!DEFINE X v` | AFFECTATION_DEFINE (case-folded) | `tim/Eater.java:252-256` | the eater wants lower case | 200, P8 `a001` (T142) | `!DEFINE` |
| `   !define X v` (indented) | AFFECTATION_DEFINE | | leading blanks allowed | 0 (T130) | `!define` |
| `!end` | a prefix of the `!end...` keywords | | listed alone by `LanguageDescriptor.java:284` | not probed on its own | `!end` |

Three preprocessor behaviours that no `!` line shows, and that burl
**does not refuse**, because the line they sit on is not a `!` line:

- **Builtin functions in text are expanded.** `Alice -> Bob :
  %upper("hi")` draws the label `HI` (T132). burl keeps the label
  `%upper("hi")` verbatim and calls the diagram renderable.
- **An unknown function in text is left alone.** `%nosuchfn("hi")` is
  drawn verbatim with no error (T133). burl agrees.
- **A `!` inside a label is text** (`hi!`, T141); `TLineType.java:163-164`
  only classifies lines, and this one matches no directive. burl agrees:
  the line does not *start* with `!`.

### S10. burl's refusal rules, as a specification

These are the rules `src/plantuml.cr` is built around, restated so that
a second implementation could be held to them. Each says what the code
does today and, where a probe showed the code breaking the rule, which
probe.

- **R1. No line is silently discarded.** Every line that is not blank,
  not a comment and not a frame line becomes either an `Element` or a
  named field of the `Diagram` (`title`, `header`, `footer`, `caption`,
  `footbox?`, a participant's `box`, `skinparams`)
  (`src/plantuml.cr:11-16, 255-258`). A line the parser does not
  understand becomes `Unsupported` (`:766-769`). **Measured breaches**:
  `end box` with no box produces nothing (T76 burl; `:708-709`); a
  declaration's text after the name is dropped unless it is `order N`,
  `<<...>>` or a trailing `#colour` (`:969-971`), which is how
  `participant Foo-Bar` becomes `Foo` (T8) and `order abc` vanishes
  (T86); an unclosed multi-line note or title swallows every following
  line, `@enduml` included (T89; `:908-915`, `:783-789`); a line inside a
  `skinparam { }` block that is not `key value` is skipped (`:833-836`,
  read off source, not probed).
- **R2. A refusal is an `Unsupported` element with a reason.**
  `Unsupported::Reason` has two members (`:466-472`): `NotImplemented`,
  "in PlantUML's sequence grammar, not implemented here", and
  `OutOfScope`, "not in the sequence grammar at all: the preprocessor,
  another diagram type, or a line the reference implementation rejects".
  **There is no third member for the preprocessor**: a `!` line is
  `OutOfScope` with the detail "the preprocessor is out of scope"
  (`:699-701`), and that detail string is the only thing that tells it
  apart. The rule the reason must follow: `NotImplemented` for a line
  the oracle accepts as sequence syntax; `OutOfScope` for a line the
  oracle rejects, reclassifies, or hands to the preprocessor. **Measured
  misassignments**: bare `deactivate` (T73), `scale` (T95), `skin` (T96),
  `-> Bob : x` (T60) and `Alice ->` (T59) are all sequence syntax the
  oracle accepts in some context, and all get `OutOfScope` with "not a
  line of the sequence grammar".
  **Since 26bd9083** the enum has the third member, `Preprocessor`, and
  every `!` line gets it; `OutOfScope` no longer covers the
  preprocessor. The five misassignments stand: their dispatch is areas
  03, 04 and 07's (N9).
- **R3. A refusal keeps its line number and source.** `line_number` is
  the 1-based physical line of the string handed to `PlantUML.parse`,
  and `source` is that line unstripped (`:259-265, 1031-1033`). It is
  **not** the oracle's pipe position (0-based, and shifted when pipe mode
  wraps an unframed body: S3).
- **R4. Anything unsupported makes the diagram unrenderable.**
  `renderable? = complete? && unsupported.empty?` (`:551-553`), with
  `complete? = opened ? closed : seen_body` (`:686`): a framed source
  must reach an `@end` line, and an unframed one must have a body.
- **R5. One fence is one diagram.** A second `@startuml` is
  `Unsupported`, "a second @startuml in one source" (`:660-662`), and so
  is any other `@start<word>`, "only sequence diagrams are in scope"
  (`:667-671`).
- **R6. The first `@end` line closes the frame**, whatever follows `@end`
  (`:675-678`, as the oracle: T28), **and parsing continues after it**:
  a significant line after `@enduml` is refused (T24).
- **R7. A refusal names its construct.** `Unsupported#message` is
  "burl does not draw this yet: <construct> (<detail>)" (`:481-484`). The
  word "yet" is a promise that fits `NotImplemented` only; for an
  `OutOfScope` line it tells the reader something false. **Since
  26bd9083 the message follows the reason**: `NotImplemented` "burl
  does not draw this yet: <construct>", `OutOfScope` "not
  sequence-diagram syntax: <construct>", `Preprocessor` "not in burl's
  preprocessor subset: <construct>" (since PRE-A, 2026-10-15, which runs
  S12's subset; before it, "burl does not run the PlantUML preprocessor:
  <directive>"), each with ` (<detail>)` when there is one.
- **R8. The parse is total.** `PlantUML.parse` returns a `Diagram` for
  every input (`:11-13`). **Measured breach**: `autonumber 1 99999999999`
  raises `ArgumentError: Invalid Int32` from `String#to_i` at
  `src/plantuml.cr:822` (T84 burl). Fixed by lane 06 (b5c8109e): the line is now an
  `Unsupported` `autonumber`.

### S11. What a renderer draws when a diagram is not renderable

The recommendation, per ticket #339 as `CONFORMANCE.md` cites it ("a
note using something unsupported must say so, naming the construct,
rather than rendering silently wrong"):

- **Draw no part of the diagram.** Not the columns that did parse, not a
  best guess. A partial picture is the silent wrongness #339 exists to
  prevent, and the oracle agrees: its error image holds the source and
  the message, never a partial diagram (T8, T4).
- **Draw one refusal block instead**, listing every `Unsupported` in
  source order as `line <line_number>: <construct> -- <detail>`, each
  followed by its `source` line verbatim, and, when `complete?` is false,
  a last line saying the frame never closed.
- **List every refusal, not the first.** The oracle stops at the first
  bad line (S3, T51); burl has them all (T51 burl: both lines), and the
  reader fixes them in one pass instead of one per render.
- **Say which kind each is.** `NotImplemented` is "burl cannot draw this
  yet"; `OutOfScope` is "this is not sequence-diagram syntax" (for the
  preprocessor: "not in burl's preprocessor subset"). R7's
  wording should follow the reason.
- **Reproduce none of the oracle's decorations**: no Welcome text, no
  version banner, no age warning, no advert, no `(Assumed diagram type:
  ...)` suffix. They are properties of one binary on one minute of one
  day (S3), and they would make burl's own output non-deterministic.
- **Never fall back to another diagram type.** Where the oracle would
  reclassify (S5) and exit 0, burl refuses the line that caused it. That
  is the deliberate difference D1.

### S12. The preprocessor subset C4-PlantUML uses, on 1.2026.8 (plan 318, PRE-A)

Paul, 2026-10-12: *"the preprossors I care about are pulling in other schemas like the C4 one and including other files so use that as a guide"*; 2026-10-15, on plan 318: *"PRE-A, then RND-1..3 toward drawing C4"*. The subset is what `!include <C4/C4_Sequence>` executes (plan 318 note 509: five stdlib files, 2,789 lines), in the order it first meets each form, measured on the 1.2026.8 jar (`149874a`) with `--preproc` (T144-T158). Everything else in S9 stays refused as S9 says.

| form | Java at `149874a` | first use in the C4 chain | transcript |
|---|---|---|---|
| `!global $x = v`, `!$x = v`, `!$x ?= v` (assign if undefined), `$x` substituted in any line | `text/TLineType.java:176` (AFFECTATION), `tim/EaterAffectation` | C4:10, C4:58 | T144 |
| `!if` / `!elseif` / `!else` / `!endif`; `==`, `!=`, `>=`, `<`, `&&`, `\|\|` | `TLineType.java:191-206`, `tim/iterator/CodeIteratorIf` | C4:17, :439 | T145 |
| `!function $f(...)` / `!return v` / `!endfunction`, and `!end function` | `TLineType.java:221-224`, `CodeIteratorReturnFunction` | C4:43, :47 | T146 |
| `!procedure $p(...)` / `!endprocedure`, and `!end procedure` | as above, `CodeIteratorProcedure` | C4:49, :54 | T147 |
| `!unquoted procedure` / `!unquoted function`: bare (unquoted) arguments | `TLineType` DECLARE_* with `unquoted` | C4:310, :495 | T148 |
| default arguments `$a="v"`, keyword arguments in a call `$a="v"` | `tim/TFunctionSignature`, `EaterFunctionCall` | throughout; C4:1695 | T149 |
| `##` token pasting | `tim/VariableManager.java:59` | throughout | T150 |
| `!while` / `!endwhile` | `TLineType.java:209-212`, `CodeIteratorWhile` | C4:316 | T151 |
| `!foreach $x in <list>` / `!endfor` | `TLineType.java:215-218`, `CodeIteratorForeach`; the list from `%splitstr` (`tim/builtin/SplitStr`) | C4:1294 | T152 |
| `%strlen`, `%strpos`, `%substr` (1 or 2 arguments), `%lower`, `%intval`, `%chr` | `tim/builtin/Strlen`, `Strpos`, `Substr`, `Lower`, `IntVal`, `Chr` | C4:311-317, :767, :1149, :1242 | T153 |
| `%true()`, `%false()`: 1 and 0 | `tim/builtin/AlwaysTrue.java:50`, `AlwaysFalse.java:50` | C4:319, :584 | T154 |
| `%variable_exists`, `%function_exists`, `%set_variable_value` (a computed name), `%get_variable_value` | `tim/builtin/VariableExists`, `FunctionExists`, `SetVariableValue`, `GetVariableValue` | C4:216, :298, :319, :342 | T155 |
| `%version()`: `1.2026.10` (the picture oracle; `1.2026.8` until PAGECHROME, 2026-12-07); `%newline()`: U+E100 (`Jaws.BLOCK_E1_NEWLINE`, `tim/builtin/Newline.java:65-67`, under `JawsFlags.USE_BLOCK_E1_IN_NEWLINE_FUNCTION`), not `\n`; `%breakline()`: a real line break; `%is_dark`: 1 or 0; `!log` (to stderr, not the expansion); `!option` | `GetVersion.java:51`, `Newline.java`, `Breakline`, `IsDark`, `TLineType.java:251, 257` | C4:51, :301, :299, :589, :585, :1478 | T156 |
| `!pragma`: passed through, unexpanded, to the diagram | `TLineType` PLAIN (G5) | C4_Sequence:19 | T157 |
| `!include <C4/X>`: the jar's stdlib copy, spliced in | `TLineType.java:230` (INCLUDE), `tim/TContext.java` | C4_Context:1 etc. | T158 |

**The instrument.** The expansion is what `--preproc -pipe` prints, compared **byte for byte**: blank lines where directives stood, a trailing space where an empty argument was substituted (T149), and U+E100 where `%newline()` stood (T156). `--preproc`'s exit status is the *diagram's*, not the preprocessor's: T156 prints its full expansion and exits 200, because `%breakline()`'s line break leaves a bare `y` that the sequence grammar rejects. So the instrument reads the output, never the exit status.

**Local `!include`** resolves against the directory of the file that holds the `!include`, not the working directory: `sub/nested.iuml` including `part.iuml` looks for `sub/part.iuml`. A missing file is P1, exit 200, in pipe and file mode alike (plan 318 note 509; probes `inc/`, plantuml.burl note 37). **Every strategy includes every time** on 1.2026.8: `!include`, `!include_once` and `!include_many` of the same file twice, in any combination, each splice it twice (`--preproc`, measured 2026-10-15). `TContext.executeInclude` skips a repeated `!include` and refuses a repeated `!include_once` only when `filesUsedCurrent` holds the file, and nothing at `149874a` adds to it. *Correction:* this paragraph first said "`!include_once` twice includes once" (2026-10-15, from a `-tutxt` probe that could not tell one participant declaration from two); that was wrong. An included file that holds its own `@startuml` ... `@enduml` contributes only its body (`DiagramDetector.extractFromFile`), and a variable in the path is substituted (`!$f = "msg"` / `!include $f.iuml` includes `msg.iuml`).

**In the parser (PRE-A, 2026-10-15).** `PlantUML.parse` runs the expander only on a source that uses the preprocessor: a line whose first non-blank character is `!`, other than `!pragma`, or a call `%name(` to a builtin 1.2026.8 registers. Any other source is read as written, as before PRE-A. The expansion's lines are read in place of the source's, each charged to the source line that made it: an included line to its `!include`, a procedure's lines to the call. A form outside the subset refuses the diagram on its source line, named as `Preproc::Error` names it; the source is then read unexpanded, so every other `!` line is refused by its directive, as S9 says. Three limits are the shard's, not the oracle's:
- a local `!include` is refused, because a fence in a note has no folder to resolve it against (T102, T136);
- `!foreach` over JSON data is refused, though the oracle runs it (T131); C4's lists come from `%splitstr`;
- the expansion answers as 1.2026.10 (1.2026.8 until PAGECHROME, 2026-12-07), and text art's oracle is 1.2026.3, so text art refuses a diagram whose expansion called `%version`, `%newline`, `%n` or `%breakline` (by name, "preprocessor call %version("); the SVG draws the picture oracle's answer.

The builtins registered are the 74 that the 1.2026.8 jar's `TContext.addStandardFunctions` registers, read with `javap -c` (2026-10-16). The sources were first read as 71, missing `%dec2hex`, `%hex2dec` and `%str2json`, which 1.2026.8 evaluates (`%dec2hex(10)` gives `a`; burl-ff's PRE-A pass). Those three are refused by name, not implemented: their edges (non-numeric input, negatives) are unmeasured.

**The C4 stdlib, bundled (burl-fb, 2026-10-15; re-vendored from 1.2026.10, plan 1354 M10, 2026-11-17).** The shard carries C4 as the 1.2026.10 jar bundles it: C4-PlantUML **v2.14.0** (`C4Version()`, C4:45), from https://github.com/plantuml-stdlib/C4-PlantUML at tag `v2.14.0`, with the bytes taken from the jar (sha256 `e9bc9e6b2eb715e8c0c929f3dcb5fc1923be13f37599b09c293c66d354e88686`). Until M10 it carried the 1.2026.8 jar's v2.13.0 (sha256 `5e1ecfa8ecd32c90b03bbf3b1eb6f020943f98ab0fcf4032be31a0002ee2c462`), and the rows above cited that copy's lines; they were moved to 2.14.0's (C4:1695, :1294, :1242, :1478), and C4:10, :17 and :216 now read the `$` spelling. Against upstream's tag, the jar's copies are a derivative made by PlantUML's stdlib packaging. Each file rebuilt from the tag by these steps equals the jar's byte for byte (measured 2026-11-17; `stdlib/c4/PROVENANCE.md` has the hashes):
- `C4_Context`, `C4_Container`, `C4_Component`, `C4_Sequence`, `C4_Dynamic` and `C4_Deployment` replace upstream's six-line header (`!if %variable_exists("RELATIVE_INCLUDE")` … `!include https://raw.githubusercontent.com/plantuml-stdlib/C4-PlantUML/v2.14.0/X.puml` … `!endif`) with one line, `!include <C4/X>`;
- `C4_Context` also moves its `sprite $person [48x48/16] {…}` definitions into the jar's sprite store, and refers to them as `sprite $person #c4#c4_context:person`;
- new in 1.2026.10 (PlantUML 4c5d4f76), `NEW_C4_STYLE`, `ROUNDED_STYLE`, `NO_LAY_ROTATE` and `ENABLE_ALL_PLANT_ELEMENTS` gain a leading `$` everywhere, comments included, so `C4.puml` is no longer byte-identical to upstream's. A diagram's own `!NO_LAY_ROTATE = 1` no longer reaches the library, and 1.2026.10 warns for it (07, the no-`$` banner). No bundled file in 1.2026.10, C4 or any of its other 33 libraries, declares a variable without `$` (43,388 files read out with `Stdlib`), so no library line raises that warning. The shard warns wherever the line comes from, as `Eater.checkVariableStartsWithDollar` does at a00eddaf (read).

The expansions re-recorded from 1.2026.10 for M10: T158, and the 14 `spec/fixtures/preproc` fixtures that include `<C4/...>`. Each is 2 blank lines longer, both inside `C4.puml`'s part of the expansion (after line 190 in T158); which new source lines emit them was not pinned down. In `c4-h-props`, the property table moves off the `Rel` it used to trail: 2.14.0's participant procedure takes it (`!$props = $getProps()`), which is what makes C4_Sequence's property table 20 px shorter (plan 1354's c4-property-table cause).

The licence, at https://raw.githubusercontent.com/plantuml-stdlib/C4-PlantUML/v2.14.0/LICENSE (byte-identical to v2.13.0's), quoted whole:

```
MIT License

(c) 2018-2020 Ricardo Niepel, 2021-2026 Ricardo Niepel, kirchsth and contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

Ruling (burl-fb, 2026-10-15): MIT permits it; bundle the jar's copies with this licence beside them and a provenance file naming the upstream URL and tag, the jar as the byte source, the two transformations and each file's sha256, and a check that recomputes those hashes against the committed files.

## Oracle transcripts

T1-T6 were typed by hand from `09/extra-runs.txt` and the three
`09/syntax-runs*.txt` logs; T7-T142 were generated by `09/gen.pl` from
the raw stdout/stderr files each `run.sh` call left beside its probe
(`<probe>.A.out`, `.A.err`, ... `.D.err`). The generator quotes the
source bytes, all four exit codes, the stderr of each run (a stack
trace shortened to its first two and last three lines), and the
`-tutxt -pipe` stdout.

### T1. The oracle's version

```
$ PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml plantuml/oracle.sh version
PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]
exit 0
```

The binary is a `makeCWrapper` around
`/nix/store/i4y48fdcc99kzw28f9mm4102ji1kx9mx-openjdk-21.0.12+2/bin/java -jar .../lib/plantuml.jar`
with `GRAPHVIZ_DOT=/nix/store/1bxr5pjdy193dd8m5szn3580p4w0mx8c-graphviz-14.1.2/bin/dot`
(read off the wrapper's embedded comment with `head -c` on the binary).
`plantuml -help` lists the exit codes `0 Success`, `50 No file found`,
`100 No diagram found in file(s)`, `200 Some diagrams have syntax errors`.

### T2. `oracle.sh check` and a pipeline, on an error

Source: `09/p02-participant-hyphen.puml` (T8) and `09/p01-baseline.puml` (T7).

```
$ oracle.sh check < p02-participant-hyphen.puml ; echo "status $?"
ERROR
1
Syntax Error? (Assumed diagram type: sequence)
status 200

$ oracle.sh check < p01-baseline.puml ; echo "status $?"
exit 0
status 0

$ oracle.sh utxt < p02-participant-hyphen.puml 2>/dev/null | head -3 ; echo "PIPESTATUS ${PIPESTATUS[*]}"

     Welcome to PlantUML!

PIPESTATUS 200 0 0
```

On the error, `check` prints no `exit` line and the script itself exits
200 (`set -euo pipefail` ends it at the failing command). In the
pipeline the oracle exited 200 and `$?` is `head`'s 0, with the Welcome
text as the first thing on stdout.

### T3. Syntax mode: the type each probe became

`plantuml -syntax < <probe>` for 37 probes; stdout lines joined with
` / `. `-syntax` writes its verdict to **stdout**; stderr was empty in
every run.

| probe | exit | stdout |
|---|---|---|
| `p01-baseline.puml` | 0 | `SEQUENCE` / `(2 participants)` |
| `p02-participant-hyphen.puml` | 200 | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `p03-message-hyphen.puml` | 200 | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `p13-empty.puml` | 0 | `OTHER` / `(Empty)` |
| `p14-comment-only.puml` | 0 | `OTHER` / `(Empty)` |
| `p15-no-frame.puml` | 0 | `SEQUENCE` / `(2 participants)` |
| `p20-startmindmap.puml` | 0 | `MINDMAP` / `MindMap` |
| `p22-class-arrow.puml` | 0 | `CLASS` / `(4 entities)` |
| `p23-class-keyword.puml` | 0 | `CLASS` / `(3 entities)` |
| `p24-colon-line.puml` | 0 | `CLASS` / `(3 entities)` |
| `p25-end-no-group.puml` | 200 | `ERROR` / `2` / `Cannot create group (Assumed diagram type: sequence)` |
| `p29-empty-body-junk.puml` | 200 | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `p30-missing-target.puml` | 0 | `SEQUENCE` / `(1 participants)` |
| `p34-hide-unknown.puml` | 0 | `CLASS` / `(2 entities)` |
| `p37-startuml-caps.puml` | 200 | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `p39-state-arrow.puml` | 0 | `STATE` / `(4 entities)` |
| `p43-startunknown.puml` | 200 | (nothing) |
| `p48-arrow-color-junk.puml` | 0 | `CLASS` / `(2 entities)` |
| `p49-whitespace-only.puml` | 200 | `ERROR` / `1` / `Empty description (Assumed diagram type: sequence)` |
| `q27-pragma-junk.puml` | 200 | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `r01-hyphen-no-label.puml` | 200 | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `r06-return-first.puml` | 200 | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `r09-pragma-graphviz.puml` | 200 | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `r14-skinparam-only.puml` | 0 | `CLASS` / `(0 entities)` |
| `r15-title-only.puml` | 0 | `CLASS` / `(0 entities)` |
| `r22-ascii-undrawables.puml` | 0 | `SEQUENCE` / `(2 participants)` |
| `r29-hyphen-rhs.puml` | 0 | `ACTIVITY` / `(2 activities)` |
| `s01-return-first-4lines.puml` | 200 | `ERROR` / `1` / `Nowhere to return to. (Assumed diagram type: sequence)` |
| `s02-end-3lines.puml` | 0 | `ACTIVITY` / `activity3` |
| `u01-deactivate-before-any.puml` | 200 | `ERROR` / `1` / `You cannot deactivate here (Assumed diagram type: sequence)` |
| `u02-pragma-graphviz-midway.puml` | 200 | `ERROR` / `2` / `This directive has been renamed to '!pragma layout smetana'. Please update your diagram. (Assumed diagram type: sequence)` |
| `u03-single-dash-arrow.puml` | 0 | `CLASS` / `(2 entities)` |
| `u04-caption-empty.puml` | 200 | `ERROR` / `3` / `No caption defined (Assumed diagram type: sequence)` |
| `u05-destroy-twice.puml` | 0 | `SEQUENCE` / `(2 participants)` |
| `u06-autonumber-resume-badformat.puml` | 200 | `ERROR` / `4` / `Error in pattern : 0.0.0 (Assumed diagram type: sequence)` |
| `u07-skin-missing.puml` | 200 | `ERROR` / `1` / `Cannot find style nosuchskin (Assumed diagram type: sequence)` |
| `u08-dash-dash-arrow.puml` | 0 | `CLASS` / `(2 entities)` |

`p43` (`@startfoo`, **unsupported**) exits 200 and prints nothing:
`Pipe.java:176-178` hands it to `StdrptPipe0`, which prints only for a
`PSystemError`.

### T4. The error image in SVG

```
$ plantuml -tsvg -pipe < p02-participant-hyphen.puml > x2.svg ; echo "exit $?"
exit 200
```

stdout was 8132 bytes of SVG. Its `<text>` elements, in document order
(`&#160;` is a blank line):

```
Welcome to PlantUML!
&#160;
You can start with a simple UML Diagram like:
&#160;
Bob-&gt;Alice:&#160;Hello
&#160;
Or
&#160;
class&#160;Example
&#160;
You will find more information about PlantUML syntax on
https://plantuml.com
&#160;
(Details by typing
license
keyword)
&#160;
PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]
&#160;
This version of PlantUML is 250 days old, so you should
consider upgrading from https://plantuml.com/download
[From string (line 2) ]
&#160;
@startuml
participant Foo-Bar
Syntax Error? (Assumed diagram type: sequence)
```

stderr: `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)`.
Unlike the utxt rendering of the same error (T8), the failing line
`participant Foo-Bar` is present.

### T5. `--no-error-image` in pipe mode

```
$ plantuml -tutxt -pipe --no-error-image < p02-participant-hyphen.puml ; echo "exit $?"
exit 200
```

stdout: 27712 bytes (the same error image as T8); stderr: `ERROR` / `1`
/ `Syntax Error? (Assumed diagram type: sequence)`.

### T6. A file that does not exist

```
$ plantuml -tutxt nosuchfile.puml ; echo "exit $?"
exit 50
```

stdout empty; stderr: `No file found`.
### T7. A well-formed diagram, for comparison

Probe `09/p01-baseline.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p01-baseline.puml` | **0** | (empty) |
| `plantuml -tutxt p01-baseline.puml` (file argument; wrote `p01-baseline.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p01-baseline.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p01-baseline.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T8. `participant Foo-Bar` -- a hyphen in a declared name

Probe `09/p02-participant-hyphen.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
participant Foo-Bar
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p02-participant-hyphen.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p02-participant-hyphen.puml` (file argument; wrote `p02-participant-hyphen.utxt`) | **200** | `Error line 2 in file: p02-participant-hyphen.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p02-participant-hyphen.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p02-participant-hyphen.puml` (stdout: a PNG, 26546 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T9. `Foo-Bar -> Baz : x` -- a hyphen on the source side of a message

Probe `09/p03-message-hyphen.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Foo-Bar -> Baz : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p03-message-hyphen.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p03-message-hyphen.puml` (file argument; wrote `p03-message-hyphen.utxt`) | **200** | `Error line 2 in file: p03-message-hyphen.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p03-message-hyphen.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p03-message-hyphen.puml` (stdout: a PNG, 26408 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T10. `Foo-Bar -> Baz` with no label

Probe `09/r01-hyphen-no-label.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Foo-Bar -> Baz
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r01-hyphen-no-label.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt r01-hyphen-no-label.puml` (file argument; wrote `r01-hyphen-no-label.utxt`) | **200** | `Error line 2 in file: r01-hyphen-no-label.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r01-hyphen-no-label.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r01-hyphen-no-label.puml` (stdout: a PNG, 26258 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T11. `Foo-Bar --> Baz : x` with a dotted arrow

Probe `09/r02-hyphen-dotted.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Foo-Bar --> Baz : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r02-hyphen-dotted.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt r02-hyphen-dotted.puml` (file argument; wrote `r02-hyphen-dotted.utxt`) | **200** | `Error line 2 in file: r02-hyphen-dotted.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r02-hyphen-dotted.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r02-hyphen-dotted.puml` (stdout: a PNG, 26412 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T12. `Alice -> Foo-Bar : x` -- a hyphen on the target side

Probe `09/r29-hyphen-rhs.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Foo-Bar : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r29-hyphen-rhs.puml` | **0** | (empty) |
| `plantuml -tutxt r29-hyphen-rhs.puml` (file argument; wrote `r29-hyphen-rhs.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r29-hyphen-rhs.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r29-hyphen-rhs.puml` (stdout: a PNG, 1309 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───────────┐
│Alice│  │Foo-Bar : x│
├─────┤--├───────────┤
└─────┘  └───────────┘
```

### T13. Declared quoted, then used bare

Probe `09/p04-quoted-then-bare.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
participant "Foo-Bar"
Foo-Bar -> Baz : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p04-quoted-then-bare.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p04-quoted-then-bare.puml` (file argument; wrote `p04-quoted-then-bare.utxt`) | **200** | `Error line 3 in file: p04-quoted-then-bare.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p04-quoted-then-bare.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p04-quoted-then-bare.puml` (stdout: a PNG, 27088 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     participant "Foo-Bar"
     ^^^^^^^^^^^^^
     Foo-Bar -> Baz : x
      Syntax Error? (Assumed diagram type: sequence)
```

### T14. A hyphenated message after a good one

Probe `09/p45-hyphen-first-then-ok.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
Foo-Bar -> Baz : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p45-hyphen-first-then-ok.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p45-hyphen-first-then-ok.puml` (file argument; wrote `p45-hyphen-first-then-ok.utxt`) | **200** | `Error line 3 in file: p45-hyphen-first-then-ok.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p45-hyphen-first-then-ok.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p45-hyphen-first-then-ok.puml` (stdout: a PNG, 27344 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi
     ^^^^^^^^^^^^^
     Foo-Bar -> Baz : x
      Syntax Error? (Assumed diagram type: sequence)
```

### T15. `participant Foo-Bar` in a four-line source

Probe `09/s03-hyphen-decl-4lines.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
participant Foo-Bar
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s03-hyphen-decl-4lines.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt s03-hyphen-decl-4lines.puml` (file argument; wrote `s03-hyphen-decl-4lines.utxt`) | **200** | `Error line 2 in file: s03-hyphen-decl-4lines.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax s03-hyphen-decl-4lines.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < s03-hyphen-decl-4lines.puml` (stdout: a PNG, 26564 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T16. An empty diagram

Probe `09/p13-empty.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p13-empty.puml` | **0** | (empty) |
| `plantuml -tutxt p13-empty.puml` (file argument; wrote `p13-empty.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p13-empty.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p13-empty.puml` (stdout: a PNG, 8951 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 7 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
(nothing)
```

### T17. A diagram holding only a comment

Probe `09/p14-comment-only.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
' just a comment
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p14-comment-only.puml` | **0** | (empty) |
| `plantuml -tutxt p14-comment-only.puml` (file argument; wrote `p14-comment-only.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p14-comment-only.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p14-comment-only.puml` (stdout: a PNG, 8973 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 7 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
(nothing)
```

### T18. A diagram holding only blank-looking lines

Probe `09/p49-whitespace-only.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
   
	
@enduml
```

The same bytes through `cat -A` (tab is `^I`, CR is `^M`):

```
@startuml$
   $
^I$
@enduml$
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p49-whitespace-only.puml` | **200** | `ERROR` / `1` / `Empty description (Assumed diagram type: sequence)` |
| `plantuml -tutxt p49-whitespace-only.puml` (file argument; wrote `p49-whitespace-only.utxt`) | **200** | `Error line 2 in file: p49-whitespace-only.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p49-whitespace-only.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p49-whitespace-only.puml` (stdout: a PNG, 25442 bytes) | **200** | `ERROR` / `1` / `Empty description (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

      Empty description (Assumed diagram type: sequence)
```

### T19. A body with no `@startuml` at all

Probe `09/p15-no-frame.puml`, oracle 1.2026.3 / 208af3a.

```
Alice -> Bob : hi
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p15-no-frame.puml` | **0** | (empty) |
| `plantuml -tutxt p15-no-frame.puml` (file argument; wrote no `.utxt`) | **100** | `Warning: no image in p15-no-frame.puml` / `No diagram found` |
| `plantuml --check-syntax p15-no-frame.puml` | **100** | `No diagram found` |
| `plantuml --check-syntax -pipe < p15-no-frame.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T20. `@startuml` never closed

Probe `09/p16-unclosed.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p16-unclosed.puml` | **0** | (empty) |
| `plantuml -tutxt p16-unclosed.puml` (file argument; wrote no `.utxt`) | **100** | `Warning: no image in p16-unclosed.puml` / `No diagram found` |
| `plantuml --check-syntax p16-unclosed.puml` | **100** | `No diagram found` |
| `plantuml --check-syntax -pipe < p16-unclosed.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T21. Two diagrams in one source

Probe `09/p17-two-diagrams.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : one
@enduml
@startuml
Carol -> Dave : two
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p17-two-diagrams.puml` | **0** | (empty) |
| `plantuml -tutxt p17-two-diagrams.puml` (file argument; wrote `p17-two-diagrams.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p17-two-diagrams.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p17-two-diagrams.puml` (stdout: a PNG, 3232 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T22. Two diagrams, the second one broken

Probe `09/r24-second-bad.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : ok
@enduml
@startuml
this is junk
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r24-second-bad.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt r24-second-bad.puml` (file argument; wrote `r24-second-bad.utxt`) | **200** | `Error line 5 in file: r24-second-bad.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r24-second-bad.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r24-second-bad.puml` (stdout: a PNG, 27649 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      ok       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘

      [From string (line 2) ]

     @startuml

     ^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T23. `@enduml` twice

Probe `09/p09-enduml-twice.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
@enduml
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p09-enduml-twice.puml` | **0** | (empty) |
| `plantuml -tutxt p09-enduml-twice.puml` (file argument; wrote `p09-enduml-twice.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p09-enduml-twice.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p09-enduml-twice.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T24. Text after `@enduml`

Probe `09/p10-text-after-enduml.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
@enduml
this is trailing text
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p10-text-after-enduml.puml` | **0** | (empty) |
| `plantuml -tutxt p10-text-after-enduml.puml` (file argument; wrote `p10-text-after-enduml.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p10-text-after-enduml.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p10-text-after-enduml.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T25. Text before `@startuml`

Probe `09/p44-junk-before-start.puml`, oracle 1.2026.3 / 208af3a.

```
hello
@startuml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p44-junk-before-start.puml` | **0** | (empty) |
| `plantuml -tutxt p44-junk-before-start.puml` (file argument; wrote `p44-junk-before-start.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p44-junk-before-start.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p44-junk-before-start.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T26. `@StartUML` ... `@EndUML`

Probe `09/p37-startuml-caps.puml`, oracle 1.2026.3 / 208af3a.

```
@StartUML
Alice -> Bob : hi
@EndUML
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p37-startuml-caps.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p37-startuml-caps.puml` (file argument; wrote no `.utxt`) | **100** | `Warning: no image in p37-startuml-caps.puml` / `No diagram found` |
| `plantuml --check-syntax p37-startuml-caps.puml` | **100** | `No diagram found` |
| `plantuml --check-syntax -pipe < p37-startuml-caps.puml` (stdout: a PNG, 7783 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml
     ^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T27. An indented `@startuml`

Probe `09/r25-start-indented.puml`, oracle 1.2026.3 / 208af3a.

```
  @startuml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r25-start-indented.puml` | **0** | (empty) |
| `plantuml -tutxt r25-start-indented.puml` (file argument; wrote `r25-start-indented.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r25-start-indented.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r25-start-indented.puml` (stdout: a PNG, 1498 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T28. `@startuml` closed by `@endfoo`

Probe `09/r26-endfoo.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
@endfoo
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r26-endfoo.puml` | **0** | (empty) |
| `plantuml -tutxt r26-endfoo.puml` (file argument; wrote `r26-endfoo.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r26-endfoo.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r26-endfoo.puml` (stdout: a PNG, 1498 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T29. `\startuml` ... `\enduml`

Probe `09/r27-backslash-start.puml`, oracle 1.2026.3 / 208af3a.

```
\startuml
Alice -> Bob : hi
\enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r27-backslash-start.puml` | **0** | (empty) |
| `plantuml -tutxt r27-backslash-start.puml` (file argument; wrote `r27-backslash-start.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r27-backslash-start.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r27-backslash-start.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T30. `@startuml` twice before one `@enduml`

Probe `09/r20-nested-start.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
@startuml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r20-nested-start.puml` | **0** | (empty) |
| `plantuml -tutxt r20-nested-start.puml` (file argument; wrote `r20-nested-start.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r20-nested-start.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r20-nested-start.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T31. An empty input

Probe `09/s05-empty-stdin.puml`, oracle 1.2026.3 / 208af3a.

Source: the empty file (zero bytes).

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s05-empty-stdin.puml` | **50** | (empty) |
| `plantuml -tutxt s05-empty-stdin.puml` (file argument; wrote no `.utxt`) | **100** | `Warning: no image in s05-empty-stdin.puml` / `No diagram found` |
| `plantuml --check-syntax s05-empty-stdin.puml` | **100** | `No diagram found` |
| `plantuml --check-syntax -pipe < s05-empty-stdin.puml` (stdout: empty) | **50** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
(nothing)
```

### T32. `@startmindmap`

Probe `09/p20-startmindmap.puml`, oracle 1.2026.3 / 208af3a.

```
@startmindmap
* root
** child
@endmindmap
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p20-startmindmap.puml` | **0** | (empty) |
| `plantuml -tutxt p20-startmindmap.puml` (file argument; wrote `p20-startmindmap.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p20-startmindmap.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p20-startmindmap.puml` (stdout: a PNG, 1309 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
                    root [...] child
```

### T33. `@startfoo`, a type the oracle does not know

Probe `09/p43-startunknown.puml`, oracle 1.2026.3 / 208af3a.

```
@startfoo
Alice -> Bob : hi
@endfoo
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p43-startunknown.puml` | **200** | (empty) |
| `plantuml -tutxt p43-startunknown.puml` (file argument; wrote `p43-startunknown.utxt`) | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax p43-startunknown.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p43-startunknown.puml` (stdout: a PNG, 11824 bytes) | **200** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 1 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
     Diagram not supported by this release of PlantUML

     Sorry, but the following directive [...] @startfoo [...] is not recognized.

     Possible causes:
     - Typo in the directive or incorrect syntax.
     - The directive was added in a newer PlantUML release.

     Suggested actions:
     - Check the directive spelling and syntax.
     - Upgrade PlantUML to the latest version.
     - Consult the documentation: https://plantuml.com

     (License GPL)
```

### T34. A Graphviz `digraph` inside `@startuml`

Probe `09/p50-dot-in-uml.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
digraph G {
a -> b
}
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p50-dot-in-uml.puml` | **200** | `ERROR` / `4` / `This looks like a DOT diagram. Please use @startdot instead of @startuml. (Assumed diagram type: sequence)` |
| `plantuml -tutxt p50-dot-in-uml.puml` (file argument; wrote `p50-dot-in-uml.utxt`) | **200** | `Error line 5 in file: p50-dot-in-uml.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p50-dot-in-uml.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p50-dot-in-uml.puml` (stdout: a PNG, 10001 bytes) | **200** | `ERROR` / `4` / `This looks like a DOT diagram. Please use @startdot instead of @startuml. (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 5) ]

     @startuml
     digraph G {
     a -> b

     }
     ^^
     @enduml
      This looks like a DOT diagram. Please use @startdot instead of @startuml. (Assumed diagram type: sequence)
```

### T35. `Foo ..> Bar` after a message

Probe `09/p22-class-arrow.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
Foo ..> Bar
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p22-class-arrow.puml` | **0** | (empty) |
| `plantuml -tutxt p22-class-arrow.puml` (file argument; wrote `p22-class-arrow.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p22-class-arrow.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p22-class-arrow.puml` (stdout: a PNG, 3213 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───┐   ┌───┐
│Alice│  │Bob│   │Foo│
├─────┤--├───┤   ├───┤
└─────┘  └───┘   └───┘
                    |
                    |
                 ┌───┐
                 │Bar│
                 ├───┤
                 └───┘
```

### T36. `class Foo` after a message

Probe `09/p23-class-keyword.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
class Foo
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p23-class-keyword.puml` | **0** | (empty) |
| `plantuml -tutxt p23-class-keyword.puml` (file argument; wrote `p23-class-keyword.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p23-class-keyword.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p23-class-keyword.puml` (stdout: a PNG, 2350 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───┐   ┌───┐
│Alice│  │Bob│   │Foo│
├─────┤--├───┤   ├───┤
└─────┘  └───┘   └───┘
```

### T37. `Foo : bar` after a message

Probe `09/p24-colon-line.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
Foo : bar
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p24-colon-line.puml` | **0** | (empty) |
| `plantuml -tutxt p24-colon-line.puml` (file argument; wrote `p24-colon-line.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p24-colon-line.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p24-colon-line.puml` (stdout: a PNG, 2754 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
                 ┌───┐
┌─────┐  ┌───┐   │Foo│
│Alice│  │Bob│   ├───┤
├─────┤--├───┤   │bar│
└─────┘  └───┘   └───┘
```

### T38. `hide nothingatall`

Probe `09/p34-hide-unknown.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
hide nothingatall
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p34-hide-unknown.puml` | **0** | (empty) |
| `plantuml -tutxt p34-hide-unknown.puml` (file argument; wrote `p34-hide-unknown.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p34-hide-unknown.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p34-hide-unknown.puml` (stdout: a PNG, 2080 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───┐
│Alice│  │Bob│
├─────┤--├───┤
└─────┘  └───┘
```

### T39. `[*] --> Idle` after a message

Probe `09/p39-state-arrow.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
[*] --> Idle
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p39-state-arrow.puml` | **0** | (empty) |
| `plantuml -tutxt p39-state-arrow.puml` (file argument; wrote `p39-state-arrow.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p39-state-arrow.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p39-state-arrow.puml` (stdout: a PNG, 2165 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───┐   ┌─┐
│Alice│  │Bob│   │ │
├─────┤--├───┤   ├─┤
└─────┘  └───┘   └─┘
                   |
                   |
                ┌────┐
                │Idle│
                ├────┤
                └────┘
```

### T40. An arrow decorated with an unknown colour

Probe `09/p48-arrow-color-junk.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -[#nosuchcolour]> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p48-arrow-color-junk.puml` | **0** | (empty) |
| `plantuml -tutxt p48-arrow-color-junk.puml` (file argument; wrote `p48-arrow-color-junk.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p48-arrow-color-junk.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p48-arrow-color-junk.puml` (stdout: a PNG, 1990 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───┐
│Alice│  │Bob│
├─────┤--├───┤
└─────┘  └───┘
```

### T41. `Alice - Bob : x`, a headless one-dash arrow

Probe `09/u03-single-dash-arrow.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : ok
Alice - Bob : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u03-single-dash-arrow.puml` | **0** | (empty) |
| `plantuml -tutxt u03-single-dash-arrow.puml` (file argument; wrote `u03-single-dash-arrow.utxt`) | **0** | (empty) |
| `plantuml --check-syntax u03-single-dash-arrow.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < u03-single-dash-arrow.puml` (stdout: a PNG, 2365 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───┐
│Alice│  │Bob│
├─────┤  ├───┤
└─────┘  └───┘
```

### T42. `Alice -- Bob : x`, a headless two-dash arrow

Probe `09/u08-dash-dash-arrow.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : ok
Alice -- Bob : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u08-dash-dash-arrow.puml` | **0** | (empty) |
| `plantuml -tutxt u08-dash-dash-arrow.puml` (file argument; wrote `u08-dash-dash-arrow.utxt`) | **0** | (empty) |
| `plantuml --check-syntax u08-dash-dash-arrow.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < u08-dash-dash-arrow.puml` (stdout: a PNG, 2366 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
┌─────┐  ┌───┐
│Alice│  │Bob│
├─────┤  ├───┤
└─────┘  └───┘
```

### T43. Only a `skinparam`

Probe `09/r14-skinparam-only.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
skinparam ArrowColor red
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r14-skinparam-only.puml` | **0** | (empty) |
| `plantuml -tutxt r14-skinparam-only.puml` (file argument; wrote `r14-skinparam-only.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r14-skinparam-only.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r14-skinparam-only.puml` (stdout: a PNG, 214 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
(nothing)
```

### T44. Only a `title`

Probe `09/r15-title-only.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
title Hello
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r15-title-only.puml` | **0** | (empty) |
| `plantuml -tutxt r15-title-only.puml` (file argument; wrote `r15-title-only.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r15-title-only.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r15-title-only.puml` (stdout: a PNG, 669 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
(nothing)
```

### T45. Only `end`

Probe `09/s02-end-3lines.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
end
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s02-end-3lines.puml` | **0** | (empty) |
| `plantuml -tutxt s02-end-3lines.puml` (file argument; wrote `s02-end-3lines.utxt`) | **0** | (empty) |
| `plantuml --check-syntax s02-end-3lines.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < s02-end-3lines.puml` (stdout: a PNG, 630 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
(nothing)
```

### T46. `Foo` alone on a line

Probe `09/p05-bare-word.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
Foo
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p05-bare-word.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p05-bare-word.puml` (file argument; wrote `p05-bare-word.utxt`) | **200** | `Error line 3 in file: p05-bare-word.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p05-bare-word.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p05-bare-word.puml` (stdout: a PNG, 26843 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi

     Foo
      Syntax Error? (Assumed diagram type: sequence)
```

### T47. `Foo Bar` alone on a line

Probe `09/p06-two-words.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
Foo Bar
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p06-two-words.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p06-two-words.puml` (file argument; wrote `p06-two-words.utxt`) | **200** | `Error line 3 in file: p06-two-words.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p06-two-words.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p06-two-words.puml` (stdout: a PNG, 34382 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi
     ^^
     Foo Bar
      Syntax Error? (Assumed diagram type: sequence)
```

### T48. A line of prose

Probe `09/p07-prose.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
this is just some prose
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p07-prose.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p07-prose.puml` (file argument; wrote `p07-prose.utxt`) | **200** | `Error line 3 in file: p07-prose.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p07-prose.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p07-prose.puml` (stdout: a PNG, 35030 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 13 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml
     Alice -> Bob : hi
     ^^^^^^^^^^^^^^^^^^
     this is just some prose
      Syntax Error? (Assumed diagram type: sequence)
```

### T49. A line starting with `-`

Probe `09/p08-leading-dash.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
- item
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p08-leading-dash.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p08-leading-dash.puml` (file argument; wrote `p08-leading-dash.utxt`) | **200** | `Error line 3 in file: p08-leading-dash.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p08-leading-dash.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p08-leading-dash.puml` (stdout: a PNG, 34284 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 13 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml
     Alice -> Bob : hi
     ^
     - item
      Syntax Error? (Assumed diagram type: sequence)
```

### T50. A bad line between two good ones

Probe `09/p21-junk-middle.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : one
this is junk
Bob -> Alice : two
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p21-junk-middle.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p21-junk-middle.puml` (file argument; wrote `p21-junk-middle.utxt`) | **200** | `Error line 3 in file: p21-junk-middle.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p21-junk-middle.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p21-junk-middle.puml` (stdout: a PNG, 8377 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml
     Alice -> Bob : one
     ^^^^^^^
     this is junk
      Syntax Error? (Assumed diagram type: sequence)
```

### T51. Two bad lines in a row

Probe `09/r17-two-errors.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
first junk
second junk
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r17-two-errors.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt r17-two-errors.puml` (file argument; wrote `r17-two-errors.utxt`) | **200** | `Error line 3 in file: r17-two-errors.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r17-two-errors.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r17-two-errors.puml` (stdout: a PNG, 8360 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml
     Alice -> Bob : hi
     ^^^^^
     first junk
      Syntax Error? (Assumed diagram type: sequence)
```

### T52. A bad line in a longer diagram

Probe `09/r16-long-error.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : one
Bob -> Alice : two
Alice -> Bob : three
this is junk
Bob -> Alice : four
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r16-long-error.puml` | **200** | `ERROR` / `4` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt r16-long-error.puml` (file argument; wrote `r16-long-error.utxt`) | **200** | `Error line 5 in file: r16-long-error.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r16-long-error.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r16-long-error.puml` (stdout: a PNG, 9018 bytes) | **200** | `ERROR` / `4` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 5) ]

     @startuml
     Alice -> Bob : one
     Bob -> Alice : two

     Alice -> Bob : three
     ^^^^^^^
     this is junk
      Syntax Error? (Assumed diagram type: sequence)
```

### T53. `Foo` as the only body line

Probe `09/p29-empty-body-junk.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Foo
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p29-empty-body-junk.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p29-empty-body-junk.puml` (file argument; wrote `p29-empty-body-junk.utxt`) | **200** | `Error line 2 in file: p29-empty-body-junk.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p29-empty-body-junk.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p29-empty-body-junk.puml` (stdout: a PNG, 25830 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

      Syntax Error? (Assumed diagram type: sequence)
```

### T54. A bad first body line

Probe `09/p46-only-junk-first.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Foo
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p46-only-junk-first.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p46-only-junk-first.puml` (file argument; wrote `p46-only-junk-first.utxt`) | **200** | `Error line 2 in file: p46-only-junk-first.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p46-only-junk-first.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p46-only-junk-first.puml` (stdout: a PNG, 25849 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

      Syntax Error? (Assumed diagram type: sequence)
```

### T55. Unicode names and labels

Probe `09/p11-unicode.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Ålice -> Bøb : héllo
日本 -> 中国 : 你好
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p11-unicode.puml` | **0** | (empty) |
| `plantuml -tutxt p11-unicode.puml` (file argument; wrote `p11-unicode.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p11-unicode.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p11-unicode.puml` (stdout: a PNG, 2733 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐          ┌────┐           ┌────┐
     │Ålice│          │Bøb│          │日本│           │中国│
     └──┬──┘          └─┬─┘          └──┬─┘           └──┬─┘
        │    héllo      │               │                │
        │──────────────>│               │                │
        │               │               │                │
        │               │               │     你好       │
        │               │               │───────────────>│
     ┌──┴──┐          ┌─┴─┐          ┌──┴─┐           ┌──┴─┐
     │Ålice│          │Bøb│          │日本│           │中国│
     └─────┘          └───┘          └────┘           └────┘
```

### T56. Tabs as the only whitespace

Probe `09/p12-tabs.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
	Alice	->	Bob	:	hi
@enduml
```

The same bytes through `cat -A` (tab is `^I`, CR is `^M`):

```
@startuml$
^IAlice^I->^IBob^I:^Ihi$
@enduml$
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p12-tabs.puml` | **0** | (empty) |
| `plantuml -tutxt p12-tabs.puml` (file argument; wrote `p12-tabs.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p12-tabs.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p12-tabs.puml` (stdout: a PNG, 1497 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T57. CRLF line endings

Probe `09/p31-crlf.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
@enduml
```

The same bytes through `cat -A` (tab is `^I`, CR is `^M`):

```
@startuml^M$
Alice -> Bob : hi^M$
@enduml^M$
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p31-crlf.puml` | **0** | (empty) |
| `plantuml -tutxt p31-crlf.puml` (file argument; wrote `p31-crlf.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p31-crlf.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p31-crlf.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T58. A tab inside a quoted name

Probe `09/r30-tab-in-name.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
participant "A	B"
@enduml
```

The same bytes through `cat -A` (tab is `^I`, CR is `^M`):

```
@startuml$
participant "A^IB"$
@enduml$
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r30-tab-in-name.puml` | **0** | (empty) |
| `plantuml -tutxt r30-tab-in-name.puml` (file argument; wrote `r30-tab-in-name.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r30-tab-in-name.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r30-tab-in-name.puml` (stdout: a PNG, 735 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─┐
     │A	B
     ┌┴┐
     │A	B
     └─┘
```

### T59. `Alice ->` with no target

Probe `09/p30-missing-target.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice ->
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p30-missing-target.puml` | **0** | (empty) |
| `plantuml -tutxt p30-missing-target.puml` (file argument; wrote `p30-missing-target.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p30-missing-target.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p30-missing-target.puml` (stdout: a PNG, 936 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐
     │Alice│
     └──┬──┘
        │
        │──────>
     ┌──┴──┐
     │Alice│
     └─────┘
```

### T60. `-> Bob : x`, a message from the left edge

Probe `09/r21-found-left.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
-> Bob : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r21-found-left.puml` | **0** | (empty) |
| `plantuml -tutxt r21-found-left.puml` (file argument; wrote `r21-found-left.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r21-found-left.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r21-found-left.puml` (stdout: a PNG, 1051 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌───┐
     │Bob│
     └─┬─┘
   x   │
 ─────>│
     ┌─┴─┐
     │Bob│
     └───┘
```

### T61. `and` as a `par` separator

Probe `09/p18-par-and.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
par
Alice -> Bob : a
and
Alice -> Carol : b
end
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p18-par-and.puml` | **200** | `ERROR` / `3` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p18-par-and.puml` (file argument; wrote `p18-par-and.utxt`) | **200** | `Error line 4 in file: p18-par-and.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p18-par-and.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p18-par-and.puml` (stdout: a PNG, 8291 bytes) | **200** | `ERROR` / `3` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     par
     Alice -> Bob : a

      Syntax Error? (Assumed diagram type: sequence)
```

### T62. `participant "Foo" as "Bar"`

Probe `09/p19-both-quoted.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
participant "Foo" as "Bar"
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p19-both-quoted.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p19-both-quoted.puml` (file argument; wrote `p19-both-quoted.utxt`) | **200** | `Error line 2 in file: p19-both-quoted.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p19-both-quoted.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p19-both-quoted.puml` (stdout: a PNG, 26728 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T63. `end` with no open group

Probe `09/p25-end-no-group.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
end
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p25-end-no-group.puml` | **200** | `ERROR` / `2` / `Cannot create group (Assumed diagram type: sequence)` |
| `plantuml -tutxt p25-end-no-group.puml` (file argument; wrote `p25-end-no-group.utxt`) | **200** | `Error line 3 in file: p25-end-no-group.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p25-end-no-group.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p25-end-no-group.puml` (stdout: a PNG, 26845 bytes) | **200** | `ERROR` / `2` / `Cannot create group (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi

     end
      Cannot create group (Assumed diagram type: sequence)
```

### T64. `else` with no open group

Probe `09/p26-else-no-group.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
else
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p26-else-no-group.puml` | **200** | `ERROR` / `2` / `Cannot create group (Assumed diagram type: sequence)` |
| `plantuml -tutxt p26-else-no-group.puml` (file argument; wrote `p26-else-no-group.utxt`) | **200** | `Error line 3 in file: p26-else-no-group.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p26-else-no-group.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p26-else-no-group.puml` (stdout: a PNG, 26838 bytes) | **200** | `ERROR` / `2` / `Cannot create group (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi

     else
      Cannot create group (Assumed diagram type: sequence)
```

### T65. `return` as the only body line

Probe `09/r06-return-first.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
return x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r06-return-first.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt r06-return-first.puml` (file argument; wrote `r06-return-first.utxt`) | **200** | `Error line 2 in file: r06-return-first.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r06-return-first.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r06-return-first.puml` (stdout: a PNG, 26052 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T66. `return` as the first of two body lines

Probe `09/s01-return-first-4lines.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
return x
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s01-return-first-4lines.puml` | **200** | `ERROR` / `1` / `Nowhere to return to. (Assumed diagram type: sequence)` |
| `plantuml -tutxt s01-return-first-4lines.puml` (file argument; wrote `s01-return-first-4lines.utxt`) | **200** | `Error line 2 in file: s01-return-first-4lines.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax s01-return-first-4lines.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < s01-return-first-4lines.puml` (stdout: a PNG, 26126 bytes) | **200** | `ERROR` / `1` / `Nowhere to return to. (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^
      Nowhere to return to. (Assumed diagram type: sequence)
```

### T67. `return` after a message, with nothing activated

Probe `09/p28-return-no-activation.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
return done
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p28-return-no-activation.puml` | **0** | (empty) |
| `plantuml -tutxt p28-return-no-activation.puml` (file argument; wrote `p28-return-no-activation.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p28-return-no-activation.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p28-return-no-activation.puml` (stdout: a PNG, 1833 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi       │
        │──────────────>│
        │               │
        │     done      │
        │<─ ─ ─ ─ ─ ─ ─ │
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T68. `deactivate` of a participant never activated

Probe `09/p27-deactivate-unactivated.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
deactivate Bob
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p27-deactivate-unactivated.puml` | **0** | (empty) |
| `plantuml -tutxt p27-deactivate-unactivated.puml` (file argument; wrote `p27-deactivate-unactivated.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p27-deactivate-unactivated.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p27-deactivate-unactivated.puml` (stdout: a PNG, 1509 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T69. `deactivate` before any message

Probe `09/u01-deactivate-before-any.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
deactivate Bob
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u01-deactivate-before-any.puml` | **200** | `ERROR` / `1` / `You cannot deactivate here (Assumed diagram type: sequence)` |
| `plantuml -tutxt u01-deactivate-before-any.puml` (file argument; wrote `u01-deactivate-before-any.utxt`) | **200** | `Error line 2 in file: u01-deactivate-before-any.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax u01-deactivate-before-any.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < u01-deactivate-before-any.puml` (stdout: a PNG, 26719 bytes) | **200** | `ERROR` / `1` / `You cannot deactivate here (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^
      You cannot deactivate here (Assumed diagram type: sequence)
```

### T70. `deactivate` twice

Probe `09/p42-deactivate-twice.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
activate Bob
deactivate Bob
deactivate Bob
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p42-deactivate-twice.puml` | **0** | (empty) |
| `plantuml -tutxt p42-deactivate-twice.puml` (file argument; wrote `p42-deactivate-twice.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p42-deactivate-twice.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p42-deactivate-twice.puml` (stdout: a PNG, 1581 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │     hi       ┌┴┐
        │────────────> │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              │ │
        │              └┬┘
        │               │
        │               │
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T71. `activate` twice

Probe `09/r19-activate-twice.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
activate Bob
activate Bob
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r19-activate-twice.puml` | **0** | (empty) |
| `plantuml -tutxt r19-activate-twice.puml` (file argument; wrote `r19-activate-twice.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r19-activate-twice.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r19-activate-twice.puml` (stdout: a PNG, 1524 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi      ┌┌┴┐
        │──────────────>│ │
     ┌──┴──┐          ┌││ │
     │Alice│          │││ │
     └─────┘          └││ │
                       └└┬┘
```

### T72. `destroy` twice

Probe `09/u05-destroy-twice.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
destroy Bob
destroy Bob
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u05-destroy-twice.puml` | **0** | (empty) |
| `plantuml -tutxt u05-destroy-twice.puml` (file argument; wrote `u05-destroy-twice.utxt`) | **0** | (empty) |
| `plantuml --check-syntax u05-destroy-twice.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < u05-destroy-twice.puml` (stdout: a PNG, 1673 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌\─/┐
     │Alice│          │BXb│
     └──┬──┘          └/┬\┘
        │      hi       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T73. A bare `deactivate` with nothing active

Probe `09/r05-deactivate-short.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
deactivate
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r05-deactivate-short.puml` | **200** | `ERROR` / `2` / `Nothing to deactivate. (Assumed diagram type: sequence)` |
| `plantuml -tutxt r05-deactivate-short.puml` (file argument; wrote `r05-deactivate-short.utxt`) | **200** | `Error line 3 in file: r05-deactivate-short.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r05-deactivate-short.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r05-deactivate-short.puml` (stdout: a PNG, 27352 bytes) | **200** | `ERROR` / `2` / `Nothing to deactivate. (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi
     ^^^^^
     deactivate
      Nothing to deactivate. (Assumed diagram type: sequence)
```

### T74. `activate` right after `...`

Probe `09/r04-activate-after-delay.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
...
activate Bob
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r04-activate-after-delay.puml` | **200** | `ERROR` / `3` / `You cannot Activate/Deactivate just after a ... (Assumed diagram type: sequence)` |
| `plantuml -tutxt r04-activate-after-delay.puml` (file argument; wrote `r04-activate-after-delay.utxt`) | **200** | `Error line 4 in file: r04-activate-after-delay.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r04-activate-after-delay.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r04-activate-after-delay.puml` (stdout: a PNG, 9005 bytes) | **200** | `ERROR` / `3` / `You cannot Activate/Deactivate just after a ... (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     Alice -> Bob : hi
     ...

     ^^^^^^^
      You cannot Activate/Deactivate just after a ... (Assumed diagram type: sequence)
```

### T75. `create Carol`, then a message to someone else

Probe `09/r03-create-then-other.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
create Carol
Alice -> Bob : not carol
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r03-create-then-other.puml` | **200** | `ERROR` / `3` / `After create command, you have to send a message to "Carol" (Assumed diagram type: sequence)` |
| `plantuml -tutxt r03-create-then-other.puml` (file argument; wrote `r03-create-then-other.utxt`) | **200** | `Error line 4 in file: r03-create-then-other.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r03-create-then-other.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r03-create-then-other.puml` (stdout: a PNG, 9395 bytes) | **200** | `ERROR` / `3` / `After create command, you have to send a message to "Carol" (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     Alice -> Bob : hi
     create Carol

     ^^^^^^^^^^^^^^^^^^^
      After create command, you have to send a message to "Carol" (Assumed diagram type: sequence)
```

### T76. `end box` with no box

Probe `09/r07-endbox-alone.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
end box
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r07-endbox-alone.puml` | **200** | `ERROR` / `2` / `Missing starting box (Assumed diagram type: sequence)` |
| `plantuml -tutxt r07-endbox-alone.puml` (file argument; wrote `r07-endbox-alone.utxt`) | **200** | `Error line 3 in file: r07-endbox-alone.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r07-endbox-alone.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r07-endbox-alone.puml` (stdout: a PNG, 27152 bytes) | **200** | `ERROR` / `2` / `Missing starting box (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi
     ^^
     end box
      Missing starting box (Assumed diagram type: sequence)
```

### T77. `end box` as the only body line

Probe `09/s04-endbox-3lines.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
end box
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s04-endbox-3lines.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt s04-endbox-3lines.puml` (file argument; wrote `s04-endbox-3lines.utxt`) | **200** | `Error line 2 in file: s04-endbox-3lines.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax s04-endbox-3lines.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < s04-endbox-3lines.puml` (stdout: a PNG, 26248 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T78. `note accross`

Probe `09/r08-note-accross.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
note accross : x
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r08-note-accross.puml` | **200** | `ERROR` / `2` / `Use 'across' instead of 'accross' (Assumed diagram type: sequence)` |
| `plantuml -tutxt r08-note-accross.puml` (file argument; wrote `r08-note-accross.utxt`) | **200** | `Error line 3 in file: r08-note-accross.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r08-note-accross.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r08-note-accross.puml` (stdout: a PNG, 27517 bytes) | **200** | `ERROR` / `2` / `Use 'across' instead of 'accross' (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi
     ^^^^^^^^^^^
     note accross : x
      Use 'across' instead of 'accross' (Assumed diagram type: sequence)
```

### T79. `activate Bob #notacolour`

Probe `09/p47-activate-colour-junk.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
activate Bob #notacolour
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p47-activate-colour-junk.puml` | **200** | `ERROR` / `2` / `No such color (Assumed diagram type: sequence)` |
| `plantuml -tutxt p47-activate-colour-junk.puml` (file argument; wrote `p47-activate-colour-junk.utxt`) | **200** | `Error line 3 in file: p47-activate-colour-junk.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p47-activate-colour-junk.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p47-activate-colour-junk.puml` (stdout: a PNG, 27581 bytes) | **200** | `ERROR` / `2` / `No such color (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     Alice -> Bob : hi
     ^^^^^^^^^^^^^^^^^^^
     activate Bob #notacolour
      No such color (Assumed diagram type: sequence)
```

### T80. `participant Alice #nosuchcolour`

Probe `09/r23-colour-junk-decl.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
participant Alice #nosuchcolour
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r23-colour-junk-decl.puml` | **200** | `ERROR` / `1` / `No such color (Assumed diagram type: sequence)` |
| `plantuml -tutxt r23-colour-junk-decl.puml` (file argument; wrote `r23-colour-junk-decl.utxt`) | **200** | `Error line 2 in file: r23-colour-junk-decl.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r23-colour-junk-decl.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r23-colour-junk-decl.puml` (stdout: a PNG, 26993 bytes) | **200** | `ERROR` / `1` / `No such color (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^^^^^^^^^^
      No such color (Assumed diagram type: sequence)
```

### T81. `autonumber abc`

Probe `09/p35-autonumber-junk.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
autonumber abc
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p35-autonumber-junk.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p35-autonumber-junk.puml` (file argument; wrote `p35-autonumber-junk.utxt`) | **200** | `Error line 2 in file: p35-autonumber-junk.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p35-autonumber-junk.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p35-autonumber-junk.puml` (stdout: a PNG, 26355 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T82. `autonumber 1 1 "0.0.0"`

Probe `09/r18-autonumber-badformat.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
autonumber 1 1 "0.0.0"
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r18-autonumber-badformat.puml` | **200** | `ERROR` / `1` / `Error in pattern : 0.0.0 (Assumed diagram type: sequence)` |
| `plantuml -tutxt r18-autonumber-badformat.puml` (file argument; wrote `r18-autonumber-badformat.utxt`) | **200** | `Error line 2 in file: r18-autonumber-badformat.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r18-autonumber-badformat.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r18-autonumber-badformat.puml` (stdout: a PNG, 26605 bytes) | **200** | `ERROR` / `1` / `Error in pattern : 0.0.0 (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^
      Error in pattern : 0.0.0 (Assumed diagram type: sequence)
```

### T83. `autonumber resume "0.0.0"`

Probe `09/u06-autonumber-resume-badformat.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
autonumber
Alice -> Bob : hi
autonumber stop
autonumber resume "0.0.0"
Alice -> Bob : again
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u06-autonumber-resume-badformat.puml` | **200** | `ERROR` / `4` / `Error in pattern : 0.0.0 (Assumed diagram type: sequence)` |
| `plantuml -tutxt u06-autonumber-resume-badformat.puml` (file argument; wrote `u06-autonumber-resume-badformat.utxt`) | **200** | `Error line 5 in file: u06-autonumber-resume-badformat.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax u06-autonumber-resume-badformat.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < u06-autonumber-resume-badformat.puml` (stdout: a PNG, 8933 bytes) | **200** | `ERROR` / `4` / `Error in pattern : 0.0.0 (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 5) ]

     @startuml
     autonumber
     Alice -> Bob : hi

     autonumber stop
     ^^^^^^^^^^^^^^^^^^^^
     autonumber resume "0.0.0"
      Error in pattern : 0.0.0 (Assumed diagram type: sequence)
```

### T84. `autonumber 1 99999999999` -- a Java exception

Probe `09/s06-autonumber-overflow.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
autonumber 1 99999999999
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s06-autonumber-overflow.puml` | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (17 lines of stack trace)` / `ERROR` / `1` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3) java.lang.NumberFormatException: For input string: "99999999999" (Assumed diagram type: sequence)` |
| `plantuml -tutxt s06-autonumber-overflow.puml` (file argument; wrote `s06-autonumber-overflow.utxt`) | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (22 lines of stack trace)` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3)` / `Error line 2 in file: s06-autonumber-overflow.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax s06-autonumber-overflow.puml` | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (21 lines of stack trace)` / `	at java.base/java.lang.Thread.run(Thread.java:1583)` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3)` / `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < s06-autonumber-overflow.puml` (stdout: a PNG, 32967 bytes) | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (17 lines of stack trace)` / `ERROR` / `1` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3) java.lang.NumberFormatException: For input string: "99999999999" (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^^^
      You should send a mail to plantuml@gmail.com with this log (V1.2026.3) java.lang.NumberFormatException: For input string: "99999999999" (Assumed diagram type: sequence)
```

### T85. `||99999999999||` -- a Java exception

Probe `09/s07-gap-overflow.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
||99999999999||
Bob -> Alice : back
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s07-gap-overflow.puml` | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (17 lines of stack trace)` / `ERROR` / `2` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3) java.lang.NumberFormatException: For input string: "99999999999" (Assumed diagram type: sequence)` |
| `plantuml -tutxt s07-gap-overflow.puml` (file argument; wrote `s07-gap-overflow.utxt`) | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (22 lines of stack trace)` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3)` / `Error line 3 in file: s07-gap-overflow.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax s07-gap-overflow.puml` | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (21 lines of stack trace)` / `	at java.base/java.lang.Thread.run(Thread.java:1583)` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3)` / `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < s07-gap-overflow.puml` (stdout: a PNG, 11789 bytes) | **200** | `Error java.lang.NumberFormatException: For input string: "99999999999"` / `java.lang.NumberFormatException: For input string: "99999999999"` / `... (17 lines of stack trace)` / `ERROR` / `2` / `You should send a mail to plantuml@gmail.com with this log (V1.2026.3) java.lang.NumberFormatException: For input string: "99999999999" (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml
     Alice -> Bob : hi
     ^^^^^^^^^^
     ||99999999999||
      You should send a mail to plantuml@gmail.com with this log (V1.2026.3) java.lang.NumberFormatException: For input string: "99999999999" (Assumed diagram type: sequence)
```

### T86. `participant Alice order abc`

Probe `09/p36-order-junk.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
participant Alice order abc
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p36-order-junk.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p36-order-junk.puml` (file argument; wrote `p36-order-junk.utxt`) | **200** | `Error line 2 in file: p36-order-junk.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p36-order-junk.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p36-order-junk.puml` (stdout: a PNG, 26912 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T87. `destroy` of a participant never mentioned

Probe `09/p38-destroy-unknown.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
destroy Nobody
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p38-destroy-unknown.puml` | **0** | (empty) |
| `plantuml -tutxt p38-destroy-unknown.puml` (file argument; wrote `p38-destroy-unknown.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p38-destroy-unknown.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p38-destroy-unknown.puml` (stdout: a PNG, 2158 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐          ┌──\─/─┐
     │Alice│          │Bob│          │NobXdy│
     └──┬──┘          └─┬─┘          └──/┬\─┘
        │      hi       │                │
        │──────────────>│                │
     ┌──┴──┐          ┌─┴─┐          ┌───┴──┐
     │Alice│          │Bob│          │Nobody│
     └─────┘          └───┘          └──────┘
```

### T88. An `alt` never closed

Probe `09/p40-unclosed-group.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
alt yes
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p40-unclosed-group.puml` | **0** | (empty) |
| `plantuml -tutxt p40-unclosed-group.puml` (file argument; wrote `p40-unclosed-group.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p40-unclosed-group.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p40-unclosed-group.puml` (stdout: a PNG, 1540 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
                    ┌─────┐          ┌───┐
                    │Alice│          │Bob│
                    └──┬──┘          └─┬─┘
                       │               │
                       │               │
                       │               │
                       │               │
                       │      hi       │
                       │──────────────>│
                    ┌──┴──┐          ┌─┴─┐
                    │Alice│          │Bob│
                    └─────┘          └───┘
```

### T89. A multi-line note never closed

Probe `09/p41-unclosed-note.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
note over Alice
never closed
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p41-unclosed-note.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt p41-unclosed-note.puml` (file argument; wrote `p41-unclosed-note.utxt`) | **200** | `Error line 3 in file: p41-unclosed-note.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax p41-unclosed-note.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < p41-unclosed-note.puml` (stdout: a PNG, 8409 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml
     Alice -> Bob : hi
     ^^^^^^^^^^
     note over Alice
      Syntax Error? (Assumed diagram type: sequence)
```

### T90. An empty `legend` block

Probe `09/r10-legend-empty.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
legend
end legend
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r10-legend-empty.puml` | **200** | `ERROR` / `3` / `No legend defined (Assumed diagram type: sequence)` |
| `plantuml -tutxt r10-legend-empty.puml` (file argument; wrote `r10-legend-empty.utxt`) | **200** | `Error line 4 in file: r10-legend-empty.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r10-legend-empty.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r10-legend-empty.puml` (stdout: a PNG, 8522 bytes) | **200** | `ERROR` / `3` / `No legend defined (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     Alice -> Bob : hi
     legend

     ^^^^^
      No legend defined (Assumed diagram type: sequence)
```

### T91. An empty `title` block

Probe `09/r11-title-empty.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
title
end title
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r11-title-empty.puml` | **200** | `ERROR` / `3` / `No title defined (Assumed diagram type: sequence)` |
| `plantuml -tutxt r11-title-empty.puml` (file argument; wrote `r11-title-empty.utxt`) | **200** | `Error line 4 in file: r11-title-empty.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r11-title-empty.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r11-title-empty.puml` (stdout: a PNG, 8209 bytes) | **200** | `ERROR` / `3` / `No title defined (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     Alice -> Bob : hi
     title

     ^^^^
      No title defined (Assumed diagram type: sequence)
```

### T92. An empty `caption` block

Probe `09/u04-caption-empty.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
caption
end caption
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u04-caption-empty.puml` | **200** | `ERROR` / `3` / `No caption defined (Assumed diagram type: sequence)` |
| `plantuml -tutxt u04-caption-empty.puml` (file argument; wrote `u04-caption-empty.utxt`) | **200** | `Error line 4 in file: u04-caption-empty.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax u04-caption-empty.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < u04-caption-empty.puml` (stdout: a PNG, 8575 bytes) | **200** | `ERROR` / `3` / `No caption defined (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     Alice -> Bob : hi
     caption

     ^^^^^^
      No caption defined (Assumed diagram type: sequence)
```

### T93. An empty `header` block

Probe `09/r13-header-empty.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
header
end header
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r13-header-empty.puml` | **200** | `ERROR` / `3` / `Empty header (Assumed diagram type: sequence)` |
| `plantuml -tutxt r13-header-empty.puml` (file argument; wrote `r13-header-empty.utxt`) | **200** | `Error line 4 in file: r13-header-empty.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r13-header-empty.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r13-header-empty.puml` (stdout: a PNG, 8255 bytes) | **200** | `ERROR` / `3` / `Empty header (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     Alice -> Bob : hi
     header

     ^^^^^
      Empty header (Assumed diagram type: sequence)
```

### T94. An empty `footer` block

Probe `09/r28-footer-empty.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
footer
end footer
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r28-footer-empty.puml` | **200** | `ERROR` / `3` / `Empty footer (Assumed diagram type: sequence)` |
| `plantuml -tutxt r28-footer-empty.puml` (file argument; wrote `r28-footer-empty.utxt`) | **200** | `Error line 4 in file: r28-footer-empty.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r28-footer-empty.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r28-footer-empty.puml` (stdout: a PNG, 8326 bytes) | **200** | `ERROR` / `3` / `Empty footer (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 4) ]

     @startuml
     Alice -> Bob : hi
     footer

     ^^^^^
      Empty footer (Assumed diagram type: sequence)
```

### T95. `scale 0`

Probe `09/r12-scale-zero.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
scale 0
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r12-scale-zero.puml` | **200** | `ERROR` / `1` / `Scale cannot be zero (Assumed diagram type: sequence)` |
| `plantuml -tutxt r12-scale-zero.puml` (file argument; wrote `r12-scale-zero.utxt`) | **200** | `Error line 2 in file: r12-scale-zero.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r12-scale-zero.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r12-scale-zero.puml` (stdout: a PNG, 26101 bytes) | **200** | `ERROR` / `1` / `Scale cannot be zero (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^
      Scale cannot be zero (Assumed diagram type: sequence)
```

### T96. `skin nosuchskin`

Probe `09/u07-skin-missing.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
skin nosuchskin
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u07-skin-missing.puml` | **200** | `ERROR` / `1` / `Cannot find style nosuchskin (Assumed diagram type: sequence)` |
| `plantuml -tutxt u07-skin-missing.puml` (file argument; wrote `u07-skin-missing.utxt`) | **200** | `Error line 2 in file: u07-skin-missing.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax u07-skin-missing.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < u07-skin-missing.puml` (stdout: a PNG, 26423 bytes) | **200** | `ERROR` / `1` / `Cannot find style nosuchskin (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^
      Cannot find style nosuchskin (Assumed diagram type: sequence)
```

### T97. `!pragma graphviz_dot jdot` as the first body line

Probe `09/r09-pragma-graphviz.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!pragma graphviz_dot jdot
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r09-pragma-graphviz.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt r09-pragma-graphviz.puml` (file argument; wrote `r09-pragma-graphviz.utxt`) | **200** | `Error line 3 in file: r09-pragma-graphviz.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax r09-pragma-graphviz.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < r09-pragma-graphviz.puml` (stdout: a PNG, 26664 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     ^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T98. `!pragma graphviz_dot jdot` between two messages

Probe `09/u02-pragma-graphviz-midway.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : one
!pragma graphviz_dot jdot
Bob -> Alice : two
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < u02-pragma-graphviz-midway.puml` | **200** | `ERROR` / `2` / `This directive has been renamed to '!pragma layout smetana'. Please update your diagram. (Assumed diagram type: sequence)` |
| `plantuml -tutxt u02-pragma-graphviz-midway.puml` (file argument; wrote `u02-pragma-graphviz-midway.utxt`) | **200** | `Error line 3 in file: u02-pragma-graphviz-midway.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax u02-pragma-graphviz-midway.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < u02-pragma-graphviz-midway.puml` (stdout: a PNG, 10571 bytes) | **200** | `ERROR` / `2` / `This directive has been renamed to '!pragma layout smetana'. Please update your diagram. (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 3 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml
     Alice -> Bob : one
     ^^^^^^^^^^^^^^^^^^^^
     !pragma graphviz_dot jdot
      This directive has been renamed to '!pragma layout smetana'. Please update your diagram. (Assumed diagram type: sequence)
```

### T99. A note, through the ASCII backend

Probe `09/p32-note-ascii.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
note over Alice : n
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p32-note-ascii.puml` | **0** | (empty) |
| `plantuml -tutxt p32-note-ascii.puml` (file argument; wrote `p32-note-ascii.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p32-note-ascii.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p32-note-ascii.puml` (stdout: a PNG, 1767 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi       │
        │──────────────>│
        │               │
      ╔═╧═╗             │
      ║n ░║             │
     ┌╚═══╝┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T100. Divider, delay, gap and `ref`, through the ASCII backend

Probe `09/r22-ascii-undrawables.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
== divider ==
...
|||
ref over Alice : r
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < r22-ascii-undrawables.puml` | **0** | (empty) |
| `plantuml -tutxt r22-ascii-undrawables.puml` (file argument; wrote `r22-ascii-undrawables.utxt`) | **0** | (empty) |
| `plantuml --check-syntax r22-ascii-undrawables.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < r22-ascii-undrawables.puml` (stdout: a PNG, 2431 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      hi       │
        │──────────────>│
        │               │
        │               │
        │ ╔═════════╗   │
════════╪═╣ divider ╠═══╪═══════
        │ ╚═════════╝   │
        │               │
        .               .
        .               .
        .               .
        .               .
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
        │               │
╔══════╤╪═══════╗       │
║ REF  ││       ║       │
╟──────┘│       ║       │
║ r     │       ║       │
╚═══════════════╝     ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T101. An unknown `skinparam`

Probe `09/p33-unknown-skinparam.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
skinparam NoSuchThing 42
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < p33-unknown-skinparam.puml` | **0** | (empty) |
| `plantuml -tutxt p33-unknown-skinparam.puml` (file argument; wrote `p33-unknown-skinparam.utxt`) | **0** | (empty) |
| `plantuml --check-syntax p33-unknown-skinparam.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < p33-unknown-skinparam.puml` (stdout: a PNG, 1521 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T102. `!include` of a missing file

Probe `09/q01-include-missing.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!include nosuch.puml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q01-include-missing.puml` | **200** | `ERROR` / `1` / `cannot include nosuch.puml` |
| `plantuml -tutxt q01-include-missing.puml` (file argument; wrote `q01-include-missing.utxt`) | **200** | `Error line 2 in file: q01-include-missing.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q01-include-missing.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q01-include-missing.puml` (stdout: a PNG, 25537 bytes) | **200** | `ERROR` / `1` / `cannot include nosuch.puml` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^
      cannot include nosuch.puml
```

### T103. `!define WHO Bob`

Probe `09/q02-define.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!define WHO Bob
Alice -> WHO : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q02-define.puml` | **0** | (empty) |
| `plantuml -tutxt q02-define.puml` (file argument; wrote `q02-define.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q02-define.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q02-define.puml` (stdout: a PNG, 1518 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T104. `!theme` of a missing theme

Probe `09/q03-theme-missing.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!theme nosuchtheme
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q03-theme-missing.puml` | **200** | `ERROR` / `1` / `Cannot load theme nosuchtheme` |
| `plantuml -tutxt q03-theme-missing.puml` (file argument; wrote `q03-theme-missing.utxt`) | **200** | `Error line 2 in file: q03-theme-missing.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q03-theme-missing.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q03-theme-missing.puml` (stdout: a PNG, 25236 bytes) | **200** | `ERROR` / `1` / `Cannot load theme nosuchtheme` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^
      Cannot load theme nosuchtheme
```

### T105. `!pragma teoz true`

Probe `09/q04-pragma-teoz.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!pragma teoz true
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q04-pragma-teoz.puml` | **0** | (empty) |
| `plantuml -tutxt q04-pragma-teoz.puml` (file argument; wrote `q04-pragma-teoz.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q04-pragma-teoz.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q04-pragma-teoz.puml` (stdout: a PNG, 1516 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T106. `!nosuchdirective`

Probe `09/q05-unknown-directive.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!nosuchdirective
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q05-unknown-directive.puml` | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt q05-unknown-directive.puml` (file argument; wrote `q05-unknown-directive.utxt`) | **200** | `Error line 2 in file: q05-unknown-directive.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q05-unknown-directive.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q05-unknown-directive.puml` (stdout: a PNG, 26579 bytes) | **200** | `ERROR` / `1` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T107. `!if 1` never closed

Probe `09/q06-if-unclosed.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!if 1
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q06-if-unclosed.puml` | **0** | (empty) |
| `plantuml -tutxt q06-if-unclosed.puml` (file argument; wrote `q06-if-unclosed.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q06-if-unclosed.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q06-if-unclosed.puml` (stdout: a PNG, 1507 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T108. `!procedure` ... `!endprocedure`, then a call

Probe `09/q07-procedure.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!procedure $greet($x)
Alice -> $x : hi
!endprocedure
$greet("Bob")
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q07-procedure.puml` | **0** | (empty) |
| `plantuml -tutxt q07-procedure.puml` (file argument; wrote `q07-procedure.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q07-procedure.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q07-procedure.puml` (stdout: a PNG, 1543 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T109. `!$who = "Bob"`

Probe `09/q08-variable.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!$who = "Bob"
Alice -> $who : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q08-variable.puml` | **0** | (empty) |
| `plantuml -tutxt q08-variable.puml` (file argument; wrote `q08-variable.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q08-variable.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q08-variable.puml` (stdout: a PNG, 1517 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T110. `!exit` between two messages

Probe `09/q09-exit.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi
!exit
Bob -> Alice : back
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q09-exit.puml` | **0** | (empty) |
| `plantuml -tutxt q09-exit.puml` (file argument; wrote `q09-exit.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q09-exit.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q09-exit.puml` (stdout: a PNG, 1496 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T111. `!assert 1 == 2`

Probe `09/q10-assert-false.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!assert 1 == 2
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q10-assert-false.puml` | **200** | `ERROR` / `1` / `Assertion error` |
| `plantuml -tutxt q10-assert-false.puml` (file argument; wrote `q10-assert-false.utxt`) | **200** | `Error line 2 in file: q10-assert-false.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q10-assert-false.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q10-assert-false.puml` (stdout: a PNG, 31916 bytes) | **200** | `ERROR` / `1` / `Assertion error` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 13 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml
     ^^^^^^^^^
      Assertion error
```

### T112. `!log`

Probe `09/q11-log.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!log hello from the preprocessor
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q11-log.puml` | **0** | (empty) |
| `plantuml -tutxt q11-log.puml` (file argument; wrote `q11-log.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q11-log.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q11-log.puml` (stdout: a PNG, 1534 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T113. `!dump_memory`

Probe `09/q12-dump-memory.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!dump_memory
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q12-dump-memory.puml` | **0** | (empty) |
| `plantuml -tutxt q12-dump-memory.puml` (file argument; wrote `q12-dump-memory.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q12-dump-memory.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q12-dump-memory.puml` (stdout: a PNG, 1514 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T114. `!option handwritten true`

Probe `09/q13-option.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!option handwritten true
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q13-option.puml` | **0** | (empty) |
| `plantuml -tutxt q13-option.puml` (file argument; wrote `q13-option.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q13-option.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q13-option.puml` (stdout: a PNG, 2018 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T115. `!undef` of an undefined name

Probe `09/q14-undef.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!undef WHO
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q14-undef.puml` | **0** | (empty) |
| `plantuml -tutxt q14-undef.puml` (file argument; wrote `q14-undef.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q14-undef.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q14-undef.puml` (stdout: a PNG, 1512 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T116. `!assume transparent dark`

Probe `09/q15-assume-transparent.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!assume transparent dark
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q15-assume-transparent.puml` | **0** | (empty) |
| `plantuml -tutxt q15-assume-transparent.puml` (file argument; wrote `q15-assume-transparent.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q15-assume-transparent.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q15-assume-transparent.puml` (stdout: a PNG, 1521 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T117. `!ifdef NOTSET` ... `!endif`

Probe `09/q16-ifdef.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!ifdef NOTSET
Alice -> Carol : hidden
!endif
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q16-ifdef.puml` | **0** | (empty) |
| `plantuml -tutxt q16-ifdef.puml` (file argument; wrote `q16-ifdef.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q16-ifdef.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q16-ifdef.puml` (stdout: a PNG, 1534 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T118. `!while` ... `!endwhile`

Probe `09/q17-while.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!$i = 0
!while $i < 2
Alice -> Bob : n $i
!$i = $i + 1
!endwhile
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q17-while.puml` | **0** | (empty) |
| `plantuml -tutxt q17-while.puml` (file argument; wrote `q17-while.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q17-while.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q17-while.puml` (stdout: a PNG, 1781 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │     n 0       │
        │──────────────>│
        │               │
        │     n 1       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T119. `!function` ... `!return` ... `!endfunction`

Probe `09/q18-function.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!function $who()
!return "Bob"
!endfunction
Alice -> $who() : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q18-function.puml` | **0** | (empty) |
| `plantuml -tutxt q18-function.puml` (file argument; wrote `q18-function.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q18-function.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q18-function.puml` (stdout: a PNG, 1540 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T120. `!startsub` ... `!endsub`

Probe `09/q19-startsub.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!startsub PART
Alice -> Bob : hi
!endsub
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q19-startsub.puml` | **0** | (empty) |
| `plantuml -tutxt q19-startsub.puml` (file argument; wrote `q19-startsub.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q19-startsub.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q19-startsub.puml` (stdout: a PNG, 1520 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T121. `!includesub` of a missing file

Probe `09/q20-includesub-missing.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!includesub nosuch.puml!PART
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q20-includesub-missing.puml` | **200** | `ERROR` / `1` / `cannot include nosuch.puml!PART` |
| `plantuml -tutxt q20-includesub-missing.puml` (file argument; wrote `q20-includesub-missing.utxt`) | **200** | `Error line 2 in file: q20-includesub-missing.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q20-includesub-missing.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q20-includesub-missing.puml` (stdout: a PNG, 26430 bytes) | **200** | `ERROR` / `1` / `cannot include nosuch.puml!PART` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^^^^^^^
      cannot include nosuch.puml!PART
```

### T122. `!import` of a missing archive

Probe `09/q21-import-missing.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!import nosuch.zip
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q21-import-missing.puml` | **200** | `ERROR` / `1` / `Cannot import` |
| `plantuml -tutxt q21-import-missing.puml` (file argument; wrote `q21-import-missing.utxt`) | **200** | `Error line 2 in file: q21-import-missing.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q21-import-missing.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q21-import-missing.puml` (stdout: a PNG, 24925 bytes) | **200** | `ERROR` / `1` / `Cannot import` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^
      Cannot import.zip
```

### T123. `!includedef` of a missing file

Probe `09/q22-includedef-missing.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!includedef nosuch.puml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q22-includedef-missing.puml` | **0** | (empty) |
| `plantuml -tutxt q22-includedef-missing.puml` (file argument; wrote `q22-includedef-missing.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q22-includedef-missing.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q22-includedef-missing.puml` (stdout: a PNG, 1523 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T124. `!define SAY(x) ...`, a legacy macro

Probe `09/q23-legacy-define-macro.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!define SAY(x) Alice -> Bob : x
SAY(hi)
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q23-legacy-define-macro.puml` | **0** | (empty) |
| `plantuml -tutxt q23-legacy-define-macro.puml` (file argument; wrote `q23-legacy-define-macro.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q23-legacy-define-macro.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q23-legacy-define-macro.puml` (stdout: a PNG, 1525 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T125. `!definelong` ... `!enddefinelong`

Probe `09/q24-definelong.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!definelong TWO
Alice -> Bob : one
Bob -> Alice : two
!enddefinelong
TWO
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q24-definelong.puml` | **200** | `ERROR` / `5` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt q24-definelong.puml` (file argument; wrote `q24-definelong.utxt`) | **200** | `Error line 6 in file: q24-definelong.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q24-definelong.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q24-definelong.puml` (stdout: a PNG, 26144 bytes) | **200** | `ERROR` / `5` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 6) ]

     @startuml

      Syntax Error? (Assumed diagram type: sequence)
```

### T126. `!theme plain`, a theme the jar ships

Probe `09/q25-theme-plain.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!theme plain
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q25-theme-plain.puml` | **0** | (empty) |
| `plantuml -tutxt q25-theme-plain.puml` (file argument; wrote `q25-theme-plain.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q25-theme-plain.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q25-theme-plain.puml` (stdout: a PNG, 1898 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T127. `!include <tupadr3/common>`, a stdlib include

Probe `09/q26-include-stdlib.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!include <tupadr3/common>
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q26-include-stdlib.puml` | **0** | (empty) |
| `plantuml -tutxt q26-include-stdlib.puml` (file argument; wrote `q26-include-stdlib.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q26-include-stdlib.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q26-include-stdlib.puml` (stdout: a PNG, 1543 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T128. `!pragma 123 abc`

Probe `09/q27-pragma-junk.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!pragma 123 abc
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q27-pragma-junk.puml` | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `plantuml -tutxt q27-pragma-junk.puml` (file argument; wrote `q27-pragma-junk.utxt`) | **200** | `Error line 3 in file: q27-pragma-junk.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q27-pragma-junk.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q27-pragma-junk.puml` (stdout: a PNG, 26655 bytes) | **200** | `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 3) ]

     @startuml

     ^^^^^^^^^^^^
      Syntax Error? (Assumed diagram type: sequence)
```

### T129. `!endif` with no `!if`

Probe `09/q28-endif-alone.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!endif
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q28-endif-alone.puml` | **200** | `ERROR` / `1` / `No if related to this endif` |
| `plantuml -tutxt q28-endif-alone.puml` (file argument; wrote `q28-endif-alone.utxt`) | **200** | `Error line 2 in file: q28-endif-alone.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q28-endif-alone.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q28-endif-alone.puml` (stdout: a PNG, 24897 bytes) | **200** | `ERROR` / `1` / `No if related to this endif` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^
      No if related to this endif
```

### T130. An indented `!define`

Probe `09/q29-indented-define.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
   !define WHO Bob
Alice -> WHO : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q29-indented-define.puml` | **0** | (empty) |
| `plantuml -tutxt q29-indented-define.puml` (file argument; wrote `q29-indented-define.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q29-indented-define.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q29-indented-define.puml` (stdout: a PNG, 1521 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T131. `!foreach` ... `!endfor`

Probe `09/q30-foreach.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!foreach $x in ["Bob", "Carol"]
Alice -> $x : hi
!endfor
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q30-foreach.puml` | **0** | (empty) |
| `plantuml -tutxt q30-foreach.puml` (file argument; wrote `q30-foreach.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q30-foreach.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q30-foreach.puml` (stdout: a PNG, 2064 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐          ┌─────┐
     │Alice│          │Bob│          │Carol│
     └──┬──┘          └─┬─┘          └──┬──┘
        │      hi       │               │
        │──────────────>│               │
        │               │               │
        │              hi               │
        │──────────────────────────────>│
     ┌──┴──┐          ┌─┴─┐          ┌──┴──┐
     │Alice│          │Bob│          │Carol│
     └─────┘          └───┘          └─────┘
```

### T132. A builtin function call in a label

Probe `09/q31-builtin-in-label.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : %upper("hi")
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q31-builtin-in-label.puml` | **0** | (empty) |
| `plantuml -tutxt q31-builtin-in-label.puml` (file argument; wrote `q31-builtin-in-label.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q31-builtin-in-label.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q31-builtin-in-label.puml` (stdout: a PNG, 1508 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │      HI       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T133. An unknown function call in a label

Probe `09/q32-unknown-function.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : %nosuchfn("hi")
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q32-unknown-function.puml` | **0** | (empty) |
| `plantuml -tutxt q32-unknown-function.puml` (file argument; wrote `q32-unknown-function.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q32-unknown-function.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q32-unknown-function.puml` (stdout: a PNG, 2118 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐           ┌───┐
     │Alice│           │Bob│
     └──┬──┘           └─┬─┘
        │%nosuchfn("hi") │
        │───────────────>│
     ┌──┴──┐           ┌─┴─┐
     │Alice│           │Bob│
     └─────┘           └───┘
```

### T134. `!local` outside a function

Probe `09/q33-local-outside.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!local $x = 1
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q33-local-outside.puml` | **200** | `ERROR` / `1` / `Cannot use local variable here` |
| `plantuml -tutxt q33-local-outside.puml` (file argument; wrote `q33-local-outside.utxt`) | **200** | `Error line 2 in file: q33-local-outside.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q33-local-outside.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q33-local-outside.puml` (stdout: a PNG, 25288 bytes) | **200** | `ERROR` / `1` / `Cannot use local variable here` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^
      Cannot use local variable here
```

### T135. `!unquoted procedure`

Probe `09/q34-unquoted-procedure.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!unquoted procedure SAY($x)
Alice -> Bob : $x
!endprocedure
SAY(hi)
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q34-unquoted-procedure.puml` | **0** | (empty) |
| `plantuml -tutxt q34-unquoted-procedure.puml` (file argument; wrote `q34-unquoted-procedure.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q34-unquoted-procedure.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q34-unquoted-procedure.puml` (stdout: a PNG, 1545 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T136. `!include_many` of a missing file

Probe `09/q35-include-many.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!include_many nosuch.puml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q35-include-many.puml` | **200** | `ERROR` / `1` / `cannot include nosuch.puml` |
| `plantuml -tutxt q35-include-many.puml` (file argument; wrote `q35-include-many.utxt`) | **200** | `Error line 2 in file: q35-include-many.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q35-include-many.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q35-include-many.puml` (stdout: a PNG, 25844 bytes) | **200** | `ERROR` / `1` / `cannot include nosuch.puml` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^^^^
      cannot include nosuch.puml
```

### T137. `!includeurl` of an unreachable URL

Probe `09/q36-includeurl.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!includeurl http://127.0.0.1:9/x.puml
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q36-includeurl.puml` | **200** | `ERROR` / `1` / `Cannot open URL` |
| `plantuml -tutxt q36-includeurl.puml` (file argument; wrote `q36-includeurl.utxt`) | **200** | `Error line 2 in file: q36-includeurl.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q36-includeurl.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q36-includeurl.puml` (stdout: a PNG, 26162 bytes) | **200** | `ERROR` / `1` / `Cannot open URL` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
      Cannot open URL://127.0.0.1:9/x.puml
```

### T138. `!endfunction` with no function

Probe `09/q37-endfunction-alone.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!endfunction
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q37-endfunction-alone.puml` | **0** | (empty) |
| `plantuml -tutxt q37-endfunction-alone.puml` (file argument; wrote `q37-endfunction-alone.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q37-endfunction-alone.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q37-endfunction-alone.puml` (stdout: a PNG, 1513 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T139. `!global $who = "Bob"`

Probe `09/q38-global.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!global $who = "Bob"
Alice -> $who : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q38-global.puml` | **0** | (empty) |
| `plantuml -tutxt q38-global.puml` (file argument; wrote `q38-global.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q38-global.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q38-global.puml` (stdout: a PNG, 1523 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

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

### T140. `!else` with no `!if`

Probe `09/q39-else-alone.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!else
Alice -> Bob : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q39-else-alone.puml` | **200** | `ERROR` / `1` / `No if related to this else` |
| `plantuml -tutxt q39-else-alone.puml` (file argument; wrote `q39-else-alone.utxt`) | **200** | `Error line 2 in file: q39-else-alone.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax q39-else-alone.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < q39-else-alone.puml` (stdout: a PNG, 24640 bytes) | **200** | `ERROR` / `1` / `No if related to this else` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

      No if related to this else
```

### T141. A `!` inside a label

Probe `09/q40-bang-in-label.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
Alice -> Bob : hi!
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < q40-bang-in-label.puml` | **0** | (empty) |
| `plantuml -tutxt q40-bang-in-label.puml` (file argument; wrote `q40-bang-in-label.utxt`) | **0** | (empty) |
| `plantuml --check-syntax q40-bang-in-label.puml` | **0** | (empty) |
| `plantuml --check-syntax -pipe < q40-bang-in-label.puml` (stdout: a PNG, 1536 bytes) | **0** | (empty) |

stdout of the `-tutxt -pipe` run, trailing blanks stripped:

```
     ┌─────┐          ┌───┐
     │Alice│          │Bob│
     └──┬──┘          └─┬─┘
        │     hi!       │
        │──────────────>│
     ┌──┴──┐          ┌─┴─┐
     │Alice│          │Bob│
     └─────┘          └───┘
```

### T142. `!DEFINE` in capitals

Probe `09/s08-define-caps.puml`, oracle 1.2026.3 / 208af3a.

```
@startuml
!DEFINE WHO Bob
Alice -> WHO : hi
@enduml
```

| run | exit | stderr |
|---|---|---|
| `plantuml -tutxt -pipe < s08-define-caps.puml` | **200** | `ERROR` / `1` / `a001` |
| `plantuml -tutxt s08-define-caps.puml` (file argument; wrote `s08-define-caps.utxt`) | **200** | `Error line 2 in file: s08-define-caps.puml` / `Some diagram description contains errors` |
| `plantuml --check-syntax s08-define-caps.puml` | **200** | `Some diagram description contains errors` |
| `plantuml --check-syntax -pipe < s08-define-caps.puml` (stdout: a PNG, 24836 bytes) | **200** | `ERROR` / `1` / `a001` |

stdout of the `-tutxt -pipe` run, trailing blanks stripped; 10 boilerplate line(s) elided (Welcome placeholder, version banner, age warning, advert):

```
      [From string (line 2) ]

     @startuml

     ^^^^^^^^^^
      a001NE WHO Bob
```


### T143. The command line: pipe and file modes, file naming, exit codes

Measured 2026-10-05 by lane-puml-cli (plan 318, slice 7) with the
1.2026.3 / 208af3a binary, re-running burl-44's slice-7 table and
extending it. Sources: `np` (`!pragma teoz true`, `A -> B : one`,
`newpage`, `A -> B : two`), `two` (two blocks), `bad` (`foo bar baz` on
line 3), `bad2` (two blocks, `foo bar baz` on line 7, the second
block's line 2), `noframe` (a bare body), `empty`, `noend` (`@startuml`
and a message, no `@enduml`), `around` (`title t` before the block,
`trailing` after it).

| invocation | exit | output |
|---|---|---|
| `-tsvg -pipe < np` | 0 | one `<svg>`: page 1 only |
| `-tsvg -pipe < two` | 0 | two `<svg>`, back to back |
| `-tsvg -pipe < bad` | 200 | an error `<svg>` on stdout; stderr `ERROR` / `2` / `Syntax Error? (Assumed diagram type: sequence)` |
| `-tsvg -pipe < bad2` | 200 | two `<svg>`; stderr's line is `2`, counted from the second block's `@startuml` as 0 |
| `-tsvg -pipe < noframe`, `< noend`, `< around` | 0 | one `<svg>`: a bare body is wrapped, an open `@startuml` closed at the end, text outside a block ignored |
| `-tsvg -pipe` with empty stdin, `"  \n\n"` or `"\n"` | 50 | nothing |
| `-tutxt -pipe < np` | 0 | one page, the `newpage` a `═` rule across it, ending `\n` |
| `-tutxt -pipe < two` | 0 | the two pages back to back, no separator |
| `-tsvg -o out np` | 0 | `np.svg`, `np_001.svg` |
| `-tsvg -o out two` | 0 | `two.svg`, `two_001.svg` |
| `-tsvg -o out bad2` | 200 | `bad2.svg`, `bad2_001.svg` (the error image); stderr `Error line 7 in file: bad2.puml` / `Some diagram description contains errors` |
| `-tsvg -o out noframe`, `empty`, `noend` | 100 | no file; stderr `Warning: no image in <file>` / `No diagram found` |
| `-tsvg -o out around` | 0 | `around.svg` |
| `-tutxt -o out np` | 0 | `np.utxt` and `np_001.utxt`, **each the whole one page** with its rule |
| `-tsvg -o rel sub/np.puml` | 0 | `sub/rel/np.svg`: `-o` is relative to the file's directory |
| `-tsvg sub/bad.puml` | 200 | `sub/bad.svg`; stderr names `sub/bad.puml`, as given |
| `-syntax < np`, `< two`, `< bad` | 0, 0, 200 | `SEQUENCE` / `(2 participants)` per block; `ERROR` / `2` / the reason |
| `-syntax np.puml` | -- | waits on stdin: the file argument is not read (empty stdin: 50) |
| `-version` | 0 | `PlantUML version 1.2026.3 / 208af3a [...]` and the JVM's details |
| `-tpdf -pipe` | 1 | `java.lang.UnsupportedOperationException: PDF` |
| `-tfoo -pipe`, no `-t` | 0 | a PNG: PNG is the default, and an unknown type falls back to it |
| `-zork -tsvg -pipe` | 0 | an unknown flag is ignored |

burl's `plantuml` (`src/plantuml/cli.cr`, `spec/cli_spec.cr`) follows
every row, with three ruled differences: a refusal names burl's
construct and reason where the oracle says `Syntax Error?`, and draws an
SVG naming the line instead of the oracle's error picture (Paul: "An
error SVG + exit 200"), or under `-tutxt` the same as plain text (Paul:
"Refusal text + exit 200"); `-tpng`, `-tpdf`, an unknown type and no
`-t` exit 1, refused by name (Paul: "Refuse by name, exit 1"); and
`-version` prints the shard's version. With no file and no `-pipe` it
prints its usage and exits 1, where the oracle waits for a GUI.

*Plan 318 slice 9a, 2026-10-05:* `-tpdf` draws a PDF, the page's SVG
with Noto Sans embedded (ruling M), in pipe and file mode (`<name>.pdf`,
`<name>_001.pdf`), and a refusal is an error PDF, exit 200. The
coordinator settled that "Refuse by name, exit 1" held for PDF only
until then; this paragraph's "`-tpdf` ... exit 1" was true from slice
7 until 9a. PNG and an unknown type still exit 1.

### T144. 1.2026.8 `--preproc`: `!global`, `!$x =` and `?=`: assignment, assign-if-undefined, substitution

Expansion of `01-global.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!global $who = "Bob"
!$x ?= "first"
!$x ?= "second"
Alice -> $who : $x
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
Alice -> Bob : first
@enduml
```

### T145. 1.2026.8 `--preproc`: `!if` / `!elseif` / `!else` / `!endif`, with `==`, `!=`, `>=`, `&&`, `||`

Expansion of `02-if.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!$n = 3
!if $n == 3
A -> B : eq
!elseif $n >= 2
A -> B : ge
!else
A -> B : else
!endif
!if $n != 3 || $n >= 3 && "a" == "a"
A -> B : boolean
!endif
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : eq
A -> B : boolean
@enduml
```

### T146. 1.2026.8 `--preproc`: `!function` / `!return` / `!endfunction`, and the spaced `!end function`

Expansion of `03-function.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!function $double($v)
!return $v + $v
!endfunction
!function $name()
!return "N"
!end function
A -> B : $double(4) $name()
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : 8 N
@enduml
```

### T147. 1.2026.8 `--preproc`: `!procedure` / `!endprocedure`, and the spaced `!end procedure`

Expansion of `04-procedure.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!procedure $msg($from, $to, $text)
$from -> $to : $text
!endprocedure
!procedure $two()
A -> B : one
B -> A : two
!end procedure
$msg("A", "B", "hello")
$two()
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : hello
A -> B : one
B -> A : two
@enduml
```

### T148. 1.2026.8 `--preproc`: `!unquoted procedure` and `!unquoted function`, called with bare arguments

Expansion of `05-unquoted.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!unquoted procedure Person($alias, $label)
participant $alias as "$label"
!endprocedure
!unquoted function Shout($t)
!return $t + "!"
!endfunction
Person(u, User)
Person(s, "Sys tem")
u -> s : Shout(hi)
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
participant u as "User"
participant s as "Sys tem"
u -> s : hi!
@enduml
```

### T149. 1.2026.8 `--preproc`: Default and keyword arguments

Expansion of `06-args.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!procedure $rel($a, $b, $label="calls", $techn="")
$a -> $b : $label $techn
!endprocedure
$rel("A", "B")
$rel("A", "B", "uses")
$rel("A", "B", $techn="HTTP")
$rel($b="A", $a="B", $label="back")
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : calls 
A -> B : uses 
A -> B : calls HTTP
B -> A : back 
@enduml
```

### T150. 1.2026.8 `--preproc`: `##` token pasting

Expansion of `07-paste.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!$p = "Al"
!$q = "ice"
!procedure $mk($a, $b)
participant $a##$b
!endprocedure
$mk("Bo", "b")
Alice -> Bob : $p##$q
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
participant Bob
Alice -> Bob : Alice
@enduml
```

### T151. 1.2026.8 `--preproc`: `!while` / `!endwhile`

Expansion of `08-while.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!$i = 0
!while $i < 3
A -> B : n $i
!$i = $i + 1
!endwhile
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : n 0
A -> B : n 1
A -> B : n 2
@enduml
```

### T152. 1.2026.8 `--preproc`: `!foreach` over `%splitstr` / `!endfor`

Expansion of `09-foreach.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!foreach $item in %splitstr("x,y,z", ",")
A -> B : $item
!endfor
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : x
A -> B : y
A -> B : z
@enduml
```

### T153. 1.2026.8 `--preproc`: `%strlen`, `%strpos`, `%substr`, `%lower`, `%intval`, `%chr`

Expansion of `10-strings.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
A -> B : %strlen("hello") %strpos("hello", "l") %substr("hello", 1, 3) %substr("hello", 2)
A -> B : %lower("HeLLo") %intval("42") %chr(65)
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : 5 2 ell llo
A -> B : hello 42 A
@enduml
```

### T154. 1.2026.8 `--preproc`: `%true`, `%false`

Expansion of `11-bool.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
A -> B : %true() %false()
!if %true()
A -> B : yes
!endif
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : 1 0
A -> B : yes
@enduml
```

### T155. 1.2026.8 `--preproc`: `%variable_exists`, `%function_exists`, `%set_variable_value`, `%get_variable_value`

Expansion of `12-vars.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!$dyn = "v1"
A -> B : %variable_exists("$dyn") %variable_exists("$nope") %function_exists("%strlen") %function_exists("$nope")
%set_variable_value("$made", "M")
A -> B : %get_variable_value("$made") $made
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : 1 0 1 0

A -> B : M M
@enduml
```

### T156. 1.2026.8 `--preproc`: `%version`, `%newline`, `%breakline`, `%is_dark`, `!log`, `!option`

Expansion of `13-misc.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 200:

```
@startuml
A -> B : %version()
A -> B : x%newline()y
A -> B : x%breakline()y
A -> B : %is_dark("#000000") %is_dark("#FFFFFF")
!log logged line
!option handwritten false
B -> A : end
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
A -> B : 1.2026.8
A -> B : x<U+E100>y
A -> B : x
y
A -> B : 1 0
B -> A : end
@enduml
```

### T157. 1.2026.8 `--preproc`: `!pragma` passes through

Expansion of `14-pragma.puml` (PRE-A, 2026-10-15), `p8 --preproc -pipe`, exit 0:

```
@startuml
!pragma teoz true
A -> B : x
@enduml
```

Output (blank lines kept; a non-ASCII character is written `<U+XXXX>`):

```
@startuml
!pragma teoz true
A -> B : x
@enduml
```

### T158. 1.2026.10 `--preproc`: `!include <C4/C4_Sequence>` with three C4 calls

Re-recorded from 1.2026.10, plan 1354 M10 (2026-11-17): the jar's own C4-PlantUML moved from 2.13.0 to 2.14.0. On 1.2026.8 (PRE-A, 2026-10-15) the output was 1655 lines, sha256 `80610d7ccdd9c27066a1bcfd7699bf5242bdc5dde0ac23606e05ccf564db465e`, 1162 non-blank, with the same last lines.

Expansion of `15-c4.puml`, `plantuml --preproc -pipe` on the 1.2026.10 jar (`a00eddaf`), exit 0:

```
@startuml
!include <C4/C4_Sequence>
Person(u, "User")
System(s, "Sys")
Rel(u, s, "Uses")
@enduml
```

Output: 1657 lines, sha256 `acd6e856b97e53da7cfe8878a7e75f38fb6f9f6834582a9286a8b7b010ec4167`; 1162 non-blank. Its last non-blank lines:

```
<style>
sequenceDiagram {
  delay {
    FontColor #444444
  }
}
</style>
participant u <<person>>  [
<$person>
== User
]
participant s <<system>>  [
== Sys
]
u -> s : **Uses**
@enduml
```

### T159. Creole and preprocessor forms in nine element kinds, against 1.2026.8 (lane-puml-creolegap)

Oracle `1.2026.8 / 149874a` (the jar, sha256 `5e1ecfa8…c462`, under the
nix oracle's openjdk-21 and fonts.conf), `-tsvg -pipe`. Each form was put
in each of nine places (`participant A` / `participant B` first, then):
- a label `A -> B : X`;
- a note `note over A : X`;
- a participant `participant "X" as P`;
- `group X`, `alt X`, and `else X` (inside `alt a`);
- a divider `== X ==`;
- `ref over A : X`;
- a delay `...X...`.

A form is **literal** where the oracle's drawn text, decoded, contains it
as written. Otherwise it is **markup**. 288 probes, plus 22 more in labels
at the edges of `//` and `%`. The probes and the comparer are kept on
plantuml.burl note 36.

| form | 1.2026.8 | shard at 1564d980 (the census baseline) | shard now |
|---|---|---|---|
| `**W**` `__W__` `~~W~~` `<i>` `<u>` `<s>` `<color:…>` `<back:…>` `<size:…>` `<font:…>` `<img:…>` `<&star>` `<U+2603>` `&#9731;` `~//W//` | markup in all nine | refused | refused |
| `""W""` | markup; refused (exit 200) as a participant name | refused | refused |
| `--W--` | markup; refused in group, alt and else | refused | refused |
| `= W` | markup; as written in alt and else | refused where markup; drawn, matching, in alt and else | unchanged |
| `----` | markup; as written in alt, else and divider; refused in a delay | refused where markup; drawn, matching, in alt, else and divider | unchanged |
| `....` | markup; as written in alt, else and divider | refused where markup; drawn, matching, in alt, else and divider | unchanged |
| `\|a\|b\|`, `* a` | markup; `\|a\|b\|` as written in alt, else and divider, `* a` in alt and else | refused everywhere | unchanged: 5 over-refusals (alt and else for both, divider for `\|a\|b\|`), not wrong pictures |
| **`//W//`** | **italic, all nine** | **drawn as written: wrong** | **refused** |
| **`http://x.org/a//b`** | **`x.org/a` italic, all nine** | **drawn as written: wrong** | **refused** |
| **`%newline()`** | **a line break, all nine** | **drawn as written: wrong** | **refused: PRE-A expands it to U+E100, which the measure refuses** |
| `a //b// c`, `//a// //b//`, `// //`, `x // y // z`, `//W//x`, `//a//b//`, `a////b//c` | italic between each pair | drawn as written: wrong | refused |
| `%true()`, `%version()` | `1`, `1.2026.10` | drawn as written: wrong | drawn, matches (PRE-A evaluates them) |
| `a%newline()b` | a break | drawn as written: wrong | refused, as `%newline()` |
| `%strlen("ab")`, `%intval("3")` | `2`, `3` | refused (for the `"`) | drawn, matches (PRE-A evaluates them) |
| `%dec2hex(10)`, `%hex2dec(10)`, `%str2json(1)`, `%upper("a")`: the 57 builtins PRE-A does not implement | evaluated | not probed | refused by the parser at their line, "the preprocessor builtin %x" |
| `x//W`, `//W`, `a // b`, `//`, `////`, `a////b`, `a//\nb//` | as written | drawn, matches | drawn, matches |
| `%foo()`, `%NEWLINE()`, `%newline`, `% newline()`, `100%`, `%n`, `$W`, `&amp;`, `&lt;b&gt;` | as written | drawn, matches | drawn, matches |

The rule read off these: `//`, at least one character, `//`, on one line,
matched lazily without overlap, is italic. And `%name(`, for any of the 74
builtins in the jar's `net/sourceforge/plantuml/tim/builtin/` (one per
class, the 75th class being their abstract base; burl-ff found the first
list of 71 missed `%dec2hex(`, `%hex2dec(` and `%str2json(`), is
evaluated, case-sensitively. The shard refuses the first by name at its
own line (`DiagramChecks::CREOLE`). The second now belongs to PRE-A
(`src/plantuml/preproc.cr`), which evaluates the 17 builtins in
`Preproc::Builtins::IMPLEMENTED` and refuses the other 57 at their line.
`DiagramChecks.preprocessor_call?` keeps its name but now asks only about
those 57, as a guard for a source read unexpanded. Across all 310 probes
at 1564d980, 27 rows moved from drawn-wrong to refused, and none moved
anywhere else. After rebasing onto 669c396f (PRE-A), 8 rows move from
refused to drawn, matching: `%strlen("ab")`, `%true()`, `%version()` and
`%intval("3")`, each in a label and in a box title. None moves anywhere
else.

Two more kinds, from burl-ff's break pass (993 sources, 2026-10-16):
- **Box titles** had no creole check at all. In a box title 1.2026.8
  reads markup more narrowly than `CREOLE`, so box titles have their own
  predicate, `DiagramChecks.box_title_creole?`. It is read off the jar's
  creole command patterns and checked against 1.2026.8 on 272 box titles
  (142 markup, 127 literal, 3 oracle errors), with 0 mismatches. Its
  comment lists the forms. In short: the escapes `\n \t \\ \l \r \~` and not
  other backslashes; a decimal entity; a `[[link]]`; closed doubled pairs;
  `~` before punctuation; a leading bullet, `#` or `|…|`; and only the tags
  the creole commands match (`<x>`, `<br>`, `a < b > c` and `<COLOR:` are
  literal). Over burl-ff's two sets: 0 rows go from EQ to refused, and
  every DIFF row is refused except the four box-title whitespace rows,
  wrong on master too (318 backlog, note 453).
- **A call split by a continuation** (`%true\` then `()`) is one call:
  1.2026.8 joins the lines before its preprocessor runs
  (`ReadFilterMergeLines`, 01 S15). PRE-A read raw lines, so `wanted?`
  missed it, the parser joined it later, and the narrowed
  `preprocessor_call?` let `%true()` through to be drawn as written: a
  regression from the narrowing, found in burl-ff's final pass. PRE-A now
  joins first (`Preproc.merge_lines`, with the quote-comment filter's
  skips), and its `--preproc` text matches 1.2026.8's on nine split
  forms. With a space after the `\`, 1.2026.8 does not join and refuses
  at `()`, and the shard now does the same.
- **Stereotypes** evaluate builtins too: `<<%true()>>` draws «1». Their
  measured predicate, `Heads.creole?`, now asks `preprocessor_call?`, and
  `<<plain>>`, `<<a~b>>` and `<<a//b>>` still draw.

Text art is unaffected by the creole rule. 1.2026.3's text art draws
`//W//` as written, and the shard's matches it. Builtins follow a rule of
its own. It refuses the ones whose answer depends on the version,
`Txt::Classic::VERSIONED_BUILTINS` (`%version`, `%newline`, `%n`,
`%breakline`), because its oracle is 1.2026.3. It refuses an
unimplemented builtin as a refused diagram. It keeps
`Txt::Classic.text_blockers` as the guard (T132, T133). So for
`%version()` the picture and the text art give different answers, in
separate outputs: the picture draws `1.2026.8` and the text art refuses.
Neither draws anything wrong.

### T160. A lone CR (U+000D) ends a line, as LF does (lane-puml-crline)

Oracle `1.2026.8 / 149874a` (the jar, sha256 `5e1ecfa8…c462`, under the
nix oracle's openjdk-21 and fonts.conf), `-tsvg`, each source run piped
and as a file argument, 2026-11-07. `<CR>` stands for the byte 0x0D. Each
probe is `@startuml` / `A -> B : m` / the line shown / `A -> B : n` /
`@enduml`, one LF after each line, unless the row says otherwise.

The jar reads its source with `BufferedReader.readLine`, so `\r\n`, `\r`
and `\n` each end a line. A CR is never refused for itself. A diagram is
refused when the text after a CR is not a line of the grammar, and the
error names the line that text starts, counting the CR as a line end. The
same 34 sources gave the same exit in pipe and file mode, and 1.2026.3's
`-tutxt` gave the same exit on the seven it was run on (`msg_split`,
`part_split`, `cr_all`, `note_mid`, `comment_split`, `div_end`,
`crlf_all`).

| probe | line | 1.2026.8 |
|---|---|---|
| msg_split | `A -> B : x<CR>A -> B : y` | 0, two messages |
| part_split | `participant C<CR>participant D` | 0, two participants |
| group_split | `alt x<CR>A -> B : g` / `end` | 0, the message inside the group |
| note_split | `note over A : x<CR>note over B : y` | 0, two notes |
| div_split | `== d ==<CR>== e ==` | 0, two dividers |
| comment_split | `' x<CR>A -> B : y` | 0, the message after the comment drawn |
| notem_mid | `note over A` / `x<CR>y` / `end note` | 0, a note of two lines |
| msg_mid | `A -> B : x<CR>y` | 200, `Syntax Error?` at line 4 (`y`) |
| note_mid, ref_mid, title_mid, comment_mid | `note over A : x<CR>y` and the like | 200 at line 4 |
| group_mid | `alt x<CR>y` / `A -> B : g` / `end` | 200 at line 4 |
| part_mid | `participant C<CR>D` | 200 at line 4 |
| div_end, div_mid | `==d<CR>==`, `== d<CR>e ==` | 200 at line 3 (`==d` is not a divider) |
| msgarrow_mid | `A -<CR>> B : x` | 200 at line 3 |
| delay_mid, delay_end | `...x<CR>y...`, `...x<CR>...` | 0 (`...x` and `y...` draw without a CR too) |
| msg_end, part_tail, div_after, activate_tl, autonum_tl, skin_mid, groupend_tail | a CR or `<CR> <CR>` at the line's end | 0, as without it |
| blank_cr | a line holding only `<CR>` | 0 |
| crcrlf | `A -> B : m<CR><CR>` LF | 0 |
| crlf_all, crlf_mixed | CRLF on every line, or on two of five | 0 (T57) |
| cr_all | every line ended by `<CR>` alone, no LF | 0, drawn as the LF file |
| cr_eof | `@enduml<CR>` as the file's last bytes | 0 |
| start_cr, start_crx | `@startuml<CR>` LF, `@startuml<CR>A -> B : m` | 0 |

Before this transcript the shard split lines with Crystal's
`String#lines`, which ends a line at LF only and keeps a lone CR inside
it. It refused msg_split, part_split, group_split and cr_all, drew
msg_mid, note_mid, ref_mid, title_mid, comment_mid, group_mid, div_end and
div_mid, and drew note_split, div_split, notem_mid, comment_split,
start_crx, delay_mid and delay_end unlike the jar. The shard now splits as the jar does
(`PlantUML.source_lines`). svg-judge against the jar, master 26b3a58b's
shard then the fix, over the 24 probes the jar draws: master 13 EQ, 6
DIFF, 3 REF, 1 ERR (cr_all, exit 100 in file mode); the fix 22 EQ and 2
REF. The two REF are delay_mid and delay_end, which reach the shard's
refusal of `...x` as "not a line of the sequence grammar", a refusal the
shard makes with no CR in the source. The probes and the generator are
kept on plantuml.burl note 34 (lane-puml-crline).

## Where burl differs

### Copied from `CONFORMANCE.md`

| The question | The oracle | This shard | Why |
|---|---|---|---|
| A line the sequence grammar rejects | Reclassifies the whole diagram into a Graphviz family, then fails on `dot` | Keeps it a sequence diagram with one `Unsupported` element | The reclassification is an artefact of one binary dispatching on content. Reporting "line 4 is not sequence syntax" is the same information without the stack trace |

On 1.2026.3 with `dot` present the oracle column needs restating: the
reclassified diagram does not fail, it is **drawn**, exit 0, as a class,
state or activity diagram (S5, T35-T45, T12). That makes the difference
more important, not less: the oracle's answer is now a wrong picture
with a success code.

And `CONFORMANCE.md`'s *What it refuses, and how* rows are this area's
R1-R5 (S10), each measured above.

### Deliberate departures, extended

| # | the question | the oracle (1.2026.3) | burl | why | T |
|---|---|---|---|---|---|
| D1 | a line the sequence grammar rejects and another factory accepts | drawn as that other type, exit 0 | refused, `Unsupported` | as `CONFORMANCE.md` | T35-T39, T12 (T40-T42 and T45 are the exceptions N5, N8, N4) |
| D2 | a body with no `@startuml` | file: exit 100; pipe: wrapped and drawn | parsed, renderable | a markdown fence holds a bare body (`CONFORMANCE.md`, the frame) | T19 |
| D3 | `@startuml` never closed | file: exit 100; pipe: closed for you and drawn | `complete?` false, not renderable | the fence may have been cut off; drawing it would guess | T20 |
| D4 | two diagrams in one source, or `@startuml` twice | both drawn, or the second start restarts the block | the second `@startuml` refused | one fence is one picture (R5) | T21, T22, T30 |
| D5 | text before `@startuml` or after `@enduml` | ignored | refused, `Unsupported` | nothing is discarded (R1); text outside the frame is a mistake or a second thing | T24, T25 |
| D6 | several bad lines | the first one reported | every one reported | burl parses to the end; S11 lists them all | T51 |
| D7 | any `!` line | run by the preprocessor, or (`!pragma`, `!assume`, unknown words) by the diagram | **narrowed by S12 (PRE-A, 2026-10-15):** a source that uses the preprocessor is expanded first, as 1.2026.8 expands it, and only a form outside the subset is refused, by name, `Preprocessor`, on the source line it was reached from (T102, T127, T134, T136 still refused; T107-T109, T112, T118, T119, T135, T138, T139 run, as the oracle runs them). `!exit` (T110) is drawn since plan 318 SEQEXIT, as 01 S27 says. Before PRE-A: refused by name, `Preprocessor` (until 26bd9083, `OutOfScope` with the detail "the preprocessor is out of scope") | the preprocessor is out of scope (`CONFORMANCE.md`) | S9, T102-T142. **Except `!pragma`, which is area 07's** (`07-skinparam-and-style.md`, Other departures): `preprocessor` hands it to `pragma` in `skinparam.cr`, which records a `Pragma` element (`!pragma teoz` a no-op, since burl draws that engine) and refuses only what the oracle rejects (T97, T98, T128). The scenario "A pragma is refused by name" became "A pragma is recorded rather than refused" |
| D8 | a non-sequence `@start...` | drawn (`@startmindmap`) or **unsupported** | refused by name | only sequence diagrams are in scope | T32, T33 |
| D9 | the text of a refusal | "Syntax Error?" and friends, a type guess, the Welcome text, adverts, a version-age warning | burl's own message naming the construct and the line | S11: deterministic, and names the construct | T4, T8 |

**Reproduced, 2026-10-12** (Paul, on the quirk ballot: quirks 6 and 7, "reproduce both"): D5 and the restart half of D4 now follow the oracle. Text before `@startuml` or after `@enduml` is ignored, and a second `@startuml` before any `@enduml` restarts the block (T24, T25, T30, and 01 T9; their recorded text art now draws byte for byte). Two diagrams in one source, a start after an `@enduml`, are still refused (D4's other half; quirk 5, pipe against file mode, is open). R1 has these two exceptions from that date: the lines outside the frame and the lines a restart discards are dropped silently, by ruling.

### Disagreements that are not deliberate

Each of these was recorded, tagged `@differs` in the feature file, and
left in the parser as it was. The status column says where each one
stands now: FIXED names the commit, "belongs to area NN" names the
area whose parser file holds the code, and whose lane owns the fix.
`spec/unsupported_spec.cr` lists every exit-200 transcript source burl
still calls renderable as a `pending` example naming its area, and
asserts the rest are refused and that no probe makes the parse raise.

| # | probe | the oracle | burl today | which rule it breaks | T | status |
|---|---|---|---|---|---|---|
| N1 | `participant Foo-Bar` | 200, `Syntax Error?` | **renderable**: one participant `Foo`; `-Bar` dropped | R1, and `CONFORMANCE.md`'s "An unquoted participant name may not contain `-`" row, whose spec example tests only the message form | T8, T15 | belongs to area 02 |
| N2 | `Alice -> Foo-Bar : x` | 0, reclassified to ACTIVITY | refused, but as `Alice`, "not a line of the sequence grammar": `HYPHENATED` (`src/plantuml.cr:610`) looks only left of the arrow | the hyphen rule's own promise to name the hyphen | T12 | belongs to area 02 |
| N3 | `autonumber 1 99999999999` | 200, M23 | **`PlantUML.parse` raises** `ArgumentError: Invalid Int32` (`src/plantuml.cr:822`) | R8, the parse is total | T84 | FIXED by lane 06 (b5c8109e): an `Unsupported` `autonumber`, `OutOfScope`; the parse no longer raises |
| N4 | `end`, `else`, `return`, `deactivate`, `activate`, `create`, `end box` out of order | 200, M1/M2/M4/M12/M13/M17 | all renderable; `end box` leaves no element | R1 for `end box`; the rest are the "nothing checks the balance" rows of `CONFORMANCE.md` | T45, T63-T66, T69, T74-T77 | belongs to areas 04 and 05 (`end box`: area 02, whose spec holds `box`) |
| N5 | trailing text the oracle rejects: `autonumber abc`, bad `autonumber` formats, `order abc`, unknown colours, a gap too large for an int | 200 | renderable; the text ignored or read as nothing | R1 (the tail is dropped) | T40, T79-T83, T85, T86 | belongs to areas 02 (`order abc`, a participant colour), 04 (an activation colour), 05 (the gap), 06 (`autonumber`): FIXED by lane 06 -- `autonumber abc` (T81) in b5c8109e, the bad formats (T82, T83) in 03a9c755, each an `Unsupported` naming the command; the activation colour (T79) by lane-puml-h23 (`lifelines.cr`, `no_such_colour?`; 04 T61), an `Unsupported` naming the colour |
| N6 | empty `title`, `caption`, `header`, `footer` blocks | 200, M28-M31 | renderable, the field `""` | -- (a grammar gap) | T91-T94 | FIXED by lane 01 (`c415a877`, its D13): refused on the opening line |
| N7 | an empty diagram: nothing, a comment, blank lines, only a `skinparam`, only a `title` | welcome (0), "Empty description" (200), or an empty class diagram (0) | renderable with no participants and nothing to draw | -- (needs a decision: Q7) | T16-T18, T43, T44 | FIXED by lane 01 (`c415a877`, its D4; Q7 ruled): refused, `Unsupported` "empty diagram" |
| N8 | `Alice - Bob : x`, `Alice -- Bob : x` | 0, reclassified to CLASS | renderable: messages with no head | D1, turned around: burl accepts what the oracle does not read as sequence syntax | T41, T42 | FIXED by lane 03 (e3e46cd5): a headless arrow is refused (03, D8) |
| N9 | sequence syntax the oracle accepts in context: bare `deactivate`, `scale`, `skin`, `-> Bob`, `Alice ->` | 0 when used correctly (T59, T60; the others' errors here are about their arguments) | `OutOfScope`, "not a line of the sequence grammar" | R2: these are `NotImplemented` | T59, T60, T73, T95, T96 | reason and message FIXED (26bd9083): `Reason` and `#message` are right; which reason each construct gets belongs to areas 03 (`-> Bob`, `Alice ->`), 04 (bare `deactivate`) and 07 (`scale`, `skin`). 07's two are FIXED: a refused `scale` (T95) and `skin` (T96) are `NotImplemented`, naming the command, and their `WRONG_REASON` rows are gone from `spec/unsupported_spec.cr` ; `-> Bob` and `Alice ->` FIXED by lane 03 (01f947ae): they are edge messages, accepted (03, D19) |
| N10 | a multi-line note never closed | 200 on the `note` line | the note swallows `@enduml`; not renderable only through `complete?`; no `Unsupported` names the note | R3/S11: the reader is not pointed at the line | T89 | belongs to area 05 |
| N11 | `\startuml` ... `\enduml` | 0 | both lines refused | -- (the backslash frame is not read) | T29 | FIXED by lane 01 (`c415a877`, its D3): the backslash frame is read |
| N12 | `%upper("hi")` in a label | draws `HI` | refused at its line as `the preprocessor builtin %upper`, `Preprocessor` (PRE-A) | D7: a builtin call is preprocessor output burl cannot reproduce, so the picture differs silently | T132 | FIXED (PRE-A, 2026-10-15): a call to any builtin 1.2026.8 registers starts the expander (S12), which expands the 17 it implements and refuses the rest by name; any other `%name(` is text, as the oracle keeps it (T133), and is drawn so in text art |
| N13 | the `Unsupported` message for an `OutOfScope` line | -- | "burl does not draw this yet: ..." | R7 | S10 | FIXED (26bd9083): the message follows the reason (R7) |
| N14 | `HYPHENATED`'s detail text | `Foo-Bar -> Baz` stays a sequence error on 1.2026.3 | the detail says the oracle "stops treating the whole diagram as a sequence diagram" | true on 1.2026.8 without `dot` per `CONFORMANCE.md`, false on this binary (T9), true for the target side (T12) | T9, T12 | FIXED (26bd9083): the detail now says only "quote it; the reference implementation does not read a hyphenated word as one name", true of both sides |

## Open questions

- **Q1 [version] Does `Foo-Bar -> Baz` reclassify?** `CONFORMANCE.md`
  saw 1.2026.8 (native, no `dot`) reclassify and die in
  `GraphvizSolverB`; 1.2026.3 (JVM, `dot` present) reports a sequence
  syntax error (T9). Two variables changed at once. Settle it by running
  T9-T15 on 1.2026.8 with and without `dot`, and on 1.2026.3 with
  `GRAPHVIZ_DOT` pointing nowhere.
- **Q2 [version] Can the ASCII backend draw notes, dividers, delays and
  `ref`?** 1.2026.3 draws them all (T99, T100); `CONFORMANCE.md` says
  1.2026.8 throws `UnsupportedOperationException` from `AsciiBlock`.
  Settle by running T99/T100 on 1.2026.8.
- **Q3 [version] `--no-error-image` under `-pipe`** is a no-op on
  1.2026.3 (T5) and fixed at HEAD (`Pipe.java:86-91`, issue 2820). Which
  release fixed it is not known; settle by running T5 on 1.2026.8.
- **Q4 The commit the oracle was built from, `208af3a`, is not in the
  shallow clone**, so every Java line number is HEAD's. One spot check
  was made against the jar itself (`javap -c` on
  `CommandReturn.class`: the string `Nowhere to return to.` and its
  `CommandExecutionResult.error` call are there). Settle by fetching the
  `v1.2026.3` tag into a separate clone and diffing the files cited here.
- **Q5 Unmeasured messages**: M14, M15, M16, M19, M24-M26, M33, M35-M39,
  M41, M44-M47 and P9 have no transcript. Each row says what would
  trigger it; M15 may be unreachable in practice (T41, T42 reclassify
  first), and that is itself worth a probe with a longer source.
- **Q6 `oracle.sh check` cannot print `exit 200`** (T2). The script is
  not this area's to change; the fix is to capture the status before
  `set -e` sees it, e.g. `run -tutxt -pipe > /dev/null && echo "exit 0" || echo "exit $?"`.
  Until then, read the script's own exit status, not its output.
- **Q7 What should burl do with an empty diagram** (N7)? The oracle's
  three answers (welcome, error, empty class diagram) are not a rule
  anyone would copy. The options are "renderable, draw nothing" (today)
  and "refuse, naming the empty body". A decision, not a measurement.
  **RULED** (coordinator, 2026-09-26): refuse. Done by lane 01 in
  `c415a877` -- one `Unsupported` "empty diagram", `OutOfScope`.
- **Q8 Should burl ignore text outside the frame** (D5), as the oracle
  does? Today it refuses it. A decision.
  **Answered by Paul, 2026-10-12 (quirk 6): reproduce.** burl ignores it.
- **Q9 Can a later factory's error win the merge?** Every error in this
  area reported `Assumed diagram type: sequence`. S4 says a factory that
  reads further scores higher; no probe found a class or activity error
  outscoring the sequence one. Settle with a source the class factory
  reads further into before failing.
- **Q10 Is the three-line mask worth a vocabulary step?** Every message
  scenario here uses four or more lines to dodge it (S4). If the runner
  grows a way to assert "the oracle's message is ...", it must refuse
  three-line sources, or it will assert the egg's `Syntax Error?`.
