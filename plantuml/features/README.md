# Gherkin features for the PlantUML sequence-diagram dialect

One `.feature` file per area of `../formal-spec/`, same numbering. Each
scenario is a claim from the spec, written so that a step-definition
layer in Crystal can run it against `PlantUML.parse` today and against
the renderer later. **The parser scenarios run under `crystal spec`**
(`../spec/features_spec.cr`: a `@parser` scenario, or one tagged none
of `@renderer` `@oracle` `@unmeasured`, runs if its only `When` is
`When it is parsed`; every other scenario is reported pending), and
`features/check.sh` checks the shape of all of them.

## The step vocabulary

Every scenario is built from these steps and no others. A new step is
added here first, with its meaning, or it is not a step.

### Given

```
Given the diagram:
  """
  @startuml
  ...
  @enduml
  """
```
The source, verbatim, in a docstring. This is the only `Given`.

### When

```
When it is parsed
When it is laid out   # renderer scenarios only
When it is run through the oracle   # transcript scenarios
When it is run through the oracle as svg
When it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
When it is run through the oracle in file mode
When it is syntax-checked by the oracle
When it is run through the shard   # the shard's text art (318 slice 11)
```

`run through the oracle` is `oracle.sh utxt` -- pipe mode, ASCII art,
on 1.2026.3 (decision K).
`as svg` is `oracle.sh svg`, pipe mode, on the picture oracle, 1.2026.8
(plan 318's version switch); the oracle's output is then the
contents of the SVG's `<text>` elements, which is where the header,
footer, caption and legend are (utxt does not draw them). `as classic
svg` is `oracle.sh svg-classic`, 1.2026.3's own SVG: without `!pragma
teoz true` that is its classic engine, whose `<g class="message">`
groups 03 reads the parse off. It is parse evidence and never the
target picture, and the geometry steps refuse it; 1.2026.8 ignores the
pragma and draws teoz. `in file
mode` runs the binary on the source saved as a file, `$PLANTUML -tutxt
-o <dir> <file>`, because file mode frames diagrams differently from
pipe mode (`01-lexical-and-frame.md`, G1 against G4); the output is
what it printed plus the list of files it wrote. `syntax-checked` is
`$PLANTUML -syntax -pipe`, whose output's first line names the diagram
type the oracle settled on (`SEQUENCE`, `CLASS`, ...). `the oracle writes ...` steps
read file mode's list of written files. `the diagram is named` reads
`Diagram#name`, the text after `@startuml`; `... is empty` asserts a
field that is set to the empty string (a block with no body), not nil.

### Then, for the parser

```
Then it is renderable
Then it is not renderable
Then it is refused naming "<construct>"           # an Unsupported element with that reason text
Then line <n> is unsupported as "<construct>"
Then there are <n> participants
Then participant "<id>" exists
Then participant "<id>" is a <kind>                # actor|participant|boundary|control|entity|database|collections|queue
Then participant "<id>" is displayed as "<name>"
Then participant "<id>" was declared
Then participant "<id>" was not declared
Then participant "<id>" is in box "<label>"
Then participant "<id>" is in no box               # Participant#box is nil (02)
Then participant "<id>" does not exist             # Diagram#participant? is nil (02)
Then participant "<id>" has order <n>              # Participant#order (02)
Then participant "<id>" has no order               # Participant#order is nil (02)
Then participant "<id>" has stereotype "<text>"    # Participant#stereotype, the text between << and >> (02)
Then participant "<id>" has colour "<colour>"      # Participant#color, verbatim (02)
Then the participants are ordered <id>, <id>, ...
Then there are <n> messages
Then message <n> goes from "<id>" to "<id>"
Then message <n> is labelled "<text>"
Then message <n> has no label
Then message <n> is solid | dotted
Then message <n> points right | left | both ways
Then message <n> has a <normal|thin|none> head
Then message <n> has a <top|bottom> half head        # Head::HalfTop | Head::HalfBottom at the end the message points to (03)
Then message <n> has a <cross|circle> at the <source|target>
Then message <n> is a self-message
Then message <n> starts at the <left|right> edge
Then message <n> ends at the <left|right> edge
Then message <n> activates | deactivates | creates | destroys the target   # the `++`/`--`/`**`/`!!` flag; `--` acts on the SENDER (04)
Then element <n> is a <Note|Ref|GroupStart|GroupElse|GroupEnd|Divider|Spacer|Autonumber|Return|Lifeline|Skinparam|ParticipantDecl|Unsupported|Newpage|PageSetting>
Then element <n> is an <IgnoredNewpage>
Then the lifeline at element <n> <activates|deactivates|destroys|creates> "<id>"   # Lifeline#action and #target
Then the lifeline at element <n> has colour "<colour>"   # Lifeline#color, verbatim
Then the lifeline at element <n> has no colour
Then the return at element <n> is labelled "<text>"   # Return#label
Then the return at element <n> has no label
Then the note at element <n> is placed <left|right|over> "<id>"        # or `over "<id>" and "<id>"`
Then the note at element <n> reads:
  """
  ...
  """
Then the note at element <n> is a <rectangle|hexagon|note>
Then the group at element <n> is a <alt|opt|loop|par|par2|break|critical|group> labelled "<text>"
Then the group at element <n> has second label "<text>"
Then the group at element <n> has no label
Then the else at element <n> is labelled "<text>"
Then the else at element <n> has no label
Then the note at element <n> is placed <left|right> with no participant
Then the note at element <n> has colour "<colour>"
Then the note at element <n> has <n> body <line|lines>   # Note#body_lines: 1 for a one-line note, a block's body-line count; 0 is a block the oracle does not draw (05 T96, T112)
Then the note at element <n> has link "<link>"   # Note#url: the `[[...]]` after the position and colour, verbatim (05 T114)
Then the ref at element <n> is over <id>, <id>, ...   # Ref#participants: each once, in first-written order (05 S11)
Then the ref at element <n> reads:
  """
  ...
  """
Then the ref at element <n> has colour "<colour>"   # Ref#color, verbatim: the colour glued to `ref` (05 G11)
Then the divider at element <n> reads "<text>"
Then the divider at element <n> has no text
Then the newpage at element <n> is titled "<text>"
Then the newpage at element <n> has no title
Then the spacer at element <n> is a <delay|gap> of <n> pixels   # pixels optional
Then the spacer at element <n> is a <delay|gap>
Then the delay at element <n> reads "<text>"
Then the diagram is titled "<text>"
Then the diagram's title reads:
  """
  ...
  """
Then the diagram is named "<name>"
Then the diagram's <title|header|footer|caption> is empty
Then the diagram's <header|footer|caption|legend> is "<text>"
Then the diagram's legend is placed <words>   # the position words its block opener wrote, vertical first: "top left", "bottom", "right" (01, G24, S26)
Then the diagram's legend has no placement    # no position word written: both nil, drawn bottom center (01, T82); a one-line legend takes none (T83)
Then skinparam "<key>" is "<value>"
Then skinparam "<key>" affects layout
Then skinparam "<key>" does not affect layout
Then the footbox is hidden
Then the footbox is shown
Then the autonumber at element <n> <starts at N|steps by N|stops|resumes>
Then the autonumber at element <n> is a <start|stop|resume|inc>   # which of the four commands the line was read as (06-autonumber.md, Grammar)
Then the autonumber format is "<text>"
Then parsing raises "<text>"   # PlantUML.parse raised; the exception message contains <text> (09-errors-and-refusal.md, R8)
```

Ruled for the runner (2026-09-26):

- A head step (`has a <normal|thin|none> head`, `has a <top|bottom> half
  head`) on a message that points both ways reads the arrow's written
  right end, the `to` end.
- `the autonumber format is "<text>"` reads the last `Autonumber` element
  before the end of the diagram.

Added for `05-groups-notes-dividers`:

- `has no label` on a group or an else means `#label` is nil.
- `the else at element <n> is labelled` reads `GroupElse#label`.
- `placed <left|right> with no participant` is `NotePosition::Left` or
  `::Right` with an empty `#participants`: a note against the previous
  element, not against a named column.
- `has colour` on a note is `Note#color`, verbatim.
- `the divider ... has no text` is `Divider#text == ""`.
- `the spacer ... is a <delay|gap>` checks `Spacer#kind` alone.
- `the delay ... reads` is `Spacer#text` of a `Delay`.

Added for `09-errors-and-refusal`:

- `parsing raises "<text>"` means `PlantUML.parse` did not return: it
  raised, and the exception's message contains `<text>`. It exists to pin
  a breach of the rule that the parse is total (R8 in `09`), so a
  scenario using it is a defect report, tagged `@differs`, and is
  rewritten to the refusal it should be once the defect is fixed. When
  it holds, no other `Then` of the scenario can run.

### Then, for the renderer (the folds and the layout; not runnable until the renderer exists)

```
Then message <n> is numbered "<text>"          # the number as drawn: the visible text, creole applied and its markup gone
Then message <n> is not numbered              # the numbering fold gave it no number (autonumber off or stopped)
Then message <n>'s number markup is "<text>"  # the string the fold produced, before creole: the DecimalFormat output, or <b>d.d.d</b> for a dotted number
Then the return at element <n> is numbered "<text>"   # a `return` takes a number but is not a message; addressed by element index
Then participant "<id>" is active from <point> to <point>
Then participant "<id>" has activation depth <n> at message <n>
Then the return at element <n> answers message <n>
Then the return at element <n> answers the return at element <n>
Then the layout is refused naming "<text>"
Then participant "<id>" is created at message <n>
Then participant "<id>" is destroyed at message <n>
Then the group at element <n> encloses messages <n> to <n>
Then the group at element <n> is nested in the group at element <n>
Then the group at element <n> is not closed
Then the else at element <n> belongs to the group at element <n>
Then the note at element <n> is attached to element <n>
Then the note at element <n> is attached to nothing
Then the note at element <n> spans columns "<id>" to "<id>"
Then the columns are, left to right: <id>, <id>, ...
Then message <n> is drawn below message <n>
Then message <n>'s label wraps at <n> characters
Then message <n>'s label is drawn on <n> lines
Then message <n>'s label is aligned <left|center|right>   # where the label sits along its arrow, in page terms (07)
Then message <n>'s label is drawn below its arrow
Then <ref> is left of <ref>                   # 08: the first's right extent <= the second's left extent
Then <ref> is above <ref>                     # 08: the first's bottom <= the second's top
Then <ref> is inside <ref>                    # 08: contained on every axis both have
Then <ref> overlaps <ref>                     # 08: the two x extents intersect
Then <ref> is centred on <ref>                # 08: x centres equal, within half a pixel
Then <ref> is centred <n> pixels right of <ref>   # 08: x centre minus x centre
Then <ref> is <n> pixels right of <ref>       # 08: left x minus left x
Then <ref> is <n> pixels below <ref>          # 08: top y minus top y
Then <ref> is <n> pixels wide
Then <ref> is <n> pixels tall
Then <ref> is drawn
Then <ref> is not drawn
Then the diagram is <n> by <n> pixels         # 08: the canvas, width by height, as the oracle rounds it
Then <ref> is filled "<colour>"                # 07: the shape's fill, as the oracle writes it: "#RRGGBB" or "none"
Then <ref> is stroked "<colour>"               # 07: the shape's stroke colour
Then <ref> is stroked <n> wide                 # 07: the shape's stroke width
Then <ref> is stroked dashed <n>,<n>           # 07: the stroke's dash
Then <ref> is stroked solid                    # 07: no dash
Then <ref> has corners of radius <n>           # 07: rx; 0 when square
Then the text of <ref> is filled "<colour>"    # 07: the ref's text: a head's name, a label, a note's text
Then the text of <ref> is underlined
Then the text of <ref> is not underlined
Then the stereotype of <ref> is filled "<colour>"  # a head's italic stereotype lines (the text of a head is its name)
Then the diagram's background is "<colour>"
Then the diagram has no background             # 07: `BackgroundColor transparent`
```

Added for `07-skinparam-and-style`: `does not affect layout` is
`Skinparam#layout?` false; `the footbox is shown` is `#footbox?` true;
`drawn below its arrow` is the `responseMessageBelowArrow` placement.
`aligned left` means the label
starts near the arrow's left end on the page, whichever way the arrow
points. `sequenceMessageAlign direction` is therefore `left` for a
left-to-right arrow and `right` for a right-to-left one. `drawn on <n>
lines` counts the text lines the label occupies after wrapping.

Added for `08-layout`: the geometry steps. They hold of burl's layout
after `When it is laid out`, and of the oracle's SVG after `When it is
run through the oracle as svg` (read off its geometry, like `draws box`
below). They compare `<ref>`s, each a thing with an x extent, a y
extent, or both:

- `the head of "<id>"`, `the footbox of "<id>"`: the participant's box
  (or glyph and name) in the head row, and its repeat below the body.
- `the lifeline of "<id>"`: an x, and the y span it is drawn over.
- `message <n>'s arrow`: a y, and the x span from the line's start to
  the arrowhead's tip. `message <n>'s label`: the label's box.
  `message <n>'s row`: the message's tile -- the y span A2 of
  `08-layout.md` gives it -- across the whole diagram.
- `the self-loop of message <n>`: the box of the loop's three legs.
- `the activation bar of "<id>" at message <n>`: the innermost bar that
  message meets on that lifeline, at its arrow -- or, for a self-message,
  at its return leg, where a bar it opens starts (A10).
- `the destroy cross of "<id>"`: the cross's box.
- `the note at element <n>`: the drawn outline, not its padded tile.
- `the frame of the group at element <n>`, `the tab of the group at
  element <n>`: the group's border and its label tab.
- `the else line at element <n>`, `the divider at element <n>`: a y, and
  the x span the line is drawn across.
- `the row of element <n>`: that element's tile's y span.
- `the left edge of the diagram`, `the top edge of the diagram`: the
  content's border, inside the canvas margin.
- `the left edge of <ref>`, `the right edge of <ref>`, `the top of
  <ref>`, `the bottom of <ref>`: one side of a ref, as a point.

Added for 07's cosmetic rows (plan 318 slice 8): the paint steps. They
read how a base `<ref>` is painted (an edge has no paint), on the
oracle's SVG and on the shard's, through the same shapes the geometry
steps read for that ref; and on the layout, from the paint the shard
resolves (`Skin`) until the display list carries paint itself. A
colour is written exactly as the oracle writes it, `"#RRGGBB"` or
`"none"`, so a step compares the drawn value and never a name. A
group's frame is filled by its body (`sequenceGroupBodyBackgroundColor`),
`"none"` without one. A ref whose shapes disagree on a field fails
naming both values.

A point is left of, above, inside a thing when it is not beyond it: the
comparisons are `<=`. `is drawn` / `is not drawn` say whether the ref
exists on the picture at all (a footbox under `hide footbox`, a
destroy cross). Pixel values from the oracle are its own, at three
decimals, and hold for burl only where `08-layout.md` §8.15 names the
constant as a value of the language (`||45||`, the default gap 25)
rather than of the oracle's font or theme; a scenario that asserts a
theme or font pixel is `@oracle`.

A `<point>` is `message <n>`, `the return at element <n>`, `the start` (an
activation raised before any message, drawn from the top of the lifeline)
or `the end` (a bar never closed, drawn to the bottom). "Active from P to
Q" names one activation bar: it opens at P and the event that closes it is
attached to Q. "Depth <n> at message <n>" is the number of bars the
message's arrow meets on that lifeline: activations the message raises
count, deactivations it raises do not (`04-lifelines-and-activation.md`,
*The depth fold*). A renderer scenario that says "message <n>" counts
`Message` elements only, as `Diagram#messages` does; a `return` is named by
its element index. "The layout is refused" is the activation fold's
refusal of a diagram the oracle exits 200 on; the text is the construct
the refusal names. Since plan 193's slice 4 the parser runs that same
fold and records its refusal as an `Unsupported` whose detail starts with
`ActivationFold::REFUSAL_DETAIL`, so such a diagram is also not
renderable; the step holds when either the fold's own result or that
`Unsupported` names the construct.

The group and note folds (`05-groups-notes-dividers.md`, *The group
fold*):

- **`is not closed`**: no `GroupEnd` paired with that `GroupStart`
  before the end of the stream.
- **`belongs to the group`**: the `GroupElse` separates branches of the
  group that `GroupStart` opened. That group is the innermost one open
  at the else.
- **`attached to element <n>`**: the element an arrow note
  (`note left :` / `note right :`) is drawn against. It is the last
  message, `return`, `ref`, `GroupElse` or `GroupEnd` before the note,
  looking back past every other element (`05` S20; T101 for `return`).
  A note whose anchor is a `GroupElse` is refused by the parser (D32,
  T102), so a parsed diagram never attaches one there.
- **`attached to nothing`**: there was no such element, and the note is
  not drawn.


### Then, for the oracle

```
Then the oracle exits <n>
Then the oracle reports a syntax error on line <n>
Then the oracle reports "<message>" on line <n>
Then the oracle draws, left to right: <name>, <name>, ...
Then the oracle draws box "<label>" around <name>, <name>, ...     # svg only (02)
Then the oracle draws an unlabelled box around <name>, <name>, ... # svg only (02)
Then the oracle's output contains "<text>"
Then the oracle's output does not contain "<text>"
Then the oracle writes <n> files
Then the oracle writes a file named "<name>"
Then the oracle's output matches transcript <n> of <NN-area.md>
```

`reports a syntax error on line <n>` is `09-errors-and-refusal.md`'s S3
definition (Paul, 2026-10-04: "Adopt S3 in README"): the oracle exits
200 and its `ERROR` report's position plus one is `<n>`, whatever the
message. Two consequences of S3 a scenario must allow for:

- **Only the first failure is reported.** The sequence factory stops at
  the first bad line, so a source with two bad lines names only the
  first (09, G4, T51).
- **Pipe mode wraps an unframed source.** A source with no `@startuml`
  gets one added above it (09, G2), so its first line is position 1,
  not 0 (T26). For a framed source, `<n>` is the bad line's number in
  the file, counting `@startuml` as line 1. For an unframed source it is
  one more than that, because the added `@startuml` is counted. The
  `[From string (line N)]` banner counts the same way, so it agrees with
  `<n>` in both cases. Measured 2026-10-04 on 1.2026.3 with
  `autonumber 1 1 1` on file line 3 of a framed source and file line 2
  of an unframed one: both report position 2 and banner line 3.

`reports "<message>" on line <n>` is an exit-200 refusal whose banner
names line `<n>` (counting `@startuml` as line 1, as the oracle's
`[From string (line N)]` does) and whose message contains `<message>`,
for the refusals that are not `Syntax Error?` (`Cannot create group`,
`Use 'across' instead of 'accross'`, ...).

`draws box "<label>" around ...` (added for `02-participants`) reads the
SVG's geometry, not its text: some `box` frame whose label is `<label>`
spans, on the x axis, the heads of exactly the named participants and no
others. `an unlabelled box` is a frame with no label text. utxt does not
draw boxes at all, so both need `as svg`. Two frames with the same label
are two boxes, and the step holds if either one matches.

Ruled for the oracle runner (2026-10-04, plan 193 decision D;
`../spec/oracle_features.cr`, `../spec/gherkin/oracle_steps.cr`):

- **A scenario is the oracle runner's when one of its `When`s is an
  oracle `When`**, whatever its tags. The parser runner keeps reporting
  the same scenarios as pending.
- `draws, left to right` and `draws box` read the SVG whatever the
  `When` was: participants are ordered by their lifeline's x, each named
  by its head's texts joined with a space (a two-line name reads as
  one). utxt would need an actor's glyph parsed out of ASCII art.
