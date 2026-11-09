module PlantUML::Render
  # A note as drawn, on the canvas: its outline (the ink, its width and
  # height truncated as the oracle draws them), its text lines, and the
  # rules across it, each drawn around its title's runs (`NoteRule`).
  record NoteDraw, note : Note, index : Int32, ink : Rect, texts : Array(TextRun), rules : Array(NoteRule) = [] of NoteRule

  # A participant note (08-layout.md §8.8, A11-A13): `note left of X`,
  # `right of X`, `over X`, `over X, Y` and `across`, in each of the
  # three shapes. It is a tile of its own in the stream (05 S16), so it
  # stands alone in A2's chain; a note written against a message is not
  # drawn here yet and is refused by name.
  #
  # **A wide note does not push its neighbour** (Paul, 2026-10-04:
  # "Overlap, like PlantUML"; 08 T28, T29): the tile registers no x
  # constraint, so it overlaps the next column and only its extent moves
  # the canvas (A17).
  class NoteTile < Tile
    # Marks the side notes in `row` on `tile`'s side as `superseded?`.
    # A right one reaching further right than `tile` is refused: 1.2026.8's
    # canvas still reaches its ink, not its `getMaxX` (rr1: 146, where the
    # composed edge gives 142 and the ink ends at 145.47), by a rule not
    # measured beyond that one probe. On the left the composed edge holds
    # (rr3, rr4, rr6, rr8).
    def self.supersede(ctx : Context, row : Array(Tile), tile : NoteTile) : Nil
      return if StackedRow.stacked?(tile)
      row.each do |c|
        next unless c.is_a?(NoteTile) && c.attached_left? == tile.attached_left?
        next if StackedRow.stacked?(c)
        if !tile.attached_left? && c.preferred_width(ctx) > tile.preferred_width(ctx)
          raise Refused.new("a second note right of a message, an earlier one reaching further right", tile.note.line_number)
        end
        c.superseded = true
      end
    end

    # A tile a note against a message looks back past: no event that can
    # carry a note (`EventWithNote`): a lifeline command (`activate`,
    # `deactivate` and a destroy attached to a message; A13f: the bar a
    # later `deactivate` closes runs to the note's row, a05, a10), a
    # divider, a delay and a gap. Not passed over, so still refused: a
    # destroy attached to nothing (`FreeDestroyTile`, a row of its own,
    # unmeasured).
    def self.passes_over?(tile : Tile) : Bool
      return false if tile.is_a?(FreeDestroyTile)
      tile.is_a?(LifeEventTile) || tile.is_a?(DividerTile) || tile.is_a?(DelayTile) || tile.is_a?(GapTile) || tile.is_a?(NoteTile)
    end

    NOTE_SIZE = 13.0 # A11: the note font, in points
    MARGIN    =  5.0 # A11: the outer padding, each side (`Rose.java:65-66`)
    FOLD      = 10.0 # T26: the folded corner
    HEX_INSET = 10.0 # T32: the hexagon's corners, measured 2026-10-05

    # A11's text padding inside the outline: left, right, top, bottom.
    PADDING = {
      NoteShape::Folded    => {6.0, 15.0, 5.0, 5.0},
      NoteShape::Hexagon   => {12.0, 12.0, 4.0, 4.0},
      NoteShape::Rectangle => {4.0, 4.0, 4.0, 4.0},
    }

    getter note : Note
    # The message a `note left` or `note right` with no participant is
    # written against (A13): the tile just before it.
    property attached_to : MessageTile? = nil
    # A note against a self-message (`CommunicationTileSelfNoteLeft`/`Right`).
    property attached_self : SelfMessageTile? = nil
    # The row of a message with a note above or below it, when this note
    # is one of that message's (`StackedRow`, A13b, A13d).
    property stack : StackedRow? = nil
    # The ref this note is written against (A13f, `ReferenceTile`).
    property on_ref : RefTile? = nil
    # A note beside a message with a later note on the same side of it:
    # the later note's wrapper makes its own edge the row's `getMinX`
    # (left) or `getMaxX` (right), not the wider of the two
    # (`CommunicationTileNoteLeft`/`Right`), so this one reaches neither
    # the canvas nor a group's frame (A13d; rr1, rr3, burl-ff's u11e 420:
    # the canvas 187 where the first note ends at 191.4).
    property? superseded = false
    # In a `/` row (`NotesRow`): a note over two columns keeps its
    # preferred width there, centred between them, where it stretches
    # alone (`NotesTile.getX`, burl-ff's note-331: 43 wide, not 46).
    property? merged_row = false

    def initialize(@note, index)
      super(@note, index)
    end

    # The shape the note is sized and outlined in. One beside a self-message
    # is folded whatever is written: `CommunicationTileSelfNoteLeft` and
    # `Right` ask for `ComponentType.NOTE` (`:102`), where the other note
    # tiles read the note's own (`CommunicationTileNoteLeft.java:106`).
    # Measured 2026-11-07 on the jar: an hnote and an rnote there draw
    # byte for byte as a `note` does, both sides, both loop directions.
    # Its paints stay the written kind's, because the tile passes the
    # note's own style along (`getUsedStyles()`): see `#draw`.
    def shape : NoteShape
      @attached_self ? NoteShape::Folded : @note.shape
    end

    # The note's lines: a block's lines, and a `\n` in either form, which
    # the parser keeps as written and the drawing breaks (05 D25;
    # measured 2026-10-05, `note over B : two\nlines` draws two lines
    # 17.706 apart). An empty text has no lines at all (`note over A :`,
    # or a block of one blank line: a box as tall as its padding), and a
    # blank line among several is drawn as a no-break space a space wide
    # (measured 2026-10-05, 05 T112: a block of two blank lines draws two
    # `&#160;` runs, 3.38 wide, and an outline 24 x 45).
    def lines : Array(String)
      return [] of String if @note.text.empty?
      NoteTile.split(@note).map { |l| l.empty? ? BLANK : l }
    end

    BLANK = "\u00A0"

    private def line_width(ctx : Context, l : String) : Float64
      NoteTile.written_width(ctx, l == BLANK ? " " : l, ctx.font_size(nil, NOTE_SIZE))
    end

    TAB_STOP = 8 # spaces' widths, from the line's start

    # A line cut at its tabs, each piece with the x it starts at. A tab
    # advances to the next stop, every TAB_STOP spaces' width from the
    # line's start (measured 2026-10-11 at 13, alike under 1.2026.3 and
    # 1.2026.8: `\tab` draws `ab` 27.04 in, `a\tb` draws `b` 27.04 in,
    # `ab\t` sizes a box as if `ab` were 27.04 wide, `ab\t\t` 54.08).
    def self.segments(ctx : Context, l : String, size : Float64) : Array({String, Float64})
      stop = TAB_STOP * ctx.measure.width(" ", size)
      x = 0.0
      l.split('\t').map_with_index do |piece, i|
        x = ((x / stop).floor + 1) * stop if i > 0
        start = x
        x += ctx.measure.width(piece, size)
        {piece, start}
      end
    end

    # A line's width as written, its spaces and tabs counted.
    def self.written_width(ctx : Context, l : String, size : Float64) : Float64
      piece, start = segments(ctx, l, size).last
      start + ctx.measure.width(piece, size)
    end

    # Under `defaultTextAlignment center` a folded note's left padding is
    # its right one, 15, so it is 9 wider; the other shapes keep theirs.
    private def padding(ctx : Context) : {Float64, Float64, Float64, Float64}
      left, right, top, bottom = PADDING[shape]
      left = right if shape.folded? && centred?(ctx)
      # `skinparam padding N` (`TextPadding`): the text's block N larger
      # on every side, in every shape (measured 2026-10-15 on 1.2026.8).
      # An empty text is one empty line to the oracle, which it draws as
      # no text at all (`TextBlockEmpty`), unpadded: `note over A :` is the
      # same box at N = 0 and 5.
      n = @note.text.empty? ? 0.0 : TextPadding.of(ctx.diagram)
      {left + n, right + n, top + n, bottom + n}
    end

    # `skinparam defaultTextAlignment center` (07, T58): each line centred
    # in a block as wide as the widest, in every shape (measured
    # 2026-10-11 on 1.2026.3 and 1.2026.8, which agree, plan 318
    # lane-puml-geom6: `note over A : x\nlonger line` draws `x` at 59.263,
    # 30 + (65.403 - 6.877) / 2, in a box 9 wider; an hnote and an rnote
    # centre it the same way in an unchanged box). How a line's spaces or
    # tabs at either end centre is not measured, so such a line is
    # refused by name.
    private def centred?(ctx : Context) : Bool
      return false unless TextAlignment.default(ctx)
      if lines.any? { |l| l != BLANK && (l != l.strip || l.includes?('\t')) }
        raise Refused.new("defaultTextAlignment with spaces or a tab at a note line's end", @note.line_number)
      end
      true
    end

    # The text block's width: its widest line, and under `skinparam
    # MinClassWidth N` at least N for a folded note; an hnote and an rnote
    # keep theirs. Measured 2026-10-11 on 1.2026.3 and 1.2026.8, which
    # agree (plan 318, lane-puml-geom6): `note over A : n` at 50 is
    # 50 + 21 wide, and a wider text keeps its width.
    private def text_width(ctx : Context) : Float64
      w = if ruled?(ctx)
            ruled(ctx)[0]
          elsif cl = creole_lines(ctx)
            cl.max_of(&.width)
          elsif rows = wrapped(ctx)
            rows.max_of? { |r| r.sum { |t| ctx.measure.width(t, ctx.font_size(nil, NOTE_SIZE)) } } || 0.0
          else
            lines.max_of? { |l| line_width(ctx, l) } || 0.0
          end
      shape.folded? ? {w, LayoutPass.min_class_width(ctx.diagram)}.max : w
    end

    # `skinparam wrapWidth N` (07, T3): each line cut into words and
    # wrapped greedily, a word joining its line while the line stays at
    # most N wide and a wider word standing alone, unbroken; each word
    # drawn as its own text with a no-break space's text between, as a
    # wrapped message label is (`MessageLabel`). Every shape, every
    # position. `wrapMessageWidth` and `maxMessageSize` do not reach a
    # note. Measured 2026-10-11 on 1.2026.3 and 1.2026.8, which agree
    # (plan 318, lane-puml-geom6): `a note with many words that would
    # wrap somewhere` at 60 draws `a note` over seven single words. A line
    # with a run of spaces, spaces at an end or a tab, and wrapping under
    # `defaultTextAlignment center`, are unmeasured and refused by name.
    # nil when no wrap is set: each line as written.
    def wrapped(ctx : Context) : Array(Array(String))?
      v = ctx.skinparam("wrapwidth") || return nil
      n = v.strip.to_i?
      raise Refused.new("skinparam wrapWidth #{v}", @note.line_number) unless n && n > 0
      raise Refused.new("wrapWidth with defaultTextAlignment center on a note", @note.line_number) if TextAlignment.default(ctx)
      size = ctx.font_size(nil, NOTE_SIZE)
      space = ctx.measure.width(" ", size)
      lines.flat_map do |l|
        next [[l]] if l == BLANK
        raise Refused.new("CJK in a wrapped note", @note.line_number) if l.matches?(MessageLabel::CJK)
        if l.includes?("  ") || l != l.strip || l.includes?('\t')
          raise Refused.new("a wrapped note line with a run of spaces or a tab", @note.line_number)
        end
        rows = [[] of String]
        width = 0.0
        l.split(' ').each do |word|
          w = ctx.measure.width(word, size)
          if rows.last.empty?
            rows.last << word
            width = w
          elsif width + space + w <= n
            rows.last << MessageLabel::NBSP << word
            width += space + w
          else
            rows << [word]
            width = w
          end
        end
        rows
      end
    end

    # A11's preferred width, outer padding included: the tile's width.
    def preferred_width(ctx : Context) : Float64
      left, right, _, _ = padding(ctx)
      text_width(ctx) + left + right + 2 * MARGIN
    end

    def height(ctx : Context) : Float64
      _, _, top, bottom = padding(ctx)
      return ruled(ctx)[1] + top + bottom + 2 * MARGIN if ruled?(ctx)
      if cl = creole_lines(ctx)
        return cl.sum(&.height(ctx.measure)) + top + bottom + 2 * MARGIN
      end
      rows = wrapped(ctx).try(&.size) || lines.size
      rows * ctx.measure.line_height(ctx.font_size(nil, NOTE_SIZE)) + top + bottom + 2 * MARGIN
    end

    # A `&` row's contact (§8.14): half the tile's height, for every shape
    # (measured 2026-10-05, alike under 1.2026.3 and 1.2026.8: `A -> B : m`
    # with `& note over C : n` puts the note's outline at 61.921, the arrow
    # at 75.774, so 23.706 - 18.853 below the row's top, plus the margin;
    # a hexagon at 62.921 and a two-line rectangle pushing the arrow to
    # 78.774 alike).
    def contact(ctx : Context) : Float64?
      height(ctx) / 2
    end

    # A12: the tile's x span in body coordinates, and the left edge of
    # the box the text is laid in. They differ only for a note over two
    # columns, which stretches to `D_Y - B_X` while its text stays where
    # a note of its preferred width, centred between the lifelines, puts
    # it (measured 2026-10-05: `note over A, C : spans` at 45.6445, the
    # preferred box's ink left plus 6).
    def span(ctx : Context) : {Float64, Float64, Float64}
      w = preferred_width(ctx)
      case @note.position
      when .left_of?
        c = column(ctx, 0)
        {c.centre - w, c.centre, c.centre - w}
      when .right_of?
        c = column(ctx, 0)
        left = c.centre + 5 * depth(ctx, c)
        {left, left + w, left}
      when .over?
        if @note.participants.size == 1
          c = column(ctx, 0)
          {c.centre - w / 2, c.centre + w / 2, c.centre - w / 2}
        else
          a, b = column(ctx, 0), column(ctx, 1)
          lo, hi = a.index <= b.index ? {a, b} : {b, a}
          over(w, lo, hi, stretch: !rtl?(ctx))
        end
      when .across?
        over(w, ctx.columns.first, ctx.columns.last)
      when .left?, .right?, .top?, .bottom?
        # A note above or below a message starts at the tile it wraps's
        # `getMinX` (`CommunicationTileNoteBottomTopAbstract.getNotePosition`,
        # `:105-108 @ 149874a`), whichever way it is written (`StackedRow`).
        if (s = @stack) && StackedRow.stacked?(self)
          lo = s.note_x(ctx, self)
          return {lo, lo + w, lo}
        end
        if r = @on_ref
          lo, hi = r.bounds(ctx)
          return @note.position.right? ? {hi, hi + w, hi} : {lo - w, lo, lo - w}
        end
        side_span(ctx)
      else
        raise Refused.new("a note above or below a message", @note.line_number)
      end
    end

    # A13: beside the message it is written against.
    def side_span(ctx : Context) : {Float64, Float64, Float64}
      w = preferred_width(ctx)
      case @note.position
      when .left?, .right?, .top?, .bottom?
        # A13: beside the message it is written against, left of its
        # leftmost end or right of its rightmost (T33; measured
        # 2026-10-05 against both versions: `A -> B : x` then `note left :
        # n` ends the note's box at A's lifeline, `note right` starts it at
        # B's, whichever way the arrow points).
        if s = @attached_self
          return @note.position.left? ? {s.note_min_x(ctx) - w, s.note_min_x(ctx), s.note_min_x(ctx) - w} : {s.note_max_x(ctx), s.note_max_x(ctx) + w, s.note_max_x(ctx)}
        end
        message = @attached_to || raise Refused.new("a note against a message", @note.line_number)
        lo, hi = attached_ends(message).minmax_of { |id| ctx.column(id).centre }
        return {lo - w, lo, lo - w} if attached_left?
        # A right note clears the bars open on the message's right end at
        # that message, a bar it opens included, 5 a level (both versions;
        # probes an1, an5, an7, an10, 2026-10-11; a left note does not move,
        # an8, an9). Before 2026-10-11 the shard put it off the lifeline.
        right = attached_ends(message).max_by { |id| ctx.column(id).centre }
        # On a creating message it starts at that end's `getPosD`, the right
        # of its head box, whichever end was created and whatever bars are
        # open (`CommunicationTileNoteRight.getNotePosition`, `:96-101 @
        # 149874a`; A13e, c01-c07, c14, c16). So does a message at
        # the left edge that took a create, though it moved no head: its
        # note is drawn here whichever side is written (`attached_left?`).
        # A note at the right edge takes the left branch earlier in this
        # method and does not move (T192 t192k-t192m).
        act = ctx.activation
        if act.creations[message.index]? || act.exo_creations.includes?(message.index)
          d = ctx.column(right).right
          return {d, d + w, d}
        end
        hi += ActivationGeometry::BAR_NESTING * ActivationGeometry.depth(ctx, right, message.index)
        {hi, hi + w, hi}
      else
        raise Refused.new("a note above or below a message", @note.line_number)
      end
    end

    # `over X, Y` and `across`: centred between the two lifelines, at
    # least as wide as the two heads' outer edges (`NoteTile.java:172-185`),
    # unless written right to left (`rtl?`), when it keeps its own width.
    private def over(w : Float64, lo : Column, hi : Column, stretch = true) : {Float64, Float64, Float64}
      mid = (lo.centre + hi.centre) / 2
      wide = merged_row? || !stretch ? w : {w, hi.right - lo.left}.max
      {mid - wide / 2, mid + wide / 2, mid - w / 2}
    end

    private def column(ctx : Context, i : Int32) : Column
      ctx.column(@note.participants[i])
    end

    # The bars open on X at this note (04's depth fold): A12 puts a note
    # right of X clear of the innermost one (T34). An `activate X` written
    # after the note but attached to the message before it opens its bar
    # above the note, so it counts too (A12a, T187).
    private def depth(ctx : Context, c : Column) : Int32
      fold = ActivationFold.fold(ctx.diagram.elements)
      fold.depth(c.participant.id, index) + activates_after(ctx, fold, c.participant.id)
    end

    # The note's x extent, for the canvas and for a group's frame. A note
    # over two columns, or across, reaches `min(x, B_1)` to
    # `max(x + w, D_2)` (`NoteTile.java:279-296` at v1.2026.8), where `x`
    # is the middle of the two lifelines as solved less `w / 2`, and `w`
    # is the width 1.2026.8 worked out before x was solved
    # (`getUsedWidth`, read once when the group and the canvas take their
    # `getMinX`/`getMaxX`, v1.2026.8), every head then packed side by side
    # from 0: the box's own width, or the packed heads' outer span if that
    # is wider. The note is drawn at the width it has once solved, so the
    # two differ while the gaps between heads stretch it. Traced in the
    # jar's `RealLine` on 2026-10-11 (the canvas's least real is that `x`).
    # Measured, alike under both versions: `note over A, Bob : xxxxxx` (box
    # 72.262, packed span 63.126, solved middle 32.2545) moves everything
    # 3.877 right and draws 98 wide, where the old rule (the outline,
    # when stretched) drew 94; that rule is this one for two adjacent
    # columns whose span only the 10 between them stretches (2026-10-05:
    # `note over A, L : x` 19.433 left of A's head, `note over B, C : bc`
    # 16 left of B's). A `/` row keeps its box's width (`over`).
    def extent(ctx : Context) : {Float64, Float64}?
      return nil if superseded?
      lo, hi, _ = span(ctx)
      return {lo, hi} unless two_columns?
      a, b = columns(ctx)
      if merged_row?
        inset = preferred_width(ctx) < b.right - a.left ? MARGIN : 0.0
        return {Math.min(lo + inset, a.left), Math.max(hi - inset, b.right)}
      end
      mid = (a.centre + b.centre) / 2
      if rtl?(ctx)
        # The span 1.2026.8 measures runs from the first-written column's
        # left to the second's right, so it bounds the note by those two.
        w = preferred_width(ctx)
        return {Math.min(mid - w / 2, b.left), Math.max(mid + w / 2, a.right)}
      end
      packed = 0.0
      pos_b = ctx.columns.map { |c| packed.tap { packed += c.width } }
      w = {preferred_width(ctx), pos_b[b.index] + b.width - pos_b[a.index]}.max
      {Math.min(mid - w / 2, a.left), Math.max(mid + w / 2, b.right)}
    end

    private def two_columns? : Bool
      @note.position.across? || (@note.position.over? && @note.participants.size > 1)
    end

    # `note over Y, X` with Y right of X. 1.2026.8 measures the span a note
    # over two columns stretches to from the first-written one's left to
    # the second's right (`getUsedWidth`, v1.2026.8), which is negative
    # here, so the note keeps its own width, centred between the two
    # lifelines, and its extent runs from Y's left to X's right. Measured
    # 2026-10-11, alike under 1.2026.3 and 1.2026.8: `D --> A : a label` /
    # `note over E, D : x\ny` (columns D, A, E) draws the note 27 wide,
    # where the shard had stretched it across all three heads.
    private def rtl?(ctx : Context) : Bool
      @note.position.over? && @note.participants.size > 1 && column(ctx, 0).index > column(ctx, 1).index
    end

    # The first and last columns a note over several spans, in order.
    private def columns(ctx : Context) : {Column, Column}
      return {ctx.columns.first, ctx.columns.last} if @note.position.across?
      a, b = column(ctx, 0), column(ctx, 1)
      a.index <= b.index ? {a, b} : {b, a}
    end

    # The message ends a note against it is placed from: both of a
    # message's, and only the participant of an edge message
    # (`TileBuilder.java:122-135`: livingSpace1 is the exo's participant).
    def attached_ends(message : MessageTile) : Array(String)
      return [message.as(ExoMessageTile).participant] if message.is_a?(ExoMessageTile)
      message.ends.to_a
    end

    # Which side a note against a message is drawn on. An edge message
    # overrides what is written: a note on a message to or from the left
    # edge is drawn right of the participant, and one at the right edge
    # left of it (`MessageExo.overrideNotePosition`, `:62-69 @ 149874a`;
    # probes n003, n004, n025, n026 on the jar, 2026-10-16).
    def attached_left? : Bool
      if (message = @attached_to).is_a?(ExoMessageTile)
        return !message.left_edge?
      end
      @note.position.left?
    end

    # The column the note is placed from (`livingSpace1`): the one it is
    # beside or over, the left one of two, the first for `across`.
    def anchor(ctx : Context) : Column
      if s = @attached_self
        return ctx.column(s.message.from)
      end
      if message = @attached_to
        cols = attached_ends(message).map { |id| ctx.column(id) }
        return attached_left? ? cols.min_by(&.index) : cols.max_by(&.index)
      end
      two_columns? ? columns(ctx)[0] : column(ctx, 0)
    end

    # What `NoteTile.ensureOwnBoxClearsNote` grows (1.2026.8, issue
    # #2791): how far the note reaches left of `livingSpace1`'s head and
    # right of the right anchor's, each with its column. nil for a note
    # that clears nothing: one against a message, or merged into a row of
    # `/` notes (`NotesTile` draws those, and registers no clearance).
    #
    # The oracle reads both at constraint registration, before the solve,
    # when every column still sits packed against the one before it
    # (`addAtLeast(0)` from the previous `posD`). On one column that is a
    # fixed offset, so `extent` gives it. Over two it is not: the span
    # (`getUsedWidth`) and the middle are read at those packed positions,
    # and `livingSpace1` is the first column written, which is the right
    # one in `note over B, A`.
    def clearance(ctx : Context) : {Column, Float64, Column, Float64}?
      return nil if @attached_to || @attached_self || @stack || @on_ref || merged_row?
      unless two_columns?
        lo, hi = extent(ctx).not_nil!
        c = column(ctx, 0)
        return {c, c.left - lo, c, hi - c.right}
      end
      ls1, ls2 = @note.position.across? ? {ctx.columns.first, ctx.columns.last} : {column(ctx, 0), column(ctx, 1)}
      packed = 0.0
      pos_b = ctx.columns.map { |col| packed.tap { packed += col.width } }
      b1, d2 = pos_b[ls1.index], pos_b[ls2.index] + ls2.width
      w = preferred_width(ctx)
      w = d2 - b1 if w < d2 - b1
      x = (b1 + ls1.width / 2 + pos_b[ls2.index] + ls2.width / 2) / 2 - w / 2
      {ls1, b1 - Math.min(x, b1), ls2, Math.max(x + w, d2) - d2}
    end

    # How far the note reaches left of `col`'s head, when `col` is the
    # column it is written against first: the `marginBefore` 1.2026.8
    # grows for it (`NoteTile.ensureOwnBoxClearsNote`). For a note on
    # one column it is independent of where the column ends up. A note
    # over two columns reads it off the positions before the solve, every
    # head packed side by side from 0 (the same reading as `extent`'s
    # width): its first-written column's left less the note's left, the
    # note centred between the two lifelines at the width it then has. So
    # `note over D, C` (D right of C) gives D about half the note plus a
    # quarter of the heads, which a group whose next column is D pushes
    # D by (u486, measured 2026-10-11 on 1.2026.8: 22.892 for `n1`,
    # 81.246 for a 162-wide note; `note over C, D` gives C none here).
    def left_overflow(ctx : Context, col : Column) : Float64?
      return nil if @attached_to || @attached_self || @stack || @on_ref || @note.position.across? || column(ctx, 0) != col
      if two_columns?
        a, b = column(ctx, 0), column(ctx, 1)
        packed = 0.0
        pos_b = ctx.columns.map { |c| packed.tap { packed += c.width } }
        w = preferred_width(ctx)
        # `getUsedWidth`: the span from the first-written column's left
        # to the second's right, when that is wider than the box.
        w = {w, pos_b[b.index] + b.width - pos_b[a.index]}.max
        x = (pos_b[a.index] + a.width / 2 + pos_b[b.index] + b.width / 2) / 2 - w / 2
        return Math.max(pos_b[a.index] - x, 0.0)
      end
      lo, _ = extent(ctx).not_nil!
      Math.max(col.left - lo, 0.0)
    end

    # How far left of `col`'s lifeline the note reaches, when it is
    # anchored on `col` (`NoteTile.getLeftOverhang`): a `note left of`
    # its width, a `note over` one column half of it, any other none.
    def left_overhang(ctx : Context, col : Column) : Float64?
      return nil if @attached_to || @attached_self || @stack || @on_ref || two_columns? || column(ctx, 0) != col
      case @note.position
      when .left_of? then preferred_width(ctx)
      when .over?    then preferred_width(ctx) / 2
      else                0.0
      end
    end

    # The outline as the oracle draws it: inset `MARGIN` from the tile,
    # its width and height truncated to integers (`ComponentRoseNote.java:107-109`;
    # T26 draws a 39.034 x 37.706 tile as 29 x 27), its x and y not.
    def drawn(layout : Layout) : NoteDraw
      ctx = layout.context
      lo, hi, text_left = span(ctx)
      x, y = layout.cx(lo) + MARGIN, layout.cy(@top) + MARGIN
      ink = Rect.new(x, y, (hi - lo - 2 * MARGIN).to_i.to_f, (height(ctx) - 2 * MARGIN).to_i.to_f)
      pad_left, pad_right, pad_top, _ = padding(ctx)
      block = centred?(ctx) ? text_width(ctx) : nil
      tx = layout.cx(text_left) + MARGIN + pad_left
      return ruled_draw(ctx, tx, y + pad_top, ink, {pad_left, pad_right}) if ruled?(ctx)
      lh = ctx.measure.line_height(ctx.font_size(nil, NOTE_SIZE))
      ascent = ctx.measure.ascent(ctx.font_size(nil, NOTE_SIZE))
      if cl = creole_lines(ctx)
        return NoteDraw.new(@note, index, ink, Creole.stacked(cl, tx, y + pad_top, ctx.measure))
      end
      if rows = wrapped(ctx)
        size = ctx.font_size(nil, NOTE_SIZE)
        runs = rows.each_with_index.flat_map do |row, i|
          dx = 0.0
          row.map do |t|
            w = ctx.measure.width(t, size)
            run = TextRun.new(t, tx + dx, y + pad_top + ascent + i * lh, w, size)
            dx += w
            run
          end
        end.to_a
        return NoteDraw.new(@note, index, ink, runs)
      end
      runs = lines.each_with_index.flat_map do |l, i|
        NoteTile.drawn_runs(ctx, l, ctx.font_size(nil, NOTE_SIZE)).map do |text, dx|
          TextRun.new(text, tx + dx + (block.try { |b| (b - line_width(ctx, l)) / 2 } || 0.0), y + pad_top + ascent + i * lh, line_width(ctx, text), ctx.font_size(nil, NOTE_SIZE))
        end
      end.to_a
      NoteDraw.new(@note, index, ink, runs)
    end

    # A line is sized as written, spaces and all, and drawn without the
    # spaces at either end, from where it would have started; a line of
    # spaces alone is drawn as that many U+00A0 (u59, measured 2026-10-11
    # on 1.2026.3 and 1.2026.8: `ab   ` sizes the box 10 wider and draws
    # `ab`; ` a` draws `a` 3.38 in; `   ` draws three `&#160;`, 10.14).
    # The delay label's rule (`SpacerTile#drawn`).
    #
    # A tab cuts the line, and each piece is drawn by that rule from its
    # own stop, an empty piece not at all (measured 2026-10-11 on 1.2026.3,
    # the conventions the SVG is drawn in: `a\tb` draws `a`, then `b` 27.04
    # in; `tab1\t` draws `tab1` (u71); `  \tab` draws `&#160;&#160;` and
    # then `ab` 27.04 in; `a b\t ` draws `a b`, then `&#160;` 27.04 in).
    # Each run's text and its x from the line's start. Used by refs too.
    def self.drawn_runs(ctx : Context, l : String, size : Float64) : Array({String, Float64})
      segments(ctx, l, size).compact_map do |piece, start|
        next nil if piece.empty?
        next {piece.gsub(' ', '\u00A0'), start} if piece.each_char.all?(' ')
        s = piece.lstrip(' ')
        lead = piece[0, piece.size - s.size]
        {s.rstrip(' '), start + (lead.empty? ? 0.0 : ctx.measure.width(lead, size))}
      end
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      Draw.note(sink.body, drawn(layout), shape, layout.paints, NoteTile.colour(@note), @note.shape)
    end

    # A note's inline `#colour` as the fill it draws, nil when none is
    # written. Measured 2026-10-11 on 1.2026.3 and 1.2026.8, which agree
    # (plan 318, lane-puml-stereo): it fills every shape, a note's fold too,
    # in a name or in 3 or 6 digits of either case, over
    # `noteBackgroundColor`, through `monochrome` (red is #4C4C4C), and
    # `#transparent` fills `none`; the stroke is untouched. Refused by
    # name: a gradient (`#red-blue`, `#red|blue`: a `url(#…)` fill the
    # shard does not draw), an alpha (`#FF000080`: unmeasured), and a
    # colour the oracle does not know (`#notacolour`: the oracle errors,
    # exit 200).
    def self.colour(note : Note) : String?
      v = note.color || return nil
      ln = note.line_number
      raise Refused.new("a note's gradient #{v}", ln) if v.lchop('#').matches?(/[-|\/\\]/)
      raise Refused.new("a note's colour with alpha #{v}", ln) if v.lchop('#').matches?(/\A[0-9A-Fa-f]{8}\z/)
      Colour.parse(v, "a note's colour", ln)
    end

    # What this slice does not draw of a note yet, by name.
    def self.check(note : Note) : Nil
      ln = note.line_number
      colour(note)
      raise Refused.new("a note's stereotype", ln) if note.stereotype
      raise Refused.new("a note's link", ln) if note.url
      check_creole(note)
    end
  end

  Tiles.register(Note) do |el, index, ctx|
    note = el.as(Note)
    # A block with no body lines is not drawn and takes no room (05 T96;
    # h23's `Note#drawn?`).
    next nil unless note.drawn?
    NoteTile.check(note)
    tile = NoteTile.new(note, index)
    # `& note`: in the previous tile's row (§8.14); `/ note`: merged with
    # the note just before it, and an ordinary note after anything else
    # (`NotesRow`, T81). With nothing before it, either is a note like
    # any other (alike under both versions).
    if note.merged? && (last = ctx.last_tile)
      raise Refused.new("a note written with both & and /", note.line_number) if note.parallel? && note.vmerge?
      next ParallelRow.join(ctx, tile, note.line_number) if note.parallel?
      case last
      when NotesRow
        NoteTile.check_after_row(ctx, index)
        last.join(ctx, tile, note.line_number)
        next nil
      when NoteTile
        NoteTile.check_after_row(ctx, index)
        NotesRow.new(last).join(ctx, tile, note.line_number).tap { |r| ctx.replace_last(r) }
        next nil
      when ParallelRow
        # The row's last note is the event a `/` merges with, and the
        # merged `Notes` is never parallel: the two leave the row and are
        # the next one (`SequenceDiagram.addNote`; `Notes#isParallel`).
        if (prev = last.children.last).is_a?(NoteTile)
          NoteTile.check_after_row(ctx, index)
          last.children.pop
          ctx.replace_last(last.children.first) if last.children.size == 1
          next NotesRow.new(prev).join(ctx, tile, note.line_number)
        end
      end
    end
    next tile unless note.position.in?(NotePosition::Left, NotePosition::Right, NotePosition::Top, NotePosition::Bottom)
    # A13: a note against a message joins the row of the message before
    # it. With nothing before it the oracle draws nothing (05 D21, T46;
    # measured 2026-10-05: `note left : n` first, then a message, draws
    # no note under either version).
    # 1.2026.8 attaches it to the last event that can carry a note
    # (`SequenceDiagram.getLastEventWithNote`), so it looks back past the
    # tiles that cannot: a lifeline command, a divider, a delay and a gap.
    # Each such note draws exactly as if written under its message (probes
    # n015-n021, n037-n043, k01-k10 on the jar, 2026-10-16: same SVG).
    list = ctx.current_tiles
    at = list.size - 1
    while at >= 0 && NoteTile.passes_over?(list[at])
      at -= 1
    end
    last = at >= 0 ? list[at] : nil
    next nil if last.nil?
    # A note against a message that already has one above or below it
    # wraps the stacked tile again (A13d, `StackedRow`).
    stacked = last.as?(StackedRow)
    # A13f: a ref carries its notes itself (`ReferenceTile`). A note above
    # or below one is dropped with a warning that 1.2026.8 draws as a
    # banner, "This position is ignored: TOP" (`Reference.addNote`, r05,
    # r06). Refused.
    if last.is_a?(RefTile)
      if note.position.top? || note.position.bottom?
        raise Refused.new("a note above or below a ref", note.line_number)
      end
      last.attach(tile)
      next nil
    end
    message = case last
              when AttachedRow then last.message
              when StackedRow  then last.message
              else                  last
              end
    unless message.is_a?(MessageTile) || message.is_a?(SelfMessageTile)
      # Not drawn here yet, each by name: a group's `end` carries the note
      # itself (`GroupingTile.drawNotes`, with its frame clearances), a `&`
      # row's notes wrap its last member, and a destroy attached to
      # nothing is a row of its own (unmeasured).
      raise Refused.new("a note against a group's end", note.line_number) if last.is_a?(GroupTile)
      raise Refused.new("a note against a & row", note.line_number) if last.is_a?(ParallelRow)
      raise Refused.new("a note after a destroy attached to nothing", note.line_number) if last.is_a?(FreeDestroyTile)
      raise Refused.new("a note against a message that is not the tile just before it", note.line_number)
    end
    # A note on a message whose own `!!` destroys a participant is drawn as
    # on any other message, and the `!!` cuts the lifeline at the bottom of
    # the row the note makes (A13c; x01-x17 on the jar, 2026-10-16: the
    # 6 lower dn1 and dn2 showed is a 37.706 note's row against a 31.706
    # message). A note above one is refused: 1.2026.8 draws the cross at
    # the arrow's unmoved place while the arrow moves down under the note
    # (x10).
    destroys = ctx.activation.events.any? { |e| e.action.destroy? && e.raised == message.index }
    # A self-message's note grows its column's margins
    # (`CommunicationTileSelfNoteLeft.ensureOwnBoxClearsNote`), which only
    # a box reads: unmeasured there, so refused.
    if message.is_a?(SelfMessageTile) && !ctx.box_frames.empty?
      raise Refused.new("a note against a self-message in a diagram with a box", note.line_number)
    end
    side = note.position.left? || note.position.right?
    SelfNoteCorners.check(ctx, note) if message.is_a?(SelfMessageTile) && side
    # A second note against one self-message: 1.2026.8 casts the tile it
    # wraps to the bare self tile (`TileBuilder.java:104-112`), so it fails
    # (exit 200, probes w019, w038); refused as the oracle refuses it.
    if message.is_a?(SelfMessageTile) && last.is_a?(AttachedRow) && side
      raise Refused.new("a second note against a self-message", note.line_number)
    end
    # ... and so does one beside a self-message after a note above or below
    # it, whose wrapper is no bare self tile: `ClassCastException`,
    # `CommunicationTileNoteTop` (or `Bottom`) cannot be cast to
    # `CommunicationTileSelf` (s33-s36, s45-s48: exit 200; all 14 of
    # census 1226's sources, 2026-11-07).
    if message.is_a?(SelfMessageTile) && stacked && side
      raise Refused.new("a note beside a self-message with a note above or below it", note.line_number)
    end
    # A second note against an edge message: 1.2026.8 wraps every note
    # with the first one's position (`TileBuilder.java:126-135`) and draws
    # it otherwise than the shard (probes d3, d4; burl-ff's u11e 461).
    # Unmeasured, so refused.
    if message.is_a?(ExoMessageTile) && last.is_a?(AttachedRow)
      raise Refused.new("a second note against an edge message", note.line_number)
    end
    # A right note against a self-message inside a group: the frame comes
    # out 8 wide of 1.2026.8 (w026); a left one is drawn right (w007).
    # Unmeasured as a rule, so refused.
    if message.is_a?(SelfMessageTile) && note.position.right? && ctx.nested?
      raise Refused.new("a right note against a self-message in a group", note.line_number)
    end
    # A13b: a note above or below a message or a self-message stacks with
    # it (`StackedRow`). On an edge message it is drawn beside it, the side
    # `MessageExo.overrideNotePosition` gives any position (t12).
    if note.position.in?(NotePosition::Top, NotePosition::Bottom) && !message.is_a?(ExoMessageTile)
      # `CommunicationTileNoteBottomTopAbstract.getComponent` asks for a
      # folded `NOTE` whatever is written (t17, t24); the shard sizes an
      # hnote and an rnote by their own padding. Unmeasured, refused.
      raise Refused.new("an hnote or rnote above or below a message", note.line_number) unless note.shape.folded?
      # A note above a creating message: the created head moves down with
      # the arrow, while 1.2026.8 starts the created lifeline at the row's
      # unmoved top (`onGaugeResolved` reads the inner gauge, c11), as for
      # a bar (u09). Refused. One below draws (A13e, c10, c12, t15).
      if note.position.top? && ctx.activation.creations[message.index]?
        raise Refused.new("a note above a message that creates its target", note.line_number)
      end
      raise Refused.new("a note above a message whose !! destroys a participant", note.line_number) if destroys && note.position.top?
      # Under a note above it the message is drawn lower, but what its row
      # anchors on its participants stays where the arrow would be: a bar
      # it opens starts at the unmoved arrow (u09: 75.774, the arrow at
      # 123.48), as the cross does (x10). Unmeasured as a rule beyond that,
      # so a note above a message any lifeline event attaches to is refused.
      if note.position.top? && ctx.activation.events.any? { |e| e.attached_to == message.index || e.raised == message.index }
        raise Refused.new("a note above a message that opens or closes a bar", note.line_number)
      end
      row = stacked || StackedRow.from(last.as?(AttachedRow), message).tap { |r| list[at] = r }
      row.add(tile)
      next nil
    end
    if message.is_a?(SelfMessageTile)
      tile.attached_self = message
    else
      tile.attached_to = message.as(MessageTile)
    end
    if stacked
      NoteTile.supersede(ctx, stacked.children, tile)
      stacked.add(tile)
      next nil
    end
    row = last.as?(AttachedRow) || AttachedRow.new(message).tap { |r| list[at] = r }
    NoteTile.supersede(ctx, row.children, tile)
    row.children << tile
    nil
  end

  class Layout
    # Every tile, nested ones included, in stream order.
    def each_tile(&block : Tile ->) : Nil
      @tiles.each(&.each_tile(&block))
    end

    # Every tile, nested ones included, in stream order, as a list.
    def all_tiles : Array(Tile)
      result = [] of Tile
      each_tile { |t| result << t }
      result
    end

    # The tile of element `index` (0-based), if it has one.
    def tile?(index : Int32) : Tile?
      all_tiles.find(&.index.==(index))
    end

    def notes : Array(NoteDraw)
      result = [] of NoteDraw
      each_tile { |t| result << t.drawn(self) if t.is_a?(NoteTile) }
      result
    end
  end

  module Draw
    # T26, T32, measured 2026-10-05: a `note` is its outline path then
    # its fold's path; an `hnote` a seven-point polygon whose middle
    # points sit at the outline's integer half-height; an `rnote` a rect.
    # Then the text, one run per line. Each shape in its own paints
    # (`note…` keys reach all three, `hnote…`/`rnote…` their own); an
    # inline `#colour` fills the shape instead (`NoteTile.colour`). `kind`
    # is the shape whose paints these are, when it is not the one drawn
    # (`NoteTile#shape`: an hnote beside a self-message is a folded
    # outline in the hnote's paints).
    def self.note(l : Prims, n : NoteDraw, shape : NoteShape, p : Paints, colour : String? = nil, kind : NoteShape = shape) : Nil
      paint = p.note(kind, colour)
      r = n.ink
      x, y, w, h = r.x, r.y, r.w, r.h
      case shape
      in .folded?
        f = NoteTile::FOLD
        l << path([{'M', [x, y]}, {'L', [x, y + h]}, {'L', [x + w, y + h]}, {'L', [x + w, y + f]},
                   {'L', [x + w - f, y]}, {'L', [x, y]}], paint)
        l << path([{'M', [x + w - f, y]}, {'L', [x + w - f, y + f]}, {'L', [x + w, y + f]},
                   {'L', [x + w - f, y]}], paint)
      in .hexagon?
        i, mid = NoteTile::HEX_INSET, y + (h.to_i // 2)
        l << DL::Poly.new([{x + i, y}, {x + w - i, y}, {x + w, mid}, {x + w - i, y + h}, {x + i, y + h}, {x, mid}, {x + i, y}], paint)
      in .rectangle?
        rx = p.note_radius(shape)
        l << DL::Rect.new(x, y, w, h, paint, rx: rx, ry: rx)
      end
      note_texts(l, n, kind, p)
    end
  end
end

module PlantUML::Render
  # Every text here is drawn at `defaultFontSize` when it is set (07, T46),
  # and under `defaultTextAlignment center` (T58) as NoteTile says
  # (measured 2026-10-11 on 1.2026.3 and 1.2026.8, plan 318 lane-puml-geom6).
  FontSizes.honours(Note)
  TextAlignment.honours(Note)
end
