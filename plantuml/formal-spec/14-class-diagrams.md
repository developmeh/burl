# 14. Class diagrams: one class alone, and classes joined by links

Source: PlantUML `1.2026.10 / a00eddaf`, the pinned picture oracle
(`picture-oracle.pin`), run as `plantuml-1.2026.10.jar` in file mode with
`-tsvg -nbthread 1`, under the oracle wrapper's JRE, `fonts.conf` and
locale, with `GRAPHVIZ_DOT` set to the flake lock's Graphviz 15.1.0 through
a logging shim, offline (`unshare -rn`), one JVM at a time through
`~/.claude/burl-heavyslot.sh`. The Java is read at `a00eddaf` of
plantuml/plantuml (tag `v1.2026.10`). Measured 2026-12-05 by burl-smalls
for plan 2216's first slice, C1+C2, against master `fa7aba286`. The census
behind it is plan 2216's, `classplan-census-2026-12-05.tar.gz` on
plantuml.burl note 34.

**Scope.** A class declared with `class`, its fields and methods from a body
or from `A : member` lines, a page of one class or none, and two or more
classes joined by links: every link body (`-`, `.`, `=`), the decorations
`<|`, `^`, `*`, `o`, `x`, `}`, `<`, `>`, `#` and `+` at either end, a
direction word, a bracketed style, an inline link color, a label with or
without a `<` or `>` glyph, a hidden link, and `together`. Since C3
(measured 2026-12-06 by burl-smalls on `735de7202`, the C1+C2 commit): the
members area, which is visibility icons on members and on a class, `{static}`,
`{classifier}`, `{abstract}`, `{field}` and `{method}`, separators with and
without titles, and a class's generic parameters. Since C4 (measured
2026-12-06 by burl-smalls on `b03d6d595`, the C3 commit): every keyword that
draws a class box, each with its spot's letter and color; a stereotype, with
or without a spot of its own; `$tag`s; `extends` and `implements`; `{}`; and
`hide circle`. Since C5 (measured 2026-12-06 by burl-smalls on `264f0cacf`,
the C4 commit): a link's quoted cardinalities, its roles, its qualifiers
`[key]`, and a visibility mark on its label. Since C6 (measured 2026-12-06 by
burl-smalls on `2756a39bf`, the C5 commit): packages and namespaces, nested
or made by qualified names, their shapes but the cloud, their colour and mark,
`set separator`, `!pragma useIntermediatePackages false`, and a link that ends
on a package. Since C7 (measured 2026-12-06 by burl-smalls on `eb0e8ef24`,
the C6 commit): notes on a class, on the last class, floating, on a member
and on a link. Since C8a (measured 2026-12-06 by burl-smalls on `b1f176e06`,
the C7 commit): the class skinparams of S26, and pages of skinparams alone.
Since C9 (measured 2026-12-06 by burl-smalls on `91382f735`, the C8a
commit): circles, diamonds, lollipops, association classes and links between
members (G10, S27-S30). Since C8b (measured 2026-12-06 by burl-smalls on
`50efaa95c`, the C9 commit): `hide`, `show`, `remove`, `restore` and the
direction (G11, S31-S33). Since C8c (measured 2026-12-07 by burl-smalls on
`803af994a`): a declaration's own colours and a `<style>`'s stereotype and
package width (S34, S35). Since C8a2 (measured 2026-12-07 by burl-smalls on
`203792b15`): `page`, `groupInheritance`, a `<style>` root theme and the
page's and its chrome's styles (G12, S36-S38). Since C8d (measured 2026-12-08 by
burl-smalls on `89dbc12e8`): `newpage`, several stereotypes on a class, a
namespace's color and the jar's name rules (G13, S14, G8). Since
CLASS-LONECIRCLE (measured 2026-12-12 on `dcefa489`): the page of a circle
drawn alone, which its name grows (S4). Everything else a class
diagram may hold is refused by name; plan 2216 slices it.

## Grammar

```
G1  class      = a block whose sequence parse refuses a line as no line of
                 the sequence grammar, or an arrow as no sequence arrow,
                 where that line is a class declaration, a member line or
                 a class link (G2-G4) ; or a block with no participant whose
                 only content is a title ;
G2  declare    = [ VIS ] KIND ( NAME [ GENERIC ]
                         | '"' LABEL '"' [ "as" NAME ]
                         | NAME "as" '"' LABEL '"' )
                 [ TAGS ] [ STEREO ] [ TAGS ]
                 [ "extends" CODES ] [ "implements" CODES ]
                 [ "{" | "{" "}" ] ;
    VIS        = "-" | "#" | "~" | "+" ;  GENERIC = "<" TEXT ">" ;
G6  KIND       = "class" | "abstract" [ "class" ] | "static" "class"
               | "interface" | "enum" | "annotation" | "entity"
               | "protocol" | "struct" | "exception" | "metaclass"
               | "stereotype" | "dataclass" | "record" ;
    TAGS       = "$" WORD { "$" WORD } ;
    STEREO     = "<<" [ "(" L [ "," COLOR ] ")" [ "," ] ] TEXT ">>" ;
    CODES      = NAME { "," NAME } | '"' LABEL '"' ;
G3  member     = NAME ":" TEXT   |   a line inside a declaration's { } ;
G5  body line  = SEPARATOR | MEMBER ;
    SEPARATOR  = K K [ TEXT K K ]  where K is one of "-" "=" "." "_",
                 the same in all four, and "..." is not one ;
    MEMBER     = TEXT, less every "{static}", "{classifier}",
                 "{abstract}", "{field}" and "{method}", trimmed; then
                 its first character is its visibility when it is one of
                 VIS, the line is longer than 2 and its second character
                 differs ;
G4  link       = END END1 [ DECOR1 ] BODY1 [ STYLE ] [ DIR ] [ STYLE ] BODY2
                 [ DECOR2 ] END2 END [ COLOR ] [ ":" LABEL ] ;
G7  END1       = [ " [" QUAL "] " ] [ '"' CARD '"' ] [ "/" ROLE ] ;
    END2       = [ '"' CARD '"' ] [ "/" ROLE ] [ " [" QUAL "] " ] ;
    ROLE       = a word with no space or quote | '"' TEXT '"' ;
    BODY       = ( "-" | "." | "=" )+ ;  DIR = up|down|left|right and
                 their prefixes ;  STYLE = "[" style ( "," style )* "]" ;
    NAME       = letters, digits, "_", "$", "-" and "." (`getClassIdentifier`)
G8  package    = [ VIS ] ( "package" | "namespace" )
                 ( PNAME [ "as" '"' LABEL '"' ] | '"' LABEL '"' "as" PNAME )
                 [ "<<" SHAPE ">>" ] [ "#" COLOR ] "{"  ...  "}" ;
    SHAPE      = Folder | Rectangle | Frame | Node | Database ;
    separator  = "set" ( "separator" | "namespaceSeparator" ) ( SEP | "none" ) ;
    a NAME or PNAME holds words joined by ".", "::", "\\" or "\" ; the
    separator (default ".") cuts it ;
```