- `the oracle's output` is stdout then stderr for utxt, syntax and file
  modes (file mode adds the names of the files it wrote), and the
  `<text>` contents for svg.
- `reports a syntax error on line <n>` is defined with the vocabulary
  above (S3): exit 200 and an `ERROR` report whose position plus one is
  `<n>`, whatever its message.
  `reports "<message>" on line <n>` reads the `[From string (line N)]`
  banner, and **refuses a three-line source** unless the message is
  `Syntax Error?`, because the easter-egg factory answers those
  (`09-errors-and-refusal.md`, Q10).
- `matches transcript <n> of <NN-area.md>` checks every claim of that
  transcript the runner can read: its source against the docstring, its
  exit codes, and each fence (utxt pictures with `[...]` elisions, utxt
  fragments, and the six SVG reductions the areas wrote). A fence it
  cannot read makes the scenario pending, with the fence named. Prose
  beyond those patterns is not read. The list is in
  `../spec/gherkin/oracle_transcript.cr`.
- The geometry steps (every `<ref>` line, `the diagram is <n> by <n>
  pixels`, `message <n>'s label is drawn on <n> lines`) are defined
  once, in `../spec/gherkin/geometry_steps.cr`, against a picture. The
  oracle's picture is its SVG under `as svg`
  (`../spec/gherkin/oracle_geometry.cr`), and the renderer will hand
  the same definitions its layout. Teoz SVG is flat, so each ref kind
  has one written recovery rule, citing the 08 transcript it was read
  from. A ref drawn nowhere is pending, with the reason named: a
  message's or divider's row (08 derived those from A5), and a glyph
  kind's head size (its preferred size; T14).

