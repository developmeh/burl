# 10. Text drawing: where the PNG puts each glyph

Source: PlantUML `1.2026.8 / 149874a [2026-09-05 15:59:17 UTC]`, the
release the pictures target (plan 318, "1.2026.8 for pictures",
2026-10-11), run as `plantuml-1.2026.8.jar` (sha256 `5e1ecfa8…c462`) on
`openjdk-21.0.12+8`, the JVM `packages.plantuml-oracle` wraps, with that
package's `fonts.conf`. PlantUML's own classes are read with `javap -c`
off that jar. The JDK is read at its nix source
(`/nix/store/zhf67dvx…-source`, the `src` of the `openjdk-21.0.12+8`
derivation); its `libfontmanager.so` links the nixpkgs
`harfbuzz-13.2.1`, not the copy bundled in the JDK tree (`ldd`).

This area is not about layout. Every coordinate a text run starts at is
08's, and the SVG carries it. It is about what happens **inside** one
run in the outputs that place glyphs themselves, the PDF and the PNG: which
glyphs are drawn, and where each one sits relative to the run's start.
For text without combining marks the answer is "each glyph at the sum
of the advances before it", and the shard has always drawn it that way.
Marks are where that stops being true (plan 318 slice C).

## Grammar

None. A text run is the `UText` string the layout produced.

## Semantics

**S1. The PNG draws a run with `Graphics2D.drawString`.**
`klimt/drawing/g2d/DriverTextG2d` at 149874a (javap): `printSingleText`
sets `KEY_TEXT_ANTIALIASING` to `VALUE_TEXT_ANTIALIAS_ON` and
`KEY_FRACTIONALMETRICS` to `VALUE_FRACTIONALMETRICS_ON`, sets the font
from `UFont.getUnderlayingFont`, and calls
`drawString(String, float, float)` at the run's x and baseline. T1
shows that a `drawString` of the SVG's text at the SVG's `x`, `y` and
`font-size` reproduces the jar's PNG.

**S2. The fonts are Noto Sans, and bold is the regular file
emboldened.** `new Font("SansSerif", style, size)` resolves, in slot 0 of
Java's composite font, to `NotoSans.ttf` for `PLAIN` **and** `BOLD`
(`Noto Sans Regular style=0`), and to `NotoSans-Italic.ttf` for
`ITALIC` (T8). Both are the variable fonts of
`noto-fonts-2026.07.01`, at their default instance. The bold run is
synthesised by Java from the regular outlines (S7).

**S3. The gate: Java shapes a run only if it holds a "complex"
codepoint. Otherwise every glyph is placed at the pen, combining marks
included.** `SunGraphics2D.drawString(String,float,float)`
(`SunGraphics2D.java:2952-2979`) hands the string to
`GlyphListPipe.drawString`, which tries `GlyphList.setFromString` and
falls back to `new TextLayout(s, font, frc).draw(...)` when it returns
false (`GlyphListPipe.java:66-79`). That false comes from
`CompositeGlyphMapper.charsToGlyphsNS` (`CompositeGlyphMapper.java:192-227`).
After decoding a surrogate pair, it returns true ("needs layout") for the
first code point where

    FontUtilities.isComplexCharCode(code) || CharToGlyphMapper.isVariationSelector(code)

(`:214-220`). `isComplexCharCode` (`FontUtilities.java:239-309`) is
true exactly on

| range | `FontUtilities.java` |
|---|---|
| U+0300–U+036F | `code <= 0x036f` after `code < MIN_LAYOUT_CHARCODE` (0x0300, `:132`) |
| U+0590–U+06FF | `code < 0x0590` false, `code <= 0x06ff` true |
| U+0900–U+0E7F | `code < 0x0900` false, `code <= 0x0e7f` true |
| U+0F00–U+109F | `code <= 0x0fff` true, `code < 0x10A0` true |
| U+1100–U+11FE | `code < 0x11ff` -- U+11FF itself is **not** complex |
| U+1780–U+17FF | `code <= 0x17ff` true |
| U+200C–U+200D | `code <= 0x200d` true |
| U+202A–U+202E | `code >= 0x202a && code <= 0x202e` |
| U+206A–U+206F | `code >= 0x206a && code <= 0x206f`, and `MAX_LAYOUT_CHARCODE` is 0x206F (`:141`) |