**G1.** Factories are tried in the order sequence, class, legacy activity,
description, state, and the first that accepts every line wins
(`PSystemBuilder.java:131-135 @ a00eddaf`). So the class hand-over is tried
before the description and state ones. Measured over plan 2216's corpus: the
jar reads `title Only` alone as CLASS, an empty block as no diagram (the
welcome page), and `autonumber -1` beside `A -> B : one` as CLASS, the first
line being a link from a class `autonumber` to a class `1`.

burl hands a source over when the sequence parse refused, as no line the jar
reads as sequence syntax, a `class` declaration, a member line or a class
link, with three limits:

- **Paul's permanent refusals stand** (CONFORMANCE.md, *Refused permanently*,
  2026-10-12). Quirk 2, a sequence diagram that a later class line would
  turn into a class diagram, stays a refused sequence diagram, and so does
  quirk 4, `autonumber -1`. So a source is not handed over when a message or
  a participant comes before its first class line (pop25013's 1278, 1279
  and 1282), or when it holds `autonumber -1` (0905). Examples: `leaves
  quirk 2 a refused sequence diagram`, `leaves quirk 4 ...`.
- **Every line has to be class syntax**, as the class factory requires. The
  source is parsed as a class diagram, and a line that is no class syntax at
  all (`...`, `component X`, `[A]`) leaves it to the other hand-overs. A class
  command this slice does not draw yet (`skinparam`, `hide`, `note`, a
  `package` or a `rectangle` with a body, `left to right direction`...) is
  still class syntax and is refused by name. So is a bracketed link style the
  class grammar's `LINE_STYLE` does not take (`[red]`, `[#red;#blue]`): pop25013's
  0443, 0539 and c0312 are DESCRIPTION to 1.2026.10. Measured: 50 sources of
  the C4 and description controls that an earlier hand-off took, 38 of them
  DESCRIPTION to 1.2026.10; this rule keeps all 50 on master's path, byte for
  byte. It is also what leaves C4 and state sources to their own subsets: an
  element `rectangle "A" <<system>> as a`, a `[*]` or a `state` line is no
  class syntax, though C4's `a -->> b` and a state's `A : text` are. Where
  every line is class syntax the source is CLASS, even C4-shaped: two
  `rectangle "B" <<boundary>> as b { }` and `b -->> c : uses` are CLASS to
  1.2026.10 (measured), and so is the jar's `HideShow002_Test`, classes
  inside a `rectangle`.
- **An empty class page needs a title, a legend, a caption or a skinparam.**
  A source whose only refusal is that it has no participant is handed over
  only then (C8a added the caption and the skinparam). 1.2026.10 reads any
  block with a line that is not a comment as a class page (probed: a header, a
  footer, `scale`, `hide footbox`, `<style>` and an unknown skinparam each
  draw one); those others stay the sequence subset's refusals, and a block
  of comments alone is the welcome page.

**G4.** The arrow's lexemes are `CommandLinkClass.getRegexConcat`'s
(`CommandLinkClass.java @ a00eddaf`): a decoration from
`LinkDecor.getRegexDecors1`, a body, an optional bracketed style, a
direction, an optional second style, a second body and a decoration from
`getRegexDecors2`. A `.` in either body draws the link dashed 7,7; `-` and
`=` draw it solid, 1 wide (`A => B : x`, measured). The decorations of this
slice and their `LinkDecor`: `<|` and `^` EXTENDS, `*` COMPOSITION, `o`
AGGREGATION, `x` NOT_NAVIGABLE, `}` CROWFOOT, `<` and `>` ARROW, `#` SQUARE,
`+` PLUS (`LinkDecor.java @ a00eddaf`).

## The .dot text

**T1.** The graph text is the description diagrams' (12 T2): the same
header, `nodesep=0.486111;ranksep=0.833333;` (35 and 60 px), fixed-size
`shape=rect` nodes with empty labels, `minlen=0` edges first, color ids
from 6, 4 per link, and each label an empty fixed-size table. Every
decoration is drawn after layout: each edge is `arrowtail=none,arrowhead=none`
(c2-w02, c2-w03, c2-w04).

**T2. Entity order.** Classes are numbered in the order they are created:
declared classes first, then each class a link names for the first time,
its left end before its right (c2-w06: `class Car` takes 6, then `Driver`,
`Wheel`, `Person`).

**T3. One class or none: no dot.** A page whose only entity is one class at
the top level is drawn without a dot run, and a page with none is drawn
empty (`GraphvizImageBuilder.buildImage`, `:210-221 @ a00eddaf`;
`EntityImageDegenerated`). Measured: 82 of the census's 301 class sources
make no `-Tsvg` call, every one of them with zero or one entity.

**T4. `together`.** A top-level `together { }` block writes its classes,
after the top level's other nodes, inside `subgraph cluster2t0 { }`: the root
cluster, whose id is 2, then `t` and the block's count (`Cluster.printTogether
@ a00eddaf`; c2-w56). One block at the top level is measured; a nested or a
second block is refused by name. A `[hidden]` class link is an ordinary edge
that is never drawn, not `style=invis` (c2-w56).

**T5. Unlinked classes.** Three or more classes no link touches are joined
by Svek's invisible edges, as a description diagram's are (12 S14; c2-four).

## The page

**S1. The class box** (c1-one, c2-w14). A rect with corner radius 2.5,
stroked 0.5 in `#181818` and filled `#F1F1F1`. Its header is 32 high:
the spot, 26 wide (a circle of radius 11 at 4 from the left and 5 from the
top), then the name, 3 in from each side, centered in the 32 at the 14 pt
line height. Then two compartments, fields and then methods, each a line
from 1 inside the box's left to 1 inside its right, then its members, each
one line high, 6 in from the left, with 4 above and 4 below. Both
compartments are drawn when empty, so an empty class is 32 + 8 + 8 = 48
high. The box is as wide as the widest of the header and the members with
their 6 a side. When the members make it wider than the header, the spare
width is shared as `HeaderLayout` shares it: h2 = min(26 / 4, spare * 0.1)
and h1 = (spare - h2) / 2, the spot moved h1 right and the name h1 + h2
(c1-wide-member). On a page laid out by dot, a box reaches the drawing's
extent from 1 above and left of its corner to its far corner, 1 further than
a description rectangle's (every c2 page's size).

**S2. Fields and methods.** A member containing `(` or `)` is a method;
any other is a field (`BodierLikeClassOrObject.isMethod @ a00eddaf`).
Fields go in the first compartment and methods in the second, each in
source order. `A : member` adds to A, creating it if it is new.

