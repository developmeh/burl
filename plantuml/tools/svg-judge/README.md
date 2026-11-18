# svg-judge: burl-ff's page judge against PlantUML 1.2026.8

The instrument behind plan 318's "0 refused→drawn-wrong, 0 right→wrong"
acceptance criteria. Each page of the oracle's SVG is compared with each
shard's page as a multiset of primitives, plus the integer canvas size.

- `svgcmp.cr <burl.svg> <oracle.svg> [--dedupe-oracle]`: prints `EQ`, or
  `DIFF root ... first: burl=... oracle=...` (both exit 0), or
  `ERR <message>` (exit 3) when it cannot give a verdict; a bad command
  line is usage on stderr, exit 2. Symmetric: both files are parsed,
  decoded and sorted the same way. `--dedupe-oracle` collapses repeated
  primitives in the **second file only**; it made false verdicts and is off
  in every recorded use. It is spelled for its side so that a symmetric
  comparison (oracle against oracle, shard against shard) cannot turn it on
  by accident. Build: `crystal build --release -o svgcmp svgcmp.cr`.
  A `<text>` is compared by its characters, place and paint, and by its
  font-weight, font-style and text-decoration. Its font-size, font-family
  and textLength are not compared. An `<a>` is compared by its href,
  xlink:href, title, xlink:title, target, xlink:type, xlink:actuate and
  xlink:show, and so is everything drawn inside it; `--dedupe-oracle`
  never collapses one. A tag's attributes are read to the first `>`
  outside quotes, since 1.2026.8 writes a `>` raw inside an attribute.
  Before 2026-11-08 svgcmp saw none of these: a missing link, underline
  or bold read EQ.
- `controls/run_controls.sh [SVGCMP]`: runs svgcmp over every pair in
  `controls/cases.tsv`, each naming the verdict it must give. The check
  `plantumlChecks.plantuml-svgcmp-controls` runs it on the flake's svgcmp.
- `oracle_frames.py --oracle-side <in.svg> <out.svg>`: undoubles
  1.2026.8's group frames **as a multiset**. 1.2026.8 draws each frame
  before the first `<g><title>` and again after the lifelines; a
  `fill="none"` rect with as many copies before that point as after it
  loses its early copies, so two genuinely identical frames still count
  two, and a rect drawn on one side only keeps every copy. **One-sided**: it is run on the oracle's
  svg only, before `svgcmp`. Running it on one side of an oracle-against-
  oracle or shard-against-shard comparison would make that comparison
  asymmetric, so, like `--dedupe-oracle`, it takes a flag naming its side
  and refuses (usage, exit 2) without it.
- `judge.sh LIST OUTDIR OLD NEW`: the per-page verdicts for two shard
  binaries over a list of sources (its header says how). A relative OUTDIR
  or binary path is made absolute (the jar reads `-o` against each
  source's directory, so a relative one once read O-REF on every source),
  and a source with no oracle page, or whose oracle batch exited with
  neither 0 nor 200, is `ERR` and fails the run (exit 1). So does every
  other `ERR` page (a shard crash, an svgcmp or `oracle_frames.py` failure,
  an empty oracle page), and a list it read fewer sources from than it has
  lines (a last line with no newline is read). `judge-selftest.sh` runs
  each guard with a stand-in JVM.
- `just box-judge SRC OLD NEW [LIST]`: `judge.sh` as a nix derivation
  (`plantumlJudge` in `plantuml/flake-module.nix`), so it runs on the build
  box when that is up, and here otherwise. OLD and NEW are commits, or
  checkouts at their HEAD; the jar, the lock's JRE, the oracle's fonts and
  `svgcmp` are the flake's. Each verdict names its source relative to SRC.
  On support's `cc/` and `lc/` sets its verdicts were byte-identical to
  `judge.sh` run here from inside SRC with the same list (2026-11-07: 42,
  44 and 42 pages, the last with 5 `DIFF`). `plantumlChecks.plantuml-judge`
  runs it on `selfcheck/`, where a stand-in NEW shard draws one name wrong,
  and wants `EQ EQ` and `EQ DIFF`.
- `control.sh LIST BASE LANE OUT`: the base-against-lane control a lane runs
  before `judge.sh`: for each source, whether the two binaries both draw it
  the same (`SAME0`), both refuse it alike (`SAME200`), draw it differently
  (`SVGDIFF`), refuse it under another name (`RENAMED`), or one draws and
  the other refuses (`MOVED`). A missing or empty source, a binary that
  exits with neither 0 nor 200, one that exits 0 with no SVG document (an
  `<svg` root, the file ending `</svg>`), or one that exits 200 naming no
  refusal (or only a blank), is `ERR` and fails the run (exit 1): it is never counted as
  agreement. So is a run with fewer verdicts than the list has sources (a
  last line with no newline is read). `control-selftest.sh` runs each arm
  with stand-in binaries.
  `just box-control OLD NEW LIST` runs it on the build box, in 8 chunks
  at once, tallied whole by `control.sh --tally LIST OUT`. Its verdicts
  name sources by the same absolute paths LIST does, so they are byte
  for byte a laptop run's; on 613 pop01 sources (78edcdb0 against
  cc5a930f, one missing) the two OUTs, tallies and exits were identical
  (2026-11-18, plan 281 BOXCONTROL). `plantumlChecks.plantuml-box-control`
  holds that on stand-in shards.

