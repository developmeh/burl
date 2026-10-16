module PlantUML::Render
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

  # A note above or below a message (A13b, `note top`/`note bottom`):
  # `CommunicationTileNoteTop`/`Bottom` wrapping the message's tile
  # (`TileBuilder.java:117-120 @ 149874a`). The note starts at the
  # message's `getMinX`; the row is the message, `spacey` 10, and the
  # note, stacked (`getPreferredHeight`, `:88-92`), the note on top for
  # `note top` with the message moved down under it; a dashed line runs
  # from the middle of the message's span at its contact to the note's
  # middle, 5 into a note below and 10 short of the bottom of one above
  # (`drawU`). The note grows only the canvas (`getMaxX`); it pushes no
  # column (`addConstraints` is the message's).
  class StackedRow < Tile
    GAP = 10.0 # `spacey`

    getter message : Tile
    getter note : NoteTile

    def initialize(@message, @note)
      super(@message.element, @message.index)
      @children << @message << @note
    end

    def above? : Bool
      @note.note.position.top?
    end

    # The message's `getMinX` and `getMaxX` (`CommunicationTile.java:445-460`,
    # `CommunicationTileSelf`): its leftmost and rightmost lifelines, the
    # self-message's loop.
    def self.min_x(ctx : Context, m : Tile) : Float64
      return m.note_min_x(ctx) if m.is_a?(SelfMessageTile)
      m.as(MessageTile).ends.min_of { |id| ctx.column(id).centre }
    end

    def self.max_x(ctx : Context, m : Tile) : Float64
      return m.note_max_x(ctx) if m.is_a?(SelfMessageTile)
      m.as(MessageTile).ends.max_of { |id| ctx.column(id).centre }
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

    def height(ctx : Context) : Float64
      @message.height(ctx) + GAP + @note.height(ctx)
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      StackedRow.cut_floor(@message, top + height(ctx))
      if above?
        @note.place(ctx, top)
        @message.place(ctx, top + @note.height(ctx) + GAP)
      else
        @message.place(ctx, top)
        @note.place(ctx, top + @message.height(ctx) + GAP)
      end
      height(ctx)
    end

    def extent(ctx : Context) : {Float64, Float64}?
      spans = @children.compact_map(&.extent(ctx))
      return nil if spans.empty?
      {spans.min_of(&.[0]), spans.max_of(&.[1])}
    end

    def draw(layout : Layout, sink : DL::Sink) : Nil
      @message.draw(layout, sink)
      @note.draw(layout, sink)
      ctx = layout.context
      lo, hi = StackedRow.min_x(ctx, @message), StackedRow.max_x(ctx, @message)
      from = @message.top + StackedRow.contact(ctx, @message)
      to = above? ? @note.top + @note.height(ctx) - 2 * NoteTile::MARGIN : @note.top + NoteTile::MARGIN
      # 1.2026.8 writes the line twice, the same: once before the
      # lifelines and once after the note (t01, t14, t25).
      line = DL::Line.new(layout.cx((lo + hi) / 2), layout.cy(from), layout.cx(lo + @note.preferred_width(ctx) / 2), layout.cy(to), layout.paints.note_connector)
      sink.before_lifelines << line
      sink.body << line
    end
  end
end