**S3. The spot's letter** is the outline of the glyph, written as a `<path>`
of `M`, `L` and `Q` commands filled `#000`, not as `<text>`
(`DriverCenteredCharacterSvg.java:78-86 @ a00eddaf`). Over the census's
665 spots, a letter's path less its circle's center is the same glyph to
within 0.001 wherever it is drawn: rounding to 3 places. Each offset is a
whole number of 64ths, Java2D's fixed point for an outline (c1-one: the `C`'s
first point is -13/64, 431/64 from the center). The jar adds it to the
position in doubles and rounds the sum once, so burl does the same; a table
of offsets already rounded to 3 places is off by up to 0.001 where the
center has a fraction. A class's spot is a `C` in a circle filled `#ADD1B2`
and stroked 1 in `#181818`; other keywords' letters and colors are S13's.

**S4. One class alone** (c1-one): the box at 7, 7, and a page 7 + the box +
7 each way, then the margin of 5 and the `(int)(x + 1)` of every page. Every
class page is wrapped in its chrome as a description page is (12 S42, since
PAGECHROME: a legend that is no table, a header, a footer and a caption).
That size is where the page starts, not where it ends
(`TextBlockExporter.calculateFinalDimension`, the `minDim` of
`SvgGraphics.java:141-146 @ a00eddaf`): every shape the jar then writes
grows it through `SvgGraphics.ensureVisible`, to `(int)(x + 1)` and
`(int)(y + 1)` of the shape's far point, and a text's far point is the end of
its baseline (`SvgGraphics.java:744-745`: `x + textLength`, `y`). A class box
and a diamond write nothing outside their block, so their page is the block's.
A circle's block is its 18 by 18 node alone and its name is drawn below it
(S28; `EntityImageDescription.drawU`'s `hideText` arm, the block being
`calculateDimensionSlow`'s `asSmall`), so one circle alone, `circle A` or
`() A`, is a 38 by 38 page grown to 38 by 48 by its name's baseline at 47.966
(lone-circle, lone-circle-sign), and a name wider than the page grows it to
the right too, while the text keeps the `x` left of 0 that centring gave it
(lone-circle-long: `LongerNameHere`, 118.174 wide at -43.087, a page 76 wide).
The name is measured where the page's chrome moved it (lone-circle-title-long,
76 by 89; lone-circle-legend-left, 81 by 92). Measured 2026-12-12 on
`dcefa489` for plan 2216's CLASS-LONECIRCLE, with 28 lone-element fixtures
(`lone-*`): every keyword that draws a class box, a diamond and a circle in
both spellings are drawn alone as the jar draws them; an object, a map, a
json, and a circle or `()` with more than a name are refused by name.

**S5. Decorations** (c2-w02, c2-w03, c2-w04, c2-w46, c2-w47). Each is drawn
with its tip on the path's end, turned along the path's end tangent, and
pulls that end of the path back by its length (`SvekEdge.getExtremitySimplier`,
`Extremity*.java @ a00eddaf`). Every outline is stroked 1 in `#181818`
with a miter join, except the square's 1.5.

| lexeme | drawn | length |
|---|---|---|
| `<|`, `|>`, `^` | a triangle, 18 long and 6 either side, unfilled | 18 |
| `*` | a diamond, 12 long and 4 either side, filled `#181818` | 12 |
| `o` | the same diamond, unfilled | 12 |
| `<`, `>` | an arrowhead: tip, 9 back 4 either side, a notch 5 back; filled | 5 |
| `x` | two lines, a cross 4 either side, centered 9 back | 8 |
| `}` | three lines from 8 back: to the tip and 8 either side of it | 8 |
| `+` | a circle of radius 8, centered 8 back, filled white, and a plus through it | 16 |
| `#` | a square, 10 a side, centered on the tip, filled white, stroked 1.5 | 5 |

**S6. A link's paint.** Solid and 1 wide in `#181818`; a `.` body dashes it
7,7. `[bold]` makes it 2 wide, `[dashed]` dashes it 7,7, `[dotted]` 1,3,
`[thickness=N]` makes it N wide, `[#c]` colors it, `[plain]` changes
nothing, and `[hidden]` leaves it undrawn (c2-w60 to c2-w64). An inline
color after the far end, `#line:red;line.bold;text:red`, colors the path,
widens it and colors the label (c2-w65).

**S7. A label's glyph.** A label beginning `<` or ending `>` is drawn with a
filled triangle before its text, pointing along the link toward its first
end for `<` and its second for `>` (c2-w06). It is `TextBlockArrow2`
(`klimt/shape/TextBlockArrow2.java @ a00eddaf`): a block as wide and as high
as the font size, so 13 at a label's 13 pt, holding a triangle whose corners
are (int)(size * 0.8) / 2 = 5 from its center, its tip along the link's
direction and the others 4/5 of pi either side. The center is 5 in from the
label block's own left, with no margin, and half the font size down from
the top of the line. The text follows the block and its 1 of margin. The
glyph is part of the size dot gets: `drives >` is 36.881 + 13 + 2, which
dot gets as 51.

**G5. A member line** (c3-mods). The modifiers are removed wherever they
stand on the line and the rest is trimmed, before the visibility is read:
`{static} -s1`, `-{static} s2`, `- {static} s3` and `x {static}` draw
`s1`, `s2`, `s3` and `x`, the first three with a private icon. `-- not a
sep` and `~~tilde` keep their first characters, since the second repeats the
first (`VisibilityModifier.java:212-236 @ a00eddaf`). `{method}` and
`{field}` choose the compartment over the `(` rule of S2: `{field} A field
(despite parentheses)` is a field (c3-w11). `*`, the jar's mandatory mark,
is refused by name.

**S8. Member icons** (c3-w12, c3-icons-all). When any member of a
compartment has a visibility, the compartment's text moves 14 right
(`circledCharacterRadius + 3`), and each member with a visibility gets an icon
block 11 square, at the compartment's left (6 in) and at (row's height -
11) / 2 + 2 below the top of its row; a row is as high as its text. In the
block, stroked 1:

| mark | shape | at | stroke | method fill |
|---|---|---|---|---|
| `-` private | a 6 x 6 square | 2, 2 | `#C82930` | `#F24D5C` |
| `#` protected | a diamond 8 wide and 8 high | 1, 0 | `#B38D22` | `#FF4` |
| `~` package | a triangle (4, 1) (0, 7) (8, 7) | 1, 0 | `#1963A0` | `#4177AF` |
| `+` public | a circle of radius 3 | center 5, 5 | `#038048` | `#84BE84` |

A field's icon is unfilled (`fill="none"`), a method's filled. The diamond
and the triangle are polygons with a miter join.

**S9. A class's visibility** (c3-w16, c3-xmi0000_class). `-class`, `#class`,
`~class` and `+class` draw that icon in the header, filled as a method's is, between
the spot and the name: the name's column is the icon's 11, then the name,
with 3 either side of the pair. The icon's block is 15 high (11 and 4 above
it) and centered against the name's line height, so in a header 32 high
the block's top is 12.5 below the header's: the square's top is at 14.5.

**S10. Modifiers** (c3-w18, c3-mods). `{static}` and `{classifier}`
underline a member, `text-decoration="underline"`; `{abstract}` sets it in
italic, `font-style="italic"`, written before the underline when both
apply.

