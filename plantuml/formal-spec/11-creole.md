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
`<text>`, 144.261 wide (note 529's probe `l5`). *Correction to note 529:*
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
  three runs), a note's separators (`--`, `..`), a bullet, bold italic,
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

1.2026.8 (`149874a`), 2026-10-16. Each probe is a fixture of `spec/render_display_spec.cr` (`o8/display-*.puml` and `.svg`). The other seven kinds' `kind c1 [` ... `]` (`actor-v1` ... `queue-v8`, 56 probes, kept on plantuml.burl note 37) all have `data-diagram-type="CLASS"`: not sequence diagrams. U+00A0 is written `<NBSP>`.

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

Read off 1.2026.8's own SVGs, which are the `o8/place-*` fixtures (`t*`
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

## Where burl differs

With CR-1+2 (lane-puml-creoledraw, on `38b1686e`, after creolegap):

| form | 1.2026.8 | burl | status |
|---|---|---|---|
| `**`, `//`, `<size>`, `<b>`, `<i>` in a label (a message, self-message, return or edge message) | drawn as S1-S7 | **drawn as 1.2026.8 draws it** (CR-1+2, `render/creole.cr`, `render/label.cr`; `spec/render_creole_spec.cr` against 26 of its SVGs). Refused: under a wrap width ("creole in a wrapped label") and a `<size>` in a numbered label ("creole <size> in a numbered label"), both unmeasured | done for labels |
| the same in a participant's name, a `\n` name in every kind, and a `participant` display `[ … ]` | drawn as S1-S10 | **drawn as 1.2026.8 draws it** (CR-3, `render/heads.cr`; `spec/render_display_spec.cr` against 36 of its SVGs). Refused by name: a rule line, a heading with italic in it, a bullet, a `[[link]]` | done for names |
| the same in a note | drawn as S1-S7, S12 | **drawn as 1.2026.8 draws it** (CR-4, `render/tiles/note.cr`; `spec/render_creole_places_spec.cr` against its SVGs). Refused by name: creole beside a tab, under `wrapWidth` or centred, a line of `=`s, a heading after a blank, strike-through, a bullet, bold italic | done for notes |
| the same in a box title, bold throughout | drawn as S11 | **drawn as 1.2026.8 draws it** (CR-4, `render/box_title.cr`). Refused by name: bold italic (any `//`), a bullet, a rule, `\\`, and what `box_title_creole?` reads | done for box titles |
| a box title's blanks | kept in its width, dropped from the drawn text (S11) | drawn the same (CR-4); before it, drawn untrimmed at the unshifted x | done |
| a Cf (U+200B, U+2060, U+FEFF...) in bold text | no bold widening | none (CR-4); before it, widened by size/32 | done |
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
