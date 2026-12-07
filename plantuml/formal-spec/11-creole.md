# 11. Creole: the markup inside a text, in the subset C4 uses

Source: PlantUML `1.2026.8 / 149874a [2026-09-05 15:59:17 UTC]`, the
release the pictures target, run as `plantuml-1.2026.8.jar` (sha256
`5e1ecfa8…c462`) with `-tsvg -pipe`, under the nix oracle's
`openjdk-21.0.12+8` and `fonts.conf`, through `~/.claude/burl-heavyslot.sh`.
The Java is read at `149874a1bb2b64c42889d7178cb89f6647ac14bc` of
plantuml/plantuml, fetched file by file with `gh api`: the
`klimt/creole` package, `klimt/font/FontStyle.java`, the
`com/plantuml/ubrex` matcher and `klimt/drawing/svg/SvgGraphics.java`.
Measured 2026-10-16 by burl-44 for plan 318's RND-2 (note 529), unit
CR-0: spec only, nothing drawn yet.

**Scope.** C4_Sequence's expansion (09 S12) writes five creole forms, in
four places. The forms are `**bold**`, `//italic//`, `<size:N>…</size>`,
`\n`, and an `==` heading line. The places are message labels,
multi-line participant displays (`participant c1 <<container>> [` …
`]`), box titles and notes (note 529, *What C4 needs*). This area
specifies those forms in those places, and the edges a parser meets
around them. Everything else creole can do (underline, strike-through,
colour, fonts, images, icons, tables, bullets, links) is
pane 8's census, 09's creolegap transcript, and stays refused by name.

One form outside C4's subset is drawn as well: an OpenIconic icon,
`<&name>`, in a label and in a note (S13, T13). It was the only refusal
standing between 182 pop25013 sources and a drawing (lane-puml-openiconic,
2026-11-07, on `c632a0d5`). An icon anywhere else stays refused by name.

Three more are drawn in notes, and the first two in labels too: an
underline, `<u>`; a `~` that 1.2026.8 draws as written; and in a note a
whole line `--title--`, which is a rule with a title (S14, T14). Between
them they stood between 74 pop25013 sources, burl-ff's `u11n` set, and a
drawing (lane-puml-notecreole, 2026-11-07, on `031b8c89`).

This area says how each run is laid out and emitted. How a glyph is
drawn inside a run is area 10's.

## Grammar

**G1. A text is split into lines first.** In a label, a note, a
participant name and a box title, `\n` ends a line (03's `\n` in labels;
`Display`). Measured here in labels and box titles (T4, T9), and by
burl-ff for notes and names (T10: `q1`, `q2`), each with S5's step. In
a multi-line display, each source line between `[` and `]` is a line. Each line is then read on its own: nothing below spans
two lines (T4, T8).

**G2. Each line has a type, decided before any run is read**
(`legacy/CreoleStripeSimpleParser.java:66-157`, tried in this order):
1. `--X--`: a horizontal rule with a title (`:92-97`);
2. `==X==`: a horizontal rule with a title, `=` style (`:99-104`). So
   `== Name ==` in a display is a titled rule, **not** a heading (T8,
   `D-title`);
3. `===…==`: a rule with no title (`:105-110`);
4. `..X..`: a dotted rule (`:112-117`);
5. in FULL mode only, `*`, then text: a bullet line, whose depth is the
   number of `*` less one (`:119-126`). **This is why `**open` with no
   closing `**` is not bold.** It is a depth-1 bullet: the text `open`,
   plain, indented 16, after a 3.5 × 3.5 square (T3 `L-unc`, T6 `N-unc`,
   T7 `P-unc`). `** **` is a depth-1 bullet whose text is `**` (T3,
   `L-sp4`). **Depth 0** (one `*`: `*open`, `* open`) draws a filled
   circle of radius 2.5, centred 5.5 right of the text's left, and
   the text 12 right of it (T10: `b2`, `b3`);
6. in FULL mode, `*` and whitespace: also a bullet (`:129-136`);
7. in FULL mode, `#`: a numbered list (`:139-146`);
8. `=` then text: **a heading**, of order (number of `=`) − 1
   (`:149-154`);
9. anything else: a normal line.

Every place in this area is FULL mode: bullets are read in labels,
self-message labels, notes and participant names (T3, T5, T6, T7), and
in multi-line displays and box titles (T10: `q3`, a depth-1 square
then a depth-0 circle in one display; `b9`, a depth-1 square in a box
title).

**G3. Within a line, runs.** `StripeSimple.modifyStripe`
(`legacy/StripeSimple.java`) walks the line. At each position it asks
each command in the order `CommandCreoleBuilder` registered it
(`legacy/CommandCreoleBuilder.java:76-119`), takes the first that
matches there, and lets it consume its text. A position no command
matches is plain text. The order begins: bold (`**`, `<b>…</b>`, `<b>`
to the end), italic (`//`, `<i>…</i>`, `<i>`), plain, underline,
strike-through, wave, back colour, then `<size>`, `<color>`. The text a
style command consumes is read again with the same commands, so runs
nest (`**//bi//**`, `**a <size:12>b</size> c**`; T1, T2).

**G4. Bold and italic.** `CommandCreoleStyle.createCreole`
(`command/CommandCreoleStyle.java:68-70`) builds the UBrex pattern
*marker*, `〶$V=〄+〴.->〘`*marker*`〙`, with the markers `**` and `//`
(`klimt/font/FontStyle.java:207-221`). `〄+ X -> Y` is
`ChallengeOneOrMoreUpToOldVersion` (`com/plantuml/ubrex/AtomicParser.java:166-197`):
one or more `X`, stopping at the **first** place `Y` matches. Here `X`
is any character. So a pair is the marker, **at least one character**,
and the **first** following marker:
- `**a**b**c**` is bold `a`, plain `b`, bold `c` (T2, `L-seq`);
- an unclosed `**` that does not begin the line is plain text (G5);
- one that begins the line is a bullet (G2).

`<b>…</b>` and `<i>…</i>` are the same style (`createLegacy`), and a
`<b>` with no close holds to the end of the line (`createLegacyEol`;
T1, `L-html`, `L-eolb`).

**G5. Size.** `<size:N>…</size>` and `<size N>…</size>`, N decimal
digits, with optional spaces before `>`
(`command/CommandCreoleSizeChange.java:56`,
`command/Splitter.java:53`). The close is lazy. With no `</size>`, the
size holds to the end of the line (`:57`; T3, `L-uncs`).

**G6. Headings** (`legacy/StripeSimple.java:199-210`):

| line | order | font |
|---|---|---|
| `= X` | 0 | 4 pt bigger, bold |
| `== X` | 1 | 2 pt bigger, bold |
| `=== X` | 2 | 1 pt bigger, bold |
| `==== X` and more | 3+ | italic, same size, not bold |

The heading's text is trimmed (`StringUtils.trin`) of the characters up
to U+0020 alone, as Java's `trim` is: an NBSP at either end is kept, so
`= h<U+00A0>` draws `h<U+00A0>`, 15.457 bold at 17 in a box title (T12
`k1`; burl-ff's r0826 and r0166 in a display). *Correction, 2026-10-16:*
the shard trimmed every Unicode blank there until CR-4.

**A command's run inside a heading is bumped again** by the heading's
increment: `= h**b**` in a display draws `h` at 18 and `b` at 22,
`== h<size:18>s</size>` draws `s` at 20, and `== h<b>x</b>` in a note
draws `x` at 17 (1.2026.8, 2026-10-16; `x1`-`x4` on note 37). CR-3 drew
those runs at the heading's size, a wrong picture in names until CR-4,
which refuses a heading with markup in it by name ("creole inside a
heading in a ..."): how the bump nests is unmeasured. "Bigger" is
relative to the place's own size: 14 in a participant display gives 18,
16 and 15 (T8: `D-h1`, `D-h2`, `D-h3`), and 13 in a note gives 15 for
`==` (T6, `N-h2`). A note with all four gives 17 bold, 15 bold, 14 bold
and 13 italic (T10, `h1`).

## Semantics

**S1. One `<text>` per run.** A run is the text one command consumes (G3),
or a stretch of plain text between commands, within one line. Two
commands of one style side by side are two runs, not one:
`x**a****b**` draws bold `a` and bold `b` (burl-ff's `p6`, 1.2026.8,
2026-10-16). *Correction:* this line first said "a maximal stretch of one
style", which would merge them. 1.2026.8 emits each run as one `<text>`:
- `font-weight="700"` for bold;
- `font-style="italic"` for italic;
- `font-size` for the run's size.

A run is **not** split into words: `**Submits credentials to**` is one
`<text>`, 144.261 wide (note 529's probe `l5`). Under a wrap width it
is: S16. *Correction to note 529:*
it said 1.2026.8 "splits a bold label into one text per word". That was
recalled, not measured, and is wrong.

**S2. `textLength` is written only for a run of more than one UTF-16
unit.** `SvgGraphics.java:700-705`: `if (text.length() > 1 && …)
setAttribute("textLength", …)`. Every one-character run has none, and
every longer run has one (T2: `a`, `d`, `b`, `" "`). This is not about
runs sitting side by side.

**S3. Widths are the shard's existing measure.**
- Bold is synthetic, from the regular face: size/32 per non-blank glyph.
- Italic uses the italic face's own advances.
- Each run is measured at its own size.

Checked against the oracle's positions with `TableMeasure`
(`render/metrics.cr`), at three decimals:
- bold `b c` 18.428, bold `b ` 11.781, plain `a ` 10.673;
- italic `italic` 27.651;
- a 16-pt bold heading, `Heading two`, 100.744;
- 12-pt bold `b` 7.755.

**Bold italic is not italic plus synthetic bold.** `it` is 8.86 in the
oracle and 8.483 by that rule; `bi` is 12.162 against 11.694. It is
UNMEASURED which face Java uses. C4's subset produces bold italic only
as an italic run inside a box title (G9), where it is refused until
measured.

**S4. Where a run starts.**
- The runs of a line follow one another: each run's x is the previous
  run's x plus the previous run's **whole** width, its spaces included.
- The **emitted** text drops the run's leading and trailing ASCII
  spaces, and its x moves right past the leading ones, measured at the
  run's own size and style.
- **A run that is only ASCII spaces is emitted with each space as
  U+00A0** (bytes `C2 A0`), at the next x: `**b** //i//` gives a plain
  one-NBSP run (T2, `L-sp3`), `x** **y` a bold one-NBSP run, and
  `x**   **y` a bold three-NBSP run with `textLength` 10.14 (T10: `t5`,
  `s5`). *Correction, 2026-10-16:* this line first said such a run "is
  emitted as it is: `\" \"`". burl-ff found the byte is U+00A0; the
  transcripts below always held it, and only this sentence misread it.
- **An NBSP in the source at a run's edge is kept**, in the text and in
  `textLength`: `x**b<U+00A0>**y` emits bold `b<U+00A0>`, 11.781, the
  same as bold `b ` measures, where `x**b **y` emits `b` (T10: `n1`,
  `n2`, `n3`).

From T2 (`L-sp1`, `L-sp2`, `L-sp3`, `L-nest`), each checked to the
thousandth:
- `**b **x`: bold `b ` is 11.781 wide, and `x` starts there;
- `x** b**`: `x` is 6.877 wide, and `b` starts 3.380 further on, past
  the bold run's own leading space;
- `**b** //i//`: bold `b` (8.401), then a one-NBSP run (3.380), then
  italic `i`.

**S5. Lines.** The first line's baseline is where a one-line text's
would be. Each next line's baseline is the previous line's baseline,
plus the previous line's largest descent, plus this line's largest
ascent, at each run's size (Noto Sans `hhea`: ascent 1.069 em, descent
0.293 em). Checked:
- 13 then 12 pt: 69.965 → 86.602 (T4, `L-nlsz`);
- 13, 18, 13 pt: 69.965 → 93.016 → 112.187 (`L-nl3`).

The element grows by the sum of its line heights: a label's row, a
note's body, a head.

**S6. Sizes within one line align at their descent.** A 12-pt run in a
13-pt line sits with its descent on the line's: its baseline is 0.293
lower, 70.258 against 69.965 (T2, `L-nest`).

*Amended 2026-11-08 (lane-puml-tinysize; T24): every run of text is at
least 10 high, and the runs of a line align at their bottoms.* Read at
149874a, not traced: `AtomText.calculateDimensionSlow` makes a run's
height `if (h < 10) h = 10;` (`klimt/creole/legacy/AtomText.java:179-181`),
`Sea.doAlign` stands every run of a line on one bottom by that height
(`klimt/creole/Sea.java:72-80`), and `AtomText.drawU` draws the text its
ascent below the run's top (`AtomText.java:211-215`). At Noto Sans's 1.362
per point, a run under about 7.34 points (10 / 1.362) is 10 high, so:

- its baseline is its ascent below a top 10 above the line's bottom, which
  is above the descent's: `<size:6>` in a 13-pt label is on 70.188, not
  72.016, and `<size:1>` on 64.843, not 73.481;
- a line of such runs alone is 10 high, not 1.362 per point: `A -> B :
  <size:5>tiny</size>` makes the canvas 131, not 127;
- a line holds as much height as its tallest run, so a run under 10 high
  beside larger text moves nothing else.

It is the same in every place a line is drawn: a message's label of
each kind, a note of each kind, a participant's name (`"<size:5>P</size>"`
on 31.413 beside a 14-pt name on 31.966), a box title, a legend cell
(S21), and text in a small skinparam font (`arrowFontSize 5`). The 10 is
points, whatever the line's size: at 30 points `<size:7>` is on 94.411,
10 − 7.483 above the line's bottom. Before this, a smaller run sat on the
line's descent whatever its size, which drew sizes under about 7.34
lower than 1.2026.8.

**S7. Each place keeps its own base size and alignment.**
- **Labels** (messages and self-messages): 13 pt, left-aligned at the
  label's x.
- **Notes**: 13 pt, left-aligned.
- **Participant names and displays**: 14 pt. **Lines are centred**:
  - each line's x is the head's left + 7 + (widest line − this line)/2;
  - the head is the widest line + 14 wide;
  - the head's height follows S5 (T7, T8).
- **Box titles**: 13 pt, **bold throughout**, so an italic run there is
  bold italic (S3); one block centred in the box, its lines left-aligned
  in it (S11). *Correction, 2026-10-16:* this line said "left-aligned
  (T9)", read off titles that were their box's widest part.

**S8. A stereotype above a display.** `participant c1 <<container>> [`
draws `«container»` (italic, 14 pt) as a line above the display's first
line, and the head grows by that line (71.204 against 52.136), unless
`hide stereotype` is set (T8: `D-st`, `D-sthide`). C4 sets it in some
diagrams and not others: `c4-bank`'s expansion has it, `c4-min`'s does
not.

**S9. A display is `participant`'s alone; a `\n` name is every kind's.**
`CommandParticipantMultilines` takes `participant` and no other keyword
(`sequencediagram/command/CommandParticipantMultilines.java:76`, and
`executeNow` makes a PARTICIPANT whatever it read). `actor c1 [` ... `]`
is not a sequence diagram at all: 1.2026.8 reads it as a description
diagram's element (its SVG's `data-diagram-type` is CLASS, for all seven
other kinds; T11). *Correction, 2026-10-16:* this paragraph first said an
actor's or a database's display is drawn under its glyph, from T8's
`D-actor` and `D-db`, which were class diagrams and not glyph heads. A
quoted name with `\n` is a sequence diagram in every kind, and each kind
stacks its lines as one block: centred in a box kind's head, and in a
glyph kind each line centred on the lifeline (T11: `*-v9`, `*-w1`).

**S10. A head of several lines** (CR-3; T11):
- Its lines are its stereotype's, then the display's or the name's, each
  read as a label's line is (S1-S6), and headings with them (G6). An empty
  line is one blank in its line's font, drawn U+00A0 (`v8`; `= ` alone
  draws an 18-point bold blank).
- The text block is as tall as its lines' heights summed (each line its
  largest ascent plus largest descent) and as wide as its widest line.
  The head is sized from the block as a one-line name's is: a box kind
  14 wider and 14 taller (52.136 for two 14-point lines, 71.204 with a
  stereotype line above a 16 and a 12, 49.412 for 14 and 12), a glyph
  kind the block under its glyph.
- A `[` or `]` that is not doubled is text in a name or a label (`[Tech]`,
  `a [b] c`, `x ]y[`, `[b`), where `[[x]]` is a link and stays refused.
- Not drawn, by name: a rule line (`== H ==`, 1.2026.8 draws a title and
  a line), bold italic (a heading with `//` inside), and a bullet line.

**S11. A box title** (CR-4; T12):
- Its lines are split at `\n` and read as a label's line is (S1-S6), with
  headings (G6), at the title's size (13, or `defaultFontSize`), and **bold
  throughout**: a heading of order 4 or more is bold italic, as `//` is,
  and refused (S3).
- The title is one block as wide as its widest line and as tall as its
  lines (S5). The block is **centred in the box, its lines left-aligned in
  it**: `box "a\n lead"` over a box wider than both draws `a` at 41.255 and
  `lead` at 44.635, 3.38 further in (`u03`). When the title is the box's
  widest part the block's left is the box's x + 12, which T9 read as
  "left-aligned".
- **Blanks are a label's (S4), per run.** A run's ASCII blanks count in
  the title's width; the drawn text drops them at either end, its x moved
  past the leading ones: `" lead"` draws `lead` at 31.38 in a 54.979 box,
  where `"lead"` is 51.599 (`t01`). A run of blanks alone is that many
  U+00A0 (`"   "`, three, 10.14; `t05`). An NBSP or an em space in the
  source is kept (`t08`, `t09`, `t13`). A blank before `* a` or `= h`
  makes it text, not a bullet or a heading (`t04`, `u05`).
- What 1.2026.8 reads as markup in a box title is narrower than
  elsewhere (`DiagramChecks.box_title_creole?`, creolegap): a run's text
  left once the subset is read is refused only by that rule, so `a # b`,
  `C:\dir` and `a < b > c` stay drawn as written.