**S11. Separators** (c3-w19, c3-sep-titles, c3-sep-icons). One separator
line in a body draws the whole body as blocks in source order, with no
fields and methods split, cut at each separator (`BodyEnhanced1.java:122-186
@ a00eddaf`). The first block gets the header's plain line; a body that
opens with a separator has an empty first block, 8 high. Each block is a
compartment of its own for S8's icon column. A block under a separator with
no title: its line at the block's top, members from 4 below it, 4 below the
last. With a title (the text between the marks, trimmed, when there is any):
the line 9.534 below the block's top (half the 14 pt line height), members
9.534 below the line, and the title's baseline 4.932 below the line,
centered on the box; the line runs from 1 inside the left to the title and
from the title's end to 1 inside the right. A title asks the box for its
width + 8. Lines: `--` 1 wide, `__` 0.5, `..` 1 wide dashed 1,2, `==` two
lines 1 wide, 2 apart, the second inside the block.

**S12. Generic parameters** (c3-generic, c3-generic-link). `class Foo<T>`
writes `T` in 12 pt italic in a white box, stroked 1 in `#181818` dashed 2,2,
1 of margin inside and 1 outside it. The header asks for the box's width with
its outer margin, after the name. The box stands at x + width - its
outer width + 4 + 1 and y - 4 + 1, so it sticks out of the class's top
right corner. On a page of one class it does not change the page's size; on
a page laid out by dot its rect and its text count in the drawing's extent as
any rect and text do (c3-generic-link: the class at y 10.016, the text's top
at 6). The dot node is the class box alone.

**G6. Keywords, tags, `extends` and `implements`** (c4-kinds, c4-w25, c4-w30,
c4-w58, c4-w59, c4-ext; `CommandCreateClass` and
`CommandCreateClassMultilines.manageExtends @ a00eddaf`). `abstract class` is
`abstract`, and `static class` is a class. Every declaration sets the class's
visibility, so one without a mark clears it. `$tag`s change nothing drawn.
`extends B, C` and `implements B, C` each make, for each name in order, the
class it names if it is new, then a link from it to the declared class: an
extension head at its end, length 2, no label. The new class is an interface
after `implements`, or after `extends` on an interface, and a class
otherwise. The link is dashed 7,7 when an interface is implemented by
something that is not one. So `class A extends B` draws as `class A` then
`B <|-- A`, and `class A implements B` as `class A`, `interface B`,
`B <|.. A` (c4-ext). A name with a dot in it is refused by name (plan 2216
C6), and so is a declaration with a color, a URL or nested generics.

**S13. Each keyword's spot and name** (c4-kinds, c4-xmi0003_class). One box
for every keyword; they differ by the spot and the name's slant
(`EntityImageClassHeader.java:92-106, 230-261`, `plantuml.skin:247-281`):

| keyword | letter | color | keyword | letter | color |
|---|---|---|---|---|---|
| class, static class | C | `#ADD1B2` | protocol | P | `#F1F1F1` |
| abstract | A | `#A9DCDF` | struct | S | `#F1F1F1` |
| interface | I | `#B4A7E5` | exception | X | `#D94321` |
| enum | E | `#EB937F` | metaclass | M | `#CCCCCC` |
| annotation | @ | `#E3664A` | stereotype | S | `#FF77FF` |
| entity | E | `#ADD1B2` | dataclass | D | `#7E57C2` |
| record | R | `#FF8F00` | | | |

Protocol and struct have no spot color in the skin and take the box's fill.
The letter is filled `#000` on every one. An abstract class's and an
interface's name is italic. The letters' outlines are captured off the jar's
page for A-Z, 0-9 and `@` (c4-letters) and kept as 64ths, as S3's `C` is.

**S14. A stereotype** (c4-w39, c4-stereo, c4-named;
`StereotypeDecoration.buildComplex`, `HeaderLayout.java:68-125 @ a00eddaf`).
`<<label>>` writes `«label»` (one space each side is dropped) in 12 pt italic
above the name, with a margin of 1 left and right. The header is the spot's
26 wide, then a column as wide as the wider of the stereotype and the name,
each centered in it, then the generic box. Its height is the most of 32, the
stereotype's line plus the name's plus 10, and the generic box's. The stereotype
starts (height - stereotype - name) / 2 down, and the name directly under it.
`<< (L,color) label >>` replaces the spot's letter, and its color when one is
given, which may be `#RRGGBB` or a name. A blank label draws no line.
Several stereotypes, `<<a>> <<b>>` with nothing else between them (c8d-stereo2,
c8d-st-three, c8b-HideShow001-Test), draw one line each, in order, each centered
in the stereotype block (as wide as the widest and 2), stacked one under another,
so the stereotype's height is the sum of the lines'. `hide <<s>> stereotype` takes
away only the label `s` (c8d-st-hidefirst), `hide stereotype` every one
(c8d-st-hideall). A `hide` or `remove` by stereotype reaches a class through any of
its labels (c8d-st-elemhide, c8d-st-circle, c8d-st-circle-x). With several, a skinparam or a
`<style>` rule keyed by a stereotype and a spot `(L)` are refused by name: which
label a key follows is unmeasured (c8d-st-skin, c8d-st-spot).

**S15. `hide circle`** (c4-hide). Takes every class's spot away: the block is
then 0 by 0, the header is the name's line + 10 high (or the stereotype's and
the name's + 10), and nothing is shared out round a spot. Since C8b it is one
portion rule of S31.

**G7. A link's ends** (`CommandLinkClass @ a00eddaf`). Each end may carry a
qualifier in brackets with a space each side, a quoted cardinality and a
`/role`, in that order outward from the arrow on the tail's side and inward on
the head's. An `UP` or `LEFT` link swaps its ends with its classes, so the
tail is always dot's tail.

**S16. Cardinalities** (c5-w05, c5-p-card, c5-p-card1, c5-p-card2,
c5-p-cardlabel; `SvekEdge.appendLine`, `solveLine`, `manageCollision`). Each is
its lines at 13 pt, centered, with no margin; dot gets an empty table its size,
truncated, as `taillabel` (the next color id but one after the edge's) and
`headlabel` (the one after that), after the label. A lone `*` is plain text.
dot's placement is read back by the table's minimum corner. Then, for each
link in order and each class in order, a cardinality that overlaps that class
widened by 8 on every side moves away along the line from the class's center
through its own: by the least of 0.1, 0.2, 0.4, ... times that line that
clears it, then five halvings between it and the last that did not, and the
midpoint of the final pair (`PositionableUtils.moveAwayFrom`). It reaches, for
the drawing's extent, from its x to its end and from 1.5 below its baseline up
its line's height (`LimitFinder.drawText`; no `+ 1`, unlike a label, whose
margined block draws a `UEmpty`).

