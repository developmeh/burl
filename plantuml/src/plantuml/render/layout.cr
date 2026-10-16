module PlantUML::Render
  # A diagram this layout does not draw yet, naming the construct and
  # its line. The shard refuses rather than draw part of a diagram: the
  # shard's rule is that no line is silently discarded, and plan 318
  # adds the renderer's constructs a slice at a time.
  class Refused < Exception
    getter construct : String
    getter line_number : Int32?

    def initialize(@construct, @line_number = nil)
      super(@line_number ? "not laid out yet: #{@construct} (line #{@line_number})" : "not laid out yet: #{@construct}")
    end
  end

  # The constants of `08-layout.md` §8.15 that more than one tile kind
  # uses, under the names the renderer parameterises them by. A tile
  # kind's own constants live in its file under `tiles/`.
  module Constants
    CANVAS_MARGIN    = 10.0 # §8.13 A17: 5 margin + 5 translate, each side
    BODY_TOP         =  8.0 # A2: the first tile's top, body y
    BODY_BOTTOM      = 10.0 # A2: after the last tile
    COLUMN_GAP       = 10.0 # A4: B(i+1) >= D(i) + 10 (T7)
    PARTICIPANT_SIZE = 14.0 # a participant's name, in points
    HEAD_PADDING     =  7.0 # A3: the name inset in its box, each side
    HEAD_EXTRA       =  1.0 # A3: a head's preferred height is its box + 1 (T2)
    LIFELINE_HALF    =  3.5 # the lifeline's hit rect: 8 wide, 3.5 left of it
  end

  # A box on the canvas.
  record Rect, x : Float64, y : Float64, w : Float64, h : Float64 do
    def right : Float64
      x + w
    end

    def bottom : Float64
      y + h
    end
  end

  # A line of text: its left edge, its baseline, its measured width and
  # its size; bold (synthetic) or italic (a stereotype line).
  record TextRun, text : String, x : Float64, y : Float64, width : Float64, size : Float64, bold : Bool = false, italic : Bool = false

  # One participant's column. `width` is its head's width (A3); `left`
  # is B, its head's left edge in body x, which the solver sets; the
  # canvas fields are set when the layout is mapped to the canvas (A17).
  class Column
    getter participant : Participant
    getter index : Int32
    getter width : Float64
    getter head_pref : Float64
    property left : Float64 = 0.0
    property head : Rect = Rect.new(0, 0, 0, 0)
    # The head's lines, top first: its stereotype's, then its name.
    property head_texts = [] of TextRun
    # nil under `hide footbox` (T47).
    property foot : Rect? = nil
    property foot_texts = [] of TextRun
    property x : Float64 = 0.0
    property top : Float64 = 0.0
    property bottom : Float64 = 0.0
    # The body's bottom on the canvas, where a lifeline ends when nothing
    # cuts it: a bar still open runs here even past a destroy's cut.
    property body_bottom : Float64 = 0.0
    # The same, unclipped by the page: where 1.2026.8 runs an open bar
    # before its page clip trims it (`ActivationGeometry.bars` `whole`).
    property full_bottom : Float64 = 0.0
    # The lifeline's whole alive span over every page, on the canvas:
    # 1.2026.8 draws every lifeline piece of the diagram on each page and
    # lets `UClip` trim it (`Page.lifeline`, `Pages.clip`).
    property alive : {Float64, Float64} = {0.0, 0.0}
    # Set by a tile during A2 (slice 3, §8.11), in body y: where this
    # column's lifeline starts and stops when not at the head row and the
    # footbox (a created participant starts at its creating row; a
    # destroyed one stops at its destroying row), and where its head is
    # drawn when not in the head row (a created participant: its head's
    # top-left corner). nil keeps the default.
    property lifeline_from : Float64? = nil
    property lifeline_to : Float64? = nil
    property created_at : {Float64, Float64}? = nil
    # How far this column's `posA` and `posE` reach past its head on the
    # left and right (1.2026.8's `LivingSpace` `marginBefore` and
    # `marginAfter`): grown by a box title wider than its columns.
    property margin_before : Float64 = 0.0
    property margin_after : Float64 = 0.0

    def initialize(@participant, @index, @width, @head_pref)
    end

    # A4's anchors, in body x.
    def centre : Float64
      @left + @width / 2
    end

    def right : Float64
      @left + @width
    end
  end

  # A1: every x the layout needs is a column anchor, and every constraint
  # says one anchor is at least `gap` right of an anchor of an EARLIER
  # column, so one pass over the columns, left to right, solves them (a
  # bound from `at_least_x` may take more, see `solve`). A tile kind
  # registers its constraints in `Tile#constrain`; A4's column spacing is
  # registered by the layout itself.
  class XSolver
    enum Anchor
      Left   # B
      Centre # C
      Right  # D
    end

    record Constraint, column : Int32, anchor : Anchor, from : Int32, from_anchor : Anchor, gap : Float64

    getter constraints = [] of Constraint

    def initialize(@columns : Array(Column))
    end

    # `column`'s `anchor` is at least `gap` right of `from`'s
    # `from_anchor`. `from` must be an earlier column.
    def at_least(column : Int32, anchor : Anchor, from : Int32, from_anchor : Anchor, gap : Float64) : Nil
      raise ArgumentError.new("a constraint must point from an earlier column (#{from} -> #{column})") unless from < column
      k = Constraint.new(column, anchor, from, from_anchor, gap)
      @constraints << k
      @log << -> { raise_to(@columns[column], bound(k)) }
    end

    # `column`'s `anchor` is at least `gap` right of body x 0, the
    # first column's left edge before anything pushes it (a found
    # message, §8.6: C_A >= 0 + W).
    def at_least_origin(column : Int32, anchor : Anchor, gap : Float64) : Nil
      @origin << {column, anchor, gap}
      @log << -> { raise_to(@columns[column], gap - offset(@columns[column], anchor)) }
    end

    @origin = [] of {Int32, Anchor, Float64}

    # `column`'s `anchor` is at least the body x `bound` returns. The
    # bound may read any column's current position, the constrained one
    # included: a note inside a group is pushed clear of the lifeline
    # before the group by its own box, which moves with the column it is
    # drawn on (A15, T41; 1.2026.8's `GroupingTile`). Such bounds are what
    # make `solve` repeat its pass.
    def at_least_x(column : Int32, anchor : Anchor, &bound : -> Float64) : Nil
      @placed << {column, anchor, bound}
      @log << -> { raise_to(@columns[column], bound.call - offset(@columns[column], anchor)) }
    end

    @placed = [] of {Int32, Anchor, Proc(Float64)}

    # One pass left to right places every column against the earlier ones.
    # A bound from `at_least_x` can also read a later column, or the one it
    # constrains, so the pass repeats until no column moves. Every bound
    # only rises as columns move right, so the passes converge on the least
    # placement that meets them all, as 1.2026.8's solver does; the first
    # pass is the whole answer whenever no such bound binds.
    def solve : Nil
      PASSES.times do
        moved = false
        @columns.each do |c|
          bounds = @constraints.select(&.column.==(c.index)).map { |k| bound(k) }
          @placed.each { |col, anchor, b| bounds << b.call - offset(c, anchor) if col == c.index }
          @origin.each { |col, anchor, gap| bounds << gap - offset(c, anchor) if col == c.index }
          left = (bounds + [0.0]).max
          moved ||= (left - c.left).abs > 1e-9
          c.left = left
        end
        return check_first_reads unless moved
      end
      raise Refused.new("a layout whose columns do not settle in #{PASSES} passes")
    end

    PASSES = 100

    # Every registration as one application of it, in the order it was
    # made: what 1.2026.8's `RealLine.compile` does on its first pass,
    # each force once, from the columns as their spacing first puts them.
    @log = [] of Proc(Nil)

    private def raise_to(c : Column, left : Float64) : Nil
      c.left = left if left > c.left
    end

    # A value 1.2026.8 reads once and caches (`RealMax`, `RealMin`): `read`
    # is taken at this point in the first pass, and `check` given it once
    # x is solved, the columns back where `solve` put them (T82, G2).
    def first_read(read : -> Float64, &check : Float64 -> Nil) : Nil
      @reads << {@log.size, read, check}
    end

    @reads = [] of {Int32, Proc(Float64), Proc(Float64, Nil)}

    private def check_first_reads : Nil
      return if @reads.empty?
      solved = @columns.map(&.left)
      @columns.each { |c| c.left = 0.0 }
      values = [] of Float64
      @log.each_with_index do |apply, i|
        @reads.each { |mark, read, _| values << read.call if mark == i }
        apply.call
      end
      @reads.each { |mark, read, _| values << read.call if mark == @log.size }
      @columns.each_with_index { |c, i| c.left = solved[i] }
      @reads.zip(values).each { |(_, _, check), v| check.call(v) }
    end

    private def bound(k : Constraint) : Float64
      from = @columns[k.from]
      from.left + offset(from, k.from_anchor) + k.gap - offset(@columns[k.column], k.anchor)
    end

    private def offset(c : Column, a : Anchor) : Float64
      case a
      in .left?   then 0.0
      in .centre? then c.width / 2
      in .right?  then c.width
      end
    end
  end

  # What a tile can ask of the layout while it is built and placed.
  class Context
    getter diagram : Diagram
    getter measure : TextMeasure
    getter columns : Array(Column)

    def initialize(@diagram, @measure, @columns)
    end

    # A skinparam's value by its normalised key, the last one written
    # winning, or nil.
    def skinparam(normalized : String) : String?
      found = nil
      @diagram.skinparams.each { |k, v| found = v if Skinparam.normalize(k) == normalized }
      found
    end

    def column(id : String) : Column
      @columns.find(&.participant.id.==(id)) || raise Refused.new("an end that is not a participant: #{id}")
    end

    # The tile tree. The layout adds each built tile to the innermost open
    # container, the top level when none is open. A container kind (a
    # group, A15) opens itself from its builder and closes from its end
    # element's builder, so tiles nest without the layout knowing kinds.
    getter top_tiles = [] of Tile
    @open = [] of Tile

    # Whether a container (a group) is open, so a new tile would be nested.
    def nested? : Bool
      !@open.empty?
    end

    # Where every lifeline is broken (a delay, slice 4), in body y, in
    # the order the tiles asked. A tile calls this from `place`, so the
    # breaks are known before anything is drawn. Each is drawn dotted
    # between two titled pieces; none leaves every lifeline whole.
    getter breaks = [] of {Float64, Float64}

    def break_lifelines(top : Float64, bottom : Float64) : Nil
      @breaks << {top, bottom}
    end

    def add(tile : Tile) : Nil
      (@open.last?.try(&.children) || @top_tiles) << tile
    end

    def open(tile : Tile) : Nil
      add(tile)
      @open << tile
    end

    # Opens a container already placed: a `&` group, in its row.
    def open_placed(tile : Tile) : Nil
      @open << tile
    end

    def close : Tile
      @open.pop? || raise Refused.new("a container closed that was never opened")
    end

    # Whether a tile added now goes into a group rather than the
    # diagram's top level.
    def nested? : Bool
      !@open.empty?
    end

    # The tile most recently added to the current container, which a
    # parallel (`&`) tile joins.
    def last_tile : Tile?
      (@open.last?.try(&.children) || @top_tiles).last?
    end

    # Replaces the current container's last tile with `tile` (a
    # parallel row that now holds it).
    def replace_last(tile : Tile) : Nil
      list = @open.last?.try(&.children) || @top_tiles
      list[-1] = tile
    end

    # The current container's tiles, oldest first, for a note that looks
    # back past tiles it does not attach to (`note.cr`).
    def current_tiles : Array(Tile)
      @open.last?.try(&.children) || @top_tiles
    end
  end

  # One element's tile (A2): its height, the x constraints it adds, its x
  # extent once x is solved, and what it draws. Each element kind's tile
  # lives in its own file under `tiles/` and registers its builder with
  # `Tiles.register`, so a slice adds a kind without editing this file.
  # `index` is the element's 0-based index in `Diagram#elements`.
  abstract class Tile
    getter element : Element
    getter index : Int32
    property top : Float64 = 0.0

    def initialize(@element, @index)
    end

    abstract def height(ctx : Context) : Float64

    # Where the tile's arrow is, from its top, or nil for a tile with
    # none (A2: a `&` tile shares its neighbour's contact line).
    def contact(ctx : Context) : Float64?
      nil
    end

    # The tiles inside this one (a group's), empty for every other kind.
    getter children = [] of Tile

    # A2 for this tile: its top is `top`, and it returns its height. A
    # container overrides this to place its children inside itself.
    def place(ctx : Context, top : Float64) : Float64
      @top = top
      height(ctx)
    end

    # This tile and every tile inside it, depth first.
    def each_tile(&block : Tile ->) : Nil
      block.call(self)
      @children.each(&.each_tile(&block))
    end

    def constrain(ctx : Context, x : XSolver) : Nil
    end

    # The tile's x extent in body coordinates once x is solved, or nil if
    # it adds none beyond its columns' heads (A17's minX and maxX).
    def extent(ctx : Context) : {Float64, Float64}?
      nil
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
    end
  end

  # The builders, by element class. A builder returns the element's
  # tile, nil for an element that has none (a declaration), or raises
  # `Refused`. An element class with no builder is refused by name.
  # A container's builder calls `ctx.open(tile)` and returns nil, and its
  # end element's builder calls `ctx.close`; the tiles built between are
  # its children.
  module Tiles
    alias Builder = Element, Int32, Context -> Tile?

    BUILDERS = {} of String => Builder

    def self.register(klass : Class, &builder : Builder) : Nil
      BUILDERS[klass.name] = builder
    end

    def self.build(el : Element, index : Int32, ctx : Context) : Tile?
      builder = BUILDERS[el.class.name]? || raise Refused.new(el.class.name.sub("PlantUML::", ""), el.line_number)
      builder.call(el, index, ctx)
    end
  end

  # The laid-out diagram. Columns carry canvas coordinates; tiles keep
  # body coordinates, which `cx` and `cy` map to the canvas (A17).
  class Layout
    getter width : Float64
    getter height : Float64
    getter columns : Array(Column)
    getter tiles : Array(Tile)
    getter ox : Float64
    getter oy : Float64
    getter context : Context
    # Where the diagram's own block sits on the canvas, and its size: the
    # whole canvas unless a legend (slice 5) or a warnings banner adds to
    # it. A legend wider than the diagram centres the diagram; one on top
    # moves it down, and so does a banner.
    property dx : Float64 = 0.0
    property dy : Float64 = 0.0
    property diagram_width : Float64 = 0.0
    property diagram_height : Float64 = 0.0
    property legend : LegendDraw? = nil
    property banner : BannerDraw? = nil

    # The paint of every role on this layout's diagram (plan 318 slice 8).
    getter paints : Paints { Paints.for(@context.diagram) }

    def initialize(@width, @height, @columns, @tiles, @ox, @oy, @context)
      @diagram_width, @diagram_height = @width, @height
    end

    def cx(x : Float64) : Float64
      x + @ox
    end

    # Every tile, nested ones included, in element order.
    def all_tiles : Array(Tile)
      all = [] of Tile
      @tiles.each { |t| t.each_tile { |u| all << u } }
      all
    end

    def cy(y : Float64) : Float64
      y + @oy
    end

    # The lifeline breaks on the canvas, in the order they were asked for.
    def lifeline_breaks : Array({Float64, Float64})
      @context.breaks.map { |top, bottom| {cy(top), cy(bottom)} }
    end

    # The diagram's left and right borders on the canvas: the drawn
    # extent, inside the margin. An edge message and a divider run to
    # them (§8.6), and a wide legend leaves them where the diagram is,
    # not at the canvas's edges (2026-10-05: `== d ==` under a 350-wide
    # legend spans 155.223..230.633 of a 386-wide canvas).
    def left_border : Float64
      @dx + Constants::CANVAS_MARGIN
    end

    def right_border : Float64
      @dx + @diagram_width - Constants::CANVAS_MARGIN
    end

    # The SVG's width and height attributes: the canvas truncated, plus
    # one (T1 p02: 116.422 is drawn 117, 137.842 is drawn 138). At an
    # exact integer that is one more than rounding up: `MinClassWidth 100`
    # makes a canvas exactly 258 wide, which the oracle draws 259
    # (2026-10-05, slice 6). The epsilon keeps a sum that lands a hair
    # under an integer from losing the one.
    def width_px : Int32
      Layout.pixels(@width)
    end

    def height_px : Int32
      Layout.pixels(@height)
    end

    def self.pixels(v : Float64) : Int32
      (v + 1e-6).floor.to_i + 1
    end

    # 08's layout model as a pure pass (plan 318): the diagram-level
    # checks, columns (A3, A4), one tile per element from the registered
    # builders, x by A1, y by A2, the canvas by A17.
    # `page` picks one page of a diagram that `newpage` splits (slice 5),
    # counted from 0; `Layout#page_count` says how many there are.
    def self.compute(d : Diagram, measure : TextMeasure = TableMeasure.default, page : Int32 = 0) : Layout
      LayoutPass.new(d, measure, page).run
    rescue e : Unmeasurable
      raise Refused.new("text the measure cannot size: #{e.message}")
    rescue e : Refused
      raise e if e.line_number
      raise Refused.new(e.construct, line_of(d, e.construct))
    end

    # The line a refusal names when the check that raised it had none
    # (burl-ff, on the CLI, 2026-10-05: `skinparam backgroundColor red` on
    # line 4 was reported as line 0): a skinparam's last line with that key,
    # since the last one wins, or a heading's line.
    def self.line_of(d : Diagram, construct : String) : Int32?
      if m = construct.match(/\Askinparam (\S+)/)
        key = Skinparam.normalize(m[1])
        d.elements.reverse_each { |e| return e.line_number if e.is_a?(Skinparam) && e.normalized_key == key }
      end
      d.heading_lines[construct]?
    end
  end

  # What this layout draws of a diagram as a whole and of its heads; an
  # element kind's own refusals live with its tile. Slice 5 (title,
  # legend, footbox) and slice 6 (glyph heads) lift these.
  module DiagramChecks
    # What the oracle reads as creole, escapes or links: a text holding one
    # may be drawn otherwise than as written, which no slice draws yet.
    # Two kinds:
    #
    # - the characters every creole form, tag, escape and link starts
    #   with;
    # - `//text//` on one line, at least one character between, matched
    #   lazily: italic in 1.2026.8 in every element kind measured (label,
    #   note, participant, group, alt, else, divider, ref, delay), a URL's
    #   `//` included (`http://x.org/a//b` draws `x.org/a` italic). A lone
    #   `//`, `////`, `a////b` and a pair split by a line break draw as
    #   written (lane-puml-creolegap, 2026-10-15).
    CREOLE = %r{[*_~<>\[\]"\\#|^]|//[^\n]+?//}

    # `%name(` for a builtin 1.2026.8 registers that PRE-A's expander does
    # not implement (PREA-6): `Preproc::Builtins::REGISTERED`, the jar's 74,
    # less its `IMPLEMENTED`, the 17 the C4 chain calls. The expander runs
    # on any source with a registered call (`Preproc.wanted?`). It evaluates
    # the 17 before the parser reads the line (`%true()` draws `1`,
    # `%version()` `1.2026.8`, as 1.2026.8 does). For the other 57 it
    # refuses the diagram at that line ("the preprocessor builtin %upper"),
    # then reads the source unexpanded. So this predicate meets such a call
    # only in a diagram already refused. It is the layout's guard, so that
    # the call is never drawn as written.
    PREPROCESSOR_CALL = Regex.new("(?:" +
                                  (Preproc::Builtins::REGISTERED.map(&.[0]) - Preproc::Builtins::IMPLEMENTED.keys).map { |n| Regex.escape(n) }.join("|") +
                                  ")\\(")

    # A text this layout does not draw as 1.2026.8 does: creole, an
    # escape, a link, or a preprocessor call. Every "creole or an escape"
    # refusal asks this.
    def self.creole?(text : String) : Bool
      text.matches?(CREOLE) || preprocessor_call?(text)
    end

    # A call to one of 1.2026.8's builtins that the shard's preprocessor
    # does not implement (`PREPROCESSOR_CALL`). A builtin PRE-A implements
    # is expanded before the layout reads the text. Text art refuses
    # preprocessor calls by its own rule (`Txt::Classic.text_blockers`,
    # txt/blockers.cr: any registered `%name(`, which it also calls a guard,
    # or `%name%`), and refuses diagrams whose expansion called a builtin
    # 1.2026.3's text art answers differently. The two layers act on
    # different outputs, so neither refuses what the other draws.
    def self.preprocessor_call?(text : String) : Bool
      text.matches?(PREPROCESSOR_CALL)
    end

    # What 1.2026.8 reads as markup in a box title, narrower than `CREOLE`
    # (lane-puml-creolegap, 2026-10-16). Read off the jar's creole command
    # patterns (`klimt/creole/command/*`, `FontStyle`) and checked against
    # 1.2026.8 on about 200 box titles. Master draws every box title as
    # written, so its EQ is "literal" and its DIFF is "markup":
    #
    # - escapes `\n \t \\ \l \r \~` (`a\b`, `\`, `a\`, `C:\dir`, `\*` are
    #   literal); a decimal entity (`&#65;`; hex `&#x263A;` is literal); a
    #   `[[link]]`; a closed `**`, `__`, `--`, `~~`, `""` or `//` pair; `~`
    #   before punctuation or `<` (`~a`, `~1`, `~ a`, `~~`, `~|` literal);
    # - at the start, a bullet (`*` runs then non-`*` to the end: `*a`,
    #   `* a`, `**a`; `*a*`, `**`, `*a*b` literal), `#` with anything after
    #   it, and a `|` with another `|` later (`|a`, `| a` literal);
    # - the tags the creole commands match: a style tag (`b i u w s strike
    #   del plain back`, any case, an optional `:colour`) with something
    #   after it; `<color`, `<size`, `<font`, `<img`, `<qrcode` with `[\s:]`
    #   and an argument; `<math>`/`<latex>` pairs; `<space:N>`; an emoji
    #   `<:x:>`, icon `<&x>` or sprite `<$x>`; `<U+XXXX>` (four or more hex
    #   digits); `<<x>>`; a closed `<sub>` or `<sup>`. Literal: `<x>`,
    #   `<br>`, `< b >`, `a < b > c`, `<b >x`, `<COLOR:red>`, `<Size:9>`,
    #   `<sub>x`, `<b>` alone, `<text:x>y`;
    # - a preprocessor call.
    BOX_TITLE_MARKUP = Regex.union(
      /\\[ntlr\\~]|&#\d+;|\[\[.*?\]\]/,
      /\*\*[^\n]+?\*\*|__[^\n]+?__|--[^\n]+?--|~~[^\n]+?~~|""[^\n]+?""|\/\/[^\n]+?\/\//,
      /~[^A-Za-z0-9~\s|]/,
      /\A\*+[^*]+\z|\A#.|\A\|.*\|/,
      /(?i:<(?:b|i|u|w|s|strike|del|plain|back)(?::[^>]+)?>)./,
      /<color[\s:]+(?:#[0-9a-fA-F]{1,6}|#?\w+)\s*>|<size[\s:]+\d+\s*>|<font[\s:]+[^>]+>/,
      /<img[\s:]+[^>{}]+(?:\{scale=[0-9.]+\})?>|<qrcode[\s:]+[^>{}]+[^>]*>|<math>.+?<\/math>|<latex>.+?<\/latex>|<space:\d+\/?>/,
      /<(?:#\w+)?:[0-9a-z][0-9_a-z]*:[^>]*>|<(?:#\w+)?&[-\w]+[^>]*>|<(?:#\w+)?\$[-\p{L}0-9_\/]+[^>]*>/,
      /<U\+[0-9A-Fa-f]{4,}>|<<.+?>>|<su[bp]>.*?<\/su[bp]>/,
    )

    def self.box_title_creole?(text : String) : Bool
      text.matches?(BOX_TITLE_MARKUP) || preprocessor_call?(text)
    end

    # Where a text's own lines are read for creole line marks, as well as
    # for `--struck--` (`creole_marks?`).
    enum LineMarks
      # An else's `[label]` and the label of a group other than `group`:
      # the oracle draws `= h` or `----` there as written.
      None
      # A delay's text: headings and dotted rules, read untrimmed.
      Delay
      # A message's, a return's, a ref's or a participant's text, and a
      # `group`'s label.
      Block
      # A note's text, which also takes `--`, `---`, `..` and any line
      # between `..` and `..`.
      Note
      # A divider's label, which takes headings, a lone `=` among them,
      # and no separator.
      Divider
    end

    # `--` then at least one character then `--`, on one line: struck
    # through in every element measured. `--`, `--s`, `s--` and a pair
    # split by a `\n` are drawn as written (burl-44, 2026-10-11, 12
    # element kinds on 1.2026.3 and 1.2026.8, which agree).
    STRIKE = /--.+?--/

    # `..title..`, a dotted rule with a title, when the title has no `.`
    # (`....` has an empty one).
    DOTTED = /\A\.\.[^.]*\.\.\z/

    # Creole made of `-`, `=` and `.`, which `CREOLE` has no character
    # for: `--struck--`, and, where `marks` says so, a whole line that is
    # a heading (two or more characters starting with `=`, leading blanks
    # aside; but a delay keeps them, so `... = h...` is drawn as written
    # and `...= h...` bold) or a rule (`----`, or `..title..` with no `.`
    # in its title: `....`, `..x..`, `.. x ..`, where `.....` and
    # `..x.y..` are text). Each is drawn styled or as a rule by the
    # oracle, and by no slice yet; as written, it would be a wrong
    # picture.
    def self.creole_marks?(text : String, marks : LineMarks) : Bool
      text.split(/\\n|\n/).any? do |line|
        next true if line.matches?(STRIKE)
        # Leading blanks are dropped, except from a delay's text.
        h = marks.delay? ? line : line.lstrip
        heading = h.size > 1 && h.starts_with?('=')
        s = line.strip
        case marks
        in .none?    then false
        in .delay?   then heading || line.matches?(DOTTED)
        in .block?   then heading || s == "----" || s.matches?(DOTTED)
        in .note?    then heading || s.matches?(/\A(?:-{2,}|\.\.|\.\..*\.\.)\z/)
        in .divider? then h.starts_with?('=')
        end
      end
    end

    # The skinparams some slice draws, as normalised keys
    # (`Skinparam.normalize`). Each tile kind's file accepts its own with
    # `accept_skinparam`; any other is refused by name.
    ACCEPTED_SKINPARAMS = Set(String).new

    # Checks a slice registers that need the whole diagram and its
    # `Context` at once (plan 318 slice 3: what no hook of a tile can see,
    # such as a self-message meeting a bar). Each raises `Refused`.
    CONTEXT_CHECKS = [] of Context -> Nil

    def self.accept_skinparam(normalized : String) : Nil
      ACCEPTED_SKINPARAMS << normalized
    end

    def self.check(d : Diagram) : Nil
      raise Refused.new("an incomplete or refused diagram") unless d.renderable?
      FontSizes.check(d)
      MessageTile.strict?(d)
      TextAlignment.check(d)
      Shadowing.check(d)
      Skin.check(d)
      d.skinparams.each_key do |key|
        next if ACCEPTED_SKINPARAMS.includes?(Skinparam.normalize(key)) || Skin.drawn?(key) || Skin.ignored?(key)
        raise Refused.new("skinparam #{key}")
      end
      UnlinkedFold.columns(d).each { |p| participant(p, d.hides.stereotype?) }
    end

    private def self.participant(p : Participant, hide_stereotype : Bool) : Nil
      p.boxes.each do |b|
        raise Refused.new("a box's colour", b.line_number) if b.color
        raise Refused.new("a box's stereotype", b.line_number) if b.stereotype
        # A box title's markup, `\n` included (a line break in 1.2026.8;
        # burl-ff, lane-puml-creolegap), by its own measured predicate.
        raise Refused.new("creole or an escape in a box title", b.line_number) if DiagramChecks.box_title_creole?(b.label)
        raise Refused.new("creole strike-through, a heading or a separator in a box title", b.line_number) if DiagramChecks.creole_marks?(b.label, DiagramChecks::LineMarks::Block)
      end
      Heads.check_stereotype(p) unless hide_stereotype
      raise Refused.new("a participant's colour", p.line_number) if p.color
      # A display's lines and a name's `\n`s are drawn (formal-spec 11, CR-3),
      # each line read as creole, a heading included; what the subset does
      # not hold is refused by `Creole.pieces` and, for a line that is not
      # a heading, by `creole_marks?` (strike-through, a rule) as before.
      p.name.split(/\\n|\n/).each do |l|
        Creole.pieces(l, Constants::PARTICIPANT_SIZE, "participant name", p.line_number, headings: true)
        text = (m = Creole::HEADING.match(l)) ? m[2] : l
        raise Refused.new("creole strike-through, a heading or a separator in a participant name", p.line_number) if DiagramChecks.creole_marks?(text, DiagramChecks::LineMarks::Block)
      end
    end
  end

  # The pass itself: columns, tiles, x, y, canvas.
  class LayoutPass
    include Constants

    def initialize(@d : Diagram, @measure : TextMeasure, @page : Int32 = 0)
    end

    # A head's name size: its kind's own `<kind>FontSize` or
    # `defaultFontSize`, whichever is written last, else 14.
    private def name_size(kind : ParticipantKind) : Float64
      FontSizes.size(@d, kind.keyword, PARTICIPANT_SIZE)
    end

    # A head's lines, top first: its stereotype's, in italic, then its
    # name (`Heads.texts`).
    private def head_lines(p : Participant) : Array(Heads::Line)
      ps = name_size(p.kind)
      lines = Heads.stereotype_lines(p, @d.hides.stereotype?).map { |s| Heads::Line.stereotype(s, ps, @measure) }
      # A display's lines, or a name's `\n`s (11 G1): each read as creole,
      # headings and all; an empty line as one blank, drawn U+00A0.
      p.name.split(/\\n|\n/).each do |l|
        pieces = l.empty? ? [Creole::Piece.new(" ", size: ps)] : Creole.pieces(l, ps, "participant name", p.line_number, headings: true)
        lines << Heads::Line.name(pieces, @measure)
      end
      lines
    end

    private def min_class_width : Float64
      LayoutPass.min_class_width(@d)
    end

    # `skinparam MinClassWidth N` (07, T55), 0 when not set. A folded
    # note's text reads it too (`NoteTile`).
    def self.min_class_width(d : Diagram) : Float64
      v = nil
      d.skinparams.each { |k, value| v = value if Skinparam.normalize(k) == "minclasswidth" }
      return 0.0 unless v
      n = v.strip.to_i? || raise Refused.new("skinparam MinClassWidth #{v}")
      raise Refused.new("skinparam MinClassWidth #{v}") if n < 0
      n.to_f
    end

    def run : Layout
      DiagramChecks.check(@d)
      # Under `hide unlinked` a participant no event names has no column
      # (02 transcript 89; `participant Idle` with `A -> B : hi`: two
      # columns, 79 wide, measured 2026-10-05).
      columns = UnlinkedFold.columns(@d).map_with_index do |p, i|
        lines = head_lines(p)
        # `skinparam padding N` pads the name's block on every side (`TextPadding`).
        pad = 2 * TextPadding.of(@d)
        w, pref = Heads.size(p.kind, lines.max_of(&.width) + pad, lines.sum(&.height(@measure)) + pad, min_class_width, Heads.actor_style(@d))
        Column.new(p, i, w, pref)
      end
      ctx = Context.new(@d, @measure, columns)
      DiagramChecks::CONTEXT_CHECKS.each(&.call(ctx))
      BoxFrame.prepare(ctx)
      @d.elements.each_with_index { |el, i| Tiles.build(el, i, ctx).try { |t| ctx.add(t) } }
      tiles = ctx.top_tiles
      BoxFrame.clear(ctx, tiles)
      solve_x(ctx, tiles)
      body_h = solve_y(ctx, tiles) + BODY_BOTTOM
      spans = Pages.spans(tiles, body_h)
      span = spans[@page]? || raise ArgumentError.new("page #{@page} of #{spans.size}")
      layout = canvas(ctx, tiles, body_h, span)
      layout.page, layout.page_count, layout.page_span = @page, spans.size, span
      layout
    end

    # A1 over A4's spacing and every tile's constraints.
    private def solve_x(ctx : Context, tiles : Array(Tile)) : Nil
      x = XSolver.new(ctx.columns)
      # In 1.2026.8's order (`SequenceDiagramFileMakerTeoz.java:112-115`):
      # boxes, the columns' spacing, then the tiles, a group's children
      # before its own (`GroupingTile.addConstraints`), and the `&` pushes
      # last (`PlayingSpace.addConstraints`). The solution does not depend
      # on it; the first pass `XSolver#first_read` replays does.
      # (Measured on burl-ff's 302 group sources: children-first alone or the
      # pushes last alone gives the same verdicts; what matters is that a
      # push comes after its own members, as group-126 in render_groups_spec
      # shows.)
      ctx.box_frames.each(&.constrain(ctx, x))
      (1...ctx.columns.size).each do |i|
        # 1.2026.8 counts margins in this gap too (posA >= posE + 10), but
        # every margin today is a box's, and a box's own constraints
        # (`BoxFrame#constrain`) always reach further, so the margins are
        # left out here until something else grows one.
        x.at_least(i, XSolver::Anchor::Left, i - 1, XSolver::Anchor::Right, COLUMN_GAP)
      end
      tiles.each { |t| constrain_children_first(t, ctx, x, top: true) }
      tiles.each { |t| t.constrain(ctx, x) if t.is_a?(ParallelRow) }
      x.solve
    end

    private def constrain_children_first(t : Tile, ctx : Context, x : XSolver, top = false) : Nil
      t.children.each { |c| constrain_children_first(c, ctx, x) }
      t.constrain(ctx, x) unless top && t.is_a?(ParallelRow)
    end

    # A2: tiles stack from body y 8; returns where the last one ends.
    private def solve_y(ctx : Context, tiles : Array(Tile)) : Float64
      y = BODY_TOP
      tiles.each { |t| y += t.place(ctx, y) }
      y
    end

    # A17: the canvas from the heads and the tiles' extents, and every
    # column mapped onto it. A head is drawn bottom-aligned in the head
    # row (T12), its box one shorter than its preferred height, its name
    # inset 7 on its baseline; the footbox repeats it under the body.
    private def canvas(ctx : Context, tiles : Array(Tile), body_h : Float64, span : {Float64, Float64}) : Layout
      ymin, ymax = span
      page_h = ymax - ymin
      cols = ctx.columns
      extents = [] of {Float64, Float64}
      tiles.each { |t| t.each_tile { |u| u.extent(ctx).try { |e| extents << e } } }
      ctx.box_frames.each { |b| extents << b.extent }
      # A column's bars reach C + 5 maxDepth (`LiveBoxes.getMaxPosition`):
      # at depth 3 on the last column that passes its head (backlog line 14).
      ctx.columns.each do |c|
        if (d = ActivationGeometry.max_depth(ctx, c.participant.id)) > 0
          extents << {c.centre, c.centre + ActivationGeometry::BAR_NESTING * d}
        end
      end
      min_x = ([0.0] + extents.map(&.[0])).min
      max_x = (cols.map(&.right) + extents.map(&.[1])).max
      # A cleared box frame (#2791) can be wider than everything this
      # canvas measures: its edge column's margin is read before the solve,
      # and a self-loop or another note can then push that column out from
      # under the note that set it. 1.2026.8 never draws a frame past its
      # canvas; there its canvas reaches the frame (burl-ff, 2026-10-14: 283
      # against 290, 449 against 530, 259 against 263 with no self-loop),
      # by a rule not yet found in its source (318's backlog, note 453). So
      # a frame that would be drawn past this canvas's edge is refused by
      # name, never drawn clipped. Every frame 1.2026.8 was measured to
      # draw inside its canvas still is here. Only the right edge can pass:
      # the solve keeps a box's first column at least its margin past the
      # origin (`BoxFrame#constrain`), and `min_x` is at most 0.
      ctx.box_frames.each do |b|
        next unless b.pos_e + BoxFrame::INSET > max_x + CANVAS_MARGIN + 1e-6
        raise Refused.new("a box frame wider than the canvas measures (1.2026.8's canvas there is unmeasured)", b.box.line_number)
      end
      head_h = cols.max_of?(&.head_pref) || 0.0
      # Boxes push everything down by their deepest stack of titles, and
      # the canvas by 10 more (`SequenceDiagramFileMakerTeoz`:
      # heightEnglober1 and 2).
      e1 = BoxFrame.title_stack(ctx)
      e2 = ctx.box_frames.empty? ? 0.0 : BoxFrame::BELOW
      width = (max_x - min_x) + 2 * CANVAS_MARGIN
      # `hide footbox` drops the foot row and nothing else (T47: 104 against
      # 138 for `A -> B : x`, every other coordinate the same).
      height = CANVAS_MARGIN + e1 + head_h + page_h + (@d.footbox? ? head_h : 0.0) + e2 + CANVAS_MARGIN
      # A warnings banner sits on the diagram's block, and a legend (slice
      # 5) puts the two somewhere in a larger canvas; with neither, the
      # block is the canvas.
      banner = Banner.of(ctx)
      block_w, block_h = banner ? banner.around(width, height) : {width, height}
      below = banner.try(&.height) || 0.0
      legend = LegendBox.of(ctx)
      total_w, total_h, dx, dy = legend ? legend.canvas(block_w, block_h) : {block_w, block_h, 0.0, 0.0}
      legend_w = total_w
      # The chrome (08 §8.16) wraps all of that, and moves it by `cx`, `cy`.
      chrome = Chrome.of(ctx, @page)
      cx = cy = 0.0
      at = {} of String => {Float64, Float64}
      total_w, total_h, cx, cy, at = chrome.canvas(total_w, total_h) if chrome
      dx, dy = dx + cx, dy + cy
      ox = CANVAS_MARGIN - min_x + dx
      # A page shows the body from `ymin`: body y `ymin` is the top of the
      # lifelines on the canvas.
      oy = CANVAS_MARGIN + dy + below + e1 + head_h - ymin
      cols.each { |c| place(c, ox, oy, dy + below + e1, head_h, body_h, span) }
      layout = Layout.new(total_w, total_h, cols, tiles, ox, oy, ctx)
      layout.dx, layout.dy, layout.diagram_width, layout.diagram_height = dx, dy + below, width, height
      layout.legend = legend.try(&.drawn(ctx, legend_w, block_h, cx, cy))
      layout.chrome = chrome.try(&.drawn(ctx, at)) || [] of ChromeDraw
      layout.banner = banner.try(&.drawn(dx, dy, block_w))
      layout
    end

    private def place(c : Column, ox : Float64, oy : Float64, e1 : Float64, head_h : Float64, body_h : Float64, span : {Float64, Float64}) : Nil
      ymin, ymax = span
      kind = c.participant.kind
      lines = head_lines(c.participant)
      c.head = if at = c.created_at
                 Heads.box(kind, at[0] + ox, at[1] + oy, c.width, c.head_pref)
               else
                 Heads.box(kind, c.left + ox, CANVAS_MARGIN + e1 + head_h - c.head_pref, c.width, c.head_pref)
               end
      c.head_texts = Heads.texts(kind, c.head, false, lines, @measure, Heads.actor_style(@d), TextPadding.of(@d))
      if @d.footbox?
        foot = Heads.box(kind, c.left + ox, oy + ymax, c.width, c.head_pref)
        c.foot = foot
        c.foot_texts = Heads.texts(kind, foot, true, lines, @measure, Heads.actor_style(@d), TextPadding.of(@d))
      end
      c.x = c.centre + ox
      # Lifelines are drawn whole and clipped to the page, which reaches 1
      # past its end (1.2026.8's `UClip`; the last page ends with the body).
      c.top = oy + {c.lifeline_from || 0.0, ymin}.max
      c.bottom = oy + {c.lifeline_to || body_h, ymax + Pages::CLIP}.min
      c.body_bottom = oy + {body_h, ymax + Pages::CLIP}.min
      c.full_bottom = oy + body_h
      c.alive = {oy + (c.lifeline_from || 0.0), oy + (c.lifeline_to || body_h)}
    end
  end
end

require "./tiles/*"
