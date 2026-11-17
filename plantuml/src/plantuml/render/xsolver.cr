module PlantUML::Render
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
    # pass is the whole answer whenever no such bound binds. A layout with
    # a `together` pair is solved by `replay` instead.
    def solve : Nil
      prime_kept
      return replay unless @together.empty?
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

    # 1.2026.8's own iteration: every registration applied in the order it
    # was made, from every column at 0, pass after pass until no column
    # moves. A `together` move depends on where the other pushes have got
    # to when it is applied, so only this order gives 1.2026.8's answer
    # (amp2's note-377: `C -> A : a longer label` before the pair left B
    # 10.48 short when the pair moved after the rest had settled).
    private def replay : Nil
      @columns.each { |c| c.left = 0.0 }
      REPLAYS.times do
        before = @columns.map(&.left)
        @log.each(&.call)
        return check_first_reads if @columns.zip(before).all? { |c, b| (c.left - b).abs <= 1e-9 }
      end
      raise Refused.new("a layout whose columns do not settle in #{REPLAYS} passes")
    end

    REPLAYS = 10_000

    # The middle of columns `lo`'s and `hi`'s centres is at least the body
    # x `bound` returns. Each application moves both columns right by half
    # the shortfall, and `replay` repeats it until the middle is met: that
    # is 1.2026.8's `RealMiddle2`, and not the least placement that would
    # meet it. Measured 2026-11-07: a `/` note over B and C, pushed by a
    # wider note over A, moved B and C by 80.273 each, though a message's
    # label already held C 159.5 right of B and nothing else pushed it
    # (probe b11, T193). A bound that moves as fast as the middle never
    # settles, so the caller refuses that case.
    def together(lo : Int32, hi : Int32, line : Int32, &bound : -> Float64) : Nil
      @together << {lo, hi, bound}
      @together_line ||= line
      @log << -> do
        d = bound.call - middle(lo, hi)
        if d > 0
          @columns[lo].left += d / 2
          @columns[hi].left += d / 2
        end
      end
    end

    @together = [] of {Int32, Int32, Proc(Float64)}

    # The line of the first `together` pair, or nil for a layout with none.
    getter together_line : Int32? = nil

    private def middle(lo : Int32, hi : Int32) : Float64
      (@columns[lo].centre + @columns[hi].centre) / 2
    end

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

    # A value the oracle reads once and keeps, as `first_read`'s is, but
    # one the solve then uses: a bound built on `Kept#value` pushes by the
    # stale value, as 1.2026.10's `PositiveForce` does when its source is a
    # `RealMax`. A live bound there would chase its own push: `D -> B` /
    # `& rnote over A, B : two` pushes B by the note's right edge, which B
    # moves (amp2 note-0, which 1.2026.10 draws).
    class Kept
      property value = 0.0
    end

    def kept(read : -> Float64) : Kept
      k = Kept.new
      @kept << {@log.size, read, k}
      k
    end

    @kept = [] of {Int32, Proc(Float64), Kept}

    # Every `kept` value, read where it was registered in one pass of the
    # log from every column at 0, as `check_first_reads` replays it.
    private def prime_kept : Nil
      return if @kept.empty?
      saved = @columns.map(&.left)
      @columns.each { |c| c.left = 0.0 }
      @log.each_with_index do |apply, i|
        @kept.each { |mark, read, k| k.value = read.call if mark == i }
        apply.call
      end
      @columns.each_with_index { |c, i| c.left = saved[i] }
    end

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
end