## What svgcmp compares

Primitives are `rect line polygon polyline path ellipse circle text`. Each
is a pair: a **key**, compared exactly, and a list of **numbers**, compared
one by one within 0.002 (symmetric). The key is

    <kind> <attrs> f=<fill> s=<stroke> sw=<#|-> da=<dasharray> cmd=<letters> <text>

- `attrs`: which of `x y width height x1 y1 x2 y2 cx cy r rx ry points d`
  the element has, comma-joined; their numbers, in that order, are the
  numbers.
- `fill`, `stroke`: from `style="..."` if it sets them (CSS wins), else the
  `fill=`/`stroke=` attribute. Lower-cased, spaces dropped, `#abc`
  expanded to `#aabbcc`. Absent is `-`, distinct from `none`. Named
  colours are not mapped to hex (`red` is not `#ff0000`).
- `sw`: `#` if a stroke-width is set (same precedence), `-` if not. The
  width itself is **numeric**: appended as the last number, so it is
  compared within the tolerance like a coordinate.
- `da`: stroke-dasharray's numbers as floats, comma-joined (`5 5`,
  `5,5` and `5.0,5.0` are the same); absent is `-`.
- When the resolved stroke is `none`, nothing is stroked, so neither its
  width nor its dash is compared: `sw=-`, `da=-`. The shard writes
  `stroke:none;stroke-width:1` on an invisible rect where 1.2026.8
  writes no width (burl-ff, SequenceMessagePadding's sm0, 2026-10-15).
  A visible stroke still compares both.
- `cmd`: a path's command letters in order (`M0,0 L10,10` is `ML`); `-`
  for every other kind. The path's numbers are compared as before.
- `text`: a `<text>`'s content, decoded: numeric entities by code point
  (so `&#133;` is NEL) and the five named ones.

Not compared: paint inherited from a parent `<g>` (PlantUML puts it on
each element), opacity, fonts other than through `textLength`/position,
and any element not listed above other than the refused ones below.

**Refused, not ignored**: if either file contains an `<image>` or any
element with a `transform=` attribute, `svgcmp` prints
`ERR unsupported: <what> in <file>` and exits 3 — it cannot see what those
change, so it does not pretend to. Every other failure (an unreadable
file, an entity that is not a character such as `&#55296;`, an unreadable
stroke-width) is also `ERR <class>: <message>`, exit 3. stdout is never
empty when svgcmp gets past its argument check.

## judge.sh's verdicts

`OUTDIR/verdicts` is `path page old new`, one line per page:

| verdict | meaning |
|---|---|
| `EQ`, `DIFF` | svgcmp's verdict for that shard's page against the oracle's (after `oracle_frames.py`) |
| `ERR` | no verdict: svgcmp exited non-zero or printed neither EQ nor DIFF, `oracle_frames.py` failed or wrote no `.fr`, the oracle's page is empty (`ERR ERR`), the shard's exit status was not recorded, or the source could not be copied (`path - ERR ERR`). Any `ERR` fails the run (exit 1) |
| `REF` | that shard refused the source as the shard refuses: exit 200 with its refusal picture written as the page. Any other non-zero exit (126 or 127 for a shard that cannot run or is missing, a crash, a 200 with no picture) is `ERR` |
| `NOPAGE` | the oracle drew this page, past the first, and the shard did not. A shard that exits 0 without its first page is `ERR` there |
| `EXTRA` | the shard drew this page, the oracle did not |
| `-` | on an `EXTRA` line, the other shard did not draw that page either (it agrees with the oracle) |

`REF` takes precedence over `NOPAGE`/`EXTRA`, as before. The oracle writes
a page for every source, its error picture included, so a source with no
oracle page, or from a batch that exited with neither 0 nor 200, is
`path - ERR ERR` and fails the run (exit 1); until 2026-10-16 it read
`O-REF`. Pages beyond the oracle's last page get `EXTRA` lines after the
source's other lines. `OUTDIR/oracle.rc` records each oracle JVM batch's
exit status (`batch batch.aa rc 0`) and, for each failed source,
`nopage` or `badbatch nNNNNN <path> batch <name> rc <status>`.

A source that names its diagram (`@startuml my-diagram`) is judged like any
other. The jar would write its page as `my-diagram.svg`, so the oracle is
given a copy with each name stripped (`OUTDIR/osrc`), and the shards get the
source as written. Two forms are not measured: `@startuml(id=x)` and an
uppercase `@STARTUML name`.

## Controls

`controls/run_controls.sh [SVGCMP]` runs the `svgcmp` it is given (the
argument or SVGCMP; there is no default) over every pair in
`controls/cases.tsv` and asserts the first token of
stdout and the exit status (`EQ`/`DIFF` exit 0, `ERR` exit 3, `USAGE`
exit 2 with empty stdout); it exits 1 on any mismatch. With `PYTHON` set
it also checks `oracle_frames.py`'s guard (refused without
`--oracle-side`) and its undoubling: a frame drawn before and after keeps
1; two genuine identical frames keep 2, where the older set-based
version kept 1; a frame drawn on one side only keeps every copy, and
filled rects are untouched. The cases:

- positives (`DIFF`): `A --> B` vs `A -> B` and a bare dashed line;
  `-[#red]>` vs `->`, stroke colour only, fill colour only; `fill="none"`
  vs `fill="#181818"` at the same points; absent fill vs `none`; dash
  styles swapped between two lines of identical geometry; `M0,0 L10,10`
  vs `M0,0 C10,10`; an extra `<circle>`; stroke-width 2 vs 1; a
  coordinate 0.01 apart; different text.
- `ERR`: an extra `<image>`, an extra `<g transform=...>`, `&#55296;` in
  text, a missing file.
- negatives (`EQ`): the same file twice; a coordinate 0.001 apart;
  stroke-width 1.001 vs 1; `#aBc` vs `#AABBCC`; stroke as attributes vs in
  `style`; dasharray `5 5` vs `5.0,5.0`; the same primitives reordered.
- guards: `1` as a third argument is refused; `--dedupe-oracle` still
  accepted.

The comparer as committed before this change (d17346e5) read every listed
positive except the coordinate and text cases as `EQ`, read `<image>`,
`<g transform>` as `EQ`, and crashed (exit 1, nothing on stdout) on
`&#55296;` and on a missing file.

## Where it came from

Rebuilt on 2026-10-15 by burl-3a. The originals lived in burl-ff's
scratchpad and were lost when that scratchpad was cleaned, and no copy
had been committed. They were reconstructed from burl-ff's session
transcript `63cbcff9-385d-41cb-9ba6-923cb5da5a70.jsonl`:

- `svgcmp.cr`: the creating heredoc, then every later edit in transcript
  order, replayed only where the transcript's own tool result shows it
  applied. One `perl` substitution matched nothing (the file held a raw
  U+00A0 where the pattern had an escape), and one Edit had failed in
  the original session ("String to replace not found"); neither was
  applied, and line 16, which both aimed at, was replaced wholesale by a
  later `sed` that did apply. The others (a `dec` helper, that `sed`,
  and a guard in the first-difference search) were applied. The replayed
  file matches the transcript's printouts of it.
- `oracle_frames.py`: at d17346e5, `o8frames.py`'s one heredoc,
  renamed. That was the wrong generation: on 2026-10-14 burl-ff had
  replaced it with `o8frames2.py`, the multiset undoubler that note 465's
  verdicts were read with (burl-ff's retraction, 2026-10-15). The set-based
  one collapsed every repeat, so two genuine identical frames read as
  one. Since lane-puml-arrows' Finding 1 commit this file is
  `o8frames2.py` (taken from burl-ff's tarball on plantuml.burl note 38,
  sha256 `39aade18…1dc4`) below the guard, its logic unchanged.
- Changed since: the third argument (`0`/`1`) became the named
  `--dedupe-oracle`, and `judge.sh` takes its paths from the environment.
- Hardened since (burl-3a, 2026-10-15, after burl-ff found the comparer
  blind to everything but geometry and text): the paint and path-command
  key, `<circle>`, the `ERR` verdict and exit 3, the `<image>`/`transform`
  refusal, `oracle_frames.py --oracle-side`, `judge.sh`'s exit-status
  checks, `oracle.rc` and `EXTRA` lines, and the controls.

## Calibration

Both versions were run over lane-puml-act's recorded comparison (note
465: master 74ae9602's shard against the act tip's), on the sources of
that comparison that still exist: 1,803 sources and 2,117 pages.

- **As rebuilt (d17346e5):** every page's verdict, on both sides, equals
  the one recorded on 2026-10-14 (2,117 of 2,117: EQ→EQ 1,013, REF→EQ
  1,004, DIFF→EQ 61, DIFF→REF 36, DIFF→DIFF 3). The committed `svgcmp`
  gives byte-identical output to the replayed one on all 4,026 page pairs
  of that run, and the committed `judge.sh` reproduces the recorded
  verdicts on a 200-source subset (209 of 209 pages).
- **Hardened (this version), 2026-10-15:** the same 2,117 pages, re-judged
  from the same renders with the paint and path-command key, again equal
  the record on both sides, 2,117 of 2,117: no page moved from EQ to
  DIFF, so on this population master drew no style or colour that
  geometry hid. That is a result only if the key sees style on these
  pages, so it was controlled on them: of 60 real EQ shard pages, all 60
  read DIFF with their lifelines' `stroke-dasharray` removed, and all 60
  with their heads' `fill` set to `none`. End to end, the hardened
  `judge.sh` with the real 1.2026.8 JVM reproduces 209 of 209 recorded
  pages on the 200-source subset, both JVM batches exiting 0.
- **With the multiset undoubler (o8frames2, 2026-10-15):** every oracle
  page of the same run re-undoubled and re-judged with the hardened
  `svgcmp`: 2,117 of 2,117 verdicts equal the record on both sides. The
  undoubled bytes differ from the set-based version's on 250 of the
  2,117 oracle pages (the early copies go rather than the late ones),
  with the same multiset each time: no page there holds two genuine
  identical frames.
- **Stroke width and dash ignored under `stroke:none` (2026-10-15):**
  2,117 of 2,117 again, from the same renders and the multiset
  undoubler. Controls: an invisible rect with and without a width, and
  with a dash, reads EQ (the previous binary read both DIFF); a visible
  rect stroked 1 against 2 still reads DIFF.

`controls/judge_controls.sh [SVGCMP]` runs `judge.sh` with a fake `java`
and fake shards, with no JVM: a shard that draws, one that refuses (exit
200 with its refusal picture), one that crashes, one that exits 200 with
no picture, a file without the execute bit, and a missing path. Only the
refusal may read `REF`; every broken shard must read `ERR` on every page.
The `judge.sh` before this check read all four broken shards as `REF`
(measured 2026-10-15), so a broken NEW binary would have reported "0
drawn-wrong".