`isVariationSelector` (`CharToGlyphMapper.java:100-103`, constants
`:39-42`) is U+FE00–U+FE0F and U+E0100–U+E01FF. A run with none of these
is drawn from `GlyphList` at the sum of advances. **So a combining mark
outside U+0300–U+036F, in a run with no trigger, is drawn at the pen
position after its base, unshaped** (T2: U+1DC4, U+1AB0, U+2DE0,
U+FE20). One trigger anywhere in the run shapes all of it, the marks
outside the range included (T2: U+1DC4 moves to its anchor when U+0301,
U+200C, U+202A, U+206A or U+036F joins it). T3 checks all 44 edges of
the table, with a codepoint either side of each.

**S4. A shaped run is HarfBuzz with `kern` and `liga` turned off, in
the default language.** `HBShaper.c:256-257` builds the feature strings
`"-kern"` and `"-liga"` unless the flags `TYPO_KERN`/`TYPO_LIGA` are set,
and `:297-298` passes them to `hb_shape_full` (`:301`). Neither is set on PlantUML's runs: T6 shows no kerning and no ligature in a
shaped run.
The language is `hb_ot_tag_to_language(HB_OT_TAG_DEFAULT_LANGUAGE)`
(`:275-276`), so no `locl` of a language system applies, whatever the
JVM's locale (T9). The script is the run's own (`getHBScriptCode(script)`,
`:274`). Everything else is HarfBuzz's default for the script. In Noto
Sans, which has no `calt`, `clig`, `rlig` or `rclt`, that is:

- **Unicode normalisation**: canonical reordering by combining class,
  and composition to a precomposed character **when the font maps it**.
  o+U+0302 is drawn as the one glyph `ocircumflex`, A+U+0301 as
  `Aacute`, A+U+0306+U+0301 as `uni1EAE`, A+U+030A+U+0301 as
  `Aringacute`, and e+U+0301+U+0327 the same as e+U+0327+U+0301 (T4).
- **GSUB `ccmp`**: a soft-dotted base before a mark above loses its
  dot. j+U+0301 → `uni0237`. i+U+0328+U+0301 → `iogonekdotless`.
  i+U+0323+U+0301 → `dotlessi` `dotbelowcomb` `acutecomb`: i+U+0323
  composes to ị first, and `ccmp` takes it apart again (T5).
- **GPOS `mark` and `mkmk`**: each mark is placed at its base's or the
  previous mark's anchor, so marks stack (T6).

T6 also shows what does **not** happen. AV, To and Wa are not kerned, and
fi is two glyphs, when a mark is in the same run. **There is no `.case`
substitution in the shaping.** The "`.case` acute" on A+U+0301 (burl-66,
2026-10-11, note 452) is the outline of the precomposed `Aacute`, reached
by composition. A capital with a mark that does not compose takes the
plain `acutecomb`, raised by the capital's anchor (Ä+U+0301, Q+U+0301,
T6).

**S5. The positions are HarfBuzz's, in font units, scaled by size/1000.**
The glyph ids and offsets in T4-T6 are exactly `hb-shape` 13.2.1's
(`--features=-kern,-liga --language=dflt`) at 1000 units per em,
times size/1000 (T7). The mark has zero advance, and its offset is
relative to the pen after its base.

**S6. Italic shapes with the italic file's own tables** (T8: Ä+U+0301
puts the acute at 8.512 in italic and 8.260 in regular, at 14 px).

**S7. Bold: HarfBuzz positions in the regular font, then size/32 more
advance for each glyph that is neither a mark nor a space.** Measured
(T10). At 14 px the delta is 0.4375. `ab́c` bold puts `b` at
7.854+0.4375, the mark at 16.394+0.4375, and `c` at 16.4639+0.875. The
mark keeps its offset from its own base, and the space in `a b` takes no
delta. This is the rule the shard's bold measure already uses for widths
(`render/metrics.cr`, `blank += 1 if c.whitespace? || c.mark?`).

**S8. Java snaps every glyph to a whole device pixel.** A glyph drawn at
x and at x+0.45 gives identical pixels, and at x+0.55 61 pixels differ
(T11). So a mark in Java's PNG can sit up to half a pixel from its exact
position. This is a raster effect, not a position: the shard places
glyphs at their exact positions, and the raster limits absorb the
difference.