### Then, for the shard

```
Then the shard's output matches transcript <n> of <NN-area.md>
Then the shard's output contains "<text>"
```

Added for plan 318 slice 11 (2026-10-05). `When it is run through the
shard` draws the diagram with the shard's text art (`PlantUML::Txt`),
the shard's `-tutxt`: the 1.2026.3 classic engine's layout, which that
build uses for utxt whatever the teoz pragma says. **The shard's output**
is the lines of every page it drew, in order. A diagram the text art
does not draw yet makes the step pending, naming the construct, never
failing. `When it is run through the shard as svg` is reserved for the
shard's SVG renderer and is not this step.

`matches transcript <n> of <NN-area.md>` reads the transcript's utxt
claims only, the way `Then the oracle's output matches transcript` reads
them: its source against the docstring; each utxt picture line for line
with `[...]` elisions; each fragment line by line, in order, each
contained in a line of the output; each prose `` row `<text>` ``
contained in some line. Exit codes, stderr and the SVG reductions are
claims about the oracle's runs and are not read. A transcript with none
of the three utxt claims makes the scenario pending, saying so.
`contains "<text>"` holds when some line of the shard's output contains
`<text>`.

`../spec/shard_features_spec.cr` runs these. It also runs **the utxt
arm**: every scenario whose one `When` is `run through the oracle` (or
`as svg`) and that says `the oracle's output matches transcript` runs a
second time there, with `run through the shard` and `the shard's output
matches transcript` in the oracle steps' places. Its other `Then`s are
not run. The arm needs no oracle binary, so it runs under
`plantumlChecks.plantuml-spec`.

