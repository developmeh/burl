module Burl
  module UI
    # What the composition view shows (plan 186, REVIEW 1532 RV4; Paul:
    # Q3 "Approved as drawn", Q4 "This session only; binding none removes
    # for good"), kept apart from raylib so every number can be specced.
    #
    # `CompositionLog` remembers each (region, shader) pair's cost for the
    # last `WINDOW_S`, from what `AnimationGate` recorded per redraw, and
    # which pairs are switched off. The switches last this session only:
    # nothing here is saved, and a pair switched off stays bound, so
    # removing a decoration for good is still binding "none" in Decorate
    # mode.
    class CompositionLog
      WINDOW_S = 10.0

      alias Key = {String, String} # {region, shader}

      # A pair switched off still has a row, so its switch can be turned
      # back on; it has no recent cost, because it no longer draws.
      @history = {} of Key => Deque({Float64, Float64}) # {elapsed, ms}
      @moves = {} of Key => Bool
      @muted = Set(Key).new

      # One redraw's records, at `elapsed`. Entries older than `WINDOW_S`
      # are dropped as new ones arrive.
      def observe!(elapsed : Float64, draws : Array(AnimationGate::Draw)) : Nil
        draws.each do |draw|
          key = {draw.region, draw.shader}
          (@history[key] ||= Deque({Float64, Float64}).new) << {elapsed, draw.cpu_ms}
          @moves[key] = draw.animated
        end
        @history.each_value do |samples|
          while (first = samples.first?) && elapsed - first[0] > WINDOW_S
            samples.shift
          end
        end
      end

      def muted?(region : String, shader : String) : Bool
        @muted.includes?({region, shader})
      end

      def toggle!(region : String, shader : String) : Nil
        key = {region, shader}
        @muted.includes?(key) ? @muted.delete(key) : @muted.add(key)
      end

      def all_on? : Bool
        @muted.empty?
      end

      # "all on" switches every row back on. Unticking it switches every
      # row off, which needs the rows: see `CompositionStats#all_off!`.
      def all_on! : Nil
        @muted.clear
      end

      def mute!(key : Key) : Nil
        @muted.add(key)
      end

      def muted : Set(Key)
        @muted
      end

      def average_ms(key : Key) : Float64?
        samples = @history[key]?
        return nil if samples.nil? || samples.empty?
        samples.sum(&.[1]) / samples.size
      end

      def moves?(key : Key) : Bool
        @moves[key]? || false
      end
    end

    # The rows RV4 draws, one per (region, shader) the last redraw painted
    # or that is switched off, and the line under them.
    struct CompositionStats
      # `rects` are the cells the shader painted, when the gate carried them
      # (live, only while the view is open); empty, the outline falls back
      # to the manifest region of that name.
      record Row, region : String, shader : String, moves : Bool,
        last_ms : Float64?, avg_ms : Float64?, on : Bool,
        rects : Array(AnimationGate::Rect) = [] of AnimationGate::Rect

      getter rows : Array(Row)
      getter decoration_ms : Float64
      getter draw_ms : Float64?
      getter forced_per_s : Float64

      def initialize(@rows, @decoration_ms, @draw_ms, @forced_per_s)
      end

      def self.from(log : CompositionLog, last_draws : Array(AnimationGate::Draw),
                    draw_ms : Float64?, forced_per_s : Float64) : CompositionStats
        rows = [] of Row
        last_draws.each do |draw|
          key = {draw.region, draw.shader}
          next if rows.any? { |r| {r.region, r.shader} == key }
          same = last_draws.select { |d| {d.region, d.shader} == key }
          cells = same.flat_map { |d| d.rects || [] of AnimationGate::Rect }
          # A pair can draw while muted when its paint site does not ask
          # `CompositionLog#muted?` (the tree's icons and the edges do), so
          # its switch shows the mute, not the draw.
          on = !log.muted?(draw.region, draw.shader)
          rows << Row.new(draw.region, draw.shader, draw.animated, same.sum(&.cpu_ms), log.average_ms(key), on, cells)
        end
        log.muted.each do |key|
          next if rows.any? { |r| {r.region, r.shader} == key }
          rows << Row.new(key[0], key[1], log.moves?(key), nil, nil, false)
        end
        rows.sort_by! { |r| -(r.last_ms || -1.0) }
        new(rows, rows.sum { |r| r.last_ms || 0.0 }, draw_ms, forced_per_s)
      end

      # "0.66 ms of 4.1 ms draw (16%) - forced 15/s", as RV4 draws it.
      def total_line : String
        deco = @decoration_ms.round(2)
        forced = "forced #{@forced_per_s.round.to_i}/s"
        if (draw = @draw_ms) && draw > 0
          "#{deco} ms of #{draw.round(1)} ms draw (#{(@decoration_ms * 100 / draw).round.to_i}%) - #{forced}"
        else
          "#{deco} ms - #{forced}"
        end
      end

      # Unticking "all on": every row switched off.
      def all_off!(log : CompositionLog) : Nil
        @rows.each { |row| log.mute!({row.region, row.shader}) }
      end
    end
  end
end