**S9. The PDF.** 1.2026.8's own `-tpdf` does not use these fonts. It
writes through OpenPDF in the standard-14 Helvetica with `Cp1252`
(`openpdf/StringBounderOpenPdf.resolveFont`, then
`PdfGraphics.pdfText` → `PdfContentByte.showText`, javap at 149874a). It
shapes nothing, and no combining mark is in `Cp1252`. **The shard's PDF
departs from that picture by ruling M** (plan 318, 2026-10-04: "own
layout, Noto embedded"). The PNG-against-own-PDF self-check at 0.1%
(2026-10-11, "Self-check plus rsvg") binds it to the PNG. **So the
shard's PDF draws a run's glyphs where 1.2026.8's PNG draws them**:
S3-S7 apply to the PDF as written, and only S8, a raster effect, does
not. This is not a silent departure from 1.2026.8's PDF. It is ruling M,
applied to marks (coordinator, 2026-10-15).

**S10. The SVG is not affected.** It writes the run as text, and the
viewer's renderer shapes it.

**S11. The layout measures a run Java shapes at its shaped width.**
1.2026.8's own SVG gives `ӑ б̆ 1́ (д̆)` at 13 pt `textLength="48.321"`,
the shaped width, where the sum of the characters' advances gives 48.256
(T12): а + U+0306 composes to U+04D1, ten units wider than а. So the
shard's measure (`render/metrics.cr`) takes a run Java shapes, in the Noto
faces, at the width `PDF::Shape` shapes it to. A run the shaper refuses
keeps the sum, and the PDF and PNG then refuse it themselves. Bold adds
size/32 per character that is neither a space nor a mark, as before; that
is the same count as S7's per glyph, because composition, `ccmp` and
attachment in Noto Sans turn one non-mark character into one non-mark
glyph.

**S12. Script runs.** Java's `TextLayout` shapes one script run at a
time (`GlyphLayout.java:409-426`, `ScriptRun.next`): common and inherited
characters join the run around them, and a closing bracket takes its
opener's script. `src/plantuml/pdf/script_runs.cr` is generated from that
JDK's `ScriptRunData.java` and `ScriptRun.java`, and `shape.cr` ports
`next`. In Noto Sans the script matters twice. Cyrillic's default
language system has `locl` lookup 18 (U+0306 becomes `cyrillicbreve`).
Greek's `ccmp` has an extra lookup 7 (α, ι, υ with three named marks to
one glyph). Lookup 7 cannot fire from Unicode text: normalisation
composes α, ι or υ with its first mark to a precomposed letter (ᾱ, ᾰ, ϊ,
ἀ, …) before GSUB runs. 240 lines of every order of its sequences shape
the same as with the Greek run read as Latin (T13).

