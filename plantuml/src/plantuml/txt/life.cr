module PlantUML
  module Txt
    class Classic
      # A column's activation bars: `LifeLine`, its `Stairs` and its
      # `LifeSegmentVariation`s. A bar is `ComponentTextActiveLine`,
      # 3 wide.
      class Life
        BAR = 3.0

        # Each variation as `{larger?, y}`, in the order added.
        getter vars = [] of {Bool, Float64}
        @ys = [] of Float64
        @values = [] of Int32

        # `LifeLine.addSegmentVariation`: one that goes back up the page,
        # or changes direction at the same y, is dropped.
        def add(larger : Bool, y : Float64) : Nil
          if last = @vars.last?
            return if y < last[1]
            return if y == last[1] && larger != last[0]
          end
          @vars << {larger, y}
          v = @values.last? || 0
          step(y, larger ? v + 1 : {v - 1, 0}.max)
        end

        # `Stairs.addStep`: a second step at the same y replaces the first.
        private def step(y : Float64, value : Int32) : Nil
          if @ys.last? == y
            @values[-1] = value
          else
            @ys << y
            @values << value
          end
        end

        # `Stairs.getValue`: the level at `y`, a step at `y` counting.
        def level(y : Float64) : Int32
          i = @ys.bsearch_index { |s| s > y } || @ys.size
          i == 0 ? 0 : @values[i - 1]
        end

        # `LifeLine.getLeftShift` / `getRightShift`.
        def left_shift(y : Float64) : Float64
          level(y) == 0 ? 0.0 : BAR / 2
        end

        def right_shift(y : Float64) : Float64
          level(y) * (BAR / 2)
        end

        # `LifeLine.finish`: close every bar still open at `y`.
        def finish(y : Float64) : Nil
          open = @vars.sum { |(larger, _)| larger ? 1 : -1 }
          open.times { add(false, y) }
        end

        # `LifeLine.getSegment` for each opening variation: from its y to
        # the variation that closes it, or the last one there is.
        def segments : Array({Float64, Float64, Int32})
          result = [] of {Float64, Float64, Int32}
          event_level = 0
          @vars.each_with_index do |(larger, y), i|
            event_level = larger ? event_level + 1 : {event_level - 1, 0}.max
            next unless larger
            depth = 1
            close = @vars[i + 1..].find do |(l, _)|
              depth += l ? 1 : -1
              depth == 0
            end
            y2 = close ? close[1] : @vars.last[1]
            # `Segment.cutSegmentIfNeed` keeps only a segment that has length.
            result << {y, y2, {event_level, level(y)}.min} if y < y2
          end
          result
        end
      end

      # `LifeEvent` as `DrawableSetInitializer.prepareLiveEvent` meets it:
      # an activation, deactivation or destruction of column `col`, tied
      # to the message it follows, if any. A destruction is drawn, as
      # `LifeDestroy`, at `cross_y`; the others draw nothing
      # (`GraphicalElementLiveEvent`, at x 0 and 0 wide).
      class LifeEv
        enum Kind
          Activate
          Deactivate
          Destroy
        end

        getter col : Int32
        getter kind : Kind
        getter msg : Msg | ExoEv | Nil
        # Before any message or `end` (`lastEventWithDeactivate` null): an
        # activation then opens a bar at the body's top (initial life).
        getter? initial : Bool
        property y = 0.0
        property cross_y = 0.0

        def initialize(@col, @kind, @msg, @initial = false)
        end
      end

      # `SequenceDiagram.activate`: the event goes into the stream, tied to
      # the last message there was (`lastEventWithDeactivate`) -- whatever
      # came between, notes included.
      private def life_event(col : Int32, kind : LifeEv::Kind, last : Msg | ExoEv | Nil, command = false, initial = false) : Nil
        e = LifeEv.new(col, kind, last, initial)
        last.try { |m| record_life(m, e, command) }
        # `activationState`, which initial life never reaches: an activation
        # pushes the message it is tied to (not an `end`), and any
        # deactivation pops, whatever it deactivates. A destruction does
        # neither.
        unless initial
          if kind.activate?
            last.try { |m| @activating << m }
          elsif kind.deactivate?
            @activating.pop?
          end
        end
        @events << e
      end

      # `CommandArrow.manageActivations`: a message's `++`, `--` and `!!`,
      # applied after it, the first character and then, for a four-character
      # spec (`--++`, `++--`), the third. `+` and `!` act on the receiver,
      # `-` on the sender.
      # `CommandExoArrowAny`: an edge message reads its spec's first
      # character alone, and applies it to its one participant.
      private def exo_life(el : Message, e : ExoEv) : Nil
        spec = el.activation || return
        case spec[0]
        when '+' then life_event(e.col, LifeEv::Kind::Activate, e)
        when '-' then life_event(e.col, LifeEv::Kind::Deactivate, e)
        when '!' then life_event(e.col, LifeEv::Kind::Destroy, e)
        end
      end

      private def message_life(el : Message, m : Msg) : Nil
        spec = el.activation || return
        chars = spec.size == 4 ? [spec[0], spec[2]] : [spec[0]]
        chars.each_with_index do |c, i|
          case c
          when '+' then life_event(m.to, LifeEv::Kind::Activate, m)
          when '-' then life_event(m.from, LifeEv::Kind::Deactivate, m)
          when '!' then life_event(m.to, LifeEv::Kind::Destroy, m) if i == 0
          end
        end
      end

      # `AbstractMessage.addLifeEvent`, for the flags a message's layout
      # reads: whether it activates, deactivates or destroys, and whether
      # its first life event was an activation (`isActivateAndDeactive`).
      # On a self-message only its own column's events count.
      #
      # It refuses an activation of a column this message has already
      # deactivated or destroyed, when an `activate` line asks for it: that
      # command rejects the diagram ("Activate/Deactivate already done").
      # Permanent, not interim: 1.2026.3 ties every `activate`, `deactivate`
      # and `destroy` to the last message, while 1.2026.8 (and so the shared
      # parse, plan 193 decision C) detaches one naming a participant that
      # message does not involve, and accepts the diagram. Text art follows
      # 1.2026.3 (decision K), so it refuses what that build refuses (04,
      # *Where burl differs*). A `++` meeting the same rule is recorded and
      # drawn, because `manageActivations` ignores the answer.
      private def record_life(m : Msg | ExoEv, e : LifeEv, command : Bool) : Nil
        return if m.is_a?(Msg) && m.self? && e.col != m.from
        if command && e.kind.activate? && m.ended.includes?(e.col)
          raise NotDrawn.new("activation of a column its message already deactivated: 1.2026.3 refuses it, and 1.2026.8 and the parse accept it (decision K)")
        end
        m.ended << e.col unless e.kind.activate?
        m.life_kinds << e.kind
      end

      # `DrawableSetInitializer.prepareLiveEvent`.
      private def prepare_life(e : LifeEv) : Nil
        e.y = @free_y.to_f
        life = @boxes[e.col].life
        msg = e.msg
        # `GlobalConfig.STRICT_SELFMESSAGE_POSITION` is on in 1.2026.3: a
        # self-message opens its bar 8 below its arrow and closes one 7
        # above it -- so a self-message closes no bar it did not open.
        if e.kind.activate?
          # A message that creates opens its bar 10 lower.
          life.add(true, msg ? msg.arrow_y + (msg.creates? ? 10 : msg.self? ? 8 : 0) : 0.0)
          return
        end
        life.add(false, msg ? msg.y_end - (msg.self? ? 7 : 0) : e.y)
        return unless e.kind.destroy?
        if msg
          e.cross_y = msg.y_end - 2.5
        else
          e.cross_y = e.y
          @free_y += 5
        end
      end

      # The live segment of column `col` at `y`:
      # `LivingParticipantBox.getLiveThicknessAt`.
      private def seg(col : Int32, y : Float64) : {Float64, Float64}
        b = @boxes[col]
        {b.center - b.life.left_shift(y), b.center + b.life.right_shift(y)}
      end

      # `LifeLine.drawU`: every bar, at its level's offset from the
      # column's centre less half a bar.
      private def draw_bars(area : CharArea, b : Box) : Nil
        b.life.finish(@total_height.to_f)
        b.life.segments.flat_map { |(a, z, l)| cut_by_delays(a, z).map { |(p, q)| {p, q, l} } }.each do |(y1, y2, level)|
          x = b.center - Life::BAR / 2 + (level - 1) * Life::BAR / 2
          g = Translated.new(area, x.to_i, y1.to_i)
          w = Life::BAR.to_i
          h = (y2 - y1).to_i
          g.fill_rect(' ', 0, 0, w, h)
          g.box_unicode(0, 0, w, h)
          g.draw('┴', w // 2, 0)
          g.draw('┬', w // 2, h - 1)
        end
      end

      # `ComponentTextDestroy.drawU`.
      private def draw_cross(area : CharArea, e : LifeEv) : Nil
        g = Translated.new(area, (@boxes[e.col].center - 1.5).to_i, e.cross_y.to_i)
        g.string("/", 2, 0)
        g.string("\\", 0, 0)
        g.string("X", 1, 1)
        g.string("\\", 2, 2)
        g.string("/", 0, 2)
      end
    end
  end
end
