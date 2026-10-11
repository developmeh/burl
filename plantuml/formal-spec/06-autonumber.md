# 06. Autonumber

Source: `87fe16c0d75e95191e5d2434d0609e7f298c1428` of plantuml/plantuml,
2026-09-25; oracle `PlantUML version 1.2026.3 / 208af3a [2026-05-08
16:11:48 UTC]` (`oracle.sh version`), running on the JVM its wrapper
names, `openjdk-21.0.12+2`, locale en-US.

**Which oracle.** `CONFORMANCE.md` measured 1.2026.8; every transcript
here ran under 1.2026.3, and the Java citations are to a checkout four
months newer than that binary. The two agree wherever both were read:
the stack traces in T37-T39 name `AutoNumber.java:75` and `:86`, which
are the same statements at those lines at `87fe16c0`. Nothing here was
re-run under 1.2026.8 (see *Open questions*).

**Citations.** `File.java:line` means the file under
`src/main/java/net/sourceforge/plantuml/` at `87fe16c0`. The checkout is
sparse, so `regex/`, `klimt/`, `asciiart/` and `StringUtils.java` were
read with `git show 87fe16c0:<path>`; the line numbers are the same.
`Tn` is a transcript below.

**Reading utxt.** The oracle's text backend turns a number rendered as
`<b>digits</b>` -- and only that shape, digits alone inside `<b>` --
into Unicode mathematical bold digits (U+1D7CE + d: `𝟏 𝟐 𝟑`), then strips
every other `<...>` tag from the number (not from the label), then joins
the number to the first label line with one space (`asciiart/ComponentTextArrow.java:80-106`,
`StringUtils.java:128-146`). So `𝟏𝟎` in utxt is `10` in bold, while a
bold `[001]` or bold `1.1.1` prints as plain ASCII (T7, T8, T41). Where
styling matters the transcripts use `oracle.sh svg`, reduced to its
`<text>` nodes: `'5' {b}` is `font-weight="700"`, `{i}` italic,
`{underline}` / `{line-through}` a `text-decoration`, `{fill=#RRGGBB}` a
non-black fill.

## Grammar

Four commands share the first token `autonumber`. Each is one whole line
(`RegexLeaf.start()`/`end()`, `^...$`, `regex/RegexLeaf.java:50-51`),
**case-insensitive** throughout (`Pattern.CASE_INSENSITIVE`,
`regex/Pattern2.java:114`; T32). They are registered in the order
start, stop, resume, inc (`sequencediagram/SequenceDiagramFactory.java:146-149`);
the languages are disjoint (a `START` begins with a digit; `stop`,
`resume`, `inc` with letters), so the order never decides a line.

Macros, from `regex/Pattern2.java:56-59`:

```
ws      = "\s" | U+00A0 ;                                  (* %s *)
quote   = '"' | U+201C | U+201D | U+E121 ;                  (* %g; U+E121 is Jaws.BLOCK_E1_INVISIBLE_QUOTE, jaws/Jaws.java:55 *)
nonword = any char not \p{L}, not \p{N}, not \s, not U+00A0 ;  (* [^%pLN%s] on the JVM *)
digit   = "0".."9" ;
```

### Start

```
start-cmd = "autonumber" , {ws} , [ START ] , [ ws , {ws} , STEP ] , [ ws , {ws} , FORMAT ] , {ws} ;
START     = digit , [ { nonword , {nonword} | digit , {digit} } , digit ] ;
STEP      = digit , {digit} ;
FORMAT    = quote , format-char , { format-char } , quote ;   (* format-char: anything but a quote *)
```

Read from `sequencediagram/command/CommandAutonumber.java:62-77`:

```java
RegexLeaf.start(), new RegexLeaf("autonumber"), RegexLeaf.spaceZeroOrMore(),
new RegexLeaf(1, "START", "(\\d(?:(?:[^%pLN%s]+|\\d+)*\\d)?)?"),
new RegexOptional(new RegexConcat(RegexLeaf.spaceOneOrMore(), new RegexLeaf(1, "STEP", "(\\d+)"))),
new RegexOptional(new RegexConcat(RegexLeaf.spaceOneOrMore(), new RegexLeaf(1, "FORMAT", "[%g]([^%g]+)[%g]"))),
RegexLeaf.spaceZeroOrMore(), RegexLeaf.end()
```

- The space after `autonumber` is **optional** before `START`:
  `autonumber10` starts at 10 (T34). It is **required** before `STEP`
  and before `FORMAT`: `autonumber"0"` is a syntax error (T35a).
- `START` begins and ends with a digit; between them any run of digits
  and of non-letter, non-number, non-space characters. So `1.1.1`,
  `1-2`, `1/2/3`, `1..2` and `1)2` are all one `START` (T11), while
  `1a` and `1.` are syntax errors (T35e, T35f). A leading `-` cannot
  begin one: see T40 for what `autonumber -1` does instead.
- `STEP` is digits only; there is no negative step. At most one `START`
  and one `STEP`: `autonumber 1 1 1` is a syntax error (T35b).
- `FORMAT` is non-empty and delimited by any of the four quote
  characters, which need not match (`"<b>x0”` is accepted, T4).
  `autonumber 1 ""` is a syntax error (T35h); single quotes are not
  quotes here (T35g).
- Every part is optional, which gives the six forms `autonumber`,
  `autonumber N`, `autonumber N M`, `autonumber "F"`, `autonumber N "F"`,
  `autonumber N M "F"` (T1-T4). There is no `autonumber M "F"` meaning a
  step without a start: the first number is always `START`.

### Stop

```
stop-cmd = "autonumber" , ws , {ws} , "stop" , {ws} ;
```

`sequencediagram/command/CommandAutonumberStop.java:60-66`. Nothing may
follow `stop`: `autonumber stop now` is a syntax error (T35c).

### Resume

```
resume-cmd = "autonumber" , ws , {ws} , "resume" , {ws} , [ ws , {ws} , INC ] , [ ws , {ws} , FORMAT ] ;
INC        = digit , {digit} ;
```

`sequencediagram/command/CommandAutonumberResume.java:61-76`:

```java
new RegexLeaf("autonumber"), RegexLeaf.spaceOneOrMore(), new RegexLeaf("resume"), RegexLeaf.spaceZeroOrMore(),
new RegexOptional(new RegexConcat(RegexLeaf.spaceOneOrMore(), new RegexLeaf(1, "INC", "(\\d+)"))),
new RegexOptional(new RegexConcat(RegexLeaf.spaceOneOrMore(), new RegexLeaf(1, "DF", "[%g]([^%g]+)[%g]"))),
RegexLeaf.end()
```

- Four forms: `autonumber resume`, `autonumber resume M`,
  `autonumber resume "F"`, `autonumber resume M "F"` (T5-T7).
- The number after `resume` is an **increment**, never a start value
  (T6). There is no way to resume at a new value.
- A space is required before `INC`: `autonumber resume5` is a syntax
  error (T35d).
- The regex has no trailing `spaceZeroOrMore`, yet trailing spaces are
  accepted (T33): the line reaches the command already trimmed.

### Increment

```
inc-cmd = "autonumber" , ws , {ws} , "inc" , [ ws , {ws} , POS ] , {ws} ;
POS     = "A".."Z" | "a".."z" ;
```

`sequencediagram/command/CommandAutonumberIncrement.java:61-71`. `POS`
is **one** letter (`inc AB` and `inc 1` are syntax errors, T35i,
T35j). It names a component of a dotted number, `a` = the first; case
does not matter (`StringUtils.goLowerCase(position.charAt(0)) - 'a'`,
`:103`; T32).

### What is not grammar

- No `autonumber` form takes a dotted `INC` or `STEP`, a sign, or a
  keyword other than `stop`, `resume`, `inc`.
- The format string is not creole to the parser. It is a
  `java.text.DecimalFormat` pattern, compiled when the line is read
  (`CommandAutonumber.java:123-130`, `CommandAutonumberResume.java:103-112`);
  creole is applied to the *output* of that pattern when the number is
  drawn (see *The format mini-language*).

## Semantics

### The parser's element

burl's `Autonumber` element (`src/plantuml/autonumber.cr`) has
`Autonumber::Action` = `Start | Stop | Resume | Inc` and the fields
`start`, `components`, `separators`, `increment`, `format` and
`component`. The oracle's four commands map onto it as:

| command | `Autonumber::Action` | fields |
|---|---|---|
| start-cmd | `Start` | `components` / `separators` = `START` split into digit runs (as integers) and the runs between them; `start` = the one component when there is one, else nil; `increment` = `STEP`; `format` = `FORMAT` |
| stop-cmd | `Stop` | none |
| resume-cmd | `Resume` | `increment` = `INC`, `format` = `FORMAT` |
| inc-cmd | `Inc` | `component` = `POS - 'a'`, nil without a letter |

A line none of the four grammars accepts, a number past 2147483647, a
`FORMAT` that is not a `DecimalFormat` pattern, and the three crashes
(T37-T39) are `Unsupported` instead; see *Where burl differs*.

### The state

The oracle keeps one `AutoNumber` per diagram
(`sequencediagram/SequenceDiagram.java:453`) with five fields
(`sequencediagram/AutoNumber.java:41-46`):

| field | initial value | meaning |
|---|---|---|
| `running` | `false` | whether a message now takes a number |
| `current` | `null` | a `DottedNumber`: a list of integers `nums` and the separator strings `seps` between them |
| `increment` | `0` (Java default) | added to the last component after each numbered message |
| `format` | `null` | a `DecimalFormat` |
| `last` | `""` | the most recent number handed out, formatted |

A `DottedNumber` is built from the `START` text by splitting it into
runs of digits and runs of non-digits (`DottedNumber.java:53-68`).
Digit runs are parsed as integers, so leading zeros are lost: `010` is
10 and `01.02` is `1.2` (T14, T15).

### The numbering fold

Walk the diagram's lines in source order, across every `newpage`, with
the state above. For each element:

1. **`autonumber [START] [STEP] ["F"]`** (`CommandAutonumber.java:110-132`,
   `AutoNumber.java:48-53`): set `running = true`;
   `current = DottedNumber(START)`, or `DottedNumber("1")` without one;
   `increment = STEP`, or 1 without one; `format = F`, or `<b>0</b>`
   without one. All four are replaced: a bare `autonumber` after
   `autonumber 1 2` restarts at 1 stepping by 1 (T14), and after
   `autonumber 1 "(0)"` it draws in the default bold again (T45).
   If `F` is not a valid `DecimalFormat` pattern the diagram is
   refused, exit 200, `Error in pattern : F` (T36).
2. **`autonumber stop`** (`AutoNumber.java:55-57`): set
   `running = false`. `current`, `increment` and `format` are kept.
3. **`autonumber resume [M] ["F"]`** (`AutoNumber.java:59-72`): set
   `running = true`; if `M` is given, `increment = M`; if `F` is given,
   `format = F` (refused as in step 1 if invalid, T36c). `current` is
   **not** changed: numbering continues from the value it had when it
   stopped (T5-T7). Resuming a state that never started leaves
   `current` null, and the next numbered message crashes the oracle
   (exit 200, `NullPointerException`, T37).
4. **`autonumber inc [X]`** (`DottedNumber.java:92-104`): let `n` be the
   number of components of `current` and `k` be `X - 'a'` if a letter
   is given, else `0` when `n == 1` and `n - 2` otherwise (the
   second-to-last component). Add 1 to component `k` and set every
   component after `k` to 1. This happens **whether or not `running`**
   (T14). Before any start `current` is null and the oracle crashes at
   the `inc` line (T38); a `k >= n` crashes with
   `IndexOutOfBoundsException` (T39).
5. **A message** -- every element made by `CommandArrow`
   (`CommandArrow.java:411`), `CommandExoArrowAny` (`[->`, `->]`,
   `CommandExoArrowAny.java:137`) or `CommandReturn` (both arms,
   `CommandReturn.java:135,138`): call `getNextMessageNumber`
   (`AutoNumber.java:82-89`). If `running` is false the message has no
   number. Otherwise its number is `render(current, format)`, that
   string is stored in `last`, and then `current`'s **last** component
   is increased by `increment` (`DottedNumber.incrementMinor`,
   `DottedNumber.java:86-90`). This covers self-messages (T1),
   bidirectional, lost and half arrows (T42), returns with or without a
   label and returns from a self-message (T16, T17), exo arrows in both
   directions (T18), each message of a teoz `&` pair and a multicast
   `A -> B & C`, which is one message and takes one number (T43).
6. **Anything else** leaves the state alone: participant declarations,
   `activate`/`deactivate`/`create`/`destroy` and the `++`/`--`
   suffixes (T21), notes, `ref over`, `==` dividers, `...` delays,
   `|||` spaces, every group keyword and `else`/`end` (T19, T20), and
   `newpage` (T22). Groups do not scope the numbering: a message inside
   `alt` takes the next number and the one after `end` continues from it.

`render(current, format)` (`DottedNumber.java:106-111`):

- If `current` has one component and no separator, it is
  `format.format(nums[0])` -- the `DecimalFormat` output.
- Otherwise -- any dotted number -- it is `"<b>" + current + "</b>"`,
  where `current` prints its components and separators in order
  (`DottedNumber.java:75-84`). **The format is ignored**, whether it
  came from `autonumber 1.1 5 "<u>[000]"` or from a later
  `resume 5 "<u>0"`: a dotted number is always plain digits and
  separators, in bold (T12, T13).

`increment` may be 0, and then every message shows the same number
(T14). The pipeline runs in the parser pass: the numbers are fixed when
each line is read, before any layout (`CommandArrow.java:411-413`), and
`!pragma teoz true` gives the same numbers (T23).

### The number on the picture

- The message's label becomes a `Display` whose first line is a
  `MessageNumber` holding the rendered string
  (`AbstractMessage.java:199-206`). A message with no number keeps its
  plain label.
- That first line is laid out as its own creole block, in
  `CreoleMode.FULL`, with a 4-pixel right margin, and placed left of the
  label block, the two centred on each other vertically
  (`klimt/creole/Display.java:663-665, 704-714`). In SVG a number beside
  a three-line label sits on the middle line's baseline; utxt instead
  prints it on the first line (T31). The SVG is the geometry burl
  follows; utxt's placement is a property of that backend
  (`ComponentTextArrow.java:82`).
- The number takes the label's font (13 px sans-serif in T1) and adds
  only what its own creole says. The default `<b>0</b>` is why an
  unformatted number is bold; the pattern `0` draws it in regular
  weight (T24 row `0`).
- A return with no label draws the number alone (T17).

### `%autonumber%`

- In a message label, `%autonumber%` is replaced by `last` with only
  the `<b>` and `</b>` tags removed (`SequenceDiagram.java:613-614`,
  `AutoNumber.java:91-95`). The replacement happens after the message
  took its number (`CommandArrow.java:411` before `:413`), so it is the
  message's own number (T29).
- Other tags survive: with format `<u>[000]` the label reads
  `one [<u>[001]]` and the second `[001]` is underlined too (T29).
- Before any number has been handed out it is the empty string; after
  `stop` it is still the last number handed out (T29).
- In a note it is the number of the most recent numbered message
  (`command/note/sequence/FactorySequenceNoteCommand.java:161,184` and
  the three other note factories; T30).
- Only `CommandArrow` and the note factories call `manageVariable`
  (`git grep manageVariable`); a `return` label or an exo-arrow label
  keeps `%autonumber%` literally. UNMEASURED.

### The format mini-language

The `FORMAT` string is a `java.text.DecimalFormat` pattern, compiled
with `new DecimalFormat(df)` (`CommandAutonumber.java:127`) under the
JVM's default locale. Its **output**, not the pattern, is then creole.
So there are two languages layered, and each character is read by the
first one that claims it:

1. **DecimalFormat** claims, unquoted: `0` (a digit, zero-padded),
   `#` (a digit, not padded), `,` (grouping), `.` (decimal point),
   `E` inside the number part (exponent), `;` (the negative
   sub-pattern), `%` (x100), `‰` (x1000), `¤` (currency) and `'`
   (quote: `'x'` is a literal `x`, `''` a literal `'`). Every other
   character -- letters, `<`, `>`, `[`, `]`, `(`, `)`, `:`, `=`, `*`,
   `/`, `_`, spaces, digits `1`-`9` -- is literal prefix or suffix.
2. **Creole** then reads the formatted string: `<b>`, `<i>`, `<u>`,
   `<s>`, `<font color=...>`, `<color:...>`, `<size:...>`,
   `<back:...>`, `**`, `//`, `__`, and a leading `#` as a numbered-list
   item.

