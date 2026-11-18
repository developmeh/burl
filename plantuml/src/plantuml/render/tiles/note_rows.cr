module PlantUML::Render
  # A message and the notes written against it (A13): one row, as tall as
  # the tallest of them, every member at the row's top; the arrow stays
  # where A5 puts it in the message's own tile. Measured 2026-10-05,
  # alike under 1.2026.3 and 1.2026.8: `A -> B : y` with a three-line
  # `note left` makes the row 73.118 (T35), the arrow still 23.706 below
  # its top; the notes are drawn after the message, in the order written.
  # Notes merged by `/` (T81): `/ note ...` straight after a note is one
  # tile with it, the `Notes` event `SequenceDiagram.addNote` makes
  # (`tryMerge`), drawn by `NotesTile`. Read from v1.2026.3's and
  # v1.2026.8's `NotesTile.java`, and measured 2026-10-05 against both
  # (burl-ff's N1, N2):
  #
  # - every member at the tile's top, the tile as tall as the tallest;
  # - of two members whose first participants' columns differ, the one
  #   further right is pushed until its box starts where the other's ends
  #   (`addConstraints`).
  #
  # Members over the same column, or over columns another member's span
  # takes in, are refused: 1.2026.3 pushes a note's column against itself
  # there and stops with "Infinite Loop?" (N3). So is a member over two
  # columns on the right of another, whose push moves both its columns
  # (`RealMiddle2`), and a note across, which `NotesTile` cannot place.
  class NotesRow < Tile
    def initialize(first : NoteTile)
      super(first.element, first.index)
      @children << first
    end

    def height(ctx : Context) : Float64
      @children.max_of(&.height(ctx))
    end

    # Half the row's height, as a single note's: a `&` member after the
    # row puts its arrow there (`NotesTile` builds its gauge
    # `createWithContact` at `getPreferredHeight() / 2`).
    def contact(ctx : Context) : Float64?
      height(ctx) / 2
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      @children.each { |t| t.top = top }
      height(ctx)
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      @children.each(&.draw(layout, sink))
    end

    # The columns a member is over, lowest and highest.
    def self.columns(ctx : Context, t : NoteTile) : {Int32, Int32}
      cols = t.note.participants.map { |p| ctx.column(p).index }
      {cols.min, cols.max}
    end

    # The column `NotesTile.getXcenter` reads: the first participant's.
    def self.anchor(ctx : Context, t : NoteTile) : Int32
      ctx.column(t.note.participants[0]).index
    end

    def join(ctx : Context, tile : NoteTile, line : Int32) : self
      ([tile] + @children.map(&.as(NoteTile))).each do |t|
        raise Refused.new("a / note across", line) if t.note.position.across?
        t.merged_row = true
      end
      @children.each do |c|
        a, b = NotesRow.anchor(ctx, c.as(NoteTile)), NotesRow.anchor(ctx, tile)
        raise Refused.new("/ notes on the same column", line) if a == b
        left, right = a < b ? {c.as(NoteTile), tile} : {tile, c.as(NoteTile)}
        next unless right.note.participants.size > 1
        raise Refused.new("a / note over two columns, right of the note it merges with", line) if ctx.nested?
        if NotesRow.columns(ctx, left)[0] >= NotesRow.columns(ctx, right)[0]
          raise Refused.new("a / note over two columns, right of a note within its span (1.2026.8 stops: Infinite Loop?)", line)
        end
      end
      row = @children.map(&.as(NoteTile)) + [tile]
      row.each do |r|
        next unless r.note.participants.size > 1 && row.any? { |o| NotesRow.anchor(ctx, o) < NotesRow.anchor(ctx, r) }
        lo, hi = NotesRow.columns(ctx, r)
        if row.any? { |o| o != r && (lo + 1..hi).includes?(NotesRow.anchor(ctx, o)) }
          raise Refused.new("a / note over two columns, right of one note, with another on a column it spans", line)
        end
      end
      @children << tile
      self
    end

    def constrain(ctx : Context, x : XSolver) : Nil
      notes = @children.map(&.as(NoteTile))
      notes.each_with_index do |a, i|
        notes.each(within: (i + 1)..) do |b|
          left, right = NotesRow.anchor(ctx, a) < NotesRow.anchor(ctx, b) ? {a, b} : {b, a}
          if right.note.participants.size > 1
            lo, hi = NotesRow.columns(ctx, right)
            x.together(lo, hi, right.note.line_number) { left.span(ctx)[1] + right.preferred_width(ctx) / 2 }
            next
          end
          col = NotesRow.anchor(ctx, right)
          x.at_least_x(col, XSolver::Anchor::Centre) do
            ctx.columns[col].centre + left.span(ctx)[1] - right.span(ctx)[0]
          end
        end
      end
    end
  end

  class AttachedRow < Tile
    # A MessageTile or a SelfMessageTile.
    getter message : Tile

    def initialize(@message)
      super(@message.element, @message.index)
      @children << @message
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      StackedRow.cut_floor(@message, top + height(ctx))
      @children.each(&.place(ctx, top))
      height(ctx)
    end

    def height(ctx : Context) : Float64
      @children.max_of(&.height(ctx))
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      @children.each(&.draw(layout, sink))
    end
  end

  # A message and its notes when one is above or below it (A13b, A13d):
  # each note wraps the tile before it, in the order written
  # (`TileBuilder.java:102-121 @ 149874a`), so the geometry is the
  # wrappers' composed:
  #
  # - `note top`/`note bottom` (`CommunicationTileNoteTop`/`Bottom`): the
  #   note at the inner tile's `getMinX`, the row the inner tile, `spacey`
  #   10 and the note; a top note moves everything inner down by its height
  #   plus 10, its connector included; `getMaxX` the inner's or the note's
  #   right. Its dashed connector runs from the middle of the inner
  #   tile's `getMinX`..`getMaxX` at the inner's contact to the note's
  #   middle, 5 into a note below and 10 short of the bottom of one above
  #   (`drawU`). The contact a wrapper passes on is the inner's, unmoved, so
  #   a connector outside a top note starts where the arrow was (s01, t10).
  # - `note left`/`note right` (`CommunicationTileNoteLeft`/`Right`, and
  #   the self-message's): the note beside the message as A13 places it, at
  #   the row's top, the row the taller of the two; `getMinX` (left) or
  #   `getMaxX` (right) becomes the note's edge.
  #
  # The notes grow only the canvas and a group's frame; they push no
  # column (`addConstraints` is the message's).
  class StackedRow < Tile
    GAP = 10.0 # `spacey`

    getter message : Tile
    getter notes = [] of NoteTile

    # One wrapper's dashed connector: its ends in body x and in y from the
    # row's top, moved by every top note written after it.
    record Line, x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64

    # The composed wrappers: the message's y and each note's x and y from
    # the row's top, the connectors, and the row's height.
    record Geometry, message_dy : Float64, note_x : Array(Float64), note_dy : Array(Float64),
      lines : Array(Line), height : Float64

    def initialize(@message)
      super(@message.element, @message.index)
      @children << @message
    end

    # A row with `row`'s side notes, when the message had only those.
    def self.from(row : AttachedRow?, message : Tile) : StackedRow
      s = StackedRow.new(message)
      row.try &.children.each { |c| s.add(c.as(NoteTile)) if c.is_a?(NoteTile) }
      s
    end

    def add(note : NoteTile) : Nil
      @notes << note
      @children << note
      note.stack = self
    end

    def self.stacked?(note : NoteTile) : Bool
      note.note.position.top? || note.note.position.bottom?
    end

    # The message's `getMinX` and `getMaxX` (`CommunicationTile.java:445-460`,
    # `CommunicationTileSelf`): its leftmost and rightmost lifelines, the
    # self-message's loop.
    #
    # A creating message's created end is its head's near edge
    # (`getPoint2`: `getPosB` rightward, `getPosD` leftward), and `getMaxX`
    # is at least the left end plus the arrow's width (A13e, c10, c12).
    def self.min_x(ctx : Context, m : Tile) : Float64
      return m.note_min_x(ctx) if m.is_a?(SelfMessageTile)
      StackedRow.points(ctx, m.as(MessageTile))[0]
    end

    def self.max_x(ctx : Context, m : Tile) : Float64
      return m.note_max_x(ctx) if m.is_a?(SelfMessageTile)
      m = m.as(MessageTile)
      lo, hi = StackedRow.points(ctx, m)
      {hi, lo + m.component_width(ctx)}.max
    end

    # The message's two points, left first: each end's lifeline, the
    # created end's head edge facing the sender.
    def self.points(ctx : Context, m : MessageTile) : {Float64, Float64}
      created = ctx.activation.creations[m.index]?
      other = m.ends.find { |id| id != created } || m.ends[0]
      xs = m.ends.map do |id|
        c = ctx.column(id)
        next c.centre unless id == created
        c.index > ctx.column(other).index ? c.left : c.right
      end
      {xs.min, xs.max}
    end

    # Where the line leaves the message: its arrow's contact
    # (`getContactPointRelative`); a self-message's is 2.5 lower than the
    # plain arrow's (`ComponentRoseSelfArrow.getYPoint`, `:310-314`:
    # textHeight + arrowOnlyHeight / 2 + paddingX; t07, t20).
    def self.contact(ctx : Context, m : Tile) : Float64
      return m.contact(ctx) + 2.5 if m.is_a?(SelfMessageTile)
      m.as(MessageTile).contact(ctx)
    end

    # A `!!` on the message cuts its lifeline at the row's bottom (A13c).
    def self.cut_floor(m : Tile, bottom : Float64) : Nil
      case m
      when MessageTile     then m.cut_floor = bottom
      when SelfMessageTile then m.cut_floor = bottom
      end
    end

    def geometry(ctx : Context) : Geometry
      lo, hi = StackedRow.min_x(ctx, @message), StackedRow.max_x(ctx, @message)
      h = @message.height(ctx)
      contact = StackedRow.contact(ctx, @message)
      message_dy = 0.0
      xs = [] of Float64
      dys = [] of Float64
      lines = [] of Line
      @notes.each do |n|
        w, nh = n.preferred_width(ctx), n.height(ctx)
        case n.note.position
        when .top?
          shift = nh + GAP
          message_dy += shift
          dys.map! { |d| d + shift }
          lines.map! { |l| Line.new(l.x1, l.y1 + shift, l.x2, l.y2 + shift) }
          xs << lo
          dys << 0.0
          lines << Line.new((lo + hi) / 2, contact + shift, lo + w / 2, nh - 2 * NoteTile::MARGIN)
          h += shift
          hi = {hi, lo + w}.max
        when .bottom?
          xs << lo
          dys << h + GAP
          lines << Line.new((lo + hi) / 2, contact, lo + w / 2, h + GAP + NoteTile::MARGIN)
          h += GAP + nh
          hi = {hi, lo + w}.max
        else
          # Beside a self-message, a note starts at the wrapper's edge: a
          # right one at its `getMaxX`, which a note above or below widens
          # to that note's right edge, a left one its own width short of
          # `getMinX` (`CommunicationTileSelfNoteRight.getNotePosition` @
          # a00eddaf; G3's 14, plan 1354). An edge message's side note
          # keeps its lifeline place (A13d).
          a, b, _ = n.attached_self ? self_side(n, w, lo, hi) : n.side_span(ctx)
          xs << a
          dys << 0.0
          h = {h, nh}.max
          n.attached_left? ? (lo = a) : (hi = b)
        end
      end
      Geometry.new(message_dy, xs, dys, lines, h)
    end

    private def self_side(n : NoteTile, w : Float64, lo : Float64, hi : Float64) : {Float64, Float64, Float64}
      n.attached_left? ? {lo - w, lo, lo - w} : {hi, hi + w, hi}
    end

    # A note's left edge in body x, as its wrapper places it.
    def note_x(ctx : Context, note : NoteTile) : Float64
      geometry(ctx).note_x[@notes.index!(note)]
    end

    def height(ctx : Context) : Float64
      geometry(ctx).height
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      g = geometry(ctx)
      StackedRow.cut_floor(@message, top + g.height)
      @message.place(ctx, top + g.message_dy)
      @notes.each_with_index { |n, i| n.place(ctx, top + g.note_dy[i]) }
      g.height
    end

    def extent(ctx : Context) : {Float64, Float64}?
      spans = @children.compact_map(&.extent(ctx))
      return nil if spans.empty?
      {spans.min_of(&.[0]), spans.max_of(&.[1])}
    end

    # Each wrapper draws what it wraps, then its note, then its line; and
    # 1.2026.8 writes each line twice, the same: once before the lifelines
    # and once in the body (t01, t14, t25).
    def draw(layout : Layout, sink : DL::Sink) : Nil
      @message.draw(layout, sink)
      g = geometry(layout.context)
      k = 0
      @notes.each do |n|
        n.draw(layout, sink)
        next unless StackedRow.stacked?(n)
        l = g.lines[k]
        k += 1
        line = DL::Line.new(layout.cx(l.x1), layout.cy(@top + l.y1), layout.cx(l.x2), layout.cy(@top + l.y2), layout.paints.note_connector)
        sink.before_lifelines << line
        sink.body << line
      end
    end
  end
end