**S17. A label's visibility** (c5-w17, c5-p-labelvis). A label whose first line
is longer than 2, starts with `-`, `#`, `~` or `+` and whose second character
differs loses that mark (the rest is trimmed) and draws that visibility's icon,
hollow, before it: an 11 square with 1 of margin after and 2 above, centered on
the text (`LinkArg.build`, `SvekEdge.addVisibilityModifier`). A `*` mark is
refused by name, and so is a mark with a `<` or `>` glyph. Every class's
polygon icon (protected's diamond, package's triangle) counts in the extent 10
wider each way, as any polygon does (c5-w17: `#fff` reaches 3 left of its box).

**S18. Roles** (c5-w86, c5-p-role, c5-p-role2; `RoleLabels`,
`SvekEdge.marginsForRole`, `SvekNode.appendHtml`). A role is a block like a
cardinality, with a mark's icon before it, hollow as a field's. Its class takes
a margin of `ceil(width) + 2` on its left and right, which makes its dot node
a plaintext table: an empty cell each side of the box's cell, port `h`, filled
in the node's color, written as Java prints the doubles, with a blank line
after; links to it name `:h`, and it is read back by that cell. dot gets the
role's table where its end has no cardinality, and the role is drawn where
the table lands, after the collision move. Beside a cardinality, the role is
mirrored across the line where it leaves its class (the sample nearest the end
at least 15 away gives the direction), 2 clear of the path's samples; when
that place overlaps either class, the cardinality or the path (samples within
2), it takes the free place on a 2-step grid within 30 of the end nearest the
mirrored ideal, sliding along the line counted once and moving off it twice.
The path's samples are the control points of each cubic halved until it is
flat to 0.5 squared and its controls within 4 (`DotPath.sample`). A role at a
decorated end is refused by name: the jar may place it against the path its
decoration pulled back, and that is unmeasured.

**S19. Qualifiers** (c5-w81, c5-qualified001, c5-qualified002, c5-p-qual,
c5-p-qual2; `svek/Kal.java`, `SvekNode.fixOverlap`, `LineOfSegments`,
`EntityImageClass.getKalWidth`). A qualifier is its text at 14 pt in a box 4
wider and 2 higher, filled `#F1F1F1` and stroked 0.5 `#181818`, text at 2, 1.
On a link of length 1 it hangs right of the tail and left of the head; on a
longer one below the tail and above the head. Its class takes that much margin
on that side, and is at least 1.3 times as wide as the larger of its
qualifiers above and below, side by side. The box is placed at its end of
dot's path: right, the box's left edge at the end, centered on it; left, its
right edge 0.5 past it; below, its top at it, centered; above, its bottom 0.5
past it. Those below and those above each class, each 5 wider each side, are
spread apart where they overlap, from the right, and moved back so their mean
is unchanged; a tail's qualifier that moves takes its path's start with it. An
end's decoration moves past its qualifier by the box's size, and the path's end
moves by that and the decoration's length together; an undecorated end does
not move. A link draws its path, its decorations, its label, its cardinalities
and roles, then its tail's qualifier and its head's. A widened box reaches, for
the extent, 1 short of its far side or its natural width, whichever is more.
A path counts in the extent as drawn, its ends pulled back by their
decorations, control points and all (`LimitFinder.drawDotPath` over the
`DotPath` that `SvekEdge` has moved; C9 found it on c9-w69, whose ported
links' pulled control points set the page's left edge; every earlier
fixture draws the same either way).
**G8. Packages and qualified names** (c6-w40, c6-w43, c6-w44, c6-w76-c6-w79,
c6-w82, the group2938 sources, c6-namespaceseparatorcolon001;
`CommandPackage`, `CommandNamespace*`, `CommandNamespaceSeparator`). A
`package` or `namespace` block makes a package below the open one, and the
classes declared or first named in it are its own. A name with the separator
in it (`.` until `set separator` names another, nothing after `none`; quoted
names too) is from the top: each word but its last is a package, made where
new, and the class is drawn as its last word. After `!pragma
useIntermediatePackages false` the words but the last make one package, its
label the words as written, and the packages they would have made take their
ids but are not drawn. A package's label is its word, or what `as` gives; a
word-made label is drawn as written (`App\Entity`). A `namespace` may carry a
color, drawn as a package's is (c8d-ns-nscolor). Names are read as
`CucaDiagram.quarkInContextSafe` reads them (a00eddaf; c8d-ns-*): a name that
starts with the separator (`.B`) is from the top (c8d-ns-top); a name the separator
cuts is from the top when its first word is a package at the top (c8d-ns-absdot),
and from the open package otherwise (c8d-ns-reldot). One whose first word is a
class at the top is refused by name, as the jar's "Not a package" error. A bare name in a
link, a member line or a note is the one class of that name when exactly one class
or package is called that (c8d-ns-reuse); otherwise, and always in a declaration
or `extends`, it is the class of that name in the open package, made there when
new (c8d-ns-ambig, c8d-ns-decl). With `set separator none`, the first class of the
name anywhere.

**S20. A package's frame** (c6-p-one, c6-p-two, c6-p-ns, c6-p-dots,
c6-w82). Each package is a dot cluster in the description's form (12 S13),
its title table as wide as its title and as high as it less 5, both
truncated, and its frame is dot's cluster. Ids: each package from the top
down takes 4, then its own classes one each, then its own packages; the
top-level classes come last. Unlinked classes are arranged in a grid (12 S14)
per package, packages first, then the top level. A single class in a package
is laid out by dot. Frames are drawn first, outer first, then the classes in
id order. The title is its label in bold at 14, after a visibility's icon,
filled as a method's, in an 11 by 15 block with 4 above (`ClusterHeader`).

**S21. Package shapes** (c6-p-styles, c6-p-vis, c6-group2846-bug). Over the
frame: the folder (the default), a tab as wide as the title and 6, as high as
it and 6, slanting out 7 at its foot, round corners of 2.5, stroked 1.5 in
black, title at 4, 2; the rectangle, round corners of 2.5, title centered 2
down; the frame, a rectangle with a title corner as wide as the title and 10
and as high as it and 3, cut 10, title at 3, 1; the node, a box 10 deep, title
centered less 4, 13 down; the database, caps 10 high, title centered 22 down.
All but the folder are stroked 1 in `#181818`; a colour fills any of them, and
a mark's icon takes the shape's stroke. The node's table is 60 wider and 5
higher, the database's 15 higher. For the extent, the database and the node
reach 10 more right and below, the node's polygon 10 more each side, and a
frame at least 25 wider than its title does not count its title (`BigFrame`
draws it as a `SpecialText`, which `LimitFinder` ignores).

**S22. A link to a package** (c6-group2846-dollar-sign-code). A link end that
names a package and no class is that package: the cluster gets a point,
`zaent` and the package's number among the classes and packages made, as the
state subset's are (plan 1355 S4), and the path is clipped at its frame
(`DotPath.simulateCompound`). A cardinality, role or qualifier there is
refused by name. A `package a.b {` line numbers `a.b` when it runs and `a`, made on
the way, after everything else (`gotoGroup` makes only the package it opens;
c8-w42: `foo1.foo2` is `zaent0001`); a link that ends on such a package is
refused by name, its number unmeasured.

