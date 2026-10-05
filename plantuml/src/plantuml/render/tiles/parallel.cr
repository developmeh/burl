require "./message"

module PlantUML::Render
  # Messages written `& A -> C : y` after another, laid out in one row
  # (§8.14, T58). Measured on 1.2026.3 / 208af3a, 2026-10-05:
  #
  # - every member's arrow is on one contact line, the largest member
  #   contact, and each member keeps its own contact from that line
  #   (`A -> B : one` with `& C -> D : a two\nline`: both arrows at
  #   93.4799, `one`'s baseline at 87.6709);
  # - the row is that contact plus the largest part of a member below its
  #   own arrow.
  #
  # Two parallel arrows whose column spans overlap are pushed apart in x
  # by a rule this slice has not measured (`PlayingSpace.java:173-270`),
  # so such a pair is refused; spans that only touch at a column are
  # drawn (`A -> B` with `& B -> C`). Only messages between two columns
  # join a row: a self-message or an edge message in one is refused.
  class ParallelRow < Tile
    def initialize(first : Tile)
      super(first.element, first.index)
      @children << first
    end

    def contact(ctx : Context) : Float64
      @children.max_of { |t| t.contact(ctx).not_nil! }
    end

    def height(ctx : Context) : Float64
      contact(ctx) + @children.max_of { |t| t.height(ctx) - t.contact(ctx).not_nil! }
    end

    def place(ctx : Context, top : Float64) : Float64
      @top = top
      c = contact(ctx)
      @children.each { |t| t.top = top + c - t.contact(ctx).not_nil! }
      height(ctx)
    end

    def draw(layout : Layout, svg : SvgOut) : Nil
      @children.each(&.draw(layout, svg))
    end

    # Joins `tile` to the row the previous tile is in, or starts one with
    # it; the builder returns nil, since the row is already in place.
    def self.join(ctx : Context, tile : Tile, line : Int32) : Tile?
      prev = ctx.last_tile || raise Refused.new("a parallel message with nothing before it", line)
      members = prev.is_a?(ParallelRow) ? prev.children : [prev]
      ([tile] + members).each do |t|
        raise Refused.new("a parallel self or edge message", line) unless t.class == MessageTile
      end
      lo, hi = tile.as(MessageTile).span(ctx)
      members.each do |t|
        a, b = t.as(MessageTile).span(ctx)
        raise Refused.new("parallel messages whose spans overlap", line) unless hi <= a || b <= lo
      end
      if prev.is_a?(ParallelRow)
        prev.children << tile
      else
        row = ParallelRow.new(prev)
        row.children << tile
        ctx.replace_last(row)
      end
      nil
    end
  end
end