**S13. What a shaped run is refused for, by name.** The shaper reads only
the lookup kinds these two faces use (GSUB 1, 2, 4 and chaining format 3;
GPOS 4, 5 and 6, through extension lookups), and refuses any other kind.
In a run Java shapes, it refuses a codepoint whose HarfBuzz treatment it
does not reproduce: a default-ignorable one (HarfBuzz's
`is_default_ignorable`, which includes U+200C, U+200D, U+202A–U+202E and
U+206A–U+206F, four of S3's triggers), a variation selector, and U+2044
(which switches on `frac`). It also refuses a run whose shaped width is
more than 0.01 px from the width the layout measured. The refusal picture
writes every such codepoint as `<U+XXXX>`, so that it cannot refuse
itself.

**S14. A glyph Noto Sans lacks comes from the next face that has it.**
Java draws PlantUML's `SansSerif` as a composite font: every face
fontconfig sorts for it under the oracle's `fonts.conf`, Noto Sans in
slot 0, and each codepoint from the first slot that has it (T17). The
order is fontconfig's, read off the JVM (`tools/oracle-composite`), not
anything a font's `cmap` says. Since the oracle's fonts gained Noto Sans
CJK KR (Regular and Bold) and Noto Emoji (plan 318, REVIEW 1185), CJK,
Hangul, fullwidth forms, box drawing, ★ and ✓ come from Noto Sans CJK KR
(slot 1 in every style) and most emoji from Noto Emoji. 2,534 more,
among them the geometric shapes U+25AC-25B0 (C4's legend swatch U+25AF)
and some emoji (U+1F44D), come from Noto Sans Symbols 2 Regular, slot 15,
in plain and in bold (read off the JVM by lane-puml-c4legend,
2026-11-08). Each is measured at its own face's advance and scale. Bold
draws CJK from its own bold file, as it is; a face with no bold file (Noto
Emoji, Noto Sans Symbols 2, Noto Sans) is emboldened, `size / 32` wider
per glyph. Italic falls back as plain does. The line height stays Noto
Sans's. A bold glyph with no outline in a face Java emboldens is not
widened: bold `\u2800x` (Symbols 2's braille blank) is 16.383 at 13 pt,
the plain width (burl-support-2, 2026-11-08). Why is unread, so the shard
refuses such a glyph in bold by name, from the 40 Java lists for Noto
Sans Symbols 2 and Noto Emoji (`Fallback.java`'s `blank` lines).

A codepoint past U+FFFF makes `Font.getStringBounds` lay the whole run
out, because `FontUtilities.isNonSimpleChar` takes any UTF-16 surrogate
(`FontUtilities.java:214-218`, `Font.java:2637`), not only S3's complex
codes. Noto Emoji's substitutions then apply: a regional indicator pair
is one flag, and a skin-tone modifier joins a modifier base before it.
Elsewhere the laid-out run is the sum of its advances. The shard measures
Noto Sans CJK KR, Noto Emoji and Noto Sans Symbols 2 from
`font_tables_fallback.cr` and refuses, by name, a glyph from any other
face, a monospace one, a run holding a regional indicator or a skin-tone
modifier, and a run S3 would shape. The PNG and the PDF do not draw a
fallback glyph yet; they refuse it by name ("not drawn in PNG yet", plan
318's GLYPHS-RASTER).

## Oracle transcripts

The probes are `../tools/java2d-shape/Dump.java` and `Link.java`, run
under the oracle's JVM and fonts, with a user.home of their own:

    h=$(mktemp -d)
    FONTCONFIG_FILE=<plantuml-oracle-fonts.conf> java -Duser.home=$h -Djava.awt.headless=true -cp . Dump < cases.txt

The JVM is the lock's `jre`, `/nix/store/mxf12821…-openjdk-21.0.12+8/bin/java`.
The fresh user.home is needed because the JVM caches its fontconfig answer
under user.home (not `$HOME`) and reuses it whatever FONTCONFIG_FILE says
(plan 318, note 1183). The transcripts below are of text Noto Sans covers,
which every cache on the machine measured from the same Noto Sans file.
Every JVM run went through `~/.claude/burl-heavyslot.sh`.

`Dump` reads `style size text` lines (text with `\uXXXX` escapes, `_` for
a space) and prints one line per input. The flag after `|` says which
glyph vector `drawString`'s pixels equal: **S** the shaped one
(`Font.layoutGlyphVector`), **U** the unshaped one (`createGlyphVector`),
**B** both (their pixels coincide after S8's snapping), **X** neither.
Then come `glyph@x,y` in user space, relative to the run's start, and the
end advance. The positions printed are the shaped vector's under S or B,
the unshaped one's under U.

### T1. `drawString` at the SVG's coordinates is the jar's PNG

```
@startuml
A -> B : á́̈ Q́ j́ ô ị́
@enduml
```
(the label is `a U+0301 U+0301 U+0308 ␠ Q U+0301 ␠ j U+0301 ␠ o U+0302 ␠ i U+0323 U+0301`)

`-tsvg`: exit 0, `<text x="28.473" y="69.965" fill="#000"
font-size="13" textLength="45.539">`. `-tpng`: exit 0, 112×137, 64
colours. `Link` draws the label with `drawString` (or, as the control,
the unshaped glyph vector) at 28.473, 69.965, 13 px, on white. Both
images are remapped to the oracle PNG's palette (`magick +dither -remap
m1.png`) and compared over the label's box 26,50–78,72:

| drawn by | pixels differing (AE) |
|---|---|
| `drawString` | 1.16 |
| unshaped glyph vector | 33.98 |

Before the remap: 201 and 256 pixels differ, max channel difference 91
and 231. The next best offsets, (0, ±1) and (1, 0), differ by 287, 297 and 329.

### T2. Marks outside U+0300–U+036F alone are not shaped; one trigger shapes the run

`plain 40`:
```
b᷄        | U 69@0,0 2769@24.6000,0.0000
b᷄‌  | S 69@0,0 2769@13.4400,-8.9600 3@24.6000,0.0000
b᷄‪  | S 69@0,0 2769@13.4400,-8.9600 3@24.6000,0.0000
b᷄⁪  | S 69@0,0 2769@13.4400,-8.9600 3@24.6000,0.0000
b᷄ͯ  | S 69@0,0 2769@13.4400,-8.9600 2928@13.6000,-17.2800
b᪰        | U 69@0,0 2775@24.6000,0.0000
b҃        | B 69@0,0 2872@24.6000,0.0000
b҃̀  | S 69@0,0 2872@24.6000,0.0000 2664@28.0800,-7.1200
b︠̀  | S 69@0,0 1625@21.5200,-8.9600 2664@28.0400,-8.9600
bⷠ        | U 69@0,0 2812@24.6000,0.0000
```
`plain 14`: `b᷄́ | S 69@0,0 2769@4.7040,-3.1360 2665@8.5680,-6.0480`.
U+0483 has no anchor on `b`, so shaped and unshaped coincide (B).

### T3. The gate's edges, each with its neighbour

`plain 40 b᷄<X>`. **S** means U+1DC4 moved to 13.44,-8.96 (the run
was shaped), and **U** means it stayed at the pen, 24.6. 44 lines, every
one as S3's table predicts:

```
02FF U  0300 S  036F S  0370 U  058F U  0590 S  06FF S  0700 U
08FF U  0900 S  0E7F S  0E80 U  0EFF U  0F00 S  109F S  10A0 U
10FF U  1100 S  11FE S  11FF U  177F U  1780 S  17FF S  1800 U
200B U  200C S  200D S  200E U  2029 U  202A S  202E S  202F U
2069 U  206A S  206F S  2070 U  FDFF U  FE00 S  FE0F S  FE10 U
E00FF U E0100 S E01FF S E0200 U
```
(The supplementary ones are written as surrogate pairs, `󠃿` and so on.)

### T4. Composition, and canonical order (`plain 14`)

```
ô             | S 182@0,0 end=8.4700                       ocircumflex
í             | S 175@0,0 end=3.6120                       iacute
Á             | S 131@0,0 end=8.9460                       Aacute
Ắ       | S 772@0,0 end=8.9460                       uni1EAE
Ǻ       | S 322@0,0 end=8.9600                       Aringacute
é́        | S 171@0,0 2665@7.7980,-3.2200              eacute acutecomb
ȩ́       | S 1001@0,0 2665@7.7980,0.0000              uni0229 acutecomb
ȩ́       | S 1001@0,0 2665@7.7980,0.0000              (the same)
ά        | S 376@0,0 end=8.7220                       Greek, composed
ӑ        | S 691@0,0 end=7.8540                       Cyrillic, composed
fí            | S 73@0,0 175@4.8160,0                      f iacute: no fi ligature
```
Glyph names are from the font's `post` order (fontTools `getGlyphOrder`).

### T5. `ccmp`: dotless bases under a mark above (`plain 14`)

```
j́        | S 1769@0,0 2665@5.6140,0.0000                     uni0237 acutecomb
į́  | S 2947@0,0 2665@5.6140,0.0000                     iogonekdotless acutecomb
ị́  | S 1768@0,0 2696@6.0340,0.0000 2665@5.6140,0.0000  dotlessi dotbelowcomb acutecomb
î        | S 176@0,0                                          icircumflex (composed)
```

### T6. `mark`/`mkmk` placement; no kern, no liga, no `.case` (`plain 14`)

```
á́̈ | S 163@0,0 2665@7.7420,-3.2200 2662@3.9480,-6.4260 end=7.8540
x̣́       | S 91@0,0 2696@7.8820,0.0000 2665@7.4900,0.0000 end=7.4060
x̂́       | S 91@0,0 2667@3.6540,0.0000 2665@7.4900,-3.2060
Q́             | S 52@0,0 2665@9.2820,-2.4920 end=10.9340
Ä́       | S 134@0,0 2665@8.2600,-5.2080 end=8.9460       Adieresis, then a plain acutecomb raised
fi_AV_To_Wa         | B (no mark: unshaped)          ... 36@12.0679 57@21.0139 ... 55@33.0539 82@40.8378 ... 58@52.9478 68@65.9677
fi_AV_To_Wá   | S 73@0 76@4.8160 3@8.4280 36@12.0679 57@21.0139 3@29.4139 55@33.0539 82@40.8378 3@49.3078 58@52.9478 163@65.9677 end=73.8217
́a             | B 2665@0,0 68@0,0                          a leading mark sits at the pen
a_́            | B 68@0,0 3@7.8540 2665@11.4940             so does one after a space
```
With the mark in the run, every glyph before `á` keeps its unshaped
position: AV, To and Wa are not kerned, and `fi` is not ligated.

### T7. `hb-shape` 13.2.1 gives the same numbers in font units

`harfbuzz-13.2.1-dev/bin/hb-shape --features=-kern,-liga --language=dflt --font-size=1000 --no-glyph-names NotoSans.ttf`:
```
á́̈ → [163=0+561|2665=0@-8,230+0|2662=0@-279,459+0]
ị́       → [1768=0+258|2696=0@173,0+0|2665=0@143,0+0]
Q́             → [52=0+781|2665=0@-118,178+0]
fi AV               → [73=0+344|76=1+258|3=2+260|36=3+639|57=4+600]
```
At 14 px: 561 → 7.854; 7.854 − 8·0.014 = 7.742 and 230·0.014 = 3.22
(T6); 7.854 − 279·0.014 = 3.948 and 459·0.014 = 6.426 (T6); 781·0.014
− 118·0.014 = 9.282, and 178·0.014 = 2.492 (T6, Q).

### T8. Fonts per style, and italic's own anchors

`sun.font.FontUtilities.getFont2D(new Font("SansSerif", s, 14))`, slot 0:
```
PLAIN  Noto Sans Regular style=0  …/noto-fonts-2026.07.01/share/fonts/noto/NotoSans.ttf
BOLD   Noto Sans Regular style=0  …/noto-fonts-2026.07.01/share/fonts/noto/NotoSans.ttf
ITALIC Noto Sans Italic  style=2  …/noto-fonts-2026.07.01/share/fonts/noto/NotoSans-Italic.ttf
```
```
italic 14 Ä́ | S 134@0,0 3017@8.5120,-5.2080 end=7.8680
italic 14 j́       | S 2087@0,0 3017@5.2780,0.0000 end=3.6120
italic 14 á́̈ | S 163@0,0 3017@8.1340,-3.2200 3014@5.5580,-6.4400
```

### T9. A Latin or Cyrillic locale changes nothing

`ş́`, `ţá`, `ş` and `б́` give identical lines under
`LC_ALL=C.UTF-8`, `LC_ALL=ro_RO.UTF-8`, `-Duser.language=ro
-Duser.country=RO` and `-Duser.language=sr` (Noto Sans has `ROM ` and `SRB `
language systems, which is where a language would select a `locl`). For example
`б́ | S 457@0,0 2665@7.9940,-3.2060 end=8.3580` under all four.
A Korean, Japanese or Chinese locale does change the picture: fontconfig
then puts Noto Sans CJK KR ahead of Noto Sans, and plain Latin moves
(`Alice` at 14 pt 30.786 to 31.234). The oracle wrappers and the svg judge
pin C.UTF-8 (plan 318, note 1183).

### T10. Bold

```
plain 14 ab́c | S 68@0 69@7.8540 2665@16.3940,-3.1360 70@16.4639 end=23.1839
bold  14 ab́c | S 68@0 69@8.2915 2665@16.8315,-3.1360 70@17.3389 end=24.4964
bold  14 a_b       | B 68@0 3@8.2915 69@11.9315 end=20.9789
bold  14 á́̈ | S 163@0 2665@7.7420,-3.2200 2662@3.9480,-6.4260 end=8.2915
```
size/32 = 0.4375. `b` +1 delta, the mark +1 (its base's), `c` +2, the end
+3 (not 4: the mark adds none). The space in `a b` adds none either:
3.64 in both weights.

### T11. Glyphs snap to whole pixels

`drawString("o")` at 14 px, against x = 10.0: x = 10.2 → 0 pixels
differ, 10.45 → 0, 10.55 → 61.

### T12. The oracle's SVG measures the shaped width

`marks-cyrillic-greek.puml` (in `spec/fixtures/raster/`), `-tsvg`, label
`textLength`: 1.2026.8 **48.321**. The shard before S11: 48.256, and the
second head at x 88.85 where the oracle has 88.915. After: 48.321 and
88.915. Every `textLength` of the four mark fixtures now equals the
oracle's to three decimals.

### T13. The shaper against `hb-shape` 13.2.1

`shape-check.sh` (`plantumlChecks.plantuml-shape`) over `spec/fixtures/shape/`:
1,500 lines each of Latin, Greek, Cyrillic and common bases (regular), and
Latin and Cyrillic (italic). Each base takes up to three marks from every
mark Noto Sans maps. **9,000 lines, 0 differ.** The control, `hb-shape`
with `mark` off, differs on 244–1,348 lines per file. Mutants of
`shape.cr`, each against the regular Latin, Greek and Cyrillic files:

| mutant | lines differing (latn / grek / cyrl) |
|---|---|
| no `mkmk` | 2,945 / 2,906 / 2,900 |
| no recomposition | 3,201 / 4,017 / 1,183 |
| no canonical reordering | 2,477 / 2,438 / 2,443 |
| mark filtering sets ignored | 182 / 143 / 162 |
| the chaining `ccmp` subtable skipped | 64 / 21 / 40 |
| no Cyrillic `locl` | 0 / 0 / 163 |
| Greek read as Latin | 0 / 0 / 0, and 0 on 240 targeted lines (S12) |
| the multiple-substitution base rule off | 0 / 0 / 0: unreachable here, every second glyph Noto's `ccmp` makes is a mark |

### T14. The PDF and PNG placement against Java

`Dump.java` against `tools/shape_diff.cr java` (the placement the PDF
and PNG draw), 3,000 generated lines. They are plain, bold and italic,
11–14 px, and mix Latin, Greek, Cyrillic, digits, brackets and spaces with
marks. 15% of the lines carry only marks outside U+0300–U+036F. Positions
must agree within 6e-4 px, since Java sums in float32:

| Java's pixels equal | shard | agree |
|---|---|---|
| the shaped vector (S) | shaped | 1,981 |
| the unshaped vector (U) | unshaped | 434 |
| both (B) | shaped | 189 |
| both (B) | unshaped | 390, and 6 more where only Java's printed (shaped) positions differ; none holds a trigger |

**0 failing.** The control, the shard without bold against Java's bold:
665 failing.

### T15. The PNG against 1.2026.8's own PNG

At 1x (the oracle draws no other), compared without blur at 25% fuzz,
because the raster checks' 1 px blur at 1x hides even a whole-pixel shift.
A twin is the same diagram with every mark removed, and gives the
instrument's floor. The control is the shard's PNG moved one pixel.

| fixture | shard | marks at the pen (naive) | twin (floor) | control |
|---|---|---|---|---|
| marks-stacked | 0.280% | 0.523% | 0.271% | 2.684% |
| marks-cyrillic-greek | 0.129% | 0.428% | 0.157% | 2.033% |
| marks-italic | 0.176% | 0.419% | 0.155% | 2.055% |
| marks-bold | 0.189% | 0.223% | 0.175% | 2.696% |
| gate-off (U+1DC4, U+FE20 alone) | 0.219% | (the same path) | 0.216% | 2.718% |

Marks add at most 0.028 points over the floor, where marks at the pen add
0.034–0.299. The floor itself is over 0.1%, because Java snaps glyphs to
whole pixels (S8) and cuts the PNG to a 64-colour palette. The shard's
PNG snaps nothing: "o" at x 10.0 against 10.2, 10.45, 10.55 and 11.0
differs in bytes every time. Marks are therefore not the first glyphs the
shard places off the pixel grid. The 0.1% / 0.35% limits stay those of
the raster checks (8x, against resvg and the shard's own PDF), which
judge the four `marks-*` fixtures with the rest. The gate-off case is not
one of them, because resvg shapes those marks and Java does not (Q1,
below). It is `spec/fixtures/oracle-png/marks-gate-off.puml`, judged
against 1.2026.8's own PNG alone by `plantumlChecks.plantuml-oracle-png`
(`oracle-png-check.sh`), with the instrument above. A page may differ
from the oracle by at most 0.05 points more than its mark-free twin does.
Two controls must fail that limit. One is the 1 px shift. The other is
the shard rebuilt with Java's gate forced open, so the marks are shaped
as resvg shapes them. Measured: twin 0.2156%, shard 0.2188% (+0.003),
forced gate 0.3339% (+0.118), shift 2.7183%.


### T16. S11 over a population

300 diagrams `participant A`, `participant B`, `A -> B : <run>`. Two
thirds are single-script (Latin, Greek or Cyrillic) and one third mixed.
Each run is 2-7 bases with 0-2 marks after each (85% from U+0300-036F,
the rest from the U+0483, U+1AB0, U+1DC0 and U+FE20 ranges), always
holding a trigger. The label's `textLength` and B's head x, against
1.2026.8's own SVG:

| shard | width: max \|Δ\|, past 0.00055 | B x: max \|Δ\|, past 0.00055 |
|---|---|---|
| with S11 | 0.0001, 0 of 300 | 0.0001, 0 of 300 |
| `1564d980`, before it | 2.405, 4 of 300 | 2.405, 4 of 300 |

All four misses hold U+0340 or U+0343, singleton decompositions to U+0300
and U+0313, which then compose with a Greek letter into a wider
precomposed glyph. The control is the same 300 runs with every Mn
removed: the SVG with S11 is byte-identical to `1564d980`'s in 300 of 300.

### T17. The fallback faces (S14)

1.2026.8's `textLength` at 13 pt, through the oracle wrapper (its
`fonts.conf`, C.UTF-8, its own `user.home`; plan 318, note 1183, probes
on plantuml.burl note 44). `Font.getStringBounds` on the oracle's JVM
gives the same widths.
```
中文 26          한국어 35.88       😀 16.504        😀😀 33.008
a😀b 31.792      a<U+3000>b 28.288  ┌─┐ 39           ＡＢＣ１２３ 78
bold 中文 26     bold ab中文 42.101  bold 😀 16.91     italic 中文 26   italic 😀 16.504
👋🏽 16.504 (one glyph; the sum is 33.008)   🇰🇷 16.504 (the sum is 33.008)
🇰🇷🇯 33.008     😀🏽 33.008 (😀 is no modifier base)   😀<ZWJ>😀 33.008
```
Slot 0 and the faces after it, per style, are
`spec/fixtures/oracle-composite.txt`; `plantuml-oracle-composite`
regenerates it and the table, and fails on a difference.

## Where burl differs

| Item | 1.2026.8 | burl | Why |
|---|---|---|---|
| PDF fonts | Helvetica, `Cp1252` (S9) | Noto Sans embedded, glyphs placed as the PNG places them | ruling M (2026-10-04); the PNG self-check (2026-10-11) |
| Glyph pixels | snapped to whole pixels (S8) | placed exactly | a raster effect: the positions match (T14, T15) |
| Combining marks in PDF/PNG | S3-S7 | drawn as 1.2026.8's PNG draws them; refused by name where S13 says | slice C (Paul, 2026-10-12: "shape them from the font's tables") |
| A mark Java leaves unshaped (no trigger in its run) | at the pen (S3) | at the pen | coordinator, 2026-10-15 (Q1 (a)): match 1.2026.8. It is judged against the oracle's own PNG (`spec/fixtures/oracle-png/`, `plantumlChecks.plantuml-oracle-png`), never resvg, which shapes it |

## Open questions

1. **Codepoints Noto Sans lacks** fall to another slot of Java's
   composite font. The shard already refuses them by name, so this area
   does not reach them.
2. **Monospace runs.** Java shapes a Hack run that holds a trigger with
   Hack's own tables. The PDF and PNG draw monospace in the committed
   Hack (lane-puml-pre, the warnings banner), and refuse a monospace run
   Java shapes by name, naming the first codepoint that shapes it
   (`monospace text Java shapes, U+XXXX`), until Hack's shaping is
   measured.