**G9. Notes** (`CommandFactoryNoteOnEntity`, `CommandFactoryTipOnEntity`,
`CommandFactoryNoteOnLink`, `CommandFactoryNote @ a00eddaf`). `note SIDE of X`
(top, bottom, left, right), `note SIDE` on the class declared last, `note "text"
as N` or `note as N` with a block, `note SIDE of X::member` with a block, and
`note [SIDE] on link` on the link written last, each with an optional `#colour`
and either `: text` (cut at `\n`) or a block up to `end note`, its lines
trimmed. A member's note in one line is refused by name, as the jar errors on
it. The hand-off takes a refused `note` line as class syntax; a message or a
participant before it still keeps the source a sequence diagram (quirk 2:
pop25013's af4e67b4_kw_src_70 and fd5bc083 0799).

**S23. A note on a class** (c7-p-right1, c7-p-sides, c7-p-float, c7-w20,
c7-group2938-stereotype-and-note). A note is a node, made where its line is,
its lines at 13 pt with 6 left, 15 right and 5 above and below, filled
`#FEFFDD` (or its colour), stroked 0.5, its fold 10. Its link is dashed and
runs from the note on the left and top, to it on the right and bottom; left
and right are of length 1, top and bottom 2. A note whose only link joins it to
a class, and which dot routed as one curve, draws no link: its outline points
along it instead, as the state subset's notes do (plan 1355 S7;
`isOpalisable`). Any other note is drawn plain with its links.

**S24. Notes on members** (c7-group2814-*, c7-w22, c7-w23, c7-p-member). Every
member note on one side of one class joins one node (`EntityImageTips`), made
at the first with an invisible link of length 1 from the class (right) or to it
(left); a second note on a member replaces the first in place. The node is as
wide as its widest note and as high as its notes with 10 after each; each note,
stacked in order, points from half-way down its side to its member's row: the
row whose text `BodierAbstract.matchScore` scores lowest, at the text's end for
a note on the right and its start for one on the left, at the row's middle.
Member modifiers are taken with the whitespace after them (`{abstract}\s*`;
a C3 fix, c7-w22).