**DecimalFormat does not stop at the first literal.** Measured (T25),
not read off the JDK: an unquoted `0`, `#` or `.` that appears after
the number part has ended still joins the number part, and the literal
characters in between become suffix. `<b>0</b>.` formats to
`<b>5.</b>`; `0<size:20>` to `05<size:2>`. A `#` after a `0`, or a second
`.`, is refused instead (`0 #`, `0.0.0`).

The consequence that bites: a `0` or `#` inside what reads as creole is
a DecimalFormat digit. `<font color=#FF0000>0` formats to
`<font color=00005FF>` -- the zeros and `#` became the number -- and the
SVG backend crashes on the colour (T26). `<size:20>0` formats to
`<size:205>` and draws no number at all (T27). Quoting the digits for
DecimalFormat fixes both: `<font color='#FF0000'>0` and `<size:'20'>0`
(T26).

Every pattern below was run through the oracle JVM's `DecimalFormat`
directly (T25) and through the oracle (T24, and T26-T28 where named),
with the number 5 unless the row says otherwise. "Drawn" is the SVG
text node.

| pattern | DecimalFormat output (T25) | drawn (T24) | what it shows |
|---|---|---|---|
| *(none)* = `<b>0</b>` | `<b>5</b>` | `'5' {b}` | the default is bold |
| `0` | `5` | `'5'` | the minimal pattern: regular weight |
| `00` | `05` | `'05'` | each `0` is a padded digit |
| `000` | `005` | `'005'` | |
| `#` | `5` | `'5'` | `#` is an unpadded digit |
| `##` | `5` | `'5'` | |
| `#0` | `5` | `'5'` | |
| `[000]` | `[005]` | `'[005]'` | brackets are literal |
| `(0)` | `(5)` | `'(5)'` | |
| `<b>[000]` | `<b>[005]` | `'[005]' {b}` | an unclosed tag runs to the end |
| `<b>000</b>` | `<b>005</b>` | `'005' {b}` | |
| `<b>0</b>.` | `<b>5.</b>` | `'1.' {b}` (T41, n=1) | the `.` is a decimal point and joins the number, inside the `</b>` |
| `<u>0` | `<u>5` | `'5' {underline}` | |
| `<i>0` | `<i>5` | `'5' {i}` | |
| `<s>0` | `<s>5` | `'5' {line-through}` | |
| `<font color=red>0` | `<font color=red>5` | `'5' {fill=#FF0000}` | letters are literal |
| `<font color=blue>0</font>` | `<font color=blue>5</font>` | `'5' {fill=#0000FF}` | |
| `<color:red>0` | `<color:red>5` | `'5' {fill=#FF0000}` | |
| `<back:yellow>0` | `<back:yellow>5` | `'5'` | background not visible in `<text>` |
| `**0**` | `**5**` | `'5' {b}` | creole bold |
| `//0//` | `//5//` | `'5' {i}` | creole italic |
| `__0__` | `__5__` | `'5' {underline}` | creole underline |
| `Msg 0:` | `Msg 5:` | `'Msg 5:'` | |
| `0 End` | `5 End` | `'5 End'` | `E` after the number part is literal |
| `A0` | `A5` | `'A5'` | |
| `Step ` | `Step 5` | `'Step 5'` | no digit character: the number is appended |
| `0-` | `5-` | `'5-'` | |
| `#,##0` (1234) | `1,234` | `'1,234'` | grouping, locale en-US; 999 then 1000 draw `999`, `1,000` (T28) |
| `0.00` | `5.00` | `'5.00'` | |
| `0.` | `5.` | `'5.'` | |
| `0%` | `500%` | `'500%'` | `%` multiplies by 100 |
| `0E0` | `5E0` | `'5E0'` | scientific |
| `0;(0)` | `5` | `'5'` | the negative sub-pattern is never used |
| `''0` | `'5` | `''5'` | `''` is a literal quote |
| `'#'0` | `#5` | `'1.'` `'5'` | a literal `#` -- which creole then reads as a numbered list |
| `<font color=#FF0000>0` | `<font color=00005FF>` | SVG crashes, utxt draws no number (T26) | `#` and `0` are digits |
| `<font color='#FF0000'>0` | `<font color=#FF0000>5` | `'1' {fill=#FF0000}` (T26, n=1) | quoted, it works |
| `<size:20>0` | `<size:205>` | `' '` only (T27) | the `0` of `20` joins the number |
| `<size:'20'>0` | `<size:20>5` | `'1'` at y=106.2 beside a label at y=103.4 (T26, n=1) | quoted, it works |
| `0 #` | refused: `Malformed pattern` | exit 200, `Error in pattern : 0 #` (T36) | |
| `0.0.0` | refused: `Multiple decimal separators` | exit 200, `Error in pattern : 0.0.0` (T36) | |
| `#0#` | refused: `Malformed pattern` | not run through the oracle | |
| `0'` | refused: `Malformed pattern` | not run through the oracle | |

**The locale is part of the pattern's meaning.** `#,##0.00` on 1234
draws `1,234.00` under en-US and `1.234,00` when the same binary runs
with `-Duser.language=de -Duser.country=DE` (T44). The oracle's crash
page names its defaults as `Language: en`, `Country: US` (T26).