- An unquoted title is trimmed as Java's `trim` trims, of characters up
  to U+0020 alone: `box = h<U+00A0>` keeps its NBSP, as the quoted form
  does (burl-ff's CR-4 pass, 2026-10-16).
- Not drawn, by name: a `~` escape (`~**not**` draws `**not**` as
  written, bold, which no run here reads; burl-ff's CR-4 pass), bold
  italic, a bullet, a rule (`====`), `\\`
  (`a\\n b` is one line to 1.2026.8, drawn as written; split at its `\n`
  it would be two), and every form `box_title_creole?` reads.

**S12. A note** (CR-4; T12):
- Its lines are read as a label's (S1-S6), with headings (G6), at 13 pt,
  left-aligned at the text's left, each as tall as its runs (S5): a 20-pt
  line moves the next 25.19 down (`q04`).
- **A block note's lines are its real line breaks alone**: a `\n`
  written in a block's line is text in 1.2026.8, not a break, where in
  `note over A : a\nb` it breaks. Read as text, it is an escape and
  refused by name; until CR-4 the shard broke it there, a wrong picture
  in every block note on master (burl-ff's CR-4 pass, 2026-10-16).
- A note whose lines are all plain is drawn as before, as written (05
  D25, u59, the tab rule). Creole beside a tab, under `wrapWidth` and
  under `defaultTextAlignment center` is unmeasured and refused by name.
- **Headings are read as in a name**, at a line's start. A line of `=`s
  alone is not a heading in a note: `==`, `===` and `====` draw nothing
  and leave a gap (`n2`), and are refused as a separator. A blank before
  `=` follows a rule of its own (` = h` after `\n` is a heading, ` ==`
  text) and stays refused. `====x y====` and `=== h====` are a rule with
  a title in a note, where a display reads them as a heading, and are
  refused as a separator. `==a` is an order-2 heading of `a`, `= =` an
  order-1 heading of `=` (`n6`, `n7`), in a note, a box title and a name
  alike.
- Not drawn, by name: struck text (`x--y--z`, which 1.2026.8 draws in
  three runs), a note's separators (`--`, `..`; a rule with a title,
  `--title--`, is drawn by S14), a bullet, bold italic,
  and a combining mark beside markup (`e`, U+0301, `**x**` is written
  decomposed in a note and a box title, where a label's bold run is
  composed; why is not understood).

**Bold adds nothing for an invisible format character.** Synthetic bold
widens each glyph that is not blank or a mark by size/32; 1.2026.8 does
not widen a Cf: `x`, U+200B, `y` is 14.32 bold at 13 pt, the bold `xy`
alone, and `x`, U+2060, `y` 22.12. That holds for every Cf Noto Sans has
an advance for but U+00AD, whose glyph is visible (18.912, widened).
Measured on box titles (burl-p8's probes, plantuml.burl note 36).

**`<b>` or `<i>` with nothing after it is text** in every place: `x<b>`
draws as written (`v00`; in a label too). Until CR-4 the reader made it an
empty bold run and dropped it, a wrong picture in a label since CR-1+2;
it is now refused there by the escape rule, as `<` is.

**S13. An OpenIconic icon** (lane-puml-openiconic; T13). The Java is
`CommandCreoleOpenIcon`, `AtomOpenIconic`, and `OpenIconic` with its
`SvgPath`, at `149874a`.
- **The form.** `Splitter.openiconPattern`: `<`, an optional `#colour`,
  `&`, a name of `[-\w]+`, an optional scale or colour (`{scale=2}`,
  `*2`, `,color=blue`), and `>`. It is a command like `**` (G3), tried
  after bold, italic and size, so it may sit inside a styled run and on
  any line of a label or a note. The shard draws the bare `<&name>`
  only. A colour or a scale is refused by name ("an OpenIconic icon with
  a colour or a scale in a label"), and so is an icon in a title, header,
  footer, caption, participant name, box title, group or else label, or
  divider ("an OpenIconic icon in a group label"). No pop25013 source
  has either.
- **The set.** 223 icons, each an 8 x 8 SVG path under the jar's
  `openiconic/` (the same bytes in 1.2026.3, under
  `net/sourceforge/plantuml/openiconic/data/`). The jar rewrites each path
  before drawing it: relative to absolute, `h` and `v` to lines, `s` to a
  cubic whose first control point is the jar's own, and a `translate` on
  73 of them added to every point. `render/openiconic.cr` is that rewrite,
  generated from the jar by `tools/openiconic/Dump.java`, and the
  `plantuml-oracle` check regenerates it. A name is looked up exactly:
  `<&Star>` and `<&nosuchicon>` draw nothing and take no width (`p24`,
  `p11`), and a line left with nothing is one U+00A0 (`p19`).
- **The size.** The factor is the run's font size / 12 (13 / 12 at a
  label's 13 points): 24 points gives 2 (`p04`), `arrowFontSize 20`
  gives 5 / 3 (`p15`). The icon is 8 factors square, and takes 8
  factors plus 2 of the line, 1 of margin each side (`withMargin(1, 0)`):
  10.667 at 13 points, so `<&star> icon` draws `icon` at 28.473 +
  10.667 + a space's 3.38 (`p01`). Bold and italic do not change it
  (`p03`, `p33`).
- **The height.** `Sea.doAlign` places every atom of a line by its own
  starting altitude: a text run's bottom on the line's zero, and an
  icon's box from 11 factors above that zero to 3 above it
  (`getStartingAltitude` is -3 factors). So beside text the icon's top
  is 8.108 above a 13-point baseline and its bottom 0.559 below it, and
  a line of text is no taller for it. A line of icons alone has no text
  and is the icons' height: `A -> B : <&star>` is 8.667 tall, 9.04 less
  than a line of text (`p12`, `p27`, `p28`), and with two sizes it runs
  from the larger icon's top to the smaller one's bottom (`p22`).
- **The paint.** A path filled in the run's font colour (`p34`, `p35`)
  with no stroke, its `Z`s left out, because `SvgGraphics.svgPath` writes
  nothing for a close. An arc is written as `A` (`beaker`, `p18`; 21 of
  the 223 icons have one).
- **A numbered label.** The number is centred on the label's lines as
  before when each line has text (`p20`, `p29`). A line of icons alone
  is centred on the number's line instead (`p21`: the star's top at
  60.588, not 56.068), a rule the shard does not draw, so it is refused
  by name ("an OpenIconic icon alone on a line of a numbered label").
- **PNG and PDF** draw an icon as the path it is. They do not draw an
  arc yet, so an icon with one is refused there by name ("the OpenIconic
  icon <&beaker>, whose path has an arc"); the SVG draws it.
- **Text art** (1.2026.3) writes `<&star>` as written, as the shard's
  text art already does, byte for byte (`p01`, `p02`, `p09`, `p12`).

**S14. An underline, a literal `~`, and a note's rule with a title**
(lane-puml-notecreole; T14). The three creole forms burl-ff's `u11n` set
writes in notes, 74 pop25013 sources between them:
`note over B : <b>b</b> <u>u</u>` (28), `note over A : ~escaped` (23)
and `note over A, B : --strike--` (23).

- **`<u>…</u>` is a run underlined**, written `text-decoration="underline"`
  and otherwise a plain run: the same width, no `textLength` for one
  character, as S2 says. It reads as `<b>` does (S1, G4): any case, open
  to the line's end, `x<u>` as written, and it nests with bold either
  way. The builder registers it after italic and before size
  (`CommandCreoleBuilder.java:80-89`). Drawn in a note of each shape
  and side, and in the label of a message, a self-message, a return, a
  found and a lost message. Refused by name everywhere else (a group
  label, a participant name, a divider, a ref), where it is unmeasured.
  `<u></u>` with nothing inside is refused by name in every place:
  1.2026.8 reads it as `<u>` open to the line's end, and draws `</u>`
  and the rest underlined (burl-support-3, 2026-11-07, six places; the
  Java read at `CommandCreoleStyle.java:73-80`). `<u> </u>` is an
  underlined blank, drawn.
- **A `~` before a letter, a digit, a blank, another `~` or a `|`, or
  last on its line, is drawn as written**: `~escaped`, `~a`, `~1`,
  `x ~ a`, `~~`, `a~`. Before any other punctuation it is an escape, and
  1.2026.8 drops it and draws the next character as written: `~*x*`
  draws `*x*`, `a~.` draws `a.`, `~**b**` draws `**b**`. That is the box
  title's rule (S11), and notes and labels agree with it on all 15 forms
  probed. No run here draws an escape, so a line holding one is refused
  by name, as is a closed `~~x~~`. Which `~` is literal is read off the
  whole line before it is cut into runs: cut first, `~**b**`'s `~` is
  the last character of a run of its own, where it reads as literal, and
  the bold would be drawn.
- **A whole line `--title--` is a rule with a title, not struck text**,
  in every note shape. The rule is two segments 1 thick in the note's
  border colour, broken around the title, which is centred between the
  rule's ends with its top half its height above the line, less 0.5
  (`UHorizontalLine.drawTitleInternal`). `noteBorderThickness` does not
  reach it. A title is read as a line of the note is, without headings:
  `--<b>t</b>--` draws `t` bold. Where the rule runs, and what it does to
  the lines around it, differ by shape:
  - **A `note`**, and an hnote or rnote beside a self-message, which
    1.2026.8 draws as a `note` (08's selfnote rule), cuts its body into
    sections at each line that starts
    and ends with `--` (`BodyEnhancedAbstract.isBlockSeparator`), its
    title what is between, trimmed: `-- a --` titles `a`, `--a--b--`
    titles `a--b`. The lines before the first rule stand as they are.
    Each later section, with a title th tall and tw wide, starts th / 2
    above its rule, holds its lines from th / 2 below the rule with 4
    below them, is at least th tall below the rule, and is at least
    tw + 8 wide where its lines are 6 wider (`decorate`). The rule runs
    from the outline's left + 1 to the note's text width (the block's,
    with the padding) less 1, measured from the outline's left
    (`ComponentRoseNote` is the stencil). `note over A : --strike--` is
    62 x 36 where `strike` alone is 71 x 27.
  - **An hnote or an rnote** reads `--`, no `-`, then `--` as a rule
    stripe, its title untrimmed (`CreoleStripeSimpleParser`). The
    stripe is as tall and as wide as its title, the rule th / 2 down it,
    from the text's left less the left padding to the block's right plus
    the right padding. `hnote over A : --strike--` is as tall as
    `hnote over A : x`.
- Refused by name, unmeasured: struck text inside a line (`x --s-- y`,
  a `line-through` run, which no backend here draws); a rule in a label;
  an empty title (`-- --`, `----`); an hnote or rnote title with a blank
  at either end; a heading or struck text inside a title; a rule beside
  a tab, under `wrapWidth` or under `defaultTextAlignment center`; and a
  note's other separators, `==x==` and `..x..` as S12 says and `__x__`
  as an escape (its `_`).

**S15. A C4 sprite in a participant's name** (lane-puml-c4sprite; T15).
C4's `Person(u, "User")` expands to a participant whose display's first
line is `<$person>`: one of the four sprites `C4_Context` declares
(`sprite $person #c4#c4_context:person`, with person2, robot and robot2;
07 T142). It is C4's gate: 7 of pop25013's 11 C4 sources were refused at
it. The Java, read at `149874a` and then reproduced pixel for pixel:

- **The sprite** is the jar's stdlib grey bitmap, 48 x 48 at 16 levels
  for all four (`Stdlib.readSprite`, `StdlibSprite`, two rows a byte).
  The shard's copy is generated from the jar (`tools/c4-sprites/Dump.java`
  into `render/c4_sprites.cr`), and `plantumlChecks.plantuml-oracle`
  regenerates it and fails on any difference.
- **Its colours** run from the head's fill (`back`) to its name's font
  colour (`fore`): each pixel is `back + (int)(coef * (fore - back))` per
  channel, `coef` its level over 15. Its alpha is 255 where `coef` is
  above a quarter of the sprite's brightest level, and
  `(int)(255 * coef * 4 / max)` below (`SpriteMonochrome.toUImage`). A
  `#transparent` fill reads as white.
- **Its size** is the name's font size over 13 (`CommandCreoleSprite`):
  48 x 14 / 13 = 51.692 at the name's 14 points, C4's and the default,
  and 73.846 at 20. The line holding it reserves that much, unrounded,
  as its width and its ascent, and nothing below the baseline, so the
  next line's baseline is the sprite's top plus 51.692 plus that line's
  ascent. The box is that much taller than without it.
- **Its pixels** are `round(48 * scale)` square, resampled by Java2D's
  `AffineTransformOp` with `TYPE_BILINEAR` (`PortableImageAwt.scale`).
  That is the JDK's native medialib: `mlib_ImageAffine` with
  `MLIB_EDGE_SRC_EXTEND`, a 16.16 fixed-point interior and a
  double-precision border, each channel on its own with alpha
  unpremultiplied. The shard ports it from the flake lock's JDK source
  (`render/bilinear.cr`), and matches `AffineTransformOp` on 3,000 random
  images and scales (`spec/fixtures/bilinear-cases.txt` keeps 120).
- **It is drawn** as an `<image>`, `round(48 * scale)` pixels square, at
  the line's left as any run is (the line centred in the block) and its
  top. The PNG is the shard's own, stored deflate. The jar's is zlib level
  4 with every row unfiltered, so the bytes differ and the pixels do not.
  svg-judge's `svgcmp` compares an `<image>` by its decoded pixels.
- **Which sprite**: the last declaration of the name wins, wherever it is
  written, since the jar reads a use when it draws, after every line is
  parsed (`sprite-redeclared`, `sprite-declared-after-use`). A name never
  declared draws nothing and takes no room. Its line is one blank, as an
  empty line is (`sprite-undeclared`).
- Refused by name, unmeasured: a sprite with a scale or a colour
  (`<$person,scale=.25>`, `<$person{scale=2}>`, `<#red$person>`; C4's
  legend writes the first, which a legend table's cell draws, S20); a
  sprite beside text on its line, or inside
  another run (`<b><$person></b>`); a sprite in a heading; a sprite in
  the name of any kind but `participant`; a sprite in a label, a note, a
  box title or any other place; a page drawn larger (`skinparam dpi`,
  `scale`); and a sprite in PNG or PDF output. `<$person*#red>` is not a
  sprite to the jar (`*` takes digits only) and stays refused as creole.
  Text art is unchanged.

**S16. Creole in a label under a wrap width** (lane-puml-c4wrap; T16).
Under `maxMessageSize`, `wrapMessageWidth` or `wrapWidth` (07 T2-T5), a
label's line that holds creole is wrapped as 07 wraps a plain one, with
its runs cut finer. C4's gate: every `Rel` writes `**label**`, often with
`\n//<size:12>[tech]</size>//`, under C4's `wrapWidth 200`, and 7 of
pop25013's 11 C4 sources were refused at it. The Java, read at `149874a`
(not traced), and measured on the jar:

- **Each run is cut into words and blanks** (`AtomText.getNeutrons`,
  `klimt/creole/legacy/AtomText.java:278`): a maximal stretch of blanks
  or of non-blanks, with a break point on both sides of each blank
  stretch (CJK aside, below). Each is drawn as a `<text>` of its own, in
  its run's face and size, so S1's one text per run does not hold under a
  wrap width: `**Submits credentials to**` at 150 is five texts, though
  at 144.26 it fits on one line (`bold-three-words`).
- **A space takes the face of the run it sits in**, not the label's:
  `<b>x y</b> z` draws a bold space and then a regular one
  (`space-faces`). Every face's space is 3.38 wide at 13 points and 3.12
  at 12, so the face shows in the attributes only.
- **A word never breaks inside, even across runs.** Runs side by side
  with no blank between are one word, drawn as one text per run:
  `x**y**z` is three texts on one line (`word-of-three-runs`), and
  `abc**def**`, 42.5 wide, stays whole at 30 (`word-wider-than-limit`).
  An icon (S13) is part of the word it touches (`icon-inside-word`), or a
  word of its own, and may stand alone on a line (`icon-alone`).
- **Lines are filled greedily** (`Fission.getSplitted`,
  `klimt/creole/Fission.java`): the line's width is checked only at a
  break point, and once it is over the limit the line backs off to its
  last break point and the rest starts the next line. Widths are each
  piece's in its own face and size. That is 07's rule: a word joins the
  line while the line, its space and the word stay at most N wide; a word
  wider than N stands alone (`long-bold-word`). The space at a break is
  dropped: a new line drops its leading blanks, and `removeFinalSpaces`
  trims each line's end.
- **Each wrapped line is a line** as S5 and S6 have them: its height
  from its largest size, a smaller run on the line's descent
  (`size-20`, `size-9-and-20`, and `c4-rel-tech-line`'s 12-point line
  16.637 below the 13-point one). A number is centred on the lines as on
  any label (`numbered`), and the block is aligned by
  `sequenceMessageAlign` (`centred`).
- A line with no creole is wrapped as before, byte for byte.
- Refused by name, unmeasured: two blanks together, whether in one run
  or across two (`**a ** b`), and a blank at a line's start or end ("a
  wrapped label with a run of spaces", as a plain wrapped label refuses
  them); a tab or any blank other than a space; CJK, between whose
  characters the jar may break ("CJK in a wrapped label with creole").
  As before: a bullet, bold italic, a sprite, a `<size>` in a numbered
  label, and an icon alone on a line of a numbered label.

**S17. A `*` no command reads, in a label** (lane-puml-c4legend; T17).
C4's gate for c4-bank: `Rel(c3, c4, "select * from users where username
= ?", "JDBC")` writes `**select * from users where username = ?**`. A
`*` that no creole command consumes is text, drawn as written in the face
of the run it sits in. Measured on the jar, not read in the Java:

- **There is no single-star style.** `select * from users`, `a *`, `a*b`,
  `*x*`, and `*` alone are each one text, as written.
- **An unclosed `**` is text:** `x **open`, `a ** b`, and `**` alone.
- **A pair needs one character inside** (G4), so `x****y` and `x***y`
  are one text each. With more stars, the first `**`, at least one
  character, then the first `**` after it make the pair, and the stars
  left over are text: `x*****y` draws `x`, a bold `*` and `y`;
  `x******y` draws `x`, a bold `*` and `*y`; `x***a***y` draws `x`, a
  bold `*a` and `*y`; `***a**` is a bold `*a`, and `**a***` a bold `a`
  and a `*`.
- **Inside a run, a `*` takes the run's face:** `**a * b**`, `//a * b//`,
  `<b>a * b</b>` and `<size:12>a * b</size>`. c4-bank's label is one bold
  text, 254.784 wide.
- **Under a wrap width** (S16), a `*` between spaces is a word of its
  own, and `**open` is one word.
- A bullet stays a bullet (G2): `**a**b**`, and a second line `* b`.
  Both are refused, as before, as "a creole bullet in a label".

Labels of every message kind draw this. A `*` in a note, a participant's
name, or the other places that use the label check is still refused, as
"creole or an escape in a note" and so on, because it has not been
measured there. A box title already draws it, by its own rule
(`box_title_creole?`). *Correction, 2026-11-08:* this paragraph first
said a `*` is refused in "any other place", which was wrong for box
titles (burl-support-2's break pass on D2).

**S18. A legend written as a one-column table** (lane-puml-c4legend;
T18). C4's `LAYOUT_WITH_LEGEND` writes its legend as a creole table, one
row to a line: `|<color:#000000>**Legend**</color> |`, then rows like
`|<#08427B> person |`. Measured on the jar:

- **Each row is a line of 14-point text, 19.068 high,** with no padding
  in its cell. The rows start 2 below the legend's padding and end 2
  above it, so they sit 7 inside the legend's rect, where a line of text
  sits 5.
- **The column is as wide as its widest cell, and a cell is as wide as
  all of its runs,** the blanks at either end included: `|a|` is 7.854,
  `| a|` and `|a |` are both 11.494, and `|  a  |` is 22.414.
- **A row that opens with `<#colour>` is filled with it,** a rect as wide
  as the column with `stroke:none` and no stroke width. A row without one
  has no rect.
- **The runs are drawn as a label's are (S4).** A run's blanks at either
  end take room and are not drawn, and a run of blanks alone is drawn as
  U+00A0s, at a cell's start too (`| **a** |` draws a blank, a bold `a`
  and a blank). `<color:X>…</color>` is a run in colour X; every other
  run is in the legend's font colour.
- **The grid is in the legend's font colour, never its border's:** a line
  at every row's edge, then the table's left and right sides.
- **`defaultTextAlignment` moves no cell.** Under `center` and `right`,
  the table is drawn exactly as without the key, where a legend's lines of
  text are centred.
- **A legend whose fill and border are both `none` writes no rect,** a
  text legend's as well as a table's, as C4 sets them. With one of the two
  `none`, the rect is kept, and a `none` border is written `stroke:none;`
  with no width.

Refused by name, unmeasured, because C4's `LAYOUT_WITH_LEGEND` writes
none of them: a row with more than one cell, a `|=` header cell, an empty
cell, text beside the table, and a `<size>` in a cell; around the table,
`padding`, `legendBorderThickness` and `monochrome`. A `<color:…>` left
open, or with another inside it, stays text, and the escape check refuses
it. C4's `SHOW_LEGEND` writes `<#transparent,#transparent>` before its
first row, which S19 draws.

**S19. `<U+XXXX>`, and a table-wide colour before a table's first row**
(lane-puml-c4legend; T19). C4's `SHOW_LEGEND` writes its legend as S18's
table with two more forms:

    <#transparent,#transparent>|<color:#000000>**Legend **</color> |
    |<#438DD5><color:#3C7FC0> <U+25AF></color> <color:#FFFFFF> container <size:10></size></color> |

Measured on the jar:

- **`<U+XXXX>` is that character, inside the run it sits in.** An
  uppercase `U`, then four or five hex digits in either case: `a <U+25AF>
  b` is one text, exactly as `a ▯ b` written raw is, bold inside `**` and
  italic inside `//`. `<U+1F600>` is 😀. The character is measured and
  drawn as its face draws it (10 S14): U+25AF comes from Noto Sans Symbols
  2, 14 wide at 14 points. A lowercase `u`, three digits or seven, or a
  blank inside (`<u+25AF>`, `<U+041>`, `<U+00025AF>`, `<U+ 25AF>`) is
  something else to 1.2026.8, and stays refused as before. Drawn in a
  label of every kind, under a wrap width too, and in a legend table's
  cell. In a note, a participant's name and a legend's plain line it is
  still refused, as "creole or an escape in a …", because it was not
  measured there.
- **`<#a,#b>` before the first row fills that row with `a` and draws the
  whole grid in `b`,** in place of the legend's font colour. `<#a>` alone
  fills that row only. C4's `<#transparent,#transparent>` gives the header
  row a `fill="none"` rect and writes every grid line `stroke:none;` with
  no width.
- An empty `<size:10></size>` draws nothing and takes no room, and a
  `<#transparent>` row is a `fill="none"` rect: both already drawn by
  S18.

Refused by name, unmeasured: a table-wide colour before any row but the
first, where the jar's grid ignores it ("a table-wide colour after a
legend table's first row"); any other spelling, such as three colours
("a table-wide colour in a legend table"); and a row's own `<#c>` beside
a table-wide colour.

**S20. A C4 sprite in a legend table's cell** (lane-puml-c4tags; T20).
C4's `SHOW_LEGEND` writes the person row as

    |<#08427B><color:#073B6F> <U+25AF></color> <color:#FFFFFF><$person,scale=.25>  person <size:10></size></color> |

Measured on the jar:

- **`<$name,scale=N>` is the sprite at N times S15's size.** Its room is
  its pixels times N times the cell's size over 13, unrounded: 12.923
  square for `.25` at 14 points. The `<image>` is that rounded to the
  nearest pixel: 13, and 16, 26, 52 and 103 at `.3`, `.5`, `1` and `2`;
  18 inside `<size:20>`, and 24 under `legendFontSize 26`. A bare
  `<$person>` is scale 1. The pixels are one bilinear resample at that
  whole factor (S15's), not one at N and another at the size: the jar's
  pixels match the first and not the second.
- **It sits beside text in its run.** Text after it starts at its
  unrounded width plus the blanks between: `<$person,scale=.25> person`
  puts `person` at 22 + 12.923 + 3.64. Text before it pushes it right the
  same way.
- **It stands on the line's bottom**, the baseline plus the line's
  descent: at 14 points its top is 179.808 + 4.102 − 12.923 = 170.987 for
  a baseline at 179.808. That is S15's rule; in a name a sprite's line
  has no descent.
- **It is coloured from the row's fill to its run's colour,** as S15
  colours one from the head's fill to the name's: inside
  `<color:#FFFFFF>` on a `<#08427B>` row, from #08427B to white. A row
  with no fill reads as white, and a run with no `<color>` takes the
  legend's font colour.
- A sprite no taller than its row moves nothing. A taller one grows the
  row: `.5` adds 7 to the canvas and `1` adds 33.

Refused by name, unmeasured: a sprite taller than its row ("a C4 sprite
taller than its legend table row"), a colour or any other spelling of a
scale (`,color=red`, `{scale=N}`, `*N`, or a scale of 0), a sprite inside
bold, italic, underline or `<size>`, and a scale anywhere but a legend
table's cell. A participant's name keeps S15's rules.

**S21. A `<size>` run in a legend table's cell** (lane-puml-c4tags; T21).
C4's `SHOW_LEGEND` writes a tag's row with its legend text at 10 points:

    |<color:#66622E> <U+2500></color> <color:green> async <size:10>(last line color, dashed)</size></color> |

Measured on the jar:

- **A run no larger than the cell is drawn at its own size, on the
  line's descent,** as S6 places a smaller run in a label: at 14 points
  the baseline is 179.808, and a 10-point run's is 179.808 + 4.102 −
  2.93 = 180.98 (12 points: 180.394). The row keeps its height, and the
  runs after it continue at its width. First in its cell, alone, inside a
  `<color>` run, on a filled row, and at 14 itself, it is drawn the same
  way.
- **A larger run grows its row**: `<size:20>` at 14 points makes the
  canvas 218 where it is 209.
- **The cell's size is the legend's.** `defaultFontSize 10` leaves a
  legend at 14 points, its table cells and its plain lines alike, so a
  `<size:12>` there is smaller than its cell and draws. Under
  `legendFontSize 10`, `<size:12>` grows its row (canvas 207, where
  `<size:8>` and none give 204).
- **A run of 7 points or less sits higher than its descent** (burl-
  support-2's break pass): 1.2026.8 draws it "top-aligned", its baseline
  `lh - 10` below the row's top plus its own ascent (174.979 at 1 point,
  181.393 at 7, where the descent's would be 183.617 and 181.859), and
  draws every run at the higher of the two. That fits sizes 1 to 14 to
  0.001; it is fitted, not traced, and why the gap is 10 is unread. A
  message's label and a note show the same offset at those sizes, and
  are drawn on the descent there too (plan 318 Backlog).
  *Amended 2026-11-08 (lane-puml-tinysize):* the 10 is read now. It is
  the least height of a run of text, `AtomText.java:180`, with every run
  standing on the line's bottom (S6 as amended). Sizes 1 to 7 are drawn
  by that rule, here and in every other place a line is drawn (T24).

Refused by name, unmeasured beyond the canvas: a run larger than its
cell ("a <size> larger than its legend table cell"). `legendFontSize`
stays refused by its own rule, so the cell is always 14 points here.
Until 2026-11-08, a run whose fitted top-aligned baseline was above its
descent's was refused too ("a <size> too small for its legend table
cell", 7 points and less in a 14-point cell); S6's amendment replaced
that fit with the source's rule.

**S22. A `[[…]]` link in a message's label** (c4-h-props L; T22). C4's
`Rel(..., $link="https://example.com")` writes its label as
`**[[https://example.com Uses]]**`. Measured on the jar:

- **A link is a run of its own, drawn inside an `<a>` of its own**:
  `<a target="_top" href="U" xlink:href="U" xlink:type="simple"
  xlink:actuate="onRequest" xlink:show="new" title="T" xlink:title="T">`
  around one `<text>`, in that attribute order. An `&` in either is
  written `&amp;`, a `<` `&lt;`, a `"` `&quot;`, and a `>` as it is.
- **Its target, tooltip and label come from `UrlBuilder`'s five forms**
  (url/UrlBuilder.java:52-82 at 149874a), tried in order on the whole
  link: a quoted target (`[["U" label]]`), a tooltip alone (`[[{T}]]`), a
  tooltip and a label (`[[{T} label]]`, `href=""`), a target and a tooltip
  (`[[U{T}]]`), and a target with an optional tooltip and an optional
  label (`[[U]]`, `[[U{T} label]]`). The tooltip is the target when none
  is given, and the label is the target when none is given (`Url`,
  url/Url.java:50-66). Blanks after `[[` are dropped, and blanks before
  `]]` are the label's and not drawn (S4). A label is one blank after
  the target and then a character that is not a blank: `[[U  label]]`,
  two blanks, is no link, and draws as written.
- **The label is not read as creole**: `[[U **Bold** label]]` draws
  `**Bold** label`. An icon, a sprite, an image or an emoji in it is an
  atom of its own (`AtomTextUtils.createUrl`).
- **It takes the face around it**, bold, italic and `<size>` (`**[[…]]**`
  is 700 at the bold width, `<size:18>` at 18), and **draws in
  `hyperlinkColor`**, blue by default, which neither `arrowFontColor` nor
  a `<color>` around it reaches. It is **underlined with no
  `hyperlinkUnderline`, or one that is `true` in any case or holds an
  ASCII digit 1 to 9** (`1`, `-1`, `1.5`, `0x1`, `1e2`, `1a`), and not
  for any other value (`false`, `yes`, `on`, `0`, `00`, `false x`,
  `"false"`, a full-width `１`), whatever a `<u>` around it says.
  `FromSkinparamToStyle` makes `false` "0" and `true` "1", passes any
  other value as written to `HyperlinkUnderlineThickness`, and its
  `ValueImpl` keeps only the digits '0'-'9' (read by burl-support-3 with
  javap; 42 values agree). Both keys reach only the links after their line:
  written after a link, they leave it blue and underlined.
- **Under a wrap width each word and each space of its label is a run of
  its own**, each in its own `<a>`, cut and filled as S16 cuts a run. Not
  wrapped, the label is one text, `Uses Many Words` included.
- **`%autonumber%` in a link is numbered**, in its label, its target and
  its tooltip; `%AUTONUMBER%` is text, as `%date%` and `%foo%` are.
- **A target and a tooltip are written as they are, but for three
  rewrites**: a `<<` paired with a later `>>` anywhere on the label's
  line, through a link's fields and from one link to the next, becomes
  `«…»` (`[[U{a<<b} c>>]]` has the title `a«b` and the label `c»`); a
  table's row is one line, its cells included, and a pair does not cross
  from one line to the next. An uppercase `<U+XXXX>`, of two hex digits
  or more, becomes its character in the title and in a label drawn from
  the target, but not in the href (`{<U+1F600>}` gives an empty title).
  A decimal `&#NN;`, leading zeros included, becomes its character in a
  label drawn from the target alone (`&#065;q` draws `Aq`). A `>>`
  before a `<<`, a lowercase `<u+…>`, a hex or a named entity
  (`&#x41;`, `&amp;`, `&quot;`), an entity in a tooltip, and any other
  `<` or `>` are written as they are.
- At a `[[` no other command competes (`CommandCreoleUrl`'s starter is
  `[[` alone), and a pair is still read leftmost first:
  `//[[https://…]]//` closes the italic at `https:`'s `//`.

Refused by name, unmeasured: a label holding a `<`, a `&`, a `~`, a `\`
or a tab ("creole or an escape in a link's label in a label"), so an icon
or a sprite in it as well; a link with nothing to draw (`[[{T}]]`, "a
link with no label in a label"); `%autonumber%` anywhere in a link ("%autonumber%
in a link in a label"); a link under `monochrome`; a
`hyperlinkColor` that draws nothing; and a link anywhere but a message's
label, by that place's "creole or an escape" refusal. `topurl` and
`svglinkTarget` stay refused as skinparams.

**S23. A table in a message's label** (c4-h-props P; T23). C4's
`SetPropertyHeader("Key", "Value")` and `AddProperty("a", "b")` write a
table under a `Rel`'s label: `|= Key |= Value |\n| a | b |`. Measured on
the jar:

- **Consecutive lines that start with `|` are one table**, a row to a
  line, its cells split on `|`. A cell that opens with `=` is a header
  cell, every run bold, in any row (C4's `WithoutPropertyHeader` writes
  `| a |= b |`).
- **A cell is as wide as its runs, the blanks at either end included,
  and a column as its widest cell**, with no padding. Blanks take room
  and are not drawn, and a cell of blanks alone is drawn as U+00A0s
  (S4). A row with fewer cells leaves the rest empty, and the grid is
  drawn whole (C4's `$fix` pads the header, so pc04's header has four
  cells, its rows three and two).
- **Each row is a line of the label's size, `line_height` high, its
  text on the row's baseline. The grid starts 2 below the bottom of the
  line above, and the next line, or the arrow, 2 below the grid.**
  c4-h-props at 12 points: `Uses` ends on 126.828, the grid's rules are
  on 128.828, 145.173 and 161.517, and the arrow is on 165.517.
- **The grid is in the label's colour, 1 wide.** The SVG has the texts
  row by row, then a rule at every row's edge, top to bottom, then one at
  every column's edge, left to right.
- **The table is aligned as a line of the label is**, under
  `sequenceMessageAlign` left, center and right, and is never cut by a
  wrap width. A line above it may be cut.
- Its cells are read as a label's runs are: `**`, `//`, `<u>`, `~`,
  `<U+…>` and a link draw (S22).

Refused by name, unmeasured: a `<size>` in a cell, which moves the
blanks beside it ("creole <size> in a table in a label"); two tables ("two
tables in a label"); a table in a numbered label, or under
`sequenceMessagePadding` or `padding`; a row not closed by `|`; an empty
cell (`||`); bold italic, as everywhere; an icon in a cell; and a table
anywhere but a message's label, by that place's "creole or an escape"
refusal.

**S24. Monospace `""…""`** (plan 1355 S2M; `CommandCreoleMonospaced`,
read at a00eddaf). Measured on 1.2026.10 (a00eddaf), 2026-11-17, in a
message's label, a note, a box title, a label's table, a state's
description, a transition's label and a state's note:

- **A run is `""` to the first `""` after it, and may be empty.** So a
  `"` inside a run is its text (`""a"b""` draws `a"b`), w34's
  `""state "alias2"""` is the run `state "alias2` and a plain `"`, and
  `""""` draws nothing (a line of it alone is a blank line, S4). An
  unclosed `""` is text. A `~` before the pair escapes it.
- **Its text is read again as creole, in the monospace family, with the
  style around it kept.** `**""b""**` and `""**b**""` both draw `b` bold
  in `monospace`; so do `//`, `<u>` and `<size:N>`, in either order.
  Whichever pair opens first wins: `""x**y""z**` draws `x**y` in
  monospace and `z**` plain; `**x""y**z""` draws `x""y` bold and `z""`
  plain.
- **It is measured in Hack** (`font_tables.cr`), bold or italic or not:
  `""bold mono""` is 70.44 wide at 13 points plain, bold and italic
  alike. At 14 points its ascent is 12.995 and its height 16.297; at 13,
  12.067 and 15.133.
- **Runs on a line share its bottom**, as S6 says: each run's baseline is
  the line's bottom less its own descent. `a ""mono"" b` draws `a` and
  `b` at 69.965 and `mono` at 70.708. A line of monospace alone is as
  tall as a monospace run, in a state's description (w34's alias1:
  19.068 + 16.297 + 20 = 55.365) and in each line of a transition's
  label.
- **The SVG writes `font-family="monospace"`** on the text, and its
  spaces as U+00A0.
- **A wrapped label cuts a run at its spaces** as it cuts plain text
  (S16): fixtures mono-wrap-*.
- **Read since 2026-11-18 (lane-pumlmono2), in the places that otherwise
  draw their text as written:** a group's tab and second label, an else
  label, a divider, the title (a newpage's too), header, footer and
  caption, and a legend's lines (`Render::MonoLine`). Each draws a run
  as above, its weight kept (a group label and a divider stay bold), and
  each line as tall as its own runs: `group ""mono""`'s tab is 2.573
  shorter at 13 points, and a title block's lines stack each on its own
  ascent. Two places read what follows the label with it, as
  1.2026.10's commands capture it: `== ""m"" ==` draws the space after
  the run as a bold U+00A0 run, and `group ""a"" [b]` the space before
  the `[`, so that tab keeps the sans line's height. A one-line title,
  header, footer, caption or legend that is one run, `title ""t""`, is
  quoted to the parser, as to 1.2026.10, which draws `"t"` as written;
  so does the shard, since S25 lifted its lone `"`s. Fixtures: mono-group*, mono-divider*,
  mono-padding, mono-title*, mono-header, mono-footer, mono-caption,
  mono-newpage, mono-legend*; 1.2026.10 draws a group's border twice,
  and the group pages drop the copy (plan 1354).

Refused by name: what a place's own check refuses in the run's text or
around it (a `"` left in a state's note; a state's transition label draws
one, 13 S2M, and so do a message's label and a note since S25, outside
the run; `<color>` in a label; in the places
above, anything but the run, so `""**b**""` and `""a"b""` are refused
there), a run in a heading ("creole inside a heading"), a run in a ref
or a delay, which do not read it, and, after a run's divider label or
before a group's `[`, anything but spaces. A PNG or a PDF refuses a bold,
italic or underlined monospace run ("styled monospace text"). Examples:
`render_monospace_spec.cr`, `state_monospace_spec.cr`.

**S25. A lone `_`, a `#` inside a line, a lone `"` and a `>` are text**
(PUML plan 1591, finding 1; lane-pumlplain; T25). In a message's label,
a note, a participant's name and a divider, 1.2026.10 draws each of these
as written, in its run's face: `data_version`, `a_b_c`, `_lead`,
`trail_`, `a__b`; `Blocks#append`, `a # b`; `say "hi"`, `a"b`, and the
`"` a closed run leaves (`""a"""` draws `a` in monospace and then `"`);
`a -> b`, `a > b`, `a >> b`. 1.2026.9 writes the same text runs for every
one. What they take part in is markup, and stays refused as "creole or
an escape in a …": a closed `__x__` (underlined; a note line that is only
`__u__` draws `u` without the underline, and `____` is unmeasured); a `#`
at a line's start (a numbered list, `#lead` draws `1. lead`; unmeasured
after blanks); an entity (`&#65;` draws `A`; `&#x…;` unmeasured); and a
`""` no run closes. A `<` stays refused, so `<<g>>` (`«g»`) does too. A
`[[…]]` link keeps its own rules (S22). A monospace run's own text is not
lifted, and nor is a place's text beside a run: creole inside a run is
unmeasured. This is what kept all four of
`docs/design/sequences/*.puml` from drawing, 54 refusals between them;
with it each is EQ to 1.2026.10. Examples: `render_plain_chars_spec.cr`.

The rest of the places that ask "creole or an escape" draw them the same
way and refuse the same forms (lane-pumlplain2, T25's second probe set):
a group's, an alt's and an else's label, a ref, a delay, a legend's
lines, and the title, header, footer and caption. So
`DiagramChecks.plain_or_run_creole?` decides each (`plain_creole?` in a
ref and a delay, which read no run). A one-line title that is one run,
`title ""t""`, draws `"t"` as written, bold, as S24 says 1.2026.10 does.
A `#` opening a group's, an alt's or an else's label is that label's
colour, a syntax error in 1.2026.10. A stereotype is not one of these:
it has its own rule (`Heads`), which drew all four before.
Examples: `render_plain_places_spec.cr`.

Rows S26-S29 were measured 2026-12-06 on 1.2026.10 by plan 318's
SEQCREOLE unit, on the corpus's c0157, c0495, c0496, c0035 and c0428
and 33 probes (four families, each with its own examples and mutant).

**S26. A `----` or `====` line in a participant's name is a separator
row** (c0157; probes p1-p4, p6, p7). In a `participant` whose name has
more than one line (a `[ ]` display, or `\n`s), 1.2026.10 draws that
line as a row 10 tall: one line, 1 wide in the head's border colour,
across the whole box at the row's middle (`----`), or two, the second 2
below (a line of four or more `=`). The row is at least 10 wide; the
text rows around it are laid out as S1-S7 say, a heading included.
`participant Foo [ =Title / ---- / second line ]` is 88.466 x 67.584,
its rule at 46.516. Still refused, as "creole strike-through, a heading
or a separator in a participant name": a titled rule (`--s--` draws the
title between two short lines), `------` and other lengths of `-`, a
dotted rule, the line in another kind's name, and a name of that line
alone. Examples: `render_seqcreole_spec.cr`, "S26".

**S27. A divider whose label is a creole heading draws the heading**
(c0495, c0496; probes d0-d6, d8). The label is what the divider's `==`
leave: `===x===` is `=x=`, a level-1 heading of `x=`, drawn bold at 17
(13 + 4) in a box sized from it, 33.779 x 31.154; `== =h ==` draws `h`
at 17; `== ==h ==` draws `h` at 15. A lone `=` with nothing after it
(`=====`) draws `=` as written. Still refused: a strike-through (`--x--`
draws it struck and a blank run after it), a lone `=` before a blank
(`== = ==` draws 5.448 taller, an empty heading), a level-4 heading
(bold italic, refused everywhere), and creole inside a heading. Examples:
"S27".

**S28. A `\\` in a message's label is one `\`** (c0035; probes e1-e4,
x1-x6, e6-e8). The jar reads the pair before anything else and leaves
one `\`: `two \\\\` draws `two \\`, `a\\b` draws `a\b`, `\\` draws `\`,
`\\**b**` draws `\` and a bold `b`, `**a\\**` a bold `a\`, and in a
return's or a self-message's label the same. The pair also keeps a `\n`
after it from breaking the line: `a\\nb` draws `a\nb` on one line, and
`a\\\\nb` draws `a\\nb`. A `\\` before `t`, `l` or `r` goes on to be
read again (`a\\t` draws `a` and a tab), and so does one before `~`
(`a\\~b` draws `a~b`); both are refused by name, as are a `\` left
unpaired, a `\\` under a wrap width, and a `\\` beside a `~`, a
monospace run or a `<U+…>`, which are unmeasured. A line holding a
`[[…]]` link is read as before, by the link's own rules (S22).
Examples: "S28".

**S29. A `[` or `]` in a group's bracketed label is text** (c0428;
probes g1, g3-g5, g7, g8). The label an `alt`, `loop`, `opt` or other
keyword shows in brackets, or a `group`'s second label, is drawn inside
the `[` and `]` the tab adds, brackets and all: `alt label [bracket]`
draws `[label [bracket]]`, `alt a]b` draws `[a]b]`, `loop [a] b` draws
`[[a] b]`. Where the drawn text holds a `[[…]]`, the jar reads a link:
`alt [bracket]` draws `bracket` underlined, a link to `bracket`, and that
is refused by name. A bracket beside a monospace run stays refused as
"creole or an escape in a group label", as before. An else's
label is not in this row. Examples: "S29".

**S30. A multi-line participant's lifeline title is its first line**
(plan 318 PARTTITLE, measured 2026-12-06 on 1.2026.10, probes t1-t8 and
the seven S26 fixtures). Each lifeline's group carries a `<title>`: the
name, or its stereotype's parts (`Page.title`), mangled as `Svg.title`
writes it. For a name of several lines, a `\n` or a `[ ]` display, the
jar titles it with the first line alone (`ComponentRoseLine.java:82` takes
`Display.toTooltipText`, which is `get(0)`, `Display.java:602-606`, at
a00eddaf): `"a\nb"` is titled `a`, an
actor's too; `"**a**\nb"` is `..a..`; `[ =Title / ---- / x ]` is
`.Title`; `"\nb"`, whose first line is empty, has an empty title; under
`sequenceParticipant underline`, `"a\nb"` is `.u.a`. A stereotype's
title is unchanged (`"a\nb" as Foo <<S>>` is `..S..`). The shard joined
every line (`a.nb`) until this row. svgcmp and the judge don't compare
titles, so no verdict moved; `SvgGeometry.paint_difference` does.
Examples: `render_seqcreole_spec.cr`, "S30".

## Oracle transcripts

Each transcript gives the probe's source between `@startuml` and
`@enduml`, then the parts of 1.2026.8's SVG that matter:
- the canvas;
- the first participant head (`head0`, the first `#E2E2F0` rect);
- the first lifeline's span;
- every `<text>` as x, y, size, `B`/`I`, and `textLength` (`tl=-` where
  none is written).

The heads' and footboxes' own names (`A`, `B`, `P`) and the label `m`
are left out, and so is a footbox's repeat of a head's text. All 87
probes, with their SVGs and the extractor, are on plantuml.burl note
37 (`creole-cr0-2026-10-16.tar.gz`).

**A run that looks like `" "` in T1-T9 is U+00A0**, one character, which
these blocks hold as its bytes and a terminal shows as a space (S4). T10
writes it `<NBSP>`.

### T1. Labels: one form each (`A -> B : X`)

`L-b`, source:

```
A -> B : **bold**
```

```
   canvas 96px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 B  tl=28.834    "bold"
```

`L-i`, source:

```
A -> B : //italic//
```

```
   canvas 95px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 I  tl=27.651    "italic"
```

`L-bi`, source:

```
A -> B : **//bi//**
```

```
   canvas 80px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 BI tl=12.162    "bi"
```

`L-ib`, source:

```
A -> B : //**ib**//
```

```
   canvas 80px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 BI tl=12.162    "ib"
```

`L-sz`, source:

```
A -> B : <size:12>small</size>
```

```
   canvas 97px x 137px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..92.412
   x=28.473   y=68.896    12    tl=29.892    "small"
```

`L-sz18`, source:

```
A -> B : <size:18>big</size>
```

```
   canvas 94px x 145px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..100.584
   x=28.473   y=75.31     18    tl=26.784    "big"
```

`L-html`, source:

```
A -> B : <b>b</b> <i>i</i>
```

```
   canvas 83px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 B  tl=-         "b"
   x=36.874   y=69.965    13    tl=-         " "
   x=40.254   y=69.965    13 I  tl=-         "i"
```

`L-eolb`, source:

```
A -> B : <b>to the end
```

```
   canvas 134px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 B  tl=65.988    "to the end"
```

### T2. Labels: runs side by side, and spaces at a run's edge

`L-mix`, source:

```
A -> B : a **b c** d
```

```
   canvas 108px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13    tl=-         "a"
   x=39.146   y=69.965    13 B  tl=18.428    "b c"
   x=60.954   y=69.965    13    tl=-         "d"
```

`L-mixi`, source:

```
A -> B : a //b c// d
```

```
   canvas 106px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13    tl=-         "a"
   x=39.146   y=69.965    13 I  tl=16.796    "b c"
   x=59.322   y=69.965    13    tl=-         "d"
```

`L-sp1`, source:

```
A -> B : **b **x
```

```
   canvas 86px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 B  tl=-         "b"
   x=40.254   y=69.965    13    tl=-         "x"
```

`L-sp2`, source:

```
A -> B : x** b**
```

```
   canvas 86px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13    tl=-         "x"
   x=38.73    y=69.965    13 B  tl=-         "b"
```

`L-sp3`, source:

```
A -> B : **b** //i//
```

```
   canvas 83px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 B  tl=-         "b"
   x=36.874   y=69.965    13    tl=-         " "
   x=40.254   y=69.965    13 I  tl=-         "i"
```

`L-seq`, source:

```
A -> B : **a**b**c**
```

```
   canvas 90px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 B  tl=-         "a"
   x=36.172   y=69.965    13    tl=-         "b"
   x=44.167   y=69.965    13 B  tl=-         "c"
```

`L-nest`, source:

```
A -> B : **a <size:12>b</size> c**
```

```
   canvas 96px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13 B  tl=-         "a"
   x=39.552   y=70.258    12 B  tl=-         "b"
   x=50.687   y=69.965    13 B  tl=-         "c"
```

### T3. Labels: what is not a pair (`**` opening a line, an unclosed `<size>`)

`L-unc`, source:

```
A -> B : **open
```

```
   canvas 115px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=44.473   y=69.965    13    tl=31.226    "open"
```

`L-sp4`, source:

```
A -> B : ** **
```

```
   canvas 98px x 138px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=44.473   y=69.965    13    tl=14.326    "**"
```

`L-uncs`, source:

```
A -> B : <size:12>open
```

```
   canvas 96px x 137px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..92.412
   x=28.473   y=68.896    12    tl=28.824    "open"
```

### T4. Labels: lines (`\n`) of different sizes

`L-nl`, source:

```
A -> B : one\ntwo
```

```
   canvas 91px x 156px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..111.48
   x=28.473   y=69.965    13    tl=23.231    "one"
   x=28.473   y=87.671    13    tl=22.776    "two"
```

`L-nlsz`, source:

```
A -> B : **one**\n//<size:12>two</size>//
```

```
   canvas 92px x 155px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..110.118
   x=28.473   y=69.965    13 B  tl=24.45     "one"
   x=28.473   y=86.602    12 I  tl=19.416    "two"
```

`L-nl3`, source:

```
A -> B : a\n<size:18>b</size>\nc
```

```
   canvas 79px x 181px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..135.996
   x=28.473   y=69.965    13    tl=-         "a"
   x=28.473   y=93.016    18    tl=-         "b"
   x=28.473   y=112.187   13    tl=-         "c"
```

### T5. Self-message labels (`A -> A : X`)

`S-b`, source:

```
A -> A : **bold**
```

```
   canvas 82px x 151px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..106.774
   x=28.473   y=69.965    13 B  tl=28.834    "bold"
```

`S-i`, source:

```
A -> A : //italic//
```

```
   canvas 82px x 151px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..106.774
   x=28.473   y=69.965    13 I  tl=27.651    "italic"
```

`S-bi`, source:

```
A -> A : **//bi//**
```

```
   canvas 82px x 151px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..106.774
   x=28.473   y=69.965    13 BI tl=12.162    "bi"
```

`S-sz`, source:

```
A -> A : <size:12>small</size>
```

```
   canvas 82px x 150px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..105.412
   x=28.473   y=68.896    12    tl=29.892    "small"
```

`S-mix`, source:

```
A -> A : a **b c** d
```

```
   canvas 86px x 151px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..106.774
   x=28.473   y=69.965    13    tl=-         "a"
   x=39.146   y=69.965    13 B  tl=18.428    "b c"
   x=60.954   y=69.965    13    tl=-         "d"
```

`S-sp3`, source:

```
A -> A : **b** //i//
```

```
   canvas 82px x 151px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..106.774
   x=28.473   y=69.965    13 B  tl=-         "b"
   x=36.874   y=69.965    13    tl=-         " "
   x=40.254   y=69.965    13 I  tl=-         "i"
```

`S-unc`, source:

```
A -> A : **open
```

```
   canvas 93px x 151px
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..106.774
   x=44.473   y=69.965    13    tl=31.226    "open"
```

### T6. Notes (`note over A : X`), and a heading in a block note

`N-b`, source:

```
A -> B : m
note over A : **bold**
```

```
   canvas 98px x 176px
   head0 x=28.444 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..131.48
   x=21       y=107.671   13 B  tl=28.834    "bold"
```

`N-i`, source:

```
A -> B : m
note over A : //italic//
```

```
   canvas 98px x 176px
   head0 x=27.853 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..131.48
   x=21       y=107.671   13 I  tl=27.651    "italic"
```

`N-bi`, source:

```
A -> B : m
note over A : **//bi//**
```

```
   canvas 90px x 176px
   head0 x=20.108 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..131.48
   x=21       y=107.671   13 BI tl=12.162    "bi"
```

`N-sz`, source:

```
A -> B : m
note over A : <size:12>small</size>
```

```
   canvas 99px x 175px
   head0 x=28.973 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..130.118
   x=21       y=106.602   12    tl=29.892    "small"
```

`N-mix`, source:

```
A -> B : m
note over A : a **b c** d
```

```
   canvas 104px x 176px
   head0 x=34.265 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..131.48
   x=21       y=107.671   13    tl=-         "a"
   x=31.673   y=107.671   13 B  tl=18.428    "b c"
   x=53.481   y=107.671   13    tl=-         "d"
```

`N-sp3`, source:

```
A -> B : m
note over A : **b** //i//
```

```
   canvas 91px x 176px
   head0 x=21.595 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..131.48
   x=21       y=107.671   13 B  tl=-         "b"
   x=29.401   y=107.671   13    tl=-         " "
   x=32.781   y=107.671   13 I  tl=-         "i"
```

`N-unc`, source:

```
A -> B : m
note over A : **open
```

```
   canvas 107px x 176px
   head0 x=37.64 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..131.48
   x=37       y=107.671   13    tl=31.226    "open"
```

`N-h2`, source:

```
A -> B : m
note over A
== Heading
body
end note
```

```
   canvas 115px x 196px
   head0 x=45.458 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..151.91
   x=21       y=109.809   15 B  tl=62.862    "Heading"
   x=21       y=128.101   13    tl=30.485    "body"
```

### T7. Participant names (`participant "X" as P`)

`P-b`, source:

```
participant "**bold**" as P
P -> B : m
```

```
   canvas 99px x 138px
   head0 x=10 y=10 w=45.052 h=33.068
   lifeline0 y=44.068..93.774
   x=17       y=31.966    14 B  tl=31.052    "bold"
```

`P-i`, source:

```
participant "//italic//" as P
P -> B : m
```

```
   canvas 97px x 138px
   head0 x=10 y=10 w=43.778 h=33.068
   lifeline0 y=44.068..93.774
   x=17       y=31.966    14 I  tl=29.778    "italic"
```

`P-bi`, source:

```
participant "**//bi//**" as P
P -> B : m
```

```
   canvas 82px x 138px
   head0 x=10 y=10 w=27.097 h=33.068
   lifeline0 y=44.068..93.774
   x=17       y=31.966    14 BI tl=13.097    "bi"
```

`P-sz`, source:

```
participant "<size:12>small</size>" as P
P -> B : m
```

```
   canvas 97px x 138px
   head0 x=10 y=12.724 w=43.892 h=30.344
   lifeline0 y=44.068..93.774
   x=17       y=32.552    12    tl=29.892    "small"
```

`P-mix`, source:

```
participant "a **b c** d" as P
P -> B : m
```

```
   canvas 111px x 138px
   head0 x=10 y=10 w=57.589 h=33.068
   lifeline0 y=44.068..93.774
   x=17       y=31.966    14    tl=-         "a"
   x=28.494   y=31.966    14 B  tl=19.845    "b c"
   x=51.979   y=31.966    14    tl=-         "d"
```

`P-sp3`, source:

```
participant "**b** //i//" as P
P -> B : m
```

```
   canvas 84px x 138px
   head0 x=10 y=10 w=30.299 h=33.068
   lifeline0 y=44.068..93.774
   x=17       y=31.966    14 B  tl=-         "b"
   x=26.047   y=31.966    14    tl=-         " "
   x=29.687   y=31.966    14 I  tl=-         "i"
```

`P-unc`, source:

```
participant "**open" as P
P -> B : m
```

```
   canvas 117px x 138px
   head0 x=10 y=10 w=63.628 h=33.068
   lifeline0 y=44.068..93.774
   x=33       y=31.966    14    tl=33.628    "open"
```

`P-sp4`, source:

```
participant "** **" as P
P -> B : m
```

```
   canvas 99px x 138px
   head0 x=10 y=10 w=45.428 h=33.068
   lifeline0 y=44.068..93.774
   x=33       y=31.966    14    tl=15.428    "**"
```

### T8. Multi-line participant displays (`participant c1 [` ... `]`)

`D-plain`, source:

```
participant c1 [
first line
second line
]
c1 -> B : m
```

```
   canvas 142px x 176px
   head0 x=10 y=10 w=88.466 h=52.136
   lifeline0 y=63.136..112.842
   x=27.542   y=31.966    14    tl=53.382    "first line"
   x=17       y=51.034    14    tl=74.466    "second line"
```

`D-h1`, source:

```
participant c1 [
= Heading one
body
]
c1 -> B : m
```

```
   canvas 182px x 187px
   head0 x=10 y=10 w=127.966 h=57.584
   lifeline0 y=68.584..118.29
   x=17       y=36.242    18 B  tl=113.966   "Heading one"
   x=57.568   y=56.482    14    tl=32.83     "body"
```

`D-h2`, source:

```
participant c1 [
== Heading two
//<size:12>[Tech]</size>//
]
c1 -> B : m
```

```
   canvas 168px x 176px
   head0 x=10 y=10 w=114.744 h=52.136
   lifeline0 y=63.136..112.842
   x=17       y=34.104    16 B  tl=100.744   "Heading two"
   x=51.7     y=51.62     12 I  tl=31.344    "[Tech]"
```

`D-h3`, source:

```
participant c1 [
=== Heading three
body
]
c1 -> B : m
```

```
   canvas 175px x 179px
   head0 x=10 y=10 w=120.906 h=53.498
   lifeline0 y=64.498..114.204
   x=17       y=33.035    15 B  tl=106.906   "Heading three"
   x=54.038   y=52.396    14    tl=32.83     "body"
```

`D-title`, source:

```
participant c1 [
== Name ==
body
]
c1 -> B : m
```

```
   canvas 114px x 176px
   head0 x=10 y=10 w=60.76 h=52.136
   lifeline0 y=63.136..112.842
   x=20.64    y=31.466    14    tl=39.48     "Name"
   x=23.965   y=51.034    14    tl=32.83     "body"
```

`D-st`, source:

```
participant c1 <<container>> [
== Name
//<size:12>[Tech]</size>//
]
c1 -> B : m
```

```
   canvas 140px x 215px
   head0 x=10 y=10 w=86.562 h=71.204
   lifeline0 y=82.204..131.91
   x=17       y=31.966    14 I  tl=72.562    "«container»"
   x=29.721   y=53.172    16 B  tl=47.12     "Name"
   x=37.609   y=70.688    12 I  tl=31.344    "[Tech]"
```

`D-sthide`, source:

```
hide stereotype
participant c1 <<container>> [
== Name
//<size:12>[Tech]</size>//
]
c1 -> B : m
```

```
   canvas 115px x 176px
   head0 x=10 y=10 w=61.12 h=52.136
   lifeline0 y=63.136..112.842
   x=17       y=34.104    16 B  tl=47.12     "Name"
   x=24.888   y=51.62     12 I  tl=31.344    "[Tech]"
```

`D-actor`, source:

```
actor c1 [
== Name
//<size:12>[Tech]</size>//
]
c1 -> B : m
```

```
   canvas 158px x 116px
   x=6        y=82.604    16 B  tl=47.12     "Name"
   x=6        y=100.12    12 I  tl=31.344    "[Tech]"
```

`D-db`, source:

```
database c1 [
== Name
//<size:12>[Tech]</size>//
]
c1 -> B : m
```

```
   canvas 178px x 98px
   x=16       y=47.104    16 B  tl=47.12     "Name"
   x=16       y=64.62     12 I  tl=31.344    "[Tech]"
```

### T9. Box titles (`box "X"`)

`B-nl`, source:

```
box "Title\n<size:12>[container]</size>"
participant A
end box
A -> B : m
```

```
   canvas 155px x 187px
   head0 x=49.406 y=49.05 w=22.946 h=33.068
   lifeline0 y=83.118..132.824
   x=28       y=24.897    13 B  tl=27.992    "Title"
   x=28       y=41.534    12 B  tl=65.757    "[container]"
```

`B-b`, source:

```
box "**bold** //it//"
participant A
end box
A -> B : m
```

```
   canvas 131px x 171px
   head0 x=37.064 y=32.706 w=22.946 h=33.068
   lifeline0 y=66.774..116.48
   x=28       y=24.897    13 B  tl=28.834    "bold"
   x=56.834   y=24.897    13 B  tl=-         " "
   x=60.214   y=24.897    13 BI tl=8.86      "it"
```


### T10. burl-ff's answers (bullets everywhere, `\n` in notes and names, heading order 3, NBSP runs), and an NBSP at a run's edge

`q1`-`t5` are burl-ff's probes (plantuml.burl note 38, `creole-spec-break-2026-10-16.tar.gz`, sha256 `4ac6008a…6d57`), read here with this area's extractor. `n1`-`n3` are burl-44's, 2026-10-16. U+00A0 is written `<NBSP>`.

`q1`, source:

```
!pragma teoz true
participant A
note over A : one\ntwo
```

```
   head0 x=25.643 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..117.48
   x=21       y=75.965    13    tl=23.231    "one"
   x=21       y=93.671    13    tl=22.776    "two"
   shapes: 
```

`q2`, source:

```
!pragma teoz true
participant "one\ntwo" as P
participant B
P -> B : x
```

```
   head0 x=10 y=10 w=39.018 h=52.136
   lifeline0 y=63.136..112.842
   x=17       y=31.966    14    tl=25.018    "one"
   x=17.245   y=51.034    14    tl=24.528    "two"
   x=17       y=134.808   14    tl=25.018    "one"
   x=17.245   y=153.876   14    tl=24.528    "two"
   shapes: 
```

`q3`, source:

```
!pragma teoz true
participant P [
**open
* item
plain
]
participant B
P -> B : x
```

```
   head0 x=10 y=10 w=63.628 h=71.204
   lifeline0 y=82.204..131.91
   x=33       y=31.966    14    tl=33.628    "open"
   x=32.988   y=51.034    14    tl=29.652    "item"
   x=25.644   y=70.102    14    tl=32.34     "plain"
   x=33       y=153.876   14    tl=33.628    "open"
   x=32.988   y=172.944   14    tl=29.652    "item"
   x=25.644   y=192.012   14    tl=32.34     "plain"
   shapes: rect x="26" y="26.068" width="3.5" height="3.5" fill="#000"/ ellipse cx="26.488" cy="47.636" rx="2.5" ry="2.5" fill="#000"/ 
```

`b2`, source:

```
!pragma teoz true
participant A
participant B
A -> B : *open
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=40.473   y=69.965    13    tl=31.226    "open"
   shapes: ellipse cx="33.973" cy="66.274" rx="2.5" ry="2.5" fill="#000"/ 
```

`b3`, source:

```
!pragma teoz true
participant A
participant B
A -> B : * open
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=40.473   y=69.965    13    tl=31.226    "open"
   shapes: ellipse cx="33.973" cy="66.274" rx="2.5" ry="2.5" fill="#000"/ 
```

`b9`, source:

```
!pragma teoz true
participant A
participant B
box "**open"
participant A
end box
A -> B : x
```

```
   head0 x=10 y=32.706 w=23.1 h=33.068
   lifeline0 y=66.774..116.48
   x=67.1     y=24.897    13 B  tl=32.851    "open"
   shapes: rect x="60.1" y="18.706" width="3.5" height="3.5" fill="#000"/ 
```

`h1`, source:

```
!pragma teoz true
participant A
participant B
note over A
= h1
== h2
=== h3
==== h4
body
end note
```

```
   head0 x=29.27 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..180.132
   x=21       y=80.241    17 B  tl=21.292    "h1"
   x=21       y=101.257   15 B  tl=18.788    "h2"
   x=21       y=120.618   14 B  tl=17.535    "h3"
   x=21       y=138.617   13 I  tl=14.69     "h4"
   x=21       y=156.323   13    tl=30.485    "body"
   shapes: 
```

`t5`, source:

```
!pragma teoz true
participant A
participant B
A -> B : x** **y
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=35.35    y=69.965    13 B  tl=-         "<NBSP>"
   x=38.73    y=69.965    13    tl=-         "y"
   shapes: 
```

`s5`, source:

```
!pragma teoz true
participant A
participant B
A -> B : x**   **y
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=35.35    y=69.965    13 B  tl=10.14     "<NBSP><NBSP><NBSP>"
   x=45.49    y=69.965    13    tl=-         "y"
   shapes: 
```

`n1`, source:

```
A -> B : x**b<NBSP>**y
```

```
   x=28.473   y=69.965    13    tl=-         "x"
   x=35.35    y=69.965    13 B  tl=11.781    "b<NBSP>"
   x=47.131   y=69.965    13    tl=-         "y"
```

`n2`, source:

```
A -> B : x**<NBSP>b**y
```

```
   x=28.473   y=69.965    13    tl=-         "x"
   x=35.35    y=69.965    13 B  tl=11.781    "<NBSP>b"
   x=47.131   y=69.965    13    tl=-         "y"
```

`n3`, source:

```
A -> B : x**b **y
```

```
   x=28.473   y=69.965    13    tl=-         "x"
   x=35.35    y=69.965    13 B  tl=-         "b"
   x=47.131   y=69.965    13    tl=-         "y"
```


### T11. Displays and names of several lines, in every kind (CR-3)

1.2026.8 (`149874a`), 2026-10-16. Each probe is a fixture of `spec/render_display_spec.cr` (`oracle/display-*.puml` and `.svg`). The other seven kinds' `kind c1 [` ... `]` (`actor-v1` ... `queue-v8`, 56 probes, kept on plantuml.burl note 37) all have `data-diagram-type="CLASS"`: not sequence diagrams. U+00A0 is written `<NBSP>`.

`actor-v9`, source:

```
actor "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=97.19 y=74.068 w=23.1 h=33.068
   lifeline0 y=108.136..157.842
   x=33.086   y=84.966    14    tl=25.018    "one"
   x=10       y=104.034   14    tl=71.19     "two longer"
   x=33.086   y=172.808   14    tl=25.018    "one"
   x=10       y=191.876   14    tl=71.19     "two longer"
```

`actor-w1`, source:

```
actor "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=86.2 y=71.344 w=23.1 h=33.068
   lifeline0 y=105.412..155.118
   x=10       y=84.966    14 B  tl=31.542    "Bold"
   x=45.182   y=84.966    14    tl=25.018    "one"
   x=13.082   y=101.896   12    tl=54.036    "small two"
   x=10       y=170.084   14 B  tl=31.542    "Bold"
   x=45.182   y=170.084   14    tl=25.018    "one"
   x=13.082   y=187.014   12    tl=54.036    "small two"
```

`boundary-v9`, source:

```
boundary "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=97.19 y=46.068 w=23.1 h=33.068
   lifeline0 y=80.136..129.842
   x=33.086   y=56.966    14    tl=25.018    "one"
   x=10       y=76.034    14    tl=71.19     "two longer"
   x=33.086   y=144.808   14    tl=25.018    "one"
   x=10       y=163.876   14    tl=71.19     "two longer"
```

`boundary-w1`, source:

```
boundary "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=86.2 y=43.344 w=23.1 h=33.068
   lifeline0 y=77.412..127.118
   x=10       y=56.966    14 B  tl=31.542    "Bold"
   x=45.182   y=56.966    14    tl=25.018    "one"
   x=13.082   y=73.896    12    tl=54.036    "small two"
   x=10       y=142.084   14 B  tl=31.542    "Bold"
   x=45.182   y=142.084   14    tl=25.018    "one"
   x=13.082   y=159.014   12    tl=54.036    "small two"
```

`bracket-b1`, source:

```
A -> B : [Tech]
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13    tl=37.388    "[Tech]"
```

`bracket-b2`, source:

```
A -> B : a [b] c
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13    tl=36.842    "a [b] c"
```

`bracket-b3`, source:

```
A -> B : x ]y[
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13    tl=25.441    "x ]y["
```

`bracket-b4`, source:

```
A -> B : //<size:12>[JSON/HTTPS]</size>//
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..92.412
   x=28.473   y=68.896    12 I  tl=70.752    "[JSON/HTTPS]"
```

`bracket-b7`, source:

```
participant "[Tech]" as P
P -> B : m
```

```
   head0 x=10 y=10 w=54.264 h=33.068
   lifeline0 y=44.068..93.774
   x=17       y=31.966    14    tl=40.264    "[Tech]"
   x=17       y=115.74    14    tl=40.264    "[Tech]"
```

`bracket-b8`, source:

```
A -> B : [b
```

```
   head0 x=10 y=10 w=22.946 h=33.068
   lifeline0 y=44.068..93.774
   x=28.473   y=69.965    13    tl=12.272    "[b"
```

`collections-v9`, source:

```
collections "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=14 y=10 w=85.19 h=52.136
   lifeline0 y=67.136..116.842
   x=40.086   y=35.966    14    tl=25.018    "one"
   x=17       y=55.034    14    tl=71.19     "two longer"
   x=40.086   y=142.808   14    tl=25.018    "one"
   x=17       y=161.876   14    tl=71.19     "two longer"
```

`collections-w1`, source:

```
collections "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=14 y=10 w=74.2 h=49.412
   lifeline0 y=64.412..114.118
   x=17       y=35.966    14 B  tl=31.542    "Bold"
   x=52.182   y=35.966    14    tl=25.018    "one"
   x=20.082   y=52.896    12    tl=54.036    "small two"
   x=17       y=140.084   14 B  tl=31.542    "Bold"
   x=52.182   y=140.084   14    tl=25.018    "one"
   x=20.082   y=157.014   12    tl=54.036    "small two"
```

`control-v9`, source:

```
control "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=97.19 y=46.068 w=23.1 h=33.068
   lifeline0 y=80.136..129.842
   x=33.086   y=56.966    14    tl=25.018    "one"
   x=10       y=76.034    14    tl=71.19     "two longer"
   x=33.086   y=144.808   14    tl=25.018    "one"
   x=10       y=163.876   14    tl=71.19     "two longer"
```

`control-w1`, source:

```
control "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=86.2 y=43.344 w=23.1 h=33.068
   lifeline0 y=77.412..127.118
   x=10       y=56.966    14 B  tl=31.542    "Bold"
   x=45.182   y=56.966    14    tl=25.018    "one"
   x=13.082   y=73.896    12    tl=54.036    "small two"
   x=10       y=142.084   14 B  tl=31.542    "Bold"
   x=45.182   y=142.084   14    tl=25.018    "one"
   x=13.082   y=159.014   12    tl=54.036    "small two"
```

`database-v9`, source:

```
database "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=97.19 y=60.068 w=23.1 h=33.068
   lifeline0 y=94.136..143.842
   x=33.086   y=70.966    14    tl=25.018    "one"
   x=10       y=90.034    14    tl=71.19     "two longer"
   x=33.086   y=158.808   14    tl=25.018    "one"
   x=10       y=177.876   14    tl=71.19     "two longer"
```

`database-w1`, source:

```
database "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=86.2 y=57.344 w=23.1 h=33.068
   lifeline0 y=91.412..141.118
   x=10       y=70.966    14 B  tl=31.542    "Bold"
   x=45.182   y=70.966    14    tl=25.018    "one"
   x=13.082   y=87.896    12    tl=54.036    "small two"
   x=10       y=156.084   14 B  tl=31.542    "Bold"
   x=45.182   y=156.084   14    tl=25.018    "one"
   x=13.082   y=173.014   12    tl=54.036    "small two"
```

`empty-heading`, source:

```
participant "= " as P
A -> P : m
```

```
   head0 x=10 y=10 w=18.68 h=38.516
   lifeline0 y=49.516..99.222
   x=17       y=36.242    18 B  tl=-         "<NBSP>"
   x=17       y=125.464   18 B  tl=-         "<NBSP>"
```

`entity-v9`, source:

```
entity "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=97.19 y=46.068 w=23.1 h=33.068
   lifeline0 y=80.136..129.842
   x=33.086   y=56.966    14    tl=25.018    "one"
   x=10       y=76.034    14    tl=71.19     "two longer"
   x=33.086   y=144.808   14    tl=25.018    "one"
   x=10       y=163.876   14    tl=71.19     "two longer"
```

`entity-w1`, source:

```
entity "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=86.2 y=43.344 w=23.1 h=33.068
   lifeline0 y=77.412..127.118
   x=10       y=56.966    14 B  tl=31.542    "Bold"
   x=45.182   y=56.966    14    tl=25.018    "one"
   x=13.082   y=73.896    12    tl=54.036    "small two"
   x=10       y=142.084   14 B  tl=31.542    "Bold"
   x=45.182   y=142.084   14    tl=25.018    "one"
   x=13.082   y=159.014   12    tl=54.036    "small two"
```

`italic-name`, source:

```
participant "//W//" as P
P -> A
```

```
   head0 x=10 y=10 w=25.984 h=33.068
   lifeline0 y=44.068..76.068
   x=17       y=31.966    14 I  tl=-         "W"
   x=17       y=98.034    14 I  tl=-         "W"
```

`mixed-sizes`, source:

```
participant c1 [
<size:12>small</size> and <size:18>big</size>
next
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=103.072 h=57.584
   lifeline0 y=68.584..118.29
   x=17       y=38        12    tl=29.892    "small"
   x=50.532   y=37.414    14    tl=25.116    "and"
   x=79.288   y=36.242    18    tl=26.784    "big"
   x=47.032   y=56.482    14    tl=29.008    "next"
   x=17       y=146.29    12    tl=29.892    "small"
   x=50.532   y=145.704   14    tl=25.116    "and"
   x=79.288   y=144.532   18    tl=26.784    "big"
   x=47.032   y=164.772   14    tl=29.008    "next"
```

`participant-v1`, source:

```
participant c1 [
first line
second line
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=88.466 h=52.136
   lifeline0 y=63.136..112.842
   x=27.542   y=31.966    14    tl=53.382    "first line"
   x=17       y=51.034    14    tl=74.466    "second line"
   x=27.542   y=134.808   14    tl=53.382    "first line"
   x=17       y=153.876   14    tl=74.466    "second line"
```

`participant-v2`, source:

```
participant c1 [
== Single-Page App
//<size:12>[JavaScript]</size>//
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=143.528 h=52.136
   lifeline0 y=63.136..112.842
   x=17       y=34.104    16 B  tl=129.528   "Single-Page App"
   x=51.878   y=51.62     12 I  tl=59.772    "[JavaScript]"
   x=17       y=136.946   16 B  tl=129.528   "Single-Page App"
   x=51.878   y=154.462   12 I  tl=59.772    "[JavaScript]"
```

`participant-v3`, source:

```
participant c1 <<container>> [
== Name
//<size:12>[Tech]</size>//
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=86.562 h=71.204
   lifeline0 y=82.204..131.91
   x=17       y=31.966    14 I  tl=72.562    "«container»"
   x=29.721   y=53.172    16 B  tl=47.12     "Name"
   x=37.609   y=70.688    12 I  tl=31.344    "[Tech]"
   x=17       y=153.876   14 I  tl=72.562    "«container»"
   x=29.721   y=175.082   16 B  tl=47.12     "Name"
   x=37.609   y=192.598   12 I  tl=31.344    "[Tech]"
```

`participant-v4`, source:

```
hide stereotype
participant c1 <<container>> [
== Name
//<size:12>[Tech]</size>//
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=61.12 h=52.136
   lifeline0 y=63.136..112.842
   x=17       y=34.104    16 B  tl=47.12     "Name"
   x=24.888   y=51.62     12 I  tl=31.344    "[Tech]"
   x=17       y=136.946   16 B  tl=47.12     "Name"
   x=24.888   y=154.462   12 I  tl=31.344    "[Tech]"
```

`participant-v5`, source:

```
participant c1 [
= Big
body
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=46.83 h=57.584
   lifeline0 y=68.584..118.29
   x=18.864   y=36.242    18 B  tl=29.101    "Big"
   x=17       y=56.482    14    tl=32.83     "body"
   x=18.864   y=144.532   18 B  tl=29.101    "Big"
   x=17       y=164.772   14    tl=32.83     "body"
```

`participant-v6`, source:

```
participant c1 [
plain **bold** tail
second
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=104.804 h=52.136
   lifeline0 y=63.136..112.842
   x=17       y=31.966    14    tl=32.34     "plain"
   x=52.98    y=31.966    14 B  tl=31.052    "bold"
   x=87.672   y=31.966    14    tl=20.132    "tail"
   x=38.875   y=51.034    14    tl=47.054    "second"
   x=17       y=134.808   14    tl=32.34     "plain"
   x=52.98    y=134.808   14 B  tl=31.052    "bold"
   x=87.672   y=134.808   14    tl=20.132    "tail"
   x=38.875   y=153.876   14    tl=47.054    "second"
```

`participant-v7`, source:

```
participant c1 [
only line
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=69.286 h=33.068
   lifeline0 y=44.068..93.774
   x=17       y=31.966    14    tl=55.286    "only line"
   x=17       y=115.74    14    tl=55.286    "only line"
```

`participant-v8`, source:

```
participant c1 [
top

bottom
]
c1 -> B : m
```

```
   head0 x=10 y=10 w=62.748 h=71.204
   lifeline0 y=82.204..131.91
   x=30.307   y=31.966    14    tl=22.134    "top"
   x=39.554   y=51.034    14    tl=-         "<NBSP>"
   x=17       y=70.102    14    tl=48.748    "bottom"
   x=30.307   y=153.876   14    tl=22.134    "top"
   x=39.554   y=172.944   14    tl=-         "<NBSP>"
   x=17       y=192.012   14    tl=48.748    "bottom"
```

`participant-v9`, source:

```
participant "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=10 y=10 w=85.19 h=52.136
   lifeline0 y=63.136..112.842
   x=40.086   y=31.966    14    tl=25.018    "one"
   x=17       y=51.034    14    tl=71.19     "two longer"
   x=40.086   y=134.808   14    tl=25.018    "one"
   x=17       y=153.876   14    tl=71.19     "two longer"
```

`participant-w1`, source:

```
participant "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=10 y=10 w=74.2 h=49.412
   lifeline0 y=60.412..110.118
   x=17       y=31.966    14 B  tl=31.542    "Bold"
   x=52.182   y=31.966    14    tl=25.018    "one"
   x=20.082   y=48.896    12    tl=54.036    "small two"
   x=17       y=132.084   14 B  tl=31.542    "Bold"
   x=52.182   y=132.084   14    tl=25.018    "one"
   x=20.082   y=149.014   12    tl=54.036    "small two"
```

`q-ah`, source:

```
actor "== H\nbody" as c1
c1 -> B : m
```

```
   head0 x=58.83 y=76.792 w=23.1 h=33.068
   lifeline0 y=110.86..160.566
   x=20.237   y=87.104    16 B  tl=-         "H"
   x=10       y=106.758   14    tl=32.83     "body"
   x=20.237   y=177.67    16 B  tl=-         "H"
   x=10       y=197.324   14    tl=32.83     "body"
```

`q-h1`, source:

```
participant "= Big" as c1
c1 -> B : m
```

```
   head0 x=10 y=10 w=43.101 h=38.516
   lifeline0 y=49.516..99.222
   x=17       y=36.242    18 B  tl=29.101    "Big"
   x=17       y=125.464   18 B  tl=29.101    "Big"
```

`q-h2`, source:

```
participant "== H\nbody" as c1
c1 -> B : m
```

```
   head0 x=10 y=10 w=46.83 h=54.86
   lifeline0 y=65.86..115.566
   x=27.237   y=34.104    16 B  tl=-         "H"
   x=17       y=53.758    14    tl=32.83     "body"
   x=27.237   y=139.67    16 B  tl=-         "H"
   x=17       y=159.324   14    tl=32.83     "body"
```

`queue-v9`, source:

```
queue "one\ntwo longer" as c1
c1 -> B : m
```

```
   head0 x=111.19 y=24.068 w=23.1 h=33.068
   lifeline0 y=58.136..107.842
   x=38.086   y=29.966    14    tl=25.018    "one"
   x=15       y=49.034    14    tl=71.19     "two longer"
   x=38.086   y=127.808   14    tl=25.018    "one"
   x=15       y=146.876   14    tl=71.19     "two longer"
```

`queue-w1`, source:

```
queue "**Bold** one\n<size:12>small two</size>" as c1
c1 -> B : m
```

```
   head0 x=100.2 y=21.344 w=23.1 h=33.068
   lifeline0 y=55.412..105.118
   x=15       y=29.966    14 B  tl=31.542    "Bold"
   x=50.182   y=29.966    14    tl=25.018    "one"
   x=18.082   y=46.896    12    tl=54.036    "small two"
   x=15       y=125.084   14 B  tl=31.542    "Bold"
   x=50.182   y=125.084   14    tl=25.018    "one"
   x=18.082   y=142.014   12    tl=54.036    "small two"
```


### T12. Box titles and notes (CR-4)

Read off 1.2026.8's own SVGs, the `oracle/place-*` fixtures as first recorded (`t*`
are burl-p8's, plantuml.burl note 36; the rest burl-44's, note 37).
U+00A0 is written `<NBSP>`.

`t01`, source:

```
box " lead"
participant A
end box
A -> B : msg
```

```
   box x=16 w=54.979 h=145.548
   x=31.38     y=24.897    13 B  tl=27.599  "lead"
   x=50.49     y=92.671    13 -  tl=26.377  "msg"
```

`t05`, source:

```
box "   "
participant A
end box
A -> B : msg
```

```
   box x=16 w=34.14 h=145.548
   x=28        y=24.897    13 B  tl=10.14   "<NBSP><NBSP><NBSP>"
   x=40.07     y=92.671    13 -  tl=26.377  "msg"
```

`u03`, source:

```
box "a\n lead"
participant A
end box
A -> A : m
```

```
   box x=16 w=81.49 h=176.254
   x=41.255    y=24.897    13 B  tl=-       "a"
   x=44.635    y=42.603    13 B  tl=27.599  "lead"
```

`u04`, source:

```
box "a\ntrail \nlongerline"
participant A
end box
A -> A : m
```

```
   box x=16 w=99.043 h=193.96
   x=32.479    y=24.897    13 B  tl=-       "a"
   x=32.479    y=42.603    13 B  tl=26.094  "trail"
   x=32.479    y=60.309    13 B  tl=66.086  "longerline"
```

`u06`, source:

```
box "= h "
participant A
end box
A -> A : m
```

```
   box x=16 w=71.519 h=163.996
   x=46.241    y=29.173    17 B  tl=-       "h"
```

`u14`, source:

```
box " <size:20>s</size>"
participant A
end box
A -> A : m
```

```
   box x=16 w=72.792 h=168.082
   x=45.604    y=34.431    13 B  tl=-       "<NBSP>"
   x=48.984    y=32.38     20 B  tl=-       "s"
```

`w00`, source:

```
box "xéy"
participant A
end box
A -> A : m
```

```
   box x=16 w=77.029 h=158.548
   x=43.486    y=24.897    13 B  tl=22.058  "xéy"
```

`q01`, source:

```
A -> B : m
note over A :  = h
```

```
   x=21        y=111.947   17 B  tl=-       "h"
```

`q04`, source:

```
A -> B : m
note over A : a\n<size:20>b</size>\nc
```

```
   x=21        y=107.671   13 -  tl=-       "a"
   x=21        y=132.86    20 -  tl=-       "b"
   x=21        y=152.617   13 -  tl=-       "c"
```

`q05`, source:

```
A -> B : m
note over A :  lead **b** 
```

```
   x=21        y=107.671   13 -  tl=25.974  "lead"
   x=50.354    y=107.671   13 B  tl=-       "b"
```

`n2`, source:

```
A -> B : m
note over A : x\n==\ny
```

```
   x=21        y=107.671   13 -  tl=-       "x"
   x=21        y=129.377   13 -  tl=-       "y"
```

`n6`, source:

```
A -> B : m
note over A : x\n= =\ny
```

```
   x=21        y=107.671   13 -  tl=-       "x"
   x=21        y=129.653   17 B  tl=-       "="
   x=21        y=148.531   13 -  tl=-       "y"
```

`k1`, source:

```
box "x\n= h "
participant A
end box
A -> A : m
```

```
   box x=16 w=73.729 h=181.702
   x=45.136    y=24.897    13 B  tl=-       "x"
   x=45.136    y=46.879    17 B  tl=15.457  "h<NBSP>"
```

### T13. OpenIconic icons (`<&star>`), in labels and notes

Measured 2026-11-07 by lane-puml-openiconic on the picture oracle's jar,
through `~/.claude/burl-heavyslot.sh`. Each block is reduced from
1.2026.8's SVG by `tr.pl` (in the lane's set on plantuml.burl note 57):
the canvas, then in document order every path with a fill and no style
(an icon) and every text but the heads' 14-point names, as x, y, size,
`B`/`I` or `-`, and `textLength` (`tl=-` where none is written). Every
source is `@startuml`, the lines shown, `@enduml`.
`spec/render_icon_spec.cr` reads these blocks and holds the shard to them.

Drawn by 1.2026.8 and refused by the shard by name, with no block:
`p05` (`<color:red><&star> icon</color>`, a colour run), `p06`
(`<&star{scale=2}>`), `p07` (`<#green&star>`), `p08`
(`<&star,color=blue>`), `p14` (an icon in a title and a participant
name), `p17` (an icon in a group label and a divider) and `p21`
(`autonumber`, `A -> B : <&star>`).

`p01`, source:

```
participant A
participant B
A -> B : <&star> icon
```

```
   canvas 107 x 138
   path fill=#000000 M33.806,61.857 L32.723,65.107 L29.473,65.107 L32.181,67.274 L31.098,70.524 L33.806,68.357 L36.515,70.524 L35.431,67.274 L38.14,65.107 L34.89,65.107 L33.806,61.857
   text x=42.52 y=69.965 13 - tl=25.493 "icon"
```

`p02`, source:

```
participant A
participant B
A -> B : x<&star>x
```

```
   canvas 92 x 138
   text x=28.473 y=69.965 13 - tl=- "x"
   path fill=#000000 M40.683,61.857 L39.6,65.107 L36.35,65.107 L39.058,67.274 L37.975,70.524 L40.683,68.357 L43.392,70.524 L42.308,67.274 L45.017,65.107 L41.767,65.107 L40.683,61.857
   text x=46.017 y=69.965 13 - tl=- "x"
```

`p03`, source:

```
participant A
participant B
A -> B : **<&star> icon**
```

```
   canvas 109 x 138
   path fill=#000000 M33.806,61.857 L32.723,65.107 L29.473,65.107 L32.181,67.274 L31.098,70.524 L33.806,68.357 L36.515,70.524 L35.431,67.274 L38.14,65.107 L34.89,65.107 L33.806,61.857
   text x=42.52 y=69.965 13 B tl=27.118 "icon"
```

`p33`, source:

```
participant A
participant B
A -> B : <i><&star> icon</i>
```

```
   canvas 106 x 138
   path fill=#000000 M33.806,61.857 L32.723,65.107 L29.473,65.107 L32.181,67.274 L31.098,70.524 L33.806,68.357 L36.515,70.524 L35.431,67.274 L38.14,65.107 L34.89,65.107 L33.806,61.857
   text x=42.52 y=69.965 13 I tl=24.089 "icon"
```

`p15`, source:

```
skinparam arrowFontSize 20
participant A
participant B
A -> B : <&star> icon
```

```
   canvas 127 x 148
   path fill=#000000 M36.14,64.975 L34.473,69.975 L29.473,69.975 L33.64,73.308 L31.973,78.308 L36.14,74.975 L40.306,78.308 L38.64,73.308 L42.806,69.975 L37.806,69.975 L36.14,64.975
   text x=49.006 y=77.448 20 - tl=39.22 "icon"
```

`p04`, source:

```
participant A
participant B
A -> B : <size:24><&star> icon</size>
```

```
   canvas 139 x 153
   path fill=#000000 M37.473,66.756 L35.473,72.756 L29.473,72.756 L34.473,76.756 L32.473,82.756 L37.473,78.756 L42.473,82.756 L40.473,76.756 L45.473,72.756 L39.473,72.756 L37.473,66.756
   text x=52.713 y=81.724 24 - tl=47.064 "icon"
```

`p12`, source:

```
participant A
participant B
A -> B : <&star>
```

```
   canvas 78 x 129
   path fill=#000000 M33.806,56.068 L32.723,59.318 L29.473,59.318 L32.181,61.485 L31.098,64.735 L33.806,62.568 L36.515,64.735 L35.431,61.485 L38.14,59.318 L34.89,59.318 L33.806,56.068
```

`p22`, source:

```
participant A
participant B
A -> B : <&star><size:24><&star></size>
```

```
   canvas 96 x 139
   path fill=#000000 M33.806,66.151 L32.723,69.401 L29.473,69.401 L32.181,71.568 L31.098,74.818 L33.806,72.651 L36.515,74.818 L35.431,71.568 L38.14,69.401 L34.89,69.401 L33.806,66.151
   path fill=#000000 M48.14,56.068 L46.14,62.068 L40.14,62.068 L45.14,66.068 L43.14,72.068 L48.14,68.068 L53.14,72.068 L51.14,66.068 L56.14,62.068 L50.14,62.068 L48.14,56.068
```

`p16`, source:

```
participant A
participant B
A -> B : <&star> icon\n<&star> two
```

```
   canvas 107 x 156
   path fill=#000000 M33.806,61.857 L32.723,65.107 L29.473,65.107 L32.181,67.274 L31.098,70.524 L33.806,68.357 L36.515,70.524 L35.431,67.274 L38.14,65.107 L34.89,65.107 L33.806,61.857
   text x=42.52 y=69.965 13 - tl=25.493 "icon"
   path fill=#000000 M33.806,79.563 L32.723,82.813 L29.473,82.813 L32.181,84.98 L31.098,88.23 L33.806,86.063 L36.515,88.23 L35.431,84.98 L38.14,82.813 L34.89,82.813 L33.806,79.563
   text x=42.52 y=87.671 13 - tl=22.776 "two"
```

`p27`, source:

```
participant A
participant B
A -> B : x\n<&star>\ny
```

```
   canvas 78 x 165
   text x=28.473 y=69.965 13 - tl=- "x"
   path fill=#000000 M33.806,73.774 L32.723,77.024 L29.473,77.024 L32.181,79.191 L31.098,82.441 L33.806,80.274 L36.515,82.441 L35.431,79.191 L38.14,77.024 L34.89,77.024 L33.806,73.774
   text x=28.473 y=96.338 13 - tl=- "y"
```

`p20`, source:

```
participant A
participant B
autonumber
A -> B : <&star> icon
```

```
   canvas 119 x 138
   text x=28.473 y=69.965 13 B tl=- "1"
   path fill=#000000 M45.649,61.857 L44.565,65.107 L41.315,65.107 L44.024,67.274 L42.94,70.524 L45.649,68.357 L48.357,70.524 L47.274,67.274 L49.982,65.107 L46.732,65.107 L45.649,61.857
   text x=54.362 y=69.965 13 - tl=25.493 "icon"
```

`p29`, source:

```
participant A
participant B
autonumber
A -> B : <&star> icon\nsecond
```

```
   canvas 123 x 156
   text x=28.473 y=78.818 13 B tl=- "1"
   path fill=#000000 M45.649,61.857 L44.565,65.107 L41.315,65.107 L44.024,67.274 L42.94,70.524 L45.649,68.357 L48.357,70.524 L47.274,67.274 L49.982,65.107 L46.732,65.107 L45.649,61.857
   text x=54.362 y=69.965 13 - tl=25.493 "icon"
   text x=40.315 y=87.671 13 - tl=43.693 "second"
```

`p30`, source:

```
participant A
participant B
A -> B : <&star> <&star>
```

```
   canvas 92 x 138
   path fill=#000000 M33.806,61.857 L32.723,65.107 L29.473,65.107 L32.181,67.274 L31.098,70.524 L33.806,68.357 L36.515,70.524 L35.431,67.274 L38.14,65.107 L34.89,65.107 L33.806,61.857
   text x=39.14 y=69.965 13 - tl=- "<NBSP>"
   path fill=#000000 M47.853,61.857 L46.77,65.107 L43.52,65.107 L46.228,67.274 L45.145,70.524 L47.853,68.357 L50.561,70.524 L49.478,67.274 L52.186,65.107 L48.936,65.107 L47.853,61.857
```

`p13`, source:

```
participant A
participant B
A -> B : <&arrow-circle-bottom> <&aperture>
```

```
   canvas 92 x 138
   path fill=#000000 M33.806,61.857 C31.412,61.857 29.473,63.796 29.473,66.191 C29.473,68.585 31.412,70.524 33.806,70.524 C36.2,70.524 38.14,68.585 38.14,66.191 C38.14,63.796 36.2,61.857 33.806,61.857 M32.723,62.941 L34.89,62.941 L34.89,66.191 L37.056,66.191 L33.806,69.441 L30.556,66.191 L32.723,66.191 L32.723,62.941
   text x=39.14 y=69.965 13 - tl=- "<NBSP>"
   path fill=#000000 M47.853,61.857 C47.105,61.857 46.401,62.063 45.784,62.399 L49.272,64.934 L50.085,62.496 C49.435,62.106 48.665,61.857 47.853,61.857 M44.874,63.081 C44.05,63.872 43.52,64.966 43.52,66.201 C43.52,66.472 43.541,66.721 43.585,66.981 L46.932,64.576 L44.863,63.081 M50.973,63.222 L49.651,67.285 L52.024,67.285 C52.11,66.938 52.197,66.581 52.197,66.201 C52.197,65.042 51.72,64.002 50.973,63.222 M45.86,66.711 L43.964,68.065 C44.56,69.289 45.697,70.221 47.084,70.47 L45.86,66.711 M47.55,68.368 L48.232,70.502 C49.673,70.372 50.897,69.549 51.58,68.368 L47.55,68.368
```

`p10`, source:

```
participant A
participant B
A -> B : <&account-login> icon
```

```
   canvas 107 x 138
   path fill=#000000 M32.723,61.857 L32.723,62.941 L37.056,62.941 L37.056,68.357 L32.723,68.357 L32.723,69.441 L38.14,69.441 L38.14,61.857 L32.723,61.857 M33.806,64.024 L33.806,65.107 L29.473,65.107 L29.473,66.191 L33.806,66.191 L33.806,67.274 L35.973,65.649 L33.806,64.024
   text x=42.52 y=69.965 13 - tl=25.493 "icon"
```

`p32`, source:

```
participant A
participant B
A -> B : <&badge> icon
```

```
   canvas 107 x 138
   path fill=#000000 M33.806,61.857 C32.615,61.857 31.64,62.832 31.64,64.024 C31.64,65.216 32.615,66.191 33.806,66.191 C34.998,66.191 35.973,65.216 35.973,64.024 C35.973,62.832 34.998,61.857 33.806,61.857 M32.723,67.068 L32.723,70.524 L33.806,69.441 L34.89,70.524 L34.89,67.068 C34.554,67.187 34.185,67.274 33.806,67.274 C33.427,67.274 33.059,67.187 32.723,67.068
   text x=42.52 y=69.965 13 - tl=25.493 "icon"
```

`p18`, source:

```
participant A
participant B
A -> B : <&beaker> icon
```

```
   canvas 107 x 138
   path fill=#000000 M30.925,61.857 A0.542,0.542 0 0 0 31.098,62.941 L31.64,62.941 L31.64,64.468 C31.542,64.652 30.34,66.971 29.841,67.816 C29.668,68.097 29.473,68.476 29.473,68.964 C29.473,69.386 29.635,69.798 29.917,70.08 C30.199,70.361 30.61,70.524 31.033,70.524 L36.59,70.524 C37.002,70.524 37.392,70.351 37.674,70.08 L37.706,70.08 C37.988,69.798 38.15,69.386 38.15,68.964 C38.15,68.476 37.945,68.097 37.782,67.816 C37.284,66.971 36.081,64.652 35.984,64.468 L35.984,62.941 L36.525,62.941 A0.542,0.542 0 1 0 36.525,61.857 L31.109,61.857 A0.542,0.542 0 0 0 31.011,61.857 A0.542,0.542 0 0 0 30.946,61.857 M32.723,62.941 L34.89,62.941 L34.89,64.706 L34.955,64.804 C35.637,66.136 35.637,66.136 36.244,67.274 L31.369,67.274 C31.975,66.136 32.658,64.804 32.658,64.804 L32.723,64.706 L32.723,62.941
   text x=42.52 y=69.965 13 - tl=25.493 "icon"
```

`p11`, source:

```
participant A
participant B
A -> B : <&nosuchicon> icon
```

```
   canvas 96 x 138
   text x=31.853 y=69.965 13 - tl=25.493 "icon"
```

`p24`, source:

```
participant A
participant B
A -> B : <&Star> icon
```

```
   canvas 96 x 138
   text x=31.853 y=69.965 13 - tl=25.493 "icon"
```

`p19`, source:

```
participant A
participant B
A -> B : <&nosuchicon>
```

```
   canvas 77 x 138
   text x=28.473 y=69.965 13 - tl=- "<NBSP>"
```

`p25`, source:

```
participant A
participant B
A -> A : <&star> icon
```

```
   canvas 97 x 151
   path fill=#000000 M33.806,61.857 L32.723,65.107 L29.473,65.107 L32.181,67.274 L31.098,70.524 L33.806,68.357 L36.515,70.524 L35.431,67.274 L38.14,65.107 L34.89,65.107 L33.806,61.857
   text x=42.52 y=69.965 13 - tl=25.493 "icon"
```

`p26`, source:

```
participant A
participant B
A -> B : m
return <&star> icon
```

```
   canvas 107 x 170
   text x=28.473 y=69.965 13 - tl=- "m"
   path fill=#000000 M43.806,93.563 L42.723,96.813 L39.473,96.813 L42.181,98.98 L41.098,102.23 L43.806,100.063 L46.515,102.23 L45.431,98.98 L48.14,96.813 L44.89,96.813 L43.806,93.563
   text x=52.52 y=101.671 13 - tl=25.493 "icon"
```

`p34`, source:

```
skinparam arrowFontColor #FF0000
participant A
participant B
A -> B : <&star> icon
```

```
   canvas 107 x 138
   path fill=#ff0000 M33.806,61.857 L32.723,65.107 L29.473,65.107 L32.181,67.274 L31.098,70.524 L33.806,68.357 L36.515,70.524 L35.431,67.274 L38.14,65.107 L34.89,65.107 L33.806,61.857
   text x=42.52 y=69.965 13 - tl=25.493 "icon"
```

`p09`, source:

```
participant A
participant B
note left of A : <&star> icon
```

```
   canvas 136 x 144
   path fill=#000000 M26.333,67.857 L25.25,71.107 L22,71.107 L24.708,73.274 L23.625,76.524 L26.333,74.357 L29.042,76.524 L27.958,73.274 L30.667,71.107 L27.417,71.107 L26.333,67.857
   text x=35.047 y=75.965 13 - tl=25.493 "icon"
```

`p23`, source:

```
participant A
participant B
note over A : <&star>
```

```
   canvas 86 x 135
   path fill=#000000 M26.333,62.068 L25.25,65.318 L22,65.318 L24.708,67.485 L23.625,70.735 L26.333,68.568 L29.042,70.735 L27.958,67.485 L30.667,65.318 L27.417,65.318 L26.333,62.068
```

`p28`, source:

```
participant A
participant B
note over A
x
<&star>
y
end note
```

```
   canvas 86 x 171
   text x=21 y=75.965 13 - tl=- "x"
   path fill=#000000 M26.333,79.774 L25.25,83.024 L22,83.024 L24.708,85.191 L23.625,88.441 L26.333,86.274 L29.042,88.441 L27.958,85.191 L30.667,83.024 L27.417,83.024 L26.333,79.774
   text x=21 y=102.338 13 - tl=- "y"
```

`p31`, source:

```
participant A
participant B
note left of A : <&star> icon\n**bold** <&star>
```

```
   canvas 139 x 162
   path fill=#000000 M26.333,67.857 L25.25,71.107 L22,71.107 L24.708,73.274 L23.625,76.524 L26.333,74.357 L29.042,76.524 L27.958,73.274 L30.667,71.107 L27.417,71.107 L26.333,67.857
   text x=35.047 y=75.965 13 - tl=25.493 "icon"
   text x=21 y=93.671 13 B tl=28.834 "bold"
   text x=49.834 y=93.671 13 - tl=- "<NBSP>"
   path fill=#000000 M58.547,85.563 L57.464,88.813 L54.214,88.813 L56.922,90.98 L55.839,94.23 L58.547,92.063 L61.256,94.23 L60.172,90.98 L62.881,88.813 L59.631,88.813 L58.547,85.563
```

`p35`, source:

```
skinparam noteFontColor #0000FF
participant A
participant B
note over A : <&star> icon
```

```
   canvas 100 x 144
   path fill=#0000ff M26.333,67.857 L25.25,71.107 L22,71.107 L24.708,73.274 L23.625,76.524 L26.333,74.357 L29.042,76.524 L27.958,73.274 L30.667,71.107 L27.417,71.107 L26.333,67.857
   text x=35.047 y=75.965 13 - tl=25.493 "icon"
```

### T14. Underlines, literal `~` and rules with a title, in notes and labels

Measured 2026-11-07 by lane-puml-notecreole on the picture oracle's jar
(1.2026.8, `149874a`), through `~/.claude/burl-heavyslot.sh`. Each block
is one fixture, `spec/fixtures/render/oracle/notecreole-<name>`: its source
lines (every source is `@startuml`, `participant A`, `participant B`,
`participant C` where used, the lines shown, `@enduml`), then the jar's
SVG reduced to the canvas and, in document order, the note's outline, every
line and every text but the heads' names, with the note fill, fonts and
`lengthAdjust` dropped. The lifelines' dashed lines are left out, and a
label's arrow is kept. `spec/render_note_creole_spec.cr` holds the shard to
the full SVGs: their geometry in order, each text's weight, style,
decoration and size, and each line's stroke.

The `~` forms that 1.2026.8 draws otherwise and the shard refuses by name,
with no block (each probed in a note and in a label, which agree): `~|`
(drawn as written, refused for its `|`), `~*x*` (`*x*`), `~<b>x</b>`
(`<b>x</b>` as written), `a~.` (`a.`), `~-` (`-`), `~**b**` (`**b**`),
`~//i//` (`//i//`), `~[[x]]` (`[[x]]`), `~&#65;` (`~A`). Struck text inside
a line, `note over A : x --s-- y`, draws `x`, then `s` with
`text-decoration="line-through"`, then `y`, and is refused by name, as is
`A -> B : --strike--`, which draws a rule as an hnote does (7 each side of
the title, the label's padding).

`r-after-line`:

```
note over A : x\n--s--
--
canvas 88 x 171
path d="M15,57.068 L15,111.068 L50,111.068 L50,67.068 L40,57.068 L15,57.068" stroke=#181818,0.5
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#181818,0.5
text x="21" y="75.965" "x"
line x1="16" y1="88.627" x2="29.5" y2="88.627" stroke=#181818,1
text x="29.5" y="93.171" "s"
line x1="35.727" y1="88.627" x2="49.227" y2="88.627" stroke=#181818,1
```

`r-before-line`:

```
note over A : --s--\nx
--
canvas 88 x 166
path d="M15,57.068 L15,106.068 L50,106.068 L50,67.068 L40,57.068 L15,57.068" stroke=#181818,0.5
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#181818,0.5
text x="21" y="93.671" "x"
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" "s"
line x1="35.727" y1="70.921" x2="49.227" y2="70.921" stroke=#181818,1
```

`r-block`:

```
note over A
--strike--
<u>u</u> ~escaped
end note
--
canvas 151 x 166
path d="M15,57.068 L15,106.068 L111,106.068 L111,67.068 L101,57.068 L15,57.068" stroke=#181818,0.5
path d="M101,57.068 L101,67.068 L111,67.068 L101,57.068" stroke=#181818,0.5
text x="21" y="93.671" text-decoration="underline" "u"
text x="32.414" y="93.671" textLength="57.85" "~escaped"
line x1="16" y1="70.921" x2="46.174" y2="70.921" stroke=#181818,1
text x="46.174" y="75.465" textLength="33.917" "strike"
line x1="80.091" y1="70.921" x2="110.264" y2="70.921" stroke=#181818,1
```

`r-bold-title`:

```
note over A : --<b>t</b>--
--
canvas 120 x 153
path d="M15,57.068 L15,93.068 L49,93.068 L49,67.068 L39,57.068 L15,57.068" stroke=#181818,0.5
path d="M39,57.068 L39,67.068 L49,67.068 L39,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" font-weight="700" "t"
line x1="34.599" y1="70.921" x2="48.099" y2="70.921" stroke=#181818,1
```

`r-border-colour`:

```
skinparam noteBorderColor red
note over A : --s--
--
canvas 88 x 153
path d="M15,57.068 L15,93.068 L50,93.068 L50,67.068 L40,57.068 L15,57.068" stroke=#F00,0.5
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#F00,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#F00,1
text x="29.5" y="75.465" "s"
line x1="35.727" y1="70.921" x2="49.227" y2="70.921" stroke=#F00,1
```

`r-border-thickness`:

```
skinparam noteBorderThickness 3
note over A : --s--
--
canvas 88 x 153
path d="M15,57.068 L15,93.068 L50,93.068 L50,67.068 L40,57.068 L15,57.068" stroke=#181818,3
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#181818,3
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" "s"
line x1="35.727" y1="70.921" x2="49.227" y2="70.921" stroke=#181818,1
```

`r-dashes-in-title`:

```
note over A : --a--b--
--
canvas 129 x 153
path d="M15,57.068 L15,93.068 L67,93.068 L67,67.068 L57,57.068 L15,57.068" stroke=#181818,0.5
path d="M57,57.068 L57,67.068 L67,67.068 L57,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" textLength="23.66" "a--b"
line x1="53.16" y1="70.921" x2="66.66" y2="70.921" stroke=#181818,1
```

`r-hnote-after-line`:

```
hnote over A : x\n--s--
--
canvas 86 x 160
polygon points="25,57.068,35,57.068,45,78.068,35,100.068,25,100.068,15,78.068,25,57.068" style="stroke:#181818;stroke-width:0.5;stroke-linejoin:miter;stroke-miterlimit:10;"
text x="27" y="74.965" "x"
line x1="15" y1="87.627" x2="27.325" y2="87.627" stroke=#181818,1
text x="27.325" y="92.171" "s"
line x1="33.552" y1="87.627" x2="45.877" y2="87.627" stroke=#181818,1
```

`r-hnote-beside-self`:

```
A -> A : self
hnote right : --t--
--
canvas 126 x 153
line x1="21.473" y1="75.774" x2="63.473" y2="75.774" stroke=#181818,1
line x1="63.473" y1="75.774" x2="63.473" y2="88.774" stroke=#181818,1
line x1="22.473" y1="88.774" x2="63.473" y2="88.774" stroke=#181818,1
text x="28.473" y="69.965" textLength="21.385" "self"
path d="M76.473,57.068 L76.473,93.068 L109.473,93.068 L109.473,67.068 L99.473,57.068 L76.473,57.068" stroke=#181818,0.5
path d="M99.473,57.068 L99.473,67.068 L109.473,67.068 L99.473,57.068" stroke=#181818,0.5
line x1="77.473" y1="70.921" x2="90.973" y2="70.921" stroke=#181818,1
text x="90.973" y="75.465" "t"
line x1="95.666" y1="70.921" x2="109.166" y2="70.921" stroke=#181818,1
```

`r-hnote-bold-title`:

```
hnote over A : --<b>t</b>--
--
canvas 85 x 142
polygon points="25,57.068,34,57.068,44,69.068,34,82.068,25,82.068,15,69.068,25,57.068" style="stroke:#181818;stroke-width:0.5;stroke-linejoin:miter;stroke-miterlimit:10;"
line x1="15" y1="69.921" x2="27" y2="69.921" stroke=#181818,1
text x="27" y="74.465" font-weight="700" "t"
line x1="32.099" y1="69.921" x2="44.099" y2="69.921" stroke=#181818,1
```

`r-hnote-border-colour`:

```
skinparam noteBorderColor red
hnote over A : --s--
--
canvas 85 x 142
polygon points="25,57.068,35,57.068,45,69.068,35,82.068,25,82.068,15,69.068,25,57.068" style="stroke:#F00;stroke-width:0.5;stroke-linejoin:miter;stroke-miterlimit:10;"
line x1="15" y1="69.921" x2="27" y2="69.921" stroke=#F00,1
text x="27" y="74.465" "s"
line x1="33.227" y1="69.921" x2="45.227" y2="69.921" stroke=#F00,1
```

`r-hnote`:

```
hnote over A : --strike--
--
canvas 132 x 142
polygon points="25,57.068,62,57.068,72,69.068,62,82.068,25,82.068,15,69.068,25,57.068" style="stroke:#181818;stroke-width:0.5;stroke-linejoin:miter;stroke-miterlimit:10;"
line x1="15" y1="69.921" x2="27" y2="69.921" stroke=#181818,1
text x="27" y="74.465" textLength="33.917" "strike"
line x1="60.917" y1="69.921" x2="72.917" y2="69.921" stroke=#181818,1
```

`r-note-beside-self`:

```
A -> A : self
note right : --t--
--
canvas 126 x 153
line x1="21.473" y1="75.774" x2="63.473" y2="75.774" stroke=#181818,1
line x1="63.473" y1="75.774" x2="63.473" y2="88.774" stroke=#181818,1
line x1="22.473" y1="88.774" x2="63.473" y2="88.774" stroke=#181818,1
text x="28.473" y="69.965" textLength="21.385" "self"
path d="M76.473,57.068 L76.473,93.068 L109.473,93.068 L109.473,67.068 L99.473,57.068 L76.473,57.068" stroke=#181818,0.5
path d="M99.473,57.068 L99.473,67.068 L109.473,67.068 L99.473,57.068" stroke=#181818,0.5
line x1="77.473" y1="70.921" x2="90.973" y2="70.921" stroke=#181818,1
text x="90.973" y="75.465" "t"
line x1="95.666" y1="70.921" x2="109.166" y2="70.921" stroke=#181818,1
```

`r-note-left-of-self`:

```
A -> A : self
note left : x\n--title--
--
canvas 144 x 171
line x1="72.426" y1="75.774" x2="114.426" y2="75.774" stroke=#181818,1
line x1="114.426" y1="75.774" x2="114.426" y2="88.774" stroke=#181818,1
line x1="73.426" y1="88.774" x2="114.426" y2="88.774" stroke=#181818,1
text x="79.426" y="69.965" textLength="21.385" "self"
path d="M15,57.068 L15,111.068 L67,111.068 L67,67.068 L57,57.068 L15,57.068" stroke=#181818,0.5
path d="M57,57.068 L57,67.068 L67,67.068 L57,57.068" stroke=#181818,0.5
text x="21" y="75.965" "x"
line x1="16" y1="88.627" x2="29.5" y2="88.627" stroke=#181818,1
text x="29.5" y="93.171" textLength="23.426" "title"
line x1="52.926" y1="88.627" x2="66.426" y2="88.627" stroke=#181818,1
```

`r-note-left`:

```
note left of B : --strike--
--
canvas 138 x 153
path d="M15,57.068 L15,93.068 L77,93.068 L77,67.068 L67,57.068 L15,57.068" stroke=#181818,0.5
path d="M67,57.068 L67,67.068 L77,67.068 L67,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" textLength="33.917" "strike"
line x1="63.417" y1="70.921" x2="76.917" y2="70.921" stroke=#181818,1
```

`r-note`:

```
note over A : --strike--
--
canvas 134 x 153
path d="M15,57.068 L15,93.068 L77,93.068 L77,67.068 L67,57.068 L15,57.068" stroke=#181818,0.5
path d="M67,57.068 L67,67.068 L77,67.068 L67,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" textLength="33.917" "strike"
line x1="63.417" y1="70.921" x2="76.917" y2="70.921" stroke=#181818,1
```

`r-note-right`:

```
note right of A : --strike--
--
canvas 109 x 153
path d="M26.473,57.068 L26.473,93.068 L88.473,93.068 L88.473,67.068 L78.473,57.068 L26.473,57.068" stroke=#181818,0.5
path d="M78.473,57.068 L78.473,67.068 L88.473,67.068 L78.473,57.068" stroke=#181818,0.5
line x1="27.473" y1="70.921" x2="40.973" y2="70.921" stroke=#181818,1
text x="40.973" y="75.465" textLength="33.917" "strike"
line x1="74.89" y1="70.921" x2="88.39" y2="70.921" stroke=#181818,1
```

`r-note-u11n`:

```
note over A, B : --strike--
--
canvas 118 x 153
path d="M15,57.068 L15,93.068 L77,93.068 L77,67.068 L67,57.068 L15,57.068" stroke=#181818,0.5
path d="M67,57.068 L67,67.068 L77,67.068 L67,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" textLength="33.917" "strike"
line x1="63.417" y1="70.921" x2="76.917" y2="70.921" stroke=#181818,1
```

`r-right-then-line`:

```
note right of A : --strike--\nafter
--
canvas 109 x 166
path d="M26.473,57.068 L26.473,106.068 L88.473,106.068 L88.473,67.068 L78.473,57.068 L26.473,57.068" stroke=#181818,0.5
path d="M78.473,57.068 L78.473,67.068 L88.473,67.068 L78.473,57.068" stroke=#181818,0.5
text x="32.473" y="93.671" textLength="29.159" "after"
line x1="27.473" y1="70.921" x2="40.973" y2="70.921" stroke=#181818,1
text x="40.973" y="75.465" textLength="33.917" "strike"
line x1="74.89" y1="70.921" x2="88.39" y2="70.921" stroke=#181818,1
```

`r-rnote-after-line`:

```
rnote over A : x\n--s--
--
canvas 78 x 160
rect x="15" y="57.068" width="14" height="43" stroke=#181818,0.5
text x="19" y="74.965" "x"
line x1="15" y1="87.627" x2="19.325" y2="87.627" stroke=#181818,1
text x="19.325" y="92.171" "s"
line x1="25.552" y1="87.627" x2="29.877" y2="87.627" stroke=#181818,1
```

`r-rnote-border-thickness`:

```
skinparam noteBorderThickness 3
rnote over A : --s--
--
canvas 77 x 142
rect x="15" y="57.068" width="14" height="25" stroke=#181818,3
line x1="15" y1="69.921" x2="19" y2="69.921" stroke=#181818,1
text x="19" y="74.465" "s"
line x1="25.227" y1="69.921" x2="29.227" y2="69.921" stroke=#181818,1
```

`r-rnote`:

```
rnote over A : --strike--
--
canvas 124 x 142
rect x="15" y="57.068" width="41" height="25" stroke=#181818,0.5
line x1="15" y1="69.921" x2="19" y2="69.921" stroke=#181818,1
text x="19" y="74.465" textLength="33.917" "strike"
line x1="52.917" y1="69.921" x2="56.917" y2="69.921" stroke=#181818,1
```

`r-rnote-u-title`:

```
rnote over A : --<u>t</u> x--
--
canvas 82 x 142
rect x="15" y="57.068" width="22" height="25" stroke=#181818,0.5
line x1="15" y1="69.921" x2="19" y2="69.921" stroke=#181818,1
text x="19" y="74.465" text-decoration="underline" "t"
text x="27.073" y="74.465" "x"
line x1="33.95" y1="69.921" x2="37.95" y2="69.921" stroke=#181818,1
```

`r-sections`:

```
note over A
first line
--sec--
second
--two--
end note
--
canvas 138 x 210
path d="M15,57.068 L15,150.068 L85,150.068 L85,67.068 L75,57.068 L15,57.068" stroke=#181818,0.5
path d="M75,57.068 L75,67.068 L85,67.068 L75,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="49.569" "first line"
text x="21" y="111.377" textLength="43.693" "second"
line x1="16" y1="88.627" x2="40.447" y2="88.627" stroke=#181818,1
text x="40.447" y="93.171" textLength="19.799" "sec"
line x1="60.246" y1="88.627" x2="84.693" y2="88.627" stroke=#181818,1
line x1="16" y1="128.039" x2="38.959" y2="128.039" stroke=#181818,1
text x="38.959" y="132.583" textLength="22.776" "two"
line x1="61.735" y1="128.039" x2="84.693" y2="128.039" stroke=#181818,1
```

`r-stretched`:

```
note over A, C : --s--
--
canvas 109 x 153
path d="M15.025,57.068 L15.025,93.068 L93.025,93.068 L93.025,67.068 L83.025,57.068 L15.025,57.068" stroke=#181818,0.5
path d="M83.025,57.068 L83.025,67.068 L93.025,67.068 L83.025,57.068" stroke=#181818,0.5
line x1="16.025" y1="70.921" x2="29.525" y2="70.921" stroke=#181818,1
text x="29.525" y="75.465" "s"
line x1="35.752" y1="70.921" x2="49.252" y2="70.921" stroke=#181818,1
```

`r-tilde-title`:

```
note over A : --~a--
--
canvas 92 x 153
path d="M15,57.068 L15,93.068 L58,93.068 L58,67.068 L48,57.068 L15,57.068" stroke=#181818,0.5
path d="M48,57.068 L48,67.068 L58,67.068 L48,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" textLength="14.729" "~a"
line x1="44.229" y1="70.921" x2="57.729" y2="70.921" stroke=#181818,1
```

`r-trimmed`:

```
note over A : -- spaced --
--
canvas 139 x 153
path d="M15,57.068 L15,93.068 L87,93.068 L87,67.068 L77,57.068 L15,57.068" stroke=#181818,0.5
path d="M77,57.068 L77,67.068 L87,67.068 L77,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" textLength="43.082" "spaced"
line x1="72.582" y1="70.921" x2="86.082" y2="70.921" stroke=#181818,1
```

`r-u-title`:

```
note over A : --<u>t</u>--
--
canvas 87 x 153
path d="M15,57.068 L15,93.068 L48,93.068 L48,67.068 L38,57.068 L15,57.068" stroke=#181818,0.5
path d="M38,57.068 L38,67.068 L48,67.068 L38,57.068" stroke=#181818,0.5
line x1="16" y1="70.921" x2="29.5" y2="70.921" stroke=#181818,1
text x="29.5" y="75.465" text-decoration="underline" "t"
line x1="34.193" y1="70.921" x2="47.693" y2="70.921" stroke=#181818,1
```

`r-wide-title`:

```
note over A : ab\n--a much wider title--
--
canvas 172 x 171
path d="M15,57.068 L15,111.068 L153,111.068 L153,67.068 L143,57.068 L15,57.068" stroke=#181818,0.5
path d="M143,57.068 L143,67.068 L153,67.068 L143,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="15.288" "ab"
line x1="16" y1="88.627" x2="29.5" y2="88.627" stroke=#181818,1
text x="29.5" y="93.171" textLength="109.59" "a much wider title"
line x1="139.09" y1="88.627" x2="152.59" y2="88.627" stroke=#181818,1
```

`t-blank`:

```
note over A : x ~ a
--
canvas 128 x 144
path d="M15,57.068 L15,84.068 L64,84.068 L64,67.068 L54,57.068 L15,57.068" stroke=#181818,0.5
path d="M54,57.068 L54,67.068 L64,67.068 L54,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="28.366" "x ~ a"
```

`t-digit`:

```
note over A : ~1
--
canvas 121 x 144
path d="M15,57.068 L15,84.068 L50,84.068 L50,67.068 L40,57.068 L15,57.068" stroke=#181818,0.5
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="14.872" "~1"
```

`t-double`:

```
note over A : ~~
--
canvas 121 x 144
path d="M15,57.068 L15,84.068 L50,84.068 L50,67.068 L40,57.068 L15,57.068" stroke=#181818,0.5
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="14.872" "~~"
```

`t-hnote`:

```
hnote over A : ~escaped
--
canvas 144 x 142
polygon points="25,57.068,86,57.068,96,69.068,86,82.068,25,82.068,15,69.068,25,57.068" style="stroke:#181818;stroke-width:0.5;stroke-linejoin:miter;stroke-miterlimit:10;"
text x="27" y="74.965" textLength="57.85" "~escaped"
```

`t-label-blank`:

```
A -> B : x ~ a
--
canvas 129 x 138
line x1="21.473" y1="75.774" x2="67.839" y2="75.774" stroke=#181818,1
text x="28.473" y="69.965" textLength="28.366" "x ~ a"
```

`t-label-double`:

```
A -> B : ~~
--
canvas 115 x 138
line x1="21.473" y1="75.774" x2="54.345" y2="75.774" stroke=#181818,1
text x="28.473" y="69.965" textLength="14.872" "~~"
```

`t-label-letter`:

```
A -> B : ~a
--
canvas 115 x 138
line x1="21.473" y1="75.774" x2="54.202" y2="75.774" stroke=#181818,1
text x="28.473" y="69.965" textLength="14.729" "~a"
```

`t-label`:

```
A -> B : ~escaped
--
canvas 158 x 138
line x1="21.473" y1="75.774" x2="97.323" y2="75.774" stroke=#181818,1
text x="28.473" y="69.965" textLength="57.85" "~escaped"
```

`t-last`:

```
note over A : a~
--
canvas 121 x 144
path d="M15,57.068 L15,84.068 L50,84.068 L50,67.068 L40,57.068 L15,57.068" stroke=#181818,0.5
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="14.729" "a~"
```

`t-letter`:

```
note over A : ~a
--
canvas 121 x 144
path d="M15,57.068 L15,84.068 L50,84.068 L50,67.068 L40,57.068 L15,57.068" stroke=#181818,0.5
path d="M40,57.068 L40,67.068 L50,67.068 L40,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="14.729" "~a"
```

`t-note-left`:

```
note left of B : ~escaped
--
canvas 154 x 144
path d="M15,57.068 L15,84.068 L93,84.068 L93,67.068 L83,57.068 L15,57.068" stroke=#181818,0.5
path d="M83,57.068 L83,67.068 L93,67.068 L83,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="57.85" "~escaped"
```

`t-note-u11n`:

```
note over A : ~escaped
--
canvas 142 x 144
path d="M15,57.068 L15,84.068 L93,84.068 L93,67.068 L83,57.068 L15,57.068" stroke=#181818,0.5
path d="M83,57.068 L83,67.068 L93,67.068 L83,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="57.85" "~escaped"
```

`t-rnote`:

```
rnote over A : ~escaped
--
canvas 136 x 142
rect x="15" y="57.068" width="65" height="25" stroke=#181818,0.5
text x="19" y="74.965" textLength="57.85" "~escaped"
```

`u-around-bold`:

```
note over A : <u>a **b** c</u>
--
canvas 128 x 144
path d="M15,57.068 L15,84.068 L64,84.068 L64,67.068 L54,57.068 L15,57.068" stroke=#181818,0.5
path d="M54,57.068 L54,67.068 L64,67.068 L54,57.068" stroke=#181818,0.5
text x="21" y="75.965" text-decoration="underline" "a"
text x="31.673" y="75.965" font-weight="700" text-decoration="underline" "b"
text x="43.454" y="75.965" text-decoration="underline" "c"
```

`u-blank-inside`:

```
note over A : a <u> </u> b
--
canvas 93 x 144
path d="M15,57.068 L15,84.068 L61,84.068 L61,67.068 L51,57.068 L15,57.068" stroke=#181818,0.5
path d="M51,57.068 L51,67.068 L61,67.068 L51,57.068" stroke=#181818,0.5
text x="21" y="75.965" "a"
text x="31.673" y="75.965" text-decoration="underline" " "
text x="38.433" y="75.965" "b"
```

`u-case`:

```
note over A : <U>up</U>
--
canvas 121 x 144
path d="M15,57.068 L15,84.068 L52,84.068 L52,67.068 L42,57.068 L15,57.068" stroke=#181818,0.5
path d="M42,57.068 L42,67.068 L52,67.068 L42,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="16.029" text-decoration="underline" "up"
```

`u-hnote`:

```
hnote over A : <u>u</u>
--
canvas 119 x 142
polygon points="25,57.068,37,57.068,47,69.068,37,82.068,25,82.068,15,69.068,25,57.068" style="stroke:#181818;stroke-width:0.5;stroke-linejoin:miter;stroke-miterlimit:10;"
text x="27" y="74.965" text-decoration="underline" "u"
```

`u-in-bold`:

```
note over A : <b><u>bu</u></b> x
--
canvas 127 x 144
path d="M15,57.068 L15,84.068 L63,84.068 L63,67.068 L53,57.068 L15,57.068" stroke=#181818,0.5
path d="M53,57.068 L53,67.068 L63,67.068 L53,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="16.842" font-weight="700" text-decoration="underline" "bu"
text x="41.222" y="75.965" "x"
```

`u-label`:

```
A -> B : <u>u</u>
--
canvas 109 x 138
line x1="21.473" y1="75.774" x2="48.496" y2="75.774" stroke=#181818,1
text x="28.473" y="69.965" text-decoration="underline" "u"
```

`u-label-words`:

```
A -> B : <u>under line</u>
--
canvas 163 x 138
line x1="21.473" y1="75.774" x2="101.691" y2="75.774" stroke=#181818,1
text x="28.473" y="69.965" textLength="62.218" text-decoration="underline" "under line"
```

`u-note-left`:

```
note left of B : <u>u</u>
--
canvas 109 x 144
path d="M20.462,57.068 L20.462,84.068 L49.462,84.068 L49.462,67.068 L39.462,57.068 L20.462,57.068" stroke=#181818,0.5
path d="M39.462,57.068 L39.462,67.068 L49.462,67.068 L39.462,57.068" stroke=#181818,0.5
text x="26.462" y="75.965" text-decoration="underline" "u"
```

`u-note-u11n`:

```
note over B : <b>b</b> <u>u</u>
--
canvas 109 x 144
path d="M34.088,57.068 L34.088,84.068 L74.088,84.068 L74.088,67.068 L64.088,57.068 L34.088,57.068" stroke=#181818,0.5
path d="M64.088,57.068 L64.088,67.068 L74.088,67.068 L64.088,57.068" stroke=#181818,0.5
text x="40.088" y="75.965" font-weight="700" "b"
text x="48.49" y="75.965" " "
text x="51.87" y="75.965" text-decoration="underline" "u"
```

`u-open-one`:

```
note over A : <u>x
--
canvas 117 x 144
path d="M15,57.068 L15,84.068 L42,84.068 L42,67.068 L32,57.068 L15,57.068" stroke=#181818,0.5
path d="M32,57.068 L32,67.068 L42,67.068 L32,57.068" stroke=#181818,0.5
text x="21" y="75.965" text-decoration="underline" "x"
```

`u-open`:

```
note over A : a <u>open to end
--
canvas 156 x 144
path d="M15,57.068 L15,84.068 L120,84.068 L120,67.068 L110,57.068 L15,57.068" stroke=#181818,0.5
path d="M110,57.068 L110,67.068 L120,67.068 L110,57.068" stroke=#181818,0.5
text x="21" y="75.965" "a"
text x="31.673" y="75.965" textLength="73.905" text-decoration="underline" "open to end"
```

`u-rnote`:

```
rnote over A : <u>u</u>
--
canvas 111 x 142
rect x="15" y="57.068" width="16" height="25" stroke=#181818,0.5
text x="19" y="74.965" text-decoration="underline" "u"
```

`u-tilde-kinds`:

```
A -> A : <u>self u</u> ~a
A -> B : m
activate B
return <u>ret u</u> ~a
[-> A : <u>found</u> ~a
A ->] : <u>lost</u> ~b
--
canvas 186 x 278
line x1="88.509" y1="75.774" x2="130.509" y2="75.774" stroke=#181818,1
line x1="130.509" y1="75.774" x2="130.509" y2="88.774" stroke=#181818,1
line x1="89.509" y1="88.774" x2="130.509" y2="88.774" stroke=#181818,1
text x="95.509" y="69.965" textLength="32.799" text-decoration="underline" "self u"
text x="131.688" y="69.965" textLength="14.729" "~a"
line x1="88.509" y1="120.48" x2="153.426" y2="120.48" stroke=#181818,1
text x="95.509" y="114.671" "m"
text x="105.509" y="146.377" textLength="28.808" text-decoration="underline" "ret u"
text x="137.697" y="146.377" textLength="14.729" "~a"
line x1="10" y1="183.892" x2="82.509" y2="183.892" stroke=#181818,1
text x="17" y="178.083" textLength="36.4" text-decoration="underline" "found"
text x="56.78" y="178.083" textLength="14.729" "~a"
line x1="88.509" y1="215.598" x2="169.976" y2="215.598" stroke=#181818,1
text x="95.509" y="209.789" textLength="22.139" text-decoration="underline" "lost"
text x="121.028" y="209.789" textLength="15.431" "~b"
```

`u-words`:

```
note over A : <u>under line</u>
--
canvas 145 x 144
path d="M15,57.068 L15,84.068 L98,84.068 L98,67.068 L88,57.068 L15,57.068" stroke=#181818,0.5
path d="M88,57.068 L88,67.068 L98,67.068 L88,57.068" stroke=#181818,0.5
text x="21" y="75.965" textLength="62.218" text-decoration="underline" "under line"
```

### T15. C4 sprites (`<$person>`) in participant names

Measured 2026-11-07 by lane-puml-c4sprite on the picture oracle's jar
(1.2026.8, sha256 `5e1ecfa8…c462`) under the oracle's fonts, through
`~/.claude/burl-heavyslot.sh`. The sources and the jar's SVGs are
`spec/fixtures/render/oracle/sprite-*.puml` and `.svg`, and
`spec/render_c4_sprite_spec.cr` holds the shard to them. Each block is
reduced from the jar's SVG: the canvas, then in document order each
head's box (`rx="2.5"`), each `<image>` with the first 12 hex digits of
the md5 of its decoded RGBA rows, and each text. Every source is
`@startuml`, the lines shown, `@enduml`.

The jar's PNG for `sprite-person-c4`: 52 x 52, colour type 6, one IDAT,
filter 0 on all 52 rows. zlib's level 4, default strategy, rebuilds its
IDAT byte for byte (1.3.2, through Perl's `Compress::Zlib`); levels 1-3
and 5-9 do not. The stdlib's four sprites, dumped by the jar's own
`Stdlib.readSprite`, are each 48 x 48. A plain-Java pipeline, made of
`toUImage`'s formula and `AffineTransformOp` at 14 / 13, gives the jar's
pixels exactly: 0 of 2,704 differ. At 14 / 13 printed to 15 digits
(1.07692307692308), 12 differ, each by one in red.

`sprite-person-c4`:

```
!include <C4/C4_Sequence>
Person(u, "User")
System(s, "System")
--
canvas 168 x 143
rect x=10 y=10 w=65.692 h=103.828 fill=#08427B
text x=18.822 y=29.828 12 fill=#FFF "«person»"
image 52x52 x=17 y=33.344 rgba-md5=c228cda5236e
text x=24.35 y=102.14 16 fill=#FFF "User"
rect x=85.692 y=61.692 w=71.368 h=52.136 fill=#1168BD
text x=97.43 y=81.52 12 fill=#FFF "«system»"
text x=92.692 y=102.14 16 fill=#FFF "System"
```

The person's box is 103.828 - 52.136 = 51.692 taller than the system's,
which is 48 x 14 / 13. The image's top, 33.344, is the stereotype line's
bottom (29.828 + 3.516), and `User`'s baseline is 33.344 + 51.692 +
17.104, the 16-point bold heading's ascent.

`sprite-person-ext-c4`, `Person_Ext(u, "Customer")` for the Person:

```
rect x=10 y=10 w=110.181 h=103.828 fill=#686868
text x=17 y=29.828 12 fill=#FFF "«external_person»"
image 52x52 x=39.244 y=33.344 rgba-md5=b67f824aba34
text x=26.234 y=102.14 16 fill=#FFF "Customer"
```

`sprite-person2-robots-c4`, `Person(a, "A", $sprite="person2")`, then
`"robot"` and `"robot2"`: three 52 x 52 images at x 17, 92.692 and
168.385, y 33.344, md5s `4f950ec03d36`, `d85eab4be67d` and
`e602971616ea`.

`sprite-plain`, with no C4 skin:

```
sprite $person #c4#c4_context:person
participant "<$person>\nUser" as u
participant B
u -> B : hi
--
canvas 119 x 242
rect x=10 y=10 w=65.692 h=84.76 fill=#E2E2F0
image 52x52 x=17 y=17 rgba-md5=4ce194453a87
text x=27.537 y=83.658 14 fill=#000 "User"
rect x=85.692 y=61.692 w=23.1 h=33.068 fill=#E2E2F0
text x=92.692 y=83.658 14 fill=#000 "B"
rect x=10 y=145.466 w=65.692 h=84.76 fill=#E2E2F0
image 52x52 x=17 y=152.466 rgba-md5=4ce194453a87
text x=27.537 y=219.124 14 fill=#000 "User"
```

The footbox draws the sprite again. The sprite's line is first, so its
top is the box's top plus 7, and `User` sits 51.692 + 14.966 below it.

`sprite-plain`'s source with the head changed, each drawn as above but
for what is listed:

| fixture | the head | its box | its image |
|---|---|---|---|
| `sprite-inline-colour` | `as u #FF0000` | fill `#F00` | 52 x 52, `4816e24d81f1` |
| `sprite-transparent-fill` | `as u #transparent` | fill `none` | 52 x 52, `ac9442393a87` (shaded from white) |
| `sprite-name-size-20` | `skinparam participantFontSize 20`, `participantFontColor #00FF00`, `u -> u : hi` | 87.846 x 115.086 | 74 x 74, `74ed425836f9` |
| `sprite-declared-after-use` | `\nU`, its `sprite` line after `u -> B : hi` | as `sprite-plain`'s | `4ce194453a87`, the person |
| `sprite-redeclared` | `sprite $p` declared person, then robot; `<$p>\nU` | as `sprite-plain`'s | `daf20b7a7f35`, the robot |

`sprite-undeclared`, `participant "<$nope>\nUser" as u` with no
declaration: no image, the box 44.618 x 52.136, and its first line one
14-point blank at x 30.489, y 31.966, as an empty line is.

### T16. Creole in a label under a wrap width

Measured 2026-11-08 by lane-puml-c4wrap on the picture oracle's jar
(1.2026.8, sha256 `5e1ecfa8…c462`) under the oracle's fonts, through
svg-judge's `judge.sh`. The sources and the jar's SVGs are
`spec/fixtures/render/oracle/wrapcreole-*.puml` and `.svg`, and
`spec/render_wrap_creole_spec.cr` holds the shard to them, faces
included. Each block is reduced from the jar's SVG: the canvas, then each
of the label's texts with its size and face; the heads' 14-point names
are left out. A blank is shown as a space; the jar writes U+00A0. Every
source is `@startuml`, the lines shown, `@enduml`.

`space-faces`: each space in its run's face, and the space at the break
dropped.

```
skinparam maxMessageSize 40
A -> B : <b>x y</b> z w v
--
canvas 95 x 156
text x=28.473 y=69.965 13 bold "x"
text x=35.756 y=69.965 13 bold " "
text x=39.136 y=69.965 13 bold "y"
text x=46.172 y=69.965 13 " "
text x=49.552 y=69.965 13 "z"
text x=28.473 y=87.671 13 "w"
text x=38.691 y=87.671 13 " "
text x=42.071 y=87.671 13 "v"
```

`bold-breaks`: greedy against the bold widths. `one two` is 51.825;
with ` three` it would be 90.0, and `three four` is 65.5.

```
skinparam maxMessageSize 60
A -> B : **one two three four five**
--
canvas 122 x 174
text x=28.473 y=69.965 13 bold "one"
text x=52.923 y=69.965 13 bold " "
text x=56.303 y=69.965 13 bold "two"
text x=28.473 y=87.671 13 bold "three"
text x=28.473 y=105.377 13 bold "four"
text x=55.838 y=105.377 13 bold " "
text x=59.218 y=105.377 13 bold "five"
```

`word-wider-than-limit` and `word-of-three-runs`: runs with no blank
between are one word.

```
skinparam maxMessageSize 30
A -> B : abc**def** ghi
--
canvas 110 x 156
text x=28.473 y=69.965 13 "abc"
text x=50.001 y=69.965 13 bold "def"
text x=28.473 y=87.671 13 "ghi"
```

```
skinparam maxMessageSize 30
A -> B : x**y**z w
--
canvas 88 x 156
text x=28.473 y=69.965 13 "x"
text x=35.35 y=69.965 13 bold "y"
text x=42.386 y=69.965 13 "z"
text x=28.473 y=87.671 13 "w"
```

`size-20`: a 20-point space is 5.2, so `big word` (83.34) breaks, and
each line is as tall as its own largest run.

```
skinparam maxMessageSize 80
A -> B : <size:20>big word</size> small
--
canvas 116 x 193
text x=28.473 y=77.448 20 "big"
text x=28.473 y=104.688 20 "word"
text x=28.473 y=124.445 13 "small"
```

`c4-rel-tech-line`: a C4 `Rel`'s label, as the macro expands it, under
both of C4's keys (`wrapWidth` wins, 07 T3). The technology line is
italic at 12, its space 3.12.

```
skinparam wrapWidth 200
skinparam maxMessageSize 150
A -> B : **delegates to**\n//<size:12>[Java call]</size>//
--
canvas 147 x 155
text x=28.473 y=69.965 13 bold "delegates"
text x=91.682 y=69.965 13 bold " "
text x=95.062 y=69.965 13 bold "to"
text x=28.473 y=86.602 12 italic "[Java"
text x=54.465 y=86.602 12 italic " "
text x=57.585 y=86.602 12 italic "call]"
```

`numbered`: the number centred on three wrapped lines, which start 4
right of it.

```
skinparam maxMessageSize 60
autonumber
A -> B : **bold words here**
--
canvas 119 x 174
text x=28.473 y=87.671 13 bold "1"
text x=40.315 y=69.965 13 bold "bold"
text x=40.315 y=87.671 13 bold "words"
text x=40.315 y=105.377 13 bold "here"
```

`icon-alone`: `<&star>` is a word of its own and takes the third line,
drawn as S13 draws an icon alone on a line.

```
skinparam maxMessageSize 20
A -> B : **aaaa** bbbb <&star>
--
canvas 100 x 165
text x=28.473 y=69.965 13 bold "aaaa"
text x=28.473 y=87.671 13 "bbbb"
```

The other fixtures, each drawn by the same rules: `bold-one-word`,
`bold-three-words`, `bold-across-break`, `bold-run-breaks`,
`long-bold-word`, `narrow`, `italic-letters`, `legacy-italic`,
`underline`, `three-styles`, `run-inside-word`, `sizes-in-line`,
`size-9-and-20`, `plain-second-line`, `self`, `return`, `centred`,
`wrapwidth`, `wrapmessagewidth`, `nowrap` (no key: one text per run, as
S1), `c4-uses`, `c4-hyphen`, `c4-colon`, `c4-tech-alone`, the icon
fixtures `icon-first`, `icon-middle`, `icon-last`, `icon-after-bold`,
`icon-inside-word`, `two-icons` and `icons-around-bold`, and six whole C4
sources (`c4src-*`: 15-c4, c4-a-ext, c4-b-boundary, c4-d-index,
c4-g-container-boundary, c4-min), each drawn by the shard as the jar draws
it, once their first `Rel` draws.

### T17. A `*` no command reads, in a label

Measured 2026-11-08 by lane-puml-c4legend on the picture oracle's jar
(1.2026.8, sha256 `5e1ecfa8…c462`) under the oracle's fonts, through
svg-judge's `judge.sh`. The sources and the jar's SVGs are
`spec/fixtures/render/oracle/star-*.puml` and `.svg`, and
`spec/render_star_spec.cr` holds the shard to them, faces included. Each
block is reduced as T16's are: the canvas, then each of the label's texts
with its size and face. Every source is `@startuml`, `participant A`,
`participant B`, the lines shown, `@enduml`.

`lone-mid`: a lone `*` is text.

```
A -> B : select * from users
--
canvas 183 x 138
text x=28.473 y=69.965 13 "select * from users"
```

`unclosed`: so is an unclosed `**`.

```
A -> B : x **open
--
canvas 123 x 138
text x=28.473 y=69.965 13 "x **open"
```

`four`: `****` holds no character, so it is not a pair.

```
A -> B : x****y
--
canvas 110 x 138
text x=28.473 y=69.965 13 "x****y"
```

`five`, `six`, `three-pair`: the first `**`, at least one character, then
the first `**` after it.

```
A -> B : x*****y
--
canvas 89 x 138
text x=28.473 y=69.965 13 "x"
text x=35.35 y=69.965 13 bold "*"
text x=42.919 y=69.965 13 "y"
```

```
A -> B : x******y
--
canvas 96 x 138
text x=28.473 y=69.965 13 "x"
text x=35.35 y=69.965 13 bold "*"
text x=42.919 y=69.965 13 "*y"
```

```
A -> B : x***a***y
--
canvas 103 x 138
text x=28.473 y=69.965 13 "x"
text x=35.35 y=69.965 13 bold "*a"
text x=50.618 y=69.965 13 "*y"
```

`in-bold-c4`: c4-bank's label, without its wrap width. One bold text.

```
A -> B : **select * from users where username = ?**
--
canvas 322 x 138
text x=28.473 y=69.965 13 bold "select * from users where username = ?"
```

`w-in-bold-c4`: the same, as c4-bank writes it, under C4's `wrapWidth
200`. The `*` is a bold word of its own.

```
skinparam wrapWidth 200
A -> B : **select * from users where username = ?**\n//<size:12>[JDBC]</size>//
--
canvas 233 x 172
text x=28.473 y=69.965 13 bold "select"
text x=66.089 y=69.965 13 bold " "
text x=69.469 y=69.965 13 bold "*"
text x=77.038 y=69.965 13 bold " "
text x=80.418 y=69.965 13 bold "from"
text x=111.904 y=69.965 13 bold " "
text x=115.284 y=69.965 13 bold "users"
text x=150.504 y=69.965 13 bold " "
text x=153.884 y=69.965 13 bold "where"
text x=28.473 y=87.671 13 bold "username"
text x=93.499 y=87.671 13 bold " "
text x=96.879 y=87.671 13 bold "="
text x=104.721 y=87.671 13 bold " "
text x=108.101 y=87.671 13 bold "?"
text x=28.473 y=104.308 12 italic "[JDBC]"
```

The other fixtures, each drawn by the same rules: `lone-end`,
`lone-tight`, `pair1`, `pair1-tight`, `only-star`, `only-two`,
`unclosed-sp`, `three`, `bold-star-in`, `bold-star-edge`,
`bold-star-edge2`, `in-bold`, `in-ital`, `in-size`, `html-bold-star`,
`star-and-tilde`, `two-lines`, `teoz-lone` (teoz draws it the same),
`w-lone` and `w-unclosed`.

### T18. A legend written as a one-column table

Measured 2026-11-08 by lane-puml-c4legend on the picture oracle's jar
(1.2026.8, sha256 `5e1ecfa8…c462`) under the oracle's fonts, through
svg-judge's `judge.sh`. The sources and the jar's SVGs are
`spec/fixtures/render/oracle/legend-*.puml` and `.svg`, and
`spec/render_legend_table_spec.cr` holds the shard to them, faces and
fills included. Each block is the jar's `<g class="legend">`, reduced: `R`
a rect, `T` a text (`b` bold, `tl` its textLength, `␣` a U+00A0), `L` a
line with its style. Every source is `@startuml`, the keys shown,
`participant A`, `participant B`, `A -> B : x`, `legend right`, the rows
shown, `endlegend`, `@enduml`. "C4's keys" are the three C4 sets:
`LegendFontColor #FFFFFF`, `LegendBackgroundColor transparent` and
`LegendBorderColor transparent`.

`c4-one`: one filled row under C4's keys. The cell is `person` and its
two blanks, 46.116 + 2 × 3.64, and the text sits one blank in. No rect
for the legend.

```
|<#08427B> person |
--
R x=22 y=151.842 w=53.396 h=19.068 fill=#08427B stroke:none
T x=25.64 y=166.808 fill=#FFF tl=46.116 "person"
L 22,151.842 75.396,151.842 stroke:#FFF;stroke-width:1
L 22,170.91 75.396,170.91 stroke:#FFF;stroke-width:1
L 22,151.842 22,170.91 stroke:#FFF;stroke-width:1
L 75.396,151.842 75.396,170.91 stroke:#FFF;stroke-width:1
```

`c4-b-trail` and `c4-b-lead`: a trailing blank takes room as a leading
one does, and only a leading one moves the text.

```
|a |
--
T x=41.552 y=166.808 fill=#FFF "a"
L 41.552,151.842 53.046,151.842 stroke:#FFF;stroke-width:1
(the grid's top line only: the cell is 11.494 wide)
```

```
| a|
--
T x=45.192 y=166.808 fill=#FFF "a"
L 41.552,151.842 53.046,151.842 stroke:#FFF;stroke-width:1
(the grid's top line only)
```

`c4-r-bold`: a run of blanks alone is drawn, at a cell's start too.

```
| **a** |
--
T x=37.474 y=166.808 fill=#FFF "␣"
T x=41.114 y=166.808 fill=#FFF b "a"
T x=49.406 y=166.808 fill=#FFF "␣"
```

`plain-full`: C4's legend under no keys. The rect is 5 wider each side
and 7 taller top and bottom than the rows, and the header's blank after
`</color>` is a run of its own.

```
|<color:#000000>**Legend**</color> |
|<#08427B> person |
|<#CCCCCC> external component |
--
R x=17 y=144.842 w=150.685 h=71.204 fill=#DDD rx=7.5 stroke:#000;stroke-width:1
T x=22 y=166.808 fill=#000 b tl=51.625 "Legend"
T x=73.625 y=166.808 fill=#000 "␣"
R x=22 y=170.91 w=140.685 h=19.068 fill=#08427B stroke:none
T x=25.64 y=185.876 fill=#000 tl=46.116 "person"
R x=22 y=189.978 w=140.685 h=19.068 fill=#CCC stroke:none
T x=25.64 y=204.944 fill=#000 tl=133.405 "external component"
L 22,151.842 162.685,151.842 stroke:#000;stroke-width:1
L 22,170.91 162.685,170.91 stroke:#000;stroke-width:1
L 22,189.978 162.685,189.978 stroke:#000;stroke-width:1
L 22,209.046 162.685,209.046 stroke:#000;stroke-width:1
L 22,151.842 22,209.046 stroke:#000;stroke-width:1
L 162.685,151.842 162.685,209.046 stroke:#000;stroke-width:1
```

`g1-font-red-border-blue`: the grid takes the font colour, and the rect
the border's.

```
skinparam LegendFontColor red
skinparam LegendBorderColor blue
|<#08427B> person |
| none |
--
R x=17 y=144.842 w=63.396 h=52.136 fill=#DDD rx=7.5 stroke:#00F;stroke-width:1
R x=22 y=151.842 w=53.396 h=19.068 fill=#08427B stroke:none
T x=25.64 y=166.808 fill=#F00 tl=46.116 "person"
T x=25.64 y=185.876 fill=#F00 tl=33.67 "none"
(5 lines, each stroke:#F00;stroke-width:1)
```

`c2-text-c4`: a text legend under C4's keys writes no rect either.

```
plain text
--
T x=22 y=164.808 fill=#FFF tl=61.39 "plain text"
```

`k1-c4-centre-right`: under `skinparam defaultTextAlignment center`, each
cell is drawn where it is without the key.

```
|<color:#000000>**Legend**</color> |
|<#08427B> person |
| a |
|<#CCCCCC> external component |
--
T x=22 y=166.808 fill=#000 b tl=51.625 "Legend"
T x=73.625 y=166.808 fill=#FFF "␣"
R x=22 y=170.91 w=140.685 h=19.068 fill=#08427B stroke:none
T x=25.64 y=185.876 fill=#FFF tl=46.116 "person"
T x=25.64 y=204.944 fill=#FFF "a"
R x=22 y=209.046 w=140.685 h=19.068 fill=#CCC stroke:none
T x=25.64 y=224.012 fill=#FFF tl=133.405 "external component"
```

The other fixtures, each drawn by the same rules: every blank, fill and
run form of a cell under C4's keys (`c4-*`) and under none (`plain-*`);
`c4-rows` (a row without a fill has no rect), `c4-head`, `c4-full`,
`c4-left`, `c4-top` and `c4-default` (the legend's place); the other
colour keys, `g2`-`g6`; `k2` and `k3`; `t1-text-border-transp` (a text
legend whose border alone is `none`, written `stroke:none;`); and
`c4src-f-layout`, the C4 source, drawn end to end.

### T19. `<U+XXXX>`, and a table-wide colour before a table's first row

Measured 2026-11-08 by lane-puml-c4legend on the picture oracle's jar
(1.2026.8, sha256 `5e1ecfa8…c462`) under the oracle's fonts, through
svg-judge's `judge.sh`. The label sources and the jar's SVGs are
`spec/fixtures/render/oracle/uplus-*`, held by `spec/render_unicode_spec.cr`;
the legend ones are `legend-w*`, `legend-b1-bank-legend`,
`legend-u5-glyph-cell` and `legend-c4src-bank`, held by
`spec/render_legend_table_spec.cr`. Blocks are reduced as T17's (labels)
and T18's (legends) are, and every source is `@startuml`, `participant
A`, `participant B`, the lines shown, `@enduml`.

`v01`: `<U+25AF>` is its character, inside the run.

```
A -> B : a <U+25AF> b
--
canvas 103 x 138
text x=28.473 y=69.965 13 "a ▯ b"
```

`w1-wide-red-blue`: `<#red,#blue>` before the first row fills that row
red and draws the whole grid blue.

```
A -> B : x
legend right
<#red,#blue>|a |
| bb |
endlegend
--
R x=23.546 y=144.842 w=34.5 h=52.136 fill=#DDD rx=7.5 stroke:#000;stroke-width:1
R x=28.546 y=151.842 w=24.5 h=19.068 fill=#F00 stroke:none
T x=28.546 y=166.808 fill=#000 "a"
T x=32.186 y=185.876 fill=#000 tl=17.22 "bb"
L 28.546,151.842 53.046,151.842 stroke:#00F;stroke-width:1
L 28.546,170.91 53.046,170.91 stroke:#00F;stroke-width:1
L 28.546,189.978 53.046,189.978 stroke:#00F;stroke-width:1
L 28.546,151.842 28.546,189.978 stroke:#00F;stroke-width:1
L 53.046,151.842 53.046,189.978 stroke:#00F;stroke-width:1
```

`b1-bank-legend`: c4-bank's legend under C4's keys, as `SHOW_LEGEND`
writes it. Each swatch is a run of its own, 14 wide, and each grid line
`stroke:none;`.

```
A -> B : x
legend right
<#transparent,#transparent>|<color:#000000>**Legend **</color> |
|<#438DD5><color:#3C7FC0> <U+25AF></color> <color:#FFFFFF> container <size:10></size></color> |
|<#85BBF0><color:#78A8D8> <U+25AF></color> <color:#000000> component <size:10></size></color> |
|<#transparent><color:#444444> <U+25AF></color> <color:#444444> container boundary <size:10></size></color> |
endlegend
--
R x=22 y=151.842 w=162.301 h=19.068 fill=none stroke:none
T x=22 y=166.808 fill=#000 b tl=51.625 "Legend"
T x=77.265 y=166.808 fill=#FFF "␣"
R x=22 y=170.91 w=162.301 h=19.068 fill=#438DD5 stroke:none
T x=25.64 y=185.876 fill=#3C7FC0 "▯"
T x=39.64 y=185.876 fill=#FFF "␣"
T x=46.92 y=185.876 fill=#FFF tl=62.692 "container"
T x=113.252 y=185.876 fill=#FFF "␣"
R x=22 y=189.978 w=162.301 h=19.068 fill=#85BBF0 stroke:none
T x=25.64 y=204.944 fill=#78A8D8 "▯"
T x=39.64 y=204.944 fill=#FFF "␣"
T x=46.92 y=204.944 fill=#000 tl=75.614 "component"
T x=126.174 y=204.944 fill=#FFF "␣"
R x=22 y=209.046 w=162.301 h=19.068 fill=none stroke:none
T x=25.64 y=224.012 fill=#444 "▯"
T x=39.64 y=224.012 fill=#FFF "␣"
T x=46.92 y=224.012 fill=#444 tl=130.102 "container boundary"
T x=180.661 y=224.012 fill=#FFF "␣"
L 22,151.842 184.301,151.842 stroke:none
(seven lines in all, each stroke:none)
```

The other fixtures, each drawn by the same rules: `v02` (lowercase hex),
`v04` (`<U+0041>`, `A`), `v06` (`<U+1F600>`), `v10`, `v11` (two side by
side), `v12` (italic), `u2-glyph-label`, `u3-glyph-bold-label`, the three
wrapped labels `x1`-`x3`, `w2` (a later row's own fill), `w3` (C4's
header alone), `w4` (`<#red>` alone), `u5-glyph-cell` and `c4src-bank`,
the C4 source, drawn end to end. Refused and recorded: `v03`, `v05`,
`v08`, `v09` (the spellings that are not `<U+…>`), `w5` (a table-wide
colour on the second row) and `u1` (a legend's plain line).

### T20. A C4 sprite in a legend table's cell

Measured 2026-11-08 by lane-puml-c4tags on the jar (1.2026.8, sha256
`5e1ecfa8…c462`) under the oracle's fonts, through svg-judge's
`judge.sh`. The sources and the jar's SVGs are
`spec/fixtures/render/oracle/lsprite-*`, held by
`spec/render_legend_sprite_spec.cr`, which compares each `<image>` by its
size, place and decoded pixels. Every source but the C4 one is
`@startuml`, `sprite $person #c4#c4_context:person` (and `$robot`),
`participant a`, `a -> a : m`, `legend right`, the lines shown,
`endlegend`, `@enduml`.

`text-after`: the sprite, then one blank, then text.

```
|<$person,scale=.25> person |
--
image 13 x 13 at x=22 y=170.987
text x=38.563 y=179.808 fill=#000 14 tl=46.116 "person"
```

`c4-row`: C4's row, on its fill and inside its `<color>` run, two blanks
after the sprite.

```
|<#08427B><color:#FFFFFF><$person,scale=.25>  person</color> |
--
image 13 x 13 at x=22 y=170.987, from #08427B to #FFFFFF
text x=42.203 y=179.808 fill=#FFF 14 tl=46.116 "person"
```

`text-before`: `|person <$person,scale=.25> |` puts the image at x=71.756,
22 + 46.116 + 3.64. `two-rows` adds `|<$robot,scale=.25> robot |`, its
image at y=190.055, one row lower. `alone` is `|<$person,scale=.25> |`
and `scale-0.3` is `|<$person,scale=0.3> |`, a 16 x 16 image at
y=168.402. `c4-show-legend` is a C4 source, `Person`, `System`, a `Rel`
and `SHOW_LEGEND()`, drawn end to end.

Measured and refused, by the canvas alone: `|<$person,scale=.5> |` (26 x 26,
canvas 216 high where `alone`'s is 209), `scale=1` and the bare
`<$person>` (52 x 52, 242), and `scale=2` (103 x 103, 294); `<size:20>`
around it (18 x 18), and `legendFontSize 26` (24 x 24). Refused,
unmeasured past its place: `,color=red`.

### T21. A `<size>` run in a legend table's cell

Measured 2026-11-08 by lane-puml-c4tags on the jar (1.2026.8, sha256
`5e1ecfa8…c462`) under the oracle's fonts, through svg-judge's
`judge.sh`. The sources and the jar's SVGs are
`spec/fixtures/render/oracle/lsize-*`, held by
`spec/render_legend_size_spec.cr`. Every source but the C4 ones is
`@startuml`, `participant a`, `a -> a : m`, `legend right`, the lines
shown, `endlegend`, `@enduml`.

`c4-async-row`: C4's row for `AddRelTag("async", $textColor="green",
...)`.

```
|<color:#66622E> <U+2500></color> <color:green> async <size:10>(last line color, dashed)</size></color> |
--
canvas 223 x 209
T x=25.64 y=179.808 14 fill=#66622E "─"
T x=46.92 y=179.808 14 fill=#008000 tl=37.072 "async"
T x=87.632 y=180.98 10 fill=#008000 tl=108.18 "(last line color, dashed)"
```

`size10`: `|a <size:10>b c</size> |`, `b c` at 10 on 180.98, the canvas
81 x 209 as with no `<size>`. `size12`: b at 12 on 180.394. `size14`: a
and b at 14, each its own text, where `|a b |` writes one. `text-after`:
`|a <size:10>b</size> c |`, c at 47.567. `first`, `alone`, `colour`,
`fill` and `two-rows` put the run first, alone, in a `<color:red>` run,
on a `<#08427B>` row, and above a second row. `default10-size12` and
`default10-size8` are `|a <size:12>b</size> |` and `|a <size:8>b</size> |`
under `skinparam defaultFontSize 10`: the message's `m` is at 10, the
cell still at 14 (a at 34.291 and 36.751 on 164.826), the canvas 80 x
194 for both, as for `|a b |`. `c4-show-legend-reltag` is a C4 source
with `AddRelTag` and `SHOW_LEGEND()`, and `c4-c-tags` is pop25013's,
each drawn end to end.

Measured and refused: `|a <size:20>b</size> |` (canvas 218 high), and
under `legendFontSize 10` (refused by that key), `|a <size:12>b</size> |`
at canvas 207 and `|a <size:8>b</size> |` at 204, b on 176.118.

`support-s1` to `support-s14` are burl-support-2's sweep, `!pragma teoz
true` and `|text <size:N>sized</size> tail |` (11 and 13 not kept). The
jar's baseline for `sized`: 174.979, 176.048, 177.117, 178.186, 179.255,
180.324 and 181.393 for 1 to 7, each 1.069 (Noto Sans's ascent per
point) above the last; 181.566, 181.273, 180.98, 180.394 and 179.808 for
8, 9, 10, 12 and 14, each on the descent. 1 to 7 are refused, 8 to 14
drawn. *Amended 2026-11-08 (lane-puml-tinysize):* all twelve are drawn
now, 1 to 7 by S6 as amended (T24).

### T22. A `[[…]]` link in a message's label

Measured 2026-11-08 by lane-puml-c4props on the jar (1.2026.8, sha256
`5e1ecfa8…c462`) under the oracle's fonts, through svg-judge's
`judge.sh` with svgcmp reading `<a>` and each text's weight, style and
decoration (c4-h-props L0). 208 probes: 82, `l01` to `l83` (`l78` was
a copy of `l15`, and dropped), `hp1` to `hp5`, and burl-support-3's 29,
33, 45 and 5, burl-support-2's 5, and `q01`-`q03` and `q06`. The
sources and the jar's SVGs held by a
spec are `spec/fixtures/render/oracle/link-*`, read by
`spec/render_link_spec.cr`. Each is `@startuml`, the lines shown,
`@enduml`. The `<a>` below omits `target`, `xlink:type`, `xlink:actuate`
and `xlink:show`, which are always `_top`, `simple`, `onRequest` and
`new`, and `xlink:href` and `xlink:title`, which repeat `href` and
`title`.

`l01`: `a -> b : [[https://example.com Uses]]`

```
A href="https://example.com" title="https://example.com"
T x=27.927 y=69.965 13 fill=#00F underline tl=29.289 "Uses"
```

`l08`, `a -> b : plain`, is the control with no link. `l02`
(`**[[…]]**`): the same, 700, tl=30.914. `l03` (`[[https://example.com]]`):
the text is `https://example.com`, tl=126.88. `l04` (`{tip}`):
title="tip". `l39`: title="a tip". `l63` (`{}`): title="". `l20`
(`[[{tip} Uses]]`): href="", title="tip". `l35`
(`[[https://example.com{tip}]]`): the url drawn, title="tip". `l19`
(`[["https://example.com" Uses]]`) and `l18` (`[[ https://example.com
Uses ]]`) are `l01`. `l36` (`[[foo Uses]]`): href="foo". `l40`:
`href="https://e.com/?a=1&amp;b=2"`. `l56` and `l57`: a `<` in the
tooltip and the target, written `&lt;`, the `>` raw, a `"` `&quot;`.
The shard writes the `>` as `&gt;`, the same character once read, and
svg-judge reads both since L0's scan stops only at a `>` outside quotes
(refused until then).

`l05`, `go [[https://example.com Uses]] now`: `go` at 27.927, `Uses` at
47.167 in its `<a>`, `now` at 79.836, each blank 3.38 wide and not
drawn. `l09`: two links, each its own `<a>`. `l33`: two links touching.
`l32`, `l51`, `l60`, `l61`, `l47`: text and links side by side.

`l22`, `**x [[https://example.com Uses]] y**`: `x` 700, `Uses` 700 at
38.59 in its `<a>`, `y` 700 at 72.884. `l43` (`<i>`): italic,
tl=26.52. `l41` (`<u>`): as `l01`. `l26` (`<size:18>`): 18 on 75.31,
tl=40.554. `l42` (`<size:9>`): 9 on 65.689, tl=20.277.

`l17` and `l45` (`hyperlinkColor red`, `#123456`): fill #F00 and
#123456. `l24` and `l59` (`hyperlinkUnderline false`, `FALSE`): no
decoration. `l30`: both. `l48` (`true`): as `l01`. `l58` (`false`, and
`<u>[[…]]</u>`): no decoration. `l44` (`arrowFontColor red`): the link
still #00F.

`l06` (`a -> a`), `l11` (`a <- b`, x 37.927), `l37` (`b --> a`), `l38`
(`[->`, x 17), `l55` (`return`), `l46` (`autonumber`, the number at
27.927 and `Uses` at 39.769), `l07` and `l69` (`\n`), `l71` (centred):
each draws the link as its plain text would be drawn, in its `<a>`.

`l14`, `maxMessageSize 40` and `[[https://example.com Uses Many Words]]`:
three lines, each word its own `<a>`. `l28`, `wrapWidth 300`: one line of
five runs, `Uses`, a blank, `Many`, a blank, `Words`, each its own
`<a>` and underlined. `l29`, `l21`, `l75`, `l77`, `l13`, `l62`, `l82` and
`l83`: wrapped beside text, at 9 points, without an underline, bold,
and with no `//` in the target.

`l15` and `l52`: `**Bold** label` and `a_b#c|d^e*f "g" (h) i/j` drawn as
written. `l50`: `Us"es`. `l53`, `l54`, `l64` and `l73`: a target with
`~`, `_#`, `'` and `&` drawn as its own label.

Drawn as written by the jar, where a run here refuses `[[` as creole:
`l10` (`//[[https://example.com Uses]]//`: italic `[[https:`, then
`example.com Uses]]//`), `l34` (`[[https://example.com Uses]`, unclosed)
and `l49` (`[[https://example.com  Uses]]`, two blanks).

Refused, by the names S22 gives: `l16` (`<&star>` in the label, an icon
inside the `<a>`), `l66` (`<b>x</b>` in the label, unmeasured), `l65`
(`[[{tip}]]`), `l67` (`monochrome`) and `l68`
(`hyperlinkColor transparent`). `l23` (`<color:red>` around a link) is
refused by the label's own rule for `<color>`.

`hp1` to `hp4`: `hyperlinkColor red` or `hyperlinkUnderline false` written
after a link, and between two: the first link #00F and underlined, the
second red or not underlined. `hp5`: both written after a plain message
and before the link, which they reach. A key written after a link is
refused by `SkinPosition` ("skinparam hyperlinkColor written after the
link it would colour").

burl-support-3's break passes (2026-11-08): `hyperlinkUnderline` at 21
values (`u01`-`u23`): underlined for `true`, `True`, `TRUE`, `1`, `2` and
`-1`, and not for `yes`, `on`, `no`, `0`, `off`, `n`, `false-`, `xyz`,
`nope`, `false x` and `"false"`; with no value the diagram is refused on
both. 25 more (`v01`-`v32`): underlined for `+1`, `01`, ` true `,
`1.5`, `1.0`, `0x1`, `99999999999`, `1e2`, `1a`, `+-1`, `- 1`, `0001`,
a tab before `true`, and in a `skinparam { }` block; not for `00`, `-0`,
`+0` or a full-width `１`. `true` then `no` draws none, `no` then `true` underlines: the last
wins. `%autonumber%` in a link's label, target or tooltip is numbered
(`pct01`-`pct03`, `pct07`; refused here), and `%AUTONUMBER%`, `%date%`,
`%foo%` and `x%y` draw as written.

`a07` (`%autonumber]]%`) and `a08` (`%date%` after a link) draw as
written; `%autonumber%` beside a link (`a01`-`a06`) is refused by the
label's own rule, as before.

burl-support-3's third pass, `<`, `>`, `<<`, `<U+…>` and entities in a
target or a tooltip (45 more, `g01`-`g25` and `e01`-`e20`, each
`a -> b : [[…]]`). 34 draw as written and are spec fixtures: a `<` or a
`>` anywhere (`?a<b`, `{a>b}`, `/<x>`, `{<b>bold</b>}`, `{<&star>}`,
`{<size:20>}`, `{<:1f600:>}`, `/>`), an unpaired `<<` or `>>` (`e04`,
`e05`, `e17`, `e18`), an entity in a tooltip (`e06`, `e07`), a
lowercase `<u+0041>` (`e10`), `«x»` written as such (`e19`), and
`/<U+0041>{t} y`, whose target reaches only the href (`e20`). The jar
rewrites the other 10, and the shard refuses them by name: a paired
`<<…>>` (`g16`, `e01`, `e02`, `e16`; "a paired <<…>> on a line with a
link"); a `<U+…>` in the title or in a label drawn from the target
(`g19`, `g20`, `e03`, `e08`, `e11`; "a <U+…> in a link's title or drawn
target"); and `&#65;` in a target drawn as the label, which draws `A`
while the href and title keep `&amp;#65;` (`e09`; "a decimal &#…; in a
link's drawn target"). `g23` (`{a\nb}`) is refused as before.

Their fourth and fifth passes. The jar pairs `<<` with `>>` across the
whole line: `[[https://a.org{a<<b} c>>]]` (`x01`), and
`[[https://a.org{a<<b}]] and [[https://c.org d>>]]` (`x25`), wrapped
or not; refused by the same name. `[[https://c.org d>>]] and
[[https://a.org{a<<b}]]`, the `>>` first, draws as written (`q06`).
Only a decimal reference is decoded, `&#065;q` as `Aq` (refused, as
above). A hex or a named one draws as written: `&amp;q`, `a&lt;b`,
`&amp;`, `&foo;`, `&#x41;`, `&#x41;q`, `&#X41;q`, `&quot;q`, and
`&#x41q`, with no `;` (spec fixtures `q01`, `q02`, `x08`-`x10`, `h1`,
`h3`, `h5`, `h6`).

`l27`, `l80` and `l81` are C4: `Rel(u, s, "Uses", $link=…)`, with and
without a technology, draw `Uses` in its `<a>`, 12 points, 700, #00F,
underlined; c4-h-props's label is `l27`, and its table is T23's.

### T23. A table in a message's label

Measured 2026-11-08 by lane-puml-c4props on the jar (1.2026.8, sha256
`5e1ecfa8…c462`) under the oracle's fonts, through svg-judge's
`judge.sh` with svgcmp reading each text's face (c4-h-props L0). 56
probes: `p01` to `p45` (`p38` and `p39` are a note and a name), and C4
sources `pc02` to `pc11` and c4-h-props. The sources and the jar's SVGs
held by a spec are `spec/fixtures/render/oracle/ltable-*`, read by
`spec/render_label_table_spec.cr`. Each is `@startuml`, the lines shown,
`@enduml`. Rules are `R x1,y1 x2,y2`, all 1 wide.

`p03`: `a -> b : x\n| a | b |`

```
T x=27.927 y=69.965 13 "x"
T x=31.307 y=89.671 13 "a"
T x=45.36 y=89.671 13 "b"
R 27.927,75.774 56.735,75.774
R 27.927,93.48 56.735,93.48
R 27.927,75.774 27.927,93.48
R 41.98,75.774 41.98,93.48
R 56.735,75.774 56.735,93.48
arrow y=97.48
```

`x` ends on 73.774, the grid runs from 75.774 to 93.48, one row of
17.706, and the arrow is on 97.48. Each cell is its blanks and its text,
3.38 + 7.293 + 3.38 = 14.053 for ` a `.

`p01`, with a header row `|= Key |= Value |`: `Key` and `Value` 700 at
31.307 and 61.295, the column edge at 57.915. `p02`: the table first,
its grid 2 below the label's top, on 58.068. `p04`, `|a|b|`: no blanks, `a`
on the grid's left. `p05` and `p43`: a line after the table, its
baseline 2 + ascent below the grid (`after` on 109.377). `p06`: three rows, the widest cell
(`longer cell`, 63.609) setting its column. `p08`, `p40`: three and five
columns. `p13`, `p14`: one column, header or not. `p15`: a row of one
cell under a row of two; the grid is whole. `p19`, `p45`: header cells in
body rows. `p24`: two blanks each side, 6.76. `p25` and `p41`: a cell of
blanks, drawn as U+00A0. `p10`, `p33`, `p34`, `p42`, `p22`: `**`, `//`,
`<u>`, `~`, `<U+2500>` and a link in a cell, each a run as in a label.

`p07`, `p26`, `p29`: a first line wider than the table, under left,
center and right: the table at the block's left, centred (89.23), and at
its right (169.341). `p16`, `p27`, `p36`: the table the widest line. `p11`
(`arrowFontSize 20`), `p12` (`arrowFontColor red`: texts and rules
#F00), `p21` (`maxMessageSize 40`: the table is not cut). `p09`, `p23`,
`p30`, `p31`, `p37`, `p44`, `p32`: a self, reversed, return, found, lost
and `-->>` message, and teoz.

`p28`: c4-h-props' label alone at `defaultFontSize 12`. C4 under
`!include <C4/C4_Sequence>`: `pc05` and `pc07` (with a technology),
`pc08` (with `$link` and a third row), `pc09` (two Rels), `pc10` (a self
Rel), `pc11` (one column), `pc02` (`WithoutPropertyHeader`: `| a |= b |`,
b bold), `pc03` (no header call: `Property` and `Value`), `pc04` (three
columns, two rows, and the header padded to four), `pc06` (a label C4
wraps above the table). Text and rules in #666, at 12.

c4-h-props, `Rel(u, s, "Uses", $link="https://example.com")` under
`SetPropertyHeader("Key", "Value")` and `AddProperty("a", "b")`:

```
canvas 164 x 290
A href="https://example.com" title="https://example.com"
T x=74.082 y=123.312 12 B fill=#00F underline tl=28.536 "Uses"
T x=57.966 y=141.657 12 B fill=#666 tl=21.441 "Key"
T x=85.647 y=141.657 12 B fill=#666 tl=33.087 "Value"
T x=57.966 y=158.001 12 fill=#666 "a"
T x=85.647 y=158.001 12 fill=#666 "b"
R 54.846,128.828 121.855,128.828
R 54.846,145.173 121.855,145.173
R 54.846,161.517 121.855,161.517
R 54.846,128.828 54.846,161.517
R 82.527,128.828 82.527,161.517
R 121.855,128.828 121.855,161.517
arrow y=165.517
```

Refused, by the names S23 gives: `p17` (`<size:18>` in a cell: the
18-point `a` on 95.016, the blanks beside it on 96.481, and `b` on
89.671), `p18` (two tables split by a
blank line), `p20` (`autonumber`: the number centred on the label at
80.818, unmeasured), `p35` (`|= **a** |= //b// |`, bold italic), `p38`
and `p39` (a note and a participant's name).

A link in a cell is a label's link (T22), and a row is one line to the
jar's `<<…>>` pairing, across its cells and not from one row to the
next (burl-support-2's and burl-support-3's break passes of P). Refused
by T22's names, "in a table in a label": `[[http://e.com/<U+2500>]]`
(r05), `[[http://e.com/<<x>>]]` (r08), the pair across two cells
(`| [[http://e.com{a<<b}]] | [[http://f.com c>>]] |`, t04), within one
(t05), and `&#65;` in a cell (t07). Drawn, and spec fixtures: `&amp;q`
(r06) and `&#x41;q` (h2) in a cell, and `{a<<b}` on one row with `z>>`
on the next (t11), which the jar leaves as written.

### T24. A run of text under 10 high, in every place a line is drawn

Measured 2026-11-08 by lane-puml-tinysize on the jar (1.2026.8, sha256
`5e1ecfa8…c462`) under the oracle's fonts, through svg-judge's
`judge.sh`. The sources and the jar's SVGs held by a spec are
`spec/fixtures/render/oracle/tiny-*`, read by
`spec/render_small_size_spec.cr`. Baselines are `y`; a label's line top
is 56.068 and its bottom 73.774 at 13 points (`text` on 69.965).

`a -> b : text <size:N>sized</size> tail` (`l*-msg`), `sized`'s baseline:

```
N     0       1       6       7       8      10
jar   63.774  64.843  70.188  71.257  71.43  70.844
```

Up to 7, it is 73.774 − 10 + 1.069·N: a run 10 high, its bottom on the
line's, its text its ascent below its top. From 8, 73.774 − 0.293·N, on
the descent. The canvas is 138 throughout. `a -> a` is the same.

The same sweep under `skinparam arrowFontSize B`, B = 9, 13, 20 and 30,
N from 1 to B (`m-b*-n*`), and the same line in `note over a` under
`noteFontSize B` (`t-b*-n*`): every baseline is
min(bottom − 10 + 1.069·N, bottom − 0.293·N), bottom being `text`'s
baseline + 0.293·B, for 90 of 90 pages to 0.002. At 30 points `text` is
on 88.138; `<size:1>` on 87.997, 7 on 94.411, 8 on 94.584, 16 on 92.24.
So the 10 is points, not a share of the line.

A line of it alone (`A -> B : <size:N>only</size>`, `o-*`): the canvas is
131 for every N from 1 to 7 and every B, 132 for 8, 133 for 9; its
baseline is the line's top plus 1.069·N (61.413 at 5). The line is
max(1.362·N, 10) high. So are `one\n<size:5>two</size>` (canvas 148,
`two` on 79.119), a block note's middle line (`b` on 103.671, canvas
172), and two such lines (`two-5`).

A head: `participant "<size:5>P</size>" as P` beside `participant A` puts
P on 31.413 and A on 31.966. The heads stand on one line, so P's line, 10
high against A's 19.068, starts 9.068 lower. `participant "x <size:5>s</size>
y"`, an `actor`'s name, a `box` title, `participantFontSize 5`, and plain
labels under `arrowFontSize 5` and 7 follow the same rule (8 does too:
it is past the crossover).

Also by the rule: `<size:5>` beside a 20-point run (`t` on 78.653), bold,
an unclosed `<size:5>`, beside `<&star>`, in `->>`, `->x`, `-\\`, `<->`,
`[->`, `->]`, a return and a found message, and in `note right of`,
`hnote`, `rnote`, `note across`, `note over` two and a note with a rule.

Refused before and after, by names that are not about size: `<size>` in
a group's label and in a divider ("creole or an escape in a ..."), in a
numbered label ("creole <size> in a numbered label"), and
`noteFontSize`.

Read, not traced, at 149874a, by a blind reader given only the sources and
the numbers above, then checked line by line:
`klimt/creole/legacy/AtomText.java:179-181` (`if (h < 10) h = 10;`),
`klimt/creole/Sea.java:72-80` (`doAlign`: every atom at
`-height + startingAltitude`, so on one bottom), and
`AtomText.java:211-215` (drawn at the unclamped height less the descent).

### T25. A lone `_`, a `#` inside a line, a lone `"` and a `>`, in four places

Measured 2026-11-20 by lane-pumlplain on the picture oracle's jar,
1.2026.10 (a00edda, `picture-oracle.pin`), and on 1.2026.9 (18d0aae),
under the oracle's fonts. The two jars write the same text runs for every
source. The drawn sources and 1.2026.10's SVGs are
`spec/fixtures/render/oracle/plain-<place>-<form>.puml` and `.svg` (48)
and `plain-design-*` (the four design diagrams), and
`spec/render_plain_chars_spec.cr` holds the shard to them, faces
included, along with each form below that stays refused. The whole
probe set, 18 forms in each of the four places with the jar's text runs
and the shard's verdict, is `pumlplain-evidence-2026-11-20.tar.gz` on
burl.burl note 1591. Each block is reduced as T17's are.

`label-underscore-word`: a `_` inside a word is text.

```
A -> B : data_version
--
canvas 145 x 138
text x=28.473 y=69.965 13 "data_version"
```

`label-hash-mid`: so is a `#` inside the line, which is a numbered list
only at the line's start (`#lead` draws `1. lead`).

```
A -> B : Blocks#append
--
text x=28.473 y=69.965 13 "Blocks#append" (94.12 wide)
```

`label-quote-after-run`: the `"` a closed run leaves is drawn after the
run, in the label's face.

```
A -> B : ""a"""
--
text "a" monospace, then text "\""
```

Also drawn as written, in each of the four places: `a_b_c`, `_lead`,
`trail_`, `a__b`, `a # b`, `a -> b`, `a > b`, `a >> b`; and `say "hi"`
and `a"b` in a label, a note and a divider (in a participant's name a
`"` ends the quoted name, a syntax error in 1.2026.10). Drawn as markup:
`__u__` (underlined, except a note line that is only that), `#lead`,
`&#65;` (`A`), `<<g>>` (`«g»`).

**The second probe set** (lane-pumlplain2, the same day and jars): the
same 14 forms in a group's, an alt's and an else's label, a ref, a delay,
a legend, a stereotype and the title, header, footer and caption, 154
sources. Every lone form draws as written, in the place's own face (bold
in a group's tab, an alt's and an else's `[…]`, and the title). The
markup forms are markup there too: `__u__` underlined, `#lead` a
numbered list (`1. lead`) and `&#65;` `A`. `group #lead`, `alt #lead`
and `else #lead` are syntax errors (the `#` is the label's colour), and
`...a -> b...` is a message, not a delay. Their sources and 1.2026.10's
SVGs are `plain2-<place>-<form>` (110 with `title-quoted-run`), held by
`spec/render_plain_places_spec.cr`. The probe set is
`pumlplain2-evidence-2026-11-20.tar.gz` on burl.burl note 1591.

## Where burl differs

With CR-1+2 (lane-puml-creoledraw, on `38b1686e`, after creolegap):

| form | 1.2026.8 | burl | status |
|---|---|---|---|
| `**`, `//`, `<size>`, `<b>`, `<i>` in a label (a message, self-message, return or edge message) | drawn as S1-S7 | **drawn as 1.2026.8 draws it** (CR-1+2, `render/creole.cr`, `render/label.cr`; `spec/render_creole_spec.cr` against 26 of its SVGs). Refused: a `<size>` in a numbered label ("creole <size> in a numbered label"), unmeasured. Under a wrap width, "creole in a wrapped label" until lane-puml-c4wrap | done for labels |
| the same, and `<u>`, `~` and `<&name>`, in a label under a wrap width | cut into words and spaces, each space in its run's face, filled greedily (S16) | **drawn as 1.2026.8 draws it** (lane-puml-c4wrap, `render/label.cr`; `spec/render_wrap_creole_spec.cr` against 45 of its SVGs, 6 of them C4 sources). Refused by name: two blanks together or a blank at a line's edge, a blank other than a space, CJK | done for labels |
| the same in a participant's name, a `\n` name in every kind, and a `participant` display `[ … ]` | drawn as S1-S10 | **drawn as 1.2026.8 draws it** (CR-3, `render/heads.cr`; `spec/render_display_spec.cr` against 36 of its SVGs). Refused by name: a rule line, a heading with italic in it, a bullet, a `[[link]]` | done for names |
| the same in a note | drawn as S1-S7, S12 | **drawn as 1.2026.8 draws it** (CR-4, `render/tiles/note.cr`; `spec/render_creole_places_spec.cr` against its SVGs). Refused by name: creole beside a tab, under `wrapWidth` or centred, a line of `=`s, a heading after a blank, strike-through, a bullet, bold italic | done for notes |
| the same in a box title, bold throughout | drawn as S11 | **drawn as 1.2026.8 draws it** (CR-4, `render/box_title.cr`). Refused by name: bold italic (any `//`), a bullet, a rule, `\\`, and what `box_title_creole?` reads | done for box titles |
| a `*` no command reads (lone, unclosed `**`, `****`), in a label of every kind, wrapped or not | text, in its run's face (S17) | **drawn as 1.2026.8 draws it** (lane-puml-c4legend, `Creole.pieces`' `stars:`; `spec/render_star_spec.cr` against 28 of its SVGs). In a note, a participant's name and the other places that use the label check it is refused, as "creole or an escape in a note" and so on, because it is unmeasured there; a box title already draws it (`box_title_creole?`). *Corrected 2026-11-08:* this row first said "any other place" | done for labels |
| a legend written as a one-column table, as C4's `LAYOUT_WITH_LEGEND` writes it | rows of 14-point runs, `<#colour>` fills, `<color:…>` runs, a grid in the font colour (S18) | **drawn as 1.2026.8 draws it** (lane-puml-c4legend, `render/legend_table.cr`; `spec/render_legend_table_spec.cr` against 54 of its SVGs, c4-f-layout among them). Refused by name: more than one cell, a `|=` header, an empty cell, text beside the table, a `<size>` in a cell, `padding`, `legendBorderThickness`, `monochrome`, and `SHOW_LEGEND`'s table-wide `<#a,#b>` | done for `LAYOUT_WITH_LEGEND` |
| `<U+XXXX>` (`U`, then four or five hex digits) in a label of every kind or a legend table's cell | that character, inside its run (S19) | **drawn as 1.2026.8 draws it** (lane-puml-c4legend, `Creole.pieces`' `unicode:`; `spec/render_unicode_spec.cr` against 12 of its SVGs). In a note, a participant's name or a legend's plain line it is refused, as "creole or an escape in a …", because it is unmeasured there | done for labels and legend cells |
| `<#a,#b>` before a legend table's first row, as C4's `SHOW_LEGEND` writes it | `a` fills that row, `b` draws the grid (S19) | **drawn as 1.2026.8 draws it** (lane-puml-c4legend, `render/legend_table.cr`; c4-bank among the fixtures). Refused by name: before any other row, any other spelling, and beside the row's own `<#c>` | done for the first row |
| a legend whose fill and border are both `none` | no rect (S18) | **no rect**; before lane-puml-c4legend, an invisible `fill="none"` rect that svg-judge read DIFF | done |
| a box title's blanks | kept in its width, dropped from the drawn text (S11) | drawn the same (CR-4); before it, drawn untrimmed at the unshifted x | done |
| a Cf (U+200B, U+2060, U+FEFF...) in bold text | no bold widening | none (CR-4); before it, widened by size/32 | done |
| `[[…]]` in a label (a message, self-message, return, found or lost message), wrapped or not | a run in its own `<a>`, in `hyperlinkColor`, underlined (S22) | **drawn as 1.2026.8 draws it** (c4-h-props L, `Creole.pieces`' `links:`; `spec/render_link_spec.cr` against 165 of its SVGs). Refused by name: markup in a link's label, `%autonumber%` in a link, a paired `<<…>>` on a line with a link, a `<U+…>` in its title or drawn target, a decimal `&#…;` in its drawn target, a link with no label, `monochrome`, a `hyperlinkColor` that draws nothing, `hyperlinkColor` or `hyperlinkUnderline` written after a link | done for labels |
| a table in a label (`|= Key |= Value |`, `| a | b |`), as C4's `AddProperty` writes it | rows of the label's size, header cells bold, columns as wide as their widest cell, a grid 2 below the line above and 2 above the next (S23) | **drawn as 1.2026.8 draws it** (c4-h-props P, `render/label_table.cr`; `spec/render_label_table_spec.cr` against 53 of its SVGs, c4-h-props among them). Refused by name: a `<size>` in a cell, two tables, a table in a numbered or padded label, a row not closed by `\|`, an empty cell | done for labels |
| `x<b>` (a tag with nothing after it) | drawn as written | refused, "creole or an escape in a label" (CR-4); before it, drawn `x` alone | refused until measured further |
| a display opened by another kind (`actor c1 [`) | a class diagram (S9) | refused, "not sequence-diagram syntax: actor" | unchanged, by S9 |
| `%autonumber%` in a label or a name | replaced by the number (`two [%autonumber%]` under `autonumber 7` draws `two [7]`; corpus c0616); `%date%` and `%foo%` draw as written | refused, "%autonumber% in a label / participant name" | refused until measured further |
| `//italic//` in a label | italic | drawn italic (CR-1+2); before creolegap, drawn as written | done |
| `\n<size:12>` in a box title | two lines, the second 12 pt | drawn (CR-4, S11) | done |
| `\n` in a label, plain | lines as S5 | drawn, matching (T4 `L-nl`) | unchanged |
| bold italic | its own face (S3) | refused, "creole bold italic in a label" | refused until measured |
| bullets, numbered lists, rules | as G2 | refused; a bullet line in a label is "a creole bullet in a label" | outside C4's subset |
| `<&name>` in a label (a message, self-message or return) or a note | drawn as S13 | **drawn as 1.2026.8 draws it** (lane-puml-openiconic, `render/icon.cr`, `render/openiconic.cr`; `spec/render_icon_spec.cr` against T13). Refused by name: a line of icons alone in a numbered label; in PNG and PDF, an icon with an arc | done for labels and notes |
| `<&name>` anywhere else, or with a colour or a scale | drawn as S13 | refused, "an OpenIconic icon in a group label" (title, header, footer, caption, participant name, box title, group and else labels, divider), "an OpenIconic icon with a colour or a scale in a label" | refused until a population needs it |
| `<u>…</u>` in a label (a message, self-message, return, found or lost message) or a note of any shape | an underlined run (S14) | **drawn as 1.2026.8 draws it** (lane-puml-notecreole, `render/creole.cr`; `spec/render_note_creole_spec.cr` against T14's SVGs) | done for labels and notes |
| `<u>` anywhere else | an underlined run | refused, "creole or an escape in a group label" (participant name, divider, ref alike), unmeasured there | refused until measured |
| `<u></u>`, empty | `<u>` open to the line's end, `</u>` drawn underlined (S14) | refused, "an empty <u></u> in a note / label" | refused: a quirk with no population (burl-coordinator, 2026-11-07) |
| `~` before a letter, a digit, a blank, another `~` or a vertical bar, or last, in a label or a note | drawn as written (S14) | **drawn as 1.2026.8 draws it** (lane-puml-notecreole) | done for labels and notes |
| `~` before other punctuation, and a closed `~~x~~` | an escape: the `~` dropped, the next character as written | refused, "creole or an escape in a label / note" | refused until measured further |
| a whole line `--title--` in a note, hnote or rnote | a rule with a title, which in a `note` opens a section (S14) | **drawn as 1.2026.8 draws it** (lane-puml-notecreole, `render/tiles/note_rule.cr`). Refused by name: an empty title, an hnote or rnote title with a blank at either end, a heading or struck text in a title, beside a tab, wrapped or centred | done for notes |
| `--strike--` as a label, and struck text inside a line (`x --s-- y`) | a rule; a `line-through` run | refused, "creole strike-through, a heading or a separator in a label / note" | refused until measured further |
| a lone `_` (`data_version`, `_lead`, `a__b`) in a label, a note, a participant's name or a divider | text, in its run's face (S25) | **drawn as 1.2026.10 draws it** (lane-pumlplain, `Creole.pieces`' `plain_chars:`, `DiagramChecks.plain_creole?`; `spec/render_plain_chars_spec.cr`, T25's probes on burl.burl note 1591). Refused: a closed `__x__`, `____`. The same since lane-pumlplain2 in a group, alt or else label, a ref, a delay, a legend and the title, header, footer and caption (`plain_or_run_creole?`; `spec/render_plain_places_spec.cr`) | done in every sequence place that asks |
| a `#` inside a line (`Blocks#append`, `a # b`) in the same four places | text (S25) | **drawn as 1.2026.10 draws it** (lane-pumlplain, as above). Refused: a `#` at a line's start (a numbered list in 1.2026.10) or after blanks there, an entity `&#…`. The same since lane-pumlplain2 in the places the row above names, where a `#` opening a group, alt or else label is its colour | done in every sequence place that asks |
| a lone `"` (`say "hi"`, `a"b`, the `"` after `""a""`) in a label, a note or a divider | text (S25) | **drawn as 1.2026.10 draws it** (lane-pumlplain, as above). Refused: a `""` no run closes, a `"` inside a run's own text. The same since lane-pumlplain2 in the places the first row names; `title ""t""` draws `"t"` | done in every sequence place that asks but a participant's name, where a `"` ends the name |
| a `>` (`a -> b`, `a >> b`) in the same four places | text (S25) | **drawn as 1.2026.10 draws it** (lane-pumlplain, as above). A `<` stays refused, so `<<g>>` and every tag do too. The same since lane-pumlplain2 in the places the first row names | done in every sequence place that asks |

**Text art** keeps refusing every creole form. Its oracle is 1.2026.3,
whose text art draws `//W//` as written (09's creolegap transcript), and
drawing creole there is a separate slice (note 529, ruled 2026-10-16).

## Open questions

1. **The bold italic face** (S3). Settle it by reading `FontConfiguration`
   and the oracle's `fonts.conf` for the bold italic slot, then measuring
   a dozen strings.
2. **The `<U+…>` and `&#…;` forms** C4's legend writes are RND-3's
   (the legend table), not this area's.

Answered on 2026-10-16 by burl-ff's probes (T10), and folded in above:
bullets in displays and box titles (G2), `\n` in notes and names (G1),
and heading order 3 (G6).