**S25. A note on a link** (c7-p-onlink, c7-w24). The note, with 5 of padding
each way, is the link's label; beside a label it is merged with it, left or
right of it centred, or above or below it centred, and drawn after the text
unless it is left or above. Its outline is at the padding, its size truncated,
outline and fold stroked alike (as the state subset's, plan 1355 S7).

**S26. Skinparams** (c8-w13, c8-w42, c8-w53, c8-w54, c8-w71,
c8-group2936-*, c8-group2995-skinparam-wrap-width,
c8-group2814-stereotype-colors, c8-p-arrowext, c8-p-arrownote, c8-p-seps; and
the skinparam pages c8-include_*, c8-pop-h514, c8-pop-r1283). A class page
draws an allowed list of keys, normalised as the shared reader does; any other
key, and a stereotype on a key that takes none, is refused by name:

- `classBackgroundColor` and `classBorderColor`, each with an optional
  `<<name>>` read before the plain key, fill and stroke the box; the border
  colour also strokes every separator. A `<<name>>` with spaces inside it
  matches no stereotype (c8-w54: `stereotypeCBackgroundColor<< Foo >>` does
  nothing).
- `stereotypeCBackgroundColor[<<name>>]` fills a `class`'s spot, not another
  kind's; a spot colour the class names wins.
- `classStereotypeFontColor[<<name>>]` and `classStereotypeFontSize[<<name>>]`
  set the stereotype line's ink and size.
- `arrowColor` (and `classArrowColor`) strokes and fills every link that names
  no colour of its own, note links and `extends` links among them; a named
  colour wins, `#181818` included (probed).
- `noteBackgroundColor` fills every note that names no colour, and with
  `<<name>>` a note whose line names that stereotype, as the lines read so far
  set it (`Colors.applyStereotypeForNote` at the note's line); the
  stereotype is not drawn, and `note SIDE of X <<name>>` is read for it.
- `classAttributeIconSize 0` draws no visibility icon: a member keeps its mark
  in its text, as written and as no creole (`#field2`, `~method1()`). 10 is the
  default; any other size is refused, and so is a class's own mark with 0
  (the jar moves its name 1 further right, unmeasured).
- `packageStyle rectangle` (or `folder`, `package`) shapes each package no
  stereotype shapes, stroked as a package (black, 1.5); a `packageStyle`
  written after a package is refused by name (`USymbols.fromString` reads it
  at the `package` line).
- `wrapWidth` cuts a package's title greedily at its spaces (the description
  subset's `EntityImage.wrap`), each line centred on the widest. A class's
  line wider than it, a note, and any text on a link are refused by name
  under it, unmeasured.
- `groupInheritance 1` is unset (c8-w71); more merges inheritance arrows,
  refused by name for plan 2216 C8a2.
- On a page with no class, link, package or note, 1.2026.10 draws the same 16
  by 16 page whatever these say, so they are taken and do nothing there:
  `defaultTextAlignment`, `packageTitleAlignment`, `maxMessageSize`,
  `rectangleStereotypeFontSize`, `arrowFontColor`, `arrowFontSize` and
  `sequenceMessageAlign`. On any other page they are refused by name.

**G10. Circles, diamonds, lollipops, association classes and member links**
(`CommandCreateClass`, `CommandLinkLollipop`, `CommandLinkClass @ a00eddaf`).
`circle a` or `() a`, and `diamond d` or `<> d`, with a name alone; more on the
line is refused by name. `x ()- C` and `C -() x` hang a lollipop named `x` on
the class `C`, which must exist: a new leaf made then, with a plain link of the
body's length, one longer when `C` already has two lollipops on links of length
1; `))-` and `-((`, half a lollipop, and a label on its link are refused by
name. `(A, B) .. C` and `C .. (A, B)` make an association class (below). A
link end `Class::member` names the member's port; a line that, with the
`::member` parts taken off, is no link stays a member line (`A : std::vector`).

**S27. Member ports** (c9-w69, c9-p-memlink). A class a link ends on through
its members is dot's plaintext table in its color: one row per port at its row
(`BodierAbstract.matchScore` picks the row), each gap before it and the rest
their own rows, every height the int part of what is left, and a blank line
after it. A port is `p` and the md5 of the member as written; the edge names it
(`sh0006:p...->sh0007:p...`), swapped with its ends for an inverted link.

**S28. Circles** (c9-component-01, c9-p-circle). dot's node is an 18 by 18
rect; the circle is radius 8 about its middle, `#F1F1F1`, stroked 0.5, its name
at 14 centred 8 below the node (`EntityImageDescription` with
`USymbolInterface`), its name's text reaching its own width for the extent
(drawn through `UGraphicStencil`; a lollipop's too; c8b-w01). A circle with no
element joined to it by two links and no visible link of length 1 is shielded
(`getShield`; measured in C8b on c8b-w01): dot's shielded node, its margins its
name's width less 18 (at least 1), halved, each side, and its name's height (at
least 1) above and below, as Java float sums.

**S29. Diamonds and lollipops** (c9-w52, c9-p-diamond, c9-p-diamondkw, c9-w45).
A diamond is dot's 24 by 24 diamond, drawn as its four points, `#F1F1F1`,
stroked 0.5, with no name (`EntityImageAssociation`). A lollipop is dot's
circle 10 across, drawn radius 5, stroked 1.5, its name at 14 centred right
under it (`EntityImageLollipopInterface`).

**S30. Association classes** (c9-w50, c9-w51, c9-p-assoc3).
`Association.createNew`: the link A-B (a plain one of length 2 when there is
none) gives way to A-point, with its label and A's cardinality, and point-B,
with B's, each its length and style; then point-C (`C .. (A, B)`: C-point), of
length 2 when A-B was of length 1, otherwise 1, in the association's body. The
point is dot's circle 4 across, drawn radius 2 filled `#181818`, made after C.
A second association on one pair, `(A, B) .. (C, D)`, a label on the line, and
an A-B link with a head, a direction, a role or a qualifier are refused by
name.

**G11. Hide, show, remove, restore and direction** (`CommandHideShowByVisibility`,
`CommandHideShowByGender`, `CommandHideShow2`, `CommandRemoveRestore`,
`CommandRankDir @ a00eddaf`, tried in that order). `hide|show VIS[, VIS]...
members|fields|methods` (VIS: public, private, protected, package); `hide|show
[GENDER] [empty] members|fields|methods|circle|stereotype`, GENDER a keyword
(`class`, `interface`, ...), `<<s>>`, or a class's name (for `methods`, any
name: `byClassName`, which makes the name first, so a class declared later by
it takes that line's place among the classes, c8b-HideShow004); `hide|show
WHAT` and `remove|restore WHAT`, WHAT a name (`*` a glob), `<<s>>`, `$tag` or
`@unlinked`; `left to right direction` and `top to bottom direction`. A word
that names no class does nothing (`hide unlinked`, `hide footbox`). A page
whose only lines are these (or S26's) is a class page (G1); a `hide` before a
sequence message keeps the source a refused sequence diagram (quirk 4).

**S31. Portions** (c8b-w26-w28, c8b-w31, c8b-w33, c8b-w36, c8b-HideShow004,
c8b-pop-*). Each rule is `(gender, portion, show)` in source order, and a
class shows a portion unless the last rule reaching it hides it
(`showPortion`). `members` is fields and methods; `empty` narrows a rule to
classes with no fields (or methods) to display, and `empty members` is one
rule for each. A hidden compartment is not drawn and takes no room. A
visibility hide takes those members out of their compartment
(`hideVisibilityModifier`), before `empty` counts. The stereotype portion is
read per label (`isStereotypeLabelShown`): a rule with no gender, or with
`empty`, reaches every label; one by `<<s>>` only that label, compared with
its guillemets; one by kind or by class none.

**S32. Removing and hiding classes** (c8b-w08, c8b-w29, c8b-w32, c8b-w34,
c8b-w37, c8b-pop-h815). One rule for every `CucaDiagram`
(`PlantUML::ElementFilter`; the component path's 12 S34 reads the same jar
rule): each `remove` or `restore` and `hide` or `show` line in source order,
the last that applies deciding (`HideOrShow.apply`), matched by `$tag`, each
stereotype label for `<<s>>`, `@unlinked` (no visible link to a class not
removed by a rule other than `@unlinked`), or the class's name, `*` a glob. A
removed class and its links leave dot; a hidden one stays laid out and
neither it nor its links are drawn. A note with one link follows its class. A
page `remove` leaves with one class is still laid out by dot.

**S33. Direction** (c8b-w49, c8b-w84, c8b-w70). `left to right direction`
writes `rankdir=LR;` to dot, after `searchsize`, as the description subset
does (12 T15); the last direction line wins.

**S34. A declaration's own colours** (c8c-w66, c8c-w67; `ColorParser @
a00eddaf`). After a class's name, before its `{`: `#back`, then `;`-separated
`back:c`, `line:c`, `text:c`, `line.bold`, `line.dashed`, `line.dotted` and
`line.STYLE:c`, or `#back ##[STYLE]line`. The box is filled with `back`; its
border and its plain separators are stroked with `line`, 2 wide for `bold`, 1
dashed 7,7 for `dashed`, 1 dashed 1,3 for `dotted`, and its own 0.5
otherwise; the name is drawn in `text`. A gradient (`a-b`, `a|b`, `a/b`,
`a\b`; c8c-w55, c8c-w68) and any other part (`header:`) are refused by name.

**S35. `<style>`** (c8c-style-stereotype-color,
c8c-style-class-stereotype-size, c8c-package-maximum-width). Read by the
shared `PlantUML::StyleSheet` as the sequence page reads its own: each
element's query (`root element classDiagram` and `class`, `arrow`, `note`,
`package`, each with every stereotype on the page; and `root document
classDiagram` with the page's title, header, footer, caption and legend),
every property it does not draw refused by name. Drawn: a class stereotype's
`FontColor` and `FontSize` (`... class stereotype`, the stereotype's own rule
first), and a package's `MaximumWidth`, which cuts its title as `wrapWidth`
does (S26). A stereotype colour or size, or a package wrap, set by both a
style and a skinparam is refused by name, their precedence unmeasured. A
`root` block is S37's, and the page's and its chrome's properties S38's.

**G12. `page`** (`CommandPage @ a00eddaf`; c8-w57, c8a2-w57-nopage).
`page R x C` (`page`, digits, any `x`s and spaces, digits) is a class line.
1.2026.10 reads it only in `PngSplitter`, which cuts a PNG into R by C
tiles, so an SVG draws nothing for it: c8-w57's SVG and dot text with and
without its `page` and `skinparam page*` lines are the same but for the
lines' numbers. A zero is refused by name, as the jar refuses it when the
command runs. `skinparam pageMargin`, `pageExternalColor` and
`pageBorderColor` are drawn as nothing too (S26).

**G13. `newpage`** (`CommandNewpage @ a00eddaf`; c8b-pop-h403, c8b-pop-h762,
c8d-np-*). 1.2026.10's `-tsvg` writes the first page alone, and nothing after the
first `newpage` changes it: a later `hide`, skinparam, link to a first-page class or
second `newpage` draws the same bytes as the first page by itself (c8d-np-two,
c8d-np-later-hide, c8d-np-skin-first, c8d-np-ref, c8d-np-twice). A later line the
class factory does not take is an error (rc 200), so the later pages are read as a
class diagram of their own, and its first refusal is the diagram's, on its line. A
titled `newpage` and one inside a block are refused by name, unmeasured.

**S36. `groupInheritance`** (c8-w72, c8-w73, c8-w74;
`DotData.removeIrrelevantSametail`, `EntityImageProtected`, `Neighborhood`
and `SvekResult.drawU @ a00eddaf`). `skinparam groupInheritance N`, N above
1 (1 or less, or unset, merges none). A class with N or more extension links
(`A <|-- B`, its triangle at the class) is grouped: each of those links is
written with `,sametail=ent<uid>` after its other attributes, uid the class's
number among the classes, links and packages in the order they were made
(`ent0004`), and is drawn with no head. The class's dot node is 40 bigger each
way and its box is drawn 20 in from its corner. Right after the box, one
triangle is drawn: its tip where the line from the box's centre to the point
its links leave from crosses the box's top, bottom, left or right edge, tried
in that order; its base 20 back along that line and 14 wide, stroked 1 in the
arrow's `#181818`, no fill; then a stroke from the base's middle to that
point. Refused by name, unmeasured: a `|>` or `^` head, a grouped link with
a direction, a label, an end's text, a port or a package end, a grouped
class with other links, a hidden one, one with a shield or ports, links
leaving from more than one point, and `arrowColor` with grouping.

**S37. A `<style>` root theme** (c8c-dark-theme-stereotype,
c8c-generic-dark-theme, c8a2-root-kinds, c8a2-root-bg-only). A `root { }`
block's `BackGroundColor`, `LineColor` and `FontColor` reach every element of
the page over its defaults: the canvas (with no rect) and every fill take the
background (a box, a spot, a generic's box, a protected method's diamond), a
fill of none stays none, a head filled with its link's color (`>`, `*`) takes
the line, every stroke the line, and every text and spot letter the font. Any
other root property is refused by name, and so is a root theme with a color a
skinparam, a class or a link sets, a note or a package (c8a2-root-note-pkg:
the jar draws them in another order), a title (c8a2-root-title: the jar
strokes a frame round it), a legend, header, footer or caption, or a link
head other than `<|`, `|>`, `*`, `o`, `<` and `>`.

**S38. The page's and its chrome's styles** (c8c-A0005). `document {
BackGroundColor }` is the canvas's color and a rect the page's size drawn
under everything else. Inside `document`, the title's, header's, footer's,
caption's and legend's own `BackGroundColor` fills the text's box, grown by
the title's padding 5 (the others have none) and drawn first in its group;
the legend's fills its rounded rect. The footer's `FontColor` and `FontSize`
draw its text, its block laid out at that size. Refused by name, unmeasured:
any other page or chrome property, a page fill with a chrome element that
writes no fill of its own (which may take the page's), a page fill with a
root one, and a fill on a chrome block with a monospace run or a padding.

**S39. A link from a class to itself** (c8e-sl-*, c8-w57). Svek writes it as
any other edge, `shN->shN`, and dot draws the loop; its path and head are
drawn as any link's. A lone class with such a link is laid out by dot, not
drawn alone (T3). Its label's margin is 6 each side, not 1
(`SvekEdge.addVisibilityModifier`), in dot's table, in where its text sits
and in what the page's extent counts. Refused by name, unmeasured: a label's
`<` or `>` on it (`SvekEdge` turns the glyph by the loop's start angle) and a
link from a package to itself.
A source the sequence parse refuses for a line break to Java's patterns
(U+0085, U+2028, U+2029) inside a line is not handed over (G1): the class
factory's `.` fails on it too and the jar errors, rc 200 (pop25013 ws
540-548, self-messages that S39 would otherwise draw).

**S40. An empty package** (c8e-ep-*, c8-w57's `net.foo`). A package or
namespace that holds no class and no package is not a cluster but one node,
`EntityImageEmptyPackage`, in its parent's cluster: it takes one id where a
cluster takes 4, in the same visit order (S20), and dot reads it among its
cluster's nodes in id order. The node is its title wide and at least twice
its title high, and 10 more each side. It is drawn among the classes in id
order as the folder S21 draws (its tab and title the same), stroked
`#181818` at 0.5 and filled `#F1F1F1`, the package title's style. A link to
it ends on that node, not on a cluster's point (S22). Refused by name: an
empty package with a color, with a shape other than the folder (a
stereotype's or `packageStyle`'s), with a mark, or under packages
`useIntermediatePackages false` leaves undrawn, and a note on a package (the
jar notes the package; burl would make a class of its name).

## Where burl differs

- A package drawn as a cloud (`<<Cloud>>`) is refused by name: its outline is
  a generated curve not yet read (c6-w41).
- A note whose text uses block creole (`<b>`, `<color>`, `<s>`, `<img:...>`) is
  refused by name until the shared `Render::BlockCreole` reaches this subset
  (c7-w21).
- Skinparams outside S26's list are refused by name; 1.2026.10 draws a key it
  does not know as if it were absent.
- A half lollipop and a link decoration `(` or `)` (c9-p-lolli) are refused by
  name, unmeasured.
- In C8b: a `hide`, `show`, `remove` or `restore` inside a package block, a
  portion hide on a class with separators, a hide of one class's portion where
  no class has that name, and a package all of whose classes are removed are
  refused by name, unmeasured. A theme's skinparams for other diagrams on an
  empty page (c8b-cloudogu-common) are refused by name; S26's empty-page keys
  do not cover them. More than one stereotype on a class (c8b-HideShow001,
  -003) waits on its own slice.
- A caption, and a legend that is not a table, are refused by the shared page
  chrome (c8-pop-h1427, h1466, h782).

- An unknown color (`-[#zzz]>`, which 1.2026.10 draws `#FFF`) is refused by
  name rather than drawn.
- A hyphen in a class's name (`Foo-Bar -> Baz`): 1.2026.10 draws a class
  `Foo-Bar`, though `getClassIdentifier` has no `-`. The rule it reads the name
  by is unread, so the source is not handed over and keeps the sequence
  subset's refusal of a hyphenated name (CONFORMANCE.md, quirk 1).
- A stereotype spot whose color is neither `#RRGGBB` nor a name
  (`<< (S,#F70) >>`) is refused by name. 1.2026.10 reads the whole as a
  label and draws `«(S,#F70)»` under a plain spot.
- More than one stereotype, a sprite in one, an icon in one, and a spot
  letter outside A-Z, 0-9 and `@` are refused by name.
- A role at a decorated end of a link, a label or role marked `*` (the jar's
  IE mark), and a label marked with a visibility and a `<` or `>` glyph are
  refused by name (S17, S18).
- A sequence diagram with a later class line, and `autonumber -1`, stay
  refused sequence diagrams by Paul's permanent rulings (G1).
- The PNG and PDF backends draw no `Q` path command, so a class page is
  refused there by name; the SVG is the measured output.

## Open questions

- UNMEASURED: the glyph's size at a label font size other than 13.
- UNMEASURED: a decoration's rotation when its tangent is within 0.05° of a
  right angle but not on it (`Extremity.manageround`); none of this slice's
  fixtures has one.