**What the parser checks.** `PlantUML::DecimalPattern.error` is a port
of `DecimalFormat.applyPattern`'s checking -- every statement that can
throw, none that only configures -- so a format is refused exactly when
`new DecimalFormat(F)` throws, and the refusal carries the JDK's message
(D9). Measured, not argued: 65765 distinct patterns (39 hand-picked seeds,
T25's four refusals among them; random strings of length 1-9 over `0 # . , ; % ‰ ' E ¤ - x < > 1`
and space up to 60000, and every string of length 1-4 over
`0 # . , ; % ' E x`) were run
through the oracle's JVM (`DV.java`, `new DecimalFormat(line)`) and
through the port; the two outputs, `OK` or the exception message, agree
on every line (18704 accepted, 47061 refused, all seven JDK messages
represented). A mutation that dropped the unclosed-quote test made 12347
lines differ. The harness is `scratchpad/fix/06/{DV.java,dv.cr,gen.cr}`.
What a pattern *formats to* is the numbering fold's
(`PlantUML::AutonumberFold.format`, `src/plantuml/folds/autonumber.cr`,
plan 193 slice 4), for a subset ruled by Paul on 2026-10-04 ("Subset,
refuse the rest", widened the same day by "Grouping and fraction"): a
literal prefix, `#` and `0` digits with zero padding, `,` grouping, a
`.` with its fraction digits, a literal suffix, `'` quoting, en-US. The
digits are counted as `DecimalFormat.applyPattern` counts them and
formatted as `subformat` formats an integer: so `#,##0` groups by three
and `#,#0` by two, `0.00` prints two zeros after the point, `0.` and
`#.` keep a bare point (`5.`) and `.0` prints `.0` for zero. `%`, `‰`,
`¤`, an exponent, digits that rejoin the number after a literal (T25)
and a negative value under a negative subpattern (T46) are refused by
name, not approximated. Against the oracle's JDK 21 `DecimalFormat`
(`new DecimalFormat(p, DecimalFormatSymbols.getInstance(Locale.US))`):
burl-ff found no disagreement over 3,638 patterns before grouping and
fraction were added; after, lane-puml-06b ran 14,003 patterns the
parser accepts (32 hand-picked grouping and fraction seeds, the rest
random strings of up to eight tokens weighted toward `0 # , .`) at 14
values -- 0, 1, 5, 12, 123, 999, 1000, 1234, 12345, 1234567,
2147483647, -2147483648, -5, -1234567 -- and found 108,679 results
equal, 0 different and 87,363 refused by name. 5,710 of the equal
results contain a grouping separator and 25,822 a decimal point.
Mutations: grouping off by one made 1,384 results differ, and dropping
the fraction digits 4,714.

## Oracle transcripts

All under `PlantUML version 1.2026.3 / 208af3a [2026-05-08 16:11:48 UTC]`,
run as `PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml plantuml/oracle.sh <mode> < file.puml`.
Probe files are `scratchpad/oracle/06/<name>.puml`, named per
transcript. utxt excerpts keep only the rows with message text; SVG
excerpts keep only the message `<text>` nodes, reduced as described at
the top. Exit codes are `oracle.sh`'s.

### T1. Bare `autonumber`, and a self-message (t01)

```
@startuml
autonumber
Alice -> Bob : hello
Bob -> Alice : hi
Alice -> Alice : self
@enduml
```
`utxt`, exit 0:
```
        │   𝟏 hello     │
[...]
        │     𝟐 hi      │
[...]
        │    │ 𝟑 self   │
```
`svg`: `'1' {b}` `'hello'` / `'2' {b}` `'hi'` / `'3' {b}` `'self'`, all 13 px.

### T2. `autonumber N` (t02)

```
@startuml
autonumber 10
A -> B : one
A -> B : two
@enduml
```
`utxt`, exit 0: `𝟏𝟎 one`, `𝟏𝟏 two`.

### T3. `autonumber N M` (t03)

```
@startuml
autonumber 10 5
A -> B : one
A -> B : two
A -> B : three
@enduml
```
`utxt`, exit 0: `𝟏𝟎 one`, `𝟏𝟓 two`, `𝟐𝟎 three`.

### T4. The format forms, and the quote characters (f10, e20)

```
@startuml
autonumber "(0)"
A -> B : one
autonumber 3 "(0)"
A -> B : two
autonumber 10 5 "(0)"
A -> B : three
A -> B : four
autonumber "<b>x0”
A -> B : five
@enduml
```
`utxt`, exit 0: `(1) one`, `(3) two`, `(10) three`, `(15) four`, `x1 five`.

```
@startuml
autonumber 1 “[0]”
A -> B : one
@enduml
```
`utxt`, exit 0: `[1] one`.

### T5. A message before `autonumber`, `stop`, `resume`, restart (t04)

```
@startuml
A -> B : before
autonumber
A -> B : one
A -> B : two
autonumber stop
A -> B : stopped
autonumber resume
A -> B : resumed
autonumber
A -> B : restarted
@enduml
```
`utxt`, exit 0: `before`, `𝟏 one`, `𝟐 two`, `stopped`, `𝟑 resumed`, `𝟏 restarted`.

### T6. `autonumber resume M` changes the increment, not the value (t05)

```
@startuml
autonumber 10 10
A -> B : one
autonumber stop
A -> B : stopped
autonumber resume 3
A -> B : two
A -> B : three
@enduml
```
`utxt`, exit 0: `𝟏𝟎 one`, `stopped`, `𝟐𝟎 two`, `𝟐𝟑 three`.

### T7. `resume "F"` and `resume M "F"` (t06)

```
@startuml
autonumber 1 "<b>[000]"
A -> B : one
autonumber stop
A -> B : stopped
autonumber resume "<u>(0)"
A -> B : two
autonumber stop
autonumber resume 5 "<i>#"
A -> B : three
A -> B : four
@enduml
```
`utxt`, exit 0: `[001] one`, `stopped`, `(2) two`, `3 three`, `8 four`.
`svg`: `'[001]' {b}`, `'stopped'`, `'(2)' {underline}`, `'3' {i}`, `'8' {i}`.

### T8. A dotted start and `inc` with and without a letter (t07)

```
@startuml
autonumber 1.1.1
A -> B : one
A -> B : two
autonumber inc B
A -> B : three
autonumber inc A
A -> B : four
autonumber inc
A -> B : five
@enduml
```
`utxt`, exit 0: `1.1.1 one`, `1.1.2 two`, `1.2.1 three`, `2.1.1 four`, `2.2.1 five`.
`svg`: every number `{b}` -- `'1.1.1' {b}` ... `'2.2.1' {b}`.

### T9. `inc` on a two-component number (t08)

```
@startuml
autonumber 1.5
A -> B : one
autonumber inc
A -> B : two
autonumber inc A
A -> B : three
@enduml
```
`utxt`, exit 0: `1.5 one`, `2.1 two`, `3.1 three`.

### T10. `inc` on a plain number (t09)

```
@startuml
autonumber 7
A -> B : one
autonumber inc
A -> B : two
autonumber inc A
A -> B : three
@enduml
```
`utxt`, exit 0: `𝟕 one`, `𝟗 two`, `𝟏𝟏 three`.

### T11. Separators other than `.` (e14)

```
@startuml
autonumber 1-2
A -> B : one
autonumber inc A
A -> B : two
autonumber 1/2/3
A -> B : three
autonumber 1..2
A -> B : four
autonumber 1)2
A -> B : five
@enduml
```
`utxt`, exit 0: `1-2 one`, `2-1 two`, `1/2/3 three`, `1..2 four`, `1)2 five`.

### T12. A dotted number ignores its format; the step goes to the last component (e17)

```
@startuml
autonumber 1.1 5 "<u>[000]"
A -> B : one
A -> B : two
@enduml
```
`utxt`, exit 0: `1.1 one`, `1.6 two`. `svg`: `'1.1' {b}`, `'1.6' {b}` -- no underline, no brackets.

### T13. A dotted number ignores a resumed format too (f06)

```
@startuml
autonumber 1.1
A -> B : one
autonumber stop
autonumber resume 5 "<u>0"
A -> B : two
A -> B : three
@enduml
```
`utxt`, exit 0: `1.1 one`, `1.2 two`, `1.7 three`. `svg`: `'1.1' {b}`, `'1.2' {b}`, `'1.7' {b}`.

### T14. Leading zeros, a zero step, `inc` while stopped, a restart resets the step (f01)

```
@startuml
autonumber 01.02
A -> B : one
autonumber 4 0
A -> B : two
A -> B : three
autonumber 1 2
A -> B : four
autonumber stop
autonumber inc
A -> B : off
autonumber resume
A -> B : five
autonumber
A -> B : six
A -> B : seven
@enduml
```
`utxt`, exit 0: `1.2 one`, `𝟒 two`, `𝟒 three`, `𝟏 four`, `off`, `𝟒 five`, `𝟏 six`, `𝟐 seven`.
(`four` took 1 and left 3; `inc` made it 4 while stopped.)

### T15. `010` and `0` (e13)

```
@startuml
autonumber 010
A -> B : one
autonumber 0
A -> B : two
@enduml
```
`utxt`, exit 0: `𝟏𝟎 one`, `𝟎 two`.

### T16. A `return` takes a number (t10)

```
@startuml
autonumber
A -> B : call
return done
A -> B : again
B --> A : reply
@enduml
```
`utxt`, exit 0: `𝟏 call`, `𝟐 done` (dotted, right to left), `𝟑 again`, `𝟒 reply`.

### T17. A bare `return`, and a return from a self-message (f09)

```
@startuml
autonumber
A -> B : one
return
A -> A : self
return back
@enduml
```
`utxt`, exit 0: `𝟏 one`, `𝟐` (alone), `𝟑 self`, `𝟒 back`.

### T18. Exo arrows take numbers (t13)

```
@startuml
autonumber
[-> A : in
A ->] : out
A -> B : plain
@enduml
```
`utxt`, exit 0: `𝟏 in`, `𝟐 out`, `𝟑 plain`.

### T19. Groups, a note, a divider, a delay and a space (t11)

```
@startuml
autonumber
A -> A : self one
A -> B : one
alt yes
  A -> B : in alt
else no
  B -> A : in else
end
loop
  A -> B : in loop
end
note over A : a note
== div ==
...
|||
A -> B : after
@enduml
```
`utxt`, exit 0: `𝟏 self one`, `𝟐 one`, `𝟑 in alt`, `𝟒 in else`, `𝟓 in loop`, `𝟔 after`.

### T20. `par`, nested groups, `ref over` (f07)

```
@startuml
autonumber
A -> B : one
par
A -> B : p1
else
B -> A : p2
end
group g
opt o
A -> B : nested
end
end
ref over A : r
A -> B : after
@enduml
```
`utxt`, exit 0: `𝟏 one`, `𝟐 p1`, `𝟑 p2`, `𝟒 nested`, `𝟓 after`.

### T21. Activation, creation and destruction (f04)

```
@startuml
autonumber
A -> B : one
activate B
B -> C : two
deactivate B
A -> B ++ : three
B --> A -- : four
create D
A -> D : five
destroy D
A -> B : six
@enduml
```
`utxt`, exit 0: `𝟏 one`, `𝟐 two`, `𝟑 three`, `𝟒 four`, `𝟓 five`, `𝟔 six`.

### T22. `newpage` does not reset (t12)

```
@startuml
autonumber
A -> B : one
A -> B : two
newpage
A -> B : three
newpage second
A -> B : four
@enduml
```
`utxt`, exit 0 (all pages, separated by `══╪══` rules): `𝟏 one`, `𝟐 two`, `𝟑 three`, `𝟒 four`.
`svg` prints the first page only: `'1' {b}`, `'2' {b}`.

### T23. teoz numbers the same (e26)

```
@startuml
!pragma teoz true
autonumber 10 10 "<b>[00]"
A -> B : one
return r
A -> A : self
alt x
B -> A : in
end
autonumber stop
A -> B : off
autonumber resume
A -> B : on
@enduml
```
`utxt`, exit 0: `[10] one`, `[20] r`, `[30] self`, `[40] in`, `off`, `[50] on`.

### T24. The format table, drawn (t20)

The source is 35 pairs `autonumber N "P"` / `A -> B : pK`, one per
entry of the `pats` array below, in that order; N = 5 except `#,##0`,
which gets 1234. Generated by:

```
pats=( '0' '00' '000' '#' '##' '#0' '[000]' '(0)' '<b>0</b>' '<b>[000]' '<u>0' '<i>0' '<s>0' \
       '<font color=red>0' '<color:red>0' 'Msg 0:' '0 End' '#,##0' '0.00' '0%' "'#'0" '0;(0)' '0E0' \
       '0.' '<size:20>0' '<back:yellow>0' '**0**' '0-' 'A0' '<b>000</b>' 'Step ' "''0" \
       '<font color=blue>0</font>' '__0__' '//0//' )
{ echo '@startuml'; i=0; for p in "${pats[@]}"; do i=$((i+1)); n=5; [ "$p" = '#,##0' ] && n=1234
  echo "autonumber $n \"$p\""; echo "A -> B : p$i"; done; echo '@enduml'; } > t20.puml
```
`svg`, exit 0, the number node of each pair, in order:
```
'5'  '05'  '005'  '5'  '5'  '5'  '[005]'  '(5)'  '5'{b}  '[005]'{b}  '5'{underline}  '5'{i}
'5'{line-through}  '5'{fill=#FF0000}  '5'{fill=#FF0000}  'Msg 5:'  '5 End'  '1,234'  '5.00'
'500%'  '1.' '5'  '5'  '5E0'  '5.'  ' '  '5'  '5'{b}  '5-'  'A5'  '005'{b}  'Step 5'  ''5'
'5'{fill=#0000FF}  '5'{underline}  '5'{i}
```

### T25. The same patterns through the oracle's JVM `DecimalFormat` (DF.java)

Not the oracle binary: the JVM its wrapper runs
(`/nix/store/i4y48fdcc99kzw28f9mm4102ji1kx9mx-openjdk-21.0.12+2/bin/java DF.java`),
calling `new DecimalFormat(line).format(n)` exactly as
`CommandAutonumber.java:127` and `DottedNumber.java:108` do, n = 5
(1234 for `#,##0`). It separates what DecimalFormat produced from what
creole then drew. Output, `[pattern] -> [result]`:
```
[0]->[5]  [00]->[05]  [000]->[005]  [#]->[5]  [##]->[5]  [#0]->[5]  [[000]]->[[005]]  [(0)]->[(5)]
[<b>0</b>]->[<b>5</b>]  [<b>[000]]->[<b>[005]]  [<u>0]->[<u>5]  [<i>0]->[<i>5]  [<s>0]->[<s>5]
[<font color=red>0]->[<font color=red>5]  [<color:red>0]->[<color:red>5]  [Msg 0:]->[Msg 5:]
[0 End]->[5 End]  [#,##0]->[1,234]  [0.00]->[5.00]  [0%]->[500%]  ['#'0]->[#5]  [0;(0)]->[5]
[0E0]->[5E0]  [0.]->[5.]  [<size:20>0]->[<size:205>]  [<back:yellow>0]->[<back:yellow>5]
[**0**]->[**5**]  [0-]->[5-]  [A0]->[A5]  [<b>000</b>]->[<b>005</b>]  [Step ]->[Step 5]  [''0]->['5]
[<font color=blue>0</font>]->[<font color=blue>5</font>]  [__0__]->[__5__]  [//0//]->[//5//]
[<font color=#FF0000>0]->[<font color=00005FF>]  [<font color='#FF0000'>0]->[<font color=#FF0000>5]
[<size:'20'>0]->[<size:20>5]  ['<size:20>'0]->[<size:20>5]  [0<size:20>]->[05<size:2>]
[<b>0</b>.]->[<b>5.</b>]  [<b>0</b>x]->[<b>5</b>x]
[0 #] -> IllegalArgumentException: Malformed pattern "0 #"
[0.0.0] -> IllegalArgumentException: Multiple decimal separators in pattern "0.0.0"
[#0#] -> IllegalArgumentException: Malformed pattern "#0#"
[0'] -> IllegalArgumentException: Malformed pattern "0'"
```

### T26. `#` and digits inside creole, unquoted and quoted (e28, e28a, e31)

```
@startuml
autonumber 1 "<font color='#'FF0000>0"
A -> B : one
autonumber 1 "<font color=#FF0000>0"
A -> B : two
@enduml
```
`utxt`, exit 0: `one`, `two` -- no number on either. `svg`: the
crash page, `An error has occurred : net.sourceforge.plantuml.klimt.color.NoSuchColorRuntimeException`,
raised under `Display.createMessageNumber`, and the environment lines
`Language: en`, `Country: US`.

```
@startuml
autonumber 1 "<font color='#FF0000'>0"
A -> B : one
autonumber 1 "<size:'20'>0"
A -> B : two
@enduml
```
`svg`, exit 0: `'1' {fill=#FF0000} y=66.9649`, `'one' y=66.9649`, `'1' y=106.1539`, `'two' y=103.4379`.

### T27. `<size:20>0` loses the number (t21)

```
@startuml
autonumber 5 "<size:20>0"
A -> B : p25
autonumber 5 "<size:20>0</size>"
A -> B : q
@enduml
```
`utxt`, exit 0: `p25`, `q`. `svg`: each number node is `&#160;` alone.

### T28. Grouping crosses a thousand (f08)

```
@startuml
autonumber 9 "#,##0"
A -> B : one
autonumber 999 "#,##0"
A -> B : two
A -> B : three
@enduml
```
`utxt`, exit 0: `9 one`, `999 two`, `1,000 three`.

### T29. `%autonumber%` in labels (e18)

```
@startuml
A -> B : before [%autonumber%]
autonumber 1 "<u>[000]"
A -> B : one [%autonumber%]
autonumber 7
A -> B : two [%autonumber%]
autonumber stop
A -> B : three [%autonumber%]
@enduml
```
`utxt`, exit 0: `before []`, `[001] one [<u>[001]]`, `𝟕 two [7]`, `three [7]`.
`svg`: `'before []'` / `'[001]' {underline}` `'one ['` `'[001]]' {underline}` / `'7' {b}` `'two [7]'` / `'three [7]'`.

### T30. `%autonumber%` in a note (f03)

```
@startuml
autonumber 1 "<b>[00]"
A -> B : one
note right : after [%autonumber%]
A -> B : two
@enduml
```
`utxt`, exit 0: `[01] one`, the note `after [[01]]`, `[02] two`.

### T31. A multi-line label: utxt and SVG place the number differently (f02)

```
@startuml
autonumber
A -> B : line1\nline2\nline3
@enduml
```
`utxt`, exit 0: `𝟏 line1` / `line2` / `line3`.
`svg`: `'1' {b} y=84.6709`, `'line1' y=66.9649`, `'line2' y=84.6709`, `'line3' y=102.377`.

### T32. Case does not matter (e06)

```
@startuml
AUTONUMBER 3
A -> B : one
Autonumber Stop
A -> B : two
AutoNumber Resume
A -> B : three
AUTONUMBER 1.1
A -> B : four
autonumber INC a
A -> B : five
@enduml
```
`utxt`, exit 0: `𝟑 one`, `two`, `𝟒 three`, `1.1 four`, `2.1 five`.

### T33. Extra and trailing spaces (e24)

Each of lines 2, 4, 5 and 7 ends in three spaces.
```
@startuml
autonumber 3   
A -> B : one
autonumber stop   
autonumber resume "(0)"   
A -> B : two
autonumber   5   2   
A -> B : three
A -> B : four
@enduml
```
`utxt`, exit 0: `𝟑 one`, `(4) two`, `𝟓 three`, `𝟕 four`.

### T34. No space before the start value (e07)

```
@startuml
autonumber10
A -> B : one
@enduml
```
`utxt`, exit 0: `𝟏𝟎 one`.

### T35. Syntax errors

Each is `@startuml`, the line(s) shown, `A -> B : one`, `@enduml`
(probes e08, e09, e11, e12, e15, e16, e19, e21, e22, e23). Every one
exits 200 with `Syntax Error?` in the `ERROR` block on stderr; the
number in that block counts `@startuml` as line 0. stdout carries the
same report as `[From string (line N) ]`, N 1-based in the file (a: 2,
b: 2, d: 4, f: 2, i: 3). The line a feature's "syntax error on line"
names is the `ERROR` position plus one (09's S3, adopted as README's
definition on 2026-10-04); every source here is framed, so that is
the banner's N too.

| | source line(s) | exit | `ERROR` block |
|---|---|---|---|
| a | `autonumber"0"` | 200 | `1` / `Syntax Error?` |
| b | `autonumber 1 1 1` | 200 | `1` / `Syntax Error?` |
| c | `autonumber stop now` | 200 | `1` / `Syntax Error?` |
| d | `autonumber` `autonumber stop` `autonumber resume5` | 200 | `3` / `Syntax Error?` |
| e | `autonumber 1a` | 200 | `1` / `Syntax Error?` |
| f | `autonumber 1.` | 200 | `1` / `Syntax Error?` |
| g | `autonumber 1 '0'` | 200 | `1` / `Syntax Error?` |
| h | `autonumber 1 ""` | 200 | `1` / `Syntax Error?` |
| i | `autonumber 1.1` `autonumber inc AB` | 200 | `2` / `Syntax Error?` |
| j | `autonumber 1.1` `autonumber inc 1` | 200 | `2` / `Syntax Error?` |

### T36. Invalid patterns are refused by name (e01, e30, e02)

```
@startuml
autonumber 1 "0.0.0"
A -> B : one
@enduml
```
exit 200; `ERROR` / `1` / `Error in pattern : 0.0.0 (Assumed diagram type: sequence)`.

(b) The same with `autonumber 1 "0 #"`: exit 200; `Error in pattern : 0 #`.

(c)
```
@startuml
autonumber
A -> B : one
autonumber stop
autonumber resume "0 #"
A -> B : two
@enduml
```
exit 200; `ERROR` / `4` / `Error in pattern : 0 # (Assumed diagram type: sequence)`.

### T37. `resume` before any start crashes at the next message (e03, e25)

```
@startuml
autonumber resume
A -> B : one
@enduml
```
exit 200; `ERROR` / `2` / `... java.lang.NullPointerException: Cannot invoke "net.sourceforge.plantuml.sequencediagram.DottedNumber.format(java.text.DecimalFormat)" because "this.current" is null`,
trace top `AutoNumber.getNextMessageNumber(AutoNumber.java:86)`.

```
@startuml
autonumber stop
A -> B : one
autonumber resume 2
A -> B : two
@enduml
```
exit 200; `ERROR` / `4` / the same `NullPointerException`, at
`A -> B : two`. (A `stop` before any start is harmless: `one` is read,
unnumbered; the crash is at the first message after the `resume`.)

### T38. `inc` before any start crashes at the `inc` (e04)

```
@startuml
autonumber inc
A -> B : one
@enduml
```
exit 200; `ERROR` / `1` / `... NullPointerException: Cannot invoke "...DottedNumber.incrementIntermediate()" because "this.current" is null`,
trace top `AutoNumber.incrementIntermediate(AutoNumber.java:75)`.

### T39. `inc` past the last component crashes (e05)

```
@startuml
autonumber 1.1
A -> B : one
autonumber inc C
A -> B : two
@enduml
```
exit 200; `ERROR` / `3` / `... java.lang.IndexOutOfBoundsException: Index 2 out of bounds for length 2`,
trace through `DottedNumber.incrementIntermediate(DottedNumber.java:99)`.

### T40. `autonumber -1` is not an autonumber line: the diagram stops being a sequence diagram (e10, e10b)

```
@startuml
autonumber -1
A -> B : one
@enduml
```
`utxt`, exit 0: four boxes in one row, `autonumber`, `1`, `A`, `B`,
each drawn with a compartment line (`├──┤`), joined by `--` -- not
participants with lifelines, and no message row. The same happens with
`autonumber -1` alone (e10b: boxes `autonumber`, `1`). Which diagram
type took it is area 01's to name.

### T41. How utxt prints a bold number (u02)

```
@startuml
autonumber 1 "<b>0</b>."
A -> B : y
@enduml
```
(u02.) `utxt`, exit 0: `1. y` -- plain digits. `svg`: `'1.' {b}`, `'y'`.
The pattern formats to `<b>1.</b>` (T25: `[<b>0</b>.]->[<b>5.</b>]`), which
is not `<b>digits</b>`, so utxt does not embolden it. Compare T1
(`<b>1</b>` -> `𝟏`).

### T42. Every arrow shape is numbered (g03)

```
@startuml
autonumber
A -> B : one
A <-> B : both
A ->x B : lost
A -\ B : half
@enduml
```
`utxt`, exit 0: `𝟏 one`, `𝟐 both`, `𝟑 lost`, `𝟒 half`.

### T43. A teoz `&` pair takes two numbers; a multicast takes one (g01, g02)

```
@startuml
!pragma teoz true
autonumber
A -> B : one
& A -> C : two
A -> B : three
@enduml
```
`utxt`, exit 0: `𝟏 one`, `𝟐 two`, `𝟑 three`.

```
@startuml
autonumber
A -> B & C : multi
A -> B : after
@enduml
```
`utxt`, exit 0: `𝟏 multi`, `𝟐 after`. `svg`: `'1' {b}`, `'2' {b}`.

### T44. The grouping and decimal separators follow the JVM locale (h01)

```
@startuml
autonumber 1234 "#,##0.00"
A -> B : one
@enduml
```
`utxt`, exit 0: `1,234.00 one`. The same file with
`JAVA_TOOL_OPTIONS='-Duser.language=de -Duser.country=DE'`: exit 0,
`1.234,00 one`.

### T45. A restart resets the format (f11)

```
@startuml
autonumber 1 "(0)"
A -> B : one
autonumber
A -> B : two
@enduml
```
`utxt`, exit 0: `(1) one`, `𝟏 two`.

### T46. The number wraps past 2147483647; a negative one takes the negative subpattern (p13)

Recorded 2026-10-04 by lane-puml-fold06 for the numbering fold (plan
193, slice 4), under the binary named at the top, by
`PLANTUML=/nix/store/rlkpajyz8b8756n2a24s4rk1j5xbp6sb-plantuml-1.2026.3/bin/plantuml`.
(a) is the fixer lane's probe p13, which until now was a note under
*What the numbering fold will need* with no transcript.

(a)
```
@startuml
autonumber 2147483647
A -> B : one
A -> B : two
@enduml
```
`utxt`, exit 0: `𝟐𝟏𝟒𝟕𝟒𝟖𝟑𝟔𝟒𝟕 one`, `-𝟐𝟏𝟒𝟕𝟒𝟖𝟑𝟔𝟒𝟖 two`.
`svg`: `'2147483647' {b}` `'one'` / `'-'` `'2147483648' {b}` `'two'` --
the `-` is outside the bold: `<b>0</b>` formats -2147483648 to
`-<b>2147483648</b>`, the minus before the prefix.

(b) The same with `autonumber 2147483647 "0;(0)"`:
`utxt`, exit 0: `2147483647 one`, `(2147483648) two`.
`svg`: `'2147483647'` `'one'` / `'(2147483648)'` `'two'`. The negative
subpattern, unused by every non-negative value (T24), is reached
through the wrap. burl-ff (support seat) measured (b) first, under
`!pragma teoz true`, with the same texts.

### T47. Which creole a number's tags and marks draw as (cre1-cre18)

Recorded 2026-10-04 as T46, from burl-ff's 18 patterns: each is
`autonumber 7 "P"` / `A -> B : MSG`, `svg`, exit 0 for all 18. The
number's `<text>` node(s), joined, entities unescaped:

| P | drawn |
|---|---|
| `--0--` | `7` |
| `~~0~~` | `7` |
| `~[0]` | `[7]` |
| `[0]~` | `[7]~` |
| `<0>` | `<7>` |
| `<x>0` | `<x>7` |
| `0<x>` | `7<x>` |
| `<<0>>` | `«7»` |
| `[[0]]` | `7` |
| `0 ~ x` | `7 ~ x` |
| `\\0` | `\\7` |
| `<u>0</u>` | `7` |
| `<i>0</i>` | `7` |
| `<s>0</s>` | `7` |
| `<color:red>0</color>` | `7` |
| `<back:yellow>0</back>` | `7` |
| `x&y 0` | `x&y 7` |
| `<&star>0` | `7` (and the icon) |

So a tag the creole does not know is drawn literally, `<<`/`>>` are
guillemets, and `--`, `~~`, `[[...]]` and `~` are marks that draw no
characters of their own. burl's visible text (the fold, `Number#text`)
drops only the tags measured here and in T24, T26 and T27, and refuses
every other mark and tag by name rather than guess.

### T48. The rest of the creole a number can carry, and where `~` escapes (cre2, cre3)

Recorded 2026-10-04 by lane-puml-fold06, as T47 (`autonumber 7 "P"` /
`A -> B : MSG`, `svg`, the number's text node, entities unescaped).
What to probe was read off the creole parser at `87fe16c0`: the
doubled marks `** // __ ~~ --` (`klimt/font/FontStyle.java:207-222`),
the tags (`klimt/creole/command/Splitter.java:50-80`, `FontStyle`'s
activation patterns), `[[` links (`Splitter.linkPattern`), `""`
monospace (`CommandCreoleMonospaced.java:57`), and the line-level
shapes (`klimt/creole/legacy/CreoleStripeSimpleParser.java:69-76`).
`""` cannot reach a number: the format is delimited by quotes and
holds none (*Grammar*). There is no `^^` or `,,` command at that
commit, and the probes agree. Characters DecimalFormat claims are
quoted (`'..'`, `',,'`, `'%'`).

| P | exit | drawn | |
|---|---|---|---|
| `~a0` | 0 | `~a7` | `~` before a letter is literal |
| `~10` | 0 | `~17` | before a digit |
| `~0` | 0 | `~7` | |
| `x~y0` | 0 | `x~y7` | |
| `~~0` | 0 | `~~7` | an unclosed `~~` is literal |
| `0~~` | 0 | `7~~` | |
| `~**0**` | 0 | `**7**` | `~` escapes a creole mark |
| `~<b>0` | 0 | `<b>7` | and a tag |
| `'^^'0'^^'` | 0 | `^^7^^` | not creole |
| `',,'0',,'` | 0 | `,,7,,` | not creole |
| `'%'0` | 0 | `%7` | |
| `=0` | 0 | `7` | line-level: heading |
| `==0==` | 0 | `7` | section title |
| `*0` | 0 | `7` | list |
| `* 0` | 0 | `7` | list |
| `\|0\|` | 0 | `7` | table row |
| `'..'0'..'` | 0 | `7` | dotted line |
| `0 = x` | 0 | `7 = x` | only at the start |
| `0*` | 0 | `7*` | |
| `x*y0` | 0 | `x*y7` | |
| `x\|y0` | 0 | `x\|y7` | |
| `'&#65;'0` | 0 | `A7` | a decimal entity is decoded |
| `'&#x41;'0` | 0 | `&#x41;7` | a hex one is not |
| `x&lt;0` | 200 | -- | `;` unquoted: `Error in pattern` |
| `a\nb0` | 0 | `a\nb7` | |
| `\t0` | 0 | `7` | |
| `\x0` | 0 | `\x7` | |
| `<0` | 0 | `<7` | a lone `<` is literal |
| `0<` | 0 | `7<` | |
| `>0` | 0 | `>7` | |
| `0>>` | 0 | `7>>` | |
| `[[0` | 0 | `[[7` | an unclosed `[[` is literal |
| `<b>[0]` | 0 | `[7]` | |

With T47's `~[0]` (`[7]`), `[0]~` (`[7]~`) and `0 ~ x` (`7 ~ x`): a
single `~` is literal before a letter, a digit, a space or the end, and
escapes whatever else follows it. `Number#text` keeps exactly the shapes
drawn as their characters here and refuses by name every shape that is
not, and every `<...>` it does not list.

### T49. A closing tag with nothing to close is drawn (cre4)

Found by burl-ff (support seat) on 2026-10-04 and re-run here, as T47:
`autonumber 7 "P"` / `A -> B : MSG`, `svg`, exit 0 for all 18, the
number's text node(s) joined with `|` where the oracle split them,
entities unescaped. burl-ff's 54 further probes (a line mark after a
tag is literal, `<b>=0` is `=7`; tags around `~` match T48; a
whitespace-only run is drawn as an x offset, not a text node) found
nothing else.

| P | drawn |
|---|---|
| `</b>0` | `</b>7` |
| `0</b>` | `7</b>` |
| `<b>0</b></b>` | `7` \| `</b>` |
| `<b>0</b>x</b>` | `7` \| `x</b>` |
| `<u>0</u></u>` | `7` \| `</u>` |
| `</color>0` | `</color>7` |
| `</font>0` | `</font>7` |
| `0<b></b>` | `7` \| `</b>` |
| `<b></b>0` | `</b>7` |
| `<u></u>0` | `</u>7` |
| `<i></i>0` | `</i>7` |
| `<s></s>0` | `</s>7` |
| `<back:red></back>0` | `</back>7` |
| `<color:red></color>0` | `7` |
| `<size:12></size>0` | `7` |
| `<b><b>0` | `7` |
| `<b><u>0</u></b>` | `7` |
| `<b>x</b>0` | `x` \| `7` |

A closer is styling only when it closes an open tag of its name with
something drawn inside; otherwise the oracle draws it, except an empty
`color` or `size` pair, which it drops. `Number#text` strips the plain
case and refuses every other closer by name, the `color`/`size`
exception included.

## Where burl differs

`CONFORMANCE.md`'s Autonumber table, verbatim first, then this area's
rows. The *burl before* column was read by running `PlantUML.parse` from
`src/plantuml.cr` (copied to the scratchpad, unchanged) over each probe,
before area 06's fixer lane; the *status* column says what became of
each. **None of the rows is a deliberate departure**: each was a place
the parser was behind the oracle. A fixed row's scenario now asserts the
oracle's answer and is tagged `@parser`; the rows that are the
renderer's or another area's say so.

| The rule | This shard | Asserted by |
|---|---|---|
| `autonumber` numbers every following message | `Autonumber::Action::Start` | `reads a bare autonumber, a start, and a start with an increment` |
| `autonumber N` starts at N; `autonumber N M` steps by M | Both read | `reads a bare autonumber, a start, and a start with an increment` |
| `autonumber stop` and `autonumber resume` | Both read | `reads autonumber stop and resume` |
| A quoted format string styles the number | Kept verbatim, and refused if it is not a pattern `java.text.DecimalFormat` compiles (06 D9); what the `<b>` and `[000]` mini-language draws is not computed | `keeps an autonumber format string verbatim rather than interpreting it` |
| `autonumber resume M` changes the increment on resume | Read: `Autonumber::Action::Resume` with `increment` = M (06 D1), and applied by the numbering fold (`PlantUML::AutonumberFold`, plan 193 slice 4): the value is kept, the step becomes M | `features/06-autonumber.feature: autonumber resume M keeps the value and changes the step to M`, `features/06-autonumber.feature: autonumber resume M "F" replaces both the step and the format` |
| The number a given message actually gets | `PlantUML::AutonumberFold.fold` (`src/plantuml/folds/autonumber.cr`, plan 193 slice 4): start, stop, resume, inc, the 32-bit wrap, a dotted number in bold whatever its format; a plain one formatted by a `DecimalFormat` subset, the rest refused by name; also asserted by the `@renderer` scenarios of `06-autonumber.feature` | `numbers each message and return by folding the autonumber commands over the element stream` |

| # | oracle | burl before area 06's fixer lane | transcript | status |
|---|---|---|---|---|
| D1 | `autonumber resume 3` resumes, stepping by 3 from the current value | **Misread**, not merely unread: `Start` with `start = 3` -- a restart at 3. `CONFORMANCE.md`'s "Not read" understates it | T6 | FIXED (b5c8109e): `Resume`, `increment` = M |
| D2 | `autonumber resume "F"` resumes with format F | `Start`, `format = F`, no start: a restart at 1 | T7 | FIXED (b5c8109e): `Resume`, `format` = F |
| D3 | `autonumber resume M "F"` | `Start`, `start = M`, `format = F` | T7 | FIXED (b5c8109e): `Resume`, both |
| D4 | `autonumber inc [X]` bumps a component | `Start` with no fields: a restart at 1. No action exists for it | T8-T10 | FIXED (b5c8109e): `Action::Inc`, `component` = the letter as a 0-based index, nil without one |
| D5 | A dotted `START` (`1.1.1`, `1-2`, `1/2/3`) is one start value | The digits are scanned as start and increment: `1.1.1` is start 1 step 1, `1-2` is start 1 step 2, the third component is dropped | T8, T11 | FIXED (b5c8109e): `components` and `separators`, leading zeros dropped; `start` is nil for a dotted number, `start_number` prints it back |
| D6 | `autonumber10` starts at 10 | `Unsupported` (`autonumber\b` needs a word boundary) | T34 | FIXED (b5c8109e): the dispatch also takes a line the start grammar matches whole |
| D7 | Ten malformed lines are syntax errors, exit 200 | All read as `Start` from whatever digits and first `"..."` they contain: `autonumber 1 1 1` is start 1 step 1, `autonumber resume5` is start 5, `autonumber 1 '0'` is start 1 step 0, `autonumber 1 ""` has format `""`, `autonumber stop now` is a bare start | T35 | FIXED (b5c8109e): each is `Unsupported`, `OutOfScope` (area 09 R2: the oracle rejects it), named `autonumber`, `autonumber stop`, `autonumber resume` or `autonumber inc`; so is `autonumber abc` (area 09 T81) |
| D8 | `“` and `”` quote a format | Only `"` does; `autonumber 1 “[0]”` is start 1 step 0, no format; `autonumber "<b>x0”` is start 0 | T4 | FIXED (b5c8109e): all four quote characters of `%g`, unmatched pairs included |
| D9 | An invalid DecimalFormat pattern refuses the diagram, `Error in pattern` | Kept verbatim; the diagram is renderable | T36 | FIXED (03a9c755): the whole of `DecimalFormat.applyPattern`'s checking, not a subset -- see *The format mini-language*; refused as `Unsupported`, detail `Error in pattern : F -- <the JDK's message>` |

| D10 | `resume` or `inc` before any start crashes the oracle | Read (`Resume`, or `Start` for `inc`); a renderer must choose what to do. Refusing by name is the rule #339 suggests | T37, T38 | FIXED (b5c8109e): refused by name, `OutOfScope`. `inc` at its own line (it crashes there); a `resume` only when a numbered message follows it while it is running, since that is where the oracle crashes and a `resume` nothing follows is harmless. `inc` with a letter past the latest start's last component (T39) is refused the same way |
| D11 | `autonumber -1` reclassifies the whole diagram | `Start` with `start = 1` | T40 | FIXED (b5c8109e): `Unsupported` `autonumber`, `OutOfScope`, detail naming the reclassification |
| D12 | `%autonumber%` in a label or a note is replaced | The label is kept verbatim; the renderer must substitute | T29, T30 | RENDERER'S: the substitution needs the fold's `last`; the parser keeps the label verbatim, as it should |
| D13 | `newpage` carries the numbering across pages | `newpage` is `Unsupported` (area 01/05), so such a diagram is not renderable at all | T22 | FIXED 2026-10-04 (lane-puml-06b, on Paul's ruling "Read it now"): `newpage` is a `Newpage` element, the diagram is renderable, and the fold numbers across it with nothing new -- it walks every element in order. "A numbered diagram with newpage is renderable" (`@parser`) and "The numbering carries across newpage" (`@renderer`) assert it |
| D14 | A `return` is numbered | It is a `Return` element, not a `Message`: the fold must count it, and a message index does not reach it | T16 | RENDERER'S: the fold counts `Return` elements as messages; nothing in the parser is missing |
| D15 | The locale sets `,` and `.` in the output | No locale; a renderer should fix en-US, the oracle's measured default, rather than follow the host | T44 | RENDERER'S: the formatter fixes en-US |
| N3 (area 09) | `autonumber 1 99999999999` stops with `NumberFormatException`, exit 200 (09 T84); so does any `START` component, `STEP` or `resume` increment past 2147483647 | `PlantUML.parse` raised `ArgumentError: Invalid Int32` | 09 T84 | FIXED (b5c8109e): `Unsupported` naming the command, `OutOfScope`; the parse is total |
| D16 | `autonumber -> B : x` is a message from a participant named `autonumber` (probe `scratchpad/fix/06/p16`, exit 0, `x` drawn) | `Unsupported` `autonumber`: the dispatch took any line starting with the word. Found by the fixer lane, not in the original table | p16 | FIXED (b5c8109e): a line no autonumber grammar accepts and `MESSAGE` does is left to the message branch; a signed start (`autonumber -1`) is still refused, as T40 |

### What the numbering fold will need (slice 4)

Recorded by area 06's fixer lane for the lane that writes the fold; the
fold itself is not the parser's. Everything below is either in the
elements now or named as missing.

- **Input.** `Diagram#elements` in order. A message is every `Message`
  (exo arrows, each half of a teoz `&` pair, and a multicast, which is
  one element) and every `Return`; nothing else consumes a number.
  `newpage` does not reset, but is `Unsupported` today (D13).
  *2026-10-04:* `newpage` is read now, and does not reset (D13).
- **State**, as *The state* above: `running`, `current` (a copy of the
  latest start's `components` and `separators`; `[1]` and `[]` for a
  bare `autonumber`), `increment`, `format`, `last`.
- **Start** replaces all four: `increment || 1`, `format || "<b>0</b>"`.
  **Resume** sets `running` and replaces `increment` and `format` only
  when they are non-nil. **Stop** clears `running`. **Inc** bumps
  component `component || (n == 1 ? 0 : n - 2)`, sets every later one to
  1, and does so whether or not `running`.
- **No crash is left for it to meet.** The parser refuses `inc` before
  any start, `inc` past the last component, and a `resume` before any
  start that a numbered message follows (D10, T37-T39), so whenever the
  fold numbers a message `current` is set, and every `component` it is
  handed is in range.
- **Arithmetic is 32-bit and wraps.** Measured (probe
  `scratchpad/fix/06/p13`): `autonumber 2147483647` numbers two
  messages `2147483647` and `-2147483648`. Use wrapping `Int32`
  addition (`&+`), not a raise.
- **Rendering the number.** A dotted `current` is `"<b>" + digits and
  separators + "</b>"` and ignores `format`. A plain one is
  `DecimalFormat(format).format(value)` under en-US (D15). The parser
  has only *validated* the pattern (`PlantUML::DecimalPattern.error`,
  D9); the formatter -- padding, grouping, `%`, `‰`, `E`, quoting,
  digits that rejoin the number part after a literal (T25) -- is still
  to write, and the format table above is its test list.
  *2026-10-04, lane-puml-fold06:* written, as a subset; see *What the
  parser checks* above for what it formats and what it refuses.
- **`%autonumber%`** (D12) is `last` with only `<b>` and `</b>` removed,
  substituted in `Message` labels and notes, not in `Return` labels.

## Open questions

- **Re-run under 1.2026.8.** Every transcript here is 1.2026.3;
  `CONFORMANCE.md`'s oracle is 1.2026.8. Settled by re-running the
  probe directory under that binary and diffing the outputs.
- **How much of DecimalFormat should burl implement?** Half settled:
  the parser *checks* a pattern with the whole of the JDK's rules
  (`PlantUML::DecimalPattern.error`, D9; no pattern the oracle compiles
  is refused, none it refuses is kept, over 65765 patterns run through
  the oracle's JVM). What remains open is the *formatter*. The oracle
  accepts all of it (`%`, `‰`, `¤`, `E`, `;`, quoting) and the pitfalls
  in T26/T27 are DecimalFormat's, not creole's. A subset -- `0`, `#`,
  `,`, quoting, literal prefix and suffix -- with the rest refused by
  name would cover every pattern in PlantUML's own documentation;
  settled by a decision (an ADR), not a measurement.
  *Settled 2026-10-04 by Paul, through question prompts: "Subset,
  refuse the rest", then "Grouping and fraction". See *What the parser
  checks* for what the formatter takes and how it was measured.*
- **What burl does where the oracle crashes** (D10, T37-T39). Settled
  for the parser: each is refused by name, `OutOfScope`, as the fixer
  lane's brief ruled ("the oracle crashes, burl refuses by name").
- **`%autonumber%` in a return label and an exo-arrow label.** Read off
  source as not substituted (only `CommandArrow` and the note factories
  call `manageVariable`); not run. Settled by one probe each.
- **Skinparams and styles that restyle the number** (a
  `sequenceMessageNumber`-like key, or a `<style>` selector). None was
  looked for. Settled by grepping `skin/` and `style/` for the number's
  font and one probe per key found.
- **Which utxt facts are burl's concern.** The number's vertical
  placement differs between utxt and SVG (T31); this spec takes the SVG
  as the geometry. Area 08 should confirm.
