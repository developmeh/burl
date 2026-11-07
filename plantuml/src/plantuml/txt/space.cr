module PlantUML
  module Txt
    class Classic
      # `|||` and `||n||`: `GraphicalHSpace`, `n` rows of nothing -- 25 when
      # no size is written.
      class GapEv
        getter height : Int32
        property y = 0.0

        def initialize(@height)
        end
      end

      # `...` and `...text...`: `GraphicalDelayText`, drawn with
      # `ComponentTextDelay`. Every column's lifeline is dotted over it, and
      # an activation bar is cut by it.
      class DelayEv
        getter lines : Array(String)
        property y = 0.0

        def initialize(@lines)
        end

        def height : Int32
          @lines.size + 4
        end

        def comp_width : Int32
          Width.display(@lines) + 2
        end
      end

      # `== text ==`: `GraphicalDivider`, drawn with `ComponentTextDivider`
      # across the whole canvas.
      class DividerEv
        getter lines : Array(String)
        getter line_number : Int32
        property y = 0.0

        def initialize(@lines, @line_number)
        end

        def height : Int32
          @lines.size + 4
        end

        def comp_width : Int32
          Width.display(@lines) + 2
        end
      end

      # A delay with no label is an empty `Display`, no lines at all
      # (`CommandDelay`); `......` has one empty line.
      # `newpage`: in 1.2026.3's text art, no new page. The one page
      # carries a `GraphicalNewpage`, drawn with `ComponentTextNewpage`: two
      # rows, the first a `═` rule across the canvas, `╪` where it meets a
      # lifeline. Its title is not drawn.
      class NewpageEv
        property y = 0.0

        def height : Int32
          2
        end
      end

      private def draw_newpage(area : CharArea, e : NewpageEv) : Nil
        Translated.new(area, 0, e.y.to_i).h_line('═', 0, 0, @max_x.to_i, '│', '╪')
      end

      private def spacer_event(s : Spacer) : GapEv | DelayEv
        return GapEv.new(s.pixels || 25) if s.kind.gap?
        text = s.text
        bare = s.source.strip.matches?(/\A(?:\.{3}|…)\z/)
        DelayEv.new(text.nil? && bare ? [] of String : Classic.display(text))
      end

      # `CommandDivider`'s label: everything between the opening `==` and
      # its spaces and the closing `==`, greedily -- so spaces before the
      # closing `==` are kept (`== Init ==` is `"Init "`). This is the
      # parser's capture rather than a second match here: the parser trims
      # the line and spells `[%s]` as Java does, so a leading U+00A0, VT or
      # FF is dropped, and a C0 control or a NEL outside the `==` is not
      # read as label (`spec/txt/divider_label_after_java_space` and the
      # two `divider_line_*` cases).
      private def divider_event(d : Divider) : DividerEv
        DividerEv.new(Classic.display(d.label), d.line_number)
      end

      # `GraphicalDelayText.drawInternalU`: centred between the first and
      # the last column, only the first line, on the row below its top.
      private def draw_delay(area : CharArea, e : DelayEv) : Nil
        return if e.lines.all?(&.strip.empty?) # `Display.isWhite`
        middle = (@boxes.first.center + @boxes.last.center) / 2
        text_width = e.comp_width
        g = Translated.new(area, (middle - text_width / 2.0).to_i, e.y.to_i)
        pos = (text_width - Width.display(e.lines)).tdiv(2)
        g.string(e.lines[0], pos, 1)
      end

      # `ComponentTextDivider.drawU` in Unicode, as wide as the canvas: a
      # double rule across it, the text boxed in its middle, and a lifeline
      # met by any rule turned into a crossing.
      private def draw_divider(area : CharArea, e : DividerEv) : Nil
        g = Translated.new(area, 0, e.y.to_i)
        width = @max_x.to_i
        pos = (width - Width.display(e.lines) - 1).tdiv(2)
        # The box's left edge is column `pos - 1`, an array index in the
        # reference implementation, so a label that leaves no column before
        # it crashes 1.2026.3 (`ArrayIndexOutOfBoundsException` at
        # `ComponentTextDivider.java:75`). Measured 2026-11-06 under
        # `A -> B : a`: a 22-character label draws and a 23-character one
        # crashes (`spec/txt/divider_label_widest_that_draws.puml`,
        # `spec/txt/crashes/`).
        if pos < 1
          raise NotDrawn.new("a divider label too wide to box inside the canvas, which crashes the reference implementation's text art", e.line_number)
        end
        desc = " " + e.lines[0]
        len = desc.to_utf16.size
        g.h_line('═', 2, 0, width, '│', '╪')
        g.string(desc, pos, 2)
        g.h_line('═', 1, pos - 1, pos + len + 1, '│', '╧')
        g.h_line('═', 3, pos - 1, pos + len + 1, '│', '╤')
        "╔╣╚".each_char_with_index { |c, i| g.draw(c, pos - 1, 1 + i) }
        "╗╠╝".each_char_with_index { |c, i| g.draw(c, pos + len, 1 + i) }
      end

      # The delays, as `{start, end}` in canvas rows (`ParticipantBox.getDelays`).
      private def delays : Array({Float64, Float64})
        @events.compact_map { |e| {e.y, e.y + e.height} if e.is_a?(DelayEv) }
      end

      # `ParticipantBox.drawLineU22`: the lifeline in pieces, `│` and then
      # `.` across each delay. The reference hands it the delays shifted by
      # the head band (`myDelta` is the page's start less the header's
      # height), so the dotted stretch starts that far below the delay.
      # Each piece is drawn from three rows above its start
      # (`ComponentTextLine`), so a later piece overwrites the overlap.
      private def draw_lifeline(area : CharArea, b : Box) : Nil
        x = (b.width + 2 * OUT_MARGIN - 1).tdiv(2)
        start = (shown(b).created? ? b.create.not_nil!.to_i : @head_height).to_f
        stop = (@diagram.footbox? ? @free_y : @free_y + 1).to_f
        delays.each do |(d1, d2)|
          s1 = d1 + @head_height
          s2 = d2 + @head_height
          next unless s1 >= start
          line_piece(area, b, x, '│', start, s1, stop)
          line_piece(area, b, x, '.', s1, s2, stop)
          start = s2
        end
        last = delays.last?
        start = last[1] + @head_height if last && last[1] + @head_height > start
        line_piece(area, b, x, '│', start, stop, stop)
      end

      # `ParticipantBox.drawLineIfLowerThan` and `drawLine`.
      private def line_piece(area : CharArea, b : Box, x : Int32, c : Char, from : Float64, to : Float64, limit : Float64) : Nil
        from = {from, limit}.min
        to = {to, limit}.min
        return unless from < limit || to < limit
        g = Translated.new(area, b.x.to_i, from.to_i)
        g.v_line(c, x, -3, (to - from).to_i)
      end

      # `Segment.cutSegmentIfNeed`: a bar from `y1` to `y2`, less the delays.
      private def cut_by_delays(y1 : Float64, y2 : Float64) : Array({Float64, Float64})
        pieces = [] of {Float64, Float64}
        pending = y1
        delays.sort_by(&.[0]).each do |(p1, p2)|
          if (p1 - pending).abs < 0.001
            pending = p2
            next
          end
          next if p1 < pending
          if p1 > y2
            pieces << {pending, y2} if pending < y2
            return pieces
          end
          if p1 >= y1 && p2 <= y2
            pieces << {pending, p1}
            pending = p2
          end
        end
        pieces << {pending, y2} if pending < y2
        pieces
      end
    end
  end
end