## Tags

- `@parser` -- runnable against `PlantUML.parse` as it stands.
- `@renderer` -- needs the renderer; the scenario is the acceptance test for it.
- `@oracle` -- reproduces a transcript; runs under `plantumlChecks.plantuml-oracle`, against the pinned binary.
- `@unmeasured` -- the spec sentence behind it says UNMEASURED; the scenario is a hypothesis.
- `@differs` -- burl deliberately departs from the oracle here; the scenario asserts burl's behaviour and the spec's *Where burl differs* row says why.
- `@defect` -- burl's parser is WRONG here and nobody chose it: the scenario asserts today's behaviour so that fixing the parser flips exactly one scenario, and a sibling `@oracle` scenario asserts the right answer. The nine areas were written before this tag existed and mark these with `@differs` plus a `# DEFECT` comment; retagging them is the first task of the plan's slice 3.

A scenario with no runnability tag -- none of `@parser`, `@renderer`,
`@oracle`, `@unmeasured`, as with a `@differs` or `@defect` scenario
that does not also say `@parser` -- runs against the parser.

## Rules for writing

- One scenario, one claim. The scenario title is the claim in one
  sentence, in the present tense.
- The docstring is the whole source, runnable as-is through `oracle.sh`.
- Every `@parser` scenario names an element or message by its 1-based
  index in the parsed stream; say which numbering you mean and stick to
  it (messages count only messages; elements count everything).
- A scenario that mirrors a `CONFORMANCE.md` row names that row's
  example in a comment above it, so the two stay reconcilable.
- Every transcript-backed scenario cites the transcript number.
